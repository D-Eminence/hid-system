-- 0184 NOT SIGNED: Outreach, small repairs in five functions. Written on 0183;
-- it needs 0181 and nothing of 0182 or 0183. The owner signs in
-- config/production-schema-compatibility.json (reviewed_by).
--
-- WHAT IT CHANGES (nothing else: no table, index, policy, grant or row)
-- 1. identity.sweep_expired_outreach_registrations (0116, 0119, 0120), the
--    yearly clean-up: before it removes a registration's name and phone it
--    takes the registration, then the lock a Health ID is made under, waits for
--    neither, and looks again for a Health ID. A registration somebody is
--    working on is left for the next run.
-- 2. identity.outreach_health_id_start and identity.outreach_health_id_confirm
--    (0119) and identity.outreach_health_id_create_unclaimed (0120): right
--    after that lock they take the registration (FOR KEY SHARE), as
--    identity.outreach_health_id_create_under_18 (0181) does. A removal by
--    support at the same moment then comes wholly before or wholly after.
-- 3. identity.outreach_invitation_for_link (0115): an invitation to a group
--    whose place is switched off answers group_unavailable, as one to a paused
--    group does, and is not used up. It works again when the place does.
--
-- THE ORDER OF THE LOCKS, everywhere from here on: a Health ID being made takes
-- the advisory lock 'outreach-health-id:<registration>', then the registration
-- FOR KEY SHARE. A correction of the age (0180) takes the registration FOR NO
-- KEY UPDATE, then the advisory lock: the two row locks don't exclude each
-- other, so neither waits for the other in a circle. A removal by support takes
-- the registration FOR UPDATE and never the advisory lock. The clean-up takes
-- both and waits for neither.
--
-- Each change is an exact replacement in the function's own text, its md5
-- pinned before and after. CREATE OR REPLACE keeps owner, ACL, SECURITY DEFINER
-- and search_path.
--
-- PRECONDITIONS (55000 or 42501, nothing applied): the five functions as 0181
-- left them; the applier may act as their owner.
--
-- LOCKS: none on a table. OLD SERVICES ON THIS SCHEMA work unchanged, and no
-- service has to be released with it: every answer is one identity-api knows.
--
-- RENUMBERING: no function's text names this number; only this file does.
--
-- UNDO (a migration, only if the owner signs it): the five functions' texts
-- before this file. Nothing depends on the new ones.

do $$
declare
  -- function, md5 before, md5 after, the text replaced, the text in its place
  change text[];
  target regprocedure;
  definition text;
  advisory constant text :=
    E'  perform pg_advisory_xact_lock(hashtextextended(\'outreach-health-id:\' || requested_case_id::text, 0));\n';
  registration constant text :=
    E'  -- And the registration: a removal by support is then wholly before this, or waits for it.\n'
    || E'  perform 1 from outreach.registration_cases case_row where case_row.id = requested_case_id for key share;\n';
  changes constant text[] := array[
    array['identity.sweep_expired_outreach_registrations(integer)',
      'c6a26911173402fe2152fb662c26e65b', 'db0b9d7501dfd06f4b23d30ae7b8f96a',
      E'  loop\n    if outreach.redact_registration_case(candidate.id, \'retention\',\n',
      E'  loop\n'
      || E'    -- Not one that somebody is working on now, and not one that has got a Health ID meanwhile. The registration\n'
      || E'    -- first, then the lock a Health ID is made under; it waits for neither, so nobody waits for it in a circle.\n'
      || E'    -- What is left out is due again at the next run.\n'
      || E'    perform 1 from outreach.registration_cases case_row where case_row.id = candidate.id for update skip locked;\n'
      || E'    if not found then\n      continue;\n    end if;\n'
      || E'    if not pg_try_advisory_xact_lock(hashtextextended(\'outreach-health-id:\' || candidate.id::text, 0)) then\n'
      || E'      continue;\n    end if;\n'
      || E'    if exists (select 1 from identity.outreach_registration_health_ids link\n'
      || E'                where link.registration_case_id = candidate.id) then\n      continue;\n    end if;\n'
      || E'    if outreach.redact_registration_case(candidate.id, \'retention\',\n'],
    array['identity.outreach_health_id_start(uuid,uuid,text,character,bytea,character,text,character,text,integer,integer)',
      '5fb183edf3556acbbdf153a48d85e38a', 'e533fbc1c6bdb6f178046ef954c3a19f', advisory, advisory || registration],
    array['identity.outreach_health_id_confirm(uuid,uuid,character,text,text)',
      'c1ef5448c5b74d8d0e99468e8c9729cd', '3734dc6e75fdab5c14886af39dcf4996', advisory, advisory || registration],
    array['identity.outreach_health_id_create_unclaimed(uuid,text,bytea,character,text,character,text,text)',
      '6d0fa1f46802e5a89bad8c259fd89323', 'df35d0117fcb5a328d09446ef9faa017', advisory, advisory || registration],
    array['identity.outreach_invitation_for_link(uuid,character)',
      '9d1a5bfca37466e8c44a58d7e43ada6c', 'e3cf4b878a59d2b0f6ace840b68946b6',
      E'  elsif coalesce(outreach.organiser_tenant_state(invitation.facility_id), \'suspended\') = \'suspended\' then\n',
      E'  -- Paused, or its place is switched off: nobody could open the group.\n'
      || E'  elsif coalesce(outreach.organiser_tenant_state(invitation.facility_id), \'suspended\') = \'suspended\'\n'
      || E'     or not exists (select 1 from identity.facilities facility\n'
      || E'                      join identity.organizations organization on organization.id = facility.organization_id\n'
      || E'                     where facility.id = invitation.facility_id and facility.active and organization.active) then\n']];
begin
  foreach change slice 1 in array changes loop
    target := to_regprocedure(change[1]);
    if target is null then
      raise exception using errcode = '55000', message = format('0184: %s is missing; 0001-0181 must be applied first', change[1]);
    end if;
    if (select md5(proc.prosrc) from pg_proc proc where proc.oid = target) is distinct from change[2] then
      raise exception using errcode = '55000', message = format('0184: %s is not as 0181 left it; nothing applied', change[1]);
    end if;
    if not pg_has_role(current_user, (select proc.proowner from pg_proc proc where proc.oid = target), 'USAGE') then
      raise exception using errcode = '42501', message = format('0184: the applier (%s) must be able to act as the owner of %s',
        current_user, change[1]);
    end if;
  end loop;
  foreach change slice 1 in array changes loop
    target := to_regprocedure(change[1]);
    definition := pg_get_functiondef(target);
    if length(definition) - length(replace(definition, change[4], '')) <> length(change[4]) then
      raise exception using errcode = '55000', message = format('0184: the text to replace is not in %s exactly once', change[1]);
    end if;
    execute replace(definition, change[4], change[5]);
    if (select md5(proc.prosrc) from pg_proc proc where proc.oid = target) is distinct from change[3] then
      raise exception using errcode = '55000', message = format('0184: %s is not as this file makes it', change[1]);
    end if;
  end loop;
end
$$;

\set ON_ERROR_STOP on
-- QA class B item B3 (provisional 0221): a QA outreach group creates Health
-- IDs to any email, everything it creates sealed QA, its duplicate flags on
-- its own side, the outreach counts without QA, G11q on the future claim, and
-- the off switch qa_external_mail_enabled (seeded off).
-- The file itself, run as written (psql \ir), the way the runner runs it
-- inside its transaction. Rollback-only, apart from the dblink extension
-- below. On a migrated database 0221 has run already. Every case stops the
-- suite when it fails. Run as the superuser and as the NOSUPERUSER migrator
-- that owns everything; the cases only a superuser can run (a second
-- session, another owner, another applier, the row-level security reads)
-- are skipped with an echo, and the commands run as Identity's runtime role
-- in each member's context (as the applier when it cannot take that role).
--   1. locks (superuser, dblink): with every other table the bodies use held
--      ACCESS EXCLUSIVE by a second session, 0221 takes its locks at once;
--      with identity.outreach_health_id_claims written by another session
--      (ROW EXCLUSIVE), platform.control_settings read by one, or one of the
--      five tables it locks in ACCESS SHARE
--      mode held, it tries for about 5 seconds (timed) and refuses with 55P03
--      "0221: ... stayed busy for 5 seconds; nothing applied; run the release
--      again at a quieter time", or at once ("... so it does not wait; ...")
--      when this transaction already holds another file's strong lock;
--   2. a second run answers "0221: already applied" and changes nothing;
--      0221's locks, measured from a transaction that holds no table lock yet
--      (0221 taken away and applied again in a savepoint): exactly the
--      header's list;
--   3. 0221 taken away for this transaction (G11q's trigger and function
--      dropped, the three other new functions dropped, the control's row
--      and key taken away, the ten bodies back
--      to their before-md5s by the reverse replacement, their comments
--      back): half states and every
--      precondition (markers, 0218 missing, each body, each pinned function,
--      SECURITY DEFINER, search_path, volatility, EXECUTE for PUBLIC, with
--      grant option or for one runtime only, the members table, the claims'
--      columns, a Health ID link, code or claim at a QA or demo group, a QA
--      group's invitation outside the owner's domain, the owner's EXECUTE on
--      a helper, the control's key CHECK and its rows, and, superuser only, another owner and an applier that does
--      not inherit the owner) refuse, nothing applied; and with no grant at
--      all on the ten bodies (a fresh build, before runtime-grants.sql) it
--      applies;
--   4. 0221 applies on the before bodies with the groups and registrations in
--      place, adding no lock outside the header's list; the bodies, settings,
--      comments and trigger the migrated database had; near-complete states
--      are not "already applied";
--  4s. the switch as 0221 seeds it, off: the QA group invites and sends codes
--      to the owner's test addresses only (SEALED_QA_EXTERNAL_MAIL_OFF,
--      nothing written; a moved invitation too); a real group and the
--      no-contact path are not touched; an invitation and a code sent outside
--      before it was switched off can't be used, nothing created, cancelled
--      or counted, and work again when it is on; a replay is answered; a
--      control that can't be read counts as off; and
--      identity.outreach_invitation_test_group (the page's "this is a test");
--      then it is switched on for the rest;
--   5. at a QA group (its organiser started it, so G8q sealed it): the
--      registration read, a code to an outside address, confirmation (the
--      account and patient sealed, sealedQa in audit, a replay), the
--      no-contact path with and without a phone (the patient sealed, no
--      account), the counts (QA left out), the platform overview and 0170's
--      summary unchanged; G9q (any address, a moved one too) and a new
--      outside helper's acceptance (and an owner's-domain one's, which then
--      starts a sealed QA group: its account sealed QA, its membership,
--      role and invitation; then refused at a real group), and that helper
--      refused a QA group of its own (Q2 option (b), G8q), nothing written;
--   6. refusals: the demo group and a hospital's campaign (NOT_AVAILABLE,
--      nothing written; G9q at the demo group), EMAIL_TAKEN across sides
--      (global), PHONE_TAKEN per side (Q4 option B, O8: the other side's
--      patient's phone is not taken, the own side's is; and
--      identity.outreach_phone_taken run word for word as identity-api runs
--      it, as the system actor only, a null facility refused; a demo
--      patient's phone taken at a real group, not at a QA group), G11q
--      (SEALED_QA_BOUNDARY both ways, a moved claim; the
--      same side and no account pass), an existing login accepting across
--      sides (SEALED_QA_MEMBERSHIP_REFUSED), and the seal's order and
--      transaction (suite-only triggers on the link: the members are written
--      before it; a failure there leaves nothing; and on memberships: the new
--      helper's account is sealed before its membership);
--   7. cross-side leakage, both ways: the claims flag, the name-and-sex flag
--      (a demo patient counting at a real group as before), the desks'
--      registration reads and 0218's "No such patient" answer, the shared
--      email cap;
--   8. the demo and 9. a real group unchanged (no member row, audit keys
--      exact, the flags, the counts);
--  10. the callers: EXECUTE on the ten bodies as before, G11q's function and
--      identity.sealed_qa_mail_off for no role, identity.outreach_phone_taken
--      and identity.outreach_invitation_test_group for the Identity runtime
--      only, no runtime privilege on the members table.
-- Fictional data only; ids start e221.
-- In 3, the owner's EXECUTE on a helper (3zh-3zic) is skipped with an echo when the owner is a superuser (npm run
-- acceptance:container:database migrates as one): has_function_privilege always passes for a superuser. The applier
-- cases (superuser pass) include one that inherits the owner but may not SET ROLE to it (3zla).
set plpgsql.variable_conflict = error;

select (select rolsuper from pg_roles where rolname = current_user) as qo_superuser,
       exists (select 1 from pg_available_extensions where name = 'dblink')
         and (select rolsuper from pg_roles where rolname = current_user) as qo_dblink_usable,
       not exists (select 1 from pg_extension where extname = 'dblink') as qo_dblink_create,
       pg_has_role(current_user, 'hid_identity_api_runtime', 'SET') as qo_as_runtime \gset
-- dblink is created before the transaction and dropped again at the end.
\if :qo_dblink_usable
\if :qo_dblink_create
create extension dblink with schema public;
\endif
\endif

begin;

\set run0221 '\\set ON_ERROR_STOP off \\set ON_ERROR_ROLLBACK on \\set QUIET on \\set LAST_ERROR_SQLSTATE 00000 \\set LAST_ERROR_MESSAGE applied \\ir ../../database/migrations/0221_qa_outreach_external_email.sql \\set QUIET off \\set ON_ERROR_ROLLBACK off \\set ON_ERROR_STOP on'

-- A case: stops the suite at once when it fails.
create function pg_temp.expect(case_name text, expected text, actual text) returns void language plpgsql as $$
begin
  if expected is distinct from coalesce(actual, 'null') then
    raise exception 'qa outreach migration suite failed: %: expected [%] got [%]', case_name, expected,
      coalesce(actual, 'null');
  end if;
  raise notice 'qaout suite: % passed', case_name;
end
$$;
-- The runner's test for a file's own busy refusal (dry-run-attempts.mjs), or the answer.
create function pg_temp.answer(sqlstate text, message text) returns text language sql immutable as $$
  select case when sqlstate = '55P03' and message ~ '^0221: '
                   and message ~ '(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time$'
              then 'busy refusal: ' || substring(message from '(so it does not wait|stayed busy for 5 seconds)')
              when sqlstate = '00000' then 'applied'
              else sqlstate || ' ' || message end;
$$;
-- The bodies 0221 replaces (key, signature, md5 before and after), and what it creates.
create function pg_temp.keys() returns text[] language sql immutable as $$
  select array['registration', 'confirm', 'unclaimed', 'counts', 'invitations', 'accept', 'organisations', 'start',
               'link', 'controls'];
$$;
create function pg_temp.targets() returns text[] language sql immutable as $$
  select array['identity.outreach_health_id_registration(uuid)',
    'identity.outreach_health_id_confirm(uuid,uuid,character,text,text)',
    'identity.outreach_health_id_create_unclaimed(uuid,text,bytea,character,text,character,text,text)',
    'identity.outreach_health_id_counts()', 'identity.outreach_invitations_sealed_qa()',
    'identity.accept_outreach_invitation_with_password(uuid,character,text)',
    'identity.outreach_organisations_sealed_qa()',
    'identity.outreach_health_id_start(uuid,uuid,text,character,bytea,character,text,character,text,integer,integer)',
    'identity.outreach_invitation_for_link(uuid,character)', 'platform.control_enabled(text)'];
$$;
create function pg_temp.pins() returns text[] language sql immutable as $$
  select array[['772f6654bde3f94dae34dc97b7fd6ae6', '6d7a700575f4e17185ca045f018c04c7'],
               ['c1ef5448c5b74d8d0e99468e8c9729cd', '2411b200caf850fd6f206e381323a919'],
               ['6d0fa1f46802e5a89bad8c259fd89323', '072a5e461582f4ca4c9508cff2be193d'],
               ['6286747f6d5ddefe8724d0620b446d4e', 'aa571938bf3f23b8cad991fb77182660'],
               ['e97e97d131e1f9f1258f66bc9229dcb9', '6c45af220c5974fb16ba497652b5f1c7'],
               ['6f0954edf65482c8e36d66016ec9ac10', 'e108eb3ad54c0c085f74ea60fe53484f'],
               ['aada36d064ca721cbc6eddb0b6ee2497', 'd565431fee8ab275e1ca78af926cb24c'],
               ['5fb183edf3556acbbdf153a48d85e38a', 'd4214f1bbb20ab17634f7e0fa406631b'],
               ['9d1a5bfca37466e8c44a58d7e43ada6c', 'f830b9a970d99a72b66c4423d3f19a2e'],
               ['3fe37993cd36970f2d957d29b8bc39f3', '4cd929c6639ed3a076decb0a9333772a']];
$$;
create function pg_temp.new_functions() returns text[] language sql immutable as $$
  select array['identity.outreach_health_id_claims_sealed_qa()', 'identity.outreach_phone_taken(uuid,character[])',
    'identity.sealed_qa_mail_off(uuid,text)', 'identity.outreach_invitation_test_group(uuid,character)'];
$$;
-- The comments the ten bodies had before 0221 (0119's and 0120's; G9q, the acceptance, G8q, the link read and
-- platform.control_enabled had none).
create function pg_temp.before_comments() returns text[] language sql immutable as $$
  select array[
    '0119: the outreach registration a volunteer may create a Health ID from (name, sex, age, phone, the group''s name, or the Health ID already created), at the volunteer''s facility and in a campaign they are a member of (checked here and by row-level security). Refuses 42501 OUTREACH_REGISTRATION_NOT_FOUND (not visible, or no outreach.registration.write), 55000 OUTREACH_REGISTRATION_REDACTED, 42501 OUTREACH_HEALTH_ID_NOT_AVAILABLE (not an outreach group, or a sealed demo or QA one), 55000 OUTREACH_ORGANISER_SUSPENDED.',
    '0119: checks an outreach Health ID code and, when right, creates the account (no password, pending_reset, email verified), the patient (the registration''s name and sex; the verified email; no phone, no date of birth), its Health ID identifier and CONTACT_VERIFIED assurance, the registration''s Health ID record and one audit row (ids only). Answers an outcome (created, replayed, invalid, expired, too_many_tries) so that a failed attempt is counted; raises the refusals of identity.outreach_health_id_registration, 23505 OUTREACH_HEALTH_ID_ALREADY_CREATED / _EMAIL_TAKEN, 23514 _UNDER_18 / _NAME_INVALID (a name with nothing printable). The registration''s phone, never proven, is not stored on the Health ID, so it never blocks the number''s real owner; the person adds a phone later in the app.',
    '0120: creates a Health ID from an outreach registration for a person with no email (and possibly no phone): the patient (name and sex; no contact, no date of birth), its Health ID identifier, the registration''s Health ID record (created_via unclaimed; possible_duplicate when the phone is on another live unclaimed Health ID''s claim or, with no phone, an active patient has the same name and sex) and the claim: the code''s keyed HMAC (180 days, 5 attempts) and the registration''s unproven phone, kept off the patient so it never blocks the number''s real owner. No account and no contact-verified assurance: nobody can sign in until it is claimed. One audit row (ids and the phoneOnRecord flag only; never the duplicate flag, which facility audit readers would see). Refuses as identity.outreach_health_id_eligible does (incl. 23505 OUTREACH_HEALTH_ID_ALREADY_CREATED with the Health ID in detail, never the claim code), 23505 OUTREACH_HEALTH_ID_PHONE_TAKEN (the phone is on a real patient), 22023 OUTREACH_HEALTH_ID_REQUEST_INVALID.',
    '0120: counts of Health IDs created at outreach (with a verified email; with no contact; of those, not yet claimed, including expired or attempt-exhausted claims; flagged as a possible duplicate). Counts only. Identity runtime; refuses 42501 PLATFORM_ADMIN_REQUIRED unless the session account holds platform.admin.access (the route checks it too).',
    null, null, null,
    '0119: a new email code for creating a Health ID from an outreach registration (the volunteer''s session). Answers the same for any email (an email already in use is refused only at confirmation, after the proof); refuses the registration''s phone already on a Health ID (23505 OUTREACH_HEALTH_ID_PHONE_TAKEN, never whose), more than 3 codes for the registration in 24 hours (P0001 OUTREACH_HEALTH_ID_TOO_MANY_CODES, detail daily) or one within 60 seconds (detail cooldown:<seconds>), a request id already used (55000 OUTREACH_HEALTH_ID_REQUEST_USED), and every refusal of identity.outreach_health_id_registration. One audit row (counts only).',
    null, null
  ]::text[];
$$;
-- The controls before 0221, in the CHECK's order.
create function pg_temp.control_keys() returns text[] language sql immutable as $$
  select array['patient_portal_enabled', 'provider_portal_enabled', 'outreach_portal_enabled', 'maintenance_mode',
    'uploads_enabled', 'break_glass_enabled', 'provider_self_service_enabled', 'staff_invitations_enabled',
    'cross_facility_orders_enabled', 'cross_facility_route_access_enabled', 'outreach_organiser_signup_enabled',
    'appointment_sms_reminders_enabled'];
$$;
-- Where 0221 stands: each body before, after or other, whether its new functions and G11q's enabled trigger exist, and
-- whether the control's key CHECK is exactly 0221's.
create function pg_temp.made0221() returns text language sql as $$
  select string_agg(keyed.key || ' ' || case md5(proc.prosrc) when (pg_temp.pins())[keyed.n][1] then 'before'
                                          when (pg_temp.pins())[keyed.n][2] then 'after' else 'other' end,
                    ', ' order by keyed.n)
         || ', functions ' || (select count(*) from unnest(pg_temp.new_functions()) made(signature)
                                where to_regprocedure(made.signature) is not null)
         || ', trigger ' || (select count(*) from pg_trigger trigger_row
                              where trigger_row.tgname = 'outreach_health_id_claims_sealed_qa'
                                and trigger_row.tgenabled = 'O')
         || ', control key ' || (select count(*) from pg_constraint constraint_row
                                  where constraint_row.conrelid = 'platform.control_settings'::regclass
                                    and pg_get_constraintdef(constraint_row.oid)
                                        = 'CHECK ((control_key = ANY (ARRAY[' || (select string_agg(quote_literal(listed.key)
                                            || '::text', ', ' order by listed.n)
                                            from unnest(pg_temp.control_keys() || 'qa_external_mail_enabled'::text)
                                                   with ordinality listed(key, n)) || '])))')
    from unnest(pg_temp.keys()) with ordinality keyed(key, n)
    join pg_proc proc on proc.oid = to_regprocedure((pg_temp.targets())[keyed.n]);
$$;
create function pg_temp.applied_state() returns text language sql immutable as $$
  select 'registration after, confirm after, unclaimed after, counts after, invitations after, accept after, '
         || 'organisations after, start after, link after, controls after, functions 4, trigger 1, control key 1';
$$;
create function pg_temp.before_state() returns text language sql immutable as $$
  select 'registration before, confirm before, unclaimed before, counts before, invitations before, accept before, '
         || 'organisations before, start before, link before, controls before, functions 0, trigger 0, control key 0';
$$;
-- The bodies (md5), owners, ACLs, SECURITY DEFINER, volatility, language and settings, and comments (md5) of the
-- replaced and the created functions; the claims table's triggers.
create function pg_temp.bodies() returns text language sql as $$
  select string_agg(coalesce(md5(proc.prosrc), 'missing'), ',' order by signature.n)
    from unnest(pg_temp.targets() || pg_temp.new_functions()) with ordinality signature(name, n)
    left join pg_proc proc on proc.oid = to_regprocedure(signature.name);
$$;
create function pg_temp.settings() returns text language sql as $$
  select string_agg(coalesce(proc.proowner::regrole::text || ':' || coalesce(proc.proacl::text, '') || ':'
                    || proc.prosecdef || ':' || proc.provolatile::text || ':' || proc.prolang::regproc::text || ':'
                    || coalesce(proc.proconfig::text, ''), 'missing'), ',' order by signature.n)
    from unnest(pg_temp.targets() || pg_temp.new_functions()) with ordinality signature(name, n)
    left join pg_proc proc on proc.oid = to_regprocedure(signature.name);
$$;
create function pg_temp.comments() returns text language sql as $$
  select string_agg(md5(coalesce(obj_description(to_regprocedure(signature.name), 'pg_proc'), '')), ','
                    order by signature.n)
    from unnest(pg_temp.targets() || pg_temp.new_functions()) with ordinality signature(name, n);
$$;
create function pg_temp.triggers() returns text language sql as $$
  select coalesce(string_agg(trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid), '; '
                             order by trigger_row.tgname collate "C"), 'none')
    from pg_trigger trigger_row
   where trigger_row.tgrelid = 'identity.outreach_health_id_claims'::regclass and not trigger_row.tgisinternal;
$$;
-- identity.sealed_qa_members' owner, ACL, row-level security, policies and triggers, in one line.
create function pg_temp.members_table() returns text language sql as $$
  select relation.relowner::regrole::text || ' ' || coalesce(relation.relacl::text, '') || ' '
         || relation.relrowsecurity || '/' || relation.relforcerowsecurity || ' '
         || (select string_agg(policy.polname || ':' || policy.polcmd::text || ':' || policy.polroles::text || ':'
                               || pg_get_expr(policy.polqual, policy.polrelid) || ':'
                               || pg_get_expr(policy.polwithcheck, policy.polrelid), ';' order by policy.polname)
               from pg_policy policy where policy.polrelid = relation.oid) || ' '
         || (select string_agg(trigger_row.tgname || ':' || trigger_row.tgenabled::text, ';' order by trigger_row.tgname)
               from pg_trigger trigger_row where trigger_row.tgrelid = relation.oid and not trigger_row.tgisinternal)
    from pg_class relation where relation.oid = 'identity.sealed_qa_members'::regclass;
$$;
-- 0221's replacements, word for word as the file holds them: the body's key, the text found, the text put in its
-- place.
create function pg_temp.edits() returns text[] language sql immutable as $$
  select array[
    -- (0221's edits array, as the file holds it)
    -- O1 the registration read.
    ['registration',
     E'  tenant_state text;\n  qa boolean := false;\nbegin\n',
     E'  tenant_state text;\nbegin\n'],
    ['registration',
     E'  if to_regprocedure(''identity.sealed_qa_facility(uuid)'') is not null then\n'
     || E'    execute ''select identity.sealed_qa_facility($1)'' into qa using registration.facility_id;\n'
     || E'  end if;\n'
     || E'  if tenant_state is null or identity.sealed_demo_facility(registration.facility_id) or coalesce(qa, false) then\n',
     E'  -- The sealed demo makes no Health ID at outreach. A QA group does, on its own side: what it creates is sealed\n'
     || E'  -- QA, and its duplicate checks read QA records only.\n'
     || E'  if tenant_state is null or identity.sealed_demo_facility(registration.facility_id) then\n'],
    -- O2 the confirmation.
    ['confirm',
     E'  clean_name text;\nbegin\n'
     || E'  select * into registration from identity.outreach_health_id_registration(requested_case_id);\n',
     E'  clean_name text;\n'
     || E'  qa_group boolean; -- a QA group: the account and patient it creates are sealed QA members\n'
     || E'begin\n'
     || E'  select * into registration from identity.outreach_health_id_registration(requested_case_id);\n'
     || E'  qa_group := identity.sealed_qa_facility(registration.facility_id);\n'],
    ['confirm',
     E'    ''hid-outreach-health-id'', ''active'');\n  insert into identity.patient_identifiers',
     E'    ''hid-outreach-health-id'', ''active'');\n'
     || E'  -- At a QA group the new account and patient are sealed QA members, in this transaction and before anything\n'
     || E'  -- else refers to them, as an unknown record made at a QA facility is.\n'
     || E'  if qa_group then\n'
     || E'    insert into identity.sealed_qa_members (member_kind, member_id)\n'
     || E'    values (''account'', new_account), (''patient'', new_patient);\n'
     || E'  end if;\n'
     || E'  insert into identity.patient_identifiers'],
    ['confirm',
     E'    jsonb_build_object(''channel'', ''email'', ''contactVerified'', true));\n',
     E'    jsonb_build_object(''channel'', ''email'', ''contactVerified'', true)\n'
     || E'    -- A QA group''s Health ID says so; a real group''s keeps exactly its keys.\n'
     || E'    || case when qa_group then jsonb_build_object(''sealedQa'', true) else ''{}''::jsonb end);\n'],
    -- O3 the no-contact path.
    ['unclaimed',
     E'  claim_expiry timestamptz := clock_timestamp() + interval ''180 days'';\nbegin\n'
     || E'  select * into registration from identity.outreach_health_id_registration(requested_case_id);\n',
     E'  claim_expiry timestamptz := clock_timestamp() + interval ''180 days'';\n'
     || E'  qa_group boolean; -- a QA group: the patient it creates is a sealed QA member, its duplicates QA records only\n'
     || E'begin\n'
     || E'  select * into registration from identity.outreach_health_id_registration(requested_case_id);\n'
     || E'  qa_group := identity.sealed_qa_facility(registration.facility_id);\n'],
    ['unclaimed',
     E'        and claim.failed_attempts < claim.max_attempts);\n',
     E'        and claim.failed_attempts < claim.max_attempts\n'
     || E'        -- Only a claim on this group''s side: a QA patient''s at a QA group, any other at a real group.\n'
     || E'        and identity.sealed_qa_patient(claim.patient_id) = qa_group);\n'],
    ['unclaimed',
     E'        and patient.gender is not distinct from registration.sex and patient.status = ''active'');\n',
     E'        and patient.gender is not distinct from registration.sex and patient.status = ''active''\n'
     || E'        -- Only a patient on this group''s side: QA patients at a QA group; at a real group every patient but a\n'
     || E'        -- QA one (a demo patient counts, as before).\n'
     || E'        and identity.sealed_qa_patient(patient.id) = qa_group);\n'],
    ['unclaimed',
     E'    registration.sex, null, ''hid-outreach-health-id'', ''active'');\n',
     E'    registration.sex, null, ''hid-outreach-health-id'', ''active'');\n'
     || E'  -- At a QA group the new patient is a sealed QA member, in this transaction and before anything refers to it.\n'
     || E'  -- It has no account until it is claimed; the claim must seal that account first (G11q refuses otherwise).\n'
     || E'  if qa_group then\n'
     || E'    insert into identity.sealed_qa_members (member_kind, member_id) values (''patient'', new_patient);\n'
     || E'  end if;\n'],
    ['unclaimed',
     E'    jsonb_build_object(''channel'', ''none'', ''phoneOnRecord'', requested_phone_lookup_hmac is not null));\n',
     E'    jsonb_build_object(''channel'', ''none'', ''phoneOnRecord'', requested_phone_lookup_hmac is not null)\n'
     || E'    -- A QA group''s Health ID says so; a real group''s keeps exactly its keys.\n'
     || E'    || case when qa_group then jsonb_build_object(''sealedQa'', true) else ''{}''::jsonb end);\n'],
    -- O4 the counts.
    ['counts',
     E'    from identity.outreach_registration_health_ids link;\n',
     E'    from identity.outreach_registration_health_ids link\n'
     || E'   -- The sealed QA tenant''s groups are test groups: not counted, as the platform overview leaves QA out.\n'
     || E'   where (link.facility_id = any ((select identity.sealed_qa_ids(''facility''))::uuid[])) is not true;\n'],
    -- O5 G9q, and O10's switch.
    ['invitations',
     E'  if identity.sealed_qa_facility(new.facility_id) and not identity.sealed_qa_recipient(new.invitee_email) then\n',
     E'  -- While mail to outside addresses is switched off, a QA outreach group invites the owner''s test addresses only;\n'
     || E'  -- otherwise any address.\n'
     || E'  if identity.sealed_qa_mail_off(new.facility_id, new.invitee_email) then\n'
     || E'    raise exception using errcode = ''55000'', message = ''SEALED_QA_EXTERNAL_MAIL_OFF'';\n'
     || E'  end if;\n'
     || E'  -- The sealed demo invites no one: no demo outreach group can exist\n'
     || E'  -- today, so this is never reached; a file that makes one gives this refusal words of its own.\n'
     || E'  if identity.sealed_demo_facility(new.facility_id) then\n'],
    -- O6 the acceptance with a password (a new account).
    ['accept',
     E'    ''active'', ''hid'');\n  insert into identity.staff (',
     E'    ''active'', ''hid'');\n'
     || E'  -- A QA outreach group''s new helper is a sealed QA account, in this transaction and before its staff record and\n'
     || E'  -- membership refer to it; the seal on memberships then admits it at the QA group.\n'
     || E'  if identity.sealed_qa_facility((found_link.invitation).facility_id) then\n'
     || E'    insert into identity.sealed_qa_members (member_kind, member_id) values (''account'', new_account);\n'
     || E'  end if;\n'
     || E'  insert into identity.staff ('],
    -- G8q (Q2 option (b)): who may start a QA group.
    ['organisations',
     E'  if identity.sealed_qa_account(new.organiser_account_id) then\n',
     E'  if identity.sealed_qa_account(new.organiser_account_id) then\n'
     || E'    -- A new QA group is started from an owner''s-domain login only: an outside helper, made a QA login by a QA\n'
     || E'    -- group''s invitation, helps there and starts none.\n'
     || E'    if not coalesce(identity.sealed_qa_recipient((select account.email from auth.accounts account\n'
     || E'                                                   where account.id = new.organiser_account_id)), false) then\n'
     || E'      raise exception using errcode = ''42501'', message = ''SEALED_QA_ORGANISER_REFUSED'';\n'
     || E'    end if;\n'],
    -- O8 (Q4 option B): PHONE_TAKEN on the group's own side, at the code start and on the no-contact path.
    ['start',
     E'  if exists (select 1 from identity.patients patient where patient.phone_lookup_hmac = requested_phone_lookup_hmac) then\n',
     E'  -- Only a patient on the group''s side of the seals: a QA patient at a QA group, any other at a real group.\n'
     || E'  if exists (select 1 from identity.patients patient where patient.phone_lookup_hmac = requested_phone_lookup_hmac\n'
     || E'               and identity.sealed_qa_patient(patient.id) = identity.sealed_qa_facility(registration.facility_id)) then\n'],
    ['unclaimed',
     E'    if exists (select 1 from identity.patients patient where patient.phone_lookup_hmac = requested_phone_lookup_hmac) then\n',
     E'    -- Only a patient on this group''s side of the seals: a QA patient at a QA group, any other at a real group.\n'
     || E'    if exists (select 1 from identity.patients patient where patient.phone_lookup_hmac = requested_phone_lookup_hmac\n'
     || E'                 and identity.sealed_qa_patient(patient.id) = qa_group) then\n'],
    -- O10 the off switch: the code start, the confirmation, the invitation's link and the control's key.
    ['start',
     E'  -- A request id already used (a retried request whose code then failed or\n',
     E'  -- While mail to outside addresses is switched off, a QA group''s code goes to the owner''s test addresses only.\n'
     || E'  if identity.sealed_qa_mail_off(registration.facility_id, normalized_email) then\n'
     || E'    raise exception using errcode = ''55000'', message = ''SEALED_QA_EXTERNAL_MAIL_OFF'';\n'
     || E'  end if;\n'
     || E'  -- A request id already used (a retried request whose code then failed or\n'],
    ['confirm',
     E'  perform identity.outreach_health_id_eligible(requested_case_id);\n',
     E'  perform identity.outreach_health_id_eligible(requested_case_id);\n'
     || E'  -- A code sent to an outside address before that mail was switched off: nothing is created and no attempt is\n'
     || E'  -- counted, so it works again if it is switched on before the code expires.\n'
     || E'  if identity.sealed_qa_mail_off(registration.facility_id, normalized_email) then\n'
     || E'    raise exception using errcode = ''55000'', message = ''SEALED_QA_EXTERNAL_MAIL_OFF'';\n'
     || E'  end if;\n'],
    ['link',
     E'    answer := ''group_unavailable'';\n  else\n',
     E'    answer := ''group_unavailable'';\n'
     || E'  -- A QA group''s invitation sent to an outside address before that mail was switched off: it stays pending and\n'
     || E'  -- works again if it is switched on before the invitation expires.\n'
     || E'  elsif identity.sealed_qa_mail_off(invitation.facility_id, invitation.invitee_email) then\n'
     || E'    answer := ''qa_external_mail_off'';\n'
     || E'  else\n'],
    ['controls',
     E'    ''outreach_organiser_signup_enabled'',''appointment_sms_reminders_enabled''\n  ) then\n',
     E'    ''outreach_organiser_signup_enabled'',''appointment_sms_reminders_enabled'',\n'
     || E'    ''qa_external_mail_enabled''\n  ) then\n']
    -- (end of 0221's edits array)
  ]::text[];
$$;
-- G11q as 0221 writes it.
create function pg_temp.guard_trigger() returns text language sql immutable as $$
  select 'CREATE TRIGGER outreach_health_id_claims_sealed_qa BEFORE INSERT OR UPDATE OF patient_id, claimed_account_id '
    || 'ON identity.outreach_health_id_claims FOR EACH ROW WHEN ((new.claimed_account_id IS NOT NULL)) EXECUTE '
    || 'FUNCTION identity.outreach_health_id_claims_sealed_qa()';
$$;
-- 0221 taken away: G11q's trigger and function dropped, each body from its definition with the replacements
-- reversed (each inserted text found once), the comments back as they were, and the control's row and key taken away
-- (FORCE lifted for it only while it is on, as the file does).
create function pg_temp.drop0221() returns void language plpgsql as $$
declare
  all_edits constant text[] := pg_temp.edits();
  source text;
  was_forced boolean := (select relation.relforcerowsecurity from pg_class relation
                          where relation.oid = 'platform.control_settings'::regclass);
begin
  drop trigger if exists outreach_health_id_claims_sealed_qa on identity.outreach_health_id_claims;
  drop function if exists identity.outreach_health_id_claims_sealed_qa();
  drop function if exists identity.outreach_phone_taken(uuid, char(64)[]);
  drop function if exists identity.sealed_qa_mail_off(uuid, text);
  drop function if exists identity.outreach_invitation_test_group(uuid, char(64));
  if was_forced then
    alter table platform.control_settings no force row level security;
  end if;
  delete from platform.control_settings where control_key = 'qa_external_mail_enabled';
  alter table platform.control_settings drop constraint control_settings_control_key_check;
  execute 'alter table platform.control_settings add constraint control_settings_control_key_check check (control_key in ('
    || (select string_agg(quote_literal(listed.key), ', ' order by listed.n)
          from unnest(pg_temp.control_keys()) with ordinality listed(key, n)) || '))';
  if was_forced then
    alter table platform.control_settings force row level security;
  end if;
  for t in 1 .. array_length(pg_temp.keys(), 1) loop
    source := pg_get_functiondef((pg_temp.targets())[t]::regprocedure);
    for e in reverse array_length(all_edits, 1) .. 1 loop
      continue when all_edits[e][1] <> (pg_temp.keys())[t];
      if (length(source) - length(replace(source, all_edits[e][3], ''))) / length(all_edits[e][3]) <> 1 then
        raise exception 'qaout suite: % does not hold one of 0221''s texts once', (pg_temp.targets())[t];
      end if;
      source := replace(source, all_edits[e][3], all_edits[e][2]);
    end loop;
    execute source;
    execute format('comment on function %s is %L', (pg_temp.targets())[t], (pg_temp.before_comments())[t]);
  end loop;
end
$$;
-- One body with 0221's replacements (all of them, or its first few).
create function pg_temp.apply_edits(target_key text, upto integer default null) returns void language plpgsql as $$
declare
  all_edits constant text[] := pg_temp.edits();
  source text;
  done integer := 0;
begin
  source := pg_get_functiondef((pg_temp.targets())[array_position(pg_temp.keys(), target_key)]::regprocedure);
  for e in 1 .. array_length(all_edits, 1) loop
    continue when all_edits[e][1] <> target_key;
    exit when upto is not null and done >= upto;
    source := replace(source, all_edits[e][2], all_edits[e][3]);
    done := done + 1;
  end loop;
  execute source;
end
$$;
-- A function's text changed at its first match.
create function pg_temp.edit_function(signature text, pattern text, replacement text) returns void
language plpgsql as $$
begin
  execute regexp_replace(pg_get_functiondef(signature::regprocedure), pattern, replacement);
end
$$;
create function pg_temp.table_locks() returns text language sql as $$
  select coalesce(string_agg(namespace.nspname || '.' || relation.relname || ' ' || held.mode, ', '
                             order by namespace.nspname, relation.relname, held.mode), 'none')
    from pg_locks held
    join pg_class relation on relation.oid = held.relation
    join pg_namespace namespace on namespace.oid = relation.relnamespace
   where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
     and relation.relkind in ('r', 'p')
     and namespace.nspname not in ('pg_catalog', 'information_schema')
     and namespace.nspname not like 'pg_temp%' and namespace.nspname not like 'pg_toast%';
$$;

-- 1. Locks. 0221 locks identity.outreach_health_id_claims in SHARE ROW EXCLUSIVE mode, platform.control_settings in
-- ACCESS EXCLUSIVE mode and five tables in ACCESS SHARE mode, NOWAIT, before anything else (on the migrated database it then answers "already applied").
-- lock_timeout makes any other wait fail the case rather than hang the suite.
\if :qo_dblink_usable
set local lock_timeout = '8s';
-- How long since the time read before the run: 'waited' (at least 4.5 s), 'at once' (under 1 s), or the seconds.
create function pg_temp.elapsed(started double precision) returns text language sql as $$
  select case when extract(epoch from clock_timestamp()) - started >= 4.5 then 'waited'
              when extract(epoch from clock_timestamp()) - started < 1 then 'at once'
              else round((extract(epoch from clock_timestamp()) - started)::numeric, 1)::text || ' s' end;
$$;
select pg_temp.expect('1a 0221 is applied and this transaction holds no lock on a table yet',
  pg_temp.applied_state() || ' | none', pg_temp.made0221() || ' | ' || pg_temp.table_locks());
select public.dblink_connect('qo_blocker',
  format('dbname=%s user=%s host=%s port=%s', quote_ident(current_database()), quote_ident(current_user),
         coalesce(nullif(btrim(split_part(current_setting('unix_socket_directories'), ',', 1)), ''), '127.0.0.1'),
         current_setting('port'))) as connected \gset
select public.dblink_exec('qo_blocker', 'begin') as began \gset
select public.dblink_exec('qo_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qo_blocker', 'lock table auth.accounts, identity.patients, identity.patient_identifiers, '
  || 'identity.patient_assurance_states, identity.outreach_organisations, identity.staff, '
  || 'identity.staff_facility_memberships, identity.facilities, identity.organizations, auth.account_roles, '
  || 'outreach.registration_cases, outreach.registration_redactions, outreach.campaigns, outreach.campaign_members, '
  || 'audit.events, platform.control_events in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0221
select pg_temp.expect('1b every other table the bodies use held ACCESS EXCLUSIVE by another session: 0221 takes its locks at once',
  '55000 0221: already applied | at once',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started));
select public.dblink_exec('qo_blocker', 'rollback') as ended \gset
-- A writer of the claims (ROW EXCLUSIVE, as the no-contact path and the scrubs hold it).
select public.dblink_exec('qo_blocker', 'begin') as began \gset
select public.dblink_exec('qo_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qo_blocker', 'lock table identity.outreach_health_id_claims in row exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0221
select pg_temp.expect('1c the claims written by another session: 0221 tries for 5 seconds, then refuses, nothing applied',
  'busy refusal: stayed busy for 5 seconds | waited | ' || pg_temp.applied_state(),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made0221());
select public.dblink_exec('qo_blocker', 'rollback') as ended \gset
-- A reader of a platform control (ACCESS SHARE, as every platform.control_enabled call holds it).
select public.dblink_exec('qo_blocker', 'begin') as began \gset
select public.dblink_exec('qo_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qo_blocker', 'lock table platform.control_settings in access share mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0221
select pg_temp.expect('1ca a platform control read by another session: 0221 tries for 5 seconds, then refuses, nothing applied',
  'busy refusal: stayed busy for 5 seconds | waited | ' || pg_temp.applied_state(),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made0221());
savepoint holding;
lock table ehr.appointments in share mode;
select extract(epoch from clock_timestamp()) as started \gset
:run0221
select pg_temp.elapsed(:started) as elapsed_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1d the same while this transaction holds an earlier file''s lock: 0221 refuses at once',
  'busy refusal: so it does not wait | at once',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'elapsed_holding');
savepoint holding;
lock table ehr.appointments in access exclusive mode;
select extract(epoch from clock_timestamp()) as started \gset
:run0221
select pg_temp.elapsed(:started) as elapsed_holding \gset
rollback to savepoint holding;
select pg_temp.expect('1e the same while this transaction holds an earlier file''s ACCESS EXCLUSIVE lock: 0221 refuses at once',
  'busy refusal: so it does not wait | at once',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || :'elapsed_holding');
select public.dblink_exec('qo_blocker', 'rollback') as ended \gset
-- Each of the five tables locked in ACCESS SHARE mode, held ACCESS EXCLUSIVE (a schema change).
select public.dblink_exec('qo_blocker', 'begin') as began \gset
select public.dblink_exec('qo_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qo_blocker', 'lock table identity.sealed_qa_members in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0221
select pg_temp.expect('1f the members table held by another session: 0221 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started));
select public.dblink_exec('qo_blocker', 'rollback') as ended \gset
select public.dblink_exec('qo_blocker', 'begin') as began \gset
select public.dblink_exec('qo_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qo_blocker', 'lock table identity.sealed_demo_members in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0221
select pg_temp.expect('1g the demo members held by another session: 0221 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started));
select public.dblink_exec('qo_blocker', 'rollback') as ended \gset
select public.dblink_exec('qo_blocker', 'begin') as began \gset
select public.dblink_exec('qo_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qo_blocker', 'lock table identity.outreach_registration_health_ids in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0221
select pg_temp.expect('1h the Health ID links held by another session: 0221 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started));
select public.dblink_exec('qo_blocker', 'rollback') as ended \gset
select public.dblink_exec('qo_blocker', 'begin') as began \gset
select public.dblink_exec('qo_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qo_blocker', 'lock table identity.outreach_health_id_challenges in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0221
select pg_temp.expect('1i the codes held by another session: 0221 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || pg_temp.applied_state(),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made0221());
select public.dblink_exec('qo_blocker', 'rollback') as ended \gset
select public.dblink_exec('qo_blocker', 'begin') as began \gset
select public.dblink_exec('qo_blocker', 'set local lock_timeout = ''3s''') as timed \gset
select public.dblink_exec('qo_blocker', 'lock table identity.outreach_invitations in access exclusive mode') as blocked \gset
select extract(epoch from clock_timestamp()) as started \gset
:run0221
select pg_temp.expect('1j the outreach invitations held by another session: 0221 tries for 5 seconds, then refuses',
  'busy refusal: stayed busy for 5 seconds | waited | ' || pg_temp.applied_state(),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.elapsed(:started) || ' | '
  || pg_temp.made0221());
select public.dblink_exec('qo_blocker', 'rollback') as ended \gset
select public.dblink_disconnect('qo_blocker') as disconnected \gset
\else
\echo 'qaout suite: not a superuser, or no dblink: 1 (the second session) is skipped; 2e and 4b measure the locks'
\endif

-- 2. Already applied.
select pg_temp.expect('2a the migrated database holds 0221', pg_temp.applied_state(), pg_temp.made0221());
select pg_temp.bodies() as bodies_applied \gset
select pg_temp.settings() as settings_applied \gset
select pg_temp.comments() as comments_applied \gset
-- (Printing a table's policies or triggers can open it: read in a savepoint, so 2e sees 0221's own locks.)
savepoint s2;
select pg_temp.members_table() as members_applied \gset
select pg_temp.triggers() as triggers_applied \gset
rollback to savepoint s2;
:run0221
select pg_temp.expect('2b a second run: already applied, nothing changed',
  '55000 0221: already applied | ' || pg_temp.applied_state() || ' | true | true | true',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0221() || ' | '
  || (pg_temp.bodies() = :'bodies_applied')::text || ' | ' || (pg_temp.settings() = :'settings_applied')::text
  || ' | ' || (pg_temp.comments() = :'comments_applied')::text);
select pg_temp.expect('2c the comments say what 0221 does',
  'true|true|true|true|true|true|true|true|true|true|true|true|true|true',
  (strpos(obj_description((pg_temp.targets())[1]::regprocedure, 'pg_proc'), 'A QA group is answered') > 0
   and strpos(obj_description((pg_temp.targets())[1]::regprocedure, 'pg_proc'), 'or the sealed demo)') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.targets())[2]::regprocedure, 'pg_proc'),
                    'the account and the patient are sealed QA members') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.targets())[3]::regprocedure, 'pg_proc'),
                    'each on the group''s own side') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.targets())[4]::regprocedure, 'pg_proc'),
                    'leaving out the sealed QA tenant''s groups') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.targets())[5]::regprocedure, 'pg_proc'),
                    'only the owner''s test addresses while it is off (55000 SEALED_QA_EXTERNAL_MAIL_OFF)') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.targets())[6]::regprocedure, 'pg_proc'),
                    'At a QA outreach group the new account is a sealed QA member') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.targets())[7]::regprocedure, 'pg_proc'),
                    'only a QA login whose email is at the owner''s domain may start one') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.targets())[8]::regprocedure, 'pg_proc'),
                    'already on a Health ID of the group''s own side') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.new_functions())[2]::regprocedure, 'pg_proc'),
                    'EXECUTE for the Identity runtime only') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.new_functions())[1]::regprocedure, 'pg_proc'),
                    'It refuses and never seals') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.targets())[9]::regprocedure, 'pg_proc'),
                    'qa_external_mail_off (a QA group''s invitation') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.targets())[10]::regprocedure, 'pg_proc'),
                    'qa_external_mail_enabled (QA item B3') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.new_functions())[3]::regprocedure, 'pg_proc'),
                    'EXECUTE for no role') > 0)::text
  || '|' || (strpos(obj_description((pg_temp.new_functions())[4]::regprocedure, 'pg_proc'),
                    'EXECUTE for the Identity runtime only') > 0)::text);
select pg_temp.expect('2d G11q: owner only, SECURITY DEFINER, volatile, search_path pg_catalog, pg_temp; its trigger as written, enabled',
  'true | O ' || pg_temp.guard_trigger(),
  ((select count(*) from unnest(pg_temp.new_functions()) made(signature)
      join pg_proc proc on proc.oid = to_regprocedure(made.signature)
     where proc.proacl::text = format('{%s=X/%1$s}', pg_get_userbyid(proc.proowner)) and proc.prosecdef
       and proc.provolatile = 'v' and proc.proconfig = array['search_path=pg_catalog, pg_temp']
       and proc.proowner = (select relation.relowner from pg_class relation
                             where relation.oid = 'identity.sealed_qa_members'::regclass)) = 1)::text
  || ' | ' || (select trigger_row.tgenabled::text || ' ' || pg_get_triggerdef(trigger_row.oid) from pg_trigger trigger_row
                where trigger_row.tgname = 'outreach_health_id_claims_sealed_qa'));

select pg_temp.expect('2da identity.outreach_phone_taken, identity.sealed_qa_mail_off and identity.outreach_invitation_test_group: the members table owner''s, SECURITY DEFINER, stable, search_path pg_catalog, pg_temp; EXECUTE for the owner, and for the Identity runtime on the first and the last only',
  'true | true | true',
  (select string_agg((proc.proacl::text = format(case when made.n = 3 then '{%s=X/%1$s}'
                                                      else '{%s=X/%1$s,hid_identity_runtime=X/%1$s}' end,
                                                 pg_get_userbyid(proc.proowner))
          and proc.prosecdef and proc.provolatile = 's' and proc.proconfig = array['search_path=pg_catalog, pg_temp']
          and proc.proowner = (select relation.relowner from pg_class relation
                                where relation.oid = 'identity.sealed_qa_members'::regclass))::text, ' | ' order by made.n)
     from unnest(pg_temp.new_functions()) with ordinality made(signature, n)
     join pg_proc proc on proc.oid = made.signature::regprocedure
    where made.n > 1));
select pg_temp.expect('2db platform.control_enabled keeps PUBLIC EXECUTE; the link read runs as its caller',
  'true | true',
  (select (proc.proacl::text = format('{=X/%s,%1$s=X/%1$s}', pg_get_userbyid(proc.proowner)) and proc.prosecdef)::text
     from pg_proc proc where proc.oid = (pg_temp.targets())[10]::regprocedure)
  || ' | ' || (select (not proc.prosecdef and proc.proacl::text = format('{%s=X/%1$s}', pg_get_userbyid(proc.proowner)))::text
                 from pg_proc proc where proc.oid = (pg_temp.targets())[9]::regprocedure));

-- 2e. 0221's locks on tables, from a transaction that holds none yet (nothing above keeps one: each run of the file
-- is rolled back, and the reads that open a table are in savepoints). In a savepoint 0221 is taken away (DROP
-- TRIGGER takes ACCESS EXCLUSIVE and ACCESS SHARE on the claims; the bodies' replacement takes no table lock) and
-- applied again, and pg_locks is read before and after; rolling back to the savepoint lets every one of them go.
-- Any ACCESS SHARE the file takes on the claims (its step 1d reads them) is weaker than its SHARE ROW EXCLUSIVE.
-- Taking the control away needs the same strong locks on platform.control_settings as adding it, so of the file's own
-- only ACCESS SHARE shows as added here; 1ca measures its ACCESS EXCLUSIVE (a reader stops it).
select pg_temp.table_locks() as locks_at_start \gset
savepoint clean_locks;
select pg_temp.drop0221();
select pg_temp.table_locks() as locks_taken_away \gset
:run0221
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') as clean_answer,
       pg_temp.table_locks() as locks_applied \gset
rollback to savepoint clean_locks;
select pg_temp.expect('2e from a transaction holding no table lock: 0221 adds SHARE ROW EXCLUSIVE on the claims and ACCESS SHARE on the five it locks up front (and reads the controls, which the undo already holds), nothing else; the rollback lets every lock go',
  'none | identity.outreach_health_id_claims AccessExclusiveLock, identity.outreach_health_id_claims AccessShareLock, '
  || 'platform.control_events RowShareLock, platform.control_settings AccessExclusiveLock, '
  || 'platform.control_settings RowExclusiveLock, platform.control_settings RowShareLock | '
  || 'applied | added identity.outreach_health_id_challenges AccessShareLock, '
  || 'identity.outreach_health_id_claims ShareRowExclusiveLock, identity.outreach_invitations AccessShareLock, '
  || 'identity.outreach_registration_health_ids AccessShareLock, '
  || 'identity.sealed_demo_members AccessShareLock, identity.sealed_qa_members AccessShareLock, '
  || 'platform.control_settings AccessShareLock | '
  || pg_temp.applied_state() || ' | none',
  :'locks_at_start' || ' | ' || :'locks_taken_away' || ' | ' || :'clean_answer' || ' | '
  || (select coalesce('added ' || string_agg(held.lock, ', ' order by held.lock), 'added nothing')
        from unnest(string_to_array(:'locks_applied', ', ')) held(lock)
       where held.lock <> all (string_to_array(:'locks_taken_away', ', '))) || ' | '
  || pg_temp.made0221() || ' | ' || pg_temp.table_locks());

-- The fixtures (as the tables' owner). Fictional accounts (k): 1 the QA organiser and 2 a QA volunteer (sealed QA
-- accounts at the owner's domain), 3 a real organiser and 4 a real volunteer, 5 the organiser of the group marked
-- demo, 6 a real hospital's receptionist, 7 QA Hospital's receptionist (sealed QA), 9 a platform administrator, 10 a
-- real login at the owner's domain (for an acceptance across sides).
create function pg_temp.uid(prefix text, k integer) returns uuid language sql immutable as $$
  select (prefix || '-0000-4000-8000-' || lpad(k::text, 12, '0'))::uuid;
$$;
create temporary table qo_accounts (k integer primary key, subject text, email text, name text, side text,
  role_code text);
insert into qo_accounts values
  (1, 'synthetic:qaout-1', 'e221-organiser@healthidentitydirectory.com', 'Ola Qaorganiser', 'qa', null),
  (2, 'synthetic:qaout-2', 'e221-volunteer@healthidentitydirectory.com', 'Bisi Qavolunteer', 'qa', null),
  (3, 'synthetic:qaout-3', 'qaout-real-organiser@example.invalid', 'Remi Realorganiser', 'real', null),
  (4, 'synthetic:qaout-4', 'qaout-real-volunteer@example.invalid', 'Tobi Realvolunteer', 'real', null),
  (5, 'synthetic:qaout-5', 'qaout-demo-organiser@example.invalid', 'Dayo Demoorganiser', 'real', null),
  (6, 'synthetic:qaout-6', 'qaout-hospital-desk@example.invalid', 'Hauwa Hospitaldesk', 'real', 'receptionist'),
  (7, 'synthetic:qaout-7', 'e221-qa-desk@healthidentitydirectory.com', 'Kemi Qadesk', 'qa', 'receptionist'),
  (9, 'synthetic:qaout-9', 'qaout-admin@example.invalid', 'Ade Admin', 'real', null),
  (10, 'synthetic:qaout-10', 'e221-real-helper@healthidentitydirectory.com', 'Nkem Realhelper', 'real', null);
grant select on qo_accounts to public;
insert into identity.sealed_qa_members (member_kind, member_id)
select 'account', pg_temp.uid('e2210100', account.k) from qo_accounts account where account.side = 'qa';
insert into auth.accounts (id, subject, email, display_name, status, email_verified_at)
select pg_temp.uid('e2210100', account.k), account.subject, account.email, account.name, 'active', clock_timestamp()
  from qo_accounts account;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select pg_temp.uid('e2210200', account.k), pg_temp.uid('e2210100', account.k), account.name, account.email,
       'verified', coalesce(account.role_code, 'outreach_volunteer')
  from qo_accounts account where account.k <> 9;
insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason)
values (gen_random_uuid(), pg_temp.uid('e2210100', 9), 'platform_super_admin', 'platform', 'Synthetic QA outreach suite');
-- Two hospitals: a real one (RH) and QA Hospital (QH, sealed QA), each with its receptionist.
insert into identity.organizations (id, name, slug) values
  (pg_temp.uid('e2210000', 51), 'QA outreach suite real hospital', 'qaout-suite-real-hospital'),
  (pg_temp.uid('e2210000', 61), 'QA outreach suite QA hospital', 'qaout-suite-qa-hospital');
insert into identity.sealed_qa_members (member_kind, member_id) values
  ('organization', pg_temp.uid('e2210000', 61)), ('facility', pg_temp.uid('e2210000', 62));
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  (pg_temp.uid('e2210000', 52), pg_temp.uid('e2210000', 51), 'QA outreach suite real hospital', 'QOS-RH',
   'Africa/Lagos', true, 'verified'),
  (pg_temp.uid('e2210000', 62), pg_temp.uid('e2210000', 61), 'QA outreach suite QA hospital', 'QOS-QH',
   'Africa/Lagos', true, 'verified');
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
select pg_temp.uid('e2210300', account.k), pg_temp.uid('e2210200', account.k), pg_temp.uid('e2210100', account.k),
       pg_temp.uid('e2210000', case account.k when 6 then 51 else 61 end),
       pg_temp.uid('e2210000', case account.k when 6 then 52 else 62 end), 'receptionist', 'receptionist', true, true
  from qo_accounts account where account.k in (6, 7);
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), pg_temp.uid('e2210100', account.k), 'receptionist', 'facility',
       pg_temp.uid('e2210300', account.k), pg_temp.uid('e2210000', case account.k when 6 then 52 else 62 end),
       'Synthetic QA outreach suite role'
  from qo_accounts account where account.k in (6, 7);

-- Three outreach groups, each started by its organiser through "Start an outreach group" (the control on): the QA
-- organiser's "QA Suite Group" (G8q seals it), a real one, and one marked as the sealed demo's (as the outreach
-- Health ID suite's case 6c marks one). Each gets a volunteer where the suite needs one.
do $$
begin
  if not (select role_row.rolsuper or role_row.rolbypassrls from pg_proc proc
            join pg_roles role_row on role_row.oid = proc.proowner
           where proc.oid = 'platform.control_enabled(text)'::regprocedure) then
    alter table platform.control_settings no force row level security;
  end if;
end $$;
update platform.control_settings set enabled = true where control_key = 'outreach_organiser_signup_enabled';
create function pg_temp.as_account(k integer, membership uuid default null, facility uuid default null,
  purpose text default 'direct-care') returns void language sql as $$
  select set_config('app.actor_subject', 'synthetic:qaout-' || k, true),
    set_config('app.membership_id', coalesce(membership::text, ''), true),
    set_config('app.facility_id', coalesce(facility::text, ''), true),
    set_config('app.correlation_id', 'qaout-suite-' || k || '-' || (random() * 1e9)::bigint, true),
    set_config('app.purpose_of_use', purpose, true), set_config('app.patient_id', '', true),
    set_config('app.account_id', '', true), set_config('app.session_id', '', true);
$$;
-- A statement as Identity's runtime role (as the applier when it cannot take that role): 'ok' or its first value,
-- or the SQLSTATE and message. Kept unless it raised.
create function pg_temp.run(statement text) returns text language plpgsql as $$
declare
  answer text;
  error_detail text;
begin
  begin
    if pg_has_role(session_user, 'hid_identity_api_runtime', 'SET') then
      execute 'set local role hid_identity_api_runtime';
    end if;
    execute statement into answer;
    answer := coalesce(answer, 'ok');
    if pg_has_role(session_user, 'hid_identity_api_runtime', 'SET') then
      execute 'reset role';
    end if;
  exception when others then
    get stacked diagnostics error_detail = pg_exception_detail;
    answer := sqlstate || ' ' || sqlerrm || coalesce(' (' || nullif(error_detail, '') || ')', '');
  end;
  return answer;
end
$$;
-- A statement as the suite's owner (the tables' owner, or the superuser): 'ok' or its first value, or the refusal.
create function pg_temp.try(statement text) returns text language plpgsql as $$
declare
  answer text;
begin
  execute statement into answer;
  return coalesce(answer, 'ok');
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
create function pg_temp.start_group(k integer, group_name text) returns text language sql as $$
  select pg_temp.as_account(k, null, null, 'healthcare-operations');
  select pg_temp.run(format($q$select result || ' ' || (organization_id is not null)
      from identity.activate_outreach_organiser_for_account(%L, 'group', null, %L, %L,
        decode(repeat('cd', 32), 'hex'), 'k1')$q$, group_name, identity.outreach_organiser_terms_version(),
      encode(sha256(convert_to('qaout-group-phone-' || k, 'UTF8')), 'hex')));
$$;
grant execute on all functions in schema pg_temp to public;
select pg_temp.expect('f1 the QA organiser starts "QA Suite Group"; the real and the demo organisers start theirs',
  'started true | started true | started true',
  pg_temp.start_group(1, 'QA Suite Group') || ' | ' || pg_temp.start_group(3, 'Suite Real Group') || ' | '
  || pg_temp.start_group(5, 'Suite Marked Group'));
create temporary table qo_groups (label text primary key, organiser integer, organization uuid, facility uuid,
  membership uuid, side text);
insert into qo_groups
select case organisation.organiser_account_id when pg_temp.uid('e2210100', 1) then 'QG'
                                              when pg_temp.uid('e2210100', 3) then 'RG' else 'DG' end,
       (select account.k from qo_accounts account
         where pg_temp.uid('e2210100', account.k) = organisation.organiser_account_id),
       organisation.organization_id, organisation.facility_id, membership.id,
       case organisation.organiser_account_id when pg_temp.uid('e2210100', 1) then 'qa'
                                              when pg_temp.uid('e2210100', 3) then 'real' else 'demo' end
  from identity.outreach_organisations organisation
  join identity.staff_facility_memberships membership
    on membership.facility_id = organisation.facility_id and membership.account_id = organisation.organiser_account_id
 where organisation.organiser_account_id in (pg_temp.uid('e2210100', 1), pg_temp.uid('e2210100', 3),
                                             pg_temp.uid('e2210100', 5));
grant select on qo_groups to public;
select pg_temp.expect('f2 G8q sealed the QA group (organisation and facility); the other two are not sealed',
  'DG false false | QG true true | RG false false',
  (select string_agg(qo_group.label || ' ' || identity.sealed_qa_facility(qo_group.facility) || ' '
                     || exists (select 1 from identity.sealed_qa_members member where member.member_kind = 'organization'
                                   and member.member_id = qo_group.organization), ' | ' order by qo_group.label)
     from qo_groups qo_group));
-- Volunteers: the QA volunteer at QG (both sealed QA, so G2q admits the membership) and the real one at RG.
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
select pg_temp.uid('e2210300', volunteer.k), pg_temp.uid('e2210200', volunteer.k), pg_temp.uid('e2210100', volunteer.k),
       qo_group.organization, qo_group.facility, 'outreach_volunteer', 'outreach_volunteer', true, true
  from (values (2, 'QG'), (4, 'RG')) volunteer(k, label) join qo_groups qo_group on qo_group.label = volunteer.label;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), pg_temp.uid('e2210100', volunteer.k), 'outreach_volunteer', 'facility',
       pg_temp.uid('e2210300', volunteer.k), qo_group.facility, 'Synthetic QA outreach suite role'
  from (values (2, 'QG'), (4, 'RG')) volunteer(k, label) join qo_groups qo_group on qo_group.label = volunteer.label;
-- The demo-marked group: its facility in the demo seal (its organiser and membership were made before, as real).
insert into identity.sealed_demo_members (member_kind, member_id)
select 'facility', qo_group.facility from qo_groups qo_group where qo_group.label = 'DG';
-- The actors: who works where.
create temporary table qo_actors (label text primary key, k integer, membership uuid, facility uuid);
insert into qo_actors
select 'QV', 2, pg_temp.uid('e2210300', 2), facility from qo_groups where label = 'QG'
union all select 'RV', 4, pg_temp.uid('e2210300', 4), facility from qo_groups where label = 'RG'
union all select 'DO', 5, membership, facility from qo_groups where label = 'DG'
union all select 'QO', 1, membership, facility from qo_groups where label = 'QG'
union all select 'RO', 3, membership, facility from qo_groups where label = 'RG'
union all select 'HD', 6, pg_temp.uid('e2210300', 6), pg_temp.uid('e2210000', 52)
union all select 'QD', 7, pg_temp.uid('e2210300', 7), pg_temp.uid('e2210000', 62);
grant select on qo_actors to public;
create function pg_temp.as_actor(label text, purpose text default 'direct-care') returns void language sql as $$
  select pg_temp.as_account(actor.k, actor.membership, actor.facility, purpose)
    from pg_temp.qo_actors actor where actor.label = as_actor.label;
$$;
-- A campaign at each group and at the real hospital, its actor a member; adult registrations (n).
-- Fixture rows only, written as the outreach suites write theirs: outreach's own triggers and forced row-level
-- security off for them, and back on after (ALTER TABLE, which the tables' owner may run in this transaction;
-- session_replication_role needs a superuser, and the owner is subject to forced row-level security).
create temporary table qo_forced (relation_name text primary key);
insert into qo_forced
select relation_name from unnest(array['outreach.campaigns', 'outreach.campaign_members', 'outreach.registration_cases',
                                       'outreach.registration_consents']) relation_name
 where (select relation.relforcerowsecurity from pg_class relation where relation.oid = relation_name::regclass);
create function pg_temp.outreach_triggers(enabled boolean) returns void language plpgsql as $$
declare
  target_name text;
begin
  foreach target_name in array array['outreach.campaigns', 'outreach.campaign_members', 'outreach.registration_cases',
                                       'outreach.registration_consents'] loop
    execute format('alter table %s %s trigger user', target_name, case when enabled then 'enable' else 'disable' end);
    if exists (select 1 from pg_temp.qo_forced forced where forced.relation_name = target_name) then
      execute format('alter table %s %s row level security', target_name,
        case when enabled then 'force' else 'no force' end);
    end if;
  end loop;
end
$$;
create temporary table qo_registrations (n integer primary key, actor text, full_name text, sex text, phone text);
insert into qo_registrations values
  -- QA group (QV): the email path, the no-contact path with and without a phone, the flags, the refusals, the caps.
  (1, 'QV', 'Qala Emailone', 'female', null),
  (2, 'QV', 'Qamar Phoneclaim', 'male', '+2348022100002'),
  (3, 'QV', 'Quen Nophone', 'female', null),
  (4, 'QV', 'Qudus Realclaimphone', 'male', '+2348022100004'),
  (5, 'QV', 'Qasim Qaclaimphone', 'male', '+2348022100005'),
  (6, 'QV', 'Rena Realname', 'female', null),
  (7, 'QV', 'Quen Nophone', 'female', null),
  (8, 'QV', 'Qadri Takenemail', 'male', null),
  (9, 'QV', 'Qadira Takenpatientemail', 'female', null),
  (10, 'QV', 'Qobi Realphone', 'male', '+2348022100010'),
  (11, 'QV', 'Qeta Ordercheck', 'female', null),
  (12, 'QV', 'Qira Capone', 'female', null),
  (13, 'QV', 'Qira Captwo', 'female', null),
  (14, 'QV', 'Qira Capthree', 'female', null),
  (15, 'QV', 'Qoyin Ordercheck', 'male', '+2348022100015'),
  (16, 'QV', 'Dora Demoname', 'female', null),
  (17, 'QV', 'Qamar Qaownphone', 'male', '+2348022100028'),
  -- Real group (RV).
  (21, 'RV', 'Rafa Emailone', 'female', null),
  (22, 'RV', 'Remi Phoneclaim', 'male', '+2348022100022'),
  (23, 'RV', 'Ronke Qaclaimphone', 'female', '+2348022100023'),
  (24, 'RV', 'Rotimi Realclaimphone', 'male', '+2348022100024'),
  (25, 'RV', 'Quen Nophone', 'female', null),
  (26, 'RV', 'Rena Realname', 'female', null),
  (27, 'RV', 'Rolake Qaemail', 'female', null),
  (28, 'RV', 'Rasaq Qaphone', 'male', '+2348022100028'),
  (29, 'RV', 'Rinsola Capfour', 'female', null),
  (30, 'RV', 'Dora Demoname', 'female', null),
  (31, 'RV', 'Ruth Nomatch', 'female', null),
  (32, 'RV', 'Rabi Realownphone', 'male', '+2348022100010'),
  -- The demo-marked group (DO) and the real hospital (HD).
  (41, 'DO', 'Dami Demogroup', 'female', '+2348022100041'),
  (51, 'HD', 'Hadiza Hospitalcamp', 'female', null);
grant select on qo_registrations to public;
select pg_temp.outreach_triggers(false);
insert into outreach.campaigns (id, facility_id, created_by_account_id, created_by_membership_id, name, services, status,
  starts_at, updated_at)
select pg_temp.uid('e2210700', actor.k), actor.facility, pg_temp.uid('e2210100', actor.k), actor.membership,
       'QA outreach suite campaign ' || actor.label, array['registration']::text[], 'active',
       clock_timestamp() - interval '1 hour', clock_timestamp() - interval '1 hour'
  from qo_actors actor where actor.label in ('QV', 'RV', 'DO', 'HD');
insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
  added_by_membership_id)
select pg_temp.uid('e2210700', actor.k), actor.facility, actor.membership, 'admin', pg_temp.uid('e2210100', actor.k),
       actor.membership
  from qo_actors actor where actor.label in ('QV', 'RV', 'DO', 'HD');
insert into outreach.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id,
  local_command_id, temporary_patient_id, full_name, sex, age_years, phone, operational_notes, campaign_id, created_at)
select pg_temp.uid('e2210800', registration.n), actor.facility, pg_temp.uid('e2210100', actor.k), actor.membership,
       gen_random_uuid(), 'tmp_' || gen_random_uuid(), registration.full_name, registration.sex, 40,
       registration.phone, null, pg_temp.uid('e2210700', actor.k), clock_timestamp() - interval '30 minutes'
  from qo_registrations registration join qo_actors actor on actor.label = registration.actor;
insert into outreach.registration_consents (registration_case_id, facility_id, consent_text_version, language, method,
  guardian_name, captured_by_account_id, captured_by_membership_id)
select pg_temp.uid('e2210800', registration.n), actor.facility, 'notice-2026-11-01', 'en', 'self_ticked', null,
       pg_temp.uid('e2210100', actor.k), actor.membership
  from qo_registrations registration join qo_actors actor on actor.label = registration.actor;
select pg_temp.outreach_triggers(true);
-- Patients the flags and the taken checks meet: RN a real patient with an email of its own (no account holds it)
-- and a phone, DN a sealed demo patient, both named as registrations 6, 26, 16 and 30.
insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, gender, status,
  email_lookup_hmac, email_ciphertext, phone_lookup_hmac, phone_e164_ciphertext, contact_key_version) values
  (pg_temp.uid('e2210400', 1), null, 'HID-QXRENA', 'Rena', 'Realname', 'Rena Realname', 'female',
   'active', encode(sha256(convert_to('qaout-patient-only@example.invalid', 'UTF8')), 'hex'), decode(repeat('ab', 40), 'hex'),
   encode(sha256(convert_to('qaout-phone-+2348022100010', 'UTF8')), 'hex'), decode(repeat('cd', 40), 'hex'), 'contact-v1'),
  (pg_temp.uid('e2210400', 2), null, 'HID-QXDEMA', 'Dora', 'Demoname', 'Dora Demoname', 'female', 'active', null, null,
   null, null, null);
insert into identity.sealed_demo_members (member_kind, member_id) values ('patient', pg_temp.uid('e2210400', 2));

-- What the commands are given: a phone's lookup (the fixture's stand-in for Identity's HMAC), an email's lookup.
create function pg_temp.phone_lookup(phone text) returns text language sql immutable as $$
  select encode(sha256(convert_to('qaout-phone-' || phone, 'UTF8')), 'hex');
$$;
create function pg_temp.email_lookup(email text) returns text language sql immutable as $$
  select encode(sha256(convert_to(lower(email), 'UTF8')), 'hex');
$$;
-- 0119's start, as identity-api calls it, for registration n at its actor's group: the challenge id, or the refusal.
create function pg_temp.start(n integer, email text) returns text language plpgsql as $$
declare
  chosen record;
begin
  select * into chosen from pg_temp.qo_registrations where qo_registrations.n = start.n;
  perform pg_temp.as_actor(chosen.actor);
  return pg_temp.run(format($q$select challenge_id::text from identity.outreach_health_id_start(%L, %L, %L, %L,
      decode(repeat('ab', 40), 'hex'), %L, 'contact-v1', repeat('e', 64), 'otp-v1', 600, 5)$q$,
    pg_temp.uid('e2210800', n), pg_temp.uid('e2210900', n), email, pg_temp.email_lookup(email),
    case when chosen.phone is not null then pg_temp.phone_lookup(chosen.phone) end));
end
$$;
-- 0119's confirmation with the right code: 'outcome/Health ID', or the refusal.
create function pg_temp.confirm(n integer, email text) returns text language plpgsql as $$
declare
  chosen record;
begin
  select * into chosen from pg_temp.qo_registrations where qo_registrations.n = confirm.n;
  perform pg_temp.as_actor(chosen.actor);
  return pg_temp.run(format($q$select outcome || '/' || coalesce(hid_code, '-')
      from identity.outreach_health_id_confirm(%L, %L, repeat('e', 64), %L, %L)$q$,
    pg_temp.uid('e2210800', n), pg_temp.uid('e2210900', n), email, pg_temp.hid_of(n)));
end
$$;
-- 0120's no-contact path: 'Health ID/possible_duplicate', or the refusal.
create function pg_temp.unclaimed(n integer) returns text language plpgsql as $$
declare
  chosen record;
  answer text;
begin
  select * into chosen from pg_temp.qo_registrations where qo_registrations.n = unclaimed.n;
  perform pg_temp.as_actor(chosen.actor);
  answer := pg_temp.run(format($q$select hid_code from identity.outreach_health_id_create_unclaimed(%L, %L,
      case when %L::text is null then null else decode(repeat('cd', 40), 'hex') end, %L,
      case when %L::text is null then null else 'contact-v1' end, %L, 'claim-v1', 'otp-v1')$q$,
    pg_temp.uid('e2210800', n), pg_temp.hid_of(n), chosen.phone,
    case when chosen.phone is not null then pg_temp.phone_lookup(chosen.phone) end, chosen.phone,
    encode(sha256(convert_to('qaout-claim-' || n, 'UTF8')), 'hex')));
  return answer || coalesce('/' || (select link.possible_duplicate::text from identity.outreach_registration_health_ids link
                                     where link.registration_case_id = pg_temp.uid('e2210800', n)), '');
end
$$;
create function pg_temp.hid_of(n integer) returns text language sql immutable as $$
  select 'HID-QX' || translate(upper(substr(md5('qaout-hid:' || n), 1, 6)), '01IO', 'WXYZ');
$$;
-- The registration read at the actor's group: the name, or the refusal.
create function pg_temp.registration(n integer) returns text language plpgsql as $$
declare
  chosen record;
begin
  select * into chosen from pg_temp.qo_registrations where qo_registrations.n = registration.n;
  perform pg_temp.as_actor(chosen.actor);
  return pg_temp.run(format('select full_name from identity.outreach_health_id_registration(%L)',
    pg_temp.uid('e2210800', n)));
end
$$;
-- Read as the suite's owner: a registration's Health ID patient, its side and what the seal holds for it.
create function pg_temp.patient_of(n integer) returns uuid language sql as $$
  select link.patient_id from identity.outreach_registration_health_ids link
   where link.registration_case_id = pg_temp.uid('e2210800', n);
$$;
create function pg_temp.account_of(n integer) returns uuid language sql as $$
  select link.account_id from identity.outreach_registration_health_ids link
   where link.registration_case_id = pg_temp.uid('e2210800', n);
$$;
create function pg_temp.sealed(n integer) returns text language sql as $$
  select 'patient ' || coalesce((select count(*)::text from identity.sealed_qa_members member
                                  where member.member_kind = 'patient' and member.member_id = pg_temp.patient_of(n)), '0')
         || ', account ' || case when pg_temp.account_of(n) is null then 'none'
                                 else (select count(*)::text from identity.sealed_qa_members member
                                        where member.member_kind = 'account' and member.member_id = pg_temp.account_of(n))
                            end;
$$;
create function pg_temp.audit_of(n integer) returns text language sql as $$
  select string_agg(event.action || ' ' || event.details::text, '; ' order by event.occurred_at)
    from audit.events event
   where event.resource_id = pg_temp.uid('e2210800', n)::text and event.action like 'outreach.health-id.created%';
$$;
-- The counts as the platform administrator: 'created/with email/unclaimed/not yet claimed/possible duplicates'.
create function pg_temp.counts() returns text language sql as $$
  select pg_temp.as_account(9, null, null, 'healthcare-operations');
  select pg_temp.run($q$select concat_ws('/', created_at_outreach, created_with_email, created_unclaimed,
      unclaimed_not_yet_claimed, possible_duplicates) from identity.outreach_health_id_counts()$q$);
$$;
create function pg_temp.overview() returns text language sql as $$
  select pg_temp.as_account(9, null, null, 'healthcare-operations');
  select pg_temp.run($q$select registered_patients::text from identity.admin_platform_overview()$q$);
$$;
create function pg_temp.summary() returns text language plpgsql as $$
begin
  if to_regprocedure('identity.admin_activity_summary(integer)') is null then
    return 'no 0170';
  end if;
  perform pg_temp.as_account(9, null, null, 'healthcare-operations');
  return pg_temp.run($q$select row(accounts, verified_accounts, profiles_complete, new_in_period, outreach_signups)::text
      from identity.admin_activity_summary(30)$q$);
end
$$;
grant execute on all functions in schema pg_temp to public;

-- 3. 0221 taken away for this transaction.
select pg_temp.drop0221();
select pg_temp.expect('3a the state before 0221: the ten bodies at their before-md5s, their comments back, no G11q, none of its functions, twelve controls',
  pg_temp.before_state() || ' | ' || 'true',
  pg_temp.made0221() || ' | ' || (pg_temp.comments() = (select string_agg(md5(coalesce(comment_text, '')), ',' order by n)
                                                           from unnest(pg_temp.before_comments()) with ordinality c(comment_text, n))
                                                        || repeat(',' || md5(''), cardinality(pg_temp.new_functions())))::text);
select pg_temp.expect('3b before 0221 a QA group''s registration is refused (0123''s forward hook); a real group''s is read',
  '42501 OUTREACH_HEALTH_ID_NOT_AVAILABLE | Rafa Emailone',
  pg_temp.registration(1) || ' | ' || pg_temp.registration(21));
create function pg_temp.refused(kind text, detail text default null) returns text language sql immutable as $$
  select case kind
    when 'markers' then '55000 0221: 0001-0177 and 0218 must be applied first'
    when 'reviewed' then '55000 0221: the schema is not in the reviewed state (a body this file replaces holds its '
                         || 'text or is at its after-md5, or a function or trigger this file creates exists, or the '
                         || 'controls'' CHECK lists its key, with other content than this file leaves); nothing applied'
    when 'functions' then '55000 0221: these functions are not as this file reads or replaces them: ' || detail
                          || '; nothing applied'
    when 'members' then '55000 0221: identity.sealed_qa_members is not as 0123 made it (its columns, keys, row-level '
                        || 'security, owner-only policy, triggers or privileges); nothing applied'
    when 'claims' then '55000 0221: identity.outreach_health_id_claims does not have 0120''s patient_id and '
                       || 'claimed_account_id; nothing applied'
    when 'control check' then '55000 0221: platform.control_settings does not list exactly the 12 controls 0156 left; '
                               || 'nothing applied'
    when 'control rows' then '55000 0221: platform.control_settings does not hold exactly the 12 controls 0156 left; '
                              || 'nothing applied'
    when 'bypassed' then '55000 0221: an outreach Health ID was made at a sealed QA or demo group (' || detail
                         || '), so the seal was bypassed; nothing applied; ask the owner'
  end;
$$;
-- The control's key CHECK with other keys.
create function pg_temp.control_check(keys text[]) returns void language plpgsql as $$
begin
  alter table platform.control_settings drop constraint control_settings_control_key_check;
  execute 'alter table platform.control_settings add constraint control_settings_control_key_check check (control_key in ('
    || (select string_agg(quote_literal(listed.key), ', ' order by listed.n) from unnest(keys) with ordinality listed(key, n))
    || '))';
end
$$;
savepoint s3;
-- Half states.
select pg_temp.apply_edits('registration');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3c the registration read alone at its after-md5: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('confirm', 1);
:run0221
rollback to savepoint s3;
select pg_temp.expect('3d the confirmation with its first edit only: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('unclaimed');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3e the no-contact path alone at its after-md5: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('counts');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3f the counts alone at their after-md5: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('invitations');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3fa G9q alone at its after-md5: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('accept');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3fb the acceptance alone at its after-md5: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('organisations');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3fc G8q alone at its after-md5: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('start');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3fd the code start alone at its after-md5: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create function identity.outreach_phone_taken(requested_facility_id uuid, requested_lookups char(64)[])
  returns boolean language sql as 'select false';
:run0221
rollback to savepoint s3;
select pg_temp.expect('3fe identity.outreach_phone_taken alone (other content): not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('link');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3ff the link read alone at its after-md5: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.apply_edits('controls');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3fg platform.control_enabled alone at its after-md5: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create function identity.sealed_qa_mail_off(requested_facility_id uuid, requested_address text)
  returns boolean language sql as 'select false';
:run0221
rollback to savepoint s3;
select pg_temp.expect('3fh identity.sealed_qa_mail_off alone (other content): not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create function identity.outreach_invitation_test_group(requested_invitation_id uuid, requested_link_token_hmac char(64))
  returns boolean language sql as 'select false';
:run0221
rollback to savepoint s3;
select pg_temp.expect('3fi identity.outreach_invitation_test_group alone (other content): not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.control_check(pg_temp.control_keys() || 'qa_external_mail_enabled'::text);
:run0221
rollback to savepoint s3;
select pg_temp.expect('3fj the control''s key alone in the CHECK: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create function identity.outreach_health_id_claims_sealed_qa() returns trigger language plpgsql as
  $fn$ begin return new; end $fn$;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3g G11q''s function alone (other content): not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
create trigger outreach_health_id_claims_sealed_qa before update on identity.outreach_health_id_claims
  for each row execute function identity.outreach_health_id_claim_redacted_case();
:run0221
rollback to savepoint s3;
select pg_temp.expect('3h a trigger named as G11q''s alone: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Markers.
alter table identity.outreach_health_id_challenges rename to qaout_suite_renamed;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3i 0119''s codes table missing: refused', pg_temp.refused('markers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table identity.outreach_health_id_claims rename to qaout_suite_renamed;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3j 0120''s claims table missing: refused', pg_temp.refused('markers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
drop function identity.desk_health_id_issued(uuid, text);
:run0221
rollback to savepoint s3;
select pg_temp.expect('3k 0218 not applied (identity.desk_health_id_issued missing): refused', pg_temp.refused('markers'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Each body and each pinned function changed.
select pg_temp.edit_function((pg_temp.targets())[1], 'OUTREACH_REGISTRATION_REDACTED', 'OUTREACH_REGISTRATION_REDACTED ');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3l the registration read changed: refused', pg_temp.refused('functions', (pg_temp.targets())[1]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function((pg_temp.targets())[2], 'OUTREACH_HEALTH_ID_EMAIL_TAKEN', 'OUTREACH_HEALTH_ID_EMAIL_TAKEN ');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3m the confirmation changed: refused', pg_temp.refused('functions', (pg_temp.targets())[2]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function((pg_temp.targets())[3], 'and claim.claimed_at is null', 'and claim.claimed_at is null ');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3n the no-contact path changed: refused', pg_temp.refused('functions', (pg_temp.targets())[3]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function((pg_temp.targets())[4], 'PLATFORM_ADMIN_REQUIRED', 'PLATFORM_ADMIN_REQUIRED ');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3o the counts changed: refused', pg_temp.refused('functions', (pg_temp.targets())[4]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function((pg_temp.targets())[5], 'OUTREACH_INVITATION_INVALID', 'OUTREACH_INVITATION_INVALID ');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3oa G9q changed: refused', pg_temp.refused('functions', (pg_temp.targets())[5]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function((pg_temp.targets())[6], 'OUTREACH_INVITATION_PASSWORD_INVALID',
  'OUTREACH_INVITATION_PASSWORD_INVALID ');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3ob the acceptance changed: refused', pg_temp.refused('functions', (pg_temp.targets())[6]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function((pg_temp.targets())[7], 'OUTREACH_ORGANISER_SIGNUP_INVALID', 'OUTREACH_ORGANISER_SIGNUP_INVALID ');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3obb G8q changed: refused', pg_temp.refused('functions', (pg_temp.targets())[7]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function((pg_temp.targets())[9], 'group_unavailable', 'group_unavailable ');
select pg_temp.edit_function((pg_temp.targets())[10], 'PLATFORM_CONTROL_INVALID', 'PLATFORM_CONTROL_INVALID ');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3obc the link read and platform.control_enabled changed: refused',
  pg_temp.refused('functions', (pg_temp.targets())[9] || ', ' || (pg_temp.targets())[10]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function('identity.accept_outreach_invitation_for_account(uuid,character)', 'found_link record;',
  'found_link record; ');
select pg_temp.edit_function('identity.attach_outreach_volunteer(identity.outreach_invitations,uuid,uuid,text)', 'begin',
  'begin ');
select pg_temp.edit_function('identity.preview_outreach_invitation(uuid,character)', 'found_link record;', 'found_link record; ');
select pg_temp.edit_function('identity.outreach_signup_context()', 'begin', 'begin ');
select pg_temp.edit_function('identity.sealed_qa_recipient(text)', 'healthidentitydirectory',
  'healthidentitydirectory ');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3oc the signed-in acceptance, the attachment, the preview, its caller check and the owner''s-domain check changed: refused',
  pg_temp.refused('functions', 'identity.accept_outreach_invitation_for_account(uuid,character), '
    || 'identity.attach_outreach_volunteer(identity.outreach_invitations,uuid,uuid,text), '
    || 'identity.preview_outreach_invitation(uuid,character), identity.outreach_signup_context(), '
    || 'identity.sealed_qa_recipient(text)'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function('identity.outreach_health_id_eligible(uuid)', 'OUTREACH_HEALTH_ID_UNDER_18',
  'OUTREACH_HEALTH_ID_UNDER_18 ');
select pg_temp.edit_function('identity.outreach_health_id_start(uuid,uuid,text,character,bytea,character,text,character,text,integer,integer)',
  'OUTREACH_HEALTH_ID_REQUEST_USED', 'OUTREACH_HEALTH_ID_REQUEST_USED ');
select pg_temp.edit_function('identity.outreach_health_id_open_challenge(uuid)', 'begin', 'begin ');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3p the code start, the eligibility check and the open challenge changed: refused',
  pg_temp.refused('functions', 'identity.outreach_health_id_start(uuid,uuid,text,character,bytea,character,text,character,text,integer,integer), '
    || 'identity.outreach_health_id_eligible(uuid), identity.outreach_health_id_open_challenge(uuid)'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function('identity.staff_memberships_sealed_qa()', 'SEALED_QA_MEMBERSHIP_REFUSED',
  'SEALED_QA_MEMBERSHIP_REFUSED ');
select pg_temp.edit_function('identity.sealed_qa_members_not_demo()', 'begin', 'begin ');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3q G2q and the members'' not-demo trigger function changed: refused',
  pg_temp.refused('functions', 'identity.staff_memberships_sealed_qa(), identity.sealed_qa_members_not_demo()'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function('identity.sealed_qa_facility(uuid)', 'member.member_kind', 'member.member_kind ');
select pg_temp.edit_function('identity.sealed_qa_patient(uuid)', 'member.member_kind', 'member.member_kind ');
select pg_temp.edit_function('identity.sealed_qa_account(uuid)', 'member.member_kind', 'member.member_kind ');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3r the QA facility, patient and account helpers changed: refused',
  pg_temp.refused('functions', 'identity.sealed_qa_facility(uuid), identity.sealed_qa_patient(uuid), '
    || 'identity.sealed_qa_account(uuid)'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.edit_function('identity.sealed_qa_ids(text)', 'member.member_kind', 'member.member_kind ');
select pg_temp.edit_function('identity.sealed_demo_facility(uuid)', 'member.member_kind', 'member.member_kind ');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3s the QA ids and the demo facility helpers changed: refused',
  pg_temp.refused('functions', 'identity.sealed_qa_ids(text), identity.sealed_demo_facility(uuid)'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Settings and grants.
alter function identity.outreach_health_id_confirm(uuid, uuid, char, text, text) security invoker;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3t the confirmation no longer SECURITY DEFINER: refused',
  pg_temp.refused('functions', (pg_temp.targets())[2]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter function identity.outreach_health_id_registration(uuid) set search_path = pg_catalog, identity, pg_temp;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3u the registration read''s search_path changed: refused',
  pg_temp.refused('functions', (pg_temp.targets())[1]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter function identity.outreach_health_id_counts() volatile;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3v the counts made volatile: refused',
  pg_temp.refused('functions', (pg_temp.targets())[4]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.outreach_health_id_create_unclaimed(uuid, text, bytea, char, text, char, text, text)
  to public;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3w the no-contact path granted to PUBLIC: refused',
  pg_temp.refused('functions', (pg_temp.targets())[3]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.outreach_health_id_confirm(uuid, uuid, char, text, text)
  to hid_identity_runtime with grant option;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3x the runtime''s grant on the confirmation made WITH GRANT OPTION: refused',
  pg_temp.refused('functions', (pg_temp.targets())[2]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- A fresh build applies every file before runtime-grants.sql, while the runtime roles may already exist in the
-- cluster: the ten bodies may then hold no grant at all. 0221 accepts that state, and only that one besides
-- runtime-grants.sql's own grants, and leaves it as it found it.
revoke execute on function identity.outreach_health_id_registration(uuid),
  identity.outreach_health_id_confirm(uuid, uuid, char, text, text),
  identity.outreach_health_id_create_unclaimed(uuid, text, bytea, char, text, char, text, text),
  identity.outreach_health_id_counts() from hid_identity_runtime, hid_schema_test_runtime;
revoke execute on function identity.accept_outreach_invitation_with_password(uuid, char, text) from hid_identity_runtime;
revoke execute on function identity.outreach_health_id_start(uuid, uuid, text, char, bytea, char, text, char, text, integer,
  integer) from hid_identity_runtime, hid_schema_test_runtime;
:run0221
select pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0221() || ' | '
       || (select string_agg(coalesce(proc.proacl::text, 'default'), ',' order by signature.n)
             from unnest(pg_temp.targets()) with ordinality signature(name, n)
             join pg_proc proc on proc.oid = to_regprocedure(signature.name)) as fresh_answer \gset
rollback to savepoint s3;
select pg_temp.expect('3y the ten bodies with no runtime grant (a fresh build, before runtime-grants.sql): applies, and leaves them with none (platform.control_enabled keeps PUBLIC''s, 0040''s)',
  'applied | ' || pg_temp.applied_state() || ' | '
  || (select string_agg(format(case when signature.n = 10 then '{=X/%s,%1$s=X/%1$s}' else '{%s=X/%1$s}' end,
                               pg_get_userbyid(proc.proowner)), ',' order by signature.n)
        from unnest(pg_temp.targets()) with ordinality signature(name, n)
        join pg_proc proc on proc.oid = to_regprocedure(signature.name)), :'fresh_answer');
revoke execute on function identity.outreach_health_id_counts() from hid_schema_test_runtime;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3z the counts granted to the Identity runtime alone (neither runtime-grants.sql''s grants nor none): refused',
  pg_temp.refused('functions', (pg_temp.targets())[4]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- The members table and the claims' columns.
alter table identity.sealed_qa_members force row level security;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3za the members table''s row-level security forced: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table identity.sealed_qa_members disable trigger sealed_qa_members_not_demo;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zb the members'' not-demo trigger disabled: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant select on identity.sealed_qa_members to hid_identity_runtime;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zc the members table readable by a runtime: refused', pg_temp.refused('members'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table identity.outreach_health_id_claims rename column claimed_account_id to qaout_suite_renamed;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zd the claims without claimed_account_id: refused', pg_temp.refused('claims'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- The control's key CHECK and its rows: another key in either.
select pg_temp.control_check(pg_temp.control_keys() || 'qaout_suite_other_enabled'::text);
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zda another control in the key CHECK: refused', pg_temp.refused('control check'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
do $$
declare
  was_forced boolean := (select relation.relforcerowsecurity from pg_class relation
                          where relation.oid = 'platform.control_settings'::regclass);
begin
  if was_forced then
    alter table platform.control_settings no force row level security;
  end if;
  delete from platform.control_settings where control_key = 'appointment_sms_reminders_enabled';
  if was_forced then
    alter table platform.control_settings force row level security;
  end if;
end $$;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zdb a control''s row missing: refused', pg_temp.refused('control rows'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- 1d: Health ID rows at a sealed group (owner SQL standing in for a bypass: no path can write them before 0221).
insert into identity.outreach_registration_health_ids (registration_case_id, facility_id, patient_id, account_id,
  hid_code, challenge_id, created_via, possible_duplicate, created_by_account_id, created_by_membership_id)
select pg_temp.uid('e2210800', 3), actor.facility, pg_temp.uid('e2210400', 1), null, 'HID-QXBYPASS', null,
       'unclaimed', false, pg_temp.uid('e2210100', actor.k), actor.membership
  from qo_actors actor where actor.label = 'QV';
insert into identity.outreach_health_id_claims (patient_id, registration_case_id, code_hmac, code_key_version,
  hmac_key_version, expires_at)
values (pg_temp.uid('e2210400', 1), pg_temp.uid('e2210800', 3), repeat('c', 64), 'claim-v1', 'otp-v1',
  clock_timestamp() + interval '180 days');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3ze a Health ID link and its claim at the QA group: refused',
  pg_temp.refused('bypassed', 'a Health ID link, a claim'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
insert into identity.outreach_health_id_challenges (id, registration_case_id, facility_id, channel, email_lookup_hmac,
  email_ciphertext, key_version, verifier_hmac, verifier_key_version, expires_at, max_attempts, requested_by_account_id,
  requested_by_membership_id)
select gen_random_uuid(), pg_temp.uid('e2210800', 41), actor.facility, 'email', repeat('d', 64),
       decode(repeat('ab', 40), 'hex'), 'contact-v1', repeat('e', 64), 'otp-v1', clock_timestamp() + interval '10 minutes', 5,
       pg_temp.uid('e2210100', actor.k), actor.membership
  from qo_actors actor where actor.label = 'DO';
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zf a Health ID code at the demo group: refused', pg_temp.refused('bypassed', 'a Health ID code'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
insert into identity.outreach_health_id_challenges (id, registration_case_id, facility_id, channel, email_lookup_hmac,
  email_ciphertext, key_version, verifier_hmac, verifier_key_version, expires_at, max_attempts, requested_by_account_id,
  requested_by_membership_id)
select gen_random_uuid(), pg_temp.uid('e2210800', 1), actor.facility, 'email', repeat('d', 64),
       decode(repeat('ab', 40), 'hex'), 'contact-v1', repeat('e', 64), 'otp-v1', clock_timestamp() + interval '10 minutes', 5,
       pg_temp.uid('e2210100', actor.k), actor.membership
  from qo_actors actor where actor.label = 'QV';
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zfa a Health ID code at the QA group: refused', pg_temp.refused('bypassed', 'a Health ID code'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
insert into identity.outreach_registration_health_ids (registration_case_id, facility_id, patient_id, account_id,
  hid_code, challenge_id, created_via, possible_duplicate, created_by_account_id, created_by_membership_id)
select pg_temp.uid('e2210800', 41), actor.facility, pg_temp.uid('e2210400', 2), null, 'HID-QXDEMQ', null,
       'unclaimed', false, pg_temp.uid('e2210100', actor.k), actor.membership
  from qo_actors actor where actor.label = 'DO';
insert into identity.outreach_health_id_claims (patient_id, registration_case_id, code_hmac, code_key_version,
  hmac_key_version, expires_at)
values (pg_temp.uid('e2210400', 2), pg_temp.uid('e2210800', 41), repeat('c', 64), 'claim-v1', 'otp-v1',
  clock_timestamp() + interval '180 days');
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zg a link and its claim at the demo group: refused',
  pg_temp.refused('bypassed', 'a Health ID link, a claim'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table identity.outreach_invitations disable trigger outreach_invitations_sealed_qa;
insert into identity.outreach_invitations (id, organization_id, facility_id, invited_by_account_id,
  invited_by_membership_id, invitee_name, invitee_email, link_token_hmac, expires_at)
select gen_random_uuid(), qo_group.organization, qo_group.facility, pg_temp.uid('e2210100', qo_group.organiser),
       qo_group.membership, 'Synthetic Bypass', 'bypass@example.invalid', repeat('b', 64),
       clock_timestamp() + interval '7 days'
  from qo_groups qo_group where qo_group.label = 'QG';
alter table identity.outreach_invitations enable trigger outreach_invitations_sealed_qa;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zga a QA group''s invitation outside the owner''s domain (G9q bypassed): refused',
  '55000 0221: a QA outreach group has an invitation outside the owner''s domain, so G9q was bypassed; nothing '
  || 'applied; ask the owner', pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- The owner's EXECUTE on a helper a new body calls (an owner may revoke it from itself; plpgsql would not notice
-- until a call at runtime).
select pg_get_userbyid(relowner) as qo_owner, (select rolsuper from pg_roles where oid = relowner) as qo_owner_super
  from pg_class where oid = 'identity.sealed_qa_members'::regclass \gset
-- A superuser owner (npm run acceptance:container:database migrates as the initdb superuser) always passes
-- has_function_privilege, so no revoke can take a helper from it: 3zh-3zic run for an owner that is not one.
\if :qo_owner_super
\echo 'qaout suite: the owner is a superuser (has_function_privilege always passes): 3zh-3zic skipped'
\else
revoke execute on function identity.sealed_qa_patient(uuid) from :"qo_owner";
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zh the owner cannot run identity.sealed_qa_patient: refused (42501), naming each body that calls it',
  format('42501 0221: %1$s (owner %2$s) cannot run identity.sealed_qa_patient(uuid), '
    || '%3$s (owner %2$s) cannot run identity.sealed_qa_patient(uuid), '
    || 'identity.outreach_phone_taken(uuid,character[]) (owner %2$s) cannot run identity.sealed_qa_patient(uuid), '
    || 'identity.outreach_health_id_claims_sealed_qa() (owner %2$s) cannot run identity.sealed_qa_patient(uuid)',
    (pg_temp.targets())[3], :'qo_owner', (pg_temp.targets())[8]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
revoke execute on function identity.sealed_demo_facility(uuid) from :"qo_owner";
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zi the owner cannot run identity.sealed_demo_facility: refused (42501), naming the registration read and G9q',
  format('42501 0221: %s (owner %s) cannot run identity.sealed_demo_facility(uuid), '
    || '%s (owner %2$s) cannot run identity.sealed_demo_facility(uuid)', (pg_temp.targets())[1], :'qo_owner',
    (pg_temp.targets())[5]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
revoke execute on function identity.sealed_qa_facility(uuid) from :"qo_owner";
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zia the owner cannot run identity.sealed_qa_facility: refused (42501), naming the confirmation, the no-contact path, the acceptance, the code start and the three new functions',
  format('42501 0221: %1$s (owner %2$s) cannot run identity.sealed_qa_facility(uuid), '
    || '%3$s (owner %2$s) cannot run identity.sealed_qa_facility(uuid), '
    || '%4$s (owner %2$s) cannot run identity.sealed_qa_facility(uuid), '
    || '%5$s (owner %2$s) cannot run identity.sealed_qa_facility(uuid), '
    || 'identity.outreach_phone_taken(uuid,character[]) (owner %2$s) cannot run identity.sealed_qa_facility(uuid), '
    || 'identity.sealed_qa_mail_off(uuid,text) (owner %2$s) cannot run identity.sealed_qa_facility(uuid), '
    || 'identity.outreach_invitation_test_group(uuid,character) (owner %2$s) cannot run identity.sealed_qa_facility(uuid)',
    (pg_temp.targets())[2], :'qo_owner', (pg_temp.targets())[3], (pg_temp.targets())[6], (pg_temp.targets())[8]),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
revoke execute on function identity.sealed_qa_recipient(text) from :"qo_owner";
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zib the owner cannot run identity.sealed_qa_recipient: refused (42501), naming G8q and the off switch',
  format('42501 0221: %s (owner %s) cannot run identity.sealed_qa_recipient(text), identity.sealed_qa_mail_off(uuid,text) '
    || '(owner %2$s) cannot run identity.sealed_qa_recipient(text)', (pg_temp.targets())[7], :'qo_owner'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
revoke execute on function identity.outreach_signup_context() from :"qo_owner";
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zic the owner cannot run identity.outreach_signup_context: refused (42501), naming the page''s test answer',
  format('42501 0221: identity.outreach_invitation_test_group(uuid,character) (owner %s) cannot run '
    || 'identity.outreach_signup_context()', :'qo_owner'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Another owner, and an applier that neither owns nor inherits the owner (roles the migrator cannot act as: the
-- superuser pass only).
\endif
\if :qo_superuser
alter table identity.outreach_health_id_claims owner to hid_identity_runtime;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zj the claims table owned by another role: refused (42501)',
  format('42501 0221: these are not owned by %s, the owner of identity.outreach_health_id_confirm: '
    || 'identity.outreach_health_id_claims', :'qo_owner'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter table platform.control_settings owner to hid_identity_runtime;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zja the controls'' table owned by another role: refused (42501)',
  format('42501 0221: these are not owned by %s, the owner of identity.outreach_health_id_confirm: '
    || 'platform.control_settings', :'qo_owner'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
alter function identity.outreach_health_id_counts() owner to hid_identity_runtime;
:run0221
rollback to savepoint s3;
select pg_temp.expect('3zk the counts owned by another role: refused (42501)',
  format('42501 0221: these are not owned by %s, the owner of identity.outreach_health_id_confirm: %s', :'qo_owner',
    (pg_temp.targets())[4]), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
set local role hid_identity_api_runtime;
:run0221
reset role;
rollback to savepoint s3;
select pg_temp.expect('3zl an applier that neither owns nor inherits the owner: refused (42501)',
  format('42501 0221: hid_identity_api_runtime must own, or inherit from and be able to SET ROLE to, %s', :'qo_owner'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- A member that inherits the owner but may not SET ROLE to it (INHERIT TRUE, SET FALSE): refused in 0221's words at
-- step 0, not later by step 2's SET ROLE (a role made and granted in this transaction, undone with it).
create role qaout_suite_e221_no_set;
grant :"qo_owner" to qaout_suite_e221_no_set with inherit true, set false;
set local role qaout_suite_e221_no_set;
:run0221
reset role;
rollback to savepoint s3;
select pg_temp.expect('3zla an applier that inherits the owner but may not SET ROLE to it: refused (42501)',
  format('42501 0221: qaout_suite_e221_no_set must own, or inherit from and be able to SET ROLE to, %s', :'qo_owner'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
\else
\echo 'qaout suite: not a superuser: 3zj-3zla (another owner, another applier) are skipped'
\endif
select pg_temp.expect('3zm nothing of 0221 is left after the refusals', pg_temp.before_state(), pg_temp.made0221());

-- 4. 0221 on the before bodies (the groups, registrations and patients in place), measuring the locks on tables.
create temporary table qo_locks (label text, table_name text, mode text);
create function pg_temp.record_locks(label text) returns void language sql as $$
  insert into qo_locks
  select label, namespace.nspname || '.' || relation.relname, held.mode
    from pg_locks held
    join pg_class relation on relation.oid = held.relation
    join pg_namespace namespace on namespace.oid = relation.relnamespace
   where held.pid = pg_backend_pid() and held.locktype = 'relation' and held.granted
     and relation.relkind in ('r', 'p')
     and namespace.nspname not in ('pg_catalog', 'information_schema')
     and namespace.nspname not like 'pg_temp%' and namespace.nspname not like 'pg_toast%';
$$;
select pg_temp.record_locks('before');
:run0221
select pg_temp.record_locks('after');
select pg_temp.expect('4a 0221 applies', 'applied | ' || pg_temp.applied_state(),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE') || ' | ' || pg_temp.made0221());
-- The fixtures above already hold some of these tables' weaker locks in this transaction (a lock held twice is one
-- pg_locks row), so here: every lock the header lists is held after the run, and the run added no lock on any other
-- table or in any other mode. That each listed lock is 0221's own is measured in 2e, from a transaction holding none.
create temporary table qo_listed_locks (table_name text, mode text);
insert into qo_listed_locks values
  ('identity.outreach_health_id_claims', 'ShareRowExclusiveLock'), ('identity.sealed_qa_members', 'AccessShareLock'),
  ('identity.sealed_demo_members', 'AccessShareLock'), ('identity.outreach_registration_health_ids', 'AccessShareLock'),
  ('identity.outreach_health_id_challenges', 'AccessShareLock'), ('identity.outreach_invitations', 'AccessShareLock'),
  -- the step 1d read of the claims, which it also holds in SHARE ROW EXCLUSIVE mode
  ('identity.outreach_health_id_claims', 'AccessShareLock'),
  -- the control: its CHECK and FORCE, its row, its reads
  ('platform.control_settings', 'AccessExclusiveLock'), ('platform.control_settings', 'RowExclusiveLock'),
  ('platform.control_settings', 'AccessShareLock');
select pg_temp.expect('4b 0221''s locks on tables, in a transaction that wrote the fixtures: the header''s list held, nothing else added',
  'identity.outreach_health_id_challenges AccessShareLock, identity.outreach_health_id_claims AccessShareLock, '
  || 'identity.outreach_health_id_claims ShareRowExclusiveLock, identity.outreach_invitations AccessShareLock, '
  || 'identity.outreach_registration_health_ids AccessShareLock, '
  || 'identity.sealed_demo_members AccessShareLock, identity.sealed_qa_members AccessShareLock, '
  || 'platform.control_settings AccessExclusiveLock, platform.control_settings AccessShareLock, '
  || 'platform.control_settings RowExclusiveLock | added nothing else',
  (select coalesce(string_agg(held.table_name || ' ' || held.mode, ', ' order by held.table_name, held.mode), '')
     from (select table_name, mode from qo_locks where label = 'after'
           intersect select table_name, mode from qo_listed_locks) held)
  || ' | ' || (select coalesce('added ' || string_agg(added.table_name || ' ' || added.mode, ', '
                                                      order by added.table_name, added.mode), 'added nothing else')
                 from (select table_name, mode from qo_locks where label = 'after'
                       except select table_name, mode from qo_locks where label = 'before'
                       except select table_name, mode from qo_listed_locks) added));
select pg_temp.expect('4c the bodies, settings, comments and trigger are exactly what the runner left; the members table unchanged',
  :'bodies_applied' || '|' || :'settings_applied' || '|' || :'comments_applied' || '|' || :'triggers_applied' || '|'
  || :'members_applied',
  pg_temp.bodies() || '|' || pg_temp.settings() || '|' || pg_temp.comments() || '|' || pg_temp.triggers() || '|'
  || pg_temp.members_table());
:run0221
select pg_temp.expect('4d a second run: already applied', '55000 0221: already applied',
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
-- Near-complete states: everything 0221 leaves but one piece is not "already applied".
savepoint s4;
alter table identity.outreach_health_id_claims disable trigger outreach_health_id_claims_sealed_qa;
:run0221
rollback to savepoint s4;
select pg_temp.expect('4e all of 0221 with G11q''s trigger disabled: not in the reviewed state', pg_temp.refused('reviewed'),
  pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
comment on function identity.outreach_health_id_registration(uuid) is 'Changed.';
:run0221
rollback to savepoint s4;
select pg_temp.expect('4f all of 0221 but the registration read''s comment: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.outreach_health_id_claims_sealed_qa() to public;
:run0221
rollback to savepoint s4;
select pg_temp.expect('4g all of 0221 with G11q''s function granted to PUBLIC: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.outreach_health_id_counts() to hid_ehr_runtime;
:run0221
rollback to savepoint s4;
select pg_temp.expect('4h all of 0221 with the counts granted to another runtime: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
grant execute on function identity.outreach_phone_taken(uuid, char(64)[]) to hid_outreach_runtime;
:run0221
rollback to savepoint s4;
select pg_temp.expect('4i all of 0221 with identity.outreach_phone_taken granted to another runtime: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
revoke execute on function identity.outreach_invitation_test_group(uuid, char(64)) from hid_identity_runtime;
:run0221
rollback to savepoint s4;
select pg_temp.expect('4ia all of 0221 with identity.outreach_invitation_test_group granted to no one: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));
select pg_temp.control_check(pg_temp.control_keys() || array['qa_external_mail_enabled', 'qaout_suite_other_enabled']);
:run0221
rollback to savepoint s4;
select pg_temp.expect('4ib all of 0221 with one more key in the controls'' CHECK: not in the reviewed state',
  pg_temp.refused('reviewed'), pg_temp.answer(:'LAST_ERROR_SQLSTATE', :'LAST_ERROR_MESSAGE'));

-- 4s. The off switch (O10), and the invitation page's "this is a test" (O9). The suite's own invitations and
-- acceptances first.
create function pg_temp.invite(group_label text, invitee text) returns text language plpgsql as $$
begin
  return pg_temp.try(format($q$insert into identity.outreach_invitations (id, organization_id, facility_id,
      invited_by_account_id, invited_by_membership_id, invitee_name, invitee_email, link_token_hmac, expires_at)
    select %L, qo_group.organization, qo_group.facility, pg_temp.uid('e2210100', qo_group.organiser),
           qo_group.membership, 'Synthetic Helper', %L, repeat('b', 64), clock_timestamp() + interval '7 days'
      from pg_temp.qo_groups qo_group where qo_group.label = %L returning 'ok'$q$,
    md5('qaout-invite:' || group_label || ':' || invitee)::uuid, invitee, group_label));
end
$$;
create function pg_temp.invitation(group_label text, invitee text) returns uuid language sql immutable as $$
  select md5('qaout-invite:' || group_label || ':' || invitee)::uuid;
$$;
create function pg_temp.accept_new(group_label text, invitee text) returns text language plpgsql as $$
begin
  perform pg_temp.as_account(0, null, null, '');
  perform set_config('app.actor_subject', 'system:auth', true);
  return pg_temp.run(format($q$select result from identity.accept_outreach_invitation_with_password(%L, %L, %L)$q$,
    pg_temp.invitation(group_label, invitee), repeat('b', 64),
    '$argon2id$v=19$m=65536,t=3,p=1$' || repeat('A', 22) || '$' || repeat('B', 43)));
end
$$;
create function pg_temp.accept_signed_in(k integer, group_label text, invitee text) returns text language plpgsql as $$
begin
  perform pg_temp.as_account(k, null, null, 'healthcare-operations');
  return pg_temp.run(format($q$select result from identity.accept_outreach_invitation_for_account(%L, %L)$q$,
    pg_temp.invitation(group_label, invitee), repeat('b', 64)));
end
$$;
-- The invitation page's read (0115's preview): the result, or the refusal.
create function pg_temp.preview(group_label text, invitee text, link text default repeat('b', 64)) returns text
language plpgsql as $$
begin
  perform pg_temp.as_account(0, null, null, '');
  perform set_config('app.actor_subject', 'system:auth', true);
  return pg_temp.run(format('select result from identity.preview_outreach_invitation(%L, %L)',
    pg_temp.invitation(group_label, invitee), link));
end
$$;
create function pg_temp.test_group(group_label text, invitee text, link text default repeat('b', 64),
  subject text default 'system:auth') returns text language plpgsql as $$
begin
  perform pg_temp.as_account(0, null, null, '');
  perform set_config('app.actor_subject', subject, true);
  return pg_temp.run(format('select coalesce(identity.outreach_invitation_test_group(%L, %L)::text, ''null'')',
    pg_temp.invitation(group_label, invitee), link));
end
$$;
-- The switch, set as the suite's owner (an administrator's command writes it and an audit row).
create function pg_temp.external_mail(wanted boolean) returns void language sql as $$
  update platform.control_settings set enabled = wanted where control_key = 'qa_external_mail_enabled';
$$;
-- What there is of an invitation: 'status/failed attempts', or 'none'.
create function pg_temp.invitation_state(group_label text, invitee text) returns text language sql as $$
  select coalesce((select invitation.status || '/' || invitation.failed_attempts from identity.outreach_invitations invitation
                    where invitation.id = pg_temp.invitation(group_label, invitee)), 'none');
$$;
-- Of a registration's codes: 'codes/open codes/failed attempts/audit rows of codes sent'.
create function pg_temp.codes_of(n integer) returns text language sql as $$
  select (select count(*) || '/' || count(*) filter (where challenge.consumed_at is null and challenge.invalidated_at is null)
                 || '/' || coalesce(sum(challenge.failed_attempts), 0)
            from identity.outreach_health_id_challenges challenge
           where challenge.registration_case_id = pg_temp.uid('e2210800', n))
         || '/' || (select count(*) from audit.events event
                     where event.resource_id = pg_temp.uid('e2210800', n)::text
                       and event.action = 'outreach.health-id.code-sent');
$$;
grant execute on all functions in schema pg_temp to public;
savepoint s4s;
select pg_temp.expect('4sa the control is seeded off, by nobody, with its reason; thirteen controls',
  'qa_external_mail_enabled false 1 Test groups'' mail to outside addresses ships off; on only when the website says first '
  || 'that it is a test | 13 | false',
  (select control.control_key || ' ' || control.enabled || ' ' || control.row_version || ' ' || control.reason
     from platform.control_settings control
    where control.control_key = 'qa_external_mail_enabled' and control.updated_by is null)
  || ' | ' || (select count(*)::text from platform.control_settings)
  || ' | ' || pg_temp.try($q$select platform.control_enabled('qa_external_mail_enabled')::text$q$));
-- Off: invitations.
select pg_temp.invite('QG', 'volunteer@gmail.com') || ' | ' || pg_temp.invite('QG', 'volunteer@sub.healthidentitydirectory.com')
       || ' | ' || pg_temp.invite('QG', 'e221-new-helper@healthidentitydirectory.com') || ' | '
       || pg_temp.try($q$update identity.outreach_invitations set invitee_email = 'moved.helper@example.invalid'
            where id = pg_temp.invitation('QG', 'e221-new-helper@healthidentitydirectory.com') returning 'ok'$q$)
       || ' | ' || pg_temp.invite('RG', 'volunteer@gmail.com') as invited_off \gset
select pg_temp.expect('4sb off: the QA group invites the owner''s test address only (not gmail, not a subdomain, and none moved outside), nothing written; a real group invites gmail',
  '55000 SEALED_QA_EXTERNAL_MAIL_OFF | 55000 SEALED_QA_EXTERNAL_MAIL_OFF | ok | 55000 SEALED_QA_EXTERNAL_MAIL_OFF | ok | '
  || 'none none e221-new-helper@healthidentitydirectory.com',
  :'invited_off' || ' | ' || pg_temp.invitation_state('QG', 'volunteer@gmail.com') || ' '
  || pg_temp.invitation_state('QG', 'volunteer@sub.healthidentitydirectory.com') || ' '
  || (select invitation.invitee_email from identity.outreach_invitations invitation
       where invitation.id = pg_temp.invitation('QG', 'e221-new-helper@healthidentitydirectory.com')));
select pg_temp.expect('4sc off: the demo-marked group still invites no one, in its own code',
  '22023 OUTREACH_INVITATION_INVALID', pg_temp.invite('DG', 'dami.helper@example.invalid'));
select pg_temp.preview('QG', 'e221-new-helper@healthidentitydirectory.com') || ' | '
       || pg_temp.accept_new('QG', 'e221-new-helper@healthidentitydirectory.com') || ' | '
       || pg_temp.preview('RG', 'volunteer@gmail.com') || ' | ' || pg_temp.accept_new('RG', 'volunteer@gmail.com')
       as accepted_off \gset
select pg_temp.expect('4sd off: an invitation to the owner''s test address, and a real group''s to gmail, open and are accepted',
  'ready | ready | ready | ready', :'accepted_off');
-- Off: codes.
select pg_temp.start(1, 'qala.outside@example.invalid') as started_off \gset
select pg_temp.expect('4se off: the QA group''s code to an outside address is refused; no code and no audit row',
  '55000 SEALED_QA_EXTERNAL_MAIL_OFF | 0/0/0/0', :'started_off' || ' | ' || pg_temp.codes_of(1));
select pg_temp.start(1, 'e221-patient@healthidentitydirectory.com') || ' | '
       || pg_temp.confirm(1, 'e221-patient@healthidentitydirectory.com') as owner_address_off \gset
select pg_temp.expect('4sf off: a code to the owner''s test address starts and is confirmed; the Health ID is sealed QA',
  pg_temp.uid('e2210900', 1)::text || ' | created/' || pg_temp.hid_of(1) || ' | patient 1, account 1',
  :'owner_address_off' || ' | ' || pg_temp.sealed(1));
select pg_temp.start(21, 'rafa.outside@example.invalid') || ' | ' || pg_temp.confirm(21, 'rafa.outside@example.invalid')
       || ' | ' || pg_temp.unclaimed(3) as not_touched_off \gset
select pg_temp.expect('4sg off: a real group''s code to an outside address and the QA group''s no-contact path are not touched',
  pg_temp.uid('e2210900', 21)::text || ' | created/' || pg_temp.hid_of(21) || ' | ' || pg_temp.hid_of(3) || '/false',
  :'not_touched_off');
rollback to savepoint s4s;
-- Sent while on, then switched off: refused, nothing created, cancelled or counted; on again, they work.
select pg_temp.external_mail(true);
select pg_temp.invite('QG', 'volunteer@gmail.com') || ' | ' || pg_temp.start(1, 'qala.outside@example.invalid') || ' | '
       || pg_temp.start(11, 'qeta.outside@example.invalid') || ' | ' || pg_temp.confirm(11, 'qeta.outside@example.invalid')
       || ' | ' || pg_temp.invite('QG', 'e221-real-helper@healthidentitydirectory.com') as sent_on \gset
select pg_temp.expect('4sh on: the invitation and the codes go outside',
  'ok | ' || pg_temp.uid('e2210900', 1)::text || ' | ' || pg_temp.uid('e2210900', 11)::text || ' | created/'
  || pg_temp.hid_of(11) || ' | ok', :'sent_on');
-- (A signed-in acceptance at an outside address: the invitation moved to that login's own.)
savepoint s4s_signed_in;
update identity.outreach_invitations set invitee_email = 'qaout-real-volunteer@example.invalid'
 where id = pg_temp.invitation('QG', 'e221-real-helper@healthidentitydirectory.com');
select pg_temp.external_mail(false);
select pg_temp.expect('4si switched off: a signed-in acceptance of an outside invitation answers qa_external_mail_off',
  'qa_external_mail_off', pg_temp.accept_signed_in(4, 'QG', 'e221-real-helper@healthidentitydirectory.com'));
rollback to savepoint s4s_signed_in;
select pg_temp.external_mail(false);
select pg_temp.preview('QG', 'volunteer@gmail.com') || ' | ' || pg_temp.accept_new('QG', 'volunteer@gmail.com') || ' | '
       || pg_temp.confirm(1, 'qala.outside@example.invalid') as stopped \gset
select pg_temp.expect('4sj switched off: the outside invitation can''t be opened or accepted and the outside code can''t be confirmed; no login, no Health ID; the invitation still pending, the code still open, no attempt counted',
  'qa_external_mail_off | qa_external_mail_off | 55000 SEALED_QA_EXTERNAL_MAIL_OFF | 0 | pending/0 | 1/1/0/1 | true',
  :'stopped' || ' | ' || (select count(*)::text from auth.accounts account
                           where account.email in ('volunteer@gmail.com', 'qala.outside@example.invalid'))
  || ' | ' || pg_temp.invitation_state('QG', 'volunteer@gmail.com') || ' | ' || pg_temp.codes_of(1)
  || ' | ' || (pg_temp.patient_of(1) is null)::text);
select pg_temp.expect('4sk switched off: a new code to the same address is refused too; a Health ID already created is still answered; a wrong link is still invalid',
  '55000 SEALED_QA_EXTERNAL_MAIL_OFF | replayed/' || pg_temp.hid_of(11) || ' | invalid',
  pg_temp.start(12, 'qala.outside@example.invalid') || ' | ' || pg_temp.confirm(11, 'qeta.outside@example.invalid') || ' | '
  || pg_temp.preview('QG', 'volunteer@gmail.com', repeat('c', 64)));
select pg_temp.external_mail(true);
select pg_temp.preview('QG', 'volunteer@gmail.com') || ' | ' || pg_temp.accept_new('QG', 'volunteer@gmail.com') || ' | '
       || pg_temp.confirm(1, 'qala.outside@example.invalid') as on_again \gset
select pg_temp.expect('4sl switched on again: the same invitation opens and is accepted, the same code is confirmed, both sealed QA',
  'ready | ready | created/' || pg_temp.hid_of(1) || ' | patient 1, account 1 | 1',
  :'on_again' || ' | ' || pg_temp.sealed(1) || ' | '
  || (select count(*)::text from identity.sealed_qa_members member join auth.accounts account on account.id = member.member_id
       where member.member_kind = 'account' and account.email = 'volunteer@gmail.com'));
rollback to savepoint s4s;
-- A control that cannot be read counts as off.
delete from platform.control_settings where control_key = 'qa_external_mail_enabled';
select pg_temp.expect('4sm the control''s row missing: counts as off, a real group still not touched',
  '55000 PLATFORM_CONTROL_UNAVAILABLE | 55000 SEALED_QA_EXTERNAL_MAIL_OFF | 55000 SEALED_QA_EXTERNAL_MAIL_OFF | '
  || pg_temp.uid('e2210900', 21)::text || ' | ok',
  pg_temp.try($q$select platform.control_enabled('qa_external_mail_enabled')::text$q$) || ' | '
  || pg_temp.start(1, 'qala.outside@example.invalid') || ' | ' || pg_temp.invite('QG', 'volunteer@gmail.com') || ' | '
  || pg_temp.start(21, 'rafa.outside@example.invalid') || ' | ' || pg_temp.invite('RG', 'volunteer@gmail.com'));
rollback to savepoint s4s;
-- O9: whether an invitation's link is a test group's.
select pg_temp.invite('QG', 'e221-new-helper@healthidentitydirectory.com') || ' | ' || pg_temp.invite('RG', 'volunteer@gmail.com')
       as invited_for_page \gset
select pg_temp.expect('4sn identity.outreach_invitation_test_group: the QA group''s invitation true, a real one''s false; a wrong link and an unknown invitation null, no attempt counted; only the system actor',
  'ok | ok | true | false | null | null | 42501 OUTREACH_ORGANISER_SIGNUP_DENIED | pending/0',
  :'invited_for_page' || ' | ' || pg_temp.test_group('QG', 'e221-new-helper@healthidentitydirectory.com') || ' | '
  || pg_temp.test_group('RG', 'volunteer@gmail.com') || ' | '
  || pg_temp.test_group('QG', 'e221-new-helper@healthidentitydirectory.com', repeat('c', 64)) || ' | '
  || pg_temp.test_group('QG', 'nobody@example.invalid') || ' | '
  || pg_temp.test_group('QG', 'e221-new-helper@healthidentitydirectory.com', repeat('b', 64), 'synthetic:qaout-4') || ' | '
  || pg_temp.invitation_state('QG', 'e221-new-helper@healthidentitydirectory.com'));
rollback to savepoint s4s;
-- On for the rest of the suite: from here a QA group's mail goes to any address.
select pg_temp.external_mail(true);

-- 5. At the QA group (QV, the QA volunteer). The counts, the platform overview and 0170's summary first. (A check
-- reads in a statement after the one that acts: a statement's own reads do not see what its functions write.)
select pg_temp.counts() as counts_before, pg_temp.overview() as overview_before, pg_temp.summary() as summary_before \gset
select pg_temp.registration(1) as read_1, pg_temp.start(1, 'qala.outside@example.invalid') as started_1 \gset
select pg_temp.expect('5a the QA group''s registration is read; a code to an outside address starts (a challenge and an audit row)',
  'Qala Emailone | ' || pg_temp.uid('e2210900', 1)::text || ' | 1 | 1',
  :'read_1' || ' | ' || :'started_1' || ' | '
  || (select count(*)::text from identity.outreach_health_id_challenges challenge
       where challenge.registration_case_id = pg_temp.uid('e2210800', 1))
  || ' | ' || (select count(*)::text from audit.events event
                where event.resource_id = pg_temp.uid('e2210800', 1)::text and event.action = 'outreach.health-id.code-sent'));
select pg_temp.confirm(1, 'qala.outside@example.invalid') as confirmed_1 \gset
select pg_temp.expect('5b confirmed: created; the account and the patient sealed QA; link, identifier and CONTACT_VERIFIED assurance; audit {channel, contactVerified, sealedQa}',
  'created/' || pg_temp.hid_of(1) || ' | patient 1, account 1 | 1/1/CONTACT_VERIFIED hid-public-signup | '
  || 'outreach.health-id.created {"channel": "email", "sealedQa": true, "contactVerified": true}',
  :'confirmed_1' || ' | ' || pg_temp.sealed(1) || ' | '
  || (select count(*)::text from identity.outreach_registration_health_ids link
       where link.registration_case_id = pg_temp.uid('e2210800', 1)) || '/'
  || (select count(*)::text from identity.patient_identifiers identifier
       where identifier.patient_id = pg_temp.patient_of(1) and identifier.identifier_type = 'hid_code') || '/'
  || (select assurance.state || ' ' || assurance.source_system from identity.patient_assurance_states assurance
       where assurance.patient_id = pg_temp.patient_of(1))
  || ' | ' || pg_temp.audit_of(1));
select pg_temp.confirm(1, 'qala.outside@example.invalid') as replayed_1 \gset
select pg_temp.expect('5c a replay answers replayed, with no second member row',
  'replayed/' || pg_temp.hid_of(1) || ' | patient 1, account 1 | 2',
  :'replayed_1' || ' | ' || pg_temp.sealed(1) || ' | '
  || (select count(*)::text from identity.sealed_qa_members member
       where member.member_id in (pg_temp.patient_of(1), pg_temp.account_of(1))));
select pg_temp.unclaimed(2) as unclaimed_2, pg_temp.unclaimed(3) as unclaimed_3 \gset
select pg_temp.expect('5d the no-contact path at the QA group, with a phone and without: created; the patient sealed, no account; the claim; audit sealedQa',
  pg_temp.hid_of(2) || '/false | patient 1, account none | 1 | ' || pg_temp.hid_of(3) || '/false | patient 1, account none | 1 | '
  || 'outreach.health-id.created-unclaimed {"channel": "none", "sealedQa": true, "phoneOnRecord": true} | '
  || 'outreach.health-id.created-unclaimed {"channel": "none", "sealedQa": true, "phoneOnRecord": false}',
  :'unclaimed_2' || ' | ' || pg_temp.sealed(2) || ' | '
  || (select count(*)::text from identity.outreach_health_id_claims claim where claim.patient_id = pg_temp.patient_of(2))
  || ' | ' || :'unclaimed_3' || ' | ' || pg_temp.sealed(3) || ' | '
  || (select count(*)::text from identity.outreach_health_id_claims claim where claim.patient_id = pg_temp.patient_of(3))
  || ' | ' || pg_temp.audit_of(2) || ' | ' || pg_temp.audit_of(3));
select pg_temp.expect('5e the QA group''s Health IDs are not counted: the outreach counts, the platform overview''s registered patients and 0170''s summary (where applied) are as before them',
  :'counts_before' || ' | ' || :'overview_before' || ' | ' || :'summary_before' || ' | 3',
  pg_temp.counts() || ' | ' || pg_temp.overview() || ' | ' || pg_temp.summary() || ' | '
  || (select count(*)::text from identity.outreach_registration_health_ids link
       where identity.sealed_qa_facility(link.facility_id)));
-- A Health ID a QA group made starts no paid NIN check of its own: the patient's own login, signed in, is refused at
-- QoreID's quota (0123's G6q and what may replace it), whichever side its NIN is declared on, and no row is written.
savepoint s5nin;
update auth.accounts account set status = 'active' from identity.patients patient
 where patient.id = pg_temp.patient_of(1) and account.id = patient.account_id;
insert into auth.sessions (id, account_id, family_id, refresh_token_sha256, access_jti, account_token_version,
  authentication_method, issued_at, expires_at, absolute_expires_at, session_kind, patient_id)
select pg_temp.uid('e2210c00', 1), patient.account_id, pg_temp.uid('e2210c00', 1),
       md5('qaout-session:1') || md5('qaout-session-two:1'), gen_random_uuid(), account.token_version, 'password',
       clock_timestamp(), clock_timestamp() + interval '1 hour', clock_timestamp() + interval '2 hours', 'patient',
       patient.id
  from identity.patients patient join auth.accounts account on account.id = patient.account_id
 where patient.id = pg_temp.patient_of(1);
create function pg_temp.own_nin_check(side text) returns text language plpgsql as $$
begin
  perform pg_temp.as_account(0, null, null, 'direct-care');
  perform set_config('app.actor_subject', (select account.subject from identity.patients patient
    join auth.accounts account on account.id = patient.account_id where patient.id = pg_temp.patient_of(1)), true);
  perform set_config('hid.nin_lookup_side', side, true);
  if identity.patient_self_session(platform.current_actor_subject(), pg_temp.uid('e2210c00', 1)) is null then
    return 'no session';
  end if;
  perform platform.consume_qoreid_quota('patient_nin', null, pg_temp.uid('e2210c00', 1), null, null);
  return 'admitted';
exception when others then
  return sqlstate;
end
$$;
select pg_temp.expect('5ea a Health ID a QA group made starts no paid NIN check of its own: refused with either side declared, no quota row written',
  '42501 | 42501 | 0',
  pg_temp.own_nin_check('') || ' | ' || pg_temp.own_nin_check('sealed_qa') || ' | '
  || (select count(*)::text from platform.qoreid_quota_counters counter join identity.patients patient
        on patient.account_id = counter.scope_id where patient.id = pg_temp.patient_of(1)));
rollback to savepoint s5nin;
-- G9q and the acceptance as 0221 leaves them (O5, O6): a QA group invites any address 0115 accepts, and a new helper's
-- acceptance there seals the new account QA before its staff record and membership, so G2q admits it.
-- The signed-in acceptance as a login named by its subject (a login a command created has no synthetic subject).
create function pg_temp.accept_as(subject text, group_label text, invitee text) returns text language plpgsql as $$
begin
  perform pg_temp.as_account(0, null, null, 'healthcare-operations');
  perform set_config('app.actor_subject', subject, true);
  return pg_temp.run(format($q$select result from identity.accept_outreach_invitation_for_account(%L, %L)$q$,
    pg_temp.invitation(group_label, invitee), repeat('b', 64)));
end
$$;
-- "Start an outreach group" as a login named by its subject.
create function pg_temp.start_group_as(subject text, group_name text) returns text language plpgsql as $$
begin
  perform pg_temp.as_account(0, null, null, 'healthcare-operations');
  perform set_config('app.actor_subject', subject, true);
  return pg_temp.run(format($q$select result || ' ' || (organization_id is not null)
      from identity.activate_outreach_organiser_for_account(%L, 'group', null, %L, %L,
        decode(repeat('cd', 32), 'hex'), 'k1')$q$, group_name, identity.outreach_organiser_terms_version(),
      encode(sha256(convert_to('qaout-group-phone-' || subject, 'UTF8')), 'hex')));
end
$$;
grant execute on all functions in schema pg_temp to public;
savepoint s5;
select pg_temp.invite('QG', 'volunteer@gmail.com') || ' | ' || pg_temp.invite('QG', 'volunteer@sub.healthidentitydirectory.com')
       || ' | ' || pg_temp.invite('QG', 'e221-new-helper@healthidentitydirectory.com') || ' | '
       || pg_temp.try($q$update identity.outreach_invitations set invitee_email = 'moved.helper@example.invalid'
            where id = pg_temp.invitation('QG', 'volunteer@sub.healthidentitydirectory.com') returning 'ok'$q$)
       as invited_qa \gset
select pg_temp.expect('5f G9q: the QA group invites gmail and a subdomain as it invites the owner''s domain; an invitation moved to another domain is accepted',
  'ok | ok | ok | ok | 1', :'invited_qa' || ' | '
  || (select count(*)::text from identity.outreach_invitations
       where invitee_email = 'moved.helper@example.invalid'));
select pg_temp.accept_new('QG', 'volunteer@gmail.com') as accepted_new \gset
select account.id as helper_account, account.subject as helper_subject from auth.accounts account
 where account.email = 'volunteer@gmail.com' \gset
select pg_temp.expect('5g a new outside helper''s acceptance at the QA group: ready; the account sealed QA; its staff record, membership and outreach_volunteer role at the group; the invitation accepted',
  'ready | account 1 | staff 1 | membership 1 | role 1 | accepted',
  :'accepted_new' || ' | account '
  || (select count(*)::text from identity.sealed_qa_members member
       where member.member_kind = 'account' and member.member_id = :'helper_account'::uuid)
  || ' | staff ' || (select count(*)::text from identity.staff staff where staff.account_id = :'helper_account'::uuid)
  || ' | membership ' || (select count(*)::text from identity.staff_facility_memberships membership
                          where membership.account_id = :'helper_account'::uuid
                            and membership.facility_id = (select facility from qo_groups where label = 'QG'))
  || ' | role ' || (select count(*)::text from auth.account_roles role_row
                    where role_row.account_id = :'helper_account'::uuid and role_row.role_code = 'outreach_volunteer'
                      and role_row.facility_id = (select facility from qo_groups where label = 'QG'))
  || ' | ' || (select invitation.status from identity.outreach_invitations invitation
                where invitation.id = pg_temp.invitation('QG', 'volunteer@gmail.com')));
-- A new helper at the owner's domain (invited in 5f) is sealed the same way, and that login may then start a QA
-- group of its own: a sealed "QA ..." group.
select pg_temp.accept_new('QG', 'e221-new-helper@healthidentitydirectory.com') as accepted_domain_helper \gset
-- (One row whether or not the acceptance made the login, so that 5ga reports a failure.)
select coalesce(account.id, '00000000-0000-4000-8000-000000000000'::uuid) as domain_helper_account,
       coalesce(account.subject, 'none') as domain_helper_subject
  from (select 1) one_row
  left join auth.accounts account on account.email = 'e221-new-helper@healthidentitydirectory.com' \gset
select pg_temp.start_group_as(:'domain_helper_subject', 'QA Owner Helper Group') as domain_helper_group \gset
select pg_temp.expect('5ga a new owner''s-domain helper''s acceptance at the QA group: ready; the account sealed QA; its membership and outreach_volunteer role at the group; then its own "QA Owner Helper Group" starts, sealed QA',
  'ready | account 1 | membership 1 | role 1 | started true | sealed true',
  :'accepted_domain_helper' || ' | account '
  || (select count(*)::text from identity.sealed_qa_members member
       where member.member_kind = 'account' and member.member_id = :'domain_helper_account'::uuid)
  || ' | membership ' || (select count(*)::text from identity.staff_facility_memberships membership
                          where membership.account_id = :'domain_helper_account'::uuid
                            and membership.facility_id = (select facility from qo_groups where label = 'QG'))
  || ' | role ' || (select count(*)::text from auth.account_roles role_row
                    where role_row.account_id = :'domain_helper_account'::uuid and role_row.role_code = 'outreach_volunteer'
                      and role_row.facility_id = (select facility from qo_groups where label = 'QG'))
  || ' | ' || :'domain_helper_group' || ' | sealed '
  || (select coalesce(bool_and(identity.sealed_qa_facility(organisation.facility_id)), false)::text
        from identity.outreach_organisations organisation
       where organisation.organiser_account_id = :'domain_helper_account'::uuid));
select pg_temp.invite('RG', 'volunteer@gmail.com') || ' | ' || pg_temp.accept_as(:'helper_subject', 'RG', 'volunteer@gmail.com')
       as helper_at_real \gset
select pg_temp.expect('5h that login is then refused at a real group''s invitation (G2q), no membership there',
  'ok | 42501 SEALED_QA_MEMBERSHIP_REFUSED | 0',
  :'helper_at_real' || ' | '
  || (select count(*)::text from identity.staff_facility_memberships membership
       where membership.account_id = :'helper_account'::uuid
         and membership.facility_id = (select facility from qo_groups where label = 'RG')));
-- Coordinator's Q2, option (b) (this file as built): the outside QA helper may not start a QA group of its own (G8q);
-- the owner's-domain QA organiser and the real organiser started theirs (f1).
select count(*) as members_before_helper_group from identity.sealed_qa_members \gset
select pg_temp.start_group_as(:'helper_subject', 'QA Helper Group') as helper_group \gset
select pg_temp.expect('5i Q2 (b): the outside QA helper''s "QA Helper Group" is refused (42501 SEALED_QA_ORGANISER_REFUSED); no organisation, facility, member row or membership written',
  '42501 SEALED_QA_ORGANISER_REFUSED | 0 | 0 | 0 | 0',
  :'helper_group' || ' | '
  || (select count(*)::text from identity.outreach_organisations organisation
       where organisation.organiser_account_id = :'helper_account'::uuid) || ' | '
  || (select count(*)::text from identity.facilities facility where facility.name = 'QA Helper Group') || ' | '
  || ((select count(*) from identity.sealed_qa_members) - :members_before_helper_group)::text || ' | '
  || (select count(*)::text from identity.staff_facility_memberships membership
       where membership.account_id = :'helper_account'::uuid and membership.membership_role = 'outreach_organiser'));
rollback to savepoint s5;

-- 6. Refusals.
-- 6a. The demo-marked group: every step refused, nothing written.
select pg_temp.registration(41) || ' | ' || pg_temp.start(41, 'dami.outside@example.invalid') || ' | '
       || pg_temp.confirm(41, 'dami.outside@example.invalid') || ' | ' || pg_temp.unclaimed(41) as demo_steps \gset
select pg_temp.expect('6a the demo group: the registration read, start, confirmation and the no-contact path all refused (NOT_AVAILABLE); nothing written',
  '42501 OUTREACH_HEALTH_ID_NOT_AVAILABLE | 42501 OUTREACH_HEALTH_ID_NOT_AVAILABLE | '
  || '42501 OUTREACH_HEALTH_ID_NOT_AVAILABLE | 42501 OUTREACH_HEALTH_ID_NOT_AVAILABLE | 0/0/0/0/0',
  :'demo_steps' || ' | '
  || (select count(*)::text from identity.outreach_health_id_challenges where registration_case_id = pg_temp.uid('e2210800', 41))
  || '/' || (select count(*)::text from identity.outreach_registration_health_ids where registration_case_id = pg_temp.uid('e2210800', 41))
  || '/' || (select count(*)::text from identity.patients where hid_code = pg_temp.hid_of(41))
  || '/' || (select count(*)::text from identity.sealed_demo_members where member_kind in ('patient', 'account')
                and member_id not in (select id from identity.patients) and member_id not in (select id from auth.accounts))
  || '/' || (select count(*)::text from identity.outreach_health_id_claims
              where registration_case_id = pg_temp.uid('e2210800', 41)));
select pg_temp.expect('6aa G9q at the demo-marked group: no invitation, to any address (22023 OUTREACH_INVITATION_INVALID)',
  '22023 OUTREACH_INVITATION_INVALID | 22023 OUTREACH_INVITATION_INVALID | 0',
  pg_temp.invite('DG', 'dami.helper@example.invalid') || ' | '
  || pg_temp.invite('DG', 'e221-demo-helper@healthidentitydirectory.com') || ' | '
  || (select count(*)::text from identity.outreach_invitations invitation
       where invitation.facility_id = (select facility from qo_groups where label = 'DG')));
select pg_temp.expect('6b a hospital''s campaign (not an outreach group): NOT_AVAILABLE',
  '42501 OUTREACH_HEALTH_ID_NOT_AVAILABLE | 42501 OUTREACH_HEALTH_ID_NOT_AVAILABLE',
  pg_temp.registration(51) || ' | ' || pg_temp.unclaimed(51));
-- 6c. EMAIL_TAKEN is global (the unique indexes are): a real login's and a real patient's email at the QA group, a
-- QA patient's at the real group, each refused only after the code is proven (start answers the same for any email).
select pg_temp.expect('6c EMAIL_TAKEN across sides: a real login''s and a real patient''s email at the QA group, a QA patient''s at the real group',
  pg_temp.uid('e2210900', 8)::text || ' | 23505 OUTREACH_HEALTH_ID_EMAIL_TAKEN | ' || pg_temp.uid('e2210900', 9)::text
  || ' | 23505 OUTREACH_HEALTH_ID_EMAIL_TAKEN | ' || pg_temp.uid('e2210900', 27)::text
  || ' | 23505 OUTREACH_HEALTH_ID_EMAIL_TAKEN',
  pg_temp.start(8, 'qaout-real-volunteer@example.invalid') || ' | '
  || pg_temp.confirm(8, 'qaout-real-volunteer@example.invalid') || ' | '
  || pg_temp.start(9, 'Qaout-Patient-Only@example.invalid') || ' | '
  || pg_temp.confirm(9, 'qaout-patient-only@example.invalid') || ' | '
  || pg_temp.start(27, 'qala.outside@example.invalid') || ' | ' || pg_temp.confirm(27, 'qala.outside@example.invalid'));
-- 6d. PHONE_TAKEN per side (O8). The QA patient of registration 3 holds a phone (owner SQL, standing
-- in for B2's verified QA phones); RN, a real patient, holds +...010. What the cross-side calls create is undone.
update identity.patients set phone_lookup_hmac = pg_temp.phone_lookup('+2348022100028'),
       phone_e164_ciphertext = decode(repeat('cd', 40), 'hex'), contact_key_version = 'contact-v1'
 where id = pg_temp.patient_of(3);
savepoint s6d;
select pg_temp.start(10, 'qobi.outside@example.invalid') || ' | ' || pg_temp.unclaimed(10) || ' | '
       || pg_temp.start(28, 'rasaq.outside@example.invalid') || ' | ' || pg_temp.unclaimed(28) as across_sides \gset
select pg_temp.expect('6d PHONE_TAKEN per side (Q4 option B): a real patient''s phone at the QA group, a QA patient''s at the real group: not taken (start and no-contact)',
  pg_temp.uid('e2210900', 10)::text || ' | ' || pg_temp.hid_of(10) || '/false | ' || pg_temp.uid('e2210900', 28)::text
  || ' | ' || pg_temp.hid_of(28) || '/false', :'across_sides');
select pg_temp.expect('6db each side''s own patient''s phone is still taken: a QA patient''s at the QA group, a real patient''s at the real group (start and no-contact)',
  '23505 OUTREACH_HEALTH_ID_PHONE_TAKEN | 23505 OUTREACH_HEALTH_ID_PHONE_TAKEN | 23505 OUTREACH_HEALTH_ID_PHONE_TAKEN | '
  || '23505 OUTREACH_HEALTH_ID_PHONE_TAKEN',
  pg_temp.start(17, 'qamar.outside@example.invalid') || ' | ' || pg_temp.unclaimed(17) || ' | '
  || pg_temp.start(32, 'rabi.outside@example.invalid') || ' | ' || pg_temp.unclaimed(32));
rollback to savepoint s6d;
-- 6dc. identity.outreach_phone_taken, as identity-api's preflight runs it: outreach-health-id.service.ts
-- OUTREACH_PHONE_TAKEN_SQL, word for word (outreach-health-id.spec.ts holds the two equal), as Identity's runtime role
-- and the system actor, with each stored form's lookup.
create function pg_temp.outreach_phone_taken_sql(uuid, char(64)[]) returns table (taken boolean) language sql as $$
select identity.outreach_phone_taken($1::uuid, $2::char(64)[]) as taken
$$;
create function pg_temp.phone_taken(facility uuid, phones text[], subject text default 'system:auth') returns text
language plpgsql as $$
begin
  perform pg_temp.as_account(0, null, null, '');
  perform set_config('app.actor_subject', subject, true);
  return pg_temp.run(format('select taken::text from pg_temp.outreach_phone_taken_sql(%L::uuid, %L::char(64)[])',
    facility, (select array_agg(case when given.phone like '+%' then pg_temp.phone_lookup(given.phone) else given.phone end
                                order by given.n)
                 from unnest(phones) with ordinality given(phone, n))));
end
$$;
grant execute on all functions in schema pg_temp to public;
select pg_temp.expect('6dc identity.outreach_phone_taken: at the QA group a QA patient''s phone only, at the real group, the demo-marked group and QA Hospital each its own side, any stored form',
  'false | true | true | false | true | true | false | true',
  pg_temp.phone_taken((select facility from qo_groups where label = 'QG'), array['+2348022100010']) || ' | '
  || pg_temp.phone_taken((select facility from qo_groups where label = 'QG'), array['+2348022100028']) || ' | '
  || pg_temp.phone_taken((select facility from qo_groups where label = 'RG'), array['+2348022100010']) || ' | '
  || pg_temp.phone_taken((select facility from qo_groups where label = 'RG'), array['+2348022100028']) || ' | '
  || pg_temp.phone_taken((select facility from qo_groups where label = 'DG'), array['+2348022100010']) || ' | '
  || pg_temp.phone_taken(pg_temp.uid('e2210000', 62), array['+2348022100028']) || ' | '
  || pg_temp.phone_taken((select facility from qo_groups where label = 'RG'), array['+2348022100099', '+2348022100098'])
  || ' | '
  || pg_temp.phone_taken((select facility from qo_groups where label = 'RG'), array['+2348022100099', '+2348022100010']));
select pg_temp.expect('6dd identity.outreach_phone_taken refuses a session other than the system actor, no lookup, five lookups, one not a lookup and no facility (42501)',
  '42501 PATIENT_ENROLLMENT_DENIED | 42501 PATIENT_ENROLLMENT_DENIED | 42501 PATIENT_ENROLLMENT_DENIED | '
  || '42501 PATIENT_ENROLLMENT_DENIED | 42501 PATIENT_ENROLLMENT_DENIED',
  pg_temp.phone_taken((select facility from qo_groups where label = 'RG'), array['+2348022100010'], 'synthetic:qaout-4')
  || ' | ' || pg_temp.phone_taken((select facility from qo_groups where label = 'RG'), array[]::text[]) || ' | '
  || pg_temp.phone_taken((select facility from qo_groups where label = 'RG'),
       array['+2348022100091', '+2348022100092', '+2348022100093', '+2348022100094', '+2348022100010']) || ' | '
  || pg_temp.phone_taken((select facility from qo_groups where label = 'RG'), array[repeat('g', 64)]) || ' | '
  || pg_temp.phone_taken(null, array['+2348022100010']));
-- 6de. A demo patient's phone counts at a real group, as before 0221, and not at a QA group: RN's phone moved to DN
-- (owner SQL; undone), then the real group's and the QA group's registrations with it, and the reader.
savepoint s6de;
update identity.patients set phone_lookup_hmac = null, phone_e164_ciphertext = null where id = pg_temp.uid('e2210400', 1);
update identity.patients set phone_lookup_hmac = pg_temp.phone_lookup('+2348022100010'),
       phone_e164_ciphertext = decode(repeat('cd', 40), 'hex'), contact_key_version = 'contact-v1'
 where id = pg_temp.uid('e2210400', 2);
select pg_temp.start(32, 'rabi.outside@example.invalid') || ' | ' || pg_temp.unclaimed(32) || ' | '
       || pg_temp.start(10, 'qobi.outside@example.invalid') || ' | ' || pg_temp.unclaimed(10) as demo_phone \gset
select pg_temp.expect('6de a demo patient''s phone: taken at the real group (start and no-contact), not at the QA group; the reader the same',
  '23505 OUTREACH_HEALTH_ID_PHONE_TAKEN | 23505 OUTREACH_HEALTH_ID_PHONE_TAKEN | '
  || pg_temp.uid('e2210900', 10)::text || ' | ' || pg_temp.hid_of(10) || '/false | true | false',
  :'demo_phone' || ' | '
  || pg_temp.phone_taken((select facility from qo_groups where label = 'RG'), array['+2348022100010']) || ' | '
  || pg_temp.phone_taken((select facility from qo_groups where label = 'QG'), array['+2348022100010']));
rollback to savepoint s6de;
-- 6e. G11q on the claims (owner SQL standing in for the claim, not built yet; undone). A real group's live claim
-- (registration 22, kept for 7) and the QA group's (registration 2).
select pg_temp.unclaimed(22) as unclaimed_22 \gset
select pg_temp.expect('6e a real group''s no-contact Health ID with a phone (kept)', pg_temp.hid_of(22) || '/false',
  :'unclaimed_22');
create function pg_temp.claim_owner(n integer, account uuid) returns text language plpgsql as $$
begin
  update identity.outreach_health_id_claims set claimed_account_id = account, claimed_at = clock_timestamp()
   where patient_id = pg_temp.patient_of(n);
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
create function pg_temp.move_claim(from_n integer, to_patient uuid) returns text language plpgsql as $$
begin
  update identity.outreach_health_id_claims set patient_id = to_patient where patient_id = pg_temp.patient_of(from_n);
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end
$$;
savepoint s6e;
select pg_temp.expect('6f G11q: a QA patient''s claim to a real account, a real patient''s to a QA account: SEALED_QA_BOUNDARY; the same side passes',
  '42501 SEALED_QA_BOUNDARY | 42501 SEALED_QA_BOUNDARY | ok | ok',
  pg_temp.claim_owner(2, pg_temp.uid('e2210100', 4)) || ' | ' || pg_temp.claim_owner(22, pg_temp.uid('e2210100', 2))
  || ' | ' || pg_temp.claim_owner(2, pg_temp.uid('e2210100', 2)) || ' | ' || pg_temp.claim_owner(22, pg_temp.uid('e2210100', 4)));
select pg_temp.expect('6g G11q: a claimed row moved to a patient of the other side: SEALED_QA_BOUNDARY; with no account it may move',
  '42501 SEALED_QA_BOUNDARY | 42501 SEALED_QA_BOUNDARY | ok',
  pg_temp.move_claim(2, pg_temp.uid('e2210400', 1)) || ' | ' || pg_temp.move_claim(22, pg_temp.patient_of(3)) || ' | '
  || pg_temp.move_claim(3, pg_temp.uid('e2210400', 1)));
rollback to savepoint s6e;
-- 6h. An existing login accepting across sides (G2q; identity-api answers 409 SEALED_QA_MEMBERSHIP_REFUSED in words).
savepoint s6h;
select pg_temp.invite('QG', 'e221-real-helper@healthidentitydirectory.com') || ' | '
       || pg_temp.invite('RG', 'e221-volunteer@healthidentitydirectory.com') || ' | '
       || pg_temp.accept_signed_in(10, 'QG', 'e221-real-helper@healthidentitydirectory.com') || ' | '
       || pg_temp.accept_signed_in(2, 'RG', 'e221-volunteer@healthidentitydirectory.com') as across \gset
select pg_temp.expect('6h a real login accepting the QA group''s invitation, a QA login accepting the real group''s: refused, no membership, no member row',
  'ok | ok | 42501 SEALED_QA_MEMBERSHIP_REFUSED | 42501 SEALED_QA_MEMBERSHIP_REFUSED | 0 | 0',
  :'across' || ' | '
  || (select count(*)::text from identity.staff_facility_memberships membership
       where (membership.account_id = pg_temp.uid('e2210100', 10)
              and membership.facility_id = (select facility from qo_groups where label = 'QG'))
          or (membership.account_id = pg_temp.uid('e2210100', 2)
              and membership.facility_id = (select facility from qo_groups where label = 'RG')))
  || ' | ' || (select count(*)::text from identity.sealed_qa_members where member_id = pg_temp.uid('e2210100', 10)));
rollback to savepoint s6h;
-- 6i. The seal's order and its one transaction, with suite-only triggers on the link (written last but one).
create function pg_temp.link_order_check() returns trigger language plpgsql as $$
begin
  if identity.sealed_qa_facility(new.facility_id)
     and (not exists (select 1 from identity.sealed_qa_members member
                       where member.member_kind = 'patient' and member.member_id = new.patient_id)
          or (new.account_id is not null
              and not exists (select 1 from identity.sealed_qa_members member
                               where member.member_kind = 'account' and member.member_id = new.account_id))) then
    raise exception 'qaout suite: the link was written before its patient or account was sealed';
  end if;
  return new;
end
$$;
create function pg_temp.link_fails() returns trigger language plpgsql as $$
begin
  if identity.sealed_qa_facility(new.facility_id) then
    raise exception 'qaout suite: a failure after the seal';
  end if;
  return new;
end
$$;
grant execute on all functions in schema pg_temp to public;
savepoint s6i;
create trigger qaout_suite_order before insert on identity.outreach_registration_health_ids
  for each row execute function pg_temp.link_order_check();
select pg_temp.expect('6i the members are written before the link: confirmation and the no-contact path still create at the QA group',
  pg_temp.uid('e2210900', 11)::text || ' | created/' || pg_temp.hid_of(11) || ' | ' || pg_temp.hid_of(15) || '/false',
  pg_temp.start(11, 'qeta.outside@example.invalid') || ' | ' || pg_temp.confirm(11, 'qeta.outside@example.invalid')
  || ' | ' || pg_temp.unclaimed(15));
rollback to savepoint s6i;
create trigger qaout_suite_fails before insert on identity.outreach_registration_health_ids
  for each row execute function pg_temp.link_fails();
select pg_temp.start(11, 'qeta.outside@example.invalid') as started_11 \gset
select pg_temp.confirm(11, 'qeta.outside@example.invalid') || ' | ' || pg_temp.unclaimed(15) as failed_after_seal \gset
select pg_temp.expect('6j a failure after the seal leaves no member row, patient, account or claim',
  'P0001 qaout suite: a failure after the seal | P0001 qaout suite: a failure after the seal | 0/0/0/0',
  :'failed_after_seal' || ' | '
  || (select count(*)::text from identity.patients where hid_code in (pg_temp.hid_of(11), pg_temp.hid_of(15))) || '/'
  || (select count(*)::text from auth.accounts where lower(email) = 'qeta.outside@example.invalid') || '/'
  || (select count(*)::text from identity.outreach_health_id_claims
       where registration_case_id = pg_temp.uid('e2210800', 15)) || '/'
  || (select count(*)::text from identity.sealed_qa_members member
       where (member.member_kind = 'patient' and not exists (select 1 from identity.patients patient
                                                              where patient.id = member.member_id))
          or (member.member_kind = 'account' and not exists (select 1 from auth.accounts account
                                                              where account.id = member.member_id))));
rollback to savepoint s6i;
-- The acceptance: the new helper's account is sealed before attach_outreach_volunteer writes its membership.
create function pg_temp.membership_order_check() returns trigger language plpgsql as $$
begin
  if identity.sealed_qa_facility(new.facility_id)
     and not exists (select 1 from identity.sealed_qa_members member
                      where member.member_kind = 'account' and member.member_id = new.account_id) then
    raise exception 'qaout suite: the membership was written before its account was sealed';
  end if;
  return new;
end
$$;
grant execute on all functions in schema pg_temp to public;
create trigger qaout_suite_membership_order before insert on identity.staff_facility_memberships
  for each row execute function pg_temp.membership_order_check();
select pg_temp.expect('6k the new helper''s account is sealed before its membership: the acceptance at the QA group answers ready',
  'ok | ready', pg_temp.invite('QG', 'order.helper@example.invalid') || ' | '
  || pg_temp.accept_new('QG', 'order.helper@example.invalid'));
rollback to savepoint s6i;

-- 7. Cross-side leakage, both directions.
-- 7a. The claims flag: QA claims at the QA group, every other claim at a real group. Live claims now: QA
-- registration 2's (+...002, a QA patient's), real registration 22's (+...022, a real patient's).
select pg_temp.outreach_triggers(false);
update outreach.registration_cases set phone = '+2348022100022'
 where id in (pg_temp.uid('e2210800', 4), pg_temp.uid('e2210800', 24));
update outreach.registration_cases set phone = '+2348022100002'
 where id in (pg_temp.uid('e2210800', 5), pg_temp.uid('e2210800', 23));
select pg_temp.outreach_triggers(true);
update qo_registrations set phone = '+2348022100022' where n in (4, 24);
update qo_registrations set phone = '+2348022100002' where n in (5, 23);
select pg_temp.expect('7a the claims flag: at the QA group a real claim''s phone is not flagged, a QA claim''s is; at the real group the reverse',
  pg_temp.hid_of(4) || '/false | ' || pg_temp.hid_of(5) || '/true | ' || pg_temp.hid_of(23) || '/false | '
  || pg_temp.hid_of(24) || '/true',
  pg_temp.unclaimed(4) || ' | ' || pg_temp.unclaimed(5) || ' | ' || pg_temp.unclaimed(23) || ' | ' || pg_temp.unclaimed(24));
-- 7b. The name-and-sex flag (no phone): QA patients at the QA group; every patient but a QA one at a real group (the
-- demo patient Dora Demoname counting there, as before 0221).
select pg_temp.expect('7b the name flag: at the QA group a real patient''s name is not flagged, a QA patient''s is, a demo one''s is not; at the real group a QA name is not, a real and a demo one are; no match is not',
  pg_temp.hid_of(6) || '/false | ' || pg_temp.hid_of(7) || '/true | ' || pg_temp.hid_of(16) || '/false | '
  || pg_temp.hid_of(25) || '/false | ' || pg_temp.hid_of(26) || '/true | ' || pg_temp.hid_of(30) || '/true | '
  || pg_temp.hid_of(31) || '/false',
  pg_temp.unclaimed(6) || ' | ' || pg_temp.unclaimed(7) || ' | ' || pg_temp.unclaimed(16) || ' | '
  || pg_temp.unclaimed(25) || ' | ' || pg_temp.unclaimed(26) || ' | ' || pg_temp.unclaimed(30) || ' | '
  || pg_temp.unclaimed(31));
-- 7c. The desks. 0218's "No such patient" check, and the registration read through identity.patients' row-level
-- security (as Identity's runtime role only: the owner reads around it).
create function pg_temp.issued(desk text, n integer) returns text language plpgsql as $$
begin
  perform pg_temp.as_actor(desk);
  return pg_temp.run(format('select identity.desk_health_id_issued(%L::uuid, %L::text)::text',
    (select actor.facility from pg_temp.qo_actors actor where actor.label = desk), pg_temp.hid_of(n)));
end
$$;
grant execute on all functions in schema pg_temp to public;
select pg_temp.expect('7c 0218''s desk check: a QA outreach Health ID is nobody''s at a real desk and the QA desk''s at QA Hospital; a real one the reverse',
  'false | true | true | false',
  pg_temp.issued('HD', 1) || ' | ' || pg_temp.issued('QD', 1) || ' | ' || pg_temp.issued('HD', 22)
  || ' | ' || pg_temp.issued('QD', 22));
\if :qo_as_runtime
set local role hid_identity_api_runtime;
select pg_temp.as_actor('QD');
select count(*)::text || '/' || (select count(*) from identity.patients where full_name = 'Qala Emailone')::text
       || '/' || (select count(*) from identity.patients where hid_code = pg_temp.hid_of(22))::text as qa_desk_read
  from identity.patients where hid_code = pg_temp.hid_of(1) \gset
select pg_temp.as_actor('HD');
select count(*)::text || '/' || (select count(*) from identity.patients where full_name = 'Qala Emailone')::text
       || '/' || (select count(*) from identity.patients where hid_code = pg_temp.hid_of(22))::text as real_desk_read
  from identity.patients where hid_code = pg_temp.hid_of(1) \gset
reset role;
select pg_temp.expect('7d the registration read (row-level security): QA Hospital''s desk finds the QA outreach patient by Health ID and name, not the real one; a real desk the reverse',
  '1/1/0 | 0/0/1', :'qa_desk_read' || ' | ' || :'real_desk_read');
\else
\echo 'qaout suite: not allowed to take Identity''s runtime role: 7d (the registration read through row-level security) is skipped'
\endif
-- 7e. The shared email cap (documented: it protects the mailbox, whatever the side).
select pg_temp.expect('7e three codes to one email at the QA group, then the real group''s code to it: refused (email_daily)',
  pg_temp.uid('e2210900', 12)::text || ' | ' || pg_temp.uid('e2210900', 13)::text || ' | '
  || pg_temp.uid('e2210900', 14)::text || ' | P0001 OUTREACH_HEALTH_ID_TOO_MANY_CODES (email_daily)',
  pg_temp.start(12, 'shared.cap@example.invalid') || ' | ' || pg_temp.start(13, 'shared.cap@example.invalid') || ' | '
  || pg_temp.start(14, 'shared.cap@example.invalid') || ' | ' || pg_temp.start(29, 'shared.cap@example.invalid'));

-- 8. The demo unchanged: no member row from the demo attempts; 0098's demo seal facility helper as it was.
select pg_temp.expect('8a no QA or demo member row for anything the demo group tried; the demo seal''s facility helper as 0098 made it',
  '0 | d91d91c1d3e1a455e49c5960f313a6e7',
  (select count(*)::text from identity.outreach_registration_health_ids link
    where link.facility_id = (select facility from qo_groups where label = 'DG'))
  || ' | ' || (select md5(prosrc) from pg_proc where oid = 'identity.sealed_demo_facility(uuid)'::regprocedure));

-- 9. A real group unchanged.
select pg_temp.start(21, 'rafa.outside@example.invalid') || ' | ' || pg_temp.confirm(21, 'rafa.outside@example.invalid')
       as real_email_path \gset
select pg_temp.expect('9a the real group''s email path: created, no member row, audit keys exactly {channel, contactVerified}',
  pg_temp.uid('e2210900', 21)::text || ' | created/' || pg_temp.hid_of(21) || ' | patient 0, account 0 | '
  || 'outreach.health-id.created {"channel": "email", "contactVerified": true}',
  :'real_email_path' || ' | ' || pg_temp.sealed(21) || ' | ' || pg_temp.audit_of(21));
select pg_temp.expect('9b the real group''s no-contact Health IDs: no member row; audit keys exactly {channel, phoneOnRecord}',
  'patient 0, account none | outreach.health-id.created-unclaimed {"channel": "none", "phoneOnRecord": true}',
  pg_temp.sealed(22) || ' | ' || pg_temp.audit_of(22));
select pg_temp.expect('9c G9q at a real group: any address', 'ok', pg_temp.invite('RG', 'helper@gmail.com'));
savepoint s9;
select pg_temp.invite('RG', 'new-real-helper@example.invalid') || ' | '
       || pg_temp.accept_new('RG', 'new-real-helper@example.invalid') as real_helper \gset
select pg_temp.expect('9d a new helper''s acceptance at the real group: ready, and no member row for the new login',
  'ok | ready | 1 | 0', :'real_helper' || ' | '
  || (select count(*)::text from auth.accounts account where account.email = 'new-real-helper@example.invalid')
  || ' | ' || (select count(*)::text from identity.sealed_qa_members member
                join auth.accounts account on account.id = member.member_id
               where account.email = 'new-real-helper@example.invalid'));
rollback to savepoint s9;
select pg_temp.expect('9e the counts: the real group''s eight Health IDs (one by email, seven with no contact, three flagged); the QA group''s eight (two flagged) left out',
  '8/1/7/7/3 | 8', pg_temp.counts() || ' | '
  || (select count(*)::text from identity.outreach_registration_health_ids link
       where identity.sealed_qa_facility(link.facility_id)));
-- 9f. The counts leave a QA group's link out by its facility, whatever its patient: an owner-SQL link at the QA group
-- to a patient that is not sealed (standing in for a bypass; no path writes one) is not counted either.
savepoint s9f;
insert into identity.outreach_registration_health_ids (registration_case_id, facility_id, patient_id, account_id,
  hid_code, challenge_id, created_via, possible_duplicate, created_by_account_id, created_by_membership_id)
select pg_temp.uid('e2210800', 13), actor.facility, pg_temp.uid('e2210400', 1), null, 'HID-QXBYPASS', null,
       'unclaimed', true, pg_temp.uid('e2210100', actor.k), actor.membership
  from qo_actors actor where actor.label = 'QV';
select pg_temp.expect('9f an unsealed patient''s link at the QA group (a bypass): not counted, the counts as in 9e',
  '8/1/7/7/3 | 9', pg_temp.counts() || ' | '
  || (select count(*)::text from identity.outreach_registration_health_ids link
       where identity.sealed_qa_facility(link.facility_id)));
rollback to savepoint s9f;

-- 10. The callers.
select pg_temp.expect('10a EXECUTE on the ten bodies as before (the five Health ID bodies: the Identity and schema test runtimes; the acceptance: the Identity runtime; G9q, G8q and the link read: no role; platform.control_enabled: PUBLIC), identity.outreach_phone_taken and identity.outreach_invitation_test_group for the Identity runtime only; G11q''s function and identity.sealed_qa_mail_off for no role; no runtime privilege on the members table',
  'true | true | true',
  ((select count(*) from unnest((pg_temp.targets())[1:4] || (pg_temp.targets())[8]) signature(name)
      where has_function_privilege('hid_identity_runtime', signature.name, 'EXECUTE')
        and has_function_privilege('hid_schema_test_runtime', signature.name, 'EXECUTE')
        and not has_function_privilege('hid_outreach_runtime', signature.name, 'EXECUTE')
        and not has_function_privilege('hid_ehr_runtime', signature.name, 'EXECUTE')) = 5
   and (select bool_and(proc.proacl::text = format('{%s=X/%1$s,hid_identity_runtime=X/%1$s}', pg_get_userbyid(proc.proowner)))
          from pg_proc proc where proc.oid in ((pg_temp.new_functions())[2]::regprocedure, (pg_temp.new_functions())[4]::regprocedure))
   and (select proc.proacl::text = format('{%s=X/%1$s,hid_identity_runtime=X/%1$s}', pg_get_userbyid(proc.proowner))
          from pg_proc proc where proc.oid = (pg_temp.targets())[6]::regprocedure)
   and (select bool_and(proc.proacl::text = format('{%s=X/%1$s}', pg_get_userbyid(proc.proowner)))
          from pg_proc proc where proc.oid in ((pg_temp.targets())[5]::regprocedure, (pg_temp.targets())[7]::regprocedure,
                                               (pg_temp.targets())[9]::regprocedure))
   and (select proc.proacl::text = format('{=X/%s,%1$s=X/%1$s}', pg_get_userbyid(proc.proowner))
          from pg_proc proc where proc.oid = (pg_temp.targets())[10]::regprocedure))::text
  || ' | ' || (not exists (select 1 from pg_roles role_row
                            where role_row.rolname like 'hid\_%runtime'
                              and (has_function_privilege(role_row.oid, (pg_temp.new_functions())[1], 'EXECUTE')
                                   or has_function_privilege(role_row.oid, (pg_temp.new_functions())[3], 'EXECUTE'))))::text
  || ' | ' || (not exists (select 1 from pg_roles role_row
                            where role_row.rolname like 'hid\_%' and not role_row.rolsuper
                              and role_row.oid <> (select relation.relowner from pg_class relation
                                                    where relation.oid = 'identity.sealed_qa_members'::regclass)
                              and has_table_privilege(role_row.oid, 'identity.sealed_qa_members',
                                                      'SELECT,INSERT,UPDATE,DELETE')))::text);

rollback;
\if :qo_dblink_usable
\if :qo_dblink_create
drop extension dblink;
\endif
\endif

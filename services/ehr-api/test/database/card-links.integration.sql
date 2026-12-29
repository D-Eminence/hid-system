\set ON_ERROR_STOP on
-- Card links (0186; Akos handover step 8, the design and critique of
-- 2026-11-04 and the owner's answers "all recommended"). Rollback-only;
-- synthetic values only; uuid prefix e8. Identity commands run as
-- hid_identity_api_runtime and the EHR read as hid_ehr_api_runtime, as the
-- services run them. Ages are set with triggers off (session_replication_role
-- replica), as only a test may.
--   1. Shape and privileges: five tables under forced RLS with one owner
--      policy, no grant, no-delete and no-truncate triggers; the 13 identity
--      commands executable by the identity runtimes only, the three EHR
--      functions by the EHR runtimes only, the helpers by nobody; eleven
--      SELECT-only card_share_read policies; the deletion trigger.
--   2. Create: created, replayed (same key and body), IDEMPOTENCY_KEY_REUSED;
--      a second link to the same address ends the first once its email is
--      accepted (replaced, address erased, view and code ended), or once it is
--      used when the outcome never came back; an email refused for good ends
--      the new link as not_sent, leaves the first and counts for nothing;
--      invalid input; 2 a day per address, 5 a
--      day, 20 live; a link to a blocked address or an address past 50
--      emails a day across patients is not emailed, recorded ended as
--      not_sent and replaces no live link; the new-link email to the patient
--      queued; another patient's session cannot end it or record its email's
--      outcome; ending is idempotent.
--      A sealed tenant's patient (0098's demo, 0123's QA) sends only to an
--      address identity.sealed_demo_contact_allowed allowed in the same
--      transaction; anything else is refused and nothing is written.
--   3. Codes: unknown, ended and expired tokens answer the same 'ended'; a
--      code a minute, 3 an hour, 6 a Lagos day, each refusal audited; a new
--      code ends the old one; a code more than 10 minutes old is refused.
--   4. Verify: wrong tries, a right code from another browser is wrong, 5
--      wrong kill the code, 15 on the link lock it an hour (patient told),
--      also when a new code comes before each fifth try, issue and verify
--      refuse while locked, 15 more end the link (patient told once); an
--      expired code; an answer without a live code is audited once an hour per
--      link (3,000 of them, one row) and uses no try; a right code opens one view
--      (open count, audit, inbox, one email row per Lagos day); a second open
--      ends the first view (one view per link); opens of one link within 30
--      minutes share one notice (unread again), a later one makes another.
--   5. EHR context: a live view reads its own patient's completed visits,
--      signed notes and their current revision, the imported history (each
--      record's current version alone) and profile, the reported health
--      information and active entries only; the "Imported paper records"
--      visit (0113) only once it holds a signed note, as the patient's own
--      read shows it; a signed or amended note stays off the card once its
--      visit is entered in error, by each note policy alone and by ehr-api's
--      own query alone, and stays on it while the visit has any other status,
--      cancelled too; the function that says so answers nobody else;
--      "Card only" reads the reported health information only or, until the
--      patient's first save, what their old Health ID kept; nothing for
--      another patient, an ended, expired or replaced view, an ended link or
--      one past its end, an inactive patient, a login that is not active,
--      disabled for a time or due for deletion, or with a patient, account,
--      session, facility or membership set or no correlation id; every table
--      with rows of the patient's and of others'; SELECT only (no FOR UPDATE rows,
--      no UPDATE); the runtimes cannot read the identity tables or call each
--      other's functions; the patient's own read and a clinician's read are
--      unchanged; the view context audits ehr.card-share.records.read, and the
--      reads still work once the transaction turns read only after it.
--   6. View, close and stop: the card again for a live view; Close; "Stop
--      these emails" blocks the address and ends every live link to it, and
--      only the tables' owner can undo it; it still works from an old email
--      whose link is anonymised.
--   7. Lifecycle: the sweeper ends links past their end, ends views and codes,
--      erases network data after 30 days and the hint, address HMAC and
--      request digest 12 months after the end, the hint also from the
--      patient's notices;
--      patient emails claim (saying whether the link was emailed), lease,
--      retry and record, the new-link one also with notifications off and
--      not before 30 seconds have passed, when it says if the link's own
--      email was refused meanwhile; the
--      receiver's and sweeper's commands need the system actor and a
--      correlation id; account deletion ends and anonymises at once (the
--      notices too) and suppresses emails;
--      guards (every protected column alone, ended stays ended, counters,
--      DELETE, TRUNCATE).
--   8. Audit and Activity: no address, hint, code or token in any audit row;
--      Activity shows card_opened by card_recipient with the hint,
--      card_shared (not_sent when not emailed) and card_ended for every
--      ending with its reason, the patient's and the system's (expiry, a
--      second lock, a block); opens of two links stay two entries; the EHR
--      records read is not an entry.
--   9. What the replaced access log keeps and 0180's marks: 0175's merge and
--      its undo (the kept record's row, a replay not again); a clinician's
--      mark "discussed with the patient" and its withdrawal, once each, with
--      the clinician and the facility and without the test or the reason; a
--      replay, a refusal, Health ID's own withdrawal and a patient's row are
--      no entry; the list is a view, and a self-check (0179) a change.
--  10. More rows than a page of the Activity reads, newer than everything
--      else, change nothing of a page or of the next one, one kind at a time:
--      codes refused, codes asked for in vain, emails that failed, sends
--      refused, and reads of an opened card's records.
set plpgsql.variable_conflict = error;
begin;
set constraints all deferred;

-- 1. Shape and privileges.
do $$
declare
  mismatch text;
  proc_name text;
  identity_commands text[] := array[
    'identity.create_my_card_share(text,uuid,uuid,text,text,bytea,text,text,text,text,text,text,text)',
    'identity.list_my_card_shares(text,uuid)', 'identity.end_my_card_share(text,uuid,uuid)',
    'identity.record_my_card_share_delivery(text,uuid,uuid,text,text,text)',
    'identity.issue_card_share_code(text,uuid,text,text,text,text)', 'identity.record_card_share_code_delivery(uuid,text)',
    'identity.verify_card_share_code(text,text,text,uuid,text,text)', 'identity.card_share_view(uuid,text)',
    'identity.end_card_share_view(uuid,text)', 'identity.stop_card_share_emails(uuid,text)',
    'identity.close_expired_card_shares(integer)', 'identity.claim_card_share_emails(text,integer,integer)',
    'identity.record_card_share_email_outcome(uuid,text,text,text,text)'];
  ehr_functions text[] := array['ehr.card_share_read_context(uuid,text)', 'ehr.card_share_view_context()',
    'ehr.note_visit_entered_in_error(uuid,uuid,uuid)'];
  helpers text[] := array['identity.guard_card_share_mutation()', 'identity.guard_card_share_code_mutation()',
    'identity.guard_card_share_view_mutation()', 'identity.guard_card_share_block_mutation()',
    'identity.card_share_audit(text,text,uuid,uuid,text,text,uuid,jsonb)', 'identity.card_share_patient_state(uuid)',
    'identity.end_card_share_row(uuid,text)', 'identity.close_card_share_if_due(identity.card_shares)',
    'identity.card_share_item(identity.card_shares)', 'identity.card_share_card(identity.card_shares,identity.card_share_views)',
    'identity.queue_card_share_patient_email(identity.card_shares,text)', 'identity.require_card_share_system()',
    'identity.card_share_email_arrived(uuid,text,uuid,jsonb)', 'identity.card_share_patient_recipient(uuid,text)',
    'identity.remove_card_share_address_block(text)', 'identity.close_card_shares_for_deleted_account()'];
begin
  select string_agg(relation.relname, ', ') into mismatch
    from pg_class relation
   where relation.relnamespace = 'identity'::regnamespace
     and relation.relname in ('card_shares', 'card_share_codes', 'card_share_views', 'card_share_patient_emails',
       'card_share_address_blocks')
     and (not relation.relrowsecurity or not relation.relforcerowsecurity
       or (select string_agg(policy.polname, ',') from pg_policy policy where policy.polrelid = relation.oid)
          is distinct from relation.relname || '_owner'
       or exists (select 1 from aclexplode(coalesce(relation.relacl, acldefault('r', relation.relowner))) acl
                   where acl.grantee <> relation.relowner)
       or (select count(*) from pg_trigger trigger_row where trigger_row.tgrelid = relation.oid
             and trigger_row.tgname in (relation.relname || '_no_delete', relation.relname || '_no_truncate')) <> 2);
  if mismatch is not null or (select count(*) from pg_class where relnamespace = 'identity'::regnamespace
      and relname in ('card_shares', 'card_share_codes', 'card_share_views', 'card_share_patient_emails',
        'card_share_address_blocks')) <> 5 then
    raise exception 'Card link tables not as 0186 makes them: %', coalesce(mismatch, 'missing');
  end if;
  foreach proc_name in array identity_commands loop
    select string_agg(coalesce(nullif(privilege.grantee::regrole::text, '-'), 'public'), ', '
        order by privilege.grantee::regrole::text) into mismatch
      from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) privilege
     where p.oid = proc_name::regprocedure and privilege.privilege_type = 'EXECUTE' and privilege.grantee <> p.proowner;
    if mismatch is distinct from 'hid_identity_runtime, hid_schema_test_runtime' then
      raise exception '% is executable by %', proc_name, coalesce(mismatch, 'its owner only');
    end if;
    if has_function_privilege('hid_ehr_api_runtime', proc_name, 'EXECUTE')
       or not has_function_privilege('hid_identity_api_runtime', proc_name, 'EXECUTE') then
      raise exception '% is not the identity runtime''s alone', proc_name;
    end if;
  end loop;
  foreach proc_name in array ehr_functions loop
    select string_agg(coalesce(nullif(privilege.grantee::regrole::text, '-'), 'public'), ', '
        order by privilege.grantee::regrole::text) into mismatch
      from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) privilege
     where p.oid = proc_name::regprocedure and privilege.privilege_type = 'EXECUTE' and privilege.grantee <> p.proowner;
    if mismatch is distinct from 'hid_ehr_runtime, hid_schema_test_runtime' then
      raise exception '% is executable by %', proc_name, coalesce(mismatch, 'its owner only');
    end if;
    if has_function_privilege('hid_identity_api_runtime', proc_name, 'EXECUTE') then
      raise exception 'The identity runtime may call %', proc_name;
    end if;
  end loop;
  foreach proc_name in array helpers loop
    if exists (select 1 from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) privilege
                where p.oid = proc_name::regprocedure and privilege.privilege_type = 'EXECUTE'
                  and privilege.grantee <> p.proowner) then
      raise exception 'The helper % is executable by a role', proc_name;
    end if;
  end loop;
  select string_agg(expected, ', ') into mismatch
    from unnest(identity_commands || ehr_functions) expected
    left join pg_proc proc on proc.oid = to_regprocedure(expected)
   where proc.oid is null or not proc.prosecdef
      or proc.proconfig is distinct from '{"search_path=pg_catalog, pg_temp"}'::text[];
  if mismatch is not null then raise exception 'Without SECURITY DEFINER or search_path: %', mismatch; end if;
  if (select count(*) from pg_policies where schemaname = 'ehr' and policyname like '%\_card\_share\_read'
        and cmd = 'SELECT' and permissive = 'PERMISSIVE') <> 11
     or exists (select 1 from pg_policies where schemaname = 'ehr' and policyname like '%card_share%' and cmd <> 'SELECT') then
    raise exception 'The eleven card-link read policies are not SELECT-only';
  end if;
  -- The whole test of each of the eleven, whitespace aside.
  select string_agg(coalesce(expected.name, policy.tablename::text), ', ') into mismatch
    from (values
      ('encounters', $p$((status = 'completed'::text) AND ehr.card_share_read_context(patient_id, 'records'::text) AND ((NOT imported_paper_records) OR ehr.imported_paper_records_signed(id, patient_id, facility_id)))$p$),
      ('clinical_notes', $p$((status = ANY (ARRAY['signed'::text, 'amended'::text])) AND ehr.card_share_read_context(patient_id, 'records'::text) AND (NOT ehr.note_visit_entered_in_error(encounter_id, patient_id, facility_id)))$p$),
      ('clinical_note_revisions', $p$(ehr.card_share_read_context(patient_id, 'records'::text) AND (EXISTS ( SELECT 1 FROM ehr.clinical_notes n WHERE ((n.id = clinical_note_revisions.clinical_note_id) AND (n.patient_id = clinical_note_revisions.patient_id) AND (n.facility_id = clinical_note_revisions.facility_id) AND (n.current_revision_no = clinical_note_revisions.revision_no) AND (n.status = ANY (ARRAY['signed'::text, 'amended'::text])) AND (NOT ehr.note_visit_entered_in_error(n.encounter_id, n.patient_id, n.facility_id))))))$p$),
      ('imported_medical_records', $p$ehr.card_share_read_context(patient_id, 'records'::text)$p$),
      ('imported_medical_record_versions', $p$(ehr.card_share_read_context(patient_id, 'records'::text) AND (EXISTS ( SELECT 1 FROM ehr.imported_medical_records r WHERE ((r.id = imported_medical_record_versions.record_id) AND (r.patient_id = imported_medical_record_versions.patient_id) AND (r.current_version_id = imported_medical_record_versions.id)))))$p$),
      ('imported_medical_record_files', $p$ehr.card_share_read_context(patient_id, 'records'::text)$p$),
      ('imported_patient_health_profiles', $p$(ehr.card_share_read_context(patient_id, 'records'::text) OR (ehr.card_share_read_context(patient_id, 'card'::text) AND (NOT (EXISTS ( SELECT 1 FROM ehr.patient_reported_health_profiles saved WHERE (saved.patient_id = imported_patient_health_profiles.patient_id))))))$p$),
      ('imported_attachment_bindings', $p$ehr.card_share_read_context(patient_id, 'records'::text)$p$),
      ('imported_attachment_scan_events', $p$ehr.card_share_read_context(patient_id, 'records'::text)$p$),
      ('patient_reported_health_profiles', $p$ehr.card_share_read_context(patient_id, 'card'::text)$p$),
      ('patient_entries', $p$((status = 'active'::text) AND ehr.card_share_read_context(patient_id, 'records'::text))$p$))
         expected(name, qual)
    full join (select tablename, policyname, qual, roles from pg_policies
                where schemaname = 'ehr' and policyname like '%card_share%') policy
      on policy.tablename = expected.name and policy.policyname = expected.name || '_card_share_read'
   where policy.qual is null or expected.name is null or policy.roles <> '{public}'::name[]
      or regexp_replace(policy.qual, '\s+', ' ', 'g') <> expected.qual;
  if mismatch is not null then raise exception 'Card-link read policies differ from the design: %', mismatch; end if;
  if not exists (select 1 from pg_trigger where tgrelid = 'auth.accounts'::regclass
                  and tgname = 'accounts_deleted_card_shares' and tgenabled = 'O')
     or not exists (select 1 from pg_trigger where tgrelid = 'auth.accounts'::regclass
                     and tgname = 'accounts_deleted_web_push' and tgenabled = 'O') then
    raise exception 'The account deletion triggers are not both on auth.accounts';
  end if;
  if has_table_privilege('hid_identity_api_runtime', 'identity.card_shares', 'SELECT')
     or has_table_privilege('hid_ehr_api_runtime', 'identity.card_share_views', 'SELECT') then
    raise exception 'A runtime may read the card link tables';
  end if;
end $$;

-- Transaction contexts as the services set them.
create function pg_temp.as_patient(subject text, correlation text) returns void language sql as $$
  select set_config('app.actor_subject', subject, true), set_config('app.correlation_id', correlation, true);
$$;
create function pg_temp.as_system(correlation text) returns void language sql as $$
  select set_config('app.actor_subject', 'system:auth', true), set_config('app.correlation_id', correlation, true);
$$;
-- ehr-api's withCardShareTransaction.
create function pg_temp.as_card(digest text, correlation text) returns void language sql as $$
  select set_config('app.card_view_digest', digest, true), set_config('app.correlation_id', correlation, true),
    set_config('app.purpose_of_use', 'card-share', true), set_config('app.actor_subject', '', true),
    set_config('app.patient_id', '', true), set_config('app.account_id', '', true),
    set_config('app.session_id', '', true), set_config('app.facility_id', '', true),
    set_config('app.membership_id', '', true), set_config('app.self_authorized_until', '', true);
$$;
create function pg_temp.as_staff(correlation text) returns void language sql as $$
  select set_config('app.actor_subject', 'staff:e8-doctor', true), set_config('app.facility_id',
    'e8d10000-0000-4000-8000-000000000002', true), set_config('app.membership_id', 'e8d30000-0000-4000-8000-000000000001', true),
    set_config('app.purpose_of_use', 'direct-care', true), set_config('app.correlation_id', correlation, true),
    set_config('app.card_view_digest', '', true), set_config('app.patient_id', '', true),
    set_config('app.account_id', '', true), set_config('app.session_id', '', true),
    set_config('app.self_authorized_until', '', true);
$$;
create function pg_temp.h(value text) returns text language sql immutable as $$
  select encode(sha256(convert_to(value, 'UTF8')), 'hex');
$$;
-- The half of a mailbox's HMAC that its stop link carries.
create function pg_temp.mailbox(address text) returns text language sql immutable as $$
  select left(pg_temp.h('address:' || address), 32);
$$;
create function pg_temp.sqlstate_of(statement text) returns text language plpgsql as $$
begin
  execute statement;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $$;
-- The link email's outcome, as identity-api records it after its commit: the link this one replaced.
create function pg_temp.delivered(n integer, share uuid, outcome text) returns uuid language plpgsql as $$
begin
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-00000000000' || n, 'e8-delivered-' || share);
  return identity.record_my_card_share_delivery('patient:e8a10000-0000-4000-8000-00000000000' || n,
    ('e8f10000-0000-4000-8000-00000000000' || n)::uuid, share, outcome, 'ses',
    case when outcome = 'accepted' then null else 'http_422' end);
end $$;
-- Patient n (1 A, 2 B, 3 C) sends a link, its email accepted unless told otherwise (null: nothing recorded):
-- 'outcome|share|replaced|send|capped' or the error.
create function pg_temp.send(n integer, share uuid, address text, token text, scope text, idem text, digest text,
  email text default 'accepted')
returns text language plpgsql as $$
declare
  answer record;
  replaced uuid;
begin
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-00000000000' || n, 'e8-send-' || idem);
  select * into answer from identity.create_my_card_share('patient:e8a10000-0000-4000-8000-00000000000' || n,
    ('e8f10000-0000-4000-8000-00000000000' || n)::uuid, share, pg_temp.h('address:' || address),
    left(address, 1) || '•••@' || split_part(address, '@', 2), decode(repeat('ab', 40), 'hex'), 'test-v1',
    pg_temp.h('token:' || token), scope, '24h', 'card-share-v1', idem, pg_temp.h(digest));
  replaced := answer.replaced_share_id;
  if answer.send_email and email is not null then replaced := pg_temp.delivered(n, answer.share_id, email); end if;
  return format('%s|%s|%s|%s|%s', answer.outcome, answer.share_id, coalesce(replaced::text, ''),
    answer.send_email::text, answer.address_cap_reached::text);
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $$;
-- "Email me a code": 'outcome|retry'.
create function pg_temp.ask(token text, code_id uuid, code text, browser text) returns text language plpgsql as $$
declare answer record;
begin
  perform pg_temp.as_system('e8-ask-' || code_id);
  select * into answer from identity.issue_card_share_code(pg_temp.h('token:' || token), code_id,
    pg_temp.h('code:' || token || ':' || code), 'otp-v1', pg_temp.h('browser:' || browser), pg_temp.h('net:1'));
  return format('%s|%s', answer.outcome, coalesce(answer.retry_after_seconds::text, ''));
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $$;
-- "Open the card": 'outcome|attemptsLeft|retry|viewId'.
create function pg_temp.open(token text, code text, browser text, view_id uuid, secret text) returns text
language plpgsql as $$
declare answer record;
begin
  perform pg_temp.as_system('e8-open-' || view_id);
  select * into answer from identity.verify_card_share_code(pg_temp.h('token:' || token),
    pg_temp.h('code:' || token || ':' || code), pg_temp.h('browser:' || browser), view_id, pg_temp.h('secret:' || secret),
    pg_temp.h('net:1'));
  return format('%s|%s|%s|%s', answer.outcome, coalesce(answer.attempts_left::text, ''),
    coalesce(answer.retry_after_seconds::text, ''), coalesce(answer.card->>'viewId', ''));
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $$;
-- The page's check of a view: 'live' or 'ended'.
create function pg_temp.checked(view_id uuid, secret text) returns text language plpgsql as $$
begin
  perform pg_temp.as_system('e8-check-' || view_id);
  return (select outcome from identity.card_share_view(view_id, pg_temp.h('secret:' || secret)));
end $$;
-- What a card-share transaction reads, as 'encounters,notes,revisions,imported,profile,reported,entries'.
create function pg_temp.reads(secret text) returns text language plpgsql as $$
begin
  perform pg_temp.as_card(pg_temp.h('secret:' || secret), 'e8-read-0001');
  return format('%s,%s,%s,%s,%s,%s,%s',
    (select count(*) from ehr.encounters), (select count(*) from ehr.clinical_notes),
    (select count(*) from ehr.clinical_note_revisions), (select count(*) from ehr.imported_medical_records),
    (select count(*) from ehr.imported_patient_health_profiles),
    (select count(*) from ehr.patient_reported_health_profiles), (select count(*) from ehr.patient_entries));
end $$;
-- The view context, then read only, then the reads (rolled back with its subtransaction, so the transaction
-- stays read-write): 'encounters,notes,reported|sqlstate of the view context while read only'.
create function pg_temp.read_only_reads(secret text) returns text language plpgsql as $$
declare answer text;
begin
  begin
    perform pg_temp.as_card(pg_temp.h('secret:' || secret), 'e8-read-ro01');
    perform * from ehr.card_share_view_context();
    perform set_config('transaction_read_only', 'on', true);
    answer := format('%s,%s,%s|%s', (select count(*) from ehr.encounters), (select count(*) from ehr.clinical_notes),
      (select count(*) from ehr.patient_reported_health_profiles),
      left(pg_temp.sqlstate_of('select * from ehr.card_share_view_context()'), 5));
    raise exception using errcode = 'P0003', message = answer;
  exception when sqlstate 'P0003' then
    return sqlerrm;
  end;
end $$;
create temporary table e8_ids (name text primary key, id uuid not null);
create temporary table e8_claims (kind text, reference text, link_emailed boolean);
grant all on e8_claims to public;
grant all on e8_ids to public;
grant execute on function pg_temp.as_patient(text, text), pg_temp.as_system(text), pg_temp.as_card(text, text),
  pg_temp.as_staff(text), pg_temp.h(text), pg_temp.mailbox(text), pg_temp.sqlstate_of(text),
  pg_temp.send(integer, uuid, text, text, text, text, text, text), pg_temp.delivered(integer, uuid, text),
  pg_temp.ask(text, uuid, text, text),
  pg_temp.open(text, text, text, uuid, text), pg_temp.checked(uuid, text), pg_temp.reads(text), pg_temp.read_only_reads(text) to public;

-- Fixtures. Accounts e8a1...: 1 patient A, 2 patient B, 3 patient C (deleted
-- later), 6 the doctor. A has visits, notes, history, health information and
-- entries; B has one visit.
insert into identity.purpose_of_use_codes (code, display, source_system) values
  ('direct-care', 'Direct patient care', 'card-links-test') on conflict (code) do update set active = true;
insert into auth.accounts (id, subject, email, display_name, status, email_verified_at, source_system) values
  ('e8a10000-0000-4000-8000-000000000001', 'patient:e8a10000-0000-4000-8000-000000000001', 'e8.ada@example.invalid',
   'Ada Cardlink', 'active', clock_timestamp(), 'hid'),
  ('e8a10000-0000-4000-8000-000000000002', 'patient:e8a10000-0000-4000-8000-000000000002', 'e8.bola@example.invalid',
   'Bola Cardlink', 'active', clock_timestamp(), 'hid'),
  ('e8a10000-0000-4000-8000-000000000003', 'patient:e8a10000-0000-4000-8000-000000000003', 'e8.chi@example.invalid',
   'Chi Cardlink', 'active', clock_timestamp(), 'hid'),
  ('e8a10000-0000-4000-8000-000000000006', 'staff:e8-doctor', 'e8-doctor@example.invalid',
   'Cardlink Doctor', 'active', clock_timestamp(), 'hid');
insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, status, notifications_enabled,
  source_system) values
  ('e8b10000-0000-4000-8000-000000000001', 'e8a10000-0000-4000-8000-000000000001', 'HID-E8ADAA', 'Ada', 'Cardlink',
   'Ada Cardlink', 'active', true, 'hid'),
  ('e8b10000-0000-4000-8000-000000000002', 'e8a10000-0000-4000-8000-000000000002', 'HID-E8BULB', 'Bola', 'Cardlink',
   'Bola Cardlink', 'active', true, 'hid'),
  ('e8b10000-0000-4000-8000-000000000003', 'e8a10000-0000-4000-8000-000000000003', 'HID-E8CHEC', 'Chi', 'Cardlink',
   'Chi Cardlink', 'active', true, 'hid');
insert into identity.organizations (id, name, slug) values
  ('e8d10000-0000-4000-8000-000000000001', 'Cardlink Test Org', 'e8-cardlink-test-org');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('e8d10000-0000-4000-8000-000000000002', 'e8d10000-0000-4000-8000-000000000001', 'Cardlink Test Hospital', 'E8P-H',
   'Africa/Lagos', true, 'verified');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role) values
  ('e8d20000-0000-4000-8000-000000000001', 'e8a10000-0000-4000-8000-000000000006', 'Cardlink Doctor',
   'e8-doctor@example.invalid', 'verified', 'doctor');
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active) values
  ('e8d30000-0000-4000-8000-000000000001', 'e8d20000-0000-4000-8000-000000000001', 'e8a10000-0000-4000-8000-000000000006',
   'e8d10000-0000-4000-8000-000000000001', 'e8d10000-0000-4000-8000-000000000002', 'doctor', 'doctor', true, true);
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope,
  purpose_of_use, status, reason, starts_at, expires_at, break_glass, correlation_id, source_system) values
  ('e8c30000-0000-4000-8000-000000000001', 'e8b10000-0000-4000-8000-000000000001', 'e8d20000-0000-4000-8000-000000000001',
   'e8a10000-0000-4000-8000-000000000006', 'e8d30000-0000-4000-8000-000000000001', 'e8d10000-0000-4000-8000-000000000002',
   'write_records', 'direct-care', 'active', 'Cardlink test grant', clock_timestamp() - interval '1 minute',
   clock_timestamp() + interval '1 hour', false, 'e8-grant-0001', 'hid');
insert into auth.sessions (id, account_id, family_id, refresh_token_sha256, access_jti, account_token_version,
  authentication_method, issued_at, expires_at, absolute_expires_at, session_kind, patient_id, revoked_at,
  revocation_reason)
select ('e8f10000-0000-4000-8000-00000000000' || n)::uuid, ('e8a10000-0000-4000-8000-00000000000' || n)::uuid,
  ('e8f10000-0000-4000-8000-00000000000' || n)::uuid, md5('e8-' || n) || md5('e8-' || n), gen_random_uuid(), 1,
  'password', clock_timestamp(), clock_timestamp() + interval '1 hour', clock_timestamp() + interval '2 hours',
  'patient', ('e8b10000-0000-4000-8000-00000000000' || n)::uuid, null, null
  from unnest(array[1, 2, 3]) n;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
values ('e8d40000-0000-4000-8000-000000000001', 'e8a10000-0000-4000-8000-000000000006', 'doctor', 'facility',
  'e8d30000-0000-4000-8000-000000000001', 'e8d10000-0000-4000-8000-000000000002', 'Synthetic clinical fixture author');
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, scope,
  purpose_of_use, status, reason, starts_at, expires_at, break_glass, correlation_id, source_system) values
  ('e8c30000-0000-4000-8000-000000000002', 'e8b10000-0000-4000-8000-000000000002', 'e8d20000-0000-4000-8000-000000000001',
   'e8a10000-0000-4000-8000-000000000006', 'e8d30000-0000-4000-8000-000000000001', 'e8d10000-0000-4000-8000-000000000002',
   'write_records', 'direct-care', 'active', 'Cardlink test grant', clock_timestamp() - interval '1 minute',
   clock_timestamp() + interval '1 hour', false, 'e8-grant-0002', 'hid');
do $$ begin perform pg_temp.as_staff('e8-fixture-0001'); end $$;
-- A's record: visits 1 (completed) and 2 (in progress); notes 1 (signed) and 2 (draft); B's visit 3.
insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
  started_at, ended_at)
select ('e8e10000-0000-4000-8000-00000000000' || n)::uuid,
  case when n = 3 then 'e8b10000-0000-4000-8000-000000000002' else 'e8b10000-0000-4000-8000-000000000001' end::uuid,
  'e8d10000-0000-4000-8000-000000000002', 'e8a10000-0000-4000-8000-000000000006', 'e8d30000-0000-4000-8000-000000000001',
  'ambulatory', case when n = 2 then 'in_progress' else 'completed' end, clock_timestamp() - interval '1 hour',
  case when n = 2 then null else clock_timestamp() end
  from generate_series(1, 3) n;
insert into ehr.clinical_notes (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  note_type, title, status, current_revision_no, signed_at, signed_by)
select ('e8e20000-0000-4000-8000-00000000000' || n)::uuid, 'e8e10000-0000-4000-8000-000000000001',
  'e8b10000-0000-4000-8000-000000000001', 'e8d10000-0000-4000-8000-000000000002', 'e8a10000-0000-4000-8000-000000000006',
  'e8d30000-0000-4000-8000-000000000001', 'progress', 'Synthetic note', case when n = 2 then 'draft' else 'signed' end, 1,
  case when n = 2 then null else clock_timestamp() end,
  case when n = 2 then null else 'e8a10000-0000-4000-8000-000000000006'::uuid end
  from generate_series(1, 2) n;
insert into ehr.clinical_note_revisions (clinical_note_id, patient_id, facility_id, revision_no, content, change_reason,
  created_by, created_by_membership_id)
select id, patient_id, facility_id, 1, 'Synthetic clinical content', 'Synthetic fixture create', created_by,
  created_by_membership_id
  from ehr.clinical_notes where id::text like 'e8e20000-%';
insert into ehr.patient_reported_health_profiles (patient_id, blood_group, genotype, allergies, updated_by_account_id)
values ('e8b10000-0000-4000-8000-000000000001', 'O+', 'AA', 'Synthetic allergy', 'e8a10000-0000-4000-8000-000000000001'),
  ('e8b10000-0000-4000-8000-000000000002', 'A+', 'AS', null, 'e8a10000-0000-4000-8000-000000000002');
insert into ehr.patient_entries (id, patient_id, kind, title, occurred_on, status, withdrawn_at, created_by_account_id,
  request_sha256)
values ('e8e30000-0000-4000-8000-000000000001', 'e8b10000-0000-4000-8000-000000000001', 'visit', 'Synthetic visit',
   current_date - 3, 'active', null, 'e8a10000-0000-4000-8000-000000000001', repeat('a', 64)),
  ('e8e30000-0000-4000-8000-000000000002', 'e8b10000-0000-4000-8000-000000000001', 'test', 'Synthetic removed test',
   current_date - 2, 'withdrawn', clock_timestamp(), 'e8a10000-0000-4000-8000-000000000001', repeat('b', 64));

do $$ begin perform set_config('app.actor_subject', '', true), set_config('app.membership_id', '', true),
  set_config('app.facility_id', '', true), set_config('app.purpose_of_use', '', true); end $$;

-- 2. Create, replay, replace, limits.
set local role hid_identity_api_runtime;
do $$
declare
  answer text;
  first_id uuid := 'e8510000-0000-4000-8000-000000000001';
  listed jsonb;
begin
  answer := pg_temp.send(1, first_id, 'kemi.doctor@example.com', 't1', 'card_and_records', 'e8-idem-0000000001', 'body-1');
  if answer is distinct from format('created|%s||true|false', first_id) then raise exception 'Create: %', answer; end if;
  answer := pg_temp.send(1, 'e8510000-0000-4000-8000-0000000000ff', 'kemi.doctor@example.com', 't1', 'card_and_records',
    'e8-idem-0000000001', 'body-1');
  if answer is distinct from format('replayed|%s||false|false', first_id) then raise exception 'Replay: %', answer; end if;
  answer := pg_temp.send(1, 'e8510000-0000-4000-8000-0000000000ff', 'kemi.doctor@example.com', 't1', 'card_and_records',
    'e8-idem-0000000001', 'body-2');
  if answer not like '55000 IDEMPOTENCY_KEY_REUSED%' then raise exception 'Reused key: %', answer; end if;
  -- Invalid input.
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000001', 'e8-invalid-0001');
  foreach answer in array array[
    format('select identity.create_my_card_share(%L,%L,%L,%L,%L,%L,%L,%L,%L,%L,%L,%L,%L)',
      'patient:e8a10000-0000-4000-8000-000000000001', 'e8f10000-0000-4000-8000-000000000001', gen_random_uuid(),
      pg_temp.h('x'), 'k•••@example.com', '\x' || repeat('ab', 40), 'test-v1', pg_temp.h('tx'), 'card', '30d',
      'card-share-v1', 'e8-idem-0000000099', pg_temp.h('b')),
    format('select identity.create_my_card_share(%L,%L,%L,%L,%L,%L,%L,%L,%L,%L,%L,%L,%L)',
      'patient:e8a10000-0000-4000-8000-000000000001', 'e8f10000-0000-4000-8000-000000000001', gen_random_uuid(),
      pg_temp.h('x'), 'kemi@example.com', '\x' || repeat('ab', 40), 'test-v1', pg_temp.h('tx'), 'card', '24h',
      'card-share-v1', 'e8-idem-0000000099', pg_temp.h('b')),
    format('select identity.create_my_card_share(%L,%L,%L,%L,%L,%L,%L,%L,%L,%L,%L,%L,%L)',
      'patient:e8a10000-0000-4000-8000-000000000001', 'e8f10000-0000-4000-8000-000000000001', gen_random_uuid(),
      pg_temp.h('x'), 'k•••@example.com', '\x' || repeat('ab', 40), 'test-v1', pg_temp.h('tx'), 'everything', '24h',
      'card-share-v1', 'e8-idem-0000000099', pg_temp.h('b'))] loop
    if pg_temp.sqlstate_of(answer) not like '22023 CARD_SHARE_REQUEST_INVALID%' then
      raise exception 'Invalid input accepted: %', pg_temp.sqlstate_of(answer);
    end if;
  end loop;
  -- Another session: refused.
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000001', 'e8-wrong-session');
  answer := pg_temp.sqlstate_of(format('select identity.end_my_card_share(%L,%L,%L)',
    'patient:e8a10000-0000-4000-8000-000000000001', 'e8f10000-0000-4000-8000-000000000002', first_id));
  if answer not like '42501%' then raise exception 'Another session ended a link: %', answer; end if;
  -- B cannot end A's link.
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000002', 'e8-other-patient');
  answer := pg_temp.sqlstate_of(format('select identity.end_my_card_share(%L,%L,%L)',
    'patient:e8a10000-0000-4000-8000-000000000002', 'e8f10000-0000-4000-8000-000000000002', first_id));
  if answer not like 'P0002 CARD_SHARE_NOT_FOUND%' then raise exception 'B ended A''s link: %', answer; end if;
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000002', 'e8-other-list');
  listed := identity.list_my_card_shares('patient:e8a10000-0000-4000-8000-000000000002',
    'e8f10000-0000-4000-8000-000000000002');
  if jsonb_array_length(listed->'items') <> 0 then raise exception 'B lists A''s links'; end if;
  insert into e8_ids values ('first', first_id);
end $$;

-- A view and a live code on the first link, then a second link to the same address replaces it.
do $$
declare answer text;
begin
  answer := pg_temp.ask('t1', 'e8610000-0000-4000-8000-000000000001', '111111', 'browser-1');
  if answer <> 'issued|' then raise exception 'First code: %', answer; end if;
  answer := pg_temp.open('t1', '111111', 'browser-1', 'e8710000-0000-4000-8000-000000000001', 's1');
  if answer <> 'opened|||e8710000-0000-4000-8000-000000000001' then raise exception 'First open: %', answer; end if;
end $$;
reset role;
-- A code asked 2 minutes ago, still live, so the replacement must end it.
set local session_replication_role = replica;
update identity.card_share_codes set created_at = created_at - interval '2 minutes', expires_at = expires_at - interval '2 minutes'
 where share_id = 'e8510000-0000-4000-8000-000000000001';
set local session_replication_role = origin;
set local role hid_identity_api_runtime;
do $$
declare answer text;
begin
  answer := pg_temp.ask('t1', 'e8610000-0000-4000-8000-000000000002', '222222', 'browser-1');
  if answer <> 'issued|' then raise exception 'Second code: %', answer; end if;
  answer := pg_temp.send(1, 'e8510000-0000-4000-8000-000000000002', 'kemi.doctor@example.com', 't2', 'card_and_records',
    'e8-idem-0000000002', 'body-2');
  if answer is distinct from 'created|e8510000-0000-4000-8000-000000000002|e8510000-0000-4000-8000-000000000001|true|false' then
    raise exception 'Replace: %', answer;
  end if;
  -- 2 a day to one address: the third is refused.
  answer := pg_temp.send(1, 'e8510000-0000-4000-8000-000000000003', 'kemi.doctor@example.com', 't3', 'card',
    'e8-idem-0000000003', 'body-3');
  if answer not like 'P0001 CARD_SHARE_ADDRESS_LIMITED%' then raise exception 'Third to one address: %', answer; end if;
  -- The old link reads as ended and replaced, and old token answers ended.
  if pg_temp.ask('t1', 'e8610000-0000-4000-8000-000000000003', '333333', 'browser-1') <> 'ended|' then
    raise exception 'A replaced link still issues codes';
  end if;
end $$;
reset role;
do $$
begin
  if (select (ended_reason, recipient_ciphertext is null, recipient_key_version is null, replaced_by)
        from identity.card_shares where id = 'e8510000-0000-4000-8000-000000000001')
     is distinct from ('replaced'::text, true, true, 'e8510000-0000-4000-8000-000000000002'::uuid)
     or exists (select 1 from identity.card_share_views where share_id = 'e8510000-0000-4000-8000-000000000001'
                 and ended_at is null)
     or exists (select 1 from identity.card_share_codes where share_id = 'e8510000-0000-4000-8000-000000000001'
                 and consumed_at is null and invalidated_at is null)
     or (select invalidated_reason from identity.card_share_codes where id = 'e8610000-0000-4000-8000-000000000002')
        is distinct from 'share_ended' then
    raise exception 'The replaced link was not ended, erased and closed';
  end if;
  if (select count(*) from audit.events where action = 'identity.card-share.replace'
        and resource_id = 'e8510000-0000-4000-8000-000000000001') <> 1
     or (select count(*) from audit.events where action = 'identity.card-share.create' and actor_type = 'patient'
           and patient_id = 'e8b10000-0000-4000-8000-000000000001') <> 2
     or (select count(*) from identity.card_share_patient_emails where patient_id = 'e8b10000-0000-4000-8000-000000000001'
           and kind = 'created') <> 2 then
    raise exception 'Create and replace were not audited, or the patient was not emailed';
  end if;
end $$;

-- 5 a day; 20 live (aged rows); blocked and capped addresses.
do $$
declare n integer;
begin
  -- B: four links today to four addresses, then the 5th and 6th.
  set local role hid_identity_api_runtime;
  for n in 1..5 loop
    if pg_temp.send(2, ('e8520000-0000-4000-8000-00000000000' || n)::uuid, 'b' || n || '@example.com', 'b' || n, 'card',
         'e8-idem-b00000000' || n, 'b' || n) not like 'created|%' then
      raise exception 'B''s link % refused', n;
    end if;
  end loop;
  if pg_temp.send(2, 'e8520000-0000-4000-8000-000000000006', 'b6@example.com', 'b6', 'card', 'e8-idem-b000000006', 'b6')
     not like 'P0001 CARD_SHARE_CREATE_LIMITED%' then
    raise exception 'A 6th link in a day was not refused';
  end if;
  reset role;
end $$;
set local session_replication_role = replica;
-- C already has 20 live links, sent two days ago.
insert into identity.card_shares (id, patient_id, reference, scope, duration_preset, consent_version, recipient_ciphertext,
  recipient_key_version, recipient_hmac, recipient_hint, token_hmac, created_at, expires_at, delivery_outcome,
  idempotency_key, request_hmac)
select ('e8530000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'e8b10000-0000-4000-8000-000000000003',
  'CCCC-' || substr('ABCDEFGHJKLMNPQRSTUVWXYZ', n, 1) || 'AAA', 'card', '7d', 'card-share-v1', decode(repeat('ab', 40), 'hex'),
  'test-v1', pg_temp.h('address:c' || n || '@example.com'), 'c•••@example.com', pg_temp.h('token:c' || n),
  now() - interval '2 days', now() - interval '2 days' + interval '7 days', 'sent',
  'e8-idem-c0000000' || lpad(n::text, 2, '0'), pg_temp.h('c' || n)
  from generate_series(1, 20) n;
-- 50 emails to clinic@example.com today from patient B (ended links).
insert into identity.card_shares (id, patient_id, reference, scope, duration_preset, consent_version, recipient_hmac,
  recipient_hint, token_hmac, created_at, expires_at, ended_at, ended_reason, delivery_outcome, idempotency_key,
  request_hmac)
select gen_random_uuid(), 'e8b10000-0000-4000-8000-000000000002',
  'DDDD-' || substr('ABCDEFGH', 1 + n / 8, 1) || substr('ABCDEFGH', 1 + n % 8, 1) || 'ZZ', 'card', '24h',
  'card-share-v1', pg_temp.h('address:clinic@example.com'), 'c•••@example.com', pg_temp.h('token:d' || n),
  now() - interval '2 hours', now() - interval '2 hours' + interval '24 hours',
  clock_timestamp() - interval '1 hour', 'patient_ended', 'sent', 'e8-idem-d000000' || lpad(n::text, 3, '0'),
  pg_temp.h('d' || n)
  from generate_series(1, 50) n;
-- 50 emails to c3@example.com today from patient B (ended links), while C's link to it is live (F6).
insert into identity.card_shares (id, patient_id, reference, scope, duration_preset, consent_version, recipient_hmac,
  recipient_hint, token_hmac, created_at, expires_at, ended_at, ended_reason, delivery_outcome, idempotency_key,
  request_hmac)
select gen_random_uuid(), 'e8b10000-0000-4000-8000-000000000002',
  'EEEE-' || substr('ABCDEFGH', 1 + n / 8, 1) || substr('ABCDEFGH', 1 + n % 8, 1) || 'ZZ', 'card', '24h',
  'card-share-v1', pg_temp.h('address:c3@example.com'), 'c•••@example.com', pg_temp.h('token:e' || n),
  now() - interval '2 hours', now() - interval '2 hours' + interval '24 hours',
  clock_timestamp() - interval '1 hour', 'patient_ended', 'sent', 'e8-idem-e000000' || lpad(n::text, 3, '0'),
  pg_temp.h('e' || n)
  from generate_series(1, 50) n;
insert into identity.card_share_address_blocks (id, mailbox_hmac, source)
values (gen_random_uuid(), pg_temp.mailbox('blocked@example.com'), 'recipient');
set local session_replication_role = origin;
set local role hid_identity_api_runtime;
do $$
declare
  answer text;
  listed jsonb;
begin
  answer := pg_temp.send(3, 'e8530000-0000-4000-8000-000000000021', 'c21@example.com', 'c21', 'card',
    'e8-idem-c000000021', 'c21');
  if answer not like '55000 CARD_SHARE_LIVE_LIMIT%' then raise exception 'A 21st live link: %', answer; end if;
  -- Sending again to a live address still replaces (it is not a 21st).
  answer := pg_temp.send(3, 'e8530000-0000-4000-8000-000000000022', 'c1@example.com', 'c1-again', 'card',
    'e8-idem-c000000022', 'c22');
  if answer not like 'created|%|e8530000-0000-4000-8000-000000000001|true|false' then
    raise exception 'Replacing at 20 live: %', answer;
  end if;
  answer := pg_temp.send(1, 'e8510000-0000-4000-8000-000000000004', 'blocked@example.com', 'blocked', 'card',
    'e8-idem-0000000004', 'body-4');
  if answer <> 'created|e8510000-0000-4000-8000-000000000004||false|false' then raise exception 'Blocked: %', answer; end if;
  answer := pg_temp.send(1, 'e8510000-0000-4000-8000-000000000005', 'clinic@example.com', 'clinic', 'card',
    'e8-idem-0000000005', 'body-5');
  if answer <> 'created|e8510000-0000-4000-8000-000000000005||false|true' then raise exception 'Capped: %', answer; end if;
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000001', 'e8-list-0001');
  listed := identity.list_my_card_shares('patient:e8a10000-0000-4000-8000-000000000001',
    'e8f10000-0000-4000-8000-000000000001');
  if (select string_agg(item->>'delivery', ',' order by item->>'id') from jsonb_array_elements(listed->'items') item
       where item->>'id' in ('e8510000-0000-4000-8000-000000000004', 'e8510000-0000-4000-8000-000000000005'))
     is distinct from 'not_sent,not_sent'
     or (select item->>'status' from jsonb_array_elements(listed->'items') item
          where item->>'id' = 'e8510000-0000-4000-8000-000000000001') is distinct from 'ended'
     or (select item->>'recipientCiphertext' from jsonb_array_elements(listed->'items') item
          where item->>'id' = 'e8510000-0000-4000-8000-000000000001') is not null
     or (select item->>'recipientHint' from jsonb_array_elements(listed->'items') item
          where item->>'id' = 'e8510000-0000-4000-8000-000000000002') is distinct from 'k•••@example.com'
     or (listed->>'createdToday')::integer <> 4 or (listed->>'liveCount')::integer <> 1 then
    raise exception 'The patient''s list: %', listed;
  end if;
  -- A link that is not emailed (blocked or capped) is recorded ended at once, as not_sent: nobody holds its
  -- token, and it replaces nothing (F6).
  if (select string_agg(format('%s/%s', item->>'status', item->>'endedReason'), ',' order by item->>'id')
        from jsonb_array_elements(listed->'items') item
       where item->>'id' in ('e8510000-0000-4000-8000-000000000004', 'e8510000-0000-4000-8000-000000000005'))
     is distinct from 'ended/not_sent,ended/not_sent' then
    raise exception 'A link not emailed is not ended as not_sent: %', listed;
  end if;
  -- C's live link to c3@example.com (an address past its daily emails): sending again is not emailed, so the
  -- live link is kept, not replaced.
  answer := pg_temp.send(3, 'e8530000-0000-4000-8000-000000000023', 'c3@example.com', 'c3-again', 'card',
    'e8-idem-c000000023', 'c23');
  if answer <> 'created|e8530000-0000-4000-8000-000000000023||false|true' then
    raise exception 'A capped resend: %', answer;
  end if;
end $$;
reset role;
do $$
begin
  if (select ended_at is null from identity.card_shares where id = 'e8530000-0000-4000-8000-000000000003')
     is distinct from true
     or (select (ended_reason, recipient_ciphertext is null, replaced_by) from identity.card_shares
          where id = 'e8530000-0000-4000-8000-000000000023') is distinct from ('not_sent'::text, true, null::uuid)
     or exists (select 1 from audit.events where action = 'identity.card-share.replace'
                 and resource_id = 'e8530000-0000-4000-8000-000000000003') then
    raise exception 'A link that was not emailed replaced a live one';
  end if;
end $$;
do $$
begin
  if (select details->>'notSentReason' from audit.events where action = 'identity.card-share.create'
        and resource_id = 'e8510000-0000-4000-8000-000000000004') is distinct from 'address_blocked'
     or (select details->>'notSentReason' from audit.events where action = 'identity.card-share.create'
           and resource_id = 'e8510000-0000-4000-8000-000000000005') is distinct from 'address_cap' then
    raise exception 'The not-sent reason is not in the audit';
  end if;
end $$;

-- Sealed tenants (0098, 0123): patient A as the demo's, patient B as QA's, undone after. Another address is refused
-- without a trace, also with the HMAC of an allowed one recorded, or recorded for the other tenant.
savepoint e8_sealed;
insert into identity.sealed_demo_members (member_kind, member_id) values ('patient', 'e8b10000-0000-4000-8000-000000000001');
insert into identity.sealed_qa_members (member_kind, member_id) values ('patient', 'e8b10000-0000-4000-8000-000000000002');
create temporary table e8_sealed_counts as
  select (select count(*) from identity.card_shares) as shares, (select count(*) from audit.events) as audited,
         (select count(*) from identity.card_share_patient_emails) as emails;
grant select on e8_sealed_counts to public;
create function pg_temp.sealed_check(n integer, address text) returns boolean language plpgsql as $$
begin
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-00000000000' || n, 'e8-sealed-000' || n);
  return identity.sealed_demo_contact_allowed('patient:e8a10000-0000-4000-8000-00000000000' || n,
    ('e8f10000-0000-4000-8000-00000000000' || n)::uuid, 'email', address, pg_temp.h('address:' || address));
end $$;
grant execute on function pg_temp.sealed_check(integer, text) to public;
set local role hid_identity_api_runtime;
do $$
declare
  answer text;
  n integer;
  allowed text;
  wrong text;
begin
  foreach n in array array[1, 2] loop
    allowed := case n when 1 then 'patientdemo2@healthidentitydirectory.com' else 'qa.friend@healthidentitydirectory.com' end;
    wrong := 'someone@example.com';
    perform set_config('hid.sealed_demo_contact_hmac', '', true), set_config('hid.sealed_qa_contact_hmac', '', true);
    answer := pg_temp.send(n, gen_random_uuid(), allowed, 'sealed-a' || n, 'card', 'e8-idem-sealed-00a' || n, 'sealed');
    if answer not like '42501 CARD_SHARE_DESTINATION_NOT_ALLOWED%' then
      raise exception 'Sealed patient % sent without the check: %', n, answer;
    end if;
    if pg_temp.sealed_check(n, wrong) then raise exception 'Sealed patient % may mail anyone', n; end if;
    answer := pg_temp.send(n, gen_random_uuid(), wrong, 'sealed-b' || n, 'card', 'e8-idem-sealed-00b' || n, 'sealed');
    if answer not like '42501 CARD_SHARE_DESTINATION_NOT_ALLOWED%' then
      raise exception 'Sealed patient % mailed another address: %', n, answer;
    end if;
    -- The other tenant's record does not open this one's.
    perform set_config(case n when 1 then 'hid.sealed_qa_contact_hmac' else 'hid.sealed_demo_contact_hmac' end,
      pg_temp.h('address:' || wrong), true);
    answer := pg_temp.send(n, gen_random_uuid(), wrong, 'sealed-c' || n, 'card', 'e8-idem-sealed-00c' || n, 'sealed');
    if answer not like '42501 CARD_SHARE_DESTINATION_NOT_ALLOWED%' then
      raise exception 'Sealed patient % used the other tenant''s check: %', n, answer;
    end if;
    if not pg_temp.sealed_check(n, allowed) then raise exception 'Sealed patient %: % refused', n, allowed; end if;
    answer := pg_temp.send(n, gen_random_uuid(), wrong, 'sealed-d' || n, 'card', 'e8-idem-sealed-00d' || n, 'sealed');
    if answer not like '42501 CARD_SHARE_DESTINATION_NOT_ALLOWED%' then
      raise exception 'Sealed patient % mailed another address after an allowed check: %', n, answer;
    end if;
  end loop;
end $$;
reset role;
do $$
begin
  if (select (shares, audited, emails) from e8_sealed_counts) is distinct from
     ((select count(*) from identity.card_shares), (select count(*) from audit.events),
      (select count(*) from identity.card_share_patient_emails)) then
    raise exception 'A refused sealed send wrote something';
  end if;
end $$;
-- B's links of today were sent two days ago, so a new one is under the daily limits.
set local session_replication_role = replica;
update identity.card_shares set created_at = created_at - interval '2 days', expires_at = expires_at - interval '2 days'
 where patient_id = 'e8b10000-0000-4000-8000-000000000002';
set local session_replication_role = origin;
set local role hid_identity_api_runtime;
do $$
declare answer text;
begin
  if not pg_temp.sealed_check(2, 'qa.friend@healthidentitydirectory.com') then raise exception 'QA check'; end if;
  answer := pg_temp.send(2, 'e8510000-0000-4000-8000-0000000000a2', 'qa.friend@healthidentitydirectory.com', 'sealed-e2',
    'card', 'e8-idem-sealed-00e2', 'sealed');
  if answer not like 'created|e8510000-0000-4000-8000-0000000000a2|%' then
    raise exception 'A QA patient''s link to the tenant''s own address: %', answer;
  end if;
end $$;
reset role;
rollback to savepoint e8_sealed;

-- A link takes its place only once its email is accepted, or once its receiver uses it: until then the earlier link
-- to the address stays, and a link whose email is refused ends as not_sent and counts for nothing. The new-link email
-- is a security notice, so it goes to the patient's verified address also with notifications off. Undone after.
savepoint e8_waiting;
set local session_replication_role = replica;
update identity.card_shares set created_at = created_at - interval '3 days', expires_at = expires_at - interval '3 days'
 where patient_id in ('e8b10000-0000-4000-8000-000000000001', 'e8b10000-0000-4000-8000-000000000002');
set local session_replication_role = origin;
set local role hid_identity_api_runtime;
do $$
declare
  answer text;
  listed jsonb;
begin
  -- Link 1 is live and open; link 2's email is refused for good; link 3's outcome is not known.
  if pg_temp.send(2, 'e8540000-0000-4000-8000-000000000001', 'wait@example.com', 'w1', 'card', 'e8-idem-wait000001', 'w1')
       <> 'created|e8540000-0000-4000-8000-000000000001||true|false'
     or pg_temp.ask('w1', 'e8640000-0000-4000-8000-0000000000a1', '101010', 'browser-w1') <> 'issued|'
     or pg_temp.open('w1', '101010', 'browser-w1', 'e8740000-0000-4000-8000-0000000000a1', 'sw1')
          <> 'opened|||e8740000-0000-4000-8000-0000000000a1' then
    raise exception 'The first link to wait@example.com';
  end if;
  answer := pg_temp.send(2, 'e8540000-0000-4000-8000-000000000002', 'wait@example.com', 'w2', 'card',
    'e8-idem-wait000002', 'w2', 'definitive_failure');
  if answer <> 'created|e8540000-0000-4000-8000-000000000002||true|false' then
    raise exception 'A link whose email was refused: %', answer;
  end if;
  if pg_temp.checked('e8740000-0000-4000-8000-0000000000a1', 'sw1') <> 'live' then
    raise exception 'A refused email ended the link that worked';
  end if;
  if pg_temp.ask('w2', 'e8640000-0000-4000-8000-0000000000a2', '202020', 'browser-w2') <> 'ended|' then
    raise exception 'A link whose email was refused still issues codes';
  end if;
  answer := pg_temp.send(2, 'e8540000-0000-4000-8000-000000000003', 'wait@example.com', 'w3', 'card',
    'e8-idem-wait000003', 'w3', 'unknown');
  if answer <> 'created|e8540000-0000-4000-8000-000000000003||true|false' then
    raise exception 'A refused email used up the 2 a day, or an unknown outcome: %', answer;
  end if;
  if pg_temp.checked('e8740000-0000-4000-8000-0000000000a1', 'sw1') <> 'live' then
    raise exception 'An unknown outcome ended the link that worked';
  end if;
  answer := pg_temp.send(2, 'e8540000-0000-4000-8000-000000000004', 'wait@example.com', 'w4', 'card',
    'e8-idem-wait000004', 'w4');
  if answer not like 'P0001 CARD_SHARE_ADDRESS_LIMITED%' then
    raise exception 'An emailed and an unknown link are not 2 a day: %', answer;
  end if;
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000002', 'e8-wait-list-01');
  listed := identity.list_my_card_shares('patient:e8a10000-0000-4000-8000-000000000002',
    'e8f10000-0000-4000-8000-000000000002');
  if (select string_agg(format('%s/%s/%s', item->>'status', coalesce(item->>'endedReason', ''), item->>'delivery'), ','
            order by item->>'id') from jsonb_array_elements(listed->'items') item
       where item->>'id' like 'e8540000-%') is distinct from 'active//sent,ended/not_sent/not_sent,active//pending' then
    raise exception 'The list while an email waits: %', listed;
  end if;
  -- Whoever asks for a code with link 3 got its email: it takes its place now, and a late refusal changes nothing.
  answer := pg_temp.ask('w3', 'e8640000-0000-4000-8000-0000000000a3', '303030', 'browser-w3');
  if answer <> 'issued|' then raise exception 'The first use of a waiting link: %', answer; end if;
  if pg_temp.checked('e8740000-0000-4000-8000-0000000000a1', 'sw1') <> 'ended' then
    raise exception 'The first use of a link did not end the earlier one';
  end if;
  if pg_temp.delivered(2, 'e8540000-0000-4000-8000-000000000003', 'definitive_failure') is not null
     or pg_temp.ask('w3', 'e8640000-0000-4000-8000-0000000000a4', '313131', 'browser-w3') not like 'limited|%' then
    raise exception 'A late refusal ended a link in use';
  end if;
  -- Two links waiting: the later one accepted first ends the earlier, whose own late acceptance changes nothing ...
  if pg_temp.send(2, 'e8540000-0000-4000-8000-000000000005', 'order@example.com', 'w5', 'card', 'e8-idem-wait000005',
         'w5', null) not like 'created|%||true|false'
     or pg_temp.send(2, 'e8540000-0000-4000-8000-000000000006', 'order@example.com', 'w6', 'card', 'e8-idem-wait000006',
         'w6', null) not like 'created|%||true|false'
     or pg_temp.delivered(2, 'e8540000-0000-4000-8000-000000000006', 'accepted')
          is distinct from 'e8540000-0000-4000-8000-000000000005'
     or pg_temp.delivered(2, 'e8540000-0000-4000-8000-000000000005', 'accepted') is not null
     or pg_temp.ask('w6', 'e8640000-0000-4000-8000-0000000000a6', '606060', 'browser-w6') <> 'issued|'
     or pg_temp.ask('w5', 'e8640000-0000-4000-8000-0000000000a5', '505050', 'browser-w5') <> 'ended|' then
    raise exception 'The later of two waiting links, accepted first';
  end if;
end $$;
reset role;
do $$
declare
  logged jsonb;
  answer text;
begin
  if (select string_agg(format('%s/%s/%s/%s/%s', share.ended_reason, share.delivery_outcome,
            share.recipient_ciphertext is null, right(share.replaced_by::text, 1), share.ended_at is null), ','
            order by share.id)
        from identity.card_shares share where share.id::text like 'e8540000-%')
     is distinct from 'replaced/sent/t/3/f,not_sent/failed/t//f,/sent/f//t,replaced/sent/t/6/f,/sent/f//t' then
    raise exception 'The links after their emails: %', (select string_agg(format('%s/%s/%s/%s/%s', share.ended_reason,
      share.delivery_outcome, share.recipient_ciphertext is null, right(share.replaced_by::text, 1),
      share.ended_at is null), ',' order by share.id) from identity.card_shares share
      where share.id::text like 'e8540000-%');
  end if;
  -- Audited: every known outcome once, and each replacement by who caused it.
  if (select string_agg(format('%s/%s/%s/%s', right(event.resource_id, 1), event.actor_type, event.outcome,
            event.details->>'outcome'), ',' order by event.resource_id)
        from audit.events event where event.action = 'identity.card-share.delivery'
         and event.resource_id like 'e8540000-%')
     is distinct from '1/patient/success/accepted,2/patient/failure/definitive_failure,3/system/success/used,'
       || '5/patient/success/accepted,6/patient/success/accepted'
     or (select string_agg(format('%s/%s/%s', right(event.resource_id, 1), event.actor_type,
               right(event.details->>'replacedBy', 1)), ',' order by event.resource_id)
           from audit.events event where event.action = 'identity.card-share.replace'
            and event.resource_id like 'e8540000-%') is distinct from '1/system/3,5/patient/6' then
    raise exception 'The outcomes or the replacements are not audited as they happened';
  end if;
  -- Activity: the refused one reads not_sent, and only that one.
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000002', 'e8-wait-log-01');
  logged := identity.patient_self_access_log('patient:e8a10000-0000-4000-8000-000000000002',
    'e8f10000-0000-4000-8000-000000000002', 100, null, null);
  if (select string_agg(coalesce(entry->>'reason', 'sent'), ',' order by entry->>'at')
        from jsonb_array_elements(logged->'events') entry
       where entry->>'action' = 'card_shared' and entry->>'actorName' in ('w•••@example.com', 'o•••@example.com'))
     is distinct from 'sent,not_sent,sent,sent,sent'
     or not exists (select 1 from jsonb_array_elements(logged->'events') entry
                     where entry->>'action' = 'card_ended' and entry->>'reason' = 'replaced'
                       and entry->>'actorKind' = 'system') then
    raise exception 'Activity of a refused email: %', logged;
  end if;
  -- The new-link email says whether each link went out, 30 seconds after the link was made.
  update identity.patients set notifications_enabled = false where id = 'e8b10000-0000-4000-8000-000000000002';
  update identity.card_share_patient_emails set next_attempt_at = next_attempt_at - interval '30 seconds'
   where kind = 'created' and email_status = 'pending';
  set local role hid_identity_api_runtime;
  perform pg_temp.as_system('e8-wait-claim-1');
  select string_agg(format('%s:%s:%s', claim.recipient_hint, claim.link_emailed, claim.recipient), ','
           order by claim.occurred_at) into answer
    from identity.claim_card_share_emails('e8-worker-w', 50, 60) claim
   where claim.kind = 'created' and claim.recipient_hint in ('w•••@example.com', 'o•••@example.com');
  reset role;
  if answer is distinct from 'w•••@example.com:t:e8.bola@example.invalid,w•••@example.com:f:e8.bola@example.invalid,'
       || 'w•••@example.com:t:e8.bola@example.invalid,o•••@example.com:t:e8.bola@example.invalid,'
       || 'o•••@example.com:t:e8.bola@example.invalid' then
    raise exception 'The new-link emails with notifications off: %', answer;
  end if;
  if (select email_status || '/' || safe_code from identity.card_share_patient_emails
       where kind = 'opened' and share_id = 'e8540000-0000-4000-8000-000000000001') is distinct from 'not_sent/no_recipient' then
    raise exception 'An open was emailed with notifications off';
  end if;
end $$;
-- Another patient's session cannot record the outcome of a link whose email is still on its way: neither a refusal, which
-- would end it, nor an acceptance. Its own patient's can.
do $$
declare
  outcome text;
  pending uuid := 'e8550000-0000-4000-8000-000000000009';
begin
  set local role hid_identity_api_runtime;
  if pg_temp.send(1, pending, 'cross@example.com', 'x9', 'card', 'e8-idem-cross00009', 'x9', null)
       <> 'created|e8550000-0000-4000-8000-000000000009||true|false' then
    raise exception 'A link whose email is on its way';
  end if;
  foreach outcome in array array['definitive_failure', 'accepted', 'unknown'] loop
    if pg_temp.delivered(2, pending, outcome) is not null then
      raise exception 'Another patient''s % was answered', outcome;
    end if;
    reset role;
    if (select (delivery_outcome, ended_at is null, ended_reason, recipient_ciphertext is null, row_version)
          from identity.card_shares where id = pending) is distinct from ('pending'::text, true, null::text, false, 1::bigint)
       or exists (select 1 from audit.events where action = 'identity.card-share.delivery' and resource_id = pending::text) then
      raise exception 'Another patient''s % changed the link', outcome;
    end if;
    set local role hid_identity_api_runtime;
  end loop;
  perform pg_temp.delivered(1, pending, 'definitive_failure');
  reset role;
  if (select (delivery_outcome, ended_reason) from identity.card_shares where id = pending)
     is distinct from ('failed'::text, 'not_sent'::text) then
    raise exception 'The patient''s own outcome was not recorded';
  end if;
end $$;
-- With notifications off: the new link is emailed to its patient, the open is not; without a verified address, neither.
update identity.patients set notifications_enabled = false where id = 'e8b10000-0000-4000-8000-000000000001';
set local role hid_identity_api_runtime;
do $$
begin
  if pg_temp.send(1, 'e8550000-0000-4000-8000-000000000001', 'off@example.com', 'o1', 'card', 'e8-idem-off0000001', 'o1')
       not like 'created|%||true|false'
     or pg_temp.ask('o1', 'e8640000-0000-4000-8000-0000000000b1', '101010', 'browser-o1') <> 'issued|'
     or pg_temp.open('o1', '101010', 'browser-o1', 'e8740000-0000-4000-8000-0000000000b1', 'so1') not like 'opened|%'
  then
    raise exception 'A link with notifications off';
  end if;
end $$;
reset role;
update auth.accounts set email_verified_at = null where id = 'e8a10000-0000-4000-8000-000000000001';
set local role hid_identity_api_runtime;
do $$
begin
  if pg_temp.send(1, 'e8550000-0000-4000-8000-000000000002', 'off2@example.com', 'o2', 'card', 'e8-idem-off0000002', 'o2')
       not like 'created|%||true|false' then
    raise exception 'A link without a verified address';
  end if;
end $$;
reset role;
do $$
begin
  if (select string_agg(format('%s/%s', right(share_id::text, 1), kind), ',' order by share_id, kind)
        from identity.card_share_patient_emails where share_id::text like 'e8550000-%'
         and share_id <> 'e8550000-0000-4000-8000-000000000009') is distinct from '1/created' then
    raise exception 'The patient''s emails with notifications off, or without a verified address';
  end if;
end $$;
rollback to savepoint e8_waiting;

-- The notice of a new link waits 30 seconds, that of an open doesn't. Three links whose own email is on its way: until
-- then no notice of them is claimed; meanwhile one email is accepted, one refused for good and one still unknown, and
-- the notices, due now, say so: the refused one that its link was not emailed. Undone after.
savepoint e8_notice;
set local session_replication_role = replica;
update identity.card_shares set created_at = created_at - interval '3 days', expires_at = expires_at - interval '3 days'
 where patient_id = 'e8b10000-0000-4000-8000-000000000002';
update identity.card_share_patient_emails set email_status = 'delivered' where email_status = 'pending';
set local session_replication_role = origin;
-- The notices a worker claims, as 'the link's last digit/kind/link emailed'.
create function pg_temp.notices(worker text) returns text language plpgsql as $$
declare answer text;
begin
  set local role hid_identity_api_runtime;
  perform pg_temp.as_system('e8-notice-0001');
  select string_agg(format('%s/%s/%s', claim.reference, claim.kind, claim.link_emailed), ',') into answer
    from identity.claim_card_share_emails(worker, 50, 60) claim;
  reset role;
  return (select string_agg(right(share.id::text, 1) || '/' || split_part(item, '/', 2) || '/' || split_part(item, '/', 3), ','
              order by share.id, item)
            from regexp_split_to_table(answer, ',') item
            join identity.card_shares share on share.reference = split_part(item, '/', 1));
end $$;
do $$
declare
  answer text;
  n integer;
begin
  set local role hid_identity_api_runtime;
  for n in 1..3 loop
    answer := pg_temp.send(2, ('e8590000-0000-4000-8000-00000000000' || n)::uuid, 'notice' || n || '@example.com', 'no' || n,
      'card', 'e8-idem-notice0000' || n, 'no' || n, null);
    if answer not like 'created|%||true|false' then raise exception 'Link % whose email is on its way: %', n, answer; end if;
  end loop;
  -- The receiver of the first opens it at once.
  if pg_temp.ask('no1', 'e8690000-0000-4000-8000-000000000001', '121212', 'browser-no') <> 'issued|'
     or pg_temp.open('no1', '121212', 'browser-no', 'e8790000-0000-4000-8000-000000000001', 'no1') not like 'opened|%' then
    raise exception 'The first link is opened at once';
  end if;
  reset role;
  if exists (select 1 from identity.card_share_patient_emails email where email.share_id::text like 'e8590000-%'
              and (email.next_attempt_at - email.occurred_at < case email.kind when 'created' then interval '30 seconds'
                     else interval '0' end
                or email.next_attempt_at - email.occurred_at > case email.kind when 'created' then interval '31 seconds'
                     else interval '1 second' end))
     or (select count(*) from identity.card_share_patient_emails where share_id::text like 'e8590000-%') <> 4 then
    raise exception 'When the notices are due';
  end if;
  answer := pg_temp.notices('e8-worker-n1');
  if answer is distinct from '1/opened/t' then raise exception 'Claimed at once: %', answer; end if;
  set local role hid_identity_api_runtime;
  perform pg_temp.delivered(2, 'e8590000-0000-4000-8000-000000000001', 'accepted'),
    pg_temp.delivered(2, 'e8590000-0000-4000-8000-000000000002', 'definitive_failure'),
    pg_temp.delivered(2, 'e8590000-0000-4000-8000-000000000003', 'unknown');
  reset role;
  update identity.card_share_patient_emails set next_attempt_at = next_attempt_at - interval '25 seconds'
   where kind = 'created' and share_id::text like 'e8590000-%';
  if pg_temp.notices('e8-worker-n2') is not null then raise exception 'Claimed after 25 seconds'; end if;
  update identity.card_share_patient_emails set next_attempt_at = next_attempt_at - interval '5 seconds'
   where kind = 'created' and share_id::text like 'e8590000-%';
  answer := pg_temp.notices('e8-worker-n3');
  if answer is distinct from '1/created/t,2/created/f,3/created/t' then
    raise exception 'The notices after 30 seconds: %', answer;
  end if;
end $$;
rollback to savepoint e8_notice;

-- 3 and 4. Codes and verify on link 2 (t2).
set local role hid_identity_api_runtime;
do $$
declare answer text;
begin
  -- Unknown, ended and expired answer the same.
  if pg_temp.ask('no-such-token', 'e8620000-0000-4000-8000-000000000001', '000000', 'b') <> 'ended|'
     or pg_temp.open('no-such-token', '000000', 'b', 'e8720000-0000-4000-8000-000000000001', 'x') <> 'ended|||' then
    raise exception 'An unknown token answered differently';
  end if;
  if pg_temp.open('t2', '444444', 'browser-2', 'e8720000-0000-4000-8000-000000000002', 'x') <> 'code_expired|||' then
    raise exception 'Verify without a code';
  end if;
  answer := pg_temp.ask('t2', 'e8620000-0000-4000-8000-000000000002', '444444', 'browser-2');
  if answer <> 'issued|' then raise exception 'Code on link 2: %', answer; end if;
  answer := pg_temp.ask('t2', 'e8620000-0000-4000-8000-000000000003', '555555', 'browser-2');
  if answer not like 'limited|%' or split_part(answer, '|', 2)::integer not between 1 and 60 then
    raise exception 'A second code within a minute: %', answer;
  end if;
  -- Wrong, then the right code from another browser (wrong), then 3 more wrong: the code dies.
  if pg_temp.open('t2', '000000', 'browser-2', 'e8720000-0000-4000-8000-000000000003', 'x') <> 'wrong|4||' then
    raise exception 'First wrong try';
  end if;
  if pg_temp.open('t2', '444444', 'another-browser', 'e8720000-0000-4000-8000-000000000003', 'x') <> 'wrong|3||' then
    raise exception 'The right code from another browser opened the card';
  end if;
  perform pg_temp.open('t2', '000000', 'browser-2', 'e8720000-0000-4000-8000-000000000003', 'x');
  perform pg_temp.open('t2', '000000', 'browser-2', 'e8720000-0000-4000-8000-000000000003', 'x');
  answer := pg_temp.open('t2', '000000', 'browser-2', 'e8720000-0000-4000-8000-000000000003', 'x');
  if answer <> 'code_expired|||' then raise exception 'The 5th wrong try: %', answer; end if;
  if pg_temp.open('t2', '444444', 'browser-2', 'e8720000-0000-4000-8000-000000000003', 'x') <> 'code_expired|||' then
    raise exception 'A dead code opened the card';
  end if;
end $$;
reset role;
do $$
begin
  if (select (invalidated_reason, failed_attempts) from identity.card_share_codes
       where id = 'e8620000-0000-4000-8000-000000000002') is distinct from ('attempts_exhausted'::text, 5)
     or (select wrong_tries from identity.card_shares where id = 'e8510000-0000-4000-8000-000000000002') <> 5
     or (select count(*) from audit.events where action = 'identity.card-share.open.refused'
           and resource_id = 'e8510000-0000-4000-8000-000000000002') <> 6 then
    raise exception 'Five wrong tries did not kill the code';
  end if;
end $$;

-- Ten more wrong tries, on two more codes, lock the link; the codes are aged past the minute and hour limits each time.
create function pg_temp.age_codes(share uuid) returns void language plpgsql as $$
begin
  set local session_replication_role = replica;
  update identity.card_share_codes set created_at = created_at - interval '2 hours', expires_at = expires_at - interval '2 hours'
   where share_id = share and consumed_at is null and invalidated_at is not null;
  update identity.card_share_codes set created_at = created_at - interval '61 seconds',
         expires_at = expires_at - interval '61 seconds'
   where share_id = share and consumed_at is null and invalidated_at is null;
  set local session_replication_role = origin;
end $$;
do $$
declare
  round integer;
  try integer;
  answer text;
begin
  for round in 2..3 loop
    perform pg_temp.age_codes('e8510000-0000-4000-8000-000000000002');
    set local role hid_identity_api_runtime;
    answer := pg_temp.ask('t2', ('e8620000-0000-4000-8000-00000000001' || round)::uuid, '444444', 'browser-2');
    if answer <> 'issued|' then raise exception 'Round % code: %', round, answer; end if;
    for try in 1..5 loop
      answer := pg_temp.open('t2', '999999', 'browser-2', 'e8720000-0000-4000-8000-000000000004', 'x');
    end loop;
    reset role;
  end loop;
  if answer <> 'locked||3600|' then raise exception 'The 15th wrong try did not lock: %', answer; end if;
  set local role hid_identity_api_runtime;
  if pg_temp.ask('t2', 'e8620000-0000-4000-8000-000000000020', '444444', 'browser-2') not like 'locked|%'
     or pg_temp.open('t2', '444444', 'browser-2', 'e8720000-0000-4000-8000-000000000004', 'x') not like 'locked||%' then
    raise exception 'A locked link issued or verified';
  end if;
  reset role;
  if (select (lock_count, wrong_tries, locked_until > clock_timestamp() + interval '59 minutes')
        from identity.card_shares where id = 'e8510000-0000-4000-8000-000000000002')
     is distinct from (1, 0, true)
     or (select count(*) from notification.inbox_items where notification_code = 'SHARED_CARD_LOCKED'
           and resource_id = 'e8510000-0000-4000-8000-000000000002') <> 1 then
    raise exception 'The first lock was not recorded or the patient not told';
  end if;
end $$;

-- The lock ends after an hour; a second lock ends the link and tells the patient once.
do $$
declare
  round integer;
  try integer;
  answer text;
begin
  set local session_replication_role = replica;
  update identity.card_shares set locked_until = clock_timestamp() - interval '1 second'
   where id = 'e8510000-0000-4000-8000-000000000002';
  set local session_replication_role = origin;
  for round in 4..6 loop
    perform pg_temp.age_codes('e8510000-0000-4000-8000-000000000002');
    set local session_replication_role = replica;
    update identity.card_share_codes set created_at = created_at - interval '1 day', expires_at = expires_at - interval '1 day'
     where share_id = 'e8510000-0000-4000-8000-000000000002';
    set local session_replication_role = origin;
    set local role hid_identity_api_runtime;
    answer := pg_temp.ask('t2', ('e8620000-0000-4000-8000-00000000001' || round)::uuid, '444444', 'browser-2');
    if answer <> 'issued|' then raise exception 'Round % code: %', round, answer; end if;
    for try in 1..5 loop
      answer := pg_temp.open('t2', '999999', 'browser-2', 'e8720000-0000-4000-8000-000000000004', 'x');
    end loop;
    reset role;
  end loop;
  if answer <> 'ended|||' then raise exception 'The second lock did not end the link: %', answer; end if;
  if (select ended_reason from identity.card_shares where id = 'e8510000-0000-4000-8000-000000000002')
       is distinct from 'too_many_wrong_codes'
     or (select count(*) from notification.inbox_items where notification_code = 'SHARED_CARD_ENDED'
           and resource_id = 'e8510000-0000-4000-8000-000000000002') <> 1
     or (select count(*) from notification.inbox_items where notification_code = 'SHARED_CARD_LOCKED'
           and resource_id = 'e8510000-0000-4000-8000-000000000002') <> 1 then
    raise exception 'The second lock was not one end and one notice';
  end if;
end $$;

-- Wrong tries count on the link, whatever becomes of the code they were on: four on each code, then a new code (the old
-- one replaced, or run out), still lock it at the 15th and end it at the 15th after that; a right code starts the count
-- again. The tries left are the fewer of the code's and the link's. Undone after.
savepoint e8_tries;
set local session_replication_role = replica;
update identity.card_shares set created_at = created_at - interval '3 days', expires_at = expires_at - interval '3 days'
 where patient_id = 'e8b10000-0000-4000-8000-000000000002';
set local session_replication_role = origin;
create function pg_temp.next_code(n integer) returns void language plpgsql as $$
declare
  link uuid := 'e8560000-0000-4000-8000-000000000001';
  answer text;
begin
  perform pg_temp.age_codes(link);
  -- Every second code has also run out, and no code is of today.
  set local session_replication_role = replica;
  update identity.card_share_codes set created_at = created_at - interval '1 day', expires_at = expires_at - interval '1 day'
   where share_id = link and (n % 2 = 0 or invalidated_at is not null or consumed_at is not null);
  set local session_replication_role = origin;
  set local role hid_identity_api_runtime;
  answer := pg_temp.ask('tr', ('e8660000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, '454545', 'browser-tr');
  reset role;
  if answer <> 'issued|' then raise exception 'Code %: %', n, answer; end if;
end $$;
create function pg_temp.wrong(times integer) returns text language plpgsql as $$
declare answers text[];
begin
  set local role hid_identity_api_runtime;
  for n in 1..times loop
    answers := answers || rtrim(pg_temp.open('tr', '999999', 'browser-tr', gen_random_uuid(), 'x'), '|');
  end loop;
  reset role;
  return array_to_string(answers, ' ');
end $$;
do $$
declare
  link uuid := 'e8560000-0000-4000-8000-000000000001';
  answer text;
begin
  set local role hid_identity_api_runtime;
  answer := pg_temp.send(2, link, 'tries@example.com', 'tr', 'card', 'e8-idem-tries00001', 'tr');
  reset role;
  if answer not like 'created|%||true|false' then raise exception 'The link of the wrong tries: %', answer; end if;
  for n in 1..3 loop
    perform pg_temp.next_code(n);
    answer := pg_temp.wrong(4);
    if answer <> 'wrong|4 wrong|3 wrong|2 wrong|1' then raise exception 'Four wrong tries on code %: %', n, answer; end if;
  end loop;
  if (select string_agg(invalidated_reason, ',' order by id) from identity.card_share_codes where share_id = link)
       is distinct from 'expired,resend'
     or (select (wrong_tries, lock_count) from identity.card_shares where id = link) is distinct from (12, 0) then
    raise exception 'The tries of codes that ended are not the link''s';
  end if;
  perform pg_temp.next_code(4);
  answer := pg_temp.wrong(3);
  if answer <> 'wrong|2 wrong|1 locked||3600' then raise exception 'The 13th to 15th wrong try: %', answer; end if;
  if (select (invalidated_reason, failed_attempts) from identity.card_share_codes
       where id = 'e8660000-0000-4000-8000-000000000004') is distinct from ('share_locked'::text, 3)
     or (select (wrong_tries, lock_count, locked_until > clock_timestamp() + interval '59 minutes')
           from identity.card_shares where id = link) is distinct from (0, 1, true)
     or (select count(*) from notification.inbox_items where notification_code = 'SHARED_CARD_LOCKED'
           and resource_id = link) <> 1
     or (select string_agg(details->>'wrongTries', ',' order by sequence_id) from audit.events
          where action = 'identity.card-share.open.refused' and resource_id = link::text)
        is distinct from '1,2,3,4,5,6,7,8,9,10,11,12,13,14,15' then
    raise exception 'The 15th wrong try did not lock the link and tell the patient';
  end if;
  -- The hour is over. Fourteen wrong tries and a right one: opened, and the count starts again.
  set local session_replication_role = replica;
  update identity.card_shares set locked_until = clock_timestamp() - interval '1 second' where id = link;
  set local session_replication_role = origin;
  for n in 5..7 loop
    perform pg_temp.next_code(n);
    perform pg_temp.wrong(4);
  end loop;
  perform pg_temp.next_code(8);
  answer := pg_temp.wrong(2);
  if answer <> 'wrong|2 wrong|1' then raise exception 'The last tries before the end: %', answer; end if;
  set local role hid_identity_api_runtime;
  answer := pg_temp.open('tr', '454545', 'browser-tr', 'e8760000-0000-4000-8000-000000000001', 'tr');
  reset role;
  if answer not like 'opened|%' or (select (wrong_tries, lock_count) from identity.card_shares where id = link)
       is distinct from (0, 1) then
    raise exception 'A right code after 14 wrong ones: %', answer;
  end if;
  for n in 9..11 loop
    perform pg_temp.next_code(n);
    perform pg_temp.wrong(4);
  end loop;
  perform pg_temp.next_code(12);
  answer := pg_temp.wrong(3);
  if answer <> 'wrong|2 wrong|1 ended'
     or (select (ended_reason, lock_count) from identity.card_shares where id = link)
          is distinct from ('too_many_wrong_codes'::text, 2)
     or (select count(*) from notification.inbox_items where notification_code = 'SHARED_CARD_ENDED'
           and resource_id = link) <> 1 then
    raise exception 'The second 15 wrong tries did not end the link: %', answer;
  end if;
end $$;
rollback to savepoint e8_tries;

-- Answers without a live code, on a link of B's: 3,000 of them, before a code was asked for, write one row; the next
-- one is written when an hour has passed since that row, whichever the reason (a code that ran out counts with one that
-- was never asked for), and another link has its own hour. They use no try: the wrong tries before and after them count
-- as if they were not there. Undone after.
savepoint e8_no_code;
set local session_replication_role = replica;
update identity.card_shares set created_at = created_at - interval '3 days', expires_at = expires_at - interval '3 days'
 where patient_id = 'e8b10000-0000-4000-8000-000000000002';
set local session_replication_role = origin;
create function pg_temp.no_code_rows(share uuid) returns text language sql as $$
  select coalesce(string_agg(details->>'reason', ',' order by sequence_id), 'none') from audit.events
   where action = 'identity.card-share.open.refused' and outcome = 'denied' and actor_type = 'system'
     and resource_id = share::text and details->>'reason' <> 'wrong_code';
$$;
-- The link's last such row was written so long ago.
create function pg_temp.logged_ago(share uuid, age interval) returns void language plpgsql as $$
begin
  set local session_replication_role = replica;
  update identity.card_shares set no_code_logged_at = clock_timestamp() - age where id = share;
  set local session_replication_role = origin;
end $$;
do $$
declare
  link constant uuid := 'e8560000-0000-4000-8000-000000000011';
  other constant uuid := 'e8560000-0000-4000-8000-000000000012';
  answers bigint;
  answer text;
begin
  set local role hid_identity_api_runtime;
  if pg_temp.send(2, link, 'nocode@example.com', 'nc', 'card', 'e8-idem-nocode0001', 'nc') not like 'created|%||true|false'
     or pg_temp.send(2, other, 'nocode2@example.com', 'nc2', 'card', 'e8-idem-nocode0002', 'nc2')
          not like 'created|%||true|false' then
    raise exception 'The links without a code';
  end if;
  select count(*) into answers from generate_series(1, 3000) n
   where pg_temp.open('nc', '000000', 'browser-n', 'e8760000-0000-4000-8000-000000000011', 'nc') = 'code_expired|||';
  reset role;
  if answers <> 3000 or pg_temp.no_code_rows(link) <> 'no_live_code'
     or not exists (select 1 from audit.events event join identity.card_shares share on share.id::text = event.resource_id
          where event.action = 'identity.card-share.open.refused' and share.id = link
            and share.no_code_logged_at >= event.occurred_at
            and share.no_code_logged_at < event.occurred_at + interval '10 seconds') then
    raise exception '% answers without a code, written: %', answers, pg_temp.no_code_rows(link);
  end if;
  -- Another link's own hour.
  set local role hid_identity_api_runtime;
  answer := pg_temp.open('nc2', '000000', 'browser-n', 'e8760000-0000-4000-8000-000000000011', 'nc');
  reset role;
  if answer <> 'code_expired|||' or pg_temp.no_code_rows(other) <> 'no_live_code' then
    raise exception 'Another link without a code: %', pg_temp.no_code_rows(other);
  end if;
  -- Two wrong tries, then the code runs out: within the hour of the last row, no row, and the code is still ended.
  set local role hid_identity_api_runtime;
  answer := pg_temp.ask('nc', 'e8660000-0000-4000-8000-000000000021', '464646', 'browser-n') || ' '
    || pg_temp.open('nc', '000000', 'browser-n', 'e8760000-0000-4000-8000-000000000011', 'nc') || ' '
    || pg_temp.open('nc', '000000', 'browser-n', 'e8760000-0000-4000-8000-000000000011', 'nc');
  reset role;
  if answer <> 'issued| wrong|4|| wrong|3||' then raise exception 'Two wrong tries: %', answer; end if;
  set local session_replication_role = replica;
  update identity.card_share_codes set created_at = created_at - interval '11 minutes',
         expires_at = expires_at - interval '11 minutes' where share_id = link;
  set local session_replication_role = origin;
  set local role hid_identity_api_runtime;
  answer := pg_temp.open('nc', '464646', 'browser-n', 'e8760000-0000-4000-8000-000000000011', 'nc') || ' '
    || pg_temp.open('nc', '464646', 'browser-n', 'e8760000-0000-4000-8000-000000000011', 'nc');
  reset role;
  if answer <> 'code_expired||| code_expired|||' or pg_temp.no_code_rows(link) <> 'no_live_code'
     or (select (invalidated_reason, failed_attempts) from identity.card_share_codes where share_id = link)
          is distinct from ('expired'::text, 2)
     or (select wrong_tries from identity.card_shares where id = link) <> 2 then
    raise exception 'A code that ran out within the hour: %, %', answer, pg_temp.no_code_rows(link);
  end if;
  -- 59 minutes after the last row, none; an hour after it, one, and the hour starts again.
  perform pg_temp.logged_ago(link, interval '59 minutes');
  set local role hid_identity_api_runtime;
  perform pg_temp.open('nc', '464646', 'browser-n', 'e8760000-0000-4000-8000-000000000011', 'nc');
  reset role;
  if pg_temp.no_code_rows(link) <> 'no_live_code' then raise exception 'A second row within the hour'; end if;
  perform pg_temp.logged_ago(link, interval '60 minutes');
  set local role hid_identity_api_runtime;
  perform pg_temp.open('nc', '464646', 'browser-n', 'e8760000-0000-4000-8000-000000000011', 'nc') from generate_series(1, 5);
  reset role;
  if pg_temp.no_code_rows(link) <> 'no_live_code,no_live_code' then
    raise exception 'After an hour: %', pg_temp.no_code_rows(link);
  end if;
  -- A code that runs out more than an hour after the last row is written as such.
  set local role hid_identity_api_runtime;
  answer := pg_temp.ask('nc', 'e8660000-0000-4000-8000-000000000022', '474747', 'browser-n');
  reset role;
  if answer <> 'issued|' then raise exception 'The second code: %', answer; end if;
  set local session_replication_role = replica;
  update identity.card_share_codes set created_at = created_at - interval '11 minutes',
         expires_at = expires_at - interval '11 minutes' where share_id = link and invalidated_at is null;
  set local session_replication_role = origin;
  perform pg_temp.logged_ago(link, interval '61 minutes');
  set local role hid_identity_api_runtime;
  perform pg_temp.open('nc', '474747', 'browser-n', 'e8760000-0000-4000-8000-000000000011', 'nc') from generate_series(1, 5);
  reset role;
  if pg_temp.no_code_rows(link) <> 'no_live_code,no_live_code,code_expired' then
    raise exception 'A code that ran out after the hour: %', pg_temp.no_code_rows(link);
  end if;
  -- The tries go on where they were (2): the next is the 3rd, the 3rd code allows five.
  set local role hid_identity_api_runtime;
  answer := pg_temp.ask('nc', 'e8660000-0000-4000-8000-000000000023', '484848', 'browser-n') || ' '
    || pg_temp.open('nc', '000000', 'browser-n', 'e8760000-0000-4000-8000-000000000011', 'nc');
  reset role;
  if answer <> 'issued| wrong|4||' or (select (wrong_tries, lock_count) from identity.card_shares where id = link)
       is distinct from (3, 0)
     or (select string_agg(details->>'wrongTries', ',' order by sequence_id) from audit.events
          where action = 'identity.card-share.open.refused' and resource_id = link::text) is distinct from '1,2,3' then
    raise exception 'The tries after answers without a code: %', answer;
  end if;
  -- The moment only goes forward.
  if pg_temp.sqlstate_of(format('update identity.card_shares set no_code_logged_at = null where id = %L', link))
       is distinct from '55000 A card link''s counters only grow'
     or pg_temp.sqlstate_of(format('update identity.card_shares set no_code_logged_at = no_code_logged_at - interval ''1 second'' where id = %L',
          link)) is distinct from '55000 A card link''s counters only grow' then
    raise exception 'The moment of the last row went back';
  end if;
end $$;
rollback to savepoint e8_no_code;

-- Links 1 and 2 were sent yesterday, so A may send three more today.
set local session_replication_role = replica;
update identity.card_shares set created_at = created_at - interval '25 hours', expires_at = expires_at - interval '25 hours'
 where id in ('e8510000-0000-4000-8000-000000000001', 'e8510000-0000-4000-8000-000000000002');
set local session_replication_role = origin;
-- A right code: link 6 (t6) to dami@example.com, "Card and records"; link 7 (t7) to eze@example.com, "Card only".
set local role hid_identity_api_runtime;
do $$
declare
  answer text;
  card jsonb;
begin
  if pg_temp.send(1, 'e8510000-0000-4000-8000-000000000006', 'dami@example.com', 't6', 'card_and_records',
       'e8-idem-0000000006', 'body-6') not like 'created|%'
     or pg_temp.send(1, 'e8510000-0000-4000-8000-000000000007', 'eze@example.com', 't7', 'card',
       'e8-idem-0000000007', 'body-7') not like 'created|%' then
    raise exception 'Links 6 and 7 not created';
  end if;
  if pg_temp.ask('t6', 'e8630000-0000-4000-8000-000000000001', '123456', 'browser-6') <> 'issued|'
     or pg_temp.ask('t7', 'e8630000-0000-4000-8000-000000000002', '654321', 'browser-7') <> 'issued|' then
    raise exception 'Codes for links 6 and 7';
  end if;
  answer := pg_temp.open('t6', '123456', 'browser-6', 'e8730000-0000-4000-8000-000000000001', 's6');
  if answer <> 'opened|||e8730000-0000-4000-8000-000000000001' then raise exception 'Open link 6: %', answer; end if;
  if pg_temp.open('t6', '123456', 'browser-6', 'e8730000-0000-4000-8000-000000000009', 's6-again') <> 'code_expired|||' then
    raise exception 'A code was used twice';
  end if;
  answer := pg_temp.open('t7', '654321', 'browser-7', 'e8730000-0000-4000-8000-000000000002', 's7');
  if answer <> 'opened|||e8730000-0000-4000-8000-000000000002' then raise exception 'Open link 7: %', answer; end if;
  perform pg_temp.as_system('e8-view-0001');
  select view_answer.card into card from identity.card_share_view('e8730000-0000-4000-8000-000000000001',
    pg_temp.h('secret:s6')) view_answer;
  if card->>'fullName' <> 'Ada Cardlink' or card->>'healthId' <> 'HID-E8ADAA' or card->>'sharedByFirstName' <> 'Ada'
     or card->>'recipientHint' <> 'd•••@example.com' or card->>'scope' <> 'card_and_records'
     or (card->>'ninVerified')::boolean or card ? 'recipientEmail' then
    raise exception 'The card: %', card;
  end if;
  if (select outcome from identity.card_share_view('e8730000-0000-4000-8000-000000000001', pg_temp.h('secret:wrong')))
     <> 'ended' then
    raise exception 'A wrong secret read the card';
  end if;
end $$;
reset role;
do $$
begin
  if (select (open_count, last_opened_at is not null) from identity.card_shares
       where id = 'e8510000-0000-4000-8000-000000000006') is distinct from (1, true)
     or (select count(*) from audit.events where action = 'identity.card-share.open' and actor_type = 'system'
           and actor_subject is null and patient_id = 'e8b10000-0000-4000-8000-000000000001'
           and resource_id = 'e8510000-0000-4000-8000-000000000006') <> 1
     or (select metadata from notification.inbox_items where notification_code = 'SHARED_CARD_OPENED'
           and resource_id = 'e8510000-0000-4000-8000-000000000006')
        is distinct from jsonb_build_object('recipientHint', 'd•••@example.com',
          'reference', (select reference from identity.card_shares where id = 'e8510000-0000-4000-8000-000000000006'),
          'opens', 1)
     or (select count(*) from identity.card_share_patient_emails where share_id = 'e8510000-0000-4000-8000-000000000006'
           and kind = 'opened') <> 1 then
    raise exception 'The open was not counted, audited, put in the inbox and emailed';
  end if;
end $$;

-- 5. EHR context.
set local role hid_ehr_api_runtime;
do $$
declare answer text;
begin
  answer := pg_temp.reads('s6');
  if answer <> '1,1,1,0,0,1,1' then raise exception 'Card and records read: %', answer; end if;
  answer := pg_temp.reads('s7');
  if answer <> '0,0,0,0,0,1,0' then raise exception 'Card only read: %', answer; end if;
  if pg_temp.reads('nobody') <> '0,0,0,0,0,0,0' then raise exception 'An unknown digest read'; end if;
  -- Only its own patient, only completed visits and signed notes.
  perform pg_temp.as_card(pg_temp.h('secret:s6'), 'e8-read-0002');
  if exists (select 1 from ehr.encounters where patient_id <> 'e8b10000-0000-4000-8000-000000000001' or status <> 'completed')
     or exists (select 1 from ehr.clinical_notes where status not in ('signed', 'amended'))
     or exists (select 1 from ehr.patient_entries where status <> 'active')
     or exists (select 1 from ehr.patient_reported_health_profiles where patient_id <> 'e8b10000-0000-4000-8000-000000000001') then
    raise exception 'The card view read beyond its patient''s shared records';
  end if;
  if ehr.card_share_read_context('e8b10000-0000-4000-8000-000000000002', 'card') then
    raise exception 'A view of A read B';
  end if;
  -- SELECT only: no rows to lock, none to update.
  if (select count(*) from ehr.encounters) <> 1
     or (select count(*) from (select 1 from ehr.encounters for update) locked) <> 0 then
    raise exception 'A card view may lock visit rows';
  end if;
  update ehr.encounters set chief_complaint = 'changed' where patient_id = 'e8b10000-0000-4000-8000-000000000001';
  if found then raise exception 'A card view updated a visit'; end if;
  -- Any patient, account, session, facility or membership setting: nothing.
  foreach answer in array array['app.patient_id', 'app.account_id', 'app.session_id', 'app.facility_id',
      'app.membership_id', 'app.self_authorized_until'] loop
    perform pg_temp.as_card(pg_temp.h('secret:s6'), 'e8-read-0003');
    perform set_config(answer, 'e8b10000-0000-4000-8000-000000000001', true);
    if ehr.card_share_read_context('e8b10000-0000-4000-8000-000000000001', 'card')
       or (select count(*) from ehr.encounters) <> 0 then
      raise exception 'The card context combined with %', answer;
    end if;
  end loop;
  perform pg_temp.as_card(pg_temp.h('secret:s6'), 'e8-read-0004');
  perform set_config('app.purpose_of_use', 'direct-care', true);
  if ehr.card_share_read_context('e8b10000-0000-4000-8000-000000000001', 'card') then
    raise exception 'The card context read under another purpose';
  end if;
  -- The view context answers and audits; the runtime cannot read the identity tables.
  perform pg_temp.as_card(pg_temp.h('secret:s6'), 'e8-read-0005');
  if (select scope from ehr.card_share_view_context()) <> 'card_and_records' then
    raise exception 'The view context';
  end if;
  -- withCardShareTransaction's order (F1): the view context first (it writes its audit row), then the
  -- transaction turns read only, then the reads; the view context itself cannot run read only.
  answer := pg_temp.read_only_reads('s6');
  if answer <> '1,1,1|25006' then raise exception 'The read-only order: %', answer; end if;
  if pg_temp.sqlstate_of('select 1 from identity.card_shares') not like '42501%'
     or pg_temp.sqlstate_of('select identity.list_my_card_shares(''x'', null)') not like '42501%' then
    raise exception 'The EHR runtime reached an identity table or command';
  end if;
  perform pg_temp.as_card(pg_temp.h('secret:nobody'), 'e8-read-0006');
  if pg_temp.sqlstate_of('select * from ehr.card_share_view_context()') not like '55000 CARD_SHARE_VIEW_ENDED%' then
    raise exception 'The view context of an unknown digest';
  end if;
  -- A clinician's read is unchanged: their facility's records of A by the grant.
  perform pg_temp.as_staff('e8-staff-0001');
  if (select count(*) from ehr.encounters where patient_id = 'e8b10000-0000-4000-8000-000000000001') <> 2 then
    raise exception 'The clinician''s read changed';
  end if;
end $$;
reset role;
do $$
begin
  if (select count(*) from audit.events where action = 'ehr.card-share.records.read' and actor_type = 'system'
        and source_system = 'ehr-api' and resource_id = 'e8510000-0000-4000-8000-000000000006') <> 1 then
    raise exception 'The records read was not audited';
  end if;
  if has_function_privilege('hid_identity_api_runtime', 'ehr.card_share_view_context()', 'EXECUTE') then
    raise exception 'The identity runtime may open the EHR view context';
  end if;
end $$;

-- "Imported paper records" (0113): the visit that holds what came from paper files is hidden until it holds a signed
-- note, from the card as from the patient; undone after.
savepoint e8_paper;
do $$ begin perform pg_temp.as_staff('e8-fixture-0002'); end $$;
set local session_replication_role = replica;
insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
  started_at, ended_at, chief_complaint, imported_paper_records)
values ('e8e10000-0000-4000-8000-000000000004', 'e8b10000-0000-4000-8000-000000000001',
  'e8d10000-0000-4000-8000-000000000002', 'e8a10000-0000-4000-8000-000000000006', 'e8d30000-0000-4000-8000-000000000001',
  'other', 'completed', '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z', 'Imported paper records (Migrate)', true);
insert into ehr.clinical_notes (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  note_type, title, status, current_revision_no)
values ('e8e20000-0000-4000-8000-000000000004', 'e8e10000-0000-4000-8000-000000000004',
  'e8b10000-0000-4000-8000-000000000001', 'e8d10000-0000-4000-8000-000000000002', 'e8a10000-0000-4000-8000-000000000006',
  'e8d30000-0000-4000-8000-000000000001', 'progress', 'Synthetic paper note', 'draft', 1);
insert into ehr.clinical_note_revisions (clinical_note_id, patient_id, facility_id, revision_no, content, change_reason,
  created_by, created_by_membership_id)
values ('e8e20000-0000-4000-8000-000000000004', 'e8b10000-0000-4000-8000-000000000001',
  'e8d10000-0000-4000-8000-000000000002', 1, 'Synthetic paper content', 'Synthetic fixture create',
  'e8a10000-0000-4000-8000-000000000006', 'e8d30000-0000-4000-8000-000000000001');
set local session_replication_role = origin;
set local role hid_ehr_api_runtime;
do $$
declare answer text := pg_temp.reads('s6');
begin
  if answer <> '1,1,1,0,0,1,1' then raise exception 'Unsigned paper records reached the card: %', answer; end if;
end $$;
reset role;
set local session_replication_role = replica;
update ehr.clinical_notes set status = 'signed', signed_at = clock_timestamp(),
  signed_by = 'e8a10000-0000-4000-8000-000000000006' where id = 'e8e20000-0000-4000-8000-000000000004';
set local session_replication_role = origin;
set local role hid_ehr_api_runtime;
do $$
declare answer text := pg_temp.reads('s6');
begin
  if answer <> '2,2,2,0,0,1,1' then raise exception 'Signed paper records missing from the card: %', answer; end if;
  -- The same whatever way the planner reads the visit: the visit's policy asks for its notes and the notes' policy for
  -- the visit's status, and neither goes round.
  perform set_config('enable_indexscan', 'off', true), set_config('enable_bitmapscan', 'off', true),
    set_config('enable_indexonlyscan', 'off', true), set_config('plan_cache_mode', 'force_generic_plan', true);
  answer := pg_temp.reads('s6');
  if answer <> '2,2,2,0,0,1,1' then raise exception 'Signed paper records, read without an index: %', answer; end if;
end $$;
reset role;
rollback to savepoint e8_paper;

-- A visit entered in error after its notes were signed. Visit 2 is open: note 3 on it is signed and note 4 amended, and
-- both are on the card until the visit is entered in error; note 1, of a completed visit, stays. The notes keep their
-- own status, so only the visit's says so. Undone after.
savepoint e8_visit_in_error;
set local session_replication_role = replica;
insert into ehr.clinical_notes (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  note_type, title, status, current_revision_no, signed_at, signed_by)
select ('e8e20000-0000-4000-8000-00000000000' || n)::uuid, 'e8e10000-0000-4000-8000-000000000002',
  'e8b10000-0000-4000-8000-000000000001', 'e8d10000-0000-4000-8000-000000000002', 'e8a10000-0000-4000-8000-000000000006',
  'e8d30000-0000-4000-8000-000000000001', 'progress', 'Synthetic note', case n when 3 then 'signed' else 'amended' end,
  n - 2, clock_timestamp(), 'e8a10000-0000-4000-8000-000000000006'
  from unnest(array[3, 4]) n;
insert into ehr.clinical_note_revisions (clinical_note_id, patient_id, facility_id, revision_no, content, change_reason,
  created_by, created_by_membership_id)
select ('e8e20000-0000-4000-8000-00000000000' || revision.note)::uuid, 'e8b10000-0000-4000-8000-000000000001',
  'e8d10000-0000-4000-8000-000000000002', revision.no, 'Synthetic content ' || revision.note || '.' || revision.no,
  'Synthetic fixture', 'e8a10000-0000-4000-8000-000000000006', 'e8d30000-0000-4000-8000-000000000001'
  from (values (3, 1), (4, 1), (4, 2)) revision(note, no);
-- B's visit 3 is entered in error too, for the questions about somebody else's visit.
update ehr.encounters set status = 'entered_in_error' where id = 'e8e10000-0000-4000-8000-000000000003';
set local session_replication_role = origin;
-- What the card reads of notes: the rows of each table with nothing asked but the table, so that only its policy
-- decides, and ehr-api's own query, word for word (CARD_NOTES_SQL).
create function pg_temp.card_notes(secret text) returns text language plpgsql as $$
declare
  own text;
begin
  perform pg_temp.as_card(pg_temp.h('secret:' || secret), 'e8-read-notes');
  execute $read$select string_agg(right(note.id::text, 1) || '.' || note."revisionNo", ',' order by note.id) from (select n.id, n.encounter_id as "encounterId", n.facility_id as "facilityId",
      n.note_type as "noteType", n.title, n.status, n.current_revision_no as "revisionNo", r.content, n.signed_at as "signedAt"
      from ehr.clinical_notes n join ehr.clinical_note_revisions r
        on r.clinical_note_id = n.id and r.revision_no = n.current_revision_no
        and r.patient_id = n.patient_id and r.facility_id = n.facility_id
      where n.patient_id = $1 and n.status in ('signed', 'amended')
        and not ehr.note_visit_entered_in_error(n.encounter_id, n.patient_id, n.facility_id)
      order by n.signed_at desc, n.id desc limit $2) note$read$
    into own using 'e8b10000-0000-4000-8000-000000000001'::uuid, 51;
  return format('notes %s|revisions %s|query %s',
    (select string_agg(right(id::text, 1), ',' order by id) from ehr.clinical_notes),
    (select string_agg(right(clinical_note_id::text, 1) || '.' || revision_no, ',' order by clinical_note_id, revision_no)
       from ehr.clinical_note_revisions), own);
end $$;
grant execute on function pg_temp.card_notes(text) to public;
do $$
declare
  answer text;
  visit_status text;
  ada constant uuid := 'e8b10000-0000-4000-8000-000000000001';
  bola constant uuid := 'e8b10000-0000-4000-8000-000000000002';
  hospital constant uuid := 'e8d10000-0000-4000-8000-000000000002';
  visits constant uuid[] := array['e8e10000-0000-4000-8000-000000000001', 'e8e10000-0000-4000-8000-000000000002',
    'e8e10000-0000-4000-8000-000000000003', 'e8e10000-0000-4000-8000-00000000000f'];
begin
  set local role hid_ehr_api_runtime;
  answer := pg_temp.card_notes('s6');
  if answer <> 'notes 1,3,4|revisions 1.1,3.1,4.2|query 1.1,3.1,4.2' then
    raise exception 'The signed notes of an open visit: %', answer;
  end if;
  reset role;
  -- Only "entered in error" says that a visit should not be in the record. A cancelled one keeps its signed notes, on the
  -- card as in the patient's own record; so do one that is planned and one on hold.
  foreach visit_status in array array['planned', 'on_hold', 'cancelled'] loop
    set local session_replication_role = replica;
    update ehr.encounters set status = visit_status where id = visits[2];
    set local session_replication_role = origin;
    set local role hid_ehr_api_runtime;
    answer := pg_temp.card_notes('s6');
    if answer <> 'notes 1,3,4|revisions 1.1,3.1,4.2|query 1.1,3.1,4.2'
       or ehr.note_visit_entered_in_error(visits[2], ada, hospital) is distinct from false then
      raise exception 'The signed notes of a visit that is %: %', visit_status, answer;
    end if;
    reset role;
  end loop;
  set local session_replication_role = replica;
  update ehr.encounters set status = 'entered_in_error' where id = visits[2];
  set local session_replication_role = origin;
  set local role hid_ehr_api_runtime;
  answer := pg_temp.card_notes('s6');
  if answer <> 'notes 1|revisions 1.1|query 1.1' then
    raise exception 'The notes of a visit entered in error: %', answer;
  end if;
  -- The function answers the live "Card and records" view about its own patient's visits: true for the one in error,
  -- false for a completed one and for none at all; null about another patient's, named rightly or as this patient's own.
  if (select string_agg(coalesce(ehr.note_visit_entered_in_error(visit, ada, hospital)::text, 'null'), ',' order by place)
        from unnest(visits) with ordinality asked(visit, place)) is distinct from 'false,true,false,false'
     or ehr.note_visit_entered_in_error(visits[3], bola, hospital) is not null
     or ehr.note_visit_entered_in_error(visits[2], bola, hospital) is not null
     or ehr.note_visit_entered_in_error(visits[2], null, hospital) is not null
     or ehr.note_visit_entered_in_error(visits[2], ada, gen_random_uuid()) then
    raise exception 'The question about a visit answers beyond the card''s patient';
  end if;
  -- "Card only", an unknown view, and a clinician or the patient in their own context: no answer.
  foreach answer in array array['s7', 'nobody'] loop
    perform pg_temp.as_card(pg_temp.h('secret:' || answer), 'e8-read-notes');
    if ehr.note_visit_entered_in_error(visits[2], ada, hospital) is not null then
      raise exception 'The question about a visit answered the view %', answer;
    end if;
  end loop;
  perform pg_temp.as_staff('e8-staff-notes');
  if ehr.note_visit_entered_in_error(visits[2], ada, hospital) is not null then
    raise exception 'The question about a visit answered a clinician';
  end if;
  reset role;
end $$;
-- Each of the three alone keeps the notes off the card: with the notes' policy without the condition, the revisions'
-- policy and the query; with the revisions' policy without it, the notes' policy; without it in both, the query.
do $$
declare
  answer text;
  round record;
begin
  for round in select * from (values
      (1, true, false, 'notes 1,3,4|revisions 1.1|query 1.1'), (2, false, true, 'notes 1|revisions 1.1|query 1.1'),
      (3, true, true, 'notes 1,3,4|revisions 1.1,3.1,4.2|query 1.1')) as rounds(no, notes_open, revisions_open, expected)
      order by no loop
    begin
      if round.notes_open then
        alter policy clinical_notes_card_share_read on ehr.clinical_notes
          using (status in ('signed', 'amended') and ehr.card_share_read_context(patient_id, 'records'));
      end if;
      if round.revisions_open then
        alter policy clinical_note_revisions_card_share_read on ehr.clinical_note_revisions
          using (ehr.card_share_read_context(patient_id, 'records') and exists (
            select 1 from ehr.clinical_notes n
             where n.id = clinical_note_revisions.clinical_note_id and n.current_revision_no = clinical_note_revisions.revision_no));
      end if;
      set local role hid_ehr_api_runtime;
      answer := pg_temp.card_notes('s6');
      reset role;
      raise exception using errcode = 'P0003', message = answer;
    exception when sqlstate 'P0003' then answer := sqlerrm;
    end;
    if answer <> round.expected then raise exception 'Round %, one condition alone: %', round.no, answer; end if;
  end loop;
end $$;
rollback to savepoint e8_visit_in_error;

-- All eleven tables, with the same rows of A, of B (who has links of their own) and of a third patient without a link:
-- each view reads its own patient's only, Card only the health information they entered only, and nothing in every
-- state in which the patient or the link cannot share. A's signed note is amended first, and A's imported record has a
-- newer version: neither old text is read.
savepoint e8_all_tables;
set local session_replication_role = replica;
update ehr.clinical_notes set status = 'amended', current_revision_no = 2
 where id = 'e8e20000-0000-4000-8000-000000000001';
insert into ehr.clinical_note_revisions (clinical_note_id, patient_id, facility_id, revision_no, content, change_reason,
  created_by, created_by_membership_id)
values ('e8e20000-0000-4000-8000-000000000001', 'e8b10000-0000-4000-8000-000000000001',
  'e8d10000-0000-4000-8000-000000000002', 2, 'Synthetic amended content', 'Synthetic fixture amend',
  'e8a10000-0000-4000-8000-000000000006', 'e8d30000-0000-4000-8000-000000000001');
insert into ehr.encounters (id, patient_id, facility_id, created_by, created_by_membership_id, encounter_type, status,
  started_at, ended_at)
select ('e8e90000-0000-4000-8000-00000000000' || n)::uuid, ('e8b10000-0000-4000-8000-00000000000' || n)::uuid,
  'e8d10000-0000-4000-8000-000000000002', 'e8a10000-0000-4000-8000-000000000006', 'e8d30000-0000-4000-8000-000000000001',
  'ambulatory', 'completed', clock_timestamp() - interval '1 hour', clock_timestamp() from unnest(array[2, 4]) n;
insert into ehr.clinical_notes (id, encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
  note_type, title, status, current_revision_no, signed_at, signed_by)
select ('e8ea0000-0000-4000-8000-00000000000' || n)::uuid, ('e8e90000-0000-4000-8000-00000000000' || n)::uuid,
  ('e8b10000-0000-4000-8000-00000000000' || n)::uuid, 'e8d10000-0000-4000-8000-000000000002',
  'e8a10000-0000-4000-8000-000000000006', 'e8d30000-0000-4000-8000-000000000001', 'progress', 'Synthetic note', 'signed', 1,
  clock_timestamp(), 'e8a10000-0000-4000-8000-000000000006' from unnest(array[2, 4]) n;
insert into ehr.clinical_note_revisions (clinical_note_id, patient_id, facility_id, revision_no, content, change_reason,
  created_by, created_by_membership_id)
select id, patient_id, facility_id, 1, 'Synthetic clinical content', 'Synthetic fixture create', created_by,
  created_by_membership_id from ehr.clinical_notes where id::text like 'e8ea0000-%';
insert into ehr.imported_medical_records (id, patient_id, author_account_id, origin, current_version_id, source_run_id,
  source_payload, source_sha256, source_created_at, source_updated_at)
select ('e8eb0000-0000-4000-8000-00000000000' || n)::uuid, ('e8b10000-0000-4000-8000-00000000000' || n)::uuid,
  'e8a10000-0000-4000-8000-000000000006', 'patient-provided', ('e8ec0000-0000-4000-8000-00000000000' || n)::uuid,
  gen_random_uuid(), '{"synthetic": true}', repeat('a', 64), now(), now() from unnest(array[1, 2, 4]) n;
insert into ehr.imported_medical_record_versions (id, record_id, patient_id, version_no, author_account_id, origin,
  source_payload, source_sha256, source_created_at)
select ('e8ec0000-0000-4000-8000-00000000000' || n)::uuid, ('e8eb0000-0000-4000-8000-00000000000' || n)::uuid,
  ('e8b10000-0000-4000-8000-00000000000' || n)::uuid, 1, 'e8a10000-0000-4000-8000-000000000006', 'patient-provided',
  '{"synthetic": true}', repeat('a', 64), now() from unnest(array[1, 2, 4]) n;
update ehr.imported_medical_record_versions set source_payload = '{"record": {"content": "Synthetic replaced text"}}'
 where id = 'e8ec0000-0000-4000-8000-000000000001';
insert into ehr.imported_medical_record_versions (id, record_id, patient_id, version_no, author_account_id, origin,
  source_payload, source_sha256, source_created_at)
values ('e8ec0000-0000-4000-8000-000000000011', 'e8eb0000-0000-4000-8000-000000000001',
  'e8b10000-0000-4000-8000-000000000001', 2, 'e8a10000-0000-4000-8000-000000000006', 'patient-provided',
  '{"record": {"content": "Synthetic current text"}}', repeat('b', 64), now());
update ehr.imported_medical_records set current_version_id = 'e8ec0000-0000-4000-8000-000000000011'
 where id = 'e8eb0000-0000-4000-8000-000000000001';
insert into ehr.imported_medical_record_files (id, record_id, patient_id, record_version_id, uploader_account_id,
  source_payload, source_sha256, source_created_at)
select ('e8ed0000-0000-4000-8000-00000000000' || n)::uuid, ('e8eb0000-0000-4000-8000-00000000000' || n)::uuid,
  ('e8b10000-0000-4000-8000-00000000000' || n)::uuid, ('e8ec0000-0000-4000-8000-00000000000' || n)::uuid,
  'e8a10000-0000-4000-8000-000000000006', '{"synthetic": true}', repeat('a', 64), now() from unnest(array[1, 2, 4]) n;
insert into ehr.imported_patient_health_profiles (patient_id, source_run_id, clinical_payload, source_sha256,
  source_updated_at)
select ('e8b10000-0000-4000-8000-00000000000' || n)::uuid, gen_random_uuid(), '{"synthetic": true}', repeat('a', 64), now()
  from unnest(array[1, 2, 4]) n;
insert into ehr.imported_attachment_bindings (file_id, patient_id, storage_bucket, storage_key, object_version_id,
  sha256_hex, size_bytes, manifest_sha256, manifest_version_id)
select ('e8ed0000-0000-4000-8000-00000000000' || n)::uuid, ('e8b10000-0000-4000-8000-00000000000' || n)::uuid,
  'e8-synthetic-bucket', 'migration-quarantine/e8/medical-files/' || n, 'v' || n, repeat('a', 64), 10, repeat('b', 64), 'm1'
  from unnest(array[1, 2, 4]) n;
insert into ehr.imported_attachment_scan_events (id, file_id, patient_id, sha256_hex, object_version_id, result,
  detected_media_type, scanner, scanner_version, signatures_version, signatures_updated_at, scanned_at, report_sha256,
  recorded_by)
select gen_random_uuid(), ('e8ed0000-0000-4000-8000-00000000000' || n)::uuid,
  ('e8b10000-0000-4000-8000-00000000000' || n)::uuid, repeat('a', 64), 'v' || n, 'clean', 'application/pdf', 'clamav', '1',
  '1', now(), now(), repeat('c', 64), 'e8-synthetic' from unnest(array[1, 2, 4]) n;
insert into ehr.patient_reported_health_profiles (patient_id, blood_group, genotype, allergies, updated_by_account_id)
values ('e8b10000-0000-4000-8000-000000000004', 'B+', 'AA', null, 'e8a10000-0000-4000-8000-000000000001');
insert into ehr.patient_entries (id, patient_id, kind, title, occurred_on, status, created_by_account_id, request_sha256)
select ('e8e30000-0000-4000-8000-00000000009' || n)::uuid, ('e8b10000-0000-4000-8000-00000000000' || n)::uuid, 'visit',
  'Synthetic visit', current_date - 3, 'active', 'e8a10000-0000-4000-8000-000000000001', repeat('d', 64)
  from unnest(array[2, 4]) n;
set local session_replication_role = origin;
-- A's rows and everyone else's of each table with any, as 'table=mine/others,...'.
create function pg_temp.reads_all(secret text, correlation text default 'e8-read-all1') returns text
language plpgsql as $$
declare
  table_name text;
  mine bigint;
  others bigint;
  answer text[] := '{}';
begin
  perform pg_temp.as_card(pg_temp.h('secret:' || secret), correlation);
  foreach table_name in array array['encounters', 'clinical_notes', 'clinical_note_revisions', 'imported_medical_records',
      'imported_medical_record_versions', 'imported_medical_record_files', 'imported_patient_health_profiles',
      'imported_attachment_bindings', 'imported_attachment_scan_events', 'patient_reported_health_profiles',
      'patient_entries'] loop
    execute format('select count(*) filter (where patient_id = %L), count(*) filter (where patient_id <> %L) from ehr.%I',
      'e8b10000-0000-4000-8000-000000000001', 'e8b10000-0000-4000-8000-000000000001', table_name) into mine, others;
    if mine > 0 or others > 0 then answer := answer || format('%s=%s/%s', table_name, mine, others); end if;
  end loop;
  return array_to_string(answer, ',');
end $$;
grant execute on function pg_temp.reads_all(text, text) to public;
do $$
declare
  answer text;
  state_row record;
  blank jsonb;
  own_health constant text := $read$select jsonb_agg(own)::text from (select blood_group, genotype, allergies, false as old_health_id, null::timestamptz as updated_at
      from ehr.patient_reported_health_profiles where patient_id = $1
    union all
    select clinical_payload ->> 'blood_group', clinical_payload ->> 'genotype',
        case when jsonb_typeof(clinical_payload -> 'allergies') = 'array' then (select string_agg(item.value, ', ' order by item.place)
            from jsonb_array_elements_text(clinical_payload -> 'allergies') with ordinality item(value, place)
            where item.value ~ '\S')
          when clinical_payload ->> 'allergies' ~ '\S' then clinical_payload ->> 'allergies' end,
        true, source_updated_at
      from ehr.imported_patient_health_profiles where patient_id = $1
       and not exists (select 1 from ehr.patient_reported_health_profiles where patient_id = $1)) own$read$;
begin
  set local role hid_ehr_api_runtime;
  answer := pg_temp.reads_all('s6');
  if answer <> 'encounters=1/0,clinical_notes=1/0,clinical_note_revisions=1/0,imported_medical_records=1/0,'
      || 'imported_medical_record_versions=1/0,imported_medical_record_files=1/0,imported_patient_health_profiles=1/0,'
      || 'imported_attachment_bindings=1/0,imported_attachment_scan_events=1/0,patient_reported_health_profiles=1/0,'
      || 'patient_entries=1/0' then
    raise exception 'Card and records, all tables: %', answer;
  end if;
  if (select string_agg(content, ',') from ehr.clinical_note_revisions) is distinct from 'Synthetic amended content' then
    raise exception 'The old text of an amended note was read';
  end if;
  if (select string_agg(source_payload->'record'->>'content', ',') from ehr.imported_medical_record_versions)
       is distinct from 'Synthetic current text' then
    raise exception 'A replaced version of an imported record was read';
  end if;
  -- ehr-api's own read, word for word (importedRecordsSql(51, 'current')): the record with its current version alone.
  -- Its file stays, though it came with the version replaced: a file belongs to the record, and the card says its name
  -- and type only.
  execute $read$select jsonb_agg(jsonb_build_object('currentVersionId', record."currentVersionId",
      'versions', record.versions, 'files', record.files) order by record.id)::text from (select r.id,r.origin,r.current_version_id as "currentVersionId",
    r.source_payload->>'title' as title,r.source_payload->>'category' as category,
    r.source_payload->>'info_type' as "infoType",r.source_created_at as "createdAt",r.source_updated_at as "updatedAt",
    coalesce((select jsonb_agg(jsonb_build_object('id',v.id,'versionNo',v.version_no,'origin',v.origin,
      'createdAt',v.source_created_at,'record',v.source_payload->'record','notes',v.source_payload->'notes',
      'structuredData',v.source_payload->'structured_data','transcriptionText',v.source_payload->'transcription_text')
      order by v.version_no desc) from ehr.imported_medical_record_versions v
      where v.record_id=r.id and v.patient_id=r.patient_id and v.id=r.current_version_id),'[]'::jsonb) as versions,
    coalesce((select jsonb_agg(jsonb_build_object('id',f.id,'recordVersionId',f.record_version_id,
      'fileName',f.source_payload->>'original_file_name','mediaType',f.source_payload->>'mime_type',
      'sizeBytes',f.source_payload->'size_bytes','createdAt',f.source_created_at,
      'accessStatus',case when s.result='clean' then 'available' when s.result='infected' then 'rejected' else 'pending-safety-verification' end) order by f.source_created_at,f.id)
      from ehr.imported_medical_record_files f
      left join ehr.imported_attachment_bindings b on b.file_id=f.id and b.patient_id=f.patient_id
      left join lateral(select result from ehr.imported_attachment_scan_events
        where file_id=b.file_id and patient_id=b.patient_id and sha256_hex=b.sha256_hex and object_version_id=b.object_version_id
        order by sequence_id desc limit 1) s on true
      where f.record_id=r.id and f.patient_id=r.patient_id),'[]'::jsonb) as files
    from ehr.imported_medical_records r where r.patient_id=$1
    order by r.source_created_at desc,r.id desc limit 51) record$read$
    into answer using 'e8b10000-0000-4000-8000-000000000001'::uuid;
  if jsonb_array_length(answer::jsonb) <> 1 or jsonb_array_length(answer::jsonb->0->'versions') <> 1
     or answer::jsonb->0->>'currentVersionId' is distinct from 'e8ec0000-0000-4000-8000-000000000011'
     or answer::jsonb->0->'versions'->0->>'id' is distinct from 'e8ec0000-0000-4000-8000-000000000011'
     or answer::jsonb->0->'versions'->0->'record'->>'content' is distinct from 'Synthetic current text'
     or jsonb_array_length(answer::jsonb->0->'files') <> 1
     or answer::jsonb->0->'files'->0->>'recordVersionId' is distinct from 'e8ec0000-0000-4000-8000-000000000001'
     or answer like '%replaced%' then
    raise exception 'The card''s read of an imported record: %', answer;
  end if;
  answer := pg_temp.reads_all('s7');
  if answer <> 'patient_reported_health_profiles=1/0' then raise exception 'Card only, all tables: %', answer; end if;
  -- Before the patient's first save "Card only" reads what their old Health ID kept, their own alone (patient 2 has old
  -- details and no saved ones either); ehr-api's own statement, word for word, answers its three details, the allergies
  -- as one text whether kept as a list (round 1) or as text (round 2), and what they saved as soon as they have (3).
  reset role;
  set local session_replication_role = replica;
  update ehr.imported_patient_health_profiles set clinical_payload = '{"blood_group": "A+", "genotype": "AS",
    "allergies": ["Synthetic old allergy", "Synthetic second"], "current_medications": "Synthetic medicine"}'
   where patient_id = 'e8b10000-0000-4000-8000-000000000001';
  create temp table saved_before on commit drop as select * from ehr.patient_reported_health_profiles
   where patient_id in ('e8b10000-0000-4000-8000-000000000001', 'e8b10000-0000-4000-8000-000000000002');
  grant select on saved_before to hid_ehr_api_runtime;
  delete from ehr.patient_reported_health_profiles
   where patient_id in ('e8b10000-0000-4000-8000-000000000001', 'e8b10000-0000-4000-8000-000000000002');
  if not exists (select 1 from ehr.imported_patient_health_profiles where patient_id = 'e8b10000-0000-4000-8000-000000000002') then
    raise exception 'Patient 2 has no old details to keep apart';
  end if;
  set local session_replication_role = origin;
  for round in 1..3 loop
    set local role hid_ehr_api_runtime;
    answer := pg_temp.reads_all('s7');
    if answer is distinct from (case round when 3 then 'patient_reported_health_profiles=1/0'
      else 'imported_patient_health_profiles=1/0' end) then
      raise exception 'Card only, all tables in round %: %', round, answer;
    end if;
    execute own_health
      into answer using 'e8b10000-0000-4000-8000-000000000001'::uuid;
    if jsonb_array_length(answer::jsonb) is distinct from 1
       or (answer::jsonb->0->>'old_health_id')::boolean is distinct from (round < 3)
       or answer like '%Synthetic medicine%'
       or (round < 3 and (answer::jsonb->0->>'blood_group' is distinct from 'A+'
         or answer::jsonb->0->>'genotype' is distinct from 'AS'
         or answer::jsonb->0->>'allergies' is distinct from (array['Synthetic old allergy, Synthetic second', 'Synthetic text'])[round]
         or answer::jsonb->0->>'updated_at' is null))
       or (round = 3 and answer::jsonb->0->>'allergies' is distinct from (select saved.allergies from saved_before saved
         where saved.patient_id = 'e8b10000-0000-4000-8000-000000000001')) then
      raise exception 'Card only, the statement in round %: %', round, answer;
    end if;
    -- Old allergies that are blank are null, and a blank in a list is left out.
    if round = 2 then
      foreach blank in array array['""', '"  "', '" \n\t "', 'null', '[]', '["", " "]', '["", "Synthetic third"]']::jsonb[] loop
        reset role;
        set local session_replication_role = replica;
        update ehr.imported_patient_health_profiles set clinical_payload = jsonb_set(clinical_payload, '{allergies}', blank)
         where patient_id = 'e8b10000-0000-4000-8000-000000000001';
        set local session_replication_role = origin;
        set local role hid_ehr_api_runtime;
        perform pg_temp.as_card(pg_temp.h('secret:s7'), 'e8-read-blank');
        execute own_health into answer using 'e8b10000-0000-4000-8000-000000000001'::uuid;
        if answer::jsonb->0->>'allergies' is distinct from (case when blank ? 'Synthetic third' then 'Synthetic third' end)
           or answer::jsonb->0->>'blood_group' is distinct from 'A+' then
          raise exception 'Old allergies of %: %', blank, answer;
        end if;
      end loop;
    end if;
    -- "Card and records" has both rows, before and after.
    if pg_temp.reads_all('s6') not like '%imported_patient_health_profiles=1/0%' then
      raise exception 'Card and records without the old health details in round %', round;
    end if;
    reset role;
    set local session_replication_role = replica;
    if round = 1 then
      update ehr.imported_patient_health_profiles
         set clinical_payload = jsonb_set(clinical_payload, '{allergies}', '"Synthetic text"')
       where patient_id = 'e8b10000-0000-4000-8000-000000000001';
    elsif round = 2 then
      insert into ehr.patient_reported_health_profiles select * from saved_before;
    end if;
    set local session_replication_role = origin;
  end loop;
  set local role hid_ehr_api_runtime;
  if pg_temp.reads_all('s6', '') <> '' then raise exception 'A card read without a correlation id'; end if;
  reset role;
  -- Not swept yet, or not an active login: the same view reads nothing.
  for state_row in select * from (values
      ('a link past its end',
       $s$update identity.card_shares set created_at = created_at - interval '25 hours', expires_at = expires_at - interval '25 hours' where id = 'e8510000-0000-4000-8000-000000000006'$s$,
       $s$update identity.card_shares set created_at = created_at + interval '25 hours', expires_at = expires_at + interval '25 hours' where id = 'e8510000-0000-4000-8000-000000000006'$s$, null),
      -- Ending a link ends its view too; the read does not depend on that.
      ('an ended link whose view row was left open',
       $s$update identity.card_shares set ended_at = now(), ended_reason = 'patient_ended', recipient_ciphertext = null, recipient_key_version = null where id = 'e8510000-0000-4000-8000-000000000006'$s$,
       $s$update identity.card_shares set ended_at = null, ended_reason = null, recipient_ciphertext = decode(repeat('ab', 40), 'hex'), recipient_key_version = 'test-v1' where id = 'e8510000-0000-4000-8000-000000000006'$s$, null),
      ('a locked login', $s$update auth.accounts set status = 'locked' where id = 'e8a10000-0000-4000-8000-000000000001'$s$,
       $s$update auth.accounts set status = 'active' where id = 'e8a10000-0000-4000-8000-000000000001'$s$, 'patient_inactive'),
      ('a disabled login', $s$update auth.accounts set status = 'disabled' where id = 'e8a10000-0000-4000-8000-000000000001'$s$,
       $s$update auth.accounts set status = 'active' where id = 'e8a10000-0000-4000-8000-000000000001'$s$, 'patient_inactive'),
      ('a login disabled until later',
       $s$update auth.accounts set disabled_until = now() + interval '1 day' where id = 'e8a10000-0000-4000-8000-000000000001'$s$,
       $s$update auth.accounts set disabled_until = now() - interval '1 day' where id = 'e8a10000-0000-4000-8000-000000000001'$s$, 'patient_inactive'),
      ('a login due for deletion',
       $s$insert into identity.patient_account_deletion_requests (account_id, patient_id, requested_session_id, state, confirmation_token_sha256, requested_at, confirmation_expires_at, confirmation_consumed_at, confirmed_at, waiting_period, scheduled_for, correlation_id)
          values ('e8a10000-0000-4000-8000-000000000001', 'e8b10000-0000-4000-8000-000000000001', 'e8f10000-0000-4000-8000-000000000001', 'pending', repeat('e', 64), now() - interval '8 days', now() - interval '7 days', now() - interval '8 days', now() - interval '8 days', interval '7 days', now() - interval '1 day', 'e8-deletion-0001')$s$,
       $s$delete from identity.patient_account_deletion_requests where account_id = 'e8a10000-0000-4000-8000-000000000001'$s$, 'account_deleted'))
      states(name, applied, undone, patient_state) loop
    set local session_replication_role = replica;
    execute state_row.applied;
    set local session_replication_role = origin;
    set local role hid_ehr_api_runtime;
    answer := pg_temp.reads_all('s6');
    reset role;
    if answer <> '' then raise exception 'With % the card read %', state_row.name, answer; end if;
    if state_row.patient_state is not null
       and identity.card_share_patient_state('e8b10000-0000-4000-8000-000000000001') <> state_row.patient_state then
      raise exception 'The patient state with %', state_row.name;
    end if;
    set local session_replication_role = replica;
    execute state_row.undone;
    set local session_replication_role = origin;
  end loop;
  -- Afterwards (a disabled_until in the past too) the view reads again; while the login is disabled, the page's check
  -- ends the link.
  set local role hid_ehr_api_runtime;
  if pg_temp.reads_all('s7') <> 'patient_reported_health_profiles=1/0' then
    raise exception 'The view did not read again';
  end if;
  reset role;
  update auth.accounts set disabled_until = now() + interval '1 day' where id = 'e8a10000-0000-4000-8000-000000000001';
  set local role hid_identity_api_runtime;
  perform pg_temp.as_system('e8-disabled-01');
  if (select outcome from identity.card_share_view('e8730000-0000-4000-8000-000000000001', pg_temp.h('secret:s6')))
     <> 'ended' then
    raise exception 'The page''s check with a login disabled until later';
  end if;
  reset role;
  if (select ended_reason from identity.card_shares where id = 'e8510000-0000-4000-8000-000000000006')
     is distinct from 'patient_inactive' then
    raise exception 'A login disabled until later did not end its link';
  end if;
end $$;
rollback to savepoint e8_all_tables;

-- A second open of link 6 ends the first view (one view per link); then the
-- link's end, an expired view, an inactive patient and a deletion-due login read nothing.
do $$
declare answer text;
begin
  perform pg_temp.age_codes('e8510000-0000-4000-8000-000000000006');
  set local session_replication_role = replica;
  update identity.card_share_codes set created_at = created_at - interval '2 minutes',
         expires_at = expires_at - interval '2 minutes'
   where share_id = 'e8510000-0000-4000-8000-000000000006';
  set local session_replication_role = origin;
  -- The patient read the first open's notice.
  update notification.inbox_items set read_at = clock_timestamp()
   where notification_code = 'SHARED_CARD_OPENED' and resource_id = 'e8510000-0000-4000-8000-000000000006';
  set local role hid_identity_api_runtime;
  if pg_temp.ask('t6', 'e8630000-0000-4000-8000-000000000003', '777777', 'browser-6b') <> 'issued|'
     or pg_temp.open('t6', '777777', 'browser-6b', 'e8730000-0000-4000-8000-000000000003', 's6b')
        <> 'opened|||e8730000-0000-4000-8000-000000000003' then
    raise exception 'A second open of link 6';
  end if;
  reset role;
  -- Opens of one link within 30 minutes share one notice (one push, critique 12): unread again, opens 2.
  if (select string_agg(format('%s/%s/%s', metadata->>'opens', read_at is null, created_at < clock_timestamp()), ',')
        from notification.inbox_items
       where notification_code = 'SHARED_CARD_OPENED' and resource_id = 'e8510000-0000-4000-8000-000000000006')
     is distinct from '2/t/t' then
    raise exception 'A second open within 30 minutes was a new notice';
  end if;
  -- After 30 minutes, an open of link 7 is a new notice (and a new push).
  update notification.inbox_items set created_at = created_at - interval '31 minutes'
   where notification_code = 'SHARED_CARD_OPENED' and resource_id = 'e8510000-0000-4000-8000-000000000007';
  perform pg_temp.age_codes('e8510000-0000-4000-8000-000000000007');
  set local session_replication_role = replica;
  update identity.card_share_codes set created_at = created_at - interval '2 minutes',
         expires_at = expires_at - interval '2 minutes'
   where share_id = 'e8510000-0000-4000-8000-000000000007';
  set local session_replication_role = origin;
  set local role hid_identity_api_runtime;
  if pg_temp.ask('t7', 'e8630000-0000-4000-8000-000000000004', '787878', 'browser-7') <> 'issued|'
     or pg_temp.open('t7', '787878', 'browser-7', 'e8730000-0000-4000-8000-000000000004', 's7b')
        <> 'opened|||e8730000-0000-4000-8000-000000000004' then
    raise exception 'A second open of link 7';
  end if;
  reset role;
  if (select string_agg(metadata->>'opens', ',' order by created_at) from notification.inbox_items
       where notification_code = 'SHARED_CARD_OPENED' and resource_id = 'e8510000-0000-4000-8000-000000000007')
     is distinct from '1,1' then
    raise exception 'An open after 30 minutes did not make a new notice';
  end if;
  set local role hid_ehr_api_runtime;
  if pg_temp.reads('s6') <> '0,0,0,0,0,0,0' or pg_temp.reads('s6b') <> '1,1,1,0,0,1,1' then
    raise exception 'The first view was not ended by the second';
  end if;
  reset role;
  if (select ended_reason from identity.card_share_views where id = 'e8730000-0000-4000-8000-000000000001')
     is distinct from 'replaced' then
    raise exception 'The first view was not ended as replaced';
  end if;
  -- An expired view.
  set local session_replication_role = replica;
  update identity.card_share_views set created_at = created_at - interval '31 minutes',
         expires_at = expires_at - interval '31 minutes'
   where id = 'e8730000-0000-4000-8000-000000000004';
  set local session_replication_role = origin;
  set local role hid_ehr_api_runtime;
  if pg_temp.reads('s7b') <> '0,0,0,0,0,0,0' then raise exception 'An expired view read'; end if;
  reset role;
  -- An inactive patient: the view reads nothing, and the next code ends the link.
  update identity.patients set status = 'inactive' where id = 'e8b10000-0000-4000-8000-000000000001';
  set local role hid_ehr_api_runtime;
  answer := pg_temp.reads('s6b');
  reset role;
  if answer <> '0,0,0,0,0,0,0' then raise exception 'An inactive patient''s card was read: %', answer; end if;
  update identity.patients set status = 'active' where id = 'e8b10000-0000-4000-8000-000000000001';
end $$;

-- The limits of codes on a link of B's, each refusal audited: an 11-minute-old code with the right digits, a 4th in an
-- hour, a 7th in a Lagos day. Every receiver's and sweeper's command needs system:auth and a correlation id. Undone after.
savepoint e8_code_limits;
set local session_replication_role = replica;
update identity.card_shares set created_at = created_at - interval '3 days', expires_at = expires_at - interval '3 days'
 where patient_id = 'e8b10000-0000-4000-8000-000000000002';
set local session_replication_role = origin;
create function pg_temp.shift_codes(share uuid, by_interval interval) returns void language plpgsql as $$
begin
  set local session_replication_role = replica;
  update identity.card_share_codes set created_at = created_at - by_interval, expires_at = expires_at - by_interval
   where share_id = share;
  set local session_replication_role = origin;
end $$;
do $$
declare
  limited uuid := 'e8560000-0000-4000-8000-000000000001';
  answer text;
  n integer;
begin
  set local role hid_identity_api_runtime;
  if pg_temp.send(2, limited, 'limits@example.com', 'lim', 'card', 'e8-idem-limits0001', 'lim') not like 'created|%'
     or pg_temp.ask('lim', 'e8650000-0000-4000-8000-000000000001', '121212', 'browser-l') <> 'issued|' then
    raise exception 'The link for the code limits';
  end if;
  reset role;
  if (select string_agg(format('%s/%s/%s', actor_type, details->>'codesThisHour', details->>'codesToday'), ',')
        from audit.events where action = 'identity.card-share.code.issue' and outcome = 'success'
         and resource_id = limited::text) is distinct from 'system/1/1' then
    raise exception 'An issued code is not audited';
  end if;
  -- The code keeps the version of the key that made it, the link that of the key its address is encrypted with; the
  -- first is whatever identity-api names its OTP key, 1 to 64 characters.
  if (select format('%s/%s', code.key_version, share.recipient_key_version) from identity.card_share_codes code
        join identity.card_shares share on share.id = code.share_id where share.id = limited) is distinct from 'otp-v1/test-v1' then
    raise exception 'The key versions of a code and its link';
  end if;
  set local role hid_identity_api_runtime;
  perform pg_temp.as_system('e8-key-version');
  if (select string_agg(left(pg_temp.sqlstate_of(format('select * from identity.issue_card_share_code(%L, gen_random_uuid(), %L, %L, %L, null)',
            pg_temp.h('token:none'), pg_temp.h('x'), version, pg_temp.h('x'))), 5), ',' order by place)
        from unnest(array['otp v2/2026', repeat('v', 64), repeat('v', 65), '', null]) with ordinality tried(version, place))
     is distinct from 'ok,ok,22023,22023,22023' then
    raise exception 'The version of a code''s key';
  end if;
  reset role;
  perform pg_temp.shift_codes(limited, interval '11 minutes');
  set local role hid_identity_api_runtime;
  answer := pg_temp.open('lim', '121212', 'browser-l', 'e8750000-0000-4000-8000-000000000001', 'sl1');
  reset role;
  if answer <> 'code_expired|||'
     or (select invalidated_reason from identity.card_share_codes where id = 'e8650000-0000-4000-8000-000000000001')
          is distinct from 'expired'
     or exists (select 1 from identity.card_share_views where share_id = limited) then
    raise exception 'An 11-minute-old code: %', answer;
  end if;
  for n in 2..3 loop
    set local role hid_identity_api_runtime;
    answer := pg_temp.ask('lim', ('e8650000-0000-4000-8000-00000000000' || n)::uuid, '121212', 'browser-l');
    reset role;
    if answer <> 'issued|' then raise exception 'Code % of the hour: %', n, answer; end if;
    perform pg_temp.shift_codes(limited, interval '2 minutes');
  end loop;
  set local role hid_identity_api_runtime;
  answer := pg_temp.ask('lim', 'e8650000-0000-4000-8000-000000000004', '121212', 'browser-l');
  reset role;
  if answer not like 'limited|%' or split_part(answer, '|', 2)::integer not between 61 and 3600 then
    raise exception 'A 4th code in an hour: %', answer;
  end if;
  -- Codes more than an hour old and of today: not in the first hour of a Lagos day.
  if (clock_timestamp() at time zone 'Africa/Lagos')::time >= time '01:10' then
    set local session_replication_role = replica;
    update identity.card_share_codes set created_at = now() - interval '65 minutes',
           expires_at = now() - interval '55 minutes', invalidated_at = coalesce(invalidated_at, clock_timestamp()),
           invalidated_reason = coalesce(invalidated_reason, 'expired')
     where share_id = limited;
    insert into identity.card_share_codes (id, share_id, verifier_hmac, key_version, requester_sha256, created_at,
      expires_at, invalidated_at, invalidated_reason)
    select gen_random_uuid(), limited, pg_temp.h('v' || other), 'otp-v1', pg_temp.h('r'),
      now() - interval '65 minutes', now() - interval '55 minutes', clock_timestamp(), 'expired'
      from generate_series(1, 2) other;
    set local session_replication_role = origin;
    set local role hid_identity_api_runtime;
    answer := pg_temp.ask('lim', 'e8650000-0000-4000-8000-000000000006', '121212', 'browser-l');
    reset role;
    if answer <> 'issued|' then raise exception 'The 6th code of a Lagos day: %', answer; end if;
    perform pg_temp.shift_codes(limited, interval '61 seconds');
    set local role hid_identity_api_runtime;
    answer := pg_temp.ask('lim', 'e8650000-0000-4000-8000-000000000007', '121212', 'browser-l');
    reset role;
    if answer not like 'limited|%' or exists (select 1 from identity.card_share_codes
         where id = 'e8650000-0000-4000-8000-000000000007') then
      raise exception 'A 7th code in a Lagos day: %', answer;
    end if;
  end if;
  if (select string_agg(distinct details->>'reason', ',') from audit.events
        where action = 'identity.card-share.code.issue' and outcome = 'denied' and actor_type = 'system'
         and resource_id = limited::text)
     is distinct from (case when (clock_timestamp() at time zone 'Africa/Lagos')::time >= time '01:10'
       then 'daily_limit,hourly_limit' else 'hourly_limit' end) then
    raise exception 'A refused code request is not audited';
  end if;
  -- The commands of the receiver and the sweeper, as a patient and as the system without a correlation id.
  foreach answer in array array[
    format('select identity.issue_card_share_code(%L,gen_random_uuid(),%L,''k'',%L,null)', pg_temp.h('x'), pg_temp.h('x'),
      pg_temp.h('x')),
    'select identity.record_card_share_code_delivery(gen_random_uuid(),''accepted'')',
    format('select identity.verify_card_share_code(%L,%L,%L,gen_random_uuid(),%L,null)', pg_temp.h('x'), pg_temp.h('x'),
      pg_temp.h('x'), pg_temp.h('x')),
    format('select identity.card_share_view(gen_random_uuid(),%L)', pg_temp.h('x')),
    format('select identity.end_card_share_view(gen_random_uuid(),%L)', pg_temp.h('x')),
    'select identity.stop_card_share_emails(gen_random_uuid(), repeat(''a'', 32))', 'select identity.close_expired_card_shares(1)',
    'select identity.claim_card_share_emails(''e8-worker-x'',1,60)',
    'select identity.record_card_share_email_outcome(gen_random_uuid(),''e8-worker-x'',''accepted'',null,null)'] loop
    set local role hid_identity_api_runtime;
    perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000001', 'e8-not-system-1');
    if pg_temp.sqlstate_of(answer) not like '42501 A system card-link context is required%' then
      raise exception 'A patient ran %: %', answer, pg_temp.sqlstate_of(answer);
    end if;
    perform pg_temp.as_system('');
    if pg_temp.sqlstate_of(answer) not like '42501 A system card-link context is required%' then
      raise exception 'Without a correlation id %: %', answer, pg_temp.sqlstate_of(answer);
    end if;
    reset role;
  end loop;
end $$;
rollback to savepoint e8_code_limits;

-- 6. View, close and stop.
set local role hid_identity_api_runtime;
do $$
declare answer text;
begin
  perform pg_temp.as_system('e8-close-0001');
  if identity.end_card_share_view('e8730000-0000-4000-8000-000000000003', pg_temp.h('secret:s6b')) <> 'closed'
     or identity.end_card_share_view('e8730000-0000-4000-8000-000000000003', pg_temp.h('secret:s6b')) <> 'closed'
     or identity.end_card_share_view(gen_random_uuid(), pg_temp.h('secret:none')) <> 'closed' then
    raise exception 'Close';
  end if;
  if (select outcome from identity.card_share_view('e8730000-0000-4000-8000-000000000003', pg_temp.h('secret:s6b')))
     <> 'ended' then
    raise exception 'A closed view still answered';
  end if;
  -- B also sends to dami@example.com; the receiver presses "Stop these emails" on A's link.
  if pg_temp.send(2, 'e8520000-0000-4000-8000-000000000009', 'dami@example.com', 'b-dami', 'card', 'e8-idem-b000000009',
       'b-dami') not like 'P0001 CARD_SHARE_CREATE_LIMITED%' then
    raise exception 'B''s 6th link was not limited';
  end if;
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000003', 'e8-end-c2');
  perform identity.end_my_card_share('patient:e8a10000-0000-4000-8000-000000000003',
    'e8f10000-0000-4000-8000-000000000003', 'e8530000-0000-4000-8000-000000000002');
  if pg_temp.send(3, 'e8530000-0000-4000-8000-000000000031', 'dami@example.com', 'c-dami', 'card', 'e8-idem-c000000031',
       'c-dami') not like 'created|%' then
    raise exception 'C''s link to dami';
  end if;
  perform pg_temp.as_system('e8-stop-0001');
  -- A link that still has its address stops that address alone; a mailbox of another shape is refused.
  if identity.stop_card_share_emails('e8510000-0000-4000-8000-000000000006', pg_temp.mailbox('eze@example.com')) <> 'unknown'
     or identity.stop_card_share_emails(gen_random_uuid(), pg_temp.mailbox('dami@example.com')) <> 'unknown'
     or pg_temp.sqlstate_of(format('select identity.stop_card_share_emails(%L, %L)',
          'e8510000-0000-4000-8000-000000000006', pg_temp.h('address:dami@example.com'))) not like '22023%'
     or identity.stop_card_share_emails('e8510000-0000-4000-8000-000000000006', pg_temp.mailbox('dami@example.com')) <> 'blocked'
     or identity.stop_card_share_emails('e8510000-0000-4000-8000-000000000006', pg_temp.mailbox('dami@example.com'))
          <> 'already_blocked' then
    raise exception 'Stop these emails';
  end if;
  answer := pg_temp.send(1, 'e8510000-0000-4000-8000-000000000008', 'dami@example.com', 't8', 'card',
    'e8-idem-0000000008', 'body-8');
  if answer not like 'created|%||false|false' then raise exception 'A blocked address was emailed: %', answer; end if;
end $$;
reset role;
do $$
begin
  if (select string_agg(ended_reason, ',' order by id) from identity.card_shares
       where id in ('e8510000-0000-4000-8000-000000000006', 'e8530000-0000-4000-8000-000000000031'))
     is distinct from 'address_blocked,address_blocked'
     or (select count(*) from notification.inbox_items where notification_code = 'SHARED_CARD_STOPPED') <> 2
     or (select count(*) from identity.card_share_address_blocks where source = 'recipient' and removed_at is null) <> 2 then
    raise exception 'A block did not end every live link to the address and tell each patient';
  end if;
end $$;

-- The owner of a stopped address asks for card emails again (the runbook's step, by hand, as the tables' owner): found
-- by a link's reference, audited without the address; the address may be stopped again. Undone after.
savepoint e8_unblock;
set local session_replication_role = replica;
update identity.card_shares set created_at = created_at - interval '3 days', expires_at = expires_at - interval '3 days'
 where patient_id = 'e8b10000-0000-4000-8000-000000000001';
set local session_replication_role = origin;
do $$
declare
  stopped text := (select reference from identity.card_shares where id = 'e8510000-0000-4000-8000-000000000006');
  other text := (select reference from identity.card_shares where id = 'e8510000-0000-4000-8000-000000000007');
begin
  if pg_temp.sqlstate_of(format('select identity.remove_card_share_address_block(%L)', stopped)) not like '42501%' then
    raise exception 'A block removed without the system context';
  end if;
  perform pg_temp.as_system('e8-unblock-0001');
  if identity.remove_card_share_address_block('ZZZZ-ZZZZ') <> 'unknown'
     or identity.remove_card_share_address_block(other) <> 'not_blocked'
     or identity.remove_card_share_address_block(stopped) <> 'removed'
     or identity.remove_card_share_address_block(stopped) <> 'not_blocked' then
    raise exception 'Removing a block';
  end if;
  if (select string_agg(format('%s/%s/%s', actor_type, outcome, details - 'block'), ',') from audit.events
       where action = 'identity.card-share.address-block.remove' and patient_id is null
         and resource_id = 'e8510000-0000-4000-8000-000000000006') is distinct from 'system/success/{}' then
    raise exception 'A removed block is not audited';
  end if;
  set local role hid_identity_api_runtime;
  if pg_temp.send(1, 'e8570000-0000-4000-8000-000000000001', 'dami@example.com', 'again', 'card', 'e8-idem-again00001',
       'again') <> 'created|e8570000-0000-4000-8000-000000000001||true|false' then
    raise exception 'The address is still stopped';
  end if;
  perform pg_temp.as_system('e8-stop-again1');
  if identity.stop_card_share_emails('e8570000-0000-4000-8000-000000000001', pg_temp.mailbox('dami@example.com')) <> 'blocked' then
    raise exception 'The address cannot be stopped again';
  end if;
  reset role;
end $$;
rollback to savepoint e8_unblock;

-- The patient ends a link; ending it again answers already_ended.
set local role hid_identity_api_runtime;
do $$
declare answer record;
begin
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000001', 'e8-end-0001');
  select * into answer from identity.end_my_card_share('patient:e8a10000-0000-4000-8000-000000000001',
    'e8f10000-0000-4000-8000-000000000001', 'e8510000-0000-4000-8000-000000000007');
  if answer.outcome <> 'ended' or answer.item->>'status' <> 'ended' or answer.item->>'endedReason' <> 'patient_ended'
     or answer.item->>'recipientCiphertext' is not null then
    raise exception 'End: %', answer.item;
  end if;
  select * into answer from identity.end_my_card_share('patient:e8a10000-0000-4000-8000-000000000001',
    'e8f10000-0000-4000-8000-000000000001', 'e8510000-0000-4000-8000-000000000007');
  if answer.outcome <> 'already_ended' then raise exception 'End again: %', answer.outcome; end if;
  if pg_temp.ask('t7', 'e8630000-0000-4000-8000-000000000009', '000000', 'browser-7') <> 'ended|' then
    raise exception 'An ended link issued a code';
  end if;
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000001', 'e8-delivery-0001');
  perform identity.record_my_card_share_delivery('patient:e8a10000-0000-4000-8000-000000000001',
    'e8f10000-0000-4000-8000-000000000001', 'e8510000-0000-4000-8000-000000000008', 'accepted', 'ses', null);
end $$;
reset role;

-- 7. Lifecycle: expiry, retention, emails, account deletion, guards.
set local session_replication_role = replica;
update identity.card_shares set created_at = created_at - interval '25 hours', expires_at = expires_at - interval '25 hours'
 where id = 'e8520000-0000-4000-8000-000000000001';
update identity.card_shares set ended_at = clock_timestamp() - interval '13 months'
 where id = 'e8510000-0000-4000-8000-000000000001';
-- Network data past 30 days, of a view and of a code, and of 29 days.
update identity.card_share_views set created_at = created_at - interval '31 days', expires_at = expires_at - interval '31 days'
 where id = 'e8730000-0000-4000-8000-000000000001';
update identity.card_share_codes set created_at = created_at - interval '31 days', expires_at = expires_at - interval '31 days'
 where id = 'e8630000-0000-4000-8000-000000000001';
update identity.card_share_views set created_at = created_at - interval '29 days', expires_at = expires_at - interval '29 days'
 where id = 'e8730000-0000-4000-8000-000000000002';
update identity.card_share_codes set created_at = created_at - interval '29 days', expires_at = expires_at - interval '29 days'
 where id = 'e8630000-0000-4000-8000-000000000002';
-- Every new link's notice is due: the 30 seconds are over.
update identity.card_share_patient_emails set next_attempt_at = next_attempt_at - interval '30 seconds'
 where kind = 'created' and email_status = 'pending';
set local session_replication_role = origin;
set local role hid_identity_api_runtime;
do $$
declare
  swept jsonb;
  claimed record;
  claimed_count integer := 0;
begin
  if pg_temp.ask('b1', 'e8640000-0000-4000-8000-000000000001', '000000', 'b') <> 'ended|' then
    raise exception 'An expired link issued a code';
  end if;
  if pg_temp.ask('blocked', 'e8640000-0000-4000-8000-000000000002', '000000', 'b') <> 'ended|' then
    raise exception 'A link that was not emailed issued a code';
  end if;
  perform pg_temp.as_system('e8-sweep-0001');
  swept := identity.close_expired_card_shares(100);
  if (swept->>'anonymised')::integer < 1 or (swept->>'networksErased')::integer < 1 then
    raise exception 'Retention: %', swept;
  end if;
  for claimed in select * from identity.claim_card_share_emails('e8-worker-1', 50, 60) loop
    claimed_count := claimed_count + 1;
    insert into e8_claims values (claimed.kind, claimed.reference, claimed.link_emailed);
    if claimed.recipient <> 'e8.ada@example.invalid' and claimed.recipient <> 'e8.bola@example.invalid'
       and claimed.recipient <> 'e8.chi@example.invalid' then
      raise exception 'An email went to %', claimed.recipient;
    end if;
    if claimed.kind = 'created' then
      perform identity.record_card_share_email_outcome(claimed.email_id, 'e8-worker-1', 'unknown', 'ses', 'timeout');
    else
      perform identity.record_card_share_email_outcome(claimed.email_id, 'e8-worker-1', 'accepted', 'ses', null);
    end if;
  end loop;
  if claimed_count = 0 then raise exception 'No patient email was claimed'; end if;
  if exists (select 1 from identity.claim_card_share_emails('e8-worker-2', 50, 60)) then
    raise exception 'A retry was claimed before its time';
  end if;
end $$;
reset role;
do $$
begin
  if (select (recipient_hmac, recipient_hint, anonymised_at is not null) from identity.card_shares
        where id = 'e8510000-0000-4000-8000-000000000001') is distinct from (null::char(64), null::text, true)
     -- Nothing made from the address and the label is left, not even the digest of the request.
     or (select request_hmac from identity.card_shares where id = 'e8510000-0000-4000-8000-000000000001')
          is distinct from encode(sha256(uuid_send('e8510000-0000-4000-8000-000000000001'::uuid)), 'hex')
     or (select request_hmac from identity.card_shares where id = 'e8510000-0000-4000-8000-000000000002')
          is distinct from pg_temp.h('body-2')
     or (select network_hmac from identity.card_share_views where id = 'e8730000-0000-4000-8000-000000000001') is not null
     or (select network_hmac from identity.card_share_codes where id = 'e8630000-0000-4000-8000-000000000001') is not null
     or (select network_hmac from identity.card_share_views where id = 'e8730000-0000-4000-8000-000000000002')
          is distinct from pg_temp.h('net:1')
     or (select network_hmac from identity.card_share_codes where id = 'e8630000-0000-4000-8000-000000000002')
          is distinct from pg_temp.h('net:1')
     or (select ended_reason from identity.card_shares where id = 'e8520000-0000-4000-8000-000000000001') <> 'expired'
     or exists (select 1 from identity.card_share_patient_emails where kind = 'opened' and email_status <> 'delivered')
     or not exists (select 1 from identity.card_share_patient_emails where kind = 'created' and email_status = 'pending'
                     and attempt_count = 1 and next_attempt_at > clock_timestamp()) then
    raise exception 'The sweeper or the email outcomes';
  end if;
  -- E8 says whether the link was emailed (F6): links 4 and 5 were not, link 2 was.
  if (select string_agg(format('%s=%s', share.id, claim.link_emailed), ',' order by share.id)
        from e8_claims claim join identity.card_shares share on share.reference = claim.reference
       where claim.kind = 'created' and share.id in ('e8510000-0000-4000-8000-000000000002',
         'e8510000-0000-4000-8000-000000000004', 'e8510000-0000-4000-8000-000000000005'))
     is distinct from 'e8510000-0000-4000-8000-000000000002=t,e8510000-0000-4000-8000-000000000004=f,'
       || 'e8510000-0000-4000-8000-000000000005=f' then
    raise exception 'E8 does not say whether the link was emailed: %', (select string_agg(format('%s', claim), ',') from e8_claims claim);
  end if;
  -- Retention reaches the inbox (F4): an anonymised link's notices keep no hint; a kept one keeps it.
  if exists (select 1 from notification.inbox_items item join identity.card_shares share on share.id = item.resource_id
              where item.resource_type = 'card-share' and share.anonymised_at is not null and item.metadata ? 'recipientHint')
     or not exists (select 1 from notification.inbox_items item
                     where item.resource_id = 'e8510000-0000-4000-8000-000000000001' and item.resource_type = 'card-share')
     or (select string_agg(distinct metadata->>'recipientHint', ',') from notification.inbox_items
          where resource_id = 'e8510000-0000-4000-8000-000000000006') is distinct from 'd•••@example.com' then
    raise exception 'A notice of an anonymised link kept its hint';
  end if;
end $$;

-- Account deletion (0096's completion sets the status): C's links end and are anonymised at once. One is open, and one
-- has a live code.
set local role hid_identity_api_runtime;
do $$
begin
  if pg_temp.ask('c4', 'e8670000-0000-4000-8000-000000000004', '464646', 'browser-c4') <> 'issued|'
     or pg_temp.open('c4', '464646', 'browser-c4', 'e8770000-0000-4000-8000-000000000004', 'c4') not like 'opened|%'
     or pg_temp.ask('c5', 'e8670000-0000-4000-8000-000000000005', '474747', 'browser-c5') <> 'issued|' then
    raise exception 'C''s open card and live code';
  end if;
end $$;
reset role;
update auth.accounts set status = 'deleted' where id = 'e8a10000-0000-4000-8000-000000000003';
do $$
begin
  if exists (select 1 from identity.card_shares where patient_id = 'e8b10000-0000-4000-8000-000000000003'
              and (ended_at is null or recipient_hmac is not null or recipient_hint is not null
                or recipient_ciphertext is not null or request_hmac <> encode(sha256(uuid_send(id)), 'hex')))
     or exists (select 1 from identity.card_share_codes code join identity.card_shares share on share.id = code.share_id
                 where share.patient_id = 'e8b10000-0000-4000-8000-000000000003' and code.network_hmac is not null)
     or exists (select 1 from identity.card_share_views opened join identity.card_shares share on share.id = opened.share_id
                 where share.patient_id = 'e8b10000-0000-4000-8000-000000000003' and opened.network_hmac is not null)
     or (select ended_reason from identity.card_share_views where id = 'e8770000-0000-4000-8000-000000000004')
          is distinct from 'share_ended'
     or (select invalidated_reason from identity.card_share_codes where id = 'e8670000-0000-4000-8000-000000000005')
          is distinct from 'share_ended'
     or (select count(*) from identity.card_shares where patient_id = 'e8b10000-0000-4000-8000-000000000003'
           and ended_reason = 'account_deleted') <> 19
     or exists (select 1 from identity.card_share_patient_emails where patient_id = 'e8b10000-0000-4000-8000-000000000003'
                 and email_status = 'pending')
     or (select count(*) from audit.events where action = 'identity.card-share.anonymise'
           and patient_id = 'e8b10000-0000-4000-8000-000000000003') <> 1 then
    raise exception 'Account deletion left a link or an address behind';
  end if;
  -- Nothing links the deleted patient to a receiver's address, in the inbox either (F4).
  if exists (select 1 from notification.inbox_items where patient_id = 'e8b10000-0000-4000-8000-000000000003'
              and resource_type = 'card-share' and metadata ? 'recipientHint')
     or not exists (select 1 from notification.inbox_items where patient_id = 'e8b10000-0000-4000-8000-000000000003'
                     and notification_code = 'SHARED_CARD_STOPPED') then
    raise exception 'The deleted patient''s notices kept a hint';
  end if;
  if identity.card_share_patient_state('e8b10000-0000-4000-8000-000000000003') <> 'account_deleted'
     or identity.card_share_patient_state('e8b10000-0000-4000-8000-000000000001') <> 'active' then
    raise exception 'The patient state';
  end if;
end $$;

-- "Stop these emails" from an old email still works once the link's data is erased, by the login's deletion (C's link to
-- c4@example.com) and by the 12 months (link 1, to kemi.doctor@example.com): the stop link itself brings the mailbox.
-- Undone after.
savepoint e8_old_stop;
set local session_replication_role = replica;
update identity.card_shares set created_at = created_at - interval '3 days', expires_at = expires_at - interval '3 days'
 where patient_id = 'e8b10000-0000-4000-8000-000000000001' and anonymised_at is null;
set local session_replication_role = origin;
set local role hid_identity_api_runtime;
do $$
begin
  if pg_temp.send(1, 'e8580000-0000-4000-8000-000000000001', 'c4@example.com', 'n1', 'card', 'e8-idem-oldstop001', 'n1')
       not like 'created|%||true|false' then
    raise exception 'A link before the stop';
  end if;
  perform pg_temp.as_system('e8-old-stop-01');
  if identity.stop_card_share_emails('e8530000-0000-4000-8000-000000000004', pg_temp.mailbox('c4@example.com')) <> 'blocked'
     or identity.stop_card_share_emails('e8510000-0000-4000-8000-000000000001', pg_temp.mailbox('kemi.doctor@example.com'))
          <> 'blocked' then
    raise exception 'A stop link whose own link is anonymised';
  end if;
  if pg_temp.send(1, 'e8580000-0000-4000-8000-000000000002', 'c4@example.com', 'n2', 'card', 'e8-idem-oldstop002', 'n2')
       not like 'created|%||false|false'
     or pg_temp.send(1, 'e8580000-0000-4000-8000-000000000003', 'kemi.doctor@example.com', 'n3', 'card',
          'e8-idem-oldstop003', 'n3') not like 'created|%||false|false' then
    raise exception 'A mailbox stopped by an old email was emailed again';
  end if;
end $$;
reset role;
do $$
begin
  if (select ended_reason from identity.card_shares where id = 'e8580000-0000-4000-8000-000000000001')
     is distinct from 'address_blocked' then
    raise exception 'An old email''s stop left another patient''s link to the mailbox open';
  end if;
end $$;
rollback to savepoint e8_old_stop;

-- Guards: each protected column alone, tried by the tables' owner, is refused by the guard itself (its own words).
do $$
declare
  tried record;
  answer text;
begin
  update identity.card_share_address_blocks set removed_at = clock_timestamp()
   where mailbox_hmac = pg_temp.mailbox('blocked@example.com');
  for tried in select * from (values
      ('card_shares', 'e8510000-0000-4000-8000-000000000008', 'A card link''s identity fields never change', array[
        'id = gen_random_uuid()', 'patient_id = ''e8b10000-0000-4000-8000-000000000002''', 'reference = ''ZZZZ-ZZZZ''',
        'scope = ''card_and_records''', 'duration_preset = ''7d''', 'consent_version = ''card-share-v9''',
        'token_hmac = repeat(''0'', 64)', 'created_at = created_at - interval ''1 minute''',
        'expires_at = expires_at + interval ''1 day''', 'idempotency_key = ''e8-idem-changed-01''',
        'request_hmac = repeat(''0'', 64)', 'request_hmac = encode(sha256(uuid_send(id)), ''hex'')']),
      ('card_shares', 'e8510000-0000-4000-8000-000000000001', 'A card link''s identity fields never change', array[
        'request_hmac = repeat(''0'', 64)']),
      ('card_share_codes', 'e8620000-0000-4000-8000-000000000002', 'A card link code changes only forward', array[
        'id = gen_random_uuid()', 'share_id = ''e8510000-0000-4000-8000-000000000006''', 'verifier_hmac = repeat(''0'', 64)',
        'key_version = ''other-v1''', 'requester_sha256 = repeat(''0'', 64)', 'network_hmac = repeat(''0'', 64)',
        'created_at = created_at - interval ''1 minute''', 'expires_at = expires_at - interval ''1 minute''',
        'max_attempts = 6', 'failed_attempts = 0', 'invalidated_at = clock_timestamp()',
        'invalidated_at = null, invalidated_reason = null', 'invalidated_reason = ''resend''']),
      ('card_share_views', 'e8730000-0000-4000-8000-000000000001', 'A card link view only ends', array[
        'id = gen_random_uuid()', 'share_id = ''e8510000-0000-4000-8000-000000000007''',
        'code_id = ''e8630000-0000-4000-8000-000000000002''', 'secret_sha256 = repeat(''0'', 64)',
        'network_hmac = repeat(''0'', 64)', 'created_at = created_at - interval ''1 minute''',
        'expires_at = expires_at + interval ''1 minute''', 'ended_at = null, ended_reason = null',
        'ended_at = clock_timestamp()', 'ended_reason = ''closed''']),
      ('card_share_address_blocks', (select id::text from identity.card_share_address_blocks
           where mailbox_hmac = pg_temp.mailbox('dami@example.com')), 'An address block is only removed', array[
        'id = gen_random_uuid()', 'mailbox_hmac = repeat(''0'', 32)', 'source = ''support''',
        'created_at = created_at - interval ''1 minute''']),
      ('card_share_address_blocks', (select id::text from identity.card_share_address_blocks
           where mailbox_hmac = pg_temp.mailbox('blocked@example.com')), 'An address block is only removed', array[
        'removed_at = null', 'removed_at = removed_at + interval ''1 minute''']))
         listed(table_name, row_id, words, changes)
  loop
    if tried.row_id is null then raise exception 'No row of % to try', tried.table_name; end if;
    foreach answer in array tried.changes loop
      if pg_temp.sqlstate_of(format('update identity.%I set %s where id = %L', tried.table_name, answer, tried.row_id))
           is distinct from '55000 ' || tried.words then
        raise exception 'Not refused by the guard: % of %: %', answer, tried.table_name,
          pg_temp.sqlstate_of(format('update identity.%I set %s where id = %L', tried.table_name, answer, tried.row_id));
      end if;
    end loop;
  end loop;
  -- Anonymised without losing the request's digest: the table refuses it.
  if pg_temp.sqlstate_of('update identity.card_shares set recipient_hmac = null, recipient_hint = null, '
       || 'anonymised_at = clock_timestamp() where id = ''e8510000-0000-4000-8000-000000000007''') not like '23514%' then
    raise exception 'A link anonymised with its request''s digest';
  end if;
end $$;
do $$
declare answer text;
begin
  foreach answer in array array[
    'update identity.card_shares set reference = ''ZZZZ-ZZZZ'' where id = ''e8510000-0000-4000-8000-000000000008''',
    'update identity.card_shares set scope = ''card_and_records'' where id = ''e8510000-0000-4000-8000-000000000008''',
    'update identity.card_shares set expires_at = expires_at + interval ''1 day'' where id = ''e8510000-0000-4000-8000-000000000008''',
    'update identity.card_shares set ended_at = null, ended_reason = null where id = ''e8510000-0000-4000-8000-000000000007''',
    'update identity.card_shares set open_count = 0 where id = ''e8510000-0000-4000-8000-000000000006''',
    'update identity.card_shares set recipient_hint = ''x•••@example.org'' where id = ''e8510000-0000-4000-8000-000000000008''',
    'update identity.card_shares set recipient_hmac = null where id = ''e8520000-0000-4000-8000-000000000002''',
    'update identity.card_share_codes set failed_attempts = 0 where id = ''e8620000-0000-4000-8000-000000000002''',
    'update identity.card_share_views set ended_at = null, ended_reason = null where id = ''e8730000-0000-4000-8000-000000000001''',
    'delete from identity.card_shares where id = ''e8510000-0000-4000-8000-000000000007''',
    'delete from identity.card_share_codes where id = ''e8620000-0000-4000-8000-000000000002''',
    'delete from identity.card_share_views where id = ''e8730000-0000-4000-8000-000000000001''',
    'delete from identity.card_share_address_blocks',
    'delete from identity.card_share_patient_emails',
    'truncate identity.card_share_views'] loop
    if pg_temp.sqlstate_of(answer) not like '55000%' and pg_temp.sqlstate_of(answer) not like '23514%' then
      raise exception 'Allowed: % (%)', answer, pg_temp.sqlstate_of(answer);
    end if;
  end loop;
end $$;

-- 8. Audit and Activity.
do $$
declare
  logged jsonb;
  bad text;
begin
  select string_agg(event.action, ', ') into bad from audit.events event
   where (event.resource_type = 'card-share' or event.action like 'identity.card-share%' or event.action like 'ehr.card-share%')
     and (event.details::text ~ '@|•••' or event.details::text like '%' || pg_temp.h('token:t6') || '%'
       or event.details::text ~ '444444|123456|654321|999999|777777' or event.resource_id ~ '@');
  if bad is not null then raise exception 'An audit row holds an address, hint, code or token: %', bad; end if;
  if (select count(*) from audit.events where action like 'identity.card-share%') < 10 then
    raise exception 'Too few card-link audit rows';
  end if;
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000001', 'e8-log-0001');
  logged := identity.patient_self_access_log('patient:e8a10000-0000-4000-8000-000000000001',
    'e8f10000-0000-4000-8000-000000000001', 100, null, null);
  if (select count(*) from jsonb_array_elements(logged->'events') entry
       where entry->>'action' = 'card_opened' and entry->>'actorKind' = 'card_recipient') <> 5
     or (select string_agg(distinct entry->>'actorName', ',') from jsonb_array_elements(logged->'events') entry
          where entry->>'action' = 'card_opened') is distinct from 'd•••@example.com,e•••@example.com'
     or not exists (select 1 from jsonb_array_elements(logged->'events') entry
                     where entry->>'action' = 'card_shared' and entry->>'actorKind' = 'patient')
     or not exists (select 1 from jsonb_array_elements(logged->'events') entry
                     where entry->>'action' = 'card_ended' and entry->>'actorKind' = 'patient'
                       and entry->>'actorName' = 'e•••@example.com')
     or exists (select 1 from jsonb_array_elements(logged->'events') entry where entry ? 'share') then
    raise exception 'Activity: %', logged;
  end if;
  -- Every ending, with its reason (F5): the patient's own (ended, replaced) and the system's (a second lock,
  -- the address asked to stop); a link that was not emailed reads card_shared with reason not_sent.
  if (select string_agg(format('%s/%s/%s', entry->>'reason', entry->>'actorKind', entry->>'actorName'), ','
            order by entry->>'reason')
        from jsonb_array_elements(logged->'events') entry where entry->>'action' = 'card_ended')
     is distinct from 'address_blocked/system/d•••@example.com,patient_ended/patient/e•••@example.com,'
       || 'replaced/patient/,too_many_wrong_codes/system/k•••@example.com' then
    raise exception 'Activity endings: %', logged;
  end if;
  if (select count(*) from jsonb_array_elements(logged->'events') entry
       where entry->>'action' = 'card_shared' and entry->>'reason' = 'not_sent') <> 3
     or exists (select 1 from jsonb_array_elements(logged->'events') entry
                 where entry->>'action' not in ('card_ended', 'card_shared') and entry ? 'reason') then
    raise exception 'Activity reasons: %', logged;
  end if;
  -- An expiry is the system's ending (B's link b1).
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000002', 'e8-log-0002');
  logged := identity.patient_self_access_log('patient:e8a10000-0000-4000-8000-000000000002',
    'e8f10000-0000-4000-8000-000000000002', 100, null, null);
  if (select string_agg(format('%s/%s/%s', entry->>'reason', entry->>'actorKind', entry->>'actorName'), ',')
        from jsonb_array_elements(logged->'events') entry where entry->>'action' = 'card_ended')
     is distinct from 'expired/system/b•••@example.com' then
    raise exception 'Activity of an expiry: %', logged;
  end if;
end $$;

-- 9. What the replaced access log keeps, and 0180's marks: audit rows for patient B as identity-api and lab-api
-- write them, newest last.
do $$
declare
  logged jsonb;
begin
  insert into audit.events (occurred_at, correlation_id, actor_type, actor_subject, actor_account_id, actor_membership_id,
    organization_id, facility_id, patient_id, action, resource_type, resource_id, outcome, provenance, source_system, details)
  select clock_timestamp() - (100 - 20 * item.at_step) * interval '1 minute', 'e8-marks-0001', item.actor_type,
         case when item.actor_type = 'staff' then 'staff:e8-doctor' end,
         case when item.actor_type = 'staff' then 'e8a10000-0000-4000-8000-000000000006'::uuid end,
         case when item.actor_type = 'staff' then 'e8d30000-0000-4000-8000-000000000001'::uuid end,
         'e8d10000-0000-4000-8000-000000000001', 'e8d10000-0000-4000-8000-000000000002',
         'e8b10000-0000-4000-8000-000000000002', item.action, 'lab-result', 'e8980000-0000-4000-8000-000000000001',
         item.outcome, item.provenance, 'e8-marks', item.details::jsonb
    from (values
      (0.0, 'staff', 'identity.patient-merge.approve', 'success', 'application', '{"record": "target", "replayed": false}'),
      (0.1, 'staff', 'identity.patient-merge.approve', 'success', 'application', '{"record": "target", "replayed": true}'),
      (0.2, 'staff', 'identity.patient-merge.approve', 'success', 'application', '{"record": "source", "replayed": false}'),
      (0.3, 'staff', 'identity.patient-merge.undo', 'success', 'application', '{"record": "target", "replayed": false}'),
      (1.0, 'staff', 'lab.result.discussion.list', 'success', 'application', '{"results": 2}'),
      (1.1, 'staff', 'lab.result.discussion.list', 'denied', 'application', '{}'),
      (2.0, 'staff', 'lab.result.discussion.record', 'success', 'application',
       '{"resultVersion": 2, "eventNo": 1, "replayed": false, "finishedVisit": true}'),
      (2.1, 'staff', 'lab.result.discussion.record', 'success', 'application',
       '{"resultVersion": 2, "eventNo": 1, "replayed": true, "finishedVisit": true}'),
      (2.2, 'staff', 'lab.result.discussion.record', 'failure', 'application', '{"resultVersion": 2, "replayed": false}'),
      (2.3, 'staff', 'api.lab.result.discussion.record.request', 'success', 'application', '{"replayed": false}'),
      (3.0, 'staff', 'lab.result.discussion.withdraw', 'success', 'application',
       '{"resultVersion": 2, "eventNo": 2, "replayed": false, "reasonCode": "wrong_patient"}'),
      (3.1, 'staff', 'lab.result.discussion.withdraw', 'success', 'application',
       '{"resultVersion": 2, "eventNo": 2, "replayed": true, "reasonCode": "wrong_patient"}'),
      (3.2, 'system', 'lab.result.discussion.withdraw', 'success', 'system', '{"replayed": false, "reasonCode": "other"}'),
      (3.3, 'system', 'lab.result.discussion.withdraw', 'success', 'application', '{"replayed": false}'),
      (3.4, 'patient', 'lab.result.discussion.record', 'success', 'application', '{"replayed": false}'),
      (4.0, 'staff', 'lab.result.verify', 'success', 'application', '{"selfCheck": true}'))
      item(at_step, actor_type, action, outcome, provenance, details);
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000002', 'e8-marks-0002');
  logged := identity.patient_self_access_log('patient:e8a10000-0000-4000-8000-000000000002',
    'e8f10000-0000-4000-8000-000000000002', 100, null, null);
  if (select string_agg(concat_ws('/', entry->>'action', entry->>'actorKind', entry->>'actorName', entry->>'facilityName'), ', '
            order by ordinality)
        from jsonb_array_elements(logged->'events') with ordinality item(entry, ordinality)
       where entry->>'facilityName' is not null)
     is distinct from 'changed/clinician/Cardlink Doctor/Cardlink Test Hospital, '
       || 'result_discussion_withdrawn/clinician/Cardlink Doctor/Cardlink Test Hospital, '
       || 'result_discussed/clinician/Cardlink Doctor/Cardlink Test Hospital, '
       || 'viewed/clinician/Cardlink Doctor/Cardlink Test Hospital, '
       || 'records_merge_undone/clinician/Cardlink Doctor/Cardlink Test Hospital, '
       || 'records_merged_in/clinician/Cardlink Doctor/Cardlink Test Hospital'
     or exists (select 1 from jsonb_array_elements(logged->'events') entry
                 where entry->>'action' like 'result\_%' and (entry ? 'reason' or entry ? 'share'))
     or logged::text ~ 'wrong_patient|e8980000|resultVersion' then
    raise exception 'Merges, marks and a self-check in the Activity: %', logged;
  end if;
end $$;

-- 10. What whoever holds a link can repeat never uses up a page. B has 150 more entries, each view by the hospital half
-- an hour after the one before. Then come 2,100 rows of B's links, all newer and all of one kind, more than the 2,000 a
-- page reads: the page is full, and the same as before them, and so is the next one. Each kind is tried alone and undone
-- before the next, so a kind that counts empties the page and none hides behind another.
create function pg_temp.activity_pages() returns jsonb language sql volatile as $$
  with recursive pages(no, answer) as (
    select 1, identity.patient_self_access_log('patient:e8a10000-0000-4000-8000-000000000002',
      'e8f10000-0000-4000-8000-000000000002', 100, null, null)
    union all
    select no + 1, identity.patient_self_access_log('patient:e8a10000-0000-4000-8000-000000000002',
        'e8f10000-0000-4000-8000-000000000002', 100, (answer->'next'->>'occurredAt')::timestamptz,
        (answer->'next'->>'sequenceId')::bigint)
      from pages where no < 2)
  select jsonb_agg(answer order by no) from pages;
$$;
do $$
declare
  pages_before jsonb;
  pages_after jsonb;
  kind record;
  told text;
begin
  insert into audit.events (occurred_at, correlation_id, actor_type, actor_subject, actor_account_id, actor_membership_id,
    organization_id, facility_id, patient_id, action, resource_type, resource_id, outcome, provenance, source_system, details)
  select clock_timestamp() - n * interval '30 minutes', 'e8-page-0001', 'staff', 'staff:e8-doctor',
         'e8a10000-0000-4000-8000-000000000006', 'e8d30000-0000-4000-8000-000000000001',
         'e8d10000-0000-4000-8000-000000000001', 'e8d10000-0000-4000-8000-000000000002',
         'e8b10000-0000-4000-8000-000000000002', 'ehr.encounter.read', 'encounter', null, 'success', 'application',
         'ehr-api', '{}'::jsonb
    from generate_series(5, 154) n;
  perform pg_temp.as_patient('patient:e8a10000-0000-4000-8000-000000000002', 'e8-page-0002');
  pages_before := pg_temp.activity_pages();
  if jsonb_array_length(pages_before->0->'events') <> 100 or pages_before->0->'next' = 'null'::jsonb
     or jsonb_array_length(pages_before->1->'events') < 50 then
    raise exception 'The pages before the rows of the links: %, %', jsonb_array_length(pages_before->0->'events'),
      jsonb_array_length(pages_before->1->'events');
  end if;
  -- written: the commands wrote such a row above, so its words here are the ones they use.
  for kind in select * from (values
      ('identity.card-share.open.refused', 'denied', 'system', 'identity-api', true),
      ('identity.card-share.code.issue', 'denied', 'system', 'identity-api', true),
      ('identity.card-share.delivery', 'failure', 'patient', 'identity-api', false),
      ('identity.card-share.create', 'denied', 'patient', 'identity-api', false),
      ('ehr.card-share.records.read', 'success', 'system', 'ehr-api', true))
      as kinds(action, outcome, actor_type, source_system, written) loop
    if kind.written and not exists (select 1 from audit.events event
         where event.action = kind.action and event.outcome = kind.outcome and event.actor_type = kind.actor_type
           and event.source_system = kind.source_system and event.provenance = 'application'
           and event.resource_type = 'card-share' and event.patient_id is not null) then
      raise exception 'No command wrote % % above', kind.action, kind.outcome;
    end if;
    begin
      insert into audit.events (correlation_id, actor_type, patient_id, action, resource_type, resource_id, outcome,
        provenance, source_system)
      select 'e8-page-0003', kind.actor_type, 'e8b10000-0000-4000-8000-000000000002', kind.action, 'card-share',
             'e8520000-0000-4000-8000-000000000002', kind.outcome, 'application', kind.source_system
        from generate_series(1, 2100);
      pages_after := pg_temp.activity_pages();
      raise exception using errcode = 'P0003', message = case when pages_after = pages_before then 'same' else
        format('%s and %s entries, next %s', jsonb_array_length(pages_after->0->'events'),
          jsonb_array_length(pages_after->1->'events'), pages_after->0->'next') end;
    exception when sqlstate 'P0003' then told := sqlerrm;
    end;
    if told is distinct from 'same' then
      raise exception '2,100 rows % % changed the Activity: %', kind.action, kind.outcome, told;
    end if;
  end loop;
end $$;

rollback;

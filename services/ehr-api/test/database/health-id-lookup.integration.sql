-- Identity opens a patient by Health ID (PostgresIdentityProvider.lookupExactHid) without asking the row rules about every
-- patient. For a receptionist, a doctor and a laboratory member, one of whom has a patient's consent, the suite compares:
--   what the lookup finds = what the form before it found, for every patient here, in capitals and in small letters;
--   how often identity.has_active_consent_grant runs: once or twice for a lookup, whatever the number of patients.
-- Run as Identity's runtime role with the settings its transactions make. Fictional people only, rolled back.
\set ON_ERROR_STOP on
begin;

-- The lookup relies on it: every Health ID is stored in capitals.
do $$
begin
  if not exists (select 1 from pg_constraint where conrelid = 'identity.patients'::regclass and conname = 'patients_hid_code_check'
                    and convalidated and pg_get_constraintdef(oid) = 'CHECK ((hid_code ~ ''^HID-[A-HJ-NP-Z2-9]{6,32}$''::text))') then
    raise exception 'A Health ID may be stored in small letters: the lookup by Health ID would miss it';
  end if;
end $$;

set local session_replication_role = replica;
insert into identity.organizations (id, name, slug) values ('a5191000-0000-4000-8000-000000000001', 'Lookup Test Group', 'lookup-test-group');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
values ('a5191000-0000-4000-8000-000000000011', 'a5191000-0000-4000-8000-000000000001', 'Lookup Clinic', 'LOOKUP-1', 'Africa/Lagos', true, 'verified');
create temporary table lookup_members (n integer primary key, role_code text) on commit drop;
insert into lookup_members values (1, 'receptionist'), (2, 'doctor'), (3, 'lab');
insert into auth.accounts (id, subject, email, display_name, status)
select ('a5191100-0000-4000-8000-00000000000' || n)::uuid, 'synthetic:lookup-member-' || n, 'lookup-member-' || n || '@example.invalid',
  'Lookup Member ' || n, 'active' from lookup_members;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select ('a5191200-0000-4000-8000-00000000000' || n)::uuid, ('a5191100-0000-4000-8000-00000000000' || n)::uuid, 'Lookup Member ' || n,
  'lookup-member-' || n || '@example.invalid', 'verified', role_code from lookup_members;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id, membership_role, app_role,
  is_primary, active)
select ('a5191300-0000-4000-8000-00000000000' || n)::uuid, ('a5191200-0000-4000-8000-00000000000' || n)::uuid,
  ('a5191100-0000-4000-8000-00000000000' || n)::uuid, 'a5191000-0000-4000-8000-000000000001',
  'a5191000-0000-4000-8000-000000000011', role_code, role_code, true, true from lookup_members;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), ('a5191100-0000-4000-8000-00000000000' || n)::uuid, role_code, 'facility',
  ('a5191300-0000-4000-8000-00000000000' || n)::uuid, 'a5191000-0000-4000-8000-000000000011', 'Synthetic lookup suite role'
  from lookup_members;
-- Forty patients, the last of them not active. The laboratory member has the consent of number 7.
insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system)
select ('a5191400-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
  'HID-LKUP' || translate(lpad(n::text, 2, '0'), '0123456789', 'ABCDEFGHJK'), 'Lookup', 'Patient ' || n, 'Lookup Patient ' || n,
  '1980-01-01'::date + n, 'female', case when n = 40 then 'inactive' else 'active' end, 'hid-desk-registration'
  from generate_series(1, 40) n;
insert into identity.consent_grants (id, patient_id, staff_id, account_id, membership_id, facility_id, purpose_of_use, scope,
  status, reason, starts_at, expires_at, break_glass)
values (gen_random_uuid(), 'a5191400-0000-4000-8000-000000000007', 'a5191200-0000-4000-8000-000000000003',
  'a5191100-0000-4000-8000-000000000003', 'a5191300-0000-4000-8000-000000000003', 'a5191000-0000-4000-8000-000000000011',
  'direct-care', 'read_records', 'active', 'Synthetic lookup suite consent', clock_timestamp() - interval '1 minute', clock_timestamp() + interval '1 hour', false);
set local session_replication_role = origin;

create temporary table lookup_seen (n integer, form text, typed text, patient_id uuid, asked bigint) on commit drop;
grant insert on lookup_seen to hid_identity_api_runtime;
create function pg_temp.asked() returns bigint language sql volatile as $f$
  select coalesce(sum(calls), 0)::bigint from pg_stat_xact_user_functions
   where schemaname = 'identity' and funcname = 'has_active_consent_grant' $f$;
grant execute on function pg_temp.asked() to hid_identity_api_runtime;
set local track_functions = 'all';

do $$
declare
  member record; patient record; written text; found_id uuid; before bigint;
begin
  for member in select n from lookup_members order by n loop
    perform set_config('app.actor_subject', 'synthetic:lookup-member-' || member.n, true),
      set_config('app.membership_id', 'a5191300-0000-4000-8000-00000000000' || member.n, true),
      set_config('app.facility_id', 'a5191000-0000-4000-8000-000000000011', true),
      set_config('app.correlation_id', 'lookup-suite-correlation-' || member.n, true),
      set_config('app.purpose_of_use', 'direct-care', true);
    for patient in select hid_code from identity.patients where source_system = 'hid-desk-registration' and hid_code like 'HID-LKUP%'
                   union all select 'HID-LKUPZZ' loop
      foreach written in array array[patient.hid_code, lower(patient.hid_code)] loop
        set local role hid_identity_api_runtime;
        before := pg_temp.asked();
        select patient_row.id into found_id from identity.patients patient_row
         where patient_row.hid_code = upper(written) and patient_row.status = 'active' limit 1;
        insert into lookup_seen values (member.n, 'now', written, found_id, pg_temp.asked() - before);
        before := pg_temp.asked();
        select patient_row.id into found_id from identity.patients patient_row
         where upper(patient_row.hid_code) = upper(written) and patient_row.status = 'active' limit 1;
        insert into lookup_seen values (member.n, 'before', written, found_id, pg_temp.asked() - before);
        reset role;
      end loop;
    end loop;
  end loop;
end $$;

do $$
declare told text;
begin
  select string_agg(format('member %s, %s: %s now, %s before', now_.n, now_.typed, now_.patient_id, before_.patient_id), '; ') into told
    from lookup_seen now_ join lookup_seen before_ using (n, typed)
   where now_.form = 'now' and before_.form = 'before' and now_.patient_id is distinct from before_.patient_id;
  if told is not null then raise exception 'The lookup by Health ID finds another patient than before: %', told; end if;
  -- The receptionist and the doctor may register, so they find the 39 active ones; the laboratory member finds number 7 alone.
  select string_agg(n || ':' || total, ',' order by n) into told
    from (select n, count(lookup_seen.patient_id) as total from lookup_seen where form = 'now' group by n) counted;
  if told <> '1:78,2:78,3:2' then raise exception 'The lookup by Health ID finds %, not 1:78,2:78,3:2', told; end if;
  if (select max(asked) from lookup_seen where form = 'now') > 2 then
    raise exception 'A lookup by Health ID asks the consent rule % times: once for each patient again',
      (select max(asked) from lookup_seen where form = 'now');
  end if;
  -- The suite can tell: the form before asked about nearly every patient.
  if (select max(asked) from lookup_seen where form = 'before') < 39 then
    raise exception 'The suite does not see how often the consent rule is asked';
  end if;
  raise notice 'lookup by Health ID: % lookups, the consent rule asked % times at most (before: %)',
    (select count(*) from lookup_seen where form = 'now'), (select max(asked) from lookup_seen where form = 'now'),
    (select max(asked) from lookup_seen where form = 'before');
end $$;
rollback;

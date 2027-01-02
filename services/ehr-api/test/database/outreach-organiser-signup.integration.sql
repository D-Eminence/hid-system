\set ON_ERROR_STOP on
-- Outreach organisers (0115): public sign-up, the signed-in "Start an
-- outreach group", the role fence, campaigns going Active with no Health ID
-- check (owner decision "Q38 no check", 2026-11-11), consent, outreach
-- invitations, suspension and support's campaign rescue.
-- Rollback-only. Fictional people, groups and places only.
--
-- A registration's consent is checked at commit (a deferred constraint
-- trigger); cases fire it early with SET CONSTRAINTS ... IMMEDIATE and set it
-- back to deferred.
--
-- Fixtures are inserted with session_replication_role = replica. Every case
-- then runs, with every trigger and RLS policy, as the production runtime
-- role that would run it (hid_identity_api_runtime for Identity's commands,
-- hid_outreach_api_runtime for outreach-api's writes) under the session that
-- service sets, or, for the fence, as the owner of auth.account_roles (on a
-- production-shaped database the NOSUPERUSER NOBYPASSRLS migration login), so
-- that not even the owner can write a forbidden role. Each case records its
-- outcome ('ok', a row count, the rows a query answered, or the SQLSTATE and
-- message raised) and the suite fails at the end listing every case whose
-- outcome differs.
begin;

-- 1. The objects as 0115 makes them.
do $$
begin
  if to_regclass('identity.outreach_organisations') is null
     or not exists (select 1 from pg_trigger where tgname = 'account_roles_outreach_fence' and tgenabled = 'O')
     or (select count(*) from pg_trigger where tgname = 'outreach_organiser_tenant_rules' and tgenabled = 'O') <> 4
     or not exists (select 1 from auth.roles where code = 'outreach_organiser')
     or exists (select 1 from auth.role_permissions where role_code in ('outreach_organiser', 'outreach_volunteer')
                 and permission_code not like 'outreach.%') then
    raise exception 'the outreach organiser objects are not as 0115 makes them';
  end if;
end $$;

-- The control functions' owner may not bypass row-level security (production):
-- lift FORCE on the control table for this transaction, as the other control
-- suites do.
do $$
begin
  if not (select role_row.rolsuper or role_row.rolbypassrls from pg_proc proc
            join pg_roles role_row on role_row.oid = proc.proowner
           where proc.oid = 'platform.control_enabled(text)'::regprocedure) then
    alter table platform.control_settings no force row level security;
  end if;
end $$;

-- 2. Fixtures. Hospital H (0e000000-...-0002) with doctor D (n=1) and nurse N
-- (n=2); support admin S (n=3) holding platform_admin; patient-only account
-- P (n=4).
set local session_replication_role = replica;
insert into identity.organizations (id, name, slug) values
  ('0e000000-0000-4000-8000-000000000001', 'Signup Test Hospital Group', 'signup-test-hospital-group');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('0e000000-0000-4000-8000-000000000002', '0e000000-0000-4000-8000-000000000001', 'Signup Test Hospital',
   'SIGNUP-TEST-H', 'Africa/Lagos', true, 'verified');
insert into auth.accounts (id, subject, email, display_name, status) values
  ('0e010000-0000-4000-8000-000000000001', 'synthetic:os-doctor', 'os-doctor@example.invalid', 'Ada Doctor', 'active'),
  ('0e010000-0000-4000-8000-000000000002', 'synthetic:os-nurse', 'os-nurse@example.invalid', 'Bisi Nurse', 'active'),
  ('0e010000-0000-4000-8000-000000000003', 'synthetic:os-support', 'os-support@example.invalid', 'Chidi Support', 'active'),
  ('0e010000-0000-4000-8000-000000000004', 'synthetic:os-patient', 'os-patient@example.invalid', 'Dayo Patient', 'active');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role) values
  ('0e020000-0000-4000-8000-000000000001', '0e010000-0000-4000-8000-000000000001', 'Ada Doctor', 'os-doctor@example.invalid', 'verified', 'doctor'),
  ('0e020000-0000-4000-8000-000000000002', '0e010000-0000-4000-8000-000000000002', 'Bisi Nurse', 'os-nurse@example.invalid', 'verified', 'nurse');
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active) values
  ('0e030000-0000-4000-8000-000000000001', '0e020000-0000-4000-8000-000000000001', '0e010000-0000-4000-8000-000000000001',
   '0e000000-0000-4000-8000-000000000001', '0e000000-0000-4000-8000-000000000002', 'doctor', 'doctor', true, true),
  ('0e030000-0000-4000-8000-000000000002', '0e020000-0000-4000-8000-000000000002', '0e010000-0000-4000-8000-000000000002',
   '0e000000-0000-4000-8000-000000000001', '0e000000-0000-4000-8000-000000000002', 'nurse', 'nurse', true, true);
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason) values
  ('0e040000-0000-4000-8000-000000000001', '0e010000-0000-4000-8000-000000000001', 'doctor', 'facility',
   '0e030000-0000-4000-8000-000000000001', '0e000000-0000-4000-8000-000000000002', 'Synthetic signup suite role'),
  ('0e040000-0000-4000-8000-000000000002', '0e010000-0000-4000-8000-000000000002', 'nurse', 'facility',
   '0e030000-0000-4000-8000-000000000002', '0e000000-0000-4000-8000-000000000002', 'Synthetic signup suite role'),
  ('0e040000-0000-4000-8000-000000000003', '0e010000-0000-4000-8000-000000000003', 'platform_admin', 'platform',
   null, null, 'Synthetic signup suite support role');
-- A hospital campaign, to show hospital outreach is unchanged. The nurse runs
-- it: doctors hold no Outreach permission since 0136.
insert into outreach.campaigns (id, facility_id, created_by_account_id, created_by_membership_id, name, services, starts_at)
values ('0e070000-0000-4000-8000-000000000001', '0e000000-0000-4000-8000-000000000002',
  '0e010000-0000-4000-8000-000000000002', '0e030000-0000-4000-8000-000000000002', 'Hospital Campaign',
  array['registration']::text[], clock_timestamp() - interval '1 day');
insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id, added_by_membership_id)
values ('0e070000-0000-4000-8000-000000000001', '0e000000-0000-4000-8000-000000000002',
  '0e030000-0000-4000-8000-000000000002', 'admin', '0e010000-0000-4000-8000-000000000002',
  '0e030000-0000-4000-8000-000000000002');
set local session_replication_role = origin;

create temporary table os_cases (seq serial, name text primary key, expected text not null, actual text) on commit drop;
grant select, insert on os_cases to public;
grant usage on sequence os_cases_seq_seq to public;
-- Ids the commands hand back, for later cases.
create temporary table os_ids (label text primary key, id uuid) on commit drop;
grant select, insert, update on os_ids to public;

create function pg_temp.hex(seed text) returns text language sql immutable as $$
  select encode(sha256(convert_to(seed, 'UTF8')), 'hex') $$;
create function pg_temp.id(wanted text) returns text language sql stable as $$
  select id::text from pg_temp.os_ids where label = wanted $$;
grant execute on function pg_temp.hex(text), pg_temp.id(text) to public;

-- Runs statement as run_role with the session a service sets: 'ok', 'rows <n>',
-- the rows a query answered joined by ' | ', or the SQLSTATE and message.
-- With keep = false a successful statement is undone.
create function pg_temp.os_try(run_role text, subject text, facility text, membership text, purpose text,
  statement text, keep boolean, kind text) returns text language plpgsql as $$
declare outcome text; affected bigint;
begin
  perform set_config('app.actor_subject', coalesce(subject, ''), true),
          set_config('app.facility_id', coalesce(facility, ''), true),
          set_config('app.membership_id', coalesce(membership, ''), true),
          set_config('app.correlation_id', 'outreach-signup-suite', true),
          set_config('app.purpose_of_use', coalesce(purpose, ''), true);
  execute format('set local role %I', run_role);
  begin
    if kind = 'query' then
      execute format('select coalesce(string_agg(row_text::text, %L), %L) from (%s) answered(row_text)', ' | ', 'none', statement)
        into outcome;
    else
      execute statement;
      get diagnostics affected = row_count;
      outcome := case when kind = 'count' then 'rows ' || affected else 'ok' end;
    end if;
    if not keep then raise exception using errcode = 'P0001', message = 'outreach-signup-suite: undo'; end if;
  exception when others then
    if sqlerrm <> 'outreach-signup-suite: undo' then outcome := sqlstate || ': ' || sqlerrm; end if;
  end;
  reset role;
  return outcome;
end $$;
create function pg_temp.os_case(case_name text, expected text, run_role text, subject text, facility text,
  membership text, purpose text, statement text, keep boolean default false, kind text default 'statement')
returns void language plpgsql as $$
begin
  insert into pg_temp.os_cases (name, expected, actual)
  values (case_name, expected, pg_temp.os_try(run_role, subject, facility, membership, purpose, statement, keep, kind));
end $$;
-- Identity's accountless commands (system:auth).
create function pg_temp.auth_case(case_name text, expected text, statement text, keep boolean default true,
  kind text default 'query') returns void language sql as $$
  select pg_temp.os_case(case_name, expected, 'hid_identity_api_runtime', 'system:auth', null, null, null,
    statement, keep, kind) $$;
-- Identity's signed-in commands (a staff login, healthcare-operations).
create function pg_temp.staff_case(case_name text, expected text, subject text, statement text,
  keep boolean default true, kind text default 'query', facility text default null, membership text default null)
returns void language sql as $$
  select pg_temp.os_case(case_name, expected, 'hid_identity_api_runtime', subject, facility, membership,
    'healthcare-operations', statement, keep, kind) $$;
-- outreach-api's writes (direct care at the session facility).
create function pg_temp.outreach_case(case_name text, expected text, subject text, facility text, membership text,
  statement text, keep boolean default false, kind text default 'statement') returns void language sql as $$
  select pg_temp.os_case(case_name, expected, 'hid_outreach_api_runtime', subject, facility, membership,
    'direct-care', statement, keep, kind) $$;
-- The fence, as the owner of auth.account_roles.
create function pg_temp.owner_case(case_name text, expected text, statement text) returns void language sql as $$
  select pg_temp.os_case(case_name, expected,
    (select pg_get_userbyid(relowner) from pg_class where oid = 'auth.account_roles'::regclass),
    null, null, null, null, statement, false, 'statement') $$;

create function pg_temp.start_signup(signup_label text, email text, group_name text) returns text language sql as $$
  select format($s$select identity.start_outreach_organiser_signup(%L::uuid, %L, %L, 'Efe Organiser', %L, 'group',
      'IT-123456', %L, decode(repeat('ab', 32), 'hex'), 'k1', %L, %L)$s$,
    gen_random_uuid(), pg_temp.hex('token-' || signup_label), email, group_name, pg_temp.hex('phone-' || signup_label),
    pg_temp.hex('network-' || signup_label), pg_temp.hex('code-' || signup_label)) $$;
create function pg_temp.password_hash() returns text language sql immutable as $$
  select '$argon2id$v=19$m=65536,t=3,p=1$c3ludGhldGljc2FsdA$' || repeat('A', 43) $$;
grant execute on function pg_temp.password_hash() to public;

-- 3. The control is off: sign-up is refused.
select pg_temp.auth_case('1a sign-up while the control is off', '55000: PLATFORM_CONTROL_DISABLED:outreach_organiser_signup_enabled',
  pg_temp.start_signup('off', 'off@example.invalid', 'Off Group'), false);
update platform.control_settings set enabled = true where control_key = 'outreach_organiser_signup_enabled';

-- 4. Public sign-up.
insert into os_ids select 'signup1', gen_random_uuid();
select pg_temp.auth_case('1b start a sign-up', 'started',
  format($s$select identity.start_outreach_organiser_signup(%L::uuid, %L, 'Organiser.One@Example.invalid', 'Efe Organiser',
      'Lagos Island Health Volunteers', 'group', null, %L, decode(repeat('ab', 32), 'hex'), 'k1', %L, %L)$s$,
    pg_temp.id('signup1'), pg_temp.hex('token-1'), pg_temp.hex('phone-1'), pg_temp.hex('network-1'), pg_temp.hex('code-1')));
select pg_temp.auth_case('1c a hospital-sounding name is refused', 'name_not_allowed',
  pg_temp.start_signup('2', 'two@example.invalid', 'Ikeja General Hospital Outreach'), false);
select pg_temp.auth_case('1d a government acronym is refused', 'name_not_allowed',
  pg_temp.start_signup('3', 'three@example.invalid', 'NCDC Volunteers'), false);
select pg_temp.auth_case('1e an everyday "who" is fine', 'started',
  pg_temp.start_signup('4', 'four@example.invalid', 'People who care Yaba'), false);
-- Names that once slipped past the blocklist: other words, other case, dots
-- or spaces between letters, a Cyrillic letter, wide letters, an invisible
-- space.
select pg_temp.auth_case('1e2 names suggesting a health agency, hospital or government body are refused',
  'name_not_allowed', format('select string_agg(distinct answer, %L) from (%s) answers(answer)', ',',
    (select string_agg(pg_temp.start_signup('n' || n, 'name' || n || '@example.invalid', name), ' union all ')
       from unnest(array['World Health Organization', 'Nigeria Centre for Disease Control', 'Ncdc Outreach',
         'N.C.D.C Outreach', 'Lagos University Teaching Hosp', 'General H' || chr(1086) || 'spital Ikeja',
         'Lagos State Primary Health Care Board', 'FMC Abeokuta', 'UNICEF Nigeria', 'Red Cross Nigeria',
         'W.H.O. Friends', chr(65320) || 'ospital Friends', 'Hope' || chr(8203) || 'Group', 'Ikeja Medical Center Friends',
         'Lagos Health Service', 'Lagos State Health Board']) with ordinality names(name, n))), false);
select pg_temp.auth_case('1e3 accented letters and ordinary punctuation are fine', 'started',
  pg_temp.start_signup('acc', 'accent@example.invalid', chr(7884) || 'm' || chr(7885) || ' Ol' || chr(7885) || 'run Friends (Ikeja) - 2'), false);
-- A sign-up's codes to one email: 3 sign-ups a day at most (each sends a code).
select pg_temp.auth_case('1e4 three sign-ups for one email in a day', 'started',
  pg_temp.start_signup('cap1', 'capped@example.invalid', 'Capped Group'));
select pg_temp.auth_case('1e5 a second', 'started', pg_temp.start_signup('cap2', 'capped@example.invalid', 'Capped Group'));
select pg_temp.auth_case('1e6 a third', 'started', pg_temp.start_signup('cap3', 'capped@example.invalid', 'Capped Group'));
select pg_temp.auth_case('1e7 a fourth for the same email is refused', 'email_rate_limited',
  pg_temp.start_signup('cap4', 'CAPPED@example.invalid', 'Capped Group'), false);
select pg_temp.auth_case('1f an email with a login is refused (sign in instead)', 'email_registered',
  pg_temp.start_signup('5', 'os-nurse@example.invalid', 'Nurses Who Walk'), false);
select pg_temp.auth_case('1f2 a patient''s Health ID login is told it cannot run a group yet', 'patient_login',
  pg_temp.start_signup('5p', 'OS-Patient@example.invalid', 'Dayo Walks'), false);
select pg_temp.auth_case('1g a malformed email is refused', '22023: OUTREACH_ORGANISER_SIGNUP_INVALID',
  pg_temp.start_signup('6', 'not-an-email', 'Some Group'), false);
select pg_temp.os_case('1h the Outreach runtime cannot start a sign-up',
  '42501: permission denied for function start_outreach_organiser_signup', 'hid_outreach_api_runtime', 'system:auth',
  null, null, null, pg_temp.start_signup('7', 'seven@example.invalid', 'Seven Group'), false, 'query');
select pg_temp.auth_case('1i activate before the email is verified', '23514: OUTREACH_ORGANISER_SIGNUP_NOT_READY',
  format('select 1 from identity.activate_outreach_organiser(%L, %L, %L, %L)', pg_temp.id('signup1'),
    pg_temp.hex('token-1'), pg_temp.password_hash(), '2026-11-01'), false);
select pg_temp.auth_case('1i2 a new code within the minute is refused', '(too_soon,)',
  format('select identity.resend_outreach_organiser_signup_code(%L, %L, %L)', pg_temp.id('signup1'), pg_temp.hex('token-1'),
    pg_temp.hex('code-1')));
update identity.outreach_organiser_signups set code_last_sent_at = clock_timestamp() - interval '61 seconds'
 where id = pg_temp.id('signup1')::uuid;
select pg_temp.auth_case('1i3 after the minute a new code is sent, to the sign-up''s own email', '(sent,organiser.one@example.invalid)',
  format('select identity.resend_outreach_organiser_signup_code(%L, %L, %L)', pg_temp.id('signup1'), pg_temp.hex('token-1'),
    pg_temp.hex('code-1')));
select pg_temp.os_case('1i3b the resend is counted (the runtime has no read of sign-ups)', '2 | 42501: permission denied for table outreach_organiser_signups',
  session_user::text, null, null, null, null,
  format($s$select (select code_send_count::text from identity.outreach_organiser_signups where id = %L)
     union all select pg_temp.os_try('hid_identity_api_runtime', 'system:auth', null, null, null,
       'select email from identity.outreach_organiser_signups', false, 'query')$s$, pg_temp.id('signup1')), false, 'query');
select pg_temp.auth_case('1i4 a wrong cookie gets no email back', '(denied,)',
  format('select identity.resend_outreach_organiser_signup_code(%L, %L, %L)', pg_temp.id('signup1'), pg_temp.hex('nope'),
    pg_temp.hex('code-1')));
select pg_temp.auth_case('1j a wrong code is counted', 'wrong_code',
  format('select identity.verify_outreach_organiser_email(%L, %L, %L)', pg_temp.id('signup1'), pg_temp.hex('token-1'),
    pg_temp.hex('wrong')));
select pg_temp.auth_case('1k a wrong token is denied', 'denied',
  format('select identity.verify_outreach_organiser_email(%L, %L, %L)', pg_temp.id('signup1'), pg_temp.hex('nope'),
    pg_temp.hex('code-1')));
select pg_temp.auth_case('1l the right code verifies the email', 'verified',
  format('select identity.verify_outreach_organiser_email(%L, %L, %L)', pg_temp.id('signup1'), pg_temp.hex('token-1'),
    pg_temp.hex('code-1')));
select pg_temp.auth_case('1m old terms are refused', '22023: OUTREACH_ORGANISER_TERMS_REQUIRED',
  format('select 1 from identity.activate_outreach_organiser(%L, %L, %L, %L)', pg_temp.id('signup1'),
    pg_temp.hex('token-1'), pg_temp.password_hash(), '2026-01-01'), false);
select pg_temp.auth_case('1n activation creates the group', 'rows 4',
  format($s$insert into pg_temp.os_ids (label, id)
    select unnest(array['org1', 'fac1', 'acct1', 'mem1']),
           unnest(array[organization_id, facility_id, account_id, membership_id])
      from identity.activate_outreach_organiser(%L, %L, %L, %L) where not replayed$s$, pg_temp.id('signup1'),
    pg_temp.hex('token-1'), pg_temp.password_hash(), '2026-11-01'), true, 'count');
select pg_temp.auth_case('1o a repeat answers the same group', 'true',
  format('select (replayed and organization_id = %L)::text from identity.activate_outreach_organiser(%L, %L, %L, %L)',
    pg_temp.id('org1'), pg_temp.id('signup1'), pg_temp.hex('token-1'), pg_temp.password_hash(), '2026-11-01'));

-- The new group as stored.
select pg_temp.os_case('1p the group is active, its facility verified, the organiser holds outreach_organiser only',
  'active verified outreach_organiser outreach-organiser:', session_user::text, null, null, null, null,
  format($s$select organisation.status || ' ' || facility.lifecycle_status || ' '
      || (select string_agg(role_code, ',') from auth.account_roles where account_id = %L and revoked_at is null) || ' '
      || left(account.subject, 19)
      from identity.outreach_organisations organisation
      join identity.facilities facility on facility.id = organisation.facility_id
      join auth.accounts account on account.id = organisation.organiser_account_id
     where organisation.organization_id = %L$s$, pg_temp.id('acct1'), pg_temp.id('org1')), false, 'query');
create function pg_temp.subject_of(account_label text) returns text language sql stable as $$
  select subject from auth.accounts where id = pg_temp.id(account_label)::uuid $$;
grant execute on function pg_temp.subject_of(text) to public;

-- 5. Campaigns: a new group's campaign goes Active at once (no Health ID check).
insert into os_ids values ('camp1', gen_random_uuid());
select pg_temp.outreach_case('2a the organiser creates a planned campaign and seeds themself as its admin', 'ok',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  format($s$insert into outreach.campaigns (id, facility_id, created_by_account_id, created_by_membership_id, name, services,
      starts_at) values (%L, %L, %L, %L, 'Market Day Screening', array['registration']::text[], clock_timestamp() - interval '1 hour');
    insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
      added_by_membership_id) values (%L, %L, %L, 'admin', %L, %L)$s$,
    pg_temp.id('camp1'), pg_temp.id('fac1'), pg_temp.id('acct1'), pg_temp.id('mem1'),
    pg_temp.id('camp1'), pg_temp.id('fac1'), pg_temp.id('mem1'), pg_temp.id('acct1'), pg_temp.id('mem1')), true);
select pg_temp.outreach_case('2b a new group''s admin opens the campaign at once, with no check', 'rows 1',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  format($s$update outreach.campaigns set status = 'active', row_version = row_version + 1 where id = %L$s$, pg_temp.id('camp1')),
  true, 'count');
select pg_temp.outreach_case('2c a new group may create a campaign already Active', 'ok',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  format($s$insert into outreach.campaigns (facility_id, created_by_account_id, created_by_membership_id, name, services,
      status, starts_at) values (%L, %L, %L, 'Straight To Active', array['registration']::text[], 'active', clock_timestamp())$s$,
    pg_temp.id('fac1'), pg_temp.id('acct1'), pg_temp.id('mem1')));
-- 2d, 3i and 4a act as the hospital nurse: doctors hold no Outreach permission
-- since 0136 (owner decision Q103 A); nurses and the front desk still do.
select pg_temp.outreach_case('2d a hospital campaign still opens as before', 'rows 1',
  'synthetic:os-nurse', '0e000000-0000-4000-8000-000000000002', '0e030000-0000-4000-8000-000000000002',
  $s$update outreach.campaigns set status = 'active', row_version = row_version + 1
      where id = '0e070000-0000-4000-8000-000000000001'$s$, true, 'count');
select pg_temp.os_case('2e there is no review: no review command, no review column', '0 0', session_user::text,
  null, null, null, null,
  $s$select (select count(*) from pg_proc where proname = 'admin_review_outreach_organiser') || ' '
      || (select count(*) from pg_attribute where attrelid = 'identity.outreach_organisations'::regclass
           and attname like 'review%' and not attisdropped)$s$, false, 'query');
select pg_temp.staff_case('2f support''s list shows the group as active', 'Lagos Island Health Volunteers active 1 1',
  'synthetic:os-support', $s$select display_name || ' ' || status || ' ' || member_count || ' ' || active_campaign_count
      from identity.admin_list_outreach_organisers('active')$s$, false);
select pg_temp.staff_case('2g the list has no ''pending'' state', '22023: OUTREACH_ORGANISER_STATE_INVALID',
  'synthetic:os-support', $s$select 1 from identity.admin_list_outreach_organisers('pending')$s$, false);
select pg_temp.staff_case('2h an organiser cannot use support''s list', '42501: ADMIN_PERMISSION_DENIED',
  pg_temp.subject_of('acct1'), $s$select 1 from identity.admin_list_outreach_organisers('all')$s$, false);

-- 6. Registrations at a group: campaign, notes cap, consent, no Health ID link.
create function pg_temp.registration(case_id text, campaign text, age integer, notes text) returns text language sql as $$
  select format($s$insert into outreach.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id,
      local_command_id, temporary_patient_id, full_name, sex, age_years, phone, operational_notes, campaign_id)
    values (%L, %L, %L, %L, gen_random_uuid(), 'tmp_' || gen_random_uuid(), 'Funke Example', 'female', %s, '+2348000000001', %L, %L)$s$,
    case_id, pg_temp.id('fac1'), pg_temp.id('acct1'), pg_temp.id('mem1'), age, notes, campaign) $$;
create function pg_temp.consent(case_id text, method text, guardian text) returns text language sql as $$
  select format($s$insert into outreach.registration_consents (registration_case_id, facility_id, consent_text_version,
      language, method, guardian_name, captured_by_account_id, captured_by_membership_id)
    values (%L, %L, 'notice-2026-11-01', 'yo', %L, %L, %L, %L)$s$,
    case_id, pg_temp.id('fac1'), method, guardian, pg_temp.id('acct1'), pg_temp.id('mem1')) $$;
grant execute on function pg_temp.registration(text, text, integer, text), pg_temp.consent(text, text, text) to public;
insert into os_ids values ('case1', gen_random_uuid()), ('case2', gen_random_uuid());
select pg_temp.outreach_case('3a a registration without a campaign is refused', '23514: OUTREACH_CAMPAIGN_REQUIRED',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'), pg_temp.registration(pg_temp.id('case2'), null, 30, null));
select pg_temp.outreach_case('3b notes over 1000 characters are refused (0118; 280 before)', '23514: OUTREACH_NOTES_TOO_LONG',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  pg_temp.registration(pg_temp.id('case2'), pg_temp.id('camp1'), 30, repeat('n', 1001)));
select pg_temp.outreach_case('3c a registration without consent is refused at commit', '23514: OUTREACH_CONSENT_REQUIRED',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  pg_temp.registration(pg_temp.id('case2'), pg_temp.id('camp1'), 30, null) || '; set constraints outreach.outreach_registration_consent_required immediate; set constraints outreach.outreach_registration_consent_required deferred');
select pg_temp.outreach_case('3d an under-18 consent needs a guardian', '23514: OUTREACH_CONSENT_GUARDIAN_REQUIRED',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  pg_temp.registration(pg_temp.id('case2'), pg_temp.id('camp1'), 12, null) || '; '
    || pg_temp.consent(pg_temp.id('case2'), 'verbal_read_aloud', null));
select pg_temp.outreach_case('3e a registration with consent is kept', 'ok',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  pg_temp.registration(pg_temp.id('case1'), pg_temp.id('camp1'), 15, 'Blood pressure check') || '; '
    || pg_temp.consent(pg_temp.id('case1'), 'guardian', 'Kemi Example') || '; set constraints outreach.outreach_registration_consent_required immediate; set constraints outreach.outreach_registration_consent_required deferred', true);
select pg_temp.outreach_case('3e2 the campaign''s admin reads the consent', 'guardian Kemi Example',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  format('select method || %L || guardian_name from outreach.registration_consents where registration_case_id = %L',
    ' ', pg_temp.id('case1')), false, 'query');
select pg_temp.outreach_case('3f consent cannot be changed', '42501: permission denied for table registration_consents',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  format('update outreach.registration_consents set language = %L where registration_case_id = %L', 'en', pg_temp.id('case1')));
select pg_temp.outreach_case('3g a group cannot link a person to a Health ID', '42501: OUTREACH_TENANT_NO_HEALTH_ID_LINK',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  format($s$update outreach.registration_cases set status = 'identity_resolved', resolved_patient_id = gen_random_uuid(),
      resolution_kind = 'linked_existing', resolved_by_account_id = %L, resolved_by_membership_id = %L,
      resolution_reason = 'Synthetic link attempt', resolved_at = clock_timestamp(), row_version = row_version + 1
     where id = %L$s$, pg_temp.id('acct1'), pg_temp.id('mem1'), pg_temp.id('case1')));
select pg_temp.outreach_case('3h nor write a patient mapping', '42501: OUTREACH_TENANT_NO_HEALTH_ID_LINK',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  format($s$insert into outreach.patient_mappings (registration_case_id, facility_id, temporary_patient_id,
      canonical_patient_id, resolution_kind, resolved_by_account_id, resolved_by_membership_id, reason)
    select id, facility_id, temporary_patient_id, gen_random_uuid(), 'linked_existing', %L, %L, 'Synthetic link attempt'
      from outreach.registration_cases where id = %L$s$, pg_temp.id('acct1'), pg_temp.id('mem1'), pg_temp.id('case1')));
select pg_temp.outreach_case('3i a hospital registration needs no campaign and no consent (unchanged)', 'ok',
  'synthetic:os-nurse', '0e000000-0000-4000-8000-000000000002', '0e030000-0000-4000-8000-000000000002',
  $s$insert into outreach.registration_cases (facility_id, created_by_account_id, created_by_membership_id,
      local_command_id, temporary_patient_id, full_name, sex, age_years)
    values ('0e000000-0000-4000-8000-000000000002', '0e010000-0000-4000-8000-000000000002',
      '0e030000-0000-4000-8000-000000000002', gen_random_uuid(), 'tmp_' || gen_random_uuid(), 'Gbenga Example', 'male', 40);
    set constraints outreach.outreach_registration_consent_required immediate; set constraints outreach.outreach_registration_consent_required deferred$s$);

-- 7. Isolation, both ways.
select pg_temp.outreach_case('4a the hospital nurse sees none of the group''s registrations', 'none',
  'synthetic:os-nurse', '0e000000-0000-4000-8000-000000000002', '0e030000-0000-4000-8000-000000000002',
  format('select full_name from outreach.registration_cases where facility_id = %L', pg_temp.id('fac1')), false, 'query');
select pg_temp.outreach_case('4b the organiser sees none of the hospital''s campaigns', 'none',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  $s$select name from outreach.campaigns where facility_id = '0e000000-0000-4000-8000-000000000002'$s$, false, 'query');
select pg_temp.outreach_case('4c the organiser claiming the hospital as session facility sees nothing', 'none',
  pg_temp.subject_of('acct1'), '0e000000-0000-4000-8000-000000000002', pg_temp.id('mem1'),
  'select name from outreach.campaigns', false, 'query');
select pg_temp.outreach_case('4d the organiser sees their own registration', 'Funke Example',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  format('select full_name from outreach.registration_cases where id = %L', pg_temp.id('case1')), false, 'query');
select pg_temp.os_case('4e the group never appears in the clinician directory', 'false', session_user::text, null, null, null, null,
  format('select identity.share_provider_eligible(%L)::text', pg_temp.id('mem1')), false, 'query');
select pg_temp.outreach_case('4f outreach-api reads the organiser status', 'active',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'), 'select outreach.organiser_status()', false, 'query');

-- 8. The fence (as the table owner).
select pg_temp.owner_case('5a a doctor role at a group is refused', 'P0001: OUTREACH_GROUP_ROLE_INVALID',
  format($s$insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
    values (gen_random_uuid(), %L, 'doctor', 'facility', %L, %L, 'Synthetic forbidden grant')$s$,
    pg_temp.id('acct1'), pg_temp.id('mem1'), pg_temp.id('fac1')));
select pg_temp.owner_case('5b outreach_organiser at a hospital is refused', 'P0001: OUTREACH_ROLE_ONLY_AT_OUTREACH_GROUP',
  $s$insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
    values (gen_random_uuid(), '0e010000-0000-4000-8000-000000000001', 'outreach_organiser', 'facility',
      '0e030000-0000-4000-8000-000000000001', '0e000000-0000-4000-8000-000000000002', 'Synthetic forbidden grant')$s$);
select pg_temp.owner_case('5c an outreach role at platform scope is refused', 'P0001: OUTREACH_ROLE_ONLY_AT_OUTREACH_GROUP',
  $s$insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason)
    values (gen_random_uuid(), '0e010000-0000-4000-8000-000000000003', 'outreach_volunteer', 'platform', 'Synthetic forbidden grant')$s$);
select pg_temp.owner_case('5d turning the organiser''s role into a doctor role is refused', 'P0001: OUTREACH_GROUP_ROLE_INVALID',
  format($s$update auth.account_roles set role_code = 'doctor' where membership_id = %L$s$, pg_temp.id('mem1')));

-- 8b. The community health worker (0176, CHW-1, Q130 A): the fence's one new
-- rule. Fixtures: a laboratory-only, a pharmacy-only and a clinic
-- organisation (each one approved governed application, so
-- identity.organization_staff_kinds answers its kind), an organisation with
-- two (a hospital for ehr and a laboratory: kinds hospital and laboratory),
-- and a field worker W (n=5) with a membership at each and at hospital H,
-- holding the front desk role at H and the lab role at the laboratory.
set local session_replication_role = replica;
insert into auth.accounts (id, subject, email, display_name, status) values
  ('0e010000-0000-4000-8000-000000000005', 'synthetic:os-field', 'os-field@example.invalid', 'Efe Fieldworker', 'active');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role) values
  ('0e020000-0000-4000-8000-000000000005', '0e010000-0000-4000-8000-000000000005', 'Efe Fieldworker',
   'os-field@example.invalid', 'verified', 'receptionist');
insert into identity.organizations (id, name, slug) values
  ('0e000000-0000-4000-8000-000000000011', 'Signup Test Laboratory Ltd', 'signup-test-laboratory'),
  ('0e000000-0000-4000-8000-000000000013', 'Signup Test Pharmacy Ltd', 'signup-test-pharmacy'),
  ('0e000000-0000-4000-8000-000000000015', 'Signup Test Clinic Ltd', 'signup-test-clinic'),
  ('0e000000-0000-4000-8000-000000000017', 'Signup Test Hospital and Laboratory Ltd', 'signup-test-hospital-lab');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('0e000000-0000-4000-8000-000000000012', '0e000000-0000-4000-8000-000000000011', 'Signup Test Laboratory',
   'SIGNUP-TEST-L', 'Africa/Lagos', true, 'verified'),
  ('0e000000-0000-4000-8000-000000000014', '0e000000-0000-4000-8000-000000000013', 'Signup Test Pharmacy',
   'SIGNUP-TEST-P', 'Africa/Lagos', true, 'verified'),
  ('0e000000-0000-4000-8000-000000000016', '0e000000-0000-4000-8000-000000000015', 'Signup Test Clinic',
   'SIGNUP-TEST-C', 'Africa/Lagos', true, 'verified'),
  ('0e000000-0000-4000-8000-000000000018', '0e000000-0000-4000-8000-000000000017', 'Signup Test Hospital and Laboratory',
   'SIGNUP-TEST-HL', 'Africa/Lagos', true, 'verified');
insert into identity.organization_applications (id, product_code, organization_name, organization_type,
  cac_registration_number, administrator_name, administrator_email, status, verification_result, verified_at,
  organization_id, facility_id, first_admin_account_id, reviewed_by_account_id, review_reason, reviewed_at,
  verified_organization_name, approval_mode)
select ('0e080000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, product, organization_name, kind,
       'RC0000000000000209' || lpad(n::text, 3, '0'), 'Signup Test Admin', 'os-kinds-' || n || '@example.invalid',
       'approved', 'verified', clock_timestamp(), organization_id, facility_id, '0e010000-0000-4000-8000-000000000003',
       '0e010000-0000-4000-8000-000000000003', 'Synthetic signup suite application', clock_timestamp(),
       organization_name, 'admin_review'
  from (values
    (1, 'laboratory', 'laboratory', 'Signup Test Laboratory Ltd', '0e000000-0000-4000-8000-000000000011'::uuid,
     '0e000000-0000-4000-8000-000000000012'::uuid),
    (2, 'pharmacy', 'pharmacy', 'Signup Test Pharmacy Ltd', '0e000000-0000-4000-8000-000000000013'::uuid,
     '0e000000-0000-4000-8000-000000000014'::uuid),
    (3, 'ehr', 'clinic', 'Signup Test Clinic Ltd', '0e000000-0000-4000-8000-000000000015'::uuid,
     '0e000000-0000-4000-8000-000000000016'::uuid),
    (4, 'ehr', 'hospital', 'Signup Test Hospital and Laboratory Ltd', '0e000000-0000-4000-8000-000000000017'::uuid,
     '0e000000-0000-4000-8000-000000000018'::uuid),
    (5, 'laboratory', 'laboratory', 'Signup Test Hospital and Laboratory Ltd',
     '0e000000-0000-4000-8000-000000000017'::uuid, '0e000000-0000-4000-8000-000000000018'::uuid))
    as kinds(n, product, kind, organization_name, organization_id, facility_id);
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active) values
  ('0e030000-0000-4000-8000-000000000010', '0e020000-0000-4000-8000-000000000005', '0e010000-0000-4000-8000-000000000005',
   '0e000000-0000-4000-8000-000000000001', '0e000000-0000-4000-8000-000000000002', 'receptionist', 'receptionist', true, true),
  ('0e030000-0000-4000-8000-000000000011', '0e020000-0000-4000-8000-000000000005', '0e010000-0000-4000-8000-000000000005',
   '0e000000-0000-4000-8000-000000000011', '0e000000-0000-4000-8000-000000000012', 'lab', 'lab', false, true),
  ('0e030000-0000-4000-8000-000000000013', '0e020000-0000-4000-8000-000000000005', '0e010000-0000-4000-8000-000000000005',
   '0e000000-0000-4000-8000-000000000013', '0e000000-0000-4000-8000-000000000014', 'pharmacist', 'pharmacist', false, true),
  ('0e030000-0000-4000-8000-000000000015', '0e020000-0000-4000-8000-000000000005', '0e010000-0000-4000-8000-000000000005',
   '0e000000-0000-4000-8000-000000000015', '0e000000-0000-4000-8000-000000000016', 'doctor', 'doctor', false, true),
  ('0e030000-0000-4000-8000-000000000017', '0e020000-0000-4000-8000-000000000005', '0e010000-0000-4000-8000-000000000005',
   '0e000000-0000-4000-8000-000000000017', '0e000000-0000-4000-8000-000000000018', 'lab', 'lab', false, true);
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason) values
  ('0e040000-0000-4000-8000-000000000010', '0e010000-0000-4000-8000-000000000005', 'receptionist', 'facility',
   '0e030000-0000-4000-8000-000000000010', '0e000000-0000-4000-8000-000000000002', 'Synthetic signup suite role'),
  ('0e040000-0000-4000-8000-000000000011', '0e010000-0000-4000-8000-000000000005', 'lab', 'facility',
   '0e030000-0000-4000-8000-000000000011', '0e000000-0000-4000-8000-000000000012', 'Synthetic signup suite role');
set local session_replication_role = origin;
create function pg_temp.chw_grant(membership text, facility text, revoked boolean default false) returns text
language sql as $$
  select format($s$insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id,
      grant_reason, revoked_at, revoked_by, revocation_reason)
    values (gen_random_uuid(), '0e010000-0000-4000-8000-000000000005', 'community_health_worker', 'facility', %L, %L,
      'Synthetic community health worker grant', %s, %s, %s)$s$, membership, facility,
    case when revoked then 'clock_timestamp()' else 'null' end,
    case when revoked then quote_literal('0e010000-0000-4000-8000-000000000003') else 'null' end,
    case when revoked then quote_literal('Synthetic revoked community health worker grant') else 'null' end) $$;
select pg_temp.owner_case('5e community_health_worker at a hospital (no kind recorded) is allowed', 'ok',
  pg_temp.chw_grant('0e030000-0000-4000-8000-000000000010', '0e000000-0000-4000-8000-000000000002'));
select pg_temp.owner_case('5f community_health_worker at a clinic is allowed', 'ok',
  pg_temp.chw_grant('0e030000-0000-4000-8000-000000000015', '0e000000-0000-4000-8000-000000000016'));
select pg_temp.owner_case('5g community_health_worker at an outreach group is refused (0115''s rule)',
  'P0001: OUTREACH_GROUP_ROLE_INVALID',
  format($s$insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
    values (gen_random_uuid(), %L, 'community_health_worker', 'facility', %L, %L, 'Synthetic forbidden grant')$s$,
    pg_temp.id('acct1'), pg_temp.id('mem1'), pg_temp.id('fac1')));
select pg_temp.owner_case('5h community_health_worker at a laboratory-only organisation is refused',
  'P0001: COMMUNITY_HEALTH_WORKER_ONLY_AT_HOSPITAL',
  pg_temp.chw_grant('0e030000-0000-4000-8000-000000000011', '0e000000-0000-4000-8000-000000000012'));
select pg_temp.owner_case('5i community_health_worker at a pharmacy-only organisation is refused',
  'P0001: COMMUNITY_HEALTH_WORKER_ONLY_AT_HOSPITAL',
  pg_temp.chw_grant('0e030000-0000-4000-8000-000000000013', '0e000000-0000-4000-8000-000000000014'));
select pg_temp.owner_case('5j community_health_worker at platform scope is refused',
  'P0001: COMMUNITY_HEALTH_WORKER_ONLY_AT_HOSPITAL',
  $s$insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason)
    values (gen_random_uuid(), '0e010000-0000-4000-8000-000000000003', 'community_health_worker', 'platform',
      'Synthetic forbidden grant')$s$);
select pg_temp.owner_case('5k turning the laboratory role into community_health_worker is refused',
  'P0001: COMMUNITY_HEALTH_WORKER_ONLY_AT_HOSPITAL',
  $s$update auth.account_roles set role_code = 'community_health_worker'
      where id = '0e040000-0000-4000-8000-000000000011'$s$);
select pg_temp.owner_case('5l a revoked community_health_worker row passes even at a laboratory', 'ok',
  pg_temp.chw_grant('0e030000-0000-4000-8000-000000000011', '0e000000-0000-4000-8000-000000000012', true));
select pg_temp.owner_case('5m turning the front desk role at the hospital into community_health_worker is allowed', 'ok',
  $s$update auth.account_roles set role_code = 'community_health_worker'
      where id = '0e040000-0000-4000-8000-000000000010'$s$);
-- Kinds that contain hospital (or clinic) are enough: not every kind need be one.
select pg_temp.owner_case('5n community_health_worker at a hospital-and-laboratory organisation is allowed', 'ok',
  pg_temp.chw_grant('0e030000-0000-4000-8000-000000000017', '0e000000-0000-4000-8000-000000000018'));
-- The fence also fires on UPDATE OF revoked_at, facility_id and membership_id: a grant made active again, or moved,
-- meets the same rule (Ola's N1 on #351).
select pg_temp.owner_case('5o un-revoking a community_health_worker row at a laboratory is refused',
  'P0001: COMMUNITY_HEALTH_WORKER_ONLY_AT_HOSPITAL',
  replace(pg_temp.chw_grant('0e030000-0000-4000-8000-000000000011', '0e000000-0000-4000-8000-000000000012', true),
    'values (gen_random_uuid(),', $s$values ('0e040000-0000-4000-8000-000000000020',$s$)
  || $s$; update auth.account_roles set revoked_at = null, revoked_by = null, revocation_reason = null
      where id = '0e040000-0000-4000-8000-000000000020'$s$);
select pg_temp.owner_case('5p moving a community_health_worker row from the hospital to a laboratory is refused',
  'P0001: COMMUNITY_HEALTH_WORKER_ONLY_AT_HOSPITAL',
  replace(pg_temp.chw_grant('0e030000-0000-4000-8000-000000000010', '0e000000-0000-4000-8000-000000000002'),
    'values (gen_random_uuid(),', $s$values ('0e040000-0000-4000-8000-000000000021',$s$)
  || $s$; update auth.account_roles set membership_id = '0e030000-0000-4000-8000-000000000011',
        facility_id = '0e000000-0000-4000-8000-000000000012'
      where id = '0e040000-0000-4000-8000-000000000021'$s$);

-- 9. The same login: a hospital nurse starts their own group.
create function pg_temp.start_for_account(group_name text) returns text language sql as $$
  select format($s$select result || case when organization_id is not null then ' true' else '' end
      from identity.activate_outreach_organiser_for_account(%L, 'individual', null, '2026-11-01', %L,
        decode(repeat('cd', 32), 'hex'), 'k1')$s$, group_name, pg_temp.hex('phone-nurse')) $$;
select pg_temp.staff_case('6a a hospital nurse starts an outreach group with the same login', 'started true',
  'synthetic:os-nurse', pg_temp.start_for_account('Bisi Community Checks'));
insert into os_ids select 'fac2', organisation.facility_id from identity.outreach_organisations organisation
 where organisation.organiser_account_id = '0e010000-0000-4000-8000-000000000002';
insert into os_ids select 'mem2', membership.id from identity.staff_facility_memberships membership
 where membership.account_id = '0e010000-0000-4000-8000-000000000002' and membership.facility_id = pg_temp.id('fac2')::uuid;
select pg_temp.staff_case('6b again: already an organiser', 'already_organiser true', 'synthetic:os-nurse',
  pg_temp.start_for_account('Another Group'), false);
select pg_temp.os_case('6c the nurse keeps the hospital role and gains the outreach role', 'nurse,outreach_organiser',
  session_user::text, null, null, null, null,
  $s$select string_agg(role_code, ',' order by role_code) from auth.account_roles
      where account_id = '0e010000-0000-4000-8000-000000000002' and revoked_at is null$s$, false, 'query');
select pg_temp.owner_case('6d a nurse role at the nurse''s own group is refused', 'P0001: OUTREACH_GROUP_ROLE_INVALID',
  format($s$insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
    values (gen_random_uuid(), '0e010000-0000-4000-8000-000000000002', 'nurse', 'facility', %L, %L, 'Synthetic forbidden grant')$s$,
    pg_temp.id('mem2'), pg_temp.id('fac2')));
select pg_temp.staff_case('6e a support (platform) login is not eligible', 'not_eligible', 'synthetic:os-support',
  pg_temp.start_for_account('Support Group'), false);
select pg_temp.staff_case('6f a patient login (no staff record) is told it cannot run a group yet', 'patient_login', 'synthetic:os-patient',
  pg_temp.start_for_account('Patient Group'), false);
select pg_temp.staff_case('6g a hospital-sounding name is refused here too', 'name_not_allowed', 'synthetic:os-doctor',
  pg_temp.start_for_account('Federal Medical Outreach'), false);
select pg_temp.auth_case('6h the public sign-up still refuses the nurse''s email', 'email_registered',
  pg_temp.start_signup('8', 'os-nurse@example.invalid', 'Nurse Group Two'), false);

-- 10. Outreach invitations.
create function pg_temp.invite(invitation_label text, name text, email text) returns text language sql as $$
  select format('select result from identity.create_outreach_invitation(%L, %L, %L, %L)', pg_temp.id(invitation_label),
    name, email, pg_temp.hex('link-' || invitation_label)) $$;
create function pg_temp.organiser1(case_name text, expected text, statement text, keep boolean default true)
returns void language sql as $$
  select pg_temp.staff_case(case_name, expected, pg_temp.subject_of('acct1'), statement, keep, 'query',
    pg_temp.id('fac1'), pg_temp.id('mem1')) $$;
insert into os_ids values ('inv1', gen_random_uuid()), ('inv2', gen_random_uuid()), ('inv3', gen_random_uuid());
select pg_temp.organiser1('7a the organiser invites a new helper', 'created',
  pg_temp.invite('inv1', 'Gift Helper', 'Gift.Helper@example.invalid'));
select pg_temp.organiser1('7b the same email again', 'already_invited',
  pg_temp.invite('inv3', 'Gift Helper', 'gift.helper@example.invalid'), false);
select pg_temp.auth_case('7c a wrong link token shows nothing', 'invalid',
  format('select result from identity.preview_outreach_invitation(%L, %L)', pg_temp.id('inv1'), pg_temp.hex('wrong')));
select pg_temp.auth_case('7d the link shows the group to a new helper', 'ready Lagos Island Health Volunteers new',
  format($s$select result || ' ' || group_name || ' ' || account_case from identity.preview_outreach_invitation(%L, %L)$s$,
    pg_temp.id('inv1'), pg_temp.hex('link-inv1')));
-- The group's place is switched off, without the group being paused: the link isn't used up, and works when it is on again.
create function pg_temp.place(is_on boolean) returns void language plpgsql as $$
begin
  set local session_replication_role = replica;
  update identity.facilities set active = is_on, lifecycle_status = case when is_on then 'verified' else 'suspended' end
   where id = pg_temp.id('fac1')::uuid;
  set local session_replication_role = origin;
end $$;
create function pg_temp.organisation(is_on boolean) returns void language plpgsql as $$
begin
  set local session_replication_role = replica;
  update identity.organizations set active = is_on where id = pg_temp.id('org1')::uuid;
  set local session_replication_role = origin;
end $$;
select pg_temp.place(false);
select pg_temp.auth_case('7d2 with the place switched off the link says so', 'group_unavailable',
  format('select result from identity.preview_outreach_invitation(%L, %L)', pg_temp.id('inv1'), pg_temp.hex('link-inv1')));
select pg_temp.auth_case('7d3 and nobody joins with a new password', 'group_unavailable',
  format('select result from identity.accept_outreach_invitation_with_password(%L, %L, %L)',
    pg_temp.id('inv1'), pg_temp.hex('link-inv1'), pg_temp.password_hash()));
select pg_temp.auth_case('7d4 a wrong link token still shows nothing', 'invalid',
  format('select result from identity.preview_outreach_invitation(%L, %L)', pg_temp.id('inv1'), pg_temp.hex('wrong')));
select pg_temp.os_case('7d5 the invitation is still waiting', 'pending', session_user::text, null, null, null, null,
  format('select status from identity.outreach_invitations where id = %L', pg_temp.id('inv1')), false, 'query');
select pg_temp.place(true);
select pg_temp.organisation(false);
select pg_temp.auth_case('7d6 the same with its organisation switched off', 'group_unavailable',
  format('select result from identity.preview_outreach_invitation(%L, %L)', pg_temp.id('inv1'), pg_temp.hex('link-inv1')));
select pg_temp.organisation(true);
select pg_temp.auth_case('7d7 switched on again, the same link is good', 'ready',
  format('select result from identity.preview_outreach_invitation(%L, %L)', pg_temp.id('inv1'), pg_temp.hex('link-inv1')));
select pg_temp.auth_case('7e the helper sets a password and joins', 'rows 2',
  format($s$insert into pg_temp.os_ids (label, id)
    select unnest(array['acct3', 'mem3']), unnest(array[account_id, membership_id])
      from identity.accept_outreach_invitation_with_password(%L, %L, %L) where result = 'ready'$s$,
    pg_temp.id('inv1'), pg_temp.hex('link-inv1'), pg_temp.password_hash()), true, 'count');
select pg_temp.auth_case('7f the link cannot be used twice', 'used',
  format('select result from identity.accept_outreach_invitation_with_password(%L, %L, %L)',
    pg_temp.id('inv1'), pg_temp.hex('link-inv1'), pg_temp.password_hash()), false);
select pg_temp.os_case('7g the helper holds outreach_volunteer only', 'outreach_volunteer', session_user::text, null, null, null, null,
  format('select string_agg(role_code, %L) from auth.account_roles where account_id = %L and revoked_at is null', ',',
    pg_temp.id('acct3')), false, 'query');
select pg_temp.staff_case('7h a helper cannot invite', '42501: OUTREACH_ORGANISER_PERMISSION_DENIED',
  pg_temp.subject_of('acct3'), pg_temp.invite('inv3', 'Someone Else', 'someone@example.invalid'), false, 'query',
  pg_temp.id('fac1'), pg_temp.id('mem3'));
-- A helper registers into a campaign they are a member of (0115's member-lock
-- policy lets their FOR SHARE through) but cannot create or change campaigns.
-- Accepting put them in the group's open campaign (0178); the organiser adds
-- nobody by hand.
select pg_temp.outreach_case('7p the helper is in the campaign from the moment they accepted', 'enumerator',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  format('select role from outreach.campaign_members where campaign_id = %L and membership_id = %L',
    pg_temp.id('camp1'), pg_temp.id('mem3')), false, 'query');
insert into os_ids values ('case3', gen_random_uuid());
select pg_temp.outreach_case('7q the helper registers a person with consent', 'ok',
  pg_temp.subject_of('acct3'), pg_temp.id('fac1'), pg_temp.id('mem3'),
  replace(replace(pg_temp.registration(pg_temp.id('case3'), pg_temp.id('camp1'), 40, null), pg_temp.id('acct1'), pg_temp.id('acct3')),
    pg_temp.id('mem1'), pg_temp.id('mem3')) || '; '
  || replace(replace(pg_temp.consent(pg_temp.id('case3'), 'self_ticked', null), pg_temp.id('acct1'), pg_temp.id('acct3')),
    pg_temp.id('mem1'), pg_temp.id('mem3')) || '; set constraints outreach.outreach_registration_consent_required immediate; set constraints outreach.outreach_registration_consent_required deferred');
select pg_temp.outreach_case('7r the helper cannot create a campaign',
  '42501: new row violates row-level security policy for table "campaigns"',
  pg_temp.subject_of('acct3'), pg_temp.id('fac1'), pg_temp.id('mem3'),
  format($s$insert into outreach.campaigns (facility_id, created_by_account_id, created_by_membership_id, name, services,
      starts_at) values (%L, %L, %L, 'Helper Campaign', array['registration']::text[], clock_timestamp())$s$,
    pg_temp.id('fac1'), pg_temp.id('acct3'), pg_temp.id('mem3')));
select pg_temp.outreach_case('7s the helper cannot close the campaign', '42501: Outreach campaign admin is required',
  pg_temp.subject_of('acct3'), pg_temp.id('fac1'), pg_temp.id('mem3'),
  format($s$update outreach.campaigns set status = 'closed', row_version = row_version + 1 where id = %L$s$, pg_temp.id('camp1')));
select pg_temp.outreach_case('7v the organiser makes the helper an admin of the campaign', 'ok',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  format($s$delete from outreach.campaign_members where campaign_id = %L and membership_id = %L;
    insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
      added_by_membership_id) values (%L, %L, %L, 'admin', %L, %L)$s$,
    pg_temp.id('camp1'), pg_temp.id('mem3'),
    pg_temp.id('camp1'), pg_temp.id('fac1'), pg_temp.id('mem3'), pg_temp.id('acct1'), pg_temp.id('mem1')), true);
select pg_temp.outreach_case('7w a helper who is a campaign admin still cannot change the campaign',
  '42501: new row violates row-level security policy for table "campaigns"',
  pg_temp.subject_of('acct3'), pg_temp.id('fac1'), pg_temp.id('mem3'),
  format($s$update outreach.campaigns set name = 'Renamed By Helper', status = 'closed', row_version = row_version + 1
     where id = %L$s$, pg_temp.id('camp1')));
insert into os_ids values ('case4', gen_random_uuid());
select pg_temp.outreach_case('7x the helper admin still registers a person with consent', 'ok',
  pg_temp.subject_of('acct3'), pg_temp.id('fac1'), pg_temp.id('mem3'),
  replace(replace(pg_temp.registration(pg_temp.id('case4'), pg_temp.id('camp1'), 35, null), pg_temp.id('acct1'), pg_temp.id('acct3')),
    pg_temp.id('mem1'), pg_temp.id('mem3')) || '; '
  || replace(replace(pg_temp.consent(pg_temp.id('case4'), 'self_ticked', null), pg_temp.id('acct1'), pg_temp.id('acct3')),
    pg_temp.id('mem1'), pg_temp.id('mem3')) || '; set constraints outreach.outreach_registration_consent_required immediate; set constraints outreach.outreach_registration_consent_required deferred');
select pg_temp.organiser1('7i the organiser invites the hospital doctor', 'created',
  pg_temp.invite('inv2', 'Ada Doctor', 'os-doctor@example.invalid'));
select pg_temp.auth_case('7j a password cannot be set for an email that has a login', 'sign_in_required',
  format('select result from identity.accept_outreach_invitation_with_password(%L, %L, %L)',
    pg_temp.id('inv2'), pg_temp.hex('link-inv2'), pg_temp.password_hash()), false);
select pg_temp.staff_case('7k another login cannot accept it', 'email_mismatch', 'synthetic:os-nurse',
  format('select result from identity.accept_outreach_invitation_for_account(%L, %L)', pg_temp.id('inv2'),
    pg_temp.hex('link-inv2')), false);
select pg_temp.staff_case('7l the doctor accepts with the same login', 'ready', 'synthetic:os-doctor',
  format('select result from identity.accept_outreach_invitation_for_account(%L, %L)', pg_temp.id('inv2'),
    pg_temp.hex('link-inv2')));
insert into os_ids select 'memdoc', membership.id from identity.staff_facility_memberships membership
 where membership.account_id = '0e010000-0000-4000-8000-000000000001' and membership.facility_id = pg_temp.id('fac1')::uuid;
select pg_temp.outreach_case('7s2 the organiser takes the doctor, who joined on accepting (0178), out of the campaign', 'rows 1',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'),
  format('delete from outreach.campaign_members where campaign_id = %L and membership_id = %L', pg_temp.id('camp1'),
    pg_temp.id('memdoc')), true, 'count');
select pg_temp.outreach_case('7t a group member outside the campaign sees no registration', 'none',
  'synthetic:os-doctor', pg_temp.id('fac1'), pg_temp.id('memdoc'),
  'select full_name from outreach.registration_cases', false, 'query');
select pg_temp.outreach_case('7u nor any consent row (guardian names stay hidden)', 'none',
  'synthetic:os-doctor', pg_temp.id('fac1'), pg_temp.id('memdoc'),
  'select registration_case_id::text || guardian_name || method from outreach.registration_consents', false, 'query');
select pg_temp.os_case('7m the doctor keeps the hospital role and helps the group', 'doctor,outreach_volunteer',
  session_user::text, null, null, null, null,
  $s$select string_agg(role_code, ',' order by role_code) from auth.account_roles
      where account_id = '0e010000-0000-4000-8000-000000000001' and revoked_at is null$s$, false, 'query');
select pg_temp.organiser1('7n the team panel', 'invitation:0 member:3',
  $s$select string_agg(entry_kind || ':' || n, ' ' order by entry_kind) from (
      select entry_kind, count(*) as n from identity.list_outreach_team() group by entry_kind
      union all select 'invitation', 0 where not exists (select 1 from identity.list_outreach_team() where entry_kind = 'invitation')) t$s$,
  false);
-- A patient's Health ID login cannot help a group yet: every path says so.
insert into os_ids values ('inv4', gen_random_uuid());
select pg_temp.organiser1('7y the organiser invites a patient''s email', 'created',
  pg_temp.invite('inv4', 'Dayo Patient', 'os-patient@example.invalid'));
select pg_temp.auth_case('7z the link tells a patient login it cannot help yet', 'ready patient_login',
  format($s$select result || ' ' || account_case from identity.preview_outreach_invitation(%L, %L)$s$,
    pg_temp.id('inv4'), pg_temp.hex('link-inv4')));
select pg_temp.auth_case('7za no password is set for a patient login', 'patient_login',
  format('select result from identity.accept_outreach_invitation_with_password(%L, %L, %L)',
    pg_temp.id('inv4'), pg_temp.hex('link-inv4'), pg_temp.password_hash()), false);
select pg_temp.staff_case('7zb nor can the signed-in patient login accept', 'patient_login', 'synthetic:os-patient',
  format('select result from identity.accept_outreach_invitation_for_account(%L, %L)', pg_temp.id('inv4'),
    pg_temp.hex('link-inv4')), false);

-- Abuse guards (the email names the group, which the organiser chooses).
select pg_temp.organiser1('7o 30 invitations a day is the most, cancelled ones included', '27 too_many_today',
  $s$select (select count(*) from (select identity.create_outreach_invitation(gen_random_uuid(), 'Helper Number',
        'helper' || n || '@example.invalid', encode(sha256(convert_to('cap' || n, 'UTF8')), 'hex')) from generate_series(1, 27) n) made)::text
      || ' ' || (select result from identity.create_outreach_invitation(gen_random_uuid(), 'One Too Many', 'toomany@example.invalid',
        encode(sha256(convert_to('cap-over', 'UTF8')), 'hex')))$s$, false);
-- 49 invitations made two days ago, still waiting: with inv4, 50 pending.
set local session_replication_role = replica;
insert into identity.outreach_invitations (id, organization_id, facility_id, invited_by_account_id, invited_by_membership_id,
  invitee_name, invitee_email, link_token_hmac, expires_at, created_at)
select gen_random_uuid(), pg_temp.id('org1')::uuid, pg_temp.id('fac1')::uuid, pg_temp.id('acct1')::uuid,
  pg_temp.id('mem1')::uuid, 'Older Helper', 'older' || n || '@example.invalid', pg_temp.hex('older-' || n),
  clock_timestamp() + interval '5 days', clock_timestamp() - interval '2 days'
from generate_series(1, 49) n;
set local session_replication_role = origin;
select pg_temp.organiser1('7o2 50 pending invitations is the most', 'too_many_pending',
  $s$select result from identity.create_outreach_invitation(gen_random_uuid(), 'One Too Many', 'toomany@example.invalid',
      encode(sha256(convert_to('cap-over', 'UTF8')), 'hex'))$s$, false);
delete from identity.outreach_invitations where invitee_name = 'Older Helper';
-- Invite, cancel, invite again: one address gets at most 3 invitation emails a day.
create function pg_temp.invite_cancel_loop(times integer) returns text language plpgsql as $$
declare
  answers text := '';
  made record;
begin
  for n in 1 .. times loop
    select * into made from identity.create_outreach_invitation(gen_random_uuid(), 'Pat Recipient',
      'pat.recipient@example.invalid', encode(sha256(convert_to('loop' || n, 'UTF8')), 'hex'));
    answers := answers || made.result || ':' || made.dispatch || ' ';
    perform identity.revoke_outreach_invitation(made.invitation_id);
  end loop;
  return btrim(answers);
end $$;
-- Ten emails that could not be delivered pause the group's invitations for the day.
create function pg_temp.failed_deliveries(times integer) returns text language plpgsql as $$
declare
  made record;
begin
  for n in 1 .. times loop
    select * into made from identity.create_outreach_invitation(gen_random_uuid(), 'Wrong Address',
      'wrong' || n || '@example.invalid', encode(sha256(convert_to('bounce' || n, 'UTF8')), 'hex'));
    perform identity.record_outreach_invitation_delivery(made.invitation_id, 'definitive_failure');
  end loop;
  return (select result from identity.create_outreach_invitation(gen_random_uuid(), 'After The Bounces',
    'after.bounces@example.invalid', encode(sha256(convert_to('bounce-after', 'UTF8')), 'hex')));
end $$;
grant execute on function pg_temp.invite_cancel_loop(integer), pg_temp.failed_deliveries(integer) to public;
select pg_temp.organiser1('7o3 a fourth invitation email to one address in a day is not sent',
  'created:true created:true created:true created:false', 'select pg_temp.invite_cancel_loop(4)', false);
select pg_temp.organiser1('7o4 sending pauses after 10 undeliverable emails', 'sending_paused',
  'select pg_temp.failed_deliveries(10)', false);
select pg_temp.organiser1('7o5 a delivery is recorded once', 'recorded not_found',
  format($s$select identity.record_outreach_invitation_delivery(%L, 'accepted') || ' '
      || identity.record_outreach_invitation_delivery(%L, 'accepted')$s$, pg_temp.id('inv4'), pg_temp.id('inv4')), false);
select pg_temp.organiser1('7o6 an unknown outcome is refused', '22023: OUTREACH_INVITATION_INVALID',
  format($s$select identity.record_outreach_invitation_delivery(%L, 'bounced')$s$, pg_temp.id('inv4')), false);
select pg_temp.staff_case('7o7 a helper cannot record a delivery', '42501: OUTREACH_ORGANISER_PERMISSION_DENIED',
  pg_temp.subject_of('acct3'), format($s$select identity.record_outreach_invitation_delivery(%L, 'accepted')$s$,
    pg_temp.id('inv4')), false, 'query', pg_temp.id('fac1'), pg_temp.id('mem3'));

-- 11. Support's campaign rescue (the nurse's group).
insert into os_ids values ('camp2', gen_random_uuid());
select pg_temp.outreach_case('8a the nurse creates a campaign in their group', 'ok',
  'synthetic:os-nurse', pg_temp.id('fac2'), pg_temp.id('mem2'),
  format($s$insert into outreach.campaigns (id, facility_id, created_by_account_id, created_by_membership_id, name, services,
      starts_at) values (%L, %L, '0e010000-0000-4000-8000-000000000002', %L, 'Church Hall Day', array['registration']::text[],
      clock_timestamp())$s$, pg_temp.id('camp2'), pg_temp.id('fac2'), pg_temp.id('mem2')), true);
select pg_temp.staff_case('8b support appoints the nurse admin of the campaign', 'appointed', 'synthetic:os-support',
  format($s$select identity.admin_appoint_outreach_campaign_admin(%L, %L, 'Only admin left the group')$s$,
    pg_temp.id('camp2'), pg_temp.id('mem2')));
select pg_temp.staff_case('8c a membership of another group cannot be appointed', '23514: OUTREACH_CAMPAIGN_ADMIN_NOT_ELIGIBLE',
  'synthetic:os-support', format($s$select identity.admin_appoint_outreach_campaign_admin(%L, %L, 'Wrong group member')$s$,
    pg_temp.id('camp2'), pg_temp.id('mem1')), false);
select pg_temp.staff_case('8d support closes the campaign', 'closed', 'synthetic:os-support',
  format($s$select identity.admin_close_outreach_campaign(%L, 1, 'Organiser asked us to close it')$s$, pg_temp.id('camp2')));
select pg_temp.staff_case('8e a hospital campaign is not support''s to close here', 'P0002: OUTREACH_CAMPAIGN_NOT_FOUND',
  'synthetic:os-support', $s$select identity.admin_close_outreach_campaign('0e070000-0000-4000-8000-000000000001', 2,
    'Not an outreach group campaign')$s$, false);
select pg_temp.staff_case('8f a doctor cannot use support''s rescue', '42501: ADMIN_PERMISSION_DENIED', 'synthetic:os-doctor',
  format($s$select identity.admin_close_outreach_campaign(%L, 1, 'Not support at all')$s$, pg_temp.id('camp2')), false);
select pg_temp.os_case('8g no support run is left behind', '0', session_user::text, null, null, null, null,
  'select count(*)::text from outreach.privileged_runs', false, 'query');

-- 12. Suspension. A sign-up with the first group's contact phone is started
-- and verified first.
insert into os_ids select 'signupP', gen_random_uuid();
select pg_temp.auth_case('9-1 a sign-up with the first group''s phone, before the suspension', 'started verified',
  format($s$select identity.start_outreach_organiser_signup(%L::uuid, %L, 'late.starter@example.invalid', 'Late Starter',
      'Late Starter Friends', 'individual', null, %L, decode(repeat('ab', 32), 'hex'), 'k1', %L, %L)
      || ' ' || identity.verify_outreach_organiser_email(%L, %L, %L)$s$,
    pg_temp.id('signupP'), pg_temp.hex('token-P'), pg_temp.hex('phone-1'), pg_temp.hex('network-P'), pg_temp.hex('code-P'),
    pg_temp.id('signupP'), pg_temp.hex('token-P'), pg_temp.hex('code-P')));
select pg_temp.staff_case('9a support suspends the first group', 'suspended 3', 'synthetic:os-support',
  format($s$select status || ' ' || revoked_roles from identity.admin_suspend_outreach_organiser(%L, 1,
    'Reported for collecting numbers under a false name')$s$, pg_temp.id('org1')));
select pg_temp.outreach_case('9b the organiser can no longer read or change anything', 'none',
  pg_temp.subject_of('acct1'), pg_temp.id('fac1'), pg_temp.id('mem1'), 'select name from outreach.campaigns', false, 'query');
select pg_temp.owner_case('9c no role can be granted at a suspended group', 'P0001: OUTREACH_ORGANISER_SUSPENDED',
  format($s$insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
    values (gen_random_uuid(), %L, 'outreach_volunteer', 'facility', %L, %L, 'Synthetic forbidden grant')$s$,
    pg_temp.id('acct3'), pg_temp.id('mem3'), pg_temp.id('fac1')));
select pg_temp.os_case('9d the doctor keeps the hospital role after the group''s suspension', 'doctor',
  session_user::text, null, null, null, null,
  $s$select string_agg(role_code, ',' order by role_code) from auth.account_roles
      where account_id = '0e010000-0000-4000-8000-000000000001' and revoked_at is null$s$, false, 'query');
select pg_temp.staff_case('9e the suspended organiser cannot start a new group', 'suspended', pg_temp.subject_of('acct1'),
  pg_temp.start_for_account('Fresh Start Volunteers'), false);
create function pg_temp.start_for_account_phone(group_name text, phone_label text) returns text language sql as $$
  select format($s$select result || case when organization_id is not null then ' true' else '' end
      from identity.activate_outreach_organiser_for_account(%L, 'individual', null, '2026-11-01', %L,
        decode(repeat('cd', 32), 'hex'), 'k1')$s$, group_name, pg_temp.hex(phone_label)) $$;
select pg_temp.staff_case('9f nor can another login with the suspended group''s phone', 'suspended', 'synthetic:os-doctor',
  pg_temp.start_for_account_phone('Fresh Start Volunteers', 'phone-1'), false);
select pg_temp.staff_case('9g a helper of the suspended group may start their own, with their own phone', 'started true',
  'synthetic:os-doctor', pg_temp.start_for_account_phone('Ada Street Checks', 'phone-doctor'), false);
select pg_temp.auth_case('9h the public sign-up refuses the suspended group''s phone', 'suspended',
  pg_temp.start_signup('1', 'fresh.start@example.invalid', 'Fresh Start Volunteers'), false);
select pg_temp.auth_case('9i a sign-up started earlier with that phone cannot be activated', 'P0001: OUTREACH_ORGANISER_SUSPENDED',
  format('select 1 from identity.activate_outreach_organiser(%L, %L, %L, %L)', pg_temp.id('signupP'),
    pg_temp.hex('token-P'), pg_temp.password_hash(), '2026-11-01'), false);

-- 13. Result.
do $$
declare failed text;
begin
  select string_agg(format('%s: expected [%s] got [%s]', name, expected, coalesce(actual, 'null')), E'\n' order by seq)
    into failed from pg_temp.os_cases where actual is distinct from expected;
  if failed is not null then
    raise exception E'Outreach organiser sign-up suite failed:\n%', failed;
  end if;
  raise notice 'Outreach organiser sign-up suite: % cases passed', (select count(*) from pg_temp.os_cases);
end $$;

rollback;

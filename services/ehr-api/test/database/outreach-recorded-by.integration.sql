\set ON_ERROR_STOP on
-- Outreach "Recorded by" (0224): who first recorded and last changed a
-- registration's sensitive results, by name (outreach.sensitive_test_people),
-- and which campaigns have nobody left who can see their unfinished
-- follow-ups (outreach.sensitive_follow_ups_unattended). Rollback-only.
-- Fictional people and places only; ids start 5d0.
--   1. who gets the names: a member of the campaign who may read the results,
--      or anyone who may for a registration in no campaign; not a non-member,
--      another facility, or anyone without the code. Someone who has left is
--      still named;
--   2. a campaign is unattended when nobody still active in it may read the
--      results: left, taken off the staff, disabled, on hold, without the
--      role, or only a receptionist; a closed campaign too; never one with
--      nothing open;
--   3. what counts as open is the "Follow-up needed" list's rule: every state
--      of the three follow-up fields (outreach-sensitive-follow-ups suite);
--   4. who may call them, and the retention run left closed;
--   5. the same people refused by the functions' own checks, under an owner
--      whom row-level security does not hold (a database migrated by a
--      superuser), where the policies refuse nobody;
--   6. the hospital's own administrator (outreach.session_is_hospital_admin)
--      sees who is in a campaign and adds a clinician or nurse to it
--      (outreach.campaign_clinicians, outreach.add_campaign_clinician), and
--      nobody else does, nor adds anybody else.
--
-- The functions are SECURITY DEFINER over tables that force row-level
-- security on their owner too. In production that owner is neither a superuser
-- nor BYPASSRLS, so a function that forgot it would answer nothing there and
-- say nothing. To prove them wherever the suite runs, they run here under an
-- owner that bypasses nothing: the database's own when it is one, otherwise
-- (CI migrates as a superuser) a role made in this transaction with what they
-- use, to which they are lent until the ROLLBACK.
--
-- Fixtures are inserted with session_replication_role = replica. Every case
-- then runs as the production Outreach runtime role in the context
-- outreach-api's transactions set. The suite fails at the end listing every
-- case whose outcome differs.
begin;

-- 0. The functions' owner: neither a superuser nor BYPASSRLS.
do $$
declare
  owner_role oid := (select proowner from pg_proc where oid = 'outreach.sensitive_follow_ups_unattended()'::regprocedure);
begin
  if (select proowner from pg_proc where oid = 'outreach.sensitive_test_people(uuid)'::regprocedure) <> owner_role
     or (select relowner from pg_class where oid = 'outreach.campaigns'::regclass) <> owner_role then
    raise exception 'the functions of 0224 are not owned as the outreach tables are';
  end if;
  if (select rolsuper or rolbypassrls from pg_roles where oid = owner_role) then
    create role outreach_0224_suite_owner nologin nosuperuser nobypassrls noinherit;
    grant usage on schema outreach, platform, auth, identity to outreach_0224_suite_owner;
    grant select on outreach.campaigns, outreach.campaign_members, outreach.registration_cases,
      outreach.registration_sensitive_tests, identity.staff, identity.staff_facility_memberships, auth.accounts,
      auth.account_roles, auth.roles to outreach_0224_suite_owner;
    grant insert on outreach.campaign_members to outreach_0224_suite_owner;
    grant select, insert, delete on outreach.privileged_runs to outreach_0224_suite_owner;
    grant execute on function outreach.context_allows(uuid, text), outreach.session_campaign_pairs(),
      outreach.privileged_run_active(text), outreach.begin_privileged_run(text), outreach.end_privileged_run(),
      auth.membership_has_permission(text, uuid, uuid, text), auth.account_id_for_subject(text),
      outreach.organiser_tenant_state(uuid)
      to outreach_0224_suite_owner;
    alter function outreach.sensitive_test_people(uuid) owner to outreach_0224_suite_owner;
    alter function outreach.sensitive_follow_ups_unattended() owner to outreach_0224_suite_owner;
    alter function outreach.session_is_hospital_admin() owner to outreach_0224_suite_owner;
    alter function outreach.campaign_clinicians(uuid, uuid) owner to outreach_0224_suite_owner;
    alter function outreach.add_campaign_clinician(uuid, uuid, text) owner to outreach_0224_suite_owner;
    raise notice 'outreach-recorded-by: the functions are lent to outreach_0224_suite_owner (owner % bypasses RLS)',
      owner_role::regrole;
  else
    raise notice 'outreach-recorded-by: the functions run as their owner %', owner_role::regrole;
  end if;
end $$;

-- Fixtures. Hospital H (5d00...02): campaign 1 with clinician A (n=1), nurse B (n=2), receptionist C (n=3) and nurse E
-- (n=5), who has left; clinician D (n=4), in no campaign. Hospital H2 (5d00...12): clinician F (n=6) in campaign 2.
-- Hospital U (5d00...22), for the unattended campaigns: clinician G (n=7), in none of them, receptionist H (n=8), nurse I
-- (n=9), and six nurses who can no longer read a result (n=10-15). Outreach group O (5d00...32): organiser J (n=16) and
-- volunteer K (n=17), who has left. Clinic L (5d00...42), for the rule: clinician L (n=18).
set local session_replication_role = replica;
create function pg_temp.fid(kind text, n integer) returns uuid language sql immutable as $$
  select ('5d' || kind || '0000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
grant execute on function pg_temp.fid(text, integer) to public;
insert into identity.organizations (id, name, slug)
select pg_temp.fid('00', n), 'Recorded By ' || name, 'recorded-by-' || slug
  from (values (1, 'Hospital Group', 'hospital'), (11, 'Other Hospital Group', 'other-hospital'),
               (21, 'Third Hospital Group', 'third-hospital'), (31, 'Outreach Group', 'outreach-group'),
               (41, 'Clinic Group', 'clinic')) made(n, name, slug);
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
select pg_temp.fid('00', n + 1), pg_temp.fid('00', n), 'Recorded By Place ' || n, 'RECORDED-BY-' || n, 'Africa/Lagos', true,
       'verified' from (values (1), (11), (21), (31), (41)) made(n);
insert into identity.outreach_organisations (organization_id, facility_id, kind, display_name, organiser_account_id,
  contact_phone_lookup_hmac, contact_phone_ciphertext, contact_key_version, origin, terms_version, terms_accepted_at,
  status) values
  (pg_temp.fid('00', 31), pg_temp.fid('00', 32), 'group', 'Recorded By Outreach Group', pg_temp.fid('01', 16),
   repeat('d', 64), decode(repeat('de', 32), 'hex'), 'k1', 'existing_account', '2026-11-01', clock_timestamp(), 'active');
create temporary table rb_people (n integer primary key, name text, role_code text, place integer) on commit drop;
insert into rb_people values
  (1, 'Ada Clinician', 'clinician', 1), (2, 'Bayo Nurse', 'nurse', 1), (3, 'Chika Receptionist', 'receptionist', 1),
  (4, 'Dayo Clinician', 'clinician', 1), (5, 'Ebun Former', 'nurse', 1), (6, 'Femi Clinician', 'clinician', 11),
  (7, 'Gozie Clinician', 'clinician', 21), (8, 'Halima Receptionist', 'receptionist', 21), (9, 'Ife Nurse', 'nurse', 21),
  (10, 'Jide Left', 'nurse', 21), (11, 'Kemi Off Staff', 'nurse', 21), (12, 'Lola Disabled', 'nurse', 21),
  (13, 'Musa On Hold', 'nurse', 21), (14, 'Ngozi No Role', 'nurse', 21), (15, 'Obi Unverified', 'nurse', 21),
  (16, 'Pelumi Organiser', 'outreach_organiser', 31), (17, 'Rita Left', 'outreach_volunteer', 31),
  (18, 'Sade Clinician', 'clinician', 41);
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.fid('01', n), 'synthetic:rb-' || n, 'rb-' || n || '@example.invalid', name,
       case when n in (5, 12) then 'disabled' else 'active' end from rb_people;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active)
select pg_temp.fid('02', n), pg_temp.fid('01', n), name, 'rb-' || n || '@example.invalid',
       case when n = 15 then 'pending' else 'verified' end, role_code, n not in (5, 11) from rb_people;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active, migration_hold_reason)
select pg_temp.fid('03', n), pg_temp.fid('02', n), pg_temp.fid('01', n), pg_temp.fid('00', place), pg_temp.fid('00', place + 1),
       role_code, role_code, true, n not in (5, 10, 17), case when n = 13 then 'Synthetic: on hold' end from rb_people;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason,
  granted_at, revoked_at, revoked_by, revocation_reason)
select gen_random_uuid(), pg_temp.fid('01', n), role_code, 'facility', pg_temp.fid('03', n), pg_temp.fid('00', place + 1),
       'Synthetic recorded-by suite role', now() - interval '1 day', case when n in (5, 14) then now() end,
       case when n in (5, 14) then pg_temp.fid('01', n) end, case when n in (5, 14) then 'Synthetic: role taken back' end
  from rb_people;

-- A campaign c at a place with these members; a registration c in it, or in none, with one result.
create function pg_temp.campaign(c integer, at_place integer, campaign_name text, campaign_status text, variadic members integer[])
returns void language sql as $$
  insert into outreach.campaigns (id, facility_id, created_by_account_id, created_by_membership_id, name, services, status, starts_at)
  select pg_temp.fid('07', c), pg_temp.fid('00', at_place + 1), pg_temp.fid('01', n), pg_temp.fid('03', n), campaign_name,
         array['registration']::text[], campaign_status, now() - interval '1 day'
    from (select min(n) as n from pg_temp.rb_people where place = at_place) creator;
  insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id, added_by_membership_id)
  select pg_temp.fid('07', c), pg_temp.fid('00', at_place + 1), pg_temp.fid('03', n), 'enumerator', pg_temp.fid('01', n), pg_temp.fid('03', n)
    from unnest(members) member(n) where n is not null $$;
create function pg_temp.register(c integer, at_place integer, campaign integer) returns void language sql as $$
  insert into outreach.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, local_command_id,
    temporary_patient_id, full_name, sex, age_years, phone, campaign_id, created_at)
  select pg_temp.fid('08', c), pg_temp.fid('00', at_place + 1), pg_temp.fid('01', n), pg_temp.fid('03', n), gen_random_uuid(),
         'tmp_' || gen_random_uuid(), 'Fictional Person ' || c, 'female', 30, '+23480000' || lpad(c::text, 5, '0'),
         pg_temp.fid('07', campaign), now() - interval '2 hours'
    from (select min(n) as n from pg_temp.rb_people where place = at_place) creator $$;
create function pg_temp.tested(c integer, by_person integer, changed_by integer, test text, result text,
  given boolean default null, counselled boolean default null, referred text default null) returns void language sql as $$
  insert into outreach.registration_sensitive_tests (registration_case_id, facility_id, test, result, consented,
    result_given_in_person, posttest_counselled, referred_to, version, set_version, recorded_by_account_id,
    recorded_by_membership_id, updated_by_account_id, updated_by_membership_id, idempotency_key, request_sha256)
  select pg_temp.fid('08', c), pg_temp.fid('00', place + 1), test, result, false, given, counselled, referred, 1, 1,
         pg_temp.fid('01', by_person), pg_temp.fid('03', by_person), pg_temp.fid('01', changed_by), pg_temp.fid('03', changed_by),
         'recorded-by-suite-key-01', repeat('a', 64) from pg_temp.rb_people where n = by_person $$;
select pg_temp.campaign(1, 1, 'Campaign H', 'active', 1, 2, 3, 5), pg_temp.campaign(2, 11, 'Campaign H2', 'active', 6) \g /dev/null
-- Registration 1 (campaign 1): HIV recorded by nurse E and changed by nurse B, syphilis by clinician A. Registration 2 (no
-- campaign): by clinician A. Registration 3 at H2: by clinician F. Registration 4 (campaign 1): no result.
select pg_temp.register(1, 1, 1), pg_temp.register(2, 1, null), pg_temp.register(3, 11, 2), pg_temp.register(4, 1, 1) \g /dev/null
select pg_temp.tested(1, 5, 2, 'hiv', 'reactive'), pg_temp.tested(1, 1, 1, 'syphilis', 'non_reactive'),
       pg_temp.tested(2, 1, 1, 'genotype', 'AS'), pg_temp.tested(3, 6, 6, 'hiv', 'non_reactive') \g /dev/null
set local session_replication_role = origin;

create temporary table rb_cases (seq serial, name text primary key, expected text not null, actual text) on commit drop;
create function pg_temp.outcome(case_name text, expected text, actual text) returns void language sql as $$
  insert into pg_temp.rb_cases (name, expected, actual) values (case_name, expected, actual) $$;
-- A statement as person n through the Outreach runtime, in the context outreach-api's transactions set: its one value
-- (query) or its row count (else), or the SQLSTATE and message.
create function pg_temp.as_person(person integer, statement text, at_place integer default null,
  purpose text default 'direct-care', query boolean default true, runs_as text default 'hid_outreach_api_runtime',
  membership integer default null)
returns text language plpgsql as $$
declare answer text; affected bigint;
begin
  perform set_config('app.actor_subject', 'synthetic:rb-' || person, true),
          set_config('app.facility_id', pg_temp.fid('00', 1 + coalesce(at_place,
            (select place from pg_temp.rb_people where n = person)))::text, true),
          set_config('app.membership_id', pg_temp.fid('03', coalesce(membership, person))::text, true),
          set_config('app.correlation_id', 'outreach-recorded-by-suite', true),
          set_config('app.purpose_of_use', purpose, true);
  execute format('set local role %I', runs_as);
  begin
    if query then execute statement into answer;
    else execute statement; get diagnostics affected = row_count; answer := 'rows ' || affected; end if;
  exception when others then answer := sqlstate || ': ' || sqlerrm; end;
  reset role;
  return answer;
end $$;
-- The names registration c's results answer person n, and the campaigns answered as unattended, in the order answered.
create function pg_temp.names(person integer, c integer, at_place integer default null, purpose text default 'direct-care')
returns text language sql as $$
  select pg_temp.as_person(person, format('select coalesce(string_agg(right(membership_id::text, 2) || '' '' || display_name, '', ''
      order by display_name), ''none'') from outreach.sensitive_test_people(%L)', pg_temp.fid('08', c)), at_place, purpose) $$;
create function pg_temp.unattended(person integer, at_place integer default null, purpose text default 'direct-care')
returns text language sql as $$
  select pg_temp.as_person(person, 'select coalesce(string_agg(campaign_name, '', '' order by position), ''none'')
    from (select row_number() over () as position, page.* from outreach.sensitive_follow_ups_unattended() page) answered',
    at_place, purpose) $$;

-- 1. Who gets the names.
select pg_temp.outcome('1a a clinician of the campaign: who first recorded and who last changed each result, one row a person, '
    || 'the nurse who has left still named', '01 Ada Clinician, 02 Bayo Nurse, 05 Ebun Former', pg_temp.names(1, 1));
select pg_temp.outcome('1b so does its nurse', '01 Ada Clinician, 02 Bayo Nurse, 05 Ebun Former', pg_temp.names(2, 1));
select pg_temp.outcome('1c its receptionist, without the code: nobody', 'none', pg_temp.names(3, 1));
select pg_temp.outcome('1d a clinician outside the campaign: nobody', 'none', pg_temp.names(4, 1));
select pg_temp.outcome('1e but the names of a registration in no campaign', '01 Ada Clinician', pg_temp.names(4, 2));
select pg_temp.outcome('1f which the receptionist does not get either', 'none', pg_temp.names(3, 2));
select pg_temp.outcome('1g another hospital''s clinician: nobody', 'none/none',
  pg_temp.names(6, 1) || '/' || pg_temp.names(6, 2));
select pg_temp.outcome('1h nor when naming hospital H', 'none/none', pg_temp.names(6, 1, 1) || '/' || pg_temp.names(6, 2, 1));
select pg_temp.outcome('1i but its own campaign''s', '06 Femi Clinician', pg_temp.names(6, 3));
select pg_temp.outcome('1j the nurse who has left: nobody', 'none', pg_temp.names(5, 1));
select pg_temp.outcome('1k outside direct care: nobody', 'none', pg_temp.names(1, 1, purpose => 'healthcare-operations'));
select pg_temp.outcome('1l a registration with no result, one that does not exist and none at all', 'none/none/none',
  pg_temp.names(1, 4) || '/' || pg_temp.names(1, 99) || '/' || pg_temp.names(1, null));
select pg_temp.outcome('1m a clinician of the campaign changes the HIV result', 'rows 1', pg_temp.as_person(1, format(
  'update outreach.registration_sensitive_tests set result_given_in_person = true, version = version + 1,
     set_version = set_version + 1, updated_by_account_id = %L, updated_by_membership_id = %L, idempotency_key = %L,
     request_sha256 = %L where registration_case_id = %L and test = ''hiv''', pg_temp.fid('01', 1), pg_temp.fid('03', 1),
  'recorded-by-suite-key-02', repeat('b', 64), pg_temp.fid('08', 1)), query => false));
select pg_temp.outcome('1n who first recorded it stays named, and who last changed it is now that clinician',
  '01 Ada Clinician, 05 Ebun Former', pg_temp.names(1, 1));

-- 2. Which campaigns are unattended, at hospital U: one registration each (the campaign's number), its result reactive with
-- nothing recorded after it, but for 31 (finished), 32 (non-reactive) and 33 (nobody registered).
set local session_replication_role = replica;
select pg_temp.campaign(c, 21, name, status, variadic members) from (values
  (21, 'C01 a nurse', 'active', array[9]), (22, 'C02 a receptionist and a nurse', 'active', array[8, 9]),
  (23, 'C03 only a receptionist', 'active', array[8]), (24, 'C04 all have left', 'active', array[10]),
  (25, 'C05 off the staff', 'active', array[11]), (26, 'C06 account disabled', 'active', array[12]),
  (27, 'C07 on hold', 'active', array[13]), (28, 'C08 role taken back', 'active', array[14]),
  (29, 'C09 not verified', 'active', array[15]), (30, 'c10 closed, all have left', 'closed', array[8, 10, 11, 12, 13, 14, 15]),
  (31, 'C11 nothing open: finished', 'active', array[10]), (32, 'C12 nothing open: not reactive', 'active', array[10]),
  (33, 'C13 nobody registered', 'active', array[10]), (34, 'C14 closed, with a nurse', 'closed', array[9]),
  (35, 'C15 no member at all', 'active', array[null::integer])) made(c, name, status, members) \g /dev/null
select pg_temp.register(c, 21, c) from generate_series(21, 35) c where c <> 33 \g /dev/null
select pg_temp.tested(c, 7, 7, 'hiv', 'reactive') from generate_series(21, 35) c where c not in (31, 32, 33) \g /dev/null
select pg_temp.tested(31, 7, 7, 'hiv', 'reactive', true, true, 'Fictional Clinic'),
       pg_temp.tested(32, 7, 7, 'hiv', 'non_reactive') \g /dev/null
-- One in no campaign, unfinished too: everyone with the code sees it, so it is nobody's to report.
select pg_temp.register(36, 21, null), pg_temp.tested(36, 7, 7, 'hiv', 'reactive') \g /dev/null
set local session_replication_role = origin;
create function pg_temp.at_u() returns text language sql immutable as $$
  select 'C03 only a receptionist, C04 all have left, C05 off the staff, C06 account disabled, C07 on hold, '
    || 'C08 role taken back, C09 not verified, c10 closed, all have left, C15 no member at all' $$;
select pg_temp.outcome('2a a clinician in none of the campaigns: those with nobody who may read a result, by name',
  pg_temp.at_u(), pg_temp.unattended(7));
select pg_temp.outcome('2b so does the nurse who attends some', pg_temp.at_u(), pg_temp.unattended(9));
select pg_temp.outcome('2c none of whose registrations that clinician can see', '0', pg_temp.as_person(7,
  'select count(*) from outreach.registration_cases where campaign_id is not null'));
select pg_temp.outcome('2d the receptionist, without the code: nothing', 'none', pg_temp.unattended(8));
select pg_temp.outcome('2e nor do those who have left, are off the staff, disabled, on hold, without the role or not verified',
  'none none none none none none', concat_ws(' ', pg_temp.unattended(10), pg_temp.unattended(11), pg_temp.unattended(12),
    pg_temp.unattended(13), pg_temp.unattended(14), pg_temp.unattended(15)));
select pg_temp.outcome('2f another hospital''s clinician: nothing of U, by its own facility or by naming U', 'none/none',
  pg_temp.unattended(6) || '/' || pg_temp.unattended(6, 21));
select pg_temp.outcome('2g outside direct care: nothing', 'none', pg_temp.unattended(7, purpose => 'healthcare-operations'));
select pg_temp.outcome('2h hospital H''s campaign is attended', 'none', pg_temp.unattended(4));
select pg_temp.outcome('2i an answer holds a campaign''s id and name only', 'campaign_id,campaign_name|'
    || '5d070000-0000-4000-8000-000000000023', pg_temp.as_person(7,
  $q$select (select string_agg(key, ',' order by position) from json_object_keys((array_agg(row_to_json(page)))[1])
        with ordinality keys(key, position)) || '|' || min(campaign_id::text)
      from outreach.sensitive_follow_ups_unattended() page$q$));
set local session_replication_role = replica;
insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id, added_by_membership_id)
values (pg_temp.fid('07', 23), pg_temp.fid('00', 22), pg_temp.fid('03', 9), 'health_worker', pg_temp.fid('01', 9), pg_temp.fid('03', 9));
set local session_replication_role = origin;
select pg_temp.outcome('2j someone who may read results is added to one: it is attended',
  replace(pg_temp.at_u(), 'C03 only a receptionist, ', ''), pg_temp.unattended(7));
select pg_temp.outcome('2k and sees who waits there', '1', pg_temp.as_person(9, format(
  'select count(*) from outreach.registration_sensitive_tests where registration_case_id = %L', pg_temp.fid('08', 23))));
set local session_replication_role = replica;
update identity.staff_facility_memberships set active = false where id = pg_temp.fid('03', 9);
set local session_replication_role = origin;
select pg_temp.outcome('2l until they leave, with every campaign they were the last in',
  'C01 a nurse, C02 a receptionist and a nurse, ' || replace(pg_temp.at_u(), 'C15 no member', 'C14 closed, with a nurse, C15 no member'),
  pg_temp.unattended(7));
-- An outreach group: its volunteer has left, and the organiser is in another campaign.
set local session_replication_role = replica;
select pg_temp.campaign(51, 31, 'Campaign O one', 'active', 17), pg_temp.campaign(52, 31, 'Campaign O two', 'active', 16),
       pg_temp.register(51, 31, 51), pg_temp.register(52, 31, 52), pg_temp.tested(51, 17, 17, 'pregnancy', 'positive'),
       pg_temp.tested(52, 16, 16, 'pregnancy', 'positive') \g /dev/null
set local session_replication_role = origin;
select pg_temp.outcome('2m an outreach group''s organiser: the campaign its volunteer left', 'Campaign O one', pg_temp.unattended(16));

-- 3. The rule, at the clinic: a campaign with no member for every state of the three fields of a reactive (101-118) and a
-- positive result (201-218), and for every other result with nothing recorded (301-313).
create temporary table rb_states (n integer primary key, given boolean, counselled boolean, referred text) on commit drop;
insert into rb_states
select row_number() over (order by given.v desc nulls last, counselled.v desc nulls last, referred.v nulls last), given.v,
       counselled.v, referred.v
  from (values (true), (false), (null)) given(v), (values (true), (false), (null)) counselled(v),
       (values ('Fictional Clinic'), (null)) referred(v);
set local session_replication_role = replica;
select pg_temp.campaign(c, 41, 'Rule ' || c, 'active', variadic array[null::integer]), pg_temp.register(c, 41, c),
       pg_temp.tested(c, 18, 18, test, result, given, counselled, referred)
  from (select 100 + n, 'anti_hcv', 'reactive', given, counselled, referred from rb_states
        union all select 200 + n, 'pregnancy', 'positive', given, counselled, referred from rb_states
        union all select 300 + n, test, result, null, null, null
          from (values (1, 'hiv', 'non_reactive'), (2, 'hbsag', 'invalid'), (3, 'syphilis', 'not_done'),
                       (4, 'pregnancy', 'negative'), (5, 'pregnancy', 'invalid'), (6, 'pregnancy', 'not_done'),
                       (7, 'genotype', 'AA'), (8, 'genotype', 'AS'), (9, 'genotype', 'AC'), (10, 'genotype', 'SS'),
                       (11, 'genotype', 'SC'), (12, 'genotype', 'CC'), (13, 'genotype', 'invalid')) other(n, test, result))
       made(c, test, result, given, counselled, referred) \g /dev/null
set local session_replication_role = origin;
select pg_temp.outcome('3a open unless given in person, counselled after and referred, for a reactive and a positive result only',
  (select string_agg('Rule ' || base + n, ', ' order by base, n) from rb_states cross join (values (100), (200)) result(base)
    where not (given is true and counselled is true and referred is not null)), pg_temp.unattended(18));
select pg_temp.outcome('3b which is every state but one of each', '34 of 36', (select count(*) from unnest(
  string_to_array(pg_temp.unattended(18), ', '))) || ' of ' || (select 2 * count(*) from rb_states));

-- 4. Row-level security is in force for the functions' owner, the run is closed again, and who may call them.
select pg_temp.outcome('4a the functions'' owner itself sees none of the clinic''s registrations outside its run', '0 0',
  pg_temp.as_person(18, 'select (select count(*) from outreach.registration_cases) || '' ''
      || (select count(*) from outreach.registration_sensitive_tests)',
    runs_as => (select pg_get_userbyid(proowner) from pg_proc where oid = 'outreach.sensitive_follow_ups_unattended()'::regprocedure)));
select pg_temp.outcome('4b the run is closed when the function returns, and a second call in one transaction answers the same',
  '34 34 f 0', pg_temp.as_person(18, $q$select concat_ws(' ', (select count(*) from outreach.sensitive_follow_ups_unattended()),
    (select count(*) from outreach.sensitive_follow_ups_unattended()), outreach.privileged_run_active('retention'),
    (select count(*) from outreach.registration_cases))$q$));
select pg_temp.outcome('4c no run is left', '0', (select count(*)::text from outreach.privileged_runs
  where transaction_id = pg_current_xact_id()));
select pg_temp.outcome('4d only the Outreach runtime (and its login role, a member) may call any of them', 'hid_outreach_api_runtime,hid_outreach_runtime',
  (select string_agg(rolname, ',' order by rolname) from pg_roles
    where rolname like 'hid\_%' and not rolsuper
      and (has_function_privilege(oid, 'outreach.sensitive_test_people(uuid)', 'EXECUTE')
           or has_function_privilege(oid, 'outreach.sensitive_follow_ups_unattended()', 'EXECUTE')
           or has_function_privilege(oid, 'outreach.session_is_hospital_admin()', 'EXECUTE')
           or has_function_privilege(oid, 'outreach.campaign_clinicians(uuid,uuid)', 'EXECUTE')
           or has_function_privilege(oid, 'outreach.add_campaign_clinician(uuid, uuid, text)', 'EXECUTE'))
      and not pg_has_role(oid, (select relowner from pg_class where relname = 'campaigns' and relnamespace = 'outreach'::regnamespace), 'MEMBER')));
select pg_temp.outcome('4e which still reads no staff name and opens no run by itself',
  '42501: permission denied for table staff|42501: permission denied for function begin_privileged_run',
  pg_temp.as_person(1, 'select full_name from identity.staff limit 1') || '|'
    || pg_temp.as_person(1, 'select outreach.begin_privileged_run(''retention'')'));
-- It writes the run's row, so outreach-api never calls it in a read-only transaction.
select pg_temp.outcome('4f in a read-only transaction the unattended campaigns are refused, the names are not',
  '25006: cannot execute INSERT in a read-only transaction|rows 2', pg_temp.as_person(18,
    'set local transaction_read_only = on; select * from outreach.sensitive_follow_ups_unattended()', query => false) || '|'
  || pg_temp.as_person(1, format('select * from outreach.sensitive_test_people(%L)', pg_temp.fid('08', 1)), query => false));
-- Without these two codes the functions would answer nothing and say nothing.
select pg_temp.outcome('4g every role that may read sensitive results may read registrations and campaigns', 'none',
  (select coalesce(string_agg(reader.role_code || ' ' || needed.code, ', '), 'none')
     from auth.role_permissions reader cross join (values ('outreach.registration.read'), ('outreach.campaign.read')) needed(code)
    where reader.permission_code = 'outreach.sensitive-test.read'
      and not exists (select 1 from auth.role_permissions held
                       where held.role_code = reader.role_code and held.permission_code = needed.code)));

-- 5. The functions' own checks, without the policies: under the suite's user, when it is a superuser.
select rolsuper as superuser from pg_roles where rolname = current_user \gset
\if :superuser
alter function outreach.sensitive_test_people(uuid) owner to current_user;
alter function outreach.sensitive_follow_ups_unattended() owner to current_user;
select pg_temp.outcome('5a the names: a clinician of the campaign, and for a registration in none any clinician there',
  '01 Ada Clinician, 05 Ebun Former|01 Ada Clinician', pg_temp.names(1, 1) || '|' || pg_temp.names(4, 2));
select pg_temp.outcome('5b not the receptionist, a clinician outside the campaign, or one who has left', 'none none none none',
  concat_ws(' ', pg_temp.names(3, 1), pg_temp.names(3, 2), pg_temp.names(4, 1), pg_temp.names(5, 1)));
select pg_temp.outcome('5c nor another hospital''s clinician, by either facility, or anyone outside direct care',
  'none none none none none', concat_ws(' ', pg_temp.names(6, 1), pg_temp.names(6, 2), pg_temp.names(6, 1, 1),
    pg_temp.names(6, 2, 1), pg_temp.names(1, 1, purpose => 'healthcare-operations')));
select pg_temp.outcome('5d the unattended campaigns of the caller''s own facility only', 'Campaign O one|none',
  pg_temp.unattended(16) || '|' || pg_temp.unattended(4));
select pg_temp.outcome('5e not to a receptionist, another hospital''s clinician by either facility, or outside direct care',
  'none none none none', concat_ws(' ', pg_temp.unattended(8), pg_temp.unattended(6), pg_temp.unattended(6, 21),
    pg_temp.unattended(7, purpose => 'healthcare-operations')));
\else
\echo the suite''s user is no superuser: section 5 is left out
\endif

-- 6. The hospital's own administrator. Hospital A (5d00...52): administrators A1 (n=30, org_admin, in no campaign), A2
-- (n=31, admin, who is a clinician too) and A3 (n=32, still awaiting review), all three with no place in campaign 60;
-- clinician B (n=33), nurse C (n=34), nurse D (n=35), already in campaign 60; receptionist E (n=36), its admin, who has
-- left; community health worker F (n=37); lab scientist G (n=38); and a nurse who has left (n=39), one on hold (n=40), one
-- whose account is disabled (n=41), one off the staff (n=42) and one whose role was taken back (n=43); a former administrator (n=44) and a former nurse (n=45), both
-- still at work there as something else. Campaign 61 is
-- closed, campaign 62 another hospital's. Outreach group P (5d00...62): organiser Q (n=50), and
-- a nurse R (n=51) and an administrator S (n=52), whom 0115 would not let in: a second lock.
set local session_replication_role = replica;
insert into identity.organizations (id, name, slug) values
  (pg_temp.fid('00', 51), 'Recorded By Hospital A Group', 'recorded-by-hospital-a'),
  (pg_temp.fid('00', 61), 'Recorded By Outreach P', 'recorded-by-outreach-p');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
select pg_temp.fid('00', n + 1), pg_temp.fid('00', n), 'Recorded By Place ' || n, 'RECORDED-BY-' || n, 'Africa/Lagos', true,
       'verified' from (values (51), (61)) made(n);
insert into identity.outreach_organisations (organization_id, facility_id, kind, display_name, organiser_account_id,
  contact_phone_lookup_hmac, contact_phone_ciphertext, contact_key_version, origin, terms_version, terms_accepted_at,
  status) values
  (pg_temp.fid('00', 61), pg_temp.fid('00', 62), 'group', 'Recorded By Outreach P', pg_temp.fid('01', 50),
   repeat('c', 64), decode(repeat('ce', 32), 'hex'), 'k1', 'existing_account', '2026-11-01', clock_timestamp(), 'active');
create temporary table rb_new on commit drop as select * from (values
  (30, 'Amara Administrator', 'org_admin', 51), (31, 'Bola Administrator', 'admin', 51),
  (32, 'Chidi Awaiting', 'org_admin_awaiting_review', 51), (33, 'Dele Clinician', 'clinician', 51),
  (34, 'Efe Nurse', 'nurse', 51), (35, 'Funmi Nurse', 'nurse', 51), (36, 'Grace Receptionist', 'receptionist', 51),
  (37, 'Hassan Health Worker', 'community_health_worker', 51), (38, 'Ini Scientist', 'lab', 51),
  (39, 'Joke Left', 'nurse', 51), (40, 'Kunle On Hold', 'nurse', 51), (41, 'Lami Disabled', 'nurse', 51),
  (42, 'Moji Off Staff', 'nurse', 51), (43, 'Nedu No Role', 'nurse', 51),
  (44, 'Sade Once Administrator', 'admin', 51), (45, 'Pade Once Nurse', 'nurse', 51),
  (50, 'Oge Organiser', 'outreach_organiser', 61), (51, 'Peju Nurse', 'nurse', 61),
  (52, 'Qudus Administrator', 'org_admin', 61)) made(n, name, role_code, place);
insert into rb_people select * from rb_new;
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.fid('01', n), 'synthetic:rb-' || n, 'rb-' || n || '@example.invalid', name,
       case when n = 41 then 'disabled' else 'active' end from rb_new;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active)
select pg_temp.fid('02', n), pg_temp.fid('01', n), name, 'rb-' || n || '@example.invalid', 'verified', role_code,
       n <> 42 from rb_new;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active, migration_hold_reason)
select pg_temp.fid('03', n), pg_temp.fid('02', n), pg_temp.fid('01', n), pg_temp.fid('00', place), pg_temp.fid('00', place + 1),
       role_code, role_code, true, n not in (36, 39), case when n = 40 then 'Synthetic: on hold' end from rb_new;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason,
  granted_at, revoked_at, revoked_by, revocation_reason)
select gen_random_uuid(), pg_temp.fid('01', n), role_code, 'facility', pg_temp.fid('03', n), pg_temp.fid('00', place + 1),
       'Synthetic recorded-by suite role', now() - interval '1 day', case when n in (43, 44, 45) then now() end,
       case when n in (43, 44, 45) then pg_temp.fid('01', n) end,
       case when n in (43, 44, 45) then 'Synthetic: role taken back' end from rb_new;
-- A2 is a clinician as well, the former administrator (n=44) a receptionist now and the former nurse (n=45) a scientist.
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason, granted_at)
select gen_random_uuid(), pg_temp.fid('01', n), role_code, 'facility', pg_temp.fid('03', n), pg_temp.fid('00', 52),
  'Synthetic recorded-by suite role', now() - interval '1 day'
  from (values (31, 'clinician'), (44, 'receptionist'), (45, 'lab')) also(n, role_code);
-- A1 works at hospital H2 too, as a clinician: another membership (n=46) of the same account.
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
values (pg_temp.fid('03', 46), pg_temp.fid('02', 30), pg_temp.fid('01', 30), pg_temp.fid('00', 11), pg_temp.fid('00', 12),
  'clinician', 'clinician', false, true);
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason, granted_at)
values (gen_random_uuid(), pg_temp.fid('01', 30), 'clinician', 'facility', pg_temp.fid('03', 46), pg_temp.fid('00', 12),
  'Synthetic recorded-by suite role', now() - interval '1 day');
select pg_temp.campaign(60, 51, 'Campaign A', 'active', 35, 36), pg_temp.campaign(61, 51, 'Campaign A closed', 'closed', 36),
       pg_temp.campaign(62, 1, 'Campaign H again', 'active', 1), pg_temp.campaign(63, 61, 'Campaign P', 'active', 50) \g /dev/null
update outreach.campaign_members set role = 'admin' where membership_id in (pg_temp.fid('03', 36), pg_temp.fid('03', 50));
select pg_temp.register(60, 51, 60) \g /dev/null
select pg_temp.tested(60, 35, 35, 'hiv', 'reactive') \g /dev/null
set local session_replication_role = origin;

-- Who is listed (the last two digits of each membership, with the campaign role, "(blind)" where that person sees no
-- follow-up there today), and an addition's outcome.
create function pg_temp.listed(person integer, campaign integer, at_place integer default null, purpose text default 'direct-care')
returns text language sql as $$
  select pg_temp.as_person(person, format('select coalesce(string_agg(right(membership_id::text, 2)
      || coalesce('' '' || campaign_role, '''') || case when sees_follow_ups then '''' else '' (blind)'' end, '', '' order by position), ''none'')
    from (select row_number() over () as position, page.* from outreach.campaign_clinicians(%L) page) answered',
    pg_temp.fid('07', campaign)), at_place, purpose) $$;
create function pg_temp.adds(person integer, campaign integer, whom integer, as_role text default 'health_worker',
  at_place integer default null, purpose text default 'direct-care') returns text language sql as $$
  select regexp_replace(pg_temp.as_person(person, format('select outreach.add_campaign_clinician(%L, %L, %L)',
    pg_temp.fid('07', campaign), pg_temp.fid('03', whom), as_role), at_place, purpose), '^[0-9a-f-]{36}$', 'added') $$;
create function pg_temp.administers(person integer, at_place integer default null, purpose text default 'direct-care',
  membership integer default null) returns text language sql as $$
  select pg_temp.as_person(person, 'select outreach.session_is_hospital_admin()', at_place, purpose, membership => membership) $$;

do $$
declare
  pass text;
  superuser boolean := (select rolsuper from pg_roles where rolname = current_user);
begin
  -- As the functions' owner whom row-level security holds, then (a superuser's suite) as one whom it does not.
  foreach pass in array case when superuser then array['held', 'free'] else array['held'] end loop
    if pass = 'free' then
      execute format('alter function outreach.session_is_hospital_admin() owner to %I', current_user);
      execute format('alter function outreach.campaign_clinicians(uuid, uuid) owner to %I', current_user);
      execute format('alter function outreach.add_campaign_clinician(uuid, uuid, text) owner to %I', current_user);
    end if;
    perform pg_temp.outcome('6a ' || pass || ' who administers: org_admin and admin, and nobody else there, at an outreach group, '
        || 'at another hospital or outside direct care', 'true true false false false false false false false',
      concat_ws(' ', pg_temp.administers(30), pg_temp.administers(31), pg_temp.administers(32), pg_temp.administers(33),
        pg_temp.administers(36), pg_temp.administers(50), pg_temp.administers(1), pg_temp.administers(30, 1),
        pg_temp.administers(30, purpose => 'healthcare-operations')));
    perform pg_temp.outcome('6a2 ' || pass || ' nor where they work as a clinician only, one whose administrator''s role was taken '
        || 'back, or an administrator''s role at an outreach group', 'false false false', concat_ws(' ', pg_temp.administers(30, 11,
        membership => 46), pg_temp.administers(44), pg_temp.administers(52)));
    perform pg_temp.outcome('6b ' || pass || ' the list: who is in it first, then the clinicians and nurses who could be added',
      '35 enumerator, 36 admin (blind), 31, 33, 34', pg_temp.listed(30, 60));
    perform pg_temp.outcome('6c ' || pass || ' the same to the other administrator, and for a closed campaign',
      '35 enumerator, 36 admin (blind), 31, 33, 34|36 admin (blind), 31, 33, 34, 35', pg_temp.listed(31, 60) || '|' || pg_temp.listed(30, 61));
    perform pg_temp.outcome('6d ' || pass || ' nobody to a member, a clinician, one awaiting review, another hospital''s staff, an '
        || 'organiser, for another hospital''s campaign, one that does not exist, or outside direct care',
      'none none none none none none none none none', concat_ws(' ', pg_temp.listed(35, 60), pg_temp.listed(33, 60),
        pg_temp.listed(32, 60), pg_temp.listed(1, 60), pg_temp.listed(50, 63), pg_temp.listed(30, 62), pg_temp.listed(30, 62, 1),
        pg_temp.listed(30, 99), pg_temp.listed(30, 60, purpose => 'healthcare-operations')));
    perform pg_temp.outcome('6e ' || pass || ' nobody else may add: a member, a clinician, one awaiting review, another hospital''s '
        || 'clinician, an organiser, or the administrator at another hospital or outside direct care',
      repeat('42501: OUTREACH_HOSPITAL_ADMIN_REQUIRED|', 7), concat_ws('|', pg_temp.adds(35, 60, 34), pg_temp.adds(33, 60, 33),
        pg_temp.adds(32, 60, 34), pg_temp.adds(1, 60, 34), pg_temp.adds(50, 63, 51), pg_temp.adds(30, 62, 4, at_place => 1),
        pg_temp.adds(30, 60, 34, purpose => 'healthcare-operations')) || '|');
    perform pg_temp.outcome('6f ' || pass || ' nor anybody who is no clinician or nurse there now: the administrator themself, the '
        || 'health worker, the scientist, one who has left, is on hold, disabled, off the staff, without the role, another '
        || 'hospital''s, or nobody', repeat('23514: OUTREACH_STAFF_NOT_CLINICAL|', 10), concat_ws('|', pg_temp.adds(30, 60, 30),
        pg_temp.adds(30, 60, 37), pg_temp.adds(30, 60, 38), pg_temp.adds(30, 60, 39), pg_temp.adds(30, 60, 40),
        pg_temp.adds(30, 60, 41), pg_temp.adds(30, 60, 42), pg_temp.adds(30, 60, 43), pg_temp.adds(30, 60, 1),
        pg_temp.adds(30, 60, null)) || '|');
    perform pg_temp.outcome('6g ' || pass || ' nor as its admin or in no role, twice, or to a campaign that is not theirs or not there',
      '22023: OUTREACH_CAMPAIGN_ROLE_NOT_ALLOWED|22023: OUTREACH_CAMPAIGN_ROLE_NOT_ALLOWED|23505: OUTREACH_CAMPAIGN_MEMBER_EXISTS|'
      || 'P0002: OUTREACH_CAMPAIGN_NOT_FOUND|P0002: OUTREACH_CAMPAIGN_NOT_FOUND', concat_ws('|', pg_temp.adds(30, 60, 34, 'admin'),
        pg_temp.adds(30, 60, 34, null), pg_temp.adds(30, 60, 35), pg_temp.adds(30, 62, 34), pg_temp.adds(30, 99, 34)));
    perform pg_temp.outcome('6h ' || pass || ' nothing was added by any of that', '35 36', (select string_agg(right(membership_id::text, 2),
      ' ' order by membership_id) from outreach.campaign_members where campaign_id = pg_temp.fid('07', 60)));
  end loop;
end $$;

-- Under the owner whom row-level security holds again (section 0's): the additions themselves.
do $$
declare
  held name := case when exists (select 1 from pg_roles where rolname = 'outreach_0224_suite_owner') then 'outreach_0224_suite_owner'
    else (select pg_get_userbyid(relowner) from pg_class where oid = 'outreach.campaigns'::regclass) end;
  signature regprocedure;
begin
  foreach signature in array array['outreach.sensitive_test_people(uuid)', 'outreach.sensitive_follow_ups_unattended()',
    'outreach.session_is_hospital_admin()', 'outreach.campaign_clinicians(uuid,uuid)',
    'outreach.add_campaign_clinician(uuid, uuid, text)']::regprocedure[] loop
    execute format('alter function %s owner to %I', signature, held);
  end loop;
  perform pg_temp.outcome('6- the owner of all five is held by row-level security again', 'false', (select bool_or(rolsuper or rolbypassrls)
    from pg_roles where rolname = held)::text);
end $$;
-- A nurse in the campaign who is still at work sees its follow-up, so it is not unattended; once they have left, it is.
select pg_temp.outcome('6i while its nurse works there the campaign is attended', 'none', pg_temp.unattended(33));
update identity.staff_facility_memberships set active = false where id = pg_temp.fid('03', 35);
select pg_temp.outcome('6j once they have left, nobody sees its follow-up', 'Campaign A', pg_temp.unattended(33));
select pg_temp.outcome('6k a receptionist''s place in it changes nothing, and the clinician who sees the warning can add nobody',
  'none|none|42501: OUTREACH_HOSPITAL_ADMIN_REQUIRED', pg_temp.listed(33, 60) || '|' || pg_temp.names(33, 60) || '|' || pg_temp.adds(33, 60, 33));
select pg_temp.outcome('6k2 the administrator''s list says that none of its members sees the follow-up', '35 enumerator (blind), 36 admin (blind), 31, 33, 34',
  pg_temp.listed(30, 60));
select pg_temp.outcome('6l the administrator adds the clinician', 'added', pg_temp.adds(30, 60, 33));
select pg_temp.outcome('6m who now sees it, and the campaign is attended', '35 Funmi Nurse|none',
  pg_temp.names(33, 60) || '|' || pg_temp.unattended(33));
select pg_temp.outcome('6n the row: in the role asked for, added by the administrator, now', 'health_worker 30 30 t',
  (select concat_ws(' ', role, right(added_by_account_id::text, 2), right(added_by_membership_id::text, 2),
     created_at > now() - interval '1 minute') from outreach.campaign_members
    where campaign_id = pg_temp.fid('07', 60) and membership_id = pg_temp.fid('03', 33)));
select pg_temp.outcome('6o not a second time', '23505: OUTREACH_CAMPAIGN_MEMBER_EXISTS', pg_temp.adds(30, 60, 33));
select pg_temp.outcome('6p an administrator who is a clinician reads no result there until they have added themself, and then does',
  'none|added|35 Funmi Nurse', pg_temp.names(31, 60) || '|' || pg_temp.adds(31, 60, 31, 'enumerator') || '|' || pg_temp.names(31, 60));
select pg_temp.outcome('6q and to the closed campaign a nurse', 'added', pg_temp.adds(31, 61, 34));
select pg_temp.outcome('6r the administrator who added them still reads no result themself', 'none', pg_temp.names(30, 60));
select pg_temp.outcome('6s no run is left open, in the session or the table', 'false 0',
  pg_temp.as_person(30, 'select outreach.privileged_run_active(''support'')') || ' ' || (select count(*) from outreach.privileged_runs
    where transaction_id = pg_current_xact_id()));
select pg_temp.outcome('6t and the runtime still adds nobody by itself, administrator or not', 'refused refused',
  (select string_agg(case when answer like '42501: new row violates row-level security policy%' then 'refused' else answer end, ' ')
     from (select pg_temp.as_person(person, format('insert into outreach.campaign_members (campaign_id, facility_id, membership_id,
        role, added_by_account_id, added_by_membership_id) values (%L, %L, %L, ''enumerator'', %L, %L)', pg_temp.fid('07', 60),
        pg_temp.fid('00', 52), pg_temp.fid('03', 34), pg_temp.fid('01', person), pg_temp.fid('03', person)), query => false) as answer
      from unnest(array[30, 33]) person) tried));
select pg_temp.outcome('6u the campaign''s own history and the audit row are the administrator''s to write', 'rows 1',
  pg_temp.as_person(30, format('insert into outreach.campaign_events (campaign_id, facility_id, event_type, actor_account_id,
    actor_membership_id, details, correlation_id) values (%L, %L, ''campaign_member_added'', %L, %L, ''{}''::jsonb,
    ''outreach-recorded-by-suite'')', pg_temp.fid('07', 60), pg_temp.fid('00', 52), pg_temp.fid('01', 30), pg_temp.fid('03', 30)),
    query => false));
-- A role code given to another role one day adds nobody to the list, and an administrator's role switched off administers nothing.
insert into auth.role_permissions (role_code, permission_code) values ('lab', 'outreach.sensitive-test.read');
select pg_temp.outcome('6w a scientist who could read results is still no clinician or nurse, nor is a former nurse',
  '23514: OUTREACH_STAFF_NOT_CLINICAL|23514: OUTREACH_STAFF_NOT_CLINICAL', pg_temp.adds(30, 60, 38) || '|' || pg_temp.adds(30, 60, 45));
update auth.roles set active = false where code = 'admin';
select pg_temp.outcome('6x an administrator''s role that is switched off administers nothing', 'false true',
  pg_temp.administers(31) || ' ' || pg_temp.administers(30));
update auth.roles set active = true where code = 'admin';
select pg_temp.outcome('6v who is in it now, to the administrator', '31 enumerator, 33 health_worker, 35 enumerator (blind), 36 admin (blind), 34',
  pg_temp.listed(30, 60));
-- A member who works there now but may not read sensitive results: the receptionist n=44, in the closed campaign.
set local session_replication_role = replica;
insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id, added_by_membership_id)
values (pg_temp.fid('07', 61), pg_temp.fid('00', 52), pg_temp.fid('03', 44), 'enumerator', pg_temp.fid('01', 31), pg_temp.fid('03', 31));
set local session_replication_role = origin;
select pg_temp.outcome('6v2 a member at work there who may not read results sees no follow-up either',
  '34 health_worker, 36 admin (blind), 44 enumerator (blind), 31, 33', pg_temp.listed(30, 61));

-- An administrator who is no longer one, or not yet: a membership that has ended or is on hold, an account disabled, off the staff.
-- Each is put back before the next.
create function pg_temp.administers_when(change text, back text) returns text language plpgsql as $$
declare answer text;
begin
  execute change;
  answer := pg_temp.administers(30) || ' ' || pg_temp.listed(30, 60) || ' ' || pg_temp.adds(30, 60, 34);
  execute back;
  return answer;
end $$;
select pg_temp.outcome('6y1 an administrator whose membership has ended', 'false none 42501: OUTREACH_HOSPITAL_ADMIN_REQUIRED',
  pg_temp.administers_when(format('update identity.staff_facility_memberships set active = false where id = %L', pg_temp.fid('03', 30)),
    format('update identity.staff_facility_memberships set active = true where id = %L', pg_temp.fid('03', 30))));
select pg_temp.outcome('6y2 or is on hold', 'false none 42501: OUTREACH_HOSPITAL_ADMIN_REQUIRED',
  pg_temp.administers_when(format('update identity.staff_facility_memberships set migration_hold_reason = ''Synthetic'' where id = %L', pg_temp.fid('03', 30)),
    format('update identity.staff_facility_memberships set migration_hold_reason = null where id = %L', pg_temp.fid('03', 30))));
select pg_temp.outcome('6y3 whose account is disabled', 'false none 42501: OUTREACH_HOSPITAL_ADMIN_REQUIRED',
  pg_temp.administers_when(format('update auth.accounts set status = ''disabled'' where id = %L', pg_temp.fid('01', 30)),
    format('update auth.accounts set status = ''active'' where id = %L', pg_temp.fid('01', 30))));
select pg_temp.outcome('6y4 or who is off the staff', 'false none 42501: OUTREACH_HOSPITAL_ADMIN_REQUIRED',
  pg_temp.administers_when(format('update identity.staff set active = false where id = %L', pg_temp.fid('02', 30)),
    format('update identity.staff set active = true where id = %L', pg_temp.fid('02', 30))));
select pg_temp.outcome('6y5 and each was put back', 'true', pg_temp.administers(30));
-- The same account as a receptionist there, in a second membership (n=47): what it may do as the administrator stays with that one.
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id, membership_role, app_role, is_primary, active)
values (pg_temp.fid('03', 47), pg_temp.fid('02', 30), pg_temp.fid('01', 30), pg_temp.fid('00', 51), pg_temp.fid('00', 52),
  'receptionist', 'receptionist', false, true);
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason, granted_at)
values (gen_random_uuid(), pg_temp.fid('01', 30), 'receptionist', 'facility', pg_temp.fid('03', 47), pg_temp.fid('00', 52),
  'Synthetic recorded-by suite role', now() - interval '1 day');
select pg_temp.outcome('6y6 at the desk of the same hospital, in another membership, they administer nothing',
  'false 42501: OUTREACH_HOSPITAL_ADMIN_REQUIRED true', concat_ws(' ', pg_temp.administers(30, membership => 47), pg_temp.as_person(30,
    format('select outreach.add_campaign_clinician(%L, %L, %L)', pg_temp.fid('07', 60), pg_temp.fid('03', 34), 'enumerator'),
    membership => 47), pg_temp.administers(30)));
-- Any purpose but direct care, and none at all: unknown is no. The list and the addition answer as to anybody else.
select pg_temp.outcome('6z outside direct care, or with no purpose, they administer nothing',
  (select string_agg('no none 42501: OUTREACH_HOSPITAL_ADMIN_REQUIRED', '|') from generate_series(1, 5)),
  (select string_agg(case when pg_temp.administers(30, purpose => purpose) = 'true' then 'yes' else 'no' end || ' '
      || pg_temp.listed(30, 60, purpose => purpose) || ' ' || pg_temp.adds(30, 60, 34, purpose => purpose), '|' order by position)
     from unnest(array['emergency', 'break-glass', 'support', 'administration', '']) with ordinality tried(purpose, position)));
-- A clinician's or nurse's role that may read sensitive results no longer adds nobody who could see a follow-up.
delete from auth.role_permissions where role_code = 'nurse' and permission_code = 'outreach.sensitive-test.read';
select pg_temp.outcome('6za a nurse who may not read sensitive results could not help, so isn''t offered or added',
  '31 enumerator, 33 health_worker, 35 enumerator (blind), 36 admin (blind)|23514: OUTREACH_STAFF_NOT_CLINICAL',
  pg_temp.listed(30, 60) || '|' || pg_temp.adds(30, 60, 34));
insert into auth.role_permissions (role_code, permission_code) values ('nurse', 'outreach.sensitive-test.read');
-- A hospital with more clinicians and nurses than one answer lists: whoever comes after them by name is added all the same.
set local session_replication_role = replica;
create temporary table rb_many on commit drop as select 1000 + step as n from generate_series(1, 1001) step;
create function pg_temp.many(prefix text, n integer) returns uuid language sql immutable as $$
  select ('5d000000-' || prefix || '00-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.many('a1', n), 'synthetic:rbm-' || n, 'rbm-' || n || '@example.invalid', 'Aaa Nurse ' || n, 'active' from rb_many;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active)
select pg_temp.many('a2', n), pg_temp.many('a1', n), 'Aaa Nurse ' || n, 'rbm-' || n || '@example.invalid', 'verified', 'nurse', true from rb_many;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id, membership_role, app_role, is_primary, active)
select pg_temp.many('a3', n), pg_temp.many('a2', n), pg_temp.many('a1', n), pg_temp.fid('00', 51), pg_temp.fid('00', 52), 'nurse', 'nurse', true, true
  from rb_many;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason, granted_at)
select gen_random_uuid(), pg_temp.many('a1', n), 'nurse', 'facility', pg_temp.many('a3', n), pg_temp.fid('00', 52),
  'Synthetic recorded-by suite role', now() - interval '1 day' from rb_many;
set local session_replication_role = origin;
select pg_temp.outcome('6zb more than one answer lists: 1000 rows, its members among them, and the nurse who is not there is added',
  '1000 4 0|added', pg_temp.as_person(30, format('select concat_ws('' '', count(*), count(campaign_role), count(*) filter (where membership_id = %L))
    from outreach.campaign_clinicians(%L)', pg_temp.fid('03', 34), pg_temp.fid('07', 60))) || '|' || pg_temp.adds(30, 60, 34));

-- 7. Result.
do $$
declare failed text;
begin
  select string_agg(format('%s: expected [%s] got [%s]', name, expected, coalesce(actual, 'null')), E'\n' order by seq)
    into failed from pg_temp.rb_cases where actual is distinct from expected;
  if failed is not null then
    raise exception E'Outreach recorded-by suite failed:\n%', failed;
  end if;
  raise notice 'Outreach recorded-by suite: % cases passed', (select count(*) from pg_temp.rb_cases);
end $$;

rollback;

\set ON_ERROR_STOP on
-- "Follow-up needed" (outreach-api, no migration): the people whose reactive
-- or positive sensitive result (0171) is saved with its follow-up unfinished.
-- Nothing left empty stops a save (the owner's decision of 17 December 2026),
-- so this list is what keeps such a result from being forgotten.
--
-- The list's statement and the audit row it writes are here word for word as
-- outreach-api sends them (sensitive-follow-ups.spec.ts holds the texts
-- equal), run as the production Outreach runtime role in the context that
-- service sets, so row-level security alone decides who is listed:
--   1. who sees it: a member of the campaign with outreach.sensitive-test.read
--      does; a non-member, another facility and a role without the code see
--      nobody; a registration in no campaign is seen by those with the code;
--   2. the rule: every state of the three follow-up fields for a reactive and
--      a positive result, and no other result;
--   3. what clears it: all three recorded, a correction, a withdrawal, a
--      redaction; a test the owner switched off stays, and so does a paused
--      group's person, though neither follow-up can be saved meanwhile;
--   4. one item per registration, however many of its tests are open;
--   5. the order, paging and the total;
--   6. no test and no result in an answer, and the audit row.
-- Rollback-only. Fictional people and places only; ids start 5f0.
--
-- Fixtures are inserted with session_replication_role = replica; every change
-- to a result after them is made by the runtime role, trigger and policies on.
-- The suite fails at the end listing every case whose outcome differs.
begin;

-- Fixtures. Hospital H (5f00...02) with clinician C (n=1), nurse N (n=2),
-- receptionist R (n=3), admin A (n=4), doctor D (n=5) and clinician K (n=6),
-- who is in no campaign; hospital H2 (5f00...12) with clinician C2 (n=7);
-- outreach group G (5f00...22) with organiser O (n=8), volunteer V (n=9) and
-- volunteer W (n=10), who is in no campaign; clinic L (5f00...32) with
-- clinician T (n=11), for the rule and the paging; support S (n=12).
-- Campaign 1 at H (C, N, R, A, D its members), campaign 2 at H2 (C2),
-- campaign 3 at G (O, V).
set local session_replication_role = replica;
insert into identity.organizations (id, name, slug) values
  ('5f000000-0000-4000-8000-000000000001', 'Follow Up Hospital Group', 'follow-up-hospital-group'),
  ('5f000000-0000-4000-8000-000000000011', 'Follow Up Other Hospital Group', 'follow-up-other-hospital'),
  ('5f000000-0000-4000-8000-000000000021', 'Follow Up Outreach Group', 'follow-up-outreach-group'),
  ('5f000000-0000-4000-8000-000000000031', 'Follow Up Clinic Group', 'follow-up-clinic-group');
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
  ('5f000000-0000-4000-8000-000000000002', '5f000000-0000-4000-8000-000000000001', 'Follow Up Hospital',
   'FOLLOW-UP-H', 'Africa/Lagos', true, 'verified'),
  ('5f000000-0000-4000-8000-000000000012', '5f000000-0000-4000-8000-000000000011', 'Follow Up Other Hospital',
   'FOLLOW-UP-H2', 'Africa/Lagos', true, 'verified'),
  ('5f000000-0000-4000-8000-000000000022', '5f000000-0000-4000-8000-000000000021', 'Follow Up Outreach Group',
   'FOLLOW-UP-G', 'Africa/Lagos', true, 'verified'),
  ('5f000000-0000-4000-8000-000000000032', '5f000000-0000-4000-8000-000000000031', 'Follow Up Clinic',
   'FOLLOW-UP-L', 'Africa/Lagos', true, 'verified');
insert into identity.outreach_organisations (organization_id, facility_id, kind, display_name, organiser_account_id,
  contact_phone_lookup_hmac, contact_phone_ciphertext, contact_key_version, origin, terms_version, terms_accepted_at,
  status) values
  ('5f000000-0000-4000-8000-000000000021', '5f000000-0000-4000-8000-000000000022', 'group',
   'Follow Up Outreach Group', '5f010000-0000-4000-8000-000000000008', repeat('f', 64), decode(repeat('fe', 32), 'hex'),
   'k1', 'existing_account', '2026-11-01', clock_timestamp(), 'active');
create function pg_temp.fid(kind text, n integer) returns uuid language sql immutable as $$
  select ('5f' || kind || '0000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create temporary table fu_people (n integer primary key, name text, role_code text, facility uuid, organization uuid)
  on commit drop;
insert into fu_people values
  (1, 'clinician', 'clinician', pg_temp.fid('00', 2), pg_temp.fid('00', 1)),
  (2, 'nurse', 'nurse', pg_temp.fid('00', 2), pg_temp.fid('00', 1)),
  (3, 'receptionist', 'receptionist', pg_temp.fid('00', 2), pg_temp.fid('00', 1)),
  (4, 'admin', 'admin', pg_temp.fid('00', 2), pg_temp.fid('00', 1)),
  (5, 'doctor', 'doctor', pg_temp.fid('00', 2), pg_temp.fid('00', 1)),
  (6, 'clinician-no-campaign', 'clinician', pg_temp.fid('00', 2), pg_temp.fid('00', 1)),
  (7, 'clinician-two', 'clinician', pg_temp.fid('00', 12), pg_temp.fid('00', 11)),
  (8, 'organiser', 'outreach_organiser', pg_temp.fid('00', 22), pg_temp.fid('00', 21)),
  (9, 'volunteer', 'outreach_volunteer', pg_temp.fid('00', 22), pg_temp.fid('00', 21)),
  (10, 'volunteer-no-campaign', 'outreach_volunteer', pg_temp.fid('00', 22), pg_temp.fid('00', 21)),
  (11, 'clinic-clinician', 'clinician', pg_temp.fid('00', 32), pg_temp.fid('00', 31));
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.fid('01', n), 'synthetic:fu-' || name, 'fu-' || name || '@example.invalid', 'Staff ' || n, 'active' from fu_people;
insert into auth.accounts (id, subject, email, display_name, status) values
  (pg_temp.fid('01', 12), 'synthetic:fu-support', 'fu-support@example.invalid', 'Staff Support', 'active');
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
select pg_temp.fid('02', n), pg_temp.fid('01', n), 'Staff ' || n, 'fu-' || name || '@example.invalid', 'verified', role_code
  from fu_people;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
  membership_role, app_role, is_primary, active)
select pg_temp.fid('03', n), pg_temp.fid('02', n), pg_temp.fid('01', n), organization, facility, role_code, role_code, true, true
  from fu_people;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
select gen_random_uuid(), pg_temp.fid('01', n), role_code, 'facility', pg_temp.fid('03', n), facility,
       'Synthetic follow-up suite role' from fu_people;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason) values
  (gen_random_uuid(), pg_temp.fid('01', 12), 'platform_admin', 'platform', null, null, 'Synthetic follow-up suite support role');
insert into outreach.campaigns (id, facility_id, created_by_account_id, created_by_membership_id, name, services, status, starts_at)
select pg_temp.fid('07', campaign), facility, pg_temp.fid('01', n), pg_temp.fid('03', n), 'Follow Up Campaign ' || campaign,
       array['registration']::text[], 'active', now() - interval '1 day'
  from (values (1, 1), (2, 7), (3, 8)) made(campaign, by_person) join fu_people on n = by_person;
insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id, added_by_membership_id)
select pg_temp.fid('07', campaign), facility, pg_temp.fid('03', n), 'admin', pg_temp.fid('01', n), pg_temp.fid('03', n)
  from (values (1, 1), (1, 2), (1, 3), (1, 4), (1, 5), (2, 7), (3, 8), (3, 9)) member(campaign, person)
  join fu_people on n = person;

-- Registrations c, by person n, in a campaign or none; and the result of one test for each, recorded at a time.
create function pg_temp.register(c integer, by_person integer, campaign integer, person_name text) returns void language sql as $$
  insert into outreach.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id, local_command_id,
    temporary_patient_id, full_name, sex, age_years, phone, campaign_id, created_at)
  select pg_temp.fid('08', c), facility, pg_temp.fid('01', n), pg_temp.fid('03', n), gen_random_uuid(),
         'tmp_' || gen_random_uuid(), person_name, 'female', 30, '+23480000' || lpad(c::text, 5, '0'),
         case when campaign is not null then pg_temp.fid('07', campaign) end, now() - interval '2 hours'
    from pg_temp.fu_people where n = by_person;
  insert into outreach.registration_consents (registration_case_id, facility_id, consent_text_version, language, method,
    captured_by_account_id, captured_by_membership_id)
  select pg_temp.fid('08', c), facility, 'notice-2026-11-01', 'en', 'verbal_read_aloud', pg_temp.fid('01', n), pg_temp.fid('03', n)
    from pg_temp.fu_people where n = by_person $$;
create function pg_temp.tested(c integer, by_person integer, test text, result text, given boolean, counselled boolean,
  referred text, at timestamptz) returns void language sql as $$
  insert into outreach.registration_sensitive_tests (registration_case_id, facility_id, test, result, consented,
    result_given_in_person, posttest_counselled, referred_to, version, set_version, recorded_at, recorded_by_account_id,
    recorded_by_membership_id, updated_by_account_id, updated_by_membership_id, idempotency_key, request_sha256)
  select pg_temp.fid('08', c), facility, test, result, false, given, counselled, referred, 1, 1, at, pg_temp.fid('01', n),
         pg_temp.fid('03', n), pg_temp.fid('01', n), pg_temp.fid('03', n), 'follow-up-suite-key-0001', repeat('a', 64)
    from pg_temp.fu_people where n = by_person $$;
select pg_temp.register(c, n, campaign, name) from (values
  (1, 1, 1, 'Ada Person'), (2, 1, null, 'Bayo Person'), (3, 7, 2, 'Chika Person'), (4, 8, 3, 'Dayo Person'),
  (5, 1, 1, 'Ebun Person')) made(c, n, campaign, name) \g /dev/null
select pg_temp.tested(c, n, test, result, null, null, null, at::timestamptz) from (values
  (1, 1, 'hiv', 'reactive', '2026-12-17 09:00:00.000001+00'), (2, 1, 'syphilis', 'reactive', '2026-12-17 09:00:00.000002+00'),
  (3, 7, 'hbsag', 'reactive', '2026-12-17 09:00:00.000003+00'), (4, 8, 'pregnancy', 'positive', '2026-12-17 09:00:00.000004+00'),
  (5, 1, 'hiv', 'non_reactive', '2026-12-17 09:00:00.000005+00')) made(c, n, test, result, at) \g /dev/null
set local session_replication_role = origin;
-- The service's sessions set no time zone; the cursor must survive one that is not UTC.
set local timezone = 'Africa/Lagos';

-- The list's statement, word for word as SensitiveFollowUpsService sends it: $1 the session facility, $2 one campaign
-- or null, $3 and $4 the cursor or nulls, $5 the page size and one more.
create function pg_temp.sensitive_follow_ups(uuid, uuid, bigint, uuid, integer)
returns table (total integer, id uuid, full_name text, age_years smallint, phone text, campaign_id uuid,
  waiting_since timestamptz, result_not_given boolean, not_counselled boolean, not_referred boolean, cursor_micros text)
language sql stable as $$
  with open_tests as (
    select sensitive.registration_case_id, min(sensitive.recorded_at) as waiting_since,
           bool_or(sensitive.result_given_in_person is not true) as result_not_given,
           bool_or(sensitive.posttest_counselled is not true) as not_counselled,
           bool_or(sensitive.referred_to is null) as not_referred
      from outreach.registration_sensitive_tests sensitive
     where sensitive.facility_id = $1 and sensitive.result in ('reactive', 'positive')
       and (sensitive.result_given_in_person is not true or sensitive.posttest_counselled is not true
            or sensitive.referred_to is null)
     group by sensitive.registration_case_id
  ), waiting as (
    select registration.id, registration.full_name, registration.age_years, registration.phone,
           registration.campaign_id, open_tests.waiting_since, open_tests.result_not_given,
           open_tests.not_counselled, open_tests.not_referred
      from open_tests
      join outreach.registration_cases registration on registration.id = open_tests.registration_case_id
     where $2::uuid is null or registration.campaign_id = $2::uuid
  )
  select totals.total, page.*,
         ((extract(epoch from page.waiting_since) * 1000000)::numeric(20,0))::text as cursor_micros
    from (select count(*)::integer as total from waiting) totals
    left join (select * from waiting
                where $3::bigint is null
                   or (waiting_since, id) > (timestamptz 'epoch' + $3::bigint * interval '1 microsecond', $4::uuid)
                order by waiting_since, id limit $5) page on true
   order by page.waiting_since, page.id
$$;
-- The audit row of a read, word for word as AuditService writes it.
create function pg_temp.record_follow_ups_read(text, text, uuid, uuid, uuid, uuid, text, text) returns void
language sql as $$
  insert into audit.events (
    correlation_id,actor_type,actor_subject,actor_account_id,actor_membership_id,
    organization_id,facility_id,action,resource_type,resource_id,outcome,
    purpose_of_use,details,provenance,source_system
  ) values ($1,'staff',$2,$3,$4,$5,$6,'outreach.sensitive-follow-ups.read','outreach-sensitive-follow-ups',$7,
    'success','direct-care',$8::jsonb,'application','outreach-api')
$$;
grant execute on function pg_temp.sensitive_follow_ups(uuid, uuid, bigint, uuid, integer),
  pg_temp.record_follow_ups_read(text, text, uuid, uuid, uuid, uuid, text, text) to hid_outreach_api_runtime;
grant execute on function pg_temp.fid(text, integer) to public;

create temporary table fu_cases (seq serial, name text primary key, expected text not null, actual text) on commit drop;
create function pg_temp.outcome(case_name text, expected text, actual text) returns void language sql as $$
  insert into pg_temp.fu_cases (name, expected, actual) values (case_name, expected, actual) $$;
-- A statement as person n through the Outreach runtime, in the context outreach-api's transactions set: its one value
-- (query) or its row count (else), or the SQLSTATE and message.
create function pg_temp.as_person(person integer, statement text, query boolean default true) returns text
language plpgsql as $$
declare answer text; affected bigint; who record;
begin
  select * into who from pg_temp.fu_people where n = person;
  perform set_config('app.actor_subject', 'synthetic:fu-' || who.name, true),
          set_config('app.facility_id', who.facility::text, true),
          set_config('app.membership_id', pg_temp.fid('03', person)::text, true),
          set_config('app.correlation_id', 'outreach-follow-ups-suite', true),
          set_config('app.purpose_of_use', 'direct-care', true);
  set local role hid_outreach_api_runtime;
  begin
    if query then execute statement into answer;
    else execute statement; get diagnostics affected = row_count; answer := 'rows ' || affected; end if;
  exception when others then answer := sqlstate || ': ' || sqlerrm; end;
  reset role;
  return answer;
end $$;
-- The list as person n reads it: "<total>|<registration>:<missing>,...", in the order answered. Missing is written
-- G (given in person), C (post-test counselling), R (referred to).
create function pg_temp.listed(person integer, campaign integer default null, lim integer default 51,
  after_micros text default null, after_case integer default null, at_facility integer default null) returns text
language sql as $$
  select pg_temp.as_person(person, format($q$
    select max(total) || '|' || coalesce(string_agg(right(id::text, 5)::integer || ':'
             || case when result_not_given then 'G' else '' end || case when not_counselled then 'C' else '' end
             || case when not_referred then 'R' else '' end, ',' order by position) filter (where id is not null), 'none')
      from (select row_number() over () as position, page.*
              from pg_temp.sensitive_follow_ups(%L, %L, %L, %L, %L) page) answered$q$,
    coalesce(pg_temp.fid('00', at_facility), (select facility from pg_temp.fu_people where n = person)),
    pg_temp.fid('07', campaign), after_micros, pg_temp.fid('08', after_case), lim)) $$;
-- A change to registration c's result of a test by person n, as outreach-api writes one.
create function pg_temp.change(person integer, c integer, test text, sets text) returns text language sql as $$
  select pg_temp.as_person(person, format('update outreach.registration_sensitive_tests set %s, version = version + 1,
      set_version = set_version + 1, updated_by_account_id = %L, updated_by_membership_id = %L,
      idempotency_key = %L, request_sha256 = %L where registration_case_id = %L and test = %L',
    sets, pg_temp.fid('01', person), pg_temp.fid('03', person), 'follow-up-suite-key-0002', repeat('b', 64),
    pg_temp.fid('08', c), test), false) $$;

-- 1. Who sees it.
select pg_temp.outcome('1a the clinician, a member of campaign 1, sees its person and the one in no campaign',
  '2|1:GCR,2:GCR', pg_temp.listed(1));
select pg_temp.outcome('1b so does the nurse', '2|1:GCR,2:GCR', pg_temp.listed(2));
select pg_temp.outcome('1c the receptionist, a member without the code, sees nobody', '0|none', pg_temp.listed(3));
select pg_temp.outcome('1d though the receptionist sees the registrations', '3',
  pg_temp.as_person(3, 'select count(*) from outreach.registration_cases'));
select pg_temp.outcome('1e the admin, a member without the code, sees nobody', '0|none', pg_temp.listed(4));
select pg_temp.outcome('1f the doctor, a member without the code, sees nobody', '0|none', pg_temp.listed(5));
select pg_temp.outcome('1g a clinician in no campaign sees only the registration in no campaign', '1|2:GCR',
  pg_temp.listed(6));
select pg_temp.outcome('1h a clinician at another hospital sees only that hospital''s', '1|3:GCR', pg_temp.listed(7));
select pg_temp.outcome('1i and nobody when naming hospital H', '0|none', pg_temp.listed(7, at_facility => 2));
select pg_temp.outcome('1j the group''s organiser sees only the group''s', '1|4:GCR', pg_temp.listed(8));
select pg_temp.outcome('1k so does its volunteer', '1|4:GCR', pg_temp.listed(9));
select pg_temp.outcome('1l a volunteer of the group outside the campaign sees nobody', '0|none', pg_temp.listed(10));
select pg_temp.outcome('1m one campaign''s people only', '1|1:GCR', pg_temp.listed(1, campaign => 1));
select pg_temp.outcome('1n a campaign the clinician cannot see lists nobody', '0|none', pg_temp.listed(1, campaign => 2));
select pg_temp.outcome('1o nor does the clinician in no campaign see campaign 1 by naming it', '0|none',
  pg_temp.listed(6, campaign => 1));
select pg_temp.outcome('1p a person''s name, age, phone and campaign',
  'Ada Person/30/+2348000000001/5f070000-0000-4000-8000-000000000001|Bayo Person/30/+2348000000002/-', pg_temp.as_person(1,
    format('select string_agg(concat_ws(''/'', full_name, age_years, phone, coalesce(campaign_id::text, ''-'')), ''|'' order by id)
      from pg_temp.sensitive_follow_ups(%L, null, null, null, 51)', pg_temp.fid('00', 2))));

-- 2. The rule, at the clinic: every state of the three fields for a reactive (registrations 101-118) and a positive
-- result (201-218), and every other result with nothing recorded (301-313).
create temporary table fu_states (n integer primary key, given boolean, counselled boolean, referred text, missing text)
  on commit drop;
insert into fu_states values
  (1, true, true, 'Fictional Clinic', ''), (2, true, true, null, 'R'),
  (3, true, false, 'Fictional Clinic', 'C'), (4, true, false, null, 'CR'),
  (5, true, null, 'Fictional Clinic', 'C'), (6, true, null, null, 'CR'),
  (7, false, true, 'Fictional Clinic', 'G'), (8, false, true, null, 'GR'),
  (9, false, false, 'Fictional Clinic', 'GC'), (10, false, false, null, 'GCR'),
  (11, false, null, 'Fictional Clinic', 'GC'), (12, false, null, null, 'GCR'),
  (13, null, true, 'Fictional Clinic', 'G'), (14, null, true, null, 'GR'),
  (15, null, false, 'Fictional Clinic', 'GC'), (16, null, false, null, 'GCR'),
  (17, null, null, 'Fictional Clinic', 'GC'), (18, null, null, null, 'GCR');
create temporary table fu_other (n integer primary key, test text, result text) on commit drop;
insert into fu_other values
  (1, 'hiv', 'non_reactive'), (2, 'hbsag', 'invalid'), (3, 'syphilis', 'not_done'), (4, 'pregnancy', 'negative'),
  (5, 'pregnancy', 'invalid'), (6, 'pregnancy', 'not_done'), (7, 'genotype', 'AA'), (8, 'genotype', 'AS'),
  (9, 'genotype', 'AC'), (10, 'genotype', 'SS'), (11, 'genotype', 'SC'), (12, 'genotype', 'CC'), (13, 'genotype', 'invalid');
set local session_replication_role = replica;
select pg_temp.register(100 + n, 11, null, 'Rule Person ' || n), pg_temp.register(200 + n, 11, null, 'Rule Person ' || n),
       pg_temp.tested(100 + n, 11, 'anti_hcv', 'reactive', given, counselled, referred, '2026-12-17 09:00+00'),
       pg_temp.tested(200 + n, 11, 'pregnancy', 'positive', given, counselled, referred, '2026-12-17 10:00+00')
  from fu_states \g /dev/null
select pg_temp.register(300 + n, 11, null, 'Rule Person ' || n),
       pg_temp.tested(300 + n, 11, test, result, null, null, null, '2026-12-17 08:00+00') from fu_other \g /dev/null
set local session_replication_role = origin;
select pg_temp.outcome('2a every state of the fields, for a reactive and a positive result; no other result',
  (select '34|' || string_agg(base + n || ':' || missing, ',' order by base, n)
     from fu_states cross join (values (100), (200)) result(base) where missing <> ''), pg_temp.listed(11, lim => 101));

-- 3. What clears it.
select pg_temp.outcome('3a the nurse records that the result was given in person', 'rows 1',
  pg_temp.change(2, 1, 'hiv', 'result_given_in_person = true'));
select pg_temp.outcome('3b which leaves the other two', '1|1:CR', pg_temp.listed(1, campaign => 1));
select pg_temp.outcome('3c the counselling too', 'rows 1', pg_temp.change(2, 1, 'hiv', 'posttest_counselled = true'));
select pg_temp.outcome('3d which leaves the referral', '1|1:R', pg_temp.listed(1, campaign => 1));
select pg_temp.outcome('3e and the referral', 'rows 1', pg_temp.change(2, 1, 'hiv', 'referred_to = ''Fictional Clinic'''));
select pg_temp.outcome('3f all three recorded: off the list', '0|none', pg_temp.listed(1, campaign => 1));
select pg_temp.outcome('3g a tick taken back puts the person on it again', 'rows 1',
  pg_temp.change(2, 1, 'hiv', 'posttest_counselled = false'));
select pg_temp.outcome('3h still from when the result was first recorded', '1:C 1797498000000001',
  pg_temp.as_person(1, format('select right(id::text, 1) || '':'' || case when not_counselled then ''C'' end || '' '' || cursor_micros
    from pg_temp.sensitive_follow_ups(%L, %L, null, null, 51)', pg_temp.fid('00', 2), pg_temp.fid('07', 1))));
select pg_temp.outcome('3i corrected to non-reactive', 'rows 1', pg_temp.change(1, 1, 'hiv', 'result = ''non_reactive'''));
select pg_temp.outcome('3j off the list', '0|none', pg_temp.listed(1, campaign => 1));
select pg_temp.outcome('3k corrected the other way, registration 5 joins it', 'rows 1',
  pg_temp.change(1, 5, 'hiv', 'result = ''reactive'''));
select pg_temp.outcome('3l with nothing recorded', '1|5:GCR', pg_temp.listed(1, campaign => 1));
-- (As the owner: an emergency stop of every test at H.)
insert into outreach.sensitive_test_settings (facility_id, disabled_tests, reason)
values (pg_temp.fid('00', 2), '{hiv,hbsag,anti_hcv,anti_hav_igm,syphilis,pregnancy,genotype}', 'Synthetic: emergency stop');
select pg_temp.outcome('3m a test the owner has since switched off still needs its follow-up', '2|2:GCR,5:GCR', pg_temp.listed(1));
select pg_temp.outcome('3m2 which cannot be recorded while the test is off (the contract: keep it on paper)',
  '55000: OUTREACH_SENSITIVE_TEST_OFF', pg_temp.change(1, 5, 'hiv',
    'result_given_in_person = true, posttest_counselled = true, referred_to = ''Fictional Clinic'''));
select pg_temp.outcome('3m3 so the person stays on it', '2|2:GCR,5:GCR', pg_temp.listed(1));
select pg_temp.outcome('3n withdrawn as not done', 'rows 1', pg_temp.change(1, 5, 'hiv', 'result = ''not_done'''));
select pg_temp.outcome('3o off the list', '1|2:GCR', pg_temp.listed(1));
delete from outreach.sensitive_test_settings where facility_id = pg_temp.fid('00', 2);
-- (As the owner: Health ID pauses group G, and then makes it active again.)
update identity.outreach_organisations set status = 'suspended', suspended_at = clock_timestamp(),
  suspended_by_account_id = pg_temp.fid('01', 12), suspension_reason = 'Synthetic: paused' where facility_id = pg_temp.fid('00', 22);
select pg_temp.outcome('3o2 a paused group still reads its list', '1|4:GCR', pg_temp.listed(8));
select pg_temp.outcome('3o3 and can save no follow-up', '55000: OUTREACH_ORGANISER_SUSPENDED',
  pg_temp.change(8, 4, 'pregnancy', 'posttest_counselled = true'));
update identity.outreach_organisations set status = 'active', suspended_at = null, suspended_by_account_id = null,
  suspension_reason = null where facility_id = pg_temp.fid('00', 22);
-- Support redacts registration 4 (0116: an outreach group's unlinked registration).
do $$
begin
  perform set_config('app.actor_subject', 'synthetic:fu-support', true), set_config('app.facility_id', '', true),
          set_config('app.membership_id', '', true), set_config('app.correlation_id', 'outreach-follow-ups-suite', true),
          set_config('app.purpose_of_use', 'healthcare-operations', true);
  set local role hid_identity_api_runtime;
  perform identity.admin_redact_outreach_registration('5f080000-0000-4000-8000-000000000004', 'Caller asked us to delete her details');
  reset role;
end $$;
select pg_temp.outcome('3p a redacted registration is off the list', '0|none', pg_temp.listed(8));

-- 4. One item per registration: registration 2 (its syphilis result open since 09:00:00.000002) with three more tests,
-- each open one missing a field the others have, and a finished one recorded before them all.
select pg_temp.outcome('4a the syphilis result misses only the counselling', 'rows 1',
  pg_temp.change(1, 2, 'syphilis', 'result_given_in_person = true, referred_to = ''Fictional Clinic'''));
set local session_replication_role = replica;
select pg_temp.tested(2, 1, 'hbsag', 'reactive', true, true, null, '2026-12-17 08:30:00.000007+00'),
       pg_temp.tested(2, 1, 'pregnancy', 'positive', false, true, 'Fictional Clinic', '2026-12-17 10:00+00'),
       pg_temp.tested(2, 1, 'hiv', 'reactive', true, true, 'Fictional Clinic', '2026-12-17 08:00+00') \g /dev/null
set local session_replication_role = origin;
create function pg_temp.waiting(person integer) returns text language sql as $$
  select pg_temp.as_person(person, format('select max(total) || '' '' || string_agg(concat_ws(''/'', right(id::text, 1),
      to_char(waiting_since at time zone ''UTC'', ''HH24:MI:SS.US''), concat(case when result_not_given then ''G'' end,
      case when not_counselled then ''C'' end, case when not_referred then ''R'' end)), '','')
    from pg_temp.sensitive_follow_ups(%L, null, null, null, 51)', pg_temp.fid('00', 2))) $$;
select pg_temp.outcome('4b three open tests are one item: all that any misses, waiting since the earliest open one',
  '1 2/08:30:00.000007/GCR', pg_temp.waiting(1));
select pg_temp.outcome('4c the pregnancy test finished', 'rows 1', pg_temp.change(1, 2, 'pregnancy', 'result_given_in_person = true'));
select pg_temp.outcome('4d only what the other two miss', '1 2/08:30:00.000007/CR', pg_temp.waiting(1));
select pg_temp.outcome('4e the hepatitis B result, the earliest, finished', 'rows 1',
  pg_temp.change(1, 2, 'hbsag', 'referred_to = ''Fictional Clinic'''));
select pg_temp.outcome('4f waits since the syphilis result', '1 2/09:00:00.000002/C', pg_temp.waiting(1));

-- 5. Order and paging, at the clinic: registrations 401-405, 402 to 405 within two microseconds, 403 and 404 at the same
-- one (section 2's results are taken away first).
set local session_replication_role = replica;
delete from outreach.registration_sensitive_tests where facility_id = pg_temp.fid('00', 32);
select pg_temp.register(c, 11, null, 'Page Person ' || c), pg_temp.tested(c, 11, 'hiv', 'reactive', null, true, 'Fictional Clinic',
         at::timestamptz)
  from (values (405, '2026-12-17 23:59:59.123457+00'), (404, '2026-12-17 23:59:59.123456+00'),
               (403, '2026-12-17 23:59:59.123456+00'), (402, '2026-12-17 23:59:59.123455+00'),
               (401, '2026-12-16 23:59:59.999999+00')) made(c, at) \g /dev/null
set local session_replication_role = origin;
select pg_temp.outcome('5a longest waiting first, then by id', '5|401:G,402:G,403:G,404:G,405:G', pg_temp.listed(11));
-- As the service pages by 2: it asks for one more, answers two, and sends the last one's cursor_micros and id back.
create function pg_temp.cursor_of(c integer) returns text language sql as $$
  select pg_temp.as_person(11, format('select cursor_micros from pg_temp.sensitive_follow_ups(%L, null, null, null, 51)
    where id = %L', pg_temp.fid('00', 32), pg_temp.fid('08', c))) $$;
select pg_temp.outcome('5b the first page, and one more', '5|401:G,402:G,403:G', pg_temp.listed(11, lim => 3));
select pg_temp.outcome('5c the page after 402', '5|403:G,404:G,405:G',
  pg_temp.listed(11, lim => 3, after_micros => pg_temp.cursor_of(402), after_case => 402));
select pg_temp.outcome('5d a page that ends between two at the same moment goes on with the other', '5|404:G,405:G',
  pg_temp.listed(11, lim => 3, after_micros => pg_temp.cursor_of(403), after_case => 403));
select pg_temp.outcome('5e past the last one: nobody, and still the whole count', '5|none',
  pg_temp.listed(11, lim => 3, after_micros => pg_temp.cursor_of(405), after_case => 405));
select pg_temp.outcome('5f the cursor is the time in whole microseconds', '1797551999123456', pg_temp.cursor_of(403));

-- 6. What an answer and its audit row hold.
select pg_temp.outcome('6a an answer names no test and no result', 'total,id,full_name,age_years,phone,campaign_id,waiting_since,'
    || 'result_not_given,not_counselled,not_referred,cursor_micros|false',
  pg_temp.as_person(11, format($q$select (select string_agg(key, ',' order by position)
        from json_object_keys((array_agg(row_to_json(page)))[1]) with ordinality keys(key, position)) || '|'
      || bool_or(row_to_json(page)::text ~* 'hiv|hbsag|hcv|hav|syphilis|pregnan|genotype|reactive|positive|negative')::text
    from pg_temp.sensitive_follow_ups(%L, null, null, null, 51) page$q$, pg_temp.fid('00', 32))));
select pg_temp.outcome('6b the runtime writes the audit row of a read, with and without a campaign', 'rows 1/rows 1',
  pg_temp.as_person(1, format('select pg_temp.record_follow_ups_read(%L, %L, %L, %L, %L, %L, null, %L)',
      'outreach-follow-ups-suite', 'synthetic:fu-clinician', pg_temp.fid('01', 1), pg_temp.fid('03', 1), pg_temp.fid('00', 1),
      pg_temp.fid('00', 2), '{"campaignId":null}'), false) || '/'
  || pg_temp.as_person(1, format('select pg_temp.record_follow_ups_read(%L, %L, %L, %L, %L, %L, %L, %L)',
      'outreach-follow-ups-suite', 'synthetic:fu-clinician', pg_temp.fid('01', 1), pg_temp.fid('03', 1), pg_temp.fid('00', 1),
      pg_temp.fid('00', 2), pg_temp.fid('07', 1), json_build_object('campaignId', pg_temp.fid('07', 1))), false));
select pg_temp.outcome('6c it holds ids and the campaign asked for, never how many it answered',
  'success/outreach-sensitive-follow-ups/-/-|'
    || 'success/outreach-sensitive-follow-ups/5f070000-0000-4000-8000-000000000001/5f070000-0000-4000-8000-000000000001',
  (select string_agg(concat_ws('/', outcome, resource_type, coalesce(resource_id, '-'),
            coalesce(details ->> 'campaignId', '-')), '|' order by sequence_id)
     from audit.events where correlation_id = 'outreach-follow-ups-suite' and action = 'outreach.sensitive-follow-ups.read'
      and actor_account_id = pg_temp.fid('01', 1) and actor_membership_id = pg_temp.fid('03', 1)
      and facility_id = pg_temp.fid('00', 2) and organization_id = pg_temp.fid('00', 1) and patient_id is null
      and (select count(*) from jsonb_object_keys(details)) = 1));

-- 7. Result.
do $$
declare failed text;
begin
  select string_agg(format('%s: expected [%s] got [%s]', name, expected, coalesce(actual, 'null')), E'\n' order by seq)
    into failed from pg_temp.fu_cases where actual is distinct from expected;
  if failed is not null then
    raise exception E'Outreach sensitive follow-ups suite failed:\n%', failed;
  end if;
  raise notice 'Outreach sensitive follow-ups suite: % cases passed', (select count(*) from pg_temp.fu_cases);
end $$;

rollback;

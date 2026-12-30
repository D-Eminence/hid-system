\set ON_ERROR_STOP on
-- An organiser ends a volunteer's access to their outreach group (0179): what
-- ends, what stays, who may do it, and coming back by a new invitation.
-- Rollback-only. Fictional people, groups and places only.
--
-- Fixtures are inserted with session_replication_role = replica. Every case
-- then runs, with every trigger and RLS policy, as the production runtime role
-- under the session its service sets; the suite is run with a superuser as the
-- tables' owner and with an ordinary one, whom the forced row rules bind too.
-- What needs two connections (a removal at the same moment as an acceptance, a
-- new campaign or a save) is in
-- services/identity-api/scripts/verify-outreach-organisers-runtime.mjs. Each
-- case records its outcome and the suite fails at the end listing every case
-- whose outcome differs.
begin;

create temporary table tr_cases (seq serial, name text primary key, expected text not null, actual text) on commit drop;
grant select, insert on tr_cases to public;
grant usage on sequence tr_cases_seq_seq to public;
create temporary table tr_ids (label text primary key, id uuid) on commit drop;
grant select, insert, update on tr_ids to public;

create function pg_temp.hex(seed text) returns text language sql immutable as $$
  select encode(sha256(convert_to(seed, 'UTF8')), 'hex') $$;
create function pg_temp.id(wanted text) returns uuid language sql stable as $$
  select id from pg_temp.tr_ids where label = wanted $$;
create function pg_temp.password_hash() returns text language sql immutable as $$
  select '$argon2id$v=19$m=65536,t=3,p=1$c3ludGhldGljc2FsdA$' || repeat('A', 43) $$;
grant execute on function pg_temp.hex(text), pg_temp.id(text), pg_temp.password_hash() to public;

-- 1. Fixtures. Groups: G active, G2 another, S suspended, Q a sealed QA group;
-- H a hospital. Each group's organiser is '<group>o' and has one volunteer
-- '<group>v'. G also has: go2, a second organiser; gw, another volunteer; ga,
-- a volunteer who is an admin of campaigns; gi, whose membership ended but is
-- still written down as an admin of one. d is a doctor at H who also helps G.
create temporary table tr_people (label text primary key, person text, facility text, role_code text, note text) on commit drop;
insert into tr_people values
  ('go', 'go', 'g', 'outreach_organiser', ''), ('go2', 'go2', 'g', 'outreach_organiser', ''),
  ('gv', 'gv', 'g', 'outreach_volunteer', ''), ('gw', 'gw', 'g', 'outreach_volunteer', ''),
  ('ga', 'ga', 'g', 'outreach_volunteer', ''), ('gi', 'gi', 'g', 'outreach_volunteer', 'ended'),
  ('g2o', 'g2o', 'g2', 'outreach_organiser', ''), ('g2v', 'g2v', 'g2', 'outreach_volunteer', ''),
  ('so', 'so', 's', 'outreach_organiser', ''), ('sv', 'sv', 's', 'outreach_volunteer', ''),
  ('qo', 'qo', 'q', 'outreach_organiser', ''), ('qv', 'qv', 'q', 'outreach_volunteer', ''),
  ('ho', 'ho', 'h', 'org_admin', ''), ('hd', 'd', 'h', 'doctor', ''), ('gd', 'd', 'g', 'outreach_volunteer', '');
insert into tr_ids select 'mem:' || label, gen_random_uuid() from tr_people;
insert into tr_ids select kind || ':' || person, gen_random_uuid()
  from (select distinct person from tr_people) people cross join unnest(array['acct', 'staff']) kind;
insert into tr_ids select kind || ':' || facility, gen_random_uuid()
  from unnest(array['g', 'g2', 's', 'q', 'h']) facility cross join unnest(array['org', 'fac']) kind;

set local session_replication_role = replica;
insert into identity.organizations (id, name, slug)
select pg_temp.id('org:' || f), 'Removal Suite ' || f, 'removal-suite-' || f from unnest(array['g', 'g2', 's', 'q', 'h']) f;
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
select pg_temp.id('fac:' || f), pg_temp.id('org:' || f), 'Removal Suite ' || f, 'REMOVAL-SUITE-' || upper(f), 'Africa/Lagos', true, 'verified'
  from unnest(array['g', 'g2', 's', 'q', 'h']) f;
insert into auth.accounts (id, subject, email, display_name, password_hash, password_algorithm, status)
select pg_temp.id('acct:' || person), 'synthetic:tr-' || person, 'tr-' || person || '@example.invalid', 'Person ' || person,
       pg_temp.password_hash(), 'argon2id', 'active' from (select distinct person from tr_people) people;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active)
select pg_temp.id('staff:' || person), pg_temp.id('acct:' || person), 'Person ' || person, 'tr-' || person || '@example.invalid',
       'verified', 'nurse', true from (select distinct person from tr_people) people;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id, membership_role,
  app_role, is_primary, active)
select pg_temp.id('mem:' || label), pg_temp.id('staff:' || person), pg_temp.id('acct:' || person), pg_temp.id('org:' || facility),
       pg_temp.id('fac:' || facility), role_code, role_code, label <> 'gd', note <> 'ended' from tr_people;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason, granted_at,
  revoked_at, revoked_by, revocation_reason)
select gen_random_uuid(), pg_temp.id('acct:' || person), role_code, 'facility', pg_temp.id('mem:' || label),
       pg_temp.id('fac:' || facility), 'Synthetic removal suite role', clock_timestamp() - interval '9 days',
       case when note = 'ended' then clock_timestamp() end, case when note = 'ended' then pg_temp.id('acct:go') end,
       case when note = 'ended' then 'Synthetic revocation' end
  from tr_people;
insert into identity.outreach_organisations (organization_id, facility_id, kind, display_name, organiser_account_id,
  contact_phone_lookup_hmac, contact_phone_ciphertext, contact_key_version, origin, terms_version, terms_accepted_at,
  status, suspended_by_account_id, suspended_at, suspension_reason)
select pg_temp.id('org:' || f), pg_temp.id('fac:' || f), 'group', 'QA Removal Suite ' || f, pg_temp.id('acct:' || f || 'o'),
       pg_temp.hex('phone-' || f), decode(repeat('ab', 32), 'hex'), 'k1', 'existing_account', '2026-11-01', clock_timestamp(),
       case when f = 's' then 'suspended' else 'active' end,
       case when f = 's' then pg_temp.id('acct:ho') end, case when f = 's' then clock_timestamp() end,
       case when f = 's' then 'Synthetic suspension' end
  from unnest(array['g', 'g2', 's', 'q']) f;
insert into identity.sealed_qa_members (member_kind, member_id) values
  ('organization', pg_temp.id('org:q')), ('facility', pg_temp.id('fac:q')),
  ('account', pg_temp.id('acct:qo')), ('account', pg_temp.id('acct:qv'));
-- G's campaigns: 'main' run by go; ga is the only admin of 'solo' (go is an
-- enumerator in it), of 'bare' (go is not in it), of 'planned' and of the closed
-- ones, 'closed' and 'done' (in which ga recorded a reactive result);
-- 'shared' has go2 as well, 'ghost' has gi, whose membership ended. go2 created
-- those that go does not run, except 'own': go made it and left it to ga. All
-- were made before today, not in this transaction.
create temporary table tr_campaigns (label text primary key, facility text, status text, places text[]) on commit drop;
insert into tr_campaigns values
  ('main', 'g', 'active', '{go:admin,gv:enumerator,gw:enumerator,ga:enumerator,gd:enumerator}'),
  ('solo', 'g', 'active', '{ga:admin,go:enumerator,gw:enumerator}'), ('bare', 'g', 'active', '{ga:admin}'),
  ('planned', 'g', 'planned', '{ga:admin}'), ('closed', 'g', 'closed', '{ga:admin,gv:enumerator}'),
  ('done', 'g', 'closed', '{ga:admin}'),
  ('shared', 'g', 'active', '{ga:admin,go2:admin}'), ('ghost', 'g', 'active', '{ga:admin,gi:admin}'),
  ('own', 'g', 'active', '{ga:admin}'),
  ('g2', 'g2', 'active', '{g2o:admin,g2v:enumerator}'), ('q', 'q', 'active', '{qo:admin,qv:enumerator}');
insert into tr_ids select 'camp:' || label, gen_random_uuid() from tr_campaigns;
insert into outreach.campaigns (id, facility_id, created_by_account_id, created_by_membership_id, name, services, status,
  starts_at, closed_at, created_at)
select pg_temp.id('camp:' || label), pg_temp.id('fac:' || facility), pg_temp.id('acct:' || creator),
       pg_temp.id('mem:' || creator), 'Campaign ' || label, array['registration']::text[], status,
       clock_timestamp() - interval '9 days', case when status = 'closed' then clock_timestamp() end,
       clock_timestamp() - interval '9 days'
  from tr_campaigns cross join lateral (select case when facility = 'g' and label not in ('main', 'own') then 'go2' else facility || 'o' end) run_by(creator);
insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
  added_by_membership_id, created_at)
select pg_temp.id('camp:' || label), pg_temp.id('fac:' || facility), pg_temp.id('mem:' || split_part(place, ':', 1)),
       split_part(place, ':', 2), pg_temp.id('acct:' || facility || 'o'), pg_temp.id('mem:' || facility || 'o'),
       timestamptz '2026-11-20 09:00+01'
  from tr_campaigns cross join unnest(places) place;
-- What gv recorded before: a person with consent, health checks and a
-- sensitive result, in 'main'.
insert into tr_ids values ('case:gv', gen_random_uuid());
insert into outreach.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id,
  local_command_id, temporary_patient_id, full_name, sex, age_years, phone, campaign_id)
values (pg_temp.id('case:gv'), pg_temp.id('fac:g'), pg_temp.id('acct:gv'), pg_temp.id('mem:gv'), gen_random_uuid(),
  'tmp_' || gen_random_uuid(), 'Funke Example', 'female', 40, '+2348000000001', pg_temp.id('camp:main'));
insert into outreach.registration_consents (registration_case_id, facility_id, consent_text_version, language, method,
  captured_by_account_id, captured_by_membership_id)
values (pg_temp.id('case:gv'), pg_temp.id('fac:g'), 'notice-2026-11-01', 'yo', 'self_ticked', pg_temp.id('acct:gv'), pg_temp.id('mem:gv'));
insert into outreach.registration_screenings (registration_case_id, facility_id, pulse_bpm, version, recorded_by_account_id,
  recorded_by_membership_id, updated_by_account_id, updated_by_membership_id, idempotency_key, request_sha256)
values (pg_temp.id('case:gv'), pg_temp.id('fac:g'), 72, 1, pg_temp.id('acct:gv'), pg_temp.id('mem:gv'), pg_temp.id('acct:gv'),
  pg_temp.id('mem:gv'), 'removal-suite-key-0001', repeat('a', 64));
insert into outreach.registration_sensitive_tests (registration_case_id, test, facility_id, result, consented, version, set_version,
  recorded_by_account_id, recorded_by_membership_id, updated_by_account_id, updated_by_membership_id, idempotency_key, request_sha256)
values (pg_temp.id('case:gv'), 'syphilis', pg_temp.id('fac:g'), 'reactive', true, 1, 1, pg_temp.id('acct:gv'), pg_temp.id('mem:gv'),
  pg_temp.id('acct:gv'), pg_temp.id('mem:gv'), 'removal-suite-key-0002', repeat('b', 64));
-- And ga: a person with a reactive result, in 'done', which has been closed since.
insert into tr_ids values ('case:ga', gen_random_uuid());
insert into outreach.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id,
  local_command_id, temporary_patient_id, full_name, sex, age_years, phone, campaign_id)
values (pg_temp.id('case:ga'), pg_temp.id('fac:g'), pg_temp.id('acct:ga'), pg_temp.id('mem:ga'), gen_random_uuid(),
  'tmp_' || gen_random_uuid(), 'Bola Example', 'female', 31, '+2348000000003', pg_temp.id('camp:done'));
insert into outreach.registration_sensitive_tests (registration_case_id, test, facility_id, result, consented, version, set_version,
  recorded_by_account_id, recorded_by_membership_id, updated_by_account_id, updated_by_membership_id, idempotency_key, request_sha256)
values (pg_temp.id('case:ga'), 'syphilis', pg_temp.id('fac:g'), 'reactive', true, 1, 1, pg_temp.id('acct:ga'), pg_temp.id('mem:ga'),
  pg_temp.id('acct:ga'), pg_temp.id('mem:ga'), 'removal-suite-key-0004', repeat('d', 64));
set local session_replication_role = origin;

-- Who is in a campaign, as 'person:role', from the superuser's view.
create function pg_temp.members_of(campaign text) returns text language sql stable as $$
  select coalesce(string_agg(replace(label.label, 'mem:', '') || ':' || member.role, ' '
           order by replace(label.label, 'mem:', '')), 'none')
    from outreach.campaign_members member join pg_temp.tr_ids label on label.id = member.membership_id and label.label like 'mem:%'
   where member.campaign_id = pg_temp.id('camp:' || campaign) $$;
-- A membership and its unrevoked roles, as 'active outreach_volunteer'.
create function pg_temp.standing(person text) returns text language sql stable as $$
  select case when membership.active then 'active ' else 'ended ' end || coalesce((
           select string_agg(role_code, ',' order by role_code) from auth.account_roles assignment
            where assignment.membership_id = membership.id and assignment.revoked_at is null), 'no role')
    from identity.staff_facility_memberships membership where membership.id = pg_temp.id('mem:' || person) $$;
-- Everything a removal could touch at a group, for "changes nothing".
create function pg_temp.picture(facility text) returns text language sql stable as $$
  select md5(coalesce((select string_agg(row::text, ',' order by id) from identity.staff_facility_memberships row where facility_id = pg_temp.id('fac:' || facility)), '')
    || coalesce((select string_agg(row::text, ',' order by id) from auth.account_roles row where facility_id = pg_temp.id('fac:' || facility)), '')
    || coalesce((select string_agg(row::text, ',' order by id) from outreach.campaign_members row where facility_id = pg_temp.id('fac:' || facility)), '')
    || coalesce((select string_agg(row::text, ',' order by facility_id) from identity.outreach_organisations row where facility_id = pg_temp.id('fac:' || facility)), '')
    || (select count(*) from outreach.campaign_events) || (select count(*) from audit.events)
    || (select count(*) from outreach.privileged_runs)) $$;

-- Runs a statement as run_role with the session a service sets; see the header
-- of outreach-organiser-signup.integration.sql, whose harness this is.
create function pg_temp.tr_try(run_role text, subject text, facility text, membership text, purpose text,
  statement text, keep boolean, kind text) returns text language plpgsql as $$
declare outcome text; affected bigint;
begin
  perform set_config('app.actor_subject', coalesce(subject, ''), true),
          set_config('app.facility_id', coalesce(facility, ''), true),
          set_config('app.membership_id', coalesce(membership, ''), true),
          set_config('app.correlation_id', 'team-removal-suite', true),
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
    if not keep then raise exception using errcode = 'P0001', message = 'team-removal-suite: undo'; end if;
  exception when others then
    if sqlerrm <> 'team-removal-suite: undo' then outcome := sqlstate || ': ' || sqlerrm; end if;
  end;
  reset role;
  return outcome;
end $$;
create function pg_temp.note(case_name text, expected text, actual text) returns void language sql as $$
  insert into pg_temp.tr_cases (name, expected, actual) values (case_name, expected, actual) $$;
create function pg_temp.facility_of(label text) returns text language sql stable as $$
  select membership.facility_id::text from identity.staff_facility_memberships membership where membership.id = pg_temp.id('mem:' || label) $$;
create function pg_temp.subject_of(label text) returns text language sql stable as $$
  select account.subject from identity.staff_facility_memberships membership join auth.accounts account on account.id = membership.account_id
   where membership.id = pg_temp.id('mem:' || label) $$;
create function pg_temp.auth_case(case_name text, expected text, statement text, kind text default 'query')
returns void language sql as $$
  select pg_temp.note(case_name, expected, pg_temp.tr_try('hid_identity_api_runtime', 'system:auth', null, null, null,
    statement, true, kind)) $$;
-- A signed-in person in Identity: at a membership's facility, or (account_only) with no facility chosen.
create function pg_temp.staff_case(case_name text, expected text, label text, statement text, account_only boolean default false,
  keep boolean default true) returns void language sql as $$
  select pg_temp.note(case_name, expected, pg_temp.tr_try('hid_identity_api_runtime', pg_temp.subject_of(label),
    case when not account_only then pg_temp.facility_of(label) end, case when not account_only then pg_temp.id('mem:' || label)::text end,
    'healthcare-operations', statement, keep, 'query')) $$;
create function pg_temp.outreach_case(case_name text, expected text, label text, statement text,
  keep boolean default false, kind text default 'query') returns void language sql as $$
  select pg_temp.note(case_name, expected, pg_temp.tr_try('hid_outreach_api_runtime', pg_temp.subject_of(label),
    pg_temp.facility_of(label), pg_temp.id('mem:' || label)::text, 'direct-care', statement, keep, kind)) $$;
create function pg_temp.remove(label text, reason text default null) returns text language sql stable as $$
  select format('select campaigns_handed_over from identity.end_outreach_team_membership(%L, %L)', pg_temp.id('mem:' || label), reason) $$;

-- 2. Before: gv sees and does everything a volunteer can. The same statements
-- are asked again after the removal.
create temporary table tr_doors (n integer primary key, what text, service text, statement text, open text, shut text) on commit drop;
insert into tr_doors values
  (1, 'the group''s campaigns', 'outreach', 'select count(*) from outreach.campaigns', '9', '0'),
  (2, 'the campaigns'' members', 'outreach', format('select count(*) from outreach.campaign_members where campaign_id = %L', pg_temp.id('camp:main')), '5', '0'),
  (3, 'the members by name', 'outreach', format('select count(*) from outreach.campaign_staff(%L)', pg_temp.id('camp:main')), '5', '0'),
  (4, 'the people registered (the list, and what an export reads)', 'outreach', 'select full_name from outreach.registration_cases', 'Funke Example', 'none'),
  (5, 'their consent', 'outreach', 'select method from outreach.registration_consents', 'self_ticked', 'none'),
  (6, 'their health checks', 'outreach', 'select pulse_bpm from outreach.registration_screenings', '72', 'none'),
  (7, 'their sensitive results', 'outreach', 'select result from outreach.registration_sensitive_tests', 'reactive', 'none'),
  (8, 'their Health IDs at outreach', 'outreach', format('select count(*) from identity.outreach_registration_health_ids_for(array[%L]::uuid[])', pg_temp.id('case:gv')), '0', '0'),
  (9, 'the group''s status', 'outreach', format('select outreach.context_allows(%L, %L)', pg_temp.id('fac:g'), 'outreach.registration.read'), 'true', 'false'),
  (10, 'a person''s details before a Health ID is made', 'owner', format('select full_name from identity.outreach_health_id_registration(%L)', pg_temp.id('case:gv')),
    'Funke Example', '42501: OUTREACH_REGISTRATION_NOT_FOUND'),
  (11, 'the membership itself', 'identity', format('select identity.has_active_membership(%L, %L, %L)', 'synthetic:tr-gv', pg_temp.id('mem:gv'), pg_temp.id('fac:g')), 'true', 'false');
-- 0119's read is the owner's alone; Identity reaches it through the commands that send a code or make a Health ID.
create function pg_temp.door(n integer, label text) returns text language sql as $$
  select pg_temp.tr_try(case door.service when 'outreach' then 'hid_outreach_api_runtime' when 'identity' then 'hid_identity_api_runtime'
      else (select pg_get_userbyid(relowner)::text from pg_class where oid = 'outreach.campaigns'::regclass) end,
    pg_temp.subject_of(label), pg_temp.facility_of(label), pg_temp.id('mem:' || label)::text, 'direct-care', door.statement, false, 'query')
    from pg_temp.tr_doors door where door.n = $1 $$;
select pg_temp.note(format('1.%s before: gv reads %s', n, what), open, pg_temp.door(n, 'gv')) from tr_doors order by n;
create function pg_temp.registration(label text, campaign text) returns text language sql as $$
  select format($s$insert into outreach.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id,
      local_command_id, temporary_patient_id, full_name, sex, age_years, phone, campaign_id)
    select id, %1$L, %2$L, %3$L, gen_random_uuid(), 'tmp_' || gen_random_uuid(), 'Musa Example', 'male', 50, '+2348000000002', %4$L
      from (values ('5a000000-0000-4000-8000-000000000001'::uuid)) new_case(id);
    insert into outreach.registration_consents (registration_case_id, facility_id, consent_text_version, language, method,
      captured_by_account_id, captured_by_membership_id) values ('5a000000-0000-4000-8000-000000000001', %1$L, 'notice-2026-11-01',
      'yo', 'self_ticked', %2$L, %3$L);
    set constraints outreach.outreach_registration_consent_required immediate;
    set constraints outreach.outreach_registration_consent_required deferred$s$, membership.facility_id, membership.account_id,
    membership.id, pg_temp.id('camp:' || campaign))
    from identity.staff_facility_memberships membership where membership.id = pg_temp.id('mem:' || label) $$;
create function pg_temp.new_pulse() returns text language sql as $$
  select format($s$update outreach.registration_screenings set pulse_bpm = 80, version = version + 1, updated_by_account_id = %L,
    updated_by_membership_id = %L, idempotency_key = 'removal-suite-key-0003', request_sha256 = repeat('c', 64)
    where registration_case_id = %L$s$, pg_temp.id('acct:gv'), pg_temp.id('mem:gv'), pg_temp.id('case:gv')) $$;
select pg_temp.outreach_case('1.12 before: gv registers a person', 'ok', 'gv', pg_temp.registration('gv', 'main'), kind => 'statement');
select pg_temp.outreach_case('1.13 before: gv changes the health checks', 'rows 1', 'gv', pg_temp.new_pulse(), kind => 'count');

-- 3. Who may not, and who cannot be removed. Nothing changes.
insert into tr_ids values ('nobody', gen_random_uuid()), ('mem:nobody', gen_random_uuid());
create temporary table tr_pictures (label text primary key, picture text) on commit drop;
insert into tr_pictures values ('g', pg_temp.picture('g'));
select pg_temp.staff_case('2a a volunteer cannot remove anyone', '42501: OUTREACH_ORGANISER_PERMISSION_DENIED', 'gw', pg_temp.remove('gv'));
select pg_temp.staff_case('2b nor themself', '42501: OUTREACH_ORGANISER_PERMISSION_DENIED', 'gv', pg_temp.remove('gv'));
select pg_temp.staff_case('2c another group''s organiser finds nobody', 'P0002: OUTREACH_TEAM_MEMBER_NOT_FOUND', 'g2o', pg_temp.remove('gv'));
select pg_temp.staff_case('2d the organiser finds nobody of another group', 'P0002: OUTREACH_TEAM_MEMBER_NOT_FOUND', 'go', pg_temp.remove('g2v'));
select pg_temp.staff_case('2e nor a hospital''s', 'P0002: OUTREACH_TEAM_MEMBER_NOT_FOUND', 'go', pg_temp.remove('hd'));
select pg_temp.staff_case('2f nor an id that is nobody''s', 'P0002: OUTREACH_TEAM_MEMBER_NOT_FOUND', 'go', pg_temp.remove('nobody'));
select pg_temp.staff_case('2g nor no id at all', 'P0002: OUTREACH_TEAM_MEMBER_NOT_FOUND', 'go',
  'select campaigns_handed_over from identity.end_outreach_team_membership(null, null)');
select pg_temp.staff_case('2h the organiser cannot remove themself', 'P0001: OUTREACH_TEAM_MEMBER_ORGANISER', 'go', pg_temp.remove('go'));
select pg_temp.staff_case('2i nor another organiser', 'P0001: OUTREACH_TEAM_MEMBER_ORGANISER', 'go', pg_temp.remove('go2'));
select pg_temp.staff_case('2j a suspended group''s organiser removes nobody', '42501: OUTREACH_ORGANISER_PERMISSION_DENIED', 'so', pg_temp.remove('sv'));
select pg_temp.staff_case('2k a hospital''s administrator has 0086''s command, not this one', '42501: OUTREACH_ORGANISER_PERMISSION_DENIED', 'ho', pg_temp.remove('hd'));
select pg_temp.staff_case('2l the organiser with no facility chosen', '42501: OUTREACH_ORGANISER_PERMISSION_DENIED', 'go', pg_temp.remove('gv'), true);
select pg_temp.auth_case('2m nobody signed in', '42501: OUTREACH_ORGANISER_PERMISSION_DENIED', pg_temp.remove('gv'));
select pg_temp.staff_case('2n a reason of 301 characters', '22023: OUTREACH_TEAM_REASON_INVALID', 'go', pg_temp.remove('gv', repeat('x', 301)));
select pg_temp.outreach_case('2o outreach-api cannot run it', '42501: permission denied for function end_outreach_team_membership', 'go', pg_temp.remove('gv'));
select pg_temp.note('2p and nobody else can', 'hid_identity_runtime',
  (select string_agg(grantee.rolname, ' ' order by grantee.rolname) from pg_proc proc, aclexplode(proc.proacl) acl
     join pg_roles grantee on grantee.oid = acl.grantee
    where proc.oid = 'identity.end_outreach_team_membership(uuid,text)'::regprocedure and acl.grantee <> proc.proowner));
select pg_temp.note('2q all that changed nothing', 'true', (picture = pg_temp.picture('g'))::text) from tr_pictures where label = 'g';

-- 4. The organiser removes gv.
select pg_temp.staff_case('3a the organiser removes gv; no campaign needed an admin', '0', 'go', pg_temp.remove('gv', '  Moved to another town  '));
select pg_temp.note('3b the membership and its role ended together, by the organiser', 'ended no role / true true true',
  pg_temp.standing('gv') || ' / ' || (select (assignment.revoked_at = membership.updated_at) || ' ' || (assignment.revoked_by = pg_temp.id('acct:go'))
      || ' ' || (membership.row_version = 2)
    from auth.account_roles assignment join identity.staff_facility_memberships membership on membership.id = assignment.membership_id
   where membership.id = pg_temp.id('mem:gv')));
select pg_temp.note(format('3.%s after: gv no longer reads %s', n, what), shut, pg_temp.door(n, 'gv')) from tr_doors order by n;
select pg_temp.note('3.12 after: gv registers nobody', 'refused',
  case when pg_temp.tr_try('hid_outreach_api_runtime', 'synthetic:tr-gv', pg_temp.id('fac:g')::text, pg_temp.id('mem:gv')::text,
    'direct-care', pg_temp.registration('gv', 'main'), false, 'statement') like '42501:%' then 'refused' end);
select pg_temp.outreach_case('3.13 after: gv changes no health check', 'rows 0', 'gv', pg_temp.new_pulse(), kind => 'count');
select pg_temp.note('3.14 after: no other membership can stand in for theirs', 'none',
  pg_temp.tr_try('hid_outreach_api_runtime', 'synthetic:tr-gv', pg_temp.id('fac:g')::text, pg_temp.id('mem:gw')::text,
    'direct-care', 'select full_name from outreach.registration_cases', false, 'query'));
select pg_temp.note('3c the login stays, with its password and its staff record', 'active true true',
  (select account.status || ' ' || (account.password_hash = pg_temp.password_hash()) || ' ' || staff.active
     from auth.accounts account join identity.staff staff on staff.account_id = account.id where account.id = pg_temp.id('acct:gv')));
select pg_temp.outreach_case('3d what gv recorded stays, under gv''s own membership', 'Funke Example 72 reactive true', 'go',
  format($s$select case_row.full_name || ' ' || screening.pulse_bpm || ' ' || test.result || ' ' || (case_row.created_by_membership_id = %1$L
      and screening.recorded_by_membership_id = %1$L and test.recorded_by_membership_id = %1$L)
    from outreach.registration_cases case_row join outreach.registration_screenings screening on screening.registration_case_id = case_row.id
    join outreach.registration_sensitive_tests test on test.registration_case_id = case_row.id$s$, pg_temp.id('mem:gv')));
select pg_temp.outreach_case('3e and the campaign''s page still has the name for it', 'Person gv', 'go',
  format('select display_name from outreach.campaign_staff(%L) where membership_id = %L', pg_temp.id('camp:main'), pg_temp.id('mem:gv')));
select pg_temp.staff_case('3f the team list says so', 'ended', 'go',
  format('select status from identity.list_outreach_team() where entry_id = %L', pg_temp.id('mem:gv')));
select pg_temp.note('3g one audit row: who, whom, why, the role that ended', 'true',
  (select (count(*) = 1 and bool_and(event.actor_account_id = pg_temp.id('acct:go') and event.actor_membership_id = pg_temp.id('mem:go')
        and event.actor_subject = 'synthetic:tr-go' and event.organization_id = pg_temp.id('org:g') and event.facility_id = pg_temp.id('fac:g')
        and event.resource_type = 'staff-membership' and event.resource_id = pg_temp.id('mem:gv')::text and event.outcome = 'success'
        and event.reason = 'Moved to another town' and event.source_system = 'identity-api'
        and event.details = jsonb_build_object('membershipId', pg_temp.id('mem:gv'), 'roleCodes', '["outreach_volunteer"]'::jsonb,
          'campaignsHandedOver', '[]'::jsonb, 'campaignAdminPlacesEnded', '[]'::jsonb, 'invitationsCancelled', '[]'::jsonb)))::text
     from audit.events event where event.action = 'identity.outreach-team.end' and event.facility_id = pg_temp.id('fac:g')));
select pg_temp.note('3h support''s version of the group is untouched, its row changed, and no support run is open', '1 true 0',
  (select row_version || ' ' || (updated_at = (select updated_at from identity.staff_facility_memberships where id = pg_temp.id('mem:gv')))
     from identity.outreach_organisations where facility_id = pg_temp.id('fac:g')) || ' ' || (select count(*) from outreach.privileged_runs));
update tr_pictures set picture = pg_temp.picture('g') where label = 'g';
select pg_temp.note('3i removing gv again answers the same time', 'true',
  (pg_temp.tr_try('hid_identity_api_runtime', 'synthetic:tr-go', pg_temp.id('fac:g')::text, pg_temp.id('mem:go')::text, 'healthcare-operations',
     format('select extract(epoch from ended_at) from identity.end_outreach_team_membership(%L, null)', pg_temp.id('mem:gv')), true, 'query')
   = (select extract(epoch from revoked_at)::text from auth.account_roles where membership_id = pg_temp.id('mem:gv')))::text);
select pg_temp.note('3j and changes nothing', 'true', (picture = pg_temp.picture('g'))::text) from tr_pictures where label = 'g';
select pg_temp.staff_case('3k someone whose membership ended before 0179 answers too', '0', 'go', pg_temp.remove('gi'));

-- 5. ga, an admin of campaigns.
create function pg_temp.follow_up() returns text language sql as $$
  select format($s$select case_row.full_name || ' ' || test.result || ' ' || (test.recorded_by_membership_id = %L)
    from outreach.registration_cases case_row join outreach.registration_sensitive_tests test on test.registration_case_id = case_row.id
    where case_row.campaign_id = %L$s$, pg_temp.id('mem:ga'), pg_temp.id('camp:done')) $$;
select pg_temp.outreach_case('4.0 before: the organiser is not in the closed campaign and sees nobody of it', 'none', 'go', pg_temp.follow_up());
select pg_temp.staff_case('4a ga was the only working admin of five open and two closed campaigns', '7', 'go', pg_temp.remove('ga'));
select pg_temp.note('4b the organiser is their admin, once in each, and ga an enumerator',
  'ga:enumerator go:admin gw:enumerator / ga:enumerator go:admin / ga:enumerator go:admin / ga:enumerator gi:admin go:admin / ga:enumerator go:admin',
  concat_ws(' / ', pg_temp.members_of('solo'), pg_temp.members_of('bare'), pg_temp.members_of('planned'), pg_temp.members_of('ghost'),
    pg_temp.members_of('own')));
select pg_temp.note('4c of the closed ones too, and not of the one with another working admin',
  'ga:enumerator go:admin gv:enumerator / ga:enumerator go:admin / ga:enumerator go2:admin',
  pg_temp.members_of('closed') || ' / ' || pg_temp.members_of('done') || ' / ' || pg_temp.members_of('shared'));
select pg_temp.note('4c2 no campaign of the group is without a working admin', '0',
  (select count(*)::text from outreach.campaigns campaign where campaign.facility_id = pg_temp.id('fac:g') and not exists (
    select 1 from outreach.campaign_members place join identity.staff_facility_memberships membership on membership.id = place.membership_id
     where place.campaign_id = campaign.id and place.role = 'admin' and membership.active)));
select pg_temp.outreach_case('4c3 the person with a reactive result in the closed one is on the organiser''s list now', 'Bola Example reactive true',
  'go', pg_temp.follow_up());
select pg_temp.note('4d ga''s places keep their date and who gave them', '9',
  (select count(*)::text from outreach.campaign_members where membership_id = pg_temp.id('mem:ga')
      and created_at = timestamptz '2026-11-20 09:00+01' and added_by_membership_id = pg_temp.id('mem:go')));
select pg_temp.note('4e each campaign handed over has its event and its audit row', '7 7',
  (select count(*) from outreach.campaign_events event join pg_temp.tr_ids label on label.id = event.campaign_id
    where label.label in ('camp:solo', 'camp:bare', 'camp:planned', 'camp:ghost', 'camp:own', 'camp:closed', 'camp:done') and event.event_type = 'campaign_member_added'
      and event.actor_membership_id = pg_temp.id('mem:go') and event.details = jsonb_build_object('membershipId', pg_temp.id('mem:go'),
        'role', 'admin', 'automatic', true, 'reason', 'only_admin_removed')) || ' '
  || (select count(*) from audit.events event join pg_temp.tr_ids label on label.id::text = event.resource_id
       where label.label in ('camp:solo', 'camp:bare', 'camp:planned', 'camp:ghost', 'camp:own', 'camp:closed', 'camp:done') and event.action = 'outreach.campaign.member-added'
         and event.actor_membership_id = pg_temp.id('mem:go') and event.details ->> 'reason' = 'only_admin_removed'));
select pg_temp.note('4f the audit row of the removal names them', '7 8 null',
  (select jsonb_array_length(details -> 'campaignsHandedOver') || ' ' || jsonb_array_length(details -> 'campaignAdminPlacesEnded')
      || ' ' || coalesce(reason, 'null')
     from audit.events where action = 'identity.outreach-team.end' and resource_id = pg_temp.id('mem:ga')::text));
select pg_temp.outreach_case('4g the organiser can close one of them now', 'rows 1', 'go',
  format('update outreach.campaigns set status = %L, row_version = row_version + 1 where id = %L', 'closed', pg_temp.id('camp:bare')), kind => 'count');
set constraints all immediate;
set constraints all deferred;
select pg_temp.note('4h at commit nobody else was put into them', 'ga:enumerator go:admin', pg_temp.members_of('bare'));
select pg_temp.note('4i nor into the one the organiser once created, which is not a new campaign', 'ga:enumerator go:admin 0',
  pg_temp.members_of('own') || ' ' || (select count(*) from audit.events event where event.resource_id = pg_temp.id('camp:own')::text
    and event.details ->> 'reason' = 'campaign_created'));
-- Why the places stay (THEIR PLACES, in 0179): the campaign's page has no name without them.
create function pg_temp.names_in(campaign text, reader text, without text default null) returns text language plpgsql as $$
declare outcome text;
begin
  if without is not null then
    delete from outreach.campaign_members where membership_id = pg_temp.id('mem:' || without);
  end if;
  outcome := pg_temp.tr_try('hid_outreach_api_runtime', pg_temp.subject_of(reader), pg_temp.facility_of(reader),
    pg_temp.id('mem:' || reader)::text, 'direct-care',
    format('select display_name from outreach.campaign_staff(%L) order by display_name', pg_temp.id('camp:' || campaign)), false, 'query');
  raise exception using errcode = 'P0001', message = 'team-removal-suite: undo';
exception when others then
  if sqlerrm <> 'team-removal-suite: undo' then return sqlstate || ': ' || sqlerrm; end if;
  return outcome;
end $$;
select pg_temp.note('4j with the place kept, a volunteer still reads ga''s name for what ga recorded', 'Person ga | Person go | Person gw',
  pg_temp.names_in('solo', 'gw'));
select pg_temp.note('4k with it deleted, neither the volunteer nor the organiser would', 'Person go | Person gw / false',
  pg_temp.names_in('solo', 'gw', 'ga') || ' / ' || (pg_temp.names_in('done', 'go', 'ga') like '%Person ga%'));
select pg_temp.note('4l while the organiser does read it in the closed campaign', 'true',
  (pg_temp.names_in('done', 'go') like '%Person ga%')::text);

-- 6. A doctor who also helps the group keeps the hospital; a sealed QA group works the same.
select pg_temp.staff_case('5a the organiser removes the doctor', '0', 'go', pg_temp.remove('gd'));
select pg_temp.note('5b who still works at the hospital', 'ended no role / active doctor', pg_temp.standing('gd') || ' / ' || pg_temp.standing('hd'));
select pg_temp.staff_case('5c the QA group''s organiser removes the QA volunteer', '0', 'qo', pg_temp.remove('qv'));
select pg_temp.note('5d whose access ended', 'ended no role', pg_temp.standing('qv'));

-- 7. Coming back. A person who joined by a link with a password, in full.
insert into tr_ids select 'inv' || n, gen_random_uuid() from generate_series(1, 9) n;
create function pg_temp.invite(invitation_label text, name text, email text) returns text language sql as $$
  select format('select result from identity.create_outreach_invitation(%L, %L, %L, %L)', pg_temp.id(invitation_label),
    name, email, pg_temp.hex('link-' || invitation_label)) $$;
create function pg_temp.with_password(invitation_label text) returns text language sql as $$
  select format('select result from identity.accept_outreach_invitation_with_password(%L, %L, %L)', pg_temp.id(invitation_label),
    pg_temp.hex('link-' || invitation_label), pg_temp.password_hash()) $$;
create function pg_temp.signed_in(invitation_label text) returns text language sql as $$
  select format('select result from identity.accept_outreach_invitation_for_account(%L, %L)', pg_temp.id(invitation_label),
    pg_temp.hex('link-' || invitation_label)) $$;
create function pg_temp.preview(invitation_label text) returns text language sql as $$
  select format('select result || %L || coalesce(account_case, %L) from identity.preview_outreach_invitation(%L, %L)', ' ', '-',
    pg_temp.id(invitation_label), pg_temp.hex('link-' || invitation_label)) $$;
select pg_temp.staff_case('6a the organiser invites a new helper', 'created', 'go', pg_temp.invite('inv1', 'Gift Helper', 'tr-gift@example.invalid'));
select pg_temp.auth_case('6b who sets a password', 'rows 2', format($s$insert into pg_temp.tr_ids (label, id)
    select unnest(array['acct:gift', 'mem:gift']), unnest(array[account_id, membership_id])
      from identity.accept_outreach_invitation_with_password(%L, %L, %L) where result = 'ready'$s$,
    pg_temp.id('inv1'), pg_temp.hex('link-inv1'), pg_temp.password_hash()), 'count');
select pg_temp.staff_case('6c is removed', '0', 'go', pg_temp.remove('gift'));
select pg_temp.auth_case('6d the old link opens nothing: it says it was used', 'used -', pg_temp.preview('inv1'));
select pg_temp.auth_case('6e nor with a password', 'used', pg_temp.with_password('inv1'));
select pg_temp.staff_case('6f nor signed in', 'used', 'gift', pg_temp.signed_in('inv1'), true);
select pg_temp.note('6g and the person is still out', 'ended no role', pg_temp.standing('gift'));
-- A campaign made while the person was away.
select pg_temp.outreach_case('6h the organiser creates a campaign meanwhile', 'ok', 'go', format($s$
    insert into outreach.campaigns (id, facility_id, created_by_account_id, created_by_membership_id, name, services, starts_at)
    values (%1$L, %2$L, %3$L, %4$L, 'Campaign away', array['registration']::text[], clock_timestamp());
    insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id, added_by_membership_id)
    values (%1$L, %2$L, %4$L, 'admin', %3$L, %4$L);
    set constraints outreach.outreach_campaign_volunteers_join immediate;
    set constraints outreach.outreach_campaign_volunteers_join deferred$s$, pg_temp.id('inv9'), pg_temp.id('fac:g'),
    pg_temp.id('acct:go'), pg_temp.id('mem:go')), true, 'statement');
insert into tr_ids values ('camp:away', pg_temp.id('inv9'));
select pg_temp.note('6i none of those removed is in it', 'go:admin gw:enumerator', pg_temp.members_of('away'));
select pg_temp.staff_case('6j the organiser invites the same person again', 'created', 'go', pg_temp.invite('inv2', 'Gift Helper', 'tr-gift@example.invalid'));
select pg_temp.auth_case('6k the new link knows the login they have', 'ready existing', pg_temp.preview('inv2'));
select pg_temp.auth_case('6l and does not set a password on it: sign in first', 'sign_in_required', pg_temp.with_password('inv2'));
select pg_temp.note('6m which leaves them out', 'ended no role', pg_temp.standing('gift'));
select pg_temp.staff_case('6n signed in with that login, they are back', 'ready', 'gift', pg_temp.signed_in('inv2'), true);
select pg_temp.note('6o on the same membership, with a new role row beside the old one, as their only place of work', 'active outreach_volunteer 2 1 true',
  pg_temp.standing('gift') || ' ' || (select count(*) from auth.account_roles where membership_id = pg_temp.id('mem:gift')) || ' '
    || (select count(*) from identity.staff_facility_memberships where account_id = pg_temp.id('acct:gift')) || ' '
    || (select is_primary from identity.staff_facility_memberships where id = pg_temp.id('mem:gift')));
select pg_temp.note('6p in the campaign made meanwhile too', 'gift:enumerator go:admin gw:enumerator', pg_temp.members_of('away'));
select pg_temp.outreach_case('6q and sees the people again', 'Funke Example', 'gift', 'select full_name from outreach.registration_cases');
select pg_temp.outreach_case('6r and registers', 'ok', 'gift', pg_temp.registration('gift', 'main'), kind => 'statement');
select pg_temp.note('6s the audit row of accepting says they returned', 'true',
  (select string_agg(coalesce(details ->> 'returned', 'null'), ' ') from audit.events
    where action = 'identity.outreach-invitation.accept' and resource_id = pg_temp.id('inv2')::text));
select pg_temp.staff_case('6t the doctor is invited again and accepts with the hospital login', 'created', 'go', pg_temp.invite('inv3', 'Person d', 'tr-d@example.invalid'));
select pg_temp.staff_case('6u and is back', 'ready', 'hd', pg_temp.signed_in('inv3'));
select pg_temp.note('6v beside the hospital, which stays the main one', 'active outreach_volunteer / active doctor / false true',
  pg_temp.standing('gd') || ' / ' || pg_temp.standing('hd') || ' / ' || (select string_agg(is_primary::text, ' ' order by is_primary)
    from identity.staff_facility_memberships where account_id = pg_temp.id('acct:d')));
select pg_temp.staff_case('6w ga is invited again', 'created', 'go', pg_temp.invite('inv4', 'Person ga', 'tr-ga@example.invalid'));
select pg_temp.staff_case('6x and is back', 'ready', 'ga', pg_temp.signed_in('inv4'), true);
select pg_temp.note('6y as a volunteer, an admin of nothing', '0',
  (select count(*)::text from outreach.campaign_members where membership_id = pg_temp.id('mem:ga') and role = 'admin'));
select pg_temp.note('6y2 in the campaigns ga was in before, closed ones too, and the organiser stays their admin',
  'ga:enumerator go:admin / ga:enumerator go:admin gv:enumerator', pg_temp.members_of('done') || ' / ' || pg_temp.members_of('closed'));
select pg_temp.outreach_case('6y3 and is still the person who recorded that result', 'Bola Example reactive true', 'ga', pg_temp.follow_up());
select pg_temp.staff_case('6z and can be removed again, at a later time than the first', '0', 'go', pg_temp.remove('ga'));
select pg_temp.note('6z2 the later time', 'true ended no role',
  ((select max(revoked_at) > min(revoked_at) from auth.account_roles where membership_id = pg_temp.id('mem:ga')) and
   (select updated_at from identity.staff_facility_memberships where id = pg_temp.id('mem:ga'))
     = (select max(revoked_at) from auth.account_roles where membership_id = pg_temp.id('mem:ga')))::text || ' ' || pg_temp.standing('ga'));

-- 8. An invitation still waiting for someone who is a member already goes with
-- the removal; someone else's stays.
set local session_replication_role = replica;
insert into identity.outreach_invitations (id, organization_id, facility_id, invited_by_account_id, invited_by_membership_id,
  invitee_name, invitee_email, link_token_hmac, expires_at)
select pg_temp.id(label), pg_temp.id('org:' || f), pg_temp.id('fac:' || f), pg_temp.id('acct:' || f || 'o'), pg_temp.id('mem:' || f || 'o'),
       'Person waiting', email, pg_temp.hex('link-' || label), clock_timestamp() + interval '5 days'
  from (values ('inv5', 'g', 'tr-gw@example.invalid'), ('inv6', 'g', 'tr-else@example.invalid'), ('inv7', 'g2', 'tr-gw@example.invalid')) waiting(label, f, email);
set local session_replication_role = origin;
select pg_temp.staff_case('7a the organiser removes gw', '0', 'go', pg_temp.remove('gw'));
select pg_temp.note('7b gw''s waiting invitation to this group is cancelled, the others wait', 'revoked pending pending',
  (select string_agg(status, ' ' order by array_position(array[pg_temp.id('inv5'), pg_temp.id('inv6'), pg_temp.id('inv7')], id))
     from identity.outreach_invitations where id in (pg_temp.id('inv5'), pg_temp.id('inv6'), pg_temp.id('inv7'))));
select pg_temp.staff_case('7c so it does not bring gw back', 'expired', 'gw', pg_temp.signed_in('inv5'), true);

-- 9. Result.
do $$
declare failed text;
begin
  select string_agg(format('%s: expected [%s] got [%s]', name, expected, coalesce(actual, 'null')), E'\n' order by seq)
    into failed from pg_temp.tr_cases where actual is distinct from expected;
  if failed is not null then
    raise exception E'Outreach team member removal suite failed:\n%', failed;
  end if;
  raise notice 'Outreach team member removal suite: % cases passed', (select count(*) from pg_temp.tr_cases);
end $$;

rollback;

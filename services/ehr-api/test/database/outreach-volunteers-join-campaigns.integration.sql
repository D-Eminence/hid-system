\set ON_ERROR_STOP on
-- An outreach group's volunteers join its campaigns by themselves (0178): on
-- accepting an invitation (new login and existing login), when a campaign is
-- created, and once for those who had already accepted.
-- Rollback-only. Fictional people, groups and places only.
--
-- Fixtures are inserted with session_replication_role = replica. Every case
-- then runs, with every trigger and RLS policy, as the production runtime role
-- under the session its service sets, or as the owner of the outreach tables
-- (on a production-shaped database a NOSUPERUSER NOBYPASSRLS login). The
-- campaign trigger fires at commit; cases fire it early with SET CONSTRAINTS
-- ... IMMEDIATE and set it back to deferred. Each case records its outcome and
-- the suite fails at the end listing every case whose outcome differs.
begin;

create temporary table vj_cases (seq serial, name text primary key, expected text not null, actual text) on commit drop;
grant select, insert on vj_cases to public;
grant usage on sequence vj_cases_seq_seq to public;
create temporary table vj_ids (label text primary key, id uuid) on commit drop;
grant select, insert, update on vj_ids to public;

create function pg_temp.hex(seed text) returns text language sql immutable as $$
  select encode(sha256(convert_to(seed, 'UTF8')), 'hex') $$;
create function pg_temp.id(wanted text) returns uuid language sql stable as $$
  select id from pg_temp.vj_ids where label = wanted $$;
create function pg_temp.password_hash() returns text language sql immutable as $$
  select '$argon2id$v=19$m=65536,t=3,p=1$c3ludGhldGljc2FsdA$' || repeat('A', 43) $$;
grant execute on function pg_temp.hex(text), pg_temp.id(text), pg_temp.password_hash() to public;

-- 1. Fixtures. Facilities: G an active group, G2 another, S a suspended one, Q
-- a sealed QA group, H a hospital. Each has an organiser ('<group>o'; at H the
-- nurse 'ho'). G's people: gv an active volunteer; gi whose membership ended;
-- gh whose membership is held; gx whose staff record is inactive; ga whose
-- account is disabled; gr whose role was revoked. gw already helps as a health
-- worker. d is a hospital doctor with a login. Every other facility has one
-- volunteer (at H a second nurse, 'hv').
create temporary table vj_people (label text primary key, facility text, role_code text, note text) on commit drop;
insert into vj_people values
  ('go', 'g', 'outreach_organiser', ''), ('gv', 'g', 'outreach_volunteer', ''), ('gw', 'g', 'outreach_volunteer', ''),
  ('gi', 'g', 'outreach_volunteer', 'ended'), ('gh', 'g', 'outreach_volunteer', 'held'),
  ('gx', 'g', 'outreach_volunteer', 'staff'), ('ga', 'g', 'outreach_volunteer', 'account'),
  ('gr', 'g', 'outreach_volunteer', 'revoked'),
  ('g2o', 'g2', 'outreach_organiser', ''), ('g2v', 'g2', 'outreach_volunteer', ''),
  ('so', 's', 'outreach_organiser', ''), ('sv', 's', 'outreach_volunteer', ''),
  ('qo', 'q', 'outreach_organiser', ''), ('qv', 'q', 'outreach_volunteer', ''),
  ('ho', 'h', 'nurse', ''), ('hv', 'h', 'nurse', ''), ('d', 'h', 'doctor', '');
insert into vj_ids select kind || ':' || label, gen_random_uuid()
  from vj_people cross join unnest(array['acct', 'staff', 'mem']) kind;
insert into vj_ids select kind || ':' || facility, gen_random_uuid()
  from unnest(array['g', 'g2', 's', 'q', 'h']) facility cross join unnest(array['org', 'fac']) kind;
create function pg_temp.subject_of(person text) returns text language sql stable as $$
  select subject from auth.accounts where id = pg_temp.id('acct:' || person) $$;
grant execute on function pg_temp.subject_of(text) to public;

set local session_replication_role = replica;
insert into identity.organizations (id, name, slug)
select pg_temp.id('org:' || f), 'Join Suite ' || f, 'join-suite-' || f from unnest(array['g', 'g2', 's', 'q', 'h']) f;
insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
select pg_temp.id('fac:' || f), pg_temp.id('org:' || f), 'Join Suite ' || f, 'JOIN-SUITE-' || upper(f), 'Africa/Lagos', true, 'verified'
  from unnest(array['g', 'g2', 's', 'q', 'h']) f;
insert into auth.accounts (id, subject, email, display_name, status)
select pg_temp.id('acct:' || label), 'synthetic:vj-' || label, 'vj-' || label || '@example.invalid', 'Person ' || label,
       case when note = 'account' then 'disabled' else 'active' end from vj_people;
insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active)
select pg_temp.id('staff:' || label), pg_temp.id('acct:' || label), 'Person ' || label, 'vj-' || label || '@example.invalid',
       'verified', 'nurse', note <> 'staff' from vj_people;
insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id, membership_role,
  app_role, is_primary, active, migration_hold_reason)
select pg_temp.id('mem:' || label), pg_temp.id('staff:' || label), pg_temp.id('acct:' || label), pg_temp.id('org:' || facility),
       pg_temp.id('fac:' || facility), role_code, role_code, true, note <> 'ended',
       case when note = 'held' then 'Synthetic hold' end from vj_people;
insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason, revoked_at,
  revoked_by, revocation_reason)
select gen_random_uuid(), pg_temp.id('acct:' || label), role_code, 'facility', pg_temp.id('mem:' || label),
       pg_temp.id('fac:' || facility), 'Synthetic join suite role', case when note = 'revoked' then clock_timestamp() + interval '1 second' end,
       case when note = 'revoked' then pg_temp.id('acct:go') end,
       case when note = 'revoked' then 'Synthetic revocation' end
  from vj_people;
insert into identity.outreach_organisations (organization_id, facility_id, kind, display_name, organiser_account_id,
  contact_phone_lookup_hmac, contact_phone_ciphertext, contact_key_version, origin, terms_version, terms_accepted_at,
  status, suspended_by_account_id, suspended_at, suspension_reason)
select pg_temp.id('org:' || f), pg_temp.id('fac:' || f), 'group', 'QA Join Suite ' || f, pg_temp.id('acct:' || f || 'o'),
       pg_temp.hex('phone-' || f), decode(repeat('ab', 32), 'hex'), 'k1', 'existing_account', '2026-11-01', clock_timestamp(),
       case when f = 's' then 'suspended' else 'active' end,
       case when f = 's' then pg_temp.id('acct:ho') end, case when f = 's' then clock_timestamp() end,
       case when f = 's' then 'Synthetic suspension' end
  from unnest(array['g', 'g2', 's', 'q']) f;
insert into identity.sealed_qa_members (member_kind, member_id) values
  ('organization', pg_temp.id('org:q')), ('facility', pg_temp.id('fac:q')),
  ('account', pg_temp.id('acct:qo')), ('account', pg_temp.id('acct:qv'));
-- Campaigns: G has an active, a planned, a closed and an ended one, and one
-- that ends tomorrow. The others have one active campaign each.
create temporary table vj_campaigns (label text primary key, facility text, status text, starts interval, ends interval) on commit drop;
insert into vj_campaigns values
  ('active', 'g', 'active', '-2 days', null), ('planned', 'g', 'planned', '3 days', null),
  ('closed', 'g', 'closed', '-9 days', null), ('ended', 'g', 'active', '-9 days', '-1 hour'),
  ('ends', 'g', 'active', '-1 day', '1 day'),
  ('g2', 'g2', 'active', '-1 day', null), ('s', 's', 'active', '-1 day', null), ('q', 'q', 'active', '-1 day', null),
  ('h', 'h', 'active', '-1 day', null);
insert into vj_ids select 'camp:' || label, gen_random_uuid() from vj_campaigns;
insert into outreach.campaigns (id, facility_id, created_by_account_id, created_by_membership_id, name, services, status,
  starts_at, ends_at, closed_at)
select pg_temp.id('camp:' || label), pg_temp.id('fac:' || facility), pg_temp.id('acct:' || facility || 'o'),
       pg_temp.id('mem:' || facility || 'o'), 'Campaign ' || label, array['registration']::text[], status,
       clock_timestamp() + starts, clock_timestamp() + ends, case when status = 'closed' then clock_timestamp() end
  from vj_campaigns;
insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id, added_by_membership_id)
select pg_temp.id('camp:' || label), pg_temp.id('fac:' || facility), pg_temp.id('mem:' || facility || 'o'), 'admin',
       pg_temp.id('acct:' || facility || 'o'), pg_temp.id('mem:' || facility || 'o') from vj_campaigns;
insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id, added_by_membership_id)
values (pg_temp.id('camp:active'), pg_temp.id('fac:g'), pg_temp.id('mem:gw'), 'health_worker', pg_temp.id('acct:go'),
  pg_temp.id('mem:go'));
set local session_replication_role = origin;

-- Who is in a campaign, as 'person:role', from the superuser's view.
create function pg_temp.members_of(campaign text) returns text language sql stable as $$
  select coalesce(string_agg(coalesce(replace(label.label, 'mem:', ''), '?') || ':' || member.role, ' '
           order by replace(label.label, 'mem:', '')), 'none')
    from outreach.campaign_members member left join pg_temp.vj_ids label on label.id = member.membership_id and label.label like 'mem:%'
   where member.campaign_id = pg_temp.id('camp:' || campaign) $$;

-- Runs a statement as run_role with the session a service sets; see the header
-- of outreach-organiser-signup.integration.sql, whose harness this is.
create function pg_temp.vj_try(run_role text, subject text, facility text, membership text, purpose text,
  statement text, keep boolean, kind text) returns text language plpgsql as $$
declare outcome text; affected bigint;
begin
  perform set_config('app.actor_subject', coalesce(subject, ''), true),
          set_config('app.facility_id', coalesce(facility, ''), true),
          set_config('app.membership_id', coalesce(membership, ''), true),
          set_config('app.correlation_id', 'volunteers-join-suite', true),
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
    if not keep then raise exception using errcode = 'P0001', message = 'volunteers-join-suite: undo'; end if;
  exception when others then
    if sqlerrm <> 'volunteers-join-suite: undo' then outcome := sqlstate || ': ' || sqlerrm; end if;
  end;
  reset role;
  return outcome;
end $$;
create function pg_temp.note(case_name text, expected text, actual text) returns void language sql as $$
  insert into pg_temp.vj_cases (name, expected, actual) values (case_name, expected, actual) $$;
-- Identity's accountless commands, and its signed-in commands.
create function pg_temp.auth_case(case_name text, expected text, statement text, kind text default 'query')
returns void language sql as $$
  select pg_temp.note(case_name, expected, pg_temp.vj_try('hid_identity_api_runtime', 'system:auth', null, null, null,
    statement, true, kind)) $$;
create function pg_temp.staff_case(case_name text, expected text, person text, statement text, facility text default null)
returns void language sql as $$
  select pg_temp.note(case_name, expected, pg_temp.vj_try('hid_identity_api_runtime', pg_temp.subject_of(person),
    pg_temp.id('fac:' || facility)::text, case when facility is not null then pg_temp.id('mem:' || person)::text end,
    'healthcare-operations', statement, true, 'query')) $$;
-- outreach-api's writes and reads, at a facility of vj_ids.
create function pg_temp.outreach_case(case_name text, expected text, person text, facility text, statement text,
  keep boolean default true, kind text default 'statement') returns void language sql as $$
  select pg_temp.note(case_name, expected, pg_temp.vj_try('hid_outreach_api_runtime', pg_temp.subject_of(person),
    pg_temp.id('fac:' || facility)::text, pg_temp.id('mem:' || person)::text, 'direct-care', statement, keep, kind)) $$;
-- The owner of the outreach tables, with no session, as a migration runs.
create function pg_temp.owner_case(case_name text, expected text, statement text, keep boolean default true)
returns void language sql as $$
  select pg_temp.note(case_name, expected, pg_temp.vj_try(
    (select pg_get_userbyid(relowner) from pg_class where oid = 'outreach.campaigns'::regclass)::text,
    null, null, null, null, statement, keep, 'query')) $$;

-- 2. Step C's work, as the owner with no session (a migration): 0178 calls this
-- once for each active group.
select pg_temp.note('1a before it, G''s campaigns hold only those added by hand', 'go:admin gw:health_worker / go:admin',
  pg_temp.members_of('active') || ' / ' || pg_temp.members_of('planned'));
select pg_temp.owner_case('1b G gets five places: gv in three campaigns, gw in the two gw was not in', '5',
  format('select outreach.join_volunteers(%L, null, null, %L)', pg_temp.id('fac:g'), 'already_accepted'));
select pg_temp.note('1c the active one: gv joins, gw keeps the health worker role, nobody else',
  'go:admin gv:enumerator gw:health_worker', pg_temp.members_of('active'));
select pg_temp.note('1d the planned one and the one that ends tomorrow',
  'go:admin gv:enumerator gw:enumerator / go:admin gv:enumerator gw:enumerator',
  pg_temp.members_of('planned') || ' / ' || pg_temp.members_of('ends'));
select pg_temp.note('1e nobody joins the closed one or the ended one', 'go:admin / go:admin',
  pg_temp.members_of('closed') || ' / ' || pg_temp.members_of('ended'));
select pg_temp.owner_case('1f a second pass adds nothing', '0',
  format('select outreach.join_volunteers(%L, null, null, %L)', pg_temp.id('fac:g'), 'already_accepted'));
select pg_temp.owner_case('1g nothing at a suspended group', '0',
  format('select outreach.join_volunteers(%L, null, null, %L)', pg_temp.id('fac:s'), 'already_accepted'));
select pg_temp.owner_case('1h nothing at a hospital', '0',
  format('select outreach.join_volunteers(%L, null, null, %L)', pg_temp.id('fac:h'), 'already_accepted'));
select pg_temp.owner_case('1i a sealed QA group''s volunteer joins its own campaign', '1',
  format('select outreach.join_volunteers(%L, null, null, %L)', pg_temp.id('fac:q'), 'already_accepted'));
select pg_temp.owner_case('1j an unknown reason is refused', '22023: OUTREACH_VOLUNTEER_JOIN_INVALID',
  format('select outreach.join_volunteers(%L, null, null, %L)', pg_temp.id('fac:g'), 'because'));
select pg_temp.note('1k the other group, the suspended one and the hospital are as before', 'g2o:admin / so:admin / ho:admin',
  pg_temp.members_of('g2') || ' / ' || pg_temp.members_of('s') || ' / ' || pg_temp.members_of('h'));
select pg_temp.note('1l each place has one event, by the volunteer themself, marked automatic', '6 of 6',
  (select count(*) filter (where event.event_type = 'campaign_member_added' and event.actor_account_id = member.added_by_account_id
                 and event.actor_membership_id = member.membership_id and member.added_by_membership_id = member.membership_id
                 and event.details = jsonb_build_object('membershipId', member.membership_id, 'role', 'enumerator',
                       'automatic', true, 'reason', 'already_accepted')) || ' of ' || count(*)
     from outreach.campaign_members member
     join outreach.campaign_events event on event.campaign_id = member.campaign_id
      and event.details ->> 'membershipId' = member.membership_id::text
    where event.correlation_id = '0178-outreach-volunteers-join-campaigns'
      and member.facility_id in (pg_temp.id('fac:g'), pg_temp.id('fac:q'))));
select pg_temp.note('1m and one audit row, by the system, naming nobody as having acted', '6 of 6',
  (select count(*) filter (where event.actor_type = 'system' and event.actor_account_id is null and event.actor_membership_id is null
                 and event.provenance = 'migration' and event.source_system = 'hid-0178' and event.outcome = 'success'
                 and event.organization_id in (pg_temp.id('org:g'), pg_temp.id('org:q'))
                 and event.resource_type = 'outreach-registration-case' and event.details ->> 'automatic' = 'true'
                 and event.details ->> 'reason' = 'already_accepted') || ' of ' || count(*)
     from audit.events event where event.action = 'outreach.campaign.member-added'
      and event.facility_id in (pg_temp.id('fac:g'), pg_temp.id('fac:q'))));

-- 3. A. Accepting.
create function pg_temp.invite(invitation_label text, name text, email text) returns text language sql as $$
  select format('select result from identity.create_outreach_invitation(%L, %L, %L, %L)', pg_temp.id(invitation_label),
    name, email, pg_temp.hex('link-' || invitation_label)) $$;
insert into vj_ids select 'inv' || n, gen_random_uuid() from generate_series(1, 6) n;
select pg_temp.staff_case('2a the organiser invites a new helper', 'created', 'go',
  pg_temp.invite('inv1', 'Gift Helper', 'vj-gift@example.invalid'), 'g');
select pg_temp.auth_case('2b she sets a password and joins', 'rows 2',
  format($s$insert into pg_temp.vj_ids (label, id)
    select unnest(array['acct:gift', 'mem:gift']), unnest(array[account_id, membership_id])
      from identity.accept_outreach_invitation_with_password(%L, %L, %L) where result = 'ready'$s$,
    pg_temp.id('inv1'), pg_temp.hex('link-inv1'), pg_temp.password_hash()), 'count');
select pg_temp.note('2c she is in the active, the planned and the unended campaign, and no other',
  'Campaign active:enumerator, Campaign ends:enumerator, Campaign planned:enumerator',
  (select string_agg(campaign.name || ':' || member.role, ', ' order by campaign.name) from outreach.campaign_members member
     join outreach.campaigns campaign on campaign.id = member.campaign_id where member.membership_id = pg_temp.id('mem:gift')));
select pg_temp.note('2d her audit rows are the system''s (nobody was signed in) and name her', '3 of 3',
  (select count(*) filter (where event.actor_type = 'system' and event.actor_subject is null
                 and event.actor_account_id = pg_temp.id('acct:gift') and event.provenance = 'application'
                 and event.source_system = 'identity-api' and event.correlation_id = 'volunteers-join-suite'
                 and event.details ->> 'reason' = 'invitation_accepted') || ' of ' || count(*)
     from audit.events event where event.action = 'outreach.campaign.member-added'
      and event.details ->> 'membershipId' = pg_temp.id('mem:gift')::text));
select pg_temp.note('2e and three events, by herself', '3',
  (select count(*)::text from outreach.campaign_events event where event.actor_membership_id = pg_temp.id('mem:gift')
      and event.event_type = 'campaign_member_added' and event.details ->> 'reason' = 'invitation_accepted'));
select pg_temp.staff_case('2f the organiser invites the hospital doctor', 'created', 'go',
  pg_temp.invite('inv2', 'Person d', 'vj-d@example.invalid'), 'g');
select pg_temp.staff_case('2g the doctor accepts with the same login', 'ready', 'd',
  format('select result from identity.accept_outreach_invitation_for_account(%L, %L)', pg_temp.id('inv2'), pg_temp.hex('link-inv2')));
insert into vj_ids select 'mem:dg', membership.id from identity.staff_facility_memberships membership
 where membership.account_id = pg_temp.id('acct:d') and membership.facility_id = pg_temp.id('fac:g');
insert into vj_ids values ('acct:dg', pg_temp.id('acct:d'));
select pg_temp.note('2h the doctor is in the same three campaigns, and in none at the hospital', 'true true true / ho:admin',
  (select string_agg((pg_temp.members_of(label) like '%dg:enumerator%')::text, ' ') from unnest(array['active', 'planned', 'ends']) label)
    || ' / ' || pg_temp.members_of('h'));
select pg_temp.note('2i the doctor''s audit rows are the doctor''s own', '3 of 3',
  (select count(*) filter (where event.actor_type = 'staff' and event.actor_subject = 'synthetic:vj-d'
                 and event.actor_membership_id = pg_temp.id('mem:dg')) || ' of ' || count(*)
     from audit.events event where event.action = 'outreach.campaign.member-added'
      and event.details ->> 'membershipId' = pg_temp.id('mem:dg')::text));
select pg_temp.note('2j no support run is left open, and support''s version of the group is untouched', '0 1',
  (select count(*) from outreach.privileged_runs) || ' ' || (select row_version from identity.outreach_organisations
    where facility_id = pg_temp.id('fac:g')));

-- 4. Straight away: the new helper registers a person with consent, sees the
-- campaign's people, and nothing of the other group.
insert into vj_ids select 'case' || n, gen_random_uuid() from generate_series(1, 3) n;
create function pg_temp.registration(case_label text, campaign text, facility text, person text) returns text language sql as $$
  select format($s$insert into outreach.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id,
      local_command_id, temporary_patient_id, full_name, sex, age_years, phone, campaign_id)
    values (%1$L, %2$L, %3$L, %4$L, gen_random_uuid(), 'tmp_' || gen_random_uuid(), 'Funke Example', 'female', 40, '+2348000000001', %5$L);
    insert into outreach.registration_consents (registration_case_id, facility_id, consent_text_version, language, method,
      captured_by_account_id, captured_by_membership_id) values (%1$L, %2$L, 'notice-2026-11-01', 'yo', 'self_ticked', %3$L, %4$L);
    set constraints outreach.outreach_registration_consent_required immediate;
    set constraints outreach.outreach_registration_consent_required deferred$s$,
    pg_temp.id(case_label), pg_temp.id('fac:' || facility), pg_temp.id('acct:' || person), pg_temp.id('mem:' || person),
    pg_temp.id('camp:' || campaign)) $$;
select pg_temp.outreach_case('3a the organiser registers a person first', 'ok', 'go', 'g',
  pg_temp.registration('case1', 'active', 'g', 'go'));
select pg_temp.outreach_case('3b the new helper registers a person straight away, with nobody''s help', 'ok', 'gift', 'g',
  pg_temp.registration('case2', 'active', 'g', 'gift'));
select pg_temp.outreach_case('3c she now sees both people of the campaign, also the one registered by another', '2', 'gift', 'g',
  'select count(*) from outreach.registration_cases', false, 'query');
select pg_temp.outreach_case('3d she still cannot register at another group', '42501: Exact Outreach campaign membership is required',
  'gift', 'g', pg_temp.registration('case3', 'g2', 'g2', 'gift'), false);
select pg_temp.outreach_case('3e she still cannot add anyone to a campaign',
  '42501: new row violates row-level security policy for table "campaign_members"', 'gift', 'g',
  format($s$insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
      added_by_membership_id) values (%L, %L, %L, 'enumerator', %L, %L)$s$, pg_temp.id('camp:closed'), pg_temp.id('fac:g'),
    pg_temp.id('mem:gift'), pg_temp.id('acct:gift'), pg_temp.id('mem:gift')), false);
select pg_temp.outreach_case('3f the organiser adding her by hand meets the one place she has',
  '23505: duplicate key value violates unique constraint "campaign_members_campaign_id_membership_id_key"', 'go', 'g',
  format($s$insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
      added_by_membership_id) values (%L, %L, %L, 'enumerator', %L, %L)$s$, pg_temp.id('camp:active'), pg_temp.id('fac:g'),
    pg_temp.id('mem:gift'), pg_temp.id('acct:go'), pg_temp.id('mem:go')), false);
select pg_temp.outreach_case('3g the organiser still adds someone by hand where they are not a member (the ended campaign)', 'ok', 'go', 'g',
  format($s$insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
      added_by_membership_id) values (%L, %L, %L, 'health_worker', %L, %L)$s$, pg_temp.id('camp:ended'), pg_temp.id('fac:g'),
    pg_temp.id('mem:gift'), pg_temp.id('acct:go'), pg_temp.id('mem:go')), false);

-- 5. Accepting when joining goes wrong.
select pg_temp.staff_case('4a the organiser invites two more', 'created | created', 'go',
  pg_temp.invite('inv3', 'Hope Helper', 'vj-hope@example.invalid') || ' union all '
    || pg_temp.invite('inv4', 'Ike Helper', 'vj-ike@example.invalid'), 'g');
create function pg_temp.break_join() returns trigger language plpgsql as $$
begin
  raise exception using errcode = current_setting('vj.break'), message = 'synthetic failure';
end $$;
create trigger zz_break before insert on outreach.campaign_members for each row execute function pg_temp.break_join();
grant execute on function pg_temp.break_join() to public;
select set_config('vj.break', '40001', true);
select pg_temp.auth_case('4b a serialization failure is not hidden: the acceptance fails as a whole', '40001: synthetic failure',
  format('select result from identity.accept_outreach_invitation_with_password(%L, %L, %L)', pg_temp.id('inv3'),
    pg_temp.hex('link-inv3'), pg_temp.password_hash()));
select set_config('vj.break', '23514', true);
select pg_temp.auth_case('4c any other failure leaves the acceptance standing', 'rows 2',
  format($s$insert into pg_temp.vj_ids (label, id)
    select unnest(array['acct:hope', 'mem:hope']), unnest(array[account_id, membership_id])
      from identity.accept_outreach_invitation_with_password(%L, %L, %L) where result = 'ready'$s$,
    pg_temp.id('inv3'), pg_temp.hex('link-inv3'), pg_temp.password_hash()), 'count');
select pg_temp.note('4d she is a volunteer of the group, in no campaign, and one failure is on the audit trail', 'true 0 failure 23514 0',
  (select active::text from identity.staff_facility_memberships where id = pg_temp.id('mem:hope')) || ' '
    || (select count(*) from outreach.campaign_members where membership_id = pg_temp.id('mem:hope')) || ' '
    || (select string_agg(outcome || ' ' || (details ->> 'sqlState'), ',') from audit.events
         where action = 'outreach.campaign.member-added' and details ->> 'membershipId' = pg_temp.id('mem:hope')::text) || ' '
    || (select count(*) from outreach.privileged_runs));
-- The same at a new campaign: it stands, with its admin only.
insert into vj_ids values ('camp:broken', gen_random_uuid());
create function pg_temp.new_campaign(campaign text, facility text, person text, starts interval default '-1 hour',
  ends interval default null, seed boolean default true) returns text language sql as $$
  select format($s$insert into outreach.campaigns (id, facility_id, created_by_account_id, created_by_membership_id, name, services,
      starts_at, ends_at) values (%1$L, %2$L, %3$L, %4$L, %5$L, array['registration']::text[], clock_timestamp() + %6$L::interval,
      clock_timestamp() + %7$L::interval);$s$, pg_temp.id('camp:' || campaign), pg_temp.id('fac:' || facility),
      pg_temp.id('acct:' || person), pg_temp.id('mem:' || person), 'Campaign ' || campaign, starts, ends)
    || case when seed then format($s$
    insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
      added_by_membership_id) values (%1$L, %2$L, %4$L, 'admin', %3$L, %4$L);$s$, pg_temp.id('camp:' || campaign),
      pg_temp.id('fac:' || facility), pg_temp.id('acct:' || person), pg_temp.id('mem:' || person)) else '' end
    || 'set constraints outreach.outreach_campaign_volunteers_join immediate;'
    || 'set constraints outreach.outreach_campaign_volunteers_join deferred' $$;
drop trigger zz_break on outreach.campaign_members;
create trigger zz_break before insert on outreach.campaign_members for each row when (new.role = 'enumerator')
  execute function pg_temp.break_join();
select pg_temp.outreach_case('4e a campaign is created even when its volunteers cannot join', 'ok', 'go', 'g',
  pg_temp.new_campaign('broken', 'g', 'go'));
select pg_temp.note('4f with its admin only, and one failure on the audit trail', 'go:admin failure 23514 outreach-api',
  pg_temp.members_of('broken') || ' ' || (select string_agg(outcome || ' ' || (details ->> 'sqlState') || ' ' || source_system, ',')
    from audit.events where action = 'outreach.campaign.member-added' and resource_id = pg_temp.id('camp:broken')::text));
drop trigger zz_break on outreach.campaign_members;

-- 6. An acceptance at a suspended group is refused as before; a re-invited
-- member is told so and nothing changes.
set local session_replication_role = replica;
insert into identity.outreach_invitations (id, organization_id, facility_id, invited_by_account_id, invited_by_membership_id,
  invitee_name, invitee_email, link_token_hmac, expires_at)
values (pg_temp.id('inv5'), pg_temp.id('org:s'), pg_temp.id('fac:s'), pg_temp.id('acct:so'), pg_temp.id('mem:so'),
  'Late Helper', 'vj-late@example.invalid', pg_temp.hex('link-inv5'), clock_timestamp() + interval '5 days'),
  (pg_temp.id('inv6'), pg_temp.id('org:g'), pg_temp.id('fac:g'), pg_temp.id('acct:go'), pg_temp.id('mem:go'),
  'Person gw', 'vj-gw@example.invalid', pg_temp.hex('link-inv6'), clock_timestamp() + interval '5 days');
set local session_replication_role = origin;
select pg_temp.note('5a an invitation of a suspended group makes no membership and no place', 'true so:admin',
  (pg_temp.vj_try('hid_identity_api_runtime', 'system:auth', null, null, null,
    format('select result from identity.accept_outreach_invitation_with_password(%L, %L, %L)', pg_temp.id('inv5'),
      pg_temp.hex('link-inv5'), pg_temp.password_hash()), true, 'query') <> 'ready'
    and not exists (select 1 from auth.accounts where email = 'vj-late@example.invalid'))::text || ' ' || pg_temp.members_of('s'));
select pg_temp.staff_case('5b someone who already helps is told so', 'already_member', 'gw',
  format('select result from identity.accept_outreach_invitation_for_account(%L, %L)', pg_temp.id('inv6'), pg_temp.hex('link-inv6')));
select pg_temp.note('5c and keeps the health worker role', 'true', (pg_temp.members_of('active') like '%gw:health_worker%')::text);

-- 7. B. A new campaign.
insert into vj_ids select 'camp:' || label, gen_random_uuid()
  from unnest(array['new', 'newlater', 'newended', 'unseeded', 'newq', 'newh', 'news']) label;
select pg_temp.outreach_case('6a the organiser creates a campaign and is its first admin', 'ok', 'go', 'g',
  pg_temp.new_campaign('new', 'g', 'go'));
select pg_temp.note('6b every active volunteer is in it; the ended, held, inactive, disabled and revoked ones are not (hope joins now)',
  'dg:enumerator gift:enumerator go:admin gv:enumerator gw:enumerator hope:enumerator', pg_temp.members_of('new'));
select pg_temp.note('6c each was added by the creator, with the event and the audit row of a manual add, marked automatic', '5 5 5',
  (select count(*) from outreach.campaign_members where campaign_id = pg_temp.id('camp:new') and role = 'enumerator'
      and added_by_account_id = pg_temp.id('acct:go') and added_by_membership_id = pg_temp.id('mem:go')) || ' '
  || (select count(*) from outreach.campaign_events where campaign_id = pg_temp.id('camp:new')
      and event_type = 'campaign_member_added' and actor_membership_id = pg_temp.id('mem:go')
      and details @> '{"role": "enumerator", "automatic": true, "reason": "campaign_created"}') || ' '
  || (select count(*) from audit.events where resource_id = pg_temp.id('camp:new')::text and outcome = 'success'
      and action = 'outreach.campaign.member-added' and actor_type = 'staff' and actor_subject = 'synthetic:vj-go'
      and actor_membership_id = pg_temp.id('mem:go') and source_system = 'outreach-api' and purpose_of_use = 'direct-care'
      and details @> '{"automatic": true, "reason": "campaign_created"}'));
select pg_temp.outreach_case('6d a campaign that starts later fills too', 'ok', 'go', 'g',
  pg_temp.new_campaign('newlater', 'g', 'go', '5 days', '6 days'));
select pg_temp.note('6e the same five', 'dg:enumerator gift:enumerator go:admin gv:enumerator gw:enumerator hope:enumerator', pg_temp.members_of('newlater'));
select pg_temp.outreach_case('6f a campaign entered after it ended', 'ok', 'go', 'g',
  pg_temp.new_campaign('newended', 'g', 'go', '-5 days', '-4 days'));
select pg_temp.note('6g keeps its admin only', 'go:admin', pg_temp.members_of('newended'));
select pg_temp.outreach_case('6h a campaign with no first admin yet', 'ok', 'go', 'g',
  pg_temp.new_campaign('unseeded', 'g', 'go', seed => false));
select pg_temp.note('6i has nobody', 'none', pg_temp.members_of('unseeded'));
select pg_temp.outreach_case('6j the first admin rule holds: the creator cannot seed a volunteer instead',
  '42501: new row violates row-level security policy "outreach_campaign_members_admin_create" for table "campaign_members"', 'go', 'g',
  format($s$insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
      added_by_membership_id) values (%L, %L, %L, 'admin', %L, %L)$s$, pg_temp.id('camp:unseeded'), pg_temp.id('fac:g'),
    pg_temp.id('mem:gv'), pg_temp.id('acct:go'), pg_temp.id('mem:go')), false);
select pg_temp.outreach_case('6k the sealed QA group creates a campaign', 'ok', 'qo', 'q', pg_temp.new_campaign('newq', 'q', 'qo'));
select pg_temp.note('6l its own volunteer joins', 'qo:admin qv:enumerator', pg_temp.members_of('newq'));
select pg_temp.outreach_case('6m the hospital''s nurse creates a campaign', 'ok', 'ho', 'h', pg_temp.new_campaign('newh', 'h', 'ho'));
select pg_temp.note('6n nobody joins it: a hospital''s own team is added by hand, as before', 'ho:admin', pg_temp.members_of('newh'));
select pg_temp.outreach_case('6o the hospital''s admin still adds a colleague by hand', 'ok', 'ho', 'h',
  format($s$insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
      added_by_membership_id) values (%L, %L, %L, 'admin', %L, %L);
    set constraints outreach.outreach_campaign_volunteers_join immediate;
    set constraints outreach.outreach_campaign_volunteers_join deferred$s$, pg_temp.id('camp:newh'), pg_temp.id('fac:h'),
    pg_temp.id('mem:hv'), pg_temp.id('acct:ho'), pg_temp.id('mem:ho')));
select pg_temp.note('6p and only that colleague', 'ho:admin hv:admin', pg_temp.members_of('newh'));
select pg_temp.note('6q the suspended group''s organiser creates nothing', 'true',
  (pg_temp.vj_try('hid_outreach_api_runtime', pg_temp.subject_of('so'), pg_temp.id('fac:s')::text, pg_temp.id('mem:so')::text,
    'direct-care', pg_temp.new_campaign('news', 's', 'so'), true, 'statement') <> 'ok')::text);
-- Someone removed from a campaign stays out of it, whatever else is created.
select pg_temp.outreach_case('6r the organiser takes gv out of the new campaign', 'rows 1', 'go', 'g',
  format('delete from outreach.campaign_members where campaign_id = %L and membership_id = %L', pg_temp.id('camp:new'),
    pg_temp.id('mem:gv')), true, 'count');
insert into vj_ids values ('camp:another', gen_random_uuid());
select pg_temp.outreach_case('6s and creates another', 'ok', 'go', 'g', pg_temp.new_campaign('another', 'g', 'go'));
select pg_temp.note('6t gv is in the other one only', 'false true',
  (pg_temp.members_of('new') like '%gv:%')::text || ' ' || (pg_temp.members_of('another') like '%gv:%')::text);
select pg_temp.outreach_case('6u outside a campaign gv sees none of its people', 'none', 'gv', 'g',
  format('select full_name from outreach.registration_cases where campaign_id = %L', pg_temp.id('camp:new')), false, 'query');

-- A campaign made earlier, whose creator becomes its admin later: not a new campaign.
insert into vj_ids values ('camp:earlier', gen_random_uuid());
set local session_replication_role = replica;
insert into outreach.campaigns (id, facility_id, created_by_account_id, created_by_membership_id, name, services, status,
  starts_at, created_at)
values (pg_temp.id('camp:earlier'), pg_temp.id('fac:g'), pg_temp.id('acct:go'), pg_temp.id('mem:go'), 'Campaign earlier',
  array['registration']::text[], 'active', transaction_timestamp() - interval '1 second', transaction_timestamp() - interval '1 microsecond');
set local session_replication_role = origin;
select pg_temp.outreach_case('6v the creator becomes the admin of a campaign made a moment before this transaction', 'ok', 'go', 'g',
  format($s$insert into outreach.campaign_members (campaign_id, facility_id, membership_id, role, added_by_account_id,
      added_by_membership_id) values (%L, %L, %L, 'admin', %L, %L);
    set constraints outreach.outreach_campaign_volunteers_join immediate;
    set constraints outreach.outreach_campaign_volunteers_join deferred$s$, pg_temp.id('camp:earlier'), pg_temp.id('fac:g'),
    pg_temp.id('mem:go'), pg_temp.id('acct:go'), pg_temp.id('mem:go')));
select pg_temp.note('6w and brings nobody in', 'go:admin 0', pg_temp.members_of('earlier') || ' '
  || (select count(*) from audit.events where resource_id = pg_temp.id('camp:earlier')::text));

-- 8. Privileges and the new policy.
select pg_temp.note('7a nobody but the owner may execute the three functions', '0',
  (select count(*)::text from pg_proc proc cross join pg_roles role_row
    where proc.oid in ('outreach.join_volunteers(uuid,uuid,uuid,text)'::regprocedure,
            'outreach.join_volunteers_to_new_campaign()'::regprocedure,
            'identity.attach_outreach_volunteer(identity.outreach_invitations,uuid,uuid,text)'::regprocedure)
      and role_row.rolname like 'hid\_%runtime' and has_function_privilege(role_row.rolname, proc.oid, 'EXECUTE')));
select pg_temp.outreach_case('7b outreach-api cannot call it', '42501: permission denied for function join_volunteers', 'go', 'g',
  format('select outreach.join_volunteers(%L, null, null, %L)', pg_temp.id('fac:g'), 'already_accepted'), false, 'query');
select pg_temp.staff_case('7c nor can Identity', '42501: permission denied for schema outreach', 'go',
  format('select outreach.join_volunteers(%L, null, null, %L)', pg_temp.id('fac:g'), 'already_accepted'), 'g');
select pg_temp.outreach_case('7d a volunteer cannot write an automatic event themself',
  '42501: new row violates row-level security policy for table "campaign_events"', 'gift', 'g',
  format($s$insert into outreach.campaign_events (campaign_id, facility_id, event_type, actor_account_id, actor_membership_id,
      details, correlation_id) values (%1$L, %2$L, 'campaign_member_added', %3$L, %4$L,
      jsonb_build_object('membershipId', %4$L, 'role', 'enumerator', 'automatic', true), 'volunteers-join-suite')$s$,
    pg_temp.id('camp:active'), pg_temp.id('fac:g'), pg_temp.id('acct:gift'), pg_temp.id('mem:gift')), false);
create function pg_temp.support_event(event_type text, details text) returns text language sql as $$
  select format($s$select outreach.begin_privileged_run('support');
    insert into outreach.campaign_events (campaign_id, facility_id, event_type, actor_account_id, actor_membership_id,
      details, correlation_id) values (%L, %L, %L, %L, %L, %L::jsonb, 'volunteers-join-suite');
    select outreach.end_privileged_run()$s$, pg_temp.id('camp:active'), pg_temp.id('fac:g'), event_type,
    pg_temp.id('acct:gift'), pg_temp.id('mem:gift'), details) $$;
create function pg_temp.owner_statement(statement text) returns text language sql as $$
  select pg_temp.vj_try((select pg_get_userbyid(relowner) from pg_class where oid = 'outreach.campaigns'::regclass)::text,
    null, null, null, null, statement, false, 'statement') $$;
select pg_temp.note('7e inside a support run only this event is admitted: the person themself, automatic (a superuser owner skips policies)',
  case when owner_role.rolsuper or owner_role.rolbypassrls then 'ok ok ok ok' else 'ok refused refused refused' end,
  (select string_agg(case when outcome like '42501: new row violates row-level%' then 'refused' else outcome end, ' ' order by n)
     from (values
       (1, pg_temp.owner_statement(pg_temp.support_event('campaign_member_added',
         jsonb_build_object('membershipId', pg_temp.id('mem:gift'), 'automatic', true)::text))),
       (2, pg_temp.owner_statement(pg_temp.support_event('campaign_member_added',
         jsonb_build_object('membershipId', pg_temp.id('mem:gv'), 'automatic', true)::text))),
       (3, pg_temp.owner_statement(pg_temp.support_event('campaign_member_added',
         jsonb_build_object('membershipId', pg_temp.id('mem:gift'))::text))),
       (4, pg_temp.owner_statement(pg_temp.support_event('campaign_member_removed',
         jsonb_build_object('membershipId', pg_temp.id('mem:gift'), 'automatic', true)::text)))) tried(n, outcome)))
  from pg_class relation join pg_roles owner_role on owner_role.oid = relation.relowner
 where relation.oid = 'outreach.campaigns'::regclass;
select pg_temp.note('7f the trigger is deferred to commit and enabled', 'true',
  (select (tgdeferrable and tginitdeferred and tgenabled = 'O')::text from pg_trigger
    where tgname = 'outreach_campaign_volunteers_join' and tgrelid = 'outreach.campaign_members'::regclass));
select pg_temp.note('7g the bodies of the accept and trigger functions name no migration, so renumbering keeps their md5', '2 of 2',
  (select count(*) filter (where proc.prosrc !~ '\m0[0-9]{3}\M') || ' of ' || count(*) from pg_proc proc
    where proc.oid in ('outreach.join_volunteers_to_new_campaign()'::regprocedure,
      'identity.attach_outreach_volunteer(identity.outreach_invitations,uuid,uuid,text)'::regprocedure)));

-- 9. Result.
do $$
declare failed text;
begin
  select string_agg(format('%s: expected [%s] got [%s]', name, expected, coalesce(actual, 'null')), E'\n' order by seq)
    into failed from pg_temp.vj_cases where actual is distinct from expected;
  if failed is not null then
    raise exception E'Outreach volunteers join campaigns suite failed:\n%', failed;
  end if;
  raise notice 'Outreach volunteers join campaigns suite: % cases passed', (select count(*) from pg_temp.vj_cases);
end $$;

rollback;

# 0213 undo: the partner commission ledger (EARN-1 E4)

Not in the migration ledger and never run by the release. Only with the owner's written approval, on a database where
the later EARN-1 file (E5) has been undone first, in one transaction, after a backup and after the export below. The
number is provisional (docs/PARTNER_HUB_CONTRACT.md, section 16): use the file's name as the ledger holds it.

## What is lost

Every commission rule and its revisions, every transaction, every commission and every adjustment: the partner ledger.
It is financial evidence that is kept 6 years (Q-D3, PENDING). Export the five tables first (for example `\copy
(select * from partner.<table>) to '<file>.csv' csv header` for each, as the owner) and keep the export as the ledger;
the undo cannot bring it back. The `partner.events` rows of the ledger (`rule.saved`, `transaction.recorded`,
`commission.created`) stay (append-only, with no foreign key to these tables), and so do the audit rows the functions
wrote (`audit.events` is append-only) and the `partner.commands` rows: a replay of an undone command then answers 404
(`RULE_NOT_FOUND` for a rule save, `TRANSACTION_NOT_FOUND` for a recorded transaction).

The undo refuses while any of the five tables holds a row (QA rows count too), unless the transaction first names the
export's sha256 (`hid.undo_export_sha256`, 64 lower-case hex characters, as `sha256sum` prints it) and where the owner
approved the undo in writing (`hid.undo_owner_approval`, not blank). Its first statement after the lock checks this,
before anything is dropped. The ledger suite (`partner-ledger-migration.integration.sql`) runs a copy of that statement
with no row, one row and many rows: change the copy with the statement. `scripts/tests/partner-undo-guards.test.mjs`
fails when the two differ, or when the statement does not count every table the undo drops.

## The lock

Dropping E4's tables takes ACCESS EXCLUSIVE on `partner.members`, `partner.services` and `partner.leads` (the
foreign keys' triggers) and on nothing outside schema partner (measured), so no staff request waits; partner and admin
requests that read a member, a service or a lead wait until the undo commits. Run it behind its own NOWAIT lock on
E4's five tables and those three, all in one statement before anything is dropped. Then a busy table refuses the undo
at once, and it never queues behind a request while it holds the others.

## Steps

The five functions E4 replaced are put back exactly as E2 and E3 made them: the statements below are E2's and E3's
own, from their files, with `create function` read as `create or replace function` (which keeps each function's
owner and grants). The bodies between the `$fn$` markers must keep their spacing byte for byte: the check after them
refuses anything else, because E4's precondition would refuse to apply again over a body that is not as reviewed.

```sql
begin;
set local lock_timeout = '5s';
-- With any ledger row, name the export and the owner's written approval here, first (else the check below refuses):
--   set local hid.undo_export_sha256 = '<sha256 of the export, 64 lower-case hex characters>';
--   set local hid.undo_owner_approval = '<where the owner approved this undo in writing>';
lock table partner.commission_adjustments, partner.commissions, partner.transactions, partner.commission_rule_revisions,
  partner.commission_rules, partner.members, partner.services, partner.leads in access exclusive mode nowait;
-- With ledger rows the undo needs the export and the owner's written approval, named above. Under the lock, so the
-- count cannot change before the drops.
do $rows$
declare
  ledger_rows bigint := (select count(*) from partner.commission_rules)
    + (select count(*) from partner.commission_rule_revisions) + (select count(*) from partner.transactions)
    + (select count(*) from partner.commissions) + (select count(*) from partner.commission_adjustments);
begin
  if ledger_rows > 0
     and (coalesce(current_setting('hid.undo_export_sha256', true), '') !~ '^[0-9a-f]{64}$'
          or btrim(coalesce(current_setting('hid.undo_owner_approval', true), '')) = '') then
    raise exception 'the ledger holds % rows: set hid.undo_export_sha256 to the export''s sha256 and '
      'hid.undo_owner_approval to the owner''s written approval first; undo nothing', ledger_rows;
  end if;
end
$rows$;
-- Check by hand first: E5 is undone (schema partner holds only E2's, E3's and E4's 20 tables, and 91 functions):
--   select relname from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r' order by 1;
--   select count(*) from pg_proc where pronamespace = 'partner'::regnamespace;  -- 91
drop table partner.commission_adjustments, partner.commissions, partner.transactions, partner.commission_rule_revisions,
  partner.commission_rules;
drop function partner.resolve_rate(uuid, uuid, date, text), partner.commission_balance(uuid), partner.rule_json(uuid),
  partner.lead_moved(uuid, uuid), partner.transaction_json(uuid, boolean, uuid), partner.earning_json(uuid, boolean, uuid),
  partner.compute_commissions(uuid, uuid, bigint, date), partner.commission_rules_guard(),
  partner.transactions_list(jsonb, integer, integer), partner.admin_rules_list(jsonb, integer, integer),
  partner.admin_rules_save(uuid, jsonb, bigint, text, text), partner.admin_rule_revisions(uuid),
  partner.admin_preview(uuid, uuid, bigint, date), partner.admin_transactions_list(jsonb, integer, integer),
  partner.admin_record_transaction(jsonb, text, text, text), partner.admin_commissions_list(jsonb, integer, integer);
set local search_path = pg_catalog, pg_temp;
-- E2's validate_rates, E3's member_totals, E3's lead_commissions, E2's admin_member_create and E2's member_invite, as
-- their files hold them.
  create or replace function partner.validate_rates()
  returns void
  language plpgsql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  begin
    return;
  end
  $fn$;
  create or replace function partner.member_totals(member uuid)
  returns table (earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer)
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select 0::bigint, 0::bigint, 0::bigint,
           (select count(*)::integer from partner.leads lead_row where lead_row.member_id = $1),
           (select count(*)::integer from partner.leads lead_row
             where lead_row.member_id = $1 and lead_row.onboarding_status = 'onboarded')
  $fn$;
  create or replace function partner.lead_commissions(lead uuid, member uuid)
  returns jsonb
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select '[]'::jsonb
  $fn$;
  create or replace function partner.admin_member_create(requested_member jsonb, requested_invitation_id uuid,
    requested_token_hmac text, requested_code_hmac text, requested_hmac_key_version text, requested_qa_only boolean,
    requested_key text, requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_admin uuid := partner.admin_caller('platform.partner.manage');
    v_body jsonb := $1;
    v_member uuid;
    v_parent uuid;
    v_email text;
    v_type text;
    v_is_qa boolean := false;
    v_field text;
    v_limit integer;
    v_invitation partner.invitations;
  begin
    v_member := partner.command_replay($7, $8, 'admin.partner.member.create');
    if v_member is not null then
      select invitation_row.* into v_invitation from partner.invitations invitation_row
       where invitation_row.member_id = v_member and invitation_row.send_count = 1;
      return jsonb_build_object('body', jsonb_build_object('id', v_member, 'invitationId', v_invitation.id,
        'invitationSent', v_invitation.last_sent_at is not null, 'replayed', true), 'notify', null);
    end if;
    if v_body is null or jsonb_typeof(v_body) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "member"}';
    end if;
    select body_key into v_field from jsonb_object_keys(v_body) body_key
     where body_key not in ('fullName', 'email', 'phone', 'memberType', 'parentMemberId', 'state', 'city', 'address',
                            'notes', 'isQa', 'initialRule')
     order by body_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    for v_field, v_limit in
      select wanted.name, wanted.max_length
        from (values ('fullName', 200), ('email', 254), ('phone', 40), ('state', 100), ('city', 100),
                     ('address', 500), ('notes', 2000)) wanted(name, max_length)
    loop
      if (v_field in ('fullName', 'email') and not v_body ? v_field)
         or (v_body ? v_field and (jsonb_typeof(v_body->v_field) <> 'string'
                                   or length(btrim(v_body->>v_field)) > v_limit))
         or (v_field = 'fullName' and btrim(v_body->>v_field) = '') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    v_email := partner.normalize_email(v_body->>'email');
    if length(v_email) < 3 or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "email"}';
    end if;
    if jsonb_typeof(v_body->'memberType') is distinct from 'string' or v_body->>'memberType' not in ('master', 'field') then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "memberType"}';
    end if;
    v_type := v_body->>'memberType';
    if v_body ? 'parentMemberId' and jsonb_typeof(v_body->'parentMemberId') <> 'null' then
      if jsonb_typeof(v_body->'parentMemberId') <> 'string'
         or v_body->>'parentMemberId' !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "parentMemberId"}';
      end if;
      v_parent := (v_body->>'parentMemberId')::uuid;
    end if;
    if v_body ? 'isQa' then
      if jsonb_typeof(v_body->'isQa') <> 'boolean' then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "isQa"}';
      end if;
      v_is_qa := (v_body->>'isQa')::boolean;
    end if;
    if $6 is null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED';
    end if;
    if $6 and not v_is_qa then
      raise exception using errcode = 'HP503', message = 'PARTNER_UNAVAILABLE';
    end if;
    if v_body ? 'initialRule' and jsonb_typeof(v_body->'initialRule') <> 'null' then
      raise exception using errcode = 'HP503', message = 'PARTNER_UNAVAILABLE';
    end if;
    if v_type = 'master' and v_parent is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "parentMemberId"}';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
    if v_parent is not null
       and not exists (select 1 from partner.members parent_row
                        where parent_row.id = v_parent and parent_row.member_type = 'master'
                          and parent_row.status = 'active' and parent_row.is_qa = v_is_qa) then
      raise exception using errcode = 'HP422', message = 'PARENT_NOT_ACTIVE_MASTER';
    end if;
    if v_is_qa and not identity.sealed_qa_recipient(v_email) then
      raise exception using errcode = 'HP422', message = 'QA_ADDRESS_REQUIRED';
    end if;
    if exists (select 1 from partner.members member_row
                 left join auth.accounts account_row on account_row.id = member_row.account_id
                where member_row.email = v_email or lower(btrim(account_row.email)) = v_email) then
      raise exception using errcode = 'HP409', message = 'EMAIL_IN_USE';
    end if;
    insert into partner.members as member_row (full_name, email, phone, member_type, parent_member_id, state, city,
      address, notes, is_qa, source, created_by_account_id)
    values (btrim(v_body->>'fullName'), v_email, btrim(coalesce(v_body->>'phone', '')), v_type, v_parent,
      btrim(coalesce(v_body->>'state', '')), btrim(coalesce(v_body->>'city', '')),
      btrim(coalesce(v_body->>'address', '')), btrim(coalesce(v_body->>'notes', '')), v_is_qa, 'manual', v_admin)
    returning member_row.id into v_member;
    insert into partner.member_parent_history (member_id, parent_member_id, valid_from, recorded_by_account_id)
    select member_row.id, member_row.parent_member_id, member_row.joined_on, v_admin
      from partner.members member_row where member_row.id = v_member;
    perform partner.validate_rates();
    perform partner.record_event('platform', v_admin, null, v_member, 'team', 'member.created', 'member', v_member,
      jsonb_build_object('memberType', v_type, 'parentMemberId', v_parent));
    v_invitation := partner.invitation_issue(v_member, $2, v_admin, null, $3, $4, $5);
    perform partner.audit('admin.partner.member.create', 'success', 'partner-member', v_member,
      jsonb_build_object('partnerMemberId', v_member, 'memberType', v_type, 'isQa', v_is_qa,
        'invitationId', v_invitation.id));
    perform partner.command_record($7, $8, 'admin.partner.member.create', v_member);
    return jsonb_build_object(
      'body', jsonb_build_object('id', v_member, 'invitationId', v_invitation.id, 'invitationSent', false,
        'replayed', false),
      'notify', jsonb_build_object('invitationId', v_invitation.id, 'recipient', v_invitation.email,
        'memberType', v_type,
        'expiresAt', to_char(v_invitation.expires_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
        'sendCount', v_invitation.send_count));
  end
  $fn$;
  create or replace function partner.member_invite(requested_member jsonb, requested_invitation_id uuid,
    requested_token_hmac text, requested_code_hmac text, requested_hmac_key_version text, requested_key text,
    requested_sha256 text)
  returns jsonb
  language plpgsql
  volatile
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
  declare
    v_caller uuid := partner.caller('partner.team.invite');
    v_account uuid := platform.current_account_id();
    v_body jsonb := $1;
    v_member uuid;
    v_email text;
    v_field text;
    v_limit integer;
    v_caller_qa boolean;
    v_invitation partner.invitations;
  begin
    v_member := partner.command_replay($6, $7, 'partner.member.invite');
    if v_member is not null then
      select invitation_row.* into v_invitation from partner.invitations invitation_row
       where invitation_row.member_id = v_member and invitation_row.send_count = 1;
      return jsonb_build_object('body', jsonb_build_object('id', v_member, 'invitationId', v_invitation.id,
        'invitationSent', v_invitation.last_sent_at is not null, 'replayed', true), 'notify', null);
    end if;
    if v_body is null or jsonb_typeof(v_body) <> 'object' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "member"}';
    end if;
    select body_key into v_field from jsonb_object_keys(v_body) body_key
     where body_key not in ('fullName', 'email', 'phone', 'state', 'city', 'address') order by body_key limit 1;
    if v_field is not null then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
        detail = jsonb_build_object('field', v_field)::text;
    end if;
    for v_field, v_limit in
      select wanted.name, wanted.max_length
        from (values ('fullName', 200), ('email', 254), ('phone', 40), ('state', 100), ('city', 100),
                     ('address', 500)) wanted(name, max_length)
    loop
      if (v_field in ('fullName', 'email') and not v_body ? v_field)
         or (v_body ? v_field and (jsonb_typeof(v_body->v_field) <> 'string'
                                   or length(btrim(v_body->>v_field)) > v_limit))
         or (v_field = 'fullName' and btrim(v_body->>v_field) = '') then
        raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED',
          detail = jsonb_build_object('field', v_field)::text;
      end if;
    end loop;
    v_email := partner.normalize_email(v_body->>'email');
    if length(v_email) < 3 or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
      raise exception using errcode = 'HP400', message = 'VALIDATION_FAILED', detail = '{"field": "email"}';
    end if;
    select member_row.is_qa into v_caller_qa from partner.members member_row where member_row.id = v_caller;
    if v_caller_qa and not identity.sealed_qa_recipient(v_email) then
      raise exception using errcode = 'HP422', message = 'QA_ADDRESS_REQUIRED';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0));
    if exists (select 1 from partner.members member_row
                 left join auth.accounts account_row on account_row.id = member_row.account_id
                where member_row.email = v_email or lower(btrim(account_row.email)) = v_email) then
      raise exception using errcode = 'HP409', message = 'EMAIL_IN_USE';
    end if;
    insert into partner.members as member_row (full_name, email, phone, member_type, parent_member_id, state, city,
      address, is_qa, source, created_by_account_id)
    values (btrim(v_body->>'fullName'), v_email, btrim(coalesce(v_body->>'phone', '')), 'field', v_caller,
      btrim(coalesce(v_body->>'state', '')), btrim(coalesce(v_body->>'city', '')),
      btrim(coalesce(v_body->>'address', '')), v_caller_qa, 'manual', v_account)
    returning member_row.id into v_member;
    insert into partner.member_parent_history (member_id, parent_member_id, valid_from, recorded_by_account_id)
    select member_row.id, member_row.parent_member_id, member_row.joined_on, v_account
      from partner.members member_row where member_row.id = v_member;
    perform partner.record_event('partner', v_account, v_caller, v_member, 'team', 'member.created', 'member', v_member,
      jsonb_build_object('memberType', 'field', 'parentMemberId', v_caller));
    v_invitation := partner.invitation_issue(v_member, $2, v_account, v_caller, $3, $4, $5);
    perform partner.audit('partner.member.invite', 'success', 'partner-member', v_member,
      jsonb_build_object('partnerMemberId', v_caller, 'memberId', v_member, 'invitationId', v_invitation.id));
    perform partner.command_record($6, $7, 'partner.member.invite', v_member);
    return jsonb_build_object(
      'body', jsonb_build_object('id', v_member, 'invitationId', v_invitation.id, 'invitationSent', false,
        'replayed', false),
      'notify', jsonb_build_object('invitationId', v_invitation.id, 'recipient', v_invitation.email,
        'memberType', 'field',
        'expiresAt', to_char(v_invitation.expires_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
        'sendCount', v_invitation.send_count));
  end
  $fn$;
do $undo$
begin
  -- Without E2's and E3's exact bodies E4 cannot be applied again: its precondition refuses them.
  if (select string_agg(proname || ' ' || md5(prosrc), ', ' order by proname) from pg_proc
       where pronamespace = 'partner'::regnamespace
         and proname in ('validate_rates', 'member_totals', 'lead_commissions', 'admin_member_create', 'member_invite'))
     <> 'admin_member_create 01f33f75ca79b5a088ef6a87bd45ce56, lead_commissions 61d155eee61fcf1f80d379f61116f616, '
        || 'member_invite c2e42096c62fb5b3509e30c5634cd7c5, member_totals a92ad8ab86bc55eb0bb25ca96b2370ad, '
        || 'validate_rates b100756ba6861f6cccbb57d0b4f3ffa9' then
    raise exception 'the five bodies are not E2''s and E3''s; undo nothing';
  end if;
  if (select count(*) from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r') <> 15
     or (select count(*) from pg_proc where pronamespace = 'partner'::regnamespace) <> 75 then
    raise exception 'schema partner does not hold only E2''s and E3''s objects; undo nothing';
  end if;
end
$undo$;
reset search_path;
delete from migration.schema_migrations where version = '0213_partner_commission_ledger.sql';
commit;
```

- **Grants file:** also take E4's lines (the `grant execute on function partner.transactions_list...` block at the end)
  out of `services/ehr-api/database/runtime-grants.sql`. Otherwise its next run fails on the missing functions.
- **identity-api:** no restart is needed for sign-in (`partner.session_member` and `partner.account_is_partner` stay).
  The rule, preview, transaction and commission routes answer 503 `PARTNER_UNAVAILABLE` until E4 is applied again;
  POST `/members` with `initialRule` answers 503 again (E2's body); a master's POST `/members` no longer runs the rate
  check (E2's body); `earnedKobo` and a lead's `commissions` read 0 and `[]` again.
- **Redo:** E4 writes no audit row and changes no existing row, so after this undo (with the five bodies back) the file
  applies again as written (tested: the undo was run on a copy and E4 applied again after it; the suite takes E4 away
  in its transaction and applies it again).
- **Tested (7 Dec 2026),** each on a fresh copy of the live schema at 0164 with E1 to E4 applied, as the owner: with no
  ledger row, the undo commits with or without the two settings and E4 applies again; with one transaction, it refuses
  ("the ledger holds 1 rows: ...; undo nothing") with no setting, with only the sha256, with only the approval, with a
  sha256 of 63 characters, with one in upper case and with a blank approval, and every E4 table and function is still
  there after each; with one rule and no transaction, it refuses the same way; with a rule and a transaction and both
  settings, it commits and E4 applies again.
- **Run again (9 Dec 2026)** after `partner.lead_moved` joined the drop list, on a fresh copy with E1 to E4 applied, as
  the owner: with no ledger row and no setting the undo commits (15 tables and 75 functions left) and E4 applies again
  (20 and 91); with one rule and no setting it refuses and nothing is dropped; with the rule and both settings it
  commits and E4 applies again.

# 0214 undo: the partner payments and reports (EARN-1 E5)

Not in the migration ledger and never run by the release. Only with the owner's written approval, in one transaction,
after a backup and after the export below. The number is provisional (docs/PARTNER_HUB_CONTRACT.md, section 16): use
the file's name as the ledger holds it.

## What is lost

Every payment, every allocation and every reversal: the payment records, which are financial evidence kept 6 years
(Q-D3, PENDING). Export the three tables first (for example `\copy (select * from partner.<table>) to '<file>.csv'
csv header` for each, as the owner) and keep the export; the undo cannot bring it back.

The undo refuses while any of the three tables holds a row (a QA member's payments count too), unless the transaction
first names the export's sha256 (`hid.undo_export_sha256`, 64 lower-case hex characters, as `sha256sum` prints it) and
where the owner approved the undo in writing (`hid.undo_owner_approval`, not blank). Its first statement after the
lock checks this, before anything is dropped. The payments suite (`partner-payments-migration.integration.sql`) runs a
copy of that statement with no row, one row and many rows: change the copy with the statement.
`scripts/tests/partner-undo-guards.test.mjs` fails when the two differ, or when the statement does not count every
table the undo drops.

- Adjustments made through `admin_adjust` stay (E4's table) and keep counting in every earned figure.
- The `partner.events` rows of the payments (`payment.recorded`, `allocation.recorded`, `payment.reversed`,
  `adjustment.recorded`) stay (append-only, no foreign key to these tables), and so do the audit rows
  the functions wrote and the `partner.commands` rows: a replay of an undone payment or reversal then answers 404
  `PAYMENT_NOT_FOUND`, and of an adjustment still answers (its row is E4's).

## The lock

Dropping E5's tables takes ACCESS EXCLUSIVE on `partner.members` and `partner.commissions` (the foreign keys' triggers)
and on nothing outside schema partner (measured), so no staff request waits; partner and admin requests that read a
member or a commission wait until the undo commits. Run it behind its own NOWAIT lock on E5's three tables and those two,
in one statement before anything is dropped. Then a busy table refuses the undo at once, and it never queues behind a
request while it holds the others.

## Steps

The two functions E5 replaced are put back exactly as E4 made them: the statements below are E4's own, from its file
(`commission_balance` with `create function` read as `create or replace function`, which keeps the owner and the
grants). The bodies between the `$fn$` markers must keep their spacing byte for byte: the check after them refuses
anything else, because E5's precondition would refuse to apply again over a body that is not as reviewed.

```sql
begin;
set local lock_timeout = '5s';
-- With any payment row, name the export and the owner's written approval here, first (else the check below refuses):
--   set local hid.undo_export_sha256 = '<sha256 of the export, 64 lower-case hex characters>';
--   set local hid.undo_owner_approval = '<where the owner approved this undo in writing>';
lock table partner.payment_reversals, partner.payment_allocations, partner.payments, partner.members,
  partner.commissions in access exclusive mode nowait;
-- With payment rows the undo needs the export and the owner's written approval, named above. Under the lock, so the
-- count cannot change before the drops.
do $rows$
declare
  payment_rows bigint := (select count(*) from partner.payments) + (select count(*) from partner.payment_allocations)
    + (select count(*) from partner.payment_reversals);
begin
  if payment_rows > 0
     and (coalesce(current_setting('hid.undo_export_sha256', true), '') !~ '^[0-9a-f]{64}$'
          or btrim(coalesce(current_setting('hid.undo_owner_approval', true), '')) = '') then
    raise exception 'the payment tables hold % rows: set hid.undo_export_sha256 to the export''s sha256 and '
      'hid.undo_owner_approval to the owner''s written approval first; undo nothing', payment_rows;
  end if;
end
$rows$;
-- Check by hand first: schema partner holds E2's to E5's 23 tables and 106 functions:
--   select count(*) from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r';  -- 23
--   select count(*) from pg_proc where pronamespace = 'partner'::regnamespace;  -- 106
drop table partner.payment_reversals, partner.payment_allocations, partner.payments;
drop function partner.payment_json(uuid, boolean, uuid), partner.registrations_json(uuid[]),
  partner.report_rows(text, jsonb, uuid, boolean), partner.overview(), partner.earnings_list(jsonb, integer, integer),
  partner.payments_list(jsonb, integer, integer), partner.payment_get(uuid), partner.report(text, jsonb),
  partner.admin_overview(jsonb), partner.admin_adjust(uuid, bigint, text, text, text),
  partner.admin_payments_list(jsonb, integer, integer), partner.admin_payment_get(uuid),
  partner.admin_record_payment(jsonb, uuid[], text, text), partner.admin_reverse_payment(uuid, text, text, text),
  partner.admin_report(text, jsonb);
set local search_path = pg_catalog, pg_temp;
-- E4's commission_balance and member_totals, as its file holds them.
  create or replace function partner.commission_balance(commission uuid)
  returns table (earned_kobo bigint, allocated_kobo bigint, outstanding_kobo bigint, payment_status text)
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select balance.earned_kobo, balance.allocated_kobo, balance.earned_kobo - balance.allocated_kobo,
           case when balance.allocated_kobo >= balance.earned_kobo then 'paid'
                when balance.allocated_kobo > 0 then 'partially_paid'
                else 'unpaid' end
      from (select (commission_row.commission_amount_kobo
                    + coalesce((select sum(adjustment_row.amount_kobo)
                                  from partner.commission_adjustments adjustment_row
                                 where adjustment_row.commission_id = commission_row.id), 0))::bigint as earned_kobo,
                   0::bigint as allocated_kobo
              from partner.commissions commission_row
             where commission_row.id = $1) balance
  $fn$;
  create or replace function partner.member_totals(member uuid)
  returns table (earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer)
  language sql
  stable
  security definer
  set search_path = pg_catalog, pg_temp
  as $fn$
    select totals.earned_kobo, 0::bigint, totals.earned_kobo,
           (select count(*)::integer from partner.leads lead_row where lead_row.member_id = $1),
           (select count(*)::integer from partner.leads lead_row
             where lead_row.member_id = $1 and lead_row.onboarding_status = 'onboarded')
      from (select (coalesce((select sum(commission_row.commission_amount_kobo) from partner.commissions commission_row
                               where commission_row.member_id = $1), 0)
                    + coalesce((select sum(adjustment_row.amount_kobo)
                                  from partner.commission_adjustments adjustment_row
                                  join partner.commissions commission_row
                                    on commission_row.id = adjustment_row.commission_id
                                 where commission_row.member_id = $1), 0))::bigint as earned_kobo) totals
  $fn$;
do $undo$
begin
  -- Without E4's exact bodies E5 cannot be applied again: its precondition refuses them.
  if (select string_agg(proname || ' ' || md5(prosrc), ', ' order by proname) from pg_proc
       where pronamespace = 'partner'::regnamespace and proname in ('commission_balance', 'member_totals'))
     <> 'commission_balance 61f988adddbee5ef3afa6afba8e53b9b, member_totals da0e81d8f2221f271e6da5817ac03427' then
    raise exception 'the two bodies are not E4''s; undo nothing';
  end if;
  if (select count(*) from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r') <> 20
     or (select count(*) from pg_proc where pronamespace = 'partner'::regnamespace) <> 91 then
    raise exception 'schema partner does not hold only E2''s, E3''s and E4''s objects; undo nothing';
  end if;
end
$undo$;
reset search_path;
-- The sealed QA logins, where E5 wrote them (QA Hospital a QA facility): their rows cannot be given back
-- (identity.sealed_qa_members refuses UPDATE and DELETE, partner.members refuses DELETE, the parent history and
-- audit.events are append-only, and an account is never deleted). A master with an active agent cannot be set
-- inactive, so first every active member whose parent is one of the two (the field member and the agents the QA
-- master invited), then the field member, then the master; and disable both accounts, so neither login can sign in.
-- The rows stay for the record. Nothing is changed where they do not exist.
update partner.members set status = 'inactive', row_version = row_version + 1, updated_at = clock_timestamp()
 where parent_member_id in ('c0a0000e-0000-4000-8000-0000000000e1', 'c0a0000e-0000-4000-8000-0000000000e2')
   and status = 'active';
update partner.members set status = 'inactive', row_version = row_version + 1, updated_at = clock_timestamp()
 where id = 'c0a0000e-0000-4000-8000-0000000000e2' and status = 'active';
update partner.members set status = 'inactive', row_version = row_version + 1, updated_at = clock_timestamp()
 where id = 'c0a0000e-0000-4000-8000-0000000000e1' and status = 'active';
update auth.accounts set status = 'disabled', row_version = row_version + 1, updated_at = clock_timestamp()
 where id in ('c0a00003-0000-4000-8000-0000000000e1', 'c0a00003-0000-4000-8000-0000000000e2')
   and status <> 'disabled';
delete from migration.schema_migrations where version = '0214_partner_payments_and_reports.sql';
commit;
```

- **Grants file:** also take E5's lines (the `grant execute on function partner.overview()...` block at the end) out
  of `services/ehr-api/database/runtime-grants.sql`. Otherwise its next run fails on the missing functions.
- **identity-api:** no restart is needed (E2's functions stay). The overview, earnings, payments, report, adjustment,
  payment and reversal routes answer 503 `PARTNER_UNAVAILABLE` (the functions are gone: 42883) until E5 is
  applied again. Earned figures stay; paid reads 0 and outstanding equals earned again (E4's bodies).
- **The agents the QA master invited:** their members are inactive now, and a pending invitation of theirs can no
  longer be accepted (their master is inactive: HP422 `PARENT_NOT_ACTIVE_MASTER`). `invitation_accept` does not check
  the member's own status, so that refusal is what stops it; it is E2's, as are the same refusals of the invite and
  resend functions, and it stays without the import. Their accounts, where they accepted, stay as they are: such an
  account may be another QA login of the owner's too, and its partner sign-in answers 401 `PARTNER_NOT_ACTIVE` while
  its member is inactive. They stay so until the owner decides, as the two logins do.
- **Redo:** without the QA tenant E5 writes no row of its own beyond its objects, so after this undo it applies again
  as written. With the tenant, E5 finds its own QA rows at its fixed ids (accounts by id and subject, members by id,
  account, type, QA and `qa_seed`, both accounts sealed QA members) and writes nothing for them: they stay inactive and
  disabled until the owner decides. Any other row at a fixed id is `SEALED_QA_ID_TAKEN` (tested: the suite runs these
  steps, the three member updates and the account update as written here, with the tenant installed and an agent the
  QA master invited, and applies E5 again after them).
- **Using the two logins again** after the undo and a redo, in this order: a platform admin sets each account active
  (`auth.admin_transition_account`, from 0064); a partner admin sets the master active, then the field member
  (`admin_member_update`); then, if no password was ever set, the owner uses Forgot password on earn. Forgot password
  finds only `active` or `pending_reset` accounts, so on a disabled login it silently sends nothing. A redo does not
  need this first: it writes nothing for its own rows, whatever their status (the suite also runs it with the logins
  made active again first, and they stay active).
- **Tested (7 Dec 2026),** each on a fresh copy of the live schema at 0164 with E1 to E5 applied, as the owner: with no
  payment row, the undo commits with or without the two settings and E5 applies again; with one payment, it refuses
  ("the payment tables hold 1 rows: ...; undo nothing") with no setting, with only the sha256, with only the approval,
  with a sha256 of 63 characters, with one in upper case and with a blank approval, and every E5 table and function is
  still there after each; with a payment and both settings, it commits and E5 applies again. With the QA tenant
  installed before E5 (0123's install, as the suite calls it) and a payment: without the settings it refuses and the
  two logins stay active; with both settings it commits, the member and account statements run after the check, both
  logins are left inactive, and E5 applies again without a second QA row.
- **Run again (9 Dec 2026)** after `payment_json` moved to E4's `lead_moved` and `report_rows` took the lead filter
  rule (the statements here did not change), each on a fresh copy with E1 to E4 applied and E5 applied from its
  file, as the owner: with no payment row and no setting the undo commits (20 tables and 91 functions left) and E5
  applies again (23 and 106); with one payment it refuses with no setting, with only the sha256, with only the
  approval and with the sha256 in upper case, and nothing is dropped; with both settings it commits and E5 applies
  again. With the QA tenant installed before E5 and a payment: without the settings it refuses and both logins stay
  as they were (active members, `pending_reset` accounts); with both settings it commits, the members are inactive
  and the accounts disabled; E5 applies again and writes no second QA row (still two audit rows and two history rows).

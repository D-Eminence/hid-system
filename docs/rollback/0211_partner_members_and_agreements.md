# 0211 undo: the partner members, invitations and agreements (EARN-1 E2)

Not in the migration ledger and never run by the release. Only with the owner's approval, on a database where every
later EARN-1 file (E3 to E5) has been undone first, in one transaction, after a backup. The number is provisional
(docs/PARTNER_HUB_CONTRACT.md, section 16): use the file's name as the ledger holds it.

## What is lost

Every partner member, its parent history, every invitation, agreement version and acceptance, every partner event and
every idempotency key. Export what Health ID must keep first (the acceptances are the partners' evidence of the
agreement they accepted). The `auth.accounts` rows linked to members stay, and so do the audit rows the partner
functions wrote (`audit.events` is append-only). A QA account sealed by an acceptance stays in
`identity.sealed_qa_members`, which is append-only (0123's rule).

## The lock

Dropping `partner.members`, or only its foreign key to `auth.accounts`, takes ACCESS EXCLUSIVE on `auth.accounts`. Every
sign-in, refresh and account write waits until the transaction ends. Run the undo at a quiet time, behind its own
NOWAIT lock, so it never queues behind a sign-in and holds everyone else up while it waits.

```sql
begin;
set local lock_timeout = '5s';
lock table auth.accounts in access exclusive mode nowait;
-- Check by hand first: E3 to E5 are undone (schema partner holds only E2's nine tables and 52 functions):
--   select relname from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r' order by 1;
--   select count(*) from pg_proc where pronamespace = 'partner'::regnamespace;  -- 52
-- The tables first (the functions that use their row types go with them), then every other function.
drop table partner.agreement_acceptances, partner.invitations, partner.member_parent_history, partner.events,
  partner.commands, partner.role_grants, partner.agreement_versions, partner.settings, partner.members cascade;
do $undo$
declare
  signature text;
begin
  for signature in select oid::regprocedure::text from pg_proc where pronamespace = 'partner'::regnamespace loop
    execute 'drop function ' || signature;
  end loop;
  if exists (select 1 from pg_class where relnamespace = 'partner'::regnamespace)
     or exists (select 1 from pg_proc where pronamespace = 'partner'::regnamespace)
     or exists (select 1 from pg_type where typnamespace = 'partner'::regnamespace) then
    raise exception 'schema partner is not empty; undo nothing';
  end if;
end
$undo$;
delete from migration.schema_migrations where version = '0211_partner_members_and_agreements.sql';
commit;
```

- **Grants file:** also take E2's lines (the `grant execute on function partner....` block) out of
  `services/ehr-api/database/runtime-grants.sql`. Otherwise its next run fails on the missing functions. E1's
  `grant usage on schema partner` line stays.
- **identity-api:** restart it after the commit (contract 4.5 and 16). Its start-up probe then finds no
  `partner.session_member(uuid)` and no `partner.account_is_partner(uuid)`, so the patient login's partner term is off
  from the first sign-in, and every partner route answers 503 `PARTNER_UNAVAILABLE`.
- **Redo:** E2 writes no audit row and changes no existing row, so after this undo the file applies again as written
  (tested: the suite takes E2 away in its transaction and applies it again).

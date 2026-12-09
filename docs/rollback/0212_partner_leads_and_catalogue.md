# 0212 undo: the partner leads and catalogue (EARN-1 E3)

Not in the migration ledger and never run by the release. Only with the owner's approval, on a database where every
later EARN-1 file (E4 and E5) has been undone first, in one transaction, after a backup. The number is provisional
(docs/PARTNER_HUB_CONTRACT.md, section 16): use the file's name as the ledger holds it.

## What is lost

Every lead, its services, its status history and its duplicate reviews, and the categories and services with every
edit an admin made to them (names, rates, status). Export what Health ID must keep first: the leads are the facilities
the partners registered, and the customer links say which Health ID organization each became. The `partner.events`
rows about leads, services and categories stay (append-only, with no foreign key to these tables), and so do the
audit rows the functions wrote (`audit.events` is append-only) and the `partner.commands` rows: a replay of an undone
command then answers 404 (`LEAD_NOT_FOUND`, `SERVICE_NOT_FOUND` or `CATEGORY_NOT_FOUND`), partner and admin alike.

## The lock

Dropping `partner.leads` takes ACCESS EXCLUSIVE on `identity.organizations`, `identity.facilities` and
`identity.organization_applications` (and on `partner.members`), because of its three foreign keys; dropping only
`leads_organization_id_fkey` takes it on `identity.organizations` (measured). ACCESS EXCLUSIVE blocks readers too, so
every staff request that reads a facility or an organisation waits until the undo commits. Run it at a quiet time,
behind its own NOWAIT lock on E3's six tables, `partner.members` and the three identity tables, all in one statement
before anything is dropped. Then a busy table refuses the undo at once, and it never queues behind a request while
it holds the others. The six tables come first: without them in the lock, the drop would queue behind any reader of a
partner table (a partner or admin route, E2's member lists through `member_totals`, autovacuum) while it already held
the identity tables, and every reader of a facility or an organisation would wait with it until the drop's lock
timeout (measured: a plain facility read waited 4.5 seconds behind such a drop; with the six tables in the lock, the
undo refused at once and the read did not wait).

```sql
begin;
set local lock_timeout = '5s';
lock table partner.duplicate_reviews, partner.lead_status_history, partner.lead_services, partner.leads,
  partner.services, partner.categories, partner.members, identity.organizations, identity.facilities,
  identity.organization_applications in access exclusive mode nowait;
-- Check by hand first: E4 and E5 are undone (schema partner holds only E2's nine tables and E3's six, and 75
-- functions):
--   select relname from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r' order by 1;
--   select count(*) from pg_proc where pronamespace = 'partner'::regnamespace;  -- 75
drop table partner.duplicate_reviews, partner.lead_status_history, partner.lead_services, partner.leads,
  partner.services, partner.categories;
drop function partner.normalize_name_key(text), partner.normalize_phone_digits(text),
  partner.duplicate_matches(text, text, text, uuid, boolean), partner.identity_name_match(text),
  partner.lead_json(uuid, boolean), partner.lead_commissions(uuid, uuid), partner.lead_services_guard(),
  partner.leads_list(jsonb, integer, integer), partner.lead_get(uuid), partner.lead_create(jsonb, uuid[], text, text),
  partner.lead_update(uuid, jsonb, uuid[], bigint, text, text), partner.services_list(), partner.categories_list(),
  partner.admin_services_list(), partner.admin_services_save(uuid, jsonb, bigint, text, text),
  partner.admin_categories_list(), partner.admin_categories_save(uuid, jsonb, bigint, text, text),
  partner.admin_leads_list(jsonb, integer, integer), partner.admin_lead_get(uuid),
  partner.admin_lead_create(jsonb, uuid[], text, text, text),
  partner.admin_lead_update(uuid, jsonb, uuid[], text, bigint, text, text),
  partner.admin_lead_link(uuid, uuid, uuid, uuid, bigint, text, text),
  partner.admin_lead_unlink(uuid, bigint, text, text);
-- E2's member_totals back, exactly as E2 wrote it (CREATE OR REPLACE keeps its owner and its ACL, which is empty).
create or replace function partner.member_totals(member uuid)
returns table (earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer)
language sql
stable
security definer
set search_path = pg_catalog, pg_temp
as $fn$
    select 0::bigint, 0::bigint, 0::bigint, 0::integer, 0::integer
  $fn$;
do $undo$
begin
  -- Without E2's exact body E3 cannot be applied again: its precondition refuses an E2 that is not as reviewed.
  if (select md5(prosrc) from pg_proc where oid = 'partner.member_totals(uuid)'::regprocedure)
     <> '9693c2a083a9cecc34ff5c2543f2fa18' then
    raise exception 'partner.member_totals is not E2''s body; undo nothing';
  end if;
  if (select count(*) from pg_class where relnamespace = 'partner'::regnamespace and relkind = 'r') <> 9
     or (select count(*) from pg_proc where pronamespace = 'partner'::regnamespace) <> 52 then
    raise exception 'schema partner does not hold only E2''s objects; undo nothing';
  end if;
end
$undo$;
delete from migration.schema_migrations where version = '0212_partner_leads_and_catalogue.sql';
commit;
```

The body between the `$fn$` markers must keep E2's spacing exactly (a new line, four spaces, the select, a new line,
two spaces): the md5 check above refuses anything else.

- **Grants file:** also take E3's lines (the `grant execute on function partner.leads_list...` block at the end) out
  of `services/ehr-api/database/runtime-grants.sql`. Otherwise its next run fails on the missing functions.
- **identity-api:** no restart is needed for sign-in (`partner.session_member` and `partner.account_is_partner` stay).
  The lead and catalogue routes answer 503 `PARTNER_UNAVAILABLE` until E3 is applied again.
- **Redo:** E3 writes no audit row and changes no existing row, so after this undo (with E2's `member_totals` back)
  the file applies again as written (tested: the suite takes E3 away in its transaction and applies it again).

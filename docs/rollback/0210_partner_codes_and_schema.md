# 0210 undo: the partner codes, roles and schema (EARN-1 E1)

Not in the migration ledger and never run by the release. Only with the owner's approval, on a database where every
later EARN-1 file (E2 to E5) has been undone first, in one transaction, after a backup. The number is provisional
(docs/PARTNER_HUB_CONTRACT.md, section 16): use the file's name as the ledger holds it.

E1 holds no data of its own. Once E2 to E5 are undone, schema partner is empty.

The partner roles can be deleted only while no row names them. An `auth.account_roles` row names a role even after it
is revoked, because the history stays. If any row of either role exists, delete nothing. Instead, turn the two roles
and the three codes off with `update auth.roles set active = false ...` and `update auth.permissions set
active = false ...`. Revoke every active assignment through the command first. Keep the command's new body: it only
lets a super admin give a role that is now off.

```sql
begin;
-- Check by hand first:
--   no auth.account_roles, identity.staff_invitations, identity.staff_licence_attestations or
--   identity.outreach_invitations row names partner_admin or partner_finance_admin;
--   the rows of the three codes and two roles are exactly E1's nine:
--     partner_admin: platform.admin.access, platform.partner.manage, platform.partner.read;
--     partner_finance_admin: platform.admin.access, platform.partner.ledger, platform.partner.read;
--     platform_super_admin: platform.partner.ledger, platform.partner.manage, platform.partner.read.
delete from auth.role_permissions
 where role_code in ('partner_admin', 'partner_finance_admin') or permission_code like 'platform.partner.%';
delete from auth.roles where code in ('partner_admin', 'partner_finance_admin');
delete from auth.permissions where code like 'platform.partner.%';
-- The platform role command, back to 0064's list, with the no-self-grant rule kept (the body 0209 leaves).
-- CREATE OR REPLACE keeps its oid, owner, ACL and settings.
-- Afterwards md5(prosrc) must be 63b56ecb4ddef601eaa535e986c3e0ef again.
do $undo$
declare
  definition text := pg_get_functiondef(
    'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure);
  list_after constant text := '''security_auditor'', ''support_admin'',' || chr(10)
    || '      ''partner_admin'', ''partner_finance_admin'')';
begin
  if (length(definition) - length(replace(definition, list_after, ''))) / length(list_after) <> 1 then
    raise exception 'the role list E1 wrote is not found exactly once; undo nothing';
  end if;
  execute replace(definition, list_after, '''security_auditor'', ''support_admin'')');
  if (select md5(prosrc) from pg_proc
       where oid = 'auth.admin_change_platform_role(uuid,bigint,text,text,text,text,character)'::regprocedure)
     <> '63b56ecb4ddef601eaa535e986c3e0ef' then
    raise exception 'the command is not back to the body the no-self-grant rule left; undo nothing';
  end if;
end
$undo$;
-- Without cascade: this fails if E2 to E5 left anything behind.
drop schema partner;
delete from migration.schema_migrations where version = '0210_partner_codes_and_schema.sql';
commit;
```

- **Grants file:** also take the partner block out of `services/ehr-api/database/runtime-grants.sql`. Otherwise its
  next run fails on the missing schema.
- **Audit rows:** the 14 rows E1 wrote (correlation `earn1-partner-codes`) stay, because audit is append-only.
- **No redo of this file:** after the undo, 0210 can't run again as written. Its audit post-check finds the 14 old
  rows besides its own and refuses, with nothing applied (tested). A redo is a new file.

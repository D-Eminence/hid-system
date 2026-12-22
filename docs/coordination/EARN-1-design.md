# EARN-1: Partner Hub rebuilt natively in HID (design, revised after review)

**Owner decision:** Q301 A ("Q301 A. earn..healthidentitydirectory.com").
**What it means:**
- The backend goes into hid-system: a `partner` schema, its own signed release, and HID logins that carry a partner role.
- The frontend goes into health as the `partner-web` app, served at earn.healthidentitydirectory.com.
- The Vercel site stays live until switch-over.

**Sources, all read-only. Nothing was edited, committed or pushed.**
- hid-system `origin/staging-novu-ci-20261005` at e822557e (production as of 1 Dec, migrations 0001–0164).
- health `origin/main` at db59d74f.
- The recovered Partner Hub, commit b7b7ff1. It is the same code as /home/user/hid-earn.
- Migration numbering: issue #258 is the authority. The coordinator's HANDOFF.md table (`origin/claude/coordinator-state`, 3a6ab086) dates from 26 Nov and is stale: release I has since used 0157–0164.

**Not verified:**
- I could not see the live Supabase project vkrvnwaaxvgxkheuhztw. The recovered code suggests real invitees exist (§8), so this design assumes they do.
- No tests were run.
- This revision takes the reviewer's file and line evidence (listed in "Changes after review") as given. It was not re-checked line by line.

---

## 1. Scope and non-goals

### In scope (EARN-1)
1. **Partners in the database.** Masters and field agents become HID accounts linked to a member row in a new owner-only `partner` schema. It follows the 0157/0158 patterns, with the differences noted in §3.1.
2. **Health ID administration.** The hub's administrator role is replaced by platform accounts that hold new `platform.partner.*` codes. Those codes are granted through platform roles that the admin console can actually assign (§2.2).
3. **Every Partner Hub function, ported:**
   - invitations, sign-in and recovery;
   - the agreement;
   - the master/field hierarchy, including each agent's invitation and agreement state for their master;
   - facility (lead) registration with the duplicate check;
   - services and categories;
   - commission rules (direct, override, default, effective dates), with a revision history;
   - preview and confirm of qualifying transactions, keeping the hub's checks on the lead's services and on the direct member being active;
   - frozen commissions;
   - signed adjustments;
   - recorded payments with FIFO or selected allocation;
   - the partner overview and the **admin network overview**;
   - team performance, reports with CSV, the activity log and settings.
4. **Routes in identity-api** (a new `src/partner/` module). Emails go out through new fixed notification-api routes, which only identity-api may call.
5. **Frontend.** HidApp `partner-web`, deployed as a ninth Worker `hid-partner-<env>` on earn.healthidentitydirectory.com (staging: earn.staging.healthidentitydirectory.com). The recommendation is to build it as a host mode of patient-web, as the other staff apps are (Q-O13).
6. **Health ID staff screens** go in the existing admin console (admin. host, HidApp `admin-web`). Q-O2 asks the owner to confirm this.
7. **One-time import** of the Supabase data (assumed real, §8), then switch-over and retirement of Vercel and Supabase.
8. **Fixes for the defects in the spec's §10**, listed in the table below.

### Non-goals
- **No money movement.** No payouts, bank transfers, Paystack or wallet. A payment remains a record of money already paid outside HID, as in the original.
- **No link to patient billing.** `commercial.*` (0157–0162) covers billing between facilities and patients. Partner commissions are Health ID's own sales commissions, and nothing in `commercial.*` produces them. If Health ID subscription billing is built later (wave 4 "subscription"), it could feed `partner.transactions` with `source='subscription'`. That needs a later decision.
- **No staff second factor in EARN-1** unless the owner chooses Q-O3 B. Production has no staff authenticator (Q92 B). Partners sign in with a password, like all staff today, and recover with an emailed code.
- **No passwordless email-code sign-in** (Partner Hub's `send-otp`) unless the owner chooses Q-O3 C.
- **No patient data.** partner-web is `handlesPhi:false`.
- **No new facility role or facility login.** A partner "facility" is a lead/customer record. It is never an `identity.facilities` row, though it can be linked to one.
- **Referral codes on public `/earn`** (linking `identity.demo_requests` to a partner) are phase 2 (§10).
- **No delete operation**, as in the original. Corrections are append-only. Payment reversal is Q-O5.

### What happens to the Partner Hub defects

| Spec §10 | Resolution in EARN-1 |
|---|---|
| 1 `accept_agreement` names a non-existent column | Rewritten as `partner.agreement_accept`. The DB suite covers it. |
| 2 Agreement gate inert (`order by id` on a table with no id) | No snapshot loader. `GET /me` returns the agreement state. |
| 3 Agreement is UI-only | `partner.caller()` enforces the gate defined in §3.3. Every partner command except the agreement ones answers HP428 `PARTNER_AGREEMENT_REQUIRED` until the gate passes. |
| 4 Hard-coded v1.0 text; versions ordered as text; no publish path | `body_markdown` is rendered and hashed (hex sha256). An integer `sequence` orders versions. An admin route publishes them. |
| 5 Receipts sent without an acceptance | The emails are sent only after the acceptance row commits, keyed by that row's id. |
| 6 No resend after linking | `partner.invitations` records each invitation. A resend issues a new token and code. "Already accepted" is answered explicitly. |
| 7 Reset code without a UI; expiry times only in the text | HID's code-based recovery (`/auth/otp/*`, audience `staff`). Expiries come from Identity configuration. |
| 8 `ilike` wildcards | Emails are compared as `lower(btrim())` equality. |
| 9 Field agent can't see their master's name | `GET /me` returns the reporting master's display name (name only). |
| 10 Override paid to the master at recording time | Q-O9. Recommended: the master at the transaction date, from `member_parent_history`. |
| 11 Deactivated master blocks every agent update | The hierarchy check runs only when the parent, type or status changes. |
| 12 Lagos vs UTC "today" | The DB uses `partner.lagos_day(now())` for every "not in the future" check. |
| 13 Success modal never shown | Fixed in the port. |
| 14 Error leaks the project ref | No such message. Problem responses only. |
| 15 Adjustment reason ≥ 5 characters not shown | Shown in the UI and returned as an HP422 field error. |
| 16 Preview can be skipped | `expectedPreviewSha256` is required on `POST /admin/partners/transactions`. |

Two more hub leaks are closed. Finance activity is no longer visible to masters (§3.2 `events`), and reports apply the finance rule on the server (§3.3).

---

## 2. Actors, principals, permission codes and onboarding

### 2.1 Mapping

| Partner Hub actor | HID principal | Authority |
|---|---|---|
| Administrator (`profiles.role='admin'`) | A platform account (`auth.account_roles` with `scope_type='platform'`) signed in on admin. | New platform codes `platform.partner.read`, `platform.partner.manage` and `platform.partner.ledger`, checked by `auth.account_has_platform_permission()`. They are granted through roles that `auth.admin_change_platform_role` can assign (§2.2). Audit rows use `actor_type='platform'` and `admin.partner.*` actions, which 0064's `audit_platform_scope_ck` accepts. |
| Master aggregator | An `auth.accounts` row (there is no account kind column) that signs in on earn. with `auth.sessions.session_kind='staff'`, plus a `partner.members` row with `member_type='master'` | Partner codes come from the fixed `partner.role_grants` table, not from `auth.role_permissions` (below). |
| Field aggregator (team or independent) | The same, with `member_type='field'` and an optional `parent_member_id` | The same. |
| Health ID ops mailbox | Not a principal. A notification-api setting, `PARTNER_OPS_EMAIL`, set in the CDK stack. | n/a |

**Why partner roles are not `auth.roles`:**
- `auth.account_roles.scope_type` only allows `platform` or `facility`. A facility scope needs a membership in `identity.staff_facility_memberships`, which a partner doesn't have.
- A platform scope would be evaluated by `account_has_platform_permission` next to Health ID's own admins. The hosting map rules that out.
- So partner authority lives in `partner.members.member_type`. Its code list is pinned in `partner.role_grants`, which is seeded, immutable, and has no runtime privilege.
- `services/identity-api/test/role-matrix.json` is therefore unaffected. It covers facility roles only; platform roles are outside its columns.

### 2.2 Platform codes and roles (new rows in `auth.permissions`, seeded in the 0044 style)

`auth.admin_change_platform_role` (0064) only grants six roles: platform_super_admin, platform_operations_admin, identity_review_admin, facility_review_admin, security_auditor and support_admin. The legacy `platform_admin` (0006) cannot be granted there, so it gets nothing. The new roles are made grantable by an md5-pinned `CREATE OR REPLACE` of `admin_change_platform_role` in the first EARN file, and the admin-web role picker is updated to list them (L4).

| Code | Grants | Seeded to (Q-O4 A) |
|---|---|---|
| `platform.partner.read` | Read every network, ledger, acceptance and report | platform_super_admin, `partner_admin`, `partner_finance_admin` |
| `platform.partner.manage` | Members (create a master or field agent, set the parent, status and notes), resend invitations, services, categories, commission rules, duplicate review, reassigning or linking leads, agreements, settings | platform_super_admin, `partner_admin` |
| `platform.partner.ledger` | Preview and record transactions, adjustments, payments (and reversals if Q-O5 A), and the one-time import | platform_super_admin, `partner_finance_admin` |

- `support_admin` gets **none** of these codes. Its remit is "principal, membership, and session support", and `platform.partner.read` exposes payouts and partners' personal data. Whether support should get a non-financial subset (member status and invitation state only) is Q-D10.
- Every admin route also requires `platform.admin.access`, as all admin. routes do.

### 2.3 Partner codes (`partner.role_grants`; carried on `request.actor.partner.permissions`)

| Code | Master | Field |
|---|---|---|
| `partner.self.read` / `partner.self.write` (name, phone, state, city, address) | yes | yes |
| `partner.agreement.accept` | yes | yes |
| `partner.lead.read` / `partner.lead.write` (own; for a master, also the team's) | yes | yes |
| `partner.earnings.read` (own commissions, adjustments, payments, allocations) | yes | yes |
| `partner.report.read` | yes | yes |
| `partner.team.read` (direct agents, their leads, their earned totals, their invitation status and whether they have accepted the agreement, and team transactions without notes or recorder; never their payments, rules, commission rows or finance events) | yes | no |
| `partner.team.invite` (create and invite a field agent under self; type and parent are forced) | yes | no |
| `partner.team.write` (agents' name, phone, state, city, address) | yes | no |

The visibility rules of spec §3 are kept:
- `can_access` means the caller's own member, or the direct team for a master. It applies to **leads, members and their events only**.
- `can_view_finance` means the caller's own member only. It applies to commissions, adjustments, payments, allocations, reversals, the finance report kinds and **finance events**. This closes the hub leak in which a master could read in the activity log that their agents had been paid.

Both rules are enforced inside the SECURITY DEFINER functions (§3.3).

### 2.4 Session (identity-api)

1. **Product gate: a separate site product.**
   - Add `SiteProduct = StaffProduct | 'partner'` in `src/auth/product-gate.ts`. It is used **only** by:
     - `PRODUCT_HOSTS` (earn.healthidentitydirectory.com and earn.staging.healthidentitydirectory.com);
     - the refresh-token product segment (`isStaffProduct` in `token.service.ts` accepts the site product);
     - the JWT `product` claim value.
   - `'partner'` stays **out of** `StaffProduct`, `STAFF_PRODUCTS`, `administratorProducts()`, `productsForFacilities()` (Q97) and `facilityAdmittedOnProduct`. Without this, every hospital administrator's session would list `partner`, and `OWN_JOB_PERMISSIONS` and `PRODUCT_PERMISSIONS` would need partner entries.
   - earn. is excluded from SSO. `sso-config.ts` must not treat earn. as a staff client host, even though it appears in `PRODUCT_HOSTS`.
2. **`current-staff-context.service.ts`.** When `resolution.product === 'partner'`, take a partner branch **before** the membership and Q88-2 logic:
   - Call `partner.session_member(account_id)` as `system:auth`. It requires an active `auth.accounts` row.
   - An active member with an active parent chain returns `toActor(..., accountOnly=true)` with `accountOnly: true`, `products: ['partner']`, empty `platformRoles` and `platformPermissions`, and `partner: { memberId, memberType, permissions, agreementAccepted }`.
   - An account with **no member row** gets the same generic 401 every ineligible staff login gets ("Staff account or facility membership is inactive"), so the response reveals nothing (LOGIN-DETAIL-ORACLE). The specific 401 `PARTNER_NOT_ACTIVE` is reserved for an account whose member row exists but is inactive or has an inactive parent chain.
   - One narrow exception is for linking an existing account (§2.5 step 4b). An account with no member row, presenting a valid acceptance cookie for a pending invitation whose email equals the account's email, gets an actor with `partner: { pendingInvitationId, permissions: [] }`. That actor is usable only on the signed-in accept route and the session routes. Q-R4 asks Rahman to confirm this.
   - Facility memberships are ignored on earn., so hospital staff who are also partners use the same login (Q-O11).
   - A platform admin with no member row is refused on earn. with the generic 401. Admins work on admin. (Q-O2).
3. **Guard.**
   - Add a deny-by-default decorator `@PartnerAllowed()` next to `ACCOUNT_ONLY_ALLOWED` in `src/common/decorators.ts`, and `@RequirePartnerPermissions(...codes)`.
   - In `security.guard.ts`, a session carrying `actor.partner` is refused on any handler without `@PartnerAllowed`, and a handler marked `@PartnerAllowed` refuses any non-partner session unless it is also marked for other sessions.
   - `/auth/session`, `/auth/refresh`, `/auth/logout` and `/auth/otp/start|verify|complete` are marked `@PartnerAllowed` explicitly. Otherwise partners would be locked out of their own session routes.
   - The guard spec enumerates every controller to prove the deny.
4. **Audit interceptor.**
   - `audit.interceptor.ts` writes an `api.<action>` row with `actor_type='staff'` and a null facility for every route not marked `@NoAudit`. Both 0064's `audit_actor_facility_ck` and the unnamed 0003 check refuse that row, so every partner request would fail.
   - `partner.controller.ts` and `partner-invitations.controller.ts` are therefore `@NoAudit()`, as `StaffInvitationsSignedInController` and the outreach organiser controllers are. The DB functions write the audit rows (§3.6).
   - Every handler in `partner-admin.controller.ts` carries `@AuditAction('admin.partner.<…>')`. Without it the default action doesn't start with `admin.`, the row becomes `staff` with a null facility, and it is refused.
5. **No change to `session_kind`, the JWT claim shape or token lifetimes** (option (a) from the hosting map). The `product` claim can now carry the value `partner`.
6. **Turnstile and OTP.**
   - Add actions `partner-login`, `partner-reset` and `partner-invitation` to `TurnstileAction`, to `ACTIONS_BY_DEPLOYMENT` for both earn hosts (its spec pins the whole table), to the `LoginDto` action enum, and to the `StartOtpDto` action enum.
   - `otp.controller.ts` (line 36) maps only `staff-reset` and `admin-reset` to audience `staff`. Add `partner-reset` there, or partners would get the patient email.
7. **Patient login.** In `local-auth.provider.ts`, `workforceSql` counts an account as workforce only if it has a role, a staff record or a membership, so a suspended partner-only account would be told "suspended" on the patient route. Add an owner-only `partner.account_is_partner(uuid)` (executable by the auth runtime) to that predicate, and test it.
8. **CORS and environment (CDK, not Terraform).**
   - CORS for every service is derived in `infra/aws/src/hid-regional-stack.ts` (line 748) from `infra/aws/src/config.ts` `browserSubdomains`. Adding `earn` and `earn.staging` there, and to its test, is a CDK change shipped with the stack deploy.
   - This also admits earn. as an origin for ehr, lab and pharmacy. That is accepted: those routes still refuse partner sessions through the guard.
   - The same stack change adds `PARTNER_HUB_ENABLED` to identity-api's task environment and `PARTNER_OPS_EMAIL` to notification-api's.
9. **Feature flag.**
   - `PARTNER_HUB_ENABLED` is added to identity-api's `environment.ts` schema and defaults to false.
   - While it is off, partner routes return 503 `PARTNER_UNAVAILABLE` for everyone **except members with `is_qa=true`**, on the model of `commercial.billing_switched_on`. This lets the production smoke run on the sealed QA tenant before go-live.
   - Admin partner routes are available to holders of the platform codes when the schema is present, so the QA network can be configured.
   - The flag is recorded in the declaration like `COMMERCIAL_BILLING_ENABLED`.

### 2.5 Invitation and onboarding

The flow is modelled on `staff-invitations-public.controller.ts` and `staff-invitations-signed-in.controller.ts`: open, then accept, with no session issued by the public route.

1. **Who invites.**
   - An admin creates a master or field agent (optionally with a parent and a direct-rate rule), or a master creates a field agent.
   - This writes the `partner.members` row (`account_id` null) and a `partner.invitations` row.
   - **identity-api generates the secrets**: a 32-byte link token and an 8-digit code. It stores only their HMACs, computed as staff invitations do (`staff-invitations.service.ts` around lines 208 and 417, `OTP_HMAC_KEY_VERSION`), bound to the invitation email, with the key version. The invitation expires in 24 h and is single use.
   - identity-api calls notification-api `partner-invitation` with the idempotency key `partner-invitation:<invitationId>:<sendCount>`.
2. **The email names no person.** notification-api's S3 rule allows no invitee, no inviter and no free text. It states the role (master or field partner), carries the link `https://earn…/invitation#<invitationId>.<token>` with the secret in the **URL fragment, never the query string**, and the code, for people whose mail client mangles links.
3. **Open.** The SPA reads the fragment and posts it: `POST /api/v1/commercial/partner/invitations/open` with `{invitationId, token}`, or `{email, code}`, plus Turnstile `partner-invitation`.
   - Email+code attempts are limited per invitation and per address (5 failures lock the invitation until it is resent), on the staff-invitation model.
   - The response is the role, the names (shown only to the token holder), `needsPassword`, and `linkRequired` when an HID account already uses that email. It sets the acceptance cookie.
4. **Accept.**
   - a. **New address:** `POST …/invitations/accept` with `{password}` creates an `auth.accounts` row (email verified, password ≥ 12 characters as the hub requires; Identity's policy applies if stricter) and links `members.account_id`. No session is issued.
   - b. **An HID account already uses the email:** opening the link never links it. The person signs in on earn. with their existing password while the acceptance cookie is present (§2.4 step 2 exception), then calls the signed-in route `POST …/invitations/accept-signed-in` (`@AccountOnlyAllowed() @PartnerAllowed()`). It links the account only when the signed-in account's email equals the invitation's.
   - Whether a **patient-only** account (no role, staff record or membership) may become a partner is Q-D9. Until it is answered, patient-only accounts are refused (`ACCOUNT_NOT_ELIGIBLE`) and the invitee is asked to use another address.
5. **Sign in.** The partner signs in on earn. with `POST /auth/login` (`turnstileAction partner-login`), password only, as all staff do today (Q-O3 A). A second factor depends on Q-O3 B. There are no MFA screens or MFA route grants until then.
6. **Agreement.** `GET /commercial/partner/me` returns `agreement.required=true`. The SPA routes to `/agreement`. Every other partner route answers HP428 until `POST …/agreement/acceptances` succeeds (gate rules in §3.3).
7. **Forgot password.** `/auth/otp/start|verify|complete` with purpose `PASSWORD_RESET`, audience `staff` (through the `otp.controller.ts` mapping), and `turnstileAction partner-reset`. notification-api's existing `staff-password-reset-code` and `password-updated` routes send the emails.
8. **Resend.**
   - Allowed while the invitation is not accepted, and only by an admin or the agent's master. It cancels the old invitation and issues a new one with fresh secrets.
   - The abuse guards copy 0115 F in full:
     - at most 3 invitation emails per address in 24 h;
     - per inviter, at most 50 pending invitations and 30 sent in 24 h;
     - sending pauses for an inviter after 10 undeliverable results.

---

## 3. Data model: schema `partner`

### 3.1 Conventions
- **The 0157/0158 patterns, with stated differences:**
  - `create schema partner` owned by the applier, `revoke all … from public`.
  - Every table has ENABLE plus FORCE RLS, with one policy `partner_owner_rows for all using (current_user = <migrator>)`, and `revoke all from public`.
  - A `no_truncate` trigger, plus `append_only` (UPDATE or DELETE refused) or `no_delete` via `platform.reject_mutation()` (md5-pinned). Tables with a partial exception, such as `agreement_versions` where only `is_active` may change, get their own pinned trigger function instead of `reject_mutation()`.
  - No runtime role holds any table privilege. Every read and write goes through SECURITY DEFINER functions with `set search_path = pg_catalog, pg_temp`.
- **Why the policy has no facility key:** partner rows have no facility, so the per-actor scope is applied inside the functions by `partner.caller()`, `partner.visible_members()` and `partner.finance_member()`. RLS is the backstop that keeps a mis-granted runtime role from reading anything. Q-R2 asks Rahman to confirm this shape.
- **Errors** use SQLSTATE class `HP` (HP400, HP403, HP404, HP409, HP412, HP422, HP428), mirroring commercial's `HB`. No HP codes exist today.
- **Money follows HID, not the hub.** Amounts are `*_kobo bigint` (NGN only, ≥ 0 or > 0 as stated), as in 0158 ("money is bigint kobo >= 0") and the API's `cashKobo`.
  - A commission rule's `commission_value` is a `bigint` whose unit follows `commission_type`: **basis points** (0–10000) for `percentage`, **kobo** for `fixed`.
  - A computed percentage commission is `amount_kobo × bp / 10000`, rounded half away from zero to the kobo. This matches the hub's `round(…, 2)` for the same naira amounts.
  - The API returns kobo, the import converts, and the client formats NGN.
- **Dates** use `partner.lagos_day(timestamptz)`, the schema's own copy of `commercial.lagos_day`, so it doesn't depend on Billing.
- **Concurrency:** `row_version bigint` on every mutable table, with If-Match → HP412/HP428 as the demo requests do.
- **Idempotency:** `partner.commands` (key sha256, request sha256, command, resource_id, account_id, created_at), with `command_replay` / `command_record` copied from commercial. This replaces the hub's `request_id` columns.
- **Serialization:** the hub's advisory locks are kept, one for the ledger and configuration and one for leads, renamed to `hashtextextended('hid-partner-ledger',0)` and `('hid-partner-leads',0)` so they cannot collide with other lanes.
- **Foreign keys to shared tables are kept to a minimum**, because creating one takes SHARE ROW EXCLUSIVE on the referenced table:
  - the `*_by_account_id` columns are audit-like and have **no FK**;
  - the only FK to `auth.accounts` is `members.account_id`;
  - the only FKs to `identity.*` are the lead link columns (§3.4).
  - Q-R7 asks whether to drop those too.

### 3.2 Tables
Ids are uuid `gen_random_uuid()`; timestamps are `clock_timestamp()`.

**Directory and agreement**
1. **`partner.settings`** (singleton)
   - Columns: `id boolean pk check (id)`, `organization_name` (default 'Health ID'), `support_email`, `currency` ('NGN' only), `agreement_required boolean default true`, `row_version`, `updated_by_account_id`, `updated_at`.
2. **`partner.members`** (the hub's profiles and aggregators merged into one row)
   - Columns: `id`, `account_id uuid unique null → auth.accounts`, `full_name` (1–200, not blank), `email` (unique, = lower(btrim), 0046's email regex), `phone` (default ''), `member_type` ('master'|'field'; immutable after insert), `parent_member_id → partner.members null`, `state`, `city`, `address`, `notes` (admin only), `status` ('active'|'inactive'), `joined_on date`, `is_qa boolean default false`, `created_by_account_id`, `row_version`, `created_at`, `updated_at`.
   - **Email:** `members.email` is the invitation address only. Once `account_id` is linked, the account's email, which the email-change flow can update, is authoritative everywhere: display, notifications and duplicate checks.
   - CHECK: `parent_member_id is null or (member_type='field' and parent_member_id <> id)`.
   - Trigger `members_hierarchy`, fired only when `parent_member_id`, `member_type` or `status` changes:
     - a parent must be an active master;
     - deactivating a master is refused unless the admin's command reassigns its agents or clears their parent in the same transaction.
     - Ordinary edits never fire it, which fixes defect 11.
   - Index on `parent_member_id`.
3. **`partner.member_parent_history`** (append-only)
   - Columns: `member_id`, `parent_member_id null`, `valid_from date`, `recorded_by_account_id`, `created_at`.
   - Used to find the override beneficiary at the transaction date (Q-O9) and by `validate_rates()`.
4. **`partner.invitations`**
   - Columns: `id`, `member_id`, `email`, `token_hmac`, `code_hmac`, `hmac_key_version`, `status` (pending|accepted|cancelled|expired), `expires_at`, `failed_attempts`, `send_count`, `last_sent_at`, `undeliverable_count`, `created_by_account_id`, `created_by_member_id`, `accepted_account_id`, `accepted_at`, `row_version`.
   - At most one pending invitation per member (partial unique index). Indexes on `created_by_account_id` and `created_by_member_id` support the per-inviter caps.
5. **`partner.role_grants`** (seeded, append-only)
   - Columns: `member_type`, `code`, with the primary key on both. It holds the 8 + 5 rows of §2.3.
6. **`partner.agreement_versions`** (append-only except `is_active`, enforced by its own pinned trigger)
   - Columns: `version text pk` (not blank), `sequence integer unique not null`, `title`, `effective_on date`, `body_markdown`, `body_sha256` (generated, `encode(sha256(convert_to(body_markdown,'UTF8')),'hex')`), `requires_reacceptance boolean`, `is_active`, `published_by_account_id`, `published_at`.
7. **`partner.agreement_acceptances`** (append-only)
   - Columns: `id`, `member_id`, `account_id`, `version → agreement_versions`, `body_sha256` (must equal the version's), `accepted_at`, `member_type_at_acceptance`, `reporting_master_member_id` (the hub's `invited_by`).
   - Unique on (`member_id`, `version`).
   - No IP address or user agent (Q-D7).
8. **`partner.events`** (append-only; the hub's `activity_logs`)
   - Columns: `id`, `actor_kind` ('platform'|'partner'|'system'), `actor_account_id`, `actor_member_id`, `scope_member_id` (null means admin-only, like the hub's null `aggregator_id`), `scope_kind` ('team'|'finance'), `action`, `entity_type`, `entity_id`, `details jsonb`, `created_at`.
   - **Scoping:**
     - `scope_kind='finance'` covers commission, adjustment, payment, allocation and reversal events. They are visible only to `finance_member()`, so a master never sees an agent's finance events.
     - `scope_kind='team'` covers lead and member events, visible through `visible_members()`. Team-visible events carry **no amounts**.
   - `details` holds ids, statuses and (finance scope only) amounts. Never free text, names or contacts.
   - Unlike the hub, it also covers members, invitations, agreements, settings, categories, rule revisions and allocations.
9. **`partner.commands`**: idempotency, as above.

**Leads and catalogue**

10. **`partner.categories`**
    - Columns: `id`, `name` (unique case-insensitive, not blank), `status`, `row_version`.
    - Seeded with the hub's 8 categories.
11. **`partner.services`**
    - Columns: `id`, `name` (unique), `description`, `product_code null` (ehr|laboratory|pharmacy|migrate|outreach|api; lets reports line up with Identity products), `commission_type` (percentage|fixed|null), `default_commission_value bigint null` (bp or kobo, as in §3.1), `status`, `row_version`.
    - The hub's CHECKs, adapted to the integer units: type and value both null or both set; value ≥ 0; ≤ 10000 if percentage.
    - Seeded with the hub's 8 services and **no rates**.
12. **`partner.leads`** (the hub's `facilities`)
    - Columns: `id`, `name`, `name_key` (generated `lower(regexp_replace(name,'[^[:alnum:]]','','g'))`), `category_id`, `contact_person`, `contact_email` (lower/trim, optional), `contact_phone`, `phone_digits` (generated), `state`, `city`, `address`, `member_id not null` (the attributed partner), `onboarding_status` (the hub's 5 values), `notes`, `registered_on date`, `organization_id → identity.organizations null`, `facility_id null`, `organization_application_id → identity.organization_applications null`, `linked_at`, `linked_by_account_id`, `created_by_account_id`, `row_version`, `created_at`, `updated_at`.
    - FK (`facility_id`, `organization_id`) references `identity.facilities(id, organization_id)`, using its existing `unique (id, organization_id)`.
    - Indexes: `member_id`, `registered_on`, `name_key`, `phone_digits`.
    - **Partial unique index on `organization_id` where not null:** one partner attribution per HID organization.
13. **`partner.lead_services`**: (`lead_id`, `service_id`) primary key, the "interested services". Replaced in full on each save, as in the hub.
14. **`partner.lead_status_history`** (append-only): `lead_id`, `from_status`, `to_status`, `changed_by_account_id`, `changed_at`. Any transition is allowed, as in the hub; it is only recorded.
15. **`partner.duplicate_reviews`** (append-only)
    - Columns: `lead_id`, `matched_lead_id`, `reason` (≥ 10 characters), `reviewed_by_account_id`, `created_at`.
    - Replaces the hub's 'duplicate_review' row in `activity_logs`. The reason stays out of `audit.events` (§3.6).

**Commission ledger**

16. **`partner.commission_rules`**
    - Columns: `id`, `member_id`, `service_id`, `commission_type`, `commission_value bigint` (bp or kobo), `rule_scope` (direct|override), `effective_from`, `status`, `created_by_account_id`, `row_version`.
    - Unique on (`member_id`, `service_id`, `rule_scope`, `effective_from`).
    - Only the type, value, effective_from and status can change. An override requires a master.
17. **`partner.commission_rule_revisions`** (append-only)
    - Columns: `rule_id`, `revision`, `before jsonb` (null on create), `after jsonb` (type, value, scope, effective_from, status), `changed_by_account_id`, `created_at`.
    - Written by every rule save, so in-place edits keep a full before/after history.
18. **`partner.transactions`** (append-only)
    - Columns: `id`, `lead_id`, `service_id`, `member_id` (= the lead's member at recording), `description`, `amount_kobo > 0`, `currency 'NGN'`, `transaction_date`, `reference` (globally unique when not null), `notes`, `source` ('manual'|'import'), `preview_sha256`, `recorded_by_account_id`, `created_at`.
    - CHECK: `recorded_by_account_id` and `preview_sha256` are null only when `source='import'`.
19. **`partner.commissions`** (append-only)
    - Columns: `id`, `transaction_id`, `member_id` (beneficiary), `earning_kind`, `commission_type`, `commission_value` (the frozen bp or kobo), `commission_amount_kobo`, `source`, `created_at`.
    - Unique on (`transaction_id`, `member_id`, `earning_kind`).
20. **`partner.commission_adjustments`** (append-only)
    - Columns: `id`, `commission_id`, `amount_kobo` (≠ 0), `reason` (btrim length ≥ 5), `source` ('manual'|'import'), `recorded_by_account_id` (null only for imports), `created_at`.

**Payments**

21. **`partner.payments`** (append-only)
    - Columns: `id`, `member_id`, `amount_kobo > 0`, `payment_date`, `payment_method` (free text, 1–60), `reference` (globally unique when not null), `notes`, `source` ('manual'|'import'), `recorded_by_account_id` (null only for imports), `created_at`.
    - **No bank account or card data** (Q-D2).
22. **`partner.payment_allocations`** (append-only): `payment_id`, `commission_id`, `amount_kobo > 0`, `source`. Unique on (`payment_id`, `commission_id`).
23. *(only if Q-O5 A)* **`partner.payment_reversals`** (append-only)
    - Columns: `payment_id unique`, `reason ≥ 10`, `reversed_by_account_id`, `created_at`.
    - A reversed payment and its allocations count as zero in every derived figure.

**Phase 2 (not in EARN-1)**

24. **`partner.referrals`**: `demo_request_id → identity.demo_requests`, `member_id`, `referral_code`. It needs public-web's `/earn` form to carry a code.

**Derived values, never stored** (spec §2): `earned`, `allocated`, `outstanding`, payment status, and the per-member totals, all in kobo. They are computed in SQL by `partner.commission_balance(id)` and the list functions, so lists can be paged on the server instead of using the hub's 1,000-row snapshot.

### 3.3 Functions
All are SECURITY DEFINER with `search_path = pg_catalog, pg_temp`. Internal helpers are revoked from public. Only the API list is granted, to `hid_identity_runtime` and `hid_schema_test_runtime`.

**Internal**
- `partner.caller(required_code text, allow_without_agreement boolean default false)`:
  - Resolves `platform.current_actor_subject()` to an active account and then to an active member.
  - Raises HP403 `PARTNER_NOT_ALLOWED` when there is no active member, the parent chain is inactive, or the code is missing from `role_grants`.
  - **Agreement gate.** If `settings.agreement_required` is false, it passes. Otherwise:
    - let *R* be the highest `sequence` among active versions that require acceptance, where the first version ever activated always counts as requiring acceptance;
    - the gate passes if the member has accepted any version with `sequence ≥ R`, so a new version with `requires_reacceptance=false` does not lock anyone out;
    - with **no active version**, the gate is closed: HP428 `PARTNER_AGREEMENT_REQUIRED` with `reason NO_ACTIVE_AGREEMENT`.
  - Since v1.0 is seeded inactive (Q-O6), **no partner can use the hub until the owner activates a legally approved version**. Go-live depends on it.
- `partner.admin_caller(code)`: `auth.account_has_platform_permission(platform.current_account_id(), code)`, else HP403.
- `visible_members()`: the caller's own member, plus the direct team for a master. It is used for leads, members and team events.
- `finance_member()`: the caller's own member only. It is used for every finance read, the finance report kinds and finance events.
- `lagos_day`, `audit(...)` (§3.6), `command_replay`, `command_record`.
- `resolve_rate(member, service, date, scope)`: the latest active rule with `effective_from` ≤ date. The service default applies only to direct rules; overrides never fall back.
- `validate_rates()`: the combined-percentage rule (direct + override > 10000 bp is refused) over the dates {today in Lagos} ∪ every rule's `effective_from` ∪ every `member_parent_history.valid_from`.
  - Under Q-O9 A, the pairs are (member, the parent from history at date d), not the current parent.
  - It runs under the ledger lock after every rule, service, parent or status change.
  - A historical master who is now inactive is still checked as a pair. Whether that master still earns the override is Q-O9's second part. Recommended: yes, because the override was earned at that date, and only the **direct** member must be active at recording.
- `override_beneficiary(member, date)`: from `member_parent_history` if Q-O9 A, otherwise the current parent.
- `commission_balance(id)`.
- `normalize_*`.
- `members_hierarchy()` (trigger), the `agreement_versions` mutation trigger, and `record_event(...)`.

**Session and invitation** (called as `system:auth` by identity-api)
- `partner.session_member(account uuid)` returns (member_id, member_type, permissions text[], agreement_accepted boolean, reporting_master_name text). It returns nothing unless the account and the member chain are active.
- `partner.account_is_partner(account uuid)` returns boolean. It is used by the patient login's workforce predicate.
- `partner.invitation_pending_for(invitation uuid, account uuid)`: the pending-invitation check behind §2.4 step 2's exception.
- `partner.invitation_open(id, token_hmac | email, code_hmac)`: counts failed attempts and locks the invitation after 5.
- `partner.invitation_accept(invitation, account_id)`.
- `partner.invitation_issue(member, created_by…, token_hmac, code_hmac, key_version)`: identity-api generates the secrets and passes only their HMACs. It enforces the 0115 F caps.

**Partner API** (each calls `caller(code)` first)
- `me()`, `agreement_current()` and `agreement_accept(version, body_sha256)`. The last two are `allow_without_agreement`.
- `overview()`.
- `members_list(filters, page)` returns `invitationStatus` and `agreementAccepted` per agent for a master. `member_get(id)`, `member_invite(jsonb, key, sha)`, `member_update(id, jsonb, version)`, `invitation_resend(member)`.
- `leads_list(filters, page)`, `lead_get(id)`, `lead_create(jsonb, services uuid[], key, sha)`, `lead_update(id, jsonb, services, version)`.
  - These keep the duplicate rule exactly: the same `name_key`, AND (the same `phone_digits` OR the same lower email), checked across all networks. A match raises HP409 `POTENTIAL_DUPLICATE` without disclosing the other lead.
  - New: the same check also runs against the normalised `identity.facilities.name`. A match only adds a hint for the admin; the partner is never told.
- `services_list()`, `categories_list()`.
- `earnings_list(filters, page)`: `finance_member()` only.
- `transactions_list(filters, page)`: own, team and override-backed rows, as the hub's RLS allowed. It **never returns `notes` or `recorded_by`**.
- `payments_list(filters, page)`, `payment_get(id)`: `finance_member()` only.
- `team_performance()`: `total_paid` is null unless the row is the caller's own.
- `activity_list(page)`: team-scope events through `visible_members()`, and finance-scope events through `finance_member()`.
- `report(kind, filters)`: the Commission earnings, Recorded payments and Outstanding balances kinds apply `finance_member()` on the server. The hub filtered only Outstanding balances, and only on the client. The other kinds apply `visible_members()`.

**Admin API** (each calls `admin_caller(code)` first)
- `admin_overview()`: network-wide counts, 6-month registrations and aggregator performance, as on the hub's admin Overview.
- `admin_members_*` (create with type and parent; update parent, status and notes), `admin_invitation_resend`. Parent and status changes write `member_parent_history` and call `validate_rates()` under the ledger lock, as the hub's `save_aggregator` does.
- `admin_services_save`, `admin_categories_save` and `admin_rules_save`. All end with `validate_rates()`, and rule saves write `commission_rule_revisions`.
- `admin_leads_*`: create with `duplicate_reason`, reassign, and link to an organization, facility or application.
- `admin_preview(lead, service, amount_kobo, date)` returns rows plus `preview_sha256` (sha256 of the canonical JSON of the rows ordered by kind). It refuses, as the hub's `record_transaction` does:
  - when the service is not one of the lead's interested services or is inactive (HP422 `SERVICE_NOT_ON_LEAD`);
  - when the lead's direct member is inactive (HP422 `MEMBER_INACTIVE`).
- `admin_record_transaction(jsonb, expected_sha256, key, sha)`: repeats both checks. The sha is **required**; a mismatch raises HP409 `PREVIEW_STALE`.
- `admin_adjust(commission, amount_kobo, reason, key, sha)`: the balance may not fall below the amount already allocated.
- `admin_record_payment(jsonb, commission_ids uuid[] null, key, sha)`: FIFO by `commissions.created_at, id`, or the selected entries. "Exceeds outstanding" is HP422.
- `admin_reverse_payment` (if Q-O5 A).
- `admin_agreement_publish(version, title, effective_on, body_markdown, requires_reacceptance)`, `admin_agreement_activate`.
- `admin_acceptances_list`, `admin_settings_get` / `put`, `admin_report(kind, filters)`, `admin_events_list`.
- `admin_import(jsonb)`: refused once any non-QA member exists (§8).

### 3.4 Linking to identity facilities (no duplication)
- `partner.leads` stays a CRM record. It never creates organizations or facilities.
- When a lead becomes an HID customer, an admin links it:
  - normally through the `identity.organization_applications` row (0046) once it is approved, which carries `organization_id` and `facility_id`;
  - or straight to an existing organization or facility.
- The partial unique index stops two partners claiming one organization. Reassignment is an admin command, recorded as an event.
- Reports gain "Linked to HID customer: yes/no". The lead's onboarding status is still set by people, as in the hub (no automatic "Onboarded").
- **Phase-2 option:** set `onboarding_status='Onboarded'` automatically when the linked application reaches `approved`. That needs a trigger on `identity.organization_applications`, so it is left out of EARN-1 to avoid touching Identity's tables.

### 3.5 Billing (commercial.*)
- There is no foreign key or function call in either direction.
- `commercial.*` is facility-to-patient billing keyed on `facility_id` with `facility_owner_rows`.
- Partner commissions come from Health ID's sales to facilities, which HID doesn't invoice yet, so transactions stay admin-recorded.
- The schemas share only patterns: kobo money, `lagos_day`, commands, and `next_number` if statement numbers are ever wanted.

### 3.6 Audit
- **`partner.events`** is the domain log the UI shows, scoped as §3.2 describes.
- **`audit.events`** gets one row per command and refusal, written by `partner.audit(action, outcome, resource_type, resource_id, details)`:
  - **Admin commands:** `actor_type='platform'` with actions `admin.partner.member.create`, `…rule.save`, `…transaction.record`, `…payment.record`, `…adjustment.record`, `…agreement.publish` and so on. 0064's `audit_platform_scope_ck` accepts them as they are: facility, membership, organization and patient are all null, and the purpose is healthcare-operations. The API layer's own rows come from the `@AuditAction('admin.partner.…')` handlers.
  - **Partner commands (recommended, Q-R1 B):** `actor_type='system'` rows with `actor_subject` null (required by the 0003 check), `actor_account_id` set to the acting account, `details.partner_member_id`, and actions `partner.*`. This needs no constraint change and no lock on `audit.events`, and the row still names the account.
  - The partner controllers are `@NoAudit` (§2.4 step 4), so the interceptor writes no `staff` rows that the 0003 and 0064 checks would refuse.
- **Alternative (Q-R1 A):** add `actor_type 'partner'`:
  - replace `audit_actor_type_ck` and `audit_actor_facility_ck`, and add `audit_partner_scope_ck`: `actor_type <> 'partner' or (actor_account_id and actor_subject not null; facility, membership, organization and patient null; action like 'partner.%' or 'api.partner.%')`;
  - teach the interceptor's `actorType()` to return `'partner'`;
  - add an authorisation trigger like `audit.authorize_platform_event`;
  - pin all three current definitions by md5: `d630642d…`, `d74856f4…` (`audit_actor_facility_ck`) and `bc5f6106…`;
  - **split the change across two releases**, because the runner applies each file as one transaction, so VALIDATE in the same file would scan the unpartitioned `audit.events` while still holding ACCESS EXCLUSIVE. Add NOT VALID in one file and release; VALIDATE later in a file of its own under SHARE UPDATE EXCLUSIVE;
  - re-run the 0103/0107 mechanics suites.
- **What goes in details:** ids, amounts, statuses and outcomes only. Never names, contacts, references or reason text (the commercial.audit rule).

### 3.7 Grants
- `services/ehr-api/database/runtime-grants.sql` gets a partner block: `grant usage on schema partner to hid_identity_runtime, hid_schema_test_runtime;` and `grant execute on function partner.<each API function>(<args>) to …;`. It is mirrored by an in-file `do $grants$` in each EARN file, run only if each role exists.
- No table grants.
- **The block is unguarded, like the billing and ED blocks** (recommended, Q-R5 A). The runbook's rule applies: finish the migrations before any role bootstrap.
- `services/ehr-api/database/tests/runtime-roles.integration.sql` gets a block that fails when a partner grant is missing or extra. Release I showed that a stale grants file silently strips EXECUTE, so the block lists every signature.

---

## 4. Migration plan

**Numbering**
- Production's last applied migration is 0164 (release I).
- #258 is the authority. The HANDOFF.md ranges are stale.
- **Proposal:** register EARN-1 on #258 as five files (six if Q-R1 A) that **take the next free numbers at integration**. They are labelled E1–E5 below.
- No function body names its own number, so the md5s survive renumbering.
- Do tags use neutral names (`$earn1a$` and so on), not numbers. 0163 and 0164 still carry `$ed0168$`, which is the trap to avoid.

| Label | File | Contents | Locks (NOWAIT, 50×100 ms, then 55P03 "… busy; nothing applied") |
|---|---|---|---|
| E1 | `NNNN_partner_codes_and_schema.sql` | `create schema partner`. The 3 `platform.partner.*` codes. New roles `partner_admin` and `partner_finance_admin` (or one role under Q-O4 B). Role rows: platform_super_admin 3, partner_admin 2, partner_finance_admin 2. An md5-pinned `CREATE OR REPLACE` of `auth.admin_change_platform_role` admitting the new roles. Audit `auth.permission.add`, `auth.role.add`, `auth.role-permission.add` as the system actor (correlation `earn1-partner-codes`, source `hid-earn1`). | SHARE ROW EXCLUSIVE on `auth.roles`, `auth.permissions`, `auth.role_permissions`; ROW EXCLUSIVE on `audit.events` |
| E2 | `NNNN_partner_members_and_agreements.sql` | settings, members, member_parent_history, invitations, role_grants (13 rows), agreement_versions (v1.0 seeded with the hub's text and placeholders, `is_active=false` until the owner signs off the legal text, Q-O6), acceptances, events, commands. Helpers, session (including `account_is_partner`), invitation, member and agreement functions. Grants. | **SHARE ROW EXCLUSIVE NOWAIT on `auth.accounts`** for the `members.account_id` FK. This blocks every account write, logins' writes included, for the file's transaction, so the file is kept short and released in a quiet window. ROW EXCLUSIVE on `audit.events`. |
| E3 | `NNNN_partner_leads_and_catalogue.sql` | categories (8), services (8, no rates), leads, lead_services, lead_status_history, duplicate_reviews. Lead, service and category functions. | **SHARE ROW EXCLUSIVE NOWAIT on `identity.organizations`, `identity.facilities`, `identity.organization_applications`** for the link FKs, as 0158 line 149 does for its FKs (Q-R7) |
| E4 | `NNNN_partner_commission_ledger.sql` | commission_rules, commission_rule_revisions, transactions, commissions, adjustments. resolve_rate, validate_rates, preview, record, adjust, the earnings and transaction lists, team_performance, admin_overview. | none outside `partner` |
| E5 | `NNNN_partner_payments_and_reports.sql` | payments, allocations, reversals (if Q-O5 A). Payment, report, activity, settings and import functions. **Sealed QA step** (the 0157 B8 pattern, only where 0123's QA tenant exists): two fictional partner logins, master and field (Q-O10), `pending_reset`, no password, `is_qa=true`. | ROW EXCLUSIVE on `auth.accounts` and `identity.sealed_qa_members` (QA step only, taken on every database as 0157 does) |
| (E6, only if Q-R1 A) | `NNNN_audit_partner_actor.sql`, then a later `NNNN_audit_partner_actor_validate.sql` in a following release | NOT VALID constraints, the trigger and `actorType()` support; VALIDATE in its own later file | ACCESS EXCLUSIVE on `audit.events` for the drop and add only (milliseconds, quiet window); SHARE UPDATE EXCLUSIVE for the separate VALIDATE |

**Each file's house style** (copy 0157 and 0163):
- a long header covering the decisions, WHAT IT DOES as B1…, locks, the behaviour of old and new services, and the undo;
- a single `do $tag$` block;
- precondition markers only for objects it uses: 0002 `auth.accounts` and `identity.organizations` / `facilities`, 0027 platform roles, 0044's insert pattern, 0046 applications, 0064's `admin_change_platform_role` and audit constraints by md5, `platform.reject_mutation()` by md5, plus the earlier EARN files;
- `"NNNN: already applied"` and `"… not in the reviewed state"`;
- post-checks: an md5 of the seeded rows, a row-by-row comparison of the role and code table, and the function ACLs.

**Bookkeeping per file:**
- a `scripts/verify-migration-ledger.mjs` `acceptedMigrations` entry;
- `release/config/components.json` `migration.{first,last,count,files[]}`;
- `config/production-schema-compatibility.json` `files` (exactly the changed `database/` paths other than tests, plus `runtime-grants.sql`);
- `docs/rollback/NNNN_*.md`: the undo is to drop schema partner, remove the codes and roles, and restore the pinned `admin_change_platform_role`. This is safe only before any real data exists;
- the `INTERFACE_CONTRACT.md` section "EARN-1";
- `docs/PARTNER_HUB_CONTRACT.md`, like `HEALTH_ID_DEMO_CONTRACT.md`.

**Old and new services**
- Old services never read partner objects.
- A new identity-api on a schema without these files answers 503 `PARTNER_UNAVAILABLE`. It checks `to_regprocedure('partner.session_member(uuid)')` once at startup, and per request while the flag is on or a QA member is signing in.

**Fallback declarations** (per `docs/MIGRATION_RUNBOOK.md`, around line 437)
- The runner commits one transaction per file, so a release can stop after any file.
- Each EARN file is complete on its own. Routes stay off by flag, and the 503 check covers missing later files.
- A stop-point declaration names **the files that remain pending at that stop, plus the grants file**. The controller compares it with production's pending set (`UNREVIEWED_PENDING_MIGRATIONS`).
- The owner pre-signs declarations for the stop points after E1, E2 and E4.
- Following release I, there is no role bootstrap at a stop point. The unguarded grants block is applied once every file is in. If Rahman prefers the guarded form (Q-R5 B), the runtime-roles partner block must check the expected grants per stop point.

**Evidence before signing** (as the declaration expects):
- a fresh build and the existing-schema upgrade;
- `db:plan`, `db:dry-run`, apply, then plan showing 0 pending;
- `db:bootstrap` with the new grants after the last file;
- every suite;
- `scripts/tuf-staging-migration-rehearsal.mjs` with `HID_REHEARSAL_LIVE_TREE` and `HID_REHEARSAL_LIVE_POINTS`;
- `verify-migration-ledger`, `npm --prefix release test`, `scripts/tests`, and the backend-build tests;
- if Q-R1 A: the 0103/0107 mechanics suites.

Then Rahman's final `check:db` (it runs outside this branch). Then the owner's verbatim signature naming each file and sha256 and the grants sha. The coordinator sets `reviewed_by`.

---

## 5. API (identity-api `src/partner/`; flag `PARTNER_HUB_ENABLED`)

**Module layout** (modelled on `src/commercial/`), registered in `src/app.module.ts`:
- `partner.module.ts`
- `partner-invitations.controller.ts` (public routes, plus the signed-in accept route; `@NoAudit`)
- `partner.controller.ts` (signed in; `@NoAudit`)
- `partner-admin.controller.ts` (`@AuditAction('admin.partner.…')` on every handler)
- `partner.service.ts`, `partner-admin.service.ts`
- `partner-invitation-secrets.ts` (token and code generation, HMAC with `OTP_HMAC_KEY_VERSION`)
- `partner-session.ts` (used by current-staff-context)
- `dto/*.dto.ts`
- `partner-notifications.ts` (client methods)
- specs

**Conventions:**
- Every write needs CSRF and an `Idempotency-Key` (`requireIdempotencyKey`). Updates need If-Match `row_version` (428 or 412).
- Partner routes use `accountOnlyContext(request)` (no facility; purpose healthcare-operations).
- Admin routes use `withPlatformTransaction`.
- Errors are problem+json, mapping HPxxx to HTTP: HP403→403, HP404→404, HP409→409, HP412→412, HP422→422, HP428→428.
- **Money fields are integer kobo** (`amountKobo`, `earnedKobo`, `outstandingKobo` …). A rate is `{commissionType, commissionValue}`, where the value is basis points for a percentage and kobo for a fixed rate.
- `POST /admin/partners/imports` gets a route-specific JSON body limit (as `/identity/me/photo` has), because the import exceeds the global 256 KB limit in `main.ts` (line 31).

**Path choice.** The recommendation (Q-O1 A) needs **no gateway change**:
- partner routes go under `/api/v1/commercial/partner/…`. Gateway lines 86–87 send them to identity-api, and none of the billing `^~` prefixes on lines 78–84 match `commercial/partner`;
- admin routes go under `/api/v1/admin/partners/…` (lines 75–76).

### 5.1 Invitations: `@Controller('commercial/partner/invitations') @NoAudit()`
The origin is checked against `CORS_ORIGINS`.

| Method / path | Access | Body | Response |
|---|---|---|---|
| POST `/api/v1/commercial/partner/invitations/open` | `@Public()` | `{invitationId, token}` (from the URL fragment) or `{email, code}`, `turnstileToken`, `turnstileAction:'partner-invitation'` | 200 `{memberName, memberType, inviterName, needsPassword, linkRequired}` plus the acceptance cookie. Otherwise 404 `INVITATION_NOT_FOUND`, 410 `INVITATION_EXPIRED`, 409 `INVITATION_USED` or 429 `INVITATION_LOCKED`. There is no enumeration: email and code mismatches answer 404 and count as an attempt. |
| POST `…/invitations/accept` | `@Public()`, new address only | `{password}` plus the cookie | 200 `{accepted:true}`. The cookie is cleared and no session is issued. 409 `LINK_REQUIRED` if an account already uses the email. |
| POST `…/invitations/accept-signed-in` | `@AccountOnlyAllowed() @PartnerAllowed()` (pending-invitation actor or an existing partner) | `{}` plus the cookie | 200 `{accepted:true}` when the signed-in account's email equals the invitation's. 403 `ACCOUNT_NOT_ELIGIBLE` for a patient-only account (until Q-D9). |

Sign-in and recovery reuse the existing routes, `/api/v1/auth/login`, `/auth/session`, `/auth/refresh`, `/auth/logout` and `/auth/otp/start|verify|complete`, with the partner Turnstile actions. They are marked `@PartnerAllowed`. No MFA routes are used unless Q-O3 B is chosen.

### 5.2 Partner: `@Controller('commercial/partner') @FacilityOptional() @AccountOnlyAllowed() @PartnerAllowed() @NoAudit()`

| Method / path | Permission | Request → response |
|---|---|---|
| GET `/me` | (any partner; works without the agreement) | `{member:{id,fullName,email,phone,type,state,city,address,joinedOn}, reportingMaster:{name}\|null, permissions[], agreement:{required, currentVersion, acceptedVersion, reason?}}`. `email` is the account's email. |
| GET `/agreement` | (no agreement needed) | `{version, title, effectiveOn, bodyMarkdown, bodySha256}`, or 404 `NO_ACTIVE_AGREEMENT` |
| POST `/agreement/acceptances` | `partner.agreement.accept` | `{version, bodySha256}` → 201 `{acceptanceId, acceptedAt}`. After commit, the notification `partner-agreement-accepted` goes out best-effort (§5.4) with the idempotency key `partner-agreement:<acceptanceId>:<recipient>`. |
| GET `/overview` | `partner.self.read` | counts, conversion, a 6-month series, an earnings summary in kobo (direct, override, outstanding; own only), recent activity (8, scoped) |
| GET `/members?status&page` | self.read (+ team.read) | paged members: name, email, phone, type, status, joined, facilities, onboarded, earnedKobo, **invitationStatus, agreementAccepted** |
| GET `/members/:id` | self.read or team.read | the member, with finance only when it is the caller's own |
| POST `/members` | `partner.team.invite` | `{fullName,email,phone,state,city,address}` → 201 `{id, invitationSent}`. The type is forced to field and the parent to self. |
| PATCH `/members/:id` | `partner.self.write` (self) / `partner.team.write` (agent) | name, phone, state, city, address; If-Match |
| POST `/members/:id/invitation` | `partner.team.invite` | resend → 202 `{sent}`, 409 `ALREADY_ACCEPTED`, or 429 `INVITE_LIMIT` |
| GET `/leads?status&category&service&member&from&to&q&page` | `partner.lead.read` | paged leads |
| GET `/leads/:id` | `partner.lead.read` | the lead, its services, status history, the commissions the caller may see (own only), and team-scope activity |
| POST `/leads` | `partner.lead.write` | `{name,categoryId,contactPerson,contactEmail?,contactPhone,state,city,address?,memberId?,onboardingStatus?,registeredOn,notes?,serviceIds[]}` → 201 `{id}`, or 409 `POTENTIAL_DUPLICATE` |
| PATCH `/leads/:id` | `partner.lead.write` | the same fields (memberId is fixed for partners); If-Match |
| GET `/services`, `/categories` | `partner.self.read` | active lists |
| GET `/earnings?kind&status&from&to&page` | `partner.earnings.read` | own commissions: transaction date, facility, service, kind, rate, original, adjustments, earned, allocated, outstanding (kobo), status |
| GET `/transactions?page` | `partner.lead.read` | own, team and override-backed transactions (date, facility, description, amountKobo, reference). Never notes or recorder. |
| GET `/payments?page`, `/payments/:id` | `partner.earnings.read` | own payments plus allocations |
| GET `/team-performance` | `partner.team.read` or self.read | rows; `totalPaidKobo` is null for others |
| GET `/activity?page` | `partner.self.read` | scoped events (team scope without amounts; finance scope own only) |
| GET `/reports/:kind?…filters` | `partner.report.read` | JSON rows for the 7 report kinds, with the finance kinds own only. CSV is built client-side with the hub's escaping. |

### 5.3 Admin: `@Controller('admin/partners') @FacilityOptional() @RequirePermissions(...)`
Every handler has `@AuditAction('admin.partner.<resource>.<verb>')`.

| Method / path | Permission |
|---|---|
| GET `/overview` (network-wide statistics, 6-month registrations, aggregator performance) | read |
| GET `/members`, `/members/:id`; POST `/members` (type, parent, optional `{serviceId, directPercentBasisPoints}` rule); PATCH `/members/:id` (adds parent, status, notes; re-validates rates); POST `/members/:id/invitation` | read / manage |
| GET, POST `/services`; PATCH `/services/:id`. GET, POST `/categories`; PATCH `/categories/:id` | read / manage |
| GET, POST `/commission-rules`; PATCH `/commission-rules/:id`; GET `/commission-rules/:id/revisions` | read / manage |
| GET `/leads`, `/leads/:id`; POST `/leads` (`duplicateReviewReason?` ≥ 10); PATCH `/leads/:id` (reassign); PUT `/leads/:id/customer-link` `{organizationId, facilityId?, applicationId?}` / DELETE (unlink, event-recorded) | read / manage |
| POST `/commission-previews` `{leadId, serviceId, amountKobo, transactionDate}` → `{rows[], previewSha256}` | ledger |
| GET `/transactions`, `/commissions`; POST `/transactions` `{…, expectedPreviewSha256}` (required) | read / ledger |
| POST `/commissions/:id/adjustments` `{amountKobo, reason}` | ledger |
| GET `/payments`, `/payments/:id`; POST `/payments` `{memberId, amountKobo, paymentDate, method, reference?, notes?, commissionIds?}`; POST `/payments/:id/reversal` (Q-O5 A) | read / ledger |
| GET `/agreements`; POST `/agreements` (publish); POST `/agreements/:version/activate`; GET `/acceptances` | read / manage |
| GET, PUT `/settings`; GET `/activity`; GET `/reports/:kind` | read / manage |
| POST `/imports` (one-time, §8; route-specific body limit) | ledger + manage |

### 5.4 Emails (notification-api; only identity-api may call, through `WorkloadAuthService`)
Each route is copied from `appointment-notice`:
- a DTO in `dto/`;
- a fixed template in `src/providers/partner-emails.ts` using `email-layout.ts`;
- a controller route `@Post(...) @HttpCode(202)` with an idempotency key, `validateRecipient` and an optional plan;
- a service method;
- an identity client method in `notification-otp.client.ts`, extending its path union.

| Route | Recipient | Content (no amounts, no names, no third-party contacts, no free text) |
|---|---|---|
| POST `/api/v1/notifications/partner-invitation` | invitee | the role (master or field partner), the link with the secret in the fragment (earn origin), the code, the 24 h validity, a single-use statement, the agreement notice |
| POST `/api/v1/notifications/partner-agreement-accepted` | the partner | a receipt: agreement title and version, effective date, `bodySha256`, acceptance id, and accepted-at in Africa/Lagos, so the partner keeps evidence |
| (same call, second delivery) | `PARTNER_OPS_EMAIL` | the acceptance id, member id, version and accepted-at, plus an admin-console link. No name, email or reporting master. |
| POST `/api/v1/notifications/partner-payment-recorded` (optional, Q-D6) | the partner | "A payment was recorded on your Partner Hub account. Sign in to see it." |

- Add `partner` to `StaffSite` and `STAFF_SITE_ORIGINS` (production `https://earn.healthidentitydirectory.com`, staging `https://earn.staging.healthidentitydirectory.com`) in `src/providers/provider.types.ts`.
- `PARTNER_OPS_EMAIL` is set in notification-api's CDK task environment (§2.4 step 8).
- Reset codes use the existing `staff-password-reset-code` and `password-updated`.
- An older notification-api answers 404, which Identity records as a failure. The invitation then shows "invitation not sent; resend", because the invitation row stays pending.

---

## 6. Gateway and VEX
- **Option A (recommended): no gateway change.**
  - Use `/api/v1/commercial/partner/*` and `/api/v1/admin/partners/*`. Both reach identity-api today (verified in review).
  - `gateway/nginx.conf.template` (sha c7278db2…), `security/gateway-runtime.vex.json`, `scripts/verify-container-platform.mjs` and the backend-build tests stay untouched, and the gateway image is not in the release's rebuild matrix.
- **Option B:** a dedicated `/api/v1/partner` path.
  - Add `location = /api/v1/partner` and `location ^~ /api/v1/partner/` (proxied to `$hid_identity_upstream`) after line 76 and before the `location ^~ /api/` catch-all.
  - Any byte change makes `scripts/production-backend-build.mjs assertGatewayVex` throw "Gateway changed since its OpenVEX was reviewed".
  - The VEX `hid_bound_files` must be re-bound to the new sha256 under a new owner Q (precedents Q291 A and Q300 A). `production-backend-build.test.mjs`, `staging-backend-build.test.mjs` and the route→upstream assertions in `verify-container-platform.mjs` (around line 234) need updating, and the gateway image is rebuilt and goes through grype with the VEX again.
  - The VEX also expires on **2026-12-12** (`hid_expires_at`, last extended under Q296 A), so it will be re-reviewed within days whatever happens. Take option B only if it can be bundled into that renewal.
- The health Worker proxies all of `/api/v1/*` to `API_ORIGIN`, so neither option changes the Worker's proxy.

---

## 7. Frontend

### 7.1 Packaging (Q-O13)
`scripts/build-staging.py` always builds `@hid/patient-web`, and `check-launch-build.mjs` checks only `apps/patient-web/dist`. Every staff app, admin-web included, is a host mode of patient-web.

- **A (recommended): partner as a host mode of patient-web.**
  - New code goes in `apps/patient-web/src/partner/`, selected by the earn host, the same way admin is.
  - It reuses the staff sign-in, recovery (WorkEmailRecovery and recoveryApi), Turnstile, CodeBoxes and AuthLayout without copying. There are no MFA screens.
  - The build, launch check, boundaries check, npm audit gate and ci.yml build step already cover it. HidApp `partner-web` is still a distinct boundary entry with `handlesPhi:false`.
  - It adds `@tanstack/react-query` and recharts only if patient-web doesn't already use them, under the npm audit gate.
- **B: a separate `apps/partner-web` workspace** (`@hid/partner-web`).
  - It must extend `check-launch-build.mjs`, `check-boundaries`, the npm audit gate, the ci.yml "Build applications" step and `build-staging.py` (`elif app == 'partner': npm run build --workspace @hid/partner-web -- --outDir ../../build/<env>/partner/assets`), plus a root `build:partner-web` script.
  - It copies the staff auth screens until a `packages/staff-auth` refactor lands.

In either case:
```
partner (host mode or app)
  session.tsx        replaces the hub's lib/auth.tsx: GET /me, the agreement redirect, the generic and not-active screens
  auth/              SignIn, Recovery (staff recovery, action partner-reset), InvitationOpen (reads #id.token), InvitationAccept
                     (set password >= 12), InvitationLink (sign in with existing account, then accept-signed-in)
  pages/             Overview, Team, MemberDetails, Facilities, FacilityDetails, Earnings, Payments, Reports, Profile, Agreement, NotFound
  components/        Table with search, 12/page, CSV; Modal(<dialog>); Editor (double-submit lock); StatCard; charts
packages/partner-domain/  money (kobo in, en-NG NGN out), statuses, balances, CSV (BOM, CRLF, quoting, = + @ - TAB CR guard)
                          - shared with the admin console
```
The API client is `createApiClient({clientId:'partner-web', sessionMode:'cookie'})` → `createRegisteredBrowserClient(transport,'partner-web')`. Vite settings follow the host app: envPrefix `VITE_HID_`, publicEnvironmentGuard, `sourcemap:false`, the `/api/v1` dev proxy, and the earn hosts in allowedHosts.

### 7.2 Pages mapped from the original

| Partner Hub (src/pages) | partner-web route | Notes |
|---|---|---|
| Auth.tsx (login, OTP, forgot, callback) | `/sign-in`, `/recover`, `/invitation` | password only (Q-O3 A); recovery by code; no magic link; the invitation secret is read from the fragment |
| Agreement.tsx | `/agreement` | renders `bodyMarkdown` (sanitised markdown) and sends `bodySha256`; declining signs out; "no active agreement yet" state |
| Overview.tsx | `/` | server `/overview`; banner and quick actions without the admin items |
| Operations: Aggregators / My team | `/team`, `/team/:id` (master only) | invite agent, edit, resend invitation; shows each agent's invitation and agreement state |
| Operations: Facilities | `/facilities`, `/facilities/:id` | still called "facilities" on screen, `leads` in the API; stepper; duplicate message |
| Finance: Commissions / Earnings | `/earnings` | EarningsTable; the rules tab is admin-only |
| Finance: Payments / Payment history | `/payments` | allocation details modal |
| Reports.tsx | `/reports` | the 7 report kinds, server rows, client CSV |
| Settings / My profile | `/profile` | own member editor |
| Admin Overview, Services, Aggregators (admin), rules, TransactionEditor, PaymentEditor, Adjust, org settings, categories | **admin console** `apps/patient-web/src/admin/partners/*` (HidApp `admin-web`, Q-O2 A) | registry entries under service `admin`, so no boundary change for admin-web. The admin role picker gains `partner_admin` and `partner_finance_admin`. |

### 7.3 Contracts (`packages/contracts`)
- **`registry.ts`:**
  - add `'partners'` to `HidService`;
  - `proposed(r('partners.me','partners','/api/v1/commercial/partner/me',G,false))` and the same for every §5.2 route. The two public invitation routes are `P,true`, and the signed-in accept route is `P,false`;
  - `proposed(r('admin.partnerMembers','admin','/api/v1/admin/partners/members',G,false,one('GET','platform.partner.read')))` and the same for every §5.3 route, including `admin.partnerOverview`;
  - each entry flips from `proposed()` to verified when hid-system serves it.
- **`boundaries.ts`:**
  - `HidApp` gains `'partner-web'` with `{purpose:'Health ID partners (aggregators): their facilities, team, earnings and payment history.', services:['auth','partners'], handlesPhi:false}`;
  - `APP_ROUTE_GRANTS['partner-web'].auth` = staffLogin, session, refresh, logout, otpStart, otpVerify, otpComplete. **No `staffMfa*` grants**: those registry entries describe `main`'s hid-system#71, not production;
  - admin-web is unchanged (service `admin`).
- Update `__tests__/boundaries.test.ts` and `packages/api/src/services.ts`.

### 7.4 Host, build and deploy (health)
- **Hosts:** `hosts.partner` in `config/production.json` and `config/staging.json`, placed before `web`. `scripts/staging_release.py` `HOSTS` / `PRODUCTION_HOSTS` gains it, and the "eight" wording becomes nine. Partner stays out of `SUPPORT_CHAT_APPS`.
- **Build:** under Q-O13 A, the partner site is built from `@hid/patient-web` as the admin site is. Under B, see §7.1.
- **Worker:** `infra/cloudflare/src/frontend-worker.mjs` gets `DEPLOYMENT_PROFILES.{staging,production}.hosts.partner` and `PERMISSIONS_BY_APP.partner = 'camera=(), microphone=(), geolocation=()'`. It is not in `PRODUCT_LANDING_PAGES` or `LANDING_APPS`, so `/` serves the SPA, as admin does.
- **Release scripts:** `prepare-staging-workers.py` and `deploy-production-workers.py` need comments only, plus `REQUIRED_BACKEND_SERVICES` if one is listed for identity.
- **public-web:** a plain "Partner sign-in" link to `https://earn.healthidentitydirectory.com` on `/earn`. `partner` is **not** added to `PRODUCT_SITE_SUBDOMAINS` or `productSiteHref`, because that map drives the `/products/<slug>` redirects.
- **Tests:** `frontend-worker.test.mjs`, `production-hosts.test.mjs`, `test_staging_release.py`, `test_production_release.py`, `test_production_deployment_workers.py`.
- **Owner actions** (hosting map §"What the owner must do"):
  - create `hid-partner-production` and `hid-partner-staging` with custom domains (no hand-made DNS; nothing may point earn. at Vercel);
  - `ORIGIN_AUTH_TOKEN` with the same secret version as the other eight;
  - a `frontend-bootstrap-<24hex>` receipt so the S3 index lists nine apps. Without it the deploy fails with `BOOTSTRAPPED_WORKER_INDEX_REQUIRED`, and rolling back to a pre-partner release is then refused;
  - add the host to the staging infrastructure publisher;
  - confirm the Cloudflare token scope;
  - add both earn hosts to Turnstile site key `0x4AAAAAAE_uqBcWRLakgoCm`.
- **Not an owner Terraform action:** CORS, `PARTNER_HUB_ENABLED` and `PARTNER_OPS_EMAIL` are CDK changes in `infra/aws` (§2.4 step 8), deployed with the stack.

---

## 8. Data migration and switch-over

**Today, independent of EARN-1 (owner):** disable public sign-up in Supabase Auth for vkrvnwaaxvgxkheuhztw. `docs/VERIFICATION.md` records it as enabled, so anyone can currently create an account on the hub.

**Step 0 (mandatory before Q-O8 is answered): find out what exists (owner, read-only).**
- In the Supabase SQL editor, run `select count(*)` on profiles, aggregators, facilities, transactions, commissions, payments, payment_allocations, commission_adjustments and agreement_acceptances. Also check `auth.users` for real invitees.
- **Assume real data exists.** The recovered `src/lib/api.ts` error text says "your last 2 masters were already invited at 201", and the bundle came from a Vercel production deployment. The plan below is the default. Only zero counts, or test rows confirmed by the owner, allow skipping the import (Q-O8 A).

**Import and switch-over:**
1. **Freeze.** Announce it on Vercel, then make the hub read-only by revoking EXECUTE on the write RPCs from `authenticated`, or by turning off sign-in. Vercel stays up for reading until cut-over completes.
2. **Export.** The owner exports each table as CSV through the dashboard. The files are encrypted at rest, kept out of git and deleted after reconciliation (Q-D4).
3. **Transform** with a reviewed script, `services/identity-api/scripts/import-partner-hub.mjs`. It runs against Identity, never in a migration, because personal data must not be in git. It builds one JSON document:
   - profiles and aggregators become members (ids kept, `account_id` null, the admin profile dropped);
   - parents become `member_parent_history` rows from `joined_at`;
   - facilities become leads (ids kept) with lead_services;
   - categories and services are matched by name;
   - rules map 1:1, with percentages converted to basis points and fixed values to kobo;
   - transactions, commissions, adjustments, payments and allocations map 1:1 with **amounts converted to kobo exactly** (refused if any value has more than 2 decimals), `source='import'`, `recorded_by_account_id` null, and frozen rates;
   - activity_logs become events with `actor_kind 'system'`, `details.imported=true`, and `scope_kind` assigned by the §3.2 rules;
   - **acceptances are not imported** (the RPC never worked), so everyone accepts on earn.
4. **Load.** `POST /api/v1/admin/partners/imports` (ledger + manage), with the file's sha256 in the body. The route has its own body limit above the global 256 KB. It calls `partner.admin_import(jsonb)` in one transaction, which:
   - refuses if any non-QA member exists;
   - re-checks every CHECK and uniqueness;
   - re-derives each commission's balance;
   - returns per-member `{earnedKobo, paidKobo, outstandingKobo, facilities, onboarded}`.
5. **Reconcile.** Compare the import's per-member totals with the same figures computed on Supabase (the hub's `domain.ts` totals, converted to kobo). They must be equal to the kobo. The owner signs the reconciliation, and it is attached to the release evidence.
6. **Invite.** Admins resend invitations to every imported member from the admin console, within the per-inviter caps (more than 30 members means spreading the sends over several days or across inviters). Supabase passwords cannot move.
7. **Cut over.**
   - Vercel's index.html is replaced by a page linking to earn. (a redirect from `health-id-partner-hub.vercel.app/*` to `https://earn.healthidentitydirectory.com`).
   - The Supabase edge functions are disabled, so Brevo stops sending.
8. **Retire after 30 days.** Delete the Vercel project and Supabase project vkrvnwaaxvgxkheuhztw, after a final encrypted backup is kept for the period the DPO sets (Q-D4).

**Order relative to releases:**
- The backend release goes live with the flag off.
- partner-web deploys.
- The QA smoke runs in production through the `is_qa` bypass.
- The owner activates the legally approved agreement (Q-O6).
- The flag is turned on at staging, then production.
- Then steps 1–7 run. Vercel is untouched until step 1.

---

## 9. Testing

**Database** (`services/ehr-api/test/database/`, picked up by `run-container-database-acceptance.sh`):
- `partner-hub.integration.sql` ports all 17 PGlite tests to SQL against the real functions, with `platform.*` session settings set per actor, using kobo and basis-point values:
  - seeding with no rates;
  - lead persistence and normalised duplicates;
  - field isolation and forbidden writes;
  - a master is forced to field type and own parent, and cannot reassign;
  - the >100% (10000 bp) rule;
  - ₦100,000 → ₦10,000 + ₦5,000, idempotent;
  - history survives rate changes, and a fixed rule beats the default;
  - a fixed total above the amount is refused;
  - partial payment, overpayment and a foreign entry;
  - the adjustment floor (₦10,000 earned, ₦4,000 paid: −₦7,000 refused, −₦1,000 accepted, ₦5,000 outstanding);
  - master privacy (`total_paid` null);
  - isolation of an unrelated agent; lock-out on deactivation;
  - FIFO ₦5,000 + ₦1,000 and selected allocation;
  - a stale preview (sha mismatch) is refused atomically;
  - the hierarchy (a field agent can't be a manager);
  - no grants on tables for anon or runtime roles.
- **New cases:**
  - Agreement gate: HP428 before acceptance and success after; `agreement_accept` with a wrong sha; v1.1 with `requires_reacceptance=true` re-closes the gate; v1.1 with `false` does not; no active version keeps the gate closed; hex `body_sha256`; only `is_active` may change on a version.
  - Invitations: open, accept, resend, expiry; HMAC storage (no plaintext and no plain sha256); the attempt lock after 5; the per-address, per-inviter and undeliverable caps; linking through the signed-in route only; a patient-only account refused.
  - Email equality (no wildcards). The account email is authoritative after linking. `session_member` refuses an inactive account.
  - Lagos date at 23:30 UTC.
  - A deactivated master doesn't block an agent's address edit.
  - Overrides: the beneficiary by transaction date (Q-O9); `validate_rates()` on a parent change and on historical pairs; the inactive historical master case.
  - `record_transaction` checks: a service not on the lead is refused; an inactive direct member is refused.
  - Every rule save writes a revision.
  - Finance events are invisible to a master. Team events carry no amounts. Each of the 7 report kinds is run as a master looking at an agent (finance kinds return nothing for the agent). `transactions_list` has no notes or recorder.
  - The organization link is unique. Reversal (if Q-O5 A).
  - `admin_import`: refused once data exists; totals; kobo conversion; `source='import'` with a null recorder.
  - Platform code checks for each admin function. `admin_change_platform_role` grants the new roles and still refuses `platform_admin`.
  - The audit rows' shape (system rows with `actor_subject` null and `actor_account_id` set; no names). `account_is_partner`.
- `partner-hub-migrations.integration.sql`: busy refusals (55P03, nothing applied), already applied, partial states, md5 pins (including `admin_change_platform_role`), renumbering keeps the md5s, each fallback stop point with its pending set, and the lock modes taken (SHARE ROW EXCLUSIVE on the FK targets).
- If Q-R1 A: the 0103/0107 mechanics suites, re-run.
- A partner block in `services/ehr-api/database/tests/runtime-roles.integration.sql`.
- `services/identity-api/scripts/verify-partner-runtime.mjs`, registered in `scripts/tuf-staging-migration-rehearsal.mjs` (around lines 525–580).
- `scripts/tests/partner-hub-contract.test.mjs`, like `ed-board-contract.test.mjs`: the declaration, ledger, components, grants and contract doc agree.

**identity-api unit and http specs:**
- the partner service and admin service, including HMAC secret generation and the fragment link format;
- the controllers: CSRF, idempotency, If-Match, HP mapping; with the flag off, 503 for normal members and service for `is_qa` members;
- `audit.interceptor`: partner controllers are `@NoAudit`, and every admin handler has an `admin.partner.*` action (a spec enumerates them);
- `security.guard.spec`: every controller refuses a partner session unless it is `@PartnerAllowed`; partner handlers refuse staff, patient and platform sessions; the session, refresh, logout and OTP routes admit partners; the pending-invitation actor reaches only the accept-signed-in route;
- current-staff-context on earn.: a member; an inactive member (`PARTNER_NOT_ACTIVE`); no member row (the generic 401, byte-identical to the staff text); staff who are also members; a platform admin refused; empty `platformRoles` and `platformPermissions`;
- product gate: a hospital administrator's `products` never include `partner`; `SiteProduct` in the refresh token and JWT; SSO excludes earn.;
- the Turnstile table, the `StartOtpDto` and `LoginDto` enums, and `otp.controller` mapping `partner-reset` to audience `staff`;
- `local-auth.provider`: a suspended partner-only account gets the workforce answer on the patient route;
- `environment.ts`: the `PARTNER_HUB_ENABLED` schema;
- the import route's body limit;
- the notification client.

**notification-api:** specs for the three routes: workload auth, idempotency, recipient validation, and rendered content containing no amounts, no names and no free text. The ops delivery carries ids and the admin link only.

**infra/aws:** the `browserSubdomains` test, plus a stack test that `PARTNER_HUB_ENABLED` and `PARTNER_OPS_EMAIL` are in the task environments.

**health:**
- vitest for `packages/partner-domain` (the hub's `tests/domain.test.ts`, re-based on kobo), page tests with registry fixtures, `boundaries.test.ts` (no MFA grants for partner-web), and the Worker and release tests above;
- Playwright: the hub's 6 browser specs ported (login controls, mobile master drawer and forms, field guards, facility payload), plus admin-console specs (overview, transaction confirm payload with `expectedPreviewSha256`, payment, adjust, the role picker).

**e2e on the sealed QA tenant (staging, then production smoke before go-live through the `is_qa` bypass):**
- Use the two QA partner logins from E5's QA step, `is_qa`, excluded from reports by default.
- Run the hub's 12-step `docs/ACCEPTANCE.md` as written:
  - invite a master, a team agent and an independent agent;
  - a forged type or manager is refused;
  - duplicate and review;
  - 10% + 5% on ₦100k;
  - rule history and the >100% rule;
  - a ₦4,000 partial payment leaving ₦6,000 outstanding, then Paid;
  - an adjustment;
  - API isolation, including a master unable to see an agent's payments in activity or reports;
  - reports with more than 12 and more than 1,000 rows;
  - responsive and accessibility checks.
- Plus agreement acceptance, with the partner's receipt (version and hash) and the ops mailbox's id-only record both received.

---

## 10. Work breakdown

| Lane | Contents | Estimate (agent-days) | Depends on |
|---|---|---|---|
| L1 Backend DB (hid-system) | E1–E5 (E6 only if Q-R1 A), the integration suite (expect a scale like billing's 334-case suite) and the mechanics suite (like billing's 40 cases), runtime-grants and the roles block, ledger, components, declaration drafts, rollback docs, verifier and rehearsal, `PARTNER_HUB_CONTRACT.md` and INTERFACE_CONTRACT EARN-1 | **12–15** | Q-R1, Q-R2, Q-R5, Q-R7, Q-O4, Q-O5, Q-O9 answered. **Day 1:** freeze function signatures in the contract doc |
| L2 Backend API (identity-api, notification-api, infra/aws) | `SiteProduct` and the product gate, SSO exclusion, the session branch (including the pending-invitation actor), guard decorators and session-route marking, `@NoAudit` and `@AuditAction`, Turnstile and OTP audience, the patient-login predicate, `environment.ts`, CDK CORS and environment, `src/partner/*` (3 controllers, services, DTOs, HMAC secrets, specs), the import body limit, notification routes and templates, client | **9–11** (notification-api about 2 of them, in parallel); **+6–8 if Q-O3 B** (a separate staff-MFA port lane with its own security review and migration) | L1's contract doc (day 1). Integrates against L1 on a local cluster from about day 6 |
| L3 Frontend partner-web | the host mode (or separate app), session and invitation flows, 11 pages, the partner-domain package (kobo), contracts registry and boundaries, vitest and Playwright | 8–9 | the contract doc only (`proposed()` routes plus fixtures) |
| L4 Frontend admin console | `apps/patient-web/src/admin/partners/*`: **overview**, members, services, categories, rules with revisions, lead review and linking, transaction preview and confirm, payments, adjust, agreements, settings, reports; the **role picker** for the new platform roles | **7–8** | the contract doc |
| L5 Release and hosting (health and hid-system) | config, staging_release, the build, Worker, CI, release tests; the owner's Cloudflare, Turnstile and bootstrap receipt; gateway and VEX only if Q-O1 B | 2–3 (+ owner time) | none; merge after L3 |
| L6 Import and switch-over | the import script, reconciliation, runbook, invitation batches, Vercel redirect | 2–3 (real data assumed) | L1 + L2 live; Step 0 counts |
| (Phase 2) Referrals | `partner.referrals`, the `/earn` code, onboarding status from the application | 3–4 | after EARN-1 |

**Parallelism and calendar:**
- L1, L3, L4 and L5 start together once the contract doc is frozen. L2 follows L1 by a few days. L6 runs last.
- Agent work fits in about 3–3.5 weeks with 3–4 concurrent agents, within the limit of seven workflows with three agents each (26 Nov).
- **Calendar time is 4–6 weeks.** It is bound by:
  - the coordinator's one-release-at-a-time queue (waves 2 and 3 are in flight);
  - Rahman's `check:db`;
  - the owner's signature;
  - the Cloudflare and bootstrap steps;
  - legal sign-off on the agreement (Q-O6);
  - the DPIA update (Q-D8).
- Q-O3 B would add its own lane and review on top.

**Release:**
- It ships as **its own backend release**. Its files take the next free numbers on #258 at integration. It touches no clinical object and needs no Billing or ED markers.
- **The slot is requested from the coordinator.** It is not assumed to come "right after J", because the queue releases one at a time.
- Its frontend ships in the next "Production frontend candidates" run, which adds the ninth site.
- `PARTNER_HUB_ENABLED` stays false until staging acceptance passes and an agreement version is active. QA members are served regardless.

---

## 11. Open questions (recommended option first)

### Owner (D-Eminence)
- **Q-O1 API paths.** A: `/api/v1/commercial/partner/*` and `/api/v1/admin/partners/*`, with no gateway or VEX change (routing confirmed in review). B: `/api/v1/partner/*`, which needs an nginx edit, VEX re-binding and a Q decision. **Recommend A.**
- **Q-O2 Where Health ID staff manage partners.** A: the admin. console (platform accounts already sign in there, and audit records them as 'platform'). B: inside earn., as in the original. **Recommend A.**
- **Q-O3 Partner sign-in.** Production has no staff second factor (INTERFACE_CONTRACT §54; Q92 B).
  - A: password only, like all staff today, with code-based recovery.
  - B: port staff MFA (ADR-054, from main) as its own lane, with its own security review and migration, adding at least 6–8 agent-days. It would then apply to partners and could later apply to all staff.
  - C: build a new passwordless email-code login in Identity (a new auth feature with a security review).
  - **Recommend A for EARN-1**, with B considered separately for all staff.
- **Q-O4 Who administers partners and records money.** `platform_admin` cannot be granted through the admin console, so it is not used.
  - A: platform_super_admin holds all three codes, plus two new grantable roles: `partner_admin` (read, manage) and `partner_finance_admin` (read, ledger), which separates configuration from money.
  - B: platform_super_admin plus a single new `partner_admin` role holding all three codes.
  - **Recommend A.** support_admin gets nothing (see Q-D10).
- **Q-O5 Erroneous payments.** A: an append-only reversal with a reason (≥ 10 characters) under the ledger code. B: keep the original (no reversal; fix in the database). **Recommend A.**
- **Q-O6 Agreement v1.0.** The legal entity name and notice period are placeholders, and the text says "Draft for Legal Review".
  - A: seed it inactive and activate it through the admin route after legal sign-off.
  - B: activate it as written.
  - **Recommend A.** Note that with A, **no partner can use earn. beyond the agreement page until a version is activated**, so legal sign-off is on the go-live path.
  - Re-acceptance is required only when a new version is flagged `requires_reacceptance`.
- **Q-O7 Ops mailbox for acceptance records.** A: a healthidentitydirectory.com address (for example partners@). B: keep the current Gmail operations address. **Recommend A.** The mailbox receives ids and an admin link only.
- **Q-O8 Supabase data.** The Step 0 counts in §8 are **mandatory** before this is answered, and the recovered code suggests real invitees exist.
  - A: start fresh and re-invite, only if the counts show no real data.
  - B: import as in §8.
  - **The default is B** unless the counts prove A.
- **Q-O9 Override beneficiary.**
  - A: the master at the transaction date (`member_parent_history`).
  - B: the master at recording time, as now.
  - **Recommend A**, which matches the agreement's "a master's invitation creates a reporting line".
  - Second part: under A, does a master who was the parent at the transaction date but is now inactive still earn the override? **Recommend yes**, because it was earned then. Only the direct member must be active at recording. The hub refused instead ("Master is inactive").
- **Q-O10 QA logins.** Which addresses receive mail for the sealed QA master and field partner (as BILL-17)? Recommend `partner-master@` and `partner-field@healthidentitydirectory.com`, activated with Forgot password.
- **Q-O11 A hospital staff member who is also a partner.**
  - A: the same HID login works on both sites (as outreach decision 5), linked through the signed-in accept route.
  - B: separate logins.
  - **Recommend A.**
- **Q-O12 Referral codes on `/earn`.** Phase 2 (recommended), or in EARN-1.
- **Q-O13 Frontend packaging.**
  - A: partner as a host mode of patient-web, like admin, reusing its auth screens and existing build checks.
  - B: a separate `apps/partner-web`, which must extend check-launch-build, check-boundaries, the npm audit gate, ci.yml and build-staging.
  - **Recommend A.**
- **Action, not a question:** disable Supabase public sign-up today (§8).

### Rahman (database, identity, release)
- **Q-R1 Audit actor for partner commands.**
  - A: add `actor_type 'partner'`. This needs constraint replacement with md5 pins of all three definitions (d630642d…, d74856f4…, bc5f6106…), an authorisation trigger, interceptor support, and **two releases** (NOT VALID, then a separate VALIDATE file), plus the 0103/0107 mechanics suites.
  - B: `actor_type 'system'` rows with `actor_subject` null, `actor_account_id` set to the acting account and `details.partner_member_id`, with the partner controllers `@NoAudit`. No constraint change and no lock on `audit.events`.
  - **Recommend B**: the row still names the account, and it avoids an ACCESS EXCLUSIVE moment on the busiest table.
- **Q-R2 RLS shape.**
  - A: an owner-only policy (`current_user = migrator`), with the actor scope inside the SECURITY DEFINER functions, proven by the suite.
  - B: RLS keyed on session settings (member id, team set).
  - **Recommend A.** B adds a cost to every row and recursive team lookups without protecting anything A doesn't, since no runtime role reads tables.
- **Q-R3 Booking and release slot.** Register EARN-1 on #258 as taking the next free numbers at integration, and ask the coordinator for a slot in the one-release-at-a-time queue. Agree?
- **Q-R4 Session branch.**
  - On earn., the partner is resolved before memberships and Q88-2's verified-staff check, which partner accounts would fail because they have no `identity.staff` row.
  - Please confirm that `performLogin` needs no `identity.staff` row on this branch.
  - Please also confirm the narrow pending-invitation actor (an account with no member row, plus a valid acceptance cookie for an invitation with the same email, usable only on accept-signed-in and the session routes) and the generic 401 for every other no-member case.
  - The alternative, a minimal staff record with no membership, is not recommended.
- **Q-R5 Grants at fallback stops.**
  - A: follow release I. The partner block in `runtime-grants.sql` is unguarded, there is no role bootstrap at stop points, and stop-point declarations name the remaining pending files plus the grants file.
  - B: guard with `to_regprocedure`, and make the runtime-roles partner block stop-point aware.
  - **Recommend A.**
- **Q-R6 Sealed QA.** Mark partner QA rows with `partner.members.is_qa` plus `identity.sealed_qa_members` for the accounts (recommended), or extend 0123's seal to the partner schema. Also confirm the flag bypass for `is_qa` members, on the model of `commercial.billing_switched_on`.
- **Q-R7 Foreign keys to shared tables.**
  - A: keep only `members.account_id → auth.accounts` (E2 takes SHARE ROW EXCLUSIVE NOWAIT on `auth.accounts`, blocking account writes, logins' included, for that short transaction) and the lead link FKs (E3 takes the same on `identity.organizations`, `identity.facilities` and `identity.organization_applications`, as 0158 does). Both run in a quiet window.
  - B: no FKs to shared tables at all, with existence checked in the link functions.
  - **Recommend A**, with no FKs on the `*_by_account_id` columns either way.

### DPO (partners' personal and payout data)
- **Q-D1 Lawful basis and notice.**
  - A: contract for partners' own data (name, email, phone, address); legitimate interest for facility contact persons, with minimal fields (contact email optional, as in the original database) and a privacy notice linked from partner-web and the invitation.
  - B: consent from each facility contact.
  - **Recommend A.**
- **Q-D2 Payout data.**
  - A: store no bank or card details; a payment is a record of method plus reference only, as in the original.
  - B: store bank details encrypted under a separate permission.
  - **Recommend A.**
- **Q-D3 Retention.**
  - A: keep the ledger (transactions, commissions, adjustments, payments, allocations, acceptances, rule revisions) for 6 years after the partner relationship ends (tax records). Anonymise the contact data of leads that never convert after 24 months without activity. On deactivation, keep the ledger and anonymise phone and address once retention ends.
  - **Recommend A**, subject to the DPO's statutory reading.
- **Q-D4 Leaving Supabase, Vercel and Brevo.**
  - A: an encrypted final backup held by Health ID for the retention period, then deletion of the Supabase project and Vercel deployment with a written record. Brevo account data is deleted.
  - **Recommend A.** Please also confirm whether the Supabase region requires a transfer note in the DPIA, and note that public sign-up was enabled there (§8).
- **Q-D5 Masters' view of their agents.**
  - A: keep the original: the team's facilities, contact data, earned totals, and invitation and agreement state, but not payments, commission rows or finance activity.
  - B: hide facility contact data from masters.
  - **Recommend A**, since masters supervise the registration work and the agreement obliges them to see that agents complete acceptance.
- **Q-D6 Payment emails.** A: a notice with no amount ("sign in to see it"). B: the amount in the email. C: no email. **Recommend A.**
- **Q-D7 Acceptance evidence.**
  - A: store the account, member, version, `body_sha256` and timestamp, with no IP address or user agent (a correlation id goes in `audit.events`). The partner receives a receipt with the version and hash.
  - B: also store the IP address.
  - **Recommend A.**
- **Q-D8 DPIA.** Update the existing DPIA to cover the partner processing: personal data of partners and third-party facility contacts, financial records, and the cross-border processors being removed. **Recommend:** done before `PARTNER_HUB_ENABLED` is turned on in production.
- **Q-D9 Patient accounts as partners.** May an HID account that is only a patient account become a partner login?
  - A: no; the invitee uses a different address.
  - B: yes, after signing in and accepting explicitly.
  - **Recommend A** for EARN-1. It keeps patient credentials separate from partner access.
- **Q-D10 Support access.** Should support_admin get a non-financial partner subset (member status and invitation state only, under a separate code), or nothing?
  - **Recommend nothing in EARN-1.** `platform.partner.read` exposes payouts and personal data and is outside support's remit.

---

**Files this design relies on:**
- **hid-system** (origin/staging-novu-ci-20261005):
  - `services/ehr-api/database/migrations/{0002,0003,0006,0027,0030,0044_commercial_demo_requests,0046_organization_onboarding,0064_standalone_platform_administration,0103,0107,0115_outreach_organisers,0157_billing_roles_and_codes,0158_billing_settings_and_price_list}.sql`
  - `services/ehr-api/database/runtime-grants.sql`, `services/ehr-api/database/tests/runtime-roles.integration.sql`
  - `services/identity-api/src/auth/{current-staff-context.service.ts,security.guard.ts,product-gate.ts,token.service.ts,sso-config.ts,local-auth.provider.ts,otp.controller.ts}`
  - `services/identity-api/src/common/{decorators.ts,audit.interceptor.ts}`, `services/identity-api/src/main.ts`, `services/identity-api/src/config/environment.ts`
  - `services/identity-api/src/identity/{staff-invitations-public.controller.ts,staff-invitations-signed-in.controller.ts,staff-invitations.service.ts}`
  - `services/notification-api/src/{notification/notification.controller.ts,providers/provider.types.ts}`
  - `infra/aws/src/{config.ts,hid-regional-stack.ts}`
  - `gateway/nginx.conf.template`, `security/gateway-runtime.vex.json`
  - `docs/INTERFACE_CONTRACT.md` (§54), `docs/MAIN_TO_NOVU_PORT.md`, `docs/MIGRATION_RUNBOOK.md`
  - numbering: issue #258 (the coordinator's HANDOFF.md table is stale)
- **health** (origin/main): `packages/contracts/src/{registry,boundaries}.ts`, `scripts/build-staging.py`, `scripts/check-launch-build.mjs`, public-web `content/site.ts`, and the files listed in the hosting map.
- **Partner Hub:** /tmp/claude-0/-home-user/9e2fd816-d904-5725-a775-049f6f6c7bf9/scratchpad/partnerhub/health-id-partner-hub (= /home/user/hid-earn), including `src/lib/api.ts` and `docs/VERIFICATION.md`.

---

## Changes after review

1. **MFA removed.** Production has no staff authenticator (INTERFACE_CONTRACT §54, Q92 B). Partners use a password plus code recovery. Q-O3 is re-asked with options A (password only), B (port staff MFA, +6–8 days) and C (passwordless). The MFA screens and `staffMfa*` route grants are gone.
2. **Separate site product.** `'partner'` is kept out of `STAFF_PRODUCTS`, `administratorProducts`, `productsForFacilities` and `facilityAdmittedOnProduct`. A new `SiteProduct` covers `PRODUCT_HOSTS`, the refresh-token segment and the JWT claim, and earn. is excluded from SSO.
3. **Audit interceptor.** The partner controllers are `@NoAudit`, and every admin handler carries `@AuditAction('admin.partner.…')`.
4. **Account linking.** There is no account kind column. An existing account is linked only after signing in, through a signed-in accept route. Patient-only accounts are refused pending the new Q-D9.
5. **Patient login.** `workforceSql` includes `partner.account_is_partner()`.
6. **Login oracle.** No member row gets the generic 401. `PARTNER_NOT_ACTIVE` is only for an existing inactive member. Partner actors carry empty platform roles and permissions, and the session and OTP routes are `@PartnerAllowed`.
7. **OTP audience.** `otp.controller.ts` maps `partner-reset` to `staff`, and `StartOtpDto` is updated.
8. **Lock modes.** FK creation takes SHARE ROW EXCLUSIVE NOWAIT on `auth.accounts` (E2) and the identity tables (E3). The FKs on `*_by_account_id` are dropped (new Q-R7).
9. **Audit constraints.** Q-R1 now recommends B (system rows with `actor_account_id`). A is split across two releases, pins all three md5s (adding d74856f4…) and re-runs the 0103/0107 suites. File 0231 is removed from the default plan.
10. **Platform roles.** `platform_admin` is dropped. New `partner_admin` and `partner_finance_admin` roles are made grantable through an md5-pinned replacement of `admin_change_platform_role`, with the admin role picker updated. support_admin gets no partner code (new Q-D10).
11. **Money.** It is bigint kobo, and rates are basis points or kobo. The "copy 0157/0158 exactly" claim is corrected.
12. **Invitation secrets.** identity-api generates them and stores HMACs with the key version, bound to the email. Email+code attempts are limited, the secret goes in the URL fragment, the email carries no names, and the 0115 F per-inviter caps apply.
13. **Fallback declarations.** A declaration names the remaining pending files plus the grants file. The grants block is unguarded, following release I (Q-R5 revised).
14. **Paths and numbering.** The runtime-roles suite path is corrected. #258 is the numbering authority (the HANDOFF table is stale), and the files take the next free numbers at integration. The release slot is requested from the coordinator instead of assuming "right after J".
15. **Feature flag.** `is_qa` members are served regardless, so the production smoke can run before go-live. The flag is added to `environment.ts` and the CDK task environment.
16. **Infrastructure.** CORS is a CDK change in `hid-regional-stack.ts`/`config.ts`, not an owner Terraform edit. `PARTNER_OPS_EMAIL` is added in the same stack, with a note that earn. becomes an admitted origin for ehr, lab and pharmacy too.
17. **Migration details.** `agreement_versions` gets its own mutation trigger. `body_sha256` is hex-encoded. A `source` column is added to transactions, commissions, adjustments, payments and allocations. `recorded_by_account_id` is nullable for imports. The import route gets its own body limit.
18. **Finance events.** They are scoped to `finance_member()`, and team events carry no amounts.
19. **Reports and transactions.** The finance report kinds are filtered on the server, and `transactions_list` never returns notes or recorder.
20. **Agreement emails.** The ops mailbox gets ids and an admin link only. The partner's receipt carries the version and `bodySha256`.
21. **Supabase sign-up.** Disabling it today was added as an immediate owner action.
22. **Transaction checks.** The hub's checks (service on the lead and active; direct member active) were added to preview and record.
23. **Rate validation on member changes.** `validate_rates()` runs on parent and status changes under the ledger lock and checks historical (member, parent) pairs under Q-O9 A. The inactive-historical-master case is added to Q-O9.
24. **Admin overview.** It was added (DB function, route, L4 screen).
25. **Team list.** It returns `invitationStatus` and `agreementAccepted` per agent.
26. **Agreement gate.** It is defined precisely: re-acceptance is needed only for flagged versions, and no active version keeps the gate closed, which puts legal sign-off on the go-live path.
27. **Commission rule history.** Rule edits are recorded in `commission_rule_revisions`.
28. **Email authority.** The account email is authoritative once linked, and `session_member` requires an active account.
29. **Frontend packaging.** It is now Q-O13. The recommendation is a patient-web host mode; if the app is separate, the build checks must be extended. `/earn` uses a plain link, not `PRODUCT_SITE_SUBDOMAINS`.
30. **Supabase data.** Real Supabase data is now assumed, and the Step 0 counts are mandatory before Q-O8.
31. **Estimates.** L1 is 12–15 days, L2 9–11 (+6–8 if Q-O3 B), L4 7–8 and L6 2–3. The calendar is 4–6 weeks.

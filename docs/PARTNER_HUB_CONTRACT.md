# Partner Hub contract (EARN-1)

**Status: planned, not live.** No environment serves any route, function or table in this file. It moves into the
live contract when the EARN-1 backend release is signed, and real partners are served only after
`PARTNER_HUB_ENABLED` is switched on (section 3).

This is the contract freeze of EARN-1 (design section 10, "Day 1"), frozen on 2 December 2026. It is the one source
that every EARN-1 lane builds against: the database files (L1), identity-api, notification-api and infra/aws (L2),
partner-web (L3), the admin console screens (L4), release and hosting (L5) and the import (L6). Names, codes, SQLSTATEs,
function signatures, routes and JSON shapes here are exact. A lane that needs a change changes this file first, in its
own PR, and records the change in section 17.

Lines marked **PENDING Q-Dn (recommended option assumed)** rest on a question that the data protection officer (Q-D)
has not answered yet. They are built at the recommended option. When the answer comes, only the lines carrying that
marker change. A marker in a bullet, a table row or a paragraph covers that bullet, row or paragraph (not the bullets a
paragraph introduces), or only the part it names where it names one (for example "`email` and `phone`: PENDING Q-D5
..."). A marker on a heading, or on the line that introduces a table or code block, covers everything under it up to
the next heading of the same or a higher level. The database and release reviewer's questions Q-R1 to Q-R7 are
answered (Rahman, comment 7332181513; section 2), and their markers are gone. One line rests on the owner instead:
**PENDING the owner's three edits** (5.2, agreement v1.0: the legal entity name placeholder, the notice period in 12.1,
"Draft for Legal Review" on the version line): the text and its sha256 are provisional until they land.

Contents:
1. Scope
2. Decisions
3. Hosts, site product, flag and QA bypass
4. Actors and permission codes
5. Database: schema `partner`
6. Database functions
7. API conventions and problems
8. Routes: invitations (public)
9. Routes: partner (`/api/v1/commercial/partner`)
10. Routes: Health ID administration (`/api/v1/admin/partners`)
11. Notifications (notification-api)
12. Audit
13. The agreement gate
14. Sealed QA logins
15. Import and switch-over
16. Numbering, files and release
17. Change log

---

## 1. Scope

The Partner Hub (masters and field aggregators who register facilities and earn sales commissions from Health ID) is
rebuilt inside HID. The backend lives in hid-system: a `partner` schema, SECURITY DEFINER functions, identity-api
routes and notification-api emails. The frontend is HidApp `partner-web` at earn.healthidentitydirectory.com. Health ID
staff manage partners in the existing admin console (admin.healthidentitydirectory.com, HidApp `admin-web`).

In EARN-1: invitations, sign-in and recovery; the agreement and its gate; the master/field hierarchy with each agent's
invitation and agreement state; facility (lead) registration with the duplicate check; services and categories;
commission rules with effective dates and a revision history; preview and confirm of qualifying transactions; frozen
commissions; signed adjustments; recorded payments with FIFO or selected allocation, and payment reversal; partner and
admin overviews; team performance; seven report kinds; the activity log; settings; the one-time import and switch-over.

Not in EARN-1:
- No money movement. A payment is a record of money already paid outside HID. No bank or card data. PENDING Q-D2
  (recommended option assumed)
- No link to patient billing (`commercial.*`). No foreign key or function call in either direction.
- No staff second factor and no passwordless sign-in (Q-O3 A).
- No patient data. partner-web is `handlesPhi:false`.
- No facility login. A lead is a CRM record, never an `identity.facilities` row (it can be linked to one).
- No referral codes on public `/earn` (Q-O12: phase 2). `partner.referrals` is not created.
- No delete. Corrections are append-only.

### 1.1 The design's defects (Partner Hub spec section 10) and where they are covered

Defects 13 and 15 (the hint) are UI work, carried for L3 and L4; this contract fixes the server half where one exists.

| # | Defect | Covered by |
|---|---|---|
| 1 | `accept_agreement` names a non-existent column | function 10 `partner.agreement_accept` (6.3), table `agreement_acceptances` (5.2); L1's DB suite |
| 2 | Agreement gate inert | `GET /me` returns the agreement state (section 9, function 8); section 13 |
| 3 | Agreement is UI-only | `partner.caller()` (6.1) enforces the gate on every partner function; HP428 `PARTNER_AGREEMENT_REQUIRED` (sections 7, 13) |
| 4 | Hard-coded v1.0, versions ordered as text, no publish path | `agreement_versions` (`body_markdown`, generated `body_sha256`, integer `sequence`; 5.2); admin publish and activate (#59, #60; section 10); v1.0 seeded inactive (section 13) |
| 5 | Receipts sent without an acceptance | agreement emails only after `agreement_accept` commits, keyed by the acceptance id (section 11) |
| 6 | No resend after linking | `partner.invitations` (5.2); resend #16 and #35; HP409 `ALREADY_ACCEPTED` (section 7) |
| 7 | Reset code without a UI; expiries only in text | the existing `/auth/otp/*` recovery with `partner-reset`, audience `staff` (sections 3, 8) |
| 8 | `ilike` wildcards | emails stored `lower(btrim())` and compared by equality (5.1); `partner.normalize_email` (6.1) |
| 9 | Field agent cannot see the master's name | `GET /me` `reportingMaster: {name}` (section 9); `session_member.reporting_master_name` (6.2) |
| 10 | Override paid to the master at recording time | `partner.override_beneficiary` from `member_parent_history` (6.1; Q-O9 A) |
| 11 | Deactivated master blocks every agent update | trigger `partner.members_hierarchy()` fires only on parent, type or status changes (5.2) |
| 12 | Lagos vs UTC "today" | `partner.lagos_day()` for every day and "not in the future" check (5.1, 6.1) |
| 13 | Success modal never shown | UI only, on both paths that share the hub's `AggregatorEditor`: fixed in the port by L3 (partner-web: a master adds or edits an agent) and L4 (admin-web: an admin creates or edits a member and resends an invitation, Q-O2 A); no contract change |
| 14 | Error leaks the project ref | problem responses only (section 7); a database failure is logged with its SQLSTATE only |
| 15 | Adjustment reason of at least 5 characters not shown | server: HP422 `REASON_TOO_SHORT` field error (6.4, section 10); UI: L4 (admin-web) shows the minimum as a client-side hint before submit |
| 16 | Preview can be skipped | `expectedPreviewSha256` required on `POST /transactions`; HP409 `PREVIEW_STALE` (6.4, section 10) |

## 2. Decisions

The owner's words, verbatim: Q301 A ("Q301 A. earn..healthidentitydirectory.com") and "EARN-1: I approve Q-O1–Q-O13 at
the recommended options. Q010: earn@ & earn2@". "Q010" is read as Q-O10.

| Id | Decision | Status |
|---|---|---|
| Q301 | A: native rebuild in HID; host earn.healthidentitydirectory.com (staging earn.staging.healthidentitydirectory.com) | decided (owner) |
| Q-O1 | A: partner routes under `/api/v1/commercial/partner/*`, admin routes under `/api/v1/admin/partners/*`; no gateway or VEX change | decided (owner) |
| Q-O2 | A: Health ID staff manage partners in the admin console; platform admins are refused on earn. | decided (owner) |
| Q-O3 | A: password only, as all staff today, with code recovery; no MFA screens or route grants | decided (owner) |
| Q-O4 | A: platform_super_admin holds all three codes; new grantable roles `partner_admin` (read, manage) and `partner_finance_admin` (read, ledger) | decided (owner) |
| Q-O5 | A: append-only payment reversal with a reason of at least 10 characters, under `platform.partner.ledger` | decided (owner) |
| Q-O6 | A: agreement v1.0 seeded inactive; activated through the admin route after legal sign-off | decided (owner) |
| Q-O7 | A: the ops mailbox is a healthidentitydirectory.com role address, `partners@healthidentitydirectory.com` (the design's example) unless the owner names another; it is configuration only (`PARTNER_OPS_EMAIL`) | decided (owner) |
| Q-O8 | A: start fresh, no import. The old hub is retired: backup and deletion under Q-D4 (section 15). Nothing is imported | decided (owner, 7 Dec 2026; #258 comments 7480712086 and 7480860940) |
| Q-O9 | A: the override goes to the master at the transaction date (`member_parent_history`); second part yes: a master who was the parent then but is now inactive still earns it; only the direct member must be active at recording | decided (owner) |
| Q-O10 | Sealed QA partner logins `earn@healthidentitydirectory.com` (master) and `earn2@healthidentitydirectory.com` (field) | decided (owner; not the design's suggestion) |
| Q-O11 | A: a hospital staff member who is also a partner uses the same HID login, linked through the signed-in accept route | decided (owner) |
| Q-O12 | Phase 2: no referral codes in EARN-1 | decided (owner) |
| Q-O13 | A: partner-web is a host mode of patient-web (`apps/patient-web/src/partner/`), still a distinct HidApp `partner-web` | decided (owner) |
| Q-R1 | B: partner commands audited as `actor_type='system'` rows with `actor_subject` null, `actor_account_id` set and `details.partnerMemberId`; no audit constraint change. With one change: every partner and invitation HTTP request is also audited as a `system` row (no `@NoAudit()` on the product), by the interceptor or, for a request the guard refuses, by the guard (12.1), and `partner.events` gains `correlation_id` (12.1) | decided (Rahman, 7332181513) |
| Q-R2 | A: owner-only RLS, with the owner-relative policy of 5.1 (must-fix); actor scope inside the functions | decided (Rahman, 7332181513) |
| Q-R3 | EARN-1 is its own backend release; provisional block 0210–0214 for E1–E5 on #258, renumbered at integration; the owner signs the final names and sha256s (section 16) | decided (Rahman, 7332181513); the final names wait for the owner's signature |
| Q-R4 | Confirmed: the partner session branch needs no `identity.staff` row; the generic 401 for every other no-member case. With corrections (4.5, 8.4): the branch is the first step of `CurrentStaffContextService.resolve()`; an earn. actor carries no platform authority; `PARTNER_NOT_ACTIVE` is a DomainProblem; 8.4 is the public route that takes the account's password with the acceptance cookie and issues no session, so no pending-invitation actor is needed | decided (Rahman, 7332181513) |
| Q-R5 | A: unguarded partner block at the end of `runtime-grants.sql`, no role bootstrap at stop points; a per-file partner block in `runtime-roles.integration.sql` (section 6, section 16) | decided (Rahman, 7332181513) |
| Q-R6 | `partner.members.is_qa` plus `identity.sealed_qa_members` `account` rows for the QA accounts; the flag bypass for `is_qa` members; no change to 0123. With the must-fix: a member and its account are on the same side (6.2 `invitation_accept`, `ACCOUNT_NOT_ELIGIBLE`), and leads stay within one side (section 14) | decided (Rahman, 7332181513) |
| Q-R7 | A: only `members.account_id → auth.accounts` and the lead link FKs to shared tables, declared inline in CREATE TABLE; none on `*_by_account_id`; the narrower lock description of section 16 | decided (Rahman, 7332181513) |
| Q-D1 | A: contract basis for partners' data; legitimate interest for facility contacts with minimal fields; privacy notice linked from partner-web and the invitation | PENDING Q-D1 (recommended option assumed) |
| Q-D2 | A: no bank or card data; a payment is method plus reference | PENDING Q-D2 (recommended option assumed) |
| Q-D3 | A: ledger kept 6 years after the relationship ends; unconverted leads' contacts anonymised after 24 months without activity | PENDING Q-D3 (recommended option assumed) |
| Q-D4 | A: encrypted final backup of Supabase held for the retention period, then deletion of Supabase, Vercel and Brevo data with a written record | PENDING Q-D4 (recommended option assumed) |
| Q-D5 | A: masters see their team's facilities, contact data, earned totals, invitation and agreement state; never payments, commission rows or finance events | PENDING Q-D5 (recommended option assumed) |
| Q-D6 | A: a payment email with no amount ("sign in to see it") | PENDING Q-D6 (recommended option assumed) |
| Q-D7 | A: acceptance evidence is account, member, version, `body_sha256` and time; no IP address or user agent | PENDING Q-D7 (recommended option assumed) |
| Q-D8 | The DPIA is updated before `PARTNER_HUB_ENABLED` is switched on in production | PENDING Q-D8 (recommended option assumed) |
| Q-D9 | A: a patient-only account cannot become a partner login (403 `ACCOUNT_NOT_ELIGIBLE`) | PENDING Q-D9 (recommended option assumed) |
| Q-D10 | support_admin gets no partner code | PENDING Q-D10 (recommended option assumed) |

Q-R1 to Q-R7 were asked in comment 7329913726 and answered by Rahman in comment 7332181513: all seven recommended
options hold, checked against live `e822557e` on throwaway copies with fictional data, with corrections and two
must-fixes (Q-R2 and Q-R6). The same comment settled four contract points, which landed here as follows:
1. The two new platform roles with `platform.admin.access` (nine role rows) stand; L2 widens `PlatformRoleCommandDto`,
   4.2 lists what `platform.admin.access` alone gives, and E1 pins `auth.admin_change_platform_role` (4.2).
2. `grant usage on schema partner` stands, with its reason corrected (without it the probe raises 42501) and any probe
   error read as absent (section 3, 5.1).
3. The import exception for agents under an inactive master stands, narrowed to "parent active" and keyed on an
   immutable `source` column; 15.1 step 6 is enforced in the database (5.2, 6.2, 6.3, 6.4). Dropped on 7 Dec 2026
   with the import (Q-O8 A); the refusals of 5.2 for an agent whose master is inactive stay.
4. The `workforceSql` partner term stands, with `partner.account_is_partner` checking no actor and a fallback that
   re-runs the lookup without the term (4.5).

## 3. Hosts, site product, flag and QA bypass

**Hosts.** Production `earn.healthidentitydirectory.com`, staging `earn.staging.healthidentitydirectory.com`. Admin
screens stay on the admin. hosts.

**Site product.** identity-api adds `SiteProduct = StaffProduct | 'partner'` and `isSiteProduct()` in
`src/auth/product-gate.ts`. `PRODUCT_HOSTS` maps both earn hosts to `'partner'`, and `productForOrigin()` returns
`SiteProduct | undefined`. `'partner'` is not in `StaffProduct`, `STAFF_PRODUCTS`, `administratorProducts()`,
`productsForFacilities()` or `facilityAdmittedOnProduct`. earn. is not an SSO client host. `session_kind` stays
`staff`; the JWT shape and token lifetimes do not change.

Code that carries a product today as `StaffProduct` and must take `SiteProduct` (L2), or every earn. session dies on its
first request or refresh:
- `src/auth/token.service.ts`: the access-token check (`isStaffProduct(payload.product)` refuses "Invalid product",
  and the returned claims keep the product only through `isStaffProduct`) uses `isSiteProduct`; `refreshProduct()`
  reads the refresh-token segment through `isSiteProduct`; the `product` of `SessionEventMetadata`, `eventProduct()`,
  `newRefreshToken()`, the access-token signer and `resolveActor()` widen to `SiteProduct`.
- `src/auth/auth.types.ts`: `HidJwtClaims.product` becomes `SiteProduct`. The access-token signer (`satisfies
  Omit<HidJwtClaims, keyof JWTPayload>`) and `parseInternalClaims()` (which returns `HidJwtClaims`) are both bound to
  it, so widening only the token service leaves `'partner'` unassignable to the claim.
- `src/common/request-context.ts`: `ActorContext.products` becomes `readonly SiteProduct[]` (the partner actor has
  `products: ['partner']`).
- `src/auth/current-staff-context.service.ts`: `StaffResolution.product` becomes `SiteProduct`; the partner branch
  (4.5) runs first, so `'partner'` never reaches `facilityAdmittedOnProduct` or `ProductNotAuthorisedProblem`.
- Every `productForOrigin()` caller handles `'partner'`: `auth.controller.ts` `selectFacility` passes a product to
  `facilityAdmittedOnProduct` only when `isStaffProduct(product)` (on earn. the guard has already refused it: the
  handler is not `@PartnerAllowed()`); the login-failure audit details and `session-success-audit.ts` may record
  `partner`; `sso/sso-config.ts` `staffSiteProblem` keeps refusing a staff SSO client on an earn origin ("is the
  partner product's site"), and no SSO client id is `partner`; `sso/sso.service.ts` never sees an earn origin, as no
  staff client has one.

**Turnstile actions.** `partner-login`, `partner-reset` and `partner-invitation`, admitted on both earn hosts and on no
other (`ACTIONS_BY_DEPLOYMENT` in `src/auth/turnstile.service.ts`). Each goes in one list only, as the staff actions do:
- `partner-login` in `LOGIN_TURNSTILE_ACTIONS` (`src/auth/dto/login.dto.ts`), which `LoginDto.turnstileAction`
  checks; the `TurnstileAction` union takes it from there (`LoginAction`).
- `partner-reset` in `RECOVERY_TURNSTILE_ACTIONS` (`src/auth/dto/otp.dto.ts`), which `StartOtpDto.turnstileAction`
  checks, and in the `TurnstileAction` union beside `staff-reset` (the list `satisfies readonly TurnstileAction[]`).
- `partner-invitation` only in the `TurnstileAction` union, as `staff-invitation` and `outreach-invitation` are; the
  section 8.2 and 8.4 DTOs check it with `@IsIn(['partner-invitation'])`, as `staff-invitation.dto.ts` does.

`otp.controller.ts` (`start`) adds `partner-reset` to the actions that map to audience `staff` (today `staff-reset` and
`admin-reset`); every other action stays `patient`.

**Flag `PARTNER_HUB_ENABLED`** (identity-api `environment.ts`, boolean, default `false`; set in the CDK task
environment; recorded in the release declaration like `COMMERCIAL_BILLING_ENABLED`).
- Off: every route in sections 8 and 9 answers 503 `PARTNER_UNAVAILABLE` ("The Partner Hub is not open yet."), except
  for members with `is_qa = true` (the QA bypass):
  - a signed-in partner whose `actor.partner.isQa` is true is served;
  - the invitation routes (section 8) call the database with `requested_qa_only = true`, which serves a QA member's
    invitation and raises HP503 `PARTNER_UNAVAILABLE` for any other, before anything is written.
- Off: the admin routes of section 10 are served to holders of the platform codes (so the QA network can be set up),
  except that `POST /members` and `POST /members/:memberId/invitation` pass `requested_qa_only = true` (a non-QA member
  is refused 503 `PARTNER_UNAVAILABLE`) and `POST /imports` answers 503
  `PARTNER_UNAVAILABLE`.
- On: every route is served to everyone the route admits.
- A database without the EARN files: every route in sections 8 to 10 answers 503 `PARTNER_UNAVAILABLE`, and the patient
  login leaves out its partner term (4.5). identity-api checks `to_regprocedure('partner.session_member(uuid)')` (and
  `to_regprocedure('partner.account_is_partner(uuid)')` for 4.5) once at start-up and per request while the flag is on
  or a QA member is signing in. Any error from the probe counts as absent, not only a null answer: without USAGE on
  schema `partner` the probe raises 42501 rather than reading null (tested by Rahman).
- Sign-in is not gated by the flag. Off, for a partner who is not QA, `POST /api/v1/auth/login` on earn. issues the
  session as it does with the flag on (200, session cookies set; 4.5 resolves the actor), and `GET /api/v1/auth/session`
  answers 200 with `products: ['partner']` and the `partner` object (`isQa: false`); refresh, logout and the
  `/auth/otp/*` recovery routes are served too. The first partner route partner-web
  calls, `GET /me`, answers 503 `PARTNER_UNAVAILABLE`, which reaches the browser as the gateway's 503
  `UPSTREAM_UNAVAILABLE` (below), and partner-web shows its not-available state after sign-in, so the sign-in form never
  shows a 503 for a closed hub. A non-QA partner can sign in while the flag is off only after it was on (no non-QA
  invitation is accepted and `POST /imports` is refused while it is off). Where `partner.session_member` cannot be
  called (the EARN files absent, a database
  failure), login and session on earn. answer 503 `PARTNER_UNAVAILABLE`, which `/api/v1/auth/` also delivers to browsers
  as `UPSTREAM_UNAVAILABLE` (its gateway locations keep the server-level `error_page`).

**Runtime controls.** The provider-portal switch and maintenance mode also close earn.: a partner session is a
`staff` actor, so `security.guard.ts` `enforceRuntimeControls` answers 423 `PLATFORM_PORTAL_DISABLED` while
`provider_portal_enabled` is off and 503 `PLATFORM_MAINTENANCE` while `maintenance_mode` is on, on every guarded
partner route and on `/auth/session`. The guard exempts holders of `platform.admin.access`, and no earn. actor holds it
(4.5), so no partner, not even a platform admin who is also a member, passes either control on earn.

**Through the gateway (Q-O1 A: no gateway change).** `gateway/nginx.conf.template` sends `/api/v1/commercial/partner/`
and `/api/v1/admin/partners/` to identity-api through the `^~ /api/v1/commercial/` and `^~ /api/v1/admin/` locations,
which keep the server-level `error_page 502 503 504 = @upstream_unavailable` with `proxy_intercept_errors on`
(`proxy-headers.conf`); only the ehr-api locations pass their own 503 through (Q299 A). So every 503 identity-api sends
on these paths (flag off, schema missing, database failure, HP503) reaches a browser as the gateway's 503
`UPSTREAM_UNAVAILABLE` ("A required platform service is temporarily unavailable."), never as `PARTNER_UNAVAILABLE`.
- partner-web and the admin screens branch on HTTP 503, whatever its `code`: one "The Partner Hub is not available
  right now. Try again later." state. They never need to tell "not open yet" from an outage.
- identity-api still answers `PARTNER_UNAVAILABLE`; its specs, direct callers inside the VPC and the logs see that
  code, and every row of this contract that names it stays true at identity-api.
- Passing the code through needs gateway locations for the two prefixes with `error_page 502 504` (as Q299 A did for
  ehr-api), a gateway byte change and an OpenVEX re-binding: a new owner question, not part of EARN-1.

**`PARTNER_OPS_EMAIL`** (notification-api, CDK task environment): the ops mailbox of section 11
(`partners@healthidentitydirectory.com`, Q-O7 A).

**CORS** (CDK). `CORS_ORIGINS` is built from `browserSubdomains` (`infra/aws/src/config.ts`, `environmentIdentity`) in
the `commonApi` block of `infra/aws/src/hid-regional-stack.ts` `environmentFor()`, which every API workload spreads:
identity-api, ehr-api, lab-api, pharmacy-api, ocr-api and outreach-api (notification-api, notification-worker,
ocr-worker and the event dispatcher take no `CORS_ORIGINS`). Production adds `earn`, staging `earn.staging`, and
development `earn.development`, keeping the development list parallel to the other two (it names every browser app; no
Worker serves a development host). `infra/aws/test/infrastructure.test.ts`'s staging and production `browserSubdomains`
assertions gain the entry. So earn. becomes an allowed origin for all six API workloads, not only identity-api: their
CORS answers and origin checks (each `main.ts`; identity-api's `security.guard.ts`, `auth.controller.ts` and
`otp.controller.ts`) admit it. It grants a partner session nothing there: the five other APIs serve no partner route,
and their guards still refuse a partner session (4.5: refused on any handler without `@PartnerAllowed()`). No staff SSO
client gets an earn. host (`sso-config.ts` keeps refusing one).

## 4. Actors and permission codes

### 4.1 Principals

| Actor | HID principal | Authority |
|---|---|---|
| Health ID partner administrator | a platform account (`auth.account_roles`, `scope_type='platform'`) on admin. | `platform.admin.access` plus the codes of 4.2 |
| Master | an `auth.accounts` row signing in on earn. (`session_kind='staff'`, product `partner`) linked to a `partner.members` row with `member_type='master'` | the master rows of `partner.role_grants` (4.3) |
| Field agent (team or independent) | the same with `member_type='field'` and an optional `parent_member_id` | the field rows of `partner.role_grants` |
| Ops mailbox | not a principal: `PARTNER_OPS_EMAIL` | none |

### 4.2 Platform codes and roles (E1; rows in `auth.permissions`, `auth.roles`, `auth.role_permissions`)

| Code | Description (seeded text) | platform_super_admin | partner_admin | partner_finance_admin |
|---|---|---|---|---|
| `platform.partner.read` | Read every partner network, ledger, acceptance and report | yes | yes | yes |
| `platform.partner.manage` | Manage partner members, invitations, services, categories, commission rules, leads and customer links, agreements and settings | yes | yes | no |
| `platform.partner.ledger` | Preview and record partner transactions, adjustments, payments and reversals, and load the one-time import | yes | no | yes |

- New roles (`auth.roles (code, description)`): `partner_admin` "Partner administrator: manages the partner network
  and its configuration; records no money" and `partner_finance_admin` "Partner finance administrator: records
  partner transactions, adjustments and payments; changes no configuration".
- Nine role rows (`auth.role_permissions`): platform_super_admin the 3 partner codes; partner_admin
  `platform.admin.access`, `platform.partner.read`, `platform.partner.manage`; partner_finance_admin
  `platform.admin.access`, `platform.partner.read`, `platform.partner.ledger`. The existing
  `platform_super_admin → platform.admin.access` row (0027) is not touched. Every grantable platform role holds
  `platform.admin.access` (0027), and every admin route, `partner.admin_caller`, the admin session in
  `current-staff-context.service.ts` and 0064's `audit.authorize_platform_event` trigger
  (`PLATFORM_AUDIT_AUTHORITY_REQUIRED`) require it, so without it an account holding only a new role is refused
  everywhere.
- What `platform.admin.access` alone gives (so what a `partner_admin` or `partner_finance_admin` holds beyond its
  partner codes; `identity_review_admin` has the same today): the admin session; the overview counts; the imported
  configuration route, which then lists no row, as each row also needs its category's code (`platform.pricing.read`,
  `platform.control.read`, `platform.role.manage` or `platform.integration.read`; 0062's
  `admin_imported_customer_configuration` and policy `imported_configuration_admin`); OCR usage reads; the maintenance and portal bypass (`security.guard.ts` `enforceRuntimeControls`) on
  every host but earn. (4.5).
- `auth.admin_change_platform_role` (0064) is replaced by a version whose allowed list is the six roles plus
  `partner_admin` and `partner_finance_admin`. E1 pins the live function before replacing it at md5 `887c26b3…` (the
  full value in E1's header, measured on live `e822557e`) and uses CREATE OR REPLACE with the same signature.
  `platform_admin` stays refused. The admin-web role picker lists the two new roles.
- L2 widens `PlatformRoleCommandDto`'s role regex (`services/identity-api/src/admin/dto/admin-command.dto.ts`, which
  accepts only the six roles) to the eight, or granting either new role answers 400 before the function is called.
- support_admin gets no partner code. PENDING Q-D10 (recommended option assumed).
- Every admin route also requires `platform.admin.access`.

### 4.3 Partner codes (`partner.role_grants`, 17 rows)

| Code | Master | Field | Grants |
|---|---|---|---|
| `partner.self.read` | yes | yes | own member, services, categories, overview, activity |
| `partner.self.write` | yes | yes | own name, phone, state, city, address |
| `partner.agreement.accept` | yes | yes | read the current agreement and accept it |
| `partner.lead.read` | yes | yes | own leads (a master: also the direct team's, with their contact fields: PENDING Q-D5 (recommended option assumed)); transactions on them |
| `partner.lead.write` | yes | yes | create and edit those leads |
| `partner.earnings.read` | yes | yes | own commissions, adjustments, payments, allocations |
| `partner.report.read` | yes | yes | the seven report kinds (finance kinds own only) |
| `partner.team.read` | yes | no | direct agents: details (email and phone included), leads (contact fields included), earned totals, invitation status, agreement state; team transactions without notes or recorder. PENDING Q-D5 (recommended option assumed) |
| `partner.team.invite` | yes | no | create and invite a field agent under self; resend its invitation |
| `partner.team.write` | yes | no | agents' name, phone, state, city, address |

Master: 10 rows. Field: 7 rows. (The design's "8 + 5 = 13" counted the lines of its table, two of which hold two
codes each; the table holds one row per code.)

### 4.4 Visibility (inside the functions)

- `visible_members()`: the caller's own member, plus for a master every member whose `parent_member_id` is the caller.
  It scopes members, leads, team transactions and `scope_kind='team'` events.
- `finance_member()`: the caller's own member only. It scopes commissions, adjustments, payments, allocations,
  reversals, the finance report kinds and `scope_kind='finance'` events.
- Anything outside the scope answers 404 (never 403), so existence is not disclosed. A list filter is the one
  exception: a filter that names an id outside the scope (a `memberId` of another network on GET `/leads`) finds
  nothing, and the list answers an empty page, which discloses nothing either.
- A lead that has left the caller's view, because its member moved to another master or became independent, or the
  lead was reassigned, is not named to the caller any more. The rows the caller still sees through its own
  commissions (its override on that lead's sales, and the payments against them) show `moved: true` with `leadId` and
  `leadName` null; amounts, days and totals stay. "Moved" is read from `member_parent_history` on the Lagos day of
  reading, not the transaction day: the lead's member is neither the caller nor, on that day, one of its direct
  agents.

### 4.5 The session actor (identity-api)

On an earn. host the partner branch is the first step of `CurrentStaffContextService.resolve()`
(`current-staff-context.service.ts`), before the memberships query, the platform-authority read
(`resolvePlatformAuthority`) and the Q88-2 verified-staff check. `performLogin` needs no `identity.staff` row for a
partner (confirmed, Q-R4).
- `partner.session_member(account)` returns a row: the actor is `accountOnly: true`, `products: ['partner']`,
  `platformRoles: []`, `platformPermissions: []`, and `partner: { memberId, memberType, permissions,
  agreementAccepted, isQa }`.
- No platform authority on earn.: the actor carries no platform role or permission even when the account is a
  platform admin, and the platform-authority read is not made. The guard exempts `platform.admin.access` holders from
  maintenance mode and the provider-portal switch, so carrying it would open earn. through both (section 3, "Runtime
  controls").
- It returns no row and `partner.account_is_partner(account)` is true: 401 `PARTNER_NOT_ACTIVE` ("Your partner access
  is not active. Contact Health ID."). It is a `DomainProblem`, not an `UnauthorizedException`: a sign-in refused with
  it writes one `auth.login.refused` audit row (`details: {reason: 'partner_not_active', product: 'partner'}`), as the
  product-gate refusal does, and neither counts toward nor clears the lockout. The password was right. That needs a
  code change: `performLogin` (`auth.controller.ts`) writes `auth.login.refused` only when `isProductGateRefusal(error)`
  is true (`product-gate.ts`: `ProductNotAuthorisedProblem` or `NoActiveFacilityMembershipProblem`), and sends any
  other DomainProblem to its last branch, a `login_failed` session-audit row. L2 adds a `PartnerNotActiveProblem`
  (carrying `accountSubject` for the row, as the two do) and widens that branch of `performLogin` to admit it beside
  `isProductGateRefusal`. `isProductGateRefusal` itself is not widened: `token.service.ts` turns it into 401 "Session
  no longer fits this site" on refresh, and a refresh must answer `PARTNER_NOT_ACTIVE` (below).
- It returns no row and the account is not a partner: the generic staff 401 ("Staff account or facility membership is
  inactive"), byte-identical to every other ineligible staff login. There is no pending-invitation actor: an invitee
  who already has an account links it through the public 8.4, which takes the account's password and issues no
  session, and signs in afterwards.
- Facility memberships are ignored on earn. (Q-O11 A). A platform admin with no member row gets the generic 401.
- The actor is verified again on every request that resolves it (the access-token check, `POST /auth/refresh`,
  `GET /auth/session`). The 6.2 read functions read no `app.*` setting (6.2), so this verify needs no transaction.
- A member deactivated mid-session (its own row or its master set `inactive`): the next request that resolves the
  actor, refresh included, answers 401 `PARTNER_NOT_ACTIVE`, and a refresh issues no new tokens. A partner function
  already running when the change commits is refused by `partner.caller()` with 403 `PARTNER_NOT_ALLOWED`. The session
  is not revoked: it stays unusable while the member is inactive, and is usable again until it expires if the member
  is set `active` again. partner-web shows "Your partner access is not active. Contact Health ID." and returns to the
  sign-in page. A suspended or deleted account gets today's answer for that account.

`GET /api/v1/auth/session` on earn. returns the existing session body with `products: ['partner']` and the `partner`
object above. Guard: `@PartnerAllowed()` (deny by default) and `@RequirePartnerPermissions(...codes)` in
`src/common/decorators.ts`. A session carrying `actor.partner` is refused on any handler without `@PartnerAllowed()`.
Of the auth routes only `/auth/session` and `/auth/logout` are `@PartnerAllowed()`: `/auth/login`, `/auth/refresh`,
`/auth/otp/start`, `/auth/otp/verify` and `/auth/otp/complete` are `@Public()` already, and `/auth/service-session`
stays unmarked, because its refusal is how the other APIs refuse a partner session.

**The patient login's partner term.** A partner-only account that is suspended gets the workforce answer on the
patient login (`local-auth.provider.ts` adds `or partner.account_is_partner(account.id)` to `workforceSql`).
`workforceSql` is part of the account lookup of every patient sign-in by email, so:
- `partner.account_is_partner` checks no actor and reads no `app.*` setting. The email lookup runs outside any system
  transaction, so an actor check copied from `auth.find_patient_account` would fail every patient email sign-in.
- The term is added only while identity-api's probe has found the function:
  `to_regprocedure('partner.account_is_partner(uuid)')` is checked beside `partner.session_member(uuid)` (section 3), at
  start-up and on each later probe, and any probe error counts as absent. Without it (no EARN files, a stop point before
  the file that creates it, or a failed probe) the term is left out and the patient login answers exactly as before
  EARN-1; a partner-only account then gets the patient answer, as today.
- Once the probe has found the function, a lookup with the term that fails with SQLSTATE 3F000, 42883, 42P01 or 42501
  (for example after a rollback that drops the schema) is re-run at once without the term, in the same sign-in, and
  the probe is marked absent until a later probe finds the function again. The sign-in answers as before EARN-1.
- The undo document (section 16) restarts identity-api with the term off, so no sign-in depends on the fallback
  after a rollback.
- Health ID and phone sign-in go through `auth.find_patient_account`, not `workforceSql`, and need no partner term,
  because a patient-only account cannot become a partner login (Q-D9 A; PENDING Q-D9 (recommended option assumed)).
  L1's partner suite has a case for it: a partner account's Health ID and phone sign-in answer as before EARN-1.

A patient login never fails because the partner schema is missing.

## 5. Database: schema `partner`

### 5.1 Conventions

- `create schema partner`, owned by the applier; `revoke all on schema partner from public`; `grant usage on schema
  partner to hid_identity_runtime, hid_schema_test_runtime` (and no other role), in E1 (which creates the schema) and
  in `runtime-grants.sql`. Calling a function in a schema needs USAGE on it even when the function is SECURITY
  DEFINER, and without it identity-api's probe `to_regprocedure('partner.session_member(uuid)')` raises 42501 (it does
  not read null; tested by Rahman); identity-api reads any probe error as absent (section 3), so every route answers
  503. The grant sits beside the EXECUTE grants (section 6), as `grant usage on schema commercial` does in
  `runtime-grants.sql` and in 0158 and 0159's `do $grants$`.
- Every table: `enable` and `force row level security`, `revoke all ... from public`, no privilege for any runtime
  role, and one policy, owner-relative, in both USING and WITH CHECK:
  ```sql
  create policy partner_owner_rows on partner.<table> for all
    using ((select current_user) = (select pg_get_userbyid(c.relowner) from pg_class c
                                     where c.oid = 'partner.<table>'::regclass))
    with check ((select current_user) = (select pg_get_userbyid(c.relowner) from pg_class c
                                          where c.oid = 'partner.<table>'::regclass));
  ```
  - Not the owner's name written literally: the rehearsal's non-superuser check reassigns every object to
    `hid_synthetic_schema_owner` and runs every `database/tests` suite, and a literal name then hides every row from
    the definer functions (measured: 0 of 1,000,000 rows).
  - Exact equality, so a member of the owner role still reads 0 rows.
  - The text is the same in every environment, so each file's post-check pins every partner policy's expression by
    md5.
  - Preconditions: E2 to E5 check that `current_user` owns schema `partner` (`pg_namespace.nspowner`), not only that it
    is a member of the owner. E2 also checks that it owns `identity.sealed_qa_members` (6.2) and `identity.patients`
    (row level security is enabled there and only its owner reads every row, which the patient-only test of 6.2
    needs).
- Why owner-only RLS with scope inside the functions (Q-R2 A), not per-actor policies: the reason is functional, not
  cost. Each table family scopes differently: members, leads and team events by `visible_members()`, the ledger and
  finance events by `finance_member()`, and the duplicate check reads leads across every network, which no per-actor
  policy could allow without opening them. `visible_members()` is one level (a master and its direct agents), not a
  recursive walk.
- Tests: L1's partner suite proves each function's scope over a matrix of callers (master, its agent, another
  master's agent, an independent agent, an inactive member, a platform admin) and that every out-of-scope id answers
  404. `runtime-roles.integration.sql` gains a partner block (section 6): every partner table has row level security
  enabled and forced, exactly one policy, and an ACL that holds the owner's entry only.
- Every table has a `no_truncate` trigger. "Append-only" tables refuse UPDATE and DELETE through
  `platform.reject_mutation()` (md5-pinned). "No delete" tables refuse DELETE through it. Partial exceptions have their
  own pinned trigger function, named below.
- Ids are `uuid default gen_random_uuid()`; timestamps are `timestamptz not null default clock_timestamp()`; days are
  `date` in Africa/Lagos through `partner.lagos_day(timestamptz)`.
- Money is `bigint` kobo, NGN only. A rate is `commission_type` plus a `bigint` value: basis points 0–10000 for
  `percentage`, kobo for `fixed`. A percentage commission is `(amount_kobo * bp + 5000) / 10000` in integer arithmetic
  (round half away from zero; amounts are positive). The functions compute it in `numeric` (`div(amount_kobo::numeric
  * bp + 5000, 10000)`), which gives the same results and never overflows: in `bigint` it raises 22003 above
  922,337,203,685,477 kobo at 10000 bp. An amount or a rate value of 2^53 or more is HP400 (what a JSON number holds
  exactly), as for a service's default rate. Each row is rounded on its own, so at a 100% split a row pair can round
  above the amount (5 kobo at 5000 + 5000 bp is 3 + 3): that transaction is HP422
  `COMMISSION_TOTAL_EXCEEDS_AMOUNT`, as written.
- Emails are stored `lower(btrim(...))` and must match 0046's email regex. Comparison is equality (no `ilike`).
- Text fields are `btrim`med on write. "Not blank" means `btrim(x) <> ''`.
- Mutable tables carry `row_version bigint not null default 1`, raised by 1 on every update. The one exception is
  `agreement_versions`: its only change, activation, is one-way and guarded by its trigger (5.2), and its route is a
  POST without If-Match (section 6, "Writes").
- Foreign keys to shared tables: only `members.account_id → auth.accounts(id)` and the three lead link FKs, each
  declared inline in its CREATE TABLE (5–10 ms, no validation scan; `alter table ... add foreign key` took 107 ms on a
  50,000-row table). No FK on any `*_by_account_id` column: those values come only from the resolved caller, never
  from request JSON. The locks they take are in section 16.
- Locks: advisory `pg_advisory_xact_lock(hashtextextended('hid-partner-ledger', 0))` for the ledger and configuration
  (rules, services, member parent and status, transactions, adjustments, payments, reversals) and
  `hashtextextended('hid-partner-leads', 0)` for leads.

### 5.2 Directory and agreement tables

**`partner.settings`** (singleton, no delete)

| Column | Type | Rule |
|---|---|---|
| `id` | boolean | pk, default true, `check (id)` |
| `organization_name` | text | not null, default 'Health ID', not blank, ≤ 200 |
| `support_email` | text | not null, default '', '' or a lower-case email |
| `currency` | text | not null, default 'NGN', `check (currency = 'NGN')` |
| `agreement_required` | boolean | not null, default true |
| `row_version` | bigint | not null, default 1 |
| `updated_by_account_id` | uuid | null |
| `updated_at` | timestamptz | not null |

Seeded with its one row.

**`partner.members`** (no delete)

| Column | Type | Rule |
|---|---|---|
| `id` | uuid | pk |
| `account_id` | uuid | null, unique, FK `auth.accounts(id)` (inline, 5.1) |
| `full_name` | text | not null, not blank, ≤ 200 |
| `email` | text | not null, unique, lower(btrim), 0046 regex; the invitation address |
| `phone` | text | not null, default '', ≤ 40 |
| `member_type` | text | not null, `in ('master','field')`, immutable |
| `parent_member_id` | uuid | null, FK `partner.members(id)` |
| `state`, `city` | text | not null, default '', ≤ 100 |
| `address` | text | not null, default '', ≤ 500 |
| `notes` | text | not null, default '', ≤ 2000; admin only |
| `status` | text | not null, default 'active', `in ('active','inactive')` |
| `joined_on` | date | not null, default Lagos today |
| `is_qa` | boolean | not null, default false, immutable |
| `source` | text | not null, default 'manual', `in ('manual','qa_seed')`, immutable: `qa_seed` only from E5's QA step |
| `created_by_account_id` | uuid | null (null for the QA seed) |
| `row_version` | bigint | not null, default 1 |
| `created_at`, `updated_at` | timestamptz | not null |

- CHECK `members_parent_ck`: `parent_member_id is null or (member_type = 'field' and parent_member_id <> id)`.
- CHECK `members_qa_address_ck`: `not is_qa or identity.sealed_qa_recipient(email)` (the functions refuse first with
  HP422 `QA_ADDRESS_REQUIRED`; the CHECK is the backstop).
- CHECK `members_source_ck`: `(source = 'manual') = (created_by_account_id is not null)`.
- Trigger `partner.members_guard()` (pinned): `id`, `member_type`, `is_qa`, `source`, `created_by_account_id` and
  `created_at` never change; `account_id`
  changes only from null to a value; `email` changes only while `account_id` is null before and after the update (the
  admin correction of a mistyped invitation address, section 6.4 `admin_member_update`).
- Trigger `partner.members_hierarchy()` (pinned), fired only when `parent_member_id`, `member_type` or `status`
  changes (insert included):
  - a non-null parent must be a master with the same `is_qa`, else HP422 `PARENT_NOT_ACTIVE_MASTER`, always;
  - the parent must also be active when the row is inserted, when its parent changes, or when the row is set
    `active` (HP422 `PARENT_NOT_ACTIVE_MASTER`). Setting an agent `inactive` does not check its parent's status;
  - setting a master inactive while it has active agents is refused (HP409 `MASTER_HAS_AGENTS`) unless the same
    command has already moved them (section 6.4, `agentDisposition`).
- Index on `parent_member_id`.
- Once `account_id` is set, the account's email is authoritative everywhere (display, notifications, duplicate
  checks); `members.email` stays the invitation address.
- An `is_qa` member's `email` must pass `identity.sealed_qa_recipient(text)` (HP422 `QA_ADDRESS_REQUIRED`;
  `members_qa_address_ck`).
- An agent whose master is inactive cannot be invited, have its invitation resent, or accept one. `member_invite`,
  `invitation_resend`, `admin_member_create`, `admin_invitation_resend` and `invitation_accept` refuse HP422
  `PARENT_NOT_ACTIVE_MASTER` for it, before anything is written.

**`partner.member_parent_history`** (append-only)

| Column | Type | Rule |
|---|---|---|
| `id` | uuid | pk |
| `member_id` | uuid | not null, FK `partner.members(id)` |
| `parent_member_id` | uuid | null, FK `partner.members(id)` |
| `valid_from` | date | not null |
| `recorded_by_account_id` | uuid | null |
| `created_at` | timestamptz | not null |

One row at member creation (`valid_from = joined_on`) and one at every parent change (`valid_from` = Lagos today). The
parent on day d is the row with the greatest `valid_from <= d`, ties broken by the latest `created_at`. Index
`(member_id, valid_from)`.

**`partner.invitations`** (no delete)

| Column | Type | Rule |
|---|---|---|
| `id` | uuid | pk |
| `member_id` | uuid | not null, FK `partner.members(id)` |
| `email` | text | not null, lower(btrim): the address the secrets are bound to |
| `token_hmac` | text | not null, `~ '^[0-9a-f]{64}$'` |
| `code_hmac` | text | not null, `~ '^[0-9a-f]{64}$'` |
| `hmac_key_version` | text | not null, length 1–64 |
| `status` | text | not null, default 'pending', `in ('pending','accepted','cancelled','expired')` |
| `expires_at` | timestamptz | not null (issue time + 24 h) |
| `failed_attempts` | integer | not null, default 0, 0–5 |
| `send_count` | integer | not null, ≥ 1: this row's ordinal among the member's invitations |
| `last_sent_at` | timestamptz | null |
| `undeliverable_count` | integer | not null, default 0, ≥ 0 |
| `created_by_account_id` | uuid | not null |
| `created_by_member_id` | uuid | null, FK `partner.members(id)` (set when a master invited) |
| `accepted_account_id` | uuid | null |
| `accepted_at` | timestamptz | null |
| `row_version` | bigint | not null, default 1 |
| `created_at` | timestamptz | not null |

- Partial unique index on `member_id` where `status = 'pending'`.
- Indexes on `created_by_account_id`, `created_by_member_id`, `email`.
- Status moves only from `pending` (to `accepted`, `cancelled` or `expired`; trigger `partner.invitations_guard()`).
  An invitation past `expires_at` is set `expired` by the next function that reads it.
- A pending invitation with `failed_attempts = 5` is locked until it is resent.
- No plaintext token or code and no plain sha256 is stored. HMAC-SHA-256 with the `OTP_HMAC_KEY_B64` key over
  `'partner-invitation\0' || label || ('\0' || part)...`, hex, as `staff-invitations.service.ts` `hmac()` does: label
  `link` with parts invitation id, token; label `email-code` with parts email, code, where email is the invitation
  address as stored (`lower(btrim(...))`, normalised by identity-api the same way before hashing). The link is bound
  to the email through its invitation row, which holds it.
- identity-api generates the invitation id (`randomUUID()`, as staff invitations do) with the token and code, so it
  can compute both HMACs before the write, and passes the id to the write function (`requested_invitation_id`). On a
  resend it reads the invitation address first, in the same transaction, from the route's read function
  (`partner.member_get` or `partner.admin_member_get`: `email` of an unlinked member is the invitation address) and
  passes it as `requested_email`; the write refuses HP412 `VERSION_CONFLICT` (field `email`) when it is no longer the
  member's address. On `POST /invitations/open` the link pair needs no email, and the code pair carries its own.

**`partner.role_grants`** (append-only): `member_type text not null in ('master','field')`, `code text not null`,
primary key `(member_type, code)`. The 17 rows of 4.3.

**`partner.agreement_versions`** (no delete; trigger `partner.agreement_versions_guard()`, pinned)

| Column | Type | Rule |
|---|---|---|
| `version` | text | pk, not blank, ≤ 20, `~ '^[0-9A-Za-z][0-9A-Za-z.-]*$'` |
| `sequence` | integer | not null, unique, > 0 |
| `title` | text | not null, not blank, ≤ 200 |
| `effective_on` | date | not null |
| `body_markdown` | text | not null, not blank, btrimmed (5.1; a CHECK), so the hash is the stored body's |
| `body_sha256` | text | generated always as `partner.body_sha256(body_markdown)` stored: the internal IMMUTABLE helper of 6.1 holding `encode(sha256(convert_to(body_markdown, 'UTF8')), 'hex')` (`convert_to` is STABLE, and a generated column needs an IMMUTABLE expression); E2 refuses a database whose encoding is not UTF8 |
| `requires_reacceptance` | boolean | not null, default true |
| `is_active` | boolean | not null, default false |
| `published_by_account_id` | uuid | null (null for the seeded v1.0) |
| `published_at` | timestamptz | not null |

- The guard allows one change only: `is_active` from false to true, and only when `sequence` is greater than every
  active version's (HP409 `AGREEMENT_SEQUENCE`). An active version is never deactivated.
- Seed: version `1.0`, sequence 1, title "Aggregator Participation Agreement", `effective_on` the file's Lagos day,
  `requires_reacceptance = true`, `is_active = false` (Q-O6 A). The body is the hub's text: the body of the insert in
  D-Eminence/hid-earn `supabase/migrations/202610230006_agreement.sql` (main, read at `ed526fb`), between its two
  `$AGREEMENT$` delimiters, its placeholders included. The hub's text is 12,261 bytes, sha256
  `5acabaa37c0c09971f31817cf546484a665532e38105b6e412e0d6e0e0229aa5`. It is stored without its final line break,
  nothing else changed: 12,260 bytes, sha256 `a6881a5e94cdef20f9a94f43701b046cde27d761eaab4c0382df13399d3e4899`, the
  seeded `body_sha256`. **PENDING the owner's three edits** (the legal entity name placeholder, the notice period in
  12.1, "Draft for Legal Review" on the version line): each changes E2's seed and its sha256.

**`partner.agreement_acceptances`** (append-only)

| Column | Type | Rule |
|---|---|---|
| `id` | uuid | pk |
| `member_id` | uuid | not null, FK `partner.members(id)` |
| `account_id` | uuid | not null |
| `version` | text | not null, FK `partner.agreement_versions(version)` |
| `body_sha256` | text | not null, equal to the version's (trigger `partner.acceptances_guard()`) |
| `accepted_at` | timestamptz | not null |
| `member_type_at_acceptance` | text | not null, `in ('master','field')` |
| `reporting_master_member_id` | uuid | null, FK `partner.members(id)` |

Unique `(member_id, version)`. No IP address or user agent. PENDING Q-D7 (recommended option assumed).

**`partner.events`** (append-only)

| Column | Type | Rule |
|---|---|---|
| `id` | uuid | pk |
| `actor_kind` | text | not null, `in ('platform','partner','system')` |
| `actor_account_id` | uuid | null |
| `actor_member_id` | uuid | null, FK `partner.members(id)` |
| `scope_member_id` | uuid | null (null: admin-only), FK `partner.members(id)` |
| `scope_kind` | text | not null, `in ('team','finance')` |
| `action` | text | not null, one of section 12.3 |
| `entity_type` | text | not null |
| `entity_id` | uuid | null |
| `details` | jsonb | not null, default '{}' |
| `correlation_id` | text | null: `platform.current_correlation_id()` as `partner.record_event` writes it, the same value as the `correlation_id` of the request's `audit.events` rows. A write without a correlation id is refused (6.1), so the two never differ |
| `created_at` | timestamptz | not null |

`correlation_id` lets an investigator go from a partner event to its audit rows: `audit.list_platform_events` filters on
the subject and returns neither the account nor the details, so the admin list cannot find `system` partner rows by
actor. No index is added on `audit.events`. `details` holds ids, statuses and, for `scope_kind='finance'` only, amounts
(keys ending `Kobo`). Never free text, names, contacts or references. `partner.record_event` refuses a `Kobo` key on a
team event. Index `(scope_member_id, created_at desc)`.

**`partner.commands`** (append-only; idempotency, as `commercial.commands` without facility)

| Column | Type | Rule |
|---|---|---|
| `id` | uuid | pk |
| `account_id` | uuid | not null |
| `idempotency_key` | text | not null, `~ '^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$'` |
| `request_sha256` | text | not null, `~ '^[0-9a-f]{64}$'` |
| `command` | text | not null, `~ '^[a-z][a-z.-]{2,79}$'` |
| `resource_id` | uuid | null |
| `created_at` | timestamptz | not null |

Unique `(account_id, idempotency_key)`.

### 5.3 Leads and catalogue tables

**`partner.categories`** (no delete): `id uuid pk`, `name text not null` (not blank, ≤ 100; unique index on
`lower(name)`), `status text not null default 'active' in ('active','inactive')`, `row_version`, `created_at`,
`updated_at`. Seeded: Hospital, Clinic, Laboratory, Pharmacy, Diagnostic Centre, Medical Outreach Organization, Other
Healthcare Organization, Other Eligible Customer.

**`partner.services`** (no delete)

| Column | Type | Rule |
|---|---|---|
| `id` | uuid | pk |
| `name` | text | not null, not blank, ≤ 100, unique index on `lower(name)` |
| `description` | text | not null, default '', ≤ 500 |
| `product_code` | text | null, `in ('ehr','laboratory','pharmacy','migrate','outreach','api')` |
| `commission_type` | text | null, `in ('percentage','fixed')` |
| `default_commission_value` | bigint | null |
| `status` | text | not null, default 'active', `in ('active','inactive')` |
| `row_version` | bigint | not null, default 1 |
| `created_at`, `updated_at` | timestamptz | not null |

CHECK `services_rate_ck`: `(commission_type is null and default_commission_value is null) or (commission_type is not
null and default_commission_value is not null and default_commission_value >= 0 and (commission_type <> 'percentage' or
default_commission_value <= 10000))` (without `is not null` a type with a null value would pass, as null is not false).
Seeded with no rates, each with the hub's description, as written in D-Eminence/hid-earn
`supabase/migrations/202610230003_seed.sql` (lines 4-8): Health ID Patient Identity (null) "Connected patient
identification"; Hospital EMR (`ehr`) "Electronic medical records for hospitals"; Laboratory Management (`laboratory`)
"Laboratory workflows and results"; Pharmacy Management (`pharmacy`) "Pharmacy operations"; Medical Outreach
(`outreach`) "Community health outreach"; HID Migrate (`migrate`) "Migration into the Health ID ecosystem"; Health ID
API Integration (`api`) "Integrations with Health ID"; Other Services (null) "Other eligible Health ID services". The
names are the hub's spelling. A platform admin sets the rates (section 10).

**`partner.leads`** (the hub's facilities; no delete)

| Column | Type | Rule |
|---|---|---|
| `id` | uuid | pk |
| `name` | text | not null, not blank, ≤ 200 |
| `name_key` | text | generated `lower(regexp_replace(name, '[^[:alnum:]]', '', 'g'))` stored, computed under the C character type: E3 refuses a database whose `LC_CTYPE` is not C or whose locale provider is not libc, so only ASCII letters and digits are kept |
| `category_id` | uuid | not null, FK `partner.categories(id)` |
| `contact_person` | text | not null, default '', ≤ 200 |
| `contact_email` | text | null, lower(btrim), 0046 regex |
| `contact_phone` | text | not null, default '', ≤ 40 |
| `phone_digits` | text | generated `regexp_replace(contact_phone, '[^0-9]', '', 'g')` stored |
| `state`, `city` | text | not null, default '', ≤ 100 |
| `address` | text | not null, default '', ≤ 500 |
| `member_id` | uuid | not null, FK `partner.members(id)`: the attributed partner |
| `onboarding_status` | text | not null, default 'new', `in ('new','contacted','in_progress','onboarded','not_interested')` |
| `notes` | text | not null, default '', ≤ 2000 |
| `registered_on` | date | not null |
| `organization_id` | uuid | null, FK `identity.organizations(id)` |
| `facility_id` | uuid | null; FK `(facility_id, organization_id)` → `identity.facilities(id, organization_id)` |
| `organization_application_id` | uuid | null, FK `identity.organization_applications(id)` |
| `linked_at` | timestamptz | null |
| `linked_by_account_id` | uuid | null |
| `created_by_account_id` | uuid | null |
| `row_version` | bigint | not null, default 1 |
| `created_at`, `updated_at` | timestamptz | not null |

- CHECK `leads_link_ck`: `(organization_id is null) = (linked_at is null)` and `(facility_id is null or
  organization_id is not null)` and `(organization_application_id is null or organization_id is not null)`.
- Partial unique index on `organization_id` where not null: one partner attribution per HID organization.
- Indexes: `member_id`, `registered_on`, `name_key`, `phone_digits`.
- Onboarding status values map to the hub's labels: new "New", contacted "Contacted", in_progress "In Progress",
  onboarded "Onboarded", not_interested "Not Interested". Any transition is allowed and recorded.
- The FKs to `identity.*` are declared inline in E3's CREATE TABLE and take SHARE ROW EXCLUSIVE NOWAIT on the three
  tables (5.1; what waits: section 16).

**`partner.lead_services`**: `lead_id uuid` FK `partner.leads(id)`, `service_id uuid` FK `partner.services(id)`,
primary key both. Replaced in full on each save that carries service ids (DELETE allowed only inside the save
functions; no truncate). Its trigger `partner.lead_services_guard()` (pinned) refuses every UPDATE, and a DELETE unless
the transaction-local setting `partner.lead_services_replace` names the row's lead, which the save functions set right
before they replace a lead's services and clear right after.

**`partner.lead_status_history`** (append-only): `id uuid pk`, `lead_id uuid not null` FK, `from_status text null`,
`to_status text not null`, `changed_by_account_id uuid null`, `changed_at timestamptz not null`.

**`partner.duplicate_reviews`** (append-only): `id uuid pk`, `lead_id uuid not null` FK, `matched_lead_id uuid not
null` FK `partner.leads(id)`, `reason text not null` (btrim length 10–1000), `reviewed_by_account_id uuid not null`,
`created_at`.

### 5.4 Commission ledger tables

**`partner.commission_rules`** (no delete; trigger `partner.commission_rules_guard()`, pinned)

| Column | Type | Rule |
|---|---|---|
| `id` | uuid | pk |
| `member_id` | uuid | not null, FK `partner.members(id)`, immutable |
| `service_id` | uuid | not null, FK `partner.services(id)`, immutable |
| `commission_type` | text | not null, `in ('percentage','fixed')` |
| `commission_value` | bigint | not null, ≥ 0; ≤ 10000 when percentage |
| `rule_scope` | text | not null, `in ('direct','override')`, immutable |
| `effective_from` | date | not null |
| `status` | text | not null, default 'active', `in ('active','inactive')` |
| `created_by_account_id` | uuid | null |
| `row_version` | bigint | not null, default 1 |
| `created_at`, `updated_at` | timestamptz | not null |

Unique `(member_id, service_id, rule_scope, effective_from)`. An override rule's member must be a master (HP422
`OVERRIDE_REQUIRES_MASTER`).

**`partner.commission_rule_revisions`** (append-only): `id uuid pk`, `rule_id uuid not null` FK, `revision integer not
null` (1, 2, ...; unique `(rule_id, revision)`), `before jsonb null` (null on create), `after jsonb not null`, both
`{commissionType, commissionValue, ruleScope, effectiveFrom, status}`, `changed_by_account_id uuid null`,
`created_at`.

**`partner.transactions`** (append-only)

| Column | Type | Rule |
|---|---|---|
| `id` | uuid | pk |
| `lead_id` | uuid | not null, FK `partner.leads(id)` |
| `service_id` | uuid | not null, FK `partner.services(id)` |
| `member_id` | uuid | not null, FK: the lead's member at recording |
| `description` | text | not null, not blank, ≤ 200 |
| `amount_kobo` | bigint | not null, > 0 |
| `currency` | text | not null, default 'NGN', `= 'NGN'` |
| `transaction_date` | date | not null; not after Lagos today (checked by the function) |
| `reference` | text | null; btrimmed, at most 200, a blank one stored as null; partial unique index where not null (as stored: case counts) |
| `notes` | text | not null, default '', ≤ 2000 |
| `source` | text | not null, `= 'manual'` (nothing is imported, Q-O8 A) |
| `preview_sha256` | text | null, `~ '^[0-9a-f]{64}$'` |
| `recorded_by_account_id` | uuid | null |
| `created_at` | timestamptz | not null |

CHECK `transactions_source_ck`: `recorded_by_account_id is not null and preview_sha256 is not null`.

**`partner.commissions`** (append-only): `id uuid pk`, `transaction_id uuid not null` FK, `member_id uuid not null` FK
(beneficiary), `earning_kind text not null in ('direct','override')`, `commission_type text not null in
('percentage','fixed')`, `commission_value bigint not null >= 0` (the frozen bp or kobo), `commission_amount_kobo
bigint not null >= 0`, `source text not null = 'manual'`, `created_at`. Unique `(transaction_id, member_id,
earning_kind)`.

**`partner.commission_adjustments`** (append-only): `id uuid pk`, `commission_id uuid not null` FK, `amount_kobo bigint
not null <> 0`, `reason text not null` (btrim length 5–500), `source text not null = 'manual'`,
`recorded_by_account_id uuid`, required by CHECK, `created_at`.

### 5.5 Payment tables

**`partner.payments`** (append-only): `id uuid pk`, `member_id uuid not null` FK, `amount_kobo bigint not null > 0`,
`payment_date date not null` (not after Lagos today, checked by the function), `payment_method text not null` (btrim
length 1–60), `reference text null` (btrimmed, at most 200, a blank one stored as null; partial unique index where not
null, as stored: case counts; independent of transaction references, 5.4), `notes text not null default ''` (≤ 2000),
`source text not null in ('manual','import')`, `recorded_by_account_id uuid null` (null only for imports, CHECK),
`created_at`. No bank account or card data. PENDING Q-D2 (recommended option assumed). Read indexes: `(member_id,
payment_date)` and `(payment_date)`.

**`partner.payment_allocations`** (append-only): `id uuid pk`, `payment_id uuid not null` FK, `commission_id uuid not
null` FK, `amount_kobo bigint not null > 0`, `source text not null in ('manual','import')`, `created_at`. Unique
`(payment_id, commission_id)`; a read index on `commission_id`. An allocation's commission belongs to its payment's
member, and a payment's allocations never exceed its amount: the functions enforce both (`admin_record_payment` by
construction, `admin_import` by its checks at the end, 15.2), and no trigger does, as for the other ledger rules
(5.4).

**`partner.payment_reversals`** (append-only; Q-O5 A): `id uuid pk`, `payment_id uuid not null unique` FK, `reason
text not null` (btrimmed, length 10–1000), `reversed_by_account_id uuid not null`, `created_at`. A reversed payment and
its allocations count as zero in every derived figure; their rows stay, and lists and reports show the payment with
`reversed: true`.

### 5.6 Derived values (never stored)

For a commission c:
- `original` = `commission_amount_kobo`;
- `adjustments` = sum of its adjustments;
- `earned` = original + adjustments (never below 0 and never below allocated, enforced by `admin_adjust`);
- `allocated` = sum of its allocations whose payment is not reversed;
- `outstanding` = earned − allocated;
- `paymentStatus` = `paid` when allocated ≥ earned, `partially_paid` when allocated > 0, else `unpaid` (the hub's rule).

For a member: `earnedKobo` = sum of earned; `paidKobo` = sum of its non-reversed payments; `outstandingKobo` =
earnedKobo − the allocations to its commissions whose payment is not reversed (equal to the allocations of its own
payments, as an allocation stays with the payee, 5.5). `facilities` = count of its leads; `onboarded` = count with
`onboarding_status = 'onboarded'`.

Naming: a commission's share of payments is always `allocatedKobo` (`allocated_kobo` in SQL: `EarningRow`,
`commission_balance`, the `commission-earnings` report). `paidKobo` (`paid_kobo`) is only ever a member's payments
total (`member_totals`, `finance`, the overview `earnings`, `outstanding-balances`, the import's `totals`), which can
exceed the member's allocations while a payment is not fully allocated.

## 6. Database functions

All are `security definer`, `set search_path = pg_catalog, pg_temp`, owned by the applier. Helpers (6.1) are revoked
from public and granted to no one. The 66 functions of 6.2 to 6.4 are granted EXECUTE to `hid_identity_runtime` and
`hid_schema_test_runtime` only, beside `grant usage on schema partner` to the same two roles (5.1), in
`services/ehr-api/database/runtime-grants.sql` and in each EARN file's `do $grants$` (Q-R5 A):
- `runtime-grants.sql`: one unguarded partner block (no `to_regprocedure` guard and no role bootstrap) at the very end
  of the file, so release I's file (sha256 `16160f89…`, 152,976 bytes) stays an exact prefix of the new one. `partner`
  stays out of the schema-wide revokes, as `commercial` is. Release I's file run over a partner schema leaves its ACLs
  unchanged (tested by Rahman), so it is the bootstrap file at every stop point between EARN files.
- `runtime-roles.integration.sql`: a partner block, per file: it asks about each EARN file's functions, tables and
  grants only once that file is applied (found by its objects, as Billing's block does), so `db:verify-roles` passes at
  every stop point. Once a file is in, it checks every signature that file creates, the schema USAGE, and the table
  rules of 5.1 (row level security enabled and forced, one policy, the owner's ACL only).
- A function replaced in a later EARN file keeps its signature and is replaced with CREATE OR REPLACE, never DROP and
  CREATE: a DROP would lose its grants at a stop point. No `to_regprocedure` guard around a grant or a replacement: a
  guard would silently skip a mistyped signature.

**Errors.** SQLSTATE class `HP`. The message is the problem code; `detail` is null or JSON such as
`{"field": "reason"}` or `{"reason": "NO_ACTIVE_AGREEMENT"}`. Codes used: HP400, HP403, HP404, HP409, HP410, HP412,
HP422, HP428, HP429, HP503. (HP410, HP429 and HP503 are added to the design's list for the invitation routes and the
QA bypass.) identity-api maps HPnnn to HTTP nnn with the message as `code` (section 7).

**Writes.** Every write function of 6.3 and 6.4 takes `requested_key text, requested_sha256 text` (the request's
`Idempotency-Key` and identity-api's request hash) as its last two arguments. The writes of 6.2 (`invitation_open`,
`invitation_accept`, `invitation_send_result`, `audit_refusal`) take no key: they serve routes without one (section 8)
or run after another command. The function of a PATCH, PUT or DELETE route (section 7: those need If-Match) takes
`requested_row_version bigint`, the If-Match value for the row the route names; a mismatch is HP412
`VERSION_CONFLICT`. A POST route's function takes none (`admin_services_save`, `admin_categories_save` and
`admin_rules_save` get null on their POST). Other rows a command updates on the way take no version and are locked
`for update` by the function: the pending invitation a resend or an email correction cancels, the agents an
`agentDisposition` moves, an invitation's status, counters and `last_sent_at`, and an agreement version's activation
(#60, whose table has no `row_version`, 5.1). `admin_member_update` locks its member and those agents `for no key
update` instead: an agent's own write (`member_update`, `agreement_accept`) holds the agent's row and checks its
foreign key to the master `for key share`, and `for update` on the master would deadlock with it.

**Replays.** `partner.commands` stores the resource id only, as `commercial.commands` does. A replay (same key, same
hash) writes nothing and answers the first call's status with the resource's **current** representation and
`"replayed": true`, built the same way as a first answer. Ids in it are the first call's; state fields (`rowVersion`,
`earnedKobo`, `outstandingKobo`, `allocations`, `isActive`, a row body after a PATCH) are as of the replay, not of the
first call. Clients treat a replay as the first call's success and re-read the resource for current figures. The same
key with another hash is HP409 `IDEMPOTENCY_KEY_REUSED`. A replay shows only what the caller may still see: once a
partner's agent has left its scope (moved to another master, or made independent), a replay of the partner's
`member_update` on it answers 404 `MEMBER_NOT_FOUND`, as a first call would (4.4). So do a partner's `lead_create`
and `lead_update` replays once the lead has left the caller's scope (404 `LEAD_NOT_FOUND`). A replay whose resource
no longer exists answers the 404 a first call naming it would (`LEAD_NOT_FOUND`, `SERVICE_NOT_FOUND`,
`CATEGORY_NOT_FOUND`, `RULE_NOT_FOUND`; `TRANSACTION_NOT_FOUND` for a recorded transaction, which no first call names;
`PAYMENT_NOT_FOUND` for a recorded or reversed payment; `COMMISSION_NOT_FOUND` for an adjustment whose row is gone);
leads, services, categories, rules, transactions, adjustments, payments and reversals are never deleted, so that
happens only after an undo (E3's, E4's or E5's). A payment replay answers its allocations as recorded, and a
reversal replay its `reversedAt`.
Every write's answer carries `replayed`, `false` on a first call, the PATCH and PUT answers included (sections 9
and 10).

**Returns.** Every function of 6.3 and 6.4 returns `jsonb`, camelCase. All but six return exactly the response body
of their route (sections 9 and 10), which the service passes through unchanged. Page arguments: `requested_page
integer` (≥ 1), `requested_page_size integer` (1–200); out of range is HP400 `VALIDATION_FAILED`.

The six functions whose route sends email (`member_invite`, `invitation_resend`, `admin_member_create`,
`admin_invitation_resend`, `agreement_accept`, `admin_record_payment`; `admin_record_payment` among them, its row below
and its payment email: PENDING Q-D6 (recommended option assumed)) return an internal envelope
`{"body": {...}, "notify": {...} | null}`. identity-api commits, sends what `notify` describes (sections 8 and 11),
completes `body` where stated, and answers `body`; `notify` never reaches a client and is never logged.

| Function | `body` | `notify` |
|---|---|---|
| `member_invite`, `admin_member_create` | `{id, invitationId, invitationSent, replayed}` | first call: `{invitationId, recipient, memberType, expiresAt, sendCount}` (`recipient` the invitation address); replay: null |
| `invitation_resend`, `admin_invitation_resend` | `{invitationId, invitationSent, replayed}` | as above |
| `agreement_accept` | `{acceptanceId, version, acceptedAt, replayed}` | first call and replay: `{partner: {recipient, acceptanceId, version, title, effectiveOn, bodySha256, acceptedAt}, ops: {acceptanceId, memberId, version, acceptedAt}}` (`recipient` the account's email) |
| `admin_record_payment` | `{id, allocations, replayed}` | first call and replay: `{paymentId, recipient}` (`recipient` the payee's account email, `lower(btrim)`, or null when the member has no account: nothing is sent; rebuilt on a replay even after a reversal, so an undelivered email still goes out once and says only that a payment was recorded). PENDING Q-D6 (recommended option assumed) |

- `invitationSent` in `body` is set by the function to `last_sent_at is not null` for that invitation (so false on a
  first call). When `notify` is present identity-api replaces it with the send's outcome (true only when
  notification-api accepted the email), after recording that outcome with `partner.invitation_send_result`.
- A replay of an invitation write never sends: the first call's plaintext token and code exist only in that call, so
  `notify` is null and `invitationSent` reports whether the first send was delivered. When it is false the screens
  offer "Resend", which issues fresh secrets.
- The agreement and payment notifications are rebuilt on a replay and sent again with the same notification keys
  (section 11), so a send that failed the first time is completed and a delivered one is not repeated (the payment
  one: PENDING Q-D6 (recommended option assumed)).

### 6.1 Internal helpers (no grant)

| Function | Returns | Rule |
|---|---|---|
| `partner.lagos_day(at_time timestamptz)` | date | `(at_time at time zone 'Africa/Lagos')::date` |
| `partner.caller(required_code text, allow_without_agreement boolean default false)` | uuid (member id) | resolves `platform.current_account_id()` to an active account and an active member whose parent (if any) is active; HP403 `PARTNER_NOT_ALLOWED` when not, or when `required_code` is not in `role_grants` for the member's type; then the agreement gate (section 13) unless `allow_without_agreement`: HP428 `PARTNER_AGREEMENT_REQUIRED` with detail `{"reason": "NO_ACTIVE_AGREEMENT"}` or `{"reason": "NOT_ACCEPTED"}` |
| `partner.admin_caller(required_code text)` | uuid (account id) | `auth.account_has_platform_permission(platform.current_account_id(), 'platform.admin.access')` and the code, else HP403 `PERMISSION_DENIED`. One code per call: a function that needs two codes calls it once per code (only `admin_import`, 6.4) |
| `partner.visible_members(caller uuid)` | setof uuid | 4.4 |
| `partner.finance_member(caller uuid)` | uuid | 4.4 |
| `partner.gate_open(member uuid)` | boolean | section 13 |
| `partner.audit(action text, outcome text, resource_type text, resource_id uuid, details jsonb)` | void | section 12; HP403 `PARTNER_NOT_ALLOWED` when the request has no correlation id (identity-api always sets one) |
| `partner.record_event(actor_kind text, actor_account_id uuid, actor_member_id uuid, scope_member_id uuid, scope_kind text, action text, entity_type text, entity_id uuid, details jsonb)` | uuid | refuses a `Kobo` key on a team event; HP403 `PARTNER_NOT_ALLOWED` without a correlation id (5.2) |
| `partner.command_replay(requested_key text, requested_sha256 text, requested_command text)` | uuid (resource id) or null | HP409 `IDEMPOTENCY_KEY_REUSED` |
| `partner.command_record(requested_key text, requested_sha256 text, requested_command text, resource_id uuid)` | void | |
| `partner.invitation_issue(member uuid, invitation uuid, created_by_account uuid, created_by_member uuid, token_hmac text, code_hmac text, key_version text)` | partner.invitations | inserts the invitation with the id identity-api generated (5.2) and `email` = the member's invitation address; cancels the member's pending invitation; HP409 `ALREADY_ACCEPTED` when the member has an account; caps of 8.4: HP429 `INVITE_LIMIT` |
| `partner.resolve_rate(member uuid, service uuid, on_day date, scope text)` | table (commission_type text, commission_value bigint, rule_id uuid) | the active rule with the greatest `effective_from <= on_day` (an inactive rule is skipped, so the active one before it applies again); for `direct` only, else the service default (rule_id null); overrides never fall back; a null argument answers no row |
| `partner.override_beneficiary(member uuid, on_day date)` | uuid | the parent on that day from `member_parent_history` (Q-O9 A) |
| `partner.compute_commissions(lead uuid, service uuid, amount_kobo bigint, on_day date)` | jsonb | the preview rows and their hash (6.4, `admin_preview`); shared by preview and record |
| `partner.validate_rates()` | void | for every (member, parent on day d) pair and service, over d in {Lagos today} ∪ every rule's `effective_from` ∪ every `member_parent_history.valid_from`: direct % + override % > 10000 bp is HP422 `RATE_TOTAL_EXCEEDS_100`; an inactive historical parent is still checked. Only percentages count (a fixed amount is checked per transaction by `COMMISSION_TOTAL_EXCEEDS_AMOUNT`); members of any status. Read as date ranges (the parent, the direct rate and the override rate change only on those days, so the first day of any overlap is one of them): the same violations as reading every day, without a loop. The detail names the first violation: `{"memberId", "serviceId", "onDay"}` (a refused `member_invite` names the agent it would have made, which is not kept) |
| `partner.commission_balance(commission uuid)` | table (earned_kobo bigint, allocated_kobo bigint, outstanding_kobo bigint, payment_status text) | 5.6. E4 makes it as a stand-in, exact while no payment table exists (allocated 0, so a commission whose earned is 0 reads `paid`); E5 replaces it with the allocations of payments not reversed, and every figure built on it follows. It stays `language sql` |
| `partner.rule_json(rule uuid)` | jsonb | RuleRow (section 10), built in one place; a revision's `before` and `after` are its five keys |
| `partner.transaction_json(transaction uuid, admin_view boolean, viewer uuid default null)` | jsonb | TransactionRow (section 9), or AdminTransactionRow when `admin_view` (section 10), built in one place; with a viewer (a partner's read), a lead out of the viewer's view shows as moved (4.4) |
| `partner.earning_json(commission uuid, with_member boolean, viewer uuid default null)` | jsonb | EarningRow (section 9), its balance from `commission_balance`, with `memberId` and `memberName` when `with_member` (GET `/commissions`), built in one place; with a viewer (a partner's read), a lead out of the viewer's view shows as moved (4.4) |
| `partner.member_totals(member uuid)` | table (earned_kobo bigint, paid_kobo bigint, outstanding_kobo bigint, facilities integer, onboarded integer) | 5.6. E5 replaces E4's (paid 0) for the last time: paid and outstanding count the payments not reversed. It stays `language sql`, so every member figure of E2, E3 and E4 follows without their functions being replaced |
| `partner.payment_json(payment uuid, admin_view boolean)` | jsonb | PaymentRow (section 9), or AdminPaymentRow when `admin_view` (section 10), built in one place; allocations as recorded, oldest commission first; never the notes, the recorder or the reversal without `admin_view`; null for an unknown id |
| `partner.registrations_json(members uuid[])` | jsonb | the `registrations` of both overviews: the leads of those members registered in each Lagos month, this month and the five before, oldest first, a month with none included |
| `partner.report_rows(kind text, filters jsonb, caller uuid, admin_view boolean)` | jsonb | the `{kind, rows}` of section 9.1 for a partner (`caller` its member) or an admin (`caller` null, `admin_view`), so both have one shape |
| `partner.normalize_email(text)`, `partner.normalize_name_key(text)`, `partner.normalize_phone_digits(text)` | text | as the generated columns |
| `partner.body_sha256(body text)` | text | IMMUTABLE: `encode(sha256(convert_to(body, 'UTF8')), 'hex')`, the expression of the generated column `agreement_versions.body_sha256` (5.2) |
| `partner.member_json(member uuid, admin_view boolean)` | jsonb | MemberRow (section 9), or AdminMemberRow when `admin_view` (section 10), built in one place |
| `partner.event_json(event_row partner.events, admin_view boolean)` | jsonb | Event (section 9), with `actorAccountId`, `scopeMemberId` and `correlationId` when `admin_view` |
| `partner.duplicate_matches(name text, phone text, email text, except_lead uuid, qa_side boolean)` | setof uuid | same `name_key` AND (same non-empty `phone_digits` OR same non-empty email), across every network on the same side: only leads whose member's `is_qa` equals `qa_side` (the attributed member's), so QA smoke leads never raise `POTENTIAL_DUPLICATE` on real partners or the reverse (Q-R6). A name whose `name_key` is empty (only punctuation, or only letters outside ASCII, which the C ctype drops) matches nothing |
| `partner.identity_name_match(name text)` | boolean | the normalised name equals a normalised `identity.facilities.name`, over every facility (sealed QA and demo ones included); an empty `name_key` matches nothing (an admin hint only) |
| `partner.lead_json(lead uuid, admin_view boolean)` | jsonb | LeadRow (section 9), or AdminLeadRow when `admin_view` (section 10), built in one place |
| `partner.lead_commissions(lead uuid, member uuid)` | jsonb | the lead's commissions as EarningRow (section 9), only `member`'s when it is not null, newest transaction first. E3 makes it as a stand-in answering `[]` (no commission table yet); E4 replaces it once, through `earning_json`, so neither `lead_get` and `admin_lead_get` nor this function is replaced again (E5 replaces `commission_balance`). It passes no viewer: its lead is in the caller's view |
| trigger `partner.lead_services_guard()` | trigger | 5.3 |
| triggers `partner.members_guard()`, `partner.members_hierarchy()`, `partner.invitations_guard()`, `partner.agreement_versions_guard()`, `partner.acceptances_guard()`, `partner.commission_rules_guard()` | trigger | 5.2 to 5.4 |

### 6.2 Session and invitation functions (the writes called with actor `system:auth`; #1 to #3 check no actor)

| # | Signature | Returns | Refusals |
|---|---|---|---|
| 1 | `partner.session_member(requested_account_id uuid)` | table (member_id uuid, member_type text, permissions text[], agreement_accepted boolean, reporting_master_name text, is_qa boolean): one row only when the account is active and the member and its parent (if any) are active; else no row | none |
| 2 | `partner.account_is_partner(requested_account_id uuid)` | boolean: a member row has this `account_id`, whatever its status. Checks no actor and reads no `app.*` setting (4.5) | none |
| 3 | `partner.invitation_email(requested_invitation_id uuid)` | text: the invitation's address (`invitations.email`) whatever its status, or null when no invitation has that id. Used only by 8.4, to find the account whose password it checks; writes nothing | none |
| 4 | `partner.invitation_open(requested_invitation_id uuid, requested_token_hmac text, requested_email text, requested_code_hmac text, requested_hmac_key_version text, requested_qa_only boolean)` (`requested_qa_only` here and in #5, #33, #35) | table (outcome text, invitation_id uuid, member_type text, member_name text, inviter_name text, email text, link_required boolean, expires_at timestamptz) | see below |
| 5 | `partner.invitation_accept(requested_invitation_id uuid, requested_account_id uuid, requested_mode text, requested_qa_only boolean)` | table (member_id uuid, member_type text) | see below |
| 6 | `partner.invitation_send_result(requested_invitation_id uuid, requested_delivered boolean)` | void: sets `last_sent_at` when delivered, else adds 1 to `undeliverable_count` | HP404 `INVITATION_NOT_FOUND` |
| 7 | `partner.audit_refusal(requested_action text, requested_code text, requested_resource_id uuid)` | void: one refusal row (section 12) after a rolled-back command; runs with the refused request's actor, not `system:auth` (for the invitation actions #4 to #6 that actor is `system:auth`, and `details.partnerMemberId` is the member of the invitation given as the resource) | none |

`invitation_open`:
- Exactly one pair is given: `(requested_invitation_id, requested_token_hmac)` (the `link` HMAC over id and token,
  computable from the fragment alone) or `(requested_email, requested_code_hmac)`; otherwise HP400
  `VALIDATION_FAILED`.
- With `requested_qa_only` true and a pair that matches an invitation whose member is not QA: HP503
  `PARTNER_UNAVAILABLE`, nothing written. A pair that matches nothing answers `not_found` and counts nothing, as for an
  unknown address, so the answer never tells whether an address has a pending invitation that is not QA.
- It does not raise for the outcomes below, so the attempt counter commits. `outcome` is one of `opened`,
  `not_found`, `expired`, `used`, `locked`; only `opened` fills the other columns.
- `not_found`: no invitation, a key version other than the row's, or an HMAC mismatch. An email+code mismatch against
  the address's pending invitation adds 1 to `failed_attempts`; the fifth makes it `locked`.
- `expired`: past `expires_at` (the row is set `expired`). `used`: accepted or cancelled.
- `inviter_name` is the inviting master's `full_name`, or `settings.organization_name` when an admin invited.
- `link_required` is true when an `auth.accounts` row already uses the invitation's email.
- Audit: `partner.invitation.open` with the outcome, naming the invitation and its member whenever the call reached
  one: it matched it, counted an attempt on it, or found the address's pending invitation already locked.

`invitation_accept`:
- `requested_mode` is `new_account` (identity-api has just created the account in the same transaction: email
  verified, active, the password it set; 8.3) or `signed_in` (an existing account whose password identity-api has just
  checked in the same request; 8.4).
- Refusals, all before anything is written: HP404 `INVITATION_NOT_FOUND`; HP410 `INVITATION_EXPIRED`; HP409
  `INVITATION_USED`; HP429 `INVITATION_LOCKED`; HP503 `PARTNER_UNAVAILABLE` (QA only and not QA); HP403
  `INVITATION_EMAIL_MISMATCH` (the account's email is not the invitation's); HP409 `ACCOUNT_ALREADY_PARTNER` (another
  member has this account); HP422 `PARENT_NOT_ACTIVE_MASTER` (a field member whose master is inactive; 5.2); HP403
  `ACCOUNT_NOT_ELIGIBLE` in `new_account` mode (below) and in `signed_in` mode when:
  - the account is linked to an Identity patient and holds no role, staff record or membership (PENDING Q-D9
    (recommended option assumed));
  - the member and the account are not on the same side (Q-R6 must-fix): a QA member accepts only an account that
    `identity.sealed_qa_account()` already marks QA; a member that is not QA accepts only an account that is neither
    QA (`identity.sealed_qa_account()`) nor demo (`identity.sealed_demo_account()`). Without this a real Health ID
    employee's admin or clinician account invited at a corporate address would be sealed for good (Rahman sealed a
    `platform_super_admin` account this way on a throwaway copy, and the row cannot be deleted).
  - `new_account` mode meets the same-side rule by construction: identity-api creates the account in the same
    transaction, so it is neither QA nor demo, and only a QA member's acceptance seals it (below), which puts it on
    the member's side. The function holds identity-api to that: in `new_account` mode it refuses HP403
    `ACCOUNT_NOT_ELIGIBLE` unless the account was made in this transaction (`created_at` not before its start) and is
    bare: no role, staff record or facility membership, no patient, and neither QA nor demo. So the seal never lands
    on an account that already existed.
- Effect: `members.account_id` set; invitation `accepted` with `accepted_account_id` and `accepted_at`; in
  `new_account` mode only, a QA member's new account is added to `identity.sealed_qa_members` (`member_kind
  'account'`); in `signed_in` mode nothing is ever added there (a QA member's account is QA already); event
  `invitation.accepted`; audit `partner.invitation.accept`.
- The EARN files that create `invitation_accept` and `admin_lead_link` (6.4), and E5 (which writes
  `identity.sealed_qa_members` itself, section 14), check that `current_user` owns `identity.sealed_qa_members` and pin
  0123's helpers (`identity.sealed_qa_account`, `identity.sealed_qa_ids`, `identity.sealed_qa_recipient`,
  `identity.sealed_qa_members_not_demo`, `identity.demo_members_never_qa`) and 0098's `identity.sealed_demo_account` by
  md5. E5 also pins `identity.sealed_qa_facility` (0151's install check, which its QA step copies, section 14), and
  checks the ownership on every database, the QA tenant installed or not, as E2 does. The applier must be that owner
  itself, not a role that inherits it (stricter than 0151, on purpose):
  `invitation_accept` is SECURITY DEFINER and writes the table at run time as its own owner, which is `current_user`
  when the file runs, and 0123's policy `sealed_qa_members_owner` admits only that owner by name. No change to 0123: a new member kind would replace 0123's CHECK under ACCESS
  EXCLUSIVE, which blocks every patient read.

The 6.2 read functions (#1 to #3) check no actor and read no `app.*` setting, so identity-api's per-request verify
(4.5) and the email lookup of the patient login need no transaction.

### 6.3 Partner functions (actor: the partner's account; each calls `partner.caller(code)` first)

| # | Signature | Code (`caller`) | Route |
|---|---|---|---|
| 8 | `partner.me()` | `partner.self.read`, without agreement | GET `/me` |
| 9 | `partner.agreement_current()` | `partner.agreement.accept`, without agreement | GET `/agreement` |
| 10 | `partner.agreement_accept(requested_version text, requested_body_sha256 text, requested_key text, requested_sha256 text)` | `partner.agreement.accept`, without agreement | POST `/agreement/acceptances` |
| 11 | `partner.overview()` | `partner.self.read` | GET `/overview` |
| 12 | `partner.members_list(requested_filters jsonb, requested_page integer, requested_page_size integer)` | `partner.self.read` | GET `/members` |
| 13 | `partner.member_get(requested_member_id uuid)` | `partner.self.read` | GET `/members/:memberId` |
| 14 | `partner.member_invite(requested_member jsonb, requested_invitation_id uuid, requested_token_hmac text, requested_code_hmac text, requested_hmac_key_version text, requested_key text, requested_sha256 text)` | `partner.team.invite` | POST `/members` |
| 15 | `partner.member_update(requested_member_id uuid, requested_changes jsonb, requested_row_version bigint, requested_key text, requested_sha256 text)` | `partner.self.write` (own) or `partner.team.write` (agent) | PATCH `/members/:memberId` |
| 16 | `partner.invitation_resend(requested_member_id uuid, requested_email text, requested_invitation_id uuid, requested_token_hmac text, requested_code_hmac text, requested_hmac_key_version text, requested_key text, requested_sha256 text)` | `partner.team.invite` | POST `/members/:memberId/invitation` |
| 17 | `partner.leads_list(requested_filters jsonb, requested_page integer, requested_page_size integer)` | `partner.lead.read` | GET `/leads` |
| 18 | `partner.lead_get(requested_lead_id uuid)` | `partner.lead.read` | GET `/leads/:leadId` |
| 19 | `partner.lead_create(requested_lead jsonb, requested_service_ids uuid[], requested_key text, requested_sha256 text)` | `partner.lead.write` | POST `/leads` |
| 20 | `partner.lead_update(requested_lead_id uuid, requested_changes jsonb, requested_service_ids uuid[], requested_row_version bigint, requested_key text, requested_sha256 text)` | `partner.lead.write` | PATCH `/leads/:leadId` |
| 21 | `partner.services_list()` | `partner.self.read` | GET `/services` |
| 22 | `partner.categories_list()` | `partner.self.read` | GET `/categories` |
| 23 | `partner.earnings_list(requested_filters jsonb, requested_page integer, requested_page_size integer)` | `partner.earnings.read` | GET `/earnings` |
| 24 | `partner.transactions_list(requested_filters jsonb, requested_page integer, requested_page_size integer)` | `partner.lead.read` | GET `/transactions` |
| 25 | `partner.payments_list(requested_filters jsonb, requested_page integer, requested_page_size integer)` | `partner.earnings.read` | GET `/payments` |
| 26 | `partner.payment_get(requested_payment_id uuid)` | `partner.earnings.read` | GET `/payments/:paymentId` |
| 27 | `partner.team_performance()` | `partner.self.read` | GET `/team-performance` |
| 28 | `partner.activity_list(requested_page integer, requested_page_size integer)` | `partner.self.read` | GET `/activity` |
| 29 | `partner.report(requested_kind text, requested_filters jsonb)` | `partner.report.read` | GET `/reports/:kind` |

Rules beyond the route tables:
- `member_invite` forces `member_type='field'`, `parent_member_id` = the caller and `is_qa` = the caller's `is_qa`;
  writes the member, its first `member_parent_history` row and the
  invitation (`invitation_issue` with `requested_invitation_id`). The code HMAC is over the body's `email`, normalised.
  After the history row it runs `validate_rates()` under the ledger lock it already holds: when the caller's override
  and a service's default (the new agent's direct rate, as it has no rule yet) pass 100% together, the invite is HP422
  `RATE_TOTAL_EXCEEDS_100` and nothing is written.
- `invitation_resend`: the member must be one of the caller's direct agents (else HP404 `MEMBER_NOT_FOUND`) with no
  account (HP409 `ALREADY_ACCEPTED`); `requested_email` must equal its invitation address (HP412 `VERSION_CONFLICT`,
  field `email`); its master (the caller) must be active, which `partner.caller()` already ensures (HP422
  `PARENT_NOT_ACTIVE_MASTER` otherwise, 5.2). identity-api reads that address first with `partner.member_get` (5.2).
- `member_invite`, `invitation_resend` and `agreement_accept` return the internal envelope of section 6 ("Returns").
- `member_update` on the caller's own member takes only `fullName`, `phone`, `state`, `city`, `address`; on an agent the
  same (needs `partner.team.write`). Any other key is HP400 `VALIDATION_FAILED`.
- `lead_create` / `lead_update`: `memberId` must be in `visible_members()` (else HP404 `MEMBER_NOT_FOUND`, as for any
  out-of-scope id, 4.4) and active (HP422 `MEMBER_INACTIVE`); `lead_update` refuses a lead whose member is inactive
  (HP422 `MEMBER_INACTIVE`); for a partner, `lead_update` never changes `memberId` (HP400 `VALIDATION_FAILED`, field
  `memberId`); category active (HP422 `CATEGORY_INACTIVE`, also for an unknown id), every service active (HP422
  `SERVICE_INACTIVE`, also for an unknown id; on an update only a category that changes and a service that is added are
  checked, so ones already on the lead may stay); `registeredOn` not after Lagos today (HP422
  `DATE_IN_FUTURE`); a duplicate (`duplicate_matches` on the attributed member's side) is HP409 `POTENTIAL_DUPLICATE`
  with no detail about the other lead. The update runs the duplicate check only when name, phone or email changes. An
  onboarding status change writes `lead_status_history`. A match from `identity_name_match` adds nothing to the
  partner's answer.
- `leads_list`: the leads whose member is in `visible_members()`. Its filters (GET `/leads`, section 9):
  `onboardingStatus`, `categoryId`, `serviceId`, `memberId` (the attributed member only: a master naming an agent gets
  that agent's leads; an id outside the scope finds nothing, 4.4), `from`, `to` (on `registeredOn`) and `q` (name,
  contact person or contact email). Any other key, `status` among them, is HP400 `VALIDATION_FAILED` with the key as
  `field`.
- `lead_get`: `commissions` is `partner.lead_commissions(lead, caller)`, the caller's own only. `activity` is the team
  events whose `scope_member_id` is in `visible_members()` and whose entity is the lead or whose `details.leadId` is
  the lead, newest first, at most 50. So an event of a later file that names the lead in `details.leadId` (E4's
  `transaction.recorded`, 12.3) shows there without `lead_get` being replaced.
- `transactions_list` returns transactions whose `member_id` is in `visible_members()` plus those where a commission's
  beneficiary is the caller (override-backed); never `notes` or the recorder. A row whose lead has left the caller's
  view shows as moved (4.4).
- `team_performance`: `totalPaidKobo` is null on every row but the caller's own.
- `activity_list`: team events whose `scope_member_id` is in `visible_members()` plus finance events whose
  `scope_member_id` is the caller.
- `report`: kinds `commission-earnings`, `recorded-payments` and `outstanding-balances` are limited to
  `finance_member()`; the others to `visible_members()`.
- `overview`: `facilities`, `onboarded` and `inProgress` count the leads of `visible_members()`; `teamMembers` is a
  master's direct agents of any status, null for a field agent; `conversionBasisPoints` is `round(onboarded * 10000 /
  facilities)`, half away from zero, 0 without leads; `registrations` as `registrations_json` (6.1) over the same
  members. `earnings` is the caller's own only (Q-D5): `directKobo` and `overrideKobo` the earned (original plus
  adjustments) of its own commissions of each kind, `outstandingKobo` its `member_totals`. `recentActivity` is the
  eight newest events `activity_list` would show.
- `earnings_list`, `payments_list` and `payment_get` read the caller's own rows only (Q-D5): a master never sees an
  agent's commissions or payments. `earnings_list` is newest transaction day first; `payments_list` newest
  `paymentDate` first, reversed payments included with `reversed: true`. Another member's payment, or an unknown one, is
  HP404 `PAYMENT_NOT_FOUND`.

### 6.4 Admin functions (actor: a platform account; each calls `partner.admin_caller(code)` first)

`admin_import` (#66) needs two codes and calls `partner.admin_caller('platform.partner.ledger')` and then
`partner.admin_caller('platform.partner.manage')`, both before anything else; either refusal is HP403
`PERMISSION_DENIED`. Every other function needs one code ("read", "manage" or "ledger" below is
`platform.partner.<that>`).

| # | Signature | Code | Route |
|---|---|---|---|
| 30 | `partner.admin_overview(requested_filters jsonb)` | read | GET `/overview` |
| 31 | `partner.admin_members_list(requested_filters jsonb, requested_page integer, requested_page_size integer)` | read | GET `/members` |
| 32 | `partner.admin_member_get(requested_member_id uuid)` | read | GET `/members/:memberId` |
| 33 | `partner.admin_member_create(requested_member jsonb, requested_invitation_id uuid, requested_token_hmac text, requested_code_hmac text, requested_hmac_key_version text, requested_qa_only boolean, requested_key text, requested_sha256 text)` | manage | POST `/members` |
| 34 | `partner.admin_member_update(requested_member_id uuid, requested_changes jsonb, requested_row_version bigint, requested_key text, requested_sha256 text)` | manage | PATCH `/members/:memberId` |
| 35 | `partner.admin_invitation_resend(requested_member_id uuid, requested_email text, requested_invitation_id uuid, requested_token_hmac text, requested_code_hmac text, requested_hmac_key_version text, requested_qa_only boolean, requested_key text, requested_sha256 text)` | manage | POST `/members/:memberId/invitation` |
| 36 | `partner.admin_services_list()` | read | GET `/services` |
| 37 | `partner.admin_services_save(requested_service_id uuid, requested_service jsonb, requested_row_version bigint, requested_key text, requested_sha256 text)` | manage | POST `/services` (id and version null), PATCH `/services/:serviceId` |
| 38 | `partner.admin_categories_list()` | read | GET `/categories` |
| 39 | `partner.admin_categories_save(requested_category_id uuid, requested_category jsonb, requested_row_version bigint, requested_key text, requested_sha256 text)` | manage | POST `/categories`, PATCH `/categories/:categoryId` |
| 40 | `partner.admin_rules_list(requested_filters jsonb, requested_page integer, requested_page_size integer)` | read | GET `/commission-rules` |
| 41 | `partner.admin_rules_save(requested_rule_id uuid, requested_rule jsonb, requested_row_version bigint, requested_key text, requested_sha256 text)` | manage | POST `/commission-rules`, PATCH `/commission-rules/:ruleId` |
| 42 | `partner.admin_rule_revisions(requested_rule_id uuid)` | read | GET `/commission-rules/:ruleId/revisions` |
| 43 | `partner.admin_leads_list(requested_filters jsonb, requested_page integer, requested_page_size integer)` | read | GET `/leads` |
| 44 | `partner.admin_lead_get(requested_lead_id uuid)` | read | GET `/leads/:leadId` |
| 45 | `partner.admin_lead_create(requested_lead jsonb, requested_service_ids uuid[], requested_duplicate_reason text, requested_key text, requested_sha256 text)` | manage | POST `/leads` |
| 46 | `partner.admin_lead_update(requested_lead_id uuid, requested_changes jsonb, requested_service_ids uuid[], requested_duplicate_reason text, requested_row_version bigint, requested_key text, requested_sha256 text)` | manage | PATCH `/leads/:leadId` |
| 47 | `partner.admin_lead_link(requested_lead_id uuid, requested_organization_id uuid, requested_facility_id uuid, requested_application_id uuid, requested_row_version bigint, requested_key text, requested_sha256 text)` | manage | PUT `/leads/:leadId/customer-link` |
| 48 | `partner.admin_lead_unlink(requested_lead_id uuid, requested_row_version bigint, requested_key text, requested_sha256 text)` | manage | DELETE `/leads/:leadId/customer-link` |
| 49 | `partner.admin_preview(requested_lead_id uuid, requested_service_id uuid, requested_amount_kobo bigint, requested_transaction_date date)` | ledger | POST `/commission-previews` |
| 50 | `partner.admin_transactions_list(requested_filters jsonb, requested_page integer, requested_page_size integer)` | read | GET `/transactions` |
| 51 | `partner.admin_record_transaction(requested_transaction jsonb, requested_expected_preview_sha256 text, requested_key text, requested_sha256 text)` | ledger | POST `/transactions` |
| 52 | `partner.admin_commissions_list(requested_filters jsonb, requested_page integer, requested_page_size integer)` | read | GET `/commissions` |
| 53 | `partner.admin_adjust(requested_commission_id uuid, requested_amount_kobo bigint, requested_reason text, requested_key text, requested_sha256 text)` | ledger | POST `/commissions/:commissionId/adjustments` |
| 54 | `partner.admin_payments_list(requested_filters jsonb, requested_page integer, requested_page_size integer)` | read | GET `/payments` |
| 55 | `partner.admin_payment_get(requested_payment_id uuid)` | read | GET `/payments/:paymentId` |
| 56 | `partner.admin_record_payment(requested_payment jsonb, requested_commission_ids uuid[], requested_key text, requested_sha256 text)` | ledger | POST `/payments` |
| 57 | `partner.admin_reverse_payment(requested_payment_id uuid, requested_reason text, requested_key text, requested_sha256 text)` | ledger | POST `/payments/:paymentId/reversal` |
| 58 | `partner.admin_agreements_list()` | read | GET `/agreements` |
| 59 | `partner.admin_agreement_publish(requested_version text, requested_title text, requested_effective_on date, requested_body_markdown text, requested_requires_reacceptance boolean, requested_key text, requested_sha256 text)` | manage | POST `/agreements` |
| 60 | `partner.admin_agreement_activate(requested_version text, requested_key text, requested_sha256 text)` | manage | POST `/agreements/:version/activate` |
| 61 | `partner.admin_acceptances_list(requested_filters jsonb, requested_page integer, requested_page_size integer)` | read | GET `/acceptances` |
| 62 | `partner.admin_settings_get()` | read | GET `/settings` |
| 63 | `partner.admin_settings_put(requested_settings jsonb, requested_row_version bigint, requested_key text, requested_sha256 text)` | manage | PUT `/settings` |
| 64 | `partner.admin_events_list(requested_filters jsonb, requested_page integer, requested_page_size integer)` | read | GET `/activity` |
| 65 | `partner.admin_report(requested_kind text, requested_filters jsonb)` | read | GET `/reports/:kind` |
| 66 | `partner.admin_import(requested_document jsonb, requested_document_sha256 text, requested_key text, requested_sha256 text)` | ledger and manage | POST `/imports` |

"read", "manage" and "ledger" are `platform.partner.read`, `platform.partner.manage` and `platform.partner.ledger`.

Rules beyond the route tables:
- `admin_member_create`: a `field` member may have a parent (an active master; HP422 `PARENT_NOT_ACTIVE_MASTER`); a
  master never. The QA rules: the parent has the same `is_qa`; `isQa` true needs a QA address (HP422
  `QA_ADDRESS_REQUIRED`); with `requested_qa_only` true a non-QA member is HP503 `PARTNER_UNAVAILABLE`. An `initialRule`
  writes a `direct` percentage rule effective Lagos today (the member's `joinedOn`) and a revision, by the admin, and
  the event `rule.saved`; the audit row's details carry `ruleId` (null without one). `initialRule` absent or JSON null
  is no rule; else it is exactly `{serviceId, directPercentBasisPoints}` with an integer 0-10000, or HP400 (field
  `initialRule` for its shape, `initialRule.serviceId` or `initialRule.directPercentBasisPoints` for a value); an
  unknown service is HP404 `SERVICE_NOT_FOUND`, nothing written (an inactive one is allowed). Ends with
  `validate_rates()` under the ledger lock, after the rule. The invitation is issued with `requested_invitation_id`; the
  code HMAC is over the body's `email`, normalised.
- `admin_invitation_resend`: HP404 `MEMBER_NOT_FOUND`; HP409 `ALREADY_ACCEPTED` when the member has an account;
  `requested_email` must equal the member's invitation address (HP412 `VERSION_CONFLICT`, field `email`); HP422
  `PARENT_NOT_ACTIVE_MASTER` for a field member whose master is inactive (move it first). identity-api
  reads that address first with `partner.admin_member_get` (5.2).
- `admin_member_create`, `admin_invitation_resend` and `admin_record_payment` return the internal envelope of section
  6 ("Returns"; `admin_record_payment`'s: PENDING Q-D6 (recommended option assumed)).
- `admin_member_update`: a parent or status change writes `member_parent_history` (parent) and runs
  `validate_rates()` under the ledger lock. Setting a master `inactive` while it has active agents needs
  `agentDisposition` (`{"action": "reassign", "masterId": uuid}` or `{"action": "independent"}`), applied to every
  active agent in the same transaction with their history rows; without it HP409 `MASTER_HAS_AGENTS`.
- `admin_member_update` with `email` (correcting a mistyped invitation address; admin only, partners cannot): refused
  HP409 `ALREADY_ACCEPTED` once the member has an account (the account's email is then authoritative and changes
  through Identity's email-change flow); HP409 `EMAIL_IN_USE` when another member has the address; the QA address
  rule above for an `is_qa` member (`members_qa_address_ck`). The new address is stored
  `lower(btrim)`. The member's pending invitation, if any, is set `cancelled` in the same transaction (event
  `invitation.cancelled`; its secrets were bound to the old address), and the admin then resends to the new address.
  The per-address cap of 8.4 counts the new address afresh; the per-inviter caps still count the cancelled
  invitation. Event `member.updated` carries `{"emailChanged": true}`, never either address.
- `admin_services_save` and `admin_rules_save` end with `validate_rates()`. `admin_rules_save` writes a revision every
  time, even for a PATCH that changes nothing, and raises `rowVersion`. A duplicate `(member, service, scope,
  effectiveFrom)` is HP409 `RULE_EXISTS`; a duplicate service or category name is HP409 `NAME_IN_USE`. A rule's day
  may be past or future, and its member or service inactive; a create names `memberId`, `serviceId`, `ruleScope`,
  `commissionType`, `commissionValue`, `effectiveFrom` and optionally `status`; a PATCH only `commissionType`,
  `commissionValue`, `effectiveFrom` and `status` (the others are immutable, 5.4: HP400 with the field), and a
  percentage above 10000 after the PATCH is HP400 `commissionValue` (a PATCH from fixed to percentage keeps the value
  unless it names one). Its event `rule.saved` carries `{created, revision, ruleScope, status}`; its audit row
  `{partnerMemberId, ruleId, revision, created}`.
- `admin_rules_list`'s filters: `includeQa`, `memberId`, `serviceId`, `ruleScope`, `status`; by member name, service
  name, scope and the newest day first. `admin_transactions_list`'s: `includeQa` (transactions whose member is QA left
  out by default), `memberId` (the transaction's member), `leadId`, `serviceId`, `from`, `to` (on the transaction day)
  and `q` (description or reference). `admin_commissions_list`'s: `includeQa` (QA beneficiaries left out by default),
  `memberId` (the beneficiary), `paymentStatus`, `from`, `to` (on the transaction day, as section 9 reads a list's
  date; the `commission-earnings` report keeps the commission's created day, 9.1). Any other key is HP400.
- `admin_leads_list`: every lead, those of QA members only with `includeQa`. Its filters (GET `/leads`, section 10):
  `includeQa`, `memberId` (the attributed member only, not its agents' leads, as the partner list reads it),
  `onboardingStatus`, `categoryId`, `serviceId`, `q`, `from` and `to`. It takes no `status`: a lead's status is
  `onboardingStatus` (HP400 `VALIDATION_FAILED`, field `status`).
- `admin_lead_get`: `commissions` is `partner.lead_commissions(lead, null)`, every member's. `activity` is every event
  whose entity is the lead or whose `details.leadId` is the lead, with no scope, newest first, at most 50.
- `admin_lead_create` / `admin_lead_update`: as the partner versions, any member, `memberId` may change (reassign). A
  lead stays on one side (Q-R6): a reassignment goes only to a member with the same `is_qa` as the lead's current member
  (HP422 `QA_SIDE_MISMATCH`), and the duplicate check runs on that side only (6.1). A duplicate is allowed only with
  `requested_duplicate_reason` of at least 10 characters after trimming; one `duplicate_reviews` row per match; without
  it HP409 `POTENTIAL_DUPLICATE` with detail `{"matchedLeadIds": [...]}` (admins only, so the console can show what to
  review; a partner's 409 has no detail). A reason over 1000 characters is HP400 (field `duplicateReviewReason`); a
  reason with no match is ignored. Without a reassignment `admin_lead_update` does not check the member's status, so an
  inactive agent's lead can be annotated or moved. The answer carries `identityNameMatch`.
- `admin_lead_link`, in this order: the organization exists (HP404 `ORGANIZATION_NOT_FOUND`); a facility must exist and
  be the organization's (HP422 `LINK_MISMATCH`, field `facilityId`); an application must exist (HP422 `LINK_MISMATCH`,
  field `applicationId`), be `approved` (HP422 `APPLICATION_NOT_APPROVED`) and be of that organization, and of the
  facility given when it names one (HP422 `LINK_MISMATCH`, field `applicationId`); the organization is not attributed
  to another lead (HP409 `ORGANIZATION_ALREADY_ATTRIBUTED`); the organization and a facility given are on the lead's
  side (Q-R6): a QA member's lead links only to an organization in `identity.sealed_qa_ids('organization')` (0123's
  helper over `identity.sealed_qa_members`, pinned by md5, 6.2; the table itself is not read directly), any other lead
  only to one not in it, and the same for a facility and `identity.sealed_qa_ids('facility')` (a sealed QA facility can
  sit in an organization that is not sealed) (HP422 `QA_SIDE_MISMATCH`). A linked lead is relinked in place.
  `admin_lead_unlink` clears the five link columns (`linked_by_account_id` with the four others); a lead with no link
  answers its row unchanged, with no event (the command and its audit row are recorded). Both write events whose
  details are empty: the ids go in the admin audit row only, as a partner reads the events.
- `admin_preview` and `admin_record_transaction` refuse, in this order: the lead unknown (HP404 `LEAD_NOT_FOUND`); a
  date after Lagos today (HP422 `DATE_IN_FUTURE`, field `transactionDate`); a service not among the lead's services,
  unknown or inactive (HP422 `SERVICE_NOT_ON_LEAD`, field `serviceId`); the lead's member inactive (HP422
  `MEMBER_INACTIVE`); no direct rate and no service default (HP422 `NO_DIRECT_RATE`); total commissions above the
  amount (HP422 `COMMISSION_TOTAL_EXCEEDS_AMOUNT`; equal is allowed). The override row exists when
  `override_beneficiary(member, date)` has an override rule for the service on that date, even if that master is now
  inactive (Q-O9 A); a rule of 0 gives a 0-kobo row. A preview takes no lock and writes no audit row of its own.
- Preview hash: `previewSha256 = encode(sha256(convert_to(doc::text, 'UTF8')), 'hex')` where `doc` is the jsonb
  `{"leadId", "serviceId", "amountKobo", "transactionDate", "rows": [{"memberId", "earningKind", "commissionType",
  "commissionValue", "commissionAmountKobo"}, ...]}` with rows ordered `direct` then `override`. Clients echo it; they
  never compute it.
- `admin_record_transaction` takes the ledger lock, then holds the lead `FOR SHARE` (so the member it records is the
  committed one and a reassignment waits for it), recomputes, and refuses a different hash with HP409 `PREVIEW_STALE`
  (nothing written); `reference` in use is HP409 `REFERENCE_IN_USE`. The expected hash travels as its own argument:
  lowercase hex only, else HP400 field `expectedPreviewSha256` (also when the body carries it), never `PREVIEW_STALE`.
  It writes the transaction, its commissions (direct first), a team event `transaction.recorded` with `{leadId,
  serviceId}` (no amount) and one finance event `commission.created` per row with `{transactionId, earningKind,
  commissionAmountKobo}`, scoped to the beneficiary; its audit row holds ids, the amount and the number of rows, never
  the description, notes or reference.
- `admin_adjust`: the new earned must not fall below allocated (HP422 `ADJUSTMENT_BELOW_ALLOCATED`); a reason whose
  `btrim` is under 5 characters is HP422 `REASON_TOO_SHORT` with detail `{"field": "reason", "minLength": 5}`, which
  identity-api answers as 422 with `errors: [{field: "reason", messages: ["Give a reason of at least 5
  characters."]}]` (design defect 15: "returned as an HP422 field error"). The DTO checks only that `reason` is a
  string of at most 500 characters, so the minimum is never a 400. In this order: the request's own checks (HP400
  `commissionId`; `amountKobo` null, 0, or 2^53 or more either way; `reason` null or over 500), then `REASON_TOO_SHORT`, both
  before the ledger lock; then HP404 `COMMISSION_NOT_FOUND` (a QA member's commission is found) and
  `ADJUSTMENT_BELOW_ALLOCATED` (field `amountKobo`). It writes the adjustment (the reason btrimmed), the finance event
  `adjustment.recorded` `{commissionId, amountKobo}` for the beneficiary, the audit row (ids and the amount, never the
  reason) and the command.
- `admin_record_payment`: member exists; `paymentDate` not after Lagos today (HP422 `DATE_IN_FUTURE`); eligible
  commissions are the member's with outstanding > 0, all of them (FIFO by `commissions.created_at, id`) or the given
  ids in that same order; a given id that is not the member's or has nothing outstanding is HP422
  `COMMISSION_NOT_ELIGIBLE`; an amount above the eligible outstanding is HP422 `PAYMENT_EXCEEDS_OUTSTANDING`; the
  amount is allocated in full. `reference` in use is HP409 `REFERENCE_IN_USE`. Made exact:
  - The body is exactly `memberId`, `amountKobo` (an integer from 1 to 2^53 − 1), `paymentDate` (`YYYY-MM-DD`),
    `paymentMethod` (1–60 after btrim) and optionally `reference` (at most 200 after btrim; null or blank is none) and
    `notes` (at most 2000 after btrim); any other key is HP400 with that key as `field`. So is `commissionIds`: the
    selection travels as its own argument, `requested_commission_ids`, as E4's expected preview hash does. A selection
    that is empty, holds a null or repeats an id is HP400 `commissionIds`; a null argument (none given) means every
    eligible commission.
  - In this order: those HP400s; the ledger lock; HP404 `MEMBER_NOT_FOUND` (a member of any status, a QA one too:
    the money was paid outside HID); `DATE_IN_FUTURE` (field `paymentDate`); `COMMISSION_NOT_ELIGIBLE`, detail
    `{"field": "commissionIds", "commissionId": "<the first ineligible in FIFO order, unknown ids last>"}` (admins
    only); `PAYMENT_EXCEEDS_OUTSTANDING` (field `amountKobo`); `REFERENCE_IN_USE`.
  - Each eligible commission in FIFO order takes the smaller of its outstanding and what remains, until nothing
    remains. A selected commission reached after that gets no row; the answer's `allocations` lists those that did.
  - Events: `payment.recorded` `{amountKobo, allocations}` (the number of rows), then one `allocation.recorded`
    `{paymentId, commissionId, amountKobo}` per row, in FIFO order, all scoped to the payee. The audit row holds ids,
    the amount and the number of rows, never the method, reference or notes.
- `admin_reverse_payment`: HP409 `PAYMENT_ALREADY_REVERSED`; a reason whose `btrim` is under 10 characters is HP422
  `REASON_TOO_SHORT` with detail `{"field": "reason", "minLength": 10}`, answered as for `admin_adjust` (the DTO
  checks a string of at most 1000 characters). In this order: HP400 `paymentId` or `reason` (null, or over 1000 after
  btrim), then `REASON_TOO_SHORT`, both before the ledger lock; then HP404 `PAYMENT_NOT_FOUND` (a QA payment is found)
  and `PAYMENT_ALREADY_REVERSED`. It writes the reversal (the reason btrimmed), the finance event `payment.reversed`
  `{reversalId, amountKobo}` for the payee (no reason), the audit row (ids and the amount) and the command, whose
  resource is the payment.
- `admin_payments_list`'s filters: `includeQa` (payments whose payee is QA left out by default), `memberId` (the
  payee), `from`, `to` (on `paymentDate`) and `q` (the reference or the method, case-insensitive); newest
  `paymentDate` first. Any other key is HP400. `admin_payment_get` finds any payment, a QA one too.
- `admin_overview` takes only `includeQa`. Its counts, earnings and registrations are over every member (QA members
  and their leads left out by default); `aggregatorPerformance` is the 10 members with the highest `earnedKobo` (ties
  by name, then id). The full list is the `aggregator-performance` report.
- `admin_agreement_publish`: version taken HP409 `AGREEMENT_VERSION_EXISTS`; `sequence` = the greatest + 1; inactive.
- `admin_agreement_activate`: HP404 `AGREEMENT_NOT_FOUND`; HP409 `AGREEMENT_ALREADY_ACTIVE`; HP409
  `AGREEMENT_SEQUENCE` when an active version has a higher sequence.
- `admin_import`: section 15.

## 7. API conventions and problems

- Module `services/identity-api/src/partner/`: `partner-invitations.controller.ts` and `partner.controller.ts`
  (audited by the interceptor as `system` rows, never `@NoAudit()`; 12.1), `partner-admin.controller.ts`
  (`@AuditAction('admin.partner.….request')` on every handler, 12.1), services, DTOs,
  `partner-invitation-secrets.ts`, `partner-session.ts`, `partner-notifications.ts`.
- Partner routes run with `accountOnlyContext(request)` (no facility; purpose `healthcare-operations`). Admin routes run
  in `withPlatformTransaction`.
- Writes in sections 9 and 10 need the CSRF check and `Idempotency-Key` (`^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$`).
  `POST /commission-previews` writes nothing and needs no key. PATCH, PUT and DELETE need `If-Match: <rowVersion>`. A
  replayed write answers its first status with the resource's current representation and `"replayed": true` (section
  6, "Replays"). The invitation routes of section 8 take no `Idempotency-Key` (8.2 to 8.4 say why).
- Problems are `application/problem+json`: `{type, title, status, detail, instance, correlationId, code, errors?}`
  plus extension members where named (`reason`). Screens branch on `code`.
- Money is integer kobo in JSON numbers (`...Kobo`). Rates are `{commissionType, commissionValue}`: basis points for
  `percentage`, kobo for `fixed`. Days are `YYYY-MM-DD` (Lagos). Instants are ISO 8601 UTC.
- Lists answer `{items: [...], page, pageSize, total}`; query `page` (default 1) and `pageSize` (default 50, max 200).
- A database failure other than an HP code: 503 `PARTNER_UNAVAILABLE`, logged with its SQLSTATE only.
- On refusal of a write, identity-api calls `partner.audit_refusal(action, code, resourceId)` after the rollback.

Common problems (every route that can raise them):

| HTTP | Code | When |
|---|---|---|
| 400 | `VALIDATION_FAILED` | DTO or HP400; `errors: [{field, messages}]` |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | missing or malformed key on a write |
| 401 | (existing session codes) | not signed in |
| 401 | `PARTNER_NOT_ACTIVE` | sign-in or session: member row inactive or parent inactive |
| 403 | `PARTNER_NOT_ALLOWED` | partner route: missing code, inactive chain, or a non-partner session |
| 403 | `PERMISSION_DENIED` | admin route: missing platform code |
| 404 | `<THING>_NOT_FOUND` | not found or outside the caller's scope |
| 409 | `IDEMPOTENCY_KEY_REUSED` | same key, other request |
| 412 | `VERSION_CONFLICT` | If-Match is not the current `rowVersion`; on a resend, the invitation address changed since it was read (field `email`) |
| 428 | `IF_MATCH_REQUIRED` | PATCH, PUT or DELETE without If-Match |
| 428 | `PARTNER_AGREEMENT_REQUIRED` | the agreement gate; extension `reason`: `NO_ACTIVE_AGREEMENT` or `NOT_ACCEPTED` |
| 503 | `PARTNER_UNAVAILABLE` | flag off for a non-QA caller, schema missing, or database failure. Browsers receive the gateway's 503 `UPSTREAM_UNAVAILABLE` instead (section 3, "Through the gateway"); screens branch on the status |

Domain problems:

| HTTP | Code | Raised by (function / route) |
|---|---|---|
| 403 | `ACCOUNT_NOT_ELIGIBLE` | `invitation_accept` signed_in: patient-only account (PENDING Q-D9 (recommended option assumed)); member and account not on the same side (QA member and an account that is not QA, or a member that is not QA and a QA or demo account; Q-R6). new_account: an account not made in this transaction, or one with a role, staff record, membership or patient, or a QA or demo one (6.2) |
| 403 | `INVITATION_EMAIL_MISMATCH` | `invitation_accept`: account email is not the invitation's |
| 404 | `INVITATION_NOT_FOUND` | `invitation_open` (`not_found`), `invitation_accept`, `invitation_send_result` |
| 404 | `MEMBER_NOT_FOUND` | member reads and writes, resend, payment member |
| 404 | `LEAD_NOT_FOUND` | lead reads and writes, preview, transaction |
| 404 | `SERVICE_NOT_FOUND`, `CATEGORY_NOT_FOUND`, `RULE_NOT_FOUND` | catalogue and rule writes |
| 404 | `TRANSACTION_NOT_FOUND` | a replay of `admin_record_transaction` whose transaction no longer exists (only after E4's undo; section 6, "Replays") |
| 404 | `COMMISSION_NOT_FOUND` | `admin_adjust`, and its replay once the adjustment is gone (only after an undo) |
| 404 | `PAYMENT_NOT_FOUND` | payment reads (another member's payment too), reversal, and a payment or reversal replay once the payment is gone (only after an undo) |
| 404 | `NO_ACTIVE_AGREEMENT` | `agreement_current` |
| 404 | `AGREEMENT_NOT_FOUND` | `admin_agreement_activate` |
| 404 | `ORGANIZATION_NOT_FOUND` | `admin_lead_link` |
| 404 | `REPORT_NOT_FOUND` | unknown report kind |
| 409 | `INVITATION_USED` | `invitation_open` (`used`), `invitation_accept` |
| 409 | `LINK_REQUIRED` | POST `invitations/accept` when an account already uses the email |
| 409 | `ALREADY_ACCEPTED` | resend for a member with an account; admin `email` change once the member has an account |
| 409 | `ACCOUNT_ALREADY_PARTNER` | `invitation_accept` |
| 409 | `EMAIL_IN_USE` | member create or invite, admin `email` change: another member already has the email |
| 409 | `POTENTIAL_DUPLICATE` | lead create or update |
| 409 | `MASTER_HAS_AGENTS` | `admin_member_update` |
| 409 | `NAME_IN_USE` | service or category save |
| 409 | `RULE_EXISTS` | `admin_rules_save` |
| 409 | `ORGANIZATION_ALREADY_ATTRIBUTED` | `admin_lead_link` |
| 409 | `PREVIEW_STALE` | `admin_record_transaction` |
| 409 | `REFERENCE_IN_USE` | transaction or payment reference |
| 409 | `PAYMENT_ALREADY_REVERSED` | `admin_reverse_payment` |
| 409 | `AGREEMENT_NOT_CURRENT` | `agreement_accept`: the version is not the current one |
| 409 | `AGREEMENT_ALREADY_ACCEPTED` | `agreement_accept` with a new key for a version already accepted |
| 409 | `AGREEMENT_VERSION_EXISTS`, `AGREEMENT_ALREADY_ACTIVE`, `AGREEMENT_SEQUENCE` | publish, activate |
| 409 | `IMPORT_NOT_ALLOWED` | `admin_import` once a non-QA member exists |
| 410 | `INVITATION_EXPIRED` | `invitation_open` (`expired`), `invitation_accept` |
| 413 | `PAYLOAD_TOO_LARGE` | identity-api's route parser for `POST /imports`: a body above 1 MiB (15.2). Above the same limit the gateway's own 413 comes first, so a browser gets nginx's answer, not this problem |
| 422 | `AGREEMENT_HASH_MISMATCH` | `agreement_accept`: `bodySha256` is not the version's |
| 422 | `PARENT_NOT_ACTIVE_MASTER` | member create or update; invite, resend or accept for a field member whose master is inactive (5.2) |
| 422 | `QA_ADDRESS_REQUIRED` | QA member without a QA address |
| 422 | `QA_SIDE_MISMATCH` | `admin_lead_update` reassigning a lead to a member on the other side, `admin_lead_link` to an organization on the other side (Q-R6) |
| 422 | `REASON_TOO_SHORT` | `admin_adjust` (under 5), `admin_reverse_payment` (under 10); `errors` names `reason` |
| 422 | `MEMBER_INACTIVE` | lead attribution, preview, transaction |
| 422 | `CATEGORY_INACTIVE`, `SERVICE_INACTIVE` | lead save |
| 422 | `DATE_IN_FUTURE` | lead `registeredOn`, transaction or payment date |
| 422 | `OVERRIDE_REQUIRES_MASTER` | override rule for a field member |
| 422 | `RATE_TOTAL_EXCEEDS_100` | `validate_rates()` after any rate, service, parent or status change |
| 422 | `SERVICE_NOT_ON_LEAD` | preview, transaction |
| 422 | `NO_DIRECT_RATE` | preview, transaction |
| 422 | `COMMISSION_TOTAL_EXCEEDS_AMOUNT` | preview, transaction |
| 422 | `ADJUSTMENT_BELOW_ALLOCATED` | `admin_adjust` |
| 422 | `COMMISSION_NOT_ELIGIBLE` | `admin_record_payment` selected id |
| 422 | `PAYMENT_EXCEEDS_OUTSTANDING` | `admin_record_payment` |
| 422 | `LINK_MISMATCH`, `APPLICATION_NOT_APPROVED` | `admin_lead_link` |
| 422 | `REPORT_TOO_LARGE` | a report above 10 000 rows (narrow the filters) |
| 422 | `IMPORT_INVALID` | identity-api, before `admin_import`: a number in `document` that is not an integer of absolute value below 2^53 (15.2); `admin_import`: an unknown name, CHECK, uniqueness or reference failure (15.2). `errors` names the first failing path |
| 422 | `IMPORT_SHA_MISMATCH` | identity-api, before `admin_import`: the JCS hash of `document` is not `documentSha256` (15.2) |
| 429 | `INVITATION_LOCKED` | `invitation_open` (`locked`), `invitation_accept` |
| 429 | `INVITE_LIMIT` | invite, create or resend over a cap of 8.4 |

## 8. Routes: invitations

`@Controller('commercial/partner/invitations')`, not `@NoAudit()`: every request is audited by the interceptor as a
`system` row (12.1). All three routes are `@Public()`. The Origin is checked against `CORS_ORIGINS`. None of these
routes takes an `Idempotency-Key`; each says why a retry is safe without one.

### 8.1 The link and the secrets

- identity-api makes a 32-byte token (base64url, 43 characters) and an 8-digit code per invitation, and passes only
  their HMACs (5.2) to the database.
- Link: `<earn origin>/invitation#<invitationId>.<token>`. The secret is in the fragment, never the query string. The
  earn origin is fixed by deployment (section 11), never taken from a request.
- Acceptance cookie: `hid_partner_invitation`, host-only, `Secure`, `HttpOnly`, `SameSite=Strict`,
  `Path=/api/v1/commercial/partner/invitations`, 30 minutes. Value `<invitationId>.<expiresAtEpochSeconds>.<hmac>`
  with label `session` over the invitation id and expiry (no database row). Only 8.3 and 8.4 read it: it never reaches
  sign-in, refresh or any other request, and no session depends on it (4.5).
- partner-web restarts from the link or the code (8.2) once 30 minutes have passed since 8.2 answered, rather than
  sending an expired cookie.

### 8.2 `POST /api/v1/commercial/partner/invitations/open`

`@Public()`. Body, one of:
```json
{ "invitationId": "uuid", "token": "43 base64url chars", "turnstileToken": "...", "turnstileAction": "partner-invitation" }
{ "email": "<the invitation address>", "code": "12345678", "turnstileToken": "...", "turnstileAction": "partner-invitation" }
```
200, and the acceptance cookie:
```json
{ "invitationId": "uuid", "memberType": "master", "memberName": "string", "inviterName": "string",
  "email": "<the invitation address>", "expiresAt": "instant", "needsPassword": true, "linkRequired": false }
```
`needsPassword` is `!linkRequired`: true, the screen asks for a new password (8.3); false (`linkRequired`), it asks for
the password of the account that already uses the address (8.4). Problems: 404 `INVITATION_NOT_FOUND` (also every
email+code mismatch, counted), 410 `INVITATION_EXPIRED`, 409 `INVITATION_USED`, 429 `INVITATION_LOCKED`, 503
`PARTNER_UNAVAILABLE`, the Turnstile problems. Function 4. No `Idempotency-Key`: it creates nothing; a retry is another
attempt, counted like the first.

### 8.3 `POST /api/v1/commercial/partner/invitations/accept`

`@Public()`, new address only. Body `{ "password": "string" }` (at least 12 characters, and Identity's password policy)
plus the cookie. identity-api creates the account and calls function 5 with `new_account` in one transaction. 200
`{ "accepted": true }`; the cookie is cleared; no session is issued. Problems: 409 `LINK_REQUIRED`, 400
`VALIDATION_FAILED` (`password`), and function 5's. No `Idempotency-Key`: the invitation is single use, so a retry
after a success answers 409 `INVITATION_USED`, which the screen shows as "Already accepted: sign in".

### 8.4 `POST /api/v1/commercial/partner/invitations/accept-signed-in`

`@Public()`, an address that an account already uses (Q-O11 A: the same HID login, linked). The account proves itself
with its password in this request; no session is issued, before or after. Body plus the cookie:
```json
{ "password": "string", "turnstileToken": "...", "turnstileAction": "partner-invitation" }
```
1. The Turnstile token is verified for `partner-invitation`, and the cookie's HMAC is checked. A missing or forged
   cookie: 401 "Invalid credentials" (the staff login's generic answer), nothing counted, as no account is known.
2. `partner.invitation_email(invitation)` (function 3) gives the address; null: 401 "Invalid credentials", nothing
   counted.
3. An authentic cookie past its 30 minutes: 401 "Invalid credentials", and the attempt counts toward the lockout of
   that address, as a failed staff sign-in does (Q-R4).
4. The password is checked as the password stage of a staff sign-in checks it (`local-auth.provider.ts`): the same
   principal key (`loginPrincipalKey(address, 'staff')`), the same lockout and the same answers. A wrong password, a
   locked account or any other refusal of that stage is 401 "Invalid credentials" and counts as a staff sign-in
   failure does (`recordLoginFailure`).
5. With the password right: function 5 with `signed_in` and that account, in one transaction. 200
   `{ "accepted": true }`; the cookie is cleared. The partner then signs in on earn. with `POST /api/v1/auth/login`.

Problems: the 401s above, 403 `ACCOUNT_NOT_ELIGIBLE` (patient-only account: PENDING Q-D9 (recommended option assumed);
not on the member's side: Q-R6), 422 `PARENT_NOT_ACTIVE_MASTER`, the Turnstile problems, and function 5's. No
`Idempotency-Key`: single use, as 8.3; a retry after a success answers 409 `INVITATION_USED`. No CSRF token: the route
reads no session cookie, and the Origin is checked (above).

Why this route and not a signed-in one (Q-R4 offered both): a signed-in accept needed a pending-invitation actor whose
cookie had to reach sign-in, refresh and every request through the token service and the guard, or a refresh would
drop it to the generic 401. This route needs none of that: no new actor kind, no session for a non-member on earn., no
token-service change, `@PartnerAllowed()` stays on two auth routes (4.5), and nothing else in the contract needs a
signed-in non-member. The account still proves itself with its password, under the login's Turnstile and lockout. The
path, the registry id and the mode name `signed_in` are kept (Q-O11 A's "signed-in accept route"). `@FacilityOptional()`
(Q-R4) is moot while the route is `@Public()`, which the guard passes before its facility check; if it is ever put
behind the guard it needs `@FacilityOptional()`, or the guard answers 400 `FACILITY_REQUIRED`.

**Caps** (0115 F, enforced by `invitation_issue`): at most 3 invitation emails per address in 24 h; per inviter
(account, or member when a master invites) at most 50 pending invitations and 30 sent in 24 h; an inviter's sending
pauses after 10 undeliverable results (the sum of `undeliverable_count` over its invitations of the last 30 days).
Over any cap: 429 `INVITE_LIMIT`. The 50 pending does not bind while invitations expire in 24 hours: an invitation
that has not expired was issued in the last 24 hours, so an inviter never holds more pending invitations than the 30
it may send in 24 hours. It stays as a backstop.

**Send.** After the command commits, identity-api calls notification-api `partner-invitation` (section 11) with the
function's `notify` (section 6, "Returns": `recipient`, `memberType`, `invitationId`, `expiresAt`) plus the plaintext
token and code it generated for this call, under key `partner-invitation:<invitationId>:<sendCount>`, then records
the outcome with `partner.invitation_send_result` in a second transaction, and answers `invitationSent` with that
outcome. A failed send leaves the invitation pending; the response says `invitationSent: false` and the screens offer
"Resend". A replay sends nothing (section 6).

**Sign-in and recovery** use the existing routes: `POST /api/v1/auth/login` (`turnstileAction: "partner-login"`),
`GET /api/v1/auth/session`, `POST /api/v1/auth/refresh`, `POST /api/v1/auth/logout`, `POST /api/v1/auth/otp/start`,
`/verify` and `/complete` with purpose `PASSWORD_RESET` and `turnstileAction: "partner-reset"` (audience `staff`). No
MFA route (Q-O3 A).

## 9. Routes: partner

`@Controller('commercial/partner') @FacilityOptional() @AccountOnlyAllowed() @PartnerAllowed()`, not `@NoAudit()`: every
request is audited as a `system` row, by the interceptor or, when the guard refuses it, by the guard (12.1). Base path `/api/v1/commercial/partner`. Every route
needs a partner session with the code named; every route except `/me`, `/agreement` and `/agreement/acceptances` also
passes the agreement gate (428 `PARTNER_AGREEMENT_REQUIRED`).

Shared shapes:
```ts
type Kobo = number; type Day = string; type Instant = string;
type Rate = { commissionType: 'percentage' | 'fixed'; commissionValue: number };
type InvitationStatus = 'pending' | 'accepted' | 'cancelled' | 'expired' | 'locked' | 'none';
type OnboardingStatus = 'new' | 'contacted' | 'in_progress' | 'onboarded' | 'not_interested';
type PaymentStatus = 'unpaid' | 'partially_paid' | 'paid';
type Event = { id: string; createdAt: Instant; action: string; entityType: string; entityId: string | null;
  actorKind: 'platform' | 'partner' | 'system'; actorLabel: string; // the member's name, "Health ID" or "System"
  scopeKind: 'team' | 'finance'; details: Record<string, string | number | boolean | null> };
type MemberRow = { id: string; fullName: string; email: string; phone: string; memberType: 'master' | 'field';
  parentMemberId: string | null; status: 'active' | 'inactive'; state: string; city: string; joinedOn: Day;
  facilities: number; onboarded: number; earnedKobo: Kobo; invitationStatus: InvitationStatus;
  agreementAccepted: boolean; rowVersion: number };
type LeadRow = { id: string; name: string; categoryId: string; categoryName: string; contactPerson: string;
  contactEmail: string | null; contactPhone: string; state: string; city: string; address: string;
  memberId: string; memberName: string; onboardingStatus: OnboardingStatus; registeredOn: Day; notes: string;
  serviceIds: string[]; linkedToCustomer: boolean; rowVersion: number; createdAt: Instant; updatedAt: Instant };
type EarningRow = { commissionId: string; transactionId: string; transactionDate: Day; leadId: string | null;
  leadName: string | null; moved: boolean; serviceId: string; serviceName: string;
  earningKind: 'direct' | 'override'; rate: Rate; originalKobo: Kobo; adjustmentsKobo: Kobo; earnedKobo: Kobo;
  allocatedKobo: Kobo; outstandingKobo: Kobo; paymentStatus: PaymentStatus; createdAt: Instant };
type TransactionRow = { id: string; transactionDate: Day; leadId: string | null; leadName: string | null;
  moved: boolean; serviceId: string; serviceName: string; memberId: string; description: string; amountKobo: Kobo;
  reference: string | null };
type PaymentRow = { id: string; paymentDate: Day; amountKobo: Kobo; paymentMethod: string; reference: string | null;
  reversed: boolean; allocations: { commissionId: string; transactionDate: Day; leadName: string;
  serviceName: string; earningKind: 'direct' | 'override'; amountKobo: Kobo }[] };
```
`moved` is true only on a partner's row whose lead has left its view (4.4); then `leadId` and `leadName` are null.
Admin rows and a lead's own `commissions` never show moved.
`email` is the linked account's email once linked. `invitationStatus` `locked` is a pending invitation with 5 failed
attempts; `none` is a member never invited (the two sealed QA logins, section 14). A master sees its agents'
`MemberRow` with `email`, `phone` and `earnedKobo`, and its agents' `LeadRow` with `contactPerson`, `contactEmail`
and `contactPhone` (PENDING Q-D5 (recommended option assumed)); payments, allocations and commission rows of others
never are.

| Method and path | Code | Request | 2xx response | Function |
|---|---|---|---|---|
| GET `/me` | `partner.self.read` (no agreement needed) | | 200 `{member: {id, fullName, email, phone, memberType, state, city, address, joinedOn, rowVersion}, reportingMaster: {name} \| null, permissions: string[], agreement: {required: boolean, currentVersion: string \| null, acceptedVersion: string \| null, reason: 'NO_ACTIVE_AGREEMENT' \| 'NOT_ACCEPTED' \| null}}` | 8 |
| GET `/agreement` | `partner.agreement.accept` (no agreement needed) | | 200 `{version, title, effectiveOn, bodyMarkdown, bodySha256}` | 9 |
| POST `/agreement/acceptances` | `partner.agreement.accept` (no agreement needed) | `{version, bodySha256}` | 201 `{acceptanceId, version, acceptedAt, replayed}` | 10 |
| GET `/overview` | `partner.self.read` | | 200 `{counts: {facilities, onboarded, inProgress, teamMembers: number \| null}, conversionBasisPoints, registrations: [{month: 'YYYY-MM', count}] (6), earnings: {directKobo, overrideKobo, outstandingKobo}, recentActivity: Event[] (8)}` | 11 |
| GET `/members?status&q&page&pageSize` | `partner.self.read` (a master's team needs `partner.team.read`) | | 200 `Page<MemberRow>`: self, plus direct agents for a master | 12 |
| GET `/members/:memberId` | `partner.self.read` or `partner.team.read` | | 200 `MemberRow & {address, finance: {earnedKobo, paidKobo, outstandingKobo} \| null}`; `finance` only for the caller's own | 13 |
| POST `/members` | `partner.team.invite` | `{fullName, email, phone, state, city, address}` | 201 `{id, invitationId, invitationSent, replayed}` | 14 |
| PATCH `/members/:memberId` | `partner.self.write` (own) / `partner.team.write` (agent); If-Match | `{fullName?, phone?, state?, city?, address?}` | 200 `MemberRow & {address, replayed}` | 15 |
| POST `/members/:memberId/invitation` | `partner.team.invite` | `{}` | 202 `{invitationId, invitationSent, replayed}` | 16 |
| GET `/leads?onboardingStatus&categoryId&serviceId&memberId&from&to&q&page&pageSize` | `partner.lead.read` | | 200 `Page<LeadRow>` | 17 |
| GET `/leads/:leadId` | `partner.lead.read` | | 200 `LeadRow & {statusHistory: [{fromStatus, toStatus, changedAt}], commissions: EarningRow[] (own only), activity: Event[] (team scope)}` | 18 |
| POST `/leads` | `partner.lead.write` | `{name, categoryId, contactPerson, contactEmail?, contactPhone, state, city, address?, memberId?, onboardingStatus?, registeredOn, notes?, serviceIds}` | 201 `{id, replayed}` | 19 |
| PATCH `/leads/:leadId` | `partner.lead.write`; If-Match | the same fields, all optional, without `memberId` | 200 `LeadRow` | 20 |
| GET `/services` | `partner.self.read` | | 200 `{items: [{id, name, description, productCode}]}` (active) | 21 |
| GET `/categories` | `partner.self.read` | | 200 `{items: [{id, name}]}` (active) | 22 |
| GET `/earnings?earningKind&paymentStatus&from&to&page&pageSize` | `partner.earnings.read` | | 200 `Page<EarningRow>` (own) | 23 |
| GET `/transactions?from&to&page&pageSize` | `partner.lead.read` | | 200 `Page<TransactionRow>` | 24 |
| GET `/payments?from&to&page&pageSize` | `partner.earnings.read` | | 200 `Page<PaymentRow>` (own) | 25 |
| GET `/payments/:paymentId` | `partner.earnings.read` | | 200 `PaymentRow` (own) | 26 |
| GET `/team-performance` | `partner.self.read` (team rows need `partner.team.read`) | | 200 `{items: [{memberId, fullName, memberType, facilities, onboarded, earnedKobo, totalPaidKobo: Kobo \| null}]}` | 27 |
| GET `/activity?page&pageSize` | `partner.self.read` | | 200 `Page<Event>` | 28 |
| GET `/reports/:kind?from&to&memberId&categoryId&serviceId&onboardingStatus&paymentStatus` | `partner.report.read` | | 200 `{kind, rows: [...]}` (section 9.1) | 29 |

`memberId` on POST `/leads` defaults to the caller; a master may name an active agent. `onboardingStatus` defaults to
`new`. `serviceIds` may be empty. `from`/`to` filter on the list's date (registered, transaction, payment or event
day), inclusive. Problems: section 7.

### 9.1 Report kinds

| Kind | Scope | Filters | Row |
|---|---|---|---|
| `aggregator-list` | visible | from/to on `joinedOn`, memberId | `{memberId, fullName, email, phone, memberType, manager: string ("Independent" when none), status, joinedOn}` (a master's agents' `email` and `phone`: PENDING Q-D5 (recommended option assumed)) |
| `aggregator-performance` | visible | from/to on `joinedOn`, memberId | `{memberId, fullName, facilities, onboarded, earnedKobo}` |
| `facility-registrations` | visible | from/to on `registeredOn`, memberId, categoryId, serviceId, onboardingStatus | `{leadId, name, categoryName, memberName, onboardingStatus, registeredOn, linkedToCustomer}` |
| `onboarding-conversions` | visible | as above | the row above plus `converted: boolean` |
| `commission-earnings` | finance (own) | from/to on the commission's created day, serviceId, categoryId, onboardingStatus, paymentStatus | `{commissionId, memberName, recordedOn, earningKind, earnedKobo, allocatedKobo, paymentStatus}` (`allocatedKobo` as in `EarningRow`) |
| `recorded-payments` | finance (own) | from/to on `paymentDate` | `{paymentId, memberName, paymentDate, amountKobo, paymentMethod, reference, reversed}` |
| `outstanding-balances` | finance (own) | none | `{memberId, memberName, earnedKobo, paidKobo, outstandingKobo}` |

Each kind takes exactly the filters of its row; any other key is 400 `VALIDATION_FAILED` with the key as `field`. The
admin's GET `/reports/:kind` (#65) is over every member and also takes `includeQa` on every kind and `memberId` on the
three finance kinds. `memberId` names the attributed member only (an agent's id gives that agent's rows; an id outside
the scope finds nothing). The checks run in this order: an unknown kind (404 `REPORT_NOT_FOUND`), the keys, their
values, then the row count, counted before any row is built. Rows: `aggregator-list`, `aggregator-performance` and
`outstanding-balances` by name, then id; `facility-registrations` and `onboarding-conversions` newest `registeredOn`
first, then name, then id; `commission-earnings` newest first (the Lagos day it was created, then its creation, then
id); `recorded-payments` newest `paymentDate` first (then creation, then id), reversed ones included with `reversed:
true`. `outstanding-balances` lists every member in scope, zero balances included, so a partner's always has its one
row.

At most 10 000 rows (422 `REPORT_TOO_LARGE`, detail `{"limit": 10000}`). CSV is built by the client (BOM, CRLF, quoting, and a leading `= + - @`
TAB or CR prefixed with `'`).

## 10. Routes: Health ID administration

`@Controller('admin/partners') @FacilityOptional() @RequirePermissions(...)`. Base path `/api/v1/admin/partners`. Every
route needs `platform.admin.access` and the code named. Every handler carries the `@AuditAction` named (12.1: the
interceptor records it as `api.` + the name; the function's own row drops `.request`). Admin shapes
extend the partner shapes:
```ts
type AdminMemberRow = MemberRow & { address: string; notes: string; isQa: boolean; accountLinked: boolean;
  createdAt: Instant; finance: { earnedKobo: Kobo; paidKobo: Kobo; outstandingKobo: Kobo } };
type AdminLeadRow = LeadRow & { organizationId: string | null; facilityId: string | null;
  organizationApplicationId: string | null; linkedAt: Instant | null; identityNameMatch: boolean };
type RuleRow = { id: string; memberId: string; memberName: string; serviceId: string; serviceName: string;
  ruleScope: 'direct' | 'override'; commissionType: 'percentage' | 'fixed'; commissionValue: number;
  effectiveFrom: Day; status: 'active' | 'inactive'; rowVersion: number };
type AdminTransactionRow = TransactionRow & { notes: string; source: 'manual';
  recordedByAccountId: string; previewSha256: string; createdAt: Instant;
  commissions: { id: string; memberId: string; earningKind: 'direct' | 'override'; commissionAmountKobo: Kobo }[] };
type AdminPaymentRow = PaymentRow & { memberId: string; memberName: string; notes: string; source: 'manual' | 'import';
  recordedByAccountId: string | null; createdAt: Instant;
  reversal: { reason: string; reversedByAccountId: string; createdAt: Instant } | null };
type PreviewRow = { memberId: string; memberName: string; earningKind: 'direct' | 'override';
  commissionType: 'percentage' | 'fixed'; commissionValue: number; commissionAmountKobo: Kobo };
```
List filters common to admin lists: `includeQa` (default `false`: QA members and their rows are left out), `memberId`,
`status`, `q`, `from`, `to`, `page`, `pageSize`. Each list takes those that apply to its rows, and its own, and
answers any other key HP400 `VALIDATION_FAILED` with the key as `field` (6.4). `memberId` narrows a list to that
member's rows: on GET `/members` the member and its direct agents; on GET `/leads` the leads attributed to that
member, not its agents' (as the partner list reads it, section 9); on GET `/acceptances` and GET `/activity` that
member's acceptances and the events scoped to it. GET `/leads` takes no `status`: a lead's status is
`onboardingStatus`.

| Method and path | Code | `@AuditAction` | Request | 2xx response | Function |
|---|---|---|---|---|---|
| GET `/overview?includeQa` | read | `admin.partner.overview.read.request` | | 200 `{counts: {masters, fieldAgents, activeMembers, facilities, onboarded}, earnings: {earnedKobo, paidKobo, outstandingKobo}, registrations: [{month, count}] (6), aggregatorPerformance: [{memberId, fullName, memberType, facilities, onboarded, earnedKobo}] (the top 10 by earnedKobo, 6.4)}` | 30 |
| GET `/members` | read | `admin.partner.member.list.request` | | 200 `Page<AdminMemberRow>` | 31 |
| GET `/members/:memberId` | read | `admin.partner.member.read.request` | | 200 `AdminMemberRow & {parentHistory: [{parentMemberId, validFrom}], acceptances: [{version, acceptedAt}]}` | 32 |
| POST `/members` | manage | `admin.partner.member.create.request` | `{fullName, email, phone, memberType, parentMemberId?, state, city, address, notes?, isQa?, initialRule?: {serviceId, directPercentBasisPoints}}` | 201 `{id, invitationId, invitationSent, replayed}` | 33 |
| PATCH `/members/:memberId` | manage; If-Match | `admin.partner.member.update.request` | `{fullName?, email?, phone?, state?, city?, address?, notes?, parentMemberId?: string \| null, status?, agentDisposition?}` (`email` only while the member has no account; 6.4) | 200 `AdminMemberRow & {replayed}` | 34 |
| POST `/members/:memberId/invitation` | manage | `admin.partner.invitation.resend.request` | `{}` | 202 `{invitationId, invitationSent, replayed}` | 35 |
| GET `/services` | read | `admin.partner.service.list.request` | | 200 `{items: [{id, name, description, productCode, commissionType, defaultCommissionValue, status, rowVersion}]}` | 36 |
| POST `/services` | manage | `admin.partner.service.create.request` | `{name, description, productCode, commissionType, defaultCommissionValue, status}` | 201 the service | 37 |
| PATCH `/services/:serviceId` | manage; If-Match | `admin.partner.service.update.request` | the same fields, optional | 200 the service | 37 |
| GET `/categories` | read | `admin.partner.category.list.request` | | 200 `{items: [{id, name, status, rowVersion}]}` | 38 |
| POST `/categories` | manage | `admin.partner.category.create.request` | `{name, status}` | 201 the category | 39 |
| PATCH `/categories/:categoryId` | manage; If-Match | `admin.partner.category.update.request` | `{name?, status?}` | 200 the category | 39 |
| GET `/commission-rules?includeQa&memberId&serviceId&ruleScope&status&page&pageSize` | read | `admin.partner.rule.list.request` | | 200 `Page<RuleRow>` | 40 |
| POST `/commission-rules` | manage | `admin.partner.rule.create.request` | `{memberId, serviceId, ruleScope, commissionType, commissionValue, effectiveFrom, status?}` | 201 `RuleRow` | 41 |
| PATCH `/commission-rules/:ruleId` | manage; If-Match | `admin.partner.rule.update.request` | `{commissionType?, commissionValue?, effectiveFrom?, status?}` | 200 `RuleRow` | 41 |
| GET `/commission-rules/:ruleId/revisions` | read | `admin.partner.rule.revisions.request` | | 200 `{items: [{revision, before, after, changedByAccountId, createdAt}]}` | 42 |
| GET `/leads?includeQa&memberId&onboardingStatus&categoryId&serviceId&from&to&q&page&pageSize` | read | `admin.partner.lead.list.request` | | 200 `Page<AdminLeadRow>` | 43 |
| GET `/leads/:leadId` | read | `admin.partner.lead.read.request` | | 200 `AdminLeadRow & {statusHistory, duplicateReviews: [{matchedLeadId, reason, reviewedAt}], commissions: EarningRow[], activity: Event[]}` | 44 |
| POST `/leads` | manage | `admin.partner.lead.create.request` | the partner body with `memberId` required, plus `duplicateReviewReason?` (≥ 10) | 201 `{id, identityNameMatch, replayed}` | 45 |
| PATCH `/leads/:leadId` | manage; If-Match | `admin.partner.lead.update.request` | the same fields, optional, `memberId` included (reassign), plus `duplicateReviewReason?` | 200 `AdminLeadRow` | 46 |
| PUT `/leads/:leadId/customer-link` | manage; If-Match | `admin.partner.lead.link.request` | `{organizationId, facilityId?, applicationId?}` | 200 `AdminLeadRow` | 47 |
| DELETE `/leads/:leadId/customer-link` | manage; If-Match | `admin.partner.lead.unlink.request` | | 200 `AdminLeadRow` | 48 |
| POST `/commission-previews` | ledger | `admin.partner.commission.preview.request` | `{leadId, serviceId, amountKobo, transactionDate}` | 200 `{rows: PreviewRow[], totalKobo, previewSha256}` | 49 |
| GET `/transactions?includeQa&memberId&leadId&serviceId&from&to&q&page&pageSize` | read | `admin.partner.transaction.list.request` | | 200 `Page<AdminTransactionRow>` | 50 |
| POST `/transactions` | ledger | `admin.partner.transaction.record.request` | `{leadId, serviceId, description, amountKobo, transactionDate, reference?, notes?, expectedPreviewSha256}` | 201 `{id, commissions: [{id, memberId, earningKind, commissionAmountKobo}], replayed}` | 51 |
| GET `/commissions?includeQa&memberId&paymentStatus&from&to&page&pageSize` | read | `admin.partner.commission.list.request` | | 200 `Page<EarningRow & {memberId, memberName}>` | 52 |
| POST `/commissions/:commissionId/adjustments` | ledger | `admin.partner.adjustment.record.request` | `{amountKobo, reason}` (`reason` ≥ 5, else 422 `REASON_TOO_SHORT`) | 201 `{id, commissionId, earnedKobo, outstandingKobo, replayed}` | 53 |
| GET `/payments?includeQa&memberId&from&to&q&page&pageSize` | read | `admin.partner.payment.list.request` | | 200 `Page<AdminPaymentRow>` | 54 |
| GET `/payments/:paymentId` | read | `admin.partner.payment.read.request` | | 200 `AdminPaymentRow` | 55 |
| POST `/payments` | ledger | `admin.partner.payment.record.request` | `{memberId, amountKobo, paymentDate, paymentMethod, reference?, notes?, commissionIds?}` | 201 `{id, allocations: [{commissionId, amountKobo}], replayed}` | 56 |
| POST `/payments/:paymentId/reversal` | ledger | `admin.partner.payment.reverse.request` | `{reason}` (≥ 10, else 422 `REASON_TOO_SHORT`) | 201 `{paymentId, reversedAt, replayed}` | 57 |
| GET `/agreements` | read | `admin.partner.agreement.list.request` | | 200 `{items: [{version, sequence, title, effectiveOn, bodySha256, requiresReacceptance, isActive, publishedAt}], currentVersion}` | 58 |
| POST `/agreements` | manage | `admin.partner.agreement.publish.request` | `{version, title, effectiveOn, bodyMarkdown, requiresReacceptance}` | 201 `{version, sequence, bodySha256, isActive: false, replayed}` | 59 |
| POST `/agreements/:version/activate` | manage | `admin.partner.agreement.activate.request` | `{}` | 200 `{version, sequence, isActive: true, replayed}` | 60 |
| GET `/acceptances?memberId&version` | read | `admin.partner.acceptance.list.request` | | 200 `Page<{id, memberId, memberName, version, bodySha256, acceptedAt, memberTypeAtAcceptance, reportingMasterMemberId}>` | 61 |
| GET `/settings` | read | `admin.partner.settings.read.request` | | 200 `{organizationName, supportEmail, currency, agreementRequired, rowVersion, updatedAt}` | 62 |
| PUT `/settings` | manage; If-Match | `admin.partner.settings.update.request` | `{organizationName, supportEmail, agreementRequired}` | 200 the settings and `replayed` | 63 |
| GET `/activity?memberId&action&from&to` | read | `admin.partner.event.list.request` | | 200 `Page<Event & {actorAccountId, scopeMemberId, correlationId: string \| null}>` (`correlationId` leads to the event's `audit.events` rows, 5.2) | 64 |
| GET `/reports/:kind?…&includeQa` | read | `admin.partner.report.read.request` | | 200 `{kind, rows}`: the kinds of 9.1 over every member, finance kinds included | 65 |
| POST `/imports` | ledger and manage | `admin.partner.import.load.request` | `{documentSha256, document}` (whole body at most 1 MiB; 15.2) | 201 section 15.2 | 66 |

`agentDisposition` is `{"action": "reassign", "masterId": "uuid"}` or `{"action": "independent"}`. `parentMemberId:
null` makes a field agent independent. Problems: section 7.

## 11. Notifications (notification-api)

Only identity-api calls these, through `WorkloadAuthService` (headers `x-hid-internal-caller`,
`x-hid-service-authorization`, `x-hid-service-token`). Each route is built as `appointment-notice` / `staff-invitation`:
a DTO, a fixed plain-text template in `src/providers/partner-emails.ts`, `@Post(...) @HttpCode(202)`, an
`Idempotency-Key` header (`^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$`), `validateRecipient('email', ...)`, an optional
`plan`, a service method, and a client method in identity-api's `notification-otp.client.ts`. Answer: 202 `{requestId,
outcome, primary: {provider, outcome, safeCode}, fallback?}`. An older notification-api answers 404; identity-api
records it as not sent.

The three templates are **plain text** (`MessageContent` with `subject` and `text`, no HTML part), as
`staffInvitationContent` in `provider.types.ts` is for the staff invitation, the precedent for a link plus a code.
They do not use `email-layout.ts`: its header rules out links ("Inline styles only, no images and no links") and
`HidEmail` has no link element, while every partner email carries one (the invitation link, the sign-in origin, the
admin-console link). Changing the shared layout is not part of EARN-1. Every link is written out in full on its own
line. identity-api fills each DTO from the function's `notify` (section 6, "Returns"), plus the plaintext token and
code for an invitation.

`StaffSite` gains `partner`: production `https://earn.healthidentitydirectory.com`, staging
`https://earn.staging.healthidentitydirectory.com`, development `http://localhost:5173`. The ops email's admin link
uses a fixed admin origin beside it: production `https://admin.healthidentitydirectory.com`, staging
`https://admin.staging.healthidentitydirectory.com`, development `http://localhost:5173` (development serves every site
at one local address, as `staffSiteOrigin()` says). Neither origin is ever taken from a request.

| Route | DTO | Key | Template (subject; content) |
|---|---|---|---|
| POST `/api/v1/notifications/partner-invitation` | `{channel: 'email', recipient, memberType: 'master' \| 'field', invitationId (uuid), token (^[A-Za-z0-9_-]{43}$), code (^\d{8}$), expiresAt (instant), plan?}` | `partner-invitation:<invitationId>:<sendCount>` | "Your Health ID Partner Hub invitation"; the role ("master partner" or "field partner"), the link `<partner origin>/invitation#<invitationId>.<token>`, the code, valid 24 hours, single use, "you will be asked to accept the partner agreement", the privacy notice link (PENDING Q-D1 (recommended option assumed)) |
| POST `/api/v1/notifications/partner-agreement-accepted` | `{channel: 'email', audience: 'partner' \| 'ops', recipient? (partner only; ops goes to PARTNER_OPS_EMAIL), acceptanceId, memberId (ops only), version, title (partner only), effectiveOn (partner only), bodySha256 (partner only), acceptedAt, plan?}` | `partner-agreement:<acceptanceId>:partner` and `partner-agreement:<acceptanceId>:ops` | partner: "You accepted the Health ID partner agreement"; title, version, effective date, `bodySha256`, acceptance id, accepted-at in Africa/Lagos. ops: "Partner agreement accepted"; acceptance id, member id, version, accepted-at, and the admin console link `<admin origin>/admin/partners/members/<memberId>` (the admin console serves every page under `/admin/*`) |
| POST `/api/v1/notifications/partner-payment-recorded` | `{channel: 'email', recipient, plan?}` | `partner-payment:<paymentId>` | "A payment was recorded on your Partner Hub account"; "Sign in to see it." with the partner origin. No amount. PENDING Q-D6 (recommended option assumed) |

- No email carries an amount, a person's name, a third party's contact or free text.
- The agreement emails go out best-effort after `agreement_accept` commits, keyed by the acceptance id. The payment
  email goes out best-effort after `admin_record_payment` commits, to the member's account email (none when the member
  has no account). PENDING Q-D6 (recommended option assumed) for the payment email.
- Password reset uses the existing `staff-password-reset-code` and `password-updated`.

## 12. Audit

### 12.1 `audit.events`

- Admin routes: each handler's `@AuditAction` is `admin.partner.<name>.request` (section 10), the convention of
  `admin.controller.ts` and `admin-facility-staff.controller.ts` (for example `admin.platform-role.change.request`,
  `admin.facility-staff.role-add.request`). `audit.interceptor.ts` records the HTTP row as `api.${action}`, so the row
  is `api.admin.partner.<name>.request` (`actor_type 'platform'`, accepted by 0064's `audit_platform_scope_ck`, which
  admits `admin.%` and `api.admin.%`). Each admin write function also writes its own command row through
  `partner.audit` as `admin.partner.<name>` (the handler name without `.request` and without `api.`), `actor_type
  'platform'` with `actor_subject` set, purpose `healthcare-operations`. HTTP rows and command rows never share an
  action. Read handlers have only the HTTP row.
- Partner and invitation routes (Q-R1 B, with Rahman's change): no `@NoAudit()` anywhere on the product. The
  interceptor audits every request the guard admits on the routes of sections 8 and 9, so partner reads of facility
  contacts and agents' earnings, 404 probes and 4xx and 5xx answers from a handler all leave a row. `/auth/session` and
  `/auth/logout` are on the auth controller, which is `@AuditFailuresOnly()`: the interceptor writes a row there only
  for a failed request; a successful logout writes its `auth.logout` row through `session-success-audit.ts` (section
  3), and a successful session read writes none, as for staff today.
  - A request whose actor carries `partner` (section 9, and the failures of `/auth/session` and `/auth/logout` on
    earn.): the interceptor writes `actor_type 'system'`, `actor_subject` null, `actor_account_id` = the actor's
    account, facility, membership, organization and patient null, action `api.<method>.<path>` (its default, as
    partner handlers carry no `@AuditAction`), `resource_type 'http-request'`, and `details: {method, route, status,
    partnerMemberId}` (camelCase `partnerMemberId`, on failures too). Tested by Rahman: 0064's checks accept that row
    unchanged. The code changes in `audit.interceptor.ts`, on both its success and its failure path:
    - `actorType()` returns `system` for such an actor before its `staff` fallback;
    - `actorSubject` is not passed for such an actor (today both paths pass `request.actor?.subject`, and
      `AuditService.record` refuses a `system` row that carries a subject: "A staff subject cannot be recorded as a
      system actor"), and neither are the membership, organization, facility and patient ids;
    - `details` gains `partnerMemberId`, and the failure path, which records no `status` today, records the error's
      HTTP status (`getStatus()` of an `HttpException`, else 500) for such an actor.
  - A request the guard refuses never reaches the interceptor (`SecurityGuard` is the `APP_GUARD` and runs first;
    `app.module.ts`): 403 `PARTNER_NOT_ALLOWED` on an unmarked handler, a missing partner code, 423
    `PLATFORM_PORTAL_DISABLED`, 503 `PLATFORM_MAINTENANCE` and the guard's other refusals of a signed-in partner. Its
    `catch` (`security.guard.ts`) writes the row itself, today as a `staff` row with the subject. L2 applies the same
    rule there: for an actor carrying `partner` the `auth.authorization.denied` row is `actor_type 'system'`, no
    `actor_subject`, `actor_account_id` the actor's account, `details: {method, route, partnerMemberId}`. Its
    `security.authorization` branch is never reached by a partner actor: the guard sets `request.facilityId` only for
    one of the actor's facilities, and an earn. actor has none (4.5). A request with no verified token has no actor and
    keeps today's `system` row.
  - The public routes of section 8 (8.2, 8.3, 8.4) have no actor and already write `system` rows with
    `actor_account_id` null; they need no change. The function's own row names the account (8.3, 8.4:
    `partner.invitation.accept`).
- Who writes what: `partner.audit` writes `system` rows only for `partner.*` actions, and `platform` rows only for
  `admin.partner.*` actions. Every `partner.*` row has `actor_subject` null and facility, membership, organization and
  patient null (Rahman's requirement). Beyond that:
  - `actor_account_id`: the partner's account for a partner's command; the accepting account for
    `partner.invitation.accept` (8.3, 8.4; none on a refused accept, which `audit_refusal` records as `system:auth`);
    null for `partner.invitation.open` and `partner.invitation.send-result`, which run as `system:auth` with no account
    (#4, #6). The command that caused a send (a master's invite or resend, or an admin's) names its account in its own
    row.
  - `details.partnerMemberId`: the member the row is about (the acting partner's member, or the invitation's member
    for the invitation actions) whenever one is known; it is left out when none is, as on a `partner.invitation.open`
    row with outcome `not_found` and no attempt counted. A `locked` open reached by a wrong code names it, and so does
    `audit_refusal` for `partner.invitation.open`, `.accept` and `.send-result`, from the invitation given as the
    resource.
- Finding a partner's rows: `audit.list_platform_events` filters on the subject and returns neither the account nor
  the details, so the admin list cannot find these rows by actor. An investigator goes from a `partner.events` row to
  its audit rows by `correlation_id` (5.2). No index is added on `audit.events`.
- E2 pins what these rows rely on, by md5: the three audit constraints (`d630642d…`, `d74856f4…`, `bc5f6106…`), the
  system/subject check by its definition (`00e01007…`, as its name is generated) and `audit.authorize_platform_event`
  (`41e41026…`); the full values are in E2's header, measured on live `e822557e`.
- Refusals: `partner.audit_refusal(action, code, resourceId)` after the rollback: one row with `outcome 'denied'` and
  `details: {code}`.
- Details hold ids, amounts, statuses, outcomes and codes. Never names, contacts, references or reason text.

### 12.2 Partner audit actions

`partner.invitation.open`, `partner.invitation.accept`, `partner.invitation.send-result`, `partner.agreement.accept`,
`partner.member.invite`, `partner.member.update`, `partner.invitation.resend`, `partner.lead.create`,
`partner.lead.update`. Admin command actions are the `@AuditAction` names of section 10 without `.request` (the
design's `…rule.save` is `admin.partner.rule.create` / `admin.partner.rule.update`; their handlers are
`admin.partner.rule.create.request` / `admin.partner.rule.update.request`).

### 12.3 `partner.events` actions

| Action | Scope kind | Scope member |
|---|---|---|
| `member.created`, `member.updated`, `member.parent-changed`, `member.status-changed` | team | the member |
| `invitation.issued`, `invitation.accepted`, `invitation.cancelled` | team | the member |
| `agreement.accepted` | team | the member |
| `agreement.published`, `agreement.activated`, `settings.updated`, `service.saved`, `category.saved` | team | null (admin only) |
| `rule.saved` | finance | null (admin only) |
| `lead.created`, `lead.updated`, `lead.status-changed`, `lead.reassigned`, `lead.linked`, `lead.unlinked`, `lead.duplicate-reviewed` | team | the lead's member |
| `transaction.recorded` | team (no amount; `details.leadId` is the lead, so the event is in the lead's activity, 6.3) | the lead's member |
| `commission.created`, `adjustment.recorded` | finance | the beneficiary |
| `payment.recorded`, `allocation.recorded`, `payment.reversed` | finance | the payee |

For `transaction.recorded` the lead's member is the one when the sale was recorded, the transaction's member.

## 13. The agreement gate

- `settings.agreement_required = false`: the gate is open.
- Otherwise let A be the active versions. A empty: closed, reason `NO_ACTIVE_AGREEMENT`.
- R = the greatest `sequence` among versions in A that have `requires_reacceptance = true` or are the lowest sequence in
  A (the first version activated, since activation follows sequence order). The gate is open when the member has an
  acceptance of a version with `sequence >= R`; otherwise closed, reason `NOT_ACCEPTED`.
- The current version is the active version with the greatest sequence. `agreement_accept` accepts only it (409
  `AGREEMENT_NOT_CURRENT`), only with its `bodySha256` (422 `AGREEMENT_HASH_MISMATCH`), once per member and version.
- v1.0 is seeded inactive (Q-O6 A): no partner gets past the agreement page until the owner activates a legally
  approved version. Activation is on the go-live path.
- Gate-free routes: `GET /me`, `GET /agreement`, `POST /agreement/acceptances`, the invitation routes and the session
  routes. Every other partner route answers 428 `PARTNER_AGREEMENT_REQUIRED` with `reason`.

## 14. Sealed QA logins (Q-O10)

The addresses are the owner's (Q-O10); how the QA members are marked and sealed is Q-R6's (Rahman, 7332181513):
`partner.members.is_qa`, the QA accounts as `identity.sealed_qa_members` `account` rows, no change to 0123, and the
flag bypass for `is_qa` members (section 3). A member and its account are always on the same side (6.2
`invitation_accept`), and so are a lead and everything it touches: its member, a reassignment, its customer link and
its duplicate check (6.1, 6.4).

E5's QA step copies 0151's QA steps (its order, its checks and its refusals), except the ownership check, only where
0123 installed the sealed QA tenant (as 0157 B8); on every other database it writes nothing and raises a NOTICE:

| Address | Member | Account |
|---|---|---|
| `earn@healthidentitydirectory.com` | "QA Partner Master", `member_type 'master'`, no parent, `is_qa true` | `pending_reset`, no password, email verified |
| `earn2@healthidentitydirectory.com` | "QA Partner Field", `member_type 'field'`, parent the QA master, `is_qa true` | `pending_reset`, no password, email verified |

- Each account is added to `identity.sealed_qa_members` first (`member_kind 'account'`, as 0151 E1), so that 0123's seal
  sees it; the members are inserted with `source 'qa_seed'` and linked directly (no invitation); one
  `member_parent_history` row each; audit `identity.sealed-qa.partner-login-add` as the system actor.
- Fixed account and member ids are chosen in E5 from 0123's QA id space, not colliding with any other lane's, and are
  recorded in E5's header (and in the footprint on #258, section 16). Refusals, with the neutral tag in place of a
  number (section 16): "earn1e: SEALED_QA_ADDRESS_TAKEN" when an address is held elsewhere, "earn1e:
  SEALED_QA_ID_TAKEN" when a fixed id is.
- The ids: accounts `c0a00003-0000-4000-8000-0000000000e1` (earn@, subject `sealed-qa:` and the id) and
  `…0000000000e2` (earn2@); members `c0a0000e-0000-4000-8000-0000000000e1` (the master) and `…0000000000e2` (the field
  member). Partner members take a new kind, `e`, in 0123's id space. History rows take generated ids.
- An address is also held elsewhere when a partner member that is not this step's has it (an admin can make a QA
  member with `earn@` at a stop point between E4 and E5; without the check E5 would fail on the unique email).
- The audit row: correlation `earn1-sealed-qa-partner-logins`, source `hid-sealed-qa`, resource `partner-member`,
  details `{memberId, accountId, memberType, decision: 'Q-O10'}` (no number, so no `migration` key as 0151 has); no
  `partner.events` row.
- A redo after E5's undo: the undo cannot remove these rows (the tables refuse it). When both accounts (id, subject)
  and both members (id, account, type, `is_qa`, source `qa_seed`) are exactly this step's and both accounts are sealed
  QA members, the step writes nothing and says so in its NOTICE; any other holder of a fixed id is
  `SEALED_QA_ID_TAKEN`. The undo leaves both logins inactive and disabled, and a redo keeps them so until the owner
  decides. Before the two it sets inactive every active member whose parent is one of them (the field member and the
  agents the QA master invited), since a master with an active agent cannot be set inactive (5.2). Those agents'
  accounts stay as they are: such an account may be another QA login too, and an inactive member's sign-in answers
  401 `PARTNER_NOT_ACTIVE` (4.5).
- E5 checks that `current_user` owns `identity.sealed_qa_members` and pins 0123's helpers by md5 (6.2). This is
  stricter than 0151 on purpose: 0151 (header 1f) also accepts an applier that inherits that owner and may SET ROLE to
  it, and writes its rows as that owner. E5 cannot: E2 to E5 already require `current_user` to own schema `partner`
  (5.1), and the SECURITY DEFINER `invitation_accept`, owned by that same role, writes `identity.sealed_qa_members` at
  run time, which 0123's policy admits only for its owner by name (6.2). So the applier is that owner itself, or E5
  refuses (42501).
- The owner activates both logins with Forgot password on earn. Agents a QA member invites are QA and need a
  `@healthidentitydirectory.com` address (plus-addresses allowed, e.g. `earn+agent1@healthidentitydirectory.com`).
- QA members and their rows are left out of admin overviews, lists and reports unless `includeQa=true`.
- The production smoke runs with the flag off through the QA bypass, after the owner has activated the approved
  agreement (non-QA partners still get 503 then). Order: backend release with flag off → partner-web deploy → owner
  activates the agreement → QA smoke → flag on at staging, then production.

## 15. Import and switch-over (Q-O8 B)

### 15.1 Steps

0. Before anything (owner, read-only): count profiles, aggregators, facilities, transactions, commissions, payments,
   payment_allocations, commission_adjustments, agreement_acceptances and `auth.users` on the hub's Supabase project.
   Real data is assumed. Separately and now: disable Supabase public sign-up.
1. Freeze: announce on Vercel; revoke EXECUTE on the hub's write RPCs from `authenticated` (or turn off sign-in).
2. Export: the owner exports each table as CSV; files are encrypted at rest, never in git, deleted after
   reconciliation (PENDING Q-D4 (recommended option assumed)).
3. Transform: `services/identity-api/scripts/import-partner-hub.mjs` builds the request of 15.2, computes
   `documentSha256` and checks the size limit of 15.2. It runs against Identity, never in a migration.
4. Load: `POST /api/v1/admin/partners/imports` (flag on; ledger and manage).
5. Reconcile: the response's per-member totals equal the hub's `domain.ts` totals in kobo, to the kobo. The owner signs
   the reconciliation; it goes into the release evidence.
6. Invite: first an admin moves every agent listed in the answer's `agentsUnderInactiveMaster` (15.2) with `PATCH
   /members/:memberId` (`parentMemberId` an active master, or null for independent): until then the agent's sign-in
   answers 401 `PARTNER_NOT_ACTIVE` (4.5), and the database refuses to invite it, resend its invitation or accept one
   for it (HP422 `PARENT_NOT_ACTIVE_MASTER`, 5.2), so the order cannot be skipped. The move writes a
   `member_parent_history` row from Lagos today, so overrides on earlier transactions stay with the old master (Q-O9 A).
   Then admins resend invitations to every imported member, within the caps (spread over days or inviters above 30).
   Supabase passwords do not move. Every member accepts the agreement on earn. (hub acceptances are not imported).
7. Cut over: Vercel serves a page linking to `https://earn.healthidentitydirectory.com`; the Supabase edge functions are
   disabled, so Brevo stops sending.
8. Retire after 30 days: final encrypted backup, then delete the Vercel and Supabase projects (PENDING Q-D4
   (recommended option assumed)).

### 15.2 Import document and answer

```json
{
  "documentSha256": "lower-case hex sha256 of the RFC 8785 (JCS) form of document, UTF-8",
  "document": {
    "format": "hid-partner-hub-import/1",
    "exportedAt": "instant",
    "categories": [{ "name": "Hospital", "status": "active" }],
    "services": [{ "name": "Hospital EMR", "commissionType": "percentage", "defaultCommissionValue": 1000, "status": "active" }],
    "members": [{ "id": "uuid", "fullName": "", "email": "", "phone": "", "memberType": "master", "parentMemberId": null,
                  "state": "", "city": "", "address": "", "notes": "", "status": "active", "joinedOn": "YYYY-MM-DD" }],
    "parentHistory": [{ "memberId": "uuid", "parentMemberId": null, "validFrom": "YYYY-MM-DD" }],
    "leads": [{ "id": "uuid", "name": "", "categoryName": "", "contactPerson": "", "contactEmail": null, "contactPhone": "",
                "state": "", "city": "", "address": "", "memberId": "uuid", "onboardingStatus": "new",
                "registeredOn": "YYYY-MM-DD", "notes": "", "serviceNames": [""], "createdAt": "instant" }],
    "rules": [{ "id": "uuid", "memberId": "uuid", "serviceName": "", "ruleScope": "direct", "commissionType": "percentage",
                "commissionValue": 1000, "effectiveFrom": "YYYY-MM-DD", "status": "active" }],
    "transactions": [{ "id": "uuid", "leadId": "uuid", "serviceName": "", "memberId": "uuid", "description": "",
                       "amountKobo": 10000000, "transactionDate": "YYYY-MM-DD", "reference": null, "notes": "", "createdAt": "instant" }],
    "commissions": [{ "id": "uuid", "transactionId": "uuid", "memberId": "uuid", "earningKind": "direct",
                      "commissionType": "percentage", "commissionValue": 1000, "commissionAmountKobo": 1000000, "createdAt": "instant" }],
    "adjustments": [{ "id": "uuid", "commissionId": "uuid", "amountKobo": -100000, "reason": "", "createdAt": "instant" }],
    "payments": [{ "id": "uuid", "memberId": "uuid", "amountKobo": 400000, "paymentDate": "YYYY-MM-DD", "paymentMethod": "",
                   "reference": null, "notes": "", "createdAt": "instant" }],
    "allocations": [{ "paymentId": "uuid", "commissionId": "uuid", "amountKobo": 400000 }],
    "events": [{ "action": "lead.created", "entityType": "lead", "entityId": "uuid", "scopeMemberId": "uuid", "createdAt": "instant" }]
  }
}
```
- The script: hub ids kept; the admin profile dropped; percentages × 100 to basis points; naira × 100 to kobo, refusing
  any value with more than 2 decimals; onboarding labels mapped (5.3); the hub's categories and services (with their
  status and default rates) copied into `categories` and `services`; one `parentHistory` row per member at its
  `joinedOn` (the hub keeps no parent history). An agent whose hub master is inactive keeps that master as its
  `parentMemberId`, whatever the agent's own status: the script never reassigns. The hub allowed it (its
  `check_hierarchy` checks only the agent's own row), `admin_import` admits it (step 4), and 15.1 step 6 resolves it.

**The hash.** `documentSha256` is the lower-case hex SHA-256 of the UTF-8 bytes of the RFC 8785 (JCS) serialisation of
`document`. The document holds only strings, booleans, null, arrays, objects and integers, so JCS is `JSON.stringify`
with every object's keys sorted by UTF-16 code units and no whitespace. The script computes it over the object it
sends. identity-api computes it over the parsed `document` before it calls the database and answers 422
`IMPORT_SHA_MISMATCH` when they differ; a number that is not an integer of absolute value below 2^53 is 422
`IMPORT_INVALID` there. The database cannot recompute a hash of the text as sent (jsonb keeps no key order or
whitespace), so `admin_import` takes the verified hash as `requested_document_sha256`, records it in the
`import.loaded` event and its audit row, and does not check it again.

**The size.** The whole request body (`{documentSha256, document}` as sent) is at most 1 MiB (1 048 576 bytes):
- the gateway's `^~ /api/v1/admin/` location sets no `client_max_body_size`, so nginx's default 1m answers 413 above
  it before identity-api sees the request, and Q-O1 A keeps the gateway unchanged;
- identity-api registers a JSON parser for `/api/v1/admin/partners/imports` with a 1 MiB limit ahead of the global
  256 KiB one, as `main.ts` does for `/api/v1/identity/me/photo` (413 `PAYLOAD_TOO_LARGE` above it);
- the script refuses to write a body over 1 MiB. If the Step 0 counts or the transform show more, the import stops and
  goes back to the owner: a gateway location with a larger limit (a gateway and OpenVEX change, a new owner question
  beyond Q-O1 A) or a chunked import designed then. Nothing is ever loaded in part.

**What `admin_import` does** (one transaction, ledger lock), in this order. It refuses HP409 `IMPORT_NOT_ALLOWED` once
any non-QA member exists, and HP422 `IMPORT_INVALID` (with
`errors` naming the first failing path) on any unknown name, CHECK, uniqueness or reference failure; nothing is
written then.
1. `categories`: each is matched to an existing row by `lower(btrim(name))`. A match takes the document's `status`; no
   match inserts a new category.
2. `services`: matched the same way. A match takes the document's `status`, `commissionType` and
   `defaultCommissionValue` (both null or both set, the `services_rate_ck`): this is where the default rates come
   from, as E3 seeds the services with none. No match inserts a new service with `description` '' and `product_code`
   null.
3. Names used elsewhere (`categoryName` and `serviceNames` on leads, `serviceName` on rules and transactions) resolve
   by `lower(btrim(name))` against the tables after steps 1 and 2. A name that resolves to nothing is an unknown name.
4. `members`: inserted with `account_id` null, `is_qa` false, `source 'import'`, `created_by_account_id` null; no
   invitation (their `invitationStatus` is `none` until an admin resends). Masters are inserted first, then field
   members, so every parent exists before its agents. Each member is inserted with its document `status`, and a field
   member's parent may be an inactive master (the `members_hierarchy` insert exception for `source 'import'`, 5.2): the
   parent must still be a master with the same `is_qa`, else `IMPORT_INVALID`. `parentHistory`: inserted as given; each
   member needs a row with `validFrom` = its `joinedOn`, and its latest row's parent must equal its `parentMemberId`.
5. `leads`: inserted with `created_by_account_id` null and `created_at` = `createdAt`; `lead_services` from
   `serviceNames`; one `lead_status_history` row each (`from_status` null, `to_status` the imported status,
   `changed_by_account_id` null, `changed_at` = `createdAt`), as the hub kept no status history.
6. `rules`: inserted with `created_by_account_id` null, each with one `commission_rule_revisions` row (revision 1,
   `before` null, `after` the imported rule, `changed_by_account_id` null), so every rule has a revision 1 and the
   next `admin_rules_save` writes revision 2.
7. `transactions`, `commissions`, `adjustments`, `payments`, `allocations`: inserted as given with `source='import'`,
   null recorders, `preview_sha256` null and `created_at` = `createdAt` (allocations: the payment's). Commissions keep
   their frozen type, value and amount; nothing is recomputed from rules.
8. `events`: inserted with `actor_kind 'system'` and `details.imported = true`, scoped by 12.3. Each names its
   action's entity type, as the functions write it (`agreement-acceptance` for `agreement.accepted`, otherwise the
   action's first word). Its `entityId` is null or one of the document's own members, leads, rules, transactions,
   commissions, adjustments or payments of that type; no other type has an id in the document, so the others take
   null. When it names one, its `scopeMemberId` is the member 12.3 gives, read from the document's rows: the member
   itself, the lead's member, the transaction's member (the lead's member when the sale was recorded, as E4 writes
   it), the commission's or adjustment's beneficiary, or the payment's payee. Else `IMPORT_INVALID` at that field.
   Without an entity the scope is one of the document's members, or null where 12.3 says so.
9. Checks over the result: `validate_rates()` (HP422 `RATE_TOTAL_EXCEEDS_100`); every commission's earned is ≥ 0 and ≥
   its allocated, and no payment's allocations exceed its amount (else `IMPORT_INVALID`). Then the event
   `import.loaded`.
No agreement acceptances and no invitations are imported.

- 201 answer: `{imported: {categories, services, members, leads, rules, transactions, commissions, adjustments,
  payments, allocations, events}, totals: [{memberId, earnedKobo, paidKobo, outstandingKobo, facilities, onboarded}],
  agentsUnderInactiveMaster: [memberId], replayed}`. `totals` lists every member with `source 'import'`, by id. `categories` and `services` count the rows inserted or updated;
  the others count rows inserted. `agentsUnderInactiveMaster` lists the active field members whose parent is inactive
  (sorted by id; empty when none), for 15.1 step 6.

Made exact while building E5:
- `IMPORT_INVALID`'s detail is `{"field": "<path>"}`, dotted and zero-based (`document.members.3.email`), for the
  document's shape too (`document.format`, a missing or unknown key, a wrong type, an element with other keys), so
  identity-api answers `errors: [{field, messages}]`. The shape is checked first, then each row in the order above,
  inserted on its own, so a CHECK, unique, foreign key or guard failure names its row, and its field where the
  constraint's name gives one.
- An imported row names only the document's own members, leads, transactions, commissions and payments, never a row
  already in the schema (a QA member's), else `IMPORT_INVALID` at that reference; so does an imported event's
  `entityId` (step 8). An allocation's commission must be its payment's member's (`IMPORT_INVALID`, field
  `commissionId`), so `member_totals` reads the same through payments or commissions (5.5).
- Every free-text value (a name, a contact, address or note field, a description, a reason, a payment method, a
  reference) is btrimmed before it is written (5.1), and a blank transaction or payment `reference` is stored as null
  (5.4, 5.5), as the record functions do; an email is stored `lower(btrim())`, a blank contact email as null. A code (a
  status, type, scope or kind) is taken as given and must be one of its values. Names match by `lower(btrim(name))`
  (steps 1 to 3), so a padded name matches the same row whether it is new in the document or already there.
- `admin_import` takes the leads lock after the ledger lock (the order of the lead functions), and refuses an
  invalid `requested_document_sha256` (lowercase hex) HP400 `documentSha256` before both.
- Not done: no event per row beyond the document's `events` and `import.loaded`; no duplicate check on leads; no "not
  after today" check on imported days; a lead's `updated_at` is its `createdAt`; `exportedAt` is checked (an
  instant), not stored.
- The `import.loaded` event's details are the hash and the eleven counts; it is the command's resource. A replay
  answers `imported` as loaded (from that event) and `totals` and `agentsUnderInactiveMaster` as they are now.

## 16. Numbering, files and release

- EARN-1 is its own backend release, renumbered at integration (Q-R3). The ledger check, `check:db`, runtime-roles
  and the rehearsal need concrete file names, so EARN-1 takes a provisional block on #258, as releases H and I did:
  **0210–0214 for E1–E5** (release J, decided on #258 on 4 Dec, takes 0165–0174: lane D, #397 and Rahman's
  four; inpatient and Ola's later files follow it). #258 is the authority. The release contract's gap before 0210
  starts after `EARN_BASE_LAST` (0164), raised on purpose when the release before EARN-1 merges in.
  Staging's last applied file is 0164; production's is read from `migration.schema_migrations` at
  integration. The owner signs the final names and sha256s; until then the names below are provisional.
- Number rules:
  - The DO tags stay neutral (`$earn1a$` … `$earn1e$`), and so do refusal prefixes (`earn1a:` … `earn1e:`).
  - No body, pin or precondition names a number. An earlier EARN file is found by its objects (for example E2 by
    `partner.members`), never by its number, so md5 pins and preconditions survive renumbering.
- Five files, because the audit actor needs no constraint change (Q-R1 B). Q-R1 A was dearer than the design listed:
  ACCESS EXCLUSIVE NOWAIT on `audit.events` is refused whenever any request has an audit insert in flight, and it needed
  two releases, because the dry run runs every pending file in one transaction.
- Files and tables:
  - E1 `0210_partner_codes_and_schema.sql`: schema `partner` and its USAGE grant (5.1), 3 codes, 2 roles, 9 role rows
    (4.2), `auth.admin_change_platform_role` replaced after its md5 pin `887c26b3…` (4.2); audit as the system actor,
    correlation `earn1-partner-codes`, source `hid-earn1`. Its post-check compares only EARN's own role rows (the 9
    rows of 4.2), never a count of all `auth.role_permissions` rows, so another lane's rows landing first do not
    break it.
  - E2 `0211_partner_members_and_agreements.sql`: settings, members, member_parent_history, invitations,
    role_grants, agreement_versions, agreement_acceptances, events, commands; the FK `members.account_id →
    auth.accounts(id)` inline, under SHARE ROW EXCLUSIVE NOWAIT on `auth.accounts`, and ACCESS SHARE NOWAIT on
    `auth.permissions` (it reads E1's codes); the audit pins of 12.1. Beyond the schema (5.1), its applier owns
    `identity.sealed_qa_members` (6.2) and `identity.patients` (5.1).
  - E3 `0212_partner_leads_and_catalogue.sql`: categories, services, leads, lead_services, lead_status_history,
    duplicate_reviews; the three lead link FKs inline, under SHARE ROW EXCLUSIVE NOWAIT on `identity.organizations`,
    `identity.facilities` and `identity.organization_applications`, and on `partner.members` in the same attempt (the
    CREATE TABLE of `leads` takes that lock for its FK to members, so without it first E3 would queue behind a member
    write; measured). E3 does not read `auth.permissions`: E1 and E2 are found by their objects. It refuses
    (`earn1c:`) a database whose `LC_CTYPE` is not C (libc), so `name_key` is the same in every environment.
  - E4 `0213_partner_commission_ledger.sql`: commission_rules, commission_rule_revisions, transactions, commissions,
    commission_adjustments; every foreign key inside schema partner, so no shared table is locked: SHARE ROW EXCLUSIVE
    NOWAIT on `partner.members`, `partner.services` and `partner.leads` in one attempt (the CREATE TABLEs take that
    lock for their foreign keys to them; measured). A member, service or lead write waits for E4's commit; readers and
    row locks do not.
  - E5 `0214_partner_payments_and_reports.sql`: payments, payment_allocations, payment_reversals; the sealed QA step
    (section 14). Its locks, NOWAIT in one attempt, the same on every database, the QA tenant installed or not: SHARE
    ROW EXCLUSIVE on `partner.members` and `partner.commissions` (the payment tables' foreign keys); ROW EXCLUSIVE on
    the four tables the QA step writes (`partner.member_parent_history`, `identity.sealed_qa_members`,
    `auth.accounts`, `audit.events`), as 0151 does; SHARE on `identity.staff_invitations`,
    `identity.organization_applications` and `identity.staff`, so no invitation, application or staff record takes
    a QA address between the check and the commit; ACCESS SHARE on `partner.leads` and
    `partner.commission_adjustments` (the two replaced bodies stay `language sql`, and their CREATE OR REPLACE takes
    that lock on what they name; measured), `identity.sealed_demo_members` and `identity.facilities`; and 0123's
    install lock and the ledger lock, each tried, never waited for. Writers that wait until E5 commits: a member
    created, updated or accepting its invitation; a transaction recorded; a staff invitation sent, accepted or
    cancelled, an organization application submitted or reviewed, a staff record created or edited. Readers, sign-in
    and ordinary account, audit and sealed member writes do not wait. A ledger write or a 0123 install in flight makes
    the attempt try again.
- What the locks of E2 and E3 block (Q-R7, measured by Rahman with 300,000 fictional accounts). The locks exist only
  for the FKs that Q-R7 A keeps (5.1). SHARE ROW EXCLUSIVE on `auth.accounts` blocks less than the design said:
  - Not blocked: ordinary sign-in, refresh and logout write sessions and events, not the account row, so they go on.
  - Waits: a legacy bcrypt account's first sign-in; password resets; admin and platform-role
    changes; email changes and deletions; every account creation: patient sign-up and enrolment, staff and outreach
    invitations, outreach Health ID confirms, organisation activation.
  - On the three `identity.*` tables of E3 the writers of those rows wait in the same way. 0158 is the precedent only
    for `identity.facilities`, which it locks in SHARE ROW EXCLUSIVE NOWAIT; `identity.organizations` and
    `identity.organization_applications` have no SHARE ROW EXCLUSIVE NOWAIT precedent (the design's "as 0158 does"
    said otherwise). Earlier files take NOWAIT locks on both only in weaker modes (ACCESS SHARE, ROW SHARE or SHARE:
    0129, 0136, 0147, 0151, 0155, 0157, 0164), and 0114 took SHARE ROW EXCLUSIVE on
    `identity.organization_applications` without NOWAIT.
  - Each FK is declared inline in its CREATE TABLE (5–10 ms, no validation scan), never with a later ALTER TABLE ADD
    FOREIGN KEY (107 ms on a 50,000-row table).
  - Run E2 and E3 outside outreach events and onboarding peaks, and with no vacuum or analyze running on those
    tables, or expect the busy refusal (55P03).
  - E2's and E3's headers name the writers that wait, as listed here.
- The shared-object footprint, posted on #258 with the booking: 3 permissions, 2 roles, 9 role rows;
  `auth.admin_change_platform_role` replaced, pinned at `887c26b3…`; the shared-table locks above (`auth.accounts` in
  SHARE ROW EXCLUSIVE and `auth.permissions` in ACCESS SHARE in E2; `identity.organizations`, `identity.facilities`,
  `identity.organization_applications` in E3); E5's locks above and its four fixed QA ids (section 14).
- Which file creates each function of section 6 is L1's choice, recorded in each file's header. A function is created
  in the file that holds the tables it needs, or replaced (md5-pinned, CREATE OR REPLACE with the same signature;
  section 6) in a later file when it gains a dependency (for example `admin_member_create`'s `initialRule` and
  `validate_rates()` need E4). The signatures of section 6 never change between files. The flag stays off until every
  file is in, but that does not close every route: the admin routes of section 10 and the QA bypass are served with
  the flag off (section 3), and the start-up probe checks only `partner.session_member(uuid)` (and
  `partner.account_is_partner(uuid)`, 4.5). So at a stop point between files, a route whose function a later file
  creates fails as a database failure and answers 503 `PARTNER_UNAVAILABLE` (section 7), and before the file with
  `partner.session_member(uuid)` every route of sections 8 to 10 does. Release I's `runtime-grants.sql` is the grants
  file at every stop point (section 6).
- Each file: header, one `do` block, NOWAIT locks (50 × 100 ms, then 55P03 "… busy; nothing applied"), preconditions
  pinned by md5 (E2 to E5 also check that `current_user` owns schema `partner`, 5.1), "already applied" and "not in
  the reviewed state" refusals, post-checks (the partner policies' expressions pinned by md5, 5.1), ledger,
  components, compatibility and rollback entries.
- The undo document (the rollback entries) restarts identity-api after the partner schema is dropped, so its start-up
  probe finds no function and the patient login's partner term is off from the first sign-in (4.5).
- Its own backend release; the slot is requested from the coordinator. Its frontend ships in the next production
  frontend run, adding the ninth site (`hid-partner-<env>`).
- A date to watch, whatever EARN does: the gateway VEX and the runtime assessment both expire on **12 December 2026**
  (2026-12-12). After that every backend build is refused until they are renewed, so EARN-1's release (or any other)
  cannot be built past that date without the renewal.
- `PARTNER_HUB_ENABLED` stays false until staging acceptance passes, an agreement version is active and the DPIA is
  updated (PENDING Q-D8 (recommended option assumed)).

Frontend registry ids (health `packages/contracts/src/registry.ts`, service `partners` for section 8 and 9 routes,
service `admin` for section 10; each `proposed()` until hid-system serves it). `partners` is not yet a member of the
`HidService` union there (`admin` is): L3 adds `'partners'` to it, or `r(name, service, ...)` does not type-check:
`partners.invitationOpen`, `partners.invitationAccept`, `partners.invitationAcceptSignedIn` (all three public),
`partners.me`, `partners.agreement`, `partners.agreementAccept`, `partners.overview`, `partners.members`,
`partners.member`, `partners.memberInvite`, `partners.memberUpdate`, `partners.memberInvitationResend`,
`partners.leads`, `partners.lead`, `partners.leadCreate`, `partners.leadUpdate`, `partners.services`,
`partners.categories`, `partners.earnings`, `partners.transactions`, `partners.payments`, `partners.payment`,
`partners.teamPerformance`, `partners.activity`, `partners.report`; `admin.partnerOverview`, `admin.partnerMembers`,
`admin.partnerMember`, `admin.partnerMemberCreate`, `admin.partnerMemberUpdate`, `admin.partnerInvitationResend`,
`admin.partnerServices`, `admin.partnerServiceCreate`, `admin.partnerServiceUpdate`, `admin.partnerCategories`,
`admin.partnerCategoryCreate`, `admin.partnerCategoryUpdate`, `admin.partnerRules`, `admin.partnerRuleCreate`,
`admin.partnerRuleUpdate`, `admin.partnerRuleRevisions`, `admin.partnerLeads`, `admin.partnerLead`,
`admin.partnerLeadCreate`, `admin.partnerLeadUpdate`, `admin.partnerLeadLink`, `admin.partnerLeadUnlink`,
`admin.partnerCommissionPreview`, `admin.partnerTransactions`, `admin.partnerTransactionRecord`,
`admin.partnerCommissions`, `admin.partnerAdjustmentRecord`, `admin.partnerPayments`, `admin.partnerPayment`,
`admin.partnerPaymentRecord`, `admin.partnerPaymentReverse`, `admin.partnerAgreements`, `admin.partnerAgreementPublish`,
`admin.partnerAgreementActivate`, `admin.partnerAcceptances`, `admin.partnerSettings`, `admin.partnerSettingsUpdate`,
`admin.partnerActivity`, `admin.partnerReport`, `admin.partnerImport`. HidApp `partner-web`: services `auth` and
`partners`, `handlesPhi:false`, auth grants staffLogin, session, refresh, logout, otpStart, otpVerify, otpComplete; no
`staffMfa*` grant.

## 17. Change log

| Date | Change |
|---|---|
| 2 Dec 2026 | Frozen from the approved EARN-1 design (owner Q301 A; Q-O1 to Q-O13 at the recommended options, Q-O10 earn@ and earn2@). Q-R1 to Q-R7 and Q-D1 to Q-D10 built at their recommended options, marked PENDING. Made exact here, beyond the design: `role_grants` holds 17 rows (not 13); HP410, HP429 and HP503 added; `invitation_open` returns an outcome instead of raising so attempts commit; `invitation_send_result`, `audit_refusal`, `gate_open`, `compute_commissions`, `member_totals`, `duplicate_matches` and `identity_name_match` named; every write takes the idempotency pair and every update the row version; `admin_import` takes the document hash; agreement activation is one-way and in sequence order; `partner.commands` stores the key as `commercial.commands` does; admin `rule.save` split into create and update; payment body field `paymentMethod`. |
| 2 Dec 2026 | After review, before any lane built on it. (1) Invitation secrets: identity-api generates the invitation id and passes it in (`requested_invitation_id` on #14, #16, #33, #35 and `invitation_issue`); the `link` HMAC covers invitation id and token only (as staff invitations), the `email-code` HMAC email and code; a resend reads the address first through `member_get` / `admin_member_get` and passes it as `requested_email` (HP412 `VERSION_CONFLICT` if it changed). (2) The six functions whose route sends email return an internal `{body, notify}` envelope; `invitationSent` comes from the send, or on a replay from `last_sent_at`; an invitation replay never sends. (3) The import hash is RFC 8785 (JCS) over `document`, checked by identity-api, not by the database (jsonb keeps no text); `admin_import` records the verified hash. (4) Adjustment and reversal reasons that are too short are HP422 `REASON_TOO_SHORT` with a field error, as design defect 15 says (was HP400). (5) An admin may correct an unlinked member's invitation `email` (`members_guard` relaxed; the pending invitation is cancelled). (6) Import semantics made exact: categories and services upserted by name (the source of the default rates), unknown names, revision 1 per imported rule, one status-history row per imported lead, final checks. (7) PENDING markers added for Q-R1 (`@NoAudit()`, five files), Q-R4 (accept-signed-in), Q-R6 (`is_qa`, the same-`is_qa` parent, `QA_ADDRESS_REQUIRED`, `requested_qa_only`, `includeQa`, section 14) and Q-D5 (`partner.team.read`, master views of agents' contact fields); a marker on a heading covers its section. (8) Replays answer the resource's current representation (`partner.commands` stores the resource id only); the 6.2 writes and the section 8 routes take no idempotency key, and each says why. (9) 4.2: the two new roles also hold `platform.admin.access`: nine role rows, not seven. (10) Section 3: through the unchanged gateway every identity-api 503 reaches browsers as `UPSTREAM_UNAVAILABLE`; screens branch on the status. (11) The import body is at most 1 MiB (the gateway's default; not 16 MiB), with a route parser of 1 MiB in identity-api. (12) `grant usage on schema partner` to the two runtime roles. (13) The identity-api code that must take `SiteProduct` is named. (14) The ops email's admin link is `/admin/partners/members/<memberId>`. (15) The partner emails are plain text, like the staff invitation, not `email-layout.ts`. |
| 2 Dec 2026 | Nits after the second review (no owner decision changed). (1) `partner.admin_caller` takes one code; `admin_import` calls it twice, ledger then manage (6.1, 6.4). (2) Section 3: sign-in is not gated by the flag; with it off a non-QA partner's `POST /auth/login` and `GET /auth/session` on earn. answer 200 (session issued) and `GET /me` answers 503 `PARTNER_UNAVAILABLE`, `UPSTREAM_UNAVAILABLE` at the browser; without the schema, login and session answer 503 too. (3) Money naming: a commission's paid share is `allocatedKobo` everywhere (the `commission-earnings` report row was `paidKobo`); `paidKobo` is only a member's payments total (5.6). (4) Recorded here, as made in the first freeze or its fixes: the go-live order puts the owner's agreement activation before the QA smoke (section 14; the design ran the smoke first, which cannot pass the gate while v1.0 is inactive); `partner.invitation_issue` is an internal helper with no grant (6.1; the design listed it with the session and invitation functions identity-api calls; identity-api reaches it only through #14, #16, #33 and #35); `GET /me` needs `partner.self.read`, which both member types hold (the design said "any partner"); new 1.1 maps the design's 16 defects to where they are covered, with 13 (success modal) and 15 (client-side reason hint) carried for L3 and L4. (5) Audit: admin handlers are `admin.partner.<name>.request`, so the interceptor's HTTP row is `api.admin.partner.<name>.request` and the function's command row `admin.partner.<name>` (12.1, 12.2, section 10). (6) Turnstile: `partner-login` only in `LOGIN_TURNSTILE_ACTIONS`, `partner-reset` only in `RECOVERY_TURNSTILE_ACTIONS`, `partner-invitation` only in the `TurnstileAction` union; `otp.controller.ts` maps `partner-reset` to audience `staff`. (7) CORS: `CORS_ORIGINS` comes from `browserSubdomains` through `commonApi` and reaches all six API workloads; production `earn`, staging `earn.staging`, development `earn.development`. |
| 2 Dec 2026 | Fixes after the third review (no owner decision changed; Q-O1 still means no gateway change). (1) Import of agents under an inactive master: the hub's `check_hierarchy` checks only the agent's row, so its data can hold them. `members_hierarchy` now requires an active parent only on insert, on a parent change or when the row is set `active` (setting an agent inactive no longer checks the parent), and admits an inactive master as the parent on an insert with `created_by_account_id` null (the import and E5's QA step only). `admin_import` inserts masters before field members; the transform never reassigns; the 201 answer gains `agentsUnderInactiveMaster`, and 15.1 step 6 moves those agents before invitations go out (5.2, 15.1, 15.2). (2) Section 16: between files the admin routes and the QA bypass are served with the flag off, so a route whose function a later file creates answers 503 as a database failure; the flag does not keep them off. (3) `HidJwtClaims.product` (`auth.types.ts`) added to the code that must take `SiteProduct` (section 3). (4) The patient login's `workforceSql` adds the `partner.account_is_partner` term only while the probe finds the function, so a database without the EARN files never breaks a patient login (3, 4.5). (5) Section 7: a 413 `PAYLOAD_TOO_LARGE` row for `POST /imports`; `IMPORT_INVALID` is also raised by identity-api (non-integer numbers). (6) Section 6 "Writes": only the function of a PATCH, PUT or DELETE route takes `requested_row_version`; rows a command updates on the way are locked, not versioned; `agreement_versions` has no `row_version` (5.1). (7) PENDING markers added: Q-R6 (`session_member.is_qa`, the probe, sign-in with the flag off, the 503 row, `IMPORT_NOT_ALLOWED`, import `is_qa` false), Q-R4 (the two 4.5 bullets), Q-R7 (`members.account_id` FK, the E2 and E3 locks), Q-D6 (the payment envelope and email), Q-R3 (release slot), Q-D2 (section 1 written as a marker); the scope rule now says a marker in a bullet, row or paragraph covers that item, or the part it names. (8) Defect 13 is carried by L3 and L4 (the hub's editor serves both). (9) The ops email's admin origin in development is `http://localhost:5173`. (10) Registry: L3 adds `'partners'` to `HidService`. (11) CORS: ocr-worker also takes no `CORS_ORIGINS`. (12) EHR_PLANNED_CONTRACT's pointer gives the Q-R1 A file count as the other two documents do. |
| 2 Dec 2026 | Rahman's database answers (comment 7332181513, to the questions in comment 7329913726): Q-R1 to Q-R7 decided at the recommended options with his corrections; every PENDING Q-Rn marker removed (Q-Dn markers kept); no owner decision changed. (1) Q-R1 B with partner HTTP requests audited: no `@NoAudit()` on the product; a request whose actor carries `partner` is a `system` row with the account, action `api.<method>.<path>` and details `{method, route, status, partnerMemberId}`; who writes what; `partner.events.correlation_id` (no index on `audit.events`); E2's audit pins (12.1, 5.2, sections 7 to 9). (2) Q-R2 must-fix: the policy is owner-relative (`(select current_user) = (select pg_get_userbyid(c.relowner) ...)`, exact equality, pinned by md5); E2 to E5 check that `current_user` owns schema `partner`; the rationale is functional; suite and runtime-roles tests (5.1). (3) Q-R3: provisional 0210–0214 for E1–E5 on #258, pending the owner's signature of the final names; neutral DO tags and refusal prefixes; no number in a body, pin or precondition; staging 0164, production read at integration; the shared-object footprint; E1's check compares only EARN's own role rows; the 2026-12-12 VEX and runtime assessment expiry (section 16; section 14 refusals now `earn1e:`). (4) Q-R4: the partner branch is the first step of `CurrentStaffContextService.resolve()`; no platform authority on an earn. actor; the provider-portal switch and maintenance mode close earn.; `PARTNER_NOT_ACTIVE` is a DomainProblem (one `auth.login.refused` row, no lockout count); deactivated mid-session stated; `@PartnerAllowed()` only on `/auth/session` and `/auth/logout`. 8.4 becomes the simpler public route Rahman offered: the account's password plus the acceptance cookie, no session, so the pending-invitation actor and the cookie threading through sign-in, refresh and every request are dropped; an expired cookie answers "Invalid credentials" and counts toward the lockout; function 3 becomes `partner.invitation_email(uuid)` (its only use is 8.4); the cookie path narrows to the invitation routes (section 3, 4.5, 6.2, 8). (5) Q-R5: the partner block at the end of `runtime-grants.sql` keeps release I's file an exact prefix; `partner` out of the schema-wide revokes; a per-file partner block in `runtime-roles.integration.sql`; CREATE OR REPLACE with the same signature; no `to_regprocedure` guards (section 6). (6) Q-R6 must-fix: a member and its account are on the same side, else 403 `ACCOUNT_NOT_ELIGIBLE` with nothing written; the seal is written only in `new_account` mode; CHECK `members_qa_address_ck`; the lead link, reassignment and duplicate check stay within one side (new HP422 `QA_SIDE_MISMATCH`; `duplicate_matches` takes `qa_side`); E5 copies 0151's QA steps; ownership check and md5 pins of 0123's helpers (5.2, 6.1, 6.2, 6.4, 7, 14). (7) Q-R7: the narrower description of what waits on `auth.accounts`; FKs inline in CREATE TABLE; E2 and E3 run outside outreach and onboarding peaks and with no vacuum or analyze on those tables; headers name the waiting writers; the design's "as 0158 does" corrected; no FK on `*_by_account_id` (5.1, section 16). Contract points: (a) L2 widens `PlatformRoleCommandDto`; 4.2 lists what `platform.admin.access` alone gives; E1 pins `admin_change_platform_role` at `887c26b3…`. (b) USAGE: without it the probe raises 42501; granted in E1 and `runtime-grants.sql` to the two roles only; any probe error is absent (section 3, 5.1). (c) Import exception: relaxes only "parent active", keyed on a new immutable `members.source` column (`created_by_account_id` also immutable); step 6 enforced in the database with HP422 `PARENT_NOT_ACTIVE_MASTER` on invite, resend and accept (5.2, 6.2 to 6.4, 15). (d) `workforceSql`: `account_is_partner` checks no actor and reads no `app.*` setting; identity-api re-runs the lookup without the term on 3F000, 42883, 42P01 or 42501 and marks the probe absent; the undo document restarts identity-api with the term off; Health ID and phone sign-in need no term under Q-D9 A, with a suite case (4.5, 16). INTERFACE_CONTRACT and EHR_PLANNED_CONTRACT's EARN-1 entries follow. |
| 2 Dec 2026 | Fixes after the review of Rahman's answers (no decision changed). (1) 12.1: for a partner actor the interceptor also drops `actorSubject` (and the membership, organization, facility and patient ids), as `AuditService` refuses a `system` row with a subject, and its failure path records `status`; both are code changes beside `actorType()`. (2) 12.1: a request `SecurityGuard` refuses never reaches the interceptor; the guard's `auth.authorization.denied` row for a partner actor follows the same `system` rule (Q-R1 row in section 2 follows). (3) 12.1: `/auth/session` and `/auth/logout` are on the `@AuditFailuresOnly()` auth controller, so only their failures get an interceptor row. (4) 12.1 "Who writes what": `actor_account_id` is null for `partner.invitation.open` and `partner.invitation.send-result`, and `details.partnerMemberId` is left out when no member is known (`not_found`). (5) 4.5: `performLogin`'s refusal branch is widened to admit `PartnerNotActiveProblem`; `isProductGateRefusal` is not widened. (6) Section 3: the 8.4 DTO also checks `partner-invitation`. (7) 6.2: `new_account` mode meets the same-side rule by construction. (8) 6.4: `admin_lead_link` reads the QA organizations through `identity.sealed_qa_ids('organization')`, and the file that creates it makes the ownership check and pins the helpers (6.2). (9) Section 16: no SHARE ROW EXCLUSIVE NOWAIT precedent on `identity.organizations` and `identity.organization_applications` (weaker NOWAIT modes exist). (10) 4.2: `platform.admin.access` alone opens the imported configuration route but lists no row. (11) Section 14 and 6.2: E5's ownership check is stricter than 0151's on purpose, and why. |
| 5 Dec 2026 | Settled while building E2 (no owner decision changed). (1) `agreement_versions.body_sha256` is generated through a new internal IMMUTABLE helper `partner.body_sha256(body text)` holding the expression of 5.2 (`convert_to` is STABLE, so PostgreSQL 16 refuses the expression itself in a generated column), and E2 refuses a database whose encoding is not UTF8. (2) E2 creates `partner.member_totals` (zeros) and `partner.validate_rates()` (no check) as stand-ins, exact while no lead, ledger, payment or rule table exists; E3-E5 replace them (CREATE OR REPLACE, same signature and columns), so no member function is replaced but `admin_member_create`, which answers 503 `PARTNER_UNAVAILABLE` to an `initialRule` until E4. (3) Two more internal helpers with no grant: `partner.member_json(uuid, boolean)` and `partner.event_json(partner.events, boolean)` build MemberRow, AdminMemberRow and Event in one place. (4) `partner.commands.resource_id` for settings and agreement writes is the id of the event the command wrote; a replay reads the version from it. (5) `partner.audit` takes the accepting account of `partner.invitation.accept` from `details.accountId`. (6) `invitation_accept` in `new_account` mode also refuses 403 `ACCOUNT_NOT_ELIGIBLE` unless the account was made in this transaction and has no role, staff record, membership or patient and is neither QA nor demo. (7) E2 also requires the applier to own `identity.patients` (the patient-only test reads every row) and takes ACCESS SHARE NOWAIT on `auth.permissions` (it reads E1's codes) beside its SHARE ROW EXCLUSIVE on `auth.accounts`. Sections 5.1, 5.2, 6.1, 6.2, 7 and 16 now say (1), (3), (6) and (7) themselves. After review of E2 (no owner decision changed): (8) a write without a correlation id is refused (HP403 `PARTNER_NOT_ALLOWED`), so an event and its command's audit row always share one (5.2, 6.1); (9) with `requested_qa_only`, an `invitation_open` pair that matches nothing answers `not_found` and counts nothing (6.2); (10) the audit rows name the invitation's member whenever it is known: a `locked` open reached by a wrong code, and `audit_refusal` for the invitation actions (6.2, 12.1); (11) a `member_update` replay answers 404 once the member has left the caller's scope (6, "Replays"); (12) the PATCH and PUT answers carry `replayed` like every other write (6, sections 9 and 10); (13) `admin_member_update` locks its member and the agents it moves `for no key update`, so an agent's concurrent write cannot deadlock with it (6, "Writes"); (14) `agreement_versions.body_markdown` is stored btrimmed, as every text column (5.2). |
| 5 Dec 2026 | Settled while building E3 (no owner decision changed). (1) Three internal functions with no grant: `partner.lead_json` (LeadRow and AdminLeadRow in one place), `partner.lead_commissions` (a stand-in answering `[]` until E4 or E5 builds EarningRow, so no lead entry point is replaced) and the trigger `partner.lead_services_guard()` (5.3, 6.1). (2) `services_rate_ck` requires the value when a type is set (5.3). (3) A partner naming a member outside its scope gets 404 `MEMBER_NOT_FOUND`; `lead_update` refuses a lead whose member is inactive; unknown categories and services are 422 like inactive ones, and on an update only a changed category and added services are checked (6.3). (4) The admin's `POTENTIAL_DUPLICATE` carries `matchedLeadIds`; reason rules (6.4). (5) `admin_lead_link`'s order, a facility's side and the application's facility, field details on `LINK_MISMATCH`, relink in place, unlink of five columns and of an unlinked lead, empty link event details (6.4). (6) E3 also locks `partner.members` NOWAIT (16). After review of E3 (no owner decision changed): (7) the admin leads list's own filters, with no `status`, and what `memberId` means on each admin list: the member and its direct agents on the members list, the attributed member only on the leads list (6.4, 10); (8) the services' descriptions are PENDING the owner's texts: E3 seeds '' until the owner supplies them, and the import never brings them (5.3); (9) an empty `name_key` matches nothing in `duplicate_matches` and `identity_name_match`, which reads every facility (6.1); (10) a list filter that names an id outside the scope answers an empty page (4.4, 6.3); (11) a lead's activity is the events whose entity is the lead or whose `details.leadId` names it, and `transaction.recorded` carries `leadId` (6.3, 6.4, 12.3); (12) a partner's lead replays answer 404 once the lead has left its scope, and a replay whose resource no longer exists (only after an undo) answers that resource's 404 (6, "Replays"). |
| 5 Dec 2026 | Settled while building E4 (no owner decision changed). (1) Three internal helpers with no grant build the ledger's answers in one place: `partner.rule_json` (RuleRow; a revision's `before` and `after` are its five keys), `partner.transaction_json` (TransactionRow and AdminTransactionRow) and `partner.earning_json` (EarningRow, with the beneficiary for GET `/commissions`); E4 also makes `partner.commission_balance` as a stand-in (allocated 0, exact while no payment table exists), so EarningRow, `lead_commissions` (replaced once, here) and GET `/commissions` are E4's and E5 replaces only `commission_balance` and `member_totals` (6.1). (2) `validate_rates()` counts percentages only, checks members of any status, is read as date ranges with the same violations as the literal reading, and names the first violation in its detail `{memberId, serviceId, onDay}` (6.1). (3) `resolve_rate` skips an inactive rule (the active one before it applies again) and answers no row for a null argument (6.1). (4) The percentage formula is computed in `numeric` with the same results; amounts and rate values of 2^53 or more are HP400; a 100% split can round above the amount and is refused as written (5.1). (5) The preview's refusal order and field details; a preview writes no audit row; the record holds the lead `FOR SHARE`, takes the expected hash as lowercase hex only (else HP400 `expectedPreviewSha256`), and its events' and audit row's details (6.4). (6) A transaction's `reference` is btrimmed, at most 200, blank stored as null, unique as stored (5.4). (7) HP404 `TRANSACTION_NOT_FOUND` for a replay whose transaction no longer exists, and `RULE_NOT_FOUND` for a rule's (7; 6, "Replays"). (8) The admin rules, transactions and commissions lists' filters, the commissions list's days on the transaction day (6.4, 10). (9) Rule saves: past and future days, inactive members and services allowed; the PATCH's keys and the merged percentage; `rule.saved`'s and the audit row's details (6.4). (10) `initialRule`'s errors and the audit row's `ruleId` (6.4). (11) E4's lock on `partner.members`, `partner.services` and `partner.leads`, and no shared table (16). After review of E4 (no owner decision changed): (12) E4 also replaces `member_invite` (E2's body, pinned, with one line added): it ends with `validate_rates()` under the ledger lock it already takes, after the new agent's first history row, so a master's invite that would put a rate total above 100% is refused (HP422 `RATE_TOTAL_EXCEEDS_100`, nothing written; the detail names the agent it would have made, which is not kept). Every parent change now runs the check, as 7 says. Without it the violation would stay, and every later admin rate, service, member create and parent or status save, for any member, would be refused until a rule changed; moving or deactivating the agent would not clear it. E2's note (2) above, that no member function but `admin_member_create` is replaced, no longer holds (6.1, 6.3). |
| 5 Dec 2026 | Settled while building E5 (no owner decision changed; Q-D2, Q-D3, Q-D5 and Q-D6 still built at their recommended options). (1) Payment references follow E4's transaction rule (btrimmed, at most 200, blank null, unique as stored); three read indexes; the rule that an allocation stays with its payment's member and within the payment's amount is the functions', not a trigger's (5.5). (2) A member's outstanding counts the allocations to its commissions (5.6). (3) Replays of a payment, reversal or adjustment whose row is gone answer 404 `PAYMENT_NOT_FOUND` or `COMMISSION_NOT_FOUND` (only after an undo); the payment email is rebuilt on a replay even after a reversal (section 6, 7). (4) Three internal helpers with no grant: `payment_json`, `registrations_json` and `report_rows`; `commission_balance` and `member_totals` stay `language sql` (6.1). (5) E5 also pins `identity.sealed_qa_facility` and checks the ownership of `identity.sealed_qa_members` on every database (6.2). (6) The partner overview's figures and the partner's own reads (6.3). (7) `admin_record_payment`: the body's keys, `commissionIds` as its own argument only, an empty or repeated selection refused, the refusal order, a selected commission that gets nothing, `COMMISSION_NOT_ELIGIBLE`'s detail, payments to inactive or QA members allowed, and the events' details; `REASON_TOO_SHORT` before the ledger lock and before the 404s in `admin_adjust` and `admin_reverse_payment`; the admin payments list's filters; the admin overview's top 10 (6.4, 10). (8) The report filters, order and rows (9.1). (9) The QA step's ids, the partner-member address rule, its audit row and the redo after the undo (14). (10) The import's error path, its own-rows rule, the cross-member allocation check, what it does not do and its replay (15.2). (11) E5's locks and the writers that wait (16). Not changed: a payment's recipient is null only when the member has no account (section 6, as written). After review of E5 (no owner decision changed): (12) the import btrims every free-text value, stores a blank transaction or payment reference as null and matches names by `lower(btrim(name))`, as the record functions do (15.2); (13) an imported event names its action's entity type, its `entityId` is null or the document's own row of that type, and when it names one its scope is the member 12.3 gives from that row; the transaction's member for `transaction.recorded` (12.3, 15.2); (14) the undo sets inactive the agents under the QA master before the master; their accounts stay (14). |
| 7 Dec 2026 | The owner's answers of 7 Dec (the coordinator, relaying the owner; #258 comments 7480712086 and 7480860940), for E2. (1) Q-O8 A: nothing is imported, and the old hub is retired (section 15 is rewritten with E5's lines). `members.source` is `manual` or `qa_seed`; the insert exception for an inactive parent is gone, so every insert needs an active parent; `import.loaded` leaves the event actions and `admin.partner.import.load` leaves the actions `audit_refusal` takes; the refusals for an agent whose master is inactive stay (2, 5.1, 5.2, 6.4, 9, 12.3). (2) Agreement v1.0 is the hub's text, the body of the insert in D-Eminence/hid-earn `supabase/migrations/202610230006_agreement.sql`, placeholders included, stored without its final line break and nothing else changed; both sha256s are given (`5acabaa3…` as written, `a6881a5e…` as stored). PENDING the owner's three edits (the legal entity name placeholder, the notice period in 12.1, "Draft for Legal Review" on the version line): the text and its sha256 are provisional (intro, 5.2). (3) Invitation caps: the 50 pending does not bind while invitations expire in 24 hours; it stays as a backstop (8.4). |
| 7 Dec 2026 | The owner's answers of 7 Dec (the coordinator, relaying the owner; #258 comments 7480712086 and 7480860940), for E3. (1) The eight services' descriptions are the hub's, word for word from D-Eminence/hid-earn `supabase/migrations/202610230003_seed.sql` (lines 4-8); the names were already the hub's spelling. PENDING the owner's texts is cleared (intro, 5.3). (2) Q-O8 A: the import notes on the services and on `leads.created_by_account_id` go (5.3). (3) `name_key` is computed under the C character type: E3 refuses (`earn1c:`) a database whose `LC_CTYPE` is not C or whose locale provider is not libc. C with libc is what this repository's databases are made with (`initdb --no-locale`); the RDS setup in `infra/` names no locale, so the live value is not known from the repository (5.3, 6.1, 16). |
| 7 Dec 2026 | The owner's answers of 7 Dec (the coordinator, relaying the owner; #258 comments 7480712086 and 7480860940), for E4. (1) Q-O8 A: the ledger takes no imported row. `source` is `manual` only on transactions, commissions and adjustments, and the import branches of their CHECKs go, so every transaction carries its recorder and preview hash and every adjustment its recorder; `commission_rules.created_by_account_id` loses "(null for imports)"; AdminTransactionRow's `source` is `'manual'` and its recorder and hash are never null (5.4, 10). (2) A lead that has left a partner's view (its member moved to another master or became independent, or the lead was reassigned) is shown as moved: TransactionRow and EarningRow carry `moved`, and `leadId` and `leadName` are null when it is true; amounts, days and totals stay. It is judged from `member_parent_history` on the Lagos day of reading, not the transaction day. `transaction_json` and `earning_json` take a third argument, `viewer uuid default null`; `transactions_list` passes the caller; `lead_commissions` and the admin functions pass none (4.4, 6.1, 6.3, 9). (3) The owner confirmed rounding half away from zero per row (5.1); no PENDING marker carried it, so nothing is removed. |

# HID Secret Rotation and Git Baseline Readiness

**Status:** local pre-release audit complete; external secret administration and
release approval remain pending.  
**Audit date:** 2026-08-12  
**Authority:** this document is the single rotation and Git-baseline record for
the HID 1.0 convergence baseline.

## Scope and method

The audit scans the canonical source roots `apps`, `services`, `packages`,
`gateway`, `infra`, `scripts`, and `docs`, plus root policy/configuration
files. It excludes generated output, dependencies, local environment files,
editor state, and the explicitly historical `identity/` and
`upstream_snapshot/` directories. The scanner detects high-confidence private
keys, cloud access/session keys, GitHub tokens, Cloudflare and hosting tokens,
Supabase service roles, database password URLs, presigned URLs, service-account
private keys, SMTP/provider credentials, OAuth secrets, signing keys,
access/session cookies, and raw NIN values in non-test context. It prints only
finding locations and rule names, never values.

The local result is zero high-confidence secret findings in canonical text and
built frontend artifacts. Frontends are checked to use the public `VITE_`
environment prefix only; server-only secrets and database contracts are rejected
from source and output. A Turnstile **site key** or other public client
identifier is not treated as a secret and is never accepted as a substitute for
its server-side counterpart.

The current audit run passed all required local gates. A fresh authorized
disposable PostgreSQL 16.14 acceptance run applied `0001` through `0028`, left
zero pending, passed schema/RLS/ownership, non-owner denial, verified-TLS,
API outage/recovery/SIGTERM, OCR Worker and Event Dispatcher concurrency
checks, and removed its temporary cluster. No external database was contacted.

The scan intentionally does not treat an environment-variable name, a secret
reference, an identifier, or a placeholder as evidence that a credential was
committed or exposed. A focused, value-free scan of all locally reachable Git
objects found no high-confidence private key, AWS access key, GitHub token,
Supabase service-role key, database-password URL, or presigned AWS URL.

## Rotation inventory and required external action

No credential values are reproduced in this record. “Referenced” below means a
configuration name or public identifier was observed; it does **not** mean the
associated credential value was found.

| Item | Evidence and environment | Rotation / revocation action | Configuration update needed |
| --- | --- | --- | --- |
| Retired Vercel deployment token | The prior local workflow source referenced a GitHub Actions secret name only; no token value was found. The workflows have been removed from the canonical baseline. | Delete/revoke the GitHub Actions secret and the corresponding Vercel token in the retired Vercel team/project before final release. This is retirement hygiene, not a finding of exposure. | None in HID source; Vercel is not a target. |
| Vercel organisation/project identifiers | Historical workflow identifiers were configuration metadata, not credentials. The workflows are removed. | No secret rotation required. Retire the old Vercel project linkage if it still exists. | None. |
| Supabase URL and anonymous client key | Present only in ignored local Web configuration as public client identifiers; Supabase has no canonical runtime role. No service-role value was found. | No credential rotation is required solely for an anonymous public key. Review Supabase RLS and disable/archive the historical project according to its retirement plan. | Remove or replace the ignored local values only if local development is moved to another source. |
| Sentry DSN and PostHog client key | Present only in ignored local Web configuration as public browser telemetry identifiers. | No secret rotation required. Disable or replace the historical ingestion/project configuration when it is retired. | Update ignored local browser configuration only when a replacement project is approved. |
| Local database URL, authentication signing secret, and login pepper | Found only in ignored local development files; database endpoints classify as local. No canonical or Git-history value was found. | If any value was copied outside isolated local development or might be reused in a shared environment, generate a new independent value before use. | Place the replacement in the approved secret store/runtime environment, never in source or an `.env.example` file. |
| Cloudflare, AWS, GitHub, database-release, Turnstile-secret, NIN, FCM, Novu, SES/Termii/Meta/Brevo and similar provider credentials | Interfaces, placeholders, and secret-store references exist where required by the target design, but no credential value was found in canonical source or the focused history scan. | Do not invent or rotate a non-evidenced value. Mint, scope, and record each real production credential through the provider/secret-management change process before deployment. | Configure only through Cloudflare/AWS/provider secret mechanisms and ECS/runtime references; no frontend or Git source update may contain values. |

**OTP HMAC key (`OTP_HMAC_KEY_B64`, `OTP_HMAC_KEY_VERSION`) and outreach claim codes (0120).** The OTP key
also keys the claim codes of Health IDs created at an outreach with no contact; each claim row stores
the OTP key version it was keyed with (`identity.outreach_health_id_claims.hmac_key_version`), and the
claim flow verifies with that version's key. **Before a new OTP key or a new NIN encryption key
(`NIN_ENCRYPTION_KEY_B64`, `NIN_KEY_VERSION`), read the next paragraph too: card links need a check first.** For the
claim codes alone a new OTP key version may be introduced at any time, but an old version must stay available to
identity-api (not retired) while any unclaimed, unexpired claim code was created under it: up to 180 days after the
last such creation
(`select hmac_key_version, max(expires_at) from identity.outreach_health_id_claims where claimed_at is null
and invalidated_at is null group by 1`). The claim row's unproven phone is encrypted under the contact
key named by its `contact_key_version` (`signup-derived:<OTP_HMAC_KEY_VERSION>` or `NIN_KEY_VERSION`):
that key version must also stay available while such a claim holds a phone
(`select contact_key_version, count(*) from identity.outreach_health_id_claims where phone_lookup_hmac is
not null group by 1`, which must show no row for that version). The phone is removed once the claim can no
longer be used or the registration is redacted, by each creation and 0116's daily sweep in batches, so a
spent claim may hold its key version for up to a day; check the query rather than the expiry date. In non-production without `OTP_HMAC_KEY_B64`, identity-api uses a
process-local key that changes on restart, which invalidates claim codes made there.

**The OTP HMAC key, the NIN encryption key and card links (0186).** The OTP key also makes every keyed value of a
card link: the link's token, the receiver's address, the request, the network, the codes, the stop links in the emails
and the stopped addresses. Only a code says which version made it (`identity.card_share_codes.key_version` is
`OTP_HMAC_KEY_VERSION`); the others hold no version. A link's token and a stopped address can't be keyed again, since
the database never holds them as they are. identity-api reads one OTP key, so from the moment it has a new one:

- a link sent before answers as ended to the person it went to, though the patient's list shows it as active until its
  end, 7 days after it was sent at the latest: change the key when no link is live
  (`select count(*), max(expires_at) from identity.card_shares where ended_at is null`), or expect patients to send
  again. A code not used yet goes with its link; which key made it, and until when it works (10 minutes at most), is
  `select key_version, max(expires_at) from identity.card_share_codes where consumed_at is null and invalidated_at is
  null group by 1`;
- an address that asked for no more card emails is no longer recognised, and a stop link in an email already sent still
  answers as if it had worked (204, as for every well-formed one) but stops nothing. A stop has to go on working, so
  while `select count(*) from identity.card_share_address_blocks where removed_at is null` is not 0, the old key must
  stay available to identity-api for the stops, which needs a change to identity-api first;
- the daily limits per address start again.

The receiver's address and the patient's private label are encrypted with the NIN encryption key
(`NIN_ENCRYPTION_KEY_B64`); a live link names its version (`identity.card_shares.recipient_key_version`, `NIN_KEY_VERSION`; letters, digits and `.`, `_`, `:`, `-` only).
identity-api decrypts under its current version alone, so after a change no code can be sent for a link that is still
live under the old one (503 `CARD_SHARE_UNAVAILABLE`) until it ends, and the patient's list shows its masked address
alone (`select recipient_key_version, count(*), max(expires_at) from identity.card_shares where ended_at is null group
by 1`). The tables' owner runs these queries; no service may read the tables. How long each of these values is kept is
in `docs/INTERFACE_CONTRACT.md` section 59 and `docs/MIGRATION_RUNBOOK.md`, "0186".

Before an approved deployment, the release owner must confirm that retired
Vercel and historical Supabase resources are no longer able to serve HID,
revoke any still-live retired-provider tokens, and record the new target
credentials by provider, owning environment, secret reference, rotation owner,
and last-rotated date in the approved external secret inventory. This repository
must retain only names and references, never values.

## Git baseline safety

`main` is an orphan-style clean baseline: it has one initial commit containing
only `README.md`. The index is empty. Legacy local refs exist separately, but
they are not ancestors of `main` and are not part of the baseline history. They
must not be pushed with the new baseline without explicit maintainer review.

The intended review/staging set is canonical source and documentation only:
root policy files, `CODEX.md`, `package.json`, `apps/`, `services/`,
`packages/`, `gateway/`, `infra/`, `scripts/`, and `docs/` (plus
legitimate package lock files where they already belong). No staging, commit,
push, tag, or deletion of historical artifacts is performed by this audit.

Root `.gitignore` excludes local `.env` forms, build output, dependencies,
coverage, editor/agent state, `identity/`, and `upstream_snapshot/`, while
preserving `.env.example` templates. `.dockerignore` applies the equivalent
build-context exclusions. The historical directories remain on disk and are
ignored rather than deleted.

## Migration and data-boundary assurance

`scripts/verify-migration-ledger.mjs` pins the accepted SHA-256 checksums for
migrations `0001` through `0028`. It fails if an accepted migration is edited,
missing, reordered, or if an unreviewed extra migration is introduced. Migration
`0028_identity_notification_migration_state.sql` is the accepted additive
migration: it adds HMAC-only OTP/rate-limit state, progressive assurance,
restricted legacy identity-link evidence, encrypted revocable device
registrations, and PHI-free notification delivery reconciliation. It creates no
plaintext OTP, device token, notification body, raw contact value, or raw NIN
store.

Existing runtime roles are explicitly `NOBYPASSRLS`; public access to the new
tables and notification schema is revoked. The disposable PostgreSQL acceptance
suite verifies the applied migration ledger has zero pending entries together
with schema, grants, RLS, non-owner denial, and TLS boundaries. RLS remains a
defence in depth for protected data; table ownership and explicit least-
privilege grants remain the primary service boundary for internal state.

## Required final gates

Before staging, rerun:

```text
npm test
npm run verify
npm run build
npm run build:cloudflare
npm run acceptance:container:database
git diff --check
npm run verify:prebaseline-git
```

Passing local checks does not authorize a deployment. DNS, Cloudflare, AWS,
Vercel, Supabase, email/SMS/push, NIN, and other external provider actions
remain separate, change-controlled approvals.

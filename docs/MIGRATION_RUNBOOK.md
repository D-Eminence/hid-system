# HID 1.0 Identity and Data Migration Runbook

### Customer history and file access — section 1 (2026-10-03)

Use the additive 0062 contracts and protected export/scanner/import tools in
[CUSTOMER_DATA_COMPLETION.md](CUSTOMER_DATA_COMPLETION.md). Genuine four-file scans,
remaining source rows, reviewed settings mappings and NIN owner confirmation are
still live inputs. The candidate now contains 64 immutable files. Existing
recovery, review/release and populated-copy gates precede AWS execution.

### Additive medical history importer (2026-10-03)

Use the staging-only, dry-run-default medical importer against the already verified
parent after migration 0061. Preserve original encryption-key reference and source
seal. Local checks and live prerequisites are in
[IMPORTED_MEDICAL_HISTORY.md](IMPORTED_MEDICAL_HISTORY.md). This preserves source
authorship/history without fabricating encounters; attachment downloads await
verified object bindings and genuine clean scan evidence. Do not replay the old
full import against current staging.

Status: repository tooling, additive schema, deterministic fixture rehearsal,
and reconciliation contracts are implemented. No live HID 1.0 read, object
copy, AWS migration, cutover, credential rotation, or decommissioning has been
performed.

Supabase is a read-only legacy migration source in this runbook. It is not a
supported runtime identity, database, storage, or authentication dependency.
The target runtime supports local credentials and approved OIDC only.

## 1. Non-negotiable invariants

1. Preserve every valid patient UUID and HID code byte-for-byte.
2. Identity remains the only canonical patient/HID authority; no EHR patient
   copy is created.
3. Never update a same-key/different-content target row. Record a blocking
   conflict, correct it through governance, and create a new run.
4. Preserve source suspension/deletion and provenance. Missing facility,
   purpose, or identity facts become explicit holds, never inferred authority.
5. Password hashes are imported only after exact bcrypt compatibility is
   proven; a successful login upgrades atomically to Argon2id. Unsupported
   hashes require verified reset or OIDC relink.
6. A raw HID 1.0 session is not accepted. Repository evidence cannot prove the
   real issuer, signing algorithm/key, audience, expiry, revocation, or cookie
   contract. Seamless exchange remains rejected until that complete live trust
   contract is independently proven.
7. The fallback is a purpose-bound six-digit contact OTP mapped to the existing
   patient. OTP values are never plaintext-persisted/logged or sent through
   Novu/EventBridge/SQS.
8. All source and destination objects remain private, encrypted, versioned, and
   addressed by opaque PHI-free keys.
9. Migrations `0001`–`0027` are immutable. `0028` is additive. Future changes
   require a new migration.
10. Zero data loss cannot be claimed until the final write boundary, database
    and object reconciliation, cutover, and rollback evidence are signed.

## 2. Implemented assets

| Asset | Purpose |
|---|---|
| `database/migrations/0001_*.sql` through `0027_*.sql` | Immutable platform ledger |
| `database/migrations/0028_identity_notification_migration_state.sql` | OTP/KYC assurance, legacy mapping, encrypted device registration, delivery reconciliation |
| `database/migrations/0033_supabase_cutover_identity_controls.sql` | Sealed Supabase cutover input, server-only patient PIN controls, exact Google subject links, and outreach preservation holds |
| `database/migrations/0034_qoreid_verification_evidence.sql` | Append-only, minimal QoreID NIN/CAC evidence commands for existing HID patients and organizations; no raw identifier or provider payload storage |
| `database/migrations/0047_provider_integration_controls.sql` | Secret-free provider/capability controls, optimistic routing, runtime decisions and append-only admin history |
| `database/migrations/0048_cac_legal_entity_binding.sql` | Original exact CAC number/legal-name approval guard; `0056` extends it for verified submitted identifiers and sourced profile fields |
| `database/migrations/0049_qoreid_request_quotas.sql` | Shared NIN/CAC/test and public application request limits, keyed network digests, and 48-hour counter retention |
| `database/migrations/0050_patient_nin_evidence_binding.sql` | Require the current patient's prior governed NIN HMAC binding before recording verified QoreID evidence; remove the unbound evidence command |
| `database/migrations/0051_public_patient_enrollment.sql` | Encrypted unique-NIN pending enrollment, single-contact OTP and rate limits, immutable authoritative profile, and atomic account/patient/HID activation after OTP and password |
| `database/migrations/0052_authoritative_cac_identity.sql` | Registration-identifier-only public intake and original complete-QoreID-profile binding guard, revised by `0056` |
| `database/migrations/0053_remove_unwired_piersflow_catalog.sql` | Remove the non-executable PiersFlow placeholder from the admin provider catalog while preserving any unexpected audit history |
| `database/migrations/0054_complete_existing_cac_evidence_binding.sql` | Compare all required persisted legal-entity fields for existing-organization CAC evidence; incomplete historical bindings fail closed |
| `database/migrations/0055_verified_incomplete_cac_result.sql` | Historical `verified_incomplete` representation for a successful sparse lookup; `0056` converts it to verified provider state plus incomplete profile state |
| `database/migrations/0056_cac_applicant_profile_completion.sql` | Separate CAC provider verification from profile completion; preserve the verified submitted RC/BN/IT identifier when QoreID omits `cac.rcNumber`, enforce returned-number matches, store provider fields and per-field `qoreid`/`user_provided` sources, add bounded email-OTP completion, preserve non-active provider status while blocking review, and require a complete sourced active profile plus existing governed review before binding/approval |
| `database/migrations/0057_legacy_nin_crosswalk_and_contact_lookup.sql` | Dedicated canonical contact lookup, restricted exact/absent legacy NIN inventory and verified-run attestation, and fail-closed readiness commands |
| `database/migrations/0058_progressive_patient_nin_binding.sql` | Session-bound QoreID verification that binds an exact NIN to the preserved migrated patient and advances assurance without changing UUID or HID |
| `database/migrations/0059_google_onboarding.sql` | Short-lived accountless Google proof, recoverable enrollment binding, atomic activation link, and explicit existing-account link command |
| `database/migrations/0060_patient_access_pin_profile_status.sql` | Patient-safe assurance and Access PIN configured status without returning PIN material |
| `database/runtime-grants.sql` | Idempotent least-privilege runtime roles |
| `scripts/apply-migrations.mjs` | Ordered checksummed plan/dry-run/apply |
| `scripts/stage-legacy-identity.mjs` | Read-only repeatable source snapshot or deterministic offline fixture; restricted per-row hash evidence and sealed staging ledger |
| `scripts/promote-legacy-identity.mjs` | Explicit dependency ordering, UUID/HID preservation, encryption/HMAC, holds and conflict evidence |
| `scripts/reconcile-legacy-identity.mjs` | Independent destination read-back, counts, decryption and checksums |
| `scripts/verify-legacy-migration.mjs` | Offline determinism, preservation, idempotency and blocking-contract verification |
| `scripts/rekey-patient-contact-lookups.mjs` | Dry-run-default, conflict-checked canonical contact lookup rekey with an atomic completion marker |
| `scripts/import-legacy-nin-crosswalk.mjs` | Dry-run-default import of a complete, attested exact/absent legacy NIN source inventory; never asserts QoreID verification |
| `test/fixtures/legacy-identity.sample.json` | Synthetic account/profile/patient rehearsal with fixed UUID/HID |

The migration ledger is physically under EHR for the current repository
checkpoint; that does not make EHR the owner of Identity, Notification, or
other service schemas.

## 3. Separation of duties and inputs

Use different credentials for:

- read-only HID 1.0 database extraction;
- target migration/schema administration;
- each of the nine non-owner runtime LOGINs;
- scanner callback authority; and
- backup/restore operations.

The migration environment requires only the inputs for the selected step:

```text
LEGACY_DATABASE_URL                       # real source staging only
MIGRATION_FIXTURE_PATH                    # offline rehearsal instead of source URL
DATABASE_URL                              # target migrator; not required for fixture --dry-run
MIGRATION_OPERATOR
MIGRATION_SNAPSHOT_ID
MIGRATION_RUN_ID                          # fresh per stage attempt; successful stage output is required for promote/reconcile
MIGRATION_FIELD_ENCRYPTION_KEY_B64
MIGRATION_LOOKUP_HMAC_KEY_B64
MIGRATION_FIELD_KEY_REFERENCE
MIGRATION_FACILITY_TIMEZONES_JSON
MIGRATION_BATCH_SIZE                      # optional, 10..5000
CONTACT_LOOKUP_HMAC_KEY_B64               # same 32-byte key as the Identity runtime
NIN_LOOKUP_HMAC_KEY_B64                   # same 32-byte key as the Identity runtime
NIN_ENCRYPTION_KEY_B64                    # rekey of pending public enrollment contacts
OTP_HMAC_KEY_B64                          # verify the old public OTP recipient HMAC
LEGACY_NIN_ATTESTATION_PATH               # restricted, operator-reviewed JSON input; no repository copy
DATABASE_SSL=true
DATABASE_SSL_ROOT_CERT_BASE64
LEGACY_DATABASE_SSL=true
LEGACY_DATABASE_SSL_ROOT_CERT_BASE64      # when source CA is not system-trusted
```

`MIGRATION_FIXTURE_PATH` and `LEGACY_DATABASE_URL` are mutually exclusive.
Production TLS must verify the approved trust chain. Secrets must not enter
files, shell history, screenshots, tickets, application logs, or reconciliation
payloads.

### Canonical contact and legacy NIN reconciliation order

After legacy promotion is independently reconciled, run the contact rekey dry
run with an operator-approved evidence label in `MIGRATION_SNAPSHOT_ID`, the
operator, and the same contact/NIN/OTP keys used by Identity. The label is
recorded for operational traceability; the command establishes completeness by
locking and validating every current legacy patient and prior public enrollment,
rather than treating the label itself as database proof. It decrypts every legacy patient
contact and every existing public enrollment contact, verifies each old lookup
or OTP recipient HMAC, detects canonical contact conflicts, and rolls back.
Review the counts before running the same command with `--apply`. The apply
command commits all lookup changes and its completion marker together.

```bash
npm --prefix services/ehr-api run migration:rekey-contacts
npm --prefix services/ehr-api run migration:rekey-contacts -- --apply
```

Prepare one access-controlled JSON attestation per verified legacy migration
run. It must identify the exact `runId`, `sourceSnapshot`,
`sourceChecksumSha256`, `evidenceReference`, `attestedBy`, and UTC `attestedAt`.
Its `patients` array must cover **every** staged patient in that run. Each
patient entry contains its preserved `patientId`, a source
`evidenceReference`, and either `ninStatus: "exact"` with an independently
attested complete 11-digit `nin`, or `ninStatus: "absent"` with no `nin` field.
An absent claim is rejected when the staged source has any deprecated NIN
field; obtain exact source evidence or hold reconciliation instead. The importer
checks source UUID/account/HID preservation, prior governed NIN ownership,
duplicate NINs, and inventory completeness. It stores only the keyed HMAC,
attestation metadata, and source row checksum. Exact source association does
**not** grant `NIN_VERIFIED`; only later authoritative QoreID proof can do so.

```bash
npm --prefix services/ehr-api run migration:import-nin-crosswalk
npm --prefix services/ehr-api run migration:import-nin-crosswalk -- --apply
```

Both commands default to dry run. Public new-patient enrollment remains closed
while a legacy run is actively staged, a promoted patient is unreconciled or
lacks a complete attested NIN inventory, and while old contact lookups lack the applied rekey
marker. An installation with no migrated patients or stale contact rows needs
no fictitious import. Terminal failed/blocked attempts remain immutable evidence
but do not permanently poison a later complete verified inventory. Distinct verified migration runs can be attested separately;
overlapping patient inventories require explicit governance before reimport.
These repository commands and disposable rehearsals do not establish live
migration readiness or authorize cutover.

## 4. Offline rehearsal

Install locked dependencies and run:

```bash
npm --prefix services/ehr-api run migration:verify
MIGRATION_FIXTURE_PATH=test/fixtures/legacy-identity.sample.json \
  npm --prefix services/ehr-api run migration:stage:dry-run
```

The fixture verifier must produce the same sorted entity counts and checksum on
repeated runs, preserve its patient UUID/HID, demonstrate idempotent mapping,
and confirm reconciliation/conflict rules. It contains no real credentials or
patients. This rehearsal proves deterministic tooling, not live source schema
compatibility.

## 5. Pre-migration gates

Before a real source read:

- name operators/approvers and approve the change/data-processing window;
- rotate/revoke any previously exposed Vercel/Supabase/provider credentials;
- capture an immutable source snapshot/PITR point and prove isolated restore;
- validate the exact live source tables, columns, hash formats, object metadata,
  counts, and timezone mappings against the extraction contract;
- provision private PostgreSQL 16 with TLS, encryption, backups, logs and
  deletion controls;
- verify no runtime LOGIN owns schemas or has superuser, `CREATEROLE`,
  `BYPASSRLS`, or migration inheritance;
- approve purpose-of-use vocabulary, consent/deny precedence and RLS tests;
- establish private object export/import paths and checksum inventory; and
- select a final-write strategy: bounded maintenance window, or separately
  reviewed CDC into restricted staging with a known final LSN.

Any source-contract mismatch blocks execution. Change the tooling and repeat
rehearsal; never patch an already-applied migration checksum.

## 6. Target schema and roles

From `services/ehr-api` with the migration administrator:

```bash
npm run db:plan
npm run db:dry-run
npm run db:migrate
npm run db:bootstrap
npm run db:verify-roles
```

Confirm the candidate ledger reaches `0060`, no unexpected constraint remains
unvalidated, and each runtime LOGIN can perform only its intended commands.
The one-shot ECS migration task defaults to `--plan`; never turn it into a
service or place administrator credentials in a steady-state task.

## 7. Stage a controlled snapshot

First perform a real-source dry run with a read-only credential:

```bash
npm --prefix services/ehr-api run migration:stage:dry-run
```

After counts/checksums match the approved inventory, stage:

```bash
npm --prefix services/ehr-api run migration:stage
```

The source transaction is `REPEATABLE READ READ ONLY`. It excludes recovery,
confirmation and session tokens; stores canonical per-row SHA-256; preserves
timestamps/UUIDs; and seals the resulting category counts/checksum. A
failed/running stage run is never resumed: retain it as restricted evidence and
create a fresh `MIGRATION_RUN_ID` from a new controlled source snapshot.

Staging contains PHI and password hashes. Restrict the `migration` schema to the
migrator, retain encryption, and disable payload query logging.

## 8. Promote

Set the returned `MIGRATION_RUN_ID` plus encryption/HMAC/timezone inputs, then:

```bash
npm --prefix services/ehr-api run migration:promote
```

Promotion is dependency-ordered and idempotent only for identical target
content. It preserves account suspension, canonical UUID/HID, source mappings,
and timestamps. Contact/identifier/quarantine values use AES-256-GCM and
independent lookup HMACs. Missing facility or purpose creates a hold. Legacy
clinical fragments remain quarantined, are not EHR records, and cannot be made
visible by merely clearing a flag.

Legacy scan evidence not bound to an exact immutable object version and SHA-256
cannot authorize document access. Create new governed evidence only after the
exact bytes are independently verified.

## 9. Object migration

For every legacy profile photo, medical record, or other governed object:

1. inventory the source bucket/key/version/size/checksum without making it public;
2. export through an approved private read-only channel;
3. verify bytes against the source checksum before upload;
4. assign an opaque destination key containing no patient/facility/clinical value;
5. upload with the target document KMS policy and record destination version ID;
6. verify destination size/checksum by read-back;
7. record retry count, terminal error, and source-to-destination mapping in
   restricted migration evidence; and
8. reconcile every inventory row, including zero-byte/missing/duplicate cases.

Batching and retries must be bounded and idempotent. A provider timeout or
unknown result does not justify a duplicate copy. Keep source access read-only
until retention and rollback governance approves decommissioning.

## 10. Reconcile

```bash
npm --prefix services/ehr-api run migration:reconcile
```

The reconciler independently reads target rows, decrypts governed fields,
compares counts/checksums/relationships, and writes per-entity evidence. All
blocking conflicts must be zero. Resolve mismatches in source or target through
an approved correction and create a new run; never edit staged payloads or mark
an unequal row successful.

Also reconcile object inventory count, byte total, checksum, version ID,
missing/unreadable rows, and malware/scan binding. Sample UUID/HID/account
continuity with synthetic or authorized minimum-necessary identifiers.

## 11. Controlled single-writer cutover

1. Announce and enter the approved identity-write window.
2. Freeze source identity/object mutations or capture the final CDC boundary.
3. Record the final snapshot/LSN and source/object counts.
4. Stage the final delta/snapshot.
5. Promote and reconcile to zero blocking conflicts.
6. Verify `0060`, runtime grants, RLS and purpose/deny behavior.
7. Prove local/OIDC login, exact bcrypt upgrade, session revocation and OTP
   fallback against migrated accounts.
8. Prove patient UUID/HID links from EHR/Lab/Pharmacy/OCR/Outreach remain exact.
9. Prove private object read/version/checksum/scanner behavior.
10. Start minimum target services and run synthetic smoke tests.
11. Move traffic progressively while monitoring auth, duplicate identity,
    errors and audit evidence.
12. Keep the source read-only and retain the rollback/PITR decision point.
13. Obtain data, security, clinical and operations sign-off.
14. Decommission source access only under a separate approved retention plan.

Do not take an initial snapshot, allow untracked writes, and later cut traffic.
Do not accept a session token merely because it came from a legacy cookie. Do
not create a new patient when an OTP-authenticated contact maps to an existing
identity but matching is ambiguous; route it to governed resolution.

## 12. Rollback and evidence

Before target write traffic, rollback can restore source authority after
disposing of the failed target run under policy. After target writes begin,
rollback requires a named reconciliation strategy for those writes; a blind
DNS reversal is unsafe. Database migrations are forward-only—use additive
correction or approved PITR, never edit/down-run applied migrations.

Retain the approved snapshot/LSN, tool Git SHA, migration checksums, operators,
start/end times, counts/checksums, conflict/resolution evidence, object mapping
and version totals, role tests, auth/OTP results, smoke tests, rollback decision,
and sign-offs. Evidence must be access-controlled and redact tokens, OTP values,
password hashes, encryption keys, raw contacts and clinical payloads.

Until these live gates pass, the correct classification is:
`IMPLEMENTED, EXTERNAL ENVIRONMENT VERIFICATION PENDING`.

## Additive staging recovery correction after the approved 0028 baseline

The staging implementation candidate adds `0029_governed_otp_recovery.sql`.
Previously issued OTP challenges lack the new account token-version binding
and cannot complete recovery after this migration; users request a fresh code.
This is deliberate fail-closed credential invalidation, not account or patient
migration. Existing accounts, patient UUIDs/HIDs, passwords and clinical rows
are not rewritten by the migration itself.

Use the current reviewed migration ledger and release contract for the final
candidate schema; do not label the changed tree as approved source
`a709e643a731b444f7cb775b2b16fe28164146a7`. Preserve all prior applied migration
hashes and run the isolated full schema/role/OTP/backup/restore rehearsal before
an actual staging migration. No generic UPDATE on accounts is granted to solve
recovery. Database rollback remains forward correction or an approved isolated
restore with write reconciliation. Provider delivery, staging TLS/roles and
restored application login remain external acceptance evidence.

## Outreach Health ID limits (0119, 0120)

A volunteer creating Health IDs at a busy outreach is limited by identity-api configuration, so the
limits can be raised for an event without a migration (owner, 2026-11-13: "we are attending to
hundreds of people"). The default applies when a variable is unset, empty or invalid (not a whole
number from 1 to its maximum: 1000, 2000 and 1000 in table order), so a bad value never means 0 or
no limit.

| Variable | Default | Meaning |
| --- | --- | --- |
| `OUTREACH_HEALTH_ID_VOLUNTEER_WINDOW_MAX` | 120 | email codes one volunteer may send per `OTP_RATE_WINDOW_SECONDS` (15 minutes by default) |
| `OUTREACH_HEALTH_ID_VOLUNTEER_DAILY_MAX` | 1000 | email codes one volunteer may send in 24 hours (0119's database keeps a fixed backstop of 2000) |
| `OUTREACH_HEALTH_ID_CREATIONS_PER_HOUR` | 150 | Health IDs with no contact one volunteer may create per hour (0120) |

Fixed, not configurable: 3 codes a day per registration and per email, a 60-second wait between
codes for one registration, and 30 code confirmations a day per volunteer and email. Raising a
variable takes effect on the next identity-api deployment; lowering one never affects Health IDs
already created.

## Appointments (0155, 0156; APPT-1 of Release D, Backend release H, renumbered from 0160 and 0161)

Production applies these files after Release E (0001-0153) and 0154 (Backend release G), as the migration login, with a dry run of
every pending file in one transaction first; the files grant EXECUTE on their own functions to the
runtime roles. No role bootstrap is part of the release itself.

- Any role bootstrap (`npm run db:bootstrap`, which runs `database/runtime-grants.sql`) after 0155 and
  0156 must use this release's `runtime-grants.sql`: 0154's signed file (Release E's followed by the
  0154 block) followed by the Appointments block, in release order. Re-running Release E's or 0154's
  file alone after 0155 and 0156 takes the EHR and Identity runtimes'
  EXECUTE on the appointment functions away again, and gives the EHR runtime the history's sequence.
- So the new ehr-api and identity-api images ship only after the release has applied 0155 and 0156 and
  any bootstrap since then has used that union. `npm run db:verify-roles` does not look at the
  appointment functions: check with `has_function_privilege` that `hid_ehr_runtime` may execute
  `ehr.appointment_book` and `hid_identity_runtime` `identity.appointment_call_list`.
- The Appointments block also revokes `ehr.appointment_events_sequence_no_seq` from `hid_ehr_runtime`
  and `hid_schema_test_runtime`, after the file's schema-wide sequence grants: no runtime role may read
  that sequence (its `last_value` counts every facility's appointment events) or take a number from it.
- 0155 and 0156 accept what Billing (0157-0162) and Emergency (0163-0164) add to the shared role table
  (codes added to the four roles) and to the waiting-list basis CHECK (`emergency` after `search` and
  `own_facility`, nothing else), so they apply before or after either lane.
- Release order (Rahman's order of 25 November 2026, accepted on hid-system#258): one department per
  release, each built on a staging that holds the release before it, in the fixed order 0154
  (prescription refills), Appointments, Billing, Emergency. At integration each release's files are
  renumbered to close up the gap after the release before it: Appointments' 0160 and 0161 became 0155
  and 0156 after 0154 (Backend release H), so their sha256s changed and the declaration is signed at
  the new numbers.

## Billing and Emergency (0157-0164; BILL-1 and ED-1 of Release D, Backend release I, renumbered from 0162-0169)

Production applies these eight files after release H (0001-0156: Release E's 0001-0153, 0154 and Appointments'
0155-0156). Release H is live: production release `backend-46661973800-1-cac60b52ebcd5f52`, deployed 1 December 2026
at about 14:12 UTC, built from `3d1a6fe4`, with 0001-0156 applied. The files apply as the migration login, with a
dry run of every pending file in one transaction first. The owner's decision of 1 December 2026 ("approve several
departments per release") lets Billing (0157-0162, booked as 0162-0167) and Emergency (0163-0164, booked as
0168-0169) ship in one release, Billing first, as the release order (0154, Appointments, Billing, Emergency) already
had them. Only the numbers changed at integration, and not every number: the do-block tags were not renumbered
(Billing's files have no numbered tag; Emergency's 0163 and 0164 still use `$ed0168$` and `$ed0169$`). That is
harmless, since a tag only delimits the block, and they are left so the signed hashes hold.

- **`runtime-grants.sql` is release H's file (`29e2a535…`) followed by Billing's block and then Emergency's block**,
  byte for byte except the numbers in the blocks' comments. Any role bootstrap after 0164 uses it. Release H's,
  0154's or Release E's file run after 0161 takes the Pharmacy and schema test runtimes' EXECUTE on the 8 stock and
  counter-sale functions away again, and after 0163 also `hid_ehr_runtime`'s on the board's 11 functions (27 grants
  with release H's file; the older files lose more). The runtime-roles suite's Billing and Emergency blocks make such
  a bootstrap fail instead of reporting "verified", but the grants file has already committed by then: re-run the
  bootstrap with this release's `runtime-grants.sql` to restore them.
- **The runner commits file by file, so a release can stop part-way** (as Release E's could). Read the apply task's
  log for the `Applied <file>` lines to see what committed. The release's declaration then no longer matches
  production's pending set and the controller refuses it (`UNREVIEWED_PENDING_MIGRATIONS`) before a dry run. Use
  the fallback declaration for that stop point from the release I pull request (the remaining files and this
  `runtime-grants.sql`), signed, in a commit whose only change is `config/production-schema-compatibility.json`.
  The rehearsal ran release H's 13 live runtime verifiers after every one of 0157-0164, so release H's images
  keep working at any stop point while the fallback is prepared.
- **Finish the migrations before any role bootstrap.** The union fails while 0163 is pending
  (`function ehr.ed_arrive(...) does not exist`) and the bootstrap rolls back, leaving the grants as they were.
  If a bootstrap cannot wait:
  - stopped after 0157, 0158, 0159 or 0160: release H's file (`29e2a535…`, the first 146,929 bytes of this
    `runtime-grants.sql`); Billing's block fails there (its functions are not all made yet);
  - stopped after 0161 or 0162 ("Billing done, Emergency pending"): release H's file followed by Billing's block
    (`d07626da…`, the first 149,967 bytes of this `runtime-grants.sql`);
  - stopped after 0163: this `runtime-grants.sql`.
  Then, once 0164 is applied, run the bootstrap again with this file.
- **Flags stay off:** ehr-api `COMMERCIAL_BILLING_ENABLED`, `COMMERCIAL_PAY_BEFORE_ENABLED` and
  `COMMERCIAL_ONLINE_PAYMENT_ENABLED`, pharmacy-api `COMMERCIAL_BILLING_ENABLED`, ehr-api `ED_BOARD_ENABLED`. Deploy
  the new identity-api image straight after the release (Billing's identity-api window: 0157 adds two roles and
  the billing codes). The website must not serve Billing until its Take payment drawer sends `billLineId` for HMO
  cover and waivers (health#329).
- **Undo:** `docs/rollback/0157_*.md` to `0162_*.md` for Billing (each after the later ones). Before rolling ehr-api
  back past this image, switch `ED_BOARD_ENABLED` off on this image and clear the board's patients through the
  waiting list (release H's image answers 500 for a change of their rows).

## Before 0166: ANALYZE the six tables (recommended)

0166 (lab tests and diagnoses by name only) checks every row of six tables while it holds them, so it first reads
each table's size. It reads no row. It refuses (55000, nothing applied) when a table that has been analysed is above
5,000,000 rows (`pg_class.reltuples`), or when a table that has never been analysed (`reltuples` -1) is above 2 GiB
on disk (`pg_relation_size`, 2,147,483,648 bytes). 2 GiB is about 3.7 million rows of the widest of the six
(`ehr.order_routes`), below the 5,000,000 rows, with a margin; 0166's header gives the measurement. It also refuses
when the six together hold more than 170,000 pages (each table's pages the larger of `relpages` and its file's size
now, about 1.3 GiB), so that its hold stays under 1 s: the six scans add up in one hold, at most 5.1 microseconds a
page as measured. The file checks this itself at every run, whether or not the step below was run.

So ANALYZE is not required: without it, 0166 bounds a never-analysed table by its size on disk, and a fresh install
goes on, including one on Amazon RDS, where 0102 leaves a few demo rows in five of the six tables, most of them never
analysed. No migration file before 0166 needs to end with ANALYZE either. On a new RDS database, release 0166 on its
own after 0102, as everywhere: a dry run of 0102 and 0166 in one transaction stops at 0166 (55006, "pending trigger
events" on `ehr.order_routes` from 0102's demo orders). ANALYZE is still recommended: it gives each table its row
count, so the row bound applies (autovacuum analyses a table only after about 50 changes, so a small table, the routed
result reports say, may never have been analysed), and it gives the figures the schema declaration records. It does
not get a never-analysed table that 0166 refuses for its size through: 2 GiB is 262,144 pages, above the 170,000 pages
the six may hold together, so the page bound refuses that table before or after an ANALYZE. Above any bound the pair
checks go in NOT VALID with a follow-up file.

The deploy tool runs only the plan, dry run and apply tasks of the migration runner, so this step, when it is run, is
by hand:

- **Where:** every environment whose six tables hold rows (production and staging).
- **Who:** the release operator, connected as the role that owns the six tables (the migration role) or as the
  database owner. On PostgreSQL 16 only they or a superuser may ANALYZE them.
- **What:**

  ```sql
  analyze ehr.lab_requests, ehr.diagnoses, ehr.order_routes, lab.work_items, lab.work_item_requested_tests,
    lab.order_route_result_reports;
  select relation.oid::regclass, relation.reltuples::bigint, relation.relpages, pg_relation_size(relation.oid)
    from pg_class relation
   where relation.oid in ('ehr.lab_requests'::regclass, 'ehr.diagnoses'::regclass, 'ehr.order_routes'::regclass,
                          'lab.work_items'::regclass, 'lab.work_item_requested_tests'::regclass,
                          'lab.order_route_result_reports'::regclass);
  -- The six together, as 0166 adds them (it refuses above 170,000), and the hold they give at 5.1 microseconds a page.
  select sum(greatest(relation.relpages::bigint, pg_relation_size(relation.oid) / 8192)) as pages,
         round(sum(greatest(relation.relpages::bigint, pg_relation_size(relation.oid) / 8192)) * 5.1 / 1000)
           as scan_ms_at_most
    from pg_class relation
   where relation.oid in ('ehr.lab_requests'::regclass, 'ehr.diagnoses'::regclass, 'ehr.order_routes'::regclass,
                          'lab.work_items'::regclass, 'lab.work_item_requested_tests'::regclass,
                          'lab.order_route_result_reports'::regclass);
  ```

- **When:** finished before the deploy is dispatched.
- **Recorded:** the time and the figures above in the schema declaration's evidence, with the six tables' pages
  added (`greatest(relpages, pg_relation_size / 8192)` for each) and the hold they give at 5.1 microseconds a page.
  Above 170,000 pages 0166 refuses (55000, nothing applied), and the pair checks go in NOT VALID with a follow-up
  file.

ANALYZE takes SHARE UPDATE EXCLUSIVE, which no read or write waits for. But an ANALYZE or autovacuum still running on
one of the six when 0166 starts makes 0166 stop after 5 seconds with its busy refusal, nothing applied, and so does DDL
held or queued on one of them. The dry run tries again; the apply does not, so run the release again.

0166 is run only inside one transaction (the runner's, or psql with `--single-transaction` and `ON_ERROR_STOP`), never
by plain `psql -f`: there it refuses before any lock, but without `ON_ERROR_STOP` psql goes on after that refusal and
commits the rest of the file, with no ledger row. Its undo, by hand and owner-signed, is in its header as exact SQL, run as
the tables' owner: only before any name-only row is saved, and only while 0166 is the newest applied file that needs it
(with 0169 applied, 0169's undo comes first). After the undo, 0166's two lines leave `runtime-grants.sql` before the next
role bootstrap, which otherwise fails (42883).

## 0169: several tests in one lab request (release set, switch-off, undo)

0169 (ORD-6) adds `request_group_id` to `ehr.lab_requests` and `lab.work_items` (catalog only), a guard that keeps a
lab request's group fixed, and a new `lab.validate_work_item()` that copies the group from the EHR row into Lab's own
work item. Its header gives the details and the measurements.

- **Release set.** 0169 goes after 0166's own release, never in 0165's release, and only with files of 0165-0169
  (0166 and 0168 each go alone). It never rides with another lane's files (0170-0177 among them) or with 0179, 0180 or ORD-8's.
  In the runner's dry run 0169's locks (ACCESS EXCLUSIVE on `ehr.lab_requests` and `lab.work_items`) last until the
  dry run rolls back, through every later file, so the release declaration records the measured dry-run window, from
  the first strong lock of the release to the rollback, with the real release set at production row counts, well
  under 15 s.
- **Busy.** An open read of either table, DDL held or queued on either table or on `ehr.order_routes`, or an
  autovacuum or ANALYZE of either table makes 0169 stop after 5 seconds with its busy refusal (55P03), nothing
  applied; at once when the same transaction already holds an earlier file's locks. The dry run tries again; the
  apply does not, so run the release again at a quieter time. 0169's preconditions read the catalog only and print
  no CHECK or trigger before its locks, so none of these reaches the runner's lock timeout instead.
- **Integration with 0168.** 0169 sorts after 0168 (ORD-11, booked as 0159), as it must: 0169 replaces
  `lab.validate_work_item()`, which 0168 pins (efac1507), so a fresh build that applied 0169 first would stop at
  0168's pin. 0168's file does not change, but its suite (`database/tests/order-notices`) takes 0168 away and runs it
  again; on a build that also carries 0169, 0168's pin stops each run. That suite takes 0169 back inside a savepoint
  first, as `name-only-codes` does for 0166.
- **Merging.** #350 is based on #346's branch (0166), so merging it as GitHub offers would put 0166 and 0169 in one
  release, which the release set above rules out. Merge #350 only after 0166's release is applied.
- **At integration, also:** Billing's real 0162 (booked as 0167) adds `zz_billing_lab_work_item` on `lab.work_items`;
  `name-only-codes` keeps that trigger instead of its stand-in (#346's 4749ad00), so its 0169 cases and data path run
  on such a build.
  ORD-8 calls `LabRequestsService.createInTransaction`, which enforces none of the group route's body checks
  (1-20 tests, both codes or neither, name-only tests only while `LAB_REQUEST_NAME_ONLY_ENABLED` is on, the repeat
  rule), and whose partial-replay refusal catches a key reused with more tests than the stored group but not with
  fewer: ORD-8 applies the checks itself, with `repeatedTests` rather than per-code or per-name unique indexes, and
  its own whole-call digest covers every test (the method's docstring; 0169's header, "THE OTHER FILES").
- **Order.** 0169 first, then lab-api and ehr-api in either order with `LAB_REQUEST_GROUPS_ENABLED` off, then the
  setting on, then the website. ORD-6's images select the new column, so they need 0169 applied. If the apply stops
  at 0169 after an earlier file of the same release committed, hold the ORD-6 images until 0169 applies.
- **Switching off,** before an ehr-api image rollback or the undo: `LAB_REQUEST_GROUPS_ENABLED` off and
  `ORDER_SETS_ENABLED` off. Written groups stay and are still answered, a same-key retry of one included; no new
  group is written, and the catalogue status's `labRequestGroups` is false, so the website offers no group on a page
  loaded after the switch. A page already open keeps offering groups until it is reloaded, and up to 60 s after a
  reload (the status is kept `private, max-age=60`); its Save is refused 503, and the website then falls back to one
  test per request (the planned contract's ORD-6 screen notes). While ehr-api's tasks restart, some may answer with
  the setting on and some off.
- **Undo** (a migration, only if the owner signs it; one transaction, after the switch-off): ACCESS SHARE on
  `ehr.order_routes` and ACCESS EXCLUSIVE on `ehr.lab_requests`, NOWAIT, with the 5-second loop, the one-attempt rule
  and both busy refusals under the undo file's own number; then drop the trigger `lab_requests_group_fixed` and the
  function `ehr.lab_request_group_fixed()`, restore 0086's `lab.validate_work_item()` (md5
  `efac15072e0a6e68dff199026ff6f73e`, SECURITY DEFINER and its search_path restated, its ACL kept), set both
  `request_group_id` comments to the words in 0169's header (0169's own would describe a guard and a copy that are
  gone), and post-check them. The columns stay, and so does 0169's ledger row. After it, a test accepted by Lab gets
  no group; earlier work items keep theirs.
- **After the undo,** 0169's line in `runtime-grants.sql` (the REVOKE on `ehr.lab_request_group_fixed()`) goes before
  the next role bootstrap, not merely in the same release: with the function dropped the REVOKE fails with 42883 and
  the bootstrap stops until it goes, as for 0166's lines.
- **With 0166's undo:** 0169's undo comes first. 0166's undo runs only while 0166 is the newest applied file that
  needs it; its check-first (step 0a) refuses while 0169 is applied, and takes 0169 as undone once 0169's trigger
  and guard are gone and `lab.validate_work_item()` is back at efac1507, whether 0169's two columns stay or not (the
  ledger keeps both rows). Then 0166's undo. Afterwards 0166 applies again, and 0169 again only once its two columns
  are dropped, which loses the groups written. Had 0166's undo run first (with its check-first skipped), 0169's undo
  is still the way back: it puts back 0166's validator, after which 0166 applies again.

## 0172: the super admin's dashboard counts (role bootstrap)

0172 (monitoring plan of 3 December 2026) adds `platform.dashboard.read` and three counts-only functions,
`identity.admin_activity_counts(integer)`, `identity.admin_message_failures(integer)` and
`identity.admin_activity_summary(integer)`, which only `hid_identity_runtime` (and `hid_schema_test_runtime`) may
execute.

- **`runtime-grants.sql` is staging's file (`520db65f…`, 158,230 bytes) followed by 0172's block** (`ef797dfd…`).
  Any role bootstrap after 0172 uses this release's `runtime-grants.sql`. The bootstrap revokes every runtime grant in
  schema `identity` before it applies a file, so staging's file, the production image's file or any older one run
  after 0172 takes `hid_identity_runtime`'s EXECUTE on the three functions away again, and the super admin's dashboard
  and System health routes then fail with 42501. The runtime-roles suite's 0172 block makes a bootstrap (and
  `--verify-only`) run from this release's image, or a later one, fail instead of reporting "verified". A bootstrap
  run from an older image reads that image's own suite, which has no 0172 block, so it still reports "verified" while
  the grants are gone: after any such run, run this release's `bootstrap-database-roles.mjs --verify-only` (or
  re-bootstrap with it). The grants file has already committed by then: re-run the bootstrap with this release's
  `runtime-grants.sql` to restore them.
- **Finish 0172 before any role bootstrap with this file.** Its block names the three functions, so it fails while
  0172 is pending (`function identity.admin_activity_counts(integer) does not exist`) and the bootstrap rolls back,
  leaving the grants as they were. If a bootstrap cannot wait, use staging's file (`520db65f…`, the first 158,230 bytes
  of this `runtime-grants.sql`); then, once 0172 is applied, run the bootstrap again with this file.

## 0173 to 0176: own password and name, merge requests, community health worker (role bootstrap)

**After these files are applied, never run the role bootstrap of an older release.** Use this release's
`runtime-grants.sql` (`9330de9c…`: 0172's file `ef797dfd…` followed by the blocks of 0173, 0174 and 0175), and only until
0179 or 0180 is applied: from then on this one is an older release's too, and only release 6's file or a later one may run
("Before 0179", Grants).

- An older file takes EXECUTE on eleven functions away again: 0173's three, 0174's five commands, and 0175's
  `identity.approve_patient_merge` and `identity.undo_patient_merge` from Identity's runtime, and 0175's
  `identity.patient_record_ids` from the EHR, Lab, Pharmacy and Identity runtimes.
- **`identity.patient_record_ids` matters with every setting off.** The services of this release ask it for each chart
  they read, so reading any patient's chart, results or medicines then fails with 42501.
- The older release's own check still says "verified", because its suite does not know these functions. This release's
  `bootstrap-database-roles.mjs --verify-only` fails and names the first one missing.
- To put them back, run the bootstrap again with this release's `runtime-grants.sql`.
- **Finish 0173 to 0175 before any role bootstrap with this file.** Its blocks name their functions, so it fails while
  one of the files is pending, and the grants stay as they were.

## Before 0179: One-person lab check (the owner's pre-sign check, the hold, the switch, the undo)

0179 (a port of #387's 0111, which replaced #154 on 3 December 2026; the clinical owner's design note on
hid-system#258, 7214807340) lets a facility administrator switch "One-person lab" on for their facility with a typed
reason; while it is on, the person who entered a Lab result version may check it themselves, with `selfCheck` and a
reason, and release it. Two-person checking stays the default. Once the switch is off again, the person who entered and
checked a version themselves can no longer release it; someone else who may release does (below). On Amazon RDS it also
switches it on at the sealed demo's Demo Laboratory, and nowhere else (owner decision of 3 November 2026); QA Hospital stays off until its QA Facility Admin
switches it. Not every staff view says yet that one person entered and checked a result; the contract's section "0179."
names those that do not. It ships in release 6, after release 3 (0173-0176), release 4 (0177), then 0178, and in one
release with 0180; then lab-api, ehr-api and identity-api. 0155-0177 change nothing 0179 pins or locks (measured on
0001-0177; 0179's header, "What 0155-0177 change"): Billing's hooks are on lab work items and specimens, before a result
is entered, and 0173's rule for the name a record shows is the one new function it uses. The health website's side is
already on health main: the switch, the self-check step and the same-scientist mark (health#147) came in with website
batch 4 (health#149, 4 November 2026), and the released-results line (health#157) with bdaf4f5b (website release D,
health#322); both PRs were closed on 2 December 2026. After release only its copy and registry updates and the
0111 -> 0179 renames follow. It was booked as 0178 and renumbered on 28 December 2026; 0178 is booked for other work, so
the release contract reads "missing migration prefix" for it until it is in. The number is in its
messages and in the demo's audit row, so it is fixed before the owner signs. The new lab-api answers
`GET /api/v1/health/ready` 503 `LAB_SCHEMA_NOT_READY` (still live) on a database without 0179 or without 0180, so a
deploy of it before both files are applied fails its health check and the running tasks stay.

0179 is run only inside one transaction (the runner's, or psql with `--single-transaction` and `ON_ERROR_STOP`), never
by plain `psql -f`. There it refuses before any lock (55000), but without `ON_ERROR_STOP` psql goes on after that refusal
and commits the rest of the file: tables, columns and functions are in, there is no ledger row, psql ends with exit code
0, and the runner's next run stops on `0179: already applied`.

**Acceptance at QA Hospital** (the owner's rule of 2 December 2026: the QA tenant is a real facility). QA Hospital is
not switched on by 0179. With the QA logins: the QA Facility Admin switches One-person lab on with a typed reason, the
QA Lab Scientist self-checks a version they entered with a reason and releases it, a doctor (the QA Clinician) sees
"checked by the same person" and no reason, and the QA Facility Admin switches it off again. Release every self-checked
version first: QA Hospital has one QA Lab Scientist, so one left unreleased waits until the switch is on again. To see
the refusal itself, leave one: after the switch-off its release answers 409 `LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED`;
switch on, release it, switch off. The QA logins are created `pending_reset` (0123) and can do this only after their
first password reset. `lab-one-person-demo` (section 6) proves the same flow at the database, through the services'
runtime roles.

**Before signing (the owner's pre-sign check).** On production, as the owner of schema `identity`, run the install's
own refusal test, which 0179's header (section 7) gives word for word (`demo_laboratory_ready`). It must answer true.
False means 0179 would stop with `0179: SEALED_DEMO_LAB_CHECK_NOT_DEMO` (55000, nothing applied) and hold the release
back. Record the time and the answer in the schema declaration's evidence.

**Grants.** `runtime-grants.sql` ships with 0179's block (the setter and the state to `hid_identity_runtime`,
`lab.one_person_lab_enabled()` to `hid_lab_runtime`). The role bootstrap revokes every runtime grant before it applies
the file, so the file of releases 3 and 4 (`9330de9c…`, the first 163,897 bytes of this one) or any earlier one alone after 0179
would drop them, and 0180's four commands with them.
- **After 0179 or 0180, never run the role bootstrap of an older release,** also not after a failed release has brought the
  old images back. It runs its own runtime-roles suite, which knows neither file, so it reports "provisioned and verified"
  while the seven functions of 0179 and 0180 have lost their grants. lab-api stays ready, but entering, checking and
  releasing a result, the patient's laboratory page and the administrator's facility settings fail with 42501.
- **To check or repair,** use this release's own: `bootstrap-database-roles.mjs --verify-only` fails and names the first
  function whose grant is missing, and the bootstrap itself puts them all back.
- **Apply both 0179 and 0180 before any bootstrap with this file.** Between the two it stops at 0180's first function
  (`function lab.patient_self_result_gates(uuid, uuid[], uuid[]) does not exist`) and rolls back, so the grants stay as they were.

**The hold.** From its lock step to commit 0179 holds `lab.result_verifications` at ACCESS EXCLUSIVE (Lab checks and
releases, execution reads and history, released results for an order, both chats' Lab queries and the routed
orders' wrong-patient report, correction and cannot-complete wait) and `identity.facilities` and
`identity.staff_facility_memberships` at SHARE ROW EXCLUSIVE (their writes wait); on Amazon RDS also the demo seed's
locks (ROW EXCLUSIVE on `audit.events`, ROW SHARE on `identity.organizations`, `identity.patients` and
`auth.accounts`, ACCESS SHARE on `identity.sealed_demo_members`). Measured at build with 20,000 checks on file and
readers every 20 ms: 35-48 ms (p95 42 ms) with a NOSUPERUSER NOBYPASSRLS migrator, and again after releases H and I
(0001-0164): 32-56 ms (p95 48 ms), against a bound of 500 ms at p95. The release plan quotes the dry run's hold. 0179
takes its locks NOWAIT at the start: a busy table makes it try again every 100 ms for 5 seconds and then refuse with
its busy refusal, nothing applied; the dry run tries again, the apply does not, so run the release again.

**A known limit.** A check by the person who entered a version, made while a switch-on is still in progress, can read
the switch as off. It then gets 0077's refusal without the DETAIL, or `LAB_RESULT_SECOND_CHECK_REQUIRED` for a
self-check, as in a two-person lab; sent again after the switch-on commits, it sees the switch on. This is the safe
side and is accepted (the clinical owner's call of 1 December 2026). How a check meets it depends on whether the
facility was switched before:
- At a facility's first switch-on (every facility's first, QA Hospital's in the acceptance included), the setter
  inserts the facility's current row, so there is nothing to wait on. Any check made while the switch-on is open,
  READ COMMITTED or lab-api's SERIALIZABLE, reads off at once, with no wait and no 40001
  (`lab-one-person-race-checks.mjs` case 6).
- At a facility switched before, the check waits on the facility's current row. A READ COMMITTED check reads off
  when the switch-on commits, because its snapshot does not see the new setting (case 4). lab-api (today's image and
  the new one) checks under SERIALIZABLE: its waiting check fails 40001 when the switch-on commits, and its retry sees
  the switch on (case 5).

**What switching off does to results already self-checked.** Nothing is unchecked or taken back: a released result stays
released, and a self-checked version keeps its check, its reason and its mark. A version that was self-checked and not
released can no longer be released by the person who entered and checked it: lab-api answers them 409
`LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED`. Anyone else at the facility who may release does it, without a new check (a
version is checked once). What is read until then depends on what waits:
- A first version is in no released view, and the patient does not see it.
- A correction of a released result leaves the earlier value, known to be wrong, as what clinicians read until someone
  else releases the correction. The result's history and the order's released results mark it `correctionPending`; the
  chart's recent results and the staff chat leave the result out; a facility that sent the order reads the value returned
  to it, with no mark. A patient who could read the result is told that the lab is correcting it, with no value.

So before a facility switches off, its lab releases waiting corrections first of all, then everything else it means to
release. A correction entered but not checked yet waits the same way, for a second person's check. A place with nobody
else who may release has to switch on again to release what was left. A switch-off waits for such a release in flight,
and a release that meets a committed switch-off is refused (`lab-one-person-race-checks.mjs` cases 7 and 8). Versions
checked by a second person are not affected.

**The undo.** Switch One-person lab off with the setter (a facility administrator, through the new identity-api). The
tables, rows and columns stay, and every image still reads self-checked versions; those not released then need someone
else to release them (above). Today's lab-api does not know that refusal: after a rollback to it with the switch off,
the self-checker's own release answers 500 and releases nothing, and a second person's works. Until the new identity-api
is live there is no route to the setter; then no undo is needed, because today's lab-api answers its 409
(`LAB_RESULT_VERIFIER_NOT_INDEPENDENT`) with the switch on or off, never a 500. If an undo is needed in that window, it
is an owner-signed call, by hand, not in the ledger.

## Before 0180: "Discussed with the patient" (pre-sign count and role check, the hold, what patients no longer see, the undo)

0180 (a port of #177's 0107, built on 0166) adds the clinician's "Discussed with the patient" mark for released Lab
results, the patient chat's finished-visit gate, and the permission `lab.result.discuss` for the doctor and clinician
roles. It was booked as 0179 and renumbered on 28 December 2026. It ships in release 6, after release 3 (0173-0176),
release 4 (0177), then 0178, and in one release with 0179, which goes first; it depends on ID-8b's consent gate (0175)
and applies with that body only (md5 `e71c7b0e27a5ec62c308043ca6ee0f0b`: a change to the body moves the pin). Then
lab-api (its patient query needs 0180's gate; before 0180 that query fails and the patient chat treats Lab as
unavailable), ehr-api, identity-api (0179's switch) and the health website.

**The services roll out side by side.** That order is how they depend on each other, not the order in which they go
live: the release applies 0179 and 0180, then starts every service's rollout and waits for all of them together, so
for some minutes any of the new versions can be live beside an old one. No such mix shows a patient a result that the
old versions did not or that nobody marked, but the new rules hold in full only once both lab-api and ehr-api are new.
After a failed release the services go back to the previous release's images by themselves, while 0179 and 0180 stay
applied: the old lab-api is live again, the list and the marks are gone (their routes answer 404), and the chat
follows the old rules, without the finished-visit rule and the hold on critical results. So after any release that did
not end as a success, check which version is live (the image each service's running task definition names, against the
images the release declared) before telling anyone that marks work or that the new rules hold.

**Before signing (the pre-sign count).** Giving the two roles a new code widens what every real doctor and clinician
may do, so the owner signs that count. The QA tenant (0123: QA Hospital, QA Laboratory, QA Pharmacy) counts as a real
facility (the owner rule of 2 December 2026, #258 7348046670: acceptance happens there with the QA logins), so its
doctors and clinicians are counted like any real facility's; only the sealed demo tenant is left out. On production,
as any role that may read the membership and role tables:

```sql
select assignment.role_code, count(distinct membership.id) as members
  from identity.staff_facility_memberships membership
  join auth.account_roles assignment on assignment.membership_id = membership.id
   and assignment.revoked_at is null and assignment.scope_type = 'facility'
 where membership.active and assignment.role_code in ('doctor', 'clinician')
   and not identity.sealed_demo_facility(membership.facility_id)
 group by rollup (assignment.role_code)
 order by assignment.role_code nulls last;
```

The last row (no role code) counts each member once. Record the time and the counts in the schema declaration's
evidence.

**Before signing, a third read-only question: would 0180's check of the two roles pass?** (The first is 0179's pre-sign
check, the second the count above.) Under its locks 0180 checks that the doctor and clinician roles are active and
still hold every code 0001-0153 give them, that `lab.result.released.read` is active, and that `lab.result.discuss` is
nowhere yet; else it stops (`0180: the role table is not in the reviewed state (...)` and the like, 55000, nothing
applied), and by then 0179 is in. A code taken from one of the two roles by hand is enough. This single SELECT is
written from that check and gives the same answer. On production, before 0180, as any role that may read
`auth.roles`, `auth.permissions` and `auth.role_permissions`:

```sql
with wanted(role_code, codes) as (values
  ('doctor',
    array['ehr.diagnosis.read', 'ehr.diagnosis.write', 'ehr.document.read', 'ehr.document.write',
      'ehr.encounter.read', 'ehr.encounter.write', 'ehr.lab-request.read', 'ehr.lab-request.write', 'ehr.note.read',
      'ehr.note.write', 'ehr.order-route.send', 'ehr.prescription.read', 'ehr.prescription.write', 'ehr.vital.read',
      'ehr.vital.write', 'identity.authorization.check', 'identity.break-glass.write', 'identity.consent.read',
      'identity.consent.write', 'identity.patient-access-pin.verify', 'identity.patient.open-own-facility',
      'identity.patient.read', 'identity.registration.write', 'lab.import.read', 'lab.import.write',
      'lab.result.released.read', 'lab.work-item.accept', 'ocr.job.read', 'ocr.job.start', 'ocr.job.write',
      'ocr.patient.confirm', 'ocr.publication.write', 'ocr.validation.write', 'pharmacy.dispensing.read',
      'pharmacy.import.read', 'pharmacy.import.write']),
  ('clinician',
    array['ehr.diagnosis.read', 'ehr.diagnosis.write', 'ehr.document.read', 'ehr.document.write',
      'ehr.encounter.read', 'ehr.encounter.write', 'ehr.lab-request.read', 'ehr.lab-request.write', 'ehr.note.read',
      'ehr.note.write', 'ehr.order-route.send', 'ehr.prescription.read', 'ehr.prescription.write', 'ehr.vital.read',
      'ehr.vital.write', 'identity.authorization.check', 'identity.break-glass.write', 'identity.consent.read',
      'identity.consent.write', 'identity.patient-access-pin.verify', 'identity.patient.open-own-facility',
      'identity.patient.read', 'identity.registration.write', 'lab.import.read', 'lab.import.write',
      'lab.result.released.read', 'lab.work-item.accept', 'lab.work-item.read', 'ocr.job.read', 'ocr.job.start',
      'ocr.job.write', 'ocr.patient.confirm', 'ocr.publication.write', 'ocr.validation.write',
      'outreach.campaign.read', 'outreach.campaign.write', 'outreach.registration.read',
      'outreach.registration.write', 'pharmacy.dispensing.read', 'pharmacy.import.read', 'pharmacy.import.write',
      'pharmacy.work-item.read'])
), problem(what) as (
  select 'role missing or inactive: ' || wanted.role_code from wanted
   where not exists (select 1 from auth.roles role_row where role_row.code = wanted.role_code and role_row.active)
  union all
  select 'permission missing or inactive: lab.result.released.read'
   where not exists (select 1 from auth.permissions permission_row
                      where permission_row.code = 'lab.result.released.read' and permission_row.active)
  union all
  select 'lab.result.discuss is already there'
   where exists (select 1 from auth.permissions permission_row where permission_row.code = 'lab.result.discuss')
      or exists (select 1 from auth.role_permissions grant_row where grant_row.permission_code = 'lab.result.discuss')
  union all
  select wanted.role_code || ' lacks ' || code from wanted cross join lateral unnest(wanted.codes) code
   where not exists (select 1 from auth.role_permissions grant_row
                      where grant_row.role_code = wanted.role_code and grant_row.permission_code = code)
)
select count(*) = 0 as would_pass, coalesce(string_agg(what, '; ' order by what), 'nothing') as in_the_way from problem;
```

`would_pass` must be true. If it is false, `in_the_way` names each role, permission or code; 0180 would then refuse, so
do not sign: put the code back, or have 0180's list reviewed and changed, and ask again. It says nothing about 0180's
other checks, which the dry run makes. Record the time and the answer in the schema declaration's evidence.

**The patient's page, in the declaration.** 0180's header, "LAB-API'S PAGES" and "Stated limits", has the measurements.
The schema declaration states them in these words:

> With 0180, lab-api gates each candidate result of the patient's Lab page in the database, and the page is faster than
> the live one in every case measured. Measured on 29 December 2026 through lab-api's own code, beside the live page on
> the same machine with the same fictional patients, on databases owned by a NOSUPERUSER NOBYPASSRLS owner (median of
> three rounds, tables analysed), page 1 took 1.1 s (2.4 s live) at 215 released results, 1.1 s (6.5 s live) at 615 and
> 1.3 s (stopped at 15 s live) at 2,015 when about 1 result in 20 is an unmarked sensitive one; and, when nine in ten
> are, 0.4 s (1.1 s live), 1.0 s (2.6 s live) and 3.1 s (8.2 s live). The clinician's list of results to mark took 1.9
> to 2.3 s for its first page at 215 results and 3.1 to 4.8 s at 2,015. No case measured comes near ehr-api's 10 s Lab
> timeout for a page or lab-api's 15 s for a statement. Should one, or should Lab be down, ehr-api treats Lab as
> unavailable. For that patient, if any of the last 10 chat exchanges of the past 30 days is bound to a Lab result,
> ehr-api's chat history answers 503 `CHAT_HISTORY_SOURCE_UNAVAILABLE`, so every chat question and the history view
> fail until those exchanges age out, the patient clears the chat or Lab answers again; without such exchanges, each
> chat turn waits up to 10 s on each evidence read that asks Lab and answers without Lab results. A lab-api image
> deployed ahead of 0180 has the same effect. It fails safe: nothing is shown too early. An ehr-api change that hides
> Lab-bound exchanges while Lab is unavailable, instead of refusing them, is a lane D follow-up.

**The hold.** From its lock step to commit 0180 holds `lab.work_items` at ACCESS EXCLUSIVE (every Lab statement whose
row-level security joins it waits: Lab work from acceptance to release, released results for an order, both chats'
Lab queries), `lab.result_releases`, `identity.patients`, `identity.facilities`,
`identity.staff_facility_memberships` and `identity.patient_merges` at SHARE ROW EXCLUSIVE (their writes wait, a merge's
approval and its undo among them), and `auth.role_permissions` at SHARE
ROW EXCLUSIVE (role changes wait; permission checks go on); `auth.roles`, `auth.accounts` and `identity.organizations`
at ROW SHARE (DDL on them waits). Measured at build (0180's header, "The hold"; ten runs each, the window in which
`lab.work_items` is held): p95 24 ms under load with a NOSUPERUSER NOBYPASSRLS applier, apply and dry run alike, and
31 ms (apply) and 28 ms (dry run) with a superuser applier, against a bound of 500 ms at p95. The release plan quotes
the dry run's hold. 0180 takes its locks NOWAIT at the start: a busy table makes it try again every 100 ms for 5
seconds and then refuse with its busy refusal, nothing of 0180 applied; the dry run tries again, the apply does not.

**When 0180 is refused after 0179 went in.** The runner applies each file in a transaction of its own, so 0179 can be
applied and 0180 not (busy, or a check that failed). Running the same release again does not help: its signed declaration
names both files, only 0180 is still pending, and the controller refuses the difference. Do this:
1. Check what is applied: the runner's plan lists 0180 alone, and `migration.schema_migrations` has 0179's row.
2. Settle what 0180's message names (for a busy database, only wait for a quieter time).
3. Have a new declaration signed that names `0180_lab_result_discussions.sql` and `runtime-grants.sql`.
4. Run the release again with that declaration.

0179 may stand alone meanwhile: a release whose migration step fails changes no service, and the new lab-api would not
become ready without 0180 (`LAB_SCHEMA_NOT_READY`), so patients see what they saw before.

0180 is run only inside one transaction (the runner's, or psql with `--single-transaction` and `ON_ERROR_STOP`), never
by plain `psql -f`, for the same reason as 0179: without `ON_ERROR_STOP` psql goes on after the refusal and commits the
rest, with no ledger row. Its last check then says so (`0180: section 0's mark is gone, …`), but undoes nothing.

**What patients will no longer see in the chat** (for support staff). From this release a patient's own chat no longer
uses these laboratory results, so the patient may ask why it "forgot" one. No result is deleted, and staff see what
they saw before.
- Any result of a visit that is still open, cancelled or for the wrong patient (entered in error), or of an order that
  was cancelled, or that another laboratory ended as the wrong patient or entered in error. This goes for ordinary
  results too. A result of an open visit comes when the visit is completed.
- Any result of an "Imported paper records" visit.
- A sensitive result (HIV, pregnancy and the like, by the test's name or code, by what the result itself says, or because
  the test has no code) or a critical one, until a doctor or clinician marks it "Discussed with the patient". Sensitive
  ones were held back before too, and are now let through once marked; critical ones are held back from now on.
- A corrected result of one of these, until the correction itself is marked, even when the correction is ordinary, and
  even when the version before it was already marked.
- Earlier saved chat questions and answers that used any of these. They leave the patient's chat history, and the chat
  no longer builds on them.

The result stays in the patient's record: the doctor who treats the patient can go through it with them, and marks it on
the patient's chart after that.

Two kinds of held results cannot be marked from the screen, so they stay out of the patient's chat. The doctor can still
speak with the patient about them.
- A result that another laboratory did for an order sent to it, when the only reason to hold it is the sample's type (a
  dried blood spot), and any correction of it, an ordinary one too. That laboratory's report does not say the sample's
  type, so the list on the patient's chart does not offer the result. The doctor sees it on the order's screen and can
  speak with the patient about it from there. Such a result held for any other reason (the test, the critical flag, or
  what the report itself says) is offered on the patient's chart like the others.
- Any held result of a patient whose list of results to mark does not load (503 `LAB_SERVICE_UNAVAILABLE`): Lab is
  down, or the list took longer than 15 seconds, which no history measured comes near. The results are still held;
  nothing was lost. Try again, and tell us if it stays so.

**Known limits.** "Critical" means the flag the laboratory person picked for the result. Nothing compares the value with
a limit: a critical value recorded with another flag is shown like an ordinary one, and a result flagged critical by
mistake is held until it is marked, its correction too. 0180's header, "Stated limits", has the others.

**The undo** (by hand, owner-signed, one transaction, as the tables' owner; exact SQL in 0180's header): every active
mark is withdrawn first, each by a system row that names no member (`actor_kind` `system`, the three actor columns
null, reason code `other`, the reason "Withdrawn by the owner-signed undo of 0180", which the clinician's list shows
for the row; never the marking clinician's ids), with one system audit row each, then the two role rows go (with their
audit rows); the events table and the functions stay, and so does the ledger row. Two things write a system row: this
undo, and the undo of a record merge (below). The runtime commands write staff rows only, and the table's actor CHECK
refuses a staff row without all three actor ids and a system row that is a mark or has another reason code. Then the header's count of active marks once more,
after commit: a mark sent while the undo ran is withdrawn by running the block again. If a later file has given
`lab.result.discuss` to a third role, the undo and the removal both fail closed, nothing changed (the undo at its last
check, a role row left; the removal at its delete of the permission); that file's undo runs first. The block takes every lock it
needs first, NOWAIT (the event table and the role table at SHARE ROW EXCLUSIVE, `audit.events`, and at ROW SHARE every
table its rows' foreign key checks open: `lab.result_releases`, kept there by the clinical owner's call of 4 December 2026,
`identity.patients`, `identity.facilities`, `identity.staff_facility_memberships` and `identity.patient_merges` for the
withdrawals, and `identity.organizations` and `auth.accounts` for the audit rows), so no statement after the first waits; busy, it
refuses with nothing changed: run it again. A lab-api rollback is not this undo: do
not roll lab-api back past this release; ask the owner first.

**When a record merge is undone** (0175). While two records are joined, the kept record's doctors mark and withdraw the
merged record's results too (0180's header, D-C). When an administrator undoes the merge, 0180's trigger
`patient_merges_withdraw_lab_marks` on `identity.patient_merges` withdraws, in that same transaction, every mark that is
still active and was made through that link: a system row (reason code `other`, "Withdrawn by Health ID: the two joined
patient records were separated again") and one system audit row each. The clinician's list says of it "Mark withdrawn on
(date) by Health ID, not by a clinician. Mark it again only if it was discussed with the patient.": the result is held
back again, and only a clinician's new mark lets it through (the clinical lead's answer, 28 December 2026). Marks made on
either record's own chart stay. Nothing is to be done by hand in the database.
`services/ehr-api/scripts/lab-result-discussion-race-checks.mjs` shows, with two sessions on a disposable database, that
a mark or a withdrawal and an undo that meet always end with no active mark through that link.
If the trigger fails, the undo of the merge fails with it and changes nothing.

**If the tables change owner.** 0180's policy on `lab.work_items` admits whoever owns the table when a statement
runs (0145's owner-relative form: for PUBLIC, asking `pg_class` for the owner), so a transfer of the tables to another
owner needs no step for it; the rehearsal's suite moves them to a fresh NOSUPERUSER NOBYPASSRLS owner and the gate
still answers. No runtime role is a member of the owner, with or without INHERIT (0180 checks both before and after),
so the policy admits the owner alone. Staging's own owner policies are another matter, outside 0180: after such a
transfer 50 policies name the old owner and no longer admit the new one, 29 from 0061-0137 (USING exactly
`(CURRENT_USER = '<owner>'::name)`, 0095's family) and 21 Billing and stock `facility_owner_rows` policies from
0158-0161 (that test AND the session's facility). A production transfer would strand all 50; 0180's suite re-points
only the 29 its section D needs, inside its savepoint.

**With 0166's undo.** 0166's undo refuses while 0180's ledger row is there: its step 0a finds the file by how its
name ends, `_lab_result_discussions.sql`, at any number, so the file keeps that ending whatever number it ships at.
Before 0166's undo, and only while no mark
or withdrawal was ever recorded, 0180's header gives a removal (policy, functions, table, the code and its role rows,
the ledger row; each change audited), taking every lock first, NOWAIT: `lab.work_items`, the event table,
`lab.result_releases`, `identity.facilities`, `identity.staff_facility_memberships`, `identity.patients` and
`identity.patient_merges` at ACCESS EXCLUSIVE until it commits, so registration, every staff request that checks a membership, every patient session, all
Lab work and both chats wait for it, and the runner's ledger `migration.schema_migrations` at ROW EXCLUSIVE, so a runner
plan, dry run or apply waits for it too (run it at a quiet time, with no runner run in flight: a runner plan or dry run
holds the ledger for its whole transaction; busy, it refuses with nothing changed); then 0180's lines
leave `runtime-grants.sql` before the next role bootstrap
(which otherwise fails, 42883), and then 0166's undo runs. Once any event is recorded, 0180 stays and 0166 is not undone.
0174's undo drops `identity.patient_merges`, which 0180's events name, so the same removal goes before it, on the same
condition.

## Before 0181: the counter default for a standalone pharmacy or laboratory (pre-sign count, release, undo)

0181 (billing gap 2A of #375; the owner's answer 3 of 4 December 2026, #258 7425928204) changes what a facility with
no payment settings row answers: `wherePaid` is `counter` where the facility's organisation is recorded as a pharmacy
or a laboratory and not as a hospital or clinic (0126's kinds, as the sign-in gate reads them), and `cashier`
everywhere else, as before. So at such a facility a pharmacist or lab scientist records the payment (no more 403
`PAYMENT_AT_CASHIER_ONLY`), and Payment setup preloads "counter". A saved row always wins. It was
booked as 0186 (#258, 7426134847); in the one billing release 0186-0189 became 0181-0184, in the same order, after
0178 to 0180. Until it ships the numbers can still move. Renumbering changes its sha256 only:
no body names a number; the suite's `\ir` path and the expected messages move with it.

**Before signing (the pre-sign count).** Billing is on at every real facility (the server flag, 2 December 2026), so
the change binds at once at each standalone pharmacy and laboratory that has not saved its settings. Count them, and
the members there who hold only pharmacist or lab roles (they can take money after 0181). The QA tenant counts as a
real facility; the sealed demo is left out. Run on production as the migration role (the owner of schema
`commercial`): the settings table's forced row security shows its owner one facility at a time, so the block sets
the facility for each, inside a transaction that is rolled back:

```sql
begin;
do $count0181$
declare
  candidate record;
  changing integer := 0;
  keeping integer := 0;
  counter_members integer := 0;
begin
  for candidate in
    select facility.id
      from identity.facilities facility
     cross join lateral identity.organization_staff_kinds(facility.organization_id) staff_kinds
     where facility.active and not coalesce(identity.sealed_demo_facility(facility.id), false)
       and ('pharmacy' = any (staff_kinds.organization_kinds) or 'laboratory' = any (staff_kinds.organization_kinds))
       and not ('hospital' = any (staff_kinds.organization_kinds) or 'clinic' = any (staff_kinds.organization_kinds))
  loop
    -- The settings table's policy shows the owner one facility at a time.
    perform set_config('app.facility_id', candidate.id::text, true);
    if exists (select 1 from commercial.payment_settings settings where settings.facility_id = candidate.id) then
      keeping := keeping + 1;
    else
      changing := changing + 1;
      counter_members := counter_members + (select count(*) from identity.staff_facility_memberships membership
                                              where membership.facility_id = candidate.id and membership.active
                                                and commercial.counter_staff_only(membership.id));
    end if;
  end loop;
  raise notice '0181 pre-sign count: % standalone pharmacies and laboratories with no settings row (they change to the counter; % active members there hold only pharmacist or lab roles), % with a saved row (unchanged)',
    changing, counter_members, keeping;
end
$count0181$;
rollback;
```

Record the time and the three numbers in the schema declaration's evidence. A facility that wants the cashier saves
"Cashier" in Payment setup (before or after 0181); 0181 never writes a row, because a settings row switches 0162's
automatic lines and gates on for its facility.

**The release.**
- The file locks only ACCESS SHARE on `commercial.payment_settings`, `commercial.facility_hmos`, `commercial.tills`
  and `commercial.bills` (the tables the two replaced bodies open when they are made), NOWAIT, first. Nothing waits
  for it but DDL on those four (ACCESS EXCLUSIVE); a payment in flight finishes with the old body. Busy, it refuses
  with its own 55P03 (the dry run retries; the apply does not, so run the release again). Its hold was 12-42 ms in
  the measurements in its header.
- It runs only inside one transaction (the runner's, or psql `--single-transaction` with `ON_ERROR_STOP`). Under plain
  `psql -f` it refuses before any change: with `ON_ERROR_STOP` at its first precondition; without it the steps that
  make the new function and replace the two bodies refuse in the same words, and the post-check finds the function
  missing, so nothing outside the session's `pg_temp` is made or changed
  (`services/ehr-api/scripts/billing-counter-default-one-transaction.test.mjs`, against a disposable server).
- `runtime-grants.sql` has no 0181 block: no grant changes (`commercial.payment_record` keeps the EHR and schema test
  runtimes' EXECUTE; the new helper is its owner's alone). Any role bootstrap after 0181 uses the release's file as
  it is.
- No image rides with it: ehr-api, pharmacy-api and the website call the same functions with the same shapes.
- One other booked file also replaces `commercial.payment_record`: ADT-1's admission charges (the inpatient sprint's
  `0172_inpatient_admission_charges.sql`, numbered at integration), which restates the whole body with the old
  `'cashier'` default, pinned at an earlier BILL-1 body. Whichever ships second re-reads the other and re-pins. If
  ADT-1 ships first, 0181 stops at its precondition d (nothing applied) and its replacement text and pins are checked
  against ADT-1's body; if 0181 ships first, ADT-1's body keeps 0181's `default_where_paid` line.

**Undo**, owner-signed and by hand: the exact SQL is in the file's header (a lock step and one block: each body put
back by the inverse replacement, md5-checked against 0158's and 0160's, and the helper dropped). It writes no row: a
facility that saved its settings since keeps them. The ledger row stays unless 0181 is to be applied again.
`services/ehr-api/database/tests/billing-counter-default.integration.sql` runs that undo word for word, and
`dry-run-attempts.test.mjs` checks that it is the header's.

**CI on the branch.** The release contract refuses the gap before 0181 (`missing migration prefix`: 0178 to
0180 are booked for other work and not on the branch); it clears when the files before it are merged, and the branch
takes no exception.

## Before 0182: Lab staff create bills (the pre-sign count, the hold, the acceptance, the undo)

0182 (Billing 2b; owner answer 5 of 4 December 2026, "Yes", hid-system#258 7425928204; Ola's sizing 7416009646 and
7426134847) gives the lab role `billing.bill.create`: one role row and its audit row, nothing else. It was booked as
0187 (coordinator, 7 December 2026, 7480712086) and ships after 0181 (the counter default), in the same release. The
number is in its messages, its audit row and its count's setting, so it is fixed before the owner signs (the header's
RENUMBERING list). The release contract refuses the gap before 0181 (0178 to 0180 not on this branch) until integration
closes it up; that refusal in CI is expected.

**What lab staff can do from the next request.** Make a bill at their own facility (`POST /commercial/bills`: a
waiting-list entry of that facility, or an anonymous walk-in) and add a line of any active priced item to any bill of
their facility that is not void (`POST .../bills/:billId/lines`), exactly as the front desk can. The clinical owner's
call: hospital lab scientists hold the same lab role, which is acceptable clinically; adding any priced item was the
owner's financial call, answered yes. Unchanged: they cannot put a bill on a Health ID (that also needs
`pharmacy.walk-in.create` or `identity.registration.write`), cancel a line, void a bill, waive, defer or run a till
day beyond their own (`billing.shift.own`, which they already hold). Every service image since release I reads the
code at those routes; no image changes, and identity-api admits every lab membership on exactly the sites it did.

**Before signing (the owner's pre-sign count).** On production, before 0182 is applied (after it every lab member
holds the code, and the count is 0), as the migration login (the owner of the eight tables it reads and of the two
sealed-tenant helpers it calls, `identity.sealed_demo_facility` and `identity.sealed_qa_facility`, which only their
owner and two runtime roles may execute; none of the eight has row-level security), run this read-only count, the same
query as 0182's own count. Record the time and the four numbers in the schema declaration's evidence; 0182 prints
the same numbers at apply ("0182 count: ..."). It counts by 0136's "active" rule (`identity.has_active_membership`'s and `auth.membership_has_permission`'s), so it is
exactly the memberships whose permission check for the code turns from no to yes: the membership active and not held
by the cutover, its login active and not disabled, its staff record active and verified, its facility and
organisation active, an unrevoked lab role, and no other active role that grants the code already. A login that
cannot sign in today (locked, disabled, or a QA login before its first password reset) is not counted; it holds the
code once it is active. The sealed QA tenant counts as a real facility (the owner's rule of 2 December 2026); the
sealed demo tenant is counted on its own.

```sql
set session characteristics as transaction read only;
with live_membership as (
  select membership.id, membership.account_id, membership.facility_id
    from identity.staff_facility_memberships membership
    join auth.accounts account_row on account_row.id = membership.account_id
    join identity.staff staff_row on staff_row.id = membership.staff_id
    join identity.facilities facility on facility.id = membership.facility_id
    join identity.organizations organization_row on organization_row.id = membership.organization_id
   where membership.active and membership.migration_hold_reason is null
     and account_row.status = 'active'
     and (account_row.disabled_until is null or account_row.disabled_until <= current_timestamp)
     and staff_row.active and lower(staff_row.verification_status) in ('verified', 'approved', 'active')
     and facility.active and facility.organization_id = membership.organization_id and organization_row.active
),
live_role as (
  select live.id as membership_id, role_row.code as role_code
    from live_membership live
    join auth.account_roles assignment
      on assignment.membership_id = live.id and assignment.account_id = live.account_id
     and assignment.facility_id = live.facility_id and assignment.scope_type = 'facility'
     and assignment.revoked_at is null
    join auth.roles role_row on role_row.code = assignment.role_code and role_row.active
),
gaining as (
  select live.id, live.account_id, live.facility_id
    from live_membership live
   where exists (select 1 from live_role where live_role.membership_id = live.id and live_role.role_code = 'lab')
     and not exists (select 1 from live_role
                       join auth.role_permissions grant_row on grant_row.role_code = live_role.role_code
                        and grant_row.permission_code = 'billing.bill.create'
                      where live_role.membership_id = live.id))
select count(*) filter (where not identity.sealed_demo_facility(gaining.facility_id)) as real_memberships,
       count(distinct gaining.account_id) filter (where not identity.sealed_demo_facility(gaining.facility_id))
         as real_staff_logins,
       count(*) filter (where identity.sealed_qa_facility(gaining.facility_id)) as of_them_at_the_qa_tenant,
       count(*) filter (where identity.sealed_demo_facility(gaining.facility_id)) as sealed_demo_memberships
  from gaining;
```

**Grants.** None change: `runtime-grants.sql` is unchanged and no role bootstrap is part of the release.

**The hold.** From its lock step to commit 0182 holds `auth.role_permissions` at SHARE ROW EXCLUSIVE (other writers of
role rows wait; every permission check goes on), `audit.events` at ROW EXCLUSIVE, the tables its rows' keys check at
ROW SHARE (`auth.roles`, `auth.permissions`, `auth.accounts`, `identity.staff_facility_memberships`,
`identity.organizations`, `identity.facilities`, `identity.patients`) and the tables its count reads at ACCESS SHARE
(`auth.account_roles`, `identity.sealed_demo_members`, `identity.sealed_qa_members`, `identity.staff`). Only role-row
writes and DDL on those tables wait. Measured on 0001-0165, five runs each: 27.3-32.1 ms with a superuser applier
and 25.8-29.6 ms with a NOSUPERUSER NOBYPASSRLS one. A busy table makes it try again every 100 ms for 5 seconds and
then refuse with its busy refusal, nothing applied; the dry run tries again, the apply does not, so run the release
again.

**Acceptance at QA Laboratory** (the QA tenant is a real facility). With the QA logins after their first password
reset: `lab@` makes an anonymous walk-in lab bill at QA Laboratory with one priced item and adds a second line; the
bill shows in Payments; `lab@` is refused (403 `BILLING_NOT_ALLOWED`) when putting it on a Health ID, cancelling a line
or voiding it. QA Laboratory needs a price list first (`admin@`, Payment setup). `lab-bill-create.integration.sql`
(section C) proves the same at the database, through ehr-api's runtime role.

**The undo** (owner-signed, one transaction, not in the ledger; 0182's header gives it): under the same locks, take the
one row (lab, `billing.bill.create`) out of `auth.role_permissions` again, with one audit row as the system actor
(`auth.role-permission.remove`, correlation `undo-0182-lab-bill-create`). Lab members lose the code from their next
request; bills and lines they made stay. The ledger row and 0182's audit row stay.

## Before 0183: who pays a bill (pre-sign count, release, undo)

0183 (Billing 2c, the payer; the owner's answer 1 of 4 December 2026, hid-system#258 7425928204, on Ola's re-sizing
7426134847, item 4) lets a bill name its payer: the patient (every bill today, and the default), the referring facility
(the ordering facility of the route that sent the bill's lab test here, from 0184 on, when referred tests are billed) or
one of the facility's own HMOs (Payment setup's list) with the member's reference. It is one `ALTER TABLE` on
`commercial.bills` (four columns, a CHECK and two foreign keys), the payer command `commercial.bill_payer_set` (`POST
/commercial/bills/:billId/payer`, for `billing.bill.create`) and its owner-only helper, and `commercial.bill_json` and
`commercial.bill_create` recreated from 0159's bodies with one insertion each, so every bill answer and the receipt name
the payer and a bill can be made with one. It was booked as 0188 (#258, 7426134847; coordinator's go, 7480712086) and
ships after 0181 and 0182, with 0184. Renumbering changes its sha256 only (no body names a number); the header's
RENUMBERING list names every place. The release contract refuses the gap before 0181 (0178 to 0180 not on this branch,
which carries all four files) until integration closes it up; that refusal in CI is expected.

**0182 first.** 0182 pins `commercial.bill_create` at 0159's body and refuses any other function that names
`billing.bill.create`; 0183 replaces `bill_create` and adds the payer command, which names that code. So 0182 must be
applied before 0183 (as the numbers say): run after it, 0182 refuses at its precondition c, nothing applied. 0182's
suite runs 0182 as written on the state before it, so on a build with 0183 it first puts 0183's two bodies back as 0159
made them and drops 0183's two functions (0183's own fragments, which `dry-run-attempts.test.mjs` compares with the
file's); the columns stay. This branch's build is 0181, 0182 and 0183 together, so CI runs that suite there.

**What changes for staff.** Nothing at once: every bill reads `"payer": { "kind": "patient", ... }`, and nobody can
name another payer until ehr-api's image with the payer route runs and the website offers the choice. Payments,
receipts (numbers and shape, but for the bill's payer), totals, deferral and the hooks are unchanged. Pay-before
(off until BILL-3 is signed) does not look at the payer in 0183. Ola has ruled on it (#258 7494827894, item 2; for
medicines, her call 4 on hid-system#425, 7 December 2026), and 0184 builds it: a test whose bill the facility that
referred it pays is not held, and a test or a medicine whose bill an HMO pays is held until that HMO's cover is recorded
on its own line; a medicine on a bill the referring facility pays is held as before.

**Before signing (the pre-sign count).** 0183 changes no row, so there is nothing to count but the size of the table
it holds and validates: the hold grows with the number of bills (the CHECK and the two keys are validated by one read
of the table under ACCESS EXCLUSIVE). Run on production, as any login that can read the statistics (the bills' forced
row security hides their rows from a plain count):

```sql
select stats.n_live_tup as bills_estimate, pg_size_pretty(pg_table_size('commercial.bills')) as bills_size
  from pg_stat_user_tables stats
 where stats.relid = 'commercial.bills'::regclass;
```

Record the time, the estimate and the size in the schema declaration's evidence. Measured on throwaway PostgreSQL 16
with 0181 and 0182 applied (fictional data), the whole file took 29-34 ms with no bills and 30-39 ms with 5,000, with
either applier kind; a table many times larger takes longer to validate, and every billing command waits that long.

**The release.**
- Just before it runs, check that no other transaction holds a lock on the bills (a long report, an open
  `psql`): `select activity.pid, activity.application_name, now() - activity.xact_start as open_for, held.mode from
  pg_locks held join pg_stat_activity activity on activity.pid = held.pid where held.relation =
  'commercial.bills'::regclass and held.pid <> pg_backend_pid();` should answer no row. An open transaction that
  has read one bill makes 0183 try every 100 ms for 5 seconds and then refuse with its busy refusal (55P03, "0183:
  ... stayed busy for 5 seconds; nothing applied; ..."); at once when the same transaction already holds an earlier
  file's locks. The dry run tries again; the apply does not, so run the release again at a quieter time.
- The locks, taken first, NOWAIT: ACCESS EXCLUSIVE on `commercial.bills`; SHARE ROW EXCLUSIVE on
  `identity.facilities` and `commercial.facility_hmos` (the tables its keys reference); ACCESS SHARE on
  `commercial.bill_lines`, `commercial.payments`, `commercial.hmo_covers`, `identity.patients` and
  `ehr.visit_queue`. While it holds them, every billing route, pharmacy-api's counter sales and work list badges, and
  0162's hooks (check-in, triage 1-2, a pharmacy acceptance, a lab work item, a dispensing or reversal, a specimen,
  at a facility with payment settings) wait for it; so do facility changes and Payment setup's save. Nothing fails
  for it, and every other read and write goes on.
- No row is rewritten: the new column's default is a constant, so every existing bill reads `patient` from the
  catalogue and `commercial.bills` keeps its file (the file's post-check compares it). No row is written, and no
  audit row at apply.
- It runs only inside one transaction (the runner's, or psql `--single-transaction` with `ON_ERROR_STOP`). Under
  plain `psql -f` every step refuses in the same words and nothing outside the session's `pg_temp` is made or changed
  (`services/ehr-api/scripts/billing-payer-one-transaction.test.mjs`, against a disposable server).
- `runtime-grants.sql` gains 0183's block (EXECUTE on `commercial.bill_payer_set` for the EHR and schema test
  runtimes, both new functions revoked from PUBLIC), which 0183 itself also grants. Sign it with the file. Run a role
  bootstrap with this `runtime-grants.sql` only after 0183 is applied: before it, the grant stops the bootstrap with
  42883 (the function does not exist yet).
- **Order:** 0183, then ehr-api's image with the payer route (before 0183 that image answers 503
  `BILLING_UNAVAILABLE` to the payer route and to a new bill with a payer, and makes no such bill), then the
  website's payer choice. An older ehr-api image works on 0183's schema unchanged (it passes the bill through, with
  `payer`).
- **With other files:** ADT-1's admission charges (the inpatient sprint's `0172_inpatient_admission_charges.sql`,
  numbered at integration) also changes `commercial.bills` and restates the whole of `commercial.bill_json`. Whichever
  ships second re-reads the other and re-pins: if ADT-1 ships first, 0183 stops at its precondition d (nothing
  applied); if 0183 ships first, ADT-1's `bill_json` must keep 0183's `payer` and its CHECK list `bills_payer_ck`.
  0184 replaces `commercial.bill_create` again, pinned at 0183's body.

**Undo**, owner-signed and by hand, one transaction, as the owner of schema `commercial`: the exact SQL is in the
file's header (the lock step, then one block: each body put back by removing its insertion, md5-checked against
0159's, the two functions dropped, the four columns dropped with their CHECK and keys, no row rewritten).
`services/ehr-api/database/tests/billing-payer.integration.sql` runs that undo word for word, and
`dry-run-attempts.test.mjs` checks that it is the header's. The payers named since are lost with the columns; their
audit rows (`commercial.bill.payer-set`) stay and name each change. 0184's undo, if 0184 is applied, runs first.
Take 0183's block out of `runtime-grants.sql` in the same change, before the next role bootstrap: with the two
functions dropped its grant stops the bootstrap with 42883 (as for 0169's line). The ledger row stays unless 0183 is
to be applied again.

## Before 0184: referred tests (pre-sign count, release, undo)

0184 (Billing 2c, the referred-test functions; the owner's answers 1, 2 and 6 of 4 December 2026, hid-system#258
7425928204, on Ola's re-sizing 7426134847, item 4, and her clinical call in 7416009646) makes the performing laboratory
bill a test another facility referred to it, per test as an own test; defers the bill of a referred test marked urgent,
asap or stat (`emergency`, by the system: Ola's call 3, 7494827894) and lets pay-before hold routine referred tests
only; makes pay-before read who pays (Ola's call 2, 7494827894, and her call 4 on medicines, hid-system#425, 7 December
2026: a lab test is not held when the facility that referred it pays it; a test or a medicine is held when an HMO pays
it until that HMO's cover is recorded on its own line; a medicine on a bill the referring facility pays is held as
before); lets a lab work item be a manual bill's basis (`POST /commercial/bills` with `"patient": { "labWorkItemId" }`);
and withholds a referred patient's name, Health ID, HMO reference and HMO cover approval codes from every bill read and
list once the referral closes (the bill number and the Health ID's last 4 only; HMO receivables keep the approval code
for the claim). It is two owner-only helpers and seven bodies recreated from their definitions with md5-pinned edits
(`bill_json`, `bill_create`, `bill_list`, `outstanding`, `hmo_receivables`, `hook_lab_work_item`, `pay_before_refusal`);
no table, row, grant or code changes, so `runtime-grants.sql` has no 0184 block and no role bootstrap is needed. It was
booked as 0189 (#258, 7426134847; coordinator's go, 7480712086) and ships after 0181, 0182 and 0183. Renumbering changes
its sha256 only (no body names a number); the header's RENUMBERING list names every place. The release contract refuses
the gap before 0181 (0178 to 0180 not on this branch) until integration closes it up; that refusal in CI is expected.

**0183 first.** 0184 pins `bill_json` and `bill_create` at 0183's bodies and reads 0183's payer. 0183's and 0182's
suites run their files as written on the state before them, so on a build with 0184 they first take 0184 out, as its
header's undo does (0184's own edits, which `dry-run-attempts.test.mjs` compares with the file's).

**What changes for staff.** At a laboratory that uses billing, a test referred to it is billed when it is accepted
(priced by its code, as an own test), and its work item's badge shows; a stat or urgent one on a bill of its own shows
deferred (on a visit's bill it goes ahead by its priority, and the visit's other charges stay due). A test
accepted before 0184 stays "Not billed" until the lab bills it by hand (the work item as the basis) while its referral
is open. Once a referral closes (the route's read window ends, as lab-api's cards stop showing the patient), its bills
show "Referred patient" and the Health ID's last 4; outstanding lists them in the group with no patient. With
pay-before on for lab (after BILL-3 is signed), a routine test whose bill the referring facility pays, or an HMO with
its cover of that test recorded on the test's line (`POST .../payments`, method `hmo`, `billLineId`), is collected
without waiting for money, while its badge still reads the bill `unpaid`; naming an HMO payer with a member reference
alone does not release it, nor does a cover of another line. With pay-before on for pharmacy, a medicine whose bill
an HMO pays is dispensed once that HMO's cover is recorded on the medicine's own line (a cover of a test's line or of
another medicine's does not release it); on a bill the patient or the referring facility pays it is held as before.

**Before signing (the pre-sign count).** 0184 changes no row; the count is of what its first days touch: the
referred lab tests accepted in the last 30 days (they stayed "Not billed"; only those at laboratories with payment
settings would have been billed) and the referrals open now (a lab may bill their tests by hand until they close).
Run on production, as the owner of schema `commercial` or any login that may read `ehr.order_routes` (its read policy
answers every row; the payment settings' forced row security would hide theirs, so they are not joined):

```sql
select count(*) filter (where route.accepted_at > now() - interval '30 days') as referred_tests_last_30_days,
       count(*) filter (where route.state in ('accepted', 'completed', 'cancelled') and now() < route.access_ends_at)
         as referrals_open_now
  from ehr.order_routes route
 where route.kind = 'lab_request' and route.lab_work_item_id is not null;
```

Record the time and both counts in the schema declaration's evidence. Measured on throwaway PostgreSQL 16 with 0181,
0182 and 0183 applied (fictional data), the whole file took 30-41 ms with either applier kind; no table is rewritten
or validated, so it does not grow with the data. Outstanding (R6) reads each open lab bill's referral once per call:
about 53 ms more at a facility with 5,000 open lab bills.

**The release.**
- The locks, taken first, NOWAIT: ACCESS SHARE on `commercial.bills`, `commercial.bill_lines`, `commercial.payments`,
  `commercial.hmo_covers`, `commercial.facility_hmos`, `commercial.payment_settings`, `identity.patients`,
  `identity.facilities`, `ehr.visit_queue` and `ehr.order_routes` (the tables its bodies open when they are made).
  Only ACCESS EXCLUSIVE on one of them (DDL, VACUUM FULL), and DDL on the seven replaced functions, waits for it; every
  read and write, every billing command and every hook goes on. Behind another session's ACCESS EXCLUSIVE on one of
  them it tries every 100 ms for 5 seconds and refuses with its busy refusal (55P03, "0184: ... stayed busy for 5
  seconds; nothing applied; ..."); at once when the same transaction already holds an earlier file's locks. The dry
  run tries again; the apply does not, so run the release again at a quieter time.
- No row is written, and no audit row at apply. It runs only inside one transaction (the runner's, or psql
  `--single-transaction` with `ON_ERROR_STOP`). Under plain `psql -f` every step refuses in the same words and nothing
  outside the session's `pg_temp` is made or changed
  (`services/ehr-api/scripts/billing-referred-tests-one-transaction.test.mjs`, against a disposable server).
- **Order:** 0184, then ehr-api's image with the basis check and the two refusals (`REFERRAL_CLOSED`,
  `WORK_ITEM_ALREADY_BILLED`; before 0184 that image answers 503 `BILLING_UNAVAILABLE` to a bill with a work item as
  its basis, and makes none), then the website's "Referred patient" label and the lab's "Take payment" on a referred
  test. An older ehr-api image works on 0184's schema unchanged (it passes the bill through, with `referral`).
  lab-api's bill badge (#403) needs nothing more: it reads `commercial.work_item_bills`, unchanged.
- **With other files:** ADT-1's admission charges (`0172_inpatient_admission_charges.sql`, numbered at integration)
  restates the whole of `commercial.bill_json`; whichever ships second re-pins, and ADT-1's `bill_json` must keep
  0184's `referral` and the referral-open rule.

**Undo**, owner-signed and by hand, one transaction, as the owner of schema `commercial`: the exact SQL is in the
file's header (the lock step, then one block: step 3's edits applied backwards, each body md5-checked against 0159's,
0162's and 0183's, the two helpers dropped; no row). `services/ehr-api/database/tests/billing-referred-tests.integration.sql`
runs that undo word for word, and `dry-run-attempts.test.mjs` checks that it is the header's. Bills made since stay
as they are (ordinary bills and lines). No `runtime-grants.sql` change and no bootstrap. Run 0184's undo before
0183's. The ledger row stays unless 0184 is to be applied again.

## Before 0185 to 0187: records patients add, card links, their files (release order, switches, the owner's questions, the hold, a stop half way, the undo)

One release, one signed declaration, three files: 0185 (records patients add themselves), 0186 (card links) and 0187
(photos and files on those records). They are applied in that order, each in a transaction of its own, after 0178, after
release 6 (0179, 0180) and after billing (0181 to 0184), which have declarations of their own. What each one does, and
what it refuses, is in the three sections below and in the files' headers; the routes and fields are listed in
`docs/INTERFACE_CONTRACT.md` section 61.

**What keeps the order.** Each file asks only for the files whose objects it uses, and names them when it stops:
0185 "0001-0108 and 0175", 0186 "0001-0145 and 0185", 0187 "0001-0108 and 0185" ("... must be applied first"; 55000,
nothing applied). None of them uses anything of 0178, release 6 or billing, and 0187 uses nothing of 0186, so none of
them would notice that one of those is missing. What keeps the whole order is the runner, which applies what is pending
in number order, and the controller, which applies only when the pending files are exactly the declaration's names and
hashes.

**The release order.** Production has all five settings on `false` before this release (hid-system `dev`,
`infra/DEVOPS_HANDOVER.md`, "Records patients add and card links"). After it, `PATIENT_ENTRIES_ENABLED` and ehr-api's
and notification-api's `CARD_LINKS_ENABLED` go to `true` once health#442 is live, then identity-api's
`CARD_LINKS_ENABLED` once the new gateway is live. No setting is ever removed or changed by hand. The same order stands
in `docs/INTERFACE_CONTRACT.md` sections 58 and 59 and belongs in health#442's own text.

**Before the release: the settings.** The five are `CARD_LINKS_ENABLED` on identity-api, ehr-api and notification-api,
and `PATIENT_ENTRIES_ENABLED` and `PATIENT_ENTRY_FILES_ENABLED` on ehr-api. Without its setting a service has the added
records and card links on, so each one is always written, `"true"` or `"false"`, by Terraform on `dev`. This release needs
the inputs for the three switches there, written as `false` explicitly, and the owner's apply of them, before it runs.
Images from before this release do not know the settings and ignore them. The release keeps them: it copies the live task
definition and changes the image only.
- **Never by hand.** The release first compares the live settings of every service with the ones its index records. One
  changed by hand stops it with `LIVE_BASELINE_DIFFERS_FROM_INDEX`, before anything has changed. An apply through
  Terraform, as that document describes it, records its change in the index.
- **One ordinary backend release after that apply and before this one.** It is the one to go back to ("Going back to an
  earlier image" below). Between that release and this one, apply nothing else that changes any service's settings, not
  even those of a service that has none of the five. If something was applied, make one more ordinary release first.
  Otherwise there is none to go back to.
- **Right before the run, see all five.** Nobody can look at them once the run has started, and the routes' own answer says
  nothing before it (step 7). In PowerShell, read-only, the names and values of these five and of nothing else:

  ```powershell
  foreach ($service in "identity-api", "ehr-api", "notification-api") {
    $td = aws ecs describe-services --cluster hid-production --services "hid-production-$service" --region eu-west-1 --query "services[0].taskDefinition" --output text
    "$service $td"
    aws ecs describe-task-definition --task-definition $td --region eu-west-1 --output text `
      --query "taskDefinition.containerDefinitions[?name=='$service'] | [0].environment[?name=='CARD_LINKS_ENABLED' || name=='PATIENT_ENTRIES_ENABLED' || name=='PATIENT_ENTRY_FILES_ENABLED'].[name, value]"
  }
  ```

  It has to show `CARD_LINKS_ENABLED` under each of the three, and `PATIENT_ENTRIES_ENABLED` and
  `PATIENT_ENTRY_FILES_ENABLED` under ehr-api too, each with `false`. If one is missing or has another value, do not start
  the release: the new version would serve that part as soon as it is up.

**The steps.** One run of the backend release does steps 1 and 3 to 6: it applies the three files, rolls the services out
together and then the gateway. Nothing else fits in between, and nobody can stop it there for a look: what has to be right
is seen before the run ("Right before the run" above) and after it (step 7).
1. **The database.** 0178, 0179 to 0184 are live. Then 0185, 0186 and 0187 under one declaration. No role bootstrap is
   part of the run, and none is needed for it: the files give the runtime roles the same grants. The next one uses this
   release's `runtime-grants.sql`.
2. **The website, health#442,** one release with all its parts, live before step 7. It cannot go between the database and
   the services, because one run does both. It goes before that run or, since everything arrives switched off, after it.
   It reads the kind `patient_entry` in chat answers, saved conversations and the source viewer, which the website before
   it refuses. Everything else in it stays hidden until its backend answers: adding records, the card pages (`card_shares`
   is `true` in its production settings) and the files. An older website leaves out Activity entries it does not know.
3. **notification-api**, which sends the four card link emails. It arrives with `CARD_LINKS_ENABLED=false`.
4. **ehr-api**: the added records, their files, and what an opened card shows. It arrives with its three settings on
   `false`, so none of it is served yet.
5. **identity-api with `CARD_LINKS_ENABLED=false`.** This is a fixed step. The setting is there before the new image
   starts, and it was seen there before the run ("the settings" above). A version without the setting serves the patient's
   own card routes (`/api/v1/identity/me/card-shares`) at once, they pass through the gateway of before, and the
   receiver's routes do not, so a patient could send a card nobody can open. The Activity entries do not wait for the
   setting.
6. **The gateway**, whose new locations pass `/api/v1/card-share/*` on; the one before answers 404 for them. Its
   configuration changes, so the release rolls it out by itself, after the services, and cannot build it before the owner
   has approved tying `security/gateway-runtime.vex.json` to the new file (the hash in it is the old file's).
7. **The switches are set to `true`,** each through its Terraform input on `dev`, applied by the owner. Nothing is taken
   away. First, once the run has succeeded, see that the new version has the setting on `false`:
   `/api/v1/identity/me/card-shares` answers 404, signed in or not. Only now does this answer say so. Before the run it
   says nothing, because the image from before the release has no such route and answers 404 too. Then there are two
   applies:
   - once health#442 is live: `PATIENT_ENTRIES_ENABLED` on ehr-api, and `CARD_LINKS_ENABLED` on ehr-api and
     notification-api;
   - then, once the new gateway is live: `CARD_LINKS_ENABLED` on identity-api. From then on the card pages show.

   `PATIENT_ENTRY_FILES_ENABLED` stays `false` ("The switches" below). Check the card links from outside:
   `GET /api/v1/card-share/availability` on the patient site answers 204. A 404 there while
   `GET /api/v1/identity/me/card-shares` answers a signed-in patient means that the gateway does not pass the routes on:
   set identity-api's input back to `false`.

The release starts the rollout of every service together, waits for all of them and then rolls out the gateway, so for
some minutes a new version can be live beside an old one. No mix shows anybody a record they may not see. The settings on
`false` also cover those minutes: without them, a new identity-api beside an old notification-api makes links that read
`not_sent` and that nobody can open, and beside an old ehr-api an opened card shows no records.
After a failed release the services go back to their previous task definitions, image and settings, by themselves, while
the three files stay applied: the old images run on this schema, and what the tables hold is kept and simply not shown.

**Going back to an earlier image.** Nothing has to be switched off for the older image: it runs on this schema as it is.
But the release tool goes back to an earlier release only when every service's settings are the ones that release had.
Otherwise it stops with `ROLLBACK_CONFIGURATION_NO_LONGER_COMPATIBLE`, before anything has changed. So:
- **Between the release and step 7** there is nothing to set, as long as no other setting of any service was applied since
  the ordinary release before this one. All five settings are `false`, as they were then. The tool compares the
  whole configuration of every service, not only these five.
- **After an apply of step 7,** a release from before it needs that apply's inputs set back to `false` first, and applied:
  identity-api's `CARD_LINKS_ENABLED` first, then the others. A release from after the apply has the settings already, so
  switching off would only stop the rollback.
- **A release from before the settings were written** cannot be gone back to this way.
- **The website** may not go back to a release without health#442 while the added records are on. Its chat reader refuses
  a source it does not know, so an answer or saved conversation that cites an added record could not be opened. Switch
  `PATIENT_ENTRIES_ENABLED` off first, then roll the website back.
- **While identity-api is an older image,** nothing erases what card links hold: see "Closing links by hand" in "0186"
  below.

**The switches.** All three are read at start, from the service's environment. "Switched on" means that the Terraform
input on `dev` is `true`, "switched off" that it is `false`, both applied by the owner.

| Setting | Service | Without the setting | In production |
|---|---|---|---|
| `PATIENT_ENTRIES_ENABLED` | ehr-api | on | `false` at the release, `true` once the website that reads `patient_entry` is live (step 7). Switched on before that, a chat answer or saved conversation that cites an added record cannot be read, by the patient or by staff. |
| `CARD_LINKS_ENABLED` | identity-api, ehr-api, notification-api | on | `false` on all three at the release. `true` on ehr-api and notification-api once health#442 is live, then on identity-api once the new gateway is live (step 7). Off in the other order, identity-api first. |
| `PATIENT_ENTRY_FILES_ENABLED` | ehr-api | **off** | `false`, at this release and after it. `true` only once all six hold: the written approval for patients' uploads; a live website whose two chat parsers accept `patient_entry_document`; a staff chart that shows that a record has files; a documents bucket whose CORS allows the PUT from the patient host; the clinical lead's yes to how a file's name and text keep it out of the patient's chat; and a website that says, on an opened card and before one is sent, that photos and files are not shown (`docs/INTERFACE_CONTRACT.md` section 60). |

Each takes `true` or `false` and nothing else. With any other value (`FALSE`, `0`, an empty one) the service does not
start; it does not stay on, or off. In production no setting is ever taken away: without them the added records and card
links are on. An image that has to run before 0185 or 0186 (a test environment) needs `PATIENT_ENTRIES_ENABLED` or
`CARD_LINKS_ENABLED` on `false`. The files also need `PATIENT_ENTRIES_ENABLED` on. While that one is off, an opened "Card
and records" link says that the added records could not be shown, not that there are none.

**Before signing: is the database the one this was measured on?** On production, read-only, as any role that may read
the ledger:

```sql
select version, checksum_sha256 from migration.schema_migrations where version >= '0178' order by version;
```

It lists 0178 to 0184 and nothing after, and every hash is the one in the branch's file of that name
(`sha256sum services/ehr-api/database/migrations/01{78,79,80,81,82,83,84}_*.sql`). If a hash differs, or 0178 was not in
the branch when the evidence was written, the checks are run again on the real files and the declaration is written
again: the three files pin the bodies they rely on, `runtime-grants.sql` starts with release 6's and billing's text, so
all four hashes can change.

**Before signing: how large are the two chat index tables?** 0185 and 0187 each check every row of them once more while
they are locked, the only part of the hold that grows with the data:

```sql
select relation.relname, relation.reltuples::bigint as rows_estimated,
       pg_size_pretty(pg_relation_size(relation.oid)) as size_without_vectors
  from pg_class relation
 where relation.oid in ('ehr.patient_evidence_chunks'::regclass, 'ehr.staff_evidence_chunks'::regclass)
 order by relation.relname;
```

Record both answers and the time in the declaration's evidence. (`rows_estimated` -1: never analysed; the size still
says enough.)

**Before signing: what the owner decides or confirms.**
1. **Files.** Signing 0187 adds the tables and turns nothing on. Does it stay so until the DPO has patients' uploads
   approved in writing?
2. **Removing a record** hides it everywhere and keeps it (D7), its files too. Real erasure would be a migration of its
   own.
3. **Emergency access** opens neither the added records nor their files. Is that right?
4. **A second card link to the same address** ends the first one only once its email is accepted. If that email is
   refused, the first link goes on working. Is that right?
5. **For the clinical lead:** the words of the two Activity entries for "Discussed with the patient"
   (`docs/INTERFACE_CONTRACT.md` section 59). And whether the person a card goes to may still see the names of files that
   came with an older version of an imported record: the replaced version itself is left out, but the files are listed
   for the record as a whole, by name and type only.
   And four rules for the patient's own chat about what they add (`docs/INTERFACE_CONTRACT.md` sections 58 and 60):
   - **The words patients use.** The lists of sensitive names were agreed for what clinicians type, with a code beside
     it. A record the patient typed is judged by the same lists, and everyday words for the same care, or the name of a
     clinic, can pass them. The words tried so far go to the clinical lead with this question. Are the lists right for
     these too? If not, a small extra list is added that only the patient's records are read with (title, place, notes, a
     file's name and text), and the shared lists stay as they are.
   - **"Sickle cell disease"** (anaemia, crisis) that the patient adds as a diagnosis is shown, as a clinician's diagnosis
     of it is. "Sickle cell test" and "Genotype AS" stay out, and so does "sickle cell" on a record of any other type, a
     visit to a "Sickle cell clinic" too. Is that right?
   - **"Talk to your doctor about what this result means."** stands under every answer that cites a test or scan the
     patient added, also when the record states no result. A medicine never gets it by its strength alone ("5% gel").
   - **A photo or file** stays out by its own name or by any of the lists' words in the text read from it, so an ordinary
     report with a pregnancy row in a reference range is left out too. Is this the change that #381 asked for? It matters
     only once the files are switched on.
6. **The card's words and emails.** The consent version identity-api stores with each link (`CARD_SHARE_CONSENT_VERSION`)
   is the one of the words the website shows (`card-share-v2`, health#442); legal has read the notice at `/card/privacy`
   as it stands; click and open tracking are off on the SES configuration set and the Brevo account.
7. **The DPO's assessment of the chat's data flows** names the new source: text records the patient adds, in their own
   chat and in the staff chat. The files join the patient's own chat only when their switch is on.
8. **The gateway:** approval to tie `security/gateway-runtime.vex.json` to its new configuration.

**The hold.** Measured on 29 December 2026 on PostgreSQL 16 with fictional data, on 0001-0184 without 0178, with a second
session watching the locks; ten runs each, under a superuser and under a NOSUPERUSER NOBYPASSRLS applier, whose numbers
do not differ. The dry run holds everything from 0185's first lock to its rollback at the end of 0187, in one transaction;
the apply gives each file's locks back before the next file asks for its own.

| Held | Who waits | Dry run, empty index tables | Dry run, 100,000 rows in each | Apply |
|---|---|---|---|---|
| `ehr.patient_evidence_chunks`, `ehr.staff_evidence_chunks`, `identity.patients` | chat searches, sign-ups, profile writes | median 90 ms, longest 102 ms | median 131 ms, longest 185 ms | twice, for 0185 and for 0187 (`identity.patients` for 0186 too); from the first to the last median 92 ms, longest 119 ms (with 100,000 rows median 136 ms, longest 148 ms) |
| `auth.accounts`, the eleven EHR tables of 0186 | sign-in's account updates, every chart read and write of visits, notes, the imported history, reported health information and added records | median 67 ms, longest 73 ms | median 85 ms, longest 123 ms | once, median 38 ms, longest 48 ms |

Each file takes all its locks first, NOWAIT, in one attempt that is made again for about 5 seconds, and holds nothing
while it waits. Then it refuses with its busy refusal (55P03, "... stayed busy for 5 seconds; nothing applied; run the
release again at a quieter time"; 0186 and 0187 say before it which declaration to sign). In the dry run, where the
transaction already holds an earlier file's locks, 0186 and 0187 do not wait at all ("... so it does not wait; nothing
applied; ..."). The dry run tries again by itself; the apply does not. A chart read is enough to stop 0186, so run the
release at a quiet time. Every check of the three files, pins included, is made in the dry run before anything is
applied, so what can still stop the apply half way is a busy table.

**When 0186 or 0187 is refused after 0185 went in.** Running the same release again does not help: its signed declaration
names three files, fewer are pending, and the controller refuses the difference. The refusal says which declaration is
needed. Do this:
1. Check what is applied: the runner's plan lists what is left (0186 and 0187, or 0187 alone), and
   `migration.schema_migrations` has the rows of the others.
2. Settle what the message names (for a busy database, only wait for a quieter time).
3. Have a new declaration signed that names what is left and `runtime-grants.sql`, each with the hash it had: the files
   do not change.
4. Run the release again with that declaration.

What is in may stand alone meanwhile. A release whose migration step fails changes no service, and today's images use
none of the new objects by name. Run no role bootstrap in between:
- This release's stops at the first object that is not there yet (`relation "ehr.patient_entry_documents" does not
  exist`) and changes nothing.
- **An older release's does not stop, and after 0186 it breaks chart reads.** It reports "provisioned and verified", and
  from then on every read of visits, notes, imported history and reported health information fails with 42501, for staff
  and patients. "0186" below ("Runtime grants") says why, how to see it, and how to put it right, also while 0187 is not
  in yet.

**The undo of each.** None has a down migration, and none needs one to be stopped: the tables hold the patients' own
records, files and sharing history and are kept.

| File | Stop it | What stays | Taking the schema back |
|---|---|---|---|
| 0185 | `PATIENT_ENTRIES_ENABLED` to `false` on ehr-api (the files stop with it) | every record, removed ones too; back when it is switched on | only as a new migration the owner signs, the `patient_entry` index rows deleted first |
| 0186 | `CARD_LINKS_ENABLED` to `false` on identity-api, then on ehr-api and notification-api; then close the links by hand every day ("0186" below) | the links and their history; one still in date works again when it is switched on. The two Activity entries for 0180's marks do not depend on it | only as a new migration the owner signs. 0175's undo, should it ever run after 0186, takes its two merge kinds out of 0186's access log and does not put 0138's back |
| 0187 | `PATIENT_ENTRY_FILES_ENABLED` to `false` on ehr-api | every file and its object in the bucket; files still waiting are on the scanner's list again when it is switched on | only as a new migration the owner signs, the `patient_entry_document` index rows deleted first |

Each is switched off through its Terraform input on `dev`. An older image ignores all of them, so none has to be off for
its sake; what the release tool asks for is in "Going back to an earlier image" above.

**Checking the order against PostgreSQL** (a disposable server, never production; what the unit test
`scripts/dry-run-attempts.test.mjs` reads from the texts, shown on databases):
1. Apply 0001 to 0174 with the runner, then each of the three files with `psql --single-transaction -v ON_ERROR_STOP=1 -f`.
   Each stops with its own "must be applied first" and nothing is applied.
2. Apply 0001 to 0177, without release 6 and billing: 0186 and 0187 stop before 0185 is in. Then 0185, 0187 and 0186 apply
   in this order, and a second run of each says "already applied".
3. Apply 0001 to 0184: 0185, 0186 and 0187 apply in number order.
4. Keep a transaction with an update of `identity.patients` open in a second session and apply 0186 on a database that
   has 0185: after about 5 seconds it refuses, naming the declaration that has to be signed.

They are run only inside one transaction each (the runner's, or psql as in 1), never by plain `psql -f`.

## 0185: records patients add themselves (release set, busy, switch-off)

0185 adds `ehr.patient_entries` and the two commands a patient writes it with, and one source kind, `patient_entry`, to
the CHECK both chat chunk tables share. Its header gives the details and the measurements; the routes are in
`docs/INTERFACE_CONTRACT.md` section 58.

- **Release set.** It uses objects of 0001-0108 and 0175, and its marker asks for those ("0001-0108 and 0175 must be
  applied first"); release 6 and billing go before it by number and by the declaration. Every body it relies on was
  measured again for release 8 on 0001-0177 and 0179-0184; 0178 was not in the chain yet, so it is measured once more
  when it is, before the owner signs. One pin changed since 0171: `identity.has_active_consent_grant`, which 0175
  replaced (a record joined to another is read on the kept record's basis). A file before it that replaces that or any
  other pinned body stops it at its precondition ("differs from 0001-0184"), with nothing applied, until the pin is
  measured again.
- **Busy.** The locks come first, in one attempt: ACCESS EXCLUSIVE on `ehr.patient_evidence_chunks` and
  `ehr.staff_evidence_chunks`, SHARE ROW EXCLUSIVE on `identity.patients`, ACCESS SHARE on `audit.events`. An open chat
  search, sign-up or profile write, or an autovacuum of one of the first three, makes it stop after 5 seconds with its
  busy refusal (55P03), nothing applied; at once when the same transaction already holds an earlier file's locks. The
  dry run tries again; the apply does not, so run the release again at a quieter time.
- **Order.** 0185 and ehr-api's image, which arrives with `PATIENT_ENTRIES_ENABLED` on `false`; the website that reads the
  kind `patient_entry` in chat answers and in the source viewer (health#442), before or after them; then the setting to
  `true` ("Before 0185 to 0187", step 7). Without the setting ehr-api has the records on.
- **A patient with very many added records.** The chats read them last and in one statement a read, within the read's 2,000
  rows. Row-level security asks their read policy once a record (for a clinician a few milliseconds each). The limit of
  30 a day keeps this small: 1,000 records take at least 34 days.
- **Switching off:** `PATIENT_ENTRIES_ENABLED` to `false`, through its Terraform input. An older ehr-api image
  ignores the setting; what the release tool asks for before a rollback is in "Going back to an earlier image" above. A
  website rollback to a release without health#442 needs it off. The routes answer a plain 404, the records answer loses
  its three keys, neither chat reads the entries and an opened "Card and records" link answers `patientEntries: null`
  (not read). The value has to be exactly `false`: with any other one but `true` ehr-api does not start. Nothing is
  deleted; switched on again, every active entry is back.
- **Undo.** There is none to run: the entries are the patients' own records and are kept, removed ones included. The
  wider CHECK does not disturb an older image.

## 0186: card links (release set, busy, switch-off)

0186 adds the five `identity.card_share*` tables with their commands, a SELECT-only read policy on eleven EHR record
tables, a trigger on `auth.accounts` and five kinds in the patient's Activity: three for the card links, and two for
0180's marks "discussed with the patient". Its header gives the details and the measurements; the routes, emails,
limits and Activity entries are in `docs/INTERFACE_CONTRACT.md` section 59. The two marks' entries do not depend on
`CARD_LINKS_ENABLED`; an older identity-api leaves them out.

- **Release set.** It uses objects of 0001-0145 and 0185, and its marker asks for those ("0001-0145 and 0185 must be
  applied first"). Every body, CHECK, policy and trigger it relies on was measured again for release 8 on 0001-0177
  and 0179-0185; 0178 was not in the chain yet, so it is measured once more when it is, before the owner signs. One
  changed since 0171: `identity.patient_self_access_log`, which 0175 replaced, so section 5 is 0175's body with this
  file's kinds added. A file before it that replaces that function or another pinned body, or adds or changes a policy
  on one of the eleven tables, stops it at its precondition ("differs from 0001-0185"), with nothing applied, until it
  is measured again. When the access log's body changes once more, section 5 is written again from the new body, never
  applied as it is with a new pin, so that no kind is lost; then every md5 pin of sections 0, 1 and 7 is measured
  again.
- **Runtime grants.** `runtime-grants.sql` carries 0186's block after 0185's. The role bootstrap revokes every runtime
  grant before it applies the file, so any earlier file alone after 0186 drops them, with the EHR runtime's EXECUTE on
  the two functions that the new read policies of the eleven EHR tables call (`ehr.card_share_read_context`, and for
  notes `ehr.note_visit_entered_in_error`).
  - **After 0186, never run the role bootstrap of an older release,** also not after a failed release has brought the old
    images back. It runs its own runtime-roles suite, which knows none of the three files, so it reports "Runtime database
    roles provisioned and verified" while every read of visits, notes, imported history and reported health information
    fails with 42501 ("permission denied for function card_share_read_context"), for staff and patients, with the old
    images and the new ones. The added records and the card links fail too.
  - **To check,** use this release's own: `bootstrap-database-roles.mjs --verify-only` fails and names the first grant
    that is missing ("patient entries: hid_ehr_runtime lacks SELECT on ehr.patient_entries ...").
  - **To repair,** run this release's bootstrap. While 0187 is not in yet it refuses, so put 0185's and 0186's own blocks
    back by hand, as the role that owns the tables, and check again as above:

    ```sh
    sed -n '/^-- Records patients add themselves (0185)/,/^-- Photos and files on the records patients add (0187)/p' \
      services/ehr-api/database/runtime-grants.sql | psql -X --single-transaction -v ON_ERROR_STOP=1 -f -
    ```

    All of it was run on 29 December 2026 on databases with 0001 to 0187 and with 0185 and 0186 alone.
- **Busy.** The locks come first, in one attempt: SHARE ROW EXCLUSIVE on `auth.accounts` and `identity.patients`,
  ACCESS EXCLUSIVE on the eleven EHR tables (visits, notes and their revisions, the imported history, the reported
  health information, the entries), ACCESS SHARE on `audit.events` and `notification.inbox_items`. An open chart read
  or write, a sign-in, sign-up or profile write, or an autovacuum of one of them, makes it stop after 5 seconds with
  its busy refusal (55P03), nothing applied; at once when the same transaction already holds an earlier file's locks.
  The dry run tries again; the apply does not, so run the release at a quiet time. Once it has the locks it holds them
  for well under a second ("Before 0185 to 0187", the hold).
- **Order.** 0185, then 0186, then notification-api, ehr-api and identity-api, all three with `CARD_LINKS_ENABLED=false`,
  then the gateway. Then the setting goes to `true`: on ehr-api and notification-api first, on identity-api last ("Before
  0185 to 0187", step 7). The website's card pages show only once identity-api serves the routes. Without the setting a
  service has card links on.
- **What wrong codes do.** The tries are counted on the link, over all its codes: 15 since it was last opened lock it for
  an hour and tell the patient, 15 more end it. A new code does not start the count again.
- **What the audit keeps of codes.** Every wrong code is a row (`identity.card-share.open.refused`, reason `wrong_code`).
  A code typed where the link has none that can be used is at most one row per link and hour (reason `no_live_code` or
  `code_expired`), so the number of rows does not say how often it was tried. `identity.card_shares.no_code_logged_at`
  is the time of that link's last such row. Every request for a code that a limit refuses is a row each time
  (`identity.card-share.code.issue`, denied, with the limit as its reason), and so is every read of an opened card's
  records (`ehr.card-share.records.read`). None of these rows is read for a page of the patient's Activity.
- **The patient's email about a new link** waits 30 seconds (`identity.card_share_patient_emails.next_attempt_at`), so a
  row that is `pending` for a minute or two after a link was made is normal.
- **An opened card answers 500** and ehr-api logs `event=card_share_right_missing code=42501`: a grant is missing.
  `--verify-only` names it ("Runtime grants" above). "This card is no longer shared" (410) is never the sign of it.
- **What is kept of an address.** The address and the private label go when the link ends. The masked address, the
  address's keyed hash and the keyed hash of the request go 12 months later, or at once when the login is deleted. "Stop
  these emails" works after that too: the link in the email carries half of the keyed hash itself, and that half is all
  that `identity.card_share_address_blocks` keeps. Every one of these hashes is made with identity-api's
  `OTP_HMAC_KEY_B64`, so nobody can find an address from the database alone. If that key is ever replaced, every
  earlier link, code and stop is lost: a stopped address could get card emails again. The address and the label are
  encrypted with the NIN encryption key (`NIN_ENCRYPTION_KEY_B64`): with a new one, no codes go out for links that are
  still live. `docs/SECRET_ROTATION_AND_BASELINE_READINESS.md`, "The OTP HMAC key, the NIN encryption key and card links
  (0186)", says what to check before either key is replaced.
- **What is kept of a network.** The codes and the views of a link hold a keyed hash of the receiver's network for 30
  days. `audit.events` holds no address and no browser for `/api/v1/card-share/*`: identity-api and ehr-api leave both
  empty. The gateway's access log has both, for every request. Its error log has the address and the whole request line,
  without the browser, for a request that it refused or could not pass on. Both are kept as long as application logs are
  (`docs/INTERFACE_CONTRACT.md` section 59).
- **Switching off:** `CARD_LINKS_ENABLED` to `false` on identity-api, then on ehr-api and notification-api, through the
  Terraform inputs. Older images ignore the setting; what the release tool asks for before a rollback is in "Going back
  to an earlier image" above. Every route answers a plain 404 at once, no link can be opened and nothing is sent; the
  links and their history stay, and a link still in date works again when switched on. Nothing is erased by
  itself any more: the next point.
- **Closing links by hand.** identity-api closes the links whose time is up, about every minute, and that is what erases
  the address and the private label. It does not do so while its `CARD_LINKS_ENABLED` is `false`, nor while it is an image
  from before 0186. Then this is run once a day, with `psql`, as the role that owns the tables:

  ```sql
  begin;
  select set_config('app.actor_subject', 'system:auth', true), set_config('app.correlation_id', '<ticket reference>', true);
  select identity.close_expired_card_shares(200);
  commit;
  select count(*) as live from identity.card_shares where ended_at is null;
  ```

  The ticket reference has the form given in the next point. The answer counts what was done: `closed` (links),
  `viewsEnded`, `codesEnded`, `networksErased` and `anonymised`. One call closes at most 200 links and anonymises at most
  200, so while `closed` or `anonymised` is 200 it is run again at once. Run it every day until it closes none and `live`
  is 0. A link lives 7 days at most, so that is about a week after the last one was sent. The same statement erases the
  keyed network hashes after 30 days and the masked addresses 12 months after a link ended. So if card links stay off, go
  on daily until 30 days after they were switched off, and then once a month until every link is anonymised (`select
  count(*) from identity.card_shares where anonymised_at is null` is 0). In the monthly runs `closed` is always 0, so
  `anonymised` is the one to watch, and a masked address goes at the first run after its 12 months. Once identity-api runs
  again with the setting on `true`, it does all of this itself.
- **Someone asks for card emails again** after "Stop these emails". Take the request only from the stopped mailbox
  itself and answer it there, since the stop belongs to whoever reads that mailbox. Ask for the reference (XXXX-XXXX)
  of any card email they still have, and never put the address in a ticket. Then, as the role that owns the tables,
  see that the reference's masked address fits the mailbox that asks, and only then remove the stop. The ticket reference
  has 8 to 128 characters: letters, digits, `.`, `_`, `:` and `-`, a letter or digit first (`HID-0258`; not `#258`). With
  another one the audit row is refused (`events_correlation_id_check`) and nothing is removed:

  ```sql
  begin;
  select set_config('app.actor_subject', 'system:auth', true), set_config('app.correlation_id', '<ticket reference>', true);
  select recipient_hint from identity.card_shares where reference = 'K7P2-QX9M';
  select identity.remove_card_share_address_block('K7P2-QX9M');
  commit; -- or rollback when the masked address does not fit
  ```

  `removed`: new links reach the address again; the ones the stop ended stay ended. `not_blocked`: nothing was stopped.
  `unknown`: no such reference, or that link's data is already erased (12 months after it ended, or when its sender's
  login was deleted); ask for another one. A stop pressed in an old email works although its link is erased, so it can
  happen that no reference they have is left: then the stop stays, and they can have cards sent to another address.
  The audit row names the link and the block, not the address.
- **Undo.** There is none to run: the read policies are false outside a card view, which no older image opens, and the
  tables hold the patients' own sharing history. Dropping them would be a new migration the owner signs.
  If the owner ever signs 0175's undo after 0186, its step that puts 0138's access log back is not run as 0175's header
  says it: that would take the card links' and the marks' entries away. 0175's two merge kinds are taken out of 0186's
  body instead.

## 0187: photos and files on the records patients add (release set, busy, switch-off)

0187 adds the files' three tables and their view, the two commands a patient uploads with, the scanner's three, and one
source kind, `patient_entry_document`, to the CHECK both chat chunk tables share. Its header gives the details and the
measurements; the routes are in `docs/INTERFACE_CONTRACT.md` section 60.

- **Release set.** It uses objects of 0001-0108 and 0185, nothing of 0186, and its marker asks for those ("0001-0108
  and 0185 must be applied first"). Every body it relies on was measured again for release 8 on 0001-0177 and
  0179-0186; 0178 was not in the chain yet, so it is measured once more when it is, before the owner signs. One pin
  changed since 0171, the same as 0185's: `identity.has_active_consent_grant`, which 0175 replaced. A file before it
  that replaces a pinned body, or adds a source kind to the chunk tables' CHECK, stops it at its preconditions, with
  nothing applied, until the pin is measured again.
- **Busy.** The locks come first, in one attempt: ACCESS EXCLUSIVE on `ehr.patient_evidence_chunks` and
  `ehr.staff_evidence_chunks`, SHARE ROW EXCLUSIVE on `identity.patients` and `ehr.patient_entries`, ACCESS SHARE on
  `audit.events`, `ehr.patient_attachment_extractions`, `auth.roles` and `auth.role_permissions`. An open chat search,
  sign-up or profile write, a record being added, or an autovacuum of one of the first four, makes it stop after 5
  seconds with its busy refusal (55P03), nothing applied; at once when the same transaction already holds an earlier
  file's locks (0185's, applied in the same dry run). The dry run tries again; the apply does not, so run the release
  again at a quieter time.
- **Order.** 0185, 0187, then the website whose two chat parsers accept the kind `patient_entry_document` and whose staff
  chart shows that a record has files (on 29 December 2026 health#442 does both, at 55505980, and the website's main
  neither), then `PATIENT_ENTRY_FILES_ENABLED=true` on ehr-api, and only once all six conditions of "Before 0185 to 0187"
  ("The switches") hold. Production has the setting on `false`, and without one the files are off too, so the ehr-api
  image itself may ship before all of this, and before 0187.
  The documents bucket's CORS has to allow the PUT from the patient host before the first upload.
- **Role bootstrap.** Run it with this release's `runtime-grants.sql`. A file without 0187's block takes the runtime's
  grants on the files away. Only this release's own check notices that: `bootstrap-database-roles.mjs --verify-only` fails
  and names the block ("patient files: hid_ehr_runtime lacks SELECT on ehr.patient_entry_documents ..."). An older
  release's bootstrap does not know 0187 and reports "provisioned and verified". Then run the bootstrap again with the
  right file.
- **Files that do not confirm.** A patient's confirm answers 409 `PATIENT_DOCUMENT_UPLOAD_INCOMPLETE` when storage has
  no object for it, and when storage refuses ehr-api the read, because S3 can answer 403 for a missing object. No 5xx is
  logged then. ehr-api logs `Patient file not read in storage at the confirm` with `storageAnswer` `absent` or `refused`.
  Where ehr-api may list the bucket, `refused` is a permission fault. Where it may not, single ones are uploads that did
  not arrive; a run of them with no file confirmed in between means that ehr-api cannot read the bucket: check its
  object read and key permissions, not the patients' phones.
- **Switching off:** `PATIENT_ENTRY_FILES_ENABLED` to `false`, through its Terraform input. An older ehr-api
  image ignores the setting; what the release tool asks for before a rollback is in "Going back to an earlier image"
  above. The three routes answer
  a plain 404, the records carry no files and no `patientEntryFiles`, the chat reads none, and scan results for these
  files are answered as for an unknown key. Any value but `true` and `false` stops ehr-api from starting. Nothing is
  deleted; switched on again, every file is back and the scanner's
  work list offers the ones still waiting. `PATIENT_ENTRIES_ENABLED` on `false` switches the files off as well.
- **Undo.** There is none to run: the files are the patients' own and are kept, a removed record's included, and so are
  the objects in the bucket. The wider CHECK and the new objects do not disturb an older image.

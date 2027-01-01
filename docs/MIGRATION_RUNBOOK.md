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

0166 runs only inside one transaction (the runner's, or psql with `--single-transaction` and `ON_ERROR_STOP`); run by
plain `psql -f` it refuses before any lock. Its undo, by hand and owner-signed, is in its header as exact SQL, run as
the tables' owner: only before any name-only row is saved, and only while 0166 is the newest applied file that needs it
(with 0169 applied, 0169's undo comes first). After the undo, 0166's two lines leave `runtime-grants.sql` before the next
role bootstrap, which otherwise fails (42883).

## 0169: several tests in one lab request (release set, switch-off, undo)

0169 (ORD-6) adds `request_group_id` to `ehr.lab_requests` and `lab.work_items` (catalog only), a guard that keeps a
lab request's group fixed, and a new `lab.validate_work_item()` that copies the group from the EHR row into Lab's own
work item. Its header gives the details and the measurements.

- **Release set.** 0169 goes after 0166's own release, never in 0165's release, and only with files of 0165-0169
  (0166 and 0168 each go alone). It never rides with another lane's files (0170-0177 among them) or with 0178-0180.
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
  ORD-8 (0180) calls `LabRequestsService.createInTransaction`, which enforces none of the group route's body checks
  (1-20 tests, both codes or neither, name-only tests only while `LAB_REQUEST_NAME_ONLY_ENABLED` is on, the repeat
  rule), and whose partial-replay refusal catches a key reused with more tests than the stored group but not with
  fewer: 0180 applies the checks itself, with `repeatedTests` rather than per-code or per-name unique indexes, and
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
`runtime-grants.sql` (`9330de9c…`: 0172's file `ef797dfd…` followed by the blocks of 0173, 0174 and 0175), and only
until 0179 is applied: from then on it is an older release's file too ("0179" to "0182", below).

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

## Before 0178: how many campaign places step C will add

0178 lets an outreach group's volunteers join its campaigns by themselves. Its step C changes live
data once: volunteers who accepted before it join their groups' campaigns that are not closed and have not ended.

- **The count comes from the release's own dry run,** which prints it and rolls back: `0178: step C added N campaign
  places, for ...`. The apply prints it again. Its rows stay findable: `audit.events` with correlation
  `0178-outreach-volunteers-join-campaigns`.
- **To know it earlier,** run this, which reads only, as a login that is a superuser or has BYPASSRLS. The outreach
  tables force row-level security, so for any other login, the tables' owner too, it stops with an error instead of
  answering a wrong 0:

```sql
set default_transaction_read_only = on;
set row_security = off;
select count(*) as places_step_c_would_add, count(distinct membership.id) as volunteers,
       count(distinct campaign.id) as campaigns, count(distinct campaign.facility_id) as groups
  from identity.outreach_organisations organisation
  join outreach.campaigns campaign on campaign.facility_id = organisation.facility_id
  join identity.staff_facility_memberships membership on membership.facility_id = campaign.facility_id
  join identity.staff staff on staff.id = membership.staff_id and staff.account_id = membership.account_id
  join auth.accounts account on account.id = membership.account_id
 where organisation.status = 'active'
   and campaign.status <> 'closed'
   and (campaign.ends_at is null or campaign.ends_at > clock_timestamp())
   and membership.active and membership.migration_hold_reason is null
   and staff.active and account.status = 'active'
   and exists (select 1 from auth.account_roles assignment
                where assignment.membership_id = membership.id and assignment.scope_type = 'facility'
                  and assignment.role_code = 'outreach_volunteer' and assignment.revoked_at is null)
   and not exists (select 1 from outreach.campaign_members existing
                    where existing.campaign_id = campaign.id and existing.membership_id = membership.id);
```

- **How many open campaigns each group has** says how much more its volunteers will see. With about 5 nobody notices;
  with about 20, ask the organiser to close the old ones first. Under the same two `set` lines:

```sql
select campaign.facility_id, count(*) as open_campaigns
  from identity.outreach_organisations organisation
  join outreach.campaigns campaign on campaign.facility_id = organisation.facility_id
 where organisation.status = 'active' and campaign.status <> 'closed'
   and (campaign.ends_at is null or campaign.ends_at > clock_timestamp())
 group by campaign.facility_id order by open_campaigns desc;
```

- **Somebody taken out of a campaign directly in the database** before 0178 is in it again after step C, which knows
  only who is missing. To keep somebody out, end their access to the group (0179).
- **Busy.** 0178 needs a moment with no invitation being accepted, no campaign being changed, nobody being registered in
  one and no campaign member or event being written. After 5 seconds it stops with its busy refusal (55P03), nothing
  applied; run the release again. While it applies, registrations in a campaign wait for it.
- **Renumbering** changes the file's sha256 but not the md5 of `identity.attach_outreach_volunteer`
  (`2ec1c1aea85c86c3d56e29e90248ebde`), which a later migration that replaces that function should check: the function's
  body names no migration number.
- **`runtime-grants.sql` does not change:** 0178's functions are the owner's alone. No service changes, and today's
  images work before and after it.
- **Undo** (a migration, only if the owner signs it): 0178's header. The places already added stay.

## 0179: an organiser ends a volunteer's access

0179 needs 0178. It adds one command and replaces one of 0178's functions, `identity.attach_outreach_volunteer`, the one
for accepting an invitation. It checks the md5 of that one and of the trigger's, which it relies on
(`outreach.join_volunteers_to_new_campaign`, `629ef96aca6eec3d03d340d017ae92ac` in 0178), and stops if either differs. It
reads and writes no row and takes no table lock.

- **Order: 0179, then the role bootstrap with this release's `runtime-grants.sql`, then identity-api.** The grants file
  names 0179's command, so a bootstrap with it fails while 0179 is pending, and the grants stay as they were.
  identity-api first would answer 503 `OUTREACH_TEAM_UNAVAILABLE` on the new route only.
- Today's services work on the new schema. The website's "remove" button needs identity-api first.
- The new identity-api answers 401 `OUTREACH_MEMBERSHIP_ENDED`, no longer 403, to the Outreach requests of somebody whose
  access to that group was ended, so that what waits on their phone is kept (INTERFACE_CONTRACT.md §40). Somebody who
  still has a place of work but none that opens `outreach.` (a doctor, a nurse, somebody whose only other group is
  suspended) gets 401 `AUTHENTICATION_REQUIRED`, as before. Today's Outreach pages and outreach-api already handle both:
  they act on the status, not on the code. A save under way in the moment of the removal can be answered 403 or 404, and
  the phone marks that one entry as refused.
- **identity-api rolled back after somebody was removed:** the person stays out, but the older image answers their phone 403
  again, so what waits there is marked refused, and somebody with no other place of work cannot accept a new invitation
  signed in until the newer image is back.
- **Undo** (a migration, only if the owner signs it): 0179's header. People already removed stay removed. The grants file
  and identity-api go back too, to those of the release before 0179: this release's `runtime-grants.sql` names the
  command the undo drops, so a role bootstrap with it fails, and this release's identity-api answers 503
  `OUTREACH_TEAM_UNAVAILABLE` on the remove route without it.

## 0180: correcting the age of an outreach registration

0180 needs 0179. It adds one table, `outreach.registration_age_corrections`, and replaces one function,
`outreach.validate_registration_case_write`, whose md5 it checks first (`284b1cf8a649f7f782ba60c5c086c55d`, 0116's). It
changes no row and writes no audit row.

- **Order: 0180, then the role bootstrap with this release's `runtime-grants.sql`, then outreach-api.** The grants file
  names 0180's table, so a bootstrap with it fails while 0180 is pending, and the grants stay as they were. outreach-api
  first would answer 500 on the new route only.
- Today's services and website work on the new schema. The website's button needs outreach-api first.
- **Lock:** `outreach.registration_cases` in SHARE ROW EXCLUSIVE, tried for 5 seconds without queueing. While the file
  runs, reading goes on and saving a registration waits.
- **It corrects no age by itself.** Ages that were saved wrong stay until somebody who knows the right one enters it.
- **Undo** (a migration, only if the owner signs it): 0180's header. The corrected ages and their record stay.

## 0181: a Health ID for a person under 18 at an outreach

0181 needs 0180. It adds one table, `identity.outreach_health_id_ages`, four functions and two triggers, and replaces
three functions whose md5 it checks first: `outreach.validate_registration_age_correction`
(`14a8b7297b19964d1561019314693096`, 0180's), `identity.outreach_registration_health_ids_for`
(`e7df2fbf1f685847e7263c307f71dbd1`, 0121's) and `identity.outreach_health_id_counts`
(`6286747f6d5ddefe8724d0620b446d4e`, 0120's). It changes no row and writes no audit row.

- **Order: 0181, the role bootstrap with this release's `runtime-grants.sql`, outreach-api, identity-api, the website.**
  The grants file names 0181's functions, so a bootstrap with it fails while 0181 is pending. **outreach-api goes before
  identity-api** (or with it): the outreach-api of the release before takes an answer without a claim code for a broken
  one, so for a person under 18 the Health ID would be made and the page would show an error. A second try then shows
  the Health ID.
- identity-api before 0181 answers 500 for a person under 18 and works as before for everybody else.
- **After 0181, a role bootstrap with an older `runtime-grants.sql` takes the two new grants away.** Making a Health ID
  for a person under 18 then answers an error until this release's file has been run again.
- Today's services and website work on the new schema. Until the first Health ID for a person under 18, the one
  difference they see: an age can be corrected to under 18 when a Health ID was made without an email.
- **Lock:** `identity.outreach_registration_health_ids`, `outreach.registration_redactions` and
  `outreach.registration_age_corrections` in SHARE ROW EXCLUSIVE, tried for 5 seconds without queueing. While the file
  runs, reading goes on, and making a Health ID at an outreach, correcting an age and removing details wait.
- **It makes no Health ID by itself.** Children already registered get one when somebody asks for it on their record.
- **Undo:** put back identity-api alone (the one before refuses everyone under 18), with a new release in which only
  identity-api is changed. **Keep this release's outreach-api** once a person under 18 has a Health ID: the one before
  reads such a Health ID as made by email, and the page and the slip then tell the family to use an email nobody gave.
  The rollback workflow puts every service back, so don't use it for this. Then, if the owner signs it, take away the one
  grant 0181's header names. Keep the rest: the Health IDs already made need it.

## 0182: registration

**The order is 0182, then identity-api.** The new identity-api needs both functions that 0182 grants to
`hid_identity_runtime`: `identity.registration_candidates(text, text, date)` and `identity.search_again_without_nin(uuid)`.
0182 gives both rights itself: the automatic release runs no role bootstrap, and needs none.

- **While the older identity-api runs** (after 0182 and before the new one is out, or after a rollback), "new patient" on
  some registrations without a NIN answers 412 ("This registration has changed. Reload it and try again."), and goes on
  answering that until the new identity-api runs. No patient is made. **Staff wait, link the registration to a patient
  listed for it, or reject it. They don't register the person again.** Linking and rejecting work as before.
- **Lock:** `identity.registration_case_candidates` in ACCESS EXCLUSIVE, tried for 5 seconds without queueing, then held for
  a few milliseconds. When it stays busy, nothing is applied and the release is run again at a quieter time.
- **Undo** (a migration, only if the owner signs it): 0182's header. identity-api goes back first, to the one before this
  release: the new one doesn't work without the two functions.
- **After 0182 is applied, never run the role bootstrap of an older release,** also not after a failed release has brought
  the old images back. It takes EXECUTE on the two functions away and still says "verified", because its own suite does
  not know them. Use this release's `runtime-grants.sql` (`d9d755e7…`) or a later one.
- **To check or repair,** use this release's own: `bootstrap-database-roles.mjs --verify-only` fails and names the first
  function whose grant is missing, and the bootstrap itself puts both back.
- **Finish 0182 before any role bootstrap with this file.** Its block names the two functions, so it fails while 0182 is
  pending (`function identity.registration_candidates(text, text, date) does not exist`), and the grants stay as they were.
- 0182's block stands in the middle of the file, among the other registration grants. The sizes given above ("the first …
  bytes of this `runtime-grants.sql`") are those of the files before 0182. For a stop at one of those older numbers, take
  the file from the release named there.

## Before 0183: the counter default for a standalone pharmacy or laboratory (pre-sign count, release, undo)

0183 (billing gap 2A of #375; the owner's answer 3 of 4 December 2026, #258 7425928204) changes what a facility with
no payment settings row answers: `wherePaid` is `counter` where the facility's organisation is recorded as a pharmacy
or a laboratory and not as a hospital or clinic (0126's kinds, as the sign-in gate reads them), and `cashier`
everywhere else, as before. So at such a facility a pharmacist or lab scientist records the payment (no more 403
`PAYMENT_AT_CASHIER_ONLY`), and Payment setup preloads "counter". A saved row always wins. It was
booked as 0186 (#258, 7426134847); in the one billing release 0186-0189 became 0183-0186, in the same order, after
the live 0182. Until it ships the numbers can still move. Renumbering changes its sha256 only:
no body names a number; the suite's `\ir` path and the expected messages move with it.

**Before signing (the pre-sign count).** Billing is on at every real facility (the server flag, 2 December 2026), so
the change binds at once at each standalone pharmacy and laboratory that has not saved its settings. Count them, and
the members there who hold only pharmacist or lab roles (they can take money after 0183). The QA tenant counts as a
real facility; the sealed demo is left out. Run on production as the migration role (the owner of schema
`commercial`): the settings table's forced row security shows its owner one facility at a time, so the block sets
the facility for each, inside a transaction that is rolled back:

```sql
begin;
do $count0183$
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
  raise notice '0183 pre-sign count: % standalone pharmacies and laboratories with no settings row (they change to the counter; % active members there hold only pharmacist or lab roles), % with a saved row (unchanged)',
    changing, counter_members, keeping;
end
$count0183$;
rollback;
```

Record the time and the three numbers in the schema declaration's evidence. The members it counts include some who cannot
sign in there now (a disabled login, a staff record not verified), so the number is the most it can be. A facility that
wants the cashier saves
"Cashier" in Payment setup (before or after 0183); 0183 never writes a row, because a settings row switches 0162's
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
- `runtime-grants.sql` has no 0183 block: no grant changes (`commercial.payment_record` keeps the EHR and schema test
  runtimes' EXECUTE; the new helper is its owner's alone). If the release stops before 0185, a role bootstrap
  uses the file of the release before (`d9d755e7…`): this release's file works only once 0185 is applied.
- No image rides with it: ehr-api, pharmacy-api and the website call the same functions with the same shapes.
- One other booked file also replaces `commercial.payment_record`: ADT-1's admission charges (the inpatient sprint's;
  not released, no number yet), which restates the whole body with the old
  `'cashier'` default, pinned at an earlier BILL-1 body. Whichever ships second re-reads the other and re-pins. If
  ADT-1 ships first, 0183 stops at its precondition d (nothing applied) and its replacement text and pins are checked
  against ADT-1's body; if 0183 ships first, ADT-1's body keeps 0183's `default_where_paid` line.

**Undo**, owner-signed and by hand: the exact SQL is in the file's header (a lock step and one block: each body put
back by the inverse replacement, md5-checked against 0158's and 0160's, and the helper dropped). It writes no row: a
facility that saved its settings since keeps them. The ledger row stays unless 0183 is to be applied again.
`services/ehr-api/database/tests/billing-counter-default.integration.sql` runs that undo word for word, and
`dry-run-attempts.test.mjs` checks that it is the header's.

## Before 0184: Lab staff create bills (the pre-sign count, the hold, the acceptance, the undo)

0184 (Billing 2b; owner answer 5 of 4 December 2026, "Yes", hid-system#258 7425928204; Ola's sizing 7416009646 and
7426134847) gives the lab role `billing.bill.create`: one role row and its audit row, nothing else. It was booked as
0187 (coordinator, 7 December 2026, 7480712086) and ships after 0183 (the counter default), in the same release. The
number is in its messages, its audit row and its count's setting, so it is fixed before the owner signs (the header's
RENUMBERING list).

**What lab staff can do from the next request.** Make a bill at their own facility (`POST /commercial/bills`: a
waiting-list entry of that facility, or an anonymous walk-in) and add a line of any active priced item to any bill of
their facility that is not void (`POST .../bills/:billId/lines`), exactly as the front desk can. The clinical owner's
call: hospital lab scientists hold the same lab role, which is acceptable clinically; adding any priced item was the
owner's financial call, answered yes. Unchanged: they cannot put a bill on a Health ID (that also needs
`pharmacy.walk-in.create` or `identity.registration.write`), cancel a line, void a bill, waive, defer or run a till
day beyond their own (`billing.shift.own`, which they already hold). Every service image since release I reads the
code at those routes; no image changes, and identity-api admits every lab membership on exactly the sites it did.

**Before signing (the owner's pre-sign count).** On production, before 0184 is applied (after it every lab member
holds the code, and the count is 0), as the migration login (the owner of the eight tables it reads and of the two
sealed-tenant helpers it calls, `identity.sealed_demo_facility` and `identity.sealed_qa_facility`, which only their
owner and two runtime roles may execute; none of the eight has row-level security), run this read-only count, the same
query as 0184's own count. Record the time and the four numbers in the schema declaration's evidence; 0184 prints
the same numbers at apply ("0184 count: ..."). It counts by 0136's "active" rule (`identity.has_active_membership`'s and `auth.membership_has_permission`'s), so it is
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

**Grants.** None change with 0184, and no role bootstrap is part of the release. If the release stops before 0185, a
role bootstrap uses the file of the release before (`d9d755e7…`): this release's file works only once 0185 is applied.

**The hold.** From its lock step to commit 0184 holds `auth.role_permissions` at SHARE ROW EXCLUSIVE (other writers of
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

**The undo** (owner-signed, one transaction, not in the ledger; 0184's header gives it): under the same locks, take the
one row (lab, `billing.bill.create`) out of `auth.role_permissions` again, with one audit row as the system actor
(`auth.role-permission.remove`, correlation `undo-0184-lab-bill-create`). Lab members lose the code from their next
request; bills and lines they made stay. The ledger row and 0184's audit row stay. The header describes this undo in
words only, and 0184 refuses to run again after it, because its audit row is there; to give the code back, write the
role row by hand, owner-signed, with its own audit row. 0184 does not have to be undone when 0186, 0185 or 0183 is.

## Before 0185: who pays a bill (pre-sign count, release, undo)

0185 (Billing 2c, the payer; the owner's answer 1 of 4 December 2026, hid-system#258 7425928204, on Ola's re-sizing
7426134847, item 4) lets a bill name its payer: the patient (every bill today, and the default), the referring facility
(the ordering facility of the route that sent the bill's lab test here, from 0186 on, when referred tests are billed) or
one of the facility's own HMOs (Payment setup's list) with the member's reference. It is one `ALTER TABLE` on
`commercial.bills` (four columns, a CHECK and two foreign keys), the payer command `commercial.bill_payer_set` (`POST
/commercial/bills/:billId/payer`, for `billing.bill.create`) and its owner-only helper, and `commercial.bill_json` and
`commercial.bill_create` recreated from 0159's bodies with one insertion each, so every bill answer and the receipt name
the payer and a bill can be made with one. It was booked as 0188 (#258, 7426134847; coordinator's go, 7480712086) and
ships after 0183 and 0184, with 0186. Renumbering changes its sha256 only (no body names a number); the header's
RENUMBERING list names every place.

**0184 first.** 0184 pins `commercial.bill_create` at 0159's body and refuses any other function that names
`billing.bill.create`; 0185 replaces `bill_create` and adds the payer command, which names that code. So 0184 must be
applied before 0185 (as the numbers say): run after it, 0184 refuses at its precondition c, nothing applied. 0184's
suite runs 0184 as written on the state before it, so on a build with 0185 it first puts 0185's two bodies back as 0159
made them and drops 0185's two functions (0185's own fragments, which `dry-run-attempts.test.mjs` compares with the
file's); the columns stay. This branch's build is 0183, 0184 and 0185 together, so CI runs that suite there.

**What changes for staff.** Nothing at once: every bill reads `"payer": { "kind": "patient", ... }`, and nobody can
name another payer until the website offers the choice (the payer route needs ehr-api's new image; an older image
already passes the `payer` of a new bill on to the database). Payments,
receipts (numbers and shape, but for the bill's payer), totals, deferral and the hooks are unchanged. Pay-before
(off until BILL-3 is signed) does not look at the payer in 0185. Ola has ruled on it (#258 7494827894, item 2; for
medicines, her call 4 on hid-system#425, 7 December 2026), and 0186 builds it: a test whose bill the facility that
referred it pays is not held, and a test or a medicine whose bill an HMO pays is held until that HMO's cover is recorded
on its own line; a medicine on a bill the referring facility pays is held as before.

**Before signing (the pre-sign count).** 0185 changes no row, so there is nothing to count but the size of the table
it holds and validates: the hold grows with the number of bills (the CHECK and the two keys are validated by one read
of the table under ACCESS EXCLUSIVE). Run on production, as a login that may use schema `commercial` (the bills' forced
row security hides their rows from a plain count). The estimate can read 0 after the statistics were reset; the size is
always right, so go by the size:

```sql
select stats.n_live_tup as bills_estimate, pg_size_pretty(pg_table_size('commercial.bills')) as bills_size
  from pg_stat_user_tables stats
 where stats.relid = 'commercial.bills'::regclass;
```

Record the time, the estimate and the size in the schema declaration's evidence. Measured on throwaway PostgreSQL 16
with 0183 and 0184 applied (fictional data), the whole file took 29-34 ms with no bills and 30-39 ms with 5,000, with
either applier kind; a table many times larger takes longer to validate, and every billing command waits that long.

**The release.**
- Just before it runs, check that no other transaction holds a lock on the bills (a long report, an open
  `psql`): `select activity.pid, activity.application_name, now() - activity.xact_start as open_for, held.mode from
  pg_locks held join pg_stat_activity activity on activity.pid = held.pid where held.relation =
  'commercial.bills'::regclass and held.pid <> pg_backend_pid();` should answer no row. An open transaction that
  has read one bill makes 0185 try every 100 ms for 5 seconds and then refuse with its busy refusal (55P03, "0185:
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
- `runtime-grants.sql` gains 0185's block (EXECUTE on `commercial.bill_payer_set` for the EHR and schema test
  runtimes, both new functions revoked from PUBLIC), which 0185 itself also grants. Sign it with the file. Run a role
  bootstrap with this `runtime-grants.sql` only after 0185 is applied: before it, the grant stops the bootstrap with
  42883 (the function does not exist yet).
- **Order:** 0185, then ehr-api's image with the payer route (before 0185 that image answers 503
  `BILLING_UNAVAILABLE` to the payer route and to a new bill with a payer, and makes no such bill), then the
  website's payer choice. An older ehr-api image works on 0185's schema unchanged (it passes the bill through, with
  `payer`).
- **Going back in ehr-api** (0185 and 0186 alike). An older image answers 404 to the payer route and 503
  `BILLING_UNAVAILABLE` to the five refusals of a new bill that it does not know (`HMO_NOT_FOUND`, `PAYER_NOT_REFERRED`,
  `PAYER_DIFFERS`, `REFERRAL_CLOSED`, `WORK_ITEM_ALREADY_BILLED`), which staff would read as "billing is down"
  (`PAYER_LOCKED` cannot happen there: only the payer route gives it). So first take back the
  website's payer choice and its "Take payment" on a referred test, then the image, and go back to an image that has
  hid-system#478. The database can stay as it is; an undo, if one is needed, comes last (0186's, then 0185's).
- **With other files:** ADT-1's admission charges (the inpatient sprint's; not released,
  no number yet) also changes `commercial.bills` and restates the whole of `commercial.bill_json`. Whichever
  ships second re-reads the other and re-pins: if ADT-1 ships first, 0185 stops at its precondition d (nothing
  applied); if 0185 ships first, ADT-1's `bill_json` must keep 0185's `payer` and its CHECK list `bills_payer_ck`.
  0186 replaces `commercial.bill_create` again, pinned at 0185's body.

**Undo**, owner-signed and by hand, one transaction, as the owner of schema `commercial`: the exact SQL is in the
file's header (the lock step, then one block: the payers copied, each body put back by removing its insertion,
md5-checked against 0159's, the two functions dropped, the four columns dropped with their CHECK and keys, no row
rewritten). It takes ACCESS EXCLUSIVE, NOWAIT, on `commercial.bills`, `identity.facilities` and
`commercial.facility_hmos` (dropping the keys needs it), so it refuses at once (55P03) while any open transaction has
read a bill or a facility, and nobody waits behind it: run it again at a quiet moment.
`services/ehr-api/database/tests/billing-payer.integration.sql` runs that undo word for word, and
`dry-run-attempts.test.mjs` checks that it is the header's. 0186's undo, if 0186 is applied, runs first.
Take 0185's block out of `runtime-grants.sql` in the same change, before the next role bootstrap: with the two
functions dropped its grant stops the bootstrap with 42883 (as for 0169's line). The ledger row stays unless 0185 is
to be applied again.

**The payers after an undo.** The columns go, so the undo first copies every payer that is not the patient to
`commercial.bill_payers_before_undo_0185` (bill, facility, kind, payer facility, HMO, the HMO reference, and when). The
audit rows (`commercial.bill.payer-set`) stay too, but never name the reference. The copy belongs to the owner of schema
`commercial` and nobody else may read it. It holds patients' HMO numbers, so do not leave it longer than needed. After
0185 is applied again, put the payers back as the owner of schema `commercial`, in one transaction (`begin;`, this block,
`commit;`). Do this directly after 0185 is applied again, before the website offers another payer: a payer set back to
the patient in between is replaced by the one in the copy.

```sql
do $payers$
declare
  kept record;
  patient_value uuid;
  back integer := 0;
begin
  for kept in select * from commercial.bill_payers_before_undo_0185 order by facility_id, bill_id loop
    -- The bills and payments show their owner one facility at a time.
    perform set_config('app.facility_id', kept.facility_id::text, true);
    -- A payment under way holds the bill: wait for it, so that the next statement sees it.
    perform 1 from commercial.bills bill where bill.id = kept.bill_id for update;
    if not found then
      raise exception 'payers: % cannot see bill %: run this as the owner of schema commercial; nothing changed', current_user, kept.bill_id;
    end if;
    update commercial.bills bill
       set payer_kind = kept.payer_kind, payer_facility_id = kept.payer_facility_id, payer_hmo_id = kept.payer_hmo_id,
           payer_hmo_reference = kept.payer_hmo_reference, row_version = bill.row_version + 1, updated_at = clock_timestamp()
     where bill.id = kept.bill_id and bill.payer_kind = 'patient'
       and not exists (select 1 from commercial.payments payment
                        where payment.bill_id = bill.id and payment.received_at > kept.copied_at)
    returning bill.patient_id into patient_value;
    if found then
      perform commercial.audit('commercial.bill.payer-set', 'success', 'bill', kept.bill_id::text, patient_value,
        jsonb_build_object('from', 'patient', 'to', kept.payer_kind, 'payerFacilityId', kept.payer_facility_id,
          'hmoId', kept.payer_hmo_id, 'by', 'system'), 'hid-billing');
      delete from commercial.bill_payers_before_undo_0185 copy where copy.bill_id = kept.bill_id;
      back := back + 1;
    end if;
  end loop;
  raise notice 'payers: % put back, % left in the copy', back, (select count(*) from commercial.bill_payers_before_undo_0185);
end
$payers$;
```

It takes each payer that is back out of the copy and writes one audit row for it, by the system. A payment under way on
one of the bills makes it wait, and it holds each bill until `commit;`, so commit at once.
- At its end it says two numbers: `payers: <n> put back, <n> left in the copy`. Do not drop the copy before you have read
  them.
- If it stops with "cannot see bill", nothing changed: the login is not the owner of schema `commercial` itself (a login
  that is only a member of the owner role sees no bill). Run it again as the owner.
- If it stops with 40P01 (deadlock detected), nothing changed: run it again.

What is left in the copy is a bill that took a payment since the undo (its receipt names the patient) or that has
another payer by now; the owner decides about those. To list them:

```sql
select bill_id, facility_id, payer_kind, copied_at from commercial.bill_payers_before_undo_0185 order by facility_id, bill_id;
```

Do not join it with the bills: the owner sees them one facility at a time and would get no rows. The payer of a bill that
took a payment cannot change any more, but the HMO's cover can still be recorded, with the reference from the copy, for
what is still due on the bill (on a bill that is paid in full it is refused: 409 `OVERPAYMENT`).

When nothing in the copy is needed any more, drop it: `drop table commercial.bill_payers_before_undo_0185;`. The undo does
not write over an earlier copy: it stops while the table is there (42P07, "already exists"), nothing changed. To put back
one payer alone, use the payer route while nothing is paid on the bill, with the reference from the copy.

## Before 0186: referred tests (pre-sign count, release, undo)

0186 (Billing 2c, the referred-test functions; the owner's answers 1, 2 and 6 of 4 December 2026, hid-system#258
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
no table, row, grant or code changes, so `runtime-grants.sql` has no 0186 block and no role bootstrap is needed. It was
booked as 0189 (#258, 7426134847; coordinator's go, 7480712086) and ships after 0183, 0184 and 0185. Renumbering changes
its sha256 only (no body names a number); the header's RENUMBERING list names every place.

**0185 first.** 0186 pins `bill_json` and `bill_create` at 0185's bodies and reads 0185's payer. 0185's and 0184's
suites run their files as written on the state before them, so on a build with 0186 they first take 0186 out, as its
header's undo does (0186's own edits, which `dry-run-attempts.test.mjs` compares with the file's).

**What changes for staff.** At a laboratory that uses billing, a test referred to it is billed when it is accepted
(priced by its code, as an own test), and its work item's badge shows; a stat or urgent one on a bill of its own shows
deferred (on a visit's bill it goes ahead by its priority, and the visit's other charges stay due). A test
accepted before 0186 stays "Not billed" until the lab bills it by hand (the work item as the basis) while its referral
is open. Once a referral closes (the route's read window ends, as lab-api's cards stop showing the patient), its bills
show "Referred patient" and the Health ID's last 4; outstanding lists them in the group with no patient. With
pay-before on for lab (after BILL-3 is signed), a routine test whose bill the referring facility pays, or an HMO with
its cover of that test recorded on the test's line (`POST .../payments`, method `hmo`, `billLineId`), is collected
without waiting for money, while its badge still reads the bill `unpaid`; naming an HMO payer with a member reference
alone does not release it, nor does a cover of another line. With pay-before on for pharmacy, a medicine whose bill
an HMO pays is dispensed once that HMO's cover is recorded on the medicine's own line (a cover of a test's line or of
another medicine's does not release it); on a bill the patient or the referring facility pays it is held as before.

**What to tell the laboratories.**
- Name who pays before the first payment. A referred test of a patient who also has a visit at the laboratory that day
  joins the visit's bill. Once anything is paid on that bill (the check-in charge, say), the referring facility cannot
  be named as its payer, the patient is shown as owing the test, and only an HMO's cover can still be recorded.
- When the laboratory cannot do a referred test, or reported it for the wrong patient, the charge stays due, later on a
  bill that says "Referred patient". When the test is sent again there is a second charge, except in the case below. Note
  the bill number and ask an administrator or a billing officer to take the first charge off (`POST
  .../lines/:lineId/cancel`); nobody else can, and nothing tells them.
- A test that is sent again because the sample was lost or could not be used is the same test, and must not cost a second
  time. From 0187 on, when the laboratory rejected the sample or withdrew the result, the first charge becomes the
  charge of the test that is sent again and there is no second one: take nothing off, and give no money back for the
  rejected one. Only when two charges are there (the test was sent again before the rejection was written down, the
  sample was lost and never rejected, or a second request was cancelled and a third one sent) have one of them taken off.
- The payer stays when the last test it referred is taken off a bill that has other lines. A billing officer, the front
  desk, a cashier, a pharmacist or the lab can then set it back to the patient while nothing is paid; an administrator
  cannot. Whether this should happen by itself is an open question for the owner.
- When a bill was voided, its test can be billed again, with another payer, while its referral is open. After the
  referral has closed, do not void the bill to change its payer: the test cannot be billed again.
- Do not type a patient's name in a line's note, a transfer's reference or a paper receipt number: that text stays
  readable after the referral closes.

**Before signing (the pre-sign count).** 0186 changes no row; the count is of what its first days touch: the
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

Record the time and both counts in the schema declaration's evidence. Measured on throwaway PostgreSQL 16 with 0183,
0184 and 0185 applied (fictional data), the whole file took 30-41 ms with either applier kind; no table is rewritten
or validated, so it does not grow with the data. Outstanding (R6) at a facility with 5,000 open lab bills of closed
referrals took 243-283 ms with a superuser owner and 371-390 ms with an owner like production's, the same from the
first call to the seventh on one connection; with 14,000, 699-763 ms. The answer is large there: the bills with no
patient come in one group, whole, on the page where the oldest of them puts it (not always page 1), 1.3 MB for 4,643
bills (0.7 MB before the payer was added), so a page should not show the whole group at once.

**Which laboratories start billing referred tests in the first minute.** That needs saved payment settings and a price
for the test's code. This block only reads. Its answer names facilities, so it goes to the owner and stays with the
owner: never on GitHub, and not in the schema declaration. Run it on production as the owner of schema `commercial`:

```sql
begin transaction read only;
do $labs$
declare
  place record; tests integer; priced integer; open_now integer; saved text; gate boolean;
begin
  for place in
    select facility.id, facility.code from identity.facilities facility
     where facility.active and not coalesce(identity.sealed_demo_facility(facility.id), false)
       and exists (select 1 from ehr.order_routes route
                    where route.receiving_facility_id = facility.id and route.kind = 'lab_request'
                      and route.lab_work_item_id is not null)
     order by facility.code
  loop
    -- The settings and price tables show their owner one facility at a time.
    perform set_config('app.facility_id', place.id::text, true);
    saved := null; gate := null;
    select settings.where_paid, settings.pay_before_lab or settings.pay_before_pharmacy into saved, gate
      from commercial.payment_settings settings where settings.facility_id = place.id;
    select count(*) filter (where route.accepted_at > now() - interval '30 days'),
           count(*) filter (where route.accepted_at > now() - interval '30 days' and exists (
             select 1 from commercial.catalogue_items item
               join commercial.catalogue_item_prices price on price.catalogue_item_id = item.id and price.hmo_id is null
              where item.facility_id = place.id and item.active and item.kind = 'lab_test'
                and item.national_code_system = btrim(route.test_code_system)
                and item.national_code = btrim(route.test_code))),
           count(*) filter (where route.state in ('accepted', 'completed', 'cancelled') and now() < route.access_ends_at)
      into tests, priced, open_now
      from ehr.order_routes route
     where route.receiving_facility_id = place.id and route.kind = 'lab_request' and route.lab_work_item_id is not null;
    raise notice '%: %; referred tests in 30 days %, of them with a price here %; referrals open now %; pay-before saved on: %',
      place.code, case when saved is null then 'no payment settings: nothing is billed by itself' else 'payment settings saved: a priced test is billed from the first minute' end,
      tests, priced, open_now, coalesce(gate, false);
  end loop;
end
$labs$;
rollback;
```

**The release.**
- The locks, taken first, NOWAIT: ACCESS SHARE on `commercial.bills`, `commercial.bill_lines`, `commercial.payments`,
  `commercial.hmo_covers`, `commercial.facility_hmos`, `commercial.payment_settings`, `identity.patients`,
  `identity.facilities`, `ehr.visit_queue` and `ehr.order_routes` (the tables its bodies open when they are made).
  Only ACCESS EXCLUSIVE on one of them (DDL, VACUUM FULL), and DDL on the seven replaced functions, waits for it; every
  read and write, every billing command and every hook goes on. Behind another session's ACCESS EXCLUSIVE on one of
  them it tries every 100 ms for 5 seconds and refuses with its busy refusal (55P03, "0186: ... stayed busy for 5
  seconds; nothing applied; ..."); at once when the same transaction already holds an earlier file's locks. The dry
  run tries again; the apply does not, so run the release again at a quieter time.
- No row is written, and no audit row at apply. It runs only inside one transaction (the runner's, or psql
  `--single-transaction` with `ON_ERROR_STOP`). Under plain `psql -f` every step refuses in the same words and nothing
  outside the session's `pg_temp` is made or changed
  (`services/ehr-api/scripts/billing-referred-tests-one-transaction.test.mjs`, against a disposable server).
- **Order:** 0186, then ehr-api's image with the basis check and the two refusals (`REFERRAL_CLOSED`,
  `WORK_ITEM_ALREADY_BILLED`; before 0186 that image answers 503 `BILLING_UNAVAILABLE` to a bill with a work item as
  its basis, and makes none), then the website's "Referred patient" label and the lab's "Take payment" on a referred
  test. An older ehr-api image works on 0186's schema unchanged (it passes the bill through, with `referral`).
  lab-api's bill badge (#403) needs nothing more: it reads `commercial.work_item_bills`, unchanged.
- **ehr-api's Outstanding asks for `REPEATABLE READ`.** PostgreSQL can cancel such a transaction (40001, 40P01), and
  `withTransaction` then runs it again, three times in all (live since hid-system#486).
- **With other files:** ADT-1's admission charges (not released, no number yet)
  restates the whole of `commercial.bill_json`; whichever ships second re-pins, and ADT-1's `bill_json` must keep
  0186's `referral` and the referral-open rule.

**Undo**, owner-signed and by hand, one transaction, as the owner of schema `commercial`: the exact SQL is in the
file's header (the lock step, then one block: step 3's edits applied backwards, each body md5-checked against 0159's,
0162's and 0185's, the two helpers dropped; no row). `services/ehr-api/database/tests/billing-referred-tests.integration.sql`
runs that undo word for word, and `dry-run-attempts.test.mjs` checks that it is the header's. Bills made since stay
as they are (ordinary bills and lines). Any billing request running at that moment can fail once (a list, one bill, a
new bill, a payment); it can be sent again. No `runtime-grants.sql` change and no bootstrap. Run 0186's undo before
0185's. The ledger row stays unless 0186 is to be applied again.

## Before 0187: a repeated lab test is not charged twice (release, undo)

0187 (number provisional) goes after 0186, whose hook it stands in front of. It adds three triggers (on
`lab.work_items`, `lab.specimens` and `commercial.bill_lines`), six functions that no service may call and one kind of
bill event (`test-repeated`). It replaces no function and changes no row, grant, policy, permission or service, so
`runtime-grants.sql` has no 0187 block, no role bootstrap is needed and the services' images stay as they are.

**The release.**
- The locks, taken first, NOWAIT: ACCESS EXCLUSIVE on `commercial.bill_events` (the list of kinds is written again
  and every row checked against it) and SHARE ROW EXCLUSIVE on `commercial.bill_lines`, `lab.work_items` and
  `lab.specimens` (the triggers). While it runs, a billing command, a new lab request and a sample's step wait; reads of
  the laboratory's list go on. Behind another session it tries
  every 100 ms for 5 seconds and then refuses with its busy refusal (55P03, nothing applied); at once when the same
  transaction already holds an earlier file's locks. The dry run tries again; the apply does not, so run the release
  again at a quieter time.
- It refuses when 0186's hook is not the reviewed one, when that hook or 0162's gate on `lab.specimens` is switched off,
  or when the tables have more than one owner.
  A later file that replaces `commercial.hook_lab_work_item()` must be applied after it, or 0187 pinned again.
- Any order with a file that adds kinds of its own to the bill events' list: each keeps the other's.
- From the first minute a repeat of a test charged in the last 90 days is taken over, also when its sample was
  rejected before the release. Charges that were already made twice stay as they are: staff take one off by hand.

**Undo**, owner-signed and by hand, in one transaction:

```sql
begin;
set local lock_timeout = '5s';
drop trigger zy_billing_repeat_test on lab.work_items;
commit;
```

Every new request is then charged again, as before. It waits at most 5 seconds for a busy work list and then changes
nothing: run it again. Charges that went over stay where they are. **Leave the other two triggers**: they look only at
such charges. Without `zy_billing_repeat_goes_first` the repeat of an emergency patient could wait for payment, and
without `zy_billing_repeat_billed_once` the first test could be billed by hand a second time. Keep the kind (rows may
have it) and the six functions too. To switch it on again, run the file's first `create trigger` statement; running the
whole file again answers "already applied". If 0186 is taken back as well, take this back first, or both in one
transaction: 0186's gate lets a referred test marked other than routine go ahead, 0162's does not.


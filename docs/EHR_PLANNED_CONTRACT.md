# HID planned contract for the rest of Akos's EHR list (Release B, C and D, not live)

This file lists the API that Akos's EHR frontend will need but that is not built yet. With it, he can build each screen once: the shape now, and the fallback he shows until the route ships.

**Nothing in this file is live.** Every section says "Status: planned, not live." Do not call these routes on staging or production until the section moves into the live contract.

- The live contract is [INTERFACE_CONTRACT.md](INTERFACE_CONTRACT.md). Release A's sections (ID-0, ID-2, ID-4, 0132, EHR-C7, 0136, ORD-2, QA-1 and the rest) land there when they are signed. Sections here cite them by name.
- A section moves from this file into the live contract when its release is signed. The final text may change in review; any change to a shape here is noted in the PR that makes it live.
- Migration numbers here are provisional. Numbers are given out in merge order at each release cut-off.
- All owner questions for these sections are answered as of 19 Nov 2026. **"(owner decision Qnnn A, 19 Nov 2026)"** marks a line that rests on one of the answers given that day (Q124 A, Q126 A, Q127 A, Q128 A, Q129 A, Q130 A, Q131 A, Q132 A; Q125 B made ORD-4 a planned section; Q132 A made "Q132 A: A change after dispensing reaches the pharmacy" a planned section). Lines without the mark rest on decisions made earlier (Q100 B, Q105, Q109, Q115, Q117, Q119 and Q121 A, Q123 A). **(coordinator decision 1, 20 Nov 2026)** marks a line of Q132 A that rests on the coordinator's design decision on #258.
- For Q124 A, Health ID's named clinical lead approves changes to the national lists (medicines, lab tests, diagnoses, vitals ranges and same-class rules). The lead is not named in this repository.

Rules that hold in every section:

- A Health ID or a NIN never goes in a URL. They go in POST bodies only; routes use UUIDs or a search card's `matchRef`.
- Every read of patient data is audited.
- Screens say "NIN Verified" or "NIN Not Verified" (`ninStatus` `verified` / `not_verified`, Release A ID-0). No other label is used.
- Consent rules are unchanged unless a section says so.
- Every error has a stable `code` and a plain-English message. Screens branch on the code, never on the text.
- Creates that could be retried take an `Idempotency-Key`.

## Contents

| Section | Akos items | Release | Migration | Size |
|---|---|---|---|---|
| [ID-6: Verify a NIN later and link it](#id-6-verify-a-nin-later-and-link-it-planned-release-b-needs-a-migration-yes) | P0-1 | B | yes | M |
| [ID-7: Unknown patient record](#id-7-unknown-patient-record-planned-release-b-needs-a-migration-yes) | P0-4, P0-1 | B | yes | M |
| [SX-4: Add or remove one role for a staff member](#sx-4-add-or-remove-one-role-for-a-staff-member-planned-release-b-needs-a-migration-yes) | N-2a, N-2c | B | yes | M |
| [SX-8: Keep the open patient across a reload](#sx-8-keep-the-open-patient-across-a-reload-planned-release-b-needs-a-migration-yes) | P1-2 | B | yes | S |
| [EHR-C6: Consultation drafts saved on the server](#ehr-c6-consultation-drafts-saved-on-the-server-planned-release-b-needs-a-migration-yes) | N-5, P1-13 (auto-save) | B | yes | M |
| [MY-1: "Ordered by me" list](#my-1-ordered-by-me-list-planned-release-b-needs-a-migration-yes) | P1-4 | B | yes | M |
| [VIT-1: Soft "abnormal" vitals warnings](#vit-1-soft-abnormal-vitals-warnings-planned-release-b-needs-a-migration-no) | P1-11 | B | no | S |
| [EHR-C8b: Vitals marked entered in error](#ehr-c8b-vitals-marked-entered-in-error-planned-release-b-needs-a-migration-yes) | P1-14, QA question | B | yes | S |
| [ORD-12: Refills on prescriptions](#ord-12-refills-on-prescriptions-planned-release-b-needs-a-migration-yes) | N-9 (refills) | B | yes | M |
| [ORD-7: Medicine and lab-test lists, and lab tests by name only](#ord-7-medicine-and-lab-test-lists-and-lab-tests-by-name-only-planned-release-b-needs-a-migration-yes) | P0-5, N-7, N-9, R-2, R-3, P2-5 | B | yes | L |
| [ORD-9: Diagnosis search on ICD-11, recent diagnoses, and diagnoses by name only](#ord-9-diagnosis-search-on-icd-11-recent-diagnoses-and-diagnoses-by-name-only-planned-release-b-needs-a-migration-yes) | P1-12, R-1, P2-5, P0-5 | B | yes | M |
| [ORD-10 phase 2: Same-class medicine warning by ATC](#ord-10-phase-2-same-class-medicine-warning-by-atc-planned-release-b-needs-a-migration-no) | N-9, P0-5 | B | no | S |
| [ORD-4: Pharmacy accepts a prescription before dispensing](#ord-4-pharmacy-accepts-a-prescription-before-dispensing-planned-release-b-needs-a-migration-yes) | N-1, N-8 (pharmacy part) | B | yes | M |
| [Q132 A: A change after dispensing reaches the pharmacy](#q132-a-a-change-after-dispensing-reaches-the-pharmacy-planned-release-b-needs-a-migration-yes) | owner question Q132 | B | yes | M |
| [ID-8: Merge an unknown or duplicate record into the real one, with a 30-day undo](#id-8-merge-an-unknown-or-duplicate-record-into-the-real-one-with-a-30-day-undo-planned-release-c-needs-a-migration-yes) | P0-4, P0-1 (duplicates) | C | yes | L |
| [SX-6: Change password while signed in, and edit own profile](#sx-6-change-password-while-signed-in-and-edit-own-profile-planned-release-c-needs-a-migration-yes) | P1-8 | C | yes | M |
| [SX-7: Preferences and up to 12 home shortcuts](#sx-7-preferences-and-up-to-12-home-shortcuts-planned-release-c-needs-a-migration-yes) | P1-8, home shortcuts | C | yes | S |
| [CHW-1: A community health worker role for Outreach](#chw-1-a-community-health-worker-role-for-outreach-planned-release-c-needs-a-migration-yes) | N-2 (Outreach row) | C | yes | S |
| [ORD-6: Several tests in one lab request](#ord-6-several-tests-in-one-lab-request-planned-after-0166s-release-needs-a-migration-yes) | N-7 | after 0166 | yes | M |
| [ORD-8: Order sets, favourites, and note and visit templates](#ord-8-order-sets-favourites-and-note-and-visit-templates-planned-release-c-needs-a-migration-yes) | P0-5, P1-13, P1-12 | C | yes | L |
| [ORD-11: Result and dispensed notices to the ordering doctor](#ord-11-result-and-dispensed-notices-to-the-ordering-doctor-planned-release-c-needs-a-migration-yes) | P1-6 | C | yes | L |
| [Q24 B: "Discussed with the patient" on sensitive and critical lab results](#q24-b-discussed-with-the-patient-on-sensitive-and-critical-lab-results-planned-after-release-c-needs-a-migration-yes) | owner question Q24 | after C | yes | M |
| [APPT-1: Appointments, with check-in to the waiting list](#appt-1-appointments-with-check-in-to-the-waiting-list-planned-release-d-needs-a-migration-yes) | department Appointments (gap F1), Patient visits | D | yes (0155-0156, renumbered from 0160-0161) | L |
| [BILL-1: Patient billing release 1, with pharmacy point-of-care stock](#bill-1-patient-billing-release-1-with-pharmacy-point-of-care-stock-planned-release-d-needs-a-migration-yes) | Finance group, point-of-care pages, Service catalogue | D | yes (0157-0162, provisional) | XL |
| [ED-1: Emergency department board and triage](#ed-1-emergency-department-board-and-triage-planned-release-d-needs-a-migration-yes) | department Emergency department board (gap F1), Triage & Vitals priority | D | yes (0163-0164, provisional) | M |
| [EARN-1: Partner Hub rebuilt in HID](PARTNER_HUB_CONTRACT.md) (contract in its own file) | none (owner Q301 A) | own backend release (slot from the coordinator) | yes (five files, 0210-0214, provisional on #258; renumbered at integration) | XL |
| [ORD-13: No drug-interaction checks](#ord-13-no-drug-interaction-checks-not-planned-no-release-needs-a-migration-no) | P0-5, N-9 (interactions) | not planned | no | — |
| [P2-1: National ID type per country and a neutral company number](#p2-1-national-id-type-per-country-and-a-neutral-company-number-not-planned-yet-after-release-c-needs-a-migration-yes-when-designed) | P2-1 | after C | yes, when designed | M |
| [P2-2: Interface translations and language](#p2-2-interface-translations-and-language-not-planned-yet-after-release-c-needs-a-migration-yes-when-designed) | P2-2, P1-8 (language) | after C | yes, when designed | L |
| [P2-3: Measurement units](#p2-3-measurement-units-not-planned-yet-after-release-c-needs-a-migration-yes-when-designed) | P2-3 | after C | yes, when designed | M |
| [P2-4: Time zone, date and phone formats](#p2-4-time-zone-date-and-phone-formats-not-planned-yet-after-release-c-needs-a-migration-yes-when-designed) | P2-4 | after C | yes, when designed | M |
| [QA-2: Migrate account test pass and one real save of every drawer form](#qa-2-migrate-account-test-pass-and-one-real-save-of-every-drawer-form-planned-before-the-release-a-go-live-needs-a-migration-no) | R-4, QA question | before A go-live | no | S |

Owner answers of 19 Nov 2026, and the sections that rest on them: Q124 A (ORD-7, ORD-8, ORD-9, ORD-10 phase 2, ORD-6, VIT-1), Q125 B (ORD-4, now planned for Release B), Q126 A (EHR-C6, ORD-8), Q127 A (ID-8, ORD-11), Q128 A (ORD-11, SX-7), Q129 A (SX-4, CHW-1), Q130 A (CHW-1), Q131 A (ORD-12, ORD-13, ORD-10 phase 2, P2-1 to P2-4), Q132 A (Q132 A, now planned for Release B; ORD-4 refers to it). No owner question for the Release B and C sections is waiting for an answer. Release D sections are built at the recommended option of each open question, marked as such, and the owner can still change them (APPT-1: Q-APPT-1 to Q-APPT-7).

Open points with no decision yet, each to be decided before that section is built:

- ID-7: whether the sealed QA facility may make unknown records for testing (recommended: yes, as sealed QA patients).
- ORD-8: who keeps a facility's order sets and templates (and so who holds `ehr.order-set.manage`).
- ORD-7 and ORD-10 phase 2: the WHOCC terms for using ATC codes in a commercial product (until then `atcCode` stays `null`).
- CHW-1: answered on 7 December 2026 (no registration number is recorded; see the section).
- BILL-1 (Release D): BILL-7 to BILL-16 are built at the recommended option and are not yet answered by the owner (BILL-17 is answered: the QA logins stay; and on 26 November 2026 the owner ruled on items 6, 7 and 8 of Rahman's check: no till-day cash cap, desk or walk-in only for a Health ID on a sale, cover per line) (see the section's decision table). BILL-3 and pay-before need the clinical lead; retention, Paystack and line names need the DPO.

# Release B

## ID-6: Verify a NIN later and link it (planned, Release B, needs a migration: yes)

Akos items:
- P0-1 ("Endpoint to verify the NIN later and link it")

Status: planned, not live.

Owner decisions applied: Q109 (no limit per staff member or facility on NIN checks), Q115 (a checked NIN record is kept 90 days from the first check and at least 30 days from each later use), Q117 (the words shown when a NIN cannot be verified) and Q100 B (404 `PATIENT_NOT_FOUND`). Screens say "NIN Verified" or "NIN Not Verified" (ID-0). Consent rules are unchanged: the route works only on this facility's own patients (0131's basis), the same desk scope as ID-2.

A patient registered without a NIN (ID-2, 0130), or an unknown patient who has since been identified (ID-7), gets a NIN checked with QoreID and attached to their record. On success `ninStatus` becomes `"verified"` wherever ID-0's rule reads it: a verified, unrevoked `nin` row in `identity.patient_identifiers` (contract "ID-0", `nin-status.ts`). Nothing else changes: names, date of birth, Health ID and who has access all stay the same. Migration number: given at the Release B cut-off. The plan's 0137 is now Release A's `0137_qoreid_nin_check_once.sql`.

### Routes

`POST /api/v1/identity/patients/:patientId/nin`

- `:patientId` is the patient's UUID. A Health ID never goes in the path, and the NIN goes only in the body.
- Who may call: holders of `identity.registration.write`. Release A's 0132 section lists them: front desk, approvers, doctors, nurses and clinicians. Send `X-Facility-Id`. `Idempotency-Key` is required.
- The call is allowed only when the patient is this facility's own patient under 0131's `identity.own_facility_basis` (contract "ID-4"). That includes a record created as unknown here under ID-7, which keeps the basis after it is identified (see ID-7).
- A consent grant (Access PIN or approval) does not allow this route. A clinical grant covers reading and writing records for direct care, not changing a patient's identity.
- Linking a NIN never creates or extends an own-facility basis.

Request:

```json
{ "nin": "<11-digit-NIN>", "purpose": "healthcare-operations" }
```

| Field | Type | Rule |
|---|---|---|
| `nin` | string | exactly 11 digits once spaces are removed |
| `purpose` | string | `healthcare-operations` (as ID-2) |

Unknown fields give 400 `VALIDATION_FAILED`.

The order of checks matters. A NIN that does not belong to this patient never reveals whether anyone else holds it.

1. The patient must be active, on the member's facility's side of the seals, this facility's own patient, and not an unknown record (`recordKind: "unknown"`, ID-7). Otherwise 404, 403 or 409, as in the table below.
2. If the patient already holds a verified NIN:
   - the same NIN (compared by its lookup HMAC) answers 200 `already_linked`, with no QoreID call;
   - a different NIN answers 409 `PATIENT_ALREADY_HAS_NIN`.
3. The NIN check goes through `NinCheckOnce`, path `desk` (docs/QOREID_VERIFICATION_CONTRACT.md, "One QoreID check per NIN", 0137). A stored answer is reused and not charged again. The Q115 keep rule applies to every use (`identity.keep_qoreid_nin_record`). There is no limit per staff member or facility (Q109).
4. The NIN record's first and last names (in either order) and its date of birth must match the patient's. They are compared exactly as `POST /api/v1/identity/me/verification/nin` compares them (QoreID contract, "Existing-patient NIN evidence"). "No record" and "does not match" give the same answer: 422 `NIN_VERIFICATION_FAILED`, the code the desk NIN path already uses (`nin-registration.service.ts:233`), with the Q117 words. As on `nin/resolve`, it is an answer, not a failure, and does not count toward ID-0's breaker.
5. Only after a match: if another patient record already holds this NIN (the unique index `patient_identifiers_lookup_uq`, `0002_auth_and_canonical_identity.sql:257`), the answer is 409 `NIN_ON_ANOTHER_RECORD`. Nothing changes, and the other record is never named.
6. The link is written in one transaction under a row lock on the patient: the verified `nin` identifier and its QoreID evidence row are inserted, and the patient's `row_version` goes up. A new SECURITY DEFINER function, `identity.link_patient_nin`, re-checks steps 1, 2 and 5 under that lock. This function is the migration.

Answer `200`:

```json
{ "patientId": "uuid", "outcome": "nin_linked", "ninStatus": "verified",
  "message": "NIN Verified. It is now on this patient's record.", "replayed": false }
```

- `outcome` is `nin_linked` or `already_linked`.
- The answer never carries the NIN, its last 4 digits, or any detail from the NIN record.
- Replaying the same key with the same body returns the first answer with `replayed: true`.

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | "Enter the 11-digit NIN." |
| 400 | `PURPOSE_OF_USE_REQUIRED` | "Purpose of use is required." |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | "This request needs an Idempotency-Key." |
| 403 | `PERMISSION_DENIED` | "You do not have permission to do this." |
| 403 | `NIN_LINK_NOT_PERMITTED` | "You can add a NIN only for this facility's own patients." |
| 404 | `PATIENT_NOT_FOUND` | "No such patient." (Q100 B; also for an inactive or merged patient, or one on another side of the seals) |
| 409 | `UNKNOWN_PATIENT_NOT_IDENTIFIED` | "Add this patient's name and date of birth first (Identify patient), then verify the NIN." |
| 409 | `PATIENT_ALREADY_HAS_NIN` | "This patient already has a verified NIN." |
| 422 | `NIN_VERIFICATION_FAILED` | "This NIN could not be verified. Check the number and try again." (Q117; does not count toward the breaker) |
| 409 | `NIN_ON_ANOTHER_RECORD` | "This NIN is already on another patient record. Ask an approver to review the two records." |
| 409 | `NIN_CHECK_IN_PROGRESS` | "We are still checking this NIN. Please wait a minute, then try again." (0137, with `retryAfterSeconds`) |
| 409 | `NIN_CHECK_HELD` | "We could not finish checking this NIN. Please try again in 5 minutes." or "... in 6 hours." (0137) |
| 409 | `IDEMPOTENCY_KEY_REUSED` | "This request key was already used for a different request." |
| 502 | `QOREID_PROVIDER_RESPONSE_INVALID` | as 0137 |
| 503 | `NIN_PROVIDER_UNAVAILABLE` | "The NIN service is not answering right now. Please try again in a minute." (ID-0 breaker; nothing is sent) |
| 503 | `NIN_CHECK_UNAVAILABLE` | as 0137 (nothing is sent) |
| 504 | `QOREID_TIMEOUT` | "The NIN check is taking longer than usual. Please wait a minute, then try again." (0137) |

Audit:
- Each answer and each refusal writes one `identity.patient.nin-link` row. It holds the patient id, the outcome or refusal kind (`no_record`, `details_mismatch`, `on_another_record` with the other patient's id, `already_has_nin`, `not_permitted`) and `qoreidCalled`. It never holds the NIN or its HMAC.
- 0137's `identity.qoreid.nin-check` row is written as well.
- When the patient has a login, `GET /api/v1/identity/me/access-log` gains the action `nin_added`, with `facilityName` ("NIN added at <facility>").

### Screen notes

- Show "Verify NIN" on a patient whose `ninStatus` is `not_verified` and who is not an unknown record. Show it only to staff who hold `identity.registration.write`, only for this facility's own patients, and only while `registration-capabilities` answers `nin.available: true` (ID-0). Take `patientId` from the registration answer, the registration-case list, the waiting-list card (EHR-C7) or the own-facility answer.
- On success, show "NIN Verified".
- On 422 `NIN_VERIFICATION_FAILED`, show the Q117 words exactly.
- On 403 `NIN_LINK_NOT_PERMITTED`, show the message. The patient can add their own NIN on their profile if they have a login.
- On `NIN_ON_ANOTHER_RECORD`, show the message. From Release C, offer "Ask to merge" (ID-8): the desk then searches for the other record by full name and date of birth.
- On 409 `NIN_CHECK_*` or 504, show the message and offer to try again after `retryAfterSeconds`. Never retry automatically.
- Never echo the NIN after sending it.
- Before this ships: show "NIN Not Verified" with no Verify button and the line "Adding a NIN later is not available yet." A patient with a login can add their own NIN on their profile today (`POST /api/v1/identity/me/verification/nin`). Do not register the person again with the NIN route, because that makes a duplicate record.

### Depends on

- ID-0 (`ninStatus`, the breaker).
- ID-2 / 0130 (records without a NIN).
- ID-4 / 0131 (`identity.own_facility_basis`).
- 0137 `NinCheckOnce`.
- ID-7, for identified unknown records. ID-7's basis for "created as unknown here" must last after the record is identified, or this route cannot reach those patients.
- ID-8, for the follow-up after `NIN_ON_ANOTHER_RECORD`.
- Owner questions: Q109, Q115, Q117 and Q100 B are decided. None are pending.

### Target

Release B, lane A. Size M: one definer function and one route, but every QoreID path and the match rule are reused.

## ID-7: Unknown patient record (planned, Release B, needs a migration: yes)

Akos items:
- P0-4 ("Create an 'Unknown patient' temporary record"; P0-4c in the build plan)
- P0-1 (unconscious patients with no NIN)

Status: planned, not live.

This record is for a person who cannot say who they are: someone unconscious or confused, or a child brought in alone.
- It is a real patient record with a Health ID, so visits, vitals, notes, orders and lab and pharmacy work attach to it as usual.
- It is marked `recordKind: "unknown"`. It has no login, no NIN and no phone, and it is found only at the facility that made it.

Consent rules are unchanged except for one addition. The record counts as "this facility's own" under 0131 at the facility that made it.

Migration (number given at the cut-off):
- `identity.patients` gains `record_kind` (`standard` by default, or `unknown`), `dob_estimated`, `unknown_label` (`U-0001` and up, unique per facility), `created_facility_id`, and `arrival_note_ciphertext` with its key version.
- New definer functions for the routes below.
- 0131's basis function gains one basis: "created as unknown at this facility", read from `created_facility_id` on a record created with `record_kind = 'unknown'`.
  - The basis lasts after `identify` or `confirm-separate` turns the record `standard`, with the same lifetime as ID-2's "registered here".
  - It ends when the record is merged (ID-8) or cancelled.
  - ID-6 relies on this, so the desk can add the NIN after identification, and doctors keep the PIN-free opening.
- 0132's search excludes unknown records from search everywhere and from emergency search.
- First and last names hold placeholders ("Unknown", the label), which are never shown as a name. The 0002 status CHECK is unchanged.

### Routes

All routes below need `X-Facility-Id` and the purpose `healthcare-operations`:
- POST routes send it in the body as `purpose: "healthcare-operations"`.
- GET routes send it as the header `X-Purpose-Of-Use: healthcare-operations`.

Every write needs `Idempotency-Key`. Each route sees only this facility's unknown records; another facility's record, or a missing one, answers 404 `PATIENT_NOT_FOUND` (Q100 B), with the reason kept in the audit row.

**1. `POST /api/v1/identity/unknown-patients`**: make an unknown record.
- Permission `identity.registration.write` (front desk, approvers, doctors, nurses, clinicians; contract "0132").
- Refused at a sealed demo or QA facility, as ID-2 is.

```json
{ "gender": "male", "estimatedAgeYears": 35, "unknownReason": "unconscious",
  "arrivalNote": "Brought by ambulance from Ikeja junction, blue shirt", "purpose": "healthcare-operations" }
```

| Field | Type | Rule |
|---|---|---|
| `gender` | string | required: `female`, `male`, `intersex`, `other` or `unknown` (ID-2's field name and list; ID-2 has it optional, here it is required) |
| `estimatedAgeYears` | integer | optional, 0-120. It is stored as 1 July of (this year in Lagos minus the age), with `dateOfBirthEstimated: true` |
| `unknownReason` | string | required: `unconscious`, `confused`, `unaccompanied_child`, `cannot_communicate` or `other` |
| `arrivalNote` | string | optional, 1-1000 characters. It is encrypted, and never appears in lists, logs or audit rows |

Answer `201`. Answers and cards name the same value `sex`, as 0132's search cards do:

```json
{ "patientId": "uuid", "hid": "HID-...", "recordKind": "unknown", "label": "U-0007",
  "displayName": "Unknown patient U-0007", "sex": "male", "dateOfBirth": "1991-07-01",
  "dateOfBirthEstimated": true, "ninStatus": "not_verified", "status": "open",
  "createdAt": "2026-11-19T14:05:00.000Z", "version": 1, "replayed": false }
```

- `hid` is returned once, for the wristband, as ID-2's answer does.
- No duplicate check runs at creation, because there are no details to compare.
- There is no daily limit (as ID-2, Q109). When one facility makes 20 in a day, Identity logs `identity.unknown_patient.facility_daily_high` with the facility id and the count only.

**2. `GET /api/v1/identity/unknown-patients?status=open|all&limit=1..100&cursor=`**: this facility's unknown records, newest first, with the same permission.
- Cards carry `patientId`, `label`, `displayName`, `sex`, `dateOfBirth`, `dateOfBirthEstimated`, `healthIdLast4`, `unknownReason`, `status` (`open`, `sent_for_review`, `identified`, `merged` or `cancelled`), `createdAt`, `openDays`, `overdue` and `version`. They never carry the arrival note.
- `overdue` is true for an open record older than 30 days. A daily log line `identity.unknown_patient.overdue` holds the facility id and the count only. Nothing is closed or deleted automatically.

**3. `GET /api/v1/identity/unknown-patients/:patientId`**: one card plus `arrivalNote`, with the same permission.

**4. `POST /api/v1/identity/unknown-patients/:patientId/identify`**: record the person's real details once they are known.
- Permission `identity.registration.write`.
- Body: ID-2's fields (`firstName`, `lastName`, `dateOfBirth`, `gender`, and the contact set `phone`, `addressLine`, `city`, `stateCode`, `lga`, required unless the person is a child) plus `expectedVersion`.
- The request runs ID-2's possible-duplicate check (the same candidate rules). The person who identifies the patient never sees candidate details.
  - **No candidates:** the details are saved, the record becomes `standard` (`dateOfBirthEstimated: false`, `ninStatus: "not_verified"`), and the answer is `outcome: "identified"`. The record is now found by search like any ID-2 patient, and ID-6 can add the NIN.
  - **Any candidate:** the answer is `outcome: "sent_for_review"` with "This may be someone who is already registered. An approver will review it." The proposed details are held, and the record stays `unknown`, so it stays hidden from search everywhere and stays a merge source. An approver then decides with route 5, or from Release C by merging (ID-8).

**5. `POST /api/v1/identity/unknown-patients/:patientId/confirm-separate`**: the approver decides the person is nobody already registered.
- Permission `identity.registration.approve`. The approver must not be the member who identified the patient.
- Body `{ "expectedVersion": 3, "reason": "8-500 characters", "purpose": "healthcare-operations" }`.
- The held details are applied, and the record becomes `standard`.

**6. `POST /api/v1/identity/unknown-patients/:patientId/cancel`**: for a record made in error.
- Permission `identity.registration.approve`.
- Body `{ expectedVersion, reason (8-500), purpose }`.
- Allowed only while nothing clinical is attached: no visit that is not cancelled or entered in error, and no note, vitals, order, diagnosis or document.
- The record's status becomes `inactive`.

How the rest of the system treats an unknown record:

- **Own facility (0131):** at the facility that made it, doctors, nurses and clinicians open it with `POST /api/v1/identity/own-facility-access` with no PIN (24 hours, and opened again as needed). This stays true after it is identified. Another facility has no basis and must use break-glass.
- **Search (0132):** an unknown record is never found by search everywhere or by emergency search. At this facility, a Health ID alone finds it (from the wristband). Search cards, the waiting-list card (EHR-C7) and `patient-lookup` gain `recordKind`.
- **Waiting list (EHR-C7):** check-in by `patientId` works, because the record is this facility's own.
- **Pharmacy and lab (0133):** they work as for any own-facility patient. Cards show `displayName`.
- **Logins:** an unknown record never gets a login, enrolment or Access PIN.

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | "Check the highlighted fields." (an unknown field, an age outside 0-120, a note over 1000 characters) |
| 400 | `PHONE_REQUIRED`, `NOT_A_CHILD` | as ID-2 (identify only) |
| 400 | `PURPOSE_OF_USE_REQUIRED`, `IDEMPOTENCY_KEY_REQUIRED` | as ID-6 |
| 403 | `PERMISSION_DENIED` | "You do not have permission to do this." |
| 403 | `UNKNOWN_PATIENT_NOT_AVAILABLE` | "Unknown patient records cannot be made at this facility." (sealed facility) |
| 403 | `UNKNOWN_PATIENT_SECOND_PERSON_REQUIRED` | "Another approver must confirm this. You identified this patient." |
| 404 | `PATIENT_NOT_FOUND` | "No such patient." (Q100 B; a missing record, or one that is not this facility's unknown record) |
| 409 | `UNKNOWN_PATIENT_ALREADY_IDENTIFIED` | "This patient has already been identified." |
| 409 | `UNKNOWN_PATIENT_NOT_IN_REVIEW` | "This record is not waiting for review." (confirm-separate) |
| 409 | `UNKNOWN_PATIENT_HAS_RECORDS` | "This record already has clinical records, so it cannot be cancelled. Merge it into the right record instead." |
| 409 | `IDEMPOTENCY_KEY_REUSED` | as ID-6 |
| 412 | `VERSION_CONFLICT` | "Someone else changed this record. Reload it and try again." |
| 503 | `UNKNOWN_PATIENT_UNAVAILABLE` | "Unknown patient records are not available right now." (a database without this migration) |

Audit:
- Every route writes one row, and every list read also writes one row per patient shown. The actions are `identity.unknown-patient.create`, `.list` plus `.list.shown`, `.read`, `.identify`, `.confirm-separate` and `.cancel`.
- Each row holds patient ids, outcome or refusal kind (including the not-found reason behind a 404), and candidate counts.
- No row ever holds a name, date of birth, phone, Health ID or the arrival note.

### Screen notes

- Add "Unknown patient" next to "Register without a NIN" and in the emergency flow. It asks for gender, estimated age, the reason and the arrival note.
- Show `displayName` and the label in large type, "Estimated age" when `dateOfBirthEstimated`, and "NIN Not Verified". Offer to print the Health ID for the wristband.
- Add an "Unknown patients" list for this facility. Mark `overdue` records "Open for more than 30 days: identify or merge".
- "Identify patient" uses ID-2's form. On `sent_for_review`, show the message and no one else's details. Approvers see Confirm separate; Merge comes from Release C.
- After identify gives `identified`, offer "Verify NIN" (ID-6).
- Before this ships: show "Unknown patient records are not available yet." Do not create a made-up name through ID-2. ID-2 needs a real date of birth and a phone for adults, and a made-up record cannot be told apart from a real one later. For an existing patient, emergency search plus break-glass (0132, ID-5) works today.

### Depends on

- ID-2 / 0130 (fields, duplicate rule, approver review).
- ID-4 / 0131 (basis function, extended with "created as unknown here").
- 0132 (search exclusion and `recordKind` on cards; lane B edits its own function).
- EHR-C7 / 0135 (card field).
- 0133.
- ID-6, after identify.
- ID-8, the merge path from Release C.
- Owner questions: none pending for this package. The merge path follows owner decision Q127 A, 19 Nov 2026 (see ID-8). Open point with no decision yet, to be decided before this section is built: whether the sealed QA facility may make unknown records for testing. Recommended: yes, as sealed QA patients.

### Target

Release B, lane A (with the lane B search change). Size M.


## SX-4: Add or remove one role for a staff member (planned, Release B, needs a migration: yes)

Akos items:
- N-2a (one person can hold several roles at a facility)
- N-2c (admin routes to assign roles)

Status: planned, not live.

Owner decision Q129 A, 19 Nov 2026. Facility administrators add and remove roles for their own staff. At governed facilities (QA Hospital included), Health ID support does it, with a licence check.

**What exists today.** The database already lets one membership hold several roles (`auth.account_roles`). Today's screens can only *replace* a member's roles with one role: `POST /identity/facility-staff/:membershipId/role` (`facility-staff.controller.ts`, `identity.change_facility_staff_role` in 0086). That route works only at self-signed-up facilities. Governed and legacy facilities get 403 `STAFF_MANAGEMENT_NOT_AVAILABLE`. The route stays as it is. SX-4 adds two narrower commands beside it.

### Routes

All routes are under `/api/v1`. Membership ids are UUIDs, and no Health ID or NIN appears anywhere in these routes.

| Method and path | Who may call | Permission |
|---|---|---|
| `POST /identity/facility-staff/:membershipId/roles/add` | The facility's administrator, at a self-signed-up facility that support has reviewed, for their own staff. Needs a staff session at the `X-Facility-ID` facility, plus Origin and CSRF checks as today. | `workforce.manage` (owner decision Q129 A, 19 Nov 2026) |
| `POST /identity/facility-staff/:membershipId/roles/remove` | Same as above. | `workforce.manage` (owner decision Q129 A, 19 Nov 2026) |
| `POST /admin/facilities/:facilityId/staff/:membershipId/roles/add` | Health ID support, at any facility. This is the only way at governed facilities, QA Hospital included (owner decision Q129 A, 19 Nov 2026). | new `platform.facility-staff.manage`, given to the platform roles that hold `platform.principal.manage` today |
| `POST /admin/facilities/:facilityId/staff/:membershipId/roles/remove` | Same as above. | `platform.facility-staff.manage` |

**Facility administrator: add**

Headers: `Idempotency-Key` (required, 16-128 URL-safe characters).

```json
{ "role": "nurse", "licenceBody": "NMCN", "licenceNumber": "NMCN-12345",
  "attested": true, "reason": "Also covers night triage", "currentPassword": "…", "expectedVersion": 4 }
```

| Field | Rule |
|---|---|
| `role` | One of the facility's invitable roles. Today these are `doctor`, `nurse`, `lab`, `pharmacist` and `receptionist`, narrowed by the facility type (`staff-licence.ts`, 0086 `staff_invitable_roles`). CHW-1 adds `community_health_worker`. |
| `licenceBody`, `licenceNumber` | Each role has its own licence: MDCN for doctor, NMCN for nurse, MLSCN for lab, PCN for pharmacist. The front desk (and CHW-1) sends neither field. The number is 3-100 characters. This is the same rule as an invitation (`LicenceMatchesRole`, `staff-invitation.dto.ts`). |
| `attested` | Must be `true`. The administrator vouches for the licence, as on an invitation. |
| `reason` | 8-500 characters. |
| `currentPassword` | 1-256 characters. Re-entered as for today's role change. |
| `expectedVersion` | Integer, at least 1: the membership's `version` from `GET /identity/facility-staff`. |

**Facility administrator: remove**

Body:

```json
{ "role": "lab", "reason": "Moved to the ward full time", "currentPassword": "…", "expectedVersion": 5 }
```

- No licence fields and no `Idempotency-Key`.
- A retry after success answers 409 `FACILITY_STAFF_ROLE_NOT_HELD`. The screen then reloads the list.

**Support routes**

Support sends the same bodies, with these differences:
- No `currentPassword` and no `expectedVersion`.
- `If-Match: "<version>"` and `Idempotency-Key` are required, as for every section 19 command.
- Add also needs `verificationMethod`, which records how support checked the licence. It is one of `regulator_register`, `in_person`, `officer_match`, `cac_registered_contact` or `other` (`VERIFICATION_METHODS`, `staff-licence.ts`), and the licence check is required for every licensed role (owner decision Q129 A, 19 Nov 2026).
- QA Hospital's seal (0123) still applies: support may change roles only for the QA tenant's own fictional staff.

**Answers**

- Add: `201` when a new grant is made. A replay with the same key and body answers `200` with `replayed: true`.
- Remove: `200`.

```json
{ "membershipId": "uuid", "version": 6, "roles": ["doctor", "nurse"], "replayed": false }
```

**What happens**
- An add inserts one `auth.account_roles` row for the membership. For a licensed role it also inserts one licence attestation row tied to that grant (`staff_licence_attestations.role_grant_id`, 0086). Support's attestation records `verification_method`.
- A remove revokes that one role. The revocation reason is "Role removed by the facility administrator" or "Role removed by Health ID support".
- Other roles are untouched.
- Permissions are read on every request (see section 0136), so the change applies from the member's next request. Nobody is signed out.
- Sign-in sites follow section 53's gate. For example, adding `lab` to a hospital doctor also admits them on `lab.`.
- Removing a role closes any open records-processing request the member can no longer use. This is done the way 0136 does it: status `expired`, one `identity.access-request.close` audit row each.

**The last role**
- A member must keep at least one role.
- To end someone's access, use today's `POST /identity/facility-staff/:membershipId/end`.
- An administrator's own membership, the facility administrator's membership, and platform accounts are refused, as today.

**Recovery hold**
- If the caller recovered their account in the last 24 hours, add is refused with `STAFF_RECENT_RECOVERY_HOLD`, as today's role change is (`recent-authentication.ts`).
- Remove is still allowed.

**Audit**
- One row for each success or refusal at the facility: `identity.facility-staff.role-add` or `identity.facility-staff.role-remove`.
- Support's routes write `admin.facility-staff.role-add.request` or `admin.facility-staff.role-remove.request`.
- Each row holds the membership, role, reason and outcome, never a licence number.

**Read change**
- In `GET /identity/facility-staff` and support's `GET /admin/facilities/:facilityId/staff`, each member's `roles` already lists every active role.
- Each member gains `licences: [{ role, body, numberHint, vouchedBy, vouchedAt, method }]`, one per licensed role.
- `licence` stays as it is for older screens.

### Errors

Codes marked "today" already exist. Most are in `staff-invitation-problems.ts`; `STAFF_REAUTHENTICATION_FAILED` is raised in `staff-reauthentication.service.ts:44`, and `STAFF_RECENT_RECOVERY_HOLD` in `auth/recent-authentication.ts`. The others are new.

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | Check the highlighted fields. |
| 400 | `STAFF_INVITATION_INVALID` (today) | The licence does not match the role. (Today's text is "The invitation is invalid"; this route gets its own wording.) |
| 400 | `STAFF_INVITATION_ROLE_NOT_ALLOWED` (today) | This facility cannot invite that role. |
| 400 | `FACILITY_STAFF_REASON_INVALID` (today) | Enter a reason of 8 to 500 characters. |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | Please try again. (The screen sends a new key.) |
| 403 | `PERMISSION_DENIED` | Staff management is not permitted. |
| 403 | `STAFF_MANAGEMENT_NOT_AVAILABLE` (today) | Staff management is not available at this facility. Screen wording: "Ask Health ID support to change roles here." |
| 403 | `STAFF_REAUTHENTICATION_FAILED` (today, `staff-reauthentication.service.ts`) | That password isn't right. |
| 403 | `STAFF_RECENT_RECOVERY_HOLD` (today, `recent-authentication.ts`) | This account was recovered with a verification code less than 24 hours ago; role changes are available again once that period ends. |
| 404 | `FACILITY_STAFF_NOT_FOUND` (today) | Staff member was not found. |
| 409 | `FACILITY_REVIEW_PENDING` (today) | Staff can be added once Health ID support has checked this facility. |
| 409 | `FACILITY_STAFF_SELF` (today) | You cannot change your own membership. |
| 409 | `FACILITY_STAFF_ADMINISTRATOR` (today) | The facility administrator's membership is changed by Health ID support. |
| 409 | `FACILITY_STAFF_ALREADY_ENDED` (today) | This person no longer works at the facility. |
| 409 | `FACILITY_STAFF_PLATFORM_ACCOUNT` (today) | This account's access is managed by Health ID. |
| 409 | `FACILITY_STAFF_ROLE_ALREADY_HELD` | This person already has that role. |
| 409 | `FACILITY_STAFF_ROLE_NOT_HELD` | This person does not have that role. |
| 409 | `FACILITY_STAFF_LAST_ROLE` | This is the person's only role. To stop their access, remove them from the facility. |
| 409 | `VERSION_CONFLICT` (today) | This changed meanwhile; reload before retrying. |
| 409 | `IDEMPOTENCY_KEY_REUSED` | This request was already used for a different change. Please reload and try again. |
| 428 | `IF_MATCH_REQUIRED` (support routes) | Reload the staff list and try again. |
| 503 | `STAFF_MANAGEMENT_UNAVAILABLE` (today) | Staff management is temporarily unavailable. |

### Screen notes

**Staff page**
- Show each member's roles as a list.
- "Add role" offers only the roles in `inviteOptions.roles` that the member does not hold yet, with that role's licence fields.
- "Remove" sits on each role. When only one role is left, it is disabled with the text "To stop their access, remove them from the facility."
- Ask for the password and a reason on both add and remove, as for today's "Change role".

**Governed facilities**
- The administrator sees the roles read-only, with "Ask Health ID support to change roles here."
- Support's console gets the same add and remove controls, plus "How did you check the licence?" (`verificationMethod`).

**Before this ships**
- Keep today's single "Change role" at self-signed-up facilities only.
- Show several roles read-only wherever `roles` has more than one.
- Do not offer add or remove.

### Depends on

- SX-1: session `roles` lists every role, `modules` per facility, and the role-matrix fixture.
- 0136 (role table).
- Ola's 0129, because SX-4 touches the same Identity staff code.
- Q129 A (owner decision, 19 Nov 2026).
- CHW-1 adds one more role to the list.

### Target

Release B (provisional number 0139). Size M: four routes, two database functions (facility and support), the read change, and tests.

## SX-8: Keep the open patient across a reload (planned, Release B, needs a migration: yes)

Akos items:
- P1-2 (a reload loses the open patient)

Status: planned, not live.

The owner's default "Open patient remembered for 8 hours" applies unless the owner objects. Built after Ola's 0129 (section 56), on the same kind of per-sign-in row.

**Why the server holds it.** Health IDs stay out of page addresses, and the app stores nothing on the device. So only the server can remember which patient was open. The server holds it for one sign-in, at one facility, for at most 8 hours. That is also the staff sign-in's own longest life ("Staff and platform sessions keep 8 hours", Patient sessions and self service).

### Routes

All routes are under `/api/v1`. Identity's API allows only GET and POST (section 43.4), so every write is a POST.

| Method and path | Who may call | Permission |
|---|---|---|
| `POST /auth/open-patient` | A staff session of an Identity sign-in at the `X-Facility-ID` facility, with Origin and CSRF checks. | none beyond membership; access to the patient is checked (below) |
| `POST /auth/open-patient/clear` | The same caller. | none |
| `GET /auth/session` (existing, section 56) | As today. | as today |

**Set the open patient**

Body (exactly this; no other field):

```json
{ "patientId": "uuid", "purpose": "direct-care" }
```

- `patientId`: the canonical UUID that the chart's routes already use.
- `purpose`: `direct-care` or `emergency`. Use `emergency` for a patient opened through break-glass.
- A body with `hid`, `healthId`, `matchRef` or `nin` is refused with 400. The open patient is remembered only after access is granted, and by then the screen holds the UUID.

Answer `200`:

```json
{ "openPatient": { "state": "kept", "patientId": "uuid", "expiresAt": "2026-11-20T17:00:00.000Z" } }
```

How the set works:
- Before storing anything, Identity runs the same decision as `POST /identity/authorization/check` for `read_records` at this facility, with this purpose, for this member.
- It uses the check's no-notice form (`precheck`, `identity.service.ts`), so setting the patient never sends the patient a second "Your records were opened" notice. The chart's own reads already sent it.
- A refused or unknown patient stores nothing. Both get the same answer, so this route cannot be used to test whether a UUID exists.
- A new set replaces the old one.
- `expiresAt` is the earlier of the set time plus 8 hours and the sign-in's own end.

**Clear the open patient**
- Called when the user closes the patient. The body is empty: `{}`.
- Answers `200 { "openPatient": null }`.
- It is safe to repeat.

**On the session read**

`GET /auth/session` gains `openPatient` beside `actor` and `facilitySelection`. `POST /auth/refresh` does not carry it, which keeps patient reads to a reload.

```json
{ "openPatient": { "state": "restored", "patientId": "uuid", "purpose": "direct-care",
    "expiresAt": "…", "card": { "fullName": "Amaka Okafor", "sex": "female",
    "dateOfBirth": "1990-05-01", "healthIdLast4": "AA22", "ninStatus": "verified" } } }
```

The card has the same fields as a 0132 search card, with no full Health ID. The chart loads through its normal routes.

| `state` | When |
|---|---|
| `restored` | A patient is stored for this sign-in at the facility being reported, it is under 8 hours old, and the access check still allows `read_records` with the stored purpose. |
| `ended` | The access check no longer allows it: the grant ended or was revoked, a deny directive applies, or the patient is no longer active. No card is sent, and the row is cleared. |
| `expired` | 8 hours have passed. No card is sent, and the row is cleared. |
| `unavailable` | The store could not be read. The session read still answers `200`, as in section 56, never a 5xx. |
| (field absent) | Nothing is stored, the facility being reported is a different one, the setting is off, or the caller is not a staff sign-in. Patients, account-only outreach sessions, OIDC bearer callers and service-session never get the field. |

**What clears it**
- The user clears it, or sets another patient.
- `POST /auth/facility` moves to a different facility. The clear happens in the same transaction as 0129's choice is stored, in every 0129 mode, `off` included.
- Sign-out, sign-out everywhere, or the sign-in ending (the row is read only through a live session of the same family, as 0129's is).
- An `ended` or `expired` read.

**What it does not do**
- It grants nothing. Every chart read still carries `X-Facility-ID` and goes through `authorization/check` as today, and that check sends the patient's "Your records were opened" notice as today.

**Setting**
- A new Identity setting `STAFF_OPEN_PATIENT_ENABLED` (default `false`).
- While it is off, the two routes answer 404 and the field is never sent.
- Identity refuses to start with it on while the 0140 table or its grants are missing, the same start-up check as 0129.

**Database (0140, provisional)**
- One table, `auth.session_open_patient`, one row per sign-in family. Columns: `family_id` (primary key), `account_id`, `membership_id`, `facility_id`, `patient_id`, `purpose`, `set_at`, `expires_at`, `row_version`.
- The foreign keys are as in 0129.
- Identity's runtime gets SELECT, INSERT, UPDATE and DELETE.
- A guard rejects a row for a sign-in that is not a live staff sign-in, or for a membership that is not active at that facility.

**Audit**
- A set writes `auth.open-patient.set`, naming the patient, with outcome success or denied.
- A clear writes `auth.open-patient.clear`.
- Each session read that checks a stored patient writes `auth.open-patient.restore`, naming the patient, with the state.
- The patient's access history is unchanged: restoring is not an opening.

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | Send the patient's id, not the Health ID. (For a missing or extra field, or a value that is not a UUID.) |
| 400 | `FACILITY_REQUIRED` | Choose where you are working first. |
| 400 | `PURPOSE_OF_USE_REQUIRED` | Choose why you are opening this record. |
| 401 | `AUTHENTICATION_REQUIRED` | Please sign in again. |
| 403 | `PATIENT_SCOPE_DENIED` | This is for staff accounts. |
| 403 | `FACILITY_ACCESS_DENIED` | You are not working at this facility. |
| 403 | `OPEN_PATIENT_NOT_ALLOWED` | You don't have access to this patient's records now. Ask for their Access PIN or send an access request. |
| 404 | `NOT_FOUND` | (setting off; the screen treats it as "not served") |
| 503 | `DEPENDENCY_UNAVAILABLE` | Something went wrong on our side. Please try again. |

Both routes need `X-Facility-ID`. Section 56's known gap (a refusal with no `X-Facility-ID` comes back as 503) therefore does not arise here.

### Screen notes

- After the chart opens (that is, after any read the access check allowed), call `POST /auth/open-patient`. When the patient is closed, call `.../clear`.
- On reload, read `GET /auth/session`:
  - `restored`: reopen that patient's chart with the card as its header while the chart loads.
  - `ended`: show "Your access to this patient has ended", then go to Find patient.
  - `expired`, or the field absent: open Home.
  - `unavailable`: open Home and say nothing.
- Since there is one open patient per sign-in, the patient opened last in any tab is the one restored.
- Never put the patient id in the address.

**Before this ships:** a reload opens Home, as today. Show no "restore" control.

### Depends on

- Ola's 0129 (section 56): SX-8 is rebased after it and uses the same session-family pattern and the same `POST /auth/facility` transaction.
- SX-1 (same `src/auth` code).
- ID-4 (0131) and 0132/ID-5: how a member reaches an allowed patient.
- The owner's default of 8 hours.

### Target

Release B (provisional number 0140). Size S.

## EHR-C6: Consultation drafts saved on the server (planned, Release B, needs a migration: yes)

Akos items:
- N-5 (draft save / auto-save endpoint)
- P1-13 (auto-save part only; note and visit templates are ORD-8, Release C)

Status: planned, not live.

A draft is the unfinished consultation form, saved by the server while the
clinician types, so a refresh, a dropped connection or a switch of device does
not lose it. A draft is not part of the patient's record. It is never shown to
the patient, to other staff, in the chart, the patient chat, the record
evidence, Migrate or OCR, and nothing checks it clinically (no allergy or
same-medicine check) until it is finished through the normal routes. ehr-api
only. The migration adds one table (the plan's provisional number is 0141;
numbers are given out in merge order at the cut-off). Unlike clinical tables,
this table is **not** versioned in `ehr.record_versions` and rows **can** be
deleted (clinical tables cannot: `0004:497` and `0004:514`).

Rules (owner decision Q126 A, 19 Nov 2026):
- **Author only.** Only the member who created the draft (same account, same
  membership, same facility) can list, read, save or discard it. Not another
  doctor, not a facility admin, not Health ID support. Enforced by row-level
  security on the account and membership (owner decision Q126 A, 19 Nov 2026).
- **Deleted 7 days after its last save.** A sweeper removes it for good; it
  is not kept anywhere else in the service (owner decision Q126 A, 19 Nov 2026).
- One draft per author per visit, and one per author per patient with no
  visit yet.
- Every call also needs the patient's consent, as for clinical notes:
  `read_records` to list or read, `write_records` to create or save. Discard
  needs only authorship, so a clinician can always throw away their own draft.

All routes: `X-Facility-Id`, `X-Purpose-Of-Use: direct-care`, permission
`ehr.note.write` (the clinical-notes write permission,
`clinical-notes.controller.ts`). `patientId` and `draftId` are UUIDs. No
Health ID anywhere.

The routes use only `GET`, `POST` and `PATCH`, the methods ehr-api's CORS
allows today (`services/ehr-api/src/main.ts:55`), so no CORS change is needed.

### Routes

| Method and path | Who | Permission |
| --- | --- | --- |
| `POST /api/v1/ehr/patients/:patientId/consultation-drafts` | the author | `ehr.note.write` + `write_records` consent |
| `GET /api/v1/ehr/patients/:patientId/consultation-drafts` | the author (own drafts only) | `ehr.note.write` + `read_records` consent |
| `GET /api/v1/ehr/patients/:patientId/consultation-drafts/:draftId` | the author | `ehr.note.write` + `read_records` consent |
| `PATCH /api/v1/ehr/patients/:patientId/consultation-drafts/:draftId` | the author | `ehr.note.write` + `write_records` consent |
| `POST /api/v1/ehr/patients/:patientId/consultation-drafts/:draftId/discard` | the author | `ehr.note.write` (no consent check) |
| `GET /api/v1/ehr/my-consultation-drafts` | the author (own drafts, all patients, this facility) | `ehr.note.write` |

**Create** needs `Idempotency-Key` (16-128 URL-safe characters, as every
create today, `common/idempotency.ts`). Body:

```json
{ "encounterId": "<uuid>", "formVersion": 1, "content": { "chiefComplaint": "...", "examination": "...", "diagnoses": [] } }
```

| Field | Type and limit |
| --- | --- |
| `encounterId` | optional UUID of an open or completed visit of this patient at this facility; leave out before a visit exists |
| `formVersion` | whole number 1-1000, chosen by the screen so it can read its own older drafts |
| `content` | a JSON object, at most 256 KB (262,144 bytes as UTF-8 JSON), at most 20 levels deep. The server stores it as given and does not read it |

Any other field is refused (`400 VALIDATION_FAILED`). `null` is refused for
every field.

Answer `201` (and the same answer on an idempotent replay):

```json
{ "draftId": "<uuid>", "encounterId": "<uuid>", "formVersion": 1, "rowVersion": 1,
  "sizeBytes": 1834, "createdAt": "...", "savedAt": "...", "expiresAt": "..." }
```

`expiresAt` is `savedAt` + 7 days (owner decision Q126 A, 19 Nov 2026).

**Save** (`PATCH`, the auto-save call) replaces the whole content:

```json
{ "expectedRowVersion": 3, "formVersion": 1, "content": { "...": "..." } }
```

Same limits as create. Answer `200` with the create answer's shape, new
`rowVersion`, `savedAt` and `expiresAt`. No typed reason is ever needed (a
draft is not a clinical record, so FR-1 and Q105 do not apply). A retry of a
save that already went through (same content, and the stored `rowVersion` is
`expectedRowVersion + 1`) answers `200` with the stored draft, not a conflict.

**List for this patient** answers `200` `{ "items": [ draft without content ] }`,
newest save first, at most 20.

**Read one** answers `200` with the create answer's fields plus `content`.

**Discard** (`POST .../:draftId/discard`, body `{}`) answers `204`. It is safe
to repeat: discarding a draft that is already gone answers `204` too. The
screen calls it after the consultation is saved for real (or EHR-C5 does it,
see Depends on).

**My drafts (all patients)** answers `200`:

```json
{ "items": [ { "draftId": "<uuid>", "encounterId": "<uuid>", "savedAt": "...", "expiresAt": "...",
    "patient": { "patientId": "<uuid>", "fullName": "Amaka Okafor", "sex": "female",
                 "dateOfBirth": "1990-05-01", "healthIdLast4": "AA22" } } ],
  "hiddenCount": 1 }
```

The patient fields are the waiting-list card's (EHR-C7, Release A contract).
A draft for a patient whose records the author cannot read now is not listed;
it is counted in `hiddenCount` (it is still deleted on time). At most 50
items, newest save first.

Save limit: 60 saves per member per minute (`429`).

Audit (never the content): `ehr.consultation-draft.create`, `.update`,
`.read`, `.list`, `.discard` and `.expire` (sweeper), each naming the patient,
with `sizeBytes`; `my-consultation-drafts` writes one collection row plus one
row per patient shown, as the waiting list does (EHR-C7). Refusals are
audited as every clinical read is today.

### Errors

| HTTP | Code | Message |
| --- | --- | --- |
| 400 | `VALIDATION_FAILED` | One or more request fields are invalid. (names the field) |
| 400 | `CONSULTATION_DRAFT_TOO_LARGE` | This draft is too large to save (limit 256 KB). Remove pasted text or split the note. |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | Idempotency-Key must contain 16 to 128 URL-safe characters (existing) |
| 400 | `PURPOSE_OF_USE_REQUIRED` | existing |
| 403 | `CONSENT_REQUIRED` | existing; the author's access to this patient has ended |
| 403 | `PERMISSION_DENIED` | existing |
| 404 | `CONSULTATION_DRAFT_NOT_FOUND` | This draft was not found. It may have been finished, discarded or kept for more than 7 days. (also for another member's draft) |
| 404 | `CLINICAL_RESOURCE_NOT_FOUND` | existing; the `encounterId` is not this patient's visit here |
| 409 | `CONSULTATION_DRAFT_EXISTS` | You already have a saved draft for this visit. Open it to carry on. (problem carries `draftId`) |
| 409 | `CONSULTATION_DRAFT_CHANGED` | This draft was saved from another tab or device. Reload it before you carry on. |
| 409 | `VISIT_ENTERED_IN_ERROR` | existing (EHR-C8a) |
| 409 | `IDEMPOTENCY_KEY_REUSED` | existing |
| 429 | `CONSULTATION_DRAFT_SAVE_LIMITED` | Saving too often. Your draft will save again in a few seconds. |
| 503 | `CONSULTATION_DRAFTS_UNAVAILABLE` | Drafts cannot be saved right now. Keep this page open and try again. (also on a database without the migration) |

### Screen notes

- Create the draft on the first change, then save with `PATCH` about 3 seconds
  after typing stops and at most every 10 seconds. Always send the
  `rowVersion` from the last answer.
- On opening a consultation, call the per-patient list; if a draft exists,
  offer "Carry on with your saved draft (saved 10:42)" or "Start again"
  (discard).
- Show "Saved 10:42" from `savedAt`, and "Not saved" with a retry after a
  `503` or a network error. On `CONSULTATION_DRAFT_CHANGED`, offer to load the
  newer draft.
- Show "Drafts are kept for 7 days" near the save status
  (owner decision Q126 A, 19 Nov 2026).
- Home or "My work" may show "Unfinished consultations" from
  `my-consultation-drafts`, with "N more for patients you can no longer
  open" from `hiddenCount`.
- **Before this ships:** keep the form in page memory only (the app stores
  nothing on the device) and warn before leaving the page with unsaved
  changes. Save the visit, note and vitals with today's routes (or EHR-C5's
  one call once it ships); a draft note (`status: "draft"`) is the only way
  to keep part of the work on the server today, and it is part of the record.

### Depends on

- Owner decision Q126 A, 19 Nov 2026.
- EHR-C5 (one-call consultation). Proposed: EHR-C5's body takes an optional
  `draftId`, and a successful save deletes that draft in the same
  transaction. Until that is agreed, the screen calls discard after the save
  succeeds.
- EHR-C7 card shape (Release A) for `my-consultation-drafts`.
- ORD-8 (Release C) for note and visit templates; a template fills a new
  draft on the screen only.

### Target

Release B. Size M (one table with row-level security, a sweeper, six routes,
the audit, tests for author-only access and expiry).

## MY-1: "Ordered by me" list (planned, Release B, needs a migration: yes)

Akos items:
- P1-4

Status: planned, not live.

One list of the lab requests and prescriptions this member ordered at this
facility, with their status and the facility's own lab or pharmacy progress,
so doctors stop using the lab and pharmacy work queues. ehr-api only. The
migration adds `ehr.list_my_orders` (SECURITY DEFINER) and indexes on
`(facility_id, created_by_membership_id, created_at desc)` for
`ehr.prescriptions` and `ehr.lab_requests` (the plan's provisional number is
0143). "Ordered by me" means `created_by_membership_id` is this member's
membership at the session facility (the column every order already has,
`prescriptions.service.ts` and `lab-requests.service.ts` COLUMNS).

### Routes

`GET /api/v1/ehr/my-orders`. `X-Facility-Id`, `X-Purpose-Of-Use:
direct-care`. Permission `ehr.prescription.read` for prescription rows and
`ehr.lab-request.read` for lab rows; a member with only one gets only that
kind; with neither, `403`. No patient in the path or query.

Query:

| Parameter | Type and limit | Default |
| --- | --- | --- |
| `kind` | `all`, `lab`, `prescription` | `all` |
| `state` | `open` (draft, active, on hold) or `all` | `all` |
| `since` | `YYYY-MM-DD` (Lagos day), at most 2 years back | 90 days ago |
| `limit` | 1-50 | 25 |
| `cursor` | from the last answer (16-512 URL-safe characters, as today's lists) | none |

Default reach: open orders of any age, plus ended orders (completed or
cancelled) created on or after `since`. This is the same default the owner
chose for the lab and pharmacy lists (Q123 A); `since` is the way to look
further back. Orders entered in error are never listed. Newest first.

Answer `200`, `Cache-Control: no-store`:

```json
{
  "items": [
    { "kind": "lab_request", "orderId": "<uuid>", "encounterId": "<uuid>",
      "patient": { "patientId": "<uuid>", "fullName": "Amaka Okafor", "sex": "female",
                   "dateOfBirth": "1990-05-01", "healthIdLast4": "AA22" },
      "display": "Full blood count", "status": "active", "priority": "urgent",
      "createdAt": "...", "updatedAt": "...",
      "ownProgress": { "status": "results_ready", "receivedAt": "...", "collectedAt": "...", "lastResultAt": "..." },
      "orderRoute": null }
  ],
  "hiddenCount": 2,
  "since": "2026-08-21",
  "nextCursor": null
}
```

- `display`: `testDisplay` or `medicationDisplay` (as stored).
- `priority`: the lab request's priority; for a prescription, 0125's
  `priority` when set, else `null` (section 46).
- `ownProgress`: exactly ORD-3's shapes and statuses (pharmacy: `received`,
  `accepted` once ORD-4 ships, `dispensed`, `dispensing_reversed`, `withdrawn`; lab: `received`,
  `sample_collected`, `some_results_ready`, `results_ready`; plus
  `not_received` and `unknown`). Result values are not in this list; the row
  opens the lab request.
- `orderRoute`: the existing order summary for an order sent to another
  facility (sections 21-24), or `null`.
- The patient fields are the waiting-list card's (EHR-C7). The list never
  carries a Health ID, only `healthIdLast4`.
- **Access ended:** a row is listed only while the member may read that
  patient's records now under direct care (a consent grant or 0131's
  own-facility opening). Other matching orders, including those reachable
  only by break-glass, are not listed and are counted in `hiddenCount`.

Audit: one `ehr.my-orders.list` row (filters, count, `hiddenCount`, patient
ids shown) plus one `ehr.my-orders.list.shown` row per patient shown, on
every read, as the waiting list does (EHR-C7). The progress lookups use
ORD-3's several-patient form (one call per kind for the page) and are
audited per patient as ORD-3's one-patient lookup is, except where that
form's 2-second limit applies: a patient not checked within it, or whose
refusal completes after it, is `unknown` with no `denied` row (Identity
keeps its own row of a refusal).

### Errors

| HTTP | Code | Message |
| --- | --- | --- |
| 400 | `VALIDATION_FAILED` | One or more request fields are invalid. (bad `kind`, `state`, `since` or `limit`) |
| 400 | `MY_ORDERS_SINCE_TOO_OLD` | You can look back up to 2 years. Choose a later date. |
| 400 | `INVALID_CURSOR` | existing (`clinical-context.ts`) |
| 400 | `PURPOSE_OF_USE_REQUIRED` | existing |
| 403 | `PERMISSION_DENIED` | existing; also `kind=lab` without lab-request read, or `kind=prescription` without prescription read |
| 503 | `MY_ORDERS_UNAVAILABLE` | Your orders cannot be listed right now. Please try again. (also on a database without the migration) |

### Screen notes

- An "Ordered by me" page with tabs All, Lab, Prescriptions, and a switch
  "Open only" (`state=open`). Show patient name, sex, date of birth,
  `•••• healthIdLast4`, the test or medicine, status, priority and the ORD-3
  progress words ("Results ready 11:05", "Dispensed 11:05", "Progress not
  available right now" for `unknown`).
- Show "Showing the last 90 days and everything still open" with "Look
  further back" (sets `since`).
- When `hiddenCount` is above 0: "N more orders are for patients whose
  records you can no longer open."
- Opening a row goes to the visit's order using `patientId`, `encounterId`
  and `orderId` (UUIDs), through the usual consent check.
- **Before this ships:** the per-visit lists (`GET .../encounters/:encounterId/lab-requests`
  and `.../prescriptions`, with ORD-3's `ownProgress`) are the only way. Keep
  doctors off the lab and pharmacy work queues (0136, Release A, removes
  both work-list reads from doctors).

### Depends on

- ORD-3 (wave 1, on staging). Its internal progress call takes one
  `patientId` per call (ORD-3 section). Lane D adds ORD-3's several-patient
  form (decision 4: `.../progress/batch`, at most 50 patients and 100 ids in
  all, both progress headers); MY-1 makes one call per kind for its page,
  and against an image without that form one call per patient and kind,
  at most 6 at once for the page across both kinds with one
  `OwnProgressSlots` for the page (hence still the page limit of 50).
- EHR-C7 card shape and 0131 own-facility access (Release A).
- Q123 A (decided) for the default reach.
- ORD-11 (Release C) later adds "new result" and "Seen" marks; not in this
  list.

### Target

Release B. Size M (the definer function with a per-row access check,
indexes, cursor paging, progress calls, audit, tests with ended access).

## VIT-1: Soft "abnormal" vitals warnings (planned, Release B, needs a migration: no)

Akos items:
- P1-11

Status: planned, not live.

The build plan lists this as a gap with no package; VIT-1 is the new id. It
can ship without a migration: the warnings are worked out each time from a
fixed table in ehr-api code and are not stored. Lane C.

**Hard limits already exist today.** Every vitals create and correction is
checked against fixed limits in `VitalMeasurementsDto`
(`clinical.dto.ts`) and the same CHECKs in the database (`0004:124-131`):
height 20-300 cm, weight 0.2-700 kg, temperature 20-50 °C, pulse 10-350,
breathing rate 1-100, systolic 30-350, diastolic 10-250, oxygen 0-100 %.
So BP 900 and pulse −5 already answer `400 VALIDATION_FAILED` naming the
field. Akos's report should be checked on QA against the screen. Blood
pressure must be sent as a pair (`BLOOD_PRESSURE_INCOMPLETE`,
`vitals.service.ts`).

VIT-1 adds one hard rule and the soft warnings:

- **New hard rule (code only):** diastolic must be lower than systolic on a
  create or correction (`400 BLOOD_PRESSURE_ORDER_INVALID`). Rows already
  stored are not touched.
- **Soft warnings never block a save.** They are returned with the answer.

### Routes

| Method and path | Who | Permission |
| --- | --- | --- |
| `GET /api/v1/ehr/vitals/usual-ranges` | any member who can read vitals | `ehr.vital.read` |
| `POST .../encounters/:encounterId/vitals` (existing, `vitals.controller.ts`) | unchanged | `ehr.vital.write` |
| `POST .../vitals/:vitalId/corrections` (existing) | unchanged | `ehr.vital.write` |
| `GET /api/v1/ehr/patients/:patientId/vitals/latest` (EHR-C3, wave 1) | unchanged | `ehr.vital.read` |

Request bodies do not change, so Idempotency-Key digests do not change.

**Usual ranges** (no patient, no consent check, no patient audit; `Cache-Control:
private, max-age=3600`):

```json
{ "version": "2026-11-adult-1", "appliesTo": "adults (18 and over)", "approvedBy": null,
  "ranges": [
    { "measure": "pulseBpm", "level": "far_outside_usual", "atOrBelow": 40 },
    { "measure": "pulseBpm", "level": "outside_usual", "from": 41, "to": 50 },
    { "measure": "pulseBpm", "level": "outside_usual", "from": 111, "to": 130 },
    { "measure": "pulseBpm", "level": "far_outside_usual", "atOrAbove": 131 },
    { "measure": "pulseBpm", "level": "check_entry", "atOrAbove": 251 }
  ] }
```

Draft table for the clinical lead to approve. The low bands and the very
high pulse, breathing and temperature bands follow the Royal College of
Physicians' NEWS2 score; the high blood pressure bands (systolic 180,
diastolic 110) follow common severe-hypertension thresholds:

| Measure | `outside_usual` | `far_outside_usual` | `check_entry` (probably a typing mistake) |
| --- | --- | --- | --- |
| Breathing rate | 9-11 or 21-24 | 8 or below, 25 or above | 61 or above |
| Oxygen % | 92-95 | 91 or below | below 50 |
| Systolic | 91-100 or 180-219 | 90 or below, 220 or above | above 300 |
| Diastolic | 110 or above, or 40 or below | | above 200 |
| Pulse | 41-50 or 111-130 | 40 or below, 131 or above | above 250 |
| Temperature °C | 38.1-39.0 | 35.0 or below, 39.1 or above | below 30 or above 44 |
| Height, weight | none | none | none |

`approvedBy` stays `null` until Health ID's named clinical lead signs the
table off, with the same review as the medicine and lab-test lists
(owner decision Q124 A, 19 Nov 2026). Child ranges are a later version of the
table.

**Warnings on answers.** The vitals create answer (`201`, and its replay)
and the correction answer gain:

```json
{ "warnings": [
    { "measure": "pulseBpm", "value": 135, "level": "far_outside_usual",
      "code": "VITAL_FAR_OUTSIDE_USUAL_RANGE",
      "message": "Pulse is very high: 135 a minute. Usual for adults: 51 to 110." } ],
  "usualRangesVersion": "2026-11-adult-1" }
```

For a correction the warnings are for the values after the correction. Each
measure in `vitals/latest` gains `warning` (the same object, or `null`;
for `bloodPressure`, the more serious warning of the two halves).
`warnings` is `[]` when nothing is outside the usual range. Codes:
`VITAL_OUTSIDE_USUAL_RANGE`, `VITAL_FAR_OUTSIDE_USUAL_RANGE`,
`VITAL_CHECK_ENTRY` ("Check this entry: a temperature of 45 °C is very
unlikely."). Warnings are worked out for every patient from the adult
table; the screen decides whether to show them (see Screen notes). Nothing is
stored and no audit field changes; the reads are audited as today.

### Errors

| HTTP | Code | Message |
| --- | --- | --- |
| 400 | `VALIDATION_FAILED` | One or more request fields are invalid. (existing hard limits, names the field) |
| 400 | `BLOOD_PRESSURE_INCOMPLETE` | Systolic and diastolic pressure must be supplied together (existing) |
| 400 | `BLOOD_PRESSURE_ORDER_INVALID` | The lower blood pressure number (diastolic) must be less than the upper one (systolic). Check the reading. (new) |
| 403 | `PERMISSION_DENIED` | existing (usual-ranges without vitals read) |

Warnings are never errors.

### Screen notes

- Before Save, compare the typed values with `usual-ranges` (fetch once per
  session) and show the "are you sure" step for `check_entry` and
  `far_outside_usual`; Save stays possible. After Save, show the answer's
  `warnings` next to each value.
- Show warnings only for patients 18 and over (the screen has the date of
  birth on the patient card). For younger patients show nothing until child
  ranges exist.
- BMI is worked out on the screen from height and weight (Akos's plan).
- Mark values with a `warning` in "Latest vitals" (EHR-C3).
- **Before this ships:** the hard limits above already refuse impossible
  values; show the `400` field messages. The screen may use the draft table
  above as its own copy, labelled as not yet approved.

### Depends on

- EHR-C3 (wave 1, on staging) for the `warning` on latest vitals.
- EHR-C8b: vitals entered in error get no warnings and are not in latest.
- Q124 A (owner decision, 19 Nov 2026): Health ID's named clinical lead signs the
  table off. The screen can
  ship before sign-off with `approvedBy: null`.

### Target

Release B (code only; it can ship any time after the table is agreed). Size
S.

## EHR-C8b: Vitals marked entered in error (planned, Release B, needs a migration: yes)

Akos items:
- P1-14 (latest vitals must leave out a wrong reading)
- QA open question: mark the QA test vitals record "entered in error"

Status: planned, not live.

Today a single vitals record cannot be withdrawn. A correction must keep at
least one value (`VITAL_MEASUREMENT_REQUIRED`, `vitals.service.ts`), so vitals
taken on the wrong patient stay unless the whole visit is entered in error
(EHR-C8a). EHR-C3 states this gap ("A single vital entered in error waits for
EHR-C8b"). The migration adds `ehr.vitals.status` (`recorded` or
`entered_in_error`, default `recorded`), a partial index for the latest
reading per patient and facility that leaves out entered-in-error rows, and
the patient's own read policy change (the plan's provisional number is
0142). The change goes through the existing version trigger, so the reason,
who and when are kept in `ehr.record_versions` (`0004:497`); rows still
cannot be deleted (`0004:514`).

### Routes

`PATCH /api/v1/ehr/patients/:patientId/encounters/:encounterId/vitals/:vitalId`
(new). `X-Facility-Id`, `X-Purpose-Of-Use: direct-care`, permission
`ehr.vital.write`, the patient's `write_records` consent (the same as a
correction today, `vitals.controller.ts`). Any member who may correct
vitals here may do it. UUIDs only.

Body, exactly these fields:

```json
{ "expectedRowVersion": 2, "status": "entered_in_error", "changeReason": "Recorded on the wrong patient" }
```

| Field | Type and limit |
| --- | --- |
| `expectedRowVersion` | whole number, 1 or more (the vital's `rowVersion`) |
| `status` | only `entered_in_error` |
| `changeReason` | **required**, trimmed, 3-500 characters (entering in error always needs a typed reason, FR-1 table) |

No Idempotency-Key: like other `PATCH` routes it is protected by
`expectedRowVersion`. The vital is locked (`FOR UPDATE`) before the checks.

Answer `200`: the vital as `GET .../vitals/:vitalId` returns it, with
`status: "entered_in_error"`, `statusChangedAt` and the new `rowVersion`.

Every vitals answer (list, read, create, correction, replay) gains `status`
(`recorded` or `entered_in_error`). Exact-body tests need updating.

What changes elsewhere:

| Read | Entered-in-error vitals |
| --- | --- |
| `GET .../encounters/:encounterId/vitals` | left out by default; `?includeEnteredInError=true` lists them with their status |
| `GET .../vitals/:vitalId` and `.../corrections` | still answered, with `status` |
| `GET /ehr/patients/:patientId/vitals/latest` (EHR-C3) | left out; the next newest reading is used |
| Patient's own record and patient chat; staff record evidence and staff chat (`patient-evidence.query.ts`) | left out |
| Chart summary (EHR-C4) and VIT-1 warnings, when they ship | left out |
| `POST .../vitals/:vitalId/corrections` | refused, `409 VITAL_ENTERED_IN_ERROR` |

It cannot be undone. To fix a mistake, record the vitals again.

Audit: `ehr.vital.update` naming the patient, with `enteredInError: true`;
never the typed reason or the values (as FR-1: the typed text is never in
the audit row). A refusal is audited as today.

### Errors

| HTTP | Code | Message |
| --- | --- | --- |
| 400 | `VALIDATION_FAILED` | One or more request fields are invalid. (another status, a reason under 3 or over 500 characters, an unknown field) |
| 400 | `CHANGE_REASON_REQUIRED` | Please say why you are changing this. (existing) |
| 400 | `PURPOSE_OF_USE_REQUIRED` | existing |
| 403 | `CONSENT_REQUIRED` | existing |
| 403 | `PERMISSION_DENIED` | existing |
| 404 | `VITAL_NOT_FOUND` | existing code; message becomes "These vitals were not found." |
| 409 | `VITAL_ALREADY_ENTERED_IN_ERROR` | These vitals are already marked as entered in error. |
| 409 | `VITAL_ENTERED_IN_ERROR` | These vitals were marked as entered in error. Record new vitals instead. (on a correction) |
| 412 | `VERSION_CONFLICT` | existing code; message becomes "Someone else changed these vitals. Reload them and try again." |
| 503 | `VITALS_STATUS_UNAVAILABLE` | This cannot be done right now. Please try again. (also on a database without the migration) |

### Screen notes

- Offer "Entered in error" on each vitals row of a visit. Ask for the reason
  (required), send `expectedRowVersion`, then read the list and "Latest
  vitals" again.
- History may show withdrawn readings struck through, labelled "Entered in
  error", using `includeEnteredInError=true`.
- On `VITAL_ALREADY_ENTERED_IN_ERROR` treat it as done; on `VERSION_CONFLICT`
  reload and ask again.
- Show "Latest vitals" (P1-14) at the top of the consultation from EHR-C3,
  one call per patient.
- **Before this ships:** a wrong value can be corrected
  (`POST .../vitals/:vitalId/corrections`, reason required), but a whole
  reading cannot be withdrawn. Vitals on the wrong patient leave "Latest
  vitals" and the patient's record only if the whole visit is entered in
  error (EHR-C8a for a completed visit). For the QA test record: enter the
  QA visit in error once its notes and orders are entered in error.

### Depends on

- EHR-C3 and EHR-C8a (wave 1, on staging).
- EHR-C4 (chart summary) must use the same rule when it ships.
- VIT-1 (warnings leave these out).
- No owner question.

### Target

Release B. Size S (one column and index, one route, the read filters,
policy change, tests).

## ORD-12: Refills on prescriptions (planned, Release B, needs a migration: yes)

Akos items: N-9 (refills only; strength, form, duration and quantity are live in 0125, section 46; create-as-active already works; formulary search is ORD-7).

Status: planned, not live. Owner decision Q131 A, 19 Nov 2026: yes to refills.

(ORD-12 is a new package id; the build plan lists this under its gaps as "N-9b refills".)

Before ORD-12 one pharmacy work item takes one dispensing only. `pharmacy.dispensings.work_item_id` is unique (`0023:118`), and a second dispensing answers 409 `PHARMACY_WORK_ITEM_ALREADY_DISPENSED` (Release B's `PharmacyService.dispense`, its replay lookup by key or work item). Section 13 says it too: "partial fills and refills are not modeled". The interface contract's "ORD-12. Prescription refills" has the build (0154 and the services); where this section and that one differ, that one is right.

### Routes

No new route. Changed:

| Method | Path | Who | Permission |
|---|---|---|---|
| POST | `/api/v1/ehr/patients/:patientId/encounters/:encounterId/prescriptions` | prescriber | `ehr.prescription.write` |
| GET | prescription list and read (as today, plus ORD-3) | as today | `ehr.prescription.read` |
| GET | `/api/v1/pharmacy/work-items`, `/api/v1/pharmacy/work-items/:workItemId` | pharmacy staff | `pharmacy.work-item.read` |
| POST | `/api/v1/pharmacy/work-items/:workItemId/dispensings` | pharmacist | `pharmacy.dispensing.create` |

Prescription create body: new optional field (owner decision Q131 A, 19 Nov 2026).

| Field | Value |
|---|---|
| `refillsAllowed` | whole number 0-11. Left out means none (stored as null, answered as 0). Set at creation only, like the 0125 fields. The update body never changes it; for a different number, write a new prescription. Above 0 it needs a duration (0125's `durationValue` and `durationUnit`, from which the refill interval comes; else 400 `REFILLS_NEED_DURATION`), so refills above 0 can be written only while 0125's `PRESCRIPTION_DISPENSING_DETAILS_ENABLED` is on as well. With refills above 0, the duration is how long **one fill** lasts (one supply), not the whole course: each refill opens 3/4 of it after the latest fill (a 30-day supply refilled from day 23). A whole course entered there would hold every refill back for weeks after the supply ran out (90 days: each refill from day 68), so the form and the refusal say "duration of each fill" (confirmed by the clinical owner, D10, 24 Nov 2026: decision 1 meant exactly that). The refills end on their last day (the clinical owner's decision D9, 24 Nov 2026): the earliest of the end date, the Lagos day the prescription is written plus (refills + 2) times the duration of each fill (one fill's length after the course should have finished), and that day plus 365; the form says "Refills can be collected until <date>". The limit this sets: the first refill must be able to open on or before that last day, so one fill may last at most 486 days (3/4 of it, rounded up, must not pass 365) and an end date must be no earlier than the Lagos day written plus the refill interval; a prescription whose refills could never be collected is refused 400 `REFILLS_CANNOT_BE_COLLECTED` (the clinical owner's call, 26 Nov 2026), by the database's own rule (0154's last-day function and refill interval) on the row just written, and nothing is kept. Taken only while ehr-api's `PRESCRIPTION_REFILLS_ENABLED` is on; off, it is refused 400 like any unknown field. |

Every prescription answer of the prescriptions routes (list, read, create, its replay, update) gains `refillsAllowed` (a number; none given is 0), while ehr-api's `PRESCRIPTION_REFILLS_ENABLED` is on. `ownProgress` (ORD-3) keeps its shape: `dispensedAt` stays the first fill's time (0133's claim time); the status is `dispensed` while any fill stands (is not reversed), and `dispensing_reversed`, with `reversedAt` (the latest fill's reversal), only once every fill is reversed, so a reversed refill does not read as "the dispensing was undone". The prescriber sees the refills allowed, not how many are left (clinical owner's answers, 23 Nov 2026), and is not told when a change ends them (see the screen notes).

Own pharmacy work items (no order route) gain, while pharmacy-api's `PRESCRIPTION_REFILLS_ENABLED` is on (0154's reader, `pharmacy.work_item_refills`):

```json
{ "dispensing": { "id": "…", "status": "dispensed", "reversed": false, "fillNumber": 2 },
  "lastFilledAt": "2026-11-19T11:05:00.000Z",
  "refills": { "allowed": 2, "recorded": 2, "open": false, "closedReason": "not_yet", "nextFillOn": "2026-11-27",
               "endsOn": "2026-12-19" } }
```

- `dispensing` is the latest fill (the highest fill number) and `reversed` that fill's, setting on or off; `pharmacyStep` keeps its meaning.
- `refills.closedReason` is `none_left`, `stopped`, `changed`, `ended` or `not_yet` once a fill is recorded and no further one is open now; null while open and before the first fill. `not_yet`: the refill interval is running. `ended`: the refills' last day (`endsOn`) has passed.
- `refills.nextFillOn` is the Lagos day (YYYY-MM-DD) from which the next fill may be recorded: a later day while `not_yet`, today or earlier while open; null before the first fill and once closed for another reason.
- `refills.endsOn` is the refills' last day, the last Lagos day (YYYY-MM-DD) a refill can be collected (D9, 0154's `ehr.prescription_refills_end_on`), whatever the item's state; null when the prescription allows no refill. A route-backed item answers `{ "allowed": 0, "recorded": 0 or 1, "open": false, "nextFillOn": null, "endsOn": null }`.
- "Refills left" is `allowed + 1 - recorded` while `open`.

Dispensing: the body gains an optional `fillNumber` (1-12) while pharmacy-api's setting is on; left out it is fill 1, so today's clients keep working; off, the field is refused 400 like any unknown field. The `Idempotency-Key` is required as today.
- A work item now takes up to `1 + refillsAllowed` dispensings (owner decision Q131 A, 19 Nov 2026). `fillNumber` must be the fills recorded plus one (0154's dispensing check refuses any other number for a refill, and a refill dispensed in the future; a refill entered later at its real time, after an offline period, stays allowed: it is judged on the day it is entered, as any refill, and its own time then times the next one).
- Replay is by the work item, the fill number and the request (and by this member's key, as before): the same fill with the same body answers the recorded fill (201) whatever the key, so a second press records nothing; the same fill number with another body is 409.
- The answer gains `fillNumber`: 1 is the first fill, 2 and above are refills.
- A refill also needs the prescription to be active, unchanged since the item was accepted, and its refills' last day (`refills.endsOn`, the Lagos day) not past: the earliest of the prescription's `endsOn`, the Lagos day it was written plus (refills + 2) times one fill's duration, and that day plus 365 (the clinical owner's decision D9, 24 Nov 2026). After that day a refill is refused 409 `PHARMACY_REFILL_PRESCRIPTION_ENDED` with `refillsEndedOn`, the day. So is a refill whose day (the refill interval below) would come after the last day (a late fill): it can never be collected, so it is refused as ended at once, with the last day, never told a day on which it would be refused. 0154's dispensing check does this: 0101's guard (active, at the accepted version), then, for a refill only, the refill count and the last day. A first fill is not checked against `endsOn` or the last day, as today.
- The refill interval (a new safety rule set by the clinical owner, 24 Nov 2026): a refill opens on the Lagos day of the item's latest fill not reversed plus 3/4 of the prescription's duration in days, rounded up (a day 1, a week 7, a month 30; at least 1). Before that day it is refused 409 `PHARMACY_REFILL_TOO_SOON` with `refillOpensOn`, the day it opens. With every fill reversed there is no wait. No override in this package: for an earlier supply, a clinician writes a new prescription.
- A reversed fill still counts as used. A reversal never gives a refill back, as today a reversed dispensing counts as done. Only the latest fill can be reversed.

Routed prescriptions (an outside pharmacy) do not carry refills in this package, as the 0125 details don't ("item 4b, later"). After the hospital pharmacy's first fill, refills stay at the hospital pharmacy. The prescriber may route to an outside pharmacy only until the hospital pharmacy starts dispensing (Q119 and Q121 A). Splitting one prescription across several pharmacies is a later project.

Pharmacy work list:
- Its default stays open work plus the last 90 days (Q123 A).
- One row per item, whatever its number of fills (setting on or off).
- An own item is open while it has no fill, or while a refill is open now (fills recorded below `1 + refillsAllowed`, the prescription active at the accepted version, its refills' last day not past, its refill day come, the setting on). An item whose refills ended (`ended`: the last day has passed, or the next refill would open only after it) is done work. Open items are listed whatever their age, those waiting for a first fill first (oldest first), then those with a refill open (the refill that opened first first); done items keep the 90-day window. A refill not yet due is done work ("Refill from <date>"), and is open work again from its day. pharmacy-api finds the items with a refill open through 0154's `pharmacy.open_refill_work_items()` (no ids, at most 200, from the facility's prescriptions that allow refills), so a refill that is open is listed however many items were filled after it, and asks the per-item reader only about the rows it shows.
- pharmacy-api asks the open refills under their own 3-second limit, kept as a guard (the clinical owner's D10). When they (or the per-item reader) cannot be read, the list answers without them and says `refillsUnavailable: true` (the open refills' failure is logged as an error, the per-item reader's as a warning); the screen then says "Refills could not be loaded" (a due refill may be missing from the open work).
- The cost (the clinical owner's decisions D8 and D9, 24 Nov 2026, built): both refill readers read the prescriptions under 0154's refill scan marker, so the prescriptions' read policies no longer run per row (about 10 ms a row before, under production's owner kind). The open refills read the facility's prescriptions that allow refills and were written in the last 365 days: under production's owner kind every one of them, ended or not, its last day checked on each (about 10 microseconds a row; only an owner that bypasses row-level security leaves the ended ones out inside the index), so their cost no longer grows with the facility's refill history. They then read the work items and fills of the live ones (about 0.15 ms each under production's owner kind for a pharmacist on the own-work basis) and ask the work items' read policies only of the due items they answer, until 200 pass, so their cost does not grow with how many refills are open at once (before the review of 24 Nov 2026 it grew about 2 ms for each, and reached the 3-second limit at about 1,400-1,500 open at once). A clinician or a nurse, who may open the work list (`pharmacy.work-item.read`) but reads on consent alone, pays the consent test on those rows instead: about 1.5-1.9 ms for each live refill prescription it may not read and about 3.4-3.9 ms for each it may, so its open refills reach the 3-second limit at about 1,800 or about 800 of them and its list then says refillsUnavailable (the answer stays correct; measured in the fifth round of that review). Measured at 20,000 items, under production's owner kind: the open refills 0.06-0.11 s with 200 refills open at once, 0.30-0.40 s with 2,000, 1.4-1.5 s with 10,000 (the 3-second limit at about 20,000); the whole list request 3.7-4.3 s with 200 open (8.2-9.8 s before the marker), 3.9-4.3 s with 2,000 and 5.0-5.5 s with 10,000 (before this review, with 2,000 open at once, the open refills stopped at 3 s and the request took 7.0-7.7 s with refillsUnavailable).

Audit: today's `pharmacy.dispensing.create` row, plus `fillNumber` on a refill. No new patient read, so no new audit row.

Events: every fill writes `MedicationDispensed` (the patient's record shows every dispensing); `fillNumber` is in its payload on refills only. notification-worker sends one notice per event (it deduplicates by event id, never by work item).

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | Names `refillsAllowed` (not a whole number 0-11, or `null`). |
| 400 | `REFILLS_NEED_DURATION` | A prescription with refills needs the duration of each fill: how long one supply lasts, not the whole course. Add it, or set refills to 0. |
| 400 | `REFILLS_CANNOT_BE_COLLECTED` | No refill of this prescription could ever be collected: refills end on <day>, before the first refill would be due (<day> at the earliest). Use a shorter duration of each fill or a later end date, or set refills to 0. (With `refillsEndOn` and `firstRefillOn`.) |
| 400 | `VALIDATION_FAILED` | Names `fillNumber` (not a whole number 1-12, or `null`; any `fillNumber` while pharmacy-api's setting is off). |
| 409 | `PHARMACY_NO_REFILLS_LEFT` | No refills are left on this prescription. Ask the prescriber for a new one. (Also a refill of an item from another facility's order route.) |
| 409 | `PHARMACY_REFILL_PRESCRIPTION_ENDED` | The refills on this prescription ended on <date>. Ask the prescriber for a new one. When the last day is today or later (a late fill: this refill would open only after it): The refills on this prescription end on <date>, before this refill would be due. Ask the prescriber for a new one. (`refillsEndedOn`, YYYY-MM-DD, the refills' last day.) |
| 409 | `PHARMACY_REFILL_TOO_SOON` | This refill is too early. It can be dispensed from <date> (`refillOpensOn`, YYYY-MM-DD, the Lagos day). |
| 409 | `PHARMACY_FILL_NUMBER_CHANGED` | Another fill was recorded since the item was read (`fillsRecorded` says how many). |
| 409 | `PHARMACY_DISPENSING_NOT_LATEST_FILL` | A reversal of a fill that is not the item's latest. |
| 409 | `PHARMACY_DISPENSED_IN_FUTURE` | The dispensing time is later than now, so it was not recorded. Record it again. (A refill, or a first fill on a prescription that allows refills, dated after now; pharmacy-api never sets that time, so the screens do not meet it.) |
| 409 | `PHARMACY_WORK_ITEM_ALREADY_DISPENSED` | Unchanged, for a first fill (no `fillNumber`, or 1) on an item that has one, with another body. |
| 409 | `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE` | Unchanged (0101): held, stopped, changed or entered in error. |
| 412 | `PHARMACY_WORK_ITEM_VERSION_CONFLICT` | Unchanged. |

### Screen notes

- **Before this ships:** hide a refills field. Next to Quantity, show "Refills are not available yet. Write a new prescription for each fill." Do not put refills in the instructions text: the pharmacy cannot record a second fill today.
- **After:**
  - Prescribe form: "Refills" (0-11, default 0); above 0 the duration is required and labelled "Duration of each fill" ("Refills need the duration of each fill"), with "Each refill can be collected from <3/4 of it> after the last one" (for 30 days: "from day 23") and "Refills can be collected until <date>" (the earliest of the end date, today plus (refills + 2) times the duration of each fill, a week 7 days and a month 30, and today plus 365, today being the Lagos day). The duration is one supply, not the whole course.
  - Prescription row: "Dispensed 11:05 · 2 refills allowed" (the prescriber sees the refills allowed, not how many are left). Once the refills are closed by what the prescriber's page already knows (the prescription held, stopped, past its end date or past the refills' last day, or changed after the first fill), show "Refills ended" instead of "N refills allowed". This is the website slice's; no backend change in this package.
  - Prescription edit, when `refillsAllowed` is above 0 and `ownProgress` is dispensed: "Changing this prescription ends its remaining refills. To extend a course, write a new prescription." (Any change after the first fill, a later end date included, ends them, and nothing else tells the prescriber.)
  - Pharmacy: "Fill 2 of 3" (`dispensing.fillNumber` of `refills.allowed + 1`), with "Last dispensed 19 Nov" (`lastFilledAt`). Offer Dispense again only while `refills.open`, sending `fillNumber: refills.recorded + 1`; while `closedReason` is `not_yet`, show "Refill from 27 Nov" (`nextFillOn`) instead; show "Refills until 19 Dec" (`endsOn`) while refills remain; once `closedReason` is `ended`, "Refills ended on 19 Dec" when that day has passed, and "Refills end on 19 Dec, before the next one is due" when it has not (a late fill: the next refill would open only after the last day); offer Reverse on the latest fill only. On the error, show the screen's own words for its code. When the list says `refillsUnavailable` (`@hid/api-client`'s `listWorkQueue`), show above it: "Refills could not be loaded. Some refills that are due may not be listed. Reload the list; if this keeps happening, tell your administrator."
  - When routing to an outside pharmacy: "Refills apply at this hospital's pharmacy only."

### Depends on

- 0125 (section 46) and 0101 (dispensing guard).
- ORD-2 (0133, own pharmacy work) and ORD-3.
- Q123 A and Q119 and Q121 A (decided). Q131 A (decided 19 Nov 2026).
- ORD-11 does not notify for refills, only for the first fill and reversals. (The patient's notice from `MedicationDispensed`, notification-worker, comes for every fill.)

### Target

Release B (lane D), as the build plan's default ("refills are added to the 0125 prescription details"). Size **M**. The database part is migration 0154 (provisional; the interface contract's "ORD-12. Prescription refills" has it as built):
- a nullable `refills_allowed` column and its CHECK on `ehr.prescriptions`, and `fill_number` with its CHECK on `pharmacy.dispensings`;
- replacing the unique `work_item_id` on `pharmacy.dispensings` with a unique (`work_item_id`, `fill_number`);
- 0101's guard with a refill block, and 0133's claim function, which today refuses every second fill, replaced so a refill needs the item's live, dispensed, own claim;
- the refill interval in that check (a refill before the latest unreversed fill's Lagos day plus 3/4 of the duration is refused `REFILL_TOO_SOON`), and the CHECK that refills above 0 need 0125's duration;
- a new reader for pharmacy-api, `pharmacy.work_item_refills(uuid[])` (refills allowed, fills recorded, whether a refill is open, why not, the day the next fill opens and the refills' last day), since the Pharmacy runtime cannot read `ehr.prescriptions`; and `pharmacy.open_refill_work_items()` with its index on `ehr.prescriptions` (the own items whose refill is open now, the refill that opened first first, for the work list); both read the prescriptions under a refill scan marker (the clinical owner's D8, 0143's form);
- the refills' last day, `ehr.prescription_refills_end_on` (the clinical owner's D9), the one place it is computed, used by the dispensing check, both readers and the open refills' index;
- the locks: ACCESS EXCLUSIVE NOWAIT on `ehr.prescriptions` and `pharmacy.dispensings` (after ACCESS SHARE on the tables it reads), retried every 100 ms for 5 seconds, or one attempt only when the runner's dry run already holds an earlier migration's locks (0148's rule; 0125's 50 × 100 ms loop has no such rule);
- the list and progress fields.

The services (built; the interface contract's "ORD-12. Prescription refills", "The services"): ehr-api's `refillsAllowed`, pharmacy-api's fill number, refusals, refills and one row per item, the event-dispatcher's `fillNumber`, `@hid/api-client`'s types. Release order: 0154, the event-dispatcher, pharmacy-api, ehr-api, both staff front ends; then pharmacy-api's setting, and ehr-api's no earlier. pharmacy-api ships only after 0154 is applied (on a database without it, it answers not ready). Rollback floor: once any refill is recorded, pharmacy-api must not roll back below its first refills-aware image. The setting goes on only after both staff front ends are ready (including the edit-dialog sentence, "Refill from <date>", "Refills until <date>", "Duration of each fill" and "Refills could not be loaded" above) and the whole work-list request has been measured at the hospital's numbers (own items, prescriptions with refills written in the last 365 days, and refills open at once: due and not yet collected) and the cost accepted in writing (the interface contract's "Before the setting goes on"). Refills above 0 need 0125's duration, so ehr-api's setting needs `PRESCRIPTION_DISPENSING_DETAILS_ENABLED` on (accepted by the clinical owner, D10). The refill interval and the expiry for refills are decided (24 Nov 2026) and built.

If the pharmacy half misses the Release B cut-off, it moves to Release C, and both settings stay off until it ships: a prescriber is never offered refills the pharmacy cannot record, and the screen keeps the "not available yet" line for second fills.

## ORD-7: Medicine and lab-test lists, and lab tests by name only (planned, Release B, needs a migration: yes)

Akos items: P0-5, N-7, N-9, R-2, R-3, P2-5.

Status: planned, not live.

Build plan of 18 Nov 2026, migration number given at merge (0144 was
provisional; ORD-4 took it), lane D. Today there is no list route:
the screen's built-in lists and Wave 0's HID-LAB codes (live contract, "Wave
0", R-2; `docs/codes/hid-lab-codes.json`) are the answer, and a lab request
must have a code (`0004:243`, F3).

### Routes

All in ehr-api (`ehr/catalog/`). Each needs `X-Facility-Id` (facility items
differ per facility). They hold no patient, so they take no
`X-Purpose-Of-Use` and write no patient audit row. The search text goes in
`q`: a `q` shaped like a Health ID or an 11-digit NIN is refused, so neither
lands in a URL or a log, and `q` is never written to an audit row or log.
Answers carry `Cache-Control: private, max-age=60`.

| Method and path | Who may call | Permission |
| --- | --- | --- |
| `GET /api/v1/ehr/catalog/status` | any staff member of the facility | facility membership only |
| `GET /api/v1/ehr/catalog/medicines?q=&limit=&doseForm=&route=` | prescribers, pharmacy staff | `ehr.prescription.write` or `pharmacy.work-item.read` (existing codes) |
| `GET /api/v1/ehr/catalog/lab-tests?q=&limit=` | lab requesters, lab staff | `ehr.lab-request.write` or `lab.work-item.read` (existing codes) |
| `GET /api/v1/ehr/catalog/facility-items?kind=` | hospital administrator | `ehr.catalog.facility-item.write` (new) |
| `POST /api/v1/ehr/catalog/facility-items` | hospital administrator | `ehr.catalog.facility-item.write` (new); `Idempotency-Key` required |
| `PATCH /api/v1/ehr/catalog/facility-items/:itemId` | hospital administrator | `ehr.catalog.facility-item.write` (new) |

The new permission goes to the `admin` role only. The SX-1 role-matrix
fixture is updated in the same PR.

**`GET .../catalog/status`** tells the screen what is live. Before ORD-7's
migration ships it answers 404. ORD-9 and ORD-10 phase 2 fill their own fields.

```json
{ "medicines": { "available": true, "version": "2026.1", "approvedAt": "2026-12-01" },
  "labTests":  { "available": true, "version": "2026.1", "approvedAt": "2026-12-01" },
  "diagnoses": { "available": false, "release": null },
  "labTestNameOnly": true, "labRequestGroups": false, "diagnosisNameOnly": false, "classDuplicateCheck": false,
  "attribution": ["This material contains content from LOINC (http://loinc.org) ..."] }
```

`labRequestGroups` (ORD-6, 0169) is ehr-api's `LAB_REQUEST_GROUPS_ENABLED`:
whether several tests may be saved in one lab request. The website offers
the multi-test form only when it is `true`; otherwise it saves one test per
request. It cannot learn this from the group route: through the gateway
that route's `503 LAB_REQUEST_GROUPS_UNAVAILABLE` is the gateway's own
`503 UPSTREAM_UNAVAILABLE`. A backend before ORD-6 sends no
`labRequestGroups`: read it as `false`. `@hid/api-client` types this answer
as `EhrCatalogStatus`.

**Medicine search.** `q` 2-100 characters after trimming. `limit` 1-25,
default 10. Optional `doseForm` is one of section 46's values (`tablet`,
`capsule`, `liquid`, `injection`, `cream`, `inhaler`, `drops`, `other`).
Optional `route` is a plain word up to 100 characters. Each word of `q` must
start a word of the generic name, another name or a brand name. Other names
and brands come from `ocr-worker/src/reading/drug-list.ts` and
`brand-names.ts` (its confirmed rows only: a brand still pending a
pharmacist's review is left out; second slice), and an item is always shown
under its generic name. Names
that start with `q` come first, then the rest in A to Z order. Withdrawn
items are never offered.

```json
{ "listVersion": "2026.1", "more": false,
  "items": [ { "codeSystem": "HID-MED", "code": "M00042",
    "display": "Amoxicillin 500 mg capsule", "genericName": "Amoxicillin",
    "strength": "500 mg", "doseForm": "capsule", "doseFormText": "Capsule",
    "routes": ["oral"], "atcCode": "J01CA04",
    "commonAdultDose": "500 mg every 8 hours",
    "matchedName": null, "scope": "national", "source": "nigeria-eml-7" } ] }
```

| Field | Type and limit |
| --- | --- |
| `codeSystem`, `code` | `HID-MED` (national) or `HID-FACILITY` (this facility's own). The code is up to 100 characters, fixed, never changed and never reused |
| `display` | 1-500 characters. It fits `medicationDisplay` |
| `genericName` | the INN, 1-200 characters |
| `strength` | up to 80 characters or `null`. It fits section 46's `strength` |
| `doseForm` | section 46's value; `doseFormText` is the list's own words (up to 80) |
| `routes` | plain words, each up to 100 characters (R-3) |
| `atcCode` | text or `null` |
| `commonAdultDose` | a hint up to 240 characters or `null`. No children's doses in the first version |
| `matchedName` | the other name or brand that matched, or `null` |
| `scope` | `national` or `facility` |
| `source` | `nigeria-eml-7`, `who-eml` or `facility` |
| `more` | `true` when more items matched than `limit` |

The prescription create route does not change (R-3, section 46). The screen
sends `display` as `medicationDisplay`, `codeSystem` and `code` as
`medicationCodeSystem` and `medicationCode`, `strength` and `doseForm`, and
one of `routes` as `routeCode`. Every value fits today's limits.

**Lab test search.** `q` and `limit` work as for medicines. Matches are on
the name and its other names (FBC, E/U/Cr).

```json
{ "listVersion": "2026.1", "more": false,
  "items": [ { "codeSystem": "LOINC", "code": "58410-2", "display": "Full blood count",
    "otherNames": ["FBC", "Complete blood count"], "specimen": "Blood (EDTA)",
    "category": "haematology", "matchedName": "FBC", "scope": "national" },
    { "codeSystem": "HID-LAB", "code": "WIDAL", "display": "Widal test", "otherNames": [],
      "specimen": "Serum", "category": "serology", "matchedName": null, "scope": "national" } ] }
```

- `codeSystem` is `LOINC`, `HID-LAB` or `HID-FACILITY`.
- `display` is 1-500 characters and fits `testDisplay`.
- `specimen` is up to 100 characters and fits `specimenTypeCode`.
- `category` is one of `haematology`, `chemistry`, `microbiology`,
  `serology`, `parasitology`, `urine-and-stool`, `hormones`, `molecular`,
  `other`.
- The 13 Wave 0 HID-LAB codes move in unchanged: same codes and names.
  Wave 0's rules still apply, so a code is never changed or reused, and the
  names stay as they are for the patient record chat's sensitive-test check.
  New HID-LAB codes follow the same rules.

**Facility items** (build plan section 6). A facility's own items show only
at that facility, marked "Added by this facility". A facility may have at
most 500 active items of each kind.

`POST` body. `kind` is required: `medicine` or `lab_test`. `display` is
required (1-500). For a medicine, `genericName` (1-200) is also required,
with optional `strength` (up to 80), `doseForm` (section 46's values) and
`routes` (at most 5 words, each up to 100). For a test, `specimen` (up to
100) and `category` are optional. Any other field is refused.

```json
{ "kind": "medicine", "display": "Artemether + lumefantrine 20/120 mg dispersible tablet",
  "genericName": "Artemether + lumefantrine", "strength": "20/120 mg", "doseForm": "tablet",
  "routes": ["oral"] }
```

Answer `201`: the item in the search shape, with `codeSystem:
"HID-FACILITY"`, `code` equal to `itemId` (a UUID), and `rowVersion`,
`active: true` and `addedAt`. A replay with the same key and body gives the
same answer.

`PATCH` body is `{ "expectedRowVersion": 3, "active": false }`. It only
withdraws an item or brings it back. To correct one, withdraw it and add a
new one.

`GET ?kind=` lists this facility's items, active and withdrawn, at most 1,000.

Audit rows: `ehr.catalog.facility-item.created` and `.changed`, with the
item and the actor. No patient is involved.

**Lab requests by name only (F3).** While `LAB_REQUEST_NAME_ONLY_ENABLED`
is `true`, `POST .../encounters/:encounterId/lab-requests` takes
`testCodeSystem` and `testCode` as optional, both or neither. `testDisplay`
is still required (1-500). The setting is ehr-api's only (unlike section
46's setting, which is set in ehr-api and pharmacy-api together). lab-api
reads no setting for it: it needs only 0166's image, whose
`AcceptEhrOrderDto` takes the pair as optional, both or neither.

- Every lab request answer (list, read, create, update, replay) gives
  `"testCodeSystem": null, "testCode": null` for a request saved by name
  only. Lab work items (own and routed) do the same.
- Sending to this facility's lab (`POST .../:requestId/lab-work-item`, and
  ORD-2) and to another facility's lab (order routes) carries the nulls. The
  route mapping already types the test code as nullable
  (`order-route.mapping.ts:89`).
- A result with no code is kept out of the patient's record chat until
  it is marked "Discussed with the patient" (0180), and a request never,
  whatever its name (the clinical owner's decision of 7 Dec 2026, #258, 7496653943, and
  her call of 8 Dec 2026 when #426 met 0180): ehr-api's `PATIENT_EVIDENCE_QUERY` reads
  only requests with a code (`l.test_code is not null`,
  `patient-evidence.query.ts:130`), lab-api's `PATIENT_SELF_LAB_QUERY`
  gates a result of a requested test with no code (`t.code is null` in
  0180's gate, `patient-results.service.ts:466`), and the record chat's
  second layer leaves out a request whose code is null or blank, and holds
  back such a result (`patient-evidence.policy.ts:876-907,1044-1064`).
  With 0180 (the clinical owner's call of 8 Dec 2026, #258) the result is read while a
  clinician's "Discussed with the patient" mark is active on its last
  released version, and the request stays out, marked or not. Only the
  name-only path writes a null code (both columns were `NOT NULL` before
  0166), so nothing a patient sees today is hidden by it. A coded test is
  still judged by its name and code (`isSensitiveTest`,
  `patient-evidence.policy.ts:751-755`).
  One read is not covered, as Ola accepted on #258: a request routed to
  another facility's lab still shows its test name and clinical
  information on the patient's Sent orders card
  (`ehr.patient_list_order_routes`, through `patientOrderRoute`).
- While the setting is off, the routes behave exactly as today. Ola asked
  on 7 Dec 2026 to keep it off; her conditions for switching it on are in
  that comment.

**Database (ORD-7's migration).**
- `ehr.lab_requests.test_code_system` and `test_code` (`0004:242-243`) and
  `lab.work_items.test_code_system` and `test_code` (`0018:27-28`) become
  nullable. A pair CHECK is added NOT VALID, then validated.
- Lab's check that a work item equals its EHR order compares the codes with
  `IS NOT DISTINCT FROM`. Lab-api's `AcceptEhrOrderDto`
  (`accept-ehr-order.dto.ts:15-16`) makes the pair optional.
- New tables: `ehr.catalog_versions`, `ehr.catalog_medicines`,
  `ehr.catalog_lab_tests`, `ehr.catalog_facility_items` (row security by
  facility) and `ehr.duplicate_class_rules` (used by ORD-10 phase 2).
- Search uses PostgreSQL's built-in full-text search with prefix matching
  and a GIN index. No new extension is needed (only pgcrypto and vector are
  installed). So the first version does not match misspellings.
- Rows are never deleted. A withdrawn item stays readable, so old
  prescriptions keep their meaning.

**Who keeps the lists.**
- Medicines come from the Nigeria Essential Medicines List, 7th edition
  (2020). It is already recorded as a source in
  `ocr-worker/src/reading/drug-list.ts`. Gaps are filled from the WHO Model
  List. Generic names only at first.
- Lab tests: about 150, scoped by the WHO Essential Diagnostics List and
  coded with LOINC (free under its licence, with the attribution above).
  HID-LAB codes cover tests with no good LOINC code.
- Health ID's named clinical lead owns the national lists and approves every
  change to them (owner decision Q124 A, 19 Nov 2026).
- Each change is a reviewed PR to versioned seed files,
  `docs/codes/hid-medicines.json` and `docs/codes/hid-lab-tests.json`
  (HID-LAB codes stay in `hid-lab-codes.json`). It is published only after
  the lead's sign-off is recorded in the PR (owner decision Q124 A, 19 Nov 2026).
- A check like `scripts/tests/hid-lab-codes.test.mjs` proves that codes are
  unique and well formed, and that none is removed or reused.
- The governed loader (planned, lane D) loads the files. The release
  integrator runs it after the migration, never inside one. It refuses a
  file whose hash is not the signed one, switches the version in one
  transaction and keeps old versions.
- Facility admins keep their own facility's items. The lead does not review
  them.
- The lead reviews the lists every quarter. A monthly report of the most
  common names typed without a code feeds the next version. The report has
  counts only: no patient, no facility, and groups under 5 left out.

### Errors

| HTTP | Code | Message |
| --- | --- | --- |
| 400 | `CATALOG_SEARCH_TEXT_TOO_SHORT` | "Type at least 2 letters to search." |
| 400 | `CATALOG_SEARCH_TEXT_NOT_ALLOWED` | "Search by medicine or test name. Do not type a Health ID or NIN here." |
| 400 | `LAB_TEST_CODE_INCOMPLETE` | "Test code and its code system must be supplied together." |
| 400 | `VALIDATION_FAILED` | existing (unknown field, `null`, bad `limit`, `doseForm`, `kind` or `category`); also a `q` with a control character other than tab (U+0000 included: "q must not contain control characters"), before the database, as for ORD-9's diagnosis search (since 0152's ehr-api; Rahman's last look at #320) |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | existing (`common/idempotency.ts:8-11`) |
| 403 | existing permission refusal | — |
| 404 | `CATALOG_ITEM_NOT_FOUND` | "This list item was not found at this facility." |
| 409 | `FACILITY_ITEM_EXISTS` | "This facility already has an active item with this name." |
| 409 | `FACILITY_ITEM_LIMIT` | "This facility already has 500 items of this kind. Withdraw one first." |
| 409 | `IDEMPOTENCY_KEY_REUSED` | existing |
| 412 | `VERSION_CONFLICT` | "This item changed since it was loaded. Reload and try again." |
| 429 | `CATALOG_SEARCH_LIMITED` | "Too many searches. Please wait a minute and try again." (300 searches per 5 minutes per membership) |
| 503 | `CATALOG_UNAVAILABLE` | "The list cannot be searched right now. You can type the name instead." |

### Screen notes

- **Before ORD-7's migration ships** (the status route answers 404):
  - Keep the built-in lists (68 medicines, 26 tests).
  - Send HID-LAB codes for the 13 tests that have no LOINC code (Wave 0
    R-2).
  - Require a code on every lab request. A name-only request is refused
    today.
- **After it ships:**
  - Call `catalog/status` once per page load.
  - When `medicines.available` or `labTests.available` is true, switch that
    type-ahead to the search route. Wait about 250 ms after typing stops,
    and keep the last answer for the same `q`.
  - Show "Added by this facility" on `scope: facility`.
  - Show `commonAdultDose` as a hint. Never fill it into the dose fields.
- **Free text:** offer "Use '<typed text>' as written" under the results.
  When `labTestNameOnly` is true, send `testDisplay` alone. Otherwise keep
  the "a code is needed" rule.
- Expect `testCode` and `testCodeSystem` to be `null` on lab request
  answers and lab work items.
- On 503 or 429, fall back to the built-in list or typing. Never block the
  order.
- Show the LOINC attribution from `attribution` on the About or Help page.
- Several tests in one request is ORD-6 (Release C), offered only when
  `labRequestGroups` is true. Order sets and favourites are ORD-8
  (Release C).
- Admin screen: a "This facility's medicines and tests" list with Add and
  Withdraw.

### Depends on

- 0125 (section 46): `strength` and `doseForm` on prescriptions.
- Wave 0 HID-LAB codes.
- Q124 A (owner decision, 19 Nov 2026): Health ID's named clinical lead
  approves list changes, including the first load.
- Licence checks before the first load:
  - LOINC attribution text.
  - WHO Model List terms. We copy only generic names, strengths and forms.
  - WHOCC terms for using ATC codes in a commercial product. This is an open
    point with no decision yet, to be decided before this section is built.
    Until it is decided, `atcCode` stays `null`.
  - The owner's confirmation that the Nigeria Essential Medicines List, 8th
    edition ("All rights reserved"), may be used for its facts.
  - Both answers are recorded in the sign-off (second slice, `licences`).
- ORD-2 (0133) and order routes for the name-only send paths.
- SX-1 fixture for the new permission.

### First slice: the lists and their search (0149, draft, not live)

Built on 23 Nov 2026 (lane D) as the design note on hid-system#258 set
out. The number 0149 is provisional and is given in merge order after
Release B. Nothing is loaded: the lists stay empty until the clinical lead
signs a version (Q124 A) and the governed loader (a later slice) loads it.

- **Built:** `ehr.catalog_versions`, `ehr.catalog_medicines` and
  `ehr.catalog_lab_tests`, the two searches and the status, as above.
  `GET .../catalog/status`, `.../catalog/medicines` and
  `.../catalog/lab-tests` work as the tables above say, with these
  choices:
  - The fixed codes are the combined list's ids (hid-system#312):
    `MED-nnnnn` under `HID-MED`, and each test's LOINC or HID-LAB code.
  - `display` is the generic name with a capital first letter, then the
    strength, then the list's form words in lower case ("Amoxicillin 500
    mg capsule"). `genericName` is the list's INN as written (lower case).
  - `source` is the list's own value: `nigeria-eml-8`, `who-eml-24` or
    `hid-common-tests` (#312).
  - A lab test's `category` may also be `blood-bank`, `immunology` or
    `histopathology`, which the combined list uses (twelve values in all).
- **Fixed ids:** `ehr.catalog_retired_codes` keeps each id the loader
  drops, and insert triggers refuse a retired id, an id whose medicine
  (generic name, strength, dose form) or test (code system, code, name)
  differs from an earlier version's, and a lab code another id held. So a
  code is never changed or reused, in the database as well as in the seed
  file's test.
  - `atcCode` is always `null` until the WHOCC terms are settled, though
    the table can hold the code.
  - `attribution` is read from the active versions: each loaded version
    records the notices its sources require (at most 5). A list that is
    not available shows none.
  - A list is `available` only when its active version offers at least one
    item. `approvedAt` is the Lagos day of the sign-off, and `fileSha256`
    (an addition to the shape above) is the sha256 of the signed seed file
    the version was loaded from, so support can tell which list a clinician
    searched; both are `null` when the list is not available.
  - `listVersion` is `null` when nothing matched.
  - A search matches when each word of `q` starts a word of the generic
    name or of one other name. Words are split at anything that is not a
    letter or digit, in `q` and in the names alike (the index and the
    per-name checks use the search's own split), so "co-amox" finds
    co-amoxiclav, "E/U/Cr" finds electrolytes, and "MTB/RIF", "HIV 1/2",
    "COVID-19", "U/A" and "G&XM" find the tests named so. Only the first 6
    words count, each cut to 40 characters;
    `q` never reaches the query parser as typed, so brackets or operators
    answer nothing, never an error. Brand names come with the seed files
    (they are other names, the confirmed brands only; second slice).
  - The order: names that start with `q` first, then by name in the "C"
    collation, then strength and the list id, so it is the same on every
    load.
- **Immutability:** a loaded row never changes; a correction or a
  withdrawal is a new version. Triggers refuse UPDATE, DELETE and TRUNCATE
  on the two lists, and on a version anything but the loader's switch
  (`active`, `loaded_at`, and `sealed` from false to true). The loader
  switches the old version off, then the new one on, in one transaction
  under SHARE ROW EXCLUSIVE on the versions.
  - **Sealed versions:** a version is sealed when it goes live (an active
    version is always sealed) and stays sealed. The lists' insert triggers
    refuse a row for a sealed version (55000 `CATALOG_VERSION_SEALED`),
    reading the version row FOR SHARE so an insert and a switch wait for
    each other. So a live or replaced version never gains a row its signed
    file did not hold; only a version still loading takes rows.
  - Each version also records the sha256 of the approvals file that holds
    the lead's sign-off (`approvals_sha256`), which never changes, like the
    approval reference.
- **Refusals:** `q` missing or under 2 characters gives
  `CATALOG_SEARCH_TEXT_TOO_SHORT`. Characters are counted as the database
  counts them (code points), so an emoji alone is too short. `q` over 100
  characters, a bad `limit`,
  `doseForm` or `route`, or a parameter given twice or unknown gives
  `VALIDATION_FAILED`. `q` containing `HID-` and Health ID characters, a
  six-character word of the Health ID alphabet mixing letters and digits,
  or a run of 11 or more digits (spaces and hyphens ignored) gives
  `CATALOG_SEARCH_TEXT_NOT_ALLOWED`, before any search.
- **429:** 300 searches per 5 minutes per membership, counted in each
  ehr-api instance, not across instances. Refused texts do not count.
- **On a schema without 0149:** the status answers 404
  `CATALOG_NOT_AVAILABLE` ("The medicine and lab-test lists are not
  available yet."), so screens keep their built-in lists; the searches
  answer 503 `CATALOG_UNAVAILABLE`. Any other database failure is 503
  `CATALOG_UNAVAILABLE`, logged with its SQLSTATE only.
- **Caching and audit:** `Cache-Control: private, max-age=60` is set only
  on an answer; a refusal keeps `private, no-store`. Only refusals are
  audited (the method and route, never `q`).
- **Not in this slice:** facility items and `ehr.catalog.facility-item.write`,
  lab requests by name only (`labTestNameOnly` stays `false`), the
  loader and seed files (the loader records each id it drops in
  `ehr.catalog_retired_codes`, which is in this slice),
  `ehr.duplicate_class_rules`, and the screens.
- **Checks:** the database suite `catalog-search` (59 cases), the ehr-api
  spec (68 tests), and three steps in
  `verify-prescription-details-runtime.mjs`: before a list, with a list
  loaded by owner SQL (the doctor and the pharmacist search), and the
  refusals and the audit rows.

### Second slice: the seed files and the governed loader (draft, not live)

Built on 23 Nov 2026 (lane D), stacked on the first slice; Rahman's review
of hid-system#319 built in (five rounds). No migration and no route: three
scripts in `services/ehr-api/scripts`, the approvals file, and an opt-in
phase of the deploy tool. Nothing is loaded until the clinical lead signs a
file.

- **Seed files:** `catalog:build-seeds` turns the combined list (#312) into
  `hid-medicines.json` and `hid-lab-tests.json` (format
  `hid-catalog-seed/1`). The bytes are stable, so the sha256 the lead signs
  is reproducible, and `--check` fails on any drift. The builder prints what
  the lead signs with each file, opening with the record of Ola's brand
  decision (`brandDecision`, below): what was held back and why, how every
  Wave 0 code stands (kept ones included), every brand added (brand ->
  generic, on how many items) and every brand left out, with why. It reads
  `brand-names.ts` with Node's own TypeScript type stripping, so it needs
  Node 22.18 or later; on an older Node it stops first with a plain line
  naming the version it needs (exit 2, nothing built).
  - A row the database would refuse is **held back** with why (for example
    a strength over 80 characters, or a test with no code), never cut or
    guessed. The seed lists its held-back rows, so the lead signs with them
    in view.
  - Every gap in the ids must be a retired id with a reason, and no retired
    id may still be a row. A retired id whose row the builder holds back
    stops it with "MED-00002 is held back in this seed and also listed as
    retired; fix the row, do not retire it; nothing built" (exit 2, one
    line): retired, the row would be gone for good, though it only needs
    fixing.
  - Everything the builder reads is inside that one-line handling: a file
    that cannot be read or is not JSON, a broken CSV (an unclosed quote: "the
    combined list <file>: CSV: a quoted field is not closed; nothing built";
    a row with the wrong number of fields), any other list it cannot make
    into seeds, or a seed that would not load (an HID-LAB code that is not
    Wave 0's) stops it with one plain line, exit 2, nothing built. Both
    seeds are built and checked in memory first and written only when both
    are good, each under a temporary name and then renamed into place, so a
    bad lab-test list never leaves a new medicine file behind, and seeds
    already there stay as they were. A seed file it cannot write is one line
    too (exit 1).
  - **ATC codes:** `atcCode` is `null` in the seed unless the builder is run
    with `--with-atc`, which it refuses until a medicine sign-off of that
    version records the WHOCC terms answer (`licences.whoccAtc`).
  - **Brand names:** only the confirmed rows of `ocr-worker`'s
    `brand-names.ts` go into `otherNames`, so they are signed with the file
    (Ola's clinical decision, round 2 of #319). The file has two review
    statuses: `coordinator-curated` (the brands curated before the table,
    which the file keeps active) is the confirmed one; a row still
    `pending-pharmacist`, or of any other status, is left out. A confirmed
    brand is added only where its generic (compared without case, white
    space collapsed) is the generic name of exactly one medicine in the
    seed. A combination counts only when written as the seed writes it
    ("amoxicillin + clavulanic acid"). The brand then goes on every item
    (strength and form) of that medicine. Nothing is guessed: the builder's
    report lists every brand added and every brand left out with why
    (pending pharmacist review, or no medicine with exactly that generic
    name). When a pharmacist confirms a pending brand, it comes in with the
    next version the lead signs.
  - **Ola's check of the confirmed brands (23 Nov 2026):** the 21
    coordinator-curated brands now in the medicine seed (valium, phenergan,
    flagyl, amoxil, augmentin, septrin, rocephin, zinnat, coartem, fansidar,
    daraprim, panadol, norvasc, adalat, lasix, plasil, glucophage, ventolin,
    postinor, buscopan, voltaren) were checked by Ola as clinical owner and
    are confirmed. Brands pending a pharmacist's review stay out until a
    pharmacist confirms them. The rule above is unchanged, and so is the
    medicine seed built from #312's list (sha256
    `d6a08fe25ed63ab05ad8dfb7bddf6de022d1504188c787f73c514e50e09d3419`);
    the builder's report opens with this record (`brandDecision`), so the
    lead signs with it in view.
  - **Wave 0:** the lab-test seed reports each Wave 0 HID-LAB code as kept,
    renamed, recoded, held back (a row of that name with no code) or
    missing. An HID-LAB item whose code is not in
    `docs/codes/hid-lab-codes.json`, or is there with another name, is
    refused, so a Wave 0 code is never changed or reused.
  - The notices: LOINC's when a test has a LOINC code; the WHO Model List's
    citation (CC BY-NC-SA 3.0 IGO) when a medicine comes from it.
- **Sign-off:** `docs/codes/catalog-approvals.json` (format
  `hid-catalog-approvals/1`, empty until the lead signs). An entry names a
  file's kind, version and sha256, an approval reference and the time. A
  medicine entry also records the owner's licence answers under `licences`,
  each a reference to where the answer is kept: `nigeriaEml8` always, and
  `whoccAtc` for a file with ATC codes. It is added in a reviewed PR that
  records the sign-off; no personal names.
- **The loader,** `catalog:load --seed <file> [--dry-run]`, runs after the
  migrations, never inside one, as the schema owner. It refuses (exit 2,
  nothing written, one line ending "nothing loaded"):
  - before it connects: `--approvals` under `NODE_ENV=production` (only the
    deployed approvals file signs a load); a seed, approvals or Wave 0 file
    that cannot be read or is not JSON; a seed that breaks 0149's rules or
    Wave 0's; a seed that holds back an id and also lists it as retired
    ("MED-00002 is held back in this seed and also listed as retired; fix
    the row, do not retire it"; the load refuses it again before its first
    statement, so nothing is retired); a file whose sha256
    is not signed for its kind and version;
    a medicine sign-off without `licences.nigeriaEml8`, or a file with ATC
    codes whose sign-off lacks `licences.whoccAtc`;
  - in its transaction: a schema without 0149; a version already loaded;
    an id of the active version that the new seed drops without listing it
    in its retired ids with a reason; an id of the active version that the
    new seed holds back ("MED-00002 is in the live list but held back in
    this seed; fix the row, do not retire it");
  - a lock still busy after 5 seconds: "ehr.catalog_versions or another
    catalogue load stayed busy for 5 seconds; nothing loaded; run the
    release again at a quieter time";
  - 0149's own refusals, with the database's message: its insert triggers
    and the versions guard (SQLSTATE 55000: `CATALOG_ID_CHANGED`,
    `CATALOG_ID_RETIRED`, `CATALOG_VERSION_SEALED`) and its table checks
    (23514), for example "the database refused the load:
    CATALOG_ID_CHANGED: MED-00001 (55000); nothing loaded".

  Anything else is a failure: exit 1, also one line ending "nothing
  loaded", never a stack trace. That covers an error before it connects (a
  `DATABASE_HOST` that makes no address: "DATABASE_HOST does not make a
  database address: Invalid URL (ERR_INVALID_URL)"; a bad TLS setting), no
  database, and a connection dropped mid-load (a terminated backend, a
  failover): the loader listens for the client's `error` event, so a drop
  is never an unhandled one, and a load cut off before its commit leaves
  nothing ("terminating connection due to administrator command (57P01);
  nothing loaded").

  A drop once the load's COMMIT is sent is different: the version may have
  committed (a backend terminated while its commit waits for a synchronous
  standby has already committed locally), so the loader never says "nothing
  loaded" then. It tracks that COMMIT was sent; if the connection is lost,
  or a fatal error comes, before COMMIT's reply, it ends with its own exit
  code, 3, and one line: "load-catalog: the connection was lost during
  commit, so the load may have committed; ask for the same load again to
  settle it (it loads, or is refused as already loaded)". An ERROR reply to
  COMMIT means the load rolled back and stays a refusal or a failure, and a
  connection the client already knew was lost is never sent COMMIT, so both
  still end "nothing loaded".

  The loader's exit codes: 0 loaded (or a dry run rolled back), 1 a
  failure with nothing loaded, 2 a refusal with nothing loaded, 3 the
  connection lost during commit, outcome unknown.

  The database refuses a retired, changed or reused id on its own, and the
  whole load rolls back. In one transaction the loader takes its advisory
  lock and SHARE ROW EXCLUSIVE on the versions, records the new retired
  ids, inserts the version (with `approvals_sha256`, the approvals file's
  own sha256) and its rows, then turns the old version off and the new one
  on. `--dry-run`
  rolls back. It prints one line: what loaded, the seed's and the approvals
  file's sha256, and what it replaced.
- **Where it runs in production:** only in the migration image, which
  carries exactly the files the loader reads, by name, at `/app/docs/codes`
  where the loader looks: the approvals file, the Wave 0 codes
  (`hid-lab-codes.json`) and the two signed seed files. Nothing else under
  `docs/codes` ships (drafts never do); until the seed files are committed,
  their one-name pattern (`hid-medicines.jso[n]`) copies nothing.
  `verify-container-platform.mjs` checks that the image carries exactly
  those four and that no stage copies any other file from `docs/`, and a
  change to one of the four runs the build and verify gate as well as the
  staging preparation tests. A change under `docs/codes/` rebuilds the
  migration image. The deploy tool (`scripts/production_deployment.py`)
  has an opt-in catalogue phase:
  - It runs only when the release asks for it: a dispatch of "Production
    backend candidates" with `catalog_load` set to `medicine`, `lab_test`
    or both (`CATALOG_LOAD`; a push always deploys with `none`), in a
    release that carries the migration image. Any other value, a rollback,
    or a release without the migration image is refused before it starts,
    and so is a seed missing from the checkout (`CATALOG_SEED_MISSING`):
    the deploy job checks out the commit the image was built from, and the
    tool reads each asked seed's version and sha256 there.
  - It runs after the migration phase has succeeded (after the apply and the
    final plan, or after a plan that found nothing pending), before any
    service is updated: one Fargate task per seed on the migration task
    definition the release registered, its command
    `scripts/load-catalog.mjs --seed /app/docs/codes/<file>`.
  - A refusal (exit 2) stops the release (`CATALOG_LOAD_REFUSED`), and any
    other non-zero exit stops it too (`CATALOG_LOAD_FAILED`); either way the
    tool prints the loader's last line (its refusal or failure line, or
    whatever it printed last). The receipt records each load
    (`catalog_checks`: kind, `loaded`, version, the seed's and the approvals
    file's sha256, items, the version replaced). Each seed is its own
    transaction: if the lab tests are refused after the medicines loaded,
    the medicines stay loaded and the failed receipt names them.
  - A task that exits 0 has loaded its seed, so the tool names it as loaded
    at once (kind, version, the file's sha256, "evidence pending"), before
    it reads the task's log. The evidence line then replaces that entry; it
    must carry every field the receipt records (`replaced` too, `null` when
    nothing was replaced). If the line is missing or malformed, the entry
    says "evidence line missing" and the release fails with
    `CATALOG_LOAD_EVIDENCE_MISSING`. If the log cannot be read (CloudWatch
    throttling, or the lease check before the read), the entry says
    "evidence unreadable" and the release fails with that error (for
    example `AWS_ThrottlingException`). Either way the tool prints a line
    naming the seed as loaded, and the failed receipt, when the release can
    write one, names it.
  - A task that exits 3 may have loaded. The tool names the seed as
    "outcome unknown" at once (kind, version and the file's sha256 from the
    checkout), before it reads the task's log, and the release stops
    (`CATALOG_LOAD_OUTCOME_UNKNOWN`); the failed receipt names the seed so.
    The exit code is enough: a log that cannot be read (CloudWatch
    throttling, or the lease check before the read) or a line that never
    arrives changes neither the entry nor the error. The log only adds to
    what the tool prints: the loader's line, or `"log_error"` saying why it
    could not be read. The commit line under any other exit code (never
    expected) is treated the same way, the safe side.
  - **After a failure that follows a successful load** (a later seed
    refused, the evidence line missing, or the services failing after the
    catalogue phase), the operator dispatches the release again with
    `catalog_load` set to `none`. The loaded version stays loaded, and
    asking to load it again is refused ("medicine 2026.1 is already
    loaded"), so a re-dispatch that asks again cannot finish. The deploy
    tool prints this step with the failure
    (`"next": "dispatch the release again with catalog_load none"`). When
    the release ends unreconciled (the lease lost, or a rollback that could
    not be confirmed: no failed receipt, and the lease stays held), the step
    says to reconcile first: "reconcile this release first (it ended
    unreconciled and keeps the deployment lease), then dispatch the release
    again with catalog_load none". A seed that did not load is asked for on
    its own once its cause is fixed.
  - The catalogue phase stops at the first seed that does not end loaded
    with its evidence, so a seed asked for after it is never tried. The
    step names every such seed, in load order, so none asked for is
    dropped (`"catalog_not_tried"` lists them). After the medicines loaded
    without their evidence line, with the lab tests asked for too, the step
    is "dispatch the release again with catalog_load lab_test to load what
    this release did not try" rather than `none`.
  - **After a load whose outcome is unknown,** the operator dispatches the
    release again asking for that seed, which settles it: it loads, or it
    is refused as already loaded. The tool prints this step too
    (`"catalog_outcome_unknown"` names the seed, and `"next": "dispatch the
    release again with catalog_load medicine to settle it (it loads, or is
    refused as already loaded; once refused, dispatch again with
    catalog_load none)"`), after the reconcile-first step when the release
    ended unreconciled. A seed loaded before it is named under
    `catalog_loaded_before_failure` and not asked for again. A seed asked
    for after it was never tried, so the step asks for it too, after the
    unknown one: with `medicine,lab_test` asked for and the medicines'
    outcome unknown, "dispatch the release again with catalog_load
    medicine,lab_test to settle medicine and load lab_test (medicine loads,
    or is refused as already loaded; once refused, dispatch again with
    catalog_load lab_test)". The second half is needed because a refusal
    stops that release before the lab tests.
  - Not asked, the release runs exactly as before.
- **Before the first real load:**
  - #312's open points: the Wave 0 codes, the 13 uncoded tests and the four
    over-long fields. The builder shows each one until it is settled.
  - The owner's WHO licence answer (CC BY-NC-SA 3.0 IGO), before the WHO
    rows ship.
  - The owner's confirmation that the Nigeria EML 8th edition may be used,
    recorded in the sign-off as `licences.nigeriaEml8`; the loader refuses a
    medicine file without it.
  - The WHOCC terms answer, recorded as `licences.whoccAtc`, only if ATC
    codes are wanted; until then the seed is built without `--with-atc` and
    every `atcCode` is `null`.
  - The clinical lead's sign-off in `catalog-approvals.json`, and the seeds
    committed as `docs/codes/hid-medicines.json` and `hid-lab-tests.json`.
- **Proven** on a throwaway copy (NOBYPASSRLS schema owner) with #312's
  list as of 23 Nov and a synthetic approvals file recording both licence
  answers:
  - 1,616 medicines (4 held back, 4 retired) and 145 tests (13 held back)
    load. Of the 86 brands, the 23 confirmed ones are considered: 21 are
    added, onto 97 items, and ampiclox and piriton are left out (no
    medicine with exactly their generic name); the 63 pending a
    pharmacist's review are left out. Wave 0: WIDAL and EUCR kept (as
    LAB-0145 and LAB-0113), 9 recoded to LOINC, MP-SMEAR and HIV-SCREEN
    missing.
  - As the EHR runtime, every medicine name and other name typed exactly
    (1,713) finds its item, and so does every lab-test name and other name
    of two or more characters (529; "K" and "E" are under the search's
    2-character minimum). `panadol` finds the 8 paracetamol items and
    `augmentin` the 7 amoxicillin + clavulanic acid items; `lonart`,
    `ciprotab` and `clavulin` (pending) find nothing.
  - A 2026.2 that gives MED-00001 a strength is refused by 0149 ("the
    database refused the load: CATALOG_ID_CHANGED: MED-00001 (55000)"), and
    one that holds back MED-00002, live in 2026.1, is refused with "fix the
    row, do not retire it"; both exit 2, nothing written.
  - An unsigned file, `--approvals` under production, a malformed approvals
    file, a sign-off without the Nigeria EML confirmation, an ATC file
    without the WHOCC answer, a second load of a version, a held lock
    (refused after 5.07 s) and a version that drops the highest id
    (MED-01624) without retiring it are each refused with exit 2, nothing
    written. With MED-01624 retired with a reason, that version loads,
    replaces 2026.1 (kept) and records MED-01624 as retired.
  - Round 3 (same list, same seeds: medicine `d6a08fe2…`, lab tests
    `847040fb…`): the loader's backend terminated with
    `pg_terminate_backend` three times, while it waited on its advisory
    lock, on the versions table's lock and at the insert of the retired ids
    (another session holding each): each time exit 1 and the one line
    "terminating connection due to administrator command (57P01); nothing
    loaded", no 2026.2 row, nothing retired, no session left; the same
    2026.2 then loads. Round 2's loader, terminated the same way, ended with
    a 21-line "Unhandled 'error' event" trace.
  - A 2026.2 that holds back MED-00002 and also lists it as retired is
    refused (exit 2, before it connects), and MED-00002 is not retired.
    Round 2's loader loaded that file and retired MED-00002 for good. The
    builder, given MED-00002 in the retired ids while the list holds its row
    back, stops with one line (exit 2) and writes nothing. A `DATABASE_HOST`
    of "db host" ends with one line (exit 1).
  - Round 4: on a throwaway copy whose sessions commit synchronously and
    whose cluster names a synchronous standby that never connects, the
    loader's COMMIT of the medicine seed waits (wait event `SyncRep`), and
    `pg_terminate_backend` ends its backend there. PostgreSQL warns that
    the transaction has already committed locally, and medicine 2026.1 is
    loaded and active (1,616 items). The loader now ends with the commit
    line ("the connection was lost during commit, so the load may have
    committed; ...", exit 1); round 3's loader said "Connection terminated
    unexpectedly; nothing loaded". Asked for again, the load is refused as
    already loaded, which settles it. Terminated before its COMMIT (waiting
    on the versions table's lock), it still says "nothing loaded" and leaves
    nothing, and the same load then loads.
  - Round 4: #312's list with one more row whose quote is never closed
    stops the builder with one line (exit 2), and the signed seeds in the
    folder stay as they were; round 3's builder ended with a stack trace.
    The list with LAB-0001's code changed to an HID-LAB code that is not
    Wave 0's stops it with one line (exit 2) and writes neither seed; round
    3's builder wrote a new medicine file. The list itself still builds the
    same seeds (`d6a08fe2…`, `847040fb…`), and `--check` passes.
  - Round 5: the same commit proof (a backend terminated while its COMMIT
    waits in `SyncRep`, committed locally, medicine 2026.1 active with
    1,616 items) ends with the same line and exit 3; round 4's loader ended
    with it and exit 1, the code of a failure with nothing loaded, so the
    deploy tool needed the log to tell the two apart. Asked for again, the
    load is refused as already loaded (exit 2). Terminated before its
    COMMIT, the loader still ends with exit 1 and "nothing loaded" and
    leaves nothing, and the same load then loads.

### Third slice: facility items (0165, draft, not live)

Built on 26 Nov 2026 (lane D) as Ola's design note on hid-system#258
(7192389223) sets out. It takes Rahman's reviews 7167521757 and
7167526411 and the coordinator's Billing decision 7177222281 (option 2).
Numbers are given in release order at integration: booked as 0155, it
is 0165 after release H's Appointments (0155-0156) and release I's
Billing (0157-0162) and Emergency (0163-0164) (#258, 7376330388). It
was written on staging `0cfddcc9` (Release E) and uses only 0149's and
0152's objects; the branch has Release G (`75fbc62a`, 0154) merged since
28 Nov 2026 and staging `f1c068f9` (releases H and I, 0001-0164) since
3 Dec 2026, so it holds 0001-0165 with no gap. Rahman's review of #347
(7229814968) and Ola's calls on it (#258, 7241746749) are in. Lab tests
and diagnoses by name only are 0166, a later file released alone.

- **Built:** `ehr.catalog_facility_items`, its guard, the write check
  `ehr.facility_item_write_allowed()`, the search
  `ehr.search_catalog_facility_items(kind, q, limit)`, a new body for
  `ehr.catalog_status()`, and the code `ehr.catalog.facility-item.write`
  on `admin` only (owner question 5 is open: whether `org_admin`, the
  pharmacist or the lab lead also get it; another role later is one role
  row). The routes in the table above are built as follows:
  - `GET .../catalog/facility-items` takes `kind` or none (both kinds),
    and answers `{ "items": [...], "more": false }`: active and withdrawn,
    by kind, the active first, then A to Z.
  - The three facility-item routes are never kept: they answer
    `Cache-Control: private, no-store`, not the `private, max-age=60` of
    the status and the searches, since the list changes with each add and
    withdrawal.
  - Each item is in its search's shape, plus `itemId`, `kind`, `active`,
    `rowVersion`, `addedAt` and `changedAt`. A facility item has
    `codeSystem: "HID-FACILITY"`, `code` equal to `itemId`, `scope:
    "facility"`, and for a medicine `source: "facility"`.
  - A `POST` replayed with the same `Idempotency-Key` and body gives the
    same answer: the item as it was added (`active: true`, `rowVersion: 1`,
    `changedAt: null`), even if it has been withdrawn since. It adds
    nothing, and its audit row is `.created` with `idempotentReplay: true`.
  - `PATCH` asked for the state the item is already in answers it
    unchanged and changes no row; it is still audited.
  - Audit rows, one for every answer: `ehr.catalog.facility-item.created`
    (with `idempotentReplay`), `.changed` (the new state, both row versions
    and `unchanged`, `true` for a `PATCH` that changed nothing) and
    `.list-read` (the count), each with the item and the actor and never a
    name, in the same transaction as the read or write.
  - A refusal the database makes after the guards let the call in (the
    code removed since the session was read) is 403 `PERMISSION_DENIED`.
- **The status and the searches** now run in a read-only transaction that
  sets the session's facility, because 0165's status counts, and its
  search returns, only that facility's items.
  - A list is `available` when its national version or this facility's
    items offer an item. `version`, `approvedAt`, `fileSha256` and the
    notices stay the national list's; with only facility items they are
    `null`.
  - The medicine and lab-test searches return this facility's active
    items with the national ones, merged in the first slice's order
    (names that start with `q` first, then A to Z in the "C" collation),
    at most `limit` in all. The merge lowers names as JavaScript does,
    where the searches used PostgreSQL's `lower()`; they agree in a UTF-8
    ctype, which the order assumes (in a "C" ctype a non-ASCII name may be
    placed otherwise; which items match does not change). `listVersion` is the national list's (`null`
    when only facility items matched). They answer when no national
    version is active.
  - A facility medicine is filtered by `doseForm` and `route` too: with a
    filter, up to 25 of its matches are read and filtered, and `more` is
    `true` when it had more.
  - The facility search runs under a savepoint in that transaction, so each
    side works without the other: on a schema without 0165, or after a role
    bootstrap whose `runtime-grants.sql` lacks 0165's block, the medicine
    and lab-test searches answer the national list alone (the latter is
    logged by its SQLSTATE).
  - The diagnosis search reads no facility item and stays as it was.
- **Limits:**
  - at most 500 active items of each kind per facility
    (`FACILITY_ITEM_LIMIT`), bringing an item back included. The cap is
    exact under READ COMMITTED (ehr-api's), and an add or a re-activation
    under any other isolation level is refused
    (`FACILITY_ITEM_READ_COMMITTED`); an item of another facility than the
    session's is refused before the count (42501);
  - one active item per name and kind, in any letter case
    (`FACILITY_ITEM_EXISTS`), bringing an item back included; a withdrawn
    item's name is free;
  - `display` 1-500, `genericName` 1-200, `strength` up to 80 and
    `specimen` up to 100 characters, counted as the database counts them;
    at most 5 `routes`, each a plain word of letters, spaces and hyphens
    (kept in lower case, as the national list keeps them); no control
    character in any text;
  - the list answers at most 1,000 items, with `more`.
- **Privacy gate (Ola's call as clinical owner of the list).** A facility
  item's code is a UUID, so only its name can keep it out of the
  patient's own record chat. The same images carry a longer sensitive
  list (tests, conditions and medicines in ehr-api's
  `patient-evidence.policy.ts`; the test list in lab-api's copy,
  `patient-results.service.ts`), made over six rounds of Ola's calls
  (26 and 27 Nov 2026), each listed in its commit:
  - **The any-separator rule.** Each initialism matches with any run of
    marks that are not letters or digits, or none, between its letters,
    then digits only ("R.V.S.", "V-D-R-L", "H C V", "C.D.4", "H.I.V1");
    letters after a set-apart form are not read, so "Hb value" is not
    H-B-V. CD4, which ends in a digit, takes no digit after it, in any
    form: CD40, CD44 and CD45 (flow-cytometry markers) are shown, and "CD4
    count", "CD4%" and "CD4/CD8" stay hidden (Ola's call on Rahman's
    review of #347). A name of two or more parts matches with any marks or none
    between them ("Viral-load", "CA 19.9", "Hep/B"); a few take narrower
    marks where the wide form hid routine names (TP-PA, C section, and
    "Ca" and a site).
  - The HIV rapid-test kits named alone (Determine, Uni-Gold, Stat-Pak,
    OraQuick), the programme tests, the cancer, pregnancy, genotype,
    mental-health and violence tests, and in ehr-api the matching
    conditions and the antiretroviral, hepatitis and PrEP medicines.
  - **One string in both services.** lab-api builds the test pattern again
    from the same initialisms and fragments, in the same order; its spec
    checks the two strings are equal, and both query specs pin its sha256
    (`0e07e613e8795ce595dd3d87c514f260be7f09cc5d2042b261a8d8a00e9cc34d`,
    7,273 characters).
    The syntax means the same in PostgreSQL and JavaScript (no backslash
    or quote, one look-ahead).
  - A facility test's UUID code is never read as a name.
  - **Ola's decision of 7 Dec 2026** (#258, 7496653943; branch
    `feature/sensitive-test-names`, ehr-api and lab-api only, no
    migration) adds three rules to the patient-side gate:
    - **More typed names**, at the end of the test list as test words
      only, so the condition list is unchanged: "Retro" alone and the
      retroviral misspellings, RVD, RVT, HEI and HBsAg set apart in any
      way, "RV" before scr..., test or status, sero status and
      seroconversion, early infant diagnosis (or Dx), infant and DNA PCR,
      HTC (set apart in any way too), PICT, the tie-breaker, HAART labs,
      the ART clinic and ARV clinic, labs, monitoring or baseline, viral
      load misspelt and viral suppression, p24, T-cell counts, index
      (case or client), couple and partner testing, kanjamau and
      kogboogun (in a diagnosis too since Ola's call 3 for round 3);
      "Hpatitis" and "Hapatitis"; QhCG, Gravindex and urine for PT ("PT"
      alone stays shown); geno type set apart, Hb gen, Hb type,
      Hb electro and E/P, the Hb genotypes AS, AC, SS, SC and CC and the
      pairs AS/SS, AS/SC and SS/SC, sickle cell, haemoglobin phenotype and
      chromosome analysis ("Electrophoresis", "Hb A1c" and "Hb E" stay
      shown); a dried blood spot written out, beside DBS (the national
      list's specimen of the infant HIV test, LAB-0045); drug tests,
      tramadol, codeine, opioids, marijuana, Indian hemp, toxicology,
      cotinine, alcohol tests and blood alcohol, Rohypnol and
      methamphetamine. Two reviews of the branch on 7 Dec 2026 added, for
      Ola to confirm: HTC set apart, "RV scr", early infant Dx, the ARV
      names, the misspellings "Reteroviral", "Retriviral", "Rtroviral",
      "Virol load" and "Hapatitis", index case or client testing, Hb type,
      the Hb genotypes beyond AS and SS, the dried blood spot, blood
      alcohol and methamphetamine. "Rapid test", "Screening test",
      "Serology", "First Response" and "HCT" are not added: the next two
      rules cover them.
    - **Ola's calls for round 2** (7 Dec 2026, #258) added the names the
      review left out, as test words only: hepatitis and genotype one
      letter out, as whole words (a letter left out, changed or added, or
      two swapped: "Epatitis B", "Hepaitis B", "Gentotype", "Genotpe"; no
      ordinary word is one letter from either, so "Hepatic" and
      "Gentamicin level" stay shown); PT before urine ("PT (urine)", "PT,
      urine"; "PT" alone stays shown); electrophoresis before Hb
      ("Electrophoresis (Hb)"; protein electrophoresis stays shown); HbS as
      a level, percentage or fraction ("HbS level"; "HbS" alone stays
      shown) and Hb with marks between its letters before a genotype
      ("H.b SS"); ethanol as a test ("Ethanol level", "Serum ethanol");
      the infant PCR named by the baby or its age ("Baby PCR", "6-week
      PCR", "PCR at 6 weeks"); and kanjamau and kogboogun with tone marks
      or any other accent on any letter, precomposed or typed apart
      ("Kògbóògùn", "kogbóogun"). The review of round 2 added the forms
      those names still missed: kanjamau with Hausa's hooked k ("Cutar
      ƙanjamau", a letter of its own outside the accent table) or with
      k' ("K'anjamau"); the infant PCR by babies, the possessive and the
      week ("Baby's PCR", "6th week PCR", "Week 6 PCR"); ethanol with its
      specimen after it or "S." ("Ethanol (serum)", "S. ethanol"); and Hb
      electrophoresis with a word between ("Electrophoresis of
      haemoglobin", "Hb by electrophoresis"). Those two words are the only
      part of the pattern beyond ASCII: each letter's accented forms are
      listed from Unicode's decomposition table in both cases, then any
      run of combining marks but U+0345, the hooked k is written in both
      cases too, and PostgreSQL 16 (UTF8) reads them as JavaScript does
      under the C, C.UTF-8 and ICU collations. Ola's call 3 shows the
      everyday "determined": since the review of round 2 the Determine kit
      is read as a whole word, or run on into anything but "determined",
      "determinedly" and "determines" ("DetermineHIV", "DetermineHBsAg",
      "DetermineHepB", "DetermineTBLAM", "DetermineR"; "Determiner" reads
      as "DetermineR", the safe side), and "Determined" before a result
      ("Determined reactive", "Determined - R") is the kit. These
      fragments are in the shared list, so a diagnosis such as "Cause not
      determined" is shown too, as she wanted, and "Determined reactive"
      is hidden as a diagnosis.
    - **Ola's calls for round 3** (8 Dec 2026, #258), on the final check
      of round 2. Call 1: "Determined" before one of the kit's results is
      the kit again, as round 1 read it: positive or negative (pos, neg,
      P, N), weakly or strongly reactive, invalid or indeterminate, and,
      since the review of round 3, "+" and the kit's lines ("1 line", "two
      lines", "faint line"), with "result", "results" or the first test
      or line allowed between ("Determined positive", "Determined: N",
      "Determined result: positive", "Determined (1st line): negative",
      "Determined: +"); so is "Determined" before one of these test words:
      1/2, 1&2, I/II, test, kit, RDT, rapid or screening, and, since the
      review, Ag/Ab, Combo, TP, Early Detect, finger prick, strip,
      cassette and 4th gen ("Determined 1/2", "Determined RDT",
      "Determined Ag/Ab Combo", "Determined TP"). An everyday "determined"
      before one of those words is hidden too, on the safe side ("Not
      determined; test repeated", "Rh D determined: negative", "Not
      determined (N/A)", "Pyrexia, cause not determined; tests pending").
      "Determined" before any other word is the everyday word and is shown
      ("Blood group determined: O positive", "Determined by HPLC"). Call 3: kanjamau and
      kogboogun, with every accent form, the hooked k and k', are in the
      shared list, so a diagnosis typed "Kanjamau", "Cutar kanjamau" or
      "Kògbóògùn" is hidden too. Call 4: kogboogun split by spaces or
      hyphens between any two letters ("Kò-gbóògùn", "Kog boogun", "Arun
      kogbo ogun", and "Kò gbó oògùn", its three words whole), which also
      hides the ordinary Yoruba phrase "kò gbọ́ oògùn" in a diagnosis
      ("Iba ti ko gbo oogun"), on the safe side; EtOH read as ethanol
      ("EtOH level", "Serum EtOH"; "EtOH" alone stays shown, as "Ethanol"
      alone does); an alcohol level and serum, plasma, urine or breath
      alcohol, and since the review an alcohol assay, screen or
      concentration ("Alcohol (serum)" stays shown); and "H.b" before a
      genotype only with no space between the H and the b, so a
      verifier's "H. BSc" is shown, and "H b SS" with it, as she accepted.
      Call 5 pins what round 2 hid without naming it ("Fixed in 95%
      ethanol, levels of cellularity adequate", the unit "P/24 h", the
      diagnosis "Cause not yet determined - r/o malaria"). The string is
      still one in both services, now sha256
      `462002fa10ebb74694dae554046f709f05af809b83c538d63a08abfaabb72987`
      (11,740 characters), pinned in both query specs. One look-ahead, no
      quote or backslash; only the accented letters and the hooked k are
      beyond ASCII.
    - **The result's own text.** lab-api's `PATIENT_SELF_LAB_QUERY` also
      leaves a released result out when the text, the unit or the
      reference range of a value of its released version (`not exists`
      over `lab.result_revisions`; the unit and the range since Ola's call
      2 for round 2) or its specimen type matches the test list
      (with 0180, these are parts of its gate, read from the released
      version: `patient-results.service.ts:463-465`), and the record chat's
      second layer reads a lab result's `textValue`, `specimen`, `unit` and
      `referenceRange` the same way
      (`patient-evidence.policy.ts:1044-1064`). With 0180 (the clinical owner's call of 8
      Dec 2026, #258) such a result is read while a clinician's
      "Discussed with the patient" mark is active on its last released
      version, as a result with a sensitive name is. So "Rapid test" with the
      value "HIV-1/2 antibodies: REACTIVE", "Infant PCR" on a DBS
      specimen, or a result whose range reads "Non-reactive (HIV-1/2)", is
      hidden. The whole list is read in the value, the unit and the
      specimen, so a few ordinary words hide a result too ("P 24%" in a
      full blood count's differential reads as p24, "Hb as expected for
      age" as Hb AS): the safe side, pinned in the specs for Ola to see,
      who kept these as they are (round 2, call 4). Since Ola's call 2 for
      round 3 the reference range is read with the list less its
      pregnancy words (`SENSITIVE_PREGNANCY_FRAGMENTS`: the antenatal
      booking visit, "preg", pregnan... and its misspellings, each in its
      place in the list), as `SENSITIVE_RANGE_SQL_PATTERN`, one string in
      both services, sha256
      `803cc245d7ed6f21f45e7622fecc8367953c5d4845f2beaf2c34aab3fa85b6e0`
      (11,586 characters), pinned in both query specs. So an Hb, TSH or
      prolactin range with a pregnancy row ("Women (non-pregnant): 12-16
      g/dL", "Pregnancy, first trimester: 0.1-2.5 mIU/L", "Antenatal
      booking: 11.0 or more") no longer hides the result, while a range
      with HIV, hepatitis, hCG or any other word of the list still does.
      Since the review of round 3 that includes the antenatal panel (it
      includes the HIV, hepatitis B and syphilis tests: "Antenatal screen:
      non-reactive", "Booking bloods: negative") and the pregnancy test
      named ("Pregnancy test: negative", "Preg test: neg"). hCG's own
      cut-off written with pregnancy words alone ("Not pregnant: < 5
      mIU/mL", "Negative (not pregnant)") is shown, as a prolactin row is,
      since no word tells the two apart. Ola's call of 8 Dec (#258):
      shown, since production reads no range at all, a pregnancy test
      sent with no code is still hidden (rule 3), and hiding these would
      hide prolactin and other results whose ranges carry a non-pregnant
      row. The review
      of round 2 pinned more, for Ola to see: "Pt urine" (the patient's
      urine) and "PT, urine" in a value, "H.b as above", "Hb's level" and
      "6 weeks" beside "PCR". "Not determined" is shown since call 3 of
      round 2. "copies/mL", "cells/uL" and "S/CO" alone are units of other
      tests too and are shown.
    - **No code, no record chat.** A lab request or result with no code
      (0166's name-only path) is kept out of the patient's record chat,
      a result until marked "Discussed with the patient" (0180), a request
      never, whatever its name (ORD-7, "Lab requests by name only", above). A routed order
      still shows its test name on the patient's Sent orders card, which
      Ola accepted.
  A false match hides a name the patient could have seen until a clinician
  marks it discussed: the safe side. Until these images are live,
  `LAB_REQUEST_NAME_ONLY_ENABLED` stays off; Ola asked on 7 Dec 2026 to
  keep it off until her new rules are released and the website's "Use as
  written" flow has passed her review.
- **Billing: option 2** (the coordinator's decision, 7177222281). Billing's
  0158 accepts `HID-FACILITY` codes for both kinds, and 0161's stock and
  0162's hooks match a facility item by its code pair, as they match a
  national code. 0165 does not change for it. What 0165 guarantees:
  - the pair: code system `HID-FACILITY`, and the code is the item's id as
    PostgreSQL writes it (36 characters, lower case); lab-api and
    pharmacy-api copy the order's pair into the work item unchanged;
  - the id is unique and never reused: it is the primary key, the guard
    gives every add its own and refuses any change to it, and rows are
    never deleted;
  - withdrawing keeps the row and its id, and bringing it back keeps the
    same id;
  - the code reaches an order from the search answer; the create routes do
    not change, so a hand-typed `HID-FACILITY` code is possible, and it
    matches a price only if one was set for that code.
  Billing answered both open questions (#336, 26 Nov 2026: `6b92cc15`,
  `bf8c995d`, `4ebcd57c`):
  - 0158 reads `ehr.catalog_facility_items` dynamically, and only when it
    exists, so neither file waits for the other;
  - 0162 skips another facility's `HID-FACILITY` code (Rahman checked it
    against 0165's table: facility B's item is refused).
  Kept stable for those reads: the name `ehr.catalog_facility_items`, an
  ordinary table owned by the schema owner (the owner of
  `ehr.catalog_versions`); the columns `id`, `facility_id`, `kind`
  (`medicine` for Billing's `drug`, and `lab_test`) and `active`; `kind`'s
  values `medicine` and `lab_test` (otherwise 0158 refuses every facility
  price, silently); and the owner read policy, which shows every facility,
  so such a read must match `facility_id` as well as `id`.
- **Release and rollback:** 0165, then ehr-api, lab-api (the sensitive
  list) and identity-api, then the website. Release G's (and E's) images
  never read the table and get the same status answer while a facility has
  no items, so they can be rolled back to, until the floor binds:
  - **The floor:** once a facility lab test has been ordered **or a
    facility medicine prescribed**, no rollback may restore images from
    before 0165's. Their sensitive lists hide neither a dotted or kit test
    name nor most facility medicines' names, and a facility item's code is
    a UUID, so only its name can hide it (Release E's ehr-api shows
    "Tivicay 50 mg", "Sofosbuvir 400 mg", "Q-TIB" and "Oral PrEP").
  - **It binds the whole receipt, not one component.** A rollback restores
    every component's image from one receipt
    (`COMPLETE_ROLLBACK_TARGET_REQUIRED`), so once the floor binds no
    receipt from before 0165's images may be restored, identity-api's
    included.
  - **Whether it binds** is this query, recorded in the release
    declaration and run before any rollback candidate is approved, as a
    role that reads every row (both tables force row-level security: as
    their NOSUPERUSER NOBYPASSRLS owner, or as a runtime, it answers
    `false`):

    ```sql
    select exists (select 1 from ehr.lab_requests
                    where upper(btrim(test_code_system)) = 'HID-FACILITY')
        or exists (select 1 from ehr.prescriptions
                    where upper(btrim(medication_code_system)) = 'HID-FACILITY')
        as floor_binds;
    ```

  Withdrawing items stops new orders only; recorded requests and results
  keep their names. 0165's undo (owner-signed) removes admin's row, puts
  back 0152's status and may withdraw every item, then checks that no
  item is active and FORCE is back; the table stays.
- **Not in this slice:** lab tests and diagnoses by name only (0166),
  `ehr.duplicate_class_rules` (ORD-10 phase 2, waiting on the WHOCC
  terms), and the screens (the admin screen, "Added by this facility" in
  the pickers).
- **Checks:** the database suite `catalog-facility-items` on both cluster
  kinds; ehr-api's catalogue, facility-item and client contract specs;
  the sensitive-list cases in both services; identity-api's role-matrix
  and product-gate specs; and ehr-api's services run against throwaway
  0001-0165 builds as `hid_ehr_api_runtime` (27 checks on each cluster
  kind).

### Lab requests by name only (F3; 0166, draft, not live)

Built on 27 Nov 2026 (lane D) as Ola's design note on hid-system#258
(7192389223, with Rahman's reviews 7167521757 and 7167526411) sets out,
together with ORD-9's diagnoses by name only. 0166's database part, its
release, the "one way once used" rule and its undo are in ORD-9's
"Second slice, second part" below; this part is the lab request's.

- **Setting:** `LAB_REQUEST_NAME_ONLY_ENABLED` in ehr-api, off by default.
  Off, the lab request routes are exactly as today: a request with no code
  gets today's `400 VALIDATION_FAILED`, word for word. The catalogue
  status's `labTestNameOnly` is this setting.
- **It stays off until 0165's sensitive-test list build is live.** A test
  with no code is hidden from the patient's record chat by its name alone,
  and today's list lets dotted initials (R.V.S., V.D.R.L., H.C.V.) and the
  HIV rapid-test kit names through. That build ships in 0165's PR and
  images (Ola's note, "Privacy gate for facility lab tests"); 0166 does
  not change the list.
- **And it stays off after that (Ola, 7 Dec 2026, #258, 7496653943).**
  Her check of 310 typed names found common names every copy of the list
  missed ("Retro status", "RVD screening", "Kanjamau test"). Her fix, on
  `feature/sensitive-test-names` (0165's "Privacy gate" above), adds those
  names, reads a result's own text, specimen, unit and reference range,
  and keeps a test with no code out of the patient's record chat, whatever
  its name: its result until marked "Discussed with the patient" (0180),
  its request never (a routed order's test name
  still shows on the patient's Sent orders card, as Ola accepted). Before the setting is
  switched on: that fix released, the website's "Use as written" flow past
  her review, a dev Terraform input for ehr-api only (held false in
  production), a 0166 rollback floor in the next declaration, and the
  switch-on time recorded on #258.
- **On:** `POST .../encounters/:encounterId/lab-requests` takes
  `testCodeSystem` and `testCode` as optional, both or neither.
  - One without the other is `400 LAB_TEST_CODE_INCOMPLETE` ("Test code and
    its code system must be supplied together."). `null` or empty text is
    `400 VALIDATION_FAILED`, as for every optional field. `testDisplay` is
    still required (1-500).
  - A request by name only is saved with both codes null, and every lab
    request answer (list, read, create, update, replay, the chart summary's
    open requests) gives `"testCodeSystem": null, "testCode": null`.
  - A coded request is checked, saved and sent as before, and keeps its
    Idempotency-Key digest, so a retry across the switch replays.
- **Sending it to this facility's lab** (on create, on activate or resume,
  and `POST .../:requestId/lab-work-item`) carries both codes as null.
  lab-api's `AcceptEhrOrderDto` takes the pair both or neither from 0166's
  image on: both null (or left out) is accepted, and one without the other
  is `400 VALIDATION_FAILED` on the missing one. The work item and its
  requested test keep both null, and lab-api's answers (an execution, its
  replayed start, the released results by order) give `test: { codeSystem:
  null, code: null, name }`. A lab-api image before 0166 refuses a null pair
  (`400`); ehr-api answers that as `409 LAB_HANDOFF_REFUSED`, naming the
  saved request. So lab-api must be at 0166's image before the setting goes
  on, and stays there after (ORD-9, "One way once used").
- **Sending it to another facility's lab** (order routes) carries the nulls
  through every step; 0166's database suite follows a name-only request
  through each one. The route mapping already typed the codes as nullable.
- **Billing:** a name-only test gets no automatic bill line and no "Not on
  the price list" row (Billing's lab work item trigger skips a null pair,
  `0162:346` at staging `f1c068f9`); the cashier adds it by hand.
- **`@hid/api-client`:** `LabAcceptEhrOrderInput` types the order ehr-api
  sends Lab, with `testCodeSystem` and `testCode` as `string | null`.
- **Where this differs from the plan above:**
  - The plan said the setting was set "in ehr-api and lab-api together"
    (corrected above to ehr-api only on 7 Dec 2026, as Ola asked on #258,
    7496653943). lab-api has no setting: from 0166's image it takes a pair
    that is both or neither, whatever ehr-api's setting, so the switch is
    in one place. The only source of a null pair is ehr-api with its
    setting on.
  - Six tables, not two (ORD-9's part below).
- **Checks:** ehr-api's `name-only-codes.spec.ts` (the settings, the body
  checks off and on, the three create routes over HTTP),
  `lab-requests.name-only.spec.ts` and the chart summary's case; lab-api's
  `name-only-tests.spec.ts`.

### Target

Release B (number given at merge).

Size: **L**.
- Code: two searches, facility items, the name-only change across ehr-api,
  lab-api and order routes, and the loader.
- Data: curating strengths, forms, routes and ATC for several hundred
  medicines and LOINC for about 150 tests needs a pharmacist and a lab
  scientist working under the lead. The data is the longer part.

## ORD-9: Diagnosis search on ICD-11, recent diagnoses, and diagnoses by name only (planned, Release B, needs a migration: yes)

Akos items: P1-12, R-1, P2-5 (and P0-5's coding ask).

Status: planned, not live.

Build plan of 18 Nov 2026, migration number given at merge (0145 was provisional), lane D. This
section follows owner decision Q124 A, 19 Nov 2026: ICD-11 is the search list, and
ICD-10 codes typed in are still accepted.

Today a diagnosis must have a code (`clinical.dto.ts:304-307`,
`0004:181`). Any code system text is accepted unchecked (Wave 0 R-1, P2-5).
The route Akos suggested, `GET /api/v1/ehr/terminology/icd10`, does not
exist and will not be built (owner decision Q124 A, 19 Nov 2026).

### Routes

ehr-api `ehr/terminology/`. `X-Facility-Id` is required, and there is no
purpose header: neither route reads a patient's record or returns a patient
id (the recent list's `display` is the clinician's own text, which may name
a patient). `q` follows the ORD-7 rules: no Health ID or NIN shapes, never
logged.

| Method and path | Who may call | Permission |
| --- | --- | --- |
| `GET /api/v1/ehr/terminology/diagnoses?q=&limit=` | anyone who records diagnoses | `ehr.diagnosis.write` (existing) |
| `GET /api/v1/ehr/terminology/diagnoses/recent?limit=` | the same; only their own | `ehr.diagnosis.write` (existing) |
| `POST /api/v1/ehr/patients/:patientId/encounters/:encounterId/diagnoses` | unchanged (`diagnoses.controller.ts:27-33`) | `ehr.diagnosis.write`; `Idempotency-Key` as today |

**Search.** `q` is 2-100 characters. `limit` is 1-25, default 10. The list
is every coded entry of the ICD-11 MMS release 2026-01 (the release
`ocr-worker/src/reading/diagnosis-list.ts` already uses), with its titles
copied verbatim (CC BY-ND 3.0 IGO: not shortened, respelled or re-cased).
Extension codes (X...) and blocks without a code are left out.

Each word of `q` must start a word of the title or of one of our own other
names. Those are `DIAGNOSIS_SYNONYMS`' names in the same file (HTN, DM,
"MP+", typhoid...), the plain-letter spelling of a title with accented
letters ("Sjogren syndrome"), and the few names the clinical owner
approved in the seed's builder (`APPROVED_OTHER_NAMES`: "down syndrome",
"gallstone"). They are kept apart from WHO's words and
contain no ICD-10 content. A code typed exactly comes first, then an
entry whose title or one of our other names is `q` itself, then those
whose title or other name starts with `q`, then, for a `q` of 2 or more
words not shaped like an ICD-11 code, those that name more of `q`'s words
(every word, not only the first 6, with "w/o", "w.o" and "w/out" read as
without and "w/" as with, that starts a word of the title or of one of our
other names, never a part of the code, nor, when `q` has the word with, a
word of a "without ..." clause; a word of `q`'s own "without ..." clause
counts only in such a clause of the entry, and the word without itself not
at all; 0167), then shorter titles.

Example for `q=falciparum`:

```json
{ "release": "ICD-11 MMS 2026-01", "more": false,
  "results": [
    { "codeSystem": "ICD-11", "code": "1F40", "display": "Malaria due to Plasmodium falciparum",
      "matchedName": "falciparum malaria" } ],
  "typedIcd10": null }
```

- `codeSystem` is always `ICD-11`.
- `code` is up to 100 characters.
- `display` is WHO's title, up to 500 characters. It fits the diagnosis
  `display`.
- `matchedName` is our own other name that matched, or `null`. Here
  `DIAGNOSIS_SYNONYMS` maps "falciparum malaria" to 1F40's title
  (`diagnosis-list.ts:214`).
- Some other names point to a block without a code: "MP+" and "HTN" map to
  "Malaria" and "Hypertensive diseases" (`diagnosis-list.ts:181`, `:212`).
  Blocks are left out of the search, so those names find nothing by
  themselves in the first version; the words of `q` still match coded titles
  as usual. Before release the clinical lead checks that no other name points
  to a narrower title than the words say (for example to "Malaria without
  parasitological confirmation"). (owner decision Q124 A, 19 Nov 2026)
- When `q` looks like an ICD-10 code (a letter, two digits or a digit and a
  letter, then optionally a dot and up to 4 more characters, such as
  `B50.9`), `typedIcd10` is `{ "codeSystem": "ICD-10", "code": "B50.9" }`
  (upper-cased). As for an ICD-11 code, any run of characters that are
  neither letters nor digits is taken off both ends first, so "B50.9." and
  "(B50.9)" are B50.9. No ICD-10 title is shipped or looked up: we hold no
  ICD-10 licence (owner decision Q124 A, 19 Nov 2026).

**Recent diagnoses.** These are the caller's own last picks at this
facility, newest first. `limit` is 1-50, default 20.

```json
{ "items": [ { "codeSystem": "ICD-11", "code": "1F40",
  "display": "Malaria due to Plasmodium falciparum", "lastUsedAt": "2026-12-03T10:42:00.000Z",
  "useCount": 14 } ] }
```

- The list is kept in its own table (`ehr.clinician_recent_diagnoses`:
  membership, code system, code, display, last used, count), at most 200
  per membership, and the oldest drop off. It is a best-effort record,
  written in the same transaction as a diagnosis with a code this member
  saves, and a save may skip it while the diagnosis still saves: when
  another save of the same membership, or of a membership whose id has
  the same `hashtext` value (even at another facility), has recorded a
  pick in a transaction that is still open, or when the record fails (the
  second slice, below).
- It holds **no patient id**, so it stays usable after a grant ends. Its
  display is the clinician's own text, which may name a patient.
- Picks are kept as saved across an ICD-11 release switch: a code the new
  release dropped, or an old title, is still offered, with nothing marking
  it, until the `codeStatus` slice changes the read (the second slice,
  below, "Across an ICD-11 release switch"). 0166 changes it: an ICD-11
  pick then comes back with the active release's title, and a dropped code
  is left out (the second slice's second part, below).
- The read is audited as `ehr.terminology.recent-read` with the count only.
- Favourites are ORD-8 (Release C).

**Diagnoses by name only, and ICD-11 codes.** While
`DIAGNOSIS_NAME_ONLY_ENABLED` is `true`:

- `CreateDiagnosisDto` (`clinical.dto.ts:299-312`) takes `codeSystem` and
  `code` as optional, both or neither. `display` is still required (1-500).
  The EHR-C5 consultation body uses the same DTO
  (`consultation.dto.ts:44-47`), so it follows.
- ICD-10 typed codes are still accepted exactly as today (owner decision
  Q124 A, 19 Nov 2026). So is any other code system text.
- The create answer gains `codeStatus`:
  - `in_list`: an `ICD-11` code found in the loaded release.
  - `not_in_list`: an `ICD-11` code not found. The diagnosis is still
    saved. Post-coordinated codes with `&` or `/` are checked on their
    first code only.
  - `not_checked`: any other code system.
  - `no_code`: a diagnosis saved by name only.
- Every diagnosis answer (and EHR-C4's `problems` section,
  `chart-summary.service.ts:91`) may carry `"codeSystem": null, "code":
  null`.
- The patient record chat's sensitive-diagnosis check is split already. It
  needs no migration and does not depend on `DIAGNOSIS_NAME_ONLY_ENABLED`
  (`patient-evidence.policy.ts:725,780-819,870-874,902-903`; the ranges are listed in
  Wave 0 R-1 of `INTERFACE_CONTRACT.md`):
  - The ICD-10 pattern runs exactly as before for every code system
    containing "ICD", so nothing hidden before is shown.
  - A table of ICD-11 ranges also runs for every code system containing
    "ICD", whichever revision it names (`ICD-10`, `ICD-11`, `ICD-10/11`,
    `ICD`, a WHO URI), on each part of the code in ICD-11 form: HIV, viral
    hepatitis, sexually transmitted infections, neoplasms, mental and
    behavioural disorders, and pregnancy. The label is free text, so an
    ICD-11 code sent as `ICD-10` is still hidden; no ICD-10 diagnosis code
    has the ICD-11 form (a letter second), so no ICD-10 result changes.
    Every stem of a post-coordinated code or list is checked, not only the
    first, a code without its dot or with a note after it is still read, and
    extension codes (X...) are ignored. **Draft:** the clinical lead confirms its code
    ranges before release (owner decision Q124 A sign-off; Ola's decision 5
    on #258). The central nervous system group is marked uncertain, and the
    haematopoietic and moved-out-of-chapter-06 groups need the lead's choice;
    R-1 lists the codes it hides whose ICD-10 codes are shown today.
  - The name check stays for every code system, and it is what still hides
    a name-only diagnosis.
- While the setting is off, the routes behave exactly as today.

**Database (number given at merge).**
- `ehr.diagnoses.code_system` and `code` (`0004:180-181`) become nullable,
  with a pair CHECK added NOT VALID, then validated.
- New tables: `ehr.terminology_icd11` (code, title, release, a
  full-text-search column with a GIN index, our other names in a separate
  column) and `ehr.clinician_recent_diagnoses` (row security by membership).
- The ICD-11 extract is checked in as `docs/codes/icd11-mms-2026-01.json`,
  with the WHO release file's hash. The governed loader loads it (ORD-7).
  A new WHO release is a reviewed PR with the clinical lead's sign-off
  (owner decision Q124 A, 19 Nov 2026).

### Errors

| HTTP | Code | Message |
| --- | --- | --- |
| 400 | `CATALOG_SEARCH_TEXT_TOO_SHORT` | "Type at least 2 letters to search." |
| 400 | `CATALOG_SEARCH_TEXT_NOT_ALLOWED` | "Search by diagnosis name or code, and type a code with its dot (such as 2B6B.2Y). Do not type a Health ID or NIN here." (582 ICD-11 codes typed without their dot have a Health ID's shape, such as `2B6B2Y`) |
| 400 | `DIAGNOSIS_CODE_INCOMPLETE` | "Diagnosis code and its code system must be supplied together." |
| 400 | `VALIDATION_FAILED` | existing (a diagnosis with no code while the setting is off, unknown field, `null`, bad `limit`); also a `q` over 100 characters, or with a control character other than tab (U+0000 included: "q must not contain control characters"), before the database |
| 400 | `PURPOSE_OF_USE_REQUIRED`, `IDEMPOTENCY_KEY_REQUIRED` | existing, on the create route only |
| 403 | existing permission refusal; `CONSENT_REQUIRED` on create as today | — |
| 409 | `IDEMPOTENCY_KEY_REUSED` | existing |
| 429 | `CATALOG_SEARCH_LIMITED` | "Too many searches. Please wait a minute and try again." (shared with ORD-7's limit) |
| 503 | `CATALOG_UNAVAILABLE` | sent as "The service could not complete the request." (ORD-7's code, for a schema without the diagnosis list and for any database failure; every 5xx detail is replaced by that text, so a screen reads the status and the code, never the words. The service's own words, "Diagnosis search is not available right now.", give no advice and stay inside it) |

### Screen notes

- **Before its migration ships** (`catalog/status` gives `diagnoses.available: false`
  or answers 404):
  - Keep the built-in list of 57 with code system `ICD-10` and dotted codes
    (Wave 0 R-1).
  - A diagnosis must still have a code. Ask for one, or say it cannot be
    saved without one.
- **After it ships:**
  - Search the route as the clinician types (about 250 ms after typing
    stops).
  - Show the recent list when the field is empty, each pick's `display` as
    saved. After a release switch, until the `codeStatus` slice, that can
    be a dropped code or an old title, shown as saved with nothing marking
    it. From 0166 an ICD-11 pick comes with the active release's title and
    a dropped code is not offered.
  - Show `display` exactly as given (WHO's licence does not allow changing
    the title). Show `matchedName` in grey, as "matched falciparum malaria".
  - When `typedIcd10` is present, offer "Use ICD-10 code B50.9". Then the
    clinician types the name for `display`.
  - When `diagnosisNameOnly` is true, offer "Use '<typed text>' as written"
    with no code.
  - On `codeStatus: not_in_list`, show "This ICD-11 code was not found in
    the list. It was saved as typed." Do not block.
- Expect `code` and `codeSystem` to be `null` on diagnosis and chart-summary
  answers.
- Show "ICD-11, World Health Organization, CC BY-ND 3.0 IGO" on the About
  or Help page.
- On 503, fall back to the built-in list.

### Depends on

- Q124 A (owner decision, 19 Nov 2026): ICD-11 search, ICD-10 typed
  codes kept, and Health ID's named clinical lead.
- ORD-7: the loader, the status route, the shared search limit.
- EHR-C4 and EHR-C5 (built in wave 1): their answers and bodies follow the
  nullable code.
- The patient-evidence change (lane D edits `patient-records/` only for the
  ICD-11 split, agreed with lane C as FR-1 was).

### First slice: the ICD-11 list and its search (0152, draft, not live)

Built on 23 Nov 2026 (lane D), on ORD-7's tables and loader (#318, #319), as
the design note on hid-system#258 (13:55 UTC) set out. The number 0152 is
provisional. Nothing is loaded until the clinical lead signs the release
file's seed in `docs/codes/catalog-approvals.json`.

- **Database (0152):** `ehr.catalog_versions` takes the kind `diagnosis`
  (ACCESS EXCLUSIVE on that small table, and in the same attempt ACCESS
  SHARE on ORD-7's two lists, whose status 0152 replaces; NOWAIT for at
  most 5 seconds, else 55P03 "0152: …", which a dry run retries).
  `ehr.catalog_diagnoses` holds one row per coded entry per release: code,
  WHO's title verbatim, our other names apart, chapter, and whether the
  entry is residual. It is append-only, and, as ORD-7's lists, a release
  that is or has been live takes no new entry (55000
  `CATALOG_VERSION_SEALED`): only a release still loading takes entries. A
  version of another kind (a medicine or lab-test list) takes none either
  (55000). The post-checks pin each trigger's events, that it has no WHEN
  condition, column list or arguments, and the sealed-release function's
  body.
  Instead of the planned `ehr.terminology_icd11`, the list shares ORD-7's
  versions, loader and sign-off. The loader takes 0152's refusals as it
  takes 0149's: a sealed release (55000) or a table check (23514) ends the
  load as a refusal (exit 2) with the database's message, and nothing is
  loaded.
- **The seed** `docs/codes/drafts/icd11-mms-2026-01.json` is built by
  `catalog:build-icd11-seed` from WHO's `SimpleTabulation-ICD-11-MMS-en.zip`
  (2026-01, sha256 `f1356588…`). That is the file
  `ocr-worker/src/reading/diagnosis-list.ts` checked its titles against,
  and all 134 of that list's titles come out the same. The seed's sha256
  is `0156eff3…` (was `3662b1d7…` before the approved other names below).
  - It holds 17,255 entries. Extension codes and blocks are left out, and
    so are chapter 26 (traditional medicine conditions, 1,120) and section
    V (functioning, 130). Neither is a diagnosis a clinician picks here
    (Ola, clinical owner). The seed lists both with why.
  - Our other names are `DIAGNOSIS_SYNONYMS`' names for coded titles, a
    name in double quotes included ("parkinson's disease" for 8A00.0
    Parkinson disease, which the builder used to drop). Names pointing to
    a block (HTN, "MP+") are not loaded, as this section says.
  - A title with accented letters also has its plain-letter spelling as
    one of our other names, so a search typed without the accents finds
    it (Ola, clinical owner: the same names, in plain letters). The
    2026-01 release has 10: 2B02 Sezary syndrome; 4A43.2 Sjogren
    syndrome, 4A43.20 Primary, 4A43.21 Secondary and 4A43.22 Paediatric
    onset Sjogren syndrome, 4A43.2Y Other specified sjogren syndrome,
    4A43.2Z Sjogren syndrome, unspecified; 4A62 Behcet disease; 5C52.03
    Sjogren-Larsson syndrome; 8A45.42 Demyelination due to Sjogren
    disease. WHO's titles are unchanged.
  - A few more of our other names are listed in the builder
    (`APPROVED_OTHER_NAMES` in `services/ehr-api/scripts/icd11-seed.mjs`),
    each with its code, WHO's title for it and who approved it: "down
    syndrome" for LD40.0 Complete trisomy 21, and "gallstone" for DC11
    Cholelithiasis (Ola, clinical owner, 25 Nov 2026, on #320). Like every
    hand-written other name, they are in lower case. "gallstones" was
    approved too, and Ola dropped it the same day: the search finds DC11
    for it through "gallstone", with DA91.30 after (below). The build stops
    if the release lacks the code or titles it otherwise, or if another
    entry already has one of the names as its title or other name,
    compared as the search compares them. "Down's syndrome" finds LD40.0
    through the apostrophe-s rule. WHO lists "Down syndrome" as an
    inclusion of LD40.0. WHO's index files "gallstone" under DC11.3
    Calculus of gallbladder or cystic duct without cholecystitis or
    cholangitis; the name stays on DC11, knowingly, as
    `DIAGNOSIS_SYNONYMS`' rule has it, because DC11.3 adds "without
    cholecystitis or cholangitis", which a chart saying "gallstones" does
    not state.
  - 78 entries have an other name.
- **Search:** `GET /api/v1/ehr/terminology/diagnoses?q=&limit=` as above,
  with ORD-7's rules for `q` (6 words, never raw `to_tsquery`, no Health ID
  or NIN shapes, never logged) and its 429 and cache. Only the active
  release's entries are offered. Its id is read first, and a code through
  the key (release, code); but the words' index finds every kept release's
  matches, and the scan drops the other releases' (Rahman's last look at
  #320: about 2 ms per kept release).
  - The code matches too, whole or in parts ("1F40", "1f40.z").
  - Titles and our other names are split into words as `q` is (lower case,
    at anything that is not a letter or a digit), as ORD-7's lists are. So
    a title typed as written is found: `COVID-19`, `T-cell/histiocyte`,
    `glucose-6-phosphate`. Split by the default parser, 20 were not found
    at all, among them RA01 "COVID-19" and the other COVID-19 entries.
  - A word-final 's or ’s is dropped from `q` first, so a name typed with
    it finds the entry named: "Parkinson's disease" is 8A00.0 Parkinson
    disease, first; "Crohn's disease of large intestine" is DD70.3;
    "alzheimer's disease", "bell's palsy", "huntington's disease" and
    "wilson's disease" find theirs (before, the lone s had to start another
    word, so these found nothing). When nothing matched, the search runs
    once more with a final s dropped from each word of 4 or more letters
    ("parkinsons", "alzheimers"), and keeps only the entries where each
    word so shortened, or the word as typed, is a whole word of the title
    or of one of our other names. So "parkinsons" puts 8A00.0 Parkinson
    disease first, and "fits" finds nothing: fit only starts "Fitting or
    adjustment of ..." entries, which it used to offer, and neither fit nor
    fits is a word of them. "gallstones" finds DC11 Cholelithiasis first
    this way, through its other name "gallstone", then DA91.30 Gallstone
    ileus of small intestine, as "gallstone" does. "gallstones" is not one
    of our other names: listed, it would be found on the first attempt,
    the second would not run, and it would offer DC11 alone, without
    DA91.30. Ola, clinical owner, dropped it on 25 Nov 2026 for that
    reason.
  - A word that ends in s by itself is kept as typed (0167, Rahman's first
    minor): before, the second attempt cut it to a word no title has
    (thyroiditi, sclerosi, site, uteru), so "hashimotos thyroiditis",
    "hodgkins lymphoma nodular sclerosis", "crohns disease of anastomotic
    sites", "bitots spots" and "fibroids uterus" found nothing, and "Mature
    B-cells neoplasms, unspecified" offered only 2A82.Z. Now each finds its
    entry first (5A03.20, 2B30.10, DD70.6, 5B55.2, and 2E86.0 Leiomyoma of
    uterus through our other name "fibroid uterus"), and the last gives
    2A8Z, then 2A82.Z. A one-word `q` reaches the second attempt only when
    no entry has a word starting with it, so its answer never changes.
  - The order: the entry whose code `q` is; then an entry whose title or
    one of our other names is `q` itself, as words ("ra" is FA20
    Rheumatoid arthritis, whose other name is ra, before shorter titles
    starting with ra; "urti" is CA07.0, "prom" JA89); then entries whose
    title or other name starts with `q`; then, for a `q` of 2 or more
    words not shaped like a code, entries that name more of `q`'s words;
    then shorter titles. A title's own apostrophe-s is compared as `q`'s
    is.
  - Naming `q`'s words (0167, Rahman's second minor): each word of `q` as
    searched (lower case, split as `q` is, each cut to 40 characters, and
    every word, not only the first 6 that narrow the search) counts when it
    starts a word of the title or of one of our other names, never a part
    of the code. Before, words after the 6th did not rank, and a lone
    stage, grade or type number also matched a code part: "HIV disease
    stage 1 associated with tuberculosis" put 1C61.0, the malaria entry,
    first, "grade 2 follicular lymphoma" put 2A80.0, grade 1, first, and
    "hiv stage 2" put a stage 3 entry second. Now 1C60.0 comes first (then
    1C61.0), 2A80.1 first, and the stage 2 entries before the stage 3
    ones; "stage 3" puts 1C60.2 and 1C62.2 before 1C61.3, which is stage
    4. The count never changes which entries match, how many, or `more`,
    and the first three keys come before it, so a code typed in any form,
    and a title typed as written, still come first.
  - When `q` has the word with, words in a "without ..." clause do not
    count (0167, Ola's addenda on hid-system#258, 27 Nov 2026): for a
    `q` with the word with (since the fourth addendum, with or without the
    word without), the count reads the entry's words with each "without
    ..." clause taken out first, from the title and from our other names,
    for every word of `q` outside `q`'s own clauses (the next points). A
    clause is the word without, split as `q` is, up to the next `,` or
    `;`, or the next word with, or the end.
    "with" also starts "without", so before, "hiv disease clinical stage 4
    with tuberculosis and malaria" put 1C62.3 ("... without mention of
    tuberculosis or malaria") first, and "calculus of bile duct with
    cholangitis and cholecystitis" put DC11.6 ("... without cholangitis or
    cholecystitis") first: the opposite meaning, in the row a clinician
    most often picks. Now 1C61.3 and 1C60.3 come before 1C62.3, and DC11.4
    before DC11.6, and "diverticulitis of unspecified part of intestine with
    complications" puts DD00.0 (with complication) first, not DD00.Z. A
    clause ends at the next word with, so 6A02.2 "Autism spectrum disorder
    without disorder of intellectual development and with impaired
    functional language" still names functional and language ("autism with
    functional language" keeps 0152's order); 4 titles of the 2026-01
    release have such a clause (6A02.0, 6A02.2, 6C90.10 and 6C90.11).
  - A `q` without the word with counts those words in every word of the
    entry, the clause's too (the second addendum: taken out for every `q`,
    a clause also took a site or a term that follows the negated words).
    So "laceration of forearm" keeps NC31.0 Laceration without foreign
    body of forearm third, as on 0152, and "pelvic fracture" keeps the
    stable single-bone fractures ("... without disruption of pelvic ring")
    first, and "spontaneous abortion complete w/o complication" keeps
    JA00.09 (without complication) first. Which entries match, how many
    and `more` do not change, and fix 1's whole-word rule still reads
    every word of the entry.
  - Words `q` excludes count by polarity (0167, Ola's fourth and last
    addendum, 28 Nov 2026): `q`'s own "without ..." clauses (the word
    without, or "w/o", "w.o" or "w/out" as read below, up to the next `,`
    or `;`, or the next word with, or the end) hold the words the
    clinician excludes. Those words count only when they start a word of
    one of the entry's own "without ..." clauses; the word without itself
    never counts, in `q` or in the entry. Every other word of `q` counts
    as the two points above say: outside the entry's clauses when `q` has
    the word with, in all its words otherwise. Before (the second
    addendum), a `q` with the word without counted every word of `q` in
    every word of the entry, so a word it excluded still counted toward
    the entries that assert it: "hiv disease clinical stage 4 with
    tuberculosis w/o malaria", or with the word without, put the 1C62.3
    family (... without mention of tuberculosis or malaria) first and
    1C60.3 5th (2nd on 0152). Now the 1C60.3 family comes first, then the
    malaria entries (1C61.3, 1C61.3Z, 1C61.3Y), then the 1C62.3 family.
    "toxic liver disease with chronic hepatitis without cirrhosis" puts
    DB95.11 (without cirrhosis) first and DB95.10 (with cirrhosis) after
    DB95.1 and DB95.1Z (second before). "meconium without ileus" still
    puts KB87.1 Meconium plug without ileus first, and "liver without
    hepatitis" DB94.3 Alcoholic cirrhosis of liver without hepatitis, now
    by the count (each names its clause's word, the other entry does
    not); "laceration of forearm w/o foreign body" puts NC31.0 before
    NC31.1; "Injury of heart w/o haemopericardium, unspecified" puts its
    own entry NB31.1Z first, then NB31.1, then NB31.0Z (with
    haemopericardium, unspecified, which names as many words of `q` as
    NB31.1Y Other specified injury of heart without haemopericardium: the
    word without does not count for it). A `q` with no word without has
    no excluded word, and its count is as before. Which entries match, how
    many and `more` do not change.
  - Shorthand counts as the word it stands for (0167, Ola's third
    addendum, 27 Nov 2026): for the count only, the text `q`'s words are
    split from (in lower case) reads "w/o", "w.o" and "w/out", with or
    without spaces around the mark and with no letter or digit just
    before the w or just after the o or out, as the word without; then
    "w/", with no letter or digit just before the w and no digit just
    after the mark, as the word with. "w/" before any other word is with
    and that word: "w/oedema" is with oedema, never without, "w/o2" with
    o2 and "w/ fever" with fever; "hw/o", "w/2" and "w.out" stay as
    typed. So the stray o or out of the shorthand is no word of the count
    (before, the o of "w/o" also started Other, of and or), and the rules
    above read the words so read. "drug-induced or toxic liver disease
    with chronic hepatitis w/o cirrhosis" excludes cirrhosis, so DB95.11
    (without cirrhosis) comes first, and DB95.10 (with cirrhosis) 4th,
    after DB95.1 and DB95.1Z (on the second addendum's body its clause
    was taken out: DB95.10 first, DB95.11 4th; 19th on 0152; on the
    third's, every word counted, cirrhosis too: DB95.10 second). "hiv
    disease clinical stage 4 w/ tuberculosis and malaria" has the word
    with, so 1C61.3 and 1C60.3 come first and 1C62.3 after them, as typed
    with the word (before, 1C62.3 came first); "calculus of bile duct w/
    cholangitis and cholecystitis" puts DC11.4 first again, "varicella w/
    complication" 1E90.Y (with ... complication) before 1E90.0, and
    "gestational proteinuria w/oedema" JA22.2 (oedema with proteinuria)
    first. The match, "is `q`" and "starts with `q`"
    still read `q` as typed (the words w and o), so which entries match,
    how many and `more` do not change, and a `q` that is only shorthand
    ("w/o", "W/O", "w / o", "w.o.", "w/") is one word for the count and
    keeps 0152's order.
  - A one-word `q`, or a `q` of an ICD-11 code's shape, counts nothing, so
    its order is as before (Ola, clinical owner): a clinician who types a
    code fragment such as "1a" or "da" usually means the code, so "1a"
    still puts 1A00 Cholera before GC51.00 Female Genital Mutilation Type
    1a and KB88.0 Necrotising enterocolitis of newborn, Stage 1A & B. The
    shape is the code key's with a digit third, as every ICD-11 code has
    ("ME24.A", "KA21.2", "1C62.3", "NC31 0"). "ME24.A" or "KA21.2" split
    into two words, so before (Ola's addendum) their own subcodes fell
    behind other entries in rows 2-5; now they keep 0152's rows. Four
    letters or digits, a space and one or two more have the code key's
    shape but no digit third, and are counted (the second addendum): "type
    1" puts 7A20.1 Narcolepsy, Type 2 18th (third on 0152), after the type
    1 entries, and "lung ca" the lung carcinomas first (Farmer lung,
    CA70.0, whose code part starts with ca, first on 0152); "loss of"
    keeps 0152's order.
  - With the 2026-01 release loaded, each of its 16,883 titles of 2 to 100
    characters, typed as written or in upper case, comes first. The 372
    longer ones, cut to 100 characters, are each in the first 25.
  - The code `q` is: `q` upper-cased and trimmed, with or without its dot
    ("9A03.0" or "9a030"), and found even without the dot. A code copied
    with punctuation around it is still that code: any run of characters
    that are neither letters nor digits is taken off both ends before its
    shape is tested ("NB91.", "NB91,", "(NB91)", "(NB91).", "NB91 .",
    ".NB91", "NB91,."); the code's own dot stays ("(9A03.0)." is 9A03.0).
    A code typed with spaces at its dot ("5C50 5", "5C50. 5", "5C50 .5")
    is that code too, when such a code exists; otherwise its words are
    searched as before. So a parent code such as 9A03 comes before its
    child codes, whose titles are shorter. With the 2026-01 release
    loaded, each of its 17,255 codes searched by itself comes first, in
    each of 16 forms: as written, without its dot, in lower case with and
    without the dot, with a full stop, a comma, a semicolon or a colon
    after it, in brackets, square brackets or double quotes, in brackets
    with a full stop after them, with a space and a full stop after it,
    with a full stop before it, and with spaces or no-break spaces around
    it; and each of its 12,913 dotted codes typed with spaces at the dot,
    in the three forms above. Typed without its dot, a code whose six
    characters have a Health ID's shape (582 codes, such as `2B6B2Y`) is
    refused as a Health ID would be, and the refusal says to type the dot;
    with its dot (`2B6B.2Y`) it is found.
  - `matchedName` is our other name when it is what matched, or when it
    starts with `q` and the title does not. So `q=falciparum` gives 1F40
    first, named "falciparum malaria", as the example above.
  - `typedIcd10` is filled for a `q` shaped like an ICD-10 code, with any
    punctuation around it taken off ("(B50.9)." is B50.9).
  - A `q` with a control character other than tab (U+0000 included) is 400
    `VALIDATION_FAILED` before the database, in all three catalogue
    searches.
  - A schema without 0152, or any database failure, answers 503
    `CATALOG_UNAVAILABLE`, sent as "The service could not complete the
    request." (as every 5xx; the service's own words, "Diagnosis search is
    not available right now.", stay inside it). The catalogue status fills
    `diagnoses: { available, release, fileSha256 }`.
  - Activate an ICD-11 release only once this slice's ehr-api is live: the
    0149-era ehr-api takes the status's diagnosis row for a lab-test row,
    so it would show WHO's notice while it says diagnoses are not
    available.
- **Measured** with the full release loaded on throwaway PostgreSQL 16
  (median of 25 calls inside the server, as the EHR runtime, from the
  sixth call on a connection, when the generic plan is in use; the
  host's 4 CPUs were shared, load average 2.3 to 2.8; this slice's
  search and the one it replaced were called in turn in one session):
  - The load takes under 1 s.
  - A word or a code takes 1–2 ms (`malaria` 1.5 ms, `9A03` 1.3 ms, `NB91`
    at limit 25 1.7 ms).
  - Two-letter `q` take longest: `di` (2,974 entries match) about 49 ms,
    `in` about 73 ms, and `of` (6,715) about 115 ms at limit 10 and 121 ms
    at 25, with single calls up to about 185 ms. The broadest `q` is not
    `of` but one letter and a mark, such as `o.` (10,110 entries; Rahman's
    last look at #320).
  - With a second release kept (2027-01 active and 2026-01 kept, as a new
    WHO release leaves the old one), the times were about the same, because
    the active release's id is read first: `of` 121 ms, `in` 74 ms, `di` 49
    ms, `NB91` 1.7 ms. The words' index still finds both releases' matches,
    and the scan drops the kept one's, about 2 ms per kept release (Rahman's
    last look at #320). Before, the search read both releases' rows from
    the sixth call on a connection: `of` 194 ms, `in` 119 ms, `di` 76 ms,
    `NB91` 2.7 ms.
- **Not in this slice:** recent diagnoses (the next slice, below), and
  diagnoses by name only and `codeStatus`, which alter `ehr.diagnoses` and
  need a lock plan.

### Second slice, first part: recent diagnoses (0153, draft, not live)

Built on 23 Nov 2026 (lane D), on 0152 (#320), as the sizing note on
hid-system#258 (14:18 UTC) set out. The number 0153 is provisional. No
live table is altered.

- **Database (0153):** `ehr.clinician_recent_diagnoses` (membership,
  facility, code system, code, display, last used, count; key membership,
  code system and code). It has no foreign key, so no live table is locked,
  and no patient id. Row-level security is on with no policy and no grant:
  only two SECURITY DEFINER functions use it.
  - `ehr.record_recent_diagnosis(code system, code, display)` reads the
    session's actor, membership and facility (as ehr-api sets them) and
    records only for a membership holding `ehr.diagnosis.write` at that
    facility (`auth.membership_has_permission`), and nothing with no code.
    The same pick again updates its display, time and count. At most 200
    per membership; the oldest drop off. It never waits for another save:
    it first takes the membership's recording lock,
    `pg_try_advisory_xact_lock(7409, hashtext(membership id))` (class key
    7409 for this record only), held to the end of the save's transaction,
    and records nothing while another transaction holds it. No other code
    takes the two-key form: ehr-api's `allergy-reader.ts` takes the one-key
    form on `hashtext` of a text key, and every other advisory lock in the
    repository the one-key form on `hashtextextended` of a text key.
    PostgreSQL keeps the one-key and two-key key spaces apart, so class key
    7409 cannot collide with any of them. So two saves of one clinician
    cannot deadlock on their picks or on the 200-cap trim; the later one
    may skip its record. The lock is keyed on the hash of the membership
    id, not the id, so a save also skips its record while a save of
    another membership whose id has the same `hashtext` value holds it,
    even at another facility (0153's header says so too, lines 63-64:
    "two memberships whose ids share a hash only skip a record now and
    then"). The runtime verifier
    (`verify-prescription-details-runtime.mjs`) checks this with two
    sessions as the EHR runtime: while one save of the doctor's has
    recorded a pick and is still open (holding the recording lock and that
    pick's row), another, with `lock_timeout` 1500 ms, records the same
    pick and then a different one for the same membership; each must come
    back in under 500 ms, record nothing and raise nothing, and once the
    first commits both are kept. The database suite's case 1f only checks
    the function as written (the try-lock call and the early return).
  - `ehr.recent_diagnoses(limit)` gives the session's membership's picks at
    its facility, newest first, and none without the permission. 22023
    `RECENT_DIAGNOSES_INVALID` outside 1-50.
  - EXECUTE on both to the EHR runtime and the schema test runtime only.
- **Recording:** `DiagnosesService.createInTransaction` (the route's and
  EHR-C5's consultation's) calls the record after the insert, in a
  savepoint. It is a best-effort side record. What it guarantees is that
  the record never waits for another save of the same membership (the
  recording lock, above). It can still hold the save up: it reads the
  auth role tables (through `auth.membership_has_permission`), so a DDL
  lock on one of them can hold the save at the record up to ehr-api's
  statement timeout (15 s, `database.service.ts:289`), after which the
  error (57014) is rolled back to the savepoint like any other and the
  save goes on. Any failure of the record, a schema without 0153
  (42883), a deadlock (40P01) or a lock not available (55P03) included, is
  rolled back to the savepoint and the diagnosis saves as before, with a
  warning naming the SQLSTATE and the request's correlation id, as other
  ehr-api warnings do, and nothing of the patient or the member (none for
  42883). Only a serialization failure (40001) in a SERIALIZABLE
  transaction is passed on, so the whole transaction is run again; the
  diagnosis saves are READ COMMITTED. An idempotent replay records nothing.
- **Route:** `GET /api/v1/ehr/terminology/diagnoses/recent?limit=` as
  above. It takes `X-Facility-Id` and no purpose header, and needs
  `ehr.diagnosis.write`. The answer is never kept (the global
  `private, no-store`).
  - The read and its audit row (`ehr.terminology.recent-read`, details
    `{ resultCount }` only) commit in one transaction. A read whose audit
    row cannot be written is refused.
  - A schema without 0153, or any database failure, answers 503
    `CATALOG_UNAVAILABLE`, sent as "The service could not complete the
    request." (as every 5xx, as for the search; the service's own words,
    "Diagnosis search is not available right now.", the search's, give no
    advice and stay inside it: trying again does not help while 0153 is
    not there, and a name alone is not accepted yet). The screen reads the
    status and the code, and shows the empty field as before.
  - A refusal is audited by the interceptor, as for the search.
- **Across an ICD-11 release switch** (Rahman's re-review of #321, minor
  1; Ola, clinical owner, 24 Nov 2026): picks are kept as saved. The read
  (`0153:183-188`) does not look at the active release, and its answer
  carries no release or in-list field. So after a new release goes live,
  a code that release dropped, or a code under its old title, is still
  offered from the recent list with nothing marking it, and picking it
  again raises its count. A diagnosis saved from such a pick is stored as
  typed: a code not in the list is allowed by design (`not_in_list` once
  `codeStatus` is built). Meanwhile the screen shows each pick's
  `display` as saved, the old title included. 0153 is not changed for
  this.
  - **Booked, and built in 0166** (draft, not live; "Across an ICD-11
    release switch" in the second slice's second part, below: the current
    title, a dropped code left out, no in-list flag). The booking: the
    `codeStatus` slice, which alters `ehr.diagnoses`
    anyway, replaces the read, `ehr.recent_diagnoses`, so that it returns
    the active release's current title, with an in-list flag, or leaves
    dropped codes out, and the database suite gains a case for a release
    switch. That slice ships before any second ICD-11 release is loaded.
    - Returning the current title, or leaving dropped codes out, keeps the
      read's columns, so `create or replace` keeps its owner and grants
      and no grant is needed (one owner, the migration owner, owns the
      recent table, `ehr.catalog_versions` and `ehr.catalog_diagnoses`).
      The new definition restates SECURITY DEFINER and its `search_path`,
      which `create or replace` would otherwise drop.
    - An in-list flag is a new column, which `create or replace` refuses
      ("cannot change return type of existing function"). So the read is
      then dropped and made again, with EXECUTE granted again to the EHR
      runtime and the schema test runtime (in that migration and in
      `runtime-grants.sql`) and checked again by its post-checks, or the
      flag goes in a new function.
  - No second ICD-11 release can go live until the clinical lead signs a
    WHO update: nothing is loaded until the lead signs the release file's
    seed in `docs/codes/catalog-approvals.json` (the first slice, above;
    owner decision Q124 A, 19 Nov 2026).
- **0153's header** is left as it is: lines 16-17 still say the table
  "shows no patient", and lines 34-35 that the record "never fails or
  holds up a clinical save". This section says what holds: no patient
  id, a display that may name a patient, and a record that never waits
  for another save of the same membership. The header changes only if
  0153 changes for another reason (0153 is cleared to sign at sha256
  `45faa6a7…`).
- **Not in this slice:** diagnoses by name only and `codeStatus` (with
  the recent read's change for a release switch, above): 0166, the next
  part.

### Second slice, second part: diagnoses and lab tests by name only, and `codeStatus` (0166, draft, not live)

Built on 27 Nov 2026 (lane D) as Ola's design note on hid-system#258
(7192389223, with Rahman's reviews 7167521757 and 7167526411) sets out.
The number 0166 was given at integration in release order (release J,
#258; booked as 0156), after release I's 0001-0164 and ORD-7's 0165. 0166
needs only 0152's and 0153's objects (not 0165), and goes out alone, never
with 0154, 0165 or any other file. ORD-7's "Lab requests by name only"
above is the lab request's part.

- **Database (0166):**
  - Six live tables carry a test's or a diagnosis's code pair. Each pair may
    now be empty, both codes or neither; the name stays required:
    `ehr.lab_requests`, `ehr.diagnoses`, `lab.work_items`,
    `lab.work_item_requested_tests` and `lab.order_route_result_reports`
    lose NOT NULL on the pair (ten columns) and gain a both-or-neither CHECK,
    validated in the file; `ehr.order_routes`' pair was nullable already,
    and `order_routes_kind_ck` now asks a lab request route for its name
    and both codes or neither.
  - The six are locked in one NOWAIT step with both busy refusals, each
    starting "0166: ", which a dry run tries again; nothing before it opens
    a table (its preconditions read the catalog only, and the CHECKs'
    printed definitions are compared under the locks), so DDL held on one
    of the six meets the busy refusal too. While they are held,
    every read and write of the six waits, and so does nearly all lab-api
    work (35 policies on 16 lab tables join `lab.work_items`), and every
    write to the ten tables whose foreign keys point at the six (route
    events, accessions, test executions, pharmacy work items and others;
    0166's header lists them). So does pharmacy-api's work, and Lab's
    imported evidence, on any row at the session's facility whose consent
    check fails (routed work, or a lapsed consent): 14 policies on 7
    pharmacy tables (`pharmacy.work_item_allows`, `pharmacy.context_allows`)
    and 4 on `lab.imported_evidence` and `lab.imported_observations`
    (`lab.context_allows`) look that row up in `ehr.order_routes`, before
    cross-facility route access is checked, so even with it off. Whether
    such a statement waits depends on its rows: with one routed item and no
    consent, a count of `pharmacy.work_items` as the Pharmacy runtime waited;
    at another facility it ran. The hold was 30-49 ms with 20,000
    fictional rows in each table, and 133-184 ms with 150,000 (on
    0001-0154).
  - The file reads each of the six tables' size under the locks, without
    reading a row, and refuses (55000) while an analysed one has
    `pg_class.reltuples` above 5,000,000, or one never analysed (`reltuples`
    -1) is above 2 GiB on disk (`pg_relation_size`, 2,147,483,648 bytes).
    2 GiB is 5,000,000 rows of the widest of the six (`ehr.order_routes`,
    585.3 bytes a row in a 20,000-row fictional copy: 2.73 GiB) less a
    margin of about 27%; 0166's header gives the derivation. It also refuses
    when the six together hold more than 170,000 pages (each table's pages
    the larger of `relpages` and its file's size now; about 1.3 GiB): the
    hold's 1 s rule, checked by the file at every run, since the six scans
    add up in one hold (0.87 s at the slowest 5.1 microseconds a page
    measured). With 150,000 fictional rows in each table (34,029 pages) the
    hold was 133-184 ms. So it needs no ANALYZE, and a fresh install goes
    on, Amazon RDS's demo rows included. Above a bound the checks would go
    in NOT VALID with a follow-up file.
    It has no DML and reads no row as the migrator; its post-check reads
    `pg_stat_xact_user_tables` (no row inserted, updated or deleted while
    it ran, against the counts it keeps at its start, so an earlier file's
    writes in a dry run of several files are not counted).
  - New: `ehr.catalog_diagnosis_listed(requested_code_system,
    requested_code)` for `codeStatus` (no runtime may read
    `ehr.catalog_diagnoses`). The parameters take the `requested_` prefix of
    0152's and 0153's functions; ehr-api passes them by position. It answers
    only for `ICD-11`: true or false against the active release, on the
    first code of a post-coordinated one; null while no release is active
    and for any other code system. SECURITY DEFINER, STABLE; EXECUTE to the
    EHR and schema test runtimes, also in `runtime-grants.sql`.
  - `ehr.recent_diagnoses` is replaced with the same columns (below).
  - The 24 functions that copy, compare or read the pairs, or run as
    triggers on the six, are pinned by md5; each already passes a null pair
    through.
  - 0168 (order notices, #345, booked as 0159) ships after this file in
    release J's order, and is not on staging `f1c068f9`. At `5857690e` no
    function of its file reads a code column of the
    six (they read by id, and the request's `test_display`), so none is
    pinned. Owed at integration on 0168: a `name-only-codes` case that
    releases a name-only result with no row in `ehr.order_notice_gaps`
    (gaps = 0), and a fresh look for a 0168 function that reads a code
    column.
- **Settings (ehr-api), both off by default.** Off, the routes are exactly
  as today.
  - `DIAGNOSIS_NAME_ONLY_ENABLED`: diagnoses by name only and `codeStatus`
    (this section).
  - `LAB_REQUEST_NAME_ONLY_ENABLED`: lab requests by name only (ORD-7).
  - Both stay off until 0165's sensitive-test list build is live. A test or
    a diagnosis with no code is hidden from the patient's record chat by its
    name alone, and today's lists let dotted initials through (V.D.R.L.,
    R.V.D., H.C.V.); a coded diagnosis is also hidden by its code
    (`isSensitiveDiagnosisCode`), a name-only one is not. Ola's note gates
    only the lab setting; she confirmed on 27 November 2026 that
    `DIAGNOSIS_NAME_ONLY_ENABLED` waits for 0165's list build too, as
    `LAB_REQUEST_NAME_ONLY_ENABLED` does.
  - On 7 Dec 2026 (#258, 7496653943) Ola asked to keep both off. A lab
    request or result with no code is now kept out of the patient's record
    chat, whatever its name: a result until marked "Discussed with the
    patient" (0180), a request never (ORD-7, "Lab requests by name only"). A diagnosis by name only is
    still judged by its name alone: the diagnosis setting is a separate
    decision with its own name check.
  - The catalogue status's `diagnosisNameOnly` and `labTestNameOnly` are the
    two settings, so the website offers "Use '<typed text>' as written" only
    to a backend that takes it.
- **Diagnoses, with `DIAGNOSIS_NAME_ONLY_ENABLED` on:**
  - `POST .../diagnoses` and the EHR-C5 consultation's diagnoses take
    `codeSystem` and `code` as optional, both or neither. One without the
    other is `400 DIAGNOSIS_CODE_INCOMPLETE` ("Diagnosis code and its code
    system must be supplied together."); in a consultation its `errors`
    name the first such diagnosis (`diagnoses.<index>`, from 0), and
    nothing is saved. `null` or empty text is `400 VALIDATION_FAILED`.
    `display` is still required (1-500).
  - A diagnosis by name only is saved with both codes null, and every
    diagnosis answer (and EHR-C4's `problems`) gives `"codeSystem": null,
    "code": null`. It is not a recent pick.
  - Each create answer carries `codeStatus` (the route's, each diagnosis of
    a consultation, and a replay's):
    - `no_code`: saved by name only;
    - `not_checked`: any code system other than `ICD-11` exactly (ICD-10
      typed codes included), with no lookup; or an `ICD-11` code while no
      release is active;
    - `in_list` or `not_in_list`: an `ICD-11` code found or not found in
      the active release, by `ehr.catalog_diagnosis_listed` on its first
      code (the text before the first `&` or `/`, spaces at its ends taken
      off). The diagnosis is saved either way, with the code as typed.
  - The lookup runs in a savepoint in the save's transaction. If it fails
    (a schema without 0166, a timeout, anything else), the diagnosis is
    saved and the answer says `not_checked`, with a warning naming the
    SQLSTATE and the correlation id only. A serialization failure in a
    SERIALIZABLE transaction is passed on, as for the recent record.
  - Off, a create answer has no `codeStatus`.
- **Across an ICD-11 release switch (the booking above, built):**
  `ehr.recent_diagnoses` keeps its columns, so `create or replace` keeps its
  owner and grants; it restates SECURITY DEFINER, its `search_path` and
  STABLE, and the file checks `provolatile`.
  - While no diagnosis release is active (production today), every pick
    comes back as saved.
  - While one is active, an `ICD-11` pick is looked up in that release
    through its key (version, code): it comes back with the release's
    current title, and a code the release does not hold (dropped, or never
    in it) is left out. A post-coordinated pick is matched on its first code
    and keeps its saved display. Every other pick (ICD-10 or any other code
    system) comes back as saved. The limit counts after picks are left out.
  - There is no in-list flag: a dropped code is left out instead, so the
    columns stay the same.
  - Confirmed by the clinical owner on 27 November 2026: while a release is
    active, an `ICD-11` pick whose first code the active release does not
    hold is left out of the list. Only that first code of a pick saved as
    `ICD-11` exactly is checked: the rest of a post-coordinated code (after
    `&` or `/`) is not (the list holds stem codes only), and a pick saved
    under another spelling of the code system (`icd-11`) comes back as
    saved, as any other code system does. `codeStatus` follows the same
    rule: `in_list` for a post-coordinated code whose first code the
    release holds, whatever follows it, and `not_checked` for another
    spelling of the code system. The diagnosis saved with a left-out
    code stays recorded on the chart (`ehr.diagnoses` is not touched), and
    so does the pick's row.
  - It ships before any second ICD-11 release is loaded.
- **One way once used.** The first time either setting goes on in
  production is recorded, with the time, on hid-system#258 and in the next
  declaration. After it, lab-api stays at or above 0166's image: an
  earlier lab-api refuses a null pair (`AcceptEhrOrderDto`). An earlier
  ehr-api and the earlier health website read the nulls safely (Rahman's
  check). `apps/ehr` (this repository's staff frontend, the hid-ehr worker)
  did not: its encounter timeline read the codes as required, so one
  name-only row failed the whole page. From 0166's branch it reads a null
  pair ("No code" for a diagnosis, the priority alone for a lab request),
  so it too stays at or above that build once a setting has gone on. The
  fallback is to turn the settings off; rows already saved by name only
  keep their nulls.
- **Release (0166 alone):**
  1. Recommended, not required: ANALYZE of the six tables, by hand,
     before the deploy is dispatched, in every environment whose six tables
     hold rows (production and staging). Without it the file bounds a table
     never analysed by its size on disk; with it the row bound applies
     (ANALYZE gives the table its row count). The deploy tool runs only the
     plan, dry run and apply tasks, so the release operator runs it,
     connected as the role that owns the six tables (the migration role) or
     as the database owner, and records the time and each table's
     `reltuples`, `relpages` and size in the schema declaration's evidence
     (`docs/MIGRATION_RUNBOOK.md`, "Before 0166"). ANALYZE takes SHARE
     UPDATE EXCLUSIVE, which no read or write waits for; but one still
     running when 0166 starts makes it stop after 5 seconds with the busy
     refusal, nothing applied (the dry run tries again; the apply does not).
     No file booked before 0166 has to end with ANALYZE of a table it
     writes (the earlier draft's rule is gone).
  2. 0166's dry run and apply, alone.
  3. ehr-api and lab-api at 0166's images, both settings off.
  4. The health website, and `apps/ehr` at a build that reads a null pair.
  5. The settings on, with the time recorded, each only once 0165's
     sensitive-test list build is live.
- **Undo, only before any null is saved, and only while 0166 is the newest
  applied file that needs it** (owner-signed; 0166's header gives every
  statement; run as the tables' owner, the migration role, since Amazon RDS
  has no superuser or BYPASSRLS role): first both settings off, since the
  catalogue status reports them from the settings alone and a name-only
  save on a schema without 0166 fails with a 500.
  - **Later files first** (the clinical owner's call on #258, 7241746749):
    0169 (ORD-6 groups), "Discussed with the patient" (0180, booked 0179)
    and ORD-8 (its number is given when it ships) build on 0166, and so may
    a later file, which says so in its header. With one applied, it is undone first by its own undo,
    or 0166 is not undone: after 0169, 0166's undo would leave a state no
    file can move forward from. 0169's undo drops its
    guard and puts back 0166's validator; its two columns stay, with the
    groups written, and so does its ledger row. The check first takes 0169
    as undone when its guard is gone and the validator is 0166's again,
    whether its columns stay or were dropped since; afterwards 0166 applies
    again, and 0169 again once its columns are dropped.
  - **Check first** (it changes nothing): the ledger, which stops on a file
    whose name ends `_lab_request_groups.sql` (unless undone),
    `_lab_result_discussions.sql` or `_order_sets_and_templates.sql`,
    whatever its number, and lists every other later file to be read. It
    finds them by name, not number, because each one's number is given when
    it ships, after 0166 is applied, and 0166 cannot change once applied
    (the runner refuses a changed checksum). Then it looks in each of the
    six tables for a row whose code pair is null (on
    `ehr.order_routes`, a lab request route). The six force row security,
    and as their NOSUPERUSER NOBYPASSRLS owner the policies hide the rows of
    four of them, so each look runs in a transaction of its own that lifts
    FORCE for that table, with `row_security` off, and is rolled back
    (NOWAIT: ACCESS EXCLUSIVE for one scan). If any exists, the undo must
    not run as written: a name-only row makes its VALIDATE fail (23514).
  - Then step a: for each of the ten columns a `CHECK (col IS NOT NULL) NOT
    VALID`, and 0086's route kind check under a temporary name, added and
    committed under a brief NOWAIT lock, then each validated in its own
    transaction with a 5 s `lock_timeout`.
  - **If a VALIDATE in step a fails,** stop, and drop step a's eleven CHECKs
    at once, by their names (`<table>_<column>_undo_nn` and
    `order_routes_kind_0086_ck`; the older length checks have close names
    and stay). Each was committed NOT VALID, and until it is dropped it
    refuses every insert and update of a row whose code pair is null, in all
    six tables: a name-only diagnosis's status change, cancelling a
    name-only lab request (400 `INVALID_CLINICAL_DATA`), Lab's work on a
    name-only item, a name-only route's changes and result reports, and
    sending an existing name-only request to Lab.
  - Step b, the main transaction (the six tables in one NOWAIT statement):
    SET NOT NULL first, in statements of its own, so that each skips its
    scan; then step a's checks and the five pair checks dropped (in one
    ALTER TABLE the DROP would run first and SET NOT NULL would scan); 0166's
    `order_routes_kind_ck` dropped and 0086's renamed back (no scan); 0153's
    read and its comment back; `ehr.catalog_diagnosis_listed` dropped.
  - 0166's two lines go out of `runtime-grants.sql` before the next role
    bootstrap, not merely in the same release: its GRANT has no guard, so
    with the function dropped the bootstrap fails with 42883 until they go.
  - Run as written on a copy of 0001-0154 and 0166 as the NOSUPERUSER
    NOBYPASSRLS owner: the six tables and both functions then matched
    `75fbc62a`'s build exactly, and 0166 applied again.
- **Where this differs from the plan above:** `DIAGNOSIS_NAME_ONLY_ENABLED`
  also waits for 0165's sensitive-test list build (the note gates only the
  lab setting; confirmed by the clinical owner on 27 November 2026); the
  plan's two tables (`ehr.diagnoses` here, `ehr.lab_requests` and
  `lab.work_items` in ORD-7) are six; the recent read leaves a dropped code
  out rather than adding an in-list flag; `codeStatus` is `not_checked` also
  while no release is active (the function answers null then); only `ICD-11`
  exactly is looked up; the lookup's parameters are `requested_code_system`
  and `requested_code`, not the note's `code_system` and `code`; and the
  size bound does not refuse `reltuples` -1: a table never analysed is
  bounded by its size on disk, 2 GiB (the clinical owner's decision of 27
  November 2026), so a fresh install goes on, Amazon RDS's demo rows
  included, and ANALYZE before the release is recommended, not required (the
  note refuses every -1). The row and byte bounds are per table; the hold's
  1 s rule is checked by the file itself, as a bound on the six tables'
  pages together (170,000), not by a measurement at pre-sign (the
  rehearsal copy is the synthetic fixture and could not show it).
- **Not in this slice:** the sensitive-test list (0165's PR and images),
  facility items (0165) and the website's screens.
- **Checks:** the database suites `name-only-codes` (76 cases) and
  `diagnosis-release-switch` (23), in `services/ehr-api/database/tests/`,
  so that the migration rehearsal behind CI and `check:db` run them on
  every build (on the synthetic build, the non-superuser owner's copy and
  the restore), as #345 did for 0168; by hand on a superuser and a
  NOSUPERUSER NOBYPASSRLS owner; ehr-api's `diagnoses.name-only.spec.ts` (`codeStatus`,
  the lookup's failures, the replay, a name-only diagnosis in the patient's
  record chat), `name-only-codes.spec.ts` and the consultation's case;
  `apps/ehr`'s `test/clinical-record-detail.test.mjs` (run with `node
  --test`; `apps/ehr`'s `npm test` names its files in `package.json`,
  which this branch leaves unchanged, so adding it there is owed).

### First slice, ranking fixes: Rahman's two minors (0167, draft, not live)

Built on 27 Nov 2026 (lane D), on 0152, as the design note on
hid-system#258 (Ola, 26 Nov 2026, 13:20 UTC) set out, with Ola's addendum
there (27 Nov 2026, 10:10 UTC) from the build's clinical review, as her
second addendum (16:20 UTC, from the first addendum's review) narrows it:
when `q` has the word with and not the word without, the count reads no
word of a "without ..." clause, which ends at the next `,`, `;` or word
with; and a `q` of an ICD-11 code's shape counts nothing. Her third
addendum (19:20 UTC, from the second addendum's review) reads shorthand
in the count: "w/o", "w.o" and "w/out" as the word without, and "w/" as
the word with. Her fourth and last addendum (28 Nov 2026, 18:50 UTC, from
the third addendum's build) counts the words `q` excludes by polarity:
the words of `q`'s own "without ..." clauses count only in the entry's
own clauses, and the word without not at all, while its other words
count as before, outside the entry's clauses whenever `q` has the word
with (all four described above).
Rahman's last look
at #320 cleared 0152 to sign and left two ranking minors, to fix before any
ICD-11 release is activated: the whole-word rule of the second attempt, and
the count of `q`'s words named (both described in the first slice, above).
The number was booked as 0157 and is given at integration in release
order: release J's map (hid-system#258, 7376330388) makes it 0167, after
0001-0164 (through release I) and lane D's 0165 (ORD-7's facility items)
and 0166 (names only).

- **Database (0167):** one `create or replace` of
  `ehr.search_catalog_diagnoses(q, limit)`, with the same columns,
  PL/pgSQL, STABLE, SECURITY DEFINER and `search_path`, all restated, so
  its owner, grants and oid are kept. The body is 0152's but for the two
  fixes and the new fourth key, with the addenda's changes to its count.
  `q`'s words for the count are split from `q` lower-cased with its
  shorthand read first (two `regexp_replace` calls, no backslash and no
  nested look-around); the match, "is `q`" and "starts with `q`" read `q`
  as searched. The two calls change no word of the 17,255 titles or of
  the other names of either seed; on those, on 1,299 titles typed with
  "w/o", "w/out" or "w/" for without or with (each read back as the
  title's own words), on 68 adversarial strings and on the probe's
  349,890 queries, they give the words of a character-by-character
  reader of the rule. The words the count reads are listed once per row,
  beside the entry's own words, only for a `q` with the word with and not
  the word without, and only for an entry with the letters without in its
  title or other names (260 titles of the 2026-01 release, and no other
  name); every other entry's count reads its own words. A `,` is put
  before each word with, and each clause then runs to the next `,` or
  `;`, so no pattern nests a look-around; on the 17,255 titles and the
  other names of both seeds it leaves the same words as the nested form
  and as a word-by-word scan. The fourth addendum reads `q`'s own clauses
  with the same two patterns, once per call: its positive words are the
  words left when the clauses are taken out, its excluded words those of
  each clause but the word without. The words of the entry's own clauses
  (the word without not among them) are listed once per row, only for a
  `q` with excluded words and only for an entry with the letters without.
  With no word without in `q`, every word is positive and the count is as
  before: on the 2026-01 release, 34,655 queries without it (each title
  as written and with "w/" for with, and the first two and the first
  three words of each title) give the third addendum's answers exactly.
  Of 1,199 queries with it (titles with "w/o" or "w/out" for without,
  titles that have the word, and short "P w/o X" and "P without X" forms
  of the titles with a clause), 88 change order and 4 their first row
  (the gestational oedema family, below); none changes which entries
  match, how many or `more`, and in none of those 1,199 does the title's
  own entry come lower than on the third addendum's body or on 0152 (a
  `q` with the word with and an exclusion can put another entry first:
  Known limits, below). In the probe's 342,403 queries on both seeds,
  205 change order against the third addendum's body, every one with the
  word without or its shorthand, and none changes which entries match,
  how many or `more`. No table, index, trigger or grant
  changes, and no table is locked (PL/pgSQL's body check is syntax only);
  a search in progress finishes on the old body, and the next one uses the
  new.
  - Preconditions (55000 "0167: …", nothing applied): 0149's versions
    table and 0152's list and search; "0167: already applied" when the
    search's body is 0167's (md5 `e112b39f…`); otherwise the search as
    0152 made it (the md5 of its body, `43f331b7…`, PL/pgSQL, SECURITY
    DEFINER, STABLE, its `search_path`, its owner and its columns), and
    0149's query helper as 0152 pins it. 0153-0166 and 0168 are not
    required.
  - Post-checks: the new body's md5, SECURITY DEFINER, STABLE,
    `search_path` and owner; EXECUTE for the owner, the EHR runtime and
    the schema test runtime only, each runtime that exists still holding
    it; 0149's helper unchanged.
- **Not changed:** the answer's shape, ehr-api, `runtime-grants.sql`,
  0149's helper (words after the 6th still do not narrow; they only rank)
  and the seed.
- **Undo** (owner-signed, one transaction): `create or replace` with
  0152's body verbatim, everything restated, and 0152's comment; then
  check the md5 `43f331b7…`, STABLE, SECURITY DEFINER, `search_path`, owner
  and grants. No table lock.
- **Known limits** (Ola's addenda: accepted):
  - Fix 1 and "mumps complications": 0152 found nothing; 0167 offers only
    1D80.0 Mumps without complication. It is the negation blindness 0152
    already has for "varicella complications", which again puts 1E90.0
    Varicella without complication first, as on 0152 (it has no word with;
    the first addendum's body put 1E90.Y first). Likewise "hiv stage 4
    tuberculosis" puts 1C62.3 (... without mention of tuberculosis or
    malaria) third, as on 0152 (fourth on the first addendum's body), and
    "hiv stage 4 tuberculosis malaria" puts the 1C62.3 family first on
    every body, the only one that names both words. The fix is an other
    name in the seed follow-up (#342): "mumps with complication" on
    1D80.1-1D80.Y. The same holds for the word with typed out and for
    other plurals of what an entry negates: "mumps with complications",
    "trichiasis entropions" and "fracture of pubis disruptions" found
    nothing on 0152 and offer only 1D80.0, 9A04.0 Trichiasis without
    entropion and NB52.14 Fracture of pubis without disruption of pelvic
    ring on 0167, as their singulars already do on 0152 (the suite's case
    5an).
  - The cost of queries of many short words, as each word is counted for
    each of thousands of entries: a junk `q` of 50 one-letter words that
    start words of most entries takes about 280 ms, against about 125 ms
    on 0152 (about 2.2 to 2.3 times). The worst found (the third review):
    6 such words, which decide the matches, then 44 one-letter words that
    start no word, each of which reads every word of every row, take about
    3.4 times 0152's, about 430 ms against about 125 ms (Ola's third
    addendum accepted 3.4 to 3.7 times, measured then as about 700 ms
    against about 190 ms on another machine). A junk `q` with "w/o" ("o o
    o o o o w/o o ..." to 99 characters), or with without, takes about 200
    to 240 ms, 1.6 to 1.9 times 0152's (the higher end on a session's
    first call): the words of each row's clauses are made once, as the
    search's `found` is materialized. A `q` whose candidates are most of
    the list (these junk `q`s and "o.") writes one temporary file of about
    3 MB per call at the default `work_mem` of 4 MB; the times include it.
    Inlined (the
    coordinator's review, 4 Dec 2026), they were made again for each
    excluded word, and such a `q` took about 750 ms, 6 times 0152's, in a
    session's first five calls. Real queries are unchanged within noise;
    a one-word `q` that matches thousands of entries ("in", "di", "of",
    "o.") can take up to about 9% (3 to 9 ms) longer, as each candidate's
    row is now kept. Measured on 4 Dec 2026 on the 2026-01 seed, limit 25,
    warm, medians of 20 calls of each body in turn, both in a session's
    first five calls (each planned for its own `q`) and in later ones (one
    plan kept). The 100-character limit and the 429 rate limit bound them
    all.
  - An excluded word never counts against an entry; it only no longer
    counts for it (the fourth addendum). So "hiv disease clinical stage 4
    with tb w/o malaria" puts 1C61.3 (associated with malaria) first and
    1C60.3, the entry meant, second, as 0152 does: tb starts no word, so
    1C60.3 names no more of `q`'s words than the malaria entries (7th on
    the third addendum's body, 5th on the second's). Typed with
    tuberculosis, 1C60.3 comes first.
  - A `q` with the word without and not the word with still counts its
    other words in all of an entry's words, its clauses' too (the second
    addendum's rule for them): "hiv disease clinical stage 4 tuberculosis
    w/o malaria" puts the 1C62.3 family (... without mention of
    tuberculosis or malaria) first, as the third addendum's body does
    (0152 put 1C60.3 first).
  - A `q` with both words counts its other words outside the entries'
    clauses (the second addendum's rule for them), so a site that ICD-11
    writes inside a clause no longer counts for the entry meant (the
    fourth review): "laceration of forearm w/o foreign body with
    infection" puts NC31.1 Laceration with foreign body of forearm first
    and NC31.0 Laceration without foreign body of forearm second, as 0152
    does (the third addendum's body put NC31.0 first); without the "with
    ..." tail NC31.0 comes first. Of 255 such queries that match (the 24
    "Laceration or Puncture wound without foreign body of ..." titles,
    typed "<kind> of <site> w/o foreign body with ...", with four forms of
    w/o and three tails), the entry meant comes first in 45, as on 0152
    (255 on the third addendum's body), and lower than on 0152 in 12;
    without the tail, first in all 85 that match (15 on 0152). The suite's
    case 5ag holds it. A rule for it is for a later file: the fourth
    addendum is the last 0167 rule.
  - The word without of `q` never counts (the fourth addendum), so a `q`
    that ends in it or in "w/o", as while typing, loses the third
    addendum's lift: "bipolar type i disorder current episode manic
    without" puts 6A60.1 (... with psychotic symptoms) first and 6A60.0
    (... without psychotic symptoms) second (first on the third
    addendum's body, 8th on 0152). The 260 titles with the word without,
    each typed up to it with its punctuation dropped: ending in the word
    (253 within 100 characters, all matching), the entry meant comes first
    in 198 (211 on the third addendum's body, 197 on 0152); ending in
    "w/o" (254), in 102 of the 226 that match (162, and 97 on 0152). None
    comes lower than on 0152. No screen calls the search yet.
  - A qualifier typed after `q`'s own "without ..." clause with no comma
    is a word of that clause (which runs to the next `,` or `;`, the next
    word with, or the end), so it is excluded and counts for no entry:
    "bipolar type i depressive without psychotic symptoms moderate" puts
    6A60.6 (severe) first, 6A61.4 second and 6A60.4 (moderate), the entry
    meant, third; "single episode depressive without psychotic symptoms
    moderate" puts 6A70.3 (severe) before 6A70.1, and "recurrent
    depressive disorder without psychotic symptoms moderate" 6A71.3 before
    6A71.1, each by its shorter title. 0152 gives the same orders, and the
    entry meant is still offered. Typed with a comma before the qualifier
    ("... without psychotic symptoms, moderate"), the clause ends there and
    the entry meant comes first. Ola (clinical owner, 4 Dec 2026) keeps
    the rule: ending `q`'s clause before the words no entry's clause names
    would count them as wanted and invert real exclusions ("pneumonia
    without effusion" would count effusion for the entries that have one).
    A later file could treat severity words, a closed set such as mild,
    moderate and severe, as never part of a "without ..." clause. The
    suite's cases 5al and 5am hold both forms.
  - Four problems 0152 already has in which entries match, outside 0167,
    which never changes which entries match (Ola tracks them separately;
    the fix is our other names in #342, or reading `q`'s shorthand in a
    later file):
    - "w/o" makes o a word that must match: the match still reads "w/o"
      as the words w and o, so "migraine w/o aura" offers only 8A80.1Y
      Other specified migraine with aura, and "malaria w/o complication",
      "measles w/o complication" and "varicella w/o complication" only
      entries with complications;
    - ca matches calculus: "bladder ca" and "ca kidney" put GB71.0
      Calculus in bladder and GB70.0 Calculus of kidney first, and "ca of
      prostate" offers only GA91.3 Calculus of prostate;
    - "1C62.3 hiv", a code and a word, is not a code, so 1C62.2 comes
      first (the same answer on 0152 and 0167);
    - "gestational hypertension with proteinuria" matches only "...
      without hypertension" entries (JA22.0, JA22, JA22.2, KA00.1). It has
      the word with, so 0167 puts JA22.2 Gestational oedema with
      proteinuria without hypertension first, where 0152 put JA22.0;
      neither is pre-eclampsia.
- **The first addendum's known effects, as the second addendum resolves
  them** (found by the build's second clinical and SQL reviews, on the
  2026-01 release). Which entries match, how many and `more` never change;
  only the order does:
  - A clause taken out for every `q` also took a site or a term that
    follows the negated words: "laceration of forearm" put NC31.0 11th, off
    the default page of 10 (54 of 63 laceration answers across 21 sites in
    three word orders moved the entry down), "pelvic fracture" put NB52.3
    first and the stable single-bone fractures in rows 6-10, and "orbit
    foreign body" put NA06.2 before NA06.1 Penetrating wound of orbit with
    or without foreign body. Now such a `q`, with no word with, counts
    every word, and each keeps 0152's order: all 63 laceration answers and
    the 84 puncture wound answers put the entry where 0152 does.
  - "w/o", "w.o" and "w/out" were not the word without, so a `q` typed
    with them had the clauses taken out: "spontaneous abortion complete w/o
    complication" put JA00.08 (with complications) first. On the second
    addendum's body such a `q` counted every word, unless it also had the
    word with, and put JA00.09 first again: of the 93 "without" titles
    that the first addendum's body moved when typed with "w/o" (91 down, 2
    up), 84 gave the design note's answer, and the other 9 had the word
    with; typed with "w/out", 35 of 40, and the other 5 had the word with.
    Since the third addendum such a `q` has the word without, so every
    word counts even with the word with: the title's own entry comes first
    for 90 of the 93 (19 on 0152, 39 on the second addendum's body),
    higher than on 0152 for 71 and as high for 22, and typed with "w/out"
    first for 39 of 40 (8 on 0152), higher for 31 and as high for 9; none
    comes lower than on 0152. Against the second addendum's body one comes
    lower: "gestational oedema with proteinuria w/o hypertension" puts
    JA22.2 second, after the shorter JA22, as 0152 does (every word counts,
    and both name all of `q`'s words). Since the fourth addendum
    hypertension, excluded, counts only in the clauses, and the word with
    only outside them, so JA22.2 comes first again. Typed with "w/" for
    each word with, the 1,166 titles with that word put their own entry
    first 1,162 times (780 on 0152), higher than on 0152 384 times and
    never lower.
  - The code shape took two-word queries such as "type 1", "lung ca",
    "type 3", "type 4", "nose ca" and "cord ca", which kept 0152's order.
    Now only an ICD-11 code's shape does, and those are counted (above).
- **Known effects of the second addendum's rules** (listed in 0167's PR;
  the 2026-01 release, the same on #342's seed; the first two open, the
  third resolved by the third addendum). A `q` with the word with still
  has the clauses taken out, so an entry whose clause names what was
  typed comes lower:
  - Of the 305,791 probe queries, 14 change order against 0152 this way:
    10 two-word queries such as "measles with", "rubella with", "varicella
    with" and "zoster with", which now put an entry with a complication
    first, not the one without, and "migraine with", which puts 8A80.0
    Migraine without aura third, after two aura entries (second on 0152);
    and 4 titles typed as written, each still first. A site after a clause
    still goes with it: "Laceration with foreign body of lower leg" puts
    NC91.0 Laceration without foreign body of lower leg last, after NB51.1
    and NB51.0 (second on 0152). Of 72 "with foreign body" queries (24
    laceration and puncture wound sites, in three word orders), the entry
    typed is first in all 72, as on 0152, and the same site's "without
    foreign body" entry comes lower in 14, past the page of 10 in 4:
    "puncture wound with foreign body of head" puts NA01.4 14th (7th on
    0152), "... of neck" NA21.2 15th (8th), "... of thorax" NA81.2 16th
    (10th) and "... of toe" ND12.62 13th (5th). The same on the first
    addendum's body.
  - A title that says "with or without X" loses X from the count when `q`
    has the word with, though the entry covers "with X": 2 titles of the
    2026-01 release, NA06.1 Penetrating wound of orbit with or without
    foreign body and KA84.5 (... with or without concomitant diffuse
    intravascular coagulation). No answer tried moves: each stays first
    for its queries.
  - Resolved by the third addendum (shorthand read in the count): a `q`
    with the word with and "w/o", "w.o" or "w/out" had the clause typed
    after "w/o" taken out too, and the o of "w/o" counted towards "Other",
    "of" and "or": "drug-induced or toxic liver disease with chronic
    hepatitis w/o cirrhosis" put DB95.10 (with cirrhosis) first and
    DB95.11, the entry typed, 4th (19th on 0152); "syndromes with multiple
    structural anomalies, w/o predominant body system involvement" put
    LD2F 5th (4th on 0152); and "hiv disease clinical stage 4 with tb w/o
    malaria" put 1C61.3Y Other specified HIV disease clinical stage 4
    associated with malaria first and 1C60.3 5th (2nd on 0152). Now
    DB95.11 and LD2F come first, and the hiv `q` put the 1C62.3 family
    first and 1C60.3 7th on the third addendum's body (since the fourth,
    2nd, as on 0152: a known limit, above). And "w/" was the word w,
    not the word with, so a `q` typed with it kept 0152's order, with the
    opposite meaning first: "varicella w/ complication" put 1E90.0
    Varicella without complication first, "malaria w/ complication"
    1F41.Z and 1F42.Z (both without complication), "needle stick w/
    injury" QA8F Needle stick without injury or harm, and "migraine w/
    aura" 8A80.0 Migraine without aura second. Now each puts an entry with
    first (1E90.Y, 1F41.Y, PK81.F, 8A80.1), and 8A80.0 comes 4th.
- **Release:** before the first ICD-11 release is activated. It rides
  alone, or only with files of 0165-0169 (not 0166, which goes alone),
  never with the sprint's files, 0179, 0180 or ORD-8's (the backend reviewer's rule for lane D's
  batch, 7167493074 point 3, as Ola's first addendum narrows it). It needs
  no lock.


### Target

a release after Release B (number given at merge).

Size: **M**: one search table and loader input, the recent table, the
nullable code, and the sensitive-list split. The ICD-11 sensitive ranges
need the lead's review.

## ORD-10 phase 2: Same-class medicine warning by ATC (planned, Release B, needs a migration: no)

Akos items: N-9 (N-9c), P0-5.

Status: planned, not live.

This builds on ORD-10 phase 1, built in wave 1 (live contract,
"ORD-10 phase 1"). It is code shipped alongside Release B. It needs no
migration of its own: it uses ORD-7's `ehr.catalog_medicines.atc_code` and
`ehr.duplicate_class_rules`.

It adds a warning when a current prescription is a *different* medicine of
the same class. It is a warning, never a block. It does not check drug
interactions: interactions would come only from a licensed, maintained
database, later (owner decision Q131 A, 19 Nov 2026; see ORD-13).

### Routes

No new route. These change while `DUPLICATE_CLASS_CHECK_ENABLED` is `true`:

| Method and path | Who may call | Permission |
| --- | --- | --- |
| `POST /api/v1/ehr/patients/:patientId/duplicate-medicine-check` | prescribers, direct care | `ehr.prescription.write` (unchanged) |
| `POST /api/v1/ehr/patients/:patientId/encounters/:encounterId/prescriptions` | prescribers, direct care | `ehr.prescription.write` (unchanged; `Idempotency-Key` as today) |

The request body is unchanged: `medicationDisplay`, optional
`medicationCodeSystem`, `medicationCode` and `excludePrescriptionId`. The
compared set is unchanged: this facility's current prescriptions readable
under consent, at most 500.

**How the class is found**, for the new medicine and for each compared
prescription:
1. `HID-MED` or `HID-FACILITY` code: the item's `atcCode`.
2. Code system `ATC`: the code itself.
3. Otherwise: the generic name found by phase 1's name rule against the
   formulary's generic names, then its `atcCode`.

No ATC means no class warning for that prescription. The same-medicine
check still runs.

**What counts as the same class.**
- By default, the same ATC level 4 (the first 5 characters, such as
  `C09AA`) with a different level 5.
- `ehr.duplicate_class_rules` (seed file `docs/codes/duplicate-class-rules.json`,
  approved by Health ID's named clinical lead, owner decision Q124 A, 19 Nov 2026) can
  change that per class:
  - `compare_at_level_3`: for example `M01A`, so two NSAIDs warn even
    though their level-4 classes differ.
  - `never_warn`: classes normally given together, for example
    antiretrovirals in one HIV regimen. Each rule carries a reason and its
    reviewer.
- Each class has a plain name from the same file (for example "NSAID pain
  relievers"), not WHO's ATC wording.

**Answer.** It has the same shape as phase 1. Each match gains `kind`
(`same_medicine` or `same_class`), and `matchedBy` gains the value `class`.
A class match adds `class`:

```json
{ "checked": true,
  "message": "This patient already has a current prescription for another medicine of the same kind (NSAID pain relievers). Check it before you continue.",
  "matches": [ { "prescriptionId": "…", "encounterId": "…", "medicationDisplay": "Diclofenac 50 mg tablet",
    "status": "active", "startsOn": "2026-12-01", "endsOn": null, "createdAt": "…",
    "matchedBy": "class", "kind": "same_class",
    "class": { "atc": "M01A", "name": "NSAID pain relievers" } } ] }
```

- Same-medicine matches come first, then class matches, newest first
  within each.
- A prescription is listed once only. When it is both, it is a same-medicine
  match.
- `message` keeps phase 1's sentence for same-medicine matches. It adds
  "This patient already has a current prescription for another medicine of
  the same kind (<name>)." or "This patient already has N current
  prescriptions for other medicines of the same kind (<name>).", and ends
  "Check it before you continue." or "Check them before you continue."
- While the setting is off, the answers are exactly phase 1's.
- Audit: phase 1's `ehr.prescription.duplicate-check` row adds
  `classMatchCount`. It still never names a medicine.

### Errors

The same as phase 1. A missing formulary or rule table never fails the
check. Class matching is then skipped, and `classChecked: false` is added
to the answer.

| HTTP | Code | Message |
| --- | --- | --- |
| 400 | `VALIDATION_FAILED` | existing |
| 400 | `PURPOSE_OF_USE_REQUIRED` | existing |
| 403 | `CONSENT_REQUIRED` | existing (phase 1) |

### Screen notes

- **Before it ships:** show phase 1's same-medicine warning only. It is
  already built (wave 1).
- **After it ships** (`catalog/status` gives `classDuplicateCheck: true`):
  - Read `kind` and show class matches under their own line: "Same kind of
    medicine: <class name>".
  - Save stays enabled.
  - Treat an unknown `kind` or `matchedBy` as a plain match, so later values
    never break the form.
  - When `classChecked` is false, show nothing extra.
- Free-text medicines get class warnings only when their name matches a
  formulary generic name. Picking from the list (ORD-7) gives the best
  checks.

### Depends on

- ORD-7: ATC on formulary items, the rules table and the loader.
- ORD-10 phase 1 (built in wave 1).
- Q131 A (owner decision, 19 Nov 2026): same-medicine and same-class
  warnings only, no interaction checks now.
- Q124 A (owner decision, 19 Nov 2026): Health ID's named clinical lead approves
  the class rules.
- The ATC licence question in ORD-7. Without ATC codes this package has
  nothing to compare.

### Target

Release B, code alongside ORD-7's migration.

Size: **S** for code. The clinical lead's first class-rule file is the real
work.

## ORD-4: Pharmacy accepts a prescription before dispensing (planned, Release B, needs a migration: yes)

Akos items:
- N-1 (the "Accepted" status)
- N-8 (the pharmacy part of "accepted by"; the laboratory keeps "Sample taken" as its first visible step, see Screen notes)

Status: planned, not live. Built in #<PR, to come> (migration 0144, provisional); live when Release B is signed. The contract as built is the section "ORD-4. The pharmacist accepts a prescription before dispensing" in [INTERFACE_CONTRACT.md](INTERFACE_CONTRACT.md), and this section is corrected to match the build (the ORD-4 build spec of 20 Nov 2026). Owner decision Q125 B, 19 Nov 2026: the pharmacy "Accepted" step is wanted.

Today (Release A, 0133) this hospital's pharmacy has a prescription as soon as the prescriber activates it. The automatic send makes the work item and records the prescriber as the one who accepted it into Pharmacy, with the fixed reason "Sent automatically when the prescription was activated" (0133 D7; never recorded as a pharmacist's acceptance, ORD-2). So the work item's `status: "accepted"` and `acceptedAt` (`pharmacy.service.ts:730` and `:736` on Release A) only mean "the pharmacy has it". No pharmacist has taken it on. ORD-4 adds that step: a pharmacist accepts the prescription, and the prescriber sees "Accepted" between "Sent to pharmacy" and "Dispensed".

### The steps

A work item gains `pharmacyStep`:

| `pharmacyStep` | Meaning | The prescriber's `ownProgress.status` (ORD-3) |
|---|---|---|
| `received` | sent to this hospital's pharmacy by itself (0133) and no pharmacist has accepted it yet | `received` |
| `accepted` | a pharmacist at this pharmacy accepted it; not dispensed yet | `accepted` (new value) |
| `dispensed` | dispensed | `dispensed` |
| `dispensing_reversed` | dispensed, then the dispensing was reversed | `dispensing_reversed` |

The third column is for this hospital's own items while they are not withdrawn. An item withdrawn before it was dispensed reads `withdrawn` or `sent_elsewhere`, whether `received` or `accepted` (which status wins: "The prescriber's progress" below), and to an ehr-api that does not send the second progress header (below) `accepted` is answered `received`. A route-backed item is always `accepted`, but it is another facility's prescription: its prescriber's `ownProgress` reads `not_received`, and its progress is on `orderRoute`.

`withdrawn: true` (0133 D8) stays a separate flag, as today. It can be on a `received` or an `accepted` item. An item a pharmacist brought in by hand is never flagged on a hold, a cancellation, an entry in error or an edit, because 0133 D8 marks automatic sends only. It is flagged only when it is sent to an outside pharmacy (`withdrawnReason: "sent_elsewhere"`, 0133 D14). After a dispensing, a change shows on every item, a hand-off item included, as Q132 A's notice (`changedAfterDispensing`).

Which items start at `accepted`:
- **A prescription from another facility.** The route's Accept (`POST /api/v1/pharmacy/order-routes/:routeId/accept`, `pharmacy.order-route.receive`) is already a member of this pharmacy taking the order on. It makes the work item with that member as `accepted_by` (`0086:8523`). The item is `accepted` from that moment (`acceptedWith: "order_route"`, read from the work item's `accepted_by_membership_id` and `accepted_at`), and needs no second step.
- **An own item a pharmacist brought in by hand** (`POST /api/v1/pharmacy/work-items/accept-ehr-prescription`, permission `pharmacy.work-item.accept`, which only the pharmacist role holds, `0023:24`). It is `accepted` from that moment, by that member (`acceptedWith: "hand_off"`, read from the work item).
- **An own item sent automatically** (a row in `pharmacy.own_prescription_sends` in state `sent` names its `work_item_id`, 0133 D6). It is `received` until a pharmacist accepts it or dispenses it (below).

The migration writes no rows for existing items. Items sent automatically before ORD-4 ships, and not dispensed, show `received` until they are accepted or dispensed.

### Routes

| Method | Path | Who | Permission |
|---|---|---|---|
| POST | `/api/v1/pharmacy/work-items/:workItemId/accept` (new) | A pharmacist at the `X-Facility-Id` facility who may write this work item: for this hospital's own work, on 0133's own-work basis (holds `pharmacy.work-item.read` and `pharmacy.order-route.receive` there) or the member's own consent grant to write records; for a prescription from another facility, its order route. Direct care only; an emergency (break-glass) session is refused, as for a dispensing. Origin and CSRF checks as for other browser writes. | `pharmacy.work-item.accept` (pharmacist role only; no role-table change) |
| GET | `/api/v1/pharmacy/work-items`, `/api/v1/pharmacy/work-items/:workItemId` (changed) | pharmacy staff, as today | `pharmacy.work-item.read` |
| POST | `/api/v1/pharmacy/work-items/:workItemId/dispensings` (changed) | pharmacist, as today | `pharmacy.dispensing.create` |
| POST | `/api/v1/pharmacy/work-items/progress` (changed; internal, ehr-api only, ORD-3) | ehr-api with the clinician's own credentials | `ehr.prescription.read` |
| GET | prescription list and read in ehr-api (changed, ORD-3) | as today | `ehr.prescription.read` |

**Accept.** Headers: `X-Facility-Id`, `X-Purpose-Of-Use: direct-care`, and a required `Idempotency-Key`. UUIDs only in the path; never a Health ID. Body, exactly this field:

```json
{ "expectedWorkItemVersion": 1 }
```

No typed reason, as for other first steps (FR-1, Q105). The work item's version does not change (an acceptance is its own row), so dispensing keeps binding to the same version.

Answer `201` the first time, `200` after that:

```json
{
  "workItemId": "uuid",
  "pharmacyStep": "accepted",
  "pharmacistAcceptance": {
    "acceptedAt": "2026-11-19T10:52:00.000Z",
    "acceptedByMembershipId": "uuid",
    "acceptedWith": "accept"
  },
  "alreadyAccepted": false
}
```

- `acceptedWith`: `accept` (this route), `dispensing` (recorded by a dispensing, below), `order_route` (the route's Accept) or `hand_off` (brought in by a pharmacist by hand).
- The screen shows the name through `GET /api/v1/identity/facility-staff-names?membershipIds=<id>` (SX-9, live contract).

Rules:
- **Once per work item, and safe to repeat.** The database keeps one acceptance per work item. Any later accept, by anyone and with any key, answers `200` with the stored acceptance and `alreadyAccepted: true`, and writes nothing except its audit row. A route-backed or hand-off item answers that `200` too, from its work item. The same `Idempotency-Key` with a different body answers 409 `IDEMPOTENCY_CONFLICT`; keys are kept per facility and pharmacist in the acceptances table, which also keeps the key of a dispensing that accepted an item. pharmacy-api looks the key up under row-level security, so an earlier acceptance under that key that the pharmacist can no longer read (that patient's consent grant ended, or a deny directive) is met only by the insert, through the table's unique key (23505): pharmacy-api runs its transaction once more, in case a request with the same key committed meanwhile, and if the insert meets the key again it answers the same 409, not a 500. Two pharmacists at once: one acceptance is recorded; the other's insert is refused (23505) or cancelled (40001), and pharmacy-api runs its transaction again, which gets the `200` answer (SERIALIZABLE, as a dispensing).
- **Only while it can still be dispensed.** If the item is not yet accepted, the accept refuses an item marked `withdrawn` (read from the migration's steps reader, below), and the database's insert trigger makes the same check that 0101 makes for a dispensing (`pharmacy.validate_dispensing()`: the prescription is active and at the version the pharmacy holds, read FOR SHARE) and checks 0133's claim and send again. Either refusal answers 409 `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE`, with the problem member `withdrawnReason` when the item was withdrawn: `changed` with "This prescription can no longer be dispensed here"; `sent_elsewhere` with "This prescription was sent to another pharmacy, so it can no longer be dispensed here". With no reason (no longer active, or not at the version held, for example completed) the answer is "This prescription can no longer be dispensed here" with no `withdrawnReason`. An item already accepted answers its acceptance (`200`), even once withdrawn.
- **Already dispensed.** If an acceptance is stored, the accept answers it (`200`). An item dispensed with no acceptance on record (before ORD-4 shipped, or by a Release A pharmacy-api after it) has none, and the accept answers 409 `PHARMACY_WORK_ITEM_ALREADY_DISPENSED` with the dispensing's message (existing code: a second dispensing's refusal, `pharmacy.service.ts:459` on Release A).
- **It cannot be undone.** There is no "un-accept". A dispensing reversal does not remove the acceptance.
- **Dispensing a `received` item accepts it first**, in the dispensing's own transaction, by the dispensing pharmacist (`acceptedWith: "dispensing"`, a moment before the dispensing's time; the acceptance keeps the dispensing's `Idempotency-Key` and request digest). A dispensing is never refused because there is no acceptance, nor because the acceptance could not be written: it is written in a savepoint and skipped on a database without the migration or on any failure (a serialization failure or deadlock runs the whole dispensing again). Today's pharmacy screens, and a pharmacy site rolled back alone, keep working.
- **Refills (ORD-12):** one acceptance per work item, before the first fill. Refills need no new acceptance.
- **Audit.** Every accept call that answers `200` or `201` writes one row naming the patient, `pharmacy.work-item.pharmacist-accept` (resource `pharmacy-work-item`), with `outcome` (`accepted` or `already_accepted`), `acceptedWith`, and the basis always named, as the work list's rows name it (`basis: 'consent'`, `'own-work'`, or `'order-route'` with `orderRouteId`). It is written in the same transaction: no answer without its audit row. A refusal writes no row of its own (its transaction is rolled back), as a refused dispensing writes none. A dispensing that recorded the acceptance adds `acceptedWithDispensing: true` to its `pharmacy.dispensing.create` row. The work item's history gains one `pharmacist_accepted` event (`event_version` 2, reason "Accepted by the pharmacist"). No outbox event and no notice: ORD-11 notifies only for dispensings and reversals.

**Work item answers** (list, read, and the accept answer) gain:

```json
{ "pharmacyStep": "received", "pharmacistAcceptance": null }
```

`status: "accepted"` and `acceptedAt` stay as they are, so no exact-body test of today's fields changes. They mean "the pharmacy has it" and "when it arrived". The screen uses `pharmacyStep` for the steps. The two fields come right after `dispensing`. A route-backed item always carries them (`acceptedWith: "order_route"`, from its work item), also on a database without the migration. An own item carries them only when the migration's steps reader answered it; they are absent from an older pharmacy-api, and for an own item on a database without the reader or when the reader fails: never a guessed step. The first answer of `accept-ehr-prescription` carries neither; its replay carries both.

**The prescriber's progress (ORD-3, extended).**
- The pharmacy progress item may now carry `status: "accepted"`, and gains `acceptedAt` (ISO time, or `null`). The exact new value is `accepted`. It is added to `PharmacyProgressStatus` (`services/pharmacy-api/src/pharmacy/work-item-progress.service.ts:26` on Release A) and to ehr-api's `PharmacyOwnProgressStatus` and `PHARMACY_STATUSES` (`services/ehr-api/src/integrations/work-item-progress.service.ts:26` and `:56` on Release A).
- ORD-3's table gains one row: `accepted` means a pharmacist at this hospital's pharmacy accepted it at `acceptedAt`, and it is not dispensed yet.
- Which status wins: `dispensing_reversed`, then `dispensed`, then `sent_elsewhere`, then `withdrawn`, then `accepted`, then `received`. So an accepted prescription that is then put on hold reads `withdrawn`, with its `acceptedAt` kept. A prescription a pharmacist brought in by hand reads `accepted`, with `acceptedAt` equal to `receivedAt` (it is never `withdrawn` on a hold, above).
- ehr-api's `ownProgress` gains `acceptedAt` next to `receivedAt`, `dispensedAt` and `reversedAt`, always present (`null` when there is none). A missing `acceptedAt` parses as `null`.
- **Either image may go first: a second header.** ehr-api sends `X-HID-Own-Progress-Accepted: ord4` beside `X-HID-Own-Progress: 0133` on the pharmacy call only (always; not a setting). pharmacy-api answers `accepted` and `acceptedAt` only when both headers are there, each value matched exactly. Without the second header, `accepted` is answered `received` (times kept) and `acceptedAt` is left out. So today's ehr-api, which treats a whole batch as `unknown` when one status is a value it does not know (`parseItems`, same file, `:194` on Release A), never meets `accepted`. Today's pharmacy-api matches `X-HID-Own-Progress` exactly (it stays `0133`) and ignores the second header, so it never sends `accepted` or `acceptedAt`. Either image may be deployed, or rolled back, first. This replaces the earlier "deploy ehr-api first".
- A prescription sent to another facility is unchanged. Its `ownProgress` stays `not_received`, and its progress is on `orderRoute`, whose own state already shows the other pharmacy's Accept (sections 21-24).
- MY-1's "Ordered by me" list carries the same `ownProgress`, so it shows `accepted` too.

**Sending to an outside pharmacy (Q119 and Q121 A, built in 0133 D14, Release A).** The prescriber may send a prescription to an outside pharmacy until this hospital's pharmacy dispenses it (ORD-2). **An acceptance does not block that. Only a dispensing does.** The send withdraws this hospital's pharmacy item whether or not it was accepted (`withdrawnReason: "sent_elsewhere"`). The acceptance stays on record and the item keeps `pharmacyStep: "accepted"`. ORD-4 adds no check of its own to that send. Accepting an item sent elsewhere that nobody had accepted answers 409 `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE` "This prescription was sent to another pharmacy, so it can no longer be dispensed here", with `withdrawnReason: "sent_elsewhere"`. Its `ownProgress` reads `sent_elsewhere`, with `acceptedAt` kept when it was accepted.

**Stop and hold.** An acceptance does not stop the prescribing team from putting the prescription on hold, cancelling it, entering it in error, editing it or resuming it. 0133 D8 marks the item `withdrawn` exactly as today. The acceptance is kept, `ownProgress` reads `withdrawn`, and Dispense answers 409 `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE` (0101, unchanged). D8 marks automatic sends only, so an item a pharmacist brought in by hand is never marked: it stays `accepted` (`ownProgress` too), and Dispense answers the same 409 (0101). After a dispensing, the item stays `dispensed` and shows Q132 A's notice.

**"We can't complete this order" (D18, section 24).** This is for prescriptions from another facility, and it is unchanged. Such an item is `accepted` when its route is accepted, so the command is offered exactly as today (`POST /api/v1/pharmacy/order-routes/:routeId/cannot-complete`, `pharmacy.order-route.receive`). ORD-4 adds no "can't complete" for this hospital's own prescriptions. A pharmacist who accepted one and then cannot dispense it tells the prescriber, who holds or stops it (the item is then `withdrawn`).

**Database** (migration 0144, number provisional, given in merge order at the Release B cut-off; needs 0001-0137):
- A new table, `pharmacy.work_item_acceptances`: one row per work item (`work_item_id` unique), with patient, facility, `accepted_by`, `accepted_by_membership_id`, `accepted_at`, `accepted_with` (`accept` or `dispensing`), the idempotency key, the request digest and the correlation id, and unique `(facility_id, accepted_by, idempotency_key)`. No foreign keys (0133 D6's pattern; the insert trigger checks what they would). Rows are never updated or deleted (0023's `pharmacy.reject_immutable_evidence()`; no runtime holds UPDATE or DELETE). Row-level security, enabled and forced, follows the dispensings table: four policies, the two consent and order-route ones (`pharmacy.context_allows`) and 0133's two own-work ones for a row anchored on its work item (0133's own-work policies are now 46). SELECT and INSERT for `hid_pharmacy_runtime` and `hid_schema_test_runtime`, here and in `runtime-grants.sql`.
- An insert trigger, `pharmacy.validate_work_item_acceptance()` (SECURITY DEFINER), owned by the owner of `pharmacy.validate_dispensing()`: 0133 D5's two `ehr.prescriptions` policies name only that role, so with another owner a pharmacist with no consent grant would find no prescription under forced row-level security. No role may execute it. It refuses with 23514, in this order:
  - "Pharmacist acceptance does not match its work item and actor context": the session is incomplete, or its purpose is not `direct-care` (an emergency session and any other purpose are refused, as for a dispensing), or the row is not the session's (facility, account, membership), or the work item is not found with the row's patient and facility;
  - `PHARMACY_WORK_ITEM_NOT_SENT_AUTOMATICALLY`, DETAIL `order_route` or `hand_off`: the item is route-backed, or no `sent` row of 0133's sends table names it (pharmacy-api answers those items from the work item and never inserts for them);
  - `PRESCRIPTION_SOURCE_NOT_DISPENSABLE`, after the prescription is read FOR SHARE as 0101 does, the most specific first: DETAIL `not_claimed` (the claim is dispensed or missing), `sent_elsewhere` (the claim was released, 0133 D14), `changed` (the send was withdrawn, 0133 D8), or no DETAIL when 0101's source check fails.
- `pharmacy.work_item_events` accepts `event_type` `pharmacist_accepted` with `event_version` 2, as well as `prescription_accepted` with version 1 (today only the latter, `0023:105`): both 0023 CHECKs are widened under their names (added NOT VALID, then validated), and `unique (work_item_id, event_version)` keeps one event of each per item. `pharmacy.validate_work_item_event()` is replaced: 0077's text, unchanged, for a version-1 `prescription_accepted` event; for a version-2 `pharmacist_accepted` event, the session's account and membership (0077's rule; not its facility or purpose, which the acceptance's trigger checked), equal to the event's actor and to the item's acceptance's, the event's patient and facility the acceptance's, and the reason "Accepted by the pharmacist", else 23514 "Pharmacy work-item event does not match its pharmacist acceptance"; any other pair refused with 0077's message. Its attributes, owner and ACL stay 0077's.
- A reader, `pharmacy.own_work_item_steps(uuid[])` (SECURITY DEFINER, STABLE, at most 200 ids, EXECUTE for the same two runtimes): 0133's `pharmacy.own_work_item_states` columns, exactly (`work_item_id`, `basis`, `withdrawn`, `withdrawn_reason`), plus `sent_automatically` and the acceptance's `accepted_at`, `accepted_by_membership_id` and `accepted_with` (or null), for own items only. It is needed because no runtime may read 0133's sends table, so pharmacy-api cannot tell `received` from a hand-off by itself; and one call answers what `own_work_item_states` answers too, so the list, a read and the progress still make one reader statement.
- No change to `pharmacy.work_items`. Its `status` stays `accepted` (`0023:62`) and its `row_version` stays 1 (`0023:82`), so dispensings keep binding to version 1 (`0023:119`). Items from another facility and items brought in by hand need no row: their acceptance is read from the work item itself.
- The progress read (`WORK_ITEM_PROGRESS_QUERY`) and the work list's queries are unchanged. Where pharmacy-api asked `pharmacy.own_work_item_states`, it asks the steps reader, and on a database without the migration (42883) it asks `own_work_item_states` again in the same savepoint.
- Locks: ACCESS SHARE on the seven tables the migration opens without changing them (the work items, dispensings, 0133's sends and claims, `ehr.prescriptions`, `identity.staff_facility_memberships` and `auth.accounts`) and on the indexes of all but `ehr.prescriptions`, then, last, ACCESS EXCLUSIVE on `pharmacy.work_item_events` until commit (the CHECKs' validation included, since the runner applies each file in one transaction); NOWAIT, tried again every 100 ms for at most 50 attempts (5 to 5.5 seconds), and nothing after that waits for a lock. 43 to 46 ms in all on a copy with 20,000 work items and events, of which the hold was 25 to 29 ms. No backfill.
- Undo by hand only, in the order the migration's header gives, and before any step of 0133's undo (its own-work policies call 0133's D1 functions, and its reader and trigger read 0133's sends table). The widened CHECKs stay, so the migration cannot be applied again: its ledger row stays, and a later migration brings the step back.
- Release A images work unchanged on this schema (they never call or write the new objects; their version-1 events meet 0077's text), so each image can be deployed, or rolled back, on its own after the migration.

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | One or more request fields are invalid. (an unknown field, a version that is not a whole number of 1 or more) |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | existing, "Idempotency-Key must contain 16 to 128 URL-safe characters" |
| 400 | `PURPOSE_OF_USE_REQUIRED` | existing, "X-Purpose-Of-Use must be direct-care or emergency" |
| 403 | `PERMISSION_DENIED` | existing, "Required Pharmacy permission is missing" (no `pharmacy.work-item.accept`) |
| 403 | `PHARMACY_ACCESS_DENIED` | existing, "Pharmacy access is not authorized" (no basis to write this item), or "Break-glass authorization cannot mutate Pharmacy records" (an emergency session) |
| 404 | `PHARMACY_WORK_ITEM_NOT_FOUND` | existing, "Pharmacy work item was not found" |
| 409 | `ORDER_ROUTE_CLOSED` | existing, "This prescription from another facility is closed: stop work on it" (a route-backed item whose route is closed, as for a dispensing) |
| 409 | `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE` | existing, "This prescription can no longer be dispensed here" (withdrawn, with `withdrawnReason: "changed"`; or no longer active at the version held, with no `withdrawnReason`) |
| 409 | `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE` | existing, "This prescription was sent to another pharmacy, so it can no longer be dispensed here" (sent elsewhere, with `withdrawnReason: "sent_elsewhere"`) |
| 409 | `PHARMACY_WORK_ITEM_ALREADY_DISPENSED` | existing, "A full dispensing is already recorded for this work item; partial dispensing is not supported" (dispensed with no acceptance on record) |
| 409 | `IDEMPOTENCY_CONFLICT` | existing, "Prescription acceptance conflicts with existing Pharmacy work" (the hand-off's message; also when the earlier acceptance under that key is one the pharmacist can no longer read) |
| 412 | `PHARMACY_WORK_ITEM_VERSION_CONFLICT` | existing, "Dispensing must bind to the exact accepted work-item version" (the dispensing's message) |
| 423 | `CROSS_FACILITY_ORDERS_UNAVAILABLE` | existing, "Work on orders from other facilities is paused by Health ID" (a route-backed item while work on routes is paused, as for a dispensing) |
| 503 | `ORDER_ROUTE_UNAVAILABLE` | existing, sent as "The service could not complete the request." (the order route check answered something unexpected; every 5xx detail but the next row's is replaced by that text) |
| 503 | `PHARMACY_ACCEPTANCE_UNAVAILABLE` | Accepting is not available right now. Please try again. (on a database without the migration; the only new code, and its text is sent as written) |

These are the route's own answers. It also gives those every Pharmacy browser write gives (the guard's 401 and 403 `FACILITY_ACCESS_DENIED`, Identity's refusals passed on, 502 `INVALID_IDENTITY_RESPONSE`, 503 `IDENTITY_SERVICE_UNAVAILABLE`, and 500 `INTERNAL_ERROR` on any other failure, a failure of the steps reader included); the built contract lists them.

### Screen notes

- **Pharmacy list and item:**
  - On a `received` item that is not withdrawn, show "Accept" as the main button. After it, show "Accepted by <name> 10:52" (the name from SX-9's staff names).
  - Dispense stays enabled on a `received` item, because a dispensing accepts it too. Lead with Accept, then Dispense.
  - On `alreadyAccepted: true`, show "Already accepted by <name> 10:52" and treat it as done.
  - On 409 `PHARMACY_PRESCRIPTION_NOT_DISPENSABLE`, show its message and reload. A withdrawn item stays "Changed or stopped by the prescribing team" (`withdrawnReason: "changed"`) or "Sent to another pharmacy by the prescribing team" (`sent_elsewhere`), with Accept and Dispense disabled (ORD-2).
  - With no `pharmacyStep` (an older pharmacy-api, or a database without the migration), show no step, as before this ships.
  - A dispensed item with `changedAfterDispensing` shows Q132 A's notice next to the step.
- **The prescriber's order row:** "Sent to pharmacy 10:40", "Accepted 10:52", "Dispensed 11:05". Use ORD-3's withdrawn text for `withdrawn`. The prescriber's row shows no pharmacist's name: `ownProgress` carries none.
- **Before this ships:** show "Sent to pharmacy 10:40", then "Dispensed 11:05". Never show "Accepted" or "Accepted by pharmacist" for this hospital's own prescriptions.
- **A prescription sent to another facility:** show the route's own states (sections 21-24), as today.
- **A lab request:** "Sample taken 09:30" (`sample_collected`) stays the laboratory's first visible step. There is no laboratory "Accepted" step in this package.

### Depends on

- ORD-2 (0133) and ORD-3 (Release A).
- 0101 (the dispensing source check) and section 13.
- Sections 21-24 for prescriptions from another facility; D18 is unchanged.
- Q125 B (owner decision, 19 Nov 2026). Q119 and Q121 A (decided) for the outside send.
- ORD-12 (one acceptance per work item, refills included), MY-1 (shows `accepted`), ORD-11 (no notice for an acceptance), Q132 A (a change after dispensing; the step stays `dispensed`).

### Target

Release B (lane D). Size **M**:
- one table with its row-level security and insert trigger, two widened CHECKs, the replaced event validator, and one reader;
- one route, and the dispensing change;
- the list, read and progress fields in pharmacy-api and ehr-api (either image first: the second progress header);
- audit and tests, including a step in `services/ehr-api/scripts/verify-own-facility-work-runtime.mjs`: a pharmacist without a consent grant accepts on the own-work basis, the doctor's `ownProgress` reads `accepted` and then `dispensed`, and a hold after an acceptance reads `withdrawn`.

## Q132 A: A change after dispensing reaches the pharmacy (planned, Release B, needs a migration: yes)

Akos items:
- none; owner question Q132 (asked in the review of ORD-2, #280)

Status: planned, not live. Built in #<PR, to come> (migration 0148, provisional); live when Release B is signed. The contract as built is the section "Q132 A. A change after dispensing reaches the pharmacy" in [INTERFACE_CONTRACT.md](INTERFACE_CONTRACT.md), and this section is corrected to match the build (the Q132 A build spec of 20 Nov 2026). Owner decision Q132 A, 19 Nov 2026: "it reaches the pharmacy. If a prescription is held, cancelled, entered in error or edited after the pharmacy dispensed it, the dispensed item shows a clear notice (for example 'Changed after dispensing: cancelled by the prescriber'), so the pharmacist can contact the patient. Built in Release B; it does not change 0133 or block Release A." The shape below is the coordinator's decision 1 on #258, 20 Nov 2026; **(coordinator decision 1, 20 Nov 2026)** marks the lines that rest on it.

Today (Release A, 0133, and ORD-4, 0144) a change made after the pharmacy dispensed an item reaches no pharmacy screen. The item stays dispensed (`pharmacyStep: "dispensed"`, ORD-4), and `withdrawn` is never set on a dispensed item (ORD-2). The records that exist are not enough for a notice:

| Record today | What it lacks |
|---|---|
| The automatic send's `withdrawn_at` (0133 D8) | It keeps the first change only, with no kind, and exists only for items sent automatically. An item a pharmacist brought in by hand, or one from another facility, has no send. |
| The route event `order_changed_after_completion` (0086) | Items from another facility only. Its reason is only `order_changed` or `entered_in_error`, so a hold, a cancellation, an edit and a resume look the same. |
| ehr-api's audit row `ehr.prescription.update` | No status and no field list. |
| The chart's version history (`ehr.record_versions`) | It has everything, but a pharmacist working on the own-work basis cannot read it (consent only), and 0133 gives the pharmacy no reader of chart tables. |

So a pharmacist who handed over a medicine that was then cancelled is not told. Q132 A tells them.

### What the pharmacy sees

A dispensed work item gains `changedAfterDispensing` when its prescription is changed after the dispensing. Each change is one of these, checked in this order; the first that holds wins, so a stop always wins over an edit sent in the same change:

| `change` | The change | Words on this hospital's own item |
|---|---|---|
| `entered_in_error` | entered in error | Changed after dispensing: entered in error by the prescribing team |
| `cancelled` | cancelled | Changed after dispensing: cancelled by the prescribing team |
| `on_hold` | put on hold (also when an edit came in the same change) | Changed after dispensing: put on hold by the prescribing team |
| `edited` | resumed from hold, and what it now says is not what was dispensed: an edit made during the hold, in the same change, or before the hold | Changed after dispensing: edited by the prescribing team |
| `resumed` | resumed from hold, exactly as dispensed | Changed after dispensing: resumed by the prescribing team |
| `edited` | still active, and what it says changed (through ehr-api: its frequency, instructions or end date) | Changed after dispensing: edited by the prescribing team |

- The owner named four changes; `resumed` is added by the coordinator's decision **(coordinator decision 1, 20 Nov 2026)**.
- Not shown and not counted: completing a prescription; a change that changes nothing (ehr-api raises the version when a value is sent again unchanged); an edit while the prescription stays on hold (it shows when the prescription is resumed, as `edited`); and a status this build does not know. Not recorded at all: any change after the prescription was cancelled, entered in error or completed (ehr-api accepts such edits), so a later edit never hides a stop.
- "What was dispensed" is the prescription as it was when the item was dispensed. An own item is dispensed only at the version the pharmacy holds (0101), and any change to another facility's prescription before its dispensing cancels the route (0086), so the first change recorded after the dispensing starts from it. For an item already changed before migration 0148 ran, the comparison starts from what it said just before its first change after 0148 (no backfill, below). An edit of an active prescription is compared with the version just before it, so an edit back to the dispensed text is still `edited`, and counted.
- Which items: this hospital's own items sent automatically, own items a pharmacist brought in by hand, and items from another facility's order route. This differs from `withdrawn` (ORD-2), which marks automatic sends only.
- "After dispensing": the item's first dispensing was recorded before the change. A reversed dispensing still counts; the item shows `dispensing.reversed: true` beside the notice. The database decides it by the order in which the two commit, not by comparing times: a dispensing holds the prescription (own items, 0101) or the route (items from another facility) until it commits, and a change waits for it.
- With ORD-12 (refills), "after dispensing" means after the first fill.
- No backfill: only changes made after migration 0148 runs are shown, for items dispensed at any time **(coordinator decision 1, 20 Nov 2026)**.
- No acknowledgement in Release B: the notice stays on the item, and nobody can mark it seen **(coordinator decision 1, 20 Nov 2026)**.
- Never on the same item as `withdrawn`, which exists only before a dispensing.
- `pharmacyStep` (ORD-4) stays `dispensed` or `dispensing_reversed`. `status`, `acceptedAt`, `version` and `dispensing` keep their meaning.

### Routes

No new route. Changed:

| Method | Path | Who | Permission |
|---|---|---|---|
| GET | `/api/v1/pharmacy/work-items`, `/api/v1/pharmacy/work-items/:workItemId` | pharmacy staff, as today | `pharmacy.work-item.read` |
| POST | `/api/v1/pharmacy/work-items/accept-ehr-prescription` (its replay only; internal, ehr-api only) | a pharmacist, through ehr-api's `POST /api/v1/ehr/patients/:patientId/encounters/:encounterId/prescriptions/:prescriptionId/pharmacy-work-item`, which passes the answer through unchanged, as today | `pharmacy.work-item.accept` |

Not changed: the dispensing and its reversal, ORD-4's Accept, the order-route routes, the progress call (ORD-3) and its two headers, and ehr-api's code and its own answers (it passes the hand-off's replay through unchanged).

**Work item answers** (the list and a read) gain, on a dispensed item whose prescription changed afterwards **(coordinator decision 1, 20 Nov 2026)**, the field below. A replay of `accept-ehr-prescription` answers it too, but that is not a path the notice takes in practice: any change after the dispensing raises the prescription's version, which the replay's digest covers, so a hand-off after a change answers 409 `IDEMPOTENCY_CONFLICT` before the notice is read; only `@hid/api-client`'s single immediate retry of the same request could meet one.

```json
{ "changedAfterDispensing": { "change": "cancelled", "changedAt": "2026-11-20T09:15:00.000Z", "changeCount": 2 } }
```

- `change`: the latest shown change, one of the five codes above.
- `changedAt`: when the latest shown change was made (ISO time, as the database recorded it, after any dispensing it waited for).
- `changeCount`: how many shown changes were made after the dispensing (1 or more).
- "The latest change first" means that `change` and `changedAt` are the latest change's. The field is one object, not a list.
- It is the item's last field, after `withdrawn` and `withdrawnReason`.
- Absent when no change is shown, when the item has no dispensing, from an older pharmacy-api, on a database without migration 0148, when the reader fails (pharmacy-api logs a warning and answers the list and the read without it), and on one item whose recorded time or count does not read cleanly (a warning naming that work item only). Never a guessed notice.
- `change` may be missing from a notice that is present: the database may answer a code this pharmacy-api does not know, or pharmacy-api one the client does not know (a newer backend). Clients must accept that.
- It adds no prescription id, version, encounter or name. An item from another facility still carries none of that facility's ids.
- No audit row is added: no new person is shown (0125's rule). The list's and the read's audit rows are unchanged and already name the item and the patient. The change itself is audited where it is made (ehr-api's `ehr.prescription.update`, and for an item from another facility the route's `ehr.order-route.order-changed`).

**Who changed it.** The answer names nobody. The screen says "by the prescribing team" on this hospital's own items: anyone at the prescribing facility who may change the prescription can do so, not only its writer (ORD-2). The owner's "cancelled by the prescriber" is an example of the notice, not its words. On an item from another facility it says "by <ordering facility>", from the item's `orderRoute.orderingFacilityName` **(coordinator decision 1, 20 Nov 2026)**.

**Who sees it.** Exactly the pharmacy staff who see the item: at the session's facility, by the member's own consent grant or the item's order route, or, for this hospital's own items, by 0133's own-work basis. The route checks `pharmacy.work-item.read`, and the database reader checks it again.

**Items from another facility: a stated limit.** The notice shows only while the pharmacy may read the item: its route allows reads until 14 days after the dispensing, and never more than 45 days after acceptance. Entering the prescription in error after the dispensing ends that access at once. So a pharmacist with no consent grant of their own never sees "entered in error" on such an item: the item leaves their list, a read answers 409 `ORDER_ROUTE_CLOSED` "This prescription from another facility is closed: stop work on it", and the patient is told (`ORDER_ROUTE_CANCELLED`, 0086). A member with a consent grant of their own still sees the item and the notice. Changing this needs a change to 0086's route rules, which Release B does not make.

**The list's order (unchanged).** A dispensed item keeps its place in the done work, ordered by the day it was received, and leaves the list 90 days after that day (Q123 A). A change does not move it up or bring it back. A read by its id still answers it, with the notice.

**The prescriber's side (unchanged)** **(coordinator decision 1, 20 Nov 2026)**. `ownProgress` stays `dispensed` (or `dispensing_reversed`). The progress call, its headers and ehr-api's prescription answers are unchanged, and the PATCH answers no `pharmacyHandoff`, as today. No notice and no outbox event is sent (ORD-11 notifies dispensings and reversals only).

**Database** (migration 0148, number provisional, given in merge order; built on Release B, where 0144 is live; it needs 0001-0137, and 0138-0146 changed nothing it pins or reads):
- One trigger on `ehr.prescriptions`, `prescriptions_pharmacy_change_after_dispensing`: AFTER UPDATE, for each row, only when the prescription was active or on hold before the change, in origin mode (as 0133 D8's). Its function (SECURITY DEFINER, run as the owner, executed by no role) never refuses the change it follows. It reads only 0133's claims (row-level security on and not forced, so the owner is never filtered) and writes one row per prescription version for each dispensed item of the prescription, with the time taken when it runs. Its name sorts after `prescriptions_order_routes_sync` (0086) and D8's trigger, so it runs after the route sync has waited for a dispensing in flight. The migration checks that no trigger on the table sorts after it.
- One table, `pharmacy.prescription_changes_after_dispensing`: the work item, its facility, the prescription version, the status before and after, a SHA-256 fingerprint of the prescription's content before and after, and the time. No actor, no reason, no field value, no prescription id. Key (`work_item_id`, `prescription_version`). Rows are never updated or deleted. Row-level security on, not forced, no policy, no grant: the owner's only, like 0133's claims. The fingerprint is the prescription row without its status, version and two times, so it names no column. A later migration that adds a column with a value in every row adds that column to the fields the fingerprint leaves out, or the first resume after it reads `edited`. A later type change that changes a column's text in the fingerprint (`numeric(12,4)` to `numeric(14,6)` turns `1.0000` into `1.000000`), or a rename or drop of a column that holds values, also makes the first resume after it read `edited` (the safe side).
- One reader, `pharmacy.work_item_changes_after_dispensing(uuid[])` (SECURITY DEFINER, STABLE, at most 200 ids, else 22023 `WORK_ITEM_CHANGES_AFTER_DISPENSING_INVALID`): the labels above, only for items the session may read (`pharmacy.work_items`' two read policies, repeated as conditions, so a superuser owner and production's owner answer alike). EXECUTE for `hid_pharmacy_runtime` and `hid_schema_test_runtime`, here and in `runtime-grants.sql`. The labels are set by the reader from the recorded facts, so a later change to the rules applies to rows already recorded, and an edit made during a hold can show at the resume.
- No change to 0133 or 0144, to `pharmacy.work_items`, or to `ehr.prescriptions`' columns, policies or row-level security. No 0148 function body names `ehr.prescriptions`, so 0133's list of owner-run readers of prescriptions stays as it is.
- Locks: ACCESS SHARE on the tables the migration reads (the work items, 0133's claims, and the account, staff, membership, role, permission, facility and organization tables its post-check probe of the reader opens) and their indexes, then, last, SHARE ROW EXCLUSIVE on `ehr.prescriptions` until commit (what CREATE TRIGGER needs). While it is held, every prescription create and change waits until the migration commits; reads, `FOR UPDATE` and the dispensing's `FOR SHARE` do not, and nothing fails. NOWAIT, tried again every 100 ms for at most 50 attempts (5 to 5.5 seconds), and nothing after that waits for a lock; an autovacuum or ANALYZE of `ehr.prescriptions` that is still running after the last attempt stops the file, nothing applied. On Release B with 20,000 prescriptions, work items and claims the file took 32 to 60 ms to commit, of which the hold was 15 to 31 ms, in ten runs with each kind of applier (on the earlier base, 0001-0137 and 0144: 44 to 78 ms and 20 to 26 ms). A post-check probe that meets a busy table stops the file in the same busy wording as the lock step, so the runner's dry run retries it. No backfill.
- Undo by hand only, in the order the migration's header gives: the trigger first, then the reader, the trigger function and the table. Dropping the trigger takes ACCESS EXCLUSIVE on `ehr.prescriptions`, so it is run under a short `lock_timeout` and repeated, or the trigger is disabled first (SHARE ROW EXCLUSIVE) and dropped later. Dropping the table while the trigger stands would make every change of an active or held prescription fail. 0148's undo comes before any step of 0133's undo and does not depend on 0144's.
- Release B images (the live ones) work unchanged on this schema: ehr-api's changes fire the trigger, which cannot refuse them and costs one index probe when nothing was dispensed; Release B's pharmacy-api calls nothing of 0148.

**Rollout.** Either image may be deployed, or rolled back, first, and no header is needed. The list and the read are browser calls and the field is optional, and ehr-api only passes the hand-off's replay through; today's pharmacy-api never calls 0148's reader; the new pharmacy-api answers no notice on a database without 0148; ehr-api does not change. Release B's `@hid/api-client` builds the item from the fields it knows and drops this one.

### Errors

None new. The list and the read keep their errors. A failure of the new reader never fails them: the notice is left out (above).

### Screen notes

- **Pharmacy list and item:**
  - On an item with `changedAfterDispensing`, show the words from the table above, then the time in Lagos time (for example "Last change: 20 Nov 2026, 09:15" for a `changedAt` of `2026-11-20T08:15:00.000Z`) and the next step, "Contact the patient." With `changeCount` above 1, add " (changed n times)", for example " (changed 2 times)".
  - On an item from another facility, say "by <orderRoute.orderingFacilityName>" in place of "by the prescribing team"; with no route card or no name, "by the ordering facility".
  - With no `change` (a newer backend), show "Changed after dispensing by the prescribing team" (or "by <ordering facility>").
  - Show the words, never the code (`on_hold`, `entered_in_error`), a version or an id. Keep the words in the strings file.
  - No "Dismiss" or "Seen" button in Release B.
  - The notice sits next to the dispensed step, and next to the reversal when there is one. `withdrawn` items keep ORD-2's words; the two never meet.
  - With no `changedAfterDispensing`, show nothing, as before this ships.
- **The prescriber's order row:** unchanged.
- **Before this ships:** nothing changes on screen.
- **`@hid/api-client`:** `PharmacyWorkItem` gains `changedAfterDispensing?` with `change?`, `changedAt` and `changeCount`. A notice with a `change` the client does not know is kept without `change`, unlike ORD-4's steps, which are dropped: a safety notice is better shown without its reason than not at all. A notice that is not an object, a missing time, or a count that is not a whole number of 1 or more is refused with 502, like any other broken field.
- **Items from another facility through `@hid/api-client`:** the client accepts such items, without the ids they never carry and with their `orderRoute` card, since `2a9aa2f3` (in Release B), so "by <ordering facility>" can be shown through the client. pharmacy-api's client contract spec pins a route-backed notice.

### Depends on

- ORD-2 (0133: D8's trigger is the model; D14's claims say when an item was dispensed; D2's own-work basis), ORD-4 (0144; the step stays `dispensed`).
- 0101 (a dispensing holds the prescription until it commits); sections 21-24 and 0086 (order routes, their access windows and the route sync); Q123 A (the list's window and order).
- Q132 A (owner decision, 19 Nov 2026); coordinator decision 1 (20 Nov 2026).
- ORD-12 (refills, 0154, provisional): "after dispensing" means after the first fill. 0133's claim records the first fill only and refuses a second today (`not_claimed`), so ORD-12 replaces that claim function and keeps the first fill's time. Its refills column: a NOT NULL or defaulted refills column must be left out of the fingerprint; a nullable one needs nothing. ORD-12 adds `refills_allowed` as a nullable column, so the trigger function stays as it is. After any change, 0101's version check refuses the next refill; ORD-12 says what a refill after a change means. 0148 merges first, or is pinned again.
- ORD-11 (no notice for a change), MY-1 (unchanged).

### Target

Release B (lane D). Size **M**:
- one trigger on `ehr.prescriptions`, one table and one reader;
- the list, read and replay field in pharmacy-api, and the type and parser in `@hid/api-client`;
- tests: a database suite for 0148 (every label, both owner kinds, visibility equal to `pharmacy.work_items`', the undo order, and removal cases that each fail when one clause is taken out), 0133's suite's undo case with 0148 undone first, steps in `services/ehr-api/scripts/verify-own-facility-work-runtime.mjs` (an edit and then a hold after the dispensing show on the pharmacist's list, and a second dispensed item that did not change shows nothing; a hand-off item held before any dispensing is not flagged withdrawn; a hand-off item dispensed by a pharmacist without a consent grant and then cancelled shows `cancelled`; a change racing a dispensing is recorded once) and in `services/ehr-api/scripts/verify-order-routes-runtime.mjs` (the outside pharmacy sees `on_hold` with the ordering hospital's name, and an unchanged dispensed item of the same patient on the same list shows nothing; the same race through the route).

# Release C

## ID-8: Merge an unknown or duplicate record into the real one, with a 30-day undo (planned, Release C, needs a migration: yes)

Akos items:
- P0-4 ("merge it into the real record later, with audit"; P0-4c in the build plan)
- the duplicate risk from P0-1 (registration without a NIN)

Status: planned, not live.

**Corrections, ID-8b (owner, 1 December 2026: "link with Ola's condition"; Rahman's design note on #258).** A merge is a **link**, not a move. Where the text below says rows move, a manifest is kept, or undo moves rows back, read it as corrected here; docs/INTERFACE_CONTRACT.md sections ID-8a and ID-8b are what is built:
- **Nothing moves.** Every row stays on the source. Approve sets 0174's `identity.patient_merges` row to `merged` (a live link) and undo sets it to `undone`. There is no `identity.patient_merge_moves` table and no `identity.patients.merged_into_patient_id` column.
- **Reads follow the link:** the consent gate maps a live source to its kept record for `read_records` and `write_records` (the kept record's grants, break-glass and cover decide; a grant that names the source opens nothing; both records' deny directives apply), and the EHR, Lab and Pharmacy reads take `identity.patient_record_ids`. Identity's authorize refuses the source itself for every scope and purpose. Approve stays closed behind identity-api's `PATIENT_MERGE_APPROVE_ENABLED` (default off, 503 `MERGE_UNAVAILABLE`) until the reads of allergies, medicines, diagnoses, results, alerts and visits all follow the link, each pinned by a suite case (Ola's condition).
- **The chart says so:** the chart summary answers `mergedRecords: { included, count }` and each row `fromMergedRecord`; the patient lookup and the open-patient card answer `mergedRecords` too.
- **Refusals:** `MERGE_SOURCE_HAS_OPEN_ROUTED_ORDER` is dropped (nothing moves under another facility's work). New: `MERGE_CHAIN` (the source is the kept record of a live link), `MERGE_SOURCE_HELD` (a legal hold on the source), `MERGE_TARGET_DELETION_PENDING`, `MERGE_SOURCE_IN_CARE` (with `open`: what is still open on the source; nothing is closed automatically), and for undo `MERGE_NOT_MERGED` besides `MERGE_UNDO_EXPIRED`.
- **Undo** unlinks: the source is active again, its ended grants are not restored, and rows written or changed on the kept record since stay as they are (undo's report lists them for review). Any approver at the facility may undo, with a typed reason. Undo also revokes any grant, and expires any access request, made on the source in a race with approve; its answer counts them (`grantsClosed`, `requestsClosed`).
- **The counts** (`moves`) are the source's EHR rows in eight categories; lab results, dispensings and imported records are not counted.
- **Answers to the note's questions as built (the owner accepted Q1 and Q4 to Q9, and answered Q10 A):** the kept record's chart may correct the source's existing rows by five named state changes only: stop or hold a medicine, mark an allergy or a diagnosis entered in error, cancel an open lab request, end the source's visit (Q1); the patient's own portal shows no linked rows, only `records_merged_in` and `records_merge_undone` in the access log (Q3); approve refuses a source still in care and closes nothing (Q4); the source's pending access requests become `expired` (Q5); order routes do not follow the link (Q7); notices name the kept record, which is ORD-11's work, and until then keep the order's own patient; bills stay on the source (Q9); and (Q10 A, owner, 1 December 2026: "after approve, the facility's own lab and pharmacy keep working on their existing items for the merged record; no new items on it") the facility's own lab and pharmacy keep listing, resulting and correcting, and keep reversals and remaining refills, on the merged record's existing own items, under the deny directives of both records (a deny on the kept record stops that work too, as it hides the chart's reads); no new own item, claim or send is made on it as lab-api, pharmacy-api and ehr-api behave (a runtime that sets `app.merged_record_correction` itself is not held by the database: the setting is no privilege boundary).

The work is in two parts, as in the plan:
- **ID-8a:** merge requests and the review list.
- **ID-8b:** the merge itself and the 30-day undo. ID-8b ships in its own Release D if its rehearsal is not clean by the Release C cut-off.

Both need migrations, numbered at the cut-off. They add:
- `identity.patient_merges` (request, decision and status);
- ~~`identity.patient_merge_moves` (the manifest of moved rows)~~ not added (ID-8b links, see Corrections);
- ~~`identity.patients.merged_into_patient_id`~~ not added (the link is the `patient_merges` row);
- the definer functions behind the routes;
- two access-log actions.

Rules:
- Two different staff members: one asks and another approves. (owner decision Q127 A, 19 Nov 2026)
- A merge goes only **from** a record that is unknown (ID-7) or "NIN Not Verified", and that nobody signs in to: no login and no enrolment in progress. (owner decision Q127 A, 19 Nov 2026)
- The merge goes **into** an active, standard record (NIN Verified or not) on the same side of the seals. A record merged into is never changed: names, date of birth, NIN and Health ID all stay.
- The source must be this facility's own record: made at this desk (ID-2) or an unknown record made here (ID-7). So only the facility that made a record can merge it.
- An undo is possible for 30 days after the merge. After that the merge is final. (owner decision Q127 A, 19 Nov 2026)

### Routes

All routes need `X-Facility-Id` and the purpose `healthcare-operations`: POST routes send it in the body as `purpose: "healthcare-operations"`, GET routes as the header `X-Purpose-Of-Use: healthcare-operations`. Every write needs `Idempotency-Key`.

**1. `POST /api/v1/identity/patient-merges`**: ask for a merge.
- Permission `identity.registration.write`.

```json
{ "sourcePatientId": "uuid", "targetMatchRef": "psr_...",
  "reason": "Identified on 19 Nov; her own record found by full name and date of birth.",
  "purpose": "healthcare-operations" }
```

| Field | Type | Rule |
|---|---|---|
| `sourcePatientId` | UUID | this facility's own unknown or NIN Not Verified record, with no login |
| `targetMatchRef` | string | a matchRef from this member's own direct-care search (0132) in the last 10 minutes. It is resolved with lane B's `resolvePatientMatchRef` using purpose `direct-care`, the purpose of the search that issued it, whatever the merge request's own purpose (a matchRef resolves only for the same member, facility and purpose; Release A contract "matchRef"). A test pins this pairing. The target is never given as a Health ID or a bare id, so a merge can reach only records the member could find by search |
| `reason` | string | 8-500 characters |

Answer `201`:

```json
{ "mergeId": "uuid", "status": "requested", "version": 1, "requestedAt": "...",
  "source": { "patientId": "uuid", "fullName": "Unknown patient U-0007", "sex": "male", "dateOfBirth": "1991-07-01",
              "dateOfBirthEstimated": true, "healthIdLast4": "QX7P", "ninStatus": "not_verified", "recordKind": "unknown" },
  "target": { "fullName": "Musa Bello", "sex": "male", "dateOfBirth": "1990-03-14",
              "healthIdLast4": "AB12", "ninStatus": "verified", "recordKind": "standard" },
  "moves": { "visits": 2, "notes": 3, "vitals": 5, "diagnoses": 1, "prescriptions": 2,
             "labRequests": 1, "documents": 0, "allergies": 0 },
  "replayed": false }
```

- The target card is the search card the member already saw. It has no `patientId` and no clinical counts, because there is no consent for the target.
- `moves` counts the source's rows only.

**2. `GET /api/v1/identity/patient-merges?view=mine|facility&status=requested|merged|undone|refused|cancelled&limit=1..100&cursor=`**
- `mine` needs `identity.registration.write`. `facility` needs `identity.registration.approve`. This mirrors SX-10.
- Items have the shape of the answer above.

**3. `GET /api/v1/identity/patient-merges/:mergeId`**: one merge, with `undoUntil` once it is merged. Same permissions as the list (the member who asked, or an approver at this facility).

**4. `POST /api/v1/identity/patient-merges/:mergeId/approve`**: carry out the merge (ID-8b).
- Permission `identity.registration.approve`. The approver must not be the member who asked. (owner decision Q127 A, 19 Nov 2026)
- Body `{ "expectedVersion": 1, "purpose": "healthcare-operations" }`.
- Every rule is checked again with both records locked (in UUID order). The merge happens in one transaction.

**5. `POST /api/v1/identity/patient-merges/:mergeId/refuse`**: an approver refuses. Body `{ expectedVersion, reason (8-500), purpose }`.

**6. `POST /api/v1/identity/patient-merges/:mergeId/cancel`**: the member who asked withdraws the request before a decision. Body `{ expectedVersion, purpose }`.

**7. `POST /api/v1/identity/patient-merges/:mergeId/undo`**: an approver at this facility undoes the merge, until `undoUntil` (30 days after `mergedAt`). (owner decision Q127 A, 19 Nov 2026)
- Body `{ expectedVersion, reason (8-500), purpose }`.
- Answer: the merge with `status: "undone"`. (Corrected for ID-8b: nothing moves back; undo unlinks. Nothing clinical is reverted: the answer's `undoReport` lists, for a clinician to review, the corrections made through the link, the changes made then to the kept record's own rows, and the rows written on the kept record while it stood; see the interface contract's ID-8b route 7.)

What a merge does (ID-8b). **Superseded by the link (see Corrections above): the move, the manifest and the routed-order refusal below are not built.**

- **Rows that move:** every row that names the source patient in the clinical, order, lab, pharmacy, waiting-list and document tables moves to the target, and each moved row is recorded in the manifest.
  - ORD-11's order notices (`ehr.order_notices`, 0168) follow the owner's A/B choice for how a merge moves records (the clinical owner, #258 7192468568). The table's foreign key to `identity.patients` is how the check below finds it. Under B (link, don't rewrite) nothing more is needed: the notice list reads each order through the doctor's own session, so it follows whatever the merge helper does for orders. Under A they are on the "moved" list (owner decision Q127 A: notices follow the kept record): a notice moves with its order and is recorded in the manifest, so an undo moves it back; legal holds follow it. Either way the doctor sees it again once they have a basis on the target (the merge creates none).
- **The table list is checked:** the migration and a test both read pg_catalog. Every foreign key to `identity.patients(id)` must be on the "moved" list or the "kept" list, or the migration fails.
- **Rows that never move:** consent grants, access requests, break-glass grants, Access PINs, shares, audit rows, identifiers and the source's Health ID.
  - The source's active grants and open access requests are ended with the words "Record merged".
  - So nobody gains access to the target through the source. Each member still needs their own basis for the target: Access PIN, approval, 0131 own-facility, or break-glass.
- **Kept: "Discussed with the patient" (0180; the clinical owner's decision 3 on hid-system#258, 27 Nov 2026).** `lab.result_discussion_events` keeps its foreign key to `identity.patients` and is on the "kept" list: its marks and withdrawals never move. If a merge moves the patient's lab results, the patient chat's gate joins each mark to its result's patient, so a moved result's mark stops counting (the result is hidden until a clinician marks it again: the safe direction), and the clinician's list loses that result's discussion history until an undo moves the results back. Under the "B" choice for ID-8b nothing moves: while the link is live the kept record's doctor marks and withdraws the merged record's results by the kept record's id, each event stays on the result's own record and names the link, and the undo of the merge withdraws the marks made through it (0180's header, D-C; the live contract's section "0180.", "Joined patient records (0175)").
- **No own-facility basis on the target:** the merge creates none, and moved visits never count toward 0131's "visit here".
- **The source record:** its `status` becomes `merged` (already a value in the CHECK, `0002_auth_and_canonical_identity.sql:180`). 0132 search already leaves merged records out. A staff lookup of its Health ID gets the answer for any patient who is not active (contract "Q100 B": 404 `NOT_FOUND`, "Patient was not found or is not available"). That answer never points to the target.
- **Refusals:** ~~a source with an order sent to another facility that is still open (contract sections 21-24) is refused~~ dropped under the link: nothing moves, so the other facility's work never changes patient under it. Approve refuses a source still in care instead (`MERGE_SOURCE_IN_CARE`).
- **The target patient's access log:** when the target has a login, `GET /api/v1/identity/me/access-log` gains `records_merged_in` ("Records from <facility> were added to your Health ID") and, after an undo, `records_merge_undone`.

What an undo does (corrected for ID-8b: it unlinks. Only these hold: rows added to the target since stay there, the source is active again, and ended grants are not restored. Nothing moves back, and no manifest is kept. The answer counts only the grants and access requests undo ends that were made on the source in a race with approve, as `grantsClosed` and `requestsClosed`):
- It moves every manifest row back. It also moves back any row added after the merge that hangs off a moved row (for example a result on a moved lab request), found through the same foreign-key list.
- Other rows added to the target after the merge stay there. The answer counts them.
- The source becomes active again, as it was.
- Grants ended by the merge are not restored.
- After 30 days, the manifest is kept as audit evidence and is never deleted.

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED`, `PURPOSE_OF_USE_REQUIRED`, `IDEMPOTENCY_KEY_REQUIRED` | as ID-6 |
| 403 | `PERMISSION_DENIED` | "You do not have permission to do this." |
| 403 | `MERGE_SECOND_PERSON_REQUIRED` | "Another approver must approve this. You asked for this merge." (owner decision Q127 A, 19 Nov 2026) |
| 403 | `MERGE_SEARCH_FIRST` | "Search for the right record first, then ask to merge. A search result can be used for 10 minutes." (target matchRef not this member's, expired, emergency, or invalid; one answer for all) |
| 404 | `MERGE_NOT_FOUND` | "No merge request of this facility matches." |
| 404 | `PATIENT_NOT_FOUND` | "No such patient." (source not this facility's own or not active; Q100 B) |
| 409 | `MERGE_SOURCE_NOT_ALLOWED` | "Only an unknown or NIN Not Verified record that nobody signs in to can be merged into another." (owner decision Q127 A, 19 Nov 2026) |
| 409 | `MERGE_SAME_RECORD` | "These are the same record." |
| 409 | `MERGE_TARGET_NOT_ALLOWED` | "This record cannot receive a merge." (not active, unknown, or across the seals) |
| ~~409~~ | ~~`MERGE_SOURCE_HAS_OPEN_ROUTED_ORDER`~~ | dropped under the link (ID-8b); approve's new codes (`MERGE_CHAIN`, `MERGE_SOURCE_HELD`, `MERGE_TARGET_DELETION_PENDING`, `MERGE_SOURCE_IN_CARE`) and undo's `MERGE_NOT_MERGED` are in docs/INTERFACE_CONTRACT.md, section ID-8b |
| 409 | `MERGE_ALREADY_OPEN` | "There is already a merge request for this record." |
| 409 | `MERGE_ALREADY_DECIDED` | "This merge request has already been decided." |
| 409 | `MERGE_UNDO_EXPIRED` | "The 30 days to undo this merge have passed." (owner decision Q127 A, 19 Nov 2026) |
| 409 | `IDEMPOTENCY_KEY_REUSED` | as ID-6 |
| 412 | `VERSION_CONFLICT` | "Someone else changed this merge request. Reload it and try again." |
| 503 | `MERGE_UNAVAILABLE` | "Merging records is not available right now." (a database without the migration) |

Audit:
- Each route and each refusal writes one row: `identity.patient-merge.request`, `.approve`, `.refuse`, `.cancel`, `.undo`, `.read`, or `.list` plus `.list.shown` (one row per patient shown).
- `.read` is written for `GET .../patient-merges/:mergeId` on success and on refusal, naming both patient ids, the same way `.list.shown` does.
- Each row holds both patient ids, the counts and the outcome or refusal kind. The typed reason goes in the row's `reason`.
- No row holds a name, date of birth, phone or Health ID.

### Screen notes

**Release C:**
- Show "Ask to merge" on this facility's unknown or NIN Not Verified records that have no login. The flow:
  1. Search for the right record with strong keys (0132).
  2. Pick its card, which sends that card's `matchRef`.
  3. Type the reason.
  4. Show what will move (`moves`).
- Approvers get a "Merge requests" list (`view=facility`) showing both cards side by side, with the counts and Approve or Refuse.
- After a merge:
  - Say "Merged. Open the patient's own record with their Access PIN or an access request." The merge gives no access to the target.
  - Show "Undo merge" until `undoUntil`.
  - (ID-8b) On `MERGE_SOURCE_IN_CARE`, list what `open` names (waiting list, emergency department, appointments, lab work, pharmacy work, consultation draft) so the desk can finish them first.
  - (ID-8b) In the kept record's chart header, when `mergedRecords.included`, say "Includes records from a merged record", and mark each row with `fromMergedRecord`.
  - (ID-8b) On a merged record's row (`fromMergedRecord`, or a `patientId` that is not the chart's), offer only the five named corrections (Q1).
- Under ID-6's `NIN_ON_ANOTHER_RECORD` and ID-7's `sent_for_review`, link to "Ask to merge".

**Before this ships (Release B and earlier):**
- Show "Possible duplicate" where ID-2 or ID-7 says the record was sent for review, with no merge button and the line "Merging records is not available yet. Keep using this record; do not make another."
- Keep ID-2's rule that the desk never sees the other person's details.

### Depends on

- ID-2 / 0130, the source records and `?evidence=none` list.
- ID-4 / 0131: the source must be this facility's own, and the merge must never create an own-facility basis. ID-7's "created as unknown here" basis ends on merge.
- 0132: the matchRef (resolved with purpose `direct-care`) and the exclusion of merged records.
- ID-6.
- ID-7.
- EHR-C7 / 0135, 0133 and every clinical table (the foreign-key coverage check).
- The order-route sections 21-24.
- Owner decision Q127 A, 19 Nov 2026. Every line marked above follows it.

### Target

Release C, lane A. ID-8a is size M. ID-8b is size L, and it is the riskiest migration in the plan. It may move to a Release D of its own. Overall size: L.

## SX-6: Change password while signed in, and edit own profile (planned, Release C, needs a migration: yes)

Akos items:
- P1-8: "My profile (read and edit)" and "change password"

Status: planned, not live.

The owner's default "Changing the password signs out other devices" applies unless the owner objects. SX-5 (`GET /identity/me/staff-profile`) is the read and is live. When SX-6 is switched on, its `canChange.password` and `canChange.name` turn `true`.

### Routes

All routes are under `/api/v1`, with Origin and CSRF checks for cookie sessions.

| Method and path | Who may call | Permission |
|---|---|---|
| `POST /identity/me/password` | Any staff session, including a platform administrator. `X-Facility-ID` is optional, as in SX-5. | none: the caller's own account |
| `POST /identity/me/staff-profile` | The same callers. | none: the caller's own account |

**Change password**

Headers: `Idempotency-Key` (required, 16-128 URL-safe characters).

```json
{ "currentPassword": "…", "newPassword": "…" }
```

- `currentPassword`: 1-256 characters.
- `newPassword`: 12-256 characters, the same rule as a reset (`otp.dto.ts`) and as accepting an invitation. It must differ from the current password.

Answer `200`:

```json
{ "changed": true, "otherSignInsEnded": 2, "passwordChangedAt": "2026-11-20T09:00:00.000Z", "replayed": false }
```

What happens, in one transaction:
1. The current password is checked the way `staff-reauthentication.service.ts` checks it. A wrong password counts towards the sign-in lockout (five in 15 minutes lock sign-in for 15 minutes).
2. The new hash is stored and `password_changed_at` is set.
3. **Every other sign-in of the account is ended**, staff and patient kinds and every product site alike, with revocation reason `password_changed`.
4. The account token version is raised, and **the current sign-in is renewed in the same answer**: new cookies, as `POST /auth/refresh` gives. The person stays signed in on this device.

Afterwards:
- A single sign-on provider session from before the change opens nothing. Section 54 already refuses one older than `password_changed_at` (`stale_provider_sign_in`).
- The "Your Health ID password was updated" email is sent through notification-api's existing `password-updated` route (`notification-otp.client.ts:260`), keyed by the change's id. This is best-effort and never fails the change.
- A replay with the same key and body answers the same `200` with `replayed: true` and changes nothing.

**Edit own profile**

Body:

```json
{ "name": "Ada Fictional-Bello", "expectedVersion": 3 }
```

- `name` is the only field a person can change. It must be a person's full name of 2-80 letters, by the same rule as an invitee's name (`acceptableStaffPersonName`, `staff-invitation.dto.ts`).
- `expectedVersion` comes from SX-5's answer, which gains `profileVersion` (an integer).
- Email is not editable here: a change of email needs a code to the new address, which is later work.
- The licence and roles are not editable here: they are vouched for by the facility administrator or Health ID support (SX-4).
- At most 3 name changes in 24 hours.

Answer `200`: the SX-5 profile with the new `name` and `profileVersion`.

How the name is stored:
- It is written to `auth.accounts.display_name`. SX-5 reads `name` from there, and the staff names list (SX-9) and order screens read it too.
- Records already written keep the name they were written with.

**Database (provisional)**
- Two definer functions, `auth.change_own_password` and `auth.change_own_display_name`.
- A `profile_version` column on `auth.accounts`.
- Identity's runtime is not assumed to update these columns directly.

**Audit**
- `auth.password.change` records success, denied (wrong password), or failure. No password material is kept.
- `auth.staff-profile.update` records the previous and new name (this is staff data, not patient data).
- No patient is read by either route.

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | Check the highlighted fields. |
| 400 | `PASSWORD_TOO_SHORT` | Use at least 12 characters. |
| 400 | `PASSWORD_SAME_AS_CURRENT` | Choose a new password that is different from your current one. |
| 400 | `STAFF_NAME_INVALID` | Enter your full name: 2 to 80 letters, without digits or the words Health ID, HID, support, admin, administrator or ministry. |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | Please try again. |
| 401 | `AUTHENTICATION_REQUIRED` | Please sign in again. |
| 403 | `PATIENT_SCOPE_DENIED` | This is for staff accounts. |
| 403 | `STAFF_REAUTHENTICATION_FAILED` (today, `staff-reauthentication.service.ts`) | That password isn't right. |
| 409 | `PASSWORD_NOT_SET` | This account signs in with Google and has no password. Use "Forgot password" on the sign-in page to set one. |
| 409 | `VERSION_CONFLICT` (today) | This changed meanwhile; reload before retrying. |
| 409 | `IDEMPOTENCY_KEY_REUSED` | This request was already used for a different change. Please reload and try again. |
| 429 | `STAFF_REAUTHENTICATION_LOCKED` | Too many wrong passwords. Try again in 15 minutes. |
| 429 | `STAFF_NAME_CHANGE_LIMITED` | You have changed your name 3 times today. Try again tomorrow. |
| 503 | `DEPENDENCY_UNAVAILABLE` | Something went wrong on our side. Please try again. |

### Screen notes

**Change password** (shown when `canChange.password` is `true`)
- Fields: current password, then new password twice. The second entry is compared in the browser only.
- After `200`, say "Password changed. You have been signed out on your other devices." Then re-read `GET /auth/session`.
- If `signIn.hasPassword` is `false`, show "You sign in with Google" and a link to "Forgot password".

**My profile** (name editable when `canChange.name` is `true`)
- The name is the only edit box.
- Email, licence ("Licence number ending 4567") and roles are read-only, with "Ask your facility administrator to change this."

**Before this ships:** SX-5 answers `canChange: false`. Show the profile read-only and no password form. To change a password today, use "Forgot password" from the sign-in page.

### Depends on

- SX-5 (live read; gains `profileVersion`).
- Section 54 (stale provider sign-in rule).
- The owner's default on signing out other devices.
- No pending owner question.

### Target

Release C. Size M: the in-place session renewal and the sign-out of other devices need care and runtime checks. The name edit alone would be S.

## SX-7: Preferences and up to 12 home shortcuts (planned, Release C, needs a migration: yes)

Akos items:
- P1-8: language preference and notification preferences
- Home shortcuts (raised after the review; no id)

Status: planned, not live.

The owner's default "Staff language is English only for now" applies. SX-7 stores a `language` field, but its only value is `en` until P2-2 adds translations. Notification choices follow ORD-11 (owner decision Q128 A, 19 Nov 2026).

### Routes

All routes are under `/api/v1`, for any staff session. These are the caller's own settings, so no permission is needed.

| Method and path | Who may call | Permission |
|---|---|---|
| `GET /identity/me/preferences` | Any staff session. `X-Facility-ID` is optional. When it is sent, the answer includes that facility's shortcuts. | none |
| `POST /identity/me/preferences` | The same callers. Saves language and notices for the person. | none |
| `POST /identity/me/shortcuts` | A staff session at the `X-Facility-ID` facility. Saves that facility's shortcuts. | none beyond membership |

**Read answer**

```json
{ "version": 2, "language": "en", "languagesAvailable": ["en"],
  "notices": { "served": false, "labResultReady": true, "prescriptionDispensed": true,
               "criticalResult": true, "criticalResultCanChange": false },
  "shortcuts": { "facilityId": "uuid", "version": 5, "max": 12,
                 "items": [ { "module": "find-patient", "available": true },
                            { "module": "lab-queue", "available": false } ] } }
```

- `shortcuts` is `null` when no `X-Facility-ID` is sent.
- Defaults are given when nothing has been saved: `version` 0, English, every notice on, and no shortcuts.
- `languagesAvailable` stays `["en"]` until P2-2.

**Save preferences**

Headers: `Idempotency-Key`.

```json
{ "language": "en", "notices": { "labResultReady": true, "prescriptionDispensed": false }, "expectedVersion": 2 }
```

- The save replaces the whole record.
- `language` accepts only `en` for now.
- `criticalResult` cannot be sent: a critical result always notifies and must be marked Seen (owner decision Q128 A, 19 Nov 2026).
- `expectedVersion` is `0` for the first save.

**Save shortcuts**

Headers: `Idempotency-Key`.

```json
{ "items": [ { "module": "find-patient" }, { "module": "triage" } ], "expectedVersion": 5 }
```

- 0-12 items, kept in the order sent, with no repeats.
- `module` must be one of the keys of SX-1's `modules` map. The examples here are illustrative; SX-1's section fixes the list.
- A shortcut may name only a page, never a patient: no patient id, Health ID or matchRef is accepted or stored.
- A shortcut to a page the member's roles do not allow at this facility is refused when saved.
- If a role is removed later (SX-4), the saved shortcut is kept and answered with `available: false`.

Both saves answer `200` with the read answer above. A replay with the same key and body answers the same, with `replayed: true`.

**Database (provisional)**
- `identity.staff_preferences`: one row per account, holding the language, the notice choices and a version.
- `identity.staff_shortcuts`: one row per active membership, holding up to 12 module keys and a version. These rows are not read once the membership ends.
- Neither table holds patient data.

**Audit**
- `identity.staff-preferences.update` and `identity.staff-shortcuts.update`, with the new values. They contain no patient data.
- Each read writes one `identity.staff-preferences.read` row (success or refusal), as SX-5 does.

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | Check the highlighted fields. |
| 400 | `LANGUAGE_NOT_AVAILABLE` | Only English is available for now. |
| 400 | `SHORTCUTS_TOO_MANY` | You can keep up to 12 shortcuts. |
| 400 | `SHORTCUT_UNKNOWN` | One of these shortcuts is not a page Health ID knows. Reload and try again. |
| 400 | `SHORTCUT_DUPLICATE` | Each shortcut can appear only once. |
| 400 | `SHORTCUT_NOT_ALLOWED` | Your role here cannot open one of these pages. |
| 400 | `FACILITY_REQUIRED` | Choose where you are working first. (Shortcuts only.) |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | Please try again. |
| 403 | `PATIENT_SCOPE_DENIED` | This is for staff accounts. |
| 403 | `FACILITY_ACCESS_DENIED` | You are not working at this facility. |
| 409 | `VERSION_CONFLICT` | This changed meanwhile; reload before retrying. |
| 409 | `IDEMPOTENCY_KEY_REUSED` | This request was already used for a different change. Please reload and try again. |
| 503 | `PREFERENCES_UNAVAILABLE` | Your settings could not be loaded. Please try again. |

### Screen notes

**Account menu, under "Settings"**
- Language: hide it, or show "English" read-only, while `languagesAvailable` has one entry. Offer a choice only once P2-2 adds a second language. Always send `"language": "en"` on save.
- Notice switches appear only while `notices.served` is `true` (after ORD-11). "Critical results" is shown switched on, with "Always on for patient safety."

**Home**
- Show the facility's saved shortcuts in their saved order.
- Hide items with `available: false`.
- "Edit shortcuts" offers only pages the session's `modules` allows, and stops at 12.
- Save on "Done", not on every tap.
- On `503`, keep the tab's shortcuts and show "Your shortcuts could not be saved."

**Before this ships**
- Shortcuts stay only while the tab is open, as today. Nothing is saved on the device.
- No language or notice settings are shown.
- SX-5's `canChange.preferences` stays `false`.

### Depends on

- SX-1: the `modules` keys.
- SX-5: `canChange.preferences` turns `true`.
- SX-4: a removed role marks shortcuts unavailable.
- ORD-11 for the notice choices (owner decision Q128 A, 19 Nov 2026).
- P2-2 (translations) before any second language.

### Target

Release C. Size S.

## CHW-1: A community health worker role for Outreach (planned, Release C, needs a migration: yes)

Akos items:
- N-2: the role table's Outreach row
- His open question: "Is 'Outreach' meant for community health workers? If so, it needs its own role."

Status: planned, not live.

Owner decision Q130 A, 19 Nov 2026. A new Outreach-only role, for field health workers who register and screen people but never open the clinical record.

Owner's answers of 7 Dec 2026 ("CHW defaults yes + safeguards yes"; hid-system #258, the coordinator's comment 7484356710): items 1-5 of the 26 Nov design note (#258, comment 7192282694) stand as built, and the registration safeguards below apply. See "The owner's answers" below.

**What exists today**
- Outreach groups already have `outreach_volunteer` (0115). It holds `outreach.campaign.read`, `outreach.registration.read` and `outreach.registration.write`.
- 0115's fence lets that role be granted only at an outreach group's facility, and no clinical role there.
- So a hospital or clinic has no Outreach-only role. Its outreach work is done by roles that also carry clinical permissions. (After 0136, doctors no longer have any Outreach code.)

### The role (owner decision Q130 A, 19 Nov 2026)

**Code and name**
- `community_health_worker`, titled "Community health worker".

**Where it can be granted**
- Hospital and clinic facilities only.
- Outreach groups keep `outreach_volunteer`.
- 0115's fence is extended by one rule: this role is granted nowhere else, and it is never granted at an outreach group.

**Permissions**
- Exactly the volunteer's three: `outreach.campaign.read`, `outreach.registration.read` and `outreach.registration.write`.
- Nothing else. In particular it gets no `identity.*`, `ehr.*`, `lab.*`, `pharmacy.*`, `ocr.*`, `workforce.manage`, consent or break-glass code.

**Licence**
- None is asked, as for the front desk.
- No community health practitioner registration number is recorded (design note item 1, accepted by the owner on 7 Dec 2026).

**Sign-in**
- Admitted on `outreach.` only, under section 53's gate. The role holds no `ehr.encounter.write`, so it is not a hospital clinical role.
- Beside a clinical or front desk role (doctor, clinician, nurse, receptionist) in one membership, the membership is a hospital clinical one and is refused on `outreach.` (design note item 4, accepted by the owner).
- Beside a billing role (cashier, billing_officer) in one membership, the membership keeps the billing sites (`ehr.` and `migrate.` at a hospital or clinic) and adds `outreach.`: the outreach codes do not count as another job for the billing rule.
- The release adds a test pinning that a hospital membership holding only this role opens `outreach.` and is refused elsewhere with 403 `PRODUCT_NOT_AUTHORISED`.

**Home**
- SX-1's `modules` map gives this role the Outreach module only, and Home opens there.

### Routes

No new route. The role uses existing ones:

- See the campaigns at its facility (every one: `outreach_campaigns_read` needs only `outreach.campaign.read`), and the staff list of those it is a member of (section 40).
- Register people into those campaigns, or with no campaign at a hospital (section 8 "Outreach registration boundary", `POST /outreach/registration-cases`, with `Idempotency-Key`). Every registration needs a consent record, and a guardian's name for anyone under 18 (the owner's safeguards, below).
- Read and save a screening (section 48, `GET`/`PUT .../screening`).
- See the registrations of campaigns it belongs to, and the facility's registrations with no campaign (name, phone, age, notes; 0045 and 0121 row rules admit `campaign_id` null; campaigns are optional at a hospital; section 48.3). The owner, acting for the DPO, accepted this on 7 Dec 2026 (design note item 3).
- Campaign admins add it to a campaign; the screens offer `health_worker` or `enumerator`, and nothing stops `admin` (section 40).

**What it cannot do**
- It cannot create, open, close or manage a campaign. It has no `outreach.campaign.write`, the same rule 0115 gives volunteers ("a helper must not create campaigns").
- It cannot search for patients (0132), register at the desk (ID-2), check people in (EHR-C7), open a chart, request access, use an Access PIN, use emergency access, scan paper records, or see any lab or pharmacy work.
- It cannot link a registration to an existing patient (`link-existing`): that needs Identity's patient authorization, which this role does not have. The facility's front desk or a nurse does it.
- At a hospital, it cannot create a Health ID through Outreach (section 49), because that route refuses groups that are not outreach groups. Changing that is outside this package.
- Recording an export (section 48.x) stays as today: any `outreach.registration.read` holder may record one, so this role may, as volunteers may (design note item 2, accepted by the owner; closing it would close it to volunteers too).

**How it is given**
- An invitation (`POST /identity/staff-invitations`): the role list gains `community_health_worker`, with no licence fields.
- SX-4's add and remove. Not 0086's single "Change role" (`identity.change_facility_staff_role` is not changed).
- At governed facilities, Health ID support does it (owner decision Q129 A, 19 Nov 2026), on an existing membership only: support cannot create a new member there, so a new CHW-only person first needs another role (design note item 5, accepted by the owner).

**Database (provisional)**
- One `auth.roles` row and three `auth.role_permissions` rows.
- The 0115 fence change.
- `staff_invitable_roles` gains the role for hospital and clinic facilities.
- The SX-1 role-matrix fixture is updated in the same PR.
- `identity.staff_invitations`' two role checks are replaced (the role added, with no licence), and the six role functions that name the invitable roles (0086, 0139) are replaced so the role joins the front desk's unlicensed group. No existing member is changed.

### The owner's answers (7 Dec 2026)

The owner answered the design note's five questions with "CHW defaults yes". Each stands as built:

1. No registration number is recorded.
2. Export stays open to the role, as it is to volunteers.
3. At a hospital the role sees every campaign at its facility and the facility's registrations with no campaign. The owner, acting for the DPO, accepted this.
4. A clinical or front desk member who is also a community health worker is refused on `outreach.` (no gate change).
5. At a governed hospital, support adds the role to existing memberships only.

### Registration safeguards (owner, 7 Dec 2026: "safeguards yes")

outreach-api applies the outreach volunteer's consent checks to every registration (`POST /outreach/registration-cases`) made by a membership that holds `community_health_worker`, alone or beside other roles, however it was given (invited as the role, or added through SX-4's add or support's add):

- Holding the role means an active grant. The session's `roles` come from the membership's two role columns, which an add leaves alone, so a cashier or billing officer given the role keeps `roles: ["cashier"]`. Identity answers the grants in each facility's `grantedRoles` (present only when a grant holds a role that `roles` does not), and outreach-api counts the role when either list names it.

- A consent record (`consent`: text version, language, method) is required: 422 `OUTREACH_CONSENT_REQUIRED`.
- For anyone under 18, the parent's or guardian's name (`consent.guardianName`) is required: 422 `OUTREACH_CONSENT_GUARDIAN_REQUIRED`.
- Both are checked before anything is written. The consent row is written in the same transaction as the registration, and the database checks the guardian's name again (0115).
- Nothing else of an outreach group's rules applies: the campaign stays optional at a hospital, notes keep the hospital's limit, and the membership is not an outreach group's (the campaign governance answer says `not_outreach_group`; the group's refusal of a Health ID link does not apply, and Identity's patient authorization still decides).
- TypeScript only. No migration changes, and 0176's sha256 does not move. It needs this release's identity-api (`grantedRoles`), which ships with 0176 with the setting off.

### Errors

No new codes. These are the answers this role meets:

| HTTP | Code | Message |
|---|---|---|
| 400 | `STAFF_INVITATION_ROLE_NOT_ALLOWED` (today) | This facility cannot invite that role. (At a laboratory or a pharmacy; support's add at an outreach group.) |
| 403 | `PRODUCT_NOT_AUTHORISED` (today, section 53) | This account isn't set up for this Health ID product. (On `ehr.`, `lab.`, `pharmacy.` or `migrate.`.) |
| 403 | `PERMISSION_DENIED` (today) | Required permission is missing (route guard) / Staff management is not permitted. (Any non-Outreach route, including an invitation or SX-4 add at an outreach group: organisers and volunteers hold no `workforce.manage`.) |
| 403 | `OUTREACH_CAMPAIGN_ADMIN_REQUIRED` (today, section 40) | Only this campaign's admins can do this. |
| 404 | `OUTREACH_REGISTRATION_NOT_FOUND` (today, section 48) | This registration was not found. (Another campaign's registration.) |
| 422 | `OUTREACH_CONSENT_REQUIRED` (today, outreach groups) | Read the notice to the person and record how they agreed before registering them. (A registration with no consent record.) |
| 422 | `OUTREACH_CONSENT_GUARDIAN_REQUIRED` (today, outreach groups) | This person is under 18. Enter the name of the parent or guardian who agreed. |

### Screen notes

**Facility administrator**
- "Invite staff" and SX-4's "Add role" list "Community health worker" at hospitals and clinics, with no licence fields.

**The worker's own screens**
- On `outreach.`: campaigns they belong to, register, and screening.
- The registration form asks for the person's agreement every time, and for a guardian's name when the person is under 18, as the volunteer's form does.
- No "Create campaign", no export, no patient search, no chart links.
- If they open `ehr.`, show "Your account works on Health ID Outreach" and a link to `outreach.`.

**Before this ships**
- Do not show the role anywhere.
- Field workers at a hospital keep using the roles they have.
- Outreach groups keep using volunteers.

### Depends on

- Q130 A (owner decision, 19 Nov 2026), and Q129 A (owner decision, 19 Nov 2026) for adding it to existing staff.
- SX-1: `modules` and the role-matrix fixture.
- SX-4.
- 0136: doctors lose Outreach.
- Section 53's gate.

### Target

Release C. Size S: role rows, the fence change and the gate test. Treat it as M if section 53's gate needs code beyond the permission rule for a hospital membership with Outreach codes only.

## ORD-6: Several tests in one lab request (planned, after 0166's release, needs a migration: yes)

Akos items:
- N-7 (several tests per request; "send to this facility's lab" on create)

Status: planned, not live. Built on 0166 (hid-system#258, the clinical owner's design note 7214746190, after Rahman's review 7167493074): 0169 (booked as 0158; its number was given at integration in release order, release J, #258 7376330388), and the ehr-api, lab-api and `@hid/api-client` changes, behind ehr-api's `LAB_REQUEST_GROUPS_ENABLED` (off by default). The website part waits for an approved `staff/**` exception.

What exists today, so nothing here repeats it:
- One lab request holds one test (`ehr.lab_requests.test_code`, `0004:243`; the shared fields `LabRequestDetailsDto`, `clinical.dto.ts:601-631`, `CreateLabRequestDto`, `:634-644`, and 0166's name-only class `CreateLabRequestNameOnlyDto`, `:654-666`).
- Sending to this facility's lab on create already works: create with `status: "active"` and the answer carries `labWorkItem` and `labHandoff` (`lab-requests.service.ts` `create`). `status: "draft"` saves without sending. First activation needs no typed reason (Q105).
- Lab holds one requested test per work item. `lab.work_item_requested_tests` (`0018:56`) has an ordinal, but `lab.validate_work_item_child()` allows ordinal 1 only, and a requested test equal to its work item (`0073:58-62`). So each test of a group is its own Lab work item too.

Design: one form, several tests, saved together. Each test becomes its own lab request (as today), linked by a `requestGroupId`. This keeps every per-request rule unchanged: progress (ORD-3), order routes, cancelling or holding one test, released results per order, and the reason rules (FR-1, Q105).

### Routes

| Method | Path | Who | Permission |
|---|---|---|---|
| POST | `/api/v1/ehr/patients/:patientId/encounters/:encounterId/lab-request-groups` | anyone who may create a lab request today | `ehr.lab-request.write` |
| GET | `/api/v1/ehr/patients/:patientId/encounters/:encounterId/lab-requests?requestGroupId=<uuid>` | as today's list | `ehr.lab-request.read` |

Headers as the single create: `X-Facility-Id`, `X-Purpose-Of-Use`, and a required `Idempotency-Key` (16-128 URL-safe characters, `common/idempotency.ts`). One key covers the whole group. Patient and visit are UUIDs; no Health ID anywhere.

Whether groups are on: the catalogue status's `labRequestGroups` (`GET /api/v1/ehr/catalog/status`, ORD-7 above; the clinical owner's call, addendum 7223408785). The website offers the multi-test form only when it is `true`. The route's 503 below is a backstop that the browser never sees as such.

Request:

```json
{
  "status": "active",
  "priority": "routine",
  "clinicalInformation": "Fever for 3 days",
  "tests": [
    { "testCodeSystem": "LOINC", "testCode": "58410-2", "testDisplay": "Full blood count", "specimenTypeCode": "Blood (EDTA)" },
    { "testCodeSystem": "HID-LAB", "testCode": "MP-RDT", "testDisplay": "Malaria rapid diagnostic test", "priority": "urgent" }
  ]
}
```

| Field | Type and limits |
|---|---|
| `status` | `draft` or `active` (required). Applies to every test. |
| `priority` | `routine` (default), `urgent`, `asap`, `stat`. A test may override it. |
| `clinicalInformation` | optional, up to 4000 characters, copied to every test |
| `tests` | 1-20 entries. Each takes today's single-create test fields with today's limits (R-2): `testCodeSystem` 1-255, `testCode` 1-100, `testDisplay` 1-500, optional `specimenTypeCode` up to 100, optional `priority`. |

- Each test is checked as the single create checks it (0166). While `LAB_REQUEST_NAME_ONLY_ENABLED` is off, its code pair is required. While it is on, a test may leave out `testCodeSystem` and `testCode`, both or neither (`400 LAB_TEST_CODE_INCOMPLETE`, naming each such test as `tests.<n>`, from 0); such a test is saved, answered and sent to Lab with both codes null, as a single one is. A group may mix coded and name-only tests. Use the HID-LAB codes (Wave 0, R-2) for tests with no LOINC code. Once ORD-7 ships, a test may name a catalogue item instead; that shape is ORD-7's.
- A test that repeats another is refused as a likely double entry (`400 LAB_REQUEST_TEST_REPEATED`, naming each test that repeats an earlier one as `tests.<n>`, once the pair rule passes). Two tests repeat each other when they are the same test, by the same code system and code or by the same name, and their specimens are the same or either is missing. The code system, the code and `specimenTypeCode` (trimmed) are compared without case, so `LOINC` and `loinc`, `MCS` and `mcs`, and `Blood` and `BLOOD` are one; the name is compared without case or extra spaces. A missing or blank `specimenTypeCode` matches any specimen of the same test: a row with no specimen beside the same test with one is most likely the same sample entered twice. The check is pair by pair (at most 190 pairs for 20 tests). So two name-only tests with one name and one specimen are refused, and so is a blood culture on `Blood` beside the same code with no specimen. The clinical owner's calls (addendum 7223408785, and 27 Nov): one culture on blood and on urine goes in one Save; a second blood-culture set from another site, which has the same specimen, goes as its own request, with its site in that request's clinical information (screen notes).
- Any field not listed is refused, and `null` is refused, as on every EHR body (`400 VALIDATION_FAILED`; a field inside a test is named `tests.<n>.<field>`, and a test that is not an object `tests.<n>`, so the form can mark the row). That includes `requestGroupId`, in the group, in a test, in the single create and in a PATCH (`400 VALIDATION_FAILED`): ehr-api makes the group's id and never takes one from a client.

Answer `201`:

```json
{
  "requestGroupId": "uuid",
  "labRequests": [
    { "id": "uuid", "requestGroupId": "uuid", "testDisplay": "Full blood count", "status": "active",
      "rowVersion": 1, "labWorkItem": { "id": "uuid" }, "labHandoff": { "state": "accepted" } }
  ]
}
```

- Each `labRequests` entry is the single create's full answer, plus `requestGroupId`, in the order sent.
- All requests are written in one transaction: every one, or none.
- With `status: "active"`, each is sent to this facility's lab after the commit, in order, one at a time, with no group: Lab's validator copies the group from the EHR order (0169). Each `labHandoff` reports its own outcome: `accepted`, `already_accepted`, `failed` with a code, or `not_sent` with `LAB_PERMISSION_ABSENT` for a member without `lab.work-item.accept`, or with `ORDER_ROUTED` on a replay, for a test sent to another facility's lab since it was saved (as PATCH answers it).
- The sends end 25 s after the request reached ehr-api, inside nginx's 30 s, Lab's answer's body included (a Lab that sends its headers and then stalls is cut off too). A send cut off then is `failed` with 503 `LAB_SERVICE_UNAVAILABLE`, and a send not tried before then is `failed` with 503 `LAB_HANDOFF_NOT_TRIED`. "Send to lab" sends either safely.
- `@hid/api-client`'s `createLabRequestGroup` gives each attempt 30 s (`EHR_LAB_REQUEST_GROUP_TIMEOUT_MS`, per attempt). It tries twice, once more after a 502, 503 or 504 or no answer, with the same Idempotency-Key (safe: the second is a replay), so the call may take about 60 s in all.
- Unlike the single create, which answers 409 `LAB_HANDOFF_REFUSED` or 502 `LAB_HANDOFF_UNCONFIRMED`, a group never fails because of the lab. Every request is saved, and a failed send shows only in its `labHandoff`.
- A replay with the same key and body returns the same group as it is now, and sends every active test again, except one routed to another facility since; Lab replays the ones it already holds. It is answered whatever `LAB_REQUEST_GROUPS_ENABLED` says (the clinical owner's call, addendum 7223408785), so a retry never leads a clinician to order twice: while the setting is off only a new group is refused (503, below), and a replay writes no new group. A different body gets 409 `IDEMPOTENCY_KEY_REUSED` (`clinical.repository.ts:221`), whatever the setting says. The key is stored once for the whole call (`lab-request-group.create`) and once per test (`lab-request-group.test.1` to `.20`), so a key used on the single create never clashes with a group.
- Every lab request answer (list, read, create, update) gains `requestGroupId`: a UUID, or `null` for a single request. It is answered, and the list's `?requestGroupId=` works, whatever `LAB_REQUEST_GROUPS_ENABLED` says.
- This facility's own Lab work items (`GET /api/v1/lab/work-items`, by id, and the `accept-ehr-order` answer) gain `requestGroupId`, so the lab can show a group's tests together: `null` for a request ordered on its own. A work item from another facility's order route never carries one.
- Accessions, specimens and results stay per test. Taking one sample for the whole group (one accession) is not in this package.

Audit: today's `ehr.lab-request.create` row for each request, plus one `ehr.lab-request-group.create` row naming the patient and the group, with `{ labRequestIds, count, status, idempotentReplay }`. No test names are stored in that row. No group row is written when no group is (ORD-8 while `LAB_REQUEST_GROUPS_ENABLED` is off).

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | Names the field (for example, more than 20 tests): `tests.<n>.<field>` for a field inside a test, `tests.<n>` for a test that is not an object. |
| 400 | `LAB_REQUEST_TEST_REPEATED` | This test is already in the request for this specimen, or with no specimen. If it is for another specimen, choose the specimen on each. To order it again, save this request, then add it on its own. Names each test that repeats an earlier one, on the same specimen or with either specimen missing (`tests.<n>`), each with the same words. |
| 400 | `LAB_TEST_CODE_INCOMPLETE` | As the single create (0166, while `LAB_REQUEST_NAME_ONLY_ENABLED` is on): a test with one code only. Names each such test. |
| 400 | `IDEMPOTENCY_KEY_REQUIRED` | As today (`common/idempotency.ts:10`). |
| 403 | `PERMISSION_DENIED` | As today. |
| 403 | `CONSENT_REQUIRED` | As today: no access to this patient's records here. |
| 404 | `CLINICAL_RESOURCE_NOT_FOUND` | As today: the visit is not found. |
| 409 | `VISIT_ENTERED_IN_ERROR` | As today (EHR-C8a). |
| 409 | `IDEMPOTENCY_KEY_REUSED`, `REQUEST_IN_PROGRESS` | As today (`clinical.repository.ts:221`, `:224`). |
| 503 | `LAB_REQUEST_GROUPS_UNAVAILABLE` | Sent as "The service could not complete the request." (every 5xx detail is replaced by that text; the service's own words are "Several tests in one request are not available yet. Add each test on its own."). A new group while `LAB_REQUEST_GROUPS_ENABLED` is off: after the body and the Idempotency-Key (present, 16-128 URL-safe characters) are checked, when the caller holds no `lab-request-group.create` row for the key, and before the consent check. No lab request, group or key row is written (the usual `http-request` failure audit row is, as for any refusal), and Lab is not called. A same-key retry of a stored group is answered, not refused. A backstop only: through the public gateway the browser gets the gateway's own `503 UPSTREAM_UNAVAILABLE`, as for every ehr-api 502, 503 and 504 (`gateway/nginx.conf.template`), so the website reads the catalogue status's `labRequestGroups` instead. This code means switched off and nothing else, a deliberate 503 that the server-problem count (#396) leaves out: a database failure on this route is not translated to it (`clinical.repository.ts` passes an SQLSTATE it does not know on, answered 500 `INTERNAL_ERROR`, a server problem), so the route needs no separate store code (7489633661). |

### Screen notes

- **Before this ships:** let the clinician pick several tests. Send one `POST .../lab-requests` per test, each with its own Idempotency-Key and the same `status`. Show any test that failed by name ("Malaria RDT was not saved. Try again."). Keep the group only on the open page; the app stores nothing on the device. After a reload the tests show as separate requests. Treat a 409 or 502 handoff answer as "saved, not sent to lab", with "Send to lab" for that test.
- **After:** read `labRequestGroups` from `catalog/status` with the page. While it is `false` (or absent), keep the stopgap above. While it is `true`, one Save button. Show each test's own state from `labHandoff` and later from `ownProgress` (ORD-3): "Sent to lab", "Sample taken 09:30", "Results ready 11:05". Offer "Send to lab" (today's `POST .../lab-requests/:requestId/lab-work-item`) only on the tests whose send failed. Group rows by `requestGroupId` in the visit's order list, and let the clinician hold or cancel one test at a time.
- **A Save that got no answer, or a 503:** send it again with the same Idempotency-Key and body. The saved group comes back, even if the setting went off meanwhile; nothing is ordered twice. Never fall back to one test per request on the first 503 alone.
- **If the resend also gets 503:** the setting may have gone off since the page read the status. A page reads the status once, when it loads, and the browser may answer a reload from its cache for up to 60 s (`private, max-age=60`), so a page open at a switch-off still offers the group; while ehr-api restarts, some of its servers may have the setting on and some off. Re-read `catalog/status` past the browser cache (`cache: 'no-store'`):
  - **`labRequestGroups` now `false`:** re-read the visit's lab requests first, and show any of the tests already there with a `requestGroupId` as saved (a first Save still in progress on another server may have saved them). Then say "Several tests in one request are switched off. Add each test on its own." and open the stopgap above with the remaining tests filled in.
  - **still `true`:** treat it as an outage. Keep the form, and offer "Try again" with the same key and body.
- **The same test twice on one specimen, or twice where one has no specimen,** is refused (`LAB_REQUEST_TEST_REPEATED`, naming the row). Mark the row "This test is already in the request for this specimen, or with no specimen. If it is for another specimen, choose the specimen on each. To order it again, save this request, then add it on its own." A row with no specimen beside the same test with one is taken as the same sample entered twice: the clinician chooses the specimen on each, or removes the row. The same test on another specimen (a culture on blood and on urine) goes in the same Save. A second set on the same specimen, such as a second blood-culture set from another site, goes as its own request: Save the group first, then add the second set on its own, with its site in that request's `clinicalInformation` (for example "Blood culture, set 2: right arm"), so the lab can label the bottles (the clinical owner's call, 27 Nov). Ask for the site when the clinician adds the second set.
- The lab work list may group by `requestGroupId` under one patient card. Its default stays open work plus the last 90 days (Q123 A).

### Depends on

- ORD-3 (progress) and FR-1 and Q105 (no reason on a first activation): live contract sections.
- ORD-7 (Release B) for catalogue picks and name-only tests. Its national list is kept by Health ID's named clinical lead (owner decision Q124 A, 19 Nov 2026).
- 0166 (name-only tests), applied before 0169.
- Lab's `lab.validate_work_item` (0086's body, `0086:9352-9419`) copies `requestGroupId` from the EHR order into Lab's own work item (0169), refuses a different one (23514 `LAB_REQUEST_GROUP_MISMATCH`) and refuses any group on a routed one. lab-api sends none and takes none; it only reads the column.
- ORD-8 uses groups when it applies an order set's tests, through ehr-api's `createInTransaction` with its own part names. Option (b), the clinical owner's call: while `LAB_REQUEST_GROUPS_ENABLED` is off, `createInTransaction` writes a null group, so an order set's tests are saved as separate requests and ORD-8 writes no group audit row.
- ORD-8's duties (Rahman's review of #350; the interface contract's ORD-6 section): `createInTransaction` enforces none of the group route's body checks (1-20 tests, both codes or neither, name-only tests only while `LAB_REQUEST_NAME_ONLY_ENABLED` is on, the repeat rule), so ORD-8 applies them first, with `repeatedTests` rather than per-code or per-name unique indexes. Its whole-call digest covers every test: `createInTransaction`'s own refusal catches a key reused with more tests than the stored group, not with fewer. One call is one visit of one patient: only ehr-api keeps a group to one visit, and the database does not.

### Target

0169 in its own release after 0166's (never in 0165's release, and only with files of 0165-0169; 0166 and 0168 each go alone), then lab-api and ehr-api in either order with `LAB_REQUEST_GROUPS_ENABLED` off, then the setting on, then the website (lane D). Size **M**: one column on `ehr.lab_requests` and on `lab.work_items`, a guard that keeps the group and the validator's copy (0169), one ehr-api route and setting, and one Lab answer field.

## ORD-8: Order sets, favourites, and note and visit templates (planned, Release C, needs a migration: yes)

Akos items:
- P0-5 (order sets such as "Fever workup")
- P1-13 (visit templates per facility: fever, antenatal, follow-up)
- P1-12 (favourite diagnoses only; recent diagnoses are ORD-9)

Status: planned, not live.

Rule for the whole package: **applying a set or template creates drafts only.**
- It never activates an order, sends to a lab or pharmacy, or signs a note.
- The clinician checks each draft, then activates or signs it with today's routes. A first activation or signature needs no typed reason (FR-1, Q105).
- The allergy check runs at activation, as today (0117).

Order sets and templates belong to one facility. They hold no patient data. Favourites belong to one staff member at one facility.

### Routes

| Method | Path | Who | Permission |
|---|---|---|---|
| GET | `/api/v1/ehr/order-sets[?includeRetired=true]` | anyone who may order | `ehr.lab-request.write` or `ehr.prescription.write` |
| POST | `/api/v1/ehr/order-sets` | keepers of the facility's sets | `ehr.order-set.manage` (new) |
| PATCH | `/api/v1/ehr/order-sets/:orderSetId` | keepers | `ehr.order-set.manage` |
| POST | `/api/v1/ehr/patients/:patientId/encounters/:encounterId/order-sets/:orderSetId/apply` | the clinician ordering | `ehr.lab-request.write` for test items, `ehr.prescription.write` for medicine items |
| GET | `/api/v1/ehr/note-templates[?kind=note\|visit][&includeRetired=true]` | anyone who writes notes | `ehr.note.write` |
| POST | `/api/v1/ehr/note-templates` | keepers | `ehr.order-set.manage` |
| PATCH | `/api/v1/ehr/note-templates/:templateId` | keepers | `ehr.order-set.manage` |
| POST | `/api/v1/ehr/patients/:patientId/encounters/:encounterId/visit-templates/:templateId/apply` | the clinician | `ehr.note.write`, plus the order permissions for its order set |
| GET | `/api/v1/ehr/me/favourites` | the staff member | any of `ehr.lab-request.write`, `ehr.prescription.write`, `ehr.diagnosis.write` |
| POST | `/api/v1/ehr/me/favourites` (saves the whole list) | the staff member | as above |

- `ehr.order-set.manage` is recommended for doctors and clinicians, not lab staff. Lab staff hold `ehr.lab-request.write` (`0006`), which is why the write permission alone is not enough. This is part of the open point on who keeps a facility's order sets (no decision yet, to be decided before this section is built). The new rows go into the role-matrix fixture (SX-1).
- Every create and both apply routes take a required `Idempotency-Key`. Updates take `expectedRowVersion`.
- Patient routes need `X-Purpose-Of-Use: direct-care`.

Order set:

```json
{
  "orderSetId": "uuid", "name": "Fever workup", "description": "Adult fever, first visit",
  "status": "active", "rowVersion": 3, "updatedAt": "2026-11-19T10:00:00.000Z",
  "items": [
    { "itemId": "uuid", "kind": "lab_test", "testCodeSystem": "HID-LAB", "testCode": "MP-RDT",
      "testDisplay": "Malaria rapid diagnostic test", "specimenTypeCode": "Blood", "priority": "routine" },
    { "itemId": "uuid", "kind": "medicine", "medicationDisplay": "Paracetamol", "strength": "500 mg",
      "doseForm": "tablet", "doseQuantity": 1000, "doseUnit": "mg", "routeCode": "oral",
      "frequency": "Every 8 hours", "instructions": "After food", "durationValue": 3, "durationUnit": "day" }
  ]
}
```

| Field | Limits |
|---|---|
| `name` | 1-120 characters. Unique among the facility's active sets, ignoring case. |
| `description` | optional, up to 500 characters |
| `items` | 1-30 entries |
| `lab_test` item | today's lab request fields and limits (R-2). No `status` and no `clinicalInformation`: those belong to the patient. |
| `medicine` item | today's prescription fields and limits (R-3, plus the seven 0125 fields while that setting is on). No `status`, `startsOn`, `endsOn` or `allergyAcknowledgement`. |
| per facility | at most 200 active sets and 200 active templates |

- Items are checked against the same rules as the create routes when the set is saved, so applying a set never fails validation.
- `PATCH` body: `{ "expectedRowVersion": 3, "name"?, "description"?, "items"? (the whole list), "status"?: "active" | "retired" }`. A retired set is hidden from the default list and cannot be applied. Nothing is ever deleted.

Apply an order set. Body: `{ "expectedOrderSetVersion": 3, "itemIds"?: ["uuid"] }`. `itemIds` picks some items; leave it out for all.

Answer `201`:

```json
{ "requestGroupId": "uuid or null",
  "labRequests": [ { "...": "draft lab request, as the create answer" } ],
  "prescriptions": [ { "...": "draft prescription, as the create answer, with duplicateMedicines (ORD-10)" } ] }
```

- Everything is written in one transaction, all as `draft`. Tests are linked by one `requestGroupId` once ORD-6 is live; before that the value is `null`.
- If the clinician lacks the permission for any chosen item, nothing is written.

Note and visit templates:

```json
{ "templateId": "uuid", "kind": "note", "name": "Antenatal visit", "noteType": "progress",
  "title": "Antenatal visit", "content": "Gestational age:\nFundal height:\n...", "status": "active", "rowVersion": 1 }
```

```json
{ "templateId": "uuid", "kind": "visit", "name": "Fever, first visit", "encounterType": "ambulatory",
  "noteTemplateId": "uuid or null", "orderSetId": "uuid or null",
  "complaintWords": ["Fever", "Headache"], "status": "active", "rowVersion": 1 }
```

| Field | Limits |
|---|---|
| `name` | 1-120 characters, unique per kind among the facility's active templates |
| `noteType` | 1-80 characters; `title` 1-240 characters (today's note limits, `clinical.dto.ts:190-209`) |
| `content` | 1-20,000 characters |
| `encounterType` | optional, one of today's `EncounterType` values |
| `complaintWords` | at most 10 entries, each 1-60 characters |
| visit template | must name a `noteTemplateId` or an `orderSetId`, or both, from the same facility |

- A note template is read only. The screen puts its text into the note form. No apply route is needed.
- Applying a visit template uses an existing visit. It never creates or starts one (use EHR-C1 or EHR-C5 for that). Body: `{ "expectedTemplateVersion": 1 }`.
- Answer `201`: `{ "clinicalNote": draft note or null, "requestGroupId", "labRequests", "prescriptions" }`. The note is `status: "draft"` with the template's `noteType`, `title` and `content`.

Favourites:

```json
{ "items": [
  { "kind": "lab_test", "testCodeSystem": "LOINC", "testCode": "718-7", "testDisplay": "Haemoglobin" },
  { "kind": "medicine", "medicationDisplay": "Amoxicillin", "strength": "500 mg", "doseForm": "capsule" },
  { "kind": "diagnosis", "codeSystem": "ICD-11", "code": "1F4Z", "display": "Malaria, unspecified" },
  { "kind": "order_set", "orderSetId": "uuid" }
] }
```

- At most 50 items. A save replaces the whole list.
- Item fields use the create routes' limits (R-1 for diagnoses).
- Diagnosis favourites take ICD-11 picks from the search list, and ICD-10 codes typed in are still accepted (owner decision Q124 A, 19 Nov 2026).
- A favourite fills the form. It never saves an order by itself.

Audit:
- Changes to sets and templates: `ehr.order-set.create` and `ehr.order-set.update`, `ehr.note-template.create` and `ehr.note-template.update`. These name no patient.
- Each apply: one `ehr.order-set.apply` or `ehr.visit-template.apply` row naming the patient, with the created ids. Each created record also gets today's create row.
- Reading sets, templates and favourites shows no patient and adds no patient audit row.

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | Names the field and the item. |
| 400 | `ORDER_SET_EMPTY` | Add at least one test or medicine. |
| 400 | `TEMPLATE_NEEDS_CONTENT` | A visit template needs a note template, an order set, or both. |
| 400 | `FAVOURITES_TOO_MANY` | You can keep up to 50 favourites. Remove one first. |
| 403 | `PERMISSION_DENIED` | As today. |
| 403 | `ORDER_SET_ITEMS_NOT_ALLOWED` | Your role can't order some items in this set. Choose only the items you can order. (`errors[]` lists the item ids.) |
| 403 | `CONSENT_REQUIRED` | As today. |
| 404 | `ORDER_SET_NOT_FOUND`, `TEMPLATE_NOT_FOUND` | This order set (or template) is not available at this facility. |
| 404 | `CLINICAL_RESOURCE_NOT_FOUND` | As today: the visit is not found. |
| 409 | `ORDER_SET_NAME_TAKEN` | This facility already has an order set (or template) with this name. |
| 409 | `ORDER_SET_RETIRED` | This order set is no longer in use. Choose another. |
| 409 | `VISIT_ENTERED_IN_ERROR`, `IDEMPOTENCY_KEY_REUSED` | As today. |
| 412 | `ORDER_SET_CHANGED` | Someone changed this order set (or template). Reload it and try again. |
| 503 | `ORDER_SETS_UNAVAILABLE` | Order sets and templates are not available yet. |

### Screen notes

- **Before this ships:** keep the built-in pick lists (Wave 0, R-1 to R-3). Do not offer order sets, templates or favourites, or store them on the device. Show "Order sets and templates are not available yet" where they will go.
- **After:**
  - Show "Apply" with a tick list of the set's items, all ticked.
  - After applying, show the drafts under "Drafts to check", each with its own Activate button, and the allergy and same-medicine warnings as today. Never present an applied set as "ordered".
  - A note template fills the note form. Today it creates nothing. Once server-saved consultation drafts (EHR-C6) ship, the template text goes into that draft (owner decision Q126 A, 19 Nov 2026).
  - Warn keepers not to put patient details in a template.

### Depends on

- ORD-6 (one group for the tests), ORD-7 (number given at merge, catalogue picks; national list approved by Health ID's named clinical lead, owner decision Q124 A, 19 Nov 2026), ORD-9 (number given at merge, diagnosis search; ICD-11 list with ICD-10 still accepted, owner decision Q124 A, 19 Nov 2026).
- EHR-C6 (0141, owner decision Q126 A, 19 Nov 2026).
- FR-1 and Q105, 0117 (allergy check), ORD-10 (duplicate warnings).
- 0136 and SX-1 for the new permission row.
- Open point, to be decided before this section is built: who keeps a facility's sets and templates.

### Migration file name

ORD-8's migration file (its number is given when it ships; 0180, once booked for it, is "Discussed with the patient") must be named `<number>_order_sets_and_templates.sql`, and so must any other ORD-8 file that requires 0166. Only the number may change.

- Why: ORD-8 builds on 0166 (it may call `ehr.catalog_diagnosis_listed`, which 0166's undo drops), so 0166's undo must refuse while ORD-8's file is applied. 0166's undo finds that file by how its name ends, because 0166 ships and is signed before ORD-8's number exists, and its bytes cannot change after it is applied (the runner refuses a changed checksum). A file named any other way would let 0166's undo run under ORD-8.
- No other file may end `_order_sets_and_templates.sql` unless it requires 0166: 0166's undo refuses on it too.

### Target

Release C (lane C). Size **L**: three tables (sets, templates, favourites), ten routes, two apply paths over three record types, and a role-table row.

## ORD-11: Result and dispensed notices to the ordering doctor (planned, Release C, needs a migration: yes)

Akos items:
- P1-6 (new lab result, critical value, prescription dispensed; a results list with read and unread)

Status: planned, not live. Owner decision Q128 A, 19 Nov 2026: an in-app notice list first; critical results must be marked Seen. Q162 puts ORD-11 in Phase 1. Built from the clinical owner's design note on #258 (26 Nov 2026), after Rahman's review: migration 0168 (booked as 0159; numbered at integration in release order, #258 7376330388: after lane D's 0167 and below ORD-6's 0169, which replaces `lab.validate_work_item()`, which 0168 pins), the four ehr-api routes below and their `@hid/api-client` calls. lab-api and pharmacy-api do not change.

Today staff see only access requests as notifications (Akos P1-6). Lab writes a `LabResultReleased` outbox event when a result is released (`lab-executions.service.ts:167`), and Pharmacy writes `MedicationDispensed` for every fill (`pharmacy.service.ts:828`). Both reach only the patient, as generic text. A reversal, a corrected result and a withdrawn result reach nobody. Lab's README says there is no critical-result acknowledgement today (`services/lab-api/src/lab/README.md:38`).

Who gets a notice:
- The person who placed the order (its creator), at the ordering facility. The notice stores that account and facility when it is written:
  - own lab and pharmacy work: the work item's `requested_by` or `prescribed_by` and its ordering facility. That account is the order's creator: the lab work-item check has compared it since 0018, and the pharmacy one since 0100 (older pharmacy items were not checked; the count check before switch-on confirms none differs);
  - an order sent to another facility: the route's `orderer_account_id` (a copy of the order's creator) and its ordering facility.
- It is shown to a session of that account at that facility whose active membership holds the kind's read permission: `ehr.lab-request.read` for lab notices, `ehr.prescription.read` for dispensing notices. Seen records that membership.
- One person may hold several memberships at one facility. A sibling membership with the permission sees the same notices. That is the same person at the same facility, so it is allowed.
- Nobody else sees a notice: not colleagues, admins, the laboratory, the pharmacy or the patient.

When a notice is written:
- By five database triggers (0168), after each insert into `lab.result_releases`, `lab.result_invalidations`, `lab.order_route_result_reports`, `pharmacy.dispensings` and `pharmacy.dispensing_reversals`, in the same transaction as the event. Not by the services, because 0088 and 0090 write reversals, invalidations and route reports in SQL.
- Routed work is found through the route reports that 0086's return triggers write just before, so 0090's late corrections write notices too.
- A withdrawn result is told from what the ordering side is told: on a route, every `entered_in_error` route report, whoever writes it (0086's invalidation return, 0088 and 0090). Those two commands invalidate only each result's current version, and lab-api raises the current version as soon as a correction of a released result is entered, before it is checked or released; so with version 1 released and version 2 entered, the doctor is told from version 1's report (Rahman's review of 0168, 7230720975).
- One withdrawn result counts once on a route. 0088 and 0090 write a report for every version released on the route, so with version 1 and a correction, version 2, both released, one command writes two reports for one test. The doctor is told once, from the latest released version's report: a report is not counted when the latest version of its result released on the route before it already has another `entered_in_error` report (Rahman's re-check of 0168, 7246717864). A version released after a withdrawal and then withdrawn is told again.
- For the hospital's own work (no route), each invalidation counts: with version 1 released, invalidating version 2 (entered, never released) and then version 3 (entered after that) tells the doctor twice for one test. No service invalidates an own result today; this is a stated limit (Rahman's re-check of 0168, 7311454813).
- The notice's times are the database's: `createdAt` when the notice was written, `lastEventAt` when an event last changed it. An event's own time (a release's `occurredAt`, set by the workstation) is never used, so a workstation clock behind or ahead can neither bring a notice to the sweep early nor pin it to the top. The event's own time stays on the result or dispensing, which the result page shows.
- A notice never stops the event. One that cannot be written leaves a row in an owner-only gaps table and a warning, with no patient id; the count check before switch-on must find none.
- The owner can stop the triggers with a switch row in the database, without DDL.

So no notice is lost, and no event bus is needed. This works for the hospital's own lab and pharmacy and for order routes to other facilities.

| `kind` | When | Needs Seen |
|---|---|---|
| `lab_result_critical` | the released version's `abnormalFlag` is `critical_candidate` (`lab-api/src/lab/dto/execution.dto.ts:31`) | **yes** (owner decision Q128 A, 19 Nov 2026) |
| `lab_result_corrected` | a later version of a result that was already released is released | no |
| `lab_result_ready` | any other release | no |
| `lab_result_withdrawn` | a released version is withdrawn as entered in error: on a route, an `entered_in_error` route report (0086's return, 0088, 0090); for the hospital's own work, an invalidation of a result that has a released version (no service makes one today; the Lab runtime may). A result never released gets no notice | no |
| `prescription_dispensed` | the first fill is dispensed (refills, ORD-12, do not notify) | no |
| `dispensing_reversed` | a dispensing is reversed, a refill's too (owner item 2, pending) | no |

- Precedence for a release: critical, then corrected, then ready.
- Each order keeps at most one unread notice per kind, critical aside. A later event adds 1 to its count and moves its time and version, for example "3 results ready".
- A critical notice is never merged with another notice.
- `lab_result_withdrawn` is the clinical owner's call (a doctor who acted on a result later marked entered in error must be told). Rule 4 sends it to the owner to confirm, here and in SX-7.

### Routes

| Method | Path | Who | Permission |
|---|---|---|---|
| GET | `/api/v1/ehr/me/order-notices?state=unread\|all[&cursor=<nextCursor>][&limit=1-50]` | the recipient, at the session facility | `ehr.lab-request.read` or `ehr.prescription.read` |
| GET | `/api/v1/ehr/me/order-notices/summary` | the recipient | as above |
| POST | `/api/v1/ehr/me/order-notices/read` | the recipient | as above |
| POST | `/api/v1/ehr/me/order-notices/:noticeId/seen` | the recipient | as above |

- All routes take `X-Purpose-Of-Use: direct-care` and `X-Facility-ID`. Staff only. No Health ID appears in any path, body or answer. The only ids are UUIDs.
- Lab notices need `ehr.lab-request.read` and dispensing notices `ehr.prescription.read`, as MY-1. A member with neither is 403 `PERMISSION_DENIED`.
- The answers are not cached (`Cache-Control: no-store`).
- ehr-api serves them only while its setting `ORDER_NOTICES_ENABLED` is on. It is off by default; off, every route answers 503 `ORDER_NOTICES_UNAVAILABLE` and the sweep does not run. The database writes notices either way. Switch it on only after 0168 is applied and the count check has passed.

Notice:

```json
{
  "noticeId": "uuid", "kind": "lab_result_critical", "version": 1,
  "createdAt": "2026-11-19T10:42:00.000Z", "lastEventAt": "2026-11-19T10:42:00.000Z",
  "count": 1, "readAt": null, "needsSeen": true, "seenAt": null,
  "order": { "type": "lab_request", "id": "uuid", "routeId": null, "encounterId": "uuid", "display": "Potassium" },
  "patient": { "patientId": "uuid", "fullName": "Amaka Okafor", "sex": "female",
               "dateOfBirth": "1990-05-01", "healthIdLast4": "AA22" },
  "fromMergedRecord": false,
  "accessEnded": false,
  "message": "Critical result: Potassium. Open it and mark it Seen."
}
```

- `version` changes whenever the notice does (a merged event, read, Seen). Mark read sends it back.
- `createdAt` is when the notice was written and `lastEventAt` when an event last changed it, both by the database's clock, never an event's own time. A merged notice moves `lastEventAt`, and the list is sorted by it.
- `order.type` is `lab_request` or `prescription`. `order.display` is the test or medicine name.
- `order.routeId` is the order route for an order sent to another facility. "Open result" then opens the result returned through that route (sections 21-24). For the hospital's own work it is `null`, and the clinician opens the result with today's reads, for example `GET /api/v1/lab/ehr-orders/:sourceEhrOrderId/released-results`.
- `patient` is the waiting-list card shape (EHR-C7). The patient and the display come from the order, as the recipient may read it now. So after an ID-8b merge a notice shows the kept record, never the old one: 0175 names the kept record for an order of a record linked into it, and `fromMergedRecord` is `true` (show "From a merged record" beside the order). It is `false` for every other notice and while `accessEnded` is true. After an undo the order's own record is named again.
- Both are given only while the recipient may still read the patient's records here. That is checked on each read with the same consent check as other EHR reads, including own-facility access (0131). Consent rules are unchanged.
- Otherwise `patient`, `order.encounterId` and `order.display` are `null`, and `accessEnded` is `true`.
- No result value is ever in a notice.

`message`, by kind (with `count` above 1, the plural form):

| `kind` | While access lasts | When `accessEnded` is true |
|---|---|---|
| `lab_result_critical` | "Critical result: Potassium. Open it and mark it Seen." Once Seen: "Critical result: Potassium. Marked Seen." | "A result is ready for a patient whose access has ended. Ask the patient for access to see it, or call the laboratory." (Once Seen, without ", or call the laboratory".) |
| `lab_result_ready` | "Result ready: Potassium." / "3 results ready: Potassium." | "A result is ready for a patient whose access has ended. Ask the patient for access to see it." |
| `lab_result_corrected` | "Corrected result: Potassium." / "2 corrected results: Potassium." | "A corrected result is ready for a patient whose access has ended. Ask the patient for access to see it." |
| `lab_result_withdrawn` | "Result withdrawn: Potassium. It was entered in error." / "2 results withdrawn: Potassium. They were entered in error." | "A result was withdrawn for a patient whose access has ended. Ask the patient for access to see it." |
| `prescription_dispensed` | "Dispensed: Amoxicillin 500 mg." | "A prescription was dispensed for a patient whose access has ended. Ask the patient for access to see it." |
| `dispensing_reversed` | "Dispensing reversed: Amoxicillin 500 mg." / "2 dispensings reversed: Amoxicillin 500 mg." | "A dispensing was reversed for a patient whose access has ended. Ask the patient for access to see it." |

List answer: `{ "items": [notice], "nextCursor": "opaque string or null" }`.
- Critical notices not yet Seen are always on top, read or not. Then newest first.
- `state=unread` lists unread notices and critical notices not yet Seen. `state=all` lists every notice. `state` is required.
- `cursor` is `nextCursor` from the page before, sent back as it came, with the same `state`. It is opaque: it records where that page was cut (whether its last notice was a critical one not Seen, that notice's `lastEventAt` to the microsecond, and its id), as it was then. So the notice the page was cut at, marked Seen or merged with a new event since, does not make the next page skip or repeat the rest.
- **Limits of the cursor.** No cursor can hold a place in a list whose order changes, so two cases remain:
  - with `state=all`, a critical notice marked Seen after its page was shown drops below the critical notices, at its own `lastEventAt`, and a later page lists it again;
  - a notice further down that merges a new event moves above the place the page was cut, so the later pages of that pass never list it, though `summary` counts it.
- So the website keeps one entry per `noticeId` (a notice listed again replaces the one shown), and loads the list again from the start when `summary` changes.
- A cursor is accepted only in the form ehr-api writes it, for the member, facility and `state` it was made for (an unkeyed hash ties it to them; it is not a secret and gives no access). Any other is 400 `INVALID_CURSOR`; load the list from the start.
- `limit` defaults to 20.

Summary answer:

```json
{ "unread": 4, "criticalNotSeen": 1,
  "byKind": { "lab_result_critical": { "unread": 1, "criticalNotSeen": 1 },
              "lab_result_ready": { "unread": 3, "criticalNotSeen": 0 }, "...": "every kind, 0 when none" } }
```

- `unread` counts notices not yet read. `criticalNotSeen` counts critical notices not yet Seen, read or not.
- The counts have no cap. The summary names no patient and reads no order.
- Like the patient bell count (`patient-self.controller.ts:32`), it is not audited when it succeeds, because it is polled.

Mark read:
- Body `{ "notices": [{ "noticeId": "uuid", "version": 3 }] }`: 1-100 pairs, each notice once, `version` as the list showed it. Answer `{ "updated": n }`.
- Only a notice still at that version, and unread, is marked. One that changed since it was shown (a new event merged in, or read elsewhere) stays as it is and is not counted. That is not an error: show the list again.
- Pairs that are not the caller's are ignored and not counted.
- Mark read never needs access to the patient. It works while `accessEnded` is true.
- Reading does not clear `needsSeen`. A critical notice read but not Seen stays counted in `criticalNotSeen` and stays on top.

Mark Seen:
- Body `{}`; it is not read. Answer: the notice with `seenAt` set.
- A critical notice that was unread is marked read too (critical notices never merge). An ordinary notice stays as it was: an event may have merged into it since the list showed it, so only mark read, with the version, reads it.
- Only Seen needs access: the recipient must be able to read the patient's records now, because Seen means they saw the result. Otherwise 403 `CONSENT_REQUIRED`.
- Allowed on any notice. Required only for critical ones (owner decision Q128 A, 19 Nov 2026).
- Seen is final. It records the time, the account and the membership. Seen again changes nothing.

Keeping (proposed, owner item 3 with the DPO): a notice is kept 90 days after it is read, and a critical notice 90 days after it is Seen. An unread ordinary notice goes 90 days after its last event. A critical notice that is not Seen is never removed, also when its recipient has left the facility and nobody can see it any more. A notice under an unreleased legal hold on the patient, the recipient or the Seen account is kept. Gap rows are kept 90 days. All of these times are the database's. ehr-api sweeps every 10 minutes while `ORDER_NOTICES_ENABLED` is on; each run tests the holds of every notice past its time before it cuts the batch (about 11 microseconds a notice).

Audit:
- Each list read: one `ehr.order-notice.list` row (count, patient ids shown) plus one `ehr.order-notice.list.shown` row per patient shown, as EHR-C7 does.
- Each mark read: one `ehr.order-notice.read` row per patient of the notices it marked. Each Seen: `ehr.order-notice.seen`, naming the patient.
- The list, mark read and Seen also keep ehr-api's request row; the summary has one only when it fails.
- The sweep writes one `ehr.order-notice.expire` row per notice it removes.
- No test name, medicine or value goes in an audit row.

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | Names the field (for example, more than 100 pairs). |
| 400 | `INVALID_CURSOR` | Pagination cursor is invalid. Load the list from the start. |
| 400 | `BAD_REQUEST` | `:noticeId` in the Seen path is not a UUID (the house-wide UUID check on path ids). |
| 400 | `PURPOSE_OF_USE_REQUIRED` | As today (direct care only). |
| 403 | `PERMISSION_DENIED` | As today. |
| 403 | `CONSENT_REQUIRED` | Ask the patient for access to see this result first. (Seen only.) |
| 404 | `ORDER_NOTICE_NOT_FOUND` | This notice is not available. (Also for someone else's notice.) |
| 503 | `ORDER_NOTICES_UNAVAILABLE` | sent as "The service could not complete the request." `ORDER_NOTICES_ENABLED` is off, and only that: answered before any database call. A deliberate 503, which the server-problem count (`hid.server_problem`, #396) leaves out. |
| 503 | `ORDER_NOTICES_STORE_UNAVAILABLE` | sent as "The service could not complete the request." The setting is on and the database failed in a way the service does not recognise: a database without 0168, a missing grant, a statement timeout, a deadlock, a lost connection, or a definer that answers no row (as MY-1's `MY_ORDERS_UNAVAILABLE`). A server problem: the server-problem count (#396) counts it and pages (the coordinator's ask on hid-system#258, 7489633661). The definers' own refusals keep their codes above. |

Every 5xx detail is replaced by "The service could not complete the request.", so a screen reads the status and the code, never the words, and uses its own. Either 503 may be tried again.

### Screen notes

- **Before this ships:**
  - Keep the bell for access requests only.
  - On the doctor's Home, show "Notices about your orders are not available yet. Check each order's progress." Link to each visit's order rows, which already show `ownProgress` (ORD-3): "Results ready 11:05", "Dispensed 11:05".
  - When MY-1 (0143, Release B) ships, use "Ordered by me" for this.
- **How the website tells whether notices are served:** a 200 from `summary` or the list, or a 404 `ORDER_NOTICE_NOT_FOUND`, means served. A 404 with another code (an unknown route answers `NOT_FOUND`) means not served. 503 `ORDER_NOTICES_UNAVAILABLE` (the setting is off) or 503 `ORDER_NOTICES_STORE_UNAVAILABLE` (the database lacks 0168, or a database failure) means not available right now; the screen treats both alike. Keep asking (see the polling note below), and never remember "not served" from a 503: once notices have been shown, a 503 keeps the last list and the critical ones on screen and says they could not be refreshed.
- **While `summary` answers 503:** ask again slowly, once when the doctor signs in and then at most every 15 minutes, not once a minute. The summary writes an audit row only when it fails, so each 503 writes one failure row (`api.get./api/v1/ehr/me/order-notices/summary`); at once a minute that would be one row per signed-in doctor per minute until switch-on, which comes only after the count check. Go back to once a minute after the first 200.
- **After:**
  - Poll `summary` at most once a minute and put it on the bell: "4 new, 1 critical".
  - The results list puts critical notices first, in red, with "Open result" and then "Mark as Seen". Seen stays disabled until the result has been opened on the page.
  - Keep one entry per `noticeId` while paging, and load the list again from the start when `summary` changes (see the limits of the cursor).
  - Mark read sends the version the list showed.
  - Unread and read: bold and plain.
  - When `accessEnded` is true, show the message and "Ask for access". Show no name.
- **Not in this package (each would be a later package):** sending to phone or email (the in-app list comes first, owner decision Q128 A, 19 Nov 2026), handing a notice to a colleague, and raising an alarm when a critical result is not Seen. Until then, the laboratory's phone call stays the safety net for critical results.

### Depends on

- ORD-3, ORD-2 (0133), order routes (sections 21-24), EHR-C7 (card shape), 0131 (own-facility access), MY-1 (0143) and ORD-12 (0154: no refill notices).
- ID-8b (merge, owner decision Q127 A, 19 Nov 2026) must carry the notices table in its foreign-key coverage, so notices follow the kept record. (Corrected for ID-8b: a merge links and moves nothing, so there is no foreign-key coverage. Under Q9 notices name the kept record. In release J order 0168 applies first, and 0175 replaces 0168's list and Seen so the card names the kept record and marks `fromMergedRecord` (0175 L10, after Ola's review of #361, S2).)
- Q128 A (owner decision, 19 Nov 2026).

### Target

Release C (lane D); Phase 1 (Q162). Size **L**:
- five triggers in the database (0168) on Lab's releases, invalidations and route result reports and Pharmacy's dispensings and reversals, inside the event's own transaction;
- one ehr table with a per-read consent filter, a gaps table and a switch row;
- four routes;
- audit;
- a runtime check across Lab, Pharmacy and EHR.

## Q24 B: "Discussed with the patient" on sensitive and critical lab results (planned, after Release C, needs a migration: yes)

Akos items:
- none; owner question Q24 b (the clinician's "Discussed with the patient" mark, for the health website's results screen, health#366)

Status: planned, not live. Owner decisions Q24 (4 Nov 2026, "yes"), Q28 ("keep") and Q31 (TB stays visible); the clinical owner's design note on hid-system#258 (27 Nov 2026) and its addendum (1 Dec 2026). Migration 0180 (booked as 0179 until 28 December 2026), in one release with 0179 (the one-person lab check) after release 3 (0173-0176), release 4 (0177), then 0178; it follows ID-8b's 0175, whose consent gate it depends on (while two records are joined, the kept record's doctor lists, marks and withdraws the merged record's results too; 0180's header, D-C). The live contract's section "0180. "Discussed with the patient"" holds the full shapes, refusals and audit; this section is what the screen needs.

#426 (staging `0e506f02`) holds back every sensitive Lab result, a result whose own value text, unit, reference range or specimen names a sensitive test, and a result or request of a test with no code. The rules with 0180:
- the patient chat reads a Lab result from a finished visit only (a completed visit that is not an Imported paper records visit, a live request, a route not ended wrong-patient or entered-in-error);
- a sensitive test or a critical result (`critical_candidate`) reaches the patient chat only while a clinician's mark is active on its last released version; the answer then ends with "Talk to your doctor about what this result means.". A result #426 holds back (by its name, its own text or no code) is such a result: a mark releases it the same way, and nothing else does (the clinical owner's call of 8 Dec 2026, #258);
- a corrected result keeps its hold: when any released version was held, for any reason, the newest released one needs a mark of its own, even when it is itself neither sensitive nor critical (a version never released does not count; a released one entered in error since does);
- a mark changes only whether such a result is read, never which results are held back. Sensitive test requests, test requests with no code, diagnoses and medicines stay out, mark or not. The staff chat is unchanged;
- the patient's Lab page gates each result in the database, and is faster than before in every case measured (0180's header has the numbers: page 1 at 2,015 results 1.3 to 3.1 s). Should a page ever take longer than ehr-api's 10 s Lab call allows, or Lab be down, ehr-api treats Lab as unavailable. That fails safe (nothing is shown too early) but is more than "no Lab result": if any of the patient's last 10 exchanges of the past 30 days is bound to a Lab result, every chat question and the history view answer 503 `CHAT_HISTORY_SOURCE_UNAVAILABLE` until those exchanges age out, the patient clears the chat or Lab answers again; without such history, each turn waits up to 10 s on each Lab read and answers without Lab results. The screen should say so on that 503 (try again later, or clear the chat). An ehr-api change that hides Lab-bound exchanges while Lab is unavailable is a lane D follow-up.

### Routes

| Method | Path | Who | Permission |
|---|---|---|---|
| GET | `/api/v1/lab/patients/:patientId/result-discussions?cursor=&limit=` | staff with a direct-care read grant for the patient | `lab.result.released.read` |
| POST | `/api/v1/lab/patients/:patientId/results/:resultId/discussion` | doctors and clinicians with a direct-care write grant (never break-glass) | `lab.result.discuss` |
| POST | `/api/v1/lab/patients/:patientId/results/:resultId/discussion/withdrawal` | the same | `lab.result.discuss` |

All routes take `X-Purpose-Of-Use: direct-care`; the two POSTs take an `Idempotency-Key`. No Health ID appears in any path, body or answer.

- The list gives the patient's sensitive and critical results this facility can see, and corrected ones an earlier released version of which was held back, newest released first, each at its last released version, with `gate`, `finishedVisit`, `visibleToPatient` and the latest `discussion`.
- `gate` is `{ "sensitive": boolean, "critical": boolean, "earlierVersion": boolean }`. `earlierVersion`: a version released before this one was held back. Any of the three can be `true` on its own.
- The list comes a page at a time, as `GET /api/v1/lab/imports` pages:
  - `limit` is 1-100 (50 when omitted);
  - `cursor` is the previous page's `nextCursor`, an opaque id (the release the last row showed).
  A page reads at most 200 of the patient's results and returns the ones held back among them. A page can therefore be short, or empty, while `nextCursor` is set. Follow `nextCursor` until it is `null`.
  A correction or an entered-in-error report between two pages neither repeats a row nor skips one. A correction released while the clinician pages moves its result to the top: the next first page shows it.
- `discussion.actorKind` says who wrote the latest event. `staff`: a clinician, `byMembershipId` set. `system`: Health ID itself, which names no member; it is always a withdrawal with `reasonCode` `other`, and `bySystem` holds its words: "Withdrawn by Health ID: the two joined patient records were separated again" (the undo of a record merge) or "Withdrawn by the owner-signed undo of 0180".
- `fromMergedRecord` is `true` for a result on a record merged into this patient's (ID-8b); mark and withdraw it by this patient's id like the others. Its `visibleToPatient` is always `false`: the patient's own chat and portal read their own record only (Q3). So after a mark on one, never say that the patient's chat can use the result.
- `finishedVisit` is `true`, `false` or `null`. `null`: this facility performed the test and another facility ordered it, so the visit is not known here. It is not an unfinished visit. Once that order's route has ended as wrong patient or entered in error, it is `false` here too: the patient's chat never uses such a result.
- `visibleToPatient` is `true`, `false` or `null`. `null` only while a mark on this version is active and `finishedVisit` is `null`: the patient's chat may use the result, and it can't be checked here. With no active mark, after a withdrawal and for a merged record it is `false`. The ordering facility's list says `true` or `false` for the same result, except a result held by its specimen alone, which that list leaves out.
- `visibleToPatient` can be `true` while the laboratory has a correction that is not released yet: the patient then sees "The lab is correcting this result." in place of the value.
- A withdrawal always answers `visibleToPatient` `false`. That is about the version withdrawn only: a newer released version that is marked itself stays in the patient's chat until its own mark is withdrawn.
- The patient's own Activity shows no list, mark or withdrawal until migration 0186 (a later release). From then a list is a "viewed" entry, and a clinician's mark and withdrawal are the actions `result_discussed` and `result_discussion_withdrawn`, without the test or the reason (`INTERFACE_CONTRACT.md` section 59).
- Mark: body `{ "resultVersion": 2 }`. Withdraw: body `{ "resultVersion": 2, "reasonCode": "marked_in_error | not_yet_discussed | wrong_patient | other", "reason": "8-500 characters" }`. The reason is kept in Lab's record only and is never shown back.
- The reason is counted in characters (code points), as the database counts it. An emoji outside the Basic Multilingual Plane counts once; a character with a variation selector counts twice. It needs at least 8 once trimmed and at most 500 as sent.
- The types are `@hid/api-client`'s `LabResultDiscussionListQuery`, `LabResultDiscussionList`, `LabResultDiscussionRecorded` and `LabResultDiscussionWithdrawn`.

### Errors

The live contract's table. The screen needs these:

The words are given exactly as sent, with no added full stop where lab-api sends none.

| HTTP | Code | Detail | When |
|---|---|---|---|
| 400 | `VALIDATION_FAILED` | One or more request fields are invalid. | a body or list query outside the shapes (`errors` names the field), including a reason under 8 characters once trimmed or over 500 as sent |
| 400 | `RESULT_DISCUSSION_INVALID` | A reason of 8 to 500 characters is required | lab-api's own code-point count of the trimmed reason is out of range |
| 401 | `AUTHENTICATION_REQUIRED` | Valid Identity authentication is required by the Lab service | not signed in |
| 403 | `FACILITY_ACCESS_DENIED` | Identity did not authorize the actor at this facility | no membership at the facility named in `X-Facility-Id` |
| 403 | `PERMISSION_DENIED` | Required Lab permission is missing | only doctors and clinicians hold `lab.result.discuss`; before 0180 is applied nobody does, so every mark and withdrawal answers this |
| 403 | `PATIENT_ACCESS_DENIED` | Patient access is not authorized | no direct-care grant for the patient |
| 404 | `RESULT_NOT_FOUND` | The result was not found | not a result this facility can see (a formerly joined record's, once the merge is undone, included), or a withdrawal of a version that was never released |
| 409 | `RESULT_VERSION_CHANGED` | The result has a newer version; reload it | reload and ask again |
| 409 | `RESULT_NOT_RELEASED` | This version of the result is not released | a version newer than the last released (or reported) one |
| 409 | `RESULT_ENTERED_IN_ERROR` | This result was entered in error | the version, or a later one, was entered in error, also since a mark that is sent again; asked before the two answers on the version above: reload |
| 409 | `RESULT_NOT_DISCUSSED` | This result is not marked as discussed | nothing to withdraw |
| 409 | `RESULT_DISCUSSION_CHANGED` | The mark on this result was changed after this request; reload it | reload |
| 503 | `LAB_SERVICE_UNAVAILABLE` | The service could not complete the request. | the list before 0180 is applied (marks and withdrawals then answer 403 `PERMISSION_DENIED`), a list page that takes longer than 15 s (no history measured comes near it), or the Lab service failed |

### Screen notes

- **Before this ships:** no button. Sensitive results stay out of the patient chat as today.
- **After:**
  - Load the next page with `nextCursor` while it is set. An empty page with a `nextCursor` is not the end.
  - A 503 `LAB_SERVICE_UNAVAILABLE` from the list does not mean that nothing is held back. For a very long history every try can answer it, and then nothing can be marked from the screen for that patient.
  - On each result the list returns, show a "Mark as discussed with the patient" button until it is marked; once marked, show the state "Discussed with the patient" with the date, and a "Withdraw" button.
  - On `RESULT_DISCUSSION_CHANGED`, reload the list: the mark changed after the request (withdrawn, marked again, or replaced by a released correction).
  - On 503 `CHAT_HISTORY_SOURCE_UNAVAILABLE` in the patient's chat (Lab unavailable while recent exchanges cite Lab results), say that the chat is unavailable for now and can be cleared.
  - When `gate.earlierVersion` is true, say above the button, until this version is marked: "An earlier version of this result was held back. Mark this one only after you have discussed the correction." It stands with the sentence before every mark, not in its place. When it is the only one of the three that is true, show neither a "sensitive" nor a "critical" label: this version is ordinary.
  - Withdraw asks for the reason code and a reason of 8-500 characters. Count them as `[...text].length` does, not in UTF-16 units.
  - After every withdrawal, load the list again and show what it says of the result. A screen left open can withdraw an older version while a colleague has already marked the correction: the patient's chat then still has the correction, though the withdrawal answers `visibleToPatient` `false`. Never say from the withdrawal's answer alone that the patient's chat doesn't have the result.
  - Both confirmation texts before a mark start with "Mark this only after you have told the patient the result and what it means." With `finishedVisit` true, "The patient's chat can then use this result." may follow.
  - When `finishedVisit` is false, the list does not say why, and some of these visits never finish: a cancelled visit, one entered in error, an Imported paper records visit, a request cancelled or entered in error, a route that ended wrong patient or entered in error. So the screen never promises that the result will appear. These words, agreed on health#366, are true in every case:
    - before marking: "The patient's chat can use this result only if its consultation is finished. It never uses results from cancelled, imported or wrong-patient ones."
    - under a mark: "The patient's chat doesn't use this result. It uses results only from finished consultations, never from cancelled, imported or wrong-patient ones."
  - When `finishedVisit` is null (another facility ordered the test), none of the words for `true` or `false` above goes with it. A `null` is never shown as "the chat doesn't use this result". Approved words:
    - before the mark: "Mark this only after you have told the patient the result and what it means. The patient's chat may then use this result."
    - after the mark, when `visibleToPatient` is null: "The patient's chat may use this result. It can't be checked here, because another facility ordered the test."
  - When `fromMergedRecord` is true, say that the result is from the other record of this patient (as on the chart's other rows) and that the patient's chat does not use it, whatever `finishedVisit` says (`null` too). None of the sentences above that say the chat can use a result goes with it: before a mark, only "Mark this only after you have told the patient the result and what it means." stays.
  - A `system` withdrawal says "Mark withdrawn on (date) by Health ID, not by a clinician. Mark it again only if it was discussed with the patient." and no clinician's name; `bySystem` may stand beside it. The result is held back again from that moment, and only a clinician's new mark lets it through. Branch on `actorKind`, never on the text.
  - On `RESULT_VERSION_CHANGED`, reload the result and ask again: a new released version needs a new mark, also when it no longer looks sensitive or critical.
  - "Critical" is the flag the laboratory person picked; do not say that Health ID checked the value.
- The website's change is health#366 (after health#157); its "#177, migration 0107" and "0179" texts become 0180, and it reads `fromMergedRecord`.

### Depends on

- 0166 (#346, names only): a name-only test has no code, so its result is held back whatever its name (#426) until marked.
- 0165 (#347): its sensitive-test list, widened by #426, is the one the mark lets through; 0180 changes no list. It is in this tree since release J, so the two services read a test's code alike and "R.V.S." and other dotted initialisms are gated by name. `LAB_REQUEST_NAME_ONLY_ENABLED` stays off until the clinical owner's conditions on #258 are met.
- #426 (staging `0e506f02`): the result's own text and the no-code rule are parts of the gate. The list reads each result's text as the patient's gate does, at the version shown and at the ones released before it, so a result held back only by its own text is offered for a mark (the clinical owner's call 1 on the review of #404's merge with #426, 8 Dec 2026). That goes for a result another laboratory reported back through an order route too, by the text it reported back. One limit: a route does not report the specimen's type, so a routed result held back by its specimen alone (a dried blood spot), and each correction of it, is not in the ordering facility's list. The performing facility's list offers it only to a member with `lab.result.released.read` and an active direct-care `read_records` grant for the patient (route access alone does not open the list), so mostly it is offered to nobody. The doctor still sees it on the order's screen and can speak with the patient about it from there.
- Another limit: a route reports a version entered in error only if it reported that version released. When a routed result's correction is entered in error before it is released, the ordering facility is not told: its list and its marks still say "discussed" and `visibleToPatient` `true`, while the patient's chat no longer uses the result (the patient is shown nothing more). The performing facility answers 409 `RESULT_ENTERED_IN_ERROR`. No command does this today: a wrong-patient report, which voids an unreleased version too, reports every released version of the route in error itself. A later command that enters an unreleased version in error must report it back through the route.
- ID-8b: `lab.result_discussion_events` is on the "kept" list (ID-8 above).
- Owner questions still open: should nurses mark results (3); is a write grant needed to withdraw (4).

### Target

In one release with 0179, after release 3 (0173-0176), release 4 (0177), then 0178: 0179 and 0180, then lab-api, ehr-api and identity-api (0179's switch), which roll out side by side, then the website. Size **M**:
- one append-only table, a patient gate and three commands in the database;
- lab-api's patient query and three routes;
- ehr-api's policy and the lines across the conversation;
- audit.

# Release D

Release D holds the department first versions of the two-week sprint the owner approved on 25 Nov 2026: every department ships a first working version on Akos's blue design, anything that needs outside approval is built but switched off, every change gets an independent agent review and Rahman's final database check, and real patients use it only after the clinical lead's checklist and the owner's go-live.

This Release D is the roadmap's Phase 1 department release. It is not the separate release the ID-8 section mentions for ID-8b, which would take another name if it is needed.

Decisions in Release D sections are marked **(recommended option, not yet answered by the owner)**. The section is built with that option. The owner can still choose the other option; the PR that builds it says which lines change.

## APPT-1: Appointments, with check-in to the waiting list (planned, Release D, needs a migration: yes)

Department: Appointments, with Patient visits (the journey) folded in. Gap map item F1 (health `docs/HEALTH_ID_COMPLETE_FRONTEND_GAP_MAP.md:67`).

Status: backend built on `claude/sprint-appointments-backend` (as 0160 and 0161) and integrated after 0154 as 0155 and 0156 on `claude/release-h-appointments` (Backend release H, signed, merged as 3d1a6fe4 and live since 1 December 2026 at about 14:12 UTC, production release backend-46661973800-1-cac60b52ebcd5f52). The feature is switched off: ehr-api's and identity-api's APPOINTMENTS_ENABLED are off until the owner's go-live. The served contract is `docs/INTERFACE_CONTRACT.md` APPT-1. Three differences from this plan, each explained there: the settings write is `PATCH /ehr/appointment-settings` (ehr-api's CORS allows GET, POST and PATCH only); the generic email goes through 0156's own outbox drained by identity-api, not a producer `ehr` on the event pipeline (the worker's claim functions belong to the private command owner, which the migrator cannot replace); the database suites are in `services/ehr-api/test/database/` (appointments, appointment-notices, appointments-migrations), where ported suites live.

### What staff get

- **Front desk** books a patient into a clinic, with or without a named clinician, at a time in Lagos. The server refuses a booking that overlaps the same clinician's or the same patient's other booking.
- **Day list** per facility, clinic or clinician, with the filters booked, checked in, cancelled and no-show.
- **The design's four actions:** Reschedule (with a reason, clashes checked again), Cancel appointment (with a reason), Mark no-show (only after the start time) and Check in.
- **Check in** puts the patient on the waiting list (EHR-C7, 0135) in the same transaction. If the patient is already on today's list, that row is linked and the answer is `already_on_list`. Walk-ins still check in on the waiting list as today.
- **Printable call list** for a day: the booked patients, with this facility's recorded phone, so the desk can call to confirm.
- **The patient** sees "My appointments" in the portal (read only). They get an inbox notice when a booking is made, moved or cancelled, and a reminder the day before. Web push follows each inbox notice (0097), and an email goes out where the patient has a verified email.
- **SMS reminders** are built but switched off (control `appointment_sms_reminders_enabled`, seeded off). They wait for the SMS budget, the Termii sender ID and the DPO's notice.

Not in this release: patient self-booking, clinic-day capacity numbers, recurring clinics, deposits or booking fees, room or equipment booking, a staff notification inbox (gap F2), telemedicine sessions (they will be appointments with a mode, later).

### Decisions taken at the recommended option (not yet answered by the owner)

| Question | Built with | The other option |
|---|---|---|
| Q-APPT-1 Check-in | **A**: check-in from an appointment opens the waiting-list row in the same transaction | B: book and check in separately |
| Q-APPT-2 Booking model | **A**: timed bookings with a server clash check. The clinician is optional, so a patient can be booked to a clinic | B: clinic-day bookings with numbered places and no times (a follow-up if pilot facilities ask) |
| Q-APPT-3 Reminders | **A**: inbox, web push, email and the printable call list. SMS is built but switched off | B: SMS through Termii now (cost, sender ID, NDPA notice) |
| Q-APPT-4 Self-booking | **A**: staff book. The portal is read only | B: patients ask for a slot and staff confirm |
| Q-APPT-5 Who books | **A**: the design's grants, mapped onto the backend roles (table below) | B: front desk only |
| Q-APPT-6 Check-in basis (challenger correction, 25 Nov) | **A**: a booking gives a check-in-only basis on the appointment's own day. It is never an own-facility basis. A fresh search is always accepted too | B: every check-in from an appointment needs a fresh staff search, unless the patient is already this facility's own |
| Q-APPT-7 Phone on the call list | **A**: only the phone this facility recorded for the patient (0114, 0130, 0145 facility contacts) | B: also the patient's own sign-in phone, for this facility's own patients (0131), once the DPO agrees |

### How check-in works without a 10-minute search (Q-APPT-6)

The problem: 0135's `ehr.visit_queue_check_in` accepts only:
- a matchRef from this member's own staff search in the last 10 minutes (0132), or
- a patient who is already this facility's own (0131).

A patient booked days ahead from a search, who is not yet this facility's own, could not be checked in from the appointment.

**What is not done.** A booking never makes the patient this facility's own. 0131 is unchanged. No booking and no check-in opens the chart without a PIN or approval; Q101 already says a check-in is never such a basis. Changing 0131 would be an identity and consent change, which this section does not make.

**What is done.** The booking stores how the patient was found at booking (`booking_basis`: `search` or `own_facility`) and the facility that booked them. The appointment itself then becomes a narrow basis **for one check-in only**:

1. **Same facility only.** The check-in is at the facility that made the booking, by a member who holds both the appointment-writing and the waiting-list access (below).
2. **That day only.** The appointment's Lagos day is today, and its status is `booked`, or `no_show` marked today.
3. **Patient re-checked.** The patient is still active and not merged, and the facility's seal still allows them (as 0135 checks).
4. **Identity confirmed at the desk.** The body must carry `identityConfirmed: true`. The screen asks: "Confirm the patient's name and date of birth with them before checking them in." This is the same human check as after a search.
5. **No new access.** The waiting-list row gets `check_in_basis = 'appointment'`. Its card shows exactly what the appointment list already shows the same staff (name, sex, date of birth, last 4 characters of the Health ID). The chart still needs a PIN, approval or 0131.
6. **The handle is the appointment id, never a bare patient id.** An appointment exists only because a member found the patient by search or as this facility's own, so the 0135 rule "never a bare patient id" still holds.

A fresh search is always accepted as well. When the body carries a `matchRef`, the server resolves it (0132, direct care) and it must name the appointment's patient. That check-in then goes through 0135's own `ehr.visit_queue_check_in` with basis `search`. The screen offers "Search for the patient" when the server answers `APPOINTMENT_CHECK_IN_NEEDS_SEARCH`, for example after the patient's record was merged.

Rahman (identity) and the DPO review this basis before 0155 is signed. If they prefer option B, the one change is that check-in without a `matchRef` is refused unless the patient is this facility's own.

### Routes

All routes are under `/api/v1`. Staff routes need `X-Facility-Id` and `X-Purpose-Of-Use: direct-care`, as EHR-C7 does. Every write needs an `Idempotency-Key`; a replay with the same body answers the first answer with `"replayed": true`.

No Health ID or NIN appears in any path, query, body or answer. Patients are named by UUID, appointments by UUID, and new bookings by a search card's `matchRef`.

Until the owner's go-live, the service flag `APPOINTMENTS_ENABLED` (ehr-api and identity-api) is off in production. With the flag off, every route below answers 503 `APPOINTMENTS_NOT_AVAILABLE`. It is on in staging and at the sealed demo and QA facilities.

**The staff card** (every staff answer):

```json
{ "appointmentId": "uuid", "patientId": "uuid", "fullName": "Amaka Bookone", "sex": "female",
  "dateOfBirth": "1990-01-02", "healthIdLast4": "AA22", "chartBlocked": false,
  "departmentCode": "general_outpatient", "clinicId": "uuid", "clinicName": "Medical outpatients",
  "clinicianMembershipId": "uuid", "startsAt": "2026-12-03T09:00:00.000Z", "endsAt": "2026-12-03T09:30:00.000Z",
  "lengthMinutes": 30, "appointmentDay": "2026-12-03", "visitType": "follow_up", "reason": "Blood pressure review",
  "status": "booked", "bookingBasis": "search", "visitQueueEntryId": null, "bookedAt": "2026-11-26T10:00:00.000Z",
  "bookedByMembershipId": "uuid", "statusChangedAt": "2026-11-26T10:00:00.000Z", "reminderSentAt": null,
  "rowVersion": 1 }
```

- `status`: `booked`, `checked_in`, `cancelled` or `no_show`.
- `bookingBasis`: `search` or `own-facility` (as EHR-C7's `checkInBasis` spelling).
- `appointmentDay`: the Lagos calendar day of `startsAt`.
- `visitType`: `new_visit`, `follow_up`, `results_review`, `antenatal`, `procedure` or `other`.
- `reason`: optional, 0-200 characters. The screen hint says "A short booking reason, not a diagnosis (for example 'Blood pressure review')".
- `chartBlocked`: as EHR-C7 (an active deny directive covers this facility).
- Names of the clinician and the booker come from the staff names list (SX-9, `GET /identity/facility-staff-names`), as on the waiting list.

**1. `POST /ehr/appointments`**: book.

```json
{ "matchRef": "…", "departmentCode": "general_outpatient", "clinicId": "uuid", "clinicianMembershipId": "uuid",
  "startsAt": "2026-12-03T09:00:00.000Z", "lengthMinutes": 30, "visitType": "follow_up",
  "reason": "Blood pressure review" }
```

| Field | Rule |
|---|---|
| `matchRef` or `patientId` | exactly one. `matchRef`: from this member's own direct-care staff search in the last 10 minutes at this facility (0132). `patientId`: a patient who is already this facility's own (0131). Anything else gets 403 `APPOINTMENT_NEEDS_SEARCH`, the same answer for every reason (as `CHECK_IN_NEEDS_SEARCH`) |
| `departmentCode` | required, one of the facility profile's departments (section 43.6 codes) |
| `clinicId` | optional, an active clinic of this facility. Its department must match `departmentCode` |
| `clinicianMembershipId` | optional, an active member of this facility who holds `ehr.encounter.write` and `ehr.note.write` (nurse, clinician or doctor: 0135's assignee rule) |
| `startsAt` | required, ISO UTC, on a 5-minute boundary. No more than 15 minutes in the past, and no more than 366 days ahead |
| `lengthMinutes` | optional, 5-240 in steps of 5. Left out: the clinic's default, then the facility's default (30 unless changed) |
| `visitType` | required, from the list above |
| `reason` | optional, 0-200 characters, trimmed, with no control characters |

Answer `201 { "appointment": card, "replayed": false }`.

Clash rules, checked under advisory locks per (facility, clinician) and per (facility, patient), always taken in that order:
- The same clinician with a `booked` or `checked_in` appointment that overlaps `[startsAt, endsAt)` gets 409 `APPOINTMENT_CLINICIAN_CLASH`.
- The same patient with a `booked` appointment at this facility that overlaps gets 409 `APPOINTMENT_PATIENT_CLASH`.
- A clinic booking with no clinician has no clinician clash.

**2. `GET /ehr/appointments?day=YYYY-MM-DD[&clinicId=][&clinicianMembershipId=][&status=booked,checked_in,cancelled,no_show][&limit=1..200][&cursor=]`**: the day list.
- `day` is a Lagos day and is required. Sorted by `startsAt`, then booking time.
- Answer `{ "items": [card], "nextCursor": null }`.

**3. `GET /ehr/appointments/:appointmentId`**: one card plus `history`. Each history entry is `{ kind, at, byMembershipId, fromStartsAt, toStartsAt, fromClinicianMembershipId, toClinicianMembershipId, reason }`. `kind` is `booked`, `rescheduled`, `cancelled`, `no_show`, `no_show_undone` or `checked_in`.

**4. `GET /ehr/patients/:patientId/appointments`**: this facility's appointments for one patient (upcoming, plus the last 90 days), for the patient page.
- It answers only this facility's bookings, and an empty list for a patient with none. It reveals nothing beyond the day list.

**5. `POST /ehr/appointments/:appointmentId/reschedule`**: body `{ "expectedRowVersion": 1, "startsAt", "lengthMinutes"?, "clinicianMembershipId"? (null removes the clinician), "reason": "8-500 characters" }`.
- Only while `booked`. Clashes are checked again, excluding this appointment.
- The reminder is reset, and the patient gets `APPOINTMENT_RESCHEDULED`.

**6. `POST /ehr/appointments/:appointmentId/cancel`**: body `{ "expectedRowVersion", "reason": "8-500 characters" }`.
- Only while `booked`. Cancelled is final.
- The patient gets `APPOINTMENT_CANCELLED`.

**7. `POST /ehr/appointments/:appointmentId/no-show`**: body `{ "expectedRowVersion" }`.
- Only while `booked`, and only once `startsAt` has passed.
- No notice to the patient.

**8. `POST /ehr/appointments/:appointmentId/check-in`**: body `{ "expectedRowVersion", "identityConfirmed": true, "matchRef"? }` (see Q-APPT-6).
- Allowed from `booked`, or from `no_show` on the same Lagos day (the no-show is undone and recorded).
- Answer `200 { "outcome": "checked_in" | "already_on_list", "appointment": card, "entry": waiting-list card }`.
- The waiting-list card is EHR-C7's. Its `checkInBasis` gains a third value, `appointment`.

**9. Clinic list and default length** (facility setting): read by anyone with `ehr.appointment.read`, written by holders of `organization.manage` (hospital administrator, org_admin).
- `GET /ehr/appointment-clinics[?includeInactive=true]` answers `{ items: [{ clinicId, name, departmentCode, defaultLengthMinutes, active, rowVersion }] }`.
- `POST /ehr/appointment-clinics` takes `{ name (2-80, unique per facility ignoring case), departmentCode, defaultLengthMinutes? }`.
- `PATCH /ehr/appointment-clinics/:clinicId` takes `{ expectedRowVersion, name?, defaultLengthMinutes?, active? }`. A clinic is never deleted; making it inactive keeps its bookings.
- `GET /ehr/appointment-settings` and `PUT /ehr/appointment-settings` `{ expectedRowVersion, defaultLengthMinutes }`.

**10. `GET /ehr/appointments/bookable-staff`**: the membership ids this facility can book against (0135's assignee rule). Names come from SX-9.

**11. `GET /identity/appointment-call-list?day=YYYY-MM-DD[&clinicId=][&clinicianMembershipId=]`** (identity-api, because only Identity holds the contact key):
- Who: `ehr.appointment.write` at the session facility.
- Lists this facility's `booked` appointments that day.
- Answer `{ items: [{ appointmentId, startsAt, clinicName, clinicianMembershipId, fullName, healthIdLast4, phone, phoneSource }] }`. `phone` is E.164 or `null`. `phoneSource` is `facility_contact` or `null` (with Q-APPT-7 B, also `sign_in_phone`).
- No reason, visit type or date of birth is on the call list.

**12. `GET /ehr/me/appointments?when=upcoming|past[&limit=1..50][&cursor=]`**: patient session (Identity authorizes it, as `GET /ehr/me/records`).
- The signed-in patient's own appointments at every facility. `upcoming` is today (Lagos) onward, soonest first; `past` is newest first.
- Items: `{ appointmentId, facilityName, clinicName, departmentCode, clinicianName, startsAt, endsAt, lengthMinutes, visitType, reason, status }`.
- No staff ids and no booking basis. A shared or dependant record is not shown in this release.
- A staff session answers 403 `PATIENT_SESSION_REQUIRED`.

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | "Check the highlighted fields." (unknown field, length or time outside the rules, bad `visitType`) |
| 400 | `APPOINTMENT_NEEDS_ONE_PATIENT` | "Choose one patient: from a search result or from this facility's patients." |
| 400 | `APPOINTMENT_TIME_INVALID` | "Choose a time from now up to one year ahead, on a 5-minute step." |
| 400 | `APPOINTMENT_CLINICIAN_INVALID` | "Choose a nurse, clinician or doctor who works at this facility." |
| 400 | `APPOINTMENT_CLINIC_INVALID` | "Choose an open clinic of this facility in the same department." |
| 400 | `APPOINTMENT_IDENTITY_NOT_CONFIRMED` | "Confirm the patient's name and date of birth with them before checking them in." |
| 400 | `PURPOSE_OF_USE_REQUIRED`, `IDEMPOTENCY_KEY_REQUIRED` | as EHR-C7 and ID-6 |
| 403 | `APPOINTMENT_NOT_ALLOWED` | "Only the front desk, nurses, clinicians and doctors of this facility can see appointments." (writes: "Only the front desk, clinicians and doctors of this facility can book or change appointments.") |
| 403 | `APPOINTMENT_NEEDS_SEARCH` | "Search for the patient first, then book. A search result can be used for 10 minutes." |
| 403 | `APPOINTMENT_CHECK_IN_NEEDS_SEARCH` | "Search for the patient to check them in." (the booking can no longer be used, or the `matchRef` does not name this appointment's patient) |
| 403 | `PATIENT_SESSION_REQUIRED` | as today (route 12) |
| 404 | `APPOINTMENT_NOT_FOUND` | "No such appointment." (also another facility's appointment) |
| 409 | `APPOINTMENT_CLINICIAN_CLASH` | "This clinician already has an appointment at this time. Choose another time or clinician." |
| 409 | `APPOINTMENT_PATIENT_CLASH` | "This patient already has an appointment here at this time." |
| 409 | `APPOINTMENT_NOT_BOOKED` | "This appointment is no longer booked. Reload it to see what changed." |
| 409 | `APPOINTMENT_NO_SHOW_TOO_EARLY` | "You can mark a no-show only after the appointment time." |
| 409 | `APPOINTMENT_CHECK_IN_WRONG_DAY` | "This appointment is for another day. Check the patient in on that day, or reschedule it." |
| 409 | `IDEMPOTENCY_KEY_REUSED` | as ID-6 |
| 412 | `APPOINTMENT_VERSION_CONFLICT` | "Someone else changed this appointment. Reload it and try again." |
| 503 | `APPOINTMENTS_NOT_AVAILABLE` | "Appointments are not available yet." (flag off, or a database without 0155) |

Staff screens show the message and never the word "permission".

### Roles and access codes

Two new codes. Clinic and setting changes reuse `organization.manage`. Check-in also needs 0135's pair, `ehr.encounter.read` and `ehr.encounter.write`.

| Backend role | `ehr.appointment.read` | `ehr.appointment.write` | Design role it stands for |
|---|---|---|---|
| `receptionist` | yes | yes | Receptionist (view, create, edit, assign) |
| `doctor` | yes | yes | Doctor, Consultant, Medical Director (the last two do not exist in the backend) |
| `clinician` | yes | yes | Doctor's clinical grant, for follow-ups |
| `nurse` | yes | no | Nurse (view only). Nurses check walk-ins in on the waiting list as today |
| `admin`, `org_admin` | no | no | Hospital Admin and Owner: only the clinic list and default length, through `organization.manage` |
| `lab`, `pharmacist`, others | no | no | — |

### Database design

Two migrations, **0155 and 0156** (numbers are given at integration, in release order, after the files released before them: 0152-0153 ORD-9 and 0154 ORD-12; built as 0160 and 0161 and renumbered for Backend release H). The survey's 0150-0151 are withdrawn. Each needs the owner's verbatim signature, Rahman's final database check and an independent agent review.

Both files follow 0147, 0150 and 0151:
- the whole file is one `do` block, so nothing applies if any part raises;
- locks are taken first, NOWAIT, tried 50 times 100 ms apart. If this transaction already holds an earlier file's blocking locks, there is one try and no sleep. A busy refusal raises 55P03 beginning "0155: " (or "0156: ") and ending "run the release again at a quieter time";
- preconditions are catalog reads that raise 55000 and apply nothing: markers of every earlier file, and the md5 of each function body the file calls or replaces;
- running the file again on a database where it is applied raises "0155: already applied" and changes nothing; any half state raises "0155: the schema is not in the reviewed state";
- post-checks compare the role table and the pinned bodies afterwards;
- audit rows are written as the system actor;
- the file updates `runtime-grants.sql` and the declaration in `config/production-schema-compatibility.json` (which stays unsigned until the owner signs).

**0155 Appointments: bookings, clinics and check-in.**
- `ehr.appointment_settings` (one row per facility: `default_length_minutes` 5-240, default 30, row version).
- `ehr.appointment_clinics` (facility, name unique per facility ignoring case, `department_code` checked by `identity.facility_departments_valid`, optional default length, `active`, row version, who and when). Never deleted.
- `ehr.appointments`:
  - who and where: facility, organization, patient, `department_code`, optional clinic and clinician membership;
  - when: `starts_at`, `length_minutes`, `ends_at`, and `appointment_day` with a CHECK that it equals the Lagos day of `starts_at` (as 0135's `queue_day`);
  - what: `visit_type`, `reason` (0-200), `status`;
  - basis: `booking_basis` (`search` or `own_facility`), `visit_queue_entry_id` (non-null exactly when `checked_in`);
  - history fields: booked by and at, status changed by and at, `reminder_sent_at`, `row_version`.
  - Indexes: (facility, day, start); (facility, clinician, start) where booked or checked in; (patient, start); (facility, patient) where booked; and the reminder index (start) where booked and no reminder has been sent.
- `ehr.appointment_events`: one row per booking, change or check-in. It holds the kind, the from and to times and clinicians, the reason (8-500 for reschedule and cancel), the actor, the `Idempotency-Key` with the request's SHA-256 (unique per membership and key), and when. A trigger refuses any update or delete.
- All three tables have row-level security enabled and no policy or privilege for any runtime role. Only the functions read or write them, as their owner (0135's rule).
- `auth.permissions` gains `ehr.appointment.read` and `ehr.appointment.write`. `auth.role_permissions` gains seven rows (the table above). One audit row is written per row added (`auth.role-permission.add`, reason "APPT-1 Appointments (Release D, recommended Q-APPT-5 A)"). The post-check prints how many real (not sealed) staff gain each code.
- `ehr.visit_queue`: the `check_in_basis` CHECK becomes `('search', 'own_facility', 'appointment')`. Nothing else in 0135 changes. The waiting-list functions read the basis as text.
- SECURITY DEFINER functions with `search_path = pg_catalog, pg_temp`, owned like 0135's, EXECUTE for `hid_ehr_runtime` only:
  - `ehr.appointment_book`, `ehr.appointment_list`, `ehr.appointment_read`, `ehr.appointment_patient_list`;
  - `ehr.appointment_reschedule`, `ehr.appointment_cancel`, `ehr.appointment_mark_no_show`, `ehr.appointment_check_in`;
  - `ehr.appointment_bookable_staff`, `ehr.appointment_clinic_list`, `ehr.appointment_clinic_save`, `ehr.appointment_settings_read`, `ehr.appointment_settings_save`;
  - `ehr.appointment_cards`, which no role may execute.
- Each function checks the caller: active membership, the code, direct care, and the facility's seal. A sealed demo or QA facility books only its own sealed patients, as 0135 does.
- `ehr.appointment_check_in`:
  - With a `matchRef`, it calls 0135's `ehr.visit_queue_check_in` after checking that the ref names the appointment's patient.
  - Without one, it inserts the waiting-list row itself, with basis `appointment`, under 0135's own advisory lock key (`visit-queue:<facility>:<patient>`) and unique open-row index, and writes 0135's audit action `ehr.visit-queue.check-in` with `by: "appointment"`.
- Locks (expected; measured with `pg_locks` before commit and pinned when the file is written):
  - SHARE ROW EXCLUSIVE on `identity.patients`, `identity.facilities` and `identity.staff_facility_memberships` (foreign keys of new, empty tables);
  - ACCESS EXCLUSIVE on `ehr.visit_queue` (the CHECK swap; the table is small, so this takes milliseconds);
  - SHARE ROW EXCLUSIVE on `auth.role_permissions`, ROW EXCLUSIVE on `auth.permissions` and `audit.events`, ROW SHARE on `auth.roles`;
  - ACCESS SHARE on the consent directive tables (the card's `chartBlocked`).
- Old images on this schema: nothing calls the new functions. Today's ehr-api maps any basis other than `own_facility` to `search` (`visit-queue.service.ts:196`), so an appointment check-in shows as "search" until the new image ships. That is harmless; no access depends on it.

**0156 Appointments: patient view, notices, reminders and the call list.**
- An AFTER INSERT trigger on `ehr.appointment_events` (`booked`, `rescheduled`, `cancelled`) calls `notification.enqueue_patient_inbox_item` (0037) in the same transaction. The codes are `APPOINTMENT_BOOKED`, `APPOINTMENT_RESCHEDULED` and `APPOINTMENT_CANCELLED`, with `resourceType` `appointment`, the appointment id, and metadata `{ "facilityName", "startsAt" }` only. Web push follows by 0097's poll, with no new trigger.
- `ehr.appointment_send_reminders(batch)`, for the ehr runtime's system transaction:
  - It picks booked appointments that start within the next 24 hours, have had no reminder yet, and were booked at least 12 hours before their start.
  - It runs only between 07:00 and 21:00 Lagos.
  - It writes `APPOINTMENT_REMINDER`, sets `reminder_sent_at`, and writes one system audit row per appointment.
- Email: `ehr.appointment_outbox_events`, an immutable outbox with event `AppointmentChanged` (payload `{ "kind": "appointment" }` only).
  - `integration.outbox_envelopes` and the `integration.outbox_delivery_state` producer CHECK gain producer `ehr` (both md5-pinned before replacing).
  - event-dispatcher and notification-worker gain `ehr` and map `AppointmentChanged` to the existing generic `patient-update-v1` workflow. The email names no time, clinic or reason.
  - If Rahman prefers, this part moves to its own file and inbox and push ship first.
- SMS, built but off:
  - `ehr.appointment_sms_outbox` gets a row only when `platform.control_enabled('appointment_sms_reminders_enabled')` is true.
  - The control key is added, seeded **off**. The `control_settings` CHECK and `platform.control_enabled` carry all 11 existing keys plus this one (0086 rule; 0115 is the last file that set them, both md5-pinned).
  - identity-api's sender drains the outbox through Termii only when the key is on. The message is fixed: "Reminder: you have an appointment at {facility} on {day} at {time}." It carries no clinic or reason.
- `ehr.appointment_my_list(patient, when, limit, cursor)` serves route 12 (EXECUTE `hid_ehr_runtime`).
- `identity.appointment_call_list(day, clinic, clinician)` serves route 11 (EXECUTE `hid_identity_runtime`). It returns cards and this facility's newest unerased facility-contact phone ciphertext; Identity decrypts the phone.
- Locks (expected; pinned when written):
  - ACCESS EXCLUSIVE NOWAIT on `integration.outbox_envelopes` (a view), `integration.outbox_delivery_state` (the CHECK swap) and `platform.control_settings` (the CHECK swap and the seed row);
  - ROW EXCLUSIVE on `audit.events`;
  - nothing on `notification.inbox_items` at apply time.
- Old images: the old event-dispatcher would claim an `ehr` envelope through `integration.claim_outbox_events` and then fail it on its own contract check (`event-contracts.ts` has no `ehr` producer). The old notification-worker would also refuse an unknown producer.
  - So no `ehr` envelope may exist until the new dispatcher and worker run.
  - None can: only the new ehr-api books, and the release deploys the dispatcher and worker before it. The production flag also stays off until go-live.

### Audit

Every route writes its rows in the request's transaction, refusals included, as 0135 does.

- **Staff actions:** `ehr.appointment.book`, `.read`, `.reschedule`, `.cancel`, `.no-show`, `.check-in` (plus 0135's `ehr.visit-queue.check-in`), `.clinic.save` and `.settings.save`.
- **Staff lists:** `ehr.appointment.list` and `ehr.appointment.patient-list`, each with one `.shown` row per patient on every read.
- **Call list:** `identity.appointment-call-list.read` plus `.shown` per patient.
- **Patient reads:** `ehr.appointment.patient-read` (patient actor, portal).
- **System:** `ehr.appointment.reminder` (with the channels used) and `notification.appointment-sms.send`.
- Rows hold ids, the outcome or refusal kind, and the booking or check-in basis. **No row ever holds a name, date of birth, Health ID, phone, reason text or clinic name.**

### Notifications

| Code | When | Push | Email | SMS |
|---|---|---|---|---|
| `APPOINTMENT_BOOKED` | booking | yes (tickle) | yes, generic | no |
| `APPOINTMENT_RESCHEDULED` | reschedule | yes | yes, generic | no |
| `APPOINTMENT_CANCELLED` | cancel | yes | yes, generic | no |
| `APPOINTMENT_REMINDER` | about a day before, 07:00-21:00 Lagos | yes | yes, generic | only when the control is on (off) |

- No notice for check-in or no-show.
- No staff notices: there is no staff inbox yet (gap F2).
- A patient with no account (for example an unknown record, ID-7) gets nothing, as 0037 already does.

### Website screens (Lekan; mapped to Akos's existing sample screens)

| Akos sample (health `apps/patient-web/src/ehr-blue/`) | Live screen | Calls |
|---|---|---|
| `clinical/sample/SampleList.tsx` with `definitions.ts:104-117` (Appointments list) | Appointments day list: day picker, clinic and clinician filters, the four statuses | routes 2, 9, 10, SX-9 |
| `clinical/sample/SampleCreate.tsx` (fields: Appointment time, Clinician, Department, Reason) | New appointment: patient from a search card (`matchRef`) or this facility's patient, then Department, Clinic, Clinician, Appointment time (Lagos), Length, Visit type and Reason | 0132 search, routes 1, 9, 10 |
| `clinical/sample/SampleDetail.tsx` (actions Reschedule, Check in, Cancel appointment, Mark no-show: `catalog.ts:99-120`) | Appointment detail with the same four buttons and history. Check in asks to confirm name and date of birth, and offers "Search for the patient" on `APPOINTMENT_CHECK_IN_NEEDS_SEARCH` | routes 3, 5-8 |
| `store.ts:277-345` (`checkBooking`: 30-minute clash text) | The server's clash answer replaces it. Show `APPOINTMENT_CLINICIAN_CLASH`'s message | route 1, 5 |
| Patient visits sample (journey) | Folded into the live waiting list (`departments/waiting/page.tsx`). It shows "Booked appointment" for `checkInBasis: "appointment"` | EHR-C7 |
| `clinical/patients/PatientPage.tsx:322` (appointment step, demo only) | "Appointments" card on the patient page, live everywhere | route 4 |
| `departments/registration/RegistrationRecord.tsx:30` ("Open appointments") | Opens New appointment for that patient (`patientId`, own facility) | route 1 |
| `frame/pages.ts:80`, `clinical/pages.ts:25`, `frame/BlueFrame.tsx:48`, `home/BlueHome.tsx:30,45`, `home/RoleDashboard.tsx:22-61`, `home/dashboardCards.tsx:201` | Navigation status `sample` becomes live. Front desk group, dashboard shortcuts and the empty-state text are unchanged | — |
| `frame/sampleAccess.ts:15,48,51`, `onboarding/roleTemplates.ts:14,43,46` | Live grants from the role table above | — |
| (new) | Printable call list: print style, Lagos dates, footer "Contains patient phone numbers. Keep it at the desk and shred it after use." | route 11 |
| (new, facility settings) | Appointment clinics and default length | route 9 |
| (new) portal `apps/patient-web/src/routes/MyAppointments.tsx` and `notificationTitles.ts` | "My appointments" (Upcoming and Past, read only), plus inbox titles for the four codes | route 12 |

Rules for the screens:
- Show times in Lagos whatever the device's zone (P2-4 helper). Show "NIN Verified" / "NIN Not Verified" where a patient card shows NIN status.
- Never put a Health ID in a URL. The `packages/contracts/src/registry.ts` entries go from `proposed` to `served` only when this ships.
- The waiting-list registry entries (`ehr.visitQueue`, `ehr.visitQueueCheckIn`, `ehr.visitQueueEntry`, lines 978-985) must be switched to served first.
- **Before this ships:** keep the sample banner and send nothing.

### Tests

- **Database** (throwaway local PostgreSQL, fictional patients only):
  - `services/ehr-api/test/database/appointments.integration.sql`, `appointment-notices.integration.sql` and `appointments-migrations.integration.sql`;
  - clash under two parallel bookings (exactly one wins);
  - check-in racing 0135's check-in for the same patient (one open row);
  - every refusal and its audit row; no name, Health ID, phone or reason in any audit row;
  - sealed demo and QA isolation;
  - check-in on the wrong day; the no-show undo;
  - `matchRef` naming another patient;
  - a merged or inactive patient answering `APPOINTMENT_CHECK_IN_NEEDS_SEARCH`.
- **Migration:**
  - each file with a lock held by another session gives the "0155: … busy" refusal and nothing applied;
  - a second run gives "already applied" and nothing changes;
  - a half state is refused;
  - post-checks pass; a changed pinned body is refused.
- **Release C's live verifiers:** `scripts/tuf-staging-migration-rehearsal.mjs` with `HID_REHEARSAL_LIVE_TREE` set to the live commit and `HID_REHEARSAL_LIVE_POINTS` set to the two files' final numbers. All twelve live runtime verifiers must pass after each file (the five ehr-api and seven identity-api `verify-*-runtime.mjs` the live rehearsal runs).
- **New runtime verifier:** `services/ehr-api/scripts/verify-appointments-runtime.mjs` (book, clash, reschedule, cancel, no-show, check-in by both bases, portal list, call list as identity runtime), added to the rehearsal.
- **Services:** controller and service unit specs; the dispatcher and worker contract specs for producer `ehr`; the reminder sweep's quiet hours.
- **Website:** list, new, detail, call list and portal tests with the device zone set away from Lagos; no Health ID in any URL; no "permission" in staff text.

### Depends on

- EHR-C7 / 0135 (waiting list), 0131 (own facility), 0132 (search `matchRef`), SX-9 (names), 0037 (inbox), 0097 (web push), 0114 (department codes, facility contacts).
- ID-8 (Release C): a merge must move or cancel the source record's booked appointments. Until then, check-in after a merge answers `APPOINTMENT_CHECK_IN_NEEDS_SEARCH`. (Corrected for ID-8b: approve refuses a source with an appointment its check-in could still take (booked for today's Lagos date or later, or marked no-show today), `MERGE_SOURCE_IN_CARE` with `appointments`, and moves or cancels nothing.)
- Not blocking: point-of-care billing (deposits later), Telemedicine and Referrals (later bookings).

### Clinical lead checklist (before real patients)

- The visit-type list, and whether a free-text booking reason visible to the front desk is acceptable (the front desk reads no notes or diagnoses, Q112 A).
- The 30-minute default length, and the no-show rule (only after the start time).
- That check-in sets nothing clinical: triage stays on the waiting list as today.

### DPO items

- **Q-APPT-6:** the appointment as a check-in-only basis (no chart access). Reviewed with Rahman before 0155 is signed.
- **Q-APPT-7 and the call list:** a printed list with patient phones (the footer, keeping it at the desk, shredding). Option B (sign-in phone) only with the DPO's agreement.
- **Clinic names can reveal a condition.** They appear only on staff screens and the patient's own portal page, never in inbox metadata, push, email, SMS or audit.
- **Retention:** appointments and their history are part of the record. Cancelled ones are kept, never deleted.
- **Before SMS is switched on:** the NDPA notice and lawful basis for reminders to the patient's phone, plus the owner's SMS budget and the Termii sender ID.

### Target

Release D, Phase 1 sprint (from 25 Nov 2026). Size **L**.
- Backend: 0155 and 0156, ehr-api routes and sweep, identity-api call list and SMS sender (off), dispatcher and worker producer `ehr`.
- Website: Lekan.
- Review: Rahman (database, identity and security, release cut), an independent agent review per change, and the owner's verbatim signature on each migration.
- Go-live: production flag `APPOINTMENTS_ENABLED` on only after the clinical lead's checklist and the owner's go-live.

## BILL-1: Patient billing release 1, with pharmacy point-of-care stock (planned, Release D, needs a migration: yes)

Akos items and design: the Finance group (Patient billing sample, Service catalogue sample, Home billing cards) and the point-of-care pages already built against `docs/POINT_OF_CARE_SPEC.md` sections 1, 2, 3, 5 and 7 in the health repo (Payments, Take payment, Receipt, Price list, End of day, Payment setup, Bill badge, Pharmacy Sell, Sales, Stock and Receive stock). Department survey "Patient billing, insurance and claims" (Phase 1), with the challenger's corrections.

Status: planned, not live.

This section is the backend for those pages. Release 2 (insurance claims, policies, claim batches and remittances) is a later section and is not described here.

### What staff get

- **A price list for the whole facility.** One list holds medicines, lab tests, and services such as the consultation fee, the registration fee and procedures. Each item has a cash price and, if the facility wants, a price for each HMO it accepts. The same list replaces the Service catalogue sample (owner decision B2 A, renamed BILL-2).
- **One bill per visit, or per counter sale.** A patient checked in on the waiting list (0135) gets one bill for that visit. The visit's consultation or registration charge, the medicines the pharmacy accepts and the tests the lab accepts are added to it automatically. Staff add procedures and other services by hand. A sale across the pharmacy counter gets its own bill, with or without a Health ID.
- **Taking money.** Cash (change worked out on screen), POS (with its RRN), bank transfer (waiting until a second person checks it arrived), and waiver (with a reason, by a manager). Every payment prints a numbered receipt. Overpaying is refused.
- **HMO cover recorded, not counted as paid.** When an HMO is to pay part of a bill, the cashier records the HMO and its approval code. That amount is owed by the HMO. It is not money received, it is not in the day's cash, and it waits for the claim in Release 2.
- **Outstanding balances.** A list of patients and bills with money still due, oldest first, and a list of what each HMO owes.
- **End of day.** The facility chooses how the day is closed: one day for the whole facility, one per cashier, or one per till. Closing the day records the counted cash and the difference.
- **Emergencies are never held up by a bill.** Unknown patients (ID-7) and patients the waiting list marks as an emergency are always served first, and their bill follows. Nobody can switch that off.
- **Pharmacy stock.** Goods received by batch and expiry, adjustments with a reason, low and expiring lists, and a movement history. Dispensing and counter sales take from the batch that expires first, and refuse to give more than is on hand.
- **Two new staff roles,** cashier and billing officer, added and removed like any other role (SX-4).
- **Built but switched off:** paying online through the facility's own Paystack account; "pay before" for pharmacy and lab (until the clinical lead signs it); the whole department at real facilities (until the clinical lead's checklist and the owner's go-live). The sealed QA facility and the four demo facilities have it on.

### Decisions this section is built on

The billing decisions are renamed BILL-n, because the roadmap's B1-B6 also name blood-bank questions (challenger correction). Every BILL decision below is built at the recommended option and says so; the owner can change any of them before the migrations are signed.

| Id | Decision | Built as |
|---|---|---|
| BILL-1 (was B1, corrected) | Bill scope | **A, corrected:** one bill per visit (one waiting-list entry), or per counter sale or walk-in. A bill's `source` is `visit`, `pharmacy` or `lab`. A visit bill gathers the visit's pharmacy and lab lines too. The built pages' `pharmacy` and `lab` sources stay as they are. (owner sprint approval, 25 Nov 2026, with the challenger's correction) |
| BILL-2 (was B2) | Price list is also the Service catalogue | **A.** (owner sprint approval, 25 Nov 2026) |
| BILL-3 (was B3) | Emergency and unknown patients served now, billed later, always | **A.** Built, and needs the clinical lead's sign-off before pay-before is switched on anywhere real. (owner sprint approval, 25 Nov 2026) |
| BILL-4 (was B4) | Refund or void only by a manager who did not take the payment | **A.** (owner sprint approval, 25 Nov 2026) |
| BILL-5 (was B5) | New roles cashier and billing_officer | **A.** Approved in principle (owner sprint approval, 25 Nov 2026); each migration still needs the owner's verbatim signature. |
| BILL-6 (was B6) | Online only | **A,** plus a written paper downtime procedure (receipt book, entered later with its paper number). (owner sprint approval, 25 Nov 2026) |
| BILL-7 (S3, brought forward) | One item master | **A:** the facility price list is the one item master for prices, services and stock. Medicines and tests link to the ORD-7 national lists by their fixed code. See "One item master" below. (recommended option, not yet answered) |
| BILL-8 (C2, corrected) | HMO shares | **Receivable, not payment:** an HMO's share is an "HMO cover" that is owed until a claim is accepted (Release 2). It never counts as money received. (challenger correction; recommended option, not yet answered) |
| BILL-9 | Which service serves billing | **A:** a new `commercial` module in ehr-api and a new `commercial` database schema. The gateway sends the patient-billing paths to ehr-api; `/api/v1/commercial/pricing` and demo requests stay on identity-api. Stock, counter sales and hand-over are in pharmacy-api. (recommended option, not yet answered) |
| BILL-10 | Name of the cashier's day | **"Till day"** in the database and in this text, so that "shift" stays free for the clinical rota (challenger correction). The built pages' routes `/commercial/shifts` keep their path. (recommended option, not yet answered) |
| BILL-11 | A transfer still waiting to be checked | It lowers what the patient owes, so nobody is charged twice, but it does not meet "pay before" until it is checked. (recommended option, not yet answered) |
| BILL-12 | Stock units and batches | Whole units of the item's base unit (tablet, bottle, vial). Expiry-first. An expired batch is never given out. A dispensing for an item that is not on the price list, or not stock-kept, is not counted against stock. (recommended option, not yet answered) |
| BILL-13 | Walk-ins in release 1 | Counter sales only (`counter: true`). Queuing an outside prescription for dispensing, and lab walk-ins, come with Ola's pharmacy and lab stream. (recommended option, not yet answered) |
| BILL-14 | Online payment | Through the facility's own Paystack account, so Health ID never holds money. Built, switched off until legal, DPO and owner approval. (recommended option, not yet answered) |
| BILL-15 | HMO prices on bills | Release 1 prices every line at the cash price. HMO prices are kept on the price list and shown to the cashier as a guide; Release 2 claims use them. (recommended option, not yet answered) |
| BILL-16 | Receipts | One receipt number per payment, numbered without gaps per facility and year (`R-2026-000123`). A voided payment keeps its number and prints "Cancelled". (recommended option, not yet answered) |
| BILL-17 | QA logins for the new roles | One fictional cashier and one fictional billing officer at QA Hospital, sealed QA only (0151 pattern), at `cashier@healthidentitydirectory.com` and `billing@healthidentitydirectory.com`. **Answered (owner, 26 November 2026): both mailboxes receive mail; the QA install step stays, and the owner activates the two logins with Forgot password.** |

### One item master (BILL-7)

Today there are three lists that could each be "the" list: the price list the commerce pages were built against, ORD-7's national medicine and lab-test lists (0149, empty until the clinical lead signs a version), and ORD-7's planned facility items (not built). The billing schema fixes the answer, so it is decided here.

- `commercial.catalogue_items` is the facility's one list of things it charges for and keeps in stock. Every price, every bill line and every stock batch points at a row of it.
- A `drug` or `lab_test` item may carry a link to the national list: `nationalCodeSystem` and `nationalCode` (`HID-MED` with `MED-nnnnn`; `LOINC` or `HID-LAB` with the test's code). The link is by fixed code, not by row id, because ORD-7 rows are per version and 0149 guarantees a code is never changed or reused. When the link is set, the code must exist in the active version and not be withdrawn (checked at write time only, so a later withdrawal does not break the price).
- At most one active item per facility may carry the same national code (a unique partial index). That is what lets a prescription or lab request find its price: the work item's code system and code are matched to that item.
- A prescription or lab request with no code, or with a code the facility has not priced, gets no automatic line. Its badge shows "Not billed", the cashier adds the line by hand, and the billing officer's "Not on the price list" view counts those codes so the list can be completed.
- ORD-7's facility items (`HID-FACILITY`; a later file, not yet released) are priced the same way (coordinator decision, option 2, #258, 25 November 2026): a `drug` or `lab_test` item may carry `HID-FACILITY` with the id of one of this facility's own items as its code (36 characters, lower case, as the facility item search answers it). The pair is checked at write time against ORD-7's facility items (its file, not yet released, has no number yet): it must be this facility's, active and of the same kind (a `drug` is a `medicine`); another facility's item, a withdrawn one or a lab test's id on a `drug` is `NATIONAL_CODE_NOT_FOUND`. Before ORD-7's file is applied there is no facility item, so every `HID-FACILITY` code is `NATIONAL_CODE_NOT_FOUND`; neither release waits for the other. A prescription or lab request of a facility item then finds its price, its line and its stock by the code pair, exactly as a national code does. A routed prescription of another facility's item names none of this facility's items, so it is not counted in "Not on the price list".
- Supply items (consumables, equipment) are the Phase 4 stock ledger's; it will add a `supply` kind to this same table (survey S3 A).

### Routes

All routes are under `/api/v1`, need a staff session at the `X-Facility-Id` facility, and act on that facility only. Another facility's bill, item or day, or a missing one, answers 404 with the reason kept in the audit row. Every POST, PUT and PATCH needs `Idempotency-Key` (16-128 URL-safe characters); a replay with the same key and body gives the same answer with `replayed: true`; the same key with a different body is 409 `IDEMPOTENCY_KEY_REUSED`. Money is a whole number of kobo (`…Kobo`), currency `NGN`. Times are ISO 8601 UTC; "day" means the Lagos day.

No Health ID or NIN is ever in a path or query. Search text `q` shaped like a Health ID or an 11-digit NIN is refused before any search, as ORD-7's search is (`BILLING_SEARCH_TEXT_NOT_ALLOWED`), and `q` is never written to a log or audit row.

Reads that show patients are audited per patient shown (see Audit). Routes that answer with patient data take `X-Purpose-Of-Use: healthcare-operations` (GET) or `purpose: "healthcare-operations"` (body), as ID-7's do.

While `COMMERCIAL_BILLING_ENABLED` is `false` (the production default until go-live), every route below answers 404 `BILLING_NOT_AVAILABLE` at real facilities, which the pages already show as "not switched on yet". It is on at the sealed QA facility and the four demo facilities. (owner sprint approval, 25 Nov 2026)

| Method and path | Service | Code needed |
|---|---|---|
| `GET /commercial/payment-settings` | ehr-api | `billing.bill.read` |
| `PUT /commercial/payment-settings` | ehr-api | `billing.settings.manage` |
| `GET /commercial/catalogue-items?kind=&q=&active=&page=` | ehr-api | `billing.catalogue.read` |
| `POST /commercial/catalogue-items` | ehr-api | `billing.catalogue.manage` |
| `PATCH /commercial/catalogue-items/:itemId` | ehr-api | `billing.catalogue.manage` |
| `GET /commercial/catalogue-items/unpriced-codes` | ehr-api | `billing.catalogue.manage` |
| `GET /commercial/bills?status=&source=&q=&date=&page=` | ehr-api | `billing.bill.read` |
| `GET /commercial/bills/summary?date=` | ehr-api | `billing.bill.read` |
| `POST /commercial/bills` | ehr-api | `billing.bill.create` |
| `GET /commercial/bills/:billId` | ehr-api | `billing.bill.read` |
| `POST /commercial/bills/:billId/lines` | ehr-api | `billing.bill.create` |
| `POST /commercial/bills/:billId/lines/:lineId/cancel` | ehr-api | `billing.bill.adjust` |
| `POST /commercial/bills/:billId/payments` | ehr-api | `billing.payment.record` (a waiver also `billing.payment.waive`) |
| `POST /commercial/bills/:billId/payments/:paymentId/confirm` | ehr-api | `billing.payment.confirm` |
| `POST /commercial/bills/:billId/payments/:paymentId/void` | ehr-api | `billing.payment.void` |
| `POST /commercial/bills/:billId/hmo-covers/:coverId/cancel` | ehr-api | `billing.payment.void` |
| `POST /commercial/bills/:billId/defer` | ehr-api | `billing.bill.defer` |
| `POST /commercial/bills/:billId/patient` | ehr-api | `billing.bill.create`, and `pharmacy.walk-in.create` or `identity.registration.write` (walk-in or desk only, owner's item 7) |
| `POST /commercial/bills/:billId/payer` | ehr-api | `billing.bill.create` (0183, Billing 2c; number provisional) |
| `POST /commercial/bills/:billId/void` | ehr-api | `billing.bill.adjust` |
| `GET /commercial/bills/:billId/receipt?paymentId=` | ehr-api | `billing.bill.read` |
| `GET /commercial/outstanding?olderThanDays=&page=` | ehr-api | `billing.report.read` |
| `GET /commercial/hmo-receivables?hmoId=&page=` | ehr-api | `billing.report.read` |
| `GET /commercial/shifts/current?tillId=` | ehr-api | `billing.shift.own` |
| `POST /commercial/shifts` | ehr-api | `billing.shift.own` |
| `POST /commercial/shifts/:shiftId/close` | ehr-api | `billing.shift.own` (own day or till), else `billing.shift.manage` |
| `GET /commercial/shifts?date=` or `?status=open` | ehr-api | `billing.shift.manage` |
| `GET /pharmacy/stock?q=&filter=low\|expiring&page=` | pharmacy-api | `pharmacy.stock.read` |
| `POST /pharmacy/stock/receipts` | pharmacy-api | `pharmacy.stock.manage` |
| `POST /pharmacy/stock/adjustments` | pharmacy-api | `pharmacy.stock.manage` |
| `GET /pharmacy/stock/:catalogueItemId/movements?page=` | pharmacy-api | `pharmacy.stock.read` |
| `PUT /pharmacy/stock/:catalogueItemId/settings` | pharmacy-api | `pharmacy.stock.manage` |
| `POST /pharmacy/walk-in-orders` (counter sales only) | pharmacy-api | `pharmacy.walk-in.create` |
| `POST /pharmacy/sales/:billId/hand-over` | pharmacy-api | `pharmacy.dispensing.create` |
| `POST /commercial/bills/:billId/online-payment-links` | ehr-api | `billing.payment.record` (switched off) |
| `POST /commercial/paystack/webhook` | ehr-api | none; Paystack's signature (switched off) |

Gateway (BILL-9): `gateway/nginx.conf.template` gains `location ^~` blocks sending `/api/v1/commercial/payment-settings`, `catalogue-items`, `bills`, `outstanding`, `hmo-receivables`, `shifts` and `paystack` to ehr-api. `location ^~ /api/v1/commercial/` stays on identity-api for `pricing` and `demo-requests`. Changed: the existing pharmacy and lab routes listed under "Changed routes" below.

#### 1. Payment settings

`GET` answers the built page's `PaymentSettings` shape (POC section 1 and 7), plus three fields:

```json
{ "wherePaid": "both", "methods": ["cash", "pos", "transfer", "hmo", "waiver"],
  "payBefore": { "pharmacy": false, "lab": false }, "allowDeferredFor": ["emergency", "inpatient"],
  "transferAccount": { "bankName": "Test Bank", "accountName": "Demo Hospital", "accountNumber": "0000000000" },
  "hmos": [{ "id": "uuid", "name": "Demo HMO", "active": true }],
  "receiptFooter": "Thank you", "dayCloseBy": "cashier", "tills": [{ "id": "uuid", "name": "Front till", "active": true }],
  "checkInChargeItemId": "uuid-or-null", "payBeforeAvailable": false, "onlinePaymentAvailable": false,
  "version": 3 }
```

| Field | Rule |
|---|---|
| `wherePaid` | `cashier`, `counter` or `both`. With `cashier`, pharmacy and lab staff can see bills but their payment record is refused `PAYMENT_AT_CASHIER_ONLY`. |
| `methods` | a non-empty subset of `cash`, `pos`, `transfer`, `hmo`, `waiver` (and `online` once switched on). |
| `payBefore` | per department. Saving `true` is refused `PAY_BEFORE_NOT_AVAILABLE` while `payBeforeAvailable` is `false` (the server setting `COMMERCIAL_PAY_BEFORE_ENABLED`, off until the clinical lead signs BILL-3). |
| `allowDeferredFor` | must contain `emergency`. Removing it is refused `EMERGENCY_DEFERRAL_REQUIRED` (BILL-3: cannot be switched off). |
| `transferAccount` | bank name 1-100, account name 1-100, account number exactly 10 digits (NUBAN), or `null`. |
| `hmos` | up to 200. A new entry has no `id`; a name is 2-120 characters and unique per facility (any case). An HMO is never deleted: `active: false` hides it from Take payment and keeps its history. |
| `tills` | up to 50, same rules as `hmos`. A till with an open day cannot be made inactive (`TILL_DAY_OPEN`). |
| `dayCloseBy` | `facility`, `cashier` or `till`. It cannot change while any day is open (`TILL_DAY_OPEN`). |
| `checkInChargeItemId` | an active `other` item, or `null`. When set, every check-in on the waiting list opens the visit bill with that line (see Automatic lines). |
| `receiptFooter` | up to 300 characters. |
| `version` | `PUT` sends the whole object with `expectedVersion`; a stale one is 412 `VERSION_CONFLICT`. |

A facility with no settings row answers defaults: `wherePaid: "counter"` at a standalone pharmacy or laboratory (its organisation is recorded as a pharmacy or a laboratory and not as a hospital or clinic, read as the sign-in gate reads it; owner answer 3 of 4 December 2026, 0181) and `wherePaid: "cashier"` everywhere else, `methods: ["cash","pos","transfer"]`, both `payBefore` off, `allowDeferredFor: ["emergency"]`, `dayCloseBy: "facility"`, nothing else, `version: 0`. The payment record reads the same default, so at a standalone pharmacy or laboratory with no saved row its pharmacist or lab scientist takes the payment. Reading the settings never saves a row; a saved row always wins.

#### 2. Price list

The built page's `CatalogueItem` shape (POC section 2), plus the national link and `orderable`:

```json
{ "id": "uuid", "kind": "drug", "name": "Amoxicillin 500 mg capsule", "strength": "500 mg", "form": "capsule",
  "packSize": "21 capsules", "imageUrl": null, "prescriptionOnly": true,
  "nationalCodeSystem": "HID-MED", "nationalCode": "MED-00042", "orderable": false,
  "prices": { "cashKobo": 150000, "hmo": [{ "hmoId": "uuid", "amountKobo": 120000 }] },
  "stockKept": true, "active": true, "version": 2 }
```

- `kind`: `drug`, `lab_test` or `other` (services: consultation, registration, procedures; the screen says "Service"). Fixed at creation.
- `name` 1-200 characters, unique among the facility's active items of a kind (any case). `strength` up to 80, `form` section 46's values, `packSize` up to 80; these three only for `drug`.
- `prescriptionOnly` is required for `drug` and always `false` otherwise.
- `nationalCodeSystem` and `nationalCode`: both or neither; `HID-MED` for a drug, `LOINC` or `HID-LAB` for a test, or `HID-FACILITY` with a facility item's id for either, never for `other`. Checked at write time against the active ORD-7 version, or for `HID-FACILITY` against this facility's active facility items of the kind (`NATIONAL_CODE_NOT_FOUND`). A second active item with the same code is `NATIONAL_CODE_ALREADY_PRICED`. While ORD-7's lists are empty (no signed version), the link stays empty.
- `prices.cashKobo` 0 to 100,000,000 (₦1,000,000). Each HMO price names an active HMO of this facility, at most once.
- A price change applies to lines added after it. Lines already on a bill keep the price they were added at.
- `stockKept` (drugs only) says whether pharmacy stock is counted for the item. It is set by the stock settings route, not here.
- `PATCH` sends only changed fields with `expectedVersion`. An item is withdrawn with `active: false` and never deleted. `imageFileId` is not accepted yet (pictures wait for the order-photo upload, which is not in this section): `VALIDATION_FAILED`.
- At most 5,000 active items per facility (`CATALOGUE_LIMIT`).
- `q` matches the start of any word of the name, at least 2 characters.

`GET .../unpriced-codes` answers, for the last 30 days, each national code that reached this facility's pharmacy or lab with no priced item, with a count only: `{ "items": [{ "codeSystem": "HID-MED", "code": "MED-00113", "display": "Paracetamol 500 mg tablet", "count": 14 }] }`. No patient, no person.

#### 3. Bills

The built page's `Bill` shape (POC section 3), with these additions and one widened field:

```json
{ "id": "uuid", "number": "B-000412", "source": "visit", "status": "part_paid",
  "patient": { "patientId": "uuid", "displayName": "Ada Test", "healthIdLast4": "7Q2K" },
  "visit": { "visitQueueEntryId": "uuid", "queueDay": "2026-11-26" },
  "lines": [ { "id": "uuid", "catalogueItemId": "uuid", "name": "Consultation", "kind": "other", "quantity": 1,
               "unitKobo": 500000, "totalKobo": 500000, "workItemId": null, "origin": "check_in",
               "cancelled": false, "dispensingReversed": false } ],
  "totalKobo": 650000, "paidKobo": 300000, "waivedKobo": 0, "hmoCoveredKobo": 200000, "pendingCheckKobo": 0,
  "dueKobo": 150000, "refundDueKobo": 0, "coverOverKobo": 0, "payments": [ ], "hmoCovers": [ ],
  "deferred": null, "receiptNumber": "R-2026-000123",
  "payer": { "kind": "patient", "facility": null, "hmo": null }, "handedOverAt": null,
  "createdAt": "2026-11-26T08:10:00.000Z", "version": 5 }
```

- `source` is widened to `visit`, `pharmacy` or `lab` (BILL-1). The built pages' type adds `visit`; `SOURCE_LABEL.visit` is "Visit".
- `patient` never carries a full Health ID: `healthId` from the POC shape is replaced by `healthIdLast4`. `patient` is `null` for an anonymous counter sale or walk-in lab bill, with `displayName` taken from the optional name the customer gave (or "Counter sale", or "Walk-in" for a lab bill).
- `origin` of a line: `check_in`, `pharmacy`, `lab`, `counter`, `manual`.
- `dispensingReversed` of a line: the dispensing the line bills (its work item's first) was reversed (section 9). The server always cancels such a line ("Dispensing reversed"), whether it was unpaid, part paid or paid, so its unpaid balance is never asked for and pay-before never holds up the corrected medicine for it.
- `coverOverKobo` and `refundDueKobo`: what a dispensing reversal left collected beyond what the live lines need (cover per line, the owner's item 8 of 26 November 2026; 0159's `bill_recompute` and `bill_totals_agree`).
  - `coverOverKobo` is the HMO cover (not cancelled) and the waivers (not voided) recorded against lines a reversal took off. They pay for no live line: billing staff cancel them (an HMO cover with `.../hmo-covers/:coverId/cancel`, a waiver by voiding it). They are never a refund and never credit for another line.
  - `refundDueKobo = max(0, paidKobo + pendingCheckKobo + waivedKobo + hmoCoveredKobo − coverOverKobo − totalKobo)`: only the patient's money beyond what the live lines still need, so at most what the patient paid for the reversed lines. A refund is given by voiding the payment with "Refund: …" (take the rest again if the payment was larger).
  - A later line on the same bill (the corrected medicine) uses the patient's money over (`refundDueKobo`) first, never the cover over.
  - Both are 0 on any other bill.
  - Example (Rahman's): a consultation of 400000 paid in cash, and a medicine of 30000 (HMO cover 20000 on its line, the patient 10000 in cash) given and then reversed. Then `totalKobo` 400000, `paidKobo` 410000, `hmoCoveredKobo` 20000, `coverOverKobo` 20000, `dueKobo` 0 and `refundDueKobo` 10000.
- Sums: `paidKobo` is money received and not voided (cash, POS, confirmed transfer, online). `pendingCheckKobo` is transfers not yet checked. `waivedKobo` is waivers not voided. `hmoCoveredKobo` is HMO covers not cancelled. Both of the last two include the cover and waivers of reversed lines, which `coverOverKobo` adds back: `dueKobo = max(0, totalKobo − paidKobo − pendingCheckKobo − waivedKobo − hmoCoveredKobo + coverOverKobo)`.
- `status`: `void` when the bill is voided; else `deferred` while deferred and something is due; else `paid` when `dueKobo` is 0 and at least one line is live (a bill of free items only, such as free programme medicines, is `paid` as made) or a reversal left money over; `part_paid` when something has been paid, waived or covered; `unpaid` otherwise. A bill with every line cancelled and nothing paid is `void`.
- `deferred`: `{ "reason": "emergency" | "inpatient" | "unknown_patient", "by": "system" | "staff", "at": "..." }` or `null`. A deferred bill can still be paid.
- `receiptNumber` is the latest receipt of a payment not voided (BILL-16).
- `payer` (0183, Billing 2c; owner answer 1 of 4 December 2026): who pays the bill. `kind` is `patient` (every bill made before 0183, and every bill made without a payer), `referring_facility` or `hmo`. `facility` is `{ "id", "name" }` of the referring facility, else `null`; `hmo` is `{ "id", "name", "reference" }`, one of the facility's own HMOs (Payment setup's `hmos`) with the member's reference, else `null`. Every bill answer carries it: the read, the list's items, every bill command, the counter sale's bill and the receipt's `bill`. See **Who pays** below.

**List** (`GET /commercial/bills`): newest first, 25 per page. `status` is one of the five, `open` (unpaid, part paid or deferred), or `money_over` (a bill, not void, with money collected beyond its total after a reversal: `refundDueKobo` or `coverOverKobo` above 0). `source=pharmacy` lists bills that have any pharmacy line, so the pharmacy sees visit bills with its medicines. `date` is a Lagos day. `q` (2-60 characters) matches a bill or receipt number, or the start of a word of the patient's display name, among this facility's bills only. It is not a patient search: it never finds someone who has no bill here. A Health ID or NIN in `q` is refused.

**Summary** (`GET /commercial/bills/summary?date=`): the Home billing card. `{ "date": "2026-11-26", "billedKobo": ..., "collectedKobo": ..., "waivedKobo": ..., "hmoCoveredKobo": ..., "outstandingKobo": ..., "billCount": 41, "moneyOver": { "billCount": 1, "refundDueKobo": ..., "coverOverKobo": ... } }`. Numbers only, no patient. `moneyOver` is the whole facility's (not the day's), like `outstandingKobo`: bills with a refund due or cover over the bill, to be found with `status=money_over`.

**Create** (`POST /commercial/bills`): for a manual bill.

```json
{ "source": "visit", "patient": { "visitQueueEntryId": "uuid" },
  "lines": [{ "catalogueItemId": "uuid", "quantity": 1 }], "purpose": "healthcare-operations" }
```

- `patient` is `{ "visitQueueEntryId": "uuid" }` (a waiting-list entry of this facility, open or closed today), or `{ "anonymous": true, "name": "optional, up to 120" }` for `pharmacy` and `lab` only. A bill never takes a free patient id: the waiting-list entry is the access basis the front desk already used at check-in (0135).
- If the entry already has a bill that is not void, the lines are added to it and the answer is that bill (`200`, `merged: true`). One bill per visit.
- `lines`: 1-50, each an active item of this facility, `quantity` a whole number 1-10,000.
- An anonymous `pharmacy` bill is a counter sale. It never takes a prescription-only medicine (422 `PRESCRIPTION_REQUIRED`): those are sold through `POST /pharmacy/walk-in-orders` with the outside prescriber (section 8).
- An anonymous `lab` bill is a walk-in lab bill: `counter: false`, the name only, no hand-over, and it cannot be put on a Health ID (`BILL_NOT_A_COUNTER_SALE`).
- `payer` (optional, 0183): who pays a new bill, in the shape of **Who pays** below. Absent or `null`, the patient pays, as before. A payer that is refused refuses the whole request: no bill is made and no line added. Lines that join a visit's open bill (`merged: true`) never change its payer: the same payer, or none, goes on; another is 409 `PAYER_DIFFERS` and no line is added, paid or not (change it with `POST .../payer` first, while nothing is paid).

**Add a line** (`POST .../lines`): `{ "catalogueItemId", "quantity", "note" (optional, up to 200), "expectedVersion" }`. Not on a `void` bill. On a counter sale: never after its hand-over (409 `ALREADY_HANDED_OVER`: the goods have gone, and the new line could never be handed over), and never a prescription-only medicine (422 `PRESCRIPTION_REQUIRED`).

**Cancel a line** (`POST .../lines/:lineId/cancel`): `{ "reason" (8-500), "expectedVersion" }`. Refused when the bill's total would drop below what has already been paid, waived or covered (`LINE_CANCEL_BELOW_PAID`): void a payment first. A line from a work item can be cancelled; the work item's badge then shows "Not billed".

**Void a bill** (`POST .../void`): `{ "reason" (8-500), "expectedVersion" }`. Only when nothing is paid, pending, waived or covered (`BILL_HAS_PAYMENTS`). A voided bill keeps its number.

**Defer** (`POST .../defer`): the POC body `{ "reason": "emergency" | "inpatient" }`, plus optional `note` (up to 200). `inpatient` is refused until the Inpatient department ships (`DEFERRAL_REASON_NOT_AVAILABLE`). The server also defers on its own (BILL-3): a bill for an unknown patient (ID-7, `record_kind = 'unknown'`) is deferred with reason `unknown_patient` when it is made; a visit bill is deferred with reason `emergency` when its waiting-list entry has triage level 1 or 2 (0135's live scale; which levels count is a clinical-lead item). Clinical staff can defer (doctor, nurse and clinician hold `billing.bill.defer`).

**Put it on a Health ID** (`POST .../patient`): the POC body `{ "healthId": "HID-..." }`, plus `purpose`. Only for an anonymous counter-sale bill. Only staff who hold `pharmacy.walk-in.create` or the front desk's `identity.registration.write` (owner, 26 November 2026, item 7 of Rahman's check of #336); anyone else, a cashier included, gets 403 `BILLING_NOT_ALLOWED`, so a cashier sees only what a bill shows. The pharmacy's walk-in resolves the Health ID exactly as the walk-in does (a patient lookup, audited); the front desk finds, by a Health ID alone, only this facility's own patients (0132's desk rule), so another facility's patient is `PATIENT_NOT_FOUND` and never named. Only the bill moves: no clinical record is written. Answers the bill with `patient`.

**Who pays** (`POST .../payer`; 0183, Billing 2c, owner answer 1 of 4 December 2026: the performing lab bills a referred test separately, and the payer can be the patient, the referring facility or an HMO; number provisional). The body is the payer, plus `expectedVersion` and `purpose`:

```json
{ "kind": "hmo", "hmoId": "uuid", "reference": "NHIA/12345/A", "expectedVersion": 5, "purpose": "healthcare-operations" }
```

- `{ "kind": "patient" }`: the patient pays (the default).
- `{ "kind": "referring_facility" }`, with an optional `facilityId` that must match: the facility that referred the bill's test pays. It is never chosen from a list: it is the ordering facility of the lab request route that sent the bill's live lab test here. A bill with no such test, or with tests from two referring facilities, is refused 409 `PAYER_NOT_REFERRED`. Referred tests are billed from 0184 (below), so until then every bill is refused it. The facility's name is staff data at the billing facility (the clinical owner's privacy call).
- `{ "kind": "hmo", "hmoId", "reference" }`: one of this facility's active HMOs (Payment setup's `hmos`, the same list HMO prices and HMO cover name; there is no other HMO register), else 404 `HMO_NOT_FOUND`; `reference` is the patient's member or authorisation number with that HMO, 3-60 characters after trimming. The name is read from the list, never typed. For the website (Lekan): the payer choice lists the active entries of Payment setup's `hmos` (`GET /commercial/payment-settings`, which `billing.bill.read` may read), so a facility can name an HMO only after an administrator (`billing.settings.manage`) has added it there; with none, there is no HMO to offer, and an id from elsewhere is 404 `HMO_NOT_FOUND`. This keys the payer to BILL-1's per-facility HMO list instead of the free-text HMO name of Ola's sizing (7426134847: "there's no HMO registry yet"): that list is the register, and HMO prices and covers already name it. This choice awaits Ola's explicit sign-off.
- Any other key or shape: 400 `VALIDATION_FAILED` with `field: payer`.
- The payer can change only while nothing is paid: once any payment of any method (a waiver included) and any status (a voided one too) is on the bill, 409 `PAYER_LOCKED` (its receipt has named the payer). An HMO cover, live or cancelled, does not lock it: a cover is the HMO's approval, not money paid, and prints no receipt, so the cashier can record the HMO's approval first and then name that HMO as payer. Not on a `void` bill (`BILL_VOID`). The same payer again changes nothing.
- Answers the bill. Each change writes one `commercial.bill.payer-set` audit row (the kinds from and to, the facility's or HMO's id; never the reference). That audit row is the only trail of a payer change: no bill event is written (`commercial.bill_events.kind` has no payer kind, and widening its CHECK would be a second table change), so the bill's own history does not show it.
- The payer changes nothing else in 0183: the totals, what is due, deferral, payments, HMO cover and receipts are as before (a receipt's `bill` names the payer). Billing staff record what the referring facility or the HMO pays as they record any payment or HMO cover today.

**Referred tests (0184, Billing 2c, the referred-test functions; owner answers 1, 2 and 6 of 4 December 2026; Ola's clinical call; number provisional).** What 0183 left for 0184, settled:
- **Billed per test, as an own test.** A lab work item that came by an order route is billed when it is accepted, as an own one is (0162's hook: the priced lab test by its code pair, else the code counted for "Not on the price list"). With no visit of the patient at the laboratory, a bill of its own per test; with a visit open there (or closed there today), the visit's bill. No day bill. An ORD-6 request group (0169) arrives as one route per test, so one bill per test. Tests accepted before 0184 stay "Not billed" until billed by hand (below).
- **Stat and urgent never wait.** A referred test marked anything but routine (urgent, asap, stat) has its own bill deferred `emergency` by the system when it is billed, as triage defers a visit's bill; no reason of its own (Ola's call 3, 7494827894: it reuses `emergency`), so no table change. On a visit's bill here the visit's other charges are not deferred with it: the gate lets the test go ahead by its priority. Pay-before never holds a referred test marked other than routine, deferred or not, whoever pays, read from the route's priority.
- **Who pays, and pay-before (Ola's call, #258 7494827894, item 2: "Pay-before does not hold a test whose bill's payer is the referring facility (that payer is read from the route, never typed, so it cannot be used as a way round). For an HMO payer, pay-before is lifted only once an HMO cover is recorded on the bill: a typed member reference alone never lifts it. In every other case it applies as today. Stat, urgent and asap never wait in any case.")**, built in 0184 for lab tests (the specimen gate) and, by Ola's call 4 below, for medicines (the dispensing gate), as a pinned replacement of `commercial.pay_before_refusal` with suite cases. A routine lab test whose bill would hold it is not held when the bill's payer is the facility that referred that test (the ordering facility of its own route; 0183's command names that payer only from the route); a test the payer did not refer (the visit's own tests, another facility's referral, on a visit's bill named the referrer's) is held as before. When an HMO pays, it is held until a cover of that HMO stands on the test's own line (BILL-1 records each cover against a bill line, so a cover of the bill's other lines, or one left over the bill once its line is off, does not lift the test): status `pending_claim`, or `claimed` or `accepted` once HMO claims add them; never a cancelled or rejected cover, nor another HMO's. Naming an HMO payer with a member reference (`billing.bill.create`) never lifts it; recording the cover is `billing.payment.record` (POST .../payments, method `hmo`). The patient: held as before. For the website (Lekan): the badge still shows such a test's bill `unpaid`, while its specimen may be collected (and a medicine's, below, while it may be dispensed).
- **Medicines, decided (Ola's call 4, #425, 7 December 2026, on the review's question whether the HMO lift is for tests only: "Medicines: yes. My call wasn't limited to tests. A medicine goes ahead once a cover of the payer HMO stands on its own live line, by the same line rule. The referring-facility rule stays for tests, because a referral is for a test.")**, built in 0184 in the same pinned edit of the gate. A medicine (the dispensing gate asks the same function, for the pharmacy work item) whose bill an HMO pays goes ahead once a cover of that HMO stands on the medicine's own live line (its pharmacy line), by the same rule as a test: never a cover of another line (a test's, another medicine's, or one left over the bill by a reversed dispensing), another HMO's, or a cancelled or rejected one. On a bill the referring facility pays, or the patient pays, a medicine is held as before. Its other way out stays a deferral by clinical staff. Where payment is taken at the counter (a standalone pharmacy's default), the pharmacist can name the HMO payer and record its cover, as the lab scientist can for a test.
- **Who may record the cover, decided (Ola's call on the review's F2, #425, 7 December 2026: "Who may record the cover (F2): as built. Any member with `billing.payment.record` can record it, as with any cover.")**. Pay-before protects the facility's takings: a hold lifted wrongly costs money, never the patient's safety. The cover is audited, listed in HMO receivables with its approval code for the claim, and cancelled only by another member with `billing.payment.void`, so a 1-kobo cover with a made-up code shows up at the claim. Where payment is taken at the counter (a standalone laboratory's or pharmacy's default), the lab scientist alone can name the HMO payer and record its cover (any approval code, from 1 kobo), and so release the specimen, and the pharmacist likewise a medicine; where it is taken at the cashier, a pharmacist or lab account is refused `PAYMENT_AT_CASHIER_ONLY`. A narrower rule (the cover from another member than the one who named the payer, or a cover that leaves nothing of the line for the patient) can follow as a replacement if the owner wants one.
- **The referral-open rule.** A bill with a referred test answers `referral: { "open", "patientWithheld" }` (null otherwise). The referral is open while its route lets the laboratory read the patient (accepted, completed or cancelled, before `access_ends_at`: the window in which lab-api's cards show the patient). Once none is open, a bill with a patient that is not a visit's bill here answers `displayName: "Referred patient"`, `patient: { "patientId": null, "displayName": "Referred patient", "healthIdLast4" }`, `payer.hmo.reference: null` and `hmoCovers[].approvalCode: null`, in every bill answer (read, list items, commands, receipt); the list's search does not find it by the patient's name; outstanding lists it in the group with no patient; HMO receivables name it "Referred patient" and keep the cover's approval code, which the claim needs (that list needs `billing.report.read`). A visit's bill here keeps the name.
- **A lab work item as the basis of `POST /commercial/bills`**: `{ "source": "lab", "patient": { "labWorkItemId" }, "lines": [...] }`, for this facility's own lab work item or one referred here while its referral is open. The bill the hook would choose: the patient's visit bill here (open, or closed today; `merged: true` when it was there, so a triage deferral covers the test and the visit's payer stays), else the test's own lab bill; the first line bills the test once (a lab test of the price list, quantity 1, the lab's choice since the test's code may be unpriced; origin `lab`, naming the work item) and the others follow; stat or urgent referred: deferred. 400 `VALIDATION_FAILED` (`source`, `patient`, `lines`), 404 `PATIENT_NOT_FOUND`, 409 `REFERRAL_CLOSED` ("The referral for this test has closed, so it cannot be billed here now."), 409 `WORK_ITEM_ALREADY_BILLED` ("This test is already on a bill. Open that bill instead."). For the website (Lekan): the lab's "Take payment" on a "Not billed" test makes this bill; show "Referred patient" as "Walk-in" is shown, with the Health ID's last 4.
- **Still open:**
  - A facility's own stat, urgent and asap tests, a separate follow-up for the coordinator to number (Ola's call on the review's F4, #425, 7 December 2026: "as built for 0189 [now 0184], for referred tests whoever pays"; clinically an own test marked stat, urgent or asap should not wait for payment either, which changes 0162's rule for own tests). 0184 reads "Stat, urgent and asap never wait in any case" with her earlier call (7416009646) as referred tests, whoever pays; an own stat test goes ahead on a deferred bill (its visit's triage deferral) and is held on one that is not, as 0162 holds it. Reading an own test's priority (`lab.work_items.priority`) is a pinned change of the gate of its own.
  - A payer change in the bill's history (`commercial.bill_events.kind` gains `payer-set`, a CHECK change on `commercial.bill_events`); today the audit row is the trail.

#### 4. Payments and HMO cover

`POST .../payments`, the built drawer's `PaymentInput`, plus two optional fields, and `billLineId`, which a waiver and an HMO cover need (below):

```json
{ "method": "pos", "amountKobo": 150000, "reference": "123456789012", "tillId": null,
  "paperReceiptNumber": null, "expectedVersion": 5 }
```

| Method | Rule |
|---|---|
| `cash` | `amountKobo` 1 to `dueKobo`. No reference. |
| `pos` | `reference` is the RRN, 6-20 characters, letters and digits. |
| `transfer` | `reference` 4-60 characters. Recorded as `pending_check` until a second person confirms it (route below). |
| `waiver` | `reason` 8-500 characters and `billLineId`. Needs `billing.payment.waive`. Status `recorded`. |
| `hmo` | `hmoId` (an active HMO of this facility), `reference` (the approval code, 3-60) and `billLineId`. **Recorded as an HMO cover, not a payment** (BILL-8): it appears in `hmoCovers`, never in `payments`, never in `paidKobo` or the day's totals, and it gets no receipt number. The built drawer (health main) sends no `billLineId`, so its HMO cover and its waiver are refused 400 `VALIDATION_FAILED` (`field: billLineId`); the drawer needs a line picker before Billing is served anywhere, the QA and demo facilities included (Website screens, below). |

- **Cover per line** (owner, 26 November 2026, item 8): a waiver and an HMO cover each name the live line of this bill they are for, `billLineId` (missing or not a UUID: 400 `VALIDATION_FAILED`, `field: billLineId`; another bill's line or a cancelled one: 404 `BILL_NOT_FOUND`), and are at most the line's total less its other cover and waivers (else 409 `OVERPAYMENT`). No other method takes `billLineId`. A line with a cover or a waiver on it cannot be cancelled by hand (`LINE_CANCEL_BELOW_PAID`). When a dispensing reversal takes a line off, its cover and waivers are the bill's `coverOverKobo` (to cancel; never a refund and never credit for another line), and `refundDueKobo` is only the patient's money beyond what the live lines still need, so at most what the patient paid for that line.
- Every method must be in the settings' `methods`, else `PAYMENT_METHOD_NOT_ACCEPTED`.
- More than `dueKobo` is refused 409 `OVERPAYMENT`. Change for cash is worked out on screen and never stored.
- A payment needs an open till day for its scope (section 7), else `TILL_DAY_NOT_OPEN`. The payment records the day it was taken in (`tillDayId`). A waiver and an HMO cover need no open day.
- A payment (or a void, or an online payment) taken while its day is being closed waits for the close and is then refused `TILL_DAY_NOT_OPEN`: the payment holds its day until it commits, so a closed day's expected cash always counts every payment recorded in it.
- `paperReceiptNumber` (1-30 characters): the number from the paper receipt book when the payment was taken while the system was down (BILL-6). The payment still lands in today's open day and gets its own receipt number; the receipt prints both.
- On a `void` bill, `BILL_VOID`.
- The answer is the bill. A payment entry is the POC `Payment` plus `status` (`recorded`, `pending_check`, `confirmed`), `receiptNumber`, `tillDayId`, `voidedBy`, `voidedAt`, `voidReason`, `paperReceiptNumber` and `billLineId` (a waiver's line; null otherwise). Each bill line also answers `hmoCoveredKobo` and `waivedKobo` (its live cover and waivers). `receivedBy` and `voidedBy` are staff display names (SX-9's names), never account ids.

An HMO cover entry: `{ "id", "billLineId", "hmoId", "hmoName", "amountKobo", "approvalCode", "status": "pending_claim" | "cancelled", "recordedBy", "recordedAt" }`. Release 2 adds `claimed`, `accepted` and `rejected`; a rejected cover will put its amount back on what the patient owes.

**Confirm a transfer** (`POST .../payments/:paymentId/confirm`, body `{ "expectedVersion" }`): by someone other than the person who recorded it (`SECOND_PERSON_REQUIRED`). A payment that is not `pending_check` is `PAYMENT_NOT_PENDING`.

**Void a payment** (`POST .../payments/:paymentId/void`, body `{ "reason" (8-500), "expectedVersion" }`): refund means void with a reason ("Refund: …"). Refused to the person who took the payment (`SECOND_PERSON_REQUIRED`, BILL-4). The void is recorded in the voider's open till day as a negative entry, so a closed day never changes; voiding cash needs that open day (`TILL_DAY_NOT_OPEN`). Its receipt number stays used.

**Cancel an HMO cover** (`POST .../hmo-covers/:coverId/cancel`, `{ "reason", "expectedVersion" }`): by someone other than the person who recorded it. The amount goes back on what the patient owes.

**Receipt** (`GET .../receipt?paymentId=`): the built `ReceiptData` shape. With `paymentId`, that payment's receipt; without, the latest. `bill.patient` carries `healthIdLast4` only. Printing writes an audit row (it is a patient document). A receipt for an HMO cover does not exist: `RECEIPT_NOT_FOUND`.

#### 5. Outstanding and HMO receivables

- `GET /commercial/outstanding`: bills with `dueKobo` above 0 that are not void, grouped by patient, oldest bill first: `{ "items": [{ "patient": { "patientId", "displayName", "healthIdLast4" } | null, "bills": [{ "billId", "number", "createdAt", "dueKobo", "deferred" }], "dueKobo": 0, "oldestDays": 12 }], "totalDueKobo": 0 }`. `olderThanDays` 0-365.
- `GET /commercial/hmo-receivables`: HMO covers in `pending_claim`, by HMO: `{ "items": [{ "hmoId", "hmoName", "count", "amountKobo", "oldestDays", "overBillCount", "overBillKobo" }] }`, and with `hmoId` the covers themselves with bill number, patient display name, approval code and `overBill`. A cover on a bill with cover over the bill (after a reversal) is marked (`overBill: true`, counted in `overBillCount` and `overBillKobo`, and still in `count` and `amountKobo`): cancel it and record the right amount before it is claimed. This is the list Release 2's claim batches are built from.

#### 6. End of day (till days)

The built page's `Shift` shape and routes (POC section 7), with these rules:
- One open day per scope: per facility, per cashier (membership) or per till, as `dayCloseBy` says. A second open is 409 `SHIFT_ALREADY_OPEN`.
- `openingCashKobo` 0 or more, with no upper bound (owner, 26 November 2026, item 6). `tillId` is required in till mode and refused otherwise.
- `totals` are by method, counting payments taken in that day minus voids recorded in it. Waivers are listed with their count and amount but are never part of `expectedCashKobo`. HMO covers are not in `totals`; the day carries `hmoCovered: { count, amountKobo }` for information.
- `expectedCashKobo = openingCashKobo + cash taken − cash voided`.
- Close: `{ countedCashKobo (0 or more, with no upper bound, so a day's true count always closes it), note (up to 500; required when the difference is not 0), expectedVersion }`. A closed day never changes. A day left open over midnight stays open and is marked `overdue: true` from 06:00 Lagos.
- `unpaidBills` and `deferredBills` are the facility's open bills at the time of reading.

#### 7. Pharmacy stock (POC section 5)

The built page's `StockLine`, `StockReceipt`, `StockAdjustment` and `StockMovement` shapes.

- An item is stock-kept once it has stock settings: `PUT /pharmacy/stock/:catalogueItemId/settings` `{ "unit": "tablet", "reorderLevel": 100, "expectedVersion" }` (unit 1-40 characters, reorder level 0-1,000,000). Only `drug` items. The unit cannot change while any batch holds stock (`STOCK_UNIT_LOCKED`).
- **Receipts:** 1-100 lines. `batchNumber` 1-60, `expiresOn` a date after today (Lagos), `quantity` a whole number 1-1,000,000, `unitCostKobo` optional 0-100,000,000. The same item, batch number and expiry adds to the batch; the same batch number with a different expiry is refused `BATCH_EXPIRY_MISMATCH`. `supplier` up to 120, `invoiceNumber` up to 60. A line for an item that is not stock-kept is refused `STOCK_NOT_KEPT`. Answers the stock lines.
- **Adjustments:** `change` a non-zero whole number; never below zero (`STOCK_BELOW_ZERO`). `reason` `damaged`, `expired`, `count` or `returned`; `note` 0-500 (required for `count`).
- **Issue order (expiry first):** dispensing and hand-over take from the batch with the earliest expiry that has not expired (expiry on or after today, Lagos), then the next, until the quantity is met. A body may name `batchId` to take from that batch only. Expired batches are never given out; they wait for an `expired` adjustment.
- **Out of stock:** when the non-expired batches hold less than asked, 409 `OUT_OF_STOCK` with `{ "onHand": 12, "unit": "tablet", "expiredOnHand": 30 }`, and nothing is taken.
- **List:** `filter=low` is on hand at or below the reorder level; `filter=expiring` has a batch expiring within 90 days (BILL-12). `onHand` counts non-expired batches; `batches` lists all batches with stock, with `expired: true` where it applies.
- **Movements:** append-only: `receipt`, `adjustment`, `dispensing`, `counter_sale` (a dispensing reversal moves no stock), newest first, 50 per page. `by` is a staff display name. Patient-linked movements show no patient.

#### 8. Counter sales and hand-over (POC section 4, counter only)

`POST /pharmacy/walk-in-orders` with `counter: true` (BILL-13):

```json
{ "patient": { "kind": "anonymous", "name": "optional", "phone": "optional E.164" }, "counter": true,
  "outside": { "prescriberName": "Dr Test", "facilityName": "Test Clinic", "writtenOn": "2026-11-25" },
  "items": [{ "catalogueItemId": "uuid", "quantity": 2 }], "purpose": "healthcare-operations" }
```

- `patient` may also be `{ "kind": "health_id", "healthId": "HID-..." }`: resolved as a patient lookup (audited), and only the bill is put on that patient. No dispensing record is written to their chart in release 1.
- An item with `prescriptionOnly: true` needs `outside` (`prescriberName` 2-120 required), else 422 `PRESCRIPTION_REQUIRED`. The prescriber's name is kept on the bill. `photoFileId` is refused until the order-photo upload ships.
- `counter: false` or left out is refused 409 `WALK_IN_QUEUE_NOT_AVAILABLE`.
- Answers `{ "workItemIds": [], "bill": Bill }` with a new `pharmacy` bill.

`POST /pharmacy/sales/:billId/hand-over` `{ "expectedVersion" }`: for a counter-sale bill only. Takes every drug line from stock (section 7; items not stock-kept are handed over without a count). Refused 409 `PAYMENT_REQUIRED` when the bill is not `paid` (a counter sale is always paid first, whatever `payBefore` says, because there is no patient to bill later; a sale of free items only is `paid` as made), 409 `OUT_OF_STOCK`, 409 `ALREADY_HANDED_OVER`, and 422 `PRESCRIPTION_REQUIRED` when a line is a prescription-only medicine and the sale has no outside prescriber. Answers `{ handedOverAt, bill }`.

#### 9. Changed routes and automatic lines

| Route (existing) | Change |
|---|---|
| `POST /api/v1/ehr/visit-queue/check-in` (0135) | When `checkInChargeItemId` is set, the check-in opens the visit's bill with that line (`origin: check_in`). The answer is unchanged. Turned off by setting the item to `null`. |
| own pharmacy work items (`GET /pharmacy/work-items`, `/:workItemId`) | Gain `bill: WorkItemBill` and `stock: { onHand, unit } \| null` (POC sections 3 and 5). |
| pharmacy acceptance (ORD-4, 0144) | When the prescription's code matches a priced drug, a line is added to the patient's visit bill (see below) with the prescription's `quantityToDispense` when it is in the item's stock unit, else quantity 1 and a "check quantity" mark for the cashier. |
| `POST /pharmacy/work-items/:workItemId/dispensings` | Body gains optional `batchId`. For a stock-kept item, takes stock expiry-first; refuses 409 `OUT_OF_STOCK`, and 409 `STOCK_UNIT_MISMATCH` when `quantityUnit` is not the item's stock unit or the quantity is not whole. Refuses 409 `PAYMENT_REQUIRED` or `PAYMENT_PENDING_CHECK` when pay-before is on for pharmacy and the bill is not paid or deferred (from 0184, not when an HMO pays the bill and its cover is recorded on the medicine's own line: BILL-1, "Medicines, decided"). |
| dispensing reversal | Moves no stock: a reversal corrects the record, and the medicine may never have come back (a wrong-patient report's reversal certainly did not). What does come back to the shelf is counted back with a `count` adjustment. The automatic line that bills the reversed dispensing (the work item's first: the database records it on the line when that dispensing is made) is marked `dispensingReversed` and always cancelled ("Dispensing reversed", by the reversing pharmacist), unpaid, part paid or paid: its unpaid balance comes off what is due, so pay-before never holds up the corrected medicine for it. What was collected beyond the bill's new total is the bill's `refundDueKobo` (the patient's money first) and `coverOverKobo` (a waiver or HMO cover to cancel and record again); while the bill has a refund due, the work item's badge stays (`WorkItemBill.dispensingReversed: true`, `refundDueKobo`) and reads "Refund due". An ORD-12 refill (a later dispensing of the same work item) of a work item with a line on a bill is refused 409 `REFILL_BILLING_NOT_AVAILABLE` and takes no stock, until refills are billed (ORD-12's follow-up); a work item with no line is never refused. A reversal of a dispensing the line does not bill changes no bill. |
| own lab work items (`GET /lab/work-items`, `/:workItemId`) | Gain `bill: WorkItemBill`. |
| lab acceptance of own work (0133) | Adds a line for a priced test to the visit bill. |
| lab specimen collection | Refuses 409 `PAYMENT_REQUIRED` or `PAYMENT_PENDING_CHECK` when pay-before is on for lab and the bill is not paid or deferred (from 0184, never for a referred test marked other than routine, nor for a test whose bill the facility that referred it pays, or an HMO with its cover recorded on the test's own line: "Who pays, and pay-before" above). |

Which bill an automatic line joins: the bill of the patient's open waiting-list entry at this facility; else the bill of the patient's most recent entry closed today; else a new bill with source `pharmacy` or `lab`. A work item gets at most one automatic line (ORD-12's refills, when they ship, add one per fill).

Pay-before is decided only on the server and never refuses when the bill is deferred, the patient is an unknown record, or no line was added for the work item ("Not billed" is never blocked; the cashier is shown the gap).

A Dispense of an item sent automatically and not yet accepted accepts it first (ORD-4), which adds its line. When pay-before then refuses the dispensing, pharmacy-api records that acceptance on its own, so the line stays on the bill for the cashier to collect, and the next Dispense after payment goes through.

#### 10. Online payment (built, switched off)

While `COMMERCIAL_ONLINE_PAYMENT_ENABLED` is `false` (the default everywhere, including QA), both routes answer 404 `ONLINE_PAYMENT_NOT_AVAILABLE` and `onlinePaymentAvailable` is `false`.

- `POST .../online-payment-links` `{ "amountKobo", "email" (optional) }` starts a Paystack transaction with the facility's own Paystack secret key (BILL-14), so the money goes straight to the facility. It answers `{ "authorizationUrl", "reference", "expiresAt" }` for the screen to show as a QR code. The patient's name, Health ID and lines are never sent to Paystack: only the amount, a bill reference and, if given, an email.
- `POST /commercial/paystack/webhook` checks Paystack's `x-paystack-signature` (HMAC-SHA512 of the body with the facility's secret), then verifies the transaction with Paystack's verify call before recording an `online` payment in the facility's open day (or the next one opened). Duplicates are ignored by reference.
- The facility's secret key is stored encrypted in AWS Secrets Manager per facility (key name only in the database), set by Health ID support. There is no screen to enter it in release 1.

### Errors

Messages are what the screen shows. None says "permission".

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | "Check the highlighted fields." |
| 400 | `BILLING_SEARCH_TEXT_NOT_ALLOWED` | "Search by bill number, receipt number or name. Do not type a Health ID or NIN here." |
| 400 | `IDEMPOTENCY_KEY_REQUIRED`, `PURPOSE_OF_USE_REQUIRED` | as ID-6 |
| 403 | `BILLING_NOT_ALLOWED` | "Your role here does not include this. Ask a billing officer or administrator." |
| 403 | `SECOND_PERSON_REQUIRED` | "Another member of staff must do this, not the person who recorded the payment." |
| 403 | `PAYMENT_AT_CASHIER_ONLY` | "Payments here are taken at the cashier." |
| 404 | `BILLING_NOT_AVAILABLE` | "Billing is not switched on at this facility yet." |
| 404 | `BILL_NOT_FOUND`, `CATALOGUE_ITEM_NOT_FOUND`, `PAYMENT_NOT_FOUND`, `SHIFT_NOT_FOUND`, `RECEIPT_NOT_FOUND`, `PATIENT_NOT_FOUND` | "This was not found at this facility." |
| 404 | `HMO_NOT_FOUND` | "This was not found at this facility." (0183: not one of this facility's active HMOs) |
| 404 | `ONLINE_PAYMENT_NOT_AVAILABLE` | "Online payment is not switched on." |
| 409 | `OVERPAYMENT` | "That is more than is due. Enter the amount due or less." |
| 409 | `PAYMENT_METHOD_NOT_ACCEPTED` | "This facility does not take that payment method." |
| 409 | `PAYMENT_NOT_PENDING` | "This transfer has already been checked or cancelled." |
| 409 | `PAYMENT_ALREADY_VOIDED` | "This payment was already cancelled." |
| 409 | `PAYMENT_REQUIRED` | "This bill must be paid first." |
| 409 | `PAYMENT_PENDING_CHECK` | "A transfer on this bill is waiting to be checked." |
| 409 | `BILL_VOID` | "This bill was cancelled." |
| 409 | `BILL_HAS_PAYMENTS` | "This bill has payments. Cancel them first." |
| 409 | `PAYER_LOCKED` | "Money was recorded on this bill, so who pays it cannot change now." (0183) |
| 409 | `PAYER_NOT_REFERRED` | "Only a bill for a referred test can be paid by the facility that referred it." (0183) |
| 409 | `PAYER_DIFFERS` | "This visit's bill has another payer. Leave the payer out, or change who pays that bill first." (0183: more lines for a visit's open bill named another payer) |
| 409 | `LINE_CANCEL_BELOW_PAID` | "More has been paid than the bill would total. Cancel a payment first." |
| 409 | `BILL_NOT_A_COUNTER_SALE` | "Only a counter sale can be put on a Health ID or handed over here." |
| 409 | `TILL_DAY_NOT_OPEN` / `SHIFT_ALREADY_OPEN` / `TILL_DAY_OPEN` | "Open your day first." / "A day is already open here." / "Close the open day first." |
| 409 | `PAY_BEFORE_NOT_AVAILABLE` | "Pay before is not switched on yet." |
| 409 | `EMERGENCY_DEFERRAL_REQUIRED` | "Emergency patients are always served first. This cannot be switched off." |
| 409 | `DEFERRAL_REASON_NOT_AVAILABLE` | "Inpatient billing is not available yet." |
| 409 | `NATIONAL_CODE_NOT_FOUND` / `NATIONAL_CODE_ALREADY_PRICED` | "This code is not on the national list." / "Another item already has this code." |
| 409 | `CATALOGUE_ITEM_EXISTS` / `CATALOGUE_LIMIT` | "An active item already has this name." / "This facility has 5,000 items. Withdraw one first." |
| 409 | `OUT_OF_STOCK` | "Not enough in stock." (with `onHand`, `unit`, `expiredOnHand`) |
| 409 | `STOCK_BELOW_ZERO`, `STOCK_NOT_KEPT`, `STOCK_UNIT_LOCKED`, `STOCK_UNIT_MISMATCH`, `BATCH_EXPIRY_MISMATCH` | "Stock cannot go below zero." / "Stock is not counted for this item." / "The unit cannot change while there is stock." / "Dispense in the item's stock unit." / "This batch number already has another expiry date." |
| 409 | `ALREADY_HANDED_OVER` | "These items were already handed over." |
| 409 | `WALK_IN_QUEUE_NOT_AVAILABLE` | "Sell it at the counter. Queuing outside prescriptions is not available yet." |
| 409 | `REFILL_BILLING_NOT_AVAILABLE` | "Refills of a billed medicine cannot be recorded yet. Ask the prescriber for a new prescription." (pharmacy-api's dispensing: an ORD-12 refill of a work item with a line on a bill, until refills are billed) |
| 409 | `IDEMPOTENCY_KEY_REUSED` | as ID-6 |
| 412 | `VERSION_CONFLICT` | "Someone else changed this. Reload it and try again." |
| 422 | `PRESCRIPTION_REQUIRED` | "This medicine needs a doctor's prescription." |
| 503 | `BILLING_UNAVAILABLE` | "Billing is not available right now." (a database without these migrations, or any other database failure, logged with its SQLSTATE only) |

### Codes and roles

New codes (`auth.permissions`): the point-of-care spec's list, less its two lab codes, plus two new ones:

`billing.settings.manage`, `billing.catalogue.read`, `billing.catalogue.manage`, `billing.bill.read`, `billing.bill.create`, `billing.bill.adjust` (new), `billing.bill.defer`, `billing.payment.record`, `billing.payment.confirm`, `billing.payment.void`, `billing.payment.waive`, `billing.shift.own`, `billing.shift.manage`, `billing.report.read` (new), `pharmacy.walk-in.create`, `pharmacy.stock.read`, `pharmacy.stock.manage`. (`lab.walk-in.create` and `lab.result.share` are not added here; they come with the lab stream.)

New roles (BILL-5), added the 0136 way (rows in `auth.roles` and `auth.role_permissions`) and given to staff through SX-4 (0139) like any role. No licence (like the front desk). `identity.staff_invitable_roles` gains both for hospital and clinic, and `cashier` for pharmacy and laboratory organisations.

| Role | Codes |
|---|---|
| `cashier` (new) | `billing.catalogue.read`, `billing.bill.read`, `billing.bill.create`, `billing.payment.record`, `billing.shift.own` |
| `billing_officer` (new) | the cashier's, plus `billing.bill.adjust`, `billing.bill.defer`, `billing.payment.confirm`, `billing.payment.void`, `billing.payment.waive`, `billing.shift.manage`, `billing.catalogue.manage`, `billing.report.read` |
| `admin`, `org_admin` | `billing.settings.manage`, `billing.catalogue.read`, `billing.catalogue.manage`, `billing.bill.read`, `billing.bill.adjust`, `billing.payment.confirm`, `billing.payment.void`, `billing.payment.waive`, `billing.shift.manage`, `billing.report.read` |
| `receptionist` | `billing.catalogue.read`, `billing.bill.read`, `billing.bill.create`, `billing.payment.record`, `billing.shift.own` (small clinics take money at the desk) |
| `pharmacist` | `billing.catalogue.read`, `billing.bill.read`, `billing.bill.create`, `billing.payment.record`, `billing.shift.own`, `pharmacy.stock.read`, `pharmacy.stock.manage`, `pharmacy.walk-in.create` |
| `lab` | `billing.catalogue.read`, `billing.bill.read`, `billing.bill.create` (from 0182: owner answer 5 of 4 December 2026, number provisional), `billing.payment.record`, `billing.shift.own` |
| `doctor`, `nurse`, `clinician` | `billing.bill.defer` only |

Neither new role gets any `ehr.*`, `identity.patient.read` or clinical code: a cashier sees only what a bill shows. 0131's own-facility opening is not given to them.

SX-1 module keys (`facility-modules.ts`): `billing` ("Payments and receipts": show `billing.bill.read`, act `billing.payment.record`), `priceList` ("Price list": show `billing.catalogue.read`, act `billing.catalogue.manage`), `endOfDay` (show `billing.shift.own`), `pharmacyStock` (show `pharmacy.stock.read`, act `pharmacy.stock.manage`). The role-matrix fixture (`services/identity-api/test/role-matrix.json`) gains the two roles and every changed row, in the same pull request.

### Database design: migrations 0157-0162 (renumbered from 0162-0167 in Backend release I)

All six are written on staging-novu-ci-20261005 at 95fa1e52 (0001-0151 live) and need 0152-0154 applied first only where they say so. Each:

- **takes its locks first, NOWAIT**, and a busy lock is refused 55P03 with a message that begins with its own number ("0158: a table 0158 writes or checks … is busy; nothing was applied"), as 0151 does;
- **checks preconditions** (earlier migrations applied, the columns, functions and triggers it relies on exist with the expected shape and md5, role codes as Release C left them) and refuses 55000 "016n: …" with nothing applied;
- **re-runs idempotently:** applied a second time it finds every object exactly as it made it and raises "016n: already applied" (55000), changing nothing; a partly different object is refused by name;
- **checks itself after:** row counts, grants, RLS forced on every new table, policies, function owners and `search_path`, and the md5 of every function it made;
- **writes audit rows** in `audit.events` as the system actor for what it changes in data (roles and codes added, sealed QA logins), with the migration number and the owner's decision, never a name or address;
- **is rehearsed** by `scripts/tuf-staging-migration-rehearsal.mjs` with `HID_REHEARSAL_LIVE_POINTS=0157,0158,0159,0160,0161,0162`, so Release C's live runtime verifiers (the live tree's `verify-*-runtime.mjs` set, today 12 scripts in identity-api and ehr-api) pass after each one, plus this section's own verifier `services/ehr-api/scripts/verify-patient-billing-runtime.mjs` after 0162;
- comes with a rollback file in `docs/rollback/` that is not in the ledger.

Every new table: `facility_id` on every row, RLS enabled and forced, no runtime role reads or writes the table directly (definer functions do, as 0135's do), `row_version`, `created_at`, idempotency key and `request_sha256` on every command row, and no `DELETE` or `TRUNCATE` (refused by `platform.reject_mutation()`). Money is `bigint` kobo with `check (… >= 0)`.

| No. | Name | What it does |
|---|---|---|
| **0157** | `billing_roles_and_codes` | Creates schema `commercial`. Adds the 17 codes, roles `cashier` and `billing_officer`, and the role rows in the table above. Replaces `identity.staff_invitable_roles` (md5 pinned before and after). Prints, 0136-style, the count of active memberships at real facilities that gain each code (numbers only); there is no stop, because it only adds and every route stays switched off until go-live. Sealed QA step (BILL-17, only where 0123 installed QA Hospital, as 0151): two fictional logins, cashier and billing officer, `pending_reset`, no password. Locks: SHARE ROW EXCLUSIVE on `auth.roles`, `auth.permissions`, `auth.role_permissions`; the 0151 set for the QA step. |
| **0158** | `billing_settings_and_price_list` | `commercial.payment_settings` (one row per facility), `commercial.facility_hmos`, `commercial.tills`, `commercial.catalogue_items` (with the national link and a unique partial index on `(facility_id, national_code_system, national_code) where active`), `commercial.catalogue_item_prices` (cash and per HMO), `commercial.catalogue_events` (every change, append-only), `commercial.number_counters` (`facility_id`, `kind` `bill`/`receipt`, `year`, `next_value`, taken `FOR UPDATE`, so numbers have no gaps). Definer functions for settings and price list. The national-code check reads `ehr.catalog_medicines` and `ehr.catalog_lab_tests` (0149) through a definer function. |
| **0159** | `bills_payments_and_hmo_cover` | `commercial.bills` (`visit_queue_entry_id` unique where not void, `source`, `patient_id` nullable, `deferred_reason`), `commercial.bill_lines` (`work_item_kind` + `work_item_id` unique where not cancelled), `commercial.payments` (method `cash`, `pos`, `transfer`, `waiver`, `online`; `status`; `receipt_number` unique per facility; `till_day_id`; void columns), `commercial.hmo_covers`, `commercial.bill_events` (append-only: every create, line, payment, confirm, void, defer, attach). Totals are kept on `commercial.bills` by the definer functions in the same transaction, under `FOR UPDATE` on the bill, and a post-check function `commercial.bill_totals_agree(bill)` is used by the tests and the rehearsal. Checks: `dueKobo` never below 0, a void row has a reason and a different actor from the recorder, a waiver has a reason. |
| **0160** | `till_days_and_end_of_day` | `commercial.till_days` (scope, membership or till, opened and closed, opening and counted cash, difference, note), a unique partial index for one open day per scope, the void-as-negative entry rule, and the read functions for totals. `payments.till_day_id` gets its foreign key here (added `NOT VALID`, then validated). |
| **0161** | `pharmacy_point_of_care_stock` | `pharmacy.stock_items` (per facility and catalogue item: unit, reorder level), `pharmacy.stock_batches` (batch number, expiry, on hand, unit cost; unique `(facility_id, catalogue_item_id, batch_number)`), `pharmacy.stock_receipts` and lines, `pharmacy.stock_movements` (append-only ledger, signed change, kind, batch, reference to the receipt, adjustment, dispensing or bill line). A definer function `pharmacy.take_stock_expiry_first(...)` locks the item's batches `FOR UPDATE` in expiry order and either takes the whole quantity or refuses `OUT_OF_STOCK`. A post-check proves each batch's on-hand equals the sum of its movements. Counter-sale functions (walk-in counter bill, hand-over). |
| **0162** | `billing_and_stock_hooks` | Triggers, not edits of the applied functions: AFTER INSERT on `ehr.visit_queue` (check-in charge and emergency deferral by triage level, also AFTER UPDATE OF `triage_level`), on `pharmacy.work_item_acceptances` and own `lab.work_items` (automatic lines); BEFORE INSERT on `pharmacy.dispensings` (pay-before gate and expiry-first stock) and on `pharmacy.dispensing_reversals` (the line that bills the reversed dispensing, its work item's first, always cancelled, what was collected for it left as the bill's refund due; a later dispensing's reversal changes no bill; no stock moves); BEFORE UPDATE OF `status` on `lab.specimens` to `collected` (pay-before gate). Each trigger function is SECURITY DEFINER, owned by the migration owner, `search_path = pg_catalog, pg_temp`, and returns at once when the facility has no settings row, so a facility that never uses billing sees no change. Takes ROW EXCLUSIVE NOWAIT on each table it puts a trigger on, then SHARE ROW EXCLUSIVE for `CREATE TRIGGER`, both NOWAIT. Needs 0144 applied; does not need ORD-12's 0154 (with it, a work item's line bills its first fill only, and a refill of a billed work item is refused `REFILL_BILLING_NOT_AVAILABLE`). |

Ola reviews 0161 and 0162 (the pharmacy and lab hooks), and Rahman gives each file the final database check (owner sprint approval, 25 Nov 2026). Each needs the owner's verbatim signature.

### Audit

One row per success or refusal, in `audit.events`, as the codes below. Rows hold ids (bill, line, payment, cover, item, day, batch, patient), amounts in kobo, method, status and outcome. They never hold a name, Health ID, phone, POS RRN, transfer reference, HMO approval code, waiver or void reason text, or `q`.

- Settings and price list: `commercial.settings.read`, `.settings.update`, `commercial.catalogue-item.create`, `.update`, `commercial.catalogue.unpriced.read`.
- Bills: `commercial.bill.list` plus one `commercial.bill.list.shown` per patient shown (as ID-7's lists), `commercial.bill.read`, `.create`, `.line-add`, `.line-cancel`, `.void`, `.defer` (with `by: system` for automatic deferral), `.payer-set` (0183: the kinds from and to and the facility's or HMO's id, never the reference), `.attach-patient` (the Health ID lookup itself is audited by Identity as a patient lookup), `commercial.receipt.print`, `commercial.bill.summary.read`.
- Money: `commercial.payment.record`, `.confirm`, `.void`, `commercial.hmo-cover.record`, `.cancel`, `commercial.online-payment.link`, `.webhook` (accepted or refused, with the reference's sha256 only).
- Lists: `commercial.outstanding.read` plus `.shown` per patient, `commercial.hmo-receivables.read` plus `.shown` per patient when covers are listed.
- Days: `commercial.till-day.open`, `.close`, `.read`.
- Stock: `pharmacy.stock.read`, `.receipt`, `.adjustment`, `.settings`, `.movements.read`, `pharmacy.sale.counter-create`, `.hand-over`, and the existing `pharmacy.dispensing.create` row gains `stockTaken` (batch ids and counts).
- Automatic lines and gates: `commercial.bill.line-add` with `origin`, and a refused dispensing or collection writes the existing refusal row with `PAYMENT_REQUIRED`.

### Notifications

None to patients in release 1: no SMS or email receipts (they wait for the SMS budget and a DPO check). Staff see counts on their pages, not messages: transfers waiting to be checked (Payments), days left open (End of day), low and expiring stock (Stock). A day closed with a cash difference over ₦5,000 logs `commercial.till_day.difference_high` with the facility id and the amount only. When the staff inbox exists (ORD-11 or its successor), these become inbox notices.

### Website screens (health repo, Akos's design)

The pages already exist. Lekan wires them; nothing is designed from scratch. Paths are under `apps/patient-web/src/ehr-blue/`.

| Design screen (existing) | Live page after this ships | Routes | Change |
|---|---|---|---|
| Finance › Patient billing sample (`departments/sample/finance.tsx`, catalogue `frame/sample/catalog.ts` billing module) | Payments (`departments/commerce/Payments.tsx`) with Take payment and Receipt | bills, payments, receipt, defer, void | Replace the sample's Issue invoice, Record simulated payment, Refund and Void invoice with the live page. "Refund" is Void payment with "Refund: …". The sample's "Insurance" payment becomes HMO cover. Add a source filter value "Visit" and the "HMO to pay" line. |
| Take payment drawer (`TakePayment.tsx`) | changed (cover per line) | `POST .../payments` | **Needed before Billing is served, even at QA or demo facilities:** for HMO cover and waiver, a line picker (live lines only, each showing what is left of it: its total less `hmoCoveredKobo` and `waivedKobo`) that sends `billLineId` and caps the amount at that and at `dueKobo`; the waiver per line, not `amountKobo: due` for the whole bill; the HMO price guide per chosen line. Without it the server answers 400 `VALIDATION_FAILED` (`field: billLineId`). Also: HMO shows "Recorded as owed by the HMO, not paid"; the optional paper receipt number; methods not in settings hidden (as built). |
| Receipt (`Receipt.tsx`) | as built | `GET .../receipt` | Show `healthIdLast4` only; print "Cancelled" on a voided payment; print the paper receipt number when present. |
| Bill badge (`BillBadge.tsx`) on pharmacy and lab queues | as built | work items' `bill` | Add "Bill follows" for `unknown_patient`. |
| Settings › Service catalogue sample (`departments/sample/admin.ts`, `servicesSample`) | Price list (`PriceList.tsx`) | catalogue items | Remove the sample; Service catalogue opens the Price list filtered to Services (BILL-2). Add the national-code picker (ORD-7 search) and "Not on the price list". |
| Finance › End of day (`EndOfDay.tsx`) | as built | shifts | Show waivers and HMO cover apart from cash; require a note when the difference is not 0. |
| Settings › Payment setup (`PaymentSetup.tsx`) | as built | payment settings | Add the check-in charge item; show pay-before switches disabled with "Not switched on yet" while `payBeforeAvailable` is false; keep Emergency always ticked and disabled. |
| Outstanding balances (no screen yet) | a new tab on Payments, built from the Payments list design | outstanding, hmo-receivables | Two tables: "Patients who owe" and "HMOs that owe". |
| Home billing cards (`home/dashboardCards.tsx` PatientBillingCard, `home/adminCards.tsx` HomeBillingCard) | live | bills/summary | Read the summary instead of sample totals, for the roles in `RoleDashboard.tsx` `BILLING_ROLES`. |
| Pharmacy Sell and Sales (`departments/pharmacy/Sell.tsx`, `Sales.tsx`) | as built | walk-in orders (counter), hand-over, bills `date=` | Disable "Send to the queue" with the 409 text; remove the photo upload until it ships. |
| Pharmacy Stock and Receive stock (`Stock.tsx`, `ReceiveStock.tsx`) | as built | stock routes | Add "Stock settings" (unit, reorder level) per item, and the expired count. |
| Roles (`frame/sampleAccess.ts`, `onboarding/roleTemplates.ts`) | SX-4 Staff page | SX-4 | Map the design's Cashier and Billing Officer to `cashier` and `billing_officer`. |
| Insurance & Claims and Policies samples | stay samples | none | Release 2. |

`commerce/served.ts` opens the pages at a facility when the bills route answers anything but 404; `packages/contracts/src/registry.ts` moves the served entries from proposed to served. Staff words: "NIN Verified" / "NIN Not Verified" where a patient card shows; no "permission" wording; Lagos time on every date.

**Before this ships:** the pages stay at the four demo facilities only, as `served.ts` already does, and show `NotSwitchedOn` on 404.

### Tests

- **Database suite** `services/ehr-api/test/database/patient-billing.integration.sql` on a throwaway local PostgreSQL cluster with fictional data: every refusal above; totals agree after every command (`bill_totals_agree`); concurrent payments on one bill (two sessions) never overpay; receipt and bill numbers have no gaps under concurrency and across a year change; a void by the recorder is refused; HMO cover never reaches paid or the day's totals; one open day per scope; closed days never change; expiry-first across three batches, expired batches skipped, `OUT_OF_STOCK` takes nothing; batch on-hand equals the sum of movements; a reversal moves no stock and always takes its line off the bill (never-paid, part-paid, paid, HMO-covered and waived), leaving only what was collected beyond the bill as refund due or cover over the bill, and pay-before lets the corrected medicine through once its own price is paid; a refill of a billed work item is refused and takes no stock, and a second dispensing that is not the line's changes no bill when reversed; an anonymous walk-in lab bill; a temporary table the runtime made first with the outstanding list's old name fires nothing; a prescription-only medicine never leaves through the bill routes or a hand-over without its prescriber; no line on a sale handed over; a sale of free items is paid as made and handed over; a payment during a day close is refused (two sessions); triggers do nothing at a facility with no settings; emergency (triage 1-2) and unknown patients are deferred and never gated; RLS: another facility's bill is invisible; each migration's NOWAIT refusal, precondition refusal and "already applied" re-run.
- **Role matrix:** `role-matrix.spec.ts` and `facility-modules.spec.ts` with the two roles and the four module keys.
- **Service specs:** ehr-api `commercial` module (routes, validation, idempotency, purpose, `q` refusals, audit rows), pharmacy-api stock, counter sale and the dispensing changes.
- **Runtime verifier** `services/ehr-api/scripts/verify-patient-billing-runtime.mjs` (boots ehr-api and pharmacy-api as their runtime roles): a QA cashier opens a day, a check-in makes a visit bill, a pharmacist accepts a priced prescription, the cashier takes POS and cash, a billing officer voids one, an HMO cover is recorded, the pharmacist dispenses expiry-first, a counter sale is handed over, the day closes with a difference and a note. Added to the rehearsal after 0162.
- **Rehearsal:** `HID_REHEARSAL_LIVE_POINTS=0157,0158,0159,0160,0161,0162` with Release C's live tree: every live verifier passes at every point.
- **Health repo:** the commerce pages' tests against the served shapes (Lekan), including the HMO cover and `visit` source.

### Clinical lead items (before real patients)

- BILL-3: serve emergency and unknown patients now, bill later, always; and which of 0135's five triage levels count as an emergency (built as 1 and 2).
- Switching pay-before on for pharmacy and lab at any real facility (`COMMERCIAL_PAY_BEFORE_ENABLED`).
- That a dispensing in a unit other than the stock unit is refused rather than converted (BILL-12).
- The department's checklist before the owner's go-live (owner sprint approval, 25 Nov 2026).

### DPO and legal items

- How long bills, receipts and payment records are kept, under NDPA minimisation against tax-record retention [verify the period]. Built as: never deleted; to be decided before go-live.
- Cashiers see bill line names, which can reveal a test or medicine. Recommended: show the names (patients need their charges explained), list cashiers under the facility's staff notice, and review the sensitive-test list (the patient record chat's) for masking on lists in a later release.
- Receipts print the patient's name and the last four characters of the Health ID only.
- A counter sale put on a Health ID: a patient lookup, audited; no clinical record is made.
- Paystack (BILL-14): the facility's own merchant agreement; Health ID sends only the amount, a bill reference and an optional email; a data-processing note for the facility. Needed before `COMMERCIAL_ONLINE_PAYMENT_ENABLED` is switched on anywhere.
- Release 2 (claims to HMOs and NHIA) needs its own DPIA addendum and patient notice; nothing in release 1 sends anything to an HMO.

### Depends on

- 0135 (waiting list: the visit), 0144 (ORD-4 acceptance), 0145 (ID-7 unknown patients), 0133 (own pharmacy and lab work), 0149 (ORD-7 lists, for the national link; empty until signed), 0139 (SX-4, to give the new roles), 0136 and SX-1 (role table, module keys, fixture), SX-9 (staff names on payments).
- 0151 and 0123 (sealed QA logins).
- 0154 (ORD-12 refills), if merged first: lines by fill.
- The Appointments department (Phase 1): its check-in calls 0135, so the check-in charge works for booked patients too.
- Ola: pharmacy and lab hooks review; Lekan: the screens; Rahman: final database check of 0157-0162.

### Target

Release D, Phase 1 (Backend release I, with ED-1). Size **XL**: six migrations (0157-0162, booked as 0162-0167), about 35 routes across ehr-api and pharmacy-api, the gateway change, and the screens' wiring.

## ED-1: Emergency department board and triage (planned, Release D, needs a migration: yes)

Department: Emergency department board (the roadmap's 20th department, added although it was not surveyed; surveyed for this section on 25 Nov 2026). Gap map item F1. It is where ambulance handovers and emergency admissions enter.

Status: planned, not live.

Surveyed before writing:
- health `apps/patient-web/src/ehr-blue/clinical/emergency/EmergencyWorkspace.tsx` (origin/main 4cd9639c). The page is `partial`: emergency access (break-glass) and the read-only emergency summary are live; the board ("New board entry", list, record) is the sample engine's and shows only at the four demo facilities.
- The sample board: `clinical/sample/definitions.ts:174-184` and `frame/sample/catalog.ts:557-585`. Fields Presenting complaint, Triage priority (free text) and Assigned clinician. Statuses `arrived` -> "Record assessment" -> `assessed` -> "Record disposition" (Disposition, Follow-up) -> `completed`. One fictional seed row (`clinical/sample/seed.ts:248-250`). The design gives it to doctors only (`frame/sampleAccess.ts:14-16,38`).
- The Triage & Vitals page: `clinical/triage/NewTriage.tsx:37,116-130`. Vitals are live; its Priority (Routine, Urgent, Emergency) is a marked sample that is never sent.
- The live waiting list: 0135 (EHR-C7) and `departments/waiting/waitingRules.ts:83-96`, which already shows the five live levels ("Level 1: most urgent" to "Level 5: not urgent").

### What staff get

- **The board.** One screen per facility with three columns:
  - **Waiting**: arrived, in triage, or triaged and ready to be seen;
  - **Being seen**: with a nurse, clinician or doctor;
  - **Disposition**: a decision is recorded (home, admission requested, referred out) and the patient has not yet left the department.
  Within each column, patients are listed most urgent first (triage level 1 to 5, then no level), then by arrival time. Each card shows the time in the department.
- **Arrival.** The front desk, a nurse, a clinician or a doctor puts a patient on the board: from a staff search, as this facility's own patient, or as a new unknown patient (ID-7, live since 0145). The arrival records how the patient came (walk-in, ambulance, brought by the public, police, referred, other).
- **Triage on arrival.** A nurse, clinician or doctor sets the triage level, on the live five-level scale of the waiting list (0135). There is no second scale. A short presenting complaint can be recorded with it. Vital signs are recorded on the patient's visit as today (Triage & Vitals).
- **Being seen.** "Start care" moves the patient to Being seen and puts the member down as the one seeing them. The visit itself is the usual emergency visit (EHR-C1, `encounterType: "emergency"`), opened under the usual chart access, and is then linked to the board.
- **Disposition.** A clinician or doctor records the outcome: discharged home, admission requested, referred out, sent to outpatients, left before being seen, left against medical advice, or died. "Left the department" then takes the patient off the board.
- **Admission request.** Recorded on the board with the receiving department and the admitting doctor. Wards (ADT) are not built yet, so the patient stays in the Disposition column, marked "Waiting for admission", until staff select "Left the department". ADT adopts these requests when it ships.
- **Unknown patients.** "New arrival" offers "Unknown patient". It makes an ID-7 record and puts it on the board in one screen. The card shows "Unknown patient U-0007" and "Estimated age" until the record is identified; then the real name shows by itself.

Not in this release: a public display mode, timers or alerts on waiting time, ambulance pre-alerts and the dispatch link (Ambulance dispatch adds it), ED billing (point-of-care billing B3), structured assessment forms, a death certificate, staff notifications (gap F2), and offline use.

### Decisions taken at the recommended option (not yet answered by the owner)

| Question | Built with | The other option |
|---|---|---|
| Q-ED-1 One list or two | **A**: an ED patient is a row of the live waiting list (0135) plus an ED record. Stage, triage level and assignee stay on the waiting-list row, so there is one place for each fact and no patient is lost between two lists | B: a separate ED queue table with its own stages |
| Q-ED-2 Who uses the board | **A**: the front desk puts patients on the board and sees it (without the complaint); nurses also triage and move patients; clinicians and doctors also record the disposition (role table below) | B: the design's mapping: doctors only |
| Q-ED-3 Patients found by emergency search | **A**: a member who found the patient by emergency search (0132) and holds an active break-glass grant for them at this facility may put them on the board (basis `emergency`). The board gives no chart access | B: only a staff search or this facility's own patient; anyone else is registered as an unknown patient (ID-7) |
| Q-ED-4 Presenting complaint on the board | **A**: a short complaint (0-120 characters), shown only to nurses, clinicians and doctors on the board. The front desk never sees it | B: no complaint on the board; it lives only in the visit's chief complaint |
| Q-ED-5 Disposition in one or two steps | **A**: two steps. The decision moves the patient to Disposition, and "Left the department" closes it. Left before being seen, left against medical advice, died, and sent to outpatients close at once | B: one step: every decision closes at once |
| Q-ED-6 Admission request before wards exist | **A**: the request is stored on the ED record (receiving department, admitting doctor). The patient waits in Disposition until handed over. ADT adopts the open requests when it ships | B: no admission request until ADT ships; the outcome is recorded as "referred out" or on paper |
| Q-ED-7 Writing care for a patient who cannot consent and is not this facility's own | **A**: unchanged in this release. Break-glass stays read only. If the patient cannot be identified, staff make an unknown record (ID-7), which is this facility's own, and merge it later (ID-8) | B: a new emergency write basis. That is an identity and consent change for its own section, with Rahman and the DPO |

**Not a choice: the triage scale.** The board reuses the waiting list's live `triage_level` (1 most urgent to 5) and its words. 0135 shipped this scale as an owner default without clinical sign-off. **The clinical lead must sign off the five-level scale** (retroactively for the waiting list) before real patients use the board. The Triage & Vitals page's sample priority (Routine, Urgent, Emergency) is replaced by the same five levels, not mapped onto them.

### How a patient gets onto the board

0135's `ehr.visit_queue_check_in` accepts only a direct-care search `matchRef` (0132, 10 minutes) or this facility's own patient (0131). An emergency search's `matchRef` never checks in. Route 1 below keeps both of those ways and adds one more (Q-ED-3):

1. **A staff search.** A `matchRef` from this member's own direct-care staff search in the last 10 minutes at this facility. Basis `search`.
2. **This facility's own patient.** A `patientId` with 0131's basis. This includes every unknown record made at this facility (0145's `created_here`). Basis `own_facility`.
3. **An emergency search (Q-ED-3).** A `matchRef` from this member's own emergency search (0132, purpose `emergency`), sent with `X-Purpose-Of-Use: emergency`, while this member holds an active, unexpired break-glass grant for that patient at this facility (`identity.consent_grants`, scope `break_glass`). Basis `emergency`.
   - The board card shows what the emergency search card already showed this member (name, sex, date of birth, last 4 characters of the Health ID).
   - The board stays on after the grant ends, because the patient is still in the department. The chart still needs a grant.
   - Rahman (identity) and the DPO review this basis before 0163 is signed. With option B, the one change is that route 1 refuses an emergency `matchRef`.

Anything else answers 403 `ED_ARRIVAL_NEEDS_SEARCH`, the same answer for every reason (as `CHECK_IN_NEEDS_SEARCH`).

The arrival takes 0135's advisory lock (`visit-queue:<facility>:<patient>`) and respects its one-open-row index:
- If the patient is not on the waiting list, a waiting-list row and an ED record are made together. Outcome `arrived`.
- If the patient is already on the outpatient waiting list, that row is moved to the board (an ED record is added to it). Outcome `moved_from_waiting_list`.
- If the patient is already on the board, that record is answered. Outcome `already_on_board`.

A board patient still appears on the waiting list (0135 is unchanged), marked "Emergency department" (see "The waiting list" below).

### Routes

All routes are under `/api/v1`. Staff routes need `X-Facility-Id` and `X-Purpose-Of-Use: direct-care`. The one exception is route 1 with an emergency `matchRef`, which sends `emergency`. Every write needs an `Idempotency-Key`; a replay with the same body answers the first answer with `"replayed": true`.

No Health ID or NIN appears in any path, query, body or answer. Patients are named by UUID, ED records by UUID, and new arrivals by a search card's `matchRef`.

Until the owner's go-live, the service flag `ED_BOARD_ENABLED` (ehr-api) is off in production. With the flag off, every route below answers 503 `ED_BOARD_NOT_AVAILABLE`. It is one switch for the whole ehr-api: it does not look at the facility. Production is the one deployment (it has no separate staging backend) and serves the sealed demo and QA facilities beside the real ones (0098), so the flag cannot be on for the demo and QA facilities alone. They get the board at the go-live, with every other facility. The flag is on only for local development and tests.

**The board card** (every answer):

```json
{ "attendanceId": "uuid", "entryId": "uuid", "patientId": "uuid", "fullName": "Tunde Boardone",
  "recordKind": "standard", "unknownLabel": null, "sex": "male", "dateOfBirth": "1984-03-09",
  "dateOfBirthEstimated": false, "healthIdLast4": "BB33", "chartBlocked": false,
  "arrivalBasis": "search", "arrivalMode": "ambulance", "arrivedAt": "2026-12-03T08:10:00.000Z",
  "minutesInDepartment": 42, "column": "waiting", "stage": "ready", "triageLevel": 2,
  "triagedAt": "2026-12-03T08:16:00.000Z", "triagedByMembershipId": "uuid",
  "presentingComplaint": "Fall from motorcycle, left leg pain", "complaintHidden": false,
  "assignedMembershipId": null, "encounterId": null, "status": "open", "disposition": null,
  "leftAt": null, "rowVersion": 3 }
```

- `recordKind`: `standard` or `unknown` (0145). For `unknown`, `fullName` is `"Unknown patient U-0007"` and `unknownLabel` is `"U-0007"`. The placeholder name is never shown as a name.
- `arrivalBasis`: `search`, `own-facility` or `emergency` (EHR-C7's spelling).
- `arrivalMode`: `walk_in`, `ambulance`, `brought_by_public`, `police`, `referred` or `other`.
- `column`: `waiting` (stage `waiting`, `triage` or `ready`), `being_seen` (stage `with_clinician`), `disposition` (status `decided`) or `closed`.
- `stage`, `triageLevel`, `assignedMembershipId`: the waiting-list row's own fields (0135).
- `presentingComplaint`: `null` with `complaintHidden: true` for a member without `ehr.ed.triage` (the front desk). Otherwise the text, or `null` with `complaintHidden: false` when none was recorded.
- `status`: `open`, `decided` (disposition recorded, still in the department) or `closed`.
- `disposition`: `null`, or `{ "outcome", "decidedAt", "decidedByMembershipId", "admitToDepartmentCode", "admittingMembershipId", "referredToFacilityName" }`.
- `outcome`: `discharged`, `admit_requested`, `referred_out`, `sent_to_outpatients`, `left_before_seen`, `left_against_advice` or `died`.
- `chartBlocked`: as EHR-C7.
- Staff names come from the staff names list (SX-9, `GET /identity/facility-staff-names`), as on the waiting list.

**1. `POST /ehr/ed-attendances`**: put a patient on the board.

```json
{ "matchRef": "psr_…", "arrivalMode": "ambulance", "arrivedAt": "2026-12-03T08:10:00.000Z",
  "triageLevel": 2, "presentingComplaint": "Fall from motorcycle, left leg pain" }
```

| Field | Rule |
|---|---|
| `matchRef` or `patientId` | exactly one (see "How a patient gets onto the board"). Both or neither: 400 `ED_ARRIVAL_NEEDS_ONE_PATIENT` |
| `arrivalMode` | required, from the list above |
| `arrivedAt` | optional, ISO UTC. Left out: now. No more than 6 hours in the past and never in the future |
| `triageLevel` | optional, 1-5. Only with `ehr.ed.triage` |
| `presentingComplaint` | optional, 1-120 characters, trimmed, with no control characters. Only with `ehr.ed.triage` |

Answer `201 { "outcome": "arrived" | "moved_from_waiting_list" | "already_on_board", "attendance": card, "replayed": false }`. With `already_on_board`, the triage fields of the body are not applied (the screen shows the existing card).

**2. `GET /ehr/ed-board[?includeClosedToday=true]`**: the board.
- This facility's open and decided ED records, and with the flag also those that left the department today (Lagos day), whenever they arrived.
- Answer `{ "items": [card], "counts": { "waiting": 4, "beingSeen": 2, "disposition": 1 }, "hasMore": false, "limit": 200 }`. Sorted by column, then triage level (1 first, no level last), then arrival time.
- The screen reads it again every 30 seconds while shown, as the waiting list does.

**3. `GET /ehr/ed-attendances/:attendanceId`**: one card plus `history`. Each history entry is `{ kind, at, byMembershipId, fromStage, toStage, triageLevel, outcome, reason, complaintChanged }`.
- `kind` is `arrived`, `moved_from_waiting_list`, `triaged`, `moved`, `visit_linked`, `disposition`, `disposition_changed`, `left`, `cancelled` or `closed_on_waiting_list`.
- The complaint text is never in the history. A triage entry says only that a complaint was recorded or changed (`complaintChanged`).
- `reason` is the free text of a cancel or a changed disposition (8-500 characters), shown only to members who hold `ehr.ed.triage`, as the complaint is. For the front desk it is always `null`, even for a cancel the desk made (Rahman, #337 7175564791, nit "The front desk"; the card's `complaintHidden: true` tells the screen that both are hidden).

**4. `POST /ehr/ed-attendances/:attendanceId/triage`**: body `{ "expectedRowVersion", "triageLevel": 1-5, "presentingComplaint"? (null clears) }`.
- Needs `ehr.ed.triage`. Only while `open`.
- Sets the waiting-list row's `triage_level`. From stage `waiting` or `triage`, it moves the stage to `ready`. Records who triaged and when.
- Triage again is allowed; every change is kept in the history.

**5. `POST /ehr/ed-attendances/:attendanceId/move`**: body `{ "expectedRowVersion", "stage"?: "waiting" | "triage" | "ready" | "with_clinician", "assignedMembershipId"? (null clears) }`, at least one change.
- Needs `ehr.ed.triage`. Only while `open`.
- The assignee follows 0135's rule (an active nurse, clinician or doctor here: `ehr.encounter.write` and `ehr.note.write`).
- "Start care" on the screen sends `stage: "with_clinician"` and the member's own membership id.

**6. `POST /ehr/ed-attendances/:attendanceId/visit`**: body `{ "expectedRowVersion", "encounterId" }`. Links the visit.
- Needs `ehr.ed.triage`. While `open` or `decided`; a linked visit can be replaced by another, and the change is kept in the history.
- The visit must be this patient's, at this facility, not `cancelled` or `entered_in_error`, and either started no earlier than one hour before `arrivedAt`, or still open (planned, in progress or on hold, not imported from paper) and started earlier on the arrival's Lagos day. The second case is EHR-C1's one open visit of the day, which the screen's request reuses: a patient moved from the outpatient waiting list, or back in the department later the same day. Anything else answers 400 `ED_VISIT_INVALID`, the same for every reason.
- The screen gets the visit from EHR-C1 (`POST /ehr/patients/:patientId/encounters`, `encounterType: "emergency"`, `reuseOpenVisit: true`), after the chart opens under the usual access. The link reads no clinical content and answers none.

**7. `POST /ehr/ed-attendances/:attendanceId/disposition`**: body `{ "expectedRowVersion", "outcome", "admitToDepartmentCode"?, "admittingMembershipId"?, "referredToFacilityName"?, "reason"? }`.
- Needs `ehr.ed.disposition`. From `open`. Also from `decided`, to change the decision; then `reason` (8-500 characters) is required.
- `admit_requested` needs `admitToDepartmentCode`: one of this facility's profile departments (section 43.6 codes) other than `emergency`. `admittingMembershipId` is optional (an active doctor or clinician here).
- `referred_out` takes an optional `referredToFacilityName` (2-120 characters). Referrals between facilities come later.
- `discharged`, `admit_requested` and `referred_out` make the status `decided`. The patient stays in the Disposition column.
- `left_before_seen` and `left_against_advice` close at once: waiting-list stage `left`.
- `died` closes at once: waiting-list stage `finished`. No death certificate and no notice of any kind.
- `sent_to_outpatients` closes the ED record only. The waiting-list row stays open at stage `waiting`, with its triage level and nobody down to see the patient (the ED clinician has handed over), so the patient is back on the outpatient waiting list.
- Recording a disposition never completes or changes the visit. The clinician completes it as today (EHR-C5), with the follow-up plan in the visit's note.

**8. `POST /ehr/ed-attendances/:attendanceId/leave`**: body `{ "expectedRowVersion" }`. "Left the department".
- Needs `ehr.ed.triage`. Only while `decided`.
- Closes the ED record and the waiting-list row (stage `finished`).
- For `admit_requested`, the screen says "Handed over to the ward". When ADT ships, its admission closes the record instead.

**9. `POST /ehr/ed-attendances/:attendanceId/cancel`**: body `{ "expectedRowVersion", "reason": "8-500 characters" }`. For an arrival made in error.
- Needs `ehr.ed.arrive`. Only while `open`, with no visit linked and no disposition.
- Only the ED record closes. The waiting-list row stays open in every case, because an outpatient check-in may have claimed it since the arrival (0135's check-in answers `already_open` with that row, APPT-1's `already_on_list`), and one member's cancel must not undo another's check-in (Rahman, #337 7175564791 item 1).
  - If the patient was moved from the outpatient waiting list, the row is put back as it was before the move: its stage, triage level, assignee and stage time, which the ED record keeps from the move.
  - If the arrival made the row, it goes back to `waiting` with no triage level and nobody down to see the patient.
  - The answer's card shows the row's stage, so the screen says: "The patient is still on the outpatient waiting list. Cancel them there if they are not waiting." The audit row says `waitingListRowKept: true`.
- The record is kept, never deleted.

**The waiting list.** EHR-C7's routes are unchanged. Its card gains `edAttendanceId` (`null`, or the open or decided ED record's id), read through a new helper beside 0145's `ehr.visit_queue_record_kinds`. The waiting-list page marks those rows "Emergency department" and links to the board.

While a row has an open or decided ED record, its stage, triage level, assignee and close belong to the board. The waiting list's update answers 409 `VISIT_QUEUE_ON_ED_BOARD` for it, for every role, and the waiting list's card offers no next step or Change form for it, only the link to the board. So the ED record's row version covers every field the board writes, the triage on the board is the only triage, with who did it in the history, and the board's roles, reasons and cancel rule cannot be gone around on the waiting list. The one exception is 0145's cancel of an unknown record, which makes the patient inactive and cancels the row; the ED record then closes too, with history kind `closed_on_waiting_list`.

All of this holds while `ED_BOARD_ENABLED` is on. If the owner switches the board off after use (the kill switch), the waiting list treats its patients' rows as ordinary rows: no ED link on the card, and finish, cancel, close and Change work again. Each such change closes the row's ED record with history kind `closed_on_waiting_list` and an audit row marked `boardOff`, so nothing is stuck while the board is off and nothing the waiting list did is overwritten when it is switched on again.

### Errors

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | "Check the highlighted fields." (unknown field, length or time outside the rules, unknown arrival mode or outcome) |
| 400 | `ED_ARRIVAL_NEEDS_ONE_PATIENT` | "Choose one patient: from a search result or from this facility's patients." |
| 400 | `ED_ARRIVAL_TIME_INVALID` | "The arrival time can be up to 6 hours ago, and not in the future." |
| 400 | `ED_TRIAGE_INVALID` | "Choose a triage level from 1 to 5." |
| 400 | `ED_NOTHING_TO_CHANGE` | "Choose a stage or who will see the patient." |
| 400 | `ED_ASSIGNEE_INVALID` | "Choose a nurse, clinician or doctor who works at this facility." |
| 400 | `ED_VISIT_INVALID` | "Choose a visit of this patient at this facility, started for this arrival." |
| 400 | `ED_ADMIT_DEPARTMENT_INVALID` | "Choose a department of this facility to admit the patient to." |
| 400 | `ED_REASON_REQUIRED` | "Say why in at least 8 characters." (change of disposition, cancel) |
| 400 | `PURPOSE_OF_USE_REQUIRED`, `IDEMPOTENCY_KEY_REQUIRED` | as EHR-C7 and ID-6 |
| 403 | `ED_BOARD_NOT_ALLOWED` | "Only the front desk, nurses, clinicians and doctors of this facility can use the emergency board." |
| 403 | `ED_TRIAGE_NOT_ALLOWED` | "Only nurses, clinicians and doctors can triage, record a complaint or move patients on the board." |
| 403 | `ED_DISPOSITION_NOT_ALLOWED` | "Only clinicians and doctors can record where the patient goes next." |
| 403 | `ED_ARRIVAL_NEEDS_SEARCH` | "Search for the patient first, then add them to the board. A search result can be used for 10 minutes." |
| 404 | `ED_ATTENDANCE_NOT_FOUND` | "This patient is not on this facility's emergency board." (also another facility's record) |
| 409 | `ED_ATTENDANCE_CLOSED` | "This patient has left the emergency department. Add them again if they are back." |
| 409 | `ED_ATTENDANCE_DECIDED` | "A decision is already recorded for this patient. Change the decision, or select Left the department." |
| 409 | `ED_ATTENDANCE_NOT_DECIDED` | "Record where the patient goes next first." |
| 409 | `ED_CANCEL_NOT_ALLOWED` | "This arrival already has a visit or a decision, so it cannot be cancelled. Record where the patient goes next instead." |
| 409 | `IDEMPOTENCY_KEY_REUSED` | as ID-6 |
| 412 | `ED_VERSION_CONFLICT` | "Someone else changed this patient's place on the board. Reload it and try again." |
| 503 | `ED_BOARD_NOT_AVAILABLE` | "The emergency board is not available yet." (flag off, or a database without 0163) |

Staff screens show the message and never the word "permission".

### Roles and access codes

Four new codes. Every ED function also needs 0135's pair, `ehr.encounter.read` and `ehr.encounter.write`, which all four roles below already hold.

| Backend role | `ehr.ed.read` | `ehr.ed.arrive` | `ehr.ed.triage` | `ehr.ed.disposition` | Design role it stands for |
|---|---|---|---|---|---|
| `receptionist` | yes | yes | no | no | Receptionist (the design gives none; the front desk registers arrivals) |
| `nurse` | yes | yes | yes | no | Nurse (the design gives none; nurses triage) |
| `clinician` | yes | yes | yes | yes | Doctor's clinical grant |
| `doctor` | yes | yes | yes | yes | Doctor, Consultant, Medical Director (view, create, edit, assign, sign) |
| `admin`, `org_admin` | no | no | no | no | Hospital Admin and Owner: no clinical board |
| `lab`, `pharmacist`, others | no | no | no | no | — |

SX-1 (`services/identity-api/src/auth/facility-modules.ts`) gains the area `emergencyBoard`, "Emergency department board": shown with `ehr.ed.read`, used in full with `ehr.ed.arrive`, `ehr.ed.triage` and `ehr.ed.disposition`.

### Database design

Two migrations, **0163 and 0164** (booked as 0168 and 0169; numbers are given at integration, in release order: after 0152-0153 ORD-9, 0154 ORD-12 refills, APPT-1's 0155-0156 and BILL-1's 0157-0162; they ship with BILL-1 in Backend release I). Each needs the owner's verbatim signature, Rahman's final database check and an independent agent review.

**Release order** (Rahman, #258 7175579690, accepted in 7177085826): 0154, APPT-1, BILL-1, then ED-1, one department per release, each built on a staging that holds the one before (the owner, 1 December 2026: "approve several departments per release", so BILL-1 and ED-1 ship together in Backend release I, BILL-1 first). 0163 and 0164 are proved on 0001-0153 alone, after APPT-1's 0155-0156, and after BILL-1's 0157-0162 as well.

Both files follow 0147, 0150 and 0151:
- the whole file is one `do` block, so nothing applies if any part raises;
- locks are taken first, NOWAIT, tried 50 times 100 ms apart. If this transaction already holds an earlier file's blocking locks, there is one try and no sleep. A busy refusal raises 55P03 beginning "0163: " (or "0164: ") and ending "run the release again at a quieter time";
- preconditions are catalog reads that raise 55000 and apply nothing: markers only of the earlier files whose objects the file uses (#258, 7168672285 item 3; for 0163, 0145's), and the md5 of each function body the file calls or replaces. 0163 also pins the two waiting-list writers its guard and mirror run inside: 0135's `ehr.visit_queue_check_in` and 0145's `identity.decide_unknown_patient`;
- running the file again on a database where it is applied raises "0163: already applied" and changes nothing; any half state raises "0163: the schema is not in the reviewed state";
- post-checks in 0148's and 0152's form compare the tables, the role table and the pinned bodies afterwards. For 0163 they cover:
  - the owners of the tables, the history's sequence and the 18 functions, and that no other role holds a grant on any of them except the entry points' EXECUTE;
  - row-level security enabled and not forced, with no policy;
  - each trigger's events, `UPDATE OF` columns, `WHEN` condition, arguments, function and enabled state;
  - each function's SECURITY DEFINER setting, volatility and body (md5);
  - the validated basis CHECK;
  - no waiting-list row written;
- audit rows are written as the system actor;
- the file updates `runtime-grants.sql` and the declaration in `config/production-schema-compatibility.json` (which stays unsigned until the owner signs).

**0163 Emergency department board: records, arrival, triage and disposition.**
- `ehr.ed_attendances`, one row per arrival:
  - who and where: facility, organization, patient, `visit_queue_entry_id` (the waiting-list row; unique while open or decided);
  - arrival: `arrival_basis` (`search`, `own_facility` or `emergency`), `arrival_mode`, `arrived_at`, `arrival_day` with a CHECK that it equals the Lagos day of `arrived_at` (as 0135's `queue_day`), `moved_from_waiting_list`;
  - triage: `presenting_complaint` (1-120), `triaged_at`, `triaged_by_membership_id`. The level itself stays on `ehr.visit_queue.triage_level`;
  - care: `encounter_id` (references `ehr.encounters`, optional);
  - outcome: `status` (`open`, `decided`, `closed`), `disposition_outcome`, `admit_to_department_code` (checked by `identity.facility_department_codes`, never `emergency`), `admitting_membership_id`, `referred_to_facility_name` (2-120), `decided_at`, `decided_by_membership_id`, `left_at`, `closed_via` (`board`, `disposition`, `cancel` or `waiting_list`);
  - CHECKs: a disposition exactly when `decided` or closed by disposition; an admission department exactly for `admit_requested`; `left_at` exactly when `closed`;
  - `arrived_by_membership_id`, `updated_by_membership_id`, `updated_at`, `row_version`.
  - Indexes: (facility, status, arrived_at) where not closed; (facility, arrival_day) where closed; (patient); (visit_queue_entry_id) unique where not closed; (facility, status) where `disposition_outcome = 'admit_requested'` (for ADT later).
- `ehr.ed_attendance_events`: one row per arrival, move, triage, link, disposition, leave, cancel or mirrored close.
  - It holds the kind, the from and to stage, the triage level, whether the complaint changed (never its text), the outcome, the reason (8-500 for a change of disposition and cancel; route 3 shows it only to members who hold `ehr.ed.triage`), the actor, and when.
  - It also holds the `Idempotency-Key` with the request's SHA-256 (unique per membership and key).
  - Triggers refuse any update, delete or truncate, even by the owner.
- Both tables have row-level security enabled (not forced, the same exception as 0135's `ehr.visit_queue`) and no policy or privilege for any runtime role. Only the functions read or write them, as their owner (0135's rule).
- The history's identity sequence (`ehr.ed_attendance_events_sequence_no_seq`) is the owner's, with no grant. `runtime-grants.sql` revokes it from `hid_ehr_runtime` and `hid_schema_test_runtime` after its schema-wide sequence grants, which would otherwise give both its `last_value` (a platform-wide count of ED history events) and `nextval`.
- `ehr.visit_queue`:
  - The `check_in_basis` CHECK gains `'emergency'`. The precondition accepts exactly one of two reviewed definitions, 0135's `('search', 'own_facility')` or APPT-1's `('search', 'own_facility', 'appointment')`, and keeps every value it finds. So 0163 applies whether or not APPT-1's 0155 is in the same cut.
  - A trigger, `visit_queue_ed_guard` (BEFORE UPDATE OF `stage`, `triage_level`, `assigned_membership_id`, `closed_at`), refuses (55000 `VISIT_QUEUE_ON_ED_BOARD`) a change to a row that has an open or decided ED record, unless the change comes from an ED function (which names the row in the board's marker first, below) or it closes the row of a patient whose record is no longer active (0145's cancel of an unknown record). Any other change of such a row is still refused.
  - A trigger, `visit_queue_ed_close_mirror` (AFTER UPDATE OF `closed_at`, only when a row closes), closes the open or decided ED record of that row. It writes the `closed_on_waiting_list` event and one audit row. It does nothing when the change came from an ED function (the same marker).
  - **The board's marker (a stable interface).** ADT-1's 0171 depends on it to admit a patient from the board, and pins the mirror's body by md5 (`6aaaeb33d1318136fb7fba5ad405fc8e`).
    - The marker is the setting `hid.ed_board_closing`. Its value is the id of the one `ehr.visit_queue` row being changed, as text (`<row id>::text`).
    - A caller (an ED function, or a later file that closes an ED record itself) sets it with `set_config('hid.ed_board_closing', <row id>::text, true)`, which lasts only for the transaction, immediately before its `UPDATE` of `ehr.visit_queue`. It sets it back to `''` straight after.
    - While the marker names the row, the guard lets the change through (it compares the setting with `old.id::text`) and the mirror does nothing (it compares with `new.id::text`). A marker naming any other value, the ED record's id included, opens nothing.
    - So the caller closes the ED record itself: `status`, `left_at`, `closed_via`, `updated_by_membership_id`, `updated_at`, `row_version` and one history event. It locks the ED record and then the row, `FOR UPDATE`, in that order, as the ED functions do.
    - The setting's name, its value and this behaviour change only together with 0171. The ED suite's section 13 pins this behaviour, and its migrations suite pins the bodies of the guard and the mirror.
  - Nothing else in 0135 changes: its three functions and its card are not replaced.
  - The kill switch: while `ED_BOARD_ENABLED` is off, ehr-api sends the waiting list's changes through `ehr.visit_queue_ed_board_off_update` (below) and shows no ED record on the waiting list's cards, so a board patient's row is never stuck while the board is off. While the flag is on, ehr-api never calls it and the guard applies.
- SECURITY DEFINER functions with `search_path = pg_catalog, pg_temp`, owned like 0135's, EXECUTE for `hid_ehr_runtime` only:
  - `ehr.ed_arrive`, `ehr.ed_board`, `ehr.ed_read`;
  - `ehr.ed_triage`, `ehr.ed_move`, `ehr.ed_link_visit`, `ehr.ed_record_disposition`, `ehr.ed_leave`, `ehr.ed_cancel`;
  - `ehr.visit_queue_ed_attendances(entry ids)`, the waiting-list helper (as 0145's `ehr.visit_queue_record_kinds`);
  - `ehr.visit_queue_ed_board_off_update`, the waiting list's update while the board is off: 0135's `ehr.visit_queue_update` (md5-pinned) with the same arguments and answer, run under the board's marker. When the row is updated, it closes the row's open or decided ED record (`closed_via` `waiting_list`, a `closed_on_waiting_list` event, one `ehr.ed.closed-on-waiting-list` audit row with `boardOff: true`), locking the row and then the record, as the mirror does. Any other outcome leaves the record as it was;
  - `ehr.ed_cards`, which no role may execute. It returns 0135's card fields, 0145's record kind and label, and the ED fields. It returns the complaint only when the caller holds `ehr.ed.triage`.
- Each function checks the caller: an active, unheld membership; the ED code; 0135's pair; the purpose (direct care, or emergency for `ehr.ed_arrive` with an emergency `matchRef`); and the facility's seal. A sealed demo or QA facility sees only its own sealed patients, as 0135 does.
- `ehr.ed_arrive`:
  - resolves the patient with 0132's `identity.resolve_patient_search_ref` (purpose `direct-care` or `emergency`), or 0131's `identity.own_facility_basis`;
  - for `emergency`, it also requires the member's active break-glass grant for that patient at this facility;
  - then takes 0135's advisory lock and either inserts the waiting-list row itself (basis as above, writing 0135's audit action `ehr.visit-queue.check-in` with `by: "emergency_department"`) or attaches the ED record to the open row.
- Every write locks the ED record, then the waiting-list row, `FOR UPDATE`, always in that order. It checks the ED record's `row_version` and raises both rows' versions.
- Without 0164, no role holds an ED code, so every function refuses. This is the database half of "built but switched off".
- Locks (expected; measured with `pg_locks` before commit and pinned when the file is written):
  - SHARE ROW EXCLUSIVE on `identity.patients`, `identity.facilities`, `identity.staff_facility_memberships` and `ehr.encounters` (foreign keys of new, empty tables);
  - ACCESS EXCLUSIVE on `ehr.visit_queue` (the CHECK swap and the new triggers). The only read of the table is the new CHECK's validation, one pass. The file builds no copy of the rows: its "no row changed" post-check reads the transaction's own row counters. Measured on a throwaway database with 200,005 fictional waiting-list rows (39 MB), the whole file, applied by the migrator, held its locks for 0.07 s (three runs; 0.04-0.05 s with an empty list). The reviewed file's two md5 snapshots of every row held them for 2.6-2.7 s on the same database;
  - ACCESS SHARE on `identity.unknown_patients`, `identity.consent_grants`, the consent directive tables and `auth.permissions` (the preconditions and the card's body checks). `auth.role_permissions` is no longer locked: 0150's marker was its only reader;
  - ROW EXCLUSIVE on `audit.events`.
- Old images on this schema:
  - Nothing calls the new functions.
  - Today's ehr-api maps any basis other than `own_facility` to `search` (`visit-queue.service.ts:196`), so an emergency arrival shows as "search" on the waiting list until the new image ships. That is harmless; no access depends on it.
  - The mirror trigger runs inside 0135's own update function for old and new images alike, and only writes ED rows.
  - **Rolling ehr-api back past this image** (Rahman, #337 7175564791 item 3). Once board patients exist, Release E's image answers 500 for a change of their waiting-list rows: its waiting list has no branch for the guard's 55000. So before rolling back, switch `ED_BOARD_ENABLED` off on this image and clear the board's patients through the waiting list. Each change there closes the patient's ED record (the kill switch, above). Then roll back.
  - **Before switching the board off** (the same check, nit "board off"): list the decided `admit_requested` records and hand those patients over outside the board. With the board off, any waiting-list change of their rows closes the record, and a later arrival does not carry the request.

**0164 Emergency department board: access codes.**
- `auth.permissions` gains `ehr.ed.read`, `ehr.ed.arrive`, `ehr.ed.triage` and `ehr.ed.disposition`.
- `auth.role_permissions` gains thirteen rows (the role table above: two for the front desk, three for nurses, four each for clinicians and doctors).
- One audit row is written per row added (`auth.role-permission.add`, reason "ED-1 Emergency department board (Release D, recommended Q-ED-2 A)").
- The post-check prints how many real (not sealed) staff gain each code.
- `services/identity-api/test/role-matrix.json` and the SX-1 area change in the same pull request.
- Locks: SHARE ROW EXCLUSIVE on `auth.role_permissions`, ROW EXCLUSIVE on `auth.permissions` and `audit.events`, ROW SHARE on `auth.roles`.
- Kept as its own file so Rahman can review who gets the board apart from the tables. It can be signed after 0163 if the role table changes.

### Audit

Every route writes its rows in the request's transaction, refusals included, as 0135 does.

- **Staff actions:** `ehr.ed.arrive` (with the basis and the outcome; for basis `emergency`, also `consentGrantId`, the id of the member's break-glass grant the arrival relied on; plus 0135's `ehr.visit-queue.check-in` when a waiting-list row is made), `ehr.ed.record-read`, `ehr.ed.triage`, `ehr.ed.move`, `ehr.ed.link-visit`, `ehr.ed.disposition` (with the outcome), `ehr.ed.leave` and `ehr.ed.cancel`.
- **The board:** `ehr.ed.board`, one collection row (the count, `hasMore`, the patient ids shown), plus one `ehr.ed.board.shown` row per patient on every read.
- **The waiting-list helper:** no rows of its own. The waiting list's own `ehr.visit-queue.list.shown` already covers each patient.
- **System:** `ehr.ed.closed-on-waiting-list` (the mirror trigger), with the waiting-list action's actor.
- Rows hold ids, the outcome or refusal kind, the basis, the triage level and the disposition outcome. **No row ever holds a name, date of birth, Health ID, presenting complaint, referral facility name or reason text.**

### Notifications

None in this release:
- The patient is in the department, so no inbox notice, push or email is sent on arrival, triage or disposition. A patient with no account (for example an unknown record, ID-7) would get nothing anyway (0037).
- A disposition of `died` sends nothing to anyone.
- Break-glass keeps its own emergency-contact alert as today (0084); the board adds none.
- No staff notices: there is no staff inbox yet (gap F2). The board's 30-second refresh shows new arrivals.

### Website screens (Lekan; mapped to Akos's existing sample screens)

| Akos sample (health `apps/patient-web/src/ehr-blue/`) | Live screen | Calls |
|---|---|---|
| `clinical/emergency/EmergencyWorkspace.tsx:31-46` (EmergencyHome: emergency access form, then `SampleList id="emergency"` at demo facilities, "New board entry") | Emergency access stays as it is. The board moves to its own live page, "Emergency department", with the three columns, counts, triage-level badges (the waiting list's words and tones) and time in the department | route 2, SX-9 |
| `clinical/sample/SampleCreate.tsx` with `definitions.ts:174-180` (Presenting complaint, Triage priority, Assigned clinician) | New arrival drawer: patient from a search card (`matchRef`), this facility's patient, or "Unknown patient" (ID-7's form, then route 1 with the new `patientId`); Arrival mode; Arrival time; for nurses, clinicians and doctors also Triage level (1-5) and Presenting complaint | 0132 search, ID-7 route 1, route 1 |
| `definitions.ts:181` ("Record assessment", `edit`) | "Triage" drawer (level and complaint) and "Start care". The assessment itself is written in Consultation (EHR-C5) after "Open chart" | routes 4, 5, 6; EHR-C1 |
| `definitions.ts:182` ("Record disposition": Disposition, Follow-up; `sign`) | Disposition drawer: the seven outcomes; the department and admitting doctor for an admission; the facility name for a referral. Follow-up goes in the visit's note. Then "Left the department" (for an admission, "Handed over to the ward") | routes 7, 8 |
| `clinical/sample/SampleDetail.tsx` (record page and its history) | ED record page with the card, the history and Cancel arrival | routes 3, 9 |
| `clinical/sample/seed.ts:248-250` (the fictional board row) | Removed from the live page. Demo facilities show their sealed demo patients from the backend | — |
| `clinical/triage/NewTriage.tsx:37,116-130` (sample Priority: Routine, Urgent, Emergency) | The sample block goes. Triage level 1-5, with the waiting list's words, is set on the patient's open board or waiting-list row | route 4, or EHR-C7 `PATCH` |
| `departments/waiting/waitingRules.ts:83-96`, `WaitingList.tsx:243,342-345` | The same level list and words are shared with the board (one module). Board rows on the waiting list show "Emergency department" and link to the board | EHR-C7, `edAttendanceId` |
| `frame/pages.ts:87`, `clinical/pages.ts:38-39`, `frame/BlueFrame.tsx:49`, `home/BlueHome.tsx:58` | Navigation: "Emergency department" (live, `ehr.ed.read`, Care group) beside "Emergency access" (unchanged, `identity.break-glass.write`) | — |
| `frame/sampleAccess.ts:14-16,38`, `onboarding/roleTemplates.ts:14,33` | Live grants from the role table above | — |
| `frame/pageGuides.ts:102-108`, `frame/HelpPage.tsx:90-93` | A guide for the board ("Add the patient, set the triage level, start care, record where they go next"). The emergency access guide is unchanged | — |

Rules for the screens:
- Show times in Lagos whatever the device's zone (P2-4 helper). Show "NIN Verified" / "NIN Not Verified" where a patient card shows NIN status.
- Never put a Health ID in a URL. Board and record URLs carry the ED record's UUID only.
- An unknown patient shows "Unknown patient U-0007" and "Estimated age"; offer to print the wristband once, as ID-7 does.
- Show a level 1 or 2 card in the critical tone, as the waiting list does. No timer colours until the clinical lead names a target.
- Say on the board: "Do not show this board on a screen patients or visitors can see."
- The `packages/contracts/src/registry.ts` entries go from `proposed` to `served` only when this ships.
- **Before this ships:** keep the sample board at demo facilities only, with its banner, and send nothing.

### Tests

- **Database** (throwaway local PostgreSQL, fictional patients only), in `services/ehr-api/test/database/ed-board.integration.sql` and `services/ehr-api/src/ehr/ed-board/ed-board.pg.spec.ts`:
  - arrival by each basis; an emergency `matchRef` without an active break-glass grant, another member's grant, or an expired one, all answering `ED_ARRIVAL_NEEDS_SEARCH`;
  - an ED arrival racing 0135's check-in for the same patient (one open row); a patient moved from the outpatient waiting list; `already_on_board`;
  - an unknown record (0145) arriving by `patientId`, then identified (the name shows), with `recordKind` and label on the card;
  - the complaint hidden from the front desk on every answer; its text never in an event or audit row; the history's reasons hidden from the front desk too (a cancel's, its own included, and a changed disposition's), shown to nurses, clinicians and doctors;
  - what the clinical lead's checklist and the DPO items below ask about: the front desk cancelling an arrival a nurse triaged at level 1 (the level leaves the outpatient row), and a cancelled emergency-basis arrival's row staying open on the facility's outpatient waiting list;
  - every stage move, triage, visit link (another patient's visit, another facility's visit, a cancelled visit, all `ED_VISIT_INVALID`), and each disposition outcome with its waiting-list stage;
  - `sent_to_outpatients` leaving the waiting-list row open; cancel leaving the waiting-list row open in both orders (after a move from the waiting list, put back as it was; after an arrival that an outpatient check-in then claimed, back to waiting);
  - the mirror trigger: a row closed on the waiting list closes the ED record; an ED close does not run it twice;
  - version conflicts; idempotent replays; every refusal and its audit row; no name, Health ID, complaint or reason in any audit row;
  - sealed demo and QA isolation; a member of another facility.
- **Migration:**
  - each file with a lock held by another session gives the "0163: … busy" (or "0164: …") refusal and nothing applied;
  - a second run gives "already applied" and nothing changes; a half state is refused;
  - the CHECK swap from 0135's definition and from APPT-1's; an unknown third definition refused;
  - post-checks pass; a changed pinned body is refused (one it calls, and 0135's check-in and 0145's decision);
  - on 0001-0153 alone, after APPT-1's 0155-0156, and after BILL-1's 0157-0162 as well.
- **Release C's live verifiers:** `scripts/tuf-staging-migration-rehearsal.mjs` with `HID_REHEARSAL_LIVE_TREE` set to the live commit and `HID_REHEARSAL_LIVE_POINTS` set to the two files' final numbers. All twelve live runtime verifiers must pass after each file (the five ehr-api and seven identity-api `verify-*-runtime.mjs` the live rehearsal runs).
- **New runtime verifier:** `services/ehr-api/scripts/verify-ed-board-runtime.mjs` (arrive by each basis, triage, move, link, each disposition, leave, cancel, the waiting-list helper and the mirror), added to the rehearsal.
- **Services:** controller and service unit specs; the flag off answering `ED_BOARD_NOT_AVAILABLE`; `role-matrix.json`; the SX-1 area spec.
- **Website:** board, new arrival (search, own patient, unknown patient), triage, disposition and record tests with the device zone set away from Lagos; the complaint never shown to the front desk; no Health ID in any URL; no "permission" in staff text.

### Depends on

- EHR-C7 / 0135 (waiting list, triage level, stages, assignee), 0131 (own facility), 0132 (search and emergency search `matchRef`), ID-5 (break-glass by `matchRef`), ID-7 / 0145 (unknown records, live), EHR-C1 and EHR-C5 (the emergency visit and its notes), SX-9 (names), 0114 (department codes).
- APPT-1 (0155): only the shared `check_in_basis` CHECK. Either file may apply first.
- ID-8 (merge), when built: a merge must move an open ED record with its waiting-list row to the target record. Until then, an unknown record stays on the board under its label.
- It unblocks: Inpatient ADT (adopts open `admit_requested` records), Ambulance dispatch (its handover links to the ED record), and point-of-care billing B3 ("serve now, bill later" can read an open ED record).

### Clinical lead checklist (before real patients)

- **The five-level triage scale** (1 most urgent to 5), live since 0135 as an owner default with no clinical sign-off. Sign it off retroactively for the waiting list and the board, with what each level means (for example a published five-level scale such as ESI mapped onto levels 1-5) and the words on screen.
- That the Triage & Vitals page and the outpatient waiting list use the same scale, and the sample's three priorities (Routine, Urgent, Emergency) are dropped.
- The arrival modes and the seven disposition outcomes, including `died` as an outcome only (no death certificate) and `sent_to_outpatients`.
- Who records a disposition: clinicians and doctors, not nurses.
- Whether a free-text complaint of up to 120 characters on the board is acceptable for nurses, clinicians and doctors (Q-ED-4).
- That the board shows time in the department with no target or alarm until the lead names one.
- The unknown patient flow on arrival (ID-7), and the merge afterwards.
- That emergency and unknown patients are served now and billed later (B3), which the board itself does not enforce.
- **The front desk may cancel any open arrival** (Rahman, #337 7175564791, nit "The front desk"). It holds `ehr.ed.arrive`, which is all a cancel needs. That includes an arrival a nurse has already triaged, even at level 1. The cancel puts the outpatient row back to `waiting` with no level and nobody down to see the patient, so the patient then waits on the outpatient list with no level. The alternative is to refuse the cancel of a triaged arrival unless the member holds `ehr.ed.triage`.

### DPO items

- **Q-ED-3:** putting a patient found by emergency search on the board, while the member's break-glass grant is active. The board gives no chart access. The patient already sees the emergency search and the break-glass in their access history. Rahman (#337 7175564791) answered A on two conditions:
  1. the arrival's audit row names the break-glass grant it relied on (`consentGrantId`). Done in 0163.
  2. the DPO explicitly accepts facility-wide visibility for the stay, including the open outpatient row. **Still open.** The patient's waiting-list row (basis `emergency`) shows their name, sex, date of birth and the last 4 characters of their Health ID to every member at the facility who holds the waiting list's pair, while they are on the board. The row also stays open on the outpatient waiting list in two cases, until the desk cancels it there: after a `sent_to_outpatients` disposition, and after a cancel of the arrival, for example when the wrong patient was picked from the emergency search.
- **Reasons in the history** (Rahman, #337 7175564791, nit "The front desk"): the free text of a cancel or a changed disposition is shown only to nurses, clinicians and doctors, never to the front desk (route 3), as the complaint (Q-ED-4). It is never in an audit row.
- **Q-ED-4:** a short presenting complaint shown on the board to the facility's nurses, clinicians and doctors without a chart grant. It is never shown to the front desk, and never in an audit row, log or notice.
- **Q-ED-7:** writing care for a patient who cannot consent and is not this facility's own stays as today (break-glass read only, or an unknown record merged later). A new emergency write basis needs its own section.
- **Public screens:** the board names patients. It must not be shown where patients or visitors can see it; the screen says so.
- **`died` outcome:** recorded as an outcome only. It sends no notice and changes no account. A death register is a separate, later item.
- **Retention:** ED records and their history are part of the record. Cancelled ones are kept, never deleted.

### Target

Release D, Phase 1 sprint (from 25 Nov 2026). Size **M**.
- Backend: 0163 and 0164, ehr-api routes (`src/ehr/ed-board/`) and the waiting-list card field, the SX-1 area and the role matrix.
- Website: Lekan.
- Review: Rahman (database, identity and security, release cut), an independent agent review per change, and the owner's verbatim signature on each migration.
- Go-live: production flag `ED_BOARD_ENABLED` on only after the clinical lead's checklist (the triage scale first) and the owner's go-live. It is one switch for every facility: switching it on opens the board at the real facilities and the sealed demo and QA ones together.

# Not planned yet

## ORD-13: No drug-interaction checks (not planned, no release, needs a migration: no)

Akos items:
- P0-5 and N-9 (the interaction parts)

Status: not planned (owner decision Q131 A, 19 Nov 2026). The build plan (section 6) allows interaction data only from a licensed, maintained commercial database, never a hand-made list.

### Routes

None. The checks that exist or are planned instead:
- Allergy check at create, Activate, Resume, send and hand-off: 409 `ALLERGY_ACKNOWLEDGEMENT_REQUIRED` (0117, section 44). Live.
- Same-medicine warning: `POST /api/v1/ehr/patients/:patientId/duplicate-medicine-check` and `duplicateMedicines` on create (ORD-10 phase 1, live contract). It never blocks.
- Same-class warning (by ATC class): ORD-10 phase 2, alongside Release B.

### Errors

None.

### Screen notes

- Never show "No interactions found", a green tick, or anything that suggests interactions were checked.
- Above Save on the prescribe form, show a fixed line: "Drug interactions are not checked by Health ID. Check them in your usual reference."
- Show the allergy, same-medicine and (from Release B) same-class warnings as each answer gives them. Keep Save enabled for warnings, as today.

### Depends on

Q131 A (owner decision, 19 Nov 2026). A licensed interaction database and its contract would be a separate later package. Other countries come later too (Q131 A).

### Target

None.

## P2-1: National ID type per country and a neutral company number (not planned yet, after Release C, needs a migration: yes, when designed)

Akos items:
- P2-1

Status: not planned yet, not live. Nigeria only for now (owner decision Q131 A, 19 Nov 2026: "other countries later"). No route, field or migration is designed. The heading says "after Release C" because no release in A to C includes this work.

What to assume and hard-code today:
- **The only national ID is the NIN.** It is 11 digits (`^\d{11}$`, in `services/identity-api/src/identity/dto/resolve-nin.dto.ts`). It goes only in POST bodies (`POST /api/v1/identity/nin/resolve`, contract section 43.3). It never goes in a URL, a query string or a log line.
- **A patient with no NIN, including a foreigner,** is registered through `POST identity/registration-cases/without-nin` (Release A contract, ID-2) with `noNinReason` set to one of `nin_service_unavailable`, `no_nin`, `not_carried`, `child` or `foreign_national`. The screen shows "NIN Not Verified".
- **Do not collect passport or other ID numbers.** No field stores them. Do not put them in free-text fields either.
- **NIN status is shown with two labels only.** Show `ninStatus` (`verified` / `not_verified`, Release A ID-0) as "NIN Verified" or "NIN Not Verified". No other label is used.
- **The company number is the CAC number.** It is `cacRegistrationNumber` on `POST /api/v1/identity/provider-enrollments` (section 43.2, for example `RC1234567`; `BN`/`IT` prefixes are also used, see section 9 near line 879). It is checked by `POST /api/v1/identity/organizations/verification/cac/{hospital|laboratory|pharmacy}`. Label it "CAC registration number".
- **Facility addresses are Nigerian.** `stateCode` is ISO 3166-2:NG (section 43.5). `lga` is free text. GPS must be within latitude 4 to 14 and longitude 2.5 to 15 (section 43.1).

### Routes

None new. The existing ones above stay as they are.

### Errors

Existing; match on the code and not the text.

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | NIN not 11 digits, or another field rule broken |
| 422 | `NIN_VERIFICATION_FAILED` | "This NIN could not be verified. Check the number and try again." (owner Q117. The text live today is "The NIN could not be verified".) |
| 400 | `PHONE_REQUIRED`, `NOT_A_CHILD`, `REGISTRATION_WITHOUT_NIN_INVALID` | Registration without a NIN (Release A ID-2) |
| 400 | `FACILITY_PROFILE_INVALID` | "Check the facility details and try again" (section 43.2) |

### Screen notes

- Build the ID field as "NIN (11 digits)" and the company field as "CAC registration number".
- Keep each label in one constant so a later country setting can swap the wording without a redesign.
- Do not show an "ID type" picker or a passport option.
- For any patient without a NIN, use "Register without a NIN" and choose the reason. There is no limit per staff member or per facility on NIN checks (Q109).

### Depends on

Q131 A (other countries later, owner decision of 19 Nov 2026); the P2-6 data-residency answer; a future owner question on which ID types are allowed in each country.

### Target

Not in Releases A to C. Size when designed: M. It needs a country setting on the facility, an ID type on the identifier, a neutral `companyRegistrationNumber` kept as an alias of `cacRegistrationNumber`, and suite changes.

## P2-2: Interface translations and language (not planned yet, after Release C, needs a migration: yes, when designed)

Akos items:
- P2-2 (and the language part of P1-8)

Status: not planned yet, not live. Everything is English only (owner decision Q131 A, 19 Nov 2026). The build plan's default is "staff language is English only for now". SX-7 preferences (Release C) hold an English-only `language` field: its list (`languagesAvailable`) stays `["en"]`, and the screen keeps it hidden or read-only until P2-2 adds a second language.

What to assume and hard-code today:
- **Every API `detail` and `message` is plain English.** Show it as it arrives.
- **Branch on the stable `code`, never on the text.** The text may change (see the Q117 note in P2-1), and later translations will key off codes.
- **Layout is left to right only.** Do not build a language switcher.

### Routes

None new. P2-2 would widen SX-7's `languagesAvailable`; it adds no route of its own.

### Errors

None new.

### Screen notes

- Put interface text in one strings file now (English only), so that adding translation files later is mechanical.
- Do not offer a language choice in My profile or Settings. Once SX-7 ships, its language field may be shown read-only as "English"; offer a choice only when `languagesAvailable` has more than one entry.

### Depends on

Q131 A (19 Nov 2026); SX-7 (where the language preference sits).

### Target

Not in Releases A to C. Size when designed: L (strings across every site, the second language's list in SX-7, right-to-left checks).

## P2-3: Measurement units (not planned yet, after Release C, needs a migration: yes, when designed)

Akos items:
- P2-3

Status: not planned yet, not live. Metric only (owner decision Q131 A, 19 Nov 2026).

What to assume and hard-code today:
- **Units are metric, and each field name carries its unit.** The API takes and returns metric values only:

| Field | Unit | Server limits today |
|---|---|---|
| `heightCm` | cm | 20 to 300, up to 2 decimals |
| `weightKg` | kg | 0.2 to 700, up to 3 decimals |
| `temperatureC` | °C | 20 to 50, 1 decimal |
| `pulseBpm` | beats per minute | 10 to 350, whole number |
| `respiratoryRate` | breaths per minute | 1 to 100, whole number |
| `systolicMmhg` | mmHg | 30 to 350, whole number |
| `diastolicMmhg` | mmHg | 10 to 250, whole number |
| `oxygenSaturationPercent` | % | 0 to 100, up to 2 decimals |

Source: `VitalMeasurementsDto` in `services/ehr-api/src/ehr/shared/clinical.dto.ts`. The same names come back from `GET /ehr/patients/:patientId/vitals/latest` (Release A EHR-C3).

- **Outreach screening has its own, tighter limits** (section 48.2).

### Routes

None new.

### Errors

Existing:

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | A value outside the limits above (ehr-api `common/validation-pipe.ts`) |

### Screen notes

- Show the unit beside every input and value (°C, kg, cm, mmHg, %).
- Do not offer °F, lb or inches, and do not convert.
- Keep unit labels and any future conversion in one helper. When P2-3 ships, storage stays metric and only a per-facility display setting is added, so the helper is the only place that changes.

### Depends on

Q131 A (19 Nov 2026); P1-11 (VIT-1: physical-limit validation and soft warnings), which may tighten the limits above.

### Target

Not in Releases A to C. Size when designed: M (a facility setting and screen conversion; no stored data changes).

## P2-4: Time zone, date and phone formats (not planned yet, after Release C, needs a migration: yes, when designed)

Akos items:
- P2-4

Status: not planned yet, not live. "Today" is the calendar day in Lagos until P2-4 ships (owner decision Q131 A, 19 Nov 2026).

What to assume and hard-code today:
- **Timestamps:** the API sends and takes ISO-8601 UTC with `Z` (for example `recordedAt`, `X-HID-Captured-At`). Show them in Lagos time (`Africa/Lagos`, UTC+1, no daylight saving) whatever the device's own time zone is.
- **"Today" and calendar days are always Lagos days.** The server already works this way:
  - `GET /ehr/patients/:patientId/encounters/open-today` answers `"timeZone": "Africa/Lagos"` (Release A EHR-C1, `services/ehr-api/src/ehr/encounters/lagos-day.ts`).
  - A date of birth may not be after today in Lagos (ID-2).
  - Under-18 checks use the Lagos date (`RECORDS_PROCESSING_MINOR`).
  - OCR allowance months are Lagos months.
  - `checkInDay` is the Lagos day (Release A EHR-C7).
- **Never compute "today" from the device clock's zone.**
- **Calendar dates** (`dateOfBirth`, `startsOn`, `endsOn`, `day`) are `YYYY-MM-DD` with no time. Show them as they are and never pass them through a time-zone conversion (see the `calendar-date.ts` note in the order-routes section).
- **Phones:**
  - Accept what the person types. The server takes E.164 from any country, or a Nigerian `0` and 10 digits, and stores `+234…`. Spaces, dots, dashes and brackets are ignored (sections 43.1 and "International phones at sign-up").
  - Show the stored E.164 value, or the masked value the server returns.
  - Hint text: "like 08012345678 or +234 801 234 5678".

### Routes

None new.

### Errors

Existing:

| HTTP | Code | Message |
|---|---|---|
| 400 | `VALIDATION_FAILED` | Phone refused: "Enter your phone number with its country code, like +44 7700 900123, or a Nigerian number like 08012345678." (patient sign-up). Also a date of birth after today in Lagos. |

### Screen notes

- Use one date helper with `timeZone: 'Africa/Lagos'` and a day-month-year display (for example "18 Nov 2026"), so that P2-4 only swaps the zone for the facility's setting.
- Write a test that runs the screens with the device set to a zone other than Lagos.

### Depends on

Q131 A (19 Nov 2026); P2-2 (locale display).

### Target

Not in Releases A to C. Size when designed: M (a facility time-zone and locale setting, and moving every server Lagos rule to the facility zone; phone storage is already E.164).

# QA tasks

## QA-2: Migrate account test pass and one real save of every drawer form (planned, before the Release A go-live, needs a migration: no)

Akos items:
- R-4 ("not tested against the real API: saving from inside a drawer")
- The open question "Lab, Pharmacy and Migrate accounts aren't tested yet"

Status: planned, not live. Who does it: the Health ID team, on staging, before go-live.

How:
- Use the sealed QA logins (section 52; QA-1 adds the pharmacist and lab memberships at QA Hospital, written on production and staging) and fictional QA patients only.
- Record one row per form: the form, the route, the HTTP answer, the correlation id, and pass or fail.
- Afterwards, mark completed test visits "entered in error" (Release A EHR-C8a).
- Confirm that the extra page read each time a drawer closes stays within the published per-route rate limits (plan R-4).

1. **Migrate account test pass.** Sign in as `migrate@healthidentitydirectory.com` (clinician at QA Hospital) on the staging Migrate site. Run every Migrate screen Akos's frontend uses, end to end. The site admits `ehr.encounter.write` and `organization.manage` only (section 53).
2. **One real save of each drawer form**, through the routes below.

### Routes

No new route. Each drawer saves through an existing one:

| Drawer | Route it saves through |
|---|---|
| New consultation | `POST /ehr/patients/:patientId/encounters` (EHR-C1) and `POST .../encounters/:encounterId/clinical-notes` (`clinical-notes.controller.ts`) |
| Record vitals | `POST .../encounters/:encounterId/vitals` (`vitals.controller.ts`) |
| Orders | `POST .../encounters/:encounterId/lab-requests` and `.../prescriptions` |
| Ask for access | `POST /api/v1/identity/access-requests` |
| Patient PIN | `POST /api/v1/identity/standard-access/pin` |
| Find a patient | `POST /api/v1/identity/patient-search` (Release A, 0132) |
| New registration | `POST /api/v1/identity/nin/resolve` (43.3) and `POST identity/registration-cases/without-nin` (ID-2) |
| Paper prescription | There is no route to type a paper prescription by hand. Paper prescriptions come in through OCR import: `POST /api/v1/pharmacy/imports/from-ocr` and `/imports/from-ocr/batch` (`pharmacy.controller.ts:63`, `:73`). Test the drawer against that route if it uses it; otherwise Akos names the route it calls before the test. |
| Receive stock | No matching route in staging `services/pharmacy-api/src`. Marked "cannot save yet" unless Akos names a route before the test. |

### Errors

None new. Each failed row records the code and correlation id the route answered.

### Screen notes

- On a failed row, Akos fixes the drawer (or the route call it makes) and the row is run again.
- A drawer with no route (Receive stock today) shows "This cannot be saved yet" and disables its Save button, rather than failing after the user has typed.
- Do not keep a drawer's typed content on the device to work around a failed save; the app stores nothing on the device.

### Depends on

Release A live on staging (0132, 0134, ID-2, EHR-C8a); QA-1 seeded on staging.

### Target

Before the Release A go-live. Size: S.

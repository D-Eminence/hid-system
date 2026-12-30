# Laboratory boundary

The first Lab-owned slice accepts and reads imported external laboratory
evidence through `/api/v1/lab/imports`. It owns immutable imported observations,
exact source/provenance references, semantic audit, idempotency, and a
minimum-necessary transactional outbox in the `lab` schema.

Imported evidence is not native HID Lab execution. It does not claim an HID
accession, specimen custody, instrument execution, QC, or Lab-staff
verification. Those operational workflows remain future Lab-owned work.

It must not issue patient identities, write EHR encounters, or persist a second
patient profile. Patient references will be canonical Identity `patient_id`
UUIDs and accepted work will originate from authorized EHR lab requests.

Migration `0019` adds Lab-owned accessions, specimen requirements, physical
specimens, and explicit collection/receipt/rejection commands. Lab-only
sequences generate identifiers with no patient-derived data. Optimistic specimen
versions and append-only events preserve custody history. Receipt is not
analysis, QC, verification, or a result.

Migration `0018` adds that acceptance boundary. An authorized active EHR
request is accepted idempotently as an immutable Lab work item bound to its
canonical patient, same facility, request ID, and exact row version. Database
validation preserves the exact requested-test snapshot and provenance. Lab
owns the acceptance event, semantic audit, and `LabWorkItemCreated` outbox
record; EHR calls the typed Lab service and does not write Lab tables. The
`accepted` state implies no accession, specimen collection, execution, QC, or
result.

Migration `0020` permits execution only from a received specimen and its exact
requested-test snapshot. Manual numeric/text results are immutable revisions
labeled `unverified`; correction appends history. Entry does not imply
verification or release, and no analyzer, instrument, reagent, calibration, or
QC evidence is fabricated.
# Result verification and release

Manual result entry creates an immutable, unverified revision. Verification is an independent exact-version action (the entry actor cannot verify their own revision, answered 409 `LAB_RESULT_VERIFIER_NOT_INDEPENDENT`, unless their facility is a One-person lab and they ask for a self-check; see below); release is a separate authenticated manual approval of that verified version. Neither action represents analyzer integration, calibration, QC, a cryptographic signature, or critical-result acknowledgement.

One-person lab (owner decision 33.3, migration `0181`): a facility administrator (`organization.manage`) may switch One-person lab on for their facility in the Identity API, with a typed reason. While it is on, the person who entered a version may check it only by sending `selfCheck: true` with a typed reason of 10 to 500 characters (counted in characters after trimming; as for every check, a reason of fewer than 3 characters after trimming, one of only whitespace included, or of more than 500 before trimming as the check's own rule counts them, is refused 400 `VALIDATION_FAILED` first; any other one outside 10 to 500 is 400 `LAB_RESULT_SELF_CHECK_REASON_INVALID` before the database); the database records `self_check` and the setting in force. Without `selfCheck` a same-person check keeps 0077's refusal word for word: 409 `LAB_RESULT_VERIFIER_NOT_INDEPENDENT` while the switch is off (the default), and, while it is on, 409 `LAB_RESULT_SELF_CHECK_REASON_REQUIRED` (from the refusal's DETAIL, which an image before this one does not read, so it keeps answering 409 `LAB_RESULT_VERIFIER_NOT_INDEPENDENT`). Only a self-check gets the new codes: 409 `LAB_RESULT_SECOND_CHECK_REQUIRED` (switch off), 400 `LAB_RESULT_SELF_CHECK_REASON_INVALID` and 409 `LAB_RESULT_SELF_CHECK_NOT_YOURS` (someone else entered the version). A version marked entered in error keeps 0077's refusal.

Release of a self-checked version: the person who entered and checked it may release it only while the switch is on. While it is off they are refused 409 `LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED`, whatever the switch was when they checked it, and anyone else who may release does (a version is checked once, so nobody has to check it again). A version checked by a second person is released as before 0181, by whoever may release. The database holds the setting while it decides, so a switch-off waits for such a release in flight.

Lab staff reads (executions, the full history and the command answers) carry `onePersonLab` (the member's own facility, read once a request) and, per revision, `enteredByYou`, `checkedBySamePerson` and `selfCheckReason`; the released views keep `enteredByYou`, add `checkedBySamePerson` and never carry `selfCheckReason` or `onePersonLab`, and they never read the switch. There is no field for the release rule: the version waiting for release needs someone else when `enteredByYou` and `checkedBySamePerson` are both true and `onePersonLab` is false. The check's audit row adds `selfCheck` and, for a self-check, `onePersonSettingId`. On production `0181` switches One-person lab on at the sealed demo's Demo Laboratory only. This image needs `0181` applied first (it sends `self_check` and calls `lab.one_person_lab_enabled()`); it calls no function of `0182`.

Corrections and amendments append a new unverified revision. A previously released revision remains immutable history, while the new head must be verified and released independently. Non-Lab EHR readers use the released-result history permission and do not receive an unreleased-only result; while a correction of a released result waits, they are told only that it does (`correctionPending`).

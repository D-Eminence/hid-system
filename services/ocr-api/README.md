# HID OCR API

Independent NestJS service owning OCR job, extraction-read, human-validation,
patient-confirmation, publication-command, audit, and outbox orchestration under
`/api/v1/ocr/*`. Local development uses port `3005`. Liveness and
PostgreSQL-backed readiness are `/api/v1/health/live` and
`/api/v1/health/ready`; neither depends on Textract or on an OCR worker.

The API uses `OCR_DATABASE_URL` through a login that inherits only
`hid_ocr_api_runtime`. It never reads or mutates EHR, Lab, Pharmacy, Outreach,
or Identity persistence directly. Human authentication and patient
authorization use Identity over the shared typed client. Exact source-document
evidence and EHR clinical-note publication use the typed EHR client. Lab and
Pharmacy publications use their owning typed clients. Each downstream call
propagates the human credential and carries an independent `ocr-api` workload
identity; production rejects local shared secrets and requires mounted,
audience-bound workload JWTs.

The OCR extraction worker remains a distinct process at
`services/ocr-worker`. It uses only the lease-bound `hid_ocr_worker`
database commands and the aggregate-only queue metrics command and can start without this API or the EHR API. Likewise this
API can start without the worker. Provider selection, object reads, Textract
polling, leases, retries, and immutable extraction writes remain worker-owned.

Publication (`POST /api/v1/ocr/validations/:validationId/publications`) writes
validated OCR evidence into EHR, Lab or Pharmacy. It answers
`503 OCR_PUBLICATION_PAUSED` when `OCR_PUBLICATION_ENABLED=false`. It is on by
default since the owner turned OCR publication on in production (2026-10-31);
job, validation and patient confirmation do not depend on it.

Publishing needs the publisher's own direct-care `write_records` grant on the
patient, for every target (`docs/INTERFACE_CONTRACT.md` section 39). A caller
who can read the job but has no such grant (for example under the
records-processing cover) gets `403 OCR_PUBLISH_NEEDS_DIRECT_CARE` ("Ask a
clinician with access to this patient to publish it."); one who cannot read the
job, and a break-glass write, get `404 OCR_JOB_NOT_FOUND` (an EHR 403 on the
source read is now this 404 too, rather than EHR's own code). A refusal at an
execution attempt (a grant gone after the request) fails the publication with
`OCR_PUBLISH_NEEDS_DIRECT_CARE` in place of `OCR_JOB_NOT_FOUND`.

## Review outcomes (phase 1: measure)

So the reading can learn from live reviews without keeping patient text, every
validation stores a content-free comparison of the AI reading and the review in
`ocr.validations.provenance.reviewOutcome` (schema
`hid.ocr.review-outcome/v1`) and in the `ocr.validation.accept` / `.reject`
audit details (`src/ocr/quality/review-outcome.ts`; contract in
`docs/INTERFACE_CONTRACT.md` section 15). Counts are bucketed by item kind,
decision, AI confidence, hard page, `readBy`, check-reason code and field-change
class. Changed items also count the reviewer's reasons (`changeReasons`): an item
changed as a `clinical_update` was not misread, so its fields are in no
field-change class. Field comparisons use `src/ocr/quality/normalise.ts`, a port of the OCR
accuracy kit's `lib/normalise.mjs` (`normalise.spec.ts` carries its test
vectors; keep the two in step). Reviews saved as whole text (EHR notes, the
legacy single medicine, medicine or lab lists without `itemId`) are marked
`estimated`. That estimate runs inside the save transaction, so its work is
bounded: the saved text is tokenised once, a word found nowhere in it settles
an item at once, word-pair results are cached, and at most 300 items are
checked within 1,000,000 word comparisons and 2,000,000 edit-distance cells
(the rest count `notChecked`; worst case a few hundred milliseconds).
`onPrepared` follows the kit's `onPage` rule with two deliberate differences: a
value with no words is not found, and it can answer "not checked". The stored outcome is
kept under 16 KB (the audit details row has a 64 KB check): check-reason counts
are dropped first (`checkReasonsDropped`), then `summary_too_large`. The
extraction is read inside a savepoint and the computation is wrapped, so a
failure stores `{ schema, error: 'summary_failed' }` and the review is saved
anyway; the log line `ocr.review_outcome.failed` carries a code and the
job id only.

The 7-day source purge (0112) blanks `validated_payload`, `accepted_fields`,
`rejected_fields`, `corrections` and `reason`; it keeps `provenance`, so review
outcomes outlive the content they were computed from.

`GET /api/v1/ocr/quality/summary?from=&to=` is for platform administrators
(`platform.admin.access` and `platform.operations.read`) and for a facility's
own manager (`workforce.manage` in their membership at the facility named by
`X-Facility-ID`, never at another facility, and not while the facility awaits
Health ID support's review). A manager gets `{ available: false, reason:
'too_few_reviewers' }` unless at least 3 distinct reviewers contributed in the
range, any group with fewer than 3 distinct reviewers is suppressed, and the
range ends at the last finished ISO week (a cut-off last week is left out);
reviewers are counted by a random per-request key, never by id. It sums review
outcomes by ISO week, facility, kind and prompt version, widens the range to
whole ISO weeks, returns groups under 20 items as suppressed, leaves out reason
counts under 5 inside shown groups (`smallCellsHidden`), and has no per-reviewer
figures. Figures from one or two reviewers would in effect be theirs, so a
manager never sees a group with fewer than 3 distinct reviewers, nor a week
still filling up (no staff monitoring); platform administrators do. `ocr.validations`
row-level security admits only `platform.current_facility_id()`, and the
runtime role has no cross-facility policy, so the summary covers the facility
named by `X-Facility-ID`, where the reader (administrator or manager) must be active. A
cross-facility summary would need an aggregate-only `SECURITY DEFINER` function
(as 0027's admin audit read) and is not part of this phase.

Since 0113 (owner decision of 2026-11-11, `docs/INTERFACE_CONTRACT.md`
section 42) a caller without direct-care write who holds the patient's
dedicated records-processing grant (an approved `healthcare-operations`
`write_records` access request; never a share, an Access PIN or an approval of
direct care: `identity.records_processing_write_grant`, asked in the
publication's transaction) publishes any reading as a draft note: EHR is
called under `healthcare-operations` without a visit and puts the draft note
into the patient's "Imported paper records" encounter at the facility. A
clinical-note reading goes as it is; a Lab, medication or document-only reading
becomes a draft note titled "Lab results", "Medicines" or "Document" from its
reviewed fields (`paperRecordDraftNote`), never a structured Lab or Pharmacy
record (those stay direct care). A reading may
name no visit (`encounterId` optional); a direct-care publisher of such a
reading also lands it there. The publication audit events carry `basis`,
`grantId`, `confirmedBy` and `publishedBy` (ids only).

## Learning from reviews (phase 2: rules and suggestions)

Migrations 0172 and 0173, owner decision Q43 (`docs/INTERFACE_CONTRACT.md`
section 57). `src/ocr/learning/learning.ts` turns an accepted review into
observations:
- one per changed field of a linked Pharmacy medicine (name, strength,
  frequency) or Lab result (test, unit); a strength or frequency also carries
  the digest of its medicine's name with the dosage form and route read beside
  it, and a unit that of its test;
- never for a value the reader could not read (`[dose?]`, `[unreadable]`, a word
  cut off), nor for one beside such a name;
- only for a field a correction names;
- only for an item the reviewer says was `misread`. A `clinical_update`, an
  unknown reason or none teaches nothing, and an item whose name was corrected
  teaches the name alone: a dose read beside the wrong medicine is no evidence.
  The database checks both again;
- each holds a SHA-256 digest of the value read and the saved value when it is
  a closed-list value (else NULL, a conflict); a name, test or diagnosis with an
  amount or a how often in it is none (`listValue`). Nothing from the paper leaves
  this process.

`OcrLearningService` sends them with the value saved where a suggestion was
shown; the database decides whether it was taken. It switches a rule on by
itself: 5 identical corrections, 3 staff, no conflict; a platform rule needs 2
facilities. A rule retires itself after 3 not taken in its last 10 showings, or
at one correction of its key to another value. Rules for a strength, a
frequency or a unit are counted and never shown (`SHOWN_FIELDS`): a rule does not
know how often the same reading was right. A name or test is answered only with the
right spelling, one letter out, of the word that was read (`rightSpelling`), never
with another medicine or test.

On the extractions read, an item may carry `suggestion` ("Possibly X? Check
the paper") while the job is `awaiting_validation`. The saved value never changes and
the suggestion never goes into the reader's prompt.

A reading holding any item or page line of a sensitive class
(`sensitive-classes.ts`, versioned) teaches nothing and shows nothing; the lines of a
page, and a lab line's test with its result (`labLines`, `correctedLabLines`), are also read as one text. A review
holding anything sensitive (accepted or refused fields, the validated payload,
corrections, reason, the names of their fields) teaches nothing, and a sensitive value is never suggested. A listed sensitive
medicine is found one letter out or split in two as well, on page lines too, and
so are the plain words of the conditions one letter out.
The database also looks at the file's name and the patient confirmations. The list
is not enough by itself: the owner and the DPO decide what goes with it before
collection from real records (contract, section 57).
v5 to v8 widen the word list after the reviews of 2026-12-28 (v8 also leaves alone what
is ordinary beside such a word, and lists no place, person or hospital alone but Depo and Oyun); v4 added
six classes (hepatitis B and C, sexually transmitted infections, pregnancy and
fertility, violence, dependence, self-harm), agreed by the owner and the DPO,
28 December 2026; v9 four more (cancer, genetic and family illness, epilepsy,
erectile dysfunction), the owner's answer of 2 January 2027. Any line of family
history counts, an empty one too. The check (`sensitivity-check.ts`) looks at every text of the
review and its reading, 4 ms at a time so that other requests are served in
between; past its limits it answers `too_large` and nothing is recorded. Change
the list and 0172's copy together:
`sensitive-classes-sql.spec.ts` compares them and runs the database suite's
terms here too.

A field where a suggestion was shown and taken ends as a showing only: its
correction is sent like any other and the database deletes it again. The database stores read digests and validation ids only as HMACs
under its own key.

Learning from a review runs after the validation committed, in its own READ
COMMITTED transaction that the answer does not wait for (lock wait 0.5 s,
statement 3 s at most), so it can neither abort nor delay a save. Reviews are
looked at one at a time; past 100 waiting the next is skipped
(`ocr.learning.review_skipped`). Suggestions on
a read run in a savepoint; neither ever fails a save or a read. They are looked
up only where the review would be recorded (below). The drug, diagnosis and lab
lists under `src/ocr/learning/lists` are byte-for-byte copies of the OCR worker's;
`learning.spec.ts` checks it.

## Saving reviewers' corrections (0174), off by default

`OCR_CORRECTION_CAPTURE` decides whether anything of a review is recorded: the
observations and showings above and the saved reading corrections of 0174
(`docs/INTERFACE_CONTRACT.md` section 57.1). Not set in Terraform.

| Variable | Meaning |
| --- | --- |
| `OCR_CORRECTION_CAPTURE` | `off` (default): nothing is recorded and no learning transaction is opened. `test_facilities`: only reviews saved at the listed facilities that the database confirms are sealed demo or QA facilities (fictional records only). `on`: every facility. Suggestions are shown only where this records. |
| `OCR_CORRECTION_CAPTURE_FACILITY_IDS` | comma-separated facility UUIDs, required (at least one) for `test_facilities`; for test and demo facilities holding fictional records only. Refused with `on` |
| `OCR_CORRECTION_CAPTURE_APPROVAL_REF` | required for `on`: the reference of the owner's written permission to collect from real records, logged once at start-up |

`OcrCorrectionCapture` (`src/ocr/learning/correction-capture.ts`) is read once
at start-up and logs `ocr.correction_capture.configured` with the mode. When it
allows the facility, after the validation committed, `OcrLearningService`
first (in `test_facilities` only) asks `ocr.correction_capture_test_facility()`
whether the session's facility is a sealed demo or QA facility and records
nothing if it is not, or if the question fails
(`ocr.correction_capture.not_test_facility { jobId }`,
`ocr.correction_capture.test_facility_check_failed { code, jobId }`); then it
calls `ocr.learning_review_check(validationId, clean)`, for a rejected review
too, with what its own check found. Unless that answers true nothing more is
asked: the database has deleted whatever the document's reviews had recorded
(corrections, observations, showings) and judged the rules they helped again. A
check that fails or never runs leaves the review without its mark, and the OCR
worker's sweep then makes that deletion. For an accepted review it then
records the observations (each with the reading's content-free facts:
handwriting, confidence, a dose-specific check, who read it, hard page), then
calls `ocr.record_reading_corrections(validationId, respelled)` in its own
savepoint (`respelled`: the corrections that only write the value read another
way, `respelledFields`; they are kept and never count as misread); the database matches the stored corrections to the reading by `itemId` and keeps
the reader's own value for the field (from the reading, not the request), the
value saved, the field, the item and line boxes (page fractions; no image) and
the date, with no staff id. Every corrected field is kept with its reason, but
only `misread` rows say the reader was wrong. A correction of a note is never
recorded. When the stored reading could not be loaded, or the review is too
large to look at, it is not clean and nothing is recorded
(`ocr.learning.reading_not_loaded`, `ocr.learning.review_too_large`). A
failure is logged as `ocr.learning.review_failed`, `ocr.learning.rules_failed` or
`ocr.reading_corrections.record_failed { code, jobId }` and never fails the
save. Rows go with the reading content at the 7-day deletion.

## Paper readings (`hid-paper-reading-v2`)

The worker writes `provenance.processingContract` `hid-textract-v2` and a
`structured_payload` of contract `hid-paper-reading-v2`
(`src/ocr/reading/paper-reading.contract.ts`, a byte-for-byte copy of the
worker's `src/reading/contract.ts`; `reading-versions.spec.ts` pins the copy,
the processing contract and `PROMPT_VERSION` to the worker's files).

**Reuse.** `POST /api/v1/ocr/jobs` reuses an earlier job for the same source
object version, SHA-256 and provider only when it has an extraction with
`processingContract` `hid-textract-v2`, payload contract
`hid-paper-reading-v2` and `provenance.reading.promptVersion` equal to the
current `PROMPT_VERSION`. Old `hid-textract-v1` work and readings from an
older prompt are never reused. `OCR_AI_MODE` (`off` | `claude`, default
`off`) mirrors the worker's flag and must be set to the same value: with
`claude`, an extraction whose `reading.status` is `ai_off` or `ai_failed` is
never reused, so a new job reads the paper with AI. This API never calls
Claude. The worker's `OCR_AI_FACILITY_IDS` off-switch is not mirrored: a
switched-off facility gets a fresh Textract run instead of a reuse.

**Extraction list.** `GET /api/v1/ocr/jobs/:jobId/extractions` answers
`{ items: [...] }`; each item is `id`, `version`, `attempt`, `provider`,
`providerModel`, `rawText`, `confidence` (number or null), `createdAt`,
`structuredPayload` (the payload re-parsed through its contract: v2 exactly
as the contract defines it, v1 as `{ pages: [{ page, text, confidence }] }`,
`{}` when unreadable), `provenance` (versions, models, status and counts
only: `processingContract`, `adapter`, `operation`, `pageCount`, `lineCount`,
`sourceVersionBound`, `reading.{contract, status, promptVersion,
schemaVersion, firstPassModel, rereadModel, itemCount, flaggedPages,
droppedUngrounded}`; never token usage, geography or failure detail) and
`paperReading`, the view the check screen reads:

- `contract`: `hid-paper-reading-v2`, `hid-textract-v1`, or `null` when the
  stored payload breaks the contract (an unknown key, such as raw model
  output, or a broken rule); then nothing from it is shown.
- `pages[]`: `page`, `text` (v2: the page's line texts joined by newlines),
  `flagged`, `flagReasons`, `lines[]` (`id`, `text`, `box`, `confidence`,
  `handwritten`). v1 pages have `flagged: false` and no lines.
- `identity`: `nameAsWritten`, `dateOfBirthAsWritten`,
  `folderNumberAsWritten`, `sexAsWritten`, `lineIds`, `box` (null for v1).
- `items[]`: `id`, `kind`, `asWritten`, `plain`, `dateAsWritten`, `page`,
  `lineIds`, `box{left,top,width,height}`, `confidence`
  (`clear` | `check_carefully`), `checkReasons`, `checkReason`, `fields` (by
  kind), `prescription`, `readBy` (empty for v1).
- `reading`: `status`, `firstPassModel`, `rereadModel`, `rereadPages`,
  `droppedUngrounded`, `itemCount`, `promptVersion`, `schemaVersion` (null
  for v1).

Run `npm run start:dev`, `npm test`, `npm run typecheck`, or `npm run build` in
this directory. The authoritative platform documents define deployment,
security, persistence, and interface ownership.

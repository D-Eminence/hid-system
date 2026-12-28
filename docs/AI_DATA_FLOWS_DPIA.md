# AI and OCR data flows: inventory for the DPIA (read from code, 3 Dec 2026)

Scope: this tree, the "Discussed with the patient" branch (migration 0179), read at the commit that adds this file and read again where the re-review of 4 December found it stale (section G, and the lines it cites). It ports the inventory written for #177 (`f11044c6:docs/AI_DATA_FLOWS_DPIA.md`, 4 Nov 2026). Every path, line and statement below was read again in this tree, and every line number is this tree's.

Conventions:
- Paths into `services/ehr-api` are relative to `services/ehr-api/src/ehr/patient-records/` unless they say otherwise.
- Paths into `services/ocr-worker` are relative to `services/ocr-worker/src/`.
- Migrations are in `services/ehr-api/database/migrations/`.
- **Unverified** marks a statement that was not checked in this tree. Nothing here is a guess. A setting held outside the code (the AWS or Anthropic account, the deployment's environment) is marked **not visible in code**.

Six paths send data out:
- **A–B:** patient chat and staff chat ("Ask about this patient") send to Anthropic.
- **C–D:** the same two chats send text to AWS Bedrock for embeddings.
- **E:** both chats send documents to AWS Textract.
- **F:** the OCR worker sends documents to Textract. It then sends the text it reads, and for some pages the page picture, to Anthropic.

Section G covers migration 0179. It adds no new path, but changes what paths A and C may send.

**What changed since #177's inventory** (each point is detailed below):
- The OCR AI reading is merged in this tree (`services/ocr-worker/src/reading/`); #177 read it from an unmerged branch.
- That reading now runs in the US only: `inference_geo: 'us'`, gated by `OCR_AI_US_PROCESSING_APPROVED`. #177 recorded `'global'`.
- **It now sends page pictures**, which #177 recorded as never sent:
  - a flagged one-page PNG or JPEG is re-read with its picture;
  - hard pages are read with the picture, and the model may ask for enlarged crops of it.
  - By default the picture is sent even when the page's text had a number masked.
- Both OCR reading models now default to the same model at `high` effort.
- The OCR source and its reading content are deleted 7 days after the job finished (migration 0112), on by default. #177 recorded no deletion.
- Staff chat now has its own call limits: 2000 output tokens and 40 s.
- Fair claiming and `ocr.ai_usage` are migration 0107 here. #177 cited them as 0110.
- 0179 changes which lab results reach the patient chat (section G). It widens: a sensitive test marked "Discussed with the patient" can now reach it. It narrows: a critical result, which reached it before, now reaches it only while marked, and a result from an unfinished visit no longer reaches it.

The code calls Anthropic, Bedrock or Textract nowhere else. A search of the tracked files for those providers' endpoints, SDKs and the `ANTHROPIC_API_KEY` variable, excluding tests, found only:
- `services/ehr-api/src/config/environment.ts`;
- `services/ehr-api/package.json`, `bedrock-ai.service.ts`, `claude-ai.service.ts` and `patient-attachment-text.service.ts`;
- `services/ocr-worker/.env.example`, `services/ocr-worker/package.json`, `config.ts`, `reading/claude.client.ts`, `reading/zoom.ts` and `textract.provider.ts`.

A search for other AI providers' endpoints and SDKs (OpenAI, Google, Azure OpenAI, Mistral, Cohere) found none in code.

Three related places are outside this inventory:
- `apps/web/src/pages/admin/AdminAiProcessing.tsx:38-44`, a provider setting screen in the HID Migrate admin UI. It lists Anthropic, OpenAI and others. What it configures was not traced: **unverified**.
- `services/ocr-api`, which only creates the jobs that path F processes. It reads `OCR_AI_MODE` to decide whether an extraction may be reused, and does not mirror the worker's `OCR_AI_FACILITY_IDS` (`services/ocr-api/src/ocr/ocr-reading-switch.ts:4-11`).
- `apps/ehr` and `apps/ocr`, which show OCR jobs and extractions. They call HID's own APIs, not a provider.

---

## A. Patient chat → Anthropic Claude API (ehr-api)

**Trigger and who triggers it**
- A patient, signed in to their own record, calls `POST ehr/me/chat` (`patient-records.controller.ts:38-44`).
- The service checks `AI_ENABLED` first, and refuses with 503 `PATIENT_CHAT_DISABLED` when it is off (`patient-chat.service.ts:69`).
- The question must be 1 to 500 characters (`patient-chat.service.ts:71`).
- Each question makes one or two Claude calls:
  - a "plan" call (`patient-chat.service.ts:100`);
  - an "answer" call, only when the plan says records are needed (`patient-chat.service.ts:192`).
- The whole turn has 60 s (`patient-chat.service.ts:30`).
- Limits are held in memory, per process (`patient-chat.service.ts:157-172`):
  - 10 questions per patient per 5 minutes;
  - one question at a time per patient;
  - 150 questions in 5 minutes overall, and 8 at once, for patients and staff together (`patient-chat.service.ts:31-33`);
  - at most 1000 tracked keys.

**Endpoint and model**
- The request is a raw `fetch` to a fixed URL, `https://api.anthropic.com/v1/messages`, with `redirect:'error'` and no retries (`claude-ai.service.ts:196-204`).
- Headers are only `Content-Type`, `anthropic-version: 2023-06-01` and `x-api-key` (`claude-ai.service.ts:199-200`).
- Model: `AI_GENERATION_MODEL_ID`, default `claude-sonnet-4-6` (`services/ehr-api/src/config/environment.ts:68`). With `AI_ENABLED` it must match `^claude-[a-z0-9-]+$` (`environment.ts:145`).
- Patient calls have `max_tokens: 1200` and a timeout of `AI_REQUEST_TIMEOUT_MS`, default 20 s (`claude-ai.service.ts:50-53`, `environment.ts:72`).
- A JSON-schema `output_config` is sent when a schema applies (`claude-ai.service.ts:203`).

**Region**
- `inference_geo: 'us'` is hard-coded in the request body (`claude-ai.service.ts:202`). No config key changes it.
- With `AI_ENABLED`, startup fails unless `ANTHROPIC_PROCESSING_APPROVED` is true ("Direct Claude generation requires approved US processing", `environment.ts:70,149-150`).
- Each call checks that flag again, and the key (`claude-ai.service.ts:190-192`).

**What is sent**
- **System prompt:** fixed text only, with no patient data:
  - the assistant's purpose and limits (`claude-ai.service.ts:22-35`);
  - the patient-audience rules (`claude-ai.service.ts:37-41`);
  - the per-step instructions of the plan and answer calls (`claude-ai.service.ts:109-120`, `150-174`).
- **Messages** (`claude-ai.service.ts:100-106`):
  - up to 4 earlier exchanges from saved history. Each question is at most 500 characters and each answer at most 4000; only `ready` exchanges are replayed (`patient-chat-history.service.ts:160`);
  - the current question, at most 500 characters.
- **Answer call only:** the last user message is replaced by JSON (`claude-ai.service.ts:144-149`). It holds:
  - `question`;
  - `authorizedRecords`: each source's `number`, `title` and `content`, and, for records, `kind`, `provenance`, `quality`, `recordedAt`, `effectiveAt` and an `origin` label (`claude-ai.service.ts:136-142`);
  - `currentDate`, `relatedEvidence` (sources from the same encounter), `coverage`, `labComparisons` and `availability`.
- **How many sources:**
  - the semantic search keeps at most 12 (`patient-chat.service.ts:270`);
  - a dated question also adds the earliest and latest records of the kinds it asks about (`patient-chat.service.ts:187-188`);
  - the hard cap is 60 sources and 90,000 characters (`claude-ai.service.ts:133`).
- **`content`** is the canonical JSON of the record's title, dates, provenance, quality and fields (`patient-evidence.types.ts:88-89`).
- **Which records:** they come from the patient variant of the evidence query (`patient-evidence.query.ts:15-58,99-133`), the Lab service (up to 10 pages, `patient-evidence.service.ts:77-85`) and documents (`patient-evidence.service.ts:93`). They are then filtered by `patientEvidence()` (`patient-evidence.policy.ts:1071-1095`):
  - **Notes:** from completed visits only (`patient-evidence.policy.ts:1032`).
  - **Encounters:** completed ones only (`patient-evidence.policy.ts:1033`).
  - **Diagnoses:** confirmed only (`patient-evidence.policy.ts:1029`), with no clinician notes (`patient-evidence.query.ts:111-112`).
  - **Prescriptions:** an allowed status and a completed visit only (`patient-evidence.policy.ts:1030-1031`). Free-text instructions are not read (`patient-evidence.query.ts:115-116`).
  - **Test requests:** read without the clinical reason or priority, and with no sensitive test and no test without a code (`patient-evidence.query.ts:125-130`; a request with no code stays out marked or not, Ola's call of 8 Dec 2026).
  - **Vitals:** an explicit list of measures (`patient-evidence.query.ts:132`).
  - **Lab results:** an allow-list of fields that leaves out `correctionReason` (`patient-evidence.policy.ts:30-40`). Only results from finished visits are read, and sensitive and critical results are held back unless marked discussed (section G). Since #426 a result is also held back by its own value text, unit, reference range or specimen, or when its test has no code, and a mark releases it as it releases a sensitive name (Ola's call of 8 Dec 2026; section G).
  - **Imported records, prior import versions and the imported health profile:** fields are not allow-listed. Only `_`-prefixed keys are removed (`patient-evidence.policy.ts:1023`).
  - **Profile:** only `ageYears` and `sex` (`patient-evidence.policy.ts:1067-1069`).
  - **Documents and attachments:** the extracted text (from path E). The title is replaced by "Clinical document" or "Imported document" (`patient-evidence.policy.ts:1084-1085`).
  - **Sensitive items:** test requests, conditions and medicines on the sensitive lists are dropped, and so is a test request with no code (`patient-evidence.policy.ts:189-725,751-755,876-907,1026-1064`). A released Lab result of a sensitive test is dropped too, unless a clinician's "Discussed with the patient" mark is active on it (0179; section G); since #426 that holds as well for a result whose own value text, unit, reference range or specimen names a sensitive test, and for a result of a test with no code (Ola's call of 8 Dec 2026).

**Which patient**
- Only the signed-in patient. Row-level security limits rows to that patient, and a row for any other patient stops the request (`patient-evidence.service.ts:30-43`, refusal at `:35`).
- Every authorization in a turn must be for the same patient (`patient-chat.service.ts:79-86`).
- Other people's data can still go out inside free text: clinicians' or relatives' names in notes, imported records and extracted document text.

**Identifiers and redaction**
- The function is `redactIdentifiers()` (`patient-evidence.policy.ts:971-1014`). It removes:
  - emails (`:359`);
  - any `HID-…` Health ID or `HID xxxx` code (`:360-364`);
  - MRN, hospital, folder, card or file numbers after a keyword (`:365-366`);
  - NIN or BVN after a keyword (`:367`);
  - Nigerian phone numbers and `+…` international numbers (`:369-370`);
  - any bare 11-digit number (`:371`), or 4-4-3 digit groups (`:372`);
  - the patient's date of birth in many formats (`:373`, patterns at `:318-342`);
  - the patient's own full, first and last names (`:374-386`).
- It is applied to:
  - the question and the replayed history (`patient-chat.service.ts:94-97,135-141`);
  - free-text record fields: note `text`, document and attachment `text`, import `record`, `notes`, `structuredData` and `transcriptionText`, and health profile `medical_notes` or `medicalNotes` (`patient-evidence.policy.ts:46-51,1086-1087`);
  - the titles of notes and imports (`patient-evidence.policy.ts:52`).
- Name and date of birth are fetched only to drive this redaction (`patient-evidence.service.ts:44-61`).

**Free text that can still carry identifiers**
- Other people's names. Only the patient's own name is removed.
- The patient's name in forms the patterns do not build (`patient-evidence.policy.ts:937-938`). Names that are also common words are skipped when they appear alone (`COMMON_WORD_NAMES`, `:313`). Which exact forms are missed was not re-tested here: **unverified**.
- Addresses. There is no address pattern.
- Record numbers without a keyword, and phone formats that are neither Nigerian nor start with `+`.
- Fields outside the redaction list:
  - lab `textValue`;
  - import `category` and `infoType`;
  - every key of the imported health profile's `clinical_payload` except `medical_notes` and `medicalNotes`;
  - encounter type and vital `source`;
  - diagnosis and medication display text, and those records' titles.
  - None of these is in `FREE_TEXT_FIELDS` (`patient-evidence.policy.ts:46-51`). The list comes from #177; that each field reaches the model was **unverified** field by field.
- Answers saved before questions were cleaned are cleaned only when they are replayed (`patient-chat.service.ts:91-97`).

**Images:** none are sent. Only text.

**What comes back and where it is stored**
- The plan comes back as JSON (`claude-ai.service.ts:108-129`). The answer comes back as JSON blocks with citations (`claude-ai.service.ts:175-185`).
- The response is capped at 100,000 bytes (`claude-ai.service.ts:217`). A patient answer is capped at 3800 characters (`patient-chat-safety.ts:15`, `claude-ai.service.ts:183`).
- The server adds the follow-up lines for what the answer cites; the model does not (`patient-chat-safety.ts:8-13`, `patient-chat.service.ts:209-214`).
- Saved to `ehr.patient_chat_messages` (`patient-chat-history.service.ts:84-85`; table at `0066_patient_chat_history.sql:8-20`):
  - `question` (the cleaned question);
  - `reply` jsonb (answer, source metadata, coverage);
  - `source_bindings` (ids, versions, hashes).
- Audit rows store counts only (`patient-chat.service.ts:199-202`).
- A failure is logged as its category only, with no patient data (`patient-chat.service.ts:119-122`).

**Retention**
- Each patient keeps at most the last 10 messages, and nothing older than 30 days (`patient-chat-history.service.ts:34-38`).
- Old rows are pruned only when that patient next uses chat or opens the history: `save`, `read` and `context` call `prune()` (`patient-chat-history.service.ts:86,99,159`).
- The patient's "clear" deletes everything (`patient-chat-history.service.ts:176`).
- No scheduled deletion job exists. No code other than these services and their tests and scripts references the table.
- The state row cascades when the patient is deleted (`0066_patient_chat_history.sql:4`). The messages' foreign key to the state row has no `on delete` action (`0066_patient_chat_history.sql:19`). Whether deleting a patient removes the messages or is refused was **unverified**.

**Provider-side retention:** the request sets no retention header, no `metadata.user_id`, no `cache_control` and no tools (`claude-ai.service.ts:197-204`). Zero data retention, or any other Anthropic retention term, is an organisation or account setting: **not visible in code**.

---

## B. Staff chat "Ask about this patient" → Anthropic Claude API (ehr-api)

**Trigger and who triggers it**
- A staff user calls `POST ehr/patients/:patientId/chat` (`staff-patient-chat.controller.ts:10-22`).
- The user needs:
  - `ehr.note.read` (`staff-patient-chat.controller.ts:12`);
  - an active membership and session;
  - a consent decision with `read_records` scope for `direct-care`;
  - no break-glass access.
  - Code: `staff-chat-scope.service.ts:32-69`, decision checks at `:45-48`.
- Limits are held per staff account and facility (`staff-chat-scope.service.ts:55`).
- The whole turn has 48 s (`patient-chat.service.ts:30`).

**Endpoint, model and region:** the same code as path A (`claude-ai.service.ts:187-231`): the same URL, `AI_GENERATION_MODEL_ID` and the hard-coded `inference_geo:'us'`. Staff calls have `max_tokens: 2000` and a fixed 40 s timeout (`claude-ai.service.ts:50-53`).

**What is sent**
- The same structure as path A, with the staff rules (`claude-ai.service.ts:65-69`).
- **No patient-chat policy and no redaction:**
  - the question and history are sent as typed (`patient-chat.service.ts:136`);
  - records come from the staff variant of the evidence query (`patient-evidence.query.ts:93-97`). It keeps what the patient variant removes (`:110-122`): diagnosis notes, prescription instructions, and the test request's clinical reason and priority (base query at `:29-35`);
  - staff also keep refuted diagnoses, cancelled items (labelled by their status), restricted documents, file names, and the patient's name and date of birth (`staff-evidence.service.ts:14-19`);
  - lab fields include `correctionReason`, and every released current version is read, sensitive or not (`services/lab-api/src/lab/patient-results.service.ts:12-18`);
  - documents of any classification from completed visits are included (`patient-attachment-text.service.ts:47-50`). Their title is the **original file name** (`patient-attachment-text.service.ts:16,26,96`).
- A user with `identity.patient.read` (`staff-chat-scope.service.ts:17`) also gets a profile record with name, date of birth and gender (`staff-evidence.service.ts:120-127`). It can be selected as a source.
- Which record kinds are included follows the staff member's permissions (`staff-chat-scope.service.ts:12-18`).

**Which patient**
- Only the one patient whose record is open:
  - row-level security plus the patient filter (`staff-evidence.service.ts:103`);
  - a database client wrapper that refuses any row for another patient (`staff-evidence.service.ts:33-43`);
  - per-transaction `app.chat_*` settings (`staff-chat-scope.service.ts:61-63`), which the database checks (`0070_staff_patient_chat.sql:2-12`).
- Identifiers are **not redacted**. Name, date of birth, any Health ID, phone, NIN or folder number written in notes, imports or document text, and the names of third parties, can all be sent.

**Images:** none are sent.

**What comes back and where it is stored**
- Saved to `ehr.staff_chat_messages`: `question` as typed, `reply`, `source_bindings`, `permission_hash`, and the facility, account and membership ids (`staff-chat-history.service.ts:55-56`; table at `0070_staff_patient_chat.sql:28-34`).
- Row-level security limits rows to the same patient, facility, account and membership (`0070_staff_patient_chat.sql:35-38`). Reads also require the same `permission_hash` (`staff-chat-history.service.ts:105`).

**Retention**
- 30 days or the last 10 messages, pruned only when the same staff user next uses chat for that patient (`staff-chat-history.service.ts:97-101`).
- The staff "clear" deletes them (`staff-chat-history.service.ts:70-77`).
- No scheduled job exists. Rows cascade when the patient is deleted (`0070_staff_patient_chat.sql:34`).

**Provider-side retention:** as in path A. No header is set; account-level terms are **not visible in code**.

---

## C. Patient chat → AWS Bedrock embeddings (ehr-api)

**Trigger:** inside path A, when the plan picks `recordIntent = 'search'` and the patient has records (`patient-chat.service.ts:184`).

**Endpoint, model and region**
- `BedrockRuntimeClient({ maxAttempts: 1 })`, with **no region in code** (`bedrock-ai.service.ts:8`).
  - Region and credentials come from the AWS SDK's default chain, for example `AWS_REGION`. No HID config key sets them, and `S3_REGION` is not used here.
  - The deployed region is **not visible in code**.
- Model: `AI_EMBEDDING_MODEL_ID`, default `amazon.titan-embed-text-v2:0` (`environment.ts:71`). Whether a cross-region inference profile is configured instead is a deployment value: **not visible in code**.
- The call is `InvokeModel` with a body of `{inputText, dimensions:1024, normalize:true}` (`bedrock-ai.service.ts:13-18`).
- Input is capped at 6500 characters (`bedrock-ai.service.ts:12`). The timeout is `AI_REQUEST_TIMEOUT_MS` (`bedrock-ai.service.ts:18`).

**What is sent**
- Up to 4 new record chunks per question (`patient-chat.service.ts:234`). Each is up to 2800 characters of the cleaned record `content`, cut at a 2400-character step (`patient-evidence.types.ts:98-102`).
- The cleaned question (`patient-chat.service.ts:250`).
- The profile record (age and sex) is never embedded (`patient-chat.service.ts:220-223`).
- The records are the same cleaned ones as in path A, with the same redaction and the same remaining risks, and since 0179 they can include discussed results (section G).
- One patient only. No images.

**What comes back and where it is stored**
- A 1024-number vector (`bedrock-ai.service.ts:19-27`).
- Saved to `ehr.patient_evidence_chunks` with **no text** (`patient-chat.service.ts:239-242`; table at `0067_patient_chat_evidence.sql:27-37`). Each row holds `embedding vector(1024)`, `patient_id`, the source kind and id, its version and hash, `chunk_no` and `model_id`.

**Retention**
- On every patient search, vectors that no longer match the current cleaned records are deleted (`patient-chat.service.ts:249,275-295`). That includes records now withheld from the patient, for example after a withdrawn mark.
  - A kind is purged in full only when its coverage is complete. During a Lab outage only stale versions of listed records go.
- Otherwise vectors are kept until the patient record is deleted (cascade, `0067_patient_chat_evidence.sql:28`). There is no age limit and no scheduled job.

**Provider-side retention:** no options are set. Bedrock model-invocation logging and data handling are AWS account settings: **not visible in code**.

---

## D. Staff chat → AWS Bedrock embeddings (ehr-api)

**Trigger:** inside path B, on a search-type question (`patient-chat.service.ts:184`).

**Endpoint, model and region:** the same client and model key as path C (`bedrock-ai.service.ts:8-18`). The region is not set in code.

**What is sent**
- Up to 4 chunks per question from the **unredacted** staff records (`patient-chat.service.ts:234`). They include the profile record (name and date of birth), because only patient chat leaves it out (`patient-chat.service.ts:223`).
- The staff question as typed (`patient-chat.service.ts:250`).
- One patient only. No images.

**What is stored:** vectors only, in `ehr.staff_evidence_chunks` (`patient-chat.service.ts:239-242`; table at `0070_staff_patient_chat.sql:40-50`).

**Retention**
- When a record changes, its old-version vectors are deleted (`patient-chat.service.ts:244-246`).
- Otherwise vectors are kept until the patient is deleted (`0070_staff_patient_chat.sql:46`). There is no age limit and no scheduled job.

**Provider-side retention:** **not visible in code**.

---

## E. Chat document reading → AWS Textract (ehr-api)

**Trigger**
- During a records answer in path A or B, `prepareDocuments()` runs (`patient-chat.service.ts:179`, `patient-evidence.service.ts:22-28`). Staff chat runs it only when the user has both document and attachment permissions (`staff-evidence.service.ts:64`).
- It starts or polls at most 2 documents per question (`patient-attachment-text.service.ts:104-105`).
- Patient chat reads the patient's imported attachments and their documents classified `phi` (`patient-attachment-text.service.ts:52`).
- Staff chat reads documents of any classification from completed visits (`patient-attachment-text.service.ts:47-50`).

**Endpoint and region**
- `TextractClient({ region: S3_REGION, maxAttempts: 1 })`, default `eu-west-1` (`patient-attachment-text.service.ts:73`, `environment.ts:104`).
- Calls: `StartDocumentTextDetection`, then `GetDocumentTextDetection` (`patient-attachment-text.service.ts:129-130,143`).

**What is sent**
- Textract reads the whole file directly from S3, by bucket, key and version: a PDF, PNG, JPEG or TIFF. **The document's pictures are processed** (`patient-attachment-text.service.ts:104,129-130`).
- Plain-text files are read locally and never sent (`patient-attachment-text.service.ts:115-127`).
- Before any call, the stored object's version, SHA-256 and size are checked (`patient-attachment-text.service.ts:109-111`).
- The file may contain any identifiers and any third-party data. Nothing is redacted before Textract.

**What comes back and where it is stored**
- Textract returns text blocks. A line below 90% confidence, or with a word below it, becomes `[Unclear line omitted]` (`patient-attachment-text.service.ts:56-70`).
- The text (at most 200,000 characters), status, confidence, unclear-line count and page count are stored (`patient-attachment-text.service.ts:145-155,168-173`):
  - patient chat: `ehr.patient_attachment_extractions` and `ehr.patient_document_extractions` (`0068_patient_attachment_extraction.sql:3-15`, `0069_patient_document_evidence.sql:9-13`);
  - staff chat: `ehr.staff_attachment_extractions` and `ehr.staff_document_extractions` (`0070_staff_patient_chat.sql:52-77`).
- This stored text then goes to Claude and Bedrock through paths A–D. Patient chat redacts it first; staff chat does not.

**Retention**
- Kept indefinitely. The runtime role has no `DELETE` on these tables (`services/ehr-api/database/runtime-grants.sql:1614-1615,1624`).
- Foreign keys to the source file are `on delete restrict` (`0068_patient_attachment_extraction.sql:14`, `0069_patient_document_evidence.sql:13`). The staff tables cascade when the patient is deleted (`0070_staff_patient_chat.sql:58,72`).
- A job still processing after 6 days is marked failed (`patient-attachment-text.service.ts:136-141`).

**Provider-side retention:** no options are set. The AWS AI-services data-use opt-out is an organisation-level setting: **not visible in code**.

---

## F. OCR worker paper reading → Textract, then Anthropic (ocr-worker)

**Trigger and who triggers it**
- A staff user with `ocr.job.write` and `ocr.job.start` creates an OCR job in `ocr-api` (`services/ocr-api/src/ocr/ocr.controller.ts:24-25`).
- The worker claims jobs fairly across facilities (`repository.ts:46-51`; migration 0107; `config.ts:47-49`).
- The AI step runs only when all three hold (`reading/reader.ts:318-323`, `main.ts:23-24`):
  - `OCR_AI_MODE=claude`;
  - a client was built;
  - the facility is allowed by `OCR_AI_FACILITY_IDS`, where unset means every facility (`config.ts:15-29`).
- `OCR_AI_MODE=claude` also requires `ANTHROPIC_API_KEY` and `OCR_AI_US_PROCESSING_APPROVED=true`, or startup fails (`config.ts:190-198`).

**F1. Textract**
- Region: `AWS_REGION`, default `eu-west-1`. An optional `AWS_ENDPOINT_URL` can override the endpoint, and in production it must be HTTPS (`config.ts:62-63,180-182`, `textract.provider.ts:105-106`).
- PNG and JPEG are sent **as image bytes** to `DetectDocumentText`, or to `AnalyzeDocument` with `LAYOUT` (`textract.provider.ts:156-161`).
- PDFs are sent by S3 reference to `StartDocumentTextDetection` or `StartDocumentAnalysis` (`textract.provider.ts:170-175`).
- The mode is set by `OCR_TEXTRACT_FEATURES`, `text` (default) or `layout`. `FORMS` and `TABLES` are never requested (`config.ts:72`, `textract.provider.ts:18-21,39-42`).
- At most `OCR_TEXTRACT_MAX_PAGES` pages are read, default 20 (`config.ts:68`).

**F2. Claude**
- **Endpoint:** the Anthropic SDK with `baseURL` fixed to `https://api.anthropic.com` (`reading/claude.client.ts:12,259-260`).
  - SDK retries are off, and SDK logging is off (`reading/claude.client.ts:256-260`).
  - The worker's own retries are `OCR_AI_MAX_RETRIES`, default 4 (`config.ts:139`).
- **Models** (`config.ts:78-82`):
  - first pass: `OCR_AI_FIRST_PASS_MODEL`, default `claude-opus-5-5`, effort `high`;
  - re-read of flagged pages: `OCR_AI_REREAD_MODEL`, default `claude-opus-5-5`, effort `high`, for up to `OCR_AI_MAX_REREAD_PAGES` = 20 pages (`config.ts:140`).
  - Hard pages have their own effort, token, deadline and zoom settings (`config.ts:89-138`).
  - Adaptive thinking is on, and output uses a JSON schema (`reading/claude.client.ts:289-292`).
- **Region:** `inference_geo: 'us'` is a hard-coded constant (`reading/claude.client.ts:13,288`), gated by `OCR_AI_US_PROCESSING_APPROVED` (`config.ts:77,194-197`).
  - The region the API reports serving is recorded (`reading/claude.client.ts:571`, `reading/reader.ts:388`).
  - This matches the chat paths. #177's branch used `'global'`.
- **What is sent:** one request per page, plus re-reads.
  - **System prompt:** fixed instructions on how to read a paper medical record (`reading/prompt.ts:123-184`). It holds no patient data and is marked `cache_control: ephemeral` (`reading/claude.client.ts:298`).
  - **User message, text pass:** every Textract line of the page as JSON `{id, text, confidence, handwritten}`, after masking (`reading/prompt.ts:299-304`).
  - **Image re-read:** a flagged page is re-read **with the picture of the page**, base64, beside its lines and their boxes (`reading/claude.client.ts:299-302`, `reading/prompt.ts:352-356`). Conditions (`reading/reader.ts:832-847`, `reading/page-image.ts:176-197`):
    - `OCR_AI_IMAGE_REREAD`, on by default with `OCR_AI_MODE=claude` (`config.ts:151,202`);
    - a one-page, upright PNG or JPEG within the size limits;
    - a re-read model of known image tier.
  - **Hard pages:** a page flagged for handwriting or low confidence gets two best-guess reads with the picture (`config.ts:89-93`).
  - **Zoom crops:** the model may ask for up to `OCR_AI_ZOOM_MAX_CALLS` (default 4) enlarged crops per read (`config.ts:131-138`).
    - Each crop is cut in memory from the same verified bytes and sent back as an image (`reading/zoom.ts:10-15,226,320`).
    - Each crop is re-sent on every later turn of that read (`reading/zoom.ts:61-62`).
- **Which patient:** the document's patient. `ocr.jobs.patient_id` and `ocr.extractions.patient_id` may be null (`0013_durable_ocr_persistence.sql:30,93`), so a page may be read before its patient is confirmed. A search of the migrations found no later change to either column's `not null`.
  - A page can hold anyone's data: relatives, prescribers, or other patients on shared sheets. The prompt asks for prescriber names (`reading/prompt.ts:171-172`).
- **Redaction:** `createMasker()` replaces only Nigerian mobile numbers and bare 11-digit numbers (NIN-like) with `[hidden-number-N]` (`reading/masking.ts:9-10,24-34`). It is applied to each page's lines (`reading/reader.ts:352-354`).
  - **Names, dates of birth, ages, hospital or folder numbers, Health IDs, emails and addresses are not masked.**
  - The prompt asks the model to return the patient's name, date of birth or age, folder number and sex (`reading/prompt.ts:179-180,196-200`).
  - **The picture is not masked.** When the page's text had a masked number, the picture is still sent by default, and with it those numbers. `OCR_AI_IMAGE_MASKED_PAGES` is `send` by default; `text_only` keeps such a page to its text (`config.ts:152-157`, `reading/reader.ts:843-844`).
- **What comes back:** per-page JSON with `pageUnsure`, `identity` and `items` (`reading/prompt.ts:193-200`). The masked numbers are restored to their original values before storage (`reading/items.ts:375,481`).
- **Where it is stored:** `ocr.extractions`, written by `ocr.complete_worker_job` (`repository.ts:85`; table at `0013_durable_ocr_persistence.sql:88-110`):
  - `raw_text`: every line, unmasked (`worker.ts:422-430`);
  - `structured_payload`: the reading (`worker.ts:431`);
  - `provenance`: ids, counts, codes and models, never text (`worker.ts:422,433`).
  - The picture and the crops are never logged or stored (`reading/claude.client.ts:21-24`, `reading/zoom.ts:14`).
- **Usage counts:** stored per job, attempt and model in `ocr.ai_usage` (`repository.ts:127`; table at `0107_ocr_page_allowance.sql:839-855`).
- **Logs:** ids, counts and codes (`worker.ts:354`, events at `:27-340`). That no log line carries text was **unverified** line by line.

**Retention**
- `ocr.extractions` is insert-only for the worker's runtime role (`services/ehr-api/database/runtime-grants.sql:467`), and its foreign keys are `on delete restrict` (`0013_durable_ocr_persistence.sql:92-93,108-110`).
- **Deletion after 7 days** (migration 0112, `main.ts:26-27`, `source-deletion.ts:5-12`), on by default (`config.ts:54-59`):
  - 7 days after a document's latest job finished, the worker deletes every S3 version of the source;
  - the database then blanks `ocr.extractions.raw_text` and `structured_payload`, and the review content of the validations and confirmations;
  - it writes an ids-only audit row (`0112_ocr_source_deletion_7d.sql:92-107`).
  - `OCR_SOURCE_DELETION_ENABLED=false` stops it.
- No retention for `ocr.ai_usage` was found in code.

**Provider-side retention**
- No zero-data-retention or retention header is set.
- Prompt caching (ephemeral) covers the system prompt and, in zoom reads, the conversation (`reading/claude.client.ts:298,308-309`).
- Anthropic's code-execution sandbox was declined because it keeps page photos for up to 30 days (`reading/zoom.ts:10-11`).
- Anthropic account terms and the Textract data-use opt-out are **not visible in code**.

---

## G. "Discussed with the patient" (migration 0179): what it changes in paths A and C

0179 adds no provider call. It changes which lab results the patient chat may send: it widens what is sent in one way and narrows it in two.

**Before 0179** (this tree's base, 7434da01: lab-api's patient query and ehr-api's policy as they were, read at that commit):
- A sensitive test (by name, code or LOINC code) never reached the patient chat. lab-api's patient query left out sensitive names and LOINC codes (`7434da01:services/lab-api/src/lab/patient-results.service.ts:101-102`), and ehr-api's policy dropped a lab result whose name or code is on the sensitive list (`7434da01:services/ehr-api/src/ehr/patient-records/patient-evidence.policy.ts:273,410`).
- **A critical result did reach it.** Neither service looked at the abnormal flag for the patient: the query had no critical gate, and the policy's lab result check was `isSensitiveTest` only.
- **A result from an unfinished visit did reach it.** The query had no visit rule: results from open, cancelled or wrong-patient visits, and from Imported paper records visits, were read like any other (`7434da01:services/lab-api/src/lab/patient-results.service.ts:75-103`). The policy's completed-visit checks cover notes, prescriptions, test requests and encounters, not lab results (`7434da01:services/ehr-api/src/ehr/patient-records/patient-evidence.policy.ts:399-410`).
- So, before 0179, critical results and results from unfinished visits were sent to Anthropic (path A) and embedded by Bedrock (path C) like any other lab result. This tree's contracts say the same of a lab-api rollback: it "returns to today's exposure" (`docs/INTERFACE_CONTRACT.md`, the 0179 section).

**With 0179:**
- lab-api's patient query reads such a result only while a clinician's "Discussed with the patient" mark is active on its last released version, and only when its visit is finished (`services/lab-api/src/lab/patient-results.service.ts:366-418,444-451,473-480`).
- It says so in `_discussed`. ehr-api's policy holds back every gated result without `_discussed: true` (`patient-evidence.policy.ts:1034-1039,1044-1064`), and then strips the field (`patient-evidence.policy.ts:1023`).
- **The widening: a marked sensitive result can therefore be sent to Anthropic (path A) and embedded by Bedrock (path C).** It goes with the same cleaning and limits as any other lab result, without `correctionReason`.
- **Since #426 (staging `0e506f02`, merged into this branch on 8 Dec 2026), the widening covers more results.** #426 holds back a released result whose own value text, unit, reference range (read without the pregnancy words) or specimen type names a sensitive test, and a result of a test with no code (0166's name-only path). Ola's call (#258, 8 Dec 2026): each of these is gated as a sensitive name is, and released only while a clinician's mark is active on its last released version (`services/lab-api/src/lab/patient-results.service.ts:444-451`, `patient-evidence.policy.ts:1044-1064`). So a marked result of that kind can be sent to Anthropic (path A) and embedded by Bedrock (path C), as a marked sensitive result can; unmarked, it is sent nowhere, as #426 leaves it. A test request with no code is never sent, marked or not.
- **The narrowing:** a critical result is sent only while a mark on its last released version is active (before 0179 it was sent unmarked), and a result from an unfinished visit (an encounter not completed, an Imported paper records visit, a request cancelled or entered in error, or a route that ended wrong patient or entered in error) is not sent at all, marked or not (`0179_lab_result_discussions.sql:1409-1427`, `lab.result_visit_finished`; lab-api's query keeps only rows whose visit is finished, `services/lab-api/src/lab/patient-results.service.ts:480`).
- The server, not the model, adds "Talk to your doctor about what this result means." to an answer that cites it, and to a later reply in the same conversation (`patient-chat-safety.ts:8,55-76`, `patient-chat.service.ts:102-106,209-214`).
- Staff chat (paths B and D) is unchanged. Staff already read every released result (`services/lab-api/src/lab/patient-results.service.ts:12,377`).

**Who marks:** a clinician with `lab.result.discuss` and care access to the patient, through `POST lab/patients/:patientId/results/:resultId/discussion`. The mark is withdrawn through `.../discussion/withdrawal`. Clinicians with `lab.result.released.read` list the marks through `GET lab/patients/:patientId/result-discussions` (`services/lab-api/src/lab/result-discussions.controller.ts:22-49`). Since Ola's call 1 on the review of the merge with #426 (8 Dec 2026), the list also offers a result held back only by its own text: for the facility's own results, lab-api asks the database, under the clinician's own read grant, whether the value's text, unit, range or specimen names a sensitive test, and gets the answer only, never the text (`result-discussions.service.ts:68-100`). Nothing new is sent to a provider, and the list's response and audit row carry no result text.

**What is stored:**
- Marks and withdrawals are stored in `lab.result_discussion_events` (`0179_lab_result_discussions.sql:1358-1395`):
  - the result and version, the patient, the facility, who wrote the row (`actor_kind`: a clinician's row names the clinician's account, membership and facility; a withdrawal written by the owner-signed undo of 0179 names no member), the time, the idempotency key, the request digest and the correlation id;
  - for a withdrawal, a reason code and a reason of 8 to 500 characters.
- **The reason is stored only there**: never in `audit.events`, a log, an error or a response (`services/lab-api/src/lab/result-discussions.service.ts:21-23`).
- Every call that reaches the database writes an ids-only audit row (`result-discussions.service.ts:25-33`). Its details are the list's counts, the version and event number, and the reason code (`result-discussions.service.ts:186,204,229`). A row names the patient only when the requested id is a patient: for an id that is no patient, the id goes in `details.requestedPatientId` and the row has no patient (the backend review of #404, S2; `services/lab-api/src/audit/audit.service.ts`, `recordRequestedPatient`). Every call that passes lab-api's guard also gets the request interceptor's row, with no body. The guard's own refusals (not signed in, no membership at the facility, no permission) come first and write no lab-api row, as on every lab-api route (`services/lab-api/src/app.module.ts:23-24`; the live contract's "Audit").
- **None of this is sent to a provider.** Neither the mark, the clinician nor the reason is part of the evidence. lab-api sends only `_discussed`, which ehr-api strips.

**When a mark is withdrawn or the result changes:**
- The result is held back again.
- Saved exchanges bound to it are hidden (`patient-chat.service.ts:113-114`).
- Its patient vectors are deleted at the patient's next search, when Lab coverage is complete (`patient-chat.service.ts:275-295`).
- What Anthropic or Bedrock already received cannot be recalled from HID. Provider-side retention is as in paths A and C: **not visible in code**.

---

## Summary table

| Path | Provider and call | Region setting (where set) | Model (config key and default) | Data sent | Redaction | Images | Stored in HID | Retention |
|---|---|---|---|---|---|---|---|---|
| A. Patient chat | Anthropic `api.anthropic.com/v1/messages` (`claude-ai.service.ts:197`) | `inference_geo:'us'`, hard-coded (`:202`); gate `ANTHROPIC_PROCESSING_APPROVED` | `AI_GENERATION_MODEL_ID`, `claude-sonnet-4-6` | Fixed prompt, question, up to 4 past exchanges, up to 12 filtered records (plus dated ones), age and sex; since 0179, lab results from finished visits only, and sensitive or critical ones only while marked discussed (before 0179, critical results and results from unfinished visits were sent unmarked) | `redactIdentifiers` on question, history and free text (`patient-evidence.policy.ts:971`); others' names and some fields not covered | No | `ehr.patient_chat_messages` | 30 days or last 10, pruned on next use; clear deletes; no job |
| B. Staff chat | As A | As A | As A | Question as typed, history, up to 12 full records including name, date of birth, clinician notes, file names, every released lab result | None | No | `ehr.staff_chat_messages` | As A, per staff user's scope |
| C. Patient embeddings | Bedrock `InvokeModel` (`bedrock-ai.service.ts:13`) | Not in code: AWS SDK default chain | `AI_EMBEDDING_MODEL_ID`, `amazon.titan-embed-text-v2:0` | Up to 4 chunks (2800 characters) of cleaned records, plus question; no profile; since 0179, marked results | As A | No | `ehr.patient_evidence_chunks` (vectors only) | Purged when stale or withheld; otherwise until patient deleted |
| D. Staff embeddings | As C | As C | As C | Up to 4 unredacted chunks including profile (name, date of birth), plus question | None | No | `ehr.staff_evidence_chunks` (vectors only) | Old versions deleted; otherwise until patient deleted |
| E. Chat documents | Textract `StartDocumentTextDetection` (`patient-attachment-text.service.ts:129`) | `S3_REGION`, default `eu-west-1` | Not applicable | Whole PDF or image file by S3 reference; up to 2 per question | None | **Yes** | `ehr.{patient,staff}_{attachment,document}_extractions.extracted_text` | Indefinite; no delete grant |
| F1. OCR read | Textract `DetectDocumentText` / `AnalyzeDocument` (bytes), `Start…` (S3 reference) (`textract.provider.ts:156-175`) | `AWS_REGION`, default `eu-west-1` | `OCR_TEXTRACT_FEATURES` (`text`) | Whole page image or PDF | None | **Yes** | `ocr.extractions.raw_text`, `structured_payload` | Blanked 7 days after the job finished (0112), on by default |
| F2. OCR AI reading | Anthropic SDK, fixed base URL (`reading/claude.client.ts:12`) | `inference_geo:'us'`, hard-coded (`reading/claude.client.ts:13`); gate `OCR_AI_US_PROCESSING_APPROVED` | `OCR_AI_FIRST_PASS_MODEL` and `OCR_AI_REREAD_MODEL`, both `claude-opus-5-5` | Fixed prompt and every OCR line of each page; for flagged one-page PNG or JPEG pages, **the page picture**, and for hard pages up to 4 zoom crops per read | Phone and 11-digit numbers in the text only (`reading/masking.ts`); names, date of birth and folder numbers sent and requested; the picture is not masked | **Yes** (re-reads) | `ocr.extractions` (unmasked), `ocr.ai_usage` (counts) | Reading blanked after 7 days (0112); `ocr.ai_usage` no retention found |
| G. 0179 marks | None (changes what A and C send) | Not applicable | Not applicable | Nothing new is sent; a marked result joins A and C | As A | No | `lab.result_discussion_events` (reason text only here), `audit.events` (ids only) | No deletion in code: **unverified** beyond 0179 |

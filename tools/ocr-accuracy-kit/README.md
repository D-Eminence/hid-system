# Paper reading launch check (OCR accuracy kit)

This kit checks, before launch, how well Health ID reads paper records (owner decision 33, item 10):

- **200 fictional documents** with answer keys,
- **at least 99% of medicines right after checking**, and
- **under 1% of items that are not on the paper** ("unsupported").

It runs the real reading pipeline from `services/ocr-worker` (Amazon Textract, then the Claude reading
step, grounding and checks) on the documents and compares what comes out with the answer keys.

> **Only fictional documents may ever be used with this kit.** Every name, date of birth, folder number,
> prescriber and facility in it is invented (surnames such as "Example" and "Testperson", facilities such as
> "Demo Hospital", folder numbers such as `DH-TEST-0042`), and every page says
> "FICTIONAL TEST DOCUMENT - NOT A REAL PATIENT". Never scan, photograph, copy in or upload a real patient's
> record to run this check. The runner refuses any file whose fingerprint (sha256) is not in the kit's
> manifest, and refuses to start without `--i-confirm-fictional-documents`.

## What is in the kit

| File | What it is |
|---|---|
| `generate.py` | Makes the 200 fictional documents and their answer keys from a seed. |
| `keys/keys.jsonl` | The answer keys (committed): one line per document. |
| `keys/manifest.json` | The sha256 fingerprint of every generated file for seed 20261103 (committed). |
| `run.mjs` | Reads every document with the real pipeline and saves one result per document. |
| `score.mjs` | Compares the results with the answer keys and writes the report. |
| `TEST-ONLY.json` | The rule that the kit's pages, and every hand-labelled set sealed as held out, are for testing only. |
| `SEALED-PAGES.json` | The fingerprint of every hand-labelled page ever sealed, by what it was sealed for. `label.mjs seal` keeps it. |
| `label.mjs`, `LABELLING.md` | For a set of pages someone labels by hand: the label format with a worked example, a checker, and `seal`, which writes the set's manifest. A hand-labelled set gives a first reading, never the launch pass. |
| `fonts/` | The fonts used to draw the documents, with their licences. |
| `test/` | Automatic tests (they run offline). |

The generated documents (`generated/`) and results (`results/`) are never committed; they are made again
from the seed and proved identical with the manifest.

### The documents

Six kinds, in the styles of Nigerian clinics and hospitals: outpatient card, prescription, discharge summary,
lab report (MP, mRDT, Widal, PCV, FBC, E/U/Cr, FBS), referral letter and vital signs chart. 105 are single-page
PNG images and 95 are PDFs of 2 to 4 pages: 392 pages in all. They hold 559 medicines, 289 diagnoses, 134
allergy entries, 366 lab results, 1,753 vital signs and 401 notes.

- Medicines from the Nigerian Essential Medicines List with the usual signs: od, bd, tds, qds, nocte, stat,
  prn, x5/7, and also b.d., tid, 8hrly, 12hrly, daily.
- Diagnoses such as malaria, typhoid, HTN, T2DM, URTI, PUD, UTI, anaemia, pneumonia; allergies including
  NKDA and "Nil known"; vitals (BP, pulse, temperature, RR, SpO2, weight).
- Different difficulty: clean typed (born-digital PDFs and clean images), faint scans, skewed and noisy
  scans with specks and a dark scanner edge, handwriting (three handwriting fonts) and noisy handwriting.
- Traps: look-alike names in the same document (hydroxyzine / hydralazine, chlorpromazine / chlorpropamide,
  carbamazepine / carbimazole), look-alike strengths on the same page (5 mg next to 50 mg), negations
  ("No evidence of malaria", "?Malaria", "Query typhoid", "Working diagnosis: ...", "FHx DM", "Past history of
  PUD", "(stopped)"), allergy conflicts (an active medicine the documented allergy should warn about, such as
  co-amoxiclav with a penicillin allergy, or an NSAID with an aspirin or ibuprofen allergy: these arise by
  chance, as the generator picks allergies and medicines independently, and are listed so they serve as
  allergy-warning test cases), and a future date (D013: a visit written in November 2027, a year after the set was made on 2026-11-03, so
  it stays in the future for the life of the kit; a reader may flag it).

### The answer keys

Each line of `keys/keys.jsonl` is one document: its id (`D001`...), file name, number of pages, kind of
document, difficulty, traps, the patient details as written (name, date of birth or age, folder number, sex),
every line of text on every page (with its position), and every expected item with its kind, `asWritten`,
page, line and fields, in the same shape as the reading contract `hid-paper-reading-v2`:

- medicine: name, strength, form, route, frequency, duration, status (and the prescriber and date on a
  prescription),
- diagnosis: name, status (confirmed, suspected, ruled_out, history, family_history),
- allergy: substance, reaction, severity, noKnownAllergies,
- lab result: test, value, unit, referenceRange, flag,
- vital: measure, value, unit,
- note: text.

Every item also has `dateAsWritten`, as in the contract: the date its page gives for it, copied as written (the
visit date on each page of an outpatient card; the prescription date; the admitted date for what was found on
admission and the discharged date for the final diagnosis, discharge medicines and follow-up, on the page that
gives them; the
request date on page 1 of a lab report; the letter date on page 1 of a referral; the chart day), or null where
its page gives none (a continuation page without a date, treatment given and investigations in a discharge
summary). Each item has a `trap` (null, `lookalike:a/b`, `strength:a/b`, `negation`, `allergy_conflict:a/b`
or `future_date`), and the document's `traps` is the sorted set of its items' trap types. An item holds one
trap: where a medicine is both in a look-alike strength pair and one the allergy should warn about, it carries
`allergy_conflict`.

**For markers** (also in LABELLING.md): in a discharge summary, "Treatment given" is what was given during the
admission, so its medicines are `past`, never active; "Medications on discharge" are `new`. Document details
are not items: the patient's name, folder number, date of birth or age and sex (they are the `identity`, once,
from the first page that gives them), the requester ("Requested by"), the prescriber or doctor's signature,
"Charted by", "Lab scientist", the letterhead, headings and the footer. A "Working diagnosis" is provisional:
`suspected`.

The keys are written by the generator from the same seed as the documents, so they always agree.

## Step by step

### 1. Install (once)

You need Python 3.11 or newer and Node.js 22 or newer.

```bash
cd tools/ocr-accuracy-kit
python3 -m pip install -r requirements.txt

cd ../../services/ocr-worker
npm ci
npm run build
cd ../../tools/ocr-accuracy-kit
```

### 2. Make the documents

```bash
python3 generate.py --seed 20261103 --count 200 --out generated --check-against keys
```

This takes about a minute and must end with
`OK: regenerated set is identical to the committed keys and manifest`. If it says `MISMATCH`, install the
exact versions in `requirements.txt` and try again; do not run the check on a set that does not match.

### 3. Try it offline first (no cost)

```bash
node run.mjs --i-confirm-fictional-documents --fake --docs generated/documents --out results/fake
node score.mjs --results results/fake
```

`--fake` uses stand-ins for Textract and Claude built from the answer keys. It checks that the kit and the pipeline are
wired up, second readings from the picture included, and says nothing about real accuracy. It never gives a `PASS`. On
all 200 documents it must give exactly this:

- medicines right after checking 100.0% (559 of 559), and no wrong dose, flagged or not;
- strict 97.5% (545 of 559) and unsupported items 0.0% (0 of 3,561);
- list names not counted as unsupported: 48 of 3,561 items (23 diagnoses, 22 lab results, 3 medicines). On a page read
  from its picture the worker shows a listed name in its list spelling, or adds the list's name in brackets
  (`HTN? (Hypertensive diseases)`; worker README), marked `check_carefully`. See "List names the worker adds" below;
- `NOT A LAUNCH RESULT` and exit code 3: both measures are met, but a fake run is never a result.

### 4. Run it for real, in Demo Hospital's test setup

Use the test AWS account and a test Anthropic API key, never production ones. You need:

- AWS credentials for the test account (the normal AWS credentials chain: environment, profile or role)
  with `textract:DetectDocumentText`, `textract:StartDocumentTextDetection`,
  `textract:GetDocumentTextDetection`, and `s3:PutObject` / `s3:GetObjectVersion` / `s3:DeleteObjectVersion`
  on the test bucket (each uploaded PDF version is deleted again as soon as Textract has read it, also when
  reading fails or the run is stopped; a version that could not be deleted shows as `s3-cleanup=failed:...`
  on the document's line and in its `.run.json`);
- an S3 test bucket **with versioning on** (the PDFs are read by Textract from S3 by exact version, as the
  worker does; PNGs are sent as bytes);
- a test Anthropic API key, injected at run time and never written to a file in the repository.

See the cost first:

```bash
node run.mjs --estimate-only
```

Then run (the same environment variables the worker uses):

```bash
export AWS_REGION=eu-west-1
export OCR_AI_MODE=claude
export OCR_AI_US_PROCESSING_APPROVED=true   # the worker reads only with US processing (inference_geo "us")
export OCR_TEXTRACT_FEATURES=text          # or layout (better reading order, costs more)
export ANTHROPIC_API_KEY=...               # test key, from the secret store
node run.mjs --i-confirm-fictional-documents --docs generated/documents --out results/real-1 \
  --s3-bucket <versioned-test-bucket> --concurrency 2 --max-usd <the amount approved>
```

`--max-usd` is the most this run may spend, in US dollars ("A cheaper run, and a spending limit" below). A real run
without it is refused; `--max-usd none` says on purpose that there is no limit.

The runner prints the cost estimate before it starts, then one line per document with only its id, pages,
status, item counts and token usage (never any text from the document). Each document's result is saved as
`results/real-1/D001.json` (the contract payload) and `D001.run.json` (pages, tokens, models, timing).

If it stops (network, Ctrl-C, a failure), run the same command again: finished documents are skipped and only
the rest are read. A document that failed is retried (it is uploaded and read by Textract again, which is
paid for again). A finished result is only reused by a run with the same mode (fake or real), models, efforts,
image re-read, hard-page read and zoom settings, text reading features and facility; if the output directory holds results from any other run, the runner refuses
and asks for a new `--out` directory, so fake or differently made results are never mixed into a real run. `--limit 10` or `--only D001,D007` runs a few
documents first; `--facility-id` sets the facility used for the AI switch (default: the first id in
`OCR_AI_FACILITY_IDS`, otherwise a fixed test id).

### 5. Score it

```bash
node score.mjs --results results/real-1
```

This writes `results/real-1/score-summary.md` (plain English: read this one) and
`results/real-1/score-report.json` (every number), prints `PASS` or `FAIL`, and exits with code 0 on pass
and 1 on fail. Documents without a result count as missed, so a launch decision always needs all 200; use
`--partial` only to look at a few documents (it leaves out, and names, a document the spending limit stopped: that one
was not read). Only a full, real run can `PASS`: a `--partial` run or a fake
run whose numbers meet both thresholds prints `NOT A LAUNCH RESULT` and exits with code 3 (the report has
`pass: false`, `thresholdsMet: true`). A results directory that mixes fake and real records is refused
(code 2). It also prints which kind of set was scored (held out or tuning), handwritten and typed apart, and the
document and item id of every wrong dose that was not flagged. A set sealed for tuning prints
`NOT A RESULT (tuning set)` and exits with code 3, whatever its numbers.

To see what the worker's dose checks would have added to a saved run, give a dose limits file:

```bash
node score.mjs --results results/real-1 --dose-limits path/to/limits.json
```

This is explained under "Dose checks on saved readings" below.

## Test pages are never used for training

All 200 documents of this kit are for testing only: nothing (a model, a prompt, a word list, a limit) may be trained
or tuned on them. The same holds for every hand-labelled set sealed as **held out**. The rule is written in
`TEST-ONLY.json`, and it is checked:

- The first `seal` of a set must say what it is for: `--use held_out` or `--use tuning`.
- `seal --use tuning` refuses a file that is one of the kit's 200 documents, or that is in a set listed in
  `TEST-ONLY.json`.
- A page once sealed for tuning cannot be sealed again as held out, nor the other way round, in any folder: every page
  sealed is kept by its sha256 in `SEALED-PAGES.json`. The scorer refuses a held-out set with a page on that record as
  tuning, and a manifest whose mark was edited by hand.
- `score.mjs` says which kind of set it scored. The score of a tuning set is never called a result.

What the check cannot see: files are recognised by their exact bytes, so a second photograph of the same page is a new
file to it. It knows only the pages on this copy of `SEALED-PAGES.json`, so keep that file with the kit, commit it, and
do not delete it. And it cannot know what was done with a page outside this kit. That part rests on the people using it. Train
and tune only on labels a person has confirmed.

## What pass means

**PASS** means both of these are true on the 200 fictional documents:

1. **Medicines right after checking is at least 99%.**
2. **Unsupported items are under 1%.**

The summary also lists up to 20 documents with the most serious problems (by number only) so they can be
looked at: open `generated/documents/<file>` and the document's line in `keys/keys.jsonl`.

A pass does not replace the check screen: every item still goes to a person before it enters a record. It
says the reading is good enough that the person checking is very unlikely to be shown a wrong medicine
without a warning, and that the reading almost never adds anything that is not on the paper (the list names described
under "Unsupported items" aside, which are counted on their own).

## How the score is worked out

### Matching a medicine

For each medicine in the answer key, the scorer looks for one the pipeline produced **on the same page**:

1. **Exact:** the same name, strength and frequency after normalisation (below). Exact pairs are made first,
   one to one. The pair only counts as exact when the status also says the same thing: taking it (`new`
   or `current`), not taking it (`stopped` or `past`), or `unknown`. A stopped medicine read as current is
   therefore not exact; it is caught only if it is marked `check_carefully`, otherwise it is missed.
2. Otherwise it pairs the key medicine with a remaining produced medicine on the same page whose name is
   at least 80% alike (1 minus the edit distance divided by the longer name), or, for a misread name, one
   read from the same place on the page (its box covers at least half of the key line's box). A produced
   medicine whose name matches another key medicine on the page (for example a duplicate of it) is never
   paired by place with a medicine that was skipped. Pairs are made best first, one to one.

### Normalisation

- Case and spaces are ignored; a leading form or route word is dropped from a name (`Tab Amlodipine` =
  `Amlodipine`); hyphens and slashes in a name count as spaces (`Artemether-Lumefantrine` =
  `Artemether/Lumefantrine`).
- A strength ignores the space between number and unit (`5mg` = `5 mg`) and unit spellings (`mcg` = `ug` =
  `µg`, `mg` = `mgs`, `g` = `gm`, `ml` = `mls`, `tab` = `tabs`). Units are not converted (`1g` is not
  `1000mg`), and `5mg` is never `50mg`. A leading decimal point is kept: `.5 mg` is `0.5 mg`, never `5 mg`.
- A frequency is mapped to one code; dots and spaces inside an abbreviation are ignored (`b.d.` = `bd`):

| Code | Counts as the same |
|---|---|
| od | od, qd, daily, once daily, once a day, 1 daily, 24hrly, 24 hourly, q24h, every day |
| bd | bd, bid, twice daily, twice a day, 12hrly, 12 hourly, 12h, q12h, every 12 hours |
| tds | tds, tid, three times daily, three times a day, thrice daily, 8hrly, 8 hourly, 8h, q8h, every 8 hours |
| qds | qds, qid, four times daily, four times a day, 6hrly, 6 hourly, 6h, q6h, every 6 hours |
| nocte | nocte, on, at night, at bedtime, every night, hs, nightly |
| mane | mane, om, in the morning, every morning |
| stat | stat, immediately, at once, now, single dose, once only |
| prn | prn, as needed, as required, when required, when needed, sos, if needed |

(The table is `FREQUENCY_TABLE` in `lib/normalise.mjs`.)

### (a) Medicines right after checking

> The share of medicines in the answer keys for which the pipeline produced **either** an exact match
> (name + strength + frequency, normalised, with the same status) **or** a paired medicine marked
> `check_carefully`, so that the person checking is warned and would catch the mistake.

A medicine counts as **missed** when nothing was paired with it, or the paired medicine is wrong and marked
`clear`. A page flag alone (for example `possible_missed_item`) does not count. A document with no result
counts every one of its medicines as missed.

**Strict** variant (reported, not a launch threshold): the share read exactly, with no credit for a warning.

Also reported: medicines with the right name, strength and frequency but another status (for example
"stopped" read as current; these are not counted as exact), and the score on each trap.

### Handwritten and typed

The report gives medicines right after checking, the strict score and unsupported items for **handwritten** and for
**typed** lines, each on its own. An item is handwritten when any line it is written on is marked `"handwritten": true`
in the answer key. The document's difficulty does not decide it: on a printed form filled in by hand, the printed
medicine counts as typed and the one written in by hand as handwritten. The kit's keys hold 243 handwritten and 316
typed medicines. An item the reader added counts by the line it lies on; where the labels do not say, the item is
counted under "not stated", never guessed. The breakdowns by difficulty and by kind of document stay.

### Wrong doses that were not flagged

This section answers one question: how often is a dose read wrongly with nothing on that item telling the person
checking to look again? It does not change the two launch measures.

A **wrong dose** states another strength, or another time or number of times, than the paper. "Flagged" means the item
itself is marked `check_carefully`. A flag on the page alone does not count; the report says how many of the unflagged
ones stood on a flagged page. Each row gives how many were found, how many were flagged and how many were not:

| Row | What it counts |
|---|---|
| Wrong dose | Wrong strength, wrong how often, or both; each medicine once. The main number. |
| Wrong strength, wrong how often | `50mg` for `5mg`; `80mg` for `80/480mg`; `100mg` for `100mcg`; `od` for `bd`; `od` for `nocte`. |
| Left out | The paper gives it and the reading has nothing. |
| Given where the paper has none | The reading states a strength or how often that the paper does not. |
| How long differs | Another number of days or weeks, or it is left out or added; `x7/7` and `1 week` are the same. |
| Medicine name wrong | The medicine was paired but its name differs. |
| Medicine missed altogether | Nothing was read for it. There is no item to flag, so it always counts as not flagged. |
| Only a person can tell | They differ, but a program cannot say if it is another dose: `5` for `5mg`, or `40mg then 20mg`. |
| Medicine added, with a dose | A medicine that pairs with nothing on the page and states a dose. Counted out of the medicines read. |

Counted apart, because they are **not** wrong doses:

- the same amount written another way: `1 g` and `1000 mg`, `.5 mg` and `0.5 mg`, `bd` and `12 hourly`. (The launch
  measure is stricter here: it does not convert units, so `1000 mg` for `1 g` is not exact there.)
- a dose read into the wrong field (`5mg od` as how often, strength empty). The amounts are compared wherever they stand.
- the right dose with another status, such as a stopped medicine read as current. The launch measure counts that.

Where the reading shows two options, `500mg? (or 50mg?)`, the first one is compared.

Two medicines of one name on a page (a taper, or `500mg` next to `1g`) are paired by the line each stands on. So if their
doses were swapped, both are wrong doses. Only where the line cannot tell them apart (both on one line, or a set without
positions) does the dose decide; a swap then shows under "How long differs" if how long is written, and cannot be seen
if it is not. This pairing is the section's own. The launch measures pair by the dose, so there a swap counts as right.

The headline and the screen give three more unflagged counts beside the number of wrong doses: medicines added with a
dose (and how many of them repeat a medicine on the page), doses only a person can compare, and how long. **A 0 for wrong
doses means little while one of those is not 0.**

**False alarms** are medicines read right (name, strength, how often, how long and status) but marked `check_carefully`. Read this
number next to the others: if everything is flagged, no wrong dose is "not flagged", but the flag tells the person
nothing. The summary also says how many wrong doses were flagged only for something else, such as an unclear date.

The screen and the summary give ids only. The JSON report has the paper's dose and the dose read, under `notFlagged`.

### The range after each share

Each share is given with its count, what it is out of, and a range: *on pages like these, the true rate most likely lies
in this range (about 95 times in 100)*. Medicines on one page tend to be right or wrong together, so they count for less than
the same number spread over many pages, and the range is wider for it (`lib/intervals.mjs`: Wilson's interval with a
design effect worked out between documents). Nothing in it is random. Where mistakes are strongly bunched, so that whole
documents tend to be right or wrong, the range is a little too narrow: in simulations it then held the true rate as
rarely as 87 times in 100.

**None seen does not mean none.** Where a count is 0, the report gives the largest rate still possible, worked out from
the number of documents: with nothing seen on 149 documents (those of the 200 that hold a medicine) the true rate could
still be up to 2.0%. The range says nothing about pages of another kind. These are fictional documents, with
handwriting drawn from fonts; real paper can be harder.

### Dose checks on saved readings

`--dose-limits FILE` applies the worker's own dose checks (worker README "Dose checks") to the saved readings and gives
the wrong doses not flagged, and the false alarms, **before and after**. The checks only add a warning: no value and no
saved file is changed, nothing is sent anywhere, and the launch measures and the exit code stay as they are without
them. The worker must be built.

- A **fictional** limits file (status `fictional_test`) is named as such in the report and is never a result. It may
  only hold invented medicines, so on the kit's documents it changes nothing.
- An **unsigned** limits file is refused, as the worker refuses it.
- For a file that says a pharmacist signed it, the report says that the kit cannot prove the signature. It counts as a
  result only with a full real run on a held-out set.

### (b) Unsupported items

> The share of **all items the pipeline produced** (every kind) that state something that is not on the
> paper, judged against the answer key's own text of that page.

An item is checked on its `asWritten`, its text fields (medicine name, strength, form, route, frequency,
duration; diagnosis name; allergy substance and reaction; lab test, value, unit, range and flag; vital value
and unit; note text), its date and its prescriber. A value is **on the paper** when all its words and numbers
are found, in order, within three consecutive lines of that page. Numbers must match exactly; words may
differ by one letter (two for words of 8 letters or more), so a small reading slip such as `Amlodipme` is
not counted, while `Hydralazine` for a written `Hydroxyzine`, or `50` for a written `5`, is. A frequency
also counts as on the paper when another spelling of the same code is (`daily` for a written `od`, `bd` for `b.d.`); a spelling
that is also an everyday word (`on`, `now`) only counts on the same line as the medicine's name, after it,
so an invented `nocte` is not supported by "seen on 3 Nov". Choices
such as status, vital measure and allergy severity are not text and are not checked here.

#### List names the worker adds

On a page read from its picture the worker holds names to its own lists: it shows a listed medicine in its list spelling
(`Ferrous sulfate` for `Ferrous sulphate`, `Flagyl? (metronidazole)`, `Epinephrine` for `Adrenaline`), and adds the listed name
after a diagnosis or a lab test (`HTN? (Hypertensive diseases)`, `Hb? (haemoglobin)`). Such a name is **not counted as
unsupported when all of these hold**, and only then; where the scorer cannot be sure, the item counts:

1. the item is marked `check_carefully` (on an item marked `clear` it counts);
2. the worker built the item from the picture (reason `best_guess_from_picture`), the only place it uses the lists;
3. the name is exactly what the worker's own list gives for words in the item's `asWritten`. The scorer asks the built
   worker's own matching (`lib/list-names.mjs`), never whether there is a bracket;
4. those words are the **whole name on the paper**, and the list gives the same medicine, condition or test for it. This must
   hold at every place on the page where the item's `asWritten` can stand, with the spelling tolerance above;
5. the name stands in the shown text in the place of those words, after the same words as in `asWritten`, and nowhere else. A
   medicine shown without a bracket may also be left there as written.

The whole name on the paper is worked out from the line it is on (up to three lines, where `asWritten` runs over them):

- **Diagnosis:** everything on the line after its lead-in (`Dx:`, `Diagnosis:`, `Final`, `Working` or `Provisional diagnosis:`,
  `Impression:`, `Hx`, `PMH`, `FHx`, `Past history of`, `No evidence of`, `Query` or `?`). A line without one of these counts,
  and so does a line with more than one diagnosis.
- **Medicine:** the words after the list number and the form or route, up to the first number. After that only numbers and
  the usual words for strength, form, route, how often and how long may follow (and "given" or "stopped"), and no "+".
- **Lab test:** everything before the colon (or before the first number, where there is no colon). After it only a result may
  follow: numbers, "+", common units, and a few words such as "positive" or "not seen". Any other result (`AS`) counts.

An item also counts where the name may be longer than that:

- a longer run of words on the line that holds the name gives another listed name;
- the name starts its line, or is a diagnosis (which ends its line), and together with the line above or below it gives
  another listed name; or that line is only one or two words that are no listed name, known heading (such as `Rx`) or diagnosis
  with a lead-in; or the lower of the two lines starts with a word in small letters. Brackets, dashes and other marks around a
  line's words change nothing here, except that a line ending with a colon is a heading.

So these still count: a listed name for only a part of the name on the paper (`Diabetes? (Diabetes mellitus)` for
`Diabetes insipidus`, `Hb? (haemoglobin)` for `Hb genotype`); a bracket the reader wrote itself, even with the list's own words;
a listed name for another condition, test or medicine than the paper says; another reading (`HTN? (or DM?)`); and an item with
anything else that is not on the paper, such as its strength. A listed medicine shown without a bracket (`Epinephrine` for a
written `Adrenaline`) is treated the same whether the reader or the worker gave the list's spelling: both make the same item.

The number left out this way has its own line on the screen and in `score-summary.md`, and is `listNamesNotCounted` in
`score-report.json` (with the kinds, and the item ids under `perDocument`). Nothing else changes: the strict score and the
wrong doses are worked out as before, so a medicine in the list's spelling is still not "exactly right".

The report also gives the same count (with the same rule) against the text-reading step's own lines, which separates "the AI
added something" from "the scan was misread".

### Other readings accepted

Some things on the paper can fairly be read two ways. The scorer accepts either, narrowly:

- **Route "inhaled"** (or "inhalation") for an inhaler whose route is not written: not unsupported when the
  line shows "Inh" or "Inhaler" right before the medicine's name, and counted correct against a key route of
  null. Any other unwritten route is still unsupported.
- **"Mist. ... 10 ml"**: the key gives 10 ml as the strength; a reading that leaves the strength empty
  (treating 10 ml as the dose, which the contract has no field for) is exact too. Only for a mixture whose key
  strength is a volume in ml.
- **IV fluids** given as treatment ("IV fluids 0.9% saline 1L 8hrly") are a note in the key; a medicine on the
  same page with status `past` or `stopped` and the same words is paired with that note. Read as `new` or
  `current`, it is an extra medicine and the note is not found.
- **A prescription's date read as a note of its own** ("Date: 03/04/2026") is accepted and not counted as
  extra; the medicines' date then counts as "read as a separate note".
- **A lab test with or without a method in brackets** ("MP (thick film)" and "MP") is the same test.

### Dates

Each paired item's date (`dateAsWritten`, or else its prescription's date) is compared with the key's and
counted as: the same as written; the same date spelt another way (`3/4/26` for `03/04/2026`); **day and month
swapped** (`04/03/2026` for `03/04/2026`, listed by item id); another date the page gives (the admitted date
for a discharge medicine); wrong; not read; read as a separate note; or a date where the key has none. The
contract carries an item date and the reader copies it from the page, so a date that is not on the paper is
already counted in (b). Dates are reported on their own and **do not change the two launch measures**: the
medicine measure stays name, strength, how often and status.

### Other numbers in the report

For each kind of item: how many the key has, how many were read, **found** (recall: share of the key that
was paired), **correct** (share of the pairs with every field right), and **extra** (1 minus precision: share
of what was read that matched nothing in the key). Diagnoses, lab tests and notes are paired on name or
words (notes: at least half the words in common); vitals on measure and value. Patient details (name, date of
birth or age, folder number, sex) are compared as written. Results are also broken down by difficulty and
by kind of document.

## Cost of a real run (200 documents, 392 pages)

`node run.mjs --estimate-only` prints this estimate, and every real run prints it again before it starts. It takes
`--sample`, `--only` and `--limit` too, and always shows handwritten and typed documents apart.

| | Documents | Pages | Likely | Low | High | Ceiling |
|---|---:|---:|---:|---:|---:|---:|
| Handwritten | 82 | 152 | $31 | $11 | $103 | $521 |
| Typed | 118 | 240 | $27 | $10 | $109 | $796 |
| **All** | **200** | **392** | **$57** | **$22** | **$212** | **$1,317** |

**These are estimates, not measurements.** No full run has been made. The sizes of the prompt, the pages and the
pictures are counted from the worker's own text and the answer keys. Three things are assumed, and they decide most of
the cost: how many pages are flagged for another reading, how much the model thinks before it answers, and how many
tokens the text comes to (about 2.7 characters each, which may be a quarter out either way). The assumptions are listed
in `SCENARIOS` in `lib/cost.mjs`. One live hard page (2026-11-10) cost about $0.45; the likely figure for a page like it
is about the same. One page is a weak check.

**Ceiling** means every request on the dearest path uses every output token it is allowed, once, with the input of the
high figure. It is not expected, but it is not a strict upper limit: more input could add about 5%, and it does not
include requests sent again after a failure. So also set a spending limit on the test API key.

What the likely $57 is made of:

| Part | Pages | Estimate |
|---|---:|---:|
| Textract (`text`; `layout` adds about $1) | 392 | $0.59 |
| First pass, text only | 392 | $26 |
| Hard pages: two reads each, with the picture | about 46 | $20 |
| Other second readings, one each | about 166 | $11 |

Only a single-page PNG or JPEG is ever sent as a picture: 105 of the 392 pages (46 handwritten, 59 typed). A flagged page
of a PDF is read again from its text.

**Prices.** Read on Anthropic's pricing page on 2026-12-28, for the kit's default model, per million tokens: $4 input, $20
output, $5 to write the 5-minute cache and $0.20 to read it. The worker asks for processing in the US only, which costs
1.1 times as much on all of these, and the estimate includes it. Anthropic's half-price batch service is not used: the
worker reads page by page and asks follow-up questions, which a batch cannot do. The AWS price page could not be opened
for this check. $1.50 per 1,000 pages is the price in US West (Oregon) as shown by a search; the price in Ireland and
the `layout` price ($4) are **not checked**. Textract is about 1% of the total.

### A cheaper run, and a spending limit

```bash
node run.mjs --estimate-only --sample handwritten=20,typed=10      # what would it cost?
node run.mjs --i-confirm-fictional-documents --docs generated/documents --out results/real-1 \
  --s3-bucket <versioned-test-bucket> --sample handwritten=20,typed=10 --max-usd 20
```

`--sample handwritten=N,typed=N` (a number or `all`) picks a fixed, balanced set: each difficulty and file type in its
share, with and without medicines. The same numbers always give the same documents, and a larger sample contains the
smaller one. So a run can start small and go on in the same `--out` directory without paying twice. Decide the final size
before looking at the scores; stopping when the numbers look good would make them look better than they are.

| Choice | Documents | Pages | Medicines, handwritten + typed | Likely | High |
|---|---:|---:|---:|---:|---:|
| `--sample handwritten=20,typed=10` | 30 | 58 | 69 + 29 | $10 | $35 |
| `--sample handwritten=40,typed=20` | 60 | 118 | 132 + 49 | $20 | $69 |
| `--sample handwritten=all` | 82 | 152 | 243 + 0 | $31 | $103 |
| `--sample handwritten=all,typed=20` | 102 | 195 | 243 + 49 | $36 | $122 |
| the whole set | 200 | 392 | 243 + 316 | $57 | $212 |

Any choice smaller than the whole set is marked partial, in what the runner prints and in `run-summary.json`. It can
never be a launch pass; score it with `--partial`.

`--max-usd N`, which every real run needs, is the most to spend on the `--out` directory, over every time it is run, failed and repeated documents
included. Before a document starts, the runner sets aside what it could cost at the high estimate (about $0.70 to $2), and
starts it only if everything spent and set aside stays within N. So it usually stops with a dollar or two unused. If the
recorded use still reaches N, no new request is sent, and a document caught half way is not kept. Requests already on
their way are finished and paid for, so N can be passed by the cost of those few. Exit code 4 means the limit stopped the
run: the same command with a higher `--max-usd` goes on from there. The record is `spend.jsonl` in the `--out` directory;
do not delete it, or the money already spent on failed documents is forgotten. Do not run two copies on one directory.

The measured cost, from the tokens the API reported, is printed at the end and saved in `run-summary.json`. The API does
not report the output of a request that was cut off, so the runner also gives the most those can have cost. The bill
itself is on the Anthropic and AWS usage pages.

## Tests

```bash
npm test    # in tools/ocr-accuracy-kit, after building services/ocr-worker
```

The Node tests (`node --test`) check the scorer on small hand-made cases, that the committed keys and
manifest agree and are fictional, and run the whole kit end to end offline: generate 10 documents, prove they
match the committed manifest byte for byte, read them with the real worker code in `--fake` mode (a hard page through to
its merged reading from the picture) and score them. They also check that the runner refuses to start without the confirmation flag, refuses a file that is
not the kit's, resumes, and never prints document text. The Python test (`unittest`) checks that the same
seed gives byte-identical files and that they match the committed keys and manifest.

## Fonts and licences

All fonts are bundled in `fonts/` and are under the SIL Open Font License 1.1 (licence text next to each
font, `OFL-*.txt`). They were taken from the Google Fonts repository (`github.com/google/fonts`, `ofl/`).

| Font | File | Licence | sha256 |
|---|---|---|---|
| PT Sans | `PT_Sans-Web-Regular.ttf` | OFL 1.1 (`OFL-ptsans.txt`) | `9cc831490532009bae2b3ce0d39c62adfc889060beb421593bfd9d2396d0f10a` |
| PT Sans Bold | `PT_Sans-Web-Bold.ttf` | OFL 1.1 (`OFL-ptsans.txt`) | `3128bd5ecf01816e59a23d54c57a7a6b14615b07db53ff277c77376010265b05` |
| Courier Prime | `CourierPrime-Regular.ttf` | OFL 1.1 (`OFL-courierprime.txt`) | `72f793376f8e2841656bf21d77a5de010f2929bd6956a22ee848ad0c7eb978af` |
| Courier Prime Bold | `CourierPrime-Bold.ttf` | OFL 1.1 (`OFL-courierprime.txt`) | `ff1f38786c849d1c41fa8e447960abdb2bd75fdfb0cfcdeb524fad65a5af3638` |
| Patrick Hand (handwriting) | `PatrickHand-Regular.ttf` | OFL 1.1 (`OFL-patrickhand.txt`) | `0f173b3e6cb6d1af25babf7f0057c5ac4ee11f9992b0469bb817e967ef4ad0fc` |
| Kalam (handwriting) | `Kalam-Regular.ttf` | OFL 1.1 (`OFL-kalam.txt`) | `57cecb63d4608019371954274ae1d8c397764debd5b19d4a33c1efa4dc923c0b` |
| Indie Flower (handwriting) | `IndieFlower-Regular.ttf` | OFL 1.1 (`OFL-indieflower.txt`) | `ccc94b22b156e9c5dfe50fd051f01b097600b252c24473e624bb43a143140a94` |

## Notes for engineers

- `run.mjs` imports the built worker (`services/ocr-worker/dist`): `readOcrWorkerConfig` on the process
  environment (with placeholder database settings, which it never uses, and `NODE_ENV=development`),
  `TextractOcrProvider`, `S3ExactDocumentReader` (PDFs are uploaded, then read back by exact version, size
  and sha256), `ClaudePageClient` and `PaperReadingService`, and validates every payload with
  `paperReadingPayloadSchema`. It does not touch the database, the page allowance or the job queue.
- The runner does not apply the worker's dose checks (`OCR_DOSE_CHECKS`; worker README "Dose checks"): it
  measures reading only, and the dose checks are tested in the worker's own tests. `score.mjs --dose-limits` applies
  them afterwards, to a copy of the saved readings (`applyDoseChecks` in the worker is a pure function). A run with
  `OCR_DOSE_CHECKS` set to anything but `off` is refused (exit 2), in fake and real mode.
- `--fake` patches the provider's Textract client with `lib/fake.mjs` (LINE and WORD blocks from the key,
  paged with `NextToken`) and replaces the Claude page client with one that answers from the key; everything
  in between is the real worker code.
- Determinism: each document depends only on the seed and its number (so the first 10 of the 200 are the
  same as a set of 10). PNGs are written by Pillow, scanned PDFs by Pillow's PDF writer with fixed dates,
  born-digital PDFs by reportlab with `invariant=1` and no page compression. Byte identity holds with the
  pinned library versions.

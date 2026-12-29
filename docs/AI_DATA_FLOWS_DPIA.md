# AI data flows: what "Discussed with the patient" (0180) changes, for the DPIA

This page covers migration 0180 and the services released with it, and nothing else. It is written from the code. The
rules are in `docs/INTERFACE_CONTRACT.md`, section "0180.", and in the header of `0180_lab_result_discussions.sql`.

## No new path

0180 adds no provider and no provider call. It sets which lab results two existing paths of the patient's own chat may
carry: the answer (Anthropic) and the search index (AWS Bedrock embeddings). The staff chat does not change.

## The rule

A lab result can be sent on those two paths only when all of these hold:

- it is on the patient's own record, not on a record merged into it (0175);
- it is released, and its visit is finished (`lab.result_visit_finished`);
- if it is sensitive or critical, or any version released before it was, a clinician's "Discussed with the patient" mark is
  active on its last released version. So a corrected result keeps its hold, even when the correction is itself neither.

A result is sensitive by its test's name or code, by its own text (value, unit, reference range or specimen), or because
its test has no code. It is critical when the laboratory person picked the critical flag for it. A test request with no
code, or for a sensitive test, is not sent, marked or not.

lab-api applies the rule in its patient query (`patient-results.service.ts`) and ehr-api applies it again
(`patient-evidence.policy.ts`).

## What is new in the processing

A sensitive or critical result can be sent to the two providers once a clinician has marked it as discussed. It goes with
the same fields and the same cleaning as any other lab result, without the reason for a correction. The server, not the
model, adds "Talk to your doctor about what this result means." to an answer that cites it.

Not sent: the mark, who made it, when, and the reason for a withdrawal.

## When a mark is withdrawn, or the result is corrected

- The result is held back again. A corrected release needs a new mark, whatever the correction says.
- Saved chat exchanges that used it are hidden.
- Its search vectors are deleted at the patient's next search, once Lab has answered in full.
- When a record merge is undone, Health ID withdraws every mark made through it.

This changes what is sent from then on. How long a provider keeps what it has received is set by the account's terms, not
by this code.

## What Health ID stores

| Where | What |
|---|---|
| `lab.result_discussion_events` (append-only) | the result and its version, the patient, the facility, who marked or withdrew, when, the merge link if there was one, and for a withdrawal a reason code and a reason of 8 to 500 characters |
| `audit.events` | ids, counts, the version and the reason code, never the reason's text |

A clinician's reason is kept in `lab.result_discussion_events` only: it is not in the audit row, a log, an error or an
answer. Marks need the permission `lab.result.discuss` (doctors and clinicians) and a direct-care write grant for the
patient; the list needs `lab.result.released.read` and a read grant.

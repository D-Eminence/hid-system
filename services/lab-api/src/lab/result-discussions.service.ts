import { Injectable } from '@nestjs/common';
import type { LabResultDiscussionEvent, LabResultDiscussionItem, LabResultDiscussionList, LabResultDiscussionRecorded,
  LabResultDiscussionWithdrawn } from '@hid/api-client';
import type { PoolClient } from 'pg';
import { AuditService, type AuditEventInput } from '../audit/audit.service';
import { requestDigest } from '../common/idempotency';
import { mergedReadDetails } from '../common/patient-record-ids';
import { DomainProblem } from '../common/problem';
import { requireRequestContext, type DataAccessContext, type HidRequest } from '../common/request-context';
import { DatabaseService } from '../database/database.service';
import { RESULT_DISCUSSION_PAGE_DEFAULT, RESULT_DISCUSSION_PAGE_MAX, WITHDRAWAL_REASON_CODES, WITHDRAWAL_REASON_MAX,
  WITHDRAWAL_REASON_MIN, type ListResultDiscussionsQueryDto, type RecordResultDiscussionDto,
  type WithdrawResultDiscussionDto } from './dto/result-discussion.dto';
import { earlierHeldSql, isGatedLabResult, isHeldByOwnText, OWN_TEXT_SQL, PATIENT_LAB_JIT_OFF,
  SENSITIVE_TEST_SQL_PATTERN } from './patient-results.service';

/**
 * "Discussed with the patient" (patient chat part 2, migration 0180, owner
 * Q24 b; a port of #177's lab-api). A clinician with care access to the
 * patient marks a released sensitive or critical result as discussed; while
 * the mark on the result's last released version is active (and its visit is
 * finished), the result may reach the patient's own chat, where ehr-api adds
 * the talk-to-your-doctor line. A corrected result keeps its hold: when an
 * earlier released version was held, the last one is listed and marked too,
 * though it is itself neither (gate.earlierVersion). A mark can be withdrawn with a reason code and
 * a reason. The reason is stored only in lab.result_discussion_events: never
 * in audit.events, a log, an error or a response.
 *
 * Every call that reaches the database writes an ids-only audit row: in its
 * transaction on success, and after the rollback on a refusal (the guard's
 * refusals, and the request checks', come first and are not here). A
 * refusal's row names the patient only when the id is one: an id that is no
 * patient (audit.events refuses it, 23503) is written in
 * details.requestedPatientId instead, with no patientId
 * (AuditService.recordRequestedPatient; the backend review of #404, S2), so an
 * unknown patient answers 403 PATIENT_ACCESS_DENIED with its row, as a
 * patient the member may not see does, never 503. The database writes the
 * clinician's row (actor_kind staff, the session's account, membership and
 * facility); a row that names no member (actor_kind system) is written only
 * by the undo of a record merge (0175) and by 0180's owner-signed undo, and
 * the list shows its words.
 *
 * Joined records (0175; 0180's D-C): while a record is merged into this
 * patient's, the list also has this facility's results on that record, and a
 * mark or a withdrawal of one is asked for by this patient's id like any
 * other. The database decides both (the consent gate) and answers the record
 * each result is on (record_patient_id), which the answer gives only as
 * `fromMergedRecord` and the audit row as `viaMerge` and the record's id. The
 * patient's own chat reads no merged record, so such a result is never
 * `visibleToPatient`.
 *
 * A routed order (0180's D-F): the facility that performed the test does not
 * know the visit, which the ordering facility holds, so 0180 answers its own
 * result of one with finished_visit null and the answer has `finishedVisit`
 * null: not known here, never false. While such a result is marked,
 * `visibleToPatient` is null too, for the patient's chat may use it; whatever
 * makes it false on its own (no active mark, a withdrawal, a merged record)
 * still does. Once the route has ended as wrong patient or entered in error,
 * the chat never uses the result, and 0180 answers false there too.
 */

type Action = 'lab.result.discussion.list' | 'lab.result.discussion.record' | 'lab.result.discussion.withdraw';
interface Resource { resourceType: string; resourceId: string; patientId: string }

interface CommandRow { event_id: string; event_no: number | string; state: string; occurred_at: Date | string;
  finished_visit: boolean | null; replayed: boolean; record_patient_id: string }
/**
 * A row of lab.list_result_discussions (0180). release_id is the release (for
 * a routed result, the released report) the row shows: the cursor for the
 * page after it. record_patient_id is the record the result is on: the
 * patient asked for, or one merged into theirs by a live link (0175).
 * finished_visit is null for this facility's own result of an order another
 * facility routed to it: the visit is not known here (false once that route
 * ended wrong patient or entered in error). on_merged_record says whether that
 * record is itself merged into another, so also when the list is asked for by a
 * merged record's own id.
 * earlier_flags has the abnormal flag of each earlier released version (for a
 * routed result, of each earlier released report), so an empty one says that
 * the version shown is the only one released. For a routed result only,
 * reported_text, reported_unit and reported_range are the version's own text as
 * it was reported back, and earlier_texts, earlier_units and earlier_ranges the
 * earlier reports', in the order of earlier_flags; a local result has null and
 * empty arrays. They are read here to judge the gate (reportedTextHolds) and
 * go nowhere else: not into an answer, a log, an error or an audit row.
 */
interface ListRow { result_id: string; result_version: number | string; test_code_system: string | null; test_code: string | null;
  test_name: string | null; abnormal_flag: string | null; released_at: Date | string; finished_visit: boolean | null;
  discussion_state: string | null; discussion_event_no: number | string | null; discussion_at: Date | string | null;
  discussion_by_membership_id: string | null; discussion_by_system: string | null; withdrawal_reason_code: string | null;
  release_id: string; record_patient_id: string; on_merged_record: boolean; earlier_flags: (string | null)[] | null;
  reported_text: string | null; reported_unit: string | null; reported_range: string | null;
  earlier_texts: (string | null)[] | null; earlier_units: (string | null)[] | null; earlier_ranges: (string | null)[] | null }

export type ResultDiscussionItem = LabResultDiscussionItem;

/**
 * The most of the patient's results one page of the list reads (one call of
 * lab.list_result_discussions with one more row, which says more follow; 0180
 * refuses a limit above 201). The gate is lab-api's (D-G), so a page reads this
 * many results whatever their gate, and returns the gated ones among them: a
 * page may hold fewer than its limit, or none, and still have a next page.
 * Bounded so a page stays well under lab-api's 15-second statement timeout for
 * a patient with thousands of results (the clinical owner's call S2; measured in 0180's header).
 */
export const RESULT_DISCUSSION_PAGE_READ = 200;

/**
 * A result held back only by its own text is offered too (the clinical owner's call 1 on the
 * review of the merge with #426, (a); #258, 8 Dec 2026). For the page's rows
 * that the test does not already make sensitive, one statement reads, in the
 * list's own transaction and under the session's own read grant (row-level
 * security: lab.context_allows, this facility and a direct-care read_records
 * grant, the grant lab.list_result_discussions has just checked), the row's
 * version's value text, unit and reference range and the result's specimen
 * type, and answers for each row only whether #426's rules gate it: the
 * value's text, unit and specimen against the test list, and the range against
 * the list without its pregnancy words. Each part is written exactly as the
 * patient query (PATIENT_SELF_LAB_QUERY's gated) writes it, on the same rows
 * (the revision at the last released version, and the specimen of its
 * execution, which 0020's key makes the result's own), so the list and the
 * patient's gate agree; each row on the record its result is on (row-level
 * security follows a live merge link for reads, 0175); the text itself never
 * leaves the database. Each step is a lookup by its key (limit 1). A local row
 * is always found. A routed row's
 * result is the performing facility's (0086's order_routes_distinct_facilities_ck),
 * whose rows this session cannot read: it is looked up and not found. Its text
 * comes with the list's row instead, as it was reported back to this facility
 * (reportedTextHolds). Only the specimen type is not reported, so a routed
 * result held by its specimen alone is not offered here (0180's stated
 * limits). At the performing facility it is a local row, offered to a member
 * holding this list's grant (direct-care read_records; route access alone does
 * not open the list).
 *
 * earlier_held says the same of the versions released before the one shown: one
 * of them was held by its own text or its flag, by the patient query's own
 * statement (earlierHeldSql). The specimen is the result's, so it holds every
 * version alike and is answered on its own.
 */
export const RESULT_DISCUSSION_OWN_TEXT_QUERY = `select page.result_id,page.result_version,
 (${OWN_TEXT_SQL}) own_text,
 coalesce(s.specimen_type,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}' specimen_text,earlier.held is not null earlier_held
 from unnest($1::uuid[],$2::uuid[],$3::bigint[]) page(patient_id,result_id,result_version)
 join lateral(select v.execution_id,v.patient_id,v.facility_id,v.text_value,v.unit,v.reference_range from lab.result_revisions v
 where v.result_id=page.result_id and v.version=page.result_version and v.patient_id=page.patient_id limit 1) v on true
 join lateral(select e.specimen_id from lab.test_executions e where e.id=v.execution_id
 and e.patient_id=v.patient_id and e.facility_id=v.facility_id limit 1) e on true
 join lateral(select s.specimen_type from lab.specimens s where s.id=e.specimen_id
 and s.patient_id=v.patient_id and s.facility_id=v.facility_id limit 1) s on true
 ${earlierHeldSql('page.result_id','v.patient_id','v.facility_id','page.result_version')}`;

const iso = (value: Date | string) => (value instanceof Date ? value : new Date(value)).toISOString();
const unavailable = (cause?: unknown) => new DomainProblem(503, 'LAB_SERVICE_UNAVAILABLE',
  'The laboratory service could not complete the request', undefined, cause === undefined ? undefined : { cause });

const CONFLICTS: Readonly<Record<string, string>> = {
  RESULT_VERSION_CHANGED: 'The result has a newer version; reload it',
  RESULT_NOT_RELEASED: 'This version of the result is not released',
  RESULT_ENTERED_IN_ERROR: 'This result was entered in error',
  RESULT_NOT_DISCUSSED: 'This result is not marked as discussed',
  RESULT_DISCUSSION_CHANGED: 'The mark on this result was changed after this request; reload it',
  IDEMPOTENCY_KEY_REUSED: 'The Idempotency-Key was used for another request',
};

/** The problem for an error of a result-discussion command (0180). Never the database's text. */
export function resultDiscussionProblem(error: unknown): DomainProblem {
  if (error instanceof DomainProblem) return error;
  const code = typeof error === 'object' && error !== null ? (error as { code?: unknown }).code : undefined;
  const message = typeof error === 'object' && error !== null && typeof (error as { message?: unknown }).message === 'string'
    ? (error as { message: string }).message : '';
  const cause = { cause: error };
  switch (code) {
    case '42501':
      if (message === 'PERMISSION_DENIED') return new DomainProblem(403, 'PERMISSION_DENIED', 'Required Lab permission is missing', undefined, cause);
      if (message === 'PATIENT_ACCESS_DENIED') return new DomainProblem(403, 'PATIENT_ACCESS_DENIED', 'Patient access is not authorized', undefined, cause);
      if (message === 'PURPOSE_OF_USE_REQUIRED') return new DomainProblem(400, 'PURPOSE_OF_USE_REQUIRED', 'Direct care is required', undefined, cause);
      return unavailable(error);
    case '22023':
      return new DomainProblem(400, 'RESULT_DISCUSSION_INVALID', 'The request is invalid', undefined, cause);
    case 'P0002':
      return new DomainProblem(404, 'RESULT_NOT_FOUND', 'The result was not found', undefined, cause);
    case 'P0001': {
      const detail = CONFLICTS[message];
      return detail ? new DomainProblem(409, message, detail, undefined, cause) : unavailable(error);
    }
    default:
      return unavailable(error);
  }
}

@Injectable()
export class ResultDiscussionsService {
  constructor(private readonly database: DatabaseService, private readonly audit: AuditService) {}

  /**
   * GET lab/patients/:patientId/result-discussions: one page of the patient's
   * gated results this facility can see, with their marks, newest released
   * first, paged as GET lab/imports pages, on a key that never changes: the
   * cursor (the previous page's nextCursor) names the release, or for a routed
   * result the released report, of the last row that page returned or read,
   * and the database goes on from that release's time and result id, so a
   * correction or an entered-in-error report since the page before neither
   * repeats a row nor skips one (a correction released meanwhile is at the top
   * of the next first page). The limit is the most results a page returns. The
   * page reads at most RESULT_DISCUSSION_PAGE_READ of the patient's results
   * after the cursor and keeps the gated ones; nextCursor is the last gated
   * row's release when more gated ones followed within what it read, else the
   * last row read's release when the list goes on, else null. A row is gated
   * by its test or flag (isGatedLabResult), or by its own text, and then its
   * gate says sensitive: a local row's is read by one more statement for the
   * page's rows its test does not already make sensitive
   * (RESULT_DISCUSSION_OWN_TEXT_QUERY), a routed row's comes with the row
   * (reportedTextHolds); or by a version released before the one shown that was
   * held for any of these reasons (earlierVersion), so the correction is
   * offered for a mark of its own, as the patient's page holds it back.
   */
  async list(request: HidRequest, patientId: string, query: ListResultDiscussionsQueryDto = {}): Promise<LabResultDiscussionList> {
    const context = this.context(request);
    const limit = Math.min(Math.max(query.limit ?? RESULT_DISCUSSION_PAGE_DEFAULT, 1), RESULT_DISCUSSION_PAGE_MAX);
    const cursor = query.cursor ?? null;
    const resource = { resourceType: 'released-result-collection', resourceId: patientId, patientId };
    return this.audited(context, 'lab.result.discussion.list', resource, { limit, cursor: cursor !== null }, async (client) => {
      // As for the patient's page: compiling the function's plan takes seconds and saves nothing.
      await client.query(PATIENT_LAB_JIT_OFF);
      const rows = (await client.query<ListRow>('select * from lab.list_result_discussions($1,$2,$3)',
        [patientId, cursor, RESULT_DISCUSSION_PAGE_READ + 1])).rows;
      const read = rows.slice(0, RESULT_DISCUSSION_PAGE_READ);
      const named = read.map(row => isGatedLabResult(row.test_name, row.test_code, row.test_code_system, row.abnormal_flag));
      const ownText = await ownTextHolds(client, read.filter((_row, i) => !named[i]!.sensitive));
      const results: LabResultDiscussionItem[] = [];
      let nextCursor: string | null = null, lastReturned: string | null = null;
      for (const [i, row] of read.entries()) {
        const gate = gateOf(row, named[i]!, ownText.get(versionKey(row)) ?? reportedTextHolds(row));
        if (!gate.sensitive && !gate.critical && !gate.earlierVersion) continue;
        if (results.length === limit) { nextCursor = lastReturned; break; }
        results.push(listItem(row, gate, patientId));
        lastReturned = row.release_id;
      }
      if (nextCursor === null && rows.length > RESULT_DISCUSSION_PAGE_READ) nextCursor = read.at(-1)!.release_id;
      return { value: { results, nextCursor },
        details: { recordCount: results.length, readCount: read.length, limit, nextPage: nextCursor !== null,
          ...mergedReadDetails(read.map(row => row.record_patient_id), patientId) } };
    });
  }

  /** POST .../results/:resultId/discussion: marks that released version as discussed with the patient. */
  async record(request: HidRequest, patientId: string, resultId: string, input: RecordResultDiscussionDto,
    idempotencyKey: string): Promise<LabResultDiscussionRecorded> {
    const context = this.context(request);
    const resultVersion = input.resultVersion;
    const digest = requestDigest('lab.result.discussion.record', { patientId, resultId, resultVersion });
    const resource = { resourceType: 'lab-result', resourceId: resultId, patientId };
    return this.audited(context, 'lab.result.discussion.record', resource, { resultVersion }, async (client) => {
      const row = (await client.query<CommandRow>('select * from lab.record_result_discussion($1,$2,$3,$4,$5)',
        [patientId, resultId, resultVersion, idempotencyKey, digest])).rows[0];
      if (!row || row.state !== 'discussed') throw unavailable();
      const eventNo = Number(row.event_no), replayed = row.replayed === true, finishedVisit = finishedVisitOf(row);
      const fromMergedRecord = onMergedRecord(row, patientId);
      return { value: { resultId, resultVersion, state: 'discussed' as const, eventNo, discussedAt: iso(row.occurred_at),
        fromMergedRecord, visibleToPatient: fromMergedRecord ? false : finishedVisit, replayed },
        details: { resultVersion, eventNo, replayed, finishedVisit, ...mergedCommandDetails(row, patientId) } };
    });
  }

  /**
   * POST .../results/:resultId/discussion/withdrawal: withdraws that version's mark, with a reason code and a reason.
   * `visibleToPatient` false is about that version only: a newer marked version stays in the patient's chat (0180, D-E),
   * so the screen loads the list again.
   */
  async withdraw(request: HidRequest, patientId: string, resultId: string, input: WithdrawResultDiscussionDto,
    idempotencyKey: string): Promise<LabResultDiscussionWithdrawn> {
    const context = this.context(request);
    const { resultVersion, reasonCode } = input;
    // The trimmed text, counted in characters (code points) as 0180 counts it.
    const reason = typeof input.reason === 'string' ? input.reason.trim() : '';
    const characters = [...reason].length;
    if (characters < WITHDRAWAL_REASON_MIN || characters > WITHDRAWAL_REASON_MAX) {
      throw new DomainProblem(400, 'RESULT_DISCUSSION_INVALID', 'A reason of 8 to 500 characters is required');
    }
    // The reason is part of the digest, so a reused key with another reason is refused, but it is never audited.
    const digest = requestDigest('lab.result.discussion.withdraw', { patientId, resultId, resultVersion, reasonCode, reason });
    const resource = { resourceType: 'lab-result', resourceId: resultId, patientId };
    return this.audited(context, 'lab.result.discussion.withdraw', resource, { resultVersion, reasonCode }, async (client) => {
      const row = (await client.query<CommandRow>('select * from lab.withdraw_result_discussion($1,$2,$3,$4,$5,$6,$7)',
        [patientId, resultId, resultVersion, reasonCode, reason, idempotencyKey, digest])).rows[0];
      if (!row || row.state !== 'withdrawn') throw unavailable();
      const eventNo = Number(row.event_no), replayed = row.replayed === true;
      return { value: { resultId, resultVersion, state: 'withdrawn' as const, eventNo, withdrawnAt: iso(row.occurred_at),
        fromMergedRecord: onMergedRecord(row, patientId), visibleToPatient: false as const, replayed },
        details: { resultVersion, eventNo, replayed, reasonCode, ...mergedCommandDetails(row, patientId) } };
    });
  }

  /** Staff only, under direct care at a facility. */
  private context(request: HidRequest): DataAccessContext {
    if (request.actor?.kind === 'patient' || !request.actor) {
      throw new DomainProblem(403, 'PERMISSION_DENIED', 'Required Lab permission is missing');
    }
    if (request.header('x-purpose-of-use') !== 'direct-care') {
      throw new DomainProblem(400, 'PURPOSE_OF_USE_REQUIRED', 'Direct care is required');
    }
    return requireRequestContext(request, 'direct-care');
  }

  /**
   * Runs the command in one transaction with its success audit row. A refusal
   * rolls the transaction back and is then audited on its own (ids, the
   * problem code and the given details only), before the mapped problem is
   * thrown; its row names the requested patient only if it is one.
   */
  private async audited<T>(context: DataAccessContext, action: Action, resource: Resource,
    refusalDetails: Record<string, unknown>,
    work: (client: PoolClient) => Promise<{ value: T; details: Record<string, unknown> }>): Promise<T> {
    let problem: DomainProblem;
    try {
      return await this.database.withTransaction(context, async (client) => {
        const { value, details } = await work(client);
        await this.audit.recordWithClient(client, this.event(context, action, 'success', resource, details));
        return value;
      });
    } catch (error) {
      problem = resultDiscussionProblem(error);
    }
    const status = problem.getStatus();
    await this.audit.recordRequestedPatient(this.event(context, action, status === 403 ? 'denied' : 'failure', resource,
      { ...refusalDetails, code: problem.code, status }));
    throw problem;
  }

  private event(context: DataAccessContext, action: Action, outcome: AuditEventInput['outcome'], resource: Resource,
    details: Record<string, unknown>): AuditEventInput {
    return { correlationId: context.correlationId, actorType: 'staff', actorSubject: context.actor.subject,
      actorAccountId: context.actor.accountId, actorMembershipId: context.membershipId,
      organizationId: context.actor.facility?.organizationId, facilityId: context.facilityId, patientId: resource.patientId,
      action, resourceType: resource.resourceType, resourceId: resource.resourceId, outcome, purposeOfUse: context.purposeOfUse,
      details, sourceSystem: 'lab-api' };
  }
}

const REASON_CODES = new Set<string>(WITHDRAWAL_REASON_CODES);

/**
 * The latest event as 0180's actor CHECK allows it: a clinician's names the
 * member; one Health ID wrote (the undo of a record merge, or the
 * owner-signed undo) names no member, is a withdrawal with reason code other,
 * and carries its words (discussion_by_system). Any
 * other shape is shown as no discussion (the result is then not visible to the
 * patient, the safe direction).
 */
function discussionOf(row: ListRow): LabResultDiscussionEvent | null {
  const state = row.discussion_state === 'discussed' || row.discussion_state === 'withdrawn' ? row.discussion_state : null;
  if (!state || !row.discussion_at || row.discussion_event_no === null) return null;
  const eventNo = Number(row.discussion_event_no), at = iso(row.discussion_at);
  const reasonCode = state === 'withdrawn' && row.withdrawal_reason_code !== null && REASON_CODES.has(row.withdrawal_reason_code)
    ? row.withdrawal_reason_code as (typeof WITHDRAWAL_REASON_CODES)[number] : null;
  if (row.discussion_by_membership_id && !row.discussion_by_system) {
    return { state, eventNo, at, actorKind: 'staff', byMembershipId: row.discussion_by_membership_id, bySystem: null, reasonCode };
  }
  if (!row.discussion_by_membership_id && row.discussion_by_system && state === 'withdrawn' && reasonCode === 'other') {
    return { state, eventNo, at, actorKind: 'system', byMembershipId: null, bySystem: row.discussion_by_system, reasonCode };
  }
  return null;
}

/** A row's result and version, the key RESULT_DISCUSSION_OWN_TEXT_QUERY answers on. */
const versionKey = (row: { result_id: string; result_version: number | string }) => `${row.result_id}:${Number(row.result_version)}`;

/** What RESULT_DISCUSSION_OWN_TEXT_QUERY answers for a row: never the text, only whether it holds the result back. */
interface OwnTextHolds { own_text: boolean; specimen_text: boolean; earlier_held: boolean }

/**
 * What the rows' own text holds back, at the version shown and at the ones
 * released before it (RESULT_DISCUSSION_OWN_TEXT_QUERY), by versionKey, in one
 * statement for the page's rows; none when there is no row to read.
 */
async function ownTextHolds(client: PoolClient, rows: readonly ListRow[]): Promise<Map<string, OwnTextHolds>> {
  if (rows.length === 0) return new Map();
  const found = (await client.query<{ result_id: string; result_version: number | string } & OwnTextHolds>(
    RESULT_DISCUSSION_OWN_TEXT_QUERY, [rows.map(row => row.record_patient_id), rows.map(row => row.result_id),
      rows.map(row => String(row.result_version))])).rows;
  return new Map(found.map(row => [versionKey(row), row]));
}

/**
 * The same for a row RESULT_DISCUSSION_OWN_TEXT_QUERY did not find, a routed
 * one: judged here on the text its route reported back, at the version shown
 * and at each earlier released report, by the patterns of the patient's page
 * (isHeldByOwnText). The specimen type is not reported, so it never holds here.
 * A local row has none of these columns, and nothing here holds it.
 */
function reportedTextHolds(row: ListRow): OwnTextHolds {
  const texts = row.earlier_texts ?? [], units = row.earlier_units ?? [], ranges = row.earlier_ranges ?? [];
  return { own_text: isHeldByOwnText(row.reported_text, row.reported_unit, row.reported_range), specimen_text: false,
    earlier_held: texts.some((text, i) => isHeldByOwnText(text, units[i], ranges[i])) };
}

/**
 * A row's gate (0180, D-B). `named` is its test and flag at the version shown;
 * `text` what its own text holds back, read in the database for a local row its
 * test does not already make sensitive, else judged on what the row carries.
 * earlierVersion: a version released before the one shown was held.
 * The test and the specimen are every version's, so when either holds the
 * version shown it held the earlier ones; a flag and the value's text are each
 * version's own. A null flag is an earlier release whose version could not be
 * read: it counts as held, as in the patient query.
 */
function gateOf(row: ListRow, named: { sensitive: boolean; critical: boolean }, text: OwnTextHolds): LabResultDiscussionItem['gate'] {
  const earlier = row.earlier_flags ?? [];
  return { sensitive: named.sensitive || text.own_text, critical: named.critical,
    earlierVersion: text.earlier_held || (earlier.length > 0 && (named.sensitive || text.specimen_text))
      || earlier.some(flag => flag === null || flag === 'critical_candidate') };
}

/** Whether the visit is finished; null when 0180 answers that it is not known here. A row that does not say counts as not finished. */
const finishedVisitOf = (row: { finished_visit: boolean | null }) => (row.finished_visit === null ? null : row.finished_visit === true);

/** The result is not on the record of the patient asked for: a record merged into it (0175). A row naming none counts so. */
const onMergedRecord = (row: { record_patient_id: string }, patientId: string) =>
  row.record_patient_id?.toLowerCase() !== patientId.toLowerCase();

/** The audit details of a mark or a withdrawal on a merged record's result: the row names the chart's patient. */
const mergedCommandDetails = (row: { record_patient_id: string }, patientId: string) =>
  onMergedRecord(row, patientId) ? { viaMerge: true, recordPatientId: row.record_patient_id } : {};

/**
 * visibleToPatient is false for every result on a merged record, whichever id the list was asked for by: the patient's
 * session reads none of them. A row that does not say counts as one. Marked, on the patient's own record, it is what the
 * visit says: true, false or not known here (null).
 */
function listItem(row: ListRow, gate: LabResultDiscussionItem['gate'], patientId: string): LabResultDiscussionItem {
  const finishedVisit = finishedVisitOf(row);
  const fromMergedRecord = onMergedRecord(row, patientId);
  const discussion = discussionOf(row);
  return { resultId: row.result_id, resultVersion: Number(row.result_version),
    test: { codeSystem: row.test_code_system, code: row.test_code, name: row.test_name },
    releasedAt: iso(row.released_at), gate, finishedVisit, discussion, fromMergedRecord,
    visibleToPatient: discussion?.state === 'discussed' && !fromMergedRecord && row.on_merged_record === false ? finishedVisit : false };
}

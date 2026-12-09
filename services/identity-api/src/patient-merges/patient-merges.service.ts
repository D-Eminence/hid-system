import { Injectable, Logger } from '@nestjs/common';
import type { PoolClient, QueryResultRow } from 'pg';
import { AuditService, type AuditEventInput } from '../audit/audit.service';
import { requestDigest } from '../common/idempotency';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext } from '../common/request-context';
import { DatabaseService } from '../database/database.service';
import type { NinStatus } from '../identity/nin-status';
import type { ListPatientMergesDto, PatientMergeStatus, RefusePatientMergeDto, RequestPatientMergeDto,
  UndoPatientMergeDto, VersionedPatientMergeDto } from './patient-merges.dto';
import { PATIENT_MERGE_ID8B_FUNCTIONS, patientMergeApproveEnabled, patientMergeCommandSql,
  patientMergeCommandValues } from './patient-merges';

/**
 * ID-8a (0172): the database decides every rule (identity.request_patient_merge,
 * list_patient_merges, read_patient_merge, refuse_patient_merge,
 * cancel_patient_merge) and writes the audit row of each request, read,
 * refusal and cancel it carries out, replays included. This service maps the
 * answers, writes the list's rows (.list, and one .list.shown per patient
 * shown, both ids in details) and one denied row per refusal, and never
 * answers the target's patient id. Nothing here logs or audits a name, a date
 * of birth, a phone or a Health ID.
 *
 * ID-8b (0173): with PATIENT_MERGE_APPROVE_ENABLED on, approve and undo call
 * identity.approve_patient_merge and identity.undo_patient_merge, which decide
 * every rule and write their own rows (one for the source and one for the
 * target, one close row per grant or access request ended); a refusal is
 * mapped and gets one denied row here, as for refuse and cancel. Off, both
 * answer 503 MERGE_UNAVAILABLE with a denied row, as in ID-8a.
 *
 * A call PostgreSQL's deadlock detector cancels (40P01: an ehr-api create on
 * the source can race approve, round-2 R2-1) wrote nothing and is idempotent
 * by its Idempotency-Key, so approve and undo run it again in a fresh
 * transaction, at most PATIENT_MERGE_DEADLOCK_RETRIES more times, each after a
 * jittered pause (PATIENT_MERGE_DEADLOCK_PAUSE_MS). A 40P01 on the last try is
 * answered as before (503 MERGE_UNAVAILABLE, no denied row). No other error
 * is run again.
 */

export const REQUEST_PATIENT_MERGE_SQL = `select merge, replayed
  from identity.request_patient_merge($1::uuid, $2, $3, $4, $5)`;
export const LIST_PATIENT_MERGES_SQL = `select merge, has_more
  from identity.list_patient_merges($1, $2, $3, $4::timestamptz, $5::uuid)`;
export const READ_PATIENT_MERGE_SQL = `select merge from identity.read_patient_merge($1::uuid)`;
export const REFUSE_PATIENT_MERGE_SQL = `select merge, replayed
  from identity.refuse_patient_merge($1::uuid, $2, $3, $4, $5)`;
export const CANCEL_PATIENT_MERGE_SQL = `select merge, replayed
  from identity.cancel_patient_merge($1::uuid, $2, $3, $4)`;
/** ID-8b (0173): built from PATIENT_MERGE_ID8B_COMMANDS, the one place their argument lists are written. */
export const APPROVE_PATIENT_MERGE_SQL = patientMergeCommandSql('approve');
export const UNDO_PATIENT_MERGE_SQL = patientMergeCommandSql('undo');
/** Whether ID-8b's command of this name exists (0173 applied). */
export const PATIENT_MERGE_ID8B_PRESENT_SQL = `select exists (
  select 1 from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
   where namespace.nspname = 'identity' and proc.proname = $1) as present`;

export const PATIENT_MERGE_ACTIONS = Object.freeze({
  request: 'identity.patient-merge.request',
  list: 'identity.patient-merge.list',
  listShown: 'identity.patient-merge.list.shown',
  read: 'identity.patient-merge.read',
  readShown: 'identity.patient-merge.read.shown',
  refuse: 'identity.patient-merge.refuse',
  cancel: 'identity.patient-merge.cancel',
  approve: 'identity.patient-merge.approve',
  undo: 'identity.patient-merge.undo',
} as const);

type Timestamp = string | null;
export interface PatientMergeCard {
  fullName: string;
  sex: string | null;
  dateOfBirth: string | null;
  healthIdLast4: string | null;
  ninStatus: NinStatus;
  recordKind: 'standard' | 'unknown';
}
export interface PatientMergeMoves {
  visits: number; notes: number; vitals: number; diagnoses: number; prescriptions: number; labRequests: number;
  documents: number; allergies: number;
}
/** One request as 0172's functions answer it (jsonb). */
export interface PatientMergeItem {
  mergeId: string;
  status: PatientMergeStatus;
  version: number;
  requestedAt: Timestamp;
  reason: string;
  requestedByMe: boolean;
  decidedAt: Timestamp;
  decisionReason: string | null;
  cancelledAt: Timestamp;
  mergedAt: Timestamp;
  undoUntil: Timestamp;
  sourceStillAllowed: boolean | null;
  source: PatientMergeCard & { patientId: string; dateOfBirthEstimated: boolean };
  target: PatientMergeCard;
  targetPatientId: string;
  moves: PatientMergeMoves;
  /**
   * ID-8b (0173), approve's and undo's answers only: the source's grants (any facility) and pending access requests
   * the command ended. Undo can only find ones made on the source in a race with approve (0 when nothing raced it).
   * An answer without them (a 0173 that did not count them) is read as 0.
   */
  grantsClosed?: number;
  requestsClosed?: number;
  /** ID-8b approve (S3 of Ola's review): the source's own orders that can still send a notice, with whom it goes to. */
  ordersInWork?: unknown;
  ordersInWorkCount?: number;
  /** ID-8b undo (S1 of Ola's review, the owner's "merge-undo list yes"): what a clinician reviews after the undo. */
  undoReport?: unknown;
}
interface MergeRow extends QueryResultRow { merge: PatientMergeItem; replayed?: boolean; has_more?: boolean }

/**
 * Approve's ordersInWork: one of the source's own lab or pharmacy orders that
 * can still send a notice (a result released or corrected, a reversal), with
 * the account that notice goes to (the lab item's requester, the
 * prescription's maker). The desk arranges that doctor a basis on the kept
 * record, so the notice opens. Ids only.
 */
export interface PatientMergeOrderInWork {
  kind: 'lab' | 'pharmacy';
  orderId: string | null;
  workItemId: string;
  facilityId: string | null;
  requestedByAccountId: string | null;
}

/**
 * Undo's report: the corrections made through the link (correctionsDuringLink), and the changes made then to the kept
 * record's rows (keptRecordChanges), each sorted by the change.
 */
export const UNDO_REPORT_CORRECTION_LISTS = Object.freeze(['allergiesEnteredInError', 'medicinesStoppedOrHeld',
  'diagnosesEnteredInError', 'labRequestsCancelled', 'visitsEnded', 'otherChanges'] as const);
/** Undo's report: the rows written on the kept record while the link stood, by kind. */
export const UNDO_REPORT_KEPT_LISTS = Object.freeze(['allergies', 'diagnoses', 'prescriptions', 'labRequests',
  'visits'] as const);
type CorrectionList = typeof UNDO_REPORT_CORRECTION_LISTS[number];
type KeptList = typeof UNDO_REPORT_KEPT_LISTS[number];
const REPORT_KINDS = ['allergy', 'prescription', 'diagnosis', 'labRequest', 'visit'] as const;

/** One entry of the undo report: a row's id, kind, status (and the status before, for a change), when and who. */
export interface PatientMergeReportEntry {
  id: string;
  kind: typeof REPORT_KINDS[number];
  status: string | null;
  previousStatus?: string | null;
  versionNo: number;
  at: string | null;
  byAccountId: string | null;
  byMembershipId: string | null;
  facilityId: string | null;
}

/**
 * Undo's report, for a clinician to review. Undo reverts nothing and deletes
 * nothing clinical: each correction made through the link stays on the merged
 * record's row, and each change made then to a kept record's row (its own rows
 * too) and each row written on the kept record while the link stood stay as
 * they are. from and until are the link's life; counts are whole, and the
 * answer lists every entry (listed equals reviewItems, complete true).
 */
export interface PatientMergeUndoReport {
  from: string | null;
  until: string | null;
  reviewItems: number;
  listed: number;
  complete: boolean;
  counts: {
    correctionsDuringLink: Record<CorrectionList, number>;
    keptRecordChanges: Record<CorrectionList, number>;
    writtenOnKeptRecord: Record<KeptList, number>;
  };
  correctionsDuringLink: Record<CorrectionList, PatientMergeReportEntry[]>;
  keptRecordChanges: Record<CorrectionList, PatientMergeReportEntry[]>;
  writtenOnKeptRecord: Record<KeptList, PatientMergeReportEntry[]>;
}

function record(value: unknown): Record<string, unknown> {
  return value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : {};
}

function text(value: unknown): string | null {
  return typeof value === 'string' && value.length > 0 ? value : null;
}

/** Approve's orders, as the database answers them: each entry checked, anything else left out. */
export function patientMergeOrdersInWork(value: unknown): PatientMergeOrderInWork[] {
  if (!Array.isArray(value)) return [];
  return value.flatMap((raw) => {
    const item = record(raw);
    const workItemId = text(item.workItemId);
    if ((item.kind !== 'lab' && item.kind !== 'pharmacy') || workItemId === null) return [];
    return [{ kind: item.kind, orderId: text(item.orderId), workItemId, facilityId: text(item.facilityId),
      requestedByAccountId: text(item.requestedByAccountId) }];
  });
}

function reportEntries(value: unknown, change: boolean): PatientMergeReportEntry[] {
  if (!Array.isArray(value)) return [];
  return value.flatMap((raw) => {
    const item = record(raw);
    const id = text(item.id);
    const kind = REPORT_KINDS.find((candidate) => candidate === item.kind);
    if (id === null || kind === undefined) return [];
    return [{ id, kind, status: text(item.status), ...(change ? { previousStatus: text(item.previousStatus) } : {}),
      versionNo: count(item.versionNo), at: iso(text(item.at)), byAccountId: text(item.byAccountId),
      byMembershipId: text(item.byMembershipId), facilityId: text(item.facilityId) }];
  });
}

/** Undo's report, as the database answers it; null when the database answered none. */
export function patientMergeUndoReport(value: unknown): PatientMergeUndoReport | null {
  if (value === null || typeof value !== 'object' || Array.isArray(value)) return null;
  const report = record(value);
  const counts = record(report.counts);
  const changeCounts = (part: unknown) => Object.fromEntries(UNDO_REPORT_CORRECTION_LISTS.map((list) =>
    [list, count(record(part)[list])])) as Record<CorrectionList, number>;
  const changes = (part: unknown) => Object.fromEntries(UNDO_REPORT_CORRECTION_LISTS.map((list) =>
    [list, reportEntries(record(part)[list], true)])) as Record<CorrectionList, PatientMergeReportEntry[]>;
  const keptCounts = record(counts.writtenOnKeptRecord);
  const kept = record(report.writtenOnKeptRecord);
  return {
    from: iso(text(report.from)),
    until: iso(text(report.until)),
    reviewItems: count(report.reviewItems),
    listed: count(report.listed),
    complete: report.complete === true,
    counts: {
      correctionsDuringLink: changeCounts(counts.correctionsDuringLink),
      keptRecordChanges: changeCounts(counts.keptRecordChanges),
      writtenOnKeptRecord: Object.fromEntries(UNDO_REPORT_KEPT_LISTS.map((list) =>
        [list, count(keptCounts[list])])) as Record<KeptList, number>,
    },
    correctionsDuringLink: changes(report.correctionsDuringLink),
    keptRecordChanges: changes(report.keptRecordChanges),
    writtenOnKeptRecord: Object.fromEntries(UNDO_REPORT_KEPT_LISTS.map((list) =>
      [list, reportEntries(kept[list], false)])) as Record<KeptList, PatientMergeReportEntry[]>,
  };
}

/** How many more times approve or undo runs a call PostgreSQL cancelled as a deadlock (40P01): 3 tries in all. */
export const PATIENT_MERGE_DEADLOCK_RETRIES = 2;
/** The pause before each of those tries: a random whole number of milliseconds from min to max, both included. */
export const PATIENT_MERGE_DEADLOCK_PAUSE_MS = Object.freeze({ min: 50, max: 150 } as const);

/** One pause before a deadlock retry, within PATIENT_MERGE_DEADLOCK_PAUSE_MS (random in [0, 1), as Math.random). */
export function patientMergeDeadlockPauseMs(random: () => number = Math.random): number {
  const { min, max } = PATIENT_MERGE_DEADLOCK_PAUSE_MS;
  const offset = Math.floor(random() * (max - min + 1));
  return min + Math.min(max - min, Math.max(0, Number.isFinite(offset) ? offset : 0));
}

/** Whether PostgreSQL cancelled the call to break a deadlock (SQLSTATE 40P01), and only that. */
export function isPatientMergeDeadlock(error: unknown): boolean {
  return typeof error === 'object' && error !== null && (error as { code?: unknown }).code === '40P01';
}

const MOVE_KEYS: readonly (keyof PatientMergeMoves)[] = ['visits', 'notes', 'vitals', 'diagnoses', 'prescriptions', 'labRequests',
  'documents', 'allergies'];

function iso(value: Timestamp | undefined): string | null {
  if (value === null || value === undefined) return null;
  return new Date(value).toISOString();
}

/**
 * The answer for one request: the contract's shape. The target card is the
 * search card's fields only; the target's patient id is never answered.
 * undoUntil is answered once the request is merged (ID-8b).
 */
export function patientMergeAnswer(item: PatientMergeItem) {
  const merged = item.status === 'merged' || item.status === 'undone';
  return {
    mergeId: item.mergeId,
    status: item.status,
    version: Number(item.version),
    requestedAt: iso(item.requestedAt),
    reason: item.reason,
    requestedByMe: item.requestedByMe === true,
    sourceStillAllowed: item.status === 'requested' ? item.sourceStillAllowed === true : null,
    decidedAt: iso(item.decidedAt),
    decisionReason: item.decisionReason ?? null,
    cancelledAt: iso(item.cancelledAt),
    ...(merged ? { mergedAt: iso(item.mergedAt), undoUntil: iso(item.undoUntil) } : {}),
    source: {
      patientId: item.source.patientId, fullName: item.source.fullName, sex: item.source.sex,
      dateOfBirth: item.source.dateOfBirth, dateOfBirthEstimated: item.source.dateOfBirthEstimated === true,
      healthIdLast4: item.source.healthIdLast4, ninStatus: item.source.ninStatus === 'verified' ? 'verified' : 'not_verified',
      recordKind: item.source.recordKind,
    },
    target: {
      fullName: item.target.fullName, sex: item.target.sex, dateOfBirth: item.target.dateOfBirth,
      healthIdLast4: item.target.healthIdLast4, ninStatus: item.target.ninStatus === 'verified' ? 'verified' : 'not_verified',
      recordKind: item.target.recordKind,
    },
    moves: Object.fromEntries(MOVE_KEYS.map((key) => [key, Number(item.moves?.[key] ?? 0)])) as unknown as PatientMergeMoves,
  };
}

/** The page cursor: the last item's request time and merge id, base64url JSON. */
export function encodePatientMergeCursor(requestedAt: string, mergeId: string): string {
  return Buffer.from(JSON.stringify({ c: requestedAt, m: mergeId }), 'utf8').toString('base64url');
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/** A request time as 0172 answers it (PostgreSQL's jsonb timestamptz: ISO-8601 with an offset, to the microsecond). */
const CURSOR_TIME = /^(\d{4})-(\d{2})-(\d{2})T\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-](\d{2})(:\d{2})?)$/;

/** A request time PostgreSQL takes: the shape, a real calendar day (JavaScript rolls 30 February over) and an offset PostgreSQL allows. */
function cursorTime(value: string): boolean {
  const parts = CURSOR_TIME.exec(value);
  if (!parts || Number.isNaN(Date.parse(value))) return false;
  const [year, month, day] = [Number(parts[1]), Number(parts[2]), Number(parts[3])];
  return day <= new Date(Date.UTC(year, month, 0)).getUTCDate() && Number(parts[6] ?? 0) <= 15;
}

/**
 * The page cursor back. Only a value PostgreSQL takes as ($4::timestamptz,
 * $5::uuid) passes, so a forged cursor is 400 VALIDATION_FAILED, never a
 * database error (503).
 */
export function decodePatientMergeCursor(cursor: string | undefined): { requestedAt: string; mergeId: string } | null {
  if (!cursor) return null;
  try {
    const value = JSON.parse(Buffer.from(cursor, 'base64url').toString('utf8')) as { c?: unknown; m?: unknown };
    if (typeof value.c === 'string' && cursorTime(value.c) && typeof value.m === 'string' && UUID.test(value.m)) {
      return { requestedAt: value.c, mergeId: value.m };
    }
  } catch { /* answered below */ }
  throw new DomainProblem(400, 'VALIDATION_FAILED', 'Check the highlighted fields.',
    [{ field: 'cursor', messages: ['cursor is not a page cursor of this list'] }]);
}

/**
 * What MERGE_SOURCE_IN_CARE's DETAIL names as still open on the source (0173,
 * Q4): `waiting_list`, `emergency_department`, `appointments`, `lab_work`,
 * `pharmacy_work`, `consultation_draft`. Only short lower-case kinds pass
 * (never an id or free text), each once, in the database's order.
 */
export function refusalOpenItems(error: unknown): string[] {
  const detail = typeof error === 'object' && error !== null ? (error as { detail?: unknown }).detail : undefined;
  if (typeof detail !== 'string') return [];
  try {
    const open = (JSON.parse(detail) as { open?: unknown }).open;
    if (!Array.isArray(open)) return [];
    return [...new Set(open.filter((kind): kind is string => typeof kind === 'string' && /^[a-z][a-z_]{0,39}$/.test(kind)))];
  } catch {
    return [];
  }
}

/** The ids a refusal's DETAIL carries (0172 sets them only when the caller may see the request). */
export function refusalIds(error: unknown): { mergeId?: string; sourcePatientId?: string; targetPatientId?: string } {
  const detail = typeof error === 'object' && error !== null ? (error as { detail?: unknown }).detail : undefined;
  if (typeof detail !== 'string') return {};
  try {
    const value = JSON.parse(detail) as Record<string, unknown>;
    const ids: { mergeId?: string; sourcePatientId?: string; targetPatientId?: string } = {};
    for (const key of ['mergeId', 'sourcePatientId', 'targetPatientId'] as const) {
      const id = value[key];
      if (typeof id === 'string' && UUID.test(id)) ids[key] = id;
    }
    return ids;
  } catch {
    return {};
  }
}

@Injectable()
export class PatientMergesService {
  private readonly logger = new Logger(PatientMergesService.name);

  constructor(
    private readonly database: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  /** 201 for a new request; 200 with replayed: true for a replay. */
  async request(input: RequestPatientMergeDto, idempotencyKey: string, context: DataAccessContext) {
    const requestSha256 = requestDigest(PATIENT_MERGE_ACTIONS.request, {
      sourcePatientId: input.sourcePatientId, targetMatchRef: input.targetMatchRef, reason: input.reason,
      purpose: input.purpose,
    });
    let row: MergeRow | undefined;
    try {
      row = await this.database.withTransaction(context, async (client) => (await client.query<MergeRow>(
        REQUEST_PATIENT_MERGE_SQL, [input.sourcePatientId, input.targetMatchRef, input.reason, idempotencyKey,
          requestSha256])).rows[0]);
    } catch (error) {
      throw await this.refusal(context, PATIENT_MERGE_ACTIONS.request, error, { sourcePatientId: input.sourcePatientId },
        input.reason);
    }
    if (!row) throw unavailable();
    return { status: row.replayed ? 200 as const : 201 as const,
      body: { ...patientMergeAnswer(row.merge), replayed: row.replayed === true } };
  }

  /**
   * The list. The database writes no row for it; this writes .list and one
   * .list.shown per patient shown (the source and the target of each item,
   * the other's id in details), in the list's own transaction.
   */
  async list(query: ListPatientMergesDto, context: DataAccessContext) {
    const after = decodePatientMergeCursor(query.cursor);
    const limit = query.limit ?? 25;
    let rows: MergeRow[];
    try {
      rows = await this.database.withTransaction(context, async (client) => {
        const found = (await client.query<MergeRow>(LIST_PATIENT_MERGES_SQL, [query.view, query.status ?? null, limit,
          after?.requestedAt ?? null, after?.mergeId ?? null])).rows;
        await this.recordList(client, context, query, found);
        return found;
      });
    } catch (error) {
      throw await this.refusal(context, PATIENT_MERGE_ACTIONS.list, error, {});
    }
    const last = rows.at(-1);
    const hasMore = rows[0]?.has_more === true;
    return { items: rows.map((row) => patientMergeAnswer(row.merge)),
      nextCursor: hasMore && last ? encodePatientMergeCursor(String(last.merge.requestedAt), last.merge.mergeId) : null };
  }

  async read(mergeId: string, context: DataAccessContext) {
    let row: MergeRow | undefined;
    try {
      row = await this.database.withTransaction(context, async (client) => {
        const found = (await client.query<MergeRow>(READ_PATIENT_MERGE_SQL, [mergeId])).rows[0];
        // 0172's .read row names the source; the target's card is shown too, so the target gets its own row (as
        // .list.shown names both patients), in the read's transaction.
        if (found) {
          await this.audit.recordWithClient(client, this.event(context, PATIENT_MERGE_ACTIONS.readShown, 'success',
            { mergeId: found.merge.mergeId, patientId: found.merge.targetPatientId },
            { mergeId: found.merge.mergeId, shownAs: 'target', sourcePatientId: found.merge.source.patientId,
              status: found.merge.status }));
        }
        return found;
      });
    } catch (error) {
      throw await this.refusal(context, PATIENT_MERGE_ACTIONS.read, error, { mergeId });
    }
    if (!row) throw unavailable();
    return patientMergeAnswer(row.merge);
  }

  async refuse(mergeId: string, input: RefusePatientMergeDto, idempotencyKey: string, context: DataAccessContext) {
    const requestSha256 = requestDigest(PATIENT_MERGE_ACTIONS.refuse, { mergeId, expectedVersion: input.expectedVersion,
      reason: input.reason, purpose: input.purpose });
    let row: MergeRow | undefined;
    try {
      row = await this.database.withTransaction(context, async (client) => (await client.query<MergeRow>(
        REFUSE_PATIENT_MERGE_SQL, [mergeId, input.expectedVersion, input.reason, idempotencyKey, requestSha256])).rows[0]);
    } catch (error) {
      throw await this.refusal(context, PATIENT_MERGE_ACTIONS.refuse, error, { mergeId }, input.reason);
    }
    if (!row) throw unavailable();
    return { ...patientMergeAnswer(row.merge), replayed: row.replayed === true };
  }

  async cancel(mergeId: string, input: VersionedPatientMergeDto, idempotencyKey: string, context: DataAccessContext) {
    const requestSha256 = requestDigest(PATIENT_MERGE_ACTIONS.cancel, { mergeId, expectedVersion: input.expectedVersion,
      purpose: input.purpose });
    let row: MergeRow | undefined;
    try {
      row = await this.database.withTransaction(context, async (client) => (await client.query<MergeRow>(
        CANCEL_PATIENT_MERGE_SQL, [mergeId, input.expectedVersion, idempotencyKey, requestSha256])).rows[0]);
    } catch (error) {
      throw await this.refusal(context, PATIENT_MERGE_ACTIONS.cancel, error, { mergeId });
    }
    if (!row) throw unavailable();
    return { ...patientMergeAnswer(row.merge), replayed: row.replayed === true };
  }

  /**
   * ID-8b (0173): an approver (never the member who asked) links the source
   * to the kept record. 200 with the merge (`merged`, `mergedAt`,
   * `undoUntil`), how many of the source's grants and pending access requests
   * ended, the source's own orders that can still send a notice
   * (`ordersInWork`, each with the account it goes to, and
   * `ordersInWorkCount`), and `replayed`. Never the target's patient id. While
   * PATIENT_MERGE_APPROVE_ENABLED is off: 503 MERGE_UNAVAILABLE and one denied
   * row, as in ID-8a. A call cancelled as a deadlock (40P01) is run again
   * (deadlockRetried).
   */
  async approve(mergeId: string, input: VersionedPatientMergeDto, idempotencyKey: string, context: DataAccessContext) {
    if (!patientMergeApproveEnabled()) return this.unavailable('approve', mergeId, input, context);
    const requestSha256 = requestDigest(PATIENT_MERGE_ACTIONS.approve, { mergeId, expectedVersion: input.expectedVersion,
      purpose: input.purpose });
    let row: MergeRow | undefined;
    try {
      row = await this.deadlockRetried('approve', context, () => this.database.withTransaction(context, async (client) =>
        (await client.query<MergeRow>(APPROVE_PATIENT_MERGE_SQL, patientMergeCommandValues('approve', { mergeId,
          expectedVersion: input.expectedVersion, idempotencyKey, requestSha256 }))).rows[0]));
    } catch (error) {
      throw await this.refusal(context, PATIENT_MERGE_ACTIONS.approve, error, { mergeId });
    }
    if (!row) throw unavailable();
    return { ...patientMergeAnswer(row.merge), grantsClosed: count(row.merge.grantsClosed),
      requestsClosed: count(row.merge.requestsClosed), ordersInWork: patientMergeOrdersInWork(row.merge.ordersInWork),
      ordersInWorkCount: count(row.merge.ordersInWorkCount), replayed: row.replayed === true };
  }

  /**
   * ID-8b (0173): any approver at this facility unlinks a merge within 30
   * days, with a typed reason. 200 with the merge (`undone`), how many of the
   * source's grants and pending access requests undo ended (only what raced
   * approve can be left; 0 when the database does not answer them), the undo
   * report (`undoReport`: the corrections made through the link, the changes
   * made then to the kept record's rows and the rows written on it while it
   * stood, for a clinician to review; nothing is reverted), and `replayed`. Grants ended at the merge stay ended.
   * The database writes
   * undo's rows, the counts in the source's row; Identity writes none for a
   * success, as for approve. While PATIENT_MERGE_APPROVE_ENABLED is off: 503
   * MERGE_UNAVAILABLE and one denied row, as in ID-8a. A call cancelled as a
   * deadlock (40P01) is run again (deadlockRetried).
   */
  async undo(mergeId: string, input: UndoPatientMergeDto, idempotencyKey: string, context: DataAccessContext) {
    if (!patientMergeApproveEnabled()) return this.unavailable('undo', mergeId, input, context);
    const requestSha256 = requestDigest(PATIENT_MERGE_ACTIONS.undo, { mergeId, expectedVersion: input.expectedVersion,
      reason: input.reason, purpose: input.purpose });
    let row: MergeRow | undefined;
    try {
      row = await this.deadlockRetried('undo', context, () => this.database.withTransaction(context, async (client) =>
        (await client.query<MergeRow>(UNDO_PATIENT_MERGE_SQL, patientMergeCommandValues('undo', { mergeId,
          expectedVersion: input.expectedVersion, reason: input.reason, idempotencyKey, requestSha256 }))).rows[0]));
    } catch (error) {
      throw await this.refusal(context, PATIENT_MERGE_ACTIONS.undo, error, { mergeId }, input.reason);
    }
    if (!row) throw unavailable();
    return { ...patientMergeAnswer(row.merge), grantsClosed: count(row.merge.grantsClosed),
      requestsClosed: count(row.merge.requestsClosed), undoReport: patientMergeUndoReport(row.merge.undoReport),
      replayed: row.replayed === true };
  }

  /**
   * Approve and undo while PATIENT_MERGE_APPROVE_ENABLED is off: 503
   * MERGE_UNAVAILABLE and one denied row, whether 0173's command exists or
   * not (nothing is called; the row says which).
   */
  async unavailable(command: 'approve' | 'undo', mergeId: string, _input: VersionedPatientMergeDto | UndoPatientMergeDto,
    context: DataAccessContext): Promise<never> {
    let present: boolean | null = null;
    try {
      present = (await this.database.query<{ present: boolean }>(PATIENT_MERGE_ID8B_PRESENT_SQL,
        [PATIENT_MERGE_ID8B_FUNCTIONS[command]])).rows[0]?.present === true;
    } catch {
      present = null;
    }
    if (present) {
      // 0173 is applied but the approve setting is off: expected until the reads are green; never a patient detail.
      this.logger.warn({ event: 'identity.patient_merge.id8b_present_approve_off', command,
        correlationId: context.correlationId });
    }
    const problem = unavailable();
    await this.audit.record(this.event(context, PATIENT_MERGE_ACTIONS[command], 'denied', { mergeId },
      { refusal: problem.code, id8b: present === null ? 'unknown' : present ? 'present' : 'absent' }));
    throw problem;
  }

  /**
   * Approve's or undo's database call, run again while PostgreSQL cancels it
   * as a deadlock (40P01): PATIENT_MERGE_DEADLOCK_RETRIES more times at most,
   * each a fresh transaction (`call` opens its own) after a jittered pause.
   * Nothing was written by a cancelled try, and the same Idempotency-Key and
   * digest go again, so a success is answered once and the database writes its
   * rows once. Any other error, and a 40P01 on the last try, is thrown as it
   * came (the caller maps it). The log names the command and the try, never a
   * patient or a database message.
   */
  private async deadlockRetried<Result>(command: 'approve' | 'undo', context: DataAccessContext,
    call: () => Promise<Result>): Promise<Result> {
    for (let retry = 1; ; retry += 1) {
      try {
        return await call();
      } catch (error) {
        if (!isPatientMergeDeadlock(error) || retry > PATIENT_MERGE_DEADLOCK_RETRIES) throw error;
        this.logger.warn({ event: 'identity.patient_merge.deadlock_retry', command, retry,
          correlationId: context.correlationId });
        await this.pause(patientMergeDeadlockPauseMs());
      }
    }
  }

  /** The pause before a deadlock retry (a method, so a test can watch it). */
  protected pause(milliseconds: number): Promise<void> {
    return new Promise((resolve) => setTimeout(resolve, milliseconds));
  }

  private async recordList(client: PoolClient, context: DataAccessContext, query: ListPatientMergesDto,
    rows: MergeRow[]): Promise<void> {
    await this.audit.recordWithClient(client, this.event(context, PATIENT_MERGE_ACTIONS.list, 'success', {}, {
      view: query.view, status: query.status ?? null, resultCount: rows.length, hasMore: rows[0]?.has_more === true,
      mergeIds: rows.map((row) => row.merge.mergeId) }));
    for (const { merge } of rows) {
      await this.audit.recordWithClient(client, this.event(context, PATIENT_MERGE_ACTIONS.listShown, 'success',
        { mergeId: merge.mergeId, patientId: merge.source.patientId },
        { mergeId: merge.mergeId, shownAs: 'source', targetPatientId: merge.targetPatientId, status: merge.status }));
      await this.audit.recordWithClient(client, this.event(context, PATIENT_MERGE_ACTIONS.listShown, 'success',
        { mergeId: merge.mergeId, patientId: merge.targetPatientId },
        { mergeId: merge.mergeId, shownAs: 'target', sourcePatientId: merge.source.patientId, status: merge.status }));
    }
  }

  private event(context: DataAccessContext, action: string, outcome: 'success' | 'denied',
    ids: { mergeId?: string; patientId?: string }, details: Record<string, unknown>, reason?: string): AuditEventInput {
    return {
      correlationId: context.correlationId, actorType: 'staff', actorSubject: context.actor.subject,
      actorAccountId: context.actor.accountId, actorMembershipId: context.membershipId,
      organizationId: context.actor.facility?.organizationId, facilityId: context.facilityId,
      ...(ids.patientId ? { patientId: ids.patientId } : {}), action, resourceType: 'patient-merge',
      ...(ids.mergeId ? { resourceId: ids.mergeId } : {}), outcome, purposeOfUse: context.purposeOfUse,
      ...(reason ? { reason } : {}), details,
    };
  }

  /**
   * A refused call: the mapped answer, and one denied row with the refusal's
   * code and the ids the database gave for it (its own rows rolled back with
   * the refusal). The source's id is the row's patient only when the database
   * named it (it is this facility's record); a 5xx writes none.
   */
  private async refusal(context: DataAccessContext, action: string, error: unknown,
    known: { mergeId?: string; sourcePatientId?: string }, reason?: string): Promise<DomainProblem | unknown> {
    const problem = patientMergeProblem(error);
    if (problem instanceof DomainProblem && problem.getStatus() < 500) {
      const ids = refusalIds(error);
      const mergeId = ids.mergeId ?? known.mergeId;
      const open = problem.code === 'MERGE_SOURCE_IN_CARE' ? refusalOpenItems(error) : [];
      await this.audit.record(this.event(context, action, 'denied',
        { ...(mergeId ? { mergeId } : {}), ...(ids.sourcePatientId ? { patientId: ids.sourcePatientId } : {}) },
        { refusal: problem.code,
          ...(mergeId ? { mergeId } : {}),
          ...(ids.targetPatientId ? { targetPatientId: ids.targetPatientId } : {}),
          ...(!ids.sourcePatientId && known.sourcePatientId ? { requestedSourcePatientId: known.sourcePatientId } : {}),
          ...(problem.code === 'MERGE_SOURCE_IN_CARE' ? { open } : {}) },
        reason));
    }
    return problem;
  }
}

function unavailable(): DomainProblem {
  return new DomainProblem(503, 'MERGE_UNAVAILABLE', 'Merging records is not available right now.');
}

/** A count the database answered, as a whole number (0 when absent). */
function count(value: unknown): number {
  const number = Number(value ?? 0);
  return Number.isSafeInteger(number) && number >= 0 ? number : 0;
}

const REFUSALS: Readonly<Record<string, readonly [number, string, string]>> = Object.freeze({
  MERGE_DENIED: [403, 'PERMISSION_DENIED', 'You do not have permission to do this.'],
  MERGE_INVALID: [400, 'VALIDATION_FAILED', 'Check the highlighted fields.'],
  MERGE_SECOND_PERSON_REQUIRED: [403, 'MERGE_SECOND_PERSON_REQUIRED',
    'Another approver must approve this. You asked for this merge.'],
  MERGE_SEARCH_FIRST: [403, 'MERGE_SEARCH_FIRST',
    'Search for the right record first, then ask to merge. A search result can be used for 10 minutes.'],
  MERGE_NOT_FOUND: [404, 'MERGE_NOT_FOUND', 'No merge request of this facility matches.'],
  PATIENT_NOT_FOUND: [404, 'PATIENT_NOT_FOUND', 'No such patient.'],
  MERGE_SOURCE_NOT_ALLOWED: [409, 'MERGE_SOURCE_NOT_ALLOWED',
    'Only an unknown or NIN Not Verified record that nobody signs in to can be merged into another.'],
  MERGE_SAME_RECORD: [409, 'MERGE_SAME_RECORD', 'These are the same record.'],
  MERGE_TARGET_NOT_ALLOWED: [409, 'MERGE_TARGET_NOT_ALLOWED', 'This record cannot receive a merge.'],
  MERGE_ALREADY_OPEN: [409, 'MERGE_ALREADY_OPEN', 'There is already a merge request for this record.'],
  MERGE_ALREADY_DECIDED: [409, 'MERGE_ALREADY_DECIDED', 'This merge request has already been decided.'],
  IDEMPOTENCY_KEY_REUSED: [409, 'IDEMPOTENCY_KEY_REUSED',
    'This request was already sent with different details. Please reload and try again.'],
  VERSION_CONFLICT: [412, 'VERSION_CONFLICT', 'Someone else changed this merge request. Reload it and try again.'],
  // ID-8b (0173): approve.
  MERGE_CHAIN: [409, 'MERGE_CHAIN',
    'Other records are merged into this record, so it cannot be merged into another. Undo those merges first.'],
  MERGE_SOURCE_HELD: [409, 'MERGE_SOURCE_HELD', 'This record is under a legal hold and cannot be merged.'],
  MERGE_TARGET_DELETION_PENDING: [409, 'MERGE_TARGET_DELETION_PENDING',
    'The record to keep has an account deletion pending, so it cannot receive a merge.'],
  MERGE_SOURCE_IN_CARE: [409, 'MERGE_SOURCE_IN_CARE',
    'This record is still in care here. Finish or close what is open on it, then approve again.'],
  // ID-8b (0173): undo.
  MERGE_NOT_MERGED: [409, 'MERGE_NOT_MERGED', 'This merge request is not merged, so there is nothing to undo.'],
  MERGE_UNDO_EXPIRED: [409, 'MERGE_UNDO_EXPIRED', 'The 30 days to undo this merge have passed.'],
});
const STATES = new Set(['P0001', '22023', '42501', '40001', '23505']);

/**
 * The answer to a database refusal of these routes. A missing function or
 * table (0172 or 0173 not applied), 0173's MERGE_CARE_CHECK_UNAVAILABLE
 * (55000) and any other database failure is 503 MERGE_UNAVAILABLE (approve's
 * and undo's 40P01 only once their retries are spent); the
 * one-open-request index (two requests in a race) is MERGE_ALREADY_OPEN, and
 * 0173's one-live-link index MERGE_SOURCE_NOT_ALLOWED (the source is already
 * merged). MERGE_SOURCE_IN_CARE carries `open`: what is still open on the
 * source, as kinds only.
 */
export function patientMergeProblem(error: unknown): DomainProblem | unknown {
  if (error instanceof DomainProblem) return error;
  if (typeof error !== 'object' || error === null) return error;
  const code = (error as { code?: unknown }).code;
  const message = String((error as { message?: unknown }).message ?? '');
  const constraint = (error as { constraint?: unknown }).constraint;
  if (code === '23505' && constraint === 'patient_merges_one_open_per_source_ux') {
    const [status, problemCode, detail] = REFUSALS.MERGE_ALREADY_OPEN as readonly [number, string, string];
    return new DomainProblem(status, problemCode, detail);
  }
  if (code === '23505' && constraint === 'patient_merges_one_live_link_per_source_ux') {
    const [status, problemCode, detail] = REFUSALS.MERGE_SOURCE_NOT_ALLOWED as readonly [number, string, string];
    return new DomainProblem(status, problemCode, detail);
  }
  if (STATES.has(String(code)) && Object.prototype.hasOwnProperty.call(REFUSALS, message)) {
    const [status, problemCode, detail] = REFUSALS[message] as readonly [number, string, string];
    if (problemCode === 'MERGE_SOURCE_IN_CARE') {
      return new DomainProblem(status, problemCode, detail, undefined, { extensions: { open: refusalOpenItems(error) } });
    }
    return new DomainProblem(status, problemCode, detail);
  }
  if (typeof code === 'string') return unavailable();
  return error;
}

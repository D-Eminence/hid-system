import { randomUUID } from 'node:crypto';
import { DeleteObjectCommand, ListObjectVersionsCommand, S3Client } from '@aws-sdk/client-s3';
import type { OcrWorkerConfig } from './config';

/**
 * Deletion of an OCR source 7 days after its jobs finished (migration 0112; owner and coordinator decisions of
 * 2026-11-11). Each round the worker lists the documents due (those already claimed first), and for each: claims it
 * (status source_deleting, under a row lock; from then the database refuses a new job, a retry or a legal hold),
 * deletes every S3 version and delete marker of its stored key, confirms none remain, and only then has the database
 * mark it source_deleted and blank the reading and review content of its OCR rows. A refused claim means no S3 call.
 * A storage failure leaves the document claimed; the next round retries it first. Logs carry ids, codes and counts.
 */

/** One row of ocr.list_worker_source_deletions (0112). */
export interface SourceDeletionCandidate {
  documentId: string;
  facilityId: string;
  storageBucket: string;
  storageKey: string;
  /** Seconds since the document became due (7 days after its latest job finished). */
  dueSeconds: number;
}

export interface SourceDeletionBacklog {
  /** Documents due now. */
  due: number;
  /** Documents due for more than 2 hours (more than 7 days and 2 hours after their job finished). */
  overdue: number;
}

/** What ocr.claim_worker_source_deletion answered; bucket and key only for a claim the worker may act on. */
export interface SourceClaimResult {
  outcome: 'claimed' | 'already_claimed' | 'already_deleted' | 'not_due';
  storageBucket: string | null;
  storageKey: string | null;
}

/** What ocr.purge_worker_source_document answered: rows blanked per table. */
export interface SourcePurgeResult {
  outcome: 'deleted' | 'already_deleted' | 'not_claimed';
  extractions: number;
  validations: number;
  confirmations: number;
}

export interface SourceDeletionRepository {
  sourceDeletionBacklog(correlationId: string): Promise<SourceDeletionBacklog>;
  listSourceDeletions(limit: number, correlationId: string): Promise<readonly SourceDeletionCandidate[]>;
  claimSourceDeletion(documentId: string, correlationId: string): Promise<SourceClaimResult>;
  purgeSourceDocument(documentId: string, deletedVersions: number, correlationId: string): Promise<SourcePurgeResult>;
  /** OCR correction observations (0172) and suggestion showings (0173) older than 180 days: how many were deleted. */
  purgeLearningObservations?(limit: number, correlationId: string): Promise<number>;
  /**
   * Saved reading corrections (0174) whose reading content is already deleted: how many were deleted. The 0112 purge
   * deletes a document's corrections with its content; this catches any recorded after that.
   */
  purgeDeletedReadingCorrections?(limit: number, correlationId: string): Promise<number>;
  /**
   * What learning kept of documents that were not looked at in full for sensitive content (0174): how many documents
   * it was deleted from, and how many are left because they were busy or failed. One page of documents, in their order,
   * after the last one of the page before (null: from the first).
   */
  purgeUncheckedLearning?(limit: number, after: string | null, correlationId: string): Promise<UncheckedLearningPurge>;
}

/** last: the last document the page looked at; null when no document is left after it. */
export interface UncheckedLearningPurge { documents: number; pending: number; last: string | null }

/** What a round's pages came to; complete: false when it stopped before the last document. */
interface UncheckedLearningRound { documents: number; pending: number; complete: boolean }

/** Correction observations deleted per round at most (0172's purge; it deletes the oldest first). */
export const LEARNING_PURGE_BATCH = 10_000;

/** Saved reading corrections deleted per round at most by the backstop (0174). */
export const READING_CORRECTIONS_PURGE_BATCH = 10_000;

/** Documents looked at per page (one transaction) for a review or a reading nobody checked (0174). */
export const UNCHECKED_LEARNING_PURGE_BATCH = 200;

/** No further page is started after this long in one round; the next round goes on after its last document. */
export const UNCHECKED_LEARNING_PURGE_MS = 60_000;

export interface SourceObjectEraser {
  /** Deletes every version and delete marker whose key is exactly `key`; resolves with how many it deleted. */
  eraseAllVersions(bucket: string, key: string, signal: AbortSignal): Promise<number>;
}

/** A storage or layout failure with a code safe to log, and how many versions were deleted before it. */
export class SourceDeletionError extends Error {
  constructor(readonly code: string, readonly deleted = 0) { super(code); this.name = 'SourceDeletionError'; }
}

/** The upload intent's key layout (clinical/objects/<uuid>, set by the EHR service); anything else is never deleted. */
const SOURCE_KEY = /^clinical\/objects\/[A-Za-z0-9-]{1,128}$/;
/** Documents taken per round; the rest wait for the next round (the overdue count shows a backlog). */
export const SOURCE_DELETION_BATCH = 100;

export class S3SourceObjectEraser implements SourceObjectEraser {
  private readonly client: S3Client;
  constructor(private readonly config: OcrWorkerConfig, client?: S3Client) {
    this.client = client ?? new S3Client({ region: config.AWS_REGION, maxAttempts: 3,
      ...(config.AWS_ENDPOINT_URL ? { endpoint: config.AWS_ENDPOINT_URL } : {}),
      forcePathStyle: config.S3_FORCE_PATH_STYLE,
      ...(config.AWS_ACCESS_KEY_ID && config.AWS_SECRET_ACCESS_KEY ? { credentials: {
        accessKeyId: config.AWS_ACCESS_KEY_ID, secretAccessKey: config.AWS_SECRET_ACCESS_KEY,
      } } : {}) });
  }

  async eraseAllVersions(bucket: string, key: string, signal: AbortSignal): Promise<number> {
    if (!SOURCE_KEY.test(key)) throw new SourceDeletionError('SOURCE_KEY_OUTSIDE_LAYOUT');
    const versions = await this.listExact(bucket, key, signal);
    let deleted = 0;
    for (const versionId of versions) {
      await this.call(() => this.client.send(new DeleteObjectCommand({ Bucket: bucket, Key: key, VersionId: versionId }),
        { abortSignal: this.requestSignal(signal) }), 'SOURCE_DELETE_FAILED', deleted);
      deleted += 1;
    }
    if ((await this.listExact(bucket, key, signal, deleted)).length > 0) {
      throw new SourceDeletionError('SOURCE_VERSIONS_REMAIN', deleted);
    }
    return deleted;
  }

  /**
   * Every version and delete marker whose key is exactly `key`. ListObjectVersions takes a prefix, so a key that
   * only starts with it (clinical/objects/<uuid>-copy, say) is listed too and dropped here.
   */
  private async listExact(bucket: string, key: string, signal: AbortSignal, deletedSoFar = 0): Promise<string[]> {
    const found: string[] = [];
    let keyMarker: string | undefined;
    let versionIdMarker: string | undefined;
    for (let page = 0; page < 100; page += 1) {
      const result = await this.call(() => this.client.send(new ListObjectVersionsCommand({ Bucket: bucket, Prefix: key,
        ...(keyMarker === undefined ? {} : { KeyMarker: keyMarker }),
        ...(versionIdMarker === undefined ? {} : { VersionIdMarker: versionIdMarker }) }),
        { abortSignal: this.requestSignal(signal) }), 'SOURCE_LIST_FAILED', deletedSoFar);
      for (const entry of [...(result.Versions ?? []), ...(result.DeleteMarkers ?? [])]) {
        if (entry.Key === key) {
          if (!entry.VersionId) throw new SourceDeletionError('SOURCE_VERSION_ID_MISSING', deletedSoFar);
          found.push(entry.VersionId);
        }
      }
      if (!result.IsTruncated) return found;
      keyMarker = result.NextKeyMarker;
      versionIdMarker = result.NextVersionIdMarker;
      if (keyMarker === undefined && versionIdMarker === undefined) {
        throw new SourceDeletionError('SOURCE_LIST_FAILED', deletedSoFar);
      }
    }
    throw new SourceDeletionError('SOURCE_LIST_TOO_LONG', deletedSoFar);
  }

  private async call<Result>(operation: () => Promise<Result>, code: string, deletedSoFar: number): Promise<Result> {
    try { return await operation(); } catch (error) {
      if (error instanceof SourceDeletionError) throw error;
      throw new SourceDeletionError(code, deletedSoFar);
    }
  }

  private requestSignal(parent: AbortSignal): AbortSignal {
    return AbortSignal.any([parent, AbortSignal.timeout(this.config.OCR_WORKER_API_TIMEOUT_MS)]);
  }
}

export type SourceDeletionLog = (level: string, event: string, fields: Readonly<Record<string, unknown>>) => void;

/** The worker's log line: one flat JSON object with timestamp, level and event (as OcrWorker writes its own). */
export const jsonLog: SourceDeletionLog = (level, event, fields) => {
  const line = JSON.stringify({ timestamp: new Date().toISOString(), level, event, ...fields });
  (level === 'error' ? process.stderr : process.stdout).write(line + '\n');
};

export interface SourceDeletionRound {
  due: number;
  overdue: number;
  deleted: number;
  failed: number;
}

export class SourceDeletionSweeper {
  /**
   * S3 versions deleted for a document in earlier rounds whose purge has not happened yet (a storage failure part-way,
   * or a purge that failed), so the audit row's objectVersionsDeleted counts every round of this worker process.
   */
  private readonly pendingVersions = new Map<string, number>();

  /** The document the last page of the unchecked learning purge ended with; null: the next page starts at the first. */
  private uncheckedAfter: string | null = null;

  constructor(private readonly repository: SourceDeletionRepository, private readonly eraser: SourceObjectEraser,
    private readonly log: SourceDeletionLog = jsonLog) {}

  /**
   * One round. A round that cannot count or list the documents due logs ocr.source_deletion.failed and no overdue
   * line (the alarm then sees missing data); every other round ends with exactly one ocr.source_deletion.overdue line,
   * also when nothing is due. The retention purges (0172's 180 days, 0174's backstop) and the deletion of what
   * unchecked documents taught (0174) run in every round, the one that could not list included; the overdue line says
   * whether the backstop failed (readingCorrectionsPurgeFailed), whether that deletion did (uncheckedLearningPurgeFailed)
   * and how many documents it left for the next round (uncheckedLearningPending).
   */
  async runRound(signal: AbortSignal): Promise<SourceDeletionRound | null> {
    const correlationId = `ocr-source-deletion-${randomUUID()}`;
    let backlog: SourceDeletionBacklog;
    let candidates: readonly SourceDeletionCandidate[];
    try {
      backlog = await this.repository.sourceDeletionBacklog(correlationId);
      candidates = await this.repository.listSourceDeletions(SOURCE_DELETION_BATCH, correlationId);
    } catch (error) {
      this.log('error', 'ocr.source_deletion.failed', { correlationId, stage: 'list', code: safeCode(error) });
      await this.purgeLearning(correlationId, signal);
      await this.purgeReadingCorrections(correlationId, signal);
      await this.purgeUnchecked(correlationId, signal);
      return null;
    }
    let deleted = 0;
    let failed = 0;
    for (const candidate of candidates) {
      if (signal.aborted) break;
      const outcome = await this.deleteOne(candidate, correlationId, signal);
      if (outcome === 'deleted') deleted += 1;
      if (outcome === 'failed') failed += 1;
    }
    await this.purgeLearning(correlationId, signal);
    const readingCorrectionsPurgeFailed = await this.purgeReadingCorrections(correlationId, signal);
    const unchecked = await this.purgeUnchecked(correlationId, signal);
    // The CloudWatch alarm's line (dev Terraform): metric filter { $.event = "ocr.source_deletion.overdue" }, value
    // $.overdue, missing data breaching. Counts taken at the start of the round.
    this.log('info', 'ocr.source_deletion.overdue', { overdue: backlog.overdue, due: backlog.due, deleted,
      readingCorrectionsPurgeFailed, uncheckedLearningPurgeFailed: unchecked === null,
      uncheckedLearningPending: unchecked?.pending ?? 0 });
    return { due: backlog.due, overdue: backlog.overdue, deleted, failed };
  }

  /**
   * The 180-day retention of OCR learning evidence (0172), in the same round. A failure (on a database without 0172
   * the function is missing) is logged with its code and never stops the source deletion.
   */
  private async purgeLearning(correlationId: string, signal: AbortSignal): Promise<void> {
    if (!this.repository.purgeLearningObservations || signal.aborted) return;
    try {
      const removed = await this.repository.purgeLearningObservations(LEARNING_PURGE_BATCH, correlationId);
      if (removed > 0) this.log('info', 'ocr.learning.purged', { correlationId, removed });
    } catch (error) {
      this.log('warn', 'ocr.learning.purge_failed', { correlationId, code: safeCode(error) });
    }
  }

  /**
   * The backstop of the 7-day deletion for saved reading corrections (0174), in the same round. A failure (on a
   * database without 0174 the function is missing) is logged with its code and never stops the source deletion; it
   * answers true, which the round's overdue line carries.
   */
  private async purgeReadingCorrections(correlationId: string, signal: AbortSignal): Promise<boolean> {
    if (!this.repository.purgeDeletedReadingCorrections || signal.aborted) return false;
    try {
      const removed = await this.repository.purgeDeletedReadingCorrections(READING_CORRECTIONS_PURGE_BATCH,
        correlationId);
      if (removed > 0) this.log('info', 'ocr.reading_corrections.purged', { correlationId, removed });
      return false;
    } catch (error) {
      this.log('warn', 'ocr.reading_corrections.purge_failed', { correlationId, code: safeCode(error) });
      return true;
    }
  }

  /**
   * Deletes what learning kept of a document that turned out sensitive when the OCR API could not finish its check
   * (stopped, too busy, the database refused, or the switch was turned off), or of one read again since (0174). It goes
   * page by page, each in its own transaction, through every document learning kept something of; a round that runs out
   * of time stops, and the next one goes on after its last page. A failure (on a database without 0174 the function is missing)
   * is logged with its code and never stops the source deletion; it answers null, and the next round tries that page again.
   */
  private async purgeUnchecked(correlationId: string, signal: AbortSignal): Promise<UncheckedLearningRound | null> {
    const round: UncheckedLearningRound = { documents: 0, pending: 0, complete: false };
    const report = () => {
      if (round.documents > 0 || round.pending > 0 || !round.complete) {
        this.log(round.pending > 0 ? 'warn' : 'info', 'ocr.learning.unchecked_purged', { correlationId, ...round });
      }
    };
    if (!this.repository.purgeUncheckedLearning || signal.aborted) return round;
    const until = Date.now() + UNCHECKED_LEARNING_PURGE_MS;
    try {
      do {
        const page = await this.repository.purgeUncheckedLearning(UNCHECKED_LEARNING_PURGE_BATCH, this.uncheckedAfter,
          correlationId);
        round.documents += page.documents;
        round.pending += page.pending;
        round.complete = page.last === null;
        this.uncheckedAfter = page.last;
      } while (!round.complete && !signal.aborted && Date.now() < until);
      report();
      return round;
    } catch (error) {
      if (round.documents > 0 || round.pending > 0) report();
      this.log('warn', 'ocr.learning.unchecked_purge_failed', { correlationId, code: safeCode(error) });
      return null;
    }
  }

  /** Claim, then S3, then the purge. Never an S3 call without a claim the database granted. */
  private async deleteOne(candidate: SourceDeletionCandidate, correlationId: string,
    signal: AbortSignal): Promise<'deleted' | 'done' | 'skipped' | 'failed'> {
    const documentId = candidate.documentId;
    const fail = (stage: string, code: string, fields: Record<string, unknown> = {}) => {
      this.log('warn', 'ocr.source_deletion.failed', { correlationId, documentId, stage, code,
        dueSeconds: candidate.dueSeconds, ...fields });
      return 'failed' as const;
    };
    let claim: SourceClaimResult;
    try {
      claim = await this.repository.claimSourceDeletion(documentId, correlationId);
    } catch (error) {
      return fail('claim', safeCode(error));
    }
    if (claim.outcome === 'not_due') {
      // A job, a retry or a legal hold came after the listing: nothing is deleted.
      this.log('info', 'ocr.source_deletion.skipped', { correlationId, documentId, code: 'SOURCE_NO_LONGER_DUE' });
      return 'skipped';
    }
    let versionsDeleted = this.pendingVersions.get(documentId) ?? 0;
    if (claim.outcome !== 'already_deleted') {
      if (!claim.storageBucket || !claim.storageKey) return fail('claim', 'SOURCE_CLAIM_INVALID');
      try {
        versionsDeleted += await this.eraser.eraseAllVersions(claim.storageBucket, claim.storageKey, signal);
      } catch (error) {
        if (error instanceof SourceDeletionError) versionsDeleted += error.deleted;
        this.remember(documentId, versionsDeleted);
        return fail('storage', safeCode(error));
      }
    }
    let result: SourcePurgeResult;
    try {
      result = await this.repository.purgeSourceDocument(documentId, versionsDeleted, correlationId);
    } catch (error) {
      this.remember(documentId, versionsDeleted);
      return fail('purge', safeCode(error), { objectVersionsDeleted: versionsDeleted });
    }
    if (result.outcome === 'not_claimed') {
      this.remember(documentId, versionsDeleted);
      return fail('purge', 'SOURCE_NOT_CLAIMED', { objectVersionsDeleted: versionsDeleted });
    }
    this.pendingVersions.delete(documentId);
    this.log('info', 'ocr.source_deletion.done', { correlationId, documentId,
      outcome: result.outcome, objectVersionsDeleted: versionsDeleted, extractionsBlanked: result.extractions,
      validationsBlanked: result.validations, confirmationsBlanked: result.confirmations,
      dueSeconds: candidate.dueSeconds });
    return result.outcome === 'deleted' ? 'deleted' : 'done';
  }

  private remember(documentId: string, versionsDeleted: number): void {
    if (versionsDeleted > 0) this.pendingVersions.set(documentId, versionsDeleted);
  }
}

function safeCode(error: unknown): string {
  if (error instanceof SourceDeletionError) return error.code;
  const code = error instanceof Error && typeof (error as Error & { code?: unknown }).code === 'string'
    ? (error as Error & { code: string }).code : 'UNKNOWN';
  return /^[A-Za-z0-9_]{1,80}$/.test(code) ? code : 'UNKNOWN';
}

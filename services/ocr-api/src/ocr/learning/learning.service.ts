import { Injectable, Logger } from '@nestjs/common';
import type { PoolClient } from 'pg';
import {
  displayedSuggestions, hasItemCorrections, itemReviews, itemSuggestions, linkedFieldPairs, observationsFor, readingFacts,
  readingWasLoaded, respelledFields, showingsFor, suggestionKeys, type CorrectedField, type ItemSuggestion,
  type LearningField, type Observation, type ReadingKey, type RuleSuggestion, type Showing, type ShownSuggestion,
} from './learning';
import { correctedLabLines, Pacer, readingParts, savedLabLines, sensitivityOf } from './sensitivity-check';
import { OcrCorrectionCapture } from './correction-capture';

/** The SQLSTATE of a database error, or a fixed code: the only thing ever logged (no text, no values). */
const failureCode = (error: unknown): string => {
  const code = (error as { code?: unknown } | null)?.code;
  return typeof code === 'string' && /^[0-9A-Z]{5}$/.test(code) ? code : 'unknown';
};

interface SuggestionRow { field_class: string; read_digest: string; context_digest: string | null; rule_id: string;
  scope: string; suggest_value: string }

/**
 * How long the learning transaction may wait: 0.5 s for a lock and 3 s for a statement (the pool's own limit is 15 s).
 * Nothing waits for it (OcrService.validate answers first), so this only keeps it from holding a connection.
 */
export const LEARNING_LIMITS_SQL =
  "select set_config('lock_timeout', '500ms', true), set_config('statement_timeout', '3000ms', true)";

/** Runs work in one transaction of its own (OcrService: READ COMMITTED, with the reviewer's session). */
export type LearningTransaction = (work: (client: PoolClient) => Promise<void>) => Promise<void>;

/**
 * Reviews that may wait for their turn: they are looked at one at a time, so a busy hour neither takes the database's
 * connections nor the processor from the people saving. One more is not looked at, and the OCR worker then deletes what
 * its document had recorded, as for any review nobody could look at (0174's ocr.purge_unchecked_learning).
 */
export const MAX_WAITING_REVIEWS = 100;

/** An accepted or rejected review, as OcrService.validate hands it over after the save committed. */
export interface LearningReview {
  jobId: string;
  validationId: string;
  /** The facility the review was saved at (the session's): OCR_CORRECTION_CAPTURE decides by it. */
  facilityId: string;
  disposition: string;
  targetDomain: string;
  acceptedFields: unknown;
  /** The payload as the reviewer validated it: stored with the review, so looked at for sensitive words with it. */
  validatedPayload?: unknown;
  /** The fields the reviewer refused and the reason they gave: looked at for sensitive words only. */
  rejectedFields?: unknown;
  reason?: unknown;
  /** The validation's corrections as the website sent them (0174 reads the stored copy itself). */
  corrections?: unknown;
  /** The extraction's structured payload, read in the save's transaction. */
  payload: unknown;
  /** The extraction's provenance (hard pages), read with it. */
  provenance?: unknown;
  shownSuggestions?: readonly ShownSuggestion[];
}

/**
 * The database side of OCR learning (0172, 0173) and of the saved reading corrections (0174). Nothing here ever fails the request: a review is saved and a reading is shown whether or not learning
 * worked (on a database without these migrations the functions are missing and nothing is learned, recorded or
 * suggested). Logs carry a code and the job id only.
 */
@Injectable()
export class OcrLearningService {
  private readonly logger = new Logger(OcrLearningService.name);
  private waiting = 0;
  private last: Promise<void> = Promise.resolve();

  // Off unless OcrModule provides the configured switch (tests that build the service by hand record nothing).
  constructor(private readonly capture: OcrCorrectionCapture = OcrCorrectionCapture.off()) {}

  /** Whether a review saved at this facility may be recorded at all (OCR_CORRECTION_CAPTURE). */
  capturesAt(facilityId: string): boolean {
    return this.capture.allows(facilityId);
  }

  /**
   * The active suggestion of each item of a reading (by item id); empty when none, sensitive or on failure. Only where
   * the review would be recorded (OCR_CORRECTION_CAPTURE, and in the test_facilities mode the database's word that the
   * facility is a sealed one): a suggestion staff refuse must count against its rule, or a wrong rule stays on.
   */
  async suggestionsFor(client: PoolClient, jobId: string, facilityId: string, payload: unknown):
    Promise<Map<string, ItemSuggestion>> {
    if (!this.capture.allows(facilityId)) return new Map();
    const keys = suggestionKeys(payload);
    if (keys.length === 0 || await sensitivityOf(readingParts(payload)) !== 'clean') return new Map();
    if (this.capture.mode === 'test_facilities' && !(await this.isTestFacility(client, jobId))) return new Map();
    try {
      const rules = await this.inSavepoint(client, 'ocr_learning_suggestions', () => this.lookUp(client, keys));
      return itemSuggestions(keys, rules);
    } catch (error) {
      this.logger.warn(JSON.stringify({ event: 'ocr.learning.suggestions_failed', code: failureCode(error), jobId }));
      return new Map();
    }
  }

  /**
   * Takes a review whose save has committed: it returns at once, and the review is looked at when its turn comes. Never
   * throws and never rejects.
   */
  afterReview(transaction: LearningTransaction, review: LearningReview): void {
    if (!this.capture.allows(review.facilityId)) return;
    if (this.waiting >= MAX_WAITING_REVIEWS) {
      this.logger.warn(JSON.stringify({ event: 'ocr.learning.review_skipped', code: 'too_many_waiting',
        jobId: review.jobId }));
      return;
    }
    this.waiting += 1;
    this.last = this.last.then(() => this.learnFromReview(transaction, review)).catch(() => undefined)
      .finally(() => { this.waiting -= 1; });
  }

  /**
   * What a saved review, accepted or rejected, means for learning; only where OCR_CORRECTION_CAPTURE allows it for the
   * review's facility. In this order:
   *
   * 1. What an accepted review teaches is worked out (a rejected one teaches nothing, so nothing of it is compared),
   *    and whether anything the review or its reading holds is sensitive, a few milliseconds at a time and before any
   *    transaction is opened. A reading that could not be loaded, or more text than can be looked at, is not clean.
   * 2. The database is told (0174's ocr.learning_review_check). It looks at the whole document itself, and answers
   *    whether the review may teach: not where another reading of the document was never reviewed and checked, which
   *    only this process could look at in full. Where it may not, it deletes everything the document's reviews
   *    recorded, its observations and showings included, and judges again every rule they helped; nothing below then
   *    runs.
   * 3. An accepted review records its corrected fields (0172) with the reading's content-free facts (0174) and what was
   *    saved where the website displayed a suggestion, and the database decides whether it was taken, and retires and
   *    switches rules on (0173).
   * 4. The database records each corrected field beside the reading (0174), which it matches to the reading itself; it
   *    is told which of them only write the same value another way.
   *
   * All in one READ COMMITTED transaction with short limits, 3 and 4 each in a savepoint. When it fails, or never runs,
   * the review stays unchecked, and the OCR worker's sweep then deletes what its document had: a deletion is never
   * forgotten. The suggestions shown are what the request says the reviewer was shown, never the rules found at save
   * time. A note is never recorded. In the test_facilities mode nothing at all happens unless the database confirms the
   * facility is a sealed demo or QA facility (fictional records only), so a real one listed by mistake records nothing.
   */
  async learnFromReview(transaction: LearningTransaction, review: LearningReview): Promise<void> {
    if (!this.capture.allows(review.facilityId)) return;
    try {
      const pacer = new Pacer(0);
      await pacer.pause(); // the answer to the reviewer goes out first
      const accepted = review.disposition === 'validated';
      const pairs = accepted ? linkedFieldPairs(review.targetDomain, review.acceptedFields, review.payload) : [];
      await pacer.pause();
      const said = itemReviews(accepted ? review.corrections : []);
      const shown = displayedSuggestions(accepted ? review.shownSuggestions ?? [] : [], review.payload);
      await pacer.pause();
      const observations = observationsFor(pairs, said,
        pairs.length > 0 ? readingFacts(review.payload, review.provenance) : undefined);
      await pacer.pause();
      const showings = showingsFor(pairs, said, shown);
      const recorded = accepted && hasItemCorrections(review.corrections, review.payload);
      await pacer.pause();
      const respelled = recorded ? respelledFields(review.corrections, review.acceptedFields, review.payload) : [];
      await pacer.pause();
      const loaded = readingWasLoaded(review.payload);
      const found = await sensitivityOf([...readingParts(review.payload), review.acceptedFields, review.rejectedFields,
        review.validatedPayload, savedLabLines(review.acceptedFields, review.validatedPayload), review.reason,
        review.corrections, correctedLabLines(review.corrections, review.payload, review.acceptedFields),
        observations.map((observation) => observation.suggestValue)]);
      if (!loaded || found === 'too_large') {
        this.logger.warn(JSON.stringify({ event: loaded ? 'ocr.learning.review_too_large'
          : 'ocr.learning.reading_not_loaded', jobId: review.jobId }));
      }
      await transaction(async (client) => {
        await client.query(LEARNING_LIMITS_SQL);
        if (this.capture.mode === 'test_facilities' && !(await this.isTestFacility(client, review.jobId))) return;
        const checked = await client.query<{ may_learn: boolean }>(
          'select ocr.learning_review_check($1, $2) as may_learn', [review.validationId, loaded && found === 'clean']);
        if (checked.rows[0]?.may_learn !== true || !accepted) return;
        if (observations.length > 0 || showings.length > 0) await this.learnRules(client, review, observations, showings);
        if (recorded) await this.recordCorrections(client, review, respelled);
      });
    } catch (error) {
      this.logger.warn(JSON.stringify({ event: 'ocr.learning.review_failed', code: failureCode(error),
        jobId: review.jobId }));
    }
  }

  /**
   * 0174: whether the session's facility is a sealed demo or QA facility. Anything else, a failure included (on a
   * database without 0174 the function is missing), records nothing; logged with a code and the job id only.
   */
  private async isTestFacility(client: PoolClient, jobId: string): Promise<boolean> {
    try {
      const result = await this.inSavepoint(client, 'ocr_capture_test_facility', () =>
        client.query<{ test_facility: boolean }>('select ocr.correction_capture_test_facility() as test_facility'));
      if (result?.rows?.[0]?.test_facility === true) return true;
      this.logger.warn(JSON.stringify({ event: 'ocr.correction_capture.not_test_facility', jobId }));
    } catch (error) {
      this.logger.warn(JSON.stringify({ event: 'ocr.correction_capture.test_facility_check_failed',
        code: failureCode(error), jobId }));
    }
    return false;
  }

  /** 0172/0173: the observations of the linked fields and the showings, in one savepoint. */
  private async learnRules(client: PoolClient, review: LearningReview, observations: readonly Observation[],
    showings: readonly Showing[]): Promise<void> {
    try {
      await this.inSavepoint(client, 'ocr_learning_review', async () => {
        await client.query('select ocr.record_correction_observations($1, $2::jsonb)',
          [review.validationId, JSON.stringify(observations)]);
        await client.query('select ocr.learning_after_validation($1, $2::jsonb)',
          [review.validationId, JSON.stringify(showings)]);
      });
    } catch (error) {
      this.logger.warn(JSON.stringify({ event: 'ocr.learning.rules_failed', code: failureCode(error),
        jobId: review.jobId }));
    }
  }

  /**
   * 0174: the database records each corrected field from the stored validation and its reading, in its savepoint; the
   * fields named here are kept too, but never counted as misread (respelledFields).
   */
  private async recordCorrections(client: PoolClient, review: LearningReview, respelled: readonly CorrectedField[]):
    Promise<void> {
    try {
      await this.inSavepoint(client, 'ocr_reading_corrections', () =>
        client.query('select ocr.record_reading_corrections($1, $2::jsonb)',
          [review.validationId, JSON.stringify(respelled)]));
    } catch (error) {
      this.logger.warn(JSON.stringify({ event: 'ocr.reading_corrections.record_failed', code: failureCode(error),
        jobId: review.jobId }));
    }
  }

  private async lookUp(client: PoolClient, keys: readonly ReadingKey[]): Promise<RuleSuggestion[]> {
    const unique = [...new Map(keys.map(({ field, readDigest, contextDigest }) =>
      [`${field}|${readDigest}|${contextDigest ?? ''}`, { field, readDigest, contextDigest }])).values()];
    const result = await client.query<SuggestionRow>(
      `select field_class, read_digest, context_digest, rule_id::text, scope, suggest_value
         from ocr.reading_suggestions($1::jsonb)`,
      [JSON.stringify(unique)]);
    return (result?.rows ?? []).map((row) => ({ field: row.field_class as LearningField, readDigest: row.read_digest,
      contextDigest: row.context_digest ?? null, ruleId: row.rule_id,
      scope: row.scope === 'platform' ? 'platform' : 'facility', value: row.suggest_value }));
  }

  private async inSavepoint<T>(client: PoolClient, name: string, work: () => Promise<T>): Promise<T> {
    await client.query(`savepoint ${name}`);
    try {
      const value = await work();
      await client.query(`release savepoint ${name}`);
      return value;
    } catch (error) {
      await client.query(`rollback to savepoint ${name}`);
      throw error;
    }
  }
}

import { Injectable, Logger } from '@nestjs/common';
import type { PoolClient } from 'pg';
import {
  correctionsAreSensitive, displayedSuggestions, hasItemCorrections, itemSuggestions, linkedFieldPairs,
  observationsAreSensitive, observationsFor, pairsAreSensitive, readingFacts, readingHoldsSensitive, readingMayLearn,
  readingWasLoaded, reviewTextIsSensitive, showingsFor, suggestionKeys, type ItemSuggestion, type LearningField,
  type Observation, type ReadingKey, type RuleSuggestion, type Showing, type ShownSuggestion,
} from './learning';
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

/** An accepted or rejected review, as OcrService.validate hands it over after the save committed. */
export interface LearningReview {
  jobId: string;
  validationId: string;
  /** The facility the review was saved at (the session's): OCR_CORRECTION_CAPTURE decides by it. */
  facilityId: string;
  disposition: string;
  targetDomain: string;
  acceptedFields: unknown;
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
 * The database side of OCR learning (0172, 0173) and of the saved reading corrections (0174). Every call runs inside
 * its own savepoint and never fails the request: a review is saved and a reading is shown whether or not learning
 * worked (on a database without these migrations the functions are missing and nothing is learned, recorded or
 * suggested). Logs carry a code and the job id only.
 */
@Injectable()
export class OcrLearningService {
  private readonly logger = new Logger(OcrLearningService.name);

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
    if (keys.length === 0 || !readingMayLearn(payload)) return new Map();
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
   * After an accepted review committed, in its own READ COMMITTED transaction (OcrService.validate) with short limits,
   * and only where OCR_CORRECTION_CAPTURE allows it for the review's facility: records its corrected fields (0172)
   * with the reading's content-free facts (0174), whether each suggestion the website displayed was taken, and lets
   * the database retire and switch rules on (0173); then lets the database record each corrected field beside the
   * reading (0174), which it matches to the reading itself. The suggestions shown are what the request says the
   * reviewer was shown, never the rules found at save time.
   *
   * A sensitive reading, or a review holding anything sensitive, teaches nothing: the database is only told so, and
   * deletes what earlier reviews of the document recorded. It is told because its own check cannot look a medicine or
   * diagnosis up on the lists. Nothing at all for a rejection, or when the stored reading could not be loaded (nobody
   * can then say whether it is sensitive). A note is never recorded. In the test_facilities mode, nothing either unless
   * the database confirms the facility is a sealed demo or QA facility (fictional records only), so a real facility
   * listed by mistake records nothing.
   */
  async learnFromReview(client: PoolClient, review: LearningReview): Promise<void> {
    if (!this.capture.allows(review.facilityId) || review.disposition !== 'validated') return;
    const pairs = linkedFieldPairs(review.targetDomain, review.acceptedFields, review.payload);
    const shown = displayedSuggestions(review.shownSuggestions ?? [], review.payload);
    const observations = observationsFor(pairs, shown, readingFacts(review.payload, review.provenance));
    const sensitive = readingHoldsSensitive(review.payload) || pairsAreSensitive(pairs)
      || reviewTextIsSensitive(review.acceptedFields, review.rejectedFields, review.reason)
      || correctionsAreSensitive(review.corrections) || observationsAreSensitive(observations);
    if (!sensitive && !readingWasLoaded(review.payload)) {
      this.logger.warn(JSON.stringify({ event: 'ocr.learning.reading_not_loaded', jobId: review.jobId }));
      return;
    }
    const corrected = hasItemCorrections(review.corrections, review.payload);
    if (!sensitive && pairs.length === 0 && !corrected) return;
    await client.query(LEARNING_LIMITS_SQL);
    if (this.capture.mode === 'test_facilities' && !(await this.isTestFacility(client, review.jobId))) return;
    if (!sensitive && pairs.length > 0) await this.learnRules(client, review, observations, showingsFor(pairs, shown));
    // Also after observations alone: where the database finds the document sensitive, this call deletes them again.
    if (sensitive || corrected || observations.length > 0) await this.recordCorrections(client, review, sensitive);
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
      this.logger.warn(JSON.stringify({ event: 'ocr.learning.review_failed', code: failureCode(error),
        jobId: review.jobId }));
    }
  }

  /**
   * 0174: the database records each corrected field from the stored validation and its reading, in its savepoint; for
   * a sensitive review it records nothing and deletes what the document had.
   */
  private async recordCorrections(client: PoolClient, review: LearningReview, sensitive: boolean): Promise<void> {
    try {
      await this.inSavepoint(client, 'ocr_reading_corrections', () =>
        client.query('select ocr.record_reading_corrections($1, $2)', [review.validationId, sensitive]));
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

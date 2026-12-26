import { Injectable, Logger } from '@nestjs/common';
import type { PoolClient } from 'pg';
import {
  acceptedFieldsAreSensitive, correctionsAreSensitive, displayedSuggestions, hasItemCorrections, itemSuggestions,
  linkedFieldPairs, observationsAreSensitive, observationsFor, pairsAreSensitive, readingFacts, readingMayLearn,
  showingsFor, suggestionKeys, type FieldPair, type ItemSuggestion, type LearningField, type RuleSuggestion,
  type ShownSuggestion,
} from './learning';
import { OcrCorrectionCapture } from './correction-capture';

/** The SQLSTATE of a database error, or a fixed code: the only thing ever logged (no text, no values). */
const failureCode = (error: unknown): string => {
  const code = (error as { code?: unknown } | null)?.code;
  return typeof code === 'string' && /^[0-9A-Z]{5}$/.test(code) ? code : 'unknown';
};

interface SuggestionRow { field_class: string; read_digest: string; rule_id: string; scope: string;
  suggest_value: string }

/** An accepted or rejected review, as OcrService.validate hands it over after the save committed. */
export interface LearningReview {
  jobId: string;
  validationId: string;
  /** The facility the review was saved at (the session's): OCR_CORRECTION_CAPTURE decides by it. */
  facilityId: string;
  disposition: string;
  targetDomain: string;
  acceptedFields: unknown;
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

  /** The active suggestion of each item of a reading (by item id); empty when none, sensitive or on failure. */
  async suggestionsFor(client: PoolClient, jobId: string, payload: unknown): Promise<Map<string, ItemSuggestion>> {
    const keys = suggestionKeys(payload);
    if (keys.length === 0 || !readingMayLearn(payload)) return new Map();
    try {
      const rules = await this.inSavepoint(client, 'ocr_learning_suggestions', () => this.lookUp(client, keys));
      return itemSuggestions(keys, rules);
    } catch (error) {
      this.logger.warn(JSON.stringify({ event: 'ocr.learning.suggestions_failed', code: failureCode(error), jobId }));
      return new Map();
    }
  }

  /**
   * After an accepted review committed, in its own READ COMMITTED transaction (OcrService.validate), and only where
   * OCR_CORRECTION_CAPTURE allows it for the review's facility: records its corrected fields (0172) with the reading's
   * content-free facts (0174), whether each suggestion the website displayed was taken, and lets the database retire
   * and switch rules on (0173); then lets the database record each corrected field beside the reading (0174), which
   * it matches to the reading itself. The suggestions shown are what the request says the reviewer was shown, never
   * the rules found at save time. Nothing for a rejection, a sensitive reading or a review saving a sensitive value.
   * In the test_facilities mode, nothing either unless the database confirms the facility is a sealed demo or QA
   * facility (fictional records only), so a real facility listed by mistake records nothing.
   * Learning never shares the validation's SERIALIZABLE transaction, so it can neither abort nor delay the save.
   */
  async learnFromReview(client: PoolClient, review: LearningReview): Promise<void> {
    if (!this.capture.allows(review.facilityId)) return;
    if (review.disposition !== 'validated' || !readingMayLearn(review.payload)
      || acceptedFieldsAreSensitive(review.acceptedFields) || correctionsAreSensitive(review.corrections)) return;
    const pairs = linkedFieldPairs(review.targetDomain, review.acceptedFields, review.payload);
    if (pairsAreSensitive(pairs)) return;
    if (this.capture.mode === 'test_facilities' && !(await this.isTestFacility(client, review))) return;
    if (pairs.length > 0) await this.learnRules(client, review, pairs);
    if (hasItemCorrections(review.corrections)) await this.recordCorrections(client, review);
  }

  /**
   * 0174: whether the session's facility is a sealed demo or QA facility. Anything else, a failure included (on a
   * database without 0174 the function is missing), records nothing; logged with a code and the job id only.
   */
  private async isTestFacility(client: PoolClient, review: LearningReview): Promise<boolean> {
    try {
      const result = await this.inSavepoint(client, 'ocr_capture_test_facility', () =>
        client.query<{ test_facility: boolean }>('select ocr.correction_capture_test_facility() as test_facility'));
      if (result?.rows?.[0]?.test_facility === true) return true;
      this.logger.warn(JSON.stringify({ event: 'ocr.correction_capture.not_test_facility', jobId: review.jobId }));
    } catch (error) {
      this.logger.warn(JSON.stringify({ event: 'ocr.correction_capture.test_facility_check_failed',
        code: failureCode(error), jobId: review.jobId }));
    }
    return false;
  }

  /** 0172/0173: the observations of the linked fields and the showings, in one savepoint. */
  private async learnRules(client: PoolClient, review: LearningReview, pairs: readonly FieldPair[]): Promise<void> {
    const shown = displayedSuggestions(review.shownSuggestions ?? [], review.payload);
    const observations = observationsFor(pairs, shown, readingFacts(review.payload, review.provenance));
    if (observationsAreSensitive(observations)) return;
    try {
      await this.inSavepoint(client, 'ocr_learning_review', async () => {
        await client.query('select ocr.record_correction_observations($1, $2::jsonb)',
          [review.validationId, JSON.stringify(observations)]);
        await client.query('select ocr.learning_after_validation($1, $2::jsonb)',
          [review.validationId, JSON.stringify(showingsFor(pairs, shown))]);
      });
    } catch (error) {
      this.logger.warn(JSON.stringify({ event: 'ocr.learning.review_failed', code: failureCode(error),
        jobId: review.jobId }));
    }
  }

  /** 0174: the database records each corrected field from the stored validation and its reading, in its savepoint. */
  private async recordCorrections(client: PoolClient, review: LearningReview): Promise<void> {
    try {
      await this.inSavepoint(client, 'ocr_reading_corrections', () =>
        client.query('select ocr.record_reading_corrections($1)', [review.validationId]));
    } catch (error) {
      this.logger.warn(JSON.stringify({ event: 'ocr.reading_corrections.record_failed', code: failureCode(error),
        jobId: review.jobId }));
    }
  }

  private async lookUp(client: PoolClient, keys: readonly { field: LearningField; readDigest: string }[]):
    Promise<RuleSuggestion[]> {
    const unique = [...new Map(keys.map((key) => [`${key.field}|${key.readDigest}`,
      { field: key.field, readDigest: key.readDigest }])).values()];
    const result = await client.query<SuggestionRow>(
      'select field_class, read_digest, rule_id::text, scope, suggest_value from ocr.reading_suggestions($1::jsonb)',
      [JSON.stringify(unique)]);
    return (result?.rows ?? []).map((row) => ({ field: row.field_class as LearningField, readDigest: row.read_digest,
      ruleId: row.rule_id, scope: row.scope === 'platform' ? 'platform' : 'facility', value: row.suggest_value }));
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

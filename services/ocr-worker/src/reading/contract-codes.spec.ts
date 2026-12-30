import { DOSE_CHECK_REASONS, HARD_READ_FAILURE_CODES, READING_DROP_REASON_CODES, readingCountsSchema } from './contract';
import { DOSE_CHECK_REASONS as CHECKED_REASONS } from './dose-checks';
import { checkReasonSentence, DROP_REASONS } from './items';
import { TIDY_DROP_REASONS } from './tidy';
import type { HardReadFailure } from './reader';

describe('reading counts: closed key lists', () => {
  it('the drop reason codes are exactly the reader\'s drop reasons', () => {
    expect([...READING_DROP_REASON_CODES].sort()).toEqual([...DROP_REASONS, ...TIDY_DROP_REASONS].sort());
  });

  it('the hard-read failure codes are exactly HardReadFailure', () => {
    // Compile-time: every listed code is a HardReadFailure and every HardReadFailure is listed.
    const listed: readonly HardReadFailure[] = HARD_READ_FAILURE_CODES;
    const exhaustive: Record<HardReadFailure, true> = Object.fromEntries(
      HARD_READ_FAILURE_CODES.map((code) => [code, true])) as Record<HardReadFailure, true>;
    expect(listed.length).toBe(Object.keys(exhaustive).length);
  });

  it('refuses any other key, such as a word from a document', () => {
    const base = { version: 1, droppedByReasonFirstPass: {}, hardPageAgreement: { fieldsCompared: 0, fieldsAgreed: 0,
      itemsPaired: 0, itemsSingle: 0, drugSplits: 0, alternativesDropped: 0 }, zoomCalls: 0, zoomLimited: 0,
      zoomFailed: 0, hardPageDeadlineHits: 0, hardReadFailures: {} };
    expect(readingCountsSchema.safeParse({ ...base, droppedByReason: { text_not_on_line: 1 } }).success).toBe(true);
    expect(readingCountsSchema.safeParse({ ...base, droppedByReason: { paracetamol: 1 } }).success).toBe(false);
    expect(readingCountsSchema.safeParse({ ...base, droppedByReason: {}, hardReadFailures: { malaria: 1 } }).success)
      .toBe(false);
  });
});

describe('dose check reasons: a closed list', () => {
  const base = { version: 1, droppedByReason: {}, droppedByReasonFirstPass: {}, hardPageAgreement: { fieldsCompared: 0,
    fieldsAgreed: 0, itemsPaired: 0, itemsSingle: 0, drugSplits: 0, alternativesDropped: 0 }, zoomCalls: 0,
  zoomLimited: 0, zoomFailed: 0, hardPageDeadlineHits: 0, hardReadFailures: {} };

  it('the reasons the checks add are the contract\'s, each with its own sentence', () => {
    expect(CHECKED_REASONS).toBe(DOSE_CHECK_REASONS);
    expect([...DOSE_CHECK_REASONS]).toEqual(['dose_above_limit', 'daily_dose_above_limit', 'frequency_above_limit',
      'strength_not_listed']);
    for (const code of DOSE_CHECK_REASONS) expect(checkReasonSentence([code])).not.toBe('Check this against the paper.');
    expect(new Set(DOSE_CHECK_REASONS.map((code) => checkReasonSentence([code]))).size).toBe(DOSE_CHECK_REASONS.length);
  });

  it('counts accept only those reasons, and counts without them still read', () => {
    expect(readingCountsSchema.safeParse(base).success).toBe(true);
    expect(readingCountsSchema.safeParse({ ...base, doseCheckReasons: {} }).success).toBe(true);
    expect(readingCountsSchema.safeParse({ ...base, doseCheckReasons: { strength_not_listed: 2 } }).success).toBe(true);
    expect(readingCountsSchema.safeParse({ ...base, doseCheckReasons: { fictamol: 1 } }).success).toBe(false);
    expect(readingCountsSchema.safeParse({ ...base, doseCheckReasons: { dose_above_limit: -1 } }).success).toBe(false);
  });
});

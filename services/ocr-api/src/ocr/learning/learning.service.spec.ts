import { Logger } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { readDigest } from './learning';
import { OcrLearningService } from './learning.service';
import { OcrCorrectionCapture } from './correction-capture';

// Fictional fixtures only.
const id = (n: number) => `it-${n.toString(16).padStart(16, '0')}`;
const reading = (name: string) => ({ contract: 'hid-paper-reading-v2', items: [{ id: id(1), kind: 'medicine',
  asWritten: name, plain: 'x', fields: { name, strength: '500 mg', frequency: 'tds' } }] });
const FACILITY = '10000000-0000-4000-8000-000000000001';
const OTHER_FACILITY = '10000000-0000-4000-8000-000000000002';
const review = (payload: unknown, overrides: Record<string, unknown> = {}) => ({ jobId: 'job-1',
  validationId: '11111111-1111-4111-8111-111111111111', facilityId: FACILITY, disposition: 'validated',
  targetDomain: 'PHARMACY',
  acceptedFields: { medications: [{ itemId: id(1), medicationText: 'Amoxicillin', strengthText: '500mg',
    frequencyText: 'tds' }] }, payload, ...overrides });

/** Capture on (the owner's written permission is a fictional reference here). */
const capturing = () => new OcrLearningService(new OcrCorrectionCapture({ mode: 'on',
  approvalRef: 'Fictional permission reference' }));
const unknownFacts = { sourceHandwritten: null, readingConfidence: null, doseSpecificFlag: null, readBy: null,
  hardPage: null };

function client(answer: (sql: string) => unknown = () => ({ rows: [] })) {
  const query = jest.fn(async (sql: string) => answer(sql));
  return { client: { query } as unknown as PoolClient, query, sqls: () => query.mock.calls.map(([sql]) => sql) };
}

describe('OCR learning service', () => {
  beforeEach(() => jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined));
  afterEach(() => jest.restoreAllMocks());

  it('records the observations in one savepoint after an accepted review with no suggestion', async () => {
    const db = client();
    await capturing().learnFromReview(db.client, review(reading('Amoxicilin')));
    const [, observations] = db.query.mock.calls[1] as unknown as [string, [string, string]];
    expect(JSON.parse(observations[1])).toEqual([{ field: 'name', readDigest: readDigest('name', 'amoxicilin'),
      suggestValue: 'Amoxicillin', ...unknownFacts }]);
  });

  const displayed = (value: string) => [{ itemId: id(1), ruleId: '22222222-2222-4222-8222-222222222222',
    field: 'name' as const, value }];

  it('records a displayed suggestion taken as a showing, not as new evidence', async () => {
    const db = client();
    await capturing().learnFromReview(db.client,
      { ...review(reading('Amoxicilin')), shownSuggestions: displayed('Amoxicillin') });
    expect(db.sqls()).toEqual(['savepoint ocr_learning_review',
      'select ocr.record_correction_observations($1, $2::jsonb)', 'select ocr.learning_after_validation($1, $2::jsonb)',
      'release savepoint ocr_learning_review']);
    const [, observations] = db.query.mock.calls[1] as unknown as [string, [string, string]];
    expect(JSON.parse(observations[1])).toEqual([]);
    const [, showings] = db.query.mock.calls[2] as unknown as [string, [string, string]];
    expect(JSON.parse(showings[1])).toEqual([{ ruleId: '22222222-2222-4222-8222-222222222222', outcome: 'accepted',
      field: 'name', readDigest: readDigest('name', 'amoxicilin') }]);
  });

  it('records a displayed suggestion not taken as rejected', async () => {
    const db = client();
    await capturing().learnFromReview(db.client,
      { ...review(reading('Amoxicilin')), shownSuggestions: displayed('Ampicillin') });
    const [, showings] = db.query.mock.calls[2] as unknown as [string, [string, string]];
    expect(JSON.parse(showings[1])).toEqual([{ ruleId: '22222222-2222-4222-8222-222222222222', outcome: 'rejected',
      field: 'name', readDigest: readDigest('name', 'amoxicilin') }]);
  });

  it('judges only what was displayed: a rule active at save time but not shown is no showing, its field is evidence',
    async () => {
      const rule = { field_class: 'name', read_digest: readDigest('name', 'amoxicilin'), rule_id: 'r1',
        scope: 'facility', suggest_value: 'Amoxicillin' };
      const db = client((sql) => ({ rows: sql.includes('reading_suggestions') ? [rule] : [] }));
      await capturing().learnFromReview(db.client, review(reading('Amoxicilin')));
      expect(db.sqls().some((sql) => sql.includes('reading_suggestions'))).toBe(false);
      const [, observations] = db.query.mock.calls[1] as unknown as [string, [string, string]];
      expect(JSON.parse(observations[1])).toHaveLength(1);
      const [, showings] = db.query.mock.calls[2] as unknown as [string, [string, string]];
      expect(JSON.parse(showings[1])).toEqual([]);
    });

  it('teaches nothing when a saved synonym stands for a sensitive list entry (lab ZN stain is AFB)', async () => {
    const labReading = { contract: 'hid-paper-reading-v2', items: [{ id: id(1), kind: 'lab_result', asWritten: 'ZN stian',
      plain: 'x', fields: { test: 'ZN stian' } }] };
    const db = client();
    await capturing().learnFromReview(db.client, review(labReading, { targetDomain: 'LAB',
      acceptedFields: { observations: [{ itemId: id(1), testName: 'ZN stain' }] } }));
    expect(db.query).not.toHaveBeenCalled();
  });

  it('never counts a sensitive value as displayed', async () => {
    const db = client();
    await capturing().learnFromReview(db.client,
      { ...review(reading('Amoxicilin')), shownSuggestions: displayed('Truvada') });
    const [, showings] = db.query.mock.calls[2] as unknown as [string, [string, string]];
    expect(JSON.parse(showings[1])).toEqual([]);
  });

  it('does nothing for a rejection, a sensitive reading, a sensitive value saved, or an unlinked review', async () => {
    for (const args of [review(reading('Amoxicilin'), { disposition: 'rejected' }), review(reading('Tenofovir')),
      review(reading('Lamivir'), { acceptedFields: { medications: [{ itemId: id(1), medicationText: 'Lamivudine' }] } }),
      review(reading('Amoxicilin'), { acceptedFields: { medications: [{ itemId: id(1), medicationText: 'Amoxicillin' },
        { medicationText: 'Tenofovir' }] } }),
      review(reading('Amoxicilin'), { acceptedFields: { medicationText: 'Amoxicillin' } })]) {
      const db = client();
      await capturing().learnFromReview(db.client, args);
      expect(db.query).not.toHaveBeenCalled();
    }
  });

  it('rolls back to its savepoint and never throws when the database refuses (e.g. no 0172 yet)', async () => {
    const db = client((sql) => {
      if (sql.startsWith('select ocr.record')) throw Object.assign(new Error('function does not exist Amoxicilin'), { code: '42883' });
      return { rows: [] };
    });
    const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    await expect(capturing().learnFromReview(db.client, review(reading('Amoxicilin')))).resolves.toBeUndefined();
    expect(db.sqls().at(-1)).toBe('rollback to savepoint ocr_learning_review');
    expect(warn).toHaveBeenCalledWith(JSON.stringify({ event: 'ocr.learning.review_failed', code: '42883', jobId: 'job-1' }));
    expect(JSON.stringify(warn.mock.calls)).not.toContain('Amoxicilin');
  });

  it('looks suggestions up for a reading, and none for a sensitive one or on failure', async () => {
    const rule = { field_class: 'name', read_digest: readDigest('name', 'amoxicilin'), rule_id: 'r1', scope: 'platform',
      suggest_value: 'Amoxicillin' };
    const db = client(() => ({ rows: [rule] }));
    const shown = await new OcrLearningService().suggestionsFor(db.client, 'job-1', reading('Amoxicilin'));
    expect(shown.get(id(1))).toMatchObject({ text: 'Possibly Amoxicillin? Check the paper', scope: 'platform' });
    const sensitive = client(() => ({ rows: [rule] }));
    expect((await new OcrLearningService().suggestionsFor(sensitive.client, 'job-1', reading('Tenofovir'))).size).toBe(0);
    expect(sensitive.query).not.toHaveBeenCalled();
    const failing = client((sql) => { if (sql.includes('reading_suggestions')) throw new Error('boom'); return { rows: [] }; });
    expect((await new OcrLearningService().suggestionsFor(failing.client, 'job-1', reading('Amoxicilin'))).size).toBe(0);
    expect(failing.sqls().at(-1)).toBe('rollback to savepoint ocr_learning_suggestions');
  });

  // OCR_CORRECTION_CAPTURE (owner decision of 2026-12-26): off unless configured.
  const withCorrections = (overrides: Record<string, unknown> = {}) => review(reading('Amoxicilin'), {
    corrections: [{ itemId: id(1), kind: 'medicine', page: 1, field: 'strengthText', oldValue: '50mg',
      newValue: '500mg', fields: ['strength'], changeReason: 'misread' }], ...overrides });

  it('records nothing by default: neither observations nor reading corrections', async () => {
    const db = client();
    const service = new OcrLearningService();
    expect(service.capturesAt(FACILITY)).toBe(false);
    await service.learnFromReview(db.client, withCorrections());
    expect(db.query).not.toHaveBeenCalled();
  });

  it('records nothing when the switch is off, even for a facility that would be listed', async () => {
    const db = client();
    const service = new OcrLearningService(new OcrCorrectionCapture({ mode: 'off', facilityIds: [FACILITY] }));
    await service.learnFromReview(db.client, withCorrections());
    expect(db.query).not.toHaveBeenCalled();
  });

  const TEST_FACILITY_CHECK = 'select ocr.correction_capture_test_facility() as test_facility';
  const confirming = (testFacility: boolean) => client((sql) =>
    (sql === TEST_FACILITY_CHECK ? { rows: [{ test_facility: testFacility }] } : { rows: [] }));

  it('records at the listed test facilities only, once the database confirms each holds fictional records', async () => {
    const service = new OcrLearningService(new OcrCorrectionCapture({ mode: 'test_facilities',
      facilityIds: [FACILITY.toUpperCase()] }));
    const listed = confirming(true);
    await service.learnFromReview(listed.client, withCorrections());
    expect(listed.sqls()).toEqual(['savepoint ocr_capture_test_facility', TEST_FACILITY_CHECK,
      'release savepoint ocr_capture_test_facility', 'savepoint ocr_learning_review',
      'select ocr.record_correction_observations($1, $2::jsonb)', 'select ocr.learning_after_validation($1, $2::jsonb)',
      'release savepoint ocr_learning_review', 'savepoint ocr_reading_corrections',
      'select ocr.record_reading_corrections($1)', 'release savepoint ocr_reading_corrections']);
    const other = client();
    expect(service.capturesAt(OTHER_FACILITY)).toBe(false);
    await service.learnFromReview(other.client, withCorrections({ facilityId: OTHER_FACILITY }));
    expect(other.query).not.toHaveBeenCalled();
  });

  it('records nothing at a listed facility the database does not confirm, or when it cannot ask', async () => {
    const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    const service = new OcrLearningService(new OcrCorrectionCapture({ mode: 'test_facilities',
      facilityIds: [FACILITY] }));
    const real = confirming(false);
    await service.learnFromReview(real.client, withCorrections());
    expect(real.sqls()).toEqual(['savepoint ocr_capture_test_facility', TEST_FACILITY_CHECK,
      'release savepoint ocr_capture_test_facility']);
    const missing = client((sql) => {
      if (sql === TEST_FACILITY_CHECK) throw Object.assign(new Error('Fictional failure'), { code: '42883' });
      return { rows: [] };
    });
    await service.learnFromReview(missing.client, withCorrections());
    expect(missing.sqls()).toEqual(['savepoint ocr_capture_test_facility', TEST_FACILITY_CHECK,
      'rollback to savepoint ocr_capture_test_facility']);
    expect(warn.mock.calls.map(([line]) => JSON.parse(String(line)))).toEqual([
      { event: 'ocr.correction_capture.not_test_facility', jobId: 'job-1' },
      { event: 'ocr.correction_capture.test_facility_check_failed', code: '42883', jobId: 'job-1' }]);
  });

  it('does not ask the test-facility question when capture is on (the owner\'s written permission)', async () => {
    const db = client();
    await capturing().learnFromReview(db.client, withCorrections());
    expect(db.sqls()).not.toContain(TEST_FACILITY_CHECK);
  });

  it('refuses a test-facility switch with no facility and an on switch with no permission reference', () => {
    expect(() => new OcrCorrectionCapture({ mode: 'test_facilities', facilityIds: [] })).toThrow(/facility/);
    expect(() => new OcrCorrectionCapture({ mode: 'on' })).toThrow(/written permission/);
    expect(() => new OcrCorrectionCapture({ mode: 'on', approvalRef: '  ' })).toThrow(/written permission/);
  });

  it('sends the reading corrections command the validation id only; the database reads the rest itself', async () => {
    const db = client();
    await capturing().learnFromReview(db.client, withCorrections({ targetDomain: 'EHR', acceptedFields: {
      content: 'Fictional note' } }));
    expect(db.sqls()).toEqual(['savepoint ocr_reading_corrections', 'select ocr.record_reading_corrections($1)',
      'release savepoint ocr_reading_corrections']);
    const [, params] = db.query.mock.calls[1] as unknown as [string, unknown[]];
    expect(params).toEqual(['11111111-1111-4111-8111-111111111111']);
  });

  it('never records a sensitive reading or a sensitive correction, not even the reading corrections', async () => {
    for (const args of [withCorrections({ payload: reading('Tenofovir') }),
      withCorrections({ corrections: [{ itemId: id(1), field: 'medicationText', oldValue: 'Amoxil',
        newValue: 'Truvada' }] }),
      withCorrections({ disposition: 'rejected' })]) {
      const db = client();
      await capturing().learnFromReview(db.client, args);
      expect(db.query).not.toHaveBeenCalled();
    }
  });

  it('a failing reading corrections call rolls back its own savepoint, is logged with a code and never throws',
    async () => {
      const db = client((sql) => {
        if (sql.startsWith('select ocr.record_reading_corrections')) {
          throw Object.assign(new Error('function does not exist 500mg'), { code: '42883' });
        }
        return { rows: [] };
      });
      const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
      await expect(capturing().learnFromReview(db.client, withCorrections())).resolves.toBeUndefined();
      expect(db.sqls()).toContain('release savepoint ocr_learning_review');
      expect(db.sqls().at(-1)).toBe('rollback to savepoint ocr_reading_corrections');
      expect(warn).toHaveBeenCalledWith(JSON.stringify({ event: 'ocr.reading_corrections.record_failed',
        code: '42883', jobId: 'job-1' }));
      expect(JSON.stringify(warn.mock.calls)).not.toContain('500mg');
    });

  it('sends the reading\'s facts with each observation', async () => {
    const db = client();
    const payload = { contract: 'hid-paper-reading-v2',
      pages: [{ page: 1, lines: [{ id: 'p1-l1', text: 'Fictional', handwritten: true }] }],
      items: [{ id: id(1), kind: 'medicine', page: 1, asWritten: 'Amoxicilin', plain: 'x', lineIds: ['p1-l1'],
        confidence: 'check_carefully', checkReasons: ['strength_mismatch'], readBy: 'reread',
        fields: { name: 'Amoxicilin', strength: '500 mg', frequency: 'tds' } }] };
    await capturing().learnFromReview(db.client, review(payload, { provenance: { reading: { hardPages: [1] } } }));
    const [, observations] = db.query.mock.calls[1] as unknown as [string, [string, string]];
    expect(JSON.parse(observations[1])).toEqual([{ field: 'name', readDigest: readDigest('name', 'amoxicilin'),
      suggestValue: 'Amoxicillin', sourceHandwritten: true, readingConfidence: 'check_carefully',
      doseSpecificFlag: true, readBy: 'reread', hardPage: true }]);
  });
});

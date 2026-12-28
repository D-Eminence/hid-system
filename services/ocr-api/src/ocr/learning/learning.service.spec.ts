import { Logger } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { readDigest } from './learning';
import { LEARNING_LIMITS_SQL, MAX_WAITING_REVIEWS, OcrLearningService } from './learning.service';
import { OcrCorrectionCapture } from './correction-capture';

// Fictional fixtures only.
const id = (n: number) => `it-${n.toString(16).padStart(16, '0')}`;
const reading = (name: string) => ({ contract: 'hid-paper-reading-v2', items: [{ id: id(1), kind: 'medicine',
  asWritten: name, plain: 'x', fields: { name, strength: '500 mg', frequency: 'tds' } }] });
const labReading = (test: string, value: string) => ({ contract: 'hid-paper-reading-v2', items: [{ id: id(1),
  kind: 'lab_result', asWritten: 'x', plain: 'x', fields: { test, value } }] });
const FACILITY = '10000000-0000-4000-8000-000000000001';
const OTHER_FACILITY = '10000000-0000-4000-8000-000000000002';
const review = (payload: unknown, overrides: Record<string, unknown> = {}) => ({ jobId: 'job-1',
  validationId: '11111111-1111-4111-8111-111111111111', facilityId: FACILITY, disposition: 'validated',
  targetDomain: 'PHARMACY',
  acceptedFields: { medications: [{ itemId: id(1), medicationText: 'Amoxicillin', strengthText: '500mg',
    frequencyText: 'tds' }] },
  corrections: [{ itemId: id(1), field: 'medicationText', oldValue: 'Amoxicilin', newValue: 'Amoxicillin',
    fields: ['name'], changeReason: 'misread' }], payload, ...overrides });

const TEST_FACILITY_CHECK = 'select ocr.correction_capture_test_facility() as test_facility';
const RECORD = 'select ocr.record_reading_corrections($1, $2::jsonb)';
const CHECK = 'select ocr.learning_review_check($1, $2) as may_learn';
const OBSERVE = 'select ocr.record_correction_observations($1, $2::jsonb)';
const AFTER = 'select ocr.learning_after_validation($1, $2::jsonb)';
const VALIDATION = '11111111-1111-4111-8111-111111111111';
/** Capture on (the owner's written permission is a fictional reference here). */
const capturing = () => new OcrLearningService(new OcrCorrectionCapture({ mode: 'on',
  approvalRef: 'Fictional permission reference' }));
const unknownFacts = { sourceHandwritten: null, readingConfidence: null, doseSpecificFlag: null, readBy: null,
  hardPage: null };

/** A database that finds every review ordinary, unless the answer given says otherwise. */
function client(answer: (sql: string) => unknown = () => undefined) {
  const query = jest.fn(async (sql: string, _params?: unknown[]) => answer(sql)
    ?? { rows: sql === CHECK ? [{ may_learn: true }] : [] });
  const db = { query } as unknown as PoolClient;
  const transaction = jest.fn(async (work: (client: PoolClient) => Promise<void>) => work(db));
  const sent = (sql: string) => query.mock.calls.filter(([text]) => text === sql).map(([, params]) => params);
  return { query, client: db, transaction, sqls: () => query.mock.calls.map(([sql]) => sql), sent,
    /** What one of the JSON commands was sent. */
    json: (sql: string) => JSON.parse(String(sent(sql)[0]?.[1])) as unknown };
}

describe('OCR learning service', () => {
  beforeEach(() => jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined));
  afterEach(() => jest.restoreAllMocks());

  it('records the observations in one savepoint after an accepted review with no suggestion', async () => {
    const db = client();
    await capturing().learnFromReview(db.transaction, review(reading('Amoxicilin')));
    expect(db.json(OBSERVE)).toEqual([{ field: 'name', readDigest: readDigest('name', 'amoxicilin'), contextDigest: null,
      itemId: id(1), suggestValue: 'Amoxicillin', ...unknownFacts }]);
  });

  const displayed = (value: string) => [{ itemId: id(1), ruleId: '22222222-2222-4222-8222-222222222222',
    field: 'name' as const, value }];

  it('sends a displayed suggestion taken as a showing beside its correction, which the database then leaves out (S3)', async () => {
    const db = client();
    await capturing().learnFromReview(db.transaction,
      { ...review(reading('Amoxicilin')), shownSuggestions: displayed('Amoxicillin') });
    expect(db.sqls()).toEqual([LEARNING_LIMITS_SQL, CHECK, 'savepoint ocr_learning_review', OBSERVE, AFTER,
      'release savepoint ocr_learning_review', 'savepoint ocr_reading_corrections', RECORD,
      'release savepoint ocr_reading_corrections']);
    expect(db.json(OBSERVE)).toEqual([expect.objectContaining({ field: 'name', suggestValue: 'Amoxicillin' })]);
    expect(db.json(AFTER)).toEqual([{ ruleId: '22222222-2222-4222-8222-222222222222', savedValue: 'Amoxicillin',
      countsIfTaken: true, field: 'name', readDigest: readDigest('name', 'amoxicilin'), contextDigest: null }]);
  });

  it('records what was saved where a suggestion was not taken, and the correction as evidence against it (D2)', async () => {
    const db = client();
    await capturing().learnFromReview(db.transaction,
      { ...review(reading('Amoxicilin')), shownSuggestions: displayed('Ampicillin') });
    expect(db.json(AFTER)).toEqual([{ ruleId: '22222222-2222-4222-8222-222222222222', savedValue: 'Amoxicillin',
      countsIfTaken: true, field: 'name', readDigest: readDigest('name', 'amoxicilin'), contextDigest: null }]);
    expect(db.json(OBSERVE)).toEqual([expect.objectContaining({ field: 'name', suggestValue: 'Amoxicillin' })]);
  });

  it('judges only what was displayed: a rule active at save time but not shown is no showing, its field is evidence',
    async () => {
      const rule = { field_class: 'name', read_digest: readDigest('name', 'amoxicilin'), context_digest: null, rule_id: 'r1',
        scope: 'facility', suggest_value: 'Amoxicillin' };
      const db = client((sql) => (sql.includes('reading_suggestions') ? { rows: [rule] } : undefined));
      await capturing().learnFromReview(db.transaction, review(reading('Amoxicilin')));
      expect(db.sqls().some((sql) => sql.includes('reading_suggestions'))).toBe(false);
      expect(db.json(OBSERVE)).toHaveLength(1);
      expect(db.json(AFTER)).toEqual([]);
    });

  /** What a sensitive review does: the database is told, deletes what the document had, and nothing more is asked. */
  const FORGET = [LEARNING_LIMITS_SQL, CHECK];
  const refusing = () => client((sql) => (sql === CHECK ? { rows: [{ may_learn: false }] } : undefined));

  it('teaches nothing when a saved synonym stands for a sensitive list entry (lab ZN stain is AFB)', async () => {
    const labReading = { contract: 'hid-paper-reading-v2', items: [{ id: id(1), kind: 'lab_result', asWritten: 'ZN stian',
      plain: 'x', fields: { test: 'ZN stian' } }] };
    const db = refusing();
    await capturing().learnFromReview(db.transaction, review(labReading, { targetDomain: 'LAB',
      acceptedFields: { observations: [{ itemId: id(1), testName: 'ZN stain' }] } }));
    expect(db.sqls()).toEqual(FORGET);
    expect(db.sent(CHECK)).toEqual([[VALIDATION, false]]);
  });

  it('S1: a document the database finds sensitive never reaches the rules, whatever this service found', async () => {
    const db = refusing();
    await capturing().learnFromReview(db.transaction,
      { ...review(reading('Amoxicilin')), shownSuggestions: displayed('Amoxicillin') });
    expect(db.sent(CHECK)).toEqual([[VALIDATION, true]]);
    expect(db.sqls()).toEqual(FORGET);
  });

  it('S3: whatever value the client says it showed, the same is sent', async () => {
    const sent = async (value: string) => {
      const db = client();
      await capturing().learnFromReview(db.transaction, { ...review(reading('Amoxicilin')), shownSuggestions: displayed(value) });
      return [db.json(OBSERVE), db.json(AFTER)];
    };
    expect(await sent('Truvada')).toEqual(await sent('Amoxicillin'));
    expect((await sent('Truvada'))[1]).toHaveLength(1);
  });

  it('S3: asks the database about a rejection too, records nothing of it, and says when it is sensitive', async () => {
    for (const [args, clean] of [[review(reading('Amoxicilin'), { disposition: 'rejected' }), true],
      [review(reading('Tenofovir'), { disposition: 'rejected' }), false],
      [review(reading('Amoxicilin'), { disposition: 'rejected', acceptedFields: {}, corrections: [],
        reason: 'Belongs to the HIV clinic' }), false],
      [review(undefined, { disposition: 'rejected' }), false]] as const) {
      const db = client();
      await capturing().learnFromReview(db.transaction, args);
      expect(db.sqls()).toEqual([LEARNING_LIMITS_SQL, CHECK]);
      expect(db.sent(CHECK)).toEqual([[VALIDATION, clean]]);
    }
  });

  it('marks an ordinary review with nothing to record as checked, and records nothing', async () => {
    const db = client();
    await capturing().learnFromReview(db.transaction, review(reading('Amoxicilin'),
      { acceptedFields: { medicationText: 'Amoxicillin' }, corrections: [] }));
    expect(db.sqls()).toEqual([LEARNING_LIMITS_SQL, CHECK]);
    expect(db.sent(CHECK)).toEqual([[VALIDATION, true]]);
  });

  it('B1: a strength beside a corrected medicine name is no observation', async () => {
    const db = client();
    await capturing().learnFromReview(db.transaction, review(reading('Atenolol'), { acceptedFields: { medications: [
      { itemId: id(1), medicationText: 'Amoxicillin', strengthText: '250mg', frequencyText: 'bd' }] },
    corrections: ['medicationText', 'strengthText', 'frequencyText'].map((field) => ({ itemId: id(1), field,
      changeReason: 'misread' })) }));
    expect((db.json(OBSERVE) as { field: string }[]).map((sent) => sent.field)).toEqual(['name']);
  });

  it.each([['the paper is out of date', 'clinical_update'], ['no reason was given', undefined],
    ['the reason is unknown', 'typo']])('B2: teaches nothing when %s, and still records the correction', async (_why, changeReason) => {
    const db = client();
    await capturing().learnFromReview(db.transaction, review(reading('Amoxicilin'), { corrections: [{ itemId: id(1),
      field: 'medicationText', newValue: 'Amoxicillin', ...(changeReason ? { changeReason } : {}) }] }));
    expect(db.sqls()).toEqual([LEARNING_LIMITS_SQL, CHECK, 'savepoint ocr_reading_corrections', RECORD,
      'release savepoint ocr_reading_corrections']);
  });

  it('for a sensitive reading or review only tells the database, which deletes what the document had', async () => {
    const linked = { medications: [{ itemId: id(1), medicationText: 'Amoxicillin' }] };
    for (const args of [review(reading('Tenofovir')),
      review(reading('Lamivir'), { acceptedFields: { medications: [{ itemId: id(1), medicationText: 'Lamivudine' }] } }),
      review(reading('Amoxicilin'), { acceptedFields: { medications: [...linked.medications,
        { medicationText: 'Tenofovir' }] } }),
      review(reading('Amoxicilin'), { rejectedFields: [{ value: 'RVS +ve' }] }),
      review(reading('Amoxicilin'), { reason: 'Copied from the ART clinic card' }),
      // A brand only the medicine list knows, and a sensitive review of a reading that could not be loaded.
      review(reading('Amoxicilin'), { corrections: [{ itemId: id(1), field: 'medicationText', newValue: 'Truvada' }] }),
      review(undefined, { acceptedFields: { content: 'HIV clinic' } }),
      // A laboratory line whose test and result say it only together: as read, as saved, and as validated.
      review(labReading('Hb', 'AS')),
      review(labReading('Hb', 'A5'), { targetDomain: 'LAB', acceptedFields: { observations: [{ itemId: id(1), testName: 'Hb',
        valueText: 'AS' }] } }),
      review(labReading('Hb', 'A5'), { validatedPayload: labReading('Hb', 'AS') }),
      // And where a correction's own new value is the only place it is written (0174 keeps that value).
      review(labReading('Hb', 'A5'), { acceptedFields: { retention: 'source-document' }, corrections: [{ itemId: id(1),
        field: 'result', newValue: 'AS', changeReason: 'misread' }] }),
      review(labReading('Hh', 'AS'), { acceptedFields: {}, corrections: [{ itemId: id(1), field: 'test', correctedValue: 'Hb' }] })]) {
      const db = refusing();
      await capturing().learnFromReview(db.transaction, args);
      expect(db.sqls()).toEqual(FORGET);
      expect(db.sent(CHECK)).toEqual([[VALIDATION, false]]);
    }
  });

  it('learns nothing when the stored reading could not be loaded, and says so with a code', async () => {
    const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    for (const payload of [undefined, null, {}]) {
      const db = refusing();
      await capturing().learnFromReview(db.transaction, withCorrections({ payload }));
      expect(db.sqls()).toEqual(FORGET);
      expect(db.sent(CHECK)).toEqual([[VALIDATION, false]]);
    }
    expect(warn.mock.calls[0]).toEqual([JSON.stringify({ event: 'ocr.learning.reading_not_loaded', jobId: 'job-1' })]);
  });

  it('never records a correction of a note', async () => {
    const note = { contract: 'hid-paper-reading-v2', items: [{ id: id(1), kind: 'note', asWritten: 'Fictional note',
      fields: {} }] };
    const db = client();
    await capturing().learnFromReview(db.transaction, withCorrections({ payload: note, targetDomain: 'EHR',
      acceptedFields: { content: 'Fictional note, corrected' },
      corrections: [{ itemId: id(1), kind: 'note', field: 'reading', newValue: 'Fictional note, corrected' }] }));
    expect(db.sqls()).toEqual([LEARNING_LIMITS_SQL, CHECK]);
  });

  it('rolls back to its savepoint and never throws when the database refuses (e.g. no 0172 yet)', async () => {
    const db = client((sql) => {
      if (sql.startsWith('select ocr.record')) throw Object.assign(new Error('function does not exist Amoxicilin'), { code: '42883' });
      return undefined;
    });
    const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    await expect(capturing().learnFromReview(db.transaction, review(reading('Amoxicilin')))).resolves.toBeUndefined();
    expect(db.sqls()).toContain('rollback to savepoint ocr_learning_review');
    expect(db.sqls()).not.toContain('release savepoint ocr_learning_review');
    expect(warn).toHaveBeenCalledWith(JSON.stringify({ event: 'ocr.learning.rules_failed', code: '42883', jobId: 'job-1' }));
    expect(JSON.stringify(warn.mock.calls)).not.toContain('Amoxicilin');
  });

  const rule = { field_class: 'name', read_digest: readDigest('name', 'amoxicilin'), context_digest: null,
    rule_id: 'r1', scope: 'platform', suggest_value: 'Amoxicillin' };

  it('looks suggestions up for a reading, and none for a sensitive one or on failure', async () => {
    const db = client(() => ({ rows: [rule] }));
    const shown = await capturing().suggestionsFor(db.client, 'job-1', FACILITY, reading('Amoxicilin'));
    expect(shown.get(id(1))).toMatchObject({ text: 'Possibly Amoxicillin? Check the paper', scope: 'platform' });
    const [, params] = db.query.mock.calls[1] as unknown as [string, [string]];
    expect(JSON.parse(params[0])).toEqual([
      { field: 'name', readDigest: readDigest('name', 'amoxicilin'), contextDigest: null }]);
    const sensitive = client(() => ({ rows: [rule] }));
    expect((await capturing().suggestionsFor(sensitive.client, 'job-1', FACILITY, reading('Tenofovir'))).size).toBe(0);
    expect(sensitive.query).not.toHaveBeenCalled();
    const failing = client((sql) => { if (sql.includes('reading_suggestions')) throw new Error('boom'); return undefined; });
    expect((await capturing().suggestionsFor(failing.client, 'job-1', FACILITY, reading('Amoxicilin'))).size).toBe(0);
    expect(failing.sqls().at(-1)).toBe('rollback to savepoint ocr_learning_suggestions');
  });

  it('shows no suggestion where a refusal would not be recorded', async () => {
    const listed = () => new OcrLearningService(new OcrCorrectionCapture({ mode: 'test_facilities',
      facilityIds: [FACILITY] }));
    const answering = (sealed: boolean) => client((sql) =>
      (sql === TEST_FACILITY_CHECK ? { rows: [{ test_facility: sealed }] } : { rows: [rule] }));
    for (const [service, facility] of [[new OcrLearningService(), FACILITY], [listed(), OTHER_FACILITY]] as const) {
      const db = answering(true);
      expect((await service.suggestionsFor(db.client, 'job-1', facility, reading('Amoxicilin'))).size).toBe(0);
      expect(db.query).not.toHaveBeenCalled();
    }
    const real = answering(false);
    expect((await listed().suggestionsFor(real.client, 'job-1', FACILITY, reading('Amoxicilin'))).size).toBe(0);
    expect(real.sqls().some((sql) => sql.includes('reading_suggestions'))).toBe(false);
    expect((await listed().suggestionsFor(answering(true).client, 'job-1', FACILITY, reading('Amoxicilin'))).size)
      .toBe(1);
  });

  // OCR_CORRECTION_CAPTURE (owner decision of 2026-12-26): off unless configured.
  const withCorrections = (overrides: Record<string, unknown> = {}) => review(reading('Amoxicilin'), {
    corrections: [{ itemId: id(1), kind: 'medicine', page: 1, field: 'medicationText', oldValue: 'Amoxicilin',
      newValue: 'Amoxicillin', fields: ['name'], changeReason: 'misread' }, { itemId: id(1), kind: 'medicine', page: 1,
      field: 'strengthText', oldValue: '50mg', newValue: '500mg', fields: ['strength'], changeReason: 'misread' }],
    ...overrides });

  it('records nothing by default: neither observations nor reading corrections', async () => {
    const db = client();
    const service = new OcrLearningService();
    expect(service.capturesAt(FACILITY)).toBe(false);
    await service.learnFromReview(db.transaction, withCorrections());
    expect(db.transaction).not.toHaveBeenCalled();
  });

  it('records nothing when the switch is off, even for a facility that would be listed', async () => {
    const db = client();
    const service = new OcrLearningService(new OcrCorrectionCapture({ mode: 'off', facilityIds: [FACILITY] }));
    await service.learnFromReview(db.transaction, withCorrections());
    expect(db.query).not.toHaveBeenCalled();
  });

  const confirming = (testFacility: boolean) => client((sql) =>
    (sql === TEST_FACILITY_CHECK ? { rows: [{ test_facility: testFacility }] } : undefined));

  it('records at the listed test facilities only, once the database confirms each holds fictional records', async () => {
    const service = new OcrLearningService(new OcrCorrectionCapture({ mode: 'test_facilities',
      facilityIds: [FACILITY.toUpperCase()] }));
    const listed = confirming(true);
    await service.learnFromReview(listed.transaction, withCorrections());
    expect(listed.sqls()).toEqual([LEARNING_LIMITS_SQL, 'savepoint ocr_capture_test_facility', TEST_FACILITY_CHECK,
      'release savepoint ocr_capture_test_facility', CHECK, 'savepoint ocr_learning_review', OBSERVE, AFTER,
      'release savepoint ocr_learning_review', 'savepoint ocr_reading_corrections',
      RECORD, 'release savepoint ocr_reading_corrections']);
    const other = client();
    expect(service.capturesAt(OTHER_FACILITY)).toBe(false);
    await service.learnFromReview(other.transaction, withCorrections({ facilityId: OTHER_FACILITY }));
    expect(other.query).not.toHaveBeenCalled();
  });

  it('records nothing at a listed facility the database does not confirm, or when it cannot ask', async () => {
    const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    const service = new OcrLearningService(new OcrCorrectionCapture({ mode: 'test_facilities',
      facilityIds: [FACILITY] }));
    const real = confirming(false);
    await service.learnFromReview(real.transaction, withCorrections());
    expect(real.sqls()).toEqual([LEARNING_LIMITS_SQL, 'savepoint ocr_capture_test_facility', TEST_FACILITY_CHECK,
      'release savepoint ocr_capture_test_facility']);
    const missing = client((sql) => {
      if (sql === TEST_FACILITY_CHECK) throw Object.assign(new Error('Fictional failure'), { code: '42883' });
      return undefined;
    });
    await service.learnFromReview(missing.transaction, withCorrections());
    expect(missing.sqls()).toEqual([LEARNING_LIMITS_SQL, 'savepoint ocr_capture_test_facility', TEST_FACILITY_CHECK,
      'rollback to savepoint ocr_capture_test_facility']);
    expect(warn.mock.calls.map(([line]) => JSON.parse(String(line)))).toEqual([
      { event: 'ocr.correction_capture.not_test_facility', jobId: 'job-1' },
      { event: 'ocr.correction_capture.test_facility_check_failed', code: '42883', jobId: 'job-1' }]);
  });

  it('does not ask the test-facility question when capture is on (the owner\'s written permission)', async () => {
    const db = client();
    await capturing().learnFromReview(db.transaction, withCorrections());
    expect(db.sqls()).not.toContain(TEST_FACILITY_CHECK);
  });

  it('refuses a test-facility switch with no facility and an on switch with no permission reference', () => {
    expect(() => new OcrCorrectionCapture({ mode: 'test_facilities', facilityIds: [] })).toThrow(/facility/);
    expect(() => new OcrCorrectionCapture({ mode: 'on' })).toThrow(/written permission/);
    expect(() => new OcrCorrectionCapture({ mode: 'on', approvalRef: '  ' })).toThrow(/written permission/);
  });

  it('sends the reading corrections command no value: the validation, and which fields are only written another way (D7)', async () => {
    const db = client();
    await capturing().learnFromReview(db.transaction, withCorrections({ targetDomain: 'EHR', acceptedFields: {
      content: 'Fictional note' }, corrections: [{ itemId: id(1), field: 'strengthText', newValue: '50mg',
      changeReason: 'misread' }] }));
    expect(db.sqls()).toEqual([LEARNING_LIMITS_SQL, CHECK, 'savepoint ocr_reading_corrections', RECORD,
      'release savepoint ocr_reading_corrections']);
    expect(db.sent(RECORD)).toEqual([[VALIDATION, '[]']]);
    const respelled = client(); // read as "500 mg", saved as "500mg"
    await capturing().learnFromReview(respelled.transaction, withCorrections());
    expect(respelled.json(RECORD)).toEqual([{ itemId: id(1), field: 'strengthText' }]);
  });

  it('P1: works nothing out for a rejected review, and is done with a hostile one at once', async () => {
    const hostile = `x${','.repeat(200_000)}x`;
    const started = performance.now();
    for (const disposition of ['rejected', 'validated']) {
      const db = client();
      await capturing().learnFromReview(db.transaction, review(reading(hostile), { disposition,
        acceptedFields: { medications: [{ itemId: id(1), medicationText: hostile, strengthText: hostile }] },
        shownSuggestions: displayed(hostile) }));
      expect(db.sent(OBSERVE)).toEqual([]);
      expect(db.sent(CHECK)).toHaveLength(1);
    }
    expect(performance.now() - started).toBeLessThan(5_000);
  });

  it('P5: looks at the payload the reviewer validated too', async () => {
    const db = client();
    await capturing().learnFromReview(db.transaction, withCorrections({ validatedPayload: { note: 'HIV clinic' } }));
    expect(db.sent(CHECK)).toEqual([[VALIDATION, false]]);
  });

  it('P6: a review of thousands of items never holds the process for long', async () => {
    const items = Array.from({ length: 3_000 }, (_, n) => ({ id: id(n), kind: 'medicine', asWritten: `Zentoprilax ${n}`,
      plain: `Zentoprilax ${n}`, fields: { name: `Zentoprilax ${n}`, strength: '5 mg', frequency: 'tds' } }));
    const db = client();
    let last = performance.now();
    let longest = 0;
    const tick = setInterval(() => { const now = performance.now(); longest = Math.max(longest, now - last); last = now; }, 1);
    await capturing().learnFromReview(db.transaction, review({ contract: 'hid-paper-reading-v2', items }, {
      acceptedFields: { medications: items.map((item) => ({ itemId: item.id, medicationText: 'Amoxicillin' })) },
      corrections: items.map((item) => ({ itemId: item.id, field: 'medicationText', changeReason: 'misread' })) }));
    clearInterval(tick);
    expect(db.sent(CHECK)).toHaveLength(1);
    expect(longest).toBeLessThan(500);
  });

  it('a failing reading corrections call rolls back its own savepoint, is logged with a code and never throws',
    async () => {
      const db = client((sql) => {
        if (sql.startsWith('select ocr.record_reading_corrections')) {
          throw Object.assign(new Error('function does not exist 500mg'), { code: '42883' });
        }
        return undefined;
      });
      const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
      await expect(capturing().learnFromReview(db.transaction, withCorrections())).resolves.toBeUndefined();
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
    await capturing().learnFromReview(db.transaction, review(payload, { provenance: { reading: { hardPages: [1] } } }));
    expect(db.json(OBSERVE)).toEqual([{ field: 'name', readDigest: readDigest('name', 'amoxicilin'), contextDigest: null,
      itemId: id(1), suggestValue: 'Amoxicillin', sourceHandwritten: true, readingConfidence: 'check_carefully',
      doseSpecificFlag: true, readBy: 'reread', hardPage: true }]);
  });

  it('S2: a check the database refuses is logged with a code and never throws; the worker\'s sweep finishes it', async () => {
    const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    const db = client((sql) => {
      if (sql === CHECK) throw Object.assign(new Error('canceling statement, Amoxicilin'), { code: '55P03' });
      return undefined;
    });
    await expect(capturing().learnFromReview(db.transaction, withCorrections())).resolves.toBeUndefined();
    expect(db.sqls()).toEqual([LEARNING_LIMITS_SQL, CHECK]);
    expect(warn.mock.calls).toEqual([[JSON.stringify({ event: 'ocr.learning.review_failed', code: '55P03', jobId: 'job-1' })]]);
  });

  it('S5: opens the transaction only when the check is done, and lets other work run first', async () => {
    const order: string[] = [];
    const db = client();
    db.transaction.mockImplementation(async () => { order.push('transaction'); });
    const learning = capturing().learnFromReview(db.transaction, withCorrections());
    setImmediate(() => order.push('another request'));
    await learning;
    expect(order).toEqual(['another request', 'transaction']);
  });

  it('S5: looks at reviews one at a time, and leaves one past the limit to the worker\'s sweep, saying so', async () => {
    const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    const service = capturing();
    let running = 0;
    let most = 0;
    let done = 0;
    const transaction = async () => {
      running += 1;
      most = Math.max(most, running);
      await new Promise((resolve) => { setImmediate(resolve); });
      running -= 1;
      done += 1;
      if (done === 3) throw new Error('Fictional failure');
    };
    for (let n = 0; n < MAX_WAITING_REVIEWS + 2; n += 1) service.afterReview(transaction, withCorrections());
    expect(done).toBe(0); // nobody saving waited
    while (done < MAX_WAITING_REVIEWS) await new Promise((resolve) => { setImmediate(resolve); });
    expect(most).toBe(1);
    expect(warn.mock.calls.filter(([line]) => String(line).includes('too_many_waiting'))).toEqual(
      Array(2).fill([JSON.stringify({ event: 'ocr.learning.review_skipped', code: 'too_many_waiting', jobId: 'job-1' })]));
    for (let turn = 0; turn < 5; turn += 1) await new Promise((resolve) => { setImmediate(resolve); });
    service.afterReview(transaction, withCorrections());
    while (done < MAX_WAITING_REVIEWS + 1) await new Promise((resolve) => { setImmediate(resolve); });
  });

  it('joins no queue while capture is off', () => {
    const db = client();
    new OcrLearningService().afterReview(db.transaction, withCorrections());
    expect(db.transaction).not.toHaveBeenCalled();
  });
});

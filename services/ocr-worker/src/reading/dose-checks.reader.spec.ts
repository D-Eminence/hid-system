/**
 * The dose checks through the reader and the worker's completion, with the existing fakes (no Claude or Textract
 * call). The document is fictional ("Test Patient Adaeze Example", folder TEST-0001) and the medicines and numbers
 * are invented (the fictional table: Fictamol lists 250 mg and 500 mg, at most 777 mg at once, 1111 mg a day and 3
 * times a day); no real medicine's dose appears here.
 */
import type { PageAnswer, PageModelClient } from './claude.client';
import { paperReadingPayloadSchema, readingCountsSchema, type PaperItem } from './contract';
import { loadDoseChecks } from './dose-limits';
import { PaperReadingService, type ReadingConfig } from './reader';
import { buildCompletion, readingProvenanceExtras } from '../worker';
import type { ReadPage, TextReading } from '../types';
import { FICTIONAL_DOSE_LIMITS_PATH, modelItem, modelPage, readPage, SOURCE_SHA } from './test-fixtures';

const FACILITY = '11111111-2222-4333-8444-555555555555';
const config: ReadingConfig = { OCR_AI_MODE: 'claude', OCR_AI_FACILITY_IDS: undefined,
  OCR_AI_FIRST_PASS_MODEL: 'claude-sonnet-5-5', OCR_AI_FIRST_PASS_EFFORT: 'medium',
  OCR_AI_REREAD_MODEL: 'claude-opus-5-5', OCR_AI_REREAD_EFFORT: 'high', OCR_AI_MAX_REREAD_PAGES: 0 };
const usage = { inputTokens: 100, outputTokens: 50, cacheReadInputTokens: 0, cacheCreationInputTokens: 0 };
const signal = () => new AbortController().signal;

/** A fictional prescription page: the identity line and two orders for the invented Fictamol. */
function page(handwritten = false): ReadPage {
  return readPage(1, ['Name: Test Patient Adaeze Example  Folder: TEST-0001',
    ['Fictamol 4g tds', { handwritten }], ['Fictamol 500mg bd', { handwritten }]]);
}
const answer = modelPage([
  modelItem({ kind: 'medicine', asWritten: 'Fictamol 4g tds', lineIds: ['p1-l2'], name: 'Fictamol', strength: '4g',
    frequency: 'tds', status: 'new', plain: 'Fictamol 4g three times a day' }),
  modelItem({ kind: 'medicine', asWritten: 'Fictamol 500mg bd', lineIds: ['p1-l3'], name: 'Fictamol',
    strength: '500mg', frequency: 'bd', status: 'new', plain: 'Fictamol 500mg twice a day' }),
], { identity: { name: 'Test Patient Adaeze Example', dateOfBirth: '', folderNumber: 'TEST-0001', sex: '',
  lineIds: ['p1-l1'] } });
const client = (): PageModelClient => ({ readPage: jest.fn(async (): Promise<PageAnswer> =>
  ({ kind: 'answer', answer, usage, attempts: 1, servedInferenceGeo: 'us' })) });
const text = (pages: readonly ReadPage[]): TextReading => ({ providerModel: 'fake-textract', providerRequestReference: null,
  pageCount: pages.length, pages, provenance: { processingContract: 'hid-textract-v2', adapter: 'test' } });

async function read(service: PaperReadingService, pages: readonly ReadPage[]) {
  const outcome = await service.read({ facilityId: FACILITY, sourceSha256Hex: SOURCE_SHA, pages }, signal());
  return { outcome, completion: buildCompletion(text(pages), outcome, readingProvenanceExtras(outcome.summary, null)) };
}
const fictionalChecks = () => loadDoseChecks({ OCR_DOSE_CHECKS: 'fictional_test',
  OCR_DOSE_LIMITS_PATH: FICTIONAL_DOSE_LIMITS_PATH });
const medicineStrengths = (items: readonly PaperItem[]) =>
  items.map((item) => (item as Extract<PaperItem, { kind: 'medicine' }>).fields.strength);

describe('dose checks through the reader (fictional table)', () => {
  it('flags Fictamol 4 g, a strength the table does not list, and leaves the value as read', async () => {
    const { outcome } = await read(new PaperReadingService(config, client(), fictionalChecks()), [page()]);
    expect(paperReadingPayloadSchema.safeParse(outcome.payload).success).toBe(true);
    const [high, fine] = outcome.payload.items;
    expect(medicineStrengths(outcome.payload.items)).toEqual(['4g', '500mg']);
    expect(high).toMatchObject({ confidence: 'check_carefully', asWritten: 'Fictamol 4g tds',
      fields: { name: 'Fictamol', strength: '4g', frequency: 'tds', status: 'new' } });
    expect(high!.checkReasons).toEqual(expect.arrayContaining(['dose_above_limit', 'daily_dose_above_limit',
      'strength_not_listed']));
    expect(high!.checkReason).toBe('This dose is above the highest single dose on the approved list. Check it against the paper.');
    expect(fine!.checkReasons).not.toEqual(expect.arrayContaining(['strength_not_listed']));
    expect(fine!.checkReasons.filter((code) => code.includes('limit') || code.includes('listed'))).toEqual([]);
    expect(outcome.summary.doseCheckReasons).toEqual({ dose_above_limit: 1, daily_dose_above_limit: 1,
      strength_not_listed: 1 });
  });

  it('on a handwritten line, the dose sentence is said over the handwriting one', async () => {
    const { outcome } = await read(new PaperReadingService(config, client(), fictionalChecks()), [page(true)]);
    const [high] = outcome.payload.items;
    expect(high!.checkReasons).toEqual(expect.arrayContaining(['handwritten', 'dose_above_limit']));
    expect(high!.checkReasons.indexOf('handwritten')).toBeLessThan(high!.checkReasons.indexOf('dose_above_limit'));
    expect(high!.checkReason).toBe('This dose is above the highest single dose on the approved list. Check it against the paper.');
    expect(medicineStrengths(outcome.payload.items)[0]).toBe('4g');
  });

  it('records the table\'s version and status and the counts in provenance, never the table\'s content', async () => {
    const { completion } = await read(new PaperReadingService(config, client(), fictionalChecks()), [page()]);
    const reading = completion.provenance.reading as Record<string, unknown>;
    expect(reading.doseChecks).toEqual({ mode: 'fictional_test', limitsVersion: 'fictional-test-1',
      limitsStatus: 'fictional_test' });
    const counts = readingCountsSchema.parse(reading.counts);
    expect(counts.doseCheckReasons).toEqual({ dose_above_limit: 1, daily_dose_above_limit: 1, strength_not_listed: 1 });
    const stored = JSON.stringify(completion.provenance);
    for (const content of ['Fictamol', 'fictamol', '777', '1111', 'Invented for automated tests']) {
      expect(stored).not.toContain(content);
    }
  });

  it('records the mode, version and status with zero counts where no item was flagged', async () => {
    const quiet = readPage(1, ['Name: Test Patient Adaeze Example  Folder: TEST-0001', 'Fictamol 4g tds',
      'Fictamol 500mg bd']);
    const fineOnly = modelPage([answer.items[1]!], { identity: answer.identity });
    const service = new PaperReadingService(config, { readPage: jest.fn(async () => ({ kind: 'answer' as const,
      answer: fineOnly, usage, attempts: 1, servedInferenceGeo: 'us' })) }, fictionalChecks());
    const { completion } = await read(service, [quiet]);
    const reading = completion.provenance.reading as Record<string, unknown>;
    expect(reading.doseChecks).toMatchObject({ mode: 'fictional_test' });
    expect((reading.counts as Record<string, unknown>).doseCheckReasons).toEqual({});
  });
});

describe('dose checks off (the default): the reading is exactly as before', () => {
  it('reads no table, adds no reason, and gives the same payload, summary and provenance as without the switch', async () => {
    const readFile = jest.fn(() => { throw new Error('must not be read'); });
    const off = loadDoseChecks({ OCR_DOSE_CHECKS: 'off', OCR_DOSE_LIMITS_PATH: FICTIONAL_DOSE_LIMITS_PATH }, readFile);
    expect(off).toBeNull();
    expect(readFile).not.toHaveBeenCalled();
    for (const handwritten of [false, true]) {
      const before = await read(new PaperReadingService(config, client()), [page(handwritten)]);
      const switchedOff = await read(new PaperReadingService(config, client(), off), [page(handwritten)]);
      expect(switchedOff.outcome.payload).toEqual(before.outcome.payload);
      expect(switchedOff.outcome.summary).toEqual(before.outcome.summary);
      expect(switchedOff.completion).toEqual(before.completion);
      const reading = switchedOff.completion.provenance.reading as Record<string, unknown>;
      expect(Object.keys(reading)).not.toContain('doseChecks');
      expect(Object.keys(reading.counts as object)).not.toContain('doseCheckReasons');
      expect(switchedOff.outcome.payload.items.flatMap((item) => item.checkReasons)
        .filter((code) => ['dose_above_limit', 'daily_dose_above_limit', 'frequency_above_limit',
          'strength_not_listed'].includes(code))).toEqual([]);
      expect(medicineStrengths(switchedOff.outcome.payload.items)).toEqual(['4g', '500mg']);
    }
    // Typed lines with checks off: the 4 g order is as clear as before (no dose check without the switch).
    const typed = await read(new PaperReadingService(config, client(), off), [page()]);
    expect(typed.outcome.payload.items[0]!.confidence).toBe('clear');
  });

  it('a reading without items (AI off) is the same with the switch off', async () => {
    const offConfig = { ...config, OCR_AI_MODE: 'off' as const };
    const before = await read(new PaperReadingService(offConfig, null), [page()]);
    const after = await read(new PaperReadingService(offConfig, null, null), [page()]);
    expect(after.completion).toEqual(before.completion);
    expect(after.outcome.summary.doseChecks).toBeNull();
  });
});

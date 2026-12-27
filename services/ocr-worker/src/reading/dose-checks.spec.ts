/**
 * Dose check tests. Every medicine name and number here is INVENTED (the fictional table in
 * fixtures/dose-limits.fictional.json: "Fictamol", "Testazole", "Examplin", "Mockacillin", with numbers such as
 * 777 mg); no real medicine's dose, strength or limit appears in any test.
 */
import { readFileSync } from 'node:fs';
import { DOSE_CHECK_REASONS, paperReadingPayloadSchema, type PaperItem } from './contract';
import { applyDoseChecks, doseCheckReasons, entriesFor, frequenciesOf, optionsOf, strengthsOf, timesPerDayOf }
  from './dose-checks';
import { compileDoseLimits, loadDoseChecks, quantityOf, type DoseChecks } from './dose-limits';
import { checkReasonSentence } from './items';
import { HARD_PAGE_FREQUENCIES } from './prompt';
import { FICTIONAL_DOSE_LIMITS_PATH } from './test-fixtures';

const table = compileDoseLimits(JSON.parse(readFileSync(FICTIONAL_DOSE_LIMITS_PATH, 'utf8')));
const checks: DoseChecks = { mode: 'fictional_test', table };
const box = { left: 0.1, top: 0.1, width: 0.5, height: 0.02 };

function medicine(fields: Partial<Extract<PaperItem, { kind: 'medicine' }>['fields']>,
  item: Partial<PaperItem> = {}): PaperItem {
  return { id: 'it-0123456789abcdef', kind: 'medicine', asWritten: 'Fictamol', plain: 'Fictamol', dateAsWritten: null,
    page: 1, lineIds: ['p1-l1'], box, confidence: 'clear', checkReasons: [], checkReason: null, readBy: 'first_pass',
    prescription: null, fields: { name: 'Fictamol', strength: null, form: null, route: null, frequency: null,
      duration: null, status: 'current', ...fields }, ...item } as PaperItem;
}
const reasons = (fields: Parameters<typeof medicine>[0]) => doseCheckReasons(medicine(fields), table);

describe('dose checks: reading the fields', () => {
  it('splits a field into its own reading and its "(or ...)" options, without crossed-out writing', () => {
    expect(optionsOf('500mg? (or 250mg?)')).toEqual(['500mg?', '250mg?']);
    expect(optionsOf('4g (crossed out: 500mg)')).toEqual(['4g']);
    expect(optionsOf('Fictamol? (fictamol)')).toEqual(['Fictamol?']);
    expect(optionsOf('Fictamol? (fictamol)', true)).toEqual(['Fictamol?', 'fictamol']);
    expect(optionsOf('4g (or')).toEqual([]);
    expect(optionsOf(null)).toEqual([]);
  });

  it('reads plain strengths only, guess marks taken off', () => {
    expect(strengthsOf('4g')).toEqual([quantityOf('4', 'g')]);
    expect(strengthsOf('4 g?')).toEqual([quantityOf('4', 'g')]);
    expect(strengthsOf('1,500 mg')).toEqual([quantityOf('1500', 'mg')]);
    expect(strengthsOf('0.5mg? (or 5mg?)')).toEqual([quantityOf('0.5', 'mg'), quantityOf('5', 'mg')]);
    for (const text of ['2 tabs', '[?] mg', '100/50 mg', '7mg/5ml', 'seven mg', '', null, '[dose?]', '7']) {
      expect(strengthsOf(text)).toEqual([]);
    }
  });

  it('gives times a day only for frequencies with an exact number', () => {
    expect(['od', 'OD', 'nocte', 'mane', 'stat', 'daily'].map(timesPerDayOf)).toEqual([1, 1, 1, 1, 1, 1]);
    expect(['bd', 'b.d.', 'BID', '12hrly', '12 hourly', 'q12h'].map(timesPerDayOf)).toEqual([2, 2, 2, 2, 2, 2]);
    expect(['tds', 't.d.s', 'tid', '8hrly', 'q8h'].map(timesPerDayOf)).toEqual([3, 3, 3, 3, 3]);
    expect(['qds', 'qid', '6hrly', '6-hourly', '4hrly', 'tds?'].map(timesPerDayOf)).toEqual([4, 4, 4, 4, 6, 3]);
    for (const text of ['prn', 'tds prn', '5hrly', '0hrly', 'alternate (sign) days', '[?]', 'weekly', '']) {
      expect(timesPerDayOf(text)).toBeNull();
    }
    expect(['8-hourly', '8 hrly', 'q 8 h', 'q8 h', '12 - hourly'].map(timesPerDayOf)).toEqual([3, 3, 3, 3, 2]);
    // A range or a number that is not whole is never joined into one exact count ("1-2 hourly" is not 12 hourly).
    for (const text of ['1-2 hourly', '2-4 hourly', '2 - 4 hourly', '2-4hrly', 'q2-4h', '4-6 hrly', '1.2 hrly',
      '2\u20134 hourly', '2/4 hourly', 'q 2 4 h', '1 2 hourly', '6-8 hourly']) {
      expect(timesPerDayOf(text)).toBeNull();
    }
    expect(frequenciesOf('2 - 4 hourly')).toEqual([]);
    expect(frequenciesOf('q2-4h')).toEqual([]);
    expect(frequenciesOf('tds (three times a day)')).toEqual([3]);
    expect(frequenciesOf('tds? (or qds?)')).toEqual([3, 4]);
    expect(frequenciesOf('tds prn')).toEqual([]);
    expect(frequenciesOf('PRN')).toEqual([]);
  });

  it('every hard-page frequency code is either an exact number or, for prn, none', () => {
    for (const code of HARD_PAGE_FREQUENCIES) {
      expect(timesPerDayOf(code) === null).toBe(code === 'prn');
    }
  });

  it('matches a name to the table as written, with salts and marks, as a brand\'s generic or as an option', () => {
    const keys = (name: string | null) => entriesFor(name, table).map((entry) => entry.key);
    expect(keys('Fictamol')).toEqual(['fictamol']);
    expect(keys('FICTAMOL tabs')).toEqual(['fictamol']);
    expect(keys('Fictamol?')).toEqual(['fictamol']);
    expect(keys('Brandname? (fictamol)')).toEqual(['fictamol']);
    expect(keys('Testazole? (or Fictamol?)')).toEqual(['testazole', 'fictamol']);
    expect(keys('Fictamo')).toEqual([]);
    expect(keys('Fic… (Fictamol?)')).toEqual([]);
    expect(keys('[drug?]')).toEqual([]);
    expect(keys('Unknownmed')).toEqual([]);
    expect(keys(null)).toEqual([]);
  });
});

describe('dose checks: each check', () => {
  it('strength_not_listed: a strength the table does not list, and none for a listed one', () => {
    expect(reasons({ strength: '500mg' })).toEqual([]);
    expect(reasons({ strength: '250 mg' })).toEqual([]);
    expect(reasons({ strength: '0.5 g' })).toEqual([]);
    expect(reasons({ strength: '300mg' })).toEqual(['strength_not_listed']);
    expect(reasons({ strength: '500mcg' })).toEqual(['strength_not_listed']);
  });

  it('strength_not_listed takes the form into account where both are known', () => {
    const testazole = (strength: string, form: string | null) => reasons({ name: 'Testazole', strength, form });
    expect(testazole('25mcg', 'tablet')).toEqual([]);
    expect(testazole('25mcg', 'Tabs')).toEqual([]);
    expect(testazole('25mcg', 'capsule')).toEqual(['strength_not_listed']);
    expect(testazole('12.5mcg', 'capsule')).toEqual([]);
    expect(testazole('25mcg', null)).toEqual([]);
    expect(testazole('25mcg', 'unclear form words')).toEqual([]);
    expect(testazole('0.0125mg', 'capsule')).toEqual([]);
  });

  it('dose_above_limit: the strength alone above the highest single dose', () => {
    expect(reasons({ strength: '4g' })).toEqual(['dose_above_limit', 'strength_not_listed']);
    expect(reasons({ name: 'Testazole', strength: '60mcg' })).toEqual(['dose_above_limit', 'strength_not_listed']);
    expect(reasons({ name: 'Testazole', strength: '50mcg' })).toEqual(['strength_not_listed']);
  });

  it('daily_dose_above_limit: strength times how often above the daily maximum', () => {
    expect(reasons({ strength: '500mg', frequency: 'bd' })).toEqual([]);
    expect(reasons({ strength: '500mg', frequency: 'tds' })).toEqual(['daily_dose_above_limit']);
    expect(reasons({ strength: '500mg', frequency: '8hrly' })).toEqual(['daily_dose_above_limit']);
    expect(reasons({ strength: '500mg', frequency: 'prn' })).toEqual([]);
    expect(reasons({ strength: '500mg', frequency: 'as directed' })).toEqual([]);
    expect(reasons({ strength: '500mg', frequency: null })).toEqual([]);
    expect(reasons({ name: 'Mockacillin', strength: '5 IU', frequency: 'bd' })).toEqual(['daily_dose_above_limit']);
    expect(reasons({ name: 'Mockacillin', strength: '4 units', frequency: 'bd' })).toEqual([]);
  });

  it('frequency_above_limit: more times a day than the table allows, with or without a strength', () => {
    expect(reasons({ strength: '250mg', frequency: 'qds' })).toEqual(['frequency_above_limit']);
    expect(reasons({ frequency: 'qds' })).toEqual(['frequency_above_limit']);
    expect(reasons({ frequency: 'tds' })).toEqual([]);
    expect(reasons({ name: 'Examplin', strength: '3ml', frequency: 'tds' })).toEqual(['frequency_above_limit']);
    expect(reasons({ frequency: 'qds prn' })).toEqual([]);
    // A range of hours cannot be checked: never a wrong exact count that hides a flag.
    expect(reasons({ name: 'Examplin', strength: '3ml', frequency: '2 hourly' })).toEqual(['frequency_above_limit']);
    expect(reasons({ name: 'Examplin', strength: '3ml', frequency: '2-4 hourly' })).toEqual([]);
    expect(reasons({ strength: '500mg', frequency: '1 hourly' })).toEqual(['daily_dose_above_limit',
      'frequency_above_limit']);
    expect(reasons({ strength: '500mg', frequency: '1-2 hourly' })).toEqual([]);
  });

  it('cannot check units of another kind: nothing is added', () => {
    expect(reasons({ strength: '4ml', frequency: 'bd' })).toEqual([]);
    expect(reasons({ strength: '9 IU' })).toEqual([]);
    expect(reasons({ name: 'Examplin', strength: '3mg' })).toEqual([]);
    expect(reasons({ name: 'Mockacillin', strength: '700 mg', frequency: 'bd' })).toEqual([]);
  });

  it('an unknown medicine, a missing or unreadable strength, or not a medicine: nothing is added', () => {
    expect(reasons({ name: 'Unknownmed', strength: '4g', frequency: 'qds' })).toEqual([]);
    expect(reasons({ name: null, strength: '4g' })).toEqual([]);
    expect(reasons({ strength: null })).toEqual([]);
    expect(reasons({ strength: '[?] mg' })).toEqual([]);
    const note = { ...medicine({}), kind: 'note', fields: { text: 'Fictamol 4g' } } as PaperItem;
    expect(doseCheckReasons(note, table)).toEqual([]);
  });

  it('every option a field shows is checked, and crossed-out writing is not', () => {
    expect(reasons({ strength: '500mg? (or 4g?)' })).toEqual(['dose_above_limit', 'strength_not_listed']);
    expect(reasons({ strength: '500mg (crossed out: 4g)' })).toEqual([]);
    expect(reasons({ name: 'Unknownmed? (or Fictamol?)', strength: '300mg' })).toEqual(['strength_not_listed']);
    expect(reasons({ strength: '250mg', frequency: 'tds? (or qds?)' })).toEqual(['frequency_above_limit']);
  });

  it('a stopped or past medicine, and a value filled from context, are still checked', () => {
    expect(reasons({ strength: '4g', status: 'stopped' })).toEqual(['dose_above_limit', 'strength_not_listed']);
    expect(reasons({ strength: '4g', status: 'past' })).toEqual(['dose_above_limit', 'strength_not_listed']);
    // A hard page marks a field guessed from context with "?" (hard-page.ts markGuess): it is checked like any other.
    expect(reasons({ strength: '4g?', frequency: 'qds?' }))
      .toEqual(['dose_above_limit', 'daily_dose_above_limit', 'frequency_above_limit', 'strength_not_listed']);
  });
});

describe('dose checks: adding reasons to items', () => {
  it('only adds: values, fields and earlier reasons stay, the item is check_carefully', () => {
    const before = medicine({ strength: '4g', frequency: 'tds' });
    const snapshot = JSON.parse(JSON.stringify(before));
    const { items: [after], counts } = applyDoseChecks([before], checks);
    expect(before).toEqual(snapshot);
    expect(after).toMatchObject({ confidence: 'check_carefully', fields: before.fields, asWritten: before.asWritten,
      checkReasons: ['dose_above_limit', 'daily_dose_above_limit', 'strength_not_listed'] });
    expect((after as Extract<PaperItem, { kind: 'medicine' }>).fields.strength).toBe('4g');
    expect(counts).toEqual({ dose_above_limit: 1, daily_dose_above_limit: 1, strength_not_listed: 1 });
  });

  it('keeps an item\'s existing reasons first and adds the dose reason after them', () => {
    const handwritten = medicine({ strength: '300mg' }, { confidence: 'check_carefully', checkReasons: ['handwritten'],
      checkReason: checkReasonSentence(['handwritten']) });
    const [after] = applyDoseChecks([handwritten], checks).items;
    expect(after!.checkReasons).toEqual(['handwritten', 'strength_not_listed']);
    expect(after!.checkReason).toBe('This strength is not on the approved list for this medicine. Check it against the paper.');
  });

  it('returns an item with nothing to add unchanged (the same object)', () => {
    const fine = medicine({ strength: '500mg', frequency: 'bd' });
    const other = medicine({ name: 'Unknownmed', strength: '4g' });
    const { items, counts } = applyDoseChecks([fine, other], checks);
    expect(items[0]).toBe(fine);
    expect(items[1]).toBe(other);
    expect(counts).toEqual({});
  });

  it('counts items per reason in a fixed order, and the payload still meets the contract', () => {
    const items = [medicine({ strength: '300mg' }), medicine({ strength: '4g' }, { id: 'it-0123456789abcdef-2' }),
      medicine({ frequency: 'qds' }, { id: 'it-0123456789abcdef-3' })];
    const { items: checked, counts } = applyDoseChecks(items, checks);
    expect(Object.keys(counts)).toEqual(['dose_above_limit', 'frequency_above_limit', 'strength_not_listed']);
    expect(counts).toEqual({ dose_above_limit: 1, frequency_above_limit: 1, strength_not_listed: 2 });
    const payload = { contract: 'hid-paper-reading-v2', pages: [{ page: 1, flagged: false, flagReasons: [],
      lines: [{ id: 'p1-l1', text: 'Fictamol', box, confidence: 0.99, handwritten: false }] }],
    identity: { nameAsWritten: null, dateOfBirthAsWritten: null, folderNumberAsWritten: null, sexAsWritten: null,
      lineIds: [], box: null }, items: checked, reading: { status: 'read', firstPassModel: null, rereadModel: null,
      rereadPages: [], droppedUngrounded: 0, itemCount: 3, promptVersion: 'p', schemaVersion: 's' } };
    expect(paperReadingPayloadSchema.safeParse(payload).success).toBe(true);
  });
});

describe('dose checks: the sentences', () => {
  const sentence = (codes: string[]) => checkReasonSentence(codes);

  it('each reason has its own plain sentence', () => {
    expect(DOSE_CHECK_REASONS.map((code) => sentence([code]))).toEqual([
      'This dose is above the highest single dose on the approved list. Check it against the paper.',
      'This dose, given this often, is more than the approved daily maximum. Check the dose and how often against the paper.',
      'This is given more times a day than the approved list allows. Check how often against the paper.',
      'This strength is not on the approved list for this medicine. Check it against the paper.',
    ]);
  });

  it('a dose reason is said over the handwriting, picture and other general sentences', () => {
    for (const other of ['handwritten', 'low_ocr_confidence_handwritten', 'read_from_image', 'best_guess_from_picture',
      'field_from_context', 'readings_disagree', 'crossed_out', 'status_not_active', 'reread_failed']) {
      expect(sentence([other, 'strength_not_listed'])).toBe(sentence(['strength_not_listed']));
    }
  });

  it('a dose read differently from the paper is still said first', () => {
    expect(sentence(['dose_above_limit', 'strength_mismatch'])).toBe("A dose on the paper doesn't match what was read.");
  });

  it('the most serious dose reason is said first', () => {
    expect(sentence(['strength_not_listed', 'frequency_above_limit', 'daily_dose_above_limit', 'dose_above_limit']))
      .toBe(sentence(['dose_above_limit']));
    expect(sentence(['strength_not_listed', 'frequency_above_limit', 'daily_dose_above_limit']))
      .toBe(sentence(['daily_dose_above_limit']));
    expect(sentence(['strength_not_listed', 'frequency_above_limit'])).toBe(sentence(['frequency_above_limit']));
  });
});

describe('dose checks: loading the fictional table for tests', () => {
  it('fictional_test mode reads the fixture table', () => {
    expect(loadDoseChecks({ OCR_DOSE_CHECKS: 'fictional_test', OCR_DOSE_LIMITS_PATH: FICTIONAL_DOSE_LIMITS_PATH }))
      .toMatchObject({ mode: 'fictional_test', table: { version: 'fictional-test-1' } });
  });
});

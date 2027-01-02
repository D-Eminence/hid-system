import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import {
  itemReviews, itemSuggestions, linkedFieldPairs, listValue, observationsFor, plainValue, readDigest, readForm, readKey,
  readRoute, showingsFor, suggestionKeys, displayedSuggestions, readingFacts, hasItemCorrections, DOSE_CHECK_REASONS,
  readingWasLoaded, respelledFields, rightSpelling, type FieldPair, type LearningField,
} from './learning';
import { DIAGNOSIS_ENTRIES, ICD11_TITLES } from './lists/diagnosis-list';
import { DRUG_ENTRIES } from './lists/drug-list';
import { itemIsSensitive, SENSITIVE_BRANDS, SENSITIVE_CLASSES_VERSION, SENSITIVE_GENERICS, SENSITIVE_ICD_PREFIXES,
  textIsSensitive, valueIsSensitive } from './sensitive-classes';
import { readingParts, sensitivityOf } from './sensitivity-check';

// Fictional fixtures only: invented ids; real medicine and test names from the lists.
const id = (n: number) => `it-${n.toString(16).padStart(16, '0')}`;
const medicine = (n: number, fields: Record<string, unknown>) => ({ id: id(n), kind: 'medicine', page: 1,
  asWritten: `${fields.name} ${fields.strength ?? ''}`, plain: 'x', fields: { form: null, route: null, ...fields } });
const lab = (n: number, fields: Record<string, unknown>) => ({ id: id(n), kind: 'lab_result', page: 2,
  asWritten: `${fields.test}`, plain: 'x', fields });
const payload = (items: unknown[]) => ({ contract: 'hid-paper-reading-v2', items });
/** The reviewer said of every item that it was misread, and named each field whose text they changed (as the website). */
const CORRECTED: Record<LearningField, string> = { name: 'medicationText', strength: 'strengthText',
  frequency: 'frequencyText', test: 'test', unit: 'result', diagnosis: 'reading' };
const misread = (pairs: readonly FieldPair[]) => itemReviews(pairs.filter(({ read, saved }) => read !== saved)
  .map(({ itemId, field }) => ({ itemId, field: CORRECTED[field], changeReason: 'misread' })));
const observed = (pairs: readonly FieldPair[], facts?: Parameters<typeof observationsFor>[2]) =>
  observationsFor(pairs, misread(pairs), facts);
/** The key of the medicine a strength was read beside: its name, and the dosage form and route it was read with. */
const beside = (name: string, form = '', route = '') => readDigest('name', `${name}|form:${form}|route:${route}`);
const isSensitive = async (...values: unknown[]) => await sensitivityOf(values) === 'sensitive';
const readingMayLearn = async (reading: unknown) => readingWasLoaded(reading)
  && await sensitivityOf(readingParts(reading)) === 'clean';
/** What an observation says about its item when the reading says nothing (0174's columns). */
const unknownFacts = { sourceHandwritten: null, readingConfidence: null, doseSpecificFlag: null, readBy: null,
  hardPage: null };

describe('lists copied from the OCR worker', () => {
  const worker = resolve(__dirname, '../../../../ocr-worker/src/reading');
  it.each(['list-match', 'drug-list', 'brand-names', 'diagnosis-list', 'lab-list'])('%s.ts is a byte-for-byte copy',
    (name) => {
      expect(readFileSync(resolve(__dirname, 'lists', `${name}.ts`), 'utf8'))
        .toBe(readFileSync(resolve(worker, `${name}.ts`), 'utf8'));
    });
});

describe('closed-list values', () => {
  it('takes exact list names in the list spelling, never a respelling', () => {
    expect(listValue('name', 'amoxicillin')).toBe('Amoxicillin');
    expect(listValue('name', 'Tab Paracetamol')).toBe('Paracetamol');
    expect(listValue('name', 'Amoxicilin')).toBeNull();
    expect(listValue('name', 'Fictional Patient Ngozi')).toBeNull();
  });
  it('takes strengths, frequency codes, lab tests and units in their normal form', () => {
    expect(listValue('strength', '500 mg')).toBe('500mg');
    expect(listValue('strength', '.5 mg')).toBe('0.5mg');
    expect(listValue('strength', 'half')).toBeNull();
    expect(listValue('frequency', 'twice daily')).toBe('bd');
    expect(listValue('frequency', 'whenever')).toBeNull();
    expect(listValue('test', 'FBC')).toBe('Full blood count');
    expect(listValue('unit', 'mg / dl')).toBe('mg/dl');
    expect(listValue('unit', 'parsecs')).toBeNull();
    expect(listValue('diagnosis', 'Malaria')).toBeNull();
    expect(listValue('name', undefined)).toBeNull();
  });
});

describe('digests', () => {
  it('is SHA-256 of the prefix, the field and the normalised value', () => {
    expect(readKey('strength', '5 mg')).toBe('5mg');
    expect(readKey('frequency', 'b.d.')).toBe('bd');
    expect(readDigest('name', 'amoxicilin')).toBe(
      createHash('sha256').update('hid.ocr.learning/v1|name|amoxicilin').digest('hex'));
    expect(readDigest('name', 'amoxicilin')).toMatch(/^[0-9a-f]{64}$/);
    expect(readDigest('strength', 'amoxicilin')).not.toBe(readDigest('name', 'amoxicilin'));
  });
});

describe('observations', () => {
  const reading = payload([
    medicine(1, { name: 'Amoxicilin', strength: '500 mg', frequency: 'tds' }),
    medicine(2, { name: 'Paracetamol', strength: '1g', frequency: 'qds' }),
    lab(3, { test: 'FCB', unit: 'g/dl', value: '12' }),
  ]);
  it('sends one per corrected field of a linked item: the digest, and the list value or NULL', () => {
    const pairs = linkedFieldPairs('PHARMACY', { medications: [
      { itemId: id(1), medicationText: 'Amoxicillin', strengthText: '500mg', frequencyText: 'three times daily' },
      { itemId: id(2), medicationText: 'Paracetamol', strengthText: 'one gram', frequencyText: 'qds' },
      { medicationText: 'Typed by the reviewer' },
    ] }, reading);
    const observations = observed(pairs);
    expect(observations).toEqual([
      { field: 'name', readDigest: readDigest('name', 'amoxicilin'), contextDigest: null, itemId: id(1), suggestValue: 'Amoxicillin', ...unknownFacts },
      { field: 'strength', readDigest: readDigest('strength', '1g'),
        contextDigest: beside('paracetamol'), itemId: id(2), suggestValue: null, ...unknownFacts },
    ]);
    expect(JSON.stringify(observations)).not.toMatch(/Amoxicilin|Typed|one gram/);
  });
  it('takes Lab test names and units; EHR and unlinked entries teach nothing', () => {
    const labPairs = linkedFieldPairs('LAB', { observations: [{ itemId: id(3), testName: 'Full blood count',
      unit: 'g/dL' }] }, reading);
    expect(observed(labPairs)).toEqual([
      { field: 'test', readDigest: readDigest('test', 'fcb'), contextDigest: null, itemId: id(3), suggestValue: 'Full blood count', ...unknownFacts }]);
    expect(linkedFieldPairs('EHR', { content: 'Amoxicillin' }, reading)).toEqual([]);
    expect(linkedFieldPairs('PHARMACY', { medicationText: 'Amoxicillin' }, reading)).toEqual([]);
    expect(linkedFieldPairs('PHARMACY', { medications: [{ itemId: id(3), medicationText: 'x' }] }, reading)).toEqual([]);
  });
});

describe('what never becomes evidence', () => {
  const reading = payload([medicine(1, { name: 'Amoxicilin' }), medicine(2, { name: 'Amoxicilin' }),
    medicine(3, { name: 'Lamivir' }), medicine(4, { name: 'Adrenaline' })]);
  const pairsOf = (medications: Record<string, unknown>[]) =>
    linkedFieldPairs('PHARMACY', { medications }, reading).filter((pair) => pair.field === 'name');
  it('a sensitive value saved on a reading that never named it (review skipped)', async () => {
    expect(await isSensitive({ medications: [{ itemId: id(3), medicationText: 'Lamivudine' }] })).toBe(true);
    expect(await isSensitive({ medications: [{ itemId: id(1), medicationText: 'Amoxicillin' }] })).toBe(false);
  });
  it('another spelling of the same list entry (a synonym)', () => {
    expect(observed(pairsOf([{ itemId: id(4), medicationText: 'Epinephrine' }]))).toEqual([]);
  });
  it('two items with one key saved differently are one conflict', () => {
    expect(observed(pairsOf([{ itemId: id(1), medicationText: 'Amoxicillin' },
      { itemId: id(2), medicationText: 'Ampicillin' }]))).toEqual([
      { field: 'name', readDigest: readDigest('name', 'amoxicilin'), contextDigest: null, itemId: id(1), suggestValue: null, ...unknownFacts }]);
    expect(observed(pairsOf([{ itemId: id(1), medicationText: 'Amoxicillin' },
      { itemId: id(2), medicationText: 'amoxicillin' }]))).toEqual([
      { field: 'name', readDigest: readDigest('name', 'amoxicilin'), contextDigest: null, itemId: id(1), suggestValue: 'Amoxicillin', ...unknownFacts }]);
  });
});

describe('a strength, frequency or unit counts with the medicine or test it was read beside', () => {
  const reading = payload([medicine(1, { name: 'Amoxicilin', strength: '50 mg', frequency: 'od' }),
    medicine(2, { name: 'Paracetamol', strength: '50 mg', frequency: 'od' }), medicine(3, { strength: '50 mg' }),
    lab(4, { test: 'FCB', unit: 'g/l' })]);
  it('keeps the same strength of two medicines apart, and gives a name or test no context', () => {
    const observations = observed(linkedFieldPairs('PHARMACY', { medications: [
      { itemId: id(1), medicationText: 'Amoxicilin', strengthText: '500mg', frequencyText: 'od' },
      { itemId: id(2), medicationText: 'Paracetamol', strengthText: '1g', frequencyText: 'bd' }] }, reading));
    expect(observations).toEqual([
      { field: 'strength', readDigest: readDigest('strength', '50mg'), contextDigest: beside('amoxicilin'),
        itemId: id(1), suggestValue: '500mg', ...unknownFacts },
      { field: 'strength', readDigest: readDigest('strength', '50mg'),
        contextDigest: beside('paracetamol'), itemId: id(2), suggestValue: '1g', ...unknownFacts },
      { field: 'frequency', readDigest: readDigest('frequency', 'od'),
        contextDigest: beside('paracetamol'), itemId: id(2), suggestValue: 'bd', ...unknownFacts }]);
    expect(observed(linkedFieldPairs('LAB', { observations: [{ itemId: id(4), testName: 'FCB', unit: 'g/dL' }] },
      reading))).toEqual([{ field: 'unit', readDigest: readDigest('unit', 'g/l'),
      contextDigest: readDigest('test', 'fcb'), itemId: id(4), suggestValue: 'g/dl', ...unknownFacts }]);
  });
  it('sends and looks up nothing for a strength whose medicine was not read', () => {
    expect(observed(linkedFieldPairs('PHARMACY', { medications: [{ itemId: id(3), medicationText: 'Amoxicillin',
      strengthText: '500mg' }] }, reading))).toEqual([]);
    expect(suggestionKeys(reading).filter((key) => key.itemId === id(3))).toEqual([]);
  });
});

describe('a reading that could not be loaded', () => {
  it.each([undefined, null, 'text', {}, { items: 'none' }])('%p neither teaches nor shows anything', (stored) => {
    expect(readingWasLoaded(stored)).toBe(false);
    expect(suggestionKeys(stored)).toEqual([]);
  });
});

describe('what the reading says about each item (0174, content-free)', () => {
  const box = { left: 0.1, top: 0.2, width: 0.5, height: 0.03 };
  const reading = { contract: 'hid-paper-reading-v2',
    pages: [
      { page: 1, lines: [{ id: 'p1-l1', text: 'Fictional line', box, confidence: 0.6, handwritten: true },
        { id: 'p1-l2', text: 'Fictional line', box, confidence: 0.9, handwritten: false }] },
      { page: 2, lines: [{ id: 'p2-l1', text: 'Fictional line', box, confidence: 0.9, handwritten: false }] }],
    items: [
      { ...medicine(1, { name: 'Amoxicilin', strength: '50 mg', frequency: 'tds' }), lineIds: ['p1-l1', 'p1-l2'],
        confidence: 'check_carefully', checkReasons: ['strength_not_as_written', 'low_ocr_confidence_handwritten'],
        readBy: 'reread' },
      { ...medicine(2, { name: 'Amoxicilin', strength: '1g', frequency: 'qds' }), page: 2, lineIds: ['p2-l1'],
        confidence: 'clear', checkReasons: [], readBy: 'first_pass' },
      { ...medicine(3, { name: 'Paracetamol', strength: '1g', frequency: 'qds' }), lineIds: ['p9-l9'],
        confidence: 'check_carefully', checkReasons: ['status_not_written'], readBy: 'first_pass' },
    ] };
  const provenance = { processingContract: 'hid-textract-v2', reading: { hardPages: [1] } };

  it('takes handwriting from the cited lines, confidence, a dose-specific check, who read it and the hard page', () => {
    const facts = readingFacts(reading, provenance);
    expect(facts.get(id(1))).toEqual({ sourceHandwritten: true, readingConfidence: 'check_carefully',
      doseSpecificFlag: true, readBy: 'reread', hardPage: true });
    expect(facts.get(id(2))).toEqual({ sourceHandwritten: false, readingConfidence: 'clear', doseSpecificFlag: false,
      readBy: 'first_pass', hardPage: false });
    // A cited line not on the reading says nothing about handwriting; a check that is not about a dose is no flag.
    expect(facts.get(id(3))).toMatchObject({ sourceHandwritten: null, doseSpecificFlag: false });
  });

  it('says nothing about hard pages without the provenance', () => {
    expect(readingFacts(reading).get(id(1))?.hardPage).toBeNull();
    expect(readingFacts({}).size).toBe(0);
  });

  it('counts the reader\'s strength, dose and frequency checks only, each a code the OCR worker writes', () => {
    expect([...DOSE_CHECK_REASONS].sort()).toEqual(['frequency_mismatch', 'frequency_missing',
      'number_not_in_text_read', 'readings_disagree', 'strength_mismatch', 'strength_missing',
      'strength_not_as_written']);
    const worker = resolve(__dirname, '../../../../ocr-worker/src/reading');
    const source = ['items.ts', 'hard-page.ts'].map((name) => readFileSync(resolve(worker, name), 'utf8')).join('\n');
    for (const code of DOSE_CHECK_REASONS) expect(source).toContain(`'${code}'`);
  });

  it('sends the facts with each observation, and nothing else from the item', () => {
    const pairs = linkedFieldPairs('PHARMACY', { medications: [
      { itemId: id(1), medicationText: 'Amoxicillin' },
      { itemId: id(2), medicationText: 'Amoxicilin', strengthText: '500mg', frequencyText: 'qds' }] }, reading);
    const observations = observed(pairs, readingFacts(reading, provenance));
    expect(observations).toEqual([
      { field: 'name', readDigest: readDigest('name', 'amoxicilin'), contextDigest: null, itemId: id(1),
        suggestValue: 'Amoxicillin', sourceHandwritten: true, readingConfidence: 'check_carefully',
        doseSpecificFlag: true, readBy: 'reread', hardPage: true },
      { field: 'strength', readDigest: readDigest('strength', '1g'), contextDigest: beside('amoxicilin'),
        itemId: id(2), suggestValue: '500mg', sourceHandwritten: false, readingConfidence: 'clear',
        doseSpecificFlag: false, readBy: 'first_pass', hardPage: false }]);
    expect(Object.keys(observations[0]!).sort()).toEqual(['contextDigest', 'doseSpecificFlag', 'field', 'hardPage', 'itemId', 'readBy',
      'readDigest', 'readingConfidence', 'sourceHandwritten', 'suggestValue']);
    expect(JSON.stringify(observations)).not.toMatch(/Fictional|Amoxicilin|p1-l1|0\.1/);
  });

  it('merges two items with one key: a flag when either has it, the more careful code', () => {
    const pairs = linkedFieldPairs('PHARMACY', { medications: [
      { itemId: id(1), medicationText: 'Amoxicillin' }, { itemId: id(2), medicationText: 'Amoxicillin' }] }, reading)
      .filter((pair) => pair.field === 'name');
    expect(observed(pairs, readingFacts(reading, provenance))).toEqual([
      { field: 'name', readDigest: readDigest('name', 'amoxicilin'), contextDigest: null, itemId: id(1), suggestValue: 'Amoxicillin',
        sourceHandwritten: true, readingConfidence: 'check_carefully', doseSpecificFlag: true, readBy: 'reread',
        hardPage: true }]);
  });
});

describe('corrections of a review (0174)', () => {
  it('a sensitive value read or saved in any correction makes the review record nothing', async () => {
    expect(await isSensitive([{ itemId: id(1), field: 'medicationText', oldValue: 'Amoxil', newValue: 'Truvada' }])).toBe(true);
    expect(await isSensitive([{ field: 'reading', originalValue: 'RVS +ve', correctedValue: 'x' }])).toBe(true);
    expect(await isSensitive([{ itemId: id(1), field: 'strengthText', oldValue: '50mg', newValue: '500mg' }])).toBe(false);
    expect(await isSensitive(undefined)).toBe(false);
  });
  it('so does a sensitive word in the fields refused or in the reason', async () => {
    expect(await isSensitive({ medications: [] }, [{ field: 'name', value: 'Truvada' }], 'Checked')).toBe(true);
    expect(await isSensitive({}, [], 'Copied from the ART clinic card')).toBe(true);
    expect(await isSensitive({ medications: [{ medicationText: 'Amoxicillin' }] }, ['x'], 'Checked')).toBe(false);
  });
  it('only a correction naming an item of the reading can be recorded, and never one of a note', () => {
    const reading = payload([medicine(1, { name: 'Amoxicilin' }), lab(2, { test: 'FBC' }),
      { id: id(3), kind: 'note', asWritten: 'Fictional note', fields: {} }]);
    expect(hasItemCorrections([{ itemId: id(1), field: 'reading' }], reading)).toBe(true);
    expect(hasItemCorrections([{ itemId: id(3), field: 'reading' }, { itemId: id(2), field: 'result' }], reading))
      .toBe(true);
    expect(hasItemCorrections([{ itemId: id(3), field: 'reading' }], reading)).toBe(false);
    expect(hasItemCorrections([{ itemId: id(9), field: 'reading' }], reading)).toBe(false);
    expect(hasItemCorrections([{ field: 'reading', originalValue: 'a', correctedValue: 'b' }, 'x'], reading)).toBe(false);
    expect(hasItemCorrections({}, reading)).toBe(false);
    expect(hasItemCorrections([{ itemId: id(1), field: 'reading' }], undefined)).toBe(false);
  });
});

describe('suggestions and showings', () => {
  const reading = payload([medicine(1, { name: 'Amoxicilin', strength: '500 mg', frequency: 'tds' }),
    medicine(2, { name: 'Paracetamol', strength: '1g' })]);
  const keys = suggestionKeys(reading);
  const rules = [
    { field: 'strength' as const, readDigest: readDigest('strength', '500mg'),
      contextDigest: beside('amoxicilin'), ruleId: 'r-strength', scope: 'facility' as const, value: '250mg' },
    { field: 'name' as const, readDigest: readDigest('name', 'amoxicilin'), contextDigest: null, ruleId: 'r-name', scope: 'platform' as const, value: 'Amoxicillin' },
  ];
  it('never shows a sensitive suggestion, whatever a rule holds', () => {
    const sensitive = [{ ...rules[1]!, value: 'Lamivudine' }];
    expect(itemSuggestions(keys, sensitive).size).toBe(0);
  });
  it('shows one suggestion per item, the name first, as a plain sentence', () => {
    const shown = itemSuggestions(keys, rules);
    expect(shown.get(id(1))).toEqual({ field: 'name', value: 'Amoxicillin', ruleId: 'r-name', scope: 'platform',
      text: 'Possibly Amoxicillin? Check the paper' });
    expect(shown.has(id(2))).toBe(false);
  });
  const ruleId = '33333333-3333-4333-8333-333333333333';
  const nameKey = { field: 'name' as const, readDigest: readDigest('name', 'amoxicilin'), contextDigest: null };
  it('says what was saved where a suggestion was displayed; the database knows whether that is the rule\'s value', () => {
    const shown = displayedSuggestions([{ itemId: id(1), ruleId, field: 'name', value: 'Amoxicillin' }], reading);
    const taken = linkedFieldPairs('PHARMACY', { medications: [{ itemId: id(1), medicationText: 'amoxicillin' }] }, reading);
    expect(showingsFor(taken, new Map(), shown)).toEqual([{ ruleId, savedValue: 'Amoxicillin', countsIfTaken: true, ...nameKey }]);
    const notTaken = linkedFieldPairs('PHARMACY', { medications: [{ itemId: id(1), medicationText: 'Ampicillin' }] }, reading);
    expect(showingsFor(notTaken, new Map(), shown)).toEqual([{ ruleId, savedValue: 'Ampicillin', countsIfTaken: true, ...nameKey }]);
    const kept = linkedFieldPairs('PHARMACY', { medications: [{ itemId: id(1), medicationText: 'Amoxicilin' }] }, reading);
    expect(showingsFor(kept, new Map(), shown)).toEqual([{ ruleId, savedValue: null, countsIfTaken: true, ...nameKey }]);
    expect(showingsFor([], new Map(), shown)).toEqual([]);
  });
  it('binds a displayed suggestion to the reading\'s own item key, never one the client names', () => {
    expect(displayedSuggestions([{ itemId: id(1), ruleId: ruleId.toUpperCase(), field: 'name', value: 'Amoxicillin' }],
      reading).get(id(1))).toEqual({ itemId: id(1), ruleId, value: 'Amoxicillin', ...nameKey });
    // An item or field the reading has no key for, or a name the lists know, is dropped.
    expect(displayedSuggestions([{ itemId: id(9), ruleId, field: 'name', value: 'Amoxicillin' },
      { itemId: id(1), ruleId, field: 'diagnosis', value: 'Malaria' },
      { itemId: id(2), ruleId, field: 'name', value: 'Amoxicillin' }], reading).size).toBe(0);
  });
  it('says a suggestion taken where the paper is out of date does not count; one not taken always does', () => {
    const shown = displayedSuggestions([{ itemId: id(1), ruleId, field: 'name', value: 'Amoxicillin' }], reading);
    const outdated = itemReviews([{ itemId: id(1), field: 'medicationText', changeReason: 'clinical_update' }]);
    const saved = (medicationText: string) => linkedFieldPairs('PHARMACY',
      { medications: [{ itemId: id(1), medicationText }] }, reading);
    expect(showingsFor(saved('Amoxicillin'), outdated, shown)).toEqual([
      { ruleId, savedValue: 'Amoxicillin', countsIfTaken: false, ...nameKey }]);
    expect(showingsFor(saved('Ampicillin'), outdated, shown)).toEqual([
      { ruleId, savedValue: 'Ampicillin', countsIfTaken: false, ...nameKey }]);
  });
  it('a synonym that stands for a sensitive list entry makes the review teach nothing (ZN stain is AFB)', async () => {
    const labReading = payload([lab(1, { test: 'Zeil stian' })]);
    const observations = observed(linkedFieldPairs('LAB',
      { observations: [{ itemId: id(1), testName: 'ZN stain' }] }, labReading));
    expect(observations.map((sent) => sent.suggestValue)).toEqual([expect.stringMatching(/afb/i)]);
    expect(await isSensitive(observations.map((sent) => sent.suggestValue))).toBe(true);
  });
});

describe('sensitive classes', () => {
  it.each([
    ['an ARV by name', medicine(1, { name: 'Tenofovir' })],
    ['an ARV regimen as written', medicine(1, { name: 'TDF/3TC/DTG' })],
    ['a TB regimen', medicine(1, { name: 'RHZE' })],
    ['an antipsychotic', medicine(1, { name: 'Haloperidol' })],
    ['hydroxyurea', medicine(1, { name: 'Hydroxyurea' })],
    ['an HIV test', lab(1, { test: 'Retroviral screening' })],
    ['a genotype', lab(1, { test: 'Hb genotype' })],
    ['a TB diagnosis', { id: id(1), kind: 'diagnosis', asWritten: 'PTB', fields: { name: 'PTB' } }],
    ['a mental-health diagnosis', { id: id(1), kind: 'diagnosis', asWritten: 'Schizophrenia', fields: {} }],
    ['sickle cell', { id: id(1), kind: 'diagnosis', asWritten: 'SCD in crisis', fields: {} }],
    ['indinavir', medicine(1, { name: 'Indinavir' })],
    ['pimozide', medicine(1, { name: 'Pimozide' })],
    ['thioacetazone', medicine(1, { name: 'Thioacetazone' })],
  ])('marks %s sensitive, and the whole reading teaches nothing', async (_name, item) => {
    expect(itemIsSensitive(item)).toBe(true);
    expect(await readingMayLearn(payload([medicine(2, { name: 'Paracetamol' }), item]))).toBe(false);
  });
  it('marks a reading sensitive from a page line that never became an item', async () => {
    expect(await readingMayLearn({ ...payload([medicine(1, { name: 'Paracetamol' })]),
      pages: [{ page: 1, lines: [{ id: 'p1-l1', text: 'RVS +ve, seen at the ART clinic' }] }] })).toBe(false);
    expect(valueIsSensitive('Hiv screening test')).toBe(true);
    expect(valueIsSensitive('Haemoglobin genotype')).toBe(true);
    expect(valueIsSensitive('Amoxicillin')).toBe(false);
  });
  it('leaves ordinary items alone', async () => {
    expect(await readingMayLearn(payload([medicine(1, { name: 'Amoxicillin', strength: '500mg' }),
      lab(2, { test: 'FBC' }), { id: id(3), kind: 'diagnosis', asWritten: 'Malaria', fields: {} }]))).toBe(true);
    expect(SENSITIVE_CLASSES_VERSION).toBe('hid.ocr.sensitive/v9');
  });
  it.each(['Atripla', 'Truvada 1 tab daily', 'TRUVADA', 'Kaletra 2 tabs bd', 'Aluvia', 'Descovy', 'Biktarvy',
    'Triumeq', 'Combivir', 'Trizivir', 'Symfi Lo', 'Odefsey', 'Genvoya', 'Stribild', 'Juluca', 'Dovato', 'Duovir-N',
    'Duovir N', 'PrEP', 'on PrEP since March', 'PEP x 28 days', 'post-exposure prophylaxis', 'Rifinah', 'Rifafour',
    'Sirturo', 'Largactil 100mg nocte', 'Haldol', 'Prozac', 'Hydrea', 'Siklos', 'Niprisan', 'Ciklavit'])(
    'marks the brand or word %s sensitive (v2)', async (value) => {
      expect(valueIsSensitive(value)).toBe(true);
      expect(itemIsSensitive(medicine(1, { name: value }))).toBe(true);
      expect(await readingMayLearn({ ...payload([medicine(1, { name: 'Paracetamol' })]),
        pages: [{ page: 1, lines: [{ id: 'p1-l1', text: `Plan: ${value}` }] }] })).toBe(false);
    });
  it('marks every listed brand sensitive, in any case', () => {
    for (const brand of Object.values(SENSITIVE_BRANDS).flat()) {
      expect([brand, brand.toUpperCase()].map(valueIsSensitive)).toEqual([true, true]);
    }
  });
  it.each(['Augmentin', 'Panadol', 'Coartem', 'Flagyl', 'Amoxil', 'Lonart', 'Emzor paracetamol', 'Preparation H',
    'Pepsi', 'Peptic ulcer disease', 'Truvadaxin'])('leaves %s alone (whole words only)', (value) => {
    expect(valueIsSensitive(value)).toBe(false);
  });
  it.each(['PLWHA', 'PLWH on follow-up', 'PMTCT', 'Pulmonary Koch\'s', 'Pulmonary Koch’s', 'Kochs', 'Koch\'s disease',
    'anti-Koch\'s', 'AntiKochs', 'AKT', 'AKT4', 'on AKT-4', 'HbSC', 'Hb SC', 'HbS beta thal', 'HbS β-thalassaemia',
    'Mental illness', 'mentally ill', 'Neuropsychiatric review'])('marks the word %s sensitive (v3)', async (value) => {
    expect(valueIsSensitive(value)).toBe(true);
    expect(await readingMayLearn({ ...payload([medicine(1, { name: 'Paracetamol' })]),
      pages: [{ page: 1, lines: [{ id: 'p1-l1', text: `Plan: ${value}` }] }] })).toBe(false);
  });
  it.each(['Hb 11.2', 'HbA1c', 'Mental status alert', 'Kochia', 'Haktan'])(
    'leaves %s alone (v3 words are whole words)', (value) => {
      expect(valueIsSensitive(value)).toBe(false);
    });
  it.each(['Lamivudin', 'Lamivudinee', 'Lamivduine', 'Tenofovr', 'Tab Nevirapin 200mg bd', 'Nevira pine', 'Haloperidl',
    'Efavirens', 'Truvadda', 'Isoniasid', 'Rifampicn 600mg', 'Risperidon', 'Olanzapin', 'Hydroxyuria', 'EFAVIRENZE'])(
    'S4: finds the misspelt medicine %s, as an item and on a page line', async (value) => {
      expect(await readingMayLearn(payload([medicine(1, { name: value })]))).toBe(false);
      expect(await readingMayLearn({ ...payload([medicine(1, { name: 'Paracetamol' })]),
        pages: [{ page: 1, lines: [{ id: 'p1-l1', text: `2. ${value} (fictional line)` }] }] })).toBe(false);
    });
  it('S4: finds every sensitive medicine of 8 letters or more with any one letter left out or doubled', () => {
    const missed: string[] = [];
    for (const name of Object.values(SENSITIVE_GENERICS).flat().filter((generic) => /^[a-z]{8,}$/.test(generic))) {
      for (let at = 1; at < name.length; at += 1) {
        for (const slip of [name.slice(0, at) + name.slice(at + 1), name.slice(0, at) + name.charAt(at) + name.slice(at)]) {
          if (!valueIsSensitive(`Tab ${slip} od`)) missed.push(slip);
        }
      }
    }
    expect(missed).toEqual([]);
  });
  it.each(['Fluticasone', 'Sulfadoxine/pyrimethamine', 'Moderate pain', 'ability to walk', 'Ambient air', 'storing at home',
    'Amoxicilin', 'Paracetmol', 'Ciprofloxacine', 'Metformine', 'Lisinoprl', 'Atenolo', 'Amlodipin', 'Streptokinase',
    'Metronidazol', 'Ceftriaxon', 'Prednisolon', 'Omeprazol', 'Artemeter', 'Clotrimazol'])(
    'S4: a misspelt or ordinary %s is no sensitive medicine', (value) => {
      expect(valueIsSensitive(value)).toBe(false);
    });
});

// The second database review, 2026-12-28.
describe('what may teach (B1 and B2)', () => {
  const reading = payload([medicine(1, { name: 'Atenolol', strength: '50mg', frequency: 'od' }),
    lab(2, { test: 'Urea', unit: 'mmol' })]);
  const taught = (corrections: unknown, medication: Record<string, unknown>) => observationsFor(linkedFieldPairs(
    'PHARMACY', { medications: [{ itemId: id(1), medicationText: 'Atenolol', strengthText: '50mg', frequencyText: 'od',
      ...medication }] }, reading), itemReviews(corrections)).map((sent) => `${sent.field}:${sent.suggestValue}`);
  const said = (changeReason?: unknown, field = 'strengthText', extra = {}) => [{ itemId: id(1), field,
    ...(changeReason === undefined ? {} : { changeReason }), ...extra }];

  it('B1: a corrected name teaches the name alone; its strength and frequency were read beside the wrong medicine', () => {
    const saved = { medicationText: 'Amoxicillin', strengthText: '500mg', frequencyText: 'tds' };
    expect(taught(said('misread', 'medicationText'), saved)).toEqual(['name:Amoxicillin']);
    // Where only the value saved shows it, nobody said the name was misread: it teaches nothing at all.
    expect(taught(said('misread'), saved)).toEqual([]);
    expect(taught(said('misread', 'strengthText', { fields: ['name', 'strength'] }), { strengthText: '100mg' })).toEqual([]);
    expect(taught(said('misread'), { medicationText: 'atenolol. ', strengthText: '100mg' })).toEqual(['strength:100mg']);
  });
  it('B1: nor a unit read beside the wrong test', () => {
    const units = (testName: string, ...fields: string[]) => observationsFor(linkedFieldPairs('LAB', { observations: [
      { itemId: id(2), testName, unit: 'g/dl' }] }, reading), itemReviews(fields.map((field) => ({ itemId: id(2), field,
      changeReason: 'misread' })))).map((sent) => sent.field);
    expect(units('Creatinine', 'test', 'result')).toEqual(['test']);
    expect(units('Creatinine', 'result')).toEqual([]);
    expect(units('UREA', 'result')).toEqual(['unit']);
  });
  it('B2: only a value the reviewer says was misread teaches', () => {
    expect(taught(said('misread'), { strengthText: '100mg' })).toEqual(['strength:100mg']);
    for (const reason of ['clinical_update', undefined, null, 'typo', '', 7]) {
      expect([reason, taught(said(reason), { strengthText: '100mg' })]).toEqual([reason, []]);
    }
    expect(taught([], { strengthText: '100mg' })).toEqual([]);
    expect(taught(undefined, { strengthText: '100mg' })).toEqual([]);
  });
  it('B2: a reason on the first correction of an item stands for the item, and two different ones teach nothing', () => {
    const both = { strengthText: '100mg', frequencyText: 'bd' };
    expect(taught([...said('misread'), ...said(undefined, 'frequencyText')], both)).toEqual(['strength:100mg', 'frequency:bd']);
    expect(taught([...said('misread'), ...said('clinical_update', 'frequencyText')], both)).toEqual([]);
    expect(taught([...said('clinical_update'), ...said('misread', 'frequencyText')], both)).toEqual([]);
    expect(taught([{ itemId: id(2), field: 'result', changeReason: 'misread' }, ...said()], both)).toEqual([]);
  });
});

describe('values and keys (N1 and N4)', () => {
  /** What a strength of this medicine is known by beside its value. */
  const strengthContext = (fields: Record<string, unknown>) => linkedFieldPairs('PHARMACY',
    { medications: [{ itemId: id(1) }] }, payload([medicine(1, { strength: '50mg', ...fields })]))
    .find((pair) => pair.field === 'strength')!.key?.contextDigest ?? null;
  it('N1: a space between two digits counts, any other does not', () => {
    expect(readKey('strength', '1 1/2 tab')).not.toBe(readKey('strength', '11/2 tab'));
    expect(readKey('strength', '5 mg')).toBe(readKey('strength', '5mg'));
    expect(listValue('strength', '1 5mg')).not.toBe('15mg');
    expect(plainValue(' 5\u00a0MG. ')).toBe('5mg');
    expect(plainValue('1 1/2 Tab')).toBe('1 1/2tab');
    expect(plainValue(undefined)).toBe('');
  });
  it('N1: a value saved as it was read but for its case, spaces or closing stop is no correction', () => {
    const pairs = linkedFieldPairs('PHARMACY', { medications: [{ itemId: id(1), medicationText: 'Amoxicilin.',
      strengthText: '500 MG', frequencyText: 'Tds.' }] },
    payload([medicine(1, { name: 'Amoxicilin', strength: '500mg', frequency: 'tds' })]));
    expect(observed(pairs)).toEqual([]);
  });
  it('N4: a strength of a syrup is no evidence about a tablet, nor about a medicine whose form was not read', () => {
    const forms = [{ name: 'Paracetamol', form: 'tablet' }, { name: 'Paracetamol', form: 'Syr.' }, { name: 'Tab Paracetamol' },
      { name: 'Paracetamol' }, { name: 'Tab Paracetamol', form: 'syrup' }];
    const keys = forms.map((fields) => strengthContext(fields));
    expect(keys[0]).toBe(keys[2]);
    expect(new Set(keys).size).toBe(4);
    expect(readForm({ name: 'Inj Ceftriaxone' })).toBe('injection');
    expect(readForm({ name: 'Zentoprilax', form: 'Fictional form' })).toBe('fictional form');
    expect(readForm({})).toBe('');
  });
  it('N4: the name itself is learned whatever the form', () => {
    const [plain, form] = [{ name: 'Paracetmol' }, { name: 'Paracetmol', form: 'syrup' }]
      .map((fields) => suggestionKeys(payload([medicine(1, fields)]))[0]);
    expect(plain).toEqual(form);
  });
  it('forms and routes: keeps every word but another spelling of one form, and the route', () => {
    const apart = [{ name: 'Morphine', form: 'solution for injection' }, { name: 'Morphine', form: 'oral solution' },
      { name: 'Morphine', form: 'syrup' }, { name: 'Morphine', route: 'IV' }, { name: 'Morphine', route: 'PO' }, { name: 'Morphine' },
      { name: 'Morphine', form: 'SR tablet' }, { name: 'Morphine', form: 'tablet' }, { name: 'Morphine', form: 'vaginal tablet' }];
    expect(new Set(apart.map(strengthContext)).size).toBe(apart.length);
    const same = [[{ name: 'Nifedipine', form: 'Tab. SR' }, { name: 'Nifedipine', form: 'sr tablets' }],
      [{ name: 'Metronidazole', route: 'i.v.' }, { name: 'IV Metronidazole' }],
      [{ name: 'Inj. IV Ceftriaxone' }, { name: 'Ceftriaxone', form: 'injection', route: 'intravenous' }]];
    for (const [one, other] of same) expect(strengthContext(one!)).toBe(strengthContext(other!));
    expect([readRoute({ name: 'Ceftriaxone', route: 'I.M.' }), readRoute({}), readRoute({ name: 'IV' })]).toEqual(['im', '', '']);
  });
  it('a zero after the point is no other amount, and is never suggested', () => {
    expect(listValue('strength', '5.0 mg')).toBe('5mg');
    expect(listValue('strength', '2.50mg')).toBe('2.5mg');
    expect(listValue('strength', '0.05mg')).toBe('0.05mg');
    expect(listValue('strength', '100mg')).toBe('100mg');
    expect(readKey('strength', '10.0mg')).toBe('10mg');
  });
  it('a long run of commas or brackets costs no time (P1)', () => {
    const started = performance.now();
    for (const mark of [',', '(', '.', '-', '0', '?']) {
      const long = `x${mark.repeat(200_000)}x`;
      for (const field of ['name', 'strength', 'frequency', 'test', 'unit'] as const) {
        expect(readKey(field, long)).toBe('');
        expect(listValue(field, long)).toBeNull();
      }
      expect(plainValue(long)).toHaveLength(200_002);
    }
    expect(performance.now() - started).toBeLessThan(2_000);
  });
});

// The dose and privacy reviews of the second round, 2026-12-28.
describe('what the reader could not read is no value (D1)', () => {
  const markers = ['[dose?]', '[drug?]', '[freq?]', '[route?]', '[unreadable]', '[?]', '[sign?]', '(sign)', 'Am…'];
  const accepted = { medications: [{ itemId: id(1), medicationText: 'Amlodipine', strengthText: '10mg', frequencyText: 'bd' }] };
  const corrected = (...fields: string[]) => itemReviews(fields.map((field) => ({ itemId: id(1), field, changeReason: 'misread' })));
  it.each(markers)('%s as a name, a strength or a frequency teaches nothing and is never questioned', (marker) => {
    for (const [field, correction] of [['name', 'medicationText'], ['strength', 'strengthText'],
      ['frequency', 'frequencyText']] as const) {
      const reading = payload([medicine(1, { name: 'Amlodipine', strength: '5mg', frequency: 'od', [field]: marker })]);
      expect(observationsFor(linkedFieldPairs('PHARMACY', accepted, reading), corrected(correction))).toEqual([]);
      expect(suggestionKeys(reading)).toEqual([]);
      expect(displayedSuggestions([{ itemId: id(1), ruleId: 'r', field: 'name', value: 'Amlodipine' }], reading).size).toBe(0);
    }
  });
  it.each(markers)('nor is an amount read beside %s, as a name, a form or a route', (marker) => {
    for (const field of ['name', 'form', 'route']) {
      const reading = payload([medicine(1, { name: 'Zentoprilax', strength: '5mg', [field]: marker })]);
      const pairs = linkedFieldPairs('PHARMACY', { medications: [{ itemId: id(1), medicationText: field === 'name' ? marker
        : 'Zentoprilax', strengthText: '500mg' }] }, reading);
      expect(observationsFor(pairs, corrected('strengthText'))).toEqual([]);
    }
  });
  it.each(markers)('nor a test or a unit read as %s', (marker) => {
    const reading = payload([lab(1, { test: marker, unit: marker }), lab(2, { test: 'Urinalisis', unit: marker })]);
    expect(suggestionKeys(reading).map((key) => key.field)).toEqual(['test']);
  });
  it('a word the reader guessed ("Cefuroxime?") is the word', () => {
    expect(readKey('name', 'Zentoprilax?')).toBe(readKey('name', 'Zentoprilax'));
    expect(readKey('strength', '500mg?')).toBe('500mg');
  });
});

describe('a right reading is not questioned (D3)', () => {
  it('never looks up or shows a strength or a frequency, whatever rule there is', () => {
    const reading = payload([medicine(1, { name: 'Amoxicilin', strength: '5mg', frequency: 'od' })]);
    expect(suggestionKeys(reading).map((key) => key.field)).toEqual(['name']);
    const strength = { field: 'strength' as const, readDigest: readDigest('strength', '5mg'), contextDigest: beside('amoxicilin'),
      ruleId: 'r', scope: 'platform' as const, value: '10mg' };
    expect(itemSuggestions([{ ...strength, itemId: id(1), spelling: '10mg' }], [strength]).size).toBe(0);
    expect(displayedSuggestions([{ itemId: id(1), ruleId: 'r', field: 'strength', value: '10mg' }], reading).size).toBe(0);
  });
  it('nor a name or test the lists have as it was read, guess mark or not', () => {
    expect(suggestionKeys(payload([medicine(1, { name: 'Atenolol' }), medicine(2, { name: 'Tab. Amoxil' }), medicine(3, { name: 'Cefuroxime?' }),
      lab(4, { test: 'FBC', unit: 'g/dL' })]))).toEqual([]);
    expect(suggestionKeys(payload([medicine(1, { name: 'Atenolo' }), lab(4, { test: 'Urinalisis', unit: 'gdl' })]))
      .map((key) => key.field)).toEqual(['name', 'test']);
  });
  const ruleFor = (field: 'name' | 'test', read: string, value: string) => ({ field, readDigest: readDigest(field, readKey(field, read)),
    contextDigest: null, ruleId: 'r', scope: 'platform' as const, value });
  /** What is shown, looked up as the service does, beside one name or test when a rule holds a value for that very reading. */
  const shownFor = (field: 'name' | 'test', read: string, value: string): string | null => {
    const reading = payload([field === 'name' ? medicine(1, { name: read }) : lab(1, { test: read })]);
    return itemSuggestions(suggestionKeys(reading), [ruleFor(field, read, value)]).get(id(1))?.value ?? null;
  };
  it.each([['Ramipril', 'Lisinopril'], ['Hydroxyzine', 'Hydralazine'], ['Adrenalin', 'Epinephrine'], ['Prednisone', 'Prednisolone'],
    ['Esomeprazole', 'Omeprazole'], ['Asprin', 'Acetylsalicylic acid'], ['Lignocain', 'Lidocaine'], ['Nifedipine Retard', 'Nifedipine'],
    ['Lonart DS', 'Lonart'], ['Zentoprilax', 'Amoxicillin'], ['Cefepime', 'Cefixime'], ['Cefipime', 'Cefixime'],
    ['Ferrous fumarate', 'Ferrous sulfate'], ['Amoxicilin', 'Ampicillin'], ['Vitamin D', 'Vitamin e']])(
    'a right name no list has is never answered with another: %s, %s', (read, value) => {
      expect(shownFor('name', read, value)).toBeNull();
      expect(rightSpelling('name', read)).not.toBe(value);
    });
  it.each([['Uric acid', 'Creatinine'], ['PT', 'Prothrombin time and inr'], ['HbA2', 'Hba1c'], ['Troponin', 'Prostate-specific antigen'],
    ['Haematocrt', 'Packed cell volume'], ['FCB', 'Full blood count'], ['Creatine', 'Creatinine'], ['Creatinne', 'Creatinine']])(
    'nor a right test: %s, %s', (read, value) => {
      expect(shownFor('test', read, value)).toBeNull();
      expect(rightSpelling('test', read)).not.toBe(value);
    });
  it.each([['name', 'Amoxicilin', 'Amoxicillin'], ['name', 'Amoxicilin?', 'Amoxicillin'], ['name', 'Tab Atenolo', 'Atenolol'],
    ['name', 'Tab Amoxicilin 500mg', 'Amoxicillin'], ['name', 'Supp Paracetmol 125 mg', 'Paracetamol'], ['name', 'Augmentn 625', 'Augmentin'],
    ['name', 'Cefixim', 'Cefixime'], ['name', 'Ferous sulphate', 'Ferrous sulfate'], ['name', 'Tab Ferrous sulphte 200mg', 'Ferrous sulfate'],
    ['name', 'Magnesium sulphat', 'Magnesium sulfate'],
    ['test', 'Urinalisis', 'Urinalysis'], ['test', 'Lipid profil', 'Lipid profile']] as const)(
    'a misspelling is still answered with its right spelling: %s %s, %s', (field, read, value) => {
      expect(shownFor(field, read, value)).toBe(value);
    });
  it('and a claim that anything was shown beside a name nothing is shown for is no showing of any rule', () => {
    const claim = (read: string, value: string) => displayedSuggestions([{ itemId: id(1), ruleId: 'r', field: 'name', value }],
      payload([medicine(1, { name: read })])).size;
    expect([claim('Ramipril', 'Lisinopril'), claim('Adrenalin', 'Epinephrine'), claim('Amoxicilin', 'Amoxicillin')]).toEqual([0, 0, 1]);
  });
});

describe('only a field a correction names teaches (D9), and never an amount that may be another (D9, D11)', () => {
  const taught = (medicationRead: Record<string, unknown>, medicationSaved: Record<string, unknown>, ...fields: string[]) =>
    observationsFor(linkedFieldPairs('PHARMACY', { medications: [{ itemId: id(1), medicationText: 'Paracetamol', ...medicationSaved }] },
      payload([medicine(1, { name: 'Paracetamol', ...medicationRead })])),
    itemReviews(fields.map((field) => ({ itemId: id(1), field, changeReason: 'misread' })))).map((sent) => `${sent.field}:${sent.suggestValue}`);
  it('a strength that differs though nobody named it teaches nothing', () => {
    const saved = { strengthText: '10mg', frequencyText: 'od' };
    expect(taught({ strength: '5mg', frequency: 'bd' }, saved, 'frequencyText')).toEqual(['frequency:od']);
    expect(taught({ strength: '5mg', frequency: 'bd' }, saved, 'reading')).toEqual([]);
  });
  it('nor a strength saved beside a dose', () => {
    expect(taught({ strength: '1g' }, { strengthText: '500mg', doseText: '1g' }, 'strengthText')).toEqual([]);
    expect(taught({ strength: '1g' }, { strengthText: '500mg', doseText: ' ' }, 'strengthText')).toEqual(['strength:500mg']);
  });
  it('nor an amount per ml where the one read was not, or the other way round', () => {
    expect(taught({ strength: '250mg', form: 'tablet' }, { strengthText: '250mg/5ml' }, 'strengthText')).toEqual([]);
    expect(taught({ strength: '250mg/5ml' }, { strengthText: '500mg' }, 'strengthText')).toEqual([]);
    expect(taught({ strength: '125mg/5ml' }, { strengthText: '250mg/5ml' }, 'strengthText')).toEqual(['strength:250mg/5ml']);
  });
  it('nor the same amount written another way (D10)', () => {
    for (const same of ['5.0mg', '5 milligrams', '5000mcg', '5MG.']) expect([same, taught({ strength: '5mg' }, { strengthText: same }, 'strengthText')]).toEqual([same, []]);
    expect(taught({ strength: '500mg?' }, { strengthText: '500mg' }, 'strengthText')).toEqual([]);
    expect(taught({ strength: '50mg' }, { strengthText: '5.0 mg' }, 'strengthText')).toEqual(['strength:5mg']);
  });
});

describe('the corrected fields that only write the value read another way (D7)', () => {
  const reading = payload([medicine(1, { name: 'Cefuroxime?', strength: '5mg', frequency: 'bd' }),
    lab(2, { test: 'FBC', value: '4.5', unit: 'mmol/l' }), { ...medicine(3, { name: 'Zeta' }), plain: 'Zeta 5 mg' }]);
  const respelled = (accepted: unknown, ...corrections: Record<string, unknown>[]) => respelledFields(corrections, accepted, reading)
    .map((found) => `${found.itemId.at(-1)}:${found.field}`);
  const said = (n: number, field: string, newValue?: string) => ({ itemId: id(n), field, changeReason: 'misread', ...(newValue ? { newValue } : {}) });
  it('names them, and no field that really changed', () => {
    const medications = [{ itemId: id(1), medicationText: 'Cefuroxime', strengthText: '10mg', frequencyText: 'twice daily', doseText: '5 milligrams' }];
    expect(respelled({ medications }, said(1, 'medicationText'), said(1, 'strengthText'), said(1, 'frequencyText'), said(1, 'doseText')))
      .toEqual(['1:medicationText', '1:frequencyText', '1:doseText']);
  });
  it('compares a test, a result with its unit, and a whole reading', () => {
    const observations = [{ itemId: id(2), testName: 'Full blood count', value: '4.50', unit: 'mmol / L' }];
    expect(respelled({ observations }, said(2, 'test'), said(2, 'result'))).toEqual(['2:test', '2:result']);
    expect(respelled({ observations: [{ itemId: id(2), testName: 'FBC', valueText: '45 mmol/L' }] }, said(2, 'result'))).toEqual([]);
    expect(respelled({ items: [{ itemId: id(3), reading: 'zeta 5 MG.' }] }, said(3, 'reading'))).toEqual(['3:reading']);
  });
  it('takes the correction\'s own value where the review accepted none, and nothing it cannot match', () => {
    expect(respelled({}, said(1, 'frequencyText', 'b.d.'), said(1, 'strengthText', '50mg'))).toEqual(['1:frequencyText']);
    expect(respelled({}, said(9, 'frequencyText', 'bd'), said(1, 'title', 'bd'), said(1, 'frequencyText'))).toEqual([]);
    expect(respelledFields('x', {}, reading)).toEqual([]);
  });
});

describe('the sensitive list v6 (P4)', () => {
  const inLine = (text: string) => readingMayLearn({ ...payload([medicine(1, { name: 'Paracetamol' })]),
    pages: [{ page: 1, lines: [{ id: 'p1-l1', text }] }] });
  it.each(['Dx Preeclampsia, BP 160/110', 'Dx: Postpartum haemorrhage', 'Primip, GA 32 weeks, FHR 140, booked for C/S',
    'Known SS pt, Hgb AS mother', 'Pregnacy 3/12', 'Hx of alcohol intake, drank sniper', 'Known Tubeculosis', 'Depresion x 2/12',
    'Heptitis B', 'Clamydia swab', 'Syphlis screen', 'uses canabis', 'Sucide attempt', 'took poison last night',
    'beaten by husband', 'Sickel cell'])('finds "%s"', async (line) => { expect(await inLine(line)).toBe(false); });
  it.each(['Wound swab C/S', 'Clean with alcohol swab', 'Facial expression normal', 'Food poisoning', 'GA done', 'Hb 10.2, PCV 31%'])(
    'leaves "%s" alone', async (line) => { expect(await inLine(line)).toBe(true); });
  it('finds every name the reading lists have of these classes inside a line, by the words alone', () => {
    const codes = new Map(ICD11_TITLES);
    const prefixes = Object.values(SENSITIVE_ICD_PREFIXES).flat();
    const generics = Object.values(SENSITIVE_GENERICS).flat();
    const names = [...DIAGNOSIS_ENTRIES.filter(({ target }) => prefixes.some((prefix) => codes.get(target)?.startsWith(prefix))),
      ...DRUG_ENTRIES.filter(({ value }) => generics.some((name) => value.generic.toLowerCase().includes(name)))].map(({ key }) => key);
    expect(names.length).toBeGreaterThan(100);
    expect(names.filter((name) => !textIsSensitive(`Plan: ${name}, review`))).toEqual([]);
  });
});

describe('the sensitive list v9: cancer, genetic and family illness, epilepsy, erectile dysfunction', () => {
  const inLine = (text: string) => readingMayLearn({ ...payload([medicine(1, { name: 'Paracetamol' })]),
    pages: [{ page: 1, lines: [{ id: 'p1-l1', text }] }] });
  it.each(['Ca L breast, for chemo', 'PSA 14 ng/ml', 'Biopsy taken', 'Tab Nolvadex 20mg od', 'Known epileptic on Phenytoin 100mg',
    'had 3 fits today', 'febrile convulsion', 'c/o ED x 2/12', 'Sildenafil 50mg prn', "Down's syndrome", 'G6PD deficient',
    'father died of stroke'])('finds "%s"', async (line) => { expect(await inLine(line)).toBe(false); });
  it('finds their medicines as an item, by generic name and by brand', async () => {
    for (const name of ['Tamoxifen', 'Cyclophosphamide', 'Methotrexate', 'Casodex', 'Phenobarbitone', 'Levetiracetam', 'Epanutin',
      'Tadalafil', 'Viagra']) {
      expect([name, await readingMayLearn(payload([medicine(1, { name })]))]).toEqual([name, false]);
    }
  });
  it.each(['Metotrexate 10mg', 'Phenytion 100mg', 'Phenobabital', 'Tamoxifn', 'Sidenafil 50mg', 'Topirmate', 'Epilesy', 'Convulsoin',
    'Seizrue', 'Carcinma', 'Lymphma', 'Leukemai', 'Erectil dysfunction', 'Hereditry', 'Breats cancer', 'Viagara 100mg'])(
    'finds the slip of the pen "%s"', async (line) => { expect(await inLine(line)).toBe(false); });
  it('any line of family history counts, an empty one and a printed heading too', async () => {
    for (const line of ['FHx: DM, HTN', 'FHx nil', 'Family History', 'F&SHx: trader, married', 'No family history of DM']) {
      expect([line, await inLine(line)]).toEqual([line, false]);
    }
  });
  it.each(['generic brand given', 'familiar with inhaler', 'Ejection fraction 55%', 'Malignant hypertension', 'TB 14 umol/L, DB 4',
    'Ca 2.3 mmol/L', 'Medically fit', 'Seen in ED last night', 'Mother says fever since Monday', 'Accompanied by family member',
    'Gabapentin 300mg nocte', 'Finasteride 5mg daily', 'Cerebral palsy', 'knee jerk normal'])(
    'leaves "%s" alone', async (line) => { expect(await inLine(line)).toBe(true); });
  it('a prescription, a request form and a result of every day still teach', async () => {
    expect(await readingMayLearn({ ...payload([medicine(1, { name: 'Artemether-lumefantrine', strength: '80/480mg', frequency: 'bd' }),
      medicine(2, { name: 'Amlodipine', strength: '5mg', frequency: 'od' }), medicine(3, { name: 'Metformin', strength: '500mg' }),
      medicine(4, { name: 'Lisinopril', strength: '10mg' }), lab(5, { test: 'FBC' }), lab(6, { test: 'E/U/Cr' }),
      lab(7, { test: 'Malaria parasite' })]), pages: [{ page: 1, lines: [{ id: 'p1-l1', text: 'Fictional General Hospital, GOPD' },
      { id: 'p1-l2', text: 'Clinical details: fever and cough x 3/7, BP 150/90. Plan: FBC, MP, E/U/Cr, review in 1/52' }] }] })).toBe(true);
  });
});

describe('a review too large to look at teaches nothing (P6)', () => {
  it('takes no pair of more than 200 entries, and stops looking a large reading up', () => {
    const many = Array.from({ length: 3_000 }, (_, n) => medicine(n, { name: `Zentoprilax ${n}` }));
    const medications = many.map((item) => ({ itemId: item.id, medicationText: 'Amoxicillin' }));
    expect(linkedFieldPairs('PHARMACY', { medications }, payload(many))).toEqual([]);
    expect(linkedFieldPairs('PHARMACY', { medications: medications.slice(0, 200) }, payload(many))).toHaveLength(600);
    const started = performance.now();
    expect(suggestionKeys(payload(many))).toEqual([]);
    expect(suggestionKeys(payload(many.map((item, n) => medicine(n, { ...item.fields, name: `Amoxicilin ${n}` }))))).toHaveLength(500);
    expect(performance.now() - started).toBeLessThan(1_000);
  });
});

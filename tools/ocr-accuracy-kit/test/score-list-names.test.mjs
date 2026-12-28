// List names the worker puts on an item (lib/list-names.mjs): not counted as unsupported when the item is marked for
// checking, and counted in every other case. The worker's own lists are used, so services/ocr-worker must be built.
// Fictional text only; each case gives the name and the shown text as the worker builds them.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import path from 'node:path';
import { test } from 'node:test';
import { DEFAULT_WORKER_DIR } from '../lib/kit.mjs';
import { loadListNames, wordsBehindListName } from '../lib/list-names.mjs';
import { renderMarkdown, scoreDocument, scoreRun } from '../score.mjs';

const LINES = ['DEMO HOSPITAL', 'Working diagnosis: HTN', 'Hb: 9.3 g/dL', 'Tab Ferrous sulphate 200mg tds', 'Tab Flagyl 400mg ON',
  'Dx: Hypertension', 'Dx: UTI', 'Inj Adrenaline 1mg stat'];
const boxAt = (line) => ({ left: 0.1, top: 0.05 * line, width: 0.5, height: 0.02 });
const medicine = (name, strength, frequency, form = 'Tab') => ({ name, strength, form, route: null, frequency, duration: null, status: 'new' });
const KEY_FIELDS = [[2, 'diagnosis', 'Working diagnosis: HTN', { name: 'HTN', status: 'suspected' }],
  [3, 'lab_result', 'Hb: 9.3 g/dL', { test: 'Hb', value: '9.3', unit: 'g/dL', referenceRange: null, flag: null }],
  [4, 'medicine', 'Tab Ferrous sulphate 200mg tds', medicine('Ferrous sulphate', '200mg', 'tds')],
  [5, 'medicine', 'Tab Flagyl 400mg ON', medicine('Flagyl', '400mg', 'ON')],
  [6, 'diagnosis', 'Hypertension', { name: 'Hypertension', status: 'confirmed' }],
  [7, 'diagnosis', 'UTI', { name: 'UTI', status: 'confirmed' }],
  [8, 'medicine', 'Inj Adrenaline 1mg stat', medicine('Adrenaline', '1mg', 'stat', 'Inj')]];
const KEY = { docId: 'N001', file: 'N001.png', pages: 1, documentKind: 'outpatient_card', difficulty: 'handwritten', traps: [],
  fictional: true, identity: null,
  text: [{ page: 1, lines: LINES.map((text, index) => ({ n: index + 1, text, handwritten: true, box: boxAt(index + 1) })) }],
  items: KEY_FIELDS.map(([line, kind, asWritten, fields], index) => ({ id: `N001-i${index + 1}`, kind, asWritten, page: 1,
    lines: [line], prescription: null, trap: null, fields })) };

let counter = 0;
const PICTURE = ['read_from_image', 'best_guess_from_picture'];
/** The key item on that line with another name, as the worker shows it (`plain`), marked for checking unless said otherwise. */
function read(line, name, plain, { flagged = true, reasons = PICTURE, fields = {}, asWritten } = {}) {
  const [, kind, written, keyFields] = KEY_FIELDS.find(([at]) => at === line);
  counter += 1;
  return { id: `it-${counter.toString(16).padStart(16, '0')}`, kind, asWritten: asWritten ?? written, plain, dateAsWritten: null, page: 1,
    lineIds: [`p1-l${line}`], box: boxAt(line), confidence: flagged ? 'check_carefully' : 'clear', checkReasons: reasons,
    checkReason: null, readBy: 'reread', prescription: null,
    fields: { ...keyFields, [kind === 'lab_result' ? 'test' : 'name']: name, ...fields } };
}
const payload = (items) => ({ contract: 'hid-paper-reading-v2', identity: {},
  pages: [{ page: 1, flagged: true, flagReasons: ['handwriting'], lines: LINES.map((text, index) => ({ id: `p1-l${index + 1}`, text,
    box: boxAt(index + 1), confidence: 0.9, handwritten: true })) }], items, reading: { status: 'read' } });
const score = (...items) => scoreDocument(KEY, payload(items)).unsupported;
const HTN = [2, 'HTN? (Hypertensive diseases)', 'Working diagnosis: HTN? (Hypertensive diseases)'];
const LISTED = [HTN, [3, 'Hb? (haemoglobin)', 'Hb? (haemoglobin) 9.3 g/dL'],
  [4, 'Ferrous sulfate', 'Tab Ferrous sulphate 200mg tds (three times a day)'],
  [4, 'Ferrous sulfate?', 'Tab Ferrous? sulphate? 200mg tds'],
  [5, 'Flagyl (metronidazole)', 'Tab Flagyl (metronidazole) 400mg ON'], [5, 'Flagyl? (metronidazole)', 'Tab Flagyl? (metronidazole) 400mg ON'],
  [6, 'Hypertension? (Hypertensive diseases)', 'Hypertension? (Hypertensive diseases)'],
  [8, 'Epinephrine', 'Inj Adrenaline 1mg stat']];
/** Every one is an item with a name that is not on the paper. */
function counted(cases) {
  for (const [line, name, plain, options] of cases) {
    const result = score(read(line, name, plain, options));
    assert.deepEqual([result.unsupported, result.listNameIds.length], [1, 0], `${name} / ${plain}`);
  }
}

test('a list name on an item marked for checking is not counted, and is reported on its own', () => {
  for (const [line, name, plain] of LISTED) {
    const item = read(line, name, plain);
    const result = score(item);
    assert.deepEqual([result.unsupported, result.unsupportedVsOcr, result.listNameIds], [0, 0, [item.id]], name);
  }
  const report = scoreRun([KEY], new Map([['N001', payload(LISTED.slice(0, 3).map((args) => read(...args)))]]));
  assert.deepEqual(report.launchMetrics.listNamesNotCounted, { count: 3, produced: 3, byKind: { diagnosis: 1, lab_result: 1, medicine: 1 } });
  assert.equal(report.scores.all.unsupportedItems.count, 0);
  assert.equal(report.perDocument[0].listNamesNotCounted.length, 3);
  assert.match(renderMarkdown(report), /List names not counted as unsupported: 3 of 3 items\..*the unsupported items would be 3\./);
});

test('the same list names on an item that is not marked for checking are counted', () => {
  counted(LISTED.map(([line, name, plain]) => [line, name, plain, { flagged: false }]));
});

test('a name in brackets that the reader itself wrote is counted, on the list or not', () => {
  counted([
    [2, 'HTN? (Examplosis)', 'Working diagnosis: HTN HTN? (Examplosis)'],
    [2, 'HTN (chronic)', 'Working diagnosis: HTN'],
    [2, 'HTN? (chronic)', 'Working diagnosis: HTN? (chronic)'],
    // The list's own words, but written by the reader: the worker shows them after the line, or not at all.
    [2, 'HTN? (Hypertensive diseases)', 'Working diagnosis: HTN HTN? (Hypertensive diseases)'],
    [2, 'HTN (Hypertensive diseases)', 'Working diagnosis: HTN'],
    [2, 'Hypertensive diseases', 'Working diagnosis: HTN'],
    [5, 'Flagyl? (metronidazole)', 'Tab Flagyl 400mg ON Flagyl? (metronidazole)'],
    // Not built from the picture: the worker uses no list there, so the name and the shown text are the reader's.
    [2, 'HTN? (Hypertensive diseases)', 'Working diagnosis: HTN? (Hypertensive diseases)', { reasons: ['ai_unsure'] }],
    [4, 'Ferrous sulfate', 'Tab Ferrous sulphate 200mg tds', { reasons: ['ai_unsure'] }],
  ]);
});

test('a list name for another condition, test or medicine than the paper says is counted', () => {
  counted([
    [2, 'HTN? (Diabetes mellitus)', 'Working diagnosis: HTN? (Diabetes mellitus)'],
    [2, 'DM? (Diabetes mellitus)', 'Working diagnosis: DM? (Diabetes mellitus)', { asWritten: 'Working diagnosis: HTN' }],
    [3, 'PCV? (packed cell volume)', 'PCV? (packed cell volume) 9.3 g/dL'],
    [3, 'Hb? (packed cell volume)', 'Hb? (packed cell volume) 9.3 g/dL'],
    [4, 'Folic acid', 'Tab Ferrous sulphate 200mg tds'],
    [5, 'Flagyl? (tinidazole)', 'Tab Flagyl? (tinidazole) 400mg ON'],
    [5, 'Metronidazole', 'Tab Flagyl 400mg ON'],
    [8, 'Atropine', 'Inj Adrenaline 1mg stat'],
    // A listed name for words one letter from the paper's, which there mean another condition.
    [7, 'URTI? (Acute upper respiratory infection, site unspecified)', 'URTI? (Acute upper respiratory infection, site unspecified)',
      { asWritten: 'URTI' }],
    // Another reading of the word, even a listed one, is not a list name.
    [2, 'HTN? (or DM?)', 'Working diagnosis: HTN? (or DM?)'],
  ]);
});

const FIELD = { medicine: 'name', diagnosis: 'name', lab_result: 'test' };
/** Whether a list name is left out of the count: the paper's lines, the item's own words, its name and its shown text. */
const leftOut = (kind, paper, asWritten, name, plain) => wordsBehindListName({ kind, asWritten, plain, fields: { [FIELD[kind]]: name },
  checkReasons: PICTURE }, [paper].flat()) !== null;

test('a list name for a part of the name on the paper is counted', () => {
  const HTN_NAME = 'hypertension? (Hypertensive diseases)';
  const DIABETES = 'Diabetes? (Diabetes mellitus)';
  const HB = 'Hb? (haemoglobin)';
  for (const [kind, paper, asWritten, name, plain] of [
    ['diagnosis', 'Dx: Threatened miscarriage', 'Threatened miscarriage', 'miscarriage? (Spontaneous abortion)',
      'Threatened miscarriage? (Spontaneous abortion)'],
    ['diagnosis', 'Dx: Threatened miscarriage', 'miscarriage', 'miscarriage? (Spontaneous abortion)', 'miscarriage? (Spontaneous abortion)'],
    ['diagnosis', 'Dx: Diabetes insipidus', 'Dx: Diabetes insipidus', DIABETES, 'Dx: Diabetes? (Diabetes mellitus) insipidus'],
    ['diagnosis', 'Dx: Diabetes insipidus', 'Dx: Diabetes', DIABETES, 'Dx: Diabetes? (Diabetes mellitus)'],
    ['diagnosis', 'Dx: Diabetes, insipidus', 'Diabetes', DIABETES, DIABETES],
    ['diagnosis', 'Dx: Diabetes (insipidus)', 'Diabetes', DIABETES, DIABETES],
    ['diagnosis', ['Dx: Diabetes', 'insipidus'], 'Dx: Diabetes', DIABETES, 'Dx: Diabetes? (Diabetes mellitus)'],
    ['diagnosis', ['Dx: Diabetes', 'Insipidus'], 'Dx: Diabetes', DIABETES, 'Dx: Diabetes? (Diabetes mellitus)'],
    ['diagnosis', ['Dx: Diabetes', '(insipidus)'], 'Dx: Diabetes', DIABETES, 'Dx: Diabetes? (Diabetes mellitus)'],
    ['diagnosis', ['Dx: Diabetes', '- insipidus'], 'Dx: Diabetes', DIABETES, 'Dx: Diabetes? (Diabetes mellitus)'],
    ['diagnosis', ['Dx: Diabetes', 'Insipidus.'], 'Dx: Diabetes', DIABETES, 'Dx: Diabetes? (Diabetes mellitus)'],
    ['diagnosis', ['Dx: Diabetes', 'Insipidus, central'], 'Dx: Diabetes', DIABETES, 'Dx: Diabetes? (Diabetes mellitus)'],
    ['diagnosis', ['Dx: Diabetes', 'type 2, on diet'], 'Dx: Diabetes', DIABETES, 'Dx: Diabetes? (Diabetes mellitus)'],
    ['diagnosis', 'Gestational hypertension', 'hypertension', HTN_NAME, HTN_NAME],
    ['diagnosis', ['Dx: Gestational', 'hypertension'], 'hypertension', HTN_NAME, HTN_NAME],
    // The same words twice on the page, once in a longer name: which one was read is not certain.
    ['diagnosis', ['Dx: hypertension', 'PMH: Gestational hypertension'], 'hypertension', HTN_NAME, HTN_NAME],
    ['lab_result', 'Hb genotype: AS', 'Hb genotype: AS', HB, 'Hb? (haemoglobin) genotype: AS'],
    ['lab_result', 'Hb genotype: AS', 'Hb: AS', HB, 'Hb? (haemoglobin) AS'],
    ['lab_result', 'Hb: genotype AS', 'Hb: genotype AS', HB, 'Hb? (haemoglobin) genotype AS'],
    ['lab_result', 'Hb electrophoresis: AS', 'Hb electrophoresis: AS', HB, 'Hb? (haemoglobin) electrophoresis: AS'],
    ['lab_result', 'Stool M/C/S: nil', 'Stool M/C/S: nil', 'M/C/S? (microscopy, culture and sensitivity)',
      'Stool M/C/S? (microscopy, culture and sensitivity) nil'],
    ['lab_result', ['STOOL', 'M/C/S: nil'], 'M/C/S: nil', 'M/C/S? (microscopy, culture and sensitivity)',
      'M/C/S? (microscopy, culture and sensitivity) nil'],
    ['medicine', 'Tab Panadol Extra 500mg tds', 'Tab Panadol Extra 500mg tds', 'Panadol (paracetamol)',
      'Tab Panadol (paracetamol) Extra 500mg tds'],
    ['medicine', 'Tab Panadol 500mg Extra tds', 'Tab Panadol 500mg tds', 'Panadol (paracetamol)', 'Tab Panadol (paracetamol) 500mg tds'],
    ['medicine', 'Tab Panadol 500mg + 65mg tds', 'Tab Panadol 500mg tds', 'Panadol (paracetamol)', 'Tab Panadol (paracetamol) 500mg tds'],
  ]) assert.equal(leftOut(kind, paper, asWritten, name, plain), false, `${[paper].flat().join(' / ')} read as ${name}`);
  // The same names where they are all that the paper says.
  assert.ok(leftOut('diagnosis', 'Dx: Threatened miscarriage', 'Threatened miscarriage', 'Threatened miscarriage? (Threatened abortion)',
    'Threatened miscarriage? (Threatened abortion)'));
  assert.ok(leftOut('diagnosis', ['Dx: Diabetes', 'Rx'], 'Dx: Diabetes', DIABETES, 'Dx: Diabetes? (Diabetes mellitus)'));
  assert.ok(leftOut('lab_result', ['HAEMATOLOGY', 'Hb: 9.3 g/dL (12.0-16.0) L'], 'Hb: 9.3 g/dL', HB, 'Hb? (haemoglobin) 9.3 g/dL'));
  assert.ok(leftOut('medicine', '2. Tab Panadol 500mg po tds x5/7', 'Tab Panadol 500mg po tds', 'Panadol (paracetamol)',
    'Tab Panadol (paracetamol) 500mg po tds'));
});

test('every listed name: left out where it is the whole name, counted where the paper has more words or a longer listed name', () => {
  const require = createRequire(import.meta.url);
  const list = (file) => require(path.join(DEFAULT_WORKER_DIR, 'dist', 'reading', file));
  const kinds = { medicine: [list('drug-list.js').DRUG_ENTRIES, (text) => `Tab ${text} 5mg od`],
    diagnosis: [list('diagnosis-list.js').DIAGNOSIS_ENTRIES, (text) => `Dx: ${text}`],
    lab_result: [list('lab-list.js').LAB_ENTRIES, (text) => `${text}: 5 g/dL`] };
  for (const [kind, [entries, line]] of Object.entries(kinds)) {
    const match = loadListNames()[kind];
    const keys = [...new Set(entries.map((entry) => entry.key))];
    let parts = 0;
    for (const key of keys) {
      const { shown, target } = match(key);
      if (shown !== key) {
        assert.ok(leftOut(kind, line(key), line(key), shown, line(shown)), `${kind} ${key}`);
        for (const longer of [`Example ${key}`, `${key} example`]) {
          assert.equal(leftOut(kind, line(longer), line(key), shown, line(shown)), false, `${kind} ${longer}`);
          assert.equal(leftOut(kind, line(longer), line(longer), shown, line(longer.replace(key, shown))), false, `${kind} ${longer}`);
        }
      }
      const words = key.split(' ');
      for (let start = 0; start < words.length; start += 1) for (let end = start + 1; end <= words.length; end += 1) {
        const part = words.slice(start, end).join(' ');
        const found = match(part);
        if (!found || found.target === target) continue;
        parts += 1;
        assert.equal(leftOut(kind, line(key), line(key), found.shown, line(key.replace(part, found.shown))), false, `${kind} ${key}: ${part}`);
        assert.equal(leftOut(kind, line(key), line(part), found.shown, line(found.shown)), false, `${kind} ${key}: ${part}`);
      }
    }
    assert.ok(kind === 'medicine' || parts > 0, kind);
  }
});

test('a name the worker did not put in the place of the words as written is counted', () => {
  const name = 'Augmentin? (amoxicillin + clavulanic acid)';
  const added = (written) => `Tab ${written} 400mg tds (three times a day) ${name}`;
  for (const [paper, read] of [['Augmentin', 'Augmentin'], ['Augmentin', 'Augmentim'], ['Augmentim', 'Augmentim']]) {
    assert.equal(leftOut('medicine', `Tab ${paper} 400mg tds`, `Tab ${read} 400mg tds`, name, added(read)), false, `${paper} read ${read}`);
    // The worker's own: the list's name stands where the words were.
    assert.ok(leftOut('medicine', `Tab ${paper} 400mg tds`, `Tab ${read} 400mg tds`, name, `Tab ${name} 400mg tds (three times a day)`));
  }
  assert.equal(leftOut('medicine', 'Inj Adrenaline 1mg stat', 'Inj Adrenaline 1mg stat', 'Epinephrine?', 'Inj Adrenaline 1mg stat Epinephrine?'), false);
});

test('anything else on the item that is not on the paper is still counted', () => {
  const dose = score(read(4, 'Ferrous sulfate', 'Tab Ferrous sulphate 500mg tds', { fields: { strength: '500mg' } }));
  assert.deepEqual([dose.unsupported, dose.byValue, dose.listNameIds], [1, { strength: 1 }, []]);
  const often = score(read(4, 'Ferrous sulfate', 'Tab Ferrous sulphate 200mg nocte', { fields: { frequency: 'nocte' } }));
  assert.deepEqual([often.unsupported, often.byValue], [1, { frequency: 1 }]);
});

test('the strict figure and the wrong doses do not change with a list name', () => {
  const doc = (name, fields = {}, options = {}) => scoreRun([KEY], new Map([['N001', payload([read(4, name, 'Tab Ferrous sulphate 200mg tds',
    { fields, ...options })])]]));
  const right = doc('Ferrous sulphate');
  const listed = doc('Ferrous sulfate');
  assert.equal(right.launchMetrics.medicineAccuracyStrict.exact, 1);
  assert.equal(listed.launchMetrics.medicineAccuracyStrict.exact, 0, 'a name in another spelling is still not exactly right');
  assert.equal(listed.launchMetrics.medicineAccuracyAfterChecking.caughtByCheck, 1);
  const wrong = (options) => doc('Ferrous sulfate', { strength: '20mg' }, options).scores.all.doses.rows.wrongDose;
  assert.deepEqual([wrong().total, wrong().notFlagged], [1, 0]);
  assert.deepEqual([wrong({ flagged: false }).total, wrong({ flagged: false }).notFlagged], [1, 1]);
});

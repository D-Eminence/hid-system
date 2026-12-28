// "Wrong doses that were not flagged", handwritten and typed apart, on hand-made cases with known counts, including
// cases that would mislead a simpler scorer. Fictional text only; no medicine here says anything about a real reading.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { renderMarkdown, scoreRun } from '../score.mjs';

const boxAt = (line) => ({ left: 0.1, top: 0.05 * line, width: 0.5, height: 0.02 });
let counter = 0;

/** lines: [text, handwritten]; medicines: [line, name, strength, frequency, status?, duration?]. */
function paper(docId, lines, medicines, extra = {}) {
  return { docId, file: `${docId}.png`, pages: 1, documentKind: 'prescription', difficulty: 'handwritten', traps: [],
    fictional: true, identity: null,
    text: [{ page: 1, lines: lines.map(([text, handwritten], index) => ({ n: index + 1, text, handwritten, box: boxAt(index + 1) })) }],
    items: medicines.map(([line, name, strength, frequency, status = 'new', duration = null], index) => ({ id: `${docId}-i${index + 1}`,
      kind: 'medicine', asWritten: lines[line - 1][0], page: 1, lines: [line], prescription: null, trap: null,
      fields: { name, strength, form: null, route: null, frequency, duration, status } })), ...extra };
}
/** medicines read: [line, name, strength, frequency, {flag, status, box, duration}]. */
function reading(key, medicines, { pageFlagged = false } = {}) {
  return { contract: 'hid-paper-reading-v2', identity: {},
    pages: [{ page: 1, flagged: pageFlagged, flagReasons: pageFlagged ? ['handwriting'] : [],
      lines: key.text[0].lines.map(({ n, text, box, handwritten }) => ({ id: `p1-l${n}`, text, box, handwritten, confidence: 0.9 })) }],
    items: medicines.map(([line, name, strength, frequency, { flag = false, reasons = ['ai_unsure'], status = 'new', box = boxAt(line), duration = null } = {}]) => ({
      id: `it-${(counter += 1).toString(16).padStart(16, '0')}`, kind: 'medicine', asWritten: key.text[0].lines[line - 1].text,
      plain: '', dateAsWritten: null, page: 1, lineIds: [`p1-l${line}`], box, confidence: flag ? 'check_carefully' : 'clear',
      checkReasons: flag ? reasons : [], checkReason: null, readBy: 'first_pass',
      fields: { name, strength, form: null, route: null, frequency, duration, status }, prescription: null })),
    reading: { status: 'read' } };
}
function scored(...pairs) {
  return scoreRun(pairs.map(([key]) => key), new Map(pairs.filter(([, read]) => read).map(([key, read]) => [key.docId, read])));
}
const one = (key, medicines, options) => scored([key, reading(key, medicines, options)]);
/** The rows that are not zero, as {row: [found, flagged, not flagged]}. */
const rows = (doses) => Object.fromEntries(Object.entries(doses.rows).filter(([, r]) => r.total > 0)
  .map(([row, r]) => [row, [r.total, r.flagged, r.notFlagged]]));

const SIMPLE = () => paper('W001', [['DEMO HOSPITAL', false], ['Examplol 5mg od', true], ['Samplomycin 1g tds', true]],
  [[2, 'Examplol', '5mg', 'od'], [3, 'Samplomycin', '1g', 'tds']]);

test('a clean reading: no row, no false alarm; another spelling is counted apart', () => {
  const report = one(SIMPLE(), [[2, 'Examplol', '5 mg', 'once daily'], [3, 'Samplomycin', '1000 mg', '8 hourly']]);
  const { doses } = report.scores.all;
  assert.deepEqual(rows(doses), {});
  assert.deepEqual(doses.otherSpelling, { strength: 1, frequency: 2 });
  assert.deepEqual([doses.falseAlarms.count, doses.falseAlarms.of], [0, 2]);
  assert.deepEqual(report.notFlagged, []);
  assert.equal(report.launchMetrics.medicineAccuracyStrict.exact, 1, 'the launch rule is unchanged: units are not converted');
});

test('wrong strength and wrong how often, flagged and not; a page flag alone is not a flag', () => {
  const report = one(SIMPLE(), [[2, 'Examplol', '50mg', 'od'], [3, 'Samplomycin', '1g', 'od', { flag: true }]], { pageFlagged: true });
  const { doses } = report.scores.all;
  assert.deepEqual(rows(doses), { wrongDose: [2, 1, 1], wrongStrength: [1, 0, 1], wrongFrequency: [1, 1, 0], anyProblem: [2, 1, 1] });
  assert.equal(doses.rows.wrongStrength.notFlaggedOnFlaggedPage, 1);
  assert.equal(report.notFlagged.length, 1);
  assert.deepEqual([report.notFlagged[0].itemId, report.notFlagged[0].what, report.notFlagged[0].paper.strength,
    report.notFlagged[0].read.strength], ['W001-i1', ['wrongStrength'], '5mg', '50mg']);
});

test('a medicine wrong in both strength and how often is one wrong dose', () => {
  const { doses } = one(SIMPLE(), [[2, 'Examplol', '50mg', 'bd'], [3, 'Samplomycin', '1g', 'tds']]).scores.all;
  assert.deepEqual(rows(doses), { wrongDose: [1, 0, 1], wrongStrength: [1, 0, 1], wrongFrequency: [1, 0, 1], anyProblem: [1, 0, 1] });
});

test('left out, invented, name wrong, missed, added', () => {
  const key = paper('W002', [['Examplol 5mg od', true], ['Samplomycin', true], ['Testazine 25mg nocte', true], ['Fakedrol 2mg bd', true]],
    [[1, 'Examplol', '5mg', 'od'], [2, 'Samplomycin', null, null], [3, 'Testazine', '25mg', 'nocte'], [4, 'Fakedrol', '2mg', 'bd']]);
  const { doses } = one(key, [[1, 'Examplol', null, 'od'], [2, 'Samplomycin', '1g', null, { flag: true }],
    [3, 'Tastozone', '25mg', 'nocte'], [2, 'Inventamol', '500mg', 'tds'], [2, 'Inventacin', null, null]]).scores.all;
  assert.deepEqual(rows(doses), { strengthLeftOut: [1, 0, 1], strengthInvented: [1, 1, 0], nameWrong: [1, 0, 1], missed: [1, 0, 1],
    anyProblem: [4, 1, 3] });
  assert.deepEqual([doses.addedWithDose.total, doses.addedWithDose.notFlagged, doses.addedWithDose.notFlaggedShare.of], [1, 1, 5]);
  assert.equal(doses.addedWithoutDose, 1);
});

test('two of one name with different strengths: each is compared with its own reading, in any order', () => {
  const key = paper('W003', [['Examplol 500mg bd', true], ['Examplol 1g bd', true]],
    [[1, 'Examplol', '500mg', 'bd'], [2, 'Examplol', '1g', 'bd']]);
  assert.deepEqual(rows(one(key, [[2, 'Examplol', '1000mg', 'bd'], [1, 'Examplol', '500mg', '12 hourly']]).scores.all.doses), {},
    'neither is read in the paper\'s words, and the order is swapped: still no wrong dose');
  // Line 1 misread as 1g and flagged, line 2 right and not flagged: the flag belongs to the wrong one.
  const misread = one(key, [[1, 'Examplol', '1g', 'bd', { flag: true }], [2, 'Examplol', '1g', 'bd']]);
  assert.deepEqual(rows(misread.scores.all.doses), { wrongDose: [1, 1, 0], wrongStrength: [1, 1, 0], anyProblem: [1, 1, 0] });
  assert.equal(misread.scores.all.doses.falseAlarms.count, 0);
  // One of the two skipped: missed, not a wrong dose.
  assert.deepEqual(rows(one(key, [[2, 'Examplol', '1g', 'bd']]).scores.all.doses), { missed: [1, 0, 1], anyProblem: [1, 0, 1] });
});

test('two of one name on one line, where the place cannot tell them apart', () => {
  const key = paper('W004', [['Examplol 50mg mane, 25mg nocte', true]],
    [[1, 'Examplol', '50mg', 'mane'], [1, 'Examplol', '25mg', 'nocte']]);
  assert.deepEqual(rows(one(key, [[1, 'Examplol', '25mg', 'nocte'], [1, 'Examplol', '50mg', 'mane']]).scores.all.doses), {});
  // Both read "od": two wrong how-often, and no wrong strength.
  assert.deepEqual(rows(one(key, [[1, 'Examplol', '25mg', 'od'], [1, 'Examplol', '50mg', 'od']]).scores.all.doses),
    { wrongDose: [2, 0, 2], wrongFrequency: [2, 0, 2], anyProblem: [2, 0, 2] });
});

test('a second reading of one medicine does not stand in for its skipped neighbour on the same line', () => {
  const key = paper('W012', [['Examplol 5mg od, Samplomycin 1g tds', true]], [[1, 'Examplol', '5mg', 'od'], [1, 'Samplomycin', '1g', 'tds']]);
  const { doses } = one(key, [[1, 'Samplomycin', '1g', 'tds'], [1, 'Samplomycin', '2g', 'tds']]).scores.all;
  assert.deepEqual(rows(doses), { missed: [1, 0, 1], anyProblem: [1, 0, 1] });
  assert.deepEqual([doses.addedWithDose.notFlagged, doses.addedWithDose.repeats], [1, 1]);
});

test('an item paired with a printed medicine counts as typed, even where its box lies on a handwritten line', () => {
  const key = paper('W013', [['Examplol 5mg od', false], ['seen by the nurse', true]], [[1, 'Examplol', '5mg', 'od']]);
  const { typed, handwritten } = one(key, [[1, 'Examplol', '5mg', 'od', { box: boxAt(2) }]]).scores.byWriting;
  assert.deepEqual([typed.unsupportedItems.of, handwritten.unsupportedItems.of], [1, 0]);
});

test('a taper: every step is its own medicine; a step read with the dose before it is a wrong dose', () => {
  const key = paper('W005', [['Testolone 40mg od x5/7', true], ['Testolone 20mg od x5/7', true], ['Testolone 10mg od x5/7', true]],
    [[1, 'Testolone', '40mg', 'od'], [2, 'Testolone', '20mg', 'od'], [3, 'Testolone', '10mg', 'od']]);
  assert.deepEqual(rows(one(key, [[1, 'Testolone', '40mg', 'od'], [2, 'Testolone', '40mg', 'od'], [3, 'Testolone', '10mg', 'od']])
    .scores.all.doses), { wrongDose: [1, 0, 1], wrongStrength: [1, 0, 1], anyProblem: [1, 0, 1] });
  // All the steps read as one item: two are missed, and a person must say what the one states.
  assert.deepEqual(rows(one(key, [[1, 'Testolone', '40mg then 20mg then 10mg', 'od']]).scores.all.doses),
    { missed: [2, 0, 2], anyProblem: [2, 0, 2], notComparable: [1, 0, 1] });
});

test('doses swapped between two entries of one medicine are two wrong doses, not a right reading in another order', () => {
  const lines = [['Testolone 40mg od x3/7', true], ['Testolone 20mg od x7/7', true]];
  const key = paper('W014', lines, [[1, 'Testolone', '40mg', 'od', 'new', 'x3/7'], [2, 'Testolone', '20mg', 'od', 'new', 'x7/7']]);
  const swapped = one(key, [[1, 'Testolone', '20mg', 'od', { duration: 'x3/7' }], [2, 'Testolone', '40mg', 'od', { duration: 'x7/7' }]]);
  assert.deepEqual(rows(swapped.scores.all.doses), { wrongDose: [2, 0, 2], wrongStrength: [2, 0, 2], anyProblem: [2, 0, 2] });
  assert.equal(swapped.scores.all.doses.falseAlarms.of, 0, 'neither is read right');
  assert.deepEqual(swapped.notFlagged.map(({ itemId }) => itemId), ['W014-i1', 'W014-i2']);
  // Without how long, the lines alone still show the swap.
  const list = paper('W015', [['Examplol 500mg nocte', false], ['Samplomycin 1g tds', false], ['Examplol 1g bd', false]],
    [[1, 'Examplol', '500mg', 'nocte'], [2, 'Samplomycin', '1g', 'tds'], [3, 'Examplol', '1g', 'bd']]);
  assert.deepEqual(rows(one(list, [[3, 'Examplol', '500mg', 'bd'], [1, 'Examplol', '1g', 'nocte'], [2, 'Samplomycin', '1g', 'tds']])
    .scores.all.doses).wrongStrength, [2, 0, 2]);
});

test('two of one name on one line: how long tells the swap, and neither is called read right', () => {
  const key = paper('W016', [['Testolone 40mg od x3/7, 20mg od x7/7', true]],
    [[1, 'Testolone', '40mg', 'od', 'new', 'x3/7'], [1, 'Testolone', '20mg', 'od', 'new', 'x7/7']]);
  const right = one(key, [[1, 'Testolone', '20mg', 'od', { duration: '7 days' }], [1, 'Testolone', '40mg', 'od', { duration: 'x3/7' }]]);
  assert.deepEqual(rows(right.scores.all.doses), {});
  assert.equal(right.scores.all.doses.falseAlarms.of, 2);
  const swapped = one(key, [[1, 'Testolone', '20mg', 'od', { duration: 'x3/7' }], [1, 'Testolone', '40mg', 'od', { duration: 'x7/7' }]]);
  assert.deepEqual(rows(swapped.scores.all.doses), { howLongDiffers: [2, 0, 2], anyProblem: [2, 0, 2] });
  assert.equal(swapped.scores.all.doses.falseAlarms.of, 0);
  assert.deepEqual(swapped.notFlagged[0].what, ['howLongDiffers']);
  assert.deepEqual([swapped.notFlagged[0].paper.duration, swapped.notFlagged[0].read.duration], ['x3/7', 'x7/7']);
});

test('how long: other spellings are the same, wherever it stands; left out or changed is a difference', () => {
  const key = paper('W017', [['Examplol 5mg od x1/52', true]], [[1, 'Examplol', '5mg', 'od', 'new', 'x1/52']]);
  const differs = (frequency, duration) => one(key, [[1, 'Examplol', '5mg', frequency, { duration }]]).scores.all.doses.rows.howLongDiffers.total;
  for (const duration of ['1/52', 'for 1 week', '7 days', 'x7/7', 'x1/52?']) assert.equal(differs('od', duration), 0, duration);
  assert.equal(differs('od x1/52', null), 0, 'read into how often');
  for (const duration of [null, 'x1/7', '2 weeks']) assert.equal(differs('od', duration), 1, String(duration));
});

test('the headline does not stand on a bare 0 when doses were added, or only a person can compare them', () => {
  const report = one(SIMPLE(), [[2, 'Examplol', '5mg', 'od'], [2, 'Examplol', '50mg', 'od'], [3, 'Samplomycin', '1rng', 'tds']]);
  assert.equal(report.scores.all.doses.rows.wrongDose.total, 0);
  const headline = renderMarkdown(report).split('\n').find((line) => line.startsWith('**Wrong doses not flagged: 0 of 2'));
  assert.match(headline, /Also not flagged: 1 medicine added with a dose \(1 repeats a medicine on the page\), 1 dose only a person can compare, 0 with another how long/);
});

test('a combination 80/480, mcg for mg, and a dose moved to how often', () => {
  const key = paper('W006', [['Combinex 80/480mg bd', true], ['Thyrotest 100mcg od', true], ['Examplol 5mg od', true]],
    [[1, 'Combinex', '80/480mg', 'bd'], [2, 'Thyrotest', '100mcg', 'od'], [3, 'Examplol', '5mg', 'od']]);
  const right = one(key, [[1, 'Combinex', '80mg/480mg', 'bd'], [2, 'Thyrotest', '0.1 mg', 'od'], [3, 'Examplol', null, '5mg od']]);
  assert.deepEqual(rows(right.scores.all.doses), {}, 'a moved dose is neither left out nor wrong');
  assert.equal(right.scores.all.doses.inTheOtherField, 1);
  assert.deepEqual(right.scores.all.doses.otherSpelling, { strength: 2, frequency: 0 });
  const wrong = one(key, [[1, 'Combinex', '80mg', 'bd'], [2, 'Thyrotest', '100mg', 'od'], [3, 'Examplol', null, '50mg od']]);
  assert.deepEqual(rows(wrong.scores.all.doses).wrongStrength, [3, 0, 3]);
});

test('a status difference is not a wrong dose, and a flag on it is not a false alarm', () => {
  const key = paper('W007', [['Examplol 5mg od (stopped)', true], ['Samplomycin 1g tds', true]],
    [[1, 'Examplol', '5mg', 'od', 'stopped'], [2, 'Samplomycin', '1g', 'tds']]);
  const report = one(key, [[1, 'Examplol', '5mg', 'od', { status: 'current', flag: true }], [2, 'Samplomycin', '1g', 'tds', { flag: true }]]);
  assert.deepEqual(rows(report.scores.all.doses), {});
  assert.deepEqual([report.scores.all.doses.falseAlarms.count, report.scores.all.doses.falseAlarms.of], [1, 1]);
  assert.equal(report.medicineStatusDisagreements, 1);
});

test('a wrong dose flagged only for its date is counted as flagged, and said to be flagged for something else', () => {
  const report = one(SIMPLE(), [[2, 'Examplol', '50mg', 'od', { flag: true, reasons: ['date_ambiguous'] }],
    [3, 'Samplomycin', '10g', 'tds', { flag: true, reasons: ['date_ambiguous', 'strength_mismatch'] }]]);
  const { wrongDose } = report.scores.all.doses.rows;
  assert.deepEqual([wrongDose.flagged, wrongDose.flaggedForSomethingElse, wrongDose.notFlagged], [2, 1, 0]);
  assert.match(renderMarkdown(report), /1 of the flagged wrong doses were flagged only for something else/);
  const right = one(SIMPLE(), [[2, 'Examplol', '5mg', 'od', { flag: true, reasons: ['date_ambiguous'] }], [3, 'Samplomycin', '1g', 'tds']]);
  assert.deepEqual(right.scores.all.doses.falseAlarms.reasons, { date_ambiguous: 1 });
});

test('without positions on the page (a hand-labelled set) the dose decides between two of one name', () => {
  const key = paper('W008', [['Examplol 500mg bd', true], ['Examplol 1g bd', true]],
    [[1, 'Examplol', '500mg', 'bd'], [2, 'Examplol', '1g', 'bd']]);
  for (const line of key.text[0].lines) delete line.box;
  const read = [[2, 'Examplol', '1000 mg', 'bd'], [1, 'Examplol', '50mg', 'bd']];
  const withoutBoxes = { ...reading(paper('W008', [['a', true], ['b', true]], []), []), items: reading(
    paper('W008', [['Examplol 500mg bd', true], ['Examplol 1g bd', true]], []), read).items };
  const report = scored([key, withoutBoxes]);
  assert.deepEqual(rows(report.scores.all.doses), { wrongDose: [1, 0, 1], wrongStrength: [1, 0, 1], anyProblem: [1, 0, 1] });
  assert.equal(report.notFlagged[0].itemId, 'W008-i1');
});

test('a repeated reading is an added medicine; IV fluids accepted as a past medicine are not', () => {
  const key = paper('W009', [['Examplol 5mg od', true], ['IV fluids 0.9% saline 1L 8hrly', true]], [[1, 'Examplol', '5mg', 'od']]);
  key.items.push({ id: 'W009-i2', kind: 'note', asWritten: 'IV fluids 0.9% saline 1L 8hrly', page: 1, lines: [2], trap: null,
    fields: { text: 'IV fluids 0.9% saline 1L 8hrly' } });
  const { doses } = one(key, [[1, 'Examplol', '5mg', 'od'], [1, 'Examplol', '5mg', 'od'],
    [2, 'IV fluids 0.9% saline', '1L', '8hrly', { status: 'past' }]]).scores.all;
  assert.deepEqual([doses.addedWithDose.total, doses.addedWithDose.repeats], [1, 1]);
});

test('handwritten or typed is decided by the line, not by the document\'s difficulty', () => {
  // A printed form filled in by hand: one printed medicine, one handwritten, one with no flag on its line.
  const key = paper('W010', [['Examplol 5mg od', false], ['Samplomycin 1g tds', true], ['Testazine 25mg nocte', undefined]],
    [[1, 'Examplol', '5mg', 'od'], [2, 'Samplomycin', '1g', 'tds'], [3, 'Testazine', '25mg', 'nocte']]);
  const report = one(key, [[1, 'Examplol', '5mg', 'od'], [2, 'Samplomycin', '10g', 'tds'], [3, 'Testazine', '25mg', 'nocte'],
    [2, 'Inventamol', '500mg', 'tds']]);
  const { handwritten, typed, not_stated: notStated } = report.scores.byWriting;
  assert.deepEqual([typed.rightAfterChecking.count, typed.rightAfterChecking.of], [1, 1]);
  assert.deepEqual([handwritten.rightAfterChecking.count, handwritten.rightAfterChecking.of], [0, 1]);
  assert.deepEqual([notStated.exactlyRight.count, notStated.exactlyRight.of], [1, 1]);
  assert.deepEqual([handwritten.doses.rows.wrongDose.notFlagged, typed.doses.rows.wrongDose.notFlagged], [1, 0]);
  assert.deepEqual([handwritten.unsupportedItems.count, handwritten.unsupportedItems.of], [2, 2], 'the added item is on the handwritten line');
  assert.deepEqual([typed.unsupportedItems.count, typed.unsupportedItems.of], [0, 1]);
  assert.equal(handwritten.doses.addedWithDose.total, 1);
  assert.deepEqual(Object.keys(report.byDifficulty), ['handwritten'], 'the difficulty breakdown stays');
  assert.match(renderMarkdown(report), /Add the flag \(LABELLING\.md\)/);
});

test('the parts add up to the whole, and a document with no result is missed, not wrong', () => {
  const first = SIMPLE();
  const second = { ...SIMPLE(), docId: 'W011', difficulty: 'clean_typed' };
  second.items = second.items.map((item) => ({ ...item, id: item.id.replace('W001', 'W011') }));
  const report = scored([first, reading(first, [[2, 'Examplol', '50mg', 'od'], [3, 'Samplomycin', '1g', 'tds']])], [second, null]);
  const { all, byWriting, byDifficulty } = report.scores;
  assert.deepEqual(rows(all.doses), { wrongDose: [1, 0, 1], wrongStrength: [1, 0, 1], missed: [2, 0, 2], anyProblem: [3, 0, 3] });
  assert.equal(all.doses.missedWithNoResult, 2);
  const m = report.launchMetrics;
  assert.equal(all.rightAfterChecking.share, m.medicineAccuracyAfterChecking.value);
  assert.equal(all.exactlyRight.count, m.medicineAccuracyStrict.exact);
  assert.equal(all.unsupportedItems.count, m.unsupportedItems.unsupported);
  for (const parts of [byWriting, byDifficulty]) {
    assert.equal(Object.values(parts).reduce((sum, part) => sum + part.rightAfterChecking.of, 0), all.rightAfterChecking.of);
    assert.equal(Object.values(parts).reduce((sum, part) => sum + part.unsupportedItems.of, 0), all.unsupportedItems.of);
  }
});

test('the summary gives counts, ranges and ids, never a medicine or a dose from a page', () => {
  const markdown = renderMarkdown(one(SIMPLE(), [[2, 'Examplol', '50mg', 'od'], [3, 'Samplomycin', '1g', 'tds']]));
  assert.match(markdown, /## Handwritten and typed, scored separately/);
  assert.match(markdown, /Wrong doses not flagged: 1 of 2, 50\.0%/);
  assert.match(markdown, /W001 W001-i1/);
  assert.doesNotMatch(markdown, /Examplol|Samplomycin|50 ?mg/);
});

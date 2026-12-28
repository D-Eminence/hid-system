// How a read dose is compared with the paper's: another amount, the same amount written another way, left out,
// invented, in the wrong field, or not comparable by machine. Fictional text only.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { compareDose, mainReading } from '../lib/dose-compare.mjs';

const dose = (strength, frequency) => ({ strength, frequency });
/** [strength outcome, frequency outcome] of reading `read` where the paper (key) says `paper`. */
const outcomes = (paper, read, options) => {
  const result = compareDose(read, paper, options);
  return [result.strength, result.frequency];
};
const strength = (paper, read) => outcomes(dose(paper, 'od'), dose(read, 'od'))[0];
const frequency = (paper, read) => outcomes(dose('5mg', paper), dose('5mg', read))[1];

test('the same amount: as written, or written another way (counted apart, never a wrong dose)', () => {
  for (const [paper, read] of [['5 mg', '5mg'], ['100mcg', '100 µg'], ['80/480mg', '80 / 480 mg'], ['2 tabs', '2 Tabs'],
    ['.5 mg', '0.5mg'], ['5mg', '5mg tablet'],
    ['1/2 tab', '0.5 tab'], ['½ tab', '1/2 tab'], ['1½ tabs', '1.5 tabs'], ['2 tabs', 'two tablets'], ['2 tabs', 'ii tabs']]) assert.equal(strength(paper, read), 'same', `${paper} | ${read}`);
  for (const [paper, read] of [['1 g', '1000 mg'], ['1000mg', '1g'], ['1,000 mg', '1 g'], ['0.5 mg', '500 mcg'],
    ['0.5mg', '0.50 mg'], ['80/480mg', '80mg/480mg'], ['80/480 mg', '80mg + 480mg'], ['125mg/5ml', '25mg/ml'],
    ['1g', '2 x 500mg'], ['1g', '500mg x 2']]) {
    assert.equal(strength(paper, read), 'spelling', `${paper} | ${read}`);
  }
});

test('another amount is wrong: digits, decimal point, unit, one part of a combination, order of a combination', () => {
  for (const [paper, read] of [['5mg', '50mg'], ['5mg', '.5mg'], ['0.5mg', '5mg'], ['100mcg', '100mg'], ['1g', '1mg'],
    ['250 mg', '250 mcg'], ['80/480mg', '80/48mg'], ['80/480mg', '80mg'], ['80/480mg', '480mg'], ['80/480mg', '20/120mg'],
    ['80/480mg', '480/80mg'], ['10ml', '10mg'], ['2 tabs', '1 tab'], ['1 g', '2 x 1 g'], ['125mg/5ml', '250mg/5ml'],
    ['5mg', '50'], ['5mg/kg', '5mg'], ['1-2 tabs', '2 tabs'], ['1000 IU', '10,000 IU']]) {
    assert.equal(strength(paper, read), 'wrong', `${paper} | ${read}`);
  }
});

test('what the machine cannot compare is said so, never counted right and never hidden', () => {
  for (const [paper, read] of [['5mg', '5'], ['1g', '1000'], ['5mg', 'Smg'], ['5mg', '5rng'], ['500mg', '500mg 2 tabs'],
    ['125mg/5ml', '125mg'], ['as directed', '5mg']]) {
    assert.equal(strength(paper, read), 'not_comparable', `${paper} | ${read}`);
  }
  for (const [paper, read] of [['od', '1-0-1'], ['tds', 'td5'], ['od', 'bd then od'], ['od', 'once']]) {
    assert.equal(frequency(paper, read), 'not_comparable', `${paper} | ${read}`);
  }
  assert.equal(strength('as directed', 'As directed'), 'same');
  assert.equal(frequency('1-0-1', '1-0-1'), 'same');
});

test('how often: spellings of the same are not wrong; another number of times or another time of day is', () => {
  for (const [paper, read] of [['bd', 'B.D.'], ['t d s', 'tds'], ['8 hrly', '8hrly']]) {
    assert.equal(frequency(paper, read), 'same', `${paper} | ${read}`);
  }
  for (const [paper, read] of [['bd', '12 hourly'], ['od', 'once daily'], ['tid', 'tds'], ['q6h', 'qid'], ['nocte', 'at night'],
    ['nocte', 'od nocte'], ['nocte', 'once at night'], ['4 hourly', 'every 4 hours'], ['4 hourly', '6 times a day'], ['bd', 'mane and nocte'],
    ['tds prn', 'prn tds'], ['tds x5/7', 'tds'], ['tds pc', 'tds'], ['alternate days', 'every other day'],
    ['weekly', 'once a week'], ['bd', '2 times daily'], ['bd', '2x daily']]) {
    assert.equal(frequency(paper, read), 'spelling', `${paper} | ${read}`);
  }
  for (const [paper, read] of [['od', 'bd'], ['od', 'qds'], ['nocte', 'od'], ['nocte', 'mane'], ['stat', 'od'], ['tds prn', 'tds'],
    ['8 hourly', '6 hourly'], ['weekly', 'daily'], ['twice weekly', 'twice daily'], ['4-6 hourly', '4 hourly']]) {
    assert.equal(frequency(paper, read), 'wrong', `${paper} | ${read}`);
  }
});

test('left out, invented, and nothing on either side', () => {
  assert.deepEqual(outcomes(dose('5mg', 'od'), dose(null, 'od')), ['left_out', 'same']);
  assert.deepEqual(outcomes(dose('5mg', 'od'), dose('5mg', '')), ['same', 'left_out']);
  assert.deepEqual(outcomes(dose(null, null), dose('5mg', 'od')), ['invented', 'invented']);
  assert.deepEqual(outcomes(dose(null, null), dose(null, ' ')), ['none', 'none']);
  assert.equal(strength('5mg', '[dose?]'), 'left_out', 'the reader\'s mark for a dose it could not read states none');
  assert.equal(frequency('od', '[freq?]'), 'left_out');
});

test('a dose in the wrong field: the right amount is "moved", another amount is still a wrong dose', () => {
  const moved = compareDose(dose(null, '5mg od'), dose('5 mg', 'od'));
  assert.deepEqual([moved.strength, moved.frequency, moved.moved], ['same', 'same', true]);
  const wrong = compareDose(dose(null, '50mg od'), dose('5 mg', 'od'));
  assert.deepEqual([wrong.strength, wrong.frequency, wrong.moved], ['wrong', 'same', true]);
  const often = compareDose(dose('5mg tds', null), dose('5 mg', 'od'));
  assert.deepEqual([often.strength, often.frequency, often.moved], ['same', 'wrong', true]);
  const both = compareDose(dose('5mg', '5mg od'), dose('5mg', 'od'));
  assert.deepEqual([both.strength, both.frequency, both.moved], ['same', 'same', false]);
  // The paper's own how-often holds the number of tablets: the same whichever field it is read into.
  assert.deepEqual(outcomes(dose(null, '2 tabs tds'), dose('2 tabs', 'tds')), ['same', 'same']);
  assert.equal(outcomes(dose('500mg', '2 tabs tds'), dose('500mg', '1 tab tds'))[0], 'wrong');
  assert.equal(outcomes(dose('500mg', '2 tabs tds'), dose('500mg', 'tds'))[0], 'left_out');
});

test('a mixture whose measured dose the key gives as its strength may leave the strength empty', () => {
  assert.equal(outcomes(dose('10 ml', 'tds'), dose(null, 'tds'), { emptyStrengthAccepted: true })[0], 'same');
  assert.equal(outcomes(dose('10 ml', 'tds'), dose('100 ml', 'tds'), { emptyStrengthAccepted: true })[0], 'wrong');
});

test('the reader\'s marks: "?", "(or ...)" and "(crossed out: ...)" - the reading shown first is compared', () => {
  assert.equal(mainReading('500mg? (or 50mg?)').text, '500mg');
  assert.equal(strength('500mg', '500mg? (or 50mg?)'), 'same');
  assert.equal(strength('50mg', '500mg? (or 50mg?)'), 'wrong');
  assert.equal(strength('5mg', '5mg (crossed out: 10mg)'), 'same');
  assert.equal(frequency('tds', 'tds?'), 'same');
  assert.deepEqual(mainReading('Flagyl? (metronidazole)'), { text: 'Flagyl', brackets: ['metronidazole'] });
});

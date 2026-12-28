// Compares a read dose (strength and how often) with the paper's, for "Wrong doses that were not flagged"
// (README). The two launch measures do not use this file: they keep the simpler rule in normalise.mjs.
//
// Outcome of the strength and of how often, each one of:
//   same            the same, but for case, spaces, dots, the spelling of a unit or how a number is written (½, 0.5)
//   spelling        the same amount or time written another way (1 g and 1000 mg; bd and 12 hourly)
//   wrong           states another amount or time than the paper
//   left_out        the paper gives it, the reading does not
//   invented        the reading gives it, the paper does not
//   not_comparable  different, but a program cannot say whether it is another amount ("5" for "5 mg"): a person must
//   none            neither gives it
import { normFrequency, normStrength, normText } from './normalise.mjs';

export const DOSE_OUTCOMES = ['same', 'spelling', 'wrong', 'left_out', 'invented', 'not_comparable', 'none'];

/**
 * The reading shown first, without the reader's marks: "500mg? (or 50mg?)" is "500mg", "5mg (crossed out: 10mg)" is
 * "5mg", and a mark for something it could not read ("[dose?]") is nothing. Other brackets are returned apart.
 */
export function mainReading(value) {
  const text = String(value ?? '').replace(/\[[^\]]*\?\s*\]/g, ' ');
  const brackets = [];
  let main = '';
  let depth = 0;
  let inside = '';
  for (const char of text) {
    if (char === '(') { if (depth > 0) inside += char; depth += 1; continue; }
    if (char === ')' && depth > 0) {
      depth -= 1;
      if (depth > 0) { inside += char; continue; }
      if (!/^\s*(?:or\s|crossed out:|\?)/i.test(inside)) brackets.push(tidy(inside));
      inside = '';
      continue;
    }
    if (depth > 0) inside += char; else main += char;
  }
  return { text: tidy(main), brackets: brackets.filter(Boolean) };
}
const tidy = (text) => text.replace(/(?<=\S)\?+/g, '').replace(/\s+/g, ' ').trim();

// ----- Amounts -----

const SCALE = 1_000_000_000n;
/** Units by the kind of thing they measure; amounts of one kind compare exactly, of two kinds never. */
const UNITS = new Map([
  ...[['mcg', 1n], ['ug', 1n], ['microgram', 1n], ['micrograms', 1n], ['mg', 1_000n], ['mgs', 1_000n],
    ['milligram', 1_000n], ['milligrams', 1_000n], ['g', 1_000_000n], ['gm', 1_000_000n], ['gms', 1_000_000n],
    ['gram', 1_000_000n], ['grams', 1_000_000n], ['gramme', 1_000_000n], ['grammes', 1_000_000n]]
    .map(([name, factor]) => [name, { kind: 'mass', factor }]),
  ...[['ml', 1n], ['mls', 1n], ['millilitre', 1n], ['millilitres', 1n], ['milliliter', 1n], ['milliliters', 1n],
    ['l', 1_000n], ['litre', 1_000n], ['litres', 1_000n]].map(([name, factor]) => [name, { kind: 'volume', factor }]),
  ...[['iu', 1n], ['unit', 1n], ['units', 1n], ['u', 1n], ['mu', 1_000_000n]]
    .map(([name, factor]) => [name, { kind: 'units', factor }]),
  ...[['tab', 'tab'], ['tabs', 'tab'], ['tablet', 'tab'], ['tablets', 'tab'], ['cap', 'cap'], ['caps', 'cap'],
    ['capsule', 'cap'], ['capsules', 'cap'], ['puff', 'puff'], ['puffs', 'puff'], ['drop', 'drop'], ['drops', 'drop'],
    ['sachet', 'sachet'], ['sachets', 'sachet'], ['vial', 'vial'], ['vials', 'vial'], ['amp', 'amp'], ['amps', 'amp'],
    ['ampoule', 'amp'], ['ampoules', 'amp'], ['supp', 'supp'], ['spoon', 'spoon'], ['spoons', 'spoon'], ['%', '%'],
    ['mmol', 'mmol'], ['kg', 'kg']].map(([name, kind]) => [name, { kind, factor: 1n }]),
]);
const COUNTED = '(?:tabs?|tablets?|caps?|capsules?|puffs?|drops?|sachets?|vials?|amps?|ampoules?|spoons?|supp)';
const NUMBER_WORDS = { half: '0.5', one: '1', two: '2', three: '3', four: '4', i: '1', ii: '2', iii: '3', iv: '4' };

/** Numbers and fractions written one way: "1,000", ".5", "½ tab", "1/2 tab", "two tablets", "ii tabs". */
function plainNumbers(value) {
  return normText(String(value ?? '').replace(/(\d*)\s*([½¼¾])/g, (_, whole, part) =>
    `${whole || '0'}${{ '½': '.5', '¼': '.25', '¾': '.75' }[part]} `))
    .replace(/(?<!\d)(\d{1,3}(?:,\d{3})+)(?!\d)/g, (number) => number.replace(/,/g, ''))
    .replace(/(\d),(\d{1,2})(?!\d)/g, '$1.$2')
    .replace(/(?<![\da-z.])\.(?=\d)/g, '0.')
    .replace(new RegExp(`\\b(half|one|two|three|four|i{1,3}|iv)\\s+(?:a\\s+)?(?=${COUNTED}\\b)`, 'g'),
      (_, word) => `${NUMBER_WORDS[word]} `)
    .replace(new RegExp(`(?<![\\d./])([1-3])\\s*/\\s*([2-4])\\s*(?=${COUNTED}\\b)`, 'g'),
      (whole, top, bottom) => (Number(top) < Number(bottom) ? `${Number(top) / Number(bottom)} ` : whole))
    .replace(/×/g, 'x');
}

function scaled(number) {
  const [whole, fraction = ''] = number.split('.');
  return BigInt(whole) * SCALE + BigInt(fraction.slice(0, 9).padEnd(9, '0'));
}

const PART = /^(\d+(?:\.\d+)?)\s*([a-z%]*)/;
const JOINER = /^\s*(\/|\+|-|–|&|\band\b|\bto\b)\s*(?=\d)/;
const PER_UNIT = /^\s*\/\s*(ml|kg|day|dose|puff|tab|hr|h)(?![a-z])/;

/**
 * The amounts a text states, and the words left over. Each amount is one or more parts ("80/480 mg" is one amount of
 * two parts) with a multiplier ("2 x 500 mg"). A number stuck to letters that are no unit ("5rng") is `garbled`.
 */
export function amountsIn(value) {
  const text = plainNumbers(value);
  const amounts = [];
  let garbled = false;
  let rest = '';
  let position = 0;
  while (position < text.length) {
    const here = text.slice(position);
    const previous = text[position - 1] ?? ' ';
    if (!/^\d/.test(here) || /[a-z0-9]/.test(previous)) { rest += here[0]; position += 1; continue; }
    const times = /^(\d+)\s*x\s*(?=\d)/.exec(here);
    let factor = 1n;
    let cursor = 0;
    if (times) { factor = BigInt(times[1]); cursor = times[0].length; }
    const parts = [];
    const joiners = [];
    for (;;) {
      const part = PART.exec(here.slice(cursor));
      const spaced = /\d\s+[a-z%]/.test(part[0]);
      const unit = UNITS.get(part[2]) ?? null;
      if (part[2] && !unit && !spaced && !/^(?:hrly|hourly|hrs?|h|x|od|bd|tds|qds)$/.test(part[2])) garbled = true;
      parts.push({ number: scaled(part[1]), unit });
      cursor += unit ? part[0].length : part[1].length;
      const joiner = JOINER.exec(here.slice(cursor));
      if (!joiner) break;
      joiners.push(joiner[1]);
      cursor += joiner[0].length;
    }
    // "80/480 mg": a unit after the last part is the unit of every part before it that has none.
    for (let index = parts.length - 2; index >= 0; index -= 1) parts[index].unit ??= parts[index + 1].unit;
    const amount = { factor, parts: parts.map(({ number, unit }) => ({ kind: unit?.kind ?? null, n: number * (unit?.factor ?? 1n) })) };
    const per = PER_UNIT.exec(here.slice(cursor));
    if (per && parts.length === 1) {
      amount.per = { kind: per[1] === 'ml' ? 'volume' : per[1], n: SCALE };
      cursor += per[0].length;
    } else if (parts.length === 2 && joiners[0] === '/' && amount.parts[1].kind === 'volume'
      && !['volume', null].includes(amount.parts[0].kind)) {
      amount.per = amount.parts.pop();
    }
    const trailing = /^\s*x\s*(\d+)(?!\s*(?:\/|\d|\.|days?|weeks?|wks?|months?|daily|a day|\/day|times))/.exec(here.slice(cursor));
    if (trailing && parts.some((part) => part.unit)) { amount.factor *= BigInt(trailing[1]); cursor += trailing[0].length; }
    amounts.push({ ...amount, written: normStrength(here.slice(0, cursor)) });
    rest += ' ';
    position += cursor;
  }
  return { amounts, garbled, rest: rest.replace(/\s+/g, ' ').trim() };
}

/** How two stated amounts compare: 'equal', 'maybe' (a unit or a volume is missing on one side), or 'other'. */
function compareAmount(a, b) {
  if (a.parts.length !== b.parts.length) return 'other';
  if ((a.per?.kind ?? null) !== (b.per?.kind ?? null)) {
    // "125mg" for "125mg/5ml": the amount agrees and the volume is missing. Any other "per" (mg/kg) changes the dose.
    if ((a.per && b.per) || (a.per?.kind ?? b.per?.kind) !== 'volume') return 'other';
    return compareAmount({ ...a, per: undefined }, { ...b, per: undefined }) === 'other' ? 'other' : 'maybe';
  }
  let result = 'equal';
  for (let index = 0; index < a.parts.length; index += 1) {
    const x = { kind: a.parts[index].kind, n: a.parts[index].n * a.factor * (b.per?.n ?? SCALE) };
    const y = { kind: b.parts[index].kind, n: b.parts[index].n * b.factor * (a.per?.n ?? SCALE) };
    if (x.kind !== null && y.kind !== null) {
      if (x.kind !== y.kind || x.n !== y.n) return 'other';
    } else if (x.kind === null && y.kind === null) {
      if (x.n !== y.n) return 'other';
    } else {
      // One side has no unit: the same amount in some unit of the other's kind ("1000" for "1 g") may be it.
      const [bare, known] = x.kind === null ? [x, y] : [y, x];
      if (![...UNITS.values()].some((unit) => unit.kind === known.kind && bare.n * unit.factor === known.n)) return 'other';
      result = 'maybe';
    }
  }
  return result;
}

/** The amounts read against the amounts written: 'equal', 'left_out' (part missing), 'maybe' or 'other'. */
function compareAmounts(read, paper) {
  const unread = [...paper.amounts];
  const extra = [];
  for (const amount of read.amounts) {
    const index = unread.findIndex((other) => compareAmount(amount, other) === 'equal');
    if (index >= 0) unread.splice(index, 1); else extra.push(amount);
  }
  if (unread.length === 0 && extra.length === 0) return read.garbled || paper.garbled ? 'maybe' : 'equal';
  if (read.garbled || paper.garbled) return 'maybe';
  if (unread.length === 0) return 'maybe';
  if (extra.length === 0) return 'left_out';
  return extra.every((amount) => unread.some((other) => compareAmount(amount, other) === 'maybe')) ? 'maybe' : 'other';
}

// ----- How often -----

const COUNT_WORDS = { once: 1, one: 1, twice: 2, two: 2, thrice: 3, three: 3, four: 4, five: 5, six: 6 };
const COUNT = '(\\d{1,2}|once|twice|thrice|one|two|three|four|five|six)';
const HOURS = '(?:hourly|hrly|hours?|hrs?|h)';
const PER = { day: 'day', daily: 'day', week: 'week', weekly: 'week', month: 'month', monthly: 'month' };
const CODES = { od: 1, qd: 1, daily: 1, 'every day': 1, bd: 2, bid: 2, tds: 3, tid: 3, qds: 4, qid: 4 };
const TIMES_OF_DAY = [
  ['morning', /\b(?:mane|om|(?:in the |every )?mornings?|am)\b/],
  ['noon', /\b(?:noon|midday|(?:in the |every )?afternoons?)\b/],
  ['evening', /\b(?:(?:in the |every )?evenings?|pm)\b/],
  ['night', /\b(?:nocte|(?:at |every )?night(?:ly)?|at bedtime|bedtime|hs|on)\b/],
];

/**
 * What a "how often" says, as one comparable text: times a day (or a week, or a month), times of day, as needed, once
 * only. Null when any word is not understood, so that nothing is guessed. How long ("x5/7") and with food ("pc") are
 * not how often, and are left aside.
 */
export function frequencyMeaning(value) {
  let text = normText(value).replace(/(?<=[a-z])\.(?=[a-z]|\s|$)/g, '').replace(/[()]/g, ' ')
    .replace(/\b([a-z]) ([a-z])(?: ([a-z]))?\b/g, (letters) => letters.replace(/ /g, ''));
  if (!text) return null;
  const take = (pattern) => {
    const match = pattern.exec(text);
    if (match) text = `${text.slice(0, match.index)} ${text.slice(match.index + match[0].length)}`;
    return match;
  };
  take(/\b(?:x|for)\s*\d+\s*(?:\/\s*\d+|days?|weeks?|wks?|months?)(?![a-z])/);
  take(/(?<![\d/])\d+\s*\/\s*(?:7|52|12)(?!\d)/);
  take(/\b(?:ac|pc|cc|(?:before|after|with) (?:meals?|food))\b/);
  const prn = Boolean(take(/\b(?:prn|sos|(?:as|when|if) (?:needed|required))\b/));
  const stat = Boolean(take(/\b(?:stat|immediately|at once|now|single dose|once only)\b/));
  let rate = null;
  const rates = [];
  let match;
  while ((match = take(/\b(?:every other day|alternate days?|alt days?|eod)\b/))) rates.push('1/2day');
  while ((match = take(new RegExp(`(?:\\bevery |\\bq)?\\s*(?<![\\d.])(\\d{1,2})(?:\\s*(?:-|to)\\s*(\\d{1,2}))?\\s*${HOURS}(?![a-z])`)))) {
    const hours = Number(match[1]);
    if (hours === 0) return null;
    if (match[2]) rates.push(`every ${hours}-${Number(match[2])}h`);
    else rates.push(24 % hours === 0 ? `${24 / hours}/day` : hours % 24 === 0 ? `1/${hours / 24}day` : `every ${hours}h`);
  }
  while ((match = take(new RegExp(`\\b${COUNT}\\s*(?:x|times?)?\\s*(?:/|a |per |every |each )?\\s*(daily|day|weekly|week|monthly|month)\\b`)))) {
    rates.push(`${COUNT_WORDS[match[1]] ?? Number(match[1])}/${PER[match[2]]}`);
  }
  while ((match = take(/\b(?:x\s*(\d{1,2})\s*(?:\/|a |per )?\s*(?:daily|day))\b/))) rates.push(`${Number(match[1])}/day`);
  while ((match = take(/\b(weekly|every week|monthly|every month)\b/))) rates.push(match[1].includes('week') ? '1/week' : '1/month');
  while ((match = take(/\b(?:every day|daily|od|qd|bd|bid|tds|tid|qds|qid)\b/))) rates.push(`${CODES[match[0]]}/day`);
  if (new Set(rates).size > 1) return null;
  rate = rates[0] ?? null;
  const at = TIMES_OF_DAY.filter(([, pattern]) => take(pattern)).map(([name]) => name);
  if (at.length === 1) take(/\bonce\b/);
  if (/[^\s,&+;.-]/.test(text.replace(/\band\b/g, ' '))) return null;
  if (at.length > 0) rate ??= `${at.length}/day`;
  if (rate === null && !prn && !stat) return null;
  // "Morning and night" says no more than "twice a day"; "at night" does say more than "once a day".
  const times = at.length > 1 && rate === `${at.length}/day` ? '' : at.join('+');
  return [rate ?? '', times, prn ? 'as needed' : '', stat ? 'once only' : ''].join('|');
}

const bareText = (value) => normText(value).replace(/[.\s]/g, '');

function compareFrequency(read, paper) {
  if (bareText(read) === bareText(paper)) return 'same';
  if (normFrequency(read) === normFrequency(paper)) return 'spelling';
  const got = frequencyMeaning(read);
  const want = frequencyMeaning(paper);
  if (got === null || want === null) return 'not_comparable';
  return got === want ? 'spelling' : 'wrong';
}

// ----- The dose as a whole -----

const blank = (text) => text.trim() === '';

/** A field's words with the dose amounts taken out (units a dose is given in only: "8 hrly" stays how often). */
function withoutAmounts(text) {
  const all = amountsIn(text);
  const doses = all.amounts.filter((amount) => amount.parts.some((part) => part.kind !== null));
  if (doses.length === 0) return { amounts: [], garbled: false, rest: text };
  const units = [...UNITS.keys()].filter((unit) => unit !== '%').join('|');
  const rest = plainNumbers(text).replace(new RegExp(`(?<![\\w.])\\d+(?:\\.\\d+)?(?:\\s*[/+-]\\s*\\d+(?:\\.\\d+)?)*\\s*(?:${units}|%)(?![a-z])`, 'g'), ' ');
  return { amounts: doses, garbled: false, rest: rest.replace(/\s+/g, ' ').trim() };
}

function parts(fields) {
  const strengthText = mainReading(fields.strength).text;
  const frequencyText = mainReading(fields.frequency).text;
  const inStrength = amountsIn(strengthText);
  const inFrequency = withoutAmounts(frequencyText);
  // The amount written into both fields ("5mg" and "5mg od") is one amount.
  const added = inFrequency.amounts.filter((amount) => !inStrength.amounts.some((other) => compareAmount(amount, other) === 'equal'));
  // How often written into the strength ("5mg tds") while how often is empty.
  const often = blank(frequencyText) && !blank(strengthText) && frequencyMeaning(inStrength.rest) !== null ? inStrength.rest : null;
  return { strengthText, amounts: { amounts: [...inStrength.amounts, ...added], garbled: inStrength.garbled },
    frequencyText: often ?? inFrequency.rest, amountInFrequency: added.length > 0, oftenInStrength: often !== null };
}

/**
 * Compares the strength and how often of a reading with the paper's. `moved` is true when the reading put one of them
 * in the other's field and the paper did not; the amounts are compared wherever they stand.
 * emptyStrengthAccepted: the paper's strength is a mixture's measured dose, which may be left empty (README).
 */
export function compareDose(readFields, paperFields, { emptyStrengthAccepted = false } = {}) {
  const read = parts(readFields);
  const paper = parts(paperFields);
  const statesNone = (side) => blank(side.strengthText) && side.amounts.amounts.length === 0;
  let strength;
  if (statesNone(read) && statesNone(paper)) strength = 'none';
  else if (statesNone(read)) strength = emptyStrengthAccepted ? 'same' : 'left_out';
  else if (statesNone(paper)) strength = 'invented';
  else if (!read.amountInFrequency && !paper.amountInFrequency
    && normStrength(read.strengthText) === normStrength(paper.strengthText)) strength = 'same';
  else if (read.amounts.amounts.length === 0 || paper.amounts.amounts.length === 0) strength = 'not_comparable';
  else {
    const amounts = compareAmounts(read.amounts, paper.amounts);
    const written = (side) => side.amounts.amounts.map((amount) => amount.written).sort().join(' ');
    strength = amounts === 'equal' ? (written(read) === written(paper) ? 'same' : 'spelling')
      : amounts === 'left_out' ? 'left_out' : amounts === 'maybe' ? 'not_comparable' : 'wrong';
  }
  let frequency;
  if (blank(read.frequencyText) && blank(paper.frequencyText)) frequency = 'none';
  else if (blank(read.frequencyText)) frequency = 'left_out';
  else if (blank(paper.frequencyText)) frequency = 'invented';
  else frequency = compareFrequency(read.frequencyText, paper.frequencyText);
  const moved = (read.amountInFrequency && !paper.amountInFrequency) || (read.oftenInStrength && !paper.oftenInStrength);
  return { strength, frequency, moved };
}

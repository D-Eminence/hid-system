// Names the worker's own lists put on an item. On a page read from its picture the worker shows a listed medicine in its
// list spelling ("Ferrous sulfate" for a written "Ferrous sulphate", "Flagyl? (metronidazole)") and adds the listed
// name after a diagnosis or a lab test ("HTN? (Hypertensive diseases)"): services/ocr-worker/src/reading/hard-page.ts
// (drugDisplay, groundName). The worker's own lists and matching decide here what it can add; a bracket alone never does.
import { existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { DEFAULT_WORKER_DIR, KitError } from './kit.mjs';
import { FORM_WORDS, FREQUENCY_TABLE, onPage, tokenMatches, tokens } from './normalise.mjs';

/** The field of each kind that the worker holds to a list. */
export const LISTED_FIELD = { medicine: 'name', diagnosis: 'name', lab_result: 'test' };
/** The reason the worker gives every item it builds from the picture, and only there does it use the lists. */
const FROM_PICTURE = 'best_guess_from_picture';
/** The most words of the paper one listed name may stand for. */
const MAX_WORDS = 8;

let matchers = null;
/** The worker's own matching: a name as read to {shown, target}, or null where no listed name is meant. */
export function loadListNames(workerDir = DEFAULT_WORKER_DIR) {
  if (matchers) return matchers;
  const reading = path.join(workerDir, 'dist', 'reading');
  if (!existsSync(path.join(reading, 'drug-list.js'))) {
    throw new KitError('WORKER_NOT_BUILT', 'build services/ocr-worker first (npm ci && npm run build): the score uses its lists of names');
  }
  const require = createRequire(import.meta.url);
  const { matchDrugName } = require(path.join(reading, 'drug-list.js'));
  const { matchDiagnosisName } = require(path.join(reading, 'diagnosis-list.js'));
  const { matchLabTestName } = require(path.join(reading, 'lab-list.js'));
  const seen = new Map();
  const remembered = (kind, match) => (text) => {
    const at = `${kind}|${text}`;
    if (!seen.has(at)) seen.set(at, match(text));
    return seen.get(at);
  };
  const titled = (match) => (text) => { const found = match(text); return found && { shown: bare(found.display), target: found.title }; };
  matchers = {
    medicine: remembered('medicine', (text) => {
      const found = matchDrugName(text);
      return found && { shown: bare(found.display), target: `${found.brand ?? ''}|${found.generic}` };
    }),
    diagnosis: remembered('diagnosis', titled(matchDiagnosisName)),
    lab_result: remembered('lab_result', titled(matchLabTestName)),
  };
  return matchers;
}

/** A shown name without its "?" marks, for comparing: case and spacing aside. */
const bare = (text) => String(text ?? '').replace(/\?/g, '').replace(/\s+/g, ' ').trim().toLowerCase();

/** A text for comparing where things stand: "?" marks, case and every space aside. */
const packed = (text) => bare(text).replace(/ /g, '');

/** Every run of up to MAX_WORDS whole words of a text, as written ("MP+" keeps its "+"), with the text before it. */
function runs(text) {
  const written = String(text ?? '').normalize('NFKC');
  const words = [...written.matchAll(/[\p{L}\p{N}]+\+*/gu)].map((word) => [word.index, word.index + word[0].length]);
  return words.flatMap(([start], first) => words.slice(first, first + MAX_WORDS)
    .map(([, end]) => ({ words: written.slice(start, end), before: written.slice(0, start) })));
}

/** What may stand before the name on its line, for each kind; anything else there is taken as part of the name. */
const LEAD_IN = {
  diagnosis: new RegExp('^\\s*(?:(?:(?:(?:final|working|provisional)\\s+)?diagnosis|dx|impression|hx|pmh|fhx)(?:\\s*:|\\s)'
    + '|(?:past history of|no evidence of|query)\\s)?[\\s?]*', 'i'),
  medicine: new RegExp(`^\\s*(?:\\d+[.)]\\s*)?(?:(?:${[...FORM_WORDS].join('|')})\\b[.\\s]*)*`, 'i'),
  lab_result: /^\s*/,
};
/** The only words that may stand after the name: a medicine's strength, route, how often and how long; a test's result. */
const AFTER_NAME = {
  medicine: new Set([...FORM_WORDS, ...Object.values(FREQUENCY_TABLE).flat().flatMap(tokens), ...tokens('b.d.s t.d.s q.d.s h.s'),
    'mg', 'mcg', 'g', 'gm', 'ml', 'l', 'iu', 'units', 'puff', 'puffs', 'x', 'for', 'days', 'weeks', 'given', 'stopped']),
  lab_result: new Set(['g', 'mg', 'ng', 'mmol', 'umol', 'iu', 'miu', 'dl', 'l', 'ml', 'ul', 'mm', 'hr', 'x', 'h', 'positive', 'negative',
    've', 'reactive', 'not', 'seen', 'nil']),
};
/** Headings that stand on a line of their own, never part of a name. */
const HEADINGS = new Set(['rx', 'haematology', 'blood sugar', 'results', 'lab results', 'investigations']);

/**
 * The whole name a line gives, or null where the line holds anything that may belong to the name or that is not known:
 * - a diagnosis: all of the line after its lead-in, which must be there;
 * - a medicine: from after the list number and form to the first number, with only AFTER_NAME words from there on and no "+";
 * - a lab test: all of the line before the colon (or, without one, the first number), then a result: numbers, "+" and
 *   AFTER_NAME words.
 */
function wholeName(kind, line) {
  const text = line.normalize('NFKC');
  const lead = LEAD_IN[kind].exec(text)[0];
  const start = lead.length;
  const leads = lead.trim() !== '';
  if (kind === 'diagnosis') return leads ? { name: text.slice(start), leads, ends: true } : null;
  const rest = text.slice(start);
  const colon = kind === 'lab_result' ? rest.indexOf(':') : -1;
  const end = colon >= 0 ? colon : rest.search(/(?<=\s)[<>]?\d/);
  if (end <= 0) return null;
  const after = tokens(rest.slice(end));
  const plus = /[+&]/.test(rest.slice(end));
  if (kind === 'medicine' ? plus : after.length === 0 && !plus) return null;
  if (!after.every((word) => /\d/.test(word) || AFTER_NAME[kind].has(word))) return null;
  return { name: rest.slice(0, end), leads, ends: false };
}

/**
 * Whether the name may be longer than its stretch of the paper shows. One of these is enough: a longer run of words holding
 * it gives another listed name; the name starts (or ends) its line and
 * - with the line above (or below) it gives another listed name;
 * - that line is only one or two words that are no listed name, heading or diagnosis with a lead-in of its own;
 * - its line (or the line below) starts with a word in small letters.
 * Brackets, dashes and other marks around a line's words don't change this; a line that ends with a colon is a heading.
 */
function mayBeLonger(whole, target, { text, above, below }, match) {
  const gives = (words) => { const found = match(words); return found !== null && found.target !== target; };
  const inside = packed(whole.name);
  const longer = (around) => runs(around).some(({ words }) => packed(words) !== inside && packed(words).includes(inside) && gives(words));
  const fewWords = (line) => /^[^\p{L}\p{N}]*\p{L}+(?:[\s,-]+\p{L}+)?[^\p{L}\p{N}:]*$/u.test(line) && match(line) === null
    && !HEADINGS.has(bare(line)) && LEAD_IN.diagnosis.exec(line)[0].trim() === '';
  const small = (line) => /^[^\p{L}\p{N}]*\p{Ll}+(?![\p{L}\p{N}])/u.test(line);
  if (longer(text)) return true;
  if (!whole.leads && above !== undefined && (small(text) || fewWords(above) || longer(`${above} ${whole.name}`))) return true;
  return whole.ends && below !== undefined && (small(below) || fewWords(below) || longer(`${whole.name} ${below}`));
}

/** The stretches the item's own words stand on: the shortest ones, of up to three lines, that hold them. */
function stretchesOf(asWritten, lines) {
  for (let size = 1; size <= 3; size += 1) {
    const found = lines.map((_, start) => ({ text: lines.slice(start, start + size), above: lines[start - 1], below: lines[start + size] }))
      .filter(({ text }) => onPage(asWritten, text, size));
    if (found.length > 0) return found.map((stretch) => ({ ...stretch, text: stretch.text.join(' ') }));
  }
  return [];
}

/** Whether these words are the whole name on a stretch of the paper, standing there for the same listed name. */
function isWholeName(kind, words, target, stretch, match) {
  const whole = wholeName(kind, stretch.text);
  if (whole === null || match(whole.name)?.target !== target) return false;
  const [read, written] = [tokens(words), tokens(whole.name)];
  return read.length === written.length && read.every((word, index) => tokenMatches(word, written[index]))
    && !mayBeLonger(whole, target, stretch, match);
}

/**
 * Whether the worker's shown text has the name where these words stand in the item's `asWritten`: after the same words as
 * there, and nowhere else. A name without a bracket may also be left there as written. (What the worker adds for a name the
 * reader itself gave stands at the end of the shown text, after the words as written.)
 */
function standsInPlace(name, run, plain) {
  const shown = packed(plain);
  const before = packed(run.before);
  const there = [name, ...(name.endsWith(')') ? [] : [run.words])].map((text) => before + packed(text))
    .find((text) => shown.startsWith(text));
  return there !== undefined && !shown.slice(there.length).includes(packed(name));
}

/**
 * The words, as the item gives them, that the worker's list turned into the item's name, or null where that is not
 * certain. All of these must hold:
 * - the worker built the item from the picture;
 * - the name is exactly what the worker's list shows for words in the item's own `asWritten`;
 * - on every place of the paper where `asWritten` stands, those words are the whole name (wholeName) and the list gives the
 *   same medicine, condition or test for it;
 * - the name stands in the worker's shown text in the place of those words (standsInPlace).
 * An "(or ...)" is another reading, not a list name, and is never one of these.
 */
export function wordsBehindListName(item, lines) {
  const name = bare(item.fields?.[LISTED_FIELD[item.kind]]);
  if (!name || !item.checkReasons?.includes(FROM_PICTURE)) return null;
  const match = loadListNames()[item.kind];
  const paper = stretchesOf(item.asWritten, lines);
  if (paper.length === 0) return null;
  const run = runs(item.asWritten).find((candidate) => {
    const found = match(candidate.words);
    return found?.shown === name && standsInPlace(name, candidate, item.plain)
      && paper.every((stretch) => isWholeName(item.kind, candidate.words, found.target, stretch, match));
  });
  return run?.words ?? null;
}

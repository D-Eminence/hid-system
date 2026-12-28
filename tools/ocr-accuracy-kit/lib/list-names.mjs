// Names the worker's own lists put on an item. On a page read from its picture the worker shows a listed medicine in its
// list spelling ("Ferrous sulfate" for a written "Ferrous sulphate", "Flagyl? (metronidazole)") and adds the listed
// name after a diagnosis or a lab test ("HTN? (Hypertensive diseases)"): services/ocr-worker/src/reading/hard-page.ts
// (drugDisplay, groundName). The worker's own lists and matching decide here what it can add; a bracket alone never does.
import { existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { DEFAULT_WORKER_DIR, KitError } from './kit.mjs';
import { onPage } from './normalise.mjs';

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

/** Every run of up to MAX_WORDS whole words of a text, as written ("MP+" keeps its "+"). */
function runs(text) {
  const written = String(text ?? '').normalize('NFKC');
  const words = [...written.matchAll(/[\p{L}\p{N}]+\+*/gu)].map((word) => [word.index, word.index + word[0].length]);
  return words.flatMap(([start], first) => words.slice(first, first + MAX_WORDS).map(([, end]) => written.slice(start, end)));
}

/** The lines the item's own words stand on: the shortest stretches of up to three lines that hold them. */
function linesOf(asWritten, lines) {
  for (let size = 1; size <= 3; size += 1) {
    const found = lines.map((_, start) => lines.slice(start, start + size)).filter((stretch) => onPage(asWritten, stretch, size));
    if (found.length > 0) return found.map((stretch) => stretch.join(' '));
  }
  return [];
}

/**
 * The words, as the item gives them, that the worker's list turned into the item's name, or null where the name is not
 * the worker's doing. All of these must hold:
 * - the worker built the item from the picture;
 * - the name is exactly what the worker's list shows for words in the item's own `asWritten`;
 * - the paper, where those words stand, names the same listed medicine, condition or test;
 * - a listed name in brackets stands in the worker's shown text straight after those words, where the worker puts it.
 *   (A bracket the reader itself wrote is added at the end of that text, or not shown in it.)
 * An "(or ...)" is another reading, not a list name, and is never one of these.
 */
export function wordsBehindListName(item, lines) {
  const name = bare(item.fields?.[LISTED_FIELD[item.kind]]);
  if (!name || !item.checkReasons?.includes(FROM_PICTURE)) return null;
  const match = loadListNames()[item.kind];
  const bracket = name.endsWith(')') ? name.indexOf(' (') : -1;
  if (bracket > 0) {
    const shown = bare(item.plain);
    const before = name.slice(0, bracket);
    const first = [...shown.matchAll(/[\p{L}\p{N}]+/gu)].map((word) => word.index).find((at) => shown.startsWith(before, at)
      && !/^[\p{L}\p{N}]/u.test(shown.slice(at + before.length)));
    if (first === undefined || !shown.startsWith(name, first)) return null;
  }
  const paper = linesOf(item.asWritten, lines);
  for (const words of runs(item.asWritten)) {
    const found = match(words);
    if (found?.shown === name && paper.some((text) => runs(text).some((run) => match(run)?.target === found.target))) return words;
  }
  return null;
}

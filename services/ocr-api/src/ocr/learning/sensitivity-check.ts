/**
 * The sensitive-class check of a whole reading or review, a few milliseconds at a time (second database review of the
 * pull request, 2026-12-28: a review of 100 items held the whole service for seconds). Every text is looked at, in
 * pieces, and other requests run in between. There is no short cut that leaves a text out: a review too large to look
 * at in full is not clean, so nothing of it is recorded.
 */
import { pageTexts, readingWasLoaded } from './learning';
import { textsOf, valueIsSensitive } from './sensitive-classes';

/** How long the check runs before it lets other requests in. */
export const CHECK_SLICE_MS = 4;
/** The most text one check looks at: far more than a request body (512 KB) and a long reading together. */
export const MAX_CHECK_CHARACTERS = 4_000_000;
/** The most texts one check looks at. */
export const MAX_CHECK_TEXTS = 400_000;
/** Longer texts are looked at in pieces, cut at white space, each beginning this far before the last one ended. */
const PIECE = 2_000;
const OVERLAP = 200;

/** Lets other requests run whenever this one has had its slice. */
export class Pacer {
  private since = performance.now();
  constructor(private readonly slice = CHECK_SLICE_MS) {}
  async pause(): Promise<void> {
    if (performance.now() - this.since < this.slice) return;
    await new Promise<void>((resolve) => { setImmediate(resolve); });
    this.since = performance.now();
  }
}

/** A text in pieces no longer than PIECE, each cut at white space where there is any near its end. */
export function* pieces(text: string): Generator<string> {
  let from = 0;
  while (text.length - from > PIECE) {
    let end = from + PIECE;
    for (let at = end; at > end - OVERLAP; at -= 1) if (/\s/.test(text.charAt(at))) { end = at; break; }
    yield text.slice(from, end);
    let next = end - OVERLAP;
    for (let at = next; at > next - OVERLAP; at -= 1) if (/\s/.test(text.charAt(at))) { next = at; break; }
    from = next;
  }
  yield text.slice(from);
}

export type Sensitivity = 'clean' | 'sensitive' | 'too_large';

/** Whether any text in these values touches a sensitive class; too_large when not all of it could be looked at. */
export async function sensitivityOf(values: Iterable<unknown>, pacer = new Pacer()): Promise<Sensitivity> {
  const seen = new Set<string>();
  let characters = 0;
  let texts = 0;
  for (const value of values) {
    for (const text of textsOf(value)) {
      texts += 1;
      if (texts > MAX_CHECK_TEXTS) return 'too_large';
      if (texts % 64 === 0) await pacer.pause();
      if (seen.has(text)) continue;
      seen.add(text);
      characters += text.length;
      if (characters > MAX_CHECK_CHARACTERS) return 'too_large';
      for (const piece of pieces(text)) {
        if (valueIsSensitive(piece)) return 'sensitive';
        await pacer.pause();
      }
    }
  }
  return 'clean';
}

const records = (list: unknown): Record<string, unknown>[] => (Array.isArray(list) ? list : [])
  .filter((entry): entry is Record<string, unknown> => typeof entry === 'object' && entry !== null);
const oneLine = (...parts: unknown[]): string =>
  parts.filter((part) => typeof part === 'string' || typeof part === 'number').join(' ');

/**
 * Each laboratory line as one text, its test with its result: "Hb" and "AS", or "Viral" and "load 20", say nothing apart.
 * Of a reading's items (as read) and of a review's observations (as saved).
 */
export function labLines(items: unknown, observations?: unknown): string[] {
  return [
    ...records(records(items).map((item) => item.fields)).map((read) => oneLine(read.test, read.value, read.unit)),
    ...records(observations).flatMap((saved) =>
      [oneLine(saved.testName, saved.valueText), oneLine(saved.testName, saved.value, saved.unit)]),
  ];
}

/** The laboratory lines of what a review saved: the fields it accepted and the payload it validated. */
export function savedLabLines(...saved: unknown[]): string[] {
  return records(saved).flatMap((part) => labLines(part.items, part.observations));
}

/**
 * The laboratory lines the corrections make: each test an item was read, accepted or corrected with beside each of its
 * results. 0174 keeps a correction's own new value where the accepted fields do not have that field of the item, so "AS"
 * may be in the corrections alone. Of several corrections of one field the first counts, as in 0174.
 */
export function correctedLabLines(corrections: unknown, payload: unknown, accepted: unknown): string[] {
  const corrected = new Map<unknown, { test?: unknown; result?: unknown }>();
  for (const { itemId, field, newValue, correctedValue } of records(corrections)) {
    if (typeof itemId !== 'string' || (field !== 'test' && field !== 'result')) continue;
    const line = corrected.get(itemId) ?? {};
    if (!Object.hasOwn(line, field)) line[field] = newValue ?? correctedValue;
    corrected.set(itemId, line);
  }
  if (corrected.size === 0) return [];
  const byItem = (list: unknown, key: string) =>
    new Map(records(list).reverse().map((entry) => [entry[key], entry] as const));
  const [read, saved] = [byItem(readingWasLoaded(payload) ? payload.items : [], 'id'), byItem(records([accepted])[0]?.observations, 'itemId')];
  return [...corrected].flatMap(([itemId, line]) => {
    const [asRead, asSaved] = [records([read.get(itemId)?.fields])[0] ?? {}, saved.get(itemId) ?? {}];
    const results = [line.result, oneLine(asRead.value, asRead.unit), asSaved.valueText, oneLine(asSaved.value, asSaved.unit)];
    return [line.test, asRead.test, asSaved.testName].flatMap((test) => results.map((result) => oneLine(test, result)));
  });
}

/** The parts of a reading the check looks at: its items, whole and each lab line as one text, and the text of its pages. */
export function readingParts(payload: unknown): unknown[] {
  return readingWasLoaded(payload) ? [payload.items, labLines(payload.items), pageTexts(payload)] : [];
}

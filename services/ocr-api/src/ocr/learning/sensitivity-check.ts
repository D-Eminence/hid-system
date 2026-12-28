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

/** Each laboratory line as one text, the test with its result: a word and an answer may say nothing apart. */
export function labLines(items: unknown, observations: unknown): string[] {
  const records = (list: unknown) => (Array.isArray(list) ? list : [])
    .filter((entry): entry is Record<string, unknown> => typeof entry === 'object' && entry !== null);
  const line = (...parts: unknown[]) => parts.filter((part) => typeof part === 'string').join(' ');
  return [
    ...records(records(items).map((item) => item.fields)).map((read) => line(read.test, read.value, read.unit)),
    ...records(observations).flatMap((saved) =>
      [line(saved.testName, saved.valueText), line(saved.testName, saved.value, saved.unit)]),
  ];
}

/** The parts of a reading the check looks at: its items, whole and each lab line as one text, and its pages' text. */
export function readingParts(payload: unknown): unknown[] {
  return readingWasLoaded(payload) ? [payload.items, labLines(payload.items, []), pageTexts(payload)] : [];
}

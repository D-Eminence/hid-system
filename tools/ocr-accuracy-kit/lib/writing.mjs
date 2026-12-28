// Handwritten or typed, decided line by line from the answer key's own "handwritten" flag (never from the reader's
// guess, and never from the document's difficulty alone: a printed form filled in by hand holds both).
import { overlap } from './normalise.mjs';

/** 'not_stated' is an item whose lines carry no flag (a set labelled without it): never guessed. */
export const WRITING = ['handwritten', 'typed', 'not_stated'];

export function keyBox(key, item) {
  const lines = key.text[item.page - 1]?.lines ?? [];
  const boxes = item.lines.map((n) => lines[n - 1]?.box).filter(Boolean);
  if (boxes.length === 0) return null;
  const left = Math.min(...boxes.map((b) => b.left));
  const top = Math.min(...boxes.map((b) => b.top));
  const right = Math.max(...boxes.map((b) => b.left + b.width));
  const bottom = Math.max(...boxes.map((b) => b.top + b.height));
  return { left, top, width: right - left, height: bottom - top };
}

function sharedArea(a, b) {
  if (!a || !b) return 0;
  const width = Math.min(a.left + a.width, b.left + b.width) - Math.max(a.left, b.left);
  const height = Math.min(a.top + a.height, b.top + b.height) - Math.max(a.top, b.top);
  return width <= 0 || height <= 0 ? 0 : width * height;
}

/** Intersection over the smaller box: 1 when one box lies inside the other. */
export function boxOverlap(a, b) {
  const shared = sharedArea(a, b);
  if (shared === 0) return 0;
  const smaller = Math.min(a.width * a.height, b.width * b.height);
  return smaller > 0 ? shared / smaller : 0;
}

function writingOfLines(lines) {
  const flags = lines.map((line) => line?.handwritten);
  if (flags.includes(true)) return 'handwritten';
  return flags.length > 0 && flags.every((flag) => flag === false) ? 'typed' : 'not_stated';
}

/** An answer-key item: handwritten when any line it is written on is. */
export const writingOfKeyItem = (key, item) => writingOfLines(item.lines.map((n) => key.text[item.page - 1]?.lines[n - 1]));

/**
 * A produced item: that of the key item it was paired with; else of the key line it lies on, or whose words it shares;
 * else of the page's items when they are all the same; else not stated.
 */
export function writingOfReadItem(key, item, pairedWith) {
  if (pairedWith) return writingOfKeyItem(key, pairedWith);
  const lines = key.text[item.page - 1]?.lines ?? [];
  const best = (score) => lines.map((line) => ({ line, value: score(line) })).sort((a, b) => b.value - a.value)[0];
  const place = best((line) => sharedArea(item.box, line.box));
  if (place?.value > 0) return writingOfLines([place.line]);
  const words = best((line) => overlap(item.asWritten, line.text));
  if (words?.value >= 0.5) return writingOfLines([words.line]);
  const onPage = new Set(key.items.filter((other) => other.page === item.page).map((other) => writingOfKeyItem(key, other)));
  return onPage.size === 1 ? [...onPage][0] : 'not_stated';
}

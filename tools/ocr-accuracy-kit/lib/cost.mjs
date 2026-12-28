// What a run costs: the estimate before it, the recorded cost after it, and the spending record that lets run.mjs
// stop at a limit. Nothing here calls a service. All amounts are US dollars.
//
// The estimate follows the worker's own reading path page by page (services/ocr-worker/src/reading/reader.ts):
// - every page with text: one first pass (text only);
// - a page the first pass flags, in a single-page PNG or JPEG: two hard-page reads with the picture when the flag is
//   handwriting or low confidence, otherwise one image re-read;
// - a flagged page of a PDF: one text re-read (no picture is sent for a PDF);
// - a page whose first pass gave no answer: one text re-read, then, for a PNG or JPEG, one last-resort image read.
// The size of the text is measured from the answer keys and the worker's real prompt; how many pages are flagged and
// how much the model thinks are assumptions (SCENARIOS), so the result is a range, not one number.
import { appendFileSync, existsSync, readFileSync } from 'node:fs';
import { handwritingOf, modelItemFromKey } from './fake.mjs';

/** When the Anthropic prices and rules below were last read on platform.claude.com (pricing, vision, prompt caching). */
export const PRICES_CHECKED = '2026-12-28';
/**
 * Textract, first million pages a month. 'text' was seen on 2026-12-28 only as a search result for US West (Oregon);
 * the price in Ireland (eu-west-1) and the 'layout' price are planning figures, not checked on the AWS page.
 */
export const TEXTRACT_PER_1000_PAGES = { text: 1.5, layout: 4.0 };
/** Per million tokens, before US_ONLY. */
export const MODEL_PRICES = {
  'claude-sonnet-5-5': { input: 2, output: 10 },
  'claude-opus-5-5': { input: 4, output: 20 },
};
const FALLBACK_PRICE = MODEL_PRICES['claude-opus-5-5'];
/** For both models above: a cache read costs 0.05x the input price, a 5-minute cache write 1.25x. */
export const CACHE_READ = 0.05;
export const CACHE_WRITE = 1.25;
/** Every request the worker sends asks for US-only processing (inference_geo "us"): 1.1x on every token price. */
export const US_ONLY = 1.1;

/** The worker's default model (services/ocr-worker/src/config.ts) for the first pass and the re-reads. */
export const DEFAULT_MODEL = 'claude-opus-5-5';
/** The worker's default output caps: OCR_AI_MAX_TOKENS, OCR_AI_HARD_PAGE_MAX_TOKENS (one whole read), last resort. */
export const DEFAULT_CAPS = { call: 64_000, hardRead: 32_000, lastResort: 16_000 };

export function priceOf(model) {
  return MODEL_PRICES[model] ?? FALLBACK_PRICE;
}

/** The price of recorded token usage, US-only processing included. */
export function usageCost(model, usage) {
  const price = priceOf(model);
  return US_ONLY * (usage.inputTokens * price.input + usage.outputTokens * price.output
    + usage.cacheReadInputTokens * price.input * CACHE_READ
    + usage.cacheCreationInputTokens * price.input * CACHE_WRITE) / 1e6;
}

export function textractCost(pages, features = 'text') {
  return pages * TEXTRACT_PER_1000_PAGES[features] / 1000;
}

/**
 * Characters of the worker's fixed text (src/reading/prompt.ts and zoom.ts), so the estimate runs without building
 * the worker. test/cost.test.mjs compares every number with the built worker.
 */
export const PROMPT_CHARS = { system: 4_978, textSchema: 1_995, imageSchema: 2_194, hardSchema: 2_977, zoomTool: 1_246,
  pageMessage: 48, imageMessage: 1_649, hardMessage: 8_568 };
/** Tokens the API adds when a tool is offered (Anthropic's pricing page, the default model). */
const TOOL_SYSTEM_TOKENS = 286;
/** The kit's pictures: 1240 x 1754 pixels, under the size at which the API shrinks a picture. */
export const PICTURE = { width: 1240, height: 1754 };
/** One token for each 28 x 28 pixel square: 2,835 for a kit page. */
export const PICTURE_TOKENS = Math.ceil(PICTURE.width / 28) * Math.ceil(PICTURE.height / 28);

/**
 * The three sets of assumptions. Nobody has measured these on the kit's pages; one live hard page is the only check.
 * - charsPerToken: Anthropic gives no figure. 2.7 is the common 3.5 for English less the "approximately 30% more
 *   tokens" its pricing page gives for these models; the true value may be a quarter higher or lower.
 * - lowConfidence: share of pages, by difficulty, with a line the text service reads below 0.80 confidence.
 * - otherFlag: share of the remaining pages flagged for another reason.
 * - noAnswer: share of pages whose first pass gives no answer.
 * - thinking (output tokens before the answer): first pass and single re-reads; one whole hard-page read.
 * - zoomTurns, crops, cropTokens: closer looks at the picture in one hard-page read.
 * - cachedShare: share of requests that find the fixed prompt in the cache.
 * - retries: extra cost of requests sent again after a failure.
 */
export const SCENARIOS = {
  low: { charsPerToken: 3.5, otherFlag: 0.05, noAnswer: 0, thinking: 300, hardThinking: 1_500, zoomTurns: 0, crops: 0,
    cropTokens: 0, cachedShare: 1, retries: 0,
    lowConfidence: { clean_typed: 0, faint_scan: 0.05, skewed_noisy_scan: 0.1, handwritten: 0.3, handwritten_noisy: 0.6 } },
  likely: { charsPerToken: 2.7, otherFlag: 0.2, noAnswer: 0.01, thinking: 1_200, hardThinking: 3_200, zoomTurns: 1,
    crops: 3, cropTokens: 1_500, cachedShare: 0.95, retries: 0.02,
    lowConfidence: { clean_typed: 0.05, faint_scan: 0.2, skewed_noisy_scan: 0.4, handwritten: 0.7, handwritten_noisy: 0.9 } },
  high: { charsPerToken: 2.2, otherFlag: 0.5, noAnswer: 0.05, thinking: 5_000, hardThinking: 11_000, zoomTurns: 3,
    crops: 4, cropTokens: 4_784, cachedShare: 0, retries: 0.1,
    lowConfidence: { clean_typed: 0.2, faint_scan: 0.6, skewed_noisy_scan: 0.8, handwritten: 1, handwritten_noisy: 1 } },
};

/**
 * 'handwritten' or 'typed': the two groups the estimate and the sample are split into. A document with any handwritten
 * line is handwritten, as in the score; only where no line of it says is the difficulty used.
 */
export function groupOf(key) {
  return key.text.some((page) => page.lines.some(handwritingOf(key))) ? 'handwritten' : 'typed';
}
/** Whether the worker can send this document's picture: one page, PNG or JPEG. */
export function hasPicture(key) {
  return key.pages === 1 && (key.mediaType === 'image/png' || key.mediaType === 'image/jpeg');
}

/** Characters of the page's lines as the worker sends them, without and with their boxes, and of its answers. */
export function pageChars(key, page) {
  const lines = page.lines.map((line) => ({ id: `p${page.page}-l${line.n}`, text: line.text, confidence: 0.93,
    handwritten: Boolean(line.handwritten) }));
  const pixels = (box) => (box ? { x1: Math.round(box.left * PICTURE.width), y1: Math.round(box.top * PICTURE.height),
    x2: Math.round((box.left + box.width) * PICTURE.width), y2: Math.round((box.top + box.height) * PICTURE.height) } : null);
  const boxed = page.lines.map((line, index) => ({ id: lines[index].id, text: line.text, box: pixels(line.box),
    confidence: 0.93, handwritten: lines[index].handwritten }));
  const items = key.items.filter((item) => item.page === page.page);
  const answer = 200 + items.reduce((sum, item) => sum + JSON.stringify(modelItemFromKey(item)).length + 1, 0);
  const BOX = 48; // "box":{"x1":...}
  const HARD_EXTRAS = 230; // dose, unit, crossed-out writing and the basis of each field
  // Less the "[]" already counted in the fixed messages.
  return { lines: JSON.stringify(lines).length - 2, boxedLines: JSON.stringify(boxed).length - 2, answer,
    imageAnswer: answer + BOX * items.length, hardAnswer: answer + (BOX + HARD_EXTRAS) * items.length };
}

/** What each kind of request costs for one page under one set of assumptions. */
function requestCosts(chars, s, { firstPassModel, rereadModel }) {
  const tokens = (count) => count / s.charsPerToken;
  const cost = (model, { fixed = 0, fresh = 0, written = 0, read = 0, output }) => usageCost(model, {
    inputTokens: fresh, outputTokens: output, cacheReadInputTokens: read + fixed * s.cachedShare,
    cacheCreationInputTokens: written + fixed * (1 - s.cachedShare) });
  const text = (model) => cost(model, { fixed: tokens(PROMPT_CHARS.system + PROMPT_CHARS.textSchema),
    fresh: tokens(PROMPT_CHARS.pageMessage + chars.lines), output: s.thinking + tokens(chars.answer) });
  const image = cost(rereadModel, { fixed: tokens(PROMPT_CHARS.system + PROMPT_CHARS.imageSchema),
    fresh: PICTURE_TOKENS + tokens(PROMPT_CHARS.imageMessage + chars.boxedLines),
    output: s.thinking + tokens(chars.imageAnswer) });
  // One hard-page read: its first turn writes the picture and the message to the cache; every later turn reads them
  // again and writes what the turn before added (its thinking and the enlarged views).
  const fixed = tokens(PROMPT_CHARS.system + PROMPT_CHARS.hardSchema + PROMPT_CHARS.zoomTool) + TOOL_SYSTEM_TOKENS;
  const first = PICTURE_TOKENS + tokens(PROMPT_CHARS.hardMessage + chars.boxedLines);
  const turns = s.zoomTurns + 1;
  const thinkingPerTurn = s.hardThinking / turns;
  let hardRead = 0;
  let context = 0;
  for (let turn = 0; turn < turns; turn += 1) {
    const added = turn === 0 ? first : thinkingPerTurn + s.crops * s.cropTokens / s.zoomTurns;
    hardRead += cost(rereadModel, { ...(turn === 0 ? { fixed } : { read: fixed + context }), written: added,
      output: thinkingPerTurn + (turn === turns - 1 ? tokens(chars.hardAnswer) : 0) });
    context += added;
  }
  return { firstPass: text(firstPassModel), textReread: text(rereadModel), imageReread: image, hardPage: 2 * hardRead };
}

function pageEstimate(key, chars, s, options) {
  const cost = requestCosts(chars, s, options);
  const low = s.lowConfidence[key.difficulty] ?? s.lowConfidence[groupOf(key) === 'handwritten' ? 'handwritten' : 'skewed_noisy_scan'];
  const answered = 1 - s.noAnswer;
  const other = (1 - low) * s.otherFlag;
  const picture = hasPicture(key) && options.imageReread;
  const hardShare = picture && options.hardReads ? answered * low : 0;
  const imageShare = picture ? answered * (low + other) - hardShare : 0;
  const textShare = s.noAnswer + (picture ? 0 : answered * (low + other));
  const again = 1 + s.retries;
  return { firstPass: cost.firstPass * again, hardPages: hardShare * cost.hardPage * again,
    otherRereads: (imageShare * cost.imageReread + textShare * cost.textReread
      + (picture ? s.noAnswer * cost.imageReread : 0)) * again, hardShare, otherShare: imageShare + textShare };
}

/**
 * What a document costs when every request is answered once and uses its whole output cap, on the dearest path the
 * worker allows, with the input of the 'high' assumptions. More input than that, and requests sent again after a
 * failure, are not in it.
 */
function documentCeiling(key, charsOfPages, options) {
  const s = SCENARIOS.high;
  const caps = options.caps;
  const picture = hasPicture(key) && options.imageReread;
  const out = (model, tokens) => usageCost(model, { inputTokens: 0, outputTokens: tokens, cacheReadInputTokens: 0,
    cacheCreationInputTokens: 0 });
  return charsOfPages.reduce((sum, chars) => {
    const input = (cost, model, output) => cost - out(model, output);
    const cost = requestCosts(chars, s, options);
    const answer = (count) => count / s.charsPerToken;
    const text = (model, whole) => input(whole, model, s.thinking + answer(chars.answer)) + out(model, caps.call);
    const first = text(options.firstPassModel, cost.firstPass);
    const reread = text(options.rereadModel, cost.textReread);
    if (!picture) return sum + first + reread;
    const imageInput = input(cost.imageReread, options.rereadModel, s.thinking + answer(chars.imageAnswer));
    const image = imageInput + out(options.rereadModel, caps.call);
    const hard = input(cost.hardPage, options.rereadModel, 2 * (s.hardThinking + answer(chars.hardAnswer)))
      + 2 * out(options.rereadModel, caps.hardRead);
    // Flagged and read with its picture, then both reads declined and the text read again; or no first answer, the
    // text read again, then the last resort.
    return sum + first + reread + Math.max(options.hardReads ? hard : image,
      imageInput + out(options.rereadModel, caps.lastResort));
  }, textractCost(key.pages, options.features));
}

/** What to set aside for a document before it starts: every page flagged, at the 'high' assumptions. */
export function documentReserve(key, options = {}) {
  const all = withDefaults(options);
  const s = { ...SCENARIOS.high, noAnswer: 0, lowConfidence: { [key.difficulty]: 1 } };
  return key.text.reduce((sum, page) => {
    const e = pageEstimate(key, pageChars(key, page), s, all);
    return sum + e.firstPass + e.hardPages + e.otherRereads;
  }, textractCost(key.pages, all.features));
}

function withDefaults(options) {
  return { features: 'text', firstPassModel: DEFAULT_MODEL, rereadModel: DEFAULT_MODEL, imageReread: true, hardReads: true,
    ...options, caps: { ...DEFAULT_CAPS, ...options.caps } };
}

/** Settings of the worker that change what a page costs and that the estimate does not follow. */
const NOT_IN_ESTIMATE = ['OCR_AI_FIRST_PASS_EFFORT', 'OCR_AI_REREAD_EFFORT', 'OCR_AI_HARD_PAGE_EFFORT',
  'OCR_AI_HARD_PAGE_FOLLOWUP_EFFORT', 'OCR_AI_HARD_PAGE_ZOOM', 'OCR_AI_ZOOM_MAX_CALLS', 'OCR_AI_MAX_REREAD_PAGES',
  'OCR_AI_HARD_PAGE_DEADLINE_MS', 'OCR_AI_IMAGE_MASKED_PAGES'];

/** The estimate's options from the environment the worker reads. */
export function optionsFromEnvironment(environment = process.env) {
  const value = (name) => (environment[name] ?? '').trim();
  const cap = (name, fallback) => (Number(value(name)) > 0 ? Number(value(name)) : fallback);
  return withDefaults({ features: value('OCR_TEXTRACT_FEATURES') === 'layout' ? 'layout' : 'text',
    firstPassModel: value('OCR_AI_FIRST_PASS_MODEL') || DEFAULT_MODEL, rereadModel: value('OCR_AI_REREAD_MODEL') || DEFAULT_MODEL,
    imageReread: value('OCR_AI_IMAGE_REREAD') !== 'off', hardReads: value('OCR_AI_HARD_PAGE_READS') !== 'off',
    caps: { call: cap('OCR_AI_MAX_TOKENS', DEFAULT_CAPS.call),
      hardRead: cap('OCR_AI_HARD_PAGE_MAX_TOKENS', DEFAULT_CAPS.hardRead) },
    notes: [...NOT_IN_ESTIMATE.filter((name) => value(name) !== '')
      .map((name) => `${name} is set; the estimate assumes the worker's default for it.`),
    ...['OCR_AI_FIRST_PASS_MODEL', 'OCR_AI_REREAD_MODEL'].filter((name) => value(name) !== '' && !(value(name) in MODEL_PRICES))
      .map((name) => `${name} is a model with no price here; ${DEFAULT_MODEL}'s price is used.`)] });
}

/** Low, likely, high and ceiling for these documents, together and for each group. */
export function estimate(keys, options = {}) {
  const all = withDefaults(options);
  const blank = () => ({ documents: 0, pages: 0, medicines: 0, picturePages: 0, textractUsd: 0, lowUsd: 0, likelyUsd: 0,
    highUsd: 0, ceilingUsd: 0, likelyParts: { firstPassUsd: 0, hardPagesUsd: 0, otherRereadsUsd: 0, hardPages: 0,
      otherRereadPages: 0 } });
  const groups = { handwritten: blank(), typed: blank() };
  for (const key of keys) {
    const group = groups[groupOf(key)];
    const chars = key.text.map((page) => pageChars(key, page));
    const textract = textractCost(key.pages, all.features);
    group.documents += 1;
    group.pages += key.pages;
    group.medicines += key.items.filter((item) => item.kind === 'medicine').length;
    group.picturePages += hasPicture(key) ? 1 : 0;
    group.textractUsd += textract;
    group.ceilingUsd += documentCeiling(key, chars, all);
    for (const name of ['low', 'likely', 'high']) {
      group[`${name}Usd`] += textract;
      for (const page of chars) {
        const e = pageEstimate(key, page, SCENARIOS[name], all);
        group[`${name}Usd`] += e.firstPass + e.hardPages + e.otherRereads;
        if (name !== 'likely') continue;
        group.likelyParts.firstPassUsd += e.firstPass;
        group.likelyParts.hardPagesUsd += e.hardPages;
        group.likelyParts.otherRereadsUsd += e.otherRereads;
        group.likelyParts.hardPages += e.hardShare;
        group.likelyParts.otherRereadPages += e.otherShare;
      }
    }
  }
  const add = (a, b) => Object.fromEntries(Object.keys(a).map((name) =>
    [name, typeof a[name] === 'object' ? add(a[name], b[name]) : a[name] + b[name]]));
  return { ...add(groups.handwritten, groups.typed), groups, options: all };
}

const usd = (value) => `$${value.toFixed(2)}`;

export function formatEstimate(e) {
  const row = (name, g) => `  ${name.padEnd(12)}${String(g.documents).padStart(5)} documents ${String(g.pages).padStart(4)} pages`
    + `  likely ${usd(g.likelyUsd)}  low ${usd(g.lowUsd)}  high ${usd(g.highUsd)}  ceiling ${usd(g.ceilingUsd)}`;
  const p = e.likelyParts;
  const { options } = e;
  return [
    `Cost estimate for ${e.pages} pages (US$; Anthropic prices read ${PRICES_CHECKED}, US-only processing included):`,
    ...(['handwritten', 'typed'].filter((name) => e.groups[name].documents > 0).map((name) => row(name, e.groups[name]))),
    row('all', e),
    `  In the likely figure: Textract (${options.features}) ${usd(e.textractUsd)}; first pass (${options.firstPassModel}) ${usd(p.firstPassUsd)};`
      + ` two reads each of about ${Math.round(p.hardPages)} hard pages (${options.rereadModel}) ${usd(p.hardPagesUsd)};`
      + ` other re-reads of about ${Math.round(p.otherRereadPages)} pages ${usd(p.otherRereadsUsd)}.`,
    `  Only ${e.picturePages} of the ${e.pages} pages can be sent as a picture (single-page PNG or JPEG).`,
    '  Low, likely and high rest on assumptions (lib/cost.mjs, SCENARIOS), not on measurements of these pages.',
    '  Ceiling: every request on the dearest path uses its whole output cap once, with the input of the high figure. It'
      + ' can be passed: more input could add about 5%, and requests sent again after a failure are not in it. Set a'
      + ' spending limit on the API key too.',
    ...(options.notes ?? []).map((note) => `  Note: ${note}`),
  ].join('\n');
}

export const SPEND_FILE = 'spend.jsonl';

/**
 * The money already spent for one results directory, kept in spend.jsonl beside the results: a line when a document
 * starts (with what was set aside for it) and one when it ends (with what it used), failed and repeated documents
 * included. A document that started and never ended (the machine stopped) counts as the amount set aside for it.
 *
 * With a limit: a document starts only while what is spent, plus what is set aside for the documents still being
 * read, plus its own, is within the limit (canStart); and no new request is sent once the recorded use reaches the
 * limit (atLimit). Requests already on their way are finished and paid for.
 */
export class SpendRecord {
  constructor(file, { mode, limitUsd = null }) {
    this.file = file;
    this.mode = mode;
    this.limitUsd = limitUsd;
    this.finishedUsd = 0;
    this.running = new Map();
    this.count = 0;
    this.known = new Set();
    this.newLine = '';
    if (!existsSync(file)) return;
    const text = readFileSync(file, 'utf8');
    if (text !== '' && !text.endsWith('\n')) this.newLine = '\n';
    const open = new Map();
    for (const line of text.split('\n')) {
      let entry;
      try { entry = JSON.parse(line); } catch { continue; } // a line cut short when the machine stopped
      if (entry.mode !== mode) continue;
      this.known.add(entry.docId);
      if (entry.event === 'start') open.set(entry.id, entry.reservedUsd);
      if (entry.event === 'end') { open.delete(entry.id); this.finishedUsd += entry.usd + entry.notReportedUsd; }
    }
    for (const reserved of open.values()) this.finishedUsd += reserved;
  }

  /** A finished result with no line here (made before this record was kept). */
  addEarlier(docId, usdSpent) { if (!this.known.has(docId)) { this.known.add(docId); this.finishedUsd += usdSpent; } }

  spentUsd() { return [...this.running.values()].reduce((sum, run) => sum + run.usd, this.finishedUsd); }
  heldUsd() { return [...this.running.values()].reduce((sum, run) => sum + Math.max(run.usd, run.reservedUsd), this.finishedUsd); }
  canStart(reservedUsd) { return this.limitUsd === null || this.heldUsd() + reservedUsd <= this.limitUsd; }
  atLimit() { return this.limitUsd !== null && this.spentUsd() >= this.limitUsd; }

  start(docId, reservedUsd) {
    this.count += 1;
    const id = `${new Date().toISOString()}-${process.pid}-${this.count}`;
    this.write({ event: 'start', id, docId, mode: this.mode, reservedUsd: round6(reservedUsd) });
    this.known.add(docId);
    this.running.set(id, { usd: 0, reservedUsd });
    return { add: (amount) => { this.running.get(id).usd += amount; },
      end: (status, notReportedUsd = 0) => {
        const { usd: spent } = this.running.get(id);
        this.write({ event: 'end', id, docId, mode: this.mode, status, usd: round6(spent), notReportedUsd: round6(notReportedUsd) });
        this.running.delete(id);
        this.finishedUsd += spent + notReportedUsd;
      } };
  }

  write(entry) { appendFileSync(this.file, this.newLine + JSON.stringify(entry) + '\n'); this.newLine = ''; }
}

function round6(value) { return Math.round(value * 1e6) / 1e6; }

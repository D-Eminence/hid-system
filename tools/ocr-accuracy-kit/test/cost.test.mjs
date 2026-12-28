// The cost estimate, the spending record and the fixed sample, offline. The estimate's numbers about the worker (its
// prompt sizes, page text, picture size and output caps) are compared with the built worker, so they cannot drift.
import assert from 'node:assert/strict';
import { appendFileSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { after, test } from 'node:test';
import { DEFAULT_CAPS, documentReserve, estimate, formatEstimate, groupOf, hasPicture, optionsFromEnvironment, pageChars,
  PICTURE, PICTURE_TOKENS, PROMPT_CHARS, SCENARIOS, SPEND_FILE, SpendRecord, usageCost } from '../lib/cost.mjs';
import { DEFAULT_WORKER_DIR, loadKeys } from '../lib/kit.mjs';
import { CountingPageClient, loadWorker, parseSample, stratifiedSample, workerConfig } from '../run.mjs';

const { keys } = loadKeys();
const reading = (name) => createRequire(path.join(DEFAULT_WORKER_DIR, 'package.json'))(
  path.join(DEFAULT_WORKER_DIR, 'dist', 'reading', name));
const work = mkdtempSync(path.join(tmpdir(), 'ocr-kit-cost-'));
after(() => rmSync(work, { recursive: true, force: true }));
const close = (actual, expected, name) => assert.ok(Math.abs(actual - expected) < 1e-6, `${name}: ${actual} is not ${expected}`);

test('the prompt sizes, picture tokens and output caps are the built worker\'s own', () => {
  const prompt = reading('prompt.js');
  const image = reading('page-image.js');
  const size = (value) => JSON.stringify(value).length;
  assert.deepEqual(PROMPT_CHARS, { system: prompt.SYSTEM_PROMPT.length, textSchema: size(prompt.MODEL_OUTPUT_JSON_SCHEMA),
    imageSchema: size(prompt.MODEL_OUTPUT_IMAGE_JSON_SCHEMA), hardSchema: size(prompt.MODEL_OUTPUT_HARD_PAGE_JSON_SCHEMA),
    zoomTool: size(reading('zoom.js').ZOOM_TOOL), pageMessage: prompt.pageMessage(1, []).length,
    imageMessage: prompt.imagePageMessage(1, [], PICTURE).length, hardMessage: prompt.hardPageMessage(1, [], PICTURE, 4).length });
  const seen = image.resizedSize(PICTURE.width, PICTURE.height, image.imageTierOf('claude-opus-5-5'));
  assert.deepEqual(seen, PICTURE, 'the API does not shrink a kit picture');
  assert.equal(PICTURE_TOKENS, image.imageTokens(seen.width, seen.height));
  const config = workerConfig(loadWorker(), { fake: true });
  assert.deepEqual(DEFAULT_CAPS, { call: config.OCR_AI_MAX_TOKENS, hardRead: config.OCR_AI_HARD_PAGE_MAX_TOKENS,
    lastResort: reading('reader.js').LAST_RESORT_MAX_TOKENS });
});

test('the text of every page is counted exactly as the worker sends it, without and with boxes', () => {
  const prompt = reading('prompt.js');
  for (const key of keys) {
    for (const page of key.text) {
      const lines = page.lines.map((line) => ({ id: `p${page.page}-l${line.n}`, text: line.text, confidence: 0.93,
        handwritten: Boolean(line.handwritten), box: line.box }));
      const chars = pageChars(key, page);
      assert.equal(PROMPT_CHARS.pageMessage + chars.lines, prompt.pageMessage(page.page, lines).length, key.docId);
      assert.equal(PROMPT_CHARS.hardMessage + chars.boxedLines,
        prompt.hardPageMessage(page.page, lines, PICTURE, 4).length, key.docId);
    }
  }
});

test('recorded tokens are priced with US-only processing, cache reads at 0.05x and cache writes at 1.25x', () => {
  const million = (name) => usageCost('claude-opus-5-5', { inputTokens: 0, outputTokens: 0, cacheReadInputTokens: 0,
    cacheCreationInputTokens: 0, [name]: 1e6 });
  close(million('inputTokens'), 4.4, 'input');
  close(million('outputTokens'), 22, 'output');
  close(million('cacheReadInputTokens'), 0.22, 'cache read');
  close(million('cacheCreationInputTokens'), 5.5, 'cache write');
});

test('low < likely < high < ceiling in both groups, the groups add up, and a PDF never has a picture', () => {
  const e = estimate(keys);
  assert.equal(e.documents, 200);
  assert.equal(e.pages, 392);
  assert.equal(e.picturePages, 105);
  for (const part of [e, e.groups.handwritten, e.groups.typed]) {
    assert.ok(0 < part.lowUsd && part.lowUsd < part.likelyUsd && part.likelyUsd < part.highUsd && part.highUsd < part.ceilingUsd);
  }
  for (const name of ['pages', 'medicines', 'lowUsd', 'likelyUsd', 'highUsd', 'ceilingUsd']) {
    close(e.groups.handwritten[name] + e.groups.typed[name], e[name], name);
  }
  const p = e.likelyParts;
  close(e.textractUsd + p.firstPassUsd + p.hardPagesUsd + p.otherRereadsUsd, e.likelyUsd, 'parts');
  const pdf = estimate(keys.filter((key) => key.mediaType === 'application/pdf'));
  assert.equal(pdf.likelyParts.hardPages, 0);
  assert.ok(pdf.likelyParts.otherRereadPages > 0);
  // A subset costs its own documents, and turning the picture off leaves only text re-reads.
  assert.ok(estimate(keys.slice(0, 10)).likelyUsd < e.likelyUsd / 10);
  assert.equal(estimate(keys, { imageReread: false }).likelyParts.hardPages, 0);
  assert.match(formatEstimate(e), /handwritten +82 documents +152 pages[^\n]*\n +typed +118 documents +240 pages/);
});

test('the likely cost of a hard page agrees with the one live hard page (13 items, about $0.45)', () => {
  const like = keys.filter((key) => hasPicture(key) && groupOf(key) === 'handwritten' && Math.abs(key.items.length - 13) <= 2);
  assert.ok(like.length >= 3);
  const p = estimate(like).likelyParts;
  const perPage = p.hardPagesUsd / p.hardPages;
  assert.ok(perPage > 0.38 && perPage < 0.55, `two reads cost ${perPage}`);
});

test('each document\'s ceiling is above what is set aside for it, and that is above its likely cost', () => {
  for (const key of keys) {
    const e = estimate([key]);
    const reserve = documentReserve(key);
    assert.ok(e.likelyUsd < reserve && reserve < e.ceilingUsd, key.docId);
    assert.ok(e.highUsd <= reserve * 1.1, key.docId);
  }
});

test('settings the estimate does not follow are named, and layout and caps are taken from the environment', () => {
  const plain = optionsFromEnvironment({});
  assert.deepEqual(plain.notes, []);
  const set = optionsFromEnvironment({ OCR_TEXTRACT_FEATURES: 'layout', OCR_AI_HARD_PAGE_EFFORT: 'max',
    OCR_AI_HARD_PAGE_READS: 'off', OCR_AI_MAX_TOKENS: '32000' });
  assert.deepEqual([set.features, set.hardReads, set.caps.call], ['layout', false, 32_000]);
  assert.match(formatEstimate(estimate(keys.slice(0, 3), set)), /Note: OCR_AI_HARD_PAGE_EFFORT is set/);
  assert.ok(estimate(keys, set).ceilingUsd < estimate(keys, plain).ceilingUsd);
});

test('a setting that stops pictures being sent is named beside the estimate', () => {
  assert.match(formatEstimate(estimate(keys.slice(0, 3), optionsFromEnvironment({ OCR_AI_IMAGE_MASKED_PAGES: 'text_only' }))),
    /Note: OCR_AI_IMAGE_MASKED_PAGES is set/);
});

test('handwritten or typed is decided by the lines, and by the difficulty only where no line says', () => {
  const key = keys.find((candidate) => groupOf(candidate) === 'handwritten');
  assert.equal(groupOf({ ...key, difficulty: 'faint_photo' }), 'handwritten');
  const unflagged = structuredClone(key);
  for (const page of unflagged.text) for (const line of page.lines) delete line.handwritten;
  assert.equal(groupOf(unflagged), 'handwritten');
  assert.equal(groupOf({ ...unflagged, difficulty: 'faint_photo' }), 'typed');
  for (const each of keys) assert.equal(groupOf(each), each.difficulty.startsWith('handwritten') ? 'handwritten' : 'typed', each.docId);
});

test('a sample is fixed, balanced by difficulty and file type, and a larger one contains the smaller', () => {
  const ids = (sample) => sample.map((key) => key.docId);
  const pick = (handwritten, typed) => stratifiedSample(keys, { handwritten, typed });
  assert.deepEqual(ids(pick(40, 20)), ids(stratifiedSample([...keys].reverse(), { typed: 20, handwritten: 40 })));
  const small = pick(20, 10);
  assert.deepEqual([small.filter((key) => groupOf(key) === 'handwritten').length, small.length], [20, 30]);
  const larger = new Set(ids(pick(40, 20)));
  assert.ok(ids(small).every((id) => larger.has(id)));
  for (const [group, count] of [['handwritten', 40], ['typed', 20]]) {
    const all = keys.filter((key) => groupOf(key) === group);
    const chosen = pick(40, 20).filter((key) => groupOf(key) === group);
    for (const name of new Set(all.map((key) => `${key.difficulty}|${key.mediaType}`))) {
      const share = (list) => list.filter((key) => `${key.difficulty}|${key.mediaType}` === name).length;
      assert.ok(Math.abs(share(chosen) - share(all) * count / all.length) <= 1.5, `${group} ${name}`);
    }
  }
  assert.deepEqual(ids(pick(82, 118)).sort(), ids(keys).sort());
});

test('--sample takes numbers or "all" and refuses anything else', () => {
  assert.deepEqual(parseSample('handwritten=40,typed=20', keys), { handwritten: 40, typed: 20 });
  assert.deepEqual(parseSample('handwritten=all', keys), { handwritten: 82 });
  for (const bad of ['40', 'handwritten=83', 'typed=-1', 'handwritten=0', 'handwritten=1,handwritten=2', 'other=3', '']) {
    assert.equal(parseSample(bad, keys), null, bad);
  }
});

test('the spending record holds room for documents being read, and counts one that never ended', () => {
  const file = path.join(work, SPEND_FILE);
  const first = new SpendRecord(file, { mode: 'real', limitUsd: 10 });
  const a = first.start('D001', 4);
  assert.equal(first.canStart(6), true);
  assert.equal(first.canStart(6.01), false);
  a.add(1);
  assert.equal(first.canStart(6.01), false, 'its room is kept until it ends');
  a.end('done', 0.5);
  close(first.spentUsd(), 1.5, 'spent and not reported');
  first.start('D002', 3).add(2); // the machine stops here
  const failed = first.start('D003', 3);
  failed.add(0.25);
  failed.end('failed');
  appendFileSync(file, '{"event":"end","id":"cut sho');
  const again = new SpendRecord(file, { mode: 'real', limitUsd: 5 });
  close(again.spentUsd(), 1.5 + 3 + 0.25, 'after a restart');
  assert.equal(again.atLimit(), false);
  again.addEarlier('D001', 100); // already here
  again.addEarlier('D009', 0.25);
  assert.equal(again.atLimit(), true);
  again.start('D004', 1).end('done');
  assert.equal(JSON.parse(readFileSync(file, 'utf8').trim().split('\n').at(-1)).docId, 'D004', 'a cut line does not swallow the next');
  assert.equal(new SpendRecord(file, { mode: 'fake' }).spentUsd(), 0);
  writeFileSync(file, '');
});

test('use is counted for calls that fail, cut answers get the most they can have cost, and nothing is sent at the limit', async () => {
  const usage = { inputTokens: 1_000, outputTokens: 1, cacheReadInputTokens: 0, cacheCreationInputTokens: 0 };
  let spent = 0;
  let limit = false;
  let calls = 0;
  const spending = { add: (amount) => { spent += amount; }, atLimit: () => limit };
  const inner = { readPage: async (request) => {
    calls += 1;
    if (request.hardPage) { request.trace.cutAttempts = 1; return { kind: 'failed', usage, attempts: 1 }; }
    throw Object.assign(new Error('AI_TIMEOUT'), { usage, attempts: 5 });
  } };
  const client = new CountingPageClient(inner, spending, { call: 64_000, hardRead: 32_000 });
  const request = { model: 'claude-opus-5-5' };
  await assert.rejects(client.readPage(request), /AI_TIMEOUT/);
  assert.equal(client.byModel['claude-opus-5-5'].requests, 5);
  close(client.notReportedUsd, 63_999 * 22 / 1e6, 'a cut request');
  await client.readPage({ ...request, hardPage: true, trace: { cutAttempts: 0 } });
  close(client.notReportedUsd, (63_999 + 31_999) * 22 / 1e6, 'and a cut hard-page read');
  close(spent, 2 * (1_000 * 4.4 + 22) / 1e6, 'recorded use');
  limit = true;
  await assert.rejects(client.readPage(request), (error) => error.code === 'SPENDING_LIMIT');
  assert.equal(calls, 2);
  assert.equal(client.stopped, true);
});

test('the assumptions keep their order: low never above likely, likely never above high', () => {
  const { low, likely, high } = SCENARIOS;
  for (const name of ['otherFlag', 'noAnswer', 'thinking', 'hardThinking', 'zoomTurns', 'crops', 'cropTokens', 'retries']) {
    assert.ok(low[name] <= likely[name] && likely[name] <= high[name], name);
  }
  assert.ok(low.charsPerToken > likely.charsPerToken && likely.charsPerToken > high.charsPerToken);
  for (const name of Object.keys(likely.lowConfidence)) {
    assert.ok(low.lowConfidence[name] <= likely.lowConfidence[name] && likely.lowConfidence[name] <= high.lowConfidence[name], name);
  }
});

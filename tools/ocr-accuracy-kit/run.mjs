#!/usr/bin/env node
// Runs the real ocr-worker reading pipeline (services/ocr-worker/dist: Textract provider, exact S3 reader,
// PaperReadingService with the Claude page client) on the kit's FICTIONAL documents and writes one
// 'hid-paper-reading-v2' payload per document. It never prints document text: only ids, counts, codes,
// token usage and costs.
//
//   node run.mjs --i-confirm-fictional-documents --docs generated/documents --out results/real-1 \
//     --s3-bucket demo-hospital-ocr-kit-test --max-usd 60 [--sample handwritten=40,typed=20] [--concurrency 2]
//   node run.mjs --i-confirm-fictional-documents --fake --docs generated/documents --out results/fake
//   node run.mjs --estimate-only
//
// See README.md. Only the kit's own generated documents can be run: every file's sha256 must be in the
// manifest, so nothing else (and never a real patient record) can be sent.
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { DEFAULT_CAPS, documentReserve, estimate, formatEstimate, groupOf, optionsFromEnvironment, SPEND_FILE, SpendRecord,
  textractCost, usageCost } from './lib/cost.mjs';
import { FakePageModelClient, FakeTextractClient } from './lib/fake.mjs';
import { DEFAULT_KEYS_DIR, DEFAULT_WORKER_DIR, KIT_DIR, KitError, loadKeys, parseArgs, readKitDocument, sha256Hex } from './lib/kit.mjs';

export const DEMO_FACILITY_ID = '00000000-0000-4000-8000-00000000d0e0';
const CONFIRM_FLAG = 'i-confirm-fictional-documents';
const USAGE = `usage: node run.mjs --${CONFIRM_FLAG} [--fake] [--docs DIR] [--keys DIR] [--out DIR]
       [--s3-bucket BUCKET] [--s3-prefix PREFIX] [--concurrency N] [--limit N] [--only D001,D002]
       [--sample handwritten=N,typed=N] [--max-usd N|none] [--facility-id UUID] [--worker-dir DIR]
       node run.mjs --estimate-only [--sample handwritten=N,typed=N] [--only D001,D002] [--limit N] [--keys DIR]
--sample  a fixed, balanced choice of N handwritten and N typed documents (a number or "all"); a larger sample
          always contains the smaller one, so it can be extended later in the same --out directory.
--max-usd the most to spend on this --out directory, over every time it is run. Exit code 4 when it stops the run.
          A real run needs it; "--max-usd none" runs without a limit.`;

export function loadWorker(workerDir = DEFAULT_WORKER_DIR) {
  const dist = path.join(workerDir, 'dist');
  if (!existsSync(path.join(dist, 'reading', 'reader.js'))) {
    throw new KitError('WORKER_NOT_BUILT', `build the worker first: (cd ${workerDir} && npm ci && npm run build)`);
  }
  const require = createRequire(path.join(workerDir, 'package.json'));
  return {
    config: require(path.join(dist, 'config.js')),
    textract: require(path.join(dist, 'textract.provider.js')),
    reader: require(path.join(dist, 'reading', 'reader.js')),
    claude: require(path.join(dist, 'reading', 'claude.client.js')),
    contract: require(path.join(dist, 'reading', 'contract.js')),
    s3reader: require(path.join(dist, 's3-document-reader.js')),
    types: require(path.join(dist, 'types.js')),
    textractSdk: require('@aws-sdk/client-textract'),
    s3Sdk: require('@aws-sdk/client-s3'),
  };
}

/** Values the worker requires for its database but this runner never uses (no database is touched). */
const UNUSED_DATABASE = { OCR_WORKER_DATABASE_URL: 'postgresql://unused@127.0.0.1:5432/unused',
  OCR_WORKER_SUBJECT: 'ocr-accuracy-kit' };

/** The worker's own configuration parser, on the process environment (real) or a fixed offline one (fake). */
export function workerConfig(worker, { fake, environment = process.env }) {
  if (fake) {
    return worker.config.readOcrWorkerConfig({ ...UNUSED_DATABASE, NODE_ENV: 'test', OCR_PROVIDER: 'textract',
      AWS_REGION: 'eu-west-1', AWS_ACCESS_KEY_ID: 'fake-offline', AWS_SECRET_ACCESS_KEY: 'fake-offline',
      OCR_TEXTRACT_POLL_MS: '250', OCR_TEXTRACT_FEATURES: environment.OCR_TEXTRACT_FEATURES ?? 'text',
      OCR_AI_MODE: 'claude', ANTHROPIC_API_KEY: 'fake-offline-key-not-a-secret',
      OCR_AI_US_PROCESSING_APPROVED: 'true' });
  }
  // The worker's database settings are irrelevant here; NODE_ENV production would demand database TLS.
  return worker.config.readOcrWorkerConfig({ ...UNUSED_DATABASE, ...environment, NODE_ENV: 'development',
    OCR_PROVIDER: 'textract' });
}

function addUsage(total, more) {
  total.inputTokens += more.inputTokens;
  total.outputTokens += more.outputTokens;
  total.cacheReadInputTokens += more.cacheReadInputTokens;
  total.cacheCreationInputTokens += more.cacheCreationInputTokens;
}
const zeroUsage = () => ({ inputTokens: 0, outputTokens: 0, cacheReadInputTokens: 0, cacheCreationInputTokens: 0 });

/** Thrown in place of a request once --max-usd is reached: the document fails and is read again on a later run. */
class SpendingLimitError extends Error {
  constructor() { super('SPENDING_LIMIT'); this.name = 'SpendingLimitError'; this.code = 'SPENDING_LIMIT'; }
}

/**
 * Wraps the page client to count token usage per model, that of calls that ended in an error included, and to send
 * nothing more once the spending limit is reached. `notReportedUsd` is the most that requests cut off mid-answer can
 * have cost beyond what the API reported for them (it reports an answer's output only at its end).
 */
export class CountingPageClient {
  constructor(inner, spending, caps) {
    this.inner = inner; this.spending = spending; this.caps = caps; this.byModel = {}; this.notReportedUsd = 0;
    this.stopped = false;
  }
  async readPage(request, signal) {
    if (this.spending?.atLimit()) { this.stopped = true; throw new SpendingLimitError(); }
    try {
      const answer = await this.inner.readPage(request, signal);
      this.count(request, answer, false);
      return answer;
    } catch (error) {
      if (error?.usage && error.attempts > 0) this.count(request, error, true);
      throw error;
    }
  }
  count(request, { usage, attempts }, failed) {
    const total = (this.byModel[request.model] ??= { requests: 0, ...zeroUsage() });
    total.requests += attempts;
    addUsage(total, usage);
    this.spending?.add(usageCost(request.model, usage));
    const begun = usage.inputTokens + usage.cacheReadInputTokens + usage.cacheCreationInputTokens > 0;
    if (request.hardPage ? request.trace?.cutAttempts > 0 : failed && begun) {
      const cap = request.hardPage ? this.caps.hardRead : request.maxTokens ?? this.caps.call;
      this.notReportedUsd += usageCost(request.model,
        { ...zeroUsage(), outputTokens: Math.max(0, cap - usage.outputTokens) });
    }
  }
}

function safeCode(error) {
  if (error && typeof error.code === 'string' && /^[A-Za-z0-9_]{1,80}$/.test(error.code)) return error.code;
  if (error instanceof Error && /^[A-Za-z0-9_]{1,80}$/.test(error.name)) return error.name;
  return 'UNEXPECTED';
}

/**
 * Uploads a PDF/TIFF to the versioned test bucket, reads it back by exact version (as the worker does), runs
 * use(verified), and then always deletes that object version again, whether use succeeded or not, so no
 * upload is left behind in the bucket. Returns use's result, the version id and how the clean-up went.
 */
export async function withUploadedDocument(context, key, document, signal, use) {
  const { worker, config, s3, bucket, prefix } = context;
  const objectKey = `${prefix}${key.file}`;
  const put = await s3.send(new worker.s3Sdk.PutObjectCommand({ Bucket: bucket, Key: objectKey,
    Body: document.bytes, ContentType: key.mediaType, ChecksumAlgorithm: 'SHA256' }), { abortSignal: signal });
  let cleanup = 'deleted';
  const remove = async () => {
    // Not tied to the run's abort signal: a stopped run still removes what it uploaded.
    try {
      await s3.send(new worker.s3Sdk.DeleteObjectCommand({ Bucket: bucket, Key: objectKey,
        ...(put.VersionId ? { VersionId: put.VersionId } : {}) }));
    } catch (error) { cleanup = `failed:${safeCode(error)}`; }
  };
  let result;
  try {
    if (!put.VersionId) throw new KitError('S3_BUCKET_NOT_VERSIONED', 'the test bucket must have versioning on');
    const reader = new worker.s3reader.S3ExactDocumentReader(config, s3);
    const verified = await reader.readExact({ storageBucket: bucket, storageKey: objectKey,
      objectVersionId: put.VersionId, sizeBytes: document.bytes.byteLength, sourceSha256Hex: document.sha256Hex,
      mediaType: key.mediaType }, signal);
    result = await use(verified);
  } finally {
    await remove();
  }
  return { result, versionId: put.VersionId, cleanup };
}

/**
 * One document through text reading and the AI step. Returns the payload and a text-free run record. `spending`: add(usd)
 * as money is used, atLimit(), and notReportedUsd, left there for the caller however the document ends.
 */
export async function processDocument(context, key, signal, spending = null) {
  const { worker, config, fake, docsDir, manifest, facilityId } = context;
  const started = Date.now();
  const document = readKitDocument(docsDir, key, manifest);
  const provider = new worker.textract.TextractOcrProvider(config);
  const caps = { call: config.OCR_AI_MAX_TOKENS ?? DEFAULT_CAPS.call,
    hardRead: config.OCR_AI_HARD_PAGE_MAX_TOKENS ?? DEFAULT_CAPS.hardRead };
  const pageClient = new CountingPageClient(fake ? new FakePageModelClient(key) : context.claudeClient, spending, caps);
  spending?.add(textractCost(key.pages, config.OCR_TEXTRACT_FEATURES ?? 'text'));
  let text;
  let s3VersionId = null;
  let s3Cleanup = null;
  if (fake) {
    provider.client = new FakeTextractClient(key, worker.textractSdk);
    text = await provider.extract({ bytes: document.bytes, bucket: 'fake-kit-bucket', key: key.file,
      versionId: 'fake-version', mediaType: key.mediaType, sha256Hex: document.sha256Hex }, signal);
  } else {
    if (key.mediaType === 'application/pdf' || key.mediaType === 'image/tiff') {
      // Textract reads the S3 object by version, so it is deleted only once text reading has finished.
      const uploaded = await withUploadedDocument(context, key, document, signal,
        (verified) => provider.extract(verified, signal));
      text = uploaded.result;
      s3VersionId = uploaded.versionId;
      s3Cleanup = uploaded.cleanup;
    } else {
      text = await provider.extract({ bytes: document.bytes, bucket: 'local-bytes', key: key.file,
        versionId: 'local-bytes', mediaType: key.mediaType, sha256Hex: document.sha256Hex }, signal);
    }
  }
  const reading = new worker.reader.PaperReadingService(config, pageClient);
  // The document's bytes and media type, as the worker gives them (src/worker.ts readItems), so a flagged page gets
  // the image re-read, the two hard-page reads and zoom exactly as in production. Without them every flagged page
  // would be re-read from its text only (page-image.ts: image_not_given) and the check would not measure production.
  let outcome;
  try {
    outcome = await reading.read({ facilityId, sourceSha256Hex: document.sha256Hex, pages: text.pages,
      document: { mediaType: key.mediaType, bytes: document.bytes } }, signal);
  } catch (error) {
    throw pageClient.stopped ? new SpendingLimitError() : error;
  } finally {
    if (spending) spending.notReportedUsd = pageClient.notReportedUsd;
  }
  // Never keep a reading that is missing a request the limit refused.
  if (pageClient.stopped) throw new SpendingLimitError();
  const checked = worker.contract.paperReadingPayloadSchema.safeParse(outcome.payload);
  if (!checked.success) throw new KitError('READING_CONTRACT_VIOLATION', 'payload is not in the contract shape');
  const summary = outcome.summary;
  const byModel = Object.fromEntries(Object.entries(pageClient.byModel).map(([model, usage]) =>
    [model, { ...usage, costUsd: Math.round(usageCost(model, usage) * 1e6) / 1e6 }]));
  return {
    payload: outcome.payload,
    record: {
      docId: key.docId, file: key.file, status: 'done', mode: fake ? 'fake' : 'real', settings: context.settings,
      pages: text.pageCount, lines: text.pages.reduce((sum, page) => sum + page.lines.length, 0),
      textract: { providerModel: text.providerModel, operation: text.provenance.operation,
        features: text.provenance.textractFeatures },
      s3VersionId,
      s3Cleanup,
      reading: { status: summary.status, firstPassModel: summary.firstPassModel, rereadModel: summary.rereadModel,
        requests: summary.requests, refusals: summary.refusals, rereadPages: summary.rereadPages,
        rereadFailedPages: summary.rereadFailedPages, imageRereadPages: summary.imageRereadPages ?? [],
        hardPages: summary.hardPages ?? [], hardPageZoomPages: summary.hardPageZoomPages ?? [],
        itemCount: summary.itemCount,
        droppedUngrounded: summary.droppedUngrounded, flaggedPages: summary.flaggedPages,
        maskedNumbers: summary.maskedNumbers, failureCode: summary.failureCode },
      usage: summary.usage,
      usageByModel: byModel,
      notReportedUsd: Math.round(pageClient.notReportedUsd * 1e6) / 1e6,
      durationMs: Date.now() - started,
    },
  };
}

function writeJson(file, value) {
  const temporary = `${file}.tmp`;
  writeFileSync(temporary, JSON.stringify(value, null, 2) + '\n');
  renameSync(temporary, file);
}

/** What a result depends on besides the document: a finished result is reused only under the same settings. */
export function runSettings(config, { fake, facilityId }) {
  return { mode: fake ? 'fake' : 'real', textractFeatures: config.OCR_TEXTRACT_FEATURES ?? 'text',
    firstPassModel: config.OCR_AI_FIRST_PASS_MODEL ?? null, rereadModel: config.OCR_AI_REREAD_MODEL ?? null,
    firstPassEffort: config.OCR_AI_FIRST_PASS_EFFORT ?? null, rereadEffort: config.OCR_AI_REREAD_EFFORT ?? null,
    imageReread: config.OCR_AI_IMAGE_REREAD ?? null, hardPageReads: config.OCR_AI_HARD_PAGE_READS ?? null,
    hardPageEffort: config.OCR_AI_HARD_PAGE_EFFORT ?? null, zoomMaxCalls: config.OCR_AI_ZOOM_MAX_CALLS ?? null,
    facilityId };
}

const sameSettings = (a, b) => JSON.stringify(a ?? null) === JSON.stringify(b ?? null);

function readRecord(outDir, docId) {
  try { return JSON.parse(readFileSync(path.join(outDir, `${docId}.run.json`), 'utf8')); } catch { return null; }
}

/** Finished, with a payload, and made in the same mode with the same settings as this run. */
export function isDone(outDir, docId, settings) {
  if (!existsSync(path.join(outDir, `${docId}.json`))) return false;
  const record = readRecord(outDir, docId);
  return record?.status === 'done' && record.mode === settings.mode && sameSettings(record.settings, settings);
}

/** Documents whose finished result in outDir was made in another mode or with other settings. */
export function conflictingResults(outDir, keys, settings) {
  return keys.filter((key) => {
    if (!existsSync(path.join(outDir, `${key.docId}.json`))) return false;
    const record = readRecord(outDir, key.docId);
    return !(record && record.mode === settings.mode && sameSettings(record.settings, settings));
  }).map((key) => key.docId);
}

/** "handwritten=40,typed=20" (a number or "all") as numbers for these keys, or null where it is not that. */
export function parseSample(text, keys) {
  const wanted = {};
  for (const part of text.split(',')) {
    const [, group, count] = /^\s*(handwritten|typed)\s*=\s*(\d+|all)\s*$/.exec(part) ?? [];
    if (group === undefined || group in wanted) return null;
    const available = keys.filter((key) => groupOf(key) === group).length;
    wanted[group] = count === 'all' ? available : Number(count);
    if (wanted[group] > available) return null;
  }
  return Object.values(wanted).some((count) => count > 0) ? wanted : null;
}

/** Several ordered lists as one, each spread evenly over the whole; equal places go by the documents' hashes. */
function interleave(lists) {
  return lists.flatMap((list) => list.map((member, index) => ({ member, at: (index + 0.5) / list.length })))
    .sort((a, b) => a.at - b.at || (a.member.hash < b.member.hash ? -1 : 1)).map(({ member }) => member);
}

/**
 * A fixed choice of documents: in each group, every difficulty and file type (picture or PDF) in its own share, and in
 * each of those, documents with and without medicines in theirs. The order inside is fixed by a hash of the document
 * ids, so the first N of a group are always the same, N + 1 only adds one, and any start of the list is balanced: a
 * run the spending limit stops early is still a fair part of its sample. It never looks at results.
 */
export function stratifiedSample(keys, wanted) {
  const split = (members, nameOf) => {
    const lists = new Map();
    for (const member of members) lists.set(nameOf(member.key), [...(lists.get(nameOf(member.key)) ?? []), member]);
    return [...lists.values()];
  };
  const hashed = keys.map((key) => ({ key, hash: sha256Hex(`ocr-kit-sample-1|${key.docId}`) }))
    .sort((a, b) => (a.hash < b.hash ? -1 : 1));
  const groups = Object.entries(wanted).map(([group, count]) => {
    const members = hashed.filter(({ key }) => groupOf(key) === group);
    const strata = split(members, (key) => `${key.difficulty}|${key.mediaType}`);
    return interleave(strata.map((stratum) =>
      interleave(split(stratum, (key) => key.items.some((item) => item.kind === 'medicine'))))).slice(0, count);
  });
  return interleave(groups).map(({ key }) => key);
}

async function pool(items, concurrency, task) {
  let next = 0;
  const workers = Array.from({ length: Math.min(concurrency, items.length) }, async () => {
    while (next < items.length) {
      const index = next;
      next += 1;
      await task(items[index], index);
    }
  });
  await Promise.all(workers);
}

export async function main(argv = process.argv.slice(2), log = (line) => process.stdout.write(line + '\n')) {
  let args;
  try {
    args = parseArgs(argv, { booleans: [CONFIRM_FLAG, 'fake', 'estimate-only', 'help'],
      strings: ['docs', 'keys', 'out', 's3-bucket', 's3-prefix', 'concurrency', 'limit', 'only', 'sample', 'max-usd',
        'facility-id', 'worker-dir'] });
  } catch (error) {
    log(error.message); log(USAGE); return 2;
  }
  if (args.help) { log(USAGE); return 0; }
  let kit;
  try { kit = loadKeys(args.keys ? path.resolve(args.keys) : DEFAULT_KEYS_DIR); } catch (error) {
    log(`refused: ${error.message}`); return 2;
  }
  let keys = kit.keys;
  const noLimit = args['max-usd']?.trim() === 'none';
  const maxUsd = args['max-usd'] === undefined || noLimit ? null : Number(args['max-usd']);
  if (maxUsd !== null && !(/^\d+(\.\d+)?$/.test(args['max-usd'].trim()) && maxUsd > 0)) {
    log('refused: --max-usd must be an amount in US dollars, such as 25 or 7.50, or none'); return 2;
  }
  if (args.sample !== undefined) {
    if (args.only || args.limit) { log('refused: use --sample on its own, without --only or --limit'); return 2; }
    const wanted = parseSample(args.sample, keys);
    if (wanted === null) {
      const count = (group) => keys.filter((key) => groupOf(key) === group).length;
      log(`refused: --sample must be like handwritten=40,typed=20 (at most ${count('handwritten')} handwritten and`
        + ` ${count('typed')} typed)`);
      return 2;
    }
    keys = stratifiedSample(keys, wanted);
  }
  if (args.only) {
    const wanted = new Set(args.only.split(',').map((id) => id.trim()));
    keys = keys.filter((key) => wanted.has(key.docId));
  }
  if (args.limit) keys = keys.slice(0, Math.max(0, Number(args.limit)));
  const fake = Boolean(args.fake);
  const pages = keys.reduce((sum, key) => sum + key.pages, 0);
  const costOptions = optionsFromEnvironment(fake ? {} : process.env);
  log(`${keys.length} fictional documents, ${pages} pages (seed ${kit.manifest.seed}).`);
  const partial = keys.length < kit.keys.length;
  if (partial) log(`PARTIAL: ${keys.length} of the kit's ${kit.keys.length} documents. The result can never be a launch pass.`);
  log(fake ? 'Fake mode: no AWS or Anthropic service is called; cost is $0.' : formatEstimate(estimate(keys, costOptions)));
  if (args['estimate-only']) return 0;
  if (!args[CONFIRM_FLAG]) {
    log(`refused: pass --${CONFIRM_FLAG} to confirm that only the kit's generated FICTIONAL documents are`
      + ' being read. Real patient records must never be used with this kit.');
    return 2;
  }

  let worker;
  let config;
  try {
    worker = loadWorker(args['worker-dir'] ? path.resolve(args['worker-dir']) : DEFAULT_WORKER_DIR);
    config = workerConfig(worker, { fake });
  } catch (error) {
    log(`refused: ${error instanceof KitError ? error.message : 'invalid worker configuration'}`);
    if (!(error instanceof KitError) && error instanceof Error) log(error.message);
    return 2;
  }
  // The kit measures reading only and never applies the worker's dose checks (its PaperReadingService is built
  // without them; they are tested in the worker's own tests), so a setting that asks for them is refused rather than
  // silently ignored, in fake mode too.
  const doseChecks = (process.env.OCR_DOSE_CHECKS ?? '').trim();
  if (doseChecks !== '' && doseChecks !== 'off') {
    log('refused: the kit does not apply dose checks; unset OCR_DOSE_CHECKS or set it to off');
    return 2;
  }
  if (!fake && config.OCR_AI_MODE !== 'claude') {
    log('refused: set OCR_AI_MODE=claude (with ANTHROPIC_API_KEY and OCR_AI_US_PROCESSING_APPROVED=true)');
    return 2;
  }
  if (!fake && maxUsd === null && !noLimit) {
    log('refused: a real run needs a spending limit: --max-usd N (US dollars), or --max-usd none to run without one.');
    return 2;
  }
  const facilityId = (args['facility-id'] ?? config.OCR_AI_FACILITY_IDS?.[0] ?? DEMO_FACILITY_ID).toLowerCase();
  const asyncDocs = keys.filter((key) => key.mediaType === 'application/pdf' || key.mediaType === 'image/tiff');
  if (!fake && asyncDocs.length > 0 && !args['s3-bucket']) {
    log(`refused: ${asyncDocs.length} documents are PDF and are read from S3 by version; pass --s3-bucket`
      + ' (a versioned test bucket), or --only with PNG documents.');
    return 2;
  }
  const docsDir = path.resolve(args.docs ?? path.join(KIT_DIR, 'generated', 'documents'));
  const outDir = path.resolve(args.out ?? path.join(KIT_DIR, 'results', fake ? 'fake' : 'real'));
  const settings = runSettings(config, { fake, facilityId });
  const conflicts = conflictingResults(outDir, kit.keys, settings);
  if (conflicts.length > 0) {
    log(`refused: ${outDir} already holds ${conflicts.length} results from a different run (another mode, models,`
      + ` text reading features or facility, e.g. ${conflicts.slice(0, 3).join(', ')}). Use a new --out directory.`);
    return 2;
  }
  mkdirSync(outDir, { recursive: true });
  const context = { worker, config, fake, docsDir, manifest: kit.manifest, facilityId, settings,
    bucket: args['s3-bucket'], prefix: args['s3-prefix'] ?? `ocr-accuracy-kit/seed-${kit.manifest.seed}/` };
  if (!fake) {
    context.claudeClient = new worker.claude.ClaudePageClient(config);
    if (args['s3-bucket']) {
      context.s3 = new worker.s3Sdk.S3Client({ region: config.AWS_REGION, maxAttempts: 3,
        ...(config.AWS_ENDPOINT_URL ? { endpoint: config.AWS_ENDPOINT_URL } : {}),
        forcePathStyle: config.S3_FORCE_PATH_STYLE,
        ...(config.AWS_ACCESS_KEY_ID && config.AWS_SECRET_ACCESS_KEY ? { credentials: {
          accessKeyId: config.AWS_ACCESS_KEY_ID, secretAccessKey: config.AWS_SECRET_ACCESS_KEY } } : {}) });
    }
  }
  const concurrency = Math.max(1, Math.min(16, Number(args.concurrency ?? (fake ? 4 : 2))));
  const todo = keys.filter((key) => !isDone(outDir, key.docId, settings));
  log(`${keys.length - todo.length} already done (skipped); ${todo.length} to read, ${concurrency} at a time.`);
  const mode = fake ? 'fake' : 'real';
  const spend = new SpendRecord(path.join(outDir, SPEND_FILE), { mode, limitUsd: maxUsd });
  for (const key of kit.keys) {
    const record = readRecord(outDir, key.docId);
    if (record?.status === 'done' && record.mode === mode) {
      spend.addEarlier(key.docId, textractCost(record.pages, record.textract?.features)
        + Object.values(record.usageByModel ?? {}).reduce((sum, usage) => sum + usage.costUsd, 0));
    }
  }
  const pretend = fake ? ' (pretend money: fake mode costs $0)' : '';
  if (maxUsd !== null) log(`Spending limit $${maxUsd.toFixed(2)} for this directory; $${spend.spentUsd().toFixed(2)} used so far${pretend}.`);
  else if (!fake) log('No spending limit (--max-usd none).');
  const controller = new AbortController();
  const stop = () => { log('stopping: finishing nothing new; re-run to resume.'); controller.abort(new Error('stopped')); };
  process.once('SIGINT', stop);
  let finished = 0;
  let failed = 0;
  let running = 0;
  let atLimit = false;
  let waiting = [];
  /** Room for this document under the limit, or null; waits while a document still being read may free some. */
  const start = async (key) => {
    const reserve = documentReserve(key, costOptions);
    for (;;) {
      if (controller.signal.aborted || atLimit) return null;
      if (spend.canStart(reserve)) { running += 1; return spend.start(key.docId, reserve); }
      if (running === 0 || spend.atLimit()) { atLimit = true; return null; }
      await new Promise((resolve) => { waiting.push(resolve); });
    }
  };
  await pool(todo, concurrency, async (key) => {
    const entry = await start(key);
    if (entry === null) return;
    const spending = { add: entry.add, atLimit: () => spend.atLimit(), notReportedUsd: 0 };
    let ended = 'failed';
    try {
      const { payload, record } = await processDocument(context, key, controller.signal, spending);
      writeJson(path.join(outDir, `${key.docId}.json`), payload);
      writeJson(path.join(outDir, `${key.docId}.run.json`), record);
      finished += 1;
      ended = 'done';
      const tokens = Object.entries(record.usageByModel).map(([model, u]) =>
        `${model} in=${u.inputTokens} out=${u.outputTokens} cacheRead=${u.cacheReadInputTokens}`).join('; ');
      log(`[${finished + failed}/${todo.length}] ${key.docId} pages=${record.pages} status=${record.reading.status}`
        + ` items=${record.reading.itemCount} dropped=${record.reading.droppedUngrounded}`
        + ` reread=${record.reading.rereadPages.length}${tokens ? ` ${tokens}` : ''}`
        + (record.s3Cleanup && record.s3Cleanup !== 'deleted' ? ` s3-cleanup=${record.s3Cleanup}` : ''));
    } catch (error) {
      failed += 1;
      const code = safeCode(error);
      if (code === 'SPENDING_LIMIT') atLimit = true;
      writeJson(path.join(outDir, `${key.docId}.run.json`), { docId: key.docId, file: key.file, status: 'failed',
        mode: fake ? 'fake' : 'real', settings, code, retryable: error?.retryable ?? null });
      log(`[${finished + failed}/${todo.length}] ${key.docId} FAILED code=${code} (re-run to retry)`);
    } finally {
      entry.end(ended, spending.notReportedUsd);
      running -= 1;
      const woken = waiting;
      waiting = [];
      for (const resolve of woken) resolve();
    }
  });
  process.removeListener('SIGINT', stop);
  const totals = { ...summarise(outDir, keys), partial, kitDocuments: kit.keys.length,
    selection: args.sample ? { sample: args.sample } : args.only ? { only: args.only } : args.limit ? { limit: args.limit } : 'all',
    maxUsd, spentUsd: Math.round(spend.spentUsd() * 1e6) / 1e6, stoppedAtLimit: atLimit };
  writeJson(path.join(outDir, 'run-summary.json'), totals);
  log(`done: ${totals.documentsDone}/${keys.length} documents, ${totals.pages} pages, ${totals.failed} failed.`);
  for (const [model, usage] of Object.entries(totals.usageByModel)) {
    log(`  ${model}: ${usage.requests} requests, input ${usage.inputTokens}, output ${usage.outputTokens},`
      + ` cache read ${usage.cacheReadInputTokens}, cache write ${usage.cacheCreationInputTokens}`
      + (fake ? '' : `, about $${usage.costUsd.toFixed(2)}`));
  }
  if (!fake) log(`  Textract: ${totals.pages} pages, about $${totals.textractUsd.toFixed(2)}. Total about $${totals.totalUsd.toFixed(2)}.`);
  if (totals.notReportedUsd > 0) {
    log(`  Requests cut off mid-answer may have cost up to $${totals.notReportedUsd.toFixed(2)} more than the API reported.`);
  }
  log(`  Spent in this directory, failed and repeated documents included: about $${totals.spentUsd.toFixed(2)}${pretend}.`);
  if (atLimit) {
    log(`STOPPED at the spending limit of $${maxUsd.toFixed(2)}: ${keys.length - totals.documentsDone} documents not read.`
      + ' To go on, run the same command with a higher --max-usd (finished documents are kept).');
  }
  log(`next: node score.mjs --results ${path.relative(process.cwd(), outDir) || '.'}`
    + (totals.documentsDone < kit.keys.length ? ' --partial' : ''));
  return atLimit ? 4 : failed > 0 ? 1 : 0;
}

/** Totals across every run record in the output directory (text-free). */
export function summarise(outDir, keys) {
  const usageByModel = {};
  let pages = 0;
  let done = 0;
  let failedCount = 0;
  let textractUsd = 0;
  let notReportedUsd = 0;
  for (const key of keys) {
    const file = path.join(outDir, `${key.docId}.run.json`);
    if (!existsSync(file)) continue;
    const record = JSON.parse(readFileSync(file, 'utf8'));
    if (record.status !== 'done') { failedCount += 1; continue; }
    done += 1;
    pages += record.pages;
    textractUsd += textractCost(record.pages, record.textract?.features);
    notReportedUsd += record.notReportedUsd ?? 0;
    for (const [model, usage] of Object.entries(record.usageByModel ?? {})) {
      const total = (usageByModel[model] ??= { requests: 0, ...zeroUsage(), costUsd: 0 });
      total.requests += usage.requests;
      addUsage(total, usage);
      total.costUsd += usage.costUsd;
    }
  }
  const aiUsd = Object.values(usageByModel).reduce((sum, usage) => sum + usage.costUsd, 0);
  return { documents: keys.length, documentsDone: done, failed: failedCount, pages, usageByModel,
    textractUsd, totalUsd: textractUsd + aiUsd, notReportedUsd };
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  main().then((code) => { process.exitCode = code; }, (error) => {
    process.stderr.write(`run failed: ${safeCode(error)}\n`);
    process.exitCode = 1;
  });
}

// End to end, offline: generate the first 10 documents, check them against the committed manifest, read them
// with the real worker pipeline in --fake mode, and score them. Also: the runner refuses without the
// confirmation flag, refuses a file that is not the kit's, resumes, stops at --max-usd, and never prints document text.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { groupOf, hasPicture, PICTURE, SPEND_FILE } from '../lib/cost.mjs';
import { FakePageModelClient } from '../lib/fake.mjs';
import { DEFAULT_WORKER_DIR, KIT_DIR, loadKeys, sha256Hex } from '../lib/kit.mjs';
import { conflictingResults, DEMO_FACILITY_ID, isDone, loadWorker, main as run, processDocument, runSettings, stratifiedSample,
  withUploadedDocument, workerConfig } from '../run.mjs';
import { main as score } from '../score.mjs';

const work = mkdtempSync(path.join(tmpdir(), 'ocr-kit-e2e-'));
const docs = path.join(work, 'generated', 'documents');
const { keys, manifest } = loadKeys();
const first10 = keys.slice(0, 10);
const python = process.env.PYTHON ?? 'python3';

before(() => {
  assert.ok(existsSync(path.join(DEFAULT_WORKER_DIR, 'dist', 'reading', 'reader.js')),
    'build services/ocr-worker first (npm ci && npm run build)');
  const generated = spawnSync(python, [path.join(KIT_DIR, 'generate.py'), '--seed', '20261103', '--count', '10',
    '--out', path.join(work, 'generated'), '--quiet'], { encoding: 'utf8' });
  assert.equal(generated.status, 0, generated.stderr);
});
after(() => rmSync(work, { recursive: true, force: true }));

function capture() {
  const lines = [];
  return { lines, log: (line) => lines.push(line) };
}

function noDocumentText(lines) {
  const output = lines.join('\n');
  for (const key of first10) {
    for (const page of key.text) {
      for (const line of page.lines) {
        // Short labels ("Rx:") can occur in ordinary output; anything with real content must not.
        if (line.text.length >= 12) assert.equal(output.includes(line.text), false, `printed text of ${key.docId}`);
      }
    }
    for (const item of key.items) if (item.asWritten.length >= 8) assert.equal(output.includes(item.asWritten), false);
  }
}

test('the first 10 regenerated documents are byte-identical to the committed manifest', () => {
  for (const key of first10) {
    assert.equal(sha256Hex(readFileSync(path.join(docs, key.file))), manifest.files[key.file], key.file);
  }
  const regenerated = readFileSync(path.join(work, 'generated', 'keys', 'keys.jsonl'), 'utf8').trim().split('\n');
  assert.deepEqual(regenerated.map((line) => JSON.parse(line)), first10);
});

test('refuses without --i-confirm-fictional-documents, after printing the cost estimate', async () => {
  const { lines, log } = capture();
  const code = await run(['--docs', docs, '--out', path.join(work, 'refused'), '--limit', '10'], log);
  assert.equal(code, 2);
  assert.match(lines.join('\n'), /Cost estimate for \d+ pages/);
  assert.match(lines.at(-1), /refused: pass --i-confirm-fictional-documents/);
  assert.equal(existsSync(path.join(work, 'refused')), false);
});

test('refuses OCR_DOSE_CHECKS other than off, in fake and real mode, before reading anything', async () => {
  const before = process.env.OCR_DOSE_CHECKS;
  try {
    for (const value of ['fictional_test', 'on']) {
      process.env.OCR_DOSE_CHECKS = value;
      for (const mode of [['--fake'], []]) {
        const { lines, log } = capture();
        const out = path.join(work, `dose-checks-${value}-${mode.length}`);
        const code = await run(['--i-confirm-fictional-documents', ...mode, '--docs', docs, '--out', out,
          '--limit', '10'], log);
        assert.equal(code, 2);
        assert.match(lines.join('\n'), /refused: (the kit does not apply dose checks|invalid worker configuration)/);
        assert.equal(existsSync(out), false);
      }
    }
  } finally {
    if (before === undefined) delete process.env.OCR_DOSE_CHECKS; else process.env.OCR_DOSE_CHECKS = before;
  }
});

test('real mode refuses PDFs without a versioned test bucket, before calling anything', async () => {
  const { lines, log } = capture();
  const code = await run(['--i-confirm-fictional-documents', '--docs', docs, '--out', path.join(work, 'real'),
    '--limit', '10'], log);
  assert.equal(code, 2);
  assert.match(lines.at(-1), /refused/);
});

test('a real run without a spending limit is refused; "none" has to be said', async () => {
  const names = ['OCR_AI_MODE', 'ANTHROPIC_API_KEY', 'OCR_AI_US_PROCESSING_APPROVED', 'AWS_REGION'];
  const before = Object.fromEntries(names.map((name) => [name, process.env[name]]));
  Object.assign(process.env, { OCR_AI_MODE: 'claude', ANTHROPIC_API_KEY: 'offline-test-not-a-key', OCR_AI_US_PROCESSING_APPROVED: 'true', AWS_REGION: 'eu-west-1' });
  const out = path.join(work, 'no-limit');
  // --docs names an empty folder and no --s3-bucket is given, so even a run that got past the check would send nothing.
  const empty = path.join(work, 'empty-docs');
  mkdirSync(empty, { recursive: true });
  const go = async (...extra) => {
    const { lines, log } = capture();
    return { code: await run(['--i-confirm-fictional-documents', '--docs', empty, '--out', out, '--limit', '10', ...extra], log), last: lines.at(-1) };
  };
  try {
    const refused = await go();
    assert.equal(refused.code, 2);
    assert.match(refused.last, /^refused: a real run needs a spending limit: --max-usd N .*--max-usd none/);
    for (const limit of ['20', 'none']) assert.match((await go('--max-usd', limit)).last, /^refused: .* pass --s3-bucket/, limit);
    assert.equal(existsSync(out), false);
  } finally {
    for (const name of names) if (before[name] === undefined) delete process.env[name]; else process.env[name] = before[name];
  }
});

test('--fake end to end on 10 documents finds every item; the run is resumable and prints no text', async () => {
  const out = path.join(work, 'fake');
  const first = capture();
  assert.equal(await run(['--i-confirm-fictional-documents', '--fake', '--docs', docs, '--out', out, '--limit', '10'],
    first.log), 0);
  for (const key of first10) {
    assert.ok(existsSync(path.join(out, `${key.docId}.json`)));
    const record = JSON.parse(readFileSync(path.join(out, `${key.docId}.run.json`), 'utf8'));
    assert.equal(record.status, 'done');
    assert.equal(record.pages, key.pages);
    assert.ok(record.usage.inputTokens > 0 && record.usage.outputTokens > 0);
    // The worker's default model for every reading call (owner decision of 2026-11-05).
    assert.ok(Object.keys(record.usageByModel).includes('claude-opus-5-5'));
  }
  noDocumentText(first.lines);

  const second = capture();
  assert.equal(await run(['--i-confirm-fictional-documents', '--fake', '--docs', docs, '--out', out, '--limit', '10'],
    second.log), 0);
  assert.match(second.lines.join('\n'), /10 already done \(skipped\); 0 to read/);

  // Thresholds are met, but a partial (and fake) run is never a launch pass: exit 3, not 0.
  const scored = capture();
  assert.equal(score(['--results', out, '--partial'], scored.log), 3);
  assert.match(scored.lines[0], /^NOT A LAUNCH RESULT \(partial run, 10 of 200 documents; fake mode;/);
  assert.equal(scored.lines.some((line) => /^PASS/.test(line)), false);
  const report = JSON.parse(readFileSync(path.join(out, 'score-report.json'), 'utf8'));
  assert.equal(report.pass, false);
  assert.equal(report.thresholdsMet, true);
  assert.equal(report.partial, true);
  assert.equal(report.mode, 'fake');
  assert.equal(report.launchMetrics.medicineAccuracyAfterChecking.value, 1);
  for (const kind of Object.values(report.perKind)) if (kind.expected > 0) assert.equal(kind.recall, 1);
  // On a page read from its picture the worker adds words of its own (the listed name, "?"), always marked for checking.
  const withExtra = report.perDocument.filter(({ unsupported, listNamesNotCounted, extraItems }) => unsupported + listNamesNotCounted.length + extraItems > 0);
  assert.equal(report.launchMetrics.unsupportedItems.value, 0);
  for (const { docId } of withExtra) assert.ok(first10.some((key) => key.docId === docId && hasPicture(key)), docId);
  assert.deepEqual(report.notFlagged, []);
  noDocumentText(scored.lines);
  const summary = readFileSync(path.join(out, 'score-summary.md'), 'utf8');
  noDocumentText([summary]);
  assert.match(summary, /List names not counted as unsupported: 1 of /);
  assert.match(summary, /\*\*NOT A LAUNCH RESULT\*\*/);
  assert.match(summary, /Partial run/);
  assert.match(summary, /Fake mode/);

  // Pages read from their text only (the PDFs) come back exactly as the key has them.
  const pdfs = path.join(work, 'fake-pdfs');
  mkdirSync(pdfs);
  for (const { docId } of first10.filter((key) => !hasPicture(key))) {
    for (const end of ['json', 'run.json']) copyFileSync(path.join(out, `${docId}.${end}`), path.join(pdfs, `${docId}.${end}`));
  }
  assert.equal(score(['--results', pdfs, '--partial'], capture().log), 3);
  const exact = JSON.parse(readFileSync(path.join(pdfs, 'score-report.json'), 'utf8'));
  assert.equal(exact.launchMetrics.medicineAccuracyStrict.value, 1);
  assert.equal(exact.launchMetrics.unsupportedItems.value, 0);
  for (const kind of Object.values(exact.perKind)) if (kind.expected > 0) assert.equal(kind.precision, 1);

  // Without --partial the other 190 documents count as missed, so the launch check fails.
  assert.equal(score(['--results', out], capture().log), 1);
});

test('fake mode reads flagged pages from their picture through to a merged reading', () => {
  const read = [];
  for (const key of first10.filter(hasPicture)) {
    const { reading } = JSON.parse(readFileSync(path.join(work, 'fake', `${key.docId}.run.json`), 'utf8'));
    const { items } = JSON.parse(readFileSync(path.join(work, 'fake', `${key.docId}.json`), 'utf8'));
    assert.equal(reading.rereadFailedPages, 0, key.docId);
    for (const pages of [reading.hardPages, reading.imageRereadPages]) if (pages.length > 0) {
      assert.ok(items.some((item) => item.checkReasons.includes('read_from_image')), key.docId);
      assert.ok(items.every((item) => !item.checkReasons.includes('reread_failed')), key.docId);
    }
    read.push(...reading.hardPages.map(() => 'hard'), ...reading.imageRereadPages.map(() => 'picture'));
  }
  assert.ok(read.includes('hard'), 'the first 10 documents hold a hard page');
});

test('a list name the worker adds is not counted as unsupported; the same words from the reader are', async () => {
  const count = (report) => [report.launchMetrics.unsupportedItems.unsupported, report.launchMetrics.listNamesNotCounted.count];
  const added = JSON.parse(readFileSync(path.join(work, 'fake', 'score-report.json'), 'utf8'));
  assert.deepEqual(count(added), [0, 1], 'one of the first 10 documents has a diagnosis the worker names from its list');
  const { docId } = added.perDocument.find(({ listNamesNotCounted }) => listNamesNotCounted.length > 0);
  const { items } = JSON.parse(readFileSync(path.join(work, 'fake', `${docId}.json`), 'utf8'));
  const { fields: { name } } = items.find((item) => item.kind === 'diagnosis' && item.fields.name.endsWith(')'));

  // The reader now answers with the very words the worker would have shown.
  const answer = FakePageModelClient.prototype.readPage;
  const out = path.join(work, 'fake-own-words');
  FakePageModelClient.prototype.readPage = async function readPage(request) {
    const read = await answer.call(this, request);
    for (const item of read.answer.items) if (request.image && item.kind === 'diagnosis' && name.startsWith(item.name)) item.name = name;
    return read;
  };
  try {
    assert.equal(await run(['--i-confirm-fictional-documents', '--fake', '--docs', docs, '--out', out, '--only', docId], capture().log), 0);
  } finally { FakePageModelClient.prototype.readPage = answer; }
  assert.equal(score(['--results', out, '--partial'], capture().log), 1);
  const own = JSON.parse(readFileSync(path.join(out, `${docId}.json`), 'utf8')).items;
  assert.ok(own.some((item) => item.fields.name === name), 'the same name on the item');
  assert.deepEqual(count(JSON.parse(readFileSync(path.join(out, 'score-report.json'), 'utf8'))), [1, 0]);
});

test('fake runs are deterministic: the same payloads twice', async () => {
  const again = path.join(work, 'fake-again');
  assert.equal(await run(['--i-confirm-fictional-documents', '--fake', '--docs', docs, '--out', again, '--limit', '10'],
    capture().log), 0);
  for (const key of first10) {
    assert.equal(readFileSync(path.join(again, `${key.docId}.json`), 'utf8'),
      readFileSync(path.join(work, 'fake', `${key.docId}.json`), 'utf8'), key.docId);
  }
});

const resultsIn = (out) => readdirSync(out).filter((name) => /^D\d+\.json$/.test(name)).length;
const summaryOf = (out) => JSON.parse(readFileSync(path.join(out, 'run-summary.json'), 'utf8'));

test('--max-usd stops starting documents before the limit is passed, exits 4, and a higher limit finishes the rest', async () => {
  const out = path.join(work, 'limited');
  const go = async (...extra) => {
    const { lines, log } = capture();
    const code = await run(['--i-confirm-fictional-documents', '--fake', '--docs', docs, '--out', out, '--limit', '10', ...extra], log);
    noDocumentText(lines);
    return { code, text: lines.join('\n') };
  };
  const first = await go('--max-usd', '1.6');
  assert.equal(first.code, 4);
  assert.match(first.text, /STOPPED at the spending limit of \$1\.60: \d documents not read\./);
  const done = resultsIn(out);
  assert.ok(done > 0 && done < 10, `${done} documents`);
  const stopped = summaryOf(out);
  assert.equal(stopped.stoppedAtLimit, true);
  assert.equal(stopped.partial, true);
  assert.ok(stopped.spentUsd > 0 && stopped.spentUsd <= 1.6);
  assert.ok(Math.abs(stopped.spentUsd - stopped.totalUsd) < 1e-4, 'the record and the results agree');

  // The same limit again starts nothing and spends nothing: the limit is for the directory, not for one run.
  const again = await go('--max-usd', '1.6');
  assert.equal(again.code, 4);
  assert.equal(resultsIn(out), done);
  assert.equal(summaryOf(out).spentUsd, stopped.spentUsd);

  // A higher limit goes on from there and reads only the rest, once each.
  const rest = await go('--max-usd', '50');
  assert.equal(rest.code, 0);
  assert.match(rest.text, new RegExp(`${done} already done \\(skipped\\); ${10 - done} to read`));
  assert.equal(resultsIn(out), 10);
  const starts = readFileSync(path.join(out, SPEND_FILE), 'utf8').trim().split('\n').map((line) => JSON.parse(line))
    .filter((entry) => entry.event === 'start').map((entry) => entry.docId);
  assert.deepEqual([...starts].sort(), first10.map((key) => key.docId));
  // The readings are the same as without a limit.
  for (const key of first10) {
    assert.equal(readFileSync(path.join(out, `${key.docId}.json`), 'utf8'),
      readFileSync(path.join(work, 'fake', `${key.docId}.json`), 'utf8'), key.docId);
  }
});

test('a document the limit catches half way is not kept as a result', async () => {
  const worker = loadWorker();
  const config = workerConfig(worker, { fake: true });
  const context = { worker, config, fake: true, docsDir: docs, manifest, facilityId: DEMO_FACILITY_ID,
    settings: runSettings(config, { fake: true, facilityId: DEMO_FACILITY_ID }) };
  const key = first10.find((candidate) => candidate.pages >= 3);
  let spent = 0;
  const spending = { add: (amount) => { spent += amount; }, atLimit: () => spent > 0.03 };
  await assert.rejects(processDocument(context, key, new AbortController().signal, spending),
    (error) => error.code === 'SPENDING_LIMIT');
  assert.ok(spent > 0.03);
});

test('--partial leaves out a document the spending limit stopped, and names it', async () => {
  const from = path.join(work, 'fake');
  const out = path.join(work, 'stopped-one');
  mkdirSync(out, { recursive: true });
  const [stopped, ...rest] = first10;
  for (const { docId } of rest) for (const end of ['json', 'run.json']) copyFileSync(path.join(from, `${docId}.${end}`), path.join(out, `${docId}.${end}`));
  const record = (code) => writeFileSync(path.join(out, `${stopped.docId}.run.json`),
    JSON.stringify({ docId: stopped.docId, status: 'failed', mode: 'fake', code }));
  record('SPENDING_LIMIT');
  const { lines, log } = capture();
  assert.equal(score(['--results', out, '--partial'], log), 3);
  assert.match(lines.join('\n'), new RegExp(`Left out, stopped by the spending limit and not read: ${stopped.docId}\\.`));
  assert.equal(JSON.parse(readFileSync(path.join(out, 'score-report.json'), 'utf8')).documents.total, 9);
  assert.match(readFileSync(path.join(out, 'score-summary.md'), 'utf8'), new RegExp(`spending limit and not read: ${stopped.docId}`));
  record('AI_TIMEOUT');
  score(['--results', out, '--partial'], capture().log);
  assert.equal(JSON.parse(readFileSync(path.join(out, 'score-report.json'), 'utf8')).documents.total, 10, 'any other failure still counts');
});

test('a bad --max-usd or --sample is refused before anything is read', async () => {
  for (const extra of [['--max-usd', '0'], ['--max-usd', 'lots'], ['--max-usd=-5'], ['--sample', 'handwritten=999'],
    ['--sample', 'typed=2', '--limit', '3']]) {
    const { lines, log } = capture();
    const out = path.join(work, 'bad-option');
    assert.equal(await run(['--i-confirm-fictional-documents', '--fake', '--docs', docs, '--out', out, ...extra], log), 2);
    assert.match(lines.at(-1), /^refused: /);
    assert.equal(existsSync(out), false);
  }
});

test('--sample reads its fixed documents only and marks the run partial', async () => {
  // Only the first 10 documents are generated here, so the kit's keys are cut to those for this test.
  const small = path.join(work, 'small-keys');
  mkdirSync(small, { recursive: true });
  const keysText = first10.map((key) => JSON.stringify(key)).join('\n') + '\n';
  writeFileSync(path.join(small, 'keys.jsonl'), keysText);
  writeFileSync(path.join(small, 'manifest.json'), JSON.stringify({ ...manifest, count: 10, keysSha256: sha256Hex(Buffer.from(keysText)) }));
  const out = path.join(work, 'sample');
  const { lines, log } = capture();
  assert.equal(await run(['--i-confirm-fictional-documents', '--fake', '--keys', small, '--docs', docs, '--out', out,
    '--sample', 'handwritten=2,typed=1'], log), 0);
  assert.match(lines.join('\n'), /PARTIAL: 3 of the kit's 10 documents\. The result can never be a launch pass\./);
  assert.match(lines.at(-1), /^next: .* --partial$/);
  const summary = summaryOf(out);
  assert.deepEqual([summary.partial, summary.selection, summary.documentsDone], [true, { sample: 'handwritten=2,typed=1' }, 3]);
  const expected = stratifiedSample(first10, { handwritten: 2, typed: 1 });
  assert.equal(expected.filter((key) => groupOf(key) === 'handwritten').length, 2);
  for (const key of expected) assert.ok(existsSync(path.join(out, `${key.docId}.json`)), key.docId);
});

test('the kit\'s pictures have the size the cost estimate uses', () => {
  const pictures = first10.filter(hasPicture);
  assert.ok(pictures.length > 0);
  for (const key of pictures) {
    const bytes = readFileSync(path.join(docs, key.file));
    assert.deepEqual({ width: bytes.readUInt32BE(16), height: bytes.readUInt32BE(20) }, PICTURE, key.docId);
  }
});

test('a file that is not the kit\'s generated document is refused (sha256 not in the manifest)', async () => {
  const tampered = path.join(work, 'tampered');
  mkdirSync(tampered, { recursive: true });
  for (const name of readdirSync(docs)) copyFileSync(path.join(docs, name), path.join(tampered, name));
  const target = path.join(tampered, first10[0].file);
  const bytes = readFileSync(target);
  bytes[bytes.length - 1] ^= 0xff;
  writeFileSync(target, bytes);
  const out = path.join(work, 'tampered-out');
  const { lines, log } = capture();
  assert.equal(await run(['--i-confirm-fictional-documents', '--fake', '--docs', tampered, '--out', out,
    '--only', first10[0].docId], log), 1);
  const record = JSON.parse(readFileSync(path.join(out, `${first10[0].docId}.run.json`), 'utf8'));
  assert.equal(record.status, 'failed');
  assert.equal(record.code, 'DOCUMENT_NOT_IN_MANIFEST');
  assert.equal(existsSync(path.join(out, `${first10[0].docId}.json`)), false);
  assert.match(lines.join('\n'), /FAILED code=DOCUMENT_NOT_IN_MANIFEST/);
});

test('a resumed run never reuses results made in another mode or with other settings', async () => {
  const out = path.join(work, 'fake');
  const fakeSettings = JSON.parse(readFileSync(path.join(out, `${first10[0].docId}.run.json`), 'utf8')).settings;
  assert.equal(fakeSettings.mode, 'fake');
  const realSettings = { ...fakeSettings, mode: 'real' };
  assert.equal(isDone(out, first10[0].docId, fakeSettings), true);
  assert.equal(isDone(out, first10[0].docId, realSettings), false);
  assert.equal(conflictingResults(out, first10, realSettings).length, 10);
  assert.equal(isDone(out, first10[0].docId, { ...fakeSettings, firstPassModel: 'claude-other' }), false);

  // The same fake run with other text reading features is refused rather than mixed into this directory.
  const before = process.env.OCR_TEXTRACT_FEATURES;
  process.env.OCR_TEXTRACT_FEATURES = 'layout';
  try {
    const { lines, log } = capture();
    assert.equal(await run(['--i-confirm-fictional-documents', '--fake', '--docs', docs, '--out', out, '--limit', '10'],
      log), 2);
    assert.match(lines.at(-1), /refused: .* already holds 10 results from a different run/);
  } finally {
    if (before === undefined) delete process.env.OCR_TEXTRACT_FEATURES; else process.env.OCR_TEXTRACT_FEATURES = before;
  }
});

test('the scorer refuses a results directory that mixes fake and real records', () => {
  const mixed = path.join(work, 'mixed');
  mkdirSync(mixed, { recursive: true });
  for (const key of first10.slice(0, 2)) {
    copyFileSync(path.join(work, 'fake', `${key.docId}.json`), path.join(mixed, `${key.docId}.json`));
    copyFileSync(path.join(work, 'fake', `${key.docId}.run.json`), path.join(mixed, `${key.docId}.run.json`));
  }
  const recordFile = path.join(mixed, `${first10[1].docId}.run.json`);
  writeFileSync(recordFile, JSON.stringify({ ...JSON.parse(readFileSync(recordFile, 'utf8')), mode: 'real' }));
  const { lines, log } = capture();
  assert.equal(score(['--results', mixed, '--partial'], log), 2);
  assert.match(lines.at(-1), /mixes run modes/);
});

test('an uploaded PDF version is deleted from the test bucket after reading, and after a failure', async () => {
  const sdk = createRequire(path.join(DEFAULT_WORKER_DIR, 'package.json'))('@aws-sdk/client-s3');
  const sent = [];
  const s3 = { send: async (command) => { sent.push([command.constructor.name, command.input]);
    return command instanceof sdk.PutObjectCommand ? { VersionId: 'v-1' } : {}; } };
  class Reader { async readExact(job) { return { bucket: job.storageBucket, key: job.storageKey, versionId: job.objectVersionId }; } }
  const context = { worker: { s3Sdk: sdk, s3reader: { S3ExactDocumentReader: Reader } }, config: {}, s3,
    bucket: 'test-bucket', prefix: 'kit/' };
  const key = { file: 'D999-test.pdf', mediaType: 'application/pdf' };
  const document = { bytes: Buffer.from('%PDF fictional'), sha256Hex: 'x' };
  const done = await withUploadedDocument(context, key, document, new AbortController().signal, async (verified) => {
    assert.equal(sent.some(([name]) => name === 'DeleteObjectCommand'), false, 'not deleted before reading');
    return verified.versionId;
  });
  assert.deepEqual(done, { result: 'v-1', versionId: 'v-1', cleanup: 'deleted' });
  assert.deepEqual(sent.at(-1), ['DeleteObjectCommand', { Bucket: 'test-bucket', Key: 'kit/D999-test.pdf', VersionId: 'v-1' }]);
  sent.length = 0;
  await assert.rejects(withUploadedDocument(context, key, document, new AbortController().signal, async () => {
    throw new Error('textract failed');
  }), /textract failed/);
  assert.deepEqual(sent.map(([name]) => name), ['PutObjectCommand', 'DeleteObjectCommand']);
});

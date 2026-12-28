// Held-out and tuning sets (TEST-ONLY.json, label.mjs seal --use), and the worker's dose checks on saved readings.
import assert from 'node:assert/strict';
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { after, test } from 'node:test';
import { main as label } from '../label.mjs';
import { loadKeys } from '../lib/kit.mjs';
import { chooseUse, loadSealedPages, loadTestOnly, recordSealed, SEALED_PAGES_FILE, useOf } from '../lib/set-use.mjs';
import { main as score } from '../score.mjs';

const work = mkdtempSync(path.join(os.tmpdir(), 'kit-use-'));
/** The record of sealed pages these tests use, never the kit's own. */
const record = path.join(work, 'sealed-pages.json');
after(() => rmSync(work, { recursive: true, force: true }));
const capture = () => { const lines = []; return { lines, log: (line) => lines.push(line) }; };
const readJson = (file) => JSON.parse(readFileSync(file, 'utf8'));

let sets = 0;
/** A one-page set with two invented medicines, and a saved reading of it (the first strength read as `read`). */
function makeSet({ read = '500mg', mode = 'real' } = {}) {
  const dir = path.join(work, `set-${sets += 1}`);
  for (const name of ['keys', 'documents', 'results']) mkdirSync(path.join(dir, name), { recursive: true });
  const lines = ['Examplol 50mg od', 'Samplomycin 1g tds'];
  const med = (n, name, strength, frequency) => ({ id: `L001-i0${n}`, kind: 'medicine', page: 1, lines: [n], asWritten: lines[n - 1],
    fields: { name, strength, form: null, route: null, frequency, duration: null, status: 'new' }, prescription: null, trap: null });
  const key = { docId: 'L001', file: 'L001.jpg', mediaType: 'image/jpeg', pages: 1, documentKind: 'prescription',
    difficulty: 'handwritten', traps: [], fictional: true, identity: null,
    text: [{ page: 1, lines: lines.map((text, index) => ({ n: index + 1, text, handwritten: true })) }],
    items: [med(1, 'Examplol', '50mg', 'od'), med(2, 'Samplomycin', '1g', 'tds')] };
  writeFileSync(path.join(dir, 'documents', key.file), `fictional page ${sets}`);
  writeFileSync(path.join(dir, 'keys', 'keys.jsonl'), JSON.stringify(key) + '\n');
  const items = key.items.map((item, index) => ({ id: `it-${String(index).padStart(16, '0')}`, kind: 'medicine', asWritten: item.asWritten,
    plain: '', dateAsWritten: null, page: 1, lineIds: [`p1-l${index + 1}`], box: { left: 0, top: index / 10, width: 1, height: 0.05 },
    confidence: 'clear', checkReasons: [], checkReason: null, readBy: 'first_pass',
    fields: index === 0 ? { ...item.fields, strength: read } : item.fields, prescription: null }));
  writeFileSync(path.join(dir, 'results', 'L001.json'), JSON.stringify({ contract: 'hid-paper-reading-v2', identity: {},
    pages: [{ page: 1, flagged: false, flagReasons: [], lines: lines.map((text, index) => ({ id: `p1-l${index + 1}`, text })) }],
    items, reading: { status: 'read' } }));
  writeFileSync(path.join(dir, 'results', 'L001.run.json'), JSON.stringify({ status: 'done', mode }));
  return setIn(dir);
}
/** Seals and scores the set in a folder. */
function setIn(dir) {
  const keysDir = path.join(dir, 'keys');
  const sealAs = (...more) => { const out = capture(); return { code: label(['seal', '--keys', keysDir, '--docs',
    path.join(dir, 'documents'), ...more], out.log, record), lines: out.lines }; };
  return { dir, keysDir, seal: sealAs, sealHeldOut: () => sealAs('--use', 'held_out'),
    score: (...more) => { const out = capture(); return { code: score(['--results', path.join(dir, 'results'), '--keys', keysDir, ...more], out.log, record),
      lines: out.lines }; }, report: () => readJson(path.join(dir, 'results', 'score-report.json')) };
}

test('TEST-ONLY.json names exactly the kit\'s committed set, and that set counts as held out', () => {
  const { manifest } = loadKeys();
  const { kitSet } = loadTestOnly();
  assert.deepEqual(kitSet, { seed: manifest.seed, count: 200, keysSha256: manifest.keysSha256 });
  assert.equal(useOf(manifest), 'held_out');
  assert.equal(useOf({ files: { 'x.png': 'f'.repeat(64) } }), 'not_marked', 'documents from another seed are not the kit\'s set');
});

test('the first seal must say what the set is for; the score says how it was sealed', () => {
  const held = makeSet({ read: '50mg' });
  const unsaid = held.seal();
  assert.equal(unsaid.code, 1);
  assert.match(unsaid.lines.at(-1), /--use held_out or --use tuning/);
  assert.equal(existsSync(path.join(held.keysDir, 'manifest.json')), false);
  assert.equal(held.sealHeldOut().code, 0);
  assert.equal(held.seal().code, 0, 'sealed again it keeps its use');
  assert.equal(readJson(path.join(held.keysDir, 'manifest.json')).use, 'held_out');
  const result = held.score();
  assert.equal(result.code, 3, 'still never the launch pass');
  assert.match(result.lines[0], /^NOT A LAUNCH RESULT/);
  assert.match(result.lines[1], /marked as held out; none is on the kit's record of pages sealed for tuning/);
  assert.equal(held.report().setUse.countsAsResult, true);
});

test('a tuning set\'s score is never called a result, whether good or bad', () => {
  for (const read of ['50mg', '500mg']) {
    const tuning = makeSet({ read });
    assert.match(tuning.seal('--use', 'tuning').lines.at(-1), /as tuning/);
    const result = tuning.score();
    assert.equal(result.code, 3);
    assert.match(result.lines[0], /^NOT A RESULT \(tuning set\)/);
    assert.doesNotMatch(result.lines[0], /PASS|FAIL|thresholds met/);
    assert.equal(tuning.report().setUse.countsAsResult, false);
    assert.equal(tuning.report().pass, false);
    const summary = readFileSync(path.join(tuning.dir, 'results', 'score-summary.md'), 'utf8');
    assert.match(summary, /this score is not a result/);
  }
});

test('the use cannot be changed: not by sealing again, not by editing the manifest, not for the kit\'s own pages', () => {
  const set = makeSet();
  assert.equal(set.seal('--use', 'tuning').code, 0);
  const refused = set.seal('--use', 'held_out');
  assert.equal(refused.code, 1);
  assert.match(refused.lines.at(-1), /already sealed as tuning/);
  assert.match(set.seal().lines.at(-1), /as tuning/, 'sealed again without --use it stays what it was');
  const file = path.join(set.keysDir, 'manifest.json');
  writeFileSync(file, readFileSync(file, 'utf8').replace('"tuning"', '"held_out"'));
  const edited = set.score();
  assert.equal(edited.code, 2);
  assert.match(edited.lines[0], /changed after it was sealed/);
  assert.equal(set.seal('--use', 'training').code, 1);
  const { manifest } = loadKeys();
  const [name, digest] = Object.entries(manifest.files)[0];
  assert.throws(() => chooseUse('tuning', { [name]: digest }, null), /test only/);
  const listed = { handLabelledSets: [{ name: 'a', files: ['a'.repeat(64)] }] };
  assert.throws(() => chooseUse('tuning', { 'p.jpg': 'a'.repeat(64) }, null, { testOnly: listed }), /TEST-ONLY\.json/);
  assert.equal(chooseUse('held_out', { 'p.jpg': 'a'.repeat(64) }, null, { testOnly: listed }), 'held_out');
  assert.throws(() => chooseUse(undefined, { 'p.jpg': 'a'.repeat(64) }, null), /--use held_out or --use tuning/);
});

test('a page sealed for tuning is never held out later, whatever folder it is in; nor the other way round', () => {
  const tuning = makeSet();
  assert.equal(tuning.seal('--use', 'tuning').code, 0);
  const copy = path.join(work, 'copied-tuning');
  cpSync(tuning.dir, copy, { recursive: true });
  rmSync(path.join(copy, 'keys', 'manifest.json'));
  const copied = setIn(copy).sealHeldOut();
  assert.equal(copied.code, 1);
  assert.match(copied.lines.at(-1), /already sealed as tuning/);
  // In one folder: the page is taken out, another is sealed, and it is put back.
  const other = makeSet({ read: '50mg' });
  assert.equal(other.sealHeldOut().code, 0);
  cpSync(path.join(tuning.dir, 'documents'), path.join(other.dir, 'documents'), { recursive: true });
  assert.match(other.seal().lines.at(-1), /already sealed as tuning/);
  // A held-out page copied to another folder is not for tuning.
  const held = makeSet({ read: '50mg' });
  assert.equal(held.sealHeldOut().code, 0);
  const heldCopy = path.join(work, 'copied-held');
  cpSync(held.dir, heldCopy, { recursive: true });
  rmSync(path.join(heldCopy, 'keys', 'manifest.json'));
  assert.match(setIn(heldCopy).seal('--use', 'tuning').lines.at(-1), /already sealed as held_out/);
  // A held-out set with a page on the record as tuning (sealed elsewhere, or a record merged later) is not scored.
  recordSealed('tuning', readJson(path.join(held.keysDir, 'manifest.json')).files, record);
  const refused = held.score();
  assert.equal(refused.code, 2);
  assert.match(refused.lines[0], /sealed for tuning/);
});

test('the kit\'s own record of sealed pages is well formed, and a damaged one is refused, not ignored', () => {
  const own = loadSealedPages(SEALED_PAGES_FILE);
  assert.ok(own.held_out instanceof Set && own.tuning instanceof Set);
  const damaged = path.join(work, 'damaged.json');
  writeFileSync(damaged, '{"tuning": "all"}');
  assert.throws(() => loadSealedPages(damaged), /cannot be read/);
});

test('a set sealed before sets were marked is scored, and said not to be marked', () => {
  const old = makeSet({ read: '50mg' });
  old.sealHeldOut();
  const file = path.join(old.keysDir, 'manifest.json');
  const { use, useCheck, ...before } = readJson(file);
  assert.ok(use && useCheck);
  writeFileSync(file, JSON.stringify(before));
  assert.match(old.score().lines[1], /not marked as held out or tuning/);
  assert.equal(old.report().setUse.countsAsResult, false);
});

test('labels must say of every line whether it is handwritten', () => {
  const set = makeSet();
  const file = path.join(set.keysDir, 'keys.jsonl');
  const key = JSON.parse(readFileSync(file, 'utf8'));
  delete key.text[0].lines[0].handwritten;
  writeFileSync(file, JSON.stringify(key) + '\n');
  assert.match(set.seal().lines.join('\n'), /LINE_HANDWRITTEN \(page 1 line 1/);
  for (const line of key.text[0].lines) line.handwritten = false;
  writeFileSync(file, JSON.stringify(key) + '\n');
  assert.match(set.seal().lines.join('\n'), /NO_HANDWRITTEN_LINE/);
});

function limitsFile(name, change = {}) {
  const file = path.join(work, name);
  writeFileSync(file, JSON.stringify({ schema: 'hid.ocr.dose-limits/v1', version: 'test-1', status: 'fictional_test',
    source: { title: 'Invented', edition: 'none', pages: 'none' },
    entries: [{ medicine: 'Examplol', population: 'adult', strengths: [{ value: 50, unit: 'mg' }], maxSingleDose: { value: 100, unit: 'mg' } }],
    ...change }));
  return file;
}

test('dose checks on saved readings: before and after, fictional limits named, launch measures unchanged', () => {
  const set = makeSet({ read: '500mg' });
  set.sealHeldOut();
  set.score();
  const without = set.report();
  const saved = readFileSync(path.join(set.dir, 'results', 'L001.json'), 'utf8');
  const result = set.score('--dose-limits', limitsFile('fictional.json'));
  assert.match(result.lines.join('\n'), /FICTIONAL TEST LIMITS.*before 1 of 2.*after 0 of 2/);
  const report = set.report();
  assert.deepEqual([report.doseLimits.before.wrongDosesNotFlagged.count, report.doseLimits.after.wrongDosesNotFlagged.count], [1, 0]);
  assert.deepEqual([report.doseLimits.status, report.doseLimits.countsAsResult, report.doseLimits.medicinesInLimitsFile], ['fictional_test', false, 1]);
  assert.deepEqual(report.doseLimits.reasons, { dose_above_limit: 1, strength_not_listed: 1 });
  assert.deepEqual([report.launchMetrics, report.scores, report.pass], [without.launchMetrics, without.scores, without.pass]);
  assert.equal(readFileSync(path.join(set.dir, 'results', 'L001.json'), 'utf8'), saved, 'the saved reading is not touched');
  assert.match(readFileSync(path.join(set.dir, 'results', 'score-summary.md'), 'utf8'), /do not count as a result/);
});

test('an unsigned limits file is named as unsigned and refused; an unreadable one is refused', () => {
  const set = makeSet();
  set.sealHeldOut();
  for (const change of [{ status: 'pharmacist_signed' }, { status: 'draft' }]) {
    const result = set.score('--dose-limits', limitsFile('unsigned.json', change));
    assert.equal(result.code, 2);
    assert.match(result.lines[0], /NOT SIGNED by a pharmacist/);
  }
  assert.equal(set.score('--dose-limits', path.join(work, 'none.json')).code, 2);
});

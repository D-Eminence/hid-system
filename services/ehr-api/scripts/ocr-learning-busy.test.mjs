// The busy refusals of 0172, 0173 and 0174, live, through this runner (database review of #443, 27 December 2026,
// finding 6). Before that fix the three files took their strong locks without NOWAIT: behind a session that keeps
// ocr.validations or identity.facilities busy the apply waited the runner's 5 s lock_timeout while it held what it
// already had, and then failed with the server's "canceling statement due to lock timeout", which the dry run does not
// retry. Now each file takes its locks in one NOWAIT step, at most 5 s, and refuses in its own words; and each file run
// a second time says it is already applied.
//
// Runs only when HID_BUSY_CASE_ADMIN_URL names a superuser of a disposable PostgreSQL 16 with pgvector (skipped
// otherwise, so a run without a database is unchanged). It makes its own database and NOSUPERUSER NOBYPASSRLS
// migrator there, applies the files before 0172 with this runner, and drops both at the end. Fictional data only: the
// database has none.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { copyFile, mkdtemp, readFile, readdir, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import pg from 'pg';

const scripts = path.dirname(fileURLToPath(import.meta.url));
const migrations = path.resolve(scripts, '../database/migrations');
const adminUrl = process.env.HID_BUSY_CASE_ADMIN_URL;
const QUIETER = 'nothing applied; run the release again at a quieter time';
// Each file, what another session keeps busy, how, the words of the refusal, and a table that the file locks (or
// reads) and that must stay readable while it is refused.
const CASES = [
  { file: '0172_ocr_correction_observations.sql', hold: 'lock table identity.facilities in row exclusive mode',
    names: 'identity.facilities', reads: 'identity.facilities' },
  { file: '0173_ocr_learning_rules.sql', hold: 'lock table ocr.validations in access share mode',
    names: 'identity.facilities, ocr.validations or audit.events', reads: 'ocr.validations' },
  { file: '0174_ocr_reading_corrections.sql', hold: 'lock table ocr.correction_observations in access share mode',
    names: 'ocr.correction_observations', reads: 'ocr.correction_observations' },
];

function runner(url, directory, args = [], extra = {}) {
  const env = { PATH: process.env.PATH, NODE_ENV: 'test', DATABASE_URL: url, DATABASE_SSL: 'false',
    MIGRATION_TARGET: 'rds', HID_TEST_MIGRATION_DIRECTORY: directory, ...extra };
  const started = Date.now();
  return new Promise((resolve) => {
    execFile(process.execPath, [path.join(scripts, 'apply-migrations.mjs'), ...args], { env, timeout: 600_000 },
      (error, stdout, stderr) => resolve({ ok: !error, stdout, stderr, ms: Date.now() - started }));
  });
}

test('0172, 0173 and 0174 refuse with their own words while a table they lock is busy, block nobody meanwhile, and '
  + 'say so when already applied', { skip: adminUrl ? false : 'HID_BUSY_CASE_ADMIN_URL is not set' }, async () => {
  const suffix = randomBytes(5).toString('hex');
  const database = `hid_busy_ocr_${suffix}`;
  const migrator = `hid_busy_migrator_${suffix}`;
  const password = randomBytes(18).toString('hex');
  const admin = new pg.Client({ connectionString: adminUrl });
  await admin.connect();
  const directory = await mkdtemp(path.join(tmpdir(), 'hid-ocr-busy-'));
  const clients = [];
  const connect = async (user, secret) => {
    const url = new URL(adminUrl);
    url.username = user;
    url.password = secret;
    url.pathname = `/${database}`;
    const client = new pg.Client({ connectionString: url.href });
    client.on('error', () => {});
    await client.connect();
    clients.push(client);
    return { client, url: url.href };
  };
  const add = (name) => copyFile(path.join(migrations, name), path.join(directory, name));
  try {
    assert.equal((await admin.query('select rolsuper from pg_roles where rolname = current_user')).rows[0].rolsuper, true);
    await admin.query(`create role ${migrator} login nosuperuser nobypassrls createrole password '${password}'`);
    await admin.query(`create database ${database} owner ${migrator}`);
    const { client: setup } = await connect(new URL(adminUrl).username, decodeURIComponent(new URL(adminUrl).password));
    await setup.query('create extension vector with schema public; create extension pgcrypto with schema public; '
      + 'create extension "uuid-ossp" with schema public');
    const files = (await readdir(migrations)).filter((name) => /^\d{4}_[a-z0-9_]+\.sql$/.test(name)
      && name < CASES[0].file);
    for (const name of files) await add(name);
    const { client: owner, url } = await connect(migrator, password);
    const { client: holder } = await connect(migrator, password);
    const { client: reader } = await connect(migrator, password);
    const base = await runner(url, directory);
    assert.ok(base.ok, base.stderr);
    const ledger = async () => (await owner.query('select count(*)::int as n from migration.schema_migrations'))
      .rows[0].n;
    assert.equal(await ledger(), files.length);

    // The dry run of all three while ocr.validations is busy: 0172 already holds its lock in the same transaction, so
    // 0173 does not wait, says so, and the runner tries the whole dry run again.
    for (const { file } of CASES) await add(file);
    await holder.query('begin');
    await holder.query(CASES[1].hold);
    const dry = await runner(url, directory, ['--dry-run'],
      { HID_TEST_DRY_RUN_ATTEMPTS: '2', HID_TEST_DRY_RUN_PAUSE_MS: '100' });
    assert.equal(dry.ok, false);
    assert.deepEqual(dry.stdout.split('\n').filter((line) => /^Dry run attempt /.test(line)), [
      `Dry run attempt 1 of 2: ${CASES[1].file} was busy; rolled back, trying again in 100 ms`,
      `Dry run attempt 2 of 2: ${CASES[1].file} was busy; no attempt left`]);
    assert.match(dry.stderr, /0173: .* is busy, and this transaction already holds an earlier migration's locks, so it does not wait; nothing applied; run the release again at a quieter time/);
    assert.doesNotMatch(dry.stderr, /lock timeout/);
    await holder.query('rollback');
    assert.equal(await ledger(), files.length);
    const clear = await runner(url, directory, ['--dry-run']);
    assert.ok(clear.ok, clear.stderr);
    assert.equal(await ledger(), files.length);

    // The apply, one file at a time.
    for (const { file } of CASES) await rm(path.join(directory, file));
    const report = [];
    let applied = files.length;
    for (const { file, hold, names, reads } of CASES) {
      await add(file);
      const number = file.slice(0, 4);
      await holder.query('begin');
      await holder.query(hold);
      const applying = runner(url, directory);
      await new Promise((resolve) => setTimeout(resolve, 2_000));
      const readStarted = Date.now();
      await reader.query(`select count(*) from ${reads}`);
      const readMs = Date.now() - readStarted;
      const refused = await applying;
      assert.equal(refused.ok, false, file);
      assert.match(refused.stderr, new RegExp(`^Migration failed: ${number}: ${names.replaceAll('.', '\\.')} stayed busy `
        + `for 5 seconds; ${QUIETER}$`, 'm'));
      assert.doesNotMatch(refused.stderr, /lock timeout/);
      assert.ok(refused.ms >= 4_500 && refused.ms < 30_000, `${file} was refused after ${refused.ms} ms`);
      assert.ok(readMs < 1_000, `a read of ${reads} while ${file} was refused took ${readMs} ms`);
      assert.equal(await ledger(), applied);
      await holder.query('rollback');
      const after = await runner(url, directory);
      assert.ok(after.ok, after.stderr);
      assert.match(after.stdout, new RegExp(`Applied ${file.replaceAll('.', '\\.')}`));
      applied += 1;
      report.push(`${number} refused after ${refused.ms} ms, a read of ${reads} took ${readMs} ms`);
    }
    assert.match((await runner(url, directory, ['--plan'])).stdout, /^0 pending migration\(s\)/);

    // Each file a second time: already applied, not a complaint about what a later file changed.
    for (const { file } of CASES) {
      const sql = await readFile(path.join(migrations, file), 'utf8');
      await owner.query('begin');
      await assert.rejects(owner.query(sql), { code: '55000', message: `${file.slice(0, 4)}: already applied` });
      await owner.query('rollback');
    }
    process.stdout.write(`# OCR learning busy cases: ${report.join('; ')}\n`);
  } finally {
    for (const client of clients) await client.end().catch(() => {});
    await admin.query(`drop database if exists ${database} with (force)`).catch(() => {});
    await admin.query(`drop role if exists ${migrator}`).catch(() => {});
    await admin.end();
    await rm(directory, { recursive: true, force: true });
  }
});

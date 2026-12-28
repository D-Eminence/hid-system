// 0186 (billing gap 2A, the counter default; number provisional, so the file is found by its name's ending and the
// number read from it) run by plain psql -f, outside one transaction, where each statement commits on its own (the
// backend review of 7 December 2026, nit N1). Step 0's mark (hid.m0186_locked) lasts for its transaction only, and
// precondition 1a, step 2 (the new function, its grants and comment) and step 3 (the two bodies) each check it first.
// So with ON_ERROR_STOP psql stops at 1a; without it, steps 2 and 3 refuse in the same words and step 4 finds the new
// function missing. Either way nothing outside the session's pg_temp is made or changed, and the file then applies
// in one transaction (psql --single-transaction with ON_ERROR_STOP, as the runbook says).
//
// Runs only when HID_BUSY_CASE_ADMIN_URL names a superuser of a disposable PostgreSQL 16 with pgvector, and needs psql
// (HID_PSQL, else psql on PATH); skipped otherwise, so a run without a database is unchanged. It makes its own database
// and NOSUPERUSER NOBYPASSRLS migrator there (named from HID_BUSY_CASE_PREFIX, default hid_busy), applies the files
// before 0186 with this runner (a copy of the migration folder without 0186 and later files), and drops both at the
// end. Fictional data only: the database has none.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { copyFile, mkdtemp, readdir, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import pg from 'pg';

const scripts = path.dirname(fileURLToPath(import.meta.url));
const migrations = path.resolve(scripts, '../database/migrations');
const adminUrl = process.env.HID_BUSY_CASE_ADMIN_URL;
const psqlPath = process.env.HID_PSQL || 'psql';
const prefix = process.env.HID_BUSY_CASE_PREFIX || 'hid_busy';

function runner(url, directory) {
  const env = { PATH: process.env.PATH, NODE_ENV: 'test', DATABASE_URL: url, DATABASE_SSL: 'false',
    MIGRATION_TARGET: 'rds', HID_TEST_MIGRATION_DIRECTORY: directory };
  return new Promise((resolve) => {
    execFile(process.execPath, [path.join(scripts, 'apply-migrations.mjs')], { env, timeout: 600_000 },
      (error, stdout, stderr) => resolve({ ok: !error, stdout, stderr }));
  });
}

// psql as the migrator, -X (no psqlrc), the file with the given options; its exit status and its ERROR lines.
function psql(url, password, file, options) {
  return new Promise((resolve) => {
    execFile(psqlPath, ['-X', '-q', '-d', url, ...options, '-f', file],
      { env: { PATH: process.env.PATH, PGPASSWORD: password, PGCONNECT_TIMEOUT: '10' }, timeout: 120_000 },
      (error, stdout, stderr) => resolve({
        status: error ? error.code : 0,
        errors: [...stderr.matchAll(/^psql:.*?:\d+: ERROR: {2}(.*)$/gm)].map((match) => match[1]),
        stderr,
      }));
  });
}

test('0186 run by plain psql outside one transaction refuses at each step and leaves nothing outside pg_temp',
  { skip: adminUrl ? false : 'HID_BUSY_CASE_ADMIN_URL is not set' }, async () => {
  assert.match(prefix, /^[a-z][a-z0-9_]{0,30}$/);
  const [file, ...others] = (await readdir(migrations)).filter((name) => /^\d{4}_billing_counter_default\.sql$/.test(name));
  assert.ok(file, 'the migration file of billing gap 2A');
  assert.deepEqual(others, []);
  const number = file.slice(0, 4);
  const filePath = path.join(migrations, file);
  const suffix = randomBytes(5).toString('hex');
  const database = `${prefix}_${number}_${suffix}`;
  const migrator = `${prefix}_migrator_${suffix}`;
  const password = randomBytes(18).toString('hex');
  const admin = new pg.Client({ connectionString: adminUrl });
  await admin.connect();
  const before = await mkdtemp(path.join(tmpdir(), `hid-${number}-one-transaction-`));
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
  try {
    assert.equal((await admin.query('select rolsuper from pg_roles where rolname = current_user')).rows[0].rolsuper, true);
    await admin.query(`create role ${migrator} login nosuperuser nobypassrls createrole password '${password}'`);
    await admin.query(`create database ${database} owner ${migrator}`);
    const { client: setup } = await connect(new URL(adminUrl).username, decodeURIComponent(new URL(adminUrl).password));
    await setup.query('create extension vector with schema public; create extension pgcrypto with schema public; '
      + 'create extension "uuid-ossp" with schema public');
    const files = (await readdir(migrations)).filter((name) => /^\d{4}_[a-z0-9_]+\.sql$/.test(name) && name < file);
    for (const name of files) await copyFile(path.join(migrations, name), path.join(before, name));
    const { client: owner, url } = await connect(migrator, password);
    const base = await runner(url, before);
    assert.ok(base.ok, base.stderr);
    const psqlUrl = new URL(url);
    psqlUrl.password = '';

    // What 0186 makes or changes, and every function outside the system schemas (body, grants, settings, comment),
    // the ledger and the payment settings rows.
    const state = async () => (await owner.query(`
      select coalesce(to_regprocedure('commercial.default_where_paid(uuid)')::text, 'none') as helper,
             (select md5(proc.prosrc) from pg_proc proc
               where proc.oid = 'commercial.settings_json(uuid)'::regprocedure) as settings,
             (select md5(proc.prosrc) from pg_proc proc
               where proc.oid = 'commercial.payment_record(uuid,jsonb,bigint,text,text)'::regprocedure) as payment,
             (select md5(string_agg(proc.oid::regprocedure::text || ' ' || md5(proc.prosrc) || ' '
                                      || coalesce(proc.proacl::text, '-') || ' ' || coalesce(proc.proconfig::text, '-')
                                      || ' ' || proc.prosecdef || ' ' || coalesce(obj_description(proc.oid, 'pg_proc'), '-'),
                                    E'\\n' order by proc.oid::regprocedure::text))
                from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
               where namespace.nspname !~ '^pg_' and namespace.nspname <> 'information_schema') as functions,
             (select count(*)::int from migration.schema_migrations) as ledger,
             (select count(*)::int from commercial.payment_settings) as settings_rows`)).rows[0];
    const untouched = await state();
    assert.deepEqual([untouched.helper, untouched.settings, untouched.payment, untouched.ledger],
      ['none', '49d373b14f8c3a4c851e06690b43cdf1', '60a18efffc086786dd9910808049b6a0', files.length]);
    const outside = `${number}: runs only inside one transaction (the runner, or psql --single-transaction with `
      + 'ON_ERROR_STOP); nothing applied';

    // Plain psql -f, no ON_ERROR_STOP: psql goes on past each error; 1a, step 2 and step 3 refuse, step 4 finds the
    // new function missing, and nothing outside pg_temp is made or changed.
    const plain = await psql(psqlUrl.href, password, filePath, []);
    assert.equal(plain.status, 0, plain.stderr);
    assert.deepEqual(plain.errors, [outside, outside, outside,
      `${number}: not as this file makes them: commercial.default_where_paid(uuid) is missing`]);
    assert.deepEqual(await state(), untouched);

    // Plain psql -f with ON_ERROR_STOP: it stops at 1a, nothing applied.
    const stopped = await psql(psqlUrl.href, password, filePath, ['-v', 'ON_ERROR_STOP=1']);
    assert.equal(stopped.status, 3, stopped.stderr);
    assert.deepEqual(stopped.errors, [outside]);
    assert.deepEqual(await state(), untouched);

    // In one transaction (psql --single-transaction with ON_ERROR_STOP) it applies; psql writes no ledger row.
    const single = await psql(psqlUrl.href, password, filePath, ['-v', 'ON_ERROR_STOP=1', '--single-transaction']);
    assert.equal(single.status, 0, single.stderr);
    assert.deepEqual(single.errors, []);
    const applied = await state();
    assert.deepEqual([applied.helper, applied.settings, applied.payment, applied.ledger, applied.settings_rows],
      ['commercial.default_where_paid(uuid)', 'db4a68e4975486d418818d030d8066e4', '5d2475a456a85edd9a04bf29e38cd900',
        files.length, untouched.settings_rows]);
    process.stdout.write(`# ${number} under plain psql: ${plain.errors.length} refusals without ON_ERROR_STOP, `
      + `${stopped.errors.length} with it, nothing changed; applied with --single-transaction\n`);
  } finally {
    for (const client of clients) await client.end().catch(() => {});
    await admin.query(`drop database if exists ${database} with (force)`).catch(() => {});
    await admin.query(`drop role if exists ${migrator}`).catch(() => {});
    await admin.end();
    await rm(before, { recursive: true, force: true });
  }
});

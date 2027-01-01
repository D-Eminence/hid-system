// 0186 (billing 2c, the referred-test functions; number provisional, so the file is found by its name's ending and the
// number read from it) run by plain psql -f, outside one transaction, where each statement commits on its own (as
// 0183's and 0185's tests do for theirs). Step 0's mark (hid.m0186_locked) lasts for its transaction only, and
// precondition 1a, step 2 (the two new functions, their grants and comments) and step 3 (the seven bodies) each check
// it first. So with ON_ERROR_STOP psql stops at 1a; without it, steps 2 and 3 refuse in the same words and step 4 finds
// the nine bodies not as the file makes them. Either way nothing outside the session's pg_temp is made or changed, and
// the file then applies in one transaction (psql --single-transaction with ON_ERROR_STOP, as the runbook says). Last,
// billing a test of a voided bill again beside another command of the same visit (the order of the locks).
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
  const [file, ...others] = (await readdir(migrations)).filter((name) => /^\d{4}_billing_referred_tests\.sql$/.test(name));
  assert.ok(file, 'the migration file of billing 2c, the referred-test functions');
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

    // What 0186 makes or replaces (the two new functions, the seven bodies), every function outside the system schemas
    // (body, grants, settings, comment), the ledger and the bills.
    const state = async () => (await owner.query(`
      select (select string_agg(made.label || ' ' || coalesce((select md5(proc.prosrc) from pg_proc proc
                                                                where proc.oid = to_regprocedure(made.signature)), 'none'),
                                ' | ' order by made.n)
                from (values (1, 'referral', 'commercial.bill_referral(uuid)'),
                             (2, 'basis', 'commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)'),
                             (3, 'json', 'commercial.bill_json(uuid)'),
                             (4, 'create', 'commercial.bill_create(jsonb,text,text)'),
                             (5, 'list', 'commercial.bill_list(text,text,text,date,integer)'),
                             (6, 'outstanding', 'commercial.outstanding(integer,integer)'),
                             (7, 'receivables', 'commercial.hmo_receivables(uuid,integer)'),
                             (8, 'hook', 'commercial.hook_lab_work_item()'),
                             (9, 'gate', 'commercial.pay_before_refusal(uuid,text,uuid)')) made(n, label, signature)) as made,
             (select md5(string_agg(proc.oid::regprocedure::text || ' ' || md5(proc.prosrc) || ' '
                                      || coalesce(proc.proacl::text, '-') || ' ' || coalesce(proc.proconfig::text, '-')
                                      || ' ' || proc.prosecdef || ' ' || coalesce(obj_description(proc.oid, 'pg_proc'), '-'),
                                    E'\\n' order by proc.oid::regprocedure::text))
                from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
               where namespace.nspname !~ '^pg_' and namespace.nspname <> 'information_schema') as functions,
             (select count(*)::int from commercial.bills) as bills,
             (select count(*)::int from migration.schema_migrations) as ledger`)).rows[0];
    const untouched = await state();
    assert.deepEqual([untouched.made, untouched.ledger],
    ['referral none | basis none | json 6928d6d97b4ab265adc493077226ec53 | create 3182ca30ad2b806073d02d360222f3c6 | '
      + 'list b552b51876dad0b20a039e711aed66e7 | outstanding ef8cc7adf8f88bcecef4f4119885896f | '
      + 'receivables c9f81bf8b21dd0ac3e4ab3d5f0732ae3 | hook 903edbb2d3a10fc4a91610cec007349a | '
      + 'gate 221e77c9fa06bab796189469f4e38c99', files.length]);
    const outside = `${number}: runs only inside one transaction (the runner, or psql --single-transaction with `
      + 'ON_ERROR_STOP); nothing applied';

    // Plain psql -f, no ON_ERROR_STOP: psql goes on past each error; 1a and steps 2 and 3 refuse, step 4 finds the nine
    // bodies not as made, and nothing outside pg_temp is made or changed.
    const plain = await psql(psqlUrl.href, password, filePath, []);
    assert.equal(plain.status, 0, plain.stderr);
    assert.deepEqual(plain.errors, [outside, outside, outside,
      `${number}: not as this file makes them: the functions (commercial.bill_create(jsonb,text,text), `
        + 'commercial.bill_json(uuid), commercial.bill_list(text,text,text,date,integer), commercial.bill_referral(uuid), '
        + 'commercial.hmo_receivables(uuid,integer), commercial.hook_lab_work_item(), '
        + 'commercial.outstanding(integer,integer), commercial.pay_before_refusal(uuid,text,uuid), '
        + 'commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)); the new functions\' signatures']);
    assert.deepEqual(await state(), untouched);

    // Plain psql -f with ON_ERROR_STOP: it stops at 1a, nothing applied.
    const stopped = await psql(psqlUrl.href, password, filePath, ['-v', 'ON_ERROR_STOP=1']);
    assert.equal(stopped.status, 3, stopped.stderr);
    assert.deepEqual(stopped.errors, [outside]);
    assert.deepEqual(await state(), untouched);

    // In one transaction (psql --single-transaction with ON_ERROR_STOP) it applies, writes no bill, and psql writes no
    // ledger row.
    const single = await psql(psqlUrl.href, password, filePath, ['-v', 'ON_ERROR_STOP=1', '--single-transaction']);
    assert.equal(single.status, 0, single.stderr);
    assert.deepEqual(single.errors, []);
    const applied = await state();
    assert.deepEqual([applied.made, applied.bills, applied.ledger],
    ['referral 8f63b5f82ef8e2e056f95a9057256645 | basis 5db2a6d1e4633aa550fdf7a1d24e4b7a | '
      + 'json a14e17164d3ff180391d7acc49d6b406 | create 88e9aff1791047436481d5e14e30f149 | '
      + 'list 4728f72f486ccf24e4816991dfdf181e | outstanding 94ffb610638b58665876edc738264003 | '
      + 'receivables 248fd35993391c41787cba6e6aaafb66 | hook 1ef7fc74a525b9283f670bda5496f42e | '
      + 'gate d8aeaf1c5dab40f4d55f734bb2773865', untouched.bills, files.length]);

    // A test of a visit whose bill was voided is billed again while another command of the same visit runs. That one
    // locks the visit first and then the visit's bill, and it can still be waiting for the bill that was just voided
    // (bill_for_work, when its statement began before the void was done). So billing the test again waits for the
    // visit before it locks the void bill; the other way round the two stop each other (40P01). Made-up rows, written
    // without triggers and keys: one own lab test of a patient with an open visit, on a void bill.
    const { client: again } = await connect(new URL(adminUrl).username, decodeURIComponent(new URL(adminUrl).password));
    const id = (n) => `b1840000-0000-4000-8000-${String(n).padStart(12, '0')}`;
    const [place, patient, visit, work, item, voided, member] = [1, 2, 3, 4, 5, 6, 7].map(id);
    for (const client of [setup, again]) {
      await client.query("set session_replication_role = replica; set statement_timeout = '20s'");
      await client.query("select set_config('app.facility_id', $1, false)", [place]);
    }
    await setup.query(`
      insert into identity.own_work_patients (kind, facility_id, patient_id, work_item_id)
      values ('lab', '${place}', '${patient}', '${work}');
      insert into ehr.visit_queue (id, facility_id, patient_id, queue_day, check_in_basis, checked_in_by_account_id,
        checked_in_by_membership_id, updated_by_membership_id)
      values ('${visit}', '${place}', '${patient}', commercial.lagos_day(clock_timestamp()), 'search', '${member}',
        '${member}', '${member}');
      insert into commercial.catalogue_items (id, facility_id, kind, name, created_by_membership_id,
        updated_by_membership_id, idempotency_key, request_sha256)
      values ('${item}', '${place}', 'lab_test', 'Lock order test', '${member}', '${member}', 'billing-lock-order-item',
        repeat('a', 64));
      insert into commercial.catalogue_item_prices (facility_id, catalogue_item_id, amount_kobo)
      values ('${place}', '${item}', 1000);
      insert into commercial.bills (id, facility_id, number, source, patient_id, visit_queue_entry_id, status,
        total_kobo, due_kobo, voided_at, void_reason, voided_by_membership_id)
      values ('${voided}', '${place}', 'B-900001', 'visit', '${patient}', '${visit}', 'void', 1000, 1000,
        clock_timestamp(), 'Made-up reason', '${member}');
      insert into commercial.bill_lines (facility_id, bill_id, catalogue_item_id, name, kind, quantity, unit_kobo,
        total_kobo, origin, work_item_kind, work_item_id)
      values ('${place}', '${voided}', '${item}', 'Lock order test', 'lab_test', 1, 1000, 1000, 'lab', 'lab', '${work}')`);
    await setup.query('begin');
    await setup.query("select pg_advisory_xact_lock(hashtextextended('commercial-visit-bill:' || $1, 0))", [visit]);
    const { pid } = (await again.query('select pg_backend_pid() as pid')).rows[0];
    const billed = again.query(`select bill_id, merged from commercial.work_item_bill_new($1, 'lab', $2, $3, $4,
      'billing-lock-order-bill', repeat('b', 64))`, [place, { labWorkItemId: work }, { catalogueItemId: item, quantity: 1 },
      member]).then((result) => result.rows[0], (error) => error);
    for (let waiting = false; !waiting;) {
      waiting = (await admin.query("select wait_event_type = 'Lock' as waiting from pg_stat_activity where pid = $1",
        [pid])).rows[0].waiting;
      const done = await Promise.race([billed, new Promise((resolve) => { setTimeout(resolve, 50); })]);
      assert.equal(done, undefined, `billing the test again did not wait for the visit: ${done?.message}`);
    }
    // nowait: 55P03 here is the deadlock, the void bill already locked by the session that waits for the visit.
    await setup.query('select id from commercial.bills where id = $1 for update nowait', [voided]);
    await setup.query('commit');
    const answer = await billed;
    assert.ok(answer.bill_id && answer.bill_id !== voided, answer.message);
    assert.deepEqual((await setup.query(`select bill_id, cancelled from commercial.bill_lines where work_item_id = $1
      order by cancelled`, [work])).rows, [{ bill_id: answer.bill_id, cancelled: false }, { bill_id: voided, cancelled: true }]);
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

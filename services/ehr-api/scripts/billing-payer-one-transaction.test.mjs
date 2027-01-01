// 0185 (billing 2c, the payer; number provisional, so the file is found by its name's ending and the number read
// from it) run by plain psql -f, outside one transaction, where each statement commits on its own (as 0183's test
// does for 0183, the backend review of 7 December 2026, nit N1). Step 0's mark (hid.m0185_locked) lasts for its
// transaction only, and precondition 1a, step 2 (the one ALTER TABLE), step 3 (the two new functions, their grants
// and comments) and step 4 (the two bodies) each check it first. So with ON_ERROR_STOP psql stops at 1a; without it,
// steps 2, 3 and 4 refuse in the same words and step 5 finds the columns and functions missing. Either way nothing
// outside the session's pg_temp is made or changed (commercial.bills keeps its columns and its file), and the file
// then applies in one transaction (psql --single-transaction with ON_ERROR_STOP, as the runbook says). Last, the
// header's undo beside a session that has read a facility, and the runbook's put-back: as a role that is only a member
// of the owner role, and beside a payment under way.
//
// Runs only when HID_BUSY_CASE_ADMIN_URL names a superuser of a disposable PostgreSQL 16 with pgvector, and needs psql
// (HID_PSQL, else psql on PATH); skipped otherwise, so a run without a database is unchanged. It makes its own database
// and NOSUPERUSER NOBYPASSRLS migrator there (named from HID_BUSY_CASE_PREFIX, default hid_busy), applies the files
// before 0185 with this runner (a copy of the migration folder without 0185 and later files), and drops both at the
// end. Fictional data only: the database has none.
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { copyFile, mkdtemp, readdir, readFile, rm } from 'node:fs/promises';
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

test('0185 run by plain psql outside one transaction refuses at each step and leaves nothing outside pg_temp',
  { skip: adminUrl ? false : 'HID_BUSY_CASE_ADMIN_URL is not set' }, async () => {
  assert.match(prefix, /^[a-z][a-z0-9_]{0,30}$/);
  const [file, ...others] = (await readdir(migrations)).filter((name) => /^\d{4}_billing_payer\.sql$/.test(name));
  assert.ok(file, 'the migration file of billing 2c, the payer');
  assert.deepEqual(others, []);
  const number = file.slice(0, 4);
  const filePath = path.join(migrations, file);
  const suffix = randomBytes(5).toString('hex');
  const database = `${prefix}_${number}_${suffix}`;
  const migrator = `${prefix}_migrator_${suffix}`;
  const ownerMember = `${prefix}_member_${suffix}`;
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

    // What 0185 makes or changes (the payer columns, the two new functions, the two replaced bodies, commercial.bills'
    // file), every function outside the system schemas (body, grants, settings, comment), the ledger and the bills.
    const state = async () => (await owner.query(`
      select coalesce((select string_agg(attribute.attname, ',' order by attribute.attnum) from pg_attribute attribute
                        where attribute.attrelid = 'commercial.bills'::regclass and not attribute.attisdropped
                          and attribute.attname like 'payer\\_%'), 'none') as columns,
             coalesce(to_regprocedure('commercial.bill_payer_set(uuid,jsonb,bigint,text,text)')::text, 'none') as command,
             coalesce(to_regprocedure('commercial.bill_payer_put(uuid,jsonb,uuid,boolean)')::text, 'none') as helper,
             (select md5(proc.prosrc) from pg_proc proc where proc.oid = 'commercial.bill_json(uuid)'::regprocedure) as json,
             (select md5(proc.prosrc) from pg_proc proc
               where proc.oid = 'commercial.bill_create(jsonb,text,text)'::regprocedure) as create,
             pg_relation_filenode('commercial.bills')::text as bills_file,
             (select md5(string_agg(proc.oid::regprocedure::text || ' ' || md5(proc.prosrc) || ' '
                                      || coalesce(proc.proacl::text, '-') || ' ' || coalesce(proc.proconfig::text, '-')
                                      || ' ' || proc.prosecdef || ' ' || coalesce(obj_description(proc.oid, 'pg_proc'), '-'),
                                    E'\\n' order by proc.oid::regprocedure::text))
                from pg_proc proc join pg_namespace namespace on namespace.oid = proc.pronamespace
               where namespace.nspname !~ '^pg_' and namespace.nspname <> 'information_schema') as functions,
             (select md5(string_agg(constraint_row.conname || ' ' || pg_get_constraintdef(constraint_row.oid), E'\\n'
                                    order by constraint_row.conname))
                from pg_constraint constraint_row where constraint_row.conrelid = 'commercial.bills'::regclass) as constraints,
             (select count(*)::int from migration.schema_migrations) as ledger`)).rows[0];
    const untouched = await state();
    assert.deepEqual([untouched.columns, untouched.command, untouched.helper, untouched.json, untouched.create,
      untouched.ledger],
    ['none', 'none', 'none', '46b9c6cb4f4bb67c4cfdae60ac6b0786', '665dc20070909425d73c65a2825e46b2', files.length]);
    const outside = `${number}: runs only inside one transaction (the runner, or psql --single-transaction with `
      + 'ON_ERROR_STOP); nothing applied';

    // Plain psql -f, no ON_ERROR_STOP: psql goes on past each error; 1a and steps 2, 3 and 4 refuse, step 5 finds the
    // columns and functions missing, and nothing outside pg_temp is made or changed.
    const plain = await psql(psqlUrl.href, password, filePath, []);
    assert.equal(plain.status, 0, plain.stderr);
    assert.deepEqual(plain.errors, [outside, outside, outside, outside,
      `${number}: not as this file makes them: the payer columns of commercial.bills; the constraints (bills_payer_ck, `
        + 'bills_payer_facility_fk, bills_payer_hmo_fk); the functions (commercial.bill_create(jsonb,text,text), '
        + 'commercial.bill_json(uuid), commercial.bill_payer_put(uuid,jsonb,uuid,boolean), '
        + 'commercial.bill_payer_set(uuid,jsonb,bigint,text,text)); the new functions\' signatures']);
    assert.deepEqual(await state(), untouched);

    // Plain psql -f with ON_ERROR_STOP: it stops at 1a, nothing applied.
    const stopped = await psql(psqlUrl.href, password, filePath, ['-v', 'ON_ERROR_STOP=1']);
    assert.equal(stopped.status, 3, stopped.stderr);
    assert.deepEqual(stopped.errors, [outside]);
    assert.deepEqual(await state(), untouched);

    // In one transaction (psql --single-transaction with ON_ERROR_STOP) it applies, commercial.bills keeps its file,
    // and psql writes no ledger row.
    const single = await psql(psqlUrl.href, password, filePath, ['-v', 'ON_ERROR_STOP=1', '--single-transaction']);
    assert.equal(single.status, 0, single.stderr);
    assert.deepEqual(single.errors, []);
    const applied = await state();
    assert.deepEqual([applied.columns, applied.command, applied.helper, applied.json, applied.create, applied.bills_file,
      applied.ledger],
    ['payer_kind,payer_facility_id,payer_hmo_id,payer_hmo_reference',
      'commercial.bill_payer_set(uuid,jsonb,bigint,text,text)', 'commercial.bill_payer_put(uuid,jsonb,uuid,boolean)',
      '6928d6d97b4ab265adc493077226ec53', '3182ca30ad2b806073d02d360222f3c6', untouched.bills_file, files.length]);
    // The header's undo, while another session has read a facility and not ended its transaction: dropping the keys
    // needs ACCESS EXCLUSIVE there, so the undo refuses at once and nobody waits behind it. Once that session is done
    // it runs, and a second undo does not write over the copy of the payers that the first one made.
    const header = (await readFile(filePath, 'utf8')).split('\n');
    const undo = header.slice(header.indexOf('--   begin;'), header.indexOf('--   commit;') + 1)
      .map((line) => line.replace(/^--   /, '')).join('\n');
    await setup.query('begin; select count(*) from identity.facilities');
    await owner.query("set statement_timeout = '5s'");
    await assert.rejects(owner.query(undo), { code: '55P03', message: 'could not obtain lock on relation "identity.facilities"' });
    await owner.query('rollback');
    await setup.query('commit');
    assert.deepEqual(await state(), applied);
    await owner.query(undo);
    assert.deepEqual(await state(), untouched);
    await owner.query('set statement_timeout = 0');
    const again = await psql(psqlUrl.href, password, filePath, ['-v', 'ON_ERROR_STOP=1', '--single-transaction']);
    assert.equal(again.status, 0, again.stderr);
    await assert.rejects(owner.query(undo),
      { code: '42P07', message: `relation "bill_payers_before_undo_${number}" already exists` });
    await owner.query('rollback');
    assert.deepEqual({ ...await state(), bills_file: '' }, { ...applied, bills_file: '' });
    // The runbook's put-back. Made-up rows, without triggers and keys.
    const runbook = await readFile(path.resolve(scripts, '../../../docs/MIGRATION_RUNBOOK.md'), 'utf8');
    const putBack = /^do \$payers\$\n.*?^\$payers\$;$/ms.exec(runbook)[0];
    const id = (n) => `b1830000-0000-4000-8000-${String(n).padStart(12, '0')}`;
    const [place, hmo, paying, other, member, tillDay] = [1, 2, 3, 4, 5, 6].map(id);
    await setup.query(`set session_replication_role = replica;
      insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
      values ('${place}', '${place}', 'Made-up Clinic', 'PUT-BACK', 'Africa/Lagos', true, 'verified');
      insert into commercial.facility_hmos (id, facility_id, name) values ('${hmo}', '${place}', 'Made-up HMO');
      insert into commercial.bills (id, facility_id, number, source, total_kobo, due_kobo)
      select bill.id, '${place}', bill.number, 'lab', 1000, 1000
        from (values ('${paying}'::uuid, 'B-900001'), ('${other}', 'B-900002')) bill(id, number);
      insert into commercial.bill_payers_before_undo_${number} (bill_id, facility_id, payer_kind, payer_hmo_id,
        payer_hmo_reference, copied_at)
      select bill.id, bill.facility_id, 'hmo', '${hmo}', 'NHIA/PAY/01', clock_timestamp() from commercial.bills bill`);
    const payers = async () => (await setup.query(`select bill.number, bill.payer_kind, bill.payer_hmo_reference as reference,
        bill.row_version::int as version,
        exists (select 1 from commercial.bill_payers_before_undo_${number} kept where kept.bill_id = bill.id) as kept
      from commercial.bills bill order by bill.number`)).rows;
    const asPatient = await payers();
    assert.deepEqual(asPatient.map((bill) => [bill.number, bill.payer_kind, bill.kept]),
      [['B-900001', 'patient', true], ['B-900002', 'patient', true]]);
    // As a login that is only a member of the owner role: it may read the copy but sees no bill, so the block refuses at
    // the first one, and nothing changed. Without that check it ended without an error and with nothing put back.
    await admin.query(`create role ${ownerMember} login nosuperuser nobypassrls password '${password}' in role ${migrator}`);
    const { client: asMember } = await connect(ownerMember, password);
    assert.equal((await asMember.query(`select count(*)::int as kept from commercial.bill_payers_before_undo_${number}`))
      .rows[0].kept, 2);
    await assert.rejects(asMember.query(`begin; ${putBack} commit;`), { code: 'P0001', message: `payers: ${ownerMember} cannot see `
      + `bill ${paying}: run this as the owner of schema commercial; nothing changed` });
    await asMember.query('rollback');
    assert.deepEqual(await payers(), asPatient);
    // As the owner, beside a payment under way on one of the bills: it waits for the payment, then leaves that bill as it
    // is and in the copy, because the receipt names the patient, and says how many it put back and how many it left.
    const notices = [];
    owner.on('notice', (notice) => notices.push(notice.message));
    await setup.query('begin');
    await setup.query(`insert into commercial.payments (facility_id, bill_id, method, status, amount_kobo,
        received_by_membership_id, received_at, till_day_id, receipt_number, idempotency_key, request_sha256)
      values ('${place}', '${paying}', 'cash', 'recorded', 400, '${member}', clock_timestamp(), '${tillDay}', 'R-2026-900001',
        'billing-put-back-payment', repeat('a', 64));
      update commercial.bills set paid_kobo = 400, due_kobo = 600, status = 'part_paid' where id = '${paying}'`);
    const { pid } = (await owner.query('select pg_backend_pid() as pid')).rows[0];
    await owner.query("set statement_timeout = '20s'");
    const back = owner.query(`begin; ${putBack} commit;`).then(() => 'done', (error) => error);
    for (let waiting = false; !waiting;) {
      waiting = (await admin.query("select wait_event_type = 'Lock' as waiting from pg_stat_activity where pid = $1",
        [pid])).rows[0].waiting;
      const done = await Promise.race([back, new Promise((resolve) => { setTimeout(resolve, 50); })]);
      assert.equal(done, undefined, `the put-back did not wait for the payment: ${done?.message || done}`);
    }
    await setup.query('commit');
    assert.equal(await back, 'done');
    assert.deepEqual((await payers()).map((bill) => [bill.number, bill.payer_kind, bill.reference, bill.kept]),
      [['B-900001', 'patient', null, true], ['B-900002', 'hmo', 'NHIA/PAY/01', false]]);
    assert.deepEqual(notices, ['payers: 1 put back, 1 left in the copy']);
    process.stdout.write(`# ${number} under plain psql: ${plain.errors.length} refusals without ON_ERROR_STOP, `
      + `${stopped.errors.length} with it, nothing changed; applied with --single-transaction\n`);
  } finally {
    for (const client of clients) await client.end().catch(() => {});
    await admin.query(`drop database if exists ${database} with (force)`).catch(() => {});
    await admin.query(`drop role if exists ${ownerMember}`).catch(() => {});
    await admin.query(`drop role if exists ${migrator}`).catch(() => {});
    await admin.end();
    await rm(before, { recursive: true, force: true });
  }
});

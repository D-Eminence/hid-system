#!/usr/bin/env node

// This command can only create its own disposable Unix-socket PostgreSQL cluster.
// It intentionally has no database URL, cloud, credential, or production mode.
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import { copyFile, lstat, mkdir, mkdtemp, readFile, readdir, rm, symlink, writeFile } from 'node:fs/promises';
import { existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import { basename, join, resolve } from 'node:path';
import { baselineSql, ids, syntheticFixture } from '../release/migration/synthetic-fixture.mjs';
import { generateJourneyFixture } from './prepare-staging-journey-fixture.mjs';

const repository = resolve(import.meta.dirname, '..');
const service = join(repository, 'services/ehr-api');
const require = createRequire(join(service, 'package.json'));
const { Client } = require('pg');
const args = process.argv.slice(2);
assert(args.length === 0 || (args.length === 2 && args[0] === '--evidence-dir'),
  'Usage: node scripts/tuf-staging-migration-rehearsal.mjs [--evidence-dir NEW_DIRECTORY]');
assert.notEqual(process.getuid?.(), 0, 'Run the disposable PostgreSQL rehearsal as a non-root user');
const evidenceDirectory = args.length
  ? resolve(args[1]) : await mkdtemp('/tmp/hid-tuf-migration-evidence.');
if (args.length) await mkdir(evidenceDirectory, { mode: 0o700 });
const temporary = await mkdtemp('/tmp/hid-tuf-migration.');
const data = join(temporary, 'data');
const admin = 'hid_rehearsal_admin';
const database = 'hid_rehearsal';
const runId = 'c0000000-0000-4000-8000-000000000001';
const logs = [];
const baseEnvironment = {
  PATH: process.env.PATH, LANG: 'C.UTF-8', TZ: 'UTC', NODE_ENV: 'test',
  DATABASE_SSL: 'false', DATABASE_SSL_ROOT_CERT_BASE64: '',
  PGHOST: temporary, PGPORT: '5432', PGUSER: admin, PGSSLMODE: 'disable',
};
const sha256 = (value) => createHash('sha256').update(value).digest('hex');
// The audit rows the release's migrations write at apply time on any data: 0150 one, 0155 seven, 0156 one,
// BILL-1's 0157 77 (17 codes, 2 roles, 58 role rows, as the system actor; its QA step writes none here, as there is no
// QA tenant), ED-1's 0164 thirteen (one per emergency board role row; 0163 writes none), ORD-7's 0165 two (its
// code and admin's row), the Outreach sensitive tests' 0171 ten (its 2 codes and 8 role rows: clinician, nurse,
// outreach_organiser and outreach_volunteer), the admin dashboard counts' 0172 two (platform.dashboard.read for
// platform_super_admin and platform_admin), CHW-1's 0176 four (the role and its three role rows) and Billing 2b's 0184
// one (the lab role's billing.bill.create). 0178 writes one per campaign place it adds, and none here, as there is no
// outreach group; 0179 to 0183 and 0185 to 0187 write none. Each dry run and each apply takes that many numbers from
// audit.events' identity sequence.
const AUDITED_MIGRATION_ROWS = 9 + 77 + 13 + 2 + 10 + 2 + 4 + 1;
const evidence = {
  schema_version: 1, scope: 'local-synthetic-only', status: 'failed', staging_accepted: false,
  started_at: new Date().toISOString(), checks: {}, artifacts: [],
  actual_staging_gates: ['protected CI', 'authorized staging database and backup',
    'restored staging application HTTP validation', 'TUF forward-version operational rollback',
    'DNS/CDN and monitoring validation'],
};
let pgBindir;
let started = false;
const liveFailures = [];

function command(label, executable, commandArgs, extraEnvironment = {}, expected = 0,
  { cwd = repository, timeout = 180_000 } = {}) {
  const result = spawnSync(executable, commandArgs, {
    cwd, env: { ...baseEnvironment, ...extraEnvironment },
    encoding: 'utf8', timeout, maxBuffer: 16 * 1024 * 1024,
  });
  // Environment values are deliberately excluded from retained logs.
  logs.push({ label, executable: basename(executable), args: commandArgs,
    status: result.status, stdout: result.stdout ?? '', stderr: result.stderr ?? '' });
  assert.ifError(result.error);
  if (expected === 'failure') assert.notEqual(result.status, 0, `${label} unexpectedly succeeded`);
  else assert.equal(result.status, expected,
    `${label} failed: ${(result.stderr || result.stdout || '').slice(-1800)}`);
  return result.stdout;
}

function url(db) {
  assert(/^hid_[a-z_]+$/.test(db));
  return `postgresql://${admin}@localhost/${db}?host=${encodeURIComponent(temporary)}`;
}

function migration(label, script, db = database, extra = {}, expected = 0, flags = []) {
  // A bare name is this branch's script; an absolute path another tree's (the live images', below).
  return command(label, process.execPath, [script.startsWith('/') ? script : join(service, 'scripts', script), ...flags], {
    DATABASE_URL: url(db), DATABASE_ADMIN_URL: url(db),
    MIGRATION_RUN_ID: runId, MIGRATION_SNAPSHOT_ID: 'synthetic-fixture-v1',
    MIGRATION_OPERATOR: 'local-synthetic-rehearsal',
    MIGRATION_FIXTURE_PATH: join(temporary, 'fixture.json'),
    MIGRATION_FACILITY_TIMEZONES_JSON: JSON.stringify({ [ids.facility]: 'Africa/Lagos' }),
    MIGRATION_FIELD_KEY_REFERENCE: 'public-synthetic-test-vector-v1',
    // Public test vectors, never operational secrets; not retained as key files.
    MIGRATION_FIELD_ENCRYPTION_KEY_B64: Buffer.alloc(32, 0x11).toString('base64'),
    MIGRATION_LOOKUP_HMAC_KEY_B64: Buffer.alloc(32, 0x22).toString('base64'),
    CONTACT_LOOKUP_HMAC_KEY_B64: Buffer.alloc(32, 0x44).toString('base64'),
    // Every source in this rehearsal is a locally generated fixture, whose
    // stage run records a `fixture:` transaction marker. Keep production's
    // 39/6/4/2 cutover expectations intact while making this deliberately
    // minimal fixture's empty optional categories explicit to the gate.
    CUTOVER_EXPECTED_PIN_COUNT: '0',
    CUTOVER_EXPECTED_GOOGLE_COUNT: '0',
    CUTOVER_EXPECTED_PLANNED_CAMPAIGN_COUNT: '0',
    CUTOVER_EXPECTED_QUEUED_ENCOUNTER_COUNT: '0',
    ...extra,
  }, expected);
}

async function withClient(db, callback) {
  const client = new Client({ host: temporary, port: 5432, user: admin, database: db });
  await client.connect();
  try { return await callback(client); } finally { await client.end(); }
}

function quote(identifier) {
  return `"${identifier.replaceAll('"', '""')}"`;
}

// PostgreSQL superuser ownership can hide FORCE RLS mistakes inside definer
// commands and owner-run triggers. Recreate the schema-migrator ownership
// boundary on an independent synthetic copy: the schemas and every table,
// view, sequence and function the migration login (here the superuser admin)
// owns go to a role that neither is a superuser nor bypasses row-level
// security, and so do the policies that name the login. The migrations write
// the login's own name into owner policies (`current_user = '<login>'`) and
// into some policies' TO lists, so a copy that changed only the owners would
// refuse its own owner, which production's migration login, the owner, never
// meets. Runtime callers retain their exact grants.
const schemaOwner = 'hid_synthetic_schema_owner';
async function giveSchemaToNonSuperuser(db) {
  return withClient(db, async client => {
    const owner = schemaOwner;
    if (!(await client.query('select 1 from pg_roles where rolname = $1', [owner])).rowCount) {
      await client.query(`create role ${owner} nologin nosuperuser nocreatedb nocreaterole noinherit nobypassrls`);
    }
    const schemas = (await client.query(`select nspname from pg_namespace
      where nspname not like 'pg_%' and nspname not in ('information_schema','public')`)).rows;
    for (const {nspname} of schemas) {
      await client.query(`alter schema ${quote(nspname)} owner to ${owner}`);
      const tables = (await client.query(`select c.relname,c.relkind from pg_class c
        join pg_namespace n on n.oid=c.relnamespace join pg_roles r on r.oid=c.relowner
        where n.nspname=$1 and r.rolname=$2 and c.relkind in ('r','p','v','m','S')
        order by case when c.relkind='S' then 1 else 0 end,c.relname`, [nspname,admin])).rows;
      for (const {relname,relkind} of tables) {
        const kind = relkind==='v' ? 'view' : relkind==='m' ? 'materialized view' : relkind==='S' ? 'sequence' : 'table';
        await client.query(`alter ${kind} ${quote(nspname)}.${quote(relname)} owner to ${owner}`);
      }
      const functions = (await client.query(`select p.oid::regprocedure::text as signature from pg_proc p
        join pg_namespace n on n.oid=p.pronamespace join pg_roles r on r.oid=p.proowner
        where n.nspname=$1 and r.rolname=$2 and p.prokind='f'`, [nspname,admin])).rows;
      for (const {signature} of functions) await client.query(`alter function ${signature} owner to ${owner}`);
    }
    const loginName = `'${admin}'::name`;
    const policyNamesLogin = `(select oid from pg_roles where rolname = $1) = any(pol.polroles)
      or strpos(coalesce(pg_get_expr(pol.polqual, pol.polrelid), '')
                || coalesce(pg_get_expr(pol.polwithcheck, pol.polrelid), ''), $2) > 0`;
    const policies = (await client.query(`select format('alter policy %I on %I.%I', pol.polname, n.nspname, c.relname)
        || case when (select oid from pg_roles where rolname = $1) = any(pol.polroles)
             then ' to ' || (select string_agg(case when role_oid = 0 then 'public'
                    when role_oid = (select oid from pg_roles where rolname = $1) then quote_ident($3)
                    else role_oid::regrole::text end, ', ' order by position)
                  from unnest(pol.polroles) with ordinality as listed(role_oid, position))
             else '' end
        || coalesce(' using (' || replace(pg_get_expr(pol.polqual, pol.polrelid), $2, $4) || ')', '')
        || coalesce(' with check (' || replace(pg_get_expr(pol.polwithcheck, pol.polrelid), $2, $4) || ')', '') as statement
      from pg_policy pol join pg_class c on c.oid = pol.polrelid join pg_namespace n on n.oid = c.relnamespace
      where ${policyNamesLogin} order by 1`, [admin, loginName, owner, `'${owner}'::name`])).rows;
    for (const {statement} of policies) await client.query(statement);
    assert.equal((await client.query(`select count(*)::integer n from pg_policy pol where ${policyNamesLogin}`,
      [admin, loginName])).rows[0].n, 0, 'A policy still names the migration login instead of the schema owner');
    assert.deepEqual((await client.query(`select rolsuper,rolbypassrls,rolcanlogin from pg_roles where rolname=$1`, [owner])).rows[0],
      {rolsuper:false,rolbypassrls:false,rolcanlogin:false});
    assert.equal((await client.query(`select count(*)::integer n from pg_proc p join pg_roles r on r.oid=p.proowner
      where p.proname in ('complete_recovery_otp','current_patient_account','patient_self_session','patient_self_profile',
        'authorize_patient_self','patient_self_access_history','activate_break_glass','enroll_registered_patient')
        and r.rolname=$1`, [owner])).rows[0].n,8);
    return {role:owner,login:false,superuser:false,bypass_rls:false,definer_commands_checked:8,
      policies_naming_the_owner:policies.length};
  });
}

// Columns a later migration adds to tables that already hold historical rows.
// The snapshot leaves them out, so a historical row compares on the columns it
// had; the upgrade check then asserts every historical row holds the added
// column's default (see historicalDefaults below).
const addedColumns = {
  'ehr.encounters': ['imported_paper_records'], // 0113, default false
  'ocr.publications': ['publication_basis'], // 0113, default NULL (read as direct care)
  // 0130, default 'nin_verified' and NULL: every historical case was registered with a checked NIN.
  'identity.registration_cases': ['identity_evidence', 'no_nin_reason'],
};

async function snapshot(db) {
  return withClient(db, async (client) => {
    await client.query("set timezone = 'UTC'");
    const tables = (await client.query(`select schemaname, tablename from pg_tables
      where schemaname not in ('pg_catalog', 'information_schema') order by schemaname, tablename`)).rows;
    const result = {};
    for (const table of tables) {
      const name = `${table.schemaname}.${table.tablename}`;
      const added = addedColumns[name] ?? [];
      const projected = added.length ? `(to_jsonb(t) - ${added.map((column) => `'${column}'`).join(' - ')})` : 'to_jsonb(t)';
      const rows = (await client.query(`select ${projected}::text as value from
        ${quote(table.schemaname)}.${quote(table.tablename)} t order by ${projected}::text collate "C"`)).rows;
      result[name] = { rows: rows.length, sha256: sha256(rows.map((row) => row.value).join('\n')) };
    }
    const sequences = (await client.query(`select schemaname, sequencename from pg_sequences
      where schemaname not in ('pg_catalog', 'information_schema') order by schemaname, sequencename`)).rows;
    for (const sequence of sequences) {
      const name = `${sequence.schemaname}.${sequence.sequencename}`;
      const row = (await client.query(`select last_value::text, is_called from
        ${quote(sequence.schemaname)}.${quote(sequence.sequencename)}`)).rows[0];
      result[`sequence:${name}`] = row;
    }
    return result;
  });
}

async function integrity(db) {
  return withClient(db, async (client) => {
    assert.equal((await client.query('show server_encoding')).rows[0].server_encoding, 'UTF8');
    const unvalidated = (await client.query(`select count(*)::integer as n from pg_constraint c
      join pg_namespace n on n.oid=c.connamespace where n.nspname not in ('pg_catalog','information_schema')
      and not c.convalidated`)).rows[0].n;
    assert.equal(unvalidated, 0, 'All constraints must remain validated');
    const foreignKeys = (await client.query(`select c.conname, c.conrelid::regclass::text as source,
      c.confrelid::regclass::text as target,
      array(select a.attname::text from unnest(c.conkey) with ordinality k(attnum, position)
        join pg_attribute a on a.attrelid=c.conrelid and a.attnum=k.attnum order by k.position) as source_keys,
      array(select a.attname::text from unnest(c.confkey) with ordinality k(attnum, position)
        join pg_attribute a on a.attrelid=c.confrelid and a.attnum=k.attnum order by k.position) as target_keys
      from pg_constraint c join pg_namespace n on n.oid=c.connamespace
      where c.contype='f' and n.nspname not in ('pg_catalog','information_schema')`)).rows;
    for (const fk of foreignKeys) {
      const joinSql = fk.source_keys.map((key, index) => `s.${quote(key)}=t.${quote(fk.target_keys[index])}`).join(' and ');
      const nonnull = fk.source_keys.map((key) => `s.${quote(key)} is not null`).join(' and ');
      const count = (await client.query(`select count(*)::integer as n from ${fk.source} s where
        ${nonnull} and not exists(select 1 from ${fk.target} t where ${joinSql})`)).rows[0].n;
      assert.equal(count, 0, `Orphan rows violate ${fk.conname}`);
    }
    return { foreign_keys_checked: foreignKeys.length, orphan_rows: 0, unvalidated_constraints: 0, encoding: 'UTF8' };
  });
}

async function artifact(name) {
  const bytes = await readFile(join(evidenceDirectory, name));
  const record = { name, bytes: bytes.length, sha256: sha256(bytes) };
  evidence.artifacts.push(record);
  return record;
}

function restore(db, archive) {
  command(`create ${db}`, join(pgBindir, 'createdb'), [db]);
  command(`restore ${db}`, join(pgBindir, 'pg_restore'),
    ['--exit-on-error', '--single-transaction', '--dbname', db, archive]);
}

try {
  evidence.source_sha = command('source SHA', 'git', ['rev-parse', 'HEAD']).trim();
  evidence.worktree_dirty = command('worktree status', 'git', ['status', '--porcelain']).length > 0;
  const pgConfig = process.env.PG_CONFIG || 'pg_config';
  pgBindir = command('PostgreSQL bindir', pgConfig, ['--bindir']).trim();
  evidence.postgresql = command('PostgreSQL version', join(pgBindir, 'postgres'), ['--version']).trim();
  const sharedir = command('PostgreSQL sharedir', pgConfig, ['--sharedir']).trim();
  const vectorControl = await readFile(join(sharedir, 'extension/vector.control'));
  evidence.pgvector_control_sha256 = sha256(vectorControl);
  command('immutable migration ledger', process.execPath, ['scripts/verify-migration-ledger.mjs']);
  const files = (await readdir(join(service, 'database/migrations'))).filter((name) => /^\d{4}_.+\.sql$/.test(name)).sort();
  evidence.migration_ledger = await Promise.all(files.map(async (name) => ({
    name, sha256: sha256(await readFile(join(service, 'database/migrations', name))),
  })));
  evidence.migration_ledger_sha256 = sha256(JSON.stringify(evidence.migration_ledger));
  const latestSchema = files.at(-1).slice(0, 4);
  evidence.source_schema = { bootstrap: 'empty', data_rehearsal: latestSchema, external_legacy_schema: 'unverified' };
  evidence.destination_schema = latestSchema;
  await writeFile(join(temporary, 'fixture.json'), JSON.stringify(syntheticFixture(), null, 2));
  evidence.fixture_sha256 = sha256(await readFile(join(temporary, 'fixture.json')));
  command('initialize private cluster', join(pgBindir, 'initdb'),
    ['-D', data, '-U', admin, '--auth-local=trust', '--auth-host=reject', '--no-locale', '--encoding=UTF8']);
  // No autovacuum: its lock on a table (SHARE UPDATE EXCLUSIVE) refuses a migration suite that takes the table NOWAIT, and
  // it visits a freshly migrated or copied database at its own moment, so the same suite would pass or fail by chance.
  command('start socket-only cluster', join(pgBindir, 'pg_ctl'), ['-D', data, '-l', join(temporary, 'postgres.log'),
    '-o', `-h '' -k ${temporary} -c unix_socket_permissions=0700 -c autovacuum=off`, '-w', 'start']);
  started = true;
  // Exercise the additive upgrade with persisted historical rows separately
  // from the empty-schema bootstrap. Only accepted, checksum-verified files
  // are applied, and the normal migration runner performs the actual upgrade.
  command('create synthetic baseline upgrade database', join(pgBindir, 'createdb'), ['hid_upgrade']);
  await withClient('hid_upgrade', async client => {
    for (const name of files.filter(name => name.slice(0, 4) <= '0028')) {
      const source = await readFile(join(service, 'database/migrations', name), 'utf8');
      await client.query('begin');
      try {
        await client.query(source);
        await client.query(`insert into migration.schema_migrations(version,checksum_sha256,execution_ms)
          values($1,$2,0)`, [name, sha256(source)]);
        await client.query('commit');
      } catch (error) { await client.query('rollback'); throw error; }
    }
    await client.query(baselineSql);
    await client.query(`begin;
      insert into auth.sessions(id,account_id,family_id,refresh_token_sha256,access_jti,
        account_token_version,authentication_method,issued_at,expires_at,absolute_expires_at)
      values ('c1000000-0000-4000-8000-000000000001','b0000000-0000-4000-8000-000000000001',
        'c1000000-0000-4000-8000-000000000001',repeat('a',64),'c1000000-0000-4000-8000-000000000002',
        1,'password',clock_timestamp(),clock_timestamp()+interval '1 hour',clock_timestamp()+interval '2 hours');
      insert into auth.otp_challenges(id,account_id,recipient_hmac,purpose,channel,verifier_hmac,
        verifier_key_version,expires_at,max_attempts,verified_at,completion_token_hmac,completion_expires_at)
      values ('c2000000-0000-4000-8000-000000000001','b0000000-0000-4000-8000-000000000001',
        repeat('b',64),'PASSWORD_RESET','email',repeat('c',64),'synthetic',clock_timestamp()+interval '5 minutes',
        5,clock_timestamp(),repeat('d',64),clock_timestamp()+interval '5 minutes');
      insert into auth.account_roles(id,account_id,role_code,scope_type,membership_id,facility_id,grant_reason)
      values ('c4000000-0000-4000-8000-000000000001','b0000000-0000-4000-8000-000000000001','admin','facility',
        'b6000000-0000-4000-8000-000000000001','b2000000-0000-4000-8000-000000000001','Synthetic upgrade role');
      select set_config('app.actor_subject','synthetic:baseline',true);
      select set_config('app.membership_id','b6000000-0000-4000-8000-000000000001',true);
      select set_config('app.facility_id','b2000000-0000-4000-8000-000000000001',true);
      select set_config('app.correlation_id','synthetic-upgrade-case-001',true);
      select set_config('app.purpose_of_use','healthcare-operations',true);
      insert into identity.registration_cases(id,facility_id,created_by_account_id,created_by_membership_id,
        status,first_name,last_name,full_name,dob,nin_ciphertext,nin_lookup_hmac,nin_last4,nin_key_version,
        verification_provider,verification_reference,verified_at,idempotency_key,request_sha256,resolved_patient_id)
      values ('c3000000-0000-4000-8000-000000000001','b2000000-0000-4000-8000-000000000001',
        'b0000000-0000-4000-8000-000000000001','b6000000-0000-4000-8000-000000000001',
        'resolved_existing_identity','Baseline','Synthetic','Baseline Synthetic',date '1991-02-03',
        decode(repeat('ab',32),'hex'),repeat('e',64),'1234','synthetic','synthetic-provider',
        'synthetic-upgrade-ref',clock_timestamp(),'synthetic-upgrade-case-key',repeat('f',64),
        'b3000000-0000-4000-8000-000000000001');
      insert into identity.outbox_events(event_type,aggregate_id,aggregate_version,facility_id,patient_id,correlation_id,payload)
      values ('PatientIdentityResolved','c3000000-0000-4000-8000-000000000001',1,
        'b2000000-0000-4000-8000-000000000001','b3000000-0000-4000-8000-000000000001',
        'synthetic-upgrade-case-001','{}');
      commit;`);
  });
  await withClient('hid_upgrade', client => client.query(`
    insert into identity.purpose_of_use_codes(code,display,active,source_system)
    values ('synthetic-history','Historical synthetic purpose',false,'synthetic')`));
  const upgradePurposesBefore = await withClient('hid_upgrade', async client =>
    (await client.query('select to_jsonb(p) as value from identity.purpose_of_use_codes p order by code')).rows);
  assert(!upgradePurposesBefore.some(row => ['direct-care', 'emergency', 'healthcare-operations'].includes(row.value.code)));
  // Owner Q113 A (18 November 2026): 0136 changes the role table only while no
  // real (non-sealed) staff are active, and stops, changing nothing, otherwise.
  // Owner Q134 B (22 November 2026) raised lines 13, 14, 19, 20 and 21 to the
  // counts production printed (admins: 9), so this baseline's one synthetic
  // admin at a real facility is within them. The same membership also gets a
  // receptionist role here, which line 1 (maximum 0) counts, so the release's
  // dry run must still stop at 0136, name line 1 but not line 19, and leave
  // every row as it was. The rehearsal then ends that synthetic membership and
  // goes on with the upgrade.
  await withClient('hid_upgrade', client => client.query(`begin;
    set local session_replication_role = replica;
    insert into auth.account_roles(id,account_id,role_code,scope_type,membership_id,facility_id,grant_reason)
    values ('c4000000-0000-4000-8000-000000000136','b0000000-0000-4000-8000-000000000001','receptionist','facility',
      'b6000000-0000-4000-8000-000000000001','b2000000-0000-4000-8000-000000000001','Synthetic 0136 guard role');
    commit;`));
  migration('existing baseline stops at 0136 while real staff are active', 'apply-migrations.mjs', 'hid_upgrade',
    {}, 'failure', ['--dry-run']);
  const q113Stop = logs.at(-1);
  const q113Output = `${q113Stop.stdout}\n${q113Stop.stderr}`;
  assert.match(q113Output,
    /0136 stopped, nothing was changed: real staff would be affected[^\n]*line 1 \(receptionist gains ehr\.document\.write\) is now 1 \(1 staff logins\)/);
  assert.doesNotMatch(q113Output.split('\n').find(line => line.includes('0136 stopped')) ?? '', /line 19 \(/,
    'one admin is within the owner\'s Q134 B maximum for line 19');
  assert.deepEqual((await withClient('hid_upgrade', client => client.query(`select count(*)::integer as count
    from migration.schema_migrations where version like '0136_%'`))).rows[0], { count: 0 });
  await withClient('hid_upgrade', client => client.query(`begin;
    set local session_replication_role = replica;
    update identity.staff_facility_memberships set active = false
     where id = 'b6000000-0000-4000-8000-000000000001';
    commit;`));
  const upgradeBefore = await snapshot('hid_upgrade');
  const upgradeBackup = join(evidenceDirectory, 'pre-schema-upgrade.dump');
  command('backup synthetic schema 0028 before upgrade', join(pgBindir, 'pg_dump'),
    ['--format=custom', '--file', upgradeBackup, 'hid_upgrade']);
  await artifact('pre-schema-upgrade.dump');
  migration('existing baseline schema upgrade dry run', 'apply-migrations.mjs', 'hid_upgrade', {}, 0, ['--dry-run']);
  // Migration 0150 (owner decision Q141 B) writes one audit row at any data,
  // 0155 (APPT-1) seven (one per appointment role row), 0156 one (the SMS
  // control, seeded off), 0157 (BILL-1) 77, 0164 (ED-1) thirteen (one per
  // emergency board role row), 0165 (ORD-7 facility items) two (its code
  // and admin's row), 0171 (Outreach sensitive tests) ten (its two codes
  // and eight role rows), 0172 (admin dashboard counts) two, 0176
  // (CHW-1) four (the role and its three role rows) and 0184 (Billing 2b)
  // one (the lab role's row), so the dry run takes
  // AUDITED_MIGRATION_ROWS numbers from
  // audit.events' identity sequence:
  // sequences are not transactional, so the rollback leaves those numbers
  // unused (a gap, as any rolled-back audited request leaves; nothing reads
  // the numbers as gap-free). Every row, and every other sequence, is as
  // before.
  const auditSequence = 'sequence:audit.events_sequence_id_seq';
  const advanced = (sequence, by) => ({ last_value: String(Number(sequence.last_value) + by - (sequence.is_called ? 0 : 1)),
    is_called: true });
  assert.deepEqual(await snapshot('hid_upgrade'),
    { ...upgradeBefore, [auditSequence]: advanced(upgradeBefore[auditSequence], AUDITED_MIGRATION_ROWS) },
    'Upgrade dry run must preserve all historical rows');
  migration('existing baseline schema upgrade', 'apply-migrations.mjs', 'hid_upgrade');
  migration('upgraded baseline role bootstrap', 'bootstrap-database-roles.mjs', 'hid_upgrade');
  assert.match(migration('upgraded baseline rerun', 'apply-migrations.mjs', 'hid_upgrade'), /^0 pending migration\(s\)/);
  await withClient('hid_upgrade', async client => {
    assert.deepEqual((await client.query(`select session_kind,patient_id from auth.sessions
      where id='c1000000-0000-4000-8000-000000000001'`)).rows[0], {session_kind:'staff',patient_id:null});
    assert.deepEqual((await client.query(`select registration_case_id,emergency_grant_id from identity.outbox_events
      where aggregate_id='c3000000-0000-4000-8000-000000000001'`)).rows[0],
      {registration_case_id:'c3000000-0000-4000-8000-000000000001',emergency_grant_id:null});
    assert.deepEqual((await client.query(`select code, active from auth.permissions
      where code='identity.patient-access-pin.verify'`)).rows,
    [{ code:'identity.patient-access-pin.verify', active:true }]);
    assert.deepEqual((await client.query(`select role_code, permission_code from auth.role_permissions
      where permission_code='identity.patient-access-pin.verify' order by role_code`)).rows,
    [
      { role_code:'clinician', permission_code:'identity.patient-access-pin.verify' },
      { role_code:'doctor', permission_code:'identity.patient-access-pin.verify' },
      { role_code:'nurse', permission_code:'identity.patient-access-pin.verify' },
    ]);
    await client.query('begin');
    try {
      await client.query('set local role hid_identity_api_runtime');
      await client.query(`select set_config('app.actor_subject','system:auth',true),
        set_config('app.correlation_id','synthetic-upgrade-recovery-001',true)`);
      assert.equal((await client.query(`select auth.complete_recovery_otp(
        'c2000000-0000-4000-8000-000000000001','PASSWORD_RESET',repeat('d',64),
        '$argon2id$v=19$m=65536,t=3,p=1$synthetic-salt$synthetic-password-digest-not-an-operational-secret') as completed`)).rows[0].completed,
        false, 'Historical unbound completion credentials must fail closed');
    } finally { await client.query('rollback'); }
  });
  const upgradeAfter = await snapshot('hid_upgrade');
  await withClient('hid_upgrade', async client => {
    assert.deepEqual((await client.query(`select to_jsonb(p) as value from identity.purpose_of_use_codes p
      where code not in ('direct-care','emergency','healthcare-operations') order by code`)).rows, upgradePurposesBefore,
    'Upgrade must preserve every historical purpose registry row');
    assert.deepEqual((await client.query(`select code,display,active,source_system
      from identity.purpose_of_use_codes where code='direct-care'`)).rows,
    [{code:'direct-care',display:'Direct patient care',active:true,source_system:'hid'}],
    'Migration 0071 must add exactly its declared direct-care purpose');
    assert.deepEqual((await client.query(`select code,display,active,source_system
      from identity.purpose_of_use_codes where code='emergency'`)).rows,
    [{code:'emergency',display:'Emergency treatment',active:true,source_system:'hid'}],
    'Migration 0085 must add exactly its declared emergency purpose');
    assert.deepEqual((await client.query(`select code,display,active,source_system
      from identity.purpose_of_use_codes where code='healthcare-operations'`)).rows,
    [{code:'healthcare-operations',display:'Records processing',active:true,source_system:'hid'}],
    'Migration 0104 must add exactly its declared records-processing purpose');
  });
  // Migration 0086 (P4b) adds exactly one role, org_admin_awaiting_review (a
  // self-signed-up facility's administrator until support reviews it),
  // migration 0115 (open sign-up on outreach.) exactly two, outreach_organiser
  // and outreach_volunteer, and migration 0147 (Q137 B) exactly two, the narrow
  // reading_starter and work_list_reader; every role row that existed before
  // the upgrade is unchanged. (0147 gives its two to nobody here: 0136's
  // counts are 0, 0 and 0 once the rehearsal has ended this baseline's one
  // synthetic admin membership above, so the auth.account_roles comparison
  // below holds.) BILL-1's 0157 adds exactly two, cashier and billing_officer (BILL-5), and CHW-1's 0176
  // exactly one, community_health_worker (Q130 A), which it gives to nobody.
  const declaredRoles = ['billing_officer', 'cashier', 'community_health_worker', 'org_admin_awaiting_review', 'outreach_organiser',
    'outreach_volunteer', 'reading_starter', 'work_list_reader'];
  await withClient('hid_upgrade', async client => {
    await client.query("set timezone = 'UTC'");
    const kept = (await client.query(`select to_jsonb(t)::text as value from auth.roles t
      where code <> all($1::text[]) order by to_jsonb(t)::text collate "C"`, [declaredRoles])).rows;
    assert.deepEqual({ rows: kept.length, sha256: sha256(kept.map(row => row.value).join('\n')) },
      upgradeBefore['auth.roles'], 'Upgrade changed a historical auth.roles row');
    assert.deepEqual((await client.query(`select code, active from auth.roles where code = any($1::text[])
      order by code`, [declaredRoles])).rows, declaredRoles.map(code => ({ code, active: true })),
    'Migrations 0086, 0115, 0147, 0157 and 0176 must add exactly their declared roles');
  });
  // Migrations 0105 (document scanning) and 0106 (the OCR worker) each seed
  // exactly one workload account and its platform role; every other row of
  // those two tables is unchanged.
  const scannerSeed = { account: 'd0c5ca40-0105-4000-8000-000000000001', role: 'd0c5ca40-0105-4000-8000-000000000002' };
  const ocrWorkerSeed = { account: '0c4e0106-0106-4000-8000-000000000001', role: '0c4e0106-0106-4000-8000-000000000002' };
  await withClient('hid_upgrade', async client => {
    await client.query("set timezone = 'UTC'");
    for (const [table, where, parameters] of [
      ['auth.accounts', 'id <> all($1::uuid[])', [scannerSeed.account, ocrWorkerSeed.account]],
      ['auth.account_roles', 'id <> all($1::uuid[])', [scannerSeed.role, ocrWorkerSeed.role]],
    ]) {
      const kept = (await client.query(`select to_jsonb(t)::text as value from ${table} t where ${where}
        order by to_jsonb(t)::text collate "C"`, [parameters])).rows;
      assert.deepEqual({ rows: kept.length, sha256: sha256(kept.map(row => row.value).join('\n')) },
        upgradeBefore[table], `Upgrade changed a historical ${table} row`);
    }
    assert.deepEqual((await client.query(`select id, subject, email, display_name, status, password_hash, source_system
      from auth.accounts where id = $1 or subject = 'hid:staging:document-scanner'`, [scannerSeed.account])).rows,
    [{ id: scannerSeed.account, subject: 'hid:staging:document-scanner', email: null,
      display_name: 'GuardDuty document scan bridge', status: 'active', password_hash: null, source_system: 'hid-workload' }],
    'Migration 0105 must add exactly its declared scanner account');
    assert.deepEqual((await client.query(`select id, role_code, scope_type, membership_id, facility_id, granted_by, revoked_at
      from auth.account_roles where account_id = $1`, [scannerSeed.account])).rows,
    [{ id: scannerSeed.role, role_code: 'document_scanner', scope_type: 'platform', membership_id: null, facility_id: null,
      granted_by: null, revoked_at: null }], 'Migration 0105 must add exactly its declared scanner role');
    assert.deepEqual((await client.query(`select id, subject, email, display_name, status, password_hash, source_system
      from auth.accounts where id = $1 or subject = 'hid:staging:ocr-worker'`, [ocrWorkerSeed.account])).rows,
    [{ id: ocrWorkerSeed.account, subject: 'hid:staging:ocr-worker', email: null,
      display_name: 'OCR worker', status: 'active', password_hash: null, source_system: 'hid-workload' }],
    'Migration 0106 must add exactly its declared OCR worker account');
    assert.deepEqual((await client.query(`select id, role_code, scope_type, membership_id, facility_id, granted_by, revoked_at
      from auth.account_roles where account_id = $1`, [ocrWorkerSeed.account])).rows,
    [{ id: ocrWorkerSeed.role, role_code: 'ocr_worker', scope_type: 'platform', membership_id: null, facility_id: null,
      granted_by: null, revoked_at: null }], 'Migration 0106 must add exactly its declared OCR worker role');
  });
  // Migration 0150 (owner decision Q141 B) writes exactly one audit row, the
  // system actor's auth.role-permission.add for doctor/ocr.job.start; 0155
  // (APPT-1) one auth.role-permission.add per appointment role row; 0156 one
  // platform.control.add for the SMS control; 0157 (BILL-1) its 77 rows; 0164
  // (ED-1) one auth.role-permission.add per emergency board role row; 0165
  // (ORD-7 facility items) exactly two; 0171 (Outreach sensitive tests) ten,
  // its two codes and eight role rows; 0172 (admin dashboard counts) one
  // auth.role-permission.add per super-admin role row for
  // platform.dashboard.read; 0176 (CHW-1) exactly four; 0184 (Billing 2b)
  // exactly one. Every historical audit row is unchanged.
  await withClient('hid_upgrade', async client => {
    await client.query("set timezone = 'UTC'");
    const kept = (await client.query(`select to_jsonb(t)::text as value from audit.events t
      where correlation_id not in ('0150-doctors-start-readings-q141b', '0155-appointments-appt1',
        '0156-appointment-notices-appt1', '0157-billing-roles-and-codes', '0164-emergency-board-ed1',
        '0165-catalog-facility-items', '0171-outreach-sensitive-tests', '0172-admin-dashboard-counts',
        '0176-community-health-worker-role', '0184-lab-bill-create')
      order by to_jsonb(t)::text collate "C"`)).rows;
    assert.deepEqual({ rows: kept.length, sha256: sha256(kept.map(row => row.value).join('\n')) },
      upgradeBefore['audit.events'], 'Upgrade changed a historical audit.events row');
    assert.deepEqual((await client.query(`select actor_type, action, outcome, resource_type, resource_id, provenance,
        source_system, actor_account_id, facility_id, patient_id
      from audit.events where correlation_id = '0150-doctors-start-readings-q141b'`)).rows,
    [{ actor_type: 'system', action: 'auth.role-permission.add', outcome: 'success', resource_type: 'role-permission',
      resource_id: 'doctor/ocr.job.start', provenance: 'migration', source_system: 'hid-0150', actor_account_id: null,
      facility_id: null, patient_id: null }], 'Migration 0150 must write exactly its one audit row');
    assert.deepEqual((await client.query(`select actor_type, action, outcome, resource_type, resource_id, provenance,
        source_system, actor_account_id, facility_id, patient_id
      from audit.events where correlation_id in ('0155-appointments-appt1', '0156-appointment-notices-appt1')
      order by correlation_id, resource_id collate "C"`)).rows,
    [...['clinician/ehr.appointment.read', 'clinician/ehr.appointment.write', 'doctor/ehr.appointment.read',
      'doctor/ehr.appointment.write', 'nurse/ehr.appointment.read', 'receptionist/ehr.appointment.read',
      'receptionist/ehr.appointment.write'].map((resource) => ({ actor_type: 'system', action: 'auth.role-permission.add',
      outcome: 'success', resource_type: 'role-permission', resource_id: resource, provenance: 'migration',
      source_system: 'hid-0155', actor_account_id: null, facility_id: null, patient_id: null })),
    { actor_type: 'system', action: 'platform.control.add', outcome: 'success', resource_type: 'platform-control',
      resource_id: 'appointment_sms_reminders_enabled', provenance: 'migration', source_system: 'hid-0156',
      actor_account_id: null, facility_id: null, patient_id: null }],
    'Migrations 0155 and 0156 must write exactly their eight audit rows');
    // BILL-1's 0157: exactly its 77 rows, as the system actor, naming no person, facility or patient.
    assert.deepEqual((await client.query(`select action, count(*)::int as n from audit.events
      where correlation_id = '0157-billing-roles-and-codes' and actor_type = 'system' and actor_account_id is null
        and facility_id is null and patient_id is null group by action order by action`)).rows,
    [{ action: 'auth.permission.add', n: 17 }, { action: 'auth.role-permission.add', n: 58 },
      { action: 'auth.role.add', n: 2 }], 'Migration 0157 must write exactly its 77 audit rows');
    assert.deepEqual((await client.query(`select actor_type, action, outcome, resource_type, resource_id, provenance,
        source_system, actor_account_id, facility_id, patient_id
      from audit.events where correlation_id = '0164-emergency-board-ed1' order by resource_id collate "C"`)).rows,
    ['clinician/ehr.ed.arrive', 'clinician/ehr.ed.disposition', 'clinician/ehr.ed.read', 'clinician/ehr.ed.triage',
      'doctor/ehr.ed.arrive', 'doctor/ehr.ed.disposition', 'doctor/ehr.ed.read', 'doctor/ehr.ed.triage',
      'nurse/ehr.ed.arrive', 'nurse/ehr.ed.read', 'nurse/ehr.ed.triage', 'receptionist/ehr.ed.arrive',
      'receptionist/ehr.ed.read'].map((resource) => ({ actor_type: 'system', action: 'auth.role-permission.add',
      outcome: 'success', resource_type: 'role-permission', resource_id: resource, provenance: 'migration',
      source_system: 'hid-0164', actor_account_id: null, facility_id: null, patient_id: null })),
    'Migration 0164 must write exactly its thirteen audit rows');
    // 0165 (ORD-7 facility items): exactly its two rows, as the system actor, naming no person, facility or
    // patient: the new code, then admin's row.
    assert.deepEqual((await client.query(`select actor_type, action, outcome, resource_type, resource_id, provenance,
        source_system, actor_account_id, facility_id, patient_id
      from audit.events where correlation_id = '0165-catalog-facility-items' order by sequence_id`)).rows,
    [{ actor_type: 'system', action: 'auth.permission.add', outcome: 'success', resource_type: 'permission',
      resource_id: 'ehr.catalog.facility-item.write', provenance: 'migration', source_system: 'hid-0165',
      actor_account_id: null, facility_id: null, patient_id: null },
    { actor_type: 'system', action: 'auth.role-permission.add', outcome: 'success', resource_type: 'role-permission',
      resource_id: 'admin/ehr.catalog.facility-item.write', provenance: 'migration', source_system: 'hid-0165',
      actor_account_id: null, facility_id: null, patient_id: null }],
    'Migration 0165 must write exactly its two audit rows');
    // 0171 (Outreach sensitive tests): its two codes, then its eight role rows, as the system actor, naming no
    // person, facility or patient.
    const sensitiveRows = (await client.query(`select actor_type, action, outcome, resource_type, resource_id, provenance,
        source_system, actor_account_id, facility_id, patient_id
      from audit.events where correlation_id = '0171-outreach-sensitive-tests' order by sequence_id`)).rows;
    const sensitiveRow = (action, resourceType, resourceId) => ({ actor_type: 'system', action, outcome: 'success',
      resource_type: resourceType, resource_id: resourceId, provenance: 'migration', source_system: 'hid-0171',
      actor_account_id: null, facility_id: null, patient_id: null });
    const sensitiveCodes = ['outreach.sensitive-test.read', 'outreach.sensitive-test.write'];
    assert.deepEqual(
      [...sensitiveRows].sort((a, b) => `${a.action}|${a.resource_id}`.localeCompare(`${b.action}|${b.resource_id}`)),
      [...sensitiveCodes.map(code => sensitiveRow('auth.permission.add', 'permission', code)),
        ...['clinician', 'nurse', 'outreach_organiser', 'outreach_volunteer'].flatMap(role =>
          sensitiveCodes.map(code => sensitiveRow('auth.role-permission.add', 'role-permission', `${role}/${code}`)))]
        .sort((a, b) => `${a.action}|${a.resource_id}`.localeCompare(`${b.action}|${b.resource_id}`)),
      'Migration 0171 must write exactly its ten audit rows');
    // 0172: exactly its two rows, platform.dashboard.read for the two super-admin roles only.
    assert.deepEqual((await client.query(`select actor_type, action, outcome, resource_type, resource_id, provenance,
        source_system, actor_account_id, facility_id, patient_id
      from audit.events where correlation_id = '0172-admin-dashboard-counts' order by resource_id collate "C"`)).rows,
    ['platform_admin/platform.dashboard.read', 'platform_super_admin/platform.dashboard.read'].map((resource) => ({
      actor_type: 'system', action: 'auth.role-permission.add', outcome: 'success', resource_type: 'role-permission',
      resource_id: resource, provenance: 'migration', source_system: 'hid-0172', actor_account_id: null,
      facility_id: null, patient_id: null })),
    'Migration 0172 must write exactly its two audit rows');
    // 0176 (CHW-1): exactly its four rows, as the system actor, naming no person, facility or patient: the role,
    // then its three role rows (exactly the outreach volunteer's codes).
    assert.deepEqual((await client.query(`select actor_type, action, outcome, resource_type, resource_id, provenance,
        source_system, actor_account_id, facility_id, patient_id
      from audit.events where correlation_id = '0176-community-health-worker-role'
      order by action collate "C", resource_id collate "C"`)).rows,
    [...['outreach.campaign.read', 'outreach.registration.read', 'outreach.registration.write'].map(code => ({
      actor_type: 'system', action: 'auth.role-permission.add', outcome: 'success', resource_type: 'role-permission',
      resource_id: `community_health_worker/${code}`, provenance: 'migration', source_system: 'hid-0176',
      actor_account_id: null, facility_id: null, patient_id: null })),
    { actor_type: 'system', action: 'auth.role.add', outcome: 'success', resource_type: 'role',
      resource_id: 'community_health_worker', provenance: 'migration', source_system: 'hid-0176',
      actor_account_id: null, facility_id: null, patient_id: null }],
    'Migration 0176 must write exactly its four audit rows');
    // 0184 (Billing 2b, the lab role's billing.bill.create): exactly its one row, as the system actor, naming no person,
    // facility or patient.
    assert.deepEqual((await client.query(`select actor_type, action, outcome, resource_type, resource_id, provenance,
        source_system, actor_account_id, facility_id, patient_id
      from audit.events where correlation_id = '0184-lab-bill-create' order by sequence_id`)).rows,
    [{ actor_type: 'system', action: 'auth.role-permission.add', outcome: 'success', resource_type: 'role-permission',
      resource_id: 'lab/billing.bill.create', provenance: 'migration', source_system: 'hid-0184',
      actor_account_id: null, facility_id: null, patient_id: null }],
    'Migration 0184 must write exactly its one audit row');
    // The dry run's numbers and the apply's.
    assert.deepEqual(upgradeAfter[auditSequence], advanced(upgradeBefore[auditSequence], 2 * AUDITED_MIGRATION_ROWS),
      'Only 0150, 0155, 0156, 0157, 0164, 0165, 0171, 0172, 0176 and 0184 take numbers from audit.events\' identity sequence (in the dry run and in the apply)');
  });
  const expectedChanged = new Set([
    'migration.schema_migrations', 'auth.sessions', 'auth.otp_challenges', 'identity.outbox_events',
    'auth.permissions', 'auth.role_permissions', 'identity.purpose_of_use_codes', 'auth.roles',
    'auth.accounts', 'auth.account_roles', 'audit.events', 'sequence:audit.events_sequence_id_seq',
  ]);
  for (const [name, value] of Object.entries(upgradeBefore)) {
    if (!expectedChanged.has(name)) assert.deepEqual(upgradeAfter[name], value, `Upgrade changed historical ${name}`);
  }
  // Every historical row holds the default of a column a migration added.
  await withClient('hid_upgrade', async (client) => {
    const historicalDefaults = [
      ['ehr.encounters', 'imported_paper_records is distinct from false'],
      ['ocr.publications', 'publication_basis is not null'],
      ['identity.registration_cases', "identity_evidence is distinct from 'nin_verified' or no_nin_reason is not null"],
    ];
    for (const [table, offending] of historicalDefaults) {
      const { rows } = await client.query(`select count(*)::int as n from ${table} where ${offending}`);
      assert.equal(rows[0].n, 0, `Upgrade set a non-default value of an added column on historical ${table} rows`);
    }
  });
  restore('hid_upgrade_restored', upgradeBackup);
  assert.deepEqual(await snapshot('hid_upgrade_restored'), upgradeBefore, 'Pre-schema backup must restore the exact 0028 state');
  evidence.checks.existing_schema_upgrade = {from:'0028',to:latestSchema,dry_run_unchanged:true,
    historical_tables_preserved:true,historical_purposes_preserved:true,direct_care_seed_verified:true,
    emergency_seed_verified:true,records_processing_seed_verified:true,document_scanner_seed_verified:true,ocr_worker_seed_verified:true,declared_roles_added:declaredRoles,old_sessions_remain_staff:true,unbound_old_otp_denied:true,
    registration_outbox_reference_preserved:true,pre_schema_backup_restore_equal:true,
    integrity:await integrity('hid_upgrade')};
  command('create synthetic database', join(pgBindir, 'createdb'), [database]);
  migration('schema dry run', 'apply-migrations.mjs', database, {}, 0, ['--dry-run']);
  const rolledBack = await withClient(database, async (client) =>
    (await client.query("select to_regclass('migration.schema_migrations') as table_name")).rows[0].table_name);
  assert.equal(rolledBack, null, 'Schema dry run must roll back its bootstrap and tables');
  migration('schema apply', 'apply-migrations.mjs');
  migration('bootstrap runtime roles', 'bootstrap-database-roles.mjs');
  assert.match(migration('schema rerun', 'apply-migrations.mjs'), /^0 pending migration\(s\)/);
  command('full rollback-only schema integration', join(pgBindir, 'psql'),
    ['-X', '-d', database, '-v', 'ON_ERROR_STOP=1', '-f', join(service, 'database/tests/schema.integration.sql')]);
  const additionalSuites = (await readdir(join(service, 'database/tests')))
    .filter(name => name.endsWith('.integration.sql') && !['schema.integration.sql', 'runtime-roles.integration.sql'].includes(name)).sort();
  for (const name of additionalSuites) {
    command(`additional rollback-only integration ${name}`, join(pgBindir, 'psql'),
      ['-X', '-d', database, '-v', 'ON_ERROR_STOP=1', '-f', join(service, 'database/tests', name)]);
  }
  evidence.checks.additional_schema_suites = additionalSuites;
  // The services' database suites (services/ehr-api/test/database): each rolls its cases back,
  // judged by psql's exit status, so CI and npm run check:db run them all (coordinator, hid-system #258,
  // 20 November 2026). They run twice, under two schema owners that their commands meet differently (review of
  // hid-system #310):
  // - on this freshly migrated database, whose schema belongs to the superuser admin: an owner that bypasses
  //   row-level security, as production's OCR owner is expected to (docs/INTERFACE_CONTRACT.md, expected owner
  //   attributes, release checklist P8; ocr-source-deletion's worker data cases run only under such an owner);
  // - on hid_service_suites, a copy of it given to hid_synthetic_schema_owner (giveSchemaToNonSuperuser, the
  //   boundary hid_owner_check has, below), an owner that neither is a superuser nor bypasses row-level security, as
  //   P8 expects of production's other owners (the outreach tables' among them). A superuser owner skips forced
  //   row-level security, so a suite could pass on the first and the same commands fail under such an owner.
  //   The cluster's superuser, hid_rehearsal_admin, runs the suites on both and owns the schema only on the first;
  //   a superuser holds every privilege, so a suite's runtime-role check skips superusers as well as the owner.
  // The copy is of the freshly migrated database the suites were written for, not of hid_owner_check's backup, which
  // also holds the baseline records and every runtime workflow's rows. schema.integration.sql (above, on the superuser
  // owner's database, where its OCR owner emulation does nothing) runs on the copy too, so that emulation is exercised.
  const serviceSuitesDatabase = 'hid_service_suites';
  command('copy the migrated database for the service suites', join(pgBindir, 'createdb'),
    ['-T', database, serviceSuitesDatabase]);
  const serviceSuitesOwner = await giveSchemaToNonSuperuser(serviceSuitesDatabase);
  const serviceSuites = (await readdir(join(service, 'test/database')))
    .filter((name) => name.endsWith('.integration.sql')).sort();
  const migratedOwner = await withClient(database, async (client) => (await client.query(`select r.rolname as role,
    r.rolsuper as superuser, r.rolbypassrls as bypass_rls from pg_class c join pg_roles r on r.oid = c.relowner
    where c.oid = 'ocr.jobs'::regclass`)).rows[0]);
  assert.deepEqual(migratedOwner, { role: admin, superuser: true, bypass_rls: true });
  const serviceSuiteRuns = [
    { database, owner: migratedOwner, suites: serviceSuites.map((name) => `test/database/${name}`) },
    { database: serviceSuitesDatabase, owner: serviceSuitesOwner,
      suites: ['database/tests/schema.integration.sql', ...serviceSuites.map((name) => `test/database/${name}`)] },
  ];
  // Every suite runs on both, and the step then fails once, naming each failed suite, its database and the error it
  // stopped at: the last one (a migration suite prints the refusals it expects before it).
  const suiteFailures = [];
  for (const run of serviceSuiteRuns) {
    run.failed = [];
    for (const suite of run.suites) {
      try {
        command(`database suite ${suite} on ${run.database}`, join(pgBindir, 'psql'),
          ['-X', '-q', '-d', run.database, '-v', 'ON_ERROR_STOP=1', '-f', join(service, suite)]);
      } catch (error) {
        run.failed.push(suite);
        suiteFailures.push(`${run.database}: ${suite}: `
          + ([...error.message.matchAll(/ERROR:\s+([^\n]*)/g)].at(-1)?.[1] ?? error.message).slice(0, 300));
      }
    }
  }
  evidence.checks.service_database_suites = { suites: serviceSuites, runs: serviceSuiteRuns };
  assert.deepEqual(suiteFailures, [], `service database suites failed:\n${suiteFailures.join('\n')}`);
  // Withdrawing a lab result, through lab-api's own services as its exact runtime role and on two connections at once
  // (a withdrawal beside a correction, a check, a release and another withdrawal). lab-api's own tests skip this file,
  // which needs a database: a fresh copy, as it commits its rows.
  const labWithdrawDatabase = 'hid_lab_withdraw_rehearsal';
  command('copy the migrated database for the lab withdrawal tests', join(pgBindir, 'createdb'),
    ['-T', serviceSuitesDatabase, labWithdrawDatabase]);
  const labApi = join(repository, 'services/lab-api');
  const labWithdraw = JSON.parse(command('lab result withdrawal on two connections', process.execPath,
    [join(labApi, 'node_modules/jest/bin/jest.js'), '--runInBand', '--json', 'src/lab/lab-result-withdraw.pg.spec.ts'],
    { LAB_WITHDRAW_REHEARSAL_URL: url(labWithdrawDatabase) }, 0, { cwd: labApi, timeout: 900_000 }));
  assert(labWithdraw.success && labWithdraw.numPassedTests > 0 && labWithdraw.numPassedTests === labWithdraw.numTotalTests,
    'Every lab withdrawal test must run and pass');
  evidence.checks.lab_result_withdrawal = { tests: labWithdraw.numPassedTests };
  const workflowEnvironment = {
    PGDATABASE: database, DATABASE_URL: url(database), CORS_ORIGINS: 'http://127.0.0.1', AUTH_MODE: 'local',
    AUTH_SIGNING_SECRET: randomBytes(32).toString('base64url'),
    AUTH_LOGIN_PEPPER: randomBytes(32).toString('base64url'),
    OTP_HMAC_KEY_B64: Buffer.alloc(32, 0x33).toString('base64'),
  };
  evidence.checks.otp_runtime = JSON.parse(command('exact-role OTP workflow and concurrency', process.execPath,
    [join(repository, 'services/identity-api/scripts/verify-otp-recovery-runtime.mjs')], workflowEnvironment));
  evidence.checks.patient_runtime = JSON.parse(command('exact-role patient HTTP workflow and sessions', process.execPath,
    [join(repository, 'services/identity-api/scripts/verify-patient-runtime.mjs')], workflowEnvironment));
  evidence.checks.emergency_contacts_runtime = JSON.parse(command('exact-role emergency contacts workflow and alert claim',
    process.execPath, [join(repository, 'services/identity-api/scripts/verify-emergency-contacts-runtime.mjs')], workflowEnvironment));
  evidence.checks.provider_enrollment_runtime = JSON.parse(command('exact-role facility self sign-up workflow, gate, cap and review',
    process.execPath, [join(repository, 'services/identity-api/scripts/verify-provider-enrollment-runtime.mjs')], workflowEnvironment));
  // 0127: single sign-on hand-off, product gate, back-channel logout and product sign-out, with the in-process fake provider.
  evidence.checks.sso_runtime = JSON.parse(command('exact-role single sign-on hand-off, product gate and sign-out',
    process.execPath, [join(repository, 'services/identity-api/scripts/verify-sso-runtime.mjs')], workflowEnvironment));
  // 0130/0131: registration at the desk without a NIN, and opening this facility's own patient without a PIN.
  evidence.checks.desk_registration_own_facility_runtime = JSON.parse(command(
    'exact-role registration without a NIN and own-facility opening', process.execPath,
    [join(repository, 'services/identity-api/scripts/verify-desk-registration-own-facility-runtime.mjs')], workflowEnvironment));
  // 0177: a registration with a NIN decided on the patients who match it now, by a second approver.
  evidence.checks.registration_second_approval_runtime = JSON.parse(command(
    'exact-role second approval of a registration with a NIN', process.execPath,
    [join(repository, 'services/identity-api/scripts/verify-registration-second-approval-runtime.mjs')], workflowEnvironment));
  // P4c: Identity, EHR, Lab and Pharmacy booted from their own code, each as its exact runtime role.
  evidence.checks.order_routes_runtime = JSON.parse(command('exact-role cross-facility lab requests and prescriptions',
    process.execPath, [join(repository, 'services/ehr-api/scripts/verify-order-routes-runtime.mjs')], workflowEnvironment));
  // 0104: records processing asked for, approved, used by OCR, fenced from the chart, Lab and Pharmacy, and revoked.
  evidence.checks.records_processing_runtime = JSON.parse(command('exact-role records processing for OCR',
    process.execPath, [join(repository, 'services/ehr-api/scripts/verify-records-processing-runtime.mjs')], workflowEnvironment));
  // 0124: the patient on this facility's own lab and pharmacy work, through lab-api and pharmacy-api with
  // OWN_WORK_PATIENT_CARD_ENABLED=true (they answer 200 whatever the readers do, so only this proves the readers answer).
  evidence.checks.own_work_patient_cards_runtime = JSON.parse(command('exact-role patient details on own lab and pharmacy work',
    process.execPath, [join(repository, 'services/ehr-api/scripts/verify-own-work-patient-cards-runtime.mjs')], workflowEnvironment));
  // 0125: the prescriber's priority, strength, form, duration and quantity on this facility's own pharmacy work,
  // through ehr-api and pharmacy-api with PRESCRIPTION_DISPENSING_DETAILS_ENABLED=true (pharmacy-api answers 200
  // whatever its reader does, so only this proves the reader answers).
  evidence.checks.prescription_details_runtime = JSON.parse(command('exact-role prescription details on own pharmacy work',
    process.execPath, [join(repository, 'services/ehr-api/scripts/verify-prescription-details-runtime.mjs')], workflowEnvironment));
  // 0129: a staff member's chosen facility, kept per sign-in, through Identity's full pipeline with
  // STAFF_FACILITY_SELECTION_MODE off, keep and ask (a failed read answers 200 'unavailable' and keep answers no field
  // when nothing is stored, so only this proves the choice is stored and read).
  evidence.checks.facility_selection_runtime = JSON.parse(command('exact-role facility choice kept per sign-in',
    process.execPath, [join(repository, 'services/identity-api/scripts/verify-facility-selection-runtime.mjs')], workflowEnvironment));
  // 0155 and 0156 (APPT-1): book by a search and by this facility's own patient, the clash, reschedule, cancel,
  // no-show, check-in with the appointment as the basis and with a fresh search, "My appointments" and the call list,
  // through ehr-api's AppointmentsService and identity-api's call list as their exact runtime roles.
  evidence.checks.appointments_runtime = JSON.parse(command('exact-role appointments, check-in and the call list',
    process.execPath, [join(repository, 'services/ehr-api/scripts/verify-appointments-runtime.mjs')], workflowEnvironment));
  // 0133: this facility's own pharmacy and lab work and the automatic send to the hospital's own pharmacy, through
  // ehr-api, pharmacy-api and lab-api: the doctor's activation sends, the pharmacist and the lab scientist without a
  // grant work on it (every row, execution reads included, names the patient with basis own-work), a hold or an edit
  // withdraws the send and the prescriber is told, and neither reads the chart (the services fall back to Identity's
  // consent whatever 0133's check does, so only this proves the check answers).
  evidence.checks.own_facility_work_runtime = JSON.parse(command('exact-role own facility pharmacy and lab work',
    process.execPath, [join(repository, 'services/ehr-api/scripts/verify-own-facility-work-runtime.mjs')], workflowEnvironment));
  // BILL-1 (0157-0162): patient billing and pharmacy point-of-care stock, every command as hid_ehr_api_runtime or
  // hid_pharmacy_api_runtime through the functions the routes call (totals agree after each; the stock ledger agrees).
  evidence.checks.patient_billing_runtime = JSON.parse(command('exact-role patient billing and pharmacy stock',
    process.execPath, [join(repository, 'services/ehr-api/scripts/verify-patient-billing-runtime.mjs')], workflowEnvironment));
  // 0163 and 0164 (ED-1): the emergency department board through ehr-api's EdBoardService as its exact runtime role:
  // arrival by each basis (a search's matchRef, this facility's own patient, an emergency search with the member's
  // break-glass grant), triage, move, the visit link, each disposition, leave, cancel, the waiting-list helper and the
  // mirror of a close on the waiting list.
  evidence.checks.ed_board_runtime = JSON.parse(command('exact-role emergency department board',
    process.execPath, [join(repository, 'services/ehr-api/scripts/verify-ed-board-runtime.mjs')], workflowEnvironment));
  // 0174 and 0175 (ID-8a, ID-8b; Ola's condition): a merge request and its approve (refused while the source is in
  // care), the kept record's chart reading the source's rows through the link as each service's exact runtime role
  // (the allergy gate, duplicate medicines, current medicines with pharmacy progress, problems, latest vitals, open
  // lab requests, Lab's released result, the visit list, the per-visit reads and emergency mode, each audited with
  // viaMerge), the staff chat's sources read through the link, the source itself refused, Q1's five named
  // corrections from the kept record's chart and nothing
  // else, and undo (the reads drop the source; no grant on it is restored).
  evidence.checks.patient_merge_runtime = JSON.parse(command('exact-role merge by link: reads, corrections and undo',
    process.execPath, [join(repository, 'services/ehr-api/scripts/verify-patient-merge-runtime.mjs')], workflowEnvironment));
  await withClient(database, (client) => client.query(baselineSql));
  evidence.checks.schema = { dry_run_rolled_back: true, applied: files.length, rerun_pending: 0, schema_rls_suite: 'passed' };
  // Release A (coordinator, 19 November 2026, on #280): the runner applies the pending files one by one, each in
  // its own transaction, so a release can stop between two of them. That is acceptable only if today's live images
  // still pass their runtime verifiers on the schema left after 0132 and after 0135. (Not after 0136: it changes the
  // role table on purpose, Q103 A, which the live verifiers' flows encode; this branch's verifiers prove it.) HID_REHEARSAL_LIVE_TREE is a copy of the live images' commit (git archive of it;
  // HID_REHEARSAL_LIVE_COMMIT names it in the evidence). Its own runner and role bootstrap build the live schema
  // with its runtime grants, as production has them; this branch's runner then applies this branch's files up to
  // each point, on a copy of that database, and the live tree's own runtime verifiers (those its rehearsal runs)
  // boot the live code as its exact runtime roles. Dependencies the live tree lacks are this checkout's.
  const liveTree = process.env.HID_REHEARSAL_LIVE_TREE;
  // Each live verifier's result is recorded and the rehearsal goes on; any live failure fails it at the end.
  liveFailures.length = 0;
  if (!liveTree) {
    evidence.checks.live_images_mid_release = { skipped: 'HID_REHEARSAL_LIVE_TREE not set' };
  } else {
    const live = resolve(liveTree);
    const liveService = join(live, 'services/ehr-api');
    const linked = [];
    for (const directory of ['.', ...(await readdir(join(live, 'services'))).map((name) => `services/${name}`)]) {
      const own = join(repository, directory, 'node_modules');
      const target = join(live, directory, 'node_modules');
      // A link an earlier rehearsal left to a checkout that is gone is replaced.
      if (!existsSync(target) && (await lstat(target).catch(() => null))?.isSymbolicLink()) await rm(target);
      if (!existsSync(target) && existsSync(own)) {
        await symlink(own, target);
        linked.push(directory);
      }
    }
    const liveRehearsal = await readFile(join(live, 'scripts/tuf-staging-migration-rehearsal.mjs'), 'utf8');
    const liveVerifiers = [...new Set(liveRehearsal.match(/services\/[a-z-]+\/scripts\/verify-[a-z-]+-runtime\.mjs/g))];
    assert(liveVerifiers.length > 0, 'The live tree runs no runtime verifier');
    // A live verifier's guard that checks the database's shape, not the live code: a later file changes that
    // shape on purpose. 0128 adds two columns to identity.list_my_access_requests, which the live consent service
    // reads by name with select *. 0145 (ID-7) audits a desk registration's replay as its own row (replayed: true),
    // so the live desk verifier's count of registration audit rows sees one more; the replay's answer is the same.
    // Such a verifier runs from a copy beside it with that one line set to the shape this branch leaves (the
    // replay rows are counted and set aside, at most one); the line, before and after, is in the evidence, and the
    // code it boots is the live code.
    const liveGuards = {
      'services/ehr-api/scripts/verify-records-processing-runtime.mjs': [
        "assert.deepEqual([code?.active, listColumns], [true, 12], 'a database with 0104');",
        "assert.deepEqual([code?.active, listColumns], [true, 14], 'a database with 0104 and 0128');"],
      // BILL-5 (0157): a hospital's invitable roles gain cashier and billing_officer (the database's
      // identity.staff_invitable_roles, which the live staff page answers as it is).
      // The governed administrator's codes are org_admin's nine and 0157's ten billing codes.
      // CHW-1 (0176): the hospital's list then gains community_health_worker, last, and today's identity-api
      // answers that list as it is. CHW-1's own identity-api leaves the role out while
      // COMMUNITY_HEALTH_WORKER_ENABLED is off, so to keep it hidden its image goes live before 0176; these guards
      // are the worst case, 0176 under today's image. One key holds every change to this verifier (a second key
      // would replace the first): BILL-5's two for a live tree before 0157, then the community health worker
      // after the billing roles, both as release I and later write that line and as BILL-5's guard leaves it.
      // A third element is the migration that changes the shape: at a point before it the live line holds as it is
      // (0176's role is not in the list after 0173, 0174 or 0175). A live tree that has that migration itself runs
      // the image written with it, so its line holds as it is at every point.
      'services/identity-api/scripts/verify-provider-enrollment-runtime.mjs': [[
        "{ code: 'pharmacist', licenceBody: 'PCN' }, { code: 'receptionist', licenceBody: null }]);",
        "{ code: 'pharmacist', licenceBody: 'PCN' }, { code: 'receptionist', licenceBody: null }, { code: 'cashier', licenceBody: null }, { code: 'billing_officer', licenceBody: null }]);", '0157'], [
        'assert.equal(governedView.permissions.length, 9);',
        'assert.equal(governedView.permissions.length, 19);', '0157'], [
        "    { code: 'cashier', licenceBody: null }, { code: 'billing_officer', licenceBody: null }]);",
        "    { code: 'cashier', licenceBody: null }, { code: 'billing_officer', licenceBody: null }, { code: 'community_health_worker', licenceBody: null }]);", '0176'], [
        "{ code: 'receptionist', licenceBody: null }, { code: 'cashier', licenceBody: null }, { code: 'billing_officer', licenceBody: null }]);",
        "{ code: 'receptionist', licenceBody: null }, { code: 'cashier', licenceBody: null }, { code: 'billing_officer', licenceBody: null }, { code: 'community_health_worker', licenceBody: null }]);", '0176']],
      // 0182: a registration without a NIN is not approved past a match the approver was not shown. 0177's image
      // answers that refusal as the conflict it knows (412, reload), with nothing written; the patient that line
      // registers is then added by the owner.
      'services/identity-api/scripts/verify-registration-second-approval-runtime.mjs': [
        "  const newest = (await decide('approver', await withoutNin(common), 201)).patient.patientId;",
        "  assert.equal((await decide('approver', await withoutNin(common), 412)).code, 'VERSION_CONFLICT'); const newest = randomUUID(); await pool.query(`insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, status, source_system) values ($1, $2, $3, $4, $3 || ' ' || $4, $5::date, 'active', 'hid')`, [newest, hid('RT'), common.firstName, common.lastName, common.dateOfBirth]);", '0182'],
      'services/identity-api/scripts/verify-desk-registration-own-facility-runtime.mjs': [
        'assert.equal(registrationAudits, 3);',
        "const replays = (await pool.query(`select count(*)::integer as n from audit.events where action in ('identity.registration.without-nin', 'identity.registration.without-nin.review') and facility_id = $1 and outcome = 'success' and details ? 'replayed'`, [ids.facA])).rows[0].n; assert(replays <= 1, 'At most the one replay is audited as a replay'); assert.equal(registrationAudits - replays, 3);"],
    };
    const guardsChanged = [];
    // What changed at each point, once for points in a row with the same answer.
    const noteGuards = (verifier, note, last) => {
      const previous = guardsChanged.findLast((entry) => entry.verifier === verifier);
      if (previous) {
        const { from: _from, ...before } = previous;
        if (JSON.stringify(before) === JSON.stringify(note)) return;
      }
      guardsChanged.push({ ...note, from: last });
    };
    const liveScript = async (verifier, last) => {
      const entry = liveGuards[verifier];
      if (!entry) return join(live, verifier);
      // One [before, after] pair, or a list of them (BILL-1's 0157 changes two lines of one verifier).
      const guards = Array.isArray(entry[0]) ? entry : [entry];
      const original = await readFile(join(live, verifier), 'utf8');
      // A live tree with 0128 (Release A and later) reads the shape itself (`has0128 ? 14 : 12`): no old line, so
      // its verifier runs as it is. The old line, where present, must be there exactly once.
      let changed = original;
      const applied = [];
      for (const guard of guards) {
        // Nor does a file the live tree has already: its verifier states what its own images answer.
        if (guard[2] && (last < guard[2] || guard[2] <= liveLast)) continue;
        const occurrences = changed.split(guard[0]).length - 1;
        if (occurrences === 0) continue;
        assert.equal(occurrences, 1, `the live ${basename(verifier)} guard is not as expected`);
        changed = changed.replace(guard[0], guard[1]);
        applied.push({ line_before: guard[0], line_after: guard[1] });
      }
      if (applied.length === 0) {
        noteGuards(verifier, { verifier, live_sha256: sha256(original),
          unchanged: 'the live verifier has no line that a file up to this point changes' }, last);
        return join(live, verifier);
      }
      const copy = join(live, verifier.replace(/[^/]+$/, (name) => `rehearsal-copy-${name}`));
      await writeFile(copy, changed);
      noteGuards(verifier, applied.length === 1 ? { verifier, live_sha256: sha256(original), ...applied[0] }
        : { verifier, live_sha256: sha256(original), lines: applied }, last);
      return copy;
    };
    const liveFiles = (await readdir(join(liveService, 'database/migrations'))).filter((name) => /^\d{4}_.+\.sql$/.test(name)).sort();
    const liveLast = liveFiles.at(-1).slice(0, 4);
    assert.deepEqual(files.slice(0, liveFiles.length), liveFiles, 'The live migrations are not a prefix of this branch\'s');
    command('create the live images\' database', join(pgBindir, 'createdb'), ['hid_live_base']);
    migration(`live schema 0001-${liveLast} by the live runner`, join(liveService, 'scripts/apply-migrations.mjs'),
      'hid_live_base');
    migration('live runtime roles and grants by the live bootstrap',
      join(liveService, 'scripts/bootstrap-database-roles.mjs'), 'hid_live_base');
    // The points after which the live images' verifiers run: HID_REHEARSAL_LIVE_POINTS (comma-separated 4-digit
    // numbers, each one of this branch's files after the live schema), else Release A's 0132 and 0135 while those
    // are still pending, else every pending file (a later release, for example Release B on Release A's images).
    const pending = files.slice(liveFiles.length).map((name) => name.slice(0, 4));
    const requestedPoints = (process.env.HID_REHEARSAL_LIVE_POINTS ?? '').split(',').map((point) => point.trim())
      .filter(Boolean);
    for (const point of requestedPoints) {
      assert(/^\d{4}$/.test(point) && pending.includes(point),
        `HID_REHEARSAL_LIVE_POINTS names ${point}, which is not one of this branch's files after the live schema`);
    }
    const points = requestedPoints.length > 0 ? requestedPoints
      : ['0132', '0135'].every((point) => pending.includes(point)) ? ['0132', '0135'] : pending;
    const results = [];
    for (const last of new Set(points)) {
      // Letters only: url() accepts hid_[a-z_]+. The point's own digits as letters (0138 -> hid_live_abdi).
      const db = `hid_live_${last.replace(/\d/g, (digit) => 'abcdefghij'[Number(digit)])}`;
      command(`copy the live database for ${last}`, join(pgBindir, 'createdb'), ['-T', 'hid_live_base', db]);
      const subset = join(temporary, `migrations-through-${last}`);
      await mkdir(subset);
      const through = files.filter((name) => name.slice(0, 4) <= last);
      for (const name of through) await copyFile(join(service, 'database/migrations', name), join(subset, name));
      const applied = migration(`this branch's files ${files[liveFiles.length].slice(0, 4)}-${last} on the live schema`,
        'apply-migrations.mjs', db, { HID_TEST_MIGRATION_DIRECTORY: subset });
      assert.match(migration(`nothing pending through ${last}`, 'apply-migrations.mjs', db,
        { HID_TEST_MIGRATION_DIRECTORY: subset }), /^0 pending migration\(s\)/);
      // The live verifiers run only against a database named hid_rehearsal (their own guard), so this copy takes
      // that name while they run and the rehearsal's own database waits under another; both names are put back.
      const liveEnvironment = {
        PGDATABASE: database, DATABASE_URL: url(database), CORS_ORIGINS: 'http://127.0.0.1', AUTH_MODE: 'local',
        AUTH_SIGNING_SECRET: randomBytes(32).toString('base64url'),
        AUTH_LOGIN_PEPPER: randomBytes(32).toString('base64url'),
        OTP_HMAC_KEY_B64: Buffer.alloc(32, 0x33).toString('base64'),
      };
      const rename = (from, to) => withClient('postgres', async (client) => {
        await client.query('select pg_terminate_backend(pid) from pg_stat_activity where datname = $1', [from]);
        await client.query(`alter database ${quote(from)} rename to ${quote(to)}`);
      });
      const verified = {};
      await rename(database, 'hid_rehearsal_main');
      try {
        await rename(db, database);
        try {
          for (const verifier of liveVerifiers) {
            const name = basename(verifier, '.mjs');
            try {
              verified[name] = JSON.parse(command(`live ${basename(verifier)} after ${last}`,
                process.execPath, [await liveScript(verifier, last)], liveEnvironment)).status ?? 'passed';
            } catch (error) {
              const message = String(error?.message ?? error).split('\n').find((line) => /Assertion|Error/.test(line))
                ?? String(error?.message ?? error).slice(0, 300);
              verified[name] = `failed: ${message.slice(0, 400)}`;
              liveFailures.push(`${name} after ${last}: ${message.slice(0, 400)}`);
            }
          }
        } finally {
          await rename(database, db);
        }
      } finally {
        await rename('hid_rehearsal_main', database);
      }
      results.push({ through: last, applied: through.length - liveFiles.length,
        runner_output_sha256: sha256(applied), live_verifiers: verified });
    }
    evidence.checks.live_images_mid_release = {
      live_commit: process.env.HID_REHEARSAL_LIVE_COMMIT ?? 'not named', live_schema: liveLast,
      live_verifiers: liveVerifiers, live_verifier_guards_changed: guardsChanged,
      dependencies_from_this_checkout: linked, points: results };

    // The release's dry run on the live base (coordinator, #258, 20 November 2026, after Release A's production
    // dry run stopped at 01:33 UTC). That dry run runs every pending file in one transaction, so once it holds an
    // earlier file's locks a later file makes one NOWAIT attempt, and a request in flight at that instant stopped
    // it. This branch's runner rolls back and runs the dry run again (dry-run-attempts.mjs). Here, on a copy of
    // the live base with a real (unsealed) facility's staff: while 0136 is pending, its stop for active real staff
    // (owner Q113 A) is not retried; with those staff ended, a reader of identity.consent_grants (the table that
    // stopped production's dry run, read by identity-api on every chart opening), a token refresh's write to
    // auth.sessions and the OCR worker's poll of ehr.documents are each in flight in turn, and the dry run must
    // pass, retrying whenever a pending file locks that table against them; and with the reader never leaving,
    // it must stop after its bound with the file's own refusal. Each run must leave nothing applied.
    const dryDb = 'hid_live_dry';
    command('copy the live database for the dry runs', join(pgBindir, 'createdb'), ['-T', 'hid_live_base', dryDb]);
    const pendingFiles = files.slice(liveFiles.length);
    const appliedBeyondLive = async () => (await withClient(dryDb, (client) => client.query(
      'select count(*)::integer as count from migration.schema_migrations where version > $1',
      [liveFiles.at(-1)]))).rows[0].count;
    const realStaff = ['admin', 'doctor', 'nurse', 'receptionist'];
    await withClient(dryDb, (client) => client.query(`begin;
      insert into identity.organizations (id, name, slug, active) values
        ('fa000000-0000-4000-8000-0000000000a1', 'Fictional Clinic Group', 'fictional-clinic-group-live-dry', true);
      insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status) values
        ('fa100000-0000-4000-8000-0000000000f1', 'fa000000-0000-4000-8000-0000000000a1', 'Fictional Clinic', 'FIC-LD1',
         'Africa/Lagos', true, 'verified');
      ${realStaff.map((role, index) => `
      insert into auth.accounts (id, subject, email, status, password_hash, password_algorithm, token_version)
      values ('fa200000-0000-4000-8000-00000000000${index + 1}', 'synthetic:live-dry:${role}', '${role}@live-dry.invalid',
        'active', 'synthetic-hash', 'argon2id', 1);
      insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active)
      values ('fa400000-0000-4000-8000-00000000000${index + 1}', 'fa200000-0000-4000-8000-00000000000${index + 1}',
        'Fictional ${role}', '${role}@live-dry.invalid', 'verified', '${role}', true);
      insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
        membership_role, app_role, is_primary, active)
      values ('fa500000-0000-4000-8000-00000000000${index + 1}', 'fa400000-0000-4000-8000-00000000000${index + 1}',
        'fa200000-0000-4000-8000-00000000000${index + 1}', 'fa000000-0000-4000-8000-0000000000a1',
        'fa100000-0000-4000-8000-0000000000f1', '${role}', '${role}', true, true);
      insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
      values (gen_random_uuid(), 'fa200000-0000-4000-8000-00000000000${index + 1}', '${role}', 'facility',
        'fa500000-0000-4000-8000-00000000000${index + 1}', 'fa100000-0000-4000-8000-0000000000f1', 'Synthetic real-facility role');`).join('')}
      commit;`));
    const liveDry = { pending: pendingFiles.length };
    const dryOutput = () => { const entry = logs.at(-1); return `${entry.stdout}\n${entry.stderr}`; };
    const attemptLines = (output) => output.split('\n').filter((line) => /^Dry run attempt \d+ of \d+: /.test(line));
    if (pendingFiles.includes('0136_role_permission_changes.sql')) {
      migration('live base dry run stops at 0136 while real staff are active', 'apply-migrations.mjs', dryDb,
        {}, 'failure', ['--dry-run']);
      const output = dryOutput();
      assert.match(output, /Migration 0136_role_permission_changes\.sql: 0136 stopped, nothing was changed: real staff would be affected/);
      assert.deepEqual(attemptLines(output), [], 'The stop for real staff is not a busy table, so it is not retried');
      assert.equal(await appliedBeyondLive(), 0);
      liveDry.real_staff_stop = 'stopped at 0136, not retried, nothing applied';
    } else {
      liveDry.real_staff_stop = 'not run: 0136 is not pending on this live base';
    }
    await withClient(dryDb, (client) => client.query(`begin;
      set local session_replication_role = replica;
      update identity.staff_facility_memberships set active = false where facility_id = 'fa100000-0000-4000-8000-0000000000f1';
      insert into auth.sessions (id, account_id, family_id, refresh_token_sha256, access_jti, account_token_version,
        authentication_method, issued_at, expires_at, absolute_expires_at)
      values ('fa600000-0000-4000-8000-000000000001', 'fa200000-0000-4000-8000-000000000002',
        'fa610000-0000-4000-8000-000000000001', repeat('a', 64), 'fa620000-0000-4000-8000-000000000001', 1,
        'password', now(), now() + interval '1 hour', now() + interval '1 day');
      commit;`));
    // What each pending file locks, from its own LOCK TABLE statements, so each case below knows whether a
    // session in flight must cost the dry run an attempt (Ola, #306 nit 2 and #302 round 3): a case asserts a
    // retry only when a pending file locks that table in a mode the session's lock conflicts with.
    const lockStatements = Object.fromEntries(await Promise.all(pendingFiles.map(async (name) => [name,
      ((await readFile(join(service, 'database/migrations', name), 'utf8')).match(/lock table[^;]*;/gi) ?? [])
        .map((statement) => statement.replace(/\s+/g, ' ').toLowerCase())])));
    const lockedAgainst = (table, modes) => pendingFiles.filter((name) => lockStatements[name]
      .some((statement) => statement.includes(table) && modes.some((mode) => statement.includes(` in ${mode} mode`))));
    const againstReaders = ['access exclusive'];
    const againstWriters = ['share', 'share row exclusive', 'exclusive', 'access exclusive'];
    // A session in flight: its own psql process (a synchronous child would stall this one's event loop), holding
    // its statement's lock on `table` for holdSeconds. Long enough that the dry run reaches the locking file while
    // it is held, even on a slow runner (Ola, #306 nit 2).
    const inFlight = async (table, mode, statement, holdSeconds) => {
      const child = spawn(join(pgBindir, 'psql'), ['-X', '-q', '-d', dryDb, '-c',
        `begin; ${statement}; select pg_sleep(${holdSeconds}); commit;`],
      { env: baseEnvironment, stdio: 'ignore' });
      const exited = new Promise((done) => child.on('exit', done));
      for (let tries = 0; ; tries += 1) {
        const held = (await withClient(dryDb, (client) => client.query(`select pid from pg_locks
          where locktype = 'relation' and relation = $1::regclass and granted
            and pid <> pg_backend_pid() and mode = $2`, [table, mode]))).rows;
        if (held.length) return { pid: held[0].pid, exited };
        assert(tries < 100, `The session in flight never took its lock on ${table}`);
        await new Promise((done) => setTimeout(done, 50));
      }
    };
    const dryRunWith = async (label, session) => {
      const held = await inFlight(...session.lock, session.holdSeconds);
      migration(`live base dry run with ${label} in flight`, 'apply-migrations.mjs', dryDb, {}, 0, ['--dry-run']);
      const output = dryOutput();
      await held.exited;
      assert.match(output, /Dry run succeeded; all changes were rolled back/);
      assert.equal(await appliedBeyondLive(), 0);
      const lines = attemptLines(output);
      if (session.locking.length) {
        assert(lines.length >= 1, `${label}: ${session.locking.join(', ')} locks it, so an attempt must be retried`);
        assert(lines.every((line) => /^Dry run attempt \d+ of \d+: \d{4}_[a-z0-9_]+\.sql was busy after \d+ ms; rolled back, trying again in \d+ ms$/.test(line)));
      }
      return { held: `${session.lock[0]}, ${session.holdSeconds} s`, locked_by_pending: session.locking,
        attempt_lines: lines, result: 'passed, nothing applied' };
    };
    // 1. A reader of identity.consent_grants (identity-api, on every chart opening; it stopped production's dry run).
    const consentLocking = lockedAgainst('identity.consent_grants', againstReaders);
    liveDry.reader_in_flight = await dryRunWith('a consent_grants reader', {
      lock: ['identity.consent_grants', 'AccessShareLock', 'select count(*) from identity.consent_grants'],
      holdSeconds: 10, locking: consentLocking });
    if (consentLocking.length) {
      // A reader that never leaves must stop the dry run after its bound (here three attempts, 100 ms apart:
      // test-only bounds), with the file's own refusal as the runner's last words.
      const longReader = await inFlight('identity.consent_grants', 'AccessShareLock',
        'select count(*) from identity.consent_grants', 120);
      migration('live base dry run against a reader that never leaves', 'apply-migrations.mjs', dryDb,
        { HID_TEST_DRY_RUN_ATTEMPTS: '3', HID_TEST_DRY_RUN_PAUSE_MS: '100' }, 'failure', ['--dry-run']);
      const stopped = dryOutput();
      await withClient(dryDb, (client) => client.query('select pg_terminate_backend($1)', [longReader.pid]));
      await longReader.exited;
      const lines = attemptLines(stopped);
      assert.equal(lines.length, 3);
      assert.match(lines.at(-1), /^Dry run attempt 3 of 3: \d{4}_[a-z0-9_]+\.sql was busy after \d+ ms; no attempt left$/);
      assert.match(stopped, /Migration failed: Migration (\d{4})_[a-z0-9_]+\.sql: \1: .*(so it does not wait|stayed busy for 5 seconds)(; nothing applied)?; run the release again at a quieter time/);
      assert.equal(await appliedBeyondLive(), 0);
      liveDry.bound = { attempts: 3, result: 'stopped with the file\'s own refusal, nothing applied' };
    } else {
      liveDry.bound = 'not run: no pending file locks identity.consent_grants against readers';
    }
    // 2. A token refresh's write in flight (identity-api rotates the session row on every refresh).
    liveDry.token_refresh_in_flight = await dryRunWith('a token refresh', {
      lock: ['auth.sessions', 'RowExclusiveLock', `update auth.sessions set last_used_at = clock_timestamp(),
        row_version = row_version + 1 where id = 'fa600000-0000-4000-8000-000000000001'`],
      holdSeconds: 10, locking: lockedAgainst('auth.sessions', againstWriters) });
    // 3. The OCR worker's poll (ocr.claim_worker_job_fair joins ehr.documents, every second by default).
    liveDry.ocr_poll_in_flight = await dryRunWith('an OCR worker poll', {
      lock: ['ehr.documents', 'AccessShareLock', `select count(*) from ocr.jobs job
        join ehr.documents document on document.id = job.document_id`],
      holdSeconds: 10, locking: lockedAgainst('ehr.documents', againstReaders) });
    evidence.checks.live_base_dry_run = liveDry;
  }
  const before = await snapshot(database);
  const beforeIntegrity = await integrity(database);
  const backupPath = join(evidenceDirectory, 'pre-migration.dump');
  evidence.backup_started_at = new Date().toISOString();
  command('pre-migration backup', join(pgBindir, 'pg_dump'), ['--format=custom', '--file', backupPath, database]);
  command('inspect backup archive', join(pgBindir, 'pg_restore'), ['--list', backupPath]);
  evidence.backup = await artifact('pre-migration.dump');
  evidence.backup_completed_at = new Date().toISOString();
  evidence.checks.pre_migration_integrity = beforeIntegrity;
  // The same ownership boundary (giveSchemaToNonSuperuser) on an independent
  // restored synthetic database, with the baseline records, for the schema's
  // additional suites.
  restore('hid_owner_check', backupPath);
  const ownerCheck = await giveSchemaToNonSuperuser('hid_owner_check');
  for (const name of additionalSuites) command(`non-superuser definer ownership integration ${name}`, join(pgBindir, 'psql'),
    ['-X', '-d', 'hid_owner_check', '-v', 'ON_ERROR_STOP=1', '-f', join(service, 'database/tests', name)]);
  evidence.checks.non_superuser_definer_owner = {...ownerCheck,runtime_callers:'exact service roles',suites:additionalSuites};
  await writeFile(join(evidenceDirectory, 'before-counts-checksums.json'), JSON.stringify(before, null, 2) + '\n');
  await artifact('before-counts-checksums.json');
  process.stdout.write('Synthetic schema, baseline records, and pre-migration backup verified.\n');

  const dryA = migration('source scan A', 'stage-legacy-identity.mjs', database, {}, 0, ['--dry-run']);
  const dryB = migration('source scan B', 'stage-legacy-identity.mjs', database, {}, 0, ['--dry-run']);
  assert.equal(dryA, dryB, 'Synthetic source checksums must reproduce');
  migration('stage synthetic source', 'stage-legacy-identity.mjs');
  migration('promote synthetic source', 'promote-legacy-identity.mjs');
  const promoted = await snapshot(database);
  migration('idempotent promotion retry', 'promote-legacy-identity.mjs');
  const retried = await snapshot(database);
  for (const [name, value] of Object.entries(promoted)) {
    if (name.startsWith('migration.') || name.startsWith('sequence:')) continue;
    assert.deepEqual(retried[name], value, `Promotion retry changed ${name}`);
  }
  migration('reconcile synthetic source', 'reconcile-legacy-identity.mjs');
  evidence.checks.migration = await withClient(database, async (client) => {
    const run = (await client.query(`select status, mode, source_counts, target_counts,
      source_checksum_sha256, target_checksum_sha256 from migration.runs where id=$1`, [runId])).rows[0];
    assert.equal(run.status, 'verified');
    const patient = (await client.query(`select id, account_id, hid_code, full_name,
      dob::text, created_at, updated_at from identity.patients where id=$1`, [ids.patient])).rows[0];
    assert.equal(patient.account_id, ids.account);
    assert.equal(patient.hid_code, 'HID-JKLMNPQR');
    assert.equal(patient.full_name, 'Àdá Synthetic 患者');
    assert.equal(patient.dob, '2000-02-29');
    assert.equal(patient.created_at.toISOString(), '2025-01-01T00:00:00.000Z');
    assert.equal(patient.updated_at.toISOString(), '2026-01-01T00:00:00.000Z');
    const request = (await client.query('select migration_hold_reason from identity.access_requests where id=$1', [ids.request])).rows[0];
    assert.equal(request.migration_hold_reason, 'legacy_request_purpose_unmapped');
    const grant = (await client.query('select migration_hold_reason from identity.consent_grants where id=$1', [ids.consent])).rows[0];
    assert.equal(grant.migration_hold_reason, 'legacy_grant_purpose_unmapped');
    assert.equal((await client.query('select outcome from audit.events where event_id=$1', [ids.audit])).rows[0].outcome, 'denied');
    assert.equal((await client.query('select count(*)::integer as n from migration.conflicts')).rows[0].n, 0);
    return { ...run, source_scan_reproducible: true, promotion_retry: 'unchanged application tables',
      ids_hid_accounts_unicode_timestamps: 'passed', legacy_consent_hold: 'preserved' };
  });
  evidence.checks.post_migration_integrity = await integrity(database);
  const after = await snapshot(database);
  await writeFile(join(evidenceDirectory, 'after-counts-checksums.json'), JSON.stringify(after, null, 2) + '\n');
  await artifact('after-counts-checksums.json');

  const restoreStarted = performance.now();
  restore('hid_restored', backupPath);
  evidence.restore = { destination: 'disposable Unix-socket database hid_restored',
    duration_ms: Math.round(performance.now() - restoreStarted), backup_sha256: evidence.backup.sha256 };
  assert.equal(sha256(await readFile(backupPath)), evidence.backup.sha256);
  assert.deepEqual(await snapshot('hid_restored'), before, 'Restore must reproduce every table and sequence');
  evidence.checks.restore_integrity = await integrity('hid_restored');
  migration('verify restored runtime grants', 'bootstrap-database-roles.mjs', 'hid_restored', {}, 0, ['--verify-only']);
  command('restored schema and authorization integration', join(pgBindir, 'psql'),
    ['-X', '-d', 'hid_restored', '-v', 'ON_ERROR_STOP=1', '-f', join(service, 'database/tests/schema.integration.sql')]);
  for (const name of additionalSuites) {
    command(`restored rollback-only integration ${name}`, join(pgBindir, 'psql'),
      ['-X', '-d', 'hid_restored', '-v', 'ON_ERROR_STOP=1', '-f', join(service, 'database/tests', name)]);
  }
  evidence.checks.restore = { all_table_checksums_and_sequences_match: true, runtime_roles: 'passed',
    schema_authorization_suite: 'passed', application_http: 'not executed' };
  process.stdout.write('Synthetic promotion, reconciliation, retry, and exact pre-migration restore verified.\n');

  // Real SQL constraint denials run inside rollback-only transactions.
  await withClient('hid_restored', async (client) => {
    const denials = [
      ['23505', `insert into identity.patients (id,hid_code,first_name,last_name,full_name) values ('d0000000-0000-4000-8000-000000000001','HID-STUVWXYZ','S','S','S')`],
      ['23502', `insert into identity.patients (id,hid_code,first_name,last_name,full_name) values ('d0000000-0000-4000-8000-000000000001','HID-ABCDEFGH',null,'S','S')`],
      ['23503', `insert into identity.patients (id,account_id,hid_code,first_name,last_name,full_name) values ('d0000000-0000-4000-8000-000000000001','d0000000-0000-4000-8000-000000000002','HID-ABCDEFGH','S','S','S')`],
      ['23514', `insert into identity.patients (id,hid_code,first_name,last_name,full_name,status) values ('d0000000-0000-4000-8000-000000000001','HID-ABCDEFGH','S','S','S','invalid')`],
    ];
    for (const [code, sql] of denials) {
      await client.query('begin');
      await assert.rejects(client.query(sql), (error) => error.code === code);
      await client.query('rollback');
    }
  });
  evidence.checks.constraint_denials = ['unique HID', 'not null', 'foreign key', 'enum/check'];

  restore('hid_tamper', backupPath);
  const suspended = syntheticFixture();
  suspended.facilities[0].payload.active = false;
  suspended.memberships[0].payload.active = false;
  const suspendedPath = join(temporary, 'suspended-fixture.json');
  await writeFile(suspendedPath, JSON.stringify(suspended));
  migration('stage suspended facility', 'stage-legacy-identity.mjs', 'hid_tamper', { MIGRATION_FIXTURE_PATH: suspendedPath });
  migration('promote suspended facility', 'promote-legacy-identity.mjs', 'hid_tamper');
  migration('retry suspended facility', 'promote-legacy-identity.mjs', 'hid_tamper');
  await withClient('hid_tamper', async (client) => {
    const facility = (await client.query('select active,lifecycle_status from identity.facilities where id=$1', [ids.facility])).rows[0];
    assert.deepEqual(facility, { active: false, lifecycle_status: 'suspended' });
    const roles = (await client.query('select revoked_at,revoked_by,revocation_reason from auth.account_roles where membership_id=$1', [ids.membership])).rows;
    assert.ok(roles.length > 0);
    for (const role of roles) {
      assert.equal(role.revoked_at.toISOString(), '2026-01-01T00:00:00.000Z');
      assert.equal(role.revoked_by, ids.staffAccount);
      assert.equal(role.revocation_reason, 'Legacy revocation retained during governed administration migration');
    }
    await client.query("update identity.patients set full_name='Changed synthetic destination' where id=$1", [ids.patient]);
  });
  migration('reject same-key changed destination on retry', 'promote-legacy-identity.mjs', 'hid_tamper', {}, 'failure');
  await withClient('hid_tamper', async (client) => {
    assert.equal((await client.query('select status from migration.runs where id=$1', [runId])).rows[0].status, 'blocked');
    assert.equal((await client.query('select full_name from identity.patients where id=$1', [ids.patient])).rows[0].full_name,
      'Changed synthetic destination', 'Conflicting destination must never be overwritten');
  });
  evidence.checks.retry_conflict = { inactive_facility_suspended: true, exact_retry_passed: true,
    inactive_membership_roles_revoked_with_provenance: true,
    changed_destination_rejected: true, changed_destination_preserved: true };

  restore('hid_conflict', backupPath);
  const invalid = syntheticFixture();
  invalid.patients[0].payload.auth_user_id = 'd0000000-0000-4000-8000-000000000002';
  const invalidPath = join(temporary, 'orphan-fixture.json');
  await writeFile(invalidPath, JSON.stringify(invalid));
  migration('stage orphan fixture', 'stage-legacy-identity.mjs', 'hid_conflict', { MIGRATION_FIXTURE_PATH: invalidPath });
  migration('reject orphan and partial promotion', 'promote-legacy-identity.mjs', 'hid_conflict', {}, 'failure');
  await withClient('hid_conflict', async (client) => {
    assert.equal((await client.query('select status from migration.runs where id=$1', [runId])).rows[0].status, 'blocked');
    assert.equal((await client.query('select count(*)::integer as n from identity.patients where id=$1', [ids.patient])).rows[0].n, 0);
    assert.equal((await client.query('select count(*)::integer as n from auth.accounts where id=$1', [ids.account])).rows[0].n, 1,
      'Earlier committed batches remain present and require controlled recovery');
  });
  migration('reject blocked promotion retry', 'promote-legacy-identity.mjs', 'hid_conflict', {}, 'failure');
  evidence.checks.partial_failure = { orphan_rejected: true, run_blocked: true,
    earlier_batches_preserved: true, blocked_retry_rejected: true,
    recovery: 'restore pre-migration backup to a new isolated destination; reconcile writes before switching' };

  // `patient_assurance_states.state` belongs to the runtime assurance ladder and
  // legitimately advances after promotion, so reconciliation compares only the
  // migration-owned provenance (patient, account, source_system, source_reference).
  // These three cases pin both halves of that contract: an advanced state is
  // tolerated, a re-promotion of an advanced patient succeeds, and a missing
  // assurance row still fails closed.

  // A: advanced assurance state must reconcile cleanly, with no conflict.
  restore('hid_assurance_advanced', backupPath);
  migration('stage advanced-assurance fixture', 'stage-legacy-identity.mjs', 'hid_assurance_advanced');
  migration('promote advanced-assurance fixture', 'promote-legacy-identity.mjs', 'hid_assurance_advanced');
  await withClient('hid_assurance_advanced', async (client) => {
    const before = (await client.query(`select state from identity.patient_assurance_states
      where patient_id=$1`, [ids.patient])).rows[0];
    assert.equal(before.state, 'LEGACY_MIGRATED', 'Promotion must still create the LEGACY_MIGRATED starting state');
    await client.query(`update identity.patient_assurance_states
         set state='NIN_VERIFIED', verified_provider='qoreid', nin_verified_at=clock_timestamp()
       where patient_id=$1`, [ids.patient]);
  });
  migration('reconcile advanced assurance state', 'reconcile-legacy-identity.mjs', 'hid_assurance_advanced');
  const advancedReconcile = await withClient('hid_assurance_advanced', async (client) => {
    assert.equal((await client.query(`select status from migration.runs where id=$1`, [runId])).rows[0].status,
      'verified', 'Advanced assurance state must not block reconciliation');
    const conflicts = (await client.query('select count(*)::integer as n from migration.conflicts')).rows[0].n;
    assert.equal(conflicts, 0, 'Advanced assurance state must not record a conflict');
    const row = (await client.query(`select patient_id, account_id, source_system, source_reference, state
      from identity.patient_assurance_states where patient_id=$1`, [ids.patient])).rows[0];
    assert.equal(row.state, 'NIN_VERIFIED', 'Reconciliation must not rewrite an advanced lifecycle state');
    assert.equal(row.account_id, ids.account);
    assert.equal(row.source_system, 'legacy_identity');
    assert.equal(row.source_reference, ids.patient);
    return { status: 'verified', conflicts, state_after: row.state };
  });

  // B: re-promoting a patient whose assurance already advanced must not be read
  // as a target content mismatch, and must leave provenance correct.
  restore('hid_assurance_repromote', backupPath);
  migration('stage re-promotion fixture', 'stage-legacy-identity.mjs', 'hid_assurance_repromote');
  migration('promote re-promotion fixture', 'promote-legacy-identity.mjs', 'hid_assurance_repromote');
  await withClient('hid_assurance_repromote', async (client) => {
    await client.query(`update identity.patient_assurance_states
         set state='NIN_VERIFIED', verified_provider='qoreid', nin_verified_at=clock_timestamp()
       where patient_id=$1`, [ids.patient]);
  });
  migration('re-promote after assurance advanced', 'promote-legacy-identity.mjs', 'hid_assurance_repromote');
  const advancedRepromote = await withClient('hid_assurance_repromote', async (client) => {
    assert.equal((await client.query(`select status from migration.runs where id=$1`, [runId])).rows[0].status,
      'staged', 'A successful retry must not block the run');
    const row = (await client.query(`select account_id, source_system, source_reference, state
      from identity.patient_assurance_states where patient_id=$1`, [ids.patient])).rows[0];
    assert.equal(row.state, 'NIN_VERIFIED', 'Re-promotion must not reset an advanced lifecycle state');
    assert.equal(row.account_id, ids.account, 'Provenance must remain correct after re-promotion');
    assert.equal(row.source_system, 'legacy_identity');
    assert.equal(row.source_reference, ids.patient);
    return { retried: true, state_after: row.state, provenance_preserved: true };
  });

  // C: a missing assurance row is a real preservation failure and must still
  // block. This is what stops the provenance-only comparison becoming "ignore
  // the assurance row entirely".
  restore('hid_assurance_missing', backupPath);
  migration('stage missing-assurance fixture', 'stage-legacy-identity.mjs', 'hid_assurance_missing');
  migration('promote missing-assurance fixture', 'promote-legacy-identity.mjs', 'hid_assurance_missing');
  await withClient('hid_assurance_missing', async (client) => {
    await client.query('delete from identity.patient_assurance_states where patient_id=$1', [ids.patient]);
    assert.equal((await client.query(`select count(*)::integer as n from identity.patient_assurance_states
      where patient_id=$1`, [ids.patient])).rows[0].n, 0);
  });
  migration('reject reconciliation of missing assurance row', 'reconcile-legacy-identity.mjs',
    'hid_assurance_missing', {}, 'failure');
  const missingAssurance = await withClient('hid_assurance_missing', async (client) => {
    assert.equal((await client.query(`select status from migration.runs where id=$1`, [runId])).rows[0].status,
      'blocked', 'A missing assurance row must block reconciliation');
    const conflict = (await client.query(`select entity_type, source_pk, details from migration.conflicts
      where entity_type='patient_assurance_states'`)).rows[0];
    assert.ok(conflict, 'A missing assurance row must record a conflict');
    assert.equal(conflict.details.table, 'identity.patient_assurance_states');
    assert.equal(conflict.source_pk, ids.patient);
    return { blocked: true, conflict_entity_type: conflict.entity_type };
  });
  evidence.checks.assurance_reconciliation = { ...advancedReconcile, ...advancedRepromote, ...missingAssurance,
    invariant: 'migration-owned provenance only: patient_id, account_id, source_system, source_reference',
    lifecycle_state: 'runtime-owned; may advance from LEGACY_MIGRATED without blocking reconciliation' };

  // Independent disposable database: do not alter the established baseline,
  // snapshot counts, restore comparisons, or NIN registration integration tests.
  // These public .invalid contacts cannot deliver mail and are never operator input.
  const deferredDatabase = 'hid_nin_deferred';
  const deferred = generateJourneyFixture({
    schema_version: 'hid.staging-journey-input/v1', environment: 'staging',
    controlled_test_recipients_confirmed: true,
    patient_email: 'patient@synthetic.invalid', staff_email: 'clinician@synthetic.invalid',
    expected_target: { aws_account_id: '659225405023', aws_region: 'eu-west-1',
      rds_instance_identifier: null, database_name: null },
  });
  const deferredIds = deferred.manifest.ids;
  const deferredFixturePath = join(temporary, 'nin-deferred-fixture.json');
  await writeFile(deferredFixturePath, deferred.fixtureBytes, { mode: 0o600 });
  await writeFile(join(evidenceDirectory, 'nin-deferred-fixture-manifest.json'),
    JSON.stringify(deferred.manifest, null, 2) + '\n', { mode: 0o600 });
  await artifact('nin-deferred-fixture-manifest.json');
  const deferredEnvironment = {
    MIGRATION_FIXTURE_PATH: deferredFixturePath,
    MIGRATION_RUN_ID: deferred.manifest.migration.run_id,
    MIGRATION_SNAPSHOT_ID: deferred.manifest.migration.snapshot_id,
    MIGRATION_FACILITY_TIMEZONES_JSON: JSON.stringify(deferred.manifest.migration.facility_timezones),
  };
  command('create isolated NIN-deferred fixture database', join(pgBindir, 'createdb'), [deferredDatabase]);
  migration('apply NIN-deferred fixture schema', 'apply-migrations.mjs', deferredDatabase);
  migration('bootstrap NIN-deferred fixture roles', 'bootstrap-database-roles.mjs', deferredDatabase);
  migration('stage NIN-deferred fixture', 'stage-legacy-identity.mjs', deferredDatabase, deferredEnvironment);
  migration('promote NIN-deferred fixture', 'promote-legacy-identity.mjs', deferredDatabase, deferredEnvironment);
  migration('reconcile NIN-deferred fixture', 'reconcile-legacy-identity.mjs', deferredDatabase, deferredEnvironment);
  evidence.checks.nin_deferred_fixture = await withClient(deferredDatabase, async client => {
    // 0105's scanner and 0106's OCR worker workload accounts are not part of the fixture.
    const accounts = (await client.query(`select id, status, password_hash, password_algorithm,
      email_verified_at from auth.accounts where id not in ('d0c5ca40-0105-4000-8000-000000000001',
      '0c4e0106-0106-4000-8000-000000000001') order by id`)).rows;
    assert.equal(accounts.length, 2);
    assert.deepEqual(accounts.map(row => row.id), [deferredIds.account, deferredIds.staffAccount].sort());
    for (const account of accounts) {
      assert.equal(account.status, 'pending_reset');
      assert.equal(account.password_hash, null);
      assert.equal(account.password_algorithm, null);
      assert.equal(account.email_verified_at, null);
    }
    const patients = (await client.query(`select id, account_id, hid_code, nin_last4, nin_hash,
      nin_ciphertext from identity.patients`)).rows;
    assert.deepEqual(patients, [{ id: deferredIds.patient, account_id: deferredIds.account,
      hid_code: deferred.manifest.hid, nin_last4: null, nin_hash: null, nin_ciphertext: null }]);
    assert.notEqual(patients[0].id, patients[0].account_id);
    for (const table of ['identity.patient_identifiers', 'identity.registration_cases',
      'identity.access_requests', 'identity.consent_grants', 'auth.sessions', 'ehr.clinical_notes']) {
      assert.equal((await client.query(`select count(*)::integer as n from ${table}`)).rows[0].n, 0, `${table} must remain empty`);
    }
    const roles = (await client.query(`select account_id, role_code, scope_type, facility_id,
      membership_id, revoked_at from auth.account_roles where account_id not in ('d0c5ca40-0105-4000-8000-000000000001',
      '0c4e0106-0106-4000-8000-000000000001')`)).rows;
    assert.deepEqual(roles, [{ account_id: deferredIds.staffAccount, role_code: 'doctor',
      scope_type: 'facility', facility_id: deferredIds.facility,
      membership_id: deferredIds.membership, revoked_at: null }]);
    const memberships = (await client.query(`select id, staff_id, account_id, organization_id,
      facility_id, membership_role, app_role, active, migration_hold_reason
      from identity.staff_facility_memberships`)).rows;
    assert.deepEqual(memberships, [{ id: deferredIds.membership, staff_id: deferredIds.staff,
      account_id: deferredIds.staffAccount, organization_id: deferredIds.organization,
      facility_id: deferredIds.facility, membership_role: 'doctor', app_role: 'doctor',
      active: true, migration_hold_reason: null }]);
    assert.equal((await client.query('select count(*)::integer as n from identity.staff where account_id=$1', [deferredIds.account])).rows[0].n, 0);
    assert.equal((await client.query('select status from migration.runs where id=$1',
      [deferred.manifest.migration.run_id])).rows[0].status, 'verified');
    assert.equal((await client.query('select count(*)::integer as n from migration.conflicts')).rows[0].n, 0);
    await client.query('begin');
    try {
      await client.query('set local role hid_identity_api_runtime');
      assert.equal((await client.query('select * from identity.current_patient_account($1)',
        [deferredIds.account])).rowCount, 0, 'Pending recovery must not become patient login authority');
    } finally { await client.query('rollback'); }
    return { scope: 'owned-disposable-unix-socket-only', database: deferredDatabase,
      fixture_sha256: deferred.manifest.fixture_sha256, generated_ids: deferredIds,
      promoted_and_reconciled: true, account_patient_link_preserved: true,
      passwords_absent: true, accounts_pending_reset: true, contacts_unverified: true,
      nin_fields_and_identifiers_absent: true, patient_workforce_authority_absent: true,
      clinician_exact_facility_doctor_role: true, clinical_grants_and_sessions_absent: true,
      pending_patient_runtime_access_denied: true, live_staging_import: false };
  });
  assert.equal(liveFailures.length, 0,
    `Today's live images failed a runtime verifier on the schema left mid-release:\n${liveFailures.join('\n')}`);
  evidence.status = 'passed';
} catch (error) {
  evidence.failure = error instanceof Error ? error.message : String(error);
  if (started) {
    try { evidence.synthetic_conflicts = await withClient(database, async client =>
      (await client.query('select entity_type, conflict_type, details from migration.conflicts')).rows); }
    catch { /* Failure may precede schema creation. */ }
  }
  process.exitCode = 1;
} finally {
  if (started) {
    try { command('stop disposable cluster', join(pgBindir, 'pg_ctl'), ['-D', data, '-m', 'fast', '-w', 'stop']); }
    catch (error) { evidence.cleanup_failure = error.message; evidence.status = 'failed'; process.exitCode = 1; }
  }
  if (!evidence.cleanup_failure) {
    await rm(temporary, { recursive: true, force: true });
    evidence.temporary_cluster_removed = true;
  }
  evidence.completed_at = new Date().toISOString();
  await writeFile(join(evidenceDirectory, 'commands.json'), JSON.stringify(logs, null, 2) + '\n', { mode: 0o600 });
  await artifact('commands.json');
  await writeFile(join(evidenceDirectory, 'evidence.json'), JSON.stringify(evidence, null, 2) + '\n', { mode: 0o600 });
  process.stdout.write(JSON.stringify({ status: evidence.status, scope: evidence.scope,
    evidence: join(evidenceDirectory, 'evidence.json'),
    evidence_sha256: sha256(await readFile(join(evidenceDirectory, 'evidence.json'))),
    ...(evidence.failure ? { failure: evidence.failure } : {}), staging_accepted: false }) + '\n');
}

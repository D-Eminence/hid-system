import assert from 'node:assert/strict';
import { readdir, readFile } from 'node:fs/promises';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import {
  DRY_RUN_ATTEMPTS, DRY_RUN_PAUSE_MS, DRY_RUN_WINDOW_MS, dryRunAttemptOptions, isBusyRefusal, MigrationFileError,
  withDryRunAttempts,
} from './dry-run-attempts.mjs';

const scripts = path.dirname(fileURLToPath(import.meta.url));
const tail = 'run the release again at a quieter time';
const databaseError = (code, message) => Object.assign(new Error(message), { code });
const busy = (version = '0131_own_facility_patient_access.sql') => new MigrationFileError(version, databaseError('55P03',
  `${version.slice(0, 4)}: identity.consent_grants or ehr.encounters is busy, and this transaction already holds an `
  + `earlier migration's locks, so it does not wait; nothing applied; ${tail}`));

function clock(stepMs = 0) {
  let time = 1_000_000;
  return { now: () => time, advance: (ms) => { time += ms; }, step: () => { time += stepMs; } };
}

test('a file\'s own busy refusals are retried, in each wording the files use', () => {
  assert.equal(isBusyRefusal(busy()), true);
  assert.equal(isBusyRefusal(new MigrationFileError('0133_own_facility_pharmacy_and_lab_work.sql', databaseError('55P03',
    `0133: a table 0133 locks (or auth.accounts' indexes) stayed busy for 5 seconds; nothing applied; ${tail}`))), true);
  // 0128 is first in Release A and has no one-attempt branch; its wording has no "nothing applied".
  assert.equal(isBusyRefusal(new MigrationFileError('0128_patient_access_pin_notice_and_named_requester.sql',
    databaseError('55P03', `0128: identity.outbox_events stayed busy for 5 seconds; ${tail}`))), true);
});

// Q132 A (0148, number provisional): the file's own busy refusals, read from the file itself, each with
// PostgreSQL's lock message where a post-check probe puts sqlerrm. Every 55P03 the file raises is read here, so a new
// one, or a reworded one, meets this test.
test('0148\'s own busy refusals, read from the file, are each retried', async () => {
  const directory = path.join(scripts, '..', 'database', 'migrations');
  const [file, ...others] = (await readdir(directory)).filter(name => /^\d{4}_prescription_changes_after_dispensing\.sql$/.test(name));
  assert.ok(file, 'the migration file of Q132 A');
  assert.deepEqual(others, []);
  const sql = await readFile(path.join(directory, file), 'utf8');
  const sqlerrm = 'could not obtain lock on relation "work_items"';
  const literal = "'(?:[^']|'')*'";
  const raises = [...sql.matchAll(new RegExp(`errcode = '55P03',\\s*message = ((?:${literal}|sqlerrm)(?:\\s*\\|\\|\\s*(?:${literal}|sqlerrm))*);`, 'g'))];
  assert.equal(raises.length, (sql.match(/'55P03'/g) ?? []).length, 'every 55P03 the file raises has a message read here');
  // Section 1 (the 5-second bound and the one-attempt branch) and the three post-check probes.
  assert.equal(raises.length, 5);
  const texts = raises.map(([, expression]) => expression.split(/\s*\|\|\s*/)
    .map(part => (part === 'sqlerrm' ? sqlerrm : part.slice(1, -1).replaceAll("''", "'"))).join(''));
  assert.equal(texts.filter(text => text.includes(sqlerrm)).length, 3, 'the three probes name the lock they met');
  for (const text of texts) {
    assert.ok(text.startsWith(`${file.slice(0, 4)}: `), text);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', text))), true, text);
    // The same words under another SQLSTATE are not a busy refusal.
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', text))), false, text);
  }
});

/** A migration file's own 55P03 refusals, as the server raises them: its quoted parts joined, '' read as '. */
async function busyRefusalsOf(file) {
  const sql = await readFile(path.join(scripts, '../database/migrations', file), 'utf8');
  return [...sql.matchAll(/errcode = '55P03',\s*message = ((?:'(?:[^']|'')*'\s*(?:\|\|\s*)?)+);/g)]
    .map(([, literals]) => [...literals.matchAll(/'((?:[^']|'')*)'/g)].map(([, part]) => part.replaceAll("''", "'")).join(''));
}

// Rahman, #320 finding 1; and his re-review's finding 2: the attempt also takes ACCESS SHARE on both of 0149's lists
// (the status's body check reads them), so both refusals name the three tables and are still retried.
test('0152\'s two busy refusals, read from the file, name the versions table and both lists, and are retried', async () => {
  const file = '0152_catalog_diagnoses.sql';
  const refusals = await busyRefusalsOf(file);
  const tables = 'ehr.catalog_versions (a catalogue search or load), ehr.catalog_medicines or ehr.catalog_lab_tests';
  assert.deepEqual(refusals, [
    `0152: ${tables} is busy and this transaction already holds an earlier migration's locks, so it does not wait; `
      + `nothing applied; ${tail}`,
    `0152: ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  for (const message of refusals) {
    assert.match(message, /ehr\.catalog_medicines/);
    assert.match(message, /ehr\.catalog_lab_tests/);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
  }
  // The lists are locked in the same NOWAIT attempt as the versions table, before the status is replaced.
  const sql = await readFile(path.join(scripts, '../database/migrations', file), 'utf8');
  const attempt = sql.indexOf('lock table ehr.catalog_versions in access exclusive mode nowait;');
  const lists = sql.indexOf('lock table ehr.catalog_medicines, ehr.catalog_lab_tests in access share mode nowait;');
  const handler = sql.indexOf('exception when lock_not_available then', attempt);
  assert.ok(attempt > 0 && lists > attempt && lists < handler, 'the lists are locked inside the attempt');
  assert.ok(lists < sql.indexOf('create or replace function ehr.catalog_status()'), 'before the status is replaced');
});

// 0165 (ORD-7 facility items): the role tables, facilities and memberships in one NOWAIT attempt, taken first, so
// the new table's foreign keys never wait there; both refusals are retried.
test('0165\'s two busy refusals, read from the file, are retried, and its locks come first', async () => {
  const file = '0165_catalog_facility_items.sql';
  const refusals = await busyRefusalsOf(file);
  const tables = 'auth.role_permissions, identity.facilities, identity.staff_facility_memberships, auth.permissions, '
    + 'audit.events or a table 0165\'s rows check (the roles, accounts, organizations and patients)';
  assert.deepEqual(refusals, [
    `0165: ${tables} is busy, and this transaction already holds an earlier migration's locks, so it does not wait; `
      + `nothing applied; ${tail}`,
    `0165: ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  for (const message of refusals) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    assert.equal(isBusyRefusal(new MigrationFileError('0153_clinician_recent_diagnoses.sql', databaseError('55P03', message))), false);
  }
  const sql = await readFile(path.join(scripts, '../database/migrations', file), 'utf8');
  const attempt = sql.indexOf('lock table auth.role_permissions, identity.facilities, identity.staff_facility_memberships\n'
    + '        in share row exclusive mode nowait;');
  const handler = sql.indexOf('exception when lock_not_available then', attempt);
  assert.ok(attempt > 0 && attempt < handler, 'the three tables are locked in the attempt');
  assert.ok(handler < sql.indexOf('create table ehr.catalog_facility_items'), 'before the table and its keys');
  assert.ok(handler < sql.indexOf('create or replace function ehr.catalog_status()'), 'before the status is replaced');
  // No body opens a table when it is made (the header names them; the code does not use them).
  const code = sql.split('\n').filter((line) => !line.trimStart().startsWith('--')).join('\n');
  assert.doesNotMatch(code, /%rowtype|%type/i);
});

// 0166 (lab tests and diagnoses by name only): one NOWAIT statement on the six tables, taken before any of them is
// altered; both refusals are retried. Its size bound (55000) is not a busy refusal, so a dry run stops on it. The
// bound: 5,000,000 rows (reltuples) for an analysed table, 2 GiB on disk for one never analysed (reltuples -1).
test('0166\'s two busy refusals, read from the file, name the six tables and are retried', async () => {
  const file = '0166_name_only_lab_tests_and_diagnoses.sql';
  const refusals = await busyRefusalsOf(file);
  const tables = 'ehr.lab_requests, ehr.diagnoses, ehr.order_routes, lab.work_items, lab.work_item_requested_tests or '
    + 'lab.order_route_result_reports';
  assert.deepEqual(refusals, [
    `0166: ${tables} is busy, and this transaction already holds an earlier migration's locks, so it does not wait; `
      + `nothing applied; ${tail}`,
    `0166: ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  for (const message of refusals) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', message))), false, message);
    assert.equal(isBusyRefusal(new MigrationFileError('0153_clinician_recent_diagnoses.sql',
      databaseError('55P03', message))), false);
  }
  const sizeBound = '0166: too large to validate here: ehr.diagnoses (reltuples -1, 2147491840 bytes); nothing applied';
  assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', sizeBound))), false);
  const sql = await readFile(path.join(scripts, '../database/migrations', file), 'utf8');
  // The code without its comments (the header names what the code does).
  const code = sql.split('\n').filter((line) => !line.trimStart().startsWith('--')).join('\n');
  const attempt = code.indexOf('lock table ehr.lab_requests, ehr.diagnoses, ehr.order_routes, lab.work_items, '
    + 'lab.work_item_requested_tests,\n        lab.order_route_result_reports in access exclusive mode nowait;');
  const handler = code.indexOf('exception when lock_not_available then', attempt);
  assert.ok(attempt > 0 && attempt < handler, 'the six tables are locked in one statement in the attempt');
  assert.ok(handler < code.indexOf('pg_relation_size'), 'the size bound is read under the locks');
  assert.ok(handler < code.indexOf('alter table '), 'before any table is altered');
  // pg_get_constraintdef and pg_get_expr open the table they print for, and pg_get_triggerdef does for a trigger with
  // a WHEN clause: printed before the locks, behind DDL on one of the six they would wait for the runner's
  // lock_timeout and fail with the server's message, which the dry run does not retry (Rahman's 7231134551, item 7,
  // as 0169's test). So section 0 prints nothing; the CHECKs are printed in section 1b, under the locks, before any
  // table is altered.
  for (const printer of ['pg_get_constraintdef(', 'pg_get_triggerdef(', 'pg_get_expr(']) {
    const first = code.indexOf(printer);
    assert.ok(first === -1 || handler < first, `${printer.slice(0, -1)} only after the locks`);
  }
  assert.ok(handler < code.indexOf('pg_get_constraintdef(')
    && code.indexOf('pg_get_constraintdef(') < code.indexOf('alter table '), 'the CHECKs printed in section 1b');
  // The size bound: rows for an analysed table, bytes on disk (a whole number of 8 KiB pages) for one never analysed.
  const bound = code.match(
    /relation\.reltuples > (\d+)\s+or \(relation\.reltuples < 0 and pg_relation_size\(relation\.oid\) > (\d+)\)\)/);
  assert.ok(bound, 'the size bound reads reltuples, and pg_relation_size only when reltuples is -1');
  assert.deepEqual([Number(bound[1]), Number(bound[2])], [5_000_000, 2 * 1024 ** 3]);
  assert.equal(Number(bound[2]) % 8192, 0);
  assert.ok(code.indexOf('pg_relation_size') < code.indexOf('alter table '), 'the bound is read before any change');
  // The hold's 1 s rule (Rahman's 7230409912, item 2): the six tables' pages together, each the larger of relpages
  // and the file's size now, above 170,000 refuse; a 55000, so the dry run does not retry it.
  const pages = code.match(
    /sum\(greatest\(relation\.relpages::bigint, pg_relation_size\(relation\.oid\) \/ 8192\)\)[\s\S]*?if total_pages > (\d+) then/);
  assert.ok(pages, 'section 2 adds the six tables\' pages: relpages, or the file\'s size now when larger');
  assert.equal(Number(pages[1]), 170_000);
  assert.ok(handler < code.indexOf('total_pages > ') && code.indexOf('total_pages > ') < code.indexOf('alter table '),
    'the page bound is read under the locks, before any change');
  const pageBound = '0166: too long to validate here: the six tables hold 170001 pages together, above 170000 (the '
    + 'hold\'s 1 s rule); nothing applied';
  assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', pageBound))), false);
  // One transaction only (Rahman's 7230409912 nit): section 0's mark, set for its transaction alone, is looked for in
  // section 1 before the lock and in section 9 before its counts are read; without it each refuses with a "0166: "
  // 55000, so plain psql -f stops before any change, and without ON_ERROR_STOP section 9 says why.
  const outside = [...code.matchAll(/if coalesce\(current_setting\('hid\.m0166_writes', true\), ''\) = '' then\s+raise exception using errcode = '55000',\s+message = '0166: /g)]
    .map((found) => found.index);
  assert.equal(outside.length, 2, 'sections 1 and 9 each refuse outside one transaction');
  assert.ok(code.indexOf("perform set_config('hid.m0166_writes'") < outside[0] && outside[0] < attempt,
    'section 1 refuses before the lock');
  assert.ok(attempt < outside[1] && outside[1] < code.indexOf("current_setting('hid.m0166_writes', true)::jsonb"),
    'section 9 refuses before it reads the counts');
  // No body opens a table when it is made, and the file writes no row.
  assert.doesNotMatch(code, /%rowtype|%type/i);
  assert.doesNotMatch(code, /\b(insert into|update [a-z_]+\.[a-z_]+ set|delete from|truncate)\b/i);
});

test('0166\'s undo step 0a, in its header, is the one its suite runs, word for word', async () => {
  // The undo is by hand, from the header's SQL; name-only-codes (case B8e) runs the ledger step as a function with the
  // same body, so the two cannot drift apart.
  const lines = (await readFile(path.join(scripts, '../database/migrations/0166_name_only_lab_tests_and_diagnoses.sql'),
    'utf8')).split('\n');
  const start = lines.indexOf('--   do $undo0166$');
  const end = lines.indexOf('--   $undo0166$;');
  assert.ok(start > 0 && end > start, 'the header gives step 0a as a DO block');
  const header = lines.slice(start + 1, end).map((line) => line.replace(/^-- {3}/, '')).join('\n');
  const suite = await readFile(path.join(scripts, '../database/tests/name-only-codes.integration.sql'), 'utf8');
  const body = /create function pg_temp\.undo_0166_step_0a\(\) returns void language plpgsql as \$undo0166\$\n([\s\S]*?)\n\$undo0166\$;/
    .exec(suite);
  assert.ok(body, 'the suite runs step 0a');
  assert.equal(body[1], header);
  // Each later file that builds on 0166 is found by how its name ends, never by its number: each number is given when
  // the file ships, after 0166 is applied and its bytes are fixed (the backend review of #404, S1). A number would miss
  // a renumbered file and refuse on another lane's file that took the booked number.
  assert.match(header, new RegExp(String.raw`and \(ledger\.version like '%\\_lab\\_request\\_groups\.sql'\n {10}`
    + String.raw`or ledger\.version like '%\\_lab\\_result\\_discussions\.sql'\n {10}`
    + String.raw`or ledger\.version like '%\\_order\\_sets\\_and\\_templates\.sql'\)\n`));
  assert.doesNotMatch(header, /left\(|'[0-9]{4}'/);
  // ORD-8's file name is fixed in its planned contract, as the name this step looks for.
  const contract = await readFile(path.join(scripts, '../../../docs/EHR_PLANNED_CONTRACT.md'), 'utf8');
  const ord8 = contract.slice(contract.indexOf('\n## ORD-8: '), contract.indexOf('\n## ', contract.indexOf('\n## ORD-8: ') + 1));
  assert.match(ord8, /must be named `<number>_order_sets_and_templates\.sql`/);
  // 0169 undone as its header gives it keeps its columns (Rahman's 7231133313): the step looks at its guard and the
  // validator, not at the columns.
  assert.match(header, /to_regprocedure\('ehr\.lab_request_group_fixed\(\)'\) is null/);
  assert.doesNotMatch(header, /request_group_id/);
});

test('0166\'s undo step a and its way out, in its header, are the ones its suite runs, word for word', async () => {
  // Case B8f adds step a's eleven NOT VALID CHECKs with the header's statements and drops them with the header's way
  // out, so the drop by name the header gives is the one proven to clear them (Rahman's 7230409912, item 5).
  const lines = (await readFile(path.join(scripts, '../database/migrations/0166_name_only_lab_tests_and_diagnoses.sql'),
    'utf8')).split('\n');
  const suite = await readFile(path.join(scripts, '../database/tests/name-only-codes.integration.sql'), 'utf8');
  const sqlOf = (from, to) => lines.slice(from, to).filter((line) => line.startsWith('--   ')).map((line) => line.slice(5));
  const stepA = lines.indexOf('-- Step a, before the main transaction. Each table\'s NOT NULL CHECKs, NOT');
  const validates = lines.indexOf('--   then eleven times, once for each CHECK just added, in the order added:', stepA);
  assert.ok(stepA > 0 && validates > stepA, 'the header gives step a');
  const statements = [];
  let current = [];
  for (const line of sqlOf(stepA, validates)) {
    if (line === 'begin;' || line === 'commit;' || line.startsWith('lock table ')) {
      if (current.length > 0) statements.push(current.join('\n'));
      current = [];
    } else {
      current.push(line);
    }
  }
  if (current.length > 0) statements.push(current.join('\n'));
  assert.equal(statements.length, 6, 'six ALTER TABLE statements add step a\'s CHECKs');
  const added = statements.join('\n').match(/add constraint \S+/g).map((found) => found.slice('add constraint '.length));
  assert.equal(added.length, 11);
  for (const statement of statements) assert.ok(suite.includes(statement), `the suite runs ${statement.split('\n')[0]}`);
  const wayOut = lines.indexOf('--   lock table ehr.lab_requests, ehr.diagnoses, ehr.order_routes, lab.work_items, '
    + 'lab.work_item_requested_tests,', validates);
  const wayOutEnd = lines.indexOf('--   alter table ehr.order_routes drop constraint if exists order_routes_kind_0086_ck;',
    wayOut);
  assert.ok(wayOut > validates && wayOutEnd > wayOut, 'the header gives the way out after step a');
  const drop = sqlOf(wayOut, wayOutEnd + 1).join('\n');
  assert.ok(suite.includes(drop), 'the suite runs the way out word for word');
  assert.deepEqual([...drop.matchAll(/drop constraint if exists (\S+?)[,;]/g)].map((found) => found[1]).sort(),
    [...added].sort(), 'the way out drops exactly step a\'s eleven, by name');
});

test('0166\'s undo, in its header: step 0b looks as the owner with FORCE lifted, step b sets NOT NULL first', async () => {
  // Step 0b (Rahman's 7230409912, item 4): Amazon RDS has no superuser or BYPASSRLS role, so the owner looks, each
  // table in a transaction of its own that is rolled back: row_security off (a look a policy would still filter fails,
  // 42501, instead of answering false), the table locked NOWAIT, FORCE lifted for that look. name-only-codes B8c and
  // B8d run this as the owner and show why each line is there.
  const lines = (await readFile(path.join(scripts, '../database/migrations/0166_name_only_lab_tests_and_diagnoses.sql'),
    'utf8')).split('\n');
  const stepB0 = lines.indexOf('--   select ledger.version from migration.schema_migrations ledger');
  assert.ok(stepB0 > 0, 'step 0b follows step 0a');
  assert.deepEqual(lines.slice(lines.indexOf('--   begin;', stepB0), lines.indexOf('--   rollback;', stepB0) + 1), [
    '--   begin;',
    '--   set local row_security = off;',
    '--   lock table ehr.lab_requests in access exclusive mode nowait;',
    '--   alter table ehr.lab_requests no force row level security;',
    '--   select exists (select 1 from ehr.lab_requests where test_code is null);',
    '--   rollback;',
  ]);
  // Step b (Rahman's nit): SET NOT NULL first, in statements of its own, each proven by step a's CHECK without a scan;
  // the CHECKs dropped after it (in one ALTER TABLE the DROP would run first and SET NOT NULL would scan).
  const stepB = lines.indexOf('-- Step b, the main transaction: the six tables in one NOWAIT statement, as');
  const stepBEnd = lines.indexOf('--   commit;', stepB);
  const statements = lines.slice(stepB, stepBEnd).filter((line) => line.startsWith('--   ')).map((line) => line.slice(5))
    .join('\n').split(/;\n/);
  const setNotNull = statements.flatMap((statement, index) => (/ set not null/.test(statement) ? [index] : []));
  const drops = statements.flatMap((statement, index) => (/ drop constraint /.test(statement) ? [index] : []));
  assert.equal(setNotNull.length, 5, 'five statements set the ten columns NOT NULL');
  assert.ok(drops.length > 0 && Math.max(...setNotNull) < Math.min(...drops), 'every SET NOT NULL before any DROP');
  assert.ok(statements.every((statement) => !(/ set not null/.test(statement) && / drop constraint /.test(statement))),
    'no statement both sets NOT NULL and drops a CHECK');
});

// 0169 (several tests in one lab request): ACCESS SHARE NOWAIT on ehr.order_routes (replacing the validator compiles
// its ehr.order_routes%rowtype), then ACCESS EXCLUSIVE NOWAIT on ehr.lab_requests and lab.work_items, in one attempt's
// subtransaction; both refusals name the three tables and are retried. The preconditions (55000) are not.
test('0169\'s two busy refusals, read from the file, name the three tables and are retried', async () => {
  const file = '0169_lab_request_groups.sql';
  const refusals = await busyRefusalsOf(file);
  const tables = 'ehr.lab_requests, lab.work_items or ehr.order_routes';
  assert.deepEqual(refusals, [
    `0169: ${tables} is busy, and this transaction already holds an earlier migration's locks, so it does not wait; `
      + `nothing applied; ${tail}`,
    `0169: ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  for (const message of refusals) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', message))), false, message);
    assert.equal(isBusyRefusal(new MigrationFileError('0166_name_only_lab_tests_and_diagnoses.sql',
      databaseError('55P03', message))), false);
  }
  for (const refusal of ['0169: already applied', '0169: not in the reviewed state',
    '0169: 0001-0153 and 0166 must be applied first']) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', refusal))), false, refusal);
  }
  const sql = await readFile(path.join(scripts, '../database/migrations', file), 'utf8');
  // The code without its comments (the header names what the code does).
  const code = sql.split('\n').filter((line) => !line.trimStart().startsWith('--')).join('\n');
  const routes = code.indexOf('lock table ehr.order_routes in access share mode nowait;');
  const strong = code.indexOf('lock table ehr.lab_requests, lab.work_items in access exclusive mode nowait;');
  const handler = code.indexOf('exception when lock_not_available then', strong);
  assert.ok(routes > 0 && routes < strong && strong < handler, 'the routes, then the two tables, in one attempt');
  assert.equal(code.split('lock table ').length - 1, 2, 'no other lock statement');
  // Nothing is changed, and no body that opens a table is compiled, before the locks.
  for (const change of ['alter table ', 'create function ', 'create or replace function ', 'create trigger ']) {
    assert.ok(handler < code.indexOf(change), `${change.trim()} after the locks`);
  }
  assert.ok(handler < code.search(/%rowtype/i), 'the validator\'s %rowtype is compiled under the locks');
  // pg_get_constraintdef and pg_get_expr open the table they print for, and pg_get_triggerdef does for a trigger
  // with a WHEN clause: printed before the locks, they would wait behind DDL on either table for the runner's
  // lock_timeout and fail with the server's message, which the dry run does not retry (the review of this branch,
  // 27 November 2026, as #344's test for 0154). So the preconditions print nothing; 0166's CHECKs are printed in
  // section 2b and the trigger in section 6, both under the locks.
  for (const printer of ['pg_get_constraintdef(', 'pg_get_triggerdef(', 'pg_get_expr(']) {
    const first = code.indexOf(printer);
    assert.ok(first === -1 || handler < first, `${printer.slice(0, -1)} only after the locks`);
  }
  assert.ok(handler < code.indexOf('pg_get_constraintdef(')
    && code.indexOf('pg_get_constraintdef(') < code.indexOf('alter table '), '0166\'s CHECKs printed in section 2b');
  // The file writes no row and runs no probe (no temporary table).
  assert.doesNotMatch(code, /\b(insert into|update [a-z_]+\.[a-z_]+ set|delete from|truncate)\b/i);
  assert.doesNotMatch(code, /\bcreate\s+(temporary|temp)\b/i);
});

test('0169\'s section 0 refuses every permission its sections need before the locks, CREATE on lab included', async () => {
  // Rahman's review of #350 (nit): section 5's CREATE OR REPLACE of lab.validate_work_item() needs CREATE on lab, as
  // section 4's CREATE FUNCTION needs it on ehr; checked only for USAGE, a missing CREATE on lab failed under the locks.
  // lab-request-groups A3m refuses it live.
  const sql = await readFile(path.join(scripts, '../database/migrations/0169_lab_request_groups.sql'), 'utf8');
  const code = sql.split('\n').filter((line) => !line.trimStart().startsWith('--')).join('\n');
  const locks = code.indexOf('lock table ehr.order_routes in access share mode nowait;');
  for (const [schema, privilege] of [['ehr', 'CREATE'], ['ehr', 'USAGE'], ['lab', 'CREATE'], ['lab', 'USAGE']]) {
    const check = code.indexOf(`not has_schema_privilege(owner_oid, '${schema}', '${privilege}')`);
    assert.ok(check > 0 && check < locks, `${privilege} on ${schema} checked before the locks`);
  }
  // The refusal names only what is wrong (his re-check, 7246725881, nit): no fallback that lists ownership already
  // right; the schemas it lacks CREATE or USAGE on.
  assert.doesNotMatch(code, /coalesce\(mismatch,/);
  assert.match(code, /'needs CREATE and USAGE on '/);
});

test('0169\'s undo, in its header: the two column comments are the ones both suites set, word for word', async () => {
  // Rahman's review of #350 (undo leftovers): after the undo this file's comments would describe a guard and a copy
  // that are gone, so the undo sets both. lab-request-groups (A4) and name-only-codes (pg_temp.undo_0169, before part A
  // and in B8e) run the header's statements.
  const lines = (await readFile(path.join(scripts, '../database/migrations/0169_lab_request_groups.sql'), 'utf8'))
    .split('\n');
  const comments = [];
  for (const [index, line] of lines.entries()) {
    if (/^-- {5}comment on column (ehr\.lab_requests|lab\.work_items)\.request_group_id is$/.test(line)) {
      comments.push([line.slice('--     '.length), lines[index + 1].replace(/^-- {7}/, '')]);
    }
  }
  assert.deepEqual(comments.map(([statement]) => statement.split(' ')[3]),
    ['ehr.lab_requests.request_group_id', 'lab.work_items.request_group_id'], 'the header gives both');
  for (const [statement, text] of comments) {
    assert.match(text, /^'0169 \(ORD-6\), undone: .*';$/);
    assert.doesNotMatch(text, /lab_requests_group_fixed|copied by lab\.validate_work_item\(\) for/);
    for (const suite of ['../test/database/lab-request-groups.integration.sql',
      '../database/tests/name-only-codes.integration.sql']) {
      const body = await readFile(path.join(scripts, suite), 'utf8');
      assert.ok(new RegExp(`${statement.replace(/[.()]/g, '\\$&')}\\n\\s+${text.replace(/[.()'?*+]/g, '\\$&')}`)
        .test(body), `${suite} sets ${statement.split(' ')[3]} as the header does`);
    }
  }
});

// 0180 ("Discussed with the patient", a port of #177's 0107; the clinical owner's note on #258, 7214807340): one NOWAIT
// attempt at the start, in 0148's form, and both refusals retried. The tables only read first (ACCESS SHARE, with the
// indexes probed under a 10 ms lock_timeout), then the tables written or referenced, and ACCESS EXCLUSIVE on
// lab.work_items last; every printer (pg_get_expr, pg_get_constraintdef, pg_get_triggerdef, pg_get_indexdef opens the
// table it prints for) after the attempt, and every table printed is locked in it.
test('0180\'s two busy refusals, read from the file, name its tables and are retried', async () => {
  const file = '0180_lab_result_discussions.sql';
  const refusals = await busyRefusalsOf(file);
  const tables = 'lab.work_items or a table 0180 locks (its Lab, EHR, identity, role and audit tables, or their indexes)';
  // Once 0179 is in, the release's declaration (it names both files) no longer fits: each refusal says what must be signed.
  const declaration = 'if 0179 is already applied, a new declaration naming 0180 and runtime-grants.sql must be signed '
    + 'before the release is run again';
  assert.deepEqual(refusals, [
    `0180: ${declaration}; ${tables} is busy, and this transaction already holds an earlier migration's locks, `
      + `so it does not wait; nothing applied; ${tail}`,
    `0180: ${declaration}; ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  for (const message of refusals) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', message))), false, message);
    assert.equal(isBusyRefusal(new MigrationFileError('0166_name_only_lab_tests_and_diagnoses.sql',
      databaseError('55P03', message))), false);
  }
  // Its other refusals are 55000 or 42501 and stop a dry run at once.
  const sql = await readFile(path.join(scripts, '../database/migrations', file), 'utf8');
  assert.equal((sql.match(/errcode = '55P03'/g) ?? []).length, 3, 'the two busy refusals and the undo\'s (in the header)');
  const pending = '0180: the permission lab.result.discuss is already there (a row of auth.permissions or '
    + 'auth.role_permissions); nothing applied';
  assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', pending))), false);
});

// The owner asks production the runbook's question before signing, so it must be the check 0180 makes under its locks
// (section 1b): the same roles, the same two permissions, and code for code the same lists.
test('the runbook\'s question about the doctor and clinician roles asks what 0180 checks', async () => {
  const sql = await readFile(path.join(scripts, '../database/migrations/0180_lab_result_discussions.sql'), 'utf8');
  const runbook = await readFile(path.join(scripts, '../../../docs/MIGRATION_RUNBOOK.md'), 'utf8');
  const question = /```sql\n(with wanted\(role_code, codes\) as [\s\S]*?) as in_the_way from problem;\n```/.exec(runbook)?.[1];
  assert.ok(question, 'the runbook has the question');
  const check = sql.slice(sql.indexOf('-- 1b. Under section 1\'s locks'), sql.indexOf('perform set_config(\'hid.m0180_roles_before\''));
  const lists = (text) => Object.fromEntries([...text.matchAll(/\('(doctor|clinician)',(?: '[0-9a-f]{32}',)?\s*array\[([^\]]*)\]\)/g)]
    .map(([, role, codes]) => [role, [...codes.matchAll(/'([^']+)'/g)].map(([, code]) => code)]));
  assert.deepEqual(Object.keys(lists(check)).sort(), ['clinician', 'doctor']);
  assert.deepEqual(lists(question), lists(check));
  const words = (text) => text.replace(/\s+/g, ' ');
  for (const part of ['role_row.active', "permission_row.code = 'lab.result.released.read' and permission_row.active",
    "exists (select 1 from auth.permissions permission_row where permission_row.code = 'lab.result.discuss') "
      + "or exists (select 1 from auth.role_permissions grant_row where grant_row.permission_code = 'lab.result.discuss')"])
    for (const [where, text] of [['0180', check], ['the runbook', question]]) assert.ok(words(text).includes(part), `${where}: ${part}`);
  // It reads only: one statement, a SELECT.
  assert.doesNotMatch(question.replace(/'[^']*'/g, "''"), /;|\b(insert|update|delete|lock|create|drop|alter|grant|revoke)\b/i);
});

test('0180 locks, NOWAIT, every table it opens before it opens one, and lab.work_items last', async () => {
  const sql = await readFile(path.join(scripts, '../database/migrations/0180_lab_result_discussions.sql'), 'utf8');
  // The code without its comments (the header gives the undo as SQL in comments).
  const code = sql.split('\n').filter((line) => !line.trimStart().startsWith('--')).join('\n');
  const attempt = code.slice(code.indexOf('do $locks$'), code.indexOf('$locks$;'));
  const handler = code.indexOf('exception when lock_not_available then');
  assert.ok(handler > 0 && code.indexOf('do $locks$') < handler && handler < code.indexOf('$locks$;'));
  const statements = [...attempt.matchAll(/lock table ([^;]+?) in (access share|row share|row exclusive|share row exclusive|access exclusive) mode nowait;/g)]
    .map(([, tables, mode]) => [mode, tables.split(',').map((name) => name.trim())]);
  assert.deepEqual(statements, [
    ['access share', ['lab.results', 'lab.test_executions', 'lab.work_item_requested_tests', 'lab.accessions',
      'lab.order_route_result_reports', 'ehr.encounters', 'ehr.lab_requests', 'ehr.order_routes']],
    ['row share', ['auth.roles', 'auth.accounts', 'identity.organizations']],
    ['row exclusive', ['auth.permissions', 'audit.events']],
    ['share row exclusive', ['auth.role_permissions', 'lab.result_releases', 'identity.facilities',
      'identity.staff_facility_memberships', 'identity.patients', 'identity.patient_merges']],
    ['access exclusive', ['lab.work_items']],
  ], 'the header\'s Locks paragraph, in that order, lab.work_items last');
  // Each table only read has its indexes probed (planning) under a 10 ms lock_timeout, inside the attempt, before the
  // tables written are locked.
  const probes = [...attempt.matchAll(/execute 'select 1 from ([a-z_]+\.[a-z_]+) where false';/g)].map((found) => found[1]);
  assert.deepEqual(probes, statements[0][1]);
  const short = attempt.indexOf("perform set_config('lock_timeout', '10ms', true);");
  const restored = attempt.indexOf("perform set_config('lock_timeout', runner_lock_timeout, true);");
  assert.ok(short > 0 && short < attempt.indexOf("execute 'select 1") && attempt.lastIndexOf("execute 'select 1") < restored
    && restored < attempt.indexOf('in row share mode'), 'the probes run under 10 ms, the runner\'s timeout restored after');
  // Nothing is made, and nothing printed, before the attempt; every table a printer prints for is locked in it.
  for (const made of ['create table ', 'create function lab.', 'insert into ', 'create policy ']) {
    assert.ok(code.indexOf(made) > handler, `${made.trim()} after the locks`);
  }
  for (const printer of ['pg_get_constraintdef(', 'pg_get_triggerdef(', 'pg_get_expr(', 'pg_get_indexdef(']) {
    const first = code.indexOf(printer);
    assert.ok(first === -1 || first > handler, `${printer.slice(0, -1)} only after the locks`);
  }
  const locked = new Set(statements.flatMap(([, tables]) => tables));
  const section1b = code.slice(code.indexOf('$locks$;'), code.indexOf('create table lab.result_discussion_events'));
  for (const table of ['ehr.order_routes', 'lab.work_item_requested_tests', 'lab.order_route_result_reports']) {
    assert.ok(section1b.includes(`'${table}'::regclass`) && locked.has(table), `section 1b prints for ${table}`);
  }
  // One transaction only: section 0's mark, set before the attempt, looked for in it and in the post-checks.
  const locks = code.indexOf('do $locks$');
  assert.ok(code.indexOf("perform set_config('hid.m0180_section0', 'checked', true);") < locks);
  const marks = [...code.matchAll(/coalesce\(current_setting\('hid\.m0180_section0', true\), ''\) = ''/g)]
    .map((found) => found.index);
  assert.equal(marks.length, 2);
  assert.ok(locks < marks[0] && marks[0] < handler);
  assert.ok(marks[1] > code.indexOf("create policy lab_work_items_patient_result_gate"));
  // Outside its transaction a setting reads '' in the same session: null before the cast, or 22P02 would come before the
  // post-checks' own message.
  assert.ok(code.includes("codes_before jsonb := nullif(current_setting('hid.m0180_codes_before', true), '')::jsonb;"));
  // The role rows as literal pairs (the role-matrix and product-gate specs read them), and a plain insert of the code.
  assert.match(code, /insert into auth\.role_permissions \(role_code, permission_code\) values\n\s+\('clinician', 'lab\.result\.discuss'\), \('doctor', 'lab\.result\.discuss'\);/);
  assert.match(code, /insert into auth\.permissions \(code, description\) values\n\s+\('lab\.result\.discuss', '[^']+'\);/);
  assert.doesNotMatch(code, /on conflict/i);
});

// The header's undo and removal take every lock they need first, NOWAIT and before any change, so no statement after
// the first waits (the clinical owner's calls on the hold). The removal's DROP TABLE drops the event table's foreign key triggers on
// every table it references (ACCESS EXCLUSIVE on each); the undo's rows' foreign key checks open the same tables at ROW
// SHARE; and every audit row's checks open auth.accounts and identity.organizations at ROW SHARE, even for a null key
// (0150's reason for the lock step's row share list).
test('0180\'s undo and removal lock first, NOWAIT, every table they change or their rows\' checks open', async () => {
  const sql = await readFile(path.join(scripts, '../database/migrations/0180_lab_result_discussions.sql'), 'utf8');
  const lines = sql.split('\n');
  const block = (tag) => lines.slice(lines.indexOf(`--   do $${tag}$`) + 1, lines.indexOf(`--   $${tag}$;`))
    .map((line) => line.replace(/^-- {3}/, '')).join('\n');
  const locksOf = (body) => [...body.matchAll(/lock table ([^;]+?) in (row share|row exclusive|share row exclusive|access exclusive) mode nowait;/g)]
    .map(([, tables, mode]) => [mode, tables.split(',').map((name) => name.trim())]);
  const undo = block('undo0180');
  const removal = block('remove0180');
  assert.deepEqual(locksOf(undo), [
    ['share row exclusive', ['lab.result_discussion_events', 'auth.role_permissions']],
    ['row exclusive', ['audit.events']],
    ['row share', ['lab.result_releases', 'identity.patients', 'identity.facilities',
      'identity.staff_facility_memberships', 'identity.patient_merges', 'identity.organizations', 'auth.accounts']],
  ]);
  assert.deepEqual(locksOf(removal), [
    ['access exclusive', ['lab.work_items', 'lab.result_discussion_events', 'lab.result_releases', 'identity.facilities',
      'identity.staff_facility_memberships', 'identity.patients', 'identity.patient_merges']],
    ['share row exclusive', ['auth.role_permissions', 'auth.permissions']],
    ['row share', ['auth.accounts', 'identity.organizations']],
    ['row exclusive', ['audit.events', 'migration.schema_migrations']],
  ]);
  for (const body of [undo, removal]) {
    // Between begin and the last lock statement, only lock statements.
    const first = body.indexOf('\nbegin\n') + '\nbegin\n'.length;
    const last = body.lastIndexOf(' mode nowait;') + ' mode nowait;'.length;
    assert.equal(body.slice(first, last).replace(/lock table [^;]+? mode nowait;/g, '').trim(), '');
  }
  // Every table the event table references, read from its CREATE TABLE, is locked by both blocks.
  const code = lines.filter((line) => !line.trimStart().startsWith('--')).join('\n');
  const start = code.indexOf('create table lab.result_discussion_events');
  const table = code.slice(start, code.indexOf('\n);', start));
  const referenced = [...new Set([...table.matchAll(/references ([a-z_]+\.[a-z_]+)\(/g)].map((found) => found[1]))].sort();
  assert.deepEqual(referenced, ['identity.facilities', 'identity.patient_merges', 'identity.patients',
    'identity.staff_facility_memberships', 'lab.result_releases']);
  for (const name of referenced) {
    assert.ok(locksOf(removal)[0][1].includes(name), `the removal holds ${name} at ACCESS EXCLUSIVE before its DROP TABLE`);
    assert.ok(locksOf(undo).flatMap(([, tables]) => tables).includes(name), `the undo locks ${name} before its rows`);
  }
});

// Who wrote an event row (the clinical owner's addendum 7311399070, taking the backend reviewer's should-fix in 7223557280): the runtime commands
// write staff rows only. In the file's code (its comments, where the header gives the undo, aside) the event table is
// written by exactly three inserts: the two commands', each naming actor_kind and writing 'staff' beside the session's
// three ids, and the one of the trigger function of a merge's undo, a withdrawal by the system naming no member (D-C).
// Beside it 'system' appears only in the table's actor CHECK and where the list reads a system row's words. The suite
// reads every function body in the database (lab-result-discussions A1m).
test('0180\'s commands write staff rows only; the undo of a merge alone writes system rows, withdrawals', async () => {
  const sql = await readFile(path.join(scripts, '../database/migrations/0180_lab_result_discussions.sql'), 'utf8');
  const code = sql.split('\n').filter((line) => !line.trimStart().startsWith('--')).join('\n');
  const writes = [...code.matchAll(/(insert\s+into|update|delete\s+from|merge\s+into|copy)\s+lab\.result_discussion_events\b/gi)];
  assert.equal(writes.length, 3, 'the record and withdraw commands\' inserts and the merge undo\'s only');
  const mergeUndo = code.slice(code.indexOf('create function lab.withdraw_marks_on_merge_undo()'),
    code.indexOf('comment on function lab.withdraw_marks_on_merge_undo()'));
  const commands = writes.filter((write) => !mergeUndo.includes(code.slice(write.index, code.indexOf(';', write.index))));
  assert.equal(commands.length, 2);
  assert.match(mergeUndo, /insert into lab\.result_discussion_events \(result_id, result_version, patient_id, merge_id, result_facility_id,\n\s+event_no, kind, reason_code, reason, actor_kind, idempotency_key, request_sha256, correlation_id\)\n\s+values \(mark\.result_id, mark\.result_version, mark\.patient_id, new\.id, mark\.result_facility_id, mark\.event_no \+ 1,\n\s+'withdrawn', 'other', 'Withdrawn by Health ID: [^']+', 'system',/);
  assert.doesNotMatch(mergeUndo, /actor_account_id|actor_membership_id|'staff'/);
  for (const write of commands) {
    const statement = code.slice(write.index, code.indexOf(';', write.index));
    const [, columns, values] = /\(([^)]*)\)\s+values \(([\s\S]*)\)\s+returning/.exec(statement) ?? [];
    assert.ok(columns && values, statement);
    const names = columns.split(',').map((name) => name.trim());
    // Each column paired with its value (commas inside parentheses are not separators), so a reordered column list
    // fails here and not only at the composite key or the md5 pins (the backend review of #404, nit).
    const parts = [];
    let depth = 0, part = '';
    for (const character of values) {
      if (character === ',' && depth === 0) { parts.push(part.trim()); part = ''; continue; }
      if (character === '(') depth += 1;
      if (character === ')') depth -= 1;
      part += character;
    }
    parts.push(part.trim());
    assert.equal(parts.length, names.length, statement);
    const paired = Object.fromEntries(names.map((name, index) => [name, parts[index]]));
    assert.deepEqual([paired.actor_kind, paired.actor_account_id, paired.actor_membership_id, paired.actor_facility_id],
      ["'staff'", 'v_account', 'v_membership', 'v_facility'], statement);
    // The result's own record and, when that record is merged, its live link: never the patient id asked with.
    assert.deepEqual([paired.patient_id, paired.merge_id], ['v_target.record_patient_id', 'v_target.merge_id'], statement);
    assert.equal(paired.idempotency_key, 'p_idempotency_key', statement);
    assert.doesNotMatch(statement, /'system'/);
  }
  const rest = code.replace(mergeUndo, '');
  assert.deepEqual([...rest.matchAll(/'system'/g)].map((found) => rest.slice(rest.lastIndexOf('\n', found.index) + 1,
    rest.indexOf('\n', found.index)).trim()).filter((line) => !line.startsWith("insert into audit.events")
      && !/^values \(correlation, 'system'|^\(correlation, 'system'|^select correlation, 'system'/.test(line)),
  ["or (actor_kind = 'system' and actor_account_id is null and actor_membership_id is null",
    "case when latest.actor_kind = 'system' then latest.reason end, latest.reason_code, page.release_id,"],
  'outside the audit rows\' actor_type, \'system\' is only in the actor CHECK and the list\'s read of a system row');
  assert.match(code, /actor_kind text not null default 'staff',\n\s+actor_account_id uuid,\n\s+actor_membership_id uuid,\n\s+actor_facility_id uuid,/);
});

test('0180\'s lock step is the one its suite runs in a session that holds nothing (A5c), word for word', async () => {
  // The suite's transaction always holds strong locks, so the 5-second path runs the lock step's DO block as a function
  // in a fresh session (the backend review of #404, minor); the two cannot drift apart.
  const sql = await readFile(path.join(scripts, '../database/migrations/0180_lab_result_discussions.sql'), 'utf8');
  const suite = await readFile(path.join(scripts, '../database/tests/lab-result-discussions.integration.sql'), 'utf8');
  const block = /\ndo \$locks\$\n([\s\S]*?)\n\$locks\$;\n/.exec(sql);
  assert.ok(block, '0180 has its lock step');
  const copy = /create function pg_temp\.lock_step_0180\(\) returns void language plpgsql as \$locks\$\n([\s\S]*?)\n\$locks\$;/
    .exec(suite);
  assert.ok(copy, 'the suite runs the lock step');
  assert.equal(copy[1], block[1]);
  // 50 attempts, 100 ms apart: about 5 seconds, as the refusal says.
  assert.match(block[1], /if attempt >= 50 then/);
  assert.match(block[1], /perform pg_sleep\(0\.1\);/);
});

test('0180\'s undo and its removal before 0166\'s undo, in its header, are the ones its suite runs, word for word', async () => {
  const lines = (await readFile(path.join(scripts, '../database/migrations/0180_lab_result_discussions.sql'), 'utf8'))
    .split('\n');
  const suite = await readFile(path.join(scripts, '../database/tests/lab-result-discussions.integration.sql'), 'utf8');
  for (const [tag, name] of [['undo0180', 'undo_0180'], ['remove0180', 'remove_0180']]) {
    const start = lines.indexOf(`--   do $${tag}$`);
    const end = lines.indexOf(`--   $${tag}$;`);
    assert.ok(start > 0 && end > start, `the header gives ${tag} as a DO block`);
    const header = lines.slice(start + 1, end).map((line) => line.replace(/^-- {3}/, '')).join('\n');
    const body = new RegExp(`create function pg_temp\\.${name}\\(\\) returns void language plpgsql as \\$${tag}\\$\\n([\\s\\S]*?)\\n\\$${tag}\\$;`)
      .exec(suite);
    assert.ok(body, `the suite runs ${tag}`);
    assert.equal(body[1], header);
    // The role rows leave in the one DELETE form the role-matrix and product-gate specs read.
    assert.match(header, /delete from auth\.role_permissions where \(role_code, permission_code\) in \(\('clinician', 'lab\.result\.discuss'\),\n\s+\('doctor', 'lab\.result\.discuss'\)\);/);
  }
  // The marks are withdrawn before the role rows go (the clinical owner's order), each version under its advisory
  // lock, taken without waiting.
  const undo = lines.slice(lines.indexOf('--   do $undo0180$'), lines.indexOf('--   $undo0180$;')).join('\n');
  assert.ok(undo.indexOf('pg_try_advisory_xact_lock') < undo.indexOf("'withdrawn', 'other'")
    && undo.indexOf("'withdrawn', 'other'") < undo.indexOf('delete from auth.role_permissions'));
  // Each withdrawal is a system row naming no member (the addendum 7311399070): actor_kind 'system', and none of the
  // three actor columns written, never the mark's own ids.
  const insert = undo.slice(undo.indexOf('insert into lab.result_discussion_events'), undo.indexOf('returning id into withdrawal'));
  assert.match(insert, /event_no, kind, reason_code, reason, actor_kind, idempotency_key, request_sha256,\n--\s+correlation_id\)/);
  assert.match(insert, /'withdrawn', 'other', undo_reason, 'system', 'undo-0180:'/);
  assert.doesNotMatch(insert, /actor_account_id|actor_membership_id|actor_facility_id/);
  // The removal refuses once any event is recorded, and takes 0180's ledger row out last.
  const removal = lines.slice(lines.indexOf('--   do $remove0180$'), lines.indexOf('--   $remove0180$;')).join('\n');
  // Each step present (indexOf gives -1 for a missing one, which would pass an order check alone), then in order.
  const guard = removal.indexOf('if exists (select 1 from lab.result_discussion_events)');
  const dropTable = removal.indexOf('drop table');
  const ledgerRow = removal.indexOf("delete from migration.schema_migrations where version = '0180_lab_result_discussions.sql';");
  assert.ok(guard > 0 && dropTable > 0 && ledgerRow > 0, 'the removal has its guard, its DROP TABLE and its ledger DELETE');
  assert.ok(guard < dropTable && dropTable < ledgerRow);
  // The suite's copy of 0166's step 0a is 0166's header's, word for word, and finds this file by how its name ends,
  // at any number (#346's a3d55351; the backend review of #404, S1).
  const lines0166 = (await readFile(path.join(scripts, '../database/migrations/0166_name_only_lab_tests_and_diagnoses.sql'),
    'utf8')).split('\n');
  const step0a = lines0166.slice(lines0166.indexOf('--   do $undo0166$') + 1, lines0166.indexOf('--   $undo0166$;'))
    .map((line) => line.replace(/^-- {3}/, '')).join('\n');
  const copy = /create function pg_temp\.undo_0166_step_0a\(\) returns void language plpgsql as \$undo0166\$\n([\s\S]*?)\n\$undo0166\$;/
    .exec(suite);
  assert.ok(copy, 'the suite runs 0166\'s step 0a');
  assert.equal(copy[1], step0a);
  assert.match(step0a, /or ledger\.version like '%\\_lab\\_result\\_discussions\.sql'\n/);
  assert.deepEqual((await readdir(path.join(scripts, '../database/migrations')))
    .filter((name) => name.endsWith('_lab_result_discussions.sql')), ['0180_lab_result_discussions.sql']);
  assert.doesNotMatch(step0a, /'0180'/);
});

// 0181 (billing gap 2A, the counter default; number provisional, so the file is found by its name's ending and the
// number read from it): ACCESS SHARE on the four tables the two replaced bodies open when they are made, in one NOWAIT
// attempt taken first; both refusals are retried, and no other 55P03 is raised.
test('0181\'s two busy refusals, read from the file, are retried, and its locks come first', async () => {
  const directory = path.join(scripts, '..', 'database', 'migrations');
  const [file, ...others] = (await readdir(directory)).filter(name => /^\d{4}_billing_counter_default\.sql$/.test(name));
  assert.ok(file, 'the migration file of billing gap 2A');
  assert.deepEqual(others, []);
  const number = file.slice(0, 4);
  const refusals = await busyRefusalsOf(file);
  const tables = 'commercial.payment_settings, commercial.facility_hmos, commercial.tills or commercial.bills (the tables '
    + 'the two replaced bodies open when they are made)';
  assert.deepEqual(refusals, [
    `${number}: ${tables} is busy, and this transaction already holds an earlier migration's locks, so it does not wait; `
      + `nothing applied; ${tail}`,
    `${number}: ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  const sql = await readFile(path.join(directory, file), 'utf8');
  assert.equal((sql.match(/'55P03'/g) ?? []).length, 2, 'no other 55P03 in the file');
  for (const message of refusals) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    assert.equal(isBusyRefusal(new MigrationFileError('0165_catalog_facility_items.sql', databaseError('55P03', message))), false);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', message))), false);
  }
  const code = sql.split('\n').filter((line) => !line.trimStart().startsWith('--')).join('\n');
  const attempt = code.indexOf('lock table commercial.payment_settings, commercial.facility_hmos, commercial.tills, '
    + 'commercial.bills\n        in access share mode nowait;');
  const handler = code.indexOf('exception when lock_not_available then', attempt);
  assert.ok(attempt > 0 && attempt < handler, 'the four tables are locked in the attempt');
  // Only those four, only ACCESS SHARE: no other LOCK TABLE in the file.
  assert.equal((code.match(/\block table\b/gi) ?? []).length, 1);
  assert.ok(handler < code.indexOf('create function commercial.default_where_paid'), 'before the new function');
  assert.ok(handler < code.indexOf('pg_get_functiondef'), 'before the two bodies are replaced');
  // The new function is plpgsql with no %ROWTYPE or %TYPE, so making it opens no table, and the file writes no row.
  assert.doesNotMatch(code, /%rowtype|%type/i);
  assert.doesNotMatch(code, /\b(insert\s+into|update\s+[a-z_]+\.[a-z_]+\s+set|delete\s+from)\b/i);
});

// 0181's undo is in its header as exact SQL; the suite runs it word for word (between its two markers), so the undo
// the owner would sign is the one that is tested.
test('0181\'s header undo is the one its suite runs', async () => {
  const directory = path.join(scripts, '..', 'database', 'migrations');
  const [file] = (await readdir(directory)).filter(name => /^\d{4}_billing_counter_default\.sql$/.test(name));
  const header = (await readFile(path.join(directory, file), 'utf8')).split('\n');
  const from = header.indexOf('--   begin;');
  const to = header.indexOf('--   commit;', from);
  assert.ok(from > 0 && to > from, 'the header has the undo between begin; and commit;');
  const undo = header.slice(from + 1, to).map((line) => line.replace(/^--   /, ''));
  assert.ok(undo.every((line, index) => header[from + 1 + index].startsWith('--   ')));
  const suite = (await readFile(path.join(scripts, '..', 'database', 'tests', 'billing-counter-default.integration.sql'),
    'utf8')).split('\n');
  const start = suite.indexOf('-- The header\'s undo, word for word (dry-run-attempts.test.mjs compares them):');
  const end = suite.indexOf('-- The end of the header\'s undo.', start);
  assert.ok(start > 0 && end > start, 'the suite marks the undo it runs');
  assert.deepEqual(suite.slice(start + 1, end), undo);
  assert.match(undo.join('\n'), /drop function commercial\.default_where_paid\(uuid\);/);
});

// 0182 (Billing 2b, number provisional): the role table, the audit table and every table its rows check or its count
// reads, in one NOWAIT attempt, taken first; both refusals are retried, and only under 0182's own number.
test('0182\'s two busy refusals, read from the file, are retried, and its locks come first', async () => {
  const file = '0182_lab_bill_create.sql';
  const refusals = await busyRefusalsOf(file);
  const tables = 'auth.role_permissions, audit.events or a table 0182 reads or its rows check (the roles, permissions, '
    + 'accounts, staff memberships, organizations, facilities, patients, account roles, staff records and the sealed demo '
    + 'and QA members)';
  assert.deepEqual(refusals, [
    `0182: ${tables} is busy, and this transaction already holds an earlier migration's locks, so it does not wait; `
      + `nothing applied; ${tail}`,
    `0182: ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  for (const message of refusals) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', message))), false, message);
    assert.equal(isBusyRefusal(new MigrationFileError('0165_catalog_facility_items.sql', databaseError('55P03', message))),
      false);
  }
  const sql = await readFile(path.join(scripts, '../database/migrations', file), 'utf8');
  const code = sql.split('\n').filter((line) => !line.trimStart().startsWith('--')).join('\n');
  const attempt = code.indexOf('lock table auth.role_permissions\n        in share row exclusive mode nowait;');
  const handler = code.indexOf('exception when lock_not_available then', attempt);
  for (const statement of ['lock table audit.events\n        in row exclusive mode nowait;',
    'lock table auth.roles, auth.permissions, auth.accounts, identity.staff_facility_memberships,\n'
      + '                 identity.organizations, identity.facilities, identity.patients\n        in row share mode nowait;',
    'lock table auth.account_roles, identity.sealed_demo_members, identity.sealed_qa_members, identity.staff\n'
      + '        in access share mode nowait;']) {
    const at = code.indexOf(statement);
    assert.ok(at > attempt && at < handler, `in the attempt: ${statement.split('\n')[0]}`);
  }
  assert.ok(attempt > 0 && attempt < handler, 'the role table is locked in the attempt');
  // Every statement after the attempt comes after it: the helper, the preconditions, the row and its audit row.
  assert.ok(handler < code.indexOf('create or replace function pg_temp.lab_bill_create_0182_differs()'));
  assert.ok(handler < code.indexOf('insert into auth.role_permissions'));
  assert.ok(handler < code.indexOf('insert into audit.events'));
  // No 55P03 other than the two, and no body that opens a table when it is made.
  assert.equal((sql.match(/'55P03'/g) ?? []).length, 2);
  assert.doesNotMatch(code, /%rowtype|%type/i);
  // Precondition d reads the policies' stored expressions, never prints them (pg_get_expr opens the table).
  assert.doesNotMatch(code, /pg_get_expr/);
});

// 0183 (billing 2c, the payer; number provisional, so the file is found by its name's ending and the number read
// from it): ACCESS EXCLUSIVE on commercial.bills, SHARE ROW EXCLUSIVE on the two tables its new keys reference and
// ACCESS SHARE on the five tables the two replaced bodies open when they are made, in one NOWAIT attempt taken first;
// both refusals are retried, and no other 55P03 is raised.
test('0183\'s two busy refusals, read from the file, are retried, and its locks come first', async () => {
  const directory = path.join(scripts, '..', 'database', 'migrations');
  const [file, ...others] = (await readdir(directory)).filter(name => /^\d{4}_billing_payer\.sql$/.test(name));
  assert.ok(file, 'the migration file of billing 2c, the payer');
  assert.deepEqual(others, []);
  const number = file.slice(0, 4);
  const refusals = await busyRefusalsOf(file);
  const tables = 'commercial.bills, a table its new keys reference (identity.facilities, commercial.facility_hmos) or a '
    + 'table the bill answer reads (bill lines, payments, HMO covers, patients, the waiting list)';
  assert.deepEqual(refusals, [
    `${number}: ${tables} is busy, and this transaction already holds an earlier migration's locks, so it does not `
      + `wait; nothing applied; ${tail}`,
    `${number}: ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  const sql = await readFile(path.join(directory, file), 'utf8');
  assert.equal((sql.match(/'55P03'/g) ?? []).length, 2, 'no other 55P03 in the file');
  for (const message of refusals) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    assert.equal(isBusyRefusal(new MigrationFileError('0165_catalog_facility_items.sql', databaseError('55P03', message))),
      false);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', message))), false);
  }
  const code = sql.split('\n').filter((line) => !line.trimStart().startsWith('--')).join('\n');
  const attempt = code.indexOf('lock table commercial.bills\n        in access exclusive mode nowait;');
  const handler = code.indexOf('exception when lock_not_available then', attempt);
  assert.ok(attempt > 0 && attempt < handler, 'commercial.bills is locked in the attempt');
  for (const statement of [
    'lock table identity.facilities, commercial.facility_hmos\n        in share row exclusive mode nowait;',
    'lock table commercial.bill_lines, commercial.payments, commercial.hmo_covers, identity.patients, ehr.visit_queue\n'
      + '        in access share mode nowait;']) {
    const at = code.indexOf(statement);
    assert.ok(at > attempt && at < handler, `in the attempt: ${statement.split('\n')[0]}`);
  }
  // Those three statements only: no other LOCK TABLE in the file.
  assert.equal((code.match(/\block table\b/gi) ?? []).length, 3);
  for (const later of ['alter table commercial.bills', 'create function commercial.bill_payer_put',
    'create function commercial.bill_payer_set', 'pg_get_functiondef']) {
    assert.ok(handler < code.indexOf(later), `after the locks: ${later}`);
  }
  // The one ALTER TABLE, on commercial.bills, with a constant default; the new functions declare no %ROWTYPE or
  // %TYPE (so making them opens no table); and the file writes no row.
  assert.equal((code.match(/\balter table\b/gi) ?? []).length, 1);
  assert.match(code, /add column payer_kind text not null default 'patient',/);
  assert.doesNotMatch(code, /%rowtype|%type/i);
  assert.doesNotMatch(code.replace(/\$create\$[\s\S]*?\$create\$/g, ''),
    /\b(insert\s+into|update\s+[a-z_]+\.[a-z_]+|delete\s+from)\b/i);
});

// 0183's undo is in its header as exact SQL; the suite runs it word for word (between its two markers), so the undo
// the owner would sign is the one that is tested. Its two fragments are the ones the file inserts, character for
// character.
test('0183\'s header undo is the one its suite runs, and takes out exactly what the file inserts', async () => {
  const directory = path.join(scripts, '..', 'database', 'migrations');
  const [file] = (await readdir(directory)).filter(name => /^\d{4}_billing_payer\.sql$/.test(name));
  const sql = await readFile(path.join(directory, file), 'utf8');
  const header = sql.split('\n');
  const from = header.indexOf('--   begin;');
  const to = header.indexOf('--   commit;', from);
  assert.ok(from > 0 && to > from, 'the header has the undo between begin; and commit;');
  assert.ok(header.slice(from + 1, to).every((line) => line.startsWith('--   ')));
  const undo = header.slice(from + 1, to).map((line) => line.replace(/^--   /, ''));
  const suite = (await readFile(path.join(scripts, '..', 'database', 'tests', 'billing-payer.integration.sql'), 'utf8'))
    .split('\n');
  const start = suite.indexOf('-- The header\'s undo, word for word (dry-run-attempts.test.mjs compares them):');
  const end = suite.indexOf('-- The end of the header\'s undo.', start);
  assert.ok(start > 0 && end > start, 'the suite marks the undo it runs');
  assert.deepEqual(suite.slice(start + 1, end), undo);
  const fragments = (text) => ['json_fragment', 'create_fragment'].map((name) => {
    const found = text.match(new RegExp(`${name} constant text := \\$fragment\\$([\\s\\S]*?)\\$fragment\\$;`));
    assert.ok(found, name);
    return found[1];
  });
  const body = header.slice(to + 1).join('\n');
  assert.deepEqual(fragments(undo.join('\n')), fragments(body));
  assert.match(undo.join('\n'), /alter table commercial\.bills drop column payer_kind, drop column payer_facility_id/);
  // 0182's suite runs 0182 as written on the state before it, which on a build with 0183 has 0183's two bodies put
  // back as 0159 made them (0182 pins bill_create there) and 0183's two functions dropped: with 0183's own fragments,
  // so a change to them here must be made there too (its md5 check would stop that suite otherwise).
  const before0182 = await readFile(path.join(scripts, '..', 'database', 'tests', 'lab-bill-create.integration.sql'),
    'utf8');
  const putBack = before0182.slice(before0182.indexOf('create function pg_temp.before_0182()'));
  assert.ok(putBack.length < before0182.length, 'the 0182 suite has its before_0182()');
  assert.deepEqual(fragments(putBack), fragments(body));
  assert.match(putBack, /drop function commercial\.bill_payer_set\(uuid, jsonb, bigint, text, text\);\n\s+drop function commercial\.bill_payer_put\(uuid, jsonb, uuid, boolean\);/);
});

// 0184 (billing 2c, the referred-test functions; number provisional, so the file is found by its name's ending and the
// number read from it): ACCESS SHARE on the ten tables the new and replaced bodies open when they are made, in one
// NOWAIT attempt taken first; both refusals are retried, and no other 55P03 is raised.
test('0184\'s two busy refusals, read from the file, are retried, and its locks come first', async () => {
  const directory = path.join(scripts, '..', 'database', 'migrations');
  const [file, ...others] = (await readdir(directory)).filter(name => /^\d{4}_billing_referred_tests\.sql$/.test(name));
  assert.ok(file, 'the migration file of billing 2c, the referred-test functions');
  assert.deepEqual(others, []);
  const number = file.slice(0, 4);
  const refusals = await busyRefusalsOf(file);
  const tables = 'a table the replaced bodies open when they are made (bills, bill lines, payments, HMO covers, HMOs, '
    + 'payment settings, patients, facilities, the waiting list, order routes)';
  assert.deepEqual(refusals, [
    `${number}: ${tables} is busy, and this transaction already holds an earlier migration's locks, so it does not `
      + `wait; nothing applied; ${tail}`,
    `${number}: ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  const sql = await readFile(path.join(directory, file), 'utf8');
  assert.equal((sql.match(/'55P03'/g) ?? []).length, 2, 'no other 55P03 in the file');
  for (const message of refusals) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    assert.equal(isBusyRefusal(new MigrationFileError('0165_catalog_facility_items.sql', databaseError('55P03', message))),
      false);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', message))), false);
  }
  const code = sql.split('\n').filter((line) => !line.trimStart().startsWith('--')).join('\n');
  const attempt = code.indexOf('lock table commercial.bills, commercial.bill_lines, commercial.payments, '
    + 'commercial.hmo_covers,\n        commercial.facility_hmos, commercial.payment_settings, identity.patients, '
    + 'identity.facilities, ehr.visit_queue,\n        ehr.order_routes\n        in access share mode nowait;');
  const handler = code.indexOf('exception when lock_not_available then', attempt);
  assert.ok(attempt > 0 && attempt < handler, 'the ten tables are locked in the attempt');
  // Those ten only, only ACCESS SHARE: no other LOCK TABLE in the file, and no table changed.
  assert.equal((code.match(/\block table\b/gi) ?? []).length, 1);
  assert.doesNotMatch(code, /\balter table\b/i);
  for (const later of ['create function commercial.bill_referral', 'create function commercial.work_item_bill_new',
    'pg_get_functiondef']) {
    assert.ok(handler < code.indexOf(later), `after the locks: ${later}`);
  }
  // The new functions declare no %ROWTYPE or %TYPE (so making them opens no table beyond the sql one's reads), and the
  // file writes no row outside the bodies it makes.
  assert.doesNotMatch(code, /%rowtype|%type/i);
  assert.doesNotMatch(code.replace(/\$create\$[\s\S]*?\$create\$/g, '').replace(/\$now\$[\s\S]*?\$now\$/g, ''),
    /\b(insert\s+into|update\s+[a-z_]+\.[a-z_]+|delete\s+from)\b/i);
});

// 0184's undo is in its header as exact SQL; the suite runs it word for word (between its two markers), so the undo
// the owner would sign is the one that is tested. Its edits are the file's step 3 edits, character for character, and
// so are those of the blocks that take 0184 out first in 0183's and 0182's suites.
test('0184\'s header undo is the one its suite runs, and reverses exactly the file\'s edits', async () => {
  const directory = path.join(scripts, '..', 'database', 'migrations');
  const [file] = (await readdir(directory)).filter(name => /^\d{4}_billing_referred_tests\.sql$/.test(name));
  const sql = await readFile(path.join(directory, file), 'utf8');
  const header = sql.split('\n');
  const from = header.indexOf('--   begin;');
  const to = header.indexOf('--   commit;', from);
  assert.ok(from > 0 && to > from, 'the header has the undo between begin; and commit;');
  assert.ok(header.slice(from + 1, to).every((line) => line.startsWith('--   ')));
  const undo = header.slice(from + 1, to).map((line) => line.replace(/^--   /, ''));
  const suite = (await readFile(path.join(scripts, '..', 'database', 'tests', 'billing-referred-tests.integration.sql'),
    'utf8')).split('\n');
  const start = suite.indexOf('-- The header\'s undo, word for word (dry-run-attempts.test.mjs compares them):');
  const end = suite.indexOf('-- The end of the header\'s undo.', start);
  assert.ok(start > 0 && end > start, 'the suite marks the undo it runs');
  assert.deepEqual(suite.slice(start + 1, end), undo);
  // The edits array, as written (from its declaration to its closing "]];").
  const editsOf = (text) => {
    const at = text.indexOf('edits constant text[][] := array[');
    assert.ok(at >= 0, 'an edits array');
    return text.slice(at, text.indexOf("']];", at) + 4);
  };
  const body = header.slice(to + 1).join('\n');
  const fileEdits = editsOf(body);
  assert.equal((fileEdits.match(/\$was\$/g) ?? []).length, 2 * 17, 'seventeen edits');
  assert.equal(editsOf(undo.join('\n')), fileEdits);
  assert.match(undo.join('\n'), /for edit in reverse array_length\(edits, 1\)\.\.1 loop/);
  assert.match(undo.join('\n'), /drop function commercial\.work_item_bill_new\(uuid, text, jsonb, jsonb, uuid, text, text\);\n\s+drop function commercial\.bill_referral\(uuid\);/);
  for (const other of ['billing-payer.integration.sql', 'lab-bill-create.integration.sql']) {
    const text = await readFile(path.join(scripts, '..', 'database', 'tests', other), 'utf8');
    assert.equal(editsOf(text), fileEdits, `${other} takes 0184 out with the file's own edits`);
  }
});

// 0185 (records patients add themselves): one NOWAIT attempt on the two chat search tables, identity.patients and
// audit.events, before anything is created or printed; both refusals name the four tables and are retried. The
// preconditions (55000) are not.
test('0185\'s two busy refusals, read from the file, name the four tables and are retried', async () => {
  const file = '0185_patient_entries.sql';
  const refusals = await busyRefusalsOf(file);
  const tables = 'ehr.patient_evidence_chunks, ehr.staff_evidence_chunks, identity.patients or audit.events';
  assert.deepEqual(refusals, [
    `0185: ${tables} is busy, and this transaction already holds an earlier migration's locks, so it does not wait; `
      + `nothing applied; ${tail}`,
    `0185: ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  for (const message of refusals) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', message))), false, message);
    assert.equal(isBusyRefusal(new MigrationFileError('0116_outreach_retention.sql',
      databaseError('55P03', message))), false);
  }
  for (const refusal of ['0185: already applied', '0185: 0001-0108 and 0175 must be applied first']) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', refusal))), false, refusal);
  }
  const sql = await readFile(path.join(scripts, '../database/migrations', file), 'utf8');
  // The code without its comments (the header names what the code does).
  const code = sql.split('\n').filter((line) => !line.trimStart().startsWith('--')).join('\n');
  const chunks = code.indexOf('lock table ehr.patient_evidence_chunks, ehr.staff_evidence_chunks in access exclusive '
    + 'mode nowait;');
  const patients = code.indexOf('lock table identity.patients in share row exclusive mode nowait;');
  const events = code.indexOf('lock table audit.events in access share mode nowait;');
  const handler = code.indexOf('exception when lock_not_available then', events);
  assert.ok(chunks > 0 && chunks < patients && patients < events && events < handler, 'the four tables in one attempt');
  assert.equal(code.split('lock table ').length - 1, 3, 'no other lock statement');
  // Nothing of the file exists, and nothing is changed or printed, before the locks (0169's test says why printing
  // waits too).
  for (const change of ['create table ', 'create function ehr.', 'create trigger ', 'alter table ',
    'pg_get_constraintdef(', 'pg_get_triggerdef(']) {
    assert.ok(handler < code.indexOf(change), `${change.trim()} after the locks`);
  }
});

// 0186 (card links): one NOWAIT attempt on auth.accounts and identity.patients, the eleven EHR record tables, audit.events
// and notification.inbox_items, before anything is created or printed; both refusals are retried, the preconditions
// (55000) are not. The file's own temporary table is not an earlier file's lock.
test('0186\'s two busy refusals, read from the file, name the tables and are retried', async () => {
  const file = '0186_card_links.sql';
  const refusals = await busyRefusalsOf(file);
  const tables = 'auth.accounts, identity.patients, audit.events, notification.inbox_items or an EHR record table';
  // Once 0185 is in, the release's declaration (it names 0185 to 0187) no longer fits: each refusal says what to sign.
  const declaration = 'if 0185 is already applied, a new declaration naming 0186, 0187 and runtime-grants.sql must be '
    + 'signed before the release is run again';
  assert.deepEqual(refusals, [
    `0186: ${declaration}; ${tables} is busy, and this transaction already holds an earlier migration's locks, `
      + `so it does not wait; nothing applied; ${tail}`,
    `0186: ${declaration}; ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  for (const message of refusals) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', message))), false, message);
    assert.equal(isBusyRefusal(new MigrationFileError('0118_outreach_screening.sql',
      databaseError('55P03', message))), false);
  }
  for (const refusal of ['0186: already applied', '0186: 0001-0145 and 0185 must be applied first']) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', refusal))), false, refusal);
  }
  const sql = await readFile(path.join(scripts, '../database/migrations', file), 'utf8');
  // The code without its comments (the header names what the code does).
  const code = sql.split('\n').filter((line) => !line.trimStart().startsWith('--')).join('\n');
  const accounts = code.indexOf('lock table auth.accounts, identity.patients in share row exclusive mode nowait;');
  const records = code.indexOf('lock table ehr.encounters, ehr.clinical_notes, ehr.clinical_note_revisions, ');
  const events = code.indexOf('lock table audit.events, notification.inbox_items in access share mode nowait;');
  const handler = code.indexOf('exception when lock_not_available then', events);
  assert.ok(accounts > 0 && accounts < records && records < events && events < handler, 'every table in one attempt');
  assert.equal(code.split('lock table ').length - 1, 3, 'no other lock statement');
  const locked = code.slice(records, code.indexOf(' in access exclusive mode nowait;', records)).match(/ehr\.[a-z_]+/g);
  const policies = [...code.matchAll(/create policy [a-z_]+_card_share_read on (ehr\.[a-z_]+)/g)].map((match) => match[1]);
  assert.equal(policies.length, 11);
  assert.deepEqual([...locked].sort(), [...policies].sort(), 'the tables locked are the tables that get a policy');
  assert.ok(code.includes("and namespace.nspname <> 'migration' and relation.relpersistence <> 't')"),
    'its own temporary table does not count as an earlier file\'s lock');
  // Nothing of the file exists, and nothing is changed or printed, before the locks (0169's test says why printing
  // waits too).
  for (const change of ['create table ', 'create function identity.', 'create function ehr.', 'create or replace function ',
    'create trigger ', 'create policy ', 'pg_get_constraintdef(', 'pg_get_triggerdef(', 'pg_get_expr(']) {
    assert.ok(handler < code.indexOf(change), `${change.trim()} after the locks`);
  }
});

// 0187 (photos and files on those records): one NOWAIT attempt on the two chat search tables, identity.patients,
// ehr.patient_entries and the four tables it reads or prints, before anything is created or printed; both refusals name
// the eight tables and are retried. The preconditions (55000) are not.
test('0187\'s two busy refusals, read from the file, name the eight tables and are retried', async () => {
  const file = '0187_patient_entry_documents.sql';
  const refusals = await busyRefusalsOf(file);
  const tables = 'ehr.patient_evidence_chunks, ehr.staff_evidence_chunks, identity.patients, ehr.patient_entries, '
    + 'audit.events, ehr.patient_attachment_extractions, auth.roles or auth.role_permissions';
  // Once 0186 is in, only 0187 is left of what the release's declaration names.
  const declaration = 'if 0186 is already applied, a new declaration naming 0187 and runtime-grants.sql must be signed '
    + 'before the release is run again';
  assert.deepEqual(refusals, [
    `0187: ${declaration}; ${tables} is busy, and this transaction already holds an earlier migration's locks, `
      + `so it does not wait; nothing applied; ${tail}`,
    `0187: ${declaration}; ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  for (const message of refusals) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', message))), false, message);
    assert.equal(isBusyRefusal(new MigrationFileError('0117_recorded_allergies.sql',
      databaseError('55P03', message))), false);
  }
  for (const refusal of ['0187: already applied', '0187: 0001-0108 and 0185 must be applied first']) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55000', refusal))), false, refusal);
  }
  const sql = await readFile(path.join(scripts, '../database/migrations', file), 'utf8');
  // The code without its comments (the header names what the code does).
  const code = sql.split('\n').filter((line) => !line.trimStart().startsWith('--')).join('\n');
  const chunks = code.indexOf('lock table ehr.patient_evidence_chunks, ehr.staff_evidence_chunks in access exclusive '
    + 'mode nowait;');
  const parents = code.indexOf('lock table identity.patients, ehr.patient_entries in share row exclusive mode nowait;');
  const read = code.indexOf('lock table audit.events, ehr.patient_attachment_extractions, auth.roles, '
    + 'auth.role_permissions\n        in access share mode nowait;');
  const handler = code.indexOf('exception when lock_not_available then', read);
  assert.ok(chunks > 0 && chunks < parents && parents < read && read < handler, 'the eight tables in one attempt');
  assert.equal(code.split('lock table ').length - 1, 3, 'no other lock statement');
  // Nothing of the file exists, and nothing is changed or printed, before the locks.
  for (const change of ['create table ', 'create function ehr.', 'create view ', 'create trigger ', 'alter table ',
    'pg_get_constraintdef(', 'pg_get_triggerdef(', 'pg_get_indexdef(', 'from auth.roles ']) {
    assert.ok(handler < code.indexOf(change), `${change.trim()} after the locks`);
  }
});

// Each of the three asks for the files whose objects it uses and for no other (coordinator, #258, 25 November 2026): 0185
// for 0175's consent check, 0186 and 0187 for 0185, and neither of those two for the other. Release 6 and billing go
// before them by number and by the signed declaration; the steps that repeat this against PostgreSQL are in
// docs/MIGRATION_RUNBOOK.md, "Before 0185 to 0187".
test('0185 to 0187 name no object of release 6, billing or one another that they do not use', async () => {
  const files = { 185: '0185_patient_entries.sql', 186: '0186_card_links.sql', 187: '0187_patient_entry_documents.sql' };
  const code = Object.fromEntries(await Promise.all(Object.entries(files).map(async ([number, file]) => [number,
    (await readFile(path.join(scripts, '../database/migrations', file), 'utf8')).split('\n')
      .filter((line) => !line.trimStart().startsWith('--')).join('\n')])));
  for (const [number, sql] of Object.entries(code)) {
    assert.doesNotMatch(sql, /\bcommercial\./, `0${number}: billing`);
    assert.doesNotMatch(sql, /\blab\.[a-z_]+(?:\(|\b(?!\.))/, `0${number}: the laboratory's tables and functions`);
  }
  assert.doesNotMatch(code[185], /card_share|patient_entry_document/, '0185: 0186 and 0187');
  assert.doesNotMatch(code[186], /patient_entry_document/, '0186: 0187');
  assert.doesNotMatch(code[187], /card_share/, '0187: 0186');
  // What each refuses without: its own words, then the marks behind them.
  const marker = (sql, message) => {
    const end = sql.indexOf(message);
    assert.ok(end > 0, message);
    return sql.slice(sql.lastIndexOf('\n  if ', end), end);
  };
  assert.match(marker(code[185], '0185: 0001-0108 and 0175 must be applied first'), /'identity\.patient_record_ids\(uuid\)'/);
  for (const [number, message] of [[186, '0186: 0001-0145 and 0185 must be applied first'],
    [187, '0187: 0001-0108 and 0185 must be applied first']]) {
    assert.match(marker(code[number], message), /'ehr\.patient_entries'/, `0${number} asks for 0185`);
    assert.match(marker(code[number], message), /patient_entries_read/, `0${number} asks for 0185's read rule`);
  }
});

test('anything else is not retried', () => {
  const file = '0131_own_facility_patient_access.sql';
  for (const error of [
    // The server's lock_timeout, not the file's own refusal.
    new MigrationFileError(file, databaseError('55P03', 'canceling statement due to lock timeout')),
    // Another file's wording inside this file's failure.
    new MigrationFileError(file, databaseError('55P03', `0130: identity.facilities stayed busy for 5 seconds; nothing applied; ${tail}`)),
    // The right words under another SQLSTATE.
    new MigrationFileError(file, databaseError('57014', `0131: x is busy, and this transaction already holds an earlier migration's locks, so it does not wait; nothing applied; ${tail}`)),
    // 0136's stop for real staff (owner Q113 A) is a decision, not a busy table.
    new MigrationFileError('0136_role_permission_changes.sql', databaseError('P0001', '0136 stopped, nothing was changed: real staff would be affected')),
    new MigrationFileError(file, databaseError('40P01', 'deadlock detected')),
    // Not a migration file's failure at all.
    Object.assign(new Error(`0131: x so it does not wait; nothing applied; ${tail}`), { code: '55P03' }),
  ]) {
    assert.equal(isBusyRefusal(error), false, error.message);
  }
});

test('busy on the first attempt and free on the second: the dry run passes, with one line for the refusal', async () => {
  const lines = [];
  const pauses = [];
  const time = clock();
  const answers = [busy(), 'ok'];
  let calls = 0;
  const result = await withDryRunAttempts(async (number) => {
    calls += 1;
    assert.equal(number, calls);
    // The first attempt runs for 1,840 ms, holding the earlier files' locks, before the refusal.
    if (number === 1) time.advance(1840);
    const answer = answers.shift();
    if (answer instanceof Error) throw answer;
    return answer;
  }, { log: (line) => lines.push(line), sleep: async (ms) => { pauses.push(ms); time.advance(ms); }, now: time.now, random: () => 0.5 });
  assert.equal(result, 'ok');
  assert.equal(calls, 2);
  assert.equal(pauses.length, 1);
  assert.ok(pauses[0] >= DRY_RUN_PAUSE_MS.min && pauses[0] <= DRY_RUN_PAUSE_MS.max);
  assert.deepEqual(lines, [`Dry run attempt 1 of ${DRY_RUN_ATTEMPTS}: 0131_own_facility_patient_access.sql was busy after `
    + `1840 ms; rolled back, trying again in ${pauses[0]} ms\n`]);
});

test('never free: it stops after the bound with the file\'s own refusal, unchanged', async () => {
  const lines = [];
  const time = clock();
  let calls = 0;
  const last = busy();
  const failure = await withDryRunAttempts(async () => {
    calls += 1;
    throw calls === DRY_RUN_ATTEMPTS ? last : busy();
  }, { log: (line) => lines.push(line), sleep: async (ms) => time.advance(ms), now: time.now, random: () => 0 })
    .catch((error) => error);
  assert.equal(failure, last);
  assert.equal(failure.message, `Migration 0131_own_facility_patient_access.sql: ${last.cause.message}`);
  assert.equal(calls, DRY_RUN_ATTEMPTS);
  assert.equal(lines.length, DRY_RUN_ATTEMPTS);
  assert.match(lines.at(-1), new RegExp(`^Dry run attempt ${DRY_RUN_ATTEMPTS} of ${DRY_RUN_ATTEMPTS}: 0131_own_facility_patient_access\\.sql was busy after 0 ms; no attempt left\\n$`));
});

test('never past the window: a slow attempt ends the retries before the attempt bound', async () => {
  const time = clock();
  let calls = 0;
  const failure = await withDryRunAttempts(async () => {
    calls += 1;
    time.advance(70_000);
    throw busy();
  }, { log: () => {}, sleep: async (ms) => time.advance(ms), now: time.now, random: () => 1 }).catch((error) => error);
  assert.ok(isBusyRefusal(failure));
  // 70 s per attempt plus a 6 s pause: the fourth attempt ends at 298 s, and a fifth could not start in time.
  assert.equal(calls, 4);
  assert.ok(time.now() - 1_000_000 < DRY_RUN_WINDOW_MS);
});

test('any other error stops at once, with no retry and no attempt line', async () => {
  const lines = [];
  let calls = 0;
  const error = new MigrationFileError('0136_role_permission_changes.sql',
    databaseError('P0001', '0136 stopped, nothing was changed: real staff would be affected'));
  const failure = await withDryRunAttempts(async () => { calls += 1; throw error; },
    { log: (line) => lines.push(line), sleep: async () => assert.fail('no pause') }).catch((value) => value);
  assert.equal(failure, error);
  assert.equal(calls, 1);
  assert.deepEqual(lines, []);
});

test('the pause is random within its bounds', async () => {
  for (const [random, expected] of [[0, DRY_RUN_PAUSE_MS.min], [0.999999, DRY_RUN_PAUSE_MS.max]]) {
    const pauses = [];
    const answers = [busy(), 'ok'];
    await withDryRunAttempts(async () => {
      const answer = answers.shift();
      if (answer instanceof Error) throw answer;
      return answer;
    }, { log: () => {}, sleep: async (ms) => pauses.push(ms), random: () => random });
    assert.deepEqual(pauses, [expected]);
  }
});

test('the test-only bounds are refused outside tests and checked', () => {
  assert.deepEqual(dryRunAttemptOptions({}), {});
  assert.throws(() => dryRunAttemptOptions({ NODE_ENV: 'production', HID_TEST_DRY_RUN_ATTEMPTS: '3' }), /test-only/);
  assert.deepEqual(dryRunAttemptOptions({ NODE_ENV: 'test', HID_TEST_DRY_RUN_ATTEMPTS: '3', HID_TEST_DRY_RUN_PAUSE_MS: '200' }),
    { attempts: 3, pauseMs: { min: 200, max: 200 } });
  for (const value of ['0', '21', 'x', '3.5']) {
    assert.throws(() => dryRunAttemptOptions({ NODE_ENV: 'test', HID_TEST_DRY_RUN_ATTEMPTS: value }), /1-20/);
  }
  assert.throws(() => dryRunAttemptOptions({ NODE_ENV: 'test', HID_TEST_DRY_RUN_PAUSE_MS: '7000' }), /0-6000/);
});

test('the runner retries only its dry run; --plan and the apply are as before', async () => {
  const runner = await readFile(path.join(scripts, 'apply-migrations.mjs'), 'utf8');
  assert.match(runner, /import \{ dryRunAttemptOptions, MigrationFileError, withDryRunAttempts \} from '\.\/dry-run-attempts\.mjs';/);
  assert.equal((runner.match(/withDryRunAttempts\(/g) ?? []).length, 1);
  const dryRunBlock = runner.slice(runner.indexOf('if (dryRun) {'), runner.indexOf("process.stdout.write('Dry run succeeded"));
  assert.match(dryRunBlock, /await withDryRunAttempts\(async \(attempt\) => \{/);
  assert.match(dryRunBlock, /throw new MigrationFileError\(migration\.version, error\);/);
  // The apply: one transaction per file, no retry.
  const applyBlock = runner.slice(runner.indexOf("process.stdout.write('Dry run succeeded"));
  assert.doesNotMatch(applyBlock, /withDryRunAttempts|MigrationFileError/);
  assert.match(applyBlock, /await client\.query\('begin'\);\n\s+await client\.query\("set local lock_timeout = '5s'"\);/);
});

test('0154\'s two busy refusals, read from the file, are ones the dry run retries', async () => {
  const file = '0154_prescription_refills.sql';
  const sql = await readFile(path.join(scripts, '../database/migrations', file), 'utf8');
  // Each 55P03 the file raises: the SQL string literals joined by || after "message =".
  const messages = [];
  for (const raised of sql.split("errcode = '55P03',").slice(1)) {
    const literals = /^\s*message\s*=\s*((?:'(?:[^']|'')*'\s*(?:\|\|\s*)?)+)/.exec(raised);
    assert.ok(literals, `a 55P03 in ${file} has no literal message`);
    messages.push([...literals[1].matchAll(/'((?:[^']|'')*)'/g)].map((part) => part[1].replaceAll("''", "'")).join(''));
  }
  const tables = 'pharmacy.dispensings, ehr.prescriptions or a table 0154 reads (the Pharmacy work items, the order '
    + 'routes, 0133\'s claims or the dispensing reversals)';
  assert.deepEqual(messages, [
    `0154: ${tables} is busy, and this transaction already holds an earlier migration's locks, so it does not wait; `
      + `nothing applied; ${tail}`,
    `0154: ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  for (const message of messages) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    // Under another file's name, or another SQLSTATE, it is not this file's busy refusal.
    assert.equal(isBusyRefusal(new MigrationFileError('0153_clinician_recent_diagnoses.sql', databaseError('55P03', message))), false);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('57014', message))), false);
  }
});

test('0154 locks, NOWAIT and before it prints them, every table whose policies or keys it prints', async () => {
  // pg_get_expr and pg_get_constraintdef open the table they print for, so a table section 3 prints and section 2
  // does not lock waits behind DDL for the runner's lock_timeout, with the two ACCESS EXCLUSIVE locks held, and
  // fails with the server's message, which the dry run does not retry (Rahman's review of #331, 25 November 2026:
  // pharmacy.dispensing_reversals' policies).
  const sql = await readFile(path.join(scripts, '../database/migrations/0154_prescription_refills.sql'), 'utf8');
  const section2 = sql.slice(sql.indexOf('\n-- 2. Locks (see Locks)'), sql.indexOf('\n-- 3. Under the locks:'));
  const shared = /lock table ([^;]+?) in access share mode nowait;/.exec(section2);
  const exclusive = /lock table ([^;]+?) in access exclusive mode nowait;/.exec(section2);
  assert.ok(shared && exclusive, 'section 2 takes ACCESS SHARE and then ACCESS EXCLUSIVE, NOWAIT');
  assert.ok(section2.indexOf(shared[0]) < section2.indexOf(exclusive[0]), 'the weak locks first');
  const listed = (statement) => statement.split(',').map((name) => name.trim());
  assert.deepEqual(listed(shared[1]), ['pharmacy.work_items', 'ehr.order_routes', 'pharmacy.prescription_item_claims',
    'pharmacy.dispensing_reversals']);
  assert.deepEqual(listed(exclusive[1]), ['pharmacy.dispensings', 'ehr.prescriptions']);
  const locked = new Set([...listed(shared[1]), ...listed(exclusive[1])]);
  // Section 3's policy check names the tables whose policies it prints; its CHECK and key checks name theirs.
  const section3 = sql.slice(sql.indexOf('\n-- 3. Under the locks:'), sql.indexOf('\n-- 4. R8, '));
  const printed = new Set([...section3.matchAll(/'([a-z_]+\.[a-z_]+)'::regclass/g)].map((found) => found[1]));
  assert.ok(printed.has('pharmacy.dispensing_reversals'));
  for (const table of printed) assert.ok(locked.has(table), `section 3 prints for ${table}, which section 2 does not lock`);
});

// ORD-11 (0168, booked as 0159 and numbered at integration in release order, #258): the file's two busy refusals, read
// from the file itself, are ones the dry run retries.
test('0168\'s two busy refusals, read from the file, are ones the dry run retries', async () => {
  const file = '0168_order_notices.sql';
  const sql = await readFile(path.join(scripts, '../database/migrations', file), 'utf8');
  const messages = [];
  for (const raised of sql.split("errcode = '55P03',").slice(1)) {
    const literals = /^\s*message\s*=\s*((?:'(?:[^']|'')*'\s*(?:\|\|\s*)?)+)/.exec(raised);
    assert.ok(literals, `a 55P03 in ${file} has no literal message`);
    messages.push([...literals[1].matchAll(/'((?:[^']|'')*)'/g)].map((part) => part[1].replaceAll("''", "'")).join(''));
  }
  const tables = 'a lab result, result report, dispensing or patient table, or a table 0168 reads (the order routes, '
    + 'the dispensing reports or the legal holds)';
  assert.deepEqual(messages, [
    `0168: ${tables}, is busy, and this transaction already holds an earlier migration's locks, so it does not wait; `
      + `nothing applied; ${tail}`,
    `0168: ${tables}, stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  for (const message of messages) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    assert.equal(isBusyRefusal(new MigrationFileError('0154_prescription_refills.sql', databaseError('55P03', message))), false);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('57014', message))), false);
  }
});

test('0177\'s two busy refusals, read from the file, are ones the dry run retries', async () => {
  const file = '0177_registration_second_approval.sql';
  const refusals = await busyRefusalsOf(file);
  const sql = await readFile(path.join(scripts, '../database/migrations', file), 'utf8');
  assert.equal(refusals.length, (sql.match(/errcode = '55P03'/g) ?? []).length, 'every 55P03 the file raises is read here');
  const tables = 'identity.patients, identity.patient_identifiers, identity.registration_cases or '
    + 'identity.registration_case_candidates';
  assert.deepEqual(refusals, [
    `0177: ${tables} is busy, and this transaction already holds an earlier migration's locks, so it does not wait; `
      + `nothing applied; ${tail}`,
    `0177: ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  for (const message of refusals) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    assert.equal(isBusyRefusal(new MigrationFileError('0168_order_notices.sql', databaseError('55P03', message))), false);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('57014', message))), false);
  }
  // pg_get_expr opens the policies' tables and those they read: printed before the locks, behind DDL on one of the
  // four, they would wait for the runner's lock_timeout and fail with the server's message, which is not retried.
  const handler = sql.indexOf('exception when lock_not_available then');
  for (const lock of ['lock table identity.registration_cases in access share mode nowait;',
    'lock table identity.patients, identity.patient_identifiers, identity.registration_case_candidates\n        in access exclusive mode nowait;']) {
    assert.ok(sql.indexOf(lock) > 0 && sql.indexOf(lock) < handler, lock);
  }
  assert.ok(sql.indexOf('pg_get_expr(') > handler, 'no policy is printed before the locks');
});

test('0179\'s two busy refusals, read from the file, are ones the dry run retries', async () => {
  const file = '0179_lab_one_person_check.sql';
  const refusals = await busyRefusalsOf(file);
  const tables = 'lab.result_verifications or a table 0179 reads or references (the Lab executions, accessions, work '
    + 'items, results and result versions, the permission tables, the facilities and staff memberships, on Amazon RDS '
    + 'the audit events, organizations, patients, accounts and sealed demo members, or their indexes)';
  assert.deepEqual(refusals, [
    `0179: ${tables} is busy, and this transaction already holds an earlier migration's locks, so it does not wait; `
      + `nothing applied; ${tail}`,
    `0179: ${tables} stayed busy for 5 seconds; nothing applied; ${tail}`,
  ]);
  const sql = await readFile(path.join(scripts, '../database/migrations', file), 'utf8');
  assert.equal((sql.match(/'55P03'/g) ?? []).length, refusals.length, 'every 55P03 the file raises is read here');
  for (const message of refusals) {
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('55P03', message))), true, message);
    // Under another file's name, or another SQLSTATE, it is not this file's busy refusal.
    assert.equal(isBusyRefusal(new MigrationFileError('0154_prescription_refills.sql', databaseError('55P03', message))), false);
    assert.equal(isBusyRefusal(new MigrationFileError(file, databaseError('57014', message))), false);
  }
});

test('0179 takes its locks in one NOWAIT attempt, as its header lists them, before anything that opens a table', async () => {
  // The clinical owner's note for 0179 (hid-system#258, 7214807340): 0148's form, ACCESS EXCLUSIVE on
  // lab.result_verifications last; the Amazon RDS-only locks (the demo seed's audit row and its reads) only where
  // rds_superuser exists; lab.results and lab.result_revisions because compiling the governance body opens them
  // (its %ROWTYPE declarations): behind DDL on lab.results the compile waited for the runner's lock_timeout with the
  // ACCESS EXCLUSIVE held, then failed with the server's message, which the dry run does not retry.
  const sql = await readFile(path.join(scripts, '../database/migrations/0179_lab_one_person_check.sql'), 'utf8');
  const section1b = sql.indexOf('\n-- 1b. Under section 1\'s locks, the preconditions that open a table:');
  const section1 = sql.slice(sql.indexOf('\n-- 1. Locks (see Locks)'), section1b);
  const handler = section1.indexOf('exception when lock_not_available then');
  const statements = [...section1.slice(0, handler).matchAll(/lock table ([^;]+?) in ([a-z ]+) mode nowait;/g)]
    .map(([, tables, mode]) => [mode, tables.split(',').map((name) => name.trim())]);
  assert.deepEqual(statements, [
    ['access share', ['auth.permissions', 'auth.role_permissions', 'lab.test_executions', 'lab.accessions',
      'lab.work_items', 'lab.results', 'lab.result_revisions']],
    ['share row exclusive', ['identity.facilities', 'identity.staff_facility_memberships']],
    ['row exclusive', ['audit.events']],
    ['row share', ['identity.organizations', 'identity.patients', 'auth.accounts']],
    ['access share', ['identity.sealed_demo_members']],
    ['access exclusive', ['lab.result_verifications']],
  ]);
  // The Amazon RDS-only ones are inside the branch on rds_superuser, which section 4's seed tests the same way.
  const rds = section1.slice(section1.indexOf('if on_rds then'), section1.indexOf('end if;', section1.indexOf('if on_rds then')));
  for (const table of ['audit.events', 'identity.organizations', 'identity.sealed_demo_members']) assert.ok(rds.includes(table), table);
  assert.match(section1, /on_rds boolean := exists \(select 1 from pg_catalog\.pg_roles where rolname = 'rds_superuser'\);/);
  // Every ACCESS SHARE table's indexes are probed under a 10 ms lock_timeout, inside the attempt.
  for (const [mode, tables] of statements.filter(([mode]) => mode === 'access share')) {
    for (const table of tables) assert.ok(section1.includes(`execute 'select 1 from ${table} where false';`), `${mode} ${table}`);
  }
  // Each %ROWTYPE the new bodies declare names a table the attempt holds (or a table this file makes).
  const locked = new Set(statements.flatMap(([, tables]) => tables));
  const made = new Set(['identity.facility_lab_check_settings', 'identity.facility_lab_check_current']);
  const rowtypes = new Set([...sql.slice(sql.indexOf('\n-- 2a. ')).matchAll(/([a-z_]+\.[a-z_]+)%rowtype/g)].map((found) => found[1]));
  assert.deepEqual([...rowtypes].sort(), ['identity.facilities', 'identity.facility_lab_check_current',
    'identity.facility_lab_check_settings', 'lab.result_revisions', 'lab.results']);
  for (const table of rowtypes) assert.ok(locked.has(table) || made.has(table), `${table} is compiled but not locked`);
  // Section 1b prints lab.result_verifications' constraints under the locks; section 0 prints no constraint.
  const section0 = sql.slice(sql.indexOf('\n-- 0. Preconditions.'), sql.indexOf('\n-- 1. Locks (see Locks)'));
  assert.doesNotMatch(section0, /pg_get_constraintdef|pg_get_expr/);
  // One transaction only: section 0's mark, set last in it, looked for in section 1 before the attempt.
  const mark = section0.indexOf("perform set_config('hid.m0179_section0', 'checked', true);");
  assert.ok(mark > section0.lastIndexOf('raise exception'), 'section 0 sets its mark once everything is checked');
  const refused = section1.indexOf("if coalesce(current_setting('hid.m0179_section0', true), '') = '' then");
  assert.ok(refused > 0 && refused < section1.indexOf('lock table '), 'section 1 refuses without it, before any lock');
  assert.match(section1, /'0179: runs only inside one transaction \(the runner, or psql --single-transaction with ON_ERROR_STOP\); '/);
  const printed = sql.slice(section1b, sql.indexOf('\n-- The state before, for the post-checks'));
  assert.ok(section1b > 0 && printed.length > 0);
  assert.match(printed, /pg_get_constraintdef\(constraint_row\.oid\)/);
  assert.ok([...printed.matchAll(/'([a-z_]+\.[a-z_]+)'::regclass/g)].every((found) => locked.has(found[1])));
  // Section 0 prints a governance trigger only when it has no WHEN clause (pg_get_triggerdef opens the table of one).
  assert.match(section0, /and trigger_row\.tgqual is null\s+offset 0\) trigger_row\s+where pg_get_triggerdef/);
});

test('0179\'s section 0 reads catalogs only: the permission tables are read in section 1b, under the locks', async () => {
  // A read of an ordinary table before the NOWAIT step waits behind DDL on it for the runner's lock_timeout and then
  // fails with the server's "canceling statement due to lock timeout", which is not a busy refusal, so the dry run
  // does not retry it (measured on this branch with auth.role_permissions held ACCESS EXCLUSIVE: 5.1 s, then that
  // message). 0148's form: section 0 reads catalogs, and what opens a table runs in section 1b.
  const sql = await readFile(path.join(scripts, '../database/migrations/0179_lab_one_person_check.sql'), 'utf8');
  const section0 = sql.slice(sql.indexOf('\n-- 0. Preconditions.'), sql.indexOf('\n-- 1. Locks (see Locks)'));
  const section1b = sql.slice(sql.indexOf('\n-- 1b. Under section 1\'s locks, the preconditions that open a table:'),
    sql.indexOf('\n-- The state before, for the post-checks'));
  assert.ok(section0.length > 0 && section1b.length > 0);
  const tableReads = (text) => [...text.replace(/--[^\n]*/g, '')
    .matchAll(/\b(?:from|join)\s+((?:auth|lab|identity|audit|platform|ehr|pharmacy|ocr|commercial)\.[a-z_]+)/g)]
    .map((found) => found[1]);
  assert.deepEqual(tableReads(section0), []);
  assert.deepEqual(tableReads(section1b).sort(), ['auth.permissions', 'auth.role_permissions']);
  assert.match(section1b, /'0179: an object this migration relies on differs from 0001-0177: organization\.manage \(missing, '\s+\|\| 'inactive, or held by the lab role\)'/);
  const section1 = sql.slice(sql.indexOf('\n-- 1. Locks (see Locks)'),
    sql.indexOf('\n-- 1b. Under section 1\'s locks, the preconditions that open a table:'));
  assert.match(section1, /lock table auth\.permissions, auth\.role_permissions, [^;]+ in access share mode nowait;/);
});

test('0179 turns JIT off for its lock step and its one ALTER TABLE on lab.result_verifications only, and restores the runner\'s setting', async () => {
  // The clinical owner's call C2 (1 December 2026): under a NOSUPERUSER NOBYPASSRLS owner the foreign key's check is
  // planned with lab.result_verifications' FORCE row-level security policies, and with JIT on its compile took the hold
  // to 0.8-0.9 s at 20,000 rows (35-48 ms with JIT off). The dry run runs every pending file in one transaction, so a
  // jit = off left behind would carry into every later file: the setting is saved, turned off for that statement
  // alone, and put back right after it (transaction-local both times). The lock step does the same around its attempts,
  // in its own block (the next test). lab-one-person-check A2c runs the file with jit on and with jit off and reads the
  // same value after it.
  const sql = await readFile(path.join(scripts, '../database/migrations/0179_lab_one_person_check.sql'), 'utf8');
  const code = sql.replace(/--[^\n]*/g, '');
  assert.deepEqual([...code.matchAll(/set_config\('jit', ([^;]+?), true\)/g)].map((found) => found[1]),
    ['\'off\'', 'runner_jit', '\'off\'', 'current_setting(\'lab_one_person_0179.jit\')']);
  // jit and its saved copy: the lock step's save, off and restore (1 each), then the ALTER TABLE's save (2), off (1) and
  // restore (2), nowhere else.
  assert.equal((code.match(/\bjit\b/g) ?? []).length, 8, 'jit is named only by the two saves, offs and restores');
  assert.equal((code.match(/alter table lab\.result_verifications\b/g) ?? []).length, 1);
  const save = "do $$\nbegin\n  perform set_config('lab_one_person_0179.jit', current_setting('jit'), true);\n"
    + "  perform set_config('jit', 'off', true);\nend\n$$;\nalter table lab.result_verifications\n";
  const restore = "\ndo $$\nbegin\n  perform set_config('jit', current_setting('lab_one_person_0179.jit'), true);\nend\n$$;\n";
  const start = sql.indexOf(save);
  assert.ok(start > 0, 'the save and the off are the DO block right before the ALTER TABLE');
  const alterEnd = sql.indexOf(';', start + save.length);
  assert.equal(sql.slice(alterEnd + 1, alterEnd + 1 + restore.length), restore,
    'the restore is the statement right after the ALTER TABLE');
  // The ALTER TABLE is the one statement between them: its two columns and two constraints.
  const alter = sql.slice(start + save.length - 'alter table lab.result_verifications\n'.length, alterEnd + 1);
  assert.equal((alter.match(/;/g) ?? []).length, 1);
  assert.match(alter, /add column self_check boolean not null default false,\s+add column one_person_setting_id uuid,\s+add constraint result_verifications_one_person_setting_fk foreign key/);
});

test('0179, 0180 and 0185 to 0187 turn JIT off around their lock attempts, so a busy refusal takes its 5 seconds, and restore the runner\'s setting', async () => {
  // The index step plans a query on each table with the row policies in it. Once the tables hold enough results its
  // estimated cost passes jit_above_cost, and compiling it on each of the 50 attempts took one refusal of 1,500 results
  // from about 5 seconds to more than 10; with many more it outlasts the runner's statement_timeout, whose error is not
  // the busy refusal a dry run retries. 0185 to 0187 plan no query on a table in their attempts; they keep to the same
  // step.
  for (const [file, block] of [['0179_lab_one_person_check.sql', /\n-- 1\. Locks \(see Locks\)[\s\S]*?\ndo \$\$\n([\s\S]*?)\n\$\$;\n/],
    ['0180_lab_result_discussions.sql', /\ndo \$locks\$\n([\s\S]*?)\n\$locks\$;\n/],
    ['0185_patient_entries.sql', /\ndo \$lock0185\$\n([\s\S]*?)\n\$lock0185\$;\n/],
    ['0186_card_links.sql', /\ndo \$lock0186\$\n([\s\S]*?)\n\$lock0186\$;\n/],
    ['0187_patient_entry_documents.sql', /\ndo \$lock0187\$\n([\s\S]*?)\n\$lock0187\$;\n/]]) {
    const step = (block.exec(await readFile(path.join(scripts, '../database/migrations', file), 'utf8'))?.[1] ?? '')
      .replace(/--[^\n]*/g, '');
    assert.match(step, /\n {2}runner_jit text := current_setting\('jit'\);\n/, file);
    // Off right before the attempts, back right after them; a refusal ends the transaction, and the setting with it.
    assert.match(step, /\n {2}perform set_config\('jit', 'off', true\);\n {2}loop\n {4}attempt := attempt \+ 1;\n/, file);
    assert.match(step, /\n {2}end loop;\n {2}perform set_config\('jit', runner_jit, true\);\nend$/, file);
    assert.equal((step.match(/\bjit\b/g) ?? []).length, 3, `${file}: jit is named by the save, the off and the restore`);
  }
});

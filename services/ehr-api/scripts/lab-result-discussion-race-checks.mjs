// "Discussed with the patient" on a joined record (migration 0180, D-C) and 0175's undo of the join exclude each
// other. A mark or a withdrawal on a merged record's result holds the link's identity.patient_merges row FOR SHARE to
// its end (lab.result_discussion_link_check), and the undo takes that row FOR UPDATE before anything else, then
// withdraws every active mark made through the link. This script proves, with two and three sessions, the outcomes that
// the single-session suite (database/tests/lab-result-discussions.integration.sql, section E) cannot:
//   1. an undo still open makes a mark through the link wait; the undo rolled back, the mark is recorded;
//   2. an undo still open makes a new mark and a withdrawal through the link wait; the undo committed, both answer
//      P0002 RESULT_NOT_FOUND, and the mark made before it is withdrawn by the system, once;
//   3. a mark through the link still open makes the undo wait; both committed, the mark is withdrawn by the system;
//   4. a withdrawal through the link still open makes the undo wait; both committed, the clinician's withdrawal stands
//      and the system adds none.
// After each undo no mark made through that link is active, and there is one system audit row for each system
// withdrawal.
//
// It COMMITS synthetic rows (the suite's fixture, then append-only events), so it runs only against a disposable
// database that has 0180 applied and the runtime roles (bootstrap-database-roles.mjs) and has never run it:
// LAB_DISCUSSION_RACE_DATABASE_URL names it and LAB_DISCUSSION_RACE_DISPOSABLE=true confirms it may be written.
// Connect as a superuser (the fixture sets session_replication_role, and the script switches to the runtime roles).
//
//   LAB_DISCUSSION_RACE_DISPOSABLE=true LAB_DISCUSSION_RACE_DATABASE_URL=postgresql://... \
//     node services/ehr-api/scripts/lab-result-discussion-race-checks.mjs
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import pg from 'pg';

const SUITE = new URL('../database/tests/lab-result-discussions.integration.sql', import.meta.url);
/** The suite's ids: kind (its lrd_id) and number. */
const id = (kind, n) => `c179${String(kind).padStart(4, '0')}-0000-4000-8000-${String(n).padStart(12, '0')}`;
const FACILITY = id(1002, 1);
/** The merged record and the one kept (the suite's PS and PT). */
const [MERGED, KEPT] = [id(1006, 4), id(1006, 5)];
const result = (n) => id(1014, n);
const link = (n) => id(1041, n);
/** A clinician with a write grant on the kept record, and the hospital's administrator, who undoes the join. */
const CLINICIAN = { staff: 4, role: 'hid_lab_api_runtime', purpose: 'direct-care' };
const ADMINISTRATOR = { staff: 9, role: 'hid_identity_api_runtime', purpose: 'healthcare-operations' };

/** The suite's fixture blocks, in order, joined: SQL only. */
export async function suiteFixture() {
  const text = await readFile(SUITE, 'utf8');
  const blocks = [...text.matchAll(/\n-- Race fixture: begin\n([\s\S]*?)\n-- Race fixture: end\n/g)].map(([, block]) => block);
  assert.equal(blocks.length, 3, 'the suite\'s three race fixture blocks were not found');
  const fixture = blocks.join('\n');
  assert.ok(!/^\\|\\g(?:set|exec)?\b/m.test(fixture), 'the race fixture holds a psql command');
  return fixture;
}

const begin = async (client, { staff, role, purpose }, correlation) => {
  await client.query('begin');
  await client.query(`set local role ${role}`);
  await client.query(`select set_config('app.actor_subject', $1, true), set_config('app.facility_id', $2, true),
    set_config('app.membership_id', $3, true), set_config('app.purpose_of_use', $4, true),
    set_config('app.correlation_id', $5, true), set_config('app.account_id', '', true),
    set_config('app.patient_id', '', true)`, [`synthetic:lrd-${staff}`, FACILITY, id(1005, staff), purpose, correlation]);
};
const mark = (client, n, key) => client.query('select state from lab.record_result_discussion($1, $2, 1, $3, $4)',
  [KEPT, result(n), key, 'a'.repeat(64)]);
const withdraw = (client, n, key) => client.query(
  'select state from lab.withdraw_result_discussion($1, $2, 1, $3, $4, $5, $6)',
  [KEPT, result(n), 'marked_in_error', 'Fictional: the wrong row was chosen', key, 'b'.repeat(64)]);
const undo = (client, n) => client.query(
  `select merge ->> 'status' as state from identity.undo_patient_merge($1, 2, $2, $3, $4)`,
  [link(n), 'Fictional: two different people', `lrd-race-undo-${String(n).padStart(4, '0')}`, 'c'.repeat(64)]);
const outcome = (promise) => promise.then(({ rows }) => rows[0]?.state ?? 'no row', (error) => `${error.code} ${error.message}`);

async function waitForLock(monitor, client, what) {
  for (let attempt = 0; attempt < 200; attempt += 1) {
    const { rows } = await monitor.query('select wait_event_type from pg_stat_activity where pid = $1', [client.processID]);
    if (rows[0]?.wait_event_type === 'Lock') return;
    await new Promise((resolve) => { setTimeout(resolve, 50); });
  }
  assert.fail(`${what} never waited`);
}

export async function labResultDiscussionRaceChecks(connectionString) {
  const clients = [];
  const connect = async () => {
    const client = new pg.Client({ connectionString, application_name: 'lab-result-discussion-race' });
    clients.push(client);
    await client.connect();
    return client;
  };
  const results = [];
  try {
    const [owner, monitor, first, second, admin] = [await connect(), await connect(), await connect(), await connect(), await connect()];
    const used = await owner.query('select count(*)::int as n from identity.patients where id = $1', [MERGED]);
    assert.equal(used.rows[0].n, 0, 'the race checks already ran on this database: use a fresh disposable database');
    await owner.query('begin'); await owner.query(await suiteFixture()); await owner.query('commit');

    /** The events of the merged record's results made through the numbered link: result, state, who. */
    const events = async (n) => (await owner.query(`select right(result_id::text, 2) || ':' || kind || ':' || actor_kind as event
      from lab.result_discussion_events where merge_id = $1 order by result_id, event_no`, [link(n)])).rows.map((row) => row.event);
    /** After the undo of the numbered link: no active mark made through it, one audit row a system withdrawal. */
    const settled = async (n, what) => {
      const { rows: [row] } = await owner.query(`select
        (select status from identity.patient_merges where id = $1) as link,
        (select count(*)::int from (select distinct on (event.result_id, event.result_version) event.kind, event.merge_id
           from lab.result_discussion_events event order by event.result_id, event.result_version, event.event_no desc) latest
          where latest.kind = 'discussed' and latest.merge_id = $1) as active,
        (select count(*)::int from lab.result_discussion_events event
          where event.merge_id = $1 and event.actor_kind = 'system') as withdrawn,
        (select count(*)::int from audit.events audit where audit.action = 'lab.result.discussion.withdraw'
          and audit.actor_type = 'system' and audit.details ->> 'mergeId' = $1::text) as audited`, [link(n)]);
      assert.equal(row.link, 'undone', `${what}: the link is undone`);
      assert.equal(row.active, 0, `${what}: a mark made through the link is still active after the undo`);
      assert.equal(row.audited, row.withdrawn, `${what}: one audit row for each system withdrawal`);
    };
    /** The same two records joined again, as another link (as the fixture makes the first). */
    const joinAgain = async (n) => {
      await owner.query('begin');
      await owner.query('set local session_replication_role = replica');
      await owner.query(`insert into identity.patient_merges (id, facility_id, source_patient_id, target_patient_id,
          requested_by_account_id, requested_by_membership_id, reason, status, version, request_idempotency_key,
          request_sha256, decided_by_account_id, decided_by_membership_id, decided_at, decision_idempotency_key,
          decision_request_sha256, merged_at, undo_until)
        select $2, facility_id, source_patient_id, target_patient_id, requested_by_account_id, requested_by_membership_id,
          reason, 'merged', 2, request_idempotency_key || $3, request_sha256, decided_by_account_id,
          decided_by_membership_id, decided_at, decision_idempotency_key || $3, decision_request_sha256, merged_at, undo_until
          from identity.patient_merges where id = $1`, [link(1), link(n), `-${n}`]);
      await owner.query(`update identity.patients set status = 'merged' where id = $1`, [MERGED]);
      await owner.query('commit');
    };

    // 1. An undo still open, then rolled back: the mark waits for it and is recorded.
    await begin(admin, ADMINISTRATOR, 'lrd-race-correlation-1'); assert.equal(await outcome(undo(admin, 1)), 'undone');
    await begin(first, CLINICIAN, 'lrd-race-correlation-1');
    const kept = outcome(mark(first, 42, 'lrd-race-mark-0001'));
    await waitForLock(monitor, first, '1: a mark during an open undo');
    await admin.query('rollback');
    assert.equal(await kept, 'discussed', '1: the mark after the undo was rolled back');
    await first.query('commit');
    assert.deepEqual(await events(1), ['42:discussed:staff'], '1: the events');
    results.push('1 a mark through the link waits for an open undo; the undo rolled back, it is recorded');

    // 2. An undo still open, then committed: a new mark and a withdrawal wait and find no such result.
    await begin(admin, ADMINISTRATOR, 'lrd-race-correlation-2'); assert.equal(await outcome(undo(admin, 1)), 'undone');
    await begin(first, CLINICIAN, 'lrd-race-correlation-2'); await begin(second, CLINICIAN, 'lrd-race-correlation-2');
    const late = outcome(mark(first, 44, 'lrd-race-mark-0002'));
    const lateWithdrawal = outcome(withdraw(second, 42, 'lrd-race-withdraw-0002'));
    await waitForLock(monitor, first, '2: a mark during an open undo');
    await waitForLock(monitor, second, '2: a withdrawal during an open undo');
    await admin.query('commit');
    const answers = [await late, await lateWithdrawal];
    await first.query('commit'); await second.query('commit');
    await settled(1, '2');
    assert.deepEqual(answers, ['P0002 RESULT_NOT_FOUND', 'P0002 RESULT_NOT_FOUND'], '2: a mark and a withdrawal after the undo');
    assert.deepEqual(await events(1), ['42:discussed:staff', '42:withdrawn:system'], '2: the events');
    results.push('2 a mark and a withdrawal through the link wait for an open undo; committed, both are '
      + 'RESULT_NOT_FOUND, and the earlier mark is withdrawn by the system, once');

    // 3. A mark still open: the undo waits, then withdraws it.
    await joinAgain(2);
    await begin(first, CLINICIAN, 'lrd-race-correlation-3');
    assert.equal(await outcome(mark(first, 44, 'lrd-race-mark-0003')), 'discussed');
    await begin(admin, ADMINISTRATOR, 'lrd-race-correlation-3');
    const waiting = outcome(undo(admin, 2));
    await waitForLock(monitor, admin, '3: an undo during an open mark');
    await first.query('commit');
    assert.equal(await waiting, 'undone', '3: the undo after the mark');
    await admin.query('commit');
    await settled(2, '3');
    assert.deepEqual(await events(2), ['44:discussed:staff', '44:withdrawn:system'], '3: the events');
    results.push('3 an undo waits for a mark still open, then withdraws it');

    // 4. A withdrawal still open: the undo waits, and leaves the clinician's withdrawal as it is.
    await joinAgain(3);
    await begin(first, CLINICIAN, 'lrd-race-correlation-4');
    assert.equal(await outcome(mark(first, 42, 'lrd-race-mark-0004')), 'discussed');
    await first.query('commit');
    await begin(first, CLINICIAN, 'lrd-race-correlation-4');
    assert.equal(await outcome(withdraw(first, 42, 'lrd-race-withdraw-0004')), 'withdrawn');
    await begin(admin, ADMINISTRATOR, 'lrd-race-correlation-4');
    const closing = outcome(undo(admin, 3));
    await waitForLock(monitor, admin, '4: an undo during an open withdrawal');
    await first.query('commit');
    assert.equal(await closing, 'undone', '4: the undo after the withdrawal');
    await admin.query('commit');
    await settled(3, '4');
    assert.deepEqual(await events(3), ['42:discussed:staff', '42:withdrawn:staff'], '4: the events');
    results.push('4 an undo waits for a withdrawal still open, and adds none of its own');
    return results;
  } finally {
    for (const client of clients) await client.end().catch(() => undefined);
  }
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const connectionString = process.env.LAB_DISCUSSION_RACE_DATABASE_URL;
  if (!connectionString || process.env.LAB_DISCUSSION_RACE_DISPOSABLE !== 'true') {
    console.error('Set LAB_DISCUSSION_RACE_DATABASE_URL to a disposable database and LAB_DISCUSSION_RACE_DISPOSABLE=true');
    process.exit(2);
  }
  try {
    for (const line of await labResultDiscussionRaceChecks(connectionString)) console.log(`ok ${line}`);
  } catch (error) {
    console.error(`lab result discussion race checks failed: ${error instanceof Error ? error.message : String(error)}`);
    process.exit(1);
  }
}

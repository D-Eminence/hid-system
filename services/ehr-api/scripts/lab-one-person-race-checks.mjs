// Owner decision 33.3 (migration 0181, a port of #387's 0111): a switch-off of One-person lab excludes a self-check,
// and the release of a self-checked version by the person who checked it. The governance trigger holds
// identity.facility_lab_check_current FOR SHARE for either and the setter takes it FOR UPDATE; this script proves, with
// two sessions, the outcomes that the single-session suite (database/tests/lab-one-person-check.integration.sql) cannot:
//   1. an open self-check blocks a switch-off (55P03 under lock_timeout), which succeeds once the check commits;
//   2. a SERIALIZABLE self-check whose snapshot predates a committed switch-off fails 40001, and its retry (as the
//      Lab API retries) is refused 23514 LAB_RESULT_SECOND_CHECK_REQUIRED;
//   3. a READ COMMITTED self-check waiting on an open switch-off is refused 23514 LAB_RESULT_SECOND_CHECK_REQUIRED
//      when the switch-off commits;
//   4. at a facility switched before (it has a current row), today's Lab API insert (no self_check column) by the
//      person who entered the version, READ COMMITTED, waiting on an open switch-on, is refused with 0077's message
//      word for word, the one today's image maps to its 409:
//      its snapshot does not see the new setting row, so it reads "off" and adds no DETAIL (the safe side, as in 3);
//      the next check, after the switch-on commits, gets the DETAIL LAB_RESULT_SELF_CHECK_REASON_REQUIRED too. A
//      READ COMMITTED self-check waiting on an open switch-on reads "off" the same way: 23514
//      LAB_RESULT_SECOND_CHECK_REQUIRED, and sent again after the switch-on it is accepted (0181's known limit, which
//      the clinical owner accepted on 1 December 2026 as the safe side);
//   5. the Lab API's own check runs SERIALIZABLE (its snapshot taken by the session's set_config, before the insert),
//      so at a facility switched before, waiting on an open switch-on, it fails 40001 instead, and its retry (as
//      DatabaseService retries) sees the switch on: 0077's message with the DETAIL;
//   6. (run first, before the facility's first switch) a facility's first switch-on inserts its current row, so a
//      check made while it is open finds no row to wait on: it reads "off" at once, READ COMMITTED or SERIALIZABLE
//      alike (no wait, no 40001), and is answered as in a two-person lab (today's insert: 0077's message without the
//      DETAIL; a self-check: 23514 LAB_RESULT_SECOND_CHECK_REQUIRED). Sent again after the switch-on commits, each
//      sees the switch on. This is the same safe side as case 4, and the Lab API meets it too.
// The release of a version A entered and checked alone, by A, and a switch-off that meet, in both orders:
//   7. the release first: it blocks the switch-off (55P03 under lock_timeout), which succeeds once the release commits;
//      the version stays released. B's release of such a version reads no setting, so it blocks no switch-off;
//   8. the switch-off first: a SERIALIZABLE release whose snapshot predates the committed switch-off fails 40001, and
//      its retry (as the Lab API retries) is refused 23514 LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED; one waiting on
//      the open switch-off is refused so when it commits (READ COMMITTED), or fails 40001 (SERIALIZABLE). Nothing is
//      released until B releases the version, with the switch off;
//   9. a switch-on first: A's waiting release is refused as with the switch off (READ COMMITTED, the safe side, as in
//      4), or fails 40001 and its retry is accepted (SERIALIZABLE, the Lab API's, as in 5).
//
// It COMMITS synthetic rows (the suite's fixture, then append-only settings and a verification), so it runs only
// against a disposable database that has 0181 applied and the runtime roles (bootstrap-database-roles.mjs) and has
// never run it: LAB_ONE_PERSON_RACE_DATABASE_URL names it and LAB_ONE_PERSON_RACE_DISPOSABLE=true confirms it may be
// written. Connect as a superuser (the fixture sets session_replication_role, and the script switches to the runtime
// roles). Nothing it prints carries a reason or patient data beyond the synthetic fixture's ids.
//
//   LAB_ONE_PERSON_RACE_DISPOSABLE=true LAB_ONE_PERSON_RACE_DATABASE_URL=postgresql://... \
//     node services/ehr-api/scripts/lab-one-person-race-checks.mjs
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import pg from 'pg';

const FACILITY = 'b1100000-0000-4000-8000-000000000011';
const PATIENT = 'b1150000-0000-4000-8000-000000000001';
const SUITE = new URL('../database/tests/lab-one-person-check.integration.sql', import.meta.url);
/** 0077's refusal, word for word (0077:648), which today's Lab API maps to 409 LAB_RESULT_VERIFIER_NOT_INDEPENDENT. */
const REFUSAL_0077 = 'Result verifier must be independent and result must be eligible';
const SECOND_PERSON_RELEASE = '23514 LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED';
const MEMBERS = { ADM: ['adm', 1], A: ['a', 2], B: ['b', 3] };

/** The suite's fixture: the block between its "-- Fixture: begin" and "-- Fixture: end" lines, committed here. */
export async function suiteFixture() {
  const text = await readFile(SUITE, 'utf8');
  const startMarker = '\n-- Fixture: begin\n';
  const endMarker = '\n-- Fixture: end\n';
  const start = text.indexOf(startMarker);
  const end = text.indexOf(endMarker, start);
  assert.ok(start > 0 && end > start && text.indexOf(startMarker, start + 1) < 0, 'the suite fixture markers were not found');
  const fixture = text.slice(start + startMarker.length, end + 1);
  assert.ok(fixture.endsWith('set local session_replication_role = origin;\n'), 'the fixture ends in origin mode');
  return fixture;
}

const session = (client, member, purpose) => client.query(`select set_config('app.actor_subject', $1, true),
  set_config('app.facility_id', $2, true), set_config('app.correlation_id', 'onepl-race-correlation-0001', true),
  set_config('app.membership_id', $3, true), set_config('app.purpose_of_use', $4, true)`,
[`synthetic:onepl-${MEMBERS[member][0]}`, FACILITY, `b1130000-0000-4000-8000-00000000000${MEMBERS[member][1]}`, purpose]);

/** The Lab API's verification insert for chain n (A entered version 1), as a self-check. */
const selfCheck = (client, chain, key) => client.query(`insert into lab.result_verifications(result_id, execution_id,
  patient_id, facility_id, result_version, verified_by, verified_by_membership_id, verified_at, reason, idempotency_key,
  request_sha256, correlation_id, self_check) values ($1, $2, $3, $4, 1, 'b1110000-0000-4000-8000-000000000002',
  'b1130000-0000-4000-8000-000000000002', clock_timestamp(), 'I am the only scientist at this lab', $5, repeat('b', 64),
  'onepl-race-correlation-0001', true)`,
[`b11c0000-0000-4000-8000-00000000001${chain}`, `b11c0000-0000-4000-8000-00000000000${chain}`, PATIENT, FACILITY, key]);

/** The Lab API's release of chain n's version 1 by a member (lab-executions.service.ts govern): its check, then the insert. */
const release = async (client, chain, member, key) => {
  const check = await client.query(`select id::text from lab.result_verifications where result_id=$1 and result_version=$2`,
    [`b11c0000-0000-4000-8000-00000000001${chain}`, 1]);
  assert.equal(check.rows.length, 1, `chain ${chain} has no check to release`);
  await client.query(`insert into lab.result_releases(verification_id,result_id,execution_id,patient_id,facility_id,result_version,released_by,released_by_membership_id,released_at,reason,idempotency_key,request_sha256,correlation_id) values($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)`,
    [check.rows[0].id, `b11c0000-0000-4000-8000-00000000001${chain}`, `b11c0000-0000-4000-8000-00000000000${chain}`, PATIENT,
      FACILITY, 1, `b1110000-0000-4000-8000-00000000000${MEMBERS[member][1]}`,
      `b1130000-0000-4000-8000-00000000000${MEMBERS[member][1]}`, new Date(), 'Released after the check', key, 'b'.repeat(64),
      'onepl-race-correlation-0001']);
};

const beginLab = async (client, isolation, member = 'A') => {
  await client.query(`begin isolation level ${isolation}`);
  await client.query('set local role hid_lab_api_runtime');
  await session(client, member, 'direct-care');
};
const beginSwitch = async (client) => {
  await client.query('begin');
  await client.query('set local role hid_identity_api_runtime');
  await session(client, 'ADM', 'healthcare-operations');
};
const setSwitch = (client, enabled, reason) =>
  client.query('select * from identity.set_facility_one_person_lab($1, $2)', [enabled, reason]);
const switchCommitted = async (client, enabled, reason) => {
  await beginSwitch(client); await setSwitch(client, enabled, reason); await client.query('commit');
};
const outcome = (promise) => promise.then(() => 'ok',
  (error) => `${error.code} ${error.message}${error.detail ? ` | DETAIL ${error.detail}` : ''}`);
/** Today's Lab API insert (lab-executions.service.ts:164), word for word: no self_check column. */
const todayCheck = (client, chain, key) => client.query(`insert into lab.result_verifications(result_id,execution_id,patient_id,facility_id,result_version,verified_by,verified_by_membership_id,verified_at,reason,idempotency_key,request_sha256,correlation_id) values($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)`,
[`b11c0000-0000-4000-8000-00000000001${chain}`, `b11c0000-0000-4000-8000-00000000000${chain}`, PATIENT, FACILITY, 1,
  'b1110000-0000-4000-8000-000000000002', 'b1130000-0000-4000-8000-000000000002', new Date(), 'Manual result verified',
  key, 'b'.repeat(64), 'onepl-race-correlation-0001']);

async function waitForLock(monitor, pid) {
  for (let attempt = 0; attempt < 100; attempt += 1) {
    const { rows } = await monitor.query(`select wait_event_type from pg_stat_activity where pid = $1`, [pid]);
    if (rows[0]?.wait_event_type === 'Lock') return;
    await new Promise((resolve) => { setTimeout(resolve, 50); });
  }
  assert.fail('the check or release never waited on the open switch');
}

export async function labOnePersonRaceChecks(connectionString) {
  const connect = async () => { const client = new pg.Client({ connectionString, application_name: 'lab-one-person-race' });
    await client.connect(); return client; };
  const owner = await connect(); const lab = await connect(); const admin = await connect(); const monitor = await connect();
  const results = [];
  try {
    const used = await owner.query(`select count(*)::int as n from identity.facility_lab_check_settings where facility_id = $1`, [FACILITY]);
    assert.equal(used.rows[0].n, 0, 'the race checks already ran on this database: use a fresh disposable database');
    await owner.query('begin'); await owner.query(await suiteFixture()); await owner.query('commit');

    // 6. The facility's first switch-on, while it is open: no current row yet, so nothing to wait on. A wait would be
    // refused 55P03 by the check's lock_timeout instead of hanging. It commits, and the switch stays on for case 1.
    const firstRows = await owner.query(`select count(*)::int as n from identity.facility_lab_check_current
      where facility_id = $1`, [FACILITY]);
    assert.equal(firstRows.rows[0].n, 0, '6: the facility already has a current row');
    const firstCheck = async (isolation, kind) => {
      await beginLab(lab, isolation);
      await lab.query(`set local lock_timeout = '2s'`);
      const key = `onepl-race-check-6${isolation === 'serializable' ? 's' : 'r'}${kind === 'self' ? 's' : 't'}`;
      const answer = await outcome(kind === 'self' ? selfCheck(lab, 5, key) : todayCheck(lab, 5, key));
      await lab.query('rollback');
      return `${isolation} ${kind}: ${answer}`;
    };
    await beginSwitch(admin); await setSwitch(admin, true, 'Only one scientist works here');
    const duringFirst = [];
    for (const isolation of ['read committed', 'serializable']) {
      for (const kind of ['today', 'self']) duringFirst.push(await firstCheck(isolation, kind));
    }
    await admin.query('commit');
    assert.deepEqual(duringFirst, [`read committed today: 23514 ${REFUSAL_0077}`,
      'read committed self: 23514 LAB_RESULT_SECOND_CHECK_REQUIRED', `serializable today: 23514 ${REFUSAL_0077}`,
      'serializable self: 23514 LAB_RESULT_SECOND_CHECK_REQUIRED'], '6: a check during the first switch-on');
    const afterFirst = [];
    for (const isolation of ['read committed', 'serializable']) {
      for (const kind of ['today', 'self']) afterFirst.push(await firstCheck(isolation, kind));
    }
    assert.deepEqual(afterFirst, [`read committed today: 23514 ${REFUSAL_0077} | DETAIL LAB_RESULT_SELF_CHECK_REASON_REQUIRED`,
      'read committed self: ok', `serializable today: 23514 ${REFUSAL_0077} | DETAIL LAB_RESULT_SELF_CHECK_REASON_REQUIRED`,
      'serializable self: ok'], '6: a check after the first switch-on');
    results.push('6 during a facility\'s first switch-on a check reads "off" at once, READ COMMITTED or SERIALIZABLE '
      + '(0077\'s message; a self-check LAB_RESULT_SECOND_CHECK_REQUIRED); after it, the DETAIL and the self-check accepted');

    // 1. An open self-check blocks a switch-off; once it commits, the switch-off goes through.
    await beginLab(lab, 'serializable');
    await selfCheck(lab, 1, 'onepl-race-check-1');
    await beginSwitch(admin);
    await admin.query(`set local lock_timeout = '300ms'`);
    const blocked = await outcome(setSwitch(admin, false, 'A second scientist has joined'));
    await admin.query('rollback');
    assert.match(blocked, /^55P03 /, `1: a switch-off during an open self-check answered ${blocked}`);
    await lab.query('commit');
    const recorded = await owner.query(`select self_check, one_person_setting_id is not null as has_setting
      from lab.result_verifications where result_id = 'b11c0000-0000-4000-8000-000000000011'`);
    assert.deepEqual(recorded.rows, [{ self_check: true, has_setting: true }], '1: the self-check was not recorded');
    await switchCommitted(admin, false, 'A second scientist has joined');
    results.push('1 an open self-check blocks a switch-off (55P03), which succeeds after it commits');

    // 2. A SERIALIZABLE self-check whose snapshot predates a committed switch-off.
    await switchCommitted(admin, true, 'The second scientist left again');
    await beginLab(lab, 'serializable');
    // The Lab API's first statement, which takes the snapshot.
    await lab.query(`select 1 from lab.results where id = 'b11c0000-0000-4000-8000-000000000012' for update`);
    await switchCommitted(admin, false, 'A second scientist joined again');
    const stale = await outcome(selfCheck(lab, 2, 'onepl-race-check-2'));
    await lab.query('rollback');
    assert.match(stale, /^40001 /, `2: a stale self-check answered ${stale}`);
    await beginLab(lab, 'serializable');
    const retried = await outcome(selfCheck(lab, 2, 'onepl-race-check-2'));
    await lab.query('rollback');
    assert.equal(retried, '23514 LAB_RESULT_SECOND_CHECK_REQUIRED', `2: the retry answered ${retried}`);
    results.push('2 a stale SERIALIZABLE self-check fails 40001; its retry is LAB_RESULT_SECOND_CHECK_REQUIRED');

    // 3. A READ COMMITTED self-check waiting on an open switch-off.
    await switchCommitted(admin, true, 'The second scientist left once more');
    await beginSwitch(admin); await setSwitch(admin, false, 'The second scientist is back');
    await beginLab(lab, 'read committed');
    const waiting = outcome(selfCheck(lab, 3, 'onepl-race-check-3'));
    await waitForLock(monitor, lab.processID);
    await admin.query('commit');
    const answered = await waiting;
    await lab.query('rollback');
    assert.equal(answered, '23514 LAB_RESULT_SECOND_CHECK_REQUIRED', `3: the waiting self-check answered ${answered}`);
    results.push('3 a READ COMMITTED self-check waiting on a switch-off is LAB_RESULT_SECOND_CHECK_REQUIRED');

    // 4. Today's insert (no self_check) waiting on an open switch-on: 0077's message, and the DETAIL once it is on.
    await beginSwitch(admin); await setSwitch(admin, true, 'The second scientist has left for good');
    await beginLab(lab, 'read committed');
    const today = outcome(todayCheck(lab, 5, 'onepl-race-check-4'));
    await waitForLock(monitor, lab.processID);
    await admin.query('commit');
    const todayAnswer = await today;
    await lab.query('rollback');
    assert.equal(todayAnswer, `23514 ${REFUSAL_0077}`, `4: today's insert waiting on a switch-on answered ${todayAnswer}`);
    await beginLab(lab, 'read committed');
    const after = await outcome(todayCheck(lab, 5, 'onepl-race-check-4b'));
    await lab.query('rollback');
    assert.equal(after, `23514 ${REFUSAL_0077} | DETAIL LAB_RESULT_SELF_CHECK_REASON_REQUIRED`,
      `4: today's insert after the switch-on answered ${after}`);
    // The same for a self-check (READ COMMITTED): it reads "off", and sent again after the switch-on it is accepted.
    await switchCommitted(admin, false, 'A second scientist is back for a week');
    await beginSwitch(admin); await setSwitch(admin, true, 'The second scientist has gone for good');
    await beginLab(lab, 'read committed');
    const waitingSelf = outcome(selfCheck(lab, 5, 'onepl-race-check-4c'));
    await waitForLock(monitor, lab.processID);
    await admin.query('commit');
    const selfAnswer = await waitingSelf;
    await lab.query('rollback');
    assert.equal(selfAnswer, '23514 LAB_RESULT_SECOND_CHECK_REQUIRED',
      `4: a READ COMMITTED self-check waiting on a switch-on answered ${selfAnswer}`);
    await beginLab(lab, 'read committed');
    const selfAfter = await outcome(selfCheck(lab, 5, 'onepl-race-check-4d'));
    await lab.query('rollback');
    assert.equal(selfAfter, 'ok', `4: the self-check after the switch-on answered ${selfAfter}`);
    results.push('4 today\'s insert waiting on a switch-on: 0077\'s message (no DETAIL); after it, with the DETAIL; '
      + 'a READ COMMITTED self-check waiting on it: LAB_RESULT_SECOND_CHECK_REQUIRED; after it, accepted');

    // 5. The Lab API's check is SERIALIZABLE: waiting on an open switch-on it fails 40001, and the retry sees it on.
    await switchCommitted(admin, false, 'A second scientist is back for a month');
    await beginSwitch(admin); await setSwitch(admin, true, 'The second scientist has left this month');
    await beginLab(lab, 'serializable');
    const serial = outcome(todayCheck(lab, 5, 'onepl-race-check-5'));
    await waitForLock(monitor, lab.processID);
    await admin.query('commit');
    const serialAnswer = await serial;
    await lab.query('rollback');
    assert.match(serialAnswer, /^40001 /, `5: a SERIALIZABLE check waiting on a switch-on answered ${serialAnswer}`);
    await beginLab(lab, 'serializable');
    const serialRetry = await outcome(todayCheck(lab, 5, 'onepl-race-check-5'));
    await lab.query('rollback');
    assert.equal(serialRetry, `23514 ${REFUSAL_0077} | DETAIL LAB_RESULT_SELF_CHECK_REASON_REQUIRED`,
      `5: the retry answered ${serialRetry}`);
    results.push('5 the Lab API\'s SERIALIZABLE check waiting on a switch-on fails 40001; its retry sees it on (the DETAIL)');

    // The versions of 7 to 9: chain 1 was checked by A alone in 1; A checks chains 2, 3 and 5 alone now, the switch on.
    for (const chain of [2, 3, 5]) {
      await beginLab(lab, 'serializable'); await selfCheck(lab, chain, `onepl-race-check-7-${chain}`); await lab.query('commit');
    }
    const released = async () => (await owner.query(`select right(result_id::text, 1) || ' by ' || right(released_by::text, 1)
      as line from lab.result_releases where result_id::text like 'b11c0000-%' order by result_id`)).rows.map((row) => row.line);
    assert.deepEqual(await released(), [], '7: a version is released already');

    // 7. The release first. B's release of chain 2 (checked by A alone) holds no setting: a switch-off passes it.
    await beginLab(lab, 'serializable', 'B');
    await release(lab, 2, 'B', 'onepl-race-release-7b');
    await beginSwitch(admin);
    await admin.query(`set local lock_timeout = '2s'`);
    const passed = await outcome(setSwitch(admin, false, 'A second scientist is here today'));
    await admin.query('rollback');
    await lab.query('commit');
    assert.equal(passed, 'ok', `7: a switch-off during B's open release answered ${passed}`);
    // A's release of chain 1 holds it: the switch-off waits, and succeeds once the release commits.
    await beginLab(lab, 'serializable');
    await release(lab, 1, 'A', 'onepl-race-release-7a');
    await beginSwitch(admin);
    await admin.query(`set local lock_timeout = '300ms'`);
    const held = await outcome(setSwitch(admin, false, 'A second scientist is here today'));
    await admin.query('rollback');
    assert.match(held, /^55P03 /, `7: a switch-off during A's open release answered ${held}`);
    await lab.query('commit');
    await switchCommitted(admin, false, 'A second scientist is here today');
    assert.deepEqual(await released(), ['1 by 2', '2 by 3'], '7: the releases');
    results.push('7 an open release by the person who self-checked blocks a switch-off (55P03), which succeeds after it '
      + 'commits; a second person\'s release blocks none');

    // 8. The switch-off first: committed after the release's snapshot, then open while the release waits on it.
    await switchCommitted(admin, true, 'The second scientist is away today');
    await beginLab(lab, 'serializable');
    await lab.query(`select 1 from lab.results where id = 'b11c0000-0000-4000-8000-000000000013' for update`);
    await switchCommitted(admin, false, 'The second scientist is back today');
    const staleRelease = await outcome(release(lab, 3, 'A', 'onepl-race-release-8a'));
    await lab.query('rollback');
    assert.match(staleRelease, /^40001 /, `8: a stale release answered ${staleRelease}`);
    await beginLab(lab, 'serializable');
    const retriedRelease = await outcome(release(lab, 3, 'A', 'onepl-race-release-8a'));
    await lab.query('rollback');
    assert.equal(retriedRelease, SECOND_PERSON_RELEASE, `8: the retry answered ${retriedRelease}`);
    const waitingRelease = async (enabled, reason, isolation, chain, key) => {
      await beginSwitch(admin); await setSwitch(admin, enabled, reason);
      await beginLab(lab, isolation);
      const pending = outcome(release(lab, chain, 'A', key));
      await waitForLock(monitor, lab.processID);
      await admin.query('commit');
      const answer = await pending;
      await lab.query('rollback');
      return answer;
    };
    await switchCommitted(admin, true, 'The second scientist is away again');
    const waitedOff = await waitingRelease(false, 'The second scientist came back', 'read committed', 3, 'onepl-race-release-8b');
    assert.equal(waitedOff, SECOND_PERSON_RELEASE, `8: a READ COMMITTED release waiting on a switch-off answered ${waitedOff}`);
    await switchCommitted(admin, true, 'The second scientist is off sick');
    const serialOff = await waitingRelease(false, 'The second scientist is well', 'serializable', 3, 'onepl-race-release-8c');
    assert.match(serialOff, /^40001 /, `8: a SERIALIZABLE release waiting on a switch-off answered ${serialOff}`);
    assert.deepEqual(await released(), ['1 by 2', '2 by 3'], '8: nothing more is released');
    await beginLab(lab, 'serializable', 'B');
    await release(lab, 3, 'B', 'onepl-race-release-8d');
    await lab.query('commit');
    assert.deepEqual(await released(), ['1 by 2', '2 by 3', '3 by 3'], '8: B releases it with the switch off');
    results.push('8 a stale SERIALIZABLE release by the person who self-checked fails 40001 and its retry is '
      + 'LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED, as is a READ COMMITTED one waiting on a switch-off (a SERIALIZABLE one: '
      + '40001); a second person then releases');

    // 9. A switch-on first, chain 5 still waiting for its release.
    const waitedOn = await waitingRelease(true, 'The second scientist is on leave', 'read committed', 5, 'onepl-race-release-9a');
    assert.equal(waitedOn, SECOND_PERSON_RELEASE, `9: a READ COMMITTED release waiting on a switch-on answered ${waitedOn}`);
    await switchCommitted(admin, false, 'The second scientist is back early');
    const serialOn = await waitingRelease(true, 'The second scientist left for good', 'serializable', 5, 'onepl-race-release-9b');
    assert.match(serialOn, /^40001 /, `9: a SERIALIZABLE release waiting on a switch-on answered ${serialOn}`);
    await beginLab(lab, 'serializable');
    await release(lab, 5, 'A', 'onepl-race-release-9b');
    await lab.query('commit');
    assert.deepEqual(await released(), ['1 by 2', '2 by 3', '3 by 3', '5 by 2'], '9: the retry releases it');
    results.push('9 a release by the person who self-checked waiting on a switch-on: LAB_RESULT_SECOND_PERSON_RELEASE_REQUIRED '
      + '(READ COMMITTED), or 40001 and its retry accepted (SERIALIZABLE)');
    return results;
  } finally {
    for (const client of [lab, admin, owner, monitor]) await client.end().catch(() => undefined);
  }
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const connectionString = process.env.LAB_ONE_PERSON_RACE_DATABASE_URL;
  if (!connectionString || process.env.LAB_ONE_PERSON_RACE_DISPOSABLE !== 'true') {
    console.error('Set LAB_ONE_PERSON_RACE_DATABASE_URL to a disposable database and LAB_ONE_PERSON_RACE_DISPOSABLE=true');
    process.exit(2);
  }
  try {
    for (const line of await labOnePersonRaceChecks(connectionString)) console.log(`ok ${line}`);
  } catch (error) {
    console.error(`lab one-person race checks failed: ${error instanceof Error ? error.message : String(error)}`);
    process.exit(1);
  }
}

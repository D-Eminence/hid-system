// Called by the disposable full-schema rehearsal (test-patient-evidence-runtime.mjs) with two of its synthetic patients.
//
// The row-level policies ask for each statement whether the patient's session still holds (0083), and answer a statement
// that comes after its end with no rows and no error. An answer read in several statements would then be short and look
// whole. The services' own withPatientTransaction asks once more at the end; here it runs as built, as ehr-api and as
// lab-api, on a restricted login each and with a patient who has rows there, against a session that ends between two
// statements: its time runs out (503), or the patient signs out or renews it in another tab (401). A save is undone with it.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import pg from 'pg';
const require = createRequire(import.meta.url);
const services = {
  ehr: { role: 'hid_ehr_api_runtime', table: 'ehr.encounters', DatabaseService: require('../dist/database/database.service.js').DatabaseService },
  lab: { role: 'hid_lab_api_runtime', table: 'lab.result_releases', DatabaseService: require('../../lab-api/dist/database/database.service.js').DatabaseService },
};
const OUT_OF_TIME = { code: 'PATIENT_TIME_LIMIT_REACHED', status: 503 };
const SESSION_ENDED = { code: 'AUTHENTICATION_REQUIRED', status: 401 };

export async function patientTimeLimitRuntimeChecks({ admin, connection, liveSession, patients }) {
  const checked = [];
  for (const [name, { role, table, DatabaseService }] of Object.entries(services)) {
    const user = `patient_time_limit_${name}`;
    const { account, subject, patient } = patients[name];
    await admin.query(`create role ${user} login inherit nosuperuser nobypassrls password '${connection.password}'; grant ${role} to ${user};`);
    const pool = new pg.Pool({ ...connection, user, max: 1 });
    pool.on('error', () => {});
    try {
      const database = Object.assign(Object.create(DatabaseService.prototype), { pool });
      const run = (session, milliseconds, operation) => database.withPatientTransaction({ subject, accountId: account,
        patientId: patient, sessionId: session, expiresAt: new Date(Date.now() + milliseconds).toISOString() },
      'synthetic-time-limit', operation);
      const end = (session, reason) => admin.query(
        `update auth.sessions set revoked_at=clock_timestamp(),revocation_reason=$2 where id=$1`, [session, reason]);
      const rows = async (client) => (await client.query(
        `select count(*)::int as count from ${table} where patient_id=$1`, [patient])).rows[0].count;
      let seen;
      const readTwice = (session, milliseconds, between) => {
        seen = undefined;
        return run(session, milliseconds, async (client) => {
          const first = await rows(client);
          await between(client);
          seen = [first, await rows(client)];
          return seen;
        });
      };
      const session = await liveSession(account, patient);
      const whole = await readTwice(session, 30_000, async () => {});
      assert.ok(whole[0] > 0 && whole[1] === whole[0], `${name}: within the time, both statements read the same rows`);

      await assert.rejects(readTwice(session, 4_000, (client) => client.query('select pg_sleep(4.2)')), OUT_OF_TIME,
        `${name}: a read that ran out of time is not answered`);
      assert.deepEqual(seen, [whole[0], 0], `${name}: its second statement read nothing and raised nothing`);

      // 'rotated' is what a renewal in another tab leaves on the old session.
      for (const reason of ['logout', 'rotated']) {
        const ended = await liveSession(account, patient);
        await assert.rejects(readTwice(ended, 30_000, () => end(ended, reason)), SESSION_ENDED,
          `${name}: a read during which the session ended (${reason}) is not answered`);
        assert.deepEqual(seen, [whole[0], 0], `${name}: again nothing read and nothing raised (${reason})`);
      }

      if (name === 'ehr') {
        const saved = async () => (await admin.query('select allergies from ehr.patient_reported_health_profiles where patient_id=$1',
          [patient])).rows;
        const before = await saved();
        for (const [milliseconds, afterwards, refused, what] of [
          [30_000, (_client, id) => end(id, 'logout'), SESSION_ENDED, 'the patient signed out'],
          [4_000, (client) => client.query('select pg_sleep(4.2)'), OUT_OF_TIME, 'the time ran out'],
        ]) {
          const another = await liveSession(account, patient);
          await assert.rejects(run(another, milliseconds, async (client) => {
            const written = await client.query('select outcome from ehr.save_my_reported_health_profile($1,$2,$3,$4,$5,$6,$7)',
              [0, null, null, 'Synthetic unsaved allergy', null, null, null]);
            assert.equal(written.rows[0].outcome, 'saved', `the save itself went through before ${what}`);
            await afterwards(client, another);
          }), refused, `a save during which ${what} is not answered as saved`);
          assert.deepEqual(await saved(), before, 'and nothing of it is kept');
        }
      }
      checked.push(name);
    } finally { await pool.end(); }
  }
  console.log(JSON.stringify({ passed: true, patient_time_limit_checks: checked, customer_data: false }));
}

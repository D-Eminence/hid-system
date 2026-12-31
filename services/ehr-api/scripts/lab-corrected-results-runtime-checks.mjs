// Called by the disposable full-schema rehearsal (test-patient-evidence-runtime.mjs) after the work list's checks. All
// records are synthetic copies of the fixture's Lab chain.
//
// Results being corrected, in every state, read exactly as lab-api reads them: a restricted login of
// hid_lab_api_runtime under row-level security, in the consent-backed clinician's staff context. The chart summary's
// read (STAFF_LAB_MARKED_QUERY, corrections=marked) answers the ten newest of the staff query's rows, by their last
// release, and apart from them the ten last released of the results being corrected: one marked row for each whose
// current version is newer than its last released one and no version of which was withdrawn. The progress of a lab request
// (LabWorkItemProgressService) says the same with correctionPending, with resultPending that a test started for it
// still has no released result, and with sampleRejected that the laboratory rejected its sample and waits for no other. A result found through a merge link, a chart with some hundred results, and what must
// stay out are read as well. Each row has the EHR lab request and visit that it answers, null where this reader may not
// see the order or another facility sent it. Last, lab-api's page goes through ehr-api's ChartSummaryService: a result
// whose request, or whose visit, is entered in error keeps its place and its value, and is said to be so.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const { MARKED_READ_LIMIT, MARKED_READ_TIMEOUT_MS, PatientResultsService, STAFF_LAB_MARKED_QUERY,
  STAFF_LAB_QUERY } = require('../../lab-api/dist/lab/patient-results.service.js');
const { LabWorkItemProgressService } = require('../../lab-api/dist/lab/work-item-progress.service.js');
const { ownRecordOnly } = require('../../lab-api/dist/common/patient-record-ids.js');
const { ChartSummaryService } = require('../dist/ehr/chart-summary/chart-summary.service.js');
const { OrderRouteReader } = require('../dist/ehr/order-routes/order-route-reader.js');
const { ClinicalRepository } = require('../dist/ehr/shared/clinical.repository.js');

const FACILITY = '10000000-0000-4000-8000-000000000002';
const OTHER_FACILITY = '10000000-0000-4000-8000-000000000003';
const CLINICIAN = { subject: 'staff:test-clinician', membership: '40000000-0000-4000-8000-000000000001' };
const id = (prefix, n) => `${prefix}000000-0000-4000-8000-${n.toString(16).padStart(12, '0')}`;
/**
 * The chart's patient, a record linked to it by a merge, a patient who gave the clinician no consent, one who is here
 * only because another facility sent a lab request, which this laboratory accepted, one with some hundred results, and
 * one with more than ten of each kind.
 */
const CHART = id('d0', 1), LINKED = id('d0', 2), STRANGER = id('d0', 3), SENT_HERE = id('d0', 4), BUSY = id('d0', 5),
  MIXED = id('d0', 6);
const FIXTURE = { patient: '50000000-0000-4000-8000-000000000001', grant: '70000000-0000-4000-8000-000000000001',
  workItem: 'f1000000-0000-4000-8000-000000000002', test: 'f1000000-0000-4000-8000-000000000006',
  accession: 'f1000000-0000-4000-8000-000000000003', specimen: 'f1000000-0000-4000-8000-000000000005',
  execution: 'f2000000-0000-4000-8000-000000000001', result: 'f2000000-0000-4000-8000-000000000002' };

// One letter for each version of a result: e entered, c checked (verified), r released, x released and then marked
// entered in error, i entered in error without a release. An empty one is a test that was started and has no result.
const STATES = {
  released: 'r', correction_entered: 're', correction_checked: 'rc', correction_released: 'rr',
  corrected_twice_unreleased: 'ree', second_correction_entered: 'rre', error_and_new_version_waiting: 'xe',
  released_then_error: 'x', correction_in_error: 'ri', never_released: 'c', never_released_corrected: 'ee',
  started: '',
};
/** The states that are marked, with the last released version. */
const MARKED = { correction_entered: 1, correction_checked: 1, corrected_twice_unreleased: 1, second_correction_entered: 2 };
/** The states with a withdrawn version: left out of every read, whatever was entered after it. */
const WITHDRAWN = Object.keys(STATES).filter((state) => /[xi]/.test(STATES[state]));
const ROUTE = id('d1', 8);
/** The other released results of the busy chart: more than one page of the staff query. */
const MANY = 300;
/** The results of the chart with both kinds, every third one being corrected, and how many share the time of their release. */
const HUNDRED = 100, AT_ONCE = 11;

/**
 * Requests by the state of their samples alone, with no test started: [n, the state of each sample].
 */
const SAMPLES = [[501, ['rejected']], [502, ['rejected', 'collected']], [503, ['rejected', 'required']],
  [504, ['rejected', 'cancelled', 'entered_in_error']], [505, ['cancelled']], [506, ['rejected', 'rejected']], [507, []]];
const hour = (n) => Date.parse('2026-03-01T08:00:00Z') + n * 3_600_000;
/** When the k-th sample of a request was rejected: the later ones first, so that the answer's time is a choice. */
const rejectedAt = (n, k) => new Date(hour(n) - k * 60_000).toISOString();
const TWO_YEARS_AGO = Date.parse('2024-03-01T08:00:00Z');
/** When a version of a result was released: as `times` says for it, else each result has its own hour. */
const releasedAt = ({ n, times }, version) => new Date(times?.[version - 1] ?? hour(n) + version * 60_000).toISOString();

export async function labCorrectedResultsRuntimeChecks({ admin, connect, password }) {
  const names = Object.keys(STATES).filter((state) => state !== 'started');
  const plan = [
    ...names.map((state, i) => ({ n: i + 1, state, patient: CHART, facility: FACILITY })),
    { n: 101, state: 'released', patient: LINKED, facility: FACILITY },
    { n: 102, state: 'correction_entered', patient: LINKED, facility: FACILITY },
    { n: 201, state: 'correction_entered', patient: STRANGER, facility: FACILITY },
    { n: 202, state: 'correction_entered', patient: CHART, facility: OTHER_FACILITY },
    // One test run on two specimens: one result released, the other being corrected.
    { n: 301, state: 'released', patient: CHART, facility: FACILITY },
    { n: 302, state: 'correction_entered', patient: CHART, facility: FACILITY, sameRequestAs: 301 },
    // The same with the other result not released yet, with none entered yet, and with a second run in the state failed,
    // which the column allows and no laboratory can record (below).
    { n: 303, state: 'released', patient: CHART, facility: FACILITY },
    { n: 304, state: 'never_released', patient: CHART, facility: FACILITY, sameRequestAs: 303 },
    { n: 305, state: 'released', patient: CHART, facility: FACILITY },
    { n: 306, state: 'started', patient: CHART, facility: FACILITY, sameRequestAs: 305 },
    { n: 307, state: 'released', patient: CHART, facility: FACILITY },
    { n: 308, state: 'started', patient: CHART, facility: FACILITY, sameRequestAs: 307, failed: true },
    // Beside the results of the request sent here, older ones of this facility's own requests for the same patient.
    { n: 401, state: 'released', patient: SENT_HERE, facility: FACILITY },
    { n: 402, state: 'released', patient: SENT_HERE, facility: FACILITY, routed: true },
    { n: 403, state: 'correction_entered', patient: SENT_HERE, facility: FACILITY },
    { n: 404, state: 'correction_entered', patient: SENT_HERE, facility: FACILITY, sameRequestAs: 402 },
    // The busy chart. Its newest result has the lowest id and the next one the highest, and the ids of the many say
    // nothing of their times.
    { n: 1000, state: 'released', times: [hour(9009)] },
    { n: 1999, state: 'released', times: [hour(9008)] },
    ...Array.from({ length: MANY }, (_, i) => ({ n: 1001 + i, state: 'released', times: [hour(8000 + (i * 7) % MANY)] })),
    // Released two years ago: one is being corrected now, the other one's correction was released today.
    { n: 1401, state: 'correction_entered', times: [TWO_YEARS_AGO] },
    { n: 1402, state: 'correction_released', times: [TWO_YEARS_AGO, hour(9007)] },
    // Newer than all of them, and marked entered in error: after the release, or a correction of it.
    { n: 1403, state: 'released_then_error', times: [hour(9010)] },
    { n: 1404, state: 'correction_in_error', times: [hour(9010), hour(9010)] },
    // Three released at the same moment.
    ...[1405, 1406, 1407].map((n) => ({ n, state: 'released', times: [hour(9006)] })),
    // Older than those: two requests with one test on two samples each, whose results were released a day apart.
    ...[[1408, 7000], [1409, 7024, 1408], [1410, 7024], [1411, 7000, 1410]].map(([n, at, sameRequestAs]) => ({ n, state: 'released',
      times: [hour(at)], sameRequestAs })),
    ...Array.from({ length: HUNDRED }, (_, i) => ({ n: 2000 + i, state: i % 3 ? 'released' : 'correction_entered', patient: MIXED,
      times: [hour(Math.floor(i / AT_ONCE))] })),
  ].map((item) => ({ patient: BUSY, facility: FACILITY, ...item }));
  const source = Object.fromEntries((await admin.query(`
    select 'grant' as name, to_jsonb(x) as value from identity.consent_grants x where id=$1
    union all select 'patient', to_jsonb(x) from identity.patients x where id=$2
    union all select 'workItem', to_jsonb(x) from lab.work_items x where id=$3
    union all select 'test', to_jsonb(x) from lab.work_item_requested_tests x where id=$4
    union all select 'accession', to_jsonb(x) from lab.accessions x where id=$5
    union all select 'specimen', to_jsonb(x) from lab.specimens x where id=$6
    union all select 'execution', to_jsonb(x) from lab.test_executions x where id=$7
    union all select 'result', to_jsonb(x) from lab.results x where id=$8
    union all select 'first', to_jsonb(x) from lab.result_revisions x where result_id=$8 and version=1
    union all select 'later', to_jsonb(x) from lab.result_revisions x where result_id=$8 and version=2`,
  [FIXTURE.grant, FIXTURE.patient, FIXTURE.workItem, FIXTURE.test, FIXTURE.accession, FIXTURE.specimen, FIXTURE.execution,
    FIXTURE.result])).rows.map((row) => [row.name, row.value]));
  const actor = { by: source.result.created_by, membership: source.result.created_by_membership_id };
  const add = (table, row) => admin.query(`insert into ${table} select (jsonb_populate_record(null::${table}, $1::jsonb)).*`,
    [JSON.stringify(row)]);
  await admin.query('begin');
  try {
    // The states are written as they stand, past the triggers that would take each one through its commands.
    await admin.query('set local session_replication_role = replica');
    for (const [n, patient] of [CHART, LINKED, STRANGER, SENT_HERE, BUSY, MIXED].entries()) {
      await admin.query(`insert into identity.patients(id,hid_code,first_name,last_name,full_name,gender,dob,status)
        values($1,$2,'Synthetic',$3,$3,'female','1990-01-02',$4)`,
      [patient, `HID-CRCT${n + 2}A`, `Correction ${n + 1}`, patient === LINKED ? 'merged' : 'active']);
    }
    for (const [patient, n] of [[CHART, 1], [BUSY, 9], [MIXED, 10]]) {
      await add('identity.consent_grants', { ...source.grant, id: id('d1', n), patient_id: patient, request_id: null });
    }
    await admin.query(`insert into identity.patient_merges(id,facility_id,source_patient_id,target_patient_id,
        requested_by_account_id,requested_by_membership_id,reason,status,request_idempotency_key,request_sha256,
        decided_by_account_id,decided_by_membership_id,decided_at,decision_reason,decision_idempotency_key,
        decision_request_sha256,merged_at,undo_until)
      values($1,$2,$3,$4,$5,$6,'Synthetic duplicate record','merged','synthetic-correction-merge-1',repeat('a',64),$7,$8,
        now(),'Synthetic approval of the link','synthetic-correction-merge-2',repeat('b',64),now(),now()+interval '30 days')`,
    [id('d1', 2), FACILITY, LINKED, CHART, actor.by, actor.membership, id('d1', 3), id('d1', 4)]);
    const accepted = new Date(Date.now() - 86_400_000);
    const route = { id: ROUTE, kind: 'lab_request', patient_id: SENT_HERE, state: 'accepted',
      ordering_organization_id: id('d1', 5), ordering_facility_id: OTHER_FACILITY, source_lab_request_id: id('d3', 402),
      source_encounter_id: source.workItem.source_encounter_id, source_order_version: 1,
      receiving_organization_id: id('d1', 6), receiving_facility_id: FACILITY, sent_by_account_id: actor.by,
      sent_by_membership_id: actor.membership, orderer_account_id: actor.by, orderer_membership_id: actor.membership,
      created_at: accepted, respond_by: new Date(accepted.getTime() + 168 * 3_600_000), requested_at: accepted,
      patient_agreement: 'clinician_attested', attestation_text_version: 'order-route-lab-attestation-v1',
      attested_by_name: 'Synthetic Sender', attested_receiving_facility_name: 'Synthetic Laboratory',
      orderer_name: 'Synthetic Sender', test_display: 'Synthetic test 402', priority: 'routine', accepted_at: accepted,
      accepted_by_account_id: actor.by, accepted_by_membership_id: actor.membership,
      accept_idempotency_key: 'synthetic-corrected-route-2', accept_request_sha256: 'a'.repeat(64),
      lab_work_item_id: id('d2', 402), writes_end_at: new Date(accepted.getTime() + 336 * 3_600_000),
      access_ends_at: new Date(accepted.getTime() + 336 * 3_600_000), idempotency_key: 'synthetic-corrected-route-1',
      request_sha256: 'b'.repeat(64), correlation_id: 'synthetic-corrected-results' };
    await admin.query(`insert into ehr.order_routes(${Object.keys(route).join(',')})
      values(${Object.keys(route).map((_, i) => `$${i + 1}`).join(',')})`, Object.values(route));
    for (const item of plan) {
      const { n, patient, facility } = item;
      const own = { patient_id: patient, facility_id: facility };
      const request = item.sameRequestAs ?? n;
      const key = `corrected-result-${String(n).padStart(6, '0')}`;
      if (request === n) {
        await add('lab.work_items', { ...source.workItem, ...own, id: id('d2', n), source_ehr_order_id: id('d3', n),
          ordering_facility_id: item.routed ? OTHER_FACILITY : facility, order_route_id: item.routed ? ROUTE : null,
          idempotency_key: key });
        await add('lab.work_item_requested_tests', { ...source.test, ...own, id: id('d4', n), work_item_id: id('d2', n),
          name: `Synthetic test ${n}` });
        await add('lab.accessions', { ...source.accession, ...own, id: id('d5', n), work_item_id: id('d2', n),
          accession_number: `CRT-${String(n).padStart(10, '0')}`, idempotency_key: key });
      }
      await add('lab.specimens', { ...source.specimen, ...own, id: id('d6', n), accession_id: id('d5', request),
        requirement_id: id('d7', n), specimen_identifier: `CRT-S-${String(n).padStart(10, '0')}` });
      await add('lab.test_executions', { ...source.execution, ...own, id: id('d8', n), accession_id: id('d5', request),
        specimen_id: id('d6', n), requested_test_id: id('d4', request), idempotency_key: key,
        completed_idempotency_key: `${key}-c`, ...(item.state === 'started' ? { status: item.failed ? 'failed' : 'in_progress',
          completed_at: null, completed_by: null, completed_by_membership_id: null, completed_idempotency_key: null } : {}) });
      const versions = [...STATES[item.state]];
      if (versions.length === 0) continue;
      const result = { result_id: id('d9', n), execution_id: id('d8', n), ...own };
      await add('lab.results', { ...source.result, ...own, id: id('d9', n), execution_id: id('d8', n),
        current_version: versions.length });
      for (const [index, step] of versions.entries()) {
        const version = index + 1;
        await add('lab.result_revisions', { ...(version === 1 ? source.first : { ...source.later, supersedes_version: index,
          correction_reason: `Synthetic correction reason ${version}` }), ...result, id: id('da', n * 8 + version), version,
        numeric_value: 7000 + n + version / 10, unit: `unit-of-version-${version}`, abnormal_flag: 'high',
        reference_range: `range-of-version-${version}`, idempotency_key: `${key}-r${version}` });
        const stage = [id('db', n * 8 + version), ...Object.values(result), version, actor.by, actor.membership,
          releasedAt(item, version), `${key}-${version}`];
        if ('crx'.includes(step)) {
          await admin.query(`insert into lab.result_verifications(id,result_id,execution_id,patient_id,facility_id,result_version,
              verified_by,verified_by_membership_id,verified_at,reason,idempotency_key,request_sha256,correlation_id)
            values($1,$2,$3,$4,$5,$6,$7,$8,$9,'Synthetic verification',$10||'-v',repeat('c',64),$10)`, stage);
        }
        if ('rx'.includes(step)) {
          await admin.query(`insert into lab.result_releases(id,verification_id,result_id,execution_id,patient_id,
              facility_id,result_version,released_by,released_by_membership_id,released_at,reason,idempotency_key,request_sha256,
              correlation_id)
            values($1,$1,$2,$3,$4,$5,$6,$7,$8,$9,'Synthetic release',$10||'-l',repeat('d',64),$10)`, stage);
        }
        if ('xi'.includes(step)) {
          await admin.query(`insert into lab.result_invalidations(id,result_id,execution_id,patient_id,facility_id,result_version,
              disposition,actor_id,actor_membership_id,occurred_at,reason,idempotency_key,request_sha256,correlation_id)
            values($1,$2,$3,$4,$5,$6,'entered_in_error',$7,$8,$9,'Synthetic entered in error',$10||'-i',repeat('e',64),$10)`,
          stage);
        }
      }
    }
    for (const [n, samples] of SAMPLES) {
      const own = { patient_id: CHART, facility_id: FACILITY }, key = `corrected-result-${String(n).padStart(6, '0')}`;
      await add('lab.work_items', { ...source.workItem, ...own, id: id('d2', n), source_ehr_order_id: id('d3', n),
        ordering_facility_id: FACILITY, order_route_id: null, idempotency_key: key });
      await add('lab.work_item_requested_tests', { ...source.test, ...own, id: id('d4', n), work_item_id: id('d2', n),
        name: `Synthetic test ${n}` });
      if (samples.length > 0) await add('lab.accessions', { ...source.accession, ...own, id: id('d5', n), work_item_id: id('d2', n),
        accession_number: `CRT-${String(n).padStart(10, '0')}`, idempotency_key: key });
      for (const [k, status] of samples.entries()) {
        const taken = status === 'required' ? { collected_at: null, collected_by: null, collected_by_membership_id: null } : {};
        const rejected = status === 'rejected' ? { rejected_at: rejectedAt(n, k), rejected_by: actor.by,
          rejected_by_membership_id: actor.membership, rejection_reason: 'Synthetic haemolysed sample' } : {};
        await add('lab.specimens', { ...source.specimen, ...own, id: id('d6', n * 8 + k), accession_id: id('d5', n),
          requirement_id: id('d7', n * 8 + k), specimen_identifier: `CRT-S-${n}-${k}`, status, received_at: null, received_by: null,
          received_by_membership_id: null, receipt_condition: null, ...taken, ...rejected });
      }
    }
    await admin.query('commit');
  } catch (error) { await admin.query('rollback'); throw error; }
  await admin.query(`analyze lab.work_items, lab.work_item_requested_tests, lab.accessions, lab.specimens, lab.test_executions,
    lab.results, lab.result_revisions, lab.result_verifications, lab.result_releases, lab.result_invalidations`);

  await admin.query(`create role lab_corrected_results_test login inherit nosuperuser nobypassrls password '${password}';
    grant hid_lab_api_runtime to lab_corrected_results_test;`);
  const lab = await connect('lab_corrected_results_test');
  await admin.query(`create role lab_corrected_results_ehr_test login inherit nosuperuser nobypassrls password '${password}';
    grant hid_ehr_api_runtime to lab_corrected_results_ehr_test;`);
  const ehr = await connect('lab_corrected_results_ehr_test');
  /** One staff transaction, as lab-api's DatabaseService (or, as `login`, ehr-api's) opens it. */
  const asClinician = async (work, facility = FACILITY, ownWork = '0133', login = lab) => {
    await login.query('begin');
    try {
      await login.query(`select set_config('app.actor_subject',$2,true),set_config('app.facility_id',$1,true),
        set_config('app.membership_id',$3,true),set_config('app.purpose_of_use','direct-care',true),
        set_config('app.correlation_id','synthetic-corrected-results',true),set_config('app.patient_id','',true),
        set_config('app.self_authorized_until','',true),set_config('app.own_facility_work',$4,true),
        set_config('statement_timeout','15000',true)`, [facility, CLINICIAN.subject, CLINICIAN.membership, ownWork]);
      return await work(login);
    } finally { await login.query('rollback'); }
  };
  /**
   * The staff query's rows, page by page: 200 a page, by the last id. They are what the other read is compared with, so
   * PostgreSQL joins in the order of the text: with the few rows here it else begins with every patient's tests.
   */
  const staffRows = async (patient, facility, ownWork) => {
    const rows = [];
    for (let cursor = ''; ;) {
      const answer = (await asClinician(async (client) => {
        await client.query("select set_config('join_collapse_limit','1',true),set_config('jit','off',true)");
        return client.query(STAFF_LAB_QUERY, [patient, cursor]);
      }, facility, ownWork)).rows;
      rows.push(...answer.slice(0, 200));
      if (answer.length <= 200) return rows;
      cursor = rows.at(-1).id;
    }
  };
  /** The chart summary's one read: the rows of each kind as lab-api answers them, and whether there are more. */
  const newest = async (patient, facility, ownWork, sql = STAFF_LAB_MARKED_QUERY) => {
    const started = performance.now();
    const answer = (await asClinician(async (client) => {
      await client.query("select set_config('jit','off',true)");
      return client.query(sql, [patient]);
    }, facility, ownWork)).rows;
    const ms = Math.round(performance.now() - started);
    const [released, corrected] = [false, true].map((kind) => answer.filter((row) => row.beingCorrected === kind));
    assert.equal(released.length + corrected.length, answer.length, 'Every row says which kind it is');
    assert.ok(answer.every((row) => row.beingCorrected === (row.fields.correctionPending === true)), 'A marked row is marked');
    assert.ok([released, corrected].every((rows) => rows.length <= MARKED_READ_LIMIT + 1), 'One row more than are answered');
    return { released: released.slice(0, MARKED_READ_LIMIT), corrected: corrected.slice(0, MARKED_READ_LIMIT),
      moreReleased: released.length > MARKED_READ_LIMIT, moreBeingCorrected: corrected.length > MARKED_READ_LIMIT, ms };
  };
  /** lab-api's one page for the chart summary, as its service builds it from these rows. */
  const pageOf = (patient) => asClinician((client) => PatientResultsService.prototype.markedPage(client, patient))
    .then((answer) => answer.page);
  /** Newest last release first, and of the same moment the highest id first. */
  const inOrder = (rows) => [...rows].sort((a, b) => b.recordedAt - a.recordedAt || (a.id < b.id ? 1 : -1));
  /** A row as the staff query has it. */
  const plain = ({ ehrOrder: _order, beingCorrected: _kind, ...row }) => row;
  const itemOf = (row) => plan.find((item) => id('d9', item.n) === row.id);
  const numbers = (rows) => rows.map((row) => itemOf(row).n);
  /** The results of a chart that are being corrected, last released first, as the plan has them. */
  const planned = (...patients) => inOrder(plan.filter((item) => patients.includes(item.patient) && item.facility === FACILITY
    && item.state in MARKED).map((item) => ({ ...item, id: id('d9', item.n),
    recordedAt: new Date(releasedAt(item, MARKED[item.state])) })));
  /** One read against the staff query's rows and the plan: the newest of each kind, in order, and whether there are more. */
  const check = async (what, ...patients) => {
    const staff = await staffRows(patients[0]);
    const read = await newest(patients[0]);
    assert.ok(!staff.some((row) => row.fields.correctionPending), `${what}: the staff query answers no marked row`);
    assert.deepEqual(read.released.map(plain), inOrder(staff).slice(0, MARKED_READ_LIMIT),
      `${what}: the newest of the staff query's rows, unchanged`);
    assert.equal(read.moreReleased, staff.length > MARKED_READ_LIMIT, `${what}: whether there are more released ones`);
    const corrected = planned(...patients);
    assert.deepEqual(numbers(read.corrected), corrected.slice(0, MARKED_READ_LIMIT).map((item) => item.n),
      `${what}: every result being corrected, and none that was never released or that was withdrawn`);
    assert.equal(read.moreBeingCorrected, corrected.length > MARKED_READ_LIMIT, `${what}: whether there are more being corrected`);
    assert.ok([...read.released, ...read.corrected].every((row) => row.ehrOrder?.id && row.ehrOrder.encounterId),
      `${what}: every order of the chart's own`);
    return { ...read, staff };
  };
  try {
    // Every state, and a linked record's results in their places between the chart's own.
    const chart = await check('The chart', CHART, LINKED);
    assert.deepEqual(chart.released.map((row) => [itemOf(row).n, itemOf(row).state, row.version.split(':')[0], row.fromMergedRecord]),
      [...[307, 305, 303, 301].map((n) => [n, 'released', '1', false]), [101, 'released', '1', true],
        [4, 'correction_released', '2', false], [1, 'released', '1', false]],
      'The released results are those whose current version is released');
    assert.deepEqual(numbers(chart.corrected), [302, 102, 6, 5, 3, 2], 'Each result being corrected, the linked record\'s too');
    for (const row of chart.corrected) {
      const item = itemOf(row);
      const { n, state, patient, sameRequestAs } = item;
      const version = MARKED[state];
      const last = releasedAt(item, version);
      const test = `Synthetic test ${sameRequestAs ?? n}`;
      // These fields and no other: no value, unit, range, flag or reason of any version.
      assert.deepEqual({ ...row, recordedAt: row.recordedAt.toISOString() }, { id: id('d9', n),
        version: `${version}:pending:${id('db', n * 8 + version)}`, title: test, recordedAt: last, effectiveAt: row.effectiveAt,
        patientId: patient, fromMergedRecord: patient === LINKED, beingCorrected: true,
        ehrOrder: { id: id('d3', sameRequestAs ?? n), encounterId: source.workItem.source_encounter_id },
        fields: { test, codeSystem: 'http://loinc.org', code: '718-7', specimen: 'whole blood',
          collectedAt: row.fields.collectedAt, releasedAt: row.fields.releasedAt, correctionPending: true,
          releasedInError: false } }, `${state} (${n})`);
      assert.equal(new Date(row.fields.releasedAt).toISOString(), last, `${state}: its last release`);
      assert.equal(new Date(row.fields.collectedAt).getTime(), row.effectiveAt.getTime(), `${state}: when its sample was taken`);
    }

    // Some hundred results: the newest ones whatever their ids, the corrected one once and at its new release, those of
    // the same moment by id, and nothing that is marked entered in error. A correction of a result released two years
    // ago stands on its own.
    const busy = await check('A busy chart', BUSY);
    assert.ok(busy.staff.length > MANY, 'More than one page of the staff query');
    assert.ok(numbers(busy.staff.slice(0, 200)).every((n) => n < 1201), 'By id, its first page has few of the newest');
    assert.deepEqual(numbers(busy.released).slice(0, 6), [1000, 1999, 1402, 1407, 1406, 1405], 'The newest results of all');
    assert.equal(busy.released[2].version.split(':')[0], '2', 'The corrected result in its new version');
    assert.deepEqual([numbers(busy.corrected), busy.moreReleased, busy.moreBeingCorrected], [[1401], true, false],
      'The correction of an old result, among all the newer ones');
    assert.equal(busy.corrected[0].recordedAt.getTime(), TWO_YEARS_AGO, 'Its last release');

    // More than ten of each kind, and the tenth and the eleventh of each released at the same moment.
    const mixed = await check('Both kinds', MIXED);
    assert.deepEqual([mixed.moreReleased, mixed.moreBeingCorrected], [true, true], 'More of each kind');
    for (const rows of [inOrder(mixed.staff), planned(MIXED)]) {
      assert.equal(rows[MARKED_READ_LIMIT - 1].recordedAt.getTime(), rows[MARKED_READ_LIMIT].recordedAt.getTime(),
        'The limit falls between two of the same moment');
    }

    // No consent, no row; another facility's session, no row; and on a schema without 0175 the chart's own record alone.
    const nothing = { released: [], corrected: [], moreReleased: false, moreBeingCorrected: false };
    for (const [what, patient, facility] of [['a patient without consent', STRANGER], ['another facility\'s session', CHART, OTHER_FACILITY],
      ['another facility\'s session on a busy chart', BUSY, OTHER_FACILITY]]) {
      const { ms: _ms, ...answer } = await newest(patient, facility);
      assert.deepEqual(answer, nothing, `No row, and no word of more: ${what}`);
    }
    const own = await newest(CHART, FACILITY, undefined, ownRecordOnly(STAFF_LAB_MARKED_QUERY));
    for (const kind of ['released', 'corrected']) {
      assert.deepEqual(own[kind], chart[kind].filter((row) => row.patientId === CHART), `Without the merge link: the own results (${kind})`);
    }

    // The clinician is given the laboratory's role as well, with its permission to receive requests, for these reads.
    await admin.query(`insert into auth.account_roles(id,account_id,role_code,scope_type,membership_id,facility_id,grant_reason)
      select $1,account_id,'lab','facility',id,facility_id,'Synthetic laboratory role' from identity.staff_facility_memberships
       where id=$2`, [id('d1', 7), CLINICIAN.membership]);
    // A patient sent here: this laboratory's own orders have their ids, and the order that was sent has none, since its
    // request and visit are the other facility's.
    const both = ({ released, corrected }) => [...released, ...corrected];
    const sentHere = both(await newest(SENT_HERE));
    assert.deepEqual(sentHere.map((row) => [itemOf(row).n, row.beingCorrected, row.ehrOrder?.id ?? null]),
      [[402, false, null], [401, false, id('d3', 401)], [404, true, null], [403, true, id('d3', 403)]],
      'The ids of this laboratory\'s own orders only');
    // The same reader without the laboratory's own-work basis reads every one of these results still, and of their
    // orders only the one that was sent. A hidden order leaves its result as it is, in its place, once, without ids.
    const seen = await asClinician((client) => client.query('select id from lab.work_items where patient_id=$1', [SENT_HERE]),
      FACILITY, '');
    assert.deepEqual(seen.rows, [{ id: id('d2', 402) }], 'This reader sees one of the three orders');
    const hiddenOrders = both(await newest(SENT_HERE, FACILITY, ''));
    assert.deepEqual(hiddenOrders.map((row) => row.ehrOrder), [null, null, null, null], 'No ids of an order that is hidden');
    assert.deepEqual(hiddenOrders.map(plain), sentHere.map(plain), 'The same results, whether or not the order can be read');
    assert.deepEqual(hiddenOrders.filter((row) => !row.beingCorrected).map(plain),
      inOrder(await staffRows(SENT_HERE, FACILITY, '')), 'The released ones as the staff query answers them');
    const sentHerePage = await pageOf(SENT_HERE);
    await admin.query('delete from auth.account_roles where id=$1', [id('d1', 7)]);

    // The progress of each request, one patient at a time and in a batch, by the service itself.
    const service = new LabWorkItemProgressService({ withTransaction: (_context, work) => asClinician(work) },
      { authorize: async () => ({ allowed: true, breakGlass: false }) },
      { recordWithClient: async () => {}, recordRequestedPatientWithClient: async () => {} });
    const context = { facilityId: FACILITY, membershipId: CLINICIAN.membership, purposeOfUse: 'direct-care',
      correlationId: 'synthetic-corrected-results', actor: { subject: CLINICIAN.subject, permissions: [] } };
    const asked = plan.filter((item) => item.n < 1000 && item.sameRequestAs === undefined && item.patient !== SENT_HERE);
    const ids = asked.map((item) => id('d3', item.n));
    const { items } = await service.read(context, { patientId: CHART, sourceEhrOrderIds: ids });
    assert.deepEqual(Object.fromEntries(items.map((item, i) => [`${asked[i].n} ${asked[i].state}`,
      [item.status, item.correctionPending, item.resultPending]])), {
      '1 released': ['results_ready', false, false], '2 correction_entered': ['sample_collected', true, false],
      '3 correction_checked': ['sample_collected', true, false], '4 correction_released': ['results_ready', false, false],
      '5 corrected_twice_unreleased': ['sample_collected', true, false],
      '6 second_correction_entered': ['sample_collected', true, false],
      '7 error_and_new_version_waiting': ['sample_collected', false, false],
      '8 released_then_error': ['sample_collected', false, false], '9 correction_in_error': ['sample_collected', false, false],
      '10 never_released': ['sample_collected', false, true], '11 never_released_corrected': ['sample_collected', false, true],
      '101 released': ['results_ready', false, false], '102 correction_entered': ['sample_collected', true, false],
      '201 correction_entered': ['not_received', false, false], '202 correction_entered': ['not_received', false, false],
      // Two specimens: the test has its result, and the other result of it is being corrected, or is still to come.
      '301 released': ['results_ready', true, false], '303 released': ['results_ready', false, true],
      '305 released': ['results_ready', false, true], '307 released': ['results_ready', false, false],
    }, 'The status as before, with correctionPending and resultPending beside it');
    assert.ok(items.every((item) => item.status !== 'sample_collected' || item.lastResultAt === null));
    assert.ok(items.every((item) => item.sampleRejected === false && item.sampleRejectedAt === null), 'None of these was rejected');
    // A rejected sample counts while no other sample of the request is waited for, taken or received.
    const bySample = await service.read(context, { patientId: CHART, sourceEhrOrderIds: SAMPLES.map(([n]) => id('d3', n)) });
    assert.deepEqual(bySample.items.map((item, i) => [SAMPLES[i][0], item.status, item.sampleRejected, item.sampleRejectedAt]), [
      [501, 'received', true, rejectedAt(501, 0)], [502, 'sample_collected', false, null], [503, 'received', false, null],
      [504, 'received', true, rejectedAt(504, 0)], [505, 'received', false, null], [506, 'received', true, rejectedAt(506, 0)],
      [507, 'received', false, null]], 'The mark of a rejected sample, beside the unchanged status');
    // To a caller that reads it, the withdrawn ones say so, in place of that status and beside the marks; no other does.
    assert.deepEqual((await service.read(context, { patientId: CHART, sourceEhrOrderIds: ids }, true)).items,
      items.map((item, i) => (WITHDRAWN.includes(asked[i].state) && item.status !== 'not_received'
        ? { ...item, status: 'result_withdrawn', withdrawn: true } : item)), 'The same, with the withdrawn results named');
    // A started test can only be completed, so none of the laboratory's own gets into the column's two other states.
    const end = async (status) => {
      await admin.query('begin');
      try {
        await admin.query("select set_config('app.facility_id',$1,true)", [FACILITY]);
        return (await admin.query(`update lab.test_executions set status=$2, row_version=row_version+1, completed_at=started_at,
          completed_by=started_by, completed_by_membership_id=started_by_membership_id, completed_idempotency_key=$3,
          completed_request_sha256=repeat('f',64) where id=$1`, [id('d8', 306), status, `corrected-result-end-${status}`])).rowCount;
      } finally { await admin.query('rollback'); }
    };
    assert.equal(await end('completed'), 1);
    for (const status of ['failed', 'cancelled', 'in_progress']) {
      await assert.rejects(end(status), { code: '23514', message: 'Illegal or stale execution transition' }, status);
    }
    // The time of a request's result is that of its last release, whichever of its results that is.
    const apart = await service.read(context, { patientId: BUSY, sourceEhrOrderIds: [id('d3', 1408), id('d3', 1410)] });
    assert.deepEqual(apart.items.map((item) => [item.status, item.lastResultAt, item.resultPending]),
      Array(2).fill(['results_ready', new Date(hour(7024)).toISOString(), false]), 'Two results released a day apart');
    const batch = await service.readBatch(context, { patients: [{ patientId: CHART, sourceEhrOrderIds: ids }] });
    assert.deepEqual(batch.patients, [{ patientId: CHART, outcome: 'answered', items }], 'The batch form answers the same');
    const hundred = plan.filter((item) => item.patient === MIXED).map((item) => id('d3', item.n));
    const started = performance.now();
    const answered = (await service.read(context, { patientId: MIXED, sourceEhrOrderIds: hundred })).items;
    const progressMs = Math.round(performance.now() - started);
    assert.equal(answered.filter((item) => item.correctionPending).length, 34,
      'Every third of a hundred requests is being corrected');

    // The chart itself: lab-api's own page, read as that role, through ehr-api's service, which reads the requests as
    // its own role. Each request is written directly in its state. Lab's rows stay as they are.
    const visits = { usual: id('d1', 20), error: id('d1', 21), linked: id('d1', 22), linkedError: id('d1', 23), other: id('d1', 24) };
    /** [the results' request, its visit, its status]; a result of 301 is released and one is being corrected. */
    const requests = [[1, 'usual', 'entered_in_error'], [4, 'error', 'completed'], [301, 'error', 'entered_in_error'],
      [101, 'linked', 'entered_in_error'], [2, 'usual', 'entered_in_error'], [3, 'error', 'completed'], [102, 'linkedError', 'completed'],
      [303, 'usual', 'completed'], [5, 'usual', 'completed'], [402, 'other', 'entered_in_error']];
    const facilityOf = (name) => (name === 'other' ? OTHER_FACILITY : FACILITY);
    const patientOf = (name) => (name === 'other' ? SENT_HERE : name.startsWith('linked') ? LINKED : CHART);
    const insert = (table, row) => admin.query(`insert into ${table}(${Object.keys(row).join(',')})
      values(${Object.keys(row).map((_, i) => `$${i + 1}`).join(',')})`, Object.values(row));
    await admin.query('begin');
    try {
      await admin.query('set local session_replication_role = replica');
      const writer = { created_by: actor.by, created_by_membership_id: actor.membership };
      // The chart of the patient whose requests were sent here is read with a consent of its own.
      await add('identity.consent_grants', { ...source.grant, id: id('d1', 11), patient_id: SENT_HERE, request_id: null });
      for (const [name, visitId] of Object.entries(visits)) {
        await insert('ehr.encounters', { id: visitId, patient_id: patientOf(name), facility_id: facilityOf(name), ...writer,
          encounter_type: 'ambulatory', status: /error/i.test(name) ? 'entered_in_error' : 'in_progress',
          started_at: new Date(hour(0)), chief_complaint: 'Synthetic visit' });
      }
      for (const [n, name, status] of requests) {
        await insert('ehr.lab_requests', { id: id('d3', n), encounter_id: visits[name], patient_id: patientOf(name),
          facility_id: facilityOf(name), ...writer, test_display: `Synthetic test ${n}`, status });
        await admin.query('update lab.work_items set source_encounter_id=$2 where source_ehr_order_id=$1', [id('d3', n), visits[name]]);
      }
      await admin.query('commit');
    } catch (error) { await admin.query('rollback'); throw error; }
    /** The chart's answer over Lab's page to a reader with these permissions. */
    const throughChart = async (patient, page, permissions) => {
      const database = { withTransaction: (_context, work) => asClinician(work, FACILITY, '', ehr) };
      const repository = new ClinicalRepository(database, { record: async () => {}, recordWithClient: async () => {} },
        { authorize: async () => ({ allowed: true, breakGlass: false }) });
      const none = async () => new Map();
      const chartService = new ChartSummaryService(repository, {}, { staffReleasedResults: async () => page },
        { pharmacy: none, lab: none }, new OrderRouteReader(database));
      const { sections } = await chartService.read({ ...context, actor: { ...context.actor, permissions } }, patient);
      return sections.recentResults;
    };
    const said = (item) => [numbers([item])[0], item.requestInError ?? null, item.labRequestId ?? null, item.encounterId ?? null];
    const openIds = (n) => [n, null, id('d3', n), visits.usual];
    for (const permissions of [['ehr.lab-request.read', 'lab.result.released.read'], ['ehr.encounter.read', 'lab.result.released.read']]) {
      const mayOpen = permissions[0] === 'ehr.lab-request.read';
      const opened = (n) => (mayOpen ? openIds(n) : [n, null, null, null]);
      const page = await pageOf(CHART);
      const { items, beingCorrected, complete } = await throughChart(CHART, page, permissions);
      assert.deepEqual(items.map(said), [[307, null, null, null], [305, null, null, null], opened(303), [301, true, null, null],
        [101, true, null, null], [4, true, null, null], [1, true, null, null]], 'The released results, in Lab\'s order');
      assert.deepEqual(beingCorrected.items.map(said), [[302, true, null, null], [102, true, null, null],
        [6, null, null, null], opened(5), [3, true, null, null], [2, true, null, null]], 'And those being corrected');
      assert.equal(complete, true);
      // Nothing of a result is held back or changed for the mark.
      const released = page.records.filter((row) => row.fields.correctionPending !== true);
      assert.deepEqual(items.map((item) => [item.id, item.title, item.recordedAt, item.fields]),
        released.map((row) => [row.id, row.title, row.recordedAt, row.fields]));
      assert.ok(items.every((item) => item.fields.numericValue !== undefined), 'Every released result has its value');
      // The request that another facility sent is in error there: this facility's rows say nothing of it.
      const sent = await throughChart(SENT_HERE, sentHerePage, permissions);
      assert.deepEqual(sent.items.map(said).filter(([n]) => n === 402), [[402, null, null, null]]);
    }

    // A read that is held up stops just before the chart summary stops waiting for it, with a code of its own (a planned
    // stop, no crash), and this one has no audit row that says it was read.
    // The limit ends with its transaction: the connection keeps its own, and a read without the value is not changed.
    const rows = [];
    const results = Object.assign(Object.create(PatientResultsService.prototype), {
      identity: { authorizeStaffRecordRead: async (patientId) => ({ allowed: true, breakGlass: false, patientId,
        facilityId: FACILITY, membershipId: CLINICIAN.membership }) },
      database: { withTransaction: (_context, work) => asClinician(work) },
      audit: { recordWithClient: async (client, row) => {
        rows.push([row.outcome, (await client.query("select current_setting('statement_timeout') as limit")).rows[0].limit]);
      } },
    });
    const facility = { facilityId: FACILITY, membershipId: CLINICIAN.membership };
    const ask = (corrections) => results.readStaff({ ...facility, facility, correlationId: 'synthetic-corrected-results',
      header: (name) => ({ 'x-purpose-of-use': 'direct-care', cookie: 'synthetic-session' })[name], actor: { ...facility, kind: 'staff',
        subject: CLINICIAN.subject, sessionId: 'synthetic-session', permissions: ['lab.result.released.read'], facility } },
    CHART, '', corrections);
    await lab.query('set statement_timeout = 15000');
    await admin.query('begin');
    await admin.query('lock table lab.results in access exclusive mode');
    const held = performance.now();
    try {
      await assert.rejects(ask('marked'), (error) => {
        assert.deepEqual([error.getStatus?.(), error.code, error.cause?.code], [503, 'RELEASED_RESULTS_TOO_SLOW', '57014']);
        return true;
      });
    } finally { await admin.query('rollback'); }
    const stoppedMs = Math.round(performance.now() - held);
    assert.ok(stoppedMs >= MARKED_READ_TIMEOUT_MS && stoppedMs < MARKED_READ_TIMEOUT_MS + 2_000, `Stopped after ${stoppedMs} ms`);
    assert.deepEqual(rows, [], 'No audit row says that the results were read');
    const ownLimit = async (when) => assert.equal((await lab.query('show statement_timeout')).rows[0].statement_timeout, '15s',
      `The connection's own limit is back after ${when}`);
    await ownLimit('a read that was stopped');
    await ask();
    assert.equal((await ask('marked')).records.length, chart.released.length + chart.corrected.length, 'The same connection reads on');
    await ownLimit('one that ended well');
    assert.deepEqual(rows, [['success', '15s'], ['success', `${MARKED_READ_TIMEOUT_MS}ms`]], 'The limit is the marked read\'s alone');
    return { results: plan.filter((item) => item.patient === BUSY).length, newestMs: busy.ms, progressOf100Ms: progressMs };
  } finally { await lab.end(); await ehr.end(); }
}

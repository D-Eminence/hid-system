// Called by the disposable full-schema rehearsal (test-patient-evidence-runtime.mjs) after the work list's checks. All
// records are synthetic copies of the fixture's Lab chain.
//
// Results being corrected, in every state, read exactly as lab-api reads them: a restricted login of
// hid_lab_api_runtime under row-level security, in the consent-backed clinician's staff context. The chart summary's
// read (STAFF_LAB_MARKED_QUERY, corrections=marked) answers what the staff query answers and, beside it, one marked row
// for each result whose current version is newer than its last released one and not marked entered in error. The
// progress of a lab request (LabWorkItemProgressService) says the same with correctionPending, and with resultPending
// that a test started for it still has no released result. A result found through
// a merge link, more than one page, and what must stay out are read as well. Each row has the EHR lab request and visit
// that it answers, null where this reader may not see the order or another facility sent it.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const { STAFF_LAB_MARKED_QUERY, STAFF_LAB_QUERY } = require('../../lab-api/dist/lab/patient-results.service.js');
const { LabWorkItemProgressService } = require('../../lab-api/dist/lab/work-item-progress.service.js');
const { ownRecordOnly } = require('../../lab-api/dist/common/patient-record-ids.js');

const FACILITY = '10000000-0000-4000-8000-000000000002';
const OTHER_FACILITY = '10000000-0000-4000-8000-000000000003';
const CLINICIAN = { subject: 'staff:test-clinician', membership: '40000000-0000-4000-8000-000000000001' };
const id = (prefix, n) => `${prefix}000000-0000-4000-8000-${n.toString(16).padStart(12, '0')}`;
/**
 * The chart's patient, a record linked to it by a merge, a patient who gave the clinician no consent, and one who is
 * here only because another facility sent a lab request, which this laboratory accepted.
 */
const CHART = id('d0', 1), LINKED = id('d0', 2), STRANGER = id('d0', 3), SENT_HERE = id('d0', 4);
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
const MARKED = { correction_entered: 1, correction_checked: 1, corrected_twice_unreleased: 1, second_correction_entered: 2,
  error_and_new_version_waiting: 1 };
const ANSWERED_AS_RELEASED = ['released', 'correction_released'];
const ROUTE = id('d1', 8);
/** Results of the busy part of the chart, every third one being corrected: more than one page of 200. */
const MANY = 230;

const releasedAt = (n, version) => new Date(Date.parse('2026-03-01T08:00:00Z') + n * 3_600_000 + version * 60_000).toISOString();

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
    // The same with the other result not released yet, with none entered yet, and with a second run that failed.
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
    ...Array.from({ length: MANY }, (_, i) => ({ n: 1001 + i, state: i % 3 ? 'released' : 'correction_entered', patient: CHART,
      facility: FACILITY })),
  ];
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
    for (const [n, patient] of [CHART, LINKED, STRANGER, SENT_HERE].entries()) {
      await admin.query(`insert into identity.patients(id,hid_code,first_name,last_name,full_name,gender,dob,status)
        values($1,$2,'Synthetic',$3,$3,'female','1990-01-02',$4)`,
      [patient, `HID-CRCT${n + 2}A`, `Correction ${n + 1}`, patient === LINKED ? 'merged' : 'active']);
    }
    await add('identity.consent_grants', { ...source.grant, id: id('d1', 1), patient_id: CHART, request_id: null });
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
          releasedAt(n, version), `${key}-${version}`];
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
    await admin.query('commit');
  } catch (error) { await admin.query('rollback'); throw error; }
  await admin.query(`analyze lab.work_items, lab.work_item_requested_tests, lab.accessions, lab.specimens, lab.test_executions,
    lab.results, lab.result_revisions, lab.result_verifications, lab.result_releases, lab.result_invalidations`);

  await admin.query(`create role lab_corrected_results_test login inherit nosuperuser nobypassrls password '${password}';
    grant hid_lab_api_runtime to lab_corrected_results_test;`);
  const lab = await connect('lab_corrected_results_test');
  /** One staff transaction, as lab-api's DatabaseService opens it. */
  const asClinician = async (work, facility = FACILITY, ownWork = '0133') => {
    await lab.query('begin');
    try {
      await lab.query(`select set_config('app.actor_subject',$2,true),set_config('app.facility_id',$1,true),
        set_config('app.membership_id',$3,true),set_config('app.purpose_of_use','direct-care',true),
        set_config('app.correlation_id','synthetic-corrected-results',true),set_config('app.patient_id','',true),
        set_config('app.self_authorized_until','',true),set_config('app.own_facility_work',$4,true),
        set_config('statement_timeout','15000',true)`, [facility, CLINICIAN.subject, CLINICIAN.membership, ownWork]);
      return await work(lab);
    } finally { await lab.query('rollback'); }
  };
  /** Every page of 200, by the last id, as ehr-api follows the cursor. */
  const pages = async (sql, patient, facility, ownWork) => {
    const rows = []; const sizes = []; let cursor = ''; let slowest = 0;
    for (;;) {
      const started = performance.now();
      const answer = (await asClinician((client) => client.query(sql, [patient, cursor]), facility, ownWork)).rows;
      slowest = Math.max(slowest, Math.round(performance.now() - started));
      const page = answer.slice(0, 200);
      rows.push(...page); sizes.push(page.length);
      if (answer.length <= 200) return { rows, sizes, slowest };
      cursor = page.at(-1).id;
    }
  };
  const isMarked = (row) => row.fields.correctionPending === true;
  try {
    const today = await pages(STAFF_LAB_QUERY, CHART);
    const marked = await pages(STAFF_LAB_MARKED_QUERY, CHART);
    // What the staff query answers is answered unchanged, whatever else the page holds.
    assert.deepEqual(marked.rows.filter((row) => !isMarked(row)).map(({ ehrOrder: _order, ...row }) => row), today.rows,
      'The released rows are those of the staff query, unchanged');
    assert.ok(!today.rows.some(isMarked), 'The staff query answers no marked row');
    const few = (rows) => rows.filter((row) => plan.some((item) => item.n < 1000 && id('d9', item.n) === row.id));
    const nameOf = (row) => plan.find((item) => id('d9', item.n) === row.id);
    assert.deepEqual(few(today.rows).map((row) => [nameOf(row).n, nameOf(row).state, row.version.split(':')[0],
      row.fromMergedRecord]), [[1, 'released', '1', false], [4, 'correction_released', '2', false], [101, 'released', '1', true],
      ...[301, 303, 305, 307].map((n) => [n, 'released', '1', false])],
    'The released results are those whose current version is released');
    const readable = plan.filter((item) => [CHART, LINKED].includes(item.patient) && item.facility === FACILITY);
    const expected = readable.filter((item) => item.n < 1000 && item.state in MARKED);
    assert.deepEqual(few(marked.rows).filter(isMarked).map((row) => row.id), expected.map((item) => id('d9', item.n)),
      'Every result being corrected is marked, and none that was never released or whose newest version is in error');
    for (const row of marked.rows.filter(isMarked)) {
      const { n, state, patient, sameRequestAs } = nameOf(row);
      const version = MARKED[state];
      const last = releasedAt(n, version);
      const test = `Synthetic test ${sameRequestAs ?? n}`;
      // These fields and no other: no value, unit, range, flag or reason of any version.
      assert.deepEqual({ ...row, recordedAt: row.recordedAt.toISOString() }, { id: id('d9', n),
        version: `${version}:pending:${id('db', n * 8 + version)}`, title: test, recordedAt: last, effectiveAt: row.effectiveAt,
        patientId: patient, fromMergedRecord: patient === LINKED,
        ehrOrder: { id: id('d3', sameRequestAs ?? n), encounterId: source.workItem.source_encounter_id },
        fields: { test, codeSystem: 'http://loinc.org', code: '718-7', specimen: 'whole blood',
          collectedAt: row.fields.collectedAt, releasedAt: row.fields.releasedAt, correctionPending: true,
          releasedInError: state === 'error_and_new_version_waiting' } }, `${state} (${n})`);
      assert.equal(new Date(row.fields.releasedAt).toISOString(), last, `${state}: its last release`);
      assert.equal(new Date(row.fields.collectedAt).getTime(), row.effectiveAt.getTime(), `${state}: when its sample was taken`);
    }
    // Paging: both kinds together, in id order, none lost and none twice.
    const visible = readable.filter((item) => item.state in MARKED || ANSWERED_AS_RELEASED.includes(item.state));
    assert.deepEqual(marked.rows.map((row) => row.id), visible.map((item) => id('d9', item.n)),
      'Every page together, once each, in order');
    assert.deepEqual(marked.sizes, [200, visible.length - 200], 'More than one page');
    const firstPage = marked.rows.slice(0, 200).filter(isMarked).length;
    assert.ok(firstPage > 0 && firstPage < marked.rows.filter(isMarked).length, 'Marked rows on both pages');

    assert.ok(marked.rows.every((row) => row.ehrOrder?.id && row.ehrOrder.encounterId), 'Every order of the chart\'s own');

    // No consent, no row; another facility's session, no row; and on a schema without 0175 the chart's own record alone.
    assert.equal((await pages(STAFF_LAB_MARKED_QUERY, STRANGER)).rows.length, 0, 'No marked row of a patient without consent');
    assert.equal((await pages(STAFF_LAB_MARKED_QUERY, CHART, OTHER_FACILITY)).rows.length, 0,
      'No marked row in another facility\'s session');
    const own = await pages(ownRecordOnly(STAFF_LAB_MARKED_QUERY), CHART);
    assert.deepEqual(own.rows, marked.rows.filter((row) => row.patientId === CHART), 'Without the merge link: the own results');

    // The clinician is given the laboratory's role as well, with its permission to receive requests, for these reads.
    await admin.query(`insert into auth.account_roles(id,account_id,role_code,scope_type,membership_id,facility_id,grant_reason)
      select $1,account_id,'lab','facility',id,facility_id,'Synthetic laboratory role' from identity.staff_facility_memberships
       where id=$2`, [id('d1', 7), CLINICIAN.membership]);
    // A patient sent here: this laboratory's own orders have their ids, and the order that was sent has none, since its
    // request and visit are the other facility's.
    const withoutOrder = (rows) => rows.map(({ ehrOrder: _order, ...row }) => row);
    const sentHere = (await pages(STAFF_LAB_MARKED_QUERY, SENT_HERE)).rows;
    assert.deepEqual(sentHere.map((row) => [nameOf(row).n, isMarked(row), row.ehrOrder?.id ?? null]),
      [[401, false, id('d3', 401)], [402, false, null], [403, true, id('d3', 403)], [404, true, null]],
      'The ids of this laboratory\'s own orders only');
    // The same reader without the laboratory's own-work basis reads every one of these results still, and of their
    // orders only the one that was sent. A hidden order leaves its result as it is, in its place, once, without ids.
    const seen = await asClinician((client) => client.query('select id from lab.work_items where patient_id=$1', [SENT_HERE]),
      FACILITY, '');
    assert.deepEqual(seen.rows, [{ id: id('d2', 402) }], 'This reader sees one of the three orders');
    const hiddenOrders = (await pages(STAFF_LAB_MARKED_QUERY, SENT_HERE, FACILITY, '')).rows;
    assert.deepEqual(hiddenOrders.map((row) => row.ehrOrder), [null, null, null, null], 'No ids of an order that is hidden');
    assert.deepEqual(withoutOrder(hiddenOrders), withoutOrder(sentHere), 'The same results, whether or not the order can be read');
    assert.deepEqual(withoutOrder(hiddenOrders.filter((row) => !isMarked(row))),
      (await pages(STAFF_LAB_QUERY, SENT_HERE, FACILITY, '')).rows, 'The released ones as the staff query answers them');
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
      '7 error_and_new_version_waiting': ['sample_collected', true, false],
      '8 released_then_error': ['sample_collected', false, false], '9 correction_in_error': ['sample_collected', false, false],
      '10 never_released': ['sample_collected', false, true], '11 never_released_corrected': ['sample_collected', false, true],
      '101 released': ['results_ready', false, false], '102 correction_entered': ['sample_collected', true, false],
      '201 correction_entered': ['not_received', false, false], '202 correction_entered': ['not_received', false, false],
      // Two specimens: the test has its result, and the other result of it is being corrected, or is still to come.
      '301 released': ['results_ready', true, false], '303 released': ['results_ready', false, true],
      '305 released': ['results_ready', false, true], '307 released': ['results_ready', false, false],
    }, 'The status as before, with correctionPending and resultPending beside it');
    assert.ok(items.every((item) => item.status !== 'sample_collected' || item.lastResultAt === null));
    const batch = await service.readBatch(context, { patients: [{ patientId: CHART, sourceEhrOrderIds: ids }] });
    assert.deepEqual(batch.patients, [{ patientId: CHART, outcome: 'answered', items }], 'The batch form answers the same');
    const hundred = plan.filter((item) => item.n > 1000).slice(0, 100).map((item) => id('d3', item.n));
    const started = performance.now();
    const answered = (await service.read(context, { patientId: CHART, sourceEhrOrderIds: hundred })).items;
    const progressMs = Math.round(performance.now() - started);
    assert.equal(answered.filter((item) => item.correctionPending).length, 34,
      'Every third of a hundred requests is being corrected');
    return { rows: marked.rows.length, marked: marked.rows.filter(isMarked).length, pageMs: marked.slowest,
      staffQueryPageMs: today.slowest, progressOf100Ms: progressMs };
  } finally { await lab.end(); }
}

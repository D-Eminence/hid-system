// Called by the disposable full-schema rehearsal (test-patient-evidence-runtime.mjs) after the laboratory's checks. All
// records are synthetic.
//
// The chart summary's own statements on real PostgreSQL, through ChartSummaryService itself, as ehr-api reads them: a
// restricted login of hid_ehr_api_runtime under row-level security, in the consent-backed clinician's staff context. The
// transactions and the audit rows are those of DatabaseService and AuditService. Only the other services (Identity, Lab,
// the pharmacy) are stand-ins.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const { AuditService } = require('../dist/audit/audit.service.js');
const { DatabaseService } = require('../dist/database/database.service.js');
const { CHART_LIMITS, ChartSummaryService,
  RESULT_REQUESTS_IN_ERROR_SQL } = require('../dist/ehr/chart-summary/chart-summary.service.js');
const { addLength } = require('../dist/ehr/chart-summary/prescribed-time.js');
const { lagosCalendarDate } = require('../dist/ehr/encounters/lagos-day.js');
const { OrderRouteReader } = require('../dist/ehr/order-routes/order-route-reader.js');
const { ClinicalRepository } = require('../dist/ehr/shared/clinical.repository.js');

const FACILITY = '10000000-0000-4000-8000-000000000002';
const OTHER_FACILITY = '10000000-0000-4000-8000-000000000003';
/** The clinician works at both facilities, with a membership for each. */
const MEMBERSHIP = { [FACILITY]: '40000000-0000-4000-8000-000000000001', [OTHER_FACILITY]: '40000000-0000-4000-8000-000000000002' };
const CLINICIAN = { account: '20000000-0000-4000-8000-000000000001', subject: 'staff:test-clinician' };
const GRANT = '70000000-0000-4000-8000-000000000001';
const id = (prefix, n) => `${prefix}000000-0000-4000-8000-${n.toString(16).padStart(12, '0')}`;
/** The chart's patient, a record linked to it by a merge, and a patient who gave the clinician no consent. */
const CHART = id('e0', 1), LINKED = id('e0', 2), STRANGER = id('e0', 3);
const DAY = 86_400_000;
/** Closed lab requests of the chart: more than are read for the results' own requests. */
const CLOSED = 230;

export async function chartSummaryRuntimeChecks({ admin, connect, password }) {
  const now = Date.now();
  const daysAgo = (days) => new Date(now - days * DAY);
  /** Rows written as they stand (old times included), past the triggers that would stamp them with this moment. */
  const seed = async (work) => {
    await admin.query('begin');
    try {
      await admin.query('set local session_replication_role = replica');
      await work();
      await admin.query('commit');
    } catch (error) { await admin.query('rollback'); throw error; }
  };
  const add = (table, row) => {
    const names = Object.keys(row);
    return admin.query(`insert into ${table}(${names.join(',')}) values(${names.map((_, i) => `$${i + 1}`).join(',')})`,
      Object.values(row));
  };
  const written = { facility_id: FACILITY, created_by: CLINICIAN.account, created_by_membership_id: MEMBERSHIP[FACILITY] };
  const visit = (visitId, patient, extra = {}) => add('ehr.encounters', { id: visitId, patient_id: patient, ...written,
    encounter_type: 'ambulatory', status: 'in_progress', started_at: daysAgo(1), chief_complaint: 'Synthetic visit', ...extra });
  const medicine = (medicineId, visitId, patient, at, extra = {}) => add('ehr.prescriptions', { id: medicineId, encounter_id: visitId,
    patient_id: patient, ...written, medication_display: `Synthetic medicine ${medicineId.slice(-4)}`, frequency: 'twice a day',
    instructions: 'Synthetic instructions', status: 'active', created_at: at, updated_at: at, ...extra });

  await seed(async () => {
    for (const [n, patient] of [CHART, LINKED, STRANGER].entries()) {
      await add('identity.patients', { id: patient, hid_code: `HID-CHSM${n + 2}A`, first_name: 'Synthetic',
        last_name: `Chart ${n + 1}`, full_name: `Synthetic Chart ${n + 1}`, gender: 'female', dob: '1990-01-02',
        status: patient === LINKED ? 'merged' : 'active' });
    }
    for (const [n, facility] of [FACILITY, OTHER_FACILITY].entries()) {
      await admin.query(`insert into identity.consent_grants
        select (jsonb_populate_record(null::identity.consent_grants, to_jsonb(g) || $2::jsonb)).*
          from identity.consent_grants g where g.id = $1`, [GRANT, JSON.stringify({ id: id('e1', n + 1), patient_id: CHART,
        request_id: null, facility_id: facility, membership_id: MEMBERSHIP[facility] })]);
    }
    await add('identity.patient_merges', { id: id('e1', 9), facility_id: FACILITY, source_patient_id: LINKED,
      target_patient_id: CHART, requested_by_account_id: CLINICIAN.account, requested_by_membership_id: MEMBERSHIP[FACILITY],
      reason: 'Synthetic duplicate record', status: 'merged', request_idempotency_key: 'synthetic-chart-merge-0001',
      request_sha256: 'a'.repeat(64), decided_by_account_id: id('e1', 10), decided_by_membership_id: id('e1', 11),
      decided_at: daysAgo(2), decision_reason: 'Synthetic approval of the link',
      decision_idempotency_key: 'synthetic-chart-merge-0002', decision_request_sha256: 'b'.repeat(64), merged_at: daysAgo(2),
      undo_until: daysAgo(-28) });
    await visit(id('e2', 1), CHART);
  });

  await admin.query(`create role chart_summary_test login inherit nosuperuser nobypassrls password '${password}';
    grant hid_ehr_api_runtime to chart_summary_test;`);
  const ehr = await connect('chart_summary_test');
  await ehr.query('set statement_timeout = 15000');
  /** ehr-api's own DatabaseService, with this one login as its pool: the level, the staff context and the retry are its. */
  const databaseOver = (query) => Object.assign(Object.create(DatabaseService.prototype),
    { pool: { query, connect: async () => ({ query, release: () => {} }) } });
  const { rows: facilities } = await admin.query('select id, organization_id as "organizationId" from identity.facilities');
  const organizationOf = (facility) => facilities.find((row) => row.id === facility).organizationId;
  const contextOf = ({ facility = FACILITY, purpose = 'direct-care', permissions = [], correlationId = 'synthetic-chart-summary' }) =>
    ({ facilityId: facility, membershipId: MEMBERSHIP[facility], purposeOfUse: purpose, correlationId,
      actor: { subject: CLINICIAN.subject, accountId: CLINICIAN.account, permissions,
        facility: { organizationId: organizationOf(facility) } } });
  /** What the audit says of one chart that was asked for. */
  const auditOf = async (correlationId) => (await admin.query(`select outcome, action, details from audit.events
    where correlation_id = $1 order by sequence_id`, [correlationId])).rows;
  let charts = 0;
  const PERMISSIONS = ['ehr.encounter.read', 'ehr.diagnosis.read', 'ehr.prescription.read', 'ehr.lab-request.read',
    'ehr.vital.read', 'ehr.note.read'];
  /**
   * The chart summary's answer, its audit rows as they are stored, and how many transactions it took; `pharmacy` answers
   * each medicine's own progress, `results` is Lab's page. `meanwhile` is what others do while it is read: [the table whose
   * first read it comes before, the work].
   */
  const chart = async (patient, { permissions = PERMISSIONS, pharmacy = () => 'not_received', facility = FACILITY,
    results = [], purpose = 'direct-care', meanwhile = [], correlationId = `synthetic-chart-${++charts}` } = {}) => {
    const waiting = [...meanwhile];
    let transactions = 0;
    const database = databaseOver(async (sql, values) => {
      if (sql === 'BEGIN') transactions += 1;
      while (waiting.length > 0 && sql.includes(`from ${waiting[0][0]}`)) await waiting.shift()[1]();
      return ehr.query(sql, values);
    });
    const repository = new ClinicalRepository(database, new AuditService(database),
      { authorize: async () => ({ allowed: true, breakGlass: purpose === 'emergency' }) });
    const nothing = { receivedAt: null, acceptedAt: null, dispensedAt: null, reversedAt: null };
    const lab = { staffReleasedResults: async () => ({ records: results, nextCursor: null, corrections: 'marked',
      moreReleased: false, moreBeingCorrected: false }) };
    const service = new ChartSummaryService(repository, {}, lab, {
      pharmacy: async (_context, _patient, items) => new Map(items.map((item) => [item.id, { ...nothing,
        ...[pharmacy(item)].map((own) => (typeof own === 'string' ? { status: own } : own))[0] }])),
      lab: async (_context, _patient, items) => new Map(items.map((item) => [item.id, { status: 'received', receivedAt: null,
        collectedAt: null, lastResultAt: null, correctionPending: false, resultPending: false, sampleRejected: false,
        sampleRejectedAt: null }])),
    }, new OrderRouteReader(database));
    const answer = await service.read(contextOf({ facility, purpose, permissions, correlationId }), patient);
    assert.equal(waiting.length, 0, 'All of it happened while the chart was read');
    return { answer, audited: await auditOf(correlationId), transactions };
  };

  /** A medicine's recorded length: the columns as they are stored, and the time that has passed in Lagos days. */
  const prescribedTime = async () => {
    const week = { duration_value: 7, duration_unit: 'day' };
    const today = lagosCalendarDate(new Date(now));
    const cases = [
      // [days since it was written, columns, the pharmacy's word, prescribedTimePassed, countedFrom]
      [8, week, 'not_received', true, 'prescribed'],
      [7, week, 'not_received', true, 'prescribed'],
      [6, week, 'not_received', false, 'prescribed'],
      [30, week, { status: 'dispensed', dispensedAt: daysAgo(6).toISOString() }, false, 'dispensed'],
      [30, week, { status: 'dispensed', dispensedAt: daysAgo(7).toISOString() }, true, 'dispensed'],
      [30, { ...week, updated_at: daysAgo(6) }, 'not_received', false, 'prescribed'],
      [30, { ...week, starts_on: addLength(today, 5, 'day') }, 'not_received', false, 'prescribed'],
      [30, { duration_value: 4, duration_unit: 'week' }, 'not_received', true, 'prescribed'],
      [20, { duration_value: 4, duration_unit: 'week' }, 'not_received', false, 'prescribed'],
      [30, { duration_value: 2, duration_unit: 'month' }, 'not_received', false, 'prescribed'],
      [400, { ...week, refills_allowed: 0 }, 'not_received', true, 'prescribed'],
      [400, { ...week, refills_allowed: 2 }, 'not_received', null, null],
      [400, week, 'received', null, null],
      [400, { ...week, status: 'on_hold' }, 'not_received', null, null],
      [400, { ...week, ends_on: today }, 'not_received', null, null],
      [400, {}, 'not_received', null, null],
    ];
    await seed(async () => {
      for (const [n, [days, columns]] of cases.entries()) await medicine(id('e3', n), id('e2', 1), CHART, daysAgo(days), columns);
    });
    const { answer } = await chart(CHART, { pharmacy: (item) => cases.find((_, n) => id('e3', n) === item.id)[2] });
    const items = answer.sections.medications.items;
    assert.equal(items.length, cases.length, 'No medicine leaves the list because its time has passed');
    for (const [n, [days, columns, , passed, countedFrom]] of cases.entries()) {
      const item = items.find((entry) => entry.id === id('e3', n));
      assert.deepEqual([item.durationValue, item.durationUnit, item.refillsAllowed, item.prescribedTimePassed, item.countedFrom],
        [columns.duration_value ?? null, columns.duration_unit ?? null, columns.refills_allowed ?? 0, passed, countedFrom],
        `Medicine ${n}, written ${days} days ago: ${JSON.stringify(item)}`);
      assert.ok(!('updatedAt' in item), 'The time of the last change is not answered');
      assert.equal(item.orderRoute, null, 'Read by the summary command as this role, and not sent anywhere');
    }
    // The count adds a length as PostgreSQL does, month ends and leap years included.
    const { rows } = await admin.query(`select to_char(day, 'YYYY-MM-DD') as day, value::int as value, unit,
        to_char(day + (value || ' ' || unit)::interval, 'YYYY-MM-DD') as last
      from generate_series('2026-12-01'::date, '2028-03-02'::date, interval '1 day') day,
        generate_series(1, 14) value, unnest(array['day', 'week', 'month']) unit`);
    for (const row of rows) assert.equal(addLength(row.day, row.value, row.unit), row.last, JSON.stringify(row));
    return { medicines: items.length, lengthsCompared: rows.length };
  };

  /** Which medicines the hundred answered are: those over by their own dates come last, and only they are cut off. */
  const longTermFirst = async () => {
    const week = { duration_value: 7, duration_unit: 'day' };
    const longTerm = [{}, { ...week, status: 'on_hold' }, { ...week, refills_allowed: 3 }];
    await seed(async () => {
      for (let n = 0; n < 120; n++) await medicine(id('e4', n), id('e2', 1), CHART, daysAgo(20 + n), week);
      for (const [n, columns] of longTerm.entries()) await medicine(id('ea', n), id('e2', 1), CHART, daysAgo(900 + n), columns);
    });
    const { items, more } = (await chart(CHART)).answer.sections.medications;
    assert.deepEqual([items.length, more], [100, true]);
    assert.deepEqual(items.map((item) => item.id).filter((item) => item.startsWith('ea')), longTerm.map((_, n) => id('ea', n)),
      'The three long-term medicines are answered, though 120 newer courses are over');
    // The statement and the count agree on every row where only the prescription is known, the last day included.
    const over = items.map((item) => item.prescribedTimePassed === true);
    const running = over.indexOf(true);
    assert.ok(running > longTerm.length && over.slice(running).every(Boolean), `Over by their own dates last: ${JSON.stringify(over)}`);
    for (const group of [items.slice(0, running), items.slice(running)]) {
      const times = group.map((item) => new Date(item.createdAt).getTime());
      assert.deepEqual(times, [...times].sort((a, b) => b - a), 'Newest first in each');
    }
    return { running, over: 100 - running };
  };

  /**
   * The request and visit of a result: only those that this reader's own rows confirm, whatever Lab names. One marked
   * entered in error, or whose visit is, is said to be so in their place, whoever reads the result.
   */
  const resultRequests = async () => {
    const request = (n, encounter, patient, extra = {}) => add('ehr.lab_requests', { id: id('eb', n), encounter_id: encounter,
      patient_id: patient, ...written, test_display: `Synthetic test ${n}`, status: 'active', created_at: daysAgo(n),
      updated_at: daysAgo(n), ...extra });
    const other = { facility_id: OTHER_FACILITY, created_by_membership_id: MEMBERSHIP[OTHER_FACILITY] };
    await seed(async () => {
      await visit(id('ec', 1), CHART);
      await visit(id('ec', 2), LINKED);
      await visit(id('ec', 3), STRANGER);
      await visit(id('ec', 4), CHART, other);
      await visit(id('ec', 5), CHART, { status: 'entered_in_error' });
      await request(1, id('ec', 1), CHART);
      await request(2, id('ec', 1), CHART, { status: 'completed' });
      await request(3, id('ec', 2), LINKED);
      await request(4, id('ec', 1), CHART, { status: 'entered_in_error' });
      await request(5, id('ec', 5), CHART);
      await request(6, id('ec', 3), STRANGER);
      await request(7, id('ec', 4), CHART, other);
      // In error in both ways, a linked record's in each way, and at the other facility in each way.
      await visit(id('ec', 6), LINKED, { status: 'entered_in_error' });
      await visit(id('ec', 7), CHART, { ...other, status: 'entered_in_error' });
      await request(8, id('ec', 5), CHART, { status: 'entered_in_error' });
      await request(9, id('ec', 2), LINKED, { status: 'entered_in_error' });
      await request(10, id('ec', 6), LINKED, { status: 'completed' });
      await request(11, id('ec', 4), CHART, { ...other, status: 'entered_in_error' });
      await request(12, id('ec', 7), CHART, { ...other, status: 'completed' });
      await request(13, id('ec', 3), STRANGER, { status: 'entered_in_error' });
      // Cancelled: one of the chart's own and one of the linked record's.
      await request(14, id('ec', 1), CHART, { status: 'cancelled' });
      await request(15, id('ec', 2), LINKED, { status: 'cancelled' });
      // Two in error and one that is not, all three older than the newest 200 closed ones.
      for (let n = 0; n < CLOSED; n++) await request(100 + n, id('ec', 1), CHART, { status: 'completed' });
      await request(901, id('ec', 1), CHART, { status: 'entered_in_error' });
      await request(902, id('ec', 5), CHART, { status: 'cancelled' });
      await request(903, id('ec', 1), CHART, { status: 'completed' });
    });
    /** One chart with a result for each [request that Lab names, visit that Lab names]: what is answered of the two. */
    const orders = async (cases, { permissions = [...PERMISSIONS, 'lab.result.released.read'], corrected = false, patient = CHART,
      facility = FACILITY } = {}) => {
      const fields = { test: 'Synthetic result', numericValue: '7001', unit: 'synthetic unit' };
      const results = cases.map(([n, v], i) => ({ id: id('ed', i), title: 'Synthetic result', recordedAt: daysAgo(i).toISOString(),
        effectiveAt: null, sourceEhrOrderId: id('eb', n), sourceEncounterId: id('ec', v), ...(corrected
          ? { version: '1:pending:synthetic', fields: { test: 'Synthetic result', correctionPending: true, releasedInError: false } }
          : { version: '1:synthetic', fields }) }));
      const { answer, audited } = await chart(patient, { results, permissions, facility });
      const { items, beingCorrected } = answer.sections.recentResults;
      const [rows, others] = corrected ? [beingCorrected.items, items] : [items, beingCorrected.items];
      assert.deepEqual([rows.map((item) => item.id), others], [results.map((item) => item.id), []], 'Every result in its place');
      assert.ok(corrected || rows.every((item) => JSON.stringify(item.fields) === JSON.stringify(fields)), 'With its value');
      assert.ok(!JSON.stringify(audited).includes(id('eb', 1).slice(0, 24)), 'No request is named in the audit row');
      return rows.map((item) => ('requestInError' in item ? { inError: item.requestInError, ids: 'labRequestId' in item || 'encounterId' in item }
        : 'labRequestId' in item ? [item.labRequestId, item.encounterId] : 'none'));
    };
    const ids = (n, v) => [id('eb', n), id('ec', v)];
    const inError = { inError: true, ids: false };
    // [the request that Lab names, the visit that Lab names, what is answered]
    const own = [[1, 1, ids(1, 1)], [2, 1, ids(2, 1)], [3, 2, ids(3, 2)], [6, 3, 'none'], [7, 4, 'none'], [1, 2, 'none'], [903, 1, 'none'],
      [14, 1, ids(14, 1)], [15, 2, ids(15, 2)]];
    // By its own status, by its visit's, by both, a linked record's in both ways, two older than the newest 200 closed
    // ones, and with another visit than its own; the other facility's in both ways, and another patient's, say nothing.
    const marked = [[4, 1, inError], [5, 5, inError], [8, 5, inError], [9, 2, inError], [10, 6, inError], [901, 1, inError],
      [902, 5, inError], [4, 2, inError]];
    const silent = [[11, 4, 'none'], [12, 7, 'none'], [13, 3, 'none']];
    // With more in error than are read, the oldest ones stay without the mark.
    const { rows: newest } = await databaseOver(ehr.query.bind(ehr)).withTransaction(contextOf({}),
      (client) => client.query(RESULT_REQUESTS_IN_ERROR_SQL, [CHART, FACILITY, 3]));
    assert.deepEqual(newest.map((row) => row.id), [4, 5, 8].map((n) => id('eb', n)), 'The newest in error are read first');
    for (const corrected of [false, true]) {
      for (const cases of [own, marked, silent]) {
        assert.deepEqual(await orders(cases, { corrected }), cases.map(([, , answered]) => answered),
          'Own requests and a linked record\'s, also completed and cancelled; in error said so; nothing of another patient, '
          + 'facility or visit');
      }
      // A reader of results who may not open requests has no ids, and the same word of those in error.
      const permissions = ['ehr.encounter.read', 'lab.result.released.read'];
      assert.deepEqual(await orders([...own.slice(0, 3), ...marked.slice(0, 7)], { corrected, permissions }),
        ['none', 'none', 'none', ...Array(7).fill(inError)], 'In error is not hidden by the permission to open requests');
      assert.deepEqual(await orders([[7, 4], [11, 4], [12, 7], [1, 1], [4, 1], [5, 5]], { corrected, facility: OTHER_FACILITY }),
        [ids(7, 4), inError, inError, 'none', 'none', 'none'], 'At the other facility its own ones only');
    }
    return { closed: CLOSED, inError: marked.length };
  };

  /** Older history: the old records' count, and the visits that hold notes read from paper records. */
  const importedRecords = async () => {
    const run = id('e5', 1);
    const oldRecords = async (first, count, patient) => {
      for (let n = first; n < first + count; n++) {
        const at = new Date(Date.parse('2025-09-12T08:00:00Z') - n * DAY);
        await add('ehr.imported_medical_records', { id: id('e6', n), patient_id: patient, author_account_id: CLINICIAN.account,
          origin: 'provider-authored', current_version_id: id('e7', n), source_run_id: run, source_payload: '{"title":"Synthetic"}',
          source_sha256: 'c'.repeat(64), source_created_at: at, source_updated_at: at });
      }
    };
    const paperVisit = async (n, patient, facility, statuses) => {
      const at = daysAgo(3 + n);
      const here = { facility_id: facility, created_by_membership_id: MEMBERSHIP[facility] };
      await visit(id('e8', n), patient, { ...here, encounter_type: 'other', status: 'completed', started_at: at, ended_at: at,
        chief_complaint: 'Imported paper records (Migrate)', imported_paper_records: true });
      for (const [i, status] of statuses.entries()) {
        await add('ehr.clinical_notes', { id: id('e9', n * 16 + i), encounter_id: id('e8', n), patient_id: patient, ...written, ...here,
          note_type: 'historical-record', title: 'Synthetic paper note', status,
          ...(['signed', 'amended'].includes(status) ? { signed_at: at, signed_by: CLINICIAN.account } : {}) });
      }
    };
    await seed(async () => {
      await add('migration.runs', { id: run, source_system: 'synthetic-chart', source_snapshot: 'synthetic-chart', mode: 'stage',
        status: 'running', started_by: 'synthetic-test' });
      await oldRecords(0, 3, CHART);
      await oldRecords(100, 2, LINKED);
      await oldRecords(200, 4, STRANGER);
      await paperVisit(1, CHART, FACILITY, ['signed', 'amended', 'draft', 'entered_in_error']);
      await paperVisit(2, LINKED, FACILITY, ['draft']);
      await paperVisit(3, CHART, OTHER_FACILITY, ['entered_in_error']);
      await paperVisit(4, STRANGER, FACILITY, ['signed']);
    });
    const here = await chart(CHART);
    const paper = [{ encounterId: id('e8', 1), signedNotes: 2, unsignedNotes: 1, fromMergedRecord: false },
      { encounterId: id('e8', 2), signedNotes: 0, unsignedNotes: 1, fromMergedRecord: true }];
    // The linked record's old records are not counted: their own route lists the chart patient's alone.
    assert.deepEqual(here.answer.sections.importedRecords, { count: 3, more: false, newestAt: new Date('2025-09-12T08:00:00Z'),
      paperVisits: paper });
    assert.deepEqual([here.audited.length, here.audited[0].details.counts.importedRecords,
      here.audited[0].details.counts.importedPaperVisits], [1, 3, 2], 'One audit row, with counts');
    // Another facility with consent of its own: the same old records, and no paper visit (its one note is in error).
    assert.deepEqual((await chart(CHART, { facility: OTHER_FACILITY })).answer.sections.importedRecords,
      { count: 3, more: false, newestAt: new Date('2025-09-12T08:00:00Z'), paperVisits: [] });
    const notesOnly = (await chart(CHART, { permissions: ['ehr.note.read'] })).answer;
    assert.deepEqual([Object.keys(notesOnly.sections.importedRecords), notesOnly.leftOut.at(-1).section],
      [['count', 'more', 'newestAt'], 'importedRecords.paperVisits']);
    // Identity's answer alone does not open the rows. The policy hides this patient's four, and they are not said to be
    // none: the whole chart is refused, to a reader without the allergies as well.
    for (const permissions of [PERMISSIONS, ['ehr.lab-request.read', 'lab.result.released.read']]) {
      const correlationId = `synthetic-refused-chart-${permissions.length}`;
      await assert.rejects(chart(STRANGER, { permissions, correlationId }), { status: 403, code: 'CONSENT_REQUIRED' },
        'No count of rows that this reader may not see');
      assert.deepEqual((await auditOf(correlationId)).map((row) => [row.action, row.outcome, row.details.reason]),
        [['ehr.chart-summary.read', 'denied', 'row_policy']], 'One row says that it was refused');
    }
    await seed(() => oldRecords(3, 47, CHART));
    const fifty = (await chart(CHART)).answer.sections.importedRecords;
    assert.deepEqual([fifty.count, fifty.more], [50, false]);
    // Five more than the fifty that are counted: the newest is still the newest of all.
    await seed(() => oldRecords(50, 5, CHART));
    const more = (await chart(CHART)).answer.sections.importedRecords;
    assert.deepEqual([more.count, more.more, more.newestAt.toISOString()], [50, true, '2025-09-12T08:00:00.000Z']);
    return { oldRecords: 55, paperVisits: paper.length };
  };

  /**
   * Access that ends while one chart is read: every list is of the moment at which the reading began, or the whole chart is
   * refused. A list is never empty, or without a linked record's rows, because the access ended before it was read.
   */
  const accessEndsMeanwhile = async () => {
    await seed(async () => {
      for (const [n, patient] of [CHART, LINKED].entries()) {
        await add('ehr.diagnoses', { id: id('ee', n), encounter_id: id('ec', n + 1), patient_id: patient, ...written,
          display: `Synthetic problem ${n}`, clinical_status: 'active', verification_status: 'confirmed' });
        await add('ehr.recorded_allergies', { id: id('ef', n), patient_id: patient, ...written, substance: `Synthetic substance ${n}`,
          severity: 'severe' });
        await add('ehr.vitals', { id: id('ef', 16 + n), encounter_id: id('ec', n + 1), patient_id: patient, ...written,
          recorded_at: daysAgo(n + 1), pulse_bpm: 70 + n });
      }
      await admin.query(`insert into identity.consent_grants
        select (jsonb_populate_record(null::identity.consent_grants, to_jsonb(g) || $2::jsonb)).*
          from identity.consent_grants g where g.id = $1`, [GRANT, JSON.stringify({ id: id('e1', 3), patient_id: CHART,
        request_id: null, scope: 'break_glass', break_glass: true, purpose_of_use: 'emergency', authorization_method: null,
        granted_by_patient_id: null, reason: 'Synthetic emergency' })]);
    });
    const change = (sql, values) => () => seed(() => admin.query(sql, values));
    const grant = (n) => ({
      ends: change(`update identity.consent_grants set status = 'revoked', revoked_at = now() where id = $1`, [id('e1', n)]),
      returns: change(`update identity.consent_grants set status = 'active', revoked_at = null where id = $1`, [id('e1', n)]) });
    const link = { ends: change(`update identity.patient_merges set status = 'undone', undone_at = now(), undo_reason = 'Synthetic undo',
          undone_by_account_id = decided_by_account_id, undone_by_membership_id = decided_by_membership_id,
          undo_idempotency_key = 'synthetic-chart-merge-0003', undo_request_sha256 = repeat('c', 64) where id = $1`, [id('e1', 9)]),
      returns: change(`update identity.patient_merges set status = 'merged', undone_at = null, undo_reason = null,
          undone_by_account_id = null, undone_by_membership_id = null, undo_idempotency_key = null, undo_request_sha256 = null
        where id = $1`, [id('e1', 9)]) };
    const linkedRows = ({ sections }) => Object.values(sections).flatMap((part) => part.items ?? part.recorded ?? [])
      .filter((row) => row.fromMergedRecord).length;
    const refused = { status: 403, code: 'CONSENT_REQUIRED' };
    // [what ends, for which purpose, and before which list]: the emergency summary reads its visits, then the allergies.
    const ways = [['Consent withdrawn', grant(1), 'direct-care', 'ehr.diagnoses'],
      ['Emergency access closed', grant(3), 'emergency', 'ehr.recorded_allergies'],
      ['A merge undone', link, 'direct-care', 'ehr.diagnoses'], ['A merge undone', link, 'emergency', 'ehr.recorded_allergies']];
    for (const [name, way, purpose, table] of ways) {
      const whole = (await chart(CHART, { purpose })).answer;
      assert.ok(linkedRows(whole) > 1 && Object.values(whole.sections).every((part) => !part.items || part.items.length > 0),
        'Something in every list, and rows of the linked record');
      const during = await chart(CHART, { purpose, meanwhile: [[table, way.ends]] });
      assert.deepEqual(during.answer, whole, `${name} (${purpose}) while the chart was read`);
      assert.deepEqual([during.audited.map((row) => row.outcome), during.transactions], [['success'], 1]);
      if (way === link) assert.equal(linkedRows((await chart(CHART, { purpose })).answer), 0, 'And the next chart is without its rows');
      else await assert.rejects(chart(CHART, { purpose }), refused, 'And the next chart is refused');
      await way.returns();
      // Access that is back before the last list: a second look at the end would not have seen that it was away.
      const back = await chart(CHART, { purpose, meanwhile: [[table, way.ends],
        [purpose === 'emergency' ? 'ehr.recorded_allergies' : 'ehr.imported_medical_records', way.returns]] });
      assert.deepEqual(back.answer, whole, `${name} (${purpose}) and back while the chart was read`);
    }
    // Emergency access whose time runs out: PostgreSQL asks at the time at which the transaction began.
    await change(`update identity.consent_grants set expires_at = clock_timestamp() + interval '1.5 seconds' where id = $1`, [id('e1', 3)])();
    const lasting = await chart(CHART, { purpose: 'emergency', meanwhile: [['ehr.recorded_allergies',
      () => admin.query('select pg_sleep(1.6)')]] });
    assert.ok(linkedRows(lasting.answer) > 1 && lasting.answer.sections.allergies.recorded.length === 2);
    await assert.rejects(chart(CHART, { purpose: 'emergency' }), refused, 'And the next chart is refused');
    // Ended after Identity's yes and before the first list, for a reader who may not read the allergies either.
    await grant(1).ends();
    for (const permissions of [PERMISSIONS, ['ehr.prescription.read', 'ehr.diagnosis.read', 'ehr.lab-request.read']]) {
      await assert.rejects(chart(CHART, { permissions }), refused, `No empty lists: ${permissions}`);
    }
    await grant(1).returns();
    return { ways: ways.length };
  };

  /**
   * A row that the audit row refers to is changed under FOR UPDATE between two lists, as the desk changes the patient's when
   * it links a NIN. The audit row can't be written in that transaction any more, so the chart is read again: whole, and
   * with one success row.
   */
  const rowChangesMeanwhile = async () => {
    const whole = (await chart(CHART)).answer;
    const change = (table, row, set) => () => seed(async () => {
      await admin.query(`select 1 from ${table} where id = $1 for update`, [row]);
      await admin.query(`update ${table} set ${set} where id = $1`, [row]);
    });
    const touched = 'updated_at = clock_timestamp()';
    const rows = [['identity.patients', CHART], ['auth.accounts', CLINICIAN.account],
      ['identity.staff_facility_memberships', MEMBERSHIP[FACILITY]], ['identity.facilities', FACILITY],
      ['identity.organizations', organizationOf(FACILITY)]];
    for (const [table, row] of rows) {
      const read = await chart(CHART, { meanwhile: [['ehr.diagnoses', change(table, row, touched)]] });
      assert.deepEqual(read.answer, whole, `${table}: the whole chart`);
      assert.deepEqual([read.audited.map((entry) => [entry.action, entry.outcome]), read.transactions],
        [[['ehr.chart-summary.read', 'success']], 2], `${table}: read again, and one audit row`);
    }
    // The second time asks for the access again: an account or a facility that was suspended meanwhile, which locks its
    // row, gets nothing.
    const suspended = [['auth.accounts', CLINICIAN.account, "status = 'locked'", "status = 'active'"],
      ['identity.facilities', FACILITY, "lifecycle_status = 'suspended', active = false", "lifecycle_status = 'verified', active = true"]];
    for (const [table, row, off, on] of suspended) {
      const correlationId = `synthetic-chart-suspended-${table}`;
      try {
        await assert.rejects(chart(CHART, { correlationId, meanwhile: [['ehr.diagnoses', change(table, row, off)]] }),
          { status: 403, code: 'CONSENT_REQUIRED' }, `${table}: suspended meanwhile`);
      } finally { await change(table, row, on)(); }
      assert.deepEqual((await auditOf(correlationId)).map((entry) => [entry.outcome, entry.details.reason]),
        [['denied', 'row_policy']], `${table}: one row says that it was refused, and none that the chart was read`);
    }
    assert.deepEqual((await chart(CHART)).answer, whole, 'Back as it was');
    return { rows: rows.length, suspended: suspended.length };
  };

  try {
    assert.equal(CHART_LIMITS.medications, 100);
    return { prescribedTime: await prescribedTime(), longTermFirst: await longTermFirst(), resultRequests: await resultRequests(),
      importedRecords: await importedRecords(), accessEndsMeanwhile: await accessEndsMeanwhile(),
      rowChangesMeanwhile: await rowChangesMeanwhile() };
  } finally { await ehr.end(); }
}

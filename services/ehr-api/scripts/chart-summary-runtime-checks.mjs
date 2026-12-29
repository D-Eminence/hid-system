// Called by the disposable full-schema rehearsal (test-patient-evidence-runtime.mjs) after the laboratory's checks. All
// records are synthetic.
//
// The chart summary's own statements on real PostgreSQL, through ChartSummaryService itself, as ehr-api reads them: a
// restricted login of hid_ehr_api_runtime under row-level security, in the consent-backed clinician's staff context.
// Only the other services (Identity, Lab, the pharmacy) are stand-ins.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
const require = createRequire(import.meta.url);
const { CHART_LIMITS, ChartSummaryService } = require('../dist/ehr/chart-summary/chart-summary.service.js');
const { addLength } = require('../dist/ehr/chart-summary/prescribed-time.js');
const { lagosCalendarDate } = require('../dist/ehr/encounters/lagos-day.js');
const { OrderRouteReader } = require('../dist/ehr/order-routes/order-route-reader.js');
const { ClinicalRepository } = require('../dist/ehr/shared/clinical.repository.js');

const FACILITY = '10000000-0000-4000-8000-000000000002';
const CLINICIAN = { account: '20000000-0000-4000-8000-000000000001', subject: 'staff:test-clinician',
  membership: '40000000-0000-4000-8000-000000000001' };
const GRANT = '70000000-0000-4000-8000-000000000001';
const id = (prefix, n) => `${prefix}000000-0000-4000-8000-${n.toString(16).padStart(12, '0')}`;
const CHART = id('e0', 1);
const DAY = 86_400_000;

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
  const written = { facility_id: FACILITY, created_by: CLINICIAN.account, created_by_membership_id: CLINICIAN.membership };
  const visit = (visitId, patient, extra = {}) => add('ehr.encounters', { id: visitId, patient_id: patient, ...written,
    encounter_type: 'ambulatory', status: 'in_progress', started_at: daysAgo(1), chief_complaint: 'Synthetic visit', ...extra });
  const medicine = (medicineId, visitId, patient, at, extra = {}) => add('ehr.prescriptions', { id: medicineId, encounter_id: visitId,
    patient_id: patient, ...written, medication_display: `Synthetic medicine ${medicineId.slice(-4)}`, frequency: 'twice a day',
    instructions: 'Synthetic instructions', status: 'active', created_at: at, updated_at: at, ...extra });

  await seed(async () => {
    await add('identity.patients', { id: CHART, hid_code: 'HID-CHSM2A', first_name: 'Synthetic', last_name: 'Chart',
      full_name: 'Synthetic Chart', gender: 'female', dob: '1990-01-02', status: 'active' });
    await admin.query(`insert into identity.consent_grants
      select (jsonb_populate_record(null::identity.consent_grants, to_jsonb(g) || $2::jsonb)).*
        from identity.consent_grants g where g.id = $1`, [GRANT, JSON.stringify({ id: id('e1', 1), patient_id: CHART,
      request_id: null })]);
    await visit(id('e2', 1), CHART);
  });

  await admin.query(`create role chart_summary_test login inherit nosuperuser nobypassrls password '${password}';
    grant hid_ehr_api_runtime to chart_summary_test;`);
  const ehr = await connect('chart_summary_test');
  /** One staff transaction, as ehr-api's DatabaseService opens it. */
  const asClinician = async (work, facility = FACILITY) => {
    await ehr.query('begin');
    try {
      await ehr.query(`select set_config('app.actor_subject',$2,true),set_config('app.facility_id',$1,true),
        set_config('app.membership_id',$3,true),set_config('app.purpose_of_use','direct-care',true),
        set_config('app.correlation_id','synthetic-chart-summary',true),set_config('app.patient_id','',true),
        set_config('app.self_authorized_until','',true),set_config('statement_timeout','15000',true)`,
      [facility, CLINICIAN.subject, CLINICIAN.membership]);
      return await work(ehr);
    } finally { await ehr.query('rollback'); }
  };
  const PERMISSIONS = ['ehr.encounter.read', 'ehr.diagnosis.read', 'ehr.prescription.read', 'ehr.lab-request.read',
    'ehr.vital.read', 'ehr.note.read'];
  /** The chart summary's answer and its audit row; `pharmacy` answers each medicine's own progress. */
  const chart = async (patient, { permissions = PERMISSIONS, pharmacy = () => 'not_received' } = {}) => {
    const audited = [];
    const database = { withTransaction: (_context, work) => asClinician(work) };
    const repository = new ClinicalRepository(database, { record: async () => {},
      recordWithClient: async (_client, row) => { audited.push(row); } },
    { authorize: async () => ({ allowed: true, breakGlass: false }) });
    const nothing = { receivedAt: null, acceptedAt: null, dispensedAt: null, reversedAt: null };
    const service = new ChartSummaryService(repository, {}, {}, {
      pharmacy: async (_context, _patient, items) => new Map(items.map((item) => [item.id, { ...nothing,
        ...[pharmacy(item)].map((own) => (typeof own === 'string' ? { status: own } : own))[0] }])),
      lab: async (_context, _patient, items) => new Map(items.map((item) => [item.id, { status: 'received', receivedAt: null,
        collectedAt: null, lastResultAt: null, correctionPending: false }])),
    }, new OrderRouteReader(database));
    const answer = await service.read({ facilityId: FACILITY, membershipId: CLINICIAN.membership, purposeOfUse: 'direct-care',
      correlationId: 'synthetic-chart-summary', actor: { subject: CLINICIAN.subject, accountId: CLINICIAN.account, permissions,
        facility: null } }, patient);
    return { answer, audited };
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
    }
    // The count adds a length as PostgreSQL does, month ends and leap years included.
    const { rows } = await admin.query(`select to_char(day, 'YYYY-MM-DD') as day, value::int as value, unit,
        to_char(day + (value || ' ' || unit)::interval, 'YYYY-MM-DD') as last
      from generate_series('2026-12-01'::date, '2028-03-02'::date, interval '1 day') day,
        generate_series(1, 14) value, unnest(array['day', 'week', 'month']) unit`);
    for (const row of rows) assert.equal(addLength(row.day, row.value, row.unit), row.last, JSON.stringify(row));
    return { medicines: items.length, lengthsCompared: rows.length };
  };

  try {
    assert.equal(CHART_LIMITS.medications, 100);
    return { prescribedTime: await prescribedTime() };
  } finally { await ehr.end(); }
}

import { RequestMethod } from '@nestjs/common';
import { METHOD_METADATA, PATH_METADATA } from '@nestjs/common/constants';
import type { PoolClient } from 'pg';
import { ANY_PERMISSIONS, AUDIT_FAILURES_ONLY, REQUIRED_PERMISSIONS } from '../../common/decorators';
import { DomainProblem } from '../../common/problem';
import type { DataAccessContext, HidRequest } from '../../common/request-context';
import { resetEnvironmentForTests } from '../../config/environment';
import { LabApiService } from '../../integrations/lab-api.service';
import { LAB_PROGRESS_NOT_RECEIVED, LAB_PROGRESS_UNKNOWN, OWN_PROGRESS_BATCH, PHARMACY_PROGRESS_UNKNOWN,
  type LabOwnProgress, type PharmacyOwnProgress, WorkItemProgressService } from '../../integrations/work-item-progress.service';
import { AllergiesController } from '../allergies/allergies.controller';
import { PATIENT_OWN_ALLERGIES_SQL } from '../allergies/allergy-reader';
import { DiagnosesController } from '../diagnoses/diagnoses.controller';
import { EncountersController } from '../encounters/encounters.controller';
import { LabRequestsController } from '../lab-requests/lab-requests.controller';
import { OrderRouteReader, ROUTE_REPORTS_SQL } from '../order-routes/order-route-reader';
import { PatientRecordsController } from '../patient-records/patient-records.controller';
import { PrescriptionsController } from '../prescriptions/prescriptions.controller';
import { STAFF_SOURCE_PERMISSIONS } from '../patient-records/staff-chat-scope.service';
import { CHART_READABLE_SQL } from '../shared/chart-readable';
import { ClinicalRepository } from '../shared/clinical.repository';
import { ownRecordOnly, rememberPatientRecordLink } from '../shared/patient-record-ids';
import { PatientVitalsController } from '../vitals/patient-vitals.controller';
import { LATEST_VITALS_SQL } from '../vitals/vitals.service';
import { ChartSummaryController } from './chart-summary.controller';
import {
  ACTIVE_PROBLEMS_SQL, CHART_LIMITS, CHART_SECTION_PERMISSIONS, CHART_SECTIONS, CURRENT_MEDICATIONS_SQL,
  ChartSummaryService, EMERGENCY_VISITS_SQL, IMPORTED_PAPER_VISITS_SQL, IMPORTED_RECORDS_SQL, LAB_WAIT_MS, LEFT_OUT_MESSAGES,
  MERGED_RECORDS_SQL, NO_MERGED_RECORDS, OPEN_LAB_REQUESTS_SQL, RECENT_VISITS_SQL, RESULT_PAGE_LIMIT,
  RESULT_REQUESTS_IN_ERROR_SQL, RESULT_REQUESTS_SQL, ROUTE_READS_MS,
} from './chart-summary.service';

// Fictional identifiers and fictional clinical content only.
const patientId = '123e4567-e89b-42d3-a456-426614174101';
const facilityId = '123e4567-e89b-42d3-a456-426614174102';
const accountId = '123e4567-e89b-42d3-a456-426614174103';
const membershipId = '123e4567-e89b-42d3-a456-426614174104';
const encounterId = '123e4567-e89b-42d3-a456-426614174105';
const prescriptionId = '123e4567-e89b-42d3-a456-426614174106';
const labRequestId = '123e4567-e89b-42d3-a456-426614174107';
const diagnosisId = '123e4567-e89b-42d3-a456-426614174108';
const allergyId = '123e4567-e89b-42d3-a456-426614174109';
const vitalId = '123e4567-e89b-42d3-a456-426614174110';

/** Each role's read permissions as the role table grants them (fictional members). */
const ROLES: Record<string, readonly string[]> = {
  doctor: ['ehr.encounter.read', 'ehr.diagnosis.read', 'ehr.prescription.read', 'ehr.lab-request.read',
    'ehr.vital.read', 'ehr.note.read', 'identity.patient.read', 'lab.result.released.read'],
  nurse: ['ehr.encounter.read', 'ehr.diagnosis.read', 'ehr.prescription.read', 'ehr.lab-request.read',
    'ehr.vital.read', 'ehr.note.read', 'identity.patient.read', 'lab.result.released.read'],
  receptionist: ['ehr.encounter.read', 'identity.patient.read'],
  lab: ['ehr.encounter.read', 'ehr.lab-request.read', 'lab.result.released.read'],
  pharmacist: ['ehr.encounter.read', 'ehr.prescription.read'],
};

function contextFor(permissions: readonly string[], purposeOfUse: 'direct-care' | 'emergency' = 'direct-care') {
  return { correlationId: 'correlation-chart-1', facilityId, membershipId, purposeOfUse, authorization: 'Bearer staff',
    actor: { id: accountId, subject: 'staff:fictional', accountId, authenticationMethod: 'local', roles: [],
      permissions, facilityIds: [facilityId], facilities: [],
      facility: { id: facilityId, membershipId, organizationId: facilityId, name: 'Fictional Clinic', roles: [],
        permissions, isPrimary: true } } } as unknown as DataAccessContext;
}

const visit = { id: encounterId, encounterNumber: 'V-1', encounterType: 'ambulatory', status: 'in_progress',
  startedAt: new Date('2026-11-18T08:00:00Z'), endedAt: null, chiefComplaint: 'Fictional cough',
  importedPaperRecords: false, fromMergedRecord: false };
const problem = { id: diagnosisId, encounterId, codeSystem: 'ICD-10', code: 'B50.9', display: 'Fictional malaria',
  clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, notes: null,
  createdAt: new Date('2026-11-18T08:10:00Z'), fromMergedRecord: false };
const medication = { id: prescriptionId, encounterId, medicationCodeSystem: null, medicationCode: null,
  medicationDisplay: 'Fictional tablet 500 mg', doseQuantity: '1', doseUnit: 'tablet', routeCode: 'oral',
  frequency: 'twice a day', instructions: 'after food', startsOn: new Date(2026, 10, 18), endsOn: null,
  status: 'active', durationValue: null, durationUnit: null, refillsAllowed: 0,
  createdAt: new Date('2026-11-18T08:20:00Z'), fromMergedRecord: false };
/** A prescription as the list reads it, with the time of its last change and its own patient (never answered). */
const medicationRow = { ...medication, updatedAt: new Date('2026-11-18T08:20:00Z'), prescriptionPatientId: patientId };
const labRequest = { id: labRequestId, encounterId, testCodeSystem: 'HID-LAB', testCode: 'MP-SMEAR',
  testDisplay: 'Malaria smear', priority: 'routine', status: 'active', specimenTypeCode: null,
  clinicalInformation: null, createdAt: new Date('2026-11-18T08:30:00Z'), fromMergedRecord: false };
/** A route to another laboratory as the database answers it (ehr.order_route_summaries). */
const labRoute = { id: '123e4567-e89b-42d3-a456-426614174111', reference: '123E4567', kind: 'lab_request', version: 1,
  effectiveState: 'sent', receivingFacility: { id: '123e4567-e89b-42d3-a456-426614174112',
    name: 'Fictional Laboratory', available: true }, createdAt: '2026-11-18T08:40:00Z',
  respondBy: '2026-11-25T08:40:00Z', acceptedAt: null, completedAt: null, endedAt: null, endedKind: null,
  declineReason: null, acceptLocked: false, resendAllowed: false };
const allergyRow = { id: allergyId, substance: 'Fictional penicillin', reaction: 'rash', severity: 'severe',
  facilityId, createdAt: new Date('2026-11-01T08:00:00Z'), fromMergedRecord: false };
const vitalRow = { measure: 'pulseBpm', value: 76, recordedAt: new Date('2026-11-18T08:05:00Z'), vitalId,
  encounterId, corrected: false, fromMergedRecord: false };
/** When the newest record was written in the old Health ID system. */
const oldRecordAt = new Date('2025-09-12T08:00:00Z');

function result(id: string, recordedAt: string) {
  return { id, version: '1:' + id, title: 'Malaria smear', recordedAt, effectiveAt: null, fields: { test: 'Malaria smear' } };
}

/** What lab-api says with its one page of the newest results of each kind. */
const newestPage = { nextCursor: null, corrections: 'marked', moreReleased: false, moreBeingCorrected: false };

interface Setup {
  authorization?: { allowed: boolean; breakGlass?: boolean };
  /** Whether the row policies still let this reader see the chart's rows, once Identity has said yes. */
  readable?: boolean;
  rows?: Partial<Record<'visits' | 'problems' | 'medications' | 'labRequests' | 'allergies' | 'ownAllergies' | 'vitals', unknown[]>>;
  /** The old records' counts and the paper records' visits; three old records and no such visit by default. */
  imported?: Record<string, unknown>;
  paperVisits?: unknown[];
  /** The chart's own lab requests with their visits, which a result's ids are checked against; none by default. */
  resultRequests?: { id: string; encounterId: string }[];
  requestsInError?: { id: string }[];
  /** ID-8b: the records linked to the chart by a live merge (MERGED_RECORDS_SQL's answer). */
  sourcePatientIds?: string[];
  /** ID-8b: false plays a schema without 0175, as the transaction's opening statement reports it. */
  linked?: boolean;
  profile?: () => Promise<Record<string, unknown>>;
  results?: (cursor?: string) => Promise<{ records: unknown[]; nextCursor: string | null; corrections?: unknown;
    moreReleased?: unknown; moreBeingCorrected?: unknown }>;
  pharmacy?: (items: readonly { id: string }[]) => Map<string, PharmacyOwnProgress>;
  lab?: (items: readonly { id: string }[]) => Map<string, LabOwnProgress> | Promise<Map<string, LabOwnProgress>>;
  /** The lab requests' routes to other facilities, by the patient and orders asked; none by default. A throw plays a
   * failed read. The medicines' routes likewise. */
  routes?: (patientId: string, orderIds: readonly string[]) => { order_id: string; summary: unknown }[];
  medicineRoutes?: (patientId: string, orderIds: readonly string[]) => { order_id: string; summary: unknown }[];
  /** What came back by completed routes, as C3's reports; by default one released result, or one dispensing, each. */
  reports?: (patientId: string, orderIds: readonly string[], kind: string) => { order_id: string; reports: unknown }[];
  /** The real clients of lab-api, for a test that plays the network under them. */
  labClients?: { lab: LabApiService; progress: WorkItemProgressService };
}

/** A report of a completed route as the database answers it: of a result (`resultId`) or of a dispensing. */
const resultReport = (resultId: string, resultVersion: number, kind: 'released' | 'entered_in_error') =>
  ({ resultId, resultVersion, dispensingId: null, kind, occurredAt: '2026-11-18T11:00:00Z' });
const dispensingReport = (dispensingId: string, kind: 'dispensed' | 'reversed', occurredAt = '2026-01-02T08:00:00Z') =>
  ({ resultId: null, resultVersion: null, dispensingId, kind, occurredAt });

function setup(options: Setup = {}) {
  const queries: { sql: string; values: unknown[] }[] = [];
  const rows = options.rows ?? {};
  const client = { query: jest.fn(async (sql: string, values: unknown[] = []) => {
    queries.push({ sql, values });
    if (sql === CHART_READABLE_SQL) return { rows: [{ allowed: options.readable !== false }] };
    if (sql === MERGED_RECORDS_SQL) return { rows: [{ sourcePatientIds: options.sourcePatientIds ?? [] }] };
    // A list goes through the link only when a record is linked; else, and on a schema without 0175, it names the
    // chart patient alone (another statement is not answered).
    const reading = options.linked !== false && (options.sourcePatientIds ?? []).length > 0
      ? (constant: string) => constant : ownRecordOnly;
    if (sql === reading(RECENT_VISITS_SQL) || sql === reading(EMERGENCY_VISITS_SQL)) return { rows: rows.visits ?? [visit] };
    if (sql === reading(ACTIVE_PROBLEMS_SQL)) return { rows: rows.problems ?? [problem] };
    if (sql === reading(CURRENT_MEDICATIONS_SQL)) return { rows: rows.medications ?? [medicationRow] };
    if (sql === reading(OPEN_LAB_REQUESTS_SQL)) return { rows: rows.labRequests ?? [labRequest] };
    if (sql === (options.linked === false ? ownRecordOnly(LATEST_VITALS_SQL) : LATEST_VITALS_SQL)) {
      return { rows: rows.vitals ?? [vitalRow] };
    }
    if (sql === IMPORTED_RECORDS_SQL) return { rows: [options.imported ?? { readable: true, found: 3, newestAt: oldRecordAt }] };
    if (sql === reading(IMPORTED_PAPER_VISITS_SQL)) return { rows: options.paperVisits ?? [] };
    if (sql === reading(RESULT_REQUESTS_SQL)) return { rows: options.resultRequests ?? [] };
    if (sql === reading(RESULT_REQUESTS_IN_ERROR_SQL)) return { rows: options.requestsInError ?? [] };
    if (sql.includes('from ehr.recorded_allergies')) return { rows: rows.allergies ?? [allergyRow] };
    if (sql === PATIENT_OWN_ALLERGIES_SQL) {
      return { rows: rows.ownAllergies ?? [{ allergies: null, updated_at: null, old_health_id: null, readable: true }] };
    }
    if (sql.includes('ehr.order_route_summaries')) {
      const routes = values[0] === 'prescription' ? options.medicineRoutes : options.routes;
      return { rows: routes?.(values[1] as string, values[2] as string[]) ?? [] };
    }
    if (sql === ROUTE_REPORTS_SQL) {
      const [kind, asked, ids] = values as [string, string, string[]];
      return { rows: options.reports?.(asked, ids, kind) ?? ids.map((id) => ({ order_id: id,
        reports: [kind === 'prescription' ? dispensingReport(id, 'dispensed') : resultReport(id, 1, 'released')] })) };
    }
    if (/savepoint order_route_summaries$/.test(sql)) return { rows: [] };
    // The route read's time limit, set and put back in its savepoint.
    if (sql.includes('statement_timeout')) return { rows: [{ usual: '15s' }] };
    throw new Error('unexpected query');
  }) } as unknown as PoolClient;
  if (options.linked !== undefined) rememberPatientRecordLink(client, options.linked);
  const database = { withTransaction: jest.fn(async (_context: unknown, operation: (c: PoolClient) => unknown) =>
    operation(client)) };
  const audit = { record: jest.fn(async () => undefined), recordWithClient: jest.fn(async () => undefined) };
  const identity = {
    authorize: jest.fn(async () => ({ breakGlass: false, ...(options.authorization ?? { allowed: true }) })),
    staffPatientProfile: jest.fn(options.profile ?? (async () => ({ patientId, version: 3, fullName: 'Ada Fictional',
      firstName: 'Ada', lastName: 'Fictional', dateOfBirth: '1990-01-01', gender: 'female' }))),
  };
  const lab = { staffReleasedResults: jest.fn(async (_context: unknown, _patient: string, cursor?: string, _signal?: AbortSignal) =>
    (options.results ?? (async () => ({ records: [result('123e4567-e89b-42d3-a456-426614174201',
      '2026-11-18T10:00:00Z')], nextCursor: null })))(cursor)) };
  const progress = {
    pharmacy: jest.fn(async (_context: unknown, _patient: string, items: readonly { id: string }[]) =>
      (options.pharmacy ?? ((list) => new Map(list.map((item) => [item.id, { status: 'dispensed',
        receivedAt: '2026-11-18T09:00:00Z', acceptedAt: '2026-11-18T09:02:00Z', dispensedAt: '2026-11-18T09:05:00Z',
        reversedAt: null }]))))(items)),
    lab: jest.fn(async (_context: unknown, _patient: string, items: readonly { id: string }[]) =>
      (options.lab ?? ((list) => new Map(list.map((item) => [item.id, { status: 'received',
        receivedAt: '2026-11-18T09:00:00Z', collectedAt: null, lastResultAt: null, correctionPending: false,
        resultPending: false }]))))(items)),
  };
  const repository = new ClinicalRepository(database as never, audit as never, identity as never);
  const service = new ChartSummaryService(repository, identity as never, (options.labClients?.lab ?? lab) as never,
    (options.labClients ? { pharmacy: progress.pharmacy, lab: options.labClients.progress.lab.bind(options.labClients.progress) }
      : progress) as never, new OrderRouteReader({} as never));
  return { service, queries, database, audit, identity, lab, progress };
}

const leftOutSections = (answer: { leftOut: { section: string }[] }) => answer.leftOut.map((item) => item.section);

describe('EHR-C4 GET ehr/patients/:patientId/chart-summary: the route', () => {
  it('is a GET on the patient, open to anyone who may read at least one EHR section', () => {
    expect(Reflect.getMetadata(PATH_METADATA, ChartSummaryController)).toBe('ehr/patients/:patientId');
    const handler = ChartSummaryController.prototype.read;
    expect(Reflect.getMetadata(PATH_METADATA, handler)).toBe('chart-summary');
    expect(Reflect.getMetadata(METHOD_METADATA, handler)).toBe(RequestMethod.GET);
    expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, handler)).toBeUndefined();
    expect(Reflect.getMetadata(ANY_PERMISSIONS, handler)).toEqual(['ehr.encounter.read', 'ehr.diagnosis.read',
      'ehr.prescription.read', 'ehr.lab-request.read', 'ehr.vital.read', 'ehr.note.read']);
  });

  it('leaves the success audit row to the service, so a read writes one EHR success row', () => {
    expect(Reflect.getMetadata(AUDIT_FAILURES_ONLY, ChartSummaryController)).toBe(true);
    expect(Reflect.getMetadata(AUDIT_FAILURES_ONLY, PatientRecordsController)).toBe(true);
  });

  it('gates each section with the permission its own route already needs (no new permission)', () => {
    const own = (handler: unknown) => (Reflect.getMetadata(REQUIRED_PERMISSIONS, handler as object) as string[])[0];
    expect(CHART_SECTION_PERMISSIONS).toEqual({
      demographics: STAFF_SOURCE_PERMISSIONS.profile[0],
      problems: own(DiagnosesController.prototype.list),
      medications: own(PrescriptionsController.prototype.list),
      allergies: own(AllergiesController.prototype.list),
      latestVitals: own(PatientVitalsController.prototype.latest),
      recentVisits: own(EncountersController.prototype.list),
      openLabRequests: own(LabRequestsController.prototype.list),
      recentResults: STAFF_SOURCE_PERMISSIONS.lab_result[0],
      importedRecords: own(PatientRecordsController.prototype.imported),
    });
    // The emergency read's own permissions are the ones the emergency summary needs.
    expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, PatientRecordsController.prototype.emergency))
      .toEqual(['ehr.encounter.read', 'ehr.note.read']);
  });

  it('takes direct care or emergency, and refuses any other purpose as the per-section routes do', async () => {
    const read = jest.fn(async () => ({}));
    const controller = new ChartSummaryController({ read } as never);
    const request = (purpose?: string) => ({ actor: contextFor(ROLES.doctor!).actor, facilityId,
      correlationId: 'correlation-chart-1', header: (name: string) => (name === 'x-purpose-of-use' ? purpose : undefined),
    }) as unknown as HidRequest;
    await controller.read(request('direct-care'), patientId);
    await controller.read(request('emergency'), patientId);
    expect(read.mock.calls.map((call) => (call as unknown[])[0] as DataAccessContext).map((c) => c.purposeOfUse))
      .toEqual(['direct-care', 'emergency']);
    for (const purpose of ['healthcare-operations', undefined]) {
      expect(() => controller.read(request(purpose), patientId)).toThrow(expect.objectContaining({
        code: 'PURPOSE_OF_USE_REQUIRED' }));
    }
  });
});

describe('EHR-C4 chart summary: sections by permission', () => {
  it('gives a doctor every section, with ownProgress, and audits one row with counts only', async () => {
    const { service, audit, identity, lab, progress } = setup();
    const answer = await service.read(contextFor(ROLES.doctor!), patientId);
    expect(Object.keys(answer.sections).sort()).toEqual([...CHART_SECTIONS].sort());
    expect(answer.leftOut).toEqual([]);
    expect(answer).toMatchObject({ patientId, facilityId, purposeOfUse: 'direct-care', limits: CHART_LIMITS,
      mergedRecords: NO_MERGED_RECORDS });
    expect(answer.sections.demographics).toEqual({ patientId, fullName: 'Ada Fictional', firstName: 'Ada',
      lastName: 'Fictional', dateOfBirth: '1990-01-01', gender: 'female' });
    // ORD-4: the medication's ownProgress carries acceptedAt as the progress read gave it.
    expect(answer.sections.medications).toEqual({ more: false, items: [{ ...medication, startsOn: '2026-11-18',
      endsOn: null, orderRoute: null, ownProgress: { status: 'dispensed', receivedAt: '2026-11-18T09:00:00Z',
        acceptedAt: '2026-11-18T09:02:00Z', dispensedAt: '2026-11-18T09:05:00Z', reversedAt: null },
      prescribedTimePassed: null, countedFrom: null }] });
    expect(answer.sections.openLabRequests).toEqual({ items: [{ ...labRequest, orderRoute: null,
      ownProgress: expect.objectContaining({ status: 'received' }) }], more: false,
      finished: { items: [], count: 0, more: false }, finishedKnown: true, allRead: true });
    expect(answer.sections.problems).toEqual({ items: [problem], more: false });
    expect(answer.sections.recentVisits).toEqual({ items: [visit], more: false });
    expect(answer.sections.latestVitals).toEqual({ facilityId, measures: { pulseBpm: { value: 76,
      recordedAt: vitalRow.recordedAt, vitalId, encounterId, corrected: false, fromMergedRecord: false } } });
    expect(answer.sections.allergies?.recorded).toEqual([expect.objectContaining({ id: allergyId, recordedHere: true })]);
    expect(answer.sections.recentResults).toEqual({ items: [expect.objectContaining({ title: 'Malaria smear',
      fromMergedRecord: false })], more: false, complete: true });
    expect(answer.sections.importedRecords).toEqual({ count: 3, more: false, newestAt: oldRecordAt, paperVisits: [] });
    expect(identity.authorize).toHaveBeenCalledTimes(1);
    expect(identity.authorize).toHaveBeenCalledWith(patientId, 'read_records', 'direct-care', expect.anything());
    expect(identity.staffPatientProfile).toHaveBeenCalledWith(patientId, expect.anything());
    expect(lab.staffReleasedResults).toHaveBeenCalledTimes(1);
    expect(lab.staffReleasedResults).toHaveBeenCalledWith(expect.anything(), patientId, undefined, expect.any(AbortSignal),
      { markCorrections: true });
    expect(progress.pharmacy).toHaveBeenCalledWith(expect.anything(), patientId, [expect.objectContaining({ id: prescriptionId })]);
    // Both under the same signal, which is not the pharmacy's.
    const labWait = lab.staffReleasedResults.mock.calls[0]![3];
    expect(progress.lab).toHaveBeenCalledWith(expect.anything(), patientId, [expect.objectContaining({ id: labRequestId })],
      { signal: labWait, timeoutMs: LAB_WAIT_MS });
    expect(audit.recordWithClient).toHaveBeenCalledTimes(1);
    const row = (audit.recordWithClient.mock.calls[0] as unknown[])[1] as Record<string, unknown>;
    expect(row).toMatchObject({ action: 'ehr.chart-summary.read', resourceType: 'chart-summary', resourceId: patientId,
      outcome: 'success', patientId, purposeOfUse: 'direct-care' });
    expect(row.details).toEqual({ sections: ['demographics', 'problems', 'medications', 'allergies', 'latestVitals',
      'recentVisits', 'openLabRequests', 'recentResults', 'importedRecords'], counts: { recentVisits: 1, allergies: 1,
      problems: 1, medications: 1, latestVitals: 1, openLabRequests: 1, importedRecords: 3, importedPaperVisits: 0 } });
    // Counts only: no clinical words, names or identifiers other than the patient's UUID column.
    expect(JSON.stringify(row)).not.toMatch(/Fictional|Malaria|penicillin|Ada/);
    expect(audit.record).not.toHaveBeenCalled();
  });

  it('answers a problem and a lab request saved by name only (0166) with both codes null', async () => {
    const named = { ...problem, codeSystem: null, code: null, display: 'Fictional crisis, as written' };
    const test = { ...labRequest, testCodeSystem: null, testCode: null, testDisplay: 'Fictional test, as written' };
    const { service } = setup({ rows: { problems: [named], labRequests: [test] } });
    const answer = await service.read(contextFor(ROLES.doctor!), patientId);
    expect(answer.sections.problems).toEqual({ items: [named], more: false });
    expect(answer.sections.openLabRequests?.items[0]).toEqual({ ...test, orderRoute: null,
      ownProgress: expect.objectContaining({ status: 'received' }) });
  });

  it('answers each lab request with its latest route to another facility, null for none, as the per-visit list does', async () => {
    const elsewhere = '123e4567-e89b-42d3-a456-426614174113';
    const { service, queries } = setup({
      rows: { labRequests: [{ ...labRequest, requestPatientId: patientId },
        { ...labRequest, id: elsewhere, requestPatientId: patientId }] },
      routes: () => [{ order_id: elsewhere, summary: labRoute }],
      lab: (items) => new Map(items.map((item) => [item.id, { status: 'not_received', receivedAt: null,
        collectedAt: null, lastResultAt: null }])),
    });
    const items = (await service.read(contextFor(ROLES.doctor!), patientId)).sections.openLabRequests!.items;
    // Nobody has the first; the second is waiting at another laboratory. Both have no work here.
    expect(items.map((item) => [item.id, item.ownProgress.status, item.orderRoute])).toEqual([
      [labRequestId, 'not_received', null],
      [elsewhere, 'not_received', expect.objectContaining({ id: labRoute.id, effectiveState: 'sent',
        receivingFacility: { id: labRoute.receivingFacility.id, name: 'Fictional Laboratory', available: true } })],
    ]);
    // The request's own patient is only for the route read; the answer does not carry it.
    expect(items.every((item) => !('requestPatientId' in item))).toBe(true);
    const reads = queries.filter((query) => query.sql.includes('ehr.order_route_summaries') && query.values[0] === 'lab_request');
    expect(reads.map((query) => query.values)).toEqual([['lab_request', patientId, [labRequestId, elsewhere]]]);
  });

  it('leaves orderRoute out of every row, and still answers the chart, when the routes cannot be read', async () => {
    const { service } = setup({ routes: () => { throw Object.assign(new Error('fictional failure'), { code: '57014' }); } });
    const answer = await service.read(contextFor(ROLES.doctor!), patientId);
    const [item] = answer.sections.openLabRequests!.items;
    expect(item).toMatchObject({ id: labRequestId, ownProgress: { status: 'received' } });
    expect(item).not.toHaveProperty('orderRoute');
    // No route (null) and a route not known (no key) are told apart on the row alone.
    expect(answer.leftOut).toEqual([]);
    // The medicines' routes are a read of their own.
    expect(answer.sections.medications!.items[0]!.orderRoute).toBeNull();
    expect(Object.keys(answer.sections).sort()).toEqual([...CHART_SECTIONS].sort());
  });

  it('reads a linked record\'s request route under that record, and no route without the lab section', async () => {
    const source = '123e4567-e89b-42d3-a456-426614174114';
    const sourceRequest = '123e4567-e89b-42d3-a456-426614174115';
    const linked = setup({ sourcePatientIds: [source],
      rows: { labRequests: [{ ...labRequest, requestPatientId: patientId },
        { ...labRequest, id: sourceRequest, requestPatientId: source, fromMergedRecord: true }] },
      routes: (asked, ids) => (asked === source ? [{ order_id: ids[0]!, summary: labRoute }] : []) });
    const items = (await linked.service.read(contextFor(ROLES.doctor!), patientId)).sections.openLabRequests!.items;
    expect(items.map((item) => item.orderRoute?.id ?? null)).toEqual([null, labRoute.id]);
    expect(linked.queries.filter((query) => query.sql.includes('ehr.order_route_summaries')
      && query.values[0] === 'lab_request').map((query) => query.values))
      .toEqual([['lab_request', patientId, [labRequestId]], ['lab_request', source, [sourceRequest]]]);
    const reception = setup();
    await reception.service.read(contextFor(ROLES.receptionist!), patientId);
    expect(reception.queries.some((query) => query.sql.includes('order_route_summaries'))).toBe(false);
  });

  it('gives a nurse the same sections as a doctor', async () => {
    const { service } = setup();
    const answer = await service.read(contextFor(ROLES.nurse!), patientId);
    expect(Object.keys(answer.sections).sort()).toEqual([...CHART_SECTIONS].sort());
    expect(answer.leftOut).toEqual([]);
  });

  it.each([
    ['receptionist', ['demographics', 'recentVisits']],
    ['lab', ['recentVisits', 'openLabRequests', 'recentResults']],
    ['pharmacist', ['medications', 'recentVisits']],
  ])('gives a %s only the sections its permissions allow and lists the rest as permission', async (role, shown) => {
    const { service, queries, identity, lab, progress } = setup();
    const answer = await service.read(contextFor(ROLES[role]!), patientId);
    expect(Object.keys(answer.sections).sort()).toEqual([...shown].sort());
    const hidden = CHART_SECTIONS.filter((section) => !shown.includes(section));
    expect(answer.leftOut).toEqual(hidden.map((section) => ({ section, reason: 'permission',
      message: LEFT_OUT_MESSAGES.permission })));
    // A section left out is never read: not in the database, not from another service.
    const read = queries.map((query) => query.sql);
    expect(read.includes(ownRecordOnly(ACTIVE_PROBLEMS_SQL))).toBe(shown.includes('problems'));
    expect(read.includes(ownRecordOnly(CURRENT_MEDICATIONS_SQL))).toBe(shown.includes('medications'));
    expect(read.includes(ownRecordOnly(OPEN_LAB_REQUESTS_SQL))).toBe(shown.includes('openLabRequests'));
    expect(read.includes(LATEST_VITALS_SQL)).toBe(false);
    expect(read.some((sql) => /recorded_allergies|imported_medical_records|clinical_notes/.test(sql))).toBe(false);
    expect(identity.staffPatientProfile).toHaveBeenCalledTimes(shown.includes('demographics') ? 1 : 0);
    expect(lab.staffReleasedResults).toHaveBeenCalledTimes(shown.includes('recentResults') ? 1 : 0);
    expect(progress.pharmacy).toHaveBeenCalledTimes(shown.includes('medications') ? 1 : 0);
    expect(progress.lab).toHaveBeenCalledTimes(shown.includes('openLabRequests') ? 1 : 0);
  });
});

describe('EHR-C4 chart summary: consent', () => {
  it('answers 403 CONSENT_REQUIRED without consent, audited as denied like its siblings, and reads nothing', async () => {
    const { service, database, audit, identity, lab, progress } = setup({ authorization: { allowed: false } });
    await expect(service.read(contextFor(ROLES.doctor!), patientId)).rejects.toMatchObject({ status: 403,
      code: 'CONSENT_REQUIRED' });
    expect(audit.record).toHaveBeenCalledTimes(1);
    expect(audit.record).toHaveBeenCalledWith(expect.objectContaining({ action: 'ehr.chart-summary.read',
      resourceType: 'chart-summary', outcome: 'denied', patientId, facilityId, purposeOfUse: 'direct-care',
      details: expect.objectContaining({ reason: 'identity_authorization' }) }));
    expect(database.withTransaction).not.toHaveBeenCalled();
    expect(identity.staffPatientProfile).not.toHaveBeenCalled();
    expect(lab.staffReleasedResults).not.toHaveBeenCalled();
    expect(progress.pharmacy).not.toHaveBeenCalled();
    expect(progress.lab).not.toHaveBeenCalled();
  });

  it('reads every list as of one moment, and refuses the whole chart when the access has ended since Identity said yes', async () => {
    const open = setup();
    await open.service.read(contextFor(ROLES.doctor!), patientId);
    expect(open.database.withTransaction).toHaveBeenCalledTimes(1);
    expect((open.database.withTransaction.mock.calls[0] as unknown[])[2]).toEqual({ isolationLevel: 'REPEATABLE READ' });
    for (const [permissions, purpose] of [[ROLES.doctor!, 'direct-care'], [ROLES.pharmacist!, 'direct-care'],
      [ROLES.doctor!, 'emergency']] as const) {
      const { service, queries, audit, identity, lab, progress } = setup({ readable: false,
        authorization: { allowed: true, breakGlass: purpose === 'emergency' } });
      await expect(service.read(contextFor(permissions, purpose), patientId)).rejects.toMatchObject({ status: 403,
        code: 'CONSENT_REQUIRED', message: 'Active consent and facility membership are required' });
      // Asked once more in a transaction of its own, before it is refused (a grant that was replaced meanwhile).
      const asked = { sql: CHART_READABLE_SQL, values: [patientId, facilityId] };
      expect(queries).toEqual([asked, asked]);
      expect(audit.record).toHaveBeenCalledTimes(1);
      expect(audit.record).toHaveBeenCalledWith(expect.objectContaining({ action: 'ehr.chart-summary.read',
        outcome: 'denied', patientId, details: expect.objectContaining({ reason: 'row_policy' }) }));
      for (const call of [audit.recordWithClient, identity.staffPatientProfile, lab.staffReleasedResults, progress.pharmacy,
        progress.lab]) expect(call).not.toHaveBeenCalled();
    }
  });

  it('answers only what the last attempt read when PostgreSQL has the transaction run again', async () => {
    jest.useFakeTimers({ now: new Date('2026-11-24T10:00:00Z'), doNotFake: ['nextTick', 'setImmediate'] });
    try {
      const summary = { ...labRoute, kind: 'prescription', effectiveState: 'completed', completedAt: '2026-11-18T12:00:00Z' };
      const slowRoute = (_patient: string, ids: readonly string[]) => {
        jest.setSystemTime(Date.now() + 1_600);
        jest.advanceTimersByTime(1_600);
        return ids.map((id) => ({ order_id: id, summary }));
      };
      const named = { ...result(prescriptionId, '2026-11-18T10:00:00Z'), sourceEhrOrderId: labRequestId, sourceEncounterId: encounterId };
      const results = async () => ({ ...newestPage, records: [named] });
      // The attempt that is cancelled reads a linked record, a dispensing taken back, the open request as one in error and
      // older counts, and its route reads use up their three seconds. Then all of that is changed.
      const first = (): Setup => ({ results, sourcePatientIds: [diagnosisId], requestsInError: [{ id: labRequestId }],
        rows: { labRequests: [], problems: [problem, problem] }, medicineRoutes: slowRoute, routes: slowRoute,
        imported: { readable: false, found: 9, newestAt: oldRecordAt },
        reports: (patient, ids) => { slowRoute(patient, ids); return ids.map((id) => ({ order_id: id,
          reports: [dispensingReport('a', 'dispensed'), dispensingReport('a', 'reversed')] })); } });
      const last = (): Setup => ({ results, sourcePatientIds: [], requestsInError: [], imported: undefined, reports: undefined,
        rows: { labRequests: [labRequest], problems: [problem] }, routes: () => [{ order_id: labRequestId, summary: labRoute }],
        medicineRoutes: () => [{ order_id: prescriptionId, summary: { ...summary, effectiveState: 'sent', completedAt: null } }] });
      const alone = setup(last());
      const expected = await alone.service.read(contextFor(ROLES.doctor!), patientId);
      expect(expected.sections.recentResults!.items[0]).toMatchObject({ labRequestId, encounterId });
      const options = first();
      const { service, database, audit, identity } = setup(options);
      const attempt = database.withTransaction.getMockImplementation()!;
      database.withTransaction.mockImplementation(async (context, operation) => {
        await attempt(context, operation);
        const { rows, ...others } = last();
        Object.assign(options, others);
        Object.assign(options.rows!, rows);
        return attempt(context, operation);
      });
      expect(await service.read(contextFor(ROLES.doctor!), patientId)).toEqual(expected);
      const rows = audit.recordWithClient.mock.calls.map((call) => (call as unknown[])[1] as { details: unknown });
      expect(rows).toHaveLength(2);
      expect(rows[0]!.details).toMatchObject({ viaMerge: true, sourcePatientIds: [diagnosisId] });
      expect(rows[1]).toEqual((alone.audit.recordWithClient.mock.calls[0] as unknown[])[1]);
      // Identity is asked once, and the row policies in each attempt.
      expect(identity.authorize).toHaveBeenCalledTimes(1);
    } finally { jest.useRealTimers(); }
  });
});

describe('EHR-C4 chart summary: other services down', () => {
  it('still answers when the laboratory is down: results unavailable, lab requests without progress', async () => {
    const { service } = setup({
      results: async () => { throw new DomainProblem(503, 'LAB_SERVICE_UNAVAILABLE', 'Lab service is unavailable'); },
      lab: (items) => new Map(items.map((item) => [item.id, LAB_PROGRESS_UNKNOWN])),
    });
    const answer = await service.read(contextFor(ROLES.doctor!), patientId);
    expect(answer.sections.recentResults).toBeUndefined();
    expect(answer.sections.openLabRequests?.items[0]?.ownProgress).toEqual(LAB_PROGRESS_UNKNOWN);
    expect(answer.leftOut).toEqual([
      { section: 'openLabRequests.ownProgress', reason: 'unavailable', message: LEFT_OUT_MESSAGES.labProgress },
      { section: 'recentResults', reason: 'unavailable', message: LEFT_OUT_MESSAGES.unavailable },
    ]);
    for (const section of ['demographics', 'problems', 'medications', 'allergies', 'latestVitals', 'recentVisits']) {
      expect(answer.sections).toHaveProperty(section);
    }
  });

  it('marks pharmacy progress unavailable and keeps the medicines when the pharmacy is down', async () => {
    const { service } = setup({ pharmacy: (items) => new Map(items.map((item) => [item.id, PHARMACY_PROGRESS_UNKNOWN])) });
    const answer = await service.read(contextFor(ROLES.doctor!), patientId);
    expect(answer.sections.medications?.items).toHaveLength(1);
    expect(answer.leftOut).toEqual([{ section: 'medications.ownProgress', reason: 'unavailable',
      message: LEFT_OUT_MESSAGES.pharmacyProgress }]);
  });

  it('leaves the patient card out as unavailable when Identity cannot be reached, and as permission when it refuses', async () => {
    const down = setup({ profile: async () => { throw new DomainProblem(503, 'IDENTITY_SERVICE_UNAVAILABLE', 'down'); } });
    expect((await down.service.read(contextFor(ROLES.doctor!), patientId)).leftOut).toEqual([
      { section: 'demographics', reason: 'unavailable', message: LEFT_OUT_MESSAGES.unavailable }]);
    const refused = setup({ profile: async () => { throw new DomainProblem(403, 'Forbidden', 'refused'); } });
    expect((await refused.service.read(contextFor(ROLES.doctor!), patientId)).leftOut).toEqual([
      { section: 'demographics', reason: 'permission', message: LEFT_OUT_MESSAGES.permission }]);
    const other = setup({ profile: async () => ({ patientId: encounterId, version: 1 }) });
    expect(leftOutSections(await other.service.read(contextFor(ROLES.doctor!), patientId))).toEqual(['demographics']);
  });

  it('answers results Lab refuses (403) as permission', async () => {
    const { service } = setup({ results: async () => { throw new DomainProblem(403, 'PATIENT_ACCESS_DENIED', 'no'); } });
    expect((await service.read(contextFor(ROLES.doctor!), patientId)).leftOut).toEqual([
      { section: 'recentResults', reason: 'permission', message: LEFT_OUT_MESSAGES.permission }]);
  });
});

describe('EHR-C4 chart summary: the patient\'s own allergies', () => {
  const kept = new Date('2025-03-02T10:00:00Z');
  it.each([['direct-care', false], ['emergency', true]] as const)(
    'has what their old Health ID kept until they first save here, in %s too, and is refused when the records are hidden',
    async (purpose, breakGlass) => {
      const read = (own: Record<string, unknown>) => setup({ authorization: { allowed: true, breakGlass },
        rows: { ownAllergies: [{ updated_at: kept, ...own }] } }).service.read(contextFor(ROLES.doctor!, purpose), patientId);
      const answer = await read({ allergies: 'Groundnuts (lips swell)', old_health_id: true, readable: true });
      expect(answer.sections.allergies?.patientReported).toEqual({ source: 'patient_reported',
        allergies: 'Groundnuts (lips swell)', updatedAt: kept, fromOldHealthId: true });
      await expect(read({ allergies: null, old_health_id: null, readable: false }))
        .rejects.toMatchObject({ status: 403, code: 'CONSENT_REQUIRED' });
    });
});

describe('EHR-C4 chart summary: break-glass (emergency)', () => {
  it('shows what the emergency read shows (allergies, completed visits) under a break-glass grant, nothing else', async () => {
    const { service, queries, audit, identity, lab, progress } = setup({ authorization: { allowed: true, breakGlass: true } });
    const answer = await service.read(contextFor(ROLES.doctor!, 'emergency'), patientId);
    expect(answer.purposeOfUse).toBe('emergency');
    expect(Object.keys(answer.sections).sort()).toEqual(['allergies', 'recentVisits']);
    expect(answer.leftOut).toEqual(['demographics', 'problems', 'medications', 'latestVitals', 'openLabRequests',
      'recentResults', 'importedRecords'].map((section) => ({ section, reason: 'permission',
      message: LEFT_OUT_MESSAGES.emergency })));
    expect(identity.authorize).toHaveBeenCalledWith(patientId, 'read_records', 'emergency', expect.anything());
    expect(queries.map((query) => query.sql)).toContain(ownRecordOnly(EMERGENCY_VISITS_SQL));
    expect(queries.map((query) => query.sql)).not.toContain(ownRecordOnly(RECENT_VISITS_SQL));
    expect(identity.staffPatientProfile).not.toHaveBeenCalled();
    expect(lab.staffReleasedResults).not.toHaveBeenCalled();
    expect(progress.pharmacy).not.toHaveBeenCalled();
    expect(progress.lab).not.toHaveBeenCalled();
    expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
      action: 'ehr.chart-summary.read', outcome: 'success', purposeOfUse: 'emergency' }));
  });

  it('refuses emergency purpose without a break-glass grant (403 CONSENT_REQUIRED, audited), as the emergency read does', async () => {
    const { service, audit, database } = setup({ authorization: { allowed: true, breakGlass: false } });
    await expect(service.read(contextFor(ROLES.doctor!, 'emergency'), patientId)).rejects.toMatchObject({
      status: 403, code: 'CONSENT_REQUIRED' });
    expect(audit.record).toHaveBeenCalledWith(expect.objectContaining({ action: 'ehr.chart-summary.read',
      outcome: 'denied', purposeOfUse: 'emergency' }));
    expect(database.withTransaction).not.toHaveBeenCalled();
  });

  it('refuses emergency purpose without both of the emergency read permissions, before asking Identity', async () => {
    const { service, identity } = setup({ authorization: { allowed: true, breakGlass: true } });
    await expect(service.read(contextFor(ROLES.pharmacist!, 'emergency'), patientId)).rejects.toMatchObject({
      status: 403, code: 'PERMISSION_DENIED' });
    expect(identity.authorize).not.toHaveBeenCalled();
  });

  it('keeps the emergency visit columns to the emergency read\'s own', () => {
    expect(EMERGENCY_VISITS_SQL).toContain("status = 'completed'");
    expect(EMERGENCY_VISITS_SQL).not.toContain('chief_complaint');
    expect(EMERGENCY_VISITS_SQL).toContain('facility_id = $2');
  });
});

describe('EHR-C4 chart summary: entered in error and bounded sizes', () => {
  const squash = (sql: string) => sql.replace(/\s+/g, ' ');
  const notInErrorVisit = (alias: string) => `not exists (select 1 from ehr.encounters e where e.id = ${alias}.encounter_id `
    + `and e.patient_id = ${alias}.patient_id and e.facility_id = ${alias}.facility_id and e.status = 'entered_in_error')`;

  it('leaves out anything entered in error, and anything recorded in a visit entered in error', () => {
    expect(squash(RECENT_VISITS_SQL)).toContain("status <> 'entered_in_error'");
    expect(squash(ACTIVE_PROBLEMS_SQL)).toContain("d.verification_status not in ('refuted', 'entered_in_error')");
    expect(squash(ACTIVE_PROBLEMS_SQL)).toContain("d.clinical_status in ('active', 'recurrence', 'relapse')");
    expect(squash(ACTIVE_PROBLEMS_SQL)).toContain(notInErrorVisit('d'));
    expect(squash(CURRENT_MEDICATIONS_SQL)).toContain("p.status in ('active', 'on_hold')");
    expect(squash(CURRENT_MEDICATIONS_SQL)).toContain(notInErrorVisit('p'));
    expect(squash(OPEN_LAB_REQUESTS_SQL)).toContain("l.status in ('active', 'on_hold')");
    expect(squash(OPEN_LAB_REQUESTS_SQL)).toContain(notInErrorVisit('l'));
    expect(squash(LATEST_VITALS_SQL)).toContain("e.status <> 'entered_in_error'");
    // ID-8b: the chart patient's rows and a linked record's, at this facility.
    for (const sql of [RECENT_VISITS_SQL, ACTIVE_PROBLEMS_SQL, CURRENT_MEDICATIONS_SQL, OPEN_LAB_REQUESTS_SQL]) {
      expect(squash(sql)).toMatch(
        /patient_id = any\(\(select identity\.patient_record_ids\(\$1::uuid\)\)::uuid\[\]\) and (\w\.)?facility_id = \$2/);
    }
  });

  it('reads only active recorded allergies (an allergy entered in error is left out)', async () => {
    const { service, queries } = setup();
    await service.read(contextFor(ROLES.doctor!), patientId);
    const allergies = queries.find((query) => query.sql.includes('from ehr.recorded_allergies'))!;
    expect(squash(allergies.sql)).toContain("status = 'active'");
    expect(allergies.values).toEqual([patientId]);
  });

  it('reads the newest lab requests of each kind first, so that a limit leaves the oldest out', () => {
    for (const sql of [OPEN_LAB_REQUESTS_SQL, RESULT_REQUESTS_SQL, RESULT_REQUESTS_IN_ERROR_SQL]) {
      expect(squash(sql)).toMatch(/ order by l\.created_at desc, l\.id desc limit \$3$/);
    }
  });

  it('asks for one row more than each limit and says when there are more', async () => {
    const many = (row: Record<string, unknown>, count: number) => Array.from({ length: count }, (_, index) => ({ ...row,
      id: `123e4567-e89b-42d3-a456-${String(426614175000 + index)}` }));
    const { service, queries } = setup({ rows: { visits: many(visit, CHART_LIMITS.recentVisits + 1),
      problems: many(problem, 3) } });
    const answer = await service.read(contextFor(ROLES.doctor!), patientId);
    expect(answer.sections.recentVisits?.items).toHaveLength(CHART_LIMITS.recentVisits);
    expect(answer.sections.recentVisits?.more).toBe(true);
    expect(answer.sections.problems).toMatchObject({ more: false });
    const limits = Object.fromEntries(queries.filter((query) => query.values.length === 3)
      .map((query) => [query.sql, query.values]));
    expect(limits[ownRecordOnly(RECENT_VISITS_SQL)]).toEqual([patientId, facilityId, CHART_LIMITS.recentVisits + 1]);
    expect(limits[ownRecordOnly(ACTIVE_PROBLEMS_SQL)]).toEqual([patientId, facilityId, CHART_LIMITS.problems + 1]);
    expect(limits[ownRecordOnly(CURRENT_MEDICATIONS_SQL)]).toEqual([patientId, facilityId, CHART_LIMITS.medications + 1]);
    expect(limits[ownRecordOnly(OPEN_LAB_REQUESTS_SQL)]).toEqual([patientId, facilityId, CHART_LIMITS.labRequestsRead + 1]);
    expect(limits[ownRecordOnly(RESULT_REQUESTS_SQL)]).toEqual([patientId, facilityId, CHART_LIMITS.resultRequestsRead]);
    expect(limits[ownRecordOnly(RESULT_REQUESTS_IN_ERROR_SQL)])
      .toEqual([patientId, facilityId, CHART_LIMITS.resultRequestsInErrorRead]);
    expect(CHART_LIMITS).toEqual({ recentVisits: 10, problems: 50, medications: 100, openLabRequests: 50,
      labRequestsRead: 200, finishedLabRequests: 5, allergies: 200, recentResults: 10, resultsBeingCorrected: 10,
      resultRequestsRead: 200, resultRequestsInErrorRead: 200, importedRecords: 50 });
    // Two calls to the laboratory at most, and one to the pharmacy.
    expect(CHART_LIMITS.labRequestsRead).toBe(2 * OWN_PROGRESS_BATCH);
    expect(CHART_LIMITS.medications).toBe(OWN_PROGRESS_BATCH);
  });

  it('answers the 10 newest released results of an older lab-api, reading at most a few pages from it', async () => {
    const pageOf = (start: number) => Array.from({ length: 200 }, (_, index) => result(
      `123e4567-e89b-42d3-a456-${String(426614180000 + start + index)}`,
      new Date(Date.UTC(2026, 0, 1) + (start + index) * 60_000).toISOString()));
    let calls = 0;
    const { service, lab } = setup({ results: async () => {
      calls += 1;
      return { records: pageOf((calls - 1) * 200), nextCursor: '123e4567-e89b-42d3-a456-426614179999' };
    } });
    const answer = await service.read(contextFor(ROLES.doctor!), patientId);
    // A cursor Lab repeats ends the reading (as the staff chat's reader does).
    expect(lab.staffReleasedResults).toHaveBeenCalledTimes(2);
    expect(answer.sections.recentResults?.complete).toBe(false);

    calls = 0;
    const paged = setup({ results: async () => {
      calls += 1;
      return { records: pageOf((calls - 1) * 200), nextCursor: `123e4567-e89b-42d3-a456-42661417${String(9000 + calls)}` };
    } });
    const many = await paged.service.read(contextFor(ROLES.doctor!), patientId);
    expect(paged.lab.staffReleasedResults).toHaveBeenCalledTimes(RESULT_PAGE_LIMIT);
    const items = many.sections.recentResults!.items;
    expect(items).toHaveLength(CHART_LIMITS.recentResults);
    expect(items.map((item) => item.recordedAt)).toEqual([...items.map((item) => item.recordedAt)].sort().reverse());
    expect(items[0]!.recordedAt).toBe(new Date(Date.UTC(2026, 0, 1) + (RESULT_PAGE_LIMIT * 200 - 1) * 60_000).toISOString());
    expect(many.sections.recentResults).toMatchObject({ more: true, complete: false });
  });

  it('writes every left-out message in plain words', () => {
    for (const message of Object.values(LEFT_OUT_MESSAGES)) {
      expect(message).toMatch(/^[A-Z][^_{}]+\.$/);
      expect(message.toLowerCase()).not.toContain('unverified');
    }
  });
});

describe('ID-8b chart summary: records linked by a merge (MR-CHART-1)', () => {
  const sourceId = '123e4567-e89b-42d3-a456-426614174301';
  const sourceVisitId = '123e4567-e89b-42d3-a456-426614174302';
  const fromSource = <Row extends Record<string, unknown>>(row: Row, id: string) =>
    ({ ...row, id, encounterId: sourceVisitId, fromMergedRecord: true });
  const LINKED = [RECENT_VISITS_SQL, EMERGENCY_VISITS_SQL, ACTIVE_PROBLEMS_SQL, CURRENT_MEDICATIONS_SQL,
    OPEN_LAB_REQUESTS_SQL, LATEST_VITALS_SQL, IMPORTED_PAPER_VISITS_SQL];

  it('reads every list through identity.patient_record_ids once, binding the chart patient once ($1)', () => {
    for (const sql of [...LINKED, MERGED_RECORDS_SQL]) {
      expect(sql.match(/identity\.patient_record_ids\(/g)).toHaveLength(1);
      expect(sql).toContain('(select identity.patient_record_ids($1::uuid))::uuid[]');
      expect(sql).not.toMatch(/patient_id = \$1\b/);
    }
    // fromMergedRecord is the row's own patient against the chart's.
    for (const sql of LINKED) expect(sql).toMatch(/patient_id <> \$1::uuid as "fromMergedRecord"/);
  });

  it('answers the linked record\'s rows with fromMergedRecord and the chart line, and audits viaMerge', async () => {
    const otherAllergy = '123e4567-e89b-42d3-a456-426614174303';
    const { service, queries, audit } = setup({ sourcePatientIds: [sourceId], rows: {
      visits: [visit, fromSource(visit, sourceVisitId)],
      problems: [problem, fromSource(problem, '123e4567-e89b-42d3-a456-426614174304')],
      medications: [fromSource(medicationRow, '123e4567-e89b-42d3-a456-426614174305')],
      labRequests: [fromSource(labRequest, '123e4567-e89b-42d3-a456-426614174306')],
      allergies: [allergyRow, { ...allergyRow, id: otherAllergy, fromMergedRecord: true }],
      vitals: [{ ...vitalRow, fromMergedRecord: true }],
    } });
    const answer = await service.read(contextFor(ROLES.doctor!), patientId);
    expect(answer.mergedRecords).toEqual({ included: true, count: 1 });
    expect(answer.sections.recentVisits?.items.map((item) => item.fromMergedRecord)).toEqual([false, true]);
    expect(answer.sections.problems?.items.map((item) => item.fromMergedRecord)).toEqual([false, true]);
    expect(answer.sections.medications?.items[0]).toMatchObject({ fromMergedRecord: true, encounterId: sourceVisitId });
    expect(answer.sections.openLabRequests?.items[0]).toMatchObject({ fromMergedRecord: true });
    expect(answer.sections.allergies?.recorded.map((item) => [item.id, item.fromMergedRecord]))
      .toEqual([[allergyId, false], [otherAllergy, true]]);
    expect(answer.sections.latestVitals?.measures.pulseBpm?.fromMergedRecord).toBe(true);
    // Every list binds the chart patient alone; the helper widens it in the database.
    for (const query of queries.filter((entry) => entry.sql.includes('identity.patient_record_ids'))) {
      expect(query.values[0]).toBe(patientId);
      expect(query.values.filter((value) => value === sourceId)).toEqual([]);
    }
    const row = (audit.recordWithClient.mock.calls[0] as unknown[])[1] as { details: Record<string, unknown> };
    expect(row.details).toMatchObject({ viaMerge: true, sourcePatientIds: [sourceId] });
  });

  it('includes the linked record in emergency mode too (break-glass on the kept record)', async () => {
    const { service } = setup({ authorization: { allowed: true, breakGlass: true }, sourcePatientIds: [sourceId],
      rows: { visits: [fromSource(visit, sourceVisitId)], allergies: [{ ...allergyRow, fromMergedRecord: true }] } });
    const answer = await service.read(contextFor(ROLES.doctor!, 'emergency'), patientId);
    expect(answer.mergedRecords).toEqual({ included: true, count: 1 });
    expect(answer.sections.recentVisits?.items[0]?.fromMergedRecord).toBe(true);
    expect(answer.sections.allergies?.recorded[0]?.fromMergedRecord).toBe(true);
  });

  it('answers no linked record when there is none (and after undo): included false, count 0, no viaMerge', async () => {
    const { service, audit, queries } = setup({ sourcePatientIds: [] });
    const answer = await service.read(contextFor(ROLES.doctor!), patientId);
    expect(answer.mergedRecords).toEqual({ included: false, count: 0 });
    const row = (audit.recordWithClient.mock.calls[0] as unknown[])[1] as { details: Record<string, unknown> };
    expect(row.details).not.toHaveProperty('viaMerge');
    // Asked before the first list, once the chart may be read; the recent visits then stop at their limit.
    expect(queries.slice(0, 2).map((query) => query.sql)).toEqual([CHART_READABLE_SQL, MERGED_RECORDS_SQL]);
    expect(queries.map((query) => query.sql)).toContain(ownRecordOnly(RECENT_VISITS_SQL));
  });

  it('marks a released result of a linked record by Lab\'s flag, or by the patient Lab answers', async () => {
    const flagged = { ...result('123e4567-e89b-42d3-a456-426614174401', '2026-11-18T10:00:00Z'), fromMergedRecord: true };
    const byPatient = { ...result('123e4567-e89b-42d3-a456-426614174402', '2026-11-18T09:00:00Z'), patientId: sourceId };
    const own = { ...result('123e4567-e89b-42d3-a456-426614174403', '2026-11-18T08:00:00Z'),
      patientId: patientId.toUpperCase() };
    const { service } = setup({ results: async () => ({ records: [flagged, byPatient, own], nextCursor: null }) });
    const answer = await service.read(contextFor(ROLES.doctor!), patientId);
    expect(answer.sections.recentResults?.items.map((item) => item.fromMergedRecord)).toEqual([true, true, false]);
  });

  it('on a schema without 0175 sends each list with the chart patient alone and answers no linked record', async () => {
    const { service, queries } = setup({ linked: false, sourcePatientIds: [sourceId] });
    const answer = await service.read(contextFor(ROLES.doctor!), patientId);
    expect(answer.mergedRecords).toEqual(NO_MERGED_RECORDS);
    expect(queries.some((query) => query.sql.includes('identity.patient_record_ids'))).toBe(false);
    // Visits, allergies, problems, medicines, latest vitals, open lab requests, old records, the paper records' visit,
    // the requests that a result may name and those of them in error.
    expect(queries.filter((query) => /patient_id = \$1::uuid/.test(query.sql))).toHaveLength(10);
    expect(queries.some((query) => query.sql.includes('(select array['))).toBe(false);
    expect(Object.keys(answer.sections).sort()).toEqual([...CHART_SECTIONS].sort());
  });
});

describe('Chart summary: a medicine\'s recorded length (prescribedTimePassed)', () => {
  const at = (n: number) => `123e4567-e89b-42d3-a456-${String(426614183000 + n)}`;
  const progress = (status: PharmacyOwnProgress['status'], dispensedAt: string | null = null): PharmacyOwnProgress =>
    ({ status, receivedAt: null, acceptedAt: null, dispensedAt, reversedAt: null });
  // 00:30 on 25 November in Lagos, still the 24th in UTC.
  beforeEach(() => { jest.useFakeTimers({ now: new Date('2026-11-24T23:30:00Z'), doNotFake: ['nextTick', 'setImmediate'] }); });
  afterEach(() => { jest.useRealTimers(); });
  /** The medicines answered for these rows, each with this progress in the own pharmacy. */
  const read = async (rows: Record<string, unknown>[], progressOf: (n: number) => PharmacyOwnProgress) => {
    const s = setup({ rows: { medications: rows.map((row, n) => ({ ...medicationRow, id: at(n), ...row })) },
      pharmacy: (items) => new Map(items.map((item) => [item.id, progressOf(Number(item.id.slice(-12)) - 426614183000)])) });
    const answer = await s.service.read(contextFor(ROLES.doctor!), patientId);
    return { ...s, answer, section: answer.sections.medications! };
  };
  const week = { durationValue: 7, durationUnit: 'day' };

  it('answers the length, the refills and whether the time has passed, in the Lagos day', async () => {
    const { section } = await read([week, { ...week, refillsAllowed: 2 }, { ...week, durationValue: 8 }, week, {}],
      (n) => (n === 3 ? progress('received') : progress('dispensed', '2026-11-18T09:05:00Z')));
    expect(section.items.map((item) => [item.durationValue, item.durationUnit, item.refillsAllowed,
      item.prescribedTimePassed, item.countedFrom])).toEqual([
      [7, 'day', 0, true, 'dispensed'], [7, 'day', 2, null, null], [8, 'day', 0, false, 'dispensed'],
      [7, 'day', 0, null, null], [null, null, 0, null, null]]);
  });

  it('counts from the prescribing day when the own pharmacy never received it, and never takes a row out', async () => {
    const rows = Array.from({ length: 100 }, () => week);
    const { section, progress: asked } = await read(rows, () => progress('not_received'));
    expect(section.items).toHaveLength(100);
    expect(section.more).toBe(false);
    expect(section.items.every((item) => item.status === 'active' && item.prescribedTimePassed === true
      && item.countedFrom === 'prescribed')).toBe(true);
    // One call to the pharmacy for all of them.
    expect(asked.pharmacy).toHaveBeenCalledTimes(1);
  });

  it('does not answer the time of the last change that the count uses', async () => {
    const { section } = await read([{ ...week, updatedAt: new Date('2026-11-20T08:00:00Z') }],
      () => progress('dispensed', '2026-11-18T09:05:00Z'));
    expect(section.items[0]).toMatchObject({ prescribedTimePassed: false, countedFrom: 'dispensed' });
    expect(section.items[0]).not.toHaveProperty('updatedAt');
  });

  it('says not known, and keeps the medicines, when the pharmacy cannot be reached', async () => {
    const { section, answer } = await read([week], () => PHARMACY_PROGRESS_UNKNOWN);
    expect(section.items[0]).toMatchObject({ durationValue: 7, prescribedTimePassed: null, countedFrom: null });
    expect(leftOutSections(answer)).toEqual(['medications.ownProgress']);
  });

  it('answers a stored unit it does not know as null', async () => {
    const { section } = await read([{ durationValue: 1, durationUnit: 'year' }], () => progress('not_received'));
    expect(section.items[0]).toMatchObject({ durationUnit: null, prescribedTimePassed: null });
  });
});

describe('Chart summary: medicines sent to another facility\'s pharmacy (orderRoute)', () => {
  const at = (n: number) => `123e4567-e89b-42d3-a456-${String(426614183500 + n)}`;
  const pharmacyRoute = (extra: Record<string, unknown> = {}) => ({ ...labRoute, kind: 'prescription',
    receivingFacility: { ...labRoute.receivingFacility, name: 'Fictional Pharmacy' }, ...extra });
  const notReceived = (items: readonly { id: string }[]) => new Map(items.map((item) => [item.id, { status: 'not_received',
    receivedAt: null, acceptedAt: null, dispensedAt: null, reversedAt: null } as PharmacyOwnProgress]));
  const passed = { durationValue: 7, durationUnit: 'day', startsOn: '2026-01-01', createdAt: new Date('2026-01-01T08:00:00Z'),
    updatedAt: new Date('2026-01-01T08:00:00Z') };
  const read = async (count: number, options: Setup) => {
    const s = setup({ rows: { medications: Array.from({ length: count }, (_, n) => ({ ...medicationRow, ...passed, id: at(n) })) },
      pharmacy: notReceived, ...options });
    const answer = await s.service.read(contextFor(ROLES.doctor!), patientId);
    return { ...s, answer, items: answer.sections.medications!.items };
  };

  it('answers each medicine\'s latest route, null for none, as the prescriptions list does', async () => {
    const { items, queries } = await read(3, { medicineRoutes: () => [{ order_id: at(1), summary: pharmacyRoute() },
      { order_id: at(2), summary: pharmacyRoute({ effectiveState: 'completed', completedAt: '2026-01-02T08:00:00Z' }) }] });
    expect(items.map((item) => [item.orderRoute?.effectiveState ?? item.orderRoute, item.prescribedTimePassed, item.countedFrom]))
      .toEqual([[null, true, 'prescribed'], ['sent', null, null], ['completed', true, 'dispensed']]);
    expect(items[1]!.orderRoute).toMatchObject({ kind: 'prescription', receivingFacility: { name: 'Fictional Pharmacy' } });
    // The prescription's own patient is only for the route read; the answer does not carry it.
    expect(JSON.stringify(items)).not.toContain('prescriptionPatientId');
    expect(queries.filter((query) => query.values[0] === 'prescription').map((query) => query.values))
      .toEqual([['prescription', patientId, [at(0), at(1), at(2)]], ['prescription', patientId, [at(2)], [labRoute.id]]]);
  });

  it('does not count a dispensing that the other pharmacy reversed, or that cannot be checked', async () => {
    const completed = pharmacyRoute({ effectiveState: 'completed', completedAt: '2026-01-02T08:00:00Z' });
    const reports: Record<string, unknown[]> = {
      [at(0)]: [dispensingReport('a', 'dispensed'), dispensingReport('a', 'reversed')],
      // Dispensed again after the reversal: the count starts then.
      [at(1)]: [dispensingReport('a', 'dispensed'), dispensingReport('a', 'reversed'),
        dispensingReport('b', 'dispensed', new Date(Date.now() - 86_400_000).toISOString())],
      [at(2)]: [dispensingReport('a', 'dispensed')],
    };
    const options: Setup = { medicineRoutes: (_patient, ids) => ids.map((id) => ({ order_id: id, summary: completed })) };
    const { items, queries } = await read(4, { ...options, reports: (_patient, ids) => ids.flatMap((id) =>
      (reports[id] ? [{ order_id: id, reports: reports[id] }] : [])) });
    expect(items.map((item) => [item.prescribedTimePassed, item.countedFrom]))
      .toEqual([[null, null], [false, 'dispensed'], [true, 'dispensed'], [null, null]]);
    expect(queries.filter((query) => query.sql === ROUTE_REPORTS_SQL).map((query) => query.values))
      .toEqual([['prescription', patientId, [at(0), at(1), at(2), at(3)], Array(4).fill(labRoute.id)]]);
    const failed = await read(1, { ...options, reports: () => { throw Object.assign(new Error('x'), { code: '57014' }); } });
    expect(failed.items[0]).toMatchObject({ prescribedTimePassed: null, countedFrom: null,
      orderRoute: { effectiveState: 'completed' } });
    expect(failed.answer.leftOut).toEqual([]);
  });

  describe('a dispensing that the other pharmacy took back (routeDispensingReversed)', () => {
    const completed = pharmacyRoute({ effectiveState: 'completed', completedAt: '2026-01-02T08:00:00Z' });
    const allCompleted: Setup = { medicineRoutes: (_patient, ids) => ids.map((id) => ({ order_id: id, summary: completed })) };
    const reversed = [dispensingReport('a', 'dispensed'), dispensingReport('a', 'reversed')];
    /** One medicine for each kind of prescription, in this order. */
    const kinds: [string, Record<string, unknown>][] = [
      ['a length that is counted', passed], ['an end date', { ...passed, endsOn: '2026-01-08' }],
      ['refills', { ...passed, refillsAllowed: 2 }], ['on hold', { ...passed, status: 'on_hold' }], ['no length', {}]];
    const medications = kinds.map(([, row], n) => ({ ...medicationRow, ...row, id: at(n) }));
    const all = medications.map((row) => row.id);
    const marks = (items: readonly object[]) =>
      items.map((item) => ('routeDispensingReversed' in item ? item.routeDispensingReversed : undefined));
    const reportReads = (queries: { sql: string; values: unknown[] }[]) => queries
      .filter((query) => query.sql === ROUTE_REPORTS_SQL).map((query) => [query.values[0], query.values[2]]);

    it('says so for every medicine whose route is completed, whatever its length', async () => {
      const { items, queries, answer } = await read(0, { ...allCompleted, rows: { medications },
        reports: (_patient, ids) => ids.map((id) => ({ order_id: id, reports: reversed })) });
      expect(items.map((item) => item.id)).toEqual(all);
      expect(marks(items)).toEqual([true, true, true, true, true]);
      // The route is answered as it is, and nothing is counted from what was taken back.
      expect(items.map((item) => [item.orderRoute?.effectiveState, item.prescribedTimePassed, item.countedFrom]))
        .toEqual(all.map(() => ['completed', null, null]));
      expect(reportReads(queries)).toEqual([['prescription', [at(0)]], ['prescription', [at(1), at(2), at(3), at(4)]]]);
      expect(answer.leftOut).toEqual([]);
    });

    it.each<[string, unknown[] | null, true | null | undefined]>([
      ['one dispensing, reversed', reversed, true],
      ['two, both reversed', [...reversed, dispensingReport('b', 'dispensed'), dispensingReport('b', 'reversed')], true],
      ['two, one of them reversed', [dispensingReport('b', 'dispensed'), ...reversed], undefined],
      ['dispensed again after the reversal', [...reversed, dispensingReport('b', 'dispensed', '2026-01-05T08:00:00Z')], undefined],
      ['one that stands', [dispensingReport('a', 'dispensed')], undefined],
      ['reports that name no dispensing', [{ ...dispensingReport('a', 'dispensed'), dispensingId: null },
        { ...dispensingReport('a', 'reversed'), dispensingId: null }], null],
      ['reports without a dispensing', [], null],
      ['no reports', null, null],
    ])('answers true when none stands any more, null when nobody can tell, else no key: %s', async (_what, reports, mark) => {
      const { items } = await read(0, { ...allCompleted, rows: { medications },
        reports: (_patient, ids) => ids.map((id) => ({ order_id: id, reports: reports as unknown[] })) });
      expect(marks(items)).toEqual(all.map(() => mark));
      if (mark === undefined) for (const item of items) expect(item).not.toHaveProperty('routeDispensingReversed');
    });

    it('says null for a medicine that the answer of the reports leaves out', async () => {
      const { items } = await read(0, { ...allCompleted, rows: { medications },
        reports: (_patient, ids) => ids.filter((id) => id !== at(2)).map((id) => ({ order_id: id, reports: reversed })) });
      expect(marks(items)).toEqual([true, true, null, true, true]);
    });

    it('asks only for completed routes that were not for the wrong person', async () => {
      const summaries = [pharmacyRoute(), { ...completed, wrongPatient: { reportedAt: '2026-01-03T08:00:00Z', late: false } }, { ...completed, endedKind: 'wrong_patient' },
        pharmacyRoute({ effectiveState: 'cancelled' }), completed];
      const { items, queries } = await read(0, { rows: { medications },
        medicineRoutes: (_patient, ids) => ids.map((id, n) => ({ order_id: id, summary: summaries[n] })),
        reports: (_patient, ids) => ids.map((id) => ({ order_id: id, reports: reversed })) });
      expect(marks(items)).toEqual([undefined, undefined, undefined, undefined, true]);
      expect(reportReads(queries)).toEqual([['prescription', [at(4)]]]);
    });

    it.each(['receiving_released', 'ordering_released', 'support'])('goes on after a completed route has ended as %s', async (endedKind) => {
      const ended = { ...completed, endedAt: '2026-01-04T08:00:00Z', endedKind };
      const withReports = async (reports: unknown[]) => (await read(0, { rows: { medications },
        medicineRoutes: (_patient, ids) => ids.map((id) => ({ order_id: id, summary: ended })),
        reports: (_patient, ids) => ids.map((id) => ({ order_id: id, reports })) })).items;
      expect(marks(await withReports(reversed))).toEqual([true, true, true, true, true]);
      const standing = await withReports([dispensingReport('a', 'dispensed')]);
      expect(marks(standing)).toEqual(all.map(() => undefined));
      expect(standing.map((item) => item.countedFrom)).toEqual(['dispensed', null, null, null, null]);
    });

    it('says null when what came back cannot be read, and only of the medicines in that read; without a route there is no key', async () => {
      const failing = (reads: number[]) => {
        let read = 0;
        return (_patient: string, ids: readonly string[]) => {
          read += 1;
          if (reads.includes(read)) throw Object.assign(new Error('fictional timeout'), { code: '57014' });
          return ids.map((id) => ({ order_id: id, reports: reversed }));
        };
      };
      for (const [reads, expected] of [[[1, 2], [null, null, null, null, null]],
        [[1], [null, true, true, true, true]], [[2], [true, null, null, null, null]]] as const) {
        const { items, answer } = await read(0, { ...allCompleted, rows: { medications }, reports: failing([...reads]) });
        expect(marks(items)).toEqual(expected);
        expect(items.map((item) => item.orderRoute?.effectiveState)).toEqual(all.map(() => 'completed'));
        expect(answer.leftOut).toEqual([]);
      }
      const noRoutes = await read(0, { rows: { medications }, medicineRoutes: () => {
        throw Object.assign(new Error('fictional timeout'), { code: '57014' }); } });
      for (const item of noRoutes.items) expect(item).not.toHaveProperty('routeDispensingReversed');
      expect(reportReads(noRoutes.queries)).toEqual([]);
    });

    it('asks for these last, so that no other answer loses time to it, and not at all when none is left', async () => {
      jest.useFakeTimers({ now: new Date('2026-11-24T10:00:00Z'), doNotFake: ['nextTick', 'setImmediate'] });
      try {
        const sentTest = { ...labRequest, id: at(50) };
        const run = (ms: number) => read(0, { ...allCompleted, rows: { medications, labRequests: [sentTest] },
          routes: (_patient, ids) => ids.map((id) => ({ order_id: id, summary: { ...labRoute, effectiveState: 'completed',
            completedAt: '2026-01-02T08:00:00Z' } })),
          reports: (_patient, ids, kind) => {
            jest.setSystemTime(Date.now() + ms);
            jest.advanceTimersByTime(ms);
            return ids.map((id) => ({ order_id: id, reports: kind === 'prescription' ? reversed : [resultReport('a', 1, 'released')] }));
          } });
        const quick = await run(0);
        expect(reportReads(quick.queries)).toEqual([['prescription', [at(0)]], ['lab_request', [at(50)]],
          ['prescription', [at(1), at(2), at(3), at(4)]]]);
        // Three seconds are used up: the two reads before have their answers, this one is not started.
        const slow = await run(1_500);
        expect(reportReads(slow.queries)).toEqual([['prescription', [at(0)]], ['lab_request', [at(50)]]]);
        expect(marks(slow.items)).toEqual([true, null, null, null, null]);
        expect(slow.answer.sections.openLabRequests!.finished.count).toBe(1);
        expect(slow.answer.leftOut).toEqual([]);
      } finally { jest.useRealTimers(); }
    });

    it('asks for a linked record\'s medicines under that record', async () => {
      const source = '123e4567-e89b-42d3-a456-426614174114';
      const { items, queries } = await read(0, { ...allCompleted, sourcePatientIds: [source],
        rows: { medications: medications.map((row, n) => ({ ...row, prescriptionPatientId: n === 4 ? source : patientId })) },
        reports: (_patient, ids) => ids.map((id) => ({ order_id: id, reports: reversed })) });
      expect(marks(items)).toEqual([true, true, true, true, true]);
      expect(queries.filter((query) => query.sql === ROUTE_REPORTS_SQL).map((query) => query.values.slice(1, 3)))
        .toEqual([[patientId, [at(0)]], [patientId, [at(1), at(2), at(3)]], [source, [at(4)]]]);
    });
  });

  it('leaves orderRoute out, says nothing in leftOut and changes no other section when the routes cannot be read', async () => {
    const { items, answer } = await read(2, { medicineRoutes: () => {
      throw Object.assign(new Error('fictional timeout'), { code: '57014' }); } });
    expect(items).toHaveLength(2);
    for (const item of items) {
      expect(item).not.toHaveProperty('orderRoute');
      // It may be waiting at another pharmacy: the prescribing day alone is not enough.
      expect(item).toMatchObject({ durationValue: 7, prescribedTimePassed: null, countedFrom: null,
        ownProgress: { status: 'not_received' } });
    }
    expect(answer.leftOut).toEqual([]);
    // The lab requests' routes are a read of their own.
    expect(answer.sections.openLabRequests!.items[0]!.orderRoute).toBeNull();
  });

  it('reads a linked record\'s prescription under that record', async () => {
    const source = '123e4567-e89b-42d3-a456-426614174114';
    const { items, queries } = await read(0, { sourcePatientIds: [source], rows: { medications: [medicationRow,
      { ...medicationRow, id: at(7), prescriptionPatientId: source, fromMergedRecord: true }] },
    medicineRoutes: (asked, ids) => (asked === source ? [{ order_id: ids[0]!, summary: pharmacyRoute() }] : []) });
    expect(items.map((item) => item.orderRoute?.effectiveState ?? null)).toEqual([null, 'sent']);
    expect(queries.filter((query) => query.values[0] === 'prescription').map((query) => query.values))
      .toEqual([['prescription', patientId, [prescriptionId]], ['prescription', source, [at(7)]]]);
  });

  it('puts those over by their own dates after the ones still running, before the newest first', () => {
    const order = CURRENT_MEDICATIONS_SQL.slice(CURRENT_MEDICATIONS_SQL.lastIndexOf('order by')).replace(/\s+/g, ' ');
    expect(order).toMatch(/^order by \(p\.status = 'active' and p\.ends_on is null and p\.duration_value is not null .*\), p\.created_at desc, p\.id desc limit \$3$/);
  });
});

describe('Chart summary: older history (importedRecords)', () => {
  const paperVisit = { encounterId, signedNotes: 2, unsignedNotes: 1, fromMergedRecord: false };
  const read = async (options: Setup = {}, permissions = ROLES.doctor!) => {
    const s = setup(options);
    const answer = await s.service.read(contextFor(permissions), patientId);
    return { ...s, answer, section: answer.sections.importedRecords };
  };

  it('counts the old records up to fifty and says when there are more', async () => {
    const { section, queries } = await read({ imported: { readable: true, found: 51, newestAt: oldRecordAt },
      paperVisits: [paperVisit] });
    expect(section).toEqual({ count: 50, more: true, newestAt: oldRecordAt, paperVisits: [paperVisit] });
    expect(queries.find((query) => query.sql === IMPORTED_RECORDS_SQL)?.values).toEqual([patientId, 51]);
    expect((await read({ imported: { readable: true, found: 50, newestAt: oldRecordAt } })).section)
      .toMatchObject({ count: 50, more: false });
    expect((await read({ imported: { readable: true, found: 0, newestAt: null } })).section)
      .toEqual({ count: 0, more: false, newestAt: null, paperVisits: [] });
  });

  it.each([[{ readable: false, found: 0, newestAt: null }], [{ readable: null, found: 0, newestAt: null }]])(
    'leaves the section out as unavailable, never a count of 0, when the rows are hidden (%j)', async (imported) => {
      const { answer, section, queries, audit } = await read({ imported });
      expect(section).toBeUndefined();
      expect(answer.leftOut).toEqual([{ section: 'importedRecords', reason: 'unavailable',
        message: LEFT_OUT_MESSAGES.unavailable }]);
      expect(queries.some((query) => query.sql.includes('from ehr.clinical_notes'))).toBe(false);
      const row = (audit.recordWithClient.mock.calls[0] as unknown[])[1] as { details: { counts: Record<string, number> } };
      expect(row.details.counts).not.toHaveProperty('importedRecords');
    });

  it('counts the old records of the chart patient alone, and the paper visits through the merge link', async () => {
    const source = '123e4567-e89b-42d3-a456-426614174301';
    const { section, queries } = await read({ sourcePatientIds: [source],
      paperVisits: [paperVisit, { ...paperVisit, encounterId: source, fromMergedRecord: true }] });
    expect(section?.paperVisits?.map((entry) => entry.fromMergedRecord)).toEqual([false, true]);
    expect(IMPORTED_RECORDS_SQL).not.toContain('patient_record_ids');
    expect(queries.find((query) => query.sql === IMPORTED_PAPER_VISITS_SQL)?.values).toEqual([patientId, facilityId]);
  });

  it('answers the paper visits only to a reader who may read visits, and says that they were left out', async () => {
    const { answer, section, queries } = await read({ paperVisits: [paperVisit] }, ['ehr.note.read']);
    expect(section).toEqual({ count: 3, more: false, newestAt: oldRecordAt });
    expect(queries.some((query) => query.sql.includes('from ehr.clinical_notes'))).toBe(false);
    expect(answer.leftOut.at(-1)).toEqual({ section: 'importedRecords.paperVisits', reason: 'permission',
      message: LEFT_OUT_MESSAGES.permission });
  });

  it('is not read at all without permission to read notes', async () => {
    const { section, queries, answer } = await read({}, ['ehr.encounter.read']);
    expect(section).toBeUndefined();
    expect(leftOutSections(answer)).toContain('importedRecords');
    expect(queries.some((query) => query.sql === IMPORTED_RECORDS_SQL)).toBe(false);
  });
});

describe('Chart summary: the lab request and visit that a result answers', () => {
  const at = (n: number) => `123e4567-e89b-42d3-a456-${String(426614186000 + n)}`;
  const requests = [{ id: at(101), encounterId: at(201) }, { id: at(102), encounterId: at(202) }];
  /** A result as lab-api answers it, with the ids of its order. */
  const row = (n: number, order: Record<string, unknown>) => ({ ...result(at(n), `2026-11-18T10:0${n}:00Z`), ...order });
  const correcting = { version: '1:pending:x', fields: { correctionPending: true, releasedInError: false } };
  const read = async (records: unknown[], options: Setup & { permissions?: readonly string[] } = {}) => {
    const s = setup({ results: async () => ({ ...newestPage, records }), resultRequests: requests, ...options });
    const answer = await s.service.read(contextFor(options.permissions ?? ROLES.doctor!), patientId);
    const { items, beingCorrected } = answer.sections.recentResults!;
    const orders = [...items, ...beingCorrected!.items].map((item) => [item.id, item.labRequestId, item.encounterId]);
    return { ...s, answer, items, beingCorrected: beingCorrected!.items, orders, text: JSON.stringify(answer.sections.recentResults) };
  };

  it('answers both ids, on a released result and on one being corrected, when the chart\'s own requests hold the pair', async () => {
    const { orders, items, beingCorrected, text } = await read([
      row(1, { sourceEhrOrderId: at(101), sourceEncounterId: at(201) }),
      row(2, { sourceEhrOrderId: at(102).toUpperCase(), sourceEncounterId: at(202), ...correcting })]);
    expect(orders).toEqual([[at(1), at(101), at(201)], [at(2), at(102), at(202)]]);
    expect(beingCorrected).toEqual([{ id: at(2), title: 'Malaria smear', recordedAt: '2026-11-18T10:02:00Z',
      collectedAt: null, releasedInError: false, fromMergedRecord: false, labRequestId: at(102), encounterId: at(202) }]);
    expect(items[0]).toMatchObject({ title: 'Malaria smear', fromMergedRecord: false });
    // Under these names only.
    expect(text).not.toMatch(/sourceEhrOrderId|sourceEncounterId/);
  });

  it.each<[string, Record<string, unknown>]>([
    ['another request', { sourceEhrOrderId: at(103), sourceEncounterId: at(201) }],
    ['the request of another visit', { sourceEhrOrderId: at(101), sourceEncounterId: at(202) }],
    ['a request without its visit', { sourceEhrOrderId: at(101) }],
    ['no order that the reader may see (null)', { sourceEhrOrderId: null, sourceEncounterId: null }],
    ['an older laboratory, which names none', {}],
    ['ids under the summary\'s own names', { labRequestId: at(101), encounterId: at(201) }],
    ['ids of another kind', { sourceEhrOrderId: { id: at(101) }, sourceEncounterId: [at(201)] }],
  ])('leaves both keys out for %s, and keeps the row', async (_what, order) => {
    const { items, beingCorrected, text } = await read([row(1, order), row(2, { ...order, ...correcting })]);
    expect([items.length, beingCorrected.length]).toEqual([1, 1]);
    for (const item of [...items, ...beingCorrected]) {
      expect(item).not.toHaveProperty('labRequestId');
      expect(item).not.toHaveProperty('encounterId');
    }
    expect(text).not.toMatch(/sourceEhrOrderId|sourceEncounterId/);
  });

  it('checks them in the one authorized transaction, and only for a reader of both sections', async () => {
    const order = { sourceEhrOrderId: at(101), sourceEncounterId: at(201) };
    const { queries, identity, database, audit } = await read([row(1, order)]);
    expect(queries.filter((query) => query.sql === ownRecordOnly(RESULT_REQUESTS_SQL)).map((query) => query.values))
      .toEqual([[patientId, facilityId, 200]]);
    expect([identity.authorize, database.withTransaction, audit.recordWithClient].map((call) => call.mock.calls.length))
      .toEqual([1, 1, 1]);
    // Counts only: no id of a result, a request or a visit is in the audit row.
    expect(JSON.stringify((audit.recordWithClient.mock.calls[0] as unknown[])[1])).not.toContain(at(101));
    const noRequests = await read([row(1, order)], { permissions: ROLES.doctor!.filter((item) => item !== 'ehr.lab-request.read') });
    expect(noRequests.orders).toEqual([[at(1), undefined, undefined]]);
    // Of the requests, only which are in error is read for this reader.
    expect(noRequests.queries.map((query) => query.sql).filter((sql) => sql.includes('ehr.lab_requests')))
      .toEqual([ownRecordOnly(RESULT_REQUESTS_IN_ERROR_SQL)]);
    const noResults = setup();
    await noResults.service.read(contextFor(ROLES.doctor!.filter((item) => item !== 'lab.result.released.read')), patientId);
    expect(noResults.queries.some((query) => query.sql === ownRecordOnly(RESULT_REQUESTS_SQL))).toBe(false);
    expect(noResults.queries.some((query) => query.sql === ownRecordOnly(RESULT_REQUESTS_IN_ERROR_SQL))).toBe(false);
  });

  it('takes the open requests from the list just read, and reads only the others for it', async () => {
    const open = { ...labRequest, id: at(103), encounterId: at(203) };
    const { orders } = await read([row(1, { sourceEhrOrderId: at(103), sourceEncounterId: at(203) }),
      row(2, { sourceEhrOrderId: at(101), sourceEncounterId: at(201) })], { rows: { labRequests: [open] } });
    expect(orders).toEqual([[at(2), at(101), at(201)], [at(1), at(103), at(203)]]);
    // Every row read costs a consent check, so the open ones are not read a second time.
    expect(RESULT_REQUESTS_SQL).toContain("l.status not in ('active', 'on_hold', 'entered_in_error')");
  });

  it('reads the requests of a linked record too, but none entered in error', async () => {
    const source = '123e4567-e89b-42d3-a456-426614174301';
    const { orders, queries } = await read([row(1, { sourceEhrOrderId: at(101), sourceEncounterId: at(201), fromMergedRecord: true })],
      { sourcePatientIds: [source] });
    expect(orders).toEqual([[at(1), at(101), at(201)]]);
    expect(queries.map((query) => query.sql)).toContain(RESULT_REQUESTS_SQL);
    expect(RESULT_REQUESTS_SQL).toContain("e.status = 'entered_in_error'");
  });

  describe('a request or visit entered in error (requestInError)', () => {
    const inError = { requestsInError: [{ id: at(103) }] };
    const named = (n: number, extra: Record<string, unknown> = {}) =>
      row(n, { sourceEhrOrderId: at(103), sourceEncounterId: at(203), ...extra });

    it('marks the result in place of both ids, released or being corrected, and answers its value as it is', async () => {
      const { items, beingCorrected, text } = await read([
        named(1, { fields: { test: 'Malaria smear', textValue: 'Fictional positive' } }), named(2, correcting),
        row(3, { sourceEhrOrderId: at(101), sourceEncounterId: at(201) })], inError);
      // Newest first, whatever its request is.
      expect(items.map((item) => item.id)).toEqual([at(3), at(1)]);
      expect(items[1]).toEqual({ ...result(at(1), '2026-11-18T10:01:00Z'), fromMergedRecord: false, requestInError: true,
        fields: { test: 'Malaria smear', textValue: 'Fictional positive' } });
      expect(beingCorrected).toEqual([{ id: at(2), title: 'Malaria smear', recordedAt: '2026-11-18T10:02:00Z',
        collectedAt: null, releasedInError: false, fromMergedRecord: false, requestInError: true }]);
      expect(items[0]).toMatchObject({ labRequestId: at(101), encounterId: at(201) });
      expect(items[0]).not.toHaveProperty('requestInError');
      expect(text).not.toContain(at(103));
    });

    it.each<[string, Record<string, unknown>]>([
      ['in capitals', { sourceEhrOrderId: at(103).toUpperCase(), sourceEncounterId: at(203).toUpperCase() }],
      ['with another visit', { sourceEncounterId: at(201) }],
      ['with no visit', { sourceEncounterId: null }],
    ])('goes by the request that Lab names, %s', async (_what, order) => {
      const { items } = await read([named(1, order)], inError);
      expect(items[0]).toMatchObject({ requestInError: true });
      expect(items[0]).not.toHaveProperty('labRequestId');
    });

    it('is not named when the chart holds no such request in error, nor taken from Lab under the summary\'s name', async () => {
      const { items, beingCorrected } = await read([named(1, { sourceEhrOrderId: at(104), requestInError: true }),
        row(2, { requestInError: true, ...correcting }), named(3, { sourceEhrOrderId: null })], inError);
      expect([items.length, beingCorrected.length]).toEqual([2, 1]);
      for (const item of [...items, ...beingCorrected]) expect(item).not.toHaveProperty('requestInError');
    });

    it('says it to whoever sees the result, also without the permission to open requests', async () => {
      const permissions = ROLES.doctor!.filter((item) => item !== 'ehr.lab-request.read');
      const { items, beingCorrected, queries, answer, audit } = await read([named(1), named(2, correcting),
        row(3, { sourceEhrOrderId: at(101), sourceEncounterId: at(201) })], { ...inError, permissions });
      expect(items.map((item) => [item.id, item.requestInError, item.labRequestId]))
        .toEqual([[at(3), undefined, undefined], [at(1), true, undefined]]);
      expect(beingCorrected[0]).toMatchObject({ requestInError: true });
      expect(answer.leftOut).toContainEqual(expect.objectContaining({ section: 'openLabRequests', reason: 'permission' }));
      expect(queries.some((query) => query.sql === ownRecordOnly(RESULT_REQUESTS_SQL))).toBe(false);
      expect(JSON.stringify((audit.recordWithClient.mock.calls[0] as unknown[])[1])).not.toContain(at(103));
    });

    it('goes before the ids, should the chart hold the same request as an open one too', async () => {
      const open = { ...labRequest, id: at(103), encounterId: at(203) };
      const { items, queries } = await read([named(1)], { ...inError, rows: { labRequests: [open] } });
      expect(items[0]).toMatchObject({ requestInError: true });
      expect(items[0]).not.toHaveProperty('labRequestId');
      // The last of the chart's own reads; then whether the access is still in force.
      expect(queries.at(-1)!.sql).toBe(CHART_READABLE_SQL);
      expect(queries.at(-2)!.sql).toBe(ownRecordOnly(RESULT_REQUESTS_IN_ERROR_SQL));
    });

    it('reads them by themselves, by their own status or their visit\'s, for the linked records too', async () => {
      const { queries } = await read([named(1)], { ...inError, sourcePatientIds: ['123e4567-e89b-42d3-a456-426614174301'] });
      expect(queries.filter((query) => query.sql === RESULT_REQUESTS_IN_ERROR_SQL).map((query) => query.values))
        .toEqual([[patientId, facilityId, 200]]);
      expect(RESULT_REQUESTS_IN_ERROR_SQL.replace(/\s+/g, ' ')).toContain("(l.status = 'entered_in_error' or l.encounter_id = any(");
      expect(RESULT_REQUESTS_IN_ERROR_SQL).toContain("e.status = 'entered_in_error'");
      expect(RESULT_REQUESTS_IN_ERROR_SQL.match(/facility_id = \$2/g)).toHaveLength(2);
    });
  });
});

describe('Chart summary: released results being corrected (recentResults.beingCorrected)', () => {
  const at = (n: number) => `123e4567-e89b-42d3-a456-${String(426614185000 + n)}`;
  /** A marked row as lab-api answers it: no value, and the version text of the last released version. */
  const marked = (n: number, recordedAt: string, extra: Record<string, unknown> = {}, fields: Record<string, unknown> = {}) => ({
    id: at(n), version: `1:pending:${at(n)}`, title: 'Fictional potassium', recordedAt, effectiveAt: '2026-11-17T07:00:00Z',
    fields: { test: 'Fictional potassium', codeSystem: null, code: null, specimen: 'serum', collectedAt: '2026-11-17T07:00:00Z',
      releasedAt: recordedAt, correctionPending: true, releasedInError: false, ...fields }, fromMergedRecord: false, ...extra });
  const recentResults = async (results: Setup['results']) => {
    const s = setup({ results });
    const answer = await s.service.read(contextFor(ROLES.doctor!), patientId);
    return { ...s, answer, section: answer.sections.recentResults };
  };
  const page = (records: unknown[], extra: Record<string, unknown> = {}) => async () => ({ ...newestPage, records, ...extra });
  /** The page of an older lab-api, which knows no marks. */
  const olderPage = (records: unknown[], nextCursor: string | null = null) => async () => ({ records, nextCursor });
  const day = (n: number) => new Date(Date.UTC(2026, 0, n)).toISOString();

  it('lists them apart, with the test, its last release and no value, and never among the released results', async () => {
    const { section } = await recentResults(page([
      result(at(1), '2026-11-18T10:00:00Z'), marked(2, '2026-11-16T10:00:00Z'),
      marked(3, '2026-11-17T10:00:00Z', { fromMergedRecord: true }, { releasedInError: true })]));
    expect(section).toEqual({ items: [expect.objectContaining({ id: at(1) })], more: false, complete: true, beingCorrected: {
      items: [
        { id: at(3), title: 'Fictional potassium', recordedAt: '2026-11-17T10:00:00Z', collectedAt: '2026-11-17T07:00:00Z',
          releasedInError: true, fromMergedRecord: true },
        { id: at(2), title: 'Fictional potassium', recordedAt: '2026-11-16T10:00:00Z', collectedAt: '2026-11-17T07:00:00Z',
          releasedInError: false, fromMergedRecord: false },
      ], more: false } });
  });

  it('says none is being corrected, with an empty list, only when Lab confirmed that it marks them', async () => {
    expect((await recentResults(page([result(at(1), '2026-11-18T10:00:00Z')]))).section?.beingCorrected)
      .toEqual({ items: [], more: false });
    // An older lab-api answers the page of before: the key is left out, so it reads as not known.
    const older = (await recentResults(olderPage([result(at(1), '2026-11-18T10:00:00Z')]))).section;
    expect(older).toEqual({ items: [expect.objectContaining({ id: at(1) })], more: false, complete: true });
    expect(older).not.toHaveProperty('beingCorrected');
  });

  it('takes the newest results and whether there are more from Lab, in one read, and calls them complete', async () => {
    const newest = Array.from({ length: 10 }, (_, n) => result(at(100 + n), day(200 + n)));
    const { section, lab } = await recentResults(page([...newest, marked(1, day(1))], { moreReleased: true }));
    expect([section?.items.map((item) => item.id), section?.more, section?.complete]).toEqual(
      [newest.map((item) => item.id).reverse(), true, true]);
    expect(section?.beingCorrected).toMatchObject({ items: [{ id: at(1) }], more: false });
    expect(lab.staffReleasedResults).toHaveBeenCalledTimes(1);
    // The other way round: these are all the released ones, and there are more being corrected.
    const other = (await recentResults(page([...newest, marked(1, day(1))], { moreBeingCorrected: true }))).section;
    expect([other?.more, other?.complete, other?.beingCorrected?.more]).toEqual([false, true, true]);
  });

  it('orders both kinds by the last release, whatever the ids, and those of the same moment by id, once each', async () => {
    const linked = { ...result(at(7), day(300)), fromMergedRecord: true };
    // Corrected and released again: the second version, at the time of its release.
    const again = { ...result(at(5), day(302)), version: `2:${at(5)}`, fields: { revisionKind: 'correction', numericValue: '4.9' } };
    const { section } = await recentResults(page([result(at(4), day(300)), linked, again, result(at(1), day(304)),
      result(at(9), day(303)), marked(2, day(301)), marked(8, day(1), { fromMergedRecord: true }), marked(3, day(301))]));
    expect(section?.items.map((item) => [item.id, item.version, item.fromMergedRecord])).toEqual([[at(1), `1:${at(1)}`, false],
      [at(9), `1:${at(9)}`, false], [at(5), `2:${at(5)}`, false], [at(7), `1:${at(7)}`, true], [at(4), `1:${at(4)}`, false]]);
    expect(section?.beingCorrected?.items.map((item) => [item.id, item.fromMergedRecord])).toEqual(
      [[at(3), false], [at(2), false], [at(8), true]]);
    expect(section?.complete).toBe(true);
  });

  it('goes by the release and not by when the sample was taken, on the new page and on an older lab-api\'s', async () => {
    // The later the release, the older the sample: a correction of an old sample that was released today stands first.
    const taken = (n: number) => ({ effectiveAt: day(400 - n) });
    const some = (count: number) => Array.from({ length: count }, (_, n) => ({ ...result(at(100 + n), day(200 + n)), ...taken(n) }));
    const newestFew = (count: number, from: number) => Array.from({ length: count }, (_, n) => at(from - n));
    const { section } = await recentResults(page([...some(3), ...[1, 2, 3].map((n) => marked(n, day(n), taken(n)))]));
    expect(section?.items.map((item) => item.id)).toEqual(newestFew(3, 102));
    expect(section?.beingCorrected?.items.map((item) => item.id)).toEqual(newestFew(3, 3));
    // Of more than ten, those released first are the ones that are not shown.
    const older = (await recentResults(olderPage(some(12)))).section;
    expect([older?.items.map((item) => item.id), older?.more, older?.complete]).toEqual([newestFew(10, 111), true, true]);
  });

  it.each<[string, Record<string, unknown>]>([
    ['another word than marked', { corrections: true }],
    ['an empty word', { corrections: '' }],
    ['no word of the marks', { corrections: undefined }],
    ['no word on more released ones', { moreReleased: undefined }],
    ['no word on more being corrected', { moreBeingCorrected: undefined }],
    ['odd words on both', { moreReleased: 'false', moreBeingCorrected: 0 }],
    ['a text on more released ones', { moreReleased: 'false' }],
    ['null on more released ones', { moreReleased: null }],
    ['a text on more being corrected', { moreBeingCorrected: 'false' }],
    ['null on more being corrected', { moreBeingCorrected: null }],
    ['the marks and nothing else', { moreReleased: undefined, moreBeingCorrected: undefined }],
  ])('neither confirms the corrections nor calls the list complete for half of the new answer: %s', async (_what, extra) => {
    const { section } = await recentResults(page([result(at(2), day(2)), marked(1, day(3), {}, { numericValue: '5.1' })], extra));
    expect(section).toEqual({ items: [expect.objectContaining({ id: at(2) })], more: true, complete: false });
    expect(JSON.stringify(section)).not.toContain('5.1');
    // Nor when no row of it is marked.
    expect((await recentResults(page([result(at(2), day(2))], extra))).section).toEqual(section);
  });

  it('does not take the marks with a cursor for the whole answer, and reads on without asking for them', async () => {
    const { section, lab } = await recentResults(async (cursor) => (cursor ? { records: [result(at(2), day(2))], nextCursor: null }
      : { ...newestPage, records: [result(at(3), day(3)), marked(1, day(1))], nextCursor: at(3) }));
    expect(section).toEqual({ items: [expect.objectContaining({ id: at(3) }), expect.objectContaining({ id: at(2) })],
      more: true, complete: false });
    expect((lab.staffReleasedResults.mock.calls as unknown[][]).map((call) => [call[2], call[4]])).toEqual(
      [[undefined, { markCorrections: true }], [at(3), { markCorrections: false }]]);
  });

  it('does not call the list complete when a later page answers as the new one does (images of both ages behind one address)', async () => {
    const { section } = await recentResults(async (cursor) => (cursor ? { ...newestPage, records: [marked(1, day(1))] }
      : { records: [result(at(2), day(2))], nextCursor: at(2) }));
    expect(section).toEqual({ items: [expect.objectContaining({ id: at(2) })], more: true, complete: false });
  });

  it('shows a result that came in both groups as being corrected only, and does not call the list complete', async () => {
    const twice = { ...result(at(1), day(9)), fields: { numericValue: '5.1' } };
    const { section } = await recentResults(page([twice, result(at(2), day(2)), marked(1, day(9))]));
    expect([section?.items.map((item) => item.id), section?.complete, section?.more]).toEqual([[at(2)], false, true]);
    expect(section?.beingCorrected?.items.map((item) => item.id)).toEqual([at(1)]);
    expect(JSON.stringify(section)).not.toContain('5.1');
  });

  it('shows a result that came twice in one group once, by its last release, and does not call the list complete', async () => {
    const again = { ...result(at(1), day(3)), version: '2:again' };
    for (const answer of [page, olderPage]) {
      const { section } = await recentResults(answer([result(at(1), day(1)), again, result(at(2), day(2))]));
      expect([section?.items.map((item) => [item.id, item.version]), section?.more, section?.complete]).toEqual(
        [[[at(1), '2:again'], [at(2), `1:${at(2)}`]], true, false]);
    }
    const { section } = await recentResults(page([result(at(2), day(2)), marked(1, day(1)), marked(1, day(1))]));
    expect(section).toMatchObject({ complete: false, beingCorrected: { items: [{ id: at(1) }] } });
    expect(section?.beingCorrected?.items).toHaveLength(1);
  });

  it('does not call a short list complete when Lab says that there are more', async () => {
    const nine = Array.from({ length: 9 }, (_, n) => result(at(100 + n), day(200 + n)));
    expect((await recentResults(page(nine, { moreReleased: true }))).section).toMatchObject({ complete: false, more: true });
    expect((await recentResults(page(nine))).section).toMatchObject({ complete: true, more: false });
  });

  it('keeps a row that looks marked out of the released results, whoever sent it and whatever it carries', async () => {
    const odd = [
      marked(1, '2026-11-18T10:00:00Z', { version: '1:release' }, { numericValue: '5.1', unit: 'mmol/L' }),
      { ...marked(2, '2026-11-18T10:00:00Z'), fields: { numericValue: '5.2' } },
      { ...marked(3, '2026-11-18T10:00:00Z'), version: '1:release', fields: { numericValue: '5.3' }, correctionPending: true },
      marked(4, '2026-11-18T10:00:00Z', { version: '1:release' }, { correctionPending: 'yes', numericValue: '5.4' }),
      { ...result(at(6), '2026-11-18T10:00:00Z'), fields: { numericValue: '5.1', releasedInError: true } },
      { ...result(at(7), '2026-11-18T10:00:00Z'), fields: { numericValue: '5.2' }, releasedInError: 'yes' },
      { ...result(at(8), '2026-11-18T10:00:00Z'), fields: { numericValue: '5.3', status: 'The lab is correcting this result.' } },
    ];
    const plain = { ...result(at(5), '2026-11-18T09:00:00Z'), fields: { numericValue: '4.0', correctionPending: false,
      releasedInError: false } };
    for (const answer of [page, olderPage]) {
      const { section } = await recentResults(answer([...odd, plain]));
      expect(section?.items.map((item) => item.id)).toEqual([at(5)]);
      expect(section?.beingCorrected?.items.length).toBe(answer === page ? 7 : undefined);
      expect(JSON.stringify(section)).not.toMatch(/5\.[1-4]|mmol/);
      expect([section?.complete, section?.more]).toEqual([false, true]);
    }
    // Each odd row alone is enough for that, but the first, which Lab marked as it should.
    const alone = await Promise.all(odd.map(async (row) => (await recentResults(page([row, plain]))).section?.complete));
    expect(alone).toEqual([true, false, false, false, false, false, false]);
    // Lab did not say whether the released version was in error: the row says nothing about it.
    const { section } = await recentResults(page([odd[1]]));
    expect(section?.beingCorrected?.items[0]).not.toHaveProperty('releasedInError');
  });

  it('has a limit of its own, the ten last released, so an older one never falls off after newer results', async () => {
    const newer = Array.from({ length: 30 }, (_, n) => result(at(100 + n), day(200 + n)));
    const one = (await recentResults(page([marked(1, day(1)), ...newer]))).section;
    expect([one?.items.length, one?.more]).toEqual([10, true]);
    expect(one?.beingCorrected).toMatchObject({ items: [{ id: at(1) }], more: false });
    const many = (await recentResults(page(Array.from({ length: 11 }, (_, n) => marked(n, day(n + 1)))))).section;
    expect(many?.beingCorrected?.items.map((item) => item.recordedAt)).toEqual(
      Array.from({ length: 10 }, (_, n) => day(11 - n)));
    expect(many?.beingCorrected?.more).toBe(true);
    // Exactly ten: all of them are shown.
    const ten = (await recentResults(page(Array.from({ length: 10 }, (_, n) => marked(n, day(n + 1)))))).section;
    expect([ten?.beingCorrected?.items.length, ten?.beingCorrected?.more]).toEqual([10, false]);
  });

  it('says there may be more when not every page of an older lab-api was read, and asks only the first for the marks', async () => {
    let calls = 0;
    const { section, lab } = await recentResults(async () => {
      calls += 1;
      return { records: [result(at(calls), '2026-11-18T10:00:00Z')], nextCursor: at(calls) };
    });
    expect(section).toEqual({ items: [5, 4, 3, 2, 1].map((n) => expect.objectContaining({ id: at(n) })), complete: false, more: true });
    expect(section?.items).toHaveLength(RESULT_PAGE_LIMIT);
    expect((lab.staffReleasedResults.mock.calls as unknown[][]).map((call) => [call[2], call[4]])).toEqual(
      [undefined, at(1), at(2), at(3), at(4)].map((cursor) => [cursor, { markCorrections: cursor === undefined }]));
  });

  it('leaves the whole section out, never an empty list, when Lab fails on a later page', async () => {
    const { section, answer } = await recentResults(async (cursor) => {
      if (cursor) throw new DomainProblem(503, 'LAB_SERVICE_UNAVAILABLE', 'Lab service is unavailable');
      return { records: [result(at(1), '2026-11-18T10:00:00Z')], nextCursor: at(1) };
    });
    expect(section).toBeUndefined();
    expect(answer.leftOut).toEqual([{ section: 'recentResults', reason: 'unavailable', message: LEFT_OUT_MESSAGES.unavailable }]);
  });
});

describe('Chart summary: one time limit for all calls to the laboratory', () => {
  const at = (n: number) => `123e4567-e89b-42d3-a456-${String(426614187000 + n)}`;
  type Reply = { after: number; body: unknown } | 'hangs';
  const json = (body: unknown) => new Response(JSON.stringify(body), { status: 200, headers: { 'content-type': 'application/json' } });
  /** Lab's one page of the newest results; with a cursor, a page of an older lab-api. */
  const page = (n: number, nextCursor: string | null) => ({ ...(nextCursor ? { nextCursor } : newestPage), records: [
    { ...result(at(n), '2026-11-18T10:00:00Z'), version: '1:release' }] });
  const progressOf = (ids: string[]) => ({ items: ids.map((id) => ({ sourceEhrOrderId: id, status: 'received', receivedAt: null,
    collectedAt: null, lastResultAt: null, correctionPending: false, resultPending: false })) });

  beforeEach(() => {
    jest.useFakeTimers({ now: new Date('2026-11-24T10:00:00Z'), doNotFake: ['nextTick', 'setImmediate'] });
    Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost:5432/hid',
      CORS_ORIGINS: 'http://localhost:3000', STORAGE_MODE: 'disabled', LAB_API_URL: 'https://lab.example.test',
      LAB_SERVICE_IDENTITY_MODE: 'local-secret', LAB_INTERNAL_SERVICE_TOKEN: 's'.repeat(32) });
    resetEnvironmentForTests();
  });
  afterEach(() => { jest.useRealTimers(); jest.restoreAllMocks(); });

  /** The chart of `count` lab requests over the real clients; `results` and `progress` play lab-api, call by call. */
  const read = async (count: number, results: (cursor: string | null) => Reply, progress: (ids: string[]) => Reply) => {
    const signals: AbortSignal[] = [];
    const pageUrls: URL[] = [];
    jest.spyOn(globalThis, 'fetch').mockImplementation((input, init) => {
      const url = new URL(String(input));
      const signal = init!.signal!;
      signals.push(signal);
      if (!url.pathname.endsWith('/progress')) pageUrls.push(url);
      const reply = url.pathname.endsWith('/progress')
        ? progress((JSON.parse(String(init!.body)) as { sourceEhrOrderIds: string[] }).sourceEhrOrderIds)
        : results(url.searchParams.get('cursor'));
      return new Promise((resolve, reject) => {
        signal.addEventListener('abort', () => reject(signal.reason as Error), { once: true });
        if (reply !== 'hangs') setTimeout(() => resolve(json(reply.body)), reply.after);
      });
    });
    const workload = { authorization: jest.fn() } as never;
    const { service } = setup({ labClients: { lab: new LabApiService(workload), progress: new WorkItemProgressService(workload) },
      rows: { labRequests: Array.from({ length: count }, (_, n) => ({ ...labRequest, id: at(1000 + n) })) } });
    const started = Date.now();
    let took = -1;
    const reading = service.read(contextFor(ROLES.doctor!), patientId).then((answer) => { took = Date.now() - started; return answer; });
    await jest.advanceTimersByTimeAsync(20_000);
    expect(took).toBeGreaterThanOrEqual(0);
    const answer = await reading;
    // Nothing runs on: no timer, and every call that was not answered is cut off.
    expect(jest.getTimerCount()).toBe(0);
    return { answer, took, signals, pageUrls, results: answer.sections.recentResults, requests: answer.sections.openLabRequests! };
  };
  const answered = (after: number) => (ids: string[]): Reply => ({ after, body: progressOf(ids) });
  const statuses = (requests: { items: { ownProgress: { status: string } }[] }) =>
    [...new Set(requests.items.map((item) => item.ownProgress.status))];

  it('leaves the laboratory\'s parts out after five seconds when it hangs, and nothing else', async () => {
    const { answer, took, signals, results, requests } = await read(150, () => 'hangs', () => 'hangs');
    expect([LAB_WAIT_MS, took]).toEqual([5_000, 5_000]);
    expect(results).toBeUndefined();
    expect(statuses(requests)).toEqual(['unknown']);
    expect(answer.leftOut.map((item) => [item.section, item.reason])).toEqual([['openLabRequests.ownProgress', 'unavailable'],
      ['recentResults', 'unavailable']]);
    expect(Object.keys(answer.sections).sort()).toEqual(CHART_SECTIONS.filter((section) => section !== 'recentResults').sort());
    // One page and both progress calls, all started at once and all cut off.
    expect(signals.map((signal) => signal.aborted)).toEqual([true, true, true]);
  });

  it('answers the pages of an older lab-api read by then as an incomplete read when a later one hangs', async () => {
    const { answer, took, pageUrls, results, requests } = await read(1,
      (cursor) => (cursor ? 'hangs' : { after: 1_000, body: page(1, at(1)) }), answered(500));
    expect(took).toBe(5_000);
    expect(results).toEqual({ items: [expect.objectContaining({ id: at(1) })], more: true, complete: false });
    expect(pageUrls.map((url) => url.search)).toEqual(['?corrections=marked', `?cursor=${at(1)}`]);
    expect(statuses(requests)).toEqual(['received']);
    expect(answer.leftOut).toEqual([]);
  });

  it('shares the five seconds between the pages of an older lab-api, however many there are', async () => {
    const { took, results, signals } = await read(1, (cursor) => ({ after: 2_000,
      body: page(cursor === null ? 1 : Number(cursor.slice(-3)) + 1, cursor === null ? at(1) : at(Number(cursor.slice(-3)) + 1)) }), answered(0));
    expect(took).toBe(5_000);
    // Two of them were answered, the third was not.
    expect([results?.items.length, results?.complete, results?.more]).toEqual([2, false, true]);
    expect(signals).toHaveLength(4);
  });

  it('shows everything from a laboratory that answers in four seconds', async () => {
    const { answer, took, pageUrls, results, requests } = await read(150, () => ({ after: 4_000, body: page(1, null) }),
      answered(4_000));
    expect(took).toBe(4_000);
    // The real client asks for the results being corrected.
    expect(pageUrls.map((url) => [url.pathname, url.searchParams.get('corrections')])).toEqual([
      [`/api/v1/lab/internal/patients/${patientId}/released-results`, 'marked']]);
    expect(results).toMatchObject({ items: [{ id: at(1) }], more: false, complete: true });
    expect(statuses(requests)).toEqual(['received']);
    expect(answer.leftOut).toEqual([]);
  });

  it('keeps the answered half of the requests\' progress when the other call hangs', async () => {
    const { answer, took, results, requests } = await read(150, () => ({ after: 100, body: page(1, null) }),
      (ids) => (ids.includes(at(1000)) ? { after: 100, body: progressOf(ids) } : 'hangs'));
    expect(took).toBe(5_000);
    expect(results?.complete).toBe(true);
    expect(statuses(requests)).toEqual(['received']);
    expect(requests.finishedKnown).toBe(false);
    expect(leftOutSections(answer)).toEqual(['openLabRequests.ownProgress']);
  });
});

describe('Chart summary: lab requests still waiting, and those with results back', () => {
  const at = (n: number) => `123e4567-e89b-42d3-a456-${String(426614190000 + n)}`;
  /** `count` requests, newest first, as the list reads them. */
  const requests = (count: number, row: (n: number) => Record<string, unknown> = () => ({})) =>
    Array.from({ length: count }, (_, n) => ({ ...labRequest, id: at(n),
      createdAt: new Date(Date.UTC(2026, 10, 18) - n * 86_400_000), ...row(n) }));
  const own = (status: LabOwnProgress['status'], extra: Partial<LabOwnProgress> = {}): LabOwnProgress => ({ status,
    receivedAt: null, collectedAt: null, lastResultAt: status === 'results_ready' ? '2026-11-18T12:00:00Z' : null,
    correctionPending: false, resultPending: false, ...extra });
  const none = LAB_PROGRESS_NOT_RECEIVED;
  /** The section, with each request's own progress by its place in the list. */
  const read = async (rows: unknown[], progressOf: (n: number) => LabOwnProgress, options: Setup = {}) => {
    const s = setup({ rows: { labRequests: rows, medications: [] }, lab: (items) => new Map(items.map((item) =>
      [item.id, progressOf(Number(item.id.slice(-12)) - 426614190000)])), ...options });
    const answer = await s.service.read(contextFor(ROLES.doctor!), patientId);
    return { ...s, answer, section: answer.sections.openLabRequests! };
  };
  const places = (items: readonly { id: string }[]) => items.map((item) => Number(item.id.slice(-12)) - 426614190000);
  const route = (extra: Record<string, unknown> = {}) => ({ ...labRoute, effectiveState: 'completed',
    completedAt: '2026-11-18T11:00:00Z', ...extra });
  /** One request, as the laboratory here (`progress`) and the route to another one (`summary`) say. */
  const one = async (progress: LabOwnProgress, summary: unknown = null, row: Record<string, unknown> = {}) => {
    const { section } = await read(requests(1, () => row), () => progress,
      { routes: (_patient, ids) => (summary ? [{ order_id: ids[0]!, summary }] : []) });
    return [section.items.length === 1 ? 'waiting' : 'finished', section.finishedKnown];
  };

  it('shows the older requests still waiting behind sixty newer ones with results back', async () => {
    const back = (n: number) => new Date(Date.UTC(2026, 10, 1 + (n % 20), 0, n)).toISOString();
    const { section, progress } = await read(requests(65), (n) => (n < 60 ? own('results_ready', { lastResultAt: back(n) })
      : own('received')));
    expect(places(section.items)).toEqual([60, 61, 62, 63, 64]);
    expect([section.more, section.finishedKnown, section.allRead]).toEqual([false, true, true]);
    // The newest five by the time of their result, not of the request.
    expect(section.finished).toMatchObject({ count: 60, more: true });
    expect(places(section.finished.items)).toEqual([59, 39, 19, 58, 38]);
    // The same shape as the waiting ones.
    expect(Object.keys(section.finished.items[0]!).sort()).toEqual(Object.keys(section.items[0]!).sort());
    expect(progress.lab).toHaveBeenCalledTimes(1);
  });

  it('sorts those done elsewhere by when the other laboratory sent them back, and shows five as all of five', async () => {
    const sent = ['2026-11-10T08:00:00Z', '2026-11-19T08:00:00Z'];
    const { section } = await read(requests(2), () => none, { routes: (_patient, ids) => ids.map((id, n) =>
      ({ order_id: id, summary: route({ completedAt: sent[n] }) })) });
    // The older request was sent back later.
    expect(places(section.finished.items)).toEqual([1, 0]);
    const five = await read(requests(5), () => own('results_ready'));
    expect([five.section.finished.items.length, five.section.finished.count, five.section.finished.more]).toEqual([5, 5, false]);
  });

  it('answers at most fifty waiting, newest first, and says when there are more', async () => {
    const { section } = await read(requests(51), () => own('sample_collected'));
    expect(places(section.items)).toEqual(Array.from({ length: 50 }, (_, n) => n));
    expect(section).toMatchObject({ more: true, allRead: true, finishedKnown: true,
      finished: { items: [], count: 0, more: false } });
  });

  it('reads the newest two hundred and says when older ones were not looked at, even with none waiting', async () => {
    const { section, audit } = await read(requests(201), () => own('results_ready'));
    expect(section).toMatchObject({ items: [], more: true, allRead: false, finished: { count: 200, more: true } });
    expect(section.finished.items).toHaveLength(5);
    const row = (audit.recordWithClient.mock.calls[0] as unknown[])[1] as { details: { counts: Record<string, number> } };
    // The audit row counts what was read, not what is shown.
    expect(row.details.counts.openLabRequests).toBe(200);
  });

  it.each([
    ['not_received', 'waiting'], ['received', 'waiting'], ['sample_collected', 'waiting'], ['some_results_ready', 'waiting'],
    ['results_ready', 'finished'],
  ] as const)('reads own progress %s as %s', async (status, place) => {
    expect(await one(own(status))).toEqual([place, true]);
  });

  it('keeps a request with a result being corrected waiting, also when another specimen\'s result is released', async () => {
    expect(await one(own('sample_collected', { correctionPending: true }))).toEqual(['waiting', true]);
    expect(await one(own('results_ready', { correctionPending: true }))).toEqual(['waiting', true]);
    // Not said: a result may be being corrected, so the request is not counted as finished.
    const { correctionPending: _none, ...older } = own('results_ready');
    expect(await one(older)).toEqual(['waiting', false]);
    const { correctionPending: _left, ...taken } = own('sample_collected');
    expect(await one(taken)).toEqual(['waiting', false]);
  });

  it('keeps a request waiting while another started test of it has no released result', async () => {
    // One test on two samples: the first result is released, the second is still to come.
    expect(await one(own('results_ready', { resultPending: true }))).toEqual(['waiting', true]);
    const { resultPending: _none, ...older } = own('results_ready');
    expect(await one(older)).toEqual(['waiting', false]);
    const { resultPending: _left, ...taken } = own('sample_collected');
    expect(await one(taken)).toEqual(['waiting', false]);
  });

  it('counts no request of an older lab-api as finished, except one that another laboratory did', async () => {
    const older = (status: LabOwnProgress['status']): LabOwnProgress => {
      const { correctionPending: _correction, resultPending: _result, ...said } = own(status);
      return said;
    };
    const states = ['not_received', 'received', 'sample_collected', 'some_results_ready', 'results_ready'] as const;
    const { section, answer } = await read(requests(5), (n) => older(states[n]!));
    expect(places(section.items)).toEqual([0, 1, 2, 3, 4]);
    expect(section).toMatchObject({ finishedKnown: false, finished: { items: [], count: 0, more: false } });
    // Each keeps what the laboratory said of it, and nothing is said to be missing.
    expect(section.items.map((item) => item.ownProgress.status)).toEqual(states);
    expect(answer.leftOut).toEqual([]);
    const routed = await read(requests(2), () => older('results_ready'), { routes: (_patient, ids) =>
      [{ order_id: ids[1]!, summary: route() }] });
    expect(places(routed.section.finished.items)).toEqual([1]);
    expect([places(routed.section.items), routed.section.finished.count, routed.section.finishedKnown]).toEqual([[0], 1, false]);
  });

  it('reads a route to another laboratory by its results sent back, never by a wrong patient\'s', async () => {
    const elsewhere = own('not_received');
    expect(await one(elsewhere, route())).toEqual(['finished', true]);
    for (const state of ['sent', 'accepted', 'declined', 'withdrawn', 'expired', 'cancelled']) {
      expect([state, ...await one(elsewhere, route({ effectiveState: state }))]).toEqual([state, 'waiting', true]);
    }
    // A route that ended after it was completed is completed all the same.
    for (const endedKind of ['receiving_released', 'ordering_released', 'support']) {
      expect([endedKind, ...await one(elsewhere, route({ endedKind }))]).toEqual([endedKind, 'finished', true]);
    }
    expect(await one(elsewhere, route({ endedKind: 'wrong_patient' }))).toEqual(['waiting', true]);
    // Reported after the order had ended for another reason, which it keeps.
    expect(await one(elsewhere, route({ endedKind: 'support_closed', wrongPatient: { reportedAt: '2026-11-19T08:00:00Z',
      late: true } }))).toEqual(['waiting', true]);
  });

  it.each<[string, ReturnType<typeof resultReport>[], string, boolean]>([
    ['its only result was marked entered in error', [resultReport('a', 1, 'released'), resultReport('a', 1, 'entered_in_error')],
      'waiting', true],
    ['a corrected version was released after that', [resultReport('a', 1, 'released'), resultReport('a', 1, 'entered_in_error'),
      resultReport('a', 2, 'released')], 'finished', true],
    ['the corrected version was marked too', [resultReport('a', 1, 'released'), resultReport('a', 2, 'released'),
      resultReport('a', 2, 'entered_in_error')], 'waiting', true],
    ['an older version was marked after the new one', [resultReport('a', 1, 'released'), resultReport('a', 2, 'released'),
      resultReport('a', 1, 'entered_in_error')], 'finished', true],
    ['one of two results was marked', [resultReport('a', 1, 'released'), resultReport('b', 1, 'released'),
      resultReport('a', 1, 'entered_in_error')], 'finished', true],
    ['the reports say nothing', [], 'waiting', false],
  ])('reads what another laboratory sent back: %s', async (_what, reports, place, known) => {
    const { section, queries } = await read(requests(1), () => own('not_received'), { routes: (_patient, ids) =>
      [{ order_id: ids[0]!, summary: route() }], reports: (_patient, ids) => [{ order_id: ids[0]!, reports }] });
    expect([section.items.length === 1 ? 'waiting' : 'finished', section.finishedKnown]).toEqual([place, known]);
    // The route is answered as it is, and what was read to judge it is not.
    expect([...section.items, ...section.finished.items][0]!.orderRoute).toMatchObject({ effectiveState: 'completed' });
    expect(JSON.stringify(section)).not.toMatch(/entered_in_error|resultVersion|stands/);
    expect(queries.filter((query) => query.sql === ROUTE_REPORTS_SQL).map((query) => query.values))
      .toEqual([['lab_request', patientId, [at(0)], [labRoute.id]]]);
  });

  it('keeps those sent back waiting, and says so, when what came back cannot be read', async () => {
    const { section, answer, queries } = await read(requests(2), (n) => own(n === 1 ? 'results_ready' : 'not_received'), {
      routes: (_patient, ids) => [{ order_id: ids[0]!, summary: route() }],
      reports: () => { throw Object.assign(new Error('fictional timeout'), { code: '57014' }); } });
    expect([places(section.items), places(section.finished.items), section.finishedKnown]).toEqual([[0], [1], false]);
    expect(answer.leftOut).toEqual([]);
    expect(savepoints(queries)).toEqual(['savepoint', 'release', 'savepoint', 'rollback']);
  });

  it('asks what came back only for active requests with a completed route, each under its own record', async () => {
    const source = '123e4567-e89b-42d3-a456-426614174114';
    const states = ['completed', 'sent', 'completed', 'completed'];
    const { queries, section } = await read(requests(4, (n) => ({ requestPatientId: n === 3 ? source : patientId,
      status: n === 2 ? 'on_hold' : 'active' })), () => none, { sourcePatientIds: [source], routes: (_patient, ids) =>
      ids.map((id) => ({ order_id: id, summary: route({ effectiveState: states[Number(id.slice(-1))] }) })) });
    expect(queries.filter((query) => query.sql === ROUTE_REPORTS_SQL).map((query) => query.values.slice(1, 3)))
      .toEqual([[patientId, [at(0)]], [source, [at(3)]]]);
    expect(places(section.items)).toEqual([1, 2]);
  });

  it('keeps a request whose result was withdrawn with the waiting ones, and passes the laboratory\'s word on', async () => {
    expect(await one(own('result_withdrawn'))).toEqual(['waiting', true]);
    const { section } = await read(requests(1), () => ({ ...own('result_withdrawn'), withdrawn: true }));
    expect(section.items[0]!.ownProgress).toMatchObject({ status: 'result_withdrawn', withdrawn: true });
  });

  it('keeps a request on hold with the waiting ones, results or not', async () => {
    expect(await one(own('results_ready'), null, { status: 'on_hold' })).toEqual(['waiting', true]);
    expect(await one(LAB_PROGRESS_UNKNOWN, route(), { status: 'on_hold' })).toEqual(['waiting', true]);
  });

  it('keeps everything waiting when the laboratory cannot be reached, but a completed route is still known', async () => {
    expect(await one(LAB_PROGRESS_UNKNOWN)).toEqual(['waiting', false]);
    expect(await one(LAB_PROGRESS_UNKNOWN, route())).toEqual(['finished', true]);
    const { section, answer } = await read(requests(60), () => LAB_PROGRESS_UNKNOWN);
    expect(places(section.items)).toEqual(Array.from({ length: 50 }, (_, n) => n));
    expect(section).toMatchObject({ more: true, finishedKnown: false, finished: { items: [], count: 0, more: false } });
    expect(answer.leftOut).toEqual([{ section: 'openLabRequests.ownProgress', reason: 'unavailable',
      message: LEFT_OUT_MESSAGES.labProgress }]);
  });

  it('asks the laboratory in two calls of a hundred at the same time; one that fails leaves only its own unknown', async () => {
    const asked: number[] = [];
    let release: (value: Map<string, LabOwnProgress>) => void = () => undefined;
    const { service, progress } = setup({ rows: { labRequests: requests(150) }, lab: (items) => {
      asked.push(items.length);
      if (asked.length === 1) return new Promise((resolve) => { release = resolve; });
      // The second call was started while the first still waits; it fails, and lets the first answer.
      release(new Map(requests(100).map((item) => [item.id, own('results_ready')])));
      return new Map(items.map((item) => [item.id, LAB_PROGRESS_UNKNOWN]));
    } });
    const answer = await service.read(contextFor(ROLES.doctor!), patientId);
    expect(asked).toEqual([100, 50]);
    expect(progress.lab).toHaveBeenCalledTimes(2);
    const section = answer.sections.openLabRequests!;
    expect(places(section.items)).toEqual(Array.from({ length: 50 }, (_, n) => 100 + n));
    expect(section).toMatchObject({ more: false, finishedKnown: false, finished: { count: 100 } });
    expect(leftOutSections(answer)).toEqual(['openLabRequests.ownProgress']);
  });

  it('says that progress is missing also when the unknown rows are past the fifty shown', async () => {
    const { answer, section } = await read(requests(120), (n) => (n < 100 ? own('received') : LAB_PROGRESS_UNKNOWN));
    expect(places(section.items).every((n) => n < 50)).toBe(true);
    expect(section.finishedKnown).toBe(false);
    expect(leftOutSections(answer)).toEqual(['openLabRequests.ownProgress']);
  });

  const routeReads = (queries: { sql: string; values: unknown[] }[]) => queries.filter((query) =>
    query.sql.includes('ehr.order_route_summaries')).map((query) => (query.values[2] as string[]).length);
  const savepoints = (queries: { sql: string }[]) => queries.map((query) => query.sql)
    .filter((sql) => /savepoint order_route_summaries$/.test(sql)).map((sql) => sql.split(' ')[0]);

  it('reads the routes of the newest fifty as before, and the older ones in a read of their own', async () => {
    const few = await read(requests(50), () => none);
    expect(routeReads(few.queries)).toEqual([50]);
    const many = await read(requests(200), () => none);
    expect(routeReads(many.queries)).toEqual([50, 150]);
    expect(savepoints(many.queries)).toEqual(['savepoint', 'release', 'savepoint', 'release']);
    // Each with its own time limit, put back after it.
    expect(many.queries.filter((query) => query.values[0] === '2000ms')).toHaveLength(2);
    expect(many.queries.filter((query) => query.values[0] === '15s')).toHaveLength(2);
  });

  it('gives all route reads of one chart three seconds together, and starts none without time left', async () => {
    jest.useFakeTimers({ now: new Date('2026-11-24T10:00:00Z'), doNotFake: ['nextTick', 'setImmediate'] });
    try {
      const slow = (ms: number, answer: { order_id: string; summary: unknown }[] = []) => () => {
        jest.setSystemTime(Date.now() + ms);
        jest.advanceTimersByTime(ms);
        return answer;
      };
      const limits = async (medicines: number, tests: number) => {
        const { queries, section } = await read(requests(120), () => own('results_ready'), {
          rows: { labRequests: requests(120), medications: [medicationRow] }, medicineRoutes: slow(medicines),
          routes: slow(tests) });
        return { limits: queries.map((query) => query.values[0]).filter((value) => /^\d+ms$/.test(String(value))),
          reads: routeReads(queries), count: section.finished.count };
      };
      expect(ROUTE_READS_MS).toBe(3_000);
      expect(await limits(0, 0)).toEqual({ limits: ['2000ms', '2000ms', '2000ms'], reads: [1, 50, 70], count: 120 });
      expect(await limits(1_700, 500)).toEqual({ limits: ['2000ms', '1300ms', '800ms'], reads: [1, 50, 70], count: 120 });
      // Nothing is left for the older ones: their read is not started, and they have no orderRoute.
      expect(await limits(1_700, 1_300)).toEqual({ limits: ['2000ms', '1300ms'], reads: [1, 50], count: 120 });
    } finally { jest.useRealTimers(); }
  });

  it('leaves orderRoute out of the older rows alone when their read is too slow', async () => {
    let reads = 0;
    const { section, queries, answer } = await read(requests(120), (n) => own(n === 110 ? 'results_ready' : 'not_received'), {
      routes: (_patient, ids) => {
        reads += 1;
        if (reads === 2) throw Object.assign(new Error('fictional timeout'), { code: '57014' });
        return [{ order_id: ids[0]!, summary: route() }];
      } });
    // The newest keep their routes, and the first is finished by its own; the older ones stay waiting, not known.
    expect(places(section.items)).toEqual(Array.from({ length: 50 }, (_, n) => n + 1));
    expect(section.items.map((item) => 'orderRoute' in item)).toEqual(Array.from({ length: 50 }, (_, n) => n + 1 < 50));
    expect(places(section.finished.items).sort((a, b) => a - b)).toEqual([0, 110]);
    expect(section).toMatchObject({ finishedKnown: false, allRead: true, more: true });
    // The last one asks what came back by the first one's route.
    expect(savepoints(queries)).toEqual(['savepoint', 'release', 'savepoint', 'rollback', 'savepoint', 'release']);
    expect(answer.leftOut).toEqual([]);
  });

  it('does not start the second route read when the first one failed, and still answers the chart', async () => {
    const { section, queries } = await read(requests(120), (n) => own(n === 5 ? 'results_ready' : 'not_received'), {
      routes: () => { throw Object.assign(new Error('fictional timeout'), { code: '57014' }); } });
    expect(routeReads(queries)).toEqual([50]);
    expect(section.items.some((item) => 'orderRoute' in item)).toBe(false);
    // The own laboratory's finished ones are still apart.
    expect(places(section.finished.items)).toEqual([5]);
    expect(section.finishedKnown).toBe(false);
  });

  it('keeps fromMergedRecord on a linked record\'s request in both lists, and its patient in neither', async () => {
    const source = '123e4567-e89b-42d3-a456-426614174114';
    const { section, queries } = await read(requests(60, (n) => (n % 2 ? { requestPatientId: source, fromMergedRecord: true }
      : { requestPatientId: patientId })), (n) => own(n === 1 ? 'results_ready' : 'received'), { sourcePatientIds: [source] });
    expect(section.finished.items).toEqual([expect.objectContaining({ id: at(1), fromMergedRecord: true })]);
    expect(section.items.slice(0, 2).map((item) => item.fromMergedRecord)).toEqual([false, false]);
    expect(section.items[2]).toMatchObject({ id: at(3), fromMergedRecord: true });
    expect(JSON.stringify(section)).not.toContain('requestPatientId');
    // Both reads ask each record's requests under that record.
    expect(queries.filter((query) => query.sql.includes('ehr.order_route_summaries'))
      .map((query) => [query.values[1], (query.values[2] as string[]).length]))
      .toEqual([[patientId, 25], [source, 25], [patientId, 5], [source, 5]]);
  });
});

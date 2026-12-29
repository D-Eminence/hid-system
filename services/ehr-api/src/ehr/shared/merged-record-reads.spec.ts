import type { PoolClient } from 'pg';
import type { DataAccessContext, HidRequest } from '../../common/request-context';
import { DocumentService } from '../../documents/document.service';
import { AllergiesService } from '../allergies/allergies.service';
import { CardShareRecordsService } from '../card-share/card-share-records.service';
import { ClinicalNotesService } from '../clinical-notes/clinical-notes.service';
import { LabRequestsService } from '../lab-requests/lab-requests.service';
import { PatientEntriesService } from '../patient-entries/patient-entries.service';
import { PatientEntryDocumentsService } from '../patient-entries/patient-entry-documents.service';
import { PatientRecordsService } from '../patient-records/patient-records.service';
import { LIST_READ_LIMIT_MS } from '../order-routes/order-route-reader';
import { PrescriptionsService } from '../prescriptions/prescriptions.service';
import { VitalsService } from '../vitals/vitals.service';
import { OrderStatus } from './clinical.dto';
import { ClinicalRepository } from './clinical.repository';
import { LINKED_RECORD_IDS_SQL, rememberPatientRecordLink } from './patient-record-ids';

/*
 * ID-8b: the reads the review found still on the chart patient alone (F9 the
 * per-visit drill-downs, F10 GET emergency-records) and the reads that gave
 * no merge details in their audit (F14). T is the record kept (the chart), S
 * a record merged into it. Fictional identifiers. Each case runs the real
 * ClinicalRepository over a client that answers like the database with a live
 * link: a statement through the chart's record ids finds S's rows; one on the
 * chart patient alone finds none of them.
 */
const T = '123e4567-e89b-42d3-a456-426614177001';
const S = '123e4567-e89b-42d3-a456-426614177002';
const facilityId = '123e4567-e89b-42d3-a456-426614177003';
const accountId = '123e4567-e89b-42d3-a456-426614177004';
const membershipId = '123e4567-e89b-42d3-a456-426614177005';
const visitS = '123e4567-e89b-42d3-a456-426614177006';
const rowId = '123e4567-e89b-42d3-a456-426614177007';

const context = { correlationId: 'correlation-reads-0001', facilityId, membershipId, purposeOfUse: 'direct-care',
  authorization: 'Bearer staff', actor: { id: accountId, subject: 'staff:fictional', accountId, roles: ['doctor'],
    permissions: ['ehr.document.read'], facilityIds: [facilityId], facilities: [], authenticationMethod: 'local' },
} as unknown as DataAccessContext;

interface Call { sql: string; values: unknown[] }
const LINKED = /patient_id = any\(\(select identity\.patient_record_ids\(\$\d+::uuid\)\)::uuid\[\]\)/;

/** Rows answer only through the chart's record ids (the database with a live link); any other statement finds none. */
function linkedClient(rows: (sql: string) => unknown[], extra: (sql: string) => unknown[] | undefined = () => undefined) {
  const calls: Call[] = [];
  const query = jest.fn(async (sql: string, values: unknown[] = []) => {
    calls.push({ sql, values });
    const answer = extra(sql) ?? (LINKED.test(sql) ? rows(sql) : []);
    return { rows: answer, rowCount: answer.length };
  });
  return { client: { query } as unknown as PoolClient, calls };
}

function repositoryOver(client: PoolClient, decision = { allowed: true, breakGlass: false }) {
  const database = { withTransaction: jest.fn(async (_context: unknown, operation: (c: PoolClient) => unknown) =>
    operation(client)) };
  const audit = { record: jest.fn(async () => undefined), recordWithClient: jest.fn(async () => undefined) };
  const identity = { authorize: jest.fn(async () => decision) };
  return { repository: new ClinicalRepository(database as never, audit as never, identity as never), audit, identity,
    database };
}

const lastDetails = (audit: { recordWithClient: jest.Mock }) =>
  ((audit.recordWithClient.mock.calls.at(-1) as unknown[])[1] as { patientId: string; details: Record<string, unknown> });

describe('ID-8b, F9 (MR-VIS-2): the per-visit drill-downs under a linked record\'s visit read through the link', () => {
  const routes = { summaries: jest.fn(async (_c: unknown, _x: unknown, _k: unknown, patient: string, ids: string[]) =>
    new Map(ids.map((id) => [id, { id: `route-${id}`, patient }]))), crossFacilityOrdersEnabled: async () => false };

  it('lab requests: the list and one request, each route read under the request\'s own patient', async () => {
    const request = { id: rowId, encounterId: visitS, patientId: S, facilityId, status: OrderStatus.Active,
      cursorAt: '2026-11-18T08:00:00.000000Z' };
    const { client, calls } = linkedClient((sql) => (/^select 1 from ehr\.encounters/.test(sql) || /^select 1 from ehr\.lab_requests/.test(sql)
      ? [{ one: 1 }] : /from ehr\.lab_requests/.test(sql) ? [request] : []));
    const { repository, audit } = repositoryOver(client);
    const service = new LabRequestsService(repository, {} as never, routes as never);
    const page = await service.list(context, T, visitS, { limit: 20 } as never);
    expect(page.items).toEqual([expect.objectContaining({ id: rowId, patientId: S })]);
    expect(routes.summaries).toHaveBeenLastCalledWith(client, context, 'lab_request', S, [rowId], LIST_READ_LIMIT_MS);
    expect(lastDetails(audit)).toMatchObject({ patientId: T, details: { resultCount: 1, viaMerge: true, sourcePatientIds: [S] } });
    await expect(service.get(context, T, visitS, rowId)).resolves.toMatchObject({ id: rowId, patientId: S });
    expect(lastDetails(audit).details).toEqual({ viaMerge: true, sourcePatientIds: [S] });
    // The chart patient is the only patient sent: the database widens it.
    for (const call of calls.filter((entry) => LINKED.test(entry.sql))) expect(call.values).toContain(T);
    expect(calls.flatMap((call) => call.values)).not.toContain(S);
  });

  it('vitals: one reading and its corrections', async () => {
    const reading = { id: rowId, encounterId: visitS, patientId: S, facilityId, status: 'recorded' };
    const correction = { id: 'c1', vitalId: rowId, patientId: S, facilityId, correctionNo: 1,
      replacementValues: { pulse_bpm: 70 }, reason: 'Typo' };
    const { client } = linkedClient((sql) => (/^select 1 from ehr\.vitals/.test(sql) ? [{ one: 1 }]
      : /from ehr\.vital_corrections/.test(sql) ? [correction] : /from ehr\.vitals/.test(sql) ? [reading] : []));
    const { repository, audit } = repositoryOver(client);
    const service = new VitalsService(repository);
    await expect(service.get(context, T, visitS, rowId)).resolves.toMatchObject({ id: rowId, patientId: S });
    expect(lastDetails(audit).details).toEqual({ viaMerge: true, sourcePatientIds: [S] });
    await expect(service.corrections(context, T, visitS, rowId)).resolves.toEqual([expect.objectContaining({
      patientId: S, replacementValues: { pulseBpm: 70 } })]);
    expect(lastDetails(audit).details).toEqual({ resultCount: 1, viaMerge: true, sourcePatientIds: [S] });
  });

  it('notes: the list, one note and its revisions', async () => {
    const note = { id: rowId, encounterId: visitS, patientId: S, facilityId, status: 'signed',
      cursorAt: '2026-11-18T08:00:00.000000Z' };
    const revision = { id: 'r1', clinicalNoteId: rowId, patientId: S, facilityId, revisionNo: 1, content: 'Fictional' };
    const { client } = linkedClient((sql) => (/^select 1 from ehr\.(encounters|clinical_notes)/.test(sql) ? [{ one: 1 }]
      : /from ehr\.clinical_note_revisions/.test(sql) ? [revision] : /from ehr\.clinical_notes/.test(sql) ? [note] : []));
    const { repository, audit } = repositoryOver(client);
    const service = new ClinicalNotesService(repository);
    await expect(service.list(context, T, visitS, { limit: 20 } as never)).resolves.toMatchObject({
      items: [expect.objectContaining({ id: rowId, patientId: S })] });
    expect(lastDetails(audit).details).toEqual({ resultCount: 1, viaMerge: true, sourcePatientIds: [S] });
    await expect(service.get(context, T, visitS, rowId)).resolves.toMatchObject({ id: rowId, patientId: S });
    await expect(service.listRevisions(context, T, visitS, rowId)).resolves.toEqual([revision]);
    expect(lastDetails(audit).details).toEqual({ resultCount: 1, viaMerge: true, sourcePatientIds: [S] });
  });

  it('notes: a new note on a linked record\'s visit stays refused (every create writes the chart patient)', async () => {
    const { client, calls } = linkedClient(() => [{ one: 1 }]);
    const { repository } = repositoryOver(client);
    await expect(new ClinicalNotesService(repository).create(context, T, visitS, { noteType: 'progress', title: 'x',
      content: 'Fictional' } as never, 'key-reads-0001')).rejects.toMatchObject({ status: 404 });
    expect(calls.some((call) => /insert into/.test(call.sql))).toBe(false);
  });

  it('documents: the visit\'s list, audited with the linked record', async () => {
    const document = { id: rowId, patientId: S, encounterId: visitS, fileName: 'fictional.pdf' };
    const { client, calls } = linkedClient((sql) => (/from ehr\.documents_effective/.test(sql) ? [document] : []));
    const database = { withTransaction: jest.fn(async (_context: unknown, operation: (c: PoolClient) => unknown) =>
      operation(client)) };
    const audit = { recordWithClient: jest.fn(async () => undefined) };
    const identity = { authorize: jest.fn(async () => ({ allowed: true, breakGlass: false })) };
    const service = new DocumentService(database as never, identity as never, audit as never, {} as never);
    await expect(service.list(T, visitS, context)).resolves.toEqual({ items: [document] });
    expect(identity.authorize).toHaveBeenCalledWith(T, 'read_records', 'direct-care', context);
    expect(calls.find((call) => /documents_effective/.test(call.sql))!.values).toEqual([T, visitS, facilityId, null]);
    expect(lastDetails(audit)).toMatchObject({ patientId: T, details: { viaMerge: true, sourcePatientIds: [S] } });
  });
});

describe('ID-8b, F10 and F14: GET emergency-records reads visits and signed notes through the link', () => {
  const whose = (patientId: string) => (patientId === T ? 'own' : 'linked');
  const visit = (patientId: string) => ({ id: `visit-${whose(patientId)}`, facilityId, encounterType: 'ambulatory',
    status: 'completed', patientId, fromMergedRecord: patientId !== T });
  const note = (patientId: string) => ({ id: `note-${whose(patientId)}`, encounterId: `visit-${whose(patientId)}`, facilityId,
    status: 'signed', content: 'Fictional note', patientId, fromMergedRecord: patientId !== T });

  it('answers the linked record\'s visits and notes marked fromMergedRecord, never its id, and audits it', async () => {
    // The notes read names ehr.encounters too (a visit entered in error hides its notes), so it is matched first.
    const { client, calls } = linkedClient((sql) => (/from ehr\.clinical_notes/.test(sql) ? [note(S)]
      : /from ehr\.encounters/.test(sql) ? [visit(T), visit(S)] : []));
    const { repository, audit } = repositoryOver(client, { allowed: true, breakGlass: true });
    const service = new PatientRecordsService({} as never, {} as never, {} as never, repository);
    const emergencyContext = { ...context, purposeOfUse: 'emergency' } as DataAccessContext;
    const value = await service.emergency(T, emergencyContext);
    expect(value.encounters.map((row) => row.fromMergedRecord)).toEqual([false, true]);
    expect(value.notes).toEqual([expect.objectContaining({ id: 'note-linked', fromMergedRecord: true })]);
    expect(JSON.stringify(value)).not.toContain(S);
    // Both reads bind the chart patient once and keep the facility test.
    for (const call of calls.filter((entry) => /from ehr\.(encounters|clinical_notes)/.test(entry.sql))) {
      expect(call.values).toEqual([T, facilityId]);
    }
    expect(lastDetails(audit)).toMatchObject({ patientId: T, details: { recordedAllergyCount: 0,
      patientReportedAllergies: false, viaMerge: true, sourcePatientIds: [S] } });
  });

  it('keeps the patient\'s own read on the patient alone (Q3)', async () => {
    const query = jest.fn(async () => ({ rows: [] }));
    const auth = { patientId: T, accountId, subject: 'patient:fictional', sessionId: 'session' };
    const service = new PatientRecordsService(
      { withPatientTransaction: async (_a: unknown, _c: string, work: (c: PoolClient) => unknown) =>
        work({ query } as unknown as PoolClient) } as never,
      { authorizeSelf: async () => auth } as never, { recordWithClient: async () => undefined } as never, {} as never);
    await service.self({ actor: { kind: 'patient', ...auth }, correlationId: 'c' } as unknown as HidRequest);
    for (const [sql] of query.mock.calls as unknown as [string][]) expect(sql).not.toContain('patient_record_ids');
  });
});

describe('ID-8b, F14: the allergy check and the prescribing gates name the linked records they read', () => {
  /** The live link: the allergy check's rows do not say whose they are, so the audit names every linked record. */
  function linkClient(allergies: unknown[]) {
    const calls: Call[] = [];
    const query = jest.fn(async (sql: string, values: unknown[] = []) => {
      calls.push({ sql, values });
      const rows = sql === LINKED_RECORD_IDS_SQL ? [{ sourcePatientIds: [S] }]
        : /ehr\.context_allows\(/.test(sql) ? [{ allowed: true }]
          : /from ehr\.recorded_allergies/.test(sql) ? allergies
            : /^select 1 from ehr\.encounters/.test(sql) ? [{ one: 1 }]
              : /insert into ehr\.idempotency_keys/.test(sql) ? [{ id: 'key' }]
                : /insert into ehr\.prescriptions/.test(sql) ? [{ id: rowId, patientId: T, status: 'active', rowVersion: '1' }]
                  : [];
      return { rows, rowCount: rows.length };
    });
    return { client: { query } as unknown as PoolClient, calls };
  }
  const penicillin = { id: 'a1', substance: 'Penicillin', reaction: 'Rash', severity: 'moderate', facility_id: facilityId,
    created_at: new Date('2026-10-01T08:00:00Z') };

  it('ehr.allergy.check: viaMerge and the linked records, with or without a match; the answer names no record', async () => {
    for (const allergies of [[penicillin], []]) {
      const { client } = linkClient(allergies);
      const { repository, audit } = repositoryOver(client);
      const answer = await new AllergiesService(repository).check(context, T, { medicationDisplay: 'Amoxicillin 500 mg' });
      expect(lastDetails(audit).details).toEqual({ matchCount: allergies.length, viaMerge: true, sourcePatientIds: [S] });
      expect(JSON.stringify(answer)).not.toContain(S);
    }
  });

  it('asks for the linked records only where 0175 is installed', async () => {
    const { client, calls } = linkClient([]);
    rememberPatientRecordLink(client, false);
    const { repository, audit } = repositoryOver(client);
    await new AllergiesService(repository).check(context, T, { medicationDisplay: 'Amoxicillin 500 mg' });
    expect(calls.some((call) => call.sql === LINKED_RECORD_IDS_SQL)).toBe(false);
    expect(lastDetails(audit).details).toEqual({ matchCount: 0 });
  });

  it('a prescription create: the gate\'s read is named in the create\'s audit row', async () => {
    const { client } = linkClient([]);
    const { repository, audit } = repositoryOver(client);
    const noRoutes = { summaries: async () => new Map(), summary: async () => null, crossFacilityOrdersEnabled: async () => false };
    await new PrescriptionsService(repository, {} as never, noRoutes as never).create(context, T, visitS,
      { medicationDisplay: 'Fictional paracetamol', frequency: 'Daily', instructions: 'After food', status: OrderStatus.Active } as never,
      'key-reads-0002');
    expect(lastDetails(audit)).toMatchObject({ patientId: T, details: { viaMerge: true, sourcePatientIds: [S] } });
  });

  it('activating a draft and handing an active one to this facility\'s pharmacy: the same, in each audit row', async () => {
    const draft = { id: rowId, encounterId: visitS, patientId: T, facilityId, status: OrderStatus.Draft, rowVersion: '1',
      medicationDisplay: 'Fictional paracetamol', medicationCode: null, createdAt: new Date('2026-11-18T08:00:00Z') };
    const { client } = linkClient([]);
    const query = client.query as unknown as jest.Mock;
    const answer = query.getMockImplementation()!;
    query.mockImplementation(async (sql: string, values: unknown[] = []) => (/for update$/.test(sql)
      ? { rows: [draft], rowCount: 1 }
      : /^\s*update ehr\.prescriptions/.test(sql) ? { rows: [{ ...draft, status: OrderStatus.Active, rowVersion: '2' }], rowCount: 1 }
        : answer(sql, values)));
    const { repository, audit } = repositoryOver(client);
    const noRoutes = { summaries: async () => new Map(), summary: async () => null, crossFacilityOrdersEnabled: async () => false };
    const service = new PrescriptionsService(repository, { acceptEhrPrescription: jest.fn(async () => ({})) } as never,
      noRoutes as never);
    // exists: the chart patient's own prescription.
    jest.spyOn(repository, 'exists').mockResolvedValue(true);
    await service.update(context, T, visitS, rowId, { status: OrderStatus.Active, expectedRowVersion: 1,
      changeReason: 'Ready to give' } as never);
    expect(lastDetails(audit)).toMatchObject({ details: { viaMerge: true, sourcePatientIds: [S] } });
    draft.status = OrderStatus.Active;
    await service.acceptForPharmacy(context, T, visitS, rowId, { expectedRowVersion: 1, reason: 'Fictional' } as never, 'key-r3');
    expect(lastDetails(audit)).toMatchObject({ details: { prescriptionVersion: 1, viaMerge: true, sourcePatientIds: [S] } });
  });
});

describe('ID-8b, 0185 to 0187: records, files and card links the patient made stay on the chart patient alone', () => {
  const entryId = '123e4567-e89b-42d3-a456-426614177011';
  const fileId = '123e4567-e89b-42d3-a456-426614177012';
  const environment = { ...process.env };
  beforeEach(() => { Object.assign(process.env, { PATIENT_ENTRIES_ENABLED: 'true', PATIENT_ENTRY_FILES_ENABLED: 'true',
    CARD_LINKS_ENABLED: 'true' }); });
  afterEach(() => { process.env = { ...environment }; });
  const entry = { id: entryId, kind: 'test', title: 'Fictional test', facility_name: null, occurred_on: '2026-10-20', notes: null,
    created_at: '2026-10-21T08:00:00.000Z', cursor_at: '2026-10-21T08:00:00.000000Z' };
  const file = { id: fileId, entry_id: entryId, original_file_name: 'photo.jpg', media_type: 'image/jpeg', size_bytes: '2048',
    status: 'available', scan_status: 'clean', created_at: '2026-10-21T08:01:00.000Z', storage_bucket: 'fictional-documents',
    storage_key: 'clinical/objects/123e4567-e89b-42d3-a456-426614177013', object_version_id: 'version-1',
    declared_media_type: 'image/jpeg', detected_media_type: 'image/jpeg', sha256_hex: 'a'.repeat(64) };
  const added = (sql: string) => (/from ehr\.patient_entry_documents_effective/.test(sql) ? [file]
    : /from ehr\.patient_entries/.test(sql) ? [entry] : undefined);
  /** The reads of the patient's own rows, each on one patient, with a record linked to T in this transaction. */
  const onOwnRows = (calls: Call[]) => calls.filter(({ sql }) => added(sql) !== undefined);

  it('a clinician\'s list of added records and their files: T alone, and the audit row names no linked record', async () => {
    const { client, calls } = linkedClient(() => [], added);
    rememberPatientRecordLink(client, true);
    const { repository, audit } = repositoryOver(client);
    const page = await new PatientEntriesService({} as never, {} as never, repository, {} as never)
      .staffList(T, context, undefined);
    expect(page.items).toMatchObject([{ id: entryId, documents: [{ id: fileId }] }]);
    expect(onOwnRows(calls).map(({ values }) => values[0])).toEqual([T, T]);
    for (const { sql } of onOwnRows(calls)) {
      expect(sql).toContain('where patient_id = $1');
      expect(sql).not.toContain('patient_record_ids');
    }
    expect(lastDetails(audit).patientId).toBe(T);
    expect(lastDetails(audit).details).not.toHaveProperty('viaMerge');
  });

  it('a clinician\'s download of a file: T alone', async () => {
    const { client, calls } = linkedClient(() => [], added);
    rememberPatientRecordLink(client, true);
    const { repository, audit } = repositoryOver(client);
    const storage = { bucket: () => 'fictional-documents', createDownload: async () => ({ url: 'https://files.invalid/x',
      expiresAt: '2026-10-21T09:00:00.000Z' }) };
    await new PatientEntryDocumentsService({} as never, {} as never, repository, storage as never)
      .staffDownload(T, entryId, fileId, context);
    // Read, then read again once the link is made.
    expect(onOwnRows(calls).map(({ values }) => values)).toEqual([[fileId, entryId, T], [fileId, entryId, T]]);
    for (const { sql } of onOwnRows(calls)) expect(sql).not.toContain('patient_record_ids');
    expect(lastDetails(audit).details).not.toHaveProperty('viaMerge');
  });

  it('the opened card: every read names the sender alone, so a linked record\'s visits and notes are not in it', async () => {
    const viewId = '123e4567-e89b-42d3-a456-426614177014';
    const { client, calls } = linkedClient(() => [{ id: 'visit-linked' }], (sql) => added(sql)
      ?? (/card_share_read_context\(\$1/.test(sql) ? [{ open: true }] : undefined));
    const database = { withCardShareTransaction: async (_digest: string, _correlation: string,
      work: (c: PoolClient, view: unknown) => unknown) => work(client, { patient_id: T, view_id: viewId,
      scope: 'card_and_records' }) };
    const answer = await new CardShareRecordsService(database as never).read({ correlationId: 'correlation-card-0001',
      header: () => viewId, cookies: { [`hid_cv_${viewId.replace(/-/g, '')}`]: 'A'.repeat(43) } } as unknown as HidRequest);
    expect(answer).toMatchObject({ encounters: [], notes: [], patientEntries: [{ id: entryId, documents: [] }] });
    expect(calls.length).toBeGreaterThanOrEqual(7);
    for (const { sql, values } of calls) {
      expect(sql).not.toContain('patient_record_ids');
      expect(values[0]).toBe(T);
    }
  });
});

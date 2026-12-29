import type { PoolClient } from 'pg';
import type { AuditService } from '../../audit/audit.service';
import type { DataAccessContext, HidRequest } from '../../common/request-context';
import type { DatabaseService } from '../../database/database.service';
import type { IdentityApiService } from '../../integrations/identity-api.service';
import { ClinicalRepository } from '../shared/clinical.repository';
import { PatientRecordsService } from './patient-records.service';
import { decodePatientEntryCursor } from '../patient-entries/patient-entries.query';
import { importedRecordsSql } from './imported-records.query';

// PATIENT_ENTRIES_ENABLED (0185), off unless a test turns it on.
let mockEntriesEnabled = false;
jest.mock('../patient-entries/patient-entries.flag', () => ({ patientEntriesEnabled: () => mockEntriesEnabled }));
afterEach(() => { mockEntriesEnabled = false; });

const actor = { kind: 'patient', patientId: 'patient-id', accountId: 'account-id', subject: 'subject', sessionId: 'session-id' };
const request = { actor, correlationId: 'patient-record-test', header: () => undefined } as unknown as HidRequest;
function setup() {
  const authorization = { ...actor, expiresAt: new Date(Date.now() + 30_000).toISOString(), allowed: true };
  const authorizeSelf = jest.fn().mockResolvedValue(authorization);
  const query = jest.fn().mockResolvedValue({ rows: [] });
  const transaction = jest.fn(async (_auth: unknown, _correlation: string, work: (c: PoolClient) => Promise<unknown>) => work({ query } as unknown as PoolClient));
  const recordWithClient = jest.fn().mockResolvedValue(undefined);
  const run = jest.fn(async (_context: unknown, _patient: string, _access: string, _event: unknown,
    operation: (c: PoolClient) => Promise<{ value: unknown }>) => (await operation({ query } as unknown as PoolClient)).value);
  const service = new PatientRecordsService({ withPatientTransaction: transaction } as unknown as DatabaseService,
    { authorizeSelf } as unknown as IdentityApiService, { recordWithClient } as unknown as AuditService,
    { run } as unknown as ClinicalRepository);
  return { service, transaction, authorizeSelf, recordWithClient, query, run };
}

describe('Owning EHR patient and emergency read boundary', () => {
  it('reauthorizes self with Identity and constrains all SQL to that canonical patient', async () => {
    const { service, authorizeSelf, query, recordWithClient } = setup();
    await expect(service.self(request)).resolves.toEqual({ encounters: [], notes: [], importedRecords: [], importedHealthProfile: null, limit: 50 });
    expect(authorizeSelf).toHaveBeenCalledWith(request);
    for (const [sql, params] of query.mock.calls) {
      expect(params).toEqual(['patient-id']);
      expect(sql).toMatch(/limit (50|1)\b/);
    }
    expect(query.mock.calls[0]?.[0]).toContain("status='completed'");
    expect(query.mock.calls[1]?.[0]).toContain("n.status in ('signed','amended')");
    expect(recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ actorType: 'patient', outcome: 'success' }));
  });

  it('hides an empty "Imported paper records" encounter from the patient and labels it (0113)', async () => {
    const { service, query } = setup();
    await service.self(request);
    expect(query.mock.calls[0]?.[0]).toContain(
      'and (not imported_paper_records or ehr.imported_paper_records_signed(id,patient_id,facility_id))');
    expect(query.mock.calls[0]?.[0]).toContain('imported_paper_records as "importedPaperRecords"');
  });
  it('denies altered patient mapping before opening an EHR transaction', async () => {
    const { service, authorizeSelf, transaction } = setup();
    authorizeSelf.mockResolvedValue({ ...actor, patientId: 'other-patient' });
    await expect(service.self(request)).rejects.toThrow('Patient authorization changed');
    expect(transaction).not.toHaveBeenCalled();
  });
  it('fails closed before PHI serialization on Identity or durable audit failure', async () => {
    const { service, recordWithClient } = setup();
    recordWithClient.mockRejectedValue(new Error('audit failed'));
    await expect(service.self(request)).rejects.toThrow('audit failed');
  });
  it('requires a current break-glass authorization through the existing clinical repository', async () => {
    const { service, run } = setup();
    const context = { purposeOfUse: 'emergency', facilityId: 'facility' } as DataAccessContext;
    await service.emergency('patient-id', context);
    expect(run).toHaveBeenCalledWith(context, 'patient-id', 'read_records', expect.objectContaining({ breakGlassOnly: true }), expect.any(Function));
  });
  it('uses fresh patient/facility consent for imported staff history', async () => {
    const {service,run} = setup();
    const context = {purposeOfUse:'direct-care',facilityId:'facility'} as DataAccessContext;
    await service.imported('patient-id',context);
    expect(run).toHaveBeenCalledWith(context,'patient-id','read_records',
      expect.objectContaining({action:'ehr.imported.records.read'}),expect.any(Function));
  });
  it('returns preserved versions and pending attachment metadata only after audit', async () => {
    const {service,query,recordWithClient} = setup();
    const imported = {id:'record',origin:'patient-provided',versions:[{record:'Synthetic note'}],files:[{accessStatus:'pending-safety-verification'}]};
    query.mockResolvedValueOnce({rows:[]}).mockResolvedValueOnce({rows:[]}).mockResolvedValueOnce({rows:[imported]});
    const result = await service.self(request);
    expect(result.importedRecords).toEqual([imported]);
    expect(recordWithClient).toHaveBeenCalledWith(expect.anything(),expect.objectContaining({details:expect.objectContaining({importedRecordCount:1})}));
    const sql = query.mock.calls[2][0];
    expect(sql).not.toContain('storage_path');
    expect(sql).not.toContain('author_account_id');
    expect(sql).toContain('v.patient_id=r.patient_id');
  });
  it('reads every version of an imported record for the patient, the emergency read and the chart (a card link shows the '
    + 'current one alone, card-share-records.http.spec.ts)', async () => {
    const { service, query } = setup();
    const chart = { purposeOfUse: 'direct-care', facilityId: 'facility' } as DataAccessContext;
    for (const read of [() => service.self(request), () => service.emergency('patient-id', chart),
      () => service.imported('patient-id', chart)]) {
      query.mockClear();
      await read();
      expect(query.mock.calls.filter(([sql]) => String(sql).includes('from ehr.imported_medical_records ')))
        .toEqual([[importedRecordsSql(50, 'all'), ['patient-id']]]);
    }
    expect(importedRecordsSql(50, 'all')).not.toContain('v.id=r.current_version_id');
  });
  it('answers exactly today\'s keys, and never reads the records patients add, while the setting is off', async () => {
    const { service, query } = setup();
    const value = await service.self(request);
    expect(Object.keys(value).sort()).toEqual(['encounters', 'importedHealthProfile', 'importedRecords', 'limit', 'notes']);
    expect(query.mock.calls.some(([sql]) => String(sql).includes('patient_entries'))).toBe(false);
  });
  it('adds the patient\'s own active entries, newest first, and counts them in the audit, while the setting is on', async () => {
    mockEntriesEnabled = true;
    const { service, query, recordWithClient } = setup();
    const stored = (n: number) => ({ id: `33333333-3333-4333-8333-${String(n).padStart(12, '0')}`, kind: 'medicine',
      title: `Synthetic medicine ${n}`, facility_name: null, occurred_on: '2026-10-01', notes: 'Twice a day',
      created_at: new Date('2026-10-01T08:00:00.000Z'), cursor_at: `2026-10-01T08:00:00.${String(n).padStart(6, '0')}Z` });
    query.mockImplementation(async (sql: string) => ({ rows: sql.includes('from ehr.patient_entries')
      ? Array.from({ length: 51 }, (_, i) => stored(i)) : [] }));
    const value = await service.self(request) as Record<string, unknown>;
    expect(value).toMatchObject({ encounters: [], notes: [], importedRecords: [], importedHealthProfile: null, limit: 50,
      patientEntriesMore: true, patientEntriesNextBefore: expect.stringMatching(/^[A-Za-z0-9_-]{16,512}$/) });
    // The cursor continues the list on GET ehr/me/patient-entries?before=, after the 50th entry.
    expect(decodePatientEntryCursor(value.patientEntriesNextBefore as string, 'patient-id'))
      .toEqual({ occurredOn: '2026-10-01', createdAt: '2026-10-01T08:00:00.000049Z', id: stored(49).id });
    expect(value.patientEntries).toHaveLength(50);
    expect((value.patientEntries as unknown[])[0]).toEqual({ id: stored(0).id, source: 'patient', kind: 'medicine',
      title: 'Synthetic medicine 0', facilityName: null, occurredOn: '2026-10-01', notes: 'Twice a day',
      createdAt: '2026-10-01T08:00:00.000Z', documents: [] });
    const entriesQuery = query.mock.calls.find(([sql]) => String(sql).includes('from ehr.patient_entries'))!;
    expect(entriesQuery[1]).toEqual(['patient-id', null, null, null]);
    expect(entriesQuery[0]).toContain("status = 'active'");
    expect(recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
      action: 'ehr.patient.self.records.read', details: expect.objectContaining({ patientEntryCount: 50 }) }));
  });
  describe('their photos and files (0187)', () => {
    const saved = process.env.PATIENT_ENTRY_FILES_ENABLED;
    afterEach(() => {
      if (saved === undefined) delete process.env.PATIENT_ENTRY_FILES_ENABLED; else process.env.PATIENT_ENTRY_FILES_ENABLED = saved;
    });
    const entryId = '33333333-3333-4333-8333-000000000001';
    const answers = async (sql: string) => ({ rows: sql.includes('from ehr.patient_entries\n') || sql.includes('from ehr.patient_entries ')
      ? [{ id: entryId, kind: 'test', title: 'Malaria test', facility_name: null, occurred_on: '2026-10-20', notes: null,
        created_at: new Date('2026-11-04T09:00:00.000Z'), cursor_at: '2026-11-04T09:00:00.000000Z' }]
      : sql.includes('from ehr.patient_entry_documents_effective')
        ? [{ id: 'document-1', entry_id: entryId, original_file_name: 'rdt.jpg', media_type: 'image/jpeg', size_bytes: '2048',
          status: 'uploaded', scan_status: 'pending', created_at: new Date('2026-11-04T09:01:00.000Z') }] : [] });

    it('lists each record\'s confirmed files and says uploads are served (patientEntryFiles: true) while on', async () => {
      mockEntriesEnabled = true;
      process.env.PATIENT_ENTRY_FILES_ENABLED = 'true';
      const { service, query } = setup();
      query.mockImplementation(answers);
      const value = await service.self(request) as Record<string, unknown>;
      expect(value.patientEntryFiles).toBe(true);
      expect(Object.keys(value).indexOf('patientEntryFiles')).toBe(Object.keys(value).indexOf('patientEntries') + 1);
      expect((value.patientEntries as Array<{ documents: unknown[] }>)[0]!.documents).toEqual([{ id: 'document-1',
        fileName: 'rdt.jpg', mediaType: 'image/jpeg', sizeBytes: 2048, status: 'uploaded', scanStatus: 'pending',
        createdAt: '2026-11-04T09:01:00.000Z' }]);
    });

    it.each([[undefined], ['false']])('leaves the flag out, every documents list empty and the files unread while '
      + 'PATIENT_ENTRY_FILES_ENABLED is off (%s; off is the default)', async (setting) => {
      mockEntriesEnabled = true;
      if (setting === undefined) delete process.env.PATIENT_ENTRY_FILES_ENABLED;
      else process.env.PATIENT_ENTRY_FILES_ENABLED = setting;
      const { service, query } = setup();
      query.mockImplementation(answers);
      const value = await service.self(request) as Record<string, unknown>;
      expect(value).not.toHaveProperty('patientEntryFiles');
      expect(value.patientEntries).toEqual([expect.objectContaining({ id: entryId, documents: [] })]);
      expect(query.mock.calls.some(([sql]) => String(sql).includes('patient_entry_documents'))).toBe(false);
    });

    it('leaves the flag out while the records patients add are off, whatever the files\' setting', async () => {
      process.env.PATIENT_ENTRY_FILES_ENABLED = 'true';
      const { service, query } = setup();
      const value = await service.self(request) as Record<string, unknown>;
      expect(value).not.toHaveProperty('patientEntryFiles');
      expect(value).not.toHaveProperty('patientEntries');
      expect(query.mock.calls.some(([sql]) => String(sql).includes('patient_entry'))).toBe(false);
    });
  });
  it('never adds them to the emergency read or the imported history read', async () => {
    mockEntriesEnabled = true;
    const { service, query } = setup();
    const emergency = await service.emergency('patient-id', { purposeOfUse: 'emergency', facilityId: 'facility' } as DataAccessContext);
    expect(emergency).not.toHaveProperty('patientEntries');
    const imported = await service.imported('patient-id', { purposeOfUse: 'direct-care', facilityId: 'facility' } as DataAccessContext);
    expect(imported).not.toHaveProperty('patientEntries');
    expect(query.mock.calls.some(([sql]) => String(sql).includes('patient_entries'))).toBe(false);
  });
});


describe('Emergency read grant revalidation', () => {
  it.each([{ allowed: false, breakGlass: false }, { allowed: true, breakGlass: false }])(
    'denies before EHR reads unless a current emergency grant is confirmed (%j)', async (decision) => {
      const withTransaction = jest.fn();
      const record = jest.fn().mockResolvedValue(undefined);
      const repository = new ClinicalRepository({ withTransaction } as unknown as DatabaseService,
        { record } as unknown as AuditService,
        { authorize: jest.fn().mockResolvedValue(decision) } as unknown as IdentityApiService);
      const context = { purposeOfUse: 'emergency', facilityId: 'facility', membershipId: 'membership',
        correlationId: 'emergency-revalidation-test', actor: { subject: 'doctor', accountId: 'account' } } as DataAccessContext;
      await expect(repository.run(context, 'patient-id', 'read_records', {
        action: 'ehr.emergency.records.read', resourceType: 'patient-record-summary', breakGlassOnly: true,
      }, jest.fn())).rejects.toThrow('Active consent and facility membership are required');
      expect(withTransaction).not.toHaveBeenCalled();
      expect(record).toHaveBeenCalledWith(expect.objectContaining({ outcome: 'denied', patientId: 'patient-id' }));
    },
  );
});

describe('The emergency read answers the allergies (0117)', () => {
  const facility = 'facility-here';
  const createdAt = new Date('2026-03-03T10:00:00Z');
  function run(answers: [RegExp, unknown[]][]) {
    const calls: { sql: string; values: unknown[] }[] = [];
    const query = jest.fn(async (sql: string, values: unknown[]) => {
      calls.push({ sql, values });
      return { rows: answers.find(([pattern]) => pattern.test(sql))?.[1] ?? [] };
    });
    let outcome: { value: Record<string, unknown>; details?: Record<string, unknown> } | undefined;
    const clinical = { run: jest.fn(async (_c, _p, _a, _e, work) => {
      outcome = await work({ query } as unknown as PoolClient);
      return outcome!.value;
    }) };
    const service = new PatientRecordsService({} as DatabaseService, {} as IdentityApiService, {} as AuditService,
      clinical as unknown as ClinicalRepository);
    const context = { purposeOfUse: 'emergency', facilityId: facility } as DataAccessContext;
    return { service, context, calls, clinical, outcome: () => outcome! };
  }

  it('answers the active recorded allergies and the patient text, labelled by source, with counts in the audit', async () => {
    const { service, context, calls, clinical, outcome } = run([
      [/from ehr\.recorded_allergies/, [
        { id: 'a1', substance: 'Penicillin', reaction: 'Anaphylaxis', severity: 'severe', facilityId: 'elsewhere', createdAt,
          fromMergedRecord: true, patientId: 'source-id' },
        { id: 'a2', substance: 'Latex', reaction: null, severity: 'unknown', facilityId: facility, createdAt,
          fromMergedRecord: false, patientId: 'patient-id' }]],
      [/patient_reported_health_profiles/, [{ allergies: 'sulfa drugs', updated_at: createdAt }]],
    ]);
    const value = await service.emergency('patient-id', context) as Record<string, unknown>;
    expect(clinical.run).toHaveBeenCalledWith(context, 'patient-id', 'read_records',
      expect.objectContaining({ action: 'ehr.emergency.records.read', breakGlassOnly: true }), expect.any(Function));
    expect(value.allergies).toEqual({
      recorded: [
        // ID-8b (MR-ALG-3): an allergy of a record merged into this one is answered, and says so.
        { source: 'recorded', id: 'a1', substance: 'Penicillin', reaction: 'Anaphylaxis', severity: 'severe',
          recordedHere: false, recordedOn: createdAt, fromMergedRecord: true },
        { source: 'recorded', id: 'a2', substance: 'Latex', reaction: null, severity: 'unknown', recordedHere: true,
          recordedOn: createdAt, fromMergedRecord: false }],
      patientReported: { source: 'patient_reported', allergies: 'sulfa drugs', updatedAt: createdAt },
    });
    // Active only, any facility (the allergies follow the patient), most serious first.
    const read = calls.find((call) => /from ehr\.recorded_allergies/.test(call.sql))!;
    expect(read.sql).toContain("status = 'active'");
    expect(read.sql).not.toMatch(/facility_id\s*=/);
    expect(read.sql).toContain("array['severe', 'unknown', 'moderate', 'mild']");
    expect(read.values).toEqual(['patient-id']);
    // ID-8b: the chart patient's allergies and a linked record's, the chart patient bound once.
    expect(read.sql).toContain('patient_id = any((select identity.patient_record_ids($1::uuid))::uuid[])');
    // F14: the audit names the linked record whose allergy was read; the answer names no patient.
    expect(outcome().details).toEqual({ recordedAllergyCount: 2, patientReportedAllergies: true, viaMerge: true,
      sourcePatientIds: ['source-id'] });
    expect(JSON.stringify(outcome().details)).not.toMatch(/Penicillin|sulfa/);
    expect(JSON.stringify(value.allergies)).not.toContain('source-id');
  });

  it('answers empty allergies and a null patient text when there are none', async () => {
    const { service, context, outcome } = run([]);
    const value = await service.emergency('patient-id', context) as Record<string, unknown>;
    expect(value.allergies).toEqual({ recorded: [],
      patientReported: { source: 'patient_reported', allergies: null, updatedAt: null } });
    expect(outcome().details).toEqual({ recordedAllergyCount: 0, patientReportedAllergies: false });
  });
});

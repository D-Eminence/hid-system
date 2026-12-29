import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative, sep } from 'node:path';
import type { PoolClient } from 'pg';
import type { DataAccessContext } from '../../common/request-context';
import { DOCUMENT_LIST_SQL } from '../../documents/document.service';
import { DatabaseService } from '../../database/database.service';
import { ALLERGY_CORRECTION_READ_SQL, ALLERGY_LIST_SQL, AllergiesService } from '../allergies/allergies.service';
import { ALLERGIES_FOR_CHECK_SQL, allergiesForCheck, EMERGENCY_ALLERGIES_SQL, patientReportedAllergies,
} from '../allergies/allergy-reader';
import { ALLERGY_ACKNOWLEDGEMENTS_SQL, checkPrescriptionAllergies } from '../allergies/prescription-allergy-gate';
import { ACTIVE_PROBLEMS_SQL, CURRENT_MEDICATIONS_SQL, EMERGENCY_VISITS_SQL, MERGED_RECORDS_SQL, OPEN_LAB_REQUESTS_SQL,
  RECENT_VISITS_SQL } from '../chart-summary/chart-summary.service';
import { NOTE_LIST_SQL, NOTE_READ_SQL, NOTE_REVISIONS_SQL } from '../clinical-notes/clinical-notes.service';
import { DIAGNOSIS_LIST_SQL, DIAGNOSIS_READ_SQL, DiagnosesService } from '../diagnoses/diagnoses.service';
import { LAB_REQUEST_LIST_SQL, LAB_REQUEST_READ_SQL } from '../lab-requests/lab-requests.service';
import { STAFF_ENTRY_EVIDENCE_QUERY, STAFF_EVIDENCE_QUERY } from '../patient-records/patient-evidence.query';
import { EMERGENCY_RECORD_NOTES_SQL, EMERGENCY_RECORD_VISITS_SQL } from '../patient-records/patient-records.service';
import { ENCOUNTER_LIST_SQL, ENCOUNTER_READ_SQL, EncountersService } from '../encounters/encounters.service';
import { summariesByRowPatient } from '../order-routes/order-route-reader';
import { CURRENT_PRESCRIPTIONS_QUERY, DuplicateMedicineChecker } from '../prescriptions/duplicate-medicines';
import { PrescriptionDispensingDetails } from '../prescriptions/prescription-dispensing-details';
import { PrescriptionsService } from '../prescriptions/prescriptions.service';
import { LATEST_VITALS_SQL, VITAL_CORRECTIONS_SQL, VITAL_READ_SQL, VITALS_LIST_SQL, VitalsService } from '../vitals/vitals.service';
import { correctionRecordSql } from './merged-record-correction';
import { EncounterStatus } from './clinical.dto';
import { ClinicalRepository } from './clinical.repository';
import { chartRecordIds, chartRecordSql, forgetPatientRecordLink, LINKED_RECORD_IDS_SQL, linkedSql, mergedReadDetails,
  ownRecordOnly, PATIENT_RECORD_IDS_PRESENT_SQL, patientRecordLink, rememberPatientRecordLink } from './patient-record-ids';

// ID-8b (merge by link): fictional identifiers only. T is the record kept (the chart), S a record merged into it.
const T = '123e4567-e89b-42d3-a456-426614175001';
const S = '123e4567-e89b-42d3-a456-426614175002';
const facilityId = '123e4567-e89b-42d3-a456-426614175003';
const accountId = '123e4567-e89b-42d3-a456-426614175004';
const membershipId = '123e4567-e89b-42d3-a456-426614175005';
const visitS = '123e4567-e89b-42d3-a456-426614175006';
const visitT = '123e4567-e89b-42d3-a456-426614175007';
const prescriptionS = '123e4567-e89b-42d3-a456-426614175008';
const allergyS = '123e4567-e89b-42d3-a456-426614175009';

const context = { correlationId: 'correlation-id8b-0001', facilityId, membershipId, purposeOfUse: 'direct-care',
  authorization: 'Bearer staff', actor: { id: accountId, subject: 'staff:fictional', accountId, roles: ['doctor'],
    permissions: [], facilityIds: [facilityId], facilities: [], authenticationMethod: 'local' } } as unknown as DataAccessContext;

const HELPER = /identity\.patient_record_ids\(/g;
/** The parameter each helper call binds, and each fromMergedRecord test compares with. */
const helperParameters = (sql: string) => [...sql.matchAll(/\(select identity\.patient_record_ids\((\$\d+)::uuid\)\)::uuid\[\]/g)]
  .map((match) => match[1]);
const fromMergedParameters = (sql: string) => [...sql.matchAll(/patient_id <> (\$\d+)::uuid as "fromMergedRecord"/g)]
  .map((match) => match[1]);

/** Every read ID-8b sends through the link, with the parameter that binds the chart patient. */
const prescriptions = new PrescriptionsService({} as never, {} as never, {} as never);
const prescriptionsWithDetails = new PrescriptionsService({} as never, {} as never, {} as never,
  new PrescriptionDispensingDetails(true));
const LINKED_READS: [string, string, string][] = [
  ['allergy check (allergiesForCheck)', ALLERGIES_FOR_CHECK_SQL, '$1'],
  ['emergency allergies (chart and GET emergency-records)', EMERGENCY_ALLERGIES_SQL, '$1'],
  ['allergy list (AllergiesService.list)', ALLERGY_LIST_SQL, '$1'],
  ['allergy acknowledgements (readAllergyAcknowledgements)', ALLERGY_ACKNOWLEDGEMENTS_SQL, '$2'],
  ['chart: recent visits', RECENT_VISITS_SQL, '$1'],
  ['chart: emergency visits', EMERGENCY_VISITS_SQL, '$1'],
  ['chart: active problems', ACTIVE_PROBLEMS_SQL, '$1'],
  ['chart: current medicines', CURRENT_MEDICATIONS_SQL, '$1'],
  ['chart: open lab requests', OPEN_LAB_REQUESTS_SQL, '$1'],
  ['duplicate medicines (ORD-10)', CURRENT_PRESCRIPTIONS_QUERY, '$1'],
  ['prescriptions list', prescriptions.listSql(), '$2'],
  ['prescriptions list, dispensing details on', prescriptionsWithDetails.listSql(), '$2'],
  ['prescription get', prescriptions.readSql(), '$3'],
  ['diagnoses list', DIAGNOSIS_LIST_SQL, '$2'],
  ['diagnosis get', DIAGNOSIS_READ_SQL, '$3'],
  ['latest vitals (and VIT-1)', LATEST_VITALS_SQL, '$1'],
  ['vitals list', VITALS_LIST_SQL, '$2'],
  ['visit timeline (EncountersService.list)', ENCOUNTER_LIST_SQL, '$1'],
  ['visit get', ENCOUNTER_READ_SQL, '$2'],
  // F9: the per-visit drill-downs under a linked record's visit.
  ['lab requests list', LAB_REQUEST_LIST_SQL, '$2'],
  ['lab request get', LAB_REQUEST_READ_SQL, '$3'],
  ['vital get', VITAL_READ_SQL, '$3'],
  ['vital corrections', VITAL_CORRECTIONS_SQL, '$2'],
  ['notes list', NOTE_LIST_SQL, '$2'],
  ['note get', NOTE_READ_SQL, '$3'],
  ['note revisions', NOTE_REVISIONS_SQL, '$2'],
  ['documents list (DocumentService.list)', DOCUMENT_LIST_SQL, '$1'],
  // F10: GET emergency-records' visits and signed notes (the patient's own read stays on the patient alone, Q3).
  ['emergency records: visits', EMERGENCY_RECORD_VISITS_SQL, '$1'],
  ['emergency records: signed notes', EMERGENCY_RECORD_NOTES_SQL, '$1'],
  // F8: the staff chat's evidence.
  ['staff chat evidence', STAFF_EVIDENCE_QUERY, '$1'],
  ['staff chat evidence: records patients add', STAFF_ENTRY_EVIDENCE_QUERY, '$1'],
  // Q1: the named corrections find their row (no lock) through the chart's record ids.
  ['allergy entered in error: the allergy', ALLERGY_CORRECTION_READ_SQL, '$2'],
  ['stop or hold: the prescription', correctionRecordSql('prescriptions', true), '$2'],
  ['diagnosis entered in error: the diagnosis', correctionRecordSql('diagnoses', true), '$2'],
  ['cancel: the lab request', correctionRecordSql('lab_requests', true), '$2'],
  ['end the visit: the visit', correctionRecordSql('encounters', false), '$2'],
];

interface Call { sql: string; values: unknown[] }

/** A client that answers by statement and records each one. */
function fakeClient(answer: (sql: string, values: unknown[]) => unknown[] = () => []) {
  const calls: Call[] = [];
  const client = { query: jest.fn(async (sql: string, values: unknown[] = []) => {
    calls.push({ sql, values });
    const rows = answer(sql, values);
    return { rows, rowCount: rows.length };
  }) };
  return { client: client as unknown as PoolClient & { query: jest.Mock }, calls };
}

/** The real ClinicalRepository over a transaction that hands the fake client to the read (Identity allows it). */
function repositoryOver(client: PoolClient) {
  const database = { withTransaction: jest.fn(async (_context: unknown, operation: (c: PoolClient) => unknown) =>
    operation(client)) };
  const audit = { record: jest.fn(async () => undefined), recordWithClient: jest.fn(async () => undefined) };
  const identity = { authorize: jest.fn(async () => ({ allowed: true, breakGlass: false })) };
  return { repository: new ClinicalRepository(database as never, audit as never, identity as never), audit };
}

const auditDetails = (audit: { recordWithClient: jest.Mock }) =>
  ((audit.recordWithClient.mock.calls.at(-1) as unknown[])[1] as { details: Record<string, unknown> }).details;

describe('ID-8b: every chart read takes identity.patient_record_ids once, binding the chart patient once', () => {
  it.each(LINKED_READS)('%s', (_label, sql, parameter) => {
    expect(sql.match(HELPER)).toHaveLength(1);
    // A scalar subquery (one InitPlan per statement), never a per-row call.
    expect(helperParameters(sql)).toEqual([parameter]);
    // Cast, so PostgreSQL reads one array (not ANY over the subquery's rows, which is uuid = uuid[]).
    expect(sql).toContain(`any((select identity.patient_record_ids(${parameter}::uuid))::uuid[])`);
    // The chart patient is never compared alone any more, and fromMergedRecord compares the row's patient with it.
    expect(sql).not.toMatch(new RegExp(`patient_id = \\${parameter}\\b`));
    for (const compared of fromMergedParameters(sql)) expect(compared).toBe(parameter);
    // Reads only.
    expect(sql).not.toMatch(/\b(insert|update|delete|for update|for share)\b/i);
  });

  it('counts the linked records the chart includes from the same helper, the chart patient first and left out', () => {
    expect(MERGED_RECORDS_SQL.match(HELPER)).toHaveLength(1);
    expect(helperParameters(MERGED_RECORDS_SQL)).toEqual(['$1']);
    expect(MERGED_RECORDS_SQL).toContain('ids[2:]');
    expect(ownRecordOnly(MERGED_RECORDS_SQL)).toContain('(select array[$1::uuid])::uuid[]');
  });

  it('answers fromMergedRecord as the row\'s own patient against the chart patient on every chart row', () => {
    for (const sql of [EMERGENCY_ALLERGIES_SQL, RECENT_VISITS_SQL, EMERGENCY_VISITS_SQL, ACTIVE_PROBLEMS_SQL,
      CURRENT_MEDICATIONS_SQL, OPEN_LAB_REQUESTS_SQL, LATEST_VITALS_SQL]) {
      expect(fromMergedParameters(sql)).toEqual(['$1']);
    }
  });

  it('sends the chart patient alone in the values (the database widens it), once', async () => {
    const { client, calls } = fakeClient((sql) => (/^\s*select 1 from/.test(sql) ? [{ one: 1 }] : []));
    const { repository } = repositoryOver(client);
    await new EncountersService(repository).list(context, T, { limit: 20 } as never);
    await new DiagnosesService(repository).list(context, T, visitT, { limit: 20 } as never);
    await new VitalsService(repository).list(context, T, visitT, { limit: 20 } as never);
    await new AllergiesService(repository).list(context, T, false);
    await allergiesForCheck(client, T, facilityId);
    const linked = calls.filter((call) => call.sql.includes('identity.patient_record_ids'));
    // The timeline; the diagnoses' and the vitals' visit lookups and lists; the allergy list; the allergy check.
    expect(linked).toHaveLength(7);
    for (const call of linked) {
      expect(call.values.filter((value) => value === T)).toHaveLength(1);
      const [parameter] = helperParameters(call.sql);
      expect(call.values[Number(parameter!.slice(1)) - 1]).toBe(T);
    }
  });
});

describe('ID-8b: the helper and its fallback (shared/patient-record-ids.ts)', () => {
  it('writes the one call shape, and refuses a parameter that is not a number from 1', () => {
    expect(chartRecordIds(1)).toBe('(select identity.patient_record_ids($1::uuid))::uuid[]');
    expect(chartRecordIds(12)).toBe('(select identity.patient_record_ids($12::uuid))::uuid[]');
    for (const bad of [0, -1, 1.5, Number.NaN]) expect(() => chartRecordIds(bad)).toThrow();
  });

  it('for the chart patient alone compares the patient itself, never an array, keeping the parameter', () => {
    for (const [, sql, parameter] of LINKED_READS) {
      const own = ownRecordOnly(sql);
      expect(own).not.toContain('identity.patient_record_ids');
      // An array, even of one, makes PostgreSQL read and check every row of the patient before a list's limit.
      expect(own).not.toContain('(select array[');
      expect(own.split(`patient_id = ${parameter}::uuid`)).toHaveLength(2);
      // Nothing else changes, fromMergedRecord included (always false there).
      expect(own.replace(`= ${parameter}::uuid`, `= any(${chartRecordIds(Number(parameter.slice(1)))})`)).toBe(sql);
    }
    expect(linkedSql(RECENT_VISITS_SQL, true)).toBe(RECENT_VISITS_SQL);
    expect(linkedSql(RECENT_VISITS_SQL, false)).toBe(ownRecordOnly(RECENT_VISITS_SQL));
  });

  it('uses what the transaction\'s opening statement found, and reads through the link for a client it did not see', () => {
    const { client } = fakeClient();
    expect(patientRecordLink(client)).toBe(true);
    expect(chartRecordSql(client, ENCOUNTER_LIST_SQL)).toBe(ENCOUNTER_LIST_SQL);
    rememberPatientRecordLink(client, false);
    expect(patientRecordLink(client)).toBe(false);
    expect(chartRecordSql(client, ENCOUNTER_LIST_SQL)).toBe(ownRecordOnly(ENCOUNTER_LIST_SQL));
    rememberPatientRecordLink(client, true);
    expect(chartRecordSql(client, ENCOUNTER_LIST_SQL)).toBe(ENCOUNTER_LIST_SQL);
    forgetPatientRecordLink(client);
    expect(patientRecordLink(client)).toBe(true);
  });

  it('asks with to_regprocedure, only where the role may use schema identity (else 42501 would fail the transaction)', () => {
    const probe = PATIENT_RECORD_IDS_PRESENT_SQL.replace(/\s+/g, ' ');
    expect(probe).toBe("case when has_schema_privilege('identity', 'USAGE') "
      + "then to_regprocedure('identity.patient_record_ids(uuid)') is not null else false end");
  });

  it('the visit timeline names the chart patient alone unless a record is linked, asking first', async () => {
    const listed = async (sourcePatientIds: string[], link?: boolean) => {
      const { client, calls } = fakeClient((sql) => sql === LINKED_RECORD_IDS_SQL ? [{ sourcePatientIds }] : []);
      if (link !== undefined) rememberPatientRecordLink(client, link);
      await new EncountersService(repositoryOver(client).repository).list(context, T, { limit: 20 } as never);
      return calls.map(({ sql }) => sql);
    };
    // With an array the database reads and checks each of the patient's visits before it stops at the limit.
    expect(await listed([])).toEqual([LINKED_RECORD_IDS_SQL, ownRecordOnly(ENCOUNTER_LIST_SQL)]);
    expect(await listed([S])).toEqual([LINKED_RECORD_IDS_SQL, ENCOUNTER_LIST_SQL]);
    // Before 0175 there is nothing to ask.
    expect(await listed([S], false)).toEqual([ownRecordOnly(ENCOUNTER_LIST_SQL)]);
  });

  it('audits viaMerge and the linked records only when a row came through the link', () => {
    expect(mergedReadDetails([], T)).toEqual({});
    expect(mergedReadDetails([{ patientId: T }, { patientId: T.toUpperCase() }, {}], T)).toEqual({});
    expect(mergedReadDetails([{ patientId: T }, { patientId: S }, { patientId: S }], T))
      .toEqual({ viaMerge: true, sourcePatientIds: [S] });
  });
});

describe('ID-8b: DatabaseService asks for the helper in each staff transaction\'s opening statement', () => {
  function service(present: boolean | undefined) {
    const seen: { client: object; linked: boolean }[] = [];
    const connections: Call[][] = [];
    const pool = { connect: async () => {
      const calls: Call[] = [];
      connections.push(calls);
      return { release: () => undefined, query: async (sql: string, values: unknown[] = []) => {
        calls.push({ sql, values });
        return { rows: sql.includes('set_config') && present !== undefined ? [{ patientRecordLink: present }] : [] };
      } };
    } };
    const database = Object.create(DatabaseService.prototype) as DatabaseService;
    Object.assign(database, { pool, workloadPool: pool, pauseBeforeRetry: async () => undefined });
    const read = (client: PoolClient) => { seen.push({ client, linked: patientRecordLink(client) }); return 'read'; };
    return { database, connections, seen, read };
  }

  it.each([[true, true], [false, false], [undefined, false]] as const)(
    'with the helper %s, the transaction reads through the link: %s, and forgets it when the client goes back',
    async (present, linked) => {
      const { database, connections, seen, read } = service(present);
      await database.withTransaction(context, async (client) => read(client));
      expect(seen.map((entry) => entry.linked)).toEqual([linked]);
      const opening = connections[0]!.find((call) => call.sql.includes('set_config'))!;
      expect(opening.sql).toContain(`${PATIENT_RECORD_IDS_PRESENT_SQL} as "patientRecordLink"`);
      // No round trip of its own: BEGIN, isolation, the opening statement, COMMIT.
      expect(connections[0]!.map((call) => call.sql.trim().split(/\s+/)[0])).toEqual(['BEGIN', 'SET', 'select', 'COMMIT']);
      // Back in the pool, the client is no longer reported on (a client it did not see reads through the link).
      expect(patientRecordLink(seen[0]!.client as PoolClient)).toBe(true);
    });

  it('asks nothing of the kind in a staff, patient-self, system or workload transaction', async () => {
    const { database, connections } = service(true);
    await database.withStaffTransaction({ subject: 's', facilityId, membershipId, correlationId: 'c' }, async () => 'x');
    await database.withPatientTransaction({ subject: 'p', accountId, sessionId: 's', patientId: T,
      expiresAt: new Date(Date.now() + 30_000).toISOString() }, 'c', async () => 'x');
    await database.withSystemTransaction('c', async () => 'x');
    await database.withWorkloadTransaction('w', 'c', async () => 'x');
    expect(connections.flat().some((call) => call.sql.includes('patient_record_ids'))).toBe(false);
  });
});

describe('ID-8b: reads reach a linked record; writes and the open visit today stay on the chart patient', () => {
  it('a read route\'s lookup finds a linked record\'s visit; a write route\'s lookup does not', async () => {
    const { client, calls } = fakeClient();
    const { repository } = repositoryOver(client);
    await repository.encounterExistsForRead(client, visitS, T, facilityId);
    await repository.existsForRead(client, 'prescriptions', prescriptionS, T, facilityId, visitS);
    await repository.encounterExists(client, visitS, T, facilityId);
    await repository.exists(client, 'prescriptions', prescriptionS, T, facilityId, visitS);
    expect(calls.map((call) => call.sql.includes('identity.patient_record_ids'))).toEqual([true, true, false, false]);
    expect(calls[1]!.values).toEqual([prescriptionS, T, facilityId, visitS]);
    rememberPatientRecordLink(client, false);
    await repository.encounterExistsForRead(client, visitS, T, facilityId);
    expect(calls.at(-1)!.sql).toContain('patient_id = $2::uuid');
    forgetPatientRecordLink(client);
  });

  it('per-visit reads under a linked record\'s visit answer (MR-VIS-1); writes under it are not found', async () => {
    const visitRow = { id: visitS, patientId: S, facilityId, status: 'completed', cursorAt: '2026-11-18T08:00:00.000000Z' };
    const { client, calls } = fakeClient((sql) => (/select 1 from ehr\.encounters/.test(sql)
      ? (sql.includes('patient_record_ids') ? [{ one: 1 }] : [])
      : /from ehr\.(encounters|diagnoses|vitals)/.test(sql) ? [visitRow] : []));
    const { repository, audit } = repositoryOver(client);
    await expect(new EncountersService(repository).get(context, T, visitS)).resolves.toMatchObject({ id: visitS,
      patientId: S });
    expect(auditDetails(audit)).toEqual({ viaMerge: true, sourcePatientIds: [S] });
    await expect(new DiagnosesService(repository).list(context, T, visitS, { limit: 20 } as never)).resolves
      .toMatchObject({ items: [expect.objectContaining({ patientId: S })] });
    await expect(new VitalsService(repository).list(context, T, visitS, { limit: 20 } as never)).resolves
      .toMatchObject({ items: [expect.objectContaining({ patientId: S })] });
    await expect(new DiagnosesService(repository).create(context, T, visitS, { codeSystem: 'ICD-10', code: 'B50.9',
      display: 'Fictional', clinicalStatus: 'active', verificationStatus: 'confirmed' } as never, 'key-id8b-0001'))
      .rejects.toMatchObject({ status: 404, code: 'CLINICAL_RESOURCE_NOT_FOUND' });
    expect(calls.some((call) => /insert into/.test(call.sql))).toBe(false);
  });

  it('never reuses a linked record\'s visit: the open visit today is looked up on the chart patient alone', async () => {
    const { client, calls } = fakeClient((sql) => (sql.includes('insert into ehr.idempotency_keys') ? [{ id: 'k' }]
      : sql.includes('insert into ehr.encounters') ? [{ id: visitT, patientId: T }] : []));
    const { repository } = repositoryOver(client);
    const encounters = new EncountersService(repository);
    encounters.now = () => new Date('2026-11-18T09:00:00Z');
    const input = { encounterType: 'ambulatory', status: EncounterStatus.InProgress, startedAt: '2026-11-18T09:00:00Z',
      reuseOpenVisit: true } as never;
    await encounters.create(context, T, input, 'key-id8b-0002');
    await encounters.openToday(context, T);
    const lookups = calls.filter((call) => /from ehr\.encounters/.test(call.sql) && /not imported_paper_records/.test(call.sql));
    expect(lookups).toHaveLength(2);
    for (const lookup of lookups) {
      expect(lookup.sql).not.toContain('patient_record_ids');
      expect(lookup.sql).toMatch(/where patient_id = \$1 and facility_id = \$2/);
      expect(lookup.values[0]).toBe(T);
    }
  });
});

describe('ID-8b: Ola\'s condition in the EHR\'s own reads', () => {
  it('the allergy check warns about a linked record\'s allergy, and a prescription needs the reason (MR-ALG-2)', async () => {
    const { client } = fakeClient((sql) => {
      if (sql.includes('ehr.context_allows')) return [{ allowed: true }];
      if (sql === ALLERGIES_FOR_CHECK_SQL) return [{ id: allergyS, substance: 'Penicillin', reaction: 'Anaphylaxis',
        severity: 'severe', facility_id: facilityId, created_at: new Date('2026-10-01T08:00:00Z') }];
      return [];
    });
    const medicine = { display: 'Amoxicillin 500 mg', code: null };
    const found = await allergiesForCheck(client, T, facilityId);
    expect(found).toEqual([expect.objectContaining({ id: allergyS, substance: 'Penicillin' })]);
    await expect(checkPrescriptionAllergies(client, context, T, medicine, undefined)).rejects.toMatchObject({
      status: 409, code: 'ALLERGY_ACKNOWLEDGEMENT_REQUIRED' });
    // The patient's own text stays the chart patient's (a merged source never had a login).
    await patientReportedAllergies(client, T);
    const reported = (client.query.mock.calls as [string, unknown[]][])
      .filter(([sql]) => sql.includes('patient_reported_health_profiles'));
    for (const [sql, values] of reported) {
      expect(sql).not.toContain('patient_record_ids');
      expect(values).toEqual([T]);
    }
    // The allergy lock stays the chart patient's (approve takes both records' locks, 0175).
    const locks = (client.query.mock.calls as [string, unknown[]][]).filter(([sql]) => sql.includes('ehr.allergy:'));
    expect(locks.map(([, values]) => values)).toEqual([[T]]);
  });

  it('the duplicate-medicine check matches a linked record\'s current medicine, audited viaMerge (MR-MED-2)', async () => {
    const { client } = fakeClient((sql) => {
      if (sql.includes('ehr.context_allows')) return [{ allowed: true }];
      if (sql === CURRENT_PRESCRIPTIONS_QUERY) return [{ id: prescriptionS, encounterId: visitS,
        medicationDisplay: 'Amoxicillin 250 mg', medicationCodeSystem: null, medicationCode: null, status: 'active',
        startsOn: '2026-11-01', endsOn: null, createdAt: new Date('2026-11-01T08:00:00Z'), patientId: S }];
      return [];
    });
    const { repository, audit } = repositoryOver(client);
    const answer = await new DuplicateMedicineChecker(repository).check(context, T, { medicationDisplay: 'Amoxicillin 500 mg' });
    expect(answer).toMatchObject({ checked: true, matches: [{ prescriptionId: prescriptionS, matchedBy: 'name' }] });
    // The answer names no patient; the audit names the linked record.
    expect(JSON.stringify(answer)).not.toContain(S);
    expect(auditDetails(audit)).toMatchObject({ matchCount: 1, viaMerge: true, sourcePatientIds: [S] });
  });

  it('asks each order\'s route under its own patient, so a linked record\'s order keeps the page\'s routes (MR-MED-7)', async () => {
    const summaries = jest.fn(async (_client: unknown, _context: unknown, _kind: unknown, patient: string,
      ids: readonly string[]): Promise<Map<string, unknown> | undefined> =>
      new Map(ids.map((id) => [id, { id: `route-of-${id}`, patient }])));
    const reader = { summaries } as never;
    const own = [{ id: 'o1', patientId: T }, { id: 'o2' }];
    const found = await summariesByRowPatient(reader, {} as PoolClient, context, 'prescription', T, own);
    // A page of the chart patient's own orders: one call, as before.
    expect(summaries.mock.calls.map((call) => [call[3], call[4]])).toEqual([[T, ['o1', 'o2']]]);
    expect([...found!.keys()]).toEqual(['o1', 'o2']);

    summaries.mockClear();
    const mixed = await summariesByRowPatient(reader, {} as PoolClient, context, 'prescription', T,
      [{ id: 's1', patientId: S }, { id: 'o1', patientId: T }, { id: 's2', patientId: S.toUpperCase() }]);
    expect(summaries.mock.calls.map((call) => [call[3], call[4]])).toEqual([[T, ['o1']], [S, ['s1', 's2']]]);
    expect([...mixed!.keys()].sort()).toEqual(['o1', 's1', 's2']);

    // One failed call leaves orderRoute out of the whole page (never a wrong "no route").
    summaries.mockClear();
    summaries.mockImplementationOnce(async () => new Map()).mockImplementationOnce(async () => undefined);
    await expect(summariesByRowPatient(reader, {} as PoolClient, context, 'prescription', T,
      [{ id: 'o1', patientId: T }, { id: 's1', patientId: S }])).resolves.toBeUndefined();
  });
});

/**
 * ID-8b (catalogue): the ehr tables that hold patient rows (forced row-level
 * security and a patient_id column), and the view over ehr.documents the
 * document reads use.
 */
const PATIENT_TABLES = ['encounters', 'diagnoses', 'prescriptions', 'vitals', 'vital_corrections', 'recorded_allergies',
  'prescription_allergy_acknowledgements', 'lab_requests', 'clinical_notes', 'clinical_note_revisions', 'documents',
  'documents_effective', 'document_scan_events', 'imported_medical_records', 'imported_medical_record_versions',
  'imported_medical_record_files', 'imported_attachment_bindings', 'imported_attachment_scan_events',
  'imported_patient_health_profiles', 'staff_evidence_chunks', 'staff_attachment_extractions', 'staff_document_extractions',
  'staff_chat_messages', 'staff_chat_state', 'patient_chat_messages', 'patient_chat_state', 'patient_evidence_chunks',
  'patient_attachment_extractions', 'patient_document_extractions', 'patient_record_embeddings',
  'patient_reported_health_profiles', 'consultation_drafts', 'idempotency_keys', 'record_versions', 'ocr_import_provenance',
  'order_routes', 'order_route_correction_capabilities',
  // 0185 and 0187, written by the patient's own login alone: a merge source has no login (0174), so it holds none.
  'patient_entries', 'patient_entry_documents', 'patient_entry_documents_effective', 'patient_entry_document_scan_events',
  'patient_entry_document_extractions'];
const READS_PATIENT_TABLE = new RegExp(`\\b(from|join)\\s+ehr\\.(${PATIENT_TABLES.join('|')})\\b`);

/**
 * Exported queries that read a patient table without the helper, each with
 * why: not a chart read, or a chart read kept on the chart patient alone by a
 * decision. A new query fails until someone classifies it here or sends it
 * through the helper.
 */
const NOT_LINKED: Readonly<Record<string, string>> = {
  CARD_ONLY_HEALTH_SQL: 'not a chart read: the opened card, the sender\'s record alone, as their own pages show it (0186, Q3)',
  CARD_NOTES_SQL: 'not a chart read: the opened card, the sender\'s record alone (0186, Q3)',
  PATIENT_EVIDENCE_QUERY: 'not a chart read: the patient\'s own portal chat, which shows no linked record (Q3)',
  PATIENT_ENTRY_EVIDENCE_QUERY: 'not a chart read: the patient\'s own portal chat, which shows no linked record (Q3)',
  STAFF_ATTACHMENT_TEXT_QUERY: 'a chart read kept on the chart patient: the staff chat\'s documents and imported files; '
    + 'with a linked record its coverage says they are not read (MERGED_DOCUMENTS_NOT_READ)',
  REFILLS_COLLECTABLE_QUERY: 'not a chart read: one prescription by id, just written on the chart patient (ORD-12)',
};

const SOURCES = join(__dirname, '../..');
/** Every ehr-api module (not a spec, not main.ts). */
function moduleFiles(dir: string = SOURCES): string[] {
  return readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) return moduleFiles(path);
    return path.endsWith('.ts') && !path.endsWith('.spec.ts') && !path.endsWith('main.ts') ? [path] : [];
  });
}

/** Every string constant exported by an ehr-api module, by name. */
function exportedQueries(): Map<string, string> {
  const found = new Map<string, string>();
  for (const file of moduleFiles()) {
    for (const [name, value] of Object.entries(require(file) as Record<string, unknown>)) {
      if (typeof value === 'string' && READS_PATIENT_TABLE.test(value)) found.set(name, value);
    }
  }
  return found;
}

describe('ID-8b: every exported query that reads a patient table takes the helper or is listed with why', () => {
  const queries = exportedQueries();

  it('classifies each one', () => {
    const unclassified = [...queries].filter(([name, sql]) => !sql.includes('identity.patient_record_ids(')
      && !(name in NOT_LINKED)).map(([name]) => name);
    expect(unclassified).toEqual([]);
    // The scan finds the chart's reads (a scan that found nothing would pass the check above).
    for (const name of ['ENCOUNTER_LIST_SQL', 'ALLERGIES_FOR_CHECK_SQL', 'LAB_REQUEST_LIST_SQL', 'NOTE_LIST_SQL',
      'DOCUMENT_LIST_SQL', 'STAFF_EVIDENCE_QUERY', 'STAFF_ENTRY_EVIDENCE_QUERY', 'EMERGENCY_RECORD_NOTES_SQL']) {
      expect(queries.get(name)).toContain('identity.patient_record_ids(');
    }
  });

  it('lists only real queries that do not take the helper', () => {
    for (const name of Object.keys(NOT_LINKED)) {
      expect(queries.has(name)).toBe(true);
      expect(queries.get(name)).not.toContain('patient_record_ids');
    }
  });
});

/**
 * Every place where ehr-api's code names an object of 0185 (records the
 * patient adds), 0186 (card links) or 0187 (files on those records), with how
 * often and why it does not follow a joined record. Most of these statements
 * are not exported constants, so they are listed by module: a new one fails
 * until someone classifies it here. The patient writes all of these rows with
 * their own login and a merge source has none (0174, checked again by 0175's
 * approve), so a source has no such row to read; patient-merge-own-records.
 * integration.sql runs that on the database, with the database's own
 * statements (identity-api's too, which are calls of its functions).
 */
const OWN = 'the patient\'s own session: their record alone (Q3)';
const CHART = 'a chart read kept on the chart patient: a merge source holds none';
const FILE = 'one file by its storage key or id, or the scanner\'s work list: no chart';
const OWN_RECORD_STATEMENTS: Readonly<Record<string, Readonly<{ names: Record<string, number>; why: string }>>> = {
  'ehr/patient-entries/patient-entries.service.ts': { why: OWN,
    names: { 'ehr.create_my_patient_entry': 1, 'ehr.withdraw_my_patient_entry': 1 } },
  'ehr/patient-entries/patient-entries.query.ts': { why: `${CHART}; the patient's own list and the opened card read it too, `
    + 'and the two statements that delete vectors name the chart patient',
    names: { 'ehr.patient_entries': 2, 'ehr.patient_entry_documents_effective': 2 } },
  'ehr/patient-entries/patient-entry-documents.service.ts': { why: `${OWN}; the clinician's download is ${CHART}`,
    names: { 'ehr.create_my_patient_entry_document_intent': 1, 'ehr.complete_my_patient_entry_document': 1,
      'ehr.patient_entry_documents_effective': 2 } },
  'ehr/patient-records/patient-evidence.query.ts': { why: 'the chat\'s evidence: the patient\'s own (Q3), and the staff '
    + 'chat\'s through the helper as every other source of it, where a linked record adds none',
    names: { 'ehr.patient_entries': 1 } },
  'ehr/patient-records/patient-attachment-text.service.ts': { why: `the files the patient's own chat reads: ${OWN}`,
    names: { 'ehr.patient_entry_documents_effective': 1, 'ehr.patient_entry_document_extractions': 2,
      'ehr.patient_entry_documents': 1, 'ehr.patient_entries': 1 } },
  'documents/document.service.ts': { why: FILE, names: { 'ehr.append_patient_entry_document_scan_event': 2,
    'ehr.resolve_patient_entry_document_scan_target': 1, 'ehr.list_patient_entry_documents_awaiting_scan': 1 } },
  'database/database.service.ts': { why: 'the opened card\'s own link', names: { 'ehr.card_share_view_context': 1 } },
  'ehr/card-share/card-share-records.service.ts': { why: 'the opened card: the sender\'s record alone, as their own pages '
    + 'show it', names: { 'ehr.card_share_read_context': 1 } },
};
const OWN_RECORD_OBJECT = /\behr\.(?:\w*patient_entr(?:y|ies)\w*|\w*card_share\w*)/g;

describe('ID-8b: what patients keep with their own login (0185 to 0187) is read on the patient alone', () => {
  const named = new Map(moduleFiles().map((file) => {
    const code = readFileSync(file, 'utf8').replace(/\/\*[\s\S]*?\*\//g, '').replace(/^\s*\/\/.*$/gm, '');
    const names: Record<string, number> = {};
    for (const [name] of code.matchAll(OWN_RECORD_OBJECT)) names[name] = (names[name] ?? 0) + 1;
    return [relative(SOURCES, file).split(sep).join('/'), names] as const;
  }).filter(([, names]) => Object.keys(names).length > 0));

  it('classifies every statement that names one of their objects', () => {
    expect(Object.fromEntries(named)).toEqual(Object.fromEntries(
      Object.entries(OWN_RECORD_STATEMENTS).map(([file, { names }]) => [file, names])));
  });

  it('and none of those modules but the chat\'s evidence reads the chart\'s record ids', () => {
    for (const file of named.keys()) {
      const code = readFileSync(join(SOURCES, file), 'utf8');
      const follows = /chartRecordIds\(|chartRecordSql\(|linkedSql\(/.test(code);
      // document.service.ts reads the visit's documents (F9), which are clinicians' uploads; its scanner calls take no patient.
      expect([file, follows]).toEqual([file, ['ehr/patient-records/patient-evidence.query.ts',
        'documents/document.service.ts'].includes(file)]);
    }
  });
});

import 'reflect-metadata';
import { RequestMethod } from '@nestjs/common';
import { METHOD_METADATA, PATH_METADATA } from '@nestjs/common/constants';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import { INTERNAL_CALLER, PUBLIC_ROUTE, REQUIRED_PERMISSIONS } from '../common/decorators';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext } from '../common/request-context';
import { IMPORT_PAGE_MAX, ListImportedMedicationsQueryDto } from './dto/ocr-medication-import.dto';
import { PharmacyOrderRouteAccess } from './order-route-access';
import { PharmacyOrderRouteCards } from './order-route-cards';
import { PharmacyController } from './pharmacy.controller';
import { PATIENT_IMPORTS_QUERY, PharmacyService } from './pharmacy.service';
import { PATIENT_READABLE_SQL } from './patient-readable';

// Fictional test data only.
const ids = {
  patient: '123e4567-e89b-42d3-a456-426614174001', facility: '123e4567-e89b-42d3-a456-426614174002',
  account: '123e4567-e89b-42d3-a456-426614174003', membership: '123e4567-e89b-42d3-a456-426614174004',
  document: '123e4567-e89b-42d3-a456-426614174005', job: '123e4567-e89b-42d3-a456-426614174006',
  extraction: '123e4567-e89b-42d3-a456-426614174007', validation: '123e4567-e89b-42d3-a456-426614174008',
  publication: '123e4567-e89b-42d3-a456-426614174009', reviewer: '123e4567-e89b-42d3-a456-42661417400a',
  otherPatient: '123e4567-e89b-42d3-a456-42661417400b', otherFacility: '123e4567-e89b-42d3-a456-42661417400c',
};
const context: DataAccessContext = {
  correlationId: 'correlation-123456', facilityId: ids.facility, membershipId: ids.membership,
  purposeOfUse: 'direct-care', authorization: 'Bearer user', actor: {
    id: ids.account, subject: 'staff:test', accountId: ids.account, authenticationMethod: 'local',
    roles: ['pharmacist'], permissions: ['pharmacy.import.read'], facilityIds: [ids.facility], facilities: [],
  },
};

function row(index: number, overrides: Record<string, unknown> = {}) {
  return { id: `323e4567-e89b-42d3-a456-4266141740${String(index).padStart(2, '0')}`, patient_id: ids.patient,
    facility_id: ids.facility, source_type: 'IMPORTED_MEDICATION_EVIDENCE', activity_status: 'unknown',
    source_document_id: ids.document, ocr_job_id: ids.job, extraction_id: ids.extraction,
    validation_id: ids.validation, validation_version: 1, publication_id: ids.publication,
    medication_text: `Fictional medicine ${index}`, strength_text: '5mg', dose_text: null, frequency_text: 'once daily',
    historical_context: 'From a paper record, page 1', reviewed_by: ids.reviewer, row_version: '1',
    created_at: new Date(Date.UTC(2026, 10, 5, 10, 0, 60 - index)), request_sha256: 'c'.repeat(64), ...overrides };
}

function harness(rows: unknown[], decision: Record<string, unknown> = { allowed: true, breakGlass: false },
  readable: boolean[] = [true]) {
  let asked = 0;
  const query = jest.fn(async (sql: string) => ({ rows: sql === PATIENT_IMPORTS_QUERY ? rows
    : sql === PATIENT_READABLE_SQL ? [{ allowed: readable[Math.min(asked++, readable.length - 1)] }] : [] }));
  const identity = { authorize: jest.fn().mockResolvedValue(decision) };
  const audit = { recordWithClient: jest.fn() };
  const database = { withTransaction: jest.fn(async (_context: unknown, operation: (client: unknown) => unknown) =>
    operation({ query })) };
  const service = new PharmacyService(database as never, identity as never, audit as never,
    new PharmacyOrderRouteAccess(identity as never), new PharmacyOrderRouteCards(database as never));
  return { service, identity, audit, database, query };
}

async function errors(input: Record<string, unknown>) {
  return (await validate(plainToInstance(ListImportedMedicationsQueryDto, input),
    { whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true })).map((error) => error.property);
}

describe('GET pharmacy/imports (one patient\'s imported medications)', () => {
  it('is a browser route needing pharmacy.import.read, like GET imports/:importId, never internal or public', () => {
    const prototype = PharmacyController.prototype as unknown as Record<string, object>;
    const handler = prototype.listImports!;
    expect(Reflect.getMetadata(METHOD_METADATA, handler)).toBe(RequestMethod.GET);
    expect(Reflect.getMetadata(PATH_METADATA, handler)).toBe('imports');
    expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, handler))
      .toEqual(Reflect.getMetadata(REQUIRED_PERMISSIONS, prototype.getImport!));
    expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, handler)).toEqual(['pharmacy.import.read']);
    expect(Reflect.getMetadata(INTERNAL_CALLER, handler)).toBeUndefined();
    expect(Reflect.getMetadata(PUBLIC_ROUTE, handler)).toBeUndefined();
  });

  it('answers the patient\'s records newest first with their OCR provenance, and audits ids and counts only', async () => {
    const rows = [row(1), row(2), row(3)];
    const { service, identity, audit, query } = harness(rows);
    const page = await service.listImports(context, { patientId: ids.patient });
    expect(identity.authorize).toHaveBeenCalledWith(ids.patient, 'read_records', context);
    expect(query).toHaveBeenCalledWith(PATIENT_IMPORTS_QUERY, [ids.patient, ids.facility, null, 51]);
    expect(PATIENT_IMPORTS_QUERY).toMatch(/order by e\.created_at desc,e\.id desc limit \$4/);
    expect(page.nextCursor).toBeNull();
    expect(page.items.map((item) => item.id)).toEqual(rows.map((item) => item.id));
    expect(page.items[0]).toEqual({ id: rows[0]!.id, patientId: ids.patient, facilityId: ids.facility,
      sourceType: 'IMPORTED_MEDICATION_EVIDENCE', activityStatus: 'unknown', medicationText: 'Fictional medicine 1',
      strengthText: '5mg', doseText: null, frequencyText: 'once daily', historicalContext: 'From a paper record, page 1',
      sourceDocumentId: ids.document, ocrJobId: ids.job, extractionId: ids.extraction, validationId: ids.validation,
      validationVersion: 1, publicationId: ids.publication, version: 1, createdAt: rows[0]!.created_at });
    expect(page.items[0]).not.toHaveProperty('requestSha256');
    expect(audit.recordWithClient).toHaveBeenCalledTimes(1);
    expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), context, 'pharmacy.import.list', {
      patientId: ids.patient, resourceType: 'pharmacy-imported-medication-evidence-collection', resourceId: ids.patient,
    }, { returnedCount: 3, importIds: rows.map((item) => item.id), paged: false });
    expect(JSON.stringify(audit.recordWithClient.mock.calls)).not.toMatch(/Fictional medicine|paper record|5mg|once daily/);
  });

  it('reads and audits nothing when Identity refuses the read', async () => {
    const { service, audit, database, query } = harness([row(1)], { allowed: false, breakGlass: false });
    await expect(service.listImports(context, { patientId: ids.patient }))
      .rejects.toMatchObject({ status: 403, code: 'PHARMACY_ACCESS_DENIED' });
    expect(database.withTransaction).not.toHaveBeenCalled();
    expect(query).not.toHaveBeenCalled();
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  });

  it('asks the row policies\' own rule: the patient\'s records at this facility, by consent, never by a received order', () => {
    expect(PATIENT_READABLE_SQL).toBe("select pharmacy.work_item_allows($1::uuid, $2::uuid, null, 'read_records') as allowed");
  });

  it('refuses a list whose access ended after Identity\'s yes, with one denied row, never an empty list', async () => {
    const { service, audit } = harness([], undefined, [false]);
    await expect(service.listImports(context, { patientId: ids.patient }))
      .rejects.toMatchObject({ status: 403, code: 'PHARMACY_ACCESS_DENIED' });
    expect(audit.recordWithClient.mock.calls).toEqual([[expect.anything(), context, 'pharmacy.import.list',
      expect.objectContaining({ patientId: ids.patient }), { reason: 'row_policy' }, 'denied']]);
    // The patient replaced the grant: the second read, in a transaction of its own, answers.
    const replaced = harness([row(1)], undefined, [false, true]);
    await expect(replaced.service.listImports(context, { patientId: ids.patient })).resolves.toMatchObject({ items: [{ id: row(1).id }] });
    expect(replaced.database.withTransaction).toHaveBeenCalledTimes(2);
    expect(replaced.audit.recordWithClient).toHaveBeenCalledTimes(1);
    expect(replaced.audit.recordWithClient.mock.calls[0]).toHaveLength(5);
  });

  it('passes on an Identity problem unchanged and reads nothing', async () => {
    const { service, identity, database, audit } = harness([row(1)]);
    identity.authorize.mockRejectedValue(new DomainProblem(403, 'PURPOSE_NOT_PERMITTED', 'Not permitted'));
    await expect(service.listImports(context, { patientId: ids.patient }))
      .rejects.toMatchObject({ status: 403, code: 'PURPOSE_NOT_PERMITTED' });
    expect(database.withTransaction).not.toHaveBeenCalled();
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  });

  it('allows a break-glass read, as GET imports/:importId does (only writes refuse break-glass)', async () => {
    const { service } = harness([row(1)], { allowed: true, breakGlass: true });
    await expect(service.listImports({ ...context, purposeOfUse: 'emergency' }, { patientId: ids.patient }))
      .resolves.toMatchObject({ items: [{ id: row(1).id }] });
  });

  it('never answers another patient\'s or another facility\'s record', async () => {
    const { service, audit } = harness([row(1), row(2, { patient_id: ids.otherPatient }),
      row(3, { facility_id: ids.otherFacility })]);
    const page = await service.listImports(context, { patientId: ids.patient });
    expect(page.items.map((item) => item.id)).toEqual([row(1).id]);
    expect(audit.recordWithClient.mock.calls[0]?.[4]).toMatchObject({ returnedCount: 1, importIds: [row(1).id] });
    // ID-8b (0175): the chart patient's record ids (its own and a record linked to it by a merge), in both places.
    expect(PATIENT_IMPORTS_QUERY).toContain('where e.patient_id=any((select chart.record_ids from chart)::uuid[]) and e.facility_id=$2');
    expect(PATIENT_IMPORTS_QUERY).toContain('where c.id=$3 and c.patient_id=any((select chart.record_ids from chart)::uuid[]) and c.facility_id=$2');
  });

  it('pages: reads one row more than asked, answers at most the limit and the next cursor', async () => {
    const rows = [row(1), row(2), row(3)];
    const { service, query, audit } = harness(rows);
    const page = await service.listImports(context, { patientId: ids.patient, limit: 2, cursor: row(0).id });
    expect(query).toHaveBeenCalledWith(PATIENT_IMPORTS_QUERY, [ids.patient, ids.facility, row(0).id, 3]);
    expect(page.items.map((item) => item.id)).toEqual([row(1).id, row(2).id]);
    expect(page.nextCursor).toBe(row(2).id);
    expect(audit.recordWithClient.mock.calls[0]?.[4]).toMatchObject({ returnedCount: 2, paged: true });
  });

  it('bounds the page: patientId required, limit 1-100 digits only, cursor a UUID, nothing else', async () => {
    expect(await errors({ patientId: ids.patient })).toEqual([]);
    expect(await errors({ patientId: ids.patient, limit: String(IMPORT_PAGE_MAX), cursor: ids.document })).toEqual([]);
    expect(plainToInstance(ListImportedMedicationsQueryDto, { patientId: ids.patient, limit: '7' }).limit).toBe(7);
    expect(await errors({})).toEqual(['patientId']);
    expect(await errors({ patientId: 'not-a-uuid' })).toEqual(['patientId']);
    for (const limit of ['0', '101', '1000', '-1', '2.5', 'ten', '']) {
      expect(await errors({ patientId: ids.patient, limit })).toEqual(['limit']);
    }
    expect(await errors({ patientId: ids.patient, cursor: '2026-11-05' })).toEqual(['cursor']);
    expect(await errors({ patientId: ids.patient, healthId: 'HID-0000-0000' })).toEqual(['healthId']);
  });
});

/*
 * ID-8b (0175): GET pharmacy/imports?patientId=<chart patient> lists the
 * imported medicines of a record linked to the chart by a merge too (case
 * MR-MED-5): the statement reads the chart's record ids once, in the page and
 * in the cursor's lookup, and the service keeps a row only when its patient is
 * the one asked for or one of the chart's record ids the statement read. Each
 * item still names its own patient; the audit row names the chart patient,
 * with viaMerge and the linked ids. A schema without 0175 lists the chart
 * patient's alone.
 */
describe('ID-8b (F12): opening an import of a record merged into a chart by id', () => {
  it('authorizes the import\'s own patient and answers 403, auditing and answering nothing of it', async () => {
    // The chart's list shows it through the link; by id, Identity is asked for the import's own patient, whose grants
    // ended at the merge, and refuses. A known, tested answer.
    const merged = row(1, { patient_id: ids.otherPatient });
    const { service, identity, audit, query } = harness([], { allowed: false, breakGlass: false });
    query.mockImplementation(async (sql: string) => (sql.includes('from pharmacy.imported_medication_evidence where id=$1')
      ? { rows: [merged] } : { rows: [] }));
    await expect(service.getImport(context, merged.id)).rejects.toMatchObject({ status: 403, code: 'PHARMACY_ACCESS_DENIED' });
    expect(identity.authorize).toHaveBeenCalledWith(ids.otherPatient, 'read_records', context);
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  });
});

describe('ID-8b: imported medicines of a record linked to the chart', () => {
  const source = '123e4567-e89b-42d3-a456-42661417400d';
  const chart = [ids.patient, source];

  it('calls identity.patient_record_ids once per statement, with the chart patient bound once', () => {
    expect(PATIENT_IMPORTS_QUERY.split('identity.patient_record_ids(')).toHaveLength(2);
    expect(PATIENT_IMPORTS_QUERY).toMatch(/^with chart as materialized \(select \(select identity\.patient_record_ids\(\$1::uuid\)\)::uuid\[\] as record_ids\)/);
    expect(PATIENT_IMPORTS_QUERY.match(/\$1\b/g)).toHaveLength(1);
    expect(PATIENT_IMPORTS_QUERY).not.toMatch(/patient_id\s*=\s*\$1\b/);
    expect(PATIENT_IMPORTS_QUERY).toContain('select e.*, (select chart.record_ids from chart)::text[] as chart_record_ids');
  });

  it('lists the linked record\'s imports, each naming its own patient, keeps no other patient\'s, and audits viaMerge',
    async () => {
      const rows = [row(1, { chart_record_ids: chart }), row(2, { patient_id: source, chart_record_ids: chart }),
        row(3, { patient_id: ids.otherPatient, chart_record_ids: chart })];
      const { service, query, audit } = harness(rows);
      const page = await service.listImports(context, { patientId: ids.patient });
      expect(page.items.map((item) => [item.id, item.patientId])).toEqual([[row(1).id, ids.patient], [row(2).id, source]]);
      expect(page.items[0]).not.toHaveProperty('chartRecordIds');
      expect(JSON.stringify(page)).not.toContain('chart_record_ids');
      expect(query.mock.calls.map(([sql]) => sql)).toEqual(['savepoint pharmacy_chart_record_ids', PATIENT_IMPORTS_QUERY,
        'release savepoint pharmacy_chart_record_ids', PATIENT_READABLE_SQL]);
      expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), context, 'pharmacy.import.list', {
        patientId: ids.patient, resourceType: 'pharmacy-imported-medication-evidence-collection', resourceId: ids.patient,
      }, { returnedCount: 2, importIds: [row(1).id, row(2).id], paged: false, viaMerge: true, sourcePatientIds: [source] });
    });

  it('on a schema without 0175 (42883) rolls back to its savepoint and lists the chart patient\'s alone', async () => {
    const { service, query } = harness([]);
    const fallback = PATIENT_IMPORTS_QUERY.replace('(select identity.patient_record_ids($1::uuid))::uuid[]',
      '(select array[$1::uuid])::uuid[]');
    query.mockImplementation(async (sql: string) => {
      if (sql === PATIENT_IMPORTS_QUERY) {
        throw Object.assign(new Error('function identity.patient_record_ids(uuid) does not exist'), { code: '42883' });
      }
      if (sql === PATIENT_READABLE_SQL) return { rows: [{ allowed: true }] };
      return { rows: sql === fallback ? [row(1, { chart_record_ids: [ids.patient] })] : [] };
    });
    const page = await service.listImports(context, { patientId: ids.patient, cursor: row(0).id });
    expect(page.items.map((item) => item.id)).toEqual([row(1).id]);
    expect(query.mock.calls.map(([sql]) => sql)).toEqual(['savepoint pharmacy_chart_record_ids', PATIENT_IMPORTS_QUERY,
      'rollback to savepoint pharmacy_chart_record_ids', fallback, 'release savepoint pharmacy_chart_record_ids',
      PATIENT_READABLE_SQL]);
    expect((query.mock.calls[3] as unknown[])[1]).toEqual([ids.patient, ids.facility, row(0).id, 51]);
  });
});

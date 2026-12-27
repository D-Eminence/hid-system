import { extractionRow, v2Payload } from './reading/test-fixtures';
import type { PoolClient } from 'pg';
import type { AuditService } from '../audit/audit.service';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext } from '../common/request-context';
import type { DatabaseService } from '../database/database.service';
import type { EhrApiService } from '../integrations/ehr-api.service';
import type { IdentityApiService } from '../integrations/identity-api.service';
import type { LabApiService } from '../integrations/lab-api.service';
import type { PharmacyApiService } from '../integrations/pharmacy-api.service';
import type { OcrPublicationSwitch } from './ocr-publication-switch';
import type { OcrReadingSwitch } from './ocr-reading-switch';
import { OcrService } from './ocr.service';

const context = {
  correlationId: 'ocr-read-audit-correlation', facilityId: '10000000-0000-4000-8000-000000000001',
  membershipId: '40000000-0000-4000-8000-000000000001', purposeOfUse: 'healthcare-operations',
  actor: { id: 'actor', subject: 'staff:records', accountId: '20000000-0000-4000-8000-000000000001',
    roles: ['records'], permissions: ['ocr.job.read'], facilityIds: [], facilities: [], authenticationMethod: 'local' },
  authorization: 'Bearer test',
} satisfies DataAccessContext;

const patientId = '50000000-0000-4000-8000-000000000001';
const documentId = '60000000-0000-4000-8000-000000000001';
const jobId = '70000000-0000-4000-8000-000000000001';
const validationId = '90000000-0000-4000-8000-000000000001';
const confirmationId = 'b0000000-0000-4000-8000-000000000001';
const publicationId = 'a0000000-0000-4000-8000-000000000001';

// A job created without a patient keeps patient_id null for its whole life
// (0016 ocr.validate_job_write); the canonical patient comes from the source
// document that authorizeJob resolves.
const job = { id: jobId, facility_id: context.facilityId, document_id: documentId, patient_id: null,
  status: 'awaiting_validation', provider: 'test', attempt_count: 1, max_attempts: 3,
  row_version: '4', created_at: new Date('2026-10-09T10:00:00Z') };
const validation = { id: validationId, job_id: jobId, facility_id: context.facilityId,
  extraction_id: '80000000-0000-4000-8000-000000000001', validation_version: 1, disposition: 'validated',
  target_domain: 'DOCUMENT_ONLY', candidate_type: 'document_only', accepted_fields: { note: 'clinical text' },
  rejected_fields: [], corrections: [], reason: 'Reviewed', validated_by: context.actor.accountId,
  created_at: new Date('2026-10-09T10:05:00Z'), document_id: documentId, patient_id: null,
  job_status: 'validated' };
const confirmation = { id: confirmationId, job_id: jobId, patient_id: patientId, confirmation_version: 1,
  method: 'source_document', created_at: new Date('2026-10-09T10:05:30Z'), request_sha256: 'c'.repeat(64) };
const publication = { id: publicationId, job_id: jobId, validation_id: validationId, validation_version: 1,
  patient_confirmation_id: confirmationId, facility_id: context.facilityId, patient_id: patientId,
  target_domain: 'DOCUMENT_ONLY', target_operation: 'retain_validated_document', status: 'pending',
  request_sha256: 'a'.repeat(64), attempt_count: 0, max_attempts: 3, target_resource_type: null,
  target_resource_id: null, failure_code: null, failure_summary: null, row_version: '1',
  requested_at: new Date('2026-10-09T10:06:00Z'), completed_at: null };
const source = { id: documentId, patientId, facilityId: context.facilityId, status: 'available',
  scanStatus: 'clean', objectVersionId: 'object-version-1', sha256Hex: 'a'.repeat(64) };

interface Options {
  jobRow?: Record<string, unknown> | null;
  allowed?: boolean;
  auditFails?: boolean;
  reusable?: boolean;
  /** OCR_AI_MODE=claude as the API sees it. */
  aiReadingOn?: boolean;
  /** OCR_DOSE_CHECKS and OCR_DOSE_LIMITS_VERSION as the API sees them; absent means a switch without the field. */
  doseChecks?: { mode: 'fictional_test' | 'on'; limitsVersion: string } | null;
  /** Rows the extraction list returns. */
  extractionRows?: Record<string, unknown>[];
  outboxError?: Error;
  publicationPaused?: boolean;
  publishLost?: boolean;
  replayed?: Record<string, unknown>;
  claimRefused?: boolean;
  current?: Record<string, unknown>;
  validationRow?: Record<string, unknown>;
  publicationRow?: Record<string, unknown>;
  labApi?: Partial<LabApiService>;
  ehrNote?: jest.Mock;
  /** Thrown by the validation read of the claimed attempt (the second one). */
  attemptReadError?: Error;
  /** attempt_count once the claim has raised it; the failure update returns it unchanged (default 1). */
  claimedAttempt?: number;
  /** A validation already stored under the request's Idempotency-Key. */
  validationReplay?: Record<string, unknown>;
}

type Rows = { rows: unknown[]; rowCount: number };
const rows = (items: unknown[]): Rows => ({ rows: items, rowCount: items.length });

function harness(options: Options = {}) {
  const order: string[] = [];
  const jobRow = options.jobRow === undefined ? job : options.jobRow;
  const validationRow = options.validationRow ?? validation;
  const publicationRow = options.publicationRow ?? publication;
  let validationReads = 0;
  const route = (sql: string, params: unknown[] = []): Rows => {
    if (sql.includes("operation = 'ocr.extract' and idempotency_key = $3")) return rows([]);
    if (sql.includes('ocr.extractions extraction')) return rows(options.reusable ? [job] : []);
    if (sql.includes('insert into ocr.jobs')) return rows([{ ...job, status: 'queued', row_version: '1' }]);
    if (sql.includes('for key share')) return rows(jobRow ? [{ id: jobId }] : []);
    if (sql.includes('where document_id=$1')) { order.push('select job'); return rows(jobRow ? [jobRow] : []); }
    if (/from ocr\.jobs\s+where id = \$1/.test(sql)) { order.push('select job'); return rows(jobRow ? [jobRow] : []); }
    if (sql.includes("update ocr.jobs set status = 'queued'")) return rows([{ ...job, status: 'queued', row_version: '5' }]);
    if (sql.includes('update ocr.jobs set status = $5')) return rows([{ ...job, status: 'validated', row_version: '5' }]);
    if (sql.includes('validation.idempotency_key = $3')) return rows(options.validationReplay ? [options.validationReplay] : []);
    if (sql.includes('coalesce(max(validation_version), 0) + 1')) return rows([{ version: 1 }]);
    if (sql.includes('insert into ocr.validations')) return rows([{ id: validationId }]);
    if (sql.includes('on job.id = validation.job_id')) { order.push('select validations'); return rows([validation]); }
    if (sql.includes('on job.id=validation.job_id')) {
      validationReads += 1;
      if (options.attemptReadError && validationReads > 1) throw options.attemptReadError;
      return rows([validationRow]);
    }
    if (sql.includes('from ocr.extractions where job_id')) { order.push('select extractions'); return rows(options.extractionRows ?? []); }
    if (sql.includes('from ocr.patient_confirmations where facility_id = $1')) return rows([]);
    if (sql.includes('coalesce(max(confirmation_version),0)+1')) return rows([{ version: 1 }]);
    if (sql.includes('insert into ocr.patient_confirmations')) return rows([confirmation]);
    if (sql.includes('from ocr.patient_confirmations where id=$1')) return rows([confirmation]);
    if (sql.includes('insert into ocr.outbox_events')) {
      if (options.outboxError) throw options.outboxError;
      return rows([]);
    }
    if (sql.includes('from ocr.publications where facility_id=$1')) return rows(options.replayed ? [options.replayed] : []);
    if (sql.includes('select id::text from ocr.publications where validation_id=$1')) return rows([]);
    if (sql.includes('insert into ocr.publications')) return rows([publicationRow]);
    if (sql.includes("update ocr.publications set status='processing'")) {
      return rows(options.claimRefused ? [] : [{ ...publicationRow, status: 'processing',
        attempt_count: options.claimedAttempt ?? 1, row_version: '2' }]);
    }
    if (sql === 'select * from ocr.publications where id=$1') return rows(options.current ? [options.current] : []);
    if (sql.includes("update ocr.publications set status='published'")) {
      return rows(options.publishLost ? [] : [{ ...publicationRow, status: 'published', row_version: '3' }]);
    }
    if (sql.includes("update ocr.publications set status='failed'")) {
      // The failure update requires the same processing token as the publish
      // update, so after a lost claim it matches no row either.
      return rows(options.publishLost ? [] : [{ ...publicationRow, status: 'failed', failure_code: params[2],
        failure_summary: params[3], attempt_count: options.claimedAttempt ?? 1, row_version: '3' }]);
    }
    if (sql.includes('from ocr.publications where validation_id=$1 order by requested_at')) {
      order.push('select publications');
      return rows([{ ...publication, status: 'published' }]);
    }
    throw new Error(`Unexpected SQL in test: ${sql}`);
  };
  // Each transaction gets its own client, so an event written in a separate
  // transaction would not match the read's client.
  const clients: PoolClient[] = [];
  const database = { withTransaction: jest.fn(async <T>(_context: DataAccessContext,
    operation: (db: PoolClient) => Promise<T>) => {
    const client = { query: jest.fn(async (sql: string, params?: unknown[]) => route(sql, params)) } as unknown as PoolClient;
    clients.push(client);
    return operation(client);
  }) } as unknown as DatabaseService;
  const ehrApi = { getOcrDocumentSource: jest.fn(async () => {
    order.push('source');
    return source;
  }), createOcrClinicalNote: options.ehrNote ?? jest.fn() } as unknown as EhrApiService;
  const identity = { authorize: jest.fn(async () => {
    order.push('authorize');
    return { allowed: options.allowed ?? true, breakGlass: false };
  }) } as unknown as IdentityApiService;
  const audit = { recordWithClient: jest.fn(async (_client: PoolClient, event: { action: string }) => {
    order.push(`audit ${event.action}`);
    if (options.auditFails) throw new Error('audit insert failed');
  }) } as unknown as AuditService;
  const service = new OcrService(database, identity, audit, ehrApi,
    (options.labApi ?? {}) as LabApiService, {} as PharmacyApiService,
    { enabled: options.publicationPaused !== true } as OcrPublicationSwitch,
    { aiReadingOn: options.aiReadingOn === true,
      ...(options.doseChecks === undefined ? {} : { doseChecks: options.doseChecks }) } as OcrReadingSwitch);
  return { service, clients, database, audit, identity, ehrApi, order };
}

function auditEvents(audit: AuditService) {
  return (audit.recordWithClient as jest.Mock).mock.calls as [PoolClient, Record<string, unknown>][];
}

describe('OCR evidence reads write a patient-linked audit event in the read transaction', () => {
  const reads = [
    { name: 'findForDocument', action: 'ocr.job.find', details: { documentId },
      run: (service: OcrService) => service.findForDocument(documentId, context) },
    { name: 'listValidations', action: 'ocr.validation.list', details: { validationCount: 1 },
      run: (service: OcrService) => service.listValidations(jobId, context) },
    { name: 'listPublications', action: 'ocr.publication.list',
      details: { validationId, publicationCount: 1 },
      run: (service: OcrService) => service.listPublications(validationId, context) },
  ];

  it.each(reads)('$name records $action for the canonical patient after authorization', async (read) => {
    const { service, clients, database, audit, order } = harness();

    await read.run(service);

    expect(database.withTransaction).toHaveBeenCalledTimes(1);
    const events = auditEvents(audit);
    expect(events).toHaveLength(1);
    const [auditClient, event] = events[0]!;
    expect(auditClient).toBe(clients[0]);
    expect(event).toMatchObject({
      action: read.action, patientId, resourceType: 'ocr-job', resourceId: jobId,
      outcome: 'success', facilityId: context.facilityId, actorAccountId: context.actor.accountId,
      actorMembershipId: context.membershipId, purposeOfUse: context.purposeOfUse,
      correlationId: context.correlationId, sourceSystem: 'ocr-api',
    });
    // Identifiers and counts only: no extracted text, fields or corrections.
    expect(event.details).toEqual(read.details);
    expect(order.indexOf('authorize')).toBeGreaterThanOrEqual(0);
    expect(order.indexOf('authorize')).toBeLessThan(order.indexOf(`audit ${read.action}`));
  });

  it.each(reads)('$name fails closed when its audit event cannot be written', async (read) => {
    const { service } = harness({ auditFails: true });

    await expect(read.run(service)).rejects.toThrow('audit insert failed');
  });

  it.each(reads)('$name writes no audit event when the patient is not authorized', async (read) => {
    const { service, audit } = harness({ allowed: false });

    await expect(read.run(service)).rejects.toMatchObject({ code: 'OCR_JOB_NOT_FOUND' });
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  });

  it('findForDocument discloses nothing and writes no event when the document has no job', async () => {
    const { service, audit, identity } = harness({ jobRow: null });

    await expect(service.findForDocument(documentId, context)).resolves.toEqual({ job: null });
    expect(identity.authorize).not.toHaveBeenCalled();
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  });
});

describe('Every OCR API job event names the canonical patient', () => {
  const validatedJob = { ...job, status: 'validated', row_version: '5' };
  it.each([
    { actions: ['ocr.job.read'], run: (service: OcrService) => service.getJob(jobId, context) },
    { actions: ['ocr.extraction.list'], run: (service: OcrService) => service.listExtractions(jobId, context) },
    { actions: ['ocr.job.retry'],
      run: (service: OcrService) => service.retry(jobId, { expectedVersion: 4, reason: 'Provider timeout',
        purpose: 'healthcare-operations' }, context) },
    { actions: ['ocr.job.create'],
      run: (service: OcrService) => service.createJob({ documentId, provider: 'textract',
        purpose: 'healthcare-operations' }, 'ocr-create-key-000001', context) },
    { actions: ['ocr.job.reuse'], options: { reusable: true },
      run: (service: OcrService) => service.createJob({ documentId, provider: 'textract',
        purpose: 'healthcare-operations' }, 'ocr-create-key-000002', context) },
    { actions: ['ocr.validation.accept'],
      run: (service: OcrService) => service.validate(jobId, { extractionId: validation.extraction_id,
        expectedVersion: 4, validatedPayload: {}, disposition: 'validated', targetDomain: 'DOCUMENT_ONLY',
        candidateType: 'document_only', acceptedFields: {}, rejectedFields: [], corrections: [],
        reason: 'Reviewed against the source', purpose: 'healthcare-operations' },
      'ocr-validate-key-000001', context) },
    { actions: ['ocr.patient.confirm'], options: { jobRow: validatedJob },
      run: (service: OcrService) => service.confirmPatient(jobId, { patientId, expectedJobVersion: 5,
        method: 'source_document', reason: 'Matches the source document', purpose: 'healthcare-operations' },
      'ocr-confirm-key-000001', context) },
    { actions: ['ocr.publication.request', 'ocr.publication.succeed'], options: { jobRow: validatedJob },
      run: (service: OcrService) => service.createPublication(validationId, { validationVersion: 1,
        patientConfirmationId: confirmationId, targetOperation: 'retain_validated_document',
        purpose: 'direct-care' }, 'ocr-publish-key-000001', context) },
  ] as { actions: string[]; options?: Options; run: (service: OcrService) => Promise<unknown> }[])(
    '$actions links the source document patient when the job has none', async ({ actions, options, run }) => {
      const { service, audit } = harness(options);

      await run(service);

      const events = auditEvents(audit).map(([, event]) => event);
      expect(events.map((event) => event.action)).toEqual(actions);
      for (const event of events) expect(event.patientId).toBe(patientId);
    });

  // A lost claim updates no row here (the failure update needs the same
  // processing token), so an owning-service outage produces the failure.
  it('ocr.publication.fail names the publication patient', async () => {
    const error = new DomainProblem(503, 'EHR_SERVICE_UNAVAILABLE', 'EHR service is unavailable');
    const built = harness({ jobRow: validatedJob });
    (built.ehrApi.getOcrDocumentSource as jest.Mock).mockResolvedValueOnce(source).mockRejectedValueOnce(error);
    const { service, audit } = built;

    await expect(service.createPublication(validationId, { validationVersion: 1,
      patientConfirmationId: confirmationId, targetOperation: 'retain_validated_document',
      purpose: 'direct-care' }, 'ocr-publish-key-000002', context))
      .rejects.toBe(error);

    const events = auditEvents(audit).map(([, event]) => event);
    expect(events.map((event) => event.action)).toEqual(['ocr.publication.request', 'ocr.publication.fail']);
    expect(events[1]?.patientId).toBe(patientId);
  });
});

describe('OCR patient confirmation outbox', () => {
  const validatedJob = { ...job, status: 'validated', row_version: '5' };
  const confirm = (service: OcrService) => service.confirmPatient(jobId, { patientId, expectedJobVersion: 5,
    method: 'source_document', reason: 'Matches the source document', purpose: 'healthcare-operations' },
  'ocr-confirm-key-000002', context);

  it('refuses a second confirmation of the same job version with 409, not a server error', async () => {
    const duplicate = Object.assign(new Error('duplicate key value violates unique constraint'), {
      code: '23505', constraint: 'outbox_events_aggregate_id_event_type_aggregate_version_key' });
    const { service } = harness({ jobRow: validatedJob, outboxError: duplicate });

    const failure = await confirm(service).catch((error: unknown) => error);
    expect(failure).toBeInstanceOf(DomainProblem);
    expect(failure).toMatchObject({ code: 'OCR_PATIENT_ALREADY_CONFIRMED' });
    expect((failure as DomainProblem).getStatus()).toBe(409);
  });

  it('keeps any other outbox failure as it is', async () => {
    const other = Object.assign(new Error('connection lost'), { code: '08006' });
    const { service } = harness({ jobRow: validatedJob, outboxError: other });

    await expect(confirm(service)).rejects.toBe(other);
  });
});

describe('OCR publication switch', () => {
  it('answers 503 OCR_PUBLICATION_PAUSED and writes nothing while publication is paused', async () => {
    const { service, database, audit } = harness({ jobRow: { ...job, status: 'validated', row_version: '5' },
      publicationPaused: true });

    const failure = await service.createPublication(validationId, { validationVersion: 1,
      patientConfirmationId: confirmationId, targetOperation: 'retain_validated_document',
      purpose: 'direct-care' }, 'ocr-publish-key-000003', context).catch((error: unknown) => error);
    expect(failure).toBeInstanceOf(DomainProblem);
    expect(failure).toMatchObject({ code: 'OCR_PUBLICATION_PAUSED' });
    expect((failure as DomainProblem).getStatus()).toBe(503);
    expect(database.withTransaction).not.toHaveBeenCalled();
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  });

  it('still confirms the patient while publication is paused', async () => {
    const { service, audit } = harness({ jobRow: { ...job, status: 'validated', row_version: '5' },
      publicationPaused: true });

    await service.confirmPatient(jobId, { patientId, expectedJobVersion: 5, method: 'source_document',
      reason: 'Matches the source document', purpose: 'healthcare-operations' }, 'ocr-confirm-key-000003', context);
    expect(auditEvents(audit).map(([, event]) => event.action)).toEqual(['ocr.patient.confirm']);
  });
});

describe('extraction reuse follows the paper-reading contract and prompt version', () => {
  const create = (service: OcrService, key: string) => service.createJob({ documentId, provider: 'textract',
    purpose: 'healthcare-operations' }, key, context);
  function reuseQuery(clients: PoolClient[]) {
    const calls = clients.flatMap((client) => (client.query as jest.Mock).mock.calls as [string, unknown[]][]);
    const call = calls.find(([sql]) => sql.includes('ocr.extractions extraction'));
    if (!call) throw new Error('no reuse query');
    return call;
  }

  it('reuses only a hid-textract-v2 / hid-paper-reading-v2 extraction with the current prompt', async () => {
    const { service, clients } = harness();
    await create(service, 'ocr-create-key-000010');
    const [sql, params] = reuseQuery(clients);
    expect(sql).toMatch(/extraction\.provenance ->> 'processingContract' = \$6/);
    expect(sql).toMatch(/extraction\.structured_payload ->> 'contract' = \$7/);
    expect(sql).toMatch(/extraction\.provenance #>> '\{reading,promptVersion\}' = \$8/);
    expect(sql).toMatch(/coalesce\(extraction\.provenance #>> '\{reading,status\}', ''\) = any\(\$9::text\[\]\)/);
    expect(sql).toMatch(/coalesce\(extraction\.provenance #>> '\{reading,doseChecks,mode\}', 'off'\) = \$10/);
    expect(sql).toMatch(/coalesce\(extraction\.provenance #>> '\{reading,doseChecks,limitsVersion\}', ''\) = \$11/);
    expect(params.slice(5)).toEqual(['hid-textract-v2', 'hid-paper-reading-v2', 'hid-paper-reading-prompt-13', [],
      'off', '']);
  });

  // The query compares provenance.reading.doseChecks (absent with the checks off, so 'off' and '') with the switch:
  // a reading made with the checks off has neither, so it never matches 'on' and a table version.
  it('with dose checks off, reuses only a reading made with them off (a switch without the field is off)', async () => {
    for (const doseChecks of [null, undefined]) {
      const { service, clients } = harness({ doseChecks });
      await create(service, 'ocr-create-key-000014');
      expect(reuseQuery(clients)[1].slice(9)).toEqual(['off', '']);
    }
  });

  it('with dose checks on, never reuses a reading made with them off or under another table version', async () => {
    const on = { mode: 'on' as const, limitsVersion: 'signed-2' };
    const { service, clients } = harness({ doseChecks: on });
    await create(service, 'ocr-create-key-000015');
    expect(reuseQuery(clients)[1].slice(9)).toEqual(['on', 'signed-2']);
  });

  it('never reuses an ai_off or ai_failed reading while AI reading is on', async () => {
    const { service, clients } = harness({ aiReadingOn: true });
    await create(service, 'ocr-create-key-000011');
    expect(reuseQuery(clients)[1][8]).toEqual(['ai_off', 'ai_failed']);
  });

  it('creates a new job when nothing is reusable and reuses when something is', async () => {
    const fresh = harness({ aiReadingOn: true });
    await create(fresh.service, 'ocr-create-key-000012');
    expect(auditEvents(fresh.audit).map(([, event]) => event.action)).toEqual(['ocr.job.create']);
    const reused = harness({ aiReadingOn: true, reusable: true });
    await create(reused.service, 'ocr-create-key-000013');
    expect(auditEvents(reused.audit).map(([, event]) => event.action)).toEqual(['ocr.job.reuse']);
  });
});

describe('listExtractions answers the contract view only', () => {
  it('projects v2 and v1 rows and drops anything outside the contract', async () => {
    const v2 = extractionRow({ ...v2Payload() });
    const v1 = { ...extractionRow({ pages: [{ page: 1, text: 'Dx: Hypertension', confidence: 0.9 }] },
      { processingContract: 'hid-textract-v1', adapter: 'amazon-textract' }), id: '80000000-0000-4000-8000-000000000002',
    version: 2 };
    const broken = { ...extractionRow({ ...v2Payload(), rawModelOutput: 'model said' }),
      id: '80000000-0000-4000-8000-000000000003', version: 3 };
    const { service, audit } = harness({ extractionRows: [v2, v1, broken] });

    const result = await service.listExtractions(jobId, context) as { items: Array<Record<string, any>> };

    expect(result.items.map((item) => item.paperReading.contract)).toEqual(
      ['hid-paper-reading-v2', 'hid-textract-v1', null]);
    expect(Object.keys(result.items[0]!).sort()).toEqual(['attempt', 'confidence', 'contentDeleted', 'createdAt', 'id',
      'paperReading', 'provenance', 'provider', 'providerModel', 'rawText', 'reviewLearning', 'structuredPayload', 'version']);
    expect(result.items.map((item) => item.contentDeleted)).toEqual([false, false, false]);
    // The signal the website waits for before sending the optional review signals (section 15).
    expect(result.items.every((item) => item.reviewLearning === true)).toBe(true);
    expect(Object.keys(result.items[0]!.paperReading).sort()).toEqual(['contract', 'identity', 'items', 'pages', 'reading']);
    expect(result.items[0]!.paperReading.items).toHaveLength(3);
    expect(result.items[1]!.paperReading.pages[0].text).toBe('Dx: Hypertension');
    const json = JSON.stringify(result);
    expect(json).not.toMatch(/model said|rawModelOutput|usage|inferenceGeo|requests|refusals/);
    // The audit event carries counts and ids only, never extracted text.
    expect(JSON.stringify(auditEvents(audit))).not.toMatch(/Hypertension|Adaeze/);
  });
});

describe('A source the OCR worker deleted after 7 days (migration 0112)', () => {
  const deletedSource = { ...source, status: 'source_deleted' };
  const purgedRow = { ...extractionRow({}), rawText: null, structuredPayload: {} };

  it('lists the extraction as contentDeleted, with no text and an empty reading, from the document status', async () => {
    const built = harness({ extractionRows: [purgedRow] });
    (built.ehrApi.getOcrDocumentSource as jest.Mock).mockResolvedValue(deletedSource);
    const result = await built.service.listExtractions(jobId, context) as { items: Array<Record<string, any>> };
    expect(result.items).toHaveLength(1);
    expect(result.items[0]).toMatchObject({ contentDeleted: true, rawText: '', structuredPayload: {},
      paperReading: { contract: null, pages: [], identity: null, items: [], reading: null } });
    expect(auditEvents(built.audit).map(([, event]) => event.action)).toEqual(['ocr.extraction.list']);
  });

  it('creating a job on a document being deleted or deleted answers 410 and writes nothing', async () => {
    for (const status of ['source_deleting', 'source_deleted']) {
      const built = harness({ aiReadingOn: true });
      (built.ehrApi.getOcrDocumentSource as jest.Mock).mockResolvedValue({ ...source, status });
      await expect(built.service.createJob({ documentId, provider: 'textract', purpose: 'healthcare-operations' },
        'ocr-create-key-000099', context)).rejects.toMatchObject({ code: 'DOCUMENT_SOURCE_DELETED' });
      const statements = built.clients.flatMap((client) => (client.query as jest.Mock).mock.calls.map(([sql]) => String(sql)));
      expect(statements.filter((sql) => /^\s*(insert|update)\b/i.test(sql))).toEqual([]);
    }
  });

  it('treats a document being deleted (source_deleting) as deleted: no text, and writes refused', async () => {
    const built = harness({ extractionRows: [extractionRow({ ...v2Payload() })] });
    (built.ehrApi.getOcrDocumentSource as jest.Mock).mockResolvedValue({ ...source, status: 'source_deleting' });
    const result = await built.service.listExtractions(jobId, context) as { items: Array<Record<string, any>> };
    expect(result.items[0]).toMatchObject({ contentDeleted: true, rawText: '' });
    await expect(built.service.retry(jobId, { expectedVersion: 4, reason: 'Provider timeout',
      purpose: 'healthcare-operations' }, context)).rejects.toMatchObject({ code: 'DOCUMENT_SOURCE_DELETED' });
  });

  it('marks a row deleted by its document even if text were still there', async () => {
    const built = harness({ extractionRows: [extractionRow({ ...v2Payload() })] });
    (built.ehrApi.getOcrDocumentSource as jest.Mock).mockResolvedValue(deletedSource);
    const result = await built.service.listExtractions(jobId, context) as { items: Array<Record<string, any>> };
    expect(result.items[0]).toMatchObject({ contentDeleted: true, rawText: '', structuredPayload: {} });
  });

  it.each([
    ['retry', (service: OcrService) => service.retry(jobId, { expectedVersion: 4, reason: 'Provider timeout',
      purpose: 'healthcare-operations' }, context)],
    ['validate', (service: OcrService) => service.validate(jobId, { extractionId: validation.extraction_id,
      expectedVersion: 4, validatedPayload: {}, disposition: 'rejected', targetDomain: 'UNCLASSIFIED',
      candidateType: 'unclassified', acceptedFields: {}, rejectedFields: [], corrections: [],
      reason: 'Reviewed against the source', purpose: 'healthcare-operations' }, 'ocr-validate-key-000099', context)],
    ['confirm', (service: OcrService) => service.confirmPatient(jobId, { patientId, expectedJobVersion: 4,
      method: 'source_document', reason: 'Matches the source document', purpose: 'healthcare-operations' },
      'ocr-confirm-key-000099', context)],
    ['publish', (service: OcrService) => service.createPublication(validationId, { validationVersion: 1,
      patientConfirmationId: confirmationId, targetOperation: 'retain_validated_document', purpose: 'direct-care' },
      'ocr-publish-key-000099', context)],
  ] as [string, (service: OcrService) => Promise<unknown>][])('refuses %s with 410 DOCUMENT_SOURCE_DELETED and writes nothing',
    async (_name, run) => {
      const built = harness({ jobRow: { ...job, status: 'validated', row_version: '5' } });
      (built.ehrApi.getOcrDocumentSource as jest.Mock).mockResolvedValue(deletedSource);
      const refusal = await run(built.service).catch((error: unknown) => error);
      expect(refusal).toBeInstanceOf(DomainProblem);
      expect((refusal as DomainProblem).getStatus()).toBe(410);
      expect((refusal as DomainProblem).code).toBe('DOCUMENT_SOURCE_DELETED');
      expect((refusal as DomainProblem).message).toBe('Source page deleted after 7 days');
      const statements = built.clients.flatMap((client) => (client.query as jest.Mock).mock.calls.map(([sql]) => String(sql)));
      expect(statements.filter((sql) => /^\s*(insert|update)\b/i.test(sql))).toEqual([]);
      expect(auditEvents(built.audit)).toEqual([]);
    });
});

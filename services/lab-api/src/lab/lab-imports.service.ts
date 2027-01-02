import { randomUUID } from 'node:crypto';
import { Injectable } from '@nestjs/common';
import type { PoolClient, QueryResultRow } from 'pg';
import { AuditService } from '../audit/audit.service';
import { chartRecordIds, mergedReadDetails, queryChartRecords } from '../common/patient-record-ids';
import { DomainProblem } from '../common/problem';
import { requestDigest } from '../common/idempotency';
import type { DataAccessContext } from '../common/request-context';
import { DatabaseService } from '../database/database.service';
import { IdentityService } from '../identity/identity.service';
import { LAB_IMPORT_PAGE_DEFAULT, LAB_IMPORT_PAGE_MAX } from './dto/create-lab-import.dto';
import type { CreateLabImportDto, ImportedLabObservationDto, ListLabImportsQueryDto } from './dto/create-lab-import.dto';
import type { OcrLabImportCommand } from './lab-import.types';
import { patientReadable } from './patient-readable';

interface ImportRow extends QueryResultRow {
  id: string; patient_id: string; facility_id: string; source_type: 'IMPORTED_EXTERNAL';
  status: string; external_lab_name: string | null; external_reference: string | null;
  collected_at: Date | null; reported_at: Date | null; received_at: Date;
  source_document_id: string; ocr_job_id: string | null; extraction_id: string | null;
  validation_id: string | null; validation_version: number | null; publication_id: string | null;
  row_version: string; created_at: Date;
}

const OBSERVATION_COLUMNS = `id::text,"ordinal",test_code as "testCode",test_name as "testName",value,
  value_text as "valueText",unit,reference_range as "referenceRange",
  abnormal_flag as "abnormalFlag",reported_at as "reportedAt",status,created_at as "createdAt"`;

const IMPORT_SELECT = `select id::text,patient_id::text,facility_id::text,source_type,status,
  external_lab_name,external_reference,collected_at,reported_at,received_at,
  source_document_id::text,ocr_job_id::text,extraction_id::text,validation_id::text,
  validation_version,publication_id::text,row_version::text,created_at from lab.imported_evidence`;

/**
 * One page of a chart's imported Lab evidence, newest received first: $1 the
 * chart patient, $2 the facility, $3 the cursor (the last import id of the
 * previous page, or null), $4 rows to read. ID-8b (0175): the chart's record
 * ids (identity.patient_record_ids, called once, from the materialized `chart`
 * CTE), in the page and in the cursor's lookup alike, so an import of a record
 * linked to the chart by a merge is listed, and a cursor that is one of them
 * goes on from it. The 0017 read policies check facility and consent again.
 * Exported for the tests.
 */
export const LAB_PATIENT_IMPORTS_QUERY = `with chart as materialized (select ${chartRecordIds(1)} as record_ids)
${IMPORT_SELECT} e where e.patient_id=any((select chart.record_ids from chart)::uuid[]) and e.facility_id=$2
  and ($3::uuid is null or (e.received_at,e.id) < (select c.received_at,c.id from lab.imported_evidence c
    where c.id=$3::uuid and c.patient_id=any((select chart.record_ids from chart)::uuid[]) and c.facility_id=$2))
 order by e.received_at desc, e.id desc limit $4`;

/**
 * The observations of the page's imports: $1 the import ids, $2 their own
 * patients (ID-8b: the chart patient, or a record linked to it, as the page
 * read them), $3 the facility. Bound to the page's rows, so it needs no second
 * call of identity.patient_record_ids. Exported for the tests.
 */
export const LAB_IMPORT_OBSERVATIONS_QUERY = `select import_id::text as "importId",${OBSERVATION_COLUMNS} from lab.imported_observations
         where import_id=any($1::uuid[]) and patient_id=any($2::uuid[]) and facility_id=$3 order by import_id,"ordinal"`;

@Injectable()
export class LabImportsService {
  constructor(private readonly database: DatabaseService, private readonly identity: IdentityService,
    private readonly audit: AuditService) {}

  async createExternal(context: DataAccessContext, input: CreateLabImportDto, key: string) {
    return this.create(context, { ...input }, key, null);
  }

  async createFromOcr(context: DataAccessContext, input: OcrLabImportCommand): Promise<{ id: string; status: string; version: number }> {
    return this.create(context, input, `ocr-publication:${input.publicationId}`, input);
  }

  /**
   * One import with its observations. Its row says whose it is, so it is read
   * first: one that this reader's row policies hide answers 404, as an id that
   * is no import does, and Identity is not asked. The access can end after
   * Identity's yes, and the policies then hide the observations: refused as
   * listForPatient refuses, never an import without its values.
   */
  async get(context: DataAccessContext, importId: string) {
    let shown: ImportRow | undefined;
    const read = () => this.database.withTransaction(context, async (client) => {
      const row = await this.find(client, importId);
      // An import is never deleted: one that the first read showed is hidden now.
      if (!row && shown) return undefined;
      if (!row) throw new DomainProblem(404, 'LAB_IMPORT_NOT_FOUND', 'Imported Lab evidence was not found');
      // ID-8b (F12, a known answer): authorized as the import's own patient. An import of a record merged into a chart
      // (which the chart's import list shows through the link) answers 403 here: that record's grants ended at the
      // merge, and Identity needs a grant on the exact patient asked for.
      if (!shown) await this.authorize(row.patient_id, context, 'read_records');
      shown = row;
      const observations = await client.query(
        `select ${OBSERVATION_COLUMNS} from lab.imported_observations where import_id=$1 order by "ordinal"`, [row.id]);
      if (!await patientReadable(client, row.patient_id, context.facilityId)) return undefined;
      await this.audit.recordWithClient(client, this.auditEvent(context, row, 'lab.import.read'));
      return { ...this.project(row), observations: observations.rows };
    });
    // Once more before it is refused, as listForPatient: the patient may have replaced the grant meanwhile.
    const evidence = await read() ?? await read();
    if (evidence) return evidence;
    await this.audit.record({ ...this.auditEvent(context, shown!, 'lab.import.read', { reason: 'row_policy' }), outcome: 'denied' });
    throw accessDenied();
  }

  /**
   * One patient's imported Lab evidence with its observations, newest received
   * first (received_at desc, id desc: the 0017 patient timeline index). The
   * same canonical read_records decision as get(), but before any query, so a
   * refusal reads no row and writes no audit. Rows are this facility's only:
   * the query names the facility and the 0017 read policies check facility and
   * the consent grant again. The cursor is the last import id of the previous
   * page; one not visible here (another patient or facility) ends the list.
   * One audit row per page, with ids and counts only. ID-8b: the chart's
   * records (LAB_PATIENT_IMPORTS_QUERY), each import still naming its own
   * patient; a page that reached a linked record adds viaMerge and the linked
   * ids to its audit row, which names the chart patient.
   */
  async listForPatient(context: DataAccessContext, query: ListLabImportsQueryDto) {
    const { patientId } = query;
    const limit = Math.min(Math.max(query.limit ?? LAB_IMPORT_PAGE_DEFAULT, 1), LAB_IMPORT_PAGE_MAX);
    const cursor = query.cursor ?? null;
    await this.authorize(patientId, context, 'read_records');
    const event = {
      correlationId: context.correlationId, actorType: 'staff' as const, actorSubject: context.actor.subject,
      actorAccountId: context.actor.accountId, actorMembershipId: context.membershipId,
      organizationId: context.actor.facility?.organizationId, facilityId: context.facilityId, patientId,
      action: 'lab.import.list', resourceType: 'lab-imported-evidence-collection',
      purposeOfUse: context.purposeOfUse, sourceSystem: 'lab-api',
    };
    const read = () => this.database.withTransaction(context, async (client) => {
      // ID-8b: through the chart's linked records where the database has 0175, else the chart patient alone.
      const page = await queryChartRecords<ImportRow>(client, LAB_PATIENT_IMPORTS_QUERY,
        [patientId, context.facilityId, cursor, limit + 1]);
      const rows = page.rows.slice(0, limit);
      const ids = rows.map((row) => row.id);
      const owners = [...new Set(rows.map((row) => row.patient_id))];
      const observations = ids.length === 0 ? [] : (await client.query<{ importId: string } & QueryResultRow>(
        LAB_IMPORT_OBSERVATIONS_QUERY, [ids, owners, context.facilityId])).rows;
      const byImport = new Map<string, QueryResultRow[]>(ids.map((id) => [id, []]));
      for (const { importId, ...observation } of observations) byImport.get(importId)?.push(observation);
      if (!await patientReadable(client, patientId, context.facilityId)) return undefined;
      await this.audit.recordWithClient(client, { ...event, outcome: 'success',
        details: { recordCount: rows.length, observationCount: observations.length, importIds: ids,
          ...mergedReadDetails(rows.map((row) => row.patient_id), patientId) } });
      return {
        records: rows.map((row) => ({ ...this.project(row), observations: byImport.get(row.id) ?? [] })),
        nextCursor: page.rows.length > limit ? rows.at(-1)!.id : null,
      };
    });
    // The access ended after Identity's yes: refused, never an empty list. Read once more first, because the patient may
    // have replaced the grant meanwhile, and a new grant counts only in a transaction begun after it.
    const page = await read() ?? await read();
    if (page) return page;
    await this.audit.record({ ...event, outcome: 'denied', details: { reason: 'row_policy' } });
    throw accessDenied();
  }

  private async create(context: DataAccessContext,
    input: CreateLabImportDto | OcrLabImportCommand, key: string, ocr: OcrLabImportCommand | null) {
    await this.authorize(input.patientId, context, 'write_records');
    const digest = requestDigest('lab.imported-evidence.create', {
      facilityId: context.facilityId, patientId: input.patientId, sourceDocumentId: input.sourceDocumentId,
      externalLabName: input.externalLabName ?? null, externalReference: input.externalReference ?? null,
      collectedAt: input.collectedAt ?? null, reportedAt: input.reportedAt ?? null,
      observations: input.observations, publicationId: ocr?.publicationId ?? null,
      validationId: ocr?.validationId ?? null, validationVersion: ocr?.validationVersion ?? null,
    });
    return this.database.withTransaction(context, async (client) => {
      // Imported evidence is insert-only (0017 trigger; no UPDATE for the runtime
      // role, so no row lock). Unique keys allow one import per idempotency key and
      // publication; DatabaseService reruns the SERIALIZABLE loser of a race (Stage 9).
      const existingResult = await client.query<ImportRow & { request_sha256: string }>(
        `select id::text,patient_id::text,facility_id::text,source_type,status,
          external_lab_name,external_reference,collected_at,reported_at,received_at,
          source_document_id::text,ocr_job_id::text,extraction_id::text,validation_id::text,
          validation_version,publication_id::text,row_version::text,created_at,request_sha256
         from lab.imported_evidence where (facility_id=$1 and created_by=$2 and idempotency_key=$3)
          or ($4::uuid is not null and publication_id=$4)`,
        [context.facilityId, context.actor.accountId, key, ocr?.publicationId ?? null]);
      const existing = existingResult.rows[0];
      if (existing) {
        if (existing.request_sha256 !== digest) throw new DomainProblem(409, 'IDEMPOTENCY_CONFLICT', 'Idempotency-Key was used for different Lab evidence');
        return this.project(existing);
      }
      const importId = randomUUID();
      const inserted = await client.query<ImportRow>(
        `insert into lab.imported_evidence (id,patient_id,facility_id,external_lab_name,external_reference,
          collected_at,reported_at,source_document_id,ocr_job_id,extraction_id,validation_id,
          validation_version,publication_id,reviewed_by,created_by,created_by_membership_id,
          idempotency_key,request_sha256,correlation_id)
         values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19)
         returning *`,
        [importId,input.patientId,context.facilityId,input.externalLabName ?? null,input.externalReference ?? null,
          input.collectedAt ?? null,input.reportedAt ?? null,input.sourceDocumentId,ocr?.ocrJobId ?? null,
          ocr?.extractionId ?? null,ocr?.validationId ?? null,ocr?.validationVersion ?? null,
          ocr?.publicationId ?? null,ocr?.reviewedBy ?? context.actor.accountId,context.actor.accountId,
          context.membershipId,key,digest,context.correlationId]);
      const row = inserted.rows[0];
      if (!row) throw new DomainProblem(503, 'LAB_IMPORT_NOT_CREATED', 'Imported Lab evidence could not be created');
      await this.insertObservations(client, row, input.observations);
      await client.query(
        `insert into lab.outbox_events(event_type,aggregate_id,aggregate_version,facility_id,patient_id,correlation_id,payload)
         values ('LabImportedEvidenceCreated',$1,1,$2,$3,$4,$5::jsonb)`,
        [row.id,row.facility_id,row.patient_id,context.correlationId,JSON.stringify({ importId: row.id, sourceType: 'IMPORTED_EXTERNAL' })]);
      await this.audit.recordWithClient(client, this.auditEvent(context, row, 'lab.import.create', {
        sourceType: 'IMPORTED_EXTERNAL', publicationId: ocr?.publicationId, observationCount: input.observations.length,
      }));
      return this.project(row);
    }, { isolationLevel: 'SERIALIZABLE' });
  }

  private async authorize(patientId: string, context: DataAccessContext, action: 'read_records' | 'write_records') {
    const decision = await this.identity.authorize(patientId, action, context.purposeOfUse, context);
    if (!decision.allowed || (action === 'write_records' && decision.breakGlass)) {
      throw accessDenied();
    }
  }

  private async insertObservations(client: PoolClient, row: ImportRow, observations: ImportedLabObservationDto[]) {
    for (const [index, item] of observations.entries()) {
      if (!item.value?.trim() && !item.valueText?.trim()) {
        throw new DomainProblem(400, 'LAB_OBSERVATION_VALUE_REQUIRED', 'Each imported observation requires a value or text result');
      }
      await client.query(
        `insert into lab.imported_observations(import_id,facility_id,patient_id,"ordinal",test_code,test_name,
          value,value_text,unit,reference_range,abnormal_flag,reported_at)
         values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12)`,
        [row.id,row.facility_id,row.patient_id,index + 1,item.testCode ?? null,item.testName.trim(),
          item.value?.trim() || null,item.valueText?.trim() || null,item.unit?.trim() || null,
          item.referenceRange?.trim() || null,item.abnormalFlag ?? 'unknown',item.reportedAt ?? null]);
    }
  }

  private async find(client: PoolClient, id: string): Promise<ImportRow | undefined> {
    return (await client.query<ImportRow>(`${IMPORT_SELECT} where id=$1`, [id])).rows[0];
  }

  private project(row: ImportRow) {
    return { id: row.id, patientId: row.patient_id, facilityId: row.facility_id, sourceType: row.source_type,
      status: row.status, externalLabName: row.external_lab_name, externalReference: row.external_reference,
      collectedAt: row.collected_at, reportedAt: row.reported_at, receivedAt: row.received_at,
      sourceDocumentId: row.source_document_id, ocrJobId: row.ocr_job_id, extractionId: row.extraction_id,
      validationId: row.validation_id, validationVersion: row.validation_version, publicationId: row.publication_id,
      version: Number(row.row_version), createdAt: row.created_at };
  }

  private auditEvent(context: DataAccessContext, row: ImportRow, action: string, details?: Record<string, unknown>) {
    return { correlationId: context.correlationId, actorType: 'staff' as const, actorSubject: context.actor.subject,
      actorAccountId: context.actor.accountId, actorMembershipId: context.membershipId,
      organizationId: context.actor.facility?.organizationId, facilityId: context.facilityId,
      patientId: row.patient_id, action, resourceType: 'lab-imported-evidence', resourceId: row.id,
      outcome: 'success' as const, purposeOfUse: context.purposeOfUse, details, sourceSystem: 'lab-api' };
  }
}

function accessDenied(): DomainProblem {
  return new DomainProblem(403, 'LAB_IMPORT_ACCESS_DENIED', 'Imported Lab evidence access is not authorized');
}

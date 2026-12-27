import { randomUUID } from 'node:crypto';
import { Injectable, Logger } from '@nestjs/common';
import type { PoolClient, QueryResultRow } from 'pg';
import { AuditService } from '../audit/audit.service';
import { DomainProblem } from '../common/problem';
import { requestDigest, requireIdempotencyKey } from '../common/idempotency';
import type { DataAccessContext } from '../common/request-context';
import { DatabaseService } from '../database/database.service';
import { IdentityApiService } from '../integrations/identity-api.service';
import { EhrApiService } from '../integrations/ehr-api.service';
import type { ConfirmOcrPatientDto } from './dto/confirm-ocr-patient.dto';
import type { CreateOcrPublicationDto } from './dto/create-ocr-publication.dto';
import type { CreateOcrJobDto } from './dto/create-ocr-job.dto';
import type { RetryOcrJobDto } from './dto/retry-ocr-job.dto';
import type { ValidateOcrJobDto } from './dto/validate-ocr-job.dto';
import { assertCandidateClassification, assertPublishableCandidate, clinicalNoteCandidate,
  expectedPublicationOperation, importedLabCandidate,
  importedMedicationCandidates, paperRecordDraftNote, type ImportedMedicationEntry, type OcrTargetDomain } from './ocr-publication-policy';
import { lagosToday } from './paper-date';
import { LabApiService } from '../integrations/lab-api.service';
import { OcrPublicationSwitch } from './ocr-publication-switch';
import { PharmacyApiService } from '../integrations/pharmacy-api.service';
import { OcrReadingSwitch } from './ocr-reading-switch';
import { REVIEW_OUTCOME_SCHEMA, safeReviewOutcome, type ReviewOutcome,
  type ReviewOutcomeFailure } from './quality/review-outcome';
import { projectExtraction, type ExtractionRow } from './reading/extraction-view';
import { OcrLearningService, type LearningReview } from './learning/learning.service';
import { PAPER_READING_CONTRACT } from './reading/paper-reading.contract';
import { OCR_PROCESSING_CONTRACT, PROMPT_VERSION, READINGS_REDONE_WHEN_AI_ON } from './reading/reading-versions';

interface OcrJobRow extends QueryResultRow {
  id: string;
  facility_id: string;
  document_id: string;
  patient_id: string | null;
  status: string;
  provider: string;
  attempt_count: number;
  max_attempts: number;
  row_version: string;
  created_at: Date;
  confirmation_id?: string | null;
  confirmed_patient_id?: string | null;
  confirmation_version?: number | null;
  confirmation_method?: string | null;
  confirmed_at?: Date | null;
}

interface ValidationRow extends QueryResultRow {
  id: string; job_id: string; facility_id: string; extraction_id: string;
  validation_version: number; disposition: 'validated' | 'rejected';
  target_domain: 'EHR' | 'LAB' | 'PHARMACY' | 'DOCUMENT_ONLY' | 'UNCLASSIFIED';
  candidate_type: string; accepted_fields: Record<string, unknown>;
  rejected_fields: readonly Record<string, unknown>[]; corrections: readonly Record<string, unknown>[];
  reason: string; validated_by: string; created_at: Date;
  document_id: string; patient_id: string | null;
  job_status: string;
}

interface ConfirmationRow extends QueryResultRow {
  id: string; job_id: string; patient_id: string; confirmation_version: number;
  method: string; created_at: Date; request_sha256: string; confirmed_by?: string;
}

/**
 * Who may publish, and as what (0113, owner decision of 2026-11-11): the
 * publisher's own direct-care write grant publishes as before, for every
 * target; the patient's dedicated records-processing grant
 * (identity.records_processing_write_grant) publishes a clinical-note reading
 * as a draft into the patient's "Imported paper records" encounter, and
 * nothing else. The cover (approval, Access PIN, share) never counts.
 */
type PublicationBasis = 'direct_care' | 'records_processing_grant';

interface PublicationAuthority {
  source: Awaited<ReturnType<EhrApiService['getOcrDocumentSource']>>;
  basis: PublicationBasis;
  /** The dedicated grant, under records_processing_grant. */
  grantId?: string;
  /** The context the owning domain is called with: healthcare-operations under the dedicated grant. */
  context: DataAccessContext;
}

interface PublicationRow extends QueryResultRow {
  id: string; job_id: string; validation_id: string; validation_version: number;
  patient_confirmation_id: string; facility_id: string; patient_id: string;
  target_domain: string; target_operation: string; status: 'pending' | 'processing' | 'published' | 'failed';
  request_sha256: string; attempt_count: number; max_attempts: number;
  target_resource_type: string | null; target_resource_id: string | null;
  failure_code: string | null; failure_summary: string | null; row_version: string;
  /** 0113: the basis the request was authorized on; every attempt takes the same route. Null before 0113: direct care. */
  publication_basis?: PublicationBasis | null;
  requested_at: Date; completed_at: Date | null;
}

const JOB_SELECT = `
  select id::text, facility_id::text, document_id::text, patient_id::text,
         status, provider, attempt_count, max_attempts, row_version::text, created_at
         ,(select confirmation.id::text from ocr.patient_confirmations confirmation
             where confirmation.job_id=ocr.jobs.id order by confirmation.confirmation_version desc limit 1) as confirmation_id
         ,(select confirmation.patient_id::text from ocr.patient_confirmations confirmation
             where confirmation.job_id=ocr.jobs.id order by confirmation.confirmation_version desc limit 1) as confirmed_patient_id
         ,(select confirmation.confirmation_version from ocr.patient_confirmations confirmation
             where confirmation.job_id=ocr.jobs.id order by confirmation.confirmation_version desc limit 1) as confirmation_version
         ,(select confirmation.method from ocr.patient_confirmations confirmation
             where confirmation.job_id=ocr.jobs.id order by confirmation.confirmation_version desc limit 1) as confirmation_method
         ,(select confirmation.created_at from ocr.patient_confirmations confirmation
             where confirmation.job_id=ocr.jobs.id order by confirmation.confirmation_version desc limit 1) as confirmed_at
    from ocr.jobs`;

/**
 * ehr.documents.status while the OCR worker deletes the source and its reading 7 days after the job finished, and
 * once it did (migration 0112). From the first, nothing is reviewed, retried, published or read again.
 */
const SOURCE_DELETION_STATUSES: ReadonlySet<string> = new Set(['source_deleting', 'source_deleted']);
const sourceDeleted = () => new DomainProblem(410, 'DOCUMENT_SOURCE_DELETED', 'Source page deleted after 7 days');

/** Publication failure codes a later request may retry; any other failure is terminal. */
const RETRYABLE_PUBLICATION_FAILURES = ['OWNING_SERVICE_UNAVAILABLE', 'REQUEST_IN_PROGRESS'];

export const OCR_PUBLISH_NEEDS_DIRECT_CARE_MESSAGE = 'Ask a clinician with access to this patient to publish it.';

function isTerminalFailure(publication: PublicationRow): boolean {
  return publication.status === 'failed' && publication.failure_code !== null
    && !RETRYABLE_PUBLICATION_FAILURES.includes(publication.failure_code);
}

@Injectable()
export class OcrService {
  private readonly logger = new Logger(OcrService.name);

  constructor(
    private readonly database: DatabaseService,
    private readonly identity: IdentityApiService,
    private readonly audit: AuditService,
    private readonly ehrApi: EhrApiService,
    private readonly labApi: LabApiService,
    private readonly pharmacyApi: PharmacyApiService,
    private readonly publicationSwitch: OcrPublicationSwitch,
    private readonly readingSwitch: OcrReadingSwitch,
    // OCR learning (0172/0173); tests that build the service by hand get one that answers nothing on their mocks.
    private readonly learning: OcrLearningService = new OcrLearningService(),
  ) {}

  async createJob(input: CreateOcrJobDto, idempotencyHeader: string | undefined, context: DataAccessContext) {
    const idempotencyKey = requireIdempotencyKey(idempotencyHeader);
    const digest = requestDigest('ocr.job.create', {
      facilityId: context.facilityId,
      documentId: input.documentId,
      patientId: input.patientId ?? null,
      provider: input.provider,
      maxAttempts: input.maxAttempts ?? 3,
    });
    return this.database.withTransaction(context, async (client) => {
      const existing = await client.query<OcrJobRow>(
        `${JOB_SELECT} where facility_id = $1 and created_by = $2
          and operation = 'ocr.extract' and idempotency_key = $3 for update`,
        [context.facilityId, context.actor.accountId, idempotencyKey],
      );
      // A replay is answered first, as before the consent precheck: a key
      // reused for a different request (another patientId included) is 409
      // IDEMPOTENCY_CONFLICT, and an exact replay is authorized as the
      // existing job it names, so a lapsed cover answers 404
      // OCR_JOB_NOT_FOUND and never reveals the job with a 403.
      const replay = existing.rows[0];
      if (replay) {
        const hash = await client.query<{ request_sha256: string }>(
          `select request_sha256 from ocr.jobs where id = $1`, [replay.id],
        );
        if (hash.rows[0]?.request_sha256 !== digest) {
          throw new DomainProblem(409, 'IDEMPOTENCY_CONFLICT', 'Idempotency-Key was used for a different OCR request');
        }
        await this.authorizeJob(replay, context, 'read_records');
        return this.project(replay);
      }

      // A new job that names the patient: ask Identity about that patient
      // before any document is read. Under healthcare-operations the EHR
      // row-level security hides a document whose patient has not allowed
      // records processing, so the source read alone would answer 404 and the
      // staff member could not tell a missing document from a missing
      // consent. This is a precheck, not authorize: it opens nothing, so the
      // named patient gets no "Your records were opened" notice and Identity
      // records no allowed read for them; a wrong patientId with cover still
      // ends in the mismatch or not-found answers below, having touched
      // nobody. The authorize on the source patient after the mismatch check
      // stays the one call that notes and audits the read. Without a
      // patientId, or against an Identity without the precheck, the source
      // read decides and a 404 there stays a 404.
      if (input.patientId) {
        const precheck = await this.identity.precheckRecordsRead(input.patientId, context.purposeOfUse, context);
        if (precheck && !precheck.allowed) {
          throw new DomainProblem(403, 'OCR_RECORDS_PROCESSING_CONSENT_REQUIRED',
            'The patient has not allowed records processing for this staff member');
        }
      }

      const source = await this.ehrApi.getOcrDocumentSource(input.documentId, context);
      // The database refuses a job on such a document too (0112, ocr.validate_job_write).
      if (SOURCE_DELETION_STATUSES.has(source.status)) throw sourceDeleted();
      if (source.status !== 'available' || source.scanStatus !== 'clean'
          || !source.objectVersionId || !source.sha256Hex) {
        throw new DomainProblem(409, 'OCR_SOURCE_NOT_ELIGIBLE', 'OCR source must have exact clean immutable object evidence');
      }
      if (input.patientId && input.patientId !== source.patientId) {
        throw new DomainProblem(409, 'OCR_PATIENT_MISMATCH', 'OCR patient association does not match the source document');
      }
      const authorization = await this.identity.authorize(
        source.patientId, 'read_records', context.purposeOfUse, context,
      );
      if (!authorization.allowed) throw new DomainProblem(403, 'OCR_ACCESS_DENIED', 'OCR source access is not authorized');

      // A different HTTP idempotency key must not buy the same extraction
      // twice. Reuse is limited to exact immutable source evidence, provider,
      // the versioned processing contract stored in extraction provenance, a
      // 'hid-paper-reading-v2' payload and the current prompt version. While AI
      // reading is on, a reading made with AI off or whose AI step failed is
      // never reused: a new job reads the paper again.
      const reusable = await client.query<OcrJobRow>(
        `${JOB_SELECT} where facility_id = $1 and document_id = $2
           and source_object_version_id = $3 and source_sha256_hex = $4 and provider = $5
           and exists (
             select 1 from ocr.extractions extraction
              where extraction.job_id = ocr.jobs.id
                and extraction.provenance ->> 'processingContract' = $6
                and extraction.structured_payload ->> 'contract' = $7
                and extraction.provenance #>> '{reading,promptVersion}' = $8
                and not (coalesce(extraction.provenance #>> '{reading,status}', '') = any($9::text[]))
           )
         order by created_at desc, id desc limit 1`,
        [context.facilityId, source.id, source.objectVersionId, source.sha256Hex,
          input.provider, OCR_PROCESSING_CONTRACT, PAPER_READING_CONTRACT, PROMPT_VERSION,
          this.readingSwitch.aiReadingOn ? [...READINGS_REDONE_WHEN_AI_ON] : []],
      );
      const reusableJob = reusable.rows[0];
      if (reusableJob) {
        await this.audit.recordWithClient(client,
          this.auditEvent(context, 'ocr.job.reuse', reusableJob, source.patientId));
        this.logger.log(JSON.stringify({ event: 'ocr.job.duplicate_avoided', duplicateAvoided: 1,
          jobId: reusableJob.id, correlationId: context.correlationId,
          provider: input.provider, processingContract: OCR_PROCESSING_CONTRACT, promptVersion: PROMPT_VERSION }));
        return this.project(reusableJob);
      }

      const inserted = await client.query<OcrJobRow>(
        `insert into ocr.jobs (
           id, facility_id, document_id, patient_id, source_object_version_id,
           source_sha256_hex, idempotency_key, request_sha256, provider,
           max_attempts, created_by, created_by_membership_id, correlation_id
         ) values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)
         returning id::text, facility_id::text, document_id::text, patient_id::text,
                   status, provider, attempt_count, max_attempts, row_version::text, created_at`,
        [
          randomUUID(), context.facilityId, source.id, input.patientId ?? null,
          source.objectVersionId, source.sha256Hex, idempotencyKey, digest,
          input.provider, input.maxAttempts ?? 3, context.actor.accountId,
          context.membershipId, context.correlationId,
        ],
      );
      const row = inserted.rows[0];
      if (!row) throw new DomainProblem(503, 'OCR_JOB_NOT_CREATED', 'OCR job could not be created');
      await this.audit.recordWithClient(client, this.auditEvent(context, 'ocr.job.create', row, source.patientId));
      return this.project(row);
    });
  }

  async getJob(jobId: string, context: DataAccessContext) {
    return this.database.withTransaction(context, async (client) => {
      const row = await this.findJob(client, jobId);
      const source = await this.authorizeJob(row, context, 'read_records');
      await this.audit.recordWithClient(client, this.auditEvent(context, 'ocr.job.read', row, source.patientId));
      return this.project(row);
    });
  }

  async findForDocument(documentId: string, context: DataAccessContext) {
    return this.database.withTransaction(context, async (client) => {
      const result = await client.query<OcrJobRow>(
        `${JOB_SELECT} where document_id=$1 order by created_at desc,id desc limit 1`, [documentId]);
      const row = result.rows[0];
      // No job means nothing was disclosed and no patient is known; the
      // request audit records the lookup itself.
      if (!row) return { job: null };
      const source = await this.authorizeJob(row, context, 'read_records');
      await this.audit.recordWithClient(client, this.auditEvent(context, 'ocr.job.find', row,
        source.patientId, { documentId }));
      return { job: this.project(row) };
    });
  }

  async listExtractions(jobId: string, context: DataAccessContext) {
    return this.database.withTransaction(context, async (client) => {
      const job = await this.findJob(client, jobId);
      const source = await this.authorizeJob(job, context, 'read_records');
      const result = await client.query<ExtractionRow>(
        `select id::text as "id", extraction_version as "version", attempt_no as "attempt",
                provider, provider_model as "providerModel", raw_text as "rawText",
                structured_payload as "structuredPayload", confidence, provenance, created_at as "createdAt"
           from ocr.extractions where job_id = $1 order by extraction_version`,
        [jobId],
      );
      await this.audit.recordWithClient(client, this.auditEvent(context, 'ocr.extraction.list', job, source.patientId));
      // Each extraction is re-read through the contract: no stored key outside it, no raw model output. A source
      // the OCR worker deleted after 7 days (0112) is said so explicitly, from the document's status.
      const contentDeleted = SOURCE_DELETION_STATUSES.has(source.status);
      const items = [];
      for (const row of result.rows) {
        const view = projectExtraction(row, contentDeleted);
        // Learning (0173): an active rule's suggestion beside an item's field, "Possibly X? Check the paper".
        // Never for a deleted source or a sensitive reading, nor where the review would not be recorded; nothing on
        // failure.
        const suggestions = contentDeleted || view.paperReading.items.length === 0 ? new Map()
          : await this.learning.suggestionsFor(client, jobId, context.facilityId, row.structuredPayload);
        items.push(suggestions.size === 0 ? view : { ...view, paperReading: { ...view.paperReading,
          items: view.paperReading.items.map((item) => {
            const suggestion = suggestions.get(item.id);
            return suggestion ? { ...item, suggestion } : item;
          }) } });
      }
      return { items };
    });
  }

  async retry(jobId: string, input: RetryOcrJobDto, context: DataAccessContext) {
    return this.database.withTransaction(context, async (client) => {
      const current = await this.findJob(client, jobId, true);
      const source = await this.authorizeJob(current, context, 'write_records');
      const result = await client.query<OcrJobRow>(
        `update ocr.jobs set status = 'queued', queued_at = clock_timestamp(),
                next_attempt_at = clock_timestamp(), started_at = null,
                failed_at = null, last_error_code = null, last_error_summary = null,
                correlation_id = $4, row_version = row_version + 1
          where id = $1 and facility_id = $2 and status = 'failed'
            and row_version = $3 and attempt_count < max_attempts
          returning id::text, facility_id::text, document_id::text, patient_id::text,
                    status, provider, attempt_count, max_attempts, row_version::text, created_at`,
        [jobId, context.facilityId, input.expectedVersion, context.correlationId],
      );
      const row = result.rows[0];
      if (!row) throw new DomainProblem(412, 'OCR_VERSION_CONFLICT', 'OCR job is not retryable at the expected version');
      await this.audit.recordWithClient(client, this.auditEvent(context, 'ocr.job.retry', row, source.patientId,
        { reason: input.reason }));
      return this.project(row);
    });
  }

  async validate(jobId: string, input: ValidateOcrJobDto, idempotencyHeader: string | undefined, context: DataAccessContext) {
    const idempotencyKey = requireIdempotencyKey(idempotencyHeader);
    assertCandidateClassification(input);
    if (input.rejectionReasonCode !== undefined && input.disposition !== 'rejected') {
      throw new DomainProblem(400, 'OCR_REJECTION_REASON_NOT_ALLOWED',
        'A rejection reason code is sent only with a rejected review');
    }
    // The optional review signals (reviewConfirmed, missedItems, removedItems, rejectionReasonCode,
    // corrections[].fields/changeReason) join the digest when sent: they are stored in the review outcome, so the
    // same key with different signals is a different request (409). Absent, the digest is as before: the DTO
    // instance defines every declared field (ES2022 class fields), so keys left undefined are dropped here, and a
    // request from an existing client hashes exactly as it did before these fields existed.
    const digest = requestDigest('ocr.validation.create', { jobId,
      ...Object.fromEntries(Object.entries(input).filter(([, value]) => value !== undefined)) });
    let learningReview: LearningReview | undefined;
    const saved = await this.database.withTransaction(context, async (client) => {
      learningReview = undefined; // a retried attempt starts again
      // Every command of the job locks the job row first, so they queue in one
      // order. Validations and confirmations are insert-only (0013, 0016
      // triggers) and the runtime role cannot lock them, so their replay
      // lookups take no lock; a request that waited here is cancelled when the
      // one before it changed the job or inserted the row it would insert, and
      // the retry sees that row (Phase 4 Stage 9).
      const job = await this.findJob(client, jobId, true);
      const source = await this.authorizeJob(job, context, 'write_records');
      const replayResult = await client.query<ValidationRow>(
        `select validation.*, job.document_id::text, job.patient_id::text,
                job.status as job_status
           from ocr.validations validation join ocr.jobs job on job.id = validation.job_id
          where validation.facility_id = $1 and validation.validated_by = $2
            and validation.idempotency_key = $3`,
        [context.facilityId, context.actor.accountId, idempotencyKey],
      );
      const replay = replayResult.rows[0];
      if (replay) {
        if (replay.request_sha256 !== digest) throw new DomainProblem(409, 'IDEMPOTENCY_CONFLICT', 'Idempotency-Key was used for a different validation');
        return this.projectValidation(replay);
      }
      // Publication refuses an incomplete candidate as terminal and the job
      // cannot leave 'validated', so a validation it would refuse is refused
      // here, before anything is written. After the replay, which answers what
      // was stored.
      if (input.disposition === 'validated') {
        assertPublishableCandidate(input.targetDomain, input.acceptedFields, lagosToday());
        if (input.targetDomain === 'PHARMACY') {
          const { entries } = importedMedicationCandidates(input.acceptedFields);
          if (entries.length > 0) await this.assertMedicinesWereRead(client, jobId, input.extractionId, entries);
        }
      }
      if (job.status !== 'awaiting_validation' || Number(job.row_version) !== input.expectedVersion) {
        throw new DomainProblem(412, 'OCR_VERSION_CONFLICT', 'OCR job is not awaiting validation at the expected version');
      }
      const versionResult = await client.query<{ version: number }>(
        `select coalesce(max(validation_version), 0) + 1 as version from ocr.validations where job_id = $1`,
        [jobId],
      );
      const validationVersion = Number(versionResult.rows[0]?.version ?? 1);
      const { outcome: reviewOutcome, payload: reviewedPayload, provenance: reviewedProvenance } =
        await this.reviewOutcome(client, jobId, input);
      const validationResult = await client.query<{ id: string }>(
        `insert into ocr.validations (
           job_id, facility_id, extraction_id, validation_version, validated_payload,
           corrections, reason, validated_by, validated_by_membership_id,
           disposition, target_domain, candidate_type, accepted_fields,
           rejected_fields, provenance, idempotency_key, request_sha256
         ) values ($1,$2,$3,$4,$5::jsonb,$6::jsonb,$7,$8,$9,$10,$11,$12,
           $13::jsonb,$14::jsonb,$15::jsonb,$16,$17) returning id::text`,
        [jobId, context.facilityId, input.extractionId, validationVersion,
          JSON.stringify(input.validatedPayload), JSON.stringify(input.corrections),
          input.reason, context.actor.accountId, context.membershipId, input.disposition,
          input.targetDomain, input.candidateType, JSON.stringify(input.acceptedFields),
          JSON.stringify(input.rejectedFields), JSON.stringify({ source: 'human_review', extractionId: input.extractionId,
            reviewOutcome }),
          idempotencyKey, digest],
      );
      const validationId = validationResult.rows[0]?.id;
      if (!validationId) throw new DomainProblem(503, 'OCR_VALIDATION_NOT_CREATED', 'OCR validation could not be created');
      learningReview = { jobId, validationId, facilityId: context.facilityId, disposition: input.disposition,
        targetDomain: input.targetDomain, acceptedFields: input.acceptedFields, corrections: input.corrections,
        rejectedFields: input.rejectedFields, reason: input.reason,
        payload: reviewedPayload, provenance: reviewedProvenance, shownSuggestions: input.shownSuggestions };
      const updated = await client.query<OcrJobRow>(
        `update ocr.jobs set status = $5, completed_at = clock_timestamp(),
                correlation_id = $4, row_version = row_version + 1
          where id = $1 and facility_id = $2 and row_version = $3
          returning id::text, facility_id::text, document_id::text, patient_id::text,
                    status, provider, attempt_count, max_attempts, row_version::text, created_at`,
        [jobId, context.facilityId, input.expectedVersion, context.correlationId,
          input.disposition === 'validated' ? 'validated' : 'rejected'],
      );
      const row = updated.rows[0];
      if (!row) throw new DomainProblem(412, 'OCR_VERSION_CONFLICT', 'OCR job changed during validation');
      await this.audit.recordWithClient(client, this.auditEvent(context,
        input.disposition === 'validated' ? 'ocr.validation.accept' : 'ocr.validation.reject', row,
        source.patientId, { validationId, validationVersion, targetDomain: input.targetDomain, reviewOutcome }));
      return { ...this.project(row), validationId, validationVersion,
        disposition: input.disposition, targetDomain: input.targetDomain, candidateType: input.candidateType };
    }, { isolationLevel: 'SERIALIZABLE' });
    // Learning (0172/0173) and the saved corrections (0174) after the save committed, in their own READ COMMITTED
    // transaction, only where OCR_CORRECTION_CAPTURE allows it for this facility (off by default: no transaction at
    // all). Not awaited: the clinician's answer neither waits for it nor fails with it.
    const review = learningReview;
    if (review && this.learning.capturesAt(review.facilityId)) void this.learnAfterSave(review, context);
    return saved;
  }

  /** Never rejects: a failure is logged with a code and the job id, and the review stays saved. */
  private async learnAfterSave(review: LearningReview, context: DataAccessContext): Promise<void> {
    try {
      await this.database.withTransaction(context, (client) => this.learning.learnFromReview(client, review),
        { isolationLevel: 'READ COMMITTED' });
    } catch {
      this.logger.warn(JSON.stringify({ event: 'ocr.learning.review_failed', code: 'transaction_failed',
        jobId: review.jobId }));
    }
  }

  async listValidations(jobId: string, context: DataAccessContext) {
    return this.database.withTransaction(context, async (client) => {
      const job = await this.findJob(client, jobId);
      const source = await this.authorizeJob(job, context, 'read_records');
      const result = await client.query<ValidationRow>(
        `select validation.*, job.document_id::text, job.patient_id::text,
                job.status as job_status
           from ocr.validations validation join ocr.jobs job on job.id = validation.job_id
          where validation.job_id = $1 order by validation.validation_version`, [jobId]);
      await this.audit.recordWithClient(client, this.auditEvent(context, 'ocr.validation.list', job,
        source.patientId, { validationCount: result.rows.length }));
      return { items: result.rows.map((row) => this.projectValidation(row)) };
    });
  }

  async confirmPatient(jobId: string, input: ConfirmOcrPatientDto,
    idempotencyHeader: string | undefined, context: DataAccessContext) {
    const idempotencyKey = requireIdempotencyKey(idempotencyHeader);
    const digest = requestDigest('ocr.patient.confirm', { jobId, ...input });
    return this.database.withTransaction(context, async (client) => {
      const job = await this.findJob(client, jobId, true);
      const source = await this.authorizeJob(job, context, 'write_records');
      if (Number(job.row_version) !== input.expectedJobVersion) {
        throw new DomainProblem(412, 'OCR_VERSION_CONFLICT', 'OCR job changed before patient confirmation');
      }
      if (source.patientId !== input.patientId || (job.patient_id && job.patient_id !== input.patientId)) {
        throw new DomainProblem(409, 'OCR_PATIENT_MISMATCH', 'Confirmed patient does not match the canonical source document patient');
      }
      const decision = await this.identity.authorize(input.patientId, 'write_records', input.purpose, context);
      if (!decision.allowed || decision.breakGlass) {
        throw new DomainProblem(403, 'OCR_PATIENT_CONFIRMATION_DENIED', 'Patient confirmation is not authorized');
      }
      const replayResult = await client.query<ConfirmationRow>(
        `select id::text, job_id::text, patient_id::text, confirmation_version,
                method, created_at, request_sha256
           from ocr.patient_confirmations where facility_id = $1 and confirmed_by = $2
            and idempotency_key = $3`,
        [context.facilityId, context.actor.accountId, idempotencyKey]);
      const replay = replayResult.rows[0];
      if (replay) {
        if (replay.request_sha256 !== digest) throw new DomainProblem(409, 'IDEMPOTENCY_CONFLICT', 'Idempotency-Key was used for a different patient confirmation');
        return this.projectConfirmation(replay);
      }
      const version = await client.query<{ version: number }>(
        `select coalesce(max(confirmation_version),0)+1 as version from ocr.patient_confirmations where job_id=$1`, [jobId]);
      const inserted = await client.query<ConfirmationRow>(
        `insert into ocr.patient_confirmations (job_id,facility_id,patient_id,confirmation_version,
          method,reason,confirmed_by,confirmed_by_membership_id,idempotency_key,request_sha256)
         values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)
         returning id::text,job_id::text,patient_id::text,confirmation_version,method,created_at,request_sha256`,
        [jobId, context.facilityId, input.patientId, Number(version.rows[0]?.version ?? 1),
          input.method, input.reason, context.actor.accountId, context.membershipId, idempotencyKey, digest]);
      const confirmation = inserted.rows[0];
      if (!confirmation) throw new DomainProblem(503, 'OCR_CONFIRMATION_NOT_CREATED', 'Patient confirmation could not be created');
      await this.audit.recordWithClient(client, this.auditEvent(context, 'ocr.patient.confirm', job,
        source.patientId, { confirmationId: confirmation.id, method: input.method }));
      // The event is keyed by the job version, which a confirmation does not
      // change, so one job version takes one confirmation event.
      await this.appendOutbox(client, job, 'OcrPatientConfirmed', Number(job.row_version),
        { confirmationId: confirmation.id }).catch((error: unknown) => {
        if ((error as { code?: unknown; constraint?: unknown }).code === '23505'
          && (error as { constraint?: unknown }).constraint === 'outbox_events_aggregate_id_event_type_aggregate_version_key') {
          throw new DomainProblem(409, 'OCR_PATIENT_ALREADY_CONFIRMED',
            'This OCR job version already has a patient confirmation');
        }
        throw error;
      });
      return this.projectConfirmation(confirmation);
    }, { isolationLevel: 'SERIALIZABLE' });
  }

  async createPublication(validationId: string, input: CreateOcrPublicationDto,
    idempotencyHeader: string | undefined, context: DataAccessContext) {
    if (!this.publicationSwitch.enabled) {
      throw new DomainProblem(503, 'OCR_PUBLICATION_PAUSED', 'OCR publication is paused');
    }
    const idempotencyKey = requireIdempotencyKey(idempotencyHeader);
    const digest = requestDigest('ocr.publication.create', { validationId, ...input });
    const publication = await this.database.withTransaction(context, async (client) => {
      // The validation is insert-only; the job row lock, taken first in every
      // command of the job, serializes publication requests (Phase 4 Stage 9).
      const validation = await this.findValidation(client, validationId);
      const job = await this.findJob(client, validation.job_id, true);
      const authority = await this.authorizePublication(client, job, context, validation.target_domain);
      const source = authority.source;
      this.assertPublicationRequest(validation, input);
      const confirmation = await this.findConfirmation(client, input.patientConfirmationId, validation.job_id);
      // A replay only reads its publication; executePublication's conditional
      // update claims it. Locking the row here, while holding the job, waited
      // for a publish or failure transaction that holds the row and needs the
      // job for its outbox insert: a deadlock (Phase 4 Stage 9). The read can
      // be older than a failure that committed while this request waited for
      // the job, so the claim refuses a terminal failure again.
      const replayResult = await client.query<PublicationRow>(
        `select * from ocr.publications where facility_id=$1 and requested_by=$2 and idempotency_key=$3`,
        [context.facilityId, context.actor.accountId, idempotencyKey]);
      const replay = replayResult.rows[0];
      if (replay) {
        if (replay.request_sha256 !== digest) throw new DomainProblem(409, 'IDEMPOTENCY_CONFLICT', 'Idempotency-Key was used for a different publication');
        return replay;
      }
      const priorForValidation = await client.query<{ id: string }>(
        `select id::text from ocr.publications where validation_id=$1`, [validation.id]);
      if (priorForValidation.rows[0]) {
        throw new DomainProblem(409, 'OCR_ALREADY_PUBLISHED', 'This validation already has a publication command');
      }
      const inserted = await client.query<PublicationRow>(
        `insert into ocr.publications (job_id,validation_id,validation_version,
          patient_confirmation_id,facility_id,patient_id,target_domain,target_operation,
          idempotency_key,request_sha256,requested_by,requested_by_membership_id,correlation_id,
          publication_basis)
         values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14) returning *`,
        [validation.job_id, validation.id, validation.validation_version, confirmation.id,
          context.facilityId, confirmation.patient_id, validation.target_domain,
          input.targetOperation, idempotencyKey, digest, context.actor.accountId,
          context.membershipId, context.correlationId, authority.basis]);
      const created = inserted.rows[0];
      if (!created) throw new DomainProblem(503, 'OCR_PUBLICATION_NOT_CREATED', 'Publication command could not be created');
      await this.audit.recordWithClient(client, this.auditEvent(authority.context, 'ocr.publication.request', job,
        source.patientId, { publicationId: created.id, validationId, targetDomain: validation.target_domain,
          ...this.publicationActors(authority, context, confirmation.confirmed_by) }));
      await this.appendOutbox(client, job, 'OcrPublicationRequested', Number(created.row_version),
        { publicationId: created.id, validationId });
      return created;
    }, { isolationLevel: 'SERIALIZABLE' });
    if (publication.status === 'published') return this.projectPublication(publication);
    if (isTerminalFailure(publication)) throw this.terminalPublication();
    return this.executePublication(publication.id, context);
  }

  async listPublications(validationId: string, context: DataAccessContext) {
    return this.database.withTransaction(context, async (client) => {
      const validation = await this.findValidation(client, validationId);
      const job = await this.findJob(client, validation.job_id);
      const source = await this.authorizeJob(job, context, 'read_records');
      const result = await client.query<PublicationRow>(
        `select * from ocr.publications where validation_id=$1 order by requested_at`, [validationId]);
      await this.audit.recordWithClient(client, this.auditEvent(context, 'ocr.publication.list', job,
        source.patientId, { validationId, publicationCount: result.rows.length }));
      return { items: result.rows.map((row) => this.projectPublication(row)) };
    });
  }

  private async executePublication(publicationId: string, context: DataAccessContext) {
    const token = randomUUID();
    const claimed = await this.database.withTransaction(context, async (client) => {
      const result = await client.query<PublicationRow>(
        `update ocr.publications set status='processing', processing_token=$2,
          processing_expires_at=clock_timestamp()+interval '60 seconds',
          attempt_count=attempt_count+1, failure_code=null, failure_summary=null,
          row_version=row_version+1, correlation_id=$3
         where id=$1 and attempt_count < max_attempts and next_attempt_at <= clock_timestamp()
           and (status='pending' or (status='failed' and failure_code = any($4::text[]))
             or (status='processing' and processing_expires_at <= clock_timestamp()))
         returning *`, [publicationId, token, context.correlationId, RETRYABLE_PUBLICATION_FAILURES]);
      return result.rows[0];
    });
    if (!claimed) {
      const current = await this.database.withTransaction(context, async (client) => {
        const result = await client.query<PublicationRow>('select * from ocr.publications where id=$1', [publicationId]);
        return result.rows[0];
      });
      if (current?.status === 'published') return this.projectPublication(current);
      if (current && isTerminalFailure(current)) throw this.terminalPublication();
      throw new DomainProblem(409, 'OCR_PUBLICATION_IN_PROGRESS', 'Publication is already processing or is not retryable');
    }

    let actors: Record<string, unknown> = {};
    let auditContext = context;
    try {
      const evidence = await this.database.withTransaction(context, async (client) => {
        const validation = await this.findValidation(client, claimed.validation_id);
        const job = await this.findJob(client, claimed.job_id);
        // The route is the one the request was authorized on (0113): a Lab
        // reading requested under the grant never becomes Lab evidence on a
        // retry by a publisher who has since gained direct care, nor the reverse.
        const authority = await this.authorizePublication(client, job, context, claimed.target_domain,
          claimed.publication_basis ?? 'direct_care');
        const confirmation = await client.query<{ confirmed_by: string }>(
          `select confirmed_by::text from ocr.patient_confirmations where id=$1 and job_id=$2`,
          [claimed.patient_confirmation_id, claimed.job_id]);
        actors = this.publicationActors(authority, context, confirmation.rows[0]?.confirmed_by);
        auditContext = authority.context;
        return { validation, job, patientId: authority.source.patientId, authority,
          confirmedBy: confirmation.rows[0]?.confirmed_by };
      });
      let resourceType: string;
      let resourceId: string;
      let auditDetails: Record<string, unknown> = {};
      const draftOfAnotherKind = evidence.authority.basis === 'records_processing_grant'
        && claimed.target_domain !== 'EHR';
      if (draftOfAnotherKind
        || (claimed.target_domain === 'EHR' && claimed.target_operation === 'create_imported_clinical_note')) {
        // A Lab, Pharmacy or document-only reading under the dedicated grant is
        // a draft note too, labelled by kind (EHR shows "From a paper record
        // (Migrate): Lab results"); structured Lab and Pharmacy records need
        // direct care.
        const candidate: { encounterId?: string; noteType: string; title: string; content: string } = draftOfAnotherKind
          ? paperRecordDraftNote(claimed.target_domain as OcrTargetDomain, evidence.validation.accepted_fields,
            lagosToday(new Date(evidence.validation.created_at)))
          : clinicalNoteCandidate(evidence.validation.accepted_fields);
        const { encounterId, ...note } = candidate;
        // Under the dedicated grant the reading becomes a draft in the
        // patient's "Imported paper records" encounter: no visit is sent, and
        // EHR checks the same grant again. Under direct care a reading that
        // names no visit goes there too; one that names a visit goes to it.
        const visit = evidence.authority.basis === 'direct_care' && encounterId ? { encounterId } : {};
        const created = await this.ehrApi.createOcrClinicalNote(claimed.patient_id, {
          ...note, ...visit, publicationId: claimed.id, documentId: evidence.validation.document_id,
          ocrJobId: evidence.validation.job_id, extractionId: evidence.validation.extraction_id,
          validationId: evidence.validation.id, validationVersion: evidence.validation.validation_version,
          reviewedBy: evidence.validation.validated_by,
          ...(evidence.confirmedBy ? { confirmedBy: evidence.confirmedBy } : {}),
        }, evidence.authority.context, `ocr-publication:${claimed.id}`);
        resourceType = 'clinical-note'; resourceId = created.id;
      } else if (claimed.target_domain === 'LAB'
        && claimed.target_operation === 'create_imported_lab_evidence') {
        // "Today" for the paper-date rule is the day the review was stored, so
        // every attempt sends the same dates and Lab's replay digest matches.
        const candidate = importedLabCandidate(evidence.validation.accepted_fields,
          lagosToday(new Date(evidence.validation.created_at)));
        const created = await this.labApi.createOcrImport(context, {
          ...candidate, patientId: claimed.patient_id, sourceDocumentId: evidence.validation.document_id,
          ocrJobId: evidence.validation.job_id, extractionId: evidence.validation.extraction_id,
          validationId: evidence.validation.id, validationVersion: evidence.validation.validation_version,
          publicationId: claimed.id, reviewedBy: evidence.validation.validated_by,
        }, `ocr-publication:${claimed.id}`);
        resourceType = 'lab-imported-evidence'; resourceId = created.id;
      } else if (claimed.target_domain === 'PHARMACY'
        && claimed.target_operation === 'create_imported_medication_evidence') {
        const { items } = importedMedicationCandidates(evidence.validation.accepted_fields);
        const provenance = { patientId: claimed.patient_id,
          sourceDocumentId: evidence.validation.document_id,
          ocrJobId: evidence.validation.job_id,
          extractionId: evidence.validation.extraction_id,
          validationId: evidence.validation.id,
          validationVersion: evidence.validation.validation_version,
          publicationId: claimed.id,
          reviewedBy: evidence.validation.validated_by };
        resourceType = 'pharmacy-imported-medication-evidence';
        if (items.length === 1) {
          // One medicine, in either shape, takes the single route exactly as before.
          const created = await this.pharmacyApi.createOcrImport(context, {
            ...items[0], ...provenance,
          }, `ocr-publication:${claimed.id}`);
          resourceId = created.id;
        } else {
          // Several medicines: one call, and Pharmacy stores every one as its own
          // record in one transaction, or none.
          const created = await this.pharmacyApi.createOcrImportBatch(context, {
            ...provenance, medications: items,
          }, `ocr-publication:${claimed.id}`);
          resourceId = created.id;
          auditDetails = { targetResourceIds: created.items.map((item) => item.id),
            medicationCount: created.count };
        }
      } else if (claimed.target_domain === 'DOCUMENT_ONLY'
        && claimed.target_operation === 'retain_validated_document') {
        resourceType = 'document'; resourceId = evidence.validation.document_id;
      } else {
        throw new DomainProblem(409, 'OCR_TARGET_UNAVAILABLE', 'The owning domain does not support this publication operation');
      }
      return await this.database.withTransaction(context, async (client) => {
        await this.lockJobKey(client, claimed.job_id);
        const result = await client.query<PublicationRow>(
          `update ocr.publications set status='published', completed_at=clock_timestamp(),
            failed_at=null, processing_token=null, processing_expires_at=null,
            target_resource_type=$3,target_resource_id=$4,row_version=row_version+1
           where id=$1 and status='processing' and processing_token=$2 returning *`,
          [claimed.id, token, resourceType, resourceId]);
        const published = result.rows[0];
        if (!published) throw new DomainProblem(409, 'OCR_PUBLICATION_CLAIM_LOST', 'Publication ownership expired before completion');
        await this.audit.recordWithClient(client, this.auditEvent(auditContext, 'ocr.publication.succeed', evidence.job,
          evidence.patientId,
          { publicationId: published.id, targetResourceType: resourceType, targetResourceId: resourceId,
            ...auditDetails, ...actors }));
        await this.appendOutbox(client, evidence.job, 'OcrPublicationSucceeded', Number(published.row_version),
          { publicationId: published.id, targetResourceType: resourceType, targetResourceId: resourceId });
        return this.projectPublication(published);
      });
    } catch (error) {
      const terminal = error instanceof DomainProblem && error.getStatus() >= 400 && error.getStatus() < 500
        && error.code !== 'REQUEST_IN_PROGRESS';
      const ownerCode = (error instanceof DomainProblem ? error.code : 'OWNING_SERVICE_UNAVAILABLE')
        .replace(/[^A-Z0-9_]/g, '_').slice(0, 80);
      // A later request and the claim retry only RETRYABLE_PUBLICATION_FAILURES,
      // and the integrations turn every outage or timeout into their own 503
      // code, so a failure that is not terminal is stored as a retryable code.
      // The owning domain's code stays in the summary and the audit event.
      const code = terminal || ownerCode === 'REQUEST_IN_PROGRESS' ? ownerCode : 'OWNING_SERVICE_UNAVAILABLE';
      const summary = terminal ? 'Publication was rejected by the owning domain'
        : `Owning clinical service is temporarily unavailable (${ownerCode})`;
      await this.database.withTransaction(context, async (client) => {
        await this.lockJobKey(client, claimed.job_id);
        const result = await client.query<PublicationRow>(
          `update ocr.publications set status='failed', failed_at=clock_timestamp(),
            processing_token=null,processing_expires_at=null,failure_code=$3,failure_summary=$4,
            next_attempt_at=case when $5 and attempt_count < max_attempts
              then clock_timestamp()+interval '15 seconds' else clock_timestamp() end,
            row_version=row_version+1 where id=$1 and processing_token=$2 returning *`,
          [claimed.id, token, code, summary, !terminal]);
        const failed = result.rows[0];
        if (failed) {
          // The claim takes the publication again only while attempt_count <
          // max_attempts (the count this attempt's claim raised), so after the
          // last permitted attempt no further attempt follows, whatever the code.
          const retryable = !terminal && failed.attempt_count < failed.max_attempts;
          const job = await this.findJob(client, failed.job_id);
          await this.audit.recordWithClient(client, this.auditEvent(auditContext, 'ocr.publication.fail', job,
            failed.patient_id,
            { publicationId: failed.id, failureCode: failed.failure_code, ownerFailureCode: ownerCode,
              retryable, ...actors }));
          await this.appendOutbox(client, job, 'OcrPublicationFailed', Number(failed.row_version),
            { publicationId: failed.id, failureCode: failed.failure_code, retryable });
        }
      });
      throw error;
    }
  }

  /**
   * Takes the key share on a publication's job that the outbox insert's foreign
   * key takes anyway, but before the publication row. createPublication holds
   * the job while it reaches that row (its replay read, or the unique index of
   * its insert), so a publish or failure transaction that held the row first
   * and then waited for the job deadlocked with it (Phase 4 Stage 9).
   */
  /**
   * The review outcome (quality/review-outcome.ts): counts and codes comparing the reviewed extraction's reading
   * with what the reviewer kept. Telemetry only: it never stops the review being saved. The extraction is read
   * inside a savepoint, so a failed read leaves the transaction usable; any failure stores
   * { schema, error: 'summary_failed' } and the save goes on.
   */
  private async reviewOutcome(client: PoolClient, jobId: string, input: ValidateOcrJobDto):
    Promise<{ outcome: ReviewOutcome | ReviewOutcomeFailure; payload: unknown; provenance?: unknown }> {
    let extraction: { structured_payload?: unknown; provenance?: unknown } | undefined;
    try {
      await client.query('savepoint ocr_review_outcome');
      try {
        const result = await client.query<{ structured_payload: unknown; provenance: unknown }>(
          `select structured_payload, provenance from ocr.extractions where id = $1 and job_id = $2`,
          [input.extractionId, jobId]);
        extraction = result?.rows?.[0];
        await client.query('release savepoint ocr_review_outcome');
      } catch (error) {
        await client.query('rollback to savepoint ocr_review_outcome');
        throw error;
      }
    } catch {
      this.logger.warn(JSON.stringify({ event: 'ocr.review_outcome.failed', code: 'extraction_read_failed', jobId }));
      return { outcome: { schema: REVIEW_OUTCOME_SCHEMA, error: 'summary_failed' }, payload: undefined };
    }
    const outcome = safeReviewOutcome({ disposition: input.disposition, targetDomain: input.targetDomain,
      acceptedFields: input.acceptedFields, corrections: input.corrections, reviewConfirmed: input.reviewConfirmed,
      missedItems: input.missedItems, removedItems: input.removedItems, rejectionReasonCode: input.rejectionReasonCode,
      structuredPayload: extraction?.structured_payload, extractionProvenance: extraction?.provenance });
    if ('error' in outcome) {
      this.logger.warn(JSON.stringify({ event: 'ocr.review_outcome.failed', code: outcome.error, jobId }));
    }
    return { outcome, payload: extraction?.structured_payload, provenance: extraction?.provenance };
  }

  private async lockJobKey(client: PoolClient, jobId: string) {
    await client.query('select id from ocr.jobs where id = $1 for key share', [jobId]);
  }

  private terminalPublication() {
    return new DomainProblem(409, 'OCR_PUBLICATION_TERMINAL', 'Publication failed terminally and requires corrected validation evidence');
  }

  /**
   * Every listed medicine must be on this paper. An entry taken from a reading
   * item (itemId) must be a medicine the reading found on that page. An entry
   * the reviewer typed from the page (no itemId: AI reading off, declined,
   * failed or missed it) must name a page of this extraction. Either way no
   * medicine is added from a page that is not there.
   */
  private async assertMedicinesWereRead(client: PoolClient, jobId: string, extractionId: string,
    entries: readonly ImportedMedicationEntry[]) {
    const result = await client.query<{ structured_payload: unknown }>(
      `select structured_payload from ocr.extractions where id = $1 and job_id = $2`, [extractionId, jobId]);
    const payload = result.rows[0]?.structured_payload as { contract?: unknown; items?: unknown; pages?: unknown }
      | undefined;
    const read = new Map<string, number>();
    if (payload?.contract === PAPER_READING_CONTRACT && Array.isArray(payload.items)) {
      for (const item of payload.items as { id?: unknown; kind?: unknown; page?: unknown }[]) {
        if (item?.kind === 'medicine' && typeof item.id === 'string' && typeof item.page === 'number') {
          read.set(item.id, item.page);
        }
      }
    }
    // Both contracts ('hid-paper-reading-v2' and the older 'hid-textract-v1') list pages as { page }.
    const pages = new Set<number>();
    if (payload && Array.isArray(payload.pages)) {
      for (const page of payload.pages as { page?: unknown }[]) {
        if (typeof page?.page === 'number') pages.add(page.page);
      }
    }
    entries.forEach((entry, index) => {
      if (entry.itemId === undefined) {
        if (!pages.has(entry.page)) {
          throw new DomainProblem(400, 'OCR_MEDICATION_PAGE_NOT_FOUND',
            `Medicine ${index + 1} names page ${entry.page}, which is not a page of this paper`);
        }
      } else if (read.get(entry.itemId) !== entry.page) {
        throw new DomainProblem(400, 'OCR_MEDICATION_NOT_READ',
          `Medicine ${index + 1} is not a medicine read from page ${entry.page} of this paper`);
      }
    });
  }

  private async findValidation(client: PoolClient, validationId: string): Promise<ValidationRow> {
    const result = await client.query<ValidationRow>(
      `select validation.*, job.document_id::text, job.patient_id::text,
              job.status as job_status
         from ocr.validations validation join ocr.jobs job on job.id=validation.job_id
        where validation.id=$1`, [validationId]);
    const row = result.rows[0];
    if (!row) throw new DomainProblem(404, 'OCR_VALIDATION_NOT_FOUND', 'OCR validation was not found');
    return row;
  }

  private async findConfirmation(client: PoolClient, confirmationId: string, jobId: string): Promise<ConfirmationRow> {
    const result = await client.query<ConfirmationRow>(
      `select id::text,job_id::text,patient_id::text,confirmation_version,method,created_at,request_sha256,
              confirmed_by::text
         from ocr.patient_confirmations where id=$1 and job_id=$2
          and confirmation_version=(select max(latest.confirmation_version)
            from ocr.patient_confirmations latest where latest.job_id=$2)`, [confirmationId, jobId]);
    const row = result.rows[0];
    if (!row) throw new DomainProblem(409, 'OCR_PATIENT_UNCONFIRMED', 'A current patient confirmation is required');
    return row;
  }

  private assertPublicationRequest(validation: ValidationRow, input: CreateOcrPublicationDto): void {
    if (validation.disposition !== 'validated' || validation.job_status !== 'validated') {
      throw new DomainProblem(409, 'OCR_VALIDATION_NOT_PUBLISHABLE', 'Rejected or stale OCR validation cannot be published');
    }
    if (validation.validation_version !== input.validationVersion) {
      throw new DomainProblem(412, 'OCR_VALIDATION_VERSION_CONFLICT', 'Publication must bind to the explicit validation version');
    }
    const expected = expectedPublicationOperation(validation.target_domain);
    if (!expected || expected !== input.targetOperation) {
      throw new DomainProblem(409, 'OCR_TARGET_UNAVAILABLE', 'The owning domain does not support this publication operation');
    }
  }

  private projectValidation(row: ValidationRow) {
    return { id: row.id, jobId: row.job_id, extractionId: row.extraction_id,
      version: row.validation_version, disposition: row.disposition,
      targetDomain: row.target_domain, candidateType: row.candidate_type,
      acceptedFields: row.accepted_fields, rejectedFields: row.rejected_fields,
      corrections: row.corrections, reason: row.reason, reviewedAt: row.created_at };
  }

  private projectConfirmation(row: ConfirmationRow) {
    return { id: row.id, jobId: row.job_id, patientId: row.patient_id,
      version: row.confirmation_version, method: row.method, confirmedAt: row.created_at };
  }

  private projectPublication(row: PublicationRow) {
    return { id: row.id, validationId: row.validation_id, validationVersion: row.validation_version,
      patientConfirmationId: row.patient_confirmation_id, patientId: row.patient_id,
      targetDomain: row.target_domain, targetOperation: row.target_operation, status: row.status,
      attemptCount: row.attempt_count, maxAttempts: row.max_attempts,
      targetResourceType: row.target_resource_type, targetResourceId: row.target_resource_id,
      failureCode: row.failure_code, failureSummary: row.failure_summary,
      version: Number(row.row_version), requestedAt: row.requested_at, completedAt: row.completed_at };
  }

  private async appendOutbox(client: PoolClient, job: OcrJobRow, eventType: string,
    aggregateVersion: number, payload: Readonly<Record<string, unknown>>): Promise<void> {
    await client.query(
      `insert into ocr.outbox_events (event_type,aggregate_id,aggregate_version,
        facility_id,correlation_id,payload) values ($1,$2,$3,$4,platform.current_correlation_id(),$5::jsonb)`,
      [eventType, job.id, aggregateVersion, job.facility_id,
        JSON.stringify({ jobId: job.id, ...payload })],
    );
  }

  private async findJob(client: PoolClient, jobId: string, lock = false): Promise<OcrJobRow> {
    const result = await client.query<OcrJobRow>(
      `${JOB_SELECT} where id = $1${lock ? ' for update' : ''}`,
      [jobId],
    );
    const row = result.rows[0];
    if (!row) throw new DomainProblem(404, 'OCR_JOB_NOT_FOUND', 'OCR job was not found');
    return row;
  }

  private project(row: OcrJobRow) {
    return {
      id: row.id,
      facilityId: row.facility_id,
      documentId: row.document_id,
      patientId: row.patient_id,
      status: row.status,
      provider: row.provider,
      attemptCount: row.attempt_count,
      maxAttempts: row.max_attempts,
      version: Number(row.row_version),
      createdAt: row.created_at,
      patientConfirmation: row.confirmation_id ? {
        id: row.confirmation_id, patientId: row.confirmed_patient_id,
        version: row.confirmation_version, method: row.confirmation_method,
        confirmedAt: row.confirmed_at,
      } : null,
    };
  }

  private async authorizeJob(
    row: OcrJobRow,
    context: DataAccessContext,
    action: 'read_records' | 'write_records',
  ) {
    const source = await this.ehrApi.getOcrDocumentSource(row.document_id, context)
      .catch((error: unknown) => {
        if (error instanceof DomainProblem && error.getStatus() === 404) {
          throw new DomainProblem(404, 'OCR_JOB_NOT_FOUND', 'OCR job was not found');
        }
        throw error;
      });
    const authorization = await this.identity.authorize(
      source.patientId, action, context.purposeOfUse, context,
    );
    if (!authorization.allowed || (action === 'write_records' && authorization.breakGlass)) {
      throw new DomainProblem(404, 'OCR_JOB_NOT_FOUND', 'OCR job was not found');
    }
    // Nothing is left to review, confirm, retry or publish once the source and its reading were deleted after
    // 7 days (migration 0112); reads still answer, with the content marked deleted.
    if (action === 'write_records' && SOURCE_DELETION_STATUSES.has(source.status)) throw sourceDeleted();
    return source;
  }

  /**
   * Publishing needs the publisher's own direct-care write_records grant on
   * the patient (the request's purpose, always direct-care), for every
   * target, or (0113, owner decision of 2026-11-11) the patient's dedicated
   * records-processing grant, which publishes any reading as a draft note. In order:
   * - the source is read under the request's purpose; when Identity allows a
   *   write there without break-glass: direct_care, as before; with
   *   break-glass only: 404, as before;
   * - otherwise identity.records_processing_write_grant is asked about the
   *   job's patient (the source's, or the confirmed one when the source is
   *   hidden under direct care), in this transaction, for the session's own
   *   subject, membership and facility; with a grant, the source is read again
   *   under healthcare-operations and must be that patient's: then
   *   records_processing_grant, for every target: a clinical-note reading as
   *   it is, a Lab, Pharmacy or document-only reading as a draft note
   *   labelled by kind (paperRecordDraftNote), never a structured Lab or
   *   Pharmacy record;
   * - at an execution attempt `required` is the basis stored with the
   *   request (ocr.publications.publication_basis): only that basis counts,
   *   so every attempt takes the same route;
   * - otherwise 403 OCR_PUBLISH_NEEDS_DIRECT_CARE to a caller who can read
   *   the job, and 404 OCR_JOB_NOT_FOUND to one who cannot, as #221.
   * Shares, Access PINs and approvals (the cover) never reach the draft path:
   * the SQL check names only the dedicated grant.
   */
  private async authorizePublication(client: PoolClient, row: OcrJobRow, context: DataAccessContext,
    targetDomain: string, required?: PublicationBasis): Promise<PublicationAuthority> {
    const readSource = async (call: DataAccessContext) => {
      try {
        return await this.ehrApi.getOcrDocumentSource(row.document_id, call);
      } catch (error) {
        if (error instanceof DomainProblem && (error.getStatus() === 404 || error.getStatus() === 403)) return undefined;
        throw error;
      }
    };
    const source = await readSource(context);
    if (source) {
      const authorization = await this.identity.authorize(source.patientId, 'write_records', context.purposeOfUse, context);
      if (authorization.allowed && authorization.breakGlass) {
        throw new DomainProblem(404, 'OCR_JOB_NOT_FOUND', 'OCR job was not found');
      }
      if (authorization.allowed && required !== 'records_processing_grant') {
        // Nothing is published once the source and its reading were deleted after 7 days (migration 0112).
        if (SOURCE_DELETION_STATUSES.has(source.status)) throw sourceDeleted();
        return { source, basis: 'direct_care', context };
      }
    }
    const patientId = source?.patientId ?? row.confirmed_patient_id ?? row.patient_id ?? undefined;
    if (patientId && required !== 'direct_care') {
      const grant = await client.query<{ id: string | null }>(
        `select identity.records_processing_write_grant($1, $2, $3, $4)::text as id`,
        [patientId, context.actor.subject, context.membershipId, context.facilityId]);
      const grantId = grant.rows[0]?.id ?? undefined;
      if (grantId) {
        const recordsProcessing: DataAccessContext = { ...context, purposeOfUse: 'healthcare-operations' };
        const draftSource = await readSource(recordsProcessing);
        if (draftSource && draftSource.patientId === patientId && targetDomain !== 'UNCLASSIFIED') {
          if (SOURCE_DELETION_STATUSES.has(draftSource.status)) throw sourceDeleted();
          return { source: draftSource, basis: 'records_processing_grant', grantId, context: recordsProcessing };
        }
      }
    }
    if (!source) throw new DomainProblem(404, 'OCR_JOB_NOT_FOUND', 'OCR job was not found');
    throw new DomainProblem(403, 'OCR_PUBLISH_NEEDS_DIRECT_CARE', OCR_PUBLISH_NEEDS_DIRECT_CARE_MESSAGE);
  }

  /** Ids only: the basis, the dedicated grant, and who confirmed the patient and who publishes. */
  private publicationActors(authority: PublicationAuthority, context: DataAccessContext, confirmedBy?: string) {
    return { basis: authority.basis, ...(authority.grantId ? { grantId: authority.grantId } : {}),
      ...(confirmedBy ? { confirmedBy } : {}), publishedBy: context.actor.accountId };
  }

  // Every OCR job event names the canonical patient of the source document:
  // authorizeJob's source.patientId, or a publication's confirmed patient.
  // ocr.jobs.patient_id stays null when a job was created without one.
  private auditEvent(
    context: DataAccessContext,
    action: string,
    row: OcrJobRow,
    patientId: string,
    details?: Readonly<Record<string, unknown>>,
  ) {
    return {
      correlationId: context.correlationId,
      actorType: 'staff' as const,
      actorSubject: context.actor.subject,
      actorAccountId: context.actor.accountId,
      actorMembershipId: context.membershipId,
      organizationId: context.actor.facility?.organizationId,
      facilityId: context.facilityId,
      patientId,
      action,
      resourceType: 'ocr-job',
      resourceId: row.id,
      outcome: 'success' as const,
      purposeOfUse: context.purposeOfUse,
      details,
      sourceSystem: 'ocr-api',
    };
  }
}

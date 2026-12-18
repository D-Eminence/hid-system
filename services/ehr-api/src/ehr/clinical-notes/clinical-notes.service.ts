import { Injectable } from '@nestjs/common';
import type { PoolClient, QueryResultRow } from 'pg';
import { DomainProblem } from '../../common/problem';
import type { DataAccessContext } from '../../common/request-context';
import { decodeTimelineCursor, requestDigest, timelineCursorSql, timelinePage } from '../shared/clinical-context';
import {
  CreateClinicalNoteDto,
  CreateClinicalNoteRevisionDto,
  NoteStatus,
  TimelineQueryDto,
  UpdateClinicalNoteDto,
} from '../shared/clinical.dto';
import { ClinicalRepository, type OperationResult } from '../shared/clinical.repository';
import { chartRecordIds, chartRecordSql, mergedReadDetails } from '../shared/patient-record-ids';
import { hasTypedReason, neverReachedBefore, resolveChangeReason } from '../shared/change-reason';
import { requireVisitOpenForWork } from '../shared/visit-guard';

export interface ClinicalNoteRow extends QueryResultRow {
  id: string;
  encounterId: string;
  patientId: string;
  facilityId: string;
  createdBy: string;
  createdByMembershipId: string;
  noteType: string;
  title: string;
  status: 'draft' | 'signed' | 'amended' | 'entered_in_error';
  currentRevisionNo: number;
  signedAt: Date | null;
  signedBy: string | null;
  rowVersion: string;
  createdAt: Date;
  updatedAt: Date;
}

export interface ClinicalNoteRevisionRow extends QueryResultRow {
  id: string;
  clinicalNoteId: string;
  patientId: string;
  facilityId: string;
  revisionNo: number;
  content: string;
  changeReason: string;
  supersedesRevisionNo: number | null;
  createdBy: string;
  createdByMembershipId: string;
  contentSha256: string;
  createdAt: Date;
}

export interface OcrClinicalNoteImport {
  /** The visit a direct-care publisher chose; absent: the "Imported paper records" encounter (0113). */
  encounterId?: string;
  noteType: string;
  title: string;
  content: string;
  publicationId: string;
  documentId: string;
  ocrJobId: string;
  extractionId: string;
  validationId: string;
  validationVersion: number;
  reviewedBy: string;
  /** The account that confirmed the patient of the OCR job (audit only). */
  confirmedBy?: string;
}

/** The note type and title prefix of a reading published as a draft into the imported encounter (0113). */
export const PAPER_RECORD_NOTE_TYPE = 'From a paper record (Migrate)';
const PAPER_RECORD_TITLE_PREFIX = 'From a paper record (Migrate): ';

/**
 * Who may publish an OCR reading, and how (0113, owner decision of
 * 2026-11-11): under direct care with a chosen visit, as before; under direct
 * care with no visit, or under records processing (healthcare-operations)
 * with the patient's dedicated records-processing grant, as a draft in the
 * patient's one "Imported paper records" encounter at the facility. A
 * records-processing caller never names a visit, and nobody else publishes
 * under records processing: the cover (approval, Access PIN, share) does not
 * count, only identity.records_processing_write_grant.
 */
export type OcrImportBasis = 'direct_care' | 'records_processing_grant';

const NOTE_COLUMNS = `
  id, encounter_id as "encounterId", patient_id as "patientId", facility_id as "facilityId",
  created_by as "createdBy", created_by_membership_id as "createdByMembershipId",
  note_type as "noteType", title, status, current_revision_no as "currentRevisionNo",
  signed_at as "signedAt", signed_by as "signedBy", row_version as "rowVersion",
  created_at as "createdAt", updated_at as "updatedAt"`;

const REVISION_COLUMNS = `
  id, clinical_note_id as "clinicalNoteId", patient_id as "patientId", facility_id as "facilityId",
  revision_no as "revisionNo", content, change_reason as "changeReason",
  supersedes_revision_no as "supersedesRevisionNo", created_by as "createdBy",
  created_by_membership_id as "createdByMembershipId", content_sha256 as "contentSha256",
  created_at as "createdAt"`;

/**
 * One visit's notes, newest first ($1 visit, $2 the chart patient, $3
 * facility, $4/$5 the cursor, $6 limit). ID-8b: the visit may be one of a
 * record linked to the chart by a merge (each row's patientId says whose).
 */
export const NOTE_LIST_SQL = `select ${NOTE_COLUMNS}, ${timelineCursorSql('created_at')} as "cursorAt" from ehr.clinical_notes
           where encounter_id = $1 and patient_id = any(${chartRecordIds(2)}) and facility_id = $3
             and ($4::timestamptz is null or (created_at, id) < ($4::timestamptz, $5::uuid))
           order by created_at desc, id desc limit $6`;

/** One note as the read route finds it ($1 id, $2 visit, $3 the chart patient, $4 facility): ID-8b, linked too. */
export const NOTE_READ_SQL = `select ${NOTE_COLUMNS} from ehr.clinical_notes
       where id = $1 and encounter_id = $2 and patient_id = any(${chartRecordIds(3)}) and facility_id = $4`;

/**
 * A note's revisions, newest first ($1 the note, $2 the chart patient, $3
 * facility). ID-8b: the note may be one of a record linked to the chart by a
 * merge; its revisions are its own.
 */
export const NOTE_REVISIONS_SQL = `select ${REVISION_COLUMNS} from ehr.clinical_note_revisions
           where clinical_note_id = $1 and patient_id = any(${chartRecordIds(2)}) and facility_id = $3
           order by revision_no desc`;

@Injectable()
export class ClinicalNotesService {
  constructor(private readonly repository: ClinicalRepository) {}

  list(
    context: DataAccessContext,
    patientId: string,
    encounterId: string,
    query: TimelineQueryDto,
  ) {
    const scope = { list: 'ehr.clinical-notes', patientId, encounterId };
    const cursor = decodeTimelineCursor(query.cursor, scope);
    return this.repository.run(
      context,
      patientId,
      'read_records',
      { action: 'ehr.note.list', resourceType: 'clinical-note', resourceId: encounterId },
      async (client) => {
        // ID-8b: the visit may be one of a record linked to the chart by a merge; its notes are its own.
        const result = await client.query<ClinicalNoteRow & { cursorAt: string }>(
          chartRecordSql(client, NOTE_LIST_SQL),
          [encounterId, patientId, context.facilityId, cursor?.sortAt ?? null, cursor?.id ?? null, query.limit + 1],
        );
        const page = timelinePage(result.rows, query.limit, scope);
        return { value: page, details: { resultCount: page.items.length, ...mergedReadDetails(page.items, patientId) } };
      },
      (client) => this.repository.encounterExistsForRead(client, encounterId, patientId, context.facilityId),
    );
  }

  get(context: DataAccessContext, patientId: string, encounterId: string, noteId: string): Promise<ClinicalNoteRow> {
    return this.repository.run(
      context,
      patientId,
      'read_records',
      { action: 'ehr.note.read', resourceType: 'clinical-note', resourceId: noteId },
      async (client) => {
        // ID-8b: the note may be one of a record linked to the chart by a merge.
        const row = this.singleNote((await client.query<ClinicalNoteRow>(chartRecordSql(client, NOTE_READ_SQL),
          [noteId, encounterId, patientId, context.facilityId])).rows[0]);
        return { value: row, details: mergedReadDetails([row], patientId) };
      },
      (client) => this.repository.existsForRead(client, 'clinical_notes', noteId, patientId, context.facilityId,
        encounterId),
    );
  }

  listRevisions(
    context: DataAccessContext,
    patientId: string,
    encounterId: string,
    noteId: string,
  ): Promise<readonly ClinicalNoteRevisionRow[]> {
    return this.repository.run(
      context,
      patientId,
      'read_records',
      { action: 'ehr.note-revision.list', resourceType: 'clinical-note', resourceId: noteId },
      async (client) => {
        const result = await client.query<ClinicalNoteRevisionRow>(chartRecordSql(client, NOTE_REVISIONS_SQL),
          [noteId, patientId, context.facilityId]);
        return { value: result.rows, resourceId: noteId,
          details: { resultCount: result.rows.length, ...mergedReadDetails(result.rows, patientId) } };
      },
      (client) => this.repository.existsForRead(client, 'clinical_notes', noteId, patientId, context.facilityId,
        encounterId),
    );
  }

  create(
    context: DataAccessContext,
    patientId: string,
    encounterId: string,
    input: CreateClinicalNoteDto,
    idempotencyKey: string,
  ): Promise<ClinicalNoteRow> {
    return this.repository.run(
      context,
      patientId,
      'write_records',
      { action: 'ehr.note.create', resourceType: 'clinical-note' },
      (client) => this.createInTransaction(client, context, patientId, encounterId, input, idempotencyKey),
      (client) => this.repository.encounterExists(client, encounterId, patientId, context.facilityId),
    );
  }

  /**
   * The note create inside a transaction the caller already holds (the
   * route's own, or EHR-C5's one-call consultation): the Idempotency-Key row,
   * the visit check, the note and its first revision. The caller writes the
   * `ehr.note.create` audit row.
   */
  createInTransaction(
    client: PoolClient,
    context: DataAccessContext,
    patientId: string,
    encounterId: string,
    input: CreateClinicalNoteDto,
    idempotencyKey: string,
    operation = 'clinical-note.create',
  ): Promise<OperationResult<ClinicalNoteRow>> {
    const digest = requestDigest(operation, { patientId, encounterId, input });
    return this.repository.executeCreate(
      client,
      context,
      patientId,
      idempotencyKey,
      operation,
      digest,
      'clinical-note',
      async () => {
        // EHR-C8a: nothing new on a visit entered in error (409 VISIT_ENTERED_IN_ERROR).
        await requireVisitOpenForWork(client, patientId, context.facilityId, encounterId);
        const signed = input.status === NoteStatus.Signed;
        // $4 (the author) is used twice. Without the casts PostgreSQL types the
        // CASE branch `$4 else null` as text before it types the created_by
        // value as uuid, and refuses the whole statement with 42P08
        // ("inconsistent types deduced for parameter $4"). That refusal made
        // every staff visit-note save fail with a 500 (production, 5 Nov 2026).
        const result = await client.query<ClinicalNoteRow>(
          `insert into ehr.clinical_notes (
             encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
             note_type, title, status, signed_at, signed_by
           ) values ($1, $2, $3, $4::uuid, $5, $6, $7, $8,
             case when $9::boolean then clock_timestamp() else null end,
             case when $9::boolean then $4::uuid else null end)
           returning ${NOTE_COLUMNS}`,
          [
            encounterId,
            patientId,
            context.facilityId,
            context.actor.accountId,
            context.membershipId,
            input.noteType,
            input.title,
            input.status,
            signed,
          ],
        );
        const note = this.singleNote(result.rows[0]);
        await client.query(
          `insert into ehr.clinical_note_revisions (
             clinical_note_id, patient_id, facility_id, revision_no, content, change_reason,
             supersedes_revision_no, created_by, created_by_membership_id
           ) values ($1, $2, $3, 1, $4, 'initial clinical note', null, $5, $6)`,
          [note.id, patientId, context.facilityId, input.content, context.actor.accountId, context.membershipId],
        );
        return { value: note, id: note.id };
      },
      (id) => this.findNoteById(client, context, patientId, id),
    );
  }

  createImportedFromOcr(
    context: DataAccessContext,
    patientId: string,
    input: OcrClinicalNoteImport,
  ): Promise<ClinicalNoteRow> {
    const operation = 'clinical-note.import-ocr';
    const idempotencyKey = `ocr-publication:${input.publicationId}`;
    const digest = requestDigest(operation, { patientId, ...input });
    const basis: OcrImportBasis = context.purposeOfUse === 'healthcare-operations'
      ? 'records_processing_grant' : 'direct_care';
    if (basis === 'records_processing_grant' && input.encounterId !== undefined) {
      return Promise.reject(new DomainProblem(400, 'OCR_DRAFT_ENCOUNTER_NOT_CHOSEN',
        'A reading published under records processing goes to the imported paper records, not to a chosen visit'));
    }
    const imported = input.encounterId === undefined;
    return this.repository.run(
      context,
      patientId,
      'write_records',
      { action: 'ehr.note.import-ocr', resourceType: 'clinical-note',
        details: { publicationId: input.publicationId, documentId: input.documentId, basis,
          publishedBy: context.actor.accountId, ...(input.confirmedBy ? { confirmedBy: input.confirmedBy } : {}) } },
      async (client) => {
        // Records processing: the dedicated grant, checked in this transaction
        // with the session's own subject, membership and facility.
        let grantId: string | undefined;
        if (basis === 'records_processing_grant') {
          const grant = await client.query<{ id: string | null }>(
            `select identity.records_processing_write_grant($1, $2, $3, $4)::text as id`,
            [patientId, context.actor.subject, context.membershipId, context.facilityId]);
          grantId = grant.rows[0]?.id ?? undefined;
          if (!grantId) {
            throw new DomainProblem(403, 'OCR_PUBLISH_NEEDS_DIRECT_CARE',
              'Ask a clinician with access to this patient to publish it.');
          }
        }
        const created = await this.repository.executeCreate(
          client, context, patientId, idempotencyKey, operation, digest, 'clinical-note',
          async () => {
            const encounterId = imported
              ? (await client.query<{ id: string }>(
                `select ehr.imported_paper_records_encounter($1)::text as id`, [patientId])).rows[0]?.id
              : input.encounterId;
            if (!encounterId) throw new DomainProblem(404, 'CLINICAL_RESOURCE_NOT_FOUND', 'Clinical resource was not found');
            const noteType = imported ? PAPER_RECORD_NOTE_TYPE : input.noteType;
            const title = imported ? `${PAPER_RECORD_TITLE_PREFIX}${input.title}`.slice(0, 240) : input.title;
            const result = await client.query<ClinicalNoteRow>(
              `insert into ehr.clinical_notes (
                 encounter_id, patient_id, facility_id, created_by, created_by_membership_id,
                 note_type, title, status
               ) values ($1,$2,$3,$4,$5,$6,$7,'draft') returning ${NOTE_COLUMNS}`,
              [encounterId, patientId, context.facilityId, context.actor.accountId,
                context.membershipId, noteType, title],
            );
            const note = this.singleNote(result.rows[0]);
            await client.query(
              `insert into ehr.clinical_note_revisions (
                 clinical_note_id, patient_id, facility_id, revision_no, content,
                 change_reason, supersedes_revision_no, created_by, created_by_membership_id
               ) values ($1,$2,$3,1,$4,'OCR import from human-validated source evidence',null,$5,$6)`,
              [note.id, patientId, context.facilityId, input.content,
                context.actor.accountId, context.membershipId],
            );
            await client.query(
              `insert into ehr.ocr_import_provenance (
                 clinical_resource_type, clinical_resource_id, facility_id, patient_id,
                 document_id, ocr_job_id, extraction_id, validation_id, validation_version,
                 publication_id, reviewed_by, published_by
               ) values ('clinical_note',$1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)`,
              [note.id, context.facilityId, patientId, input.documentId, input.ocrJobId,
                input.extractionId, input.validationId, input.validationVersion,
                input.publicationId, input.reviewedBy, context.actor.accountId],
            );
            return { value: note, id: note.id };
          },
          (id) => this.findNoteById(client, context, patientId, id),
        );
        return { ...created, details: { ...created.details, importedPaperRecords: imported,
          ...(grantId ? { grantId } : {}) } };
      },
      imported ? undefined
        : (client) => this.repository.encounterExists(client, input.encounterId as string, patientId, context.facilityId),
    );
  }

  update(
    context: DataAccessContext,
    patientId: string,
    encounterId: string,
    noteId: string,
    input: UpdateClinicalNoteDto,
  ): Promise<ClinicalNoteRow> {
    if (input.title === undefined && input.status === undefined) {
      throw new DomainProblem(400, 'EMPTY_UPDATE', 'At least one clinical field must be supplied');
    }
    return this.repository.run(
      context,
      patientId,
      'write_records',
      { action: 'ehr.note.update', resourceType: 'clinical-note', resourceId: noteId },
      async (client) => {
        // EHR-C8a: a note on a visit entered in error can only be entered in
        // error itself; signing it or changing its title is 409
        // VISIT_ENTERED_IN_ERROR. The visit is locked before the note.
        if (input.status !== NoteStatus.EnteredInError) {
          await requireVisitOpenForWork(client, patientId, context.facilityId, encounterId);
        }
        const current = await this.lockNote(client, context, patientId, encounterId, noteId);
        this.validateTransition(current, input);
        const signing = input.status === NoteStatus.Signed && current.status === 'draft';
        // FR-1 and Q105: a draft that was never signed may be signed (first
        // signature) or have its title edited (draft edit), or both, with no
        // typed reason; the fixed one is recorded. "Never signed" is checked
        // against the version history and fails closed. Entering in error,
        // and anything on a signed note, needs a typed reason.
        const draftWork = current.status === 'draft' && input.status !== NoteStatus.EnteredInError;
        const free = draftWork && !hasTypedReason(input.changeReason)
          && await neverReachedBefore(client, 'clinical_notes', noteId, ['signed', 'amended']);
        const { reason, details: reasonDetails } = resolveChangeReason(input.changeReason,
          free ? (signing ? 'first_signature' : 'draft_edit') : undefined);
        await this.repository.setChangeReason(client, reason);
        const result = await client.query<ClinicalNoteRow>(
          `update ehr.clinical_notes set
             title = coalesce($1, title), status = coalesce($2, status),
             signed_at = case when $3 then clock_timestamp() else signed_at end,
             signed_by = case when $3 then $4 else signed_by end
           where id = $5 and encounter_id = $6 and patient_id = $7 and facility_id = $8 and row_version = $9
           returning ${NOTE_COLUMNS}`,
          [
            input.title ?? null,
            input.status ?? null,
            signing,
            context.actor.accountId,
            noteId,
            encounterId,
            patientId,
            context.facilityId,
            input.expectedRowVersion,
          ],
        );
        const row = result.rows[0];
        if (!row) throw new DomainProblem(412, 'VERSION_CONFLICT', 'Clinical note changed since it was loaded');
        return { value: row, resourceId: noteId, details: { rowVersion: row.rowVersion, ...reasonDetails } };
      },
      (client) => this.repository.exists(client, 'clinical_notes', noteId, patientId, context.facilityId, encounterId),
    );
  }

  addRevision(
    context: DataAccessContext,
    patientId: string,
    encounterId: string,
    noteId: string,
    input: CreateClinicalNoteRevisionDto,
    idempotencyKey: string,
  ): Promise<ClinicalNoteRevisionRow> {
    const operation = 'clinical-note-revision.create';
    const digest = requestDigest(operation, { patientId, encounterId, noteId, input });
    return this.repository.run(
      context,
      patientId,
      'write_records',
      { action: 'ehr.note-revision.create', resourceType: 'clinical-note-revision' },
      (client) => this.repository.executeCreate(
        client,
        context,
        patientId,
        idempotencyKey,
        operation,
        digest,
        'clinical-note-revision',
        async () => {
          const note = await this.lockNote(client, context, patientId, encounterId, noteId);
          if (note.status === 'entered_in_error') {
            throw new DomainProblem(409, 'NOTE_NOT_AMENDABLE', 'A note entered in error cannot be amended');
          }
          if (Number(note.rowVersion) !== input.expectedRowVersion) {
            throw new DomainProblem(412, 'VERSION_CONFLICT', 'Clinical note changed since it was loaded');
          }
          // Q105: new text for a draft that was never signed needs no typed
          // reason; the fixed one is recorded on the revision and the version.
          // Amending a signed note still needs one (checked against the
          // version history, failing closed).
          const free = note.status === 'draft' && !hasTypedReason(input.changeReason)
            && await neverReachedBefore(client, 'clinical_notes', noteId, ['signed', 'amended']);
          const { reason, details: reasonDetails } = resolveChangeReason(input.changeReason,
            free ? 'draft_edit' : undefined);
          const nextRevision = note.currentRevisionNo + 1;
          const revisionResult = await client.query<ClinicalNoteRevisionRow>(
            `insert into ehr.clinical_note_revisions (
               clinical_note_id, patient_id, facility_id, revision_no, content, change_reason,
               supersedes_revision_no, created_by, created_by_membership_id
             ) values ($1, $2, $3, $4, $5, $6, $7, $8, $9)
             returning ${REVISION_COLUMNS}`,
            [
              noteId,
              patientId,
              context.facilityId,
              nextRevision,
              input.content,
              reason,
              note.currentRevisionNo,
              context.actor.accountId,
              context.membershipId,
            ],
          );
          await this.repository.setChangeReason(client, reason);
          const update = await client.query(
            `update ehr.clinical_notes
             set current_revision_no = $1, status = case when status in ('signed', 'amended') then 'amended' else status end
             where id = $2 and patient_id = $3 and facility_id = $4 and row_version = $5`,
            [nextRevision, noteId, patientId, context.facilityId, input.expectedRowVersion],
          );
          if (update.rowCount !== 1) throw new DomainProblem(412, 'VERSION_CONFLICT', 'Clinical note changed since it was loaded');
          const revision = this.singleRevision(revisionResult.rows[0]);
          return { value: revision, id: revision.id, ...(reasonDetails.fixedReason ? { details: reasonDetails } : {}) };
        },
        (id) => this.findRevision(client, context, patientId, noteId, id),
      ),
      (client) => this.repository.exists(client, 'clinical_notes', noteId, patientId, context.facilityId, encounterId),
    );
  }

  private async findNoteById(client: PoolClient, context: DataAccessContext, patientId: string, noteId: string) {
    const result = await client.query<ClinicalNoteRow>(
      `select ${NOTE_COLUMNS} from ehr.clinical_notes where id = $1 and patient_id = $2 and facility_id = $3`,
      [noteId, patientId, context.facilityId],
    );
    return result.rows[0];
  }

  private async lockNote(
    client: PoolClient,
    context: DataAccessContext,
    patientId: string,
    encounterId: string,
    noteId: string,
  ): Promise<ClinicalNoteRow> {
    const result = await client.query<ClinicalNoteRow>(
      `select ${NOTE_COLUMNS} from ehr.clinical_notes
       where id = $1 and encounter_id = $2 and patient_id = $3 and facility_id = $4 for update`,
      [noteId, encounterId, patientId, context.facilityId],
    );
    return this.singleNote(result.rows[0]);
  }

  private async findRevision(
    client: PoolClient,
    context: DataAccessContext,
    patientId: string,
    noteId: string,
    revisionId: string,
  ): Promise<ClinicalNoteRevisionRow | undefined> {
    const result = await client.query<ClinicalNoteRevisionRow>(
      `select ${REVISION_COLUMNS} from ehr.clinical_note_revisions
       where id = $1 and clinical_note_id = $2 and patient_id = $3 and facility_id = $4`,
      [revisionId, noteId, patientId, context.facilityId],
    );
    return result.rows[0];
  }

  private validateTransition(current: ClinicalNoteRow, input: UpdateClinicalNoteDto): void {
    if (input.title !== undefined && current.status !== 'draft') {
      throw new DomainProblem(409, 'SIGNED_NOTE_IMMUTABLE', 'Signed note metadata cannot be overwritten');
    }
    if (!input.status || input.status === current.status) return;
    const allowed = current.status === 'draft'
      ? [NoteStatus.Signed, NoteStatus.EnteredInError]
      : current.status === 'signed' || current.status === 'amended'
        ? [NoteStatus.EnteredInError]
        : [];
    if (!allowed.includes(input.status)) {
      throw new DomainProblem(409, 'INVALID_NOTE_TRANSITION', 'Clinical note status transition is not allowed');
    }
  }

  private singleNote(row: ClinicalNoteRow | undefined): ClinicalNoteRow {
    if (!row) throw new DomainProblem(404, 'CLINICAL_NOTE_NOT_FOUND', 'Clinical note was not found');
    return row;
  }

  private singleRevision(row: ClinicalNoteRevisionRow | undefined): ClinicalNoteRevisionRow {
    if (!row) throw new DomainProblem(500, 'REVISION_CREATE_FAILED', 'Clinical note revision could not be created');
    return row;
  }
}

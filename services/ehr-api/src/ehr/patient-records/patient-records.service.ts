import { Injectable } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { AuditService } from '../../audit/audit.service';
import { DomainProblem } from '../../common/problem';
import type { DataAccessContext, HidRequest } from '../../common/request-context';
import { DatabaseService } from '../../database/database.service';
import { IdentityApiService } from '../../integrations/identity-api.service';
import { ClinicalRepository } from '../shared/clinical.repository';
import { chartRecordIds, chartRecordSql, mergedReadDetails } from '../shared/patient-record-ids';
import { emergencyAllergiesWithRecords } from '../allergies/allergy-reader';
import { readImportedRecords, readImportedHealthProfile } from './imported-records.query';
import { patientEntriesEnabled } from '../patient-entries/patient-entries.flag';
import { attachPatientEntryDocuments, readPatientEntries } from '../patient-entries/patient-entries.query';
import { patientEntryFilesEnabled } from '../patient-entries/patient-entry-files.flag';

const ENCOUNTER_COLUMNS = `id,facility_id as "facilityId",encounter_type as "encounterType",
      status,started_at as "startedAt",ended_at as "endedAt",imported_paper_records as "importedPaperRecords"`;

/*
 * EHR-C8a: a note of a visit entered in error is left out wherever that visit
 * can be seen (the emergency read). The patient-self policy on ehr.encounters
 * shows the patient only completed visits, so for the patient this filter
 * changes nothing: notes of open visits are listed as before. A completed
 * visit is entered in error only after its signed notes are
 * (VISIT_HAS_SIGNED_NOTES), so its notes never reach the patient.
 */
const NOTE_COLUMNS = `n.id,n.encounter_id as "encounterId",n.facility_id as "facilityId",
      n.note_type as "noteType",n.title,n.status,n.current_revision_no as "revisionNo",r.content,n.signed_at as "signedAt"`;
const NOTE_FROM = `from ehr.clinical_notes n join ehr.clinical_note_revisions r
        on r.clinical_note_id=n.id and r.revision_no=n.current_revision_no
        and r.patient_id=n.patient_id and r.facility_id=n.facility_id`;
const NOTE_VISIT_NOT_IN_ERROR = `not exists(select 1 from ehr.encounters e where e.id=n.encounter_id and e.patient_id=n.patient_id
          and e.facility_id=n.facility_id and e.status='entered_in_error')`;

/**
 * The emergency read's completed visits at this facility ($1 the chart
 * patient, $2 facility): ID-8b, a record linked to the chart by a merge too,
 * as chart-summary's emergency visits (EMERGENCY_VISITS_SQL).
 */
export const EMERGENCY_RECORD_VISITS_SQL = `select ${ENCOUNTER_COLUMNS},patient_id::text as "patientId",
      patient_id <> $1::uuid as "fromMergedRecord" from ehr.encounters
      where patient_id = any(${chartRecordIds(1)}) and status='completed' and facility_id=$2
      order by started_at desc,id desc limit 50`;

/**
 * The emergency read's signed notes at this facility ($1 the chart patient,
 * $2 facility): ID-8b, a record linked to the chart by a merge too.
 */
export const EMERGENCY_RECORD_NOTES_SQL = `select ${NOTE_COLUMNS},n.patient_id::text as "patientId",
      n.patient_id <> $1::uuid as "fromMergedRecord"
      ${NOTE_FROM}
      where n.patient_id = any(${chartRecordIds(1)}) and n.status in ('signed','amended') and n.facility_id=$2
        and ${NOTE_VISIT_NOT_IN_ERROR}
      order by n.signed_at desc,n.id desc limit 50`;

@Injectable()
export class PatientRecordsService {
  constructor(private readonly database: DatabaseService, private readonly identity: IdentityApiService,
    private readonly audit: AuditService, private readonly clinical: ClinicalRepository) {}

  async authorizeSelf(request: HidRequest) {
    const actor = request.actor;
    if (actor?.kind !== 'patient' || !actor.patientId || !actor.sessionId) {
      throw new DomainProblem(403, 'PATIENT_SESSION_REQUIRED', 'An active patient session is required');
    }
    const authorization = await this.identity.authorizeSelf(request);
    if (authorization.patientId !== actor.patientId || authorization.accountId !== actor.accountId
      || authorization.subject !== actor.subject || authorization.sessionId !== actor.sessionId) {
      throw new DomainProblem(403, 'PATIENT_ACCESS_DENIED', 'Patient authorization changed');
    }
    return authorization;
  }

  async self(request: HidRequest) {
    const authorization = await this.authorizeSelf(request);
    const actor = request.actor!;
    // The records the patient added (0185) only while PATIENT_ENTRIES_ENABLED
    // is on: while off, nothing reads ehr.patient_entries and the answer keeps
    // exactly today's keys (the website reads the key as "served").
    const withEntries = patientEntriesEnabled();
    // Their photos and files (0187) only while PATIENT_ENTRY_FILES_ENABLED is on too: then each record's
    // documents lists its confirmed files and patientEntryFiles: true says uploads are served; while off the
    // documents stay empty, the flag is absent and nothing reads the files.
    const withFiles = withEntries && patientEntryFilesEnabled();
    return this.database.withPatientTransaction(authorization, request.correlationId, async (client) => {
      const value = await this.read(client, authorization.patientId);
      const entries = withEntries ? await readPatientEntries(client, authorization.patientId) : undefined;
      if (entries && withFiles) entries.items = await attachPatientEntryDocuments(client, authorization.patientId, entries.items);
      await this.audit.recordWithClient(client, {
        correlationId: request.correlationId, actorType: 'patient', actorSubject: actor.subject,
        actorAccountId: actor.accountId, patientId: authorization.patientId,
        action: 'ehr.patient.self.records.read', resourceType: 'patient-record-summary', outcome: 'success',
        purposeOfUse: 'patient-self', details: { encounterCount: value.encounters.length, noteCount: value.notes.length,
          importedRecordCount: value.importedRecords.length, ...(entries ? { patientEntryCount: entries.items.length } : {}) },
      });
      // The rest of the list pages on with GET ehr/me/patient-entries?before=patientEntriesNextBefore.
      return entries ? { ...value, patientEntries: entries.items, ...(withFiles ? { patientEntryFiles: true as const } : {}),
        patientEntriesMore: entries.more, patientEntriesNextBefore: entries.nextBefore } : value;
    });
  }

  /**
   * The emergency (break-glass) read. ID-8b: its completed visits, signed
   * notes and allergies are the chart patient's and those of a record linked
   * to the chart by a merge (`fromMergedRecord`), as chart-summary's emergency
   * mode reads them; its imported records and health profile stay the chart
   * patient's own. The audit carries counts, and `viaMerge` with the linked
   * records read.
   */
  emergency(patientId: string, context: DataAccessContext) {
    return this.clinical.run(context, patientId, 'read_records', {
      action: 'ehr.emergency.records.read', resourceType: 'patient-record-summary', breakGlassOnly: true,
    }, async (client) => {
      const visits = await client.query<{ patientId: string; fromMergedRecord: boolean | null }>(
        chartRecordSql(client, EMERGENCY_RECORD_VISITS_SQL), [patientId, context.facilityId]);
      const notes = await client.query<{ patientId: string; fromMergedRecord: boolean | null }>(
        chartRecordSql(client, EMERGENCY_RECORD_NOTES_SQL), [patientId, context.facilityId]);
      // 0117: the allergies, read-only and labelled by source. The audit carries counts only.
      const { allergies, mergedRead: allergiesRead } = await emergencyAllergiesWithRecords(client, patientId,
        context.facilityId);
      const encounters = visits.rows.map(withoutPatient);
      const signedNotes = notes.rows.map(withoutPatient);
      const imported = { importedRecords: await readImportedRecords(client, patientId),
        importedHealthProfile: await readImportedHealthProfile(client, patientId), limit: 50 };
      return { value: { encounters, notes: signedNotes, ...imported, allergies },
        details: { recordedAllergyCount: allergies.recorded.length,
          patientReportedAllergies: allergies.patientReported.allergies !== null,
          ...mergedReadDetails([...visits.rows, ...notes.rows,
            ...(allergiesRead.sourcePatientIds ?? []).map((id) => ({ patientId: id }))], patientId) } };
    });
  }

  imported(patientId: string, context: DataAccessContext) {
    return this.clinical.run(context, patientId, 'read_records', {
      action: 'ehr.imported.records.read', resourceType: 'imported-medical-record-summary',
    }, async (client) => ({ value: { importedRecords: await readImportedRecords(client, patientId),
      importedHealthProfile: await readImportedHealthProfile(client, patientId), limit: 50 } }));
  }

  /**
   * The patient's own read (patient-self): the patient's own record only, never
   * a record linked to it by a merge (Q3). 0113: the "Imported paper records"
   * encounter shows only once it holds a signed note, which the patient-self
   * row-level security policy also requires.
   */
  private async read(client: PoolClient, patientId: string) {
    const encounters = await client.query(`select ${ENCOUNTER_COLUMNS} from ehr.encounters
      where patient_id=$1 and status='completed'
        and (not imported_paper_records or ehr.imported_paper_records_signed(id,patient_id,facility_id))
      order by started_at desc,id desc limit 50`,[patientId]);
    const notes = await client.query(`select ${NOTE_COLUMNS}
      ${NOTE_FROM}
      where n.patient_id=$1 and n.status in ('signed','amended')
        and ${NOTE_VISIT_NOT_IN_ERROR}
      order by n.signed_at desc,n.id desc limit 50`,[patientId]);
    return { encounters: encounters.rows, notes: notes.rows, importedRecords: await readImportedRecords(client,patientId),
      importedHealthProfile: await readImportedHealthProfile(client,patientId), limit: 50 };
  }
}

/** A row as the emergency read answers it: fromMergedRecord, never the patient id (read for the audit only). */
function withoutPatient<Row extends { patientId: string; fromMergedRecord: boolean | null }>(row: Row) {
  const { patientId: _patientId, ...rest } = row;
  return { ...rest, fromMergedRecord: row.fromMergedRecord === true };
}

import { Injectable } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { AuditService } from '../../audit/audit.service';
import { DomainProblem } from '../../common/problem';
import type { DataAccessContext, HidRequest } from '../../common/request-context';
import { DatabaseService } from '../../database/database.service';
import { IdentityApiService } from '../../integrations/identity-api.service';
import { ClinicalRepository } from '../shared/clinical.repository';
import { emergencyAllergies } from '../allergies/allergy-reader';
import { readImportedRecords, readImportedHealthProfile } from './imported-records.query';
import { patientEntriesEnabled } from '../patient-entries/patient-entries.flag';
import { attachPatientEntryDocuments, readPatientEntries } from '../patient-entries/patient-entries.query';
import { patientEntryFilesEnabled } from '../patient-entries/patient-entry-files.flag';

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
    // The records the patient added (0181) only while PATIENT_ENTRIES_ENABLED
    // is on: while off, nothing reads ehr.patient_entries and the answer keeps
    // exactly today's keys (the website reads the key as "served").
    const withEntries = patientEntriesEnabled();
    // Their photos and files (0183) only while PATIENT_ENTRY_FILES_ENABLED is on too: then each record's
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

  emergency(patientId: string, context: DataAccessContext) {
    return this.clinical.run(context, patientId, 'read_records', {
      action: 'ehr.emergency.records.read', resourceType: 'patient-record-summary', breakGlassOnly: true,
    }, async (client) => {
      const value = await this.read(client, patientId, context.facilityId);
      // 0117: the allergies, read-only and labelled by source. The audit carries counts only.
      const allergies = await emergencyAllergies(client, patientId, context.facilityId);
      return { value: { ...value, allergies },
        details: { recordedAllergyCount: allergies.recorded.length,
          patientReportedAllergies: allergies.patientReported.allergies !== null } };
    });
  }

  imported(patientId: string, context: DataAccessContext) {
    return this.clinical.run(context, patientId, 'read_records', {
      action: 'ehr.imported.records.read', resourceType: 'imported-medical-record-summary',
    }, async (client) => ({ value: { importedRecords: await readImportedRecords(client, patientId),
      importedHealthProfile: await readImportedHealthProfile(client, patientId), limit: 50 } }));
  }

  private async read(client: PoolClient, patientId: string, facilityId?: string) {
    const values = facilityId ? [patientId, facilityId] : [patientId];
    const facility = facilityId ? ' and facility_id=$2' : '';
    // 0113: the "Imported paper records" encounter is labelled; the patient
    // (no facility: the patient-self read) sees it only once it holds a signed
    // note, which the patient-self row-level security policy also requires.
    const importedHidden = facilityId ? ''
      : ' and (not imported_paper_records or ehr.imported_paper_records_signed(id,patient_id,facility_id))';
    const encounters = await client.query(`select id,facility_id as "facilityId",encounter_type as "encounterType",
      status,started_at as "startedAt",ended_at as "endedAt",imported_paper_records as "importedPaperRecords" from ehr.encounters
      where patient_id=$1 and status='completed'${facility}${importedHidden} order by started_at desc,id desc limit 50`,values);
    // EHR-C8a: a note of a visit entered in error is left out wherever that
    // visit can be seen (the emergency read). The patient-self policy on
    // ehr.encounters shows the patient only completed visits, so for the
    // patient this filter changes nothing: notes of open visits are listed as
    // before. A completed visit is entered in error only after its signed notes
    // are (VISIT_HAS_SIGNED_NOTES), so its notes never reach the patient.
    const notes = await client.query(`select n.id,n.encounter_id as "encounterId",n.facility_id as "facilityId",
      n.note_type as "noteType",n.title,n.status,n.current_revision_no as "revisionNo",r.content,n.signed_at as "signedAt"
      from ehr.clinical_notes n join ehr.clinical_note_revisions r
        on r.clinical_note_id=n.id and r.revision_no=n.current_revision_no
        and r.patient_id=n.patient_id and r.facility_id=n.facility_id
      where n.patient_id=$1 and n.status in ('signed','amended')${facilityId ? ' and n.facility_id=$2' : ''}
        and not exists(select 1 from ehr.encounters e where e.id=n.encounter_id and e.patient_id=n.patient_id
          and e.facility_id=n.facility_id and e.status='entered_in_error')
      order by n.signed_at desc,n.id desc limit 50`,values);
    return { encounters: encounters.rows, notes: notes.rows, importedRecords: await readImportedRecords(client,patientId),
      importedHealthProfile: await readImportedHealthProfile(client,patientId), limit: 50 };
  }
}

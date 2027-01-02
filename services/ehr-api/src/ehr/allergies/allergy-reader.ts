import { createHash } from 'node:crypto';
import type { PoolClient, QueryResultRow } from 'pg';
import { DomainProblem } from '../../common/problem';
import { chartRecordIds, chartRecordSql, linkedReadDetails, linkedRecordIds, mergedReadDetails,
  type MergedReadDetails } from '../shared/patient-record-ids';
import { allergyTerms, matchAllergies, normalizeMedicineText, saysNoAllergy, type AllergyForCheck,
  type AllergyMatch } from './allergy-match';

export interface RecordedAllergyRow extends QueryResultRow {
  id: string;
  patientId: string;
  facilityId: string;
  createdBy: string;
  createdByMembershipId: string;
  substance: string;
  reaction: string | null;
  severity: string;
  status: 'active' | 'entered_in_error';
  enteredInErrorBy: string | null;
  enteredInErrorAt: Date | null;
  enteredInErrorReason: string | null;
  rowVersion: string;
  createdAt: Date;
  updatedAt: Date;
}

export const RECORDED_ALLERGY_COLUMNS = `
  id, patient_id as "patientId", facility_id as "facilityId", created_by as "createdBy",
  created_by_membership_id as "createdByMembershipId", substance, reaction, severity, status,
  entered_in_error_by as "enteredInErrorBy", entered_in_error_at as "enteredInErrorAt",
  entered_in_error_reason as "enteredInErrorReason", row_version as "rowVersion",
  created_at as "createdAt", updated_at as "updatedAt"`;

export interface PatientReportedAllergies {
  /** The patient's own text (0094; until their first save, their old Health ID's, 0062), or null when they entered none. */
  text: string | null;
  updatedAt: Date | null;
  /** The text is what their old Health ID kept: not entered here, and perhaps not by the patient. */
  fromOldHealthId: boolean;
}

/**
 * The active recorded allergies the check reads ($1 the chart patient): the
 * chart's own and, ID-8b, those of a record linked to it by a merge
 * (identity.patient_record_ids), so a source's allergy warns on the target.
 * recorded-allergies-entered-in-error.integration.sql runs it word for word.
 */
export const ALLERGIES_FOR_CHECK_SQL = `select id, substance, reaction, severity, facility_id, created_at
     from ehr.recorded_allergies
     where patient_id = any(${chartRecordIds(1)}) and status = 'active' order by created_at, id`;

/**
 * Everything the allergy check reads, inside the caller's transaction (forced
 * RLS: the clinician's access to the patient at the current facility): the
 * active recorded allergies (any facility, with where and when each was
 * recorded; ID-8b: of any record linked to the chart too) and the patient's
 * own allergy text (the chart patient's only: a merged source never had a
 * login, here or in the old Health ID).
 */
export async function allergiesForCheck(
  client: PoolClient, patientId: string, facilityId: string,
): Promise<AllergyForCheck[]> {
  const recorded = await client.query<{
    id: string; substance: string; reaction: string | null; severity: string;
    facility_id?: string; created_at?: Date | string;
  }>(chartRecordSql(client, ALLERGIES_FOR_CHECK_SQL), [patientId]);
  const reported = await patientReportedAllergies(client, patientId);
  return [
    ...recorded.rows.map((row) => ({ source: 'recorded' as const, id: row.id, substance: row.substance,
      reaction: row.reaction, severity: row.severity,
      ...(row.facility_id ? { facilityId: row.facility_id, recordedHere: row.facility_id === facilityId } : {}),
      ...(row.created_at ? { recordedOn: new Date(row.created_at) } : {}) })),
    ...(reported.text && allergyTerms(reported.text).length > 0
      ? [{ source: 'patient_reported' as const, substance: reported.text, fromOldHealthId: reported.fromOldHealthId }] : []),
  ];
}

/**
 * The patient's own allergy text ($1 the chart patient, never a record linked
 * to it): what they saved here (0094) or, until their first save, what their
 * old Health ID kept (0062). A saved row is the patient's own answer, also
 * with no allergies in it, and the old text is then no longer read: the rule
 * of the patient's own pages. One statement, so one snapshot: a first save
 * committed meanwhile gives the old text or the saved one, never neither. A
 * list is answered as its items; any other form (none is expected) as it is
 * written, so that nothing is dropped.
 * It always answers one row, which says whether this reader may read the
 * patient's records at all (`readable`): row-level security admits the same
 * reader to both tables (ehr.imported_record_read_context) and hides their
 * rows from any other without an error.
 * recorded-allergies.integration.sql runs it word for word.
 */
export const PATIENT_OWN_ALLERGIES_SQL = `select own.allergies, own.updated_at, own.old_health_id,
      ehr.imported_record_read_context($1) as readable
    from (select 1) one left join (
      select allergies, updated_at, false as old_health_id
        from ehr.patient_reported_health_profiles where patient_id = $1
      union all
      select case jsonb_typeof(clinical_payload -> 'allergies')
          when 'array' then (select string_agg(item.value, ', ' order by item.place)
            from jsonb_array_elements_text(clinical_payload -> 'allergies') with ordinality item(value, place))
          else clinical_payload ->> 'allergies' end, source_updated_at, true
        from ehr.imported_patient_health_profiles where patient_id = $1
         and not exists (select 1 from ehr.patient_reported_health_profiles where patient_id = $1)
    ) own on true`;

/**
 * The patient's own allergies, for a clinician. When they can't be read (the
 * statement fails, or the access to the patient's records ended after Identity
 * allowed the request) this throws, so the caller answers an error and never
 * "nothing reported".
 */
export async function patientReportedAllergies(client: PoolClient, patientId: string): Promise<PatientReportedAllergies> {
  const result = await client.query<{ allergies: string | null; updated_at: Date | null; old_health_id: boolean | null;
    readable: boolean | null }>(PATIENT_OWN_ALLERGIES_SQL, [patientId]);
  const row = result.rows[0];
  if (row?.readable !== true) {
    throw new DomainProblem(403, 'CONSENT_REQUIRED', 'Active consent to read the patient\'s records is required to read their allergies');
  }
  const text = row.allergies?.trim() || null;
  const fromOldHealthId = row.old_health_id === true;
  // An old "none" is not an answer of today: it reads as nothing reported.
  if (fromOldHealthId && (text === null || saysNoAllergy(text))) return { text: null, updatedAt: null, fromOldHealthId: false };
  return { text, updatedAt: row.updated_at, fromOldHealthId };
}

/**
 * The allergies the emergency (break-glass) read answers, read-only and
 * labelled by source: the active recorded allergies (any facility; the
 * clinician's emergency access at the current facility, RLS through
 * ehr.imported_record_read_context, which admits the reasoned break-glass
 * grant for read_records) and the patient's own text. Most serious first.
 */
export interface EmergencyAllergies {
  recorded: {
    source: 'recorded';
    id: string;
    substance: string;
    reaction: string | null;
    severity: string;
    recordedHere: boolean;
    recordedOn: Date;
    /** ID-8b: recorded in a record merged into this one (read through the link). */
    fromMergedRecord: boolean;
  }[];
  /** `fromOldHealthId`: the text is what the patient's old Health ID kept, until their first save here. */
  patientReported: { source: 'patient_reported'; allergies: string | null; updatedAt: Date | null; fromOldHealthId: boolean };
}

/**
 * The emergency read's allergies ($1 the chart patient): the chart's own and,
 * ID-8b, a linked record's. Each row's patientId is read for the audit row
 * only (never answered).
 */
export const EMERGENCY_ALLERGIES_SQL = `select id, substance, reaction, severity, facility_id as "facilityId",
       created_at as "createdAt", patient_id <> $1::uuid as "fromMergedRecord", patient_id::text as "patientId"
       from ehr.recorded_allergies where patient_id = any(${chartRecordIds(1)}) and status = 'active'
      order by array_position(array['severe', 'unknown', 'moderate', 'mild'], severity), created_at desc, id desc
      limit 200`;

/** The most recorded allergies the staff record chat reads; each row's `total` says how many the chart has. */
export const CHAT_ALLERGY_ROWS = 200;

/**
 * The allergies the staff record chat reads ($1 the chart patient): the chart's own and, ID-8b, a linked record's, as
 * the emergency read answers them, most serious first. Its caller checks each row's patient_id.
 * recorded-allergies.integration.sql runs it word for word.
 */
export const CHAT_ALLERGIES_SQL = `select id, patient_id, substance, reaction, severity, facility_id, created_at,
       row_version::text as row_version, (count(*) over ())::int as total
       from ehr.recorded_allergies where patient_id = any(${chartRecordIds(1)}) and status = 'active'
      order by array_position(array['severe', 'unknown', 'moderate', 'mild'], severity), created_at desc, id desc
      limit ${CHAT_ALLERGY_ROWS}`;

export interface ChatAllergyRow extends QueryResultRow {
  id: string; patient_id: string; substance: string; reaction: string | null; severity: string; facility_id: string;
  created_at: Date; row_version: string; total: number;
}

/** What the staff record chat reads of the chart's allergies, inside the chat's own transaction. */
export async function allergiesForChat(client: PoolClient, patientId: string):
Promise<{ recorded: ChatAllergyRow[]; reported: PatientReportedAllergies }> {
  const recorded = await client.query<ChatAllergyRow>(chartRecordSql(client, CHAT_ALLERGIES_SQL), [patientId]);
  return { recorded: recorded.rows, reported: await patientReportedAllergies(client, patientId) };
}

export async function emergencyAllergies(
  client: PoolClient, patientId: string, facilityId: string,
): Promise<EmergencyAllergies> {
  return (await emergencyAllergiesWithRecords(client, patientId, facilityId)).allergies;
}

/**
 * emergencyAllergies with, for the audit row, the record each recorded
 * allergy is in (ID-8b: the chart patient's or a linked record's).
 */
export async function emergencyAllergiesWithRecords(
  client: PoolClient, patientId: string, facilityId: string,
): Promise<{ allergies: EmergencyAllergies; mergedRead: MergedReadDetails }> {
  const recorded = await client.query<{ id: string; substance: string; reaction: string | null; severity: string;
    facilityId: string; createdAt: Date; fromMergedRecord?: boolean | null; patientId?: string | null }>(
    chartRecordSql(client, EMERGENCY_ALLERGIES_SQL), [patientId]);
  const reported = await patientReportedAllergies(client, patientId);
  return {
    allergies: {
      recorded: recorded.rows.map((row) => ({ source: 'recorded' as const, id: row.id, substance: row.substance,
        reaction: row.reaction, severity: row.severity, recordedHere: row.facilityId === facilityId,
        recordedOn: row.createdAt, fromMergedRecord: row.fromMergedRecord === true })),
      patientReported: { source: 'patient_reported', allergies: reported.text, updatedAt: reported.updatedAt,
        fromOldHealthId: reported.fromOldHealthId },
    },
    mergedRead: mergedReadDetails(recorded.rows, patientId),
  };
}

/**
 * The allergy check's answer: the matches, and the audit details of what it
 * read. ID-8b: the read reaches every record linked to the chart by a merge,
 * and its rows do not say whose they are (its statement is pinned word for
 * word by a database suite), so the details name every linked record
 * (`viaMerge`, `sourcePatientIds`); none while the chart has no linked record.
 */
export interface AllergyCheckRead {
  matches: AllergyMatch[];
  mergedRead: MergedReadDetails;
}

export async function checkMedicineAgainstAllergies(
  client: PoolClient, patientId: string, facilityId: string, medicine: { display: string; code?: string | null },
): Promise<AllergyCheckRead> {
  const allergies = await allergiesForCheck(client, patientId, facilityId);
  return { matches: matchAllergies(medicine, allergies),
    mergedRead: linkedReadDetails(await linkedRecordIds(client, patientId)) };
}

/**
 * Names exactly the warning a prescriber was shown: the sha256 (hex) of the
 * medicine (its normalized display text and code) and the sorted allergies
 * that matched, each with how it matched (a recorded allergy by id, the
 * patient's own text by its normalized term). A reason given for one warning
 * is refused for another: a new allergy recorded meanwhile, another medicine,
 * or the same allergy matching differently.
 */
export function warningToken(matches: readonly AllergyMatch[], medicine: { display: string; code?: string | null }): string {
  const entries = matches.flatMap((match) => match.source === 'recorded'
    ? (match.allergyIds ?? (match.allergyId ? [match.allergyId] : [])).map((id) => [match.source, id, match.matchKind])
    : [[match.source, patientReportedTerm(match), match.matchKind]]);
  const sorted = entries.map((entry) => JSON.stringify(entry)).sort();
  const medicineText = normalizeMedicineText(`${medicine.display} ${medicine.code ?? ''}`).trim();
  // JSON.stringify of [medicine, sorted entries].
  return createHash('sha256').update(`[${JSON.stringify(medicineText)},[${sorted.join(',')}]]`).digest('hex');
}

/** A patient-reported match's term as stored with an acknowledgement and compared later. */
export function patientReportedTerm(match: AllergyMatch): string {
  return normalizeMedicineText(match.substance).trim();
}

/**
 * Serializes allergy writes and allergy checks for one patient within their
 * transactions, so an allergy recorded while a prescription is being written
 * is either seen by its check or recorded after it.
 */
export async function lockPatientAllergies(client: PoolClient, patientId: string): Promise<void> {
  await client.query(`select pg_advisory_xact_lock(hashtext('ehr.allergy:' || $1::text))`, [patientId]);
}

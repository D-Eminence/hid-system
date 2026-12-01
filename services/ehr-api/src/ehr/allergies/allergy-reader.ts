import { createHash } from 'node:crypto';
import type { PoolClient, QueryResultRow } from 'pg';
import { chartRecordIds, chartRecordSql } from '../shared/patient-record-ids';
import { allergyTerms, matchAllergies, normalizeMedicineText, type AllergyForCheck,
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
  /** The patient's own text (0094), or null when they entered none. */
  text: string | null;
  updatedAt: Date | null;
}

/**
 * The active recorded allergies the check reads ($1 the chart patient): the
 * chart's own and, ID-8b, those of a record linked to it by a merge
 * (identity.patient_record_ids), so a source's allergy warns on the target.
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
 * login).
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
      ? [{ source: 'patient_reported' as const, substance: reported.text }] : []),
  ];
}

export async function patientReportedAllergies(client: PoolClient, patientId: string): Promise<PatientReportedAllergies> {
  const result = await client.query<{ allergies: string | null; updated_at: Date | null }>(
    'select allergies, updated_at from ehr.patient_reported_health_profiles where patient_id = $1',
    [patientId],
  );
  const row = result.rows[0];
  return { text: row?.allergies ?? null, updatedAt: row?.updated_at ?? null };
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
  patientReported: { source: 'patient_reported'; allergies: string | null; updatedAt: Date | null };
}

/** The emergency read's allergies ($1 the chart patient): the chart's own and, ID-8b, a linked record's. */
export const EMERGENCY_ALLERGIES_SQL = `select id, substance, reaction, severity, facility_id as "facilityId",
       created_at as "createdAt", patient_id <> $1::uuid as "fromMergedRecord"
       from ehr.recorded_allergies where patient_id = any(${chartRecordIds(1)}) and status = 'active'
      order by array_position(array['severe', 'unknown', 'moderate', 'mild'], severity), created_at desc, id desc
      limit 200`;

export async function emergencyAllergies(
  client: PoolClient, patientId: string, facilityId: string,
): Promise<EmergencyAllergies> {
  const recorded = await client.query<{ id: string; substance: string; reaction: string | null; severity: string;
    facilityId: string; createdAt: Date; fromMergedRecord?: boolean | null }>(
    chartRecordSql(client, EMERGENCY_ALLERGIES_SQL), [patientId]);
  const reported = await patientReportedAllergies(client, patientId);
  return {
    recorded: recorded.rows.map((row) => ({ source: 'recorded' as const, id: row.id, substance: row.substance,
      reaction: row.reaction, severity: row.severity, recordedHere: row.facilityId === facilityId,
      recordedOn: row.createdAt, fromMergedRecord: row.fromMergedRecord === true })),
    patientReported: { source: 'patient_reported', allergies: reported.text, updatedAt: reported.updatedAt },
  };
}

export async function checkMedicineAgainstAllergies(
  client: PoolClient, patientId: string, facilityId: string, medicine: { display: string; code?: string | null },
): Promise<AllergyMatch[]> {
  return matchAllergies(medicine, await allergiesForCheck(client, patientId, facilityId));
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

import type { PoolClient } from 'pg';
import { chartRecordIds, chartRecordSql } from './patient-record-ids';

/*
 * ID-8b, Q1 (owner and Ola, accepted): from the chart of the record kept (the
 * target), staff may correct a source's existing rows while the source is
 * linked to it, by five named state changes and nothing else:
 * - stop or hold a medicine: a prescription to cancelled or on_hold;
 * - mark an allergy entered in error;
 * - mark a diagnosis entered in error (its verification status);
 * - cancel an open lab request;
 * - end the source's visit: to completed, or to cancelled.
 *
 * Each of those commands, and only for a request that is exactly that change,
 * finds the row through the chart's record ids (identity.patient_record_ids),
 * then works on it as on the chart patient's own row: the same locks and the
 * same statements, keyed by the row's own patient. The row stays the source's
 * (its patient_id never changes) and its version row names the source. The
 * route patient is the chart patient, so Identity authorizes the chart
 * patient (write_records) as before, and the audit row is the command's own,
 * under the chart patient, with `viaMerge` and the row's own patient
 * (`recordPatientId`) in its details. Row-level security decides the write:
 * 0173's gate answers write_records on a live source by the kept record's
 * basis, and only while the transaction's app.merged_record_correction
 * names that source (beginMergedRecordCorrection, below); it does not itself
 * limit which rows or changes that opens. That limit is here: every other
 * request keeps its lookup on the chart patient alone, so any other edit of a
 * source row answers 404, as for a row that is not on this chart, and every
 * create writes the chart patient.
 */

/** The tables whose rows a named correction changes, by the command that changes them (allergies read their own). */
export type CorrectedTable = 'prescriptions' | 'diagnoses' | 'lab_requests' | 'encounters';

/** Whether a row's patient is the chart patient (letter case ignored: a route's id may be upper case). */
export function isChartPatient(rowPatientId: string, chartPatientId: string): boolean {
  return rowPatientId.toLowerCase() === chartPatientId.toLowerCase();
}

/** The audit details a correction adds when the row was a linked record's: none for the chart patient's own row. */
export function mergedCorrectionDetails(recordPatientId: string, chartPatientId: string):
  { viaMerge?: true; recordPatientId?: string } {
  return isChartPatient(recordPatientId, chartPatientId)
    ? {} : { viaMerge: true, recordPatientId: recordPatientId.toLowerCase() };
}

/**
 * The statement that finds, without a lock, the patient of the row a named
 * correction asks for ($1 its id, $2 the chart patient, $3 facility, and for
 * a row of a visit $4 the visit): the chart patient's own row or a linked
 * record's.
 */
export function correctionRecordSql(table: CorrectedTable, withEncounter: boolean): string {
  return `select patient_id::text as "patientId" from ehr.${table}
       where id = $1 and patient_id = any(${chartRecordIds(2)}) and facility_id = $3${
  withEncounter ? ' and encounter_id = $4' : ''}`;
}

/**
 * The patient of the row a named correction asks for, read through the
 * chart's record ids, or undefined when the chart holds no such row. The
 * caller then locks and changes the row under that patient.
 */
export async function correctionRecordPatient(
  client: PoolClient, table: CorrectedTable, id: string, chartPatientId: string, facilityId: string, encounterId?: string,
): Promise<string | undefined> {
  const values = encounterId ? [id, chartPatientId, facilityId, encounterId] : [id, chartPatientId, facilityId];
  const result = await client.query<{ patientId: string }>(
    chartRecordSql(client, correctionRecordSql(table, encounterId !== undefined)), values);
  return result.rows[0]?.patientId;
}

/** The statement that opens a named correction of a linked record's row for this transaction only ($1 that record). */
export const MERGED_RECORD_CORRECTION_SQL = "select set_config('app.merged_record_correction', $1, true)";

/**
 * Tells 0173's gate that this transaction now makes a named correction of a
 * row of the linked record recordPatientId: the transaction-local setting
 * app.merged_record_correction, set to that record's id. The gate answers
 * write_records on a live source (by the kept record's basis) only while the
 * setting names that source, so the row's lock, its update and the version
 * row its trigger writes all need it. Each of the five commands calls this
 * once, after its predicate found the request to be exactly the named change
 * and the row to be a linked record's, and before the row's lock; nothing
 * else sets it. For the chart patient's own row it sets nothing.
 */
export async function beginMergedRecordCorrection(
  client: PoolClient, recordPatientId: string, chartPatientId: string,
): Promise<void> {
  if (isChartPatient(recordPatientId, chartPatientId)) return;
  await client.query(MERGED_RECORD_CORRECTION_SQL, [recordPatientId.toLowerCase()]);
}

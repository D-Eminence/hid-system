import type { PoolClient } from 'pg';

/**
 * ID-8b (0173): whether the chart of a patient includes records merged into
 * it (live links), for the header. Read only after the access decision allows
 * the patient, in a transaction run as the member at the facility with the
 * request's purpose: identity.patient_record_ids(p) answers p and its live
 * sources only while has_active_consent_grant allows read_records on p for
 * that session (else [p]), so the count is what the chart shows. Never an id
 * of a merged record.
 */
export interface MergedRecords {
  included: boolean;
  count: number;
}

/** Nothing merged in, or a database without 0173. */
export const NO_MERGED_RECORDS: Readonly<MergedRecords> = Object.freeze({ included: false, count: 0 });

/** Whether 0173's helper exists (asked until it does; a migration is never undone). */
export const PATIENT_RECORD_IDS_PRESENT_SQL =
  `select to_regprocedure('identity.patient_record_ids(uuid)') is not null as present`;

/** The live sources the session may read with the chart: every id the helper answers but the patient's own. */
export const MERGED_RECORDS_SQL = 'select cardinality(identity.patient_record_ids($1::uuid)) - 1 as merged_count';

/**
 * Reads MergedRecords with the caller's transaction client. Before 0173 (no
 * helper) it answers NO_MERGED_RECORDS and asks again next time, as the
 * record kind does before 0145; any other failure is the caller's (it is not
 * swallowed).
 */
export class MergedRecordsReader {
  private present = false;

  async read(client: PoolClient, patientId: string): Promise<MergedRecords> {
    if (!this.present) {
      if ((await client.query<{ present: boolean }>(PATIENT_RECORD_IDS_PRESENT_SQL)).rows[0]?.present !== true) {
        return { ...NO_MERGED_RECORDS };
      }
      this.present = true;
    }
    const value = Number((await client.query<{ merged_count: number | string | null }>(MERGED_RECORDS_SQL, [patientId]))
      .rows[0]?.merged_count ?? 0);
    const count = Number.isSafeInteger(value) && value > 0 ? value : 0;
    return { included: count > 0, count };
  }
}

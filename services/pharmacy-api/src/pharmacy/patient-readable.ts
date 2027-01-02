import type { PoolClient } from 'pg';

/**
 * $1 the patient, $2 the facility: the rule of the row policies on consent
 * alone. The route is null, because a received order route admits a reader to
 * its own work item only, and not to the patient's records.
 */
export const PATIENT_READABLE_SQL = `select pharmacy.work_item_allows($1::uuid, $2::uuid, null, 'read_records') as allowed`;

/**
 * Whether this transaction's reader may read the patient's records. Identity
 * answers before the transaction begins; when the access ends in between, the
 * row policies hide every row and nothing fails, so the answer would say that
 * there is nothing. Asked in the read's own transaction, AFTER its last
 * statement, and only where Identity's yes on consent was the basis of the
 * read: a pharmacy's own work and received work need no consent.
 */
export async function patientReadable(client: PoolClient, patientId: string, facilityId: string): Promise<boolean> {
  const asked = await client.query<{ allowed: boolean | null }>(PATIENT_READABLE_SQL, [patientId, facilityId]);
  return asked.rows[0]?.allowed === true;
}

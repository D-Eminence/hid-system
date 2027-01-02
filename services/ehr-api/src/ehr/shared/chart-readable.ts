import type { PoolClient } from 'pg';

/** Whether the row policies let this reader ($1 the chart patient, $2 the facility) read the chart's rows. */
export const CHART_READABLE_SQL = `select ehr.context_allows($1::uuid, $2::uuid, 'read_records') as allowed`;

/**
 * Whether this transaction's reader may read the patient's records, by the
 * rule the row policies ask for every row. Identity answers before the
 * transaction begins; when the access ends in between, the policies hide every
 * row and nothing fails, so a list is empty although the patient has records.
 * Asked in the read's own transaction, AFTER its last statement: then a list
 * that lost its rows on the way is refused too.
 */
export async function chartReadable(client: PoolClient, patientId: string, facilityId: string): Promise<boolean> {
  const asked = await client.query<{ allowed: boolean | null }>(CHART_READABLE_SQL, [patientId, facilityId]);
  return asked.rows[0]?.allowed === true;
}

export const CHART_WRITABLE_SQL = `select ehr.context_allows($1::uuid, $2::uuid, 'read_records')
  and ehr.context_allows($1::uuid, $2::uuid, 'write_records') as allowed`;

/**
 * The same question for a write, asked before it gives an answer of its own
 * (not found, changed meanwhile, ...). The policies of an update hide the row
 * it locks from a reader who may only read; what a write only looks up is
 * hidden by the policies of a read. So it asks both.
 */
export async function chartWritable(client: PoolClient, patientId: string, facilityId: string): Promise<boolean> {
  const asked = await client.query<{ allowed: boolean | null }>(CHART_WRITABLE_SQL, [patientId, facilityId]);
  return asked.rows[0]?.allowed === true;
}

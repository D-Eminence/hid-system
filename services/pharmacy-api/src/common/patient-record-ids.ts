import type { PoolClient, QueryResult, QueryResultRow } from 'pg';

/*
 * ID-8b (0208, provisional): a merge links two records. The source's rows
 * stay on the source; while the link is live (identity.patient_merges,
 * status 'merged') the chart of the record kept (the target) reads them too,
 * through identity.patient_record_ids(p): [p] followed by the live sources
 * linked to p (oldest link first) when the session may read p's records (the
 * consent gate, read_records), else [p]. Row-level security still decides
 * every row (pharmacy.context_allows and pharmacy.work_item_allows follow the
 * link for read_records only). Only
 * the chart's reads take it: every command names the row's own patient, and
 * the by-id routes still authorize the row's own patient at Identity.
 *
 * A read passes it once per statement, as a scalar subquery cast to uuid[]
 * (one InitPlan, never once per row), with the chart patient bound once, as
 * `$n::uuid`: `patient_id = any(${chartRecordIds(1)})` is
 * `patient_id = any((select identity.patient_record_ids($1::uuid))::uuid[])`.
 * The cast is needed: PostgreSQL reads `any((select ...))` as ANY over the
 * subquery's rows (uuid = uuid[], 42883). A statement that needs the ids
 * twice reads them from a materialized CTE holding that one call.
 *
 * A schema without 0208 has no such function and can hold no link (only
 * 0208's approve writes one). Pharmacy asks for it as it asks for its other
 * optional database functions (0133's and ORD-4's own-work readers, the work
 * list's 0133 statement): the read runs in a
 * savepoint, and a schema without the function (42883) rolls back to it and
 * runs the same statement with the call replaced by the chart patient alone,
 * `(select array[$n::uuid])::uuid[]` (ownRecordOnly). Any other failure (a
 * role without EXECUTE, 42501; a serialization failure, 40001) is passed on,
 * so a linked record's rows are never left out in silence.
 */

/** The helper's name, as each chart read names it. */
export const PATIENT_RECORD_IDS_FUNCTION = 'identity.patient_record_ids';

/** The savepoint a chart read runs in. */
export const CHART_RECORDS_SAVEPOINT = 'pharmacy_chart_record_ids';

/** The one call shape chartRecordIds writes, and the only one ownRecordOnly replaces. */
const RECORD_IDS_CALL = /\(select identity\.patient_record_ids\((\$[1-9][0-9]*)::uuid\)\)::uuid\[\]/g;

/**
 * The chart's record ids for parameter `$parameter` (the chart patient), as a
 * scalar subquery cast to uuid[]: compare with `patient_id = any(...)`.
 */
export function chartRecordIds(parameter: number): string {
  if (!Number.isInteger(parameter) || parameter < 1) throw new Error('A query parameter number is required');
  return `(select ${PATIENT_RECORD_IDS_FUNCTION}($${parameter}::uuid))::uuid[]`;
}

/** The same statement on a schema without 0208: the chart patient alone. */
export function ownRecordOnly(sql: string): string {
  return sql.replace(RECORD_IDS_CALL, (_call, parameter: string) => `(select array[${parameter}::uuid])::uuid[]`);
}

/**
 * Runs a chart read written with chartRecordIds, in a savepoint in the
 * caller's transaction. On a schema without 0208 (42883) it rolls back to the
 * savepoint and runs ownRecordOnly(sql) instead; a statement with no helper
 * call, and any other failure, is passed on unchanged.
 */
export async function queryChartRecords<Row extends QueryResultRow>(client: PoolClient, sql: string,
  values: readonly unknown[]): Promise<QueryResult<Row>> {
  await client.query(`savepoint ${CHART_RECORDS_SAVEPOINT}`);
  let result: QueryResult<Row>;
  try {
    result = await client.query<Row>(sql, [...values]);
  } catch (error) {
    const fallback = ownRecordOnly(sql);
    if (sqlState(error) !== '42883' || fallback === sql) throw error;
    await client.query(`rollback to savepoint ${CHART_RECORDS_SAVEPOINT}`);
    result = await client.query<Row>(fallback, [...values]);
  }
  await client.query(`release savepoint ${CHART_RECORDS_SAVEPOINT}`);
  return result;
}

/**
 * The audit details of a chart read that may have reached linked records:
 * none when every row is the chart patient's own; otherwise `viaMerge` and
 * the linked records read (ids only, sorted), as the design note's audit rule
 * says (the row keeps its action and names the chart patient).
 */
export function mergedReadDetails(rowPatientIds: Iterable<string | null | undefined>, chartPatientId: string):
  { viaMerge?: true; sourcePatientIds?: string[] } {
  const chart = chartPatientId.toLowerCase();
  const sources = new Set<string>();
  for (const id of rowPatientIds) {
    if (typeof id === 'string' && id.toLowerCase() !== chart) sources.add(id.toLowerCase());
  }
  return sources.size === 0 ? {} : { viaMerge: true, sourcePatientIds: [...sources].sort() };
}

function sqlState(error: unknown): string | undefined {
  const code = typeof error === 'object' && error !== null ? (error as { code?: unknown }).code : undefined;
  return typeof code === 'string' ? code : undefined;
}

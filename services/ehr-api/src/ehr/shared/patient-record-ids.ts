import type { PoolClient } from 'pg';

/*
 * ID-8b (0175): a merge links two records. The source's rows
 * stay on the source; while the link is live (identity.patient_merges,
 * status 'merged') the chart of the record kept (the target) reads them too,
 * through identity.patient_record_ids(p): [p] followed by the live sources
 * linked to p (oldest link first) when the caller may read p's records (the
 * consent gate, read_records), else [p]. Row-level security still decides
 * every row. Only reads take it: every write names the chart patient alone,
 * and a new visit never reuses a source visit.
 *
 * A read passes it once per statement, as a scalar subquery cast to uuid[]
 * (one InitPlan, never once per row): `patient_id = any(${chartRecordIds(1)})`
 * is `patient_id = any((select identity.patient_record_ids($1::uuid))::uuid[])`,
 * with the chart patient bound once, as `$n::uuid`. The cast is needed:
 * PostgreSQL reads `any((select ...))` as ANY over the subquery's rows (uuid =
 * uuid[], 42883). A row read through the link is told apart by
 * `patient_id <> $n::uuid` (fromMergedRecord).
 *
 * A schema without 0175 has no such function (a call would fail with 42883)
 * and can hold no link either: only 0175's approve writes one. There the
 * chart patient alone is the whole answer, so each statement goes with
 * `patient_id = $n::uuid` instead (ownRecordOnly). Whether the
 * function is there is asked as ehr-api asks for its other optional
 * functions, with to_regprocedure (the waiting list's record kinds, the
 * offline audit), in the statement that already opens every staff
 * transaction (DatabaseService.withTransaction, beside the session
 * settings), so it costs no round trip and holds for that transaction only.
 *
 * A list that stops at a limit in its index's order (the visit timeline, the
 * chart's recent visits) asks for the linked records first (linkedRecordIds)
 * and goes as ownRecordOnly when there is none: with an array PostgreSQL
 * reads and checks every row of the patient before it sorts and stops, with
 * `patient_id = $n::uuid` only the rows it answers.
 */

/**
 * Whether 0175's helper is installed. to_regprocedure raises 42501 for a role
 * without USAGE on schema identity (which could not call the helper anyway),
 * and this runs in every staff transaction's opening statement, so it asks
 * that first: such a role reads the chart patient alone instead of failing.
 */
export const PATIENT_RECORD_IDS_PRESENT_SQL = `case when has_schema_privilege('identity', 'USAGE')
             then to_regprocedure('identity.patient_record_ids(uuid)') is not null else false end`;

/** The one call shape chartRecordIds writes, and the only one ownRecordOnly replaces: compared with, or by itself. */
const RECORD_IDS_COMPARED = /= any\(\(select identity\.patient_record_ids\((\$[1-9][0-9]*)::uuid\)\)::uuid\[\]\)/g;
const RECORD_IDS_CALL = /\(select identity\.patient_record_ids\((\$[1-9][0-9]*)::uuid\)\)::uuid\[\]/g;

/**
 * The chart's record ids for parameter `$parameter` (the chart patient), as a
 * scalar subquery cast to uuid[]: compare with `patient_id = any(...)`.
 */
export function chartRecordIds(parameter: number): string {
  if (!Number.isInteger(parameter) || parameter < 1) throw new Error('A query parameter number is required');
  return `(select identity.patient_record_ids($${parameter}::uuid))::uuid[]`;
}

/** The same statement for the chart patient alone: on a schema without 0175, or when no record is linked. */
export function ownRecordOnly(sql: string): string {
  return sql.replace(RECORD_IDS_COMPARED, (_call, parameter: string) => `= ${parameter}::uuid`).replace(RECORD_IDS_CALL, (_call, parameter: string) => `(select array[${parameter}::uuid])::uuid[]`);
}

/** What the opening statement of each staff transaction found, by the transaction's client. */
const linkByClient = new WeakMap<object, boolean>();

/** DatabaseService.withTransaction: whether this transaction's database has the helper. */
export function rememberPatientRecordLink(client: object, present: boolean): void {
  linkByClient.set(client, present);
}

/** DatabaseService.withTransaction: the transaction ended (the client goes back to the pool). */
export function forgetPatientRecordLink(client: object): void {
  linkByClient.delete(client);
}

/**
 * Whether the transaction's database has the helper. A client the opening
 * statement did not report on (none in the service: every clinical read runs
 * in withTransaction; a test's fake client) reads through the link, as on a
 * schema with 0175, where a missing function fails loudly (42883) rather than
 * leave a linked record's rows out.
 */
export function patientRecordLink(client: PoolClient): boolean {
  return linkByClient.get(client) ?? true;
}

/** The statement to send: as written where the helper exists (or a record is linked), else ownRecordOnly. */
export function linkedSql(sql: string, linked: boolean): string {
  return linked ? sql : ownRecordOnly(sql);
}

/** patientRecordLink and linkedSql in one. */
export function chartRecordSql(client: PoolClient, sql: string): string {
  return linkedSql(sql, patientRecordLink(client));
}

/**
 * The records linked to the chart patient ($1) by a live merge whose rows the
 * chart reads (the helper's answer less the chart patient), oldest link
 * first. Chart-summary's MERGED_RECORDS_SQL.
 */
export const LINKED_RECORD_IDS_SQL = `select coalesce(ids[2:], '{}'::uuid[])::text[] as "sourcePatientIds"
  from (select ${chartRecordIds(1)} as ids) chart`;

/**
 * The records linked to the chart (LINKED_RECORD_IDS_SQL), for a read whose
 * rows do not say whose they are, or a list that stops at a limit; none on a
 * schema without 0175 (no statement is sent there).
 */
export async function linkedRecordIds(client: PoolClient, chartPatientId: string): Promise<string[]> {
  if (!patientRecordLink(client)) return [];
  const result = await client.query<{ sourcePatientIds: string[] | null }>(LINKED_RECORD_IDS_SQL, [chartPatientId]);
  return result.rows[0]?.sourcePatientIds ?? [];
}

/** The audit details of a read that reached every linked record (linkedRecordIds): as mergedReadDetails. */
export function linkedReadDetails(sourcePatientIds: readonly string[]): MergedReadDetails {
  const sources = [...new Set(sourcePatientIds.map((id) => id.toLowerCase()))].sort();
  return sources.length === 0 ? {} : { viaMerge: true, sourcePatientIds: sources };
}

/** What a read that reached linked records adds to its audit details (mergedReadDetails). */
export type MergedReadDetails = { viaMerge?: true; sourcePatientIds?: string[] };

/**
 * The audit details of a read that may have reached linked records: none when
 * every row is the chart patient's own; otherwise `viaMerge` and the linked
 * records read (ids only, sorted), as the design note's audit rule says.
 * Rows without a patient id count as the chart patient's.
 */
export function mergedReadDetails(rows: readonly { patientId?: unknown }[], chartPatientId: string): MergedReadDetails {
  const chart = chartPatientId.toLowerCase();
  const sources = new Set<string>();
  for (const row of rows) {
    if (typeof row.patientId === 'string' && row.patientId.toLowerCase() !== chart) sources.add(row.patientId.toLowerCase());
  }
  return sources.size === 0 ? {} : { viaMerge: true, sourcePatientIds: [...sources].sort() };
}

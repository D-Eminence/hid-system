import type { PoolClient } from 'pg';

/**
 * QA item 16 (5 December 2026): support's lists flag a sealed QA tenant row
 * with `qa: true`, beside `demo`, as they flag the sealed demo tenant's
 * (0098). The list queries are unchanged. Each list reads once, in its own
 * transaction, which of its rows are QA, with helpers Identity's runtime may
 * already execute: identity.sealed_qa_ids (0123) and, for the applications
 * list, which Identity may not read, identity.sealed_qa_application (0218).
 * A row is QA or not; nothing here treats QA like demo, and the platform
 * overview's counts (R8) still leave QA out.
 *
 * Each statement is held word for word by
 * services/ehr-api/test/database/qa-health-id-answers-migration.integration.sql,
 * which runs it as Identity's runtime role.
 */
export const QA_FACILITY_IDS_SQL = "select identity.sealed_qa_ids('facility')::text[] as ids";
export const QA_ACCOUNT_IDS_SQL = "select identity.sealed_qa_ids('account')::text[] as ids";
/** The platform audit list's page: an event at a QA facility or by a QA login is QA's. */
export const QA_AUDIT_SQL = `select identity.sealed_qa_ids('facility')::text[] as facilities,
          array(select account.subject from auth.accounts account
                 where account.id = any((select identity.sealed_qa_ids('account'))::uuid[])) as subjects`;
/** Which of the listed applications are a QA facility's (0218). */
export const QA_APPLICATIONS_SQL = `select application.id::text as id
          from unnest($1::uuid[]) as application(id)
         where identity.sealed_qa_application(application.id)`;

const textSet = (value: unknown): ReadonlySet<string> =>
  new Set(Array.isArray(value) ? value.filter((item): item is string => typeof item === 'string') : []);

/** The sealed QA tenant's facility ids (empty when there is none). */
export async function qaFacilityIds(client: PoolClient): Promise<ReadonlySet<string>> {
  return textSet((await client.query<{ ids: string[] | null }>(QA_FACILITY_IDS_SQL)).rows[0]?.ids);
}

/** The sealed QA tenant's account ids (its staff and patient logins). */
export async function qaAccountIds(client: PoolClient): Promise<ReadonlySet<string>> {
  return textSet((await client.query<{ ids: string[] | null }>(QA_ACCOUNT_IDS_SQL)).rows[0]?.ids);
}

/** The QA facilities and the QA logins' subjects, for one page of the platform audit list. */
export async function qaAuditMembers(client: PoolClient): Promise<{
  facilities: ReadonlySet<string>; subjects: ReadonlySet<string>;
}> {
  const row = (await client.query<{ facilities: string[] | null; subjects: string[] | null }>(QA_AUDIT_SQL)).rows[0];
  return { facilities: textSet(row?.facilities), subjects: textSet(row?.subjects) };
}

/** The listed applications that are a QA facility's. */
export async function qaApplicationIds(client: PoolClient, applicationIds: readonly string[]): Promise<ReadonlySet<string>> {
  const result = await client.query<{ id: string }>(QA_APPLICATIONS_SQL, [[...applicationIds]]);
  return textSet(result.rows.map((row) => row.id));
}

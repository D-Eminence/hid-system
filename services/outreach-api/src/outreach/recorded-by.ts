import { Logger } from '@nestjs/common';
import type { QueryResultRow } from 'pg';
import type { DataAccessContext } from '../common/request-context';
import type { DatabaseService } from '../database/database.service';
import { withinBudget } from './health-id-budget';
import type { RegistrationSensitiveTests } from './registration-sensitive-tests';

const logger = new Logger('OutreachRecordedBy');

/** How long an answer waits for one of these reads; past it, the answer goes out without. */
export const RECORDED_BY_READ_BUDGET_MS = 2_000;

/**
 * The names beside sensitive results and the campaigns nobody attends (0224): an answer can do without either, so each
 * is read only once the transaction of the save or read it belongs to has committed, in a transaction of its own.
 * Whatever goes wrong here (a database without 0224 after a rollback, a timeout, no connection free) can then neither
 * undo what was saved nor refuse what was read; inside that transaction, one failed statement would abort it all.
 * Undefined when the rows could not be read; only the kind of failure is logged, never a person or a test.
 */
async function rowsOrNone<Row extends QueryResultRow>(database: DatabaseService, context: DataAccessContext,
  read: 'people' | 'unattended-campaigns', sql: string, values: readonly unknown[]): Promise<Row[] | undefined> {
  try {
    return await withinBudget(database.withTransaction(context, async (client) => {
      // The budget ends the wait, this ends the query, so its connection is free for the next save.
      await client.query(`set local statement_timeout=${RECORDED_BY_READ_BUDGET_MS}`);
      return (await client.query<Row>(sql, [...values])).rows;
    }), RECORDED_BY_READ_BUDGET_MS);
  } catch (error) {
    const code = (error as { code?: unknown } | null)?.code;
    logger.warn({ event: `outreach.recorded-by.${read}.unavailable`, correlationId: context.correlationId,
      code: typeof code === 'string' ? code : undefined,
      exceptionType: error instanceof Error ? error.constructor.name : 'UnknownException' });
    return undefined;
  }
}

/**
 * The same results, each entry with the names of who first recorded it and who last changed it, someone who has since
 * left included (0224's outreach.sensitive_test_people, which checks the caller itself). A name that cannot be found
 * stays null. Never throws.
 */
export async function withRecordedByNames(database: DatabaseService, context: DataAccessContext,
  results: RegistrationSensitiveTests): Promise<RegistrationSensitiveTests> {
  const rows = await rowsOrNone<{ membership_id: string; display_name: string }>(database, context, 'people',
    'select membership_id,display_name from outreach.sensitive_test_people($1)', [results.caseId]);
  if (!rows?.length) return results;
  const names = new Map(rows.map((row) => [row.membership_id, row.display_name]));
  return { ...results, tests: results.tests.map((entry) => ({ ...entry,
    recordedByName: names.get(entry.recordedByMembershipId) ?? null,
    updatedByName: names.get(entry.updatedByMembershipId) ?? null })) };
}

/** A campaign with unfinished follow-ups and nobody still active in it who may see them. */
export interface UnattendedCampaign { campaignId: string; name: string }

/**
 * The session facility's unattended campaigns (0224's outreach.sensitive_follow_ups_unattended), or undefined when that
 * could not be checked, which is not the same as none. Never throws.
 */
export async function unattendedCampaigns(database: DatabaseService, context: DataAccessContext):
Promise<UnattendedCampaign[] | undefined> {
  const rows = await rowsOrNone<{ campaign_id: string; campaign_name: string }>(database, context,
    'unattended-campaigns', 'select campaign_id,campaign_name from outreach.sensitive_follow_ups_unattended()', []);
  return rows?.map((row) => ({ campaignId: row.campaign_id, name: row.campaign_name }));
}

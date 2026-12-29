import { Logger } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { NinSide } from './nin.types';

/**
 * QA item B1 (0219): Identity declares, in each transaction that stores a NIN
 * lookup (a case with a lookup, a nin identifier) or charges a patient's own
 * NIN check (the QoreID quota), the side it keyed that lookup on. The
 * database checks it against the facility, patient or account: G6q on the
 * quota (42501 QOREID_QUOTA_SIDE_MISMATCH), N5 on a nin identifier and N6 on a
 * case (42501 NIN_LOOKUP_SIDE_MISMATCH). Nothing declared is the real side,
 * so an Identity before 0219 writes the real side as it always did. The
 * setting is transaction-local (set_config's third argument), so a pooled
 * connection never carries it to another request. Any session can set it: it
 * catches a mismatch in HID's own code, not a forger (the lookup key is
 * Identity's).
 *
 * qa-nin-qoreid-migration.integration.sql runs this statement word for word.
 */
export const NIN_SIDE_DECLARATION_SQL = `select set_config('hid.nin_lookup_side', $1, true)`;

/** Declares the side in this transaction, before the write it is for. */
export async function declareNinSide(client: Pick<PoolClient, 'query'>, side: NinSide): Promise<void> {
  await client.query(NIN_SIDE_DECLARATION_SQL, [side]);
}

/**
 * 0219 refused a write or a quota row keyed on the other side: always HID's
 * fault (a lookup and its declaration disagree), never the user's.
 */
export function isNinSideMismatch(error: unknown): boolean {
  if (typeof error !== 'object' || error === null) return false;
  const { code, message } = error as { code?: unknown; message?: unknown };
  return code === '42501' && (message === 'NIN_LOOKUP_SIDE_MISMATCH' || message === 'QOREID_QUOTA_SIDE_MISMATCH');
}

const logger = new Logger('NinSide');

/** One error log line for a side mismatch: the event and where, never an identifier, a NIN or an HMAC. */
export function logNinSideMismatch(where: string, correlationId: string | undefined): void {
  logger.error({ event: 'nin-side-mismatch', where, correlationId });
}

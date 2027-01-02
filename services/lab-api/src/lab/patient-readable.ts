import type { PoolClient } from 'pg';

/**
 * $1 the patient, $2 the facility: the rule of the row policies on consent
 * alone. The route is null, because a received order route admits a reader to
 * its own work item only, and not to the patient's records.
 */
export const PATIENT_READABLE_SQL = `select lab.work_item_allows($1::uuid, $2::uuid, null, 'read_records') as allowed`;

/**
 * Whether this transaction's reader may read the patient's records. Identity
 * answers before the transaction begins; when the access ends in between, the
 * row policies hide every row and nothing fails, so the answer would say that
 * there is nothing. Asked in the read's own transaction, AFTER its last
 * statement, and only where Identity's yes on consent was the basis of the
 * read: a laboratory's own work and received work need no consent.
 */
export async function patientReadable(client: PoolClient, patientId: string, facilityId: string): Promise<boolean> {
  const asked = await client.query<{ allowed: boolean | null }>(PATIENT_READABLE_SQL, [patientId, facilityId]);
  return asked.rows[0]?.allowed === true;
}

/** Thrown out of a read by id whose access ended after Identity's yes, before the read's own audit row: no success row is left. */
class ReadEnded extends Error {
  constructor(readonly patientId: string) {
    super('The access to the patient ended');
  }
}

/** What one read by id asks of the read it is in: `hidden` when its first row is not there, `stillAllowed` after its last statement. */
export interface ByIdRead {
  /** The first row is not there: `notFound`, or the refusal when the first read had shown it (Lab never deletes one). */
  hidden(notFound: () => Error): Error;
  /** Throws when Identity's yes on consent was the basis and it no longer holds. */
  stillAllowed(client: PoolClient, basis: { basis: string }, patientId: string, facilityId: string): Promise<void>;
}

/**
 * A read by id finds its first row before Identity is asked, because the row
 * says whose it is. When the access ends after Identity's yes, the policies
 * hide the rest, and the answer would be an accession without specimens or an
 * order without results. It is read once more (the patient may have replaced
 * the grant meanwhile), then `refuse` writes the `denied` row and throws the 403.
 */
export async function readById<Answer>(read: (guard: ByIdRead) => Promise<Answer>,
  refuse: (patientId: string) => Promise<never>): Promise<Answer> {
  let ended: string | undefined;
  const guard: ByIdRead = {
    hidden: (notFound) => ended ? new ReadEnded(ended) : notFound(),
    stillAllowed: async (client, basis, patientId, facilityId) => {
      if (basis.basis === 'consent' && !await patientReadable(client, patientId, facilityId)) throw new ReadEnded(patientId);
    },
  };
  for (let turn = 1; turn <= 2; turn += 1) {
    try {
      return await read(guard);
    } catch (error) {
      if (!(error instanceof ReadEnded)) throw error;
      ended = error.patientId;
    }
  }
  return refuse(ended!);
}

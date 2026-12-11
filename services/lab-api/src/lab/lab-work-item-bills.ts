import type { PoolClient } from 'pg';

/**
 * The bill badge a lab work item shows (BILL-1, 3A; #375's lab Take payment):
 * commercial.work_item_bills('lab', ids) (0159), the same badge pharmacy-api's
 * work list carries. It names no patient: the bill's id and status, what is
 * due, a transfer waiting to be checked, a refund due, a deferral and the
 * latest receipt number. A work item with no live bill line has no badge
 * ("Not billed"). The billing hook (0162) adds a line for this facility's own
 * tests only; a referred test gets one only once the 3A follow-up ships.
 */
export interface LabWorkItemBill {
  billId: string;
  status: string;
  dueKobo: number;
  pendingCheckKobo: number;
  dispensingReversed: boolean;
  refundDueKobo: number;
  deferred: string | null;
  receiptNumber: string | null;
}

export const LAB_WORK_ITEM_BILLS_SQL =
  "select work_item_id::text as work_item_id, bill from commercial.work_item_bills('lab', $1::uuid[])";

/**
 * Reads, in a savepoint of the caller's own transaction, the bill badge of
 * each work item (at most 200, the work list's own bound). Anything that
 * fails (a schema without 0159, billing not set up, a member who may not read
 * lab work) answers no badge for any row, as before: the work list and the
 * work item never fail for billing.
 */
export async function labWorkItemBills(client: PoolClient, ids: readonly string[])
  : Promise<Map<string, LabWorkItemBill>> {
  const answer = new Map<string, LabWorkItemBill>();
  if (ids.length === 0) return answer;
  await client.query('savepoint lab_work_item_bills');
  try {
    const result = await client.query<{ work_item_id: string; bill: LabWorkItemBill }>(LAB_WORK_ITEM_BILLS_SQL,
      [ids.slice(0, 200)]);
    for (const row of result.rows) answer.set(row.work_item_id, row.bill);
    await client.query('release savepoint lab_work_item_bills');
  } catch {
    await client.query('rollback to savepoint lab_work_item_bills');
    answer.clear();
  }
  return answer;
}

/** The work item's `bill` field, only when it has a badge (absent means "Not billed", or billing not set up here). */
export function labBillField(bill: LabWorkItemBill | undefined): { bill?: LabWorkItemBill } {
  return bill ? { bill } : {};
}

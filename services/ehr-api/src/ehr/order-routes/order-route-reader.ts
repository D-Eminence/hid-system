import { Injectable, Logger } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { DataAccessContext } from '../../common/request-context';
import { DatabaseService } from '../../database/database.service';
import { isRecord, orderRouteSummary, type OrderRouteKind, type OrderRouteSummary } from './order-route.mapping';

/** C4 takes at most 200 order ids (SPEC-FINAL §8.7). */
export const SUMMARY_BATCH = 200;

/**
 * How long one route read may hold a list or a chart (one read for each joined
 * record). A read that hangs, on a lock for example, would otherwise hold it
 * for the pool's 15 seconds, when the website has given up as well.
 */
export const LIST_READ_LIMIT_MS = 2_000;

/**
 * The order-route reads the EHR's own lab-request and prescription routes
 * make (SPEC-FINAL §9.1): the latest route of each listed order (C4) and
 * whether orders between facilities are on (FEAS R4).
 */
@Injectable()
export class OrderRouteReader {
  private readonly logger = new Logger(OrderRouteReader.name);

  constructor(private readonly database: DatabaseService) {}

  /**
   * The latest route of each order (C4, `ehr.order_route_summaries`), in the
   * caller's clinical transaction, which already holds the patient's read
   * consent. Only under `direct-care` (PRIV P10, V7): under any other purpose
   * the answer is undefined and the caller leaves `orderRoute` out.
   *
   * The read runs in a savepoint. If it fails, the transaction goes on and
   * the answer is undefined: the clinical record never fails for a route
   * read, and every decision that depends on a route is made again by the
   * database (the work-item validators and the unique constraints, §7.5).
   *
   * With `limitMs` (the lists and the chart), a statement that runs longer is
   * cancelled and counts as failed. The transaction's own limit is put back
   * for the statements after it. The writes that read a route give no limit:
   * they wait as before.
   */
  async summaries(client: PoolClient, context: DataAccessContext, kind: OrderRouteKind, patientId: string,
    orderIds: readonly string[], limitMs?: number): Promise<Map<string, OrderRouteSummary> | undefined> {
    if (context.purposeOfUse !== 'direct-care') return undefined;
    const found = new Map<string, OrderRouteSummary>();
    if (orderIds.length === 0) return found;
    await client.query('savepoint order_route_summaries');
    try {
      const usual = limitMs === undefined ? undefined : await limitStatements(client, limitMs);
      for (let start = 0; start < orderIds.length; start += SUMMARY_BATCH) {
        const result = await client.query<{ order_id: string; summary: unknown }>(
          'select order_id::text as order_id, summary from ehr.order_route_summaries($1, $2, $3::uuid[])',
          [kind, patientId, orderIds.slice(start, start + SUMMARY_BATCH)],
        );
        for (const row of result.rows) {
          const summary = typeof row.summary === 'string' ? JSON.parse(row.summary) as unknown : row.summary;
          if (isRecord(summary)) found.set(row.order_id, orderRouteSummary(summary, kind));
        }
      }
      // A rollback to the savepoint undoes the limit by itself; a release keeps it.
      if (usual !== undefined) await client.query(SET_STATEMENT_LIMIT, [usual]);
      await client.query('release savepoint order_route_summaries');
      return found;
    } catch (error) {
      await client.query('rollback to savepoint order_route_summaries');
      this.logger.warn({ message: 'Order route summaries could not be read', sqlState: sqlState(error),
        correlationId: context.correlationId });
      return undefined;
    }
  }

  /** The latest route of one order, undefined when it could not be read. */
  async summary(client: PoolClient, context: DataAccessContext, kind: OrderRouteKind, patientId: string,
    orderId: string): Promise<OrderRouteSummary | null | undefined> {
    const found = await this.summaries(client, context, kind, patientId, [orderId]);
    return found === undefined ? undefined : found.get(orderId) ?? null;
  }

  /**
   * `cross_facility_orders_enabled`, read with a pool statement and never
   * inside a clinical transaction (V11). Off when it cannot be read.
   */
  async crossFacilityOrdersEnabled(): Promise<boolean> {
    try {
      const result = await this.database.query<{ enabled: boolean }>(
        `select platform.control_enabled('cross_facility_orders_enabled') as enabled`);
      return result.rows[0]?.enabled === true;
    } catch {
      return false;
    }
  }
}

/**
 * ID-8b: the latest route of each listed order when the orders may belong to
 * different records. A chart reads, besides its own patient's orders, those
 * of a record linked to it by a merge, and C4 answers ORDER_NOT_FOUND (P0002)
 * for a whole batch when one order is another patient's. So each order is
 * asked under its own patient (the row's `patientId`; the chart patient when
 * the row says none), the chart patient's first. A page of the chart
 * patient's own orders is one call, exactly as `summaries`. When any call
 * fails the answer is undefined, so orderRoute is left out of the whole
 * page, as when the one call fails today (never a wrong `null`).
 */
export async function summariesByRowPatient(reader: Pick<OrderRouteReader, 'summaries'>, client: PoolClient,
  context: DataAccessContext, kind: OrderRouteKind, chartPatientId: string,
  orders: readonly { id: string; patientId?: unknown }[]): Promise<Map<string, OrderRouteSummary> | undefined> {
  const chart = chartPatientId.toLowerCase();
  const groups = new Map<string, string[]>([[chart, []]]);
  for (const order of orders) {
    const patientId = typeof order.patientId === 'string' ? order.patientId.toLowerCase() : chart;
    groups.set(patientId, [...(groups.get(patientId) ?? []), order.id]);
  }
  if (groups.size === 1) return reader.summaries(client, context, kind, chartPatientId, orders.map((order) => order.id),
    LIST_READ_LIMIT_MS);
  const found = new Map<string, OrderRouteSummary>();
  for (const [patientId, orderIds] of groups) {
    if (orderIds.length === 0) continue;
    const part = await reader.summaries(client, context, kind, patientId === chart ? chartPatientId : patientId, orderIds,
      LIST_READ_LIMIT_MS);
    if (part === undefined) return undefined;
    for (const [orderId, summary] of part) found.set(orderId, summary);
  }
  return found;
}

const SET_STATEMENT_LIMIT = `select set_config('statement_timeout', $1, true)`;

/** Sets the transaction's statement limit and answers the one before it, to put back. */
async function limitStatements(client: PoolClient, limitMs: number): Promise<string> {
  const { rows } = await client.query<{ usual: string }>(`select current_setting('statement_timeout') as usual`);
  await client.query(SET_STATEMENT_LIMIT, [`${limitMs}ms`]);
  return rows[0]!.usual;
}

function sqlState(error: unknown): string {
  const code = typeof error === 'object' && error !== null ? (error as { code?: unknown }).code : undefined;
  return typeof code === 'string' && /^[0-9A-Z]{5}$/.test(code) ? code : 'unknown';
}

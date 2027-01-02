import { Injectable, Logger } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { DataAccessContext } from '../../common/request-context';
import { DatabaseService } from '../../database/database.service';
import { isRecord, orderRouteSummary, routeReturn, type OrderRouteKind, type OrderRouteSummary,
  type RouteReturn } from './order-route.mapping';

/** C4 takes at most 200 order ids (SPEC-FINAL §8.7). */
export const SUMMARY_BATCH = 200;

/**
 * How long one route read may hold a list or a chart (one read for each joined
 * record). A read that hangs, on a lock for example, would otherwise hold it
 * for the pool's 15 seconds, when the website has given up as well.
 */
export const LIST_READ_LIMIT_MS = 2_000;

/** A read that gets less than this is not started: 0 would mean no limit at all to PostgreSQL. */
const SHORTEST_READ_MS = 20;

/**
 * The time that all route reads of one chart have together. A chart reads the
 * routes of several lists, one after another in one transaction, and each may
 * take LIST_READ_LIMIT_MS: without this a slow read would hold the chart as
 * many times. Only the reads themselves count, not what runs between them.
 */
export class RouteReadTime {
  constructor(private left: number) {}

  /** Runs a read with the limit it may use, or answers undefined, as a read that failed, when no time is left. */
  async spend<Answer>(read: (limitMs: number) => Promise<Answer | undefined>): Promise<Answer | undefined> {
    const limitMs = Math.min(LIST_READ_LIMIT_MS, Math.floor(this.left));
    if (limitMs < SHORTEST_READ_MS) return undefined;
    const started = performance.now();
    try {
      return await read(limitMs);
    } finally {
      this.left -= performance.now() - started;
    }
  }
}

/** An order with its completed route, whose reports are asked for. */
export interface CompletedOrder { id: string; routeId: string; patientId?: unknown }

/**
 * What came back by each order's route ($3 the orders, $4 their routes), from the reader that the order's own list of
 * routes uses (C3): only which result or dispensing, its version, whether it was withdrawn and when. No value leaves
 * the database here.
 */
export const ROUTE_REPORTS_SQL = `select asked.order_id::text as order_id,
    (select jsonb_agg(jsonb_build_object('resultId', report.value->'resultId', 'resultVersion', report.value->'resultVersion',
        'dispensingId', report.value->'dispensingId', 'kind', report.value->'kind', 'occurredAt', report.value->'occurredAt')
        order by report.ordinality)
      from jsonb_array_elements(route.reports) with ordinality report) as reports
  from unnest($3::uuid[], $4::uuid[]) as asked(order_id, route_id)
  cross join lateral ehr.list_order_routes_for_order($1, $2, asked.order_id) route
  where route.route_id = asked.route_id`;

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
    return this.inSavepoint(client, context, 'Order route summaries could not be read', limitMs, async () => {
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
      return found;
    });
  }

  /**
   * Whether what completed routes sent back still stands (ROUTE_REPORTS_SQL),
   * under the rules of `summaries`: direct care only, in a savepoint, undefined
   * when it could not be read. An order whose reports say nothing is not in
   * the answer.
   */
  async returned(client: PoolClient, context: DataAccessContext, kind: OrderRouteKind, patientId: string,
    orders: readonly CompletedOrder[], limitMs: number): Promise<Map<string, RouteReturn> | undefined> {
    if (context.purposeOfUse !== 'direct-care') return undefined;
    const found = new Map<string, RouteReturn>();
    if (orders.length === 0) return found;
    return this.inSavepoint(client, context, 'Order route reports could not be read', limitMs, async () => {
      const { rows } = await client.query<{ order_id: string; reports: unknown }>(ROUTE_REPORTS_SQL,
        [kind, patientId, orders.map((order) => order.id), orders.map((order) => order.routeId)]);
      for (const row of rows) {
        const said = routeReturn(kind, row.reports);
        if (said) found.set(row.order_id, said);
      }
      return found;
    });
  }

  /** A read in its own savepoint and statement limit; when it fails it is undone, logged and answered undefined. */
  private async inSavepoint<Answer>(client: PoolClient, context: DataAccessContext, failed: string,
    limitMs: number | undefined, read: () => Promise<Answer>): Promise<Answer | undefined> {
    await client.query('savepoint order_route_summaries');
    try {
      const usual = limitMs === undefined ? undefined : await limitStatements(client, limitMs);
      const answer = await read();
      // A rollback to the savepoint undoes the limit by itself; a release keeps it.
      if (usual !== undefined) await client.query(SET_STATEMENT_LIMIT, [usual]);
      await client.query('release savepoint order_route_summaries');
      return answer;
    } catch (error) {
      await client.query('rollback to savepoint order_route_summaries');
      this.logger.warn({ message: failed, sqlState: sqlState(error), correlationId: context.correlationId });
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
 * page, as when the one call fails today (never a wrong `null`). With `time`
 * (the chart summary) the calls share what is left of it.
 */
export async function summariesByRowPatient(reader: Pick<OrderRouteReader, 'summaries'>, client: PoolClient,
  context: DataAccessContext, kind: OrderRouteKind, chartPatientId: string,
  orders: readonly { id: string; patientId?: unknown }[], time?: RouteReadTime):
  Promise<Map<string, OrderRouteSummary> | undefined> {
  return byRowPatient(chartPatientId, orders, (patientId, own) => {
    const read = (limitMs: number) => reader.summaries(client, context, kind, patientId, own.map((order) => order.id), limitMs);
    return time ? time.spend(read) : read(LIST_READ_LIMIT_MS);
  });
}

/** Whether what each order's completed route sent back still stands, asked under each order's own patient as above. */
export async function returnedByRowPatient(reader: Pick<OrderRouteReader, 'returned'>, client: PoolClient,
  context: DataAccessContext, kind: OrderRouteKind, chartPatientId: string, orders: readonly CompletedOrder[],
  time: RouteReadTime): Promise<Map<string, RouteReturn> | undefined> {
  if (orders.length === 0) return new Map();
  return byRowPatient(chartPatientId, orders, (patientId, own) =>
    time.spend((limitMs) => reader.returned(client, context, kind, patientId, own, limitMs)));
}

/** One read for each record that the orders belong to, the chart patient's first; undefined when any of them is. */
async function byRowPatient<Order extends { id: string; patientId?: unknown }, Answer>(chartPatientId: string,
  orders: readonly Order[], read: (patientId: string, own: readonly Order[]) => Promise<Map<string, Answer> | undefined>):
  Promise<Map<string, Answer> | undefined> {
  const chart = chartPatientId.toLowerCase();
  const groups = new Map<string, Order[]>([[chart, []]]);
  for (const order of orders) {
    const patientId = typeof order.patientId === 'string' ? order.patientId.toLowerCase() : chart;
    groups.set(patientId, [...(groups.get(patientId) ?? []), order]);
  }
  if (groups.size === 1) return read(chartPatientId, orders);
  const found = new Map<string, Answer>();
  for (const [patientId, own] of groups) {
    if (own.length === 0) continue;
    const part = await read(patientId === chart ? chartPatientId : patientId, own);
    if (part === undefined) return undefined;
    for (const [orderId, answer] of part) found.set(orderId, answer);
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

import { Logger } from '@nestjs/common';
import type { ArgumentsHost } from '@nestjs/common';
import type { Response } from 'express';
import type { PoolClient } from 'pg';
import type { AuditService } from '../audit/audit.service';
import { requestDigest } from '../common/idempotency';
import { DomainProblem, ProblemDetailsFilter } from '../common/problem';
import type { HidRequest } from '../common/request-context';
import type { DataAccessContext } from '../common/request-context';
import type { DatabaseService } from '../database/database.service';
import type { IdentityService } from '../identity/identity.service';
import { LabWorkItemsController } from './lab-work-items.controller';
import { LabWorkItemsService, WORK_ITEM_BY_ACCESSION_QUERY, WORK_LIST_QUERY } from './lab-work-items.service';
import { LabOrderRouteAccess } from './order-route-access';
import { LabOrderRouteCards } from './order-route-cards';
import type { AcceptEhrLabOrderCommand } from './lab-work-items.types';

const facilityId = '10000000-0000-4000-8000-000000000001';
const accountId = '20000000-0000-4000-8000-000000000001';
const orderId = '30000000-0000-4000-8000-000000000001';
const patientId = '50000000-0000-4000-8000-000000000001';
const workItemId = '60000000-0000-4000-8000-000000000001';
const context = { correlationId: 'lab-work-item-correlation', facilityId,
  membershipId: '40000000-0000-4000-8000-000000000001', purposeOfUse: 'direct-care', actor: { id: 'actor',
    subject: 'staff:lab', accountId, roles: ['doctor'], permissions: ['lab.work-item.accept'], facilityIds: [facilityId],
    facilities: [], authenticationMethod: 'local' } } satisfies DataAccessContext;
const command = (version: number, priority: AcceptEhrLabOrderCommand['priority'] = 'routine'): AcceptEhrLabOrderCommand => ({
  sourceEhrOrderId: orderId, sourceEhrOrderVersion: version, sourceEncounterId: '70000000-0000-4000-8000-000000000001',
  patientId, orderingFacilityId: facilityId, testCodeSystem: 'http://loinc.org', testCode: '718-7', testName: 'Haemoglobin',
  priority, clinicalIndication: 'Fatigue', requestedBy: accountId, requestedAt: '2026-10-01T09:00:00.123456Z' });

// The work item Lab accepted from version 1 of the EHR order. lab.work_items has
// unique(source_ehr_order_id) (0018): one work item per EHR order, ever.
const stored = { id: workItemId, patient_id: patientId, facility_id: facilityId, ordering_facility_id: facilityId,
  source_ehr_order_id: orderId, source_ehr_order_version: '1', source_encounter_id: '70000000-0000-4000-8000-000000000001',
  status: 'accepted', priority: 'routine', accepted_by: accountId, accepted_at: new Date('2026-10-01T09:00:01Z'),
  row_version: '1', created_at: new Date('2026-10-01T09:00:01Z'),
  request_sha256: requestDigest('lab.work-item.accept-ehr-order', command(1)) };

/** A database error as node-postgres reports it; the message can name rows, values and constraints. */
const databaseError = (code: string, message: string, fields: Record<string, string> = {}) =>
  Object.assign(new Error(message), { code, ...fields });
const uniqueViolation = (table: string, constraint: string) => databaseError('23505',
  `duplicate key value violates unique constraint "${constraint}"`, { schema: 'lab', table, constraint });

/**
 * A fake database holding `rows`. The replay lookup returns the stored work
 * item when its predicate would select it: the same idempotency key, or the
 * same EHR order (and, if the statement also binds the version, that version).
 * An insert behaves as the database does: `insertError` if given (a refusal of
 * the work-item insert), else the unique violation on source_ehr_order_id when
 * a work item of the order exists. `later` fails a later statement of the
 * transaction instead.
 */
const harness = (rows: (typeof stored)[], insertError?: Error, later?: { statement: RegExp; error: Error }) => {
  const queries: string[] = [];
  const client = { query: jest.fn(async (sql: string, values: unknown[] = []) => {
    queries.push(sql);
    if (/^\s*select\b/i.test(sql) && /from lab\.work_items/.test(sql)) {
      const byVersion = /source_ehr_order_version\s*=\s*\$5/.test(sql);
      return { rows: rows.filter((row) => row.source_ehr_order_id === values[3]
        && (!byVersion || row.source_ehr_order_version === String(values[4]))) };
    }
    if (/insert into lab\.work_items\b/.test(sql)) {
      if (insertError) throw insertError;
      if (rows.some((row) => row.source_ehr_order_id === values[4])) {
        throw uniqueViolation('work_items', 'work_items_source_ehr_order_id_key');
      }
      return { rows: [{ ...stored, source_ehr_order_version: String(values[5]), priority: values[7],
        clinical_indication: values[11] ?? null }] };
    }
    if (later?.statement.test(sql)) throw later.error;
    return { rows: [], rowCount: 1 };
  }) } as unknown as PoolClient;
  const database = { withTransaction: async <T>(_context: DataAccessContext, operation: (c: PoolClient) => Promise<T>) =>
    operation(client) } as unknown as DatabaseService;
  const identity = { authorize: jest.fn().mockResolvedValue({ allowed: true, breakGlass: false }) } as unknown as IdentityService;
  const audit = { recordWithClient: jest.fn().mockResolvedValue(undefined) } as unknown as AuditService;
  return { service: new LabWorkItemsService(database, identity, audit, new LabOrderRouteAccess(identity),
    new LabOrderRouteCards(database)), queries };
};
const inserts = (queries: string[]) => queries.filter((sql) => /insert into lab\./.test(sql));

describe('LabWorkItemsService.acceptEhrOrder', () => {
  it('refuses a later version of an EHR order it accepted with 409 LAB_ORDER_ALREADY_ACCEPTED, writing nothing', async () => {
    const { service, queries } = harness([stored]);
    await expect(service.acceptEhrOrder(context, command(2, 'stat'))).rejects.toMatchObject({
      code: 'LAB_ORDER_ALREADY_ACCEPTED', status: 409 });
    expect(inserts(queries)).toEqual([]);
  });

  // Two EHR updates commit v2 and then v3 and each sends its version after its
  // commit; the v3 call reaches Lab first. The late v2 is not the current EHR
  // order (EHR is at v3 or later), and Lab holds a version that already carries
  // its change, so ALREADY_ACCEPTED ("Lab holds an earlier version, the change
  // is not in Lab") would be false.
  it('refuses an earlier version of an EHR order than the one it holds with 409 LAB_ORDER_NOT_CURRENT, writing nothing', async () => {
    const later = { ...stored, source_ehr_order_version: '3', request_sha256: requestDigest('lab.work-item.accept-ehr-order', command(3)) };
    const { service, queries } = harness([later]);
    await expect(service.acceptEhrOrder(context, command(2))).rejects.toMatchObject({
      code: 'LAB_ORDER_NOT_CURRENT', status: 409 });
    expect(inserts(queries)).toEqual([]);
  });

  it('replays the same version of the same order without writing', async () => {
    const { service, queries } = harness([stored]);
    const answer = await service.acceptEhrOrder(context, command(1));
    expect(answer).toMatchObject({ id: workItemId, sourceEhrOrderId: orderId, sourceEhrOrderVersion: 1, status: 'accepted' });
    // The acceptance answer is unchanged: the clinical information is on the work-item reads only.
    expect(answer).not.toHaveProperty('clinicalIndication');
    expect(inserts(queries)).toEqual([]);
  });

  it('refuses the same version with a different body with 409 IDEMPOTENCY_CONFLICT', async () => {
    const { service, queries } = harness([stored]);
    await expect(service.acceptEhrOrder(context, command(1, 'urgent'))).rejects.toMatchObject({
      code: 'IDEMPOTENCY_CONFLICT', status: 409 });
    expect(inserts(queries)).toEqual([]);
  });

  it('accepts a new order, reading it without a lock', async () => {
    const { service, queries } = harness([]);
    const answer = await service.acceptEhrOrder(context, command(1));
    expect(answer).toMatchObject({ sourceEhrOrderVersion: 1 });
    // The acceptance answer is unchanged: the clinical information is on the work-item reads only.
    expect(answer).not.toHaveProperty('clinicalIndication');
    expect(inserts(queries).filter((sql) => /insert into lab\.work_items\b/.test(sql))).toHaveLength(1);
    expect(queries.filter((sql) => /\bfor\s+(update|share|no key update|key share)\b/i.test(sql))).toEqual([]);
  });

  it('answers the acceptance guard refusal (23514) with 409 LAB_ORDER_NOT_CURRENT, keeping the SQLSTATE as its cause', async () => {
    const guard = Object.assign(new Error('Lab work item does not match the exact active EHR order version and actor context'),
      { code: '23514' });
    const { service } = harness([], guard);
    const refusal = await service.acceptEhrOrder(context, command(1)).catch((error: unknown) => error);
    expect(refusal).toMatchObject({ code: 'LAB_ORDER_NOT_CURRENT', status: 409 });
    expect((refusal as { getResponse?: () => unknown }).getResponse?.()).not.toMatch(/does not match/);
    expect((refusal as { cause?: unknown }).cause).toBe(guard);
  });

  // P4c (SPEC-FINAL §7.5): the guard refuses an order with a live route to
  // another facility's laboratory with the message LAB_REQUEST_ROUTED.
  it('answers the guard\'s LAB_REQUEST_ROUTED refusal with 409 LAB_REQUEST_ROUTED, as the EHR answers it', async () => {
    const guard = Object.assign(new Error('LAB_REQUEST_ROUTED'), { code: '23514' });
    const { service } = harness([], guard);
    const refusal = await service.acceptEhrOrder(context, command(1)).catch((error: unknown) => error);
    expect(refusal).toMatchObject({ code: 'LAB_REQUEST_ROUTED', status: 409 });
    expect((refusal as { cause?: unknown }).cause).toBe(guard);
  });
});

/**
 * Lab maps no SQLSTATE in its problem filter (fix/ehr-lab-handoff-resend):
 * acceptance maps its own three database refusals, those of the work-item
 * insert and its unique keys, with fixed details. Any other database error
 * reaches the filter unchanged and answers 500, as for every other Lab command.
 */
describe('LabWorkItemsService.acceptEhrOrder database refusals', () => {
  const secret = 'Key (source_ehr_order_id)=(30000000-0000-4000-8000-000000000001) for patient 50000000';
  const answer = (exception: unknown) => {
    const request = { correlationId: '01J5A2C3D4E5F6G7H8J9K0MNPQ', method: 'POST',
      route: { path: '/lab/work-items/accept-ehr-order' } } as unknown as HidRequest;
    const response = { status: jest.fn().mockReturnThis(), type: jest.fn().mockReturnThis(),
      json: jest.fn().mockReturnThis() } as unknown as Response;
    const host = { switchToHttp: () => ({ getRequest: () => request, getResponse: () => response }) } as unknown as ArgumentsHost;
    new ProblemDetailsFilter().catch(exception, host);
    return (response.json as jest.Mock).mock.calls[0]?.[0] as { status: number; code: string; detail: string };
  };

  beforeEach(() => {
    jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
    jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
  });
  afterEach(() => jest.restoreAllMocks());

  it.each([
    // lab.validate_work_item (0077) refuses the work item.
    ['the guard refusal (23514)', 409, 'LAB_ORDER_NOT_CURRENT',
      databaseError('23514', `Lab work item does not match the exact active EHR order version (${secret})`)],
    // Left after DatabaseService's one retry: Lab holds a work item for the order that the replay read cannot return.
    ['the unique conflict on the EHR order (23505)', 409, 'LAB_ORDER_ALREADY_ACCEPTED',
      uniqueViolation('work_items', 'work_items_source_ehr_order_id_key')],
    ['the unique conflict on the order\'s key (23505)', 409, 'LAB_ORDER_ALREADY_ACCEPTED',
      uniqueViolation('work_items', 'work_items_facility_id_accepted_by_idempotency_key_key')],
    // Row-level security refuses the insert: the actor has no database consent.
    ['the row-level security refusal (42501)', 403, 'LAB_ACCESS_DENIED',
      databaseError('42501', `new row violates row-level security policy (${secret})`)],
  ])('answers %s of the work-item insert with a fixed %i %s, keeping the error as its cause', async (_label, status, code, refusal) => {
    const { service, queries } = harness([], refusal);
    const problem = await service.acceptEhrOrder(context, command(1)).catch((error: unknown) => error);
    expect(problem).toBeInstanceOf(DomainProblem);
    expect(problem).toMatchObject({ status, code });
    expect((problem as DomainProblem).cause).toBe(refusal);
    expect(queries.filter((sql) => /insert into lab\.(work_item_requested_tests|work_item_events|outbox_events)\b/.test(sql)))
      .toEqual([]);
    const answered = answer(problem);
    expect(answered).toMatchObject({ status, code });
    expect(answered.detail).toBe((problem as DomainProblem).message);
    for (const text of [secret, refusal.message, (refusal as { code: string }).code, 'work_items']) {
      expect(JSON.stringify(answered)).not.toContain(text);
    }
  });

  it.each([
    // A refusal of a later statement is a defect of the command, not a verdict on the order: it stays 500.
    ['23514 of the requested-test insert (lab.validate_work_item_child)', /insert into lab\.work_item_requested_tests\b/,
      databaseError('23514', 'Lab work item child does not match its parent')],
    ['42501 of the outbox insert', /insert into lab\.outbox_events\b/,
      databaseError('42501', 'permission denied for table outbox_events')],
    ['23505 of another table', /insert into lab\.work_item_events\b/,
      uniqueViolation('work_item_events', 'work_item_events_work_item_id_event_version_key')],
  ])('passes %s on unchanged, so it answers 500', async (_label, statement, error) => {
    const { service } = harness([], undefined, { statement, error });
    await expect(service.acceptEhrOrder(context, command(1))).rejects.toBe(error);
    expect(answer(error)).toMatchObject({ status: 500, code: 'INTERNAL_ERROR' });
  });

  it.each(['23503', '23502', '22001', '22P02', '40001', '40P01', 'XX000', 'P0001'])(
    'passes database error %s of the work-item insert on unchanged, so it answers 500', async (code) => {
      const error = databaseError(code, `${secret} failed`);
      const { service } = harness([], error);
      await expect(service.acceptEhrOrder(context, command(1))).rejects.toBe(error);
      expect(answer(error)).toMatchObject({ status: 500, code: 'INTERNAL_ERROR' });
    });
});

/**
 * The work list answered the 200 oldest rows the member could read, done or
 * not, so a busy facility stopped seeing new work. Open work now comes first,
 * oldest first, and done work fills the rest, newest first. The database does
 * the ordering (checked against Postgres 16 with every open and done state, and
 * with over 1,000 work items as the restricted Lab login within lab-api's
 * 15-second limit: services/ehr-api/scripts/lab-work-list-runtime-checks.mjs);
 * these tests hold the query to that rule and to its cost, and the service to
 * answering exactly what the query returns.
 */
describe('LabWorkItemsService.list order: open work first', () => {
  // Only the clock is fixed (Lagos 20 Nov 2026, 00:30): the list's window starts on 22 Aug 2026 (Q123 A).
  beforeEach(() => jest.useFakeTimers({ now: new Date('2026-11-19T23:30:00Z'), doNotFake: ['hrtime', 'nextTick',
    'performance', 'queueMicrotask', 'setImmediate', 'clearImmediate', 'setInterval', 'clearInterval', 'setTimeout',
    'clearTimeout'] }));
  afterEach(() => jest.useRealTimers());
  const RECEIVES = 'select lab.order_route_receives_here() as receives, lab.order_routes_here() as routes_here';
  const row = (n: number, open_work = true) => ({ id: `61000000-0000-4000-8000-${String(n).padStart(12, '0')}`, patient_id: patientId,
    facility_id: facilityId, ordering_facility_id: facilityId, source_ehr_order_id: orderId, source_ehr_order_version: '1',
    source_encounter_id: '70000000-0000-4000-8000-000000000001', status: 'accepted', priority: 'routine', accepted_by: accountId,
    accepted_at: new Date(Date.UTC(2026, 0, 1, 0, n)), row_version: '1', created_at: new Date(Date.UTC(2026, 0, 1, 0, n)),
    order_route_id: null, test_name: `Test ${n}`, accession_id: null, accession_number: null, open_work, withdrawn: false,
    specimen_statuses: null, clinical_indication: null as string | null });
  const build = (rows: ReturnType<typeof row>[]) => {
    const statements: string[] = [];
    const workListValues: unknown[][] = [];
    const client = { query: jest.fn(async (sql: string, values: unknown[] = []) => {
      statements.push(sql);
      if (sql === WORK_LIST_QUERY || sql === WORK_ITEM_BY_ACCESSION_QUERY) { workListValues.push(values); return { rows }; }
      if (sql === RECEIVES) return { rows: [{ receives: null, routes_here: null }] };
      return { rows: [] };
    }) } as unknown as PoolClient;
    const database = { withTransaction: async <T>(_c: DataAccessContext, fn: (c: PoolClient) => Promise<T>) => fn(client),
      query: jest.fn(async () => ({ rows: [{ orders: false, work: false }] })) } as unknown as DatabaseService;
    const identity = { authorize: jest.fn() } as unknown as IdentityService;
    const audit = { recordWithClient: jest.fn().mockResolvedValue(undefined) };
    const service = new LabWorkItemsService(database, identity, audit as unknown as AuditService,
      new LabOrderRouteAccess(identity), new LabOrderRouteCards(database));
    return { service, statements, workListValues, audit };
  };
  const reader = { ...context, actor: { ...context.actor, permissions: ['lab.work-item.read'] } };
  const flat = WORK_LIST_QUERY.replace(/\s+/g, ' ');
  const cut = flat.indexOf(' limit 200)');
  const ORDER = (q: string) => `${q}.open_work desc,case when ${q}.open_work then ${q}.accepted_at end asc,`
    + `case when ${q}.open_work then null else ${q}.accepted_at end desc,case when ${q}.open_work then ${q}.id end asc,`
    + `case when ${q}.open_work then null else ${q}.id end desc`;

  it('asks for open work oldest first, then done work newest first, 200 rows in all', () => {
    // The 200 rows are chosen in that order, and answered in it.
    expect(cut).toBeGreaterThan(0);
    expect(flat.slice(0, cut)).toMatch(new RegExp(`order by ${literal(ORDER('x'))}$`));
    expect(flat.endsWith(`order by ${ORDER('w')}`)).toBe(true);
    expect(flat.match(/ limit /g)).toHaveLength(1);
    expect(WORK_LIST_QUERY).not.toMatch(/order by w\.accepted_at asc,w\.id asc/);
  });

  it('reaches open work of any age and done work received from the Lagos midnight of $2 (Q123 A), before the order and limit', () => {
    // The window applies to the 200 rows chosen, after open_work is worked out and before the order and the limit.
    expect(flat.slice(0, cut)).toContain(" group by w.id) x where x.open_work or x.accepted_at >= "
      + "($2::date::timestamp at time zone 'Africa/Lagos') order by ");
    expect(flat.match(/\$2/g)).toHaveLength(1);
    expect(flat.match(/\$\d/g)!.every((p) => p === '$1' || p === '$2')).toBe(true);
  });

  it('counts work as done only when every requested test has a released, current, valid result, or one withdrawn with no other work', () => {
    // A work item is open unless every requested test it has is among the finished ones; with no requested test
    // the one row of the left join has none, so it is open.
    expect(flat).toContain('not bool_and(d.requested_test_id is not null) as open_work, '
      + 'bool_and(d.requested_test_id is not null) and bool_or(d.withdrawn) as withdrawn from lab.work_items w '
      + 'left join lab.work_item_requested_tests t on t.work_item_id=w.id left join finished_tests d on d.requested_test_id=t.id');
    // Released: a release of the result's current version, the result's execution naming the test...
    expect(flat).toContain('select e.requested_test_id from lab.result_releases rel '
      + 'join lab.results r on r.id=rel.result_id and r.current_version=rel.result_version join lab.test_executions e on e.id=r.execution_id');
    // ...and no version of it withdrawn.
    expect(flat).toContain('from lab.result_invalidations i join lab.results r on r.id=i.result_id join lab.test_executions e on e.id=r.execution_id');
    expect(flat).toContain('and not exists(select 1 from withdrawn_results v where v.id=r.id)');
    // A withdrawn result finishes its test unless the test has a released one, or another sample of it still has work.
    expect(flat).toContain("select v.requested_test_id,true from withdrawn_results v "
      + 'where not exists(select 1 from released_tests d where d.requested_test_id=v.requested_test_id) '
      + "and not exists(select 1 from lab.specimens s where s.accession_id=v.accession_id and s.status in ('required','collected','received') "
      + 'and not exists(select 1 from withdrawn_results o where o.specimen_id=s.id))');
  });

  it('reads each Lab table once, and the accession and specimens only for the 200 rows answered', () => {
    // Every row read from a Lab table pays its own row-level security check (the member's consent check, over a
    // millisecond each), so a table read again for each work item multiplies the cost: the first open-first query
    // read the requested tests twice and the accession and specimens again for each work item, and timed out at
    // about 1,000 work items under lab-api's 15-second limit.
    const reads = (table: string) => flat.match(new RegExp(`\\blab\\.${table}\\b`, 'g'))?.length ?? 0;
    for (const table of ['work_items', 'work_item_requested_tests', 'result_releases', 'result_invalidations', 'accessions']) {
      expect([table, reads(table)]).toEqual([table, 1]);
    }
    // The result, execution and specimens of a withdrawal are read for it alone, starting from the withdrawals.
    for (const table of ['results', 'test_executions', 'specimens']) expect([table, reads(table)]).toEqual([table, 2]);
    // The withdrawn and the released results are worked out once for the whole list, never once per work item...
    expect(flat).toMatch(/^with withdrawn_results as materialized \(.*\), released_tests as materialized \(.*\), finished_tests as materialized \(/);
    // ...and the accession and specimens are read after the 200 rows are chosen.
    expect(flat.indexOf('lab.accessions')).toBeGreaterThan(cut);
    expect(flat.lastIndexOf('lab.specimens')).toBeGreaterThan(cut);
    // Every read stays within the session's facility, as row-level security already requires.
    for (const test of ['i.facility_id=$1::uuid', 'rel.facility_id=$1::uuid', 'e.facility_id=$1::uuid', 'w.facility_id=$1::uuid']) {
      expect(flat).toContain(test);
    }
  });

  it('list says withdrawn only of a work item closed by a withdrawn result', async () => {
    const { service } = build([row(1), { ...row(2, false), withdrawn: true }, row(3, false)]);
    const answer = await service.list(reader);
    expect(answer.items.map((item) => [item.openWork, (item as { withdrawn?: unknown }).withdrawn]))
      .toEqual([[true, undefined], [false, true], [false, undefined]]);
  });

  describe('by accession number (the number on the tube and the slip)', () => {
    const byNumber = WORK_ITEM_BY_ACCESSION_QUERY.replace(/\s+/g, ' ');

    it('answers the one work item in the list\'s shape, whatever its age, asking with the number trimmed and in capitals', async () => {
      const { service, workListValues, statements } = build([row(1, false)]);
      const answer = await service.list(reader, ' lab-20260101-0000000042 ');
      expect(workListValues).toEqual([[facilityId, 'LAB-20260101-0000000042']]);
      expect(statements).toContain(WORK_ITEM_BY_ACCESSION_QUERY);
      expect(statements).not.toContain(WORK_LIST_QUERY);
      const whole = await build([row(1, false)]).service.list(reader);
      expect(answer).toEqual(whole);
      // No window and no 200-row limit; the same finished rule; bound to the session's facility.
      expect(byNumber).not.toMatch(/accepted_at >=|limit 200/);
      expect(byNumber).toContain('w.id=(select a.work_item_id from lab.accessions a where a.facility_id=$1::uuid and a.accession_number=$2)');
      expect(byNumber).toContain('finished_tests as materialized');
    });

    it('answers an empty list for a number it has not, and refuses one that is no number with 400 before any read', async () => {
      const { service, statements } = build([]);
      expect((await service.list(reader, 'LAB-20260101-0000000043')).items).toEqual([]);
      const before = statements.length;
      for (const text of ['', '   ', 'LAB 1; select', 'x'.repeat(65)]) {
        await expect(service.list(reader, text)).rejects.toMatchObject({ status: 400, code: 'INVALID_ACCESSION_NUMBER' });
      }
      await expect(service.list(reader, ['A', 'B'] as never)).rejects.toMatchObject({ status: 400 });
      expect(statements).toHaveLength(before);
      await expect(service.list({ ...reader, actor: { ...reader.actor, permissions: [] } }, 'LAB-20260101-0000000042'))
        .rejects.toMatchObject({ status: 403, code: 'LAB_WORK_ITEM_ACCESS_DENIED' });
    });

    it('is a query of the work list\'s own route', async () => {
      const list = jest.fn().mockResolvedValue({ items: [] });
      const controller = new LabWorkItemsController({ list } as never);
      const request = { correlationId: context.correlationId, facilityId, actor: context.actor, method: 'GET',
        header: (name: string) => ({ authorization: 'Bearer x', 'x-purpose-of-use': 'direct-care' } as Record<string, string>)[name] } as never;
      await controller.list(request, 'LAB-20260101-0000000042');
      await controller.list(request);
      expect(list.mock.calls.map((call) => call[1])).toEqual(['LAB-20260101-0000000042', undefined]);
    });
  });

  it('works the window\'s first day out on each request, so a running service moves on at the Lagos midnight', async () => {
    jest.setSystemTime(new Date('2026-11-19T22:30:00Z'));
    const { service, workListValues } = build([]);
    const before = await service.list(reader);
    jest.setSystemTime(new Date('2026-11-19T23:30:00Z'));
    const after = await service.list(reader);
    expect([before.since, after.since]).toEqual(['2026-08-21', '2026-08-22']);
    expect(workListValues).toEqual([[facilityId, '2026-08-21'], [facilityId, '2026-08-22']]);
  });

  it('answers what the query returns, in its order and shape: 250 items with 30 open answers all 30 first', async () => {
    // What Postgres answers for 250 work items of which 30 are open (indexes 0-9, 120-129, 240-249):
    // the 30 open oldest first, then the 170 newest done.
    const openRows = [...Array.from({ length: 10 }, (_, i) => i), ...Array.from({ length: 10 }, (_, i) => 120 + i),
      ...Array.from({ length: 10 }, (_, i) => 240 + i)].map((n) => row(n));
    const doneRows = Array.from({ length: 250 }, (_, i) => i).filter((i) => !(i < 10 || (i >= 120 && i < 130) || i >= 240))
      .reverse().slice(0, 170).map((n) => row(n, false));
    const { service, statements, workListValues, audit } = build([...openRows, ...doneRows]);
    const answer = await service.list(reader);
    expect(answer.items).toHaveLength(200);
    expect(answer.items.slice(0, 30).map((item) => item.id)).toEqual(openRows.map((r) => r.id));
    expect(answer.items.slice(30).map((item) => item.id)).toEqual(doneRows.map((r) => r.id));
    // The newest open work (which the old query left out once 200 older rows existed) is answered.
    expect(answer.items.map((item) => item.id)).toContain(row(249).id);
    // One work-list read, bound to the session's own facility and the window's first day (Q123 A); the items'
    // shape is as before, and the answer says where the window starts.
    expect(statements.filter((sql) => sql.includes('from lab.work_items w'))).toEqual([WORK_LIST_QUERY]);
    expect(workListValues).toEqual([[facilityId, '2026-08-22']]);
    expect(answer.since).toBe('2026-08-22');
    expect(Object.keys(answer.items[0]!)).toEqual(['id', 'patientId', 'facilityId', 'sourceEhrOrderVersion', 'status',
      'priority', 'acceptedAt', 'version', 'sourceEhrOrderId', 'requestGroupId', 'testName', 'accessionId', 'accessionNumber',
      'specimenStatuses', 'openWork', 'clinicalIndication']);
    expect(Object.keys(answer)).toEqual(['items', 'since', 'crossFacilityOrders', 'crossFacilityWork']);
    // Same-facility rows name no patient on the list, as before: no audit row.
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  });

  // The list worked out open_work only to order itself and never said it, so the website could not tell finished work
  // from work waiting for a test, and nothing ever reached its Done stage (lab-flow step 10).
  it('list answers openWork from open_work', async () => {
    // The answered rows carry the open_work the 200 were chosen by, and each item says it.
    expect(flat.slice(cut)).toMatch(/^ limit 200\) select .*\ba\.accession_number,w\.open_work,w\.withdrawn,array_remove\(.* from shown w /);
    const { service } = build([row(1), row(2, false)]);
    const answer = await service.list(reader);
    expect(answer.items.map((item) => [item.id, (item as { openWork?: unknown }).openWork]))
      .toEqual([[row(1).id, true], [row(2).id, false]]);
  });

  // Lab saw only the test, priority and sample number, and asked the scientist to type 'Why the test' again, though the
  // doctor's clinical information was stored on the work item (local full-visit rehearsal, 11 Nov).
  it('list answers clinicalIndication from clinical_indication, and null when the request had none', async () => {
    // The 200 rows are chosen with the column, and the answered rows carry it.
    expect(flat.slice(0, cut)).toMatch(/select w\.id,.*,w\.test_name,w\.clinical_indication, not bool_and\(/);
    expect(flat.slice(cut)).toMatch(/^ limit 200\) select .*,w\.test_name,w\.clinical_indication, a\.id::text as accession_id,/);
    expect(flat).toMatch(/ group by w\.id,.*,w\.test_name,w\.clinical_indication,w\.open_work,w\.withdrawn,a\.id,a\.accession_number order by /);
    const said = 'Fever 3 days, 38.6 °C. No antimalarial taken yet.';
    const { service, audit } = build([{ ...row(1), clinical_indication: said }, row(2, false)]);
    const answer = await service.list(reader);
    expect(answer.items.map((item) => [item.id, (item as { clinicalIndication?: unknown }).clinicalIndication]))
      .toEqual([[row(1).id, said], [row(2).id, null]]);
    // Read under the same row-level security as the rest of the row: no new statement and no audit row.
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  });
});

/**
 * GET /api/v1/lab/work-items/:id answers the request's clinical information on
 * a same-facility work item the member may read, from the same row-level
 * secured read; never on a route-backed one (its route's detail, C8, gives it
 * while the route allows a read).
 */
describe('LabWorkItemsService.get: clinicalIndication', () => {
  const said = 'Fever 3 days, 38.6 °C. No antimalarial taken yet.';
  const routeId = 'b0000000-0000-4000-8000-000000000001';
  const item = (fields: Record<string, unknown> = {}) => ({ id: workItemId, patient_id: patientId, facility_id: facilityId,
    ordering_facility_id: facilityId, source_ehr_order_id: orderId, source_ehr_order_version: '1',
    source_encounter_id: '70000000-0000-4000-8000-000000000001', status: 'accepted', priority: 'routine', accepted_by: accountId,
    accepted_at: new Date('2026-10-01T09:00:01Z'), row_version: '1', created_at: new Date('2026-10-01T09:00:01Z'),
    order_route_id: null, clinical_indication: said, ...fields });
  /** The row row-level security shows (none when it hides it), C11's outcome and Identity's decision. */
  const build = (rows: ReturnType<typeof item>[], outcome: { outcome: string; route_id: string | null },
    allowed = true) => {
    const statements: string[] = [];
    const client = { query: jest.fn(async (sql: string) => {
      statements.push(sql);
      if (sql.includes('lab.order_route_access_for')) return { rows: [{ work_item_id: workItemId, ...outcome }] };
      if (/from lab\.work_items where id=\$1/.test(sql)) return { rows };
      return { rows: [] };
    }) } as unknown as PoolClient;
    const database = { withTransaction: async <T>(_c: DataAccessContext, fn: (c: PoolClient) => Promise<T>) => fn(client),
      query: jest.fn().mockRejectedValue(new Error('no pool here')) } as unknown as DatabaseService;
    const identity = { authorize: jest.fn().mockResolvedValue({ allowed, breakGlass: false }) } as unknown as IdentityService;
    const audit = { recordWithClient: jest.fn().mockResolvedValue(undefined) };
    const service = new LabWorkItemsService(database, identity, audit as unknown as AuditService,
      new LabOrderRouteAccess(identity), new LabOrderRouteCards(database));
    return { service, statements, audit };
  };
  const reader = { ...context, actor: { ...context.actor, permissions: ['lab.work-item.read'] } };

  it('answers the clinical information of a same-facility work item the member may read', async () => {
    const { service, statements, audit } = build([item()], { outcome: 'none', route_id: null });
    const answer = await service.get(reader, workItemId);
    expect(answer).toMatchObject({ id: workItemId, sourceEhrOrderId: orderId, clinicalIndication: said });
    // One read of the row, which selects the column; its audit row is as before.
    const reads = statements.filter((sql) => /from lab\.work_items\b/.test(sql));
    expect(reads).toHaveLength(1);
    expect(reads[0]).toMatch(/,clinical_indication from lab\.work_items where id=\$1$/);
    expect(audit.recordWithClient).toHaveBeenCalledTimes(1);
    expect(JSON.stringify(audit.recordWithClient.mock.calls)).not.toContain(said);
  });

  it('answers null when the request had no clinical information', async () => {
    const { service } = build([item({ clinical_indication: null })], { outcome: 'none', route_id: null });
    await expect(service.get(reader, workItemId)).resolves.toMatchObject({ clinicalIndication: null });
  });

  it('leaves it out of a route-backed work item', async () => {
    const { service } = build([item({ order_route_id: routeId, ordering_facility_id: routeId })],
      { outcome: 'allowed', route_id: routeId });
    const answer = await service.get(reader, workItemId);
    expect(answer).toMatchObject({ id: workItemId });
    expect(answer).not.toHaveProperty('clinicalIndication');
    expect(JSON.stringify(answer)).not.toContain(said);
  });

  it('gives no clinical information to a member who may not read the work item', async () => {
    // Identity refuses the consent check: 403, as before.
    const refused = build([item()], { outcome: 'none', route_id: null }, false);
    await expect(refused.service.get(reader, workItemId)).rejects.toMatchObject({ status: 403,
      code: 'LAB_WORK_ITEM_ACCESS_DENIED' });
    // Row-level security hides the row: 404, as before.
    const hidden = build([], { outcome: 'none', route_id: null });
    const problem = await hidden.service.get(reader, workItemId).catch((error: unknown) => error);
    expect(problem).toMatchObject({ status: 404, code: 'LAB_WORK_ITEM_NOT_FOUND' });
    expect(JSON.stringify(problem)).not.toContain(said);
  });
});

/** A literal for a regular expression. */
function literal(text: string): string {
  return text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

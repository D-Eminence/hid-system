import type { PoolClient } from 'pg';
import type { AuditService } from '../audit/audit.service';
import type { DataAccessContext } from '../common/request-context';
import type { DatabaseService } from '../database/database.service';
import type { IdentityService } from '../identity/identity.service';
import { LAB_WORK_ITEM_BILLS_SQL, labBillField, labWorkItemBills, type LabWorkItemBill } from './lab-work-item-bills';
import { LabWorkItemsService, WORK_LIST_QUERY } from './lab-work-items.service';
import { LabOrderRouteAccess } from './order-route-access';
import { LabOrderRouteCards } from './order-route-cards';

// BILL-1, owner decision 3A (2 Dec): the lab takes payment for the tests it runs, so a lab work item carries the
// bill badge pharmacy-api's work items already carry (commercial.work_item_bills, 0159), read in a savepoint so
// that billing never fails the work list. The badge names no patient.
const facilityId = '10000000-0000-4000-8000-000000000001';
const patientId = '50000000-0000-4000-8000-000000000001';
const id = (n: number) => `61000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const badge = (n: number): LabWorkItemBill => ({ billId: `b0000000-0000-4000-8000-${String(n).padStart(12, '0')}`,
  status: 'open', dueKobo: 250000, pendingCheckKobo: 0, dispensingReversed: false, refundDueKobo: 0, deferred: null,
  receiptNumber: null });
const context = { correlationId: 'lab-bill-correlation', facilityId, membershipId: '40000000-0000-4000-8000-000000000001',
  purposeOfUse: 'direct-care', actor: { id: 'actor', subject: 'staff:lab', accountId: '20000000-0000-4000-8000-000000000001',
    roles: ['lab'], permissions: ['lab.work-item.read'], facilityIds: [facilityId], facilities: [],
    authenticationMethod: 'local' } } satisfies DataAccessContext;

type Answer = { rows: unknown[] } | Error;
function client(answers: (sql: string, values: unknown[]) => Answer | undefined) {
  const statements: string[] = [];
  const values: unknown[][] = [];
  const query = jest.fn(async (sql: string, bound: unknown[] = []) => {
    statements.push(sql); values.push(bound);
    const answer = answers(sql, bound) ?? { rows: [] };
    if (answer instanceof Error) throw answer;
    return answer;
  });
  return { client: { query } as unknown as PoolClient, statements, values };
}

describe('labWorkItemBills: the bill badges, in a savepoint', () => {
  it('reads nothing for no work items', async () => {
    const { client: c, statements } = client(() => undefined);
    await expect(labWorkItemBills(c, [])).resolves.toEqual(new Map());
    expect(statements).toEqual([]);
  });

  it('answers each badge by work item, in its own savepoint', async () => {
    const { client: c, statements, values } = client((sql) => (sql === LAB_WORK_ITEM_BILLS_SQL
      ? { rows: [{ work_item_id: id(1), bill: badge(1) }] } : undefined));
    const answer = await labWorkItemBills(c, [id(1), id(2)]);
    expect([...answer]).toEqual([[id(1), badge(1)]]);
    expect(statements).toEqual(['savepoint lab_work_item_bills', LAB_WORK_ITEM_BILLS_SQL, 'release savepoint lab_work_item_bills']);
    expect(values[1]).toEqual([[id(1), id(2)]]);
    expect(LAB_WORK_ITEM_BILLS_SQL).toBe(
      "select work_item_id::text as work_item_id, bill from commercial.work_item_bills('lab', $1::uuid[])");
  });

  it('answers no badge at all when the read fails, and rolls back only its savepoint', async () => {
    const refused = Object.assign(new Error('BILLING_NOT_ALLOWED'), { code: 'HB403' });
    const { client: c, statements } = client((sql) => (sql === LAB_WORK_ITEM_BILLS_SQL ? refused : undefined));
    await expect(labWorkItemBills(c, [id(1)])).resolves.toEqual(new Map());
    expect(statements).toEqual(['savepoint lab_work_item_bills', LAB_WORK_ITEM_BILLS_SQL,
      'rollback to savepoint lab_work_item_bills']);
  });

  it('asks for at most 200, the bound commercial.work_item_bills keeps', async () => {
    const { client: c, values } = client(() => undefined);
    await labWorkItemBills(c, Array.from({ length: 205 }, (_, n) => id(n)));
    expect((values[1]?.[0] as string[]).length).toBe(200);
  });

  it('gives the field only when there is a badge', () => {
    expect(labBillField(badge(1))).toEqual({ bill: badge(1) });
    expect(labBillField(undefined)).toEqual({});
  });
});

describe('the work list and the work item carry their bill badge', () => {
  const RECEIVES = 'select lab.order_route_receives_here() as receives, lab.order_routes_here() as routes_here';
  const row = (n: number) => ({ id: id(n), patient_id: patientId, facility_id: facilityId, ordering_facility_id: facilityId,
    source_ehr_order_id: `30000000-0000-4000-8000-${String(n).padStart(12, '0')}`, source_ehr_order_version: '1',
    source_encounter_id: '70000000-0000-4000-8000-000000000001', status: 'accepted', priority: 'routine',
    accepted_by: context.actor.accountId, accepted_at: new Date(Date.UTC(2026, 0, 1, 0, n)), row_version: '1',
    created_at: new Date(Date.UTC(2026, 0, 1, 0, n)), order_route_id: null, test_name: `Test ${n}`, accession_id: null,
    accession_number: null, open_work: true, specimen_statuses: null, clinical_indication: null as string | null });
  const service = (answers: (sql: string) => Answer | undefined) => {
    const c = client((sql) => answers(sql));
    const database = { withTransaction: async <T>(_c: DataAccessContext, fn: (pc: PoolClient) => Promise<T>) => fn(c.client),
      query: jest.fn(async () => ({ rows: [{ orders: false, work: false }] })) } as unknown as DatabaseService;
    const identity = { authorize: jest.fn().mockResolvedValue({ allowed: true, breakGlass: false }) } as unknown as IdentityService;
    const audit = { recordWithClient: jest.fn().mockResolvedValue(undefined) };
    return { ...c, audit, service: new LabWorkItemsService(database, identity, audit as unknown as AuditService,
      new LabOrderRouteAccess(identity), new LabOrderRouteCards(database)) };
  };

  it('the list: a row with a badge carries it, a row without carries no bill field', async () => {
    const h = service((sql) => (sql === WORK_LIST_QUERY ? { rows: [row(1), row(2)] }
      : sql === LAB_WORK_ITEM_BILLS_SQL ? { rows: [{ work_item_id: id(2), bill: badge(2) }] }
        : sql === RECEIVES ? { rows: [{ receives: null, routes_here: null }] } : undefined));
    const answer = await h.service.list(context);
    expect(answer.items[0]).not.toHaveProperty('bill');
    expect(answer.items[1]).toMatchObject({ id: id(2), bill: badge(2) });
    // One read for the whole page, of every row's id; it writes no audit row (the badge names no patient).
    expect(h.statements.filter((sql) => sql === LAB_WORK_ITEM_BILLS_SQL)).toHaveLength(1);
    expect(h.values[h.statements.indexOf(LAB_WORK_ITEM_BILLS_SQL)]).toEqual([[id(1), id(2)]]);
    expect(h.audit.recordWithClient).not.toHaveBeenCalled();
  });

  it('the list still answers every row, with no badge, when billing cannot be read', async () => {
    const h = service((sql) => (sql === WORK_LIST_QUERY ? { rows: [row(1)] }
      : sql === LAB_WORK_ITEM_BILLS_SQL ? Object.assign(new Error('function commercial.work_item_bills does not exist'),
        { code: '42883' }) : undefined));
    const answer = await h.service.list(context);
    expect(answer.items.map((item) => item.id)).toEqual([id(1)]);
    expect(answer.items[0]).not.toHaveProperty('bill');
    expect(h.statements).toContain('rollback to savepoint lab_work_item_bills');
  });

  it('the work item: its badge, read after the row and its audit row', async () => {
    const h = service((sql) => (/from lab\.work_items where id=\$1/.test(sql) ? { rows: [row(1)] }
      : sql === LAB_WORK_ITEM_BILLS_SQL ? { rows: [{ work_item_id: id(1), bill: badge(1) }] } : undefined));
    const answer = await h.service.get(context, id(1));
    expect(answer).toMatchObject({ id: id(1), bill: badge(1) });
    expect(h.values[h.statements.indexOf(LAB_WORK_ITEM_BILLS_SQL)]).toEqual([[id(1)]]);
    const auditAt = Math.max(...h.audit.recordWithClient.mock.invocationCallOrder);
    const billAt = (h.client.query as unknown as jest.Mock).mock.invocationCallOrder[h.statements.indexOf(LAB_WORK_ITEM_BILLS_SQL)]!;
    expect(auditAt).toBeLessThan(billAt);
  });

  it('the work item: no bill field without a badge', async () => {
    const h = service((sql) => (/from lab\.work_items where id=\$1/.test(sql) ? { rows: [row(1)] } : undefined));
    await expect(h.service.get(context, id(1))).resolves.not.toHaveProperty('bill');
  });
});

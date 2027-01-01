import { PATH_METADATA } from '@nestjs/common/constants';
import { createHmac } from 'node:crypto';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext, HidRequest } from '../common/request-context';
import type { DatabaseService, TransactionOptions } from '../database/database.service';
import { CommercialController } from './commercial.controller';
import { AUDIT_REFUSAL_SQL, CommercialService, SWITCHED_ON_SQL, type CommercialSwitches } from './commercial.service';
import { OnlinePaymentService } from './online-payment.service';

// The isolation each billing route's transaction asks for: REPEATABLE READ for GET /commercial/outstanding, whose
// database function takes several statements that must agree, and none for every other route and for a refusal's audit
// row. Fictional identifiers only.
const facilityId = '123e4567-e89b-42d3-a456-426614174002';
const membershipId = '123e4567-e89b-42d3-a456-426614174004';
const id = '123e4567-e89b-42d3-a456-426614174151';
const otherId = '123e4567-e89b-42d3-a456-426614174161';
const key = 'billing-isolation-key-0001';
const purpose = 'healthcare-operations';

const EVERY_CODE = ['billing.settings.manage', 'billing.catalogue.read', 'billing.catalogue.manage', 'billing.bill.read',
  'billing.bill.create', 'billing.bill.adjust', 'billing.bill.defer', 'billing.payment.record', 'billing.payment.confirm',
  'billing.payment.void', 'billing.report.read', 'billing.shift.own', 'billing.shift.manage', 'pharmacy.walk-in.create'];

function request(permissions: readonly string[] = EVERY_CODE) {
  const headers: Record<string, string | undefined> = { 'x-purpose-of-use': purpose };
  return {
    correlationId: 'correlation-190190', facilityId, method: 'GET',
    header: (name: string) => headers[name.toLowerCase()],
    actor: { id: 'a', subject: 'staff:test', accountId: 'a', authenticationMethod: 'local', roles: ['billing_officer'],
      permissions, facilityIds: [facilityId], facilities: [],
      facility: { id: facilityId, membershipId, organizationId: facilityId, name: 'Test', roles: ['billing_officer'],
        permissions, isPrimary: true } },
  } as unknown as HidRequest;
}

interface Transaction { options: TransactionOptions | undefined; statements: string[] }
/** A database that keeps the options and statements of each transaction; a billing call answers, or throws, `answer`. */
function controller(answer: unknown = { bill: { id }, dueKobo: 1000, number: 'B-000001' }) {
  const transactions: Transaction[] = [];
  const database = {
    withTransaction: jest.fn(async (_context: DataAccessContext, operation: (client: unknown) => Promise<unknown>,
      options?: TransactionOptions) => {
      const transaction: Transaction = { options, statements: [] };
      transactions.push(transaction);
      return operation({
        query: async (sql: string) => {
          transaction.statements.push(sql);
          if (sql === SWITCHED_ON_SQL) return { rows: [{ switched_on: true }] };
          if (sql === AUDIT_REFUSAL_SQL) return { rows: [{}] };
          if (answer instanceof Error) throw answer;
          return { rows: [{ answer }] };
        },
      });
    }),
  } as unknown as DatabaseService;
  const switches: CommercialSwitches = { billingEnabled: true, payBeforeAvailable: false, onlineAvailable: true };
  const service = new CommercialService(database, switches);
  const http = jest.fn(async (url: string) => ({ ok: true, status: 200, json: async () => (url.includes('/verify/')
    ? { data: { status: 'success', currency: 'NGN', amount: 1000 } }
    : { status: true, data: { authorization_url: 'https://pay.example.invalid/x' } }) }));
  const online = new OnlinePaymentService(service, database, { secretFor: async () => 'test-secret' }, http as never);
  return { transactions, routes: new CommercialController(service, online) };
}

type Routes = CommercialController;
const charge = { event: 'charge.success', data: { reference: 'hid-test', metadata: { facilityId, billId: id } } };
const signature = createHmac('sha512', 'test-secret').update(JSON.stringify(charge)).digest('hex');
/** One valid call of every route but outstanding. */
const OTHER_ROUTES: Readonly<Record<string, (routes: Routes) => unknown>> = {
  settings: (routes) => routes.settings(request()),
  putSettings: (routes) => routes.putSettings(request(), { expectedVersion: 1 }, key),
  catalogue: (routes) => routes.catalogue(request(), {}),
  unpriced: (routes) => routes.unpriced(request()),
  createItem: (routes) => routes.createItem(request(), {}, key),
  updateItem: (routes) => routes.updateItem(request(), id, { expectedVersion: 1 }, key),
  bills: (routes) => routes.bills(request(), {}),
  summary: (routes) => routes.summary(request(), {}),
  createBill: (routes) => routes.createBill(request(), { purpose }, key),
  bill: (routes) => routes.bill(request(), id),
  addLine: (routes) => routes.addLine(request(), id, { purpose }, key),
  cancelLine: (routes) => routes.cancelLine(request(), id, otherId, { purpose, reason: 'Wrong test' }, key),
  pay: (routes) => routes.pay(request(), id, { purpose }, key),
  confirm: (routes) => routes.confirm(request(), id, otherId, { purpose }, key),
  voidPayment: (routes) => routes.voidPayment(request(), id, otherId, { purpose, reason: 'Wrong amount' }, key),
  cancelCover: (routes) => routes.cancelCover(request(), id, otherId, { purpose, reason: 'Withdrawn' }, key),
  defer: (routes) => routes.defer(request(), id, { purpose, reason: 'emergency' }, key),
  attach: (routes) => routes.attach(request(), id, { purpose, healthId: 'HID-TEST22' }, key),
  setPayer: (routes) => routes.setPayer(request(), id, { purpose, kind: 'patient' }, key),
  voidBill: (routes) => routes.voidBill(request(), id, { purpose, reason: 'Wrong patient' }, key),
  receipt: (routes) => routes.receipt(request(), id, {}),
  onlineLink: (routes) => routes.onlineLink(request(), id, { purpose, amountKobo: 1000 }, key),
  webhook: (routes) => routes.webhook(charge, signature),
  receivables: (routes) => routes.receivables(request(), {}),
  current: (routes) => routes.current(request(), {}),
  days: (routes) => routes.days(request(), {}),
  openDay: (routes) => routes.openDay(request(), { openingCashKobo: 0 }, key),
  closeDay: (routes) => routes.closeDay(request(), id, { countedCashKobo: 0, expectedVersion: 1 }, key),
};

describe('the isolation of the billing routes\' transactions', () => {
  it('GET /commercial/outstanding runs its one transaction at REPEATABLE READ', async () => {
    const { routes, transactions } = controller();
    await routes.outstanding(request(), {});
    expect(transactions).toEqual([{ options: { isolationLevel: 'REPEATABLE READ' },
      statements: [SWITCHED_ON_SQL, 'select commercial.outstanding($1, $2) as answer'] }]);
  });

  it('every other route of the controller is called below', () => {
    const handlers = Object.getOwnPropertyNames(CommercialController.prototype).filter((name) => name !== 'constructor'
      && Reflect.hasMetadata(PATH_METADATA, (CommercialController.prototype as unknown as Record<string, object>)[name]!));
    expect(handlers.sort()).toEqual([...Object.keys(OTHER_ROUTES), 'outstanding'].sort());
  });

  it.each(Object.keys(OTHER_ROUTES))('%s asks for no isolation of its own', async (name) => {
    const { routes, transactions } = controller();
    await OTHER_ROUTES[name]!(routes);
    expect(transactions).toHaveLength(1);
    expect(transactions[0]?.options?.isolationLevel).toBeUndefined();
  });

  it('the audit row of a refused read of outstanding is written in a transaction without it', async () => {
    const { routes, transactions } = controller();
    await expect(routes.outstanding(request(['billing.bill.read']), {})).rejects.toMatchObject({ code: 'BILLING_NOT_ALLOWED' });
    expect(transactions.map((transaction) => transaction.statements)).toEqual([[AUDIT_REFUSAL_SQL]]);
    expect(transactions[0]?.options?.isolationLevel).toBeUndefined();
  });

  it('a read that stays cancelled (40001) is 503 BILLING_UNAVAILABLE: no refusal, and not run again here', async () => {
    const { routes, transactions } = controller(Object.assign(new Error('could not serialize access'), { code: '40001' }));
    const problem = await routes.outstanding(request(), {}).catch((error: unknown) => error) as DomainProblem;
    expect([problem.getStatus(), problem.code]).toEqual([503, 'BILLING_UNAVAILABLE']);
    // withTransaction decides whether it runs again; the service calls it once and audits no refusal.
    expect(transactions).toHaveLength(1);
  });
});

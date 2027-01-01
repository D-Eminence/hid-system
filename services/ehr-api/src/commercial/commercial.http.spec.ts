import { type ExecutionContext, type INestApplication, Logger, type MiddlewareConsumer, Module, type NestModule,
  RequestMethod } from '@nestjs/common';
import { METHOD_METADATA, PATH_METADATA, ROUTE_ARGS_METADATA } from '@nestjs/common/constants';
import { APP_GUARD } from '@nestjs/core';
import type { NestExpressApplication } from '@nestjs/platform-express';
import { Test } from '@nestjs/testing';
import { createHmac } from 'node:crypto';
import { CorrelationMiddleware } from '../common/correlation.middleware';
import { ProblemDetailsFilter } from '../common/problem';
import type { HidRequest } from '../common/request-context';
import { createValidationPipe } from '../common/validation-pipe';
import { DatabaseService } from '../database/database.service';
import { CommercialController } from './commercial.controller';
import { COMMERCIAL_SWITCHES, CommercialService, SWITCHED_ON_SQL } from './commercial.service';
import { OnlinePaymentService, PAYSTACK_FETCH, PAYSTACK_SECRETS } from './online-payment.service';

// Every billing route that takes a body, over HTTP with the real controller, services, problem filter and the global
// request validation main.ts installs (common/validation-pipe.ts). commercial.spec.ts calls the controller's methods,
// so it cannot see a body the validation refuses before the controller runs. Only the guard, the database and the
// calls to Paystack are fakes. Fictional identifiers only.
const facilityId = '123e4567-e89b-42d3-a456-426614174002';
const membershipId = '123e4567-e89b-42d3-a456-426614174004';
const billId = '123e4567-e89b-42d3-a456-426614174051';
const lineId = '123e4567-e89b-42d3-a456-426614174052';
const itemId = '123e4567-e89b-42d3-a456-426614174071';
const paymentId = '123e4567-e89b-42d3-a456-426614174061';
const coverId = '123e4567-e89b-42d3-a456-426614174062';
const shiftId = '123e4567-e89b-42d3-a456-426614174081';
const key = 'billing-http-spec-key-000001';
const paystackSecret = 'fictional-facility-secret';
const permissions = ['billing.settings.manage', 'billing.catalogue.manage', 'billing.bill.create', 'billing.bill.read',
  'billing.bill.adjust', 'billing.bill.defer', 'billing.payment.record', 'billing.payment.confirm',
  'billing.payment.void', 'billing.shift.own', 'pharmacy.walk-in.create'];
const purpose = 'healthcare-operations';

interface Route {
  handler: keyof CommercialController;
  method: 'POST' | 'PUT' | 'PATCH';
  path: string;
  body: Record<string, unknown>;
  status: number;
  /** The database function the body must reach, and its first arguments. */
  sql: string;
  values: unknown[];
}

const settings = { wherePaid: 'counter', methods: ['cash', 'pos'], payBefore: { pharmacy: false, lab: false },
  allowDeferredFor: ['emergency'], transferAccount: null, hmos: [{ name: 'Fictional HMO', active: true }], tills: [],
  dayCloseBy: 'cashier', receiptFooter: null, checkInChargeItemId: null };
const item = { kind: 'other', name: 'Fictional consultation', prices: { cashKobo: 500000, hmo: [] } };
const lines = [{ catalogueItemId: itemId, quantity: 2 }];
const webhook = { event: 'charge.success', data: { reference: 'hid-fictional-1', amount: 5000,
  metadata: { facilityId, billId } } };

const routes: Route[] = [
  { handler: 'putSettings', method: 'PUT', path: 'payment-settings', body: { ...settings, expectedVersion: 0 },
    status: 200, sql: 'commercial.settings_put', values: [settings, 0, false, true, key] },
  { handler: 'createItem', method: 'POST', path: 'catalogue-items', body: item, status: 201,
    sql: 'commercial.catalogue_create', values: [item, key] },
  { handler: 'updateItem', method: 'PATCH', path: `catalogue-items/${itemId}`,
    body: { prices: { cashKobo: 600000 }, expectedVersion: 1 }, status: 200, sql: 'commercial.catalogue_update',
    values: [itemId, { prices: { cashKobo: 600000 } }, 1, key] },
  { handler: 'createBill', method: 'POST', path: 'bills',
    body: { source: 'pharmacy', patient: { anonymous: true }, lines, purpose }, status: 201,
    sql: 'commercial.bill_create', values: [{ source: 'pharmacy', patient: { anonymous: true }, lines }, key] },
  { handler: 'addLine', method: 'POST', path: `bills/${billId}/lines`, body: { ...lines[0], expectedVersion: 1, purpose },
    status: 200, sql: 'commercial.bill_line_add', values: [billId, lines[0], 1, key] },
  { handler: 'cancelLine', method: 'POST', path: `bills/${billId}/lines/${lineId}/cancel`,
    body: { reason: 'Entered twice', expectedVersion: 2, purpose }, status: 200, sql: 'commercial.bill_line_cancel',
    values: [billId, lineId, 'Entered twice', 2, key] },
  { handler: 'pay', method: 'POST', path: `bills/${billId}/payments`,
    body: { method: 'cash', amountKobo: 150000, expectedVersion: 5, purpose }, status: 200,
    sql: 'commercial.payment_record', values: [billId, { method: 'cash', amountKobo: 150000 }, 5, key] },
  { handler: 'confirm', method: 'POST', path: `bills/${billId}/payments/${paymentId}/confirm`,
    body: { expectedVersion: 6, purpose }, status: 200, sql: 'commercial.payment_confirm',
    values: [billId, paymentId, 6, key] },
  { handler: 'voidPayment', method: 'POST', path: `bills/${billId}/payments/${paymentId}/void`,
    body: { reason: 'Refund: wrong amount', expectedVersion: 6, purpose }, status: 200, sql: 'commercial.payment_void',
    values: [billId, paymentId, 'Refund: wrong amount', 6, null, key] },
  { handler: 'voidPayment', method: 'POST', path: `bills/${billId}/payments/${paymentId}/void`,
    body: { reason: 'Refund: brought back', closeBill: true, expectedVersion: 6, purpose }, status: 200,
    sql: 'commercial.bill_void', values: [billId, paymentId, 'Refund: brought back', 6, null, key] },
  { handler: 'cancelCover', method: 'POST', path: `bills/${billId}/hmo-covers/${coverId}/cancel`,
    body: { reason: 'Cover was refused', expectedVersion: 7, purpose }, status: 200, sql: 'commercial.hmo_cover_cancel',
    values: [billId, coverId, 'Cover was refused', 7, key] },
  { handler: 'defer', method: 'POST', path: `bills/${billId}/defer`, body: { reason: 'emergency', note: 'Red', purpose },
    status: 200, sql: 'commercial.bill_defer', values: [billId, 'emergency', 'Red', key] },
  { handler: 'attach', method: 'POST', path: `bills/${billId}/patient`, body: { healthId: 'HID-TEST22', purpose },
    status: 200, sql: 'commercial.bill_attach_patient', values: [billId, 'HID-TEST22', key] },
  { handler: 'setPayer', method: 'POST', path: `bills/${billId}/payer`, body: { kind: 'patient', expectedVersion: 1, purpose },
    status: 200, sql: 'commercial.bill_payer_set', values: [billId, { kind: 'patient' }, 1, key] },
  { handler: 'voidBill', method: 'POST', path: `bills/${billId}/void`,
    body: { reason: 'Opened by mistake', expectedVersion: 1, purpose }, status: 200, sql: 'commercial.bill_void',
    values: [billId, 'Opened by mistake', 1, key] },
  { handler: 'onlineLink', method: 'POST', path: `bills/${billId}/online-payment-links`,
    body: { amountKobo: 5000, purpose }, status: 201, sql: 'commercial.bill_get', values: [billId] },
  { handler: 'webhook', method: 'POST', path: 'paystack/webhook', body: webhook, status: 200,
    sql: 'commercial.payment_record_online', values: [billId, 5000] },
  { handler: 'openDay', method: 'POST', path: 'shifts', body: { openingCashKobo: 100000 }, status: 201,
    sql: 'commercial.day_open', values: [null, 100000, key] },
  { handler: 'closeDay', method: 'POST', path: `shifts/${shiftId}/close`,
    body: { countedCashKobo: 250000, note: 'Counted twice', expectedVersion: 1 }, status: 200,
    sql: 'commercial.day_close', values: [shiftId, 250000, 'Counted twice', 1, key] },
];

/** Every handler of the controller that takes a body (Nest's metadata: parameter type 3 is the body). */
function handlersWithABody(): string[] {
  return Object.getOwnPropertyNames(CommercialController.prototype).filter((name) => Object.keys(
    Reflect.getMetadata(ROUTE_ARGS_METADATA, CommercialController, name) as object ?? {}).some((id) => id.startsWith('3:')));
}

const statements: { sql: string; values: unknown[] }[] = [];
const database = { withTransaction: jest.fn(async (_context: unknown, work: (client: unknown) => Promise<unknown>) =>
  work({ query: async (sql: string, values: unknown[] = []) => {
    statements.push({ sql, values });
    if (sql === SWITCHED_ON_SQL) return { rows: [{ switched_on: true }] };
    return { rows: [{ answer: { bill: { id: billId }, merged: false, dueKobo: 9000, number: 'B-000001' } }] };
  } })) };
const paystack = jest.fn(async (url: string) => ({ ok: true, status: 200, json: async () => (url.includes('/verify/')
  ? { data: { status: 'success', amount: 5000, currency: 'NGN' } }
  : { status: true, data: { authorization_url: 'https://paystack.example.invalid/pay' } }) }));
const actorGuard = { canActivate: (execution: ExecutionContext) => {
  const request = execution.switchToHttp().getRequest<HidRequest>();
  const facility = { id: facilityId, membershipId, organizationId: facilityId, name: 'Fictional Clinic', roles: ['admin'],
    permissions, isPrimary: true };
  request.facilityId = facilityId;
  request.actor = { id: 'staff:test', subject: 'staff:test', accountId: membershipId, roles: ['admin'], permissions,
    facilityIds: [facilityId], facilities: [facility], facility, authenticationMethod: 'local' };
  return true;
} };

@Module({
  controllers: [CommercialController],
  providers: [CommercialService, OnlinePaymentService,
    { provide: DatabaseService, useValue: database },
    { provide: COMMERCIAL_SWITCHES, useValue: { billingEnabled: true, payBeforeAvailable: false, onlineAvailable: true } },
    { provide: PAYSTACK_SECRETS, useValue: { secretFor: async () => paystackSecret } },
    { provide: PAYSTACK_FETCH, useValue: paystack },
    { provide: APP_GUARD, useFactory: () => actorGuard }],
})
class CommercialHttpModule implements NestModule {
  configure(consumer: MiddlewareConsumer): void {
    consumer.apply(CorrelationMiddleware).forRoutes('{*path}');
  }
}

describe('patient billing over HTTP: every route with a body, through the global request validation', () => {
  let app: INestApplication;
  let base: string;
  let warned: jest.SpyInstance;

  beforeAll(async () => {
    warned = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    const moduleRef = await Test.createTestingModule({ imports: [CommercialHttpModule] }).compile();
    const nest = moduleRef.createNestApplication<NestExpressApplication>({ logger: false, bodyParser: false });
    // As main.ts: the JSON parser, the prefix, the validation and the problem filter.
    nest.useBodyParser('json', { limit: 512 * 1024, strict: true, type: ['application/json', 'application/*+json'] });
    nest.setGlobalPrefix('api/v1');
    nest.useGlobalPipes(createValidationPipe());
    nest.useGlobalFilters(new ProblemDetailsFilter());
    await nest.listen(0, '127.0.0.1');
    app = nest;
    base = (await nest.getUrl()).replace('[::1]', '127.0.0.1');
  });
  afterAll(async () => {
    await app.close();
    warned.mockRestore();
  });
  beforeEach(() => {
    statements.length = 0;
    paystack.mockClear();
  });

  async function send(method: string, path: string, body?: unknown, headers: Record<string, string> = {}) {
    const text = body === undefined ? undefined : JSON.stringify(body);
    const response = await fetch(`${base}/api/v1/commercial/${path}`, { method, body: text,
      headers: { 'x-purpose-of-use': purpose, 'idempotency-key': key,
        ...(text === undefined ? {} : { 'content-type': 'application/json',
          'x-paystack-signature': createHmac('sha512', paystackSecret).update(text).digest('hex') }), ...headers } });
    return { status: response.status, body: await response.json() as Record<string, unknown> };
  }

  it('covers every route that takes a body, at its own method and path', () => {
    expect([...new Set(routes.map((route) => route.handler))].sort()).toEqual(handlersWithABody().sort());
    for (const route of routes) {
      const handler = CommercialController.prototype[route.handler];
      expect(RequestMethod[Reflect.getMetadata(METHOD_METADATA, handler) as number]).toBe(route.method);
      const pattern = String(Reflect.getMetadata(PATH_METADATA, handler)).replaceAll(/:[a-zA-Z]+/g, '[0-9a-f-]{36}');
      expect(route.path).toMatch(new RegExp(`^${pattern}$`));
    }
  });

  it.each(routes.map((route) => [`${route.method} ${route.path}`, route] as const))(
    '%s reaches its database function with the body as sent', async (_name, route) => {
      const answer = await send(route.method, route.path, route.body);
      expect([answer.status, answer.body.code, answer.body.errors]).toEqual([route.status, undefined, undefined]);
      const call = statements.find((statement) => statement.sql.includes(`${route.sql}(`));
      expect(call?.values.slice(0, route.values.length)).toEqual(route.values);
    });

  it('still refuses a body that is missing, a list, or has a field of the wrong type, before the database', async () => {
    const refusals: [string, string, unknown, string | undefined][] = [
      ['POST', 'catalogue-items', undefined, undefined],
      ['POST', 'catalogue-items', [item], undefined],
      ['PUT', 'payment-settings', settings, 'expectedVersion'],
      ['PATCH', `catalogue-items/${itemId}`, { active: false, expectedVersion: '1' }, 'expectedVersion'],
      ['POST', `bills/${billId}/payments`, { method: 'cash', amountKobo: 1, expectedVersion: -1 }, 'expectedVersion'],
      ['POST', `bills/${billId}/lines/${lineId}/cancel`, { reason: { text: 'Entered twice' } }, 'reason'],
      ['POST', `bills/${billId}/patient`, {}, 'healthId'],
      ['POST', 'shifts', { openingCashKobo: '100000' }, 'openingCashKobo'],
      ['POST', `shifts/${shiftId}/close`, { countedCashKobo: 1.5, expectedVersion: 1 }, 'countedCashKobo'],
      ['POST', `bills/${billId}/online-payment-links`, { amountKobo: 0 }, 'amountKobo'],
    ];
    for (const [method, path, body, field] of refusals) {
      const answer = await send(method, path, body);
      expect([path, answer.status, answer.body.code, answer.body.field]).toEqual([path, 400, 'VALIDATION_FAILED', field]);
    }
    expect(statements).toEqual([]);
  });

  it('still refuses a write with no Idempotency-Key and a body over the size limit, before the database', async () => {
    const noKey = await send('POST', 'catalogue-items', item, { 'idempotency-key': '' });
    expect([noKey.status, noKey.body.code]).toEqual([400, 'IDEMPOTENCY_KEY_REQUIRED']);
    const large = await send('POST', 'catalogue-items', { ...item, name: 'x'.repeat(513 * 1024) });
    expect([large.status, large.body.code]).toEqual([413, 'PAYLOAD_TOO_LARGE']);
    expect(statements).toEqual([]);
  });

  it('refuses a webhook whose signature is not of this body: nothing is recorded', async () => {
    const answer = await send('POST', 'paystack/webhook', webhook, { 'x-paystack-signature': 'a'.repeat(128) });
    expect([answer.status, answer.body]).toEqual([200, { received: true }]);
    expect(statements).toEqual([]);
    expect(paystack).not.toHaveBeenCalled();
  });
});

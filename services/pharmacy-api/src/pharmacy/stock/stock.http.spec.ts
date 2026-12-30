import { type ExecutionContext, type INestApplication, Logger, type MiddlewareConsumer, Module, type NestModule,
  RequestMethod } from '@nestjs/common';
import { METHOD_METADATA, PATH_METADATA, ROUTE_ARGS_METADATA } from '@nestjs/common/constants';
import { APP_GUARD } from '@nestjs/core';
import type { NestExpressApplication } from '@nestjs/platform-express';
import { Test } from '@nestjs/testing';
import { CorrelationMiddleware } from '../../common/correlation.middleware';
import { ProblemDetailsFilter } from '../../common/problem';
import type { HidRequest } from '../../common/request-context';
import { createValidationPipe } from '../../common/validation-pipe';
import { DatabaseService } from '../../database/database.service';
import { PharmacyStockController } from './stock.controller';
import { PharmacyStockService, STOCK_BILLING_ENABLED, SWITCHED_ON_SQL } from './stock.service';

// Every stock and counter-sale route that takes a body, over HTTP with the real controller, service, problem filter
// and the global request validation main.ts installs (common/validation-pipe.ts). stock.spec.ts calls the controller's
// methods, so it cannot see a body the validation refuses before the controller runs. Only the guard and the database
// are fakes. Fictional identifiers only.
const facilityId = '123e4567-e89b-42d3-a456-426614174002';
const membershipId = '123e4567-e89b-42d3-a456-426614174004';
const itemId = '123e4567-e89b-42d3-a456-426614174071';
const batchId = '123e4567-e89b-42d3-a456-426614174072';
const billId = '123e4567-e89b-42d3-a456-426614174051';
const key = 'stock-http-spec-key-0000001';
const permissions = ['pharmacy.stock.manage', 'pharmacy.walk-in.create', 'pharmacy.dispensing.create'];
const purpose = 'healthcare-operations';

interface Route {
  handler: keyof PharmacyStockController;
  method: 'POST' | 'PUT';
  path: string;
  body: Record<string, unknown>;
  status: number;
  /** The database function the body must reach, and its first arguments. */
  sql: string;
  values: unknown[];
}

const receipt = { supplier: 'Fictional Supplier', invoiceNumber: 'INV-1', lines: [{ catalogueItemId: itemId,
  batchNumber: 'LOT-1', expiresOn: '2030-01-31', quantity: 100, unitCostKobo: 1500 }] };
const adjustment = { catalogueItemId: itemId, batchId, change: -3, reason: 'damaged', note: 'Broken strip' };
const sale = { patient: { kind: 'anonymous' }, counter: true, items: [{ catalogueItemId: itemId, quantity: 2 }] };

const routes: Route[] = [
  { handler: 'receive', method: 'POST', path: 'stock/receipts', body: receipt, status: 201,
    sql: 'pharmacy.stock_receive', values: [receipt, key] },
  { handler: 'adjust', method: 'POST', path: 'stock/adjustments', body: adjustment, status: 201,
    sql: 'pharmacy.stock_adjust', values: [adjustment, key] },
  { handler: 'settings', method: 'PUT', path: `stock/${itemId}/settings`,
    body: { unit: 'tablet', reorderLevel: 50, expectedVersion: 2 }, status: 200, sql: 'pharmacy.stock_settings_put',
    values: [itemId, 'tablet', 50, 2, key] },
  { handler: 'counterSale', method: 'POST', path: 'walk-in-orders', body: { ...sale, purpose }, status: 201,
    sql: 'pharmacy.counter_sale_create', values: [sale, key] },
  { handler: 'handOver', method: 'POST', path: `sales/${billId}/hand-over`, body: { expectedVersion: 3, purpose },
    status: 200, sql: 'pharmacy.sale_hand_over', values: [billId, 3, key] },
];

/** Every handler of the controller that takes a body (Nest's metadata: parameter type 3 is the body). */
function handlersWithABody(): string[] {
  return Object.getOwnPropertyNames(PharmacyStockController.prototype).filter((name) => Object.keys(
    Reflect.getMetadata(ROUTE_ARGS_METADATA, PharmacyStockController, name) as object ?? {})
    .some((id) => id.startsWith('3:')));
}

const statements: { sql: string; values: unknown[] }[] = [];
const database = { withTransaction: jest.fn(async (_context: unknown, work: (client: unknown) => Promise<unknown>) =>
  work({ query: async (sql: string, values: unknown[] = []) => {
    statements.push({ sql, values });
    return { rows: [sql === SWITCHED_ON_SQL ? { switched_on: true } : { answer: { id: billId } }] };
  } })) };
const actorGuard = { canActivate: (execution: ExecutionContext) => {
  const request = execution.switchToHttp().getRequest<HidRequest>();
  const facility = { id: facilityId, membershipId, organizationId: facilityId, name: 'Fictional Pharmacy',
    roles: ['pharmacist'], permissions, isPrimary: true };
  request.facilityId = facilityId;
  request.actor = { id: 'staff:test', subject: 'staff:test', accountId: membershipId, roles: ['pharmacist'], permissions,
    facilityIds: [facilityId], facilities: [facility], facility, authenticationMethod: 'local' };
  return true;
} };

@Module({
  controllers: [PharmacyStockController],
  providers: [PharmacyStockService, { provide: DatabaseService, useValue: database },
    { provide: STOCK_BILLING_ENABLED, useValue: true }, { provide: APP_GUARD, useFactory: () => actorGuard }],
})
class PharmacyStockHttpModule implements NestModule {
  configure(consumer: MiddlewareConsumer): void {
    consumer.apply(CorrelationMiddleware).forRoutes('{*path}');
  }
}

describe('stock and counter sales over HTTP: every route with a body, through the global request validation', () => {
  let app: INestApplication;
  let base: string;
  let warned: jest.SpyInstance;

  beforeAll(async () => {
    warned = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    const moduleRef = await Test.createTestingModule({ imports: [PharmacyStockHttpModule] }).compile();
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
  beforeEach(() => { statements.length = 0; });

  async function send(method: string, path: string, body?: unknown, headers: Record<string, string> = {}) {
    const response = await fetch(`${base}/api/v1/pharmacy/${path}`, { method,
      body: body === undefined ? undefined : JSON.stringify(body),
      headers: { authorization: 'Bearer synthetic', 'x-purpose-of-use': purpose, 'idempotency-key': key,
        ...(body === undefined ? {} : { 'content-type': 'application/json' }), ...headers } });
    return { status: response.status, body: await response.json() as Record<string, unknown> };
  }

  it('covers every route that takes a body, at its own method and path', () => {
    expect(routes.map((route) => route.handler).sort()).toEqual(handlersWithABody().sort());
    for (const route of routes) {
      const handler = PharmacyStockController.prototype[route.handler];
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
      ['POST', 'stock/receipts', undefined, undefined],
      ['POST', 'stock/adjustments', [adjustment], undefined],
      ['POST', 'walk-in-orders', undefined, undefined],
      ['PUT', `stock/${itemId}/settings`, { unit: 5, reorderLevel: 50 }, 'unit'],
      ['PUT', `stock/${itemId}/settings`, { unit: 'tablet', reorderLevel: '50' }, 'reorderLevel'],
      ['PUT', `stock/${itemId}/settings`, { unit: 'tablet', reorderLevel: 50, expectedVersion: '2' }, 'expectedVersion'],
      ['POST', `sales/${billId}/hand-over`, { expectedVersion: -1 }, 'expectedVersion'],
    ];
    for (const [method, path, body, field] of refusals) {
      const answer = await send(method, path, body);
      expect([path, answer.status, answer.body.code, answer.body.field]).toEqual([path, 400, 'VALIDATION_FAILED', field]);
    }
    expect(statements).toEqual([]);
  });

  it('still refuses a write with no Idempotency-Key and a body over the size limit, before the database', async () => {
    const noKey = await send('POST', 'stock/receipts', receipt, { 'idempotency-key': '' });
    expect([noKey.status, noKey.body.code]).toEqual([400, 'IDEMPOTENCY_KEY_REQUIRED']);
    const large = await send('POST', 'stock/receipts', { ...receipt, supplier: 'x'.repeat(513 * 1024) });
    expect([large.status, large.body.code]).toEqual([413, 'PAYLOAD_TOO_LARGE']);
    expect(statements).toEqual([]);
  });
});

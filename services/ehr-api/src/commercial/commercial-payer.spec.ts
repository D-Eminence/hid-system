import { RequestMethod } from '@nestjs/common';
import { METHOD_METADATA, PATH_METADATA } from '@nestjs/common/constants';
import { REQUIRED_PERMISSIONS } from '../common/decorators';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext, HidRequest } from '../common/request-context';
import type { DatabaseService } from '../database/database.service';
import { BILLING_MESSAGES, classifyBillingError } from './commercial-errors';
import { CommercialController, PAYER_COMMAND } from './commercial.controller';
import { AUDIT_REFUSAL_SQL, CommercialService, FUNCTION_PRESENT_SQL, SWITCHED_ON_SQL, type CommercialSwitches }
  from './commercial.service';
import { noPaystackSecrets, OnlinePaymentService } from './online-payment.service';

// 0188 (billing 2c, the payer; number provisional). Fictional identifiers only.
const facilityId = '123e4567-e89b-42d3-a456-426614174002';
const membershipId = '123e4567-e89b-42d3-a456-426614174004';
const billId = '123e4567-e89b-42d3-a456-426614174051';
const otherBillId = '123e4567-e89b-42d3-a456-426614174052';
const hmoId = '123e4567-e89b-42d3-a456-426614174071';
const itemId = '123e4567-e89b-42d3-a456-426614174081';
const key = 'billing-payer-spec-key-0001';

const DESK = ['billing.catalogue.read', 'billing.bill.read', 'billing.bill.create', 'billing.payment.record',
  'billing.shift.own'];
const ADMIN = ['billing.catalogue.read', 'billing.bill.read', 'billing.bill.adjust', 'billing.catalogue.manage',
  'billing.settings.manage'];

function request(permissions: readonly string[] = DESK, purpose: string | undefined = 'healthcare-operations') {
  const headers: Record<string, string | undefined> = { 'x-purpose-of-use': purpose };
  return {
    correlationId: 'correlation-188188', facilityId, method: 'POST',
    header: (name: string) => headers[name.toLowerCase()],
    actor: { id: 'a', subject: 'staff:test', accountId: 'a', authenticationMethod: 'local', roles: ['receptionist'],
      permissions, facilityIds: [facilityId], facilities: [],
      facility: { id: facilityId, membershipId, organizationId: facilityId, name: 'Test', roles: ['receptionist'],
        permissions, isPrimary: true } },
  } as unknown as HidRequest;
}

interface Call { sql: string; values: unknown[] }
/** A database whose schema has 0188's command (present) or not; every other call answers `answer`. */
function fakeDatabase(answer: unknown | Error, present = true) {
  const calls: Call[] = [];
  const contexts: DataAccessContext[] = [];
  const database = {
    withTransaction: jest.fn(async (context: DataAccessContext, operation: (client: unknown) => Promise<unknown>) => {
      contexts.push(context);
      return operation({
        query: async (sql: string, values: unknown[] = []) => {
          calls.push({ sql, values });
          if (sql === SWITCHED_ON_SQL) return { rows: [{ switched_on: true }] };
          if (sql === AUDIT_REFUSAL_SQL) return { rows: [{}] };
          if (sql === FUNCTION_PRESENT_SQL) return { rows: [{ present }] };
          if (answer instanceof Error) throw answer;
          return { rows: [{ answer }] };
        },
      });
    }),
  } as unknown as DatabaseService;
  return { database, calls, contexts };
}

const switches: CommercialSwitches = { billingEnabled: true, payBeforeAvailable: false, onlineAvailable: false };
function controller(answer: unknown | Error, present = true) {
  const fake = fakeDatabase(answer, present);
  const service = new CommercialService(fake.database, switches);
  const online = new OnlinePaymentService(service, fake.database, noPaystackSecrets, jest.fn() as never);
  return { ...fake, controller: new CommercialController(service, online) };
}

function databaseError(code: string, message: string, detail?: string) {
  return Object.assign(new Error(message), { code, detail });
}

async function problemOf(promise: Promise<unknown> | (() => unknown)): Promise<DomainProblem> {
  try {
    await (typeof promise === 'function' ? promise() : promise);
  } catch (error) {
    expect(error).toBeInstanceOf(DomainProblem);
    return error as DomainProblem;
  }
  throw new Error('expected a refusal');
}

const hmoPayer = { kind: 'hmo', hmoId, reference: 'NHIA/PAY/0001' };
const bill = { id: billId, version: 4, payer: { kind: 'hmo', facility: null,
  hmo: { id: hmoId, name: 'Fictional Care HMO', reference: 'NHIA/PAY/0001' } } };

describe('0188 the payer of a bill', () => {
  it('is set at POST /commercial/bills/:billId/payer, with no guard of its own (billing checks its codes)', () => {
    const handler = CommercialController.prototype.setPayer;
    expect(Reflect.getMetadata(PATH_METADATA, handler)).toBe('bills/:billId/payer');
    expect(Reflect.getMetadata(METHOD_METADATA, handler)).toBe(RequestMethod.POST);
    expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, handler)).toBeUndefined();
    expect(PAYER_COMMAND).toBe('commercial.bill_payer_set(uuid,jsonb,bigint,text,text)');
  });

  it('calls bill_payer_set with the payer (less expectedVersion and purpose), the version, the key and the digest',
    async () => {
      const { controller: routes, calls, contexts } = controller(bill);
      await expect(routes.setPayer(request(), billId, { ...hmoPayer, expectedVersion: 3,
        purpose: 'healthcare-operations' }, key)).resolves.toEqual(bill);
      expect(calls.map((call) => call.sql)).toEqual([SWITCHED_ON_SQL,
        'select commercial.bill_payer_set($1, $2, $3, $4, $5) as answer']);
      expect(calls[1]?.values.slice(0, 4)).toEqual([billId, hmoPayer, 3, key]);
      expect(calls[1]?.values[4]).toMatch(/^[0-9a-f]{64}$/);
      expect(contexts[0]?.purposeOfUse).toBe('healthcare-operations');
      // The digest covers the bill and the payer: another payer for the same key is another request.
      const other = controller(bill);
      await other.controller.setPayer(request(), billId, { kind: 'patient', expectedVersion: 3 }, key);
      expect(other.calls[1]?.values[4]).not.toEqual(calls[1]?.values[4]);
      // And the same payer for another bill is another request too: a key reused there is refused, never replayed
      // as the first bill's answer.
      const elsewhere = controller(bill);
      await elsewhere.controller.setPayer(request(), otherBillId, { ...hmoPayer, expectedVersion: 3,
        purpose: 'healthcare-operations' }, key);
      expect(elsewhere.calls[1]?.values[0]).toBe(otherBillId);
      expect(elsewhere.calls[1]?.values[4]).toMatch(/^[0-9a-f]{64}$/);
      expect(elsewhere.calls[1]?.values[4]).not.toEqual(calls[1]?.values[4]);
    });

  it('refuses a member without billing.bill.create before the database, and audits the refusal', async () => {
    const { controller: routes, calls } = controller(bill);
    const problem = await problemOf(routes.setPayer(request(ADMIN), billId, { kind: 'patient' }, key));
    expect([problem.getStatus(), problem.code]).toEqual([403, 'BILLING_NOT_ALLOWED']);
    expect(calls).toEqual([{ sql: AUDIT_REFUSAL_SQL,
      values: ['commercial.bill.payer-set', 'BILLING_NOT_ALLOWED', 'bill', billId, 'ehr-api'] }]);
  });

  it('answers a bill (patient data): needs healthcare-operations, and an idempotency key', async () => {
    const { controller: routes, calls } = controller(bill);
    const purpose = await problemOf(() => routes.setPayer(request(DESK, 'direct-care'), billId, { kind: 'patient' }, key));
    expect([purpose.getStatus(), purpose.code]).toEqual([400, 'PURPOSE_OF_USE_REQUIRED']);
    const missing = await problemOf(() => routes.setPayer(request(), billId, { kind: 'patient' }, undefined));
    expect(missing.getStatus()).toBe(400);
    const version = await problemOf(() => routes.setPayer(request(), billId, { kind: 'patient', expectedVersion: -1 }, key));
    expect([version.getStatus(), version.code]).toEqual([400, 'VALIDATION_FAILED']);
    expect(calls).toEqual([]);
  });

  it('turns the payer refusals into the contract\'s answers, in plain words, and audits them', async () => {
    const cases: [Error, number, string][] = [
      [databaseError('HB409', 'PAYER_LOCKED'), 409, 'PAYER_LOCKED'],
      [databaseError('HB409', 'PAYER_NOT_REFERRED'), 409, 'PAYER_NOT_REFERRED'],
      [databaseError('HB404', 'HMO_NOT_FOUND'), 404, 'HMO_NOT_FOUND'],
      [databaseError('HB409', 'BILL_VOID'), 409, 'BILL_VOID'],
      [databaseError('HB412', 'VERSION_CONFLICT'), 412, 'VERSION_CONFLICT'],
    ];
    for (const [error, status, code] of cases) {
      const { controller: routes, calls } = controller(error);
      const problem = await problemOf(routes.setPayer(request(), billId, { kind: 'patient', expectedVersion: 2 }, key));
      expect([problem.getStatus(), problem.code]).toEqual([status, code]);
      expect(problem.message).not.toMatch(/permission/i);
      expect(calls.at(-1)).toEqual({ sql: AUDIT_REFUSAL_SQL,
        values: ['commercial.bill.payer-set', code, 'bill', billId, 'ehr-api'] });
    }
    expect(BILLING_MESSAGES.PAYER_LOCKED).toEqual([409,
      'Money was recorded on this bill, so who pays it cannot change now.']);
    const field = classifyBillingError(databaseError('HB400', 'VALIDATION_FAILED', '{"field": "payer"}'));
    expect([field.problem.getStatus(), field.problem.code, field.problem.extensions]).toEqual([400,
      'VALIDATION_FAILED', { field: 'payer' }]);
  });

  it('answers 503 BILLING_UNAVAILABLE on a schema without 0188 (no payer command), audited as nothing', async () => {
    const { controller: routes, calls } = controller(databaseError('42883',
      'function commercial.bill_payer_set(uuid, jsonb, bigint, text, text) does not exist'));
    const problem = await problemOf(routes.setPayer(request(), billId, { kind: 'patient' }, key));
    expect([problem.getStatus(), problem.code]).toEqual([503, 'BILLING_UNAVAILABLE']);
    expect(calls.some((call) => call.sql === AUDIT_REFUSAL_SQL)).toBe(false);
  });

  describe('POST /commercial/bills with a payer', () => {
    const body = { source: 'lab', patient: { anonymous: true, name: 'Walk-in' },
      lines: [{ catalogueItemId: itemId, quantity: 1 }], purpose: 'healthcare-operations' };

    it('passes the payer to bill_create, after checking in the same transaction that the schema has 0188', async () => {
      const { controller: routes, calls } = controller({ bill, merged: false });
      await expect(routes.createBill(request(), { ...body, payer: hmoPayer }, key))
        .resolves.toEqual({ ...bill, merged: false });
      expect(calls.map((call) => call.sql)).toEqual([SWITCHED_ON_SQL, FUNCTION_PRESENT_SQL,
        'select commercial.bill_create($1, $2, $3) as answer']);
      expect(calls[1]?.values).toEqual([PAYER_COMMAND]);
      expect((calls[2]?.values[0] as Record<string, unknown>).payer).toEqual(hmoPayer);
    });

    it('on a schema without 0188, makes no bill: 503 BILLING_UNAVAILABLE, so the payer is never dropped', async () => {
      const { controller: routes, calls } = controller({ bill, merged: false }, false);
      const problem = await problemOf(routes.createBill(request(), { ...body, payer: hmoPayer }, key));
      expect([problem.getStatus(), problem.code]).toEqual([503, 'BILLING_UNAVAILABLE']);
      // As a missing function answers (42883): no bill_create, and no refusal audit row (nothing was refused).
      expect(calls.map((call) => call.sql)).toEqual([SWITCHED_ON_SQL, FUNCTION_PRESENT_SQL]);
    });

    it('lines for a visit\'s open bill that name another payer: 409 PAYER_DIFFERS in plain words, audited', async () => {
      const { controller: routes, calls } = controller(databaseError('HB409', 'PAYER_DIFFERS'));
      const visit = { ...body, source: 'visit', patient: { visitQueueEntryId: billId } };
      const problem = await problemOf(routes.createBill(request(), { ...visit, payer: { kind: 'patient' } }, key));
      expect([problem.getStatus(), problem.code]).toEqual([409, 'PAYER_DIFFERS']);
      expect(problem.message).toBe('This visit\'s bill has another payer. Leave the payer out, or change who pays that '
        + 'bill first.');
      expect(calls.at(-1)).toEqual({ sql: AUDIT_REFUSAL_SQL,
        values: ['commercial.bill.create', 'PAYER_DIFFERS', 'bill', null, 'ehr-api'] });
    });

    it('with no payer, or payer null, calls bill_create as before (no lookup)', async () => {
      for (const extra of [{}, { payer: null }]) {
        const { controller: routes, calls } = controller({ bill, merged: true }, false);
        await expect(routes.createBill(request(), { ...body, ...extra }, key)).resolves.toEqual({ ...bill, merged: true });
        expect(calls.map((call) => call.sql)).toEqual([SWITCHED_ON_SQL,
          'select commercial.bill_create($1, $2, $3) as answer']);
      }
    });
  });
});

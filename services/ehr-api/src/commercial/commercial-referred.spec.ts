import { DomainProblem } from '../common/problem';
import type { DataAccessContext, HidRequest } from '../common/request-context';
import type { DatabaseService } from '../database/database.service';
import { BILLING_MESSAGES } from './commercial-errors';
import { CommercialController, PAYER_COMMAND, WORK_ITEM_BASIS } from './commercial.controller';
import { AUDIT_REFUSAL_SQL, CommercialService, FUNCTION_PRESENT_SQL, SWITCHED_ON_SQL, type CommercialSwitches }
  from './commercial.service';
import { noPaystackSecrets, OnlinePaymentService } from './online-payment.service';

// 0186 (billing 2c, the referred-test functions; number provisional): a lab work item as a bill's basis, and the two
// refusals it adds. Fictional identifiers only.
const facilityId = '123e4567-e89b-42d3-a456-426614174002';
const membershipId = '123e4567-e89b-42d3-a456-426614174004';
const billId = '123e4567-e89b-42d3-a456-426614174151';
const workItemId = '123e4567-e89b-42d3-a456-426614174161';
const otherWorkItemId = '123e4567-e89b-42d3-a456-426614174162';
const itemId = '123e4567-e89b-42d3-a456-426614174181';
const key = 'billing-referred-spec-key-0001';

const LAB = ['billing.catalogue.read', 'billing.bill.read', 'billing.bill.create', 'billing.payment.record',
  'billing.shift.own', 'lab.work-item.read'];

function request(permissions: readonly string[] = LAB) {
  const headers: Record<string, string | undefined> = { 'x-purpose-of-use': 'healthcare-operations' };
  return {
    correlationId: 'correlation-189189', facilityId, method: 'POST',
    header: (name: string) => headers[name.toLowerCase()],
    actor: { id: 'a', subject: 'staff:test', accountId: 'a', authenticationMethod: 'local', roles: ['lab'],
      permissions, facilityIds: [facilityId], facilities: [],
      facility: { id: facilityId, membershipId, organizationId: facilityId, name: 'Test', roles: ['lab'],
        permissions, isPrimary: true } },
  } as unknown as HidRequest;
}

interface Call { sql: string; values: unknown[] }
/** A database whose schema has 0186's helper (present) or not; every other call answers `answer`. */
function controller(answer: unknown | Error, present = true) {
  const calls: Call[] = [];
  const database = {
    withTransaction: jest.fn(async (_context: DataAccessContext, operation: (client: unknown) => Promise<unknown>) =>
      operation({
        query: async (sql: string, values: unknown[] = []) => {
          calls.push({ sql, values });
          if (sql === SWITCHED_ON_SQL) return { rows: [{ switched_on: true }] };
          if (sql === AUDIT_REFUSAL_SQL) return { rows: [{}] };
          if (sql === FUNCTION_PRESENT_SQL) return { rows: [{ present }] };
          if (answer instanceof Error) throw answer;
          return { rows: [{ answer }] };
        },
      })),
  } as unknown as DatabaseService;
  const switches: CommercialSwitches = { billingEnabled: true, payBeforeAvailable: false, onlineAvailable: false };
  const service = new CommercialService(database, switches);
  const online = new OnlinePaymentService(service, database, noPaystackSecrets, jest.fn() as never);
  return { calls, controller: new CommercialController(service, online) };
}

function databaseError(code: string, message: string, detail?: string) {
  return Object.assign(new Error(message), { code, detail });
}

async function problemOf(promise: Promise<unknown>): Promise<DomainProblem> {
  try {
    await promise;
  } catch (error) {
    expect(error).toBeInstanceOf(DomainProblem);
    return error as DomainProblem;
  }
  throw new Error('expected a refusal');
}

const bill = { id: billId, version: 3, displayName: 'Fictional Patient', referral: { open: true, patientWithheld: false } };
const body = { source: 'lab', patient: { labWorkItemId: workItemId }, lines: [{ catalogueItemId: itemId, quantity: 1 }],
  purpose: 'healthcare-operations' };
const BILL_CREATE_SQL = 'select commercial.bill_create($1, $2, $3) as answer';

describe('0186 outstanding (GET /commercial/outstanding)', () => {
  it('answers what the database answers, with each bill\'s payer and patientWithheld, and nothing taken off', async () => {
    const listed = (payer: unknown, patientWithheld: boolean) => ({ billId, number: 'B-000001',
      createdAt: '2026-12-01T08:00:00Z', dueKobo: 300000, deferred: false, payer, patientWithheld });
    const answer = { items: [{ patient: null, dueKobo: 900000, oldestDays: 3, bills: [
      listed({ kind: 'referring_facility', facility: { id: otherWorkItemId, name: 'Referring Hospital' }, hmo: null }, true),
      listed({ kind: 'hmo', facility: null, hmo: { id: itemId, name: 'Fictional HMO' } }, true),
      listed({ kind: 'patient', facility: null, hmo: null }, false)] }], totalDueKobo: 900000, nextPage: null };
    const { controller: routes } = controller(answer);
    await expect(routes.outstanding(request([...LAB, 'billing.report.read']), {})).resolves.toEqual(answer);
  });
});

describe('0186 a lab work item as a bill\'s basis (POST /commercial/bills)', () => {
  it('names 0186\'s helper', () => {
    expect(WORK_ITEM_BASIS).toBe('commercial.work_item_bill_new(uuid,text,jsonb,jsonb,uuid,text,text)');
  });

  it('passes the basis to bill_create, after checking in the same transaction that the schema has 0186', async () => {
    const { controller: routes, calls } = controller({ bill, merged: false });
    await expect(routes.createBill(request(), body, key)).resolves.toEqual({ ...bill, merged: false });
    expect(calls.map((call) => call.sql)).toEqual([SWITCHED_ON_SQL, FUNCTION_PRESENT_SQL, BILL_CREATE_SQL]);
    expect(calls[1]?.values).toEqual([WORK_ITEM_BASIS]);
    const { purpose: _purpose, ...sent } = body;
    expect(calls[2]?.values.slice(0, 2)).toEqual([sent, key]);
    expect(calls[2]?.values[2]).toMatch(/^[0-9a-f]{64}$/);
  });

  it('with a payer too, checks for 0186 alone (0186 comes after 0185)', async () => {
    const { controller: routes, calls } = controller({ bill, merged: false });
    await routes.createBill(request(), { ...body, payer: { kind: 'referring_facility' } }, key);
    expect(calls[1]?.values).toEqual([WORK_ITEM_BASIS]);
    const payerOnly = controller({ bill, merged: false });
    await payerOnly.controller.createBill(request(), { ...body, patient: { anonymous: true },
      payer: { kind: 'referring_facility' } }, key);
    expect(payerOnly.calls[1]?.values).toEqual([PAYER_COMMAND]);
  });

  it('on a schema without 0186, makes no bill: 503 BILLING_UNAVAILABLE, not the older 400, and audits nothing',
    async () => {
      const { controller: routes, calls } = controller({ bill, merged: false }, false);
      const problem = await problemOf(routes.createBill(request(), body, key));
      expect([problem.getStatus(), problem.code]).toEqual([503, 'BILLING_UNAVAILABLE']);
      expect(calls.map((call) => call.sql)).toEqual([SWITCHED_ON_SQL, FUNCTION_PRESENT_SQL]);
    });

  it('a malformed basis (not a uuid, or null) still goes to the database, which refuses it (one rule, in one place)',
    async () => {
      for (const labWorkItemId of ['not-a-uuid', null]) {
        const { controller: routes, calls } = controller(databaseError('HB400', 'VALIDATION_FAILED', '{"field": "patient"}'));
        const problem = await problemOf(routes.createBill(request(), { ...body, patient: { labWorkItemId } }, key));
        expect([problem.getStatus(), problem.code, problem.extensions]).toEqual([400, 'VALIDATION_FAILED',
          { field: 'patient' }]);
        expect(calls.map((call) => call.sql).slice(0, 3)).toEqual([SWITCHED_ON_SQL, FUNCTION_PRESENT_SQL, BILL_CREATE_SQL]);
      }
    });

  it('a visit or anonymous basis calls bill_create as before (no lookup)', async () => {
    for (const patient of [{ visitQueueEntryId: billId }, { anonymous: true, name: 'Walk-in' }]) {
      const { controller: routes, calls } = controller({ bill, merged: false }, false);
      await routes.createBill(request(), { ...body, patient }, key);
      expect(calls.map((call) => call.sql)).toEqual([SWITCHED_ON_SQL, BILL_CREATE_SQL]);
    }
  });

  it('the digest covers the work item: the same key for another work item is another request', async () => {
    const first = controller({ bill, merged: false });
    await first.controller.createBill(request(), body, key);
    const second = controller({ bill, merged: false });
    await second.controller.createBill(request(), { ...body, patient: { labWorkItemId: otherWorkItemId } }, key);
    expect(second.calls[2]?.values[2]).toMatch(/^[0-9a-f]{64}$/);
    expect(second.calls[2]?.values[2]).not.toEqual(first.calls[2]?.values[2]);
  });

  it('turns the two refusals into the contract\'s answers, in plain words, and audits them', async () => {
    const cases: [Error, number, string, string][] = [
      [databaseError('HB409', 'WORK_ITEM_ALREADY_BILLED'), 409, 'WORK_ITEM_ALREADY_BILLED',
        'This test is already on a bill. Open that bill instead.'],
      [databaseError('HB409', 'REFERRAL_CLOSED'), 409, 'REFERRAL_CLOSED',
        'The referral for this test has closed, so it cannot be billed here now.'],
      [databaseError('HB404', 'PATIENT_NOT_FOUND'), 404, 'PATIENT_NOT_FOUND', 'This was not found at this facility.'],
    ];
    for (const [error, status, code, message] of cases) {
      const { controller: routes, calls } = controller(error);
      const problem = await problemOf(routes.createBill(request(), body, key));
      expect([problem.getStatus(), problem.code, problem.message]).toEqual([status, code, message]);
      expect(problem.message).not.toMatch(/permission/i);
      expect(calls.at(-1)).toEqual({ sql: AUDIT_REFUSAL_SQL,
        values: ['commercial.bill.create', code, 'bill', null, 'ehr-api'] });
    }
    expect(BILLING_MESSAGES.WORK_ITEM_ALREADY_BILLED?.[0]).toBe(409);
    expect(BILLING_MESSAGES.REFERRAL_CLOSED?.[0]).toBe(409);
  });

  it('refuses a member without billing.bill.create before the database, and audits the refusal', async () => {
    const { controller: routes, calls } = controller({ bill, merged: false });
    const problem = await problemOf(routes.createBill(request(['billing.bill.read', 'lab.work-item.read']), body, key));
    expect([problem.getStatus(), problem.code]).toEqual([403, 'BILLING_NOT_ALLOWED']);
    expect(calls).toEqual([{ sql: AUDIT_REFUSAL_SQL,
      values: ['commercial.bill.create', 'BILLING_NOT_ALLOWED', 'bill', null, 'ehr-api'] }]);
  });

  it('passes a withheld bill through as the database answers it (the referral-open rule is the database\'s)',
    async () => {
      const withheld = { id: billId, displayName: 'Referred patient',
        patient: { patientId: null, displayName: 'Referred patient', healthIdLast4: 'AB23' },
        referral: { open: false, patientWithheld: true } };
      const { controller: routes } = controller(withheld);
      await expect(routes.bill(request(), billId)).resolves.toEqual(withheld);
    });
});

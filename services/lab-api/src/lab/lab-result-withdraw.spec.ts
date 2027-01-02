import 'reflect-metadata';
import { type INestApplication, Logger, ValidationPipe } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import type { PoolClient } from 'pg';
import request from 'supertest';
import type { AuditService } from '../audit/audit.service';
import { DomainProblem, ProblemDetailsFilter } from '../common/problem';
import type { DataAccessContext, HidRequest } from '../common/request-context';
import type { DatabaseService } from '../database/database.service';
import type { IdentityService } from '../identity/identity.service';
import { WITHDRAWAL_REASONS, type WithdrawResultDto } from './dto/execution.dto';
import { LabExecutionsController } from './lab-executions.controller';
import { LabExecutionsService } from './lab-executions.service';
import { LabOrderRouteAccess } from './order-route-access';
import { LabOwnWork } from './own-work-access';

// Withdrawing a lab result (POST lab/results/:resultId/withdraw), and what the other result commands and reads answer
// once it is withdrawn. The races between two connections are in lab-result-withdraw.pg.spec.ts.
const facilityId = '10000000-0000-4000-8000-000000000001';
const accountId = '20000000-0000-4000-8000-000000000001';
const colleagueId = '20000000-0000-4000-8000-000000000002';
const membershipId = '40000000-0000-4000-8000-000000000001';
const patientId = '50000000-0000-4000-8000-000000000001';
const workItemId = '60000000-0000-4000-8000-000000000001';
const executionId = '70000000-0000-4000-8000-000000000001';
const resultId = 'a0000000-0000-4000-8000-000000000001';
const routeId = 'b0000000-0000-4000-8000-000000000001';
const permissions = ['lab.execution.read', 'lab.result.enter', 'lab.result.correct', 'lab.result.verify', 'lab.result.release',
  'lab.result.revise-released', 'lab.result.entered-in-error', 'lab.result.released.read'];
const contextOf = (account = accountId, held = permissions): DataAccessContext => ({ correlationId: 'result-withdraw-correlation',
  facilityId, membershipId, purposeOfUse: 'direct-care', actor: { id: 'actor', subject: `staff:${account}`, accountId: account,
    roles: ['lab'], permissions: held, facilityIds: [facilityId], facilities: [], authenticationMethod: 'local' } });
const lab = contextOf();
const doctor = contextOf(colleagueId, ['lab.result.released.read']);
const at = new Date('2026-12-29T09:14:03.000Z');
const key = 'result-withdraw-key-0001';

interface Version { value?: number; verified?: boolean; released?: boolean; critical?: boolean;
  withdrawn?: { reason: string; by: string; key?: string; sha?: string } }
interface State { versions: Version[]; route?: string | null; basis?: 'own-work' | 'order-route' | 'refused'; item?: boolean }

/** A fake database holding one result with the given versions; a withdrawal it stores is there for the next command. */
function harness(given: State) {
  const state = { ...given, versions: given.versions.map((version) => ({ ...version })) };
  const statements: string[] = [];
  const outbox: { type: unknown; aggregate: unknown; version: unknown; payload: Record<string, unknown> }[] = [];
  const held = () => state.versions.flatMap((version, index) => (version.withdrawn
    ? [{ result_version: String(index + 1), occurred_at: at, actor_id: version.withdrawn.by, reason: version.withdrawn.reason,
      idempotency_key: version.withdrawn.key ?? 'someone-elses-key-0001', request_sha256: version.withdrawn.sha ?? 'f'.repeat(64) }] : []));
  const answer = (sql: string, values: readonly unknown[]): unknown[] => {
    if (sql.includes('lab.order_route_access_for')) return [state.basis === 'order-route'
      ? { outcome: 'allowed', route_id: routeId, work_item_id: workItemId } : { outcome: 'none', route_id: null, work_item_id: workItemId }];
    if (sql.includes('lab.own_work_access_for')) return state.basis === 'refused' ? [] : [{ work_item_id: workItemId, basis: 'own-work' }];
    if (sql.includes('order_route_id')) return state.item === false ? [] : [{ order_route_id: state.route ?? null }];
    if (/insert into lab\.result_invalidations/.test(sql)) {
      const version = state.versions[Number(values[4]) - 1]!;
      version.withdrawn = { by: String(values[5]), reason: String(values[7]), key: String(values[8]), sha: String(values[9]) };
      return [];
    }
    if (/insert into lab\.result_revisions/.test(sql)) return [{ id: 'revision-new' }];
    if (/insert into lab\.outbox_events/.test(sql)) {
      outbox.push({ type: values[0], aggregate: values[1], version: values[2], payload: JSON.parse(String(values[6])) });
      return [];
    }
    if (/from lab\.result_invalidations where facility_id=\$1 and actor_id=\$2 and idempotency_key=\$3/.test(sql)) {
      return held().filter((row) => row.actor_id === values[1] && row.idempotency_key === values[2]);
    }
    if (/from lab\.result_invalidations where result_id=\$1 and result_version=\$2/.test(sql)) {
      return held().filter((row) => row.result_version === String(values[1]));
    }
    // Any version of the result, or of the result of this execution.
    if (/^select 1 from lab\.result_invalidations/.test(sql) && !sql.includes('result_version=')) return held();
    if (/from lab\.result_revisions rr left join/.test(sql)) {
      return state.versions.map((version, index) => ({ id: `revision-${index + 1}`, result_id: resultId, execution_id: executionId,
        patient_id: patientId, facility_id: facilityId, version: String(index + 1), result_type: 'numeric',
        numeric_value: String(version.value ?? 7.5 + index), text_value: null, unit: 'mmol/L', reference_range: '3.5-5.1',
        abnormal_flag: version.critical ? 'critical_candidate' : 'high', entry_source: 'manual', verification_status: 'unverified',
        entered_at: at, entered_by: colleagueId, correction_reason: index === 0 ? null : 'Read again', request_sha256: 'a'.repeat(64),
        verified_at: version.verified || version.released ? at : null, released_at: version.released ? at : null,
        invalidated_at: version.withdrawn ? at : null, invalidated_by: version.withdrawn?.by ?? null,
        invalidation_reason: version.withdrawn?.reason ?? null }));
    }
    if (/from lab\.results where id=\$1/.test(sql)) return state.versions.length === 0 ? [] : [{ id: resultId,
      execution_id: executionId, patient_id: patientId, facility_id: facilityId, status: 'entered_unverified',
      current_version: String(state.versions.length) }];
    if (/update lab\.results set current_version/.test(sql)) {
      return Number(values[2]) === state.versions.length ? [{ current_version: String(state.versions.length + 1) }] : [];
    }
    if (/from lab\.test_executions e/.test(sql)) return [{ id: executionId, accession_id: workItemId, specimen_id: workItemId,
      requested_test_id: workItemId, patient_id: patientId, facility_id: facilityId, status: 'completed', method: null,
      started_at: at, completed_at: at, row_version: '2', idempotency_key: 'k', request_sha256: 'x', completed_idempotency_key: null,
      completed_request_sha256: null, test_name: 'Potassium', test_code: '2823-3', test_code_system: 'http://loinc.org' }];
    return [];
  };
  const client = { query: jest.fn(async (sql: string, values: readonly unknown[] = []) => {
    statements.push(sql);
    return { rows: answer(sql, values) };
  }) };
  const isolation: unknown[] = [];
  const database = { withTransaction: async <T>(_c: DataAccessContext, fn: (c: PoolClient) => Promise<T>, options?: unknown) => {
    isolation.push(options);
    return fn(client as unknown as PoolClient);
  } } as unknown as DatabaseService;
  const identity = { authorize: jest.fn().mockResolvedValue({ allowed: false, breakGlass: false }) };
  const audits: { action: string; patientId?: string; details?: Record<string, unknown> }[] = [];
  const audit = { recordWithClient: jest.fn(async (_c: unknown, event: (typeof audits)[number]) => { audits.push(event); }) };
  const service = new LabExecutionsService(database, audit as unknown as AuditService,
    new LabOrderRouteAccess(identity as unknown as IdentityService, new LabOwnWork(true)));
  const inserts = () => statements.filter((sql) => /insert into lab\./.test(sql));
  return { service, statements, isolation, outbox, audits, inserts };
}
const withdraw = (expectedResultVersion = 1, reason: WithdrawResultDto['reason'] = 'other_person') => ({ expectedResultVersion, reason });
const released: Version = { value: 7.5, verified: true, released: true };

describe('LabExecutionsService.withdrawResult', () => {
  beforeEach(() => jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined));
  afterEach(() => jest.restoreAllMocks());

  it('withdraws a released result at once: the withdrawal, its event and its audit row, in one serializable transaction', async () => {
    const h = harness({ versions: [released] });
    const answer = await h.service.withdrawResult(lab, resultId, withdraw(), key);
    expect(answer).toMatchObject({ result: { id: resultId, status: 'entered_in_error', currentVersion: 1, currentReleasedVersion: null,
      withdrawal: { at, reason: 'other_person', byYou: true } },
    withdrawal: { at, reason: 'other_person', byYou: true, wasReleased: true }, alreadyWithdrawn: false });
    expect(h.isolation).toEqual([{ isolationLevel: 'SERIALIZABLE' }]);
    expect(h.inserts().map((sql) => /insert into (lab\.\w+)/.exec(sql)![1])).toEqual(['lab.result_invalidations', 'lab.outbox_events']);
    expect(h.outbox).toEqual([{ type: 'LabResultEnteredInError', aggregate: resultId, version: 1,
      payload: { resultId, resultVersion: 1, status: 'entered_in_error' } }]);
    expect(h.audits).toEqual([expect.objectContaining({ action: 'lab.result.withdraw', patientId, details: { resultId, resultVersion: 1,
      reason: 'other_person', releasedVersions: [1], correctionPending: false, basis: 'own-work' } })]);
    // No value in the event or the audit row.
    expect(JSON.stringify([h.outbox, h.audits])).not.toContain('7.5');
    // The lab keeps the history, values included.
    expect(answer.result.revisions.map((revision) => revision.numericValue)).toEqual([7.5]);
  });

  it('withdraws one entered or checked and never released, and a released one with a correction waiting', async () => {
    for (const version of [{}, { verified: true }]) {
      const h = harness({ versions: [version] });
      await expect(h.service.withdrawResult(lab, resultId, withdraw(1, 'sample_unusable'), key))
        .resolves.toMatchObject({ withdrawal: { wasReleased: false }, alreadyWithdrawn: false });
      expect(h.audits[0]?.details).toMatchObject({ releasedVersions: [], correctionPending: false });
    }
    const waiting = harness({ versions: [released, { value: 4.4 }] });
    await expect(waiting.service.withdrawResult(lab, resultId, withdraw(2), key)).resolves.toMatchObject({
      result: { currentVersion: 2, currentReleasedVersion: null, status: 'entered_in_error' }, withdrawal: { wasReleased: true } });
    expect(waiting.audits[0]?.details).toMatchObject({ resultVersion: 2, releasedVersions: [1], correctionPending: true });
  });

  it('gives the same press the same answer, writing nothing again, and refuses the key with another content', async () => {
    const h = harness({ versions: [released] });
    const first = await h.service.withdrawResult(lab, resultId, withdraw(), key);
    const written = h.inserts().length;
    await expect(h.service.withdrawResult(lab, resultId, withdraw(), key)).resolves.toEqual(first);
    await expect(h.service.withdrawResult(lab, resultId, withdraw(1, 'sample_mix_up'), key))
      .rejects.toMatchObject({ status: 409, code: 'IDEMPOTENCY_CONFLICT' });
    expect(h.inserts()).toHaveLength(written);
    expect(h.audits).toHaveLength(1);
  });

  it('tells a second person it is withdrawn already, with the first time and reason, and keeps theirs in the audit row', async () => {
    const h = harness({ versions: [{ ...released, withdrawn: { reason: 'sample_unusable', by: colleagueId } }] });
    await expect(h.service.withdrawResult(lab, resultId, withdraw(1, 'other_person'), key)).resolves.toMatchObject({
      withdrawal: { at, reason: 'sample_unusable', byYou: false, wasReleased: true }, alreadyWithdrawn: true });
    expect(h.inserts()).toEqual([]);
    expect(h.audits).toEqual([expect.objectContaining({ action: 'lab.result.withdraw.repeat', patientId,
      details: { resultId, resultVersion: 1, reason: 'other_person', basis: 'own-work' } })]);
  });

  it('refuses a version changed since the page was loaded with 412, and an unknown result with 404', async () => {
    const h = harness({ versions: [released, { value: 4.4 }] });
    await expect(h.service.withdrawResult(lab, resultId, withdraw(1), key)).rejects.toMatchObject({ status: 412, code: 'VERSION_CONFLICT' });
    expect(h.inserts()).toEqual([]);
    await expect(harness({ versions: [] }).service.withdrawResult(lab, resultId, withdraw(), key))
      .rejects.toMatchObject({ status: 404, code: 'LAB_RESULT_NOT_FOUND' });
  });

  it.each([
    ['whose route allows the write', { basis: 'order-route', route: routeId }],
    ['seen on another basis', { basis: 'own-work', route: routeId }],
    ['whose work item cannot be read', { basis: 'own-work', item: false }],
  ] as const)('refuses an order from another facility %s', async (_name, order) => {
    const h = harness({ versions: [released], ...order });
    await expect(h.service.withdrawResult(lab, resultId, withdraw(), key))
      .rejects.toMatchObject({ status: 409, code: 'ORDER_FROM_ANOTHER_FACILITY' });
    expect(h.inserts()).toEqual([]);
    expect(h.audits).toEqual([]);
  });

  it('refuses a member without the permission before any read, one with no access to the work, and any purpose but direct care', async () => {
    const h = harness({ versions: [released] });
    await expect(h.service.withdrawResult(contextOf(accountId, permissions.filter((p) => p !== 'lab.result.entered-in-error')),
      resultId, withdraw(), key)).rejects.toMatchObject({ status: 403, code: 'LAB_EXECUTION_ACCESS_DENIED' });
    await expect(h.service.withdrawResult({ ...lab, purposeOfUse: 'emergency' }, resultId, withdraw(), key))
      .rejects.toMatchObject({ status: 400, code: 'PURPOSE_OF_USE_REQUIRED' });
    expect(h.statements).toEqual([]);
    const refused = harness({ versions: [released], basis: 'refused' });
    await expect(refused.service.withdrawResult(lab, resultId, withdraw(), key))
      .rejects.toMatchObject({ status: 403, code: 'LAB_EXECUTION_ACCESS_DENIED' });
    expect(refused.inserts()).toEqual([]);
  });
});

describe('a withdrawn result stays withdrawn', () => {
  beforeEach(() => jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined));
  afterEach(() => jest.restoreAllMocks());
  const governed = { expectedResultVersion: 1, occurredAt: at.toISOString(), reason: 'Checked' };
  const correction = { expectedExecutionVersion: 2, resultType: 'numeric' as const, numericValue: 4.1, expectedResultVersion: 1, reason: 'Read again' };

  it.each(['own-work', 'order-route'] as const)('refuses its correction, check and release with 409 LAB_RESULT_WITHDRAWN (%s)', async (basis) => {
    for (const call of [
      (s: LabExecutionsService) => s.correctResult(lab, executionId, resultId, correction, key),
      (s: LabExecutionsService) => s.verifyResult(lab, resultId, governed, key),
      (s: LabExecutionsService) => s.releaseResult(lab, resultId, governed, key)]) {
      const h = harness({ versions: [{ ...released, withdrawn: { reason: 'other_person', by: colleagueId } }], basis,
        route: basis === 'order-route' ? routeId : null });
      await expect(call(h.service)).rejects.toMatchObject({ status: 409, code: 'LAB_RESULT_WITHDRAWN' });
      expect(h.inserts()).toEqual([]);
      expect(h.audits).toEqual([]);
    }
  });

  // A version saved on top of a withdrawal by a lab-api that did not look for one: the whole result stays withdrawn.
  it.each([['entered', {}], ['checked', { verified: true }]] as const)(
    'refuses the correction, check and release of a version %s above a withdrawn one, and withdraws it', async (_stage, newest) => {
      const versions = [{ ...released, withdrawn: { reason: 'other_person', by: colleagueId } }, { value: 4.4, ...newest }];
      const onNewest = { ...governed, expectedResultVersion: 2 };
      for (const call of [
        (s: LabExecutionsService) => s.correctResult(lab, executionId, resultId, { ...correction, expectedResultVersion: 2 }, key),
        (s: LabExecutionsService) => s.verifyResult(lab, resultId, onNewest, key),
        (s: LabExecutionsService) => s.releaseResult(lab, resultId, onNewest, key)]) {
        const h = harness({ versions });
        await expect(call(h.service)).rejects.toMatchObject({ status: 409, code: 'LAB_RESULT_WITHDRAWN' });
        expect(h.inserts()).toEqual([]);
      }
      const h = harness({ versions });
      await expect(h.service.withdrawResult(lab, resultId, withdraw(2), key)).resolves.toMatchObject({ alreadyWithdrawn: false,
        result: { status: 'entered_in_error', currentVersion: 2, currentReleasedVersion: null }, withdrawal: { wasReleased: true } });
    });

  it('refuses a result typed again on the same test, saying to ask for a new request', async () => {
    const entry = { expectedExecutionVersion: 2, resultType: 'numeric' as const, numericValue: 4.1 };
    const h = harness({ versions: [{ ...released, withdrawn: { reason: 'other_person', by: colleagueId } }] });
    const refusal = await h.service.enterResult(lab, executionId, entry, key).catch((error: unknown) => error);
    expect(refusal).toMatchObject({ status: 409, code: 'LAB_RESULT_WITHDRAWN' });
    expect((refusal as DomainProblem).message).toContain('new request');
    expect(h.inserts()).toEqual([]);
  });

  it('looks for the withdrawal in the correction\'s own serializable transaction, after its update of the result', async () => {
    const h = harness({ versions: [released] });
    await h.service.correctResult(lab, executionId, resultId, correction, key);
    expect(h.isolation).toEqual([{ isolationLevel: 'SERIALIZABLE' }]);
    const update = h.statements.findIndex((sql) => /update lab\.results/.test(sql));
    const read = h.statements.findIndex((sql) => /from lab\.result_invalidations where/.test(sql));
    const insert = h.statements.findIndex((sql) => /insert into lab\.result_revisions/.test(sql));
    expect(update).toBeGreaterThan(-1);
    expect(read).toBeGreaterThan(update);
    expect(insert).toBeGreaterThan(read);
  });
});

describe('reading a withdrawn result', () => {
  beforeEach(() => jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined));
  afterEach(() => jest.restoreAllMocks());
  const read = (versions: Version[], context = lab) => harness({ versions }).service.getResultHistory(context, resultId);

  it('gives the lab the history with the withdrawal, and no released version to show or print', async () => {
    for (const versions of [[{ ...released, withdrawn: { reason: 'sample_mix_up', by: accountId } }],
      [released, { value: 4.4, withdrawn: { reason: 'sample_mix_up', by: accountId } }]]) {
      const history = await read(versions);
      expect(history).toMatchObject({ status: 'entered_in_error', currentReleasedVersion: null,
        withdrawal: { at, reason: 'sample_mix_up', byYou: true } });
      expect(history.revisions).toHaveLength(versions.length);
    }
  });

  it('answers a reason written by another command as null, never as text', async () => {
    const history = await read([{ ...released, withdrawn: { reason: 'Specimen of Mrs Example was swapped', by: colleagueId } }]);
    expect(history).toMatchObject({ withdrawal: { at, reason: null, byYou: false } });
    expect(JSON.stringify(history)).not.toContain('Example');
  });

  it('says nothing of a withdrawal on a result that has none', async () => {
    expect(await read([released])).not.toHaveProperty('withdrawal');
    expect(await read([released], doctor)).not.toHaveProperty('withdrawal');
  });

  it.each([['typed', {}], ['checked', { verified: true }], ['released', { released: true }]] as const)(
    'marks every version for the lab once one was withdrawn, a later one %s above it too', async (_stage, newest) => {
      const history = await read([released, { value: 4.4, withdrawn: { reason: 'other_person', by: colleagueId } }, { value: 5.5, ...newest }]);
      expect(history).toMatchObject({ status: 'entered_in_error', currentVersion: 3, currentReleasedVersion: null,
        withdrawal: { at, reason: 'other_person', byYou: false } });
      expect(history.revisions.map((revision) => [revision.numericValue, revision.verificationStatus]))
        .toEqual([[7.5, 'entered_in_error'], [4.4, 'entered_in_error'], [5.5, 'entered_in_error']]);
    });

  it('takes when, why and who from the newest withdrawal', async () => {
    expect(await read([{ ...released, withdrawn: { reason: 'other_person', by: colleagueId } },
      { value: 4.4, withdrawn: { reason: 'sample_mix_up', by: accountId } }])).toMatchObject({ withdrawal: { reason: 'sample_mix_up', byYou: true } });
  });
});

/** The route as lab-api serves it (main.ts's validation pipe and problem filter), with the service faked. */
describe('POST lab/results/:resultId/withdraw over HTTP', () => {
  let app: INestApplication;
  const withdrawResult = jest.fn();
  beforeAll(async () => {
    jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
    const moduleRef = await Test.createTestingModule({ controllers: [LabExecutionsController],
      providers: [{ provide: LabExecutionsService, useValue: { withdrawResult } }] }).compile();
    app = moduleRef.createNestApplication({ logger: false });
    app.use((req: HidRequest, _res: unknown, next: () => void) => {
      Object.assign(req, { correlationId: lab.correlationId, facilityId, actor: lab.actor });
      next();
    });
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true, transform: true,
      exceptionFactory: (errors) => new DomainProblem(400, 'VALIDATION_FAILED', errors.map((error) => error.property).join(',')) }));
    app.useGlobalFilters(new ProblemDetailsFilter());
    await app.init();
  });
  beforeEach(() => withdrawResult.mockReset().mockResolvedValue({ alreadyWithdrawn: false }));
  afterAll(async () => { await app.close(); jest.restoreAllMocks(); });
  const post = (body: object, headers: Record<string, string> = { 'Idempotency-Key': key }) => {
    let call = request(app.getHttpServer()).post(`/lab/results/${resultId}/withdraw`).set('Authorization', 'Bearer synthetic')
      .set('X-Purpose-Of-Use', 'direct-care');
    for (const [name, value] of Object.entries(headers)) call = call.set(name, value);
    return call.send(body);
  };

  it.each(WITHDRAWAL_REASONS)('answers 200 for the reason %s', async (reason) => {
    const answer = await post(withdraw(2, reason));
    expect(answer.status).toBe(200);
    expect(withdrawResult).toHaveBeenCalledWith(expect.objectContaining({ facilityId, purposeOfUse: 'direct-care' }), resultId,
      { expectedResultVersion: 2, reason }, key);
  });

  it('has five reasons, each long enough for the table\'s rule', () => {
    expect([...WITHDRAWAL_REASONS]).toEqual(['other_person', 'sample_mix_up', 'sample_unusable', 'result_not_reliable', 'wrong_test_or_double']);
    for (const reason of WITHDRAWAL_REASONS) expect(reason.length).toBeGreaterThanOrEqual(8);
  });

  it('refuses an unknown reason, free text, a missing version and a missing key with 400', async () => {
    for (const body of [{ expectedResultVersion: 1, reason: 'It was Mrs Example' }, { reason: 'other_person' },
      { expectedResultVersion: 0, reason: 'other_person' }, { ...withdraw(), note: 'It was Mrs Example' }]) {
      expect((await post(body)).status).toBe(400);
    }
    expect((await post(withdraw(), {})).status).toBe(400);
    expect(withdrawResult).not.toHaveBeenCalled();
  });
});

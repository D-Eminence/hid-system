import 'reflect-metadata';
import { EventEmitter } from 'node:events';
import { readFileSync } from 'node:fs';
import type { AddressInfo } from 'node:net';
import { join } from 'node:path';
import { Logger, ValidationPipe, type INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import type { NextFunction, Response } from 'express';
import { Pool } from 'pg';
import { AuditService } from '../audit/audit.service';
import { REQUIRED_PERMISSIONS } from '../common/decorators';
import { DomainProblem, ProblemDetailsFilter } from '../common/problem';
import type { DataAccessContext, HidRequest } from '../common/request-context';
import { DatabaseService } from '../database/database.service';
import { ListSensitiveFollowUpsQueryDto } from './dto/list-sensitive-follow-ups.dto';
import { decodeRegistrationCursor, encodeRegistrationCursor } from './outreach.service';
import { FOLLOW_UP_FIELDS, FOLLOW_UP_RESULTS, SENSITIVE_TEST_RESULTS, SENSITIVE_TESTS }
  from './registration-sensitive-tests';
import { RECORDED_BY_READ_BUDGET_MS } from './recorded-by';
import { SensitiveFollowUpsController } from './sensitive-follow-ups.controller';
import { FOLLOW_UP_READS_AT_ONCE, FOLLOW_UP_TURN_WAIT_MS, SENSITIVE_FOLLOW_UPS_SQL, type SensitiveFollowUpOptions,
  SensitiveFollowUpsService } from './sensitive-follow-ups.service';

// The "Follow-up needed" list. Synthetic identifiers, people and values only.
const ids = {
  facility: '123e4567-e89b-42d3-a456-426614174001',
  account: '123e4567-e89b-42d3-a456-426614174002',
  membership: '123e4567-e89b-42d3-a456-426614174003',
  organization: '123e4567-e89b-42d3-a456-426614174005',
  campaign: '123e4567-e89b-42d3-a456-426614174006',
};
const caseId = (n: number) => `123e4567-e89b-42d3-a456-42661417410${n}`;
const permissions = ['outreach.sensitive-test.read'];
const facility = { id: ids.facility, membershipId: ids.membership, organizationId: ids.organization, name: 'Test',
  roles: ['outreach_volunteer'], permissions, isPrimary: true };
const context: DataAccessContext = {
  correlationId: 'correlation-12345678', facilityId: ids.facility, membershipId: ids.membership,
  purposeOfUse: 'direct-care', actor: { id: 'staff:test', subject: 'staff:test', accountId: ids.account,
    authenticationMethod: 'local', roles: ['outreach_volunteer'], permissions, facilityIds: [ids.facility],
    facilities: [facility], facility },
};

/** A row as the statement answers it, registration n waiting since n microseconds past nine. */
function row(n: number, overrides: Record<string, unknown> = {}) {
  return { total: 3, id: caseId(n), full_name: `Fictional Person ${n}`, age_years: 30 + n, phone: `+23480000000${n}`,
    campaign_id: ids.campaign, waiting_since: new Date('2026-12-17T09:00:00.000Z'), result_not_given: true,
    not_counselled: true, not_referred: true, cursor_micros: `179749800000000${n}`, ...overrides };
}
/** The one row of an empty page: the total and nothing else. */
const nobody = (total: number) => Object.fromEntries(Object.keys(row(1)).map((key) => [key, key === 'total' ? total : null]));

const words = (text: string) => text.replace(/\s+/g, ' ').trim();
const TEST_OR_RESULT = new RegExp(`\\b(${[...SENSITIVE_TESTS, ...SENSITIVE_TEST_RESULTS].join('|')})\\b`);

/**
 * The list's statement answers `rows`; the audit insert is kept. The next transaction, after the list's has committed,
 * answers the unattended campaigns (0224) from `after`.
 */
function setUp(rows: unknown[], after: jest.Mock = jest.fn(async () => ({ rows: [] }))) {
  const query = jest.fn(async (sql: string, _values: unknown[]) => ({ rows: sql === SENSITIVE_FOLLOW_UPS_SQL ? rows : [] }));
  let committed = false;
  const database = { withTransaction: jest.fn(async (_context: unknown, operation: (client: unknown) => unknown,
    _options?: unknown) => {
    const answer = await operation({ query: committed ? after : query });
    committed = true;
    return answer;
  }) };
  return { query, database, service: new SensitiveFollowUpsService(database as never, new AuditService()) };
}

describe('The "Follow-up needed" list', () => {
  it('answers a person with what is missing, in the fixed order, and nothing about the test', async () => {
    const { service, query, database } = setUp([
      // The statement selects no test and no result; a column that did would still not be answered.
      row(1, { test: 'hiv', result: 'reactive' }), row(2, { result_not_given: false, not_counselled: true, not_referred: false }),
      row(3, { age_years: null, phone: null, campaign_id: null, result_not_given: false, not_counselled: false })]);
    const answer = await service.list(context);
    expect(answer).toEqual({ total: 3, unattendedCampaigns: [], items: [
      { caseId: caseId(1), fullName: 'Fictional Person 1', ageYears: 31, phone: '+234800000001', campaignId: ids.campaign,
        waitingSince: '2026-12-17T09:00:00.000Z', missing: ['resultGivenInPerson', 'posttestCounselled', 'referredTo'] },
      { caseId: caseId(2), fullName: 'Fictional Person 2', ageYears: 32, phone: '+234800000002', campaignId: ids.campaign,
        waitingSince: '2026-12-17T09:00:00.000Z', missing: ['posttestCounselled'] },
      { caseId: caseId(3), fullName: 'Fictional Person 3', ageYears: null, phone: null, campaignId: null,
        waitingSince: '2026-12-17T09:00:00.000Z', missing: ['referredTo'] }] });
    expect(answer).not.toHaveProperty('nextCursor');
    expect(JSON.stringify(answer)).not.toMatch(TEST_OR_RESULT);
    expect(query.mock.calls[0]).toEqual([SENSITIVE_FOLLOW_UPS_SQL, [ids.facility, null, null, null, 51]]);
    // One transaction with its audit row, so not a read-only one; the other reads the unattended campaigns.
    expect(database.withTransaction).toHaveBeenCalledTimes(2);
    expect(database.withTransaction.mock.calls[0]?.[0]).toBe(context);
    expect(database.withTransaction.mock.calls[0]?.[2]).toBeUndefined();
  });

  it('pages by a cursor: one more row is asked for, and nextCursor names the last one answered', async () => {
    const first = setUp([row(1), row(2), row(3)]);
    const page = await first.service.list(context, { limit: 2, campaignId: ids.campaign });
    expect(page.items.map((item) => item.caseId)).toEqual([caseId(1), caseId(2)]);
    expect(page.total).toBe(3);
    expect(decodeRegistrationCursor(page.nextCursor ?? '')).toEqual({ micros: '1797498000000002', id: caseId(2) });
    expect(first.query.mock.calls[0]?.[1]).toEqual([ids.facility, ids.campaign, null, null, 3]);
    const next = setUp([row(3)]);
    const last = await next.service.list(context, { limit: 2, campaignId: ids.campaign, before: page.nextCursor });
    expect(last).toMatchObject({ total: 3, items: [{ caseId: caseId(3) }] });
    expect(last).not.toHaveProperty('nextCursor');
    expect(next.query.mock.calls[0]?.[1]).toEqual([ids.facility, ids.campaign, '1797498000000002', caseId(2), 3]);
  });

  it('answers nobody, and the whole count past the last page', async () => {
    await expect(setUp([nobody(0)]).service.list(context)).resolves.toEqual({ items: [], total: 0, unattendedCampaigns: [] });
    await expect(setUp([nobody(4)]).service.list(context, { before: encodeRegistrationCursor('1797498000000009', caseId(9)) }))
      .resolves.toEqual({ items: [], total: 4, unattendedCampaigns: [] });
  });

  it('refuses a cursor it did not give (400) before the database', async () => {
    for (const before of ['', 'not-a-cursor', 'has spaces', Buffer.from(`1.${ids.facility}x`).toString('base64url'),
      Buffer.from(`9007199254740992.${ids.facility}`).toString('base64url')]) {
      const { service, database } = setUp([]);
      await expect(service.list(context, { before })).rejects.toMatchObject({ status: 400, code: 'OUTREACH_LIST_CURSOR_INVALID' });
      expect(database.withTransaction).not.toHaveBeenCalled();
    }
  });

  it('writes one audit row per read: ids and the campaign asked for, never a name or a test', async () => {
    const { service, query } = setUp([row(1), row(2), row(3)]);
    await service.list(context, { limit: 2, campaignId: ids.campaign });
    expect(query).toHaveBeenCalledTimes(2);
    const [sql, values] = query.mock.calls[1] as [string, unknown[]];
    expect(sql).toContain("'outreach.sensitive-follow-ups.read','outreach-sensitive-follow-ups'");
    expect(values).toEqual([context.correlationId, 'staff:test', ids.account, ids.membership, ids.organization, ids.facility,
      ids.campaign, JSON.stringify({ campaignId: ids.campaign })]);
    expect(`${sql} ${JSON.stringify(values)}`).not.toMatch(TEST_OR_RESULT);
    expect(JSON.stringify(values)).not.toContain('Fictional');
    const unfiltered = setUp([nobody(0)]);
    await unfiltered.service.list(context);
    expect((unfiltered.query.mock.calls[1]?.[1] as unknown[]).slice(6)).toEqual([null, '{"campaignId":null}']);
  });

  it('writes the same audit row whether it answers nobody or many, so the audit trail never tells a result', async () => {
    // Read by people who may not read these results: a row that changed after a save would tell them what was saved.
    const audited = async (rows: unknown[], options: SensitiveFollowUpOptions) => {
      const { service, query } = setUp(rows);
      await service.list(context, options);
      return query.mock.calls.slice(1);
    };
    for (const options of [{}, { campaignId: ids.campaign }, { limit: 1 }]) {
      const none = await audited([nobody(0)], options);
      expect(none).toHaveLength(1);
      expect(await audited([row(1, { total: 1 })], options)).toEqual(none);
      expect(await audited([row(1), row(2), row(3)], options)).toEqual(none);
    }
  });

  it('answers nobody when its audit row cannot be written', async () => {
    const { service, query } = setUp([row(1)]);
    query.mockImplementationOnce(async () => ({ rows: [row(1)] })).mockRejectedValueOnce(new Error('audit refused'));
    await expect(service.list(context)).rejects.toThrow('audit refused');
  });
});

describe('The campaigns nobody attends (0224)', () => {
  const unattended = (...names: string[]) => jest.fn(async (sql: string, _values?: unknown[]) => ({
    rows: sql.includes('sensitive_follow_ups_unattended')
      ? names.map((campaign_name) => ({ campaign_id: ids.campaign, campaign_name })) : [] }));
  let warned: jest.SpyInstance;
  beforeEach(() => { warned = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined); });
  afterEach(() => { warned.mockRestore(); });

  it('are answered by id and name, whatever the filter, and are no part of the list, its total or its audit row', async () => {
    const after = unattended('Fictional Market Day');
    const { service, query, database } = setUp([nobody(0)], after);
    await expect(service.list(context, { campaignId: ids.campaign, limit: 5 })).resolves.toEqual({ items: [], total: 0,
      unattendedCampaigns: [{ campaignId: ids.campaign, name: 'Fictional Market Day' }] });
    // Read once the list has committed, in the caller's context and bounded; the function takes nothing from the request.
    expect(database.withTransaction.mock.calls.map((call) => call[0])).toEqual([context, context]);
    expect(after.mock.calls).toEqual([[`set local statement_timeout=${RECORDED_BY_READ_BUDGET_MS}`],
      ['select campaign_id,campaign_name from outreach.sensitive_follow_ups_unattended()', []]]);
    expect(query).toHaveBeenCalledTimes(2);
    expect(JSON.stringify(query.mock.calls)).not.toContain('Market Day');
  });

  it('are left out when they cannot be read, which is not the same as none; the list is still answered', async () => {
    // 42883 is a database without 0224, after a rollback.
    const failure = jest.fn().mockResolvedValueOnce({ rows: [] }).mockRejectedValueOnce(Object.assign(
      new Error('function does not exist (Fictional Market Day)'), { code: '42883' }));
    const answer = await setUp([row(1, { total: 1 })], failure).service.list(context);
    expect(answer).toMatchObject({ total: 1, items: [{ caseId: caseId(1) }] });
    expect(answer).not.toHaveProperty('unattendedCampaigns');
    expect(warned.mock.calls).toEqual([[{ event: 'outreach.recorded-by.unattended-campaigns.unavailable',
      correlationId: context.correlationId, code: '42883', exceptionType: 'Error' }]]);
  });
});

describe('Many people opening the list at once', () => {
  /** One task as in production: pg's own pool of 5, over stand-in connections whose reads of the list last until let go. */
  function oneTask() {
    const reading: Array<() => void> = [];
    class Connection extends EventEmitter {
      /** What pg's pool looks at before it keeps a connection given back. */
      readonly _queryable = true;
      connect(done: () => void) { done(); }
      end(done?: () => void) { done?.(); }
      async query(sql: string) {
        if (sql === SENSITIVE_FOLLOW_UPS_SQL) await new Promise<void>((resolve) => { reading.push(resolve); });
        return { rows: sql === SENSITIVE_FOLLOW_UPS_SQL ? [nobody(0)] : [] };
      }
    }
    const database = Object.create(DatabaseService.prototype) as DatabaseService;
    Object.assign(database, { pool: new Pool({ max: 5, connectionTimeoutMillis: 200, idleTimeoutMillis: 0,
      Client: Connection as never }) });
    return { reading, database, service: new SensitiveFollowUpsService(database, new AuditService()) };
  }
  const settled = () => new Promise((resolve) => { setImmediate(resolve); });
  afterEach(() => { jest.useRealTimers(); });

  it('leaves connections for saves however many are reading, and every reader gets the list in turn', async () => {
    const { reading, database, service } = oneTask();
    const lists = Promise.allSettled(Array.from({ length: 25 }, () => service.list(context)));
    await settled();
    expect(reading).toHaveLength(FOLLOW_UP_READS_AT_ONCE);
    // As a save's transaction runs. Without the turns the lists hold all five connections and these fail.
    await expect(Promise.all(Array.from({ length: 5 }, () => database.withTransaction(context, async () => 'saved',
      { isolationLevel: 'SERIALIZABLE' })))).resolves.toEqual(Array(5).fill('saved'));
    for (let read = 0; read < 25; read += 1) {
      expect(reading.length).toBe(Math.min(FOLLOW_UP_READS_AT_ONCE, 25 - read));
      reading.shift()?.();
      await settled();
    }
    expect(await lists).toEqual(Array(25).fill({ status: 'fulfilled',
      value: { items: [], total: 0, unattendedCampaigns: [] } }));
  });

  it('answers 503 to one that waits too long for its turn, never runs it, and serves the next', async () => {
    jest.useFakeTimers({ doNotFake: ['setImmediate', 'nextTick'] });
    const { reading, service } = oneTask();
    const running = Array.from({ length: FOLLOW_UP_READS_AT_ONCE }, () => service.list(context));
    const late = service.list(context);
    const refused = expect(late).rejects.toMatchObject({ status: 503, code: 'OUTREACH_FOLLOW_UPS_BUSY',
      message: 'Many people are opening this list right now. Try again in a moment.', problemOptions: { exposeDetail: true } });
    await settled();
    jest.advanceTimersByTime(FOLLOW_UP_TURN_WAIT_MS - 1);
    const next = service.list(context);
    jest.advanceTimersByTime(1);
    await refused;
    // The turn given back goes to the next reader, not to the one refused, who never reads.
    reading.shift()?.();
    await settled();
    expect(reading).toHaveLength(FOLLOW_UP_READS_AT_ONCE);
    reading.splice(0).forEach((letGo) => letGo());
    await expect(Promise.all([...running, next])).resolves.toHaveLength(FOLLOW_UP_READS_AT_ONCE + 1);
    expect(reading).toEqual([]);
  });

  it('gives a turn back when a read fails', async () => {
    const { service, database } = setUp([nobody(0)]);
    for (let read = 0; read < FOLLOW_UP_READS_AT_ONCE; read += 1) {
      database.withTransaction.mockRejectedValueOnce(new Error('read failed'));
      await expect(service.list(context)).rejects.toThrow('read failed');
    }
    await expect(service.list(context)).resolves.toEqual({ items: [], total: 0, unattendedCampaigns: [] });
  });
});

describe('The list\'s statement', () => {
  const suite = readFileSync(
    join(__dirname, '../../../ehr-api/test/database/outreach-sensitive-follow-ups.integration.sql'), 'utf8');
  const suiteText = (name: string) => new RegExp(`create function pg_temp\\.${name}\\([\\s\\S]*?as \\$\\$([\\s\\S]*?)\\$\\$`)
    .exec(suite)?.[1] ?? `pg_temp.${name} is missing`;

  it('is run by the database suite word for word, and so is the audit row', async () => {
    // The suite proves both as the runtime role under row-level security: who is listed, the rule, what clears it,
    // one item per registration, order and paging. It must keep testing the texts this service sends.
    const { service, query } = setUp([row(1)]);
    await service.list(context);
    expect(words(suiteText('sensitive_follow_ups'))).toBe(words(query.mock.calls[0]?.[0] ?? 'no list was read'));
    expect(words(suiteText('record_follow_ups_read'))).toBe(words(query.mock.calls[1]?.[0] ?? 'no audit row was written'));
  });

  it('takes the results and the fields of followUpMissing\'s rule', () => {
    const sql = words(SENSITIVE_FOLLOW_UPS_SQL);
    expect(sql).toContain(`sensitive.result in (${FOLLOW_UP_RESULTS.map((result) => `'${result}'`).join(', ')})`);
    expect(FOLLOW_UP_FIELDS).toEqual(['resultGivenInPerson', 'posttestCounselled', 'referredTo']);
    const open = ['sensitive.result_given_in_person is not true', 'sensitive.posttest_counselled is not true',
      'sensitive.referred_to is null'];
    expect(sql).toContain(`and (${open.join(' or ')}) group by`);
    for (const condition of open) expect(sql).toContain(`bool_or(${condition}) as`);
  });
});

describe('ListSensitiveFollowUpsQueryDto', () => {
  const refused = async (value: Record<string, unknown>) => (await validate(plainToInstance(ListSensitiveFollowUpsQueryDto,
    value), { whitelist: true, forbidNonWhitelisted: true })).map((error) => error.property);

  it('takes an empty query, a campaign, a limit of 1 to 100 and a cursor', async () => {
    expect(await refused({})).toEqual([]);
    expect(await refused({ campaignId: ids.campaign, limit: '1', before: encodeRegistrationCursor('1', caseId(1)) })).toEqual([]);
    expect(plainToInstance(ListSensitiveFollowUpsQueryDto, { limit: '100' }).limit).toBe(100);
    expect(await refused({ limit: '100' })).toEqual([]);
  });

  it('refuses anything else', async () => {
    for (const limit of ['0', '101', '-1', '1.5', 'ten', '', '1000']) expect(await refused({ limit })).toEqual(['limit']);
    expect(await refused({ campaignId: 'campaign-1' })).toEqual(['campaignId']);
    expect(await refused({ before: 'x'.repeat(97) })).toEqual(['before']);
    expect(await refused({ before: ['a', 'b'] })).toEqual(['before']);
    expect(await refused({ test: 'hiv' })).toEqual(['test']);
    expect(await refused({ result: 'reactive' })).toEqual(['result']);
  });
});

describe('GET /outreach/sensitive-follow-ups', () => {
  let app: INestApplication;
  let logged: jest.SpyInstance[];
  const withTransaction = jest.fn();

  beforeAll(async () => {
    logged = (['error', 'warn', 'log', 'debug', 'verbose'] as const).map((level) =>
      jest.spyOn(Logger.prototype, level).mockImplementation(() => undefined));
    const module = await Test.createTestingModule({ controllers: [SensitiveFollowUpsController],
      providers: [SensitiveFollowUpsService, AuditService, { provide: DatabaseService, useValue: { withTransaction } }] })
      .compile();
    app = module.createNestApplication({ logger: false });
    app.setGlobalPrefix('api/v1');
    // What the security guard sets, and main.ts's pipe and filter.
    app.use((request: HidRequest, _response: Response, next: NextFunction) => {
      Object.assign(request, { actor: context.actor, facilityId: ids.facility, correlationId: context.correlationId });
      next();
    });
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true,
      transform: true, transformOptions: { enableImplicitConversion: false },
      exceptionFactory: (errors) => new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.',
        errors.map((error) => ({ field: error.property, messages: Object.values(error.constraints ?? {}) }))) }));
    app.useGlobalFilters(new ProblemDetailsFilter());
    await app.listen(0, '127.0.0.1');
  });
  afterAll(async () => { await app.close(); logged.forEach((spy) => spy.mockRestore()); });
  beforeEach(() => { withTransaction.mockReset(); logged.forEach((spy) => spy.mockClear()); });
  const get = (query = '') => fetch(
    `http://127.0.0.1:${(app.getHttpServer().address() as AddressInfo).port}/api/v1/outreach/sensitive-follow-ups${query}`);

  it('answers the list, never to be stored by the browser', async () => {
    withTransaction.mockImplementation(async (_context: unknown, operation: (client: unknown) => unknown) => operation({
      query: async (sql: string) => ({ rows: sql === SENSITIVE_FOLLOW_UPS_SQL ? [row(1), row(2)] : [] }) }));
    const response = await get(`?campaignId=${ids.campaign}&limit=1`);
    expect(response.status).toBe(200);
    expect(response.headers.get('cache-control')).toBe('no-store');
    expect(await response.json()).toEqual({ items: [expect.objectContaining({ caseId: caseId(1) })], total: 3,
      nextCursor: encodeRegistrationCursor('1797498000000001', caseId(1)), unattendedCampaigns: [] });
    expect(withTransaction.mock.calls[0]?.[0]).toMatchObject({ facilityId: ids.facility, membershipId: ids.membership,
      purposeOfUse: 'direct-care' });
  });

  it('refuses a bad query (400) before the database', async () => {
    for (const [query, code] of [['?limit=101', 'VALIDATION_FAILED'], ['?campaignId=x', 'VALIDATION_FAILED'],
      ['?test=hiv', 'VALIDATION_FAILED'], ['?before=x', 'OUTREACH_LIST_CURSOR_INVALID']] as const) {
      const response = await get(query);
      expect([query, response.status, ((await response.json()) as { code: string }).code]).toEqual([query, 400, code]);
    }
    expect(withTransaction).not.toHaveBeenCalled();
  });

  it('says and logs nothing of what a failed read held', async () => {
    withTransaction.mockRejectedValue(Object.assign(new Error('row (hiv, reactive, Fictional Person 1) failed'),
      { detail: 'Failing row contains (hiv, reactive, Fictional Person 1).' }));
    const response = await get();
    expect(response.status).toBe(500);
    const said = `${await response.text()} ${JSON.stringify(logged.flatMap((spy) => spy.mock.calls))}`;
    expect(logged[0]).toHaveBeenCalledTimes(1);
    expect(said).not.toMatch(TEST_OR_RESULT);
    expect(said).not.toContain('Fictional');
  });

  it('needs outreach.sensitive-test.read, never a registration permission', () => {
    expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, SensitiveFollowUpsController.prototype.list))
      .toEqual(['outreach.sensitive-test.read']);
  });
});

import 'reflect-metadata';
import { type ExecutionContext, type INestApplication, Module, ValidationPipe } from '@nestjs/common';
import { APP_GUARD } from '@nestjs/core';
import { Test } from '@nestjs/testing';
import type { PoolClient } from 'pg';
import request from 'supertest';
import { AuditService } from '../audit/audit.service';
import { DomainProblem, ProblemDetailsFilter } from '../common/problem';
import type { ActorContext, DataAccessContext, HidRequest } from '../common/request-context';
import { DatabaseService } from '../database/database.service';
import { LabAccessionsController } from './lab-accessions.controller';
import { LabAccessionsService } from './lab-accessions.service';
import { LabOrderRouteAccess } from './order-route-access';
import { CLOCK_ALLOWANCE_MS, COLLECTED_BACK, collectedTime } from './sample-times';

// The limits on the time a sample was collected or received, for every laboratory: over HTTP, with the global
// ValidationPipe exactly as main.ts sets it, the real controller and the real service. Only the database's answers are
// made up. The server's clock stands at NOW; what a page sends is written as the distance from it.
const NOW = Date.parse('2027-01-10T09:00:00.000Z');
const SECOND = 1000;
const MINUTE = 60 * SECOND;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;
const from = (distance: number) => new Date(NOW + distance).toISOString();
const at = (distance: number) => new Date(NOW + distance);

const facilityId = '10000000-0000-4000-8000-000000000001';
const membershipId = '40000000-0000-4000-8000-000000000001';
const patientId = '50000000-0000-4000-8000-000000000001';
const accessionId = '70000000-0000-4000-8000-000000000001';
const specimenId = '80000000-0000-4000-8000-000000000001';
const permissions = ['lab.specimen.collect', 'lab.specimen.receive', 'lab.specimen.reject'];
const facility = { id: facilityId, membershipId, organizationId: '30000000-0000-4000-8000-000000000001',
  name: 'Synthetic Laboratory', roles: ['lab'], permissions, isPrimary: true };
const actor: ActorContext = { kind: 'staff', id: 'staff:lab', subject: 'staff:lab',
  accountId: '20000000-0000-4000-8000-000000000001', roles: ['lab'], permissions, facilityIds: [facilityId],
  authenticationMethod: 'local', facilities: [facility] };

/** The one sample of this made-up laboratory, and what was written about it. It lives on from one request to the next. */
let sample: { status: string; version: number; collected: Date | null; received: Date | null };
let keys: Map<string, string>;
let writes: string[];
const row = () => ({ id: specimenId, specimen_identifier: 'SPC-0001', requirement_id: '90000000-0000-4000-8000-000000000001',
  accession_id: accessionId, patient_id: patientId, facility_id: facilityId, specimen_type: 'blood', container_type: null,
  status: sample.status, collected_at: sample.collected, received_at: sample.received, rejected_at: null,
  rejection_reason: null, row_version: String(sample.version) });
const query = async (sql: string, values: readonly unknown[] = []) => {
  if (/^\s*(insert|update)\b/i.test(sql)) writes.push(sql);
  if (sql.includes('insert into lab.specimen_command_idempotency')) keys.set(String(values[3]), String(values[6]));
  if (sql.includes('select request_sha256 from lab.specimen_command_idempotency')) {
    const saved = keys.get(String(values[2]));
    return { rows: saved ? [{ request_sha256: saved }] : [] };
  }
  if (sql.includes('update lab.specimens')) {
    const given = new Date(String(values[4]));
    sample = sql.includes("status='collected'") ? { ...sample, status: 'collected', collected: given }
      : { ...sample, status: 'received', received: given };
    sample.version += 1;
    return { rows: [row()] };
  }
  if (sql.includes('from lab.specimens')) return { rows: [row()] };
  return { rows: [] };
};
const database = { withTransaction: async <T>(_context: DataAccessContext, work: (client: PoolClient) => Promise<T>) =>
  work({ query } as unknown as PoolClient) };
const audit = { recordWithClient: jest.fn(async () => undefined) };
const routeAccess = { authorize: async () => ({ basis: 'own-work' }) };
const guard = { canActivate: (execution: ExecutionContext) => {
  const incoming = execution.switchToHttp().getRequest<HidRequest>();
  incoming.actor = { ...actor, facility };
  incoming.facilityId = facilityId;
  incoming.correlationId = 'lab-sample-times-0001';
  return true;
} };

@Module({
  controllers: [LabAccessionsController],
  providers: [LabAccessionsService, { provide: DatabaseService, useValue: database },
    { provide: AuditService, useValue: audit }, { provide: LabOrderRouteAccess, useValue: routeAccess },
    { provide: APP_GUARD, useFactory: () => guard }],
})
class LabSampleTimesHttpModule {}

describe('The time a sample was collected or received, over HTTP', () => {
  let app: INestApplication;
  let clock: jest.SpyInstance;
  beforeAll(async () => {
    const moduleRef = await Test.createTestingModule({ imports: [LabSampleTimesHttpModule] }).compile();
    app = moduleRef.createNestApplication({ logger: false });
    app.setGlobalPrefix('api/v1');
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true,
      transform: true, transformOptions: { enableImplicitConversion: false }, stopAtFirstError: false,
      exceptionFactory: (errors) => new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.',
        errors.map((error) => ({ field: error.property, messages: Object.values(error.constraints ?? {}) }))) }));
    app.useGlobalFilters(new ProblemDetailsFilter());
    await app.init();
  });
  afterAll(async () => { await app.close(); });
  beforeEach(() => {
    jest.clearAllMocks();
    clock = jest.spyOn(Date, 'now').mockReturnValue(NOW);
    sample = { status: 'required', version: 1, collected: null, received: null };
    keys = new Map(); writes = [];
  });
  afterEach(() => { clock.mockRestore(); });

  let press = 0;
  const post = (step: 'collect' | 'receive', body: Record<string, unknown>, key = `sample-times-key-${press += 1}`.padEnd(24, '0')) =>
    request(app.getHttpServer()).post(`/api/v1/lab/accessions/${accessionId}/specimens/${specimenId}/${step}`)
      .set('Authorization', 'Bearer synthetic').set('X-Facility-ID', facilityId).set('X-Purpose-Of-Use', 'direct-care')
      .set('Idempotency-Key', key).send({ expectedVersion: sample.version, ...body });
  const collect = (collectedAt: string, key?: string) => post('collect', { collectedAt, notes: '' }, key);
  const receive = (receivedAt: string, key?: string) => post('receive', { receivedAt, condition: 'Good' }, key);
  /** A sample already collected at this distance from now. */
  const collected = (distance: number) => { sample = { status: 'collected', version: 2, collected: at(distance), received: null }; };
  const refusal = (rule: string, detail: string) => ({ status: 422, code: 'SAMPLE_TIME_NOT_ALLOWED', rule, detail,
    title: 'UNPROCESSABLE_ENTITY', type: 'https://healthidentitydirectory.com/problems/sample-time-not-allowed' });
  const nothingSaved = () => {
    expect(writes).toEqual([]);
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  };

  describe('what pages send today goes through', () => {
    it.each([['this moment', 0, 0], ['a clock 4 minutes slow', -4 * MINUTE, -4 * MINUTE],
      ['a clock 1 second fast', SECOND, 0], ['a clock 4 minutes fast', 4 * MINUTE, 0],
      ['a clock exactly 5 minutes fast', 5 * MINUTE, 0]] as const)(
      'collects, then receives, with %s', async (_name, sent, saved) => {
        const first = await collect(from(sent));
        expect([first.status, first.body.collectedAt]).toEqual([201, from(saved)]);
        const second = await receive(from(sent));
        expect([second.status, second.body.collectedAt, second.body.receivedAt]).toEqual([201, from(saved), from(saved)]);
      });

    // A computer in the wrong time zone whose clock was set by hand is hours off. The laboratory goes on all the same.
    it.each([['5 minutes and a moment', 5 * MINUTE + 1], ['an hour', HOUR], ['11 hours', 11 * HOUR], ['a day', DAY]] as const)(
      'collects, then receives, at a device %s fast: both are saved as now', async (_name, ahead) => {
        const first = await collect(from(ahead));
        expect([first.status, first.body.collectedAt]).toEqual([201, from(0)]);
        clock.mockReturnValue(NOW + MINUTE);
        const second = await receive(from(ahead + MINUTE));
        expect([second.status, second.body.collectedAt, second.body.receivedAt]).toEqual([201, from(0), from(MINUTE)]);
      });

    it.each([['4 minutes', -4 * MINUTE], ['an hour', -HOUR], ['10 years', -3650 * DAY]] as const)(
      'collects at a device that is right and receives at one %s slow, at once: received now, never before it was collected', async (_name, behind) => {
        await collect(from(0));
        const answer = await receive(from(behind));
        expect([answer.status, answer.body.receivedAt]).toEqual([201, from(0)]);
      });

    it('receives by the server\u2019s clock, whatever the device says, and within 5 minutes by the press', async () => {
      for (const [sent, saved] of [[-3650 * DAY, 0], [-8 * DAY, 0], [-HOUR, 0], [-CLOCK_ALLOWANCE_MS - 1, 0], [-CLOCK_ALLOWANCE_MS, -CLOCK_ALLOWANCE_MS],
        [-SECOND, -SECOND], [SECOND, 0], [HOUR, 0], [3650 * DAY, 0]] as const) {
        collected(-DAY);
        const answer = await receive(from(sent));
        expect([sent, answer.status, answer.body.receivedAt]).toEqual([sent, 201, from(saved)]);
      }
    });

    it('takes now by its own clock where a page sends no time, null as well', async () => {
      const first = await post('collect', { notes: '' });
      expect([first.status, first.body.collectedAt]).toEqual([201, from(0)]);
      clock.mockReturnValue(NOW + HOUR);
      const second = await post('receive', { receivedAt: null, condition: 'Good' });
      expect([second.status, second.body.receivedAt]).toEqual([201, from(HOUR)]);
    });

    // The laboratory page asks "Is the date right?" from 7 days back and stops nobody; its own limit is 365 days.
    it.each([1, 7, 8, 30, 365])('collects a sample taken %i days ago, as typed: a late entry, or a sample used again', async (days) => {
      const answer = await collect(from(-days * DAY));
      expect([answer.status, answer.body.collectedAt]).toEqual([201, from(-days * DAY)]);
      const received = await receive(from(0));
      expect([received.status, received.body.receivedAt]).toEqual([201, from(0)]);
    });

    it('reads a zone, and a time without one in UTC whatever the zone of this machine', async () => {
      expect((await collect('2027-01-10T09:30:00+01:00')).body.collectedAt).toBe('2027-01-10T08:30:00.000Z');
      for (const [sent, saved] of [['2027-01-10T08:30', '2027-01-10T08:30:00.000Z'], ['2027-01-10', '2027-01-10T00:00:00.000Z'],
        ['2027-01-10T09:30:00+01', '2027-01-10T08:30:00.000Z'], ['2027-01-10T09:30:00+0100', '2027-01-10T08:30:00.000Z']] as const) {
        sample = { status: 'required', version: 1, collected: null, received: null };
        const answer = await collect(sent);
        expect([sent, answer.status, answer.body.collectedAt]).toEqual([sent, 201, saved]);
      }
    });
  });

  describe('what is refused, and nothing is saved', () => {
    it.each([[DAY + 1], [3 * 365 * DAY]])('collected %i ms ahead, more than a day: future', async (ahead) => {
      const taken = await collect(from(ahead));
      expect(taken.headers['content-type']).toContain('application/problem+json');
      expect(taken.body).toMatchObject(refusal('future',
        'A sample cannot be collected in the future. Check the date, and the clock of this device.'));
      nothingSaved();
    });

    it.each([from(-366 * DAY - 1), '2024-01-10T09:00:00.000Z', '0026-09-01T09:10:00+01:00'])(
      'collected more than a year ago (%s): too_old', async (sent) => {
        expect((await collect(sent)).body).toMatchObject(refusal('too_old',
          'This says the sample was collected more than a year ago. Check the date, and the clock of this device.'));
        nothingSaved();
      });

    it.each(['2026-02-30T10:00:00Z', '2027', '2026-12', '2026-W32-1'])(
      'a text that names no day (%s): 400 on its field', async (sent) => {
        const taken = await collect(sent);
        expect([taken.status, taken.body.code, taken.body.errors]).toEqual([400, 'VALIDATION_FAILED',
          [{ field: 'collectedAt', messages: ['collectedAt must be a real date and time'] }]]);
        collected(-DAY);
        const got = await receive(sent);
        expect([got.status, got.body.code, got.body.errors]).toEqual([400, 'VALIDATION_FAILED',
          [{ field: 'receivedAt', messages: ['receivedAt must be a real date and time'] }]]);
        nothingSaved();
      });
  });

  it('says that the step is out of turn, or the screen old, before it judges the time', async () => {
    collected(-DAY);
    expect((await collect(from(9 * DAY))).body.code).toBe('SPECIMEN_STEP_NOT_ALLOWED');
    sample = { status: 'required', version: 2, collected: null, received: null };
    expect((await post('collect', { expectedVersion: 1, collectedAt: from(9 * DAY) })).body.code).toBe('VERSION_CONFLICT');
  });

  // The answer to the first press was lost, and the same press is sent again: when its time has grown too old, and when
  // the saved time isn't the one that was sent.
  it('answers a repeated press as saved, whatever its time is by then', async () => {
    const sent = from(4 * MINUTE);
    expect((await collect(sent, 'sample-times-same-key-1')).status).toBe(201);
    const receipt = { expectedVersion: 2, receivedAt: from(-2 * MINUTE), condition: 'Good' };
    expect((await post('receive', receipt, 'sample-times-same-key-2')).body.receivedAt).toBe(from(0));
    writes = [];
    clock.mockReturnValue(NOW + 400 * DAY);
    const first = await post('collect', { expectedVersion: 1, collectedAt: sent, notes: '' }, 'sample-times-same-key-1');
    expect([first.status, first.body.status, first.body.collectedAt]).toEqual([201, 'received', from(0)]);
    const second = await post('receive', receipt, 'sample-times-same-key-2');
    expect([second.status, second.body.receivedAt]).toEqual([201, from(0)]);
    expect(writes).toEqual([]);
    const other = await post('receive', { ...receipt, receivedAt: from(0) }, 'sample-times-same-key-2');
    expect([other.status, other.body.code]).toEqual([409, 'IDEMPOTENCY_CONFLICT']);
  });

  // Saved before there were limits, at a device whose clock was wrong. No command changes that time any more.
  it.each([[6 * MINUTE], [60 * MINUTE], [3 * 365 * DAY]])(
    'receives a sample that stands as collected %i ms in the future: it does not stay stuck', async (ahead) => {
      collected(ahead);
      const answer = await receive(from(0));
      expect([answer.status, answer.body.receivedAt]).toEqual([201, from(0)]);
    });

  it('takes other limits, for how far back and how far ahead, and says them', () => {
    const week = { days: 7, words: '7 days' };
    expect(collectedTime(from(-7 * DAY), week)).toBe(from(-7 * DAY));
    expect(() => collectedTime(from(-7 * DAY - 1), week)).toThrow('This says the sample was collected more than 7 days ago. Check the date, and the clock of this device.');
    expect(collectedTime(from(CLOCK_ALLOWANCE_MS), COLLECTED_BACK, CLOCK_ALLOWANCE_MS)).toBe(from(0));
    expect(() => collectedTime(from(CLOCK_ALLOWANCE_MS + 1), COLLECTED_BACK, CLOCK_ALLOWANCE_MS)).toThrow('A sample cannot be collected in the future.');
  });
});

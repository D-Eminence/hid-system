import 'reflect-metadata';
import { EventEmitter } from 'node:events';
import { Logger } from '@nestjs/common';
import { Pool } from 'pg';
import { AuditService } from '../audit/audit.service';
import type { DataAccessContext } from '../common/request-context';
import { DatabaseService } from '../database/database.service';
import { NAME_READS_AT_ONCE, RECORDED_BY_READ_BUDGET_MS } from './recorded-by';
import { FOLLOW_UP_READS_AT_ONCE, SENSITIVE_FOLLOW_UPS_SQL, SensitiveFollowUpsService } from './sensitive-follow-ups.service';
import { SensitiveTestsService } from './sensitive-tests.service';

// The reads that come after a save, a read or the list (0224), when they hang. Synthetic identifiers and values only.
const ids = {
  facility: '123e4567-e89b-42d3-a456-426614174001',
  account: '123e4567-e89b-42d3-a456-426614174002',
  membership: '123e4567-e89b-42d3-a456-426614174003',
  case: '123e4567-e89b-42d3-a456-426614174004',
};
const context: DataAccessContext = {
  correlationId: 'correlation-12345678', facilityId: ids.facility, membershipId: ids.membership,
  purposeOfUse: 'direct-care', actor: { id: 'staff:test', subject: 'staff:test', accountId: ids.account,
    authenticationMethod: 'local', roles: ['outreach_organiser'], permissions: [], facilityIds: [ids.facility],
    facilities: [] },
};
const genotype = { test: 'genotype' as const, result: 'AS' as const, consented: true, consentMethod: 'self' as const,
  consentNoticeVersion: 'sensitive-notice-2026-12-17' };
const row = { registration_case_id: ids.case, test: 'genotype', result: 'AS', consented: true, version: 1, set_version: 1,
  recorded_at: new Date('2026-12-17T09:00:00.000Z'), recorded_by_membership_id: ids.membership,
  updated_at: new Date('2026-12-17T09:00:00.000Z'), updated_by_membership_id: ids.membership };
const name = { rows: [{ membership_id: ids.membership, display_name: 'Bayo Nurse' }] };

interface Rows { rows: unknown[] }
interface Reading { answer(rows: Rows): void; fail(error: Error): void }

/**
 * One task as in production: pg's own pool of 5, over stand-in connections on which the reads of names and of the
 * unattended campaigns last until let go. A save that finds no connection within 200 ms fails, as it does after 5 s.
 */
function oneTask() {
  const names: Reading[] = [];
  const campaigns: Reading[] = [];
  const count = { saved: 0, lists: 0 };
  const hang = (reads: Reading[]) => new Promise<Rows>((answer, fail) => { reads.push({ answer, fail }); });
  class Connection extends EventEmitter {
    /** What pg's pool looks at before it keeps a connection given back. */
    readonly _queryable = true;
    private inserted = false;
    connect(done: () => void) { done(); }
    end(done?: () => void) { done?.(); }
    async query(sql: string): Promise<Rows> {
      if (sql.includes('sensitive_test_people')) return hang(names);
      if (sql.includes('sensitive_follow_ups_unattended')) return hang(campaigns);
      if (sql === SENSITIVE_FOLLOW_UPS_SQL) { count.lists += 1; return { rows: [{ total: 0, id: null }] }; }
      if (sql.startsWith('select sex')) return { rows: [{ sex: 'female' }] };
      if (sql.includes('sensitive_tests_enabled')) return { rows: [{ enabled: ['genotype'] }] };
      // A read finds a result, a save finds none yet.
      if (sql.includes('from outreach.registration_sensitive_tests')) return { rows: sql.includes('for update') ? [] : [row] };
      if (sql.startsWith('insert into outreach.registration_sensitive_tests')) { this.inserted = true; return { rows: [row] }; }
      if (sql === 'COMMIT' && this.inserted) { this.inserted = false; count.saved += 1; }
      return { rows: [] };
    }
  }
  const database = Object.create(DatabaseService.prototype) as DatabaseService;
  Object.assign(database, { pool: new Pool({ max: 5, connectionTimeoutMillis: 200, idleTimeoutMillis: 0,
    Client: Connection as never }) });
  const tests = new SensitiveTestsService(database, new AuditService());
  const followUps = new SensitiveFollowUpsService(database, new AuditService());
  return { names, campaigns, count,
    save: () => tests.save(ids.case, { tests: [genotype] }, undefined, 'turns-key-000000001', context),
    read: () => tests.read(ids.case, context), list: () => followUps.list(context) };
}
const times = <Result>(n: number, start: () => Promise<Result>) => Array.from({ length: n }, start);
const settled = () => new Promise((resolve) => { setImmediate(resolve); });

describe('The reads that come after a save, a read or the list, when they hang', () => {
  let warned: jest.SpyInstance;
  beforeEach(() => {
    jest.useFakeTimers({ doNotFake: ['setImmediate', 'nextTick'] });
    warned = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
  });
  afterEach(() => { warned.mockRestore(); jest.useRealTimers(); });

  it('names: every save goes through, and is answered without a name once its 2 seconds are over', async () => {
    const { names, count, save, read } = oneTask();
    const saves = [];
    const reads = [];
    // Without the turns, the names of the first saves hold all five connections and the next saves fail.
    for (let wave = 1; wave <= 4; wave += 1) {
      saves.push(...times(8, save));
      reads.push(...times(4, read));
      await settled();
      jest.advanceTimersByTime(200);
      await settled();
      expect(count.saved).toBe(8 * wave);
    }
    expect(names).toHaveLength(NAME_READS_AT_ONCE);
    jest.advanceTimersByTime(RECORDED_BY_READ_BUDGET_MS);
    for (const saved of await Promise.all(saves)) {
      expect(saved).toMatchObject({ status: 201, sensitiveTests: { tests: [{ test: 'genotype', recordedByName: null }] } });
    }
    for (const answer of await Promise.all(reads)) {
      expect(answer.sensitiveTests).toMatchObject({ tests: [{ test: 'genotype', recordedByName: null }] });
    }
    expect(warned).toHaveBeenCalledTimes(48);
    expect(warned.mock.calls.map((call) => call[0])).toEqual(Array(48).fill({ code: undefined,
      event: 'outreach.recorded-by.people.unavailable', correlationId: context.correlationId,
      exceptionType: 'ReadBudgetExceeded' }));
  });

  it('names: the turn goes back when the query has ended, to an answer that still waits for it', async () => {
    const { names, count, save } = oneTask();
    const given = times(6, save);
    await settled();
    jest.advanceTimersByTime(RECORDED_BY_READ_BUDGET_MS);
    await expect(Promise.all(given)).resolves.toHaveLength(6);
    // Every answer has gone out, but the first query still runs: no other one starts beside it.
    const next = save();
    await settled();
    expect(count.saved).toBe(7);
    expect(names).toHaveLength(1);
    // The five that waited for their turn in vain never ask; the one still waiting does.
    names.shift()?.answer(name);
    await settled();
    expect(names).toHaveLength(1);
    names.shift()?.answer(name);
    await expect(next).resolves.toMatchObject({ sensitiveTests: { tests: [{ recordedByName: 'Bayo Nurse' }] } });
    expect(names).toEqual([]);
  });

  it('names: a query that fails gives its turn back', async () => {
    const { names, read } = oneTask();
    for (let failures = 0; failures <= NAME_READS_AT_ONCE; failures += 1) {
      const answer = read();
      await settled();
      names.shift()?.fail(new Error('no names'));
      await expect(answer).resolves.toMatchObject({ sensitiveTests: { tests: [{ recordedByName: null }] } });
    }
    const answer = read();
    await settled();
    names.shift()?.answer(name);
    await expect(answer).resolves.toMatchObject({ sensitiveTests: { tests: [{ recordedByName: 'Bayo Nurse' }] } });
  });

  it('names and unattended campaigns together: a list keeps its turn until the query has ended, and saves go through',
    async () => {
      const { names, campaigns, count, save, list } = oneTask();
      const lists = times(FOLLOW_UP_READS_AT_ONCE, list);
      const saves = times(6, save);
      await settled();
      expect([names.length, campaigns.length]).toEqual([NAME_READS_AT_ONCE, FOLLOW_UP_READS_AT_ONCE]);
      jest.advanceTimersByTime(RECORDED_BY_READ_BUDGET_MS);
      await expect(Promise.all(lists)).resolves.toEqual(Array(FOLLOW_UP_READS_AT_ONCE).fill({ items: [], total: 0 }));
      // The lists have been answered, but their queries still hold a connection each: the next list waits its turn.
      const late = list();
      saves.push(...times(6, save));
      await settled();
      jest.advanceTimersByTime(200);
      await settled();
      expect(count).toEqual({ saved: 12, lists: FOLLOW_UP_READS_AT_ONCE });
      campaigns.shift()?.answer({ rows: [] });
      await settled();
      campaigns.splice(0).forEach((reading) => reading.answer({ rows: [] }));
      await expect(late).resolves.toEqual({ items: [], total: 0, unattendedCampaigns: [] });
      jest.advanceTimersByTime(RECORDED_BY_READ_BUDGET_MS);
      await expect(Promise.all(saves)).resolves.toHaveLength(12);
    });
});

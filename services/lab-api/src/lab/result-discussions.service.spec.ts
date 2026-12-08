import 'reflect-metadata';
import { LAB_RESULT_DISCUSSION_REASON_CODES } from '@hid/api-client';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import { requestDigest } from '../common/idempotency';
import { DomainProblem } from '../common/problem';
import { ListResultDiscussionsQueryDto, RecordResultDiscussionDto, RESULT_DISCUSSION_PAGE_DEFAULT, RESULT_DISCUSSION_PAGE_MAX,
  WITHDRAWAL_REASON_CODES, WithdrawResultDiscussionDto } from './dto/result-discussion.dto';
import { RESULT_DISCUSSION_PAGE_READ, ResultDiscussionsService, resultDiscussionProblem } from './result-discussions.service';

// Synthetic identifiers only.
const PATIENT = '5a000000-0000-4000-8000-000000000001';
const RESULT = '5b000000-0000-4000-8000-000000000001';
const KEY = 'synthetic-discussion-key-0001';
const REASON = 'Synthetic withdrawal reason text';

function staffRequest(headers: Record<string, string | undefined> = {}, actor: Record<string, unknown> = {}) {
  const all: Record<string, string | undefined> = { 'x-purpose-of-use': 'direct-care', cookie: 'synthetic-session', ...headers };
  return { correlationId: 'synthetic-discussion-correlation', facilityId: 'facility-a', method: 'POST',
    actor: { kind: 'staff', id: 'staff-a', subject: 'staff:synthetic-a', accountId: 'account-a', sessionId: 'session-a',
      roles: ['doctor'], permissions: ['lab.result.discuss', 'lab.result.released.read'], facilityIds: ['facility-a'], facilities: [],
      facility: { id: 'facility-a', membershipId: 'membership-a', organizationId: 'org-a' }, authenticationMethod: 'local', ...actor },
    header: (name: string) => all[name.toLowerCase()] } as never;
}

function setup(rows: unknown[] = [], error?: unknown) {
  const query = jest.fn(async (sql: string) => {
    if (error) throw error;
    return { rows: sql.includes('insert into audit') ? [] : rows };
  });
  const client = { query };
  const withTransaction = jest.fn(async (_context: unknown, work: (c: unknown) => Promise<unknown>) => work(client));
  const audit = { recordWithClient: jest.fn(async () => undefined), record: jest.fn(async () => undefined),
    recordRequestedPatient: jest.fn(async () => undefined) };
  const service = new ResultDiscussionsService({ withTransaction } as never, audit as never);
  return { service, query, withTransaction, audit };
}

const recorded = { event_id: 'e1', event_no: 1, state: 'discussed', occurred_at: new Date('2026-11-04T09:00:00Z'),
  finished_visit: true, replayed: false };
const withdrawn = { event_id: 'e2', event_no: '2', state: 'withdrawn', occurred_at: '2026-11-04T10:00:00Z',
  finished_visit: true, replayed: false };

describe('Marking a result as discussed with the patient', () => {
  it('calls the 0179 command with the patient, result, version, key and a stable digest, and audits ids only', async () => {
    const s = setup([recorded]);
    const answer = await s.service.record(staffRequest(), PATIENT, RESULT, { resultVersion: 2 }, KEY);
    expect(answer).toEqual({ resultId: RESULT, resultVersion: 2, state: 'discussed', eventNo: 1,
      discussedAt: '2026-11-04T09:00:00.000Z', visibleToPatient: true, replayed: false });
    const [sql, values] = s.query.mock.calls[0]! as unknown as [string, unknown[]];
    expect(sql).toBe('select * from lab.record_result_discussion($1,$2,$3,$4,$5)');
    const digest = requestDigest('lab.result.discussion.record', { patientId: PATIENT, resultId: RESULT, resultVersion: 2 });
    expect(values).toEqual([PATIENT, RESULT, 2, KEY, digest]);
    expect(digest).toMatch(/^[0-9a-f]{64}$/);
    // Key order does not change the digest.
    expect(requestDigest('lab.result.discussion.record', { resultVersion: 2, resultId: RESULT, patientId: PATIENT })).toBe(digest);
    expect(s.withTransaction.mock.calls[0]![0]).toMatchObject({ facilityId: 'facility-a', membershipId: 'membership-a', purposeOfUse: 'direct-care' });
    expect(s.audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
      action: 'lab.result.discussion.record', outcome: 'success', resourceType: 'lab-result', resourceId: RESULT, patientId: PATIENT,
      actorMembershipId: 'membership-a', facilityId: 'facility-a', purposeOfUse: 'direct-care', sourceSystem: 'lab-api',
      details: { resultVersion: 2, eventNo: 1, replayed: false, finishedVisit: true } }));
    expect(s.audit.record).not.toHaveBeenCalled();
    expect(s.audit.recordRequestedPatient).not.toHaveBeenCalled();
  });

  it('answers a replay and says the result stays hidden while its visit is not finished', async () => {
    const s = setup([{ ...recorded, replayed: true, finished_visit: false }]);
    await expect(s.service.record(staffRequest(), PATIENT, RESULT, { resultVersion: 1 }, KEY)).resolves
      .toMatchObject({ replayed: true, visibleToPatient: false, state: 'discussed' });
  });

  it('refuses a patient actor and a missing or other purpose before the database', async () => {
    const s = setup([recorded]);
    await expect(s.service.record(staffRequest({}, { kind: 'patient' }), PATIENT, RESULT, { resultVersion: 1 }, KEY))
      .rejects.toMatchObject({ status: 403, code: 'PERMISSION_DENIED' });
    await expect(s.service.record(staffRequest({ 'x-purpose-of-use': undefined }), PATIENT, RESULT, { resultVersion: 1 }, KEY))
      .rejects.toMatchObject({ status: 400, code: 'PURPOSE_OF_USE_REQUIRED' });
    await expect(s.service.record(staffRequest({ 'x-purpose-of-use': 'emergency' }), PATIENT, RESULT, { resultVersion: 1 }, KEY))
      .rejects.toMatchObject({ status: 400, code: 'PURPOSE_OF_USE_REQUIRED' });
    expect(s.withTransaction).not.toHaveBeenCalled();
  });

  it('maps a database refusal, audits it after the rollback, and never sends the database text', async () => {
    const error = Object.assign(new Error('RESULT_VERSION_CHANGED'), { code: 'P0001' });
    const s = setup([], error);
    const refusal = await s.service.record(staffRequest(), PATIENT, RESULT, { resultVersion: 1 }, KEY).catch(e => e);
    expect(refusal).toBeInstanceOf(DomainProblem);
    expect(refusal).toMatchObject({ status: 409, code: 'RESULT_VERSION_CHANGED' });
    expect(s.audit.recordWithClient).not.toHaveBeenCalled();
    expect(s.audit.recordRequestedPatient).toHaveBeenCalledWith(expect.objectContaining({ action: 'lab.result.discussion.record', outcome: 'failure',
      resourceId: RESULT, patientId: PATIENT, details: { resultVersion: 1, code: 'RESULT_VERSION_CHANGED', status: 409 } }));
  });

  it('audits a permission or consent refusal as denied', async () => {
    const s = setup([], Object.assign(new Error('PATIENT_ACCESS_DENIED'), { code: '42501' }));
    await expect(s.service.record(staffRequest(), PATIENT, RESULT, { resultVersion: 1 }, KEY))
      .rejects.toMatchObject({ status: 403, code: 'PATIENT_ACCESS_DENIED' });
    expect(s.audit.recordRequestedPatient).toHaveBeenCalledWith(expect.objectContaining({ outcome: 'denied' }));
  });

  it('treats an empty or unexpected answer from the command as unavailable', async () => {
    for (const rows of [[], [{ ...recorded, state: 'withdrawn' }]]) {
      const s = setup(rows);
      await expect(s.service.record(staffRequest(), PATIENT, RESULT, { resultVersion: 1 }, KEY))
        .rejects.toMatchObject({ status: 503, code: 'LAB_SERVICE_UNAVAILABLE' });
    }
  });
});

describe('Withdrawing the mark', () => {
  const input = { resultVersion: 3, reasonCode: 'not_yet_discussed' as const, reason: `  ${REASON}  ` };

  it('sends the trimmed reason to the database only; the audit, the answer and the digest inputs it logs carry only the code', async () => {
    const s = setup([withdrawn]);
    const log = jest.spyOn(console, 'log').mockImplementation(() => undefined);
    const warn = jest.spyOn(console, 'warn').mockImplementation(() => undefined);
    const err = jest.spyOn(console, 'error').mockImplementation(() => undefined);
    try {
      const answer = await s.service.withdraw(staffRequest(), PATIENT, RESULT, input, KEY);
      expect(answer).toEqual({ resultId: RESULT, resultVersion: 3, state: 'withdrawn', eventNo: 2,
        withdrawnAt: '2026-11-04T10:00:00.000Z', visibleToPatient: false, replayed: false });
      const [sql, values] = s.query.mock.calls[0]! as unknown as [string, unknown[]];
      expect(sql).toBe('select * from lab.withdraw_result_discussion($1,$2,$3,$4,$5,$6,$7)');
      expect(values.slice(0, 6)).toEqual([PATIENT, RESULT, 3, 'not_yet_discussed', REASON, KEY]);
      expect(values[6]).toBe(requestDigest('lab.result.discussion.withdraw',
        { patientId: PATIENT, resultId: RESULT, resultVersion: 3, reasonCode: 'not_yet_discussed', reason: REASON }));
      expect(s.audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
        action: 'lab.result.discussion.withdraw', outcome: 'success',
        details: { resultVersion: 3, eventNo: 2, replayed: false, reasonCode: 'not_yet_discussed' } }));
      const everything = JSON.stringify([s.audit.recordWithClient.mock.calls, s.audit.recordRequestedPatient.mock.calls, answer,
        log.mock.calls, warn.mock.calls, err.mock.calls]);
      expect(everything).not.toContain('Synthetic withdrawal reason');
    } finally { log.mockRestore(); warn.mockRestore(); err.mockRestore(); }
  });

  it('keeps the reason out of the refusal audit and the problem', async () => {
    const s = setup([], Object.assign(new Error('RESULT_NOT_DISCUSSED'), { code: 'P0001' }));
    const refusal = await s.service.withdraw(staffRequest(), PATIENT, RESULT, input, KEY).catch(e => e);
    expect(refusal).toMatchObject({ status: 409, code: 'RESULT_NOT_DISCUSSED' });
    expect(s.audit.recordRequestedPatient).toHaveBeenCalledWith(expect.objectContaining({ action: 'lab.result.discussion.withdraw', outcome: 'failure',
      details: { resultVersion: 3, reasonCode: 'not_yet_discussed', code: 'RESULT_NOT_DISCUSSED', status: 409 } }));
    expect(JSON.stringify([s.audit.recordRequestedPatient.mock.calls, refusal.message, refusal.getResponse()])).not.toContain('Synthetic withdrawal reason');
  });

  it('refuses a reason shorter than 8 or longer than 500 characters after trimming, before the database', async () => {
    for (const reason of ['  short  ', 'x'.repeat(501)]) {
      const s = setup([withdrawn]);
      await expect(s.service.withdraw(staffRequest(), PATIENT, RESULT, { ...input, reason }, KEY))
        .rejects.toMatchObject({ status: 400, code: 'RESULT_DISCUSSION_INVALID' });
      expect(s.withTransaction).not.toHaveBeenCalled();
    }
  });
});

describe('Listing the results a clinician may mark', () => {
  const base = { result_version: '1', test_code_system: 'http://loinc.org', released_at: new Date('2026-11-01T08:00:00Z'),
    finished_visit: true, discussion_state: null, discussion_event_no: null, discussion_at: null, discussion_by_membership_id: null,
    discussion_by_system: null, withdrawal_reason_code: null };
  const rows = [
    { ...base, result_id: 'r-hiv', release_id: 'rel-r-hiv', test_code: '75622-1', test_name: 'HIV 1+2 Ab/Ag', abnormal_flag: 'normal',
      discussion_state: 'discussed', discussion_event_no: 1, discussion_at: '2026-11-02T08:00:00Z', discussion_by_membership_id: 'membership-a' },
    { ...base, result_id: 'r-k', release_id: 'rel-r-k', test_code: '2823-3', test_name: 'Potassium', abnormal_flag: 'critical_candidate',
      finished_visit: false, discussion_state: 'discussed', discussion_event_no: 3, discussion_at: '2026-11-02T09:00:00Z',
      discussion_by_membership_id: 'membership-b' },
    { ...base, result_id: 'r-psa', release_id: 'rel-r-psa', test_code: 'x', test_code_system: 'LOCAL', test_name: 'PSA', abnormal_flag: null,
      discussion_state: 'withdrawn', discussion_event_no: 2, discussion_at: '2026-11-03T09:00:00Z', discussion_by_membership_id: 'membership-a',
      withdrawal_reason_code: 'marked_in_error' },
    { ...base, result_id: 'r-hb', release_id: 'rel-r-hb', test_code: '718-7', test_name: 'Haemoglobin', abnormal_flag: 'low' },
  ];

  it('keeps only sensitive or critical results, and is visible to the patient only when discussed and from a finished visit', async () => {
    const s = setup(rows);
    const { results, nextCursor } = await s.service.list(staffRequest(), PATIENT);
    expect(nextCursor).toBeNull();
    // The first page: no cursor, and 201, the page's read of 200 with the one more that says more follow (0179's most).
    expect(s.query.mock.calls[0]).toEqual(['select * from lab.list_result_discussions($1,$2,$3)', [PATIENT, null, 201]]);
    expect(results.map(r => r.resultId)).toEqual(['r-hiv', 'r-k', 'r-psa']);
    expect(results[0]).toEqual({ resultId: 'r-hiv', resultVersion: 1, test: { codeSystem: 'http://loinc.org', code: '75622-1', name: 'HIV 1+2 Ab/Ag' },
      releasedAt: '2026-11-01T08:00:00.000Z', gate: { sensitive: true, critical: false }, finishedVisit: true,
      discussion: { state: 'discussed', eventNo: 1, at: '2026-11-02T08:00:00.000Z', actorKind: 'staff', byMembershipId: 'membership-a',
        bySystem: null, reasonCode: null },
      visibleToPatient: true });
    expect(results[1]).toMatchObject({ gate: { sensitive: false, critical: true }, finishedVisit: false, visibleToPatient: false });
    expect(results[2]).toMatchObject({ discussion: { state: 'withdrawn', actorKind: 'staff', byMembershipId: 'membership-a', bySystem: null,
      reasonCode: 'marked_in_error' }, visibleToPatient: false });
    expect(s.audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
      action: 'lab.result.discussion.list', outcome: 'success', patientId: PATIENT,
      details: { recordCount: 3, readCount: 4, limit: RESULT_DISCUSSION_PAGE_DEFAULT, nextPage: false } }));
  });

  describe('pages, as GET lab/imports pages (Ola\'s call S2)', () => {
    // Each row names the release it shows (release_id): the cursor for the page after it.
    const hb = (n: number) => ({ ...base, result_id: `r-hb-${n}`, release_id: `rel-r-hb-${n}`, test_code: '718-7', test_name: 'Haemoglobin',
      abnormal_flag: 'normal' });
    const k = (n: number) => ({ ...base, result_id: `r-k-${n}`, release_id: `rel-r-k-${n}`, test_code: '2823-3', test_name: 'Potassium',
      abnormal_flag: 'critical_candidate' });
    const CURSOR = '5c000000-0000-4000-8000-000000000001';

    it('reads at most 200 results a page, and continues after the last one read when none of them is gated', async () => {
      expect(RESULT_DISCUSSION_PAGE_READ).toBe(200);
      const s = setup([...Array.from({ length: 200 }, (_, n) => hb(n)), k(200)]);
      const page = await s.service.list(staffRequest(), PATIENT, { cursor: CURSOR, limit: 10 });
      expect((s.query.mock.calls[0] as unknown[])[1]).toEqual([PATIENT, CURSOR, 201]);
      // The 201st row only says that more follow; it is read again by the next page, after the cursor.
      expect(page).toEqual({ results: [], nextCursor: 'rel-r-hb-199' });
      expect(s.audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
        details: { recordCount: 0, readCount: 200, limit: 10, nextPage: true } }));
    });

    it('stops at the limit and continues after the release of the last result it returns when more gated ones followed', async () => {
      const s = setup([k(0), hb(1), k(2), hb(3), k(4), k(5)]);
      const page = await s.service.list(staffRequest(), PATIENT, { limit: 2 });
      expect(page.results.map(r => r.resultId)).toEqual(['r-k-0', 'r-k-2']);
      expect(page.nextCursor).toBe('rel-r-k-2');
    });

    it('ends when the database has no more and the gated ones fit the limit, also at exactly the limit', async () => {
      const s = setup([k(0), hb(1), k(2)]);
      await expect(s.service.list(staffRequest(), PATIENT, { limit: 2 })).resolves.toMatchObject({ nextCursor: null });
      const t = setup([...Array.from({ length: 199 }, (_, n) => hb(n)), k(199), hb(200)]);
      const page = await t.service.list(staffRequest(), PATIENT, { limit: 1 });
      expect([page.results.map(r => r.resultId), page.nextCursor]).toEqual([['r-k-199'], 'rel-r-k-199']);
    });

    it('keeps an older gated result behind many newer ordinary ones reachable by following nextCursor', async () => {
      const all = [...Array.from({ length: 600 }, (_, n) => hb(n)), { ...k(600), result_id: 'r-hiv-old', test_code: '75622-1',
        test_name: 'HIV 1+2 Ab/Ag', abnormal_flag: 'normal' }];
      // The database's paging: the rows after the cursor (null: from the start), at most the limit.
      const query = jest.fn(async (sql: string, values: unknown[]) => {
        if (sql.includes('insert into audit')) return { rows: [] };
        const [, cursor, limit] = values as [string, string | null, number];
        const from = cursor === null ? 0 : all.findIndex(row => row.release_id === cursor) + 1;
        return { rows: all.slice(from, from + limit) };
      });
      const audit = { recordWithClient: jest.fn(async () => undefined), record: jest.fn(async () => undefined),
    recordRequestedPatient: jest.fn(async () => undefined) };
      const service = new ResultDiscussionsService({ withTransaction: async (_c: unknown, work: (c: unknown) => unknown) => work({ query }) } as never,
        audit as never);
      const seen: string[] = []; let cursor: string | undefined; let pages = 0;
      do {
        const page = await service.list(staffRequest(), PATIENT, { cursor });
        seen.push(...page.results.map(r => r.resultId)); cursor = page.nextCursor ?? undefined; pages++;
      } while (cursor);
      expect([seen, pages]).toEqual([['r-hiv-old'], 4]);
    });

    it('pages on the release the last row showed, so a correction between pages repeats nothing (the re-review of 4 December)',
      async () => {
        // The database's paging on 0179's key: newest release first (release time, then result id), after the key of the release
        // the cursor names. Releases never change; a correction is a new release of the same result.
        type Release = { release_id: string; result_id: string; at: number };
        const releases: Release[] = Array.from({ length: 6 }, (_, n) => ({ release_id: `rel-${n}`, result_id: `r-k-${n}`, at: 100 - n }));
        const listed = () => [...new Map([...releases].sort((a, b) => a.at - b.at).map(r => [r.result_id, r])).values()]
          .sort((a, b) => b.at - a.at || a.result_id.localeCompare(b.result_id));
        const query = jest.fn(async (sql: string, values: unknown[]) => {
          if (sql.includes('insert into audit')) return { rows: [] };
          const [, cursor, limit] = values as [string, string | null, number];
          const key = releases.find(r => r.release_id === cursor);
          const after = cursor === null ? listed() : key ? listed().filter(r => r.at < key.at || (r.at === key.at && r.result_id > key.result_id)) : [];
          return { rows: after.slice(0, limit).map(r => ({ ...k(Number(r.result_id.slice(4))), release_id: r.release_id })) };
        });
        const audit = { recordWithClient: jest.fn(async () => undefined), record: jest.fn(async () => undefined),
    recordRequestedPatient: jest.fn(async () => undefined) };
        const service = new ResultDiscussionsService({ withTransaction: async (_c: unknown, work: (c: unknown) => unknown) => work({ query }) } as never,
          audit as never);
        const first = await service.list(staffRequest(), PATIENT, { limit: 3 });
        expect([first.results.map(r => r.resultId), first.nextCursor]).toEqual([['r-k-0', 'r-k-1', 'r-k-2'], 'rel-2']);
        // Between the pages, the cursor row's result is corrected: its new release is the newest of all.
        releases.push({ release_id: 'rel-2-v2', result_id: 'r-k-2', at: 200 });
        const second = await service.list(staffRequest(), PATIENT, { cursor: first.nextCursor!, limit: 3 });
        expect([second.results.map(r => r.resultId), second.nextCursor]).toEqual([['r-k-3', 'r-k-4', 'r-k-5'], null]);
        // The next first page shows the correction first.
        expect((await service.list(staffRequest(), PATIENT, { limit: 1 })).results.map(r => r.resultId)).toEqual(['r-k-2']);
      });

    it('takes 50 results a page by default and at most 100', () => {
      expect([RESULT_DISCUSSION_PAGE_DEFAULT, RESULT_DISCUSSION_PAGE_MAX]).toEqual([50, 100]);
    });
  });

  it('shows no discussion for a result never marked', async () => {
    const s = setup([{ ...base, result_id: 'r-cd4', test_code: '24467-3', test_name: 'CD4 count', abnormal_flag: null }]);
    const { results } = await s.service.list(staffRequest({}, {}), PATIENT);
    expect(results).toEqual([expect.objectContaining({ discussion: null, visibleToPatient: false })]);
  });

  // A name-only test (0166, both codes null) is gated whatever its name: #426 holds back a result with no code, and
  // Ola's call of 8 Dec 2026 (#258) lets a mark release it, so the clinician lists it to mark it.
  it('lists a name-only test (0166) whatever its name, with both codes null, and never a facility test by its UUID code', async () => {
    const facilityCode = '0f1e2d3c-cd4a-4b5c-8d9e-0a1b2c3d4e5f';
    const s = setup([
      { ...base, result_id: 'r-rvs', test_code_system: null, test_code: null, test_name: 'Retroviral screening', abnormal_flag: 'normal' },
      { ...base, result_id: 'r-fbc', test_code_system: null, test_code: null, test_name: 'Full blood count', abnormal_flag: 'normal' },
      { ...base, result_id: 'r-own', test_code_system: 'HID-FACILITY', test_code: facilityCode, test_name: 'Full blood count', abnormal_flag: null },
      { ...base, result_id: 'r-own-cd4', test_code_system: 'HID-FACILITY', test_code: facilityCode, test_name: 'CD4 count', abnormal_flag: null },
    ]);
    const { results } = await s.service.list(staffRequest(), PATIENT);
    expect(results.map(r => [r.resultId, r.test, r.gate])).toEqual([
      ['r-rvs', { codeSystem: null, code: null, name: 'Retroviral screening' }, { sensitive: true, critical: false }],
      ['r-fbc', { codeSystem: null, code: null, name: 'Full blood count' }, { sensitive: true, critical: false }],
      ['r-own-cd4', { codeSystem: 'HID-FACILITY', code: facilityCode, name: 'CD4 count' }, { sensitive: true, critical: false }],
    ]);
  });

  describe('who wrote the latest event (0179\'s actor_kind)', () => {
    const UNDO_WORDS = 'Withdrawn by the owner-signed undo of 0179';
    const hiv = { ...base, result_id: 'r-hiv', test_code: '75622-1', test_name: 'HIV 1+2 Ab/Ag', abnormal_flag: 'normal' };
    const listed = async (row: Record<string, unknown>) => {
      const s = setup([{ ...hiv, ...row }]);
      const { results } = await s.service.list(staffRequest(), PATIENT);
      return results[0]!;
    };

    it('shows a withdrawal the owner-signed undo wrote by its words, naming no member', async () => {
      const item = await listed({ discussion_state: 'withdrawn', discussion_event_no: 2, discussion_at: '2026-12-01T09:00:00Z',
        discussion_by_membership_id: null, discussion_by_system: UNDO_WORDS, withdrawal_reason_code: 'other' });
      expect(item.discussion).toEqual({ state: 'withdrawn', eventNo: 2, at: '2026-12-01T09:00:00.000Z', actorKind: 'system',
        byMembershipId: null, bySystem: UNDO_WORDS, reasonCode: 'other' });
      expect(item.visibleToPatient).toBe(false);
    });

    it('names the clinician of a staff row, with no words: a clinician\'s reason text is never listed', async () => {
      const item = await listed({ discussion_state: 'withdrawn', discussion_event_no: 4, discussion_at: '2026-12-01T09:00:00Z',
        discussion_by_membership_id: 'membership-b', discussion_by_system: null, withdrawal_reason_code: 'wrong_patient' });
      expect(item.discussion).toEqual({ state: 'withdrawn', eventNo: 4, at: '2026-12-01T09:00:00.000Z', actorKind: 'staff',
        byMembershipId: 'membership-b', bySystem: null, reasonCode: 'wrong_patient' });
    });

    it('shows no discussion for a row 0179\'s actor CHECK refuses, so the result is never shown as visible on it', async () => {
      const at = '2026-12-01T09:00:00Z';
      for (const row of [
        // A system row that is a mark, or has another reason code; one that names a member; a staff row with no member.
        { discussion_state: 'discussed', discussion_event_no: 1, discussion_by_system: UNDO_WORDS, withdrawal_reason_code: null },
        { discussion_state: 'withdrawn', discussion_event_no: 2, discussion_by_system: UNDO_WORDS, withdrawal_reason_code: 'marked_in_error' },
        { discussion_state: 'withdrawn', discussion_event_no: 2, discussion_by_system: UNDO_WORDS, withdrawal_reason_code: 'other',
          discussion_by_membership_id: 'membership-a' },
        { discussion_state: 'discussed', discussion_event_no: 1, discussion_by_system: null, discussion_by_membership_id: null },
      ]) {
        const item = await listed({ discussion_at: at, discussion_by_membership_id: null, ...row });
        expect([row, item.discussion, item.visibleToPatient]).toEqual([row, null, false]);
      }
    });
  });

  it('maps a missing consent to 403 PATIENT_ACCESS_DENIED', async () => {
    const s = setup([], Object.assign(new Error('PATIENT_ACCESS_DENIED'), { code: '42501' }));
    await expect(s.service.list(staffRequest(), PATIENT)).rejects.toMatchObject({ status: 403, code: 'PATIENT_ACCESS_DENIED' });
    expect(s.audit.recordRequestedPatient).toHaveBeenCalledWith(expect.objectContaining({ action: 'lab.result.discussion.list', outcome: 'denied',
      details: { code: 'PATIENT_ACCESS_DENIED', status: 403, limit: RESULT_DISCUSSION_PAGE_DEFAULT, cursor: false } }));
  });
});

describe('resultDiscussionProblem', () => {
  const db = (code: string, message: string) => Object.assign(new Error(message), { code });
  it.each([
    ['42501', 'PERMISSION_DENIED', 403, 'PERMISSION_DENIED'],
    ['42501', 'PATIENT_ACCESS_DENIED', 403, 'PATIENT_ACCESS_DENIED'],
    ['42501', 'PURPOSE_OF_USE_REQUIRED', 400, 'PURPOSE_OF_USE_REQUIRED'],
    ['42501', 'LAB_CONTEXT_REQUIRED', 503, 'LAB_SERVICE_UNAVAILABLE'],
    ['42501', 'permission denied for table result_discussion_events', 503, 'LAB_SERVICE_UNAVAILABLE'],
    ['22023', 'RESULT_DISCUSSION_INVALID', 400, 'RESULT_DISCUSSION_INVALID'],
    ['P0002', 'RESULT_NOT_FOUND', 404, 'RESULT_NOT_FOUND'],
    ['P0001', 'RESULT_VERSION_CHANGED', 409, 'RESULT_VERSION_CHANGED'],
    ['P0001', 'RESULT_NOT_RELEASED', 409, 'RESULT_NOT_RELEASED'],
    ['P0001', 'RESULT_ENTERED_IN_ERROR', 409, 'RESULT_ENTERED_IN_ERROR'],
    ['P0001', 'RESULT_NOT_DISCUSSED', 409, 'RESULT_NOT_DISCUSSED'],
    ['P0001', 'IDEMPOTENCY_KEY_REUSED', 409, 'IDEMPOTENCY_KEY_REUSED'],
    ['P0001', 'RESULT_DISCUSSION_CHANGED', 409, 'RESULT_DISCUSSION_CHANGED'],
    ['P0001', 'SOMETHING_ELSE', 503, 'LAB_SERVICE_UNAVAILABLE'],
    ['23505', 'duplicate key value violates unique constraint', 503, 'LAB_SERVICE_UNAVAILABLE'],
    ['40001', 'could not serialize access', 503, 'LAB_SERVICE_UNAVAILABLE'],
  ])('maps %s %s to %i %s, never with the database text', (sqlState, message, status, code) => {
    const problem = resultDiscussionProblem(db(sqlState, message));
    expect(problem).toMatchObject({ status, code });
    if (message.includes(' ')) expect(problem.message).not.toContain(message);
  });
  it('answers with the words both contracts quote, as sent: no full stop is added (Ola\'s call S5)', () => {
    for (const [sqlState, message, detail] of [
      ['42501', 'PERMISSION_DENIED', 'Required Lab permission is missing'],
      ['42501', 'PATIENT_ACCESS_DENIED', 'Patient access is not authorized'],
      ['42501', 'PURPOSE_OF_USE_REQUIRED', 'Direct care is required'],
      ['22023', 'RESULT_DISCUSSION_INVALID', 'The request is invalid'],
      // Also a withdrawal of a version never released (or never reported back released): no mark can be on it.
      ['P0002', 'RESULT_NOT_FOUND', 'The result was not found'],
      ['P0001', 'RESULT_VERSION_CHANGED', 'The result has a newer version; reload it'],
      // Also a routed result's version newer than the last one reported back.
      ['P0001', 'RESULT_NOT_RELEASED', 'This version of the result is not released'],
      ['P0001', 'RESULT_ENTERED_IN_ERROR', 'This result was entered in error'],
      ['P0001', 'RESULT_NOT_DISCUSSED', 'This result is not marked as discussed'],
      ['P0001', 'RESULT_DISCUSSION_CHANGED', 'The mark on this result was changed after this request; reload it'],
      ['P0001', 'IDEMPOTENCY_KEY_REUSED', 'The Idempotency-Key was used for another request'],
    ] as const) expect([message, resultDiscussionProblem(db(sqlState, message)).message]).toEqual([message, detail]);
  });
  it('maps an error without a SQLSTATE to unavailable and keeps a domain problem', () => {
    expect(resultDiscussionProblem(new Error('socket hang up'))).toMatchObject({ status: 503, code: 'LAB_SERVICE_UNAVAILABLE' });
    const own = new DomainProblem(400, 'X', 'x');
    expect(resultDiscussionProblem(own)).toBe(own);
  });
});

describe('The withdrawal reason codes (0179 D-D)', () => {
  it('are @hid/api-client\'s, in the same order', () => {
    expect([...WITHDRAWAL_REASON_CODES]).toEqual([...LAB_RESULT_DISCUSSION_REASON_CODES]);
    expect([...WITHDRAWAL_REASON_CODES]).toEqual(['marked_in_error', 'not_yet_discussed', 'wrong_patient', 'other']);
  });
});

describe('Request bodies (whitelist, forbidNonWhitelisted)', () => {
  const check = async (cls: new () => object, body: unknown) => (await validate(plainToInstance(cls, body) as object,
    { whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true })).map(e => e.property);

  it('accepts only an integer resultVersion of at least 1 for a mark', async () => {
    expect(await check(RecordResultDiscussionDto, { resultVersion: 1 })).toEqual([]);
    expect(await check(RecordResultDiscussionDto, { resultVersion: 0 })).toEqual(['resultVersion']);
    expect(await check(RecordResultDiscussionDto, { resultVersion: 1.5 })).toEqual(['resultVersion']);
    expect(await check(RecordResultDiscussionDto, { resultVersion: '1' })).toEqual(['resultVersion']);
    expect(await check(RecordResultDiscussionDto, { resultVersion: 1, note: 'extra' })).toEqual(['note']);
    // The database's bigint refused 1e19 (22003) and 1e21 (22P02) as a 503; a request now stops at 400 first.
    expect(await check(RecordResultDiscussionDto, { resultVersion: Number.MAX_SAFE_INTEGER })).toEqual([]);
    for (const resultVersion of [Number.MAX_SAFE_INTEGER + 1, 1e19, 1e21])
      expect([resultVersion, await check(RecordResultDiscussionDto, { resultVersion })]).toEqual([resultVersion, ['resultVersion']]);
  });

  it('takes a v4 cursor and a limit of 1 to 100 written in plain digits for the list, as ListLabImportsQueryDto', async () => {
    expect(await check(ListResultDiscussionsQueryDto, {})).toEqual([]);
    expect(await check(ListResultDiscussionsQueryDto, { cursor: '5c000000-0000-4000-8000-000000000001', limit: '100' })).toEqual([]);
    expect(plainToInstance(ListResultDiscussionsQueryDto, { limit: '7' }).limit).toBe(7);
    for (const limit of ['0', '101', '1.5', '-1', ' 5', 'ten', '1000'])
      expect([limit, await check(ListResultDiscussionsQueryDto, { limit })]).toEqual([limit, ['limit']]);
    expect(await check(ListResultDiscussionsQueryDto, { cursor: 'r-k-1' })).toEqual(['cursor']);
    expect(await check(ListResultDiscussionsQueryDto, { cursor: '5c000000-0000-1000-8000-000000000001' })).toEqual(['cursor']);
    expect(await check(ListResultDiscussionsQueryDto, { patientId: PATIENT })).toEqual(['patientId']);
  });

  it('requires a known reason code and a reason of 8 to 500 characters after trimming for a withdrawal', async () => {
    const ok = { resultVersion: 2, reasonCode: 'wrong_patient', reason: REASON };
    expect(await check(WithdrawResultDiscussionDto, ok)).toEqual([]);
    for (const code of ['marked_in_error', 'not_yet_discussed', 'wrong_patient', 'other'])
      expect(await check(WithdrawResultDiscussionDto, { ...ok, reasonCode: code })).toEqual([]);
    expect(await check(WithdrawResultDiscussionDto, { ...ok, reasonCode: 'changed_mind' })).toEqual(['reasonCode']);
    expect(await check(WithdrawResultDiscussionDto, { ...ok, reason: '   1234567   ' })).toEqual(['reason']);
    expect(await check(WithdrawResultDiscussionDto, { ...ok, reason: '   12345678   ' })).toEqual([]);
    expect(await check(WithdrawResultDiscussionDto, { ...ok, reason: 'y'.repeat(501) })).toEqual(['reason']);
    expect(await check(WithdrawResultDiscussionDto, { ...ok, reason: 12345678 })).toEqual(['reason']);
    expect(await check(WithdrawResultDiscussionDto, { ...ok, extra: true })).toEqual(['extra']);
    // PostgreSQL's text refuses a NUL (22021), which answered 503; and a version past an exact JavaScript integer.
    expect(await check(WithdrawResultDiscussionDto, { ...ok, reason: 'Synthetic\u0000withdrawal reason' })).toEqual(['reason']);
    expect(await check(WithdrawResultDiscussionDto, { ...ok, resultVersion: 1e19 })).toEqual(['resultVersion']);
  });
});

describe('A withdrawal reason counts characters (code points), as 0179 does (Ola\'s call S4)', () => {
  // U+1F9EA (test tube) is outside the Basic Multilingual Plane: two UTF-16 units, one character to the database.
  const TUBE = '\u{1F9EA}';
  const check = async (reason: string) => (await validate(plainToInstance(WithdrawResultDiscussionDto,
    { resultVersion: 1, reasonCode: 'other', reason }) as object)).map(e => e.property);
  const withdraw = async (reason: string) => {
    const s = setup([withdrawn]);
    const answer = s.service.withdraw(staffRequest(), PATIENT, RESULT, { resultVersion: 1, reasonCode: 'other', reason }, KEY);
    return { s, answer };
  };

  it('accepts 8 such characters (16 UTF-16 units) and 500 (1,000 units), and sends the trimmed text', async () => {
    for (const reason of [TUBE.repeat(8), TUBE.repeat(500), `  ${TUBE.repeat(8)}  `, `${TUBE.repeat(499)}a`]) {
      expect(await check(reason)).toEqual([]);
      const { s, answer } = await withdraw(reason);
      await expect(answer).resolves.toMatchObject({ state: 'withdrawn' });
      expect((s.query.mock.calls[0]! as unknown as [string, unknown[]])[1][4]).toBe(reason.trim());
    }
  });

  it('refuses 7 such characters (14 units: more than 8 units) and 501, before the database', async () => {
    for (const reason of [TUBE.repeat(7), `  ${TUBE.repeat(7)}  `, TUBE.repeat(501), `${TUBE.repeat(500)}a`]) {
      expect([[...reason.trim()].length, await check(reason)]).toEqual([[...reason.trim()].length, ['reason']]);
      const { s, answer } = await withdraw(reason);
      await expect(answer).rejects.toMatchObject({ status: 400, code: 'RESULT_DISCUSSION_INVALID' });
      expect(s.query).not.toHaveBeenCalled();
    }
  });

  it('bounds the text as sent at 500, as execution.dto.ts does, and the trimmed text at 8', async () => {
    expect(await check(` ${'a'.repeat(499)} `)).toEqual(['reason']);
    expect(await check(` ${'a'.repeat(498)} `)).toEqual([]);
    expect(await check(` ${TUBE.repeat(498)} `)).toEqual([]);
    expect(await check(` ${'a'.repeat(7)} `)).toEqual(['reason']);
  });

  it('counts a character with a variation selector as two, as the database does, where the request check counts one', async () => {
    // U+2764 U+FE0F: one character to MaxLength, two code points to the database's length().
    const heart = '\u2764\uFE0F';
    const reason = heart.repeat(250) + 'a';
    expect([...reason].length).toBe(501);
    expect(await check(reason)).toEqual([]);
    const { s, answer } = await withdraw(reason);
    await expect(answer).rejects.toMatchObject({ status: 400, code: 'RESULT_DISCUSSION_INVALID' });
    expect(s.query).not.toHaveBeenCalled();
    const { answer: fits } = await withdraw(heart.repeat(250));
    await expect(fits).resolves.toMatchObject({ state: 'withdrawn' });
  });
});

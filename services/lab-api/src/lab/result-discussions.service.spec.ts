import 'reflect-metadata';
import { join } from 'node:path';
import { LAB_RESULT_DISCUSSION_REASON_CODES } from '@hid/api-client';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import { requestDigest } from '../common/idempotency';
import { DomainProblem } from '../common/problem';
import { ListResultDiscussionsQueryDto, RecordResultDiscussionDto, RESULT_DISCUSSION_PAGE_DEFAULT, RESULT_DISCUSSION_PAGE_MAX,
  WITHDRAWAL_REASON_CODES, WithdrawResultDiscussionDto } from './dto/result-discussion.dto';
import { isGatedLabResult, PATIENT_LAB_JIT_OFF, PATIENT_SELF_LAB_QUERY, SENSITIVE_RANGE_SQL_PATTERN, SENSITIVE_TEST_SQL_PATTERN } from './patient-results.service';
import { RESULT_DISCUSSION_OWN_TEXT_QUERY, RESULT_DISCUSSION_PAGE_READ, ResultDiscussionsService,
  resultDiscussionProblem } from './result-discussions.service';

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

/**
 * The own-text lookup's answer (RESULT_DISCUSSION_OWN_TEXT_QUERY): each row asked for, gated by its own text when its id is
 * in ownText; no specimen and no earlier version holds one.
 */
const ownTextAnswer = (values: unknown[] | undefined, ownText: readonly string[]) => {
  const [, ids, versions] = values as [string, string[], string[]];
  return ids.map((id, i) => ({ result_id: id, result_version: versions[i], own_text: ownText.includes(id), specimen_text: false, earlier_held: false }));
};

function setup(rows: unknown[] = [], error?: unknown, ownText: readonly string[] = []) {
  const query = jest.fn(async (sql: string, values?: unknown[]) => {
    if (error) throw error;
    if (sql === RESULT_DISCUSSION_OWN_TEXT_QUERY) return { rows: ownTextAnswer(values, ownText) };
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
  finished_visit: true, replayed: false, record_patient_id: PATIENT };
const withdrawn = { event_id: 'e2', event_no: '2', state: 'withdrawn', occurred_at: '2026-11-04T10:00:00Z',
  finished_visit: true, replayed: false, record_patient_id: PATIENT };

describe('Marking a result as discussed with the patient', () => {
  it('calls the 0180 command with the patient, result, version, key and a stable digest, and audits ids only', async () => {
    const s = setup([recorded]);
    const answer = await s.service.record(staffRequest(), PATIENT, RESULT, { resultVersion: 2 }, KEY);
    expect(answer).toEqual({ resultId: RESULT, resultVersion: 2, state: 'discussed', eventNo: 1,
      discussedAt: '2026-11-04T09:00:00.000Z', fromMergedRecord: false, visibleToPatient: true, replayed: false });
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

  // The performing facility's own result of an order another facility routed to it (0180, D-F): that facility holds the visit.
  it('answers visibleToPatient null, never false, when 0180 does not know the visit, and audits finishedVisit null', async () => {
    for (const replayed of [false, true]) {
      const s = setup([{ ...recorded, finished_visit: null, replayed }]);
      await expect(s.service.record(staffRequest(), PATIENT, RESULT, { resultVersion: 1 }, KEY)).resolves
        .toEqual({ resultId: RESULT, resultVersion: 1, state: 'discussed', eventNo: 1, discussedAt: '2026-11-04T09:00:00.000Z',
          fromMergedRecord: false, visibleToPatient: null, replayed });
      expect(s.audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
        details: { resultVersion: 1, eventNo: 1, replayed, finishedVisit: null } }));
    }
    // A merged record's result stays false whatever the visit, and a row that does not say is not finished, not unknown.
    const merged = setup([{ ...recorded, finished_visit: null, record_patient_id: '5a000000-0000-4000-8000-0000000000aa' }]);
    await expect(merged.service.record(staffRequest(), PATIENT, RESULT, { resultVersion: 1 }, KEY)).resolves
      .toMatchObject({ fromMergedRecord: true, visibleToPatient: false });
    const { finished_visit: _none, ...silent } = recorded;
    await expect(setup([silent]).service.record(staffRequest(), PATIENT, RESULT, { resultVersion: 1 }, KEY)).resolves
      .toMatchObject({ visibleToPatient: false });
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

  it('refuses a repeated request whose version was entered in error since, never answering the mark again', async () => {
    const s = setup([recorded]);
    await expect(s.service.record(staffRequest(), PATIENT, RESULT, { resultVersion: 1 }, KEY)).resolves.toMatchObject({ state: 'discussed' });
    // 0180 refuses the same key and body from then on, as it refuses a first mark.
    s.query.mockRejectedValueOnce(Object.assign(new Error('RESULT_ENTERED_IN_ERROR'), { code: 'P0001' }));
    await expect(s.service.record(staffRequest(), PATIENT, RESULT, { resultVersion: 1 }, KEY))
      .rejects.toMatchObject({ status: 409, code: 'RESULT_ENTERED_IN_ERROR', message: 'This result was entered in error' });
    expect((s.query.mock.calls as unknown[][])[1]).toEqual((s.query.mock.calls as unknown[][])[0]);
    expect(s.audit.recordRequestedPatient).toHaveBeenCalledWith(expect.objectContaining({ action: 'lab.result.discussion.record', outcome: 'failure',
      details: { resultVersion: 1, code: 'RESULT_ENTERED_IN_ERROR', status: 409 } }));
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
        withdrawnAt: '2026-11-04T10:00:00.000Z', fromMergedRecord: false, visibleToPatient: false, replayed: false });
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

  it('answers visibleToPatient false also when 0180 does not know the visit, first sent or repeated', async () => {
    for (const replayed of [false, true]) {
      const s = setup([{ ...withdrawn, finished_visit: null, replayed }]);
      await expect(s.service.withdraw(staffRequest(), PATIENT, RESULT, input, KEY)).resolves
        .toMatchObject({ state: 'withdrawn', visibleToPatient: false, replayed });
    }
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
    discussion_by_system: null, withdrawal_reason_code: null, record_patient_id: PATIENT, on_merged_record: false, earlier_flags: [],
    // Filled for a routed row only: the result's own text as its route reported it back.
    reported_text: null, reported_unit: null, reported_range: null, earlier_texts: [], earlier_units: [], earlier_ranges: [] };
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
    // First, for its transaction only, no compiling of the plan. Then the first page: no cursor, and 201, the page's read of 200 with the one more that says more follow (0180's most).
    expect(s.query.mock.calls[0]).toEqual([PATIENT_LAB_JIT_OFF]);
    expect(s.query.mock.calls[1]).toEqual(['select * from lab.list_result_discussions($1,$2,$3)', [PATIENT, null, 201]]);
    expect(results.map(r => r.resultId)).toEqual(['r-hiv', 'r-k', 'r-psa']);
    expect(results[0]).toEqual({ resultId: 'r-hiv', resultVersion: 1, test: { codeSystem: 'http://loinc.org', code: '75622-1', name: 'HIV 1+2 Ab/Ag' },
      releasedAt: '2026-11-01T08:00:00.000Z', gate: { sensitive: true, critical: false, earlierVersion: false }, finishedVisit: true,
      discussion: { state: 'discussed', eventNo: 1, at: '2026-11-02T08:00:00.000Z', actorKind: 'staff', byMembershipId: 'membership-a',
        bySystem: null, reasonCode: null },
      fromMergedRecord: false, visibleToPatient: true });
    expect(results[1]).toMatchObject({ gate: { sensitive: false, critical: true, earlierVersion: false }, finishedVisit: false, visibleToPatient: false });
    expect(results[2]).toMatchObject({ discussion: { state: 'withdrawn', actorKind: 'staff', byMembershipId: 'membership-a', bySystem: null,
      reasonCode: 'marked_in_error' }, visibleToPatient: false });
    expect(s.audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
      action: 'lab.result.discussion.list', outcome: 'success', patientId: PATIENT,
      details: { recordCount: 3, readCount: 4, limit: RESULT_DISCUSSION_PAGE_DEFAULT, nextPage: false } }));
  });

  it('at the performing facility of a routed order: finishedVisit null, and visibleToPatient null only while a mark is active', async () => {
    const [marked, critical, withdrawnRow] = rows as [typeof rows[0], typeof rows[0], typeof rows[0]];
    const s = setup([{ ...marked, finished_visit: null }, { ...critical, result_id: 'r-held', finished_visit: null, discussion_state: null },
      { ...withdrawnRow, finished_visit: null }, { ...marked, result_id: 'r-merged', finished_visit: null, record_patient_id: 'p-other', on_merged_record: true },
      { ...marked, result_id: 'r-asked-merged', finished_visit: null, on_merged_record: true }]);
    const { results } = await s.service.list(staffRequest(), PATIENT);
    expect(results.map(r => [r.resultId, r.finishedVisit, r.discussion?.state ?? null, r.visibleToPatient])).toEqual([
      ['r-hiv', null, 'discussed', null], ['r-held', null, null, false], ['r-psa', null, 'withdrawn', false],
      ['r-merged', null, 'discussed', false], ['r-asked-merged', null, 'discussed', false]]);
    // Read off the page as JSON: null is there, not left out.
    expect(JSON.parse(JSON.stringify(results[0]))).toMatchObject({ finishedVisit: null, visibleToPatient: null });
  });

  describe('pages, as GET lab/imports pages (the clinical owner\'s call S2)', () => {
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
      expect((s.query.mock.calls[1] as unknown[])[1]).toEqual([PATIENT, CURSOR, 201]);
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
        if (sql === PATIENT_LAB_JIT_OFF || sql.includes('insert into audit')) return { rows: [] };
        if (sql === RESULT_DISCUSSION_OWN_TEXT_QUERY) return { rows: ownTextAnswer(values, []) };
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
        // The database's paging on 0180's key: newest release first (release time, then result id), after the key of the release
        // the cursor names. Releases never change; a correction is a new release of the same result.
        type Release = { release_id: string; result_id: string; at: number };
        const releases: Release[] = Array.from({ length: 6 }, (_, n) => ({ release_id: `rel-${n}`, result_id: `r-k-${n}`, at: 100 - n }));
        const listed = () => [...new Map([...releases].sort((a, b) => a.at - b.at).map(r => [r.result_id, r])).values()]
          .sort((a, b) => b.at - a.at || a.result_id.localeCompare(b.result_id));
        const query = jest.fn(async (sql: string, values: unknown[]) => {
          if (sql === PATIENT_LAB_JIT_OFF || sql.includes('insert into audit')) return { rows: [] };
          if (sql === RESULT_DISCUSSION_OWN_TEXT_QUERY) return { rows: ownTextAnswer(values, []) };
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
  // the clinical owner's call of 8 Dec 2026 (#258) lets a mark release it, so the clinician lists it to mark it.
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
      ['r-rvs', { codeSystem: null, code: null, name: 'Retroviral screening' }, { sensitive: true, critical: false, earlierVersion: false }],
      ['r-fbc', { codeSystem: null, code: null, name: 'Full blood count' }, { sensitive: true, critical: false, earlierVersion: false }],
      ['r-own-cd4', { codeSystem: 'HID-FACILITY', code: facilityCode, name: 'CD4 count' }, { sensitive: true, critical: false, earlierVersion: false }],
    ]);
  });

  // The clinical owner's call 1 on the review of the merge with #426 (#258, 8 Dec 2026), (a): a result with an ordinary name whose value,
  // unit, range or specimen names a sensitive test is held back from the patient until marked, so the list offers it.
  describe('a result held back only by its own text (the clinical owner\'s call 1 on the review of the merge, (a))', () => {
    // The own-text parts of a statement as written: each `coalesce(<column>,'') ~* '<pattern>'` (no pattern has a quote).
    const PART = /coalesce\((v\.text_value|v\.unit|v\.reference_range|s\.specimen_type),''\) ~\* '([^']*)'/g;
    const parts = (sql: string) => [...sql.matchAll(PART)].map(([written, column, pattern]) => ({ written: written!, column: column!, pattern: pattern! }));
    type Text = { text_value?: string | null; unit?: string | null; reference_range?: string | null; specimen_type?: string | null };
    const FIELD: Record<string, keyof Text> = { 'v.text_value': 'text_value', 'v.unit': 'unit', 'v.reference_range': 'reference_range',
      's.specimen_type': 'specimen_type' };
    /** What a statement's own-text parts answer for a result's text, read as PostgreSQL's ~* reads them (the patterns mean the same in both). */
    const ownTextOf = (sql: string, text: Text) => parts(sql).some(({ column, pattern }) => new RegExp(pattern, 'i').test(text[FIELD[column]!] ?? ''));
    // ehr-api's policy itself, as discussion-suite-fixtures.spec.ts loads it: its gatedLabResult reads the same four fields.
    const ehr = jest.requireActual(join(__dirname, '../../../ehr-api/src/ehr/patient-records/patient-evidence.policy.ts')) as {
      isSensitiveTest: (name: unknown) => boolean; SENSITIVE_RANGE_SQL_PATTERN: string };
    const ehrRange = new RegExp(ehr.SENSITIVE_RANGE_SQL_PATTERN, 'i');
    const ehrOwnText = (text: Text) => ehr.isSensitiveTest(text.text_value) || ehr.isSensitiveTest(text.specimen_type)
      || ehr.isSensitiveTest(text.unit) || ehrRange.test(text.reference_range ?? '');

    it('writes each part exactly as the patient query does, the range without the pregnancy words, and runs under the session', () => {
      const own = parts(RESULT_DISCUSSION_OWN_TEXT_QUERY), patient = parts(PATIENT_SELF_LAB_QUERY);
      // The specimen a second time: it is every version's, so the answer also says when it is what holds the result back.
      expect(own.map(part => [part.column, part.pattern === SENSITIVE_RANGE_SQL_PATTERN ? 'range' : part.pattern === SENSITIVE_TEST_SQL_PATTERN
        ? 'test' : 'other'])).toEqual([['v.text_value', 'test'], ['v.unit', 'test'], ['v.reference_range', 'range'], ['s.specimen_type', 'test'],
        ['s.specimen_type', 'test']]);
      expect(own.map(part => part.written)).toEqual([...patient.map(part => part.written), patient.at(-1)!.written]);
      expect(RESULT_DISCUSSION_OWN_TEXT_QUERY).not.toContain(`coalesce(v.reference_range,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'`);
      // The page's results at their listed versions, in one statement; the revision at that version, and its execution's specimen.
      expect(RESULT_DISCUSSION_OWN_TEXT_QUERY).toContain(' from unnest($1::uuid[],$2::uuid[],$3::bigint[]) page(patient_id,result_id,result_version)\n');
      expect(RESULT_DISCUSSION_OWN_TEXT_QUERY).toContain(' where v.result_id=page.result_id and v.version=page.result_version and v.patient_id=page.patient_id limit 1) v on true\n');
      expect(RESULT_DISCUSSION_OWN_TEXT_QUERY).toContain(' from lab.test_executions e where e.id=v.execution_id\n');
      expect(RESULT_DISCUSSION_OWN_TEXT_QUERY).toContain(' from lab.specimens s where s.id=e.specimen_id\n');
      expect(RESULT_DISCUSSION_OWN_TEXT_QUERY.match(/ limit 1\) (?:v|e|s) on true/g)).toHaveLength(3);
      // The versions released before the listed one: the patient query's own statement, on this result.
      const earlier = (sql: string) => sql.slice(sql.indexOf(' left join lateral(select true held'), sql.indexOf(' earlier on true'));
      expect(earlier(RESULT_DISCUSSION_OWN_TEXT_QUERY)).toBe(earlier(PATIENT_SELF_LAB_QUERY)
        .replace('x.result_id=r.id and x.patient_id=r.patient_id and x.facility_id=r.facility_id and x.result_version<rel.result_version',
          'x.result_id=page.result_id and x.patient_id=v.patient_id and x.facility_id=v.facility_id and x.result_version<page.result_version'));
      // Under the session's own read grant: tables only (row-level security), no function that could read past it, and no setting.
      expect(RESULT_DISCUSSION_OWN_TEXT_QUERY.match(/\blab\.[a-z_]+/g)).toEqual(['lab.result_revisions', 'lab.test_executions', 'lab.specimens',
        'lab.result_releases', 'lab.result_revisions']);
      expect(RESULT_DISCUSSION_OWN_TEXT_QUERY).not.toMatch(/\blab\.[a-z_]+\(|set_config|set (?:local )?role|security definer/i);
      // Only the answer leaves the database, never the text.
      expect(RESULT_DISCUSSION_OWN_TEXT_QUERY.startsWith('select page.result_id,page.result_version,\n (')).toBe(true);
      expect(RESULT_DISCUSSION_OWN_TEXT_QUERY.slice(0, RESULT_DISCUSSION_OWN_TEXT_QUERY.indexOf('\n from unnest('))).not.toMatch(/,v\.|,s\.|,earlier\.held,/);
      expect(RESULT_DISCUSSION_OWN_TEXT_QUERY).toContain(' specimen_text,earlier.held is not null earlier_held\n from unnest(');
    });

    // #426's own-text cases (the runtime check's, in PostgreSQL), each with whether the patient's page holds the result back.
    const CASES: [Text, boolean][] = [
      [{ text_value: 'HIV-1/2 antibodies: REACTIVE' }, true],
      [{ text_value: 'Malaria parasite seen (++)' }, false],
      [{ specimen_type: 'DBS' }, true],
      [{ specimen_type: 'Dried blood spot' }, true],
      [{ text_value: 'Hb SC' }, true],
      [{ unit: 'HIV-1 RNA copies/mL' }, true],
      [{ reference_range: 'Non-reactive (HIV-1/2)' }, true],
      [{ unit: 'x10^9/L', reference_range: 'Male 13-17, female 12-15' }, false],
      [{ text_value: 'Blood group could not be determined' }, false],
      [{ text_value: 'Determined reactive' }, true],
      [{ reference_range: 'Women (non-pregnant): 12-16 g/dL' }, false],
      [{ reference_range: 'Adult: 12-16; pregnancy: > 11' }, false],
      [{ reference_range: 'HIV negative (antenatal booking)' }, true],
      [{ text_value: 'Women (non-pregnant): 12-16 g/dL' }, true],
      [{ text_value: 'Determined positive' }, true],
      [{ reference_range: 'Antenatal booking: 11.0 or more' }, false],
      [{ reference_range: 'Antenatal screen: non-reactive' }, true],
      [{ reference_range: 'Pregnancy test: negative' }, true],
      [{ text_value: 'Determined result: positive' }, true],
      [{ text_value: null, unit: 'g/dL', reference_range: null, specimen_type: 'blood' }, false],
    ];

    it.each(CASES)('agrees with the patient query and ehr-api\'s policy on %j', (text, heldBack) => {
      expect([ownTextOf(RESULT_DISCUSSION_OWN_TEXT_QUERY, text), ownTextOf(PATIENT_SELF_LAB_QUERY, text), ehrOwnText(text)])
        .toEqual([heldBack, heldBack, heldBack]);
    });

    it('lists an ordinary-named result whose value, unit, range or specimen names a sensitive test, and leaves ordinary ones out', async () => {
      const blood = { text_value: null, unit: 'g/dL', reference_range: 'Male 13-17, female 12-15', specimen_type: 'blood' };
      // Each local row's text, as the session reads it. The lookup does not find a routed row (the Lab runtime cannot read
      // the performing facility's result): its text comes with the row, and this one's is ordinary.
      const local: Record<string, Text> = {
        'r-hb': blood,
        'r-value': { ...blood, text_value: 'HIV-1/2 antibodies: REACTIVE', unit: null, reference_range: null },
        'r-unit': { ...blood, unit: 'HIV-1 RNA copies/mL' },
        'r-range': { ...blood, reference_range: 'Non-reactive (HIV-1/2)' },
        'r-specimen': { ...blood, specimen_type: 'DBS' },
        'r-pregnancy-range': { ...blood, reference_range: 'Women (non-pregnant): 12-16 g/dL' },
        'r-k': blood,
        'r-k-text': { ...blood, text_value: 'Determined reactive', unit: null },
        'r-hiv': { ...blood, text_value: 'Reactive', unit: null },
      };
      const row = (result_id: string, test_name: string, abnormal_flag = 'normal', version = '2') => ({ ...base, result_id, result_version: version,
        release_id: `rel-${result_id}`, test_code: test_name === 'HIV 1+2 Ab/Ag' ? '75622-1' : '718-7', test_name, abnormal_flag });
      const rows = [row('r-hb', 'Haemoglobin'), row('r-value', 'Rapid test'), row('r-unit', 'Quantitative PCR'), row('r-range', 'Antibody screen'),
        row('r-specimen', 'PCR'), row('r-pregnancy-range', 'Haemoglobin'), row('r-k', 'Potassium', 'critical_candidate', '1'),
        row('r-k-text', 'Rapid test', 'critical_candidate'), row('r-routed', 'Routed Test 7'), row('r-hiv', 'HIV 1+2 Ab/Ag')];
      // Every name is ordinary to the list's test-and-flag gate but the last.
      expect(rows.map(r => isGatedLabResult(r.test_name, r.test_code, r.test_code_system, 'normal').sensitive))
        .toEqual([...Array(rows.length - 1).fill(false), true]);
      const query = jest.fn(async (sql: string, values: unknown[]) => {
        if (sql === PATIENT_LAB_JIT_OFF || sql.includes('insert into audit')) return { rows: [] };
        if (sql !== RESULT_DISCUSSION_OWN_TEXT_QUERY) return { rows };
        // The database's answer: the statement's own parts, as written, over each row it can read at the version asked.
        const [records, ids, versions] = values as [string[], string[], string[]];
        expect(records).toEqual(ids.map(() => PATIENT));
        return { rows: ids.flatMap((id, i) => local[id] ? [{ result_id: id, result_version: versions[i], own_text: ownTextOf(sql, local[id]!),
          specimen_text: false, earlier_held: false }] : []) };
      });
      const audit = { recordWithClient: jest.fn(async () => undefined), record: jest.fn(async () => undefined),
        recordRequestedPatient: jest.fn(async () => undefined) };
      const service = new ResultDiscussionsService({ withTransaction: async (_c: unknown, work: (c: unknown) => unknown) => work({ query }) } as never,
        audit as never);
      const { results, nextCursor } = await service.list(staffRequest(), PATIENT);
      expect(results.map(r => [r.resultId, r.gate])).toEqual([
        ['r-value', { sensitive: true, critical: false, earlierVersion: false }],
        ['r-unit', { sensitive: true, critical: false, earlierVersion: false }],
        ['r-range', { sensitive: true, critical: false, earlierVersion: false }],
        ['r-specimen', { sensitive: true, critical: false, earlierVersion: false }],
        ['r-k', { sensitive: false, critical: true, earlierVersion: false }],
        ['r-k-text', { sensitive: true, critical: true, earlierVersion: false }],
        ['r-hiv', { sensitive: true, critical: false, earlierVersion: false }],
      ]);
      expect(nextCursor).toBeNull();
      // Two statements in the list's transaction: the page, then one lookup of every row its test does not make sensitive
      // (not r-hiv), at the version the page shows.
      const statements = query.mock.calls.filter(([sql]) => sql !== PATIENT_LAB_JIT_OFF && !sql.includes('insert into audit'));
      expect(statements.map(([sql]) => sql === RESULT_DISCUSSION_OWN_TEXT_QUERY)).toEqual([false, true]);
      expect(statements[1]![1]).toEqual([rows.slice(0, -1).map(() => PATIENT), rows.slice(0, -1).map(r => r.result_id), rows.slice(0, -1).map(r => r.result_version)]);
      // The list item carries the test and the gate, never the text that gated it.
      expect(JSON.stringify(results)).not.toMatch(/REACTIVE|copies|Non-reactive|DBS|Women/);
      expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
        details: { recordCount: 7, readCount: 10, limit: RESULT_DISCUSSION_PAGE_DEFAULT, nextPage: false } }));
    });

    it('keys the answer on the result and the version the page shows, and asks nothing when every row is already sensitive', async () => {
      // The answer for another version of the result gates nothing.
      const s = setup([{ ...base, result_id: 'r-1', release_id: 'rel-1', result_version: '3', test_code: '718-7', test_name: 'Rapid test',
        abnormal_flag: 'normal' }]);
      s.query.mockImplementation(async (sql: string) => ({ rows: sql === RESULT_DISCUSSION_OWN_TEXT_QUERY
        ? [{ result_id: 'r-1', result_version: '2', own_text: true, specimen_text: true, earlier_held: true }] : sql.includes('insert into audit') ? [] : [
          { ...base, result_id: 'r-1', release_id: 'rel-1', result_version: '3', test_code: '718-7', test_name: 'Rapid test', abnormal_flag: 'normal' }] }));
      expect((await s.service.list(staffRequest(), PATIENT)).results).toEqual([]);
      const t = setup([{ ...base, result_id: 'r-1', release_id: 'rel-1', result_version: 3, test_code: '718-7', test_name: 'Rapid test',
        abnormal_flag: 'normal' }], undefined, ['r-1']);
      expect((await t.service.list(staffRequest(), PATIENT)).results.map(r => [r.resultId, r.resultVersion, r.gate]))
        .toEqual([['r-1', 3, { sensitive: true, critical: false, earlierVersion: false }]]);
      const u = setup([{ ...base, result_id: 'r-hiv', release_id: 'rel-hiv', test_code: '75622-1', test_name: 'HIV 1+2 Ab/Ag', abnormal_flag: 'normal' }]);
      await u.service.list(staffRequest(), PATIENT);
      expect(u.query.mock.calls.some(([sql]) => sql === RESULT_DISCUSSION_OWN_TEXT_QUERY)).toBe(false);
      const empty = setup([]);
      await expect(empty.service.list(staffRequest(), PATIENT)).resolves.toEqual({ results: [], nextCursor: null });
      expect(empty.query.mock.calls.some(([sql]) => sql === RESULT_DISCUSSION_OWN_TEXT_QUERY)).toBe(false);
    });

    // The clinical lead's decision: when any released version was held, for any reason, the newest released one needs a
    // mark too, so the list offers it, though it is itself neither sensitive nor critical.
    it('offers a corrected result an earlier released version of which was held, whatever held it', async () => {
      const row = (result_id: string, more: Record<string, unknown> = {}) => ({ ...base, result_id, release_id: `rel-${result_id}`,
        result_version: '3', test_code: '718-7', test_name: 'Haemoglobin', abnormal_flag: 'normal', ...more });
      // [row, what the own-text lookup answers for it (none: a routed row, or one its test already makes sensitive), its gate or null when left out]
      type Holds = { own_text?: boolean; specimen_text?: boolean; earlier_held?: boolean };
      const CASES: [ReturnType<typeof row>, Holds | null, object | null][] = [
        [row('r-plain'), {}, null],
        [row('r-corrected-ordinary', { earlier_flags: ['normal', 'low'] }), {}, null],
        [row('r-flag-then-none', { earlier_flags: ['critical_candidate'] }), { earlier_held: true }, { sensitive: false, critical: false, earlierVersion: true }],
        [row('r-text-then-none', { earlier_flags: ['normal'] }), { earlier_held: true }, { sensitive: false, critical: false, earlierVersion: true }],
        [row('r-three-versions', { earlier_flags: ['critical_candidate', 'normal'] }), { earlier_held: true }, { sensitive: false, critical: false, earlierVersion: true }],
        [row('r-text-now-only', { earlier_flags: ['normal'] }), { own_text: true }, { sensitive: true, critical: false, earlierVersion: false }],
        [row('r-critical-now-only', { abnormal_flag: 'critical_candidate', earlier_flags: ['low'] }), {}, { sensitive: false, critical: true, earlierVersion: false }],
        [row('r-critical-twice', { abnormal_flag: 'critical_candidate', earlier_flags: ['critical_candidate'] }), { earlier_held: true }, { sensitive: false, critical: true, earlierVersion: true }],
        // The specimen, the test's name and a missing code are every version's: they held the earlier one too.
        [row('r-specimen', { earlier_flags: ['normal'] }), { own_text: true, specimen_text: true }, { sensitive: true, critical: false, earlierVersion: true }],
        [row('r-specimen-once'), { own_text: true, specimen_text: true }, { sensitive: true, critical: false, earlierVersion: false }],
        [row('r-hiv', { test_name: 'HIV 1+2 Ab/Ag', earlier_flags: ['normal'] }), null, { sensitive: true, critical: false, earlierVersion: true }],
        [row('r-hiv-once', { test_name: 'HIV 1+2 Ab/Ag' }), null, { sensitive: true, critical: false, earlierVersion: false }],
        [row('r-name-only', { test_code: null, test_code_system: null, earlier_flags: ['normal'] }), null, { sensitive: true, critical: false, earlierVersion: true }],
        // An earlier release whose version could not be read: in doubt, held.
        [row('r-earlier-unread', { earlier_flags: ['normal', null] }), {}, { sensitive: false, critical: false, earlierVersion: true }],
        // A result reported back through an order route: the flags of its earlier released reports (its text has its own test below).
        [row('r-routed', { earlier_flags: ['critical_candidate'] }), null, { sensitive: false, critical: false, earlierVersion: true }],
        [row('r-routed-ordinary', { earlier_flags: ['high'] }), null, null],
        // On a merged record, as on the patient's own.
        [row('r-merged', { record_patient_id: '5a000000-0000-4000-8000-000000000002', earlier_flags: ['critical_candidate'] }), { earlier_held: true },
          { sensitive: false, critical: false, earlierVersion: true }],
      ];
      const query = jest.fn(async (sql: string, values: unknown[]) => {
        if (sql === PATIENT_LAB_JIT_OFF || sql.includes('insert into audit')) return { rows: [] };
        if (sql !== RESULT_DISCUSSION_OWN_TEXT_QUERY) return { rows: CASES.map(([listed]) => listed) };
        const [, ids] = values as [string[], string[]];
        return { rows: CASES.filter(([listed, holds]) => ids.includes(listed.result_id) && holds).map(([listed, holds]) => ({ result_id: listed.result_id,
          result_version: '3', own_text: false, specimen_text: false, earlier_held: false, ...holds })) };
      });
      const audit = { recordWithClient: jest.fn(async () => undefined), record: jest.fn(async () => undefined), recordRequestedPatient: jest.fn(async () => undefined) };
      const service = new ResultDiscussionsService({ withTransaction: async (_c: unknown, work: (c: unknown) => unknown) => work({ query }) } as never, audit as never);
      const { results } = await service.list(staffRequest(), PATIENT);
      const offered = CASES.filter(([, , gate]) => gate !== null);
      expect(results.map(r => [r.resultId, r.gate])).toEqual(offered.map(([listed, , gate]) => [listed.result_id, gate]));
      // A correction shown to nobody yet: unmarked, it is not visible to the patient, whatever made it be offered.
      expect(results.every(r => r.visibleToPatient === false)).toBe(true);
      expect(results.find(r => r.resultId === 'r-merged')).toMatchObject({ fromMergedRecord: true, visibleToPatient: false });
      // Still two reads (after the one setting), and the audit row counts as before.
      expect(query).toHaveBeenCalledTimes(3);
      expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
        details: expect.objectContaining({ recordCount: offered.length, readCount: CASES.length, nextPage: false }) }));
    });

    // A result reported back through an order route: the lookup cannot find it, and its text comes with the list's row.
    describe('a result reported back through an order route', () => {
      type Said = [text: string | null, unit: string | null, range: string | null];
      const ORDINARY: Said = ['Clear', 'g/L', 'Adult: 12-16; pregnancy: > 11'];
      /** A routed row as 0180 answers it: `said` is what was reported back, oldest first, the last one shown. */
      const routed = (result_id: string, said: Said[], more: Record<string, unknown> = {}) => {
        const shown = said.at(-1)!, earlier = said.slice(0, -1);
        return { ...base, result_id, release_id: `rel-${result_id}`, result_version: String(said.length), test_code: '718-7',
          test_name: 'Haemoglobin', abnormal_flag: 'normal', earlier_flags: earlier.map(() => 'normal'),
          reported_text: shown[0], reported_unit: shown[1], reported_range: shown[2],
          earlier_texts: earlier.map(v => v[0]), earlier_units: earlier.map(v => v[1]), earlier_ranges: earlier.map(v => v[2]), ...more };
      };
      const HELD: [string, Said][] = [['text', ['HIV-1/2 antibodies: REACTIVE', null, null]], ['unit', ['Seen', 'HIV-1 RNA copies/mL', null]],
        ['range', ['Seen', null, 'Non-reactive (HIV-1/2)']]];
      /** The list of these rows; the lookup finds none of them. */
      const listed = async (listedRows: Record<string, unknown>[]) => {
        const query = jest.fn(async (sql: string, _values?: unknown[]) =>
          ({ rows: sql.includes('insert into audit') || sql === RESULT_DISCUSSION_OWN_TEXT_QUERY ? [] : listedRows }));
        const audit = { recordWithClient: jest.fn(async () => undefined), record: jest.fn(async () => undefined),
          recordRequestedPatient: jest.fn(async () => undefined) };
        const service = new ResultDiscussionsService({ withTransaction: async (_c: unknown, work: (c: unknown) => unknown) => work({ query }) } as never,
          audit as never);
        return { answer: await service.list(staffRequest(), PATIENT), query, audit };
      };

      it.each(HELD)('offers one whose shown version is held by its own %s, as sensitive', async (_what, held) => {
        const { answer } = await listed([routed('r-once', [held]), routed('r-now', [ORDINARY, held]), routed('r-both', [held, held])]);
        expect(answer.results.map(r => [r.resultId, r.gate, r.visibleToPatient])).toEqual([
          ['r-once', { sensitive: true, critical: false, earlierVersion: false }, false],
          ['r-now', { sensitive: true, critical: false, earlierVersion: false }, false],
          ['r-both', { sensitive: true, critical: false, earlierVersion: true }, false],
        ]);
      });

      it.each(HELD)('offers the ordinary correction of one held by its own %s, as an earlier version that was held', async (_what, held) => {
        const marked = { discussion_state: 'discussed', discussion_event_no: 1, discussion_at: '2026-11-02T08:00:00Z',
          discussion_by_membership_id: 'membership-a' };
        const { answer } = await listed([routed('r-corrected', [held, ORDINARY]), routed('r-twice', [ORDINARY, held, ORDINARY]),
          routed('r-marked', [held, ORDINARY], marked)]);
        expect(answer.results.map(r => [r.resultId, r.gate, r.visibleToPatient])).toEqual([
          ['r-corrected', { sensitive: false, critical: false, earlierVersion: true }, false],
          ['r-twice', { sensitive: false, critical: false, earlierVersion: true }, false],
          ['r-marked', { sensitive: false, critical: false, earlierVersion: true }, true],
        ]);
      });

      it('leaves out an ordinary one and its ordinary correction, also with nothing reported but the value', async () => {
        const { answer } = await listed([routed('r-ordinary', [ORDINARY]), routed('r-corrected', [ORDINARY, ['Cloudy', 'g/L', '12-16']]),
          routed('r-bare', [[null, null, null], [null, null, null]])]);
        expect(answer).toEqual({ results: [], nextCursor: null });
      });

      it('holds exactly what the patient query holds, field by field, except the specimen type, which is not reported', async () => {
        for (const [text, heldBack] of CASES.filter(([text]) => !/DBS|blood spot/i.test(text.specimen_type ?? ''))) {
          const said: Said = [text.text_value ?? null, text.unit ?? null, text.reference_range ?? null];
          const { answer } = await listed([routed('r', [said]), routed('r-then', [said, ORDINARY])]);
          expect([text, answer.results.map(r => [r.resultId, r.gate])]).toEqual([text, heldBack ? [
            ['r', { sensitive: true, critical: false, earlierVersion: false }],
            ['r-then', { sensitive: false, critical: false, earlierVersion: true }]] : []]);
        }
      });

      it('never lets the reported text out: not in the answer, not in the audit row, and it is not sent back to the database', async () => {
        const said: Said[] = [['SYNTHETIC-A HIV reactive', 'SYNTHETIC-B', 'SYNTHETIC-C'], ['SYNTHETIC-D', 'SYNTHETIC-E', 'SYNTHETIC-F']];
        const { answer, query, audit } = await listed([routed('r-corrected', said), routed('r-now', [...said].reverse())]);
        expect(answer.results.map(r => r.resultId)).toEqual(['r-corrected', 'r-now']);
        expect(Object.keys(answer.results[0]!).sort()).toEqual(['discussion', 'finishedVisit', 'fromMergedRecord', 'gate', 'releasedAt', 'resultId',
          'resultVersion', 'test', 'visibleToPatient']);
        expect(JSON.stringify([answer, query.mock.calls, audit.recordWithClient.mock.calls, audit.record.mock.calls,
          audit.recordRequestedPatient.mock.calls])).not.toContain('SYNTHETIC-');
        expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
          details: { recordCount: 2, readCount: 2, limit: RESULT_DISCUSSION_PAGE_DEFAULT, nextPage: false } }));
      });
    });

    it('answers a lookup the session cannot make as the list\'s refusal, audited after the rollback', async () => {
      const s = setup([{ ...base, result_id: 'r-1', release_id: 'rel-1', test_code: '718-7', test_name: 'Rapid test', abnormal_flag: 'normal' }]);
      s.query.mockImplementation(async (sql: string) => {
        if (sql === RESULT_DISCUSSION_OWN_TEXT_QUERY) throw Object.assign(new Error('permission denied for table specimens'), { code: '42501' });
        return { rows: sql.includes('insert into audit') ? [] : [{ ...base, result_id: 'r-1', release_id: 'rel-1', test_code: '718-7',
          test_name: 'Rapid test', abnormal_flag: 'normal' }] };
      });
      await expect(s.service.list(staffRequest(), PATIENT)).rejects.toMatchObject({ status: 503, code: 'LAB_SERVICE_UNAVAILABLE' });
      expect(s.audit.recordWithClient).not.toHaveBeenCalled();
      expect(s.audit.recordRequestedPatient).toHaveBeenCalledWith(expect.objectContaining({ action: 'lab.result.discussion.list', outcome: 'failure' }));
    });
  });

  /**
   * Joined records (0175; 0180's D-C): the database answers the record each result is on. A held result of a record merged
   * into the patient's is offered like the patient's own; what the answer says of it, and what the audit names, is here
   * (that the database finds, marks and withdraws it, and what the undo of the merge does, is the suite's section E).
   */
  describe('a record merged into the patient\'s (0175)', () => {
    const MERGED = '5a000000-0000-4000-8000-00000000000f';
    const k = (id: string, extra: Record<string, unknown> = {}) => ({ ...base, result_id: id, release_id: `rel-${id}`, test_code: '2823-3',
      test_name: 'Potassium', abnormal_flag: 'critical_candidate', on_merged_record: extra.record_patient_id === MERGED, ...extra });
    const marked = { discussion_state: 'discussed', discussion_event_no: 1, discussion_at: '2026-11-02T08:00:00Z',
      discussion_by_membership_id: 'membership-a' };

    it('offers its held results beside the patient\'s own, says which they are, and never shows them as visible to the patient', async () => {
      const s = setup([k('own', marked), k('merged-held', { record_patient_id: MERGED }),
        k('merged-marked', { record_patient_id: MERGED, ...marked }), { ...k('merged-ordinary', { record_patient_id: MERGED }),
          test_code: '718-7', test_name: 'Haemoglobin', abnormal_flag: 'normal' }]);
      const answer = await s.service.list(staffRequest(), PATIENT);
      expect(answer.results.map(r => [r.resultId, r.gate.critical, r.finishedVisit, r.discussion?.state ?? null, r.fromMergedRecord,
        r.visibleToPatient])).toEqual([
        ['own', true, true, 'discussed', false, true],
        ['merged-held', true, true, null, true, false],
        ['merged-marked', true, true, 'discussed', true, false],
      ]);
      // The chart's patient is asked for, once; the merged record's id is in no answer, only in the audit row.
      expect(s.query.mock.calls[1]).toEqual(['select * from lab.list_result_discussions($1,$2,$3)', [PATIENT, null, 201]]);
      expect(JSON.stringify(answer)).not.toContain(MERGED);
      expect(s.audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ patientId: PATIENT,
        details: { recordCount: 3, readCount: 4, limit: RESULT_DISCUSSION_PAGE_DEFAULT, nextPage: false, viaMerge: true,
          sourcePatientIds: [MERGED] } }));
    });

    it('holds one back by its own text too: the lookup asks for each result on the record it is on', async () => {
      const row = (id: string, record: string) => ({ ...k(id, { record_patient_id: record }), test_code: '718-7', test_name: 'Rapid test',
        abnormal_flag: 'normal' });
      const s = setup([row('own', PATIENT), row('merged', MERGED)], undefined, ['merged']);
      const { results } = await s.service.list(staffRequest(), PATIENT);
      expect(results.map(r => [r.resultId, r.gate, r.fromMergedRecord])).toEqual([['merged', { sensitive: true, critical: false, earlierVersion: false }, true]]);
      expect(s.query.mock.calls[2]).toEqual([RESULT_DISCUSSION_OWN_TEXT_QUERY, [[PATIENT, MERGED], ['own', 'merged'], ['1', '1']]]);
    });

    it('marks and withdraws one by the patient\'s own id; not visible to the patient, and the audit names the record', async () => {
      const s = setup([{ ...recorded, record_patient_id: MERGED }]);
      const answer = await s.service.record(staffRequest(), PATIENT, RESULT, { resultVersion: 2 }, KEY);
      expect(answer).toMatchObject({ state: 'discussed', fromMergedRecord: true, visibleToPatient: false });
      expect((s.query.mock.calls[0] as unknown[])[1]).toEqual([PATIENT, RESULT, 2, KEY, expect.any(String)]);
      expect(s.audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ patientId: PATIENT,
        details: { resultVersion: 2, eventNo: 1, replayed: false, finishedVisit: true, viaMerge: true, recordPatientId: MERGED } }));
      const w = setup([{ ...withdrawn, record_patient_id: MERGED }]);
      const taken = await w.service.withdraw(staffRequest(), PATIENT, RESULT, { resultVersion: 2, reasonCode: 'wrong_patient', reason: REASON }, KEY);
      expect(taken).toMatchObject({ state: 'withdrawn', fromMergedRecord: true, visibleToPatient: false });
      expect(w.audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ patientId: PATIENT,
        details: { resultVersion: 2, eventNo: 2, replayed: false, reasonCode: 'wrong_patient', viaMerge: true, recordPatientId: MERGED } }));
      expect(JSON.stringify([answer, taken])).not.toContain(MERGED);
    });

    it('after the undo of the merge the patient\'s doctor gets 404 for it, also for a request sent again', async () => {
      const s = setup([], Object.assign(new Error('RESULT_NOT_FOUND'), { code: 'P0002' }));
      await expect(s.service.record(staffRequest(), PATIENT, RESULT, { resultVersion: 2 }, KEY))
        .rejects.toMatchObject({ status: 404, code: 'RESULT_NOT_FOUND' });
      expect(s.audit.recordRequestedPatient).toHaveBeenCalledWith(expect.objectContaining({ outcome: 'failure', patientId: PATIENT,
        details: { resultVersion: 2, code: 'RESULT_NOT_FOUND', status: 404 } }));
    });

    it('shows the withdrawal the undo of the merge wrote: by the system, with its words and no member', async () => {
      const words = 'Withdrawn by Health ID: the two joined patient records were separated again';
      const s = setup([k('own', { discussion_state: 'withdrawn', discussion_event_no: '2', discussion_at: '2026-11-05T08:00:00Z',
        discussion_by_system: words, withdrawal_reason_code: 'other' })]);
      const { results } = await s.service.list(staffRequest(), PATIENT);
      expect(results[0]).toMatchObject({ fromMergedRecord: false, visibleToPatient: false, discussion: { state: 'withdrawn', eventNo: 2,
        at: '2026-11-05T08:00:00.000Z', actorKind: 'system', byMembershipId: null, bySystem: words, reasonCode: 'other' } });
    });

    it('takes a row that names no record as one that is not the patient\'s own (the safe direction)', async () => {
      const { record_patient_id: _none, ...row } = k('own', marked);
      const { results } = await setup([row]).service.list(staffRequest(), PATIENT);
      expect(results[0]).toMatchObject({ fromMergedRecord: true, visibleToPatient: false });
    });

    it('asked for by the merged record\'s own id: its rows are that record\'s own, and none is visible to the patient, marked or not', async () => {
      const s = setup([k('marked', { on_merged_record: true, ...marked }), k('held', { on_merged_record: true })]);
      const { results } = await s.service.list(staffRequest(), PATIENT);
      expect(results.map(r => [r.resultId, r.discussion?.state ?? null, r.fromMergedRecord, r.visibleToPatient])).toEqual([
        ['marked', 'discussed', false, false], ['held', null, false, false]]);
      // A row that does not say counts as one on a merged record.
      const { on_merged_record: _none, ...row } = k('own', marked);
      expect((await setup([row]).service.list(staffRequest(), PATIENT)).results[0]).toMatchObject({ visibleToPatient: false });
    });

    it('the patient\'s own page follows no merge link: it reads the session\'s own record and asks the gate for that one only', () => {
      expect(PATIENT_SELF_LAB_QUERY).not.toMatch(/patient_record_ids|patient_merges|merged/i);
      expect(PATIENT_SELF_LAB_QUERY).toContain('lab.patient_self_result_gates($1,');
    });
  });

  describe('who wrote the latest event (0180\'s actor_kind)', () => {
    const UNDO_WORDS = 'Withdrawn by the owner-signed undo of 0180';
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

    it('shows no discussion for a row 0180\'s actor CHECK refuses, so the result is never shown as visible on it', async () => {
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
  it('answers with the words both contracts quote, as sent: no full stop is added (the clinical owner\'s call S5)', () => {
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

describe('The withdrawal reason codes (0180 D-D)', () => {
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

describe('A withdrawal reason counts characters (code points), as 0180 does (the clinical owner\'s call S4)', () => {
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

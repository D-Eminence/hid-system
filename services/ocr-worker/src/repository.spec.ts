import type { OcrWorkerConfig } from './config';
import { PostgresWorkerRepository } from './repository';
import type { ClaimedOcrJob } from './types';

const mockQuery = jest.fn();
const mockClientQuery = jest.fn();
const mockRelease = jest.fn();
jest.mock('pg', () => ({
  Pool: jest.fn().mockImplementation(() => ({ query: mockQuery, on: jest.fn(), end: jest.fn(),
    connect: jest.fn().mockResolvedValue({ query: mockClientQuery, release: mockRelease }) })),
}));

const config = {
  OCR_WORKER_DATABASE_URL: 'postgresql://worker@localhost/hid', OCR_WORKER_SUBJECT: 'workload:ocr-worker',
  OCR_WORKER_DATABASE_SSL: false, OCR_WORKER_POOL_MAX: 1,
} as OcrWorkerConfig;

describe('PostgresWorkerRepository queue metrics', () => {
  beforeEach(() => mockQuery.mockReset());

  it('reads queue depth and age from the aggregate command, not from ocr.jobs', async () => {
    mockQuery.mockResolvedValue({ rows: [{ queue_depth: '7', oldest_queue_age_seconds: '7260' }] });
    const repository = new PostgresWorkerRepository(config);

    await expect(repository.metrics()).resolves.toEqual({ queueDepth: 7, oldestQueueAgeSeconds: 7260 });

    expect(mockQuery).toHaveBeenCalledTimes(1);
    const sql = String(mockQuery.mock.calls[0]?.[0]);
    expect(sql).toMatch(/\bfrom\s+ocr\.worker_queue_metrics\(\)/);
    expect(sql).not.toMatch(/\bocr\.jobs\b/);
  });

  it('fails rather than reporting an empty queue when the command returns no row', async () => {
    mockQuery.mockResolvedValue({ rows: [] });
    const repository = new PostgresWorkerRepository(config);

    await expect(repository.metrics()).rejects.toThrow('OCR queue metrics returned no row');
  });
});

describe('PostgresWorkerRepository page allowance (migration 0107)', () => {
  const job = { jobId: '00000000-0000-4000-8000-000000000001', claimToken: '00000000-0000-4000-8000-000000000002',
    correlationId: 'ocr-worker-correlation' } as ClaimedOcrJob;
  const row = { pages_used: 12, pages_limit: 500, resets_on: '2026-12-01', paused: false };
  beforeEach(() => {
    mockClientQuery.mockReset();
    mockClientQuery.mockImplementation(async (sql: string) => {
      if (/ocr\.pause_worker_job_for_allowance/.test(sql)) return { rows: [{ resume_at: new Date('2026-11-30T23:00:00Z') }] };
      if (/ocr\.(worker_page_allowance|record_worker_pages)/.test(sql)) return { rows: [row] };
      return { rows: [] };
    });
  });

  function calls() { return mockClientQuery.mock.calls.map(([sql, params]) => [String(sql), params]); }

  it('reads the allowance inside the worker transaction with actor subject and correlation', async () => {
    const repository = new PostgresWorkerRepository(config);
    await expect(repository.pageAllowance(job)).resolves.toEqual({ pagesUsed: 12, pagesLimit: 500,
      resetsOn: '2026-12-01', paused: false });
    const [begin, setConfig, call, commit] = calls();
    expect(begin![0]).toBe('begin');
    expect(setConfig![0]).toMatch(/set_config\('app\.actor_subject'.*set_config\('app\.correlation_id'/);
    expect(setConfig![1]).toEqual(['workload:ocr-worker', 'ocr-worker-correlation']);
    expect(call![0]).toMatch(/from ocr\.worker_page_allowance\(\$1, \$2\)/);
    expect(call![1]).toEqual([job.jobId, job.claimToken]);
    expect(commit![0]).toBe('commit');
  });

  it('records pages with the correlation id and pauses until the returned time', async () => {
    const repository = new PostgresWorkerRepository(config);
    await repository.recordPages(job, 3);
    expect(calls()[2]![1]).toEqual([job.jobId, job.claimToken, 3, job.correlationId]);
    mockClientQuery.mockClear();
    await expect(repository.pauseForAllowance(job)).resolves.toEqual(new Date('2026-11-30T23:00:00Z'));
    expect(calls()[2]![0]).toMatch(/ocr\.pause_worker_job_for_allowance\(\$1, \$2, \$3\)/);
  });

  it('answers null when the pause changed nothing (allowance no longer used up or pages already counted)', async () => {
    const repository = new PostgresWorkerRepository(config);
    mockClientQuery.mockImplementation(async (sql: string) => ({ rows: /pause_worker_job_for_allowance/.test(sql)
      ? [{ resume_at: null }] : [] }));
    await expect(repository.pauseForAllowance(job)).resolves.toBeNull();
  });

  it('fails rather than guessing when the allowance command returns no row or a bad one', async () => {
    const repository = new PostgresWorkerRepository(config);
    mockClientQuery.mockImplementation(async (sql: string) => ({ rows: /allowance/.test(sql) ? [] : [] }));
    await expect(repository.pageAllowance(job)).rejects.toThrow('OCR page allowance returned no row');
    mockClientQuery.mockImplementation(async (sql: string) => ({ rows: /allowance/.test(sql)
      ? [{ ...row, paused: 'yes' }] : [] }));
    await expect(repository.pageAllowance(job)).rejects.toThrow('invalid row');
    expect(calls().some(([sql]) => sql === 'rollback')).toBe(true);
  });
});

describe('PostgresWorkerRepository fair claim and AI use (migration 0107)', () => {
  const job = { jobId: '00000000-0000-4000-8000-000000000001', claimToken: '00000000-0000-4000-8000-000000000002',
    correlationId: 'ocr-worker-correlation' } as ClaimedOcrJob;
  beforeEach(() => {
    mockClientQuery.mockReset();
    mockClientQuery.mockResolvedValue({ rows: [] });
  });
  function calls() { return mockClientQuery.mock.calls.map(([sql, params]) => [String(sql), params]); }

  it('claims through ocr.claim_worker_job_fair with the per-facility cap, never the unfair claim', async () => {
    const repository = new PostgresWorkerRepository(config);
    await expect(repository.claim('textract', 300, 2, 'ocr-worker-claim')).resolves.toBeNull();
    const [begin, setConfig, call, commit] = calls();
    expect(begin![0]).toBe('begin');
    expect(setConfig![1]).toEqual(['workload:ocr-worker', 'ocr-worker-claim']);
    expect(call![0]).toBe('select * from ocr.claim_worker_job_fair($1, $2, $3)');
    expect(call![1]).toEqual(['textract', 300, 2]);
    expect(commit![0]).toBe('commit');
  });

  it('maps a fairly claimed job', async () => {
    mockClientQuery.mockImplementation(async (sql: string) => ({ rows: /claim_worker_job_fair/.test(sql) ? [{
      job_id: job.jobId, facility_id: 'f', document_id: 'd', patient_id: null, storage_bucket: 'b', storage_key: 'k',
      object_version_id: 'v', source_sha256_hex: 'a'.repeat(64), size_bytes: '42', media_type: 'image/png',
      provider: 'textract', attempt_no: 1, max_attempts: 3, claim_token: job.claimToken,
      claim_expires_at: new Date('2026-11-03T10:05:00Z'), correlation_id: 'ocr-worker-claim' }] : [] }));
    const claimed = await new PostgresWorkerRepository(config).claim('textract', 300, 2, 'ocr-worker-claim');
    expect(claimed).toMatchObject({ jobId: job.jobId, sizeBytes: 42, claimToken: job.claimToken });
  });

  it('records one model\'s use for the held claim with counts only and the correlation id', async () => {
    await new PostgresWorkerRepository(config).recordAiUsage(job, { model: 'claude-sonnet-5-5', requests: 2,
      inputTokens: 1200, outputTokens: 400, cacheReadTokens: 3000, cacheWriteTokens: 15 });
    const call = calls()[2]!;
    expect(call[0]).toBe('select ocr.record_worker_ai_usage($1,$2,$3,$4,$5,$6,$7,$8,$9)');
    expect(call[1]).toEqual([job.jobId, job.claimToken, 'claude-sonnet-5-5', 2, 1200, 400, 3000, 15, job.correlationId]);
    expect(calls()[3]![0]).toBe('commit');
  });
});

describe('PostgresWorkerRepository saved reading corrections backstop (0174)', () => {
  beforeEach(() => { mockClientQuery.mockReset(); mockRelease.mockReset(); });

  it('calls the worker command in its own transaction with the worker subject and answers its count', async () => {
    mockClientQuery.mockImplementation(async (sql: string) =>
      (sql.includes('purge_deleted_reading_corrections') ? { rows: [{ removed: 3 }] } : { rows: [] }));
    const repository = new PostgresWorkerRepository(config);
    await expect(repository.purgeDeletedReadingCorrections(10_000, 'ocr-source-deletion-test')).resolves.toBe(3);
    const sqls = mockClientQuery.mock.calls.map(([sql]) => String(sql));
    expect(sqls[0]).toBe('begin');
    expect(mockClientQuery.mock.calls[1]?.[1]).toEqual(['workload:ocr-worker', 'ocr-source-deletion-test']);
    expect(sqls[2]).toBe('select ocr.purge_deleted_reading_corrections($1) as removed');
    expect(mockClientQuery.mock.calls[2]?.[1]).toEqual([10_000]);
    expect(sqls.at(-1)).toBe('commit');
    expect(mockRelease).toHaveBeenCalledTimes(1);
  });

  it('rolls back and fails on a count that is not a whole number', async () => {
    mockClientQuery.mockImplementation(async (sql: string) =>
      (sql.includes('purge_deleted_reading_corrections') ? { rows: [{ removed: -1 }] } : { rows: [] }));
    const repository = new PostgresWorkerRepository(config);
    await expect(repository.purgeDeletedReadingCorrections(10, 'ocr-source-deletion-test'))
      .rejects.toThrow('OCR reading corrections purge returned an invalid count');
    expect(mockClientQuery.mock.calls.map(([sql]) => String(sql)).at(-1)).toBe('rollback');
  });
});

describe('PostgresWorkerRepository unchecked learning purge (0174)', () => {
  const FIRST = '00000000-0000-4000-8000-00000000000a';
  const SECOND = '00000000-0000-4000-8000-00000000000b';
  beforeEach(() => { mockClientQuery.mockReset(); mockRelease.mockReset(); });

  it('calls the worker command in its own transaction with the worker subject and answers both counts and where it stopped', async () => {
    mockClientQuery.mockImplementation(async (sql: string) =>
      (sql.includes('purge_unchecked_learning') ? { rows: [{ documents: 3, pending: 1, last_document: SECOND }] } : { rows: [] }));
    await expect(new PostgresWorkerRepository(config).purgeUncheckedLearning(200, FIRST, 'ocr-source-deletion-test'))
      .resolves.toEqual({ documents: 3, pending: 1, last: SECOND });
    const sqls = mockClientQuery.mock.calls.map(([sql]) => String(sql));
    expect(mockClientQuery.mock.calls[1]?.[1]).toEqual(['workload:ocr-worker', 'ocr-source-deletion-test']);
    expect(sqls[2]).toBe('select documents, pending, last_document from ocr.purge_unchecked_learning($1, $2)');
    expect(mockClientQuery.mock.calls[2]?.[1]).toEqual([200, FIRST]);
    expect(sqls.at(-1)).toBe('commit');
  });

  it.each([FIRST, SECOND])('refuses a page that ends no further than the one before (%s)', async (after) => {
    mockClientQuery.mockImplementation(async (sql: string) =>
      (sql.includes('purge_unchecked_learning') ? { rows: [{ documents: 0, pending: 0, last_document: FIRST }] } : { rows: [] }));
    await expect(new PostgresWorkerRepository(config).purgeUncheckedLearning(200, after, 'round'))
      .rejects.toThrow('OCR unchecked learning purge went back');
  });

  it.each([[[]], [[{ documents: -1, pending: 0 }]], [[{ documents: 1, pending: 'x' }]]])(
    'rolls back and fails on %j, which is no count', async (rows) => {
      mockClientQuery.mockImplementation(async (sql: string) =>
        ({ rows: sql.includes('purge_unchecked_learning') ? rows : [] }));
      await expect(new PostgresWorkerRepository(config).purgeUncheckedLearning(10, null, 'round'))
        .rejects.toThrow('OCR unchecked learning purge returned an invalid count');
      expect(mockClientQuery.mock.calls.map(([sql]) => String(sql)).at(-1)).toBe('rollback');
    });
});

describe('PostgresWorkerRepository 180-day purges (migrations 0172 and 0173)', () => {
  const answering = (failing: RegExp | null) => async (sql: string) => {
    if (failing?.test(sql)) throw Object.assign(new Error('Fictional failure'), { code: '57014' });
    return { rows: /as removed/.test(sql) ? [{ removed: 2 }] : [] };
  };
  const purges = () => mockClientQuery.mock.calls.map(([sql]) => String(sql)).filter((sql) => /as removed/.test(sql));
  const both = ['select ocr.purge_correction_observations($1) as removed',
    'select ocr.purge_learning_showings($1) as removed'];
  beforeEach(() => mockClientQuery.mockReset());

  it('runs both and counts what they deleted', async () => {
    mockClientQuery.mockImplementation(answering(null));
    await expect(new PostgresWorkerRepository(config).purgeLearningObservations(100, 'round')).resolves.toBe(4);
    expect(purges()).toEqual(both);
  });

  it.each([/purge_correction_observations/, /purge_learning_showings/])('runs the other when %p fails, then says so',
    async (failing) => {
      mockClientQuery.mockImplementation(answering(failing));
      await expect(new PostgresWorkerRepository(config).purgeLearningObservations(100, 'round'))
        .rejects.toMatchObject({ code: '57014' });
      expect(purges()).toEqual(both);
      const sqls = mockClientQuery.mock.calls.map(([sql]) => String(sql));
      expect([sqls.filter((sql) => sql === 'commit').length, sqls.filter((sql) => sql === 'rollback').length])
        .toEqual([1, 1]);
    });
});

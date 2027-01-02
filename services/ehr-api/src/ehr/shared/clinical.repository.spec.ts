import { NotFoundException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { DomainProblem } from '../../common/problem';
import { offlineAuditDetails, type DataAccessContext } from '../../common/request-context';
import { CHART_READABLE_SQL, CHART_WRITABLE_SQL } from './chart-readable';
import { ClinicalRepository, type OperationResult } from './clinical.repository';

/*
 * The access can end between Identity's yes and the read. The row policies
 * then hide every row and nothing fails, so the repository asks their rule
 * itself: the answer is a 403 with one denied row, never an empty list, a 404
 * or a success row. Fictional identifiers.
 */
const patientId = '123e4567-e89b-42d3-a456-426614175001';
const facilityId = '123e4567-e89b-42d3-a456-426614175002';
const context = { correlationId: 'late-refusal-0001', facilityId, membershipId: '123e4567-e89b-42d3-a456-426614175003',
  purposeOfUse: 'direct-care', actor: { id: 'account', subject: 'staff:fictional', accountId: 'account', roles: ['doctor'],
    permissions: [], facilityIds: [facilityId], facilities: [], authenticationMethod: 'local' },
} as unknown as DataAccessContext;
const event = { action: 'ehr.vital.latest', resourceType: 'vital', details: { asked: 'latest' } };
const consentRequired = { status: 403, code: 'CONSENT_REQUIRED', message: 'Active consent and facility membership are required' };
const notFound = { status: 404, code: 'CLINICAL_RESOURCE_NOT_FOUND' };

type Row = { action: string; outcome: string; patientId?: string; resourceId?: string; details: Record<string, unknown> };

/**
 * `readable` answers the rule's question in order, one answer per question
 * (the last one stays). A transaction that throws takes its audit rows back,
 * as the database does; `rows` is what was kept.
 */
function harness(readable: boolean[], decision: { allowed: boolean; breakGlass?: boolean } = { allowed: true, breakGlass: false }) {
  const rows: Row[] = [];
  const transactions: string[][] = [];
  const kept: string[] = [];
  let asked = 0;
  const withTransaction = jest.fn(async (_context: unknown, operation: (client: PoolClient) => Promise<unknown>) => {
    const statements: string[] = [];
    const written: Row[] = [];
    transactions.push(statements);
    const client = { written, query: async (sql: string, values: unknown[]) => {
      statements.push(sql);
      if (sql !== CHART_READABLE_SQL && sql !== CHART_WRITABLE_SQL) return { rows: [], rowCount: 0 };
      expect(values).toEqual([patientId, facilityId]);
      const allowed = readable[Math.min(asked, readable.length - 1)];
      asked += 1;
      return { rows: [{ allowed }], rowCount: 1 };
    } };
    const answer = await operation(client as unknown as PoolClient).catch((error: unknown) => {
      kept.push('rolled back');
      throw error;
    });
    kept.push('committed');
    rows.push(...written);
    return answer;
  });
  const audit = { record: jest.fn(async (row: Row) => { rows.push(row); }),
    recordWithClient: jest.fn(async (client: { written: Row[] }, row: Row) => { client.written.push(row); }) };
  const identity = { authorize: jest.fn(async () => decision) };
  const repository = new ClinicalRepository({ withTransaction } as never, audit as never, identity as never);
  return { repository, rows, transactions, kept, questions: () => asked,
    outcomes: () => rows.map((row) => [row.action, row.outcome, row.details.reason]) };
}

const denied = (reason: string, action = event.action) => [action, 'denied', reason];
const list = (items: string[]) => jest.fn(async (client: PoolClient): Promise<OperationResult<string[]>> => {
  await client.query('select the list', []);
  return { value: items, details: { resultCount: items.length } };
});

describe('ClinicalRepository.run: the access ended after Identity said yes', () => {
  it('asks the row policies\' own rule: a read whether the person may read, a write whether they may write', () => {
    expect(CHART_READABLE_SQL).toBe("select ehr.context_allows($1::uuid, $2::uuid, 'read_records') as allowed");
    expect(CHART_WRITABLE_SQL).toBe(`select ehr.context_allows($1::uuid, $2::uuid, 'read_records')
  and ehr.context_allows($1::uuid, $2::uuid, 'write_records') as allowed`);
  });

  it('answers a read whose access holds, with one success row, and asks once, after the read', async () => {
    const h = harness([true]);
    await expect(h.repository.run(context, patientId, 'read_records', event, list(['a']))).resolves.toEqual(['a']);
    expect(h.transactions).toEqual([['select the list', CHART_READABLE_SQL]]);
    expect(h.rows).toEqual([expect.objectContaining({ outcome: 'success', patientId, details: { asked: 'latest', resultCount: 1 } })]);
  });

  it.each([[[]], [['a row read before the access ended']]])('refuses a read that found %j, with one denied row and no success row', async (items) => {
    const h = harness([false]);
    const operation = list(items);
    await expect(h.repository.run(context, patientId, 'read_records', event, operation)).rejects.toMatchObject(consentRequired);
    expect(operation).toHaveBeenCalledTimes(2);
    expect(h.rows).toEqual([expect.objectContaining({ action: event.action, resourceType: 'vital', outcome: 'denied', patientId,
      facilityId, purposeOfUse: 'direct-care', details: { asked: 'latest', reason: 'row_policy' } })]);
  });

  it('reads once more when the patient replaced the grant meanwhile: a new grant counts in a new transaction', async () => {
    const h = harness([false, true]);
    await expect(h.repository.run(context, patientId, 'read_records', event, list(['a']))).resolves.toEqual(['a']);
    expect(h.transactions).toHaveLength(2);
    expect(h.outcomes()).toEqual([[event.action, 'success', undefined]]);
  });

  it.each(['read_records', 'write_records'] as const)('%s: a record that is hidden, not missing, is refused (403), not a 404', async (access) => {
    const h = harness([false]);
    const operation = list([]);
    await expect(h.repository.run(context, patientId, access, event, operation, async () => false)).rejects.toMatchObject(consentRequired);
    expect(operation).not.toHaveBeenCalled();
    expect(h.outcomes()).toEqual([denied('row_policy')]);
  });

  it.each(['read_records', 'write_records'] as const)('%s: a record that does not exist stays a 404 with its not_found row', async (access) => {
    const h = harness([true]);
    await expect(h.repository.run(context, patientId, access, event, list([]), async () => false)).rejects.toMatchObject(notFound);
    expect(h.outcomes()).toEqual([[event.action, 'failure', 'not_found']]);
    expect(h.transactions).toHaveLength(1);
  });

  it.each([new DomainProblem(404, 'VITAL_NOT_FOUND', 'The reading was not found'), new NotFoundException('Not found')])(
    'a read that threw its own 404 (%s) is refused when the record is hidden, and stays a 404 when it is missing', async (thrown) => {
      const gone = harness([false]);
      await expect(gone.repository.run(context, patientId, 'read_records', event, async () => { throw thrown; }))
        .rejects.toMatchObject(consentRequired);
      expect(gone.transactions).toEqual([[CHART_READABLE_SQL], [CHART_READABLE_SQL]]);
      expect(gone.outcomes()).toEqual([denied('row_policy')]);

      const holds = harness([true]);
      await expect(holds.repository.run(context, patientId, 'read_records', event, async () => { throw thrown; })).rejects.toBe(thrown);
      expect(holds.transactions).toEqual([[CHART_READABLE_SQL]]);
      expect(holds.rows).toEqual([]);

      // Hidden by the end of the old grant, while the new one already counts: read again, never the 404.
      const replaced = harness([false, true]);
      const operation = jest.fn().mockRejectedValueOnce(thrown).mockResolvedValueOnce({ value: 'the record' });
      await expect(replaced.repository.run(context, patientId, 'read_records', event, operation)).resolves.toBe('the record');
      expect(replaced.outcomes()).toEqual([[event.action, 'success', undefined]]);
    });

  it('a write that found nothing to change is refused when its row is hidden, keeps nothing, and is never run twice', async () => {
    const thrown = new DomainProblem(404, 'CLINICAL_NOTE_NOT_FOUND', 'The note was not found');
    const parts = async () => { throw thrown; };
    for (const run of [
      (h: ReturnType<typeof harness>, operation: () => Promise<never>) => h.repository.run(context, patientId, 'write_records', event, operation),
      (h: ReturnType<typeof harness>, operation: () => Promise<never>) => h.repository.runParts(context, patientId, 'write_records', [event], operation),
    ]) {
      const hidden = harness([false]);
      const writing = jest.fn(parts);
      await expect(run(hidden, writing)).rejects.toMatchObject(consentRequired);
      // The rule of a write: a row that this person may only read is not locked for them.
      expect(hidden.transactions).toEqual([[CHART_WRITABLE_SQL]]);
      expect(writing).toHaveBeenCalledTimes(1);
      expect(hidden.outcomes()).toEqual([denied('row_policy')]);
      // It threw: what the write had done before (its idempotency key) went back with the transaction.
      expect(hidden.kept).toEqual(['rolled back']);

      const missing = harness([true]);
      await expect(run(missing, parts)).rejects.toBe(thrown);
      expect(missing.transactions).toEqual([[CHART_WRITABLE_SQL]]);
      expect(missing.rows).toEqual([]);
    }
  });

  it('writes the denied row of a change that the row policies refuse (42501), which keeps its answer', async () => {
    const policy = Object.assign(new Error('new row violates row-level security policy'), { code: '42501' });
    const h = harness([true]);
    const writing = jest.fn(async () => { throw policy; });
    await expect(h.repository.run(context, patientId, 'write_records', event, writing))
      .rejects.toMatchObject({ status: 403, code: 'ACCESS_DENIED' });
    expect(writing).toHaveBeenCalledTimes(1);
    expect([h.questions(), h.outcomes()]).toEqual([0, [denied('row_policy')]]);
  });

  it('keeps on a refusal\'s row that the request was a replayed offline command, and which', async () => {
    const offline = { commandId: '123e4567-e89b-42d3-a456-426614175009', capturedAt: '2026-12-29T10:00:00.000Z', capturedClamped: false };
    const replayed = { ...context, offline } as unknown as DataAccessContext;
    const h = harness([false]);
    await expect(h.repository.run(replayed, patientId, 'write_records', event, list([]), async () => false))
      .rejects.toMatchObject(consentRequired);
    expect(h.rows).toEqual([expect.objectContaining({ outcome: 'denied',
      details: { asked: 'latest', reason: 'row_policy', ...offlineAuditDetails(replayed) } })]);
    expect(h.rows[0]?.details.offline).toBeDefined();
  });

  it('keeps a read\'s own 404 when a database error left the transaction unusable for the question', async () => {
    const thrown = new DomainProblem(404, 'ORDER_NOT_FOUND', 'The order was not found');
    const withTransaction = jest.fn(async (_context: unknown, operation: (client: unknown) => unknown) => operation({
      query: async () => { throw Object.assign(new Error('current transaction is aborted'), { code: '25P02' }); } }));
    const audit = { record: jest.fn(), recordWithClient: jest.fn() };
    const repository = new ClinicalRepository({ withTransaction } as never, audit as never,
      { authorize: async () => ({ allowed: true, breakGlass: false }) } as never);
    await expect(repository.run(context, patientId, 'read_records', event, async () => { throw thrown; })).rejects.toBe(thrown);
    expect([withTransaction.mock.calls.length, audit.record.mock.calls.length]).toEqual([1, 0]);
  });

  it('keeps the words of an operation that found the refusal itself, and writes its denied row', async () => {
    const own = new DomainProblem(403, 'CONSENT_REQUIRED', 'Active consent to read the patient\'s records is required to read their allergies');
    const read = harness([true]);
    const reading = jest.fn(async () => { throw own; });
    await expect(read.repository.run(context, patientId, 'read_records', event, reading)).rejects.toBe(own);
    expect(reading).toHaveBeenCalledTimes(2);
    expect(read.outcomes()).toEqual([denied('row_policy')]);

    // A write is never run twice.
    const write = harness([true]);
    const writing = jest.fn(async () => { throw own; });
    await expect(write.repository.run(context, patientId, 'write_records', event, writing)).rejects.toBe(own);
    expect(writing).toHaveBeenCalledTimes(1);
    expect(write.outcomes()).toEqual([denied('row_policy')]);
  });

  it.each([new DomainProblem(412, 'VERSION_CONFLICT', 'Changed'), new DomainProblem(409, 'CONSULTATION_DRAFT_CHANGED', 'Changed'),
    new DomainProblem(400, 'CHANGE_REASON_REQUIRED', 'Say why')])(
    'a write answers %s only while the person may still write: a statement may have found the row hidden', async (answer) => {
      const ended = harness([false]);
      await expect(ended.repository.run(context, patientId, 'write_records', event, async () => { throw answer; }))
        .rejects.toMatchObject(consentRequired);
      expect([ended.transactions, ended.kept, ended.outcomes()]).toEqual([[[CHART_WRITABLE_SQL]], ['rolled back'], [denied('row_policy')]]);
      const holds = harness([true]);
      await expect(holds.repository.run(context, patientId, 'write_records', event, async () => { throw answer; })).rejects.toBe(answer);
      expect([holds.transactions, holds.rows]).toEqual([[[CHART_WRITABLE_SQL]], []]);
    });

  it('keeps the words of an own 403 and gives it the denied row when the access ended', async () => {
    const own = new DomainProblem(403, 'OCR_PUBLISH_NEEDS_DIRECT_CARE', 'Ask a clinician');
    const ended = harness([false]);
    const operation = jest.fn(async () => { throw own; });
    await expect(ended.repository.run(context, patientId, 'write_records', event, operation)).rejects.toBe(own);
    expect(operation).toHaveBeenCalledTimes(1);
    expect([ended.transactions, ended.kept, ended.outcomes()]).toEqual([[[CHART_WRITABLE_SQL]], ['rolled back'], [denied('row_policy')]]);
    const holds = harness([true]);
    await expect(holds.repository.run(context, patientId, 'write_records', event, async () => { throw own; })).rejects.toBe(own);
    expect([holds.transactions, holds.rows]).toEqual([[[CHART_WRITABLE_SQL]], []]);
  });

  it('gives every part of a one-call write the denied row when its own answer finds the access ended', async () => {
    const h = harness([false]);
    const parts = [event, { action: 'ehr.note.create', resourceType: 'clinical-note' }];
    await expect(h.repository.runParts(context, patientId, 'write_records', parts, async () => {
      throw new DomainProblem(409, 'IDEMPOTENCY_KEY_REUSED', 'Reused');
    })).rejects.toMatchObject(consentRequired);
    expect(h.rows.map((row) => [row.action, row.outcome, row.details.reason])).toEqual([
      ['ehr.vital.latest', 'denied', 'row_policy'], ['ehr.note.create', 'denied', 'row_policy']]);
  });

  it('passes a server fault on, once, with no question and no row', async () => {
    for (const failure of [new DomainProblem(503, 'UNAVAILABLE', 'Later'), new Error('driver')]) {
      const h = harness([false]);
      const operation = jest.fn(async () => { throw failure; });
      await expect(h.repository.run(context, patientId, 'read_records', event, operation)).rejects.toBe(failure);
      expect(operation).toHaveBeenCalledTimes(1);
      expect([h.questions(), h.rows]).toEqual([0, []]);
    }
  });

  it('asks nothing after a write: its rows are saved, and the policies checked each of them', async () => {
    const h = harness([false]);
    await expect(h.repository.run(context, patientId, 'write_records', event, list(['saved']))).resolves.toEqual(['saved']);
    expect([h.questions(), h.outcomes()]).toEqual([0, [[event.action, 'success', undefined]]]);
  });

  it('Identity\'s own no stays as it was: one denied row that says so, and no transaction', async () => {
    const h = harness([true], { allowed: false });
    await expect(h.repository.run(context, patientId, 'read_records', event, list([]))).rejects.toMatchObject(consentRequired);
    expect(h.outcomes()).toEqual([denied('identity_authorization')]);
    const emergency = harness([true]);
    await expect(emergency.repository.run(context, patientId, 'read_records', { ...event, breakGlassOnly: true }, list([])))
      .rejects.toMatchObject(consentRequired);
    expect(emergency.outcomes()).toEqual([denied('identity_authorization')]);
    expect([h.transactions, emergency.transactions]).toEqual([[], []]);
  });
});

describe('ClinicalRepository.runParts: the access ended after Identity said yes', () => {
  const events = [event, { action: 'ehr.diagnosis.create', resourceType: 'diagnosis' }];
  const parts = async () => ({ value: 'saved', parts: events.map((part) => ({ event: part })) });

  it('refuses a hidden visit (403) with one denied row for each event; one that does not exist stays a 404', async () => {
    const gone = harness([false]);
    await expect(gone.repository.runParts(context, patientId, 'write_records', events, parts, async () => false))
      .rejects.toMatchObject(consentRequired);
    expect(gone.outcomes()).toEqual(events.map((part) => denied('row_policy', part.action)));
    const missing = harness([true]);
    await expect(missing.repository.runParts(context, patientId, 'write_records', events, parts, async () => false))
      .rejects.toMatchObject(notFound);
    expect(missing.outcomes()).toEqual(events.map((part) => [part.action, 'failure', 'not_found']));
  });

  it('writes the denied rows of a refusal that a part found itself, and none of the parts\' rows', async () => {
    const own = new DomainProblem(403, 'CONSENT_REQUIRED', 'Consent is required to check the allergies');
    const h = harness([true]);
    await expect(h.repository.runParts(context, patientId, 'write_records', events, async () => { throw own; })).rejects.toBe(own);
    expect(h.outcomes()).toEqual(events.map((part) => denied('row_policy', part.action)));
    const saved = harness([false]);
    await expect(saved.repository.runParts(context, patientId, 'write_records', events, parts)).resolves.toBe('saved');
    expect(saved.outcomes()).toEqual(events.map((part) => [part.action, 'success', undefined]));
  });
});

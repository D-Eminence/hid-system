import 'reflect-metadata';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import { AUDIT_ACTION, INTERNAL_CALLER, READ_ONLY_POST, REQUIRED_PERMISSIONS } from '../common/decorators';
import type { DataAccessContext } from '../common/request-context';
import { LabWorkItemProgressDto, WORK_ITEM_PROGRESS_MAX_IDS } from './dto/work-item-progress.dto';
import { LabWorkItemProgressController } from './work-item-progress.controller';
import { LAB_WORK_ITEM_PROGRESS_QUERY, LabWorkItemProgressService } from './work-item-progress.service';
import { PATIENT_READABLE_SQL } from './patient-readable';

// Fictional ids only.
const ids = {
  patient: '8b2d1e3f-0000-4000-8000-000000000001', facility: '8b2d1e3f-0000-4000-8000-000000000002',
  account: '8b2d1e3f-0000-4000-8000-000000000003', membership: '8b2d1e3f-0000-4000-8000-000000000004',
  reqA: '8b2d1e3f-0000-4000-8000-00000000000a', reqB: '8b2d1e3f-0000-4000-8000-00000000000b',
  reqC: '8b2d1e3f-0000-4000-8000-00000000000c', reqD: '8b2d1e3f-0000-4000-8000-00000000000d',
  reqE: '8b2d1e3f-0000-4000-8000-00000000000e',
  workA: '8b2d1e3f-0000-4000-8000-0000000000a1', workB: '8b2d1e3f-0000-4000-8000-0000000000b1',
  workC: '8b2d1e3f-0000-4000-8000-0000000000c1', workD: '8b2d1e3f-0000-4000-8000-0000000000d1',
};
const context = { correlationId: 'lab-progress-correlation', facilityId: ids.facility, membershipId: ids.membership,
  purposeOfUse: 'direct-care', authorization: 'Bearer doctor', actor: { id: ids.account, subject: 'staff:doctor',
    accountId: ids.account, roles: ['doctor'], permissions: ['ehr.lab-request.read'], facilityIds: [ids.facility],
    facilities: [], authenticationMethod: 'local' } } satisfies DataAccessContext;
const allowed = { allowed: true, patientId: ids.patient, facilityId: ids.facility, membershipId: ids.membership,
  scope: 'read_records', purpose: 'direct-care', breakGlass: false };

function harness(rows: unknown[], decision: unknown = allowed, readable: boolean[] = [true]) {
  let asked = 0;
  const query = jest.fn(async (sql: string) => ({ rows: sql === LAB_WORK_ITEM_PROGRESS_QUERY ? rows
    : sql === PATIENT_READABLE_SQL ? [{ allowed: readable[Math.min(asked++, readable.length - 1)] }] : [] }));
  const database = { withTransaction: jest.fn(async (_context: unknown, operation: (client: unknown) => unknown) =>
    operation({ query })) };
  const identity = { authorize: jest.fn().mockResolvedValue(decision) };
  const auditRowWithClient = jest.fn();
  const audit = { recordWithClient: auditRowWithClient, recordRequestedPatientWithClient: auditRowWithClient };
  const service = new LabWorkItemProgressService(database as never, identity as never, audit as never);
  return { service, query, database, identity, audit };
}

const at = (time: string) => new Date(`2026-11-18T${time}:00Z`);

describe('POST lab/work-items/progress (ORD-3)', () => {
  it('is for ehr-api only, with the EHR read permission, not a laboratory permission', () => {
    const handler = LabWorkItemProgressController.prototype.read;
    expect(Reflect.getMetadata(INTERNAL_CALLER, handler)).toBe('ehr-api');
    expect(Reflect.getMetadata(READ_ONLY_POST, handler)).toBe(true);
    expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, handler)).toEqual(['ehr.lab-request.read']);
    expect(Reflect.getMetadata(AUDIT_ACTION, handler)).toBe('lab.work-item.progress.request');
    expect(Reflect.getMetadata('path', LabWorkItemProgressController)).toBe('lab/work-items');
    expect(Reflect.getMetadata('path', handler)).toBe('progress');
  });

  it('takes 1 to 100 distinct lab request ids and one patient, and nothing else', async () => {
    const check = (body: unknown) => validate(plainToInstance(LabWorkItemProgressDto, body),
      { whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true });
    const many = (count: number) => Array.from({ length: count }, (_, index) =>
      `8b2d1e3f-0000-4000-8000-${String(index).padStart(12, '0')}`);
    expect(await check({ patientId: ids.patient, sourceEhrOrderIds: many(WORK_ITEM_PROGRESS_MAX_IDS) })).toEqual([]);
    expect(await check({ patientId: ids.patient, sourceEhrOrderIds: [] })).not.toEqual([]);
    expect(await check({ patientId: ids.patient, sourceEhrOrderIds: many(101) })).not.toEqual([]);
    expect(await check({ patientId: ids.patient, sourceEhrOrderIds: [ids.reqA, ids.reqA] })).not.toEqual([]);
    expect(await check({ patientId: 'HID-ABC123', sourceEhrOrderIds: [ids.reqA] })).not.toEqual([]);
    expect(await check({ patientId: ids.patient, sourceEhrOrderIds: [ids.reqA], healthId: 'HID-ABC123' }))
      .not.toEqual([]);
  });

  it('answers every id asked, in order, from received to results ready', async () => {
    const { service, query, audit } = harness([
      { work_item_id: ids.workA, source_ehr_order_id: ids.reqA, accepted_at: at('09:00'), collected_at: null,
        test_count: 1, released_count: 0, released_at: null },
      { work_item_id: ids.workB, source_ehr_order_id: ids.reqB, accepted_at: at('09:01'), collected_at: at('09:30'),
        test_count: 2, released_count: 0, released_at: null },
      { work_item_id: ids.workC, source_ehr_order_id: ids.reqC, accepted_at: at('09:02'), collected_at: at('09:31'),
        test_count: 2, released_count: 1, released_at: at('10:15') },
      { work_item_id: ids.workD, source_ehr_order_id: ids.reqD, accepted_at: at('09:03'), collected_at: at('09:32'),
        test_count: 1, released_count: 1, released_at: at('11:05') },
    ]);
    const answer = await service.read(context, { patientId: ids.patient,
      sourceEhrOrderIds: [ids.reqE, ids.reqD, ids.reqC, ids.reqB, ids.reqA] });
    expect(answer.items).toEqual([
      { sourceEhrOrderId: ids.reqE, status: 'not_received', receivedAt: null, collectedAt: null, lastResultAt: null,
        correctionPending: false, resultPending: false,
        sampleRejected: false, sampleRejectedAt: null },
      { sourceEhrOrderId: ids.reqD, status: 'results_ready', receivedAt: '2026-11-18T09:03:00.000Z',
        collectedAt: '2026-11-18T09:32:00.000Z', lastResultAt: '2026-11-18T11:05:00.000Z',
        correctionPending: false, resultPending: false,
        sampleRejected: false, sampleRejectedAt: null },
      { sourceEhrOrderId: ids.reqC, status: 'some_results_ready', receivedAt: '2026-11-18T09:02:00.000Z',
        collectedAt: '2026-11-18T09:31:00.000Z', lastResultAt: '2026-11-18T10:15:00.000Z',
        correctionPending: false, resultPending: false,
        sampleRejected: false, sampleRejectedAt: null },
      { sourceEhrOrderId: ids.reqB, status: 'sample_collected', receivedAt: '2026-11-18T09:01:00.000Z',
        collectedAt: '2026-11-18T09:30:00.000Z', lastResultAt: null, correctionPending: false, resultPending: false,
        sampleRejected: false, sampleRejectedAt: null },
      { sourceEhrOrderId: ids.reqA, status: 'received', receivedAt: '2026-11-18T09:00:00.000Z', collectedAt: null,
        lastResultAt: null, correctionPending: false, resultPending: false,
        sampleRejected: false, sampleRejectedAt: null },
    ]);
    expect(query).toHaveBeenCalledWith(LAB_WORK_ITEM_PROGRESS_QUERY,
      [ids.patient, ids.facility, [ids.reqE, ids.reqD, ids.reqC, ids.reqB, ids.reqA]]);
    expect(audit.recordWithClient).toHaveBeenCalledTimes(1);
    expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
      action: 'lab.work-item.progress.read', patientId: ids.patient, outcome: 'success', actorType: 'staff',
      resourceType: 'lab-work-item-collection', resourceId: ids.facility, facilityId: ids.facility,
      details: { requestedCount: 5, foundCount: 4, workItemIds: [ids.workA, ids.workB, ids.workC, ids.workD],
        breakGlass: false } }));
    expect(JSON.stringify(answer)).not.toMatch(/unverified/i);
  });

  it('says beside the unchanged status when a result is being corrected', async () => {
    const { service } = harness([
      // The one result is being corrected, so it is not counted: the status goes back, and the mark says why.
      { work_item_id: ids.workA, source_ehr_order_id: ids.reqA, accepted_at: at('09:00'), collected_at: at('09:30'),
        test_count: 1, released_count: 0, released_at: null, correction_pending: true },
      // One test on two specimens: one result is released, the other is being corrected.
      { work_item_id: ids.workB, source_ehr_order_id: ids.reqB, accepted_at: at('09:01'), collected_at: at('09:31'),
        test_count: 1, released_count: 1, released_at: at('10:15'), correction_pending: true },
      { work_item_id: ids.workC, source_ehr_order_id: ids.reqC, accepted_at: at('09:02'), collected_at: at('09:32'),
        test_count: 1, released_count: 1, released_at: at('10:20'), correction_pending: false },
    ]);
    const { items } = await service.read(context, { patientId: ids.patient,
      sourceEhrOrderIds: [ids.reqA, ids.reqB, ids.reqC, ids.reqE] });
    expect(items.map((item) => [item.status, item.lastResultAt, item.correctionPending])).toEqual([
      ['sample_collected', null, true],
      ['results_ready', '2026-11-18T10:15:00.000Z', true],
      ['results_ready', '2026-11-18T10:20:00.000Z', false],
      ['not_received', null, false],
    ]);
  });

  it('says beside the unchanged status when a started test still has no released result', async () => {
    const { service } = harness([
      // One test on two specimens: one result is released, the other is still to come.
      { work_item_id: ids.workA, source_ehr_order_id: ids.reqA, accepted_at: at('09:00'), collected_at: at('09:30'),
        test_count: 1, released_count: 1, released_at: at('10:15'), correction_pending: false, result_pending: true },
      { work_item_id: ids.workB, source_ehr_order_id: ids.reqB, accepted_at: at('09:01'), collected_at: at('09:31'),
        test_count: 1, released_count: 1, released_at: at('10:20'), correction_pending: false, result_pending: false },
    ]);
    const { items } = await service.read(context, { patientId: ids.patient, sourceEhrOrderIds: [ids.reqA, ids.reqB, ids.reqC] });
    expect(items.map((item) => [item.status, item.correctionPending, item.resultPending])).toEqual([
      ['results_ready', false, true], ['results_ready', false, false], ['not_received', false, false]]);
  });

  it('says beside the unchanged status when the laboratory rejected the sample, and when', async () => {
    const row = (work: string, request: string, rest: Record<string, unknown>) => ({ work_item_id: work,
      source_ehr_order_id: request, accepted_at: at('09:00'), collected_at: null, test_count: 1, released_count: 0,
      released_at: null, ...rest });
    const { service } = harness([
      row(ids.workA, ids.reqA, { sample_rejected: true, sample_rejected_at: at('11:05') }),
      // Another sample of it is still in use, so the query answers false, and the time of the rejected one is not shown.
      row(ids.workB, ids.reqB, { sample_rejected: false, sample_rejected_at: at('11:06'), collected_at: at('11:30') }),
      // A released result outweighs a rejected sample.
      row(ids.workC, ids.reqC, { sample_rejected: true, sample_rejected_at: at('11:07'), released_count: 1, released_at: at('12:00') }),
      row(ids.workD, ids.reqD, { sample_rejected: false, sample_rejected_at: null }),
    ]);
    const { items } = await service.read(context, { patientId: ids.patient,
      sourceEhrOrderIds: [ids.reqA, ids.reqB, ids.reqC, ids.reqD, ids.reqE] });
    expect(items.map((item) => [item.status, item.sampleRejected, item.sampleRejectedAt])).toEqual([
      ['received', true, '2026-11-18T11:05:00.000Z'], ['sample_collected', false, null], ['results_ready', false, null],
      ['received', false, null], ['not_received', false, null]]);
  });

  it('a work item without a requested test stays received or sample collected', async () => {
    const { service } = harness([{ work_item_id: ids.workA, source_ehr_order_id: ids.reqA, accepted_at: at('09:00'),
      collected_at: null, test_count: 0, released_count: 0, released_at: null }]);
    const answer = await service.read(context, { patientId: ids.patient, sourceEhrOrderIds: [ids.reqA] });
    expect(answer.items[0]?.status).toBe('received');
  });

  it('refuses with 403 and an audited denial when Identity does not allow the read, before any read', async () => {
    const { service, query, audit } = harness([], { ...allowed, allowed: false });
    await expect(service.read(context, { patientId: ids.patient, sourceEhrOrderIds: [ids.reqA] }))
      .rejects.toMatchObject({ status: 403, code: 'LAB_WORK_ITEM_ACCESS_DENIED' });
    expect(query).not.toHaveBeenCalledWith(LAB_WORK_ITEM_PROGRESS_QUERY, expect.anything());
    expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
      action: 'lab.work-item.progress.read', patientId: ids.patient, outcome: 'denied' }));
  });

  it('refuses a read whose access ended after Identity\'s yes, with one denied row, never not_received', async () => {
    const { service, database, audit } = harness([], undefined, [false]);
    await expect(service.read(context, { patientId: ids.patient, sourceEhrOrderIds: [ids.reqA] }))
      .rejects.toMatchObject({ status: 403, code: 'LAB_WORK_ITEM_ACCESS_DENIED' });
    // Read twice, then the denied row in a transaction of its own.
    expect(database.withTransaction).toHaveBeenCalledTimes(3);
    expect(audit.recordWithClient.mock.calls).toEqual([[expect.anything(), expect.objectContaining({
      action: 'lab.work-item.progress.read', patientId: ids.patient, outcome: 'denied',
      details: { requestedCount: 1, reason: 'row_policy' } })]]);
    // The patient replaced the grant: the second read answers.
    const replaced = harness([], undefined, [false, true]);
    await expect(replaced.service.read(context, { patientId: ids.patient, sourceEhrOrderIds: [ids.reqA] }))
      .resolves.toMatchObject({ items: [{ status: 'not_received' }] });
    expect(replaced.audit.recordWithClient.mock.calls.map(([, event]) => event.outcome)).toEqual(['success']);
  });

  it('asks Identity as a GET read, whatever the internal call\'s method, and keeps the clinician\'s cookie', async () => {
    const { service, identity } = harness([]);
    const cookieOnly: DataAccessContext = { ...context, authorization: undefined, userCookie: 'hid_access=opaque',
      requestMethod: 'POST' };
    await service.read(cookieOnly, { patientId: ids.patient, sourceEhrOrderIds: [ids.reqA] });
    expect(identity.authorize).toHaveBeenCalledWith(ids.patient, 'read_records', 'direct-care',
      expect.objectContaining({ requestMethod: 'GET', userCookie: 'hid_access=opaque' }));
    expect(cookieOnly.requestMethod).toBe('POST');
  });

  it('audits Identity\'s own 403 as a denied read of the patient, and passes it on', async () => {
    const { DomainProblem } = await import('../common/problem');
    const { service, identity, query, audit } = harness([]);
    identity.authorize.mockRejectedValue(new DomainProblem(403, 'CONSENT_REQUIRED', 'Consent is required'));
    await expect(service.read(context, { patientId: ids.patient, sourceEhrOrderIds: [ids.reqA] }))
      .rejects.toMatchObject({ status: 403 });
    expect(query).not.toHaveBeenCalledWith(LAB_WORK_ITEM_PROGRESS_QUERY, expect.anything());
    expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
      action: 'lab.work-item.progress.read', patientId: ids.patient, outcome: 'denied',
      details: expect.objectContaining({ reason: 'identity_refusal' }) }));
  });

  it('does not audit an unreachable Identity as a denial', async () => {
    const { DomainProblem } = await import('../common/problem');
    const { service, identity, audit } = harness([]);
    identity.authorize.mockRejectedValue(new DomainProblem(503, 'IDENTITY_SERVICE_UNAVAILABLE', 'Unavailable'));
    await expect(service.read(context, { patientId: ids.patient, sourceEhrOrderIds: [ids.reqA] }))
      .rejects.toMatchObject({ status: 503 });
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  });

  it('reads this facility\'s own work only, read-only, with the released-result rule of the work list', () => {
    expect(LAB_WORK_ITEM_PROGRESS_QUERY).toMatch(/w\.order_route_id is null/);
    expect(LAB_WORK_ITEM_PROGRESS_QUERY).toMatch(/w\.facility_id=\$2::uuid/);
    expect(LAB_WORK_ITEM_PROGRESS_QUERY).toMatch(/rel\.result_version=r\.current_version/);
    expect(LAB_WORK_ITEM_PROGRESS_QUERY).toMatch(/not exists\(select 1 from lab\.result_invalidations i\s+where i\.result_id=r\.id\)/);
    expect(LAB_WORK_ITEM_PROGRESS_QUERY).not.toContain('i.result_version');
    expect(LAB_WORK_ITEM_PROGRESS_QUERY).toMatch(/s\.status in \('collected','received'\)/);
    // Being corrected: released before, and a newer version neither released nor entered in error.
    expect(LAB_WORK_ITEM_PROGRESS_QUERY).toMatch(/o\.result_version<r\.current_version/);
    expect(LAB_WORK_ITEM_PROGRESS_QUERY).toMatch(/bool_or\(rel\.id is null and r\.current_version>1/);
    expect(LAB_WORK_ITEM_PROGRESS_QUERY).toMatch(/filter \(where rel\.id is not null\)::int as released_count/);
    // Still to come: a started test with no result yet is read too. The two other states that the column allows are not
    // waited for, though no started test can get there (0020).
    expect(LAB_WORK_ITEM_PROGRESS_QUERY).toMatch(/left join lab\.results r on r\.execution_id=e\.id/);
    expect(LAB_WORK_ITEM_PROGRESS_QUERY).toMatch(/bool_or\(rel\.id is null and e\.status not in \('failed','cancelled'\)/);
    expect(LAB_WORK_ITEM_PROGRESS_QUERY).not.toMatch(/\b(insert|update|delete|for update|for share)\b/i);
  });
});

/*
 * A request whose result was withdrawn stayed 'sample_collected' for ever. Lab now says 'result_withdrawn', but only to
 * an ehr-api that asks for it by a header: one that does not know the word would turn the whole answer unknown.
 */
describe('progress of a lab request whose result was withdrawn', () => {
  /** A row as the statement answers it: `any_withdrawn` for any withdrawn result, `withdrawn` where nothing else is left. */
  const item = (fields: object = {}) => ({ work_item_id: ids.workA, source_ehr_order_id: ids.reqA, accepted_at: at('09:00'),
    collected_at: at('09:30'), test_count: 1, released_count: 0, released_at: null, withdrawn: true, any_withdrawn: true, ...fields });
  const input = { patientId: ids.patient, sourceEhrOrderIds: [ids.reqA] };
  const answer = async (row: object, asked?: boolean) => (await harness([row]).service.read(context, input, asked)).items[0];

  it('says result_withdrawn to a caller that reads it, with the times it has', async () => {
    expect(await answer(item(), true)).toEqual({ sourceEhrOrderId: ids.reqA, status: 'result_withdrawn',
      receivedAt: '2026-11-18T09:00:00.000Z', collectedAt: '2026-11-18T09:30:00.000Z', lastResultAt: null, correctionPending: false,
      resultPending: false, sampleRejected: false, sampleRejectedAt: null, withdrawn: true });
  });

  it('says beside every other status that a result was withdrawn', async () => {
    for (const [fields, status] of [
      [{ test_count: 2, released_count: 1, released_at: at('10:00') }, 'some_results_ready'],
      [{ released_count: 1, released_at: at('10:00') }, 'results_ready'],
      [{}, 'sample_collected'], [{ collected_at: null }, 'received']] as const) {
      expect(await answer(item({ withdrawn: false, ...fields }), true)).toMatchObject({ status, withdrawn: true });
    }
  });

  it('leaves the flag out where no result was withdrawn, and for a caller that does not ask', async () => {
    const none = { withdrawn: false, any_withdrawn: false, released_count: 1, released_at: at('10:00') };
    expect(await answer(item(none), true)).not.toHaveProperty('withdrawn');
    for (const asked of [undefined, false]) {
      expect(await answer(item(), asked)).not.toHaveProperty('withdrawn');
      expect(await answer(item({ released_count: 1, released_at: at('10:00') }), asked)).toEqual({ sourceEhrOrderId: ids.reqA,
        status: 'results_ready', receivedAt: '2026-11-18T09:00:00.000Z', collectedAt: '2026-11-18T09:30:00.000Z',
        lastResultAt: '2026-11-18T10:00:00.000Z', correctionPending: false, resultPending: false, sampleRejected: false,
        sampleRejectedAt: null });
    }
    expect((await harness([]).service.read(context, input, true)).items[0]).not.toHaveProperty('withdrawn');
  });

  it('says it beside the marks of a correction or a result still to come, and on the read that is tried once more', async () => {
    const both = item({ withdrawn: false, correction_pending: true, result_pending: true });
    expect(await answer(both, true)).toMatchObject({ status: 'sample_collected', correctionPending: true, resultPending: true, withdrawn: true });
    const again = harness([item()], undefined, [false, true]);
    await expect(again.service.read(context, input, true)).resolves.toMatchObject({ items: [{ status: 'result_withdrawn', withdrawn: true }] });
    const refused = harness([item()], undefined, [false, false]);
    await expect(refused.service.read(context, input, true)).rejects.toMatchObject({ status: 403 });
    expect(refused.audit.recordWithClient.mock.calls.map(([, event]) => event.outcome)).toEqual(['denied']);
  });

  it('answers the status it always did to a caller that does not', async () => {
    for (const asked of [undefined, false]) expect((await answer(item(), asked))?.status).toBe('sample_collected');
  });

  it('keeps a released result, and a request with other work, as they were', async () => {
    expect((await answer(item({ released_count: 1, released_at: at('10:00') }), true))?.status).toBe('results_ready');
    expect((await answer(item({ withdrawn: false }), true))?.status).toBe('sample_collected');
  });

  it('takes the header on both routes, its value matched exactly', async () => {
    const read = jest.fn(async () => ({ items: [] }));
    const readBatch = jest.fn(async () => ({ patients: [] }));
    const controller = new LabWorkItemProgressController({ read, readBatch } as never);
    for (const [value, asked] of [[undefined, false], ['result-withdrawn', true], ['result-withdrawn, result-withdrawn', false],
      ['Result-Withdrawn', false]] as const) {
      const headers: Record<string, string> = { authorization: 'Bearer doctor', 'x-purpose-of-use': 'direct-care',
        ...(value ? { 'x-hid-lab-progress': value } : {}) };
      const request = { correlationId: context.correlationId, actor: context.actor, facilityId: ids.facility, method: 'POST', headers,
        header: (name: string) => headers[name.toLowerCase()] } as never;
      await controller.read(input, request);
      await controller.readBatch({ patients: [input] }, request);
      expect(read).toHaveBeenLastCalledWith(expect.anything(), input, asked);
      expect(readBatch).toHaveBeenLastCalledWith(expect.anything(), { patients: [input] }, asked);
    }
  });
});

/*
 * ID-8b (0175): ehr-api asks about the chart patient, whose chart lists the
 * lab requests of a record linked to it by a merge. The statement reads the
 * chart's record ids, so such a request answers its own progress
 * ('some_results_ready' once a result is released), never 'not_received'
 * (case MR-RES-3); the audit row names the chart patient, with viaMerge and
 * the linked ids.
 */
describe('ID-8b: progress of a lab request of a record linked to the chart', () => {
  const source = '8b2d1e3f-0000-4000-8000-0000000000f1';

  it('calls identity.patient_record_ids once per statement, with the chart patient bound once', () => {
    expect(LAB_WORK_ITEM_PROGRESS_QUERY.split('identity.patient_record_ids(')).toHaveLength(2);
    expect(LAB_WORK_ITEM_PROGRESS_QUERY.match(/\$1\b/g)).toHaveLength(1);
    expect(LAB_WORK_ITEM_PROGRESS_QUERY).toContain(
      'where w.patient_id=any((select identity.patient_record_ids($1::uuid))::uuid[]) and w.facility_id=$2::uuid');
    expect(LAB_WORK_ITEM_PROGRESS_QUERY).toContain('w.patient_id::text as patient_id');
  });

  it('answers the linked record\'s request with results as some_results_ready, and audits viaMerge', async () => {
    const { service, query, audit } = harness([
      { patient_id: ids.patient, work_item_id: ids.workA, source_ehr_order_id: ids.reqA, accepted_at: at('09:00'),
        collected_at: null, test_count: 1, released_count: 0, released_at: null },
      { patient_id: source, work_item_id: ids.workC, source_ehr_order_id: ids.reqC, accepted_at: at('08:00'),
        collected_at: at('08:10'), test_count: 2, released_count: 1, released_at: at('10:15') }]);
    const answer = await service.read(context, { patientId: ids.patient, sourceEhrOrderIds: [ids.reqC, ids.reqA] });
    expect(answer.items).toEqual([
      { sourceEhrOrderId: ids.reqC, status: 'some_results_ready', receivedAt: '2026-11-18T08:00:00.000Z',
        collectedAt: '2026-11-18T08:10:00.000Z', lastResultAt: '2026-11-18T10:15:00.000Z',
        correctionPending: false, resultPending: false,
        sampleRejected: false, sampleRejectedAt: null },
      { sourceEhrOrderId: ids.reqA, status: 'received', receivedAt: '2026-11-18T09:00:00.000Z', collectedAt: null,
        lastResultAt: null, correctionPending: false, resultPending: false,
        sampleRejected: false, sampleRejectedAt: null }]);
    expect(JSON.stringify(answer)).not.toContain(source);
    expect(query.mock.calls.map(([sql]) => sql)).toEqual(['savepoint lab_chart_record_ids', LAB_WORK_ITEM_PROGRESS_QUERY,
      'release savepoint lab_chart_record_ids', PATIENT_READABLE_SQL]);
    expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
      action: 'lab.work-item.progress.read', patientId: ids.patient, outcome: 'success',
      details: { requestedCount: 2, foundCount: 2, workItemIds: [ids.workA, ids.workC], breakGlass: false,
        viaMerge: true, sourcePatientIds: [source] } }));
  });

  it('on a schema without 0175 (42883) rolls back to its savepoint and reads the chart patient alone', async () => {
    const { service, query } = harness([]);
    const missing = Object.assign(new Error('function identity.patient_record_ids(uuid) does not exist'), { code: '42883' });
    query.mockImplementation(async (sql: string) => {
      if (sql === LAB_WORK_ITEM_PROGRESS_QUERY) throw missing;
      if (sql === PATIENT_READABLE_SQL) return { rows: [{ allowed: true }] };
      return { rows: sql.includes('(select array[$1::uuid])::uuid[]') ? [{ patient_id: ids.patient,
        work_item_id: ids.workA, source_ehr_order_id: ids.reqA, accepted_at: at('09:00'), collected_at: null,
        test_count: 1, released_count: 0, released_at: null }] : [] };
    });
    const answer = await service.read(context, { patientId: ids.patient, sourceEhrOrderIds: [ids.reqA] });
    expect(answer.items.map((item) => item.status)).toEqual(['received']);
    const fallback = LAB_WORK_ITEM_PROGRESS_QUERY.replace('(select identity.patient_record_ids($1::uuid))::uuid[]',
      '(select array[$1::uuid])::uuid[]');
    expect(query.mock.calls.map(([sql]) => sql)).toEqual(['savepoint lab_chart_record_ids', LAB_WORK_ITEM_PROGRESS_QUERY,
      'rollback to savepoint lab_chart_record_ids', fallback, 'release savepoint lab_chart_record_ids',
      PATIENT_READABLE_SQL]);
    expect((query.mock.calls[3] as unknown[])[1]).toEqual([ids.patient, ids.facility, [ids.reqA]]);
  });
});

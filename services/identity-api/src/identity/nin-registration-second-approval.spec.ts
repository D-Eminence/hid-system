import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import type { DataAccessContext } from '../common/request-context';
import { requestDigest } from '../common/idempotency';
import { NinRegistrationService } from './nin-registration.service';

/**
 * 0177: approve-new on a NIN case under review, by an approver who did not
 * start it, with a written reason. The database's own rules are in
 * registration-second-approval.integration.sql. Fictional people only.
 */
describe('approving a NIN registration under review as a new patient (0177)', () => {
  const caseId = '7d3b6a52-6f1e-4a8e-9b0c-1d2e3f4a5b6d';
  const starter = '0b0e0f10-0000-4000-8000-000000000101';
  const approver = '0b0e0f10-0000-4000-8000-000000000103';
  const key = 'second-approval-0001';
  const input = { expectedVersion: 1, reason: 'Seen with their card: another person', purpose: 'healthcare-operations' as const };
  const context = (accountId: string) => ({ actor: { subject: `synthetic:${accountId}`, accountId,
    permissions: ['identity.registration.approve'], facility: { organizationId: 'organization' } }, facilityId: 'facility',
    membershipId: 'membership', correlationId: 'correlation', purposeOfUse: 'healthcare-operations' }) as unknown as DataAccessContext;

  function setup(row: Record<string, unknown>, ninHeld = false) {
    const statements: Array<{ sql: string; values: unknown[] }> = [];
    let stored: Record<string, unknown> = { id: caseId, status: 'review_required', row_version: '1', resolved_patient_id: null,
      resolved_hid_code: null, candidate_count: '2', created_by_account_id: starter, first_name: 'Ngozi', last_name: 'Fictional',
      full_name: 'Ngozi Fictional', dob: '1990-03-04', gender: 'female', nin_ciphertext: Buffer.alloc(32), nin_lookup_hmac: 'a'.repeat(64),
      nin_last4: '8901', nin_key_version: 'k1', verification_provider: 'deterministic-test', verification_reference: 'ref',
      verified_at: new Date(), nin_verified: true, has_contact: false, review_idempotency_key: null, review_request_sha256: null, ...row };
    const query = jest.fn(async (sql: string, values: unknown[] = []) => {
      const text = sql.replace(/\s+/g, ' ').trim();
      statements.push({ sql: text, values });
      if (/^select 1 from identity\.patient_identifiers/.test(text)) return { rows: [], rowCount: ninHeld ? 1 : 0 };
      if (/^update identity\.registration_cases/.test(text)) {
        stored = { ...stored, status: 'approved_new_identity', row_version: '2', resolved_patient_id: values[0], resolved_hid_code: 'HID-QX2K2M' };
      }
      return { rows: [stored], rowCount: 1 };
    });
    const database = { withTransaction: jest.fn(async (_context: unknown, action: (client: unknown) => unknown) => action({ query })) };
    const audit = { recordWithClient: jest.fn(async () => undefined), record: jest.fn(async () => undefined) };
    const hidGenerator = { reserve: async (action: (hid: string) => Promise<{ result?: unknown }>) => (await action('HID-QX2K2M')).result };
    const service = new NinRegistrationService(database as never, audit as never, {} as never, hidGenerator as never, {} as never);
    return { service, statements, audit, wrote: () => statements.filter(({ sql }) => /^(insert|update)/.test(sql)) };
  }

  it('registers a new patient when another approver decides it, and records the review', async () => {
    const { service, audit, wrote } = setup({});
    await expect(service.approveNew(caseId, input, key, context(approver))).resolves.toMatchObject({
      status: 'approved_new_identity', version: 2, candidateCount: 2, patient: { hid: 'HID-QX2K2M' } });
    const written = wrote();
    const patientId = written[0]!.values[0];
    expect(written.map(({ sql }) => sql.split(' ').slice(0, 3).join(' ').replace('update identity.registration_cases set', 'update identity.registration_cases')))
      .toEqual(['insert into identity.patients', 'insert into identity.patient_identifiers', 'update identity.registration_cases',
        'insert into identity.registration_case_events', 'insert into identity.outbox_events', 'insert into identity.outbox_events']);
    expect(written[2]!.values).toEqual([patientId, approver, 'membership', input.reason, key,
      requestDigest('identity.registration-case.approve-new', { caseId, input }), caseId]);
    expect(written[3]!.values).toEqual([caseId, approver, 'membership', 'facility', patientId, input.reason,
      '{"afterReview":true,"candidateCount":2}']);
    expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
      action: 'identity.registration-case.approve-new', patientId, reason: input.reason,
      details: { status: 'approved_new_identity', afterReview: true, candidateCount: 2 } }));
  });

  it('refuses the person who started it, before anything is written', async () => {
    const { service, statements, audit, wrote } = setup({});
    const refusal = await service.approveNew(caseId, input, key, context(starter)).catch((error: unknown) => error);
    expect(refusal).toMatchObject({ code: 'REGISTRATION_REVIEW_SECOND_PERSON_REQUIRED',
      message: 'Another approver must decide this registration, because you started it.' });
    expect((refusal as { getStatus(): number }).getStatus()).toBe(403);
    expect(wrote()).toEqual([]);
    expect(audit.recordWithClient).not.toHaveBeenCalled();
    // The refusal is on record with the case.
    expect(audit.record).toHaveBeenCalledTimes(1);
    expect(audit.record).toHaveBeenCalledWith(expect.objectContaining({ action: 'identity.registration-case.approve-new',
      resourceId: caseId, outcome: 'denied', actorAccountId: starter,
      details: { code: 'REGISTRATION_REVIEW_SECOND_PERSON_REQUIRED' } }));
    // The check needs the case's starter: the read of the case selects it.
    expect(statements[1]!.sql).toMatch(/^select .*registration\.created_by_account_id::text.* from identity\.registration_cases/);
  });

  it('refuses a case that changed since it was read', async () => {
    const { service, wrote } = setup({ row_version: '3' });
    await expect(service.approveNew(caseId, input, key, context(approver))).rejects.toMatchObject({ code: 'VERSION_CONFLICT' });
    expect(wrote()).toEqual([]);
  });

  it('leaves a case with nobody listed as it was, for the person who started it too', async () => {
    const { service, audit, wrote } = setup({ status: 'pending_new_identity_approval', candidate_count: '0' });
    await expect(service.approveNew(caseId, input, key, context(starter))).resolves.toMatchObject({ status: 'approved_new_identity' });
    expect(wrote()[3]!.values[6]).toBe('{}');
    expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
      details: { status: 'approved_new_identity' } }));
    expect((audit.recordWithClient.mock.calls as unknown[][])[0]![1]).not.toHaveProperty('reason');
  });

  it('refuses a NIN another patient already holds, with nothing written', async () => {
    const { service, wrote } = setup({}, true);
    await expect(service.approveNew(caseId, input, key, context(approver))).rejects.toMatchObject({ status: 409 });
    expect(wrote()).toEqual([]);
  });

  it.each(['linked_existing', 'rejected', 'cancelled', 'resolved_existing_identity'])('refuses a case that is %s', async (status) => {
    const { service, wrote } = setup({ status });
    await expect(service.approveNew(caseId, input, key, context(approver))).rejects.toMatchObject({ status: 409 });
    expect(wrote()).toEqual([]);
  });
});

describe('reading a registration under review by its reference (0177)', () => {
  const caseId = '7d3b6a52-6f1e-4a8e-9b0c-1d2e3f4a5b6d';
  const starter = '0b0e0f10-0000-4000-8000-000000000101';
  const reader = '0b0e0f10-0000-4000-8000-000000000103';
  const membership = '0b0e0f10-0000-4000-8000-000000000201';
  const write = 'identity.registration.write';
  const approve = 'identity.registration.approve';
  const context = (accountId: string, permissions: string[]) => ({ actor: { subject: `synthetic:${accountId}`, accountId, permissions,
    facility: { organizationId: 'organization' } }, facilityId: 'facility', membershipId: 'membership', correlationId: 'correlation',
    purposeOfUse: 'healthcare-operations' }) as unknown as DataAccessContext;
  const person = { full_name: 'Ngozi Fictional', dob: '1990-03-04', gender: 'female', created_by_membership_id: membership,
    created_by_name: 'Ada Desk' };
  const shown = { fullName: 'Ngozi Fictional', dateOfBirth: '1990-03-04', createdByMembershipId: membership, createdByName: 'Ada Desk' };
  const fields = [...Object.keys(shown), 'createdByMe', 'gender'];

  async function read(accountId: string, permissions: string[], row: Record<string, unknown> = {}) {
    const statements: string[] = [];
    const query = jest.fn(async (sql: string) => {
      statements.push(sql.replace(/\s+/g, ' ').trim());
      if (sql.includes('"fullName"')) return { rows: [{ patientId: 'listed', fullName: 'Listed First', dateOfBirth: '1990-03-04' }] };
      if (sql.includes('registration.full_name')) return { rows: [person] };
      return { rows: [{ id: caseId, status: 'review_required', row_version: '1', resolved_patient_id: null, resolved_hid_code: null,
        candidate_count: '1', contact_recorded: false, nin_verified: true, identity_evidence: 'nin_verified',
        created_by_account_id: starter, ...row }] };
    });
    const database = { withTransaction: jest.fn(async (_context: unknown, action: (client: unknown) => unknown) => action({ query })) };
    const audit = { recordWithClient: jest.fn(async () => undefined) };
    const service = new NinRegistrationService(database as never, audit as never, {} as never, {} as never, {} as never);
    const answer = await service.getCase(caseId, context(accountId, permissions));
    return { answer, statements, audited: (audit.recordWithClient.mock.calls as unknown[][])[0]![1] as { details: unknown } };
  }

  it('gives an approver the person and who started it, beside the patients listed', async () => {
    const { answer, audited } = await read(reader, [write, approve]);
    expect(answer).toMatchObject({ ...shown, gender: 'female', createdByMe: false,
      candidates: [{ patientId: 'listed', fullName: 'Listed First', dateOfBirth: '1990-03-04' }] });
    // The audit row says that they were shown, never the details.
    expect(audited.details).toEqual({ status: 'review_required', candidatesShown: true, personShown: true });
  });

  it('tells the member who started it that they did, approver or not, and for a case without a NIN', async () => {
    await expect(read(starter, [write])).resolves.toMatchObject({ answer: { ...shown, createdByMe: true } });
    await expect(read(starter, [write, approve], { identity_evidence: 'none', nin_verified: false })).resolves.toMatchObject({
      answer: { ...shown, createdByMe: true, candidates: [] } });
  });

  it('never tells the desk the sex, which can be the NIN record\'s (Q108)', async () => {
    const { answer } = await read(starter, [write]);
    expect(answer).not.toHaveProperty('gender');
  });

  it('gives another approver the person on a case without a NIN too', async () => {
    const { answer } = await read(reader, [write, approve], { identity_evidence: 'none', nin_verified: false });
    expect(answer).toMatchObject({ ...shown, gender: 'female', createdByMe: false, candidates: [{ patientId: 'listed' }] });
  });

  it.each([
    ['another member of the desk', reader, [write], {}],
    ['an approver, once the case is decided', reader, [write, approve], { status: 'approved_new_identity' }],
    ['the member who started it, once the case is decided', starter, [write], { status: 'approved_new_identity' }],
    ['an approver, when nobody is listed', reader, [write, approve], { status: 'pending_new_identity_approval', candidate_count: '0' }],
  ])('gives %s nothing more than before', async (_who, account, permissions, row) => {
    const { answer, statements, audited } = await read(account, permissions, row);
    for (const field of fields) expect(answer).not.toHaveProperty(field);
    expect(statements.some((sql) => sql.includes('registration.full_name'))).toBe(false);
    expect(audited.details).toMatchObject({ personShown: false });
  });

  it('sends the read the database suite runs, word for word', async () => {
    const { statements } = await read(reader, [write, approve]);
    const sent = statements.find((sql) => sql.includes('registration.full_name'))!;
    const suite = readFileSync(join(__dirname, '../../../ehr-api/test/database/registration-second-approval.integration.sql'), 'utf8')
      .replace(/\s+/g, ' ');
    expect(suite).toContain(`prepare case_person as ${sent};`);
    expect(sent).not.toMatch(/nin_|phone|email|licen[cs]e/);
  });
});

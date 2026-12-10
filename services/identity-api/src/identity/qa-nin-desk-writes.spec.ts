import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Logger } from '@nestjs/common';
import type { DataAccessContext } from '../common/request-context';
import {
  declaredSideOf,
  DESK_SEALS_SQL,
  deskSealOf,
  NIN_CASE_CANDIDATE_INSERT_SQL,
  NIN_CASE_INSERT_SQL,
  NIN_IDENTIFIER_INSERT_SQL,
  NIN_REGISTRATION_PATIENT_INSERT_SQL,
  NinRegistrationService,
} from './nin-registration.service';
import { NIN_SIDE_DECLARATION_SQL } from './nin-side';
import { PATIENT_NIN_SIDE_SQL } from './qoreid-verification.service';

/**
 * QA item B1 (0219): the desk's writes that store a NIN lookup declare its side
 * in their own transaction, from the seals read there; a refusal of the other
 * side is HID's fault (503, logged); no app login at a QA desk. And every new
 * statement is held, word for word, to the database suite that runs it.
 */
const words = (text: string) => text.replace(/\s+/g, ' ').trim();
const caseId = '9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d';
const context = {
  actor: { subject: 'synthetic:approver', accountId: 'f0e1d2c3-b4a5-4968-8776-655443322110' },
  facilityId: '0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d', membershipId: 'c3d4e5f6-a7b8-4c9d-8e0f-1a2b3c4d5e6f',
  correlationId: 'correlation-qa-writes', purposeOfUse: 'healthcare-operations',
} as unknown as DataAccessContext;
const SEALS = {
  real: { demo: false, qa_facility: false, qa_account: false, qa_ready: true },
  qa: { demo: false, qa_facility: true, qa_account: true, qa_ready: true },
  qaNotReady: { demo: false, qa_facility: true, qa_account: true, qa_ready: false },
  demo: { demo: true, qa_facility: false, qa_account: false, qa_ready: true },
};

function desk(status: 'pending_new_identity_approval' | 'review_required', seal: Record<string, unknown>,
  failing?: { sql: RegExp; error: unknown }) {
  const statements: Array<{ sql: string; values: unknown[] }> = [];
  const query = jest.fn(async (sql: string, values: unknown[] = []) => {
    statements.push({ sql: words(sql), values });
    if (failing && failing.sql.test(sql)) throw failing.error;
    if (sql === DESK_SEALS_SQL) return { rows: [seal] };
    if (/for update/i.test(sql)) return { rows: [{ id: caseId }] };
    if (sql.includes('registration.nin_ciphertext')) {
      return { rows: [{ id: caseId, status, row_version: '1', facility_id: context.facilityId, first_name: 'Ada',
        last_name: 'Fictional', full_name: 'Ada Fictional', dob: '1991-04-05', gender: 'female',
        nin_ciphertext: Buffer.alloc(40, 1), nin_lookup_hmac: 'b'.repeat(64), nin_last4: '8901',
        nin_key_version: 'k1', verification_provider: 'qoreid', verification_reference: '700123',
        verified_at: new Date(), review_idempotency_key: null, review_request_sha256: null, has_contact: false,
        resolved_patient_id: null, resolved_hid_code: null, candidate_count: '0' }] };
    }
    if (/^select 1 from identity\.registration_case_candidates/.test(words(sql))) {
      return { rows: [{ '?column?': 1 }], rowCount: 1 };
    }
    if (/where registration\.id = \$1/.test(sql)) {
      return { rows: [{ id: caseId, status: status === 'review_required' ? 'linked_existing' : 'approved_new_identity',
        row_version: '2', resolved_patient_id: 'b1000000-0000-4000-8000-000000000001', resolved_hid_code: 'HID-QAWRTE',
        candidate_count: '0', contact_recorded: false, nin_verified: true }] };
    }
    return { rows: [], rowCount: 0 };
  });
  const database = {
    withTransaction: jest.fn(async (_c: unknown, work: (client: unknown) => unknown) => work({ query })),
  };
  const audit = { recordWithClient: jest.fn(async () => undefined), record: jest.fn(async () => undefined) };
  const hidGenerator = { reserve: jest.fn(async (reservation: (candidate: string) => Promise<{ reserved: boolean;
    result?: unknown }>) => (await reservation('HID-QAWRTE')).result) };
  const service = new NinRegistrationService(database as never, audit as never, {} as never, hidGenerator as never,
    { name: 'qoreid' } as never);
  return { service, statements };
}

const approve = { expectedVersion: 1, reason: 'Checked the person against the NIN record',
  purpose: 'healthcare-operations' } as never;
const link = { patientId: 'b1000000-0000-4000-8000-000000000001', expectedVersion: 1,
  reason: 'Same person on review', purpose: 'healthcare-operations' } as never;

describe('a QA facility\'s desk writes (QA item B1, 0219)', () => {
  afterEach(() => jest.restoreAllMocks());

  /** Where the declaration and a statement stand among the transaction's statements, and the declared side. */
  function order(statements: Array<{ sql: string; values: unknown[] }>, statement: string) {
    const declared = statements.findIndex(({ sql }) => sql === words(NIN_SIDE_DECLARATION_SQL));
    return { side: statements[declared]?.values[0], declared, at: statements.findIndex(({ sql }) => sql === words(statement)),
      seals: statements.findIndex(({ sql }) => sql === words(DESK_SEALS_SQL)) };
  }

  it.each([
    ['a QA facility', SEALS.qa, 'sealed_qa'],
    ['a QA facility while 0219 is not in place', SEALS.qaNotReady, 'sealed_qa'],
    ['a real facility', SEALS.real, 'real'],
    ['the demo facility (not the QA tenant)', SEALS.demo, 'real'],
  ])('approveNew at %s reads the seals in its transaction and declares the side before the identifier', async (_l, seal, side) => {
    const { service, statements } = desk('pending_new_identity_approval', seal);
    await expect(service.approveNew(caseId, approve, 'approve-key-000000001', context)).resolves.toMatchObject({
      status: 'approved_new_identity' });
    const patient = statements.findIndex(({ sql }) => sql === words(NIN_REGISTRATION_PATIENT_INSERT_SQL));
    const at = order(statements, NIN_IDENTIFIER_INSERT_SQL);
    expect(at.side).toBe(side);
    expect(at.seals).toBeGreaterThanOrEqual(0);
    expect(at.seals).toBeLessThan(patient);
    expect(patient).toBeLessThan(at.declared);
    expect(at.declared).toBeLessThan(at.at);
    expect(statements[at.seals]?.values).toEqual([context.facilityId, context.actor.accountId]);
  });

  it('linkExisting at a QA facility declares the QA side before the identifier', async () => {
    const { service, statements } = desk('review_required', SEALS.qa);
    await expect(service.linkExisting(caseId, link, 'link-key-0000000000001', context)).resolves.toMatchObject({
      status: 'linked_existing' });
    const at = order(statements, NIN_IDENTIFIER_INSERT_SQL);
    expect(at.side).toBe('sealed_qa');
    expect(at.declared).toBeGreaterThan(at.seals);
    expect(at.declared).toBeLessThan(at.at);
  });

  it.each([
    ['approveNew', 'approve-new'],
    ['linkExisting', 'link-existing'],
  ])('%s answers a side mismatch (0219 refuses the identifier) 503 NIN_PROTECTION_UNAVAILABLE with a log', async (name, where) => {
    const error = jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
    const { service } = desk(name === 'approveNew' ? 'pending_new_identity_approval' : 'review_required', SEALS.qa,
      { sql: /insert into identity\.patient_identifiers/, error: Object.assign(new Error('NIN_LOOKUP_SIDE_MISMATCH'),
        { code: '42501' }) });
    const answer = name === 'approveNew' ? service.approveNew(caseId, approve, 'approve-key-000000002', context)
      : service.linkExisting(caseId, link, 'link-key-0000000000002', context);
    await expect(answer).rejects.toMatchObject({ status: 503, code: 'NIN_PROTECTION_UNAVAILABLE',
      message: 'NIN protection lookup is inconsistent' });
    expect(error).toHaveBeenCalledWith(expect.objectContaining({ event: 'nin-side-mismatch', where }));
  });

  it('answers the demo facility\'s refusal of a NIN registration\'s patient 403 NIN_REGISTRATION_NOT_AVAILABLE', async () => {
    const { service } = desk('pending_new_identity_approval', SEALS.demo,
      { sql: /insert into identity\.patients/, error: Object.assign(new Error('NIN_REGISTRATION_SEALED_FACILITY'),
        { code: '42501' }) });
    await expect(service.approveNew(caseId, approve, 'approve-key-000000003', context)).rejects.toMatchObject({
      status: 403, code: 'NIN_REGISTRATION_NOT_AVAILABLE', message: 'NIN registration is off at this facility.' });
  });

  it('fails the approval when the seals cannot be read in its transaction (nothing written after the read)', async () => {
    const { service, statements } = desk('pending_new_identity_approval', { demo: null });
    await expect(service.approveNew(caseId, approve, 'approve-key-000000004', context)).rejects.toThrow(
      'The desk seal read gave no answer');
    expect(statements.some(({ sql }) => sql === words(NIN_REGISTRATION_PATIENT_INSERT_SQL))).toBe(false);
  });
});

describe('the desk seal from DESK_SEALS_SQL\'s row, and the side a desk declares (QA item B1, 0219)', () => {
  it.each([
    ['a real desk', SEALS.real, { kind: 'open', side: 'real' }, 'real'],
    ['the demo facility or a demo account', SEALS.demo, { kind: 'demo' }, 'real'],
    ['a QA desk with 0219 in place', SEALS.qa, { kind: 'open', side: 'sealed_qa' }, 'sealed_qa'],
    ['a QA desk without it', SEALS.qaNotReady, { kind: 'closed' }, 'sealed_qa'],
  ])('reads %s', (_label, row, seal, side) => {
    expect(deskSealOf(row)).toEqual(seal);
    expect(declaredSideOf(deskSealOf(row))).toBe(side);
  });

  it.each([
    ['no row', undefined, 'The desk seal read gave no answer'],
    ['qa_ready missing', { demo: false, qa_facility: false, qa_account: false }, 'The desk seal read gave no answer'],
    ['qa_ready not a boolean', { demo: false, qa_facility: true, qa_account: true, qa_ready: 'O' },
      'The desk seal read gave no answer'],
    ['demo null', { demo: null, qa_facility: false, qa_account: false, qa_ready: true },
      'The desk seal read gave no answer'],
    ['a QA facility with a real account', { demo: false, qa_facility: true, qa_account: false, qa_ready: true },
      'The desk seal read is inconsistent'],
    ['a real facility with a QA account', { demo: false, qa_facility: false, qa_account: true, qa_ready: true },
      'The desk seal read is inconsistent'],
  ])('throws (every caller fails closed) on %s', (_label, row, message) => {
    expect(() => deskSealOf(row)).toThrow(message);
  });
});

describe('enrolment at a QA desk (QA item B1, 0219\'s N3)', () => {
  function enrolling(error: unknown) {
    const database = { withTransaction: jest.fn(async () => { throw error; }) };
    return new NinRegistrationService(database as never, {} as never, {} as never, {} as never, {} as never);
  }
  const input = { expectedVersion: 1, email: 'patient@example.invalid', reason: 'The patient asked for a login',
    purpose: 'healthcare-operations' } as never;

  it('answers the database\'s refusal of a QA facility or QA patient 403 PATIENT_ENROLLMENT_NOT_AVAILABLE', async () => {
    await expect(enrolling(Object.assign(new Error('PATIENT_ENROLLMENT_SEALED_FACILITY'), { code: '42501' }))
      .enroll(caseId, input, 'enrol-key-0000000001', context)).rejects.toMatchObject({ status: 403,
      code: 'PATIENT_ENROLLMENT_NOT_AVAILABLE', message: 'QA test patients can\'t be given an app login at the desk.' });
  });

  it('answers any other refusal as before (403 PATIENT_ENROLLMENT_DENIED)', async () => {
    await expect(enrolling(Object.assign(new Error('PATIENT_ENROLLMENT_DENIED'), { code: '42501' }))
      .enroll(caseId, input, 'enrol-key-0000000002', context)).rejects.toMatchObject({ status: 403,
      code: 'PATIENT_ENROLLMENT_DENIED' });
  });
});

describe('the statements qa-nin-qoreid-migration.integration.sql runs word for word', () => {
  const suite = readFileSync(join(__dirname, '../../../ehr-api/test/database/qa-nin-qoreid-migration.integration.sql'),
    'utf8');
  /** The body of one of the suite's pg_temp functions. */
  const body = (name: string) => new RegExp(`create function pg_temp\\.${name}\\([\\s\\S]*?as \\$\\$([\\s\\S]*?)\\$\\$`)
    .exec(suite)?.[1] ?? `pg_temp.${name} is missing`;

  it.each([
    ['nin_side_declaration', NIN_SIDE_DECLARATION_SQL],
    ['desk_seals', DESK_SEALS_SQL],
    ['patient_nin_side', PATIENT_NIN_SIDE_SQL],
    ['case_insert', NIN_CASE_INSERT_SQL],
    ['candidate_insert', NIN_CASE_CANDIDATE_INSERT_SQL],
    ['patient_insert', NIN_REGISTRATION_PATIENT_INSERT_SQL],
    ['identifier_insert', NIN_IDENTIFIER_INSERT_SQL],
  ])('pg_temp.%s', (name, statement) => {
    expect(words(body(name))).toBe(words(statement));
  });

  it('the patient insert has no RETURNING (0219\'s N4 seals the row after it is written)', () => {
    expect(NIN_REGISTRATION_PATIENT_INSERT_SQL).not.toMatch(/returning/i);
  });
});

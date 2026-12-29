import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import type { DataAccessContext } from '../common/request-context';
import { requestDigest } from '../common/idempotency';
import { NinRegistrationService } from './nin-registration.service';

/**
 * 0177: approve-new on a NIN case under review, by an approver who did not
 * start it, with a written reason, and the search that runs again when an
 * approver opens an undecided NIN case and when they decide it. The database's
 * own rules are in registration-second-approval.integration.sql, and both
 * together, over HTTP, in verify-registration-second-approval-runtime.mjs.
 * Fictional people only.
 */
const withoutNin = readFileSync(join(__dirname, '../../../ehr-api/database/migrations/0130_desk_registration_without_nin.sql'), 'utf8');
const suite = readFileSync(join(__dirname, '../../../ehr-api/test/database/registration-second-approval.integration.sql'), 'utf8')
  .replace(/\s+/g, ' ');
/** The people with the case's date of birth, as findNewMatches reads them. */
const PEOPLE = /from identity\.patients patient where patient\.status = 'active'/;
const human = (id: string, first: string, last: string, listed = false, row_version = '1') =>
  ({ id, first_name: first, last_name: last, full_name: `${first} ${last}`, dob: '1990-03-04', row_version, listed });
type Human = ReturnType<typeof human>;
/** The lookup value of a NIN that another patient gets while this approval writes. */
const TAKEN = 'b'.repeat(64);

describe('approving a NIN registration under review as a new patient (0177)', () => {
  const caseId = '7d3b6a52-6f1e-4a8e-9b0c-1d2e3f4a5b6d';
  const starter = '0b0e0f10-0000-4000-8000-000000000101';
  const approver = '0b0e0f10-0000-4000-8000-000000000103';
  const key = 'second-approval-0001';
  const input = { expectedVersion: 1, reason: 'Seen with their card: another person', purpose: 'healthcare-operations' as const };
  const context = (accountId: string) => ({ actor: { subject: `synthetic:${accountId}`, accountId,
    permissions: ['identity.registration.approve'], facility: { organizationId: 'organization' } }, facilityId: 'facility',
    membershipId: 'membership', correlationId: 'correlation', purposeOfUse: 'healthcare-operations' }) as unknown as DataAccessContext;

  /** `meanwhile`: who was registered, or changed, by the time the lock on the date of birth is held. */
  function setup(row: Record<string, unknown>, ninHeld = false, people: Human[] = [], meanwhile: Human[] = []) {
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
      if (/^insert into identity\.patient_identifiers/.test(text) && values.includes(TAKEN)) {
        throw Object.assign(new Error('duplicate key'), { code: '23505', constraint: 'patient_identifiers_lookup_uq' });
      }
      if (PEOPLE.test(text)) {
        const later = statements.some(({ sql: sent }) => sent.includes('no-nin-registration-dob:')) ? meanwhile : [];
        // Each pair after the first two values: a version, and who was read at it.
        const rows = [...people.filter(({ id }) => !later.some((other) => other.id === id)), ...later]
          .filter(({ id, row_version }) => !values.some((value, n) => n >= 2 && n % 2 === 0 && value === row_version
            && (values[n + 1] as string[]).includes(id)));
        return { rows, rowCount: rows.length };
      }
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
    const { service, statements, wrote } = setup({ row_version: '3' }, false, [human('since', 'Ngozi', 'Fictional')]);
    await expect(service.approveNew(caseId, input, key, context(approver))).rejects.toMatchObject({ code: 'VERSION_CONFLICT' });
    expect(statements.some(({ sql }) => PEOPLE.test(sql))).toBe(false);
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
    await expect(service.approveNew(caseId, input, key, context(approver))).rejects.toMatchObject({ status: 409, code: 'NIN_ALREADY_LINKED' });
    expect(wrote()).toEqual([]);
  });

  it('answers the same when another patient gets the NIN as it writes', async () => {
    const { service, wrote } = setup({ nin_lookup_hmac: TAKEN });
    await expect(service.approveNew(caseId, input, key, context(approver))).rejects.toMatchObject({ status: 409, code: 'NIN_ALREADY_LINKED' });
    expect(wrote().some(({ sql }) => sql.startsWith('update identity.registration_cases'))).toBe(false);
  });

  it.each([
    ['under review', {}, approver],
    ['with nobody listed', { status: 'pending_new_identity_approval', candidate_count: '0' }, approver],
    ['with nobody listed, for the person who started it', { status: 'pending_new_identity_approval', candidate_count: '0' }, starter],
  ])('refuses a case %s while someone who matches is not listed', async (_case, row, account) => {
    const { service, audit, wrote } = setup(row, false, [human('listed', 'Ngozika', 'Fictional', true), human('since', 'Ngozi', 'Fictional')]);
    const refusal = await service.approveNew(caseId, input, key, context(account)).catch((error: unknown) => error);
    expect(refusal).toMatchObject({ code: 'REGISTRATION_NEW_MATCH_FOUND',
      message: 'Someone already registered may be this person. Open this registration again to see them, then decide.' });
    expect((refusal as { getStatus(): number }).getStatus()).toBe(409);
    // Nothing is written, so it stays refused until the case is opened.
    expect(wrote()).toEqual([]);
    expect(audit.recordWithClient).not.toHaveBeenCalled();
    expect(audit.record).toHaveBeenCalledTimes(1);
    expect(audit.record).toHaveBeenCalledWith(expect.objectContaining({ action: 'identity.registration-case.approve-new',
      resourceId: caseId, outcome: 'denied', actorAccountId: account, details: { code: 'REGISTRATION_NEW_MATCH_FOUND' } }));
  });

  it('decides a case whose matches are all listed, whoever else has that date of birth', async () => {
    const { service, statements } = setup({}, false, [human('listed', 'Ngozi', 'Fictional', true), human('someone', 'Tunde', 'Other')]);
    await expect(service.approveNew(caseId, input, key, context(approver))).resolves.toMatchObject({ status: 'approved_new_identity' });
    const search = statements.find(({ sql }) => PEOPLE.test(sql))!;
    expect(search.values).toEqual(['1990-03-04', caseId]);
    // The database suite runs the same search, word for word, as the approver.
    expect(suite).toContain(`prepare people_now as ${search.sql};`);
    expect(search.sql).not.toMatch(/ limit /);
  });

  it('refuses a case whose match was registered while it waited for that lock', async () => {
    const { service, wrote } = setup({}, false, [human('listed', 'Ngozi', 'Fictional', true)], [human('since', 'Ngozi', 'Fictional')]);
    await expect(service.approveNew(caseId, input, key, context(approver))).rejects.toMatchObject({ code: 'REGISTRATION_NEW_MATCH_FOUND' });
    expect(wrote()).toEqual([]);
  });

  it('finds whoever is not listed, however many are and however well they match', async () => {
    const many = (count: number) => Array.from({ length: count }, (_, n) => human(`listed-${n}`, 'Ngozi', 'Fictional', true));
    for (const people of [[human('since', 'Ngozi', 'Fictional'), ...many(60)], [...many(60), human('since', 'Tunde', 'Fictional')]]) {
      const { service, wrote } = setup({}, false, people);
      await expect(service.approveNew(caseId, input, key, context(approver))).rejects.toMatchObject({ code: 'REGISTRATION_NEW_MATCH_FOUND' });
      expect(wrote()).toEqual([]);
    }
  });

  it('refuses a case when someone read before was renamed meanwhile and matches now', async () => {
    const { service, wrote } = setup({}, false, [human('unknown', 'Unknown', 'Patient')], [human('unknown', 'Ngozi', 'Fictional', false, '2')]);
    await expect(service.approveNew(caseId, input, key, context(approver))).rejects.toMatchObject({ code: 'REGISTRATION_NEW_MATCH_FOUND' });
    expect(wrote()).toEqual([]);
  });

  it('searches again under 0130\'s lock on the date of birth, only for whoever was registered or changed since', async () => {
    const { service, statements } = setup({}, false, [human('listed', 'Ngozi', 'Fictional', true), human('someone', 'Tunde', 'Other'),
      human('renamed', 'Efe', 'Other', false, '3')]);
    await service.approveNew(caseId, input, key, context(approver));
    const locked = statements.findIndex(({ sql }) => sql.includes("pg_advisory_xact_lock(hashtextextended('no-nin-registration-dob:'"));
    expect(statements[locked]!.values).toEqual(['1990-03-04']);
    const searches = statements.flatMap(({ sql, values }, index) => (PEOPLE.test(sql) ? [{ index, sql, values }] : []));
    // Around each search, the purpose of use is cleared and set again.
    expect(searches.map(({ index }) => index)).toEqual([locked - 2, locked + 2]);
    for (const { index } of searches) {
      expect(statements[index - 1]!.sql).toBe("select set_config('app.purpose_of_use', '', true)");
      expect(statements[index + 1]).toEqual({ sql: "select set_config('app.purpose_of_use', $1, true)", values: ['healthcare-operations'] });
    }
    const unchanged = (n: number) => ` and not (patient.row_version = $${n}::bigint and patient.id = any($${n + 1}::uuid[]))`;
    expect(searches[1]!.sql).toBe(searches[0]!.sql.replace(' order by', `${unchanged(3)}${unchanged(5)} order by`));
    expect(searches[1]!.values).toEqual(['1990-03-04', caseId, '1', ['listed', 'someone'], '3', ['renamed']]);
    expect(suite).toContain(`prepare people_since as ${searches[0]!.sql.replace(' order by', `${unchanged(3)} order by`)};`);
    // 0130 takes it with the same key.
    expect(withoutNin).toContain("pg_advisory_xact_lock(hashtextextended('no-nin-registration-dob:' || requested_dob::text, 0))");
  });

  it.each([
    ['under review', {}],
    ['with nobody listed', { status: 'pending_new_identity_approval', candidate_count: '0' }],
  ])('gives the new patient the contact the desk recorded, for a case %s', async (_case, row) => {
    const { service, wrote } = setup({ ...row, has_contact: true });
    await service.approveNew(caseId, input, key, context(approver));
    const copies = wrote().filter(({ sql }) => sql.startsWith('insert into identity.patient_facility_contacts'));
    expect(copies.map(({ values }) => values)).toEqual([[wrote()[0]!.values[0], caseId, approver, 'membership']]);
  });

  it('dates its events with the version the decision gives the case', async () => {
    const { service, wrote } = setup({ row_version: '4' });
    await service.approveNew(caseId, { ...input, expectedVersion: 4 }, key, context(approver));
    const events = wrote().filter(({ sql }) => sql.startsWith('insert into identity.outbox_events'));
    expect(events).toHaveLength(2);
    for (const { values } of events) expect(values).toContain(5);
  });

  it.each(['linked_existing', 'rejected', 'cancelled', 'resolved_existing_identity'])('refuses a case that is %s', async (status) => {
    const { service, wrote } = setup({ status });
    await expect(service.approveNew(caseId, input, key, context(approver))).rejects.toMatchObject({ status: 409 });
    expect(wrote()).toEqual([]);
  });
});

describe('linking a NIN registration to a listed patient', () => {
  const caseId = '7d3b6a52-6f1e-4a8e-9b0c-1d2e3f4a5b6d';
  const patientId = '0f9e8d7c-6b5a-4c3d-8e2f-1a0b9c8d7e6f';
  const input = { patientId, expectedVersion: 4, reason: 'The same person as the one listed', purpose: 'healthcare-operations' as const };
  const context = { actor: { subject: 'synthetic:approver', accountId: 'account', permissions: ['identity.registration.approve'],
    facility: { organizationId: 'organization' } }, facilityId: 'facility', membershipId: 'membership', correlationId: 'correlation',
    purposeOfUse: 'healthcare-operations' } as unknown as DataAccessContext;

  function setup(chosen: { active: boolean; has_another_nin: boolean } | undefined, held: { ninHeld?: boolean; ninTaken?: boolean; failure?: Error;
    row?: Record<string, unknown> } = {}) {
    const statements: Array<{ sql: string; values: unknown[] }> = [];
    let stored: Record<string, unknown> = { id: caseId, status: 'review_required', row_version: '4', resolved_patient_id: null,
      resolved_hid_code: null, candidate_count: '2', nin_ciphertext: Buffer.alloc(32), nin_lookup_hmac: 'a'.repeat(64),
      nin_last4: '8901', nin_key_version: 'k1', verification_provider: 'deterministic-test', verification_reference: 'ref',
      verified_at: new Date(), nin_verified: true, has_contact: false, review_idempotency_key: null, review_request_sha256: null, ...held.row };
    const query = jest.fn(async (sql: string, values: unknown[] = []) => {
      const text = sql.replace(/\s+/g, ' ').trim();
      statements.push({ sql: text, values });
      if (held.failure) throw held.failure;
      if (/^select 1 from identity\.patient_identifiers/.test(text)) return { rows: [], rowCount: held.ninHeld ? 1 : 0 };
      if (held.ninTaken && text.startsWith('insert into identity.patient_identifiers')) {
        throw Object.assign(new Error('duplicate'), { code: '23505', constraint: 'patient_identifiers_lookup_uq' });
      }
      if (text.includes('has_another_nin')) return { rows: chosen ? [chosen] : [], rowCount: chosen ? 1 : 0 };
      if (/^update identity\.registration_cases/.test(text)) {
        stored = { ...stored, status: 'linked_existing', row_version: '5', resolved_patient_id: values[0], resolved_hid_code: 'HID-QX2K2M' };
      }
      return { rows: [stored], rowCount: 1 };
    });
    const database = { withTransaction: jest.fn(async (_context: unknown, action: (client: unknown) => unknown) => action({ query })) };
    const audit = { recordWithClient: jest.fn(async () => undefined), record: jest.fn(async () => undefined) };
    const service = new NinRegistrationService(database as never, audit as never, {} as never, {} as never, {} as never);
    return { service, statements, audit };
  }
  const at = (statements: Array<{ sql: string }>, start: string) => statements.findIndex(({ sql }) => sql.startsWith(start));

  it('links an active patient without another NIN, and dates its events with the version the decision gives the case', async () => {
    const { service, statements } = setup({ active: true, has_another_nin: false });
    await expect(service.linkExisting(caseId, input, 'link-key-000000000001', context)).resolves.toMatchObject({
      status: 'linked_existing', version: 5, patient: { patientId, hid: 'HID-QX2K2M' } });
    const events = statements.filter(({ sql }) => sql.startsWith('insert into identity.outbox_events'));
    expect(events).toHaveLength(2);
    for (const { values } of events) expect(values).toContain(5);
    // Asked once the NIN is written: that waits for whoever is changing this patient, and the question then sees it.
    const [locked, added, asked] = [at(statements, "select pg_advisory_xact_lock(hashtextextended('registration-link:'"),
      at(statements, 'insert into identity.patient_identifiers'), statements.findIndex(({ sql }) => sql.includes('has_another_nin'))];
    expect(statements[locked]!.values).toEqual([patientId]);
    expect(statements[asked]!.values).toEqual([patientId, 'a'.repeat(64)]);
    expect(statements[asked]!.sql).toContain('identifier.lookup_hmac <> $2 and identifier.verified and identifier.revoked_at is null');
    expect([added, asked]).toEqual([locked + 1, locked + 2]);
  });

  it.each([
    ['who has another verified NIN', { active: true, has_another_nin: true }, 'PATIENT_ALREADY_HAS_NIN', 'This patient already has a verified NIN.'],
    ['who is no longer active', { active: false, has_another_nin: false }, 'PATIENT_NOT_A_REVIEW_CANDIDATE', 'The selected patient was not a reviewed candidate'],
    ['who can no longer be read', undefined, 'PATIENT_NOT_A_REVIEW_CANDIDATE', 'The selected patient was not a reviewed candidate'],
  ])('refuses a patient %s, and leaves the case as it is', async (_who, chosen, code, message) => {
    const { service, statements, audit } = setup(chosen);
    const refusal = await service.linkExisting(caseId, input, 'link-key-000000000002', context).catch((error: unknown) => error);
    expect(refusal).toMatchObject({ code, message });
    expect((refusal as { getStatus(): number }).getStatus()).toBe(409);
    expect(at(statements, 'update identity.registration_cases')).toBe(-1);
    expect(at(statements, 'insert into identity.outbox_events')).toBe(-1);
    expect(audit.recordWithClient).not.toHaveBeenCalled();
    recorded(audit, code);
  });

  /** The refusal is on record with the case and the patient chosen. */
  function recorded(audit: { record: jest.Mock }, code: string) {
    expect(audit.record).toHaveBeenCalledTimes(1);
    const event = (audit.record.mock.calls as unknown[][])[0]![0] as Record<string, unknown>;
    expect(event).toMatchObject({ action: 'identity.registration-case.link-existing', resourceType: 'registration-case', resourceId: caseId,
      outcome: 'denied', actorAccountId: 'account', details: { code, patientId } });
    expect(event).not.toHaveProperty('patientId');
  }

  it.each([['before it writes', { ninHeld: true }], ['as it writes', { ninTaken: true }]])(
    'refuses a NIN a patient already holds, found %s', async (_when, held) => {
      const { service, statements, audit } = setup({ active: true, has_another_nin: false }, held);
      const refusal = await service.linkExisting(caseId, input, 'link-key-000000000003', context).catch((error: unknown) => error);
      expect(refusal).toMatchObject({ code: 'NIN_ALREADY_LINKED' });
      expect((refusal as { getStatus(): number }).getStatus()).toBe(409);
      expect(at(statements, 'update identity.registration_cases')).toBe(-1);
      recorded(audit, 'NIN_ALREADY_LINKED');
    });

  it.each([
    ['a case that changed since it was read', {}, { ...input, expectedVersion: 3 }, 412, 'VERSION_CONFLICT'],
    ['a case with nobody listed', { row: { status: 'pending_new_identity_approval', candidate_count: '0' } }, input, 409, 'CONFLICT'],
    ['a closed case', { row: { status: 'cancelled', review_idempotency_key: 'another-key-00000001' } }, input, 409, 'CONFLICT'],
  ])('refuses %s, on record too', async (_which, held, body, status, code) => {
    const { service, audit } = setup({ active: true, has_another_nin: false }, held);
    const refusal = await service.linkExisting(caseId, body, 'link-key-000000000004', context).catch((error: unknown) => error);
    expect((refusal as { getStatus(): number }).getStatus()).toBe(status);
    recorded(audit, code);
  });

  it('puts a failure on record nowhere as a refusal', async () => {
    const { service, audit } = setup({ active: true, has_another_nin: false }, { failure: new Error('connection lost') });
    await expect(service.linkExisting(caseId, input, 'link-key-000000000005', context)).rejects.toThrow('connection lost');
    expect(audit.record).not.toHaveBeenCalled();
  });
});

describe('closing a NIN registration', () => {
  const caseId = '7d3b6a52-6f1e-4a8e-9b0c-1d2e3f4a5b6d';
  const starter = '0b0e0f10-0000-4000-8000-000000000101';
  const key = 'close-key-0000000001';
  const input = { expectedVersion: 4, reason: 'The patient left before a decision', purpose: 'healthcare-operations' as const };
  const context = (accountId: string) => ({ actor: { subject: `synthetic:${accountId}`, accountId, permissions: ['identity.registration.approve'],
    facility: { organizationId: 'organization' } }, facilityId: 'facility', membershipId: 'membership', correlationId: 'correlation',
    purposeOfUse: 'healthcare-operations' }) as unknown as DataAccessContext;

  function setup(row: Record<string, unknown> = {}) {
    const statements: Array<{ sql: string; values: unknown[] }> = [];
    let stored: Record<string, unknown> = { id: caseId, status: 'review_required', row_version: '4', resolved_patient_id: null,
      resolved_hid_code: null, candidate_count: '2', created_by_account_id: starter, identity_evidence: 'nin_verified', nin_verified: true,
      has_contact: false, review_idempotency_key: null, review_request_sha256: null, ...row };
    const query = jest.fn(async (sql: string, values: unknown[] = []) => {
      const text = sql.replace(/\s+/g, ' ').trim();
      statements.push({ sql: text, values });
      if (/^update identity\.registration_cases/.test(text)) stored = { ...stored, status: 'cancelled', row_version: '5' };
      return { rows: [stored], rowCount: 1 };
    });
    const database = { withTransaction: jest.fn(async (_context: unknown, action: (client: unknown) => unknown) => action({ query })) };
    const audit = { recordWithClient: jest.fn(async () => undefined), record: jest.fn(async () => undefined) };
    const service = new NinRegistrationService(database as never, audit as never, {} as never, {} as never, {} as never);
    return { service, audit, wrote: () => statements.filter(({ sql }) => /^(insert|update)/.test(sql)) };
  }

  it.each([
    ['one under review', {}, 'someone-else', 'review_required', 2],
    ['one under review they started', {}, starter, 'review_required', 2],
    ['one with nobody listed', { status: 'pending_new_identity_approval', candidate_count: '0' }, starter, 'pending_new_identity_approval', 0],
  ])('closes %s with a reason, and makes no patient', async (_which, row, account, closedFrom, candidateCount) => {
    const { service, audit, wrote } = setup(row);
    const answer = await service.close(caseId, input, key, context(account));
    expect(answer).toMatchObject({ caseId, status: 'cancelled', version: 5 });
    expect(answer).not.toHaveProperty('patient');
    // The case and its event, and nothing else.
    expect(wrote()).toEqual([
      { sql: expect.stringMatching(/^update identity\.registration_cases set status = 'cancelled', /), values: [account, 'membership',
        input.reason, key, requestDigest('identity.registration-case.close', { caseId, input }), caseId] },
      { sql: expect.stringMatching(/^insert into identity\.registration_case_events .*'cancelled'/), values: [caseId, account, 'membership',
        'facility', input.reason, JSON.stringify({ closedFrom, candidateCount })] },
    ]);
    expect(audit.recordWithClient).toHaveBeenCalledTimes(1);
    expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({
      action: 'identity.registration-case.close', resourceId: caseId, outcome: 'success', actorAccountId: account, reason: input.reason,
      details: { status: 'cancelled', closedFrom, candidateCount } }));
  });

  it('answers the same request again without a second write', async () => {
    const closed = { status: 'cancelled', row_version: '5', review_idempotency_key: key };
    const { service, audit, wrote } = setup({ ...closed, review_request_sha256: requestDigest('identity.registration-case.close', { caseId, input }) });
    await expect(service.close(caseId, input, key, context(starter))).resolves.toMatchObject({ status: 'cancelled', version: 5 });
    expect(wrote()).toEqual([]);
    expect(audit.recordWithClient).toHaveBeenCalledWith(expect.anything(), expect.objectContaining({ action: 'identity.registration-case.close.replay' }));
    const other = setup({ ...closed, review_request_sha256: 'f'.repeat(64) });
    await expect(other.service.close(caseId, input, key, context(starter))).rejects.toMatchObject({ status: 409 });
  });

  it.each([
    ['one somebody decided', { status: 'linked_existing' }, input, 409, 'REGISTRATION_CASE_ALREADY_DECIDED'],
    ['one already closed', { status: 'cancelled', review_idempotency_key: 'another-key-00000001' }, input, 409, 'REGISTRATION_CASE_ALREADY_DECIDED'],
    ['one that changed since it was read', {}, { ...input, expectedVersion: 3 }, 412, 'VERSION_CONFLICT'],
    ['one without a NIN', { identity_evidence: 'none', nin_verified: false }, input, 409, 'REGISTRATION_CASE_HAS_NO_NIN'],
  ])('refuses %s, and writes nothing', async (_which, row, body, status, code) => {
    const { service, audit, wrote } = setup(row);
    const refusal = await service.close(caseId, body, key, context(starter)).catch((error: unknown) => error);
    expect(refusal).toMatchObject({ code });
    expect((refusal as { getStatus(): number }).getStatus()).toBe(status);
    expect(wrote()).toEqual([]);
    expect(audit.recordWithClient).not.toHaveBeenCalled();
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

  async function read(accountId: string, permissions: string[], row: Record<string, unknown> = {}, people: unknown[] = [],
    meanwhile: Record<string, unknown> = {}, gone: string[] = []) {
    const statements: string[] = [];
    const written: Array<{ sql: string; values: unknown[] }> = [];
    let stored: Record<string, unknown> = { id: caseId, status: 'review_required', row_version: '1', resolved_patient_id: null,
      resolved_hid_code: null, candidate_count: '1', contact_recorded: false, nin_verified: true, identity_evidence: 'nin_verified',
      created_by_account_id: starter, first_name: 'Ngozi', last_name: 'Fictional', dob: '1990-03-04', ...row };
    const query = jest.fn(async (sql: string, values: unknown[] = []) => {
      const text = sql.replace(/\s+/g, ' ').trim();
      statements.push(text);
      if (/^(insert|update)/.test(text)) written.push({ sql: text, values });
      if (text.startsWith('insert into identity.registration_case_candidates')) return { rows: [], rowCount: gone.includes(String(values[1])) ? 0 : 1 };
      if (text.endsWith('for update')) stored = { ...stored, ...meanwhile };
      if (/^update identity\.registration_cases/.test(text)) {
        stored = { ...stored, status: 'review_required', row_version: String(Number(stored.row_version) + 1), candidate_count: '2' };
      }
      if (PEOPLE.test(text)) return { rows: people };
      if (sql.includes('"fullName"')) return { rows: [{ patientId: 'listed', fullName: 'Listed First', dateOfBirth: '1990-03-04', active: true }] };
      if (sql.includes('registration.full_name') && !sql.includes('registration.nin_ciphertext')) return { rows: [person] };
      return { rows: [stored] };
    });
    const database = { withTransaction: jest.fn(async (_context: unknown, action: (client: unknown) => unknown) => action({ query })) };
    const audit = { recordWithClient: jest.fn(async () => undefined) };
    const service = new NinRegistrationService(database as never, audit as never, {} as never, {} as never, {} as never);
    const answer = await service.getCase(caseId, context(accountId, permissions));
    return { answer, statements, written, audited: (audit.recordWithClient.mock.calls as unknown[][])[0]![1] as { details: unknown } };
  }

  it('gives an approver the person and who started it, beside the patients listed', async () => {
    const { answer, audited } = await read(reader, [write, approve]);
    expect(answer).toMatchObject({ ...shown, gender: 'female', createdByMe: false,
      candidatesShown: true, candidateCount: 1, candidates: [{ patientId: 'listed', fullName: 'Listed First', dateOfBirth: '1990-03-04', active: true }] });
    // The audit row says that they were shown, never the details.
    expect(audited.details).toEqual({ status: 'review_required', candidatesShown: true, personShown: true });
  });

  it('tells the member who started it that they did, approver or not, and for a case without a NIN', async () => {
    await expect(read(starter, [write])).resolves.toMatchObject({ answer: { ...shown, createdByMe: true, candidatesShown: true,
      candidates: [{ patientId: 'listed' }] } });
    await expect(read(starter, [write, approve], { identity_evidence: 'none', nin_verified: false })).resolves.toMatchObject({
      answer: { ...shown, createdByMe: true, candidatesShown: false, candidateCount: 1, candidates: [] } });
  });

  it('never tells the desk the sex, which can be the NIN record\'s (Q108)', async () => {
    const { answer } = await read(starter, [write]);
    expect(answer).not.toHaveProperty('gender');
  });

  it('gives another approver the person on a case without a NIN too', async () => {
    const { answer } = await read(reader, [write, approve], { identity_evidence: 'none', nin_verified: false });
    expect(answer).toMatchObject({ ...shown, gender: 'female', createdByMe: false, candidates: [{ patientId: 'listed' }] });
  });

  it.each([['with a NIN', {}], ['without one', { identity_evidence: 'none', nin_verified: false }]])(
    'tells another member of the desk that a case %s waits, and who started it', async (_which, row) => {
      const { answer, statements, audited } = await read(reader, [write], row);
      expect(answer).toMatchObject({ status: 'review_required', createdByMe: false, createdByMembershipId: membership, createdByName: 'Ada Desk',
        candidatesShown: false, candidates: [] });
      for (const field of ['fullName', 'dateOfBirth', 'gender', 'candidateCount']) expect(answer).not.toHaveProperty(field);
      expect(statements.some((sql) => sql.includes('"fullName"'))).toBe(false);
      expect(audited.details).toEqual({ status: 'review_required', candidatesShown: false, personShown: false });
    });

  it.each([
    ['an approver, once the case is decided', reader, [write, approve], { status: 'approved_new_identity' }],
    ['the member who started it, once the case is decided', starter, [write], { status: 'approved_new_identity' }],
    ['an approver, when nobody is listed', reader, [write, approve], { status: 'pending_new_identity_approval', candidate_count: '0' }],
  ])('gives %s nothing more than before', async (_who, account, permissions, row) => {
    const { answer, statements, audited } = await read(account, permissions, row);
    for (const field of [...fields, 'candidatesShown']) expect(answer).not.toHaveProperty(field);
    expect(statements.some((sql) => sql.includes('registration.full_name') && !sql.includes('registration.nin_ciphertext'))).toBe(false);
    expect(audited.details).toMatchObject({ personShown: false });
  });

  it('sends the read the database suite runs, word for word', async () => {
    const { statements } = await read(reader, [write, approve]);
    const sent = statements.find((sql) => sql.includes('registration.full_name') && !sql.includes('registration.nin_ciphertext'))!;
    expect(suite).toContain(`prepare case_person as ${sent};`);
    expect(sent).not.toMatch(/nin_|phone|email|licen[cs]e/);
  });

  const found = [human('listed', 'Ngozika', 'Fictional', true), human('since', 'Ngozi', 'Fictional'), human('someone', 'Tunde', 'Other')];
  it.each([
    ['a case under review', reader, {}, 2],
    ['a case with nobody listed', reader, { status: 'pending_new_identity_approval', candidate_count: '0' }, 1],
    ['a case with nobody listed that they started', starter, { status: 'pending_new_identity_approval', candidate_count: '0' }, 1],
  ])('lists whoever matches now when an approver opens %s', async (_case, account, row, candidateCount) => {
    const { answer, statements, written, audited } = await read(account, [write, approve], row, found);
    expect(answer).toMatchObject({ status: 'review_required', version: 2, candidates: [{ patientId: 'listed' }], ...shown });
    expect(written).toEqual([
      { sql: expect.stringMatching(/^insert into identity\.registration_case_candidates /), values: [caseId, 'since', 100,
        '["date_of_birth","first_name","last_name"]'] },
      { sql: "update identity.registration_cases set status = 'review_required', row_version = row_version + 1, "
        + 'updated_at = clock_timestamp() where id = $1', values: [caseId] },
      { sql: expect.stringMatching(/^insert into identity\.registration_case_events .*'review_required'/), values: [caseId, account,
        'membership', 'facility', JSON.stringify({ newlyListed: 1, candidateCount })] },
    ]);
    // The database suite writes the same columns, and sends the same update.
    expect(suite).toContain(written[0]!.sql.replace(/ select .*/, ''));
    expect(written[0]!.sql).toMatch(/from identity\.patients patient where patient\.id = \$2::uuid and patient\.status = 'active'$/);
    expect(suite).toContain("set status = 'review_required', row_version = row_version + 1, updated_at = clock_timestamp()");
    // The case is locked before the search, so two approvers list a match once.
    expect(statements.findIndex((sql) => sql.endsWith('for update'))).toBeLessThan(statements.findIndex((sql) => PEOPLE.test(sql)));
    expect(audited.details).toMatchObject({ status: 'review_required', candidatesShown: true, newlyListed: 1 });
  });

  it('lists everyone who matches and is not listed, on a last name and date of birth too', async () => {
    const { answer, written, audited } = await read(reader, [write, approve], {}, [...found, human('namesake', 'Tunde', 'Fictional')]);
    expect(answer).toMatchObject({ status: 'review_required', version: 2 });
    expect(written.map(({ values }) => values[1]).slice(0, 2)).toEqual(['since', 'namesake']);
    expect(written[3]!.values[4]).toBe(JSON.stringify({ newlyListed: 2, candidateCount: 3 }));
    expect(audited.details).toMatchObject({ newlyListed: 2 });
  });

  it('leaves out a patient who is no longer active by the time they are listed', async () => {
    const people = [...found, human('namesake', 'Tunde', 'Fictional')];
    const one = await read(reader, [write, approve], {}, people, {}, ['since']);
    expect(one.answer).toMatchObject({ status: 'review_required', version: 2 });
    expect(one.written.at(-1)!.values[4]).toBe(JSON.stringify({ newlyListed: 1, candidateCount: 2 }));
    expect(one.audited.details).toMatchObject({ newlyListed: 1 });
    const none = await read(reader, [write, approve], {}, people, {}, ['since', 'namesake']);
    expect(none.answer).toMatchObject({ status: 'review_required', version: 1 });
    expect(none.written.filter(({ sql }) => !sql.startsWith('insert into identity.registration_case_candidates'))).toEqual([]);
    expect(none.audited.details).not.toHaveProperty('newlyListed');
  });

  it('writes nothing when everyone who matches is listed', async () => {
    const { answer, written, audited } = await read(reader, [write, approve], {}, [found[0], found[2]]);
    expect(answer).toMatchObject({ status: 'review_required', version: 1 });
    expect(written).toEqual([]);
    expect(audited.details).not.toHaveProperty('newlyListed');
  });

  it('answers what another approver changed while it waited for the case', async () => {
    const listed = await read(reader, [write, approve], {}, [found[0], { ...found[1], listed: true }], { row_version: '2', candidate_count: '2' });
    expect(listed.answer).toMatchObject({ status: 'review_required', version: 2, candidateCount: 2 });
    const decided = await read(reader, [write, approve], {}, found, { status: 'linked_existing', row_version: '2' });
    expect(decided.answer).toMatchObject({ status: 'linked_existing', version: 2, candidates: [] });
    expect(decided.statements.some((sql) => PEOPLE.test(sql))).toBe(false);
    expect([...listed.written, ...decided.written]).toEqual([]);
  });

  it.each([
    ['the desk opens it', starter, [write], {}],
    ['it has no NIN', reader, [write, approve], { identity_evidence: 'none', nin_verified: false }],
    ['it is decided', reader, [write, approve], { status: 'approved_new_identity' }],
  ])('does not search again when %s', async (_when, account, permissions, row) => {
    const { statements, written } = await read(account, permissions, row, found);
    expect(statements.some((sql) => PEOPLE.test(sql) || sql.endsWith('for update'))).toBe(false);
    expect(written).toEqual([]);
  });
});

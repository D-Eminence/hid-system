jest.mock('jose', () => ({ createRemoteJWKSet: jest.fn(), jwtVerify: jest.fn(), SignJWT: jest.fn() }));
import 'reflect-metadata';
import { RequestMethod } from '@nestjs/common';
import { METHOD_METADATA, PATH_METADATA } from '@nestjs/common/constants';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { AUDIT_ACTION, REQUIRED_PERMISSIONS } from '../common/decorators';
import { DomainProblem } from '../common/problem';
import {
  PATIENT_MERGE_APPROVE_STARTUP_SQL, PATIENT_MERGE_FUNCTIONS, PATIENT_MERGE_ID8B_COMMANDS, PATIENT_MERGE_ID8B_FUNCTIONS,
  PATIENT_MERGE_ID8B_SIGNATURES, PATIENT_MERGE_STARTUP_SQL, patientMergeCommandSql, patientMergeCommandValues,
} from './patient-merges';
import { PatientMergesController } from './patient-merges.controller';
import {
  APPROVE_PATIENT_MERGE_SQL, CANCEL_PATIENT_MERGE_SQL, decodePatientMergeCursor, encodePatientMergeCursor,
  isPatientMergeDeadlock, LIST_PATIENT_MERGES_SQL, PATIENT_MERGE_ACTIONS, PATIENT_MERGE_DEADLOCK_PAUSE_MS,
  PATIENT_MERGE_DEADLOCK_RETRIES, patientMergeAnswer, patientMergeDeadlockPauseMs, type PatientMergeItem,
  patientMergeProblem, READ_PATIENT_MERGE_SQL, refusalIds, refusalOpenItems, REFUSE_PATIENT_MERGE_SQL,
  REQUEST_PATIENT_MERGE_SQL, UNDO_PATIENT_MERGE_SQL, UNDO_REPORT_CORRECTION_LISTS, UNDO_REPORT_KEPT_LISTS,
} from './patient-merges.service';

// ID-8a (0172): the pieces of the patient-merges module that need no HTTP
// stack. The database's own decisions are the suites'
// (services/ehr-api/test/database/patient-merge-requests.integration.sql and
// patient-merge-requests-migration.integration.sql).

const MIGRATION = readFileSync(join(__dirname, '../../../ehr-api/database/migrations/0172_patient_merge_requests.sql'), 'utf8');
// ID-8b's migration (0173): approve, undo and the link helper.
const LINK_MIGRATION = readFileSync(join(__dirname, '../../../ehr-api/database/migrations/0173_patient_merge_link.sql'), 'utf8');
const databaseError = (code: string, message: string, extra: Record<string, unknown> = {}) =>
  Object.assign(new Error(message), { code, ...extra });

function mergeItem(overrides: Partial<PatientMergeItem> = {}): PatientMergeItem {
  return {
    mergeId: '70000000-0000-4000-8000-000000000001', status: 'requested', version: 1,
    requestedAt: '2026-11-27T10:00:00.123456+00:00', reason: 'Identified by family at the bedside today',
    requestedByMe: true, decidedAt: null, decisionReason: null, cancelledAt: null, mergedAt: null, undoUntil: null,
    sourceStillAllowed: true,
    source: { patientId: '50000000-0000-4000-8000-000000000001', fullName: 'Unknown patient U-0007', sex: 'male',
      dateOfBirth: '1991-07-01', dateOfBirthEstimated: true, healthIdLast4: 'QX7P', ninStatus: 'not_verified',
      recordKind: 'unknown' },
    target: { fullName: 'Musa Bello', sex: 'male', dateOfBirth: '1990-03-14', healthIdLast4: 'AB12', ninStatus: 'verified',
      recordKind: 'standard' },
    targetPatientId: '50000000-0000-4000-8000-000000000009',
    moves: { visits: 2, notes: 3, vitals: 5, diagnoses: 1, prescriptions: 2, labRequests: 1, documents: 0, allergies: 0 },
    ...overrides,
  };
}

describe('ID-8a (0172): the routes', () => {
  function route(name: string) {
    const handler = (PatientMergesController.prototype as unknown as Record<string, object>)[name]!;
    return { base: Reflect.getMetadata(PATH_METADATA, PatientMergesController), path: Reflect.getMetadata(PATH_METADATA, handler),
      method: Reflect.getMetadata(METHOD_METADATA, handler), permissions: Reflect.getMetadata(REQUIRED_PERMISSIONS, handler),
      audit: Reflect.getMetadata(AUDIT_ACTION, handler) };
  }

  it('serves the contract\'s seven routes; the list and the read take their permission from the database', () => {
    expect(route('request')).toEqual({ base: 'identity/patient-merges', path: '/', method: RequestMethod.POST,
      permissions: ['identity.registration.write'], audit: 'identity.patient-merge.request.request' });
    expect(route('list')).toEqual({ base: 'identity/patient-merges', path: '/', method: RequestMethod.GET,
      permissions: undefined, audit: 'identity.patient-merge.list.request' });
    expect(route('read')).toEqual({ base: 'identity/patient-merges', path: ':mergeId', method: RequestMethod.GET,
      permissions: undefined, audit: 'identity.patient-merge.read.request' });
    expect(route('refuse')).toEqual({ base: 'identity/patient-merges', path: ':mergeId/refuse', method: RequestMethod.POST,
      permissions: ['identity.registration.approve'], audit: 'identity.patient-merge.refuse.request' });
    expect(route('cancel')).toEqual({ base: 'identity/patient-merges', path: ':mergeId/cancel', method: RequestMethod.POST,
      permissions: ['identity.registration.write'], audit: 'identity.patient-merge.cancel.request' });
    expect(route('approve')).toEqual({ base: 'identity/patient-merges', path: ':mergeId/approve', method: RequestMethod.POST,
      permissions: ['identity.registration.approve'], audit: 'identity.patient-merge.approve.request' });
    expect(route('undo')).toEqual({ base: 'identity/patient-merges', path: ':mergeId/undo', method: RequestMethod.POST,
      permissions: ['identity.registration.approve'], audit: 'identity.patient-merge.undo.request' });
  });

  it('names the contract\'s audit actions', () => {
    expect(PATIENT_MERGE_ACTIONS).toEqual({ request: 'identity.patient-merge.request', list: 'identity.patient-merge.list',
      listShown: 'identity.patient-merge.list.shown', read: 'identity.patient-merge.read',
      readShown: 'identity.patient-merge.read.shown', refuse: 'identity.patient-merge.refuse', cancel: 'identity.patient-merge.cancel',
      approve: 'identity.patient-merge.approve', undo: 'identity.patient-merge.undo' });
  });
});

describe('ID-8a (0172): the statements against the migration', () => {
  it('calls each of 0172\'s five entry points with its arguments, and checks EXECUTE on each at start-up', () => {
    const calls: [string, string, number][] = [
      [REQUEST_PATIENT_MERGE_SQL, 'identity.request_patient_merge', 5],
      [LIST_PATIENT_MERGES_SQL, 'identity.list_patient_merges', 5],
      [READ_PATIENT_MERGE_SQL, 'identity.read_patient_merge', 1],
      [REFUSE_PATIENT_MERGE_SQL, 'identity.refuse_patient_merge', 5],
      [CANCEL_PATIENT_MERGE_SQL, 'identity.cancel_patient_merge', 4],
    ];
    for (const [sql, name, count] of calls) {
      expect(sql).toContain(`${name}(`);
      expect(sql.match(/\$\d+/g)).toHaveLength(count);
      const signature = PATIENT_MERGE_FUNCTIONS.find((candidate) => candidate.startsWith(`${name}(`))!;
      expect(signature.slice(signature.indexOf('(') + 1, -1).split(',')).toHaveLength(count);
      expect(MIGRATION).toContain(`'${signature}'`);
      expect(PATIENT_MERGE_STARTUP_SQL).toContain(`to_regprocedure('${signature}')`);
    }
  });

  it('grants those five to the Identity runtime in the migration, and names no ID-8b command yet', () => {
    expect(MIGRATION).toContain("execute format('grant execute on function %s to hid_identity_runtime', v_signature);");
    expect(MIGRATION).not.toMatch(/create function identity\.(approve|undo)_patient_merge/);
    expect(PATIENT_MERGE_ID8B_FUNCTIONS).toEqual({ approve: 'approve_patient_merge', undo: 'undo_patient_merge' });
  });

  it('reads the same refusal codes the migration raises', () => {
    for (const code of ['MERGE_DENIED', 'MERGE_INVALID', 'IDEMPOTENCY_KEY_REUSED', 'PATIENT_NOT_FOUND',
      'MERGE_SOURCE_NOT_ALLOWED', 'MERGE_ALREADY_OPEN', 'MERGE_SEARCH_FIRST', 'MERGE_SAME_RECORD',
      'MERGE_TARGET_NOT_ALLOWED', 'MERGE_NOT_FOUND', 'MERGE_SECOND_PERSON_REQUIRED', 'MERGE_ALREADY_DECIDED',
      'VERSION_CONFLICT']) {
      expect(MIGRATION).toContain(`'${code}'`);
    }
    expect(MIGRATION).toContain('patient_merges_one_open_per_source_ux');
  });
});

describe('ID-8a (0172): the answer', () => {
  it('answers the contract\'s shape and never the target\'s patient id', () => {
    const answer = patientMergeAnswer(mergeItem());
    expect(answer).toEqual({
      mergeId: '70000000-0000-4000-8000-000000000001', status: 'requested', version: 1,
      requestedAt: '2026-11-27T10:00:00.123Z', reason: 'Identified by family at the bedside today', requestedByMe: true,
      sourceStillAllowed: true, decidedAt: null, decisionReason: null, cancelledAt: null,
      source: { patientId: '50000000-0000-4000-8000-000000000001', fullName: 'Unknown patient U-0007', sex: 'male',
        dateOfBirth: '1991-07-01', dateOfBirthEstimated: true, healthIdLast4: 'QX7P', ninStatus: 'not_verified',
        recordKind: 'unknown' },
      target: { fullName: 'Musa Bello', sex: 'male', dateOfBirth: '1990-03-14', healthIdLast4: 'AB12', ninStatus: 'verified',
        recordKind: 'standard' },
      moves: { visits: 2, notes: 3, vitals: 5, diagnoses: 1, prescriptions: 2, labRequests: 1, documents: 0, allergies: 0 },
    });
    expect(JSON.stringify(answer)).not.toContain('50000000-0000-4000-8000-000000000009');
    expect(answer).not.toHaveProperty('undoUntil');
  });

  it('answers undoUntil only once merged (ID-8b), and sourceStillAllowed only while requested', () => {
    const merged = patientMergeAnswer(mergeItem({ status: 'merged', mergedAt: '2026-11-28T10:00:00+00:00',
      undoUntil: '2026-12-28T10:00:00+00:00', sourceStillAllowed: null }));
    expect(merged).toMatchObject({ mergedAt: '2026-11-28T10:00:00.000Z', undoUntil: '2026-12-28T10:00:00.000Z',
      sourceStillAllowed: null });
    expect(patientMergeAnswer(mergeItem({ status: 'refused', sourceStillAllowed: null })).sourceStillAllowed).toBeNull();
    expect(patientMergeAnswer(mergeItem({ sourceStillAllowed: false })).sourceStillAllowed).toBe(false);
    // The status decides, whatever the item carries.
    for (const status of ['refused', 'cancelled', 'merged', 'undone'] as const) {
      expect(patientMergeAnswer(mergeItem({ status, sourceStillAllowed: true })).sourceStillAllowed).toBeNull();
    }
  });

  it('pages by the request time to the microsecond and the merge id', () => {
    const cursor = encodePatientMergeCursor('2026-11-27T10:00:00.123456+00:00', '70000000-0000-4000-8000-000000000001');
    expect(JSON.parse(Buffer.from(cursor, 'base64url').toString('utf8')))
      .toEqual({ c: '2026-11-27T10:00:00.123456+00:00', m: '70000000-0000-4000-8000-000000000001' });
    expect(cursor).toMatch(/^[A-Za-z0-9_-]{16,200}$/);
    expect(decodePatientMergeCursor(cursor)).toEqual({ requestedAt: '2026-11-27T10:00:00.123456+00:00',
      mergeId: '70000000-0000-4000-8000-000000000001' });
    expect(decodePatientMergeCursor(encodePatientMergeCursor('2026-11-27T10:00:00Z', '70000000-0000-4000-8000-000000000001')))
      .toEqual({ requestedAt: '2026-11-27T10:00:00Z', mergeId: '70000000-0000-4000-8000-000000000001' });
    expect(decodePatientMergeCursor(undefined)).toBeNull();
  });

  it('refuses a cursor PostgreSQL would not take as (timestamptz, uuid): 400, never the database', () => {
    const id = '70000000-0000-4000-8000-000000000001';
    for (const [c, m] of [['2026', id], ['27 November 2026', id], ['2026-11-27 10:00:00+00', id], ['2026-11-27T10:00:00', id],
      ['2026-11-27T10:00:00.1234567+00:00', id], ['2026-02-29T10:00:00+00:00', id], ['2026-04-31T10:00:00+00:00', id],
      ['2026-11-27T10:00:00+16:00', id], ['2026-11-27T10:00:00+00:00', '-'.repeat(36)],
      ['2026-11-27T10:00:00+00:00', `${id.slice(0, 35)}z`], ['2026-11-27T10:00:00+00:00', 7]] as const) {
      const cursor = Buffer.from(JSON.stringify({ c, m }), 'utf8').toString('base64url');
      expect(() => decodePatientMergeCursor(cursor)).toThrow(DomainProblem);
    }
    expect(decodePatientMergeCursor(encodePatientMergeCursor('2028-02-29T10:00:00+01:00', id))?.requestedAt)
      .toBe('2028-02-29T10:00:00+01:00');
  });
});

describe('ID-8a (0172): the refusals', () => {
  it.each([
    ['42501', 'MERGE_DENIED', 403, 'PERMISSION_DENIED'],
    ['22023', 'MERGE_INVALID', 400, 'VALIDATION_FAILED'],
    ['23505', 'IDEMPOTENCY_KEY_REUSED', 409, 'IDEMPOTENCY_KEY_REUSED'],
    ['P0001', 'PATIENT_NOT_FOUND', 404, 'PATIENT_NOT_FOUND'],
    ['P0001', 'MERGE_SOURCE_NOT_ALLOWED', 409, 'MERGE_SOURCE_NOT_ALLOWED'],
    ['P0001', 'MERGE_ALREADY_OPEN', 409, 'MERGE_ALREADY_OPEN'],
    ['42501', 'MERGE_SEARCH_FIRST', 403, 'MERGE_SEARCH_FIRST'],
    ['P0001', 'MERGE_SAME_RECORD', 409, 'MERGE_SAME_RECORD'],
    ['P0001', 'MERGE_TARGET_NOT_ALLOWED', 409, 'MERGE_TARGET_NOT_ALLOWED'],
    ['P0001', 'MERGE_NOT_FOUND', 404, 'MERGE_NOT_FOUND'],
    ['42501', 'MERGE_SECOND_PERSON_REQUIRED', 403, 'MERGE_SECOND_PERSON_REQUIRED'],
    ['P0001', 'MERGE_ALREADY_DECIDED', 409, 'MERGE_ALREADY_DECIDED'],
    ['40001', 'VERSION_CONFLICT', 412, 'VERSION_CONFLICT'],
  ])('%s %s is %i %s', (code, message, status, problemCode) => {
    const problem = patientMergeProblem(databaseError(code, message));
    expect(problem).toBeInstanceOf(DomainProblem);
    expect([(problem as DomainProblem).getStatus(), (problem as DomainProblem).code]).toEqual([status, problemCode]);
  });

  it('answers the contract\'s words', () => {
    const words = (code: string, message: string) => ((patientMergeProblem(databaseError(code, message)) as DomainProblem)
      .getResponse());
    expect(words('42501', 'MERGE_SECOND_PERSON_REQUIRED')).toBe('Another approver must approve this. You asked for this merge.');
    expect(words('42501', 'MERGE_SEARCH_FIRST'))
      .toBe('Search for the right record first, then ask to merge. A search result can be used for 10 minutes.');
    expect(words('P0001', 'MERGE_NOT_FOUND')).toBe('No merge request of this facility matches.');
    expect(words('P0001', 'MERGE_SOURCE_NOT_ALLOWED'))
      .toBe('Only an unknown or NIN Not Verified record that nobody signs in to can be merged into another.');
    expect(words('40001', 'VERSION_CONFLICT')).toBe('Someone else changed this merge request. Reload it and try again.');
  });

  it('answers the one-open-request index in a race MERGE_ALREADY_OPEN; anything else from the database 503', () => {
    const race = patientMergeProblem(databaseError('23505', 'duplicate key value violates unique constraint',
      { constraint: 'patient_merges_one_open_per_source_ux' })) as DomainProblem;
    expect([race.getStatus(), race.code]).toEqual([409, 'MERGE_ALREADY_OPEN']);
    for (const error of [databaseError('42883', 'function identity.request_patient_merge does not exist'),
      databaseError('42P01', 'relation does not exist'), databaseError('40001', 'could not serialize access'),
      databaseError('23505', 'duplicate key value', { constraint: 'patient_merges_pkey' }),
      databaseError('P0001', 'SOMETHING_ELSE')]) {
      const problem = patientMergeProblem(error) as DomainProblem;
      expect([problem.getStatus(), problem.code]).toEqual([503, 'MERGE_UNAVAILABLE']);
    }
    const plain = new Error('not a database error');
    expect(patientMergeProblem(plain)).toBe(plain);
  });

  it('reads the ids from a refusal\'s DETAIL only when they are uuids', () => {
    expect(refusalIds(databaseError('P0001', 'MERGE_ALREADY_DECIDED', { detail: JSON.stringify({
      mergeId: '70000000-0000-4000-8000-000000000001', sourcePatientId: '50000000-0000-4000-8000-000000000001',
      targetPatientId: '50000000-0000-4000-8000-000000000009' }) }))).toEqual({
      mergeId: '70000000-0000-4000-8000-000000000001', sourcePatientId: '50000000-0000-4000-8000-000000000001',
      targetPatientId: '50000000-0000-4000-8000-000000000009' });
    expect(refusalIds(databaseError('P0001', 'PATIENT_NOT_FOUND', { detail: '{}' }))).toEqual({});
    expect(refusalIds(databaseError('P0001', 'X', { detail: 'not json' }))).toEqual({});
    expect(refusalIds(databaseError('P0001', 'X', { detail: JSON.stringify({ mergeId: 'Musa Bello' }) }))).toEqual({});
    expect(refusalIds(new Error('plain'))).toEqual({});
  });
});

describe('ID-8b (0173): the two commands against the migration', () => {
  // The argument names 0173 gives each parameter, for the names this module uses.
  const PARAMETERS: Record<string, string> = { mergeId: 'requested_merge_id', expectedVersion: 'requested_expected_version',
    reason: 'requested_reason', idempotencyKey: 'requested_idempotency_key', requestSha256: 'requested_request_sha256' };

  it.each(['approve', 'undo'] as const)('%s: one argument list, the same names, types and order as 0173 creates it',
    (command) => {
      const { name, arguments: list } = PATIENT_MERGE_ID8B_COMMANDS[command];
      const created = new RegExp(`create function ${name.replace('.', '\\.')}\\(([^)]*)\\)`).exec(LINK_MIGRATION);
      expect(created).not.toBeNull();
      const parameters = created![1]!.split(',').map((parameter) => parameter.trim().split(/\s+/));
      expect(parameters).toEqual(list.map(([key, type]) => [PARAMETERS[key], type]));
      // 0173's own signature constant, its EXECUTE to the Identity runtime alone, and the start-up check.
      expect(LINK_MIGRATION).toContain(`'${PATIENT_MERGE_ID8B_SIGNATURES[command]}'`);
      expect(PATIENT_MERGE_APPROVE_STARTUP_SQL).toContain(`to_regprocedure('${PATIENT_MERGE_ID8B_SIGNATURES[command]}')`);
      expect(PATIENT_MERGE_STARTUP_SQL).not.toContain(name);
      expect(PATIENT_MERGE_ID8B_FUNCTIONS[command]).toBe(name.slice('identity.'.length));
    });

  it('approve mirrors 0172\'s cancel and undo mirrors refuse (with the reason after the version)', () => {
    expect(PATIENT_MERGE_ID8B_SIGNATURES).toEqual({ approve: 'identity.approve_patient_merge(uuid,bigint,text,text)',
      undo: 'identity.undo_patient_merge(uuid,bigint,text,text,text)' });
    expect(PATIENT_MERGE_ID8B_SIGNATURES.approve.slice(PATIENT_MERGE_ID8B_SIGNATURES.approve.indexOf('(')))
      .toBe(PATIENT_MERGE_FUNCTIONS[4].slice(PATIENT_MERGE_FUNCTIONS[4].indexOf('(')));
    expect(PATIENT_MERGE_ID8B_SIGNATURES.undo.slice(PATIENT_MERGE_ID8B_SIGNATURES.undo.indexOf('(')))
      .toBe(PATIENT_MERGE_FUNCTIONS[3].slice(PATIENT_MERGE_FUNCTIONS[3].indexOf('(')));
    expect(APPROVE_PATIENT_MERGE_SQL).toBe(patientMergeCommandSql('approve'));
    expect(APPROVE_PATIENT_MERGE_SQL).toBe(`select merge, replayed
  from identity.approve_patient_merge($1::uuid, $2::bigint, $3::text, $4::text)`);
    expect(UNDO_PATIENT_MERGE_SQL).toBe(`select merge, replayed
  from identity.undo_patient_merge($1::uuid, $2::bigint, $3::text, $4::text, $5::text)`);
    expect(patientMergeCommandValues('approve', { mergeId: 'm', expectedVersion: 1, idempotencyKey: 'k', requestSha256: 's' }))
      .toEqual(['m', 1, 'k', 's']);
    expect(patientMergeCommandValues('undo', { mergeId: 'm', expectedVersion: 2, reason: 'r', idempotencyKey: 'k',
      requestSha256: 's' })).toEqual(['m', 2, 'r', 'k', 's']);
  });

  it('grants the commands to the Identity runtime and answers both as (merge jsonb, replayed boolean)', () => {
    expect(LINK_MIGRATION).toContain("execute format('grant execute on function %s to hid_identity_runtime', v_signature);");
    for (const name of ['identity.approve_patient_merge', 'identity.undo_patient_merge']) {
      const body = LINK_MIGRATION.slice(LINK_MIGRATION.indexOf(`create function ${name}(`));
      expect(body.slice(0, 400)).toContain('returns table (merge jsonb, replayed boolean)');
    }
    // The helper the header reads is not named like a merge function (0172's re-run counts those).
    expect(LINK_MIGRATION).toContain('create function identity.patient_record_ids(requested_patient_id uuid)');
    expect('patient_record_ids').not.toMatch(/patient_merge/);
  });

  it('reads the same refusal codes 0173 raises, and the live-link index by name', () => {
    for (const code of ['MERGE_DENIED', 'MERGE_INVALID', 'MERGE_NOT_FOUND', 'IDEMPOTENCY_KEY_REUSED',
      'MERGE_ALREADY_DECIDED', 'MERGE_SECOND_PERSON_REQUIRED', 'VERSION_CONFLICT', 'MERGE_SOURCE_NOT_ALLOWED',
      'MERGE_TARGET_NOT_ALLOWED', 'MERGE_CHAIN', 'MERGE_SOURCE_HELD', 'MERGE_TARGET_DELETION_PENDING',
      'MERGE_SOURCE_IN_CARE', 'MERGE_NOT_MERGED', 'MERGE_UNDO_EXPIRED', 'MERGE_CARE_CHECK_UNAVAILABLE']) {
      expect(LINK_MIGRATION).toContain(`'${code}'`);
    }
    expect(LINK_MIGRATION).toContain('patient_merges_one_live_link_per_source_ux');
    // MERGE_SOURCE_IN_CARE's DETAIL carries what is open as 'open'.
    expect(LINK_MIGRATION).toMatch(/message = 'MERGE_SOURCE_IN_CARE',\s*detail = jsonb_build_object\([^;]*'open', to_jsonb\(open_items\)/);
    for (const kind of ['waiting_list', 'emergency_department', 'appointments', 'lab_work', 'pharmacy_work',
      'consultation_draft']) {
      expect(LINK_MIGRATION).toContain(`'${kind}'::text`);
    }
  });
});

describe('ID-8b (0173): every refusal approve and undo raise has its documented answer', () => {
  /** One command's body in 0173, from its create to the end of its $fn$ quote. */
  function body(name: string): string {
    const start = LINK_MIGRATION.indexOf(`create function ${name}(`);
    expect(start).toBeGreaterThan(-1);
    const end = LINK_MIGRATION.indexOf('$fn$;', start);
    expect(end).toBeGreaterThan(start);
    return LINK_MIGRATION.slice(start, end);
  }
  /** Every (SQLSTATE, message) the body raises, directly or through 0172's identity.patient_merge_refusal. */
  function raised(text: string): { pairs: string[]; raises: number } {
    const direct = [...text.matchAll(/raise exception using errcode = '([0-9A-Z]{5})',\s*message = '([A-Z][A-Z0-9_]*)'/g)];
    const refusals = [...text.matchAll(/identity\.patient_merge_refusal\('([0-9A-Z]{5})', '([A-Z][A-Z0-9_]*)'/g)];
    // Each raise is one of the two forms (none with a computed code or no SQLSTATE).
    expect(direct).toHaveLength((text.match(/raise exception/g) ?? []).length);
    return { pairs: [...new Set([...direct, ...refusals].map((match) => `${match[1]} ${match[2]}`))].sort(),
      raises: direct.length + refusals.length };
  }
  // The contract's tables (ID-8a for the shared codes, ID-8b for approve and undo): code -> HTTP status and code.
  const ANSWERS: Readonly<Record<string, readonly [number, string]>> = {
    MERGE_DENIED: [403, 'PERMISSION_DENIED'],
    MERGE_INVALID: [400, 'VALIDATION_FAILED'],
    MERGE_NOT_FOUND: [404, 'MERGE_NOT_FOUND'],
    IDEMPOTENCY_KEY_REUSED: [409, 'IDEMPOTENCY_KEY_REUSED'],
    MERGE_SECOND_PERSON_REQUIRED: [403, 'MERGE_SECOND_PERSON_REQUIRED'],
    MERGE_ALREADY_DECIDED: [409, 'MERGE_ALREADY_DECIDED'],
    VERSION_CONFLICT: [412, 'VERSION_CONFLICT'],
    MERGE_SOURCE_NOT_ALLOWED: [409, 'MERGE_SOURCE_NOT_ALLOWED'],
    MERGE_TARGET_NOT_ALLOWED: [409, 'MERGE_TARGET_NOT_ALLOWED'],
    MERGE_CHAIN: [409, 'MERGE_CHAIN'],
    MERGE_SOURCE_HELD: [409, 'MERGE_SOURCE_HELD'],
    MERGE_TARGET_DELETION_PENDING: [409, 'MERGE_TARGET_DELETION_PENDING'],
    MERGE_SOURCE_IN_CARE: [409, 'MERGE_SOURCE_IN_CARE'],
    MERGE_NOT_MERGED: [409, 'MERGE_NOT_MERGED'],
    MERGE_UNDO_EXPIRED: [409, 'MERGE_UNDO_EXPIRED'],
    // The care check unable to read a table: the contract's 503 MERGE_UNAVAILABLE.
    MERGE_CARE_CHECK_UNAVAILABLE: [503, 'MERGE_UNAVAILABLE'],
  };
  const ROUTES = {
    approve: ['MERGE_DENIED', 'MERGE_INVALID', 'MERGE_NOT_FOUND', 'IDEMPOTENCY_KEY_REUSED', 'MERGE_SECOND_PERSON_REQUIRED',
      'MERGE_ALREADY_DECIDED', 'VERSION_CONFLICT', 'MERGE_SOURCE_NOT_ALLOWED', 'MERGE_TARGET_NOT_ALLOWED', 'MERGE_CHAIN',
      'MERGE_SOURCE_HELD', 'MERGE_TARGET_DELETION_PENDING', 'MERGE_SOURCE_IN_CARE', 'MERGE_CARE_CHECK_UNAVAILABLE'],
    undo: ['MERGE_DENIED', 'MERGE_INVALID', 'MERGE_NOT_FOUND', 'IDEMPOTENCY_KEY_REUSED', 'MERGE_NOT_MERGED',
      'MERGE_UNDO_EXPIRED', 'VERSION_CONFLICT'],
  } as const;

  it.each(['approve', 'undo'] as const)('%s: 0173 raises exactly the contract\'s codes, each with a SQLSTATE Identity maps',
    (command) => {
      const { pairs, raises } = raised(body(PATIENT_MERGE_ID8B_COMMANDS[command].name));
      expect(raises).toBeGreaterThan(0);
      expect([...new Set(pairs.map((pair) => pair.split(' ')[1]))].sort()).toEqual([...ROUTES[command]].sort());
      for (const pair of pairs) {
        const [state, code] = pair.split(' ') as [string, string];
        const detail = JSON.stringify({ mergeId: '70000000-0000-4000-8000-000000000001',
          sourcePatientId: '50000000-0000-4000-8000-000000000001', targetPatientId: '50000000-0000-4000-8000-000000000009',
          ...(code === 'MERGE_SOURCE_IN_CARE' ? { open: ['waiting_list', 'lab_work'] } : {}) });
        const problem = patientMergeProblem(databaseError(state, code, { detail })) as DomainProblem;
        expect(problem).toBeInstanceOf(DomainProblem);
        expect([pair, problem.getStatus(), problem.code]).toEqual([pair, ...ANSWERS[code]!]);
        // Only MERGE_SOURCE_IN_CARE carries more than the code: what is open, passed through as kinds.
        expect(problem.extensions).toEqual(code === 'MERGE_SOURCE_IN_CARE' ? { open: ['waiting_list', 'lab_work'] } : undefined);
        expect(JSON.stringify([problem.getResponse(), problem.extensions ?? null])).not.toMatch(/50000000|70000000/);
      }
    });

  it('approve and undo each answer grantsClosed and requestsClosed in the merge, which the service maps', () => {
    for (const command of ['approve', 'undo'] as const) {
      expect(body(PATIENT_MERGE_ID8B_COMMANDS[command].name))
        .toMatch(/answer := answer \|\| jsonb_build_object\('grantsClosed', \w+, 'requestsClosed', \w+,/);
    }
  });

  it('approve answers ordersInWork and its count, and undo its report, in the merge, which the service maps', () => {
    // Twice each: the fresh call and the replay answer them.
    expect(body(PATIENT_MERGE_ID8B_COMMANDS.approve.name).match(
      /'ordersInWork', orders_in_work, 'ordersInWorkCount', orders_in_work_count\)/g)).toHaveLength(2);
    expect(body(PATIENT_MERGE_ID8B_COMMANDS.undo.name).match(
      /'undoReport', report_summary \|\| report \|\| jsonb_build_object\('listed', report_summary -> 'reviewItems',/g))
      .toHaveLength(2);
    for (const list of [...UNDO_REPORT_CORRECTION_LISTS, ...UNDO_REPORT_KEPT_LISTS]) {
      expect([list, body(PATIENT_MERGE_ID8B_COMMANDS.undo.name).includes(`"${list}": []`)]).toEqual([list, true]);
    }
    // The three parts, each in the answer, the audit row's listing and the counts, in the fresh call and the replay.
    for (const part of ['correctionsDuringLink', 'keptRecordChanges', 'writtenOnKeptRecord']) {
      expect([part, body(PATIENT_MERGE_ID8B_COMMANDS.undo.name).split(`'${part}', '{"`).length - 1]).toEqual([part, 6]);
    }
  });
});

describe('ID-8b (0173): the refusals of approve and undo', () => {
  const ids = { detail: JSON.stringify({ mergeId: '70000000-0000-4000-8000-000000000001',
    sourcePatientId: '50000000-0000-4000-8000-000000000001', targetPatientId: '50000000-0000-4000-8000-000000000009' }) };

  it.each([
    ['P0001', 'MERGE_CHAIN', 409, 'MERGE_CHAIN',
      'Other records are merged into this record, so it cannot be merged into another. Undo those merges first.'],
    ['P0001', 'MERGE_SOURCE_HELD', 409, 'MERGE_SOURCE_HELD', 'This record is under a legal hold and cannot be merged.'],
    ['P0001', 'MERGE_TARGET_DELETION_PENDING', 409, 'MERGE_TARGET_DELETION_PENDING',
      'The record to keep has an account deletion pending, so it cannot receive a merge.'],
    ['P0001', 'MERGE_NOT_MERGED', 409, 'MERGE_NOT_MERGED', 'This merge request is not merged, so there is nothing to undo.'],
    ['P0001', 'MERGE_UNDO_EXPIRED', 409, 'MERGE_UNDO_EXPIRED', 'The 30 days to undo this merge have passed.'],
  ])('%s %s is %i %s with the contract\'s words', (code, message, status, problemCode, words) => {
    const problem = patientMergeProblem(databaseError(code, message, ids)) as DomainProblem;
    expect(problem).toBeInstanceOf(DomainProblem);
    expect([problem.getStatus(), problem.code, problem.getResponse()]).toEqual([status, problemCode, words]);
    expect(problem.extensions).toBeUndefined();
    expect(JSON.stringify(problem.getResponse())).not.toContain('50000000-0000-4000-8000-000000000009');
  });

  it('MERGE_SOURCE_IN_CARE is 409 and names what is open, kinds only, never an id', () => {
    const problem = patientMergeProblem(databaseError('P0001', 'MERGE_SOURCE_IN_CARE', { detail: JSON.stringify({
      mergeId: '70000000-0000-4000-8000-000000000001', sourcePatientId: '50000000-0000-4000-8000-000000000001',
      targetPatientId: '50000000-0000-4000-8000-000000000009', open: ['waiting_list', 'appointments', 'lab_work'] }) })) as
      DomainProblem;
    expect([problem.getStatus(), problem.code, problem.getResponse()]).toEqual([409, 'MERGE_SOURCE_IN_CARE',
      'This record is still in care here. Finish or close what is open on it, then approve again.']);
    expect(problem.extensions).toEqual({ open: ['waiting_list', 'appointments', 'lab_work'] });
    expect(JSON.stringify(problem.extensions)).not.toMatch(/50000000/);
  });

  it('the in-care list keeps short lower-case kinds only, once each, in order; anything else is dropped', () => {
    const open = (value: unknown) => refusalOpenItems(databaseError('P0001', 'MERGE_SOURCE_IN_CARE',
      { detail: JSON.stringify({ open: value }) }));
    expect(open(['emergency_department', 'pharmacy_work', 'consultation_draft', 'pharmacy_work']))
      .toEqual(['emergency_department', 'pharmacy_work', 'consultation_draft']);
    expect(open(['waiting_list', '50000000-0000-4000-8000-000000000001', 'Musa Bello', 7, null, 'x'.repeat(41),
      'Waiting_list'])).toEqual(['waiting_list']);
    expect(open('waiting_list')).toEqual([]);
    expect(refusalOpenItems(databaseError('P0001', 'MERGE_SOURCE_IN_CARE', { detail: 'not json' }))).toEqual([]);
    expect(refusalOpenItems(new Error('plain'))).toEqual([]);
  });

  it('the live-link index in a race is MERGE_SOURCE_NOT_ALLOWED; the care check unavailable and a missing 0173 are 503', () => {
    const race = patientMergeProblem(databaseError('23505', 'duplicate key value violates unique constraint',
      { constraint: 'patient_merges_one_live_link_per_source_ux' })) as DomainProblem;
    expect([race.getStatus(), race.code]).toEqual([409, 'MERGE_SOURCE_NOT_ALLOWED']);
    for (const error of [databaseError('55000', 'MERGE_CARE_CHECK_UNAVAILABLE', { detail: 'ehr.appointments is not readable' }),
      databaseError('42883', 'function identity.approve_patient_merge(uuid, bigint, text, text) does not exist'),
      databaseError('42501', 'permission denied for function undo_patient_merge'),
      databaseError('P0001', 'MERGE_SOMETHING_NEW')]) {
      const problem = patientMergeProblem(error) as DomainProblem;
      expect([problem.getStatus(), problem.code]).toEqual([503, 'MERGE_UNAVAILABLE']);
    }
  });
});

describe('ID-8b (0173): approve and undo cancelled as a deadlock (40P01; round-2 R2-1)', () => {
  it('runs the call again twice at most (three tries in all)', () => {
    expect(PATIENT_MERGE_DEADLOCK_RETRIES).toBe(2);
  });

  it('pauses a whole number of milliseconds from 50 to 150, both included, spread by the random draw', () => {
    expect(PATIENT_MERGE_DEADLOCK_PAUSE_MS).toEqual({ min: 50, max: 150 });
    expect(patientMergeDeadlockPauseMs(() => 0)).toBe(50);
    expect(patientMergeDeadlockPauseMs(() => 0.5)).toBe(100);
    expect(patientMergeDeadlockPauseMs(() => 0.999_999_999)).toBe(150);
    // A draw outside [0, 1) still gives a pause inside the window.
    expect(patientMergeDeadlockPauseMs(() => 1)).toBe(150);
    expect(patientMergeDeadlockPauseMs(() => -1)).toBe(50);
    expect(patientMergeDeadlockPauseMs(() => Number.NaN)).toBe(50);
    const drawn = new Set(Array.from({ length: 2_000 }, () => patientMergeDeadlockPauseMs()));
    for (const milliseconds of drawn) {
      expect(Number.isInteger(milliseconds) && milliseconds >= 50 && milliseconds <= 150).toBe(true);
    }
    expect(drawn.size).toBeGreaterThan(50);
  });

  it('is a deadlock by SQLSTATE 40P01 alone, never by other codes or words', () => {
    expect(isPatientMergeDeadlock(databaseError('40P01', 'deadlock detected'))).toBe(true);
    expect(isPatientMergeDeadlock({ code: '40P01' })).toBe(true);
    for (const error of [databaseError('40001', 'could not serialize access'), databaseError('40001', 'VERSION_CONFLICT'),
      databaseError('55P03', 'could not obtain lock'), databaseError('XX000', 'deadlock detected'),
      databaseError('57014', 'canceling statement due to statement timeout'), new Error('deadlock detected'),
      new DomainProblem(503, 'MERGE_UNAVAILABLE', 'Merging records is not available right now.'), '40P01', null, undefined]) {
      expect(isPatientMergeDeadlock(error)).toBe(false);
    }
  });

  it('a 40P01 left after the retries is answered as before: 503 MERGE_UNAVAILABLE', () => {
    const problem = patientMergeProblem(databaseError('40P01', 'deadlock detected')) as DomainProblem;
    expect([problem.getStatus(), problem.code]).toEqual([503, 'MERGE_UNAVAILABLE']);
  });
});

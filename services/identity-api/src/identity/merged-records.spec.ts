import { ForbiddenException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { AuditService } from '../audit/audit.service';
import type { DataAccessContext } from '../common/request-context';
import type { DatabaseService } from '../database/database.service';
import { IdentityService } from './identity.service';
import type { IdentityProvider } from './identity.types';
import { MERGED_RECORDS_SQL, MergedRecordsReader, NO_MERGED_RECORDS, PATIENT_RECORD_IDS_PRESENT_SQL } from './merged-records';
import { PostgresIdentityProvider } from './postgres-identity.provider';

// ID-8b (0173): the patient header's line "includes records from a merged
// record". identity.patient_record_ids(p) answers p and its live sources only
// while the session's own gate allows read_records on p, so the count is what
// the chart shows; the database suites
// (services/ehr-api/test/database/patient-merge-link*.integration.sql) hold
// the helper itself.

const patientId = '50000000-0000-4000-8000-000000000009';
const sourceId = '50000000-0000-4000-8000-000000000001';
const facilityId = '10000000-0000-4000-8000-000000000002';
const membershipId = '40000000-0000-4000-8000-000000000001';
const context = { actor: { kind: 'staff', subject: 'staff:doctor', accountId: '20000000-0000-4000-8000-000000000001',
  facility: { organizationId: '10000000-0000-4000-8000-000000000001' } }, facilityId, membershipId,
correlationId: 'id8b-header-correlation', purposeOfUse: 'direct-care' } as unknown as DataAccessContext;

function client(present: boolean | Error, merged: unknown = 0) {
  const query = jest.fn(async (sql: string, _values?: unknown[]) => {
    if (sql === PATIENT_RECORD_IDS_PRESENT_SQL) {
      if (present instanceof Error) throw present;
      return { rows: [{ present }] };
    }
    if (sql === MERGED_RECORDS_SQL) {
      if (merged instanceof Error) throw merged;
      return { rows: [{ merged_count: merged }] };
    }
    throw new Error(`unexpected ${sql}`);
  });
  return { query, client: { query } as unknown as PoolClient };
}

describe('MergedRecordsReader (ID-8b, 0173)', () => {
  it('reads the count through identity.patient_record_ids, once the helper is there, and asks for it only until it is',
    async () => {
      const reader = new MergedRecordsReader();
      const { query, client: pool } = client(true, 2);
      await expect(reader.read(pool, patientId)).resolves.toEqual({ included: true, count: 2 });
      await expect(reader.read(pool, patientId)).resolves.toEqual({ included: true, count: 2 });
      expect(query.mock.calls.filter(([sql]) => sql === PATIENT_RECORD_IDS_PRESENT_SQL)).toHaveLength(1);
      expect(query.mock.calls.filter(([sql]) => sql === MERGED_RECORDS_SQL).map(([, values]) => values))
        .toEqual([[patientId], [patientId]]);
    });

  it('the statements: the helper by its exact signature, and the count of every id but the patient\'s own', () => {
    expect(PATIENT_RECORD_IDS_PRESENT_SQL).toBe(
      "select to_regprocedure('identity.patient_record_ids(uuid)') is not null as present");
    expect(MERGED_RECORDS_SQL).toBe('select cardinality(identity.patient_record_ids($1::uuid)) - 1 as merged_count');
    // It never reads identity.patient_merges itself (the runtime has no privilege on it).
    expect(MERGED_RECORDS_SQL).not.toContain('patient_merges');
  });

  it('before 0173: nothing merged in, and the next read asks again', async () => {
    const reader = new MergedRecordsReader();
    const { query, client: pool } = client(false, 5);
    await expect(reader.read(pool, patientId)).resolves.toEqual(NO_MERGED_RECORDS);
    await expect(reader.read(pool, patientId)).resolves.toEqual({ included: false, count: 0 });
    expect(query.mock.calls.filter(([sql]) => sql === PATIENT_RECORD_IDS_PRESENT_SQL)).toHaveLength(2);
    expect(query.mock.calls.some(([sql]) => sql === MERGED_RECORDS_SQL)).toBe(false);
  });

  it.each([[0, false, 0], ['3', true, 3], [null, false, 0], [-1, false, 0], ['x', false, 0], [1.5, false, 0]] as const)(
    'a count of %j is included %s with count %i', async (merged, included, count) => {
      await expect(new MergedRecordsReader().read(client(true, merged).client, patientId))
        .resolves.toEqual({ included, count });
    });

  it('any other failure is the caller\'s: it is not read as "nothing merged in"', async () => {
    await expect(new MergedRecordsReader().read(client(true, new Error('permission denied for function')).client, patientId))
      .rejects.toThrow('permission denied');
    await expect(new MergedRecordsReader().read(client(new Error('connection reset')).client, patientId))
      .rejects.toThrow('connection reset');
  });
});

describe('PostgresIdentityProvider.mergedRecords (ID-8b, 0173)', () => {
  it('reads as the member at the facility with the request\'s purpose, read-only', async () => {
    const { client: pool } = client(true, 1);
    const withTransaction = jest.fn(async (_context: DataAccessContext, work: (c: PoolClient) => Promise<unknown>,
      _options?: unknown) => work(pool));
    const provider = new PostgresIdentityProvider({ withTransaction } as unknown as DatabaseService);
    await expect(provider.mergedRecords(patientId, context)).resolves.toEqual({ included: true, count: 1 });
    expect(withTransaction).toHaveBeenCalledWith(context, expect.any(Function), { readOnly: true });
  });
});

describe('IdentityService.lookupPatient: the header\'s mergedRecords (ID-8b, 0173)', () => {
  const patient = { id: patientId, hidCode: 'HID-QX7K2M', firstName: 'Ada', lastName: 'Fictional', fullName: 'Ada Fictional',
    dateOfBirth: '1991-04-05', gender: 'female', rowVersion: 3, ninVerified: true, recordKind: 'standard' as const };
  const allow = { allowed: true, patientId, facilityId, membershipId, scope: 'read_records' as const,
    purpose: 'direct-care' as const, consentGrantId: '60000000-0000-4000-8000-000000000001',
    expiresAt: '2026-12-01T18:00:00.000Z', breakGlass: false };

  function service(overrides: Partial<IdentityProvider> = {}, withMerged = true) {
    const provider = {
      lookupExactHid: jest.fn(async () => patient),
      authorize: jest.fn(async () => allow),
      consentStatus: jest.fn(),
      ...(withMerged ? { mergedRecords: jest.fn(async () => ({ included: true, count: 1 })) } : {}),
      ...overrides,
    } as unknown as IdentityProvider & { mergedRecords?: jest.Mock };
    const audit = { record: jest.fn(async () => undefined) };
    return { provider, audit, identity: new IdentityService(provider, audit as unknown as AuditService) };
  }

  it('answers mergedRecords on the patient after the decision allows, asked with the request\'s context', async () => {
    const { identity, provider, audit } = service();
    const answer = await identity.lookupPatient('HID-QX7K2M', 'direct-care', context);
    expect(answer.patient.mergedRecords).toEqual({ included: true, count: 1 });
    expect(provider.mergedRecords).toHaveBeenCalledWith(patientId, context);
    expect((provider.authorize as jest.Mock).mock.invocationCallOrder[0]!)
      .toBeLessThan(provider.mergedRecords!.mock.invocationCallOrder[0]!);
    // A count only: no merged record's id in the answer or the audit row.
    expect(JSON.stringify(answer)).not.toContain(sourceId);
    expect(audit.record).toHaveBeenCalledWith(expect.objectContaining({ action: 'identity.patient.lookup',
      outcome: 'success', patientId, details: { consentGrantId: allow.consentGrantId, breakGlass: false,
        mergedRecords: 1 } }));
  });

  it('nothing merged in: included false, count 0, and the success row is as before', async () => {
    const { identity, provider, audit } = service({ mergedRecords: jest.fn(async () => ({ included: false, count: 0 })) });
    const answer = await identity.lookupPatient('HID-QX7K2M', 'emergency', context);
    expect(answer.patient.mergedRecords).toEqual({ included: false, count: 0 });
    expect(provider.mergedRecords).toHaveBeenCalledTimes(1);
    expect(audit.record).toHaveBeenCalledWith(expect.objectContaining({ outcome: 'success',
      details: { consentGrantId: allow.consentGrantId, breakGlass: false } }));
  });

  it('a refused lookup never asks: 403 as today', async () => {
    const { identity, provider } = service({ authorize: jest.fn(async () => ({ ...allow, allowed: false })) });
    await expect(identity.lookupPatient('HID-QX7K2M', 'direct-care', context)).rejects.toBeInstanceOf(ForbiddenException);
    expect(provider.mergedRecords).not.toHaveBeenCalled();
  });

  it('a failed read fails the lookup with its own failure row, never a header that hides merged records', async () => {
    const failure = new Error('permission denied for function patient_record_ids');
    const { identity, audit } = service({ mergedRecords: jest.fn(async () => { throw failure; }) });
    await expect(identity.lookupPatient('HID-QX7K2M', 'direct-care', context)).rejects.toBe(failure);
    expect(audit.record).toHaveBeenCalledTimes(1);
    expect(audit.record).toHaveBeenCalledWith(expect.objectContaining({ action: 'identity.patient.lookup',
      outcome: 'failure', patientId, details: { dependency: 'identity-provider', step: 'merged-records' } }));
  });

  it('a provider without the read (an older one) answers nothing merged in', async () => {
    const { identity } = service({}, false);
    await expect(identity.lookupPatient('HID-QX7K2M', 'direct-care', context)).resolves.toMatchObject({
      patient: { patientId, mergedRecords: { included: false, count: 0 } } });
  });
});

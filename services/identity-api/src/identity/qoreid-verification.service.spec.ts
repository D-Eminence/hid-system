import type { PoolClient } from 'pg';
import type { HidRequest } from '../common/request-context';
import * as environment from '../config/environment';
import type { DatabaseService } from '../database/database.service';
import type { IntegrationRuntimeService } from '../integrations/integration-runtime.service';
import { DomainProblem } from '../common/problem';
import type { QoreIdVerificationAdapter } from './qoreid-verification.adapter';
import type { NinCheckOnce } from './nin-check-once';
import { passThroughNinCheck } from '../testing/nin-check-store.fake';
import type { NinIdentifierProtector } from './nin-identifier-protector';
import { PATIENT_NIN_SIDE_SQL, QoreIdVerificationService } from './qoreid-verification.service';
import { Logger } from '@nestjs/common';

const patientRequest = {
  correlationId: 'qoreid-service-test-01',
  actor: {
    kind: 'patient', patientId: 'a0000000-0000-4000-8000-000000000001',
    accountId: 'a0000000-0000-4000-8000-000000000002', id: 'actor-id', subject: 'patient:subject',
    sessionId: 'a0000000-0000-4000-8000-000000000003', roles: [], permissions: [], facilityIds: [], facilities: [],
    authenticationMethod: 'oidc',
  },
  header: () => undefined,
} as unknown as HidRequest;

function setup(enabled: boolean, selfBinding = true) {
  let profileDateOfBirth: string | null = '1991-03-04';
  let ninEligibility: 'bound_exact' | 'legacy_unbound' | 'denied' = 'bound_exact';
  // QA item B1: what the patient's side read answers (PATIENT_NIN_SIDE_SQL), or the error it raises.
  let patientSide: { qa: unknown; demo: unknown } | Error = { qa: false, demo: false };
  let bindError: unknown;
  const query = jest.fn(async (sql: string, _values?: readonly unknown[]) => {
    if (sql.includes('patient_self_profile')) return { rows: [{ profile: {
      patientId: 'a0000000-0000-4000-8000-000000000001', firstName: 'Samplefirst', lastName: 'Samplelast',
      dateOfBirth: profileDateOfBirth,
    } }] };
    if (sql.includes('patient_self_nin_eligibility')) return { rows: [{ state: ninEligibility }] };
    if (sql.includes('bind_my_verified_nin') && bindError) throw bindError;
    if (sql.includes('bind_my_verified_nin')) return { rows: [{
      evidenceId: 'a0000000-0000-4000-8000-000000000004', recordedAt: new Date('2026-01-01T00:00:00.000Z'),
    }] };
    if (sql.includes('record_my_nin_verification_evidence')) return { rows: [{
      evidenceId: 'a0000000-0000-4000-8000-000000000004', recordedAt: new Date('2026-01-01T00:00:00.000Z'),
    }] };
    return { rows: [] };
  });
  const client = { query } as unknown as PoolClient;
  const database = {
    withSystemTransaction: jest.fn(async (_correlation: string, operation: (value: PoolClient) => Promise<unknown>) => operation(client)),
    withTransaction: jest.fn(),
    query: jest.fn(async (sql: string) => {
      if (sql !== PATIENT_NIN_SIDE_SQL) return { rows: [] };
      if (patientSide instanceof Error) throw patientSide;
      return { rows: [patientSide] };
    }),
  } as unknown as DatabaseService;
  const provider = {
    verifyNin: jest.fn().mockResolvedValue({ provider: 'qoreid', state: 'verified', providerReference: '99',
      ninBinding: { nin: '12345678901', firstName: 'Samplefirst', lastName: 'Samplelast', dateOfBirth: '1991-03-04' },
      respondedAt: new Date().toISOString() }),
    verifyCac: jest.fn(),
  } as unknown as QoreIdVerificationAdapter;
  const integrations = { assertAvailable: jest.fn().mockResolvedValue(undefined),
    consumePatientQuota: jest.fn().mockResolvedValue(undefined),
    consumeQuota: jest.fn().mockResolvedValue(undefined) } as unknown as IntegrationRuntimeService;
  const ninProtector = { lookup: jest.fn().mockReturnValue('a'.repeat(64)),
    protectPatientSelf: jest.fn().mockReturnValue({ lookupHmac: 'a'.repeat(64),
      ciphertext: Buffer.alloc(32, 1), keyVersion: 'test-v1', last4: '8901' }),
    protectPatientSelfProfile: jest.fn().mockReturnValue({ ciphertext: Buffer.alloc(64, 2),
      sha256: 'b'.repeat(64), keyVersion: 'test-v1' }) } as unknown as NinIdentifierProtector;
  jest.spyOn(environment, 'getEnvironment').mockReturnValue({ QOREID_ENABLED: enabled,
    QOREID_PATIENT_SELF_NIN_BINDING_ENABLED: selfBinding } as environment.Environment);
  const ninCheck = passThroughNinCheck();
  return { service: new QoreIdVerificationService(database, provider, integrations, ninProtector,
    ninCheck as unknown as NinCheckOnce), provider, query, database, ninCheck,
    integrations, ninProtector,
    setProfileDateOfBirth: (value: string | null) => { profileDateOfBirth = value; },
    setNinEligibility: (value: 'bound_exact' | 'legacy_unbound' | 'denied') => { ninEligibility = value; },
    setPatientSide: (value: { qa: unknown; demo: unknown } | Error) => { patientSide = value; },
    setBindError: (value: unknown) => { bindError = value; } };
}

describe('QoreID verification service', () => {
  afterEach(() => jest.restoreAllMocks());

  // The signed-in route binds a NIN on a name and date-of-birth match, with no
  // proof that the patient holds the NIN. While its flag is off it refuses
  // first: no lookup, no quota charge, no evidence row.
  it.each([[true], [false]])('refuses the signed-in NIN binding while its flag is off (QoreID enabled: %s)', async (enabled) => {
    const { service, provider, integrations, query, database, ninProtector } = setup(enabled, false);
    await expect(service.verifyPatientNin(patientRequest, '12345678901'))
      .rejects.toMatchObject({ status: 503, code: 'QOREID_PATIENT_NIN_BINDING_DISABLED' });
    expect(provider.verifyNin).not.toHaveBeenCalled();
    expect(integrations.assertAvailable).not.toHaveBeenCalled();
    expect(integrations.consumePatientQuota).not.toHaveBeenCalled();
    expect(ninProtector.lookup).not.toHaveBeenCalled();
    expect(database.withSystemTransaction).not.toHaveBeenCalled();
    expect(database.withTransaction).not.toHaveBeenCalled();
    expect(query).not.toHaveBeenCalled();
  });

  it('refuses a caller that is not a patient before the binding flag', async () => {
    const { service } = setup(true, false);
    await expect(service.verifyPatientNin({ ...patientRequest, actor: undefined } as unknown as typeof patientRequest, '12345678901'))
      .rejects.toMatchObject({ status: 403, code: 'PATIENT_SESSION_REQUIRED' });
  });

  it('does not call QoreID while disabled, but records only a disabled evidence state', async () => {
    const { service, provider, query } = setup(false);
    await expect(service.verifyPatientNin(patientRequest, '12345678901'))
      .rejects.toMatchObject({ code: 'QOREID_DISABLED', status: 503 });
    expect(provider.verifyNin).not.toHaveBeenCalled();
    expect(query.mock.calls[1]?.[1]).toEqual([
      'patient:subject', patientRequest.actor!.sessionId, 'disabled', null, 'disabled', null,
    ]);
    expect(JSON.stringify(query.mock.calls)).not.toContain('12345678901');
  });

  it('stops new verification when QoreID is paused without changing existing patient state', async () => {
    const { service, provider, integrations, query } = setup(true);
    (integrations.assertAvailable as jest.Mock).mockRejectedValue(
      new DomainProblem(503, 'INTEGRATION_PAUSED', 'External verification is temporarily unavailable'));
    await expect(service.verifyPatientNin(patientRequest, '12345678901'))
      .rejects.toMatchObject({ code: 'INTEGRATION_PAUSED', status: 503 });
    expect(provider.verifyNin).not.toHaveBeenCalled();
    expect(query.mock.calls.some(([sql]) => sql.includes('record_my_nin_verification_evidence'))).toBe(true);
  });

  it('returns a normalized result only after the session-bound evidence command succeeds', async () => {
    const { service, provider, integrations, query } = setup(true);
    await expect(service.verifyPatientNin(patientRequest, '12345678901')).resolves.toEqual({
      entityType: 'patient', verificationType: 'nin', provider: 'qoreid', state: 'verified',
      providerReference: '99', recordedAt: '2026-01-01T00:00:00.000Z',
    });
    expect(provider.verifyNin).toHaveBeenCalledWith('12345678901', {
      firstName: 'Samplefirst', lastName: 'Samplelast', dateOfBirth: '1991-03-04',
    }, 'exact', { timeoutMs: expect.any(Number) });
    expect(integrations.consumePatientQuota).toHaveBeenCalledWith(patientRequest.correlationId,
      'patient:subject', patientRequest.actor!.sessionId, 'real');
    expect(query.mock.calls.some(([sql]) => sql.includes('record_my_verified_nin_date_of_birth'))).toBe(false);
    const bindingCall = query.mock.calls.find(([sql]) => sql.includes('bind_my_verified_nin'));
    expect(bindingCall?.[1]).toEqual([
      'patient:subject', patientRequest.actor!.sessionId, expect.any(String), 'a'.repeat(64),
      Buffer.alloc(32, 1), 'test-v1', '8901', '99', Buffer.alloc(64, 2), 'b'.repeat(64),
    ]);
    expect(JSON.stringify(bindingCall?.[1])).not.toContain('12345678901');
  });

  it('rejects callers that are not a current patient before provider access', async () => {
    const { service, provider, database } = setup(true);
    const staffRequest = { ...patientRequest, actor: { ...patientRequest.actor!, kind: 'staff', patientId: undefined, sessionId: undefined } } as HidRequest;
    await expect(service.verifyPatientNin(staffRequest, '12345678901')).rejects.toMatchObject({ code: 'PATIENT_SESSION_REQUIRED', status: 403 });
    expect(provider.verifyNin).not.toHaveBeenCalled();
    expect(database.withSystemTransaction).not.toHaveBeenCalled();
  });

  it('records a provider failure category without forwarding provider diagnostics', async () => {
    const { service, provider, query } = setup(true);
    (provider.verifyNin as jest.Mock).mockRejectedValue(new DomainProblem(503, 'QOREID_TIMEOUT', 'provider diagnostic must not escape'));
    await expect(service.verifyPatientNin(patientRequest, '12345678901')).rejects.toMatchObject({ code: 'QOREID_TIMEOUT', status: 503 });
    const evidenceCall = query.mock.calls.find(([sql]) => sql.includes('record_my_nin_verification_evidence'));
    expect(evidenceCall?.[1]).toEqual([
      'patient:subject', patientRequest.actor!.sessionId, 'provider_error', null, 'timeout', null,
    ]);
  });

  it('requires dateOfBirth, before any lookup, when the profile has none (a sign-up without NIN)', async () => {
    const { service, provider, integrations, query, setProfileDateOfBirth } = setup(true);
    setProfileDateOfBirth(null);
    await expect(service.verifyPatientNin(patientRequest, '12345678901'))
      .rejects.toMatchObject({ code: 'VALIDATION_FAILED', status: 400, errors: [expect.objectContaining({ field: 'dateOfBirth' })] });
    await expect(service.verifyPatientNin(patientRequest, '12345678901', '2999-01-01'))
      .rejects.toMatchObject({ code: 'VALIDATION_FAILED', status: 400 });
    expect(provider.verifyNin).not.toHaveBeenCalled();
    expect(integrations.consumePatientQuota).not.toHaveBeenCalled();
    expect(query.mock.calls.some(([sql]) => sql.includes('record_my_nin_verification_evidence'))).toBe(false);
  });

  it('binds a sign-up patient on the stated date of birth and names in either order, and records the date', async () => {
    const { service, provider, query, setProfileDateOfBirth, setNinEligibility } = setup(true);
    setProfileDateOfBirth(null); setNinEligibility('legacy_unbound');
    (provider.verifyNin as jest.Mock).mockResolvedValue({ provider: 'qoreid', state: 'verified', providerReference: '99',
      ninBinding: { nin: '12345678901', firstName: 'SAMPLELAST', lastName: 'Samplefirst', dateOfBirth: '1990-02-03' },
      respondedAt: new Date().toISOString() });
    await expect(service.verifyPatientNin(patientRequest, '12345678901', '1990-02-03'))
      .resolves.toMatchObject({ state: 'verified' });
    expect(provider.verifyNin).toHaveBeenCalledWith('12345678901',
      { firstName: 'Samplefirst', lastName: 'Samplelast', dateOfBirth: '1990-02-03' }, 'either',
      { timeoutMs: expect.any(Number) });
    const dateCall = query.mock.calls.find(([sql]) => sql.includes('record_my_verified_nin_date_of_birth'));
    expect(dateCall?.[1]).toEqual(['patient:subject', patientRequest.actor!.sessionId, expect.any(String), '1990-02-03']);
    const bindingCall = query.mock.calls.find(([sql]) => sql.includes('bind_my_verified_nin'));
    expect(dateCall?.[1]?.[2]).toBe(bindingCall?.[1]?.[2]);
  });

  it('refuses a sign-up patient 409 PATIENT_NIN_DETAILS_MISMATCH when the record does not match, after recording the outcome', async () => {
    const { service, provider, query, setProfileDateOfBirth, setNinEligibility } = setup(true);
    setProfileDateOfBirth(null); setNinEligibility('legacy_unbound');
    (provider.verifyNin as jest.Mock).mockResolvedValue({ provider: 'qoreid', state: 'not_verified',
      providerReference: '99', respondedAt: new Date().toISOString() });
    await expect(service.verifyPatientNin(patientRequest, '12345678901', '1990-02-03'))
      .rejects.toMatchObject({ status: 409, code: 'PATIENT_NIN_DETAILS_MISMATCH', message: 'The NIN details do not match your profile.' });
    expect(query.mock.calls.some(([sql]) => sql.includes('record_my_nin_verification_evidence'))).toBe(true);
    expect(query.mock.calls.some(([sql]) => sql.includes('bind_my_verified_nin'))).toBe(false);
  });

  it('keeps a profile date of birth: a stated date that differs is refused before any lookup, an equal one is accepted', async () => {
    const { service, provider, integrations } = setup(true);
    await expect(service.verifyPatientNin(patientRequest, '12345678901', '1990-01-01'))
      .rejects.toMatchObject({ status: 409, code: 'PATIENT_NIN_DETAILS_MISMATCH' });
    expect(provider.verifyNin).not.toHaveBeenCalled();
    expect(integrations.consumePatientQuota).not.toHaveBeenCalled();
    await expect(service.verifyPatientNin(patientRequest, '12345678901', '1991-03-04'))
      .resolves.toMatchObject({ state: 'verified' });
    expect(provider.verifyNin).toHaveBeenCalledWith('12345678901', expect.anything(), 'exact',
      { timeoutMs: expect.any(Number) });
  });

  it('keeps today\'s answer for a profile with a date of birth whose record does not match (state not_verified)', async () => {
    const { service, provider } = setup(true);
    (provider.verifyNin as jest.Mock).mockResolvedValue({ provider: 'qoreid', state: 'not_verified',
      providerReference: '99', respondedAt: new Date().toISOString() });
    await expect(service.verifyPatientNin(patientRequest, '12345678901')).resolves.toMatchObject({ state: 'not_verified' });
  });

  it('binds an unbound active legacy patient only after exact QoreID verification', async () => {
    const { service, provider, query, setNinEligibility } = setup(true);
    setNinEligibility('legacy_unbound');
    await expect(service.verifyPatientNin(patientRequest, '12345678901')).resolves.toMatchObject({ state: 'verified' });
    expect(provider.verifyNin).toHaveBeenCalledTimes(1);
    expect(query.mock.calls.some(([sql]) => sql.includes('bind_my_verified_nin'))).toBe(true);
  });

  it('rejects a verified provider result with a different returned NIN before binding', async () => {
    const { service, provider, query, setNinEligibility } = setup(true);
    setNinEligibility('legacy_unbound');
    (provider.verifyNin as jest.Mock).mockResolvedValueOnce({ provider: 'qoreid', state: 'verified',
      providerReference: '99', ninBinding: { nin: '98765432109', firstName: 'Samplefirst',
        lastName: 'Samplelast', dateOfBirth: '1991-03-04' }, respondedAt: new Date().toISOString() });
    await expect(service.verifyPatientNin(patientRequest, '12345678901'))
      .rejects.toMatchObject({ code: 'QOREID_PROVIDER_RESPONSE_INVALID' });
    expect(query.mock.calls.some(([sql]) => sql.includes('bind_my_verified_nin'))).toBe(false);
  });

  it('does not call QoreID for a NIN conflict or an ineligible patient', async () => {
    const { service, provider, integrations, query, setNinEligibility } = setup(true);
    setNinEligibility('denied');
    await expect(service.verifyPatientNin(patientRequest, '12345678901'))
      .rejects.toMatchObject({ code: 'PATIENT_NIN_BINDING_CONFLICT', status: 409 });
    expect(provider.verifyNin).not.toHaveBeenCalled();
    expect(integrations.consumePatientQuota).not.toHaveBeenCalled();
    expect(query.mock.calls.some(([sql]) => sql.includes('record_my_nin_verification_evidence'))).toBe(false);
  });

  it('leaves legacy identity unbound when QoreID returns no verified match', async () => {
    const { service, provider, query, setNinEligibility } = setup(true);
    setNinEligibility('legacy_unbound');
    (provider.verifyNin as jest.Mock).mockResolvedValueOnce({ provider: 'qoreid', state: 'not_verified',
      providerReference: '100', respondedAt: new Date().toISOString() });
    await expect(service.verifyPatientNin(patientRequest, '12345678901')).resolves.toMatchObject({ state: 'not_verified' });
    expect(query.mock.calls.some(([sql]) => sql.includes('bind_my_verified_nin'))).toBe(false);
    expect(query.mock.calls.some(([sql]) => sql.includes('record_my_nin_verification_evidence'))).toBe(true);
  });

  it('keeps an existing identity unchanged when the binding key or quota gate is unavailable', async () => {
    const { service, provider, integrations, ninProtector, query } = setup(true);
    (ninProtector.lookup as jest.Mock).mockImplementationOnce(() => {
      throw new DomainProblem(503, 'NIN_PROTECTION_UNAVAILABLE', 'NIN protection is unavailable');
    });
    await expect(service.verifyPatientNin(patientRequest, '12345678901'))
      .rejects.toMatchObject({ code: 'NIN_PROTECTION_UNAVAILABLE', status: 503 });
    (integrations.consumePatientQuota as jest.Mock).mockRejectedValueOnce(
      new DomainProblem(503, 'VERIFICATION_QUOTA_UNAVAILABLE', 'Quota gate unavailable'));
    await expect(service.verifyPatientNin(patientRequest, '12345678901'))
      .rejects.toMatchObject({ code: 'VERIFICATION_QUOTA_UNAVAILABLE', status: 503 });
    expect(provider.verifyNin).not.toHaveBeenCalled();
    expect(query.mock.calls.some(([sql]) => sql.includes('record_my_nin_verification_evidence'))).toBe(false);
  });

  it('returns 429 without provider call or verification evidence when patient quota is exhausted', async () => {
    const { service, provider, integrations, query } = setup(true);
    (integrations.consumePatientQuota as jest.Mock).mockRejectedValue(
      new DomainProblem(429, 'VERIFICATION_QUOTA_EXCEEDED', 'Verification limit reached'));
    await expect(service.verifyPatientNin(patientRequest, '12345678901'))
      .rejects.toMatchObject({ status: 429, code: 'VERIFICATION_QUOTA_EXCEEDED' });
    expect(provider.verifyNin).not.toHaveBeenCalled();
    expect(query.mock.calls.some(([sql]) => sql.includes('record_my_nin_verification_evidence'))).toBe(false);
  });

  it('uses the reusable CAC path and lets the membership-bound command select the existing organization', async () => {
    const { service, provider, database, integrations } = setup(true);
    const organizationQuery = jest.fn(async (sql: string, _values?: unknown[]) => sql.includes('current_organization_cac_binding_matches')
      ? { rows: [{ matched: true }] }
      : { rows: [{ evidenceId: 'a0000000-0000-4000-8000-000000000005',
        recordedAt: new Date('2026-01-01T00:00:00.000Z') }] });
    (database.withTransaction as jest.Mock).mockImplementation(async (
      _context: unknown,
      operation: (value: PoolClient) => Promise<unknown>,
    ) => operation({ query: organizationQuery } as unknown as PoolClient));
    (provider.verifyCac as jest.Mock).mockResolvedValue({
      provider: 'qoreid', state: 'verified', providerReference: '71',
      verifiedRegistrationNumber: 'RC1234', respondedAt: new Date().toISOString(),
      cacBinding: { registrationNumber: 'RC1234', providerRegistrationNumber: '1234', companyName: 'Existing organization',
        entityType: 'Private Limited', registrationDate: '2001-01-01',
        address: '123 Registry Street, Lagos', registryStatus: 'Active' },
    });
    const facilityId = 'a0000000-0000-4000-8000-000000000006';
    const organizationRequest = {
      correlationId: 'qoreid-cac-service-test-01', facilityId,
      actor: {
        kind: 'staff', id: 'staff-id', subject: 'staff:subject', accountId: 'a0000000-0000-4000-8000-000000000007',
        roles: ['admin'], permissions: ['organization.manage'], facilityIds: [facilityId], facilities: [],
        facility: {
          id: facilityId, membershipId: 'a0000000-0000-4000-8000-000000000008',
          organizationId: 'a0000000-0000-4000-8000-000000000009', name: 'Existing organization',
          roles: ['admin'], permissions: ['organization.manage'], isPrimary: true,
        }, authenticationMethod: 'oidc',
      },
      header: () => undefined,
    } as unknown as HidRequest;

    await expect(service.verifyOrganizationCac(organizationRequest, 'hospital', 'RC1234')).resolves.toEqual({
      entityType: 'organization', verificationType: 'cac', provider: 'qoreid', state: 'verified',
      providerReference: '71', providerVerification: 'verified', recordedAt: '2026-01-01T00:00:00.000Z',
    });
    expect(provider.verifyCac).toHaveBeenCalledWith('RC1234');
    expect(integrations.consumeQuota).toHaveBeenCalledWith(expect.objectContaining({
      actor: expect.objectContaining({ accountId: 'a0000000-0000-4000-8000-000000000007' }),
    }), 'existing_cac', 'a0000000-0000-4000-8000-000000000009');
    expect(organizationQuery.mock.calls[0]?.[0]).toContain('current_organization_cac_binding_matches');
    expect(organizationQuery.mock.calls[0]?.[1]).toEqual([
      'hospital', 'RC1234', 'Existing organization', 'Private Limited',
      '2001-01-01', '123 Registry Street, Lagos', 'active',
    ]);
    expect(organizationQuery.mock.calls[1]?.[0]).toContain('record_organization_cac_verification_evidence');
    expect(organizationQuery.mock.calls[1]?.[1]).toEqual(['hospital', 'verified', '71', null]);
    expect(JSON.stringify(organizationQuery.mock.calls)).not.toContain('a0000000-0000-4000-8000-000000000009');

  });

  it('records an incomplete existing-organization CAC check without changing its legal binding', async () => {
    const { service, provider, database } = setup(true);
    const organizationQuery = jest.fn().mockResolvedValue({ rows: [{
      evidenceId: 'a0000000-0000-4000-8000-000000000005',
      recordedAt: new Date('2026-01-01T00:00:00.000Z'),
    }] });
    (database.withTransaction as jest.Mock).mockImplementation(async (
      _context: unknown, operation: (value: PoolClient) => Promise<unknown>,
    ) => operation({ query: organizationQuery } as unknown as PoolClient));
    (provider.verifyCac as jest.Mock).mockResolvedValue({ provider: 'qoreid', state: 'verified',
      providerReference: '8643', verifiedRegistrationNumber: 'RC1234',
      respondedAt: new Date().toISOString(),
      cacIncompleteProfile: { submittedRegistrationNumber: 'RC1234',
        metadataCompanyType: 'limited_company', address: 'Synthetic Registry Office' } });
    const request = {
      correlationId: 'qoreid-cac-incomplete-test',
      facilityId: 'a0000000-0000-4000-8000-000000000006',
      actor: { kind: 'staff', accountId: 'a0000000-0000-4000-8000-000000000007',
        subject: 'staff:subject', roles: ['admin'], permissions: ['organization.manage'],
        facility: { id: 'a0000000-0000-4000-8000-000000000006',
          organizationId: 'a0000000-0000-4000-8000-000000000009' } },
      header: () => undefined,
    } as unknown as HidRequest;
    await expect(service.verifyOrganizationCac(request, 'hospital', 'RC1234')).resolves.toEqual({
      entityType: 'organization', verificationType: 'cac', provider: 'qoreid',
      state: 'incomplete', providerVerification: 'verified', providerReference: '8643',
      recordedAt: '2026-01-01T00:00:00.000Z',
    });
    expect(organizationQuery).toHaveBeenCalledTimes(1);
    expect(organizationQuery.mock.calls[0]?.[0]).toContain('record_organization_cac_verification_evidence');
    expect(organizationQuery.mock.calls[0]?.[1]).toEqual(['hospital', 'incomplete', '8643', 'incomplete']);
    expect(JSON.stringify(organizationQuery.mock.calls)).not.toContain('Synthetic Registry Office');
  });
});

describe('a patient\'s own NIN check on its side (QA item B1, 0219)', () => {
  afterEach(() => jest.restoreAllMocks());
  const DECLARE = "select set_config('hid.nin_lookup_side', $1, true)";

  it('keys a sealed QA login\'s check on the QA side: lookup, eligibility, quota, the guard and the bind, declared there', async () => {
    const { service, provider, integrations, query, ninCheck, ninProtector, setPatientSide } = setup(true);
    setPatientSide({ qa: true, demo: false });
    await expect(service.verifyPatientNin(patientRequest, '12345678901')).resolves.toMatchObject({ state: 'verified' });
    expect(ninProtector.lookup).toHaveBeenCalledWith('12345678901', 'sealed_qa');
    expect(integrations.consumePatientQuota).toHaveBeenCalledWith(patientRequest.correlationId, 'patient:subject',
      patientRequest.actor!.sessionId, 'sealed_qa');
    expect(ninCheck.check).toHaveBeenCalledWith(expect.objectContaining({ side: 'sealed_qa', path: 'profile' }));
    expect(ninProtector.protectPatientSelf).toHaveBeenCalledWith('12345678901', expect.any(String), 'sealed_qa');
    expect(provider.verifyNin).toHaveBeenCalledTimes(1);
    // The bind's own transaction declares the QA side before it binds.
    const sqls = query.mock.calls.map(([sql]) => sql);
    const declared = query.mock.calls.findIndex(([sql, values]) => sql === DECLARE && values?.[0] === 'sealed_qa');
    expect(declared).toBeGreaterThanOrEqual(0);
    expect(declared).toBeLessThan(sqls.findIndex((sql) => sql.includes('bind_my_verified_nin')));
  });

  it('declares the real side for a real (or demo) patient, at the quota and the bind', async () => {
    for (const side of [{ qa: false, demo: false }, { qa: false, demo: true }]) {
      const { service, integrations, query, ninProtector, setPatientSide } = setup(true);
      setPatientSide(side);
      await service.verifyPatientNin(patientRequest, '12345678901');
      expect(ninProtector.lookup).toHaveBeenCalledWith('12345678901', 'real');
      expect(integrations.consumePatientQuota).toHaveBeenCalledWith(patientRequest.correlationId, 'patient:subject',
        patientRequest.actor!.sessionId, 'real');
      expect(query.mock.calls.some(([sql, values]) => sql === DECLARE && values?.[0] === 'real')).toBe(true);
      jest.restoreAllMocks();
    }
  });

  it.each([
    ['cannot be read', new Error('connection reset')],
    ['gives no answer', { qa: null, demo: false }],
  ])('answers 503 PATIENT_NIN_BINDING_UNAVAILABLE when the side %s, before any lookup or charge', async (_label, side) => {
    const { service, provider, integrations, query, ninProtector, setPatientSide } = setup(true);
    setPatientSide(side as never);
    await expect(service.verifyPatientNin(patientRequest, '12345678901')).rejects.toMatchObject({ status: 503,
      code: 'PATIENT_NIN_BINDING_UNAVAILABLE' });
    expect(ninProtector.lookup).not.toHaveBeenCalled();
    expect(integrations.consumePatientQuota).not.toHaveBeenCalled();
    expect(provider.verifyNin).not.toHaveBeenCalled();
    expect(query.mock.calls.some(([sql]) => sql.includes('record_my_nin_verification_evidence'))).toBe(false);
  });

  it('answers a quota the database refuses as a side mismatch 503 (a QA patient whose login is not sealed: not charged, nothing bound)', async () => {
    const { service, provider, integrations, query, setPatientSide } = setup(true);
    setPatientSide({ qa: true, demo: false });
    (integrations.consumePatientQuota as jest.Mock).mockRejectedValue(
      new DomainProblem(503, 'PATIENT_NIN_BINDING_UNAVAILABLE', 'Patient NIN binding is temporarily unavailable'));
    await expect(service.verifyPatientNin(patientRequest, '12345678901')).rejects.toMatchObject({ status: 503,
      code: 'PATIENT_NIN_BINDING_UNAVAILABLE' });
    expect(provider.verifyNin).not.toHaveBeenCalled();
    expect(query.mock.calls.some(([sql]) => sql.includes('bind_my_verified_nin')
      || sql.includes('record_my_nin_verification_evidence'))).toBe(false);
  });

  it('answers a bind the database refuses as a side mismatch 503 with a log, not 409', async () => {
    const error = jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
    const { service, setPatientSide, setBindError } = setup(true);
    setPatientSide({ qa: true, demo: false });
    setBindError(Object.assign(new Error('NIN_LOOKUP_SIDE_MISMATCH'), { code: '42501' }));
    await expect(service.verifyPatientNin(patientRequest, '12345678901')).rejects.toMatchObject({ status: 503,
      code: 'PATIENT_NIN_BINDING_UNAVAILABLE' });
    expect(error).toHaveBeenCalledWith(expect.objectContaining({ event: 'nin-side-mismatch', where: 'patient-nin-bind' }));
    expect(JSON.stringify(error.mock.calls)).not.toContain('12345678901');
  });

  it('refuses a bind whose protected lookup is not the checked one (a side slip): 503, nothing bound', async () => {
    const { service, query, ninProtector, setPatientSide } = setup(true);
    setPatientSide({ qa: true, demo: false });
    (ninProtector.protectPatientSelf as jest.Mock).mockReturnValue({ lookupHmac: 'c'.repeat(64),
      ciphertext: Buffer.alloc(32, 1), keyVersion: 'test-v1', last4: '8901' });
    await expect(service.verifyPatientNin(patientRequest, '12345678901')).rejects.toMatchObject({ status: 503,
      code: 'NIN_PROTECTION_UNAVAILABLE' });
    expect(query.mock.calls.some(([sql]) => sql.includes('bind_my_verified_nin'))).toBe(false);
  });
});

import { DomainProblem } from '../common/problem';
import { resetEnvironmentForTests } from '../config/environment';
import type { IntegrationRuntimeService } from '../integrations/integration-runtime.service';
import { QoreIdPublicPatientIdentityProvider } from './patient-enrollment.provider';
import type { QoreIdVerificationAdapter } from './qoreid-verification.adapter';
import type { NinCheckOnce } from './nin-check-once';
import { passThroughNinCheck } from '../testing/nin-check-store.fake';
import { markQoreIdDelivery } from './qoreid-delivery';

const originalEnvironment = { ...process.env };
const nin = '12345678901';
const binding = { nin, firstName: 'Amina', lastName: 'Okafor', dateOfBirth: '1990-01-02',
  gender: 'female' as const, phoneNumber: '08012345678', address: 'Lagos', photo: 'ZmFrZQ==' };

describe('QoreID public patient identity provider', () => {
  beforeEach(() => {
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
      CORS_ORIGINS: 'https://www.healthidentitydirectory.com', AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
      AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456', QOREID_ENABLED: 'false',
      QOREID_NIN_ONLY_ENROLLMENT_ENABLED: 'false',
    });
    resetEnvironmentForTests();
  });

  afterEach(() => {
    for (const key of Object.keys(process.env)) if (!(key in originalEnvironment)) delete process.env[key];
    Object.assign(process.env, originalEnvironment);
    resetEnvironmentForTests();
  });

  function provider(result: object) {
    const adapter = { verifyNinEnrollment: jest.fn().mockResolvedValue(result) };
    const integrations = { assertAvailable: jest.fn().mockResolvedValue(undefined) };
    const ninCheck = passThroughNinCheck();
    return { adapter, integrations, ninCheck, service: new QoreIdPublicPatientIdentityProvider(
      adapter as unknown as QoreIdVerificationAdapter,
      integrations as unknown as IntegrationRuntimeService, ninCheck as unknown as NinCheckOnce) };
  }

  it('does not contact the integration when QoreID is disabled', async () => {
    const f = provider({ state: 'verified', providerReference: 'transaction-1', ninEnrollmentBinding: binding });
    await expect(f.service.verifyNin(nin)).rejects.toMatchObject({ code: 'QOREID_DISABLED' });
    expect(f.integrations.assertAvailable).not.toHaveBeenCalled();
    expect(f.adapter.verifyNinEnrollment).not.toHaveBeenCalled();
  });

  it('blocks NIN-only enrollment before runtime lookup when its separate gate is disabled', async () => {
    process.env.QOREID_ENABLED = 'true';
    process.env.QOREID_CLIENT_ID = 'test-client';
    process.env.QOREID_CLIENT_SECRET = 'test-secret';
    resetEnvironmentForTests();
    const f = provider({ state: 'verified', providerReference: '1', ninEnrollmentBinding: binding });
    await expect(f.service.verifyNin(nin)).rejects.toMatchObject({ code: 'QOREID_NIN_ONLY_DISABLED' });
    expect(f.integrations.assertAvailable).not.toHaveBeenCalled();
    expect(f.adapter.verifyNinEnrollment).not.toHaveBeenCalled();
  });

  it('requires enabled runtime authority and an exact verified NIN binding', async () => {
    process.env.QOREID_ENABLED = 'true';
    process.env.QOREID_NIN_ONLY_ENROLLMENT_ENABLED = 'true';
    process.env.QOREID_CLIENT_ID = 'test-client';
    process.env.QOREID_CLIENT_SECRET = 'test-secret';
    resetEnvironmentForTests();
    const f = provider({ state: 'verified', providerReference: 'transaction-1', ninEnrollmentBinding: binding });
    await expect(f.service.verifyNin(nin)).resolves.toEqual({ ...binding, providerReference: 'transaction-1' });
    expect(f.integrations.assertAvailable).toHaveBeenCalledWith('qoreid', 'patient_nin');
    expect(f.adapter.verifyNinEnrollment).toHaveBeenCalledWith(nin, { timeoutMs: expect.any(Number) });
    f.adapter.verifyNinEnrollment.mockResolvedValue({ state: 'verified', providerReference: 'transaction-2',
      ninEnrollmentBinding: { ...binding, nin: '99999999999' } });
    await expect(f.service.verifyNin(nin)).rejects.toMatchObject({ code: 'QOREID_PROVIDER_RESPONSE_INVALID' });
  });

  it('rejects an incomplete or denied provider result', async () => {
    process.env.QOREID_ENABLED = 'true';
    process.env.QOREID_NIN_ONLY_ENROLLMENT_ENABLED = 'true';
    process.env.QOREID_CLIENT_ID = 'test-client';
    process.env.QOREID_CLIENT_SECRET = 'test-secret';
    resetEnvironmentForTests();
    const f = provider({ state: 'not_verified' });
    await expect(f.service.verifyNin(nin)).rejects.toMatchObject({ status: 422, code: 'NIN_NOT_VERIFIED',
      message: 'This NIN could not be verified. Check the number and try again.' });
    f.adapter.verifyNinEnrollment.mockResolvedValue({ state: 'verified', ninEnrollmentBinding: binding });
    await expect(f.service.verifyNin(nin)).rejects.toMatchObject({ code: 'QOREID_PROVIDER_RESPONSE_INVALID' });
  });

  it('answers QoreID\'s 404 "not found" as the NIN not verified (Q117), and its other refusals as before', async () => {
    process.env.QOREID_ENABLED = 'true';
    process.env.QOREID_NIN_ONLY_ENROLLMENT_ENABLED = 'true';
    process.env.QOREID_CLIENT_ID = 'test-client';
    process.env.QOREID_CLIENT_SECRET = 'test-secret';
    resetEnvironmentForTests();
    const refused = (status: number) => markQoreIdDelivery(new DomainProblem(502, 'QOREID_PROVIDER_REJECTED',
      'External verification could not be completed'), { delivery: status === 404 ? 'answered' : 'sent', status });
    const f = provider({});
    f.adapter.verifyNinEnrollment.mockRejectedValueOnce(refused(404));
    await expect(f.service.verifyNin(nin)).rejects.toMatchObject({ status: 422, code: 'NIN_NOT_VERIFIED',
      message: 'This NIN could not be verified. Check the number and try again.' });
    f.adapter.verifyNinEnrollment.mockRejectedValueOnce(refused(404));
    await expect(f.service.verifyNinRecord(nin, { side: 'real' })).resolves.toEqual({ source: 'qoreid', outcome: 'no_record' });
    // An account-level refusal (403) is not about the NIN: unchanged.
    f.adapter.verifyNinEnrollment.mockRejectedValueOnce(refused(403));
    await expect(f.service.verifyNin(nin)).rejects.toMatchObject({ status: 502, code: 'QOREID_PROVIDER_REJECTED' });
  });

  it('QA item B1: a sign-up keys its NIN on the real side; a record check keys the side it is given', async () => {
    process.env.QOREID_ENABLED = 'true';
    process.env.QOREID_NIN_ONLY_ENROLLMENT_ENABLED = 'true';
    process.env.QOREID_CLIENT_ID = 'test-client';
    process.env.QOREID_CLIENT_SECRET = 'test-secret';
    resetEnvironmentForTests();
    const f = provider({ state: 'verified', providerReference: 'transaction-1', ninEnrollmentBinding: binding });
    await expect(f.service.verifyNin(nin)).resolves.toEqual({ ...binding, providerReference: 'transaction-1' });
    // 0123 D9: a sign-up makes a real patient, whatever any request says.
    expect(f.ninCheck.check).toHaveBeenLastCalledWith(expect.objectContaining({ nin, side: 'real' }));
    f.adapter.verifyNinEnrollment.mockRejectedValueOnce(markQoreIdDelivery(new DomainProblem(502,
      'QOREID_PROVIDER_REJECTED', 'External verification could not be completed'), { delivery: 'answered', status: 404 }));
    await expect(f.service.verifyNinRecord(nin, { side: 'sealed_qa' }))
      .resolves.toEqual({ source: 'qoreid', outcome: 'no_record' });
    expect(f.ninCheck.check).toHaveBeenLastCalledWith(expect.objectContaining({ nin, side: 'sealed_qa' }));
  });

  it('blocks new verification while QoreID is paused before invoking the adapter', async () => {
    process.env.QOREID_ENABLED = 'true';
    process.env.QOREID_NIN_ONLY_ENROLLMENT_ENABLED = 'true';
    process.env.QOREID_CLIENT_ID = 'test-client';
    process.env.QOREID_CLIENT_SECRET = 'test-secret';
    resetEnvironmentForTests();
    const f = provider({ state: 'verified', providerReference: '1', ninEnrollmentBinding: binding });
    f.integrations.assertAvailable.mockRejectedValue(new DomainProblem(503, 'INTEGRATION_PAUSED',
      'External verification is temporarily unavailable'));
    await expect(f.service.verifyNin(nin)).rejects.toMatchObject({ code: 'INTEGRATION_PAUSED' });
    expect(f.adapter.verifyNinEnrollment).not.toHaveBeenCalled();
  });
});

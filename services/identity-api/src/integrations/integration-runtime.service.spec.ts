import { Logger } from '@nestjs/common';
import { DomainProblem } from '../common/problem';
import type { DatabaseService } from '../database/database.service';
import { IntegrationRuntimeService } from './integration-runtime.service';

function setup(states: Record<string, { enabled: boolean; configuration?: Record<string, string> }>,
  route = { active_provider: 'termii', fallback_provider: 'brevo' as string | null }) {
  const query = jest.fn(async (sql: string, values: unknown[]) => {
    if (sql.includes('integration_runtime_route')) return { rows: [route] };
    if (sql.includes('integration_runtime_provider')) {
      const state = states[String(values[0])];
      return { rows: state ? [{ enabled: state.enabled, configuration: state.configuration ?? {} }] : [] };
    }
    return { rows: [] };
  });
  return { service: new IntegrationRuntimeService({ query } as unknown as DatabaseService), query };
}

describe('provider runtime decisions', () => {
  it('blocks QoreID before any outbound verification when paused', async () => {
    const { service } = setup({ qoreid: { enabled: false } });
    await expect(service.assertAvailable('qoreid', 'patient_nin'))
      .rejects.toMatchObject({ code: 'INTEGRATION_PAUSED', status: 503 });
    await expect(service.assertAvailable('qoreid', 'provider_cac'))
      .rejects.toMatchObject({ code: 'INTEGRATION_PAUSED', status: 503 });
  });

  it('uses only the configured fallback when Termii is paused', async () => {
    const { service } = setup({ termii: { enabled: false },
      brevo: { enabled: true, configuration: { smsSender: 'HID' } } });
    await expect(service.deliveryPlan('sms')).resolves.toEqual({ capability: 'sms',
      primary: 'brevo', fallback: null, configuration: { brevo: { smsSender: 'HID' } } });
  });

  it('fails closed if both primary and fallback are paused', async () => {
    const { service } = setup({ termii: { enabled: false }, brevo: { enabled: false } });
    await expect(service.deliveryPlan('sms')).rejects.toMatchObject({ code: 'INTEGRATION_UNAVAILABLE', status: 503 });
  });

  it('sends the exact configured primary and fallback plan', async () => {
    const { service } = setup({ termii: { enabled: true, configuration: { channel: 'generic' } },
      brevo: { enabled: true, configuration: { smsSender: 'HID' } } });
    await expect(service.deliveryPlan('sms')).resolves.toEqual({ capability: 'sms',
      primary: 'termii', fallback: 'brevo', configuration: {
        termii: { channel: 'generic' }, brevo: { smsSender: 'HID' },
      } });
  });

  it('does not expose database errors', async () => {
    const query = jest.fn().mockRejectedValue(new Error('sensitive database location'));
    const service = new IntegrationRuntimeService({ query } as unknown as DatabaseService);
    await expect(service.deliveryPlan('sms')).rejects.toEqual(
      new DomainProblem(503, 'INTEGRATION_UNAVAILABLE', 'Delivery provider is temporarily unavailable'));
  });

  it('binds a patient session and sends only canonical scope identifiers to the quota command', async () => {
    const query = jest.fn().mockResolvedValue({ rows: [] });
    const database = { withSystemTransaction: jest.fn(async (_correlation, work) => work({ query })) };
    const service = new IntegrationRuntimeService(database as unknown as DatabaseService);
    await service.consumePatientQuota('quota-test-correlation', 'patient:one',
      'a0000000-0000-4000-8000-000000000003', 'real');
    expect(query.mock.calls[0]?.[1]).toEqual(['patient:one']);
    // QA item B1 (0219): the side is declared in the quota's own transaction, before the charge.
    expect(query.mock.calls[1]).toEqual(["select set_config('hid.nin_lookup_side', $1, true)", ['real']]);
    expect(query.mock.calls[2]?.[1]).toEqual(['patient_nin', null,
      'a0000000-0000-4000-8000-000000000003', null, null]);
  });

  it('declares the QA side for a QA patient, and answers a side the account refuses 503 with a log, not 403', async () => {
    const error = jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
    const mismatch = Object.assign(new Error('QOREID_QUOTA_SIDE_MISMATCH'), { code: '42501' });
    const query = jest.fn(async (sql: string) => {
      if (sql.includes('consume_qoreid_quota')) throw mismatch;
      return { rows: [] };
    });
    const database = { withSystemTransaction: jest.fn(async (_correlation, work) => work({ query })) };
    const service = new IntegrationRuntimeService(database as unknown as DatabaseService);
    await expect(service.consumePatientQuota('quota-test-qa', 'patient:qa',
      'a0000000-0000-4000-8000-000000000005', 'sealed_qa')).rejects.toEqual(
      new DomainProblem(503, 'PATIENT_NIN_BINDING_UNAVAILABLE', 'Patient NIN binding is temporarily unavailable'));
    expect(query.mock.calls[1]).toEqual(["select set_config('hid.nin_lookup_side', $1, true)", ['sealed_qa']]);
    expect(error).toHaveBeenCalledWith({ event: 'nin-side-mismatch', where: 'patient-quota',
      correlationId: 'quota-test-qa' });
    // Any other refusal of the quota is 403 as before.
    const denied = Object.assign(new Error('QOREID_QUOTA_PERMISSION_DENIED'), { code: '42501' });
    const deniedQuery = jest.fn(async (sql: string) => {
      if (sql.includes('consume_qoreid_quota')) throw denied;
      return { rows: [] };
    });
    await expect(new IntegrationRuntimeService({ withSystemTransaction: jest.fn(async (_c, work) =>
      work({ query: deniedQuery })) } as unknown as DatabaseService).consumePatientQuota('quota-test-qa', 'patient:qa',
      'a0000000-0000-4000-8000-000000000005', 'real')).rejects.toEqual(
      new DomainProblem(403, 'PERMISSION_DENIED', 'Verification is not permitted'));
  });

  it('charges an accountless CAC lookup only by application, keyed network digest and the platform daily cap', async () => {
    const query = jest.fn().mockResolvedValue({ rows: [{ admitted: true }] });
    const database = { withSystemTransaction: jest.fn(async (_correlation, work) => work({ query })) };
    const service = new IntegrationRuntimeService(database as unknown as DatabaseService);
    await service.consumeSelfServiceCacQuota('self-service-correlation',
      'a0000000-0000-4000-8000-000000000004', 'a'.repeat(64), 200);
    expect(database.withSystemTransaction).toHaveBeenCalledWith('self-service-correlation', expect.any(Function));
    expect(query).toHaveBeenCalledTimes(1);
    expect(query.mock.calls[0]?.[0]).toContain('platform.consume_self_service_cac_quota($1,$2,$3)');
    expect(query.mock.calls[0]?.[0]).not.toContain('consume_qoreid_quota');
    expect(query.mock.calls[0]?.[1]).toEqual(['a0000000-0000-4000-8000-000000000004', 'a'.repeat(64), 200]);
  });

  it('refuses a denied accountless CAC lookup with the generic quota problem', async () => {
    const outcomes: Array<[unknown, number, string]> = [
      // A denial of any limit, the platform day included, returns false.
      [{ rows: [{ admitted: false }] }, 429, 'VERIFICATION_QUOTA_EXCEEDED'],
      [{ rows: [] }, 503, 'VERIFICATION_QUOTA_UNAVAILABLE'],
      [{ code: '42501', message: 'private SQL diagnostics' }, 403, 'PERMISSION_DENIED'],
      // An out-of-range cap is refused by the command (22023).
      [{ code: '22023', message: 'private SQL diagnostics' }, 503, 'VERIFICATION_QUOTA_UNAVAILABLE'],
      [new Error('private connection detail'), 503, 'VERIFICATION_QUOTA_UNAVAILABLE'],
    ];
    for (const [outcome, status, code] of outcomes) {
      const query = 'rows' in (outcome as object)
        ? jest.fn().mockResolvedValue(outcome) : jest.fn().mockRejectedValue(outcome);
      const database = { withSystemTransaction: jest.fn(async (_correlation, work) => work({ query })) };
      const service = new IntegrationRuntimeService(database as unknown as DatabaseService);
      const failure = await service.consumeSelfServiceCacQuota('self-service-correlation',
        'a0000000-0000-4000-8000-000000000004', 'a'.repeat(64), 200).catch((error) => error);
      expect(failure).toMatchObject({ status, code });
      expect(JSON.stringify(failure)).not.toMatch(/private|network|application_day|platform_day|exhausted/i);
    }
  });

  it('maps a database quota denial to 429 without leaking database diagnostics', async () => {
    const query = jest.fn().mockRejectedValue({ code: 'P4290', message: 'private SQL diagnostics' });
    const database = { withTransaction: jest.fn(async (_context, work) => work({ query })) };
    const service = new IntegrationRuntimeService(database as unknown as DatabaseService);
    const failure = await service.consumeQuota({} as never, 'application_cac',
      'a0000000-0000-4000-8000-000000000001').catch((error) => error);
    expect(failure).toMatchObject({ status: 429, code: 'VERIFICATION_QUOTA_EXCEEDED' });
    expect(failure.message).not.toContain('private SQL diagnostics');
  });

  it('fails closed when the quota database is unavailable', async () => {
    const database = { withTransaction: jest.fn().mockRejectedValue(new Error('private connection detail')) };
    const service = new IntegrationRuntimeService(database as unknown as DatabaseService);
    await expect(service.consumeQuota({} as never, 'existing_cac',
      'a0000000-0000-4000-8000-000000000001'))
      .rejects.toMatchObject({ status: 503, code: 'VERIFICATION_QUOTA_UNAVAILABLE' });
  });
});

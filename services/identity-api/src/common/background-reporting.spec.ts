import { Logger } from '@nestjs/common';
import * as telemetry from '@hid/server-telemetry';
import { fakeDatabase, usePatientSafetyTestEnvironment } from '../../test/patient-safety.fixtures';
import type { DatabaseService } from '../database/database.service';
import { IntegrationRuntimeService, VERIFICATION_QUOTA_PRUNE_MONITOR } from '../integrations/integration-runtime.service';
import { OUTREACH_RETENTION_MONITOR, OutreachRetentionSweeper } from '../outreach-organisers/outreach-retention.sweeper';
import type { EmergencyContactNotificationDispatcher } from '../patient-safety/emergency-contact-notification.dispatcher';
import type { PatientAccountDeletionService } from '../patient-safety/patient-account-deletion.service';
import {
  PATIENT_LIFECYCLE_MONITOR, PatientLifecycleSweeper, patientLifecycleMonitorMinutes,
} from '../patient-safety/patient-lifecycle.sweeper';
import { ninCheckFailed } from '../identity/nin-check-once';
import { markQoreIdDelivery } from '../identity/qoreid-delivery';
import { AfterResponseTasks } from './after-response-tasks';
import { DomainProblem } from './problem';

// Fictional data only. Background failures reach error reporting as a fixed code with a SQLSTATE and a
// UUID-shaped correlation id at most: never the error, its message or anything it names.
const CORRELATION = '0b4f2f6e-3d0a-4a43-9c1e-6a1f0c1f9a10';
const databaseError = (code: string) =>
  Object.assign(new Error('Key (email)=(ada@example.test) already exists'), { code, severity: 'ERROR' });

let report: jest.SpyInstance;
let begin: jest.SpyInstance;
let finish: jest.Mock;

beforeEach(() => {
  finish = jest.fn();
  report = jest.spyOn(telemetry, 'reportAbnormality').mockImplementation(() => undefined);
  begin = jest.spyOn(telemetry, 'beginMonitoredRun').mockImplementation(() => ({ finish }));
});
afterEach(() => {
  report.mockRestore();
  begin.mockRestore();
});

describe('AfterResponseTasks', () => {
  it('reports a failed task under its owner\'s code with the SQLSTATE and correlation id only', async () => {
    const logger = { warn: jest.fn() } as unknown as Logger;
    const tasks = new AfterResponseTasks(logger, 'Recovery code delivery or its bookkeeping failed', 'OTP_SEND_FAILED');
    tasks.run(CORRELATION, async () => { throw databaseError('23505'); });
    tasks.run(CORRELATION, async () => undefined);
    await tasks.settle();
    expect(report.mock.calls).toEqual([['OTP_SEND_FAILED', { sqlstate: '23505', correlationId: CORRELATION }]]);
    expect(JSON.stringify(report.mock.calls)).not.toContain('ada@');
  });

  it('reports a task that throws before it starts', async () => {
    const tasks = new AfterResponseTasks({ warn: jest.fn() } as unknown as Logger, 'x', 'EMAIL_SEND_FAILED');
    tasks.run(CORRELATION, () => { throw new Error('Ada'); });
    await tasks.settle();
    expect(report.mock.calls).toEqual([['EMAIL_SEND_FAILED', { sqlstate: undefined, correlationId: CORRELATION }]]);
  });
});

describe('AfterResponseTasks delivery outcomes (a send that fails does not throw)', () => {
  const tasks = () => new AfterResponseTasks({ warn: jest.fn() } as unknown as Logger, 'x', 'WELCOME_EMAIL_SEND_FAILED');

  it('reports every delivery Notification did not accept, with the HTTP status only', () => {
    const owner = tasks();
    owner.reportDelivery(CORRELATION, { outcome: 'accepted' });
    owner.reportDelivery(CORRELATION, { outcome: 'definitive_failure', safeCode: 'http_422' });
    owner.reportDelivery(CORRELATION, { outcome: 'unknown', safeCode: 'http_503' });
    owner.reportDelivery(CORRELATION, { outcome: 'unknown', safeCode: 'transport_error' });
    owner.reportDelivery(CORRELATION, { outcome: 'definitive_failure', safeCode: 'workload_token_unavailable' });
    // Notification answered 200 with the provider's definitive failure: no status, still reported.
    owner.reportDelivery(CORRELATION, { outcome: 'definitive_failure' });
    expect(report.mock.calls).toEqual([
      ['WELCOME_EMAIL_SEND_FAILED', { correlationId: CORRELATION, status: 422 }],
      ['WELCOME_EMAIL_SEND_FAILED', { correlationId: CORRELATION, status: 503 }],
      ['WELCOME_EMAIL_SEND_FAILED', { correlationId: CORRELATION }],
      ['WELCOME_EMAIL_SEND_FAILED', { correlationId: CORRELATION }],
      ['WELCOME_EMAIL_SEND_FAILED', { correlationId: CORRELATION }],
    ]);
  });
});

describe('ninCheckFailed', () => {
  it('reports a check QoreID did not answer, never an answer or a refusal', () => {
    const timeout = new DomainProblem(504, 'QOREID_TIMEOUT', 'x');
    expect(ninCheckFailed('no_answer', timeout)).toBe(true);
    expect(ninCheckFailed('not_answered', new Error('socket hang up'))).toBe(true);
    expect(ninCheckFailed('not_sent', markQoreIdDelivery(new DomainProblem(502, 'QOREID_AUTHENTICATION_FAILED', 'x'),
      { delivery: 'not_sent' }))).toBe(true);
    expect(ninCheckFailed('not_sent', new Error('token endpoint unreachable'))).toBe(true);
    for (const answer of ['rejected', 'record_incomplete', 'unusable']) expect(ninCheckFailed(answer, timeout)).toBe(false);
    expect(ninCheckFailed('not_sent', new DomainProblem(400, 'NIN_INVALID', 'x'))).toBe(false);
    expect(ninCheckFailed('not_sent', new DomainProblem(503, 'QOREID_NIN_ONLY_DISABLED', 'x'))).toBe(false);
  });
});

describe('PatientLifecycleSweeper monitoring', () => {
  usePatientSafetyTestEnvironment({ EMERGENCY_CONTACT_DELIVERY_ENABLED: 'false', RECORD_ACCESS_EMAIL_ENABLED: 'false' });

  function sweeper(finalize: () => Promise<unknown>) {
    const fake = fakeDatabase();
    fake.query.mockResolvedValue({ rows: [] });
    const instance = new PatientLifecycleSweeper({ dispatch: jest.fn(), stop: jest.fn() } as unknown as EmergencyContactNotificationDispatcher,
      fake.database, undefined, { finalizeDue: jest.fn(finalize) } as unknown as PatientAccountDeletionService);
    jest.spyOn((instance as unknown as { logger: Logger }).logger, 'error').mockImplementation(() => undefined);
    return instance;
  }

  it('checks in to patient-lifecycle-sweep with a monitor of at least 5 minutes, ok when every step ran', async () => {
    await sweeper(async () => []).runOnce();
    expect(begin).toHaveBeenCalledWith(PATIENT_LIFECYCLE_MONITOR, { intervalMinutes: 5 });
    expect(finish.mock.calls).toEqual([[true]]);
    expect(report).not.toHaveBeenCalled();
    expect(patientLifecycleMonitorMinutes(60)).toBe(5);
    expect(patientLifecycleMonitorMinutes(900)).toBe(15);
  });

  it('reports a failed step by its own code and finishes the check-in with an error', async () => {
    await sweeper(async () => { throw databaseError('40P01'); }).runOnce();
    expect(report).toHaveBeenCalledTimes(1);
    const [code, tags] = report.mock.calls[0]!;
    expect(code).toBe('PATIENT_LIFECYCLE_ACCOUNT_DELETION_FINALIZE_FAILED');
    expect(tags.sqlstate).toBe('40P01');
    expect(tags.correlationId).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
    expect(finish.mock.calls).toEqual([[false]]);
  });
});

describe('OutreachRetentionSweeper monitoring', () => {
  usePatientSafetyTestEnvironment();

  it('checks in to outreach-retention-sweep: ok after a sweep, error and a report after a failure', async () => {
    const fake = fakeDatabase();
    fake.query.mockResolvedValueOnce({ rows: [{ redacted: 0 }] }).mockRejectedValueOnce(databaseError('42501'));
    const instance = new OutreachRetentionSweeper(fake.database as DatabaseService);
    jest.spyOn((instance as unknown as { logger: Logger }).logger, 'error').mockImplementation(() => undefined);
    await expect(instance.runOnce()).resolves.toBe(0);
    await expect(instance.runOnce()).resolves.toBeNull();
    expect(begin).toHaveBeenCalledWith(OUTREACH_RETENTION_MONITOR, { intervalMinutes: 60 });
    expect(finish.mock.calls).toEqual([[true], [false]]);
    expect(report.mock.calls).toEqual([['OUTREACH_RETENTION_SWEEP_FAILED',
      { sqlstate: '42501', correlationId: expect.stringMatching(/^[0-9a-f-]{36}$/) }]]);
  });
});

describe('verification quota prune monitoring', () => {
  it('checks in to verification-quota-prune: ok after a prune, error and a report after a failure', async () => {
    const query = jest.fn().mockResolvedValueOnce({ rows: [] }).mockRejectedValueOnce(databaseError('57014'));
    const database = { withSystemTransaction: jest.fn(async (_correlation: string, work: (client: unknown) => unknown) =>
      work({ query })) };
    const service = new IntegrationRuntimeService(database as unknown as DatabaseService);
    jest.spyOn((service as unknown as { logger: Logger }).logger, 'warn').mockImplementation(() => undefined);
    const prune = () => (service as unknown as { pruneExpiredQuotaRows(): Promise<void> }).pruneExpiredQuotaRows();
    await prune();
    await prune();
    expect(begin).toHaveBeenCalledWith(VERIFICATION_QUOTA_PRUNE_MONITOR, { intervalMinutes: 60, checkinMarginMinutes: 10 });
    expect(finish.mock.calls).toEqual([[true], [false]]);
    expect(report.mock.calls).toEqual([['VERIFICATION_QUOTA_PRUNE_FAILED',
      { sqlstate: '57014', correlationId: expect.stringMatching(/^[0-9a-f-]{36}$/) }]]);
  });
});

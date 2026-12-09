import { Logger } from '@nestjs/common';
import { resetErrorReportingForTests } from '@hid/server-telemetry';
import { fakeDatabase, usePatientSafetyTestEnvironment } from '../../test/patient-safety.fixtures';
import type { DatabaseService } from '../database/database.service';
import { IntegrationRuntimeService, VERIFICATION_QUOTA_PRUNE_SWEEP } from '../integrations/integration-runtime.service';
import { OUTREACH_RETENTION_SWEEP, OutreachRetentionSweeper } from '../outreach-organisers/outreach-retention.sweeper';
import type { EmergencyContactNotificationDispatcher } from '../patient-safety/emergency-contact-notification.dispatcher';
import type { PatientAccountDeletionService } from '../patient-safety/patient-account-deletion.service';
import { PATIENT_LIFECYCLE_SWEEP, PatientLifecycleSweeper } from '../patient-safety/patient-lifecycle.sweeper';
import { ninCheckFailed } from '../identity/nin-check-once';
import { markQoreIdDelivery } from '../identity/qoreid-delivery';
import { AfterResponseTasks } from './after-response-tasks';
import { DomainProblem } from './problem';

// Fictional data only. Background failures and sweep runs become one fixed JSON line on stderr, never stdout (ECS
// sends stderr to the same CloudWatch log group, whose metric filters count them): a fixed code, a sweep name and step, and a SQLSTATE at most. Never the error, its message, a
// correlation id, a status or anything the error names; nothing goes to a third party.
const CORRELATION = '0b4f2f6e-3d0a-4a43-9c1e-6a1f0c1f9a10';
const databaseError = (code: string) =>
  Object.assign(new Error('Key (email)=(ada@example.test) already exists'), { code, severity: 'ERROR' });

let write: jest.SpyInstance;
let written: string[];
let stdoutWrite: jest.SpyInstance;
let writtenToStdout: string[];
/** The operational lines (hid.*) written to stderr, parsed. */
const lines = () => written.filter((line) => line.startsWith('{"event":"hid.')).map((line) => JSON.parse(line) as unknown);

beforeEach(async () => {
  await resetErrorReportingForTests();
  written = [];
  writtenToStdout = [];
  const original = process.stderr.write.bind(process.stderr);
  write = jest.spyOn(process.stderr, 'write').mockImplementation(((chunk: unknown, ...rest: unknown[]) => {
    if (typeof chunk === 'string' && chunk.startsWith('{"event":"hid.')) {
      written.push(chunk);
      return true;
    }
    return (original as (...args: unknown[]) => boolean)(chunk, ...rest);
  }) as typeof process.stderr.write);
  const originalStdout = process.stdout.write.bind(process.stdout);
  stdoutWrite = jest.spyOn(process.stdout, 'write').mockImplementation(((chunk: unknown, ...rest: unknown[]) => {
    if (typeof chunk === 'string' && chunk.includes('"event":"hid.')) {
      writtenToStdout.push(chunk);
      return true;
    }
    return (originalStdout as (...args: unknown[]) => boolean)(chunk, ...rest);
  }) as typeof process.stdout.write);
});
afterEach(() => {
  write.mockRestore();
  stdoutWrite.mockRestore();
  expect(writtenToStdout).toEqual([]);
  expect(written.join('')).not.toMatch(/ada@|Key \(email\)|correlation|status/i);
  expect(written.join('')).not.toContain(CORRELATION);
});

describe('AfterResponseTasks', () => {
  it('logs a failed task under its owner\'s code with the SQLSTATE only', async () => {
    const logger = { warn: jest.fn() } as unknown as Logger;
    const tasks = new AfterResponseTasks(logger, 'Recovery code delivery or its bookkeeping failed', 'OTP_SEND_FAILED');
    tasks.run(CORRELATION, async () => { throw databaseError('23505'); });
    tasks.run(CORRELATION, async () => undefined);
    await tasks.settle();
    expect(written).toEqual(['{"event":"hid.abnormality","code":"OTP_SEND_FAILED","sqlstate":"23505"}\n']);
  });

  it('logs a task that throws before it starts', async () => {
    const tasks = new AfterResponseTasks({ warn: jest.fn() } as unknown as Logger, 'x', 'CONTACT_CHANGE_EMAIL_SEND_FAILED');
    tasks.run(CORRELATION, () => { throw new Error('Ada'); });
    await tasks.settle();
    expect(lines()).toEqual([{ event: 'hid.abnormality', code: 'CONTACT_CHANGE_EMAIL_SEND_FAILED' }]);
  });
});

describe('AfterResponseTasks delivery outcomes (a send that fails does not throw)', () => {
  const tasks = () => new AfterResponseTasks({ warn: jest.fn() } as unknown as Logger, 'x', 'WELCOME_EMAIL_SEND_FAILED');

  it('logs a delivery Notification did not accept by its code only, at most once a minute', () => {
    const owner = tasks();
    owner.reportDelivery({ outcome: 'accepted' });
    expect(lines()).toEqual([]);
    owner.reportDelivery({ outcome: 'definitive_failure' });
    owner.reportDelivery({ outcome: 'unknown' });
    owner.reportFailure();
    expect(lines()).toEqual([{ event: 'hid.abnormality', code: 'WELCOME_EMAIL_SEND_FAILED' }]);
  });

  it('logs each owner\'s code separately', () => {
    tasks().reportDelivery({ outcome: 'unknown' });
    new AfterResponseTasks({ warn: jest.fn() } as unknown as Logger, 'x', 'SHARING_EMAIL_SEND_FAILED').reportFailure();
    expect(lines()).toEqual([{ event: 'hid.abnormality', code: 'WELCOME_EMAIL_SEND_FAILED' },
      { event: 'hid.abnormality', code: 'SHARING_EMAIL_SEND_FAILED' }]);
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

describe('PatientLifecycleSweeper heartbeat', () => {
  usePatientSafetyTestEnvironment({ EMERGENCY_CONTACT_DELIVERY_ENABLED: 'false', RECORD_ACCESS_EMAIL_ENABLED: 'false' });

  function sweeper(finalize: () => Promise<unknown>) {
    const fake = fakeDatabase();
    fake.query.mockResolvedValue({ rows: [] });
    const instance = new PatientLifecycleSweeper({ dispatch: jest.fn(), stop: jest.fn() } as unknown as EmergencyContactNotificationDispatcher,
      fake.database, undefined, { finalizeDue: jest.fn(finalize) } as unknown as PatientAccountDeletionService);
    jest.spyOn((instance as unknown as { logger: Logger }).logger, 'error').mockImplementation(() => undefined);
    return instance;
  }

  it('writes the patient-lifecycle-sweep heartbeat when every step ran', async () => {
    expect(PATIENT_LIFECYCLE_SWEEP).toBe('patient-lifecycle-sweep');
    await sweeper(async () => []).runOnce();
    expect(written).toEqual(['{"event":"hid.sweep.completed","sweep":"patient-lifecycle-sweep"}\n']);
  });

  it('writes a failed step by its own step and code, and no heartbeat for that tick', async () => {
    await sweeper(async () => { throw databaseError('40P01'); }).runOnce();
    expect(written).toEqual(['{"event":"hid.sweep.failed","sweep":"patient-lifecycle-sweep",'
      + '"step":"account_deletion_finalize","code":"PATIENT_LIFECYCLE_ACCOUNT_DELETION_FINALIZE_FAILED",'
      + '"sqlstate":"40P01"}\n']);
  });

  it('writes no heartbeat for a tick cut short by shutdown', async () => {
    const instance = sweeper(async () => []);
    await instance.beforeApplicationShutdown();
    await instance.runOnce();
    expect(lines()).toEqual([]);
  });
});

describe('OutreachRetentionSweeper heartbeat', () => {
  usePatientSafetyTestEnvironment();

  it('writes outreach-retention-sweep completed after a sweep, failed after a failure', async () => {
    expect(OUTREACH_RETENTION_SWEEP).toBe('outreach-retention-sweep');
    const fake = fakeDatabase();
    fake.query.mockResolvedValueOnce({ rows: [{ redacted: 0 }] }).mockRejectedValueOnce(databaseError('42501'));
    const instance = new OutreachRetentionSweeper(fake.database as DatabaseService);
    jest.spyOn((instance as unknown as { logger: Logger }).logger, 'error').mockImplementation(() => undefined);
    await expect(instance.runOnce()).resolves.toBe(0);
    await expect(instance.runOnce()).resolves.toBeNull();
    expect(lines()).toEqual([
      { event: 'hid.sweep.completed', sweep: 'outreach-retention-sweep' },
      { event: 'hid.sweep.failed', sweep: 'outreach-retention-sweep', step: 'redact_registrations',
        code: 'OUTREACH_RETENTION_SWEEP_FAILED', sqlstate: '42501' },
    ]);
  });

  it('never labels an errno code (EPIPE) as a SQLSTATE', async () => {
    const fake = fakeDatabase();
    fake.query.mockRejectedValueOnce(Object.assign(new Error('write EPIPE'), { code: 'EPIPE' }));
    const instance = new OutreachRetentionSweeper(fake.database as DatabaseService);
    const error = jest.spyOn((instance as unknown as { logger: Logger }).logger, 'error').mockImplementation(() => undefined);
    await expect(instance.runOnce()).resolves.toBeNull();
    expect(lines()).toEqual([
      { event: 'hid.sweep.failed', sweep: 'outreach-retention-sweep', step: 'redact_registrations',
        code: 'OUTREACH_RETENTION_SWEEP_FAILED' },
    ]);
    expect(String(error.mock.calls[0]?.[0])).toContain('code=none');
  });
});

describe('verification quota prune heartbeat', () => {
  it('writes verification-quota-prune completed after a prune, failed after a failure', async () => {
    expect(VERIFICATION_QUOTA_PRUNE_SWEEP).toBe('verification-quota-prune');
    const query = jest.fn().mockResolvedValueOnce({ rows: [] }).mockRejectedValueOnce(databaseError('57014'));
    const database = { withSystemTransaction: jest.fn(async (_correlation: string, work: (client: unknown) => unknown) =>
      work({ query })) };
    const service = new IntegrationRuntimeService(database as unknown as DatabaseService);
    jest.spyOn((service as unknown as { logger: Logger }).logger, 'warn').mockImplementation(() => undefined);
    const prune = () => (service as unknown as { pruneExpiredQuotaRows(): Promise<void> }).pruneExpiredQuotaRows();
    await prune();
    await prune();
    expect(lines()).toEqual([
      { event: 'hid.sweep.completed', sweep: 'verification-quota-prune' },
      { event: 'hid.sweep.failed', sweep: 'verification-quota-prune', step: 'prune_verification_quotas',
        code: 'VERIFICATION_QUOTA_PRUNE_FAILED', sqlstate: '57014' },
    ]);
  });
});

import type { Message, SQSClient } from '@aws-sdk/client-sqs';
import * as telemetry from '@hid/server-telemetry';
import { readConfig } from './config';
import type { NotificationOrchestrator } from './novu.orchestrator';
import type { NotificationRepository } from './repository';
import { startupFailureCode } from './startup';
import { NotificationWorker } from './worker';

const event = {
  schema: 'ng.hid.event-envelope', schemaVersion: 1,
  id: '10000000-0000-4000-8000-000000000001', type: 'LabResultReleased', version: 1,
  occurredAt: '2026-08-12T10:00:00.000Z', producer: 'lab', correlationId: 'correlation-0001',
  context: { facilityId: '20000000-0000-4000-8000-000000000001', patientId: '30000000-0000-4000-8000-000000000001' },
  payload: { status: 'released' },
};
const message: Message = { Body: JSON.stringify({ detail: event }), ReceiptHandle: 'receipt-1' };

function harness(outcome: 'accepted' | 'definitive_failure' | 'unknown') {
  const repositoryValue = { claim: jest.fn().mockResolvedValue({ status: 'claimed', claimToken: 'claim-1', attemptCount: 1 }),
    getPatientNotificationRecipient: jest.fn().mockResolvedValue({ id: event.context.patientId,
      firstName: 'Test', lastName: 'Patient', email: 'controlled@example.test' }),
    complete: jest.fn(), fail: jest.fn().mockResolvedValue(outcome === 'unknown' ? 'retry_scheduled' : 'failed_terminal') };
  const repository: NotificationRepository = repositoryValue as unknown as NotificationRepository;
  const orchestratorValue = { trigger: jest.fn().mockResolvedValue({ outcome, provider: 'novu', safeCode: 'NOVU_TEST' }), readiness: jest.fn() };
  const orchestrator: NotificationOrchestrator = orchestratorValue as unknown as NotificationOrchestrator;
  const sqs = { send: jest.fn().mockResolvedValue({}) } as unknown as SQSClient;
  const config = readConfig({ NODE_ENV: 'test', NOTIFICATION_WORKER_ENABLED: 'true',
    NOTIFICATION_WORKER_DATABASE_URL: 'postgresql://test:test@localhost/hid',
    NOTIFICATION_WORKER_QUEUE_URL: 'https://sqs.example/queue', NOVU_MODE: 'test' });
  return { repository, orchestrator, sqs, worker: new NotificationWorker(config, repository, orchestrator, sqs) };
}

describe('ordinary notification worker', () => {
  it('records and acknowledges an accepted idempotent orchestration', async () => {
    const { worker, repository, sqs } = harness('accepted');
    await worker.process(message);
    expect(repository.complete).toHaveBeenCalledWith(expect.objectContaining({ id: event.id }), 'claim-1', expect.objectContaining({ outcome: 'accepted' }));
    expect(sqs.send).toHaveBeenCalledTimes(1);
  });

  it('does not trigger or acknowledge an already processed event', async () => {
    const { worker, repository, orchestrator, sqs } = harness('accepted');
    (repository.claim as jest.Mock).mockResolvedValueOnce({
      status: 'already_processed',
      attemptCount: 2,
    });
    await worker.process(message);
    expect(orchestrator.trigger).not.toHaveBeenCalled();
    expect(repository.getPatientNotificationRecipient).not.toHaveBeenCalled();
    expect(repository.complete).not.toHaveBeenCalled();
    expect(sqs.send).toHaveBeenCalledTimes(1);
  });

  it('keeps a patient lookup failure retryable', async () => {
    const { worker, repository, orchestrator, sqs } = harness('accepted');
    (repository.getPatientNotificationRecipient as jest.Mock).mockRejectedValueOnce(new Error('db unavailable'));
    (repository.fail as jest.Mock).mockResolvedValueOnce('retry_scheduled');
    await worker.process(message);
    expect(repository.fail).toHaveBeenCalledWith(
      expect.objectContaining({ id: event.id }),
      'claim-1',
      { outcome: 'unknown', provider: 'novu', safeCode: 'PATIENT_RECIPIENT_LOOKUP_FAILED' },
      true,
      1,
    );
    expect(orchestrator.trigger).not.toHaveBeenCalled();
    expect(sqs.send).not.toHaveBeenCalled();
  });

  it('logs a patient lookup failure as hid.abnormality, and sends only a programming error to crash reporting', async () => {
    const report = jest.spyOn(telemetry, 'reportAbnormality').mockImplementation(() => undefined);
    const capture = jest.spyOn(telemetry, 'captureServerError').mockImplementation(() => undefined);
    try {
      const { worker, repository } = harness('accepted');
      const lookup = repository.getPatientNotificationRecipient as jest.Mock;
      lookup.mockRejectedValueOnce(Object.assign(new Error('relation "x" (ada@example.test)'), { code: '57P01', severity: 'FATAL' }));
      await worker.process(message);
      lookup.mockRejectedValueOnce(new Error('timeout exceeded when trying to connect'));
      await worker.process(message);
      expect(report.mock.calls).toEqual([['PATIENT_RECIPIENT_LOOKUP_FAILED', { sqlstate: '57P01' }],
        ['PATIENT_RECIPIENT_LOOKUP_FAILED', { sqlstate: undefined }]]);
      expect(capture).not.toHaveBeenCalled();
      const defect = new TypeError("Cannot read properties of undefined (reading 'rows')");
      lookup.mockRejectedValueOnce(defect);
      await worker.process(message);
      expect(capture.mock.calls).toEqual([[defect]]);
      expect(JSON.stringify(report.mock.calls)).not.toContain('ada@');
    } finally {
      report.mockRestore();
      capture.mockRestore();
    }
  });

  it('tells a programming error from a database or network failure', () => {
    expect(telemetry.isProgrammingError(new TypeError('x'))).toBe(true);
    expect(telemetry.isProgrammingError(new ReferenceError('x'))).toBe(true);
    expect(telemetry.isProgrammingError(new Error('x'))).toBe(false);
    expect(telemetry.isProgrammingError(Object.assign(new Error('x'), { code: 'ECONNREFUSED' }))).toBe(false);
    expect(telemetry.isProgrammingError('x')).toBe(false);
  });

  it('names a failed start by a fixed code: a configuration refusal or STARTUP_FAILED', () => {
    expect(() => readConfig({ NODE_ENV: 'production', NOTIFICATION_WORKER_ENABLED: 'maybe' })).toThrow();
    let refusal: unknown;
    try { readConfig({ NODE_ENV: 'production', NOTIFICATION_WORKER_ENABLED: 'maybe' }); } catch (error) { refusal = error; }
    expect(startupFailureCode(refusal)).toBe('INVALID_CONFIGURATION');
    expect(startupFailureCode(new Error('connect ECONNREFUSED'))).toBe('STARTUP_FAILED');
    expect(startupFailureCode('x')).toBe('STARTUP_FAILED');
  });

  it('does not acknowledge an unknown outcome so inbox/SQS retry can converge', async () => {
    const { worker, repository, sqs } = harness('unknown');
    await worker.process(message);
    expect(repository.fail).toHaveBeenCalledWith(expect.anything(), 'claim-1', expect.anything(), true, 1);
    expect(sqs.send).not.toHaveBeenCalled();
  });

  it('terminally records a definitive failure and acknowledges it', async () => {
    const { worker, repository, sqs } = harness('definitive_failure');
    await worker.process(message);
    expect(repository.fail).toHaveBeenCalledWith(expect.anything(), 'claim-1', expect.anything(), false, 1);
    expect(sqs.send).toHaveBeenCalledTimes(1);
  });
  it('durably records emergency notification through established orchestration', async () => {
    const { worker, repository, orchestrator } = harness('accepted');
    const emergency = { ...event, type: 'EmergencyAccessActivated', producer: 'identity',
      payload: { consentGrantId: '40000000-0000-4000-8000-000000000001', reviewRequired: true } };
    await worker.process({ ...message, Body: JSON.stringify({ detail: emergency }) });
    expect(orchestrator.trigger).toHaveBeenCalledWith(expect.objectContaining({ type: 'EmergencyAccessActivated' }),
      expect.objectContaining({ id: event.context.patientId }));
    expect(repository.complete).toHaveBeenCalledWith(expect.objectContaining({ type: 'EmergencyAccessActivated' }),
      'claim-1', expect.objectContaining({ outcome: 'accepted' }));
  });

  it.each([
    ['its outcome could not be stored', 'complete', '57P01'],
    ['its failure could not be stored', 'fail', '57P01'],
    ['the queue refused the delete', 'delete', 'unknown'],
  ])('keeps receiving after a message when %s, and leaves that one on the queue', async (_why, failing, code) => {
    const { worker, repository, sqs } = harness(failing === 'fail' ? 'unknown' : 'accepted');
    const lost = Object.assign(new Error('driver message for ada@example.test'), code === 'unknown' ? {} : { code, severity: 'FATAL' });
    if (failing !== 'delete') (repository[failing as 'complete' | 'fail'] as jest.Mock).mockRejectedValueOnce(lost);
    let receives = 0;
    let deletes = 0;
    (sqs.send as jest.Mock).mockImplementation(async (command: { constructor: { name: string } }) => {
      if (command.constructor.name === 'DeleteMessageCommand') {
        deletes += 1;
        if (failing === 'delete' && deletes === 1) throw lost;
        return {};
      }
      receives += 1;
      if (receives === 3) worker.stop();
      return { Messages: receives < 3 ? [message] : [] };
    });
    const written = jest.spyOn(process.stderr, 'write').mockImplementation(() => true);
    try {
      await expect(worker.run()).resolves.toBeUndefined();
      expect(receives).toBe(3);
      expect(deletes).toBe({ complete: 1, fail: 0, delete: 2 }[failing]);
      expect(written.mock.calls.map(([line]) => { const { timestamp, ...rest } = JSON.parse(line as string) as { timestamp: string };
        expect(Number.isNaN(Date.parse(timestamp))).toBe(false); return rest; }))
        .toEqual([{ level: 'error', event: 'notification_worker.message_failed', code }]);
    } finally {
      written.mockRestore();
    }
  });
});

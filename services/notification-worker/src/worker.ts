import { DeleteMessageCommand, ReceiveMessageCommand, SQSClient, type Message } from '@aws-sdk/client-sqs';
import { captureServerError, isProgrammingError, reportAbnormality, sqlStateOf } from '@hid/server-telemetry';
import type { NotificationWorkerConfig } from './config';
import { parseSqsEvent } from './event';
import type { NotificationOrchestrator } from './novu.orchestrator';
import type { NotificationRepository } from './repository';
import type { NotificationRecipient } from './types';

export class NotificationWorker {
  private stopping = false;
  private startupReady = false;
  constructor(
    private readonly config: NotificationWorkerConfig,
    private readonly repository: NotificationRepository,
    private readonly orchestrator: NotificationOrchestrator,
    private readonly sqs = new SQSClient({ region: config.AWS_REGION, maxAttempts: 1,
      ...(config.AWS_ENDPOINT_URL ? { endpoint: config.AWS_ENDPOINT_URL } : {}) }),
  ) {}

  async run(): Promise<void> {
    this.startupReady = true;
    while (!this.stopping) {
      let messages: Message[];
      try {
        const result = await this.sqs.send(new ReceiveMessageCommand({
          QueueUrl: this.config.NOTIFICATION_WORKER_QUEUE_URL,
          MaxNumberOfMessages: 10, WaitTimeSeconds: 20,
          VisibilityTimeout: this.config.NOTIFICATION_WORKER_LEASE_SECONDS,
        }));
        messages = result.Messages ?? [];
      } catch {
        process.stderr.write('notification_worker_receive_failed\n');
        continue;
      }
      // A message whose outcome could not be stored (or that could not be deleted) stays on the queue, which delivers
      // it again after its lease. It is logged once, with its code only, and the worker goes on receiving.
      await Promise.all(messages.map((message) => this.process(message).catch((error: unknown) => {
        process.stderr.write(JSON.stringify({ timestamp: new Date().toISOString(), level: 'error',
          event: 'notification_worker.message_failed', code: sqlStateOf(error) ?? 'unknown' }) + '\n');
        if (isProgrammingError(error)) captureServerError(error);
      })));
    }
  }

  async process(message: Message): Promise<void> {
    let event;
    try {
      event = parseSqsEvent(message.Body);
    } catch {
      process.stderr.write('notification_worker_contract_rejected\n');
      return;
    }
    const claim = await this.repository.claim(event).catch(() => undefined);
    if (!claim) return;
    if (claim.status === 'already_processed' || claim.status === 'failed_terminal') {
      await this.delete(message); return;
    }
    if (claim.status !== 'claimed' || !claim.claimToken) return;

    let recipient: NotificationRecipient | null = null;
    try {
      recipient = event.context.patientId
        ? await this.repository.getPatientNotificationRecipient(event, claim.claimToken)
        : null;
    } catch (error) {
      // The delivery attempt keeps PATIENT_RECIPIENT_LOOKUP_FAILED; the fixed line
      // {"event":"hid.abnormality","code":"PATIENT_RECIPIENT_LOOKUP_FAILED"} lets CloudWatch count it (a terminal
      // failure deletes the message, so it never reaches the dead-letter queue). Only a programming error is a crash.
      reportAbnormality('PATIENT_RECIPIENT_LOOKUP_FAILED', { sqlstate: sqlStateOf(error) });
      if (isProgrammingError(error)) captureServerError(error);
      const status = await this.repository.fail(event, claim.claimToken, {
        outcome: 'unknown',
        provider: 'novu',
        safeCode: 'PATIENT_RECIPIENT_LOOKUP_FAILED',
      }, true, claim.attemptCount);
      if (status === 'failed_terminal') await this.delete(message);
      return;
    }
    const result = await this.orchestrator.trigger(event, recipient);
    if (result.outcome === 'accepted') {
      await this.repository.complete(event, claim.claimToken, result);
      await this.delete(message);
      return;
    }
    const status = await this.repository.fail(event, claim.claimToken, result,
      result.outcome === 'unknown', claim.attemptCount);
    if (status === 'failed_terminal') await this.delete(message);
  }

  stop(): void { this.stopping = true; }
  status() { return { enabled: this.config.NOTIFICATION_WORKER_ENABLED, startupReady: this.startupReady, stopping: this.stopping }; }

  private async delete(message: Message): Promise<void> {
    if (!message.ReceiptHandle) return;
    await this.sqs.send(new DeleteMessageCommand({
      QueueUrl: this.config.NOTIFICATION_WORKER_QUEUE_URL, ReceiptHandle: message.ReceiptHandle,
    }));
  }
}

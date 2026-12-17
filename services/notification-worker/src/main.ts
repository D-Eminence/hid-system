import { captureServerError, flushErrorReporting, initErrorReporting } from '@hid/server-telemetry';
import { readConfig } from './config';
import { NovuOrchestrator } from './novu.orchestrator';
import { NotificationRepository } from './repository';
import { startupFailureCode } from './startup';
import { StatusServer } from './status-server';
import { NotificationWorker } from './worker';

async function main(): Promise<void> {
  initErrorReporting({ service: 'notification-worker' });
  const config = readConfig();
  if (!config.NOTIFICATION_WORKER_ENABLED) {
    const status = new StatusServer(config);
    await status.start();
    const shutdown = async () => { await status.close(); };
    process.once('SIGTERM', () => { void shutdown(); });
    process.once('SIGINT', () => { void shutdown(); });
    process.stdout.write('notification_worker_disabled\n');
    return;
  }
  const repository = new NotificationRepository(config);
  const orchestrator = new NovuOrchestrator(config);
  const worker = new NotificationWorker(config, repository, orchestrator);
  const status = new StatusServer(config, worker, repository, orchestrator);
  await status.start();
  const shutdown = async () => {
    worker.stop();
    await Promise.all([status.close(), repository.close()]);
  };
  process.once('SIGTERM', () => { void shutdown(); });
  process.once('SIGINT', () => { void shutdown(); });
  await worker.run();
}

void main().catch((error: unknown) => {
  const code = startupFailureCode(error);
  // As event-dispatcher and ocr-worker: one fixed JSON line, never the error's message.
  process.stderr.write(JSON.stringify({ timestamp: new Date().toISOString(), level: 'error',
    event: 'notification_worker.startup_failed', code }) + '\n');
  process.exitCode = 1;
  // A configuration refusal is named by its code; anything else (a defect or a dependency at boot) is a crash.
  if (code === 'STARTUP_FAILED') captureServerError(error);
  void flushErrorReporting();
});

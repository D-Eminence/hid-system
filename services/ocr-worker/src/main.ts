import { flushErrorReporting, initErrorReporting } from '@hid/server-telemetry';
import { readOcrWorkerConfig } from './config';
import { ClaudePageClient } from './reading/claude.client';
import { loadDoseChecks } from './reading/dose-limits';
import { PaperReadingService } from './reading/reader';
import { PostgresWorkerRepository } from './repository';
import { S3ExactDocumentReader } from './s3-document-reader';
import { S3SourceObjectEraser, SourceDeletionSweeper } from './source-deletion';
import { OCR_WORKER_DISABLED_MESSAGE, reportStartupFailure } from './startup';
import { TestOcrProvider } from './test.provider';
import { TextractOcrProvider } from './textract.provider';
import type { WorkerOcrProvider } from './types';
import { OcrWorker } from './worker';

async function bootstrap(): Promise<void> {
  initErrorReporting({ service: 'ocr-worker' });
  const config = readOcrWorkerConfig();
  if (config.OCR_PROVIDER === 'disabled') {
    throw new Error(OCR_WORKER_DISABLED_MESSAGE);
  }
  const provider: WorkerOcrProvider = config.OCR_PROVIDER === 'textract'
    ? new TextractOcrProvider(config) : new TestOcrProvider();
  // One provider and one Claude client for the whole process: their call limits (OCR_TEXTRACT_MAX_CONCURRENT,
  // OCR_AI_MAX_CONCURRENT_REQUESTS) are shared by every claim loop.
  // The dose limits table, read and validated once (README "Dose checks"); null when OCR_DOSE_CHECKS is off. A table
  // that is missing, invalid or of the wrong status stops the worker here.
  const doseChecks = loadDoseChecks(config);
  const reading = new PaperReadingService(config,
    config.OCR_AI_MODE === 'claude' ? new ClaudePageClient(config) : null, doseChecks);
  const repository = new PostgresWorkerRepository(config);
  // Source deletion 7 days after the job finished (migration 0112); OCR_SOURCE_DELETION_ENABLED=false stops it.
  const sourceDeletion = new SourceDeletionSweeper(repository, new S3SourceObjectEraser(config));
  const worker = new OcrWorker(config, repository, new S3ExactDocumentReader(config), provider, reading, sourceDeletion);
  process.once('SIGTERM', () => worker.stop());
  process.once('SIGINT', () => worker.stop());
  await worker.run();
}

void bootstrap().catch((error: unknown) => {
  // One fixed ocr.worker.startup_failed line; only STARTUP_FAILED (a defect or a dependency at boot) is a crash.
  reportStartupFailure(error);
  process.exitCode = 1;
  void flushErrorReporting();
});

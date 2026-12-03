import { captureServerError } from '@hid/server-telemetry';

export const OCR_WORKER_DISABLED_MESSAGE = 'OCR worker is explicitly disabled and will not accept claims';

/**
 * The fixed code of a failed start: INVALID_CONFIGURATION for a setting
 * (readOcrWorkerConfig refused the configuration, or OCR_PROVIDER is
 * 'disabled'), STARTUP_FAILED for anything else (a defect or a dependency at
 * boot).
 */
export function startupFailureCode(error: unknown): 'INVALID_CONFIGURATION' | 'STARTUP_FAILED' {
  return error instanceof Error && (error.message.startsWith('Invalid OCR worker configuration')
    || error.message === OCR_WORKER_DISABLED_MESSAGE) ? 'INVALID_CONFIGURATION' : 'STARTUP_FAILED';
}

/**
 * Writes the one fixed line Terraform's ocr-worker-startup-failed alarm counts,
 * {"timestamp":...,"level":"error","event":"ocr.worker.startup_failed","code":...,"acceptingClaims":false}
 * on stderr, never the error's message or stack. Only STARTUP_FAILED is a
 * crash and also goes to crash reporting; a setting is named by its code.
 * Never throws. Returns the code.
 */
export function reportStartupFailure(error: unknown, now: Date = new Date()): 'INVALID_CONFIGURATION' | 'STARTUP_FAILED' {
  const code = startupFailureCode(error);
  try {
    process.stderr.write(JSON.stringify({ timestamp: now.toISOString(), level: 'error',
      event: 'ocr.worker.startup_failed', code, acceptingClaims: false }) + '\n');
  } catch {
    // Logging must never stop the exit.
  }
  if (code === 'STARTUP_FAILED') captureServerError(error);
  return code;
}

/**
 * The fixed code of a failed start: INVALID_CONFIGURATION for a configuration
 * refusal (readConfig), STARTUP_FAILED for anything else (a defect or a
 * dependency at boot), which is also sent to crash reporting.
 */
export function startupFailureCode(error: unknown): 'INVALID_CONFIGURATION' | 'STARTUP_FAILED' {
  return error instanceof Error && error.message.startsWith('Invalid Notification Worker configuration')
    ? 'INVALID_CONFIGURATION' : 'STARTUP_FAILED';
}

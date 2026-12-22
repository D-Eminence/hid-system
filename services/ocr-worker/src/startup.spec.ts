import * as telemetry from '@hid/server-telemetry';
import { OCR_WORKER_DISABLED_MESSAGE, reportStartupFailure, startupFailureCode } from './startup';

// Terraform: { $.event = "ocr.worker.startup_failed" } on the ocr-worker log group (ocr-worker-startup-failed alarm).
describe('ocr-worker startup failure', () => {
  let lines: string[];
  let stderr: jest.SpyInstance;
  let capture: jest.SpyInstance;
  const now = new Date('2026-12-03T10:00:00.000Z');

  beforeEach(() => {
    lines = [];
    stderr = jest.spyOn(process.stderr, 'write').mockImplementation((chunk: unknown) => {
      lines.push(String(chunk));
      return true;
    });
    capture = jest.spyOn(telemetry, 'captureServerError').mockImplementation(() => undefined);
  });
  afterEach(() => { stderr.mockRestore(); capture.mockRestore(); });

  it('names a setting INVALID_CONFIGURATION and anything else STARTUP_FAILED', () => {
    expect(startupFailureCode(new Error('Invalid OCR worker configuration: OCR_PROVIDER'))).toBe('INVALID_CONFIGURATION');
    expect(startupFailureCode(new Error(OCR_WORKER_DISABLED_MESSAGE))).toBe('INVALID_CONFIGURATION');
    expect(startupFailureCode(Object.assign(new Error('connect ECONNREFUSED'), { code: 'ECONNREFUSED' })))
      .toBe('STARTUP_FAILED');
    expect(startupFailureCode(new TypeError('x is not a function'))).toBe('STARTUP_FAILED');
    expect(startupFailureCode('not an error')).toBe('STARTUP_FAILED');
  });

  it('writes the exact STARTUP_FAILED line, no message or stack, and sends that crash to crash reporting', () => {
    const error = new Error('password authentication failed for user Zebulon at 10.0.0.1');
    expect(reportStartupFailure(error, now)).toBe('STARTUP_FAILED');
    expect(lines).toEqual(['{"timestamp":"2026-12-03T10:00:00.000Z","level":"error",'
      + '"event":"ocr.worker.startup_failed","code":"STARTUP_FAILED","acceptingClaims":false}\n']);
    expect(capture.mock.calls).toEqual([[error]]);
  });

  it('writes the INVALID_CONFIGURATION line for a setting and does not send it to crash reporting', () => {
    expect(reportStartupFailure(new Error('Invalid OCR worker configuration: OCR_WORKER_LEASE_SECONDS'), now))
      .toBe('INVALID_CONFIGURATION');
    expect(reportStartupFailure(new Error(OCR_WORKER_DISABLED_MESSAGE), now)).toBe('INVALID_CONFIGURATION');
    expect(lines.map((line) => JSON.parse(line) as Record<string, unknown>)).toEqual([
      { timestamp: now.toISOString(), level: 'error', event: 'ocr.worker.startup_failed', code: 'INVALID_CONFIGURATION',
        acceptingClaims: false },
      { timestamp: now.toISOString(), level: 'error', event: 'ocr.worker.startup_failed', code: 'INVALID_CONFIGURATION',
        acceptingClaims: false },
    ]);
    expect(lines.join('')).not.toContain('OCR_WORKER_LEASE_SECONDS');
    expect(capture).not.toHaveBeenCalled();
  });

  it('still returns the code when stderr cannot be written', () => {
    stderr.mockImplementation(() => { throw new Error('EPIPE'); });
    expect(reportStartupFailure(new Error('boot'), now)).toBe('STARTUP_FAILED');
    expect(capture).toHaveBeenCalledTimes(1);
  });
});

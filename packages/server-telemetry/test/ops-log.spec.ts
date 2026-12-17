import {
  ABNORMALITY_INTERVAL_MS,
  isErrorReportingEnabled,
  reportAbnormality,
  reportServerProblemLine,
  reportSweepCompleted,
  reportSweepFailed,
  resetErrorReportingForTests,
  SWEEP_NAMES,
  type SweepName,
} from '../src';

// The lines go to stderr (ECS sends it to the same CloudWatch log group as stdout), never to stdout, where a
// verifier script that runs service code in-process prints its one JSON result.
let write: jest.SpyInstance;
let lines: string[];
let stdoutWrite: jest.SpyInstance;
let stdoutLines: string[];

beforeEach(() => {
  lines = [];
  stdoutLines = [];
  write = jest.spyOn(process.stderr, 'write').mockImplementation((chunk: unknown) => {
    lines.push(String(chunk));
    return true;
  });
  stdoutWrite = jest.spyOn(process.stdout, 'write').mockImplementation((chunk: unknown) => {
    stdoutLines.push(String(chunk));
    return true;
  });
});

afterEach(async () => {
  write.mockRestore();
  stdoutWrite.mockRestore();
  await resetErrorReportingForTests();
});

const parsed = () => lines.map((line) => {
  expect(line.endsWith('\n')).toBe(true);
  expect(line.slice(0, -1)).not.toContain('\n');
  return JSON.parse(line) as Record<string, string>;
});

describe('stream', () => {
  it('writes every operational line on stderr and none on stdout', () => {
    reportAbnormality('OTP_SEND_FAILED');
    reportSweepCompleted('patient-lifecycle-sweep');
    reportSweepFailed('patient-lifecycle-sweep', { step: 'web_push_dispatch', code: 'PATIENT_LIFECYCLE_WEB_PUSH_DISPATCH_FAILED' });
    reportServerProblemLine(500, 'INTERNAL_ERROR');
    expect(parsed().map((line) => line.event)).toEqual(['hid.abnormality', 'hid.sweep.completed', 'hid.sweep.failed',
      'hid.server_problem']);
    expect(stdoutLines).toEqual([]);
  });
});

describe('reportAbnormality', () => {
  it('writes one fixed JSON line, with Sentry off', () => {
    expect(isErrorReportingEnabled()).toBe(false);
    reportAbnormality('OTP_SEND_FAILED');
    reportAbnormality('RECORD_ACCESS_NOTICE_FAILED', { sqlstate: '57P01' });
    expect(lines).toEqual([
      '{"event":"hid.abnormality","code":"OTP_SEND_FAILED"}\n',
      '{"event":"hid.abnormality","code":"RECORD_ACCESS_NOTICE_FAILED","sqlstate":"57P01"}\n',
    ]);
  });

  it('never writes a code or SQLSTATE that is not of its fixed shape', () => {
    reportAbnormality('Adaeze Okonkwo 12345678901', { sqlstate: 'adaeze' });
    for (const value of ['12345678901', '08031234567', '482913', '23505']) reportAbnormality(value);
    const json = lines.join('');
    for (const secret of ['Adaeze', '12345678901', '08031234567', '482913', 'adaeze']) expect(json).not.toContain(secret);
    expect(parsed()[0]).toEqual({ event: 'hid.abnormality', code: 'INVALID_ABNORMALITY_CODE' });
  });

  it('ignores anything but the SQLSTATE (no correlation id, status or route)', () => {
    reportAbnormality('SHARING_EMAIL_SEND_FAILED', {
      correlationId: '0b4f2f6e-3d0a-4a43-9c1e-6a1f0c1f9a10', status: 502, route: '/api/v1/x',
    } as { sqlstate?: string });
    expect(parsed()).toEqual([{ event: 'hid.abnormality', code: 'SHARING_EMAIL_SEND_FAILED' }]);
  });

  it('writes the same code and SQLSTATE at most once per interval, and different ones separately', () => {
    reportAbnormality('NIN_CHECK_FAILED', {}, 1_000);
    reportAbnormality('NIN_CHECK_FAILED', {}, 1_000 + ABNORMALITY_INTERVAL_MS - 1);
    reportAbnormality('NIN_CHECK_FAILED', { sqlstate: '57P01' }, 1_000);
    reportAbnormality('WELCOME_EMAIL_SEND_FAILED', {}, 1_000);
    reportAbnormality('NIN_CHECK_FAILED', {}, 1_000 + ABNORMALITY_INTERVAL_MS);
    expect(parsed().map((line) => [line.code, line.sqlstate])).toEqual([
      ['NIN_CHECK_FAILED', undefined], ['NIN_CHECK_FAILED', '57P01'], ['WELCOME_EMAIL_SEND_FAILED', undefined],
      ['NIN_CHECK_FAILED', undefined],
    ]);
  });

  it('never throws, even when stderr does', () => {
    write.mockImplementation(() => { throw new Error('EPIPE'); });
    expect(() => reportAbnormality('OTP_SEND_FAILED')).not.toThrow();
    expect(() => reportSweepCompleted('patient-lifecycle-sweep')).not.toThrow();
    expect(() => reportSweepFailed('patient-lifecycle-sweep', { step: 'x', code: 'X_FAILED' })).not.toThrow();
  });
});

describe('sweep lines', () => {
  it('names exactly the five sweeps Terraform alarms on', () => {
    expect(SWEEP_NAMES).toEqual(['consultation-draft-sweep', 'appointment-reminder-sweep', 'outreach-retention-sweep',
      'patient-lifecycle-sweep', 'verification-quota-prune']);
  });

  it('writes the heartbeat as one fixed line, every time (no throttle)', () => {
    reportSweepCompleted('consultation-draft-sweep');
    reportSweepCompleted('consultation-draft-sweep');
    expect(lines).toEqual([
      '{"event":"hid.sweep.completed","sweep":"consultation-draft-sweep"}\n',
      '{"event":"hid.sweep.completed","sweep":"consultation-draft-sweep"}\n',
    ]);
  });

  it('writes a failure with its step, code and SQLSTATE only', () => {
    reportSweepFailed('patient-lifecycle-sweep',
      { step: 'share_invitation_expiry', code: 'PATIENT_LIFECYCLE_SHARE_INVITATION_EXPIRY_FAILED', sqlstate: '40P01' });
    reportSweepFailed('verification-quota-prune', { step: 'prune_verification_quotas', code: 'VERIFICATION_QUOTA_PRUNE_FAILED' });
    expect(lines).toEqual([
      '{"event":"hid.sweep.failed","sweep":"patient-lifecycle-sweep","step":"share_invitation_expiry",'
        + '"code":"PATIENT_LIFECYCLE_SHARE_INVITATION_EXPIRY_FAILED","sqlstate":"40P01"}\n',
      '{"event":"hid.sweep.failed","sweep":"verification-quota-prune","step":"prune_verification_quotas",'
        + '"code":"VERIFICATION_QUOTA_PRUNE_FAILED"}\n',
    ]);
  });

  it('never writes a step, code or SQLSTATE of another shape, nor an unknown sweep', () => {
    reportSweepFailed('patient-lifecycle-sweep', { step: 'Adaeze Okonkwo', code: '12345678901', sqlstate: 'nin=1' });
    reportSweepCompleted('Adaeze sweep' as SweepName);
    reportSweepFailed('12345678901' as SweepName, { step: 'x', code: 'X_FAILED' });
    expect(parsed()).toEqual([{ event: 'hid.sweep.failed', sweep: 'patient-lifecycle-sweep', step: 'invalid_step',
      code: 'INVALID_ABNORMALITY_CODE' }]);
  });
});

describe('reportServerProblemLine', () => {
  it('writes one fixed line per answered 5xx, coded ones included, with Sentry off and no throttle', () => {
    expect(isErrorReportingEnabled()).toBe(false);
    reportServerProblemLine(503, 'PLATFORM_CONTROL_UNAVAILABLE');
    reportServerProblemLine(503, 'PLATFORM_CONTROL_UNAVAILABLE');
    reportServerProblemLine(500, 'INTERNAL_ERROR');
    reportServerProblemLine(502, 'NOVU_PROVIDER_FAILED');
    expect(lines).toEqual([
      '{"event":"hid.server_problem","status":503,"code":"PLATFORM_CONTROL_UNAVAILABLE"}\n',
      '{"event":"hid.server_problem","status":503,"code":"PLATFORM_CONTROL_UNAVAILABLE"}\n',
      '{"event":"hid.server_problem","status":500,"code":"INTERNAL_ERROR"}\n',
      '{"event":"hid.server_problem","status":502,"code":"NOVU_PROVIDER_FAILED"}\n',
    ]);
    // The status is a JSON number, so the metric filter's `$.status >= 500` matches it.
    expect(typeof parsed()[0]?.status).toBe('number');
  });

  it('never writes a deliberate "switched off" 503', () => {
    for (const code of ['PLATFORM_MAINTENANCE', 'EMERGENCY_CONTACT_DELIVERY_DISABLED', 'LAB_ORDERS_NOT_AVAILABLE',
      'OUTREACH_PAUSED', 'SYNC_DEFERRED', 'OFFLINE_ESCROW_UNAVAILABLE']) reportServerProblemLine(503, code);
    expect(lines).toEqual([]);
    reportServerProblemLine(500, 'PLATFORM_MAINTENANCE');
    reportServerProblemLine(500, 'OFFLINE_ESCROW_UNAVAILABLE');
    expect(parsed()).toEqual([{ event: 'hid.server_problem', status: 500, code: 'PLATFORM_MAINTENANCE' },
      { event: 'hid.server_problem', status: 500, code: 'OFFLINE_ESCROW_UNAVAILABLE' }]);
  });

  it('writes nothing for a status that is not a server error', () => {
    for (const status of [200, 400, 404, 429, 499, 600, 503.5, Number.NaN]) reportServerProblemLine(status, 'X_FAILED');
    reportServerProblemLine('503' as unknown as number, 'X_FAILED');
    expect(lines).toEqual([]);
  });

  it('writes a missing or badly shaped code as UNCODED_SERVER_PROBLEM, never as given', () => {
    reportServerProblemLine(500, undefined);
    reportServerProblemLine(500, 'Adaeze Okonkwo 08031234567');
    reportServerProblemLine(503, '12345678901');
    expect(lines.join('')).not.toMatch(/Adaeze|08031234567|12345678901/);
    expect(parsed()).toEqual([
      { event: 'hid.server_problem', status: 500, code: 'UNCODED_SERVER_PROBLEM' },
      { event: 'hid.server_problem', status: 500, code: 'UNCODED_SERVER_PROBLEM' },
      { event: 'hid.server_problem', status: 503, code: 'UNCODED_SERVER_PROBLEM' },
    ]);
  });

  it('never throws, even when stderr does', () => {
    write.mockImplementation(() => { throw new Error('EPIPE'); });
    expect(() => reportServerProblemLine(500, 'INTERNAL_ERROR')).not.toThrow();
  });
});

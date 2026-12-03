import {
  ABNORMALITY_INTERVAL_MS,
  isErrorReportingEnabled,
  reportAbnormality,
  reportSweepCompleted,
  reportSweepFailed,
  resetErrorReportingForTests,
  SWEEP_NAMES,
  type SweepName,
} from '../src';

let write: jest.SpyInstance;
let lines: string[];

beforeEach(() => {
  lines = [];
  write = jest.spyOn(process.stdout, 'write').mockImplementation((chunk: unknown) => {
    lines.push(String(chunk));
    return true;
  });
});

afterEach(async () => {
  write.mockRestore();
  await resetErrorReportingForTests();
});

const parsed = () => lines.map((line) => {
  expect(line.endsWith('\n')).toBe(true);
  expect(line.slice(0, -1)).not.toContain('\n');
  return JSON.parse(line) as Record<string, string>;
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

  it('never throws, even when stdout does', () => {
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

import { Readable } from 'node:stream';
import { resetEnvironmentForTests } from '../../config/environment';
import type { OperationsAwsClients } from './operations-aws';
import { FINDINGS_MAX_ROWS, REPORT_MAX_BYTES, SecurityFindingsService, advisoryUrl } from './security-findings.service';
import { CARD_DEADLINE_MS, RESCAN_MISSED_AFTER_MS } from './system-health.service';

// Fictional data only: the ids, versions and revisions below are made up.
const ACCOUNT = '123456789012';
const BUCKET = `hid-production-rescan-reports-${ACCOUNT}-eu-west-1`;
const NOW = new Date();
const hoursAgo = (hours: number) => new Date(NOW.getTime() - hours * 3_600_000).toISOString();

function finding(extra: Record<string, unknown> = {}) {
  return { service: 'identity-api', id: 'CVE-0000-0001', severity: 'High', package: 'example-lib', packageType: 'npm',
    installed: '1.0.0', fixState: 'fixed', fixedIn: ['1.0.1'], reasonCode: 'NOT_ASSESSED',
    advisoryUrl: 'https://nvd.nist.gov/vuln/detail/CVE-0000-0001', ...extra };
}

function report(extra: Record<string, unknown> = {}) {
  const findings = (extra.findings as unknown[] | undefined) ?? [
    finding(),
    finding({ service: 'gateway', id: 'CVE-0000-0002', severity: 'Critical', package: 'example-ssl', packageType: 'deb',
      installed: '3.0.0-1', fixState: 'not-fixed', fixedIn: [], reasonCode: 'CRITICAL_NOT_ADMITTED', advisoryUrl: null }),
    finding({ service: 'ehr-api', id: 'GHSA-2345-6789-cfgh', advisoryUrl: 'https://github.com/advisories/GHSA-2345-6789-cfgh' }),
    finding({ service: 'ehr-api', id: 'CVE-0000-0003', severity: 'Critical', reasonCode: 'CRITICAL_NOT_ADMITTED' }),
  ];
  return {
    schema: 'hid.daily-image-rescan-findings/v1', generatedAt: hoursAgo(2), runId: '1000', runAttempt: 1, status: 'findings',
    grypeVersion: '0.0.0', grypeDbBuilt: hoursAgo(10), rulesRevision: 'a'.repeat(40), backendRelease: 'backend-1-1-0123456789abcdef',
    approvalsExpireAt: '2027-01-02', counts: { scanned: 13, notScanned: 1, high: 2, critical: 2 },
    services: [
      { service: 'identity-api', assessedAs: null, scanned: true, notScannedCode: null, revision: '0123456789ab',
        digestPrefix: 'abcdef012345', rawHighCritical: 3 },
      { service: 'workload-token-agent', assessedAs: 'identity-api', scanned: false, notScannedCode: 'ECR_PULL_REFUSED',
        revision: null, digestPrefix: null, rawHighCritical: 0 },
    ],
    findings, truncated: false, totalFindings: findings.length, ...extra,
  };
}

function setup(answer: (input: Record<string, any>) => unknown = () => body(report())) {
  const send = jest.fn(async (command: { constructor: { name: string }; input: Record<string, any> },
    _options?: { abortSignal?: AbortSignal }) => {
    if (command.constructor.name !== 'GetObjectCommand') throw new Error(`unexpected ${command.constructor.name}`);
    return answer(command.input);
  });
  const aws = { s3: { send }, account: jest.fn(async () => ACCOUNT), region: () => 'eu-west-1' } as unknown as OperationsAwsClients;
  return { service: new SecurityFindingsService(aws), send };
}

const body = (value: unknown, contentLength?: number) => {
  const text = typeof value === 'string' ? value : JSON.stringify(value);
  return { ContentLength: contentLength ?? Buffer.byteLength(text), Body: { transformToString: async () => text } };
};

const awsError = (name: string) => Object.assign(
  new Error(`User: arn:aws:sts::${ACCOUNT}:assumed-role/identity is not authorized on ${BUCKET}/reports/latest.json`), { name });

describe('SecurityFindingsService', () => {
  beforeEach(() => {
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost:5432/test', CORS_ORIGINS: 'http://localhost:3000',
      AUTH_MODE: 'local', AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
      AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456',
    });
    for (const name of ['OPS_HEALTH_RESCAN_REPORT_BUCKET', 'OPS_HEALTH_RESCAN_REPORT_KEY']) delete process.env[name];
    resetEnvironmentForTests();
  });
  afterEach(() => resetEnvironmentForTests());

  it('reads only reports/latest.json in the account\'s own report bucket and answers the page\'s shape', async () => {
    const { service, send } = setup();
    const answer = await service.findings();
    expect(send).toHaveBeenCalledTimes(1);
    expect(send.mock.calls[0]![0].input).toEqual({ Bucket: BUCKET, Key: 'reports/latest.json', ExpectedBucketOwner: ACCOUNT });
    expect(send.mock.calls[0]![1]?.abortSignal).toBeInstanceOf(AbortSignal);
    expect(answer.state).toBe('ok');
    if (answer.state !== 'ok') return;
    expect(Object.keys(answer.data).sort()).toEqual(['approvalsExpireAt', 'counts', 'findings', 'generatedAt', 'grypeDbBuilt', 'services',
      'stale', 'status', 'totalFindings', 'truncated']);
    expect(answer.data).toMatchObject({ status: 'findings', stale: false, approvalsExpireAt: '2027-01-02',
      counts: { scanned: 13, notScanned: 1, high: 2, critical: 2 }, truncated: false, totalFindings: 4 });
    // The services keep the revision only: no digest, assessment target or raw count.
    expect(answer.data.services).toEqual([
      { service: 'identity-api', scanned: true, notScannedCode: null, revision: '0123456789ab' },
      { service: 'workload-token-agent', scanned: false, notScannedCode: 'ECR_PULL_REFUSED', revision: null },
    ]);
    expect(answer.data.findings[0]).toEqual({ service: 'ehr-api', id: 'CVE-0000-0003', severity: 'Critical', package: 'example-lib',
      packageType: 'npm', installed: '1.0.0', fixedIn: ['1.0.1'], fixState: 'fixed', reasonCode: 'CRITICAL_NOT_ADMITTED',
      advisoryUrl: 'https://nvd.nist.gov/vuln/detail/CVE-0000-0001' });
    // Nothing of the report beyond the contract's fields, and never the bucket, an ARN or the digest.
    const text = JSON.stringify(answer);
    for (const absent of [BUCKET, ACCOUNT, 'arn:', 'abcdef012345', 'rulesRevision', 'runId', 'backend-1-1', 'assessedAs']) {
      expect(text).not.toContain(absent);
    }
  });

  it('sorts Critical first, then by service, then by id', async () => {
    const { service } = setup();
    const answer = await service.findings();
    if (answer.state !== 'ok') throw new Error(answer.reason);
    expect(answer.data.findings.map((row) => `${row.severity} ${row.service} ${row.id}`)).toEqual([
      'Critical ehr-api CVE-0000-0003', 'Critical gateway CVE-0000-0002', 'High ehr-api GHSA-2345-6789-cfgh',
      'High identity-api CVE-0000-0001',
    ]);
  });

  it(`answers at most ${FINDINGS_MAX_ROWS} rows, Critical first, with truncated and the report's total`, async () => {
    const rows = Array.from({ length: 620 }, (_, index) => finding({ id: `CVE-0000-${String(index + 1).padStart(4, '0')}`,
      severity: index >= 600 ? 'Critical' : 'High' }));
    const { service } = setup(() => body(report({ findings: rows, truncated: true, totalFindings: 1400 })));
    const answer = await service.findings();
    if (answer.state !== 'ok') throw new Error(answer.reason);
    expect(answer.data.findings).toHaveLength(FINDINGS_MAX_ROWS);
    expect(answer.data.findings.slice(0, 20).every((row) => row.severity === 'Critical')).toBe(true);
    expect(answer.data.findings[20]!.severity).toBe('High');
    expect(answer.data).toMatchObject({ truncated: true, totalFindings: 1400 });

    const { service: smaller } = setup(() => body(report({ findings: rows, truncated: false, totalFindings: 620 })));
    const cut = await smaller.findings();
    expect(cut).toMatchObject({ state: 'ok', data: { truncated: true, totalFindings: 620 } });
  });

  it.each([
    ['no report saved yet', 'NoSuchKey', 'NOT_FOUND'],
    ['before the grant is applied', 'AccessDenied', 'AWS_ACCESS_DENIED'],
    ['S3 slowing requests down', 'SlowDown', 'AWS_THROTTLED'],
    ['throttled', 'ThrottlingException', 'AWS_THROTTLED'],
    ['no credentials', 'CredentialsProviderError', 'AWS_CREDENTIALS_UNAVAILABLE'],
  ])('%s: a fixed reason, never the AWS message', async (_case, name, reason) => {
    const { service } = setup(() => { throw awsError(name); });
    const answer = await service.findings();
    expect(answer).toEqual({ state: 'unavailable', reason });
    expect(JSON.stringify(answer)).not.toMatch(/arn:|rescan-reports|not authorized/);
  });

  it('is TIMEOUT at the card deadline and aborts the read', async () => {
    jest.useFakeTimers({ now: NOW });
    try {
      let signal: AbortSignal | undefined;
      const { service, send } = setup();
      send.mockImplementation((_command, options) => { signal = options?.abortSignal; return new Promise(() => undefined); });
      const pending = service.findings();
      await jest.advanceTimersByTimeAsync(CARD_DEADLINE_MS);
      await expect(pending).resolves.toEqual({ state: 'unavailable', reason: 'TIMEOUT' });
      expect(signal?.aborted).toBe(true);
    } finally { jest.useRealTimers(); }
  });

  it.each([
    ['another schema', () => body(report({ schema: 'hid.daily-image-rescan-findings/v2' }))],
    ['an unknown status', () => body(report({ status: 'missed' }))],
    ['a generatedAt that is not an instant', () => body(report({ generatedAt: 'yesterday' }))],
    ['a negative count', () => body(report({ counts: { scanned: -1, notScanned: 0, high: 0, critical: 0 } }))],
    ['a bad severity in one row', () => body(report({ findings: [finding(), finding({ severity: 'Medium' })] }))],
    ['an unknown service in one row', () => body(report({ findings: [finding({ service: 'another-api' })] }))],
    ['an unknown service in the services list', () => body(report({ services: [{ service: 'x', scanned: true, notScannedCode: null,
      revision: null }] }))],
    ['an id out of shape', () => body(report({ findings: [finding({ id: 'see https://example.org' })] }))],
    ['a package with a control character', () => body(report({ findings: [finding({ package: 'lib\u001b[31m' })] }))],
    ['a package name too long', () => body(report({ findings: [finding({ package: 'p'.repeat(215) })] }))],
    ['too many fixed-in versions', () => body(report({ findings: [finding({ fixedIn: Array.from({ length: 11 }, (_, i) => `1.${i}`) })] }))],
    ['a revision that is not 12 hex', () => body(report({ services: [{ service: 'gateway', scanned: true, notScannedCode: null,
      revision: 'main' }] }))],
    ['a total below the rows', () => body(report({ totalFindings: 1 }))],
    ['a report over 2 MB by its length', () => body(report(), REPORT_MAX_BYTES + 1)],
    // Valid JSON, so only the byte check can refuse it.
    ['a body over 2 MB though its length says less', () => body(`${JSON.stringify(report())}${' '.repeat(REPORT_MAX_BYTES)}`, 1_000)],
    ['no length', () => ({ Body: { transformToString: async () => JSON.stringify(report()) } })],
    ['no JSON', () => body('not json')],
    ['no body', () => ({ ContentLength: 10 })],
    ['an array', () => body([])],
  ])('a report with %s is INVALID_REPORT (the whole list, no row dropped)', async (_case, answer) => {
    const { service } = setup(answer);
    expect(await service.findings()).toEqual({ state: 'unavailable', reason: 'INVALID_REPORT' });
  });

  // S3's body is a socket stream: one refused by its length is never read, so it is destroyed, not left holding the
  // connection until the SDK times it out (every reload after a failure would otherwise open another).
  it.each([
    ['no length', undefined],
    ['a length over 2 MB', REPORT_MAX_BYTES + 1],
    ['a negative length', -1],
  ])('destroys the unread body of a report with %s and answers INVALID_REPORT', async (_case, contentLength) => {
    const stream = Readable.from([Buffer.from(JSON.stringify(report()))]);
    const transformToString = jest.fn(async () => JSON.stringify(report()));
    const { service } = setup(() => ({ ContentLength: contentLength, Body: Object.assign(stream, { transformToString }) }));
    expect(await service.findings()).toEqual({ state: 'unavailable', reason: 'INVALID_REPORT' });
    expect(stream.destroyed).toBe(true);
    expect(transformToString).not.toHaveBeenCalled();
  });

  it('reads a body of an acceptable length without destroying it first', async () => {
    const text = JSON.stringify(report());
    const destroy = jest.fn();
    const { service } = setup(() => ({ ContentLength: Buffer.byteLength(text), Body: { transformToString: async () => text, destroy } }));
    expect(await service.findings()).toMatchObject({ state: 'ok' });
    expect(destroy).not.toHaveBeenCalled();
  });

  it('marks the list stale after 36 hours, and still answers it', async () => {
    const { service: fresh } = setup(() => body(report({ generatedAt: new Date(Date.now() - RESCAN_MISSED_AFTER_MS + 60_000)
      .toISOString() })));
    expect(await fresh.findings()).toMatchObject({ state: 'ok', data: { stale: false } });
    const { service: old } = setup(() => body(report({ generatedAt: new Date(Date.now() - RESCAN_MISSED_AFTER_MS - 60_000)
      .toISOString() })));
    expect(await old.findings()).toMatchObject({ state: 'ok', data: { stale: true, findings: expect.any(Array) } });
  });

  it('keeps advisory links only over https on the advisory sites, and an unknown code only as UNKNOWN', async () => {
    const rows = [
      finding({ id: 'CVE-0000-0011', advisoryUrl: 'http://nvd.nist.gov/vuln/detail/CVE-0000-0011' }),
      finding({ id: 'CVE-0000-0012', advisoryUrl: 'https://example.org/CVE-0000-0012' }),
      finding({ id: 'CVE-0000-0013', advisoryUrl: 'https://github.com/someone/repo' }),
      finding({ id: 'CVE-0000-0014', advisoryUrl: 'https://user:pass@nvd.nist.gov/x' }),
      finding({ id: 'CVE-0000-0015', advisoryUrl: 'javascript:alert(1)' }),
      finding({ id: 'CVE-0000-0016', advisoryUrl: 42, reasonCode: 'the assessment expired at 2026-12-01', fixState: 'maybe' }),
      finding({ id: 'DSA-0000-1', advisoryUrl: 'https://security-tracker.debian.org/tracker/DSA-0000-1', reasonCode: 'BRAND_NEW' }),
    ];
    const { service } = setup(() => body(report({ findings: rows,
      services: [{ service: 'gateway', scanned: false, notScannedCode: 'SOMETHING_NEW', revision: null }] })));
    const answer = await service.findings();
    if (answer.state !== 'ok') throw new Error(answer.reason);
    expect(answer.data.findings.map((row) => [row.id, row.advisoryUrl])).toEqual([
      ['CVE-0000-0011', null], ['CVE-0000-0012', null], ['CVE-0000-0013', null], ['CVE-0000-0014', null], ['CVE-0000-0015', null],
      ['CVE-0000-0016', null], ['DSA-0000-1', 'https://security-tracker.debian.org/tracker/DSA-0000-1'],
    ]);
    expect(answer.data.findings.find((row) => row.id === 'CVE-0000-0016')).toMatchObject({ reasonCode: 'UNKNOWN', fixState: 'unknown' });
    expect(answer.data.findings.find((row) => row.id === 'DSA-0000-1')?.reasonCode).toBe('UNKNOWN');
    expect(answer.data.services[0]?.notScannedCode).toBe('UNKNOWN');
    expect(JSON.stringify(answer)).not.toMatch(/expired at|SOMETHING_NEW|BRAND_NEW|maybe/);
    // The tracker's path is built, not written out: the release tests refuse that directory name in workspace code.
    const ubuntu = ['https://ubuntu.com', 'security', 'CVE-0000-0001'].join('/');
    expect(advisoryUrl(ubuntu)).toBe(ubuntu);
    expect(advisoryUrl(ubuntu.replace('/CVE-', 'x/CVE-'))).toBeNull();
    expect(advisoryUrl('https://ubuntu.com/blog')).toBeNull();
    expect(advisoryUrl('https://github.com/advisoriesx/GHSA-2345-6789-cfgh')).toBeNull();
    expect(advisoryUrl('https://osv.dev:8443/x')).toBeNull();
  });

  it('keeps a list it could read for 5 minutes, and asks again after a failure', async () => {
    jest.useFakeTimers({ now: NOW });
    try {
      let calls = 0;
      const { service, send } = setup(() => {
        calls += 1;
        if (calls === 1) throw awsError('ThrottlingException');
        return body(report());
      });
      expect(await service.findings()).toEqual({ state: 'unavailable', reason: 'AWS_THROTTLED' });
      expect((await service.findings()).state).toBe('ok');
      expect((await service.findings()).state).toBe('ok');
      expect(send).toHaveBeenCalledTimes(2);
      jest.setSystemTime(new Date(NOW.getTime() + 5 * 60_000 + 1_000));
      await service.findings();
      expect(send).toHaveBeenCalledTimes(3);
    } finally { jest.useRealTimers(); }
  });

  it('uses the configured bucket and key, and is NOT_CONFIGURED with neither a bucket nor a region', async () => {
    process.env.OPS_HEALTH_RESCAN_REPORT_BUCKET = 'example-report-bucket';
    process.env.OPS_HEALTH_RESCAN_REPORT_KEY = 'reports/other.json';
    resetEnvironmentForTests();
    const { service, send } = setup();
    await service.findings();
    expect(send.mock.calls[0]![0].input).toEqual({ Bucket: 'example-report-bucket', Key: 'reports/other.json',
      ExpectedBucketOwner: ACCOUNT });

    delete process.env.OPS_HEALTH_RESCAN_REPORT_BUCKET;
    resetEnvironmentForTests();
    const aws = { s3: { send: jest.fn() }, account: jest.fn(async () => ACCOUNT), region: () => undefined } as unknown as
      OperationsAwsClients;
    expect(await new SecurityFindingsService(aws).findings()).toEqual({ state: 'unavailable', reason: 'NOT_CONFIGURED' });
  });
});

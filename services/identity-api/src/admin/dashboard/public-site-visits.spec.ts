import { resetEnvironmentForTests } from '../../config/environment';
import { CLOUDFLARE_GRAPHQL_URL, PUBLIC_SITE_HOST, PublicSiteVisits, isIdentifierSegment, scrubPath } from './public-site-visits';

const ACCOUNT_TAG = '0123456789abcdef0123456789abcdef';
const SITE_TAG = 'fedcba9876543210fedcba9876543210';
const TOKEN = 'cloudflare-analytics-read-token-for-tests';
const NOW = new Date('2026-12-03T10:30:00Z');

function configure(values: Record<string, string | undefined>) {
  Object.assign(process.env, {
    NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost:5432/test', CORS_ORIGINS: 'http://localhost:3000',
    AUTH_MODE: 'local', AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
    AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456',
  });
  for (const [name, value] of Object.entries(values)) {
    if (value === undefined) delete process.env[name]; else process.env[name] = value;
  }
  resetEnvironmentForTests();
}

const configured = () => configure({ CLOUDFLARE_ACCOUNT_TAG: ACCOUNT_TAG, CLOUDFLARE_WEB_ANALYTICS_SITE_TAG: SITE_TAG,
  CLOUDFLARE_ANALYTICS_TOKEN: TOKEN });

function account(overrides: Record<string, unknown> = {}) {
  return {
    total: [{ count: 120, sum: { visits: 50 } }],
    byDay: [{ count: 20, sum: { visits: 9 }, dimensions: { date: '2026-12-02' } },
      { count: 100, sum: { visits: 41 }, dimensions: { date: '2026-12-03' } }],
    countries: [{ sum: { visits: 40 }, dimensions: { countryName: 'NG' } }, { sum: { visits: 10 }, dimensions: { countryName: 'GB' } },
      { sum: { visits: 2 }, dimensions: { countryName: 'T1' } }],
    topPages: [
      { count: 60, dimensions: { requestPath: '/' } },
      { count: 30, dimensions: { requestPath: '/card/HID-7KQ3M9' } },
      { count: 20, dimensions: { requestPath: '/card/HID-ABCDEF?ref=sms' } },
      { count: 10, dimensions: { requestPath: '/invite/3f2504e0-4f89-41d3-9a0c-0305e82c3301/accept' } },
    ],
    referrers: [{ sum: { visits: 30 }, dimensions: { refererHost: '' } }, { sum: { visits: 20 }, dimensions: { refererHost: 'Google.com' } },
      { sum: { visits: 3 }, dimensions: { refererHost: 'not a host' } }, { sum: { visits: 1 }, dimensions: { refererHost: 'localhost' } }],
    ...overrides,
  };
}

const answer = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

describe('scrubPath (public-site top pages)', () => {
  it.each([
    ['/', '/'],
    ['/find-a-clinic', '/find-a-clinic'],
    ['/blog/2026-guide-to-health-id', '/blog/2026-guide-to-health-id'],
    ['/card/HID-7KQ3M9', '/card/:id'],
    ['/card/hid-7kq3m9', '/card/:id'],
    ['/invite/3f2504e0-4f89-41d3-9a0c-0305e82c3301/accept', '/invite/:id/accept'],
    ['/verify/9f86d081884c7d659a2feaa0c55ad015', '/verify/:id'],
    ['/orders/1234567', '/orders/:id'],
    ['/r/AB12CD34EF56', '/r/:id'],
    ['/reset/eyJhbGciOiJIUzI1NiJ9xYz', '/reset/:id'],
    ['/s/QmFzZTY0VG9rZW5XaXRoTWl4ZWRDYXNl', '/s/:id'],
    ['/u/ada.obi%40example.com', '/u/:id'],
    // A Health ID inside a segment, and a double-encoded email (review of 4 December).
    ['/card/HID%207KQ3M9', '/card/:id'],
    ['/card/HID%25207KQ3M9', '/card/:id'],
    ['/files/HID-7KQ3M9.pdf', '/files/:id'],
    ['/c/hid-7kq3m9-card', '/c/:id'],
    ['/c/my_hid.7KQ3M9', '/c/:id'],
    ['/u/a%2540b.ng', '/u/:id'],
    ['/hidden-gems', '/hidden-gems'],
    ['/what-is-a-hid', '/what-is-a-hid'],
    ['/page?token=abc&nin=12345678901', '/page'],
    ['/page#section', '/page'],
    ['not-a-path', '/'],
  ])('%s -> %s', (input, expected) => {
    expect(scrubPath(input)).toBe(expected);
  });

  it('keeps ordinary words and short numbers, drops long random tokens of one case', () => {
    expect(isIdentifierSegment('pharmacies')).toBe(false);
    expect(isIdentifierSegment('2026')).toBe(false);
    expect(isIdentifierSegment('abcdefghijklmnopqrstuvwxyzabcdefgh')).toBe(true);
    expect(isIdentifierSegment('12345')).toBe(false);
    expect(isIdentifierSegment('how-health-id-protects-you')).toBe(false);
    expect(isIdentifierSegment('kq3mzpwxrtvbnhyd')).toBe(true);
    expect(isIdentifierSegment('123456')).toBe(true);
  });

  it('caps the path at 200 characters', () => {
    expect(scrubPath('/' + 'a'.repeat(20) + '/b'.repeat(200)).length).toBeLessThanOrEqual(200);
  });
});

describe('PublicSiteVisits', () => {
  afterEach(() => { configure({ CLOUDFLARE_ACCOUNT_TAG: undefined, CLOUDFLARE_WEB_ANALYTICS_SITE_TAG: undefined,
    CLOUDFLARE_ANALYTICS_TOKEN: undefined }); });

  it.each([
    ['the account tag', { CLOUDFLARE_ACCOUNT_TAG: undefined }],
    ['the site tag', { CLOUDFLARE_WEB_ANALYTICS_SITE_TAG: '' }],
    ['the token', { CLOUDFLARE_ANALYTICS_TOKEN: undefined }],
  ])('is NOT_CONFIGURED without %s and calls nothing', async (_name, missing) => {
    configure({ CLOUDFLARE_ACCOUNT_TAG: ACCOUNT_TAG, CLOUDFLARE_WEB_ANALYTICS_SITE_TAG: SITE_TAG, CLOUDFLARE_ANALYTICS_TOKEN: TOKEN,
      ...missing });
    const fetchMock = jest.fn();
    await expect(new PublicSiteVisits().visits(7, NOW, fetchMock)).resolves.toEqual({ state: 'unavailable', reason: 'NOT_CONFIGURED' });
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it('refuses a tag that is not 32 hex characters (nothing is placed in a query)', async () => {
    configure({ CLOUDFLARE_ACCOUNT_TAG: 'x" } } evil', CLOUDFLARE_WEB_ANALYTICS_SITE_TAG: SITE_TAG, CLOUDFLARE_ANALYTICS_TOKEN: TOKEN });
    const fetchMock = jest.fn();
    await expect(new PublicSiteVisits().visits(7, NOW, fetchMock))
      .resolves.toEqual({ state: 'unavailable', reason: 'INVALID_CONFIGURATION' });
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it('reads the public site only and returns scrubbed, merged figures', async () => {
    configured();
    const fetchMock = jest.fn(async (_url: unknown, _init?: RequestInit) => answer({ data: { viewer: { accounts: [account()] } } }));
    const result = await new PublicSiteVisits().visits(7, NOW, fetchMock as unknown as typeof fetch);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    const [url, init] = fetchMock.mock.calls[0]!;
    expect(url).toBe(CLOUDFLARE_GRAPHQL_URL);
    expect(new Headers(init?.headers).get('authorization')).toBe(`Bearer ${TOKEN}`);
    const query = JSON.parse(String(init?.body)).query as string;
    expect(query).toContain('rumPageloadEventsAdaptiveGroups');
    expect(query).toContain(`requestHost: "${PUBLIC_SITE_HOST}"`);
    expect(query).toContain(`siteTag: "${SITE_TAG}"`);
    expect(query).toContain(`accountTag: "${ACCOUNT_TAG}"`);
    expect(query).toContain('datetime_geq: "2026-11-27T00:00:00.000Z"');
    expect(result).toEqual({ state: 'ok', data: {
      visits: 50, pageViews: 120,
      byDay: [
        { day: '2026-11-27', visits: 0, pageViews: 0 }, { day: '2026-11-28', visits: 0, pageViews: 0 },
        { day: '2026-11-29', visits: 0, pageViews: 0 }, { day: '2026-11-30', visits: 0, pageViews: 0 },
        { day: '2026-12-01', visits: 0, pageViews: 0 }, { day: '2026-12-02', visits: 9, pageViews: 20 },
        { day: '2026-12-03', visits: 41, pageViews: 100 },
      ],
      countries: [{ country: 'NG', visits: 40 }, { country: 'GB', visits: 10 }, { country: 'XX', visits: 2 }],
      topPages: [{ path: '/', pageViews: 60 }, { path: '/card/:id', pageViews: 50 }, { path: '/invite/:id/accept', pageViews: 10 }],
      referrers: [{ host: 'google.com', visits: 20 }],
      directVisits: 30,
    } });
    const text = JSON.stringify(result);
    expect(text).not.toContain('HID-');
    expect(text).not.toContain('3f2504e0');
    expect(text).not.toContain('ref=sms');
  });

  it('reads 90 days in 30-day parts and adds them up', async () => {
    configured();
    const fetchMock = jest.fn(async () => answer({ data: { viewer: { accounts: [account()] } } }));
    const result = await new PublicSiteVisits().visits(90, NOW, fetchMock as unknown as typeof fetch);
    expect(fetchMock).toHaveBeenCalledTimes(3);
    expect(result.state).toBe('ok');
    if (result.state !== 'ok') return;
    expect(result.data.visits).toBe(150);
    expect(result.data.byDay).toHaveLength(90);
    expect(result.data.byDay.at(-1)).toEqual({ day: '2026-12-03', visits: 123, pageViews: 300 });
    expect(result.data.countries[0]).toEqual({ country: 'NG', visits: 120 });
  });

  it.each([
    ['a refused token', () => answer({ errors: [{ message: 'not authorized' }] }, 403), 'UPSTREAM_REJECTED'],
    ['a server error', () => answer({}, 502), 'UPSTREAM_HTTP_502'],
    ['GraphQL errors', () => answer({ data: null, errors: [{ message: 'unknown field' }] }), 'UPSTREAM_ERROR'],
    ['an answer of another shape', () => answer({ data: { viewer: { accounts: [] } } }), 'UPSTREAM_INVALID'],
    ['a group list missing', () => answer({ data: { viewer: { accounts: [account({ topPages: null })] } } }), 'UPSTREAM_INVALID'],
    ['text that is not JSON', () => new Response('<html>', { status: 200 }), 'UPSTREAM_INVALID'],
  ])('answers unavailable on %s, with a fixed code and no upstream text', async (_name, respond, reason) => {
    configured();
    const result = await new PublicSiteVisits().visits(30, NOW, jest.fn(async () => respond()) as unknown as typeof fetch);
    expect(result).toEqual({ state: 'unavailable', reason });
  });

  it('answers UPSTREAM_TIMEOUT and UPSTREAM_UNAVAILABLE when Cloudflare cannot be reached', async () => {
    configured();
    const abort = Object.assign(new Error('aborted'), { name: 'AbortError' });
    await expect(new PublicSiteVisits().visits(7, NOW, jest.fn().mockRejectedValue(abort)))
      .resolves.toEqual({ state: 'unavailable', reason: 'UPSTREAM_TIMEOUT' });
    await expect(new PublicSiteVisits().visits(7, NOW, jest.fn().mockRejectedValue(new TypeError('fetch failed'))))
      .resolves.toEqual({ state: 'unavailable', reason: 'UPSTREAM_UNAVAILABLE' });
  });
});

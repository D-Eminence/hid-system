import { Injectable } from '@nestjs/common';
import { getEnvironment } from '../../config/environment';
import { SectionUnavailable, section, type Section } from './sections';

/** The public site, the only host whose visits are read (owner, 3 December 2026). */
export const PUBLIC_SITE_HOST = 'healthidentitydirectory.com';
export const CLOUDFLARE_GRAPHQL_URL = 'https://api.cloudflare.com/client/v4/graphql';
/** Each GraphQL query covers at most this many days; a longer period is read in parts and added up. */
const QUERY_DAYS = 30;
const TOP = 20;
const TIMEOUT_MS = 5000;

export interface WebVisits {
  visits: number;
  pageViews: number;
  byDay: Array<{ day: string; visits: number; pageViews: number }>;
  countries: Array<{ country: string; visits: number }>;
  topPages: Array<{ path: string; pageViews: number }>;
  /** Referring sites by host name only (a real host: letters, digits, dots and hyphens). */
  referrers: Array<{ host: string; visits: number }>;
  /** Visits with no referring site (typed in, a bookmark, an app): not a row of referrers. */
  directVisits: number;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/**
 * A Health ID anywhere in the segment, with or without a separator after "HID" ("HID-7KQ3M9.pdf", "hid-7kq3m9-card",
 * "HID 7KQ3M9"): the Health ID alphabet (no I, O, 0 or 1), 6 or more characters. A slug that happens to contain one
 * is dropped too; that only hides a page name.
 */
const HEALTH_ID = /hid[\s_.-]?[a-hj-np-z2-9]{6,}/i;
const HEX = /^[0-9a-f]{16,}$/i;
const TOKEN_CHARACTERS = /^[A-Za-z0-9_\-=+.~%]+$/;
/** A lower-case slug of words of at most 15 letters ("find-a-clinic", "2026-guide"): kept. */
const SLUG = /^(?:[a-z]{1,15}|[0-9]{1,4})(?:-(?:[a-z]{1,15}|[0-9]{1,4}))*$/;

/**
 * Whether one path segment looks like an id or a token rather than a page
 * name: a UUID, a Health ID anywhere in it, 16+ hex characters, 6 or more
 * digits, an email address, or a 16+ character token that is not a
 * lower-case slug of words of at most 15 letters (a single lower-case run of
 * 16 or more letters is a token). The segment is checked as it came, decoded
 * once and decoded twice, so an encoded or double-encoded "@" or space
 * ("a%2540b.ng", "HID%25207KQ3M9") is still seen.
 */
export function isIdentifierSegment(segment: string): boolean {
  const forms = [segment];
  for (let round = 0; round < 2; round += 1) {
    try {
      const decoded = decodeURIComponent(forms[forms.length - 1]!);
      if (decoded === forms[forms.length - 1]) break;
      forms.push(decoded);
    } catch { break; }
  }
  return forms.some((form) => {
    if (UUID.test(form) || HEALTH_ID.test(form) || HEX.test(form)) return true;
    if ((form.match(/[0-9]/g)?.length ?? 0) >= 6) return true;
    if (form.includes('@')) return true;
    return form.length >= 16 && TOKEN_CHARACTERS.test(form) && !SLUG.test(form);
  });
}

/**
 * A public-site path as the dashboard may show it: no query or fragment, and
 * every segment that looks like an id or a token replaced with ":id".
 */
export function scrubPath(path: string): string {
  const bare = (path.split(/[?#]/, 1)[0] ?? '').slice(0, 512);
  if (!bare.startsWith('/')) return '/';
  const segments = bare.split('/').slice(1, 33).map((segment) => segment === '' ? '' : isIdentifierSegment(segment) ? ':id' : segment);
  const scrubbed = '/' + segments.join('/');
  return scrubbed.length > 200 ? scrubbed.slice(0, 200) : scrubbed;
}

interface Group { count?: unknown; sum?: { visits?: unknown }; dimensions?: Record<string, unknown> }

/**
 * Public-site visits from Cloudflare Web Analytics (the GraphQL Analytics
 * API, dataset rumPageloadEventsAdaptiveGroups), filtered to the site tag and
 * to requestHost healthidentitydirectory.com. Cloudflare's own figures are
 * counts by day, country code, path and referring host; paths are scrubbed
 * of ids and tokens before they leave this class. Configuration:
 * CLOUDFLARE_ACCOUNT_TAG and CLOUDFLARE_WEB_ANALYTICS_SITE_TAG (not secret)
 * and CLOUDFLARE_ANALYTICS_TOKEN (Account Analytics Read only, from Secrets
 * Manager); any one missing is NOT_CONFIGURED.
 */
@Injectable()
export class PublicSiteVisits {
  visits(days: number, now: Date = new Date(), fetchImpl: typeof fetch = fetch): Promise<Section<WebVisits>> {
    return section(() => this.read(days, now, fetchImpl));
  }

  private async read(days: number, now: Date, fetchImpl: typeof fetch): Promise<WebVisits> {
    const environment = getEnvironment();
    const accountTag = environment.CLOUDFLARE_ACCOUNT_TAG;
    const siteTag = environment.CLOUDFLARE_WEB_ANALYTICS_SITE_TAG;
    const token = environment.CLOUDFLARE_ANALYTICS_TOKEN;
    if (!accountTag || !siteTag || !token) throw new SectionUnavailable('NOT_CONFIGURED');
    if (!/^[0-9a-f]{32}$/i.test(accountTag) || !/^[0-9a-f]{32}$/i.test(siteTag)) throw new SectionUnavailable('INVALID_CONFIGURATION');
    if (!Number.isSafeInteger(days) || days < 1 || days > 366) throw new SectionUnavailable('INVALID_PERIOD');

    const today = utcDay(now);
    const first = addDays(today, -(days - 1));
    const windows: Array<{ from: Date; to: Date }> = [];
    for (let start = first; start <= today; start = addDays(start, QUERY_DAYS)) {
      const end = addDays(start, QUERY_DAYS);
      windows.push({ from: start, to: end > now ? now : end });
    }
    const answers = [];
    for (const window of windows) answers.push(await this.query(fetchImpl, token, accountTag, siteTag, window.from, window.to));

    const byDay = new Map<string, { visits: number; pageViews: number }>();
    for (let day = first; day <= today; day = addDays(day, 1)) byDay.set(isoDay(day), { visits: 0, pageViews: 0 });
    const countries = new Map<string, number>();
    const pages = new Map<string, number>();
    const referrers = new Map<string, number>();
    let directVisits = 0;
    let visits = 0;
    let pageViews = 0;
    for (const answer of answers) {
      for (const group of answer.total) { visits += count(group.sum?.visits); pageViews += count(group.count); }
      for (const group of answer.byDay) {
        const day = typeof group.dimensions?.date === 'string' ? group.dimensions.date : '';
        const row = byDay.get(day);
        if (row) { row.visits += count(group.sum?.visits); row.pageViews += count(group.count); }
      }
      for (const group of answer.countries) {
        // An ISO 3166 alpha-2 code; Cloudflare's own codes (T1 for Tor, unknown) are XX.
        const country = typeof group.dimensions?.countryName === 'string' && /^[A-Z]{2}$/.test(group.dimensions.countryName)
          ? group.dimensions.countryName : 'XX';
        countries.set(country, (countries.get(country) ?? 0) + count(group.sum?.visits));
      }
      for (const group of answer.topPages) {
        const path = scrubPath(typeof group.dimensions?.requestPath === 'string' ? group.dimensions.requestPath : '/');
        pages.set(path, (pages.get(path) ?? 0) + count(group.count));
      }
      for (const group of answer.referrers) {
        const host = typeof group.dimensions?.refererHost === 'string' ? group.dimensions.refererHost.trim().toLowerCase() : '';
        // No referrer is a direct visit; a host that is not a plain host name is left out rather than shown.
        if (host === '') directVisits += count(group.sum?.visits);
        else if (/^[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(host) && host.length <= 253) {
          referrers.set(host, (referrers.get(host) ?? 0) + count(group.sum?.visits));
        }
      }
    }
    return {
      visits, pageViews,
      byDay: [...byDay].map(([day, row]) => ({ day, ...row })),
      countries: top(countries).map(([country, value]) => ({ country, visits: value })),
      topPages: top(pages).map(([path, value]) => ({ path, pageViews: value })),
      referrers: top(referrers).map(([host, value]) => ({ host, visits: value })),
      directVisits,
    };
  }

  private async query(fetchImpl: typeof fetch, token: string, accountTag: string, siteTag: string, from: Date, to: Date) {
    // Every value placed in the query is checked (hex tags, ISO times, the fixed host), so none can change its shape.
    const filter = `{ AND: [{ datetime_geq: ${JSON.stringify(from.toISOString())}, datetime_lt: ${JSON.stringify(to.toISOString())} }, `
      + `{ siteTag: ${JSON.stringify(siteTag)} }, { requestHost: ${JSON.stringify(PUBLIC_SITE_HOST)} }] }`;
    const query = `query HidPublicSiteVisits { viewer { accounts(filter: { accountTag: ${JSON.stringify(accountTag)} }) {
  total: rumPageloadEventsAdaptiveGroups(limit: 1, filter: ${filter}) { count sum { visits } }
  byDay: rumPageloadEventsAdaptiveGroups(limit: ${QUERY_DAYS + 1}, filter: ${filter}, orderBy: [date_ASC]) { count sum { visits } dimensions { date } }
  countries: rumPageloadEventsAdaptiveGroups(limit: 50, filter: ${filter}, orderBy: [sum_visits_DESC]) { sum { visits } dimensions { countryName } }
  topPages: rumPageloadEventsAdaptiveGroups(limit: 100, filter: ${filter}, orderBy: [count_DESC]) { count dimensions { requestPath } }
  referrers: rumPageloadEventsAdaptiveGroups(limit: 50, filter: ${filter}, orderBy: [sum_visits_DESC]) { sum { visits } dimensions { refererHost } }
} } }`;
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), TIMEOUT_MS);
    let response: Response;
    try {
      response = await fetchImpl(CLOUDFLARE_GRAPHQL_URL, {
        method: 'POST', signal: controller.signal, cache: 'no-store',
        headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json', accept: 'application/json' },
        body: JSON.stringify({ query }),
      });
    } catch (error) {
      throw new SectionUnavailable(error instanceof Error && error.name === 'AbortError' ? 'UPSTREAM_TIMEOUT' : 'UPSTREAM_UNAVAILABLE');
    } finally { clearTimeout(timer); }
    if (response.status === 401 || response.status === 403) throw new SectionUnavailable('UPSTREAM_REJECTED');
    if (!response.ok) throw new SectionUnavailable(`UPSTREAM_HTTP_${response.status}`);
    let body: unknown;
    try { body = await response.json(); } catch { throw new SectionUnavailable('UPSTREAM_INVALID'); }
    const record = body as { data?: { viewer?: { accounts?: unknown } }; errors?: unknown };
    if (Array.isArray(record?.errors) && record.errors.length > 0) throw new SectionUnavailable('UPSTREAM_ERROR');
    const accounts = record?.data?.viewer?.accounts;
    if (!Array.isArray(accounts) || accounts.length !== 1 || typeof accounts[0] !== 'object' || accounts[0] === null) {
      throw new SectionUnavailable('UPSTREAM_INVALID');
    }
    const account = accounts[0] as Record<string, unknown>;
    const groups = (name: string): Group[] => {
      const value = account[name];
      if (!Array.isArray(value)) throw new SectionUnavailable('UPSTREAM_INVALID');
      return value.filter((item): item is Group => typeof item === 'object' && item !== null);
    };
    return { total: groups('total'), byDay: groups('byDay'), countries: groups('countries'), topPages: groups('topPages'),
      referrers: groups('referrers') };
  }
}

const count = (value: unknown) => typeof value === 'number' && Number.isSafeInteger(value) && value >= 0 ? value : 0;
const top = (values: Map<string, number>) => [...values].filter(([, value]) => value > 0)
  .sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])).slice(0, TOP);
const utcDay = (value: Date) => new Date(Date.UTC(value.getUTCFullYear(), value.getUTCMonth(), value.getUTCDate()));
const addDays = (value: Date, days: number) => new Date(value.getTime() + days * 86_400_000);
const isoDay = (value: Date) => value.toISOString().slice(0, 10);

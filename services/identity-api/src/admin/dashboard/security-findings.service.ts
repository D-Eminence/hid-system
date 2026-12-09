import { Injectable } from '@nestjs/common';
import { GetObjectCommand } from '@aws-sdk/client-s3';
import { getEnvironment } from '../../config/environment';
import { OperationsAwsClients } from './operations-aws';
import { SectionUnavailable, TtlCache, section, type Section } from './sections';
import { CARD_DEADLINE_MS, RESCAN_MISSED_AFTER_MS, approvalsDay } from './system-health.service';

/** The findings list is kept this long once read; a list that could not be read is asked again next time. */
export const FINDINGS_TTL_MS = 5 * 60_000;
/** The report is refused above this size (the writer caps it at 1 MB). */
export const REPORT_MAX_BYTES = 2 * 1024 * 1024;
/** Rows answered at most, Critical first; the rest stay in the owner's full report. */
export const FINDINGS_MAX_ROWS = 500;
export const REPORT_SCHEMA = 'hid.daily-image-rescan-findings/v1';

/** The 14 images the daily rescan judges: the 12 release components, the migration image and the token sidecar. */
export const RESCAN_TARGETS = ['identity-api', 'ehr-api', 'lab-api', 'pharmacy-api', 'ocr-api', 'ocr-worker', 'outreach-api',
  'notification-api', 'notification-worker', 'event-dispatcher', 'gateway', 'support-api', 'database-migration',
  'workload-token-agent'] as const;
export type RescanTarget = typeof RESCAN_TARGETS[number];
export const FIX_STATES = ['fixed', 'not-fixed', 'wont-fix', 'unknown'] as const;
export type FixState = typeof FIX_STATES[number];
/** Why a finding is not covered by a review, as the rescan writes it. Any other code is answered as UNKNOWN. */
export const REASON_CODES = ['CRITICAL_NOT_ADMITTED', 'NOT_ASSESSED', 'ASSESSMENT_EXPIRED', 'ASSESSMENT_REFUSED', 'VEX_NOT_APPLIED',
  'GATEWAY_VEX_MISSING', 'GATEWAY_VEX_UNUSABLE', 'VEX_NOT_APPROVED', 'VEX_REFUSED'] as const;
/** Why an image was not scanned, as the rescan writes it. Any other code is answered as UNKNOWN. */
export const NOT_SCANNED_CODES = ['ECR_PULL_REFUSED', 'IMAGE_NOT_FOUND', 'NOT_DIGEST_PINNED', 'NOT_ARM64', 'NO_REVISION_LABEL',
  'DISTRO_UNKNOWN', 'GRYPE_INCOMPLETE', 'RUNNER_DISK_FULL', 'SCAN_FAILED'] as const;
/** Advisory links are kept only on these hosts (and under these paths), over https; anything else is answered as null. */
const ADVISORY_SITES: ReadonlyArray<{ host: string; path?: string }> = [
  { host: 'nvd.nist.gov' }, { host: 'github.com', path: '/advisories' }, { host: 'security-tracker.debian.org' },
  { host: 'ubuntu.com', path: '/security' }, { host: 'security.alpinelinux.org' }, { host: 'osv.dev' },
];

/** CVE, GitHub advisory, or another tracker's id (for example GO-, PYSEC-, RUSTSEC- or DSA-). */
const WEAKNESS_ID = /^(CVE-\d{4}-\d{4,7}|GHSA(-[23456789cfghjmpqrvwx]{4}){3}|[A-Z][A-Z0-9]{1,15}-[A-Za-z0-9.:_-]{1,48})$/;
const SHORT_HEX = /^[0-9a-f]{12}$/;
const PACKAGE_TYPE = /^[A-Za-z0-9][A-Za-z0-9._+-]{0,31}$/;
const INSTANT = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d{1,9})?)?(Z|[+-]\d{2}:\d{2})$/;
/** Control and bidirectional formatting characters are never plain text. */
const NOT_PLAIN = /[\u0000-\u001f\u007f-\u009f‎‏‪-‮⁦-⁩]/;

export interface SecurityFinding {
  service: RescanTarget; id: string; severity: 'Critical' | 'High'; package: string; packageType: string
  installed: string; fixedIn: string[]; fixState: FixState; reasonCode: string; advisoryUrl: string | null
}

export type SecurityFindingsResponse = Section<{
  generatedAt: string; status: 'clean' | 'findings' | 'incomplete'; stale: boolean
  grypeDbBuilt: string | null; approvalsExpireAt: string | null
  counts: { scanned: number; notScanned: number; high: number; critical: number }
  services: Array<{ service: RescanTarget; scanned: boolean; notScannedCode: string | null; revision: string | null }>
  findings: SecurityFinding[]
  truncated: boolean; totalFindings: number
}>;

type Findings = SecurityFindingsResponse extends Section<infer Data> ? Data : never;

/**
 * GET /admin/operations/security-findings: the daily image rescan's latest findings, from the private report it saves
 * in AWS (S3 reports/latest.json, written by the rescan's write-only role; identity-api may read that one object).
 * The only admin answer with a row per finding: the service, the weakness id, its severity, the package, the
 * installed and fixed versions and why no review covers it, as fixed codes. Never a digest, image or registry name,
 * ARN, bucket or raw tool text, and no patient data. The report is checked strictly; one row out of shape makes the
 * whole list INVALID_REPORT (security data is never dropped quietly). Kept for 5 minutes once read.
 */
@Injectable()
export class SecurityFindingsService {
  private readonly cache = new TtlCache<SecurityFindingsResponse>(FINDINGS_TTL_MS);

  constructor(private readonly aws: OperationsAwsClients) {}

  async findings(): Promise<SecurityFindingsResponse> {
    const reading = await this.cache.get('security-findings', () => section((signal) => this.read(signal), CARD_DEADLINE_MS));
    if (reading.state === 'unavailable') this.cache.clear();
    return reading;
  }

  private async read(signal: AbortSignal): Promise<Findings> {
    const environment = getEnvironment();
    const account = await this.aws.account(signal);
    const region = this.aws.region();
    if (!environment.OPS_HEALTH_RESCAN_REPORT_BUCKET && !region) throw new SectionUnavailable('NOT_CONFIGURED');
    const bucket = environment.OPS_HEALTH_RESCAN_REPORT_BUCKET ?? `hid-production-rescan-reports-${account}-${region}`;
    const object = await this.aws.s3.send(new GetObjectCommand({ Bucket: bucket, Key: environment.OPS_HEALTH_RESCAN_REPORT_KEY,
      ExpectedBucketOwner: account }), { abortSignal: signal });
    // S3 always sends the length. Without it the body is not read, so an object of any size is never loaded whole; the
    // unread body (a socket stream) is destroyed, so the connection is not held until the SDK times it out.
    const length = object.ContentLength;
    if (typeof length !== 'number' || !Number.isSafeInteger(length) || length < 0 || length > REPORT_MAX_BYTES) {
      discard(object.Body);
      throw invalid();
    }
    const text = await object.Body?.transformToString?.();
    if (typeof text !== 'string' || Buffer.byteLength(text) > REPORT_MAX_BYTES) throw invalid();
    let report: unknown;
    try { report = JSON.parse(text); } catch { throw invalid(); }
    return parseReport(report, new Date());
  }
}

const invalid = () => new SectionUnavailable('INVALID_REPORT');

/** Closes a response body that will not be read (a stream with destroy(), as the SDK answers in Node); never throws. */
function discard(body: unknown): void {
  try { (body as { destroy?: () => void } | null | undefined)?.destroy?.(); } catch { /* already closed */ }
}

/** The report as the admin page reads it, or INVALID_REPORT when anything in it is out of shape. */
export function parseReport(value: unknown, now: Date): Findings {
  const report = record(value);
  if (report.schema !== REPORT_SCHEMA) throw invalid();
  const status = report.status;
  if (status !== 'clean' && status !== 'findings' && status !== 'incomplete') throw invalid();
  const generatedAt = instant(report.generatedAt);
  const grypeDbBuilt = report.grypeDbBuilt === null || report.grypeDbBuilt === undefined ? null : instant(report.grypeDbBuilt);
  let approvalsExpireAt: string | null = null;
  if (report.approvalsExpireAt !== null && report.approvalsExpireAt !== undefined) {
    approvalsExpireAt = approvalsDay(report.approvalsExpireAt);
    if (approvalsExpireAt === null) throw invalid();
  }
  const countsRecord = record(report.counts);
  const counts = { scanned: count(countsRecord.scanned), notScanned: count(countsRecord.notScanned), high: count(countsRecord.high),
    critical: count(countsRecord.critical) };
  if (!Array.isArray(report.services) || report.services.length > 100) throw invalid();
  const services = report.services.map(serviceRow);
  if (!Array.isArray(report.findings) || typeof report.truncated !== 'boolean') throw invalid();
  const findings = report.findings.map(findingRow).sort(byPriority);
  const totalFindings = count(report.totalFindings);
  if (totalFindings < findings.length) throw invalid();
  return {
    generatedAt, status, stale: now.getTime() - Date.parse(generatedAt) > RESCAN_MISSED_AFTER_MS, grypeDbBuilt, approvalsExpireAt,
    counts, services, findings: findings.slice(0, FINDINGS_MAX_ROWS),
    truncated: report.truncated || findings.length > FINDINGS_MAX_ROWS, totalFindings,
  };
}

function serviceRow(value: unknown): Findings['services'][number] {
  const row = record(value);
  const service = target(row.service);
  if (row.assessedAs !== null && row.assessedAs !== undefined) target(row.assessedAs);
  if (typeof row.scanned !== 'boolean') throw invalid();
  if (row.digestPrefix !== null && row.digestPrefix !== undefined && !(typeof row.digestPrefix === 'string'
    && SHORT_HEX.test(row.digestPrefix))) throw invalid();
  if (row.rawHighCritical !== undefined) count(row.rawHighCritical);
  const revision = row.revision === null || row.revision === undefined ? null : row.revision;
  if (revision !== null && !(typeof revision === 'string' && SHORT_HEX.test(revision))) throw invalid();
  return { service, scanned: row.scanned, notScannedCode: row.notScannedCode === null || row.notScannedCode === undefined
    ? null : known<string>(row.notScannedCode, NOT_SCANNED_CODES, 'UNKNOWN'), revision };
}

function findingRow(value: unknown): SecurityFinding {
  const row = record(value);
  const service = target(row.service);
  if (typeof row.id !== 'string' || !WEAKNESS_ID.test(row.id)) throw invalid();
  if (row.severity !== 'Critical' && row.severity !== 'High') throw invalid();
  if (typeof row.packageType !== 'string' || !PACKAGE_TYPE.test(row.packageType)) throw invalid();
  if (!Array.isArray(row.fixedIn) || row.fixedIn.length > 10) throw invalid();
  return {
    service, id: row.id, severity: row.severity, package: plain(row.package, 214), packageType: row.packageType,
    installed: plain(row.installed, 128), fixedIn: row.fixedIn.map((version) => plain(version, 128)),
    fixState: known(row.fixState, FIX_STATES, 'unknown'), reasonCode: known<string>(row.reasonCode, REASON_CODES, 'UNKNOWN'),
    advisoryUrl: advisoryUrl(row.advisoryUrl),
  };
}

/** Critical before High, then by service, then by id (code-point order, so the same on every server). */
function byPriority(a: SecurityFinding, b: SecurityFinding): number {
  if (a.severity !== b.severity) return a.severity === 'Critical' ? -1 : 1;
  if (a.service !== b.service) return a.service < b.service ? -1 : 1;
  return a.id < b.id ? -1 : a.id > b.id ? 1 : 0;
}

/** An https link on one of the advisory sites, or null. */
export function advisoryUrl(value: unknown): string | null {
  if (typeof value !== 'string' || value.length > 2048) return null;
  let url: URL;
  try { url = new URL(value); } catch { return null; }
  if (url.protocol !== 'https:' || url.username || url.password || url.port) return null;
  const site = ADVISORY_SITES.find((candidate) => candidate.host === url.hostname);
  if (!site || (site.path && url.pathname !== site.path && !url.pathname.startsWith(`${site.path}/`))) return null;
  return url.toString();
}

function record(value: unknown): Record<string, unknown> {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) throw invalid();
  return value as Record<string, unknown>;
}

function count(value: unknown): number {
  if (!Number.isSafeInteger(value) || (value as number) < 0) throw invalid();
  return value as number;
}

function instant(value: unknown): string {
  if (typeof value !== 'string' || !INSTANT.test(value)) throw invalid();
  const at = Date.parse(value);
  if (Number.isNaN(at)) throw invalid();
  return new Date(at).toISOString();
}

function target(value: unknown): RescanTarget {
  if (typeof value !== 'string' || !(RESCAN_TARGETS as readonly string[]).includes(value)) throw invalid();
  return value as RescanTarget;
}

function plain(value: unknown, max: number): string {
  if (typeof value !== 'string' || value.length === 0 || value.length > max || value.trim() !== value || NOT_PLAIN.test(value)) {
    throw invalid();
  }
  return value;
}

/** One of the listed codes, or the fallback for any other string; never the unknown text itself. */
function known<Code extends string>(value: unknown, codes: readonly Code[], fallback: Code): Code {
  if (typeof value !== 'string') throw invalid();
  return (codes as readonly string[]).includes(value) ? value as Code : fallback;
}

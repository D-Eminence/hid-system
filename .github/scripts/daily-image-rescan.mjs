// Daily rescan of the image digests live in production for newly published
// vulnerabilities. Amazon Inspector ECR scanning is off by owner decision of
// 2 December 2026; this is its replacement for images already released.
//
// Every image is judged by the release gate's own rules, so a result here is the
// result the gate would give that image today: the same pinned Grype (installed by
// scripts/install-production-scanners.mjs), the same SPDX SBOM and --distro, the
// committed gateway OpenVEX checked by assertGatewayVex, and the committed
// production runtime assessment applied by scripts/assess-production-runtime.py.
// The gate stops at the first refusal; this lists every High or Critical match
// that no approved statement covers, with the reason.
//
// The repository is public. The findings (component, CVE, package, version) go
// only into report.md, the evidence files and the findings record. Detail leaves the
// runner only to the private AWS report store (write-only role) and, encrypted for the
// recipient certificate in DAILY_RESCAN_REPORT_CERT, to the run's artifact. The run
// summary and the tracking issue carry the status alone (publicSummary, renderPublic).
// The counts of uncovered High and Critical findings go only to AWS (status-record,
// findings-record), never to a job output, the run summary or the log.
//
// Modes:
//   scan <live-images.json> <dir>   pull, scan and judge each image (no AWS credentials)
//   finalize <dir>                  record the outcome, including a run that failed early,
//                                   in results.json and the private report.md
//   publish <dir>                   the public status: run summary and job outputs
//   issue                           open, update or close the one tracking issue (PUBLIC_SUMMARY)
//   status-record <dir> <file>      the counts-only status for SSM STATUS_PARAMETER, from
//                                   results.json and the approval expiries in security/;
//                                   written to <file> only, never logged (the workflow puts the
//                                   heartbeat only for HEARTBEAT_STATUSES)
//   findings-record <dir> <file>    the admin-shaped findings (FINDINGS_SCHEMA) for the private
//                                   AWS report store, from results.json; written to <file>
//                                   only, never logged
import { execFileSync } from 'node:child_process';
import { createHmac } from 'node:crypto';
import { appendFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { assertGatewayVex, gatewayVexPath, runtimePolicyPath } from '../../scripts/production-backend-build.mjs';

export const ISSUE_TITLE = 'Daily image rescan: new findings';
export const ISSUE_LABEL = 'security';
const BOT = 'github-actions[bot]';
const SEVERE = new Set(['High', 'Critical']);
const IMAGE = /^659225405023\.dkr\.ecr\.eu-west-1\.amazonaws\.com\/staging\/hid\/[a-z0-9-]+@sha256:[a-f0-9]{64}$/;
const NAME = /^[a-z][a-z0-9-]+$/;
// The Grype version the release gate pins, read from its installer so the two cannot drift.
export const GRYPE_VERSION = readFileSync(join(dirname(fileURLToPath(import.meta.url)), '../../scripts/install-production-scanners.mjs'), 'utf8')
  .match(/name:'grype',version:'([0-9.]+)'/)?.[1];
if (!GRYPE_VERSION) throw Error('The release gate\'s pinned Grype version could not be read');
const severe = list => (list ?? []).filter(m => SEVERE.has(m?.vulnerability?.severity));
const key = m => [m.vulnerability.id, m.artifact.name, m.artifact.version, m.artifact.purl].join('\n');

// The completeness half of the gate's assertScan, plus the pinned version: a report
// that is not this is an error for the image (so the rescan is incomplete), never clean.
export function assertCompleteReport(report, version = GRYPE_VERSION) {
  if (!Array.isArray(report?.matches) || !report.distro?.name || !report.distro?.version)
    throw Error('Complete Grype report with OS distribution required');
  if (report.descriptor?.version !== version)
    throw Error(`Grype ${version} report required, got ${report.descriptor?.version ?? 'no version'}`);
  return report;
}

// Why a finding is not covered, as a fixed code for the findings record (the admin page
// shows words for it); the reason text beside it stays in report.md for the owner.
export const REASON_CODES = ['CRITICAL_NOT_ADMITTED', 'NOT_ASSESSED', 'ASSESSMENT_EXPIRED', 'ASSESSMENT_REFUSED',
  'VEX_NOT_APPLIED', 'GATEWAY_VEX_MISSING', 'GATEWAY_VEX_UNUSABLE', 'VEX_NOT_APPROVED', 'VEX_REFUSED'];

export function finding(m, code, reason) {
  return { id: m.vulnerability.id, severity: m.vulnerability.severity, package: m.artifact.name,
    version: m.artifact.version, type: m.artifact.type, purl: m.artifact.purl,
    fix_state: m.vulnerability.fix?.state ?? null, fix_versions: m.vulnerability.fix?.versions ?? [],
    namespace: m.vulnerability.namespace ?? null, url: m.vulnerability.dataSource ?? null, code, reason };
}

// The per-finding half of scripts/assess-staging-runtime.py assess(), which the
// production gate runs: exact CVE, package and version, never Critical, no entry
// still awaiting owner approval, and a per-finding expires_at that must be
// timezone-aware and still in the future.
// { code, reason }, or null when the assessment may cover the finding.
function gap(m, policy, now) {
  if (m.vulnerability.severity === 'Critical')
    return { code: 'CRITICAL_NOT_ADMITTED', reason: 'Critical: the release gate admits no Critical finding' };
  const entry = (policy?.findings ?? []).find(f => f.id === m.vulnerability.id
    && f.packages?.includes(m.artifact.name) && f.versions?.[m.artifact.name] === m.artifact.version);
  if (!entry) return { code: 'NOT_ASSESSED', reason: 'no approved assessment for this CVE, package and version' };
  if (String(entry.rationale ?? '').includes('PENDING OWNER APPROVAL'))
    return { code: 'NOT_ASSESSED', reason: 'its assessment awaits owner approval' };
  if ('expires_at' in entry && !(typeof entry.expires_at === 'string'
    && /(Z|[+-]\d{2}:\d{2})$/.test(entry.expires_at) && now < Date.parse(entry.expires_at)))
    return { code: 'ASSESSMENT_EXPIRED', reason: `its approved assessment expired at ${entry.expires_at}` };
  return null;
}
export const assessmentGap = (m, policy, now = Date.now()) => gap(m, policy, now)?.reason ?? null;

// Gateway: the committed OpenVEX only, under assertGatewayVex (expiry, reviewed
// gateway files unchanged, exact purls, status Grype itself applied).
export function judgeGateway({ raw, vexed, vex, assertVex = assertGatewayVex, now = Date.now() }) {
  const found = severe(raw.matches);
  if (!found.length) return [];
  if (!vex) return found.map(m => finding(m, 'GATEWAY_VEX_MISSING', 'no gateway OpenVEX is committed'));
  try { assertVex([], vex, now); }
  catch (error) { return found.map(m => finding(m, 'GATEWAY_VEX_UNUSABLE', `the gateway OpenVEX is not usable: ${error.message}`)); }
  const uncovered = severe(vexed.matches).map(m => finding(m, 'VEX_NOT_APPROVED', 'no approved OpenVEX statement'));
  for (const m of severe(vexed.ignoredMatches)) {
    try { assertVex([m], vex, now); }
    catch (error) { uncovered.push(finding(m, 'VEX_REFUSED', `suppressed in a way the release gate refuses: ${error.message}`)); }
  }
  return uncovered;
}

// Every other image: security/production-runtime-assessment.json. The findings it
// lists are assessed by the real assessment script (policy window, exact native
// binary inventory, forbidden imports), then Grype must apply the generated VEX.
// Only the script's own refusal (error.refusal: its RuntimeError) makes them
// findings; any other failure there or in the VEX rescan (Docker, disk, Grype) is
// thrown, so the image is not scanned and the rescan is incomplete.
export function judgeAssessed({ raw, policy, assess, rescanWithVex, now = Date.now() }) {
  const uncovered = [], candidates = [];
  for (const m of severe(raw.matches)) {
    const why = gap(m, policy, now);
    if (why) uncovered.push(finding(m, why.code, why.reason)); else candidates.push(m);
  }
  if (!candidates.length) return uncovered;
  let assessment;
  try { assessment = assess({ ...raw, matches: candidates }); }
  catch (error) {
    if (!error?.refusal) throw error;
    const reason = `the runtime assessment refused this image: ${error.message}`;
    return [...uncovered, ...candidates.map(m => finding(m, 'ASSESSMENT_REFUSED', reason))];
  }
  const vexed = rescanWithVex();
  const reviewed = new Set((assessment.reviewed_not_affected ?? []).map(r => [r.id, r.package, r.version, r.purl].join('\n')));
  const suppressed = new Set(severe(vexed.ignoredMatches)
    .filter(m => m.appliedIgnoreRules?.some(r => r.namespace === 'vex' && r['vex-status'] === 'not_affected')).map(key));
  for (const m of candidates)
    if (!reviewed.has(key(m)) || !suppressed.has(key(m))) uncovered.push(finding(m, 'VEX_NOT_APPLIED', 'the assessment VEX was not applied to this match'));
  return uncovered;
}

export function overallStatus(results) {
  if (results.errors?.length || results.images?.some(i => i.error)) return 'incomplete';
  return results.images?.some(i => i.uncovered?.length) ? 'findings' : 'clean';
}

const findingRows = results => [...new Set((results.images ?? [])
  .flatMap(i => (i.uncovered ?? []).map(f => `${i.component} ${f.id} ${f.package} ${f.version}`)))].sort();

// Keyed with the DAILY_RESCAN_FINDINGS_KEY secret, so the public issue can tell
// that the findings changed without letting anyone confirm a guessed list.
// Without the key it is null and only a change of status is noticed.
export function findingsMac(results, key) {
  if (!key) return null;
  return createHmac('sha256', key).update(findingRows(results).join('\n')).digest('hex').slice(0, 16);
}

const cell = value => String(value ?? '').replace(/[|\r\n]+/g, ' ').replace(/[<>]/g, '').slice(0, 300);

// What the checked images are, in words, so a clean result never claims more.
export const COVERAGE = 'the twelve service images and the migration image that the release index '
  + '(production/current.json) recorded at the last verified deployment, and the workload-token-agent sidecar '
  + 'image that production.tfvars on dev pins';

// The private report: every uncovered finding with its reason. Kept only in the private AWS
// report store and the run's encrypted artifact, never published.
export function renderReport(results, { limit = 60000 } = {}) {
  const status = overallStatus(results);
  const lines = [
    status === 'clean' ? `Every image checked passes the release gate's High/Critical rules today. Checked: ${COVERAGE}.`
      : status === 'findings' ? 'These High or Critical findings in images running in production are not covered by an approved OpenVEX statement or runtime assessment. The release gate would refuse these images today.'
        : '**The rescan did not complete, so it gives no assurance for the images it could not check.**',
    '', `Run: ${results.run_url ?? 'unknown'}  `,
    `Checked: ${results.generated_at ?? 'unknown'}  `,
    `Release index: ${results.index?.key ?? 'production/current.json'} version ${cell(results.index?.version_id ?? 'not read')}, release ${cell(results.index?.backend_release ?? 'unknown')}  `,
    `Rules: OpenVEX, runtime assessment and gateway files at release-branch revision ${cell(results.rules_revision ?? 'unknown')}  `,
    `Scanner: Grype ${cell(results.grype_version ?? 'unknown')}, database built ${cell(results.grype_db_built ?? 'unknown')}`, ''];
  for (const error of results.errors ?? []) lines.push(`- Could not run: ${cell(error)}`);
  const failed = (results.images ?? []).filter(i => i.error);
  for (const image of failed) lines.push(`- Not scanned: ${cell(image.component)} ${cell(image.digest)}: ${cell(image.error)}`);
  if ((results.errors ?? []).length || failed.length) lines.push('');
  const rows = (results.images ?? []).flatMap(i => (i.uncovered ?? []).map(f => ({ ...f, component: i.component, digest: i.digest })));
  if (rows.length) {
    lines.push('| Component | Vulnerability | Severity | Package | Installed | Fixed in | Why not covered |', '| --- | --- | --- | --- | --- | --- | --- |');
    let omitted = 0;
    for (const f of rows) {
      const line = `| ${cell(f.component)} | ${f.url ? `[${cell(f.id)}](${cell(f.url)})` : cell(f.id)} | ${cell(f.severity)} | ${cell(f.package)} (${cell(f.type)}) | ${cell(f.version)} | ${cell(f.fix_versions.join(', ') || f.fix_state)} | ${cell(f.reason)} |`;
      if (lines.join('\n').length + line.length > limit) { omitted += 1; continue; }
      lines.push(line);
    }
    if (omitted) lines.push('', `${omitted} more rows are in the run's daily-image-rescan artifact.`);
    lines.push('');
  }
  const scanned = (results.images ?? []).filter(i => !i.error);
  if (scanned.length) {
    lines.push('Scanned (image digest, the revision it was built from):');
    for (const i of scanned)
      lines.push(`- ${cell(i.component)}: ${cell(i.digest?.slice(7, 19))}, revision ${cell(i.revision?.slice(0, 12))}`
        + (i.pinned_by ? `, pinned by ${cell(i.pinned_by)}` : ''));
    lines.push('');
  }
  lines.push('The rules come from the release branch, not from the image\'s own revision. When the branch has moved ahead '
    + 'of production, a reason such as "Gateway changed since its OpenVEX was reviewed" or "Native binary inventory changed" '
    + 'can mean drift (compare the revisions above) rather than a new vulnerability. It still means the gate would refuse that image today.', '');
  lines.push('To clear a finding, ship a fixed image through Production backend candidates, or add a reviewed statement to `security/gateway-runtime.vex.json` or `security/production-runtime-assessment.json` with owner approval. See docs/STAGING_BACKEND_BUILDS.md, "Daily rescan of live production images".');
  return lines.join('\n');
}

// Uncovered findings of one severity across every image, each component, CVE,
// package and version once. A number only: it never says which. It goes into the
// AWS status record only, never into publicSummary (the public run).
export function severityCount(results, severity) {
  const images = Array.isArray(results?.images) ? results.images : [];
  return new Set(images.flatMap(i => (Array.isArray(i?.uncovered) ? i.uncovered : []).filter(f => f?.severity === severity)
    .map(f => [i.component, f.id, f.package, f.version].join('\n')))).size;
}

// Why an image was not scanned, in the public run summary, issue and log: a fixed reason,
// never the tool's own error text (a Docker, Python or Grype message can carry image
// references, paths or package names). The raw text stays in the private report. Each
// reason has a fixed code for the findings record.
const PUBLIC_REASONS = [
  [/^ECR refused the pull/, 'ECR_PULL_REFUSED', 'ECR refused the pull (the release-read role needs ecr:BatchGetImage and ecr:GetDownloadUrlForLayer)'],
  [/manifest (for \S+ )?(not found|unknown)|not found: manifest/i, 'IMAGE_NOT_FOUND', 'the image was not found in ECR'],
  [/^Not a digest-pinned production image$/, 'NOT_DIGEST_PINNED', 'not a digest-pinned production image'],
  [/^Not the Linux ARM64 image the gate assessed$/, 'NOT_ARM64', 'not the Linux ARM64 image the gate assessed'],
  [/^Image has no source revision label$/, 'NO_REVISION_LABEL', 'the image has no source revision label'],
  [/^Exact image distribution cannot be established$/, 'DISTRO_UNKNOWN', 'the image distribution could not be established'],
  [/^(Complete Grype report with OS distribution required|Grype \S+ report required)/, 'GRYPE_INCOMPLETE', 'the Grype report was incomplete or not from the pinned Grype'],
  [/no space left on device/i, 'RUNNER_DISK_FULL', 'the runner ran out of disk space'],
];
const publicEntry = error => { const text = String(error ?? ''); return PUBLIC_REASONS.find(([pattern]) => pattern.test(text)); };
export function publicReason(error) {
  return publicEntry(error)?.[2] ?? 'the scan failed (the reason is in the encrypted report)';
}
// The same reason as a code, for the findings record's services.
export const notScannedCode = error => publicEntry(error)?.[1] ?? 'SCAN_FAILED';

// The public log line for one image: whether it was scanned, and if not, the fixed reason.
export const progressLine = image => `${image.component}: ${image.error ? `not scanned: ${publicReason(image.error)}` : 'scanned'}`;

// The public status: no component-level findings, CVEs, packages, versions or digests.
export function publicSummary(results, { detail = 'withheld', key = null, artifact = null } = {}) {
  return { status: overallStatus(results), run_url: results.run_url ?? null, generated_at: results.generated_at ?? null,
    grype_version: results.grype_version ?? null, grype_db_built: results.grype_db_built ?? null,
    scanned: (results.images ?? []).filter(i => !i.error).map(i => i.component),
    not_scanned: (results.images ?? []).filter(i => i.error).map(i => ({ component: i.component, reason: publicReason(i.error) })),
    errors: results.errors ?? [], detail, artifact, findings_mac: findingsMac(results, key) };
}

// --- The status record the admin System health page reads (AWS SSM) -----------

// Written by the rescan job, after publish, through the status-writer role in repository
// variable RESCAN_STATUS_ROLE_ARN (write-only: this record, the heartbeat and the private
// findings report). Counts and dates only: no image names, digests, CVEs or
// reasons. Built from results.json in that job, so the counts never reach a job output.
export const STATUS_PARAMETER = '/hid/production/ops/daily-image-rescan';
export const STATUS_METRIC = { namespace: 'HID/Ops', name: 'DailyImageRescanCompleted' };
// The heartbeat means a completed rescan: put only for these record statuses, never for incomplete.
export const HEARTBEAT_STATUSES = ['clean', 'findings'];
const RECORD_STATUSES = new Set(['clean', 'findings', 'incomplete']);
const REPO = join(dirname(fileURLToPath(import.meta.url)), '../..');
export const APPROVAL_FILES = { assessment: 'security/production-runtime-assessment.json',
  vex: 'security/gateway-runtime.vex.json', audit: 'security/npm-audit-exceptions.json' };

// The earliest expiry among the approvals the release gates enforce that are still in
// force at `now` (the run's generatedAt), so the admin page can warn before the gate
// starts refusing:
// - the production runtime assessment's expires_at (the gate refuses every assessed
//   image after it) and, while it is in force, each finding's own timezone-aware expires_at;
// - the gateway OpenVEX hid_expires_at;
// - each npm audit exception's expires_at (00:00 UTC that day).
// An approval already lapsed, or with a missing or unreadable expiry, approves nothing
// and is left out, so a lapsed one never pins the date to the past: the rescan reports
// the findings it no longer covers, and an expired npm exception fails the audit. An
// absent or unreadable file is skipped. Null when no approval is in force.
export function approvalsExpireAt({ root = REPO, now = Date.now(), read = file => readFileSync(join(root, file), 'utf8') } = {}) {
  const load = file => { try { return JSON.parse(read(file)); } catch { return null; } };
  const list = value => (Array.isArray(value) ? value : []).filter(e => e && typeof e === 'object');
  // A time still ahead, or null. zoned: the gate's assessment needs an explicit offset.
  const ahead = (value, zoned = false) => {
    if (typeof value !== 'string' || (zoned && !/(Z|[+-]\d{2}:\d{2})$/.test(value))) return null;
    const t = Date.parse(value);
    return Number.isFinite(t) && t > now ? t : null;
  };
  const times = [];
  const assessment = load(APPROVAL_FILES.assessment);
  const assessmentEnds = ahead(assessment?.expires_at, true);
  if (assessmentEnds !== null) {
    times.push(assessmentEnds);
    for (const f of list(assessment.findings)) if ('expires_at' in f) times.push(ahead(f.expires_at, true));
  }
  times.push(ahead(load(APPROVAL_FILES.vex)?.hid_expires_at));
  for (const e of list(load(APPROVAL_FILES.audit)?.exceptions))
    times.push(/^\d{4}-\d{2}-\d{2}$/.test(e.expires_at ?? '') ? ahead(`${e.expires_at}T00:00:00Z`) : null);
  const inForce = times.filter(t => t !== null);
  return inForce.length ? new Date(Math.min(...inForce)).toISOString() : null;
}

const isoOrNull = value => { const t = Date.parse(value); return typeof value === 'string' && Number.isFinite(t) ? new Date(t).toISOString() : null; };

// Exactly the fields of the SSM contract, built from results.json (finalize); nothing
// else passes. No results (finalize did not write them) is an incomplete run, timed now.
export function statusRecord(results, { approvalsExpireAt: expires = null, now = Date.now() } = {}) {
  const r = results && typeof results === 'object' && !Array.isArray(results) ? results
    : { images: [], errors: ['the rescan produced no results'] };
  const images = Array.isArray(r.images) ? r.images.filter(i => i && typeof i === 'object') : [];
  // The same status the public summary gives; results without an image list give no assurance.
  const status = Array.isArray(r.images) ? overallStatus({ errors: r.errors, images }) : 'incomplete';
  return { status: RECORD_STATUSES.has(status) ? status : 'incomplete',
    generatedAt: isoOrNull(r.generated_at) ?? new Date(now).toISOString(),
    scannedCount: images.filter(i => !i.error).length, notScannedCount: images.filter(i => i.error).length,
    // The record carries the approval expiry as a day (YYYY-MM-DD), as the status contract says; the instant stays in
    // approvalsExpireAt() for the summary.
    grypeDbBuilt: isoOrNull(r.grype_db_built), approvalsExpireAt: isoOrNull(expires)?.slice(0, 10) ?? null,
    findingsHigh: severityCount({ images }, 'High'), findingsCritical: severityCount({ images }, 'Critical') };
}

// The record status-record mode (or, with build: findingsRecord, findings-record mode) writes:
// the approvals counted are those in force at the record's generatedAt (the run's start, or
// now when there are no results).
export function recordFor(results, { now = Date.now(), expiries = approvalsExpireAt, build = statusRecord, ...options } = {}) {
  const at = isoOrNull(results && typeof results === 'object' && !Array.isArray(results) ? results.generated_at : null);
  const generated = at ? Date.parse(at) : now;
  return build(results, { ...options, approvalsExpireAt: expiries({ now: generated }), now: generated });
}

// --- The findings record: the private AWS report store and the admin page --------

// Written by the rescan job to the private report bucket in repository variable
// RESCAN_REPORT_BUCKET (reports/daily/<date>/<run>-<attempt>/findings.json, and the same
// bytes as reports/latest.json, the only object identity-api may read), through the
// status-writer role, which may write there but not read. Admin-shaped: the uncovered
// findings with fixed codes for why, never the tools' text, image references, full
// digests, purls or task definitions; those stay in report.md and the evidence tarball.
export const FINDINGS_SCHEMA = 'hid.daily-image-rescan-findings/v1';
export const FINDINGS_ROW_LIMIT = 1000;
export const FINDINGS_BYTE_LIMIT = 1000000;
// Advisory links the admin page may open: https on these hosts (and path prefixes) only.
export const ADVISORY_HOSTS = { 'nvd.nist.gov': '/', 'github.com': '/advisories/', 'security-tracker.debian.org': '/',
  'ubuntu.com': '/security/', 'security.alpinelinux.org': '/', 'osv.dev': '/' };
const FIX_STATES = new Set(['fixed', 'not-fixed', 'wont-fix']);

export function advisoryUrl(value) {
  if (typeof value !== 'string' || value.length > 512) return null;
  let url;
  try { url = new URL(value); } catch { return null; }
  const prefix = Object.hasOwn(ADVISORY_HOSTS, url.hostname) ? ADVISORY_HOSTS[url.hostname] : null;
  if (url.protocol !== 'https:' || url.username || url.password || url.port || prefix === null || !url.pathname.startsWith(prefix)) return null;
  return url.href;
}

// Plain text of at most max characters, or null: control and bidirectional formatting
// characters become spaces, then the ends are trimmed, as identity-api requires.
const NOT_PLAIN = /[\u0000-\u001f\u007f-\u009f\u200e\u200f\u202a-\u202e\u2066-\u2069]+/g;
const plain = (value, max) => (typeof value === 'string' ? value.replace(NOT_PLAIN, ' ').slice(0, max).trim() || null : null);
// What identity-api accepts as a finding's id and package type (security-findings.service.ts).
const WEAKNESS_ID = /^(CVE-\d{4}-\d{4,7}|GHSA(-[23456789cfghjmpqrvwx]{4}){3}|[A-Z][A-Z0-9]{1,15}-[A-Za-z0-9.:_-]{1,48})$/;
const PACKAGE_TYPE = /^[A-Za-z0-9][A-Za-z0-9._+-]{0,31}$/;
const hexPrefix = (value, pattern) => (typeof value === 'string' && pattern.test(value) ? value.match(pattern)[1].slice(0, 12) : null);
const count = value => (Number.isSafeInteger(value) && value >= 0 ? value : null);

export function findingsRecord(results, { runId = null, runAttempt = null, approvalsExpireAt: expires = null, now = Date.now() } = {}) {
  // Status, run time, counts and approval expiry are the status record's own, so the two agree.
  const record = statusRecord(results, { approvalsExpireAt: expires, now });
  const r = results && typeof results === 'object' && !Array.isArray(results) ? results : {};
  const images = Array.isArray(r.images) ? r.images.filter(i => i && typeof i === 'object') : [];
  // identity-api refuses the whole record for one unreadable row, so an image without a
  // well-formed name is left out of the lists (it is still in the counts and report.md).
  const named = images.filter(i => NAME.test(i.component ?? ''));
  const services = named.map(i => ({ service: i.component,
    assessedAs: NAME.test(i.assessed_as ?? '') && i.assessed_as !== i.component ? i.assessed_as : null,
    scanned: !i.error, notScannedCode: i.error ? notScannedCode(i.error) : null,
    revision: hexPrefix(i.revision, /^([a-f0-9]{40})$/), digestPrefix: hexPrefix(i.digest, /^sha256:([a-f0-9]{64})$/),
    rawHighCritical: i.error ? null : count(i.raw_high_critical) }));
  // Each component, CVE, package and version once, as the status record counts them.
  const seen = new Set(), rows = [];
  // Rows identity-api could not read (no id it recognises, no package or version) are left
  // out of the list but counted in totalFindings, so the page says the list is incomplete;
  // report.md lists them.
  let unreadable = 0;
  for (const i of images.filter(i => !i.error)) {
    for (const f of (Array.isArray(i.uncovered) ? i.uncovered : []).filter(f => SEVERE.has(f?.severity))) {
      const id = [i.component, f.id, f.package, f.version].join('\n');
      if (seen.has(id)) continue;
      seen.add(id);
      const row = { service: i.component, id: WEAKNESS_ID.test(f.id ?? '') ? f.id : null, severity: f.severity, package: plain(f.package, 214),
        packageType: PACKAGE_TYPE.test(f.type ?? '') ? f.type : 'unknown', installed: plain(f.version, 128),
        fixState: FIX_STATES.has(f.fix_state) ? f.fix_state : 'unknown',
        fixedIn: (Array.isArray(f.fix_versions) ? f.fix_versions : []).map(v => plain(v, 128)).filter(Boolean).slice(0, 10),
        reasonCode: REASON_CODES.includes(f.code) ? f.code : 'UNKNOWN', advisoryUrl: advisoryUrl(f.url) };
      if (NAME.test(row.service ?? '') && row.id && row.package && row.installed) rows.push(row);
      else unreadable += 1;
    }
  }
  const order = { Critical: 0, High: 1 };
  const by = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
  rows.sort((a, b) => order[a.severity] - order[b.severity] || by(a.service, b.service) || by(a.id ?? '', b.id ?? '')
    || by(a.package ?? '', b.package ?? '') || by(a.installed ?? '', b.installed ?? ''));
  const out = { schema: FINDINGS_SCHEMA, generatedAt: record.generatedAt,
    runId: /^\d{1,20}$/.test(String(runId ?? '')) ? String(runId) : null,
    runAttempt: /^\d{1,6}$/.test(String(runAttempt ?? '')) && Number(runAttempt) > 0 ? Number(runAttempt) : null,
    status: record.status, grypeVersion: /^\d+\.\d+\.\d+$/.test(r.grype_version ?? '') ? r.grype_version : null,
    grypeDbBuilt: record.grypeDbBuilt, rulesRevision: /^[a-f0-9]{40}$/.test(r.rules_revision ?? '') ? r.rules_revision : null,
    backendRelease: /^[A-Za-z0-9._:-]{1,64}$/.test(r.index?.backend_release ?? '') ? r.index.backend_release : null,
    approvalsExpireAt: record.approvalsExpireAt,
    counts: { scanned: record.scannedCount, notScanned: record.notScannedCount, high: record.findingsHigh, critical: record.findingsCritical },
    services, findings: [], truncated: false, totalFindings: rows.length + unreadable };
  // At most FINDINGS_ROW_LIMIT rows and FINDINGS_BYTE_LIMIT bytes, Critical first; the rest are in report.md.
  let size = Buffer.byteLength(JSON.stringify({ ...out, truncated: true }));
  for (const row of rows.slice(0, FINDINGS_ROW_LIMIT)) {
    size += Buffer.byteLength(JSON.stringify(row)) + 1;
    if (size > FINDINGS_BYTE_LIMIT) break;
    out.findings.push(row);
  }
  out.truncated = out.findings.length < out.totalFindings;
  return out;
}

export const marker = summary => `<!-- daily-image-rescan status:${summary.status} findings:${summary.findings_mac ?? 'unkeyed'} -->`;

export function renderPublic(summary) {
  const { status } = summary;
  const lines = [marker(summary),
    status === 'clean' ? `No uncovered High or Critical finding in the images checked: ${COVERAGE}. An image changed in production outside a release since then, or a sidecar pin on dev not yet applied, is not seen; see the docs.`
      : status === 'findings' ? 'Images running in production have High or Critical findings that no approved OpenVEX statement or runtime assessment covers; the release gate would refuse them today. This repository is public, so the details are not shown here.'
        : '**The rescan did not complete, so it gives no assurance for the images it could not check.**',
    '', `Run: ${summary.run_url ?? 'unknown'}  `, `Checked: ${summary.generated_at ?? 'unknown'}  `,
    `Scanner: Grype ${cell(summary.grype_version ?? 'unknown')}, database built ${cell(summary.grype_db_built ?? 'unknown')}`, ''];
  for (const error of summary.errors ?? []) lines.push(`- Could not run: ${cell(error)}`);
  for (const image of summary.not_scanned ?? []) lines.push(`- Not scanned: ${cell(image.component)}: ${cell(image.reason)}`);
  if (summary.errors?.length || summary.not_scanned?.length) lines.push('');
  if (summary.scanned?.length) lines.push(`Scanned: ${summary.scanned.map(cell).join(', ')}.`, '');
  // Fixed wording: never the bucket, a key or an ARN.
  const store = 'the private findings report in AWS (admin System health page)';
  if (status !== 'clean') lines.push(summary.detail === 'encrypted'
    ? `Details: ${store}, once it is set up, and the run's encrypted artifact \`${cell(summary.artifact)}\`.`
    : summary.detail === 'failed' ? `Details: ${store}, once it is set up. Encrypting the run's copy failed; see the run.`
      : `Details: ${store}, once it is set up. The run keeps no encrypted copy, because no recipient certificate is set (repository variable DAILY_RESCAN_REPORT_CERT).`, '');
  lines.push('This issue closes itself when a complete rescan is clean. See docs/STAGING_BACKEND_BUILDS.md, "Daily rescan of live production images".');
  return lines.join('\n');
}

// --- Effects: Docker, Syft, Grype and the assessment script ---------------------

const run = (command, args, options = {}) =>
  (execFileSync(command, args, { encoding: 'utf8', maxBuffer: 1 << 30, stdio: ['ignore', 'pipe', 'pipe'], ...options }) ?? '').trim();
const failure = error => String(error?.stderr || error?.message || error).trim().split('\n').filter(Boolean).at(-1) ?? 'failed';

function readDistro(local, directory) {
  // As scripts/production-backend-build.mjs distro: the image's own os-release. -L and a
  // file per location, because Alpine's /etc/os-release is a relative symlink.
  const container = run('docker', ['create', local]);
  try {
    for (const [index, location] of ['/etc/os-release', '/usr/lib/os-release'].entries()) {
      try {
        const file = join(directory, `os-release.${index}`);
        run('docker', ['cp', '--follow-link', `${container}:${location}`, file]);
        const text = readFileSync(file, 'utf8');
        const id = text.match(/^ID=["']?([a-z0-9_-]+)/m)?.[1], version = text.match(/^VERSION_ID=["']?([0-9.]+)/m)?.[1];
        if (id && version) return `${id}:${version}`;
      } catch {}
    }
    throw Error('Exact image distribution cannot be established');
  } finally { run('docker', ['rm', container]); }
}

function grype(sbom, distro, output, vex) {
  // As the release gate, but without --fail-on: exit code 0 is required and the
  // High/Critical threshold is applied by judge*().
  const report = run('grype', [`sbom:${sbom}`, '--distro', distro, ...(vex ? ['--vex', vex] : []), '--output', 'json']);
  writeFileSync(output, report + '\n');
  return assertCompleteReport(JSON.parse(report));
}

// Scans an image already loaded under the gate's own local name, hid-ci/<component>:<revision>,
// which the Syft source, the raw scan and the assessment script all record and check.
export function scanLocal(component, local, revision, directory) {
  mkdirSync(directory, { recursive: true });
  const sbom = join(directory, 'sbom.spdx.json');
  run('syft', [`docker:${local}`, '--output', `spdx-json=${sbom}`]);
  const distro = readDistro(local, directory);
  const raw = grype(sbom, distro, join(directory, 'grype.raw.json'));
  let uncovered;
  if (component === 'gateway') {
    const vex = severe(raw.matches).length && existsSync(gatewayVexPath) ? JSON.parse(readFileSync(gatewayVexPath, 'utf8')) : null;
    const vexed = vex ? grype(sbom, distro, join(directory, 'grype.json'), gatewayVexPath) : null;
    uncovered = judgeGateway({ raw, vexed, vex });
  } else {
    const policy = JSON.parse(readFileSync(runtimePolicyPath(), 'utf8'));
    const assessed = join(directory, 'assessment');
    uncovered = judgeAssessed({ raw, policy,
      assess: candidates => {
        const file = join(directory, 'grype.assessed-input.json');
        writeFileSync(file, JSON.stringify(candidates));
        // The script binds the image to GITHUB_SHA; here that is the image's own source commit.
        try {
          run('python3', ['scripts/assess-production-runtime.py', component, local, file, assessed],
            { env: { ...process.env, GITHUB_SHA: revision } });
        } catch (error) {
          // Its policy refusals are RuntimeError; a Docker, disk or other failure is not.
          const last = failure(error);
          if (/^RuntimeError: /.test(last)) throw Object.assign(Error(last), { refusal: true });
          throw error;
        }
        return JSON.parse(readFileSync(join(assessed, 'runtime-assessment.json'), 'utf8'));
      },
      rescanWithVex: () => grype(sbom, distro, join(directory, 'grype.json'), join(assessed, 'runtime.vex.json')) });
  }
  return { distro, grype_version: raw.descriptor?.version ?? null, raw_high_critical: severe(raw.matches).length, uncovered };
}

// assess_as: the gate component whose rules apply, when it differs from the target's
// name (the workload-token-agent sidecar is an identity-api image).
export function scanImage(target, root) {
  const { component, image_uri: uri } = target;
  const as = target.assess_as ?? component;
  if (!NAME.test(component ?? '') || !NAME.test(as) || !IMAGE.test(uri ?? '')) throw Error('Not a digest-pinned production image');
  run('docker', ['pull', '--quiet', '--platform', 'linux/arm64', uri]);
  let local;
  try {
    const image = JSON.parse(run('docker', ['image', 'inspect', uri]))[0];
    if (image.Os !== 'linux' || image.Architecture !== 'arm64') throw Error('Not the Linux ARM64 image the gate assessed');
    const revision = image.Config?.Labels?.['org.opencontainers.image.revision'];
    if (!/^[a-f0-9]{40}$/.test(revision ?? '')) throw Error('Image has no source revision label');
    local = `hid-ci/${as}:${revision}`;
    run('docker', ['tag', uri, local]);
    return { component, assessed_as: as, pinned_by: target.pinned_by ?? null, image_uri: uri, digest: uri.split('@')[1],
      revision, ...scanLocal(as, local, revision, join(root, component)) };
  } finally {
    // Free the runner's disk before the next pull.
    try { run('docker', ['image', 'rm', '--force', ...(local ? [local] : []), uri]); } catch {}
  }
}

function writeStepSummary(markdown) {
  if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, `## Daily image rescan\n\n${markdown}\n`);
}

function runUrl(env = process.env) {
  return env.GITHUB_SERVER_URL && env.GITHUB_REPOSITORY && env.GITHUB_RUN_ID
    ? `${env.GITHUB_SERVER_URL}/${env.GITHUB_REPOSITORY}/actions/runs/${env.GITHUB_RUN_ID}` : null;
}

function databaseBuilt(directory) {
  try { const s = JSON.parse(readFileSync(join(directory, 'grype-db-status.json'), 'utf8')); return s.built ?? s.Built ?? null; }
  catch { return null; }
}

function scan(targetsFile, directory) {
  const targets = JSON.parse(readFileSync(targetsFile, 'utf8'));
  const results = { schema: 'hid.daily-image-rescan/v1', generated_at: new Date().toISOString(), run_url: runUrl(),
    rules_revision: process.env.GITHUB_SHA ?? null,
    index: { key: targets.index_key, version_id: targets.index_version_id, backend_release: targets.backend_release },
    grype_db_built: databaseBuilt(directory), errors: [], images: [] };
  if (!Array.isArray(targets.images) || !targets.images.length) results.errors.push('the release index listed no images');
  for (const target of targets.images ?? []) {
    try { results.images.push(scanImage(target, directory)); }
    catch (error) {
      const reason = failure(error);
      const pull = /denied|not authorized|AccessDenied|no basic auth/i.test(reason)
        ? 'ECR refused the pull (it needs ecr:BatchGetImage and ecr:GetDownloadUrlForLayer on this repository): ' : '';
      results.images.push({ component: target.component, image_uri: target.image_uri,
        digest: String(target.image_uri ?? '').split('@')[1] ?? null, error: pull + reason });
    }
    // The public log says only whether each image was scanned, with a fixed reason; the findings
    // and the raw error are in the encrypted report.
    console.log(progressLine(results.images.at(-1)));
  }
  results.grype_version = results.images.find(i => i.grype_version)?.grype_version ?? null;
  results.status = overallStatus(results);
  writeFileSync(join(directory, 'results.json'), JSON.stringify(results, null, 2) + '\n');
}

// Step outcomes from the workflow, in order; the first failure explains a missing result.
const STEPS = {
  'sidecar-pin': 'the production Terraform inputs on dev (the workload-token-agent pin) could not be checked out',
  'self-test': 'the rescan self-tests failed',
  scanners: 'the checksum-verified Syft and Grype could not be installed',
  'grype-db': 'the Grype vulnerability database could not be downloaded or validated',
  'read-role': 'the release-read role could not be assumed (repository variable PRODUCTION_RELEASE_READ_ROLE_ARN)',
  targets: 'the live production digests could not be read from the release index (see that step for the permission or variable)',
  'ecr-login': 'the ECR login for image pulls failed (if the release-read role lacks ECR pull rights, '
    + 'the IAM change from branch claude/release-read-ecr-pull is not yet applied to production)',
  scan: 'the scan step failed before writing its results',
};

export function finalize(directory, outcomes, env = process.env) {
  const file = join(directory, 'results.json');
  let results;
  try { results = JSON.parse(readFileSync(file, 'utf8')); } catch { results = null; }
  if (!results) {
    const failed = Object.keys(STEPS).filter(id => outcomes[id] && outcomes[id] !== 'success');
    results = { schema: 'hid.daily-image-rescan/v1', generated_at: new Date().toISOString(), run_url: runUrl(env),
      grype_db_built: databaseBuilt(directory), images: [],
      errors: failed.length ? [STEPS[failed[0]]] : ['the rescan stopped before it produced results'] };
  }
  results.status = overallStatus(results);
  mkdirSync(directory, { recursive: true });
  writeFileSync(file, JSON.stringify(results, null, 2) + '\n');
  writeFileSync(join(directory, 'report.md'), renderReport(results) + '\n');
  return results;
}

// --- The one tracking issue -------------------------------------------------

export function issueAction(status, open) {
  if (status === 'clean') return open ? 'close' : 'none';
  return open ? 'update' : 'create';
}

function github(env = process.env) {
  const base = `${env.GITHUB_API_URL ?? 'https://api.github.com'}/repos/${env.GITHUB_REPOSITORY}`;
  return async (method, path, body) => {
    const response = await fetch(base + path, { method, body: body && JSON.stringify(body), headers: {
      authorization: `Bearer ${env.GITHUB_TOKEN}`, accept: 'application/vnd.github+json',
      'x-github-api-version': '2022-11-28', 'user-agent': 'daily-image-rescan' } });
    if (!response.ok) { const error = Error(`GitHub ${method} ${path} answered ${response.status}`); error.status = response.status; throw error; }
    return response.status === 204 ? null : response.json();
  };
}

// summary: publicSummary() as the rescan job published it. Nothing else reaches the issue.
export async function reconcileIssue(summary, api) {
  const { status } = summary;
  const open = (await api('GET', `/issues?state=open&labels=${ISSUE_LABEL}&creator=${encodeURIComponent(BOT)}&per_page=100`))
    .filter(i => !i.pull_request && i.title === ISSUE_TITLE).sort((a, b) => a.number - b.number)[0] ?? null;
  const action = issueAction(status, open);
  const body = renderPublic(summary);
  if (action === 'create') {
    try { await api('GET', `/labels/${ISSUE_LABEL}`); }
    catch (error) {
      if (error.status !== 404) throw error;
      await api('POST', '/labels', { name: ISSUE_LABEL, color: 'b60205', description: 'Security findings' });
    }
    const created = await api('POST', '/issues', { title: ISSUE_TITLE, body, labels: [ISSUE_LABEL] });
    return { action, number: created.number };
  }
  if (action === 'update') {
    const changed = !String(open.body ?? '').includes(marker(summary));
    await api('PATCH', `/issues/${open.number}`, { body });
    // A comment only when the status or the (keyed) findings change, so watchers hear of new ones and not of every day.
    if (changed) await api('POST', `/issues/${open.number}/comments`, { body: `The rescan result changed in ${summary.run_url ?? 'the latest rescan'} (now ${status}); the description is current.` });
    return { action, number: open.number, changed };
  }
  if (action === 'close') {
    await api('POST', `/issues/${open.number}/comments`, { body: `A complete rescan is clean: ${summary.run_url ?? 'latest run'}.` });
    await api('PATCH', `/issues/${open.number}`, { state: 'closed', state_reason: 'completed' });
    return { action, number: open.number };
  }
  return { action };
}

// The summary the rescan job published (PUBLIC_SUMMARY), or, when it died before
// publishing, an incomplete one.
export function reportedSummary(env = process.env) {
  try { const pub = JSON.parse(env.PUBLIC_SUMMARY); if (pub?.status) return pub; } catch {}
  return publicSummary({ run_url: runUrl(env), images: [], errors: ['the rescan job produced no results'] });
}

async function main() {
  const [mode, ...args] = process.argv.slice(2);
  if (mode === 'scan') return scan(args[0], args[1]);
  if (mode === 'finalize') {
    const results = finalize(args[0], JSON.parse(process.env.STEP_OUTCOMES ?? '{}'));
    console.log(`Rescan status: ${results.status}`);
    return;
  }
  if (mode === 'publish') {
    const results = JSON.parse(readFileSync(join(args[0], 'results.json'), 'utf8'));
    const pub = publicSummary(results, { detail: process.env.REPORT_DETAIL, key: process.env.FINDINGS_KEY,
      artifact: process.env.REPORT_ARTIFACT });
    writeStepSummary(renderPublic(pub));
    if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, `status=${pub.status}\npublic=${JSON.stringify(pub)}\n`);
    return;
  }
  if (mode === 'issue') {
    const outcome = await reconcileIssue(reportedSummary(), github());
    console.log(`Issue: ${outcome.action}${outcome.number ? ` #${outcome.number}` : ''}`);
    return;
  }
  if (mode === 'status-record') {
    let results = null;
    try { results = JSON.parse(readFileSync(join(args[0], 'results.json'), 'utf8')); } catch {}
    writeFileSync(args[1], JSON.stringify(recordFor(results)) + '\n');
    // The log is public: it never shows the record's counts.
    console.log('Status record written for the admin page.');
    return;
  }
  if (mode === 'findings-record') {
    let results = null;
    try { results = JSON.parse(readFileSync(join(args[0], 'results.json'), 'utf8')); } catch {}
    const record = recordFor(results, { build: findingsRecord, runId: process.env.GITHUB_RUN_ID, runAttempt: process.env.GITHUB_RUN_ATTEMPT });
    writeFileSync(args[1], JSON.stringify(record) + '\n');
    // The log is public: it never shows the record.
    console.log('Findings record written for the admin page.');
    return;
  }
  throw Error('Unknown mode');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href)
  main().catch(error => { console.error(`::error::${error.message}`); process.exitCode = 1; });

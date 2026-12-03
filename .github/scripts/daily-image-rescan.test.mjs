import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { assertGatewayVex, gatewayBoundFiles } from '../../scripts/production-backend-build.mjs';
import { APPROVAL_FILES, GRYPE_VERSION, ISSUE_LABEL, ISSUE_TITLE, STATUS_METRIC, STATUS_PARAMETER, approvalsExpireAt,
  assertCompleteReport, assessmentGap, finalize, findingsMac, issueAction, judgeAssessed, judgeGateway, marker, overallStatus,
  publicSummary, reconcileIssue, renderPublic, renderReport, reportedSummary, severityCount, statusRecord } from './daily-image-rescan.mjs';

const NOW = Date.parse('2026-12-02T12:00:00Z');
const match = (id, name, version, severity = 'High', extra = {}) => ({
  vulnerability: { id, severity, namespace: 'debian:distro:debian:13', fix: { state: 'not-fixed', versions: [] },
    dataSource: `https://security-tracker.debian.org/tracker/${id}` },
  artifact: { name, version, type: 'deb', purl: `pkg:deb/debian/${name}@${version}?arch=arm64&distro=debian-13` }, ...extra });
const vexApplied = m => ({ ...m, appliedIgnoreRules: [{ namespace: 'vex', 'vex-status': 'not_affected' }] });
const policy = { expires_at: '2026-12-12T00:00:00+00:00', findings: [
  { id: 'CVE-1', packages: ['libc6'], versions: { libc6: '2.41' } },
  { id: 'CVE-2', packages: ['libssl3t64'], versions: { libssl3t64: '3.5.7' }, expires_at: '2026-12-01T00:00:00+00:00' },
  { id: 'CVE-3', packages: ['libc6'], versions: { libc6: '2.41' }, expires_at: '2026-12-12T00:00:00' }] };

test('the per-finding assessment rules are the release gate rules', () => {
  assert.equal(assessmentGap(match('CVE-1', 'libc6', '2.41'), policy, NOW), null);
  assert.match(assessmentGap(match('CVE-1', 'libc6', '2.41', 'Critical'), policy, NOW), /Critical/);
  assert.match(assessmentGap(match('CVE-1', 'libc6', '2.42'), policy, NOW), /no approved assessment/);
  assert.match(assessmentGap(match('CVE-9', 'libc6', '2.41'), policy, NOW), /no approved assessment/);
  assert.match(assessmentGap(match('CVE-2', 'libssl3t64', '3.5.7'), policy, NOW), /expired at 2026-12-01/);
  // A per-finding expiry without a time zone is treated as expired, as assess-staging-runtime.py does.
  assert.match(assessmentGap(match('CVE-3', 'libc6', '2.41'), policy, NOW), /expired/);
});

test('assessed images: only listed findings reach the assessment, and Grype must apply its VEX', () => {
  const covered = match('CVE-1', 'libc6', '2.41'), fresh = match('CVE-9', 'zlib1g', '1.3'), low = match('CVE-8', 'libc6', '2.41', 'Low');
  const raw = { matches: [covered, fresh, low], ignoredMatches: [] };
  let given;
  const reviewed = { reviewed_not_affected: [{ id: 'CVE-1', package: 'libc6', version: '2.41', purl: covered.artifact.purl }] };
  const result = judgeAssessed({ raw, policy, now: NOW, assess: scan => { given = scan; return reviewed; },
    rescanWithVex: () => ({ matches: [fresh, low], ignoredMatches: [vexApplied(covered)] }) });
  assert.deepEqual(given.matches, [covered]);
  assert.deepEqual(result.map(f => [f.id, f.reason]), [['CVE-9', 'no approved assessment for this CVE, package and version']]);
  // The VEX was generated but Grype did not apply it.
  const unapplied = judgeAssessed({ raw: { matches: [covered] }, policy, now: NOW, assess: () => reviewed,
    rescanWithVex: () => ({ matches: [covered], ignoredMatches: [] }) });
  assert.match(unapplied[0].reason, /not applied/);
});

test('assessed images: an image-level refusal leaves every listed finding uncovered', () => {
  const covered = match('CVE-1', 'libc6', '2.41');
  const refusal = Object.assign(Error('RuntimeError: Native binary inventory changed; new assessment required'), { refusal: true });
  const result = judgeAssessed({ raw: { matches: [covered] }, policy, now: NOW,
    assess: () => { throw refusal; }, rescanWithVex: () => assert.fail('no VEX scan after a refusal') });
  assert.equal(result.length, 1);
  assert.match(result[0].reason, /refused this image: RuntimeError: Native binary inventory changed/);
});

test('assessed images: a failure that is not the policy refusing is an error, not a finding', () => {
  const covered = match('CVE-1', 'libc6', '2.41');
  const reviewed = { reviewed_not_affected: [{ id: 'CVE-1', package: 'libc6', version: '2.41', purl: covered.artifact.purl }] };
  assert.throws(() => judgeAssessed({ raw: { matches: [covered] }, policy, now: NOW,
    assess: () => { throw Error('subprocess.CalledProcessError: docker export returned 1'); }, rescanWithVex: () => assert.fail() }),
  /CalledProcessError/);
  assert.throws(() => judgeAssessed({ raw: { matches: [covered] }, policy, now: NOW, assess: () => reviewed,
    rescanWithVex: () => { throw Error('grype: no space left on device'); } }), /no space left/);
});

test('a Grype report must be complete and from the pinned version, as the gate\'s assertScan requires', () => {
  assert.equal(GRYPE_VERSION, '0.120.0');
  const report = { matches: [], descriptor: { version: '0.120.0' }, distro: { name: 'debian', version: '13' } };
  assert.equal(assertCompleteReport(report), report);
  for (const broken of [{ ...report, matches: undefined }, { ...report, matches: {} }, { ...report, distro: { name: 'debian' } },
    { ...report, distro: undefined }, { ...report, descriptor: undefined }, { ...report, descriptor: { version: '0.119.0' } }])
    assert.throws(() => assertCompleteReport(broken), /Complete Grype report|Grype 0\.120\.0 report required/);
});

test('a clean scan needs no assessment or VEX', () => {
  const low = match('CVE-8', 'libc6', '2.41', 'Medium');
  assert.deepEqual(judgeAssessed({ raw: { matches: [low] }, policy, assess: () => assert.fail(), rescanWithVex: () => assert.fail() }), []);
  assert.deepEqual(judgeGateway({ raw: { matches: [low] }, vex: null }), []);
});

test('gateway: the OpenVEX rules are assertGatewayVex, with its expiry and bound files', () => {
  // A synthetic VEX bound to synthetic gateway files, so this test does not depend on the committed review.
  const root = mkdtempSync(join(tmpdir(), 'rescan-gateway-'));
  mkdirSync(join(root, 'gateway'));
  const bound = {};
  for (const file of gatewayBoundFiles) {
    writeFileSync(join(root, file), `reviewed ${file}\n`);
    bound[file] = createHash('sha256').update(`reviewed ${file}\n`).digest('hex');
  }
  const purl = 'pkg:apk/alpine/libssl3@3.5.9-r2?arch=aarch64&distro=alpine-3.24.2&upstream=openssl';
  const vexFile = { '@context': 'https://openvex.dev/ns/v0.2.0', timestamp: '2026-12-01T00:00:00Z',
    hid_expires_at: '2026-12-12T00:00:00Z', hid_bound_files: bound, statements: [{ vulnerability: { name: 'CVE-OLD' },
      products: [{ '@id': purl }], status: 'not_affected', justification: 'vulnerable_code_not_in_execute_path' }] };
  const apk = { name: 'libssl3', version: '3.5.9-r2', type: 'apk', purl };
  const vexed = m => ({ vulnerability: { id: 'CVE-OLD', severity: 'High', namespace: 'alpine:distro:alpine:3.24' }, artifact: apk, ...m });
  const covered = vexed({ appliedIgnoreRules: [{ namespace: 'vex', 'vex-status': 'not_affected' }] });
  const other = { vulnerability: { id: 'CVE-NEW', severity: 'Critical' }, artifact: apk };
  const assertVex = (ignored, vex, now) => assertGatewayVex(ignored, vex, now, root);
  const result = judgeGateway({ raw: { matches: [vexed({}), other] }, vexed: { matches: [other], ignoredMatches: [covered] },
    vex: vexFile, now: NOW, assertVex });
  assert.deepEqual(result.map(f => [f.id, f.reason]), [['CVE-NEW', 'no approved OpenVEX statement']]);
  // After hid_expires_at nothing is covered.
  const expired = judgeGateway({ raw: { matches: [vexed({})] }, vexed: { matches: [], ignoredMatches: [covered] },
    vex: vexFile, now: Date.parse(vexFile.hid_expires_at), assertVex });
  assert.match(expired[0].reason, /OpenVEX is not usable: Reviewed unexpired gateway OpenVEX required/);
  // A gateway file changed since the review: nothing is covered.
  writeFileSync(join(root, gatewayBoundFiles[0]), 'changed\n');
  const changed = judgeGateway({ raw: { matches: [vexed({})] }, vexed: { matches: [], ignoredMatches: [covered] },
    vex: vexFile, now: NOW, assertVex });
  assert.match(changed[0].reason, /Gateway changed since its OpenVEX was reviewed/);
  writeFileSync(join(root, gatewayBoundFiles[0]), `reviewed ${gatewayBoundFiles[0]}\n`);
  // A suppression Grype did not apply as the statement says is refused.
  const wrong = judgeGateway({ raw: { matches: [vexed({})] }, vexed: { matches: [], ignoredMatches: [vexed({ appliedIgnoreRules: [] })] },
    vex: vexFile, now: NOW, assertVex });
  assert.match(wrong[0].reason, /suppressed in a way the release gate refuses/);
  // No VEX file at all.
  assert.match(judgeGateway({ raw: { matches: [vexed({})] }, vex: null })[0].reason, /no gateway OpenVEX/);
});

const image = (component, uncovered = [], error) => ({ component, digest: 'sha256:' + 'a'.repeat(64), uncovered, ...(error ? { error } : {}) });
const finding = { id: 'CVE-9', severity: 'High', package: 'zlib1g', version: '1.3', type: 'deb', fix_versions: ['1.3.1'],
  fix_state: 'fixed', url: 'https://example.invalid/CVE-9', reason: 'no approved assessment' };

test('status, keyed findings MAC and the private report', () => {
  assert.equal(overallStatus({ images: [image('gateway')] }), 'clean');
  assert.equal(overallStatus({ images: [image('gateway', [finding])] }), 'findings');
  assert.equal(overallStatus({ images: [image('gateway', [finding]), image('ehr-api', [], 'denied')] }), 'incomplete');
  assert.equal(overallStatus({ images: [], errors: ['no index'] }), 'incomplete');
  const results = { images: [image('ehr-api', [finding])], run_url: 'https://github.com/o/r/actions/runs/1' };
  assert.equal(findingsMac(results, 'k'), findingsMac({ ...results, run_url: 'other' }, 'k'));
  assert.notEqual(findingsMac(results, 'k'), findingsMac({ images: [image('lab-api', [finding])] }, 'k'));
  assert.notEqual(findingsMac(results, 'k'), findingsMac(results, 'other key'));
  assert.equal(findingsMac(results, ''), null);
  const body = renderReport({ ...results, rules_revision: 'b'.repeat(40),
    images: [{ ...image('ehr-api', [finding]), revision: 'c'.repeat(40) }, { ...image('workload-token-agent'), revision: 'd'.repeat(40), pinned_by: 'the pin' }] });
  assert.match(body, /\| ehr-api \| \[CVE-9\]\(https:\/\/example.invalid\/CVE-9\) \| High \| zlib1g \(deb\) \| 1.3 \| 1.3.1 \| no approved assessment \|/);
  // The image's own revision beside the revision the rules were read from, so drift can be told from a new CVE.
  assert.match(body, /release-branch revision b{40}/);
  assert.match(body, /- ehr-api: a{12}, revision c{12}/);
  assert.match(body, /- workload-token-agent: a{12}, revision d{12}, pinned by the pin/);
  assert.match(body, /can mean drift/);
  assert.match(renderReport({ images: [image('gateway')] }), /Every image checked passes[\s\S]*workload-token-agent sidecar/);
  assert.ok(!renderReport({ images: [image('ehr-api', [{ ...finding, package: 'a|b<script>' }])] }).includes('<script>'));
  assert.match(renderReport({ images: [], errors: ['no index'] }), /did not complete[\s\S]*Could not run: no index/);
  const many = { images: [image('ehr-api', Array.from({ length: 500 }, (_, i) => ({ ...finding, id: `CVE-${i}` })))] };
  assert.ok(renderReport(many, { limit: 5000 }).length < 6000);
  assert.match(renderReport(many, { limit: 5000 }), /more rows are in the run's daily-image-rescan artifact/);
});

test('finalize explains a run that stopped before scanning', () => {
  const directory = mkdtempSync(join(tmpdir(), 'rescan-'));
  const results = finalize(directory, { 'self-test': 'success', scanners: 'success', 'grype-db': 'success', 'read-role': 'success', targets: 'failure', scan: 'skipped' }, {});
  assert.equal(results.status, 'incomplete');
  assert.match(results.errors[0], /release index/);
  assert.match(readFileSync(join(directory, 'report.md'), 'utf8'), /did not complete/);
  writeFileSync(join(directory, 'results.json'), JSON.stringify({ images: [image('gateway')] }));
  assert.equal(finalize(directory, {}, {}).status, 'clean');
});

test('a refused ECR login names the IAM change the release-read role needs', () => {
  const directory = mkdtempSync(join(tmpdir(), 'rescan-'));
  const results = finalize(directory, { 'self-test': 'success', scanners: 'success', 'grype-db': 'success', 'read-role': 'success',
    targets: 'success', 'ecr-login': 'failure', scan: 'skipped' }, {});
  assert.equal(results.status, 'incomplete');
  assert.match(results.errors[0], /ECR login[\s\S]*release-read role[\s\S]*claude\/release-read-ecr-pull/);
});

const workflowText = () => readFileSync(new URL('../workflows/daily-image-rescan.yml', import.meta.url), 'utf8');
const jobText = (workflow, name, next) => workflow.slice(workflow.indexOf(`\n  ${name}:\n`), next ? workflow.indexOf(`\n  ${next}:\n`) : undefined);

test('the rescan job assumes only the read-only release-read role', () => {
  const workflow = workflowText();
  const job = jobText(workflow, 'rescan', 'report');
  // One configure-aws-credentials step here, for the release-read role, with no session policy.
  assert.equal(job.match(/aws-actions\/configure-aws-credentials@/g).length, 1);
  const roles = [...job.matchAll(/role-to-assume:\s*(.+)/g)].map(m => m[1].trim());
  assert.deepEqual(roles, ["${{ vars.PRODUCTION_RELEASE_READ_ROLE_ARN || 'arn:aws:iam::659225405023:role/hid-staging-github-release-read' }}"]);
  const code = job.split('\n').filter(line => !/^\s*#/.test(line)).join('\n');
  assert.ok(!/inline-session-policy|managed-session-policies|ecr-build|pull-role|RESCAN_STATUS_ROLE_ARN|put-parameter|put-metric-data/.test(code));
  // Both AWS calls take the release-read session's credentials, and nothing else does.
  const uses = [...job.matchAll(/AWS_ACCESS_KEY_ID: \$\{\{ steps\.([a-z-]+)\.outputs/g)].map(m => m[1]);
  assert.deepEqual(uses, ['read-role', 'read-role']);
  assert.match(job, /- id: ecr-login[\s\S]*AWS_SESSION_TOKEN: \$\{\{ steps\.read-role\.outputs\.aws-session-token \}\}/);
  assert.match(job, /output-env-credentials: false/);
  // Run steps still start without the OIDC request variables.
  assert.match(job, /shell: env -u ACTIONS_ID_TOKEN_REQUEST_TOKEN -u ACTIONS_ID_TOKEN_REQUEST_URL bash/);
  assert.ok(job.includes('id-token: write'));
  assert.ok(!/"pull-role"/.test(workflow));
});

test('only the rescan and report jobs may request a token, each for its one role', () => {
  const workflow = workflowText();
  assert.equal(workflow.match(/id-token: write/g).length, 2);
  assert.match(workflow, /\npermissions: \{\}\n/);
  assert.ok(!jobText(workflow, 'hand-off', 'rescan').includes('id-token'));
  assert.ok(jobText(workflow, 'rescan', 'report').includes('id-token: write'));
  assert.ok(jobText(workflow, 'report').includes('id-token: write'));
  assert.equal(workflow.match(/aws-actions\/configure-aws-credentials@/g).length, 2);
  // Every action is pinned by full commit, and both AWS steps use the same reviewed commit.
  for (const [, ref] of workflow.matchAll(/uses:\s*([^\s#]+)/g)) assert.match(ref, /^[a-z0-9-]+\/[a-z0-9-]+@[a-f0-9]{40}$/, ref);
  assert.equal(new Set([...workflow.matchAll(/aws-actions\/configure-aws-credentials@([a-f0-9]{40})/g)].map(m => m[1])).size, 1);
});

test('the report job writes the counts-only status record through the status-writer role, or skips with a notice', () => {
  const job = jobText(workflowText(), 'report');
  const code = job.split('\n').filter(line => !/^\s*#/.test(line)).join('\n');
  assert.match(code, /shell: env -u ACTIONS_ID_TOKEN_REQUEST_TOKEN -u ACTIONS_ID_TOKEN_REQUEST_URL bash/);
  assert.match(code, /permissions:\n {6}contents: read\n {6}issues: write\n {6}id-token: write\n/);
  // The record is built from the same published summary the issue gets.
  assert.match(code, /PUBLIC_SUMMARY: \$\{\{ needs\.rescan\.outputs\.public \}\}/);
  assert.match(code, /daily-image-rescan\.mjs status-record "\$RUNNER_TEMP\/rescan-status\.json"/);
  // Unset variable: a notice, and the role step does not run.
  assert.match(code, /if: always\(\) && vars\.RESCAN_STATUS_ROLE_ARN == ''\n\s+run: echo '::notice::Repository variable RESCAN_STATUS_ROLE_ARN is not set/);
  const role = code.slice(code.indexOf('- id: status-role'), code.indexOf('- id: status-write'));
  assert.match(role, /if: always\(\) && vars\.RESCAN_STATUS_ROLE_ARN != '' && steps\.status-record\.outcome == 'success'/);
  assert.deepEqual([...role.matchAll(/role-to-assume:\s*(.+)/g)].map(m => m[1].trim()), ['${{ vars.RESCAN_STATUS_ROLE_ARN }}']);
  assert.match(role, /aws-region: eu-west-1/);
  assert.match(role, /output-env-credentials: false/);
  assert.ok(!/inline-session-policy|managed-session-policies|PRODUCTION_RELEASE_READ_ROLE_ARN|release-read/.test(code));
  // Only the write step holds the credentials, and it writes exactly the contract's parameter and metric.
  assert.deepEqual([...code.matchAll(/AWS_ACCESS_KEY_ID: \$\{\{ steps\.([a-z-]+)\.outputs/g)].map(m => m[1]), ['status-role']);
  const write = code.slice(code.indexOf('- id: status-write'));
  assert.match(write, new RegExp(`aws ssm put-parameter --region eu-west-1 --name ${STATUS_PARAMETER} --type String --overwrite`));
  assert.match(write, /--value "file:\/\/\$RUNNER_TEMP\/rescan-status\.json"/);
  assert.match(write, new RegExp(`put-metric-data --region eu-west-1 --namespace ${STATUS_METRIC.namespace} --metric-name ${STATUS_METRIC.name}`));
  assert.ok(!/SecureString|kms/i.test(write));
  // A failed write warns but does not fail the report, which the hand-off job reads.
  assert.equal(code.match(/continue-on-error: true/g).length, 3);
  assert.match(code, /::warning::The rescan status could not be written to AWS/);
});

test('approvals expire at the earliest gate-enforced expiry in security/', () => {
  // The committed files: never later than the production assessment or the gateway OpenVEX
  // (both 12 December 2026 when this was written).
  const committed = approvalsExpireAt();
  const read = file => JSON.parse(readFileSync(new URL(`../../${file}`, import.meta.url), 'utf8'));
  assert.match(committed, /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/);
  assert.ok(Date.parse(committed) <= Date.parse(read(APPROVAL_FILES.assessment).expires_at));
  assert.ok(Date.parse(committed) <= Date.parse(read(APPROVAL_FILES.vex).hid_expires_at));
  assert.ok(Date.parse(approvalsExpireAt({ now: NOW })) <= Date.parse('2026-12-12T00:00:00Z'));
  const files = (contents) => ({ now: NOW, read: file => {
    if (!(file in contents)) throw Object.assign(Error('ENOENT'), { code: 'ENOENT' });
    return typeof contents[file] === 'string' ? contents[file] : JSON.stringify(contents[file]);
  } });
  const assessment = { expires_at: '2026-12-20T00:00:00+00:00', findings: [{ id: 'a' }, { id: 'b', expires_at: null },
    { id: 'c', expires_at: '2026-12-15T06:00:00+00:00' }, { id: 'd', expires_at: '2026-11-01T00:00:00+00:00' }] };
  const vex = { hid_expires_at: '2026-12-18T00:00:00Z' };
  // A per-finding expiry still ahead shortens the assessment; one already passed covers nothing and is not reported.
  assert.equal(approvalsExpireAt(files({ [APPROVAL_FILES.assessment]: assessment, [APPROVAL_FILES.vex]: vex })), '2026-12-15T06:00:00.000Z');
  // npm audit exceptions end at 00:00 UTC on their date.
  assert.equal(approvalsExpireAt(files({ [APPROVAL_FILES.assessment]: assessment, [APPROVAL_FILES.vex]: vex,
    [APPROVAL_FILES.audit]: { exceptions: [{ expires_at: '2026-12-10' }] } })), '2026-12-10T00:00:00.000Z');
  // An expired document is reported as expired, not skipped.
  assert.equal(approvalsExpireAt(files({ [APPROVAL_FILES.vex]: { hid_expires_at: '2026-11-30T00:00:00Z' } })), '2026-11-30T00:00:00.000Z');
  // What the gate cannot read it refuses: reported as expired now.
  for (const broken of [{ [APPROVAL_FILES.assessment]: {} }, { [APPROVAL_FILES.vex]: { hid_expires_at: 'soon' } },
    { [APPROVAL_FILES.audit]: 'not json' }, { [APPROVAL_FILES.audit]: { exceptions: [{ expires_at: '12/10/2026' }] } }])
    assert.equal(approvalsExpireAt(files(broken)), new Date(NOW).toISOString());
  // No approval files and no exceptions: nothing expires.
  assert.equal(approvalsExpireAt(files({})), null);
  assert.equal(approvalsExpireAt(files({ [APPROVAL_FILES.audit]: { exceptions: [] } })), null);
});

test('the status record has exactly the SSM contract fields: counts and dates, no names or CVEs', () => {
  const critical = { ...finding, id: 'CVE-11', severity: 'Critical' };
  const results = { run_url: 'run', generated_at: '2026-12-03T02:41:07.123Z', grype_db_built: '2026-12-02T00:28:53Z',
    images: [{ ...image('ehr-api', [finding, critical, finding]), image_uri: 'x@sha256:' + 'a'.repeat(64) },
      image('lab-api', [finding]), image('gateway'), image('identity-api', [], 'ECR refused the pull')] };
  assert.equal(severityCount(results, 'High'), 2);
  assert.equal(severityCount(results, 'Critical'), 1);
  const pub = publicSummary(results, { detail: 'encrypted', key: 'k', artifact: 'a' });
  assert.deepEqual([pub.findings_high, pub.findings_critical], [2, 1]);
  // Through the job output and back, as the report job reads it.
  const record = statusRecord(reportedSummary({ PUBLIC_SUMMARY: JSON.stringify(pub) }), { approvalsExpireAt: '2026-12-12T00:00:00.000Z' });
  assert.deepEqual(record, { status: 'incomplete', generatedAt: '2026-12-03T02:41:07.123Z', scannedCount: 3, notScannedCount: 1,
    grypeDbBuilt: '2026-12-02T00:28:53.000Z', approvalsExpireAt: '2026-12-12T00:00:00.000Z', findingsHigh: 2, findingsCritical: 1 });
  const text = JSON.stringify(record);
  for (const secret of ['ehr-api', 'lab-api', 'gateway', 'identity-api', 'CVE', 'zlib1g', 'sha256', 'ECR refused', 'run'])
    assert.ok(!text.includes(secret), secret);
  assert.equal(statusRecord(publicSummary({ images: [image('gateway')], generated_at: '2026-12-03T00:00:00Z' })).status, 'clean');
  assert.equal(statusRecord(publicSummary({ images: [image('gateway', [finding])], generated_at: '2026-12-03T00:00:00Z' })).status, 'findings');
  // The rescan job died before publishing: incomplete, timed now, nothing scanned.
  const fallback = statusRecord(reportedSummary({ PUBLIC_SUMMARY: '' }), { now: NOW });
  assert.deepEqual(fallback, { status: 'incomplete', generatedAt: new Date(NOW).toISOString(), scannedCount: 0, notScannedCount: 0,
    grypeDbBuilt: null, approvalsExpireAt: null, findingsHigh: 0, findingsCritical: 0 });
  // Anything unexpected in the summary is normalised, never passed through.
  const odd = statusRecord({ status: 'missed', generated_at: 'yesterday', grype_db_built: 'CVE-1 text', scanned: 'ehr-api',
    not_scanned: {}, findings_high: -1, findings_critical: '3', extra: 'ehr-api' }, { approvalsExpireAt: 'soon', now: NOW });
  assert.deepEqual(odd, { status: 'incomplete', generatedAt: new Date(NOW).toISOString(), scannedCount: 0, notScannedCount: 0,
    grypeDbBuilt: null, approvalsExpireAt: null, findingsHigh: 0, findingsCritical: 0 });
});

test('the public summary and issue carry the status alone', () => {
  const results = { run_url: 'run', images: [{ ...image('ehr-api', [finding]), revision: 'c'.repeat(40), image_uri: 'x@sha256:' + 'a'.repeat(64) },
    image('lab-api', [], 'ECR refused the pull')], index: { version_id: 'v7' } };
  const pub = publicSummary(results, { detail: 'encrypted', key: 'k', artifact: 'daily-image-rescan-report-1-1' });
  assert.deepEqual(pub.scanned, ['ehr-api']);
  const text = JSON.stringify(pub) + renderPublic(pub);
  for (const secret of ['CVE-9', 'zlib1g', '1.3.1', 'a'.repeat(12), 'c'.repeat(12), 'v7', 'no approved assessment'])
    assert.ok(!text.includes(secret), secret);
  assert.match(renderPublic(pub), /^<!-- daily-image-rescan status:incomplete findings:[a-f0-9]{16} -->/);
  assert.match(renderPublic(pub), /Not scanned: lab-api: ECR refused the pull/);
  assert.match(renderPublic(pub), /artifact `daily-image-rescan-report-1-1`, encrypted/);
  assert.match(renderPublic(publicSummary({ images: [image('ehr-api', [finding])] })), /findings:unkeyed[\s\S]*repository is public[\s\S]*DAILY_RESCAN_REPORT_CERT/);
  assert.match(renderPublic(publicSummary({ images: [image('gateway')] })), /No uncovered High or Critical finding in the images checked/);
});

test('one issue: created on findings or an incomplete run, updated, closed only when clean', async () => {
  assert.equal(issueAction('findings', null), 'create');
  assert.equal(issueAction('incomplete', null), 'create');
  assert.equal(issueAction('findings', {}), 'update');
  assert.equal(issueAction('clean', {}), 'close');
  assert.equal(issueAction('clean', null), 'none');
  const calls = [];
  const fake = (issues, labelExists = true) => async (method, path, body) => {
    calls.push([method, path, body]);
    if (method === 'GET' && path.startsWith('/issues')) return issues;
    if (method === 'GET' && path.startsWith('/labels/')) { if (labelExists) return {}; throw Object.assign(Error('404'), { status: 404 }); }
    if (method === 'POST' && path === '/issues') return { number: 7 };
    return {};
  };
  const pub = (results, key = 'k') => publicSummary(results, { key, detail: 'encrypted', artifact: 'a' });
  const findings = pub({ images: [image('ehr-api', [finding])], run_url: 'run' });
  assert.deepEqual(await reconcileIssue(findings, fake([], false)), { action: 'create', number: 7 });
  assert.ok(calls.some(([m, p, b]) => m === 'POST' && p === '/labels' && b.name === ISSUE_LABEL));
  const created = calls.find(([m, p]) => m === 'POST' && p === '/issues')[2];
  assert.deepEqual([created.title, created.labels], [ISSUE_TITLE, [ISSUE_LABEL]]);
  assert.match(calls[0][1], /state=open&labels=security&creator=github-actions%5Bbot%5D/);

  assert.ok(!created.body.includes('CVE-9'));
  const ours = { number: 3, title: ISSUE_TITLE, body: renderPublic(findings) };
  const others = [{ number: 2, title: 'Something else' }, { number: 1, title: ISSUE_TITLE, pull_request: {} }];
  calls.length = 0;
  assert.deepEqual(await reconcileIssue(findings, fake([...others, ours])), { action: 'update', number: 3, changed: false });
  assert.ok(!calls.some(([, p]) => p.endsWith('/comments')));
  calls.length = 0;
  const more = pub({ images: [image('ehr-api', [finding, { ...finding, id: 'CVE-10' }])] });
  assert.deepEqual(await reconcileIssue(more, fake([ours])), { action: 'update', number: 3, changed: true });
  assert.ok(calls.some(([m, p]) => m === 'POST' && p === '/issues/3/comments'));
  calls.length = 0;
  // Without the key, only a change of status is noticed.
  calls.length = 0;
  const unkeyed = { ...ours, body: renderPublic(pub({ images: [image('ehr-api', [finding])] }, null)) };
  assert.deepEqual(await reconcileIssue(pub({ images: [image('ehr-api', [finding, { ...finding, id: 'CVE-10' }])] }, null), fake([unkeyed])),
    { action: 'update', number: 3, changed: false });
  assert.ok(unkeyed.body.includes(marker({ status: 'findings', findings_mac: null })));
  calls.length = 0;
  assert.deepEqual(await reconcileIssue(pub({ images: [image('ehr-api')] }), fake([ours])), { action: 'close', number: 3 });
  assert.deepEqual(calls.at(-1), ['PATCH', '/issues/3', { state: 'closed', state_reason: 'completed' }]);
  calls.length = 0;
  assert.deepEqual(await reconcileIssue(pub({ images: [image('ehr-api')] }), fake([])), { action: 'none' });
  assert.equal(calls.length, 1);
});

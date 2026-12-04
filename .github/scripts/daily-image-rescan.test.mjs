import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { assertGatewayVex, gatewayBoundFiles } from '../../scripts/production-backend-build.mjs';
import { APPROVAL_FILES, GRYPE_VERSION, HEARTBEAT_STATUSES, ISSUE_LABEL, ISSUE_TITLE, STATUS_METRIC, STATUS_PARAMETER, approvalsExpireAt,
  assertCompleteReport, assessmentGap, finalize, findingsMac, issueAction, judgeAssessed, judgeGateway, marker, overallStatus,
  progressLine, publicReason, publicSummary, reconcileIssue, recordFor, renderPublic, renderReport, reportedSummary, severityCount, statusRecord } from './daily-image-rescan.mjs';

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
  // Read from the gate's installer; a version bump there must not break the daily self-test.
  assert.match(GRYPE_VERSION, /^\d+\.\d+\.\d+$/);
  const report = { matches: [], descriptor: { version: '0.120.0' }, distro: { name: 'debian', version: '13' } };
  assert.equal(assertCompleteReport(report, '0.120.0'), report);
  for (const broken of [{ ...report, matches: undefined }, { ...report, matches: {} }, { ...report, distro: { name: 'debian' } },
    { ...report, distro: undefined }, { ...report, descriptor: undefined }, { ...report, descriptor: { version: '0.119.0' } }])
    assert.throws(() => assertCompleteReport(broken, '0.120.0'), /Complete Grype report|Grype 0\.120\.0 report required/);
  assert.throws(() => assertCompleteReport({ ...report, descriptor: { version: `${GRYPE_VERSION}-other` } }), /report required/);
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

const statusSteps = job => job.slice(job.indexOf('- id: status-record'), job.indexOf('- name: Fail unless every live image passes'));

test('the rescan job scans with only the read-only release-read role', () => {
  const workflow = workflowText();
  const job = jobText(workflow, 'rescan', 'report');
  // The scan, up to and including publish: one configure-aws-credentials step, for the
  // release-read role, with no session policy. The status-writer role comes only after it.
  const scanPart = job.slice(0, job.indexOf('- id: status-record'));
  assert.ok(scanPart.includes('- id: publish'));
  assert.equal(scanPart.match(/aws-actions\/configure-aws-credentials@/g).length, 1);
  const roles = [...job.matchAll(/role-to-assume:\s*(.+)/g)].map(m => m[1].trim());
  assert.deepEqual(roles, ["${{ vars.PRODUCTION_RELEASE_READ_ROLE_ARN || 'arn:aws:iam::659225405023:role/hid-staging-github-release-read' }}",
    '${{ vars.RESCAN_STATUS_ROLE_ARN }}']);
  const code = job.split('\n').filter(line => !/^\s*#/.test(line)).join('\n');
  assert.ok(!/inline-session-policy|managed-session-policies|ecr-build|pull-role/.test(code));
  const scanCode = scanPart.split('\n').filter(line => !/^\s*#/.test(line)).join('\n');
  assert.ok(!/RESCAN_STATUS_ROLE_ARN|put-parameter|put-metric-data/.test(scanCode));
  // Both scan-side AWS calls take the release-read session's credentials, the status write the
  // status-writer's, and nothing else holds either.
  const uses = [...job.matchAll(/AWS_ACCESS_KEY_ID: \$\{\{ steps\.([a-z-]+)\.outputs/g)].map(m => m[1]);
  assert.deepEqual(uses, ['read-role', 'read-role', 'status-role']);
  assert.match(job, /- id: ecr-login[\s\S]*AWS_SESSION_TOKEN: \$\{\{ steps\.read-role\.outputs\.aws-session-token \}\}/);
  assert.equal(job.match(/output-env-credentials: false/g).length, 2);
  // Run steps still start without the OIDC request variables.
  assert.match(job, /shell: env -u ACTIONS_ID_TOKEN_REQUEST_TOKEN -u ACTIONS_ID_TOKEN_REQUEST_URL bash/);
  assert.ok(job.includes('id-token: write'));
  assert.ok(!/"pull-role"/.test(workflow));
});

test('only the rescan job may request a token; the report job has no AWS access', () => {
  const workflow = workflowText();
  assert.equal(workflow.match(/id-token: write/g).length, 1);
  assert.match(workflow, /\npermissions: \{\}\n/);
  assert.ok(!jobText(workflow, 'hand-off', 'rescan').includes('id-token'));
  assert.ok(jobText(workflow, 'rescan', 'report').includes('id-token: write'));
  const report = jobText(workflow, 'report');
  assert.match(report, /permissions:\n {6}contents: read\n {6}issues: write\n {4}steps:/);
  assert.ok(!/id-token|configure-aws-credentials|AWS_|aws |RESCAN_STATUS_ROLE_ARN|status-record/.test(report));
  assert.equal(workflow.match(/aws-actions\/configure-aws-credentials@/g).length, 2);
  // Every action is pinned by full commit, and both AWS steps use the same reviewed commit.
  for (const [, ref] of workflow.matchAll(/uses:\s*([^\s#]+)/g)) assert.match(ref, /^[a-z0-9-]+\/[a-z0-9-]+@[a-f0-9]{40}$/, ref);
  assert.equal(new Set([...workflow.matchAll(/aws-actions\/configure-aws-credentials@([a-f0-9]{40})/g)].map(m => m[1])).size, 1);
});

test('the rescan job writes the counts-only status record through the status-writer role, or skips with a notice', () => {
  const workflow = workflowText();
  const job = jobText(workflow, 'rescan', 'report');
  // The counts stay in this job: the outputs are the public status only.
  assert.match(job, /outputs:\n {6}status: \$\{\{ steps\.publish\.outputs\.status \}\}\n {6}public: \$\{\{ steps\.publish\.outputs\.public \}\}\n {4}env:/);
  assert.ok(!/findings_?high|findings_?critical|findingsHigh|findingsCritical/i.test(workflow));
  const code = statusSteps(job).split('\n').filter(line => !/^\s*#/.test(line)).join('\n');
  // After publish, before the step that fails the job, so every run that reaches its steps writes one.
  assert.ok(job.indexOf('- id: publish') < job.indexOf('- id: status-record'));
  assert.match(code, /- id: status-record\n\s+name: [^\n]+\n\s+if: always\(\)\n\s+continue-on-error: true\n\s+run: node \.github\/scripts\/daily-image-rescan\.mjs status-record "\$RESCAN_DIR" "\$RUNNER_TEMP\/rescan-status\.json"/);
  // Unset variable: a notice, and the role step does not run.
  assert.match(code, /if: always\(\) && vars\.RESCAN_STATUS_ROLE_ARN == ''\n\s+run: echo '::notice::Repository variable RESCAN_STATUS_ROLE_ARN is not set/);
  const role = code.slice(code.indexOf('- id: status-role'), code.indexOf('- id: status-write'));
  assert.match(role, /if: always\(\) && vars\.RESCAN_STATUS_ROLE_ARN != '' && steps\.status-record\.outcome == 'success'/);
  assert.deepEqual([...role.matchAll(/role-to-assume:\s*(.+)/g)].map(m => m[1].trim()), ['${{ vars.RESCAN_STATUS_ROLE_ARN }}']);
  assert.match(role, /role-session-name: daily-image-rescan-status/);
  assert.match(role, /aws-region: eu-west-1/);
  assert.match(role, /output-env-credentials: false/);
  // Only the write step holds the credentials, and it writes exactly the contract's parameter and metric.
  assert.deepEqual([...code.matchAll(/AWS_ACCESS_KEY_ID: \$\{\{ steps\.([a-z-]+)\.outputs/g)].map(m => m[1]), ['status-role']);
  const write = code.slice(code.indexOf('- id: status-write'));
  assert.match(write, new RegExp(`aws ssm put-parameter --region eu-west-1 --name ${STATUS_PARAMETER} --type String --overwrite`));
  assert.match(write, /--value "file:\/\/\$RUNNER_TEMP\/rescan-status\.json" > \/dev\/null/);
  assert.match(write, new RegExp(`put-metric-data --region eu-west-1 --namespace ${STATUS_METRIC.namespace} --metric-name ${STATUS_METRIC.name}`));
  assert.equal(write.match(/put-metric-data/g).length, 1);
  assert.ok(!/SecureString|kms|cat |GITHUB_OUTPUT|GITHUB_ENV|GITHUB_STEP_SUMMARY/i.test(code));
  // A failed write warns but does not fail anything.
  assert.equal(code.match(/continue-on-error: true/g).length, 3);
  assert.match(code, /::warning::The rescan status could not be written to AWS/);
});

test('the write step puts the heartbeat only for a completed (clean or findings) rescan, and the record always', () => {
  const job = jobText(workflowText(), 'rescan', 'report');
  const write = job.slice(job.indexOf('- id: status-write'), job.indexOf('- name: Report a failed AWS status write'));
  const lines = write.slice(write.indexOf('run: |\n') + 'run: |\n'.length).split('\n');
  const indent = lines[0].match(/^ */)[0];
  const script = lines.filter(line => line.startsWith(indent) || !line.trim()).map(line => line.slice(indent.length)).join('\n');
  assert.deepEqual(HEARTBEAT_STATUSES, ['clean', 'findings']);
  // Run the step's own script with a stand-in aws that records its calls.
  const dir = mkdtempSync(join(tmpdir(), 'rescan-heartbeat-'));
  mkdirSync(join(dir, 'bin'));
  writeFileSync(join(dir, 'bin', 'aws'), '#!/bin/sh\necho "$1 $2" >> "$CALLS"\n', { mode: 0o755 });
  for (const status of ['clean', 'findings', 'incomplete']) {
    const calls = join(dir, `${status}.calls`);
    writeFileSync(calls, '');
    writeFileSync(join(dir, 'rescan-status.json'), JSON.stringify({ ...statusRecord({ images: [], errors: [] }, { now: NOW }), status }));
    const out = execFileSync('bash', ['--noprofile', '--norc', '-eo', 'pipefail', '-c', script],
      { env: { PATH: `${join(dir, 'bin')}:${process.env.PATH}`, RUNNER_TEMP: dir, CALLS: calls }, encoding: 'utf8' });
    const made = readFileSync(calls, 'utf8').trim().split('\n');
    assert.deepEqual(made, HEARTBEAT_STATUSES.includes(status) ? ['ssm put-parameter', 'cloudwatch put-metric-data'] : ['ssm put-parameter'], status);
    assert.match(out, HEARTBEAT_STATUSES.includes(status) ? /heartbeat written/ : /no heartbeat, because the rescan did not complete/);
    // The record file does not outlive the step, and nothing of it is printed.
    assert.ok(!out.includes('findingsHigh') && !out.includes('"status"'));
    assert.throws(() => readFileSync(join(dir, 'rescan-status.json')), /ENOENT/);
  }
});

test('approvals expire at the earliest gate-enforced expiry in security/', () => {
  // Fixtures only. This self-test runs first in every production rescan, and no pull request
  // runs it, so it never asserts the committed approval files: a renewal or a removed
  // approval must not make the daily rescan incomplete.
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
  // Only approvals in force at the run count: a lapsed gateway OpenVEX (as after 12 December
  // 2026) never pins the date to the past; the assessment's own expiry shows instead.
  const renewed = { expires_at: '2027-01-02T00:00:00+00:00', findings: [{ id: 'e', expires_at: '2027-01-02T00:00:00+00:00' }] };
  const lapsedVex = { hid_expires_at: '2026-12-12T00:00:00Z' };
  const committedShape = { [APPROVAL_FILES.assessment]: renewed, [APPROVAL_FILES.vex]: lapsedVex,
    [APPROVAL_FILES.audit]: { exceptions: [{ expires_at: '2026-11-30' }] } };
  assert.equal(approvalsExpireAt({ ...files(committedShape), now: Date.parse('2026-12-04T02:37:00Z') }), '2026-12-12T00:00:00.000Z');
  assert.equal(approvalsExpireAt({ ...files(committedShape), now: Date.parse('2026-12-12T00:00:00Z') }), '2027-01-02T00:00:00.000Z');
  assert.equal(approvalsExpireAt({ ...files(committedShape), now: Date.parse('2026-12-13T02:37:00Z') }), '2027-01-02T00:00:00.000Z');
  // Everything lapsed: nothing is in force.
  assert.equal(approvalsExpireAt({ ...files(committedShape), now: Date.parse('2027-01-02T00:00:00Z') }), null);
  // A lapsed assessment covers nothing, so its per-finding expiries do not count either.
  assert.equal(approvalsExpireAt(files({ [APPROVAL_FILES.assessment]: { expires_at: '2026-12-01T00:00:00+00:00',
    findings: [{ id: 'f', expires_at: '2026-12-20T00:00:00+00:00' }] }, [APPROVAL_FILES.vex]: vex })), '2026-12-18T00:00:00.000Z');
  // An expiry the gate cannot read approves nothing and is left out, as is an unreadable file;
  // the assessment's expiries need an explicit offset, as the gate's do.
  for (const broken of [{ [APPROVAL_FILES.assessment]: {} }, { [APPROVAL_FILES.vex]: { hid_expires_at: 'soon' } },
    { [APPROVAL_FILES.audit]: 'not json' }, { [APPROVAL_FILES.audit]: { exceptions: [{ expires_at: '12/10/2026' }, null] } },
    { [APPROVAL_FILES.assessment]: { expires_at: '2026-12-20T00:00:00' } }, { [APPROVAL_FILES.vex]: 'not json' }])
    assert.equal(approvalsExpireAt(files(broken)), null, JSON.stringify(broken));
  assert.equal(approvalsExpireAt(files({ [APPROVAL_FILES.assessment]: { ...assessment,
    findings: [{ id: 'g', expires_at: '2026-12-14T00:00:00' }] }, [APPROVAL_FILES.vex]: vex })), '2026-12-18T00:00:00.000Z');
  // No approval files and no exceptions: nothing expires.
  assert.equal(approvalsExpireAt(files({})), null);
  assert.equal(approvalsExpireAt(files({ [APPROVAL_FILES.audit]: { exceptions: [] } })), null);
});

test('the status record counts the approvals in force at the run\'s generatedAt', () => {
  const asked = [];
  const expiries = ({ now }) => { asked.push(now); return '2027-01-02T00:00:00.000Z'; };
  const results = { generated_at: '2026-12-13T02:37:00Z', images: [image('gateway')], errors: [] };
  assert.deepEqual(recordFor(results, { now: NOW, expiries }),
    statusRecord(results, { approvalsExpireAt: '2027-01-02T00:00:00.000Z', now: NOW }));
  assert.deepEqual(asked, [Date.parse('2026-12-13T02:37:00Z')]);
  // No usable generated_at: the record is timed now, and so is the expiry check.
  for (const missing of [null, { images: [] }, { generated_at: 123 }]) {
    asked.length = 0;
    assert.equal(recordFor(missing, { now: NOW, expiries }).generatedAt, new Date(NOW).toISOString());
    assert.deepEqual(asked, [NOW]);
  }
});

test('the status record has exactly the SSM contract fields: counts and dates, no names or CVEs', () => {
  const critical = { ...finding, id: 'CVE-11', severity: 'Critical' };
  const results = { run_url: 'run', generated_at: '2026-12-03T02:41:07.123Z', grype_db_built: '2026-12-02T00:28:53Z',
    images: [{ ...image('ehr-api', [finding, critical, finding]), image_uri: 'x@sha256:' + 'a'.repeat(64) },
      image('lab-api', [finding]), image('gateway'), image('identity-api', [], 'ECR refused the pull')] };
  assert.equal(severityCount(results, 'High'), 2);
  assert.equal(severityCount(results, 'Critical'), 1);
  const record = statusRecord(results, { approvalsExpireAt: '2026-12-12T00:00:00.000Z' });
  assert.deepEqual(record, { status: 'incomplete', generatedAt: '2026-12-03T02:41:07.123Z', scannedCount: 3, notScannedCount: 1,
    grypeDbBuilt: '2026-12-02T00:28:53.000Z', approvalsExpireAt: '2026-12-12', findingsHigh: 2, findingsCritical: 1 });
  assert.equal(record.status, publicSummary(results).status);
  const text = JSON.stringify(record);
  for (const secret of ['ehr-api', 'lab-api', 'gateway', 'identity-api', 'CVE', 'zlib1g', 'sha256', 'ECR refused', 'run'])
    assert.ok(!text.includes(secret), secret);
  assert.equal(statusRecord({ images: [image('gateway')], generated_at: '2026-12-03T00:00:00Z' }).status, 'clean');
  assert.equal(statusRecord({ images: [image('gateway', [finding])], generated_at: '2026-12-03T00:00:00Z' }).status, 'findings');
  // No results.json (finalize never wrote it): incomplete, timed now, nothing scanned.
  const none = { status: 'incomplete', generatedAt: new Date(NOW).toISOString(), scannedCount: 0, notScannedCount: 0,
    grypeDbBuilt: null, approvalsExpireAt: null, findingsHigh: 0, findingsCritical: 0 };
  for (const missing of [null, undefined, [], 'text', {}]) assert.deepEqual(statusRecord(missing, { now: NOW }), none, JSON.stringify(missing));
  // Anything unexpected in the results is normalised, never passed through.
  const odd = statusRecord({ status: 'clean', generated_at: 'yesterday', grype_db_built: 'CVE-1 text', images: 'ehr-api',
    findings_high: 9, extra: 'ehr-api' }, { approvalsExpireAt: 'soon', now: NOW });
  assert.deepEqual(odd, none);
  // Malformed entries are dropped from the counts; the status stays the one the public summary gives.
  assert.deepEqual(statusRecord({ images: [null, 'x', { component: 'a', uncovered: 'CVE-1' }], errors: [] }, { now: NOW }),
    { ...none, status: 'findings', scannedCount: 1 });
  assert.deepEqual(statusRecord({ images: [null, 'x', { component: 'a' }], errors: [] }, { now: NOW }),
    { ...none, status: 'clean', scannedCount: 1 });
});

test('status-record mode writes the record to its file and logs no counts', () => {
  const dir = mkdtempSync(join(tmpdir(), 'rescan-record-'));
  const results = { generated_at: '2026-12-03T02:41:07.123Z', grype_db_built: '2026-12-02T00:28:53Z', errors: [],
    images: [image('ehr-api', [finding, { ...finding, id: 'CVE-11', severity: 'Critical' }]), image('gateway')] };
  writeFileSync(join(dir, 'results.json'), JSON.stringify(results));
  const script = new URL('./daily-image-rescan.mjs', import.meta.url).pathname;
  const env = { PATH: process.env.PATH };
  const out = execFileSync(process.execPath, [script, 'status-record', dir, join(dir, 'record.json')], { env, encoding: 'utf8' });
  assert.equal(out, 'Status record written for the admin page.\n');
  const record = JSON.parse(readFileSync(join(dir, 'record.json'), 'utf8'));
  // The committed approvals, whatever they are today, as in force at the run's generatedAt.
  assert.deepEqual(record, statusRecord(results, { approvalsExpireAt: approvalsExpireAt({ now: Date.parse(results.generated_at) }) }));
  assert.deepEqual([record.status, record.findingsHigh, record.findingsCritical], ['findings', 1, 1]);
  // No results at all: still a record, incomplete.
  const empty = mkdtempSync(join(tmpdir(), 'rescan-record-'));
  execFileSync(process.execPath, [script, 'status-record', empty, join(empty, 'record.json')], { env, encoding: 'utf8' });
  assert.equal(JSON.parse(readFileSync(join(empty, 'record.json'), 'utf8')).status, 'incomplete');
});

test('the public summary and issue carry the status alone', () => {
  const results = { run_url: 'run', images: [{ ...image('ehr-api', [finding]), revision: 'c'.repeat(40), image_uri: 'x@sha256:' + 'a'.repeat(64) },
    image('lab-api', [], 'ECR refused the pull')], index: { version_id: 'v7' } };
  const pub = publicSummary(results, { detail: 'encrypted', key: 'k', artifact: 'daily-image-rescan-report-1-1' });
  assert.deepEqual(pub.scanned, ['ehr-api']);
  // Not even how many: the counts go only to the AWS status record.
  assert.deepEqual(Object.keys(pub).sort(), ['artifact', 'detail', 'errors', 'findings_mac', 'generated_at', 'grype_db_built',
    'grype_version', 'not_scanned', 'run_url', 'scanned', 'status']);
  // The report job reads it back from the job output, or reports incomplete without one.
  assert.deepEqual(reportedSummary({ PUBLIC_SUMMARY: JSON.stringify(pub) }), pub);
  assert.equal(reportedSummary({ PUBLIC_SUMMARY: '' }).status, 'incomplete');
  const text = JSON.stringify(pub) + renderPublic(pub);
  for (const secret of ['CVE-9', 'zlib1g', '1.3.1', 'a'.repeat(12), 'c'.repeat(12), 'v7', 'no approved assessment'])
    assert.ok(!text.includes(secret), secret);
  assert.match(renderPublic(pub), /^<!-- daily-image-rescan status:incomplete findings:[a-f0-9]{16} -->/);
  assert.match(renderPublic(pub), /Not scanned: lab-api: ECR refused the pull/);
  assert.match(renderPublic(pub), /artifact `daily-image-rescan-report-1-1`, encrypted/);
  assert.match(renderPublic(publicSummary({ images: [image('ehr-api', [finding])] })), /findings:unkeyed[\s\S]*repository is public[\s\S]*DAILY_RESCAN_REPORT_CERT/);
  assert.match(renderPublic(publicSummary({ images: [image('gateway')] })), /No uncovered High or Critical finding in the images checked/);
});

test('an image not scanned gets a fixed public reason; the raw tool error stays in the encrypted report', () => {
  const digest = 'sha256:' + 'e'.repeat(64);
  const manifest = `Error response from daemon: manifest for 659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/ehr-api@${digest} not found: manifest unknown: OCI index found, but no matching manifest`;
  const keyError = "KeyError: 'libssl3'";
  const refused = 'ECR refused the pull (it needs ecr:BatchGetImage and ecr:GetDownloadUrlForLayer on this repository): Error response from daemon: pull access denied for 659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/lab-api';
  const results = { run_url: 'run', images: [image('ehr-api', [], manifest), image('lab-api', [], refused), image('pharmacy-api', [], keyError),
    image('gateway', [], 'Grype 0.120.0 report required, got 0.119.0'), image('identity-api', [], 'write /var/lib/docker/x: no space left on device')] };
  const pub = publicSummary(results);
  assert.deepEqual(pub.not_scanned, [
    { component: 'ehr-api', reason: 'the image was not found in ECR' },
    { component: 'lab-api', reason: 'ECR refused the pull (the release-read role needs ecr:BatchGetImage and ecr:GetDownloadUrlForLayer)' },
    { component: 'pharmacy-api', reason: 'the scan failed (the reason is in the encrypted report)' },
    { component: 'gateway', reason: 'the Grype report was incomplete or not from the pinned Grype' },
    { component: 'identity-api', reason: 'the runner ran out of disk space' }]);
  const lines = results.images.map(progressLine);
  assert.equal(lines[0], 'ehr-api: not scanned: the image was not found in ECR');
  assert.equal(lines[2], 'pharmacy-api: not scanned: the scan failed (the reason is in the encrypted report)');
  assert.equal(progressLine(image('gateway')), 'gateway: scanned');
  const text = JSON.stringify(pub) + renderPublic(pub) + lines.join('\n');
  for (const raw of ['KeyError', 'libssl3', 'sha256', 'e'.repeat(12), 'dkr.ecr', 'daemon', 'manifest unknown', '0.119.0', '/var/lib/docker'])
    assert.ok(!text.includes(raw), raw);
  // Every reason is one of a fixed set, whatever the tool printed.
  for (const raw of [manifest, keyError, refused, '', null, 'Traceback (most recent call last):', `docker: ${digest}`])
    assert.ok(!/sha256|KeyError|Traceback|docker:/.test(publicReason(raw)), String(raw));
  // The private report keeps the raw text for whoever decrypts it.
  const report = renderReport(results);
  assert.ok(report.includes("KeyError: 'libssl3'"));
  assert.ok(report.includes('manifest unknown'));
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

import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { assertGatewayVex, gatewayBoundFiles } from '../../scripts/production-backend-build.mjs';
import { APPROVAL_FILES, FINDINGS_BYTE_LIMIT, FINDINGS_ROW_LIMIT, FINDINGS_SCHEMA, GRYPE_VERSION, HEARTBEAT_STATUSES, ISSUE_LABEL, ISSUE_TITLE,
  REASON_CODES, STATUS_METRIC, STATUS_PARAMETER, advisoryUrl, approvalsExpireAt, assertCompleteReport, assessmentGap, finalize, findingsMac,
  findingsRecord, issueAction, judgeAssessed, judgeGateway, marker, notScannedCode, overallStatus, progressLine, publicReason, publicSummary,
  reconcileIssue, recordFor, renderPublic, renderReport, reportedSummary, severityCount, statusRecord } from './daily-image-rescan.mjs';

const NOW = Date.parse('2026-12-02T12:00:00Z');
const match = (id, name, version, severity = 'High', extra = {}) => ({
  vulnerability: { id, severity, namespace: 'debian:distro:debian:13', fix: { state: 'not-fixed', versions: [] },
    dataSource: `https://security-tracker.debian.org/tracker/${id}` },
  artifact: { name, version, type: 'deb', purl: `pkg:deb/debian/${name}@${version}?arch=arm64&distro=debian-13` }, ...extra });
const vexApplied = m => ({ ...m, appliedIgnoreRules: [{ namespace: 'vex', 'vex-status': 'not_affected' }] });
const policy = { expires_at: '2026-12-12T00:00:00+00:00', findings: [
  { id: 'CVE-1', packages: ['libc6'], versions: { libc6: '2.41' } },
  { id: 'CVE-2', packages: ['libssl3t64'], versions: { libssl3t64: '3.5.7' }, expires_at: '2026-12-01T00:00:00+00:00' },
  { id: 'CVE-3', packages: ['libc6'], versions: { libc6: '2.41' }, expires_at: '2026-12-12T00:00:00' },
  { id: 'CVE-4', packages: ['libc6'], versions: { libc6: '2.41' }, rationale: 'basis. Owner approval: PENDING OWNER APPROVAL.' }] };

test('the per-finding assessment rules are the release gate rules', () => {
  assert.equal(assessmentGap(match('CVE-1', 'libc6', '2.41'), policy, NOW), null);
  assert.match(assessmentGap(match('CVE-1', 'libc6', '2.41', 'Critical'), policy, NOW), /Critical/);
  assert.match(assessmentGap(match('CVE-1', 'libc6', '2.42'), policy, NOW), /no approved assessment/);
  assert.match(assessmentGap(match('CVE-9', 'libc6', '2.41'), policy, NOW), /no approved assessment/);
  assert.match(assessmentGap(match('CVE-2', 'libssl3t64', '3.5.7'), policy, NOW), /expired at 2026-12-01/);
  // A per-finding expiry without a time zone is treated as expired, as assess-staging-runtime.py does.
  assert.match(assessmentGap(match('CVE-3', 'libc6', '2.41'), policy, NOW), /expired/);
  // An entry still awaiting the owner's approval covers nothing, as assess-staging-runtime.py refuses it.
  assert.match(assessmentGap(match('CVE-4', 'libc6', '2.41'), policy, NOW), /awaits owner approval/);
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
  assert.ok(!/RESCAN_STATUS_ROLE_ARN|RESCAN_REPORT_BUCKET|put-parameter|put-metric-data|s3api/.test(scanCode));
  // Both scan-side AWS calls take the release-read session's credentials, the report and status
  // writes the status-writer's, and nothing else holds either.
  const uses = [...job.matchAll(/AWS_ACCESS_KEY_ID: \$\{\{ steps\.([a-z-]+)\.outputs/g)].map(m => m[1]);
  assert.deepEqual(uses, ['read-role', 'read-role', 'status-role', 'status-role']);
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
  assert.ok(!/id-token|configure-aws-credentials|AWS_|aws |RESCAN_STATUS_ROLE_ARN|RESCAN_REPORT_BUCKET|status-record|findings-record|s3api/.test(report));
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
  // Only the two write steps (report-write, then status-write) hold the credentials, and the status
  // write writes exactly the contract's parameter and metric.
  assert.deepEqual([...code.matchAll(/AWS_ACCESS_KEY_ID: \$\{\{ steps\.([a-z-]+)\.outputs/g)].map(m => m[1]), ['status-role', 'status-role']);
  const write = code.slice(code.indexOf('- id: status-write'));
  assert.match(write, new RegExp(`aws ssm put-parameter --region eu-west-1 --name ${STATUS_PARAMETER} --type String --overwrite`));
  assert.match(write, /--value "file:\/\/\$RUNNER_TEMP\/rescan-status\.json" > \/dev\/null/);
  assert.match(write, new RegExp(`put-metric-data --region eu-west-1 --namespace ${STATUS_METRIC.namespace} --metric-name ${STATUS_METRIC.name}`));
  assert.equal(write.match(/put-metric-data/g).length, 1);
  assert.equal(code.match(/put-metric-data/g).length, 1);
  // KMS appears only in the report write, as exactly its SSE-KMS arguments; never SecureString.
  const reportWrite = code.slice(code.indexOf('- id: report-write'), code.indexOf('- id: status-write'));
  const others = code.replace(reportWrite, '');
  assert.ok(!/SecureString|kms|cat |GITHUB_OUTPUT|GITHUB_ENV|GITHUB_STEP_SUMMARY/i.test(others));
  assert.ok(!/SecureString|cat |GITHUB_OUTPUT|GITHUB_ENV|GITHUB_STEP_SUMMARY/i.test(reportWrite));
  assert.deepEqual(reportWrite.match(/--server-side-encryption \S+|--ssekms-key-id \S+|--bucket-key-enabled/g),
    ['--server-side-encryption aws:kms', '--ssekms-key-id "$KEY_ARN"', '--bucket-key-enabled']);
  assert.equal(reportWrite.match(/kms/gi).length, 3); // aws:kms, --ssekms-key-id and RELEASE_KMS_KEY_ARN
  // A failed write warns but does not fail anything: status-record, findings-record, status-role,
  // report-write and status-write.
  assert.equal(code.match(/continue-on-error: true/g).length, 5);
  assert.match(code, /::warning::The rescan status could not be written to AWS/);
});

test('the rescan job saves the private findings report through the status-writer role, or skips with a notice', () => {
  const workflow = workflowText();
  const job = jobText(workflow, 'rescan', 'report');
  // One tarball, built once after finalize, feeds both the encrypted artifact and the report store.
  const ids = [...job.matchAll(/^ {6}- id: ([a-z-]+)$/gm)].map(m => m[1]);
  assert.deepEqual(ids.slice(ids.indexOf('finalize')), ['finalize', 'bundle', 'encrypt', 'upload', 'publish', 'status-record',
    'findings-record', 'status-role', 'report-write', 'status-write']);
  const bundle = job.slice(job.indexOf('- id: bundle'), job.indexOf('- id: encrypt'));
  assert.match(bundle, /if: always\(\)\n\s+continue-on-error: true\n/);
  assert.match(bundle, /\(cd "\$RESCAN_DIR" && find \. -type f \\\( -name '\*\.json' -o -name 'report\.md' \\\) -print0 \\\n\s+\| tar --null --files-from=- -czf "\$RUNNER_TEMP\/report\.tar\.gz"\)/);
  const encrypt = job.slice(job.indexOf('- id: encrypt'), job.indexOf('- id: upload'));
  assert.match(encrypt, /-in "\$RUNNER_TEMP\/report\.tar\.gz"/);
  assert.ok(!/(^|\s)(tar|rm) /m.test(encrypt), 'the encrypt step uses the bundle and leaves its removal to the cleanup step');
  const code = statusSteps(job).split('\n').filter(line => !/^\s*#/.test(line)).join('\n');
  assert.match(code, /- id: findings-record\n\s+name: [^\n]+\n\s+if: always\(\)\n\s+continue-on-error: true\n\s+run: node \.github\/scripts\/daily-image-rescan\.mjs findings-record "\$RESCAN_DIR" "\$RUNNER_TEMP\/rescan-findings\.json"\n/);
  // Unset bucket: a notice, and the report step does not run.
  assert.match(code, /if: always\(\) && vars\.RESCAN_STATUS_ROLE_ARN != '' && vars\.RESCAN_REPORT_BUCKET == ''\n\s+run: echo '::notice::Repository variable RESCAN_REPORT_BUCKET is not set/);
  const write = code.slice(code.indexOf('- id: report-write'), code.indexOf('- id: status-write'));
  assert.match(write, /if: always\(\) && vars\.RESCAN_REPORT_BUCKET != '' && steps\.status-role\.outcome == 'success' && steps\.findings-record\.outcome == 'success'\n\s+continue-on-error: true\n/);
  assert.match(write, /BUCKET: \$\{\{ vars\.RESCAN_REPORT_BUCKET \}\}\n\s+KEY_ARN: \$\{\{ vars\.RELEASE_KMS_KEY_ARN \}\}\n\s+OWNER: '659225405023'\n/);
  // Every aws call is silenced; only fixed lines are printed, and nothing names the bucket or key.
  assert.equal(write.match(/aws s3api put-object/g).length, 1);
  assert.match(write, /\$\{4:\+--if-none-match '\*'\} > \/dev\/null 2>&1\n/);
  assert.deepEqual(write.match(/echo .*/g), ["echo '::warning::The private findings report could not be saved.'; exit 1; }"]);
  assert.ok(!/echo [^']*\$/.test(write));
  // The cleanup step removes every plaintext file the steps above leave on the runner.
  assert.match(code, /- name: Remove the plaintext report files from the runner\n\s+if: always\(\)\n\s+run: rm -f "\$RUNNER_TEMP\/report\.tar\.gz" "\$RUNNER_TEMP\/rescan-findings\.json" "\$RUNNER_TEMP\/rescan-status\.json"\n/);
  assert.match(code, /::warning::The private findings report could not be saved to AWS \(repository variable RESCAN_REPORT_BUCKET\)/);
  // Nothing of the report reaches the report job, which keeps no AWS access.
  assert.equal(workflow.match(/RESCAN_REPORT_BUCKET/g).length, job.match(/RESCAN_REPORT_BUCKET/g).length);
});

// A step's own bash script, from its `run: |` block, to run with a stand-in aws.
const stepScript = (job, from, to) => {
  const step = job.slice(job.indexOf(from), job.indexOf(to));
  const lines = step.slice(step.indexOf('run: |\n') + 'run: |\n'.length).split('\n');
  const indent = lines[0].match(/^ */)[0];
  return lines.filter(line => line.startsWith(indent) || !line.trim()).map(line => line.slice(indent.length)).join('\n');
};

test('the write step puts the heartbeat only for a completed (clean or findings) rescan, and the record always', () => {
  const job = jobText(workflowText(), 'rescan', 'report');
  const script = stepScript(job, '- id: status-write', '- name: Report a failed AWS status write');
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

test('the report step writes the dated objects once, then latest, and prints nothing from AWS', () => {
  const job = jobText(workflowText(), 'rescan', 'report');
  const script = stepScript(job, '- id: report-write', '- id: status-write');
  const cleanup = job.slice(job.indexOf('- name: Remove the plaintext report files from the runner'));
  const remove = cleanup.match(/run: (rm -f .*)/)[1];
  const dir = mkdtempSync(join(tmpdir(), 'rescan-report-'));
  mkdirSync(join(dir, 'bin'));
  mkdirSync(join(dir, 'evidence'));
  // A stand-in aws that records each call's arguments, answers on stdout and stderr with text that
  // carries an ARN and the bucket (as AWS errors can), and fails the evidence put when asked to.
  writeFileSync(join(dir, 'bin', 'aws'), [
    '#!/bin/bash',
    'printf "%s\\n" "$(printf "%s|" "$@")" >> "$CALLS"',
    'echo "{\\"ETag\\": \\"x\\", \\"SSEKMSKeyId\\": \\"$KEY_ARN\\"}"',
    'echo "An error occurred (AccessDenied) when calling the PutObject operation: User: arn:aws:sts::659225405023:assumed-role/x is not authorized on $BUCKET" >&2',
    'case "$*" in *evidence.tar.gz*) [ -n "$FAIL_EVIDENCE" ] && exit 254 ;; esac',
    'exit 0', ''].join('\n'), { mode: 0o755 });
  const bucket = 'hid-test-rescan-reports-000000000000-eu-west-1';
  const keyArn = 'arn:aws:kms:eu-west-1:000000000000:key/00000000-0000-0000-0000-000000000000';
  const run = (name, extra = {}) => {
    const calls = join(dir, `${name}.calls`);
    writeFileSync(calls, '');
    writeFileSync(join(dir, 'rescan-findings.json'), '{"schema":"x"}\n');
    writeFileSync(join(dir, 'report.tar.gz'), 'tar');
    writeFileSync(join(dir, 'rescan-status.json'), '{}');
    writeFileSync(join(dir, 'evidence', 'report.md'), 'report');
    // In a directory with files, so an unquoted * would be expanded by the shell.
    const env = { PATH: `${join(dir, 'bin')}:${process.env.PATH}`, RUNNER_TEMP: dir, RESCAN_DIR: 'evidence', CALLS: calls,
      GITHUB_RUN_ID: '123', GITHUB_RUN_ATTEMPT: '2', BUCKET: bucket, KEY_ARN: keyArn, OWNER: '659225405023', ...extra };
    const result = spawnSync('bash', ['--noprofile', '--norc', '-eo', 'pipefail', '-c', script], { cwd: dir, env, encoding: 'utf8' });
    return { ...result, calls: readFileSync(calls, 'utf8').trim().split('\n').filter(Boolean).map(line => line.split('|').slice(0, -1)) };
  };
  const arg = (call, name) => (call.includes(name) ? call[call.indexOf(name) + 1] : null);
  const day = new Date().toISOString().slice(0, 10).replaceAll('-', '/');

  // Success: findings, report.md, evidence (each once only), then latest (overwritten each run).
  const ok = run('ok');
  assert.equal(ok.status, 0);
  assert.deepEqual(ok.calls.map(c => arg(c, '--key')), [`reports/daily/${day}/123-2/findings.json`, `reports/daily/${day}/123-2/report.md`,
    `reports/daily/${day}/123-2/evidence.tar.gz`, 'reports/latest.json']);
  assert.deepEqual(ok.calls.map(c => arg(c, '--body')), [join(dir, 'rescan-findings.json'), 'evidence/report.md', join(dir, 'report.tar.gz'),
    join(dir, 'rescan-findings.json')]);
  assert.deepEqual(ok.calls.map(c => arg(c, '--content-type')), ['application/json', 'text/markdown', 'application/gzip', 'application/json']);
  assert.deepEqual(ok.calls.map(c => arg(c, '--if-none-match')), ['*', '*', '*', null]);
  for (const call of ok.calls) {
    assert.deepEqual(call.slice(0, 2), ['s3api', 'put-object']);
    assert.equal(arg(call, '--bucket'), bucket);
    assert.equal(arg(call, '--expected-bucket-owner'), '659225405023');
    assert.equal(arg(call, '--server-side-encryption'), 'aws:kms');
    assert.equal(arg(call, '--ssekms-key-id'), keyArn);
    assert.ok(call.includes('--bucket-key-enabled'));
    assert.equal(arg(call, '--region'), 'eu-west-1');
  }
  // Nothing AWS answered reaches the log, not even on success.
  assert.equal(ok.stdout, '');
  assert.equal(ok.stderr, '');
  assert.ok(!existsSync(join(dir, 'rescan-findings.json')));

  // The evidence put fails: latest is not written, and the log has the one fixed warning only.
  const failed = run('failed', { FAIL_EVIDENCE: '1' });
  assert.equal(failed.status, 1);
  assert.deepEqual(failed.calls.map(c => arg(c, '--key').split('/').at(-1)), ['findings.json', 'report.md', 'evidence.tar.gz']);
  assert.equal(failed.stdout, '::warning::The private findings report could not be saved.\n');
  assert.equal(failed.stderr, '');
  for (const text of ['arn:', 'AccessDenied', bucket, '000000000000', 'SSEKMSKeyId', 'rescan-reports'])
    assert.ok(!(failed.stdout + failed.stderr).includes(text), text);
  // The cleanup step removes what the failed step left behind.
  execFileSync('bash', ['--noprofile', '--norc', '-eo', 'pipefail', '-c', remove], { env: { PATH: process.env.PATH, RUNNER_TEMP: dir } });
  for (const file of ['rescan-findings.json', 'report.tar.gz', 'rescan-status.json']) assert.ok(!existsSync(join(dir, file)), file);
});

test('the final step names only the private copies this run saved', () => {
  const job = jobText(workflowText(), 'rescan', 'report');
  const tail = job.slice(job.indexOf('- name: Fail unless every live image passes'));
  assert.match(tail, /SAVED: \$\{\{ steps\.report-write\.outcome == 'success' && 'report' \|\| '' \}\}\$\{\{ steps\.upload\.outcome == 'success' && 'artifact' \|\| '' \}\}\n/);
  const script = stepScript(tail + '\n', '- name: Fail unless every live image passes', '\n\n');
  const run = (STATUS, SAVED) => {
    try {
      return execFileSync('bash', ['--noprofile', '--norc', '-eo', 'pipefail', '-c', script],
        { env: { PATH: process.env.PATH, STATUS, SAVED }, encoding: 'utf8' });
    } catch (error) { return `exit ${error.status}: ${error.stdout}`; }
  };
  const report = 'the private findings report in AWS (admin System health page)', artifact = 'the encrypted artifact of this run';
  assert.equal(run('findings', 'reportartifact'), `exit 1: ::error::Images running in production have High or Critical findings with no approved statement; the details are in ${report} and ${artifact}.\n`);
  assert.match(run('findings', 'report'), new RegExp(`^exit 1: .*the details are in ${report.replace(/[()]/g, '\\$&')}\\.\\n$`));
  assert.match(run('findings', 'artifact'), /^exit 1: .*the details are in the encrypted artifact of this run\.\n$/);
  const neither = run('findings', '');
  assert.match(neither, /^exit 1: .*no private copy of the details was saved this run; see the warnings above\.\n$/);
  assert.ok(!neither.includes('AWS (admin'));
  assert.equal(run('clean', ''), 'No uncovered High or Critical finding in the images checked.\n');
  assert.match(run('incomplete', 'reportartifact'), /^exit 1: ::error::The rescan did not complete/);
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

test('the findings record is admin-shaped: fixed codes, no tool text, Critical first, capped', () => {
  const raw = (id, version, severity = 'High') => ({ ...finding, id, version, severity, purl: `pkg:deb/debian/zlib1g@${version}`,
    namespace: 'debian:distro:debian:12', code: 'NOT_ASSESSED', reason: `its approved assessment expired at 2026-12-01 KeyError /var/lib/docker` });
  const results = { run_url: 'run', generated_at: '2026-12-03T02:41:07.123Z', grype_db_built: '2026-12-02T00:28:53Z',
    grype_version: '0.120.0', rules_revision: 'b'.repeat(40), index: { key: 'production/current.json', version_id: 'v7', backend_release: 'J-0' },
    errors: [], images: [
      { ...image('lab-api', [raw('CVE-0000-0003', '1.3'), { ...raw('CVE-0000-0001', '1.3', 'Critical'), code: 'CRITICAL_NOT_ADMITTED',
        url: 'https://nvd.nist.gov/vuln/detail/CVE-0000-0001' }]), revision: 'c'.repeat(40), raw_high_critical: 4,
        image_uri: `659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/lab-api@sha256:${'a'.repeat(64)}` },
      { ...image('ehr-api', [raw('CVE-0000-0002', '1.3'), raw('CVE-0000-0002', '1.3'), { ...raw('CVE-0000-0004', '2.0'), code: 'SOMETHING_NEW',
        url: 'http://nvd.nist.gov/x', fix_state: 'odd', fix_versions: ['2.1', 7, 'x'.repeat(300)] }]), revision: 'd'.repeat(40), raw_high_critical: 2 },
      { ...image('workload-token-agent'), assessed_as: 'identity-api', revision: 'e'.repeat(40), raw_high_critical: 0 },
      image('gateway', [], "KeyError: 'libssl3' in /var/lib/docker/x"),
      image('pharmacy-api', [], 'Error response from daemon: pull access denied'),
      image('ocr-api', [], 'ECR refused the pull (it needs ecr:BatchGetImage): denied for 659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/ocr-api')] };
  const record = findingsRecord(results, { runId: '47', runAttempt: '1', approvalsExpireAt: '2026-12-12T00:00:00.000Z' });
  assert.deepEqual(Object.keys(record), ['schema', 'generatedAt', 'runId', 'runAttempt', 'status', 'grypeVersion', 'grypeDbBuilt',
    'rulesRevision', 'backendRelease', 'approvalsExpireAt', 'counts', 'services', 'findings', 'truncated', 'totalFindings']);
  assert.deepEqual({ ...record, services: undefined, findings: undefined }, { schema: FINDINGS_SCHEMA, generatedAt: '2026-12-03T02:41:07.123Z',
    runId: '47', runAttempt: 1, status: 'incomplete', grypeVersion: '0.120.0', grypeDbBuilt: '2026-12-02T00:28:53.000Z',
    rulesRevision: 'b'.repeat(40), backendRelease: 'J-0', approvalsExpireAt: '2026-12-12', counts: { scanned: 3, notScanned: 3, high: 3, critical: 1 },
    services: undefined, findings: undefined, truncated: false, totalFindings: 4 });
  // The counts are the status record's own.
  const status = statusRecord(results, { approvalsExpireAt: '2026-12-12T00:00:00.000Z' });
  assert.deepEqual(record.counts, { scanned: status.scannedCount, notScanned: status.notScannedCount, high: status.findingsHigh, critical: status.findingsCritical });
  assert.deepEqual(record.services, [
    { service: 'lab-api', assessedAs: null, scanned: true, notScannedCode: null, revision: 'c'.repeat(12), digestPrefix: 'a'.repeat(12), rawHighCritical: 4 },
    { service: 'ehr-api', assessedAs: null, scanned: true, notScannedCode: null, revision: 'd'.repeat(12), digestPrefix: 'a'.repeat(12), rawHighCritical: 2 },
    { service: 'workload-token-agent', assessedAs: 'identity-api', scanned: true, notScannedCode: null, revision: 'e'.repeat(12), digestPrefix: 'a'.repeat(12), rawHighCritical: 0 },
    { service: 'gateway', assessedAs: null, scanned: false, notScannedCode: 'SCAN_FAILED', revision: null, digestPrefix: 'a'.repeat(12), rawHighCritical: null },
    { service: 'pharmacy-api', assessedAs: null, scanned: false, notScannedCode: 'SCAN_FAILED', revision: null, digestPrefix: 'a'.repeat(12), rawHighCritical: null },
    { service: 'ocr-api', assessedAs: null, scanned: false, notScannedCode: 'ECR_PULL_REFUSED', revision: null, digestPrefix: 'a'.repeat(12), rawHighCritical: null }]);
  // Critical first, then service, then id; each component, CVE, package and version once.
  assert.deepEqual(record.findings.map(f => [f.severity, f.service, f.id]), [['Critical', 'lab-api', 'CVE-0000-0001'],
    ['High', 'ehr-api', 'CVE-0000-0002'], ['High', 'ehr-api', 'CVE-0000-0004'], ['High', 'lab-api', 'CVE-0000-0003']]);
  for (const row of record.findings) assert.deepEqual(Object.keys(row), ['service', 'id', 'severity', 'package', 'packageType', 'installed',
    'fixState', 'fixedIn', 'reasonCode', 'advisoryUrl']);
  assert.deepEqual(record.findings[0], { service: 'lab-api', id: 'CVE-0000-0001', severity: 'Critical', package: 'zlib1g', packageType: 'deb',
    installed: '1.3', fixState: 'fixed', fixedIn: ['1.3.1'], reasonCode: 'CRITICAL_NOT_ADMITTED', advisoryUrl: 'https://nvd.nist.gov/vuln/detail/CVE-0000-0001' });
  // An unknown code, fix state or off-allowlist link is never passed through.
  assert.deepEqual(record.findings[2], { service: 'ehr-api', id: 'CVE-0000-0004', severity: 'High', package: 'zlib1g', packageType: 'deb',
    installed: '2.0', fixState: 'unknown', fixedIn: ['2.1', 'x'.repeat(128)], reasonCode: 'UNKNOWN', advisoryUrl: null });
  assert.equal(record.findings[1].advisoryUrl, null); // example.invalid
  // Codes, not text: no reason text, tool output, image reference, full digest, purl or index version.
  const text = JSON.stringify(record);
  for (const raw of ['KeyError', '/var/lib/docker', 'dkr.ecr', 'sha256:', 'expired at', 'daemon', 'pkg:', 'debian:distro', 'v7',
    'a'.repeat(13), 'production/current.json'])
    assert.ok(!text.includes(raw), raw);
  // The CVE ids are there: this record is private.
  assert.ok(text.includes('CVE-0000-0001'));

  // No results at all: incomplete, nothing listed.
  assert.deepEqual(findingsRecord(null, { now: NOW }), { schema: FINDINGS_SCHEMA, generatedAt: new Date(NOW).toISOString(), runId: null,
    runAttempt: null, status: 'incomplete', grypeVersion: null, grypeDbBuilt: null, rulesRevision: null, backendRelease: null,
    approvalsExpireAt: null, counts: { scanned: 0, notScanned: 0, high: 0, critical: 0 }, services: [], findings: [], truncated: false, totalFindings: 0 });
  assert.deepEqual(findingsRecord({ images: [image('gateway')], errors: [] }, { runId: 'x/1', runAttempt: 0, now: NOW }).runId, null);

  // Capped at FINDINGS_ROW_LIMIT rows, Critical first, with the true total.
  const many = { generated_at: '2026-12-03T00:00:00Z', errors: [], images: [image('ehr-api', Array.from({ length: FINDINGS_ROW_LIMIT + 5 },
    (_, i) => ({ ...finding, id: `CVE-0000-${String(i).padStart(5, '0')}`, code: 'NOT_ASSESSED', severity: i === FINDINGS_ROW_LIMIT + 4 ? 'Critical' : 'High' })))] };
  const capped = findingsRecord(many);
  assert.equal(capped.findings.length, FINDINGS_ROW_LIMIT);
  assert.deepEqual([capped.truncated, capped.totalFindings, capped.counts.high, capped.counts.critical], [true, FINDINGS_ROW_LIMIT + 5, FINDINGS_ROW_LIMIT + 4, 1]);
  assert.equal(capped.findings[0].severity, 'Critical');
  // And at FINDINGS_BYTE_LIMIT bytes.
  const big = { generated_at: '2026-12-03T00:00:00Z', errors: [], images: [image('ehr-api', Array.from({ length: FINDINGS_ROW_LIMIT },
    (_, i) => ({ ...finding, id: `CVE-0000-${String(i).padStart(5, '0')}`, package: 'p'.repeat(300), version: 'v'.repeat(300),
      fix_versions: Array.from({ length: 12 }, () => 'f'.repeat(300)) })))] };
  const sized = findingsRecord(big);
  assert.ok(sized.truncated && sized.findings.length < FINDINGS_ROW_LIMIT && sized.findings.length > 0);
  assert.ok(Buffer.byteLength(JSON.stringify(sized)) <= FINDINGS_BYTE_LIMIT);
  assert.ok(sized.findings.every(f => f.package.length === 214 && f.installed.length === 128 && f.fixedIn.length === 10));
});

test('the findings record holds only rows identity-api can read', () => {
  // identity-api's rules (services/identity-api/src/admin/dashboard/security-findings.service.ts): one row it
  // cannot read makes the whole report unreadable, and the admin list goes blank.
  const NOT_PLAIN = /[\u0000-\u001f\u007f-\u009f\u200e\u200f\u202a-\u202e\u2066-\u2069]/;
  const readable = (value, max) => typeof value === 'string' && value.length > 0 && value.length <= max && value.trim() === value
    && !NOT_PLAIN.test(value);
  const row = (id, extra = {}) => ({ ...finding, id, code: 'NOT_ASSESSED', ...extra });
  const results = { generated_at: '2026-12-03T00:00:00Z', errors: [], images: [
    image('ehr-api', [row('CVE-0000-0001', { package: 'libstdc++6', version: '12.2.0-14+deb12u1', fix_versions: ['12.2.0-14+deb12u2'] }),
      row('CVE-0000-0002', { package: 'libssl3', version: '3.0.15-1~deb12u1', fix_versions: ['3.0.16-1~deb12u1', ' \u0085 '] }),
      row('CVE-0000-0003', { package: ' zlib1g\u202e\u0000', version: '1.3\t', type: 'not a type', fix_versions: ['\u2066 1.3.1 \u2069'] }),
      row('GHSA-2222-3333-4444', { type: 'go-module' }),
      row('CVE-0000-0005', { package: '' }), row('CVE-0000-0006', { version: null }), row('CVE-0000-0007', { package: '\u200e\u0007 ' }),
      row('not an id'), row(null), row('CVE-0000-0008\n')]),
    image('Not A Name', [row('CVE-0000-0009')]), image('../gateway', [], 'denied')] };
  const record = findingsRecord(results);
  // Debian and C++ versions and names keep their + and ~.
  assert.deepEqual(record.findings.map(f => [f.id, f.package, f.packageType, f.installed, f.fixedIn]), [
    ['CVE-0000-0001', 'libstdc++6', 'deb', '12.2.0-14+deb12u1', ['12.2.0-14+deb12u2']],
    ['CVE-0000-0002', 'libssl3', 'deb', '3.0.15-1~deb12u1', ['3.0.16-1~deb12u1']],
    // Control and bidirectional characters become spaces and the ends are trimmed; an unknown type is 'unknown'.
    ['CVE-0000-0003', 'zlib1g', 'unknown', '1.3', ['1.3.1']],
    ['GHSA-2222-3333-4444', 'zlib1g', 'go-module', '1.3', ['1.3.1']]]);
  // The rest are counted, so the page says the list is incomplete; report.md lists them.
  assert.deepEqual([record.totalFindings, record.truncated], [11, true]);
  // An image without a well-formed name is left out of the services list but still counted.
  assert.deepEqual(record.services.map(s => s.service), ['ehr-api']);
  assert.deepEqual([record.counts.scanned, record.counts.notScanned], [2, 1]);
  for (const f of record.findings) {
    assert.match(f.id, /^(CVE-\d{4}-\d{4,7}|GHSA(-[23456789cfghjmpqrvwx]{4}){3}|[A-Z][A-Z0-9]{1,15}-[A-Za-z0-9.:_-]{1,48})$/);
    assert.match(f.packageType, /^[A-Za-z0-9][A-Za-z0-9._+-]{0,31}$/);
    assert.ok(readable(f.package, 214) && readable(f.installed, 128) && f.fixedIn.every(v => readable(v, 128)), f.id);
  }
  // No row is dropped when everything is readable.
  const clean = findingsRecord({ errors: [], images: [image('ehr-api', [row('CVE-0000-0001')])] });
  assert.deepEqual([clean.findings.length, clean.totalFindings, clean.truncated], [1, 1, false]);
});

test('advisory links are kept only for https on the allowlist', () => {
  for (const url of ['https://nvd.nist.gov/vuln/detail/CVE-0000-0001', 'https://github.com/advisories/GHSA-0000-0000-0000',
    'https://security-tracker.debian.org/tracker/CVE-0000-0001', 'https://ubuntu.com/security/CVE-0000-0001',
    'https://security.alpinelinux.org/vuln/CVE-0000-0001', 'https://osv.dev/vulnerability/GHSA-0000-0000-0000'])
    assert.equal(advisoryUrl(url), url);
  for (const url of ['http://nvd.nist.gov/vuln/detail/CVE-0000-0001', 'https://github.com/someone/repo', 'https://ubuntu.com/download',
    'https://nvd.nist.gov.example.com/x', 'https://user:pass@nvd.nist.gov/x', 'https://nvd.nist.gov:8443/x', 'javascript:alert(1)',
    'https://example.invalid/CVE-9', 'nvd.nist.gov/x', `https://nvd.nist.gov/${'x'.repeat(600)}`, null, 7, ''])
    assert.equal(advisoryUrl(url), null, String(url));
});

test('every reason the rules give has a fixed code, and every not-scanned reason too', () => {
  // The judge*() fixtures above, each reason they can give.
  const covered = match('CVE-1', 'libc6', '2.41');
  const reviewed = { reviewed_not_affected: [{ id: 'CVE-1', package: 'libc6', version: '2.41', purl: covered.artifact.purl }] };
  const assessed = (m, options = {}) => judgeAssessed({ raw: { matches: [m] }, policy, now: NOW, assess: () => reviewed,
    rescanWithVex: () => ({ matches: [m], ignoredMatches: [] }), ...options });
  const codes = [
    [assessed(match('CVE-1', 'libc6', '2.41', 'Critical')), 'CRITICAL_NOT_ADMITTED'],
    [assessed(match('CVE-9', 'libc6', '2.41')), 'NOT_ASSESSED'],
    [assessed(match('CVE-2', 'libssl3t64', '3.5.7')), 'ASSESSMENT_EXPIRED'],
    [assessed(covered, { assess: () => { throw Object.assign(Error('RuntimeError: x'), { refusal: true }); } }), 'ASSESSMENT_REFUSED'],
    [assessed(covered), 'VEX_NOT_APPLIED'],
    [judgeGateway({ raw: { matches: [covered] }, vex: null }), 'GATEWAY_VEX_MISSING'],
    [judgeGateway({ raw: { matches: [covered] }, vex: {}, assertVex: () => { throw Error('expired'); } }), 'GATEWAY_VEX_UNUSABLE'],
    [judgeGateway({ raw: { matches: [covered] }, vexed: { matches: [covered], ignoredMatches: [] }, vex: {}, assertVex: () => {} }), 'VEX_NOT_APPROVED'],
    [judgeGateway({ raw: { matches: [covered] }, vexed: { matches: [], ignoredMatches: [covered] }, vex: {},
      assertVex: ignored => { if (ignored.length) throw Error('wrong'); } }), 'VEX_REFUSED']];
  for (const [found, code] of codes) {
    assert.equal(found.length, 1, code);
    assert.equal(found[0].code, code);
    // report.md keeps the text.
    assert.ok(found[0].reason.length > 10, code);
  }
  assert.deepEqual(codes.map(([, code]) => code), REASON_CODES);
  // Not scanned: the fixed public reasons, one code each, and SCAN_FAILED for anything else.
  for (const [error, code] of [['ECR refused the pull (x): denied', 'ECR_PULL_REFUSED'], ['manifest unknown', 'IMAGE_NOT_FOUND'],
    ['Not a digest-pinned production image', 'NOT_DIGEST_PINNED'], ['Not the Linux ARM64 image the gate assessed', 'NOT_ARM64'],
    ['Image has no source revision label', 'NO_REVISION_LABEL'], ['Exact image distribution cannot be established', 'DISTRO_UNKNOWN'],
    ['Grype 0.120.0 report required, got 0.119.0', 'GRYPE_INCOMPLETE'], ['write: no space left on device', 'RUNNER_DISK_FULL'],
    ["KeyError: 'libssl3'", 'SCAN_FAILED'], ['', 'SCAN_FAILED'], [null, 'SCAN_FAILED']])
    assert.equal(notScannedCode(error), code, String(error));
});

test('findings-record mode writes the record to its file and logs one line', () => {
  const dir = mkdtempSync(join(tmpdir(), 'rescan-findings-'));
  const results = { generated_at: '2026-12-03T02:41:07.123Z', grype_db_built: '2026-12-02T00:28:53Z', errors: [],
    images: [image('ehr-api', [{ ...finding, id: 'CVE-0000-0001', code: 'NOT_ASSESSED' }, { ...finding, id: 'CVE-0000-0002', severity: 'Critical' }]), image('gateway')] };
  writeFileSync(join(dir, 'results.json'), JSON.stringify(results));
  const script = new URL('./daily-image-rescan.mjs', import.meta.url).pathname;
  const env = { PATH: process.env.PATH, GITHUB_RUN_ID: '47', GITHUB_RUN_ATTEMPT: '2' };
  const out = execFileSync(process.execPath, [script, 'findings-record', dir, join(dir, 'findings.json')], { env, encoding: 'utf8' });
  assert.equal(out, 'Findings record written for the admin page.\n');
  const record = JSON.parse(readFileSync(join(dir, 'findings.json'), 'utf8'));
  // The committed approvals, whatever they are today, as in force at the run's generatedAt.
  assert.deepEqual(record, findingsRecord(results, { runId: '47', runAttempt: '2',
    approvalsExpireAt: approvalsExpireAt({ now: Date.parse(results.generated_at) }) }));
  assert.deepEqual([record.status, record.runId, record.runAttempt, record.counts.high, record.counts.critical], ['findings', '47', 2, 1, 1]);
  // It agrees with the status record of the same run.
  assert.equal(record.approvalsExpireAt, recordFor(results).approvalsExpireAt);
  // No results at all: still a record, incomplete.
  const empty = mkdtempSync(join(tmpdir(), 'rescan-findings-'));
  assert.equal(execFileSync(process.execPath, [script, 'findings-record', empty, join(empty, 'findings.json')], { env, encoding: 'utf8' }),
    'Findings record written for the admin page.\n');
  assert.equal(JSON.parse(readFileSync(join(empty, 'findings.json'), 'utf8')).status, 'incomplete');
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
  assert.match(renderPublic(pub), /Details: the private findings report in AWS \(admin System health page\), once it is set up, and the run's encrypted artifact `daily-image-rescan-report-1-1`\./);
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
  // The public text names the private report in fixed words only: never the bucket, a key or an ARN.
  for (const detail of ['encrypted', 'failed', 'withheld']) {
    const body = renderPublic(publicSummary({ images: [image('ehr-api', [finding])] }, { detail, artifact: 'daily-image-rescan-report-1-1' }));
    assert.match(body, /the private findings report in AWS \(admin System health page\)/, detail);
    for (const raw of ['rescan-reports', 's3://', 'arn:', 'reports/', '659225405023']) assert.ok(!body.includes(raw), `${detail}: ${raw}`);
  }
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

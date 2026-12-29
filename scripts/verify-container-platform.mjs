#!/usr/bin/env node

import assert from 'node:assert/strict'
import { readdir, readFile, stat } from 'node:fs/promises'
import { extname, join, relative, resolve } from 'node:path'
import { isTestFixturePath, normalizeVerificationPath } from './verification-paths.mjs'
import { dockerfileInstructions, nodeBuildImage, nodeRuntimeServices, nodeRuntimeStage } from './verify-node-runtime-base.mjs'

const repository = resolve(import.meta.dirname, '..')
const backends = [
  ['identity-api', 3001, true],
  ['ehr-api', 3002, true],
  ['lab-api', 3003, true],
  ['pharmacy-api', 3004, true],
  ['ocr-api', 3005, true],
  ['ocr-worker', null, false],
  ['outreach-api', 3006, true],
  ['notification-api', 3007, true],
  ['notification-worker', 3008, true],
  ['event-dispatcher', 3010, true],
  ['support-api', 3011, true],
]
// Each backend's production command; support-api ships plain ES modules (Q304 A review).
const backendCommand = service => service === 'support-api' ? 'CMD ["dist/main.mjs"]' : 'CMD ["dist/main.js"]'
const apps = ['web', 'ehr', 'lab', 'pharmacy', 'ocr', 'outreach', 'admin']
const bases = { web: '/', ehr: '/ehr/', lab: '/lab/', pharmacy: '/pharmacy/',
  ocr: '/migrate/', outreach: '/outreach/', admin: '/admin/' }
const unprivilegedNginxRuntime = 'nginxinc/nginx-unprivileged@sha256:782bb89768cc87b7f95c18b95baa1af250e5d451f26794f59363540161147c01'

const textExtensions = new Set([
  '', '.cjs', '.conf', '.css', '.env', '.example', '.html', '.js', '.json', '.jsx',
  '.md', '.mjs', '.nginx', '.sh', '.sql', '.template', '.ts', '.tsx', '.txt', '.xml', '.yaml', '.yml',
])
const skippedDirectories = new Set([
  '.git', '.codex', '.agents', 'node_modules', 'dist', 'coverage', '.cache', '.vite',
  '.turbo', 'test-results', 'playwright-report', 'upstream_snapshot',
])

async function walk(directory, options = {}) {
  const output = []
  for (const entry of await readdir(directory, { withFileTypes: true })) {
    if (entry.isDirectory() && skippedDirectories.has(entry.name)) continue
    const path = join(directory, entry.name)
    if (entry.isDirectory()) output.push(...await walk(path, options))
    else if (entry.isFile() && (!options.textOnly || textExtensions.has(extname(entry.name)))) output.push(path)
  }
  return output
}

function relativePath(path) { return relative(repository, path) }

function secretFindings(path, source) {
  const findings = []
  const highConfidence = [
    ['private-key', /-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----/],
    ['aws-access-key', /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/],
    ['private-service-key', /\b(?:SENTRY_AUTH_TOKEN|POSTHOG_(?:PERSONAL_API_KEY|PRIVATE_KEY)|SUPABASE_SERVICE_ROLE_KEY)\s*[:=]\s*['"][A-Za-z0-9_+\/.=-]{20,}['"]/i],
  ]
  for (const [rule, pattern] of highConfidence) if (pattern.test(source)) findings.push(`${relativePath(path)}:${rule}`)

  for (const match of source.matchAll(/postgres(?:ql)?:\/\/[^\s:'"/]+:([^@\s'"/]+)@/gi)) {
    const normalized = match[1].toLowerCase()
    const testFixture = isTestFixturePath(path)
    if (!testFixture && !/^(?:change-me|replace-me|password|postgres|test|testing|local|example|<[^>]+>)$/.test(normalized)) {
      findings.push(`${relativePath(path)}:embedded-database-password`)
    }
  }
  return findings
}

const dockerIgnore = await readFile(join(repository, '.dockerignore'), 'utf8')
for (const required of [
  '.git', '**/node_modules', '**/dist', '**/coverage', '**/.cache', '**/.env', '**/.env.*',
  '!**/.env.example', '**/.npmrc', '**/*.pem', '**/*.key', '**/*.crt', '**/*.jwt', '**/.aws',
  '**/aws-credentials', '**/workload-token.*', '**/secrets/**', '**/pgdata', '**/postgres-data',
  '**/*.sqlite', '**/*.dump', '**/*.heapsnapshot', '**/*.log', '**/.idea', '**/.vscode',
]) assert.ok(dockerIgnore.includes(required), `.dockerignore must exclude ${required}`)

for (const [service, port, hasHttpHealth] of backends) {
  const root = join(repository, 'services', service)
  const dockerfile = await readFile(join(root, 'Dockerfile'), 'utf8')
  const manifest = JSON.parse(await readFile(join(root, 'package.json'), 'utf8'))
  await stat(join(root, 'package-lock.json'))
  assert.match(manifest.engines?.node ?? '', />=22/, `${service} must declare Node 22 compatibility`)
  assert.ok((dockerfile.match(/^FROM /gm) ?? []).length >= 2, `${service} must use a multi-stage image`)
  // The build stage as BuildKit reads it, on the Node build image pinned by digest (its tag
  // carries the platform major, 22, which engines.node above and the Distroless runtime share).
  assert.ok(dockerfileInstructions(service, dockerfile).some(each => each.text === `FROM ${nodeBuildImage} AS build`),
    `${service} build Node must be the pinned ${nodeBuildImage} (platform major 22)`)
  assert.match(dockerfile, /npm ci/, `${service} must use its lockfile`)
  assert.match(dockerfile, /npm ci --omit=dev/, `${service} runtime must omit development dependencies`)
  // Q304 A: the final stage is FROM the reviewed node-runtime base (verify-node-runtime-base.mjs).
  const runtime = nodeRuntimeStage(service, dockerfile, 'runtime')
  assert.ok(dockerfile.endsWith(runtime), `${service} final stage must be the runtime`)
  assert.match(runtime, /USER 65532:65532/, `${service} runtime must be non-root`)
  // The runtime's own instructions as BuildKit reads them: a comment or another
  // instruction that merely contains the text does not count.
  const runtimeInstructions = keyword => dockerfileInstructions(service, runtime)
    .filter(each => each.keyword === keyword).map(each => each.text)
  assert.deepEqual(runtimeInstructions('CMD'), [backendCommand(service)], `${service} must use Distroless exec-form Node startup`)
  assert.doesNotMatch(runtime, /^RUN /m, `${service} final runtime must not include package-manager or build commands`)
  assert.deepEqual(runtimeInstructions('STOPSIGNAL'), ['STOPSIGNAL SIGTERM'], `${service} must receive its graceful stop signal`)
  assert.doesNotMatch(dockerfile, /COPY\s+\.\s+\./, `${service} must not copy the entire context`)
  assert.doesNotMatch(dockerfile, /chmod\s+777/, `${service} must not use world-writable permissions`)
  // These two exact Identity-image inputs are authored agent code and an empty
  // directory created in the dependency stage. No credential source is copied.
  const allowedAgentCopies = service === 'identity-api' ? new Set([
    'COPY --chown=65532:65532 services/workload-token-agent/src /app/services/workload-token-agent/src',
    'COPY --chown=65532:65532 --chmod=0700 --from=production-dependencies /var/run/hid/workload-tokens /var/run/hid/workload-tokens',
  ]) : new Set()
  const credentialCopies = dockerfile.split('\n').filter(line => !allowedAgentCopies.has(line)).join('\n')
  assert.doesNotMatch(credentialCopies, /COPY[^\n]*(?:workload|token|\.env|credential|secret)/i,
    `${service} must not copy credentials into the image`)
  if (service === 'identity-api') {
    assert.deepEqual((await readdir(join(repository, 'services/workload-token-agent/src'))).sort(),
      ['agent.mjs', 'health.mjs', 'main.mjs'], 'Only the reviewed credential-free agent source may enter the Identity image')
    for (const line of allowedAgentCopies) assert.ok(dockerfile.includes(line), 'Agent image source contract changed')
    assert.match(dockerfile, /VOLUME \["\/var\/run\/hid\/workload-tokens"\]/,
      'ECS must initialize the task volume from the owned image directory')
    assert.match(dockerfile, /chown 65532:65532 \/var\/run\/hid\/workload-tokens && chmod 0700/,
      'Only the runtime UID may access the initialized token directory')
  }
  if (port !== null) assert.match(dockerfile, new RegExp(`EXPOSE ${port}`), `${service} port mismatch`)
  else assert.doesNotMatch(dockerfile, /^EXPOSE /m, `${service} has no public HTTP port`)
  if (hasHttpHealth && service !== 'event-dispatcher') {
    const [healthcheck = ''] = runtimeInstructions('HEALTHCHECK')
    assert.match(healthcheck, /\/api\/v1\/health\/ready/, `${service} image health must use readiness`)
    assert.match(healthcheck, / CMD \["\/nodejs\/bin\/node", "-e", /,
      `${service} health tooling must use the Distroless Node runtime`)
  }
}

// Every service image, support-api included, and the EHR migration target use the
// reviewed node-runtime base: pinned Distroless Node less libssl3t64, libzstd1 and zlib1g.
const serviceDockerfiles = []
for (const entry of await readdir(join(repository, 'services'), { withFileTypes: true })) {
  if (entry.isDirectory() && await stat(join(repository, 'services', entry.name, 'Dockerfile')).then(() => true, () => false))
    serviceDockerfiles.push(entry.name)
}
assert.deepEqual(serviceDockerfiles.sort(), [...nodeRuntimeServices], 'every service Dockerfile must be held to the node-runtime base')
for (const service of nodeRuntimeServices) {
  const dockerfile = await readFile(join(repository, 'services', service, 'Dockerfile'), 'utf8')
  for (const target of service === 'ehr-api' ? ['migration', 'runtime'] : ['runtime']) nodeRuntimeStage(service, dockerfile, target)
}

const ehrDockerfile = await readFile(join(repository, 'services/ehr-api/Dockerfile'), 'utf8')
const ehrMigration = nodeRuntimeStage('ehr-api', ehrDockerfile, 'migration')
assert.deepEqual(dockerfileInstructions('ehr-api', ehrMigration).filter(each => each.keyword === 'CMD').map(each => each.text),
  ['CMD ["scripts/apply-migrations.mjs"]'], 'EHR must expose a controlled, separate migration job target')
const ehrRuntime = nodeRuntimeStage('ehr-api', ehrDockerfile, 'runtime')
assert.doesNotMatch(ehrRuntime, /services\/ehr-api\/(?:database|scripts)/,
  'the EHR API runtime image must not contain the migration executor or ledger')
// ORD-7: the migration image carries exactly the files the governed catalogue load reads, by name, at
// /app/docs/codes where load-catalog.mjs and the deploy tool's catalogue phase look: the sign-off
// (catalog-approvals.json), the Wave 0 codes (hid-lab-codes.json) and the two signed seed files. No other file under
// docs/codes (drafts never ship) and nothing else from docs/ reaches any stage; the runtime image carries none of it.
// A seed file may be named with a one-name pattern ("hid-medicines.jso[n]") so the image builds before it is signed.
const CATALOGUE_FILES = ['catalog-approvals.json', 'hid-lab-codes.json', 'hid-medicines.json', 'hid-lab-tests.json']
const copyInstructions = (text) => text.replace(/\\\n/g, ' ').split('\n').filter(line => /^\s*(?:COPY|ADD)\s/i.test(line))
  .map(line => {
    const words = line.trim().split(/\s+/).slice(1).filter(word => !word.startsWith('--'))
    return { line: line.trim(), fromStage: /\s--from=/.test(line), sources: words.slice(0, -1), destination: words.at(-1) }
  })
// "hid-medicines.jso[n]" is the name hid-medicines.json; any other pattern under docs/ is refused.
const oneName = (source) => source.replace(/\[([^\]\\])\]$/, '$1')
for (const copy of copyInstructions(ehrDockerfile).filter(copy => !copy.fromStage)) {
  for (const source of copy.sources) {
    const path = source.replace(/^\.\//, '').replace(/\/+$/, '')
    assert.ok(!['', '.', 'docs', 'docs/codes'].includes(path), `the EHR Dockerfile must not copy ${source} whole: "${copy.line}"`)
    if (!path.startsWith('docs/')) continue
    assert.ok(CATALOGUE_FILES.map(name => `docs/codes/${name}`).includes(oneName(path)) && !/[*?[\]]/.test(oneName(path)),
      `the EHR Dockerfile copies ${source}, which the catalogue load does not read: only ${CATALOGUE_FILES.join(', ')} under docs/codes ship`)
  }
}
const catalogueCopies = copyInstructions(ehrDockerfile).filter(copy => copy.sources.some(source => source.startsWith('docs/')))
assert.equal(catalogueCopies.length, 1, 'the EHR Dockerfile must copy the catalogue files in one instruction')
assert.ok(ehrMigration.includes(`\n${catalogueCopies[0].line}\n`) && /\nWORKDIR \/app\n/.test(ehrMigration)
  && catalogueCopies[0].destination === './docs/codes/' && catalogueCopies[0].line.includes('--chown=65532:65532'),
'the EHR migration image must carry the catalogue files at /app/docs/codes')
assert.deepEqual(catalogueCopies[0].sources.map(oneName), CATALOGUE_FILES.map(name => `docs/codes/${name}`),
  `the EHR migration image must carry exactly ${CATALOGUE_FILES.join(', ')} from docs/codes, by name`)
assert.doesNotMatch(ehrRuntime, /docs\//, 'the EHR API runtime image must not carry the catalogue files')
assert.ok((await readFile(join(repository, 'services/ehr-api/scripts/load-catalog.mjs'), 'utf8'))
  .includes("path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../../docs/codes')"),
'load-catalog.mjs must read /app/docs/codes in the migration image')
assert.match(await readFile(join(repository, 'scripts/production_deployment.py'), 'utf8'),
  /^CATALOG_SEEDS = \{"medicine":"\/app\/docs\/codes\/hid-medicines\.json","lab_test":"\/app\/docs\/codes\/hid-lab-tests\.json"\}$/m,
  'the deploy tool must load the signed seed files where the migration image carries them')
// The two named without a pattern must exist, or the image does not build.
for (const file of ['catalog-approvals.json', 'hid-lab-codes.json']) await stat(join(repository, 'docs/codes', file))

const workerDockerfile = await readFile(join(repository, 'services/ocr-worker/Dockerfile'), 'utf8')
assert.doesNotMatch(workerDockerfile, /HEALTHCHECK/, 'the portless OCR worker must use orchestrator/process lifecycle, not fake HTTP health')
const workerSource = await readFile(join(repository, 'services/ocr-worker/src/worker.ts'), 'utf8')
for (const contract of ['acceptingClaims = false', 'shutdown.abort', 'repository.close()', 'startLeaseRenewal']) {
  assert.ok(workerSource.includes(contract), `OCR worker shutdown/lease contract is missing ${contract}`)
}

const dispatcherDockerfile = await readFile(join(repository, 'services/event-dispatcher/Dockerfile'), 'utf8')
assert.match(dispatcherDockerfile, /HEALTHCHECK[\s\S]*\/api\/v1\/health\/ready/,
  'dispatcher image health must use readiness')
assert.match(dispatcherDockerfile, /CMD \["\/nodejs\/bin\/node", "-e"/,
  'dispatcher image health must use the Distroless Node runtime')
const dispatcherSource = await readFile(join(repository, 'services/event-dispatcher/src/dispatcher.ts'), 'utf8')
for (const contract of ['acceptingDispatch = false', 'drain_timeout', 'repository.close()', 'transportAbort.abort']) {
  assert.ok(dispatcherSource.includes(contract), `dispatcher graceful-drain contract is missing ${contract}`)
}

for (const app of apps) {
  const root = join(repository, 'apps', app)
  await stat(join(root, 'package-lock.json'))
  const manifest = JSON.parse(await readFile(join(root, 'package.json'), 'utf8'))
  assert.ok(manifest.scripts?.build, `${app} must have a production build command`)
  await stat(join(root, 'dist', 'index.html'))
  await stat(join(root, 'dist', 'service-worker.js'))
  await stat(join(root, 'dist', 'manifest.webmanifest'))
  const vite = await readFile(join(root, 'vite.config.ts'), 'utf8')
  if (app !== 'web') {
    assert.ok(vite.includes(bases[app]) && vite.includes('HID_PUBLIC_BASE'),
      `${app} must retain local base ${bases[app]} and accept the Cloudflare root-build override`)
  }
}

const webVite = await readFile(join(repository, 'apps/web/vite.config.ts'), 'utf8')
assert.match(webVite, /envPrefix:\s*\[['"]VITE_['"]\]/,
  'Web builds must expose only explicitly public VITE_* variables')
const allFrontendSource = (await walk(join(repository, 'apps'), { textOnly: true }))
  .filter((path) => normalizeVerificationPath(path).includes('/src/'))
for (const path of allFrontendSource) {
  const source = await readFile(path, 'utf8')
  assert.doesNotMatch(source, /(?:from\s+['"]pg['"]|DATABASE_URL|WORKLOAD_TOKEN_FILE|node:fs|scripts\/apply-migrations)/,
    `${relativePath(path)} imports backend-only runtime concerns`)
}

const gatewayDockerfile = await readFile(join(repository, 'gateway/Dockerfile'), 'utf8')
assert.ok(gatewayDockerfile.includes(`FROM ${unprivilegedNginxRuntime} AS configuration`),
  'gateway configuration stage must use the pinned unprivileged Nginx runtime')
assert.ok(gatewayDockerfile.includes(`FROM ${unprivilegedNginxRuntime} AS runtime`),
  'gateway final stage must use the pinned unprivileged Nginx runtime')
for (const app of apps) {
  assert.doesNotMatch(gatewayDockerfile, new RegExp(`apps/${app}/dist/`),
    `API-only gateway must not package the Cloudflare-hosted ${app} frontend`)
}
assert.match(gatewayDockerfile, /USER 101/, 'gateway must run as the unprivileged Nginx user')
assert.match(gatewayDockerfile, /USER 0[\s\S]*RUN apk del --no-cache curl\s+\\\s+&& apk add --no-cache 'pcre2=10\.49-r0' 'libexpat=2\.11\.0-r0' 'zlib=1\.4-r0' 'libx11=1\.8\.14-r0' 'brotli-libs=1\.2\.1-r0'\s+\\\s+'musl=1\.2\.6-r3' 'musl-utils=1\.2\.6-r3' 'libxslt=1\.1\.43-r4' 'libxml2=2\.13\.9-r5'\s+\\\s+'libssl3=3\.5\.10-r0' 'libcrypto3=3\.5\.10-r0'\s+\\\s+'busybox=1\.37\.0-r35' 'busybox-binsh=1\.37\.0-r35' 'ssl_client=1\.37\.0-r35'\s+\\\s+&& apk add --no-cache -X https:\/\/nginx\.org\/packages\/alpine\/v3\.24\/main\s+\\\s+'nginx=1\.30\.7-r1' 'nginx-module-njs=1\.30\.7\.1\.0\.2-r1' 'nginx-module-xslt=1\.30\.7-r1'\s+\\\s+'nginx-module-geoip=1\.30\.7-r1' 'nginx-module-image-filter=1\.30\.7-r1'/,
  'gateway must install the exact security patches from its signed Alpine and nginx.org repositories')
assert.doesNotMatch(gatewayDockerfile, /apk upgrade|--allow-untrusted|--no-check-certificate/,
  'gateway must not broadly upgrade packages or bypass package trust')
assert.equal([...gatewayDockerfile.matchAll(/^USER (.+)$/gm)].at(-1)?.[1], '101',
  'gateway security patch must restore the non-root runtime user')
assert.match(gatewayDockerfile, /EXPOSE 3000/)
assert.match(gatewayDockerfile, /HEALTHCHECK[\s\S]*gateway-health\/ready/)
assert.doesNotMatch(gatewayDockerfile, /(?:SENTRY_AUTH_TOKEN|POSTHOG_(?:PERSONAL_API_KEY|PRIVATE_KEY)|DATABASE_URL|WORKLOAD_TOKEN)/,
  'gateway build arguments must contain public browser configuration only')

const gatewayConfig = await readFile(join(repository, 'gateway/nginx.conf.template'), 'utf8')
for (const [route, upstream] of [
  ['/api/v1/auth', 'IDENTITY_API_UPSTREAM'], ['/api/v1/identity', 'IDENTITY_API_UPSTREAM'],
  ['/api/v1/audit', 'IDENTITY_API_UPSTREAM'], ['/api/v1/admin', 'IDENTITY_API_UPSTREAM'],
  ['/api/v1/commercial', 'IDENTITY_API_UPSTREAM'],
  ['/api/v1/ehr', 'EHR_API_UPSTREAM'], ['/api/v1/lab', 'LAB_API_UPSTREAM'],
  ['/api/v1/pharmacy', 'PHARMACY_API_UPSTREAM'], ['/api/v1/ocr', 'OCR_API_UPSTREAM'],
  ['/api/v1/outreach', 'OUTREACH_API_UPSTREAM'],
]) {
  const escaped = route.replaceAll('/', '\\/')
  const nginxVariable = `hid_${upstream.split('_')[0].toLowerCase()}_upstream`
  assert.match(gatewayConfig, new RegExp(`set \\$${nginxVariable} "\\$\\{${upstream}\\}";`),
    `gateway resolver variable must bind exactly ${upstream}`)
  assert.match(gatewayConfig, new RegExp(`location\\s+(?:=\\s+)?${escaped}\\s*\\{[^\\n]*proxy_pass \\$${nginxVariable};`),
    `production gateway ownership mismatch for ${route}`)
}
assert.doesNotMatch(gatewayConfig, /3010|EVENT_DISPATCHER/, 'dispatcher must not be browser-routed')
// The document scanner's routes are served by the internal load balancer only.
const ehrGateway = /location \^~ \/api\/v1\/ehr\/ \{([\s\S]*?)\n  \}/.exec(gatewayConfig)?.[1] ?? ''
assert.match(ehrGateway, /if \(\$uri ~\* "\^\/api\/v1\/ehr\/documents\/scan-\(events\|targets\)"\) \{ return 404; \}\n(?:\s*#.*\n)*\s*include \/etc\/nginx\/hid-proxy-headers\.conf;\n\s*proxy_pass \$hid_ehr_upstream;/,
  'the public gateway must refuse the document scanner routes before the EHR proxy')
// Staff record chat is nested in the ^~ EHR location (a regex location outside it is never reached),
// with its own rate-limit zone and a read timeout longer than ehr-api's 48-second staff turn.
const staffChatGateway = /\n    location ~\* "\^\/api\/v1\/ehr\/patients\/\[\^\/\]\+\/chat\/\?\$" \{([\s\S]*?)\n    \}/.exec(ehrGateway)?.[1] ?? ''
assert.match(gatewayConfig, /limit_req_zone \$binary_remote_addr zone=hid_staff_chat:1m rate=\d+r\/m;/,
  'staff record chat must have its own rate-limit zone')
for (const directive of [/limit_except POST \{ deny all; \}/, /limit_req zone=hid_staff_chat burst=\d+ nodelay;/,
  /proxy_read_timeout 50s;/, /include \/etc\/nginx\/hid-proxy-headers\.conf;/, /proxy_pass \$hid_ehr_upstream;/]) {
  assert.match(staffChatGateway, directive, `staff record chat location must keep ${directive}`)
}
assert.doesNotMatch(gatewayConfig.replace(ehrGateway, ''), /location ~\*? "?\^?\/api\/v1\/ehr\/patients/,
  'staff record chat must not be a regex location outside the ^~ EHR location')
for (const [app, base] of Object.entries(bases).filter(([name]) => name !== 'web')) {
  const route = base.slice(0, -1).replaceAll('/', '\\/')
  assert.doesNotMatch(gatewayConfig, new RegExp(`location ${route}\\/`),
    `${app} static routing belongs to Cloudflare, not the API-only AWS gateway`)
}
assert.match(gatewayConfig, /error_page 502 503 504 = @upstream_unavailable/)
assert.match(gatewayConfig, /UPSTREAM_UNAVAILABLE/)
// Q299 A: every location that proxies to ehr-api (EHR, patient chat, card-link records and Billing) replaces the
// server's error pages with 502 and 504 only, so ehr-api's own 503 and problem code pass through
// while any 502 or 504 there still answers UPSTREAM_UNAVAILABLE: nginx's own (ehr-api down or slow)
// and ehr-api's own (the lab request create's 502 LAB_HANDOFF_UNCONFIRMED); Q299 A covers 503s only.
const gatewayLocations = [...gatewayConfig.matchAll(/^  location ([^{\n]+?) \{(?: (.*) \}$|\n([\s\S]*?)\n  \}$)/gm)]
  .map(([, selector, oneLine, block]) => [selector, oneLine ?? block])
const ehrLocations = gatewayLocations.filter(([, body]) => /proxy_pass \$hid_ehr_upstream;/.test(body))
assert.deepEqual(ehrLocations.map(([selector]) => selector).sort(), [
  '= /api/v1/card-share/records', '= /api/v1/ehr', '= /api/v1/ehr/me/chat', '^~ /api/v1/commercial/bills', '^~ /api/v1/commercial/catalogue-items',
  '^~ /api/v1/commercial/hmo-receivables', '^~ /api/v1/commercial/outstanding', '^~ /api/v1/commercial/payment-settings',
  '^~ /api/v1/commercial/paystack', '^~ /api/v1/commercial/shifts', '^~ /api/v1/ehr/',
].sort(), 'the gateway locations that proxy to ehr-api changed; review their error pages')
for (const [selector, body] of ehrLocations) {
  assert.equal([...body.matchAll(/error_page ([^;]*);/g)].map((match) => match[1]).join('|'), '502 504 = @upstream_unavailable',
    `gateway location ${selector} must pass ehr-api's own 503 through (error_page 502 504 = @upstream_unavailable only)`)
}
for (const [selector, body] of gatewayLocations.filter(([, body]) => /proxy_pass /.test(body) && !/proxy_pass \$hid_ehr_upstream;/.test(body))) {
  assert.doesNotMatch(body, /error_page/, `gateway location ${selector} must keep the server's 502/503/504 interception`)
}
// The gateway's own 503 repeats every server-level security header: its add_header replaces them.
const serverSecurityHeaders = [...gatewayConfig.matchAll(/^  add_header (.+ always);$/gm)].map((match) => match[1])
assert.deepEqual(serverSecurityHeaders.map((header) => header.split(' ')[0]),
  ['X-Content-Type-Options', 'Referrer-Policy', 'Permissions-Policy', 'Cross-Origin-Opener-Policy'])
const upstreamUnavailable = /location @upstream_unavailable \{([\s\S]*?)\n  \}/.exec(gatewayConfig)?.[1] ?? ''
for (const header of serverSecurityHeaders) {
  assert.ok(upstreamUnavailable.includes(`\n    add_header ${header};`),
    `the gateway's own 503 (@upstream_unavailable) must repeat the security header ${header}`)
}
assert.match(upstreamUnavailable, /add_header Cache-Control "no-store" always;/)
// The support Health ID check (0109) answers which Health IDs are issued: internal load balancer only.
const identityGateway = /location \^~ \/api\/v1\/identity\/ \{([\s\S]*?)\n  \}/.exec(gatewayConfig)?.[1] ?? ''
assert.match(identityGateway, /if \(\$uri ~\* "\^\/api\/v1\/identity\/service\/support\/"\) \{ return 404; \}\n(?:\s*#.*\n)*\s*include \/etc\/nginx\/hid-proxy-headers\.conf;\n\s*proxy_pass \$hid_identity_upstream;/,
  'the public gateway must refuse the support Health ID check before the Identity proxy')
const proxyHeaders = await readFile(join(repository, 'gateway/proxy-headers.conf'), 'utf8')
assert.match(proxyHeaders, /X-Forwarded-For \$remote_addr/, 'gateway must overwrite caller-supplied forwarding chains')
assert.match(proxyHeaders, /Origin \$http_origin/)
assert.match(proxyHeaders, /X-CSRF-Token \$http_x_csrf_token/)

const databaseRoots = backends.map(([service]) => join(repository, 'services', service, 'src'))
const databaseSources = (await Promise.all(databaseRoots.map((path) => walk(path, { textOnly: true })))).flat()
for (const path of databaseSources) {
  const source = await readFile(path, 'utf8')
  assert.doesNotMatch(source, /rejectUnauthorized\s*:\s*false/,
    `${relativePath(path)} disables TLS verification`)
}
for (const service of ['identity-api', 'ehr-api', 'lab-api', 'pharmacy-api', 'ocr-api', 'outreach-api']) {
  const environment = await readFile(join(repository, 'services', service, 'src/config/environment.ts'), 'utf8')
  assert.match(environment, /DATABASE_SSL_ROOT_CERT_BASE64/, `${service} must accept a trusted PostgreSQL CA`)
  assert.match(environment, /TLS is required in production|Production .*database TLS is required/,
    `${service} must fail closed without production database TLS`)
  assert.match(environment, /NODE_TLS_REJECT_UNAUTHORIZED/,
    `${service} must reject a process-wide TLS verification bypass in production`)
  assert.match(environment, /sslmode[\s\S]*sslrootcert/,
    `${service} must detect database URL TLS overrides`)
  assert.match(environment, /must not override(?: the dedicated)? verified TLS configuration/,
    `${service} must reject database URL TLS overrides in production`)
  assert.match(environment, /TRUST_PROXY_CIDRS/, `${service} must use an explicit proxy trust boundary`)
}

for (const [service, configurationPath] of [
  ['ocr-worker', 'src/config.ts'],
  ['event-dispatcher', 'src/config.ts'],
  ['notification-worker', 'src/config.ts'],
]) {
  const environment = await readFile(join(repository, 'services', service, configurationPath), 'utf8')
  assert.match(environment, /NODE_TLS_REJECT_UNAUTHORIZED/,
    `${service} must reject a process-wide TLS verification bypass in production`)
  assert.match(environment, /sslmode[\s\S]*sslrootcert/,
    `${service} must detect database URL TLS overrides`)
  assert.match(environment, /must not override(?: the dedicated)? verified TLS configuration/,
    `${service} must reject database URL TLS overrides in production`)
}

for (const service of ['ehr-api', 'lab-api', 'pharmacy-api', 'ocr-api', 'outreach-api']) {
  const sources = (await walk(join(repository, 'services', service, 'src'), { textOnly: true }))
    .filter((path) => /workload|integration/i.test(path))
  const combined = (await Promise.all(sources.map((path) => readFile(path, 'utf8')))).join('\n')
  assert.match(combined, /readFile\s*\(/, `${service} must read rotating workload credentials from files`)
  assert.match(combined, /stat\s*\(/, `${service} must validate mounted workload token files`)
}

const contextFiles = await walk(repository, { textOnly: true })
const contextFindings = []
for (const path of contextFiles) {
  const metadata = await stat(path)
  if (metadata.size > 2_000_000) continue
  contextFindings.push(...secretFindings(path, await readFile(path, 'utf8')))
}
assert.deepEqual(contextFindings, [], `secret-like build-context findings: ${contextFindings.join(', ')}`)

const builtRoots = [
  ...apps.map((app) => join(repository, 'apps', app, 'dist')),
  ...backends.map(([service]) => join(repository, 'services', service, 'dist')),
]
const builtFiles = (await Promise.all(builtRoots.map((path) => walk(path, { textOnly: true })))).flat()
const builtFindings = []
for (const path of builtFiles) builtFindings.push(...secretFindings(path, await readFile(path, 'utf8')))
assert.deepEqual(builtFindings, [], `secret-like built-artifact findings: ${builtFindings.join(', ')}`)

process.stdout.write(JSON.stringify({
  status: 'passed',
  backendArtifacts: backends.length,
  frontendArtifacts: apps.length,
  gatewayArtifact: 'gateway/Dockerfile',
  contextFilesScanned: contextFiles.length,
  builtFilesScanned: builtFiles.length,
  secretFindings: 0,
  packaging: Object.fromEntries(apps.map((app) => [app, 'cloudflare-worker-static-assets'])),
}) + '\n')

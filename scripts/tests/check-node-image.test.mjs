import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import { gzipSync } from 'node:zlib'
import {
  assertPassedCheck, checkNodeImage, expectedConfig, ImageError, InputError, main, mergeLayers, nodeImageComponents, nodeImageTarget,
  readImageArchive, readTar, resolveInImage,
} from '../check-node-image.mjs'
import { finalStageEnv, nodeRuntimeServices } from '../verify-node-runtime-base.mjs'

const repository = join(import.meta.dirname, '..', '..')
const dockerfile = service => readFileSync(join(repository, 'services', service, 'Dockerfile'), 'utf8')
const sha = bytes => createHash('sha256').update(bytes).digest('hex')
const revision = '0061fe46975239ab7f217b767b11cc17e09d7d36'
const targets = [...nodeRuntimeServices, 'database-migration']
const serviceOf = component => component === 'database-migration' ? 'ehr-api' : component

// ---- tar and archive builders ---------------------------------------------------------
const flags = { file: '0', dir: '5', symlink: '2', hardlink: '1', char: '3', block: '4', fifo: '6' }
const octalField = (buffer, start, length, value) => buffer.write(`${value.toString(8).padStart(length - 1, '0')}\0`, start, length, 'latin1')
function header({ name, prefix = '', mode = 0o644, uid = 0, gid = 0, size = 0, flag = '0', linkname = '', magic = 'posix', devmajor = 0, devminor = 0 }) {
  const block = Buffer.alloc(512)
  block.write(name, 0, 100, 'latin1')
  octalField(block, 100, 8, mode)
  octalField(block, 108, 8, uid)
  octalField(block, 116, 8, gid)
  octalField(block, 124, 12, size)
  octalField(block, 136, 12, 1733400000)
  block.write(flag, 156, 1, 'latin1')
  block.write(linkname, 157, 100, 'latin1')
  block.write(magic === 'posix' ? 'ustar\u000000' : 'ustar  \u0000', 257, 8, 'latin1')
  block.write('root', 265, 32, 'latin1')
  block.write('root', 297, 32, 'latin1')
  octalField(block, 329, 8, devmajor)
  octalField(block, 337, 8, devminor)
  if (prefix) block.write(prefix, 345, 155, 'latin1')
  block.fill(0x20, 148, 156)
  let sum = 0
  for (const byte of block) sum += byte
  block.write(`${sum.toString(8).padStart(6, '0')}\0 `, 148, 8, 'latin1')
  return block
}
const pad = data => Buffer.concat([data, Buffer.alloc((512 - data.length % 512) % 512)])
function paxData(records) {
  return Buffer.concat(Object.entries(records).map(([key, value]) => {
    const body = Buffer.byteLength(` ${key}=${value}\n`, 'latin1')
    let length = body + 1
    while (String(length).length + body !== length) length = String(length).length + body
    return Buffer.from(`${length} ${key}=${value}\n`, 'latin1')
  }))
}
// specs: { path, type, mode, uid, gid, content, linkname, xattrs, devmajor, devminor, flag }
function tar(specs, { magic = 'posix', long = 'prefix' } = {}) {
  const blocks = []
  for (const spec of specs) {
    const type = spec.type ?? 'file'
    const content = Buffer.from(spec.content ?? '', 'latin1')
    let name = type === 'dir' && !spec.path.endsWith('/') ? `${spec.path}/` : spec.path
    let prefix = ''
    const pax = {}
    for (const [key, value] of Object.entries(spec.xattrs ?? {})) pax[`SCHILY.xattr.${key}`] = value
    if (Buffer.byteLength(name, 'latin1') > 100) {
      if (long === 'pax') {
        pax.path = name
        name = name.slice(0, 99)
      } else if (long === 'gnu') {
        blocks.push(header({ name: '././@LongLink', flag: 'L', size: name.length + 1, magic: 'gnu' }), pad(Buffer.from(`${name}\0`, 'latin1')))
        name = name.slice(0, 100)
      } else {
        const cut = [...name].findIndex((char, index) => char === '/' && index <= 155 && name.length - index - 1 <= 100)
        assert.ok(cut > 0, name)
        prefix = name.slice(0, cut)
        name = name.slice(cut + 1)
      }
    }
    if (Object.keys(pax).length) {
      const data = paxData(pax)
      blocks.push(header({ name: 'PaxHeaders/entry', flag: 'x', size: data.length }), pad(data))
    }
    blocks.push(header({ name, prefix, mode: spec.mode ?? (type === 'dir' ? 0o755 : 0o644), uid: spec.uid ?? 0, gid: spec.gid ?? spec.uid ?? 0,
      size: type === 'file' ? content.length : 0, flag: spec.flag ?? flags[type], linkname: spec.linkname ?? '', magic: spec.magic ?? magic,
      devmajor: spec.devmajor ?? 0, devminor: spec.devminor ?? 0 }))
    if (type === 'file' && content.length) blocks.push(pad(content))
  }
  blocks.push(Buffer.alloc(1024))
  return Buffer.concat(blocks)
}
const layer = (specs, options) => {
  const bytes = tar(specs, options)
  return { bytes, entries: readTar(bytes), diffId: `sha256:${sha(bytes)}` }
}
// The files of a docker save archive (OCI layout plus manifest.json), in order.
function archiveFiles({ config, layers, gzip = [], diffIds }) {
  const blobs = layers.map((each, index) => gzip.includes(index) ? gzipSync(each.bytes) : each.bytes)
  const fullConfig = { ...config, rootfs: { type: 'layers', diff_ids: diffIds ?? layers.map(each => each.diffId) } }
  const configBytes = Buffer.from(JSON.stringify(fullConfig))
  const blob = bytes => `blobs/sha256/${sha(bytes)}`
  const ociManifest = Buffer.from(JSON.stringify({ schemaVersion: 2, mediaType: 'application/vnd.oci.image.manifest.v1+json',
    config: { digest: `sha256:${sha(configBytes)}`, size: configBytes.length }, layers: blobs.map(bytes => ({ digest: `sha256:${sha(bytes)}`, size: bytes.length })) }))
  const files = new Map([[blob(configBytes), configBytes], ...blobs.map(bytes => [blob(bytes), bytes]), [blob(ociManifest), ociManifest]])
  return [
    ['blobs/sha256', null], ...files,
    ['index.json', Buffer.from(JSON.stringify({ schemaVersion: 2, manifests: [{ digest: `sha256:${sha(ociManifest)}` }] }))],
    ['manifest.json', Buffer.from(JSON.stringify([{ Config: blob(configBytes), RepoTags: [`hid-ci/x:${revision}`], Layers: blobs.map(blob) }]))],
    ['oci-layout', Buffer.from('{"imageLayoutVersion":"1.0.0"}')],
  ]
}
const packArchive = files => tar([{ path: 'blobs', type: 'dir' }, ...files.map(([path, bytes]) => bytes === null
  ? { path, type: 'dir' } : { path, content: bytes.toString('latin1') })])

// ---- node-runtime and the good image of each target ------------------------------------
const distrolessConfig = Object.freeze({
  Env: ['PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin', 'SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt'],
  User: '0', WorkingDir: '/', Entrypoint: ['/nodejs/bin/node'],
})
const libs = 'usr/lib/aarch64-linux-gnu'
const baseLayer = () => layer([
  { path: './', type: 'dir' }, { path: './etc', type: 'dir' }, { path: 'etc/passwd', content: 'root:x:0:0\nnonroot:x:65532:65532\n' },
  { path: 'etc/ssl', type: 'dir' }, { path: 'etc/ssl/certs', type: 'dir' }, { path: 'etc/ssl/certs/ca-certificates.crt', content: 'CERTS' },
  { path: 'nodejs', type: 'dir' }, { path: 'nodejs/bin', type: 'dir' }, { path: 'nodejs/bin/node', mode: 0o755, content: 'NODE-ELF-1' },
  { path: 'tmp', type: 'dir', mode: 0o1777 }, { path: 'home', type: 'dir' }, { path: 'home/nonroot', type: 'dir', mode: 0o700, uid: 65532 },
  { path: 'var', type: 'dir' }, { path: 'var/run', type: 'dir' }, { path: 'dev', type: 'dir' },
  { path: 'usr', type: 'dir' }, { path: 'usr/lib', type: 'dir' }, { path: libs, type: 'dir' }, { path: 'lib', type: 'symlink', linkname: 'usr/lib' },
  { path: `${libs}/libssl.so.3`, content: 'SSL' }, { path: `${libs}/libc.so.6`, content: 'LIBC' },
  { path: `${libs}/libz.so.1.3.1`, content: 'ZLIB' }, { path: `${libs}/libz.so.1`, type: 'symlink', linkname: 'libz.so.1.3.1' },
], { magic: 'gnu' })
const stripLayer = () => layer([{ path: libs, type: 'dir' }, { path: `${libs}/.wh.libssl.so.3` }, { path: `${libs}/.wh.libz.so.1` },
  { path: `${libs}/.wh.libz.so.1.3.1` }])
const parsed = (config, layers, top = {}) => ({
  id: `sha256:${sha(JSON.stringify(config))}`,
  config: { architecture: 'arm64', os: 'linux', ...top, config, rootfs: { type: 'layers', diff_ids: layers.map(each => each.diffId) } },
  layers: layers.map(each => each.entries),
})
const runtimeLayers = () => [baseLayer(), stripLayer()]
const nodeRuntime = (config = distrolessConfig) => parsed(config, runtimeLayers())
const owned = { uid: 65532 }
function appLayer(component, extra = [], options) {
  const service = serviceOf(component)
  const root = `app/services/${service}`
  return layer([
    { path: 'app', type: 'dir' }, { path: 'app/services', type: 'dir' }, { path: root, type: 'dir' },
    { path: `${root}/dist`, type: 'dir', ...owned }, { path: `${root}/dist/main.js`, content: 'main', ...owned },
    { path: `${root}/node_modules`, type: 'dir', ...owned }, { path: `${root}/node_modules/x`, type: 'dir', ...owned },
    { path: `${root}/node_modules/x/bin.js`, content: 'bin', ...owned, mode: 0o755 },
    { path: `${root}/node_modules/.bin`, type: 'dir', ...owned }, { path: `${root}/node_modules/.bin/x`, type: 'symlink', linkname: '../x/bin.js', ...owned },
    { path: `${root}/node_modules/@hid`, type: 'dir', ...owned },
    { path: `${root}/node_modules/@hid/server-telemetry`, type: 'symlink', linkname: '../../../../packages/server-telemetry', ...owned },
    { path: 'app/packages', type: 'dir', ...owned }, { path: 'app/packages/server-telemetry', type: 'dir', ...owned },
    { path: 'app/packages/server-telemetry/dist', type: 'dir', ...owned }, { path: 'app/packages/server-telemetry/dist/index.js', content: 'telemetry', ...owned },
    ...extra,
  ], options)
}
const tokenLayer = (overrides = {}) => layer([{ path: 'var', type: 'dir' }, { path: 'var/run', type: 'dir' },
  { path: 'var/run/hid', type: 'dir', ...owned, ...overrides.parent }, { path: 'var/run/hid/workload-tokens', type: 'dir', ...owned, ...overrides.tokens },
  ...overrides.extra ?? []])
function goodConfig(component) {
  const expected = Object.fromEntries(Object.entries(expectedConfig(component, dockerfile(serviceOf(component)), distrolessConfig))
    .filter(([, value]) => value !== undefined))
  return { ...expected, Labels: { 'org.opencontainers.image.revision': revision, 'org.opencontainers.image.source': 'https://github.com/D-Eminence/hid-system' } }
}
const goodLayers = component => [...runtimeLayers(), appLayer(component), ...component === 'identity-api' ? [tokenLayer()] : []]
const goodImage = (component, { config = goodConfig(component), layers = goodLayers(component), top } = {}) => parsed(config, layers, top)
const check = (component, image, runtime = nodeRuntime()) =>
  checkNodeImage({ component, dockerfile: dockerfile(serviceOf(component)), image, nodeRuntime: runtime, revision })
const passes = (result, name = '') => assert.deepEqual(result.problems, [], name)
const fails = (result, pattern, name = String(pattern)) =>
  assert.ok(result.problems.some(each => pattern.test(each)), `${name}: no problem matches ${pattern}; got ${JSON.stringify(result.problems)}`)
const withConfig = (component, change) => { const config = structuredClone(goodConfig(component)); change(config); return goodImage(component, { config }) }
const withLayers = (component, ...extra) => goodImage(component, { layers: [...goodLayers(component), ...extra] })

// ---- 1. the expected config, from the real Dockerfiles ----------------------------------
const health = (interval, timeout, startPeriod, retries) => ({ Interval: interval * 1e9, Timeout: timeout * 1e9, StartPeriod: startPeriod * 1e9, Retries: retries })
const table = {
  'identity-api': ['dist/main.js', 3001, health(30, 10, 10, 3), true],
  'ehr-api': ['dist/main.js', 3002, health(30, 10, 10, 3)],
  'lab-api': ['dist/main.js', 3003, health(30, 10, 10, 3)],
  'pharmacy-api': ['dist/main.js', 3004, health(30, 10, 10, 3)],
  'ocr-api': ['dist/main.js', 3005, health(30, 10, 10, 3)],
  'ocr-worker': ['dist/main.js', null, null],
  'outreach-api': ['dist/main.js', 3006, health(30, 10, 10, 3)],
  'notification-api': ['dist/main.js', 3007, health(30, 10, 10, 3)],
  'notification-worker': ['dist/main.js', 3008, health(30, 15, 10, 3)],
  'event-dispatcher': ['dist/main.js', 3010, health(30, 15, 10, 3)],
  'support-api': ['dist/main.mjs', 3011, health(30, 10, 10, 3)],
  'database-migration': ['scripts/apply-migrations.mjs', null, null],
}
test('the expected config of all 12 targets, from the real Dockerfiles', () => {
  assert.deepEqual(Object.keys(table).toSorted(), targets.toSorted())
  for (const [component, [cmd, port, healthcheck, volume]] of Object.entries(table)) {
    const service = serviceOf(component)
    const expected = expectedConfig(component, dockerfile(service), distrolessConfig)
    const { Test, ...timing } = expected.Healthcheck ?? {}
    assert.deepEqual({ ...expected, Healthcheck: healthcheck ? timing : undefined }, {
      User: '65532:65532', Entrypoint: ['/nodejs/bin/node'], Env: [...distrolessConfig.Env, ...finalStageEnv(service)], Cmd: [cmd],
      WorkingDir: `/app/services/${service}`, ExposedPorts: port ? { [`${port}/tcp`]: {} } : undefined,
      Volumes: volume ? { '/var/run/hid/workload-tokens': {} } : undefined,
      StopSignal: component === 'database-migration' ? undefined : 'SIGTERM', Healthcheck: healthcheck ?? undefined, ArgsEscaped: true,
    }, component)
    if (healthcheck) {
      assert.deepEqual(Test.slice(0, 3), ['CMD', '/nodejs/bin/node', '-e'], component)
      assert.match(Test[3], /\/api\/v1\/health\/ready/, component)
    }
  }
  assert.deepEqual(expectedConfig('event-dispatcher', dockerfile('event-dispatcher'), distrolessConfig).Env.slice(2),
    ['NODE_ENV=production', 'EVENT_DISPATCHER_STATUS_HOST=0.0.0.0'])
  assert.deepEqual(nodeImageTarget('database-migration'), { component: 'database-migration', service: 'ehr-api', target: 'migration', dockerfile: 'services/ehr-api/Dockerfile' })
  for (const component of ['gateway', 'unknown', '../ehr-api']) assert.throws(() => nodeImageTarget(component), InputError, component)
  // A Dockerfile outside the node-runtime contract is an input error.
  assert.throws(() => expectedConfig('ehr-api', dockerfile('ehr-api').replace('USER 65532:65532\nEXPOSE', 'USER 0\nEXPOSE'), distrolessConfig), InputError)
})

// The configs of #394's CI images (run 47426643594, 4 Dec), read from their docker save
// archives. The labels are compared by key.
const observed = {
  'identity-api': { User: '65532:65532', ExposedPorts: { '3001/tcp': {} }, Env: [...distrolessConfig.Env, 'NODE_ENV=production'],
    Entrypoint: ['/nodejs/bin/node'], Cmd: ['dist/main.js'], Volumes: { '/var/run/hid/workload-tokens': {} }, WorkingDir: '/app/services/identity-api',
    StopSignal: 'SIGTERM', ArgsEscaped: true, Healthcheck: { Test: ['CMD', '/nodejs/bin/node', '-e',
      "const port=process.env.PORT||'3001';fetch('http://127.0.0.1:'+port+'/api/v1/health/ready').then((response)=>{if(!response.ok)process.exit(1)}).catch(()=>process.exit(1))"],
    Interval: 30000000000, Timeout: 10000000000, StartPeriod: 10000000000, Retries: 3 } },
  'event-dispatcher': { User: '65532:65532', ExposedPorts: { '3010/tcp': {} },
    Env: [...distrolessConfig.Env, 'NODE_ENV=production', 'EVENT_DISPATCHER_STATUS_HOST=0.0.0.0'], Entrypoint: ['/nodejs/bin/node'], Cmd: ['dist/main.js'],
    WorkingDir: '/app/services/event-dispatcher', StopSignal: 'SIGTERM', ArgsEscaped: true, Healthcheck: { Test: ['CMD', '/nodejs/bin/node', '-e',
      "const port=process.env.EVENT_DISPATCHER_STATUS_PORT||'3010';fetch('http://127.0.0.1:'+port+'/api/v1/health/ready').then((response)=>{if(!response.ok)process.exit(1)}).catch(()=>process.exit(1))"],
    Interval: 30000000000, Timeout: 15000000000, StartPeriod: 10000000000, Retries: 3 } },
  'database-migration': { User: '65532:65532', Env: [...distrolessConfig.Env, 'NODE_ENV=production'], Entrypoint: ['/nodejs/bin/node'],
    Cmd: ['scripts/apply-migrations.mjs'], WorkingDir: '/app/services/ehr-api', ArgsEscaped: true },
}
test('the expected config equals the config BuildKit gave three of #394\'s CI images', () => {
  for (const [component, config] of Object.entries(observed)) {
    const { Labels, ...rest } = goodConfig(component)
    assert.deepEqual(rest, config, component)
    assert.deepEqual(Object.keys(Labels).toSorted(), ['org.opencontainers.image.revision', 'org.opencontainers.image.source'])
  }
})

// ---- 2. good images pass ------------------------------------------------------------------
test('the good image of each of the 12 targets matches node-runtime', () => {
  for (const component of targets) {
    const result = check(component, goodImage(component))
    passes(result, component)
    assert.equal(result.report.status, 'passed')
    assert.equal(result.report.files.app_symlinks, 2)
    assert.equal(result.report.token_directory === null, component !== 'identity-api', component)
  }
  const identity = check('identity-api', goodImage('identity-api')).report
  assert.deepEqual(identity.token_directory, { path: '/var/run/hid/workload-tokens', type: 'dir', mode: '0755', owner: '65532:65532', entries: 0 })
  assert.equal(identity.files.outside_app, 20)
  assert.deepEqual(identity.layers, { node_runtime: 2, image: 4 })
})

test('good images read through docker save archives: plain, gzip, PAX, GNU long names and the ustar prefix', () => {
  const deep = `app/services/ehr-api/node_modules/${'a'.repeat(60)}/${'b'.repeat(60)}/index.js`
  const deepDirs = [{ path: `app/services/ehr-api/node_modules/${'a'.repeat(60)}`, type: 'dir', ...owned },
    { path: `app/services/ehr-api/node_modules/${'a'.repeat(60)}/${'b'.repeat(60)}`, type: 'dir', ...owned }, { path: deep, content: 'deep', ...owned }]
  for (const [name, app, gzip] of [
    ['plain', appLayer('ehr-api'), []],
    ['gzip app layer', appLayer('ehr-api'), [2]],
    ['PAX long names', appLayer('ehr-api', deepDirs, { long: 'pax' }), []],
    ['GNU long names', appLayer('ehr-api', deepDirs, { long: 'gnu', magic: 'gnu' }), []],
    ['ustar prefix', appLayer('ehr-api', deepDirs), [0, 1, 2]],
    ['dangling symlink inside /app', appLayer('ehr-api', [{ path: 'app/services/ehr-api/dist/missing', type: 'symlink', linkname: 'not-built-yet.js' }]), []],
  ]) {
    const layers = [...runtimeLayers(), app]
    const image = readImageArchive(packArchive(archiveFiles({ config: { architecture: 'arm64', os: 'linux', config: goodConfig('ehr-api') }, layers, gzip })), name)
    const runtime = readImageArchive(packArchive(archiveFiles({ config: { architecture: 'arm64', os: 'linux', config: distrolessConfig }, layers: runtimeLayers() })))
    assert.match(image.id, /^sha256:[0-9a-f]{64}$/)
    const result = check('ehr-api', image, runtime)
    passes(result, name)
    if (name !== 'plain' && name !== 'gzip app layer' && name !== 'dangling symlink inside /app') assert.ok(mergeLayers(image.layers).has(deep), name)
  }
})

// ---- 3 to 7. the config ------------------------------------------------------------------------
test('the user must be 65532:65532', () => {
  for (const user of ['0', '65532', null]) {
    fails(check('ehr-api', withConfig('ehr-api', config => { config.User = user })), /^Config\.User: expected "65532:65532"/, String(user))
  }
  fails(check('ehr-api', withConfig('ehr-api', config => { delete config.User })), /^Config\.User/)
})

test('the entrypoint must be node-runtime\'s ["/nodejs/bin/node"]', () => {
  fails(check('ehr-api', withConfig('ehr-api', config => { config.Entrypoint = ['/nodejs/bin/node', '--require', '/app/x.js'] })), /^Config\.Entrypoint/)
  fails(check('ehr-api', withConfig('ehr-api', config => { delete config.Entrypoint })), /^Config\.Entrypoint/)
  // node-runtime's own entrypoint changed, and the image the same: the literal still holds.
  const shell = { ...distrolessConfig, Entrypoint: ['/bin/sh'] }
  fails(check('ehr-api', withConfig('ehr-api', config => { config.Entrypoint = ['/bin/sh'] }), nodeRuntime(shell)),
    /^Config\.Entrypoint: expected \["\/nodejs\/bin\/node"\]/)
  // The image keeps the literal while node-runtime's changed: the comparison with node-runtime fails alone.
  fails(check('ehr-api', goodImage('ehr-api'), nodeRuntime(shell)), /^Config\.Entrypoint: expected node-runtime's \["\/bin\/sh"\], found \["\/nodejs\/bin\/node"\]$/)
})

test('the command is the stage\'s one exec-form CMD', () => {
  fails(check('ehr-api', withConfig('ehr-api', config => { config.Cmd = ['dist/other.js'] })), /^Config\.Cmd: expected \["dist\/main\.js"\]/)
  fails(check('database-migration', withConfig('database-migration', config => { config.Cmd = ['dist/main.js'] })),
    /^Config\.Cmd: expected \["scripts\/apply-migrations\.mjs"\]/)
})

test('the environment is node-runtime\'s plus exactly the service\'s pairs', () => {
  const env = (component, change) => withConfig(component, config => { config.Env = change(config.Env) })
  for (const [name, image] of [
    ['NODE_OPTIONS added', env('ehr-api', each => [...each, 'NODE_OPTIONS=--require=/app/x.js'])],
    ['LD_PRELOAD added', env('ehr-api', each => [...each, 'LD_PRELOAD=/app/x.so'])],
    ['NODE_ENV dropped', env('ehr-api', each => each.filter(pair => pair !== 'NODE_ENV=production'))],
    ['PATH replaced in place', env('ehr-api', each => each.map(pair => pair.startsWith('PATH=') ? 'PATH=/app/bin:/usr/bin:/bin' : pair))],
    ['SSL_CERT_FILE changed', env('ehr-api', each => each.map(pair => pair.startsWith('SSL_CERT_FILE=') ? 'SSL_CERT_FILE=/app/ca.crt' : pair))],
    ['ehr-api with the dispatcher pair', env('ehr-api', each => [...each, 'EVENT_DISPATCHER_STATUS_HOST=0.0.0.0'])],
  ]) fails(check('ehr-api', image), /^Config\.Env: expected/, name)
  fails(check('event-dispatcher', env('event-dispatcher', each => each.filter(pair => !pair.startsWith('EVENT_DISPATCHER_STATUS_HOST=')))), /^Config\.Env: expected/)
  fails(check('ehr-api', env('ehr-api', each => [...each, 'NODE_ENV=production'])), /^Config\.Env: NODE_ENV appears more than once/)
  // No Env at all (absent or null) is not node-runtime's Env plus the service's pairs.
  fails(check('ehr-api', withConfig('ehr-api', config => { delete config.Env })), /^Config\.Env: expected .*, found \[\]$/, 'Env absent')
  fails(check('ehr-api', withConfig('ehr-api', config => { config.Env = null })), /^Config\.Env: expected .*, found \[\]$/, 'Env null')
  // The order of the service's own pairs does not matter; node-runtime's must stay first and in place.
  passes(check('event-dispatcher', env('event-dispatcher', each => [...each.slice(0, 2), ...each.slice(2).toReversed()])))
  fails(check('event-dispatcher', env('event-dispatcher', each => [...each.slice(2), ...each.slice(0, 2)])), /^Config\.Env: expected/)
})

test('working directory, volumes, ports, health check, stop signal, labels and every other key', () => {
  const cases = [
    ['WorkingDir /', 'ehr-api', config => { config.WorkingDir = '/' }, /^Config\.WorkingDir/],
    ['WorkingDir /app', 'ehr-api', config => { config.WorkingDir = '/app' }, /^Config\.WorkingDir/],
    ['a /tmp volume on ehr-api', 'ehr-api', config => { config.Volumes = { '/tmp': {} } }, /^Config\.Volumes/],
    ['identity-api without its volume', 'identity-api', config => { delete config.Volumes }, /^Config\.Volumes/],
    ['an extra 9229/tcp', 'ehr-api', config => { config.ExposedPorts['9229/tcp'] = {} }, /^Config\.ExposedPorts/],
    ['ocr-worker with a port', 'ocr-worker', config => { config.ExposedPorts = { '3005/tcp': {} } }, /^Config\.ExposedPorts/],
    ['Healthcheck NONE', 'ehr-api', config => { config.Healthcheck = { Test: ['NONE'] } }, /^Config\.Healthcheck/],
    ['a changed health timeout', 'ehr-api', config => { config.Healthcheck.Timeout = 60e9 }, /^Config\.Healthcheck/],
    ['StopSignal SIGKILL', 'ehr-api', config => { config.StopSignal = 'SIGKILL' }, /^Config\.StopSignal/],
    ['no StopSignal', 'ehr-api', config => { delete config.StopSignal }, /^Config\.StopSignal/],
    ['OnBuild', 'ehr-api', config => { config.OnBuild = ['RUN true'] }, /^Config\.OnBuild: expected node-runtime's nothing/],
    ['Shell', 'ehr-api', config => { config.Shell = ['/bin/sh', '-c'] }, /^Config\.Shell/],
    ['an extra label', 'ehr-api', config => { config.Labels.extra = 'x' }, /^Config\.Labels: expected/],
    ['another revision', 'ehr-api', config => { config.Labels['org.opencontainers.image.revision'] = 'f'.repeat(40) }, /^Config\.Labels: org\.opencontainers\.image\.revision must be/],
    ['another source', 'ehr-api', config => { config.Labels['org.opencontainers.image.source'] = 'https://example.invalid/x' }, /^Config\.Labels: expected/],
    ['ArgsEscaped false', 'ehr-api', config => { config.ArgsEscaped = false }, /^Config\.ArgsEscaped/],
  ]
  for (const [name, component, change, pattern] of cases) fails(check(component, withConfig(component, change)), pattern, name)
  // null counts as absent.
  passes(check('ehr-api', withConfig('ehr-api', config => { config.OnBuild = null; config.Volumes = null })))
  fails(check('ehr-api', goodImage('ehr-api', { top: { architecture: 'amd64' } })), /^architecture: expected node-runtime's "arm64"/)
  fails(check('ehr-api', goodImage('ehr-api', { top: { variant: 'v8' } })), /^variant/)
  // Both built for amd64: they agree with each other, and the platform must still be linux/arm64.
  const amd64 = check('ehr-api', goodImage('ehr-api', { top: { architecture: 'amd64' } }), parsed(distrolessConfig, runtimeLayers(), { architecture: 'amd64' }))
  assert.deepEqual(amd64.problems, ['platform: expected linux/arm64, found linux/amd64'])
  // A node-runtime of another OS: the image's os must be node-runtime's.
  fails(check('ehr-api', goodImage('ehr-api'), parsed(distrolessConfig, runtimeLayers(), { os: 'freebsd' })), /^os: expected node-runtime's "freebsd", found "linux"$/)
  // The image must be built on this node-runtime: its diff_ids start with node-runtime's.
  const other = layer([{ path: './', type: 'dir' }, { path: 'etc', type: 'dir' }, { path: 'usr', type: 'dir' }, { path: 'usr/lib', type: 'dir' }])
  fails(check('ehr-api', goodImage('ehr-api', { layers: [other, stripLayer(), appLayer('ehr-api')] })), /^rootfs\.diff_ids: the image does not start with node-runtime's 2 layers/)
})

// ---- 8. archive integrity -----------------------------------------------------------------------
test('archives: blob digests, diff_ids, manifest.json and tar headers are verified', () => {
  const config = { architecture: 'arm64', os: 'linux', config: goodConfig('ehr-api') }
  const layers = goodLayers('ehr-api')
  const files = archiveFiles({ config, layers })
  readImageArchive(packArchive(files))
  const layerIndex = files.findIndex(([path, bytes]) => bytes && path.endsWith(sha(layers[2].bytes)))
  const tampered = files.map(([path, bytes], index) => [path, index === layerIndex ? Buffer.concat([bytes.subarray(0, -1024), Buffer.alloc(1024)]).fill(0x41, 600, 601) : bytes])
  assert.throws(() => readImageArchive(packArchive(tampered)), error => error instanceof ImageError && /does not hash to its name/.test(error.message))
  // Only a manifest naming exactly this config and these layers (or an index naming it) is a reference.
  const references = readImageArchive(packArchive(files)).references
  assert.equal(references.length, 1)
  const otherManifest = Buffer.from(JSON.stringify({ schemaVersion: 2, config: { digest: readImageArchive(packArchive(files)).id }, layers: [] }))
  const index = Buffer.from(JSON.stringify({ schemaVersion: 2, manifests: [{ digest: references[0] }] }))
  const otherIndex = Buffer.from(JSON.stringify({ schemaVersion: 2, manifests: [{ digest: `sha256:${sha(otherManifest)}` }] }))
  const withMore = [...files, ...[otherManifest, index, otherIndex].map(bytes => [`blobs/sha256/${sha(bytes)}`, bytes])]
  assert.deepEqual(readImageArchive(packArchive(withMore)).references, [...references, `sha256:${sha(index)}`])
  const wrongDiffIds = archiveFiles({ config, layers, diffIds: [layers[0].diffId, layers[1].diffId, layers[0].diffId] })
  assert.throws(() => readImageArchive(packArchive(wrongDiffIds)), error => error instanceof ImageError && /layer 3 .* but the config lists/.test(error.message))
  assert.throws(() => readImageArchive(packArchive(files.filter(([path]) => path !== 'manifest.json'))), error => error instanceof InputError && /no manifest\.json/.test(error.message))
  const two = files.map(([path, bytes]) => [path, path === 'manifest.json' ? Buffer.from(JSON.stringify([...JSON.parse(bytes), ...JSON.parse(bytes)])) : bytes])
  assert.throws(() => readImageArchive(packArchive(two)), error => error instanceof InputError && /exactly one image/.test(error.message))
  // Tar headers.
  const good = tar([{ path: 'app', type: 'dir' }, { path: 'app/x', content: 'x' }])
  assert.equal(readTar(good).length, 2)
  const broken = Buffer.from(good)
  broken[1024] = 0x41
  readTar(broken)
  broken[512 + 265] ^= 1
  assert.throws(() => readTar(broken), error => error instanceof InputError && /checksum mismatch/.test(error.message))
  for (const path of ['app/../etc/passwd', '../etc', 'app//x', 'app/./x']) {
    assert.throws(() => readTar(tar([{ path, content: 'x' }])), error => error instanceof InputError && /component/.test(error.message), path)
  }
  assert.throws(() => readTar(tar([{ path: 'app/x', flag: 'S' }])), /unsupported entry type "S"/)
  assert.throws(() => readTar(tar([{ path: 'app/x', flag: 'g', type: 'dir' }])), /global PAX header/)
  assert.throws(() => readTar(good.subarray(0, 1536)), /ends without an end-of-archive block/)
  assert.throws(() => readTar(good.subarray(0, 1024)), /truncated/)
  assert.deepEqual(readTar(tar([{ path: 'x', content: 'y', xattrs: { 'user.a': 'b' } }]))[0].xattrs, { 'user.a': Buffer.from('b').toString('base64') })
  // PAX records: uid and gid override the header; any record the check does not read is refused,
  // so a capability in another vendor's xattr record is not dropped unseen.
  const paxTar = records => {
    const data = paxData(records)
    return Buffer.concat([header({ name: 'PaxHeaders/x', flag: 'x', size: data.length }), pad(data), header({ name: 'app/x' }), Buffer.alloc(1024)])
  }
  assert.deepEqual(readTar(paxTar({ uid: '70000', gid: '70001', mtime: '1733400000.5' })).map(each => [each.path, each.uid, each.gid]), [['app/x', 70000, 70001]])
  assert.throws(() => readTar(paxTar({ 'LIBARCHIVE.xattr.security.capability': 'AQAAAg' })),
    error => error instanceof InputError && /unknown PAX record "LIBARCHIVE\.xattr\.security\.capability"/.test(error.message))
  assert.throws(() => readTar(paxTar({ 'GNU.sparse.major': '1' })), /sparse files are not supported/)
  // A contiguous file (type 7) is an ordinary file.
  assert.deepEqual(readTar(tar([{ path: 'app/x', flag: '7', content: 'x' }])).map(each => [each.type, each.sha256]), [['file', sha('x')]])
  // The archive holds each path once, and only files and directories.
  const twice = [...files, files.find(([path]) => path === 'manifest.json')]
  assert.throws(() => readImageArchive(packArchive(twice)), error => error instanceof InputError && /manifest\.json appears twice/.test(error.message))
  assert.throws(() => readImageArchive(tar([{ path: 'blobs', type: 'dir' }, { path: 'manifest.json', type: 'symlink', linkname: 'other.json' }])),
    error => error instanceof InputError && /unexpected symlink manifest\.json/.test(error.message))
  // Layers.
  assert.throws(() => mergeLayers([layer([{ path: 'app', type: 'dir' }, { path: 'app/x' }, { path: 'app/x' }]).entries]), /layer 1: \/app\/x appears twice/)
  const throughLink = goodImage('ehr-api', { layers: [...goodLayers('ehr-api'), layer([{ path: 'app/link', type: 'symlink', linkname: '/etc' }]),
    layer([{ path: 'app/link/x', content: 'x' }])] })
  assert.throws(() => check('ehr-api', throughLink), error => error instanceof ImageError && /\/app\/link\/x is under a non-directory/.test(error.message))
  assert.throws(() => mergeLayers([layer([{ path: 'app/x' }]).entries]).size, /under a non-directory or a missing parent/)
  assert.throws(() => mergeLayers([layer([{ path: './', content: '' }]).entries]), error => error instanceof ImageError && /layer 1: the root is a file/.test(error.message))
  // A non-directory over a directory drops everything under it.
  const replaced = mergeLayers([layer([{ path: 'd', type: 'dir' }, { path: 'd/e', type: 'dir' }, { path: 'd/e/f', content: 'f' }, { path: 'd/l', type: 'symlink', linkname: '/etc' }]).entries,
    layer([{ path: 'd', type: 'symlink', linkname: '/tmp' }]).entries])
  assert.deepEqual([...replaced.keys()], ['d'])
})

// ---- 9. outside /app ----------------------------------------------------------------------------------
test('any file added, removed or changed outside /app fails', () => {
  const cases = [
    ['/etc/ld.so.preload added', [{ path: 'etc', type: 'dir' }, { path: 'etc/ld.so.preload', content: '/app/x.so' }], /^\/etc\/ld\.so\.preload: not in node-runtime/],
    ['a setuid shell added', [{ path: 'usr', type: 'dir' }, { path: 'usr/local', type: 'dir' }, { path: 'usr/local/bin', type: 'dir' },
      { path: 'usr/local/bin/sh', mode: 0o4755, content: 'sh' }], /^\/usr\/local\/bin\/sh: not in node-runtime \(file 04755/],
    ['node with the same size and other bytes', [{ path: 'nodejs/bin/node', mode: 0o755, content: 'NODE-ELF-2' }], /^\/nodejs\/bin\/node: sha256 /],
    ['node of another size', [{ path: 'nodejs/bin/node', mode: 0o755, content: 'NODE-ELF-10' }], /^\/nodejs\/bin\/node: size 10 in node-runtime, 11 in the image; sha256/],
    ['/tmp without the sticky bit', [{ path: 'tmp', type: 'dir', mode: 0o777 }], /^\/tmp: mode 01777 in node-runtime, 0777 in the image$/],
    ['/etc/passwd owned by 65532', [{ path: 'etc', type: 'dir' }, { path: 'etc/passwd', uid: 65532, content: 'root:x:0:0\nnonroot:x:65532:65532\n' }], /^\/etc\/passwd: uid 0 in node-runtime, 65532 in the image; gid/],
    ['the CA bundle as a symlink into /app', [{ path: 'etc', type: 'dir' }, { path: 'etc/ssl', type: 'dir' }, { path: 'etc/ssl/certs', type: 'dir' },
      { path: 'etc/ssl/certs/ca-certificates.crt', type: 'symlink', linkname: '/app/ca.crt' }], /^\/etc\/ssl\/certs\/ca-certificates\.crt: type "file" in node-runtime, "symlink" in the image/],
    ['the /lib link retargeted', [{ path: 'lib', type: 'symlink', linkname: 'app/lib' }], /^\/lib: linkname "usr\/lib" in node-runtime, "app\/lib" in the image$/],
    ['/etc/passwd removed by a whiteout', [{ path: 'etc', type: 'dir' }, { path: 'etc/.wh.passwd' }], /^\/etc\/passwd: removed/],
    ['an opaque whiteout on /etc', [{ path: 'etc', type: 'dir' }, { path: 'etc/.wh..wh..opq' }], /^\/etc\/ssl\/certs\/ca-certificates\.crt: removed/],
    ['a file capability on node', [{ path: 'nodejs/bin/node', mode: 0o755, content: 'NODE-ELF-1', xattrs: { 'security.capability': '\x01\x00\x00\x02' } }],
      /^\/nodejs\/bin\/node: xattrs \{\} in node-runtime, \{"security\.capability":/],
    ['a file replaced by a directory', [{ path: 'etc', type: 'dir' }, { path: 'etc/passwd', type: 'dir' }], /^\/etc\/passwd: type "file" in node-runtime, "dir" in the image/],
    ['a char device in /dev', [{ path: 'dev', type: 'dir' }, { path: 'dev/mem', type: 'char', mode: 0o666, devmajor: 1, devminor: 1 }], /^\/dev\/mem: not in node-runtime \(char 0666 0:0 1,1\)/],
    ['libssl added back after the strip', [{ path: libs, type: 'dir' }, { path: `${libs}/libssl.so.3`, content: 'SSL' }], /^\/usr\/lib\/aarch64-linux-gnu\/libssl\.so\.3: not in node-runtime/],
    // /app ends at its own name: a sibling such as /app-evil is outside it.
    ['a sibling of /app', [{ path: 'app-evil', type: 'dir' }, { path: 'app-evil/x', content: 'x' }], /^\/app-evil: not in node-runtime \(dir 0755 0:0\)$/],
    ['a file in a sibling of /app', [{ path: 'app-evil', type: 'dir' }, { path: 'app-evil/x', content: 'x' }], /^\/app-evil\/x: not in node-runtime/],
    ['/appx', [{ path: 'appx', content: 'x' }], /^\/appx: not in node-runtime/],
    // A file over a directory: the type change, and every path that was under it is gone.
    ['/etc/ssl replaced by a file', [{ path: 'etc/ssl', content: 'x' }], /^\/etc\/ssl: type "dir" in node-runtime, "file" in the image/],
    ['/etc/ssl replaced by a file, its contents', [{ path: 'etc/ssl', content: 'x' }], /^\/etc\/ssl\/certs\/ca-certificates\.crt: removed/],
  ]
  for (const [name, specs, pattern] of cases) fails(check('ehr-api', withLayers('ehr-api', layer(specs))), pattern, name)
  // A device node-runtime holds must keep its major and minor numbers.
  const device = (major, minor) => layer([{ path: 'dev', type: 'dir' }, { path: 'dev/null', type: 'char', mode: 0o666, devmajor: major, devminor: minor }])
  const withDevice = parsed(distrolessConfig, [...runtimeLayers(), device(1, 3)])
  const onDevice = (...extra) => check('ehr-api', parsed(goodConfig('ehr-api'), [...runtimeLayers(), device(1, 3), appLayer('ehr-api'), ...extra]), withDevice)
  passes(onDevice())
  passes(onDevice(device(1, 3)))
  assert.deepEqual(onDevice(device(1, 5)).problems, ['/dev/null: devminor 3 in node-runtime, 5 in the image'])
  assert.deepEqual(onDevice(device(7, 3)).problems, ['/dev/null: devmajor 1 in node-runtime, 7 in the image'])
  // A directory over a directory with the same metadata keeps its children and changes nothing.
  passes(check('ehr-api', withLayers('ehr-api', layer([{ path: 'etc', type: 'dir' }, { path: 'var', type: 'dir' }, { path: 'var/run', type: 'dir' }]))))
})

// ---- 10. identity-api's token directory --------------------------------------------------------------
test('identity-api\'s token directory is an empty directory of the runtime UID, and only identity-api has it', () => {
  const identity = layers => check('identity-api', goodImage('identity-api', { layers: [...runtimeLayers(), appLayer('identity-api'), ...layers] }))
  fails(identity([tokenLayer({ extra: [{ path: 'var/run/hid/workload-tokens/token', content: 'jwt', ...owned }] })]),
    /^\/var\/run\/hid\/workload-tokens: expected no entries in it, found \/var\/run\/hid\/workload-tokens\/token/)
  fails(identity([tokenLayer({ extra: [{ path: 'var/run/hid/workload-tokens/token', content: 'jwt', ...owned }] })]), /^\/var\/run\/hid\/workload-tokens\/token: not in node-runtime/)
  fails(identity([tokenLayer({ tokens: { uid: 0 } })]), /^\/var\/run\/hid\/workload-tokens: expected dir 0755 65532:65532/)
  // The owner's uid, its gid and the type are each held on their own, for both directories.
  const token = '/var/run/hid/workload-tokens: expected dir 0755 65532:65532 with no xattrs, found'
  const parent = '/var/run/hid: expected dir 0755 65532:65532 with no xattrs, found'
  const prefix = [{ path: 'var', type: 'dir' }, { path: 'var/run', type: 'dir' }]
  for (const [name, layers, problem] of [
    ['token directory 65532:0', [tokenLayer({ tokens: { gid: 0 } })], `${token} dir 0755 65532:0`],
    ['token directory 0:65532', [tokenLayer({ tokens: { uid: 0, gid: 65532 } })], `${token} dir 0755 0:65532`],
    ['token path a 0755 65532:65532 file', [tokenLayer({ tokens: { type: 'file', mode: 0o755 } })], `${token} file 0755 65532:65532 0 bytes sha256:${sha('').slice(0, 12)}`],
    ['/var/run/hid 65532:0', [tokenLayer({ parent: { gid: 0 } })], `${parent} dir 0755 65532:0`],
    ['/var/run/hid 0:65532', [tokenLayer({ parent: { uid: 0, gid: 65532 } })], `${parent} dir 0755 0:65532`],
    ['/var/run/hid a 0755 65532:65532 file', [layer([...prefix, { path: 'var/run/hid', mode: 0o755, ...owned }])], `${parent} file 0755 65532:65532 0 bytes sha256:${sha('').slice(0, 12)}`],
  ]) assert.ok(identity(layers).problems.includes(problem), `${name}: ${JSON.stringify(identity(layers).problems)}`)
  fails(identity([tokenLayer({ tokens: { mode: 0o777 } })]), /^\/var\/run\/hid\/workload-tokens: expected dir 0755 65532:65532 with no xattrs, found dir 0777/)
  fails(identity([layer([{ path: 'var', type: 'dir' }, { path: 'var/run', type: 'dir' }, { path: 'var/run/hid', type: 'dir', ...owned },
    { path: 'var/run/hid/workload-tokens', type: 'symlink', linkname: '/tmp', ...owned }])]), /^\/var\/run\/hid\/workload-tokens: expected dir 0755 65532:65532 with no xattrs, found symlink/)
  fails(identity([]), /^\/var\/run\/hid\/workload-tokens: expected dir 0755 65532:65532 with no xattrs, found nothing/)
  fails(identity([tokenLayer({ extra: [{ path: 'var/run/hid/other', content: 'x', ...owned }] })]), /^\/var\/run\/hid: expected only \/var\/run\/hid\/workload-tokens in it/)
  fails(identity([tokenLayer({ parent: { uid: 0 } })]), /^\/var\/run\/hid: expected dir 0755 65532:65532/)
  fails(identity([tokenLayer({ tokens: { xattrs: { 'user.x': 'y' } } })]), /^\/var\/run\/hid\/workload-tokens: expected dir 0755 65532:65532 with no xattrs/)
  // Any other image carrying it: just paths that node-runtime lacks.
  fails(check('ehr-api', withLayers('ehr-api', tokenLayer())), /^\/var\/run\/hid: not in node-runtime/)
  fails(check('ehr-api', withLayers('ehr-api', tokenLayer())), /^\/var\/run\/hid\/workload-tokens: not in node-runtime/)
  // A node-runtime that already had /var/run/hid.
  const runtime = parsed(distrolessConfig, [...runtimeLayers(), layer([{ path: 'var', type: 'dir' }, { path: 'var/run', type: 'dir' }, { path: 'var/run/hid', type: 'dir' }])])
  const image = parsed(goodConfig('identity-api'), [...runtimeLayers(), layer([{ path: 'var', type: 'dir' }, { path: 'var/run', type: 'dir' }, { path: 'var/run/hid', type: 'dir' }]),
    appLayer('identity-api'), tokenLayer()])
  fails(check('identity-api', image, runtime), /^\/var\/run\/hid: expected absent in node-runtime/)
})

// ---- 11. symlinks under /app ------------------------------------------------------------------------------------------------------------------------
test('a symlink under /app must resolve inside /app, physically', () => {
  const root = 'app/services/ehr-api'
  const links = specs => check('ehr-api', withLayers('ehr-api', layer(specs)))
  fails(links([{ path: `${root}/dist/passwd`, type: 'symlink', linkname: '/etc/passwd' }]), /^\/app\/services\/ehr-api\/dist\/passwd: symlink -> \/etc\/passwd resolves to \/etc\/passwd, outside \/app/)
  fails(links([{ path: `${root}/dist/x`, type: 'symlink', linkname: '../../../../../tmp/x' }]), /resolves to \/tmp\/x, outside \/app/)
  fails(links([{ path: `${root}/dist/x`, type: 'symlink', linkname: '/app/../tmp' }]), /resolves to \/tmp, outside \/app/)
  fails(links([{ path: 'app/a', type: 'symlink', linkname: '/app/b' }, { path: 'app/b', type: 'symlink', linkname: '/tmp' }]), /^\/app\/a: symlink -> \/app\/b resolves to \/tmp/)
  // Lexically inside /app, physically the root: app/deep/s -> /app, so deep/s/.. is /.
  const physical = links([{ path: 'app/deep', type: 'dir' }, { path: 'app/deep/s', type: 'symlink', linkname: '/app' },
    { path: 'app/z', type: 'symlink', linkname: 'deep/s/..' }])
  fails(physical, /^\/app\/z: symlink -> deep\/s\/\.\. resolves to \/, outside \/app/)
  assert.ok(!physical.problems.some(each => each.startsWith('/app/deep/s:')))
  fails(links([{ path: 'app/l1', type: 'symlink', linkname: 'l2' }, { path: 'app/l2', type: 'symlink', linkname: 'l1' }]), /^\/app\/l1: symlink loop/)
  // /app ends at its own name: /appx and /app-evil are outside it.
  fails(links([{ path: 'app/l', type: 'symlink', linkname: '/appx/y' }]), /^\/app\/l: symlink -> \/appx\/y resolves to \/appx\/y, outside \/app$/)
  fails(links([{ path: 'app/l', type: 'symlink', linkname: '../app-evil' }]), /^\/app\/l: symlink -> \.\.\/app-evil resolves to \/app-evil, outside \/app$/)
  // Through a symlink outside /app that node-runtime has: /lib -> usr/lib, so /lib/../app is /usr/app.
  fails(links([{ path: 'app/l', type: 'symlink', linkname: '/lib/../app' }]), /^\/app\/l: symlink -> \/lib\/\.\.\/app resolves to \/usr\/app, outside/)
  passes(links([{ path: 'app/l', type: 'symlink', linkname: '/lib/../../app' }]))
  passes(links([{ path: 'app/l', type: 'symlink', linkname: '../app/services/./ehr-api/dist/main.js' }, { path: 'app/m', type: 'symlink', linkname: '/app' }]))
  const files = mergeLayers(goodImage('ehr-api').layers)
  assert.equal(resolveInImage(files, `${root}/node_modules/@hid/server-telemetry`), 'app/packages/server-telemetry')
  assert.equal(resolveInImage(files, `${root}/node_modules/.bin/x`), `${root}/node_modules/x/bin.js`)
  assert.equal(resolveInImage(files, 'lib'), 'usr/lib')
})

// ---- 12. setuid, devices, hardlinks and capabilities under /app -------------------------------------------------------------------------------------
test('under /app: no setuid or setgid, device, fifo or file capability, and hardlinks stay inside', () => {
  const app = specs => check('ehr-api', withLayers('ehr-api', layer(specs)))
  fails(app([{ path: 'app/x', mode: 0o4755, content: 'x' }]), /^\/app\/x: setuid or setgid \(file 04755/)
  fails(app([{ path: 'app/x', mode: 0o2755, content: 'x' }]), /^\/app\/x: setuid or setgid \(file 02755/)
  fails(app([{ path: 'app/d', type: 'dir', mode: 0o2775 }]), /^\/app\/d: setuid or setgid \(dir 02775/)
  for (const [type, extra] of [['char', { devmajor: 1, devminor: 3 }], ['block', { devmajor: 8, devminor: 0 }], ['fifo', {}]]) {
    fails(app([{ path: 'app/dev', type, mode: 0o666, ...extra }]), new RegExp(`^/app/dev: a ${type} under /app`), type)
  }
  fails(app([{ path: 'app/x', type: 'hardlink', linkname: 'etc/passwd' }]), /^\/app\/x: hardlink to \/etc\/passwd, outside \/app/)
  passes(app([{ path: 'app/x', type: 'hardlink', linkname: 'app/services/ehr-api/dist/main.js', uid: 65532 }]))
  fails(app([{ path: 'app/x', content: 'x', xattrs: { 'security.capability': '\x01\x00\x00\x02' } }]), /^\/app\/x: has a security\.capability xattr/)
  const listed = app([{ path: 'app/x', content: 'x', xattrs: { 'user.note': 'y' } }])
  passes(listed)
  assert.deepEqual(listed.report.files.app_xattrs, [{ path: '/app/x', xattrs: ['user.note'] }])
  // A hardlink gives its own mode to the shared inode, as Docker applies it.
  fails(app([{ path: 'app/x', type: 'hardlink', linkname: 'app/services/ehr-api/dist/main.js', mode: 0o4755 }]), /^\/app\/services\/ehr-api\/dist\/main\.js: setuid or setgid/)
  assert.throws(() => app([{ path: 'app/x', type: 'hardlink', linkname: 'app/missing' }]), /hardlink \/app\/x to \/app\/missing, which is not a file/)
  // A hardlink to a symlink is that symlink read from another directory: app/a/b/s -> ../../x
  // stays inside /app, but from /app it would be /x. A hardlink to a directory is refused too.
  assert.throws(() => app([{ path: 'app/a', type: 'dir' }, { path: 'app/a/b', type: 'dir' }, { path: 'app/a/b/s', type: 'symlink', linkname: '../../x' },
    { path: 'app/h', type: 'hardlink', linkname: 'app/a/b/s' }]), error => error instanceof ImageError && /hardlink \/app\/h to \/app\/a\/b\/s, which is not a file/.test(error.message))
  passes(app([{ path: 'app/a', type: 'dir' }, { path: 'app/a/b', type: 'dir' }, { path: 'app/a/b/s', type: 'symlink', linkname: '../../x' }]))
  assert.throws(() => app([{ path: 'app/h', type: 'hardlink', linkname: 'app/services' }]),
    error => error instanceof ImageError && /hardlink \/app\/h to \/app\/services, which is not a file/.test(error.message))
  // /app itself must be a directory.
  const linked = check('ehr-api', goodImage('ehr-api', { layers: [...runtimeLayers(), layer([{ path: 'app', type: 'symlink', linkname: '/tmp' }])] }))
  fails(linked, /^\/app: expected a directory, found symlink/)
  fails(linked, /^\/app: symlink -> \/tmp resolves to \/tmp, outside \/app/)
})

// ---- 13. whiteouts ------------------------------------------------------------------------------------------------------------------------------------
test('whiteouts hide what lower layers hold, and the check compares what is left', () => {
  passes(check('ehr-api', withLayers('ehr-api', layer([{ path: 'app/x', mode: 0o4755, content: 'x' }]), layer([{ path: 'app/.wh.x' }]))))
  passes(check('ehr-api', withLayers('ehr-api', layer([{ path: 'etc', type: 'dir' }, { path: 'etc/ld.so.preload', content: '/app/x.so' }]),
    layer([{ path: 'etc', type: 'dir' }, { path: 'etc/.wh.ld.so.preload' }]))))
  // An opaque whiteout under /app recreates the directory with only this layer's entries.
  const dist = 'app/services/ehr-api/dist'
  const opaque = withLayers('ehr-api', layer([{ path: dist, type: 'dir', ...owned }, { path: `${dist}/.wh..wh..opq` }, { path: `${dist}/new.js`, content: 'n', ...owned }]))
  passes(check('ehr-api', opaque))
  const files = mergeLayers(opaque.layers)
  assert.ok(files.has(`${dist}/new.js`) && !files.has(`${dist}/main.js`))
  // A whiteout and a re-add in a later layer: the re-added file is compared.
  const passwd = 'root:x:0:0\nnonroot:x:65532:65532\n'
  passes(check('ehr-api', withLayers('ehr-api', layer([{ path: 'etc', type: 'dir' }, { path: 'etc/.wh.passwd' }]),
    layer([{ path: 'etc', type: 'dir' }, { path: 'etc/passwd', content: passwd }]))))
  fails(check('ehr-api', withLayers('ehr-api', layer([{ path: 'etc', type: 'dir' }, { path: 'etc/.wh.passwd' }]),
    layer([{ path: 'etc', type: 'dir' }, { path: 'etc/passwd', content: `${passwd}evil:x:0:0\n` }]))), /^\/etc\/passwd: size/)
  // In one layer the whiteout applies to the lower layers only, so the add stays and is compared.
  const same = mergeLayers([layer([{ path: 'etc', type: 'dir' }, { path: 'etc/passwd', content: 'a' }]).entries,
    layer([{ path: 'etc', type: 'dir' }, { path: 'etc/passwd', content: 'b' }, { path: 'etc/.wh.passwd' }]).entries])
  assert.equal(same.get('etc/passwd').sha256, sha('b'))
  fails(check('ehr-api', withLayers('ehr-api', layer([{ path: 'etc', type: 'dir' }, { path: 'etc/passwd', content: 'b' }, { path: 'etc/.wh.passwd' }]))), /^\/etc\/passwd: size/)
  // A whiteout of an absent path, or under an absent directory, does nothing.
  passes(check('ehr-api', withLayers('ehr-api', layer([{ path: 'app/.wh.never-there' }]))))
  passes(check('ehr-api', withLayers('ehr-api', layer([{ path: 'app/none/.wh..wh..opq' }, { path: 'app/none/.wh.x' }]))))
  // A whiteout under a symlink or a file is refused: containerd would follow node-runtime's
  // /lib -> usr/lib inside the root and empty /usr/lib, while the paths as written hold nothing.
  for (const [path, at] of [['lib/.wh..wh..opq', 'symlink (/lib)'], ['lib/.wh.aarch64-linux-gnu', 'symlink (/lib)'],
    ['lib/aarch64-linux-gnu/.wh.libc.so.6', 'symlink (/lib)'], ['etc/passwd/.wh.x', 'file (/etc/passwd)'],
    ['app/services/ehr-api/node_modules/.bin/x/.wh..wh..opq', 'symlink (/app/services/ehr-api/node_modules/.bin/x)']]) {
    assert.throws(() => check('ehr-api', withLayers('ehr-api', layer([{ path }]))),
      error => error instanceof ImageError && error.message === `layer 4: whiteout /${path} is under a ${at}`, path)
  }
  // A directory under /app replaced by a file drops what was under it, an escaping link included.
  const linked = layer([{ path: dist, type: 'dir', ...owned }, { path: `${dist}/etc`, type: 'symlink', linkname: '/etc', ...owned }])
  fails(check('ehr-api', withLayers('ehr-api', linked)), /^\/app\/services\/ehr-api\/dist\/etc: symlink -> \/etc resolves to \/etc, outside \/app$/)
  const replaced = withLayers('ehr-api', linked, layer([{ path: dist, content: 'not a directory', ...owned }]))
  assert.ok(![...mergeLayers(replaced.layers).keys()].some(key => key.startsWith(`${dist}/`)))
  passes(check('ehr-api', replaced))
  // The whiteout of a directory hides everything under it.
  const removed = mergeLayers([...goodImage('ehr-api').layers, layer([{ path: 'app/.wh.packages' }]).entries])
  assert.ok(![...removed.keys()].some(key => key.startsWith('app/packages')))
  for (const name of ['.wh..wh.plnk', '.wh.', '.wh..', '.wh...']) {
    assert.throws(() => check('ehr-api', withLayers('ehr-api', layer([{ path: `app/${name}` }]))), error => error instanceof ImageError && /unsupported whiteout/.test(error.message), name)
  }
})

// ---- 14. the EHR migration target -------------------------------------------------------------------------------------------------------------------------
test('the EHR migration target is checked with its own config', () => {
  passes(check('database-migration', goodImage('database-migration')))
  const runtime = goodImage('ehr-api')
  fails(check('database-migration', runtime), /^Config\.Cmd: expected \["scripts\/apply-migrations\.mjs"\]/)
  fails(check('database-migration', runtime), /^Config\.ExposedPorts: expected nothing/)
  fails(check('database-migration', runtime), /^Config\.Healthcheck: expected nothing/)
  fails(check('database-migration', runtime), /^Config\.StopSignal: expected nothing/)
  for (const [name, change, pattern] of [
    ['ports', config => { config.ExposedPorts = { '3002/tcp': {} } }, /^Config\.ExposedPorts/],
    ['health check', config => { config.Healthcheck = { Test: ['CMD', '/nodejs/bin/node', '-e', '1'] } }, /^Config\.Healthcheck/],
    ['stop signal', config => { config.StopSignal = 'SIGTERM' }, /^Config\.StopSignal/],
    ['working directory', config => { config.WorkingDir = '/app' }, /^Config\.WorkingDir: expected "\/app\/services\/ehr-api"/],
  ]) fails(check('database-migration', withConfig('database-migration', change)), pattern, name)
})

// ---- 15. the command line, with a fake docker -----------------------------------------------------------------------------------------------------------
function fakeDocker({ image, runtime, imageId = image.id, runtimeId = runtime.id, failOn }) {
  const calls = []
  const run = (command, args, options) => {
    calls.push([command, ...args])
    assert.equal(command, 'docker')
    assert.equal(options.cwd, repository)
    if (failOn && args[0] === failOn) throw Error(`${failOn} failed`)
    const isRuntime = args.some(arg => arg.includes('-node-runtime:'))
    if (args[0] === 'image' && args[1] === 'inspect') return JSON.stringify([{ Id: isRuntime ? runtimeId : imageId, Os: 'linux', Architecture: 'arm64' }])
    if (args[0] === 'buildx') { assert.equal(options.stdio, 'inherit'); return '' }
    if (args[0] === 'save') { writeFileSync(args[2], isRuntime ? runtime.bytes : image.bytes); return '' }
    throw Error(`unexpected docker ${args.join(' ')}`)
  }
  return { run, calls }
}
const archive = (config, layers) => {
  const bytes = packArchive(archiveFiles({ config: { architecture: 'arm64', os: 'linux', config }, layers }))
  return { bytes, id: readImageArchive(bytes).id }
}
test('the command line builds node-runtime from the same Dockerfile, saves both images, writes the report and exits 0, 1 or 2', () => {
  const temporary = mkdtempSync(join(tmpdir(), 'check-node-image-test-'))
  try {
    const runnerTemp = join(temporary, 'runner'), evidence = join(temporary, 'evidence')
    const env = { RUNNER_TEMP: runnerTemp, BUILD_EVIDENCE_DIR: evidence }
    mkdirSync(runnerTemp)
    const runtime = archive(distrolessConfig, runtimeLayers())
    const good = archive(goodConfig('database-migration'), goodLayers('database-migration'))
    const logs = []
    const run = (argv, docker) => { logs.length = 0; return main(argv, { run: docker.run, env, repository, log: line => logs.push(line) }) }
    const report = () => JSON.parse(readFileSync(join(evidence, 'node-image-check.json'), 'utf8'))
    const image = `hid-ci/database-migration:${revision}`
    // Pass.
    const fake = fakeDocker({ image: good, runtime })
    assert.equal(run(['database-migration', image], fake), 0, logs.join('\n'))
    const reference = `hid-ci/database-migration-node-runtime:${revision}`
    assert.deepEqual(fake.calls.map(call => call.slice(1)), [
      ['image', 'inspect', image],
      ['buildx', 'build', '--platform', 'linux/arm64', '--target', 'node-runtime', '--provenance=false', '-f', 'services/ehr-api/Dockerfile', '-t', reference, '--load', '.'],
      ['image', 'inspect', reference],
      ['save', '--output', fake.calls[3][3], image],
      ['save', '--output', fake.calls[4][3], reference],
    ])
    assert.ok(fake.calls[3][3].startsWith(join(runnerTemp, 'node-image-')))
    assert.deepEqual(readdirSync(runnerTemp), [], 'the temporary archives and directory are removed')
    assert.equal(report().status, 'passed')
    assert.equal(report().image, image)
    assert.equal(report().node_runtime_image, reference)
    assert.equal(report().image_id, good.id)
    assert.equal(report().target, 'migration')
    assert.match(logs.at(-1), /^check-node-image: database-migration \(migration\) matches node-runtime: 20 paths outside \/app, \d+ under \/app$/)
    // pack and publish take only this passed report, for this image and image ID.
    assert.deepEqual(nodeImageComponents, targets)
    const passed = report()
    assertPassedCheck(passed, 'database-migration', image, good.id)
    for (const [name, args] of [
      ['another image ID', [passed, 'database-migration', image, `sha256:${'0'.repeat(64)}`]],
      ['no image ID', [passed, 'database-migration', image, undefined]],
      ['another component', [passed, 'ehr-api', image, good.id]],
      ['another image', [passed, 'database-migration', `hid-ci/database-migration:${'f'.repeat(40)}`, good.id]],
      ['a failed report', [{ ...passed, status: 'failed' }, 'database-migration', image, good.id]],
      ['a passed report that lists a problem', [{ ...passed, problems: ['x'] }, 'database-migration', image, good.id]],
      ['another schema', [{ ...passed, schema: 'hid.node-image-check/v0' }, 'database-migration', image, good.id]],
      ['no report', [null, 'database-migration', image, good.id]],
    ]) assert.throws(() => assertPassedCheck(...args), /^Error: node-image-check\.json is not a passed check of /, name)
    // The image breaks the contract.
    const bad = archive({ ...goodConfig('database-migration'), User: '0' }, goodLayers('database-migration'))
    assert.equal(run(['database-migration', image], fakeDocker({ image: bad, runtime })), 1)
    assert.equal(report().status, 'failed')
    assert.match(report().problems[0], /^Config\.User/)
    assert.match(logs.at(-1), /^check-node-image: database-migration FAILED with 1 problem$/)
    assert.deepEqual(readdirSync(runnerTemp), [])
    assert.throws(() => assertPassedCheck(report(), 'database-migration', image, report().image_id), /is not a passed check/)
    // The revision label must name the commit in the image tag.
    const otherRevision = structuredClone(goodConfig('database-migration'))
    otherRevision.Labels['org.opencontainers.image.revision'] = 'f'.repeat(40)
    assert.equal(run(['database-migration', image], fakeDocker({ image: archive(otherRevision, goodLayers('database-migration')), runtime })), 1)
    assert.deepEqual(report().problems, [`Config.Labels: org.opencontainers.image.revision must be ${revision}, found "${'f'.repeat(40)}"`])
    // A digest mismatch inside the archive is the image's problem too.
    const tampered = Buffer.from(good.bytes)
    const at = tampered.indexOf(Buffer.from('telemetry'))
    tampered[at] = 0x54
    assert.equal(run(['database-migration', image], fakeDocker({ image: { ...good, bytes: tampered }, runtime })), 1)
    assert.match(report().problems[0], /does not hash to its name/)
    // The containerd image store's ID is the manifest digest (or an index naming it).
    const manifestId = readImageArchive(good.bytes).references
    assert.equal(manifestId.length, 1)
    for (const id of manifestId) {
      assert.equal(run(['database-migration', image], fakeDocker({ image: good, runtime, imageId: id })), 0, id)
      assert.equal(report().image_id, id)
    }
    // Input errors.
    assert.equal(run(['database-migration', image], fakeDocker({ image: good, runtime, imageId: `sha256:${'0'.repeat(64)}` })), 2)
    assert.match(report().problems[0], /the saved config is sha256:[0-9a-f]{64}, but docker image inspect gives sha256:0{64}, which names no manifest of it/)
    assert.equal(report().status, 'error')
    assert.deepEqual(readdirSync(runnerTemp), [])
    assert.equal(run(['database-migration', image], fakeDocker({ image: good, runtime, failOn: 'buildx' })), 2)
    assert.match(report().problems[0], /^docker buildx build failed/)
    const none = fakeDocker({ image: good, runtime })
    assert.equal(run(['gateway', 'hid-ci/gateway:x'], none), 2)
    assert.deepEqual(none.calls, [])
    assert.match(report().problems[0], /"gateway" is not a Node image/)
    assert.equal(run(['ehr-api'], none), 2)
    assert.match(report().problems[0], /^usage/)
    assert.match(logs.at(-1), /could not be checked with 1 problem$/)
    // A Dockerfile outside the node-runtime contract stops the check before docker runs.
    const outside = join(temporary, 'repository')
    mkdirSync(join(outside, 'services', 'ehr-api'), { recursive: true })
    writeFileSync(join(outside, 'services', 'ehr-api', 'Dockerfile'), dockerfile('ehr-api').replace('USER 65532:65532\nEXPOSE', 'USER 0\nEXPOSE'))
    const untouched = []
    assert.equal(main(['ehr-api', `hid-ci/ehr-api:${revision}`], { run: (...args) => { untouched.push(args); return '' }, env, repository: outside, log: () => {} }), 2)
    assert.deepEqual(untouched, [])
    assert.match(report().problems[0], /^ehr-api Dockerfile is outside the node-runtime contract: /)
  } finally {
    rmSync(temporary, { recursive: true, force: true })
  }
})

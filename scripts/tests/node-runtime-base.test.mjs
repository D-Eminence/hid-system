import assert from 'node:assert/strict'
import { readdirSync, readFileSync, statSync } from 'node:fs'
import { join } from 'node:path'
import test from 'node:test'
import {
  distrolessBusybox, distrolessNodeRuntime, nodeRuntimeServices, nodeRuntimeStage, nodeRuntimeStages, nodeRuntimeStrip,
  removedRuntimePackages,
} from '../verify-node-runtime-base.mjs'

const repository = join(import.meta.dirname, '..', '..')
const dockerfile = service => readFileSync(join(repository, 'services', service, 'Dockerfile'), 'utf8')
const targets = service => service === 'ehr-api' ? ['migration', 'runtime'] : ['runtime']

test('Q304 A: the base is the 2026-11-25 Distroless Node digest less exactly libssl3t64, libzstd1 and zlib1g', () => {
  assert.equal(distrolessNodeRuntime,
    'gcr.io/distroless/nodejs22-debian13@sha256:ac59d472876898dec74a0299bda277f68805a6db49236f46157ed2c330b2db34')
  assert.equal(distrolessBusybox,
    'gcr.io/distroless/static-debian13@sha256:a97e59debfbb00f104068c1de7d9c6d4163abc117d437d97797ba31b14e9ce9f')
  assert.deepEqual([...removedRuntimePackages], ['libssl3t64', 'libzstd1', 'zlib1g'])
  assert.ok(nodeRuntimeStrip.includes('for p in libssl3t64 libzstd1 zlib1g; do'))
  // Exec form: the image has no shell; the busybox shell exists only in the read-only mount.
  const exec = JSON.parse(nodeRuntimeStrip.slice(nodeRuntimeStrip.indexOf('[')))
  assert.deepEqual(exec.slice(0, 2), ['/busybox/sh', '-c'])
  assert.match(exec[2], /^set -eu; PATH=\/busybox; cd \/;/)
  assert.match(exec[2], /then exit 1; fi$/)
  assert.match(nodeRuntimeStrip, /^RUN --mount=type=bind,from=distroless-busybox,source=\/busybox,target=\/busybox --network=none \[/)
})

test('every service Dockerfile and the EHR migration target start FROM the reviewed node-runtime base', () => {
  const services = readdirSync(join(repository, 'services'), { withFileTypes: true }).filter(entry => entry.isDirectory()
    && statSync(join(repository, 'services', entry.name, 'Dockerfile'), { throwIfNoEntry: false })).map(entry => entry.name).sort()
  assert.deepEqual(services, [...nodeRuntimeServices])
  for (const service of nodeRuntimeServices) {
    const text = dockerfile(service)
    for (const target of targets(service)) assert.match(nodeRuntimeStage(service, text, target), new RegExp(`^FROM node-runtime AS ${target}\n`))
    assert.ok(!text.includes('af2e7dd3'), `${service} still names the previous base`)
  }
})

test('node-runtime holds exactly its FROM line and the strip step in every service Dockerfile', () => {
  for (const service of nodeRuntimeServices) {
    const text = dockerfile(service)
    const start = text.indexOf(`FROM ${distrolessNodeRuntime} AS node-runtime\n`)
    const stage = text.slice(start, text.indexOf('\nFROM ', start) + 1).split('\n').filter(line => line !== '' && !line.startsWith('#'))
    assert.deepEqual(stage, [`FROM ${distrolessNodeRuntime} AS node-runtime`, nodeRuntimeStrip], service)
  }
})

test('the node-runtime contract refuses every change to the reviewed shape', () => {
  const text = dockerfile('ehr-api')
  const swap = (from, to) => { assert.ok(text.includes(from), from); return text.replace(from, to) }
  const mutations = {
    'previous base digest': swap(distrolessNodeRuntime, distrolessNodeRuntime.replace(/@sha256:.*/,
      '@sha256:af2e7dd3017037b3ba73238b818c7273f3b4349c005f8bd1454b78d580fe7e37')),
    'unpinned busybox': swap(distrolessBusybox, 'gcr.io/distroless/static-debian13:debug'),
    'base by tag': swap(distrolessNodeRuntime, 'gcr.io/distroless/nodejs22-debian13:latest'),
    'one package fewer': swap('for p in libssl3t64 libzstd1 zlib1g;', 'for p in libssl3t64 libzstd1;'),
    'one package more': swap('for p in libssl3t64 libzstd1 zlib1g;', 'for p in libssl3t64 libzstd1 zlib1g libc6;'),
    'no final library check': swap("; if ls usr/lib/*-linux-gnu | grep -E '^(engines-3$|lib(ssl|crypto|z|zstd)[.]so)'; then exit 1; fi", ''),
    'network for the strip step': swap(' --network=none', ''),
    'writable mount': swap('target=/busybox --network', 'target=/busybox,rw --network'),
    'runtime FROM Distroless directly': swap('FROM node-runtime AS runtime', `FROM ${distrolessNodeRuntime} AS runtime`),
    'migration FROM Distroless directly': swap('FROM node-runtime AS migration', `FROM ${distrolessNodeRuntime} AS migration`),
    'second node-runtime': swap('FROM node-runtime AS runtime', 'FROM node:22-bookworm-slim AS node-runtime\nFROM node-runtime AS runtime'),
    'unreviewed stage': swap('FROM node-runtime AS runtime', 'FROM debian:13 AS tools\nFROM node-runtime AS runtime'),
    'RUN in the runtime': swap('FROM node-runtime AS runtime\n', 'FROM node-runtime AS runtime\nRUN ["/nodejs/bin/node", "-e", "1"]\n'),
    'busybox copied into the runtime': swap('FROM node-runtime AS runtime\n',
      'FROM node-runtime AS runtime\nCOPY --from=distroless-busybox /busybox /busybox\n'),
    'busybox mounted elsewhere': swap('FROM node-runtime AS runtime\n',
      'FROM node-runtime AS runtime\nRUN --mount=type=bind,from=distroless-busybox,target=/b ["/b/sh"]\n'),
    'shell set in the runtime': swap('FROM node-runtime AS runtime\n', 'FROM node-runtime AS runtime\nSHELL ["/busybox/sh", "-c"]\n'),
    'root runtime': swap('FROM node-runtime AS runtime\n', 'FROM node-runtime AS runtime\nUSER 0\n').replace(/(AS runtime[\s\S]*)USER 65532:65532\n/, '$1'),
    'strip step moved after the targets': text.replace(nodeRuntimeStages, '') + '\n' + nodeRuntimeStages,
    'instruction continued into the node-runtime stages': swap(nodeRuntimeStages, `LABEL reviewed=no \\\n${nodeRuntimeStages}`),
    'registry image copied into the runtime': swap('FROM node-runtime AS runtime\n',
      'FROM node-runtime AS runtime\nCOPY --from=docker.io/library/busybox:latest /bin/busybox /bin/sh\n'),
    'pinned registry image copied into the migration': swap('FROM node-runtime AS migration\n',
      'FROM node-runtime AS migration\nCOPY --from=docker.io/library/busybox@sha256:' + '0'.repeat(64) + ' /bin/busybox /bin/sh\n'),
    'registry image copied into a build stage': swap('COPY --from=build /app/packages/api-client/dist ./packages/api-client/dist\n\n',
      'COPY --from=build /app/packages/api-client/dist ./packages/api-client/dist\nCOPY --from=node:22-bookworm-slim /bin/bash /bin/sh\n\n'),
    'upper-case --FROM': swap('FROM node-runtime AS runtime\n', 'FROM node-runtime AS runtime\nCOPY --FROM=docker.io/library/busybox /bin/busybox /bin/sh\n'),
    'root after the nonroot user in the runtime': swap('USER 65532:65532\nEXPOSE 3002\n', 'USER 65532:65532\nEXPOSE 3002\nUSER 0\n'),
    'root after the nonroot user in the migration': swap('USER 65532:65532\nCMD ["scripts/apply-migrations.mjs"]',
      'USER 65532:65532\nUSER root\nCMD ["scripts/apply-migrations.mjs"]'),
  }
  // Anything placed in node-runtime after the strip step reaches every runtime and
  // migration image, so node-runtime must end there (only blank and comment lines may
  // follow before the next FROM), with or without the blank line and behind a comment.
  const added = {
    'COPY from a build stage': 'COPY --from=build /app /app',
    'COPY of libssl from an unpinned image': 'COPY --from=node:22-bookworm-slim /usr/lib/aarch64-linux-gnu/libssl.so.3 /usr/lib/aarch64-linux-gnu/libcrypto.so.3 /usr/lib/aarch64-linux-gnu/',
    'COPY of a shell from an unpinned image': 'COPY --from=docker.io/library/busybox:latest /bin/busybox /bin/sh',
    'COPY from the build context': 'COPY scripts/local-environment.mjs /etc/ssl/certs/ca-certificates.crt',
    'RUN with network': 'RUN ["/nodejs/bin/node", "-e", "fetch(\'https://example.invalid\')"]',
    'root user': 'USER 0',
    'NODE_OPTIONS': 'ENV NODE_OPTIONS=--require=/x.js',
    'LD_PRELOAD': 'ENV LD_PRELOAD=/x.so',
    'indented ENV': '  ENV SSL_CERT_FILE=/x',
    'ONBUILD': 'ONBUILD USER 0',
  }
  for (const [name, line] of Object.entries(added)) {
    mutations[`${name} after the strip step`] = swap(nodeRuntimeStages, `${nodeRuntimeStages}${line}\n\n`)
    mutations[`${name} after the strip step behind a comment`] = swap(nodeRuntimeStages, `${nodeRuntimeStages}# reviewed\n${line}\n`)
    mutations[`${name} directly after the strip step`] = swap(nodeRuntimeStages, `${nodeRuntimeStages.slice(0, -1)}${line}\n\n`)
  }
  for (const [name, mutated] of Object.entries(mutations)) {
    assert.notEqual(mutated, text, name)
    assert.throws(() => { for (const target of targets('ehr-api')) nodeRuntimeStage('ehr-api', mutated, target) }, assert.AssertionError, name)
  }
})

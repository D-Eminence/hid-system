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
  }
  for (const [name, mutated] of Object.entries(mutations)) {
    assert.notEqual(mutated, text, name)
    assert.throws(() => { for (const target of targets('ehr-api')) nodeRuntimeStage('ehr-api', mutated, target) }, assert.AssertionError, name)
  }
})

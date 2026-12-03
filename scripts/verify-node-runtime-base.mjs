// The reviewed Node runtime base shared by every service image (Q304 A). Imported by
// verify-container-platform.mjs and verify-platform-graph.mjs; no I/O of its own.
//
// Every Node runtime, and the EHR migration target, starts FROM node-runtime: the
// pinned Distroless Node image less exactly removedRuntimePackages. One RUN deletes
// their files (each package's own md5sums list), the libz and libzstd links and their
// dpkg records, and fails if any of their libraries is left. It executes the pinned
// Distroless busybox from a read-only bind mount with no network, so nothing from the
// busybox image enters the image and the base layers stay byte-identical to the digest.
// distrolessBusybox is the static-debian13 :debug tag as resolved on 2026-12-03 (the
// only static-debian13 variant with /busybox; :latest was sha256:4c2cd1de... and has
// none), so a repin must take the :debug digest again and be re-reviewed.
import assert from 'node:assert/strict'

export const distrolessNodeRuntime = 'gcr.io/distroless/nodejs22-debian13@sha256:ac59d472876898dec74a0299bda277f68805a6db49236f46157ed2c330b2db34'
export const distrolessBusybox = 'gcr.io/distroless/static-debian13@sha256:a97e59debfbb00f104068c1de7d9c6d4163abc117d437d97797ba31b14e9ce9f'
export const removedRuntimePackages = Object.freeze(['libssl3t64', 'libzstd1', 'zlib1g'])
export const nodeRuntimeStrip = 'RUN --mount=type=bind,from=distroless-busybox,source=/busybox,target=/busybox --network=none ' +
  `["/busybox/sh", "-c", "set -eu; PATH=/busybox; cd /; for p in ${removedRuntimePackages.join(' ')}; do s=var/lib/dpkg/status.d/$p; ` +
  "for f in $(sed 's/^[0-9a-f]*  //' $s.md5sums); do rm -- $f; done; rm -- $s $s.md5sums; rmdir -- usr/share/doc/$p; done; " +
  'rm -- usr/lib/*-linux-gnu/libz.so.1 usr/lib/*-linux-gnu/libzstd.so.1; rmdir -- usr/lib/*-linux-gnu/engines-3; ' +
  "if ls usr/lib/*-linux-gnu | grep -E '^(engines-3$|lib(ssl|crypto|z|zstd)[.]so)'; then exit 1; fi\"]"
export const nodeRuntimeStages = [
  `FROM ${distrolessBusybox} AS distroless-busybox`,
  `FROM ${distrolessNodeRuntime} AS node-runtime`,
  nodeRuntimeStrip,
].join('\n') + '\n\n'
// Every service directory with a Dockerfile.
export const nodeRuntimeServices = Object.freeze(['ehr-api', 'event-dispatcher', 'identity-api', 'lab-api', 'notification-api',
  'notification-worker', 'ocr-api', 'ocr-worker', 'outreach-api', 'pharmacy-api', 'support-api'])
// Each image target and the Dockerfile stages it may have: the build stages run on the
// Node build image; the shipped targets start FROM node-runtime.
const allowedStage = /^FROM (?:node:22-bookworm-slim AS (?:build|production-dependencies)|node-runtime AS (?:runtime|migration))$/
// The only stages any COPY --from may name: nothing is copied from a registry image,
// from node-runtime or from the busybox stage (that is used only by the strip RUN mount).
const allowedCopyFrom = /^--from=(?:build|production-dependencies)$/
const instruction = line => line !== '' && !line.startsWith('#')

// Holds one service Dockerfile to the reviewed node-runtime base and returns the text
// of the stage named target (from its FROM line up to the next FROM, or the end).
export function nodeRuntimeStage(service, dockerfile, target) {
  const count = text => dockerfile.split(text).length - 1
  assert.equal(count(nodeRuntimeStages), 1, `${service} must build node-runtime exactly as reviewed (Q304 A)`)
  // node-runtime is exactly its FROM line and the strip RUN: the reviewed lines start
  // an instruction (nothing before them continues onto them) and the next instruction
  // after them, past blank and comment lines only, starts the next stage.
  const base = dockerfile.indexOf(nodeRuntimeStages)
  const before = dockerfile.slice(0, base).split('\n')
  assert.equal(before.pop(), '', `${service} must start the node-runtime stages on their own line`)
  assert.ok(!/\\\s*$/.test(before.filter(instruction).at(-1) ?? ''), `${service} must not continue an instruction into the node-runtime stages`)
  const after = dockerfile.slice(base + nodeRuntimeStages.length).split('\n').find(instruction)
  assert.match(after ?? '', /^FROM /, `${service} node-runtime must hold nothing but the reviewed strip step (Q304 A)`)
  for (const from of dockerfile.match(/--from\S*/gi) ?? []) {
    assert.match(from, allowedCopyFrom, `${service} may copy only from its build stages, not ${from}`)
  }
  assert.equal(count('gcr.io/'), 2, `${service} must name a registry image only in the node-runtime stages`)
  assert.equal(count('distroless-busybox'), 2, `${service} must use the busybox image only for the node-runtime RUN`)
  assert.equal(count('--mount'), 1, `${service} must not mount anything else into a build step`)
  assert.equal(count('--network'), 1, `${service} must not change any other step's network`)
  for (const line of dockerfile.split('\n').filter(line => /^\s*FROM\s/i.test(line))) {
    assert.ok(allowedStage.test(line) || nodeRuntimeStages.includes(`${line}\n`), `${service} has an unreviewed stage: ${line}`)
  }
  assert.ok(!/^\s*FROM\s[^\n]*\bAS\s+node-runtime\b[^\n]*$/im.test(dockerfile.replace(nodeRuntimeStages, '')),
    `${service} must define node-runtime once`)
  assert.equal(count(`\nFROM node-runtime AS ${target}\n`), 1, `${service} ${target} must start FROM the node-runtime base once`)
  const start = dockerfile.indexOf(`\nFROM node-runtime AS ${target}\n`) + 1
  assert.ok(start > dockerfile.indexOf(nodeRuntimeStages), `${service} ${target} must follow the node-runtime stages`)
  const next = dockerfile.indexOf('\nFROM ', start)
  const stage = dockerfile.slice(start, next < 0 ? undefined : next + 1)
  assert.doesNotMatch(stage, /^\s*(?:RUN|ADD|SHELL)\s/im, `${service} ${target} must not run commands, fetch files or set a shell`)
  assert.doesNotMatch(stage, /--from=(?:distroless-busybox|node-runtime)\b/, `${service} ${target} must not copy from the base stages`)
  assert.match(stage, /^USER 65532:65532$/m, `${service} ${target} must run as the Distroless nonroot UID`)
  assert.equal([...stage.matchAll(/^\s*USER\s+(.*)$/gim)].at(-1)?.[1], '65532:65532', `${service} ${target} must end as the Distroless nonroot UID`)
  return stage
}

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
// distrolessNodeRuntime is the nodejs22-debian13 :latest index pushed 2026-12-09 (arm64
// manifest sha256:d83d8e69..., libc6 2.41-12+deb13u6, Node 22.24.0); the strip step and the
// elf_inventory of security/production-runtime-assessment.json were re-checked against it
// (security/libc6-deb13u6-runtime-evidence.json).
import assert from 'node:assert/strict'

export const distrolessNodeRuntime = 'gcr.io/distroless/nodejs22-debian13@sha256:18cfb30cddc42315df630272b093422e18cc692168fc5c0d46b201a1735c250b'
export const distrolessBusybox = 'gcr.io/distroless/static-debian13@sha256:a97e59debfbb00f104068c1de7d9c6d4163abc117d437d97797ba31b14e9ce9f'
// The Node build image of the build and production-dependencies stages: node:22-bookworm-slim
// by the digest of its multi-arch index as resolved on 2026-12-05 (pushed 2026-11-24, Node
// 22.23.5; linux/arm64 manifest sha256:dbfc182a..., linux/amd64 sha256:d20a7b8b...). These
// stages produce dist/ and node_modules, so a repin takes the index digest of the tag again
// (not a platform manifest), checks that both platforms carry Node 22, and is re-reviewed.
export const nodeBuildImage = 'node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb'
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
// pinned Node build image (nodeBuildImage, by digest; the bare tag, another digest or
// registry path, and FROM flags are refused); the shipped targets start FROM node-runtime.
const escapeRegExp = text => text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
const allowedStage = new RegExp(`^FROM (?:${escapeRegExp(nodeBuildImage)} AS (?:build|production-dependencies)|node-runtime AS (?:runtime|migration))$`)
// The only stages any COPY --from may name: nothing is copied from a registry image,
// from node-runtime or from the busybox stage (that is used only by the strip RUN mount).
const allowedCopyFrom = /^--from=(?:build|production-dependencies)$/
const instruction = line => line !== '' && !line.startsWith('#')
// What the runtime and migration stages may hold, by instruction. ENV is exact
// NAME=value pairs, a COPY --from takes only built files under /app/ (and identity-api's
// empty token directory, which verify-container-platform holds to its exact line), and
// identity-api alone declares its token volume. Every WORKDIR and COPY destination is
// under /app (and identity-api's token directory). Nothing else: no RUN, ADD, SHELL,
// ENTRYPOINT, ONBUILD, ARG or LABEL, and no second USER, CMD, HEALTHCHECK, STOPSIGNAL
// or VOLUME.
const finalStageInstructions = new Set(['ENV', 'WORKDIR', 'COPY', 'USER', 'EXPOSE', 'STOPSIGNAL', 'HEALTHCHECK', 'CMD', 'VOLUME'])
// Exported for scripts/check-node-image.mjs, which holds each built image's config to them.
export const finalStageEnv = service => new Set(['NODE_ENV=production', ...{
  'event-dispatcher': ['EVENT_DISPATCHER_STATUS_HOST=0.0.0.0'],
  'notification-worker': ['NOTIFICATION_WORKER_STATUS_HOST=0.0.0.0'],
}[service] ?? []])
// identity-api's empty workload token directory, the one path outside /app a final stage may write.
export const workloadTokenDirectory = '/var/run/hid/workload-tokens'
export const finalStageVolumes = service => service === 'identity-api' ? [`VOLUME ["${workloadTokenDirectory}"]`] : []
const finalStageCopyFlag = /^--(?:chown=65532:65532|chmod=0[0-7]{3}|from=(?:build|production-dependencies))$/
const tokenDirectory = (service, path) => service === 'identity-api' && path === workloadTokenDirectory
const appPath = path => /^\/app(?:\/[\w@.-]+)*\/?$/.test(path) && !/\/\.\.?(?:\/|$)/.test(path)
const builtFile = (service, source) => (appPath(source) && source.replace(/\/$/, '') !== '/app') || tokenDirectory(service, source)
// A ./ destination is resolved against the stage's own WORKDIR, which is under /app.
// Before the stage sets one, ./ would be the base image's working directory, so it is refused.
const copyDestination = (service, target, workdir) => tokenDirectory(service, target) ||
  appPath(target.startsWith('./') ? `${workdir?.replace(/\/$/, '')}/${target.slice(2)}` : target)
// What the build stages may hold: they install and compile, so RUN is free text, but
// with no flags (no --mount, --network, --security or --device), no ADD of a URL or
// archive, and COPY only from the context or the other build stage.
const buildStageInstructions = new Set(['WORKDIR', 'ENV', 'COPY', 'RUN'])
// The instructions a stage may hold at most once: a second one would replace the first.
const finalStageOnce = ['USER', 'CMD', 'HEALTHCHECK', 'STOPSIGNAL', 'VOLUME']

// The Dockerfile syntax these checks can read line by line (Q304 A review, 4 Dec).
// BuildKit joins a line that ends in the escape character to the next one with no
// separator (USER\ + " 0" is USER 0), skips comment and blank lines inside such a
// continuation, reads heredoc bodies (<<EOF) as file content, and on the first lines
// takes # or // parser directives: syntax= runs another frontend image, which then
// decides the whole build, and escape= moves continuation to the backtick. So every
// service Dockerfile keeps to a subset in which each instruction starts at column 0:
//   - printable ASCII and newlines only (no CR, tab or byte-order mark), no trailing
//     spaces and no whitespace-only lines;
//   - no parser directive, in any case and on any line;
//   - comments start at column 0 and blank lines are empty;
//   - an instruction is an upper-case keyword at column 0 and one space;
//   - only RUN, ENV and HEALTHCHECK continue, with " \" ending the line, and each line
//     that continues them is indented and is neither a comment nor blank;
//   - no heredoc.
// Returns each instruction joined as BuildKit joins it, with the keyword and its line.
const continuedInstructions = new Set(['RUN', 'ENV', 'HEALTHCHECK'])
export function dockerfileInstructions(service, dockerfile) {
  assert.match(dockerfile, /^[\n\x20-\x7e]*$/, `${service} Dockerfile must be printable ASCII with plain newlines`)
  const instructions = []
  let open = null
  for (const [index, line] of dockerfile.split('\n').entries()) {
    const at = `${service} Dockerfile line ${index + 1}`
    assert.doesNotMatch(line, / $/, `${at} must not end in a space`)
    assert.doesNotMatch(line, /^\s*(?:#|\/\/)\s*(?:syntax|escape|check)\s*=/i, `${at}: no parser directives (Q304 A)`)
    assert.ok(!line.includes('<<'), `${at}: no heredocs (Q304 A)`)
    if (open) {
      assert.match(line, /^ +[^ #]/, `${at} must continue ${open.keyword} on an indented line that is not a comment`)
      open.text += line
    } else if (line === '' || line.startsWith('#')) {
      continue
    } else {
      const keyword = /^([A-Z]+) \S/.exec(line)?.[1]
      assert.ok(keyword, `${at} must start an instruction with an upper-case keyword at column 0`)
      open = { keyword, text: line, line: index + 1 }
      instructions.push(open)
    }
    if (line.endsWith('\\')) {
      assert.ok(continuedInstructions.has(open.keyword) && line.endsWith(' \\') && !line.endsWith('\\\\'),
        `${at}: only RUN, ENV and HEALTHCHECK may continue, and only with " \\"`)
      open.text = open.text.slice(0, -1)
    } else {
      open = null
    }
  }
  assert.equal(open, null, `${service} Dockerfile must not end inside a continued instruction`)
  return instructions
}

// Holds one service Dockerfile to the reviewed node-runtime base and returns the text
// of the stage named target (from its FROM line up to the next FROM, or the end).
export function nodeRuntimeStage(service, dockerfile, target) {
  const instructions = dockerfileInstructions(service, dockerfile)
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

  // The same contract on the instructions as BuildKit reads them.
  const stages = []
  for (const each of instructions) {
    if (each.keyword === 'FROM') stages.push([each])
    else if (stages.length) stages.at(-1).push(each)
    else assert.fail(`${service} must start with FROM, not ${each.keyword}`)
  }
  const texts = stage => stage.map(each => each.text)
  const stageFrom = from => {
    const found = stages.filter(stage => stage[0].text === from)
    assert.equal(found.length, 1, `${service} must have exactly one ${from}`)
    return found[0]
  }
  const [busyboxFrom, runtimeFrom] = nodeRuntimeStages.trim().split('\n')
  for (const stage of stages) {
    assert.ok(allowedStage.test(stage[0].text) || [busyboxFrom, runtimeFrom].includes(stage[0].text), `${service} has an unreviewed stage: ${stage[0].text}`)
    if (!stage[0].text.startsWith(`FROM ${nodeBuildImage} AS `)) continue
    for (const { keyword, text, line } of stage.slice(1)) {
      const at = `${service} Dockerfile line ${line}`
      assert.ok(buildStageInstructions.has(keyword), `${at}: ${keyword} is not allowed in a build stage (Q304 A)`)
      if (keyword === 'RUN') assert.ok(!text.startsWith('RUN --'), `${at}: a build step takes no RUN flags (Q304 A)`)
      if (keyword === 'COPY') {
        for (const flag of text.split(/ +/).slice(1).filter(word => word.startsWith('--'))) {
          assert.match(flag, allowedCopyFrom, `${at}: a build-stage COPY may only name the other build stage, not ${flag}`)
        }
      }
    }
  }
  assert.deepEqual(texts(stageFrom(busyboxFrom)), [busyboxFrom], `${service} distroless-busybox must be only its FROM line (Q304 A)`)
  assert.deepEqual(texts(stageFrom(runtimeFrom)), [runtimeFrom, nodeRuntimeStrip], `${service} node-runtime must hold nothing but the reviewed strip step (Q304 A)`)
  const final = stageFrom(`FROM node-runtime AS ${target}`).slice(1)
  assert.deepEqual(texts(dockerfileInstructions(service, stage)), texts(stageFrom(`FROM node-runtime AS ${target}`)),
    `${service} ${target} must be read the same way as a whole Dockerfile`)
  let workdir = null
  for (const { keyword, text, line } of final) {
    const at = `${service} ${target} line ${line}`
    assert.ok(finalStageInstructions.has(keyword), `${at}: ${keyword} is not allowed in a runtime or migration stage (Q304 A)`)
    const words = text.split(/ +/).slice(1)
    if (keyword === 'USER') assert.equal(text, 'USER 65532:65532', `${at} must be the Distroless nonroot UID`)
    if (keyword === 'ENV') for (const pair of words) assert.ok(finalStageEnv(service).has(pair), `${at} may not set ${pair}`)
    if (keyword === 'VOLUME') assert.ok(finalStageVolumes(service).includes(text), `${at} may not declare ${text}`)
    if (keyword === 'WORKDIR') {
      assert.ok(words.length === 1 && appPath(words[0]), `${at} must work under /app`)
      workdir = words[0]
    }
    if (keyword === 'COPY') {
      const firstPath = words.findIndex(word => !word.startsWith('--'))
      const flags = firstPath < 0 ? words : words.slice(0, firstPath)
      for (const flag of flags) assert.match(flag, finalStageCopyFlag, `${at} may not use ${flag}`)
      const sources = words.slice(flags.length, -1)
      assert.ok(sources.length > 0, `${at} must name what it copies and where`)
      assert.ok(workdir || !words.at(-1).startsWith('./'), `${at} copies to ${words.at(-1)} before the stage sets its WORKDIR`)
      assert.ok(copyDestination(service, words.at(-1), workdir), `${at} must copy into /app, not ${words.at(-1)}`)
      if (flags.some(flag => flag.startsWith('--from='))) {
        assert.ok(sources.every(source => builtFile(service, source)),
          `${at} may copy only built files under /app/ from the build stages, not ${sources.join(' ')}`)
      }
    }
  }
  assert.ok(final.some(each => each.keyword === 'USER'), `${service} ${target} must set the Distroless nonroot UID`)
  for (const keyword of finalStageOnce) {
    assert.ok(final.filter(each => each.keyword === keyword).length <= 1, `${service} ${target} may have only one ${keyword}`)
  }
  return stage
}

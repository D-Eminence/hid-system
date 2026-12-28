import assert from 'node:assert/strict'
import { readdirSync, readFileSync, statSync } from 'node:fs'
import { join } from 'node:path'
import test from 'node:test'
import {
  distrolessBusybox, distrolessNodeRuntime, dockerfileInstructions, finalStageEnv, finalStageVolumes, nodeBuildImage, nodeRuntimeServices,
  nodeRuntimeStage, nodeRuntimeStages, nodeRuntimeStrip, removedRuntimePackages, workloadTokenDirectory,
} from '../verify-node-runtime-base.mjs'

const repository = join(import.meta.dirname, '..', '..')
const dockerfile = service => readFileSync(join(repository, 'services', service, 'Dockerfile'), 'utf8')
const targets = service => service === 'ehr-api' ? ['migration', 'runtime'] : ['runtime']

test('Q304 A: the base is the 2026-12-09 Distroless Node digest (libc6 2.41-12+deb13u6, Node 22.24.0) less exactly libssl3t64, libzstd1 and zlib1g', () => {
  assert.equal(distrolessNodeRuntime,
    'gcr.io/distroless/nodejs22-debian13@sha256:18cfb30cddc42315df630272b093422e18cc692168fc5c0d46b201a1735c250b')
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

test('the build stages use node:22-bookworm-slim by the digest resolved on 2026-12-05', () => {
  assert.equal(nodeBuildImage, 'node:22-bookworm-slim@sha256:be979e5523c76fa4d5ca4ebd3099078f220aa47ec39c48ad5b5df9314debd6eb')
  // The build image and the Distroless runtime carry the same Node major.
  assert.equal(/^node:(\d+)-/.exec(nodeBuildImage)?.[1], /\/nodejs(\d+)-/.exec(distrolessNodeRuntime)?.[1])
  const runtimeStages = nodeRuntimeStages.trim().split('\n').filter(line => line.startsWith('FROM '))
  for (const service of nodeRuntimeServices) {
    const froms = dockerfileInstructions(service, dockerfile(service)).filter(each => each.keyword === 'FROM').map(each => each.text)
      .filter(text => !runtimeStages.includes(text) && !text.startsWith('FROM node-runtime AS '))
    assert.deepEqual(froms, service === 'support-api' ? [`FROM ${nodeBuildImage} AS build`]
      : [`FROM ${nodeBuildImage} AS build`, `FROM ${nodeBuildImage} AS production-dependencies`], service)
  }
})

// scripts/check-node-image.mjs holds each built image's Env, Volumes and token directory to these.
test('the final-stage data the image check reads', () => {
  assert.equal(workloadTokenDirectory, '/var/run/hid/workload-tokens')
  assert.deepEqual([...finalStageEnv('event-dispatcher')], ['NODE_ENV=production', 'EVENT_DISPATCHER_STATUS_HOST=0.0.0.0'])
  assert.deepEqual([...finalStageEnv('notification-worker')], ['NODE_ENV=production', 'NOTIFICATION_WORKER_STATUS_HOST=0.0.0.0'])
  assert.deepEqual([...finalStageEnv('ehr-api')], ['NODE_ENV=production'])
  assert.deepEqual(finalStageVolumes('identity-api'), ['VOLUME ["/var/run/hid/workload-tokens"]'])
  for (const service of nodeRuntimeServices.filter(each => each !== 'identity-api')) assert.deepEqual(finalStageVolumes(service), [], service)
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
    'second node-runtime': swap('FROM node-runtime AS runtime', `FROM ${nodeBuildImage} AS node-runtime\nFROM node-runtime AS runtime`),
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

test('every service Dockerfile reads as BuildKit reads it: one instruction per line, continued only by an indented " \\"', () => {
  for (const service of nodeRuntimeServices) {
    const instructions = dockerfileInstructions(service, dockerfile(service))
    assert.equal(instructions.length, dockerfile(service).split('\n').filter(line => /^[A-Z]+ /.test(line)).length, service)
    for (const each of instructions) assert.ok(!each.text.includes('\\\n'), `${service} line ${each.line}`)
  }
  const dispatcher = dockerfileInstructions('event-dispatcher', dockerfile('event-dispatcher'))
  assert.ok(dispatcher.some(each => each.text === 'ENV NODE_ENV=production     EVENT_DISPATCHER_STATUS_HOST=0.0.0.0'))
  assert.ok(dispatcher.some(each => each.text.startsWith('HEALTHCHECK --interval=30s --timeout=15s --start-period=10s --retries=3   CMD ["/nodejs/bin/node", "-e", ')))
})

// Each of these is read by BuildKit (v0.26.0's parser) as something other than what the
// physical lines say, or puts something into a runtime or migration image that Q304 A
// does not allow. The checks must refuse them all.
test('the node-runtime contract refuses syntax BuildKit reads differently, and unreviewed runtime instructions', () => {
  const text = dockerfile('ehr-api')
  const swap = (from, to, source = text) => { assert.ok(source.includes(from), from); return source.replace(from, to) }
  const runtime = 'FROM node-runtime AS runtime\n'
  const user = 'USER 65532:65532\nEXPOSE 3002\n'
  const migration = 'USER 65532:65532\nCMD ["scripts/apply-migrations.mjs"]'
  const build = 'RUN cd services/ehr-api && npm run build\n'
  const mutations = {
    // Continuations: BuildKit removes the escape and the newline with no separator.
    'USER\\ continued to root': swap(user, `${user}USER\\\n 0\n`),
    'RUN\\ continued in the runtime': swap(user, `RUN\\\n ["/nodejs/bin/node", "-e", "1"]\n${user}`),
    'AD\\D of a URL in the runtime': swap(user, `AD\\\nD https://example.invalid/libssl.so.3 /usr/lib/aarch64-linux-gnu/libssl.so.3\n${user}`),
    'CO\\PY --fr\\om a registry image': swap(user, `CO\\\nPY --fr\\\nom=docker.io/library/busybox:latest /bin/busybox /bin/sh\n${user}`),
    'RUN --mo\\unt of a registry image in a build stage': swap(build,
      'RUN --mo\\\nunt=type=bind,from=docker.io/library/alpine:latest,target=/x cd services/ehr-api && npm run build\n'),
    'FRO\\M of a registry image': swap(runtime, 'FRO\\\nM docker.io/library/node:22 AS tools\n' + runtime),
    'root behind a continued COPY': swap(user, `${user}USER 0\nCOPY --chown=65532:65532 --from=build /app/services/ehr-api/dist \\\n  USER 65532:65532\n`),
    'continued USER': swap(user, 'USER 65532:65532 \\\n  0\nEXPOSE 3002\n'),
    'continuation without a space': swap('--retries=3 \\\n', '--retries=3\\\n'),
    'continuation with a trailing space': swap('--retries=3 \\\n', '--retries=3 \\ \n'),
    'continuation line not indented': swap('--retries=3 \\\n  CMD', '--retries=3 \\\nCMD'),
    'blank line inside a continuation': swap('--retries=3 \\\n', '--retries=3 \\\n\n'),
    'whitespace-only line inside a continuation': swap('--retries=3 \\\n', '--retries=3 \\\n  \n'),
    'comment inside a continuation': swap('--retries=3 \\\n', '--retries=3 \\\n  # reviewed\n'),
    'comment at column 0 inside a continuation': swap('--retries=3 \\\n', '--retries=3 \\\n# reviewed\n'),
    'escaped escape at the end of a line': swap('--retries=3 \\\n', '--retries=3 \\\\\n'),
    'file ending inside a continuation': `${text.trimEnd()} \\\n`,
    'whitespace-only line': swap(runtime, `  \n${runtime}`),
    'indented instruction': swap(user, `${user}  USER 0\n`),
    'lower-case instruction': swap(user, `${user}user 0\n`),
    'indented comment': swap(runtime, `  # reviewed\n${runtime}`),
    // Heredocs: the body is file content, not instructions.
    'COPY heredoc hiding the real user': swap(user, `USER 0\nCOPY <<EOF /tmp/u\nUSER 65532:65532\nEOF\nEXPOSE 3002\n`),
    'RUN heredoc in a build stage': swap(build, `RUN <<EOF\nwget https://example.invalid/x\nEOF\n${build}`),
    'heredoc hiding the reviewed base': swap(nodeRuntimeStages, `COPY <<EOF /tmp/notes\n${nodeRuntimeStages}EOF\nFROM docker.io/library/node:22 AS node-runtime\n`,
      swap(runtime, runtime)),
    // Parser directives on the first lines choose the frontend or the escape character.
    '# syntax= frontend image': `# syntax=docker.io/example/dockerfile:latest\n${text}`,
    '#syntax= with no space': `#syntax=docker.io/example/dockerfile:latest\n${text}`,
    '# SYNTAX = in upper case': `# SYNTAX = docker.io/example/dockerfile:latest\n${text}`,
    '// syntax= frontend image': `// syntax=docker.io/example/dockerfile:latest\n${text}`,
    'indented # syntax=': ` # syntax=docker.io/example/dockerfile:latest\n${text}`,
    '# syntax= after a shebang': `#!/usr/bin/env buildctl\n# syntax=docker.io/example/dockerfile:latest\n${text}`,
    '# escape= backtick': `# escape=\`\n${text}`,
    '# check= directive': `# check=skip=all\n${text}`,
    // Characters that JavaScript treats as line ends or spaces and BuildKit does not.
    'CR line endings': text.replaceAll('\n', '\r\n'),
    'CR hiding the real user': swap(user, 'USER 0\rUSER 65532:65532\nEXPOSE 3002\n'),
    'line separator hiding the real user': swap(user, 'USER 0 USER 65532:65532\nEXPOSE 3002\n'),
    'byte-order mark': `﻿${text}`,
    'tab-indented continuation': swap('--retries=3 \\\n  CMD', '--retries=3 \\\n\tCMD'),
    'trailing space': swap(user, 'USER 65532:65532 \nEXPOSE 3002\n'),
    // Only reviewed instructions in the runtime and migration stages.
    'ENTRYPOINT in the runtime': swap(user, `ENTRYPOINT ["/nodejs/bin/node", "--require", "/app/x.js"]\n${user}`),
    'ONBUILD in the runtime': swap(user, `ONBUILD COPY --from=build /app/x /app/x\n${user}`),
    'VOLUME in the runtime': swap(user, `VOLUME ["/tmp"]\n${user}`),
    'LABEL in the runtime': swap(user, `LABEL reviewed=no\n${user}`),
    'ARG in the runtime': swap(user, `ARG NODE_OPTIONS\n${user}`),
    'ENV NODE_OPTIONS in the runtime': swap(user, `ENV NODE_OPTIONS=--require=/app/x.js\n${user}`),
    'ENV LD_PRELOAD in the migration': swap(migration, `ENV LD_PRELOAD=/app/x.so\n${migration}`),
    'second ENV pair': swap('FROM node-runtime AS runtime\nENV NODE_ENV=production\n', 'FROM node-runtime AS runtime\nENV NODE_ENV=production SSL_CERT_FILE=/app/x\n'),
    'another service\'s ENV': swap('FROM node-runtime AS runtime\nENV NODE_ENV=production\n', 'FROM node-runtime AS runtime\nENV NODE_ENV=production EVENT_DISPATCHER_STATUS_HOST=0.0.0.0\n'),
    'USER by name': swap(user, 'USER nonroot\nEXPOSE 3002\n'),
    'second USER of another UID': swap(user, `USER 1000:1000\n${user}`),
    // COPY --from takes only built files under /app/.
    'a build-stage shell': swap(user, `COPY --from=build /bin/bash /app/bash\n${user}`),
    'the build image\'s libssl': swap(user, `COPY --from=build /usr/lib/aarch64-linux-gnu/libssl.so.3 /usr/lib/aarch64-linux-gnu/libcrypto.so.3 /app/lib/\n${user}`),
    'a path climbing out of /app/': swap(user, `COPY --from=build /app/../bin/sh /app/sh\n${user}`),
    'identity-api\'s token directory in another image': swap(user, `COPY --chown=65532:65532 --chmod=0700 --from=production-dependencies /var/run/hid/workload-tokens /app/tokens\n${user}`),
    'COPY --link': swap(user, `COPY --link --from=build /app/services/ehr-api/dist /app/dist\n${user}`),
    'COPY --chown root': swap(user, `COPY --chown=0:0 --from=build /app/services/ehr-api/dist /app/dist\n${user}`),
    'COPY --from in JSON form': swap(user, `COPY --from=build ["/bin/sh", "/app/sh"]\n${user}`),
    'an instruction before the first FROM': `ARG BASE=node-runtime\n${text}`,
    // Nothing is written outside /app, and nothing reviewed is replaced by a second copy.
    'COPY from the context into the system libraries': swap(user, `COPY --chown=65532:65532 vendor/libssl.so.3 /usr/lib/aarch64-linux-gnu/libssl.so.3\n${user}`),
    'COPY over the Node binary': swap(user, `COPY --from=build /app/services/ehr-api/dist/main.js /nodejs/bin/node\n${user}`),
    'COPY to a path climbing out of /app': swap(user, `COPY --from=build /app/services/ehr-api/dist ./../../etc/\n${user}`),
    'relative COPY before the stage sets its WORKDIR': swap(runtime, `${runtime}COPY --chown=65532:65532 --from=build /app/services/ehr-api/dist/main.js ./nodejs/bin/node\n`),
    'relative COPY before the migration sets its WORKDIR': swap('FROM node-runtime AS migration\n', 'FROM node-runtime AS migration\nCOPY --chown=65532:65532 services/ehr-api/scripts ./usr/lib/\n'),
    'WORKDIR outside /app before a relative COPY': swap(user, `WORKDIR /usr/lib\nCOPY --from=build /app/services/ehr-api/dist ./\n${user}`),
    'COPY of the whole build stage /app': swap(user, `COPY --from=build /app /app\n${user}`),
    'COPY of the whole build stage /app/': swap(user, `COPY --from=build /app/ /app/\n${user}`),
    // The build stages run free-text RUN steps, but no flags, no ADD and no other instruction.
    'RUN --security=insecure in a build stage': swap(build, build.replace('RUN ', 'RUN --security=insecure ')),
    'RUN --device in a build stage': swap(build, build.replace('RUN ', 'RUN --device=vendor.example/class=x ')),
    'ADD of a URL in a build stage': swap(build, `ADD https://example.invalid/busybox /app/services/ehr-api/dist/busybox\n${build}`),
    'ADD of a git repository in a build stage': swap(build, `ADD https://example.invalid/tools.git /app/tools\n${build}`),
    'ONBUILD in a build stage': swap(build, `ONBUILD RUN true\n${build}`),
    'ARG in a build stage': swap(build, `ARG NPM_CONFIG_REGISTRY\n${build}`),
    'SHELL in a build stage': swap(build, `SHELL ["/bin/bash", "-c"]\n${build}`),
    'COPY --link in a build stage': swap(build, `COPY --link services/ehr-api/src services/ehr-api/src\n${build}`),
    'second CMD': swap('CMD ["dist/main.js"]', 'CMD ["dist/main.js"]\nCMD ["/nodejs/bin/node", "--require", "/app/x.js", "dist/main.js"]'),
    'second HEALTHCHECK': swap(user, `HEALTHCHECK NONE\n${user}`),
    'second STOPSIGNAL': swap('STOPSIGNAL SIGTERM\n', 'STOPSIGNAL SIGTERM\nSTOPSIGNAL SIGKILL\n'),
    // The build stages run only on the Node build image pinned by digest.
    'build stage by tag only': swap(`FROM ${nodeBuildImage} AS build\n`, 'FROM node:22-bookworm-slim AS build\n'),
    'production-dependencies by tag only': swap(`FROM ${nodeBuildImage} AS production-dependencies\n`,
      'FROM node:22-bookworm-slim AS production-dependencies\n'),
    'build stage by another digest': swap(`FROM ${nodeBuildImage} AS build\n`, `FROM node:22-bookworm-slim@sha256:${'0'.repeat(64)} AS build\n`),
    'build stage by digest without the tag': swap(`FROM ${nodeBuildImage} AS build\n`, `FROM ${nodeBuildImage.replace(':22-bookworm-slim@', '@')} AS build\n`),
    'build stage through docker.io/library': swap(`FROM ${nodeBuildImage} AS build\n`, `FROM docker.io/library/${nodeBuildImage} AS build\n`),
    'build stage on another Node major': swap(`FROM ${nodeBuildImage} AS build\n`, `FROM ${nodeBuildImage.replace('node:22-', 'node:24-')} AS build\n`),
    'build stage with a --platform flag': swap(`FROM ${nodeBuildImage} AS build\n`, `FROM --platform=linux/arm64 ${nodeBuildImage} AS build\n`),
    // Stage names are whole: a reviewed name with a suffix is another stage.
    'build stage name with a suffix': swap(`FROM ${nodeBuildImage} AS build\n`, `FROM ${nodeBuildImage} AS buildx\nRUN true\n\nFROM ${nodeBuildImage} AS build\n`),
    'production-dependencies stage name with a suffix': swap(`FROM ${nodeBuildImage} AS production-dependencies\n`,
      `FROM ${nodeBuildImage} AS production-dependencies-2\nRUN true\n\nFROM ${nodeBuildImage} AS production-dependencies\n`),
    'runtime stage name with a suffix': swap('FROM node-runtime AS runtime\n', 'FROM node-runtime AS runtimex\nUSER 65532:65532\n\nFROM node-runtime AS runtime\n'),
  }
  for (const [name, mutated] of Object.entries(mutations)) {
    assert.notEqual(mutated, text, name)
    assert.throws(() => { for (const target of targets('ehr-api')) nodeRuntimeStage('ehr-api', mutated, target) }, assert.AssertionError, name)
  }
  // identity-api's own exceptions stay exact.
  const identity = dockerfile('identity-api')
  const tokens = 'COPY --chown=65532:65532 --chmod=0700 --from=production-dependencies /var/run/hid/workload-tokens /var/run/hid/workload-tokens\n'
  for (const [name, mutated] of Object.entries({
    'token directory elsewhere': swap(tokens, tokens.replace('/var/run/hid/workload-tokens /', '/var/run/hid /'), identity),
    'second volume': swap('VOLUME ["/var/run/hid/workload-tokens"]\n', 'VOLUME ["/var/run/hid/workload-tokens"]\nVOLUME ["/tmp"]\n', identity),
  })) assert.throws(() => nodeRuntimeStage('identity-api', mutated, 'runtime'), assert.AssertionError, name)
})

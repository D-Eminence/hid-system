#!/usr/bin/env node
// Image-level check of every Node image (Q304 A follow-up, item 2 of the 4 Dec review's
// larger items). verify-node-runtime-base.mjs reads the Dockerfiles as text; this reads
// what BuildKit built. The build stages run free-text RUN steps, so they can leave a
// symlink under /app that a later COPY follows, or files that reviewed COPY lines carry
// into the runtime, and the runtime stage's config was only text-checked. So each final
// image (a service runtime, or the EHR migration target) is compared with node-runtime
// built from the same Dockerfile (docker build --target node-runtime, from the same
// build cache):
//   - its config: User 65532:65532, Entrypoint ["/nodejs/bin/node"] as node-runtime has
//     it, Env exactly node-runtime's plus the service's finalStageEnv, Volumes from
//     finalStageVolumes, Cmd, WorkingDir, ExposedPorts, StopSignal and Healthcheck as
//     the stage gives them, the source and revision labels, and every other key as
//     node-runtime has it;
//   - its files, read from the archive's config and every layer with whiteouts applied:
//     outside /app every path equals node-runtime's (type, mode, owner, size, link
//     target, content, device, xattrs), except identity-api's empty token directory;
//     under /app nothing is setuid or setgid, a device, a fifo or file-capable, and no
//     symlink or hardlink leads out of /app.
// Content under /app is not compared: the build output is what the image is for.
//
// Usage: node scripts/check-node-image.mjs <component> <image>
// Writes $BUILD_EVIDENCE_DIR/node-image-check.json when that is set.
// Exit 0: the image matches. 1: it breaks the contract. 2: usage or input error.
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { mkdirSync, mkdtempSync, readFileSync, rmdirSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, posix, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { isDeepStrictEqual } from 'node:util'
import * as zlib from 'node:zlib'
import {
  dockerfileInstructions, finalStageEnv, finalStageVolumes, nodeRuntimeServices, nodeRuntimeStage, workloadTokenDirectory,
} from './verify-node-runtime-base.mjs'

const schema = 'hid.node-image-check/v1'
const sourceLabel = 'org.opencontainers.image.source'
const revisionLabel = 'org.opencontainers.image.revision'
const source = 'https://github.com/D-Eminence/hid-system'
const nodeEntrypoint = Object.freeze(['/nodejs/bin/node'])
const nonrootUser = '65532:65532'

// Exit 2: the check could not read its input (usage, docker, archive, tar or Dockerfile).
export class InputError extends Error {}
// Exit 1: the image does not hold to the contract.
export class ImageError extends Error {}
const input = message => { throw new InputError(message) }
const refuse = message => { throw new ImageError(message) }
const sha256 = bytes => createHash('sha256').update(bytes).digest('hex')
const show = path => `/${path}`
const parentOf = path => path.includes('/') ? path.slice(0, path.lastIndexOf('/')) : ''
const inApp = path => path === 'app' || path.startsWith('app/')
const format = value => value === undefined ? 'nothing' : JSON.stringify(value)
const octal = mode => `0${mode.toString(8).padStart(3, '0')}`

// The component's Dockerfile and target. Only Node images: the gateway has its own check.
export function nodeImageTarget(component) {
  if (component === 'database-migration') {
    return { component, service: 'ehr-api', target: 'migration', dockerfile: 'services/ehr-api/Dockerfile' }
  }
  if (nodeRuntimeServices.includes(component)) {
    return { component, service: component, target: 'runtime', dockerfile: `services/${component}/Dockerfile` }
  }
  return input(`${JSON.stringify(component)} is not a Node image (the 11 services and database-migration)`)
}
export const nodeImageComponents = Object.freeze([...nodeRuntimeServices, 'database-migration'])

// The pack and publish steps of production-backend-build.mjs and staging-backend-build.mjs
// call this, so the image they save and push is the one this check passed, by image ID.
export function assertPassedCheck(report, component, image, imageId) {
  if (report?.schema !== schema || report.component !== component || report.image !== image || report.status !== 'passed'
    || !Array.isArray(report.problems) || report.problems.length !== 0 || !/^sha256:[0-9a-f]{64}$/.test(imageId ?? '')
    || report.image_id !== imageId) {
    throw Error(`node-image-check.json is not a passed check of ${image} (${imageId}) for ${component}`)
  }
}

// ---- tar ----------------------------------------------------------------------------
const block = 512
const entryTypes = new Map([['0', 'file'], ['\0', 'file'], ['7', 'file'], ['1', 'hardlink'], ['2', 'symlink'],
  ['3', 'char'], ['4', 'block'], ['5', 'dir'], ['6', 'fifo']])
const paxIgnored = new Set(['mtime', 'atime', 'ctime', 'uname', 'gname', 'comment', 'charset', 'hdrcharset'])
const field = (header, start, length) => {
  const bytes = header.subarray(start, start + length)
  const end = bytes.indexOf(0)
  return bytes.toString('latin1', 0, end < 0 ? length : end)
}
function number(header, start, length, at) {
  const bytes = header.subarray(start, start + length)
  let value
  if (bytes[0] & 0x80) {
    if (bytes[0] === 0xff) input(`${at}: negative base-256 number`)
    value = BigInt(bytes[0] & 0x7f)
    for (const byte of bytes.subarray(1)) value = (value << 8n) | BigInt(byte)
  } else {
    const digits = bytes.toString('latin1').replace(/^[\0 ]+|[\0 ]+$/g, '')
    if (digits === '') return 0
    if (!/^[0-7]+$/.test(digits)) input(`${at}: bad octal number ${JSON.stringify(digits)}`)
    value = BigInt(`0o${digits}`)
  }
  if (value > BigInt(Number.MAX_SAFE_INTEGER)) input(`${at}: number out of range`)
  return Number(value)
}
const decimal = (value, at) => /^\d{1,15}$/.test(value) ? Number(value) : input(`${at}: bad number ${JSON.stringify(value)}`)
// Paths are keys without a leading "./" or "/" and without a trailing "/"; the root is ''.
// Names are read as bytes (latin1), so two different names never meet in one key.
export function normalPath(raw, at = 'tar') {
  if (raw.includes('\0')) input(`${at}: NUL in path ${JSON.stringify(raw)}`)
  let path = raw
  while (path.startsWith('./')) path = path.slice(2)
  path = path.replace(/^\/+/, '').replace(/\/+$/, '')
  if (path === '' || path === '.') return ''
  if (path.split('/').some(part => part === '' || part === '.' || part === '..')) {
    input(`${at}: path ${JSON.stringify(raw)} has an empty, "." or ".." component`)
  }
  return path
}
function paxRecords(data, at) {
  const records = new Map()
  let offset = 0
  while (offset < data.length) {
    const space = data.indexOf(0x20, offset)
    const length = space < 0 ? NaN : Number(data.toString('latin1', offset, space))
    if (!Number.isSafeInteger(length) || length <= 0 || offset + length > data.length || data[offset + length - 1] !== 0x0a) {
      input(`${at}: bad PAX record`)
    }
    const record = data.toString('latin1', space + 1, offset + length - 1)
    const equals = record.indexOf('=')
    if (equals <= 0) input(`${at}: bad PAX record`)
    records.set(record.slice(0, equals), record.slice(equals + 1))
    offset += length
  }
  return records
}

// Reads a tar archive (POSIX ustar with PAX, or old GNU) into entries
// { path, type, mode, uid, gid, size, linkname, devmajor, devminor, xattrs, sha256 }.
// Every header checksum is verified; mtime, uname and gname are dropped. A global PAX
// header, a sparse file or any type other than file, hardlink, symlink, char, block,
// dir and fifo is refused.
export function readTar(buffer, where = 'tar', { keepData = false } = {}) {
  const entries = []
  let offset = 0
  let pending = {}
  for (;;) {
    if (offset + block > buffer.length) input(`${where}: ends without an end-of-archive block`)
    const header = buffer.subarray(offset, offset + block)
    const at = `${where} at byte ${offset}`
    let raw = 0, unsigned = 0, signed = 0
    for (let index = 0; index < block; index++) {
      const byte = header[index]
      raw += byte
      const counted = index >= 148 && index < 156 ? 0x20 : byte
      unsigned += counted
      signed += counted > 127 ? counted - 256 : counted
    }
    if (raw === 0) break
    const stored = number(header, 148, 8, at)
    if (stored !== unsigned && stored !== signed) input(`${at}: header checksum mismatch`)
    const magic = header.toString('latin1', 257, 263)
    const posixHeader = magic === 'ustar\0'
    if (!posixHeader && header.toString('latin1', 257, 265) !== 'ustar  \0') input(`${at}: not a ustar or GNU tar header`)
    const flag = String.fromCharCode(header[156])
    const declared = pending.size ?? number(header, 124, 12, at)
    const dataStart = offset + block
    let name = field(header, 0, 100)
    if (posixHeader && field(header, 345, 155)) name = `${field(header, 345, 155)}/${name}`
    if (['x', 'L', 'K', 'g'].includes(flag)) {
      const size = number(header, 124, 12, at)
      if (dataStart + size > buffer.length) input(`${at}: truncated`)
      const data = buffer.subarray(dataStart, dataStart + size)
      if (flag === 'g') input(`${at}: global PAX header`)
      if (flag === 'L') pending.path = field(data, 0, data.length)
      if (flag === 'K') pending.linkpath = field(data, 0, data.length)
      if (flag === 'x') {
        for (const [key, value] of paxRecords(data, at)) {
          if (key === 'path' || key === 'linkpath') pending[key] = value === '' ? input(`${at}: empty PAX ${key}`) : value
          else if (key === 'size' || key === 'uid' || key === 'gid') pending[key] = decimal(value, at)
          else if (key.startsWith('SCHILY.xattr.')) (pending.xattrs ??= {})[key.slice('SCHILY.xattr.'.length)] = value
          else if (key.startsWith('GNU.sparse.')) input(`${at}: sparse files are not supported`)
          else if (!paxIgnored.has(key)) input(`${at}: unknown PAX record ${JSON.stringify(key)}`)
        }
      }
      offset = dataStart + Math.ceil(size / block) * block
      continue
    }
    const rawName = pending.path ?? name
    let type = entryTypes.get(flag)
    if (!type) input(`${at}: unsupported entry type ${JSON.stringify(flag)} for ${JSON.stringify(rawName)}`)
    if (flag === '\0' && rawName.endsWith('/')) type = 'dir'
    const size = type === 'file' ? declared : 0
    if (dataStart + size > buffer.length) input(`${at}: truncated`)
    const xattrs = Object.fromEntries(Object.entries(pending.xattrs ?? {})
      .map(([key, value]) => [key, Buffer.from(value, 'latin1').toString('base64')]).sort(([a], [b]) => a < b ? -1 : a > b ? 1 : 0))
    const entry = {
      path: normalPath(rawName, at), type, mode: number(header, 100, 8, at) & 0o7777,
      uid: pending.uid ?? number(header, 108, 8, at), gid: pending.gid ?? number(header, 116, 8, at), size,
      linkname: '', devmajor: 0, devminor: 0, xattrs, sha256: '',
    }
    const linkname = pending.linkpath ?? field(header, 157, 100)
    if (type === 'symlink') entry.linkname = linkname
    if (type === 'hardlink') entry.linkname = normalPath(linkname, at)
    if (type === 'char' || type === 'block') {
      entry.devmajor = number(header, 329, 8, at)
      entry.devminor = number(header, 337, 8, at)
    }
    if (type === 'file') {
      const data = buffer.subarray(dataStart, dataStart + size)
      entry.sha256 = sha256(data)
      if (keepData) Object.defineProperty(entry, 'data', { value: data })
    }
    entries.push(entry)
    pending = {}
    offset = dataStart + Math.ceil(size / block) * block
  }
  if (Object.keys(pending).length) input(`${where}: ends after a PAX or long-name header with no entry`)
  return entries
}

function decompress(bytes, where) {
  try {
    if (bytes.length >= 2 && bytes[0] === 0x1f && bytes[1] === 0x8b) return zlib.gunzipSync(bytes)
    if (bytes.length >= 4 && bytes.readUInt32LE(0) === 0xfd2fb528) {
      if (typeof zlib.zstdDecompressSync !== 'function') input(`${where}: zstd layer, and this Node has no zstd`)
      return zlib.zstdDecompressSync(bytes)
    }
  } catch (error) {
    if (error instanceof InputError) throw error
    input(`${where}: cannot decompress: ${error.message}`)
  }
  return null
}

// Reads a docker save archive (OCI layout plus manifest.json, as both image stores write
// it). manifest.json must name exactly one image. Every blobs/sha256/<hex> must hash to
// its name, and every layer (plain, gzip or zstd) must uncompress to its diff_id.
// Returns the config digest as id, and as references the digests of the manifests (and
// the indexes naming them) in the archive that name exactly this config and these layers:
// the classic image store's image ID is the config digest, the containerd store's is one
// of those.
export function readImageArchive(buffer, where = 'archive') {
  const files = new Map()
  for (const entry of readTar(buffer, where, { keepData: true })) {
    if (entry.type === 'dir') continue
    if (entry.type !== 'file') input(`${where}: unexpected ${entry.type} ${entry.path}`)
    if (files.has(entry.path)) input(`${where}: ${entry.path} appears twice`)
    files.set(entry.path, entry)
  }
  for (const [path, entry] of files) {
    const blob = /^blobs\/sha256\/([0-9a-f]{64})$/.exec(path)
    if (blob && entry.sha256 !== blob[1]) refuse(`${where}: ${path} does not hash to its name (sha256:${entry.sha256})`)
  }
  const json = (path, what) => {
    const file = files.get(normalPath(path, where)) ?? input(`${where}: no ${what} (${path})`)
    try { return JSON.parse(file.data.toString('utf8')) } catch { return input(`${where}: ${what} is not JSON`) }
  }
  const manifest = json('manifest.json', 'manifest.json')
  if (!Array.isArray(manifest) || manifest.length !== 1) input(`${where}: manifest.json must name exactly one image`)
  const { Config: configPath, Layers: layerPaths } = manifest[0] ?? {}
  if (typeof configPath !== 'string' || !Array.isArray(layerPaths) || !layerPaths.every(path => typeof path === 'string')) {
    input(`${where}: manifest.json must give Config and Layers`)
  }
  const configFile = files.get(normalPath(configPath, where)) ?? input(`${where}: no config (${configPath})`)
  const config = json(configPath, 'config')
  const diffIds = config?.rootfs?.diff_ids
  if (config?.rootfs?.type !== 'layers' || !Array.isArray(diffIds) || diffIds.length !== layerPaths.length) {
    refuse(`${where}: the config's rootfs does not list one diff_id per layer`)
  }
  const layers = layerPaths.map((path, index) => {
    const at = `${where} layer ${index + 1}`
    const file = files.get(normalPath(path, where)) ?? input(`${at}: no ${path}`)
    const tar = decompress(file.data, at)
    const diffId = `sha256:${tar ? sha256(tar) : file.sha256}`
    if (diffId !== diffIds[index]) refuse(`${at} (${path}) is ${diffId}, but the config lists ${diffIds[index]}`)
    return readTar(tar ?? file.data, at)
  })
  const id = `sha256:${configFile.sha256}`
  const blobDigest = path => /^blobs\/sha256\/([0-9a-f]{64})$/.exec(normalPath(path, where))?.[1]
  const layerDigests = layerPaths.map(path => `sha256:${blobDigest(path) ?? files.get(normalPath(path, where)).sha256}`)
  const documents = [...files].filter(([path, entry]) => blobDigest(path) && entry.size < 1 << 20 && entry.data[0] === 0x7b)
    .flatMap(([, entry]) => { try { return [[`sha256:${entry.sha256}`, JSON.parse(entry.data.toString('utf8'))]] } catch { return [] } })
  const references = documents.filter(([, document]) => document?.config?.digest === id && Array.isArray(document.layers)
    && isDeepStrictEqual(document.layers.map(each => each?.digest), layerDigests)).map(([digest]) => digest)
  references.push(...documents.filter(([, document]) => Array.isArray(document?.manifests)
    && document.manifests.some(each => references.includes(each?.digest))).map(([digest]) => digest))
  return { id, references, config, layers }
}

// ---- layers -------------------------------------------------------------------------
// Applies the layers in order and returns the final filesystem as a Map of path to entry.
// Whiteouts hide only what lower layers hold (OCI image layer spec), so each layer's
// whiteouts go first: D/.wh..wh..opq hides everything under D, D/.wh.NAME hides D/NAME
// and everything under it, and a whiteout of an absent path does nothing. A whiteout
// under a symlink or a file is refused: containerd resolves a symlinked parent inside the
// root, so lib/.wh..wh..opq would empty /usr/lib on a node. Then the layer's entries in
// tar order: each parent must already be a directory, so no layer writes through a
// symlink; a non-directory replaces the path and anything under it; a directory over a
// directory keeps the children. A hardlink takes its target's content and gives its own
// mode, owner and xattrs to that inode, as Docker applies it.
export function mergeLayers(layers) {
  const files = new Map()
  const deleteUnder = path => {
    const prefix = path === '' ? '' : `${path}/`
    for (const key of files.keys()) if (key !== '' && key.startsWith(prefix) && key !== path) files.delete(key)
  }
  for (const [index, entries] of layers.entries()) {
    const where = `layer ${index + 1}`
    const seen = new Set()
    const additions = []
    for (const entry of entries) {
      if (seen.has(entry.path)) refuse(`${where}: ${show(entry.path)} appears twice`)
      seen.add(entry.path)
      const name = entry.path.slice(entry.path.lastIndexOf('/') + 1)
      const parent = parentOf(entry.path)
      if (!name.startsWith('.wh.')) { additions.push(entry); continue }
      for (let up = parent; up !== ''; up = parentOf(up)) {
        const at = files.get(up)
        if (at && at.type !== 'dir') refuse(`${where}: whiteout ${show(entry.path)} is under a ${at.type} (${show(up)})`)
      }
      if (name === '.wh..wh..opq') { deleteUnder(parent); continue }
      const hidden = name.slice(4)
      if (name.startsWith('.wh..wh.') || hidden === '' || hidden === '.' || hidden === '..') {
        refuse(`${where}: unsupported whiteout ${show(entry.path)}`)
      }
      const target = parent === '' ? hidden : `${parent}/${hidden}`
      if (files.get(target)?.type === 'dir') deleteUnder(target)
      files.delete(target)
    }
    for (const entry of additions) {
      const parent = parentOf(entry.path)
      if (entry.path === '' && entry.type !== 'dir') refuse(`${where}: the root is a ${entry.type}`)
      if (entry.path !== '' && parent !== '' && files.get(parent)?.type !== 'dir') {
        refuse(`${where}: ${show(entry.path)} is under a non-directory or a missing parent (${show(parent)})`)
      }
      let added = entry
      if (entry.type === 'hardlink') {
        const target = files.get(entry.linkname)
        if (target?.type !== 'file' && target?.type !== 'hardlink') {
          refuse(`${where}: hardlink ${show(entry.path)} to ${show(entry.linkname)}, which is not a file`)
        }
        const inode = { mode: entry.mode, uid: entry.uid, gid: entry.gid, xattrs: { ...target.xattrs, ...entry.xattrs } }
        files.set(entry.linkname, { ...target, ...inode })
        added = { ...entry, ...inode, size: target.size, sha256: target.sha256 }
      }
      if (files.get(entry.path)?.type === 'dir' && added.type !== 'dir') deleteUnder(entry.path)
      files.set(entry.path, added)
    }
  }
  return files
}

// Follows the symlink at linkPath as the kernel would: component by component from the
// link's directory (or from the root for an absolute target), substituting each symlink
// met on the way and applying ".." to the resolved path. A missing component is carried
// on as written. Returns the resolved path ('' is the root), or null after 40 links.
export function resolveInImage(files, linkPath) {
  const link = files.get(linkPath)
  if (link?.type !== 'symlink') return linkPath
  const resolved = link.linkname.startsWith('/') || parentOf(linkPath) === '' ? [] : parentOf(linkPath).split('/')
  const pending = link.linkname.split('/')
  let links = 1
  while (pending.length) {
    const part = pending.shift()
    if (part === '' || part === '.') continue
    if (part === '..') { resolved.pop(); continue }
    const entry = files.get([...resolved, part].join('/'))
    if (entry?.type === 'symlink') {
      if (++links > 40) return null
      if (entry.linkname.startsWith('/')) resolved.length = 0
      pending.unshift(...entry.linkname.split('/'))
      continue
    }
    resolved.push(part)
  }
  return resolved.join('/')
}

// ---- config -------------------------------------------------------------------------
const execForm = (text, at) => {
  let value
  try { value = JSON.parse(text) } catch { value = null }
  if (!text.startsWith('[') || !Array.isArray(value) || !value.every(each => typeof each === 'string')) {
    input(`${at} must be an exec-form JSON array`)
  }
  return value
}
const healthcheckDurations = { interval: 'Interval', timeout: 'Timeout', 'start-period': 'StartPeriod', 'start-interval': 'StartInterval' }
function parseHealthcheck(text, at) {
  const match = /^HEALTHCHECK((?: +--[a-z-]+=[^ ]+)*) +CMD +(\[.*\])$/.exec(text)
  if (!match) input(`${at}: HEALTHCHECK must be flags and an exec-form CMD`)
  const healthcheck = { Test: ['CMD', ...execForm(match[2], `${at} HEALTHCHECK CMD`)] }
  const seen = new Set()
  for (const flag of match[1].trim().split(/ +/).filter(Boolean)) {
    const [, name, value] = /^--([a-z-]+)=(.*)$/.exec(flag)
    if (seen.has(name)) input(`${at}: HEALTHCHECK --${name} given twice`)
    seen.add(name)
    if (Object.hasOwn(healthcheckDurations, name)) {
      if (!/^\d+s$/.test(value)) input(`${at}: HEALTHCHECK --${name} must be whole seconds, not ${value}`)
      healthcheck[healthcheckDurations[name]] = Number(value.slice(0, -1)) * 1e9
    } else if (name === 'retries' && /^\d+$/.test(value)) {
      healthcheck.Retries = Number(value)
    } else {
      input(`${at}: HEALTHCHECK --${name}=${value} is not a flag this check reads`)
    }
  }
  return healthcheck
}

// The config values a runtime or migration stage sets, from its Dockerfile and the
// reviewed data in verify-node-runtime-base.mjs. The Dockerfile must first meet the
// node-runtime contract. An absent key is undefined.
export function expectedConfig(component, dockerfile, nodeRuntimeConfig = {}) {
  const { service, target } = nodeImageTarget(component)
  let stage
  try {
    stage = nodeRuntimeStage(service, dockerfile, target)
  } catch (error) {
    input(`${service} Dockerfile is outside the node-runtime contract: ${error.message}`)
  }
  const at = `${service} ${target}`
  const instructions = dockerfileInstructions(service, stage).slice(1)
  const all = keyword => instructions.filter(each => each.keyword === keyword)
  const argument = each => each.text.slice(each.keyword.length + 1)
  const cmd = all('CMD')
  if (cmd.length !== 1) input(`${at} must have exactly one CMD`)
  const workdir = all('WORKDIR').at(-1)
  const ports = all('EXPOSE').flatMap(each => argument(each).split(/ +/)).map(port => {
    const match = /^(\d{1,5})(?:\/(tcp|udp|sctp))?$/.exec(port) ?? input(`${at}: EXPOSE ${port} is not a port`)
    return `${match[1]}/${match[2] ?? 'tcp'}`
  })
  const volumes = finalStageVolumes(service).flatMap(text => execForm(text.slice('VOLUME '.length), `${at} VOLUME`))
  const stopSignal = all('STOPSIGNAL').at(-1)
  const healthcheck = all('HEALTHCHECK').at(-1)
  const normalWorkdir = path => posix.normalize(path).replace(/(.)\/$/, '$1')
  return {
    User: nonrootUser,
    Entrypoint: [...nodeEntrypoint],
    Env: [...(Array.isArray(nodeRuntimeConfig.Env) ? nodeRuntimeConfig.Env : []), ...finalStageEnv(service)],
    Cmd: execForm(argument(cmd[0]), `${at} CMD`),
    WorkingDir: workdir ? normalWorkdir(argument(workdir)) : nodeRuntimeConfig.WorkingDir ?? undefined,
    ExposedPorts: ports.length ? Object.fromEntries(ports.map(port => [port, {}])) : undefined,
    Volumes: volumes.length ? Object.fromEntries(volumes.map(volume => [volume, {}])) : undefined,
    StopSignal: stopSignal ? argument(stopSignal) : undefined,
    Healthcheck: healthcheck ? parseHealthcheck(healthcheck.text, at) : undefined,
    // BuildKit sets ArgsEscaped with every CMD; node-runtime has none.
    ArgsEscaped: true,
  }
}

const present = value => value === null ? undefined : value
const comparedFields = ['type', 'mode', 'uid', 'gid', 'size', 'linkname', 'sha256', 'devmajor', 'devminor', 'xattrs']
function describe(entry) {
  if (!entry) return 'nothing'
  let text = `${entry.type} ${octal(entry.mode)} ${entry.uid}:${entry.gid}`
  if (entry.type === 'file' || entry.type === 'hardlink') text += ` ${entry.size} bytes sha256:${entry.sha256.slice(0, 12)}`
  if (entry.type === 'symlink' || entry.type === 'hardlink') text += ` -> ${entry.linkname}`
  if (entry.type === 'char' || entry.type === 'block') text += ` ${entry.devmajor},${entry.devminor}`
  if (Object.keys(entry.xattrs).length) text += ` xattrs ${Object.keys(entry.xattrs).join(',')}`
  return text
}
const describeField = (name, value) => name === 'mode' ? octal(value) : JSON.stringify(value)
const childrenOf = (files, path) => [...files.keys()].filter(key => key !== path && parentOf(key) === path && key !== '')

// Compares one built image with node-runtime. image and nodeRuntime are what
// readImageArchive returns; revision, when given, is the commit the revision label must
// name. Returns the problems found (empty when the image matches) and the report.
export function checkNodeImage({ component, dockerfile, image, nodeRuntime, revision }) {
  const { service, target } = nodeImageTarget(component)
  const problems = []
  const problem = message => problems.push(message)
  const baseConfig = nodeRuntime.config?.config ?? {}
  const finalConfig = image.config?.config ?? {}
  const expected = expectedConfig(component, dockerfile, baseConfig)

  // The config keys the runtime or migration stage sets.
  for (const key of ['User', 'Entrypoint', 'Cmd', 'WorkingDir', 'ExposedPorts', 'Volumes', 'StopSignal', 'Healthcheck', 'ArgsEscaped']) {
    if (!isDeepStrictEqual(present(finalConfig[key]), expected[key])) {
      problem(`Config.${key}: expected ${format(expected[key])}, found ${format(present(finalConfig[key]))}`)
    }
  }
  if (!isDeepStrictEqual(present(finalConfig.Entrypoint), present(baseConfig.Entrypoint))) {
    problem(`Config.Entrypoint: expected node-runtime's ${format(present(baseConfig.Entrypoint))}, found ${format(present(finalConfig.Entrypoint))}`)
  }
  const env = present(finalConfig.Env) ?? []
  const baseEnv = Array.isArray(baseConfig.Env) ? baseConfig.Env : []
  const added = [...finalStageEnv(service)]
  if (!Array.isArray(env) || !env.every(pair => typeof pair === 'string' && pair.includes('='))) {
    problem(`Config.Env: expected NAME=value strings, found ${format(env)}`)
  } else {
    const names = env.map(pair => pair.slice(0, pair.indexOf('=')))
    for (const name of new Set(names.filter((name, index) => names.indexOf(name) !== index))) {
      problem(`Config.Env: ${name} appears more than once`)
    }
    // node-runtime's Env unchanged and in place, then exactly the service's pairs.
    if (!isDeepStrictEqual(env.slice(0, baseEnv.length), baseEnv) || !isDeepStrictEqual(env.slice(baseEnv.length).toSorted(), added.toSorted())) {
      problem(`Config.Env: expected ${format(expected.Env)}, found ${format(env)}`)
    }
  }
  const labels = present(finalConfig.Labels) ?? {}
  const baseLabels = present(baseConfig.Labels) ?? {}
  const imageRevision = labels?.[revisionLabel]
  if (!/^[0-9a-f]{40}$/.test(imageRevision ?? '') || (revision !== undefined && imageRevision !== revision)) {
    problem(`Config.Labels: ${revisionLabel} must be ${revision ?? 'a 40-hex commit'}, found ${format(imageRevision)}`)
  }
  const expectedLabels = { ...baseLabels, [sourceLabel]: source, [revisionLabel]: imageRevision }
  if (!isDeepStrictEqual(labels, expectedLabels)) {
    problem(`Config.Labels: expected node-runtime's labels plus exactly ${sourceLabel}=${source} and ${revisionLabel}, found ${format(labels)}`)
  }
  const controlled = new Set(['User', 'Entrypoint', 'Env', 'Cmd', 'WorkingDir', 'ExposedPorts', 'Volumes', 'StopSignal', 'Healthcheck', 'ArgsEscaped', 'Labels'])
  for (const key of new Set([...Object.keys(baseConfig), ...Object.keys(finalConfig)])) {
    if (controlled.has(key)) continue
    if (!isDeepStrictEqual(present(finalConfig[key]), present(baseConfig[key]))) {
      problem(`Config.${key}: expected node-runtime's ${format(present(baseConfig[key]))}, found ${format(present(finalConfig[key]))}`)
    }
  }
  for (const key of ['architecture', 'os', 'variant', 'os.version', 'os.features']) {
    if (!isDeepStrictEqual(present(image.config?.[key]), present(nodeRuntime.config?.[key]))) {
      problem(`${key}: expected node-runtime's ${format(present(nodeRuntime.config?.[key]))}, found ${format(present(image.config?.[key]))}`)
    }
  }
  if (image.config?.architecture !== 'arm64' || image.config?.os !== 'linux') {
    problem(`platform: expected linux/arm64, found ${image.config?.os}/${image.config?.architecture}`)
  }
  const baseIds = nodeRuntime.config?.rootfs?.diff_ids ?? []
  const ids = image.config?.rootfs?.diff_ids ?? []
  if (!isDeepStrictEqual(ids.slice(0, baseIds.length), baseIds)) {
    problem(`rootfs.diff_ids: the image does not start with node-runtime's ${baseIds.length} layers, so it was not built on this node-runtime`)
  }

  // The files outside /app: every path as node-runtime has it.
  const base = mergeLayers(nodeRuntime.layers)
  const final = mergeLayers(image.layers)
  const tokenPath = workloadTokenDirectory.slice(1)
  const tokenParent = parentOf(tokenPath)
  const tokens = service === 'identity-api' && target === 'runtime'
  let outside = 0
  for (const path of new Set([...base.keys(), ...final.keys()])) {
    if (inApp(path) || (tokens && (path === tokenParent || path === tokenPath))) continue
    const was = base.get(path), is = final.get(path)
    if (is) outside++
    if (!was) problem(`${show(path)}: not in node-runtime (${describe(is)})`)
    else if (!is) problem(`${show(path)}: removed (node-runtime has ${describe(was)})`)
    else {
      const changed = comparedFields.filter(name => !isDeepStrictEqual(was[name], is[name]))
      if (changed.length) {
        problem(`${show(path)}: ${changed.map(name => `${name} ${describeField(name, was[name])} in node-runtime, ${describeField(name, is[name])} in the image`).join('; ')}`)
      }
    }
  }
  // identity-api's token directory: an empty directory of the runtime UID, under a
  // parent that holds nothing else. BuildKit creates both for the COPY (0755; the
  // --chmod=0700 applies only to copied contents, and there are none).
  let tokenDirectory = null
  if (tokens) {
    const directory = (path, entry, children, wanted) => {
      if (entry?.type !== 'dir' || entry.mode !== 0o755 || entry.uid !== 65532 || entry.gid !== 65532 || Object.keys(entry.xattrs).length) {
        problem(`${show(path)}: expected dir 0755 65532:65532 with no xattrs, found ${describe(entry)}`)
      }
      if (!isDeepStrictEqual(children, wanted)) problem(`${show(path)}: expected ${wanted.length ? `only ${wanted.map(show).join(', ')}` : 'no entries'} in it, found ${children.length ? children.map(show).join(', ') : 'none'}`)
    }
    if (base.has(tokenParent)) problem(`${show(tokenParent)}: expected absent in node-runtime, found ${describe(base.get(tokenParent))}`)
    directory(tokenParent, final.get(tokenParent), childrenOf(final, tokenParent), [tokenPath])
    const entry = final.get(tokenPath)
    const children = childrenOf(final, tokenPath)
    directory(tokenPath, entry, children, [])
    tokenDirectory = { path: workloadTokenDirectory, type: entry?.type ?? null, mode: entry ? octal(entry.mode) : null,
      owner: entry ? `${entry.uid}:${entry.gid}` : null, entries: children.length }
  }

  // Under /app: the build output, which leads nowhere outside /app.
  const app = final.get('app')
  if (app?.type !== 'dir') problem(`/app: expected a directory, found ${describe(app)}`)
  let appEntries = 0, appSymlinks = 0
  const appXattrs = []
  for (const [path, entry] of final) {
    if (!inApp(path)) continue
    appEntries++
    if (entry.mode & 0o6000) problem(`${show(path)}: setuid or setgid (${describe(entry)})`)
    if (['char', 'block', 'fifo'].includes(entry.type)) problem(`${show(path)}: a ${entry.type} under /app`)
    if (Object.keys(entry.xattrs).length) appXattrs.push({ path: show(path), xattrs: Object.keys(entry.xattrs) })
    if (Object.hasOwn(entry.xattrs, 'security.capability')) problem(`${show(path)}: has a security.capability xattr`)
    if (entry.type === 'hardlink' && !inApp(entry.linkname)) problem(`${show(path)}: hardlink to ${show(entry.linkname)}, outside /app`)
    if (entry.type === 'symlink') {
      appSymlinks++
      const resolved = resolveInImage(final, path)
      if (resolved === null) problem(`${show(path)}: symlink loop (-> ${entry.linkname})`)
      else if (!inApp(resolved)) problem(`${show(path)}: symlink -> ${entry.linkname} resolves to ${show(resolved)}, outside /app`)
    }
  }

  const report = {
    schema, component, service, target, image_id: image.id ?? null, node_runtime_id: nodeRuntime.id ?? null,
    layers: { node_runtime: baseIds.length, image: ids.length },
    config: { ...expected, Labels: { ...baseLabels, [sourceLabel]: source, [revisionLabel]: revision ?? imageRevision ?? null } },
    files: { outside_app: outside, app_entries: appEntries, app_symlinks: appSymlinks, app_xattrs: appXattrs },
    token_directory: tokenDirectory,
    status: problems.length ? 'failed' : 'passed',
    problems,
  }
  return { problems, report }
}

// ---- command line -------------------------------------------------------------------
const repositoryRoot = fileURLToPath(new URL('../', import.meta.url))
const runCommand = (command, args, options = {}) =>
  execFileSync(command, args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'], maxBuffer: 64 * 1024 * 1024, ...options }) ?? ''

// Builds node-runtime from the component's Dockerfile (a build-cache hit after the image
// build), saves both images to a temporary directory, binds each archive to its image ID,
// and compares them. Returns the exit code.
export function main(argv = process.argv.slice(2), { run = runCommand, env = process.env, repository = repositoryRoot, log = console.log } = {}) {
  const [component, image] = argv
  let report = { schema, component: component ?? null, image: image ?? null, status: 'error', problems: [] }
  let code = 2
  let temporary = null
  const archives = []
  try {
    if (argv.length !== 2) input('usage: node scripts/check-node-image.mjs <component> <image>')
    const { dockerfile } = nodeImageTarget(component)
    const dockerfileText = readFileSync(join(repository, dockerfile), 'utf8')
    expectedConfig(component, dockerfileText)
    const docker = (args, options = {}) => {
      try {
        return run('docker', args, { cwd: repository, ...options })
      } catch (error) {
        return input(`docker ${args.slice(0, 2).join(' ')} failed: ${error.message}`)
      }
    }
    const inspect = reference => {
      let parsed
      try { parsed = JSON.parse(docker(['image', 'inspect', reference])) } catch (error) {
        if (error instanceof InputError) throw error
      }
      if (!Array.isArray(parsed) || parsed.length !== 1 || !/^sha256:[0-9a-f]{64}$/.test(parsed[0]?.Id ?? '')) {
        input(`docker image inspect ${reference} gave no single image ID`)
      }
      return parsed[0].Id
    }
    const imageId = inspect(image)
    const tag = /:([\w][\w.-]{0,127})$/.exec(image.slice(image.lastIndexOf('/') + 1))?.[1] ?? 'latest'
    const runtimeReference = `hid-ci/${component}-node-runtime:${tag}`
    docker(['buildx', 'build', '--platform', 'linux/arm64', '--target', 'node-runtime', '--provenance=false',
      '-f', dockerfile, '-t', runtimeReference, '--load', '.'], { stdio: 'inherit' })
    const runtimeId = inspect(runtimeReference)
    temporary = mkdtempSync(join(env.RUNNER_TEMP || tmpdir(), 'node-image-'))
    const imageArchive = join(temporary, 'image.tar'), runtimeArchive = join(temporary, 'node-runtime.tar')
    archives.push(imageArchive, runtimeArchive)
    docker(['save', '--output', imageArchive, image])
    docker(['save', '--output', runtimeArchive, runtimeReference])
    // The image ID binds each archive to the image that the later steps scan and pack:
    // the config digest (classic store), or a manifest or index naming exactly it.
    const read = (file, id, reference) => {
      const archive = readImageArchive(readFileSync(file), reference)
      if (archive.id !== id && !archive.references.includes(id)) {
        input(`${reference}: the saved config is ${archive.id}, but docker image inspect gives ${id}, which names no manifest of it`)
      }
      return archive
    }
    const built = read(imageArchive, imageId, image)
    const nodeRuntime = read(runtimeArchive, runtimeId, runtimeReference)
    const result = checkNodeImage({ component, dockerfile: dockerfileText, image: built, nodeRuntime,
      revision: /^[0-9a-f]{40}$/.test(tag) ? tag : undefined })
    report = { ...result.report, image, image_id: imageId, node_runtime_image: runtimeReference, node_runtime_id: runtimeId }
    code = result.problems.length ? 1 : 0
  } catch (error) {
    code = error instanceof ImageError ? 1 : 2
    report = { ...report, status: code === 1 ? 'failed' : 'error', problems: [error instanceof InputError || error instanceof ImageError ? error.message : String(error?.stack ?? error)] }
  } finally {
    for (const file of archives) rmSync(file, { force: true })
    try {
      if (temporary) rmdirSync(temporary)
    } catch (error) {
      log(`check-node-image: could not remove ${temporary}: ${error.message}`)
    }
  }
  if (env.BUILD_EVIDENCE_DIR) {
    mkdirSync(resolve(env.BUILD_EVIDENCE_DIR), { recursive: true })
    writeFileSync(join(resolve(env.BUILD_EVIDENCE_DIR), 'node-image-check.json'), `${JSON.stringify(report, null, 2)}\n`)
  }
  if (code === 0) {
    log(`check-node-image: ${component} (${report.target}) matches node-runtime: ${report.files.outside_app} paths outside /app, ${report.files.app_entries} under /app`)
  } else {
    for (const each of report.problems.slice(0, 200)) log(each)
    if (report.problems.length > 200) log(`... and ${report.problems.length - 200} more in node-image-check.json`)
    log(`check-node-image: ${component ?? '(none)'} ${code === 1 ? 'FAILED' : 'could not be checked'} with ${report.problems.length} problem${report.problems.length === 1 ? '' : 's'}`)
  }
  return code
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) process.exitCode = main()

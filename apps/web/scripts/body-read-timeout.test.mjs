import assert from 'node:assert/strict'
import { after, afterEach, before, beforeEach, test } from 'node:test'
import { createServer } from 'vite'
import { fileURLToPath } from 'node:url'

// A body that stalls after its headers and is cut off at the deadline must end as the same
// retryable timeout as a fetch that times out (Rahman's re-check of hid-system#350, 7246725881).
// Chromium rejects such a read with "TypeError: Failed to fetch", whatever the stream failed
// with, so the Response below does the same. The body fails when the request's signal aborts
// (the api-client helper that holds its deadline until the body is read) or at `failAfterMs`
// (a helper that clears its deadline at the headers, and a connection cut before the deadline).

const nativeSetTimeout = globalThis.setTimeout
const NativeResponse = globalThis.Response
class ChromiumResponse extends NativeResponse {}
for (const method of ['text', 'json', 'blob', 'arrayBuffer']) {
  ChromiumResponse.prototype[method] = async function read() {
    try { return await NativeResponse.prototype[method].call(this) } catch { throw new TypeError('Failed to fetch') }
  }
}

// Timeouts of a second or more run 100 times faster: 15 s is 150 ms, the export's 120 s is 1.2 s.
const SCALE = 100
const scaled = ms => (ms >= 1000 ? ms / SCALE : ms)

let server, identity, hidApi, admin, config
let routes
const actor = { subject: 'patient:test', accountId: '10000000-0000-4000-8000-000000000001', kind: 'patient',
  patientId: '20000000-0000-4000-8000-000000000001', email: 'synthetic@test.invalid', roles: [], permissions: [], facilities: [] }

before(async () => {
  server = await createServer({ configFile: false, resolve: { alias: { '@hid/api-client': fileURLToPath(new URL('../../../packages/api-client/src/index.ts', import.meta.url)) } }, server: { middlewareMode: true }, appType: 'custom' })
  identity = await server.ssrLoadModule('/src/lib/identityClient.ts')
  config = await server.ssrLoadModule('/src/lib/identityApiConfig.ts')
  hidApi = await server.ssrLoadModule('/src/lib/hidApi.ts')
  admin = await server.ssrLoadModule('/src/services/adminDashboard.ts')
})
after(async () => { await server?.close() })

const originalFetch = globalThis.fetch
beforeEach(() => {
  routes = []
  const storage = new Map()
  globalThis.window = { location: { origin: 'http://localhost', pathname: '/' }, setTimeout: (...args) => globalThis.setTimeout(...args),
    localStorage: { getItem: key => storage.get(key) ?? null, setItem: (key, value) => storage.set(key, String(value)), removeItem: key => storage.delete(key) } }
  globalThis.location = globalThis.window.location
  globalThis.setTimeout = (callback, ms, ...args) => nativeSetTimeout(callback, scaled(ms), ...args)
  globalThis.Response = ChromiumResponse
  globalThis.fetch = async (url, init = {}) => {
    const href = String(url)
    if (href.endsWith('/api/v1/auth/session')) return json({ actor, expiresAt: new Date(Date.now() + 60_000).toISOString() })
    const route = routes.find(candidate => href.includes(candidate.match))
    assert.ok(route, `Unexpected network request ${href}`)
    return route.answer(init)
  }
})
afterEach(() => {
  globalThis.fetch = originalFetch
  globalThis.setTimeout = nativeSetTimeout
  globalThis.Response = NativeResponse
  delete globalThis.window
  delete globalThis.location
})

function json(body, status = 200) {
  return new ChromiumResponse(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } })
}

/** Headers now, then a body that never arrives and fails as Chromium reports it. */
function stalledBody(signal, failAfterMs) {
  return new ChromiumResponse(new ReadableStream({
    start(controller) {
      const fail = () => { try { controller.error(new TypeError('Failed to fetch')) } catch { /* already failed */ } }
      signal?.addEventListener('abort', fail, { once: true })
      if (failAfterMs !== undefined) nativeSetTimeout(fail, failAfterMs)
    },
  }), { status: 200, headers: { 'Content-Type': 'application/json' } })
}

// The deadline (scaled) has passed when the body fails, with either helper.
const afterDeadline = timeoutMs => init => stalledBody(init.signal, scaled(timeoutMs) + 100)
// The connection drops well before the deadline.
const beforeDeadline = () => init => stalledBody(init.signal, 20)

test('identity client: a body cut off at the deadline is the timeout, before it the network error', async () => {
  routes.push({ match: '/api/v1/ehr/me/records', answer: afterDeadline(config.NETWORK_TIMEOUT_MS) })
  await assert.rejects(identity.canonicalRequest('/api/v1/ehr/me/records'),
    error => error.message === config.NETWORK_TIMEOUT_MESSAGE)
  routes = [{ match: '/api/v1/ehr/me/records', answer: beforeDeadline() }]
  await assert.rejects(identity.canonicalRequest('/api/v1/ehr/me/records'),
    error => error instanceof TypeError && error.message === 'Failed to fetch')
})

test('identity client: a body read stopped by the caller stays cancelled', async () => {
  routes.push({ match: '/api/v1/ehr/me/records', answer: init => stalledBody(init.signal, 60) })
  const caller = new AbortController()
  nativeSetTimeout(() => caller.abort(), 20)
  await assert.rejects(identity.canonicalRequest('/api/v1/ehr/me/records', { signal: caller.signal }),
    error => error instanceof DOMException && error.name === 'AbortError')
})

test('identity client: a rotated CSRF token is kept when the body read then fails', async () => {
  for (const [token, failAfterMs] of [['rotated-at-deadline', scaled(config.NETWORK_TIMEOUT_MS) + 100], ['rotated-before-deadline', 20]]) {
    routes = [{ match: '/api/v1/ehr/me/records', answer: init => {
      const response = stalledBody(init.signal, failAfterMs)
      response.headers.set('X-CSRF-Token', token)
      return response
    } }]
    await assert.rejects(identity.canonicalRequest('/api/v1/ehr/me/records'))
    assert.equal(identity.getIdentityCsrfToken(), token)
  }
})

test('apps/web edgeRequest: a body cut off at the deadline is the retryable 408, before it the 503 network error', async () => {
  routes.push({ match: '/functions/patients-me', answer: afterDeadline(config.NETWORK_TIMEOUT_MS) })
  await assert.rejects(hidApi.fetchPatientProfileBundle(), error => error instanceof hidApi.HidApiError
    && error.status === 408 && error.code === 'REQUEST_TIMEOUT' && error.retryable === true
    && error.message === config.NETWORK_TIMEOUT_MESSAGE)
  routes = [{ match: '/functions/patients-me', answer: beforeDeadline() }]
  await assert.rejects(hidApi.fetchPatientProfileBundle(), error => error instanceof hidApi.HidApiError
    && error.status === 503 && error.code === 'NETWORK_ERROR')
})

test('admin calls: a body cut off at the deadline is the retryable 408, before it the network error', async () => {
  routes.push({ match: '/functions/admin-ai-processing', answer: afterDeadline(config.NETWORK_TIMEOUT_MS) })
  await assert.rejects(admin.fetchAdminAiProcessing(), error => error instanceof hidApi.HidApiError
    && error.status === 408 && error.code === 'REQUEST_TIMEOUT' && error.retryable === true)
  routes = [{ match: '/functions/admin-ai-processing', answer: beforeDeadline() }]
  await assert.rejects(admin.fetchAdminAiProcessing(), error => error instanceof hidApi.HidApiError
    && error.status === 503 && error.code === 'NETWORK_ERROR')

  routes = [{ match: '/functions/admin-dashboard-overview', answer: afterDeadline(config.NETWORK_TIMEOUT_MS) }]
  await assert.rejects(admin.fetchAdminDashboardOverview('7d', { force: true }), error => error instanceof hidApi.HidApiError
    && error.status === 408 && error.code === 'REQUEST_TIMEOUT' && error.retryable === true)
  routes = [{ match: '/functions/admin-dashboard-overview', answer: beforeDeadline() }]
  await assert.rejects(admin.fetchAdminDashboardOverview('7d', { force: true }), error => error instanceof hidApi.HidApiError
    && error.status === 503 && error.code === 'NETWORK_ERROR')
})

test('admin users export: a download cut off at its 120 s deadline is the export timeout, before it the export network error', async () => {
  const download = () => admin.downloadAdminUsersExport({ challengeId: 'challenge', code: '123456', format: 'csv' })
  routes.push({ match: '/functions/admin-user-export', answer: afterDeadline(120_000) })
  await assert.rejects(download(), error => error instanceof hidApi.HidApiError && error.status === 408
    && error.code === 'REQUEST_TIMEOUT' && error.retryable === true
    && error.message === 'The export request took too long. Please try again.')
  routes = [{ match: '/functions/admin-user-export', answer: beforeDeadline() }]
  await assert.rejects(download(), error => error instanceof hidApi.HidApiError && error.code === 'NETWORK_ERROR'
    && error.message === 'The export service could not be reached right now. Please try again.')
})

test('admin users export: a whole download still arrives as its blob and file name', async () => {
  routes.push({ match: '/functions/admin-user-export', answer: () => new ChromiumResponse('id,name\n', {
    status: 200, headers: { 'Content-Type': 'text/csv', 'Content-Disposition': 'attachment; filename="users.csv"' } }) })
  const result = await admin.downloadAdminUsersExport({ challengeId: 'challenge', code: '123456', format: 'csv' })
  assert.equal(await result.blob.text(), 'id,name\n')
  assert.equal(result.fileName, 'users.csv')
  assert.equal(result.mimeType, 'text/csv')
})

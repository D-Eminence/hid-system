import assert from 'node:assert/strict'
import { after, afterEach, before, test } from 'node:test'
import { fileURLToPath } from 'node:url'
import { createServer } from 'vite'

// Which failed outbox syncs are tried again (sync_failed_retryable) and which are final.
// A timeout, at the headers or while the body is read (Rahman's re-check of hid-system#350,
// 7246725881), is retried like the network failure it used to arrive as.

let server, rule, api
before(async () => {
  server = await createServer({ configFile: false, resolve: { alias: { '@hid/api-client':
    fileURLToPath(new URL('../../../packages/api-client/src/index.ts', import.meta.url)) } },
  server: { middlewareMode: true }, appType: 'custom', logLevel: 'error', optimizeDeps: { noDiscovery: true, include: [] } })
  rule = await server.ssrLoadModule('/src/lib/outreachSyncRetry.ts')
  api = await server.ssrLoadModule('@hid/api-client')
})
after(async () => { await server?.close() })

const originalFetch = globalThis.fetch
afterEach(() => { globalThis.fetch = originalFetch })

test('a timeout, a network failure and an abort are retried; a problem answer decides itself; anything else is final', () => {
  assert.equal(rule.retryable(new api.HidRequestTimeoutError('timed out')), true)
  assert.equal(rule.retryable(new TypeError('Failed to fetch')), true)
  assert.equal(rule.retryable(new DOMException('stopped', 'AbortError')), true)
  assert.equal(rule.retryable(new api.OutreachApiProblem(503, { code: 'UNAVAILABLE', retryable: true })), true)
  assert.equal(rule.retryable(new api.OutreachApiProblem(422, { code: 'VALIDATION_FAILED', retryable: false })), false)
  assert.equal(rule.retryable(new Error('something else')), false)
})

test('a registration whose body is cut off at the deadline is retried with the same idempotency key, then left retryable', async () => {
  const keys = []
  globalThis.fetch = async (_url, init = {}) => {
    keys.push(new Headers(init.headers).get('idempotency-key'))
    // Headers now; the body never arrives and fails as Chromium reports it, after the deadline.
    return new Response(new ReadableStream({ start(controller) {
      setTimeout(() => { try { controller.error(new TypeError('Failed to fetch')) } catch { /* already failed */ } }, 80)
    } }), { status: 201, headers: { 'content-type': 'application/json' } })
  }
  const client = new api.OutreachApiClient({ baseUrl: 'http://outreach.test', timeoutMs: 40 })
  const context = { correlationId: 'c', facilityId: 'f', purposeOfUse: 'direct-care' }
  const error = await client.createRegistrationCase({}, context, 'key-1').then(() => null, caught => caught)
  assert.ok(error instanceof api.HidRequestTimeoutError, `expected the timeout, got ${error}`)
  assert.equal(rule.retryable(error), true)
  assert.deepEqual(keys, ['key-1', 'key-1'])
})

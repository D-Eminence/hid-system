import assert from 'node:assert/strict'
import { after, afterEach, before, beforeEach, test } from 'node:test'
import { createServer } from 'vite'

// A body that stalls after its headers and is cut off at the deadline must end as the same
// REQUEST_TIMEOUT as a fetch that timed out (Rahman's re-check of hid-system#350, 7246725881).
// Chromium rejects that read with "TypeError: Failed to fetch" whatever the stream failed with,
// so the Response below does the same. The body fails when the request's signal aborts (the
// api-client helper that holds its deadline until the body is read) or at `failAfterMs` (a
// helper that clears its deadline at the headers, and a connection cut before the deadline).

const nativeSetTimeout = globalThis.setTimeout
const NativeResponse = globalThis.Response
class ChromiumResponse extends NativeResponse {}
for (const method of ['text', 'json', 'blob', 'arrayBuffer']) {
  ChromiumResponse.prototype[method] = async function read() {
    try { return await NativeResponse.prototype[method].call(this) } catch { throw new TypeError('Failed to fetch') }
  }
}

let server, client
before(async () => {
  server = await createServer({ configFile: false, server: { middlewareMode: true }, appType: 'custom' })
  client = await server.ssrLoadModule('/src/api/client.ts')
})
after(async () => { await server?.close() })

const originalFetch = globalThis.fetch
let failAfterMs
beforeEach(() => {
  // The EHR's 20 s runs as 200 ms.
  globalThis.setTimeout = (callback, ms, ...args) => nativeSetTimeout(callback, ms >= 1000 ? ms / 100 : ms, ...args)
  globalThis.Response = ChromiumResponse
  globalThis.fetch = async (_url, init = {}) => new ChromiumResponse(new ReadableStream({
    start(controller) {
      const fail = () => { try { controller.error(new TypeError('Failed to fetch')) } catch { /* already failed */ } }
      init.signal?.addEventListener('abort', fail, { once: true })
      nativeSetTimeout(fail, failAfterMs)
    },
  }), { status: 200, headers: { 'Content-Type': 'application/json' } })
})
afterEach(() => {
  globalThis.fetch = originalFetch
  globalThis.setTimeout = nativeSetTimeout
  globalThis.Response = NativeResponse
})

const login = signal => client.authApi.login('synthetic@test.invalid', 'synthetic-password', undefined, signal)

test('a login body cut off at the deadline is the EHR request timeout', async () => {
  failAfterMs = 300
  await assert.rejects(login(), error => error instanceof client.ApiProblemError && error.code === 'REQUEST_TIMEOUT')
})

test('a login body that fails before the deadline stays the network error', async () => {
  failAfterMs = 20
  await assert.rejects(login(), error => error instanceof TypeError && error.message === 'Failed to fetch')
})

test('a login body read stopped by the caller stays cancelled', async () => {
  failAfterMs = 60
  const caller = new AbortController()
  nativeSetTimeout(() => caller.abort(), 20)
  await assert.rejects(login(caller.signal), error => error instanceof DOMException && error.name === 'AbortError')
})

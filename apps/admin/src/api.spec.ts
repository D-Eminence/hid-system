import { HidRequestTimeoutError, requestJson } from '@hid/api-client';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { AdminApiError, api } from './api';

const nativeSetTimeout = globalThis.setTimeout;
const NativeResponse = globalThis.Response;
afterEach(() => {
  vi.restoreAllMocks();
  globalThis.setTimeout = nativeSetTimeout;
  globalThis.Response = NativeResponse;
});

describe('admin API transport', () => {
  it('uses same-origin credentials and no-store transport', async () => {
    const fetchMock = vi.spyOn(globalThis, 'fetch').mockResolvedValue(new Response('{"ok":true}',
      { status: 200, headers: { 'content-type': 'application/json' } }));
    await api('/admin/overview');
    expect(fetchMock).toHaveBeenCalledWith('/api/v1/admin/overview', expect.objectContaining({ credentials: 'include', cache: 'no-store' }));
  });
  it('preserves version and idempotency evidence for mutations', async () => {
    document.cookie = 'hid_access_csrf=csrf-value';
    const fetchMock = vi.spyOn(globalThis, 'fetch').mockResolvedValue(new Response('{}', { status: 200 }));
    await api('/admin/facilities/00000000-0000-4000-8000-000000000001/status',
      { method: 'POST', body: { status: 'suspended', reason: 'Governed reason' }, version: 3, idempotencyKey: 'facility-command:123456' });
    const headers = fetchMock.mock.calls[0]?.[1]?.headers as Headers;
    expect(headers.get('if-match')).toBe('"3"');
    expect(headers.get('idempotency-key')).toBe('facility-command:123456');
    expect(headers.get('x-csrf-token')).toBe('csrf-value');
  });
  it('surfaces safe Problem Details and correlation references', async () => {
    vi.spyOn(globalThis, 'fetch').mockResolvedValue(new Response(JSON.stringify({ code: 'PERMISSION_DENIED',
      detail: 'Administrative permission is missing', correlationId: 'admin-test-correlation' }), { status: 403 }));
    await expect(api('/admin/overview')).rejects.toEqual(expect.objectContaining<Partial<AdminApiError>>({
      status: 403, code: 'PERMISSION_DENIED', correlationId: 'admin-test-correlation',
    }));
  });
  it('emits session expiry without exposing the rejected response', async () => {
    const expired = vi.fn();
    window.addEventListener('hid:admin-session-expired', expired, { once: true });
    vi.spyOn(globalThis, 'fetch').mockResolvedValue(new Response(JSON.stringify({
      code: 'SESSION_EXPIRED', detail: 'Sign in is required.', correlationId: 'expiry-reference',
    }), { status: 401, headers: { 'content-type': 'application/problem+json' } }));
    await expect(api('/admin/overview')).rejects.toMatchObject({ status: 401, code: 'SESSION_EXPIRED' });
    expect(expired).toHaveBeenCalledTimes(1);
  });
});

// A body that stalls after its headers and is cut off at the deadline is the same timeout as a
// fetch that timed out (Rahman's re-check of hid-system#350, 7246725881). Chromium rejects that
// read with "TypeError: Failed to fetch" whatever the stream failed with; this Response does too.
// The body fails when the request's signal aborts (a helper holding its deadline until the body
// is read) or at failAfterMs (a helper that clears its deadline at the headers).
class ChromiumResponse extends NativeResponse {}
for (const method of ['text', 'json', 'blob', 'arrayBuffer'] as const) {
  Object.defineProperty(ChromiumResponse.prototype, method, {
    async value(this: Response) {
      try { return await (NativeResponse.prototype[method] as () => Promise<unknown>).call(this); }
      catch { throw new TypeError('Failed to fetch'); }
    },
  });
}

function stalledBody(signal: AbortSignal | null | undefined, failAfterMs: number): Response {
  return new ChromiumResponse(new ReadableStream<Uint8Array>({
    start(controller) {
      const fail = () => { try { controller.error(new TypeError('Failed to fetch')); } catch { /* already failed */ } };
      signal?.addEventListener('abort', fail, { once: true });
      nativeSetTimeout(fail, failAfterMs);
    },
  }), { status: 200, headers: { 'content-type': 'application/json' } });
}

function stallBodies(failAfterMs: number) {
  // Timeouts of a second or more run 100 times faster: the admin's 10 s is 100 ms.
  globalThis.setTimeout = ((callback: () => void, ms?: number) =>
    nativeSetTimeout(callback, (ms ?? 0) >= 1000 ? (ms ?? 0) / 100 : ms)) as typeof setTimeout;
  globalThis.Response = ChromiumResponse as typeof Response;
  return vi.spyOn(globalThis, 'fetch').mockImplementation(async (_input, init) => stalledBody(init?.signal, failAfterMs));
}

describe('admin API body read under the request deadline', () => {
  it('maps a body cut off at the deadline to the same timeout as a fetch that timed out', async () => {
    stallBodies(200);
    await expect(api('/admin/overview')).rejects.toBeInstanceOf(HidRequestTimeoutError);
  });
  it('keeps a body that fails before the deadline the network error it was', async () => {
    stallBodies(20);
    await expect(api('/admin/overview')).rejects.toEqual(new TypeError('Failed to fetch'));
  });
  it('keeps a body read stopped by the caller cancelled, with the caller\'s reason', async () => {
    stallBodies(60);
    const caller = new AbortController();
    nativeSetTimeout(() => caller.abort(), 20);
    const failure = await requestJson({ baseUrl: '', path: '/api/v1/admin/overview', timeoutMs: 10_000, signal: caller.signal })
      .catch((error: unknown) => error);
    expect(failure).toBe(caller.signal.reason);
    expect((failure as DOMException).name).toBe('AbortError');
  });
});

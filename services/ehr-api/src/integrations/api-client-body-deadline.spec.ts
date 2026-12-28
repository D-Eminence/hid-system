import { createServer, type Server, type ServerResponse } from 'node:http';
import type { AddressInfo } from 'node:net';
import { fetchWithTimeout, HidRequestTimeoutError, requestJson } from '@hid/api-client';

/*
 * @hid/api-client's fetchWithTimeout and requestJson (Rahman's review of
 * #350, 7231133313, item 1; the clinical owner's call on #258, 7241746749):
 * the deadline and the caller's abort hold until the body has been read, not
 * only until the headers arrive. A local server on 127.0.0.1 sends its
 * headers and then a body that never ends, or one that ends in time.
 * Fictional data only.
 */
type Handler = (response: ServerResponse) => void;

describe('@hid/api-client: the deadline covers the body', () => {
  let server: Server;
  let baseUrl: string;
  const handlers = new Map<string, Handler>();

  beforeAll(async () => {
    server = createServer((request, response) => {
      const handler = handlers.get(request.url ?? '');
      if (handler) handler(response);
      else response.writeHead(404).end();
    });
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    baseUrl = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
    // Headers and the first bytes of a JSON body, then nothing more (a Lab, or anything in between, that stalls).
    handlers.set('/stalls', (response) => {
      response.writeHead(200, { 'content-type': 'application/json' });
      response.write('{"id":');
    });
    // Headers, then the rest of the body 100 ms later.
    handlers.set('/ends-in-time', (response) => {
      response.writeHead(201, 'Made', { 'content-type': 'application/json', 'x-trace': 'fictional-trace' });
      response.write('{"id":"work-item",');
      setTimeout(() => response.end('"status":"accepted"}'), 100);
    });
    // Headers and the whole body at once.
    handlers.set('/at-once', (response) => {
      response.writeHead(201, { 'content-type': 'application/json' });
      response.end('{"id":"work-item","status":"accepted"}');
    });
    handlers.set('/no-content', (response) => response.writeHead(204).end());
  });

  afterEach(() => jest.restoreAllMocks());
  afterAll(async () => {
    server.closeAllConnections();
    await new Promise<void>((resolve) => server.close(() => resolve()));
  });

  it('a body that never ends: requestJson fails with HidRequestTimeoutError at its timeout', async () => {
    const started = Date.now();
    const refusal = await requestJson({ baseUrl, path: '/stalls', timeoutMs: 300, credentials: 'omit' })
      .catch((error: unknown) => error);
    const took = Date.now() - started;
    expect(refusal).toBeInstanceOf(HidRequestTimeoutError);
    expect(took).toBeGreaterThanOrEqual(250);
    expect(took).toBeLessThan(3_000);
  });

  it('a body that never ends, read by the caller: fetchWithTimeout answers with the headers, the read fails at the timeout',
    async () => {
      const started = Date.now();
      const response = await fetchWithTimeout(`${baseUrl}/stalls`, {}, 300);
      expect(response.status).toBe(200);
      await expect(response.text()).rejects.toBeInstanceOf(HidRequestTimeoutError);
      expect(Date.now() - started).toBeLessThan(3_000);
    });

  it('a body that ends in time: the payload, and the timer and the caller\'s listener released only once it is read',
    async () => {
      const clear = jest.spyOn(globalThis, 'clearTimeout');
      const caller = new AbortController();
      const removed = jest.spyOn(caller.signal, 'removeEventListener');
      const response = await fetchWithTimeout(`${baseUrl}/ends-in-time`, { signal: caller.signal }, 5_000);
      // The headers are in; the body is not read yet, so nothing is released.
      expect(clear).not.toHaveBeenCalled();
      expect(removed).not.toHaveBeenCalled();
      expect([response.status, response.statusText, response.headers.get('x-trace'), response.url, response.redirected])
        .toEqual([201, 'Made', 'fictional-trace', `${baseUrl}/ends-in-time`, false]);
      expect(await response.json()).toEqual({ id: 'work-item', status: 'accepted' });
      expect(clear).toHaveBeenCalledTimes(1);
      expect(removed).toHaveBeenCalledWith('abort', expect.any(Function));
      // A caller's abort after the read changes nothing.
      caller.abort();
      const { response: again, payload } = await requestJson({ baseUrl, path: '/ends-in-time', timeoutMs: 5_000,
        credentials: 'omit' });
      expect([again.status, payload]).toEqual([201, { id: 'work-item', status: 'accepted' }]);
    });

  it('the caller\'s abort still reaches a body that stalls after the headers, with the caller\'s reason', async () => {
    const caller = new AbortController();
    const response = await fetchWithTimeout(`${baseUrl}/stalls`, { signal: caller.signal }, 5_000);
    const reason = new Error('fictional caller deadline');
    setTimeout(() => caller.abort(reason), 50);
    const started = Date.now();
    await expect(response.text()).rejects.toBe(reason);
    expect(Date.now() - started).toBeLessThan(3_000);
  });

  it('a body never read: at the timeout the caller\'s listener goes too, and a late read fails with '
    + 'HidRequestTimeoutError, never with an empty body', async () => {
    // A caller's long-lived signal (a page's, shared by many requests) keeps no listener for an answer it dropped.
    // undici cancels (rather than errors) a body it has finished receiving when the request is aborted, so a read
    // begun after the timeout finds it ended with its bytes dropped; that must not read as an empty answer.
    for (const path of ['/ends-in-time', '/at-once']) {
      const caller = new AbortController();
      const removed = jest.spyOn(caller.signal, 'removeEventListener');
      const response = await fetchWithTimeout(`${baseUrl}${path}`, { signal: caller.signal }, 300);
      expect(response.status).toBe(201);
      expect(removed).not.toHaveBeenCalled();
      await new Promise((resolve) => setTimeout(resolve, 600));
      expect(removed).toHaveBeenCalledWith('abort', expect.any(Function));
      await expect(response.text()).rejects.toBeInstanceOf(HidRequestTimeoutError);
      // The caller's abort after that changes nothing.
      caller.abort();
    }
  });

  it('a body the caller aborted before reading it: a late read fails with the caller\'s reason, never with an '
    + 'empty body', async () => {
    // On Node 22.23.x with undici 6.29.1 the platform itself fails this read with the caller's reason, so this case
    // passes with bceea0e8's helper too (Rahman's re-check, 7246725881, nit); the stand-in cases below tell them apart.
    const caller = new AbortController();
    const response = await fetchWithTimeout(`${baseUrl}/ends-in-time`, { signal: caller.signal }, 5_000);
    // The whole body arrives; then the caller gives up on it before reading it.
    await new Promise((resolve) => setTimeout(resolve, 300));
    const reason = new Error('fictional page left');
    caller.abort(reason);
    await expect(response.text()).rejects.toBe(reason);
  });

  /*
   * A body that ends, its unread bytes dropped, when its request is aborted, rather than failing: what undici did
   * with a body it had finished receiving where 190512f3 was measured. Node 22.23.x with undici 6.29.1 fails the read
   * instead, so the local server cannot show it there (Rahman's re-check of #350, 7246725881, nit). This stand-in
   * fetch does it on any version: the body has arrived whole, is handed out only as it is read, and ends at once
   * when the signal fetch was given aborts. An end met after the abort must fail the read, so these cases fail with
   * bceea0e8's helper (the late read resolves "") and pass with this one.
   */
  function fetchWhoseBodyEndsOnAbort(): void {
    jest.spyOn(globalThis, 'fetch').mockImplementation(async (_input, init) => {
      const signal = init?.signal as AbortSignal;
      let ended = false;
      const body = new ReadableStream<Uint8Array>({
        start(stream) {
          signal.addEventListener('abort', () => {
            if (ended) return;
            ended = true;
            stream.close();
          }, { once: true });
        },
        pull(stream) {
          if (ended) return;
          ended = true;
          stream.enqueue(new TextEncoder().encode('{"id":"work-item","status":"accepted"}'));
          stream.close();
        },
      }, { highWaterMark: 0 });
      return new Response(body, { status: 201, headers: { 'content-type': 'application/json' } });
    });
  }

  it('a body that ends when its request is aborted (stand-in): read in time, it is the whole body', async () => {
    fetchWhoseBodyEndsOnAbort();
    const response = await fetchWithTimeout(`${baseUrl}/stand-in`, {}, 5_000);
    expect(await response.json()).toEqual({ id: 'work-item', status: 'accepted' });
  });

  it('a body that ends when its request is aborted (stand-in): after the caller\'s abort a late read fails with '
    + 'the caller\'s reason, never with an empty body', async () => {
    fetchWhoseBodyEndsOnAbort();
    const caller = new AbortController();
    const response = await fetchWithTimeout(`${baseUrl}/stand-in`, { signal: caller.signal }, 5_000);
    const reason = new Error('fictional page left');
    caller.abort(reason);
    await expect(response.text()).rejects.toBe(reason);
  });

  it('a body that ends when its request is aborted (stand-in): after the timeout a late read fails with '
    + 'HidRequestTimeoutError, never with an empty body', async () => {
    fetchWhoseBodyEndsOnAbort();
    const caller = new AbortController();
    const removed = jest.spyOn(caller.signal, 'removeEventListener');
    const response = await fetchWithTimeout(`${baseUrl}/stand-in`, { signal: caller.signal }, 200);
    await new Promise((resolve) => setTimeout(resolve, 400));
    // The timeout let go of the caller's signal, and the read that comes later is a failure.
    expect(removed).toHaveBeenCalledWith('abort', expect.any(Function));
    await expect(response.text()).rejects.toBeInstanceOf(HidRequestTimeoutError);
  });

  it('a response whose body was already read is answered as it is: the read fails as it always did, at once',
    async () => {
      // A test's fetch that answers one Response to two calls (a retry): the second read is the platform's own error.
      const used = new Response('{"code":"FICTIONAL_BUSY"}', { status: 503 });
      await used.text();
      const clear = jest.spyOn(globalThis, 'clearTimeout');
      jest.spyOn(globalThis, 'fetch').mockResolvedValue(used);
      const response = await fetchWithTimeout(`${baseUrl}/ends-in-time`, {}, 5_000);
      expect(response).toBe(used);
      expect(clear).toHaveBeenCalledTimes(1);
      // undici's TypeError, from Node's own realm rather than jest's, so by its name.
      await expect(response.text()).rejects.toMatchObject({ name: 'TypeError' });
    });

  it('an answer without a body releases the timer at once', async () => {
    const clear = jest.spyOn(globalThis, 'clearTimeout');
    const response = await fetchWithTimeout(`${baseUrl}/no-content`, {}, 5_000);
    // Nothing is left to read, so fetchWithTimeout lets go of its timer before it returns.
    expect(response.status).toBe(204);
    expect(clear).toHaveBeenCalledTimes(1);
    clear.mockClear();
    // requestJson also starts its own deadline (startRequestDeadline, release K's #374) around fetchWithTimeout:
    // both timers are released by the time it returns, one clear each.
    const { response: viaRequestJson, payload } = await requestJson({ baseUrl, path: '/no-content', timeoutMs: 5_000,
      credentials: 'omit' });
    expect([viaRequestJson.status, payload]).toEqual([204, undefined]);
    expect(clear).toHaveBeenCalledTimes(2);
  });
});

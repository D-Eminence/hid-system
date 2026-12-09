import assert from 'node:assert/strict';
import { once } from 'node:events';
import { afterEach, test } from 'node:test';
import { SUPPORT_CHAT_ROUTE, supportFailureReporter } from '../src/failure-reporting.mjs';
import { healthIdCheck } from '../src/health-id-check.mjs';
import { supportServer } from '../src/server.mjs';

/*
 * #396's contract for support-api: a provider failure (Lex, the Health ID
 * check, a timeout, an invalid answer) is one coded line
 * {"event":"hid.server_problem","status":503,"code":"SUPPORT_BOT_UNAVAILABLE"}
 * and never a Sentry event; only a code defect (TypeError, ReferenceError,
 * RangeError, SyntaxError) is also sent to crash reporting. The line never
 * carries the user's text. All data is fictional.
 */

const USER_TEXT = 'My name is Adaeze Okonkwo, phone 08031234567, Health ID HID-AB2CD3';

function fakeTelemetry() {
  const captured = [];
  const lines = [];
  return {
    captured,
    lines,
    options: {
      capture: (error, route) => captured.push({ error, route }),
      serverProblemLine: (status, code) => lines.push({ status, code }),
    },
  };
}

const servers = [];
afterEach(async () => {
  for (const server of servers.splice(0)) await new Promise((resolve) => server.close(resolve));
});

async function chat(recognize, options) {
  const server = supportServer(recognize, options);
  servers.push(server);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  return fetch(`http://127.0.0.1:${server.address().port}/api/v1/support/chat`, {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ text: USER_TEXT }),
  });
}

const PROVIDER_FAILURES = [
  ['Lex fails', { recognize: async () => { throw Object.assign(new Error('ThrottlingException'), { name: 'ThrottlingException' }); } }],
  ['Lex times out', { recognize: () => new Promise(() => {}), timeoutMs: 20 }],
  ['Lex answers something invalid', { recognize: async () => [{ text: USER_TEXT }] }],
  ['the Health ID check fails', {
    recognize: async () => ['ok'], checkHealthIds: async () => { throw new Error('Support Health ID check failed'); } }],
  ['the Health ID check is not configured', { recognize: async () => ['ok'], checkHealthIds: undefined }],
];

for (const [name, { recognize, ...options }] of PROVIDER_FAILURES) {
  test(`${name}: one coded hid.server_problem line, nothing sent to Sentry`, async () => {
    const telemetry = fakeTelemetry();
    const response = await chat(recognize, {
      checkHealthIds: async (text) => text, ...options, onError: supportFailureReporter(telemetry.options) });
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { code: 'SUPPORT_BOT_UNAVAILABLE' });
    assert.deepEqual(telemetry.lines, [{ status: 503, code: 'SUPPORT_BOT_UNAVAILABLE' }]);
    assert.deepEqual(telemetry.captured, []);
  });
}

test('a code defect is also sent to crash reporting, with the route template only', async () => {
  const telemetry = fakeTelemetry();
  const defect = new TypeError('Cannot read properties of undefined');
  const response = await chat(async () => { throw defect; }, {
    checkHealthIds: async (text) => text, onError: supportFailureReporter(telemetry.options) });
  assert.equal(response.status, 503);
  assert.deepEqual(telemetry.lines, [{ status: 503, code: 'SUPPORT_BOT_UNAVAILABLE' }]);
  assert.deepEqual(telemetry.captured, [{ error: defect, route: SUPPORT_CHAT_ROUTE }]);
  assert.equal(SUPPORT_CHAT_ROUTE, '/api/v1/support/chat');
});

test('the real line carries only the status and the code, never the user\'s text', async () => {
  const written = [];
  const write = process.stderr.write;
  process.stderr.write = (chunk, ...rest) => {
    if (String(chunk).includes('hid.')) { written.push(String(chunk)); return true; }
    return write.call(process.stderr, chunk, ...rest);
  };
  try {
    const response = await chat(async () => { throw new Error(`Lex refused: ${USER_TEXT}`); }, {
      checkHealthIds: async (text) => text, onError: supportFailureReporter() });
    assert.equal(response.status, 503);
  } finally {
    process.stderr.write = write;
  }
  assert.deepEqual(written, ['{"event":"hid.server_problem","status":503,"code":"SUPPORT_BOT_UNAVAILABLE"}\n']);
  for (const secret of ['Adaeze', 'Okonkwo', '08031234567', 'HID-AB2CD3']) assert.equal(written.join('').includes(secret), false);
});

test('a reporter failure never changes the answer', async () => {
  const response = await chat(async () => { throw new Error('Lex unavailable'); }, {
    checkHealthIds: async (text) => text,
    onError: supportFailureReporter({ serverProblemLine: () => { throw new Error('stderr closed'); } }) });
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), { code: 'SUPPORT_BOT_UNAVAILABLE' });
});

test('identity-api unreachable is a provider failure, not a code defect', async () => {
  const check = healthIdCheck({
    identityApiUrl: 'https://identity.internal.example', mode: 'local-secret',
    localToken: 'support-local-development-secret-0123456789',
    fetch: async () => { throw new TypeError('fetch failed'); },
  });
  const error = await check('My Health ID is HID-AB2CD3').then(() => null, (failure) => failure);
  assert.ok(error instanceof Error);
  assert.equal(error instanceof TypeError, false);
  assert.equal(error.message, 'Support Health ID check failed');
});

test('an identity-api answer cut off mid-body is a provider failure, not a code defect', async () => {
  const check = healthIdCheck({
    identityApiUrl: 'https://identity.internal.example', mode: 'local-secret',
    localToken: 'support-local-development-secret-0123456789',
    fetch: async () => new Response(new ReadableStream({
      pull(controller) { controller.error(new TypeError('terminated')); },
    }), { status: 200, headers: { 'content-type': 'application/json' } }),
  });
  const error = await check('My Health ID is HID-AB2CD3').then(() => null, (failure) => failure);
  assert.ok(error instanceof Error);
  assert.equal(error instanceof TypeError, false);
});

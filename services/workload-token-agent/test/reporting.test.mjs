import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { startReporting } from '../src/agent.mjs';

test('reporting stays off, loading nothing, without SENTRY_DSN', async () => {
  let loaded = false;
  const reporting = await startReporting({}, async () => { loaded = true; });
  assert.equal(loaded, false);
  assert.doesNotThrow(() => reporting.report('WORKLOAD_TOKEN_RENEWAL_FAILED'));
  assert.equal(await reporting.flush(), true);
});

test('with SENTRY_DSN it starts the shared reporter as workload-token-agent and sends fixed codes only', async () => {
  const calls = [];
  const telemetry = {
    initErrorReporting: (options) => { calls.push(['init', options]); return true; },
    reportAbnormality: (...args) => { calls.push(['report', ...args]); },
    flushErrorReporting: async (timeoutMs) => { calls.push(['flush', timeoutMs]); return true; },
  };
  let url;
  const reporting = await startReporting({ SENTRY_DSN: 'https://public@example.invalid/1' },
    async (href) => { url = href; return { default: telemetry }; });
  assert.match(url, /\/packages\/server-telemetry\/dist\/index\.js$/);
  reporting.report('WORKLOAD_TOKEN_RENEWAL_FAILED');
  await reporting.flush(500);
  assert.deepEqual(calls, [['init', { service: 'workload-token-agent' }], ['report', 'WORKLOAD_TOKEN_RENEWAL_FAILED'],
    ['flush', 500]]);
});

test('a reporter that cannot load or start never stops the agent', async () => {
  const environment = { SENTRY_DSN: 'https://public@example.invalid/1' };
  for (const load of [async () => { throw new Error('missing'); }, async () => ({ initErrorReporting: () => false })]) {
    const reporting = await startReporting(environment, load);
    assert.doesNotThrow(() => reporting.report('WORKLOAD_TOKEN_RENEWAL_FAILED'));
    assert.equal(await reporting.flush(), true);
  }
  const throwing = await startReporting(environment, async () => ({
    initErrorReporting: () => true,
    reportAbnormality: () => { throw new Error('x'); },
    flushErrorReporting: async () => { throw new Error('x'); },
  }));
  assert.doesNotThrow(() => throwing.report('WORKLOAD_TOKEN_RENEWAL_FAILED'));
  assert.equal(await throwing.flush(), false);
});

test('the agent reports its start and renewal failures by fixed codes, never the error', async () => {
  const main = await readFile(new URL('../src/main.mjs', import.meta.url), 'utf8');
  for (const code of ['WORKLOAD_TOKEN_AGENT_CONFIGURATION_INVALID', 'WORKLOAD_TOKEN_AGENT_START_FAILED',
    'WORKLOAD_TOKEN_RENEWAL_FAILED']) assert.ok(main.includes(`'${code}'`), code);
  assert.doesNotMatch(main, /report\([^')]*error/);
  // The health check still loads nothing else.
  assert.ok(main.indexOf("await import('./health.mjs')") < main.indexOf('startReporting(process.env)'));
});

test('the shared reporter resolves at the Identity image path', async () => {
  const dockerfile = await readFile(new URL('../../identity-api/Dockerfile', import.meta.url), 'utf8');
  assert.match(dockerfile, /COPY --chown=65532:65532 --from=production-dependencies \/app\/packages\/server-telemetry \/app\/packages\/server-telemetry/);
  assert.match(dockerfile, /COPY --chown=65532:65532 services\/workload-token-agent\/src \/app\/services\/workload-token-agent\/src/);
});

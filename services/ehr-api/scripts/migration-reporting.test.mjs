import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { MigrationFileError } from './dry-run-attempts.mjs';
import { migrationFailureCode, startMigrationReporting } from './migration-reporting.mjs';

const scripts = path.dirname(fileURLToPath(import.meta.url));

function fakeTelemetry(started = true) {
  const calls = [];
  return {
    calls,
    telemetry: {
      initErrorReporting: (options) => { calls.push(['init', options]); return started; },
      reportAbnormality: (code, tags) => { calls.push(['report', code, tags]); },
      sqlStateOf: (error) => error?.cause?.code ?? error?.code,
      flushErrorReporting: async (timeoutMs) => { calls.push(['flush', timeoutMs]); return true; },
    },
  };
}

test('without SENTRY_DSN nothing is loaded and a failure reports nothing', async () => {
  let loaded = false;
  const reporting = await startMigrationReporting({}, async () => { loaded = true; });
  assert.equal(loaded, false);
  assert.doesNotThrow(() => reporting.failed({}, new Error('x')));
  assert.equal(await reporting.flush(), true);
});

test('a failed run is reported as database-migration with a fixed code and the SQLSTATE only', async () => {
  const { calls, telemetry } = fakeTelemetry();
  const reporting = await startMigrationReporting({ SENTRY_DSN: 'https://public@example.invalid/1' }, async () => telemetry);
  const cause = Object.assign(new Error('Key (nin)=(12345678901) is duplicated.'), { code: '23505', severity: 'ERROR' });
  reporting.failed({ dryRun: true }, new MigrationFileError('0170_adt.sql', cause));
  await reporting.flush(500);
  assert.deepEqual(calls, [['init', { service: 'database-migration' }],
    ['report', 'MIGRATION_DRY_RUN_FAILED', { sqlstate: '23505' }], ['flush', 500]]);
  assert.doesNotMatch(JSON.stringify(calls), /12345678901|0170/);
});

test('each mode has its own code', () => {
  assert.equal(migrationFailureCode({}), 'MIGRATION_FAILED');
  assert.equal(migrationFailureCode({ dryRun: true }), 'MIGRATION_DRY_RUN_FAILED');
  assert.equal(migrationFailureCode({ planOnly: true }), 'MIGRATION_PLAN_FAILED');
});

test('a reporter that cannot load or start never changes the runner\'s outcome', async () => {
  const environment = { SENTRY_DSN: 'https://public@example.invalid/1' };
  for (const load of [async () => { throw new Error('missing'); }, async () => fakeTelemetry(false).telemetry]) {
    const reporting = await startMigrationReporting(environment, load);
    assert.doesNotThrow(() => reporting.failed({}, new Error('x')));
    assert.equal(await reporting.flush(), true);
  }
});

test('the runner reports its failure after printing it, and the migration image carries the reporter', async () => {
  const runner = await readFile(path.join(scripts, 'apply-migrations.mjs'), 'utf8');
  assert.match(runner, /const reporting = await startMigrationReporting\(process\.env\);/);
  assert.match(runner, /reporting\.failed\(\{ dryRun, planOnly \}, error\);\n\s+await reporting\.flush\(2_000\);/);
  const dockerfile = await readFile(path.join(scripts, '../Dockerfile'), 'utf8');
  const migration = dockerfile.slice(dockerfile.indexOf(' AS migration'), dockerfile.indexOf(' AS runtime'));
  assert.ok(migration.includes(
    'COPY --chown=65532:65532 --from=production-dependencies /app/packages/server-telemetry /app/packages/server-telemetry'));
});

const built = existsSync(path.join(scripts, '../../../packages/server-telemetry/dist/index.js'));
test('with SENTRY_DSN the real reporter loads from the service\'s dependencies', { skip: !built && 'build packages/server-telemetry first' }, async () => {
  const saved = process.env.SENTRY_DSN;
  process.env.SENTRY_DSN = 'https://public@example.invalid/1';
  try {
    const reporting = await startMigrationReporting(process.env);
    assert.notEqual(reporting.failed.toString(), '() => undefined');
  } finally {
    if (saved === undefined) delete process.env.SENTRY_DSN;
    else process.env.SENTRY_DSN = saved;
  }
});

// Error reporting for the migration runner (B5): the shared, privacy-scrubbed reporter (@hid/server-telemetry), loaded
// only when SENTRY_DSN is set, so local runs and tests load nothing. A failed run is reported as a fixed code with the
// SQLSTATE of the database error at most: never its message, the SQL, a file's text or anything it names. Reporting
// never changes the runner's own outcome.

const NO_REPORTING = Object.freeze({ failed: () => undefined, flush: async () => true });

/** The fixed code a failed run is reported under. */
export function migrationFailureCode({ dryRun = false, planOnly = false } = {}) {
  if (planOnly) return 'MIGRATION_PLAN_FAILED';
  return dryRun ? 'MIGRATION_DRY_RUN_FAILED' : 'MIGRATION_FAILED';
}

export async function startMigrationReporting(environment = process.env, load = () => import('@hid/server-telemetry')) {
  if (!(environment.SENTRY_DSN ?? '').trim()) return NO_REPORTING;
  try {
    const loaded = await load();
    const telemetry = typeof loaded.initErrorReporting === 'function' ? loaded : loaded.default;
    if (!telemetry?.initErrorReporting({ service: 'database-migration' })) return NO_REPORTING;
    return {
      failed(mode, error) {
        try {
          telemetry.reportAbnormality(migrationFailureCode(mode), { sqlstate: telemetry.sqlStateOf(error) });
        } catch {
          // Never affects the runner.
        }
      },
      async flush(timeoutMs = 2_000) {
        try {
          return await telemetry.flushErrorReporting(timeoutMs);
        } catch {
          return false;
        }
      },
    };
  } catch {
    return NO_REPORTING;
  }
}

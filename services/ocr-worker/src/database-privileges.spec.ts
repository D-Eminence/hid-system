import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

/**
 * The worker's database login inherits hid_ocr_worker, which has no table
 * privileges and may execute only the OCR worker commands granted in the role
 * bootstrap. A direct table read compiles and passes mocked unit tests but is
 * refused at run time with 42501. The worker swallows that for queue metrics
 * (ocr.queue.metrics_unavailable), which is how the queue-age alarm went
 * without data. This reads the migrations, the role bootstrap and the worker
 * source; runtime-roles.integration.sql checks the same grants on a database.
 */
const worker = join(__dirname, '..');
const database = join(worker, '..', 'ehr-api', 'database');
const ROLE = 'hid_ocr_worker';
const SCHEMAS = 'ocr|ehr|identity|auth|platform|audit|integration|lab|pharmacy|outreach|notification';

const topLevel = (sql: string) => sql.replace(/--[^\n]*/g, '').replace(/\$([a-z_]*)\$[\s\S]*?\$\1\$/gi, "''");
const functionNames = (list: string) => [...list.matchAll(/\b([a-z_]+)\.([a-z_][a-z0-9_]*)\s*\(/gi)]
  .map(([, schema, name]) => `${schema}.${name}`.toLowerCase());
const names = (list: string) => list.split(',').map((item) => item.trim().toLowerCase());

/** Functions hid_ocr_worker (or PUBLIC) may execute after every migration and then the role bootstrap. */
function executableFunctions() {
  const scripts = [
    ...readdirSync(join(database, 'migrations')).filter((name) => name.endsWith('.sql')).sort()
      .map((name) => join(database, 'migrations', name)),
    join(database, 'runtime-grants.sql'),
  ];
  const defined = new Set<string>();
  const worker = new Set<string>();
  const publicExecute = new Set<string>();
  for (const script of scripts) {
    const raw = readFileSync(script, 'utf8').replace(/--[^\n]*/g, '');
    for (const [, schema, name] of raw.matchAll(/create\s+(?:or\s+replace\s+)?function\s+([a-z_]+)\.([a-z_][a-z0-9_]*)\s*\(/gi)) {
      defined.add(`${schema}.${name}`.toLowerCase());
    }
    for (const statement of topLevel(raw).split(';')) {
      const reset = /^\s*revoke\s+all\s+privileges\s+on\s+all\s+functions\s+in\s+schema\s+([\s\S]+?)\s+from\s+([\s\S]+)$/i.exec(statement);
      if (reset) {
        const schemas = names(reset[1]!);
        const roles = names(reset[2]!);
        for (const target of [...(roles.includes(ROLE) ? [worker] : []), ...(roles.includes('public') ? [publicExecute] : [])]) {
          for (const name of [...target]) if (schemas.includes(name.split('.')[0]!)) target.delete(name);
        }
        continue;
      }
      const change = /^\s*(grant|revoke)\s+(?:execute|all)(?:\s+privileges)?\s+on\s+function\s+([\s\S]+?)\s+(?:to|from)\s+([\s\S]+)$/i
        .exec(statement);
      if (!change) continue;
      const granting = change[1]!.toLowerCase() === 'grant';
      const roles = names(change[3]!);
      for (const name of functionNames(change[2]!)) {
        if (roles.includes(ROLE)) { if (granting) worker.add(name); else worker.delete(name); }
        if (roles.includes('public')) { if (granting) publicExecute.add(name); else publicExecute.delete(name); }
      }
    }
  }
  return { defined, executable: new Set([...worker, ...publicExecute]) };
}

function workerSource() {
  return (readdirSync(join(worker, 'src'), { recursive: true }) as string[])
    .filter((name) => name.endsWith('.ts') && !name.endsWith('.spec.ts'))
    .map((name) => ({ name, text: readFileSync(join(worker, 'src', name), 'utf8') }));
}

/**
 * The page-allowance commands come from migration 0107, built in parallel to
 * the agreed contract. Until that migration is in this tree they may be called
 * without a definition here; as soon as 0107_ocr_page_allowance.sql exists, they are held
 * to the same defined-and-granted rule as every other worker command.
 */
const ALLOWANCE_COMMANDS = ['ocr.claim_worker_job_fair', 'ocr.pause_worker_job_for_allowance',
  'ocr.record_worker_ai_usage', 'ocr.record_worker_pages', 'ocr.worker_page_allowance'];
const allowanceMigrationPresent = readdirSync(join(database, 'migrations')).some((name) => /^0107_ocr_page_allowance\.sql$/.test(name));

describe('OCR worker database privileges', () => {
  const { defined, executable } = executableFunctions();
  const source = workerSource();

  it('reads tables only through granted commands, never directly', () => {
    const direct = source.flatMap(({ name, text }) => [...text.matchAll(
      new RegExp(`\\b(?:from|join|into|update)\\s+((?:${SCHEMAS})\\.[a-z_][a-z0-9_]*)(?![a-z0-9_])(?!\\s*\\()`, 'gi'))]
      .map(([, relation]) => `${relation} (${name})`));
    expect(direct).toEqual([]);
  });

  it('calls only database functions that hid_ocr_worker can execute', () => {
    const called = new Set(source.flatMap(({ text }) => [...text.matchAll(
      new RegExp(`\\b(${SCHEMAS})\\.([a-z_][a-z0-9_]*)\\s*\\(`, 'g'))]
      .map(([, schema, name]) => `${schema}.${name}`)));
    // Claims go only through the fair claim (0107); the unfair ocr.claim_worker_job stays granted but unused.
    expect([...called].sort()).toEqual(['ocr.claim_worker_job_fair', 'ocr.claim_worker_source_deletion',
      'ocr.complete_worker_job', 'ocr.fail_worker_job', 'ocr.list_worker_source_deletions',
      'ocr.pause_worker_job_for_allowance', 'ocr.purge_deleted_reading_corrections',
      'ocr.purge_unchecked_learning', 'ocr.purge_worker_source_document', 'ocr.record_worker_ai_usage', 'ocr.record_worker_pages',
      'ocr.renew_worker_claim', 'ocr.worker_page_allowance', 'ocr.worker_queue_metrics',
      'ocr.worker_source_deletion_backlog']);
    const held = [...called].filter((name) => allowanceMigrationPresent || !ALLOWANCE_COMMANDS.includes(name));
    expect(held.filter((name) => !defined.has(name))).toEqual([]);
    expect(held.filter((name) => !executable.has(name))).toEqual([]);
  });

  it('may execute the source-deletion commands (0112) but not their shared reckoning', () => {
    for (const name of ['ocr.list_worker_source_deletions', 'ocr.worker_source_deletion_backlog',
      'ocr.claim_worker_source_deletion', 'ocr.purge_worker_source_document']) {
      expect(defined.has(name)).toBe(true);
      expect(executable.has(name)).toBe(true);
    }
    expect(defined.has('ocr.source_deletion_due')).toBe(true);
    expect(executable.has('ocr.source_deletion_due')).toBe(false);
  });

  it('may execute the saved reading corrections backstop (0174) but not record corrections', () => {
    expect(defined.has('ocr.purge_deleted_reading_corrections')).toBe(true);
    expect(executable.has('ocr.purge_deleted_reading_corrections')).toBe(true);
    expect(defined.has('ocr.record_reading_corrections')).toBe(true);
    expect(executable.has('ocr.record_reading_corrections')).toBe(false);
  });

  it('may execute the deletion of unchecked documents\' learning (0174) but not check a review itself', () => {
    expect(defined.has('ocr.purge_unchecked_learning')).toBe(true);
    expect(executable.has('ocr.purge_unchecked_learning')).toBe(true);
    for (const name of ['ocr.learning_review_check', 'ocr.learning_forget_document', 'ocr.learning_reading_unchecked']) {
      expect(defined.has(name)).toBe(true);
      expect(executable.has(name)).toBe(false);
    }
  });

  it('may not execute the facility usage reads or the page-limit command (Identity and ocr-api only)', () => {
    for (const name of ['ocr.facility_ocr_usage', 'ocr.facility_page_allowance', 'ocr.set_facility_page_limit']) {
      expect(executable.has(name)).toBe(false);
    }
  });
});


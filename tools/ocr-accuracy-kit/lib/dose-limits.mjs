// The worker's own dose checks (services/ocr-worker/src/reading/dose-checks.ts) applied to saved readings, to see how
// many unflagged wrong doses they would have flagged. They only add a check reason: no value is changed, and no saved
// file is written. The two launch measures are always worked out without them.
import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { DEFAULT_WORKER_DIR, KitError, sha256Hex } from './kit.mjs';

export function loadDoseLimits(file, workerDir = DEFAULT_WORKER_DIR) {
  const reading = path.join(workerDir, 'dist', 'reading');
  if (!existsSync(path.join(reading, 'dose-checks.js'))) throw new KitError('WORKER', 'build services/ocr-worker first (npm ci && npm run build)');
  const require = createRequire(import.meta.url);
  const checks = require(path.join(reading, 'dose-checks.js'));
  const limits = require(path.join(reading, 'dose-limits.js'));
  let bytes;
  let raw;
  try { bytes = readFileSync(file); raw = JSON.parse(bytes.toString('utf8')); } catch {
    throw new KitError('LIMITS', 'the dose limits file cannot be read as JSON');
  }
  if (raw?.status !== 'fictional_test' && !raw?.approval) {
    throw new KitError('LIMITS', 'the dose limits file is NOT SIGNED by a pharmacist (no approval block), so the worker refuses it and so does this kit');
  }
  let table;
  try { table = limits.compileDoseLimits(raw); } catch (error) {
    throw new KitError('LIMITS', `the worker refuses the dose limits file: ${String(error.message).replace(/^.*OCR_DOSE_LIMITS_PATH: /, '')}`);
  }
  const signed = table.status === 'pharmacist_signed';
  return {
    info: { version: table.version, status: table.status, sha256: sha256Hex(bytes), medicinesInFile: table.entries.size,
      standing: signed ? 'The file says a pharmacist signed it. This kit cannot prove the signature.'
        : 'FICTIONAL TEST LIMITS: invented medicines and invented limits. This is not a result.' },
    signed,
    apply(payload) {
      const items = payload.items ?? [];
      const medicines = items.filter((item) => item.kind === 'medicine');
      const checked = checks.applyDoseChecks(items, { mode: signed ? 'on' : 'fictional_test', table });
      return { payload: { ...payload, items: checked.items }, counts: checked.counts, medicines: medicines.length,
        inFile: medicines.filter((item) => checks.entriesFor(item.fields.name, table).length > 0).length };
    },
  };
}

// Which pages are for testing only (TEST-ONLY.json), and what a sealed set may be used for: "held_out" (never used for
// training or tuning, so its score can be a result) or "tuning" (its score is never a result). SEALED-PAGES.json
// remembers what every page was sealed for, in whatever folder, so that a copied or re-made set cannot change it.
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { DEFAULT_KEYS_DIR, KIT_DIR, KitError, sha256Hex } from './kit.mjs';

export const USES = ['held_out', 'tuning'];
const readJson = (file) => JSON.parse(readFileSync(file, 'utf8'));
export const loadTestOnly = () => readJson(path.join(KIT_DIR, 'TEST-ONLY.json'));
const kitFiles = () => new Set(Object.values(readJson(path.join(DEFAULT_KEYS_DIR, 'manifest.json')).files));

export const SEALED_PAGES_FILE = path.join(KIT_DIR, 'SEALED-PAGES.json');
const RECORD_RULE = 'The sha256 of every hand-labelled page ever sealed, by what it was sealed for. label.mjs adds to it and never takes one out. Keep it with the kit: without it a tuning page could be sealed as a test page in another folder.';

/** {held_out, tuning}: the digests of the pages sealed for each use. No file yet means none; a damaged one is refused. */
export function loadSealedPages(file = SEALED_PAGES_FILE) {
  if (!existsSync(file)) return { held_out: new Set(), tuning: new Set() };
  try {
    const record = readJson(file);
    if (USES.every((use) => Array.isArray(record[use]) && record[use].every((digest) => /^[0-9a-f]{64}$/.test(digest)))) {
      return Object.fromEntries(USES.map((use) => [use, new Set(record[use])]));
    }
  } catch { /* refused below */ }
  throw new KitError('SEALED_PAGES', `${path.basename(file)} cannot be read, so it cannot be checked what its pages were sealed for`);
}

export function recordSealed(use, files, file = SEALED_PAGES_FILE) {
  const record = loadSealedPages(file);
  for (const digest of Object.values(files)) record[use].add(digest);
  writeFileSync(file, JSON.stringify({ rule: RECORD_RULE, held_out: [...record.held_out].sort(), tuning: [...record.tuning].sort() }, null, 2) + '\n');
}

/** Ties the use to the labels and files it was sealed with, so a manifest edited by hand is noticed. */
export function useCheck(use, keysSha256, files) {
  return sha256Hex(Buffer.from(JSON.stringify([use, keysSha256, Object.entries(files).sort(([a], [b]) => (a < b ? -1 : 1))]), 'utf8'));
}

/**
 * The use a set is sealed with: the one asked for, else the one it had. Refused: a set never sealed before with no use
 * given, a page of the kit's own set or of a set listed in TEST-ONLY.json as tuning, and changing the use of a page that
 * was already sealed, in this folder or any other (a page once used for tuning can never become a held-out page).
 */
export function chooseUse(asked, files, previous, { testOnly = loadTestOnly(), sealedPages = loadSealedPages() } = {}) {
  if (asked !== undefined && !USES.includes(asked)) throw new KitError('USE', `--use must be one of: ${USES.join(', ')}`);
  const before = USES.includes(previous?.use) ? previous.use : null;
  const use = asked ?? before;
  if (use === null) throw new KitError('USE', 'say what this set is for: --use held_out or --use tuning (LABELLING.md); not sealed');
  const digests = Object.values(files);
  const shared = (others) => digests.filter((digest) => others.has(digest)).length;
  const refuse = (count, why) => { if (count > 0) throw new KitError('USE', `${count} file(s) ${why}; not sealed as ${use}`); };
  if (use === 'tuning') refuse(shared(kitFiles()), 'are in the kit\'s own set, which is test only');
  for (const set of testOnly.handLabelledSets) {
    if (use === 'tuning') refuse(shared(new Set(set.files)), 'are in a set TEST-ONLY.json lists as test only');
  }
  if (before && before !== use) refuse(shared(new Set(Object.values(previous.files ?? {}))), `were already sealed as ${before}`);
  const other = use === 'tuning' ? 'held_out' : 'tuning';
  refuse(shared(sealedPages[other]), `were already sealed as ${other}`);
  return use;
}

/**
 * What the set behind a manifest is for: 'held_out', 'tuning' or 'not_marked'. Throws when its mark does not hold, or when
 * a page of a held-out set is on the record as sealed for tuning.
 */
export function useOf(manifest, sealedPages = loadSealedPages()) {
  if (manifest.handLabelled !== true) {
    const own = kitFiles();
    const digests = Object.values(manifest.files);
    return digests.length > 0 && digests.every((digest) => own.has(digest)) ? 'held_out' : 'not_marked';
  }
  if (manifest.use === undefined) return 'not_marked';
  if (!USES.includes(manifest.use) || manifest.useCheck !== useCheck(manifest.use, manifest.keysSha256, manifest.files)) {
    throw new KitError('USE', 'the set\'s use (held_out or tuning) was changed after it was sealed; seal it again');
  }
  if (manifest.use === 'held_out' && Object.values(manifest.files).some((digest) => sealedPages.tuning.has(digest))) {
    throw new KitError('USE', 'the set is marked held out, but a page of it was sealed for tuning (SEALED-PAGES.json)');
  }
  return manifest.use;
}

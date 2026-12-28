import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { comparable, itemIsSensitive, SENSITIVE_BRANDS, SENSITIVE_GENERICS, SENSITIVE_WORD_PATTERNS, SENSITIVE_WORDS,
  textIsSensitive, valueIsSensitive } from './sensitive-classes';

/**
 * 0172's ocr.learning_value_sensitive is the database's own copy of this list (review of 2026-11-12: the database
 * enforces it too). Each of its three arrays must equal ocr-api's, in order, so the two can never drift.
 */
const migration = readFileSync(join(__dirname, '../../../../ehr-api/database/migrations/0172_ocr_correction_observations.sql'),
  'utf8');
const body = migration.slice(migration.indexOf('create function ocr.learning_value_sensitive'),
  migration.indexOf('create function ocr.learning_plain_value'));

function sqlArray(marker: 'generics' | 'words' | 'brands'): string[] {
  const start = body.indexOf(`array[ -- ${marker}`);
  expect(start).toBeGreaterThan(-1);
  const end = body.indexOf(']::text[]', start);
  const literal = body.slice(body.indexOf('\n', start), end);
  return [...literal.matchAll(/'((?:[^']|'')*)'/g)].map((match) => match[1]!.replace(/''/g, "'"));
}

describe('the database copy of the sensitive-class list (0172)', () => {
  it('holds the same generic names, in order', () => {
    expect(sqlArray('generics')).toEqual(Object.values(SENSITIVE_GENERICS).flat());
  });
  it('holds the same brand names, in order', () => {
    expect(sqlArray('brands')).toEqual(Object.values(SENSITIVE_BRANDS).flat());
  });
  it('holds the same word patterns, in order', () => {
    expect(sqlArray('words')).toEqual([...SENSITIVE_WORD_PATTERNS]);
  });
});

/**
 * The terms of both reviews of 2026-12-27 and ordinary items, as 0172's database suite holds them. The suite runs them
 * against ocr.learning_value_sensitive in PostgreSQL's regular expressions; this runs the very same list against
 * ocr-api's copy in JavaScript's, so a pattern the two read differently fails one of them.
 */
const suite = readFileSync(join(__dirname,
  '../../../../ehr-api/test/database/ocr-correction-observations.integration.sql'), 'utf8');

function suiteTerms(marker: 'sensitive' | 'ordinary'): string[] {
  const start = suite.indexOf(`array[ -- ${marker} terms`);
  expect(start).toBeGreaterThan(-1);
  const list = suite.slice(suite.indexOf('\n', start), suite.indexOf(']::text[]', start))
    .split('\n').filter((line) => !line.trim().startsWith('--')).join('\n');
  return [...list.matchAll(/'((?:[^']|'')*)'/g)].map((match) => match[1]!.replace(/''/g, "'"));
}

describe('the terms the database suite runs, against ocr-api\'s copy', () => {
  const sensitive = suiteTerms('sensitive');
  const ordinary = suiteTerms('ordinary');

  it('has the terms of the reviews and more than 29 ordinary items', () => {
    expect(sensitive).toEqual(expect.arrayContaining(['Human immunodeficiency virus', 'H.I.V.', 'HIV1/2', 'CD 4',
      'antiretroviral', 'T.B.', 'P.T.B', 'MDRTB', '2RHZE/4RH', 'Pott\'s spine', '3HP', 'Retro +ve', 'TLD1', 'DTG50',
      'HbAS', 'Artane',
      // The second database review, 2026-12-28.
      'HIVAb', 'cART', 'T/B', 'ANC', 'Para 3', 'SGBV', 'Clomid']));
    expect(ordinary).toEqual(expect.arrayContaining(['Amlodipine 5mg od', 'Malaria', 'Hb 11.2 g/dL',
      'Para 500mg tds', '1 tbs nocte', 'hives', 'Depo-Medrol 80mg im', 'Vit B', 'hepatic']));
    expect(ordinary.length).toBeGreaterThan(29);
  });
  it('finds every sensitive term, in the middle of a line and in capitals too', () => {
    expect(sensitive.filter((term) => !textIsSensitive(term) || !textIsSensitive(`Plan: ${term}, review`)
      || !textIsSensitive(term.toUpperCase()))).toEqual([]);
  });
  it('leaves every ordinary term alone, looked up on the medicine and diagnosis lists too', () => {
    expect(ordinary.filter((term) => textIsSensitive(term) || valueIsSensitive(term))).toEqual([]);
    expect(ordinary.filter((term) => itemIsSensitive({ id: 'it-00000000000afb12', kind: 'medicine', asWritten: term,
      fields: { name: term } }))).toEqual([]);
  });
  it('has a term for every word pattern, so none is untested', () => {
    const plain = sensitive.map(comparable);
    expect(SENSITIVE_WORD_PATTERNS.filter((pattern) => {
      const alone = new RegExp(`(?<![a-z])(?:${pattern})(?![a-z])`);
      return !plain.some((term) => alone.test(term));
    })).toEqual([]);
  });
  it('is in pieces short enough for Node to optimise, and lists nothing twice', () => {
    expect(SENSITIVE_WORDS.filter((words) => words.source.length > 16_000)).toEqual([]);
    for (const list of [SENSITIVE_WORD_PATTERNS, Object.values(SENSITIVE_BRANDS).flat(), Object.values(SENSITIVE_GENERICS).flat()]) {
      expect(new Set(list).size).toBe(list.length);
    }
  });
  it('uses only what both dialects read alike', () => {
    for (const pattern of SENSITIVE_WORD_PATTERNS) {
      expect(pattern).toBe(pattern.toLowerCase());
      // (A negative look-ahead reads alike in both, and so does "no digit, stop or slash before"; PostgreSQL has no named groups, and
      // its classes differ.)
      expect(pattern.replace(/\\\.|\(\?<!\[0-9(?:\.\/)?\]\)/g, '')).not.toMatch(/\\|\(\?[^:!]|\^|\$|\[\[/);
    }
  });
  it('finds a term behind invisible characters and typographic spaces', () => {
    expect(['H\u200bIV', 'T\u00adB', 'viral\u00a0load', 'viral\n\tload', '', ' \n\t'].map(textIsSensitive))
      .toEqual([true, true, true, true, false, false]);
  });
});

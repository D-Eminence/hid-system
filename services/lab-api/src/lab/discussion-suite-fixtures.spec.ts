import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { isGatedLabResult, LOINC_SYSTEM_SQL_PATTERN, PATIENT_SELF_LAB_QUERY, SENSITIVE_LOINC_CODES,
  SENSITIVE_TEST_SQL_PATTERN } from './patient-results.service';

/*
 * The clinical owner's call S1 (0182): every fixture 0182's suite labels sensitive is gated by
 * lab-api (isGatedLabResult, which the clinician's list uses, and the patient
 * query's SQL pattern) and by ehr-api's isSensitiveTest; every other fixture of
 * the suite is ordinary to all three by its name and code. 0165's list (#347,
 * which releases before 0182) is in this tree, so "Retroviral screening", the
 * undotted "RVS" and the dotted "R.V.S." are all gated by name;
 * LAB_REQUEST_NAME_ONLY_ENABLED stays off until that list's build is live.
 * Since #426 a test with no code (0166's name-only path) is gated whatever its
 * name, and the clinical owner's call of 8 Dec 2026 (#258) lets a mark release it: so the
 * suite's name-only "Full blood count" (34), ordinary by name, is gated by
 * lab-api by its missing code (isGatedLabResult, and t.code is null in the
 * patient query), and ehr-api holds back its result the same way (its policy's
 * withoutCode, in gatedLabResult; isSensitiveTest reads names and codes only).
 */
// ehr-api's policy itself (it imports only its own types file), loaded by its path so lab-api's compile never takes it in.
const POLICY = join(__dirname, '../../../ehr-api/src/ehr/patient-records/patient-evidence.policy.ts');
// eslint-disable-next-line @typescript-eslint/no-require-imports
const { isSensitiveTest } = require(POLICY) as { isSensitiveTest: (name: unknown, code?: unknown, codeSystem?: unknown) => boolean };
const SUITE = readFileSync(join(__dirname, '../../../ehr-api/database/tests/lab-result-discussions.integration.sql'), 'utf8');
// The suite's comments run over several lines; read them as one text.
const PROSE = SUITE.replace(/\n--\s*/g, ' ');

interface Chain { n: string; flag: string; name: string; nameOnly: boolean }
// Section 7d makes its chains in a function (run twice), so their lines begin with perform; it gives their later versions
// and flags itself (lrd_versions), and the ones made in its loop are Haemoglobin.
const chains: Chain[] = [...SUITE.matchAll(/^(?:select| +perform) pg_temp\.lrd_chain\(([^;)]*)\)(?:\s*from generate_series[^;]*)?;$/gm)].map(([, args]) => {
  const parts = args!.split(',').map((part) => part.trim());
  const unquote = (value: string) => /^'(.*)'$/.exec(value)?.[1] ?? value;
  return { n: parts[0]!, flag: unquote(parts[9]!), name: unquote(parts[11]!), nameOnly: parts[13] === 'true' };
});
const sqlPattern = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
const loincSystem = new RegExp(LOINC_SYSTEM_SQL_PATTERN, 'i');
const loincCodes = new Set<string>(SENSITIVE_LOINC_CODES);
/**
 * The patient query's gate on the test, in JavaScript: the name against the pattern, or a listed code under LOINC, or
 * no code (#426), or critical. (The result's own text, #426's other rules, is not the test's: the suite's values are
 * ordinary, but for the held ones of its section 7d.)
 */
const sqlGated = (name: string | null, code: string | null, system: string | null, flag: string | null) =>
  sqlPattern.test(name ?? '') || (loincSystem.test((system ?? '').trim()) && loincCodes.has((code ?? '').trim()))
  || code === null || flag === 'critical_candidate';

describe('0182\'s suite fixtures: the sensitive ones are gated by lab-api and ehr-api alike (the clinical owner\'s call S1)', () => {
  // lrd_chain writes the requested test with LOINC 718-7, or both codes null for a name-only test (0166);
  // lrd_report writes a routed report "Routed Test <n>", LOINC 718-7.
  const codes = (chain: Chain) => chain.nameOnly ? { system: null, code: null } : { system: 'http://loinc.org', code: '718-7' };

  it('reads the suite\'s chains and the codes its fixture functions write', () => {
    expect(SUITE.replace(/\s+/g, ' ')).toContain('case when not name_only then \'http://loinc.org\' end, case when not name_only then \'718-7\' end, test_name);');
    expect(SUITE).toContain('\'Routed Test \' || n');
    expect(chains.length).toBeGreaterThanOrEqual(22);
    expect(chains.find((chain) => chain.n === '33')).toEqual({ n: '33', flag: 'normal', name: 'Retroviral screening', nameOnly: true });
    expect(chains.find((chain) => chain.n === '14')).toEqual({ n: '14', flag: 'critical_candidate', name: 'Potassium', nameOnly: false });
  });

  it('gates every fixture the suite calls a sensitive name, in all three checks', () => {
    const labelled = [...PROSE.matchAll(/"([^"]+)"\s*\(?(\d+)\)?;?\s*\(?a sensitive name/g)].map(([, name, n]) => [name!, n!] as const);
    expect(labelled.length).toBeGreaterThanOrEqual(2);
    for (const [name, n] of labelled) {
      const chain = chains.find((candidate) => candidate.n === n);
      expect([n, chain?.name]).toEqual([n, name]);
      const { system, code } = codes(chain!);
      expect([name, isGatedLabResult(name, code, system, chain!.flag)]).toEqual([name, { sensitive: true, critical: false }]);
      expect([name, sqlPattern.test(name), sqlGated(name, code, system, chain!.flag)]).toEqual([name, true, true]);
      expect([name, isSensitiveTest(name, code, system)]).toEqual([name, true]);
      // By the name itself, whatever the code.
      expect([name, isGatedLabResult(name, '718-7', 'http://loinc.org', 'normal').sensitive, isSensitiveTest(name, '718-7', 'http://loinc.org')])
        .toEqual([name, true, true]);
    }
  });

  it('gates the fixtures the suite calls critical by their flag only: the patient\'s own (14) and a merged record\'s (42, section E)', () => {
    const critical = chains.filter((chain) => chain.flag === 'critical_candidate');
    expect(critical.map((chain) => [chain.n, chain.name, chain.nameOnly])).toEqual([['14', 'Potassium', false], ['42', 'Potassium', false]]);
    expect(PROSE).toMatch(/critical result 14 \(critical_candidate\)/);
    expect(PROSE).toMatch(/42 \(critical_candidate, so lab-api holds it back; unmarked\)/);
    const { system, code } = codes(critical[0]!);
    expect(isGatedLabResult('Potassium', code, system, 'critical_candidate')).toEqual({ sensitive: false, critical: true });
    expect(sqlGated('Potassium', code, system, 'critical_candidate')).toBe(true);
    expect(PATIENT_SELF_LAB_QUERY).toContain(' or v.abnormal_flag=\'critical_candidate\'\n or earlier.held is not null) gated');
    expect(isSensitiveTest('Potassium', code, system)).toBe(false);
  });

  it('keeps every other fixture\'s name and code ordinary to all three, routed reports included', () => {
    const sensitive = new Set([...PROSE.matchAll(/"([^"]+)"\s*\(?\d+\)?;?\s*\(?a sensitive name/g)].map(([, name]) => name));
    const ordinary = chains.filter((chain) => !sensitive.has(chain.name));
    expect(new Set(ordinary.map((chain) => chain.name))).toEqual(new Set(['Haemoglobin', 'Routed Test 7', 'Routed Test 8',
      'Routed Test 13', 'Routed Test 15', 'Routed Test 58', 'Routed Test 59', 'Routed Test 60', 'Routed Test 61', 'Routed Test 62',
      'Routed Test 63', 'Routed Test 64', 'Potassium', 'Full blood count']));
    for (const chain of ordinary.filter((candidate) => !candidate.nameOnly)) {
      const { system, code } = codes(chain);
      expect([chain.n, isGatedLabResult(chain.name, code, system, 'normal')]).toEqual([chain.n, { sensitive: false, critical: false }]);
      expect([chain.n, sqlGated(chain.name, code, system, 'normal'), isSensitiveTest(chain.name, code, system)]).toEqual([chain.n, false, false]);
    }
    // The name-only "Full blood count" (34): ordinary by its name, gated by its missing code (#426; a mark releases it,
    // the clinical owner's call of 8 Dec 2026).
    const nameOnly = ordinary.filter((candidate) => candidate.nameOnly);
    expect(nameOnly.map((chain) => [chain.n, chain.name])).toEqual([['34', 'Full blood count']]);
    expect([isGatedLabResult('Full blood count', null, null, 'normal'), sqlGated('Full blood count', null, null, 'normal'),
      isSensitiveTest('Full blood count', null, null)]).toEqual([{ sensitive: true, critical: false }, true, false]);
    expect([isGatedLabResult('Full blood count', '718-7', 'http://loinc.org', 'normal').sensitive,
      sqlGated('Full blood count', '718-7', 'http://loinc.org', 'normal')]).toEqual([false, false]);
    for (const n of ['7', '8', '13', '15', '58', '59', '60'])
      expect(isSensitiveTest(`Routed Test ${n}`, '718-7', 'http://loinc.org') || isGatedLabResult(`Routed Test ${n}`, '718-7',
        'http://loinc.org', 'normal').sensitive).toBe(false);
  });

  it('gates "RVS", "Retroviral screening" and, with 0165\'s list in this tree, "R.V.S." by name', () => {
    // An ordinary code, so the name alone decides (with no code #426's rule would gate any name).
    for (const name of ['RVS', 'Retroviral screening']) {
      expect([name, isGatedLabResult(name, '718-7', 'http://loinc.org', 'normal').sensitive, sqlPattern.test(name),
        isSensitiveTest(name, '718-7', 'http://loinc.org')]).toEqual([name, true, true, true]);
    }
    // 0165's list (#347, merged; it releases before 0182) gates the dotted form too.
    expect([isGatedLabResult('R.V.S.', '718-7', 'http://loinc.org', 'normal').sensitive, sqlPattern.test('R.V.S.'),
      isSensitiveTest('R.V.S.', '718-7', 'http://loinc.org')]).toEqual([true, true, true]);
  });
});

describe('ehr-api and lab-api read a test\'s code alike now that #347 (0165) is merged, which releases first (the clinical owner\'s call S3)', () => {
  // A facility's own test (0165): code system HID-FACILITY and the item's UUID; "cd4a" is one of its letter groups.
  const FACILITY_CODE = '0f1e2d3c-cd4a-4b5c-8d9e-0a1b2c3d4e5f';

  it('agrees on names, LOINC codes and local codes read against the names', () => {
    for (const [name, code, system] of [['HIV 1/2 rapid test', 'X1', 'LOCAL'], ['Screen', '75622-1', 'http://loinc.org'],
      ['Screen', 'HIV-AB', 'LOCAL'], ['Haemoglobin', '718-7', 'http://loinc.org'], ['Full blood count', 'FBC', 'LOCAL']] as const)
      expect([name, code, isGatedLabResult(name, code, system, 'normal').sensitive]).toEqual([name, code, isSensitiveTest(name, code, system)]);
    // With no code, lab-api gates any name (#426's rule); ehr-api's policy holds the result back by the same rule
    // (withoutCode, in gatedLabResult), not through isSensitiveTest, which reads names and codes.
    expect([isGatedLabResult('Full blood count', null, null, 'normal').sensitive, isSensitiveTest('Full blood count', null, null)])
      .toEqual([true, false]);
  });

  it('agrees on a facility test\'s UUID code too: with 0165 in this tree neither service reads it as a name', () => {
    // Before 0165 ehr-api read the UUID as a name and held back more; with 0165's rule both judge the item by its name only.
    expect(isSensitiveTest('Full blood count', FACILITY_CODE, 'HID-FACILITY')).toBe(false);
    expect(isGatedLabResult('Full blood count', FACILITY_CODE, 'HID-FACILITY', 'normal').sensitive).toBe(false);
    // Every result lab-api gates, ehr-api holds back too.
    for (const [name, code, system] of [['CD4 count', FACILITY_CODE, 'HID-FACILITY'], ['Screen', 'HIV-AB', 'HID-FACILITY'],
      ['Retroviral screening', null, null]] as const) {
      expect(isGatedLabResult(name, code, system, 'normal').sensitive).toBe(true);
      expect(isSensitiveTest(name, code, system)).toBe(true);
    }
  });
});

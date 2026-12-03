import { createHash } from 'node:crypto';
import { isGatedLabResult, LOINC_SYSTEM_SQL_PATTERN, PATIENT_SELF_LAB_QUERY, SENSITIVE_LOINC_SQL_LIST, SENSITIVE_TEST_SQL_PATTERN, STAFF_LAB_QUERY } from './patient-results.service';

const sha = (value: string) => createHash('sha256').update(value).digest('hex');
// The text of PATIENT_LAB_QUERY at 34d69557, which the staff chat keeps unchanged.
const STAFF_LAB_QUERY_SHA256 = 'b58a3981dd83affda7f7a685bc86fba05adb0a3374ff9f85cc2835c6be2b2039';
const LOINC_SHA256 = 'a775ca2c7186606ab7a30fded571d975c4ac9d3c060a92a1953c9d3aa53c677d';

describe('Lab result queries for the patient and the staff chat (A6)', () => {
  it('keeps the staff query exactly as it was, with the correction reason', () => {
    expect(sha(STAFF_LAB_QUERY)).toBe(STAFF_LAB_QUERY_SHA256);
    expect(STAFF_LAB_QUERY).toContain("'correctionReason',v.correction_reason");
    expect(STAFF_LAB_QUERY).not.toContain(SENSITIVE_TEST_SQL_PATTERN);
  });

  it('uses the same sensitive test list as ehr-api (patient-evidence.query.spec.ts pins the same hash)', () => {
    expect(sha(SENSITIVE_TEST_SQL_PATTERN)).toBe('6d9bc65c5b2d11d8bbdf72e66417e710e5e445423a2a89347edd205469988571');
  });

  it('never gives the patient the correction reason', () => {
    expect(PATIENT_SELF_LAB_QUERY).not.toMatch(/correction_reason|correctionReason/);
  });

  it('finds the latest release and shows values only when it is for the current version', () => {
    expect(PATIENT_SELF_LAB_QUERY).toContain('order by x.result_version desc limit 1) rel on true');
    const [normal, placeholder] = PATIENT_SELF_LAB_QUERY.split(' else jsonb_build_object(');
    expect(normal).toContain("case when rel.result_version=r.current_version then jsonb_build_object('test'");
    expect(normal).toContain("'numericValue',v.numeric_value::text");
    // The placeholder carries the test, never a value, flag, range or release.
    const fields = placeholder!.slice(0, placeholder!.indexOf(' end fields,\n'));
    expect(fields).toContain("'correctionPending',true,'status','The lab is correcting this result.'");
    for (const forbidden of ['numericValue', 'textValue', 'numeric_value', 'text_value', 'unit', 'referenceRange', 'recordedFlag', 'releasedAt', 'revisionKind']) {
      expect(fields).not.toContain(forbidden);
    }
    expect(PATIENT_SELF_LAB_QUERY).toContain("r.current_version::text||':pending:'||rel.id::text");
  });

  it('leaves out a result whose current or last released version was entered in error', () => {
    expect(PATIENT_SELF_LAB_QUERY).toContain('i.result_version=r.current_version and i.patient_id=r.patient_id');
    expect(PATIENT_SELF_LAB_QUERY).toContain('i.result_version=rel.result_version and i.patient_id=r.patient_id');
    expect(PATIENT_SELF_LAB_QUERY).toContain('ver.result_version=rel.result_version');
  });

  it('holds back sensitive tests by name, and keeps ordinary ones', () => {
    expect(PATIENT_SELF_LAB_QUERY).toContain(`\n (coalesce(t.name,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'\n`);
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain("'");
    // The ARE pattern is also valid JavaScript with the same meaning for these names.
    const re = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
    for (const name of ['HIV 1/2 rapid test', 'RVS', 'Retroviral screening', 'HBsAg', 'Anti-HCV', 'VDRL', 'Beta hCG',
      'Urine pregnancy test', 'UPT', 'PSA', 'CA 125', 'CA 19-9', 'Pap smear', 'Haemoglobin genotype', 'CD4 count', 'Viral load', 'PHQ-9',
      'VL', 'HIV VL', 'Hb electrophoresis', 'Haemoglobin electrophoresis', 'Hemoglobin electrophoresis']) {
      expect(re.test(name)).toBe(true);
    }
    for (const name of ['Full blood count', 'Malaria parasite (MRDT)', 'Haemoglobin', 'Fasting blood sugar', 'Urinalysis',
      'Widal', 'Lipid profile', 'Thyroid uptake', 'Electrolytes, urea and creatinine', 'Packed cell volume']) {
      expect(re.test(name)).toBe(false);
    }
  });
});

describe('Review fixes: sensitive tests written out in full or coded in LOINC (S4)', () => {
  it('leaves out the spelled-out names', () => {
    const re = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
    for (const name of ['Prostate specific Ag [Mass/volume] in Serum or Plasma', 'Alpha-1-Fetoprotein [Mass/volume] in Serum or Plasma',
      'Carcinoembryonic Ag [Mass/volume] in Serum or Plasma', 'Cancer Ag 125 [Units/volume] in Serum or Plasma',
      'Choriogonadotropin [Units/volume] in Serum or Plasma', 'Human chorionic gonadotropin', 'Human immunodeficiency virus 1+2 antibody',
      'Hep B surface antigen', 'HBs Ag', 'Hep C antibody']) expect([name, re.test(name)]).toEqual([name, true]);
    for (const name of ['Heparin level', 'Hepatic function panel', 'Specific gravity of urine']) expect([name, re.test(name)]).toEqual([name, false]);
  });

  it('holds back the listed LOINC codes when the code system is LOINC, with the same list as ehr-api', () => {
    expect(PATIENT_SELF_LAB_QUERY).toContain(` or (btrim(coalesce(t.code_system,'')) ~* '${LOINC_SYSTEM_SQL_PATTERN}' and btrim(coalesce(t.code,'')) in (${SENSITIVE_LOINC_SQL_LIST}))`);
    expect(SENSITIVE_LOINC_SQL_LIST).toContain("'75622-1'");
    expect(SENSITIVE_LOINC_SQL_LIST).toMatch(/^'[0-9]{1,6}-[0-9]'(?:,'[0-9]{1,6}-[0-9]')*$/);
    // patient-evidence.query.spec.ts pins the same hash.
    expect(sha(SENSITIVE_LOINC_SQL_LIST)).toBe(LOINC_SHA256);
    expect(STAFF_LAB_QUERY).not.toContain('loinc');
  });
});

describe('Second review: more spellings and codes, and LOINC by its OID (S4)', () => {
  it('leaves out hepatitis, HIV, CD4 and CA-125 written with dots, spaces or hyphens, and keeps near names', () => {
    const re = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
    for (const name of ['HepBsAg', 'Hep Bs Ag', 'Hep-Bc', 'Hep. B surface antigen', 'Hep. C antibody', 'H.I.V screen',
      'Human immuno-deficiency virus', 'CD 4 count', 'CA.125']) expect([name, re.test(name)]).toEqual([name, true]);
    for (const name of ['Hepcidin', 'Heparin anti-Xa', 'Hep A IgM', 'CD8 count']) expect([name, re.test(name)]).toEqual([name, false]);
  });

  it('lists the further LOINC codes and recognises LOINC by name, URL or OID, with the same pattern as ehr-api', () => {
    for (const code of ['7918-6', '29893-5', '31201-7', '5221-7', '10351-5', '25836-8', '2118-8', '19080-2'])
      expect(SENSITIVE_LOINC_SQL_LIST).toContain(`'${code}'`);
    const system = new RegExp(LOINC_SYSTEM_SQL_PATTERN, 'i');
    for (const s of ['http://loinc.org', 'LOINC', 'urn:oid:2.16.840.1.113883.6.1', '2.16.840.1.113883.6.1']) expect([s, system.test(s)]).toEqual([s, true]);
    for (const s of ['urn:oid:2.16.840.1.113883.6.96', 'urn:oid:2.16.840.1.113883.6.10', 'LOCAL']) expect([s, system.test(s)]).toEqual([s, false]);
    expect(LOINC_SYSTEM_SQL_PATTERN).not.toContain("'");
    // patient-evidence.query.spec.ts in ehr-api pins the same hash.
    expect(sha(LOINC_SYSTEM_SQL_PATTERN)).toBe('c2d253608793eec2a8437e3b718d2498e40feab386ad6e7163338b33bcf9f9ef');
  });
});

describe('"Discussed with the patient": finished visits only, and the mark (0179)', () => {
  it('gates the batch\'s candidates only, on the last released version, and reads only results from a finished visit (Ola\'s call S2)', () => {
    expect(PATIENT_SELF_LAB_QUERY).toContain('g as materialized (select g.result_id,g.released_version,g.finished_visit,g.discussed\n'
      + ' from lab.patient_self_result_gates($1,array(select page.id from page)) g)\n');
    expect(PATIENT_SELF_LAB_QUERY).toContain(' r.sort_key,rel.result_version released_version,\n');
    expect(PATIENT_SELF_LAB_QUERY).toContain(' from page join g on g.result_id=page.id and g.released_version=page.released_version\n'
      + ' where g.finished_visit and (g.discussed or not page.gated)) shown on true\n');
    // Inner join: a result the gate function does not return (another patient, no patient-self session) is not read.
    expect(PATIENT_SELF_LAB_QUERY).not.toMatch(/left join g |left join lab\.patient_self_result_gates/);
    expect(PATIENT_SELF_LAB_QUERY.match(/patient_self_result_gates/g)).toHaveLength(1);
    // Never the gate over every result of the patient (the one-argument form 0179 no longer has).
    expect(PATIENT_SELF_LAB_QUERY).not.toContain('patient_self_result_gates($1)');
  });

  it('holds back a sensitive or critical result, judged on the released revision v, unless that version is marked', () => {
    expect(PATIENT_SELF_LAB_QUERY).toContain(`,\n (coalesce(t.name,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'\n`
      + ` or (btrim(coalesce(t.code_system,'')) ~* '${LOINC_SYSTEM_SQL_PATTERN}' and btrim(coalesce(t.code,'')) in (${SENSITIVE_LOINC_SQL_LIST}))\n`
      + ` or v.abnormal_flag='critical_candidate') gated\n from (select r.id,`);
    // v is the revision at the last released version, not the current (possibly unreleased) one.
    expect(PATIENT_SELF_LAB_QUERY).toContain(' from lab.result_revisions v where v.result_id=r.id and v.version=rel.result_version\n');
    // The old unconditional filter is gone (it would hide a discussed result), and the list is unchanged (hash above).
    expect(PATIENT_SELF_LAB_QUERY).not.toContain('!~*');
    expect(PATIENT_SELF_LAB_QUERY).not.toContain('and not (btrim(coalesce(t.code_system');
  });

  it('tells ehr-api whether the result is discussed, on the value row and on the correction placeholder', () => {
    expect(PATIENT_SELF_LAB_QUERY).toContain("'The lab is correcting this result.') end fields,\n r.sort_key");
    expect(PATIENT_SELF_LAB_QUERY).toContain(" page.fields||jsonb_build_object('_discussed',g.discussed) fields,page.sort_key\n");
    expect(PATIENT_SELF_LAB_QUERY.match(/_discussed/g)).toHaveLength(1);
  });

  it('takes the candidates after the cursor in r.id::text order, $3 at a time, and answers them in that order', () => {
    expect(PATIENT_SELF_LAB_QUERY.startsWith('with page as materialized (select r.id,\n')).toBe(true);
    expect(PATIENT_SELF_LAB_QUERY).toContain(' from (select r.id,r.current_version,r.execution_id,r.patient_id,r.facility_id,r.id::text sort_key from lab.results r\n'
      + ' where r.patient_id=$1 and r.id::text>$2 order by r.id::text) r\n');
    expect(PATIENT_SELF_LAB_QUERY).toContain('\n order by r.sort_key limit $3),\n');
    expect(PATIENT_SELF_LAB_QUERY).toContain(' from (select count(*)::integer scanned,max(page.sort_key) last_key from page) batch\n left join lateral(');
    expect(PATIENT_SELF_LAB_QUERY.endsWith('\n order by shown.sort_key')).toBe(true);
    expect(PATIENT_SELF_LAB_QUERY).not.toContain('limit 201');
    // Each step from the result is a lookup by its key, one row.
    expect(PATIENT_SELF_LAB_QUERY.match(/ limit 1\) (?:rel|v|ver|e|t|s) on true/g)).toHaveLength(6);
  });

  it('keeps the staff query byte-identical, with no gate or mark', () => {
    expect(sha(STAFF_LAB_QUERY)).toBe(STAFF_LAB_QUERY_SHA256);
    expect(STAFF_LAB_QUERY).not.toMatch(/patient_self_result_gates|_discussed|finished_visit|critical_candidate/);
  });

  it('reads a name-only test (0156) by its name: both codes null are read as empty', () => {
    expect(PATIENT_SELF_LAB_QUERY).toContain("btrim(coalesce(t.code_system,''))");
    expect(PATIENT_SELF_LAB_QUERY).toContain("btrim(coalesce(t.code,''))");
    expect(isGatedLabResult('Retroviral screening', null, null, 'normal')).toEqual({ sensitive: true, critical: false });
    expect(isGatedLabResult('Full blood count', null, null, 'normal')).toEqual({ sensitive: false, critical: false });
    expect(isGatedLabResult('Full blood count', null, null, 'critical_candidate')).toEqual({ sensitive: false, critical: true });
  });
});

describe('isGatedLabResult: what the clinician may mark (0179, D-B)', () => {
  // A facility test's code (0155): HID-FACILITY and the item's UUID. "cd4a" is one of its letter groups.
  const FACILITY_CODE = '0f1e2d3c-cd4a-4b5c-8d9e-0a1b2c3d4e5f';

  it('gates a sensitive test by name or LOINC code, and a critical result, on the last released version', () => {
    expect(isGatedLabResult('HIV 1/2 rapid test', null, null, 'normal')).toEqual({ sensitive: true, critical: false });
    expect(isGatedLabResult('Screen', '75622-1', 'http://loinc.org', null)).toEqual({ sensitive: true, critical: false });
    expect(isGatedLabResult('Screen', ' 75622-1 ', ' urn:oid:2.16.840.1.113883.6.1 ', null)).toEqual({ sensitive: true, critical: false });
    expect(isGatedLabResult('Screen', '75622-1', 'LOCAL', null)).toEqual({ sensitive: false, critical: false });
    expect(isGatedLabResult('Potassium', '2823-3', 'http://loinc.org', 'critical_candidate')).toEqual({ sensitive: false, critical: true });
    expect(isGatedLabResult('Haemoglobin', '718-7', 'http://loinc.org', 'low')).toEqual({ sensitive: false, critical: false });
    expect(isGatedLabResult('HIV 1/2 rapid test', 'X1', 'LOCAL', 'critical_candidate')).toEqual({ sensitive: true, critical: true });
    expect(isGatedLabResult(undefined, undefined, undefined, undefined)).toEqual({ sensitive: false, critical: false });
    expect(isGatedLabResult(42, {}, [], 'CRITICAL_CANDIDATE')).toEqual({ sensitive: false, critical: false });
  });

  it('reads a local code against the same names, as ehr-api\'s isSensitiveTest does, so every result either service holds back can be marked', () => {
    expect(isGatedLabResult('Screen', 'HIV-AB', 'LOCAL', null)).toEqual({ sensitive: true, critical: false });
    expect(isGatedLabResult('Screen', FACILITY_CODE, 'LOCAL', null)).toEqual({ sensitive: true, critical: false });
    // The patient query reads the name and a LOINC code only; ehr-api's policy reads the code again.
    expect(PATIENT_SELF_LAB_QUERY).not.toMatch(/btrim\(coalesce\(t\.code,''\)\) ~\*/);
  });

  it('never reads a facility test\'s UUID code under HID-FACILITY as a name (0155\'s rule): only its name gates it', () => {
    for (const system of ['HID-FACILITY', ' hid-facility ', 'Hid-Facility'])
      expect([system, isGatedLabResult('Full blood count', FACILITY_CODE, system, 'normal')]).toEqual([system, { sensitive: false, critical: false }]);
    expect(isGatedLabResult('Full blood count', ` ${FACILITY_CODE.toUpperCase()} `, 'HID-FACILITY', null).sensitive).toBe(false);
    expect(isGatedLabResult('CD4 count', FACILITY_CODE, 'HID-FACILITY', null)).toEqual({ sensitive: true, critical: false });
    expect(isGatedLabResult('Full blood count', FACILITY_CODE, 'HID-FACILITY', 'critical_candidate')).toEqual({ sensitive: false, critical: true });
    // Only a UUID is the facility item's id: any other code under HID-FACILITY is still read.
    expect(isGatedLabResult('Full blood count', 'HIV-AB', 'HID-FACILITY', null).sensitive).toBe(true);
    expect(isGatedLabResult('Full blood count', `${FACILITY_CODE}-hiv`, 'HID-FACILITY', null).sensitive).toBe(true);
  });
});

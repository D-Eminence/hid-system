import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { isGatedLabResult, LOINC_SYSTEM_SQL_PATTERN, PATIENT_SELF_LAB_QUERY, SENSITIVE_LOINC_SQL_LIST, SENSITIVE_PREGNANCY_FRAGMENTS,
  SENSITIVE_RANGE_SQL_PATTERN, SENSITIVE_TEST_INITIALISMS, SENSITIVE_TEST_SQL_PATTERN, SENSITIVE_TEST_ONLY_INITIALISMS, STAFF_LAB_QUERY,
  anyAccents, dottedInitialism, initialismForm, oneLetterTypos } from './patient-results.service';

const sha = (value: string) => createHash('sha256').update(value).digest('hex');
// The kogboogun fragment since Ola's call 4 for round 3: any accents, spaces or hyphens between any two letters, up to
// three o's ("Kò gbó oògùn").
const KOGBOOGUN = `${anyAccents('kogb', '[ -]*')}(?:[ -]*${anyAccents('o')}){1,3}[ -]*${anyAccents('gun', '[ -]*')}`;
// The text of PATIENT_LAB_QUERY at 34d69557 (sha256 b58a3981dd83affda7f7a685bc86fba05adb0a3374ff9f85cc2835c6be2b2039),
// which the staff chat kept unchanged until ID-8b (0175) changed it on purpose: the chart's record ids
// (identity.patient_record_ids, once, from the materialized `chart` CTE) in place of `r.patient_id=$1`, and each row's
// `patientId` (for the audit row only) and `fromMergedRecord`. Nothing else in the text changed.
const STAFF_LAB_QUERY_SHA256 = 'e5f688e7216e036a9e7b8c13cac27a8e97a9a272522ec9b115a495a23a247dc8';
// The patient query's gate (0182), judged on the last released version: the name, a LOINC code, #426's rules (the
// value's text, unit and range, the specimen, no code) and a critical flag. The clinical owner's call of 8 Dec 2026 (#258) made #426's
// rules parts of it, so a mark releases each of them as it releases a sensitive name, and nothing else does. Last, a
// version released before it that was held (EARLIER), by the clinical lead's decision that a corrected result keeps its hold.
const GATED = `,\n (coalesce(t.name,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'\n`
  + ` or (btrim(coalesce(t.code_system,'')) ~* '${LOINC_SYSTEM_SQL_PATTERN}' and btrim(coalesce(t.code,'')) in (${SENSITIVE_LOINC_SQL_LIST}))\n`
  + ` or coalesce(v.text_value,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}' or coalesce(v.unit,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'\n`
  + ` or coalesce(v.reference_range,'') ~* '${SENSITIVE_RANGE_SQL_PATTERN}'\n`
  + ` or coalesce(s.specimen_type,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'\n`
  + ' or t.code is null\n'
  + ` or v.abnormal_flag='critical_candidate'\n or earlier.held is not null) gated,\n earlier.held is not null earlier_held\n from (select r.id,`;
// The versions released before the last released one, read by the result's key: a release is what counts (never a revision
// that was not released, and whatever was entered in error since), an unreadable revision counts as held, and the text is
// judged as v's is.
const EARLIER = `\n left join lateral(select true held from lab.result_releases x\n`
  + ' left join lateral(select h.text_value,h.unit,h.reference_range,h.abnormal_flag from lab.result_revisions h\n'
  + ' where h.result_id=x.result_id and h.version=x.result_version\n'
  + ' and h.patient_id=x.patient_id and h.facility_id=x.facility_id limit 1) h on true\n'
  + ' where x.result_id=r.id and x.patient_id=r.patient_id and x.facility_id=r.facility_id and x.result_version<rel.result_version\n'
  + " and (h.abnormal_flag is null or h.abnormal_flag='critical_candidate'\n"
  + ` or coalesce(h.text_value,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}' or coalesce(h.unit,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'\n`
  + ` or coalesce(h.reference_range,'') ~* '${SENSITIVE_RANGE_SQL_PATTERN}') limit 1) earlier on true\n where not exists(`;
const LOINC_SHA256 = 'a775ca2c7186606ab7a30fded571d975c4ac9d3c060a92a1953c9d3aa53c677d';

describe('Lab result queries for the patient and the staff chat (A6)', () => {
  it('keeps the staff query exactly as ID-8b left it, with the correction reason', () => {
    expect(sha(STAFF_LAB_QUERY)).toBe(STAFF_LAB_QUERY_SHA256);
    expect(STAFF_LAB_QUERY).toContain("'correctionReason',v.correction_reason");
    expect(STAFF_LAB_QUERY).not.toContain(SENSITIVE_TEST_SQL_PATTERN);
  });

  it('uses the same sensitive test list as ehr-api (patient-evidence.query.spec.ts pins the same hash)', () => {
    expect(sha(SENSITIVE_TEST_SQL_PATTERN)).toBe('462002fa10ebb74694dae554046f709f05af809b83c538d63a08abfaabb72987');
    // The same list without its pregnancy words, for the reference range (Ola's call 2 for round 3).
    expect(sha(SENSITIVE_RANGE_SQL_PATTERN)).toBe('803cc245d7ed6f21f45e7622fecc8367953c5d4845f2beaf2c34aab3fa85b6e0');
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
    // "Hep A IgM" was here until Ola's third list (27 Nov 2026), which hides hepatitis A too.
    for (const name of ['Hepcidin', 'Heparin anti-Xa', 'CD8 count']) expect([name, re.test(name)]).toEqual([name, false]);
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

// 0165 (ORD-7): a facility's own lab test is ordered by its name only, so its name is all that can hide it from the
// patient. Ola's call as clinical owner (design note on #258, 26 Nov 2026): the HIV rapid-test kit names, and a dotted
// form of each initialism, made as ehr-api makes them (the same sha256 is pinned above and in ehr-api).
describe('0165: HIV rapid-test kits and dotted initialisms (S4)', () => {
  const re = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const DOTTED = SENSITIVE_TEST_INITIALISMS.map(letters => `${[...letters.toUpperCase()].join('.')}.`);
  const KITS = ['Determine', 'Determine HIV-1/2 Ag/Ab Combo', 'Uni-Gold', 'Unigold', 'Uni Gold Recombigen', 'Stat-Pak', 'StatPak',
    'Stat Pak', 'OraQuick', 'Ora-Quick', 'Ora Quick ADVANCE', 'Rapid test (Determine)'];

  it('makes the dotted form by the same rule as ehr-api', () => {
    expect(dottedInitialism('vdrl')).toBe('v[^a-z0-9]*d[^a-z0-9]*r[^a-z0-9]*l');
    expect(SENSITIVE_TEST_SQL_PATTERN).toContain('|h[^a-z0-9]*i[^a-z0-9]*v[0-9]*|');
    expect(DOTTED).toEqual(expect.arrayContaining(['R.V.S.', 'V.D.R.L.', 'H.C.V.', 'C.D.4.', 'H.I.V.', 'B.R.C.A.', 'H.P.V.']));
  });

  it.each([...DOTTED, 'R. V. S.', 'R.V.S', 'r.v.s.', 'V. D. R. L', 'C.D.4 count', 'C. D. 4', 'Retroviral screening (R.V.S.)', ...KITS])(
    'leaves out %j', (name) => {
      expect([name, re.test(name)]).toEqual([name, true]);
    });

  it('still shows a plain "Full blood count", and names near the new words', () => {
    for (const name of ['Full blood count', 'F.B.C.', 'Blood group determination', 'Predetermined panel', 'Gold standard culture',
      'Statin level', 'Oral glucose tolerance test', 'C.D.8 count', 'V.D.', 'Urine M/C/S']) {
      expect([name, re.test(name)]).toEqual([name, false]);
    }
  });

  it('the patient query holds them back by name, the staff query does not', () => {
    expect(PATIENT_SELF_LAB_QUERY).toContain(`\n (coalesce(t.name,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'\n`);
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain("'");
    expect(STAFF_LAB_QUERY).not.toContain('determine');
  });
});

// Ola's decision as clinical owner (#258, 26 Nov 2026), made the same way in ehr-api: an initialism's letters may be set
// apart by any marks or none, then digits may follow (since 27 Nov, digits only: see the next block); BRCA joins the
// initialisms; GAD counts only with its number; the kit names take any marks between their parts, and "Determine" may
// run on ("DetermineHIV").
describe('0165: any marks between the letters of an initialism, BRCA, numbered GAD and kit names (S4)', () => {
  const re = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const HIDDEN = ['H-I-V', 'h.i.v', 'H.I.V1', 'HIV1', 'C.D4', 'CD.4', 'C-D-4', 'C D 4', 'cd4 count', 'V-D-R-L', 'V.D.R.L.', 'R.V.S', 'R-V-S',
    'H.C.V', 'H-B-V', 'B.R.C.A.', 'BRCA1', 'G.A.D.-7', 'GAD-7', 'Uni.Gold', 'Uni  Gold', 'Uni\u2013Gold', 'UniGold', 'Stat.Pak', 'Stat-Pak',
    'Ora.Quick', 'OraQuick HIV self-test', 'DetermineHIV', 'Determine HIV 1/2', 'P.H.Q.-9'];
  const SHOWN = ['Full blood count', 'Haemoglobin', 'Malaria parasite', 'Urinalysis', 'Anti-GAD antibody',
    'GAD (glutamic acid decarboxylase) antibody', 'Fasting blood sugar', 'Stat dose', 'Gold standard culture', 'Statin level',
    'Liver function test', 'Electrolytes'];

  it('builds each initialism form by the same rule as ehr-api', () => {
    expect(initialismForm('rvs')).toBe('r[^a-z0-9]*v[^a-z0-9]*s[0-9]*');
    expect(initialismForm('hiv')).toBe('h[^a-z0-9]*i[^a-z0-9]*v[0-9]*');
    expect(SENSITIVE_TEST_INITIALISMS).toContain('brca');
    expect(SENSITIVE_TEST_INITIALISMS).not.toContain('gad');
    // Since Ola's call 3 for round 2 and its review the kit is a whole word, or run on into anything but the everyday
    // "determined", "determinedly" and "determines" (ehr-api's policy spec, its block on call 3); since her call 1 for
    // round 3, "Determined" before one of the kit's results or test words is the kit too, and since the review of round
    // 3 "result(s)" or the first test or line may come between, and "+", the kit's lines, Ag/Ab, Combo, TP, Early Detect,
    // finger prick, strip, cassette and 4th gen count.
    for (const fragment of ['g[^a-z0-9]*a[^a-z0-9]*d[^a-z0-9]*[27]',
      'determine(?:[a-ce-qt-z0-9][a-z0-9]*|r[a-z0-9]*|s[a-z0-9]+|d(?:[a-km-z0-9][a-z0-9]*|l(?:[a-xz0-9][a-z0-9]*|y[a-z0-9]+)?))?',
      'determined[^a-z0-9]*(?:(?:results?|(?:1st|first)[^a-z0-9]*(?:line|tests?))[^a-z0-9]*)?(?:non[^a-z0-9]*)?(?:reactive|n?r|ve)',
      'determined[^a-z0-9]*(?:(?:results?|(?:1st|first)[^a-z0-9]*(?:line|tests?))[^a-z0-9]*)?(?:(?:weak(?:ly)?|strong(?:ly)?)[^a-z0-9]*)?'
        + '(?:pos(?:itive)?|neg(?:ative)?|p|n|reactive|invalid|indeterminate|[+]|(?:faint|1|2|one|two)[^a-z0-9]*lines?)',
      'determined[^a-z0-9]*(?:1[^a-z0-9]*(?:2|&[^a-z0-9]*2)|i+[^a-z0-9]*i+|tests?|kits?|rdts?|rapid|screen[a-z]*|ag[^a-z0-9]*ab|combo|tp'
        + '|early[^a-z0-9]*detect|finger[^a-z0-9]*pricks?|strips?|cassettes?|(?:4th|fourth)[^a-z0-9]*gen[a-z]*)',
      'uni[^a-z0-9]*gold', 'stat[^a-z0-9]*pac?k', 'ora[^a-z0-9]*quick'])
      expect(SENSITIVE_TEST_SQL_PATTERN).toContain(`|${fragment}|`);
  });

  it('is the very same pattern string as ehr-api builds', () => {
    // ehr-api's policy needs nothing but node:crypto, so it can be loaded here as it is.
    const ehr: { SENSITIVE_TEST_SQL_PATTERN: string; SENSITIVE_RANGE_SQL_PATTERN: string; SENSITIVE_PREGNANCY_FRAGMENTS: readonly string[] } =
      jest.requireActual(join(__dirname, '../../../ehr-api/src/ehr/patient-records/patient-evidence.policy.ts'));
    expect(SENSITIVE_TEST_SQL_PATTERN).toBe(ehr.SENSITIVE_TEST_SQL_PATTERN);
    // And the reference range's string, from the same group of pregnancy words (Ola's call 2 for round 3).
    expect(SENSITIVE_PREGNANCY_FRAGMENTS).toEqual(ehr.SENSITIVE_PREGNANCY_FRAGMENTS);
    expect(SENSITIVE_RANGE_SQL_PATTERN).toBe(ehr.SENSITIVE_RANGE_SQL_PATTERN);
  });

  it.each(HIDDEN)('leaves out %j', (name) => {
    expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(SHOWN)('still shows %j', (name) => {
    expect([name, re.test(name)]).toEqual([name, false]);
  });
});

// Ola's decision as clinical owner (#258, 27 Nov 2026), made the same way in ehr-api: fewer false positives, and the
// names and spellings that were missed. A set-apart initialism takes digits only ("H.I.V1"), so "Hb value" is no longer
// read as H-B-V; GAD counts only as GAD-2 or GAD-7. The pattern string is ehr-api's (checked above).
describe('0165: fewer false positives, and the missing names and spellings (S4)', () => {
  const re = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  // Each name is written with a space, a dot, a hyphen, an en dash, a slash and nothing between its parts.
  const SEPARATORS = [' ', '.', '-', '–', '/', ''];
  const PARTS = [['H', 'I', 'V1'], ['C', 'D', '4 count'], ['CD', '4 count'], ['GAD', '7'], ['G', 'A', 'D', '2'], ['Viral', 'load'],
    ['CA', '125'], ['CA', '19', '9'], ['CA', '15', '3'], ['CA', '72', '4'], ['Hep', 'B'], ['Hep', 'C'], ['Hep', 'Bs', 'Ag'], ['HBs', 'Ag'],
    ['Anti', 'HBc'], ['HBc', 'Ab'], ['HBs', 'Ab'], ['Anti', 'HBs'], ['HBe', 'Ab'], ['Anti', 'HBe'], ['HBc', 'IgM'], ['HBc', 'Ag'],
    ['Prostate', 'specific antigen'], ['Tumour', 'marker'], ['Tumor', 'markers'], ['Hb', 'electrophoresis'], ['Haemoglobin', 'electrophoresis'],
    ['Human', 'immuno', 'deficiency virus'], ['Cancer', 'antigen 125'], ['Pap', 'smear'], ['PHQ', '9'], ['T', 'pallidum'],
    ['FTA', 'ABS'], ['CT', 'NG'], ['H', 'P', 'V16'], ['ER', 'PR'], ['HER', '2'], ['Frozen', 'section'], ['Alpha', 'foeto', 'proteins'],
    ['Carcino', 'embryonic antigen'], ['Sickle', 'cell', 'test'], ['Sickling', 'test'], ['Sickle', 'screening'], ['Hb', 'S', 'solubility'],
    ['Hgb', 'electrophoresis'], ['Hb', 'typing'], ['Double', 'check', 'gold'], ['Stat', 'pack'], ['Pre', 'marital screening'],
    ['Ante', 'natal', 'profile'], ['Ante', 'natal', 'screening'], ['ANC', 'panel'], ['Booking', 'bloods'], ['Retro', 'viral screening'],
    ['Drugs', 'of', 'abuse'], ['Drug', 'screen'], ['Urine', 'drug screen']];
  const NAMES = ['H.I.V1', 'C.D.4 count', 'GAD-2', 'GAD-7', 'G.A.D.-7', 'TPPA', 'FTA-ABS', 'CT/NG', 'HPV', 'HPV DNA test', 'H.P.V.', 'FNA',
    'FNAC', 'IHC', 'ER/PR', 'HER2', 'HER-2/neu', 'Frozen sections', 'CA 72-4', 'Sickle cell screen', 'EID', 'EID (DBS)', 'Recency test',
    'Double Check Gold', 'INSTI HIV-1/2', 'StatPack', 'Premarital screening', 'Antenatal panel', 'ANC profile', 'Booking blood',
    'Syph', 'Syphyllis', 'Gonorhoea', 'Chlamidia', 'Tricomonas', 'Preg test', 'Pregancy test', 'Pregnacy test', 'Hepatits B',
    'Retro-viral', 'AntiHIV', 'RapidHIV', 'AntiHCV', 'RapidHCV', 'BetahCG', 'bhCG', 'UrinehCG', 'SerumhCG', 'fPSA', 'tPSA', 'UnigoldHIV',
    'StatpakHIV', 'OraquickHIV', 'DetermineHIV', 'STIs', 'STDs', 'VLs', 'PSAs', 'VDRLs', 'Drug of abuse screen', 'Urine drugs',
    'Paternity test'];
  // "Pregabalin" is a medicine: lab-api reads test names only, and ehr-api's medicine list is unchanged.
  const SHOWN = ['Hb (venous)', 'Hb value', 'Hb vs PCV', 'HC volume', 'HS vWF', 'GAD65 antibody', 'GAD65', 'GAD-65', 'Anti-GAD65 antibody',
    'GAD', 'Anti-GAD antibody', 'Full blood count', 'Haemoglobin', 'Liver function test', 'Hepatic function panel', 'Electrolytes',
    'Fasting blood sugar', 'Malaria parasite', 'Urinalysis', 'Stool microscopy', 'Widal', 'ESR', 'PCV', 'HbA1c', 'Lipid profile',
    'Blood group', 'G6PD', 'CRP', 'Archive copy', 'Stat dose', 'Gold standard culture', 'Statin level', 'Erythrocyte count',
    'Thyroid function',
    // Ola accepted that this one is shown: letters after a set-apart initialism are not read.
    'C.D4count'];

  it('builds the forms as decided: digits only after a set-apart initialism, any marks between the parts of a name', () => {
    expect(initialismForm('hbv')).toBe('h[^a-z0-9]*b[^a-z0-9]*v[0-9]*');
    expect(SENSITIVE_TEST_INITIALISMS).toContain('hpv');
    for (const fragment of ['(?:anti|rapid)?hiv[a-z0-9]*', '(?:unigold|statpak|oraquick|determine)hiv[a-z0-9]*', 'cd[^a-z0-9]*4(?:[a-z][a-z0-9]*)?',
      'hbv[a-z]*', '(?:anti|rapid)?hcv[a-z]*', 'hsv[a-z0-9]*', 'hpv[a-z0-9]*', 'gad[^a-z0-9]*[27]', 'syph[a-z]*', 'hepatit[a-z]*',
      '(?:beta|b|urine|serum)?hcgs?', '[ft]?psas?', 'stis?', 'stds?', 'vls?', 'h[^a-z0-9]*p[^a-z0-9]*v[0-9]*', 'preg', 'pregnan[a-z]*'])
      // Each is a whole alternative of the list (the first follows its opening "(?:").
      expect([fragment, `|${SENSITIVE_TEST_SQL_PATTERN.slice('(^|[^a-z0-9])(?:'.length)}`.includes(`|${fragment}|`)]).toEqual([fragment, true]);
    // No narrow separator class is left but TP-PA's (narrowed on purpose since: see the next block), and nothing hides
    // every word that ends in "hiv" ("Archive").
    // Since Ola's calls for round 2, the one-letter typos of hepatitis put one bounded letter after "hepat" ('[a-z]' or
    // '[a-z]?'), never an open run of letters that would hide "Hepatic".
    // Kogboogun takes spaces and hyphens between its letters, by Ola's call 4 for round 3 (split by a space or hyphen);
    // '[^a-z0-9]*' there would also match its accented letters and marks, so a run of them could be read many ways.
    expect(SENSITIVE_TEST_SQL_PATTERN.replace('|tp[ .-]?pa|', '|').replace(`|${KOGBOOGUN}|`, '|'))
      .not.toMatch(/\[ [.-]*\]|\[a-z\]\*hiv|hepat\[[^\]]*\][*+]/);
    expect(SENSITIVE_TEST_SQL_PATTERN).toContain(`|${KOGBOOGUN}|`);
    // 0182: the name is read in the patient query's gate (a gated result is read only while marked discussed).
    expect(PATIENT_SELF_LAB_QUERY).toContain(`\n (coalesce(t.name,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'\n`);
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain("'");
  });

  it.each(PARTS.map(parts => [parts.join(' '), parts] as const))('%j is hidden with any separator between its parts', (_name, parts) => {
    for (const name of SEPARATORS.map(separator => parts.join(separator))) expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(NAMES)('%j is hidden', (name) => {
    expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(SHOWN)('%j is shown', (name) => {
    expect([name, re.test(name)]).toEqual([name, false]);
  });
});

// Ola's second decision as clinical owner (#258, 27 Nov 2026), made the same way in ehr-api: every name of a national
// lab test that the list hides by one of its names is hidden too (the walk below), then more names, and fewer false
// positives ("Chlamydophila", "TP & PA", "Pregnenolone"). The pattern string is ehr-api's (checked above).
describe('0165: every name of the sensitive national tests, more names, fewer false positives (S4)', () => {
  const re = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  // The national tests the list hides, each with all its names (code list c68ef594 and seed eff9ba67), kept in ehr-api.
  const national: { items: { id: string; names: string[] }[] } = JSON.parse(
    readFileSync(join(__dirname, '../../../ehr-api/test/fixtures/national-sensitive-lab-tests.json'), 'utf8'));
  // Each name is written with a space, a dot, a hyphen, an en dash, a slash and nothing between its parts.
  const SEPARATORS = [' ', '.', '-', '–', '/', ''];
  const PARTS = [
    // 2: alpha feto, foeto or foto protein; HBe Ag; HBs set apart; Australia antigen.
    ['Alpha', 'feto', 'protein'], ['Alpha', 'foeto', 'protein'], ['Alpha', 'foto', 'proteins'], ['HBe', 'Ag'], ['Hb', 's', 'Ag'],
    ['Australia', 'antigen'],
    // 3: genotype tests.
    ['Hb', 'variant analysis'], ['Haemoglobin', 'variants'], ['Hemoglobin', 'variant'], ['Hb', 'HPLC'], ['Hgb', 'HPLC'],
    ['Haemoglobinopathy', 'screen'], ['Hemoglobinopathy', 'screening'], ['Sickling', 'prep'], ['Sickling', 'test'], ['Sickle', 'cell', 'status'],
    ['Sickle', 'cell', 'test'], ['Hb', 'S', 'solubility test'], ['Sickle', 'solubility test'], ['Haemoglobin', 'pattern'],
    // 4: STI and HIV.
    ['NG', 'CT'], ['GC', 'CT'], ['CT', 'GC'], ['GC', 'culture'], ['C', 'trachomatis'], ['T', 'vaginalis'], ['Human', 'papilloma', 'virus'],
    ['Human', 'papillomavirus'], ['VD', 'screen'], ['Infant', 'DNA', 'PCR'], ['DBS', 'PCR'], ['p24', 'antigen'], ['Western', 'blot'],
    ['LAg', 'avidity'], ['Retro', 'screening'], ['Retro', 'test'], ['Viral', 'lod'], ['Cr', 'Ag'], ['TB', 'LAM'], ['LF', 'LAM'],
    ['T', 'helper cell count'], ['R', 'V', 'S', 'T'], ['P', 'M', 'T', 'C', 'T'],
    // 5: hepatitis A, D and E.
    ['Hep', 'D'], ['Hep', 'E'], ['Anti', 'HAV'], ['Anti', 'HDV'], ['Anti', 'HEV'],
    // 6: pregnancy screening and panels.
    ['Triple', 'test'], ['Quad', 'screen'], ['Quadruple', 'screen'], ['PAPP', 'A'], ['Booking', 'investigations'], ['Pre', 'natal', 'screening'],
    ['Ante', 'natal', 'booking'], ['Obstetric', 'panel'], ['ANC', 'tests'],
    // 7: cancer.
    ['Fine', 'needle', 'aspiration'], ['Oestrogen', 'receptor'], ['Estrogen', 'receptor'], ['Progesterone', 'receptor'],
    ['Hormone', 'receptor', 'status'], ['ER', 'status'], ['HER2', 'neu'], ['Ki', '67'], ['CA', '27', '29'], ['Bone', 'marrow', 'aspirate'],
    ['BCR', 'ABL'], ['Bence', 'Jones'], ['Cell', 'block'], ['VIA', 'screen'], ['Cervical', 'screening'],
    ['Cervical', 'smear'], ['Cancer', 'screening'], ['Malignancy', 'screen'], ['Immuno', 'histochemistry'], ['Cyto', 'stain'],
    // Flow cytometry, a VIA test and a wet mount or prep alone left this list in Ola's third list (the next block).
    // 8: mental health and drug tests.
    ['Depression', 'screening'], ['Anxiety', 'screen'], ['Mental', 'status exam'], ['Toxicology', 'screen'], ['Tox', 'screen'],
    ['Urine', 'toxicology'], ['Drug', 'abuse', 'screen'], ['Drug', 'abuse', 'panel'], ['THC', 'test'], ['Cannabis', 'screen'],
    ['Opiates', 'test'], ['Cocaine', 'screen'], ['Amphetamine', 'test'], ['Benzodiazepine', 'screen']];
  // A word between, or a word that must stand apart: any marks, but not run together.
  const MARKS = [' ', '.', '-', '–', '/', ' - '];
  const WORDS_APART = [['ANC', 'booking', 'profile'], ['Antenatal', 'care', 'profile'], ['Antenatal', 'care', 'panel'],
    ['Booking', 'blood', 'tests'], ['Prenatal', 'screening', 'panel'], ['Hb', 'S', 'by', 'solubility'], ['Cryptococcal', 'antigen'],
    ['Cryptococcus', 'sp', 'Ag']];
  const NAMES = ['Sickledex', 'Sickling', 'Hemoglobin S [Presence] in Blood by Solubility test', 'Venereal', 'Venereal disease', 'V.D. screen',
    'Siphilis', 'Sifilis', 'Syfilis', 'Syphilis', 'H1V', 'HlV', 'H1V 1/2', 'HlV test', 'RVST', 'R.V.S.T.', 'DBS', 'CrAg', 'PMTCT', 'PMTCT test',
    'P.M.T.C.T.', 'HIV p24 Ag', 'LAg-avidity EIA', 'C. trachomatis', 'Ctrachomatis', 'T. vaginalis', 'Hepititis', 'Heptitis', 'Hepatatis',
    'Hepititis B', 'HAV', 'HEV', 'HDV', 'AntiHAV', 'anti-HEV IgM', 'HAV IgM', 'HDV Ag', 'HAVAb', 'Preg', 'Preg test', 'Pregnancy test',
    'Pregancy test', 'Prenancy test', 'Pragnancy test', 'Pregnacy test', 'Pregnency test', 'Serum PT', 'NIPT', 'Quad test', 'PAPPA',
    'ANC booking profile', 'Antenatal booking', 'Antenatal tests', 'Antenatal investigations', 'Antenatal labs', 'ANC screening',
    'ANC investigations', 'ANC labs', 'Booking tests', 'Booking labs', 'Booking profile', 'Prenatal panel', 'Prenatal profile',
    'Obstetric profile', 'Immunohistochemistry', 'Fine needle aspirate', 'Hormone receptor status', 'ER/PR status', 'HER2neu', 'HER-2/neu',
    'Ki-67', 'CA 27.29', 'CA 27-29', 'Cytopathology', 'Bone marrow aspiration and trephine', 'BMA', 'BCR-ABL1', 'Bence Jones protein', 'LBC',
    'VIA screening', 'Cervix smear', 'TORCH', 'TORCH screen', 'EPDS', 'HADS', 'Mental status examination', 'UDS', 'DOA', 'DOA panel',
    'Opiate test', 'Benzodiazepines test', 'Chlamydia', 'Chlamydia trachomatis', 'Chlamidia', 'TP-PA', 'TP PA', 'TP.PA', 'TPPA',
    'Lipoarabinomannan test', 'Cryptococcal antigen test'];
  // Ola's list of names that must be shown, and names near the new words. The shown lists of the last two decisions
  // are in the two blocks above.
  const SHOWN = ['Pregnenolone', '17-OH pregnenolone', 'Pregabalin level', 'Chlamydophila pneumoniae serology', 'TP & PA', 'TP/PA',
    'Hepatic function panel', 'Liver function test', 'Total protein', 'Prothrombin time', 'Archive copy', 'Solubility test', 'VIA', 'INR',
    'International normalised ratio', 'Ancestry panel', 'Thyroid stimulating hormone receptor antibody', 'Toxoplasma IgG avidity',
    'Gardnerella vaginalis', 'Hepatic', 'Hb sample'];

  // The four ambiguous names Ola's third list shows (27 Nov 2026), as in ehr-api: "PT", which every clinician reads as
  // prothrombin time (the code list should drop it from LAB-0080; Ola asks for that separately), and LAB-0139's "Wet
  // mount", "Wet prep" and "Saline wet mount", which do not say the sample is vaginal.
  it('walks the national list: no name of a sensitive national test is shown, but the four ambiguous names', () => {
    expect(national.items.length).toBeGreaterThanOrEqual(33);
    expect(national.items.flatMap(item => item.names.filter(name => !re.test(name)).map(name => `${item.id} ${name}`)))
      .toEqual(['LAB-0080 PT', 'LAB-0139 Wet mount', 'LAB-0139 Wet prep', 'LAB-0139 Saline wet mount']);
  });

  it('hides "Serum PT", a name of the national serum pregnancy test; "PT" alone is shown (the next block)', () => {
    expect(['Serum PT', 'Urine PT'].map(name => re.test(name))).toEqual([true, true]);
    expect(['PT', 'Prothrombin time (PT)', 'PT/INR', 'Prothrombin time', 'INR', 'International normalised ratio'].map(name => re.test(name)))
      .toEqual([false, false, false, false, false, false]);
  });

  it('builds the pattern as decided, and the patient query carries it', () => {
    const fragments = `|${SENSITIVE_TEST_SQL_PATTERN.slice('(^|[^a-z0-9])(?:'.length, -')($|[^a-z0-9])'.length)}|`;
    for (const fragment of ['chlam(?!ydophila)[a-z]*', 'tp[ .-]?pa', 'alpha[^a-z0-9]*fo?e?to[^a-z0-9]*proteins?', 'hbe[^a-z0-9]*ag',
      'hb[^a-z0-9]*s[^a-z0-9]*ag', 'hep[a-z]{0,3}t[aiy]t[aiy]s', 'syph[a-z]*', 's[iy][pf]h?[iy]l[a-z]*', 'vener[a-z]*', 'cr[^a-z0-9]*ags?',
      'preg', 'pregnan[a-z]*', 'pr[ae]g?n?[ae]n?cy[a-z]*', 'r[^a-z0-9]*v[^a-z0-9]*s[^a-z0-9]*t[0-9]*',
      'p[^a-z0-9]*m[^a-z0-9]*t[^a-z0-9]*c[^a-z0-9]*t[0-9]*'])
      expect([fragment, fragments.includes(`|${fragment}|`)]).toEqual([fragment, true]);
    // 'preg[a-z]*' and the plain 'chlam[a-z]*' are gone, and the only look-ahead is the one for Chlamydophila.
    expect([fragments.includes('|preg[a-z]*|'), fragments.includes('|chlam[a-z]*|')]).toEqual([false, false]);
    expect(SENSITIVE_TEST_SQL_PATTERN.match(/\(\?[^:]/g)).toEqual(['(?!']);
    expect(SENSITIVE_TEST_INITIALISMS).toEqual(expect.arrayContaining(['rvst', 'pmtct']));
    expect(PATIENT_SELF_LAB_QUERY).toContain(`\n (coalesce(t.name,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'\n`);
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain("'");
  });

  it.each(PARTS.map(parts => [parts.join(' '), parts] as const))('%j is hidden with any separator between its parts', (_name, parts) => {
    for (const name of SEPARATORS.map(separator => parts.join(separator))) expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(WORDS_APART.map(parts => [parts.join(' '), parts] as const))('%j is hidden with any marks between its words', (_name, parts) => {
    for (const name of MARKS.map(separator => parts.join(separator))) expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(NAMES)('%j is hidden', (name) => {
    expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(SHOWN)('%j is shown', (name) => {
    expect([name, re.test(name)]).toEqual([name, false]);
  });
});

// Ola's third decision as clinical owner (#258, 27 Nov 2026), made the same way in ehr-api (whose spec has the full
// lists, diagnoses and medicines): no common routine test is hidden by mistake ("PT", a wet mount that is not vaginal,
// a glucose "via test strip", flow cytometry), and the remaining clear misses are hidden. The pattern string is
// ehr-api's (checked above).
describe('0165: no routine tests hidden, the remaining clear misses (S4)', () => {
  const re = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  // Each name is written with a space, a dot, a hyphen, an en dash, a slash and nothing between its parts.
  const SEPARATORS = [' ', '.', '-', '–', '/', ''];
  const PARTS = [['Serum', 'PT'], ['Urine', 'PT'], ['Vaginal', 'wet', 'mount'], ['HVS', 'wet', 'prep'], ['High', 'vaginal', 'swab', 'wet', 'mount'],
    ['HVS', 'saline', 'wet', 'prep'], ['VIA', 'VILI'], ['VIA', 'screening'], ['Immuno', 'phenotyping'], ['Paps', 'smear'], ['Paps', 'test'],
    ['Alere', 'LAM'], ['Urine', 'LAM'], ['Crypto', 'Ag'], ['Crypto', 'antigen'], ['CSF', 'crypto'], ['India', 'ink'], ['Hep', 'A'],
    ['Hep', 'A IgM'], ['BM', 'aspirate'], ['Bone', 'marrow', 'trephine'], ['PrEP', 'labs'], ['PrEP', 'screening'], ['PrEP', 'monitoring'],
    ['PrEP', 'baseline'], ['ART', 'monitoring'], ['ART', 'labs'], ['HE', '4'], ['Cyfra', '21', '1'], ['SCC', 'Ag'], ['CA', '242'],
    ['Chromogranin', 'A'], ['Leukaemia', 'panel'], ['Lymphoma', 'panel'], ['Free', 'light', 'chains'], ['Lithium', 'level'],
    ['Lithium', 'assay'], ['Clozapine', 'level'], ['Maternity', 'test'], ['Sibling', 'DNA'], ['DNA', 'kinship test'], ['Sexual', 'assault'],
    ['Rape', 'kit'], ['Forensic', 'swabs']];
  // Words that must stand apart: any marks, but not run together.
  const MARKS = [' ', '.', '-', '–', '/', ' - '];
  const WORDS_APART = [['HVS', 'for', 'wet', 'prep'], ['Wet', 'mount', 'HVS'], ['Wet', 'prep', 'of', 'high', 'vaginal', 'swab'],
    ['CSF', 'India', 'ink'], ['ART', 'baseline', 'labs']];
  const NAMES = ['Serum PT', 'Wet mount (HVS)', 'TV wet mount', 'Wet prep for TV', 'VIA/VILI', 'VILI', 'Paps smear', 'PAPS smear', 'PAPs', "Pap's smear", 'LAM', 'Urine LAM',
    'AlereLAM', 'Serum crypto Ag', 'CSF crypto', 'India ink', 'India ink stain', 'India ink for Cryptococcus', 'CSF India ink', 'Hep A',
    'Hep A IgM', 'Hep A screen', 'Clamydia', 'BJP', 'BM aspirate', 'Bone marrow trephine', 'PrEP labs', 'ART monitoring', 'HTS', 'VCT',
    'PITC', 'HE4', 'ROMA', 'NSE', 'Cyfra 21-1', 'SCC antigen', 'CA 242', 'Chromogranin A', 'Immunophenotyping', 'Leukemia panel',
    'Lymphoma panel', 'Free light chains', 'Lithium level', 'Clozapine', 'Maternity test', 'Sibling DNA', 'DNA relationship test',
    'Kinship test', 'Sexual assault', 'Rape kit', 'Forensic swab'];
  const SHOWN = ['PT', 'PT/INR', 'PT/APTT', 'PT & APTT', 'Clotting screen: PT, APTT', 'Coagulation profile (PT, APTT, INR)',
    'Prothrombin time (PT)', 'PT ratio', 'Wet mount', 'Wet prep', 'Saline wet mount', 'Stool wet mount', 'Stool wet prep', 'Urine wet mount',
    'KOH wet mount', 'KOH wet prep', 'Skin scraping KOH wet mount', 'Skin wet mount', 'Semen wet preparation', 'KOH prep', 'VIA', 'VIA test',
    'Glucose via test strip', 'Malaria via test kit', 'Reticulocyte count by flow cytometry', 'Flow cytometry', 'Lyme serology',
    'Beta-2 microglobulin', 'TB LAMP', 'Cryptosporidium antigen', 'Hepcidin', 'Bone marrow', 'Ribavirin level',
    'Isoniazid level'];
  // "Serum lithium" was in SHOWN until Ola's fourth list (27 Nov 2026), which hides a serum lithium level (the next block).

  it('builds the pattern as decided, and the patient query carries it', () => {
    const fragments = `|${SENSITIVE_TEST_SQL_PATTERN.slice('(^|[^a-z0-9])(?:'.length, -')($|[^a-z0-9])'.length)}|`;
    for (const fragment of ['pt', 'wet[^a-z0-9]*(?:mount|prep)[a-z]*', 'flow[^a-z0-9]*cytometr[a-z]*', 'via[^a-z0-9]*(?:tests?|screen[a-z]*)'])
      expect([fragment, fragments.includes(`|${fragment}|`)]).toEqual([fragment, false]);
    // "Paps" alone is 'paps' since Ola's fifth list (27 Nov 2026), and "Pap" alone is back (the last block).
    for (const fragment of ['lam', 'paps', 'vili', 'india[^a-z0-9]*ink', 'hep[^a-z0-9]*[abcde](?:[^a-z0-9]*[sec])?(?:[^a-z0-9]*a[gb])?'])
      expect([fragment, fragments.includes(`|${fragment}|`)]).toEqual([fragment, true]);
    expect(PATIENT_SELF_LAB_QUERY).toContain(`\n (coalesce(t.name,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'\n`);
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain("'");
  });

  it.each(PARTS.map(parts => [parts.join(' '), parts] as const))('%j is hidden with any separator between its parts', (_name, parts) => {
    for (const name of SEPARATORS.map(separator => parts.join(separator))) expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(WORDS_APART.map(parts => [parts.join(' '), parts] as const))('%j is hidden with any marks between its words', (_name, parts) => {
    for (const name of MARKS.map(separator => parts.join(separator))) expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(NAMES)('%j is hidden', (name) => {
    expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(SHOWN)('%j is shown', (name) => {
    expect([name, re.test(name)]).toEqual([name, false]);
  });
});

// Ola's fourth decision as clinical owner (#258, 27 Nov 2026), made the same way in ehr-api (whose spec also has the
// diagnoses and medicines): "Pap" and "Paps" alone stay hidden as test names, and the last clear misses among tests are
// hidden. The pattern string is ehr-api's (checked above).
describe('0165: PID and PAPS shown, obstetric spellings back, the last clear misses (S4)', () => {
  const re = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  // Each name is written with a space, a dot, a hyphen, an en dash, a slash and nothing between its parts.
  const SEPARATORS = [' ', '.', '-', '–', '/', ''];
  const PARTS = [['Paps', 'smear'], ['PAPS', 'smear'], ['Paps', 'test'], ['Papanicolaou', 'smear'], ['Sexual', 'abuse'], ['Sexual', 'violence'],
    ['S', 'G', 'B', 'V'], ['G', 'B', 'V'], ['Urethral', 'swab'], ['G', 'N', 'I', 'D'], ['Clamidia', 'trachomatis'],
    ['Lithium', 'serum'], ['Lithium', 'plasma'], ['Lithium', 'level'], ['Lithium', 'moles'],
    ['Visual', 'inspection', 'with', 'acetic', 'acid'], ['Visual', 'inspection', 'with', 'Lugol', 'iodine'], ['Neuron', 'specific', 'enolase'],
    ['Squamous', 'cell', 'carcinoma', 'antigen'], ['Cytokeratin', '19', 'fragment'], ['Free', 'kappa'], ['Free', 'lambda'],
    ['Leukaemia', 'screen'], ['Lymphoma', 'screen'], ['Maternity', 'DNA'], ['ART', 'baseline', 'tests'], ['PEP', 'baseline']];
  // Words that must stand apart: any marks, but not run together.
  const MARKS = [' ', '.', '-', '–', '/', ' - '];
  const WORDS_APART = [['Gram', 'stain', 'for', 'GNID'], ['Child', 'sexual', 'abuse'], ['Alleged', 'rape'], ['Free', 'kappa', 'lambda', 'ratio']];
  const NAMES = ['PAPs', 'Paps', 'Pap', "Pap's", 'Papanicolaou', 'Rape', 'Raped', 'Rapes', 'Defilement', 'SGBV', 'GBV', 'Urethral swab M/C/S',
    'GNID', 'Clamidia', 'Lithium [Moles/volume] in Serum or Plasma', 'Serum lithium level', "Visual inspection with Lugol's iodine",
    'Neuron-specific enolase', 'Free kappa/lambda ratio', 'BMAT', 'BMB', 'Maternity DNA test', 'ART baseline labs', 'PEP baseline tests'];
  const SHOWN = ['Grape juice', 'Rapeseed oil', 'Skin scrape', 'Lithium heparin', 'Lithium heparin tube', 'Lithium', 'Culture and sensitivity (C/S)',
    'Urine M/C/S', 'C/S', 'Kappa', 'Free T4', 'Visual acuity', 'Squamous epithelial cells', 'Maternity', 'PEP', 'Gram stain', 'Nasal swab', 'PID',
    'Paraprotein', 'G6PD'];
  // Serum, plasma or blood lithium left the list in Ola's fifth list (27 Nov 2026): they read the lithium heparin tube as
  // a lithium test, so "Serum lithium" is shown (the last block). Its fragments are checked here as they now stand.

  it('builds the pattern as decided: "paps" is a test word, the new fragments are whole alternatives, no "[a-z]*" before a short stem', () => {
    const fragments = `|${SENSITIVE_TEST_SQL_PATTERN.slice('(^|[^a-z0-9])(?:'.length, -')($|[^a-z0-9])'.length)}|`;
    for (const fragment of ['paps', 'papanicolaou[a-z]*', 'clam[iy]d[a-z]*', 'rape[sd]?', 'sexual[^a-z0-9]*(?:assaults?|abuse|violence)',
      initialismForm('gbv'), initialismForm('sgbv'), initialismForm('gnid')])
      expect([fragment, fragments.includes(`|${fragment}|`)]).toEqual([fragment, true]);
    for (const fragment of ['clamyd[a-z]*', 'sexual[^a-z0-9]*assault', 'lithium[^a-z0-9]*(?:levels?|assay)', '(?:serum|plasma|blood)[^a-z0-9]*lithium'])
      expect([fragment, fragments.includes(`|${fragment}|`)]).toEqual([fragment, false]);
    expect(SENSITIVE_TEST_SQL_PATTERN.indexOf('|paps|')).toBeGreaterThan(SENSITIVE_TEST_SQL_PATTERN.indexOf(`|${initialismForm('pmtct')}|`));
    // Where a word can start (a fragment, a group or an alternative, or after a mark), '[a-z]*' never comes before a
    // stem of six letters or fewer.
    expect(fragments.match(/(?:\||\(\?:|\[\^a-z0-9\][*+?]?)\[a-z\]\*[a-z]{0,6}(?![a-z])/g)).toBeNull();
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain("'");
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain('\\');
  });

  it.each(PARTS.map(parts => [parts.join(' '), parts] as const))('%j is hidden with any separator between its parts', (_name, parts) => {
    for (const name of SEPARATORS.map(separator => parts.join(separator))) expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(WORDS_APART.map(parts => [parts.join(' '), parts] as const))('%j is hidden with any marks between its words', (_name, parts) => {
    for (const name of MARKS.map(separator => parts.join(separator))) expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(NAMES)('%j is hidden', (name) => {
    expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(SHOWN)('%j is shown', (name) => {
    expect([name, re.test(name)]).toEqual([name, false]);
  });
});

// Ola's fifth decision as clinical owner (#258, 27 Nov 2026), made the same way in ehr-api (whose spec also has the
// diagnoses and medicines): the lithium heparin tube is shown again, "Pap" alone is shared again, and the likely
// misses among tests are hidden. The pattern string is ehr-api's (checked above).
describe("0165: round 5's false positives out, the likely misses in (S4)", () => {
  const re = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  // Each name is written with a space, a dot, a hyphen, an en dash, a slash and nothing between its parts.
  const SEPARATORS = [' ', '.', '-', '–', '/', ''];
  const PARTS = [['Lithium', 'level'], ['Lithium', 'levels'], ['Lithium', 'assay'], ['Lithium', 'concentration'], ['Lithium', 'moles'],
    ['Lithium', 'serum'], ['Lithium', 'plasma'], ['Lithium', 'carbonate', 'level'], ['Li', 'level'], ['Serum', 'Li'],
    ['Visual', 'inspection', 'with', 'Lugol', 'iodine'], ['Visual', 'inspection', 'with', 'Lugols', 'iodine'], ['Sexually', 'assaulted'],
    ['Sexually', 'abused'], ['Sexual', 'assaults'], ['Assault', 'sexual'], ['Indecent', 'assault'], ['Unlawful', 'carnal', 'knowledge'],
    ['Gender', 'based', 'violence'], ['Intimate', 'partner', 'violence'], ['Domestic', 'violence'], ['Semen', 'detection'],
    ['Urethral', 'discharge'], ['Urethral', 'smear'], ['Kappa', 'lambda', 'ratio'], ['Thin', 'Prep'], ['Sure', 'Path'], ['Immuno', 'fixation'],
    ['TV', 'antigen'], ['TV', 'Ag'], ['HAART', 'monitoring'], ['PEP', 'labs'], ['PEP', 'baseline'], ['ART', 'baseline'], ['ART', 'baseline', 'tests']];
  // Words that must stand apart: any marks, but not run together.
  const MARKS = [' ', '.', '-', '–', '/', ' - '];
  const WORDS_APART = [['Urethral', 'discharge', 'M/C/S'], ['Urethral', 'smear', 'for', 'Gram', 'stain'],
    ['Visual', 'inspection', 'with', "Lugol's", 'iodine'], ['Lithium', 'carbonate', 'levels'], ['Assault', '(sexual)'], ['Sexual', 'and', 'gender', 'based', 'violence'], ['Victim', 'of', 'domestic', 'violence'],
    ['HAART', 'monitoring', 'labs'], ['PEP', 'baseline', 'labs'], ['ART', 'baseline', 'bloods'], ['Abnormal', 'Pap'], ['Pap:', 'ASCUS']];
  const NAMES = ['Pap', "Pap's", 'PAP', 'Abnormal Pap', 'Pap: ASCUS', 'Paps', 'PAPs', 'Lithium (serum)', 'Lithium (plasma)', 'Lithium, serum',
    'Lithium [Moles/volume] in Serum or Plasma', 'Serum lithium level', 'Lithium concentration', 'Lithium carbonate level', 'Li level', 'Li-level',
    'Serum Li', 'Defiled', 'Defilement', 'Sodomy', 'Incest', 'Molestation', 'Molested', 'DSH', 'MDD', 'ThinPrep', 'ThinPrep Pap test', 'SurePath',
    'VIAA', 'Colposcopy', 'Klamydia', 'Klamydia trachomatis', 'SPEP', 'Immunofixation', 'Serum immunofixation', 'Urethral discharge M/C/S',
    'Kappa/lambda ratio', 'TVAg', 'TV Ag', 'HAART monitoring', 'PEP labs', 'ART baseline', 'Semen detection test'];
  // The lithium heparin tube is shown; "Serum lithium" and "Lithium" alone are misses Ola accepts. Ola's other names,
  // and names near the new words.
  const SHOWN = ['Plasma (lithium heparin)', 'Blood - Lithium Heparin', 'Ammonia (plasma, lithium heparin)', 'Troponin I (plasma lithium heparin)',
    'Electrolytes [Plasma Lithium-Heparin]', 'Serum lithium', 'Lithium', 'Lithium heparin', 'Plasma lithium heparin', 'Serum (lithium heparin)',
    'Serum lipase', 'Li', 'CAP (community-acquired pneumonia)', 'METs 5', 'MVA (motor vehicle accident)', 'Culture and sensitivity (C/S)', 'PET scan',
    'CCM review', 'C/S', 'Kappa', 'Thin film', 'KOH prep', 'Semen analysis', 'TV', 'PEP', 'ART', 'HAART', 'Papain', 'Grape juice', 'Assault'];

  it('builds the pattern as decided: "pap" shared, "paps" a test word, the new fragments whole alternatives, no serum lithium', () => {
    const fragments = `|${SENSITIVE_TEST_SQL_PATTERN.slice('(^|[^a-z0-9])(?:'.length, -')($|[^a-z0-9])'.length)}|`;
    for (const fragment of ['pap', 'paps', 'lithium[^a-z0-9]*(?:serum|plasma|levels?|assay|concentrations?|moles)',
      'lithium[^a-z0-9]*carbonate[^a-z0-9]*levels?', 'li[^a-z0-9]*levels?', 'serum[^a-z0-9]*li', 'klamyd[a-z]*',
      'urethral[^a-z0-9]*(?:discharges?|smears?)', 'tv[^a-z0-9]*(?:antigen|ag)', 'viaa', 'colposcop[a-z]*', 'thin[^a-z0-9]*prep',
      'sure[^a-z0-9]*path', 'kappa[^a-z0-9]*lambda[^a-z0-9]*ratios?', 'spep', 'immuno[^a-z0-9]*fixation', 'haart[^a-z0-9]*monitoring',
      'pep[^a-z0-9]*(?:labs?|baseline)', 'defile[a-z]*', 'sodom[a-z]*', 'molest[a-z]*', 'semen[^a-z0-9]*detection', 'dsh', 'mdd'])
      expect([fragment, fragments.includes(`|${fragment}|`)]).toEqual([fragment, true]);
    for (const fragment of ['paps?', '(?:serum|plasma|blood)[^a-z0-9]*lithium', 'defilement'])
      expect([fragment, fragments.includes(`|${fragment}|`)]).toEqual([fragment, false]);
    const pmtct = SENSITIVE_TEST_SQL_PATTERN.indexOf(`|${initialismForm('pmtct')}|`);
    expect(SENSITIVE_TEST_SQL_PATTERN.indexOf('|pap|')).toBeLessThan(pmtct);
    expect(SENSITIVE_TEST_SQL_PATTERN.indexOf('|paps|')).toBeGreaterThan(pmtct);
    expect(fragments).toContain('lugol(?:[^a-z0-9]*s)?[^a-z0-9]*iodine');
    expect(fragments.match(/(?:\||\(\?:|\[\^a-z0-9\][*+?]?)\[a-z\]\*[a-z]{0,6}(?![a-z])/g)).toBeNull();
    expect(SENSITIVE_TEST_SQL_PATTERN.match(/\(\?[^:]/g)).toEqual(['(?!']);
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain("'");
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain('\\');
  });

  it.each(PARTS.map(parts => [parts.join(' '), parts] as const))('%j is hidden with any separator between its parts', (_name, parts) => {
    for (const name of SEPARATORS.map(separator => parts.join(separator))) expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(WORDS_APART.map(parts => [parts.join(' '), parts] as const))('%j is hidden with any marks between its words', (_name, parts) => {
    for (const name of MARKS.map(separator => parts.join(separator))) expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(NAMES)('%j is hidden', (name) => {
    expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(SHOWN)('%j is shown', (name) => {
    expect([name, re.test(name)]).toEqual([name, false]);
  });
});

// Ola's call as clinical owner on Rahman's review of #347 (#258, 28 Nov 2026), the same in ehr-api's policy: the CD4
// forms stop where a digit follows, so CD40, CD44 and CD45 (flow-cytometry markers) are shown in every form; "CD4
// count", "CD4%" and "CD4/CD8" stay hidden.
describe('0165: the CD4 forms stop where a digit follows (S4)', () => {
  const re = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const SEPARATORS = [' ', '.', '-', '–', '/', ''];
  const SHOWN = [...['40', '44', '45'].flatMap(digits => SEPARATORS.map(separator => `CD${separator}${digits}`)), 'C.D.40', 'C.D.44',
    'C.D.45', 'C-D-45', 'C D 44', 'CD45RA', 'CD45RO', 'CD40 ligand', 'CD40L', 'Soluble CD40L', 'CD44 expression',
    'CD45 (leucocyte common antigen)', 'Flow cytometry: CD45, CD19, CD20', 'CD34 count', 'CD8 count'];
  const HIDDEN = ['CD4 count', 'CD4%', 'CD4/CD8', 'CD4/CD8 ratio', 'CD4', 'C.D.4', 'C-D-4', 'C D 4', 'CD4count', 'CD4 cells',
    'CD4+ T cells', 'Absolute CD4', 'CD4 percentage', 'CD4:CD8', 'CD4 (absolute)', 'Low CD4 count', 'CD4 count 45'];

  it('builds the CD4 forms as decided: no digit after the 4, letters after the plain form only', () => {
    expect(initialismForm('cd4')).toBe('c[^a-z0-9]*d[^a-z0-9]*4');
    expect(initialismForm('hiv')).toBe('h[^a-z0-9]*i[^a-z0-9]*v[0-9]*');
    expect(SENSITIVE_TEST_SQL_PATTERN).toContain('|cd[^a-z0-9]*4(?:[a-z][a-z0-9]*)?|');
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain('4[a-z0-9]*');
  });

  it.each(SHOWN)('%j is shown', (name) => {
    expect([name, re.test(name)]).toEqual([name, false]);
  });

  it.each(HIDDEN)('%j stays hidden', (name) => {
    expect([name, re.test(name)]).toEqual([name, true]);
  });
});

describe('"Discussed with the patient": finished visits only, and the mark (0182)', () => {
  it('gates the batch\'s candidates only, on the last released version, and reads only results from a finished visit (the clinical owner\'s call S2)', () => {
    expect(PATIENT_SELF_LAB_QUERY).toContain('g as materialized (select g.result_id,g.released_version,g.finished_visit,g.discussed\n'
      + ' from lab.patient_self_result_gates($1,array(select page.id from page),\n array(select page.id from page where page.gated)) g)\n');
    expect(PATIENT_SELF_LAB_QUERY).toContain(' r.sort_key,rel.result_version released_version,\n');
    expect(PATIENT_SELF_LAB_QUERY).toContain(' from page join g on g.result_id=page.id and g.released_version=page.released_version\n'
      + ' where g.finished_visit and (g.discussed or not page.gated)) shown on true\n');
    // Inner join: a result the gate function does not return (another patient, no patient-self session) is not read.
    expect(PATIENT_SELF_LAB_QUERY).not.toMatch(/left join g |left join lab\.patient_self_result_gates/);
    expect(PATIENT_SELF_LAB_QUERY.match(/patient_self_result_gates/g)).toHaveLength(1);
    // Never the gate over every result of the patient (the one-argument form 0182 no longer has).
    expect(PATIENT_SELF_LAB_QUERY).not.toContain('patient_self_result_gates($1)');
  });

  it('holds back a sensitive or critical result, judged on the released revision v, unless that version is marked', () => {
    expect(PATIENT_SELF_LAB_QUERY).toContain(GATED);
    // v is the revision at the last released version, not the current (possibly unreleased) one.
    expect(PATIENT_SELF_LAB_QUERY).toContain(' from lab.result_revisions v where v.result_id=r.id and v.version=rel.result_version\n');
    // No unconditional filter is left (it would hide a discussed result): #426's rules are parts of the gate (the clinical owner's call
    // of 8 Dec 2026, #258), and the lists are unchanged (the hashes above).
    expect(PATIENT_SELF_LAB_QUERY).not.toContain('!~*');
    expect(PATIENT_SELF_LAB_QUERY).not.toContain('and not (btrim(coalesce(t.code_system');
    expect(PATIENT_SELF_LAB_QUERY).not.toMatch(/not exists\(select 1 from lab\.result_revisions/);
  });

  it('holds back a corrected result an earlier released version of which was held, in the same statement', () => {
    expect(PATIENT_SELF_LAB_QUERY).toContain(EARLIER);
    // The only "is not null" are the two readings of that lookup: the gate, and what ehr-api is told.
    expect(PATIENT_SELF_LAB_QUERY.match(/is not null/g)).toHaveLength(2);
    // An entered-in-error version is left out of the page's own versions only, never of the earlier ones.
    expect(EARLIER).not.toContain('invalidation');
  });

  it('tells ehr-api whether the result is discussed and whether an earlier version was held, on the value row and on the correction placeholder', () => {
    expect(PATIENT_SELF_LAB_QUERY).toContain("'The lab is correcting this result.') end fields,\n r.sort_key");
    expect(PATIENT_SELF_LAB_QUERY).toContain(
      " page.fields||jsonb_build_object('_discussed',g.discussed,'_earlierHeld',page.earlier_held) fields,page.sort_key\n");
    expect(PATIENT_SELF_LAB_QUERY.match(/_discussed|_earlierHeld/g)).toHaveLength(2);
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
    expect(PATIENT_SELF_LAB_QUERY.match(/ limit 1\) (?:h|earlier) on true/g)).toHaveLength(2);
  });

  it('keeps the staff query byte-identical, with no gate or mark', () => {
    expect(sha(STAFF_LAB_QUERY)).toBe(STAFF_LAB_QUERY_SHA256);
    expect(STAFF_LAB_QUERY).not.toMatch(/patient_self_result_gates|_discussed|_earlierHeld|finished_visit|critical_candidate/);
  });

  it('gates a name-only test (0166, both codes null) whatever its name: #426\'s no-code rule, released by a mark (the clinical owner\'s call of 8 Dec 2026)', () => {
    expect(PATIENT_SELF_LAB_QUERY).toContain("btrim(coalesce(t.code_system,''))");
    expect(PATIENT_SELF_LAB_QUERY).toContain("btrim(coalesce(t.code,''))");
    expect(PATIENT_SELF_LAB_QUERY).toContain('\n or t.code is null\n');
    expect(isGatedLabResult('Retroviral screening', null, null, 'normal')).toEqual({ sensitive: true, critical: false });
    expect(isGatedLabResult('Full blood count', null, null, 'normal')).toEqual({ sensitive: true, critical: false });
    expect(isGatedLabResult('Full blood count', null, null, 'critical_candidate')).toEqual({ sensitive: true, critical: true });
    // A blank code counts as none in the list's gate, as in ehr-api's (the safe side; no writer can store one).
    for (const code of ['', ' ', undefined]) expect([code, isGatedLabResult('Full blood count', code, 'LOCAL', 'normal').sensitive]).toEqual([code, true]);
  });
});

describe('isGatedLabResult: what the clinician may mark (0182, D-B)', () => {
  // A facility test's code (0165): HID-FACILITY and the item's UUID. "cd4a" is one of its letter groups.
  const FACILITY_CODE = '0f1e2d3c-cd4a-4b5c-8d9e-0a1b2c3d4e5f';

  it('gates a sensitive test by name or LOINC code, and a critical result, on the last released version', () => {
    expect(isGatedLabResult('HIV 1/2 rapid test', null, null, 'normal')).toEqual({ sensitive: true, critical: false });
    expect(isGatedLabResult('Screen', '75622-1', 'http://loinc.org', null)).toEqual({ sensitive: true, critical: false });
    expect(isGatedLabResult('Screen', ' 75622-1 ', ' urn:oid:2.16.840.1.113883.6.1 ', null)).toEqual({ sensitive: true, critical: false });
    expect(isGatedLabResult('Screen', '75622-1', 'LOCAL', null)).toEqual({ sensitive: false, critical: false });
    expect(isGatedLabResult('Potassium', '2823-3', 'http://loinc.org', 'critical_candidate')).toEqual({ sensitive: false, critical: true });
    expect(isGatedLabResult('Haemoglobin', '718-7', 'http://loinc.org', 'low')).toEqual({ sensitive: false, critical: false });
    expect(isGatedLabResult('HIV 1/2 rapid test', 'X1', 'LOCAL', 'critical_candidate')).toEqual({ sensitive: true, critical: true });
    // No code (not a string, or none) is #426's no-code rule: gated, as the clinical owner's call of 8 Dec 2026 keeps it.
    expect(isGatedLabResult(undefined, undefined, undefined, undefined)).toEqual({ sensitive: true, critical: false });
    expect(isGatedLabResult(42, {}, [], 'CRITICAL_CANDIDATE')).toEqual({ sensitive: true, critical: false });
    expect(isGatedLabResult(42, 'X1', [], 'CRITICAL_CANDIDATE')).toEqual({ sensitive: false, critical: false });
  });

  it('reads a local code against the same names, as ehr-api\'s isSensitiveTest does, so every result either service holds back can be marked', () => {
    expect(isGatedLabResult('Screen', 'HIV-AB', 'LOCAL', null)).toEqual({ sensitive: true, critical: false });
    expect(isGatedLabResult('Screen', FACILITY_CODE, 'LOCAL', null)).toEqual({ sensitive: true, critical: false });
    // The patient query reads the name and a LOINC code only; ehr-api's policy reads the code again.
    expect(PATIENT_SELF_LAB_QUERY).not.toMatch(/btrim\(coalesce\(t\.code,''\)\) ~\*/);
  });

  it('never reads a facility test\'s UUID code under HID-FACILITY as a name (0165\'s rule): only its name gates it', () => {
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

// Ola's list of 7 Dec 2026 as clinical owner (#258, 7496653943), the same in ehr-api's policy: typed names of HIV,
// hepatitis B, pregnancy, genotype and drug tests that every copy of the list missed, as test words at the end of the
// pattern. Both services read the same two fixtures, kept in ehr-api.
describe("Ola's list of 7 Dec 2026: the typed test names the list missed (S4)", () => {
  const re = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const checks: { hidden: Record<string, string[]>; shown: string[]; namesHiddenOnTheSafeSide: string[]; namesShownAsOlaAccepted: string[] } =
    JSON.parse(readFileSync(join(__dirname, '../../../ehr-api/test/fixtures/sensitive-test-names-7-dec-2026.json'), 'utf8'));
  // The 125 national tests that are not sensitive, each with all its names (code list c68ef594).
  const ordinary: { items: { id: string; names: string[] }[] } = JSON.parse(
    readFileSync(join(__dirname, '../../../ehr-api/test/fixtures/national-ordinary-lab-tests.json'), 'utf8'));
  const HIDDEN = Object.entries(checks.hidden).flatMap(([kind, names]) => names.map(name => [kind, name] as const));

  it('makes the test-only initialisms as ehr-api does, at the end of the pattern', () => {
    const ehr: { SENSITIVE_TEST_ONLY_INITIALISMS: readonly string[] } = jest.requireActual(
      join(__dirname, '../../../ehr-api/src/ehr/patient-records/patient-evidence.policy.ts'));
    expect(SENSITIVE_TEST_ONLY_INITIALISMS).toEqual(ehr.SENSITIVE_TEST_ONLY_INITIALISMS);
    expect(SENSITIVE_TEST_SQL_PATTERN.endsWith(`|${SENSITIVE_TEST_ONLY_INITIALISMS.map(initialismForm).join('|')})($|[^a-z0-9])`)).toBe(true);
    expect(SENSITIVE_TEST_SQL_PATTERN.match(/\(\?[^:]/g)).toEqual(['(?!']);
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toMatch(/['\\]/);
  });

  it.each(HIDDEN)('%s: leaves out %j', (_kind, name) => {
    expect([name, re.test(name)]).toEqual([name, true]);
  });

  it.each(checks.shown)('still shows %j', (name) => {
    expect([name, re.test(name)]).toEqual([name, false]);
  });

  // Ordinary names the new words hide too, accepted as the safe side (ehr-api's policy spec says why for each).
  it.each(checks.namesHiddenOnTheSafeSide)('leaves out %j too, on the safe side', (name) => {
    expect([name, re.test(name)]).toEqual([name, true]);
  });

  // "H.b" with no space between the H and the b (Ola's call 4 for round 3) shows these, as she accepted.
  it.each(checks.namesShownAsOlaAccepted)('shows %j, as Ola accepted', (name) => {
    expect([name, re.test(name)]).toEqual([name, false]);
  });

  it('shows every name of every national test that is not sensitive', () => {
    expect(ordinary.items).toHaveLength(125);
    expect(ordinary.items.flatMap(item => item.names.filter(name => re.test(name)).map(name => `${item.id} ${name}`))).toEqual([]);
  });
});

// The clinical owner's decision of 7 Dec 2026 (#258, 7496653943), read again by ehr-api's policy: a released result is also held back
// when the text of a value of its released version, or its specimen type, matches the test list, so a vague or missed
// test name cannot carry a result that names the disease; and, since her call 2 for round 2, when the unit or the
// reference range of such a value does: until marked discussed (the clinical owner's call of 8 Dec 2026, below).
describe("Ola's decision of 7 Dec 2026: the result's own text, specimen, unit and reference range (S4)", () => {
  const re = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const range = new RegExp(SENSITIVE_RANGE_SQL_PATTERN, 'i');
  const checks: { resultText: { hidden: string[]; shown: string[]; hiddenOnTheSafeSide: string[] };
    specimen: { hidden: string[]; shown: string[]; hiddenOnTheSafeSide: string[] };
    unit: { hidden: string[]; shown: string[]; hiddenOnTheSafeSide: string[] };
    referenceRange: { hidden: string[]; shown: string[]; pregnancyWordsOnlyShown: string[]; hcgCutOffShownForOla: string[] } } = JSON.parse(
    readFileSync(join(__dirname, '../../../ehr-api/test/fixtures/sensitive-test-names-7-dec-2026.json'), 'utf8'));

  // With 0182 (the clinical owner's call of 8 Dec 2026, #258), the rule is a part of the gate: such a result is left out unless its
  // last released version is marked discussed, as a result with a sensitive name is.
  it('gates a result when the value of its released version has text, a unit or a range that matches, whatever its name', () => {
    const rule = ` or coalesce(v.text_value,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}' or coalesce(v.unit,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'\n`
      + ` or coalesce(v.reference_range,'') ~* '${SENSITIVE_RANGE_SQL_PATTERN}'\n`;
    expect(GATED).toContain(rule);
    expect(PATIENT_SELF_LAB_QUERY).toContain(GATED);
    // v is the released version's value (unique (result_id, version), 0020): the row #426's not exists read, with the
    // same patient and facility, so the placeholder of a pending correction is judged by it too.
    expect(PATIENT_SELF_LAB_QUERY).toContain(' join lateral(select v.result_type,v.numeric_value,v.text_value,v.unit,v.reference_range,'
      + 'v.abnormal_flag,v.revision_kind\n from lab.result_revisions v where v.result_id=r.id and v.version=rel.result_version\n'
      + ' and v.patient_id=r.patient_id and v.facility_id=r.facility_id limit 1) v on true\n');
    for (const column of ['coalesce(v.text_value', 'coalesce(v.unit', 'coalesce(v.reference_range']) expect(STAFF_LAB_QUERY).not.toContain(column);
  });

  it.each(checks.unit.hidden)('a unit reading %j holds the result back until marked discussed', (text) => {
    expect([text, re.test(text)]).toEqual([text, true]);
  });

  it.each(checks.unit.shown)('a unit reading %j keeps an ordinary result', (text) => {
    expect([text, re.test(text)]).toEqual([text, false]);
  });

  it.each(checks.referenceRange.hidden)('a reference range reading %j holds the result back until marked discussed', (text) => {
    expect([text, range.test(text)]).toEqual([text, true]);
  });

  it.each(checks.referenceRange.shown)('a reference range reading %j keeps an ordinary result', (text) => {
    expect([text, range.test(text), re.test(text)]).toEqual([text, false, false]);
  });

  // Ola's call 2 for round 3: a range is read without the pregnancy words, so a range whose only words of the list are
  // pregnancy words (an Hb, TSH or prolactin range with a pregnancy row) keeps the result, though the whole list reads it.
  it.each(checks.referenceRange.pregnancyWordsOnlyShown)('a reference range reading %j keeps the result: its only words are pregnancy words', (text) => {
    expect([text, range.test(text), re.test(text)]).toEqual([text, false, true]);
  });

  // The review of round 3: hCG's own cut-off written with pregnancy words alone keeps the result too, as a prolactin row
  // does; pinned shown, the clinical owner's call of 8 Dec 2026 (#258). A range that names the pregnancy test holds it back until marked (referenceRange.hidden).
  it.each(checks.referenceRange.hcgCutOffShownForOla)('a reference range reading %j, hCG\'s own cut-off, keeps the result: shown by Ola\'s call', (text) => {
    expect([text, range.test(text), re.test(text)]).toEqual([text, false, true]);
  });

  it('reads the whole list in a unit, so a pregnancy word in a unit still holds the result back until marked: the safe side', () => {
    expect(checks.unit.hiddenOnTheSafeSide.filter(unit => !re.test(unit))).toEqual([]);
  });

  it('builds the range\'s pattern as ehr-api does: the test list in its order, less each pregnancy word, once', () => {
    // Since the review of round 3 the antenatal booking visit is the group's only antenatal word: the antenatal panel
    // (it includes the HIV, hepatitis B and syphilis tests) is read in a range.
    expect(SENSITIVE_PREGNANCY_FRAGMENTS).toEqual([
      '(?:(?:ante|pre)[^a-z0-9]*natal|anc|booking|obstetric[a-z]*)(?:[^a-z0-9]+(?:[a-z0-9]+[^a-z0-9]+){0,3})?booking', 'preg', 'pregnan[a-z]*',
      'pr[ae]g?n?[ae]n?cy[a-z]*']);
    let rest = SENSITIVE_TEST_SQL_PATTERN;
    for (const fragment of SENSITIVE_PREGNANCY_FRAGMENTS) {
      expect([fragment, rest.split(`|${fragment}|`).length]).toEqual([fragment, 2]);
      rest = rest.replace(`|${fragment}|`, '|');
    }
    expect(SENSITIVE_RANGE_SQL_PATTERN).toBe(rest);
    for (const name of ['HIV-1/2', 'HBsAg', 'Beta hCG', 'UPT', 'Gravindex', 'Urine PT', 'Retro', 'Genotype AA', 'Antenatal screen', 'Booking bloods',
      'ANC profile']) expect([name, range.test(name)]).toEqual([name, true]);
    for (const name of ['Antenatal booking', 'ANC booking']) expect([name, range.test(name), re.test(name)]).toEqual([name, false, true]);
    // "Pregnancy test" names the test, and is read in a range (the review of round 3); "Pregnancy" alone is not.
    for (const name of ['Pregnancy test', 'Preg test', 'Pregtest', 'Urine pregnancy test', 'Pregancy test']) expect([name, range.test(name)]).toEqual([name, true]);
    for (const name of ['Pregnancy', 'Pregnant women', 'Non-pregnant']) expect([name, range.test(name), re.test(name)]).toEqual([name, false, true]);
  });

  it('gates a result when its specimen type matches', () => {
    expect(GATED).toContain(`\n or coalesce(s.specimen_type,'') ~* '${SENSITIVE_TEST_SQL_PATTERN}'\n`);
    expect(PATIENT_SELF_LAB_QUERY).toContain(GATED);
    expect(STAFF_LAB_QUERY).not.toContain('coalesce(s.specimen_type');
  });

  it.each(checks.resultText.hidden)('a value reading %j holds the result back until marked discussed', (value) => {
    expect([value, re.test(value)]).toEqual([value, true]);
  });

  it.each(checks.resultText.shown)('a value reading %j keeps an ordinary result', (value) => {
    expect([value, re.test(value)]).toEqual([value, false]);
  });

  it('reads the whole list, so a few ordinary words leave a result out too: the safe side', () => {
    expect(checks.resultText.hiddenOnTheSafeSide.filter(value => !re.test(value))).toEqual([]);
  });

  it.each(checks.specimen.hidden)('a specimen %j holds the result back until marked discussed', (specimen) => {
    expect([specimen, re.test(specimen)]).toEqual([specimen, true]);
  });

  it.each(checks.specimen.shown)('a specimen %j keeps an ordinary result', (specimen) => {
    expect([specimen, re.test(specimen)]).toEqual([specimen, false]);
  });

  it.each(checks.specimen.hiddenOnTheSafeSide)('a specimen %j holds the result back too, until marked, on the safe side', (specimen) => {
    expect([specimen, re.test(specimen)]).toEqual([specimen, true]);
  });
});

// The clinical owner's decision of 7 Dec 2026 (#258, 7496653943), with the clinical owner's call of 8 Dec 2026 (#258): a result of a test with no
// code (0166's name-only path, both codes null) is gated, read only while its last released version is marked
// discussed; a request with no code never is (ehr-api's evidence query and policy keep it out, marked or not).
describe("The clinical owner's decision of 7 Dec 2026: a test with no code is kept out unless its result is marked discussed (S4)", () => {
  it('gates a result whose requested test has no code, in the patient query only', () => {
    expect(GATED).toContain('\n or t.code is null\n');
    expect(PATIENT_SELF_LAB_QUERY).toContain(GATED);
    expect(STAFF_LAB_QUERY).not.toContain('is null');
    // The pair is both or neither (0166's work_item_requested_tests_code_pair_ck), so t.code alone tells the name-only row.
    expect(PATIENT_SELF_LAB_QUERY).not.toMatch(/t\.code_system is not null/);
  });
});

// Ola's calls for round 2 of her list of 7 Dec 2026 (#258, 7496653943), as in ehr-api's policy spec: the one-letter
// typos of hepatitis and genotype and the accented forms of kanjamau and kogboogun are made by ehr-api's two helpers,
// letter for letter, and every such form is left out.
describe("Ola's calls for round 2: one-letter typos and accents, made as ehr-api makes them (S4)", () => {
  const re = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const ehr: { oneLetterTypos: (word: string) => string; anyAccents: (word: string, between?: string) => string } = jest.requireActual(
    join(__dirname, '../../../ehr-api/src/ehr/patient-records/patient-evidence.policy.ts'));
  const typos = (word: string) => {
    const out = new Set<string>();
    for (let i = 0; i <= word.length; i++) for (const c of 'abcdefghijklmnopqrstuvwxyz') {
      out.add(word.slice(0, i) + c + word.slice(i));
      if (i < word.length) out.add(word.slice(0, i) + c + word.slice(i + 1));
    }
    for (let i = 0; i < word.length; i++) out.add(word.slice(0, i) + word.slice(i + 1));
    for (let i = 0; i < word.length - 1; i++) out.add(word.slice(0, i) + word[i + 1] + word[i] + word.slice(i + 2));
    return [...out];
  };
  const BMP = Array.from({ length: 0xff7f }, (_, i) => String.fromCharCode(0x80 + i)).filter(c => c < '\ud800' || c > '\udfff');
  const accented = (letter: string) => BMP.filter(c => {
    const d = c.normalize('NFD');
    return d.length > 1 && d[0]!.toLowerCase() === letter && /^[\u0300-\u036f]+$/.test(d.slice(1));
  });

  it('makes the same forms as ehr-api, from the same table', () => {
    for (const word of ['ab', 'hepatitis', 'genotype']) expect(oneLetterTypos(word)).toBe(ehr.oneLetterTypos(word));
    for (const word of ['kanjamau', 'kogboogun', 'kogb', 'o', 'gun']) expect(anyAccents(word)).toBe(ehr.anyAccents(word));
    // Kogboogun split by spaces or hyphens between its letters, since Ola's call 4 for round 3.
    for (const word of ['kogb', 'gun']) expect(anyAccents(word, '[ -]*')).toBe(ehr.anyAccents(word, '[ -]*'));
    expect(SENSITIVE_TEST_SQL_PATTERN).toContain(`|${anyAccents('kogb', '[ -]*')}(?:[ -]*${anyAccents('o')}){1,3}[ -]*${anyAccents('gun', '[ -]*')}|`);
    expect(SENSITIVE_TEST_SQL_PATTERN).toContain(`|${oneLetterTypos('hepatitis')}|${oneLetterTypos('genotype')}s?|`);
    // Kanjamau's k with Hausa's hooked k (U+0198, U+0199) or set apart by any marks, since the review of round 2.
    expect(SENSITIVE_TEST_SQL_PATTERN).toContain(`|[k\u0136\u0137\u01e8\u01e9\u1e30-\u1e35\u0198\u0199][^a-z0-9]*${anyAccents('anjamau')}|`);
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain('\u0345');
  });

  // PostgreSQL under a C collation folds no case beyond ASCII, so each accented form is written out in both cases: read
  // with case, each letter's class matches exactly its forms (the review of round 2), and so does the hooked k.
  it('writes every accented form and the hooked k out in both cases', () => {
    for (const letter of new Set('kanjamaukogboogun')) {
      const exact = new RegExp(`^(?:${anyAccents(letter)})$`);
      expect([letter, BMP.filter(c => exact.test(c))]).toEqual([letter, accented(letter)]);
    }
    const exact = new RegExp(SENSITIVE_TEST_SQL_PATTERN);
    expect(['\u0199anjamau', '\u0198anjamau', 'Cutar \u0199anjamau', "k'anjamau"].filter(name => !exact.test(name) || !re.test(name))).toEqual([]);
  });

  it('leaves out every one-letter typo of hepatitis and genotype', () => {
    const names = [...typos('hepatitis'), ...typos('genotype'), ...typos('genotype').map(name => `${name}s`)];
    expect(names.flatMap(name => [name, `${name} B`]).filter(name => !re.test(name))).toEqual([]);
  });

  it('leaves out kanjamau and kogboogun with any accent or tone mark on any letter, precomposed or typed apart', () => {
    const names = ['kanjamau', 'kogboogun', 'kogbogun'].flatMap(word => [...word].flatMap((letter, i) =>
      [...accented(letter), letter.toUpperCase(), `${letter}\u0300`, `${letter}\u0301\u0323`]
        .map(form => word.slice(0, i) + form + word.slice(i + 1))));
    expect(names.length).toBeGreaterThan(900);
    expect(names.flatMap(name => [name, name.normalize('NFD')]).filter(name => !re.test(name))).toEqual([]);
  });
});

describe('ID-8b (0175): the staff query reads the chart\'s linked records; the patient\'s own does not', () => {
  it('calls identity.patient_record_ids once per statement, with the chart patient bound once', () => {
    expect(STAFF_LAB_QUERY.split('identity.patient_record_ids(')).toHaveLength(2);
    expect(STAFF_LAB_QUERY).toMatch(/^with chart as materialized \(select \(select identity\.patient_record_ids\(\$1::uuid\)\)::uuid\[\] as record_ids\)/);
    expect(STAFF_LAB_QUERY.match(/\$1\b/g)).toHaveLength(1);
    expect(STAFF_LAB_QUERY).toContain('where r.patient_id=any((select chart.record_ids from chart)::uuid[]) and r.id::text>$2');
    expect(STAFF_LAB_QUERY).not.toMatch(/patient_id\s*=\s*\$1/);
    // Each row: its own patient (for the audit row only) and whether it is a linked record's (the chart patient is first).
    expect(STAFF_LAB_QUERY).toContain('r.patient_id::text as "patientId",r.patient_id<>(select chart.record_ids[1] from chart) as "fromMergedRecord"');
    // The joins still bind every table to the result's own patient, so a linked record's result is read whole.
    expect(STAFF_LAB_QUERY).toContain('and v.patient_id=r.patient_id and v.facility_id=r.facility_id');
    expect(STAFF_LAB_QUERY).toContain("'recordedFlag',v.abnormal_flag");
  });

  it('leaves the patient\'s own results (the portal) on the patient alone (Q3)', () => {
    expect(PATIENT_SELF_LAB_QUERY).not.toContain('patient_record_ids');
    expect(PATIENT_SELF_LAB_QUERY).toContain('where r.patient_id=$1 and r.id::text>$2');
  });
});

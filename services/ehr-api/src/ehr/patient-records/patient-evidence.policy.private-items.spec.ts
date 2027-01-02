import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { SENSITIVE_CONDITION_FRAGMENTS, SENSITIVE_LOINC_CODES, SENSITIVE_MEDICINE_FRAGMENTS, SENSITIVE_TEST_FRAGMENTS, SENSITIVE_TEST_SQL_PATTERN,
  isSensitiveDiagnosisCode, isSensitiveTest, patientEvidence, type PatientProfileInput } from './patient-evidence.policy';
import { evidence, type Evidence, type SourceKind } from './patient-evidence.types';

// The private items (28 Dec 2026): the further diagnoses, medicines and tests the sensitive lists hold. What must stay
// visible beside them is in patient-evidence.policy.stays-visible.spec.ts. Fictional patient and records only.
const profile: PatientProfileInput = { firstName: 'Chiamaka', lastName: 'Eze', fullName: 'Chiamaka Eze', dateOfBirth: '1991-07-04', gender: 'female' };
const today = new Date('2026-12-28T09:00:00.000Z');
const encounterId = '60000000-0000-4000-8000-000000000028';
const completed = { _encounterId: encounterId, _encounterStatus: 'completed' };
let n = 0;
const record = (kind: SourceKind, fields: Record<string, unknown>, title: string) => {
  n += 1;
  return evidence({ kind, id: `28282828-2828-4828-8828-${String(n).padStart(12, '0')}`, version: '1', title,
    recordedAt: '2026-10-01T10:00:00.000Z', effectiveAt: null, provenance: 'Synthetic provenance', quality: 'recorded', fields });
};
const clean = (records: Evidence[]) => patientEvidence(records, profile, today);
const kept = (input: Evidence) => clean([input]).length === 1;
const diagnosis = (condition: string, code = 'X1', codeSystem = 'LOCAL') => record('diagnosis', { _encounterId: encounterId, codeSystem, code,
  condition, clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, condition);
const prescription = (medication: string) => record('prescription', { ...completed, medication, route: 'Oral', startsOn: '2026-10-01',
  endsOn: null, status: 'active' }, medication);
const request = (test: string, code = 'X1', codeSystem = 'LOCAL') => record('investigation', { ...completed, test, codeSystem, code, status: 'active' }, test);
const lab = (test: string, more: Record<string, unknown> = {}) => record('lab_result', { test, codeSystem: 'LOCAL', code: 'X1',
  specimen: 'Blood', resultType: 'text', textValue: 'Synthetic value', recordedFlag: 'normal', releasedAt: '2026-10-01T10:00:00.000Z',
  verification: 'released', ...more }, test);
const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
// The marks a word break is written with.
const forms = (name: string) => [' ', '.', '-', '\u2013', '/', ' - '].map(mark => name.split(' ').join(mark));

describe('Private items: diagnoses by ICD-10 code', () => {
  const CODES: Record<string, string[]> = {
    'neoplasms of uncertain behaviour (D37-D48)': ['D37', 'D37.0', 'D38.1', 'D39.1', 'D40.0', 'D41', 'D42.9', 'D43.0', 'D44.9', 'D45', 'D46.9', 'D47.1', 'D48.5'],
    'intentional self-harm (X60-X84, Z91.5)': ['X60', 'X64.9', 'X69', 'X70', 'X78.0', 'X79', 'X80', 'X84', 'X84.9', 'Z91.5', 'Z915', 'Z91.51'],
    'abuse and maltreatment (T74, Y05-Y07)': ['T74', 'T74.1', 'T74.2XXA', 'Y05', 'Y06.1', 'Y07.9'],
    'HIV, STI and hepatitis contact, screening, counselling, carriage': ['Z20.2', 'Z202', 'Z20.6', 'Z206', 'Z11.4', 'Z114', 'Z71.7', 'Z717', 'Z22.5', 'Z225'],
    'contraception, outcome of delivery, postnatal care (Z30, Z37, Z39)': ['Z30', 'Z30.0', 'Z30.9', 'Z37', 'Z37.0', 'Z37.1', 'Z39', 'Z39.0', 'Z39.2'],
  };
  const SHOWN = ['D36.9', 'D49', 'D50.9', 'D57.1', 'X59', 'X85', 'T73.0', 'T75.4', 'Y04', 'Y08', 'Z20', 'Z20.1', 'Z20.3', 'Z20.5', 'Z11', 'Z11.3',
    'Z11.5', 'Z71', 'Z71.6', 'Z71.8', 'Z22', 'Z22.4', 'Z22.6', 'Z91', 'Z91.4', 'Z91.6', 'Z31.0', 'Z38.0', 'Z40.0', 'Z88.0', 'I10', 'E11.9', 'J45.9', 'B54', 'A01.0'];

  it.each(Object.entries(CODES))('hides %s by the code alone, with or without its dot, in either case', (_group, codes) => {
    for (const code of codes) for (const form of [code, code.toLowerCase()])
      expect([form, kept(diagnosis('Synthetic condition', form, 'ICD-10'))]).toEqual([form, false]);
  });

  it('keeps the codes beside them', () => {
    for (const code of SHOWN) expect([code, kept(diagnosis('Synthetic condition', code, 'ICD-10'))]).toEqual([code, true]);
  });

  it('knows ICD-10 and ICD-10-CM by their OIDs, plain or as urn:oid, and no other OID', () => {
    for (const system of ['2.16.840.1.113883.6.3', 'urn:oid:2.16.840.1.113883.6.3', '2.16.840.1.113883.6.90', 'URN:OID:2.16.840.1.113883.6.90']) {
      for (const code of ['X84', 'D37.0', 'B20', 'Z30.0', '1C62.0'])
        expect([system, code, isSensitiveDiagnosisCode(code, system), kept(diagnosis('Synthetic condition', code, system))]).toEqual([system, code, true, false]);
      expect([system, kept(diagnosis('Essential hypertension', 'I10', system))]).toEqual([system, true]);
    }
    for (const system of ['urn:oid:2.16.840.1.113883.6.30', '2.16.840.1.113883.6.96', '1.2.16.840.1.113883.6.3', '2.16.840.1.113883.6.3.1',
      '2.16.840.1.113883.6.900', 'LOCAL', 'http://snomed.info/sct'])
      expect([system, kept(diagnosis('Synthetic condition', 'X84', system))]).toEqual([system, true]);
  });

  it('reads the code less the spaces around it', () => {
    for (const code of [' B20', 'B20 ', '\tF32', ' D37.0', 'D37.0 ', '  Z30.0', '\u00a0X84\n'])
      expect([code, kept(diagnosis('Synthetic condition', code, 'ICD-10'))]).toEqual([code, false]);
    expect(kept(diagnosis('Synthetic condition', ' I10 ', 'ICD-10'))).toBe(true);
  });
});

describe('Private items: diagnoses by name, whatever the code system', () => {
  // Read with any mark between their words.
  const WORDS: Record<string, string[]> = {
    'neoplasms of uncertain behaviour': ['Polycythaemia vera', 'Polycythemia vera', 'Polycythaemia rubra vera', 'Myeloproliferative disorder', 'Essential thrombocythaemia',
      'Essential thrombocythemia', 'Essential haemorrhagic thrombocythaemia', 'Myelofibrosis', 'Primary myelofibrosis', 'Osteomyelofibrosis', 'Myelosclerosis',
      'Monoclonal gammopathy', 'MGUS', 'Mastocytosis', 'Systemic mastocytosis', 'Mastocytoma', 'Essential thrombocytosis', 'Primary thrombocythaemia',
      'Refractory anaemia with ring sideroblasts', 'Refractory anemia with excess blasts', 'Invasive mole'],
    'self-harm': ['Deliberate self poisoning', 'Intentional self poisoning', 'Deliberate self injury', 'Self poisoning', 'Self inflicted injury', 'Self injury', 'Self injurious behaviour',
      'Parasuicide', 'Deliberate self cutting', 'Intentional self burning', 'Self mutilation', 'Attempted hanging'],
    'abuse and maltreatment': ['Physical abuse', 'Emotional abuse', 'Child abuse', 'Elder abuse', 'Domestic abuse', 'Spousal abuse', 'Maltreatment syndrome', 'Child neglect',
      'Elder neglect', 'Battered baby syndrome', 'Battered wife', 'Child battering', 'Neglect or abandonment', 'Abandoned child', 'Abandoned baby', 'Torture', 'Tortured',
      'Verbal abuse', 'Spouse abuse', 'Partner abuse', 'Wife abuse', 'Abuse of child', 'Abuse of a child', 'Abused child', 'Physically abused', 'Emotionally abused', 'Neglected child',
      'Neglect of child', 'Neglect of an elder', 'Child abandonment', 'Neonatal abandonment', 'Abandonment of newborn', 'Non accidental injury', 'Non accidental trauma'],
    'contraception': ['Contraception', 'Contraceptive management', 'Family planning', 'Sterilisation', 'Sterilization', 'Tubal ligation', 'Vasectomy', 'IUCD', 'IUD', 'IUDs',
      'Intrauterine device', 'Intra uterine device', 'Implanon', 'Nexplanon', 'Jadelle', 'Depo Provera', 'Sayana Press', 'DMPA', 'Noristerat',
      'BTL', 'Copper T', 'FP counselling', 'FP clinic', 'Birth control', 'Child spacing', 'Childbirth spacing', 'Menstrual regulation', 'Menstrual extraction'],
    'delivery and postnatal care': ['Delivery outcome', 'Outcome of delivery', 'Live birth', 'Live births', 'Live born', 'Still born', 'Lactating mother', 'Care of lactating',
      'Normal delivery', 'Vaginal delivery', 'Spontaneous vaginal delivery', 'Immediately after delivery'],
    'HPV, Mycoplasma genitalium and sexually transmitted illness': ['Papilloma virus', 'Mycoplasma genitalium', 'Sexually transmitted illness'],
  };
  const TITLES = ['Neoplasm of uncertain behaviour of bladder', 'Essential (haemorrhagic) thrombocythaemia', 'Essential (hemorrhagic) thrombocythemia',
    'Monoclonal gammopathy of undetermined significance (MGUS)', 'Myelodysplastic syndrome', 'Refractory anaemia without ring sideroblasts, so stated',
    'Refractory anaemia with ring sideroblasts', 'Refractory anaemia with excess of blasts [RAEB]', 'Refractory anaemia with multi-lineage dysplasia',
    'Intentional self-poisoning by and exposure to nonopioid analgesics, antipyretics and antirheumatics', 'Intentional self-harm by hanging, strangulation and suffocation',
    'Personal history of self-harm', 'Self-inflicted wound of forearm', 'Physical abuse by partner', 'Neglect and abandonment by parent', 'Maltreatment by spouse or partner',
    'Contact with and exposure to infections with a predominantly sexual mode of transmission', 'Contact with and exposure to human immunodeficiency virus [HIV]',
    'Carrier of viral hepatitis', 'General counselling and advice on contraception', 'Insertion of (intrauterine) contraceptive device', 'Surveillance of contraceptive drugs',
    'Family-planning counselling', 'Encounter for sterilisation', 'Bilateral tubal ligation', 'IUCD insertion', 'IUD removal', 'Implanon insertion', 'Depo-Provera injection',
    'Tubal occlusion for sterilisation', 'Bilateral tubal occlusion, contraceptive', 'Menstrual extraction', 'Care and examination immediately after delivery',
    'Outcome of delivery', 'Single live birth', 'Twins, both liveborn', 'Twins, both stillborn', 'Single liveborn infant', 'Care and examination of lactating mother',
    'Routine postpartum follow-up', 'Postnatal care'];
  const CODE_SYSTEMS = [['LOCAL', 'X1'], ['http://snomed.info/sct', '100001'], ['ICD-10', 'I10']] as const;

  it.each(Object.entries(WORDS))('hides %s, with any mark between the words', (_group, names) => {
    for (const name of names) for (const form of [...forms(name), name.toUpperCase(), `${name} (review)`, `History of ${name.toLowerCase()}`])
      expect([form, kept(diagnosis(form))]).toEqual([form, false]);
  });

  it('hides two words written as one', () => {
    for (const name of ['Polycythaemiavera', 'Selfpoisoning', 'Selfinjury', 'Physicalabuse', 'Childabuse', 'Childneglect', 'Familyplanning', 'Tuballigation', 'Depoprovera',
      'Livebirth', 'Liveborn', 'Stillborn', 'Papillomavirus', 'Sexuallytransmitted'])
      expect([name, kept(diagnosis(name))]).toEqual([name, false]);
  });

  it('hides the ICD-10 titles and the common wording under every code system', () => {
    for (const title of TITLES) for (const [codeSystem, code] of CODE_SYSTEMS)
      expect([title, codeSystem, kept(diagnosis(title, code, codeSystem))]).toEqual([title, codeSystem, false]);
  });

  it('hides an overdose said to be deliberate or intentional, in either word order, or taken with intent', () => {
    for (const condition of ['Intentional overdose', 'Deliberate overdose', 'Deliberate drug overdose', 'Intentional paracetamol overdose', 'Intentional insulin overdose',
      'Overdose (intentional)', 'Overdose, deliberate', 'Overdose - intentional', 'Overdose of paracetamol, intentional', 'Overdose with intent', 'Paracetamol overdose with intent',
      'Overdosed intentionally', 'Took an overdose deliberately', 'Intentionally overdosed', 'INTENTIONAL OVERDOSE',
      'Intentionally took a paracetamol overdose', 'Deliberate amitriptyline and paracetamol overdose', 'Overdose of paracetamol and diazepam (intentional)',
      'Overdose of a large number of paracetamol tablets, deliberate', 'Overdose with the intent to end life', 'Overdose with clear intent', 'Intentional over-dose', 'Deliberate drug over dose',
      'Intentional OD', 'Deliberate paracetamol OD', 'OD (intentional)', 'Accidental or intentional overdose'])
      expect([condition, kept(diagnosis(condition))]).toEqual([condition, false]);
  });

  it('reads "no" and "accidental" only of the words they belong to, never across another mark or a line', () => {
    for (const condition of ['Overdose. Accidental: no. Deliberate: yes', 'Overdose, accidental? No, deliberate', 'Accidental? No - deliberate overdose', 'No. Intentional overdose',
      'Accidental: no\nIntentional overdose', 'Accidental: no. Overdose with intent', 'Not an accidental overdose, with intent', 'Not accidental but deliberate overdose', 'Overdose with intent, unknown amount'])
      expect([condition, kept(diagnosis(condition))]).toEqual([condition, false]);
    // What the patient denied is not a finding of an accident.
    expect(kept(diagnosis('Overdose, denies deliberate intent'))).toBe(false);
  });

  it('hides a poisoning or an ingestion said to be deliberate or intentional', () => {
    for (const condition of ['Intentional poisoning', 'Deliberate poisoning', 'Intentional organophosphate poisoning', 'Acute paracetamol poisoning, intentional', 'Deliberate ingestion of bleach',
      'Pesticide ingestion (deliberate)'])
      expect([condition, kept(diagnosis(condition))]).toEqual([condition, false]);
  });
});

describe('Private items: medicines by name', () => {
  const MEDICINES: Record<string, string[]> = {
    'hepatitis B and C antivirals and their brands': ['Hepsera', 'Sebivo', 'Tyzeka', 'Myhep', 'MyHep LVIR', 'Hepcinat', 'Hepcinat LP', 'Velpanat', 'Natdac', 'Sofovir', 'Hepcvir',
      'Ledifos', 'Daklinza', 'Olysio', 'Viekira', 'Viekira Pak', 'Boceprevir', 'Telaprevir', 'Dasabuvir', 'Ombitasvir', 'Paritaprevir', 'SOF/DCV', 'SOF + DCV', 'SOF/LDV', 'SOF/VEL', 'Sof-Dac'],
    'hormonal cancer treatment': ['Tamoxifen', 'Anastrozole', 'Exemestane', 'Fulvestrant', 'Goserelin', 'Leuprorelin', 'Leuprolide', 'Triptorelin', 'Degarelix',
      'Bicalutamide', 'Flutamide', 'Abiraterone', 'Enzalutamide', 'Nolvadex', 'Arimidex', 'Aromasin', 'Faslodex', 'Zoladex', 'Lupron', 'Lupron Depot', 'Eligard',
      'Decapeptyl', 'Trelstar', 'Firmagon', 'Casodex', 'Zytiga', 'Xtandi'],
    'cancer chemotherapy': ['Chemotherapy', 'Chemotherapeutic agent', 'Cytotoxic', 'Ifosfamide', 'Chlorambucil', 'Melphalan', 'Doxorubicin', 'Epirubicin', 'Daunorubicin',
      'Adriamycin', 'Cisplatin', 'Carboplatin', 'Oxaliplatin', 'Paclitaxel', 'Docetaxel', 'Fluorouracil', '5-FU', '5 FU', '5FU', 'Capecitabine', 'Gemcitabine', 'Cytarabine',
      'Pemetrexed', 'Vincristine', 'Vinblastine', 'Vinorelbine', 'Etoposide', 'Bleomycin', 'Dacarbazine', 'Temozolomide', 'Irinotecan', 'Eloxatin',
      'Taxol', 'Taxotere', 'Xeloda', 'Gemzar', 'Alimta', 'Oncovin', 'Navelbine', 'Temodal', 'Campto', 'Camptosar'],
    'targeted cancer medicines and antibodies': ['Imatinib', 'Nilotinib', 'Dasatinib', 'Erlotinib', 'Gefitinib', 'Sunitinib', 'Sorafenib', 'Lapatinib', 'Bortezomib', 'Lenalidomide',
      'Trastuzumab', 'Pertuzumab', 'Cetuximab', 'Panitumumab', 'Pembrolizumab', 'Nivolumab', 'Ipilimumab', 'Atezolizumab', 'Durvalumab', 'Daratumumab',
      'Obinutuzumab', 'Brentuximab', 'Glivec', 'Gleevec', 'Tasigna', 'Sprycel', 'Tarceva', 'Iressa', 'Velcade', 'Revlimid', 'Herceptin', 'Kadcyla', 'Perjeta',
      'Erbitux', 'Keytruda', 'Opdivo'],
    'opioid and alcohol dependence treatment': ['Methadone', 'Buprenorphine', 'Buprenorphine/naloxone', 'Suboxone', 'Subutex', 'Naltrexone', 'Disulfiram', 'Antabuse',
      'Acamprosate', 'Campral', 'Nalmefene', 'Selincro'],
    'misoprostol and mifepristone': ['Misoprostol', 'Mifepristone', 'Mifepristone + misoprostol', 'Cytotec', 'Misoclear', 'Mifeprin', 'Mifegest', 'Mifegest kit', 'Mifepak', 'Mariprist', 'Evabon',
      'Medabon', 'MTP kit', 'MTP-Kit'],
    'emergency contraception by name': ['Ulipristal', 'Ulipristal acetate', 'ellaOne', 'ella One', 'Postinor', 'Postinor-2', 'Postinor2', 'Postinor 2', 'Levonelle', 'NorLevo', 'Plan B',
      'Plan-B', 'Plan B One-Step', 'Pregnon', 'Escapelle', 'Next Choice', 'Emergency contraceptive', 'Emergency contraception (levonorgestrel)', 'Emergency-contraceptive pill',
      'Emergency pill', 'Morning-after pill', 'Postpill', 'Post-pill', 'Postpil'],
  };

  it.each(Object.entries(MEDICINES))('hides %s, however written', (_group, names) => {
    for (const name of names) for (const form of [name, name.toUpperCase(), name.toLowerCase(), `${name} as directed`, `Tab ${name}`])
      expect([form, kept(prescription(form))]).toEqual([form, false]);
  });

  // The clinical lead's answer of 2 Jan 2027: each is also given for illnesses that aren't cancer, as methotrexate is.
  it.each(['Cyclophosphamide', 'Endoxan', 'Cytoxan', 'Bevacizumab', 'Avastin', 'Letrozole', 'Femara', 'Methotrexate', 'Hydroxyurea', 'Rituximab'])(
    'shows %s, and hides it beside a listed medicine or a private reason', (name) => {
      for (const form of [name, name.toUpperCase(), name.toLowerCase(), `${name} as directed`, `Tab ${name}`]) expect([form, kept(prescription(form))]).toEqual([form, true]);
      for (const form of [`${name} + doxorubicin`, `${name} (chemotherapy)`]) expect([form, kept(prescription(form))]).toEqual([form, false]);
    });

  it('hides a listed medicine whatever stands beside it', () => {
    for (const medication of ['Preventive chemotherapy, cisplatin', 'Chemotherapy for breast cancer', 'Oral rehydration salts and misoprostol', 'Levonorgestrel (Plan B)'])
      expect([medication, kept(prescription(medication))]).toEqual([medication, false]);
  });

  it('reads them in a prescription only: a diagnosis naming a medicine is judged by the condition list', () => {
    for (const condition of ['Allergy to misoprostol', 'Cisplatin hypersensitivity', 'Adverse reaction to methadone'])
      expect([condition, kept(diagnosis(condition))]).toEqual([condition, true]);
  });
});

describe('Private items: tests, by the policy and by the SQL pattern lab-api shares', () => {
  const names: { privateItems: { hidden: Record<string, string[]>; shown: string[]; text: { hidden: string[]; shown: string[] } } } =
    JSON.parse(readFileSync(join(__dirname, '../../../test/fixtures/sensitive-test-names-7-dec-2026.json'), 'utf8'));
  const { hidden, shown, text } = names.privateItems;

  it.each(Object.entries(hidden))('hides %s, as a result and as a request', (_group, tests) => {
    for (const test of tests) {
      expect([test, isSensitiveTest(test), sql.test(test)]).toEqual([test, true, true]);
      expect([test, kept(lab(test)), kept(request(test))]).toEqual([test, false, false]);
    }
  });

  it('keeps the ordinary tests near them', () => {
    for (const test of shown) {
      expect([test, isSensitiveTest(test), sql.test(test)]).toEqual([test, false, false]);
      expect([test, kept(lab(test)), kept(request(test))]).toEqual([test, true, true]);
    }
  });

  it('reads the same words in the text of a released result', () => {
    for (const textValue of text.hidden) expect([textValue, kept(lab('Synthetic test', { textValue }))]).toEqual([textValue, false]);
    for (const textValue of text.shown) expect([textValue, kept(lab('Synthetic test', { textValue }))]).toEqual([textValue, true]);
  });

  it('holds the test words apart from the shared list a diagnosis is read with', () => {
    const shared: readonly string[] = SENSITIVE_TEST_FRAGMENTS;
    for (const fragment of ['papilloma[^a-z0-9]*vir[a-z]*', 'genitalium'])
      expect([fragment, shared.includes(fragment), SENSITIVE_TEST_SQL_PATTERN.includes(`|${fragment}|`)]).toEqual([fragment, true, true]);
    for (const fragment of ['m[^a-z0-9]*gen', 'opiates?', 'morphine', 'methadone', 'buprenorphine', 'ketamine', 'trisom[a-z]*', 'nt[^a-z0-9]*scans?', 'mmse', 'audit[^a-z0-9]?c',
      'marrow[^a-z0-9]*aspirat[a-z]*'])
      expect([fragment, shared.includes(fragment), SENSITIVE_TEST_SQL_PATTERN.includes(`|${fragment}|`)]).toEqual([fragment, false, true]);
    // No fragment is listed twice in the lists a diagnosis or a prescription is read with.
    for (const list of [[...shared, ...SENSITIVE_CONDITION_FRAGMENTS], [...SENSITIVE_MEDICINE_FRAGMENTS]] as string[][])
      expect(list.filter((fragment, i) => list.indexOf(fragment) !== i)).toEqual([]);
  });

  // High-risk HPV DNA (cervix), HCV RNA and its viral load, ethanol (blood; serum or plasma), the MMSE, AUDIT and AUDIT-C;
  // then a rapid HIV test, syphilis by VDRL, haemagglutination and rapid test, and the haemoglobin genotype.
  it.each(['21440-3', '30167-1', '11259-9', '11011-4', '5640-8', '5643-2', '72107-6', '75624-7', '75626-2', '80387-4', '5292-8', '8041-6', '106936-8', '49316-3'])(
    'hides LOINC %s whatever the name, and only under LOINC', (code) => {
      expect(SENSITIVE_LOINC_CODES).toContain(code);
      for (const system of ['http://loinc.org', 'LOINC', 'urn:oid:2.16.840.1.113883.6.1']) {
        expect([system, isSensitiveTest('Synthetic test', code, system)]).toEqual([system, true]);
        expect([system, kept(lab('Synthetic test', { codeSystem: system, code })), kept(request('Synthetic test', code, system))]).toEqual([system, false, false]);
      }
      expect(isSensitiveTest('Synthetic test', code, 'LOCAL')).toBe(false);
      expect(kept(lab('Synthetic test', { code }))).toBe(true);
    });
});

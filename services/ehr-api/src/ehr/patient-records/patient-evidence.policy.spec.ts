import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { LAB_CORRECTING, PATIENT_FIELDS, LOINC_SYSTEM_SQL_PATTERN, SENSITIVE_CONDITION_FRAGMENTS, SENSITIVE_CONDITION_INITIALISMS,
  SENSITIVE_ICD11_GROUPS, SENSITIVE_LOINC_CODES, SENSITIVE_MEDICINE_FRAGMENTS, SENSITIVE_PREGNANCY_FRAGMENTS, SENSITIVE_RANGE_SQL_PATTERN,
  SENSITIVE_TEST_FRAGMENTS, SENSITIVE_TEST_INITIALISMS, SENSITIVE_TEST_ONLY_INITIALISMS, SENSITIVE_TEST_SQL_PATTERN, VITAL_FIELDS, ageYears, anyAccents, dottedInitialism, icdRevision,
  initialismForm, isSensitiveDiagnosisCode, isSensitiveTest, oneLetterTypos, patientEvidence, redactIdentifiers,
  isSensitivePatientEntry, isSensitivePatientFile, type PatientProfileInput } from './patient-evidence.policy';
import { evidence, type Evidence, type SourceKind } from './patient-evidence.types';
import { RESULT_LINE, sourceView } from './patient-chat-safety';

// The kanjamau fragment since the review of round 2: its k with the accented forms of k (Unicode's table, as in the
// policy), Hausa's hooked k in both cases (U+0198, U+0199), then any marks or none, then anjamau with any accents.
const KANJAMAU = `[k\u0136\u0137\u01e8\u01e9\u1e30-\u1e35\u0198\u0199][^a-z0-9]*${anyAccents('anjamau')}`;
// The kogboogun fragment since Ola's call 4 for round 3: its letters with any accents, and any run of spaces and hyphens
// between any two of them (the word split as Yoruba is written: "Kò-gbóògùn", "Kog boogun", "Arun kogbo ogun"), and up to
// three o's, as the three words are written whole ("Kò gbó oògùn").
const KOGBOOGUN = `${anyAccents('kogb', '[ -]*')}(?:[ -]*${anyAccents('o')}){1,3}[ -]*${anyAccents('gun', '[ -]*')}`;

// Fictional patient and records only.
const profile: PatientProfileInput = { firstName: 'Adaeze', lastName: 'Okafor', fullName: 'Adaeze Okafor',
  dateOfBirth: '1994-03-12', gender: 'female' };
const today = new Date('2026-10-05T09:00:00.000Z');
const encounterId = '60000000-0000-4000-8000-000000000001';
let n = 0;
// A Lab result says whether an earlier released version was held, as lab-api sends it (0180): none was, unless the test says so.
const record = (kind: SourceKind, given: Record<string, unknown>, extra: Partial<Evidence> & { originHint?: string } = {}) => {
  n += 1;
  const fields = kind === 'lab_result' ? { _earlierHeld: false, ...given } : given;
  return evidence({ kind, id: `22222222-2222-4222-8222-${String(n).padStart(12, '0')}`, version: '1', title: `Synthetic ${kind}`,
    recordedAt: '2026-10-01T10:00:00.000Z', effectiveAt: null, provenance: 'Synthetic provenance', quality: 'recorded',
    ...extra, fields });
};
const completed = { _encounterId: encounterId, _encounterStatus: 'completed' };
const clean = (records: Evidence[]) => patientEvidence(records, profile, today);
const one = (input: Evidence) => { const out = clean([input]); expect(out).toHaveLength(1); return out[0]!; };

describe('Patient chat policy: diagnoses (A1)', () => {
  const diagnosis = (verificationStatus: string, condition = 'Essential hypertension', code = 'I10') =>
    record('diagnosis', { _encounterId: encounterId, codeSystem: 'ICD-10', code, condition, clinicalStatus: 'active',
      verificationStatus, onsetAt: null, abatementAt: null, notes: 'Synthetic clinician working note' }, { title: condition });

  it('keeps only confirmed diagnoses, without the clinician notes', () => {
    const out = clean(['refuted', 'differential', 'provisional', 'unconfirmed', 'entered_in_error', 'confirmed'].map(s => diagnosis(s)));
    expect(out).toHaveLength(1);
    expect(out[0]!.fields).toEqual({ codeSystem: 'ICD-10', code: 'I10', condition: 'Essential hypertension', clinicalStatus: 'active',
      verificationStatus: 'confirmed', onsetAt: null, abatementAt: null });
    expect(out[0]!.content).not.toContain('Synthetic clinician working note');
    expect(out[0]!.encounterId).toBe(encounterId);
  });

  it('leaves out sensitive conditions by name or ICD-10 code until they can be discussed', () => {
    expect(clean([diagnosis('confirmed', 'HIV disease', 'B20'), diagnosis('confirmed', 'Synthetic code-only condition', 'B24'),
      diagnosis('confirmed', 'Chronic hepatitis B', 'B18.1'), diagnosis('confirmed', 'Depressive episode', 'F32.9'),
      diagnosis('confirmed', 'Malignant neoplasm of breast', 'C50.9')])).toEqual([]);
    expect(clean([diagnosis('confirmed', 'Malaria (uncomplicated)', 'B54'), diagnosis('confirmed', 'Iron deficiency anaemia', 'D50.9'),
      diagnosis('confirmed', 'Allergy to penicillin (rash)', 'Z88.0')])).toHaveLength(3);
  });
});

describe('Patient chat policy: test requests and prescriptions (A2, A3)', () => {
  const request = (status: string, test = 'Full blood count', more: Record<string, unknown> = completed) =>
    record('investigation', { ...more, test, codeSystem: 'LOCAL', code: 'FBC', status, priority: 'urgent',
      information: 'Synthetic clinical reason for the request' }, { title: test, quality: status });
  const prescription = (status: string, medication = 'Amlodipine 5 mg tablets', more: Record<string, unknown> = completed) =>
    record('prescription', { ...more, medication, doseQuantity: 1, doseUnit: 'tablet(s)', route: 'Oral', frequency: 'Once a day',
      instructions: 'Synthetic free-text instruction', startsOn: '2026-10-01', endsOn: null, status }, { title: medication, quality: status });

  it('keeps active, on-hold and completed requests without the reason or priority', () => {
    const out = clean(['draft', 'cancelled', 'entered_in_error', 'active', 'on_hold', 'completed'].map(s => request(s)));
    expect(out.map(r => r.fields.status)).toEqual(['active', 'on_hold', 'completed']);
    for (const r of out) {
      expect(Object.keys(r.fields).sort()).toEqual(['code', 'codeSystem', 'status', 'test']);
      expect(r.content).not.toMatch(/Synthetic clinical reason|urgent/);
    }
  });

  it('keeps active, on-hold and completed prescriptions without the free-text instructions', () => {
    const out = clean(['draft', 'cancelled', 'entered_in_error', 'active', 'on_hold', 'completed'].map(s => prescription(s)));
    expect(out.map(r => r.fields.status)).toEqual(['active', 'on_hold', 'completed']);
    for (const r of out) {
      expect(r.fields).not.toHaveProperty('instructions');
      expect(r.content).not.toContain('Synthetic free-text instruction');
    }
  });

  it('leaves out sensitive tests and antiretroviral medicines', () => {
    expect(clean([request('active', 'HIV 1/2 rapid test'), request('active', 'Retroviral screening (RVS)'), request('active', 'HBsAg'),
      prescription('active', 'Tenofovir/lamivudine/dolutegravir (TLD) tablets')])).toEqual([]);
    expect(isSensitiveTest('Malaria parasite (MRDT)')).toBe(false);
    expect(isSensitiveTest('Synthetic test', 'HIV-AB')).toBe(true);
  });

  // A4: withdrawn and unfinished visits.
  it.each(['in_progress', 'cancelled', 'entered_in_error', 'planned', 'on_hold', undefined])(
    'leaves out notes, prescriptions and requests from a visit that is %s', status => {
      const visit = { _encounterId: encounterId, ...(status ? { _encounterStatus: status } : {}) };
      expect(clean([request('active', 'Full blood count', visit), prescription('active', 'Amlodipine 5 mg tablets', visit),
        record('note', { ...visit, noteType: 'consultation', text: 'Synthetic note', signedAt: '2026-10-01T10:00:00Z' })])).toEqual([]);
    });
});

describe('Patient chat policy: notes, documents and origin (A5)', () => {
  it('keeps a note from a completed visit with only its type, text and signing time, and keeps its origin', () => {
    const note = record('note', { ...completed, noteType: 'consultation', text: 'Synthetic note text',
      signedAt: '2026-10-01T10:00:00Z', revisionRecordedAt: '2026-10-01T10:00:00Z' }, { originHint: 'scanned_paper' });
    expect(note.origin).toBe('scanned_paper');
    const out = one(note);
    expect(Object.keys(out.fields).sort()).toEqual(['noteType', 'signedAt', 'text']);
    expect(out.origin).toBe('scanned_paper');
    expect(out.content).not.toContain('_encounterStatus');
  });

  it('never uses a file name as a title', () => {
    const doc = one(record('document', { text: 'Synthetic scan text' }, { title: 'okafor_adaeze_hiv_letter.pdf' }));
    const att = one(record('attachment', { text: 'Synthetic scan text' }, { title: 'IMG_2026_adaeze.jpg' }));
    expect(doc.title).toBe('Clinical document');
    expect(att.title).toBe('Imported document');
    expect(doc.content + att.content).not.toMatch(/\.pdf|\.jpg|okafor|adaeze/i);
    expect(doc.origin).toBe('scanned_paper');
  });

  it('keeps an import\'s recorded origin and strips internal keys', () => {
    const provider = record('import', { category: 'lab', record: 'Synthetic history', _internal: 'x' }, { originHint: 'provider-authored' });
    const patient = record('import', { category: 'lab', record: 'Synthetic history' }, { originHint: 'patient-provided' });
    expect(one(provider).origin).toBe('health_worker');
    expect(one(provider).fields).not.toHaveProperty('_internal');
    expect(one(patient).origin).toBe('patient');
  });
});

describe('Patient chat policy: Lab results (A6)', () => {
  const lab = (fields: Record<string, unknown>, title = 'Haemoglobin') => record('lab_result', { test: title, codeSystem: 'LOCAL', code: 'HB',
    specimen: 'blood', resultType: 'numeric', numericValue: '12.5', textValue: null, unit: 'g/dL', referenceRange: '12-16',
    recordedFlag: 'normal', revisionKind: 'original', collectedAt: '2026-10-01T09:00:00Z', releasedAt: '2026-10-01T12:00:00Z',
    verification: 'exact-version manually verified and released', ...fields }, { title });

  it('drops the correction reason even when an older Lab service still sends it', () => {
    const out = one(lab({ correctionReason: 'Synthetic correction reason', revisionKind: 'correction' }));
    expect(out.fields).not.toHaveProperty('correctionReason');
    expect(out.fields.numericValue).toBe('12.5');
    expect(out.fields).not.toHaveProperty('correctionPending');
    expect(out.fields).not.toHaveProperty('status');
  });

  it('shows a result being corrected as a placeholder with no value', () => {
    const out = one(lab({ correctionPending: true, status: 'anything', numericValue: '99.9', textValue: 'Synthetic old value' }));
    expect(out.fields).toEqual({ test: 'Haemoglobin', codeSystem: 'LOCAL', code: 'HB', specimen: 'blood',
      collectedAt: '2026-10-01T09:00:00Z', correctionPending: true, status: LAB_CORRECTING });
    expect(out.content).not.toMatch(/99\.9|Synthetic old value|g\/dL/);
  });

  it('leaves out sensitive tests', () => {
    expect(clean([lab({}, 'HIV 1/2 antibody'), lab({}, 'Beta hCG'), lab({}, 'Haemoglobin genotype'), lab({}, 'VDRL')])).toEqual([]);
  });
});

describe('Patient chat policy: profile, age and sex (A7)', () => {
  const profileRecord = () => record('profile', { firstName: 'Adaeze', lastName: 'Okafor', fullName: 'Adaeze Okafor',
    dateOfBirth: '1994-03-12', gender: 'female', country: 'NG', state: 'Lagos' }, { title: 'Patient profile' });

  it('gives the chat only age and sex', () => {
    const out = one(profileRecord());
    expect(out.fields).toEqual({ ageYears: 32, sex: 'female' });
    expect(out.title).toBe('Age and sex');
    expect(out.origin).toBe('health_id_profile');
    expect(out.content).not.toMatch(/Adaeze|Okafor|1994|Lagos|NG/);
  });

  it('counts the birthday in Lagos time, including 29 February', () => {
    expect(ageYears('1994-10-05', today)).toBe(32);
    expect(ageYears('1994-10-06', today)).toBe(31);
    // 23:30 UTC on 4 October is already 5 October in Lagos.
    expect(ageYears('1994-10-05', new Date('2026-10-04T23:30:00Z'))).toBe(32);
    expect(ageYears('2004-02-29', new Date('2026-02-28T12:00:00Z'))).toBe(21);
    expect(ageYears('2004-02-29', new Date('2026-03-01T12:00:00Z'))).toBe(22);
    expect(ageYears('2004-02-29', new Date('2028-02-29T12:00:00Z'))).toBe(24);
    expect(ageYears(null, today)).toBeNull();
    expect(ageYears('not a date', today)).toBeNull();
  });

  it('accepts only a known sex value', () => {
    expect(patientEvidence([profileRecord()], { ...profile, gender: 'Female; DOB 1994' }, today)[0]!.fields.sex).toBeNull();
    expect(patientEvidence([profileRecord()], { ...profile, gender: 'male' }, today)[0]!.fields.sex).toBe('male');
  });

  it('leaves the name and date of birth in no record content', () => {
    const records = clean([profileRecord(),
      record('note', { ...completed, noteType: 'summary', text: 'Adaeze Okafor, born 1994-03-12 (12/03/1994), seen today.', signedAt: null },
        { title: 'Review for Adaeze Okafor' }),
      record('import', { record: { summary: 'Patient ADAEZE reported on 12 March 1994 birthday' }, notes: ['Okafor family history'] },
        { title: 'Adaeze history' })]);
    for (const r of records) expect(r.content).not.toMatch(/Adaeze|Okafor|ADAEZE|1994-03-12|12\/03\/1994|12 March 1994/i);
  });
});

describe('Identifier redaction in free text (A8)', () => {
  const r = (text: string) => redactIdentifiers(text, profile);

  it('removes Health IDs, phone numbers, ID numbers, hospital numbers and emails', () => {
    expect(r('Health ID HID-AB2CD3EF and hid-ab2cd3ef.')).toBe('Health ID [Health ID removed] and [Health ID removed].');
    expect(r('Call +2348031234567 or 08031234567.')).toBe('Call [phone removed] or [phone removed].');
    expect(r('Phone 0803 123 4567, 0803-123-4567, +234 803 123 4567.')).toBe('Phone [phone removed], [phone removed], [phone removed].');
    expect(r('NIN 12345678901.')).toBe('NIN [ID number removed].');
    expect(r('Write to synthetic.person@example.test today')).toBe('Write to [email removed] today');
    expect(r('Hospital no: LUTH/2026/0042 and MRN 778812')).toBe('Hospital no: [record number removed] and MRN [record number removed]');
  });

  it('keeps clinical values and visit dates', () => {
    const text = 'Hb 12.5 g/dL on 2026-10-05; BP 120/80; pulse 88; FBS 5.4 mmol/L; 1 tablet twice a day for 14 days.';
    expect(r(text)).toBe(text);
  });

  it('replaces the patient\'s name and removes a relative\'s full name', () => {
    expect(r('Emergency contact: Chinedu Okafor (sibling).')).toBe('Emergency contact: [name removed] (sibling).');
    expect(r('Adaeze Okafor attended. Adaeze reports less fatigue. Mrs Okafor agreed.'))
      .toBe('the patient attended. the patient reports less fatigue. [name removed] agreed.');
    expect(r('Date of birth 12/03/1994, also 1994-03-12 and March 12, 1994.'))
      .toBe('Date of birth [date of birth removed], also [date of birth removed] and [date of birth removed].');
  });

  it('does not rewrite a given name that is also an everyday word', () => {
    const named = { ...profile, firstName: 'Blessing', fullName: 'Blessing Okafor' };
    expect(redactIdentifiers('Counselled; no blessing or hope needed. Blessing returns in 2 weeks.', named))
      .toBe('Counselled; no blessing or hope needed. the patient returns in 2 weeks.');
  });

  it('does not rewrite codes, test names or dates outside free text', () => {
    const lab = one(record('lab_result', { test: 'Okafor-Adaeze panel', code: 'HID-AB2CD3EF', collectedAt: '1994-03-12T00:00:00Z',
      numericValue: '12345678901' }, { title: 'Okafor-Adaeze panel' }));
    expect(lab.fields).toMatchObject({ test: 'Okafor-Adaeze panel', code: 'HID-AB2CD3EF', collectedAt: '1994-03-12T00:00:00Z' });
  });
});

describe('Patient chat policy: vitals (A9) and hashes', () => {
  it('keeps only the allowlisted vital measures', () => {
    const out = one(record('vital', { _encounterId: encounterId, recorded_at: '2026-10-01T10:00:00Z', systolic_mmhg: 120, diastolic_mmhg: 80,
      pulse_bpm: 72, source: 'manual', created_by: 'synthetic-account', future_column: 'x', row_version: 3 }));
    expect(Object.keys(out.fields).every(k => (VITAL_FIELDS as readonly string[]).includes(k))).toBe(true);
    expect(out.fields).toEqual({ recorded_at: '2026-10-01T10:00:00Z', systolic_mmhg: 120, diastolic_mmhg: 80, pulse_bpm: 72, source: 'manual' });
    expect(PATIENT_FIELDS.vital).toBe(VITAL_FIELDS);
  });

  it('gives the same hashes for two snapshots of the same data, and a hash over the cleaned content only', () => {
    n = 1000;
    const make = () => [record('note', { ...completed, noteType: 'consultation', text: 'Seen Adaeze. Call 08031234567.', signedAt: null }),
      record('diagnosis', { codeSystem: 'ICD-10', code: 'I10', condition: 'Essential hypertension', verificationStatus: 'confirmed', notes: 'x' })];
    const first = clean(make()); n = 1000; const second = clean(make());
    expect(first.map(r => r.hash)).toEqual(second.map(r => r.hash));
    expect(first.map(r => r.id)).toEqual(second.map(r => r.id));
    const original = make()[0]!;
    expect(first[0]!.hash).not.toBe(original.hash);
    expect(first[0]!.content).toContain('the patient');
  });
});

describe('Sensitive shorthand as Nigerian clinicians write it (S4)', () => {
  const rx = (medication: string) => record('prescription', { ...completed, medication, status: 'active' }, { title: medication });
  const dx = (condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem: 'LOCAL', code: 'X1', condition,
    verificationStatus: 'confirmed' }, { title: condition });

  it('leaves out antiretroviral regimens written as component abbreviations or brand names', () => {
    for (const medication of ['TDF/3TC/DTG', 'AZT/3TC/NVP', 'TDF/3TC/EFV', 'ABC/3TC', 'LPV/r', 'ATV/r 300/100 mg', 'TLD 1 tab daily',
      'Truvada', 'ART refill']) expect(clean([rx(medication)])).toEqual([]);
    for (const medication of ['Amlodipine 5 mg', 'Artemether/lumefantrine (ACT)', 'Paracetamol 1 g', 'Ferrous sulphate'])
      expect(clean([rx(medication)])).toHaveLength(1);
  });

  it('leaves out RVD, RVI, PLWHA and "Ca <site>" cancer shorthand, and keeps ordinary conditions', () => {
    for (const condition of ['RVD', 'RVI', 'PLWHA', 'PLHIV on HAART', 'Ca breast', 'Ca prostate', 'Ca. of the cervix', 'Breast ca',
      'CA cx']) expect(clean([dx(condition)])).toEqual([]);
    for (const condition of ['Malaria', 'Hypocalcaemia', 'Low Ca level', 'Carpal tunnel syndrome', 'Cataract', 'Peptic ulcer disease'])
      expect(clean([dx(condition)])).toHaveLength(1);
  });

  it('treats Hb electrophoresis (the genotype test) and VL (viral load) as sensitive tests', () => {
    for (const name of ['Hb electrophoresis', 'Haemoglobin electrophoresis', 'VL', 'HIV VL']) expect(isSensitiveTest(name)).toBe(true);
    for (const name of ['Haemoglobin', 'Serum protein electrophoresis', 'Full blood count']) expect(isSensitiveTest(name)).toBe(false);
  });
});

describe('Identifier redaction: other ways the date of birth, phone, Health ID and NIN are written (A8)', () => {
  const adaeze: PatientProfileInput = { firstName: 'Adaeze', lastName: 'Okafor', fullName: 'Adaeze Okafor', dateOfBirth: '1990-03-12' };
  const r = (text: string, p = adaeze) => redactIdentifiers(text, p);

  it('removes the date of birth written with hyphens, dots, slashes or without leading zeros', () => {
    for (const dob of ['12-Mar-1990', '12 Mar 1990', '12.Mar.1990', '12/March/1990', '12th of March, 1990', 'Mar-12-1990',
      '1990-3-12', '1990/03/12', '12-3-1990']) expect(r(`DOB ${dob} noted`)).toBe('DOB [date of birth removed] noted');
    expect(r('Seen on 12-Mar-2026 and 1990-3-13.')).toBe('Seen on 12-Mar-2026 and 1990-3-13.');
  });

  it('removes phone numbers with brackets, dots or "(0)"', () => {
    for (const phone of ['(0803) 123 4567', '+234 (0) 803 123 4567', '0803.123.4567', '(+234) 803-123-4567', '0803 123 4567'])
      expect(r(`Tel: ${phone}.`)).toBe('Tel: [phone removed].');
  });

  it('removes a Health ID written without its hyphen, but not the verb "hid"', () => {
    expect(r('Health ID HID AB2CD3EF; also hid ab2cd3ef and HIDAB2CD3EF.'))
      .toBe('Health ID [Health ID removed]; also [Health ID removed] and [Health ID removed].');
    expect(r('Patient hid tablets under the pillow.')).toBe('Patient hid tablets under the pillow.');
  });

  it('removes a NIN written in groups', () => {
    expect(r('NIN: 1234 5678 901.')).toBe('NIN: [ID number removed].');
    expect(r('NIN 123-4567-8901 and 1234-5678-901.')).toBe('NIN [ID number removed] and [ID number removed].');
  });

  it('cleans the scanned header and keeps clinical values', () => {
    expect(r('DOB: 12-Mar-1990  Tel: (0803) 123 4567\nHb 9.2 g/dL, BP 120/80, pulse 88, PCV 30%.'))
      .toBe('DOB: [date of birth removed]  Tel: [phone removed]\nHb 9.2 g/dL, BP 120/80, pulse 88, PCV 30%.');
  });
});

describe('Names that are also ordinary words are not rewritten (A8)', () => {
  it('keeps "Sunday" as a day for patient Ngozi Sunday, and still removes her name', () => {
    const ngozi: PatientProfileInput = { firstName: 'Ngozi', lastName: 'Sunday', fullName: 'Ngozi Sunday' };
    expect(redactIdentifiers('Review next Sunday with repeat FBC. Patient may come on sunday morning.', ngozi))
      .toBe('Review next Sunday with repeat FBC. Patient may come on sunday morning.');
    expect(redactIdentifiers('Ngozi Sunday attended with Mr Emeka Sunday. Mrs Sunday agreed. NGOZI returns.', ngozi))
      .toBe('the patient attended with Mr [name removed]. [name removed] agreed. the patient returns.');
  });

  it('keeps "will" for patient Musa Will, and keeps lower-case words that match a surname', () => {
    const musa: PatientProfileInput = { firstName: 'Musa', lastName: 'Will', fullName: 'Musa Will' };
    expect(redactIdentifiers('The pain will improve; we will review. Will review in 2 weeks.', musa))
      .toBe('The pain will improve; we will review. Will review in 2 weeks.');
    const bello: PatientProfileInput = { firstName: 'Ada', lastName: 'bello', fullName: 'Ada bello' };
    expect(redactIdentifiers('Seen by Bello. A bello is not a word here; BELLO signed.', bello))
      .toBe('Seen by [name removed]. A bello is not a word here; [name removed] signed.');
  });

  it('still removes an ordinary surname in any capitalised form', () => {
    expect(redactIdentifiers('Okafor family history; OKAFOR, A. signed; okafor lower-case stays.', profile))
      .toBe('[name removed] family history; [name removed], A. signed; okafor lower-case stays.');
  });
});

describe('Review fixes: sensitive tests written out in full or coded in LOINC (S4)', () => {
  const lab = (test: string, codeSystem = 'LOCAL', code = 'X1') => record('lab_result', { test, codeSystem, code, specimen: 'Blood',
    resultType: 'text', textValue: 'Synthetic value', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' }, { title: test });
  const request = (test: string, codeSystem = 'LOCAL', code = 'X1') =>
    record('investigation', { ...completed, test, codeSystem, code, status: 'completed' }, { title: test });
  const LONG_NAMES = ['Prostate specific Ag [Mass/volume] in Serum or Plasma', 'Alpha-1-Fetoprotein [Mass/volume] in Serum or Plasma',
    'Carcinoembryonic Ag [Mass/volume] in Serum or Plasma', 'Cancer Ag 125 [Units/volume] in Serum or Plasma',
    'Choriogonadotropin [Units/volume] in Serum or Plasma', 'Human chorionic gonadotropin', 'Human immunodeficiency virus 1+2 antibody',
    'Hep B surface antigen', 'HBs Ag', 'Hep C antibody'];

  it('treats the spelled-out names as sensitive, in the policy and in the SQL pattern', () => {
    const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
    for (const name of LONG_NAMES) {
      expect([name, isSensitiveTest(name)]).toEqual([name, true]);
      expect([name, sql.test(name)]).toEqual([name, true]);
    }
    expect(clean([...LONG_NAMES.map(name => lab(name)), ...LONG_NAMES.map(name => request(name))])).toEqual([]);
  });

  it('treats the listed LOINC codes as sensitive whatever the display text, only under LOINC', () => {
    for (const code of ['75622-1', '56888-1', '7917-8', '68961-2', '5196-1', '5195-3', '16128-1', '13955-0', '2106-3', '21198-7',
      '2119-6', '2857-1', '35741-8', '1834-1', '19176-1', '2039-6', '10334-1', '24467-3', '20447-9']) {
      expect([code, isSensitiveTest('Synthetic screen', code, 'http://loinc.org')]).toEqual([code, true]);
      expect(clean([lab('Synthetic screen', 'http://loinc.org', code), request('Synthetic screen', 'http://loinc.org', code)])).toEqual([]);
    }
    expect(SENSITIVE_LOINC_CODES).toContain('2857-1');
    // The same code in another system, and an ordinary LOINC test, stay.
    expect(isSensitiveTest('Synthetic screen', '2857-1', 'LOCAL')).toBe(false);
    expect(clean([lab('Hemoglobin [Mass/volume] in Blood', 'http://loinc.org', '718-7')])).toHaveLength(1);
  });

  it('keeps ordinary tests whose names are near the new words', () => {
    for (const name of ['Full blood count', 'Heparin level', 'Haemoglobin', 'Hepatic function panel', 'Specific gravity of urine',
      'Prostate examination note', 'Fasting blood sugar', 'Thyroid uptake']) expect([name, isSensitiveTest(name)]).toEqual([name, false]);
  });
});

describe('Review fixes: sensitive diagnoses in SNOMED or local codes (S4)', () => {
  const diagnosis = (codeSystem: string, code: string, condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem,
    code, condition, clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, { title: condition });

  it('leaves out an HIV, gestational or antenatal diagnosis by its display text whatever the code system', () => {
    expect(clean([diagnosis('http://snomed.info/sct', '86406008', 'Human immunodeficiency virus infection'),
      diagnosis('LOCAL', 'HIV1', 'Human immunodeficiency virus infection'),
      diagnosis('http://snomed.info/sct', '11687002', 'Gestational diabetes mellitus'),
      diagnosis('LOCAL', 'ANC', 'Antenatal care, first visit')])).toEqual([]);
    // ICD-10 codes are still checked.
    expect(clean([diagnosis('ICD-10', 'B20', 'Synthetic code-only condition')])).toEqual([]);
    expect(clean([diagnosis('http://snomed.info/sct', '38341003', 'Hypertensive disorder'),
      diagnosis('LOCAL', 'MAL', 'Malaria (uncomplicated)')])).toHaveLength(2);
  });
});

describe('Review fixes: the date of birth with a two-digit year or spaces (A8)', () => {
  const adaeze: PatientProfileInput = { firstName: 'Adaeze', lastName: 'Okafor', fullName: 'Adaeze Okafor', dateOfBirth: '1990-03-12' };
  const r = (text: string) => redactIdentifiers(text, adaeze);

  it('removes "12/03/90", "12 03 1990", "12-3-90" and similar', () => {
    for (const dob of ['12/03/90', '12 03 1990', '12-3-90', '12 / 03 / 1990', '12.03.90', '12 - 3 - 90', '1990 03 12'])
      expect([dob, r(`DOB ${dob} noted`)]).toEqual([dob, 'DOB [date of birth removed] noted']);
  });

  it('keeps blood pressure, other numbers and visit dates', () => {
    const text = 'BP 120/80 on 12/03/26 and 12 03 2026; seen 13/03/90; Hb 12.3 g/dL; 12-3-1991; ratio 12/3.';
    expect(r(text)).toBe(text);
  });
});

describe('Second review: more spellings, codes and diagnoses (S4)', () => {
  const lab = (test: string, codeSystem = 'LOCAL', code = 'X1') => record('lab_result', { test, codeSystem, code, specimen: 'Blood',
    resultType: 'text', textValue: 'Synthetic value', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' }, { title: test });
  const diagnosis = (condition: string, codeSystem = 'http://snomed.info/sct') => record('diagnosis', { _encounterId: encounterId,
    codeSystem, code: '1', condition, clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null },
  { title: condition });
  const SPELLINGS = ['HepBsAg', 'Hep Bs Ag', 'Hep-Bc', 'Hep. B surface antigen', 'Hep. C antibody', 'Hep B', 'Hep.B', 'HBsAg',
    'H.I.V screen', 'H. I. V. test', 'Human immuno-deficiency virus', 'CD 4 count', 'CD-4 count', 'CA.125', 'CA.19.9'];

  it('treats hepatitis, HIV, CD4 and CA-125 written with dots, spaces or hyphens as sensitive, in the policy and the SQL pattern', () => {
    const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
    for (const name of SPELLINGS) {
      expect([name, isSensitiveTest(name)]).toEqual([name, true]);
      expect([name, sql.test(name)]).toEqual([name, true]);
    }
    expect(clean(SPELLINGS.map(name => lab(name)))).toEqual([]);
    // "Hep A IgM" was here until Ola's third list (27 Nov 2026), which hides hepatitis A too.
    for (const name of ['Hepcidin', 'Heparin anti-Xa', 'Hepatic function panel', 'CD8 count', 'Absolute neutrophil count (ANC)'])
      expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
  });

  it('treats the further LOINC codes as sensitive, and LOINC by its OID', () => {
    for (const code of ['7918-6', '29893-5', '31201-7', '5221-7', '10351-5', '25836-8', '2118-8', '19080-2'])
      expect([code, isSensitiveTest('Lab test', code, 'http://loinc.org')]).toEqual([code, true]);
    for (const system of ['urn:oid:2.16.840.1.113883.6.1', '2.16.840.1.113883.6.1', ' LOINC '])
      expect([system, isSensitiveTest('Lab test', '2857-1', system)]).toEqual([system, true]);
    // Another OID that only starts the same way is not LOINC.
    for (const system of ['urn:oid:2.16.840.1.113883.6.10', 'urn:oid:2.16.840.1.113883.6.96', '12.16.840.1.113883.6.1'])
      expect([system, isSensitiveTest('Lab test', '2857-1', system)]).toEqual([system, false]);
    const sql = new RegExp(LOINC_SYSTEM_SQL_PATTERN, 'i');
    expect(['urn:oid:2.16.840.1.113883.6.1', 'http://loinc.org'].every(s => sql.test(s))).toBe(true);
    expect(sql.test('urn:oid:2.16.840.1.113883.6.96')).toBe(false);
  });

  it('leaves out a diagnosis whose display text names a group SENSITIVE_ICD10 hides by code, whatever the code system', () => {
    const SENSITIVE = ['Hep. B infection', 'H.I.V. infection', 'Human immuno-deficiency virus infection', 'Ante-natal care',
      'Ante natal visit', 'ANC booking', 'Primigravida', 'Miscarriage', 'Threatened abortion', 'Incomplete abortion', 'Pre-eclampsia',
      'Eclampsia', 'Hyperemesis gravidarum', 'Placenta praevia', 'Hydatidiform mole', 'Hepatoma', 'Melanoma', 'Multiple myeloma',
      'Glioblastoma', 'Seminoma', 'Mesothelioma', 'Hodgkin disease', 'Adenocarcinoma of colon', 'Osteosarcoma', 'Alcohol use disorder',
      'Opioid dependence', 'PTSD', 'Obsessive compulsive disorder', 'Mental disorder', 'Genital warts'];
    for (const condition of SENSITIVE) {
      expect([condition, clean([diagnosis(condition)])]).toEqual([condition, []]);
      expect([condition, clean([diagnosis(condition, 'LOCAL')])]).toEqual([condition, []]);
    }
  });

  it('keeps ordinary diagnoses whose names are near the new words', () => {
    for (const condition of ['Malaria', 'Typhoid fever', 'Hypertension', 'Diabetes mellitus', 'Asthma', 'Haematoma', 'Glaucoma',
      'Trachoma', 'Paraplegia', 'Peptic ulcer disease', 'Sickle cell anaemia', 'Ectopic beats'])
      expect([condition, clean([diagnosis(condition)]).length]).toEqual([condition, 1]);
  });
});

describe('Second review: the date of birth, without catching clinical numbers (A8)', () => {
  const r = (text: string, dateOfBirth = '1990-03-12') => redactIdentifiers(text, { firstName: 'Adaeze', lastName: 'Okafor', dateOfBirth });

  it('keeps a dose, a rate or a blood pressure whose digits line up with the date of birth', () => {
    expect(r('dose 12.3.90 mg?')).toBe('dose 12.3.90 mg?');
    expect(r('RR 12 03 1990?')).toBe('RR 12 03 1990?');
    expect(r('BP 1/12/12?', '2012-12-01')).toBe('BP 1/12/12?');
  });

  it('removes the forms written after "born", "DOB" or "date of birth", and full dates anywhere', () => {
    for (const text of ['born 3/12/1990', 'born 12031990', 'born 19900312', 'born 1990-03-12T00:00', 'DOB: 12/3/90', 'born on 3 12 1990',
      'Date of birth is 12 03 1990', 'dob 120390'])
      expect([text, r(text)]).toEqual([text, text.replace(/(born on |born |DOB: |Date of birth is |dob ).*/, '$1[date of birth removed]')]);
    expect(r('seen 1990-03-12T08:30:00Z, and 12/03/1990 noted')).toBe('seen [date of birth removed], and [date of birth removed] noted');
    expect(r('BP 120/80 on 12/03/2024')).toBe('BP 120/80 on 12/03/2024');
  });
});

/*
 * ICD-11 sensitive diagnosis codes (S4). The ranges are a draft for the clinical lead (owner decision Q124 A
 * sign-off; Ola's decision 5 on #258). Fictional patients; the codes are WHO's ICD-11 MMS 2026-01 codes, or
 * codes in ICD-11 form placed just outside a range.
 */
describe('Sensitive diagnoses by ICD-11 code (S4, draft ranges for the clinical lead)', () => {
  const diagnosis = (codeSystem: string, code: string, condition = 'Synthetic code-only condition') => record('diagnosis', {
    _encounterId: encounterId, codeSystem, code, condition, clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null,
    abatementAt: null }, { title: condition });
  const icd11 = (code: unknown) => isSensitiveDiagnosisCode(code, 'ICD-11');

  // Per group: codes inside (the first and last code of each range, a subcode) and codes just outside each edge.
  const EDGES: ReadonlyArray<readonly [group: string, inside: readonly string[], outside: readonly string[]]> = [
    ['HIV disease', ['1C60', '1C60.0', '1C61.3Z', '1C62.0', '1C62.30', '1C62.Z', 'KA62.6', 'KA62.60'],
      ['1C5Z', '1C63', '1C6Y', 'KA62', 'KA62.5', 'KA62.7', 'KA60']],
    ['Laboratory evidence of HIV', ['MA14.0', 'MA14.00'], ['MA14', 'MA14.1', 'MA14.10', 'MA13.Z', 'MA15']],
    ['Viral hepatitis', ['1E50', '1E50.1', '1E51.00', '1E51.1', '1E5Z'], ['1E4Z', '1E60', '1E71']],
    ['Predominantly sexually transmitted infections', ['1A60', '1A62.2Y', '1A92', '1A9Z'], ['1A5Z', '1B00', '1A40', '1B10']],
    ['Malignant neoplasms, except of lymphoid, haematopoietic or central nervous system tissues',
      ['2B50', '2C12.02', '2C77', '2C82', '2D4Z', '2E2Z'], ['2B4Z', '2E30', '2E86.0']],
    ['Neoplasms of haematopoietic or lymphoid tissues', ['2A20', '2A20.0', '2A83.0', '2B3Z'], ['2A1Z', '2B40']],
    ['Neoplasms of the central nervous system', ['2A00', '2A00.5', '2A00.21', '2A02', '2A02.2', '2A0Z'],
      ['1H0Z', '2A10', '2A02.3', '2A02.30', '2A02.4']],
    ['In situ neoplasms', ['2E60', '2E65', '2E6Y', '2E6Z'], ['2E5Z', '2E70', '2E86.0']],
    ['Mental, behavioural or neurodevelopmental disorders (chapter 06)', ['6A00', '6A20', '6B00', '6C40', '6D80', '6E8Z'],
      ['5Z9Z', '5C80', '6E90', '7A20']],
    ['Mental or behavioural conditions outside chapter 06', ['HA00', 'HA0Z', 'HA20', 'HA2Z', 'HA60', 'HA61', 'HA6Z', '8A05', '8A05.00',
      '8A05.Z', '8A07.0', '8A07.0Z', '8A62.2', 'LD90.4', 'QE84', 'QA15.1', '7A00', '7A01', '7A0Z', '7B00.1', '7B01', '7B01.2', '7B2Z'],
    ['GZ9Z', 'HA10', 'HA1Z', 'HA30', 'HA5Z', 'HA70', '8A04', '8A06', '8A07', '8A07.1', '8A62.1', 'LD90.3', 'QE83', 'QE85', 'QA15',
      'QA15.0', '7A20', '7A40', '7A83', '7B00', '7B00.0', '7B01.0', '7A00.0']],
    ['Pregnancy, childbirth or the puerperium (chapter 18)', ['JA00', 'JA00.0', 'JA24', 'JB00', 'JB63.7', 'JB6Z'], ['HZ9Z', 'JB70', 'KA60']],
    ['Pregnancy care contacts', ['QA40', 'QA41', 'QA42.0', 'QA43', 'QA43.30', 'QA43.Z', 'QA45', 'QA45.Z'],
      ['QA3Z', 'QA44', 'QA46', 'QA47', 'QA48', 'QA4Z']],
  ];

  it('is a readable table of WHO codes and ranges, one row per group, each with edge tests', () => {
    const STEM = /^[1-9A-HJ-NP-Z][A-HJ-NP-Z][0-9][0-9A-HJ-NP-Z](?:\.[0-9A-HJ-NP-Z]{1,2})?$/;
    const CATEGORY = /^[1-9A-HJ-NP-Z][A-HJ-NP-Z][0-9][0-9A-HJ-NP-Z]$/;
    const groups = SENSITIVE_ICD11_GROUPS.map(g => g.group);
    expect(new Set(groups).size).toBe(groups.length);
    expect(EDGES.map(([group]) => group).sort()).toEqual([...groups].sort());
    for (const g of SENSITIVE_ICD11_GROUPS) {
      expect(g.icd10).not.toBe('');
      for (const entry of [...g.codes, ...(g.except ?? [])]) {
        const [from = '', to, ...rest] = entry.split('-');
        if (to === undefined) { expect([entry, STEM.test(entry)]).toEqual([entry, true]); continue; }
        // A range runs from a category to a category or its last code (".Z"), so comparing categories is exact.
        const last = CATEGORY.test(to) || (CATEGORY.test(to.slice(0, 4)) && to.slice(4) === '.Z');
        expect([entry, rest.length, CATEGORY.test(from), last, from <= to.slice(0, 4)]).toEqual([entry, 0, true, true, true]);
      }
      for (const code of g.exactly ?? []) expect([code, STEM.test(code)]).toEqual([code, true]);
      expect([...g.codes, ...(g.exactly ?? [])].filter(code => code.startsWith('X'))).toEqual([]);
    }
  });

  it.each(EDGES)('%s: hides the first and last code of each range and keeps the codes just outside', (_group, inside, outside) => {
    for (const code of inside) expect([code, icd11(code)]).toEqual([code, true]);
    for (const code of outside) expect([code, icd11(code)]).toEqual([code, false]);
  });

  it('keeps ordinary ICD-11 diagnoses', () => {
    for (const code of ['1A00', '1A07', '1B10', '1E71', '1F40', '1G40', '2E86.0', '3A00', '3A51.1', '5A11', '8A00.0', '8A63.0', '8A80',
      'BA00', 'CA23', 'CA40', 'DA42', 'GB51', 'GB61', 'KA60', 'MD92', 'ME84.2']) expect([code, icd11(code)]).toEqual([code, false]);
  });

  it('checks every stem of a cluster and ignores extension codes', () => {
    for (const code of ['1C62.0&XN487', '1A62.2Y&XA6KU8', '1A60.3/8C03.1', '5A11/1C62.1', 'BA00/2C77', '2C12.02&XH4XG8', '6A70&XS25'])
      expect([code, icd11(code)]).toEqual([code, true]);
    // An extension code never stands alone, even one in the four-character stem form (XK8G).
    for (const code of ['XN487', 'XK8G', 'GB51&XK8G&XN6P4', 'BA41.0&XA7RE3&XA7NQ7', 'BA00/5A11'])
      expect([code, icd11(code)]).toEqual([code, false]);
  });

  it('trims and case-folds, and finds nothing by code in a code of neither form', () => {
    for (const code of [' 1c62.0 ', '1c62.0 & xn487', 'ba00 / 6a70', '\t2e65\n', 'qa41']) expect([code, icd11(code)]).toEqual([code, true]);
    for (const code of ['1C6', 'HIV disease', '1000704511', 'http://id.who.int/icd/release/11/mms/1000704511', '', 42, null, undefined])
      expect([code, icd11(code)]).toEqual([code, false]);
  });

  it('reads a code without its dot, with a note after it, or in a list, as the ICD-10 prefix rule does', () => {
    for (const code of ['1C620', '2A204', '1C62.', '1C62.000', '1C62-0', 'HA60 gender incongruence', 'QE84, 7A00', '1C62.0;6A70',
      '1C62,0', 'BA00 6A70', '7B012']) expect([code, icd11(code)]).toEqual([code, true]);
    // Without its dot, a code that counts alone still counts alone: 7A000 is 7A00.0, not 7A00.
    for (const code of ['7A000', 'BA00, 5A11', 'BA00 essential hypertension']) expect([code, icd11(code)]).toEqual([code, false]);
  });

  it('finds nothing by code when a character is outside the ICD-11 alphabet, even where its category would sort inside a range', () => {
    // A fourth character I or O would sort inside 6A00-6E8Z, JA00-JB6Z and 2B50-2E2Z.
    for (const code of ['6B0I', 'JA0O', '2C1O', '6B0I.0', '1I62.0', '1O62.0', '0C62.0', 'IC62.0'])
      expect([code, icd11(code)]).toEqual([code, false]);
  });

  it('tells ICD-10 from ICD-11 by the code system name or URI, and ICD alone from neither', () => {
    const SYSTEMS = {
      icd10: ['ICD-10', 'icd10', 'ICD 10', 'ICD_10', ' ICD-10 ', 'ICD-10-CM', 'ICD10CM', 'http://hl7.org/fhir/sid/icd-10',
        'http://hl7.org/fhir/sid/icd-10-cm', 'http://id.who.int/icd/release/10/2019'],
      icd11: ['ICD-11', 'icd11', 'ICD 11', 'ICD-11 MMS', 'ICD11MMS', 'ICD-11-MMS 2026-01', 'http://id.who.int/icd/release/11/mms',
        'http://id.who.int/icd/release/11/2026-01/mms', 'http://id.who.int/icd/entity'],
      icd: ['ICD', 'icd', 'WHO ICD', 'ICD-9-CM', 'ICD-O-3', 'ICD-10/ICD-11', 'ICD-10/11', 'ICD 10/11', 'ICD 10 / 11', 'ICD-110'],
      none: ['http://snomed.info/sct', 'SNOMED CT', 'LOCAL', 'http://loinc.org', '', undefined, null, 11],
    } as const;
    for (const [revision, systems] of Object.entries(SYSTEMS)) {
      for (const system of systems) expect([system, icdRevision(system)]).toEqual([system, revision === 'none' ? null : revision]);
    }
    // ICD-10 and ICD-11 codes alike: under every ICD system, whichever revision it names (a free-text label can be wrong,
    // and the two code forms never overlap), never under another.
    for (const code of ['1C62.0', 'B20']) {
      for (const system of [...SYSTEMS.icd10, ...SYSTEMS.icd11, ...SYSTEMS.icd])
        expect([code, system, isSensitiveDiagnosisCode(code, system)]).toEqual([code, system, true]);
      for (const system of SYSTEMS.none) expect([code, system, isSensitiveDiagnosisCode(code, system)]).toEqual([code, system, false]);
    }
    // Every ICD system goes by the code's form: ICD-10 codes against the ICD-10 list, ICD-11 codes against the ICD-11 table.
    for (const system of ['ICD', 'ICD-10', 'ICD-11', 'ICD-10/11']) {
      expect([system, ['F32.9', '6A70', 'O14.9', 'JA24', 'I10', 'BA00'].map(code => isSensitiveDiagnosisCode(code, system))])
        .toEqual([system, [true, true, true, true, false, false]]);
    }
  });

  it('leaves the records out of the patient chat by code alone, and keeps ordinary ones', () => {
    expect(clean([...['1C62.0', '1E51.0', '1A92', '2C77', '2E65', '6A20', 'JA24', 'QA41', 'MA14.0', 'HA60', '1C62.0&XN487']
      .map(code => diagnosis('ICD-11', code)), diagnosis('http://id.who.int/icd/release/11/mms', '6B00'), diagnosis('ICD', '1E51.1'),
    diagnosis('ICD-10', '6A20')])).toEqual([]);
    const kept = clean([diagnosis('ICD-11', 'BA00', 'Essential hypertension'),
      diagnosis('http://id.who.int/icd/release/11/mms', '1F40', 'Malaria due to Plasmodium falciparum'),
      diagnosis('ICD', '5A11', 'Type 2 diabetes mellitus'), diagnosis('ICD-10', 'BA00', 'Essential hypertension'),
      diagnosis('http://snomed.info/sct', '1C62.0')]);
    expect(kept.map(r => r.fields.code)).toEqual(['BA00', '1F40', '5A11', 'BA00', '1C62.0']);
    // The name is still checked whatever the code.
    expect(clean([diagnosis('ICD-11', 'BA00', 'HIV disease'), diagnosis('ICD-11', '1F40', 'Schizophrenia')])).toEqual([]);
  });

  it('leaves out ICD-11 codes sent under an ICD-10 label, a label naming both revisions, or written without the dot or with a note', () => {
    // None of these names matches the name check, so the code is the only protection.
    for (const [codeSystem, code, condition] of [['ICD-10', 'HA60', 'Gender incongruence of adolescence or adulthood'],
      ['ICD-10', '6C50', 'Gambling disorder'], ['ICD-10', '6A00', 'Disorders of intellectual development'],
      ['ICD-10', '6B24', 'Hoarding disorder'], ['ICD-10', '6C20', 'Bodily distress disorder'], ['ICD-10', '1C62.1', 'Stage 2'],
      ['ICD-10', 'QE84', 'Acute stress reaction'], ['ICD-10/11', 'HA60', 'Gender incongruence of adolescence or adulthood'],
      ['ICD 10/11', '2A20.4', 'Polycythaemia vera'], ['ICD-11', '2A204', 'Polycythaemia vera'],
      ['ICD-11', 'HA60 gender incongruence', 'Gender incongruence'], ['ICD-11', 'QE84, 7A00', 'Acute stress reaction']] as const) {
      expect([codeSystem, code, clean([diagnosis(codeSystem, code, condition)])]).toEqual([codeSystem, code, []]);
      expect([condition, clean([diagnosis('LOCAL', code, condition)]).length]).toEqual([condition, 1]);
    }
  });

  it('leaves out insomnia, unspecified (7A0Z, where WHO maps F51.0) and hypomania (MB2Y, where WHO maps F30.0)', () => {
    expect(clean([diagnosis('ICD-11', '7A0Z', 'Insomnia disorders, unspecified'), diagnosis('ICD-11', '7A00', 'Chronic insomnia'),
      diagnosis('ICD-11', 'MB2Y', 'Hypomania'), diagnosis('ICD-11', 'MB2Y', 'Hypomanic episode'),
      diagnosis('LOCAL', 'X1', 'Hypomania')])).toEqual([]);
    // MB2Y is a residual category, so the code alone does not hide it; the name does.
    expect(icd11('MB2Y')).toBe(false);
  });
});

describe('Sensitive diagnoses by ICD-10 code: unchanged by the ICD-11 split (S4)', () => {
  // Today's rule, copied verbatim from before the split, so every ICD-10 result is pinned.
  const BEFORE_ICD10 = /^(?:B2[0-4]|Z21|R75|B1[5-9]|A5\d|A6[0-4]|C\d\d|D0\d|F\d\d|O\d\d|Z3[2-6])/i;
  const asText = (value: unknown) => typeof value === 'string' ? value : '';
  const before = (code: unknown, codeSystem: unknown) => /icd/i.test(asText(codeSystem)) && BEFORE_ICD10.test(asText(code));

  it('gives the same answer as before for every ICD-10 code under every code system', () => {
    const systems = ['ICD-10', 'icd10', 'ICD 10', 'ICD-10-CM', 'http://hl7.org/fhir/sid/icd-10', 'http://hl7.org/fhir/sid/icd-10-cm', 'ICD',
      'icd', 'ICD-9-CM', 'ICD-O-3', 'ICD-11', 'http://id.who.int/icd/release/11/mms', 'http://snomed.info/sct', 'LOCAL', '', undefined, null];
    const codes = ['B20', 'B21.0', 'B24', 'B24.9', 'B25', 'B19.9', 'B15', 'B14', 'Z21', 'Z20', 'Z22', 'R75', 'R74', 'R76', 'A50', 'A59.0',
      'A64', 'A49', 'A65', 'C00', 'C50.9', 'C97', 'C4A.0', 'O9A.1', 'Z3A.01', 'D00', 'D09.9', 'D10', 'D50.9', 'F00', 'F32.9', 'F99', 'O00', 'O14.9', 'O99.9',
      'Z32', 'Z33', 'Z36.9', 'Z31', 'Z37', 'Z88.0', 'I10', 'E11', 'B54', 'B50.9', 'b20', 'f32.9', 'B20-B24', 'C50.9X',
      'F32 depressive episode', ' B20', 'B20 ', '\tF32', '', 'X', '042', 'V22.0', 'E950', '8500/3', 'HIV', 42, null, undefined];
    const differ: unknown[] = [];
    for (const system of systems) {
      for (const code of codes) if (isSensitiveDiagnosisCode(code, system) !== before(code, system)) differ.push([system, code]);
    }
    expect(differ).toEqual([]);
  });

  it('hides the same ICD-10 codes as before, and keeps the same ones', () => {
    for (const code of ['B20', 'B24.9', 'b20', 'Z21', 'R75', 'B15', 'B19.9', 'A50', 'A64', 'C00', 'C50.9', 'C97', 'D00', 'D09.9', 'F00',
      'F32.9', 'F99', 'O00', 'O99.9', 'Z32', 'Z36.9']) expect([code, isSensitiveDiagnosisCode(code, 'ICD-10')]).toEqual([code, true]);
    for (const code of ['B14', 'B25', 'Z20', 'Z22', 'R74', 'R76', 'A49', 'A65', 'D10', 'D50.9', 'E11', 'I10', 'Z31', 'Z37', 'Z88.0', 'B54',
      '']) expect([code, isSensitiveDiagnosisCode(code, 'ICD-10')]).toEqual([code, false]);
    // An ICD-11 code under an ICD-10 label is a mislabel; the ICD-11 table still hides it.
    for (const code of ['1C62.0', '6A20', 'JA00', 'QA41']) expect([code, isSensitiveDiagnosisCode(code, 'ICD-10')]).toEqual([code, true]);
  });
});

// 0165 (ORD-7): a facility's own lab test is ordered by its name only (its code is a UUID), so its name is all that can
// hide it. Ola's call as clinical owner (design note on #258, 26 Nov 2026): the HIV rapid-test kit names, and a dotted
// form of each initialism, made the same way in lab-api's copy.
describe('0165: HIV rapid-test kits and dotted initialisms (S4)', () => {
  const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const lab = (test: string) => record('lab_result', { test, codeSystem: 'HID-FACILITY', code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01',
    specimen: 'Blood', resultType: 'text', textValue: 'Synthetic value', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' },
  { title: test });
  const request = (test: string) => record('investigation', { ...completed, test, codeSystem: 'HID-FACILITY',
    code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01', status: 'completed' }, { title: test });
  const diagnosis = (condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem: 'LOCAL', code: 'X1', condition,
    clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, { title: condition });
  // Each initialism written with a dot after each letter, in capitals: "R.V.S.", "V.D.R.L.", "C.D.4.".
  const DOTTED = SENSITIVE_TEST_INITIALISMS.map(letters => `${[...letters.toUpperCase()].join('.')}.`);
  const KITS = ['Determine', 'Determine HIV-1/2 Ag/Ab Combo', 'Uni-Gold', 'Unigold', 'Uni Gold Recombigen', 'Stat-Pak', 'StatPak',
    'Stat Pak', 'OraQuick', 'Ora-Quick', 'Ora Quick ADVANCE', 'Rapid test (Determine)'];

  it('makes the dotted form by one rule: any marks, or none, between the letters', () => {
    expect(dottedInitialism('rvs')).toBe('r[^a-z0-9]*v[^a-z0-9]*s');
    expect(dottedInitialism('cd4')).toBe('c[^a-z0-9]*d[^a-z0-9]*4');
    expect(SENSITIVE_TEST_SQL_PATTERN).toContain('|h[^a-z0-9]*i[^a-z0-9]*v[0-9]*|');
    expect(DOTTED).toEqual(expect.arrayContaining(['R.V.S.', 'V.D.R.L.', 'H.C.V.', 'C.D.4.', 'H.I.V.', 'B.R.C.A.', 'H.P.V.']));
  });

  it.each([...DOTTED, 'R. V. S.', 'R.V.S', 'r.v.s.', 'V. D. R. L', 'C.D.4 count', 'C. D. 4', 'Retroviral screening (R.V.S.)', ...KITS])(
    '%j is hidden: by the policy, by the SQL pattern, as a result and as a request', (name) => {
      expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
      expect(clean([lab(name), request(name)])).toEqual([]);
    });

  it('still shows a plain "Full blood count", and names near the new words', () => {
    for (const name of ['Full blood count', 'F.B.C.', 'Blood group determination', 'Predetermined panel', 'Gold standard culture',
      'Statin level', 'Oral glucose tolerance test', 'C.D.8 count', 'V.D.', 'Urine M/C/S']) {
      expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
    }
    expect(clean([lab('Full blood count'), request('Full blood count')])).toHaveLength(2);
  });

  it.each(['R.V.S.', 'V.D.R.L. reactive', 'H.C.V. infection', 'C.D.4 count low', 'R.V.D.', 'R. V. D.', 'R.V.I.', 'P.M.T.C.T.',
    'P.L.H.I.V.', 'P.T.S.D.', 'A.N.C. booking'])('a diagnosis named %j is hidden', (condition) => {
    expect(clean([diagnosis(condition)])).toEqual([]);
  });

  it('keeps a diagnosis whose name is near the dotted forms', () => {
    expect(clean([diagnosis('Essential hypertension'), diagnosis('R.V. infarct'), diagnosis('Malaria (uncomplicated)')]))
      .toHaveLength(3);
  });

  it('reads a facility item by its name only: a UUID code whose letters look like a test name does not hide it', () => {
    // "cd4a..." matches cd4 when the code is read as a name; lab-api, which checks names only, shows the same test.
    const code = '7d1c3a52-cd4a-4c1b-9a63-2b8e4f6a9c01';
    expect([isSensitiveTest('Full blood count', code, 'HID-FACILITY'), isSensitiveTest('Full blood count', code, ' hid-facility ')])
      .toEqual([false, false]);
    const shown = (test: string) => record('lab_result', { test, codeSystem: 'HID-FACILITY', code, specimen: 'Blood',
      resultType: 'text', textValue: 'Synthetic value', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' },
    { title: test });
    expect(clean([shown('Full blood count')])).toHaveLength(1);
    // Its name still hides it; a code that is not a UUID, or a UUID under another code system, is still read.
    expect([isSensitiveTest('Determine HIV 1/2', code, 'HID-FACILITY'), isSensitiveTest('Full blood count', 'HIV-AB', 'HID-FACILITY'),
      isSensitiveTest('Full blood count', code, 'LOCAL')]).toEqual([true, true, true]);
  });
});

// Ola's decision as clinical owner (#258, 26 Nov 2026): an initialism's letters may be set apart by any marks or none
// (dot, hyphen, space, en dash), then digits may follow (since 27 Nov, digits only: see the next block). BRCA joins the
// initialisms. GAD counts only with its number. The kit names take any marks between their parts, and "Determine" may
// run on ("DetermineHIV"). lab-api builds the same pattern string (its spec compares the two).
describe('0165: any marks between the letters of an initialism, BRCA, numbered GAD and kit names (S4)', () => {
  const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const lab = (test: string) => record('lab_result', { test, codeSystem: 'HID-FACILITY', code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01',
    specimen: 'Blood', resultType: 'text', textValue: 'Synthetic value', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' },
  { title: test });
  const request = (test: string) => record('investigation', { ...completed, test, codeSystem: 'HID-FACILITY',
    code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01', status: 'completed' }, { title: test });
  const diagnosis = (condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem: 'LOCAL', code: 'X1', condition,
    clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, { title: condition });
  const HIDDEN = ['H-I-V', 'h.i.v', 'H.I.V1', 'HIV1', 'C.D4', 'CD.4', 'C-D-4', 'C D 4', 'cd4 count', 'V-D-R-L', 'V.D.R.L.', 'R.V.S', 'R-V-S',
    'H.C.V', 'H-B-V', 'B.R.C.A.', 'BRCA1', 'G.A.D.-7', 'GAD-7', 'Uni.Gold', 'Uni  Gold', 'Uni\u2013Gold', 'UniGold', 'Stat.Pak', 'Stat-Pak',
    'Ora.Quick', 'OraQuick HIV self-test', 'DetermineHIV', 'Determine HIV 1/2', 'P.H.Q.-9'];
  const SHOWN = ['Full blood count', 'Haemoglobin', 'Malaria parasite', 'Urinalysis', 'Anti-GAD antibody',
    'GAD (glutamic acid decarboxylase) antibody', 'Fasting blood sugar', 'Stat dose', 'Gold standard culture', 'Statin level',
    'Liver function test', 'Electrolytes'];

  it('builds each initialism form by one rule: marks or none between the letters, then digits', () => {
    expect(initialismForm('rvs')).toBe('r[^a-z0-9]*v[^a-z0-9]*s[0-9]*');
    expect(initialismForm('hiv')).toBe('h[^a-z0-9]*i[^a-z0-9]*v[0-9]*');
    expect(SENSITIVE_TEST_INITIALISMS).toContain('brca');
    expect(SENSITIVE_TEST_INITIALISMS).not.toContain('gad');
    for (const letters of SENSITIVE_TEST_INITIALISMS) expect(SENSITIVE_TEST_SQL_PATTERN).toContain(`|${initialismForm(letters)}`);
    // Since Ola's call 3 for round 2 and its review the kit is a whole word, or run on into anything but the everyday
    // "determined", "determinedly" and "determines" (ehr-api's block on call 3, below).
    for (const fragment of ['g[^a-z0-9]*a[^a-z0-9]*d[^a-z0-9]*[27]',
      'determine(?:[a-ce-qt-z0-9][a-z0-9]*|r[a-z0-9]*|s[a-z0-9]+|d(?:[a-km-z0-9][a-z0-9]*|l(?:[a-xz0-9][a-z0-9]*|y[a-z0-9]+)?))?',
      'determined[^a-z0-9]*(?:(?:results?|(?:1st|first)[^a-z0-9]*(?:line|tests?))[^a-z0-9]*)?(?:non[^a-z0-9]*)?(?:reactive|n?r|ve)', 'uni[^a-z0-9]*gold', 'stat[^a-z0-9]*pac?k', 'ora[^a-z0-9]*quick'])
      expect(SENSITIVE_TEST_SQL_PATTERN).toContain(`|${fragment}|`);
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain("'");
  });

  it.each(HIDDEN)('%j is hidden: by the policy, by the SQL pattern, as a result and as a request', (name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
    expect(clean([lab(name), request(name)])).toEqual([]);
  });

  it.each(SHOWN)('%j is still shown, as a result and as a request', (name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
    expect(clean([lab(name), request(name)])).toHaveLength(2);
  });

  it.each(['R.V.D.', 'R-V-D', 'P.M.T.C.T.', 'P-T-S-D', 'O.C.D.'])('a diagnosis named %j is hidden', (condition) => {
    expect(clean([diagnosis(condition)])).toEqual([]);
  });

  it('keeps a diagnosis named "Anaemia"', () => {
    expect(clean([diagnosis('Anaemia')])).toHaveLength(1);
  });
});

// Ola's decision as clinical owner (#258, 27 Nov 2026), made the same way in lab-api: fewer false positives, and the
// names and spellings that were missed. A set-apart initialism takes digits only ("H.I.V1"), so "Hb value" is no longer
// read as H-B-V; GAD counts only as GAD-2 or GAD-7. lab-api builds the same pattern string (its spec compares the two).
describe('0165: fewer false positives, and the missing names and spellings (S4)', () => {
  const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const lab = (test: string) => record('lab_result', { test, codeSystem: 'HID-FACILITY', code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01',
    specimen: 'Blood', resultType: 'text', textValue: 'Synthetic value', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' },
  { title: test });
  const request = (test: string) => record('investigation', { ...completed, test, codeSystem: 'HID-FACILITY',
    code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01', status: 'completed' }, { title: test });
  const diagnosis = (condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem: 'LOCAL', code: 'X1', condition,
    clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, { title: condition });
  const rx = (medication: string) => record('prescription', { ...completed, medication, status: 'active' }, { title: medication });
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
      '(?:beta|b|urine|serum)?hcgs?', '[ft]?psas?', 'stis?', 'stds?', 'vls?', 'h[^a-z0-9]*p[^a-z0-9]*v[0-9]*'])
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
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain("'");
  });

  it.each(PARTS.map(parts => [parts.join(' '), parts] as const))(
    '%j is hidden with any separator between its parts: by the policy, by the SQL pattern, as a result and as a request', (_name, parts) => {
      for (const name of SEPARATORS.map(separator => parts.join(separator))) {
        expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
        expect(clean([lab(name), request(name)])).toEqual([]);
      }
    });

  it.each(NAMES)('%j is hidden: by the policy, by the SQL pattern, as a result and as a request', (name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
    expect(clean([lab(name), request(name)])).toEqual([]);
  });

  it.each(SHOWN)('%j is shown, as a result and as a request', (name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
    expect(clean([lab(name), request(name)])).toHaveLength(2);
  });

  it('shows a diagnosis named "Low Hb, vomiting" again', () => {
    expect(clean([diagnosis('Low Hb, vomiting')])).toHaveLength(1);
  });

  it('keeps the genotype tests out of the condition list: a diagnosis of sickle cell disease is shown, as it was before', () => {
    // Before this change no fragment matched "Sickle cell disease" either. The sickle cell test names are test names only.
    expect(clean([diagnosis('Sickle cell disease'), diagnosis('Sickle cell anaemia'), diagnosis('Sickle cell screening')])).toHaveLength(3);
    // As a test name, "Sickle cell" with or without a test word is hidden since Ola's list of 7 Dec 2026 (the last block).
    expect([isSensitiveTest('Sickle cell screening'), isSensitiveTest('Sickle cell disease')]).toEqual([true, true]);
    // The pregnancy test names are for tests only; the condition list still hides a pregnancy by 'pregnan[a-z]*'.
    expect(clean([diagnosis('Pregnancy'), diagnosis('Ectopic pregnancy')])).toEqual([]);
  });

  it('judges a prescription of "Pregabalin" by the medicine list alone, which this change leaves as it was', () => {
    expect(clean([rx('Pregabalin 75 mg capsules')])).toHaveLength(1);
    expect(clean([rx('TDF/3TC/DTG')])).toEqual([]);
  });
});

// Ola's second decision as clinical owner (#258, 27 Nov 2026), made the same way in lab-api. First, every name of a
// national lab test that the list hides by one of its names is hidden too (the walk below); then more names, the
// genotype and pregnancy tests by their test names only, and fewer false positives ("Chlamydophila", "TP & PA",
// "Pregnenolone"). Diagnoses: the multi-word condition words take any marks between their words.
describe('0165: every name of the sensitive national tests, more names, fewer false positives (S4)', () => {
  const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const lab = (test: string) => record('lab_result', { test, codeSystem: 'HID-FACILITY', code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01',
    specimen: 'Blood', resultType: 'text', textValue: 'Synthetic value', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' },
  { title: test });
  const request = (test: string) => record('investigation', { ...completed, test, codeSystem: 'HID-FACILITY',
    code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01', status: 'completed' }, { title: test });
  const diagnosis = (condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem: 'LOCAL', code: 'X1', condition,
    clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, { title: condition });
  // The national tests the list hides, each with all its names (code list c68ef594 and seed eff9ba67).
  const national: { items: { id: string; names: string[] }[] } = JSON.parse(
    readFileSync(join(__dirname, '../../../test/fixtures/national-sensitive-lab-tests.json'), 'utf8'));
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
  const hidden = (name: string) => isSensitiveTest(name) && sql.test(name);

  // The ambiguous names of two sensitive national tests are shown, by Ola's third list (27 Nov 2026): "PT", which every
  // clinician reads as prothrombin time (the code list should drop it from LAB-0080; Ola asks for that separately),
  // and LAB-0139's "Wet mount", "Wet prep" and "Saline wet mount", which do not say the sample is vaginal.
  const EXEMPT = ['LAB-0080 PT', 'LAB-0139 Wet mount', 'LAB-0139 Wet prep', 'LAB-0139 Saline wet mount'];

  it('walks the national list: no name of a sensitive national test is shown, but the four ambiguous names', () => {
    expect(national.items.length).toBeGreaterThanOrEqual(33);
    const shown = national.items.flatMap(item => item.names.filter(name => !hidden(name)).map(name => `${item.id} ${name}`));
    expect(shown).toEqual(EXEMPT);
    for (const item of national.items) {
      const names = item.names.filter(name => !EXEMPT.includes(`${item.id} ${name}`));
      expect(clean(names.flatMap(name => [lab(name), request(name)]))).toEqual([]);
    }
  });

  it('hides "Serum PT", a name of the national serum pregnancy test; "PT" alone is shown (the next block)', () => {
    expect(['Serum PT', 'Urine PT'].map(hidden)).toEqual([true, true]);
    expect(['PT', 'Prothrombin time (PT)', 'PT/INR', 'Prothrombin time', 'INR', 'International normalised ratio']
      .map(name => isSensitiveTest(name) || sql.test(name))).toEqual([false, false, false, false, false, false]);
  });

  it('builds the pattern as decided', () => {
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
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain("'");
  });

  it.each(PARTS.map(parts => [parts.join(' '), parts] as const))(
    '%j is hidden with any separator between its parts: by the policy, by the SQL pattern, as a result and as a request', (_name, parts) => {
      for (const name of SEPARATORS.map(separator => parts.join(separator))) {
        expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
        expect(clean([lab(name), request(name)])).toEqual([]);
      }
    });

  it.each(WORDS_APART.map(parts => [parts.join(' '), parts] as const))('%j is hidden with any marks between its words', (_name, parts) => {
    for (const name of MARKS.map(separator => parts.join(separator))) expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
  });

  it.each(NAMES)('%j is hidden: by the policy, by the SQL pattern, as a result and as a request', (name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
    expect(clean([lab(name), request(name)])).toEqual([]);
  });

  it.each(SHOWN)('%j is shown, as a result and as a request', (name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
    expect(clean([lab(name), request(name)])).toHaveLength(2);
  });

  it('shows the diagnoses "Sickle cell disease" and "Pneumonia due to Chlamydophila pneumoniae"; hides a PMTCT diagnosis as before', () => {
    expect(clean([diagnosis('Sickle cell disease'), diagnosis('Pneumonia due to Chlamydophila pneumoniae')])).toHaveLength(2);
    expect(clean([diagnosis('PMTCT'), diagnosis('P.M.T.C.T.'), diagnosis('Chlamydia trachomatis infection')])).toEqual([]);
    // The genotype and pregnancy test names are for tests only.
    expect(clean([diagnosis('Haemoglobin variant'), diagnosis('Sickling disorder')])).toHaveLength(2);
  });

  // "Ca" and a cancer site, and C section, take narrower marks since Ola's third list (the next block).
  it.each([['Self', 'harm'], ['Ante', 'natal'], ['Post', 'natal'], ['Post', 'partum'], ['Carcinoma in', 'situ'],
    ['Eating', 'disorder'], ['Alcohol', 'abuse'], ['Drug', 'abuse'], ['Post', 'traumatic'], ['Anorexia', 'nervosa'],
    ['Genital', 'warts'], ['Granuloma', 'inguinale'], ['Pre', 'eclampsia']].map(parts => [parts.join(' '), parts] as const))(
    'hides a diagnosis of %j with any separator between its words', (_name, parts) => {
      expect(clean(SEPARATORS.map(separator => diagnosis(parts.join(separator))))).toEqual([]);
    });
});

// Ola's third decision as clinical owner (#258, 27 Nov 2026), made the same way in lab-api. No common routine test is
// hidden by mistake: "PT" (prothrombin time), a wet mount that is not vaginal, a glucose "via test strip", flow
// cytometry, and the diagnoses "Low Ca, renal failure" and "Grade C. Section 2". And the remaining clear misses are
// hidden: Pap, advanced HIV disease tests, hepatitis A, STI syndromes, HIV programme tests, tumour markers, psychiatric
// drug levels, relationship and assault tests, and the antiretrovirals and hepatitis antivirals the medicine list missed.
describe('0165: no routine tests hidden, the remaining clear misses (S4)', () => {
  const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const lab = (test: string) => record('lab_result', { test, codeSystem: 'HID-FACILITY', code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01',
    specimen: 'Blood', resultType: 'text', textValue: 'Synthetic value', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' },
  { title: test });
  const request = (test: string) => record('investigation', { ...completed, test, codeSystem: 'HID-FACILITY',
    code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01', status: 'completed' }, { title: test });
  const diagnosis = (condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem: 'LOCAL', code: 'X1', condition,
    clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, { title: condition });
  const rx = (medication: string) => record('prescription', { ...completed, medication, status: 'active' }, { title: medication });
  const fragments = `|${SENSITIVE_TEST_SQL_PATTERN.slice('(^|[^a-z0-9])(?:'.length, -')($|[^a-z0-9])'.length)}|`;
  // Each name is written with a space, a dot, a hyphen, an en dash, a slash and nothing between its parts.
  const SEPARATORS = [' ', '.', '-', '–', '/', ''];
  const PARTS = [
    // A1: the pregnancy tests' own PT names stay hidden.
    ['Serum', 'PT'], ['Urine', 'PT'],
    // A2: vaginal wet mounts.
    ['Vaginal', 'wet', 'mount'], ['Vaginal', 'wet', 'prep'], ['HVS', 'wet', 'prep'], ['HVS', 'wet', 'preparation'], ['High', 'vaginal', 'wet', 'prep'],
    ['High', 'vaginal', 'swab', 'wet', 'mount'], ['HVS', 'saline', 'wet', 'prep'], ['Vaginal', 'KOH', 'wet', 'mount'], ['TV', 'wet', 'mount'],
    ['TV', 'wet', 'prep'],
    // A3 and A4: VIA with VILI or as a screen; immunophenotyping.
    ['VIA', 'VILI'], ['VIA', 'and', 'VILI'], ['VIA', 'screening'], ['Immuno', 'phenotyping'],
    // B6: Pap.
    ['Paps', 'smear'], ['PAPS', 'smear'], ['Paps', 'test'], ['Pap', 'test'],
    // B7: advanced HIV disease.
    ['Alere', 'LAM'], ['Urine', 'LAM'], ['Crypto', 'Ag'], ['Crypto', 'antigen'], ['CSF', 'crypto'], ['India', 'ink'],
    // B8: hepatitis A, bone marrow.
    ['Hep', 'A'], ['Hep', 'A IgM'], ['Hep', 'A screen'], ['BM', 'aspirate'], ['BM', 'aspiration'], ['Bone', 'marrow', 'aspiration'],
    ['Bone', 'marrow', 'trephine'], ['Bone', 'marrow', 'biopsy'],
    // B10: HIV programme tests.
    ['PrEP', 'labs'], ['PrEP', 'screening'], ['PrEP', 'monitoring'], ['PrEP', 'baseline'], ['ART', 'monitoring'], ['ART', 'labs'],
    // B11: tumour markers.
    ['HE', '4'], ['Cyfra', '21', '1'], ['SCC', 'antigen'], ['SCC', 'Ag'], ['CA', '242'], ['Chromogranin', 'A'], ['Leukaemia', 'panel'],
    ['Leukemia', 'panel'], ['Lymphoma', 'panel'], ['Free', 'light', 'chains'],
    // B12: psychiatric drug levels.
    ['Lithium', 'level'], ['Lithium', 'assay'], ['Clozapine', 'level'],
    // B13: relationship and assault tests.
    ['Maternity', 'test'], ['Sibling', 'DNA'], ['DNA', 'relationship test'], ['DNA', 'kinship test'], ['Kinship', 'test'],
    ['Sexual', 'assault'], ['Rape', 'kit'], ['Forensic', 'swab'], ['Forensic', 'swabs']];
  // A word between, or words that must stand apart: any marks, but not run together.
  const MARKS = [' ', '.', '-', '–', '/', ' - '];
  const WORDS_APART = [['HVS', 'for', 'wet', 'prep'], ['Vaginal', 'swab', 'wet', 'prep'], ['Wet', 'mount', 'HVS'], ['Wet', 'prep', 'vaginal'],
    ['Wet', 'prep', 'for', 'TV'],
    ['Wet', 'mount', 'for', 'vaginal', 'discharge'], ['Wet', 'prep', 'of', 'high', 'vaginal', 'swab'], ['CSF', 'India', 'ink'],
    ['Flow', 'cytometry', 'immunophenotyping'], ['ART', 'baseline', 'labs'], ['Maternity', 'DNA', 'test'], ['Kinship', 'DNA', 'test']];
  const NAMES = ['Serum PT', 'Urine P.T', 'U-PT', 'Wet mount (HVS)', 'Wet prep (HVS)', 'TV wet mount', 'Wet prep for TV', 'VIA/VILI', 'VIA & VILI', 'VILI', 'VIA screening',
    'Immunophenotyping', 'Paps smear', 'PAPS smear', 'Paps test', 'PAPs', 'Paps', "Pap's smear", "PAP's", 'Pap smear',
    'LAM', 'LAM test', 'Urine LAM', 'AlereLAM', 'Determine TB LAM', 'Crypto Ag', 'Crypto antigen', 'Serum crypto Ag', 'CSF crypto',
    'India ink', 'India ink stain', 'India ink for Cryptococcus', 'CSF India ink', 'Hep A', 'Hep A IgM', 'Hep A screen', 'HepA', 'Clamydia',
    'Clamydia trachomatis', 'BJP', 'Urine BJP', 'BM aspirate', 'BM aspiration', 'Bone marrow trephine', 'Bone marrow aspiration',
    'PrEP labs', 'PrEP screening', 'PrEP monitoring', 'PrEP baseline labs', 'ART monitoring', 'ART labs', 'HTS', 'VCT', 'PITC', 'HTS test',
    'HE4', 'ROMA', 'ROMA index', 'NSE', 'Cyfra', 'Cyfra 21-1', 'CYFRA 21.1', 'SCC antigen', 'SCC Ag', 'CA 242', 'Chromogranin',
    'Chromogranin A', 'Leukaemia panel', 'Leukemia panel', 'Lymphoma panel', 'Free light chains', 'Serum free light chains',
    'Lithium level', 'Lithium assay', 'Clozapine', 'Clozapine level', 'Maternity test', 'Sibling DNA', 'DNA relationship test',
    'DNA kinship test', 'Kinship test', 'Paternity test', 'Sexual assault', 'Sexual assault kit', 'Rape kit', 'Forensic swab', 'Forensic swabs'];
  // Ola's list of names that must be shown, and names near the new words. The shown lists of the last three decisions
  // are in the blocks above and still pass.
  const SHOWN = [
    // A1: prothrombin time ("PT"), however it is written.
    'PT', 'PT/INR', 'PT/APTT', 'PT & APTT', 'Clotting screen: PT, APTT', 'Coagulation profile (PT, APTT, INR)', 'Prothrombin time (PT)',
    'PT ratio', 'PT and INR', 'PT, PTT', 'PT (prothrombin time)', 'Pre-op bloods (FBC, E/U/Cr, PT/INR)', 'Prothrombin time', 'INR',
    // A2: wet mounts that are not vaginal, and the three that do not say.
    'Wet mount', 'Wet prep', 'Saline wet mount', 'Stool wet mount', 'Stool wet prep', 'Stool microscopy (wet mount)', 'Urine wet mount',
    'Urine wet prep', 'KOH wet mount', 'KOH wet prep', 'Skin scraping KOH wet mount', 'Skin wet mount', 'Skin snip wet mount',
    'Semen wet preparation', 'Semen wet mount', 'Hanging drop wet mount (cholera)', 'Sputum wet mount', 'Wet preparation', 'KOH prep',
    'Stool prep',
    // A3: VIA alone, a VIA test, and "via" as a word.
    'VIA', 'VIA test', 'Glucose via test strip', 'Blood sugar via test strip', 'Malaria via test kit',
    // A4: flow cytometry.
    'Reticulocyte count by flow cytometry', 'Flow cytometry', 'Platelet count by flow cytometry', 'Flow cytometry crossmatch',
    'HLA-B27 by flow cytometry', 'CD34 count',
    // Near the new words, and untouched names.
    'Lyme serology', 'Beta-2 microglobulin', 'Beta 2 microglobulin', 'TB LAMP', 'TB-LAMP', 'Malaria LAMP', 'Lamotrigine level',
    'Cryptosporidium antigen', 'Cryptosporidium', 'Hepcidin', 'Heparin level', 'Hepatic function panel', 'Bone marrow', 'BMI', 'Bowel prep',
    'Arterial blood gas', 'Lithium heparin', 'Free T4', 'Chromium', 'Papain', 'Ribavirin level', 'Isoniazid level'];
  // "Forensic toxicology" was in SHOWN until Ola's list of 7 Dec 2026, which hides toxicology alone (the last block).
  // "Serum lithium" was in SHOWN until Ola's fourth list (27 Nov 2026), which hides a serum lithium level (the next block).
  const hidden = (name: string) => isSensitiveTest(name) && sql.test(name);

  // "Pap" alone came back in Ola's fifth list (27 Nov 2026), and "Paps" alone stays a test word ('paps'; the last block).
  it('builds the pattern as decided: the routine-test fragments are gone, the new ones are whole alternatives', () => {
    for (const fragment of ['pt', 'wet[^a-z0-9]*(?:mount|prep)[a-z]*', 'flow[^a-z0-9]*cytometr[a-z]*', 'via[^a-z0-9]*(?:tests?|screen[a-z]*)',
      'pap[^a-z0-9]*smears?', 'hep[^a-z0-9]*[bcde](?:[^a-z0-9]*[sec])?(?:[^a-z0-9]*a[gb])?'])
      expect([fragment, fragments.includes(`|${fragment}|`)]).toEqual([fragment, false]);
    for (const fragment of ['(?:serum|urine)[^a-z0-9]*p[^a-z0-9]*t', 'lam', 'pap', 'paps', 'paps?[^a-z0-9]*(?:smears?|tests?)',
      '(?:vaginal|hvs|high[^a-z0-9]*vaginal(?:[^a-z0-9]*swab)?)[^a-z0-9]*(?:(?:saline|koh)[^a-z0-9]*)?wet[^a-z0-9]*(?:mount|prep[a-z]*)',
      'via[^a-z0-9]*(?:and[^a-z0-9]*)?vili', 'vili', 'via[^a-z0-9]*screen[a-z]*', 'immuno[^a-z0-9]*phenotyp[a-z]*',
      'hep[^a-z0-9]*[abcde](?:[^a-z0-9]*[sec])?(?:[^a-z0-9]*a[gb])?', 'clam[iy]d[a-z]*', 'bjps?', 'india[^a-z0-9]*ink', 'hts', 'vct', 'pitc',
      'roma', 'nse', 'he[^a-z0-9]*4'])
      expect([fragment, fragments.includes(`|${fragment}|`)]).toEqual([fragment, true]);
    // No fragment hides every word that ends in a short stem: '[a-z]*' before a stem comes only before a long one.
    expect(fragments.match(/\|\[a-z\]\*[a-z]{0,6}(?![a-z])/g)).toBeNull();
    expect(SENSITIVE_TEST_SQL_PATTERN.match(/\(\?[^:]/g)).toEqual(['(?!']);
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain("'");
  });

  it.each(PARTS.map(parts => [parts.join(' '), parts] as const))(
    '%j is hidden with any separator between its parts: by the policy, by the SQL pattern, as a result and as a request', (_name, parts) => {
      for (const name of SEPARATORS.map(separator => parts.join(separator))) {
        expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
        expect(clean([lab(name), request(name)])).toEqual([]);
      }
    });

  it.each(WORDS_APART.map(parts => [parts.join(' '), parts] as const))('%j is hidden with any marks between its words', (_name, parts) => {
    for (const name of MARKS.map(separator => parts.join(separator))) expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
  });

  it.each(NAMES)('%j is hidden: by the policy, by the SQL pattern, as a result and as a request', (name) => {
    expect([name, hidden(name)]).toEqual([name, true]);
    expect(clean([lab(name), request(name)])).toEqual([]);
  });

  it.each(SHOWN)('%j is shown, as a result and as a request', (name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
    expect(clean([lab(name), request(name)])).toHaveLength(2);
  });

  // PID left this list in Ola's fourth list (27 Nov 2026): as a diagnosis it is shown (the next block).
  it.each([['Sexually', 'transmitted', 'infection'], ['Sexually', 'transmitted', 'diseases'], ['Urethral', 'discharge'], ['Genital', 'ulcer'],
    ['Genital', 'ulcers'], ['Genital', 'ulcer', 'disease'], ['Vaginal', 'discharge', 'syndrome'], ['Pelvic', 'inflammatory', 'disease'],
    ['Lower', 'abdominal', 'pain', 'syndrome'], ['Retro', 'positive'], ['Retroviral', 'positive'], ['HIV', 'exposed', 'infant'],
    ['G', 'U', 'D'], ['H', 'E', 'I'], ['Hep', 'A']].map(parts => [parts.join(' '), parts] as const))(
    'hides a diagnosis of %j with any separator between its words', (_name, parts) => {
      expect(clean(SEPARATORS.map(separator => diagnosis(parts.join(separator))))).toEqual([]);
    });

  it('hides the misspelt pregnancies, GUD and HEI as diagnoses; LAM alone is a test word only', () => {
    expect(clean(['Pregancy', 'Pregnency', 'Prenancy', 'Pragnancy', 'Pregancy induced hypertension', 'GUD', 'HEI', 'STI',
      'Wet mount positive for TV']
      .map(diagnosis))).toEqual([]);
    expect(clean(['Lactational amenorrhoea method (LAM)', 'LAM', 'Prolapsed intervertebral disc', 'Retrosternal chest pain', 'Malaria']
      .map(diagnosis))).toHaveLength(5);
  });

  // "C.section" and "Ca/renal" moved to the hidden list in Ola's fourth list (27 Nov 2026): one slash or dot alone between
  // C and section, or between Ca and a site, hides them too (the next block). Ola's fifth list showed "Ca/renal" again:
  // after marks other than spaces or hyphens, renal, kidney, bone and liver are not read as cancer sites (the last block).
  it('keeps the narrower marks of "Ca" and a cancer site, and of C section: spaces or hyphens (and a dot after Ca) hide them', () => {
    for (const separator of [' ', '-', '  ', ' - '])
      for (const parts of [['Ca', 'breast'], ['Ca', 'of', 'the', 'cervix'], ['Breast', 'Ca'], ['Head and neck', 'Ca'], ['CA', 'cx']])
        expect([parts.join(separator), clean([diagnosis(parts.join(separator))])]).toEqual([parts.join(separator), []]);
    expect(clean(['Ca. breast', 'Ca. of the cervix', 'Head-and-neck Ca', 'C-section', 'C section', 'Csection', 'C.section']
      .map(diagnosis))).toEqual([]);
    expect(clean(['Low Ca, renal failure', 'Renal (Ca) stones', 'Grade C. Section 2', 'Low Ca level', 'Ca/renal'].map(diagnosis))).toHaveLength(5);
  });

  describe('medicines (prescriptions)', () => {
    const NEW = ['didanosine', 'stavudine', 'indinavir', 'nelfinavir', 'saquinavir', 'fosamprenavir', 'tipranavir', 'etravirine', 'doravirine',
      'maraviroc', 'enfuvirtide', 'bictegravir', 'elvitegravir', 'islatravir', 'lenacapavir', 'entecavir', 'adefovir', 'telbivudine',
      'sofosbuvir', 'daclatasvir', 'ledipasvir', 'velpatasvir', 'voxilaprevir', 'glecaprevir', 'pibrentasvir', 'elbasvir', 'grazoprevir',
      'simeprevir'];
    // The national medicine rows (code list c68ef594) that name one of them, or the HIV prophylaxis tablet, and the
    // rows near them that stay shown.
    const NATIONAL_HIDDEN = ['didanosine', 'indinavir', 'entecavir', 'daclatasvir', 'daclatasvir + sofosbuvir', 'sofosbuvir',
      'sofosbuvir + velpatasvir', 'glecaprevir + pibrentasvir', 'ledipasvir + sofosbuvir',
      'isoniazid + pyridoxine + sulfamethoxazole + trimethoprim'];
    const NATIONAL_SHOWN = ['ribavirin', 'isoniazid', 'sulfamethoxazole + trimethoprim', 'isoniazid + rifapentine', 'isoniazid + rifampicin',
      'isoniazid + pyrazinamide + rifampicin', 'isoniazid + rifampicin + ethambutol + pyrazinamide', 'ethambutol + isoniazid',
      'ethambutol + isoniazid + rifampicin', 'pyridoxine'];

    it.each(NEW)('hides %j as a prescription, however it is written', (name) => {
      const upper = name[0]!.toUpperCase() + name.slice(1);
      expect(clean([rx(name), rx(upper), rx(name.toUpperCase()), rx(`${upper} 100 mg tablets`)])).toEqual([]);
    });

    it('hides the combinations and the HIV prophylaxis tablet (isoniazid with sulfamethoxazole or co-trimoxazole, Q-TIB)', () => {
      for (const medication of ['Sofosbuvir/velpatasvir 400/100 mg', 'Glecaprevir/pibrentasvir', 'Elbasvir-grazoprevir',
        'Bictegravir/emtricitabine/tenofovir alafenamide', 'Adefovir dipivoxil 10 mg', 'Isoniazid/pyridoxine/sulfamethoxazole/trimethoprim',
        'Isoniazid 300 mg + pyridoxine 25 mg + sulfamethoxazole 800 mg + trimethoprim 160 mg tablet',
        'Sulphamethoxazole + trimethoprim + isoniazid + pyridoxine', 'Co-trimoxazole + isoniazid + pyridoxine', 'Isoniazid+sulfamethoxazole',
        'Q-TIB', 'QTIB', 'Q TIB 1 tablet daily']) expect([medication, clean([rx(medication)])]).toEqual([medication, []]);
    });

    it('hides every national medicine row that names one of them', () => {
      expect(clean(NATIONAL_HIDDEN.map(rx))).toEqual([]);
    });

    it('shows ribavirin (also for Lassa fever), isoniazid alone and co-trimoxazole alone, and the national rows near them', () => {
      for (const medication of ['Ribavirin 200 mg', 'Isoniazid 300 mg', 'Cotrimoxazole 960 mg', 'Co-trimoxazole 960 mg',
        'Isoniazid + pyridoxine', 'Lithium carbonate 400 mg', 'Clozapine 25 mg', ...NATIONAL_SHOWN])
        expect([medication, clean([rx(medication)]).length]).toEqual([medication, 1]);
    });
  });
});

// Ola's fourth decision as clinical owner (#258, 27 Nov 2026), made the same way in lab-api. PID and PAPS as diagnoses
// are shown; the obstetric spellings are back ("C/Section", "Ca/Cx", "Previous CS"); and the last clear misses are
// hidden: assault, advanced HIV disease, STI syndromes and tests, pregnancy shorthand, tumour markers and lithium
// levels by more names, and more antiretrovirals and hepatitis antivirals.
describe('0165: PID and PAPS shown, obstetric spellings back, the last clear misses (S4)', () => {
  const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const lab = (test: string) => record('lab_result', { test, codeSystem: 'HID-FACILITY', code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01',
    specimen: 'Blood', resultType: 'text', textValue: 'Synthetic value', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' },
  { title: test });
  const request = (test: string) => record('investigation', { ...completed, test, codeSystem: 'HID-FACILITY',
    code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01', status: 'completed' }, { title: test });
  const diagnosis = (condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem: 'LOCAL', code: 'X1', condition,
    clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, { title: condition });
  const rx = (medication: string) => record('prescription', { ...completed, medication, status: 'active' }, { title: medication });
  const hidden = (name: string) => isSensitiveTest(name) && sql.test(name);
  // Each name is written with a space, a dot, a hyphen, an en dash, a slash and nothing between its parts; words that
  // must stand apart take any marks, but are not run together.
  const SEPARATORS = [' ', '.', '-', '–', '/', ''];
  const MARKS = [' ', '.', '-', '–', '/', ' - '];
  const forms = (parts: readonly string[], separators: readonly string[]) => separators.map(separator => parts.join(separator));

  // Tests, as results and requests.
  const TEST_PARTS = [
    // A2: a Pap or Paps smear or test stays hidden everywhere; Papanicolaou (B10).
    ['Paps', 'smear'], ['PAPS', 'smear'], ['Paps', 'test'], ['Papanicolaou', 'smear'],
    // B6: assault.
    ['Sexual', 'abuse'], ['Sexual', 'violence'], ['Sexual', 'assault'], ['S', 'G', 'B', 'V'], ['G', 'B', 'V'],
    // B8: STI tests.
    ['Urethral', 'swab'], ['G', 'N', 'I', 'D'], ['Clamidia', 'trachomatis'],
    // B10: lithium levels. Serum, plasma or blood lithium left this list in Ola's fifth list (27 Nov 2026): they read the
    // lithium heparin tube as a lithium test, so "Serum lithium" is shown (the last block).
    ['Lithium', 'serum'], ['Lithium', 'plasma'], ['Lithium', 'level'], ['Lithium', 'assay'], ['Lithium', 'moles'],
    // B10: VIA written out, tumour markers, bone marrow, maternity DNA, HIV programme tests.
    ['Visual', 'inspection', 'with', 'acetic', 'acid'], ['Visual', 'inspection', 'acetic', 'acid'], ['Visual', 'inspection', 'with', 'Lugol', 'iodine'],
    ['Neuron', 'specific', 'enolase'], ['Neurone', 'specific', 'enolase'], ['Squamous', 'cell', 'carcinoma', 'antigen'],
    ['Cytokeratin', '19', 'fragment'], ['Free', 'kappa'], ['Free', 'lambda'], ['Leukaemia', 'screen'], ['Leukemia', 'screen'],
    ['Lymphoma', 'screen'], ['Maternity', 'DNA'], ['Maternity', 'DNA', 'test'], ['ART', 'baseline', 'tests'], ['ART', 'baseline', 'labs'],
    ['PEP', 'baseline']];
  const TEST_WORDS_APART = [['Gram', 'stain', 'for', 'GNID'], ['Child', 'sexual', 'abuse'], ['Alleged', 'rape'], ['Urethral', 'swab', 'for', 'Gram', 'stain'],
    ["Visual", "inspection", "with", "Lugol's", "iodine"], ['Free', 'kappa', 'lambda', 'ratio'], ['Free', 'kappa', 'light', 'chains'],
    ['Serum', 'lithium', 'level'], ['PEP', 'baseline', 'tests']];
  // Test words only: shown as diagnoses ("Raised PAPs"), hidden as test names. "Pap" alone is hidden as a diagnosis too
  // since Ola's fifth list (27 Nov 2026), and "Serum lithium" is shown (the last block).
  const TEST_ONLY_NAMES = ['PAPs', 'Paps', 'Lithium, serum', 'Serum lithium level', 'Lithium [Moles/volume] in Serum or Plasma',
    'Lithium levels'];
  const TEST_NAMES = [...TEST_ONLY_NAMES, 'Pap', "Pap's", 'Paps smear', 'PAPS smear', 'Paps test', 'Papanicolaou', 'Papanicolaou test',
    'Rape', 'Raped', 'Rapes', 'Defilement', 'Child sexual abuse', 'SGBV', 'GBV', 'S.G.B.V', 'Rape kit',
    'Urethral swab', 'Urethral swab M/C/S', 'GNID', 'Gram stain for GNID', 'G.N.I.D.', 'Clamidia', 'Clamydia',
    'Visual inspection with acetic acid (VIA)', "Visual inspection with Lugol's iodine", 'Neuron-specific enolase', 'Squamous cell carcinoma antigen',
    'Cytokeratin 19 fragment', 'Free kappa/lambda ratio', 'Free lambda light chains', 'Serum free kappa and lambda', 'Leukaemia screen',
    'Lymphoma screen', 'BMAT', 'BMB', 'Maternity DNA', 'Maternity DNA test', 'ART baseline tests', 'ART baseline labs', 'PEP baseline'];
  // Ola's list of tests that must be shown, and names near the new words. The shown lists of the last decisions are in
  // the blocks above and still pass. ("Serum lithium", hidden by this decision, is shown again by the fifth.)
  const TEST_SHOWN = ['Grape juice', 'Rapeseed oil', 'Grapefruit', 'Skin scrape', 'Rapid malaria test', 'Lithium heparin', 'Lithium heparin tube',
    'Lithium', 'Culture and sensitivity (C/S)', 'Urine M/C/S', 'C/S', 'Kappa', 'Lambda', 'Free T4', 'Light chain', 'Visual acuity',
    'Squamous epithelial cells', 'Maternity', 'ART', 'PEP', 'Pepsinogen', 'BM', 'Bone marrow', 'Nasal swab', 'Gram stain', 'Papain', 'Papilla',
    'PID', 'Sexual health', 'Paraprotein', 'G6PD', 'Prolactin'];

  // Diagnoses (the condition list reads the shared test list too).
  const CONDITION_PARTS = [
    // A1 and A2: pelvic inflammatory disease written out, and a Pap or Paps smear or test.
    ['Pelvic', 'inflammatory', 'disease'], ['Pelvic', 'inflammatory', 'diseases'], ['Paps', 'smear'], ['PAPS', 'smear'], ['Paps', 'test'],
    // B5: retro shorthand.
    ['Retro', 'positive'], ['Retro', 'pos'], ['Retro', 'reactive'], ['Retro', '+ve'], ['Retro', 've'], ['Retroviral', 'pos'],
    ['Retroviral', 'reactive'], ['Retroviral', '+ve'],
    // B6: assault.
    ['Sexual', 'abuse'], ['Sexual', 'violence'], ['Sexual', 'assault'], ['S', 'G', 'B', 'V'], ['G', 'B', 'V'],
    // B7: advanced HIV disease. AHD, PCP, NGU and the pregnancy shorthand are hidden only with their letters together
    // since Ola's fifth list (27 Nov 2026), and PROM not at all (CONDITION_NAMES and the last block).
    ['Cryptococcal', 'meningitis'], ['Crypto', 'meningitis'],
    // B8: STI syndromes.
    ['Inguinal', 'bubo'], ['Scrotal', 'swelling', 'syndrome'], ['Clamidia', 'infection'],
    // B11: pregnancy written in short.
    ['Still', 'birth'], ['Grand', 'multipara'], ['Grand', 'multigravida'], ['G2', 'P1'], ['G3', 'P2'], ['Para', '2'], ['Ruptured', 'ectopic'],
    ['Ectopic', 'ruptured']];
  const CONDITION_WORDS_APART = [['Child', 'sexual', 'abuse'], ['Alleged', 'rape'], ['Pneumocystis', 'pneumonia'], ['Previous', 'CS'],
    ['Previous', 'C/S'], ['Previous', 'caesarean', 'section'], ['Previous', 'cesarean', 'section'], ['Gravida', '2', 'Para', '1']];
  const CONDITION_NAMES = ['Rape', 'Raped', 'Rapes', 'Defilement', 'Cryptococcosis', 'Pneumocystis', 'Pneumocystis jirovecii pneumonia', 'PCP pneumonia',
    'Urethritis', 'Non-specific urethritis', 'Cervicitis', 'Mucopurulent cervicitis', 'Inguinal buboes', 'Clamidia', 'Stillbirth',
    'Fresh stillbirth', 'Breech', 'Breech presentation', 'Grand multipara', 'Grandmultipara', 'Primigravida',
    'Multigravida', 'Hyperemesis gravidarum', 'Gravid uterus', 'Para 1+0', 'G2P1+0', 'G3P2 at 32 weeks', 'Ruptured ectopic',
    'Left tubal ectopic', 'Ectopic (ruptured)', 'Previous caesarean/cesarean section', 'Previous C-section', 'Previous CS x2',
    'Abnormal Paps smear', 'Retro +ve', 'Retroviral positive', 'AHD', 'PCP', 'NGU', 'PPROM', 'PPH', 'APH', 'PIH', 'GDM', 'IUFD'];
  // "Multiparous", "Primiparous" and "Ectopic" alone, and PROM, are shown since Ola's fifth list (the last block).
  // C section: one slash, dot, hyphen or space, or none (Ola's 'c[ /.-]?section').
  const C_SECTION = forms(['C', 'section'], ['/', '.', '-', ' ', '']);
  // "Ca" and a cancer site: the old marks, and one slash or dot alone.
  const CA_SITE = [['Ca', 'breast'], ['Ca', 'Cx'], ['Ca', 'prostate'], ['CA', 'cervix'], ['Ca', 'Prostate']]
    .flatMap(parts => forms(parts, [' ', '-', '  ', ' - ', '. ', '/', '.']));
  const CONDITION_SHOWN = ['Lumbar PID', 'PID L4/L5', 'Prolapsed intervertebral disc (PID)', 'PID (primary immunodeficiency)', 'PID', 'P.I.D.',
    'Primary antiphospholipid syndrome (PAPS)', 'Raised PAPs', 'Pulmonary hypertension (PAPs 50)', 'PAPS', 'Grade C. Section 2',
    'Low Ca, renal failure', 'Renal (Ca) stones', 'Grape juice', 'Rapeseed oil', 'Culture and sensitivity (C/S)', 'Urine M/C/S', 'C/S',
    'Ectopic beats', 'Ectopic atrial tachycardia', 'Ectopic testis', 'Ectopic or pelvic kidney', 'Ventricular ectopics',
    'Para-aortic lymphadenopathy', 'Para ovarian cyst', 'Para-umbilical hernia', 'Paraplegia', 'Lithium toxicity', 'G6PD deficiency',
    'Retrosternal chest pain', 'Retroverted uterus', 'Scrotal swelling', 'Inguinal hernia', 'Bacterial meningitis', 'Pneumonia', "Still's disease",
    'Grand mal seizure', 'Aphasia', 'Previous CSF leak', 'Physical abuse', 'Cryptosporidiosis'];

  // Medicines (B9).
  const BRANDS = ['Biktarvy', 'Dovato', 'Triumeq', 'Tivicay', 'Viread', 'Descovy', 'Epivir', 'Ziagen', 'Odefsey', 'Genvoya', 'Stribild', 'Symtuza',
    'Juluca', 'Cabenuva', 'Apretude', 'Epclusa', 'Harvoni', 'Sovaldi', 'Maviret', 'Mavyret', 'Zepatier', 'Vosevi', 'Baraclude', 'Vemlidy'];
  const JOINERS = [' + ', '+', '/', ' / ', ' & ', ' and '];
  const INH_CTX = [['INH', 'CTX'], ['INH', 'Co-trimoxazole'], ['INH', 'cotrimoxazole'], ['INH 300mg', 'cotrimoxazole 960mg'],
    ['INH 300 mg', 'CTX 960 mg'], ['CTX', 'INH'], ['Co-trimoxazole 960 mg', 'INH 300 mg']];

  // Ola's fifth list (27 Nov 2026) changed some of these fragments: they are checked here as they now stand (the last
  // block has the rest).
  it('builds the patterns as decided: no "[a-z]*" before a short stem in the test, condition or medicine lists', () => {
    const fragments = `|${SENSITIVE_TEST_SQL_PATTERN.slice('(^|[^a-z0-9])(?:'.length, -')($|[^a-z0-9])'.length)}|`;
    for (const fragment of ['paps', 'paps?[^a-z0-9]*(?:smears?|tests?)', 'papanicolaou[a-z]*', 'clam[iy]d[a-z]*', 'urethral[^a-z0-9]*swabs?',
      'rape[sd]?', 'defile[a-z]*', 'sexual[^a-z0-9]*(?:assaults?|abuse|violence)', initialismForm('gbv'), initialismForm('sgbv'),
      initialismForm('gnid'), 'lithium[^a-z0-9]*(?:serum|plasma|levels?|assay|concentrations?|moles)', 'bmats?', 'bmbs?',
      'free[^a-z0-9]*(?:kappa|lambda)', 'pep[^a-z0-9]*(?:labs?|baseline)'])
      expect([fragment, fragments.includes(`|${fragment}|`)]).toEqual([fragment, true]);
    // 'paps' alone is a test word only; PID is no longer a condition initialism.
    expect(SENSITIVE_TEST_SQL_PATTERN.indexOf('|paps|')).toBeGreaterThan(SENSITIVE_TEST_SQL_PATTERN.indexOf(`|${initialismForm('pmtct')}|`));
    expect(SENSITIVE_CONDITION_INITIALISMS).not.toContain('pid');
    expect(SENSITIVE_CONDITION_FRAGMENTS).toEqual(expect.arrayContaining(['c[ /.-]?section', 'g[0-9]+[^a-z0-9]*p[0-9]+',
      'retro[^a-z0-9]*(?:viral[^a-z0-9]*)?(?:positive|pos|reactive|[+]?ve)']));
    // Where a word can start (a fragment, a group or an alternative, or after a mark), '[a-z]*' comes only before a stem
    // of seven letters or more ("[a-z]*carcinoma"), never before a short one: '[a-z]*para' and '[a-z]*gravid[a-z]*' are gone.
    const shortStem = /(?:\||\(\?:|\[\^a-z0-9\][*+?]?)\[a-z\]\*[a-z]{0,6}(?![a-z])/g;
    expect(fragments.match(shortStem)).toBeNull();
    expect(`|${SENSITIVE_CONDITION_FRAGMENTS.join('|')}|`.match(shortStem)).toBeNull();
    expect(`|${SENSITIVE_MEDICINE_FRAGMENTS.join('|')}|`.match(shortStem)).toBeNull();
    expect(SENSITIVE_CONDITION_FRAGMENTS).not.toContain('[a-z]*para');
    expect(SENSITIVE_CONDITION_FRAGMENTS).not.toContain('[a-z]*gravid[a-z]*');
    // One look-ahead in the test pattern, no quote and no backslash in any list.
    expect(SENSITIVE_TEST_SQL_PATTERN.match(/\(\?[^:]/g)).toEqual(['(?!']);
    for (const list of [SENSITIVE_TEST_SQL_PATTERN, SENSITIVE_CONDITION_FRAGMENTS.join('|'), SENSITIVE_MEDICINE_FRAGMENTS.join('|')]) {
      expect(list).not.toContain("'");
      expect(list).not.toContain('\\');
    }
  });

  it.each(TEST_PARTS.map(parts => [parts.join(' '), parts] as const))(
    '%j is hidden with any separator between its parts: by the policy, by the SQL pattern, as a result and as a request', (_name, parts) => {
      for (const name of forms(parts, SEPARATORS)) {
        expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
        expect(clean([lab(name), request(name)])).toEqual([]);
      }
    });

  it.each(TEST_WORDS_APART.map(parts => [parts.join(' '), parts] as const))('%j is hidden with any marks between its words', (_name, parts) => {
    for (const name of forms(parts, MARKS)) expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
  });

  it.each(TEST_NAMES)('%j is hidden: by the policy, by the SQL pattern, as a result and as a request', (name) => {
    expect([name, hidden(name)]).toEqual([name, true]);
    expect(clean([lab(name), request(name)])).toEqual([]);
  });

  it.each(TEST_SHOWN)('%j is shown, as a result and as a request', (name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
    expect(clean([lab(name), request(name)])).toHaveLength(2);
  });

  it.each(CONDITION_PARTS.map(parts => [parts.join(' '), parts] as const))(
    'hides a diagnosis of %j with any separator between its words', (_name, parts) => {
      expect(clean(forms(parts, SEPARATORS).map(diagnosis))).toEqual([]);
    });

  it.each(CONDITION_WORDS_APART.map(parts => [parts.join(' '), parts] as const))('hides a diagnosis of %j with any marks between its words', (_name, parts) => {
    expect(clean(forms(parts, MARKS).map(diagnosis))).toEqual([]);
  });

  it('hides the other diagnoses of the decision, the shared test names, C section with one mark or none, and "Ca" with a site', () => {
    for (const condition of [...CONDITION_NAMES, ...TEST_NAMES.filter(name => !TEST_ONLY_NAMES.includes(name)), ...C_SECTION, ...CA_SITE])
      expect([condition, clean([diagnosis(condition)])]).toEqual([condition, []]);
  });

  it.each(CONDITION_SHOWN)('shows a diagnosis of %j', (condition) => {
    expect(clean([diagnosis(condition)])).toHaveLength(1);
  });

  it('shows "Paps" and "PAPs" alone as diagnoses, and the lithium test words; they stay hidden as test names', () => {
    for (const name of [...TEST_ONLY_NAMES, 'Lithium level']) {
      expect([name, clean([diagnosis(name)]).length]).toEqual([name, 1]);
      expect([name, hidden(name)]).toEqual([name, true]);
    }
  });

  describe('medicines (prescriptions)', () => {
    // Peginterferon alone and PrEP alone are shown since Ola's fifth list (27 Nov 2026): the last block.
    it.each(['ravidasvir', ...BRANDS])('hides %j as a prescription, however it is written', (name) => {
      const upper = name[0]!.toUpperCase() + name.slice(1);
      expect(clean([rx(name), rx(upper), rx(name.toUpperCase()), rx(name.toLowerCase()), rx(`${upper} 1 tablet daily`)])).toEqual([]);
    });

    it('hides peginterferon alfa, oral PrEP, pDTG and pALD', () => {
      for (const medication of ['Peginterferon alfa-2a', 'PEG-Interferon alfa 2b', 'Ravidasvir 200 mg', 'Oral PrEP', 'pDTG', 'pDTG 10 mg', 'pALD',
        'pALD dispersible'])
        expect([medication, clean([rx(medication)])]).toEqual([medication, []]);
    });

    it.each(INH_CTX.map(pair => [pair.join(' + '), pair] as const))('hides %j joined by +, /, & or "and"', (_name, pair) => {
      for (const medication of JOINERS.map(joiner => pair.join(joiner))) expect([medication, clean([rx(medication)])]).toEqual([medication, []]);
    });

    it('shows isoniazid, co-trimoxazole and ribavirin alone, INH and CTX alone or not joined, and the names near the new words', () => {
      for (const medication of ['Isoniazid 300 mg', 'Cotrimoxazole 960 mg', 'Ribavirin 200 mg', 'Co-trimoxazole 960 mg', 'INH 300 mg', 'CTX 960 mg',
        'Cefotaxime (CTX) 1 g', 'INH, CTX', 'Salbutamol inhaler and co-trimoxazole', 'Interferon alfa', 'Pegfilgrastim', 'Prepidil gel',
        'Preparation H', 'Dovonex', 'Lithium carbonate 400 mg', 'Clozapine 25 mg'])
        expect([medication, clean([rx(medication)]).length]).toEqual([medication, 1]);
    });
  });
});

// Ola's fifth decision as clinical owner (#258, 27 Nov 2026), made the same way in lab-api: round 5's false positives
// are shown again (PrEP and peginterferon alone, PROM, the -parous words, ectopic alone, pregnancy and HIV initialisms
// with their letters set apart, the lithium heparin tube, "Ca" before a calcium word), and the likely misses are hidden.
describe("0165: round 5's false positives out, the likely misses in (S4)", () => {
  const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const lab = (test: string) => record('lab_result', { test, codeSystem: 'HID-FACILITY', code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01',
    specimen: 'Blood', resultType: 'text', textValue: 'Synthetic value', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' },
  { title: test });
  const request = (test: string) => record('investigation', { ...completed, test, codeSystem: 'HID-FACILITY',
    code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01', status: 'completed' }, { title: test });
  const diagnosis = (condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem: 'LOCAL', code: 'X1', condition,
    clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, { title: condition });
  const rx = (medication: string) => record('prescription', { ...completed, medication, status: 'active' }, { title: medication });
  const hidden = (name: string) => isSensitiveTest(name) && sql.test(name);
  // Each name is written with a space, a dot, a hyphen, an en dash, a slash and nothing between its parts; words that
  // must stand apart take any marks, but are not run together.
  const SEPARATORS = [' ', '.', '-', '–', '/', ''];
  const MARKS = [' ', '.', '-', '–', '/', ' - '];
  const forms = (parts: readonly string[], separators: readonly string[]) => separators.map(separator => parts.join(separator));
  // Names Ola listed as shown, as tests and as diagnoses.
  const OLA_SHOWN = ['CAP (community-acquired pneumonia)', 'METs 5', 'MVA (motor vehicle accident)', 'Culture and sensitivity (C/S)', 'PET scan',
    'CCM review'];

  // Tests, as results and requests (the shared ones are read in diagnoses too).
  const TEST_PARTS = [
    // A3 and B16: lithium with a test word after it, a lithium carbonate level, Li level, serum Li.
    ['Lithium', 'level'], ['Lithium', 'levels'], ['Lithium', 'assay'], ['Lithium', 'concentration'], ['Lithium', 'moles'], ['Lithium', 'serum'],
    ['Lithium', 'plasma'], ['Lithium', 'carbonate', 'level'], ['Li', 'level'], ['Li', 'levels'], ['Serum', 'Li'],
    // A10: Lugol's iodine.
    ['Visual', 'inspection', 'with', 'Lugol', 'iodine'], ['Visual', 'inspection', 'with', 'Lugols', 'iodine'],
    // B13: sexual violence.
    ['Sexually', 'assaulted'], ['Sexually', 'abused'], ['Sexual', 'assaults'], ['Sexual', 'assault'], ['Assault', 'sexual'], ['Indecent', 'assault'],
    ['Unlawful', 'carnal', 'knowledge'], ['Gender', 'based', 'violence'], ['Intimate', 'partner', 'violence'], ['Domestic', 'violence'],
    // B16: the other tests.
    ['Semen', 'detection'], ['Urethral', 'discharge'], ['Urethral', 'smear'], ['Kappa', 'lambda', 'ratio'], ['Thin', 'Prep'], ['Sure', 'Path'],
    ['Immuno', 'fixation'], ['TV', 'antigen'], ['TV', 'Ag'], ['HAART', 'monitoring'], ['PEP', 'labs'], ['PEP', 'baseline'], ['ART', 'baseline'],
    ['ART', 'baseline', 'tests']];
  const TEST_WORDS_APART = [['Urethral', 'discharge', 'M/C/S'], ['Urethral', 'smear', 'for', 'Gram', 'stain'],
    ['Visual', 'inspection', 'with', "Lugol's", 'iodine'], ['Lithium', 'carbonate', 'levels'], ['Assault', '(sexual)'],
    ['Sexual', 'and', 'gender', 'based', 'violence'], ['Victim', 'of', 'domestic', 'violence'], ['Serum', 'free', 'light', 'chain', 'kappa/lambda', 'ratio'],
    ['HAART', 'monitoring', 'labs'], ['PEP', 'baseline', 'labs'], ['ART', 'baseline', 'bloods'], ['Abnormal', 'Pap'], ['Pap:', 'ASCUS']];
  // A8: "Pap" alone is shared again; "Paps" alone stays a test word.
  const TEST_NAMES = ['Pap', "Pap's", 'PAP', 'Abnormal Pap', 'Pap: ASCUS', 'Paps', 'PAPs', 'Pap smear', 'Lithium (serum)', 'Lithium (plasma)',
    'Lithium, serum', 'Lithium [Moles/volume] in Serum or Plasma', 'Serum lithium level', 'Lithium concentration', 'Lithium carbonate level',
    'Li level', 'Li-level', 'Serum Li', 'Defiled', 'Defilement', 'Sodomy', 'Sodomised', 'Sodomized', 'Incest', 'Incestuous abuse', 'Molestation',
    'Molested', 'DSH', 'MDD', 'Assault (sexual)', 'Sexual and gender-based violence', 'Sexual assaults', 'SGBV', 'GBV', 'ThinPrep',
    'ThinPrep Pap test', 'SurePath', 'VIAA', 'Colposcopy', 'Colposcopic biopsy', 'Klamydia', 'Klamydia trachomatis', 'SPEP', 'Immunofixation',
    'Serum immunofixation', 'Urethral discharge M/C/S', 'Kappa/lambda ratio', 'Free kappa/lambda ratio', 'TVAg', 'TV Ag', 'HAART monitoring',
    'PEP labs', 'ART baseline', 'Semen detection', 'Semen detection test'];
  // A3: the lithium heparin tube is shown; "Serum lithium" and "Lithium" alone are misses Ola accepts. And names near the
  // new words.
  const TEST_SHOWN = ['Plasma (lithium heparin)', 'Blood - Lithium Heparin', 'Ammonia (plasma, lithium heparin)', 'Troponin I (plasma lithium heparin)',
    'Electrolytes [Plasma Lithium-Heparin]', 'Serum lithium', 'Lithium', 'Lithium heparin', 'Lithium heparin tube', 'Plasma lithium heparin',
    'Serum (lithium heparin)', 'Serum lipids', 'Serum lipase', 'Li', 'Liver function test', 'Lipid profile', ...OLA_SHOWN, 'C/S', 'Urine M/C/S',
    'Kappa', 'Lambda', 'Thin film', 'Blood film', 'KOH prep', 'Skin prep', 'Semen analysis', 'TV', 'PEP', 'Pepsinogen', 'ART', 'Domestic', 'Gender',
    'Papain', 'Papilla', 'Grape juice', 'Free T4', 'G6PD', 'Paraprotein', 'Urethral catheter', 'Partner', 'Assault', 'Immunoglobulins',
    'Total protein', 'Sure', 'Thin', 'Monitoring', 'HAART', 'MCV', 'Glucose'];

  // Diagnoses (the condition list reads the shared test list too).
  const CONDITION_PARTS = [
    // A2: rupture of membranes written out.
    ['Premature', 'rupture', 'of', 'membranes'], ['Prelabour', 'rupture', 'of', 'membranes'], ['Prelabor', 'rupture', 'of', 'membranes'],
    ['Preterm', 'prelabour', 'rupture', 'of', 'membranes'], ['Rupture', 'of', 'membranes'], ['Rupture', 'of', 'the', 'membranes'],
    ['Premature', 'rupture', 'of', 'membrane'],
    // A4: ectopic next to tubal, ruptured or unruptured.
    ['Tubal', 'ectopic'], ['Ruptured', 'ectopic'], ['Unruptured', 'ectopic'], ['Ectopic', 'ruptured'], ['Ectopic', 'unruptured'],
    // A5: grand multipara and the gravida-para form stay.
    ['Grand', 'multipara'], ['G2', 'P1'], ['G3', 'P2'], ['Para', '2'],
    // B11: caesarean.
    ['Prev', 'CS'], ['Previous', 'CS'], ['Post', 'CS'], ['Emergency', 'CS'], ['Elective', 'CS'], ['Prev', 'LSCS'], ['Previous', 'LSCS'],
    ['Post', 'LSCS'], ['Emergency', 'LSCS'], ['Elective', 'LSCS'], ['Caesarean', 'section'], ['Cesarean', 'section'], ['Caesarian', 'section'],
    ['Caeserean', 'section'], ['Ceaserean', 'section'], ['Ceasarean', 'section'], ['Cesarian', 'section'],
    // B12: pregnancy written out.
    ['Intrauterine', 'fetal', 'death'], ['Intra', 'uterine', 'foetal', 'death'], ['Antepartum', 'haemorrhage'], ['Ante', 'partum', 'hemorrhage'],
    ['Postpartum', 'haemorrhage'], ['Post', 'partum', 'hemorrhage'], ['Oligo', 'hydramnios'], ['Poly', 'hydramnios'], ['Pre', 'eclampsia'],
    ['Mal', 'presentation'], ['Transverse', 'lie'], ['Cord', 'prolapse'], ['Uterine', 'rupture'], ['Ruptured', 'uterus'], ['Post', 'dates'],
    ['Chorio', 'amnionitis'], ['Tubo', 'ovarian', 'abscess'],
    // B13: sexual violence (the shared list).
    ['Sexually', 'assaulted'], ['Sexually', 'abused'], ['Sexual', 'assaults'], ['Indecent', 'assault'], ['Unlawful', 'carnal', 'knowledge'],
    ['Gender', 'based', 'violence'], ['Intimate', 'partner', 'violence'], ['Domestic', 'violence'],
    // B14: HIV and STI.
    ['WHO', 'stage', '3'], ['WHO', 'stage', '4'], ['WHO', 'stage', 'III'], ['WHO', 'stage', 'IV'], ['WHO', 'clinical', 'stage', '3'],
    ['WHO', 'clinical', 'stage', 'IV'], ['Retro', '+'], ['Retroviral', '+'], ['Penile', 'discharge'], ['Genital', 'sores'], ['Genital', 'sore'],
    ['Genital', 'warts'], ['Genital', 'ulcers'],
    // B16: a urethral discharge, read through the shared list.
    ['Urethral', 'discharge']];
  const CONDITION_WORDS_APART = [['Previous', 'C/S', 'x2'], ['Post', 'C/S', 'wound', 'infection'], ['Emergency', 'C.S'], ['Elective', 'C/S'],
    ['Previous', 'C.S'], ['HELLP', 'syndrome'], ['PJP', 'pneumonia'], ['Abnormal', 'Pap'], ['Pap:', 'ASCUS'], ['Assault', '(sexual)'],
    ['Victim', 'of', 'intimate', 'partner', 'violence'], ['Suspected', 'sodomy'], ['History', 'of', 'incest'], ['Child', 'molestation'],
    ['Ectopic', 'pregnancy'], ['Termination', 'of', 'pregnancy']];
  const CONDITION_NAMES = [
    // A2, A6 and B11 to B14: initialisms with their letters together.
    'PPROM', 'PPROM at 30 weeks', 'AHD', 'APH', 'PIH', 'PPH', 'GDM', 'IUFD', 'NGU', 'PCP', 'PJP', 'PJP pneumonia', 'LSCS', 'EMCS', 'ELCS', 'IUGR',
    'HELLP', 'SVD', 'VBAC', 'MSB', 'FSB', 'ERPC', 'PLWH', 'PLHIV', 'PLWHA', 'DSH', 'MDD',
    // A4, A5 and B11 to B14 written out.
    'Grand multipara', 'Grandmultipara', 'Multipara', 'Primipara', 'Nullipara', 'Left tubal ectopic', 'Ectopic (ruptured)', 'Caesarean', 'Cesarean',
    'Caesarian', 'Caeserean', 'Ceaserean', 'Ceasarean', 'Cesarian', 'Caesareansection', 'Previous caesarean section', 'C-section', 'Prev LSCS',
    'Post C/S day 3', 'Emergency C/S', 'Elective C.S', '2 previous CS', 'Oligohydramnios', 'Polyhydramnios', 'Eclampsia', 'Pre-eclampsia',
    'Preeclampsia', 'Eclamptic fit', 'Malpresentation', 'Postdates', 'Post-dates', 'Chorioamnionitis', 'Salpingitis', 'Tubo-ovarian abscess',
    'Termination of pregnancy (TOP)', 'Intrauterine fetal death', 'Antepartum haemorrhage', 'Postpartum haemorrhage', 'Cryptococcus',
    'Cryptococcal', 'Cryptococcal meningitis', 'Cryptococcal meningoencephalitis', 'Cryptococcoma', 'Cryptococcosis', 'Crypto meningitis',
    'Retro +', 'Retro+', 'Retroviral +', 'Bubo', 'Buboes', 'Inguinal buboes', 'Defiled', 'Defilement', 'Sodomy', 'Incest', 'Molestation',
    'Sexual and gender-based violence', 'WHO stage 4', 'WHO clinical stage III', 'Penile discharge', 'Urethral discharge M/C/S',
    // A8: "Pap" alone, in a diagnosis too.
    'Pap', "Pap's", 'Abnormal Pap', 'Pap: ASCUS'];
  // A7: "Ca" and a cancer site, with one to three marks between ("Ca (breast)", "Ca: prostate"), or spaces or hyphens.
  const CA_SITE = ['breast', 'Cx', 'prostate', 'cervix', 'colon', 'ovary', 'lung', 'oesophagus', 'stomach']
    .flatMap(site => ['/', '.', ' (', ': ', ', ', ' ', '-', ' - ', '. ', '; ', ' / '].map(marks => `Ca${marks}${site}${marks === ' (' ? ')' : ''}`));
  // Ola's names that must be shown, and names near the new words. The shown lists of the last passes are in the blocks
  // above and still pass.
  const CONDITION_SHOWN = [
    // A2: PROM in every form; PPROM with its letters set apart.
    'Reduced PROM right shoulder', 'AROM/PROM restricted', 'P-ROM reduced', 'PROM', 'P.R.O.M.', 'PROM limited', 'P.P.R.O.M.',
    // A4 and A5.
    'Ventricular ectopic', 'Atrial ectopic', 'Testis, ectopic', 'Ectopic', 'Ectopic beats', 'Ventricular ectopics', 'Ectopic testis',
    'Uterine fibroids, nulliparous', 'Nulliparous', 'Multiparous', 'Primiparous', 'Grand multiparous',
    // A6: the initialisms with their letters set apart.
    'a pH of 7.1', 'a PH', 'a HD', 'Arterial pH', 'P.I.H.', 'G.D.M.', 'A.H.D.', 'P-C-P', 'N.G.U.', 'A.P.H.', 'P.P.H.', 'I.U.F.D.',
    // A7: "Ca" before a calcium word.
    'Ca/renal stones', 'Low Ca/renal failure', 'Ca.renal colic', 'Ca/bone', 'Low Ca, renal failure', 'Renal (Ca) stones', 'Ca/kidney stones',
    'Ca.bone', 'Ca/liver', 'Calcium (Ca) low', 'Hypocalcaemia (low Ca)', 'Ca 2.1 mmol/L',
    // A8: "Paps" alone is a test word only.
    'Paps', 'PAPs', 'PAPS', 'Raised PAPs', 'Primary antiphospholipid syndrome (PAPS)', 'Pulmonary hypertension (PAPs 50)',
    // B11: C/S alone (culture and sensitivity).
    'C/S', 'Urine M/C/S', 'Previous CSF leak', 'CSF leak',
    ...OLA_SHOWN, 'WHO stage 2', 'WHO stage 1', 'WHO performance status 3', 'Retrosternal chest pain', 'Retroverted uterus', 'Retro',
    'Cord compression', 'Spinal cord injury', 'Transverse myelitis', 'Transverse fracture of tibia', 'Malabsorption', 'Rupture of tympanic membrane',
    'Ruptured spleen', 'Ruptured appendix', 'Uterine fibroids', 'Domestic accident', 'Physical assault', 'Assault', 'Penile', 'Genital',
    'Lithium toxicity', 'Serum lithium', 'Previous MI', 'Post MI', 'Elective surgery', 'Emergency laparotomy', 'Membranous nephropathy',
    'Subarachnoid haemorrhage', 'Breast lump'];

  // Medicines.
  const BRANDS = ['Complera', 'Eviplera', 'Isentress', 'Prezista', 'Reyataz', 'Edurant', 'Sustiva', 'Stocrin', 'Viramune', 'Retrovir', 'Kivexa',
    'Epzicom', 'Trizivir', 'Sunlenca', 'Yeztugo'];
  const JOINERS = [' + ', '+', '/', ' / ', ' & ', ' and '];
  const MEDICINE_PARTS = [['Oral', 'PrEP'], ['PrEP', 'TDF'], ['PrEP', 'FTC'], ['PrEP', 'HIV'], ['Pre', 'exposure', 'prophylaxis'], ['HIV', 'PEP'],
    ['HIV', 'PEP', 'kit'], ['Peg', 'interferon', 'alfa'], ['Peg', 'interferon', 'alpha'], ['Pegylated', 'interferon', 'alfa'], ['Peg', 'IFN'],
    ['Peg', 'Intron'], ['Sof', 'Dac'], ['Sof', 'Vel']];
  const MEDICINE_NAMES = ['Peginterferon alfa-2a', 'Peginterferon alfa-2b', 'Peginterferon alfa 2b', 'Peginterferon alfa2a',
    'Peginterferon alpha-2a', 'Pegylated interferon alpha-2b', 'PEG-Interferon alfa 2b', 'Peg-IFN alfa', 'PegIFN', 'Pegasys', 'Pegasys 180 mcg',
    'PegIntron', 'Peg-Intron', 'Dapivirine', 'Dapivirine ring', 'Dapivirine vaginal ring', 'Sof/Vel/Vox', 'PrEP (TDF/FTC)',
    'Oral PrEP 1 tablet daily', 'Pre-exposure prophylaxis (TDF/3TC)', 'HIV PEP kit'];
  const INH_PAIRS = [['INH', 'Septrin'], ['INH 300 mg', 'Septrin 960 mg'], ['Septrin', 'INH'], ['INH', 'CTX'], ['INH', 'co-trimoxazole']];
  const MEDICINE_SHOWN = [
    // A1: prep alone, and PrEP alone.
    'Klean-Prep', 'Bowel prep (kit)', 'Skin prep', 'Chlorhexidine skin prep', 'Alcohol prep pads', 'Prep H', 'Iron prep', 'PrEP', 'PrEP tablets',
    'Prep',
    // A9: peginterferon that is not alfa.
    'Peginterferon beta-1a', 'Peginterferon', 'Peginterferon 180 mcg', 'Interferon alfa', 'Interferon beta', 'Pegfilgrastim',
    // B15: TB prevention and co-trimoxazole alone.
    'TL', 'IPT', 'TPT', '3HP', 'Cotrimoxazole prophylaxis', 'Co-trimoxazole prophylaxis', 'Septrin', 'Septrin 960 mg', 'INH', 'INH 300 mg',
    // Near the new words.
    'PEP', 'Rabies PEP', 'Sofradex', 'Soframycin', 'Isoniazid 300 mg', 'Ribavirin 200 mg', 'Lithium carbonate 400 mg', 'Prepidil gel',
    'Preparation H', 'Pegvisomant', 'Pegaspargase', 'Polyethylene glycol (PEG)', 'Oral rehydration salts', 'Oral prednisolone', 'Sustanon'];

  it('builds the patterns as decided: one shared test string, the new fragments, and round 5\'s fragments gone', () => {
    const fragments = `|${SENSITIVE_TEST_SQL_PATTERN.slice('(^|[^a-z0-9])(?:'.length, -')($|[^a-z0-9])'.length)}|`;
    const conditions = `|${SENSITIVE_CONDITION_FRAGMENTS.join('|')}|`;
    for (const fragment of ['pap', 'paps', 'lithium[^a-z0-9]*(?:serum|plasma|levels?|assay|concentrations?|moles)',
      'lithium[^a-z0-9]*carbonate[^a-z0-9]*levels?', 'li[^a-z0-9]*levels?', 'serum[^a-z0-9]*li', 'klamyd[a-z]*',
      'urethral[^a-z0-9]*(?:discharges?|smears?)', 'tv[^a-z0-9]*(?:antigen|ag)', 'viaa', 'colposcop[a-z]*', 'thin[^a-z0-9]*prep',
      'sure[^a-z0-9]*path', 'kappa[^a-z0-9]*lambda[^a-z0-9]*ratios?', 'spep', 'immuno[^a-z0-9]*fixation', 'haart[^a-z0-9]*monitoring',
      'pep[^a-z0-9]*(?:labs?|baseline)', 'defile[a-z]*', 'sodom[a-z]*', 'molest[a-z]*', 'semen[^a-z0-9]*detection', 'dsh', 'mdd'])
      expect([fragment, fragments.includes(`|${fragment}|`)]).toEqual([fragment, true]);
    for (const fragment of ['paps?', '(?:serum|plasma|blood)[^a-z0-9]*lithium', 'defilement'])
      expect([fragment, fragments.includes(`|${fragment}|`)]).toEqual([fragment, false]);
    // "Pap" alone is read in diagnoses (before the initialism forms); "Paps" alone in test names only (after them).
    const pmtct = SENSITIVE_TEST_SQL_PATTERN.indexOf(`|${initialismForm('pmtct')}|`);
    expect(SENSITIVE_TEST_SQL_PATTERN.indexOf('|pap|')).toBeLessThan(pmtct);
    expect(SENSITIVE_TEST_SQL_PATTERN.indexOf('|paps|')).toBeGreaterThan(pmtct);
    // Lugol's "s" has its own marks, so a long run of marks is read once.
    expect(fragments).toContain('lugol(?:[^a-z0-9]*s)?[^a-z0-9]*iodine');
    expect(fragments).not.toContain('lugol[^a-z0-9]*s?[^a-z0-9]*iodine');
    // Still one look-ahead and no backslash in the shared string.
    expect(SENSITIVE_TEST_SQL_PATTERN.match(/\(\?[^:]/g)).toEqual(['(?!']);
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain('\\');
    // Conditions: PROM in no form; the pregnancy and HIV initialisms with their letters together only; no end-of-name
    // form; no -parous; ectopic only beside tubal, ruptured or unruptured.
    for (const letters of ['prom', 'pprom', 'ahd', 'aph', 'pih', 'pph', 'gdm', 'iufd', 'ngu', 'pcp']) {
      expect(SENSITIVE_CONDITION_INITIALISMS).not.toContain(letters);
      expect([letters, conditions.includes(`|${initialismForm(letters)}|`)]).toEqual([letters, false]);
      expect([letters, conditions.includes(`|${letters}|`)]).toEqual([letters, letters !== 'prom']);
    }
    expect(conditions).not.toContain('$');
    expect(conditions).not.toMatch(/par(?:ous|\(\?:[a-z|]*\|ous\))/);
    expect(SENSITIVE_CONDITION_FRAGMENTS).toContain('(?:(?:grand[^a-z0-9]*)?multi|primi|nulli|secundi)parae?');
    expect(SENSITIVE_CONDITION_FRAGMENTS.filter(fragment => fragment.includes('ectopic')))
      .toEqual(['(?:(?:un)?ruptured|tubal)[^a-z0-9]*ectopic', 'ectopic[^a-z0-9]*(?:un)?ruptured']);
    // "Ca" after one to three marks: the site list has no renal, kidney, bone or liver.
    const afterMarks = SENSITIVE_CONDITION_FRAGMENTS.find(fragment => fragment.startsWith('ca[^a-z0-9]{1,3}(?:'))!;
    const sites = afterMarks.slice('ca[^a-z0-9]{1,3}(?:'.length, -1).split('|');
    expect(sites).toEqual(expect.arrayContaining(['breast', 'cx', 'prostate', 'cervix']));
    for (const site of ['renal', 'kidney', 'bone', 'liver']) expect(sites).not.toContain(site);
    // Medicines: no "prep" alone, no peginterferon without alfa.
    expect(SENSITIVE_MEDICINE_FRAGMENTS).not.toContain('prep');
    expect(SENSITIVE_MEDICINE_FRAGMENTS).not.toContain('peg[^a-z0-9]*interferons?');
    expect(SENSITIVE_MEDICINE_FRAGMENTS).toEqual(expect.arrayContaining(['oral[^a-z0-9]*prep', 'prep[^a-z0-9]*(?:tdf|ftc|hiv)',
      'pre[^a-z0-9]*exposure[^a-z0-9]*prophylaxis', 'hiv[^a-z0-9]*pep(?:[^a-z0-9]*kit)?', 'pegasys', 'peg[^a-z0-9]*intron', 'peg[^a-z0-9]*ifn']));
  });

  it.each(TEST_PARTS.map(parts => [parts.join(' '), parts] as const))(
    '%j is hidden with any separator between its parts: by the policy, by the SQL pattern, as a result and as a request', (_name, parts) => {
      for (const name of forms(parts, SEPARATORS)) {
        expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
        expect(clean([lab(name), request(name)])).toEqual([]);
      }
    });

  it.each(TEST_WORDS_APART.map(parts => [parts.join(' '), parts] as const))('%j is hidden with any marks between its words', (_name, parts) => {
    for (const name of forms(parts, MARKS)) expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
  });

  it.each(TEST_NAMES)('%j is hidden: by the policy, by the SQL pattern, as a result and as a request', (name) => {
    expect([name, hidden(name)]).toEqual([name, true]);
    expect(clean([lab(name), request(name)])).toEqual([]);
  });

  it.each(TEST_SHOWN)('%j is shown, as a result and as a request', (name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
    expect(clean([lab(name), request(name)])).toHaveLength(2);
  });

  it.each(CONDITION_PARTS.map(parts => [parts.join(' '), parts] as const))(
    'hides a diagnosis of %j with any separator between its words', (_name, parts) => {
      expect(clean(forms(parts, SEPARATORS).map(diagnosis))).toEqual([]);
    });

  it.each(CONDITION_WORDS_APART.map(parts => [parts.join(' '), parts] as const))('hides a diagnosis of %j with any marks between its words', (_name, parts) => {
    expect(clean(forms(parts, MARKS).map(diagnosis))).toEqual([]);
  });

  it('hides the other diagnoses of the decision, the shared test names, C section, and "Ca" with a cancer site', () => {
    const shared = TEST_NAMES.filter(name => !['Paps', 'PAPs'].includes(name) && !/lithium|^li\b|serum li$/i.test(name));
    for (const condition of [...CONDITION_NAMES, ...shared, ...forms(['C', 'section'], ['/', '.', '-', ' ', '']), ...CA_SITE])
      expect([condition, clean([diagnosis(condition)])]).toEqual([condition, []]);
  });

  it.each(CONDITION_SHOWN)('shows a diagnosis of %j', (condition) => {
    expect(clean([diagnosis(condition)])).toHaveLength(1);
  });

  it('shows "Paps", "PAPs" and the lithium test words as diagnoses; they stay hidden as test names', () => {
    for (const name of ['Paps', 'PAPs', 'Lithium level', 'Lithium (serum)', 'Li level', 'Serum Li']) {
      expect([name, clean([diagnosis(name)]).length]).toEqual([name, 1]);
      expect([name, hidden(name)]).toEqual([name, true]);
    }
  });

  describe('medicines (prescriptions)', () => {
    it.each(BRANDS)('hides %j as a prescription, however it is written', (name) => {
      expect(clean([rx(name), rx(name.toUpperCase()), rx(name.toLowerCase()), rx(`${name} 1 tablet daily`)])).toEqual([]);
    });

    it.each(MEDICINE_PARTS.map(parts => [parts.join(' '), parts] as const))('hides %j with any separator between its parts', (_name, parts) => {
      for (const medication of forms(parts, SEPARATORS)) expect([medication, clean([rx(medication)])]).toEqual([medication, []]);
    });

    it.each(MEDICINE_NAMES)('hides %j', (medication) => {
      expect(clean([rx(medication)])).toEqual([]);
    });

    it.each(INH_PAIRS.map(pair => [pair.join(' + '), pair] as const))('hides %j joined by +, /, & or "and"', (_name, pair) => {
      for (const medication of JOINERS.map(joiner => pair.join(joiner))) expect([medication, clean([rx(medication)])]).toEqual([medication, []]);
    });

    it.each(MEDICINE_SHOWN)('shows %j as a prescription', (medication) => {
      expect(clean([rx(medication)])).toHaveLength(1);
    });
  });
});

// Ola's call as clinical owner on Rahman's review of #347 (#258, 7241746749, 28 Nov 2026): the CD4 forms stop where a
// digit follows, so CD40, CD44 and CD45 (flow-cytometry markers, not HIV tests) are shown in every form; "CD4 count",
// "CD4%" and "CD4/CD8" stay hidden. lab-api builds the same pattern string (its spec compares the two).
describe('0165: the CD4 forms stop where a digit follows (S4)', () => {
  const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const lab = (test: string) => record('lab_result', { test, codeSystem: 'HID-FACILITY', code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01',
    specimen: 'Blood', resultType: 'text', textValue: 'Synthetic value', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' },
  { title: test });
  const request = (test: string) => record('investigation', { ...completed, test, codeSystem: 'HID-FACILITY',
    code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01', status: 'completed' }, { title: test });
  const diagnosis = (condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem: 'LOCAL', code: 'X1', condition,
    clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, { title: condition });
  // Each marker with a space, a dot, a hyphen, an en dash, a slash or nothing after "CD", and the set-apart forms.
  const SEPARATORS = [' ', '.', '-', '–', '/', ''];
  const SHOWN = [...['40', '44', '45'].flatMap(digits => SEPARATORS.map(separator => `CD${separator}${digits}`)), 'C.D.40', 'C.D.44',
    'C.D.45', 'C-D-45', 'C D 44', 'CD45RA', 'CD45RO', 'CD40 ligand', 'CD40L', 'Soluble CD40L', 'CD44 expression',
    'CD45 (leucocyte common antigen)', 'CD40 ligand deficiency', 'Flow cytometry: CD45, CD19, CD20', 'CD34 count', 'CD8 count'];
  const HIDDEN = ['CD4 count', 'CD4%', 'CD4/CD8', 'CD4/CD8 ratio', 'CD4', 'C.D.4', 'C-D-4', 'C D 4', 'CD4count', 'CD4 cells',
    'CD4+ T cells', 'Absolute CD4', 'CD4 percentage', 'CD4:CD8', 'CD4 (absolute)', 'Low CD4 count', 'CD4 count 45'];

  it('builds the CD4 forms as decided: no digit after the 4, letters after the plain form only', () => {
    expect(initialismForm('cd4')).toBe('c[^a-z0-9]*d[^a-z0-9]*4');
    expect(initialismForm('hiv')).toBe('h[^a-z0-9]*i[^a-z0-9]*v[0-9]*');
    expect(SENSITIVE_TEST_SQL_PATTERN).toContain('|cd[^a-z0-9]*4(?:[a-z][a-z0-9]*)?|');
    expect(SENSITIVE_TEST_SQL_PATTERN).toContain('|c[^a-z0-9]*d[^a-z0-9]*4|');
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain('4[a-z0-9]*');
  });

  it.each(SHOWN)('%j is shown: by the policy and the SQL pattern, as a result, a request and a diagnosis', (name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
    expect(clean([lab(name), request(name), diagnosis(name)])).toHaveLength(3);
  });

  it.each(HIDDEN)('%j stays hidden: by the policy and the SQL pattern, as a result, a request and a diagnosis', (name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
    expect(clean([lab(name), request(name), diagnosis(name)])).toEqual([]);
  });
});

describe('"Discussed with the patient": the mark on Lab results (0180)', () => {
  const lab = (test: string, more: Record<string, unknown> = {}, codeSystem: string | null = 'LOCAL', code: string | null = 'X1') =>
    record('lab_result', { test, codeSystem, code, specimen: 'Blood', resultType: 'text', textValue: 'Synthetic value', recordedFlag: 'normal',
      releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released', ...more }, { title: test });

  it('keeps a sensitive result once lab-api says it is discussed, without the internal mark', () => {
    const out = one(lab('HIV 1/2 antibody', { _discussed: true }));
    expect(out.fields).toMatchObject({ test: 'HIV 1/2 antibody', textValue: 'Synthetic value' });
    expect('_discussed' in out.fields).toBe(false);
    expect(out.content).not.toContain('discussed');
    const view = sourceView(out);
    expect(JSON.stringify(view)).not.toMatch(/discussed/i);
    expect(view.notices).toEqual([RESULT_LINE]);
    // The same by LOINC code, whatever the display text, and by a local code read against the names.
    expect(clean([lab('Synthetic screen', { _discussed: true }, 'http://loinc.org', '75622-1')])).toHaveLength(1);
    expect(clean([lab('Synthetic screen', { _discussed: true }, 'LOCAL', 'HIV-AB')])).toHaveLength(1);
  });

  it('drops a sensitive result without the mark, or with any value other than true (an older lab-api sends none)', () => {
    for (const mark of [undefined, false, 'true', 1, null, {}]) {
      const fields = mark === undefined ? {} : { _discussed: mark };
      expect([mark, clean([lab('HIV 1/2 antibody', fields), lab('Synthetic screen', fields, 'http://loinc.org', '75622-1'),
        lab('Synthetic screen', fields, 'LOCAL', 'HIV-AB')])]).toEqual([mark, []]);
    }
  });

  // lab-api sends the test's name as both the title and `test`; the policy reads each, so a sensitive title alone holds
  // the result back, with an ordinary test, code and text (the review of 7291bc0b, F5).
  it('holds back a result whose title is sensitive though its test field is ordinary, until discussed', () => {
    const titled = (more: Record<string, unknown>) => record('lab_result', { test: 'Full blood count', codeSystem: 'LOCAL', code: 'X1',
      specimen: 'Blood', resultType: 'text', textValue: 'Synthetic value', recordedFlag: 'normal', releasedAt: '2026-10-01T10:00:00.000Z',
      verification: 'released', ...more }, { title: 'HIV 1/2 antibody' });
    for (const mark of [undefined, false, 'true', 1, null, {}])
      expect([mark, clean([titled(mark === undefined ? {} : { _discussed: mark })])]).toEqual([mark, []]);
    const kept = one(titled({ _discussed: true }));
    expect([kept.title, '_discussed' in kept.fields, sourceView(kept).notices]).toEqual(['HIV 1/2 antibody', false, [RESULT_LINE]]);
    expect(clean([lab('Full blood count'), lab('Full blood count', { _discussed: false })])).toHaveLength(2);
  });

  it('holds back a critical result until discussed, and keeps an ordinary one either way', () => {
    expect(clean([lab('Potassium', { recordedFlag: 'critical_candidate' })])).toEqual([]);
    expect(clean([lab('Potassium', { recordedFlag: 'critical_candidate', _discussed: false })])).toEqual([]);
    const kept = one(lab('Potassium', { recordedFlag: 'critical_candidate', _discussed: true }));
    expect(kept.fields.recordedFlag).toBe('critical_candidate');
    expect(clean([lab('Haemoglobin', { recordedFlag: 'low' }), lab('Haemoglobin', { recordedFlag: 'high', _discussed: false }),
      lab('Haemoglobin', { recordedFlag: 'normal', _discussed: true })])).toHaveLength(3);
  });

  // The clinical lead's decision: a corrected result keeps its hold. lab-api reads the earlier released versions and says
  // in `_earlierHeld` whether one of them was held; this version is itself neither sensitive nor critical.
  it('holds back a corrected result an earlier released version of which was held, until this version is discussed', () => {
    const corrected = { revisionKind: 'correction', _earlierHeld: true };
    for (const mark of [undefined, false, 'true', 1, null, {}])
      expect([mark, clean([lab('Potassium', mark === undefined ? corrected : { ...corrected, _discussed: mark })])]).toEqual([mark, []]);
    const kept = one(lab('Potassium', { ...corrected, _discussed: true }));
    expect(kept.fields).toMatchObject({ test: 'Potassium', textValue: 'Synthetic value', recordedFlag: 'normal', revisionKind: 'correction' });
    // Marked, it carries the talk-to-your-doctor line, and nothing tells the patient that an earlier version was held.
    expect(sourceView(kept).notices).toEqual([RESULT_LINE]);
    expect(Object.keys(kept.fields).filter(key => key.startsWith('_'))).toEqual([]);
    expect(kept.content + JSON.stringify(sourceView(kept))).not.toMatch(/earlier|held/i);
    // A correction of an ordinary result is shown, marked or not.
    for (const mark of [true, false])
      expect(clean([lab('Potassium', { revisionKind: 'correction', _earlierHeld: false, _discussed: mark })])).toHaveLength(1);
  });

  it('holds back a correction that does not say whether an earlier version was held (an older lab-api), and never an original', () => {
    for (const said of [undefined, null, 'false', 0, {}]) for (const revisionKind of ['correction', 'amendment', undefined, null])
      expect([said, revisionKind, clean([lab('Potassium', { revisionKind, _earlierHeld: said, _discussed: false })])]).toEqual([said, revisionKind, []]);
    expect(clean([lab('Potassium', { revisionKind: 'original', _earlierHeld: undefined })])).toHaveLength(1);
    expect(clean([lab('Potassium', { revisionKind: 'correction', _earlierHeld: undefined, _discussed: true })])).toHaveLength(1);
    // What is said is taken: an original said to have a held earlier version is held.
    expect(clean([lab('Potassium', { revisionKind: 'original', _earlierHeld: true })])).toEqual([]);
  });

  it('holds back the placeholder of a waiting correction by the same rule, judged on the last released version', () => {
    const pending = (more: Record<string, unknown>) => record('lab_result', { test: 'Potassium', codeSystem: 'LOCAL', code: 'X1',
      specimen: 'Blood', correctionPending: true, status: LAB_CORRECTING, ...more }, { title: 'Potassium', version: '3:pending:r' });
    expect(clean([pending({ _earlierHeld: true, _discussed: false }), pending({ _earlierHeld: undefined, _discussed: false })])).toEqual([]);
    for (const more of [{ _earlierHeld: true, _discussed: true }, { _earlierHeld: false, _discussed: false }])
      expect(one(pending(more)).fields).toEqual({ test: 'Potassium', codeSystem: 'LOCAL', code: 'X1', specimen: 'Blood',
        correctionPending: true, status: LAB_CORRECTING });
  });

  it('holds back a name-only test (0166, both codes null) until discussed, whatever its name (#426; the clinical owner\'s call of 8 Dec 2026)', () => {
    expect(clean([lab('Retroviral screening', {}, null, null), lab('Full blood count', {}, null, null)])).toEqual([]);
    for (const mark of [false, 'true', 1, null])
      expect([mark, clean([lab('Full blood count', { _discussed: mark }, null, null)])]).toEqual([mark, []]);
    expect(one(lab('Retroviral screening', { _discussed: true }, null, null)).fields).toMatchObject({ codeSystem: null, code: null });
    const kept = one(lab('Full blood count', { _discussed: true }, null, null));
    expect(kept.fields).toMatchObject({ test: 'Full blood count', codeSystem: null, code: null, textValue: 'Synthetic value' });
    expect('_discussed' in kept.fields).toBe(false);
    expect(sourceView(kept).notices).toEqual([RESULT_LINE]);
  });

  // The clinical owner's call when #426 met 0180 (#258, 8 Dec 2026): a result #426 holds back by its own text (its value's text,
  // specimen, unit or reference range) is released once a clinician marks it discussed, as a sensitive name is; until
  // then it stays out exactly as #426 holds it. The name and code below are ordinary.
  it('releases a result held back by its value, specimen, unit or range once discussed, and only then', () => {
    const OWN_TEXT: Record<string, unknown>[] = [{ textValue: 'HIV-1/2 antibodies: REACTIVE' }, { specimen: 'DBS' },
      { specimen: 'Dried blood spot' }, { resultType: 'numeric', textValue: undefined, numericValue: '5.2', unit: 'HIV-1 RNA copies/mL' },
      { referenceRange: 'Non-reactive (HIV-1/2)' }, { referenceRange: 'Pregnancy test: negative' }, { textValue: 'Determined positive' }];
    for (const more of OWN_TEXT) {
      for (const mark of [undefined, false, 'true', 1, null, {}]) {
        const fields = mark === undefined ? more : { ...more, _discussed: mark };
        expect([more, mark, clean([lab('Rapid test', fields), lab('Full blood count', fields, 'http://loinc.org', '57021-8')])])
          .toEqual([more, mark, []]);
      }
      const kept = one(lab('Rapid test', { ...more, _discussed: true }));
      expect([more, '_discussed' in kept.fields, sourceView(kept).notices]).toEqual([more, false, [RESULT_LINE]]);
      expect(kept.fields).toMatchObject(Object.fromEntries(Object.entries(more).filter(([, value]) => value !== undefined)));
    }
    // What #426 shows stays shown, marked or not: an ordinary value, and a range whose only words of the list are
    // pregnancy words (call 2 for round 3).
    for (const more of [{}, { textValue: 'Malaria parasite seen (++)' }, { referenceRange: 'Women (non-pregnant): 12-16 g/dL' },
      { unit: 'x10^9/L', referenceRange: 'Male 13-17, female 12-15' }])
      expect([more, clean([lab('Rapid test', more), lab('Rapid test', { ...more, _discussed: false }),
        lab('Rapid test', { ...more, _discussed: true })]).length]).toEqual([more, 3]);
  });

  it('still drops a request with no code, even if a mark were sent with it: a mark is on a result version only', () => {
    expect(clean([record('investigation', { ...completed, test: 'Full blood count', codeSystem: null, code: null, status: 'completed',
      _discussed: true }, { title: 'Full blood count' })])).toEqual([]);
    expect(clean([record('investigation', { ...completed, test: 'Full blood count', codeSystem: 'HID-LAB', code: 'FBC',
      status: 'completed', _discussed: true }, { title: 'Full blood count' })])).toHaveLength(1);
  });

  it('keeps a discussed sensitive result whose correction is pending as the placeholder only', () => {
    const out = one(record('lab_result', { test: 'HIV 1/2 antibody', codeSystem: 'LOCAL', code: 'X1', specimen: 'Blood',
      correctionPending: true, status: LAB_CORRECTING, numericValue: '99.9', _discussed: true }, { title: 'HIV 1/2 antibody', version: '2:pending:r' }));
    expect(out.fields).toEqual({ test: 'HIV 1/2 antibody', codeSystem: 'LOCAL', code: 'X1', specimen: 'Blood', correctionPending: true, status: LAB_CORRECTING });
  });

  it('still drops sensitive test requests, diagnoses and medicines, even if a mark were sent with them', () => {
    expect(clean([
      record('investigation', { ...completed, test: 'HIV 1/2 antibody', codeSystem: 'LOCAL', code: 'X1', status: 'completed', _discussed: true },
        { title: 'HIV 1/2 antibody' }),
      record('diagnosis', { _encounterId: encounterId, codeSystem: 'ICD-10', code: 'B20', condition: 'HIV disease', clinicalStatus: 'active',
        verificationStatus: 'confirmed', _discussed: true }, { title: 'HIV disease' }),
      record('prescription', { ...completed, medication: 'Tenofovir/lamivudine/dolutegravir', status: 'active', _discussed: true },
        { title: 'Tenofovir/lamivudine/dolutegravir' }),
    ])).toEqual([]);
  });

  it('gates the same results as without the mark: isSensitiveTest is unchanged by it', () => {
    for (const name of ['HIV 1/2 antibody', 'Beta hCG', 'VDRL', 'CD4 count']) expect([name, isSensitiveTest(name)]).toEqual([name, true]);
    for (const name of ['Haemoglobin', 'Potassium', 'Full blood count']) expect([name, isSensitiveTest(name)]).toEqual([name, false]);
  });
});

// Ola's list of 7 Dec 2026 as clinical owner (#258, 7496653943): typed names of HIV, hepatitis B, pregnancy, genotype
// and drug tests that every copy of the list missed (the three-copy check of 310 names). They are test words only, so
// a diagnosis is judged exactly as before. lab-api builds the same pattern string and reads the same two fixtures.
describe("Ola's list of 7 Dec 2026: the typed test names the list missed (S4)", () => {
  const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const lab = (test: string) => record('lab_result', { test, codeSystem: 'HID-FACILITY', code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01',
    specimen: 'Blood', resultType: 'text', textValue: 'Synthetic value', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' },
  { title: test });
  const request = (test: string) => record('investigation', { ...completed, test, codeSystem: 'HID-FACILITY',
    code: '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01', status: 'completed' }, { title: test });
  const diagnosis = (condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem: 'LOCAL', code: 'X1', condition,
    clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, { title: condition });
  const checks: { hidden: Record<string, string[]>; shown: string[]; namesHiddenOnTheSafeSide: string[]; namesShownAsOlaAccepted: string[] } =
    JSON.parse(readFileSync(join(__dirname, '../../../test/fixtures/sensitive-test-names-7-dec-2026.json'), 'utf8'));
  // The 125 national tests that are not sensitive, each with all its names (code list c68ef594).
  const ordinary: { items: { id: string; names: string[] }[] } = JSON.parse(
    readFileSync(join(__dirname, '../../../test/fixtures/national-ordinary-lab-tests.json'), 'utf8'));
  const HIDDEN = Object.entries(checks.hidden).flatMap(([kind, names]) => names.map(name => [kind, name] as const));

  it('builds the pattern as decided: test words and test-only initialisms at its end, one look-ahead, no quote', () => {
    expect(SENSITIVE_TEST_ONLY_INITIALISMS).toEqual(['rvd', 'rvt', 'hei', 'hbsag', 'htc']);
    expect(SENSITIVE_TEST_SQL_PATTERN.endsWith('|r[^a-z0-9]*v[^a-z0-9]*d[0-9]*|r[^a-z0-9]*v[^a-z0-9]*t[0-9]*'
      + '|h[^a-z0-9]*e[^a-z0-9]*i[0-9]*|h[^a-z0-9]*b[^a-z0-9]*s[^a-z0-9]*a[^a-z0-9]*g[0-9]*|h[^a-z0-9]*t[^a-z0-9]*c[0-9]*)($|[^a-z0-9])'))
      .toBe(true);
    // kanjamau and kogboogun are read with any accents since Ola's calls for round 2 (anyAccents; that block, below), and
    // kanjamau with Hausa's hooked k or a k set apart since the review of round 2 (KANJAMAU, below).
    for (const fragment of ['retro', 'r[ae]?r?t[aeiou]?r?[aeiou]?v[a-z]{0,4}l', 'dna[^a-z0-9]*pcr', 'pict', KANJAMAU,
      KOGBOOGUN, 'ha?patit[a-z]*', 'gravindex', 'sickle?[^a-z0-9]*cells?',
      'chromosom[a-z]*', 'tramadol', 'rohypnol', 'dried[^a-z0-9]*blood[^a-z0-9]*spots?',
      'arvs?[^a-z0-9]*(?:clinic(?:[^a-z0-9]*labs?)?|labs?|monitoring|baseline)', 'h(?:a?emoglobin|gb|b)[^a-z0-9]*(?:a[^a-z0-9]*[sc]|s[^a-z0-9]*[sc]|cc)'])
      expect([fragment, SENSITIVE_TEST_SQL_PATTERN.includes(`|${fragment}|`)]).toEqual([fragment, true]);
    expect(SENSITIVE_TEST_SQL_PATTERN.match(/\(\?[^:]/g)).toEqual(['(?!']);
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toMatch(/['\\]/);
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain('[a-z]*retro');
  });

  it.each(HIDDEN)('%s: %j is hidden by the policy and the SQL pattern, as a result and as a request', (_kind, name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
    expect(clean([lab(name), request(name)])).toEqual([]);
  });

  it.each(checks.shown)('%j is shown by the policy and the SQL pattern, as a result and as a request', (name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
    expect(clean([lab(name), request(name)])).toHaveLength(2);
  });

  // Ordinary names the new words hide too, accepted as the safe side: "retro" is a whole word, so a retro- term written
  // apart is hidden ("Retroperitoneal ultrasound", one word, is shown); DNA PCR, sickle cell and toxicology are hidden
  // whatever they are for; "P 24" reads as p24 ("P 24 h urine protein"; "P 24h urine protein" is shown).
  it.each(checks.namesHiddenOnTheSafeSide)('%j is hidden too, on the safe side', (name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
  });

  // Names a narrowing shows that Ola accepted: "H.b" holds no space since her call 4 for round 3, so "H b SS" is shown.
  it.each(checks.namesShownAsOlaAccepted)('%j is shown, as Ola accepted', (name) => {
    expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
  });

  it('shows every name of every national test that is not sensitive', () => {
    expect(ordinary.items).toHaveLength(125);
    const hidden = ordinary.items.flatMap(item => item.names.filter(name => isSensitiveTest(name) || sql.test(name))
      .map(name => `${item.id} ${name}`));
    expect(hidden).toEqual([]);
    const names = ordinary.items.flatMap(item => item.names);
    expect(names.length).toBeGreaterThanOrEqual(570);
    expect(clean(names.flatMap(name => [lab(name), request(name)]))).toHaveLength(names.length * 2);
  });

  it('reads none of them in a diagnosis: the condition pattern is as it was', () => {
    for (const condition of ['Retro-orbital cellulitis', 'Sickle cell disease', 'Sickle cell anaemia (HbSS)', 'Renal vein thrombosis (RVT)',
      'Opioid-induced constipation', 'Codeine allergy', 'Chromosome 22q11 deletion', 'Partner violence screening declined',
      'Haemoglobin SC disease', 'Sickle cell disease (Hb S/C)', 'Hypothyroidism on newborn dried blood spot screen'])
      expect([condition, clean([diagnosis(condition)]).length]).toEqual([condition, 1]);
    // RVD and HEI were in the condition list already, and still are.
    expect(clean([diagnosis('RVD'), diagnosis('HEI on prophylaxis')])).toEqual([]);
  });
});

// Ola's decision of 7 Dec 2026 (#258, 7496653943), the second layer of lab-api's patient query: a Lab result is also
// hidden when its value's text or its specimen type matches the test list, whatever its name and code, and since her
// call 2 for round 2 when its unit or its reference range does.
describe("Ola's decision of 7 Dec 2026: a Lab result's own text, specimen, unit and reference range (S4)", () => {
  const checks: { resultText: { hidden: string[]; shown: string[]; hiddenOnTheSafeSide: string[] };
    specimen: { hidden: string[]; shown: string[]; hiddenOnTheSafeSide: string[] };
    unit: { hidden: string[]; shown: string[]; hiddenOnTheSafeSide: string[] };
    referenceRange: { hidden: string[]; shown: string[]; pregnancyWordsOnlyShown: string[]; hcgCutOffShownForOla: string[] } } = JSON.parse(
    readFileSync(join(__dirname, '../../../test/fixtures/sensitive-test-names-7-dec-2026.json'), 'utf8'));
  // A coded, ordinary name: only the value, the specimen, the unit or the reference range can hide it.
  const lab = (textValue: string | null, specimen = 'Whole blood', test = 'Rapid test', unit: string | null = null,
    referenceRange: string | null = null) => record('lab_result', { test,
    codeSystem: 'HID-LAB', code: 'RDT-1', specimen, resultType: textValue === null ? 'numeric' : 'text',
    numericValue: textValue === null ? '5.4' : null, textValue, unit, referenceRange, recordedFlag: 'unknown',
    revisionKind: 'original', collectedAt: '2026-10-01T08:00:00.000Z', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' },
  { title: test });
  const numeric = (unit: string | null, referenceRange: string | null) => lab(null, 'Whole blood', 'Full blood count', unit, referenceRange);
  const pending = (specimen: string, test = 'PCR test') => record('lab_result', { test, codeSystem: 'HID-LAB', code: 'PCR-1', specimen,
    collectedAt: '2026-10-01T08:00:00.000Z', correctionPending: true, status: LAB_CORRECTING }, { title: test });

  // The unit and the reference range reach the patient too and are free text (up to 80 and 240 characters, 0020); Ola's
  // call 2 for round 2 reads them like the value's text.
  it("reads a Lab result's value text, specimen, unit and reference range", () => {
    expect(PATIENT_FIELDS.lab_result).toEqual(expect.arrayContaining(['textValue', 'specimen', 'unit', 'referenceRange']));
    expect(clean([lab('HIV-1/2 antibodies: REACTIVE'), lab('HIV 1 DNA detected', 'DBS', 'PCR test')])).toEqual([]);
    expect(clean([numeric('HIV-1 RNA copies/mL', '< 20'), numeric('cells/uL', 'CD4 above 500 cells/uL'),
      lab('Reactive', 'Serum', 'Rapid test', null, 'Non-reactive (HIV-1/2)')])).toEqual([]);
    expect(clean([lab('Reactive'), lab(null), numeric('x10^9/L', '4.0-11.0'), numeric('g/dL', 'Male 13-17, female 12-15')])).toHaveLength(4);
  });

  it.each(checks.unit.hidden)('hides a result whose unit reads %j', (unit) => {
    expect([unit, isSensitiveTest(unit), clean([numeric(unit, null)]).length]).toEqual([unit, true, 0]);
  });

  it.each(checks.unit.shown)('shows a result whose unit reads %j', (unit) => {
    expect([unit, clean([numeric(unit, null)]).length]).toEqual([unit, 1]);
  });

  it.each(checks.referenceRange.hidden)('hides a result whose reference range reads %j', (range) => {
    expect([range, isSensitiveTest(range), clean([numeric(null, range)]).length]).toEqual([range, true, 0]);
  });

  it.each(checks.referenceRange.shown)('shows a result whose reference range reads %j', (range) => {
    expect([range, clean([numeric(null, range)]).length]).toEqual([range, 1]);
  });

  // Ola's call 2 for round 3: the range is read without the pregnancy words, so a TSH, prolactin or Hb result whose
  // range has a pregnancy row ("Women (non-pregnant): 12-16 g/dL") is shown, though the whole list reads the row; the
  // review of round 2 found such a range hid a whole full blood count.
  it.each(checks.referenceRange.pregnancyWordsOnlyShown)('shows a result whose reference range reads %j: its only words are pregnancy words',
    (range) => {
      expect([range, isSensitiveTest(range), clean([numeric('g/dL', range)]).length]).toEqual([range, true, 1]);
    });

  // The review of round 3: hCG's own cut-off written with pregnancy words alone is shown too, as a prolactin row is, since
  // no word tells the two apart. Pinned shown, Ola's call of 8 Dec 2026 (#258); a range that names the test is hidden (referenceRange.hidden).
  it.each(checks.referenceRange.hcgCutOffShownForOla)('shows a result whose reference range reads %j, hCG\'s own cut-off: shown by Ola\'s call',
    (range) => {
      expect([range, isSensitiveTest(range), clean([numeric('mIU/mL', range)]).length]).toEqual([range, true, 1]);
    });

  it('reads the whole list in a unit, so a pregnancy word there still hides the result: the safe side', () => {
    expect(clean(checks.unit.hiddenOnTheSafeSide.map(unit => numeric(unit, null)))).toEqual([]);
  });

  it.each(checks.resultText.hidden)('hides a result whose value reads %j', (value) => {
    expect([value, isSensitiveTest(value), clean([lab(value)]).length]).toEqual([value, true, 0]);
  });

  it.each(checks.resultText.shown)('shows a result whose value reads %j', (value) => {
    expect([value, clean([lab(value)]).length]).toEqual([value, 1]);
  });

  it('reads the whole list, so a few ordinary words hide a result too: the safe side', () => {
    expect(clean(checks.resultText.hiddenOnTheSafeSide.map(value => lab(value)))).toEqual([]);
  });

  it.each(checks.specimen.hidden)('hides a result on a %j specimen, and its pending-correction placeholder', (specimen) => {
    expect(clean([lab('Detected', specimen), pending(specimen)])).toEqual([]);
  });

  it.each(checks.specimen.shown)('shows a result on a %j specimen', (specimen) => {
    expect(clean([lab('Detected', specimen), pending(specimen)])).toHaveLength(2);
  });

  it.each(checks.specimen.hiddenOnTheSafeSide)('hides a result on a %j specimen too, on the safe side', (specimen) => {
    expect(clean([lab('Detected', specimen), pending(specimen)])).toEqual([]);
  });

  it('leaves a request as it was: it carries no value or specimen', () => {
    expect(clean([record('investigation', { ...completed, test: 'Rapid test', codeSystem: 'HID-LAB', code: 'RDT-1', status: 'completed' },
      { title: 'Rapid test' })])).toHaveLength(1);
  });
});

// Ola's decision of 7 Dec 2026 (#258, 7496653943): a lab request or result with no code, 0166's name-only path (code
// and code system both null), is kept out of the patient chat whatever its name until 0180's "discussed" mark is live.
// The patient queries leave the same rows out (PATIENT_EVIDENCE_QUERY; lab-api's PATIENT_SELF_LAB_QUERY gates them).
// With 0180 (the clinical owner's call of 8 Dec 2026, #258), a result with no code is released by a mark, and a request never is: the
// block on the mark, above. Here, with no mark, each stays out as before.
describe("The clinical owner's decision of 7 Dec 2026: a test with no code is kept out unless its result is marked discussed (S4)", () => {
  const checks: { hidden: Record<string, string[]>; shown: string[] } = JSON.parse(
    readFileSync(join(__dirname, '../../../test/fixtures/sensitive-test-names-7-dec-2026.json'), 'utf8'));
  const lab = (test: string, codeSystem: string | null = null, code: string | null = null) => record('lab_result', { test, codeSystem, code,
    specimen: 'Whole blood', resultType: 'text', textValue: 'Synthetic value', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' },
  { title: test });
  const request = (test: string, codeSystem: string | null = null, code: string | null = null) => record('investigation',
    { ...completed, test, codeSystem, code, status: 'completed' }, { title: test });
  const NAMES = ['Retroviral screening', 'R.V.S.', ...Object.values(checks.hidden).flat(), 'Rapid test', 'Screening test', 'Serology',
    'First Response', 'HCT', ...checks.shown];

  it('keeps out every test with null codes, sensitive or not: the S1 names, the new names, the vague and the ordinary ones', () => {
    expect(NAMES.length).toBeGreaterThanOrEqual(250);
    expect(clean(NAMES.flatMap(name => [lab(name), request(name)]))).toEqual([]);
  });

  it('keeps out a test whose code is missing or blank, the safe side', () => {
    const missing = (kind: 'lab_result' | 'investigation') => record(kind, { ...completed, test: 'Full blood count', status: 'completed' },
      { title: 'Full blood count' });
    expect(clean([missing('lab_result'), missing('investigation'), lab('Full blood count', 'HID-LAB', ' '),
      request('Full blood count', 'HID-LAB', '')])).toEqual([]);
  });

  it('shows the same ordinary tests once they carry a code, as before', () => {
    expect(clean(checks.shown.flatMap(name => [lab(name, 'HID-LAB', 'SYN-1'), request(name, 'HID-LAB', 'SYN-1')])))
      .toHaveLength(checks.shown.length * 2);
    expect(clean([lab('Full blood count', 'http://loinc.org', '57021-8'), request('Malaria parasite', 'HID-LAB', 'MP-SMEAR'),
      lab('Synthetic facility test', 'HID-FACILITY', '7d1c3a52-5f0e-4c1b-9a63-2b8e4f6a9c01')])).toHaveLength(3);
  });

  it('judges any other kind as before: a name-only diagnosis by its name, a note or prescription without a code', () => {
    const diagnosis = (condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem: null, code: null, condition,
      clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, { title: condition });
    expect(clean([diagnosis('Essential hypertension'), diagnosis('HIV disease')]).map(r => r.title)).toEqual(['Essential hypertension']);
    expect(clean([record('prescription', { ...completed, medication: 'Amlodipine 5 mg tablets', status: 'active' },
      { title: 'Amlodipine 5 mg tablets' })])).toHaveLength(1);
  });
});

// Ola's calls for round 2 of her list of 7 Dec 2026 (#258, 7496653943): the names the review of that list left out,
// as test words only, so a diagnosis is judged as before. The fixture's rows (the block on her list, above) hold her
// examples; these check the two rules that make the typed and accented forms, every form of each. lab-api builds the
// same pattern string from the same helpers.
describe("Ola's calls for round 2: one-letter typos of hepatitis and genotype, and kanjamau and kogboogun with accents (S4)", () => {
  const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const missed = (names: string[]) => names.filter(name => !isSensitiveTest(name) || !sql.test(name));
  // Every spelling one letter from a word (left out, changed, added, or two side by side swapped), made here letter by
  // letter rather than by oneLetterTypos.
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
  // Every character from U+0080 to U+FFFF whose canonical decomposition (NFD) is the letter, in either case, then marks.
  const BMP = Array.from({ length: 0xff7f }, (_, i) => String.fromCharCode(0x80 + i)).filter(c => c < '\ud800' || c > '\udfff');
  const accented = (letter: string) => BMP.filter(c => {
    const d = c.normalize('NFD');
    return d.length > 1 && d[0]!.toLowerCase() === letter && /^[\u0300-\u036f]+$/.test(d.slice(1));
  });
  // Each word with each letter in turn written as each of its accented forms, in capitals, or followed by tone marks
  // typed apart (grave, acute, dot below), and each of those decomposed (NFD).
  const withAccents = (word: string) => [...word].flatMap((letter, i) => [...accented(letter), letter.toUpperCase(),
    `${letter}\u0300`, `${letter}\u0301\u0323`].map(form => word.slice(0, i) + form + word.slice(i + 1)))
    .flatMap(name => [name, name.normalize('NFD'), `Arun ${name} test`]);

  it('makes the typed forms by one rule: a letter left out, changed or added, or two swapped, as a whole word', () => {
    expect(oneLetterTypos('ab')).toBe('(?:[a-z]ab|[a-z]?b|ba|a[a-z]b|a[a-z]?|ab[a-z])');
    // With the review of round 2's wider forms: electrophoresis of or for Hb and Hb by or on it; ethanol with its specimen
    // after it and "S." before it; babies, the possessive, the sixth week and the week first for the infant PCR.
    for (const fragment of [oneLetterTypos('hepatitis'), `${oneLetterTypos('genotype')}s?`, 'p[^a-z0-9]*t[^a-z0-9]*urine',
      'electrophoresis[^a-z0-9]*(?:(?:of|for)[^a-z0-9]*)?h(?:a?emoglobin|gb|b)',
      'h(?:a?emoglobin|gb|b)[^a-z0-9]*(?:by|on)[^a-z0-9]*electrophoresis', 'h[^a-z0-9 ]+b[^a-z0-9]*(?:a[^a-z0-9]*[sc]|s[^a-z0-9]*[sc]|cc)',
      'h(?:a?emoglobin|gb|[^a-z0-9]*b)[^a-z0-9]*s[^a-z0-9]*(?:levels?|%|percent(?:age)?|quant[a-z]*|fractions?)',
      '(?:ethanol|etoh)[^a-z0-9]*(?:levels?|lvls?|tests?|assays?|screen[a-z]*|conc[a-z]*|serum|plasma|blood|urine|breath)',
      '(?:s|serum|plasma|blood|urine|breath)[^a-z0-9]*(?:ethanol|etoh)', 'bab(?:y|ie)s?[^a-z0-9]*(?:s[^a-z0-9]*)?pcr',
      'infants?[^a-z0-9]*(?:s[^a-z0-9]*)?pcr', '(?:6|six)(?:th)?[^a-z0-9]*w(?:ee)?ks?[^a-z0-9]*pcr', 'w(?:ee)?ks?[^a-z0-9]*(?:6|six)[^a-z0-9]*pcr'])
      expect([fragment, SENSITIVE_TEST_SQL_PATTERN.includes(`|${fragment}|`)]).toEqual([fragment, true]);
    // Test words only: none is in the shared list that a diagnosis's name is read with. (Kanjamau and kogboogun are in
    // it since Ola's call 3 for round 3: the block on round 3, below.)
    for (const fragment of [oneLetterTypos('hepatitis'), 'p[^a-z0-9]*t[^a-z0-9]*urine', 'bab(?:y|ie)s?[^a-z0-9]*(?:s[^a-z0-9]*)?pcr'])
      expect(SENSITIVE_TEST_FRAGMENTS).not.toContain(fragment);
  });

  it('hides every one-letter typo of hepatitis and genotype, alone and in a name', () => {
    const names = [...typos('hepatitis'), ...typos('genotype'), ...typos('genotype').map(name => `${name}s`)];
    expect(names.length).toBeGreaterThan(900);
    expect(missed(names.flatMap(name => [name, `${name[0]!.toUpperCase()}${name.slice(1)} B`, `Serum ${name} screen`]))).toEqual([]);
  });

  it('makes the accented forms from Unicode itself: each letter, every accented form in both cases, then marks', () => {
    expect(anyAccents('b')).toBe('[b\u1e02-\u1e07][\u0300-\u0344\u0346-\u036f]*');
    for (const letter of new Set('kanjamaukogboogun')) {
      const re = new RegExp(`^(?:${anyAccents(letter)})$`, 'i');
      expect([letter, BMP.filter(c => re.test(c))]).toEqual([letter, accented(letter)]);
      // Read with case, too: every form is written out in both cases, as PostgreSQL under a C collation folds no case
      // beyond ASCII (the review of round 2), so a class that left out a capital would fail here.
      const exact = new RegExp(`^(?:${anyAccents(letter)})$`);
      expect([letter, BMP.filter(c => exact.test(c))]).toEqual([letter, accented(letter)]);
    }
    // U+0345 is left out of the marks: read without case, JavaScript takes it for a capital iota (PostgreSQL under a C
    // collation does not), so the two would disagree on a name with a Greek iota in it.
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain('\u0345');
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toMatch(/['\\]/);
  });

  // The review of round 2: Hausa spells the word with its hooked k (U+0199, capital U+0198), a letter of its own that
  // has no decomposition, and types k' for it without a Hausa keyboard. Both cases are written out, read with case here.
  it('hides kanjamau with Hausa\'s hooked k in either case, or with its k set apart by any marks', () => {
    expect(SENSITIVE_TEST_SQL_PATTERN).toContain(`|${KANJAMAU}|`);
    const exact = new RegExp(SENSITIVE_TEST_SQL_PATTERN);
    expect(['\u0199anjamau', '\u0198anjamau', `\u0198${'\u00e0nj\u00e0m\u00e1\u00f9'.normalize('NFD')}`].map(name => exact.test(name)))
      .toEqual([true, true, true]);
    expect(missed(['\u0199anjamau', 'Cutar \u0199anjamau', 'Gwajin \u0199anjamau', '\u0198ANJAMAU', "K'anjamau", 'K\u2019anjamau', 'K-anjamau',
      'K anjamau', "Gwajin k'anjamau", ...withAccents('anjamau').filter(rest => !rest.startsWith('Arun ')).map(rest => `\u0199${rest}`)])).toEqual([]);
    for (const name of ['Kanja', '\u0199anja', "K'anja", 'Anjamau', 'Kan jamau'])
      expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
  });

  it.each(['kanjamau', 'kogboogun', 'kogbogun'])('hides %j with any accent or tone mark on any letter, precomposed or apart',
    (word) => {
      const names = withAccents(word);
      expect(names.length).toBeGreaterThan(300);
      expect(missed(names)).toEqual([]);
    });

  it('still shows the near names: a letter more or less than a word is not enough when the word is another', () => {
    for (const name of ['Hepatic', 'Hepatics', 'Heparin', 'Hepatology', 'Gentamicin level', 'Phenotype', 'Genome', 'PT', 'PT/INR', 'PTH',
      'Electrophoresis', 'Protein electrophoresis', 'Hb level', 'HbS', 'Methanol level', 'Baby FBC', '6-week check', 'Kogbo', 'Kanja', `kogbo\u0345ogun`])
      expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
  });
});

// Ola's call 3 for round 2 (#258, 7496653943): the everyday "determined" is shown. Since the review of round 2 the
// Determine kit is a whole word, or run on into anything but the everyday "determined", "determinedly" and
// "determines" ("DetermineHBsAg", "DetermineHepB", "DetermineR"), and "Determined" before a result is the kit written
// with a d ("Determined reactive"). The fragments are in the shared list, so a diagnosis's name changes too, as Ola
// wanted ("Cause not determined"). The fixture's rows hold the names and the values; lab-api's spec reads the same rows.
describe("Ola's call 3 for round 2: the Determine kit as a whole word, so \"determined\" is shown (S4)", () => {
  const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const diagnosis = (condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem: 'LOCAL', code: 'X1', condition,
    clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, { title: condition });
  const lab = (textValue: string, test = 'Blood group') => record('lab_result', { test, codeSystem: 'HID-LAB', code: 'BG-1',
    specimen: 'Blood (EDTA)', resultType: 'text', textValue, unit: null, referenceRange: null, recordedFlag: 'unknown',
    revisionKind: 'original', collectedAt: '2026-10-01T08:00:00.000Z', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' },
  { title: test });

  it('reads the kit as a whole word or glued to anything, in the shared list', () => {
    for (const fragment of [
      'determine(?:[a-ce-qt-z0-9][a-z0-9]*|r[a-z0-9]*|s[a-z0-9]+|d(?:[a-km-z0-9][a-z0-9]*|l(?:[a-xz0-9][a-z0-9]*|y[a-z0-9]+)?))?',
      'determined[^a-z0-9]*(?:(?:results?|(?:1st|first)[^a-z0-9]*(?:line|tests?))[^a-z0-9]*)?(?:non[^a-z0-9]*)?(?:reactive|n?r|ve)', '(?:unigold|statpak|oraquick|determine)hiv[a-z0-9]*',
      // Ola's call 1 for round 3: the kit's other results and test words after "Determined" (the block on round 3, below).
      'determined[^a-z0-9]*(?:(?:results?|(?:1st|first)[^a-z0-9]*(?:line|tests?))[^a-z0-9]*)?(?:(?:weak(?:ly)?|strong(?:ly)?)[^a-z0-9]*)?'
        + '(?:pos(?:itive)?|neg(?:ative)?|p|n|reactive|invalid|indeterminate|[+]|(?:faint|1|2|one|two)[^a-z0-9]*lines?)',
      'determined[^a-z0-9]*(?:1[^a-z0-9]*(?:2|&[^a-z0-9]*2)|i+[^a-z0-9]*i+|tests?|kits?|rdts?|rapid|screen[a-z]*|ag[^a-z0-9]*ab|combo|tp'
        + '|early[^a-z0-9]*detect|finger[^a-z0-9]*pricks?|strips?|cassettes?|(?:4th|fourth)[^a-z0-9]*gen[a-z]*)'])
      expect(SENSITIVE_TEST_FRAGMENTS).toContain(fragment);
    expect(SENSITIVE_TEST_SQL_PATTERN).not.toContain('determine[a-z');
    for (const name of ['Determine', 'Determine HIV', 'Determine HBsAg', 'Determine 1/2', 'Determine1/2', 'DetermineHBsAg', 'DetermineHCV',
      'DetermineSyphilis', 'DetermineTP', 'DetermineSyphilisTP', 'DetermineHIV', 'Rapid test (Determine)', 'DetermineHepB', 'DetermineTBLAM',
      'DetermineR', 'Determiner', 'Determinedreactive'])
      expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
  });

  // "determine" then any one or two letters or digits, and a few longer endings: hidden unless the word is "determined",
  // "determinedly" or "determines", so a glued kit name the list does not foresee is hidden too (the review of round 2).
  it('hides "determine" run on into any letters or digits but the three everyday words', () => {
    const chars = [...'abcdefghijklmnopqrstuvwxyz0123456789'];
    const endings = [...chars, ...chars.flatMap(a => chars.map(b => a + b)), 'dly', 'dlyx', 'dness', 'dnesses', 'rs', 'reactive', 'syph', 'hepb'];
    const wrong = endings.filter(ending => sql.test(`Determine${ending}`) === ['d', 'dly', 's'].includes(ending)
      || isSensitiveTest(`Determine${ending}`) !== sql.test(`Determine${ending}`));
    expect(endings.length).toBeGreaterThan(1300);
    expect(wrong).toEqual([]);
  });

  it('shows "determined", "determinedly" and "determines", as a test, a value and a diagnosis', () => {
    for (const text of ['Determined', 'Determinedly', 'Determines', 'Not determined', 'Blood group could not be determined', 'Determined by HPLC',
      'Not determined; repeat', 'Determined on repeat sample'])
      expect([text, isSensitiveTest(text), sql.test(text)]).toEqual([text, false, false]);
    expect(clean([lab('Blood group could not be determined'), lab('Not determined'), lab('Rh D type not determined, please repeat')]))
      .toHaveLength(3);
    expect(clean([diagnosis('Cause not determined'), diagnosis('Pyrexia, cause not yet determined'), diagnosis('Determined to stop smoking')])
      .map(r => r.title)).toEqual(['Cause not determined', 'Pyrexia, cause not yet determined', 'Determined to stop smoking']);
  });

  it('still hides the kit and the verb "determine" (the safe side), and every other sensitive word beside "determined"', () => {
    expect(clean([lab('Determine reactive'), lab('Unable to determine, please repeat'), lab('HIV status not determined')])).toEqual([]);
    expect(clean([diagnosis('Determine reactive'), diagnosis('HIV status not determined'), diagnosis('Retroviral status not determined')]))
      .toEqual([]);
  });

  // The review of round 2: "Determined" before a result is the kit written with a d, as a value and as a diagnosis's
  // name, and so is a glued kit name in a diagnosis; "Determined" before anything else is the everyday word.
  it('hides "Determined" before a result, and a glued kit name, as a value and as a diagnosis', () => {
    const kit = ['Determined reactive', 'Determined: Reactive', 'Determined - R', 'Determined +ve', 'Determined -ve', 'Determined NR',
      'Determined non-reactive', 'Determined Non Reactive'];
    expect(clean(kit.map(text => lab(text)))).toEqual([]);
    expect(clean([...kit, 'DetermineHepB positive', 'DetermineHBV'].map(diagnosis))).toEqual([]);
    expect(clean([lab('Determined by HPLC'), lab('Not determined; repeat'), diagnosis('Determined to stop smoking')])).toHaveLength(3);
  });
});

// Ola's calls for round 3 (#258, 8 Dec 2026), on the final check of round 2. The fixture's rows hold her examples as
// names, values, units, ranges and diagnoses; these check each call's rule as a whole, and what it leaves shown.
describe("Ola's calls for round 3: \"Determined\" results, ranges without the pregnancy words, local words as diagnoses (S4)", () => {
  const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');
  const diagnosis = (condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem: 'LOCAL', code: 'X1', condition,
    clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, { title: condition });
  const lab = (textValue: string | null, unit: string | null = null, referenceRange: string | null = null, test = 'Full blood count') =>
    record('lab_result', { test, codeSystem: 'HID-LAB', code: 'FBC-1', specimen: 'Blood (EDTA)', resultType: textValue === null ? 'numeric' : 'text',
      numericValue: textValue === null ? '11.8' : null, textValue, unit, referenceRange, recordedFlag: 'unknown', revisionKind: 'original',
      collectedAt: '2026-10-01T08:00:00.000Z', releasedAt: '2026-10-01T10:00:00.000Z', verification: 'released' }, { title: test });

  // Call 1: "Determined" before any of the kit's results or a test word is the kit, as round 1 read it; the fragments are
  // in the shared list, so a diagnosis's name is read the same way. The everyday "determined" before anything else is
  // still shown, as her call 3 for round 2 asked.
  it('call 1: hides "Determined" before a result or a test word, as a value, a name and a diagnosis', () => {
    const results = ['Determined positive', 'Determined: Positive', 'Determined pos', 'Determined (positive)', 'Determined negative',
      'Determined neg', 'Determined: weakly reactive', 'Determined - weak reactive', 'Determined strongly reactive', 'Determined: P',
      'Determined: N', 'Determined: indeterminate', 'Determined invalid'];
    const names = ['Determined 1/2', 'Determined 1&2', 'Determined I/II', 'Determined test', 'Determined rapid test', 'Determined kit',
      'Determined screening', 'Determined (rapid)', 'Determined RDT'];
    expect([...results, ...names].filter(text => !isSensitiveTest(text) || !sql.test(text))).toEqual([]);
    expect(clean([...results.map(text => lab(text)), ...names.map(name => lab('Normal', null, null, name))])).toEqual([]);
    expect(clean([...results, ...names].map(diagnosis))).toEqual([]);
    for (const text of ['Determined', 'Determined by HPLC', 'Not determined; repeat', 'Blood group determined: O positive',
      'Value determined, result to follow', 'Cause not determined', 'Fever, cause determined: malaria', 'Determined to stop smoking'])
      expect([text, isSensitiveTest(text), sql.test(text)]).toEqual([text, false, false]);
    expect(clean([diagnosis('Cause not determined'), diagnosis('Fever, cause determined: malaria'), lab('Blood group determined: O positive')]))
      .toHaveLength(3);
  });

  // The review of round 3: the kit's other words, which round 1 and production hide, after "Determined": "result(s)" or
  // the first test or line between it and the result, "+" and the kit's lines as results, and Ag/Ab, Combo, TP, Early
  // Detect, finger prick, strip, cassette and 4th gen as test words.
  it('call 1 (review): hides "Determined" before the kit\'s other words, as a value, a name and a diagnosis', () => {
    const results = ['Determined result: positive', 'Determined results: negative', 'Determined result: R', 'Determined result: NR',
      'Determined result negative', 'Determined (1st line): negative', 'Determined - 1st test: neg', 'Determined first line: reactive', 'Determined: +',
      'Determined (+)', 'Determined: faint line', 'Determined: 1 line', 'Determined: two lines'];
    const names = ['Determined Ag/Ab Combo', 'Determined Early Detect', 'Determined Combo', 'Determined AgAb', 'Determined Ag Ab', 'Determined TP',
      'Determined finger prick', 'Determined strip', 'Determined cassette', 'Determined 4th gen', 'Determined fourth generation'];
    expect([...results, ...names].filter(text => !isSensitiveTest(text) || !sql.test(text))).toEqual([]);
    expect(clean([...results.map(text => lab(text)), ...names.map(name => lab('Normal', null, null, name))])).toEqual([]);
    expect(clean([...results, ...names].map(diagnosis))).toEqual([]);
    // "Result" or the first test with no result after it, and everyday words, stay shown.
    for (const text of ['Value determined, result to follow', 'Not determined, results pending', 'Not determined; first test not done',
      'Determined on repeat sample', 'Determined result', 'Determined 1st test', 'Determined by strip method'])
      expect([text, isSensitiveTest(text), sql.test(text)]).toEqual([text, false, false]);
    // An everyday "determined" before one of these words is hidden too: the safe side.
    expect(clean([lab('Glucose not determined, strips out of stock'), lab('Rh determined: +')])).toEqual([]);
  });

  it('call 1: hides the everyday "determined" before one of those words too, on the safe side', () => {
    const safeSide = ['Not determined; test repeated', 'Rh D determined: negative', 'Rhesus determined: positive', 'Titre not determined, kit expired'];
    expect(clean(safeSide.map(text => lab(text)))).toEqual([]);
  });

  // Call 2: a reference range is read with the test list less its pregnancy words, a named group that stays in its
  // places in the lists, so the test and diagnosis patterns are as they were; the range's string is built from the same
  // fragments (lab-api builds the same one, and both query specs pin it).
  it('call 2: builds the range\'s pattern from the test list less the pregnancy words, each in the list once', () => {
    expect(SENSITIVE_PREGNANCY_FRAGMENTS.slice(1)).toEqual(['preg', 'pregnan[a-z]*', 'pr[ae]g?n?[ae]n?cy[a-z]*']);
    expect(SENSITIVE_TEST_FRAGMENTS).toContain(SENSITIVE_PREGNANCY_FRAGMENTS[0]);
    let rest = SENSITIVE_TEST_SQL_PATTERN;
    for (const fragment of SENSITIVE_PREGNANCY_FRAGMENTS) {
      expect([fragment, rest.split(`|${fragment}|`).length]).toEqual([fragment, 2]);
      rest = rest.replace(`|${fragment}|`, '|');
    }
    expect(SENSITIVE_RANGE_SQL_PATTERN).toBe(rest);
    expect(SENSITIVE_RANGE_SQL_PATTERN.match(/\(\?[^:]/g)).toEqual(['(?!']);
    expect(SENSITIVE_RANGE_SQL_PATTERN).not.toMatch(/['\\]/);
  });

  // The review of round 3: the antenatal panel includes the HIV, hepatitis B and syphilis tests, so it is not a
  // pregnancy word. Round 2's one antenatal fragment is now two side by side in the shared list, the panel and the
  // booking visit, which together read what it read; only the booking visit is in the group.
  it('call 2: reads the antenatal panel in a range, and only the booking visit is a pregnancy word', () => {
    const booking = SENSITIVE_PREGNANCY_FRAGMENTS[0];
    expect(booking.endsWith(')?booking')).toBe(true);
    const panel = `${booking.slice(0, -'booking'.length)}(?:profiles?|panels?|screen[a-z]*|tests?|investigations?|labs?|bloods?)`;
    expect(SENSITIVE_TEST_FRAGMENTS).toEqual(expect.arrayContaining([panel, booking]));
    expect(SENSITIVE_TEST_SQL_PATTERN).toContain(`|${panel}|${booking}|`);
    expect(SENSITIVE_RANGE_SQL_PATTERN).toContain(`|${panel}|`);
    const ranges = ['Antenatal screen: non-reactive', 'ANC profile: all non-reactive', 'Booking bloods: negative', 'Antenatal panel: negative',
      'Antenatal profile: NR', 'Prenatal screen: non-reactive', 'Antenatal screening: negative', 'Obstetric panel: non-reactive'];
    expect(clean(ranges.map(range => lab(null, 'g/dL', range)))).toEqual([]);
    expect(clean(['Antenatal booking: 11.0 or more', 'ANC booking: Hb 11.0 or more', 'Antenatal booking visit: Hb 11.0 g/dL or more']
      .map(range => lab(null, 'g/dL', range)))).toHaveLength(3);
    // A range that names the pregnancy test hides the result: "pregnancy test" is a test word, not a pregnancy word.
    expect(clean(['Pregnancy test: negative', 'Urine pregnancy test: negative', 'Preg test: neg', 'Pregtest: negative']
      .map(range => lab(null, 'mIU/mL', range)))).toEqual([]);
    expect(['Pregtest', 'PregTest (urine)', 'Pregnancy-test'].filter(name => !isSensitiveTest(name) || !sql.test(name))).toEqual([]);
    // As a test's name and a diagnosis, the two read what the one fragment read.
    const old = new RegExp(`(?<![a-z0-9])${booking.slice(0, -'booking'.length)}(?:profiles?|panels?|screen[a-z]*|tests?|investigations?|labs?|bloods?|booking)(?![a-z0-9])`, 'i');
    for (const name of [...ranges, 'Antenatal booking', 'ANC booking bloods', 'Bookingbloods', 'Antenatal care panel', 'Antenatal clinic', 'Booking'])
      expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, old.test(name), old.test(name)]);
  });

  it('call 2: shows an Hb, TSH or prolactin result whose range has a pregnancy row, and hides one whose range has another word', () => {
    const shown = ['Women (non-pregnant): 12-16 g/dL', 'Adult: 12-16; pregnancy: > 11', 'Pregnancy, first trimester: 0.1-2.5 mIU/L',
      'Non-pregnant: < 25 ng/mL', 'Antenatal booking: 11.0 or more'];
    expect(clean(shown.map(range => lab(null, 'g/dL', range)))).toHaveLength(shown.length);
    expect(clean(['HIV negative (antenatal booking)', 'HBsAg: negative; pregnancy: repeat in third trimester',
      'Non-pregnant: < 5 mIU/mL (beta-hCG)', 'Non-reactive (HIV-1/2)', 'Retro: negative'].map(range => lab(null, 'g/dL', range)))).toEqual([]);
    // The value, the unit and the specimen keep the whole list, pregnancy words too.
    expect(clean([lab('Women (non-pregnant): 12-16 g/dL'), lab(null, 'mIU/L (pregnancy)'), lab('Pregnancy test positive')])).toEqual([]);
    // A diagnosis and a request are read as before: an antenatal panel or a pregnancy is still hidden there.
    expect(clean([diagnosis('Pregnancy, 12 weeks'), diagnosis('Antenatal booking bloods'),
      record('investigation', { ...completed, test: 'Antenatal booking bloods', codeSystem: 'HID-LAB', code: 'ANC-1', status: 'completed' },
        { title: 'Antenatal booking bloods' })])).toEqual([]);
  });

  // Call 3: kanjamau and kogboogun, HIV in Hausa and Yoruba, are in the shared list, so a diagnosis's name is read with
  // them as a test's is: every accent form, the hooked k and k' (as built for tests in round 2 and its review).
  it('call 3: reads kanjamau and kogboogun in a diagnosis\'s name, with every accent form and the hooked k', () => {
    const checks: { diagnosis: { hidden: string[]; shown: string[] } } = JSON.parse(
      readFileSync(join(__dirname, '../../../test/fixtures/sensitive-test-names-7-dec-2026.json'), 'utf8'));
    expect(SENSITIVE_TEST_FRAGMENTS).toContain(KANJAMAU);
    expect(SENSITIVE_TEST_FRAGMENTS).toContain(KOGBOOGUN);
    expect(checks.diagnosis.hidden.length).toBeGreaterThanOrEqual(15);
    expect(clean(checks.diagnosis.hidden.map(diagnosis))).toEqual([]);
    expect(clean(checks.diagnosis.shown.map(diagnosis)).map(r => r.title)).toEqual(checks.diagnosis.shown);
    // Every accented form of each letter (Unicode's own table), as the test-name block for round 2 makes them.
    const BMP = Array.from({ length: 0xff7f }, (_, i) => String.fromCharCode(0x80 + i)).filter(c => c < '\ud800' || c > '\udfff');
    const accented = (letter: string) => BMP.filter(c => {
      const d = c.normalize('NFD');
      return d.length > 1 && d[0]!.toLowerCase() === letter && /^[\u0300-\u036f]+$/.test(d.slice(1));
    });
    const forms = ['kanjamau', 'kogboogun', 'kogbogun'].flatMap(word => [...word].flatMap((letter, i) =>
      [...accented(letter), letter.toUpperCase(), `${letter}\u0300`].map(form => word.slice(0, i) + form + word.slice(i + 1))))
      .flatMap(name => [name, name.normalize('NFD'), `Cutar ${name}`]);
    expect(forms.length).toBeGreaterThan(2000);
    expect(clean([...forms, '\u0199anjamau', 'Cutar \u0198ANJAMAU', "Gwajin k'anjamau"].map(diagnosis))).toEqual([]);
  });

  // Call 4: the items round 2 left. Kogboogun split by spaces or hyphens between any two letters (the three forms she
  // named split it in three places), as a test and, since call 3, as a diagnosis; EtOH read as ethanol; an alcohol level
  // and serum alcohol; "H.b" with no space between the H and the b; the Hausa k and k' kept.
  it('call 4: hides kogboogun split by spaces or hyphens anywhere, as a test and a diagnosis, with any accents', () => {
    const split = ['kog boogun', 'k\u00f2-gb\u00f3\u00f2g\u00f9n', 'arun kogbo ogun', 'Ko gboogun', 'K\u00f2 gb\u00f3\u00f2g\u00f9n', 'Arun ko gbo ogun',
      'Kogbo-ogun', 'KO GBOOGUN', 'Ko gbo o gun', 'Kogbo  -  ogun', 'Kogb ogun', 'K\u00f2 gb\u00f3 o\u00f2g\u00f9n', 'Arun ko gbo oogun', 'Kogbo oogun'];
    const names = split.flatMap(name => [name, name.normalize('NFD'), `${name} test`]);
    expect(names.filter(name => !isSensitiveTest(name) || !sql.test(name))).toEqual([]);
    expect(clean(split.map(diagnosis))).toEqual([]);
    expect(SENSITIVE_TEST_SQL_PATTERN).toContain(`|${KOGBOOGUN}|`);
    // Spaces and hyphens only: another mark does not split it, and kanjamau is never split.
    for (const name of ['Kog_boogun', 'Kog.boogun', 'Kan jamau', 'Kanja mau', 'Kogbo', 'Kog', 'Kogi', 'Ogun', 'Kogboooogun'])
      expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
  });

  it('call 4: reads EtOH as ethanol, an alcohol level and serum alcohol; "EtOH" and "Alcohol" alone stay shown', () => {
    const hidden = ['EtOH level', 'Serum EtOH', 'S. EtOH', 'EtOH (serum)', 'Blood EtOH', 'EtOH lvl', 'EtOH test', 'Alcohol level', 'Alcohol levels',
      'Serum alcohol', 'Plasma alcohol', 'Urine alcohol', 'Breath alcohol', 'Alcohol lvl', 'Ethyl alcohol level',
      // The review of round 3: an alcohol assay, screen or concentration, as ethanol's test words.
      'Alcohol screen', 'Alcohol screening', 'Alcohol assay', 'Alcohol concentration', 'Alcohol conc.', 'Blood alcohol concentration'];
    expect(hidden.filter(name => !isSensitiveTest(name) || !sql.test(name))).toEqual([]);
    for (const name of ['EtOH', 'Alcohol', 'Alcohol swab', 'Isopropyl alcohol', 'Fixed in 95% EtOH', 'Specimen in 70% EtOH', 'Methanol level',
      'Skin cleaned with alcohol; blood drawn', 'Alcohol-based hand rub', 'Alcohol (serum)'])
      expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, false, false]);
    // Test words only: a diagnosis is judged as before.
    expect(clean([diagnosis('Alcohol level raised on admission'), diagnosis('Serum alcohol 80 mg/dL, not intoxicated')])).toHaveLength(2);
  });

  it('call 4: reads "H.b" only with no space between the H and the b, so a verifier\'s initial is not Hb', () => {
    for (const name of ['H.b SS', 'H.b AS', 'H-b SC', 'H.B. AS', 'H/b CC', 'Hb SS', 'Hb S level', 'H.b S level'])
      expect([name, isSensitiveTest(name), sql.test(name)]).toEqual([name, true, true]);
    for (const text of ['Verified by H. BSc', 'Verified by A.H. BSc, AMLSCN', 'Checked: Bello H. B.Sc MLS', 'H b SS', 'H. b AS'])
      expect([text, isSensitiveTest(text), sql.test(text)]).toEqual([text, false, false]);
    expect(clean([lab('Verified by H. BSc'), lab('Normocytic normochromic. Checked: Bello H. B.Sc MLS')])).toHaveLength(2);
  });

  // Call 5: what round 2 hid and named nowhere (the final check of round 2, findings B and C), pinned on the safe side
  // rather than narrowed: "ethanol" then any marks then "levels" or "conc..." is the ethanol test ("Ethanol, levels",
  // "Ethanol concentration"), and p24 before " h" could only be told from "P/24 h" by a second look-ahead, which the list
  // may not have. A diagnosis with "determined - r" reads as "Determined R", the kit and R for reactive.
  it('call 5: pins the fixative values, the unit "P/24 h" and "determined - r" in a diagnosis as safe-side hides', () => {
    const checks: { resultText: { hiddenOnTheSafeSide: string[] }; unit: { hiddenOnTheSafeSide: string[] };
      diagnosis: { hiddenOnTheSafeSide: string[] } } = JSON.parse(
      readFileSync(join(__dirname, '../../../test/fixtures/sensitive-test-names-7-dec-2026.json'), 'utf8'));
    expect(checks.resultText.hiddenOnTheSafeSide).toEqual(expect.arrayContaining(['Fixed in 95% ethanol, levels of cellularity adequate',
      'Ethanol concentration of fixative: 95%']));
    expect(checks.unit.hiddenOnTheSafeSide).toContain('P/24 h');
    expect(checks.diagnosis.hiddenOnTheSafeSide).toEqual(expect.arrayContaining(['Cause not yet determined - r/o malaria']));
    expect(clean([lab('Fixed in 95% ethanol, levels of cellularity adequate'), lab('Ethanol concentration of fixative: 95%'),
      lab(null, 'P/24 h'), ...checks.diagnosis.hiddenOnTheSafeSide.map(diagnosis)])).toEqual([]);
    // Without the "- r": shown, as call 3 of round 2 asked.
    expect(clean([diagnosis('Cause not yet determined, malaria to be excluded'), lab('Fixed in 95% ethanol'), lab(null, 'g/24 h')])).toHaveLength(3);
  });

  // The review of round 3 (R3-6, R3-7): the safe-side costs Ola will meet most often, pinned so she sees them. Call 1's
  // "N" reads "N/A" after an everyday "determined", and its test words read a diagnosis that names tests; kogboogun split
  // into its three words is also the ordinary Yoruba phrase "kò gbọ́ oògùn" ("does not respond to medicine").
  it('calls 1 and 4: pins "Not determined (N/A)", a diagnosis naming tests and the Yoruba phrase as safe-side hides', () => {
    const checks: { resultText: { hiddenOnTheSafeSide: string[] }; diagnosis: { hiddenOnTheSafeSide: string[] } } = JSON.parse(
      readFileSync(join(__dirname, '../../../test/fixtures/sensitive-test-names-7-dec-2026.json'), 'utf8'));
    expect(checks.resultText.hiddenOnTheSafeSide).toContain('Not determined (N/A)');
    expect(checks.diagnosis.hiddenOnTheSafeSide).toEqual(expect.arrayContaining(['Pyrexia, cause not determined; tests pending',
      'Iba ti ko gbo oogun']));
    expect(clean([lab('Not determined (N/A)'), diagnosis('Pyrexia, cause not determined; tests pending'), diagnosis('Iba ti ko gbo oogun'),
      diagnosis('Ib\u00e0 t\u00ed k\u00f2 gb\u1ecd\u0301 o\u00f2g\u00f9n')])).toEqual([]);
    // Near texts stay shown: no "N" after "determined", no test word, and the Yoruba words without "oogun".
    expect(clean([lab('Not determined'), diagnosis('Pyrexia, cause not determined'), diagnosis('Eti ko gbo'), diagnosis('Ko gbo oro'),
      diagnosis('Ogun')])).toHaveLength(5);
  });

  it('call 4: keeps kanjamau with the Hausa hooked k and with k\'', () => {
    expect(SENSITIVE_TEST_SQL_PATTERN).toContain(`|${KANJAMAU}|`);
    expect(['\u0199anjamau', 'Cutar \u0199anjamau', '\u0198ANJAMAU', "K'anjamau", "Gwajin k'anjamau"]
      .filter(name => !isSensitiveTest(name) || !sql.test(name))).toEqual([]);
  });
});

describe('Records and files the patient added: what stays out of their chat (0185, 0187)', () => {
  const diagnosis = (condition: string) => record('diagnosis', { _encounterId: encounterId, codeSystem: 'ICD-10', code: 'I10', condition,
    clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null, notes: null }, { title: condition });
  const entry = (title: string, type: string, more: Record<string, unknown> = {}): Evidence => evidence({ kind: 'patient_entry',
    id: '55555555-5555-4555-8555-000000000001', version: '1', title, recordedAt: '2026-10-20T09:00:00.000Z', effectiveAt: null,
    provenance: 'Synthetic', quality: 'patient reported', fields: { type, place: null, date: '2026-10-01', notes: null, ...more } });
  const file = (name: string, text: string, entryId = '55555555-5555-4555-8555-000000000001'): Evidence => evidence({
    kind: 'patient_entry_document', id: '66666666-6666-4666-8666-000000000001', version: '1', title: name,
    recordedAt: '2026-10-20T09:00:00.000Z', effectiveAt: null, provenance: 'Synthetic', quality: 'machine extracted, unverified',
    fields: { text, _entryId: entryId } });

  // The clinical lead confirms: a condition the patient names is judged as a clinician's diagnosis of it is.
  it('shows "Sickle cell disease" the patient added as a diagnosis, as a clinician\'s, and hides the tests for it', () => {
    for (const name of ['Sickle cell disease', 'Sickle cell anaemia', 'Sickle cell crisis', 'Sickle-cell disease', 'Diabetes'])
      expect([name, clean([entry(name, 'diagnosis')]).length, clean([diagnosis(name)]).length]).toEqual([name, 1, 1]);
    expect(clean([entry('Sickle cell disease', 'diagnosis', { place: 'Sickle cell clinic, Synthetic Hospital',
      notes: 'Last sickle cell crisis in March' })])).toHaveLength(1);
    // A test's name, whatever type the patient chose; "sickle cell" on any other type may be the test.
    for (const name of ['Genotype AS', 'Genotype SS', 'Sickle cell test', 'Sickle cell screening', 'Sickle cell status', 'Sickling test', 'Hb SS',
      'Hepatitis B', 'Depression', 'HIV'])
      expect([name, isSensitivePatientEntry({ type: 'diagnosis', title: name, place: null, notes: null })]).toEqual([name, true]);
    expect(clean([entry('Sickle cell disease', 'diagnosis', { notes: 'Genotype SS' }),
      entry('Sickle cell disease', 'diagnosis', { notes: 'Sickle cell test done at school' })])).toEqual([]);
    for (const type of ['test', 'imaging', 'visit', 'medicine', 'vaccination', 'other', undefined])
      expect([type, isSensitivePatientEntry({ type, title: 'Sickle cell', place: null, notes: null })]).toEqual([type, true]);
  });

  const REPORT = 'Page 1: Synthetic Laboratory\nPage 1: Malaria parasite: not seen\nPage 1: Haemoglobin 12.5 g/dL';
  it('reads a file\'s own text with the three lists, whatever its record is called', () => {
    const blood = entry('Blood test', 'test');
    expect(clean([blood, file('scan.pdf', REPORT)]).map(record => record.kind)).toEqual(['patient_entry', 'patient_entry_document']);
    for (const words of ['HIV 1/2 antibodies REACTIVE', 'Hepatitis B surface antigen: negative', 'VDRL non-reactive', 'Pregnancy test: positive',
      'Tab. Tenofovir/Lamivudine/Dolutegravir once a day', 'Impression: invasive carcinoma', 'Genotype: AS', 'Assessment: major depression'])
      expect([words, clean([blood, file('scan.pdf', `${REPORT}\nPage 2: ${words}`)]).map(record => record.kind)]).toEqual([words, ['patient_entry']]);
    // A file goes by its text also on a diagnosis: a page that names sickle cell may be the test's.
    expect(clean([entry('Sickle cell disease', 'diagnosis'), file('scan.pdf', 'Page 1: Sickle cell solubility: positive')])
      .map(record => record.kind)).toEqual(['patient_entry']);
  });

  it('reads a file\'s own name, however its words are joined, and leaves the names a phone gives alone', () => {
    for (const name of ['HIV result.pdf', 'HIV_result.pdf', 'hiv-test.jpg', 'HIVResult2026.pdf', 'HIVresult.pdf', 'hivresult.pdf', 'MyHIVTest.pdf',
      'VDRL.png', 'HepatitisBReport.pdf', 'pregnancytest.jpg', 'CD4count.pdf', 'Genotype_AS.png', 'biopsy.pdf', 'tenofovir.jpg'])
      expect([name, isSensitivePatientFile({ name }), clean([entry('Blood test', 'test'), file(name, REPORT)]).length]).toEqual([name, true, 1]);
    for (const name of ['WhatsApp Image 2026-10-20 at 9.12.33 PM (1).jpeg', 'IMG-20261020-WA0004.jpg', 'IMG_20261020_091233.jpg',
      'Screenshot 2026-10-20 at 9.12.33 AM.png', 'CamScanner 10-20-2026 09.12.pdf', 'PXL_20261020_091233123.jpg', 'Scan_0001.pdf', 'image.png',
      'DSC_0123.JPG', 'LatestReport.pdf', 'Lab result 24.pdf', 'Malaria test.pdf', 'heart clinic.pdf', ''])
      expect([name, isSensitivePatientFile({ name })]).toEqual([name, false]);
  });

  it('reads a long page quickly, also one made of marks, so one file never holds the service up', () => {
    const started = Date.now();
    for (const page of ['.'.repeat(200_000), 'h.'.repeat(100_000), `sickle${' '.repeat(199_000)}`, REPORT.repeat(2_000)])
      expect(isSensitivePatientFile({ name: 'scan.pdf', text: page })).toBe(false);
    expect(Date.now() - started).toBeLessThan(5_000);
  });
});

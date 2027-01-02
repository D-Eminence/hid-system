import { SENSITIVE_TEST_SQL_PATTERN, isSensitiveTest, patientEvidence, type PatientProfileInput } from './patient-evidence.policy';
import { evidence, type Evidence, type SourceKind } from './patient-evidence.types';

// What must stay visible to the patient beside the private items of 28 Dec 2026 (patient-evidence.policy.private-items.spec.ts):
// ordinary care whose names lie near the sensitive lists, and tuberculosis. Fictional patient and records only.
const profile: PatientProfileInput = { firstName: 'Tunde', lastName: 'Bello', fullName: 'Tunde Bello', dateOfBirth: '1988-03-12', gender: 'male' };
const today = new Date('2026-12-28T09:00:00.000Z');
const encounterId = '60000000-0000-4000-8000-000000000031';
const completed = { _encounterId: encounterId, _encounterStatus: 'completed' };
let n = 0;
const record = (kind: SourceKind, fields: Record<string, unknown>, title: string) => {
  n += 1;
  return evidence({ kind, id: `31313131-3131-4131-8131-${String(n).padStart(12, '0')}`, version: '1', title,
    recordedAt: '2026-10-01T10:00:00.000Z', effectiveAt: null, provenance: 'Synthetic provenance', quality: 'recorded', fields });
};
const clean = (records: Evidence[]) => patientEvidence(records, profile, today);
const kept = (input: Evidence) => clean([input]).length === 1;
const diagnosis = (condition: string, code = 'X1', codeSystem = 'LOCAL') => record('diagnosis', { _encounterId: encounterId, codeSystem, code,
  condition, clinicalStatus: 'active', verificationStatus: 'confirmed', onsetAt: null, abatementAt: null }, condition);
const prescription = (medication: string) => record('prescription', { ...completed, medication, route: 'Oral', startsOn: '2026-10-01',
  endsOn: null, status: 'active' }, medication);
const request = (test: string) => record('investigation', { ...completed, test, codeSystem: 'LOCAL', code: 'X1', status: 'active' }, test);
const lab = (test: string, more: Record<string, unknown> = {}) => record('lab_result', { test, codeSystem: 'LOCAL', code: 'X1',
  specimen: 'Blood', resultType: 'text', textValue: 'Synthetic value', recordedFlag: 'normal', releasedAt: '2026-10-01T10:00:00.000Z',
  verification: 'released', ...more }, test);
const sql = new RegExp(SENSITIVE_TEST_SQL_PATTERN, 'i');

describe('Stays visible: medicines', () => {
  const MEDICINES: Record<string, string[]> = {
    'ordinary contraceptives': ['Levonorgestrel', 'Levonorgestrel tablet', 'Levonorgestrel/ethinylestradiol', 'Levonorgestrel/ethinylestradiol (Microgynon)', 'Levonorgestrel implant (Jadelle)',
      'Levonorgestrel intrauterine system (Mirena)', 'LNG-IUS (Mirena)', 'Etonogestrel implant (Implanon)', 'Nexplanon', 'Medroxyprogesterone acetate (Depo-Provera)', 'Sayana Press',
      'Norethisterone enantate (Noristerat)', 'Combined oral contraceptive pill', 'Copper IUD'],
    'medicines also given for other illnesses': ['Ribavirin', 'Methotrexate', 'Methotrexate weekly', 'Rituximab', 'Hydroxyurea', 'Hydroxycarbamide', 'Interferon', 'Interferon alfa', 'Peginterferon',
      'Interferon beta-1a', 'Peginterferon beta-1a', 'Interferon gamma-1b', 'Azathioprine', 'Mycophenolate', 'Hydroxychloroquine', 'Tofacitinib', 'Ruxolitinib'],
    'medicines for pain and anaesthesia': ['Tramadol', 'Codeine phosphate', 'Dihydrocodeine', 'Paracetamol/codeine', 'Morphine sulfate', 'Fentanyl', 'Ketamine', 'Paracetamol', 'Ibuprofen',
      'Diclofenac', 'Naloxone'],
    'other ordinary medicines': ['Amlodipine', 'Metformin', 'Artemether/lumefantrine', 'Ciprofloxacin', 'Salbutamol inhaler', 'Ferrous sulphate', 'Folic acid', 'Prednisolone', 'Aciclovir', 'Oseltamivir',
      'Sofradex ear drops', 'Omeprazole', 'Oxytocin', 'Tranexamic acid', 'Diazepam', 'Vitamin B complex', 'Fluconazole'],
    'tuberculosis medicines': ['Rifampicin', 'Rifampin', 'Isoniazid', 'INH', 'Ethambutol', 'Pyrazinamide', 'Rifampicin/isoniazid/pyrazinamide/ethambutol (RHZE)', 'RHZE', 'RH', 'Streptomycin',
      'Bedaquiline', 'Levofloxacin', 'Linezolid', 'Rifapentine', 'Anti-TB chemotherapy', 'TB chemotherapy', 'Antituberculous chemotherapy', 'Short-course chemotherapy (RHZE)',
      'Chemotherapy for tuberculosis'],
    'preventive chemotherapy for worms, and the plan for treating dehydration': ['Preventive chemotherapy (ivermectin + albendazole)', 'Preventive chemotherapy with praziquantel', 'ORS Plan B',
      'Oral rehydration salts (Plan B)', 'ORS + zinc, treatment plan B', 'Dehydration treatment, Plan B', 'ORS Plan A'],
  };
  it.each(Object.entries(MEDICINES))('keeps %s', (_group, medicines) => {
    for (const medicine of medicines) for (const form of [medicine, medicine.toUpperCase()])
      expect([form, kept(prescription(form))]).toEqual([form, true]);
  });

  it('keeps an ordinary medicine from the same visit as a sensitive diagnosis: a prescription is judged by its own name', () => {
    expect(clean([diagnosis('HIV disease', 'B20', 'ICD-10'), prescription('Paracetamol')]).map(r => r.kind)).toEqual(['prescription']);
  });
});

describe('Stays visible: diagnoses', () => {
  const DIAGNOSES: Record<string, string[]> = {
    'an overdose that is accidental, or not said to be deliberate': ['Accidental overdose', 'Accidental paracetamol overdose', 'Accidental overdose of iron tablets in a child', 'Overdose', 'Overdose (accidental)',
      'Insulin overdose', 'Warfarin overdose', 'Paracetamol overdose', 'Unintentional overdose', 'Overdose, unintentional', 'Non-intentional overdose', 'Not intentional overdose',
      'Overdose, not deliberate', 'Overdose, non-deliberate', 'Overdose without intent', 'Overdose, no deliberate intent', 'Accidental poisoning by kerosene',
      'Not an intentional overdose', 'Was not a deliberate overdose', 'Overdose, not considered deliberate', 'Overdose, not thought to be intentional', 'Overdose, accidental rather than deliberate',
      'Overdose, never deliberate', 'Overdose, neither deliberate nor intentional', 'Overdose, unlikely to be deliberate', 'Un-intentional overdose', 'Overdose, not with intent',
      'Overdose with intent unknown', 'Overdose with intent undetermined', 'Accidental overdose with intent to relieve pain'],
    'a poisoning or an ingestion that is accidental, or not said to be deliberate': ['Accidental ingestion of bleach', 'Unintentional ingestion of kerosene', 'Button battery ingestion', 'Food poisoning',
      'Organophosphate poisoning', 'Poisoning, not intentional', 'Poisoning, undetermined intent'],
    'words near the self-harm and abuse wording': ['Intentional weight loss', 'Neglected fracture', 'Neglected childhood asthma', 'Treatment abandonment', 'Accidental injury', 'Cataract OD', 'Tortuous aorta', 'Tortuous retinal vessels', 'Torticollis', 'Unilateral neglect after stroke', 'Left hemineglect', 'Neglected wound', 'Drug allergy'],
    'words near the contraception and delivery wording': ['Tubal occlusion', 'Bilateral tubal occlusion', 'Right tubal occlusion on HSG', 'Bilateral tubal blockage', 'Tubal factor infertility',
      'Copper deficiency', 'Copper toxicity', 'Menstrual irregularity', 'Birth asphyxia', 'Delayed delivery of oxygen', 'Lactation mastitis', 'Lactational mastitis', 'Lactating adenoma of breast', 'Lactose intolerance', 'Lactic acidosis', 'Mastitis', 'Live vaccine reaction',
      'Delivery of care plan review', 'Delayed delivery of supplies', 'Intrauterine adhesions', 'Neonatal jaundice', 'Low birth weight'],
    'words near the blood neoplasm wording': ['Polycythaemia', 'Secondary polycythaemia', 'Reactive thrombocytosis', 'Thrombocytopenia', 'Essential hypertension', 'Essential tremor', 'Osteomyelitis',
      'Myelopathy', 'Iron deficiency anaemia', 'Mast cell activation', 'Pulmonary fibrosis',
      'Refractory iron deficiency anaemia', 'Immune thrombocytopenic purpura', 'Primary immune thrombocytopenia', 'Pigmented mole'],
    'chromosome and marrow conditions, which the test words also name': ['Down syndrome', "Down's syndrome", 'Trisomy 21 (Down syndrome)', 'Trisomy 21', 'Chromosome 22q11 deletion', 'Aplastic anaemia (bone marrow failure)',
      'Bone marrow suppression due to co-trimoxazole'],
    'allergies and reactions that name a medicine or a test word': ['Allergy to opioids', 'Opioid allergy', 'Adverse reaction to opiates', 'Allergy to opiate analgesics', 'Opioid-induced constipation',
      'Chronic pain on long-term opioids', 'Morphine allergy', 'Allergy to codeine', 'Ethanol allergy', 'Ketamine reaction', 'Barbiturate hypersensitivity', 'Benzodiazepine allergy'],
    'ordinary words the questionnaires share': ['Clinical audit', 'Case reviewed at clinical audit', 'Rib cage contusion', 'Fractured rib cage'],
    'other ordinary diagnoses': ['Hypertension', 'Malaria', 'Malaria (uncomplicated)', 'Typhoid fever', 'Type 2 diabetes mellitus', 'Asthma', 'Anaemia', 'Liver abscess', 'Sickle cell anaemia',
      'Upper respiratory tract infection', 'Mycoplasma pneumonia'],
  };
  it.each(Object.entries(DIAGNOSES))('keeps %s', (_group, conditions) => {
    for (const condition of conditions) for (const [codeSystem, code] of [['LOCAL', 'X1'], ['http://snomed.info/sct', '100001'], ['ICD-10', 'I10']] as const)
      expect([condition, codeSystem, kept(diagnosis(condition, code, codeSystem))]).toEqual([condition, codeSystem, true]);
  });

  it('keeps tuberculosis, by its ICD-10 codes and by name', () => {
    for (const [code, condition] of [['A15.0', 'Tuberculosis of lung'], ['A15', 'Pulmonary tuberculosis, bacteriologically confirmed'], ['A15.9', 'Respiratory TB'],
      ['A16.2', 'Pulmonary tuberculosis without mention of bacteriological confirmation'], ['A17.0', 'Tuberculous meningitis'], ['A18.0', 'Tuberculosis of spine (Pott disease)'],
      ['A18.2', 'Tuberculous peripheral lymphadenopathy'], ['A19', 'Disseminated TB'], ['A19.9', 'Miliary tuberculosis'], ['Z20.1', 'Contact with tuberculosis'],
      ['Z11.1', 'Special screening examination for respiratory tuberculosis']] as const)
      for (const codeSystem of ['ICD-10', 'urn:oid:2.16.840.1.113883.6.3', 'LOCAL'])
        expect([code, codeSystem, condition, kept(diagnosis(condition, code, codeSystem))]).toEqual([code, codeSystem, condition, true]);
  });
});

describe('Stays visible: tests', () => {
  const TB_TESTS = ['GeneXpert MTB/RIF', 'GeneXpert', 'Xpert MTB/RIF Ultra', 'MTB/RIF', 'Sputum GeneXpert', 'AFB smear', 'Sputum AFB', 'Sputum for AFB x3', 'Acid-fast bacilli smear',
    'Ziehl-Neelsen stain', 'ZN stain', 'Mantoux test', 'Mantoux', 'TST', 'Tuberculin skin test', 'IGRA', 'Interferon gamma release assay', 'QuantiFERON-TB Gold Plus', 'QuantiFERON', 'T-SPOT.TB',
    'Sputum culture for TB', 'TB culture', 'Mycobacterial culture', 'Sputum culture (MTB)', 'Line probe assay (TB)', 'TB drug susceptibility testing',
    'TB drug panel', 'MDR-TB drug panel', 'First-line anti-TB drug panel', 'Second-line drug panel', 'Drug panel for TB', 'Drug susceptibility panel'];
  const ORDINARY = ['Full blood count', 'Haemoglobin', 'Packed cell volume', 'Erythrocyte sedimentation rate', 'Malaria parasite (MRDT)', 'Widal', 'Fasting blood sugar', 'Urinalysis', 'Urine microscopy',
    'Stool microscopy', 'Liver function tests', 'Electrolytes', 'Thyroid function', 'Prothrombin time', 'Lactate', 'Blood culture', 'Joint aspirate culture', 'Chest X-ray', 'ANC',
    'Absolute neutrophil count (ANC)', 'Drug level', 'Antenatal ultrasound', 'Second trimester scan', 'Rib cage X-ray', 'Clinical audit',
    'Urine for drug susceptibility', 'Urine for drug sensitivity', 'Swab, nuchal abscess'];

  it('keeps tuberculosis tests, as a result and as a request', () => {
    for (const test of TB_TESTS)
      expect([test, isSensitiveTest(test), sql.test(test), kept(lab(test, { specimen: 'Sputum' })), kept(request(test))]).toEqual([test, false, false, true, true]);
  });

  it('hides the urine TB-LAM tests, which are read as advanced HIV disease care', () => {
    for (const test of ['TB LAM', 'TB-LAM', 'Urine LF-LAM'])
      expect([test, isSensitiveTest(test), sql.test(test), kept(lab(test, { specimen: 'Urine' })), kept(request(test))]).toEqual([test, true, true, false, false]);
  });

  it('keeps ordinary tests, as a result and as a request', () => {
    for (const test of ORDINARY)
      expect([test, isSensitiveTest(test), sql.test(test), kept(lab(test)), kept(request(test))]).toEqual([test, false, false, true, true]);
  });

  it('keeps ordinary words in the text and the specimen of a result', () => {
    for (const textValue of ['Reviewed at the clinical audit', 'Clinical audit: C. difficile isolate kept', 'Fractured rib cage', 'Specimen in 70% ethanol', 'Rifampicin sensitive',
      'Drug panel: rifampicin sensitive, isoniazid sensitive', 'MTB resistant, second-line drug panel advised', 'Nuchal rigidity present', 'Acid-fast bacilli seen', 'MTB detected, rifampicin resistance not detected'])
      expect([textValue, kept(lab('Synthetic test', { textValue }))]).toEqual([textValue, true]);
    expect(kept(lab('Full blood count', { specimen: 'Bone marrow' }))).toBe(true);
  });
});

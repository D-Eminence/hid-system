import { RequestMethod } from '@nestjs/common';
import { HTTP_CODE_METADATA, METHOD_METADATA, PATH_METADATA } from '@nestjs/common/constants';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import { REQUIRED_PERMISSIONS } from '../../common/decorators';
import type { DataAccessContext, HidRequest } from '../../common/request-context';
import { CURRENT_PRESCRIPTIONS_QUERY, DUPLICATE_CHECK_NOT_RUN, DuplicateMedicineCheckDto, DuplicateMedicineChecker,
  DuplicateMedicinesController, duplicateMessage, hyphenatedMedicines, matchKind, medicineIngredients,
  medicineName } from './duplicate-medicines';
import { PrescriptionsController } from './prescriptions.controller';

// Fictional ids and medicines only.
const patientId = 'a1b2c3d4-0000-4000-8000-000000000001';
const facilityId = 'a1b2c3d4-0000-4000-8000-000000000002';
const encounterId = 'a1b2c3d4-0000-4000-8000-000000000003';
const id = (n: number) => `a1b2c3d4-0000-4000-8000-${String(n).padStart(12, '0')}`;

const context = { correlationId: 'duplicate-check-correlation', facilityId, membershipId: id(90),
  purposeOfUse: 'direct-care', actor: { id: 'staff:doctor', subject: 'staff:doctor', accountId: id(91), roles: ['doctor'],
    permissions: ['ehr.prescription.write'], facilityIds: [facilityId], facilities: [], authenticationMethod: 'local' },
} as unknown as DataAccessContext;

const row = (n: number, medicationDisplay: string, extra: Record<string, unknown> = {}) => ({
  id: id(n), encounterId, medicationDisplay, medicationCodeSystem: null, medicationCode: null, status: 'active',
  startsOn: '2026-11-10', endsOn: null, createdAt: new Date('2026-11-10T08:00:00Z'), ...extra });

/** A repository whose run behaves as ClinicalRepository.run: the operation's value, its details kept for the audit. */
function harness(rows: unknown[], allowed: boolean | null = true) {
  const audits: unknown[] = [];
  const query = jest.fn(async (sql: string) => {
    if (sql.includes('ehr.context_allows')) return { rows: [{ allowed }] };
    if (sql === CURRENT_PRESCRIPTIONS_QUERY) return { rows };
    return { rows: [] };
  });
  const repository = { run: jest.fn(async (_context: unknown, _patientId: unknown, access: unknown, event: unknown,
    operation: (client: unknown) => Promise<{ value: unknown; details?: unknown }>) => {
    const result = await operation({ query });
    audits.push({ access, event, details: result.details });
    return result.value;
  }) };
  return { checker: new DuplicateMedicineChecker(repository as never), query, repository, audits };
}

describe('the medicine name (ORD-10 phase 1)', () => {
  it.each([
    ['Amoxicillin 500 mg capsules', 'amoxicillin'],
    ['amoxicillin 250mg', 'amoxicillin'],
    ['AMOXICILLIN (Amoxil) 500mg caps', 'amoxicillin'],
    ['Paracetamol 1 g tablet', 'paracetamol'],
    ['Artemether/Lumefantrine 20/120 mg', 'artemether lumefantrine'],
    ['Metformin 500 mg extended release', 'metformin'],
    ['500 mg', ''],
    // A number takes only itself and a unit word with it, never the next medicine's name.
    ['Codeine 30 paracetamol 500', 'codeine paracetamol'],
    ['Paracetamol 500 caffeine 65', 'paracetamol caffeine'],
    ['Paracetamol 500mg + Caffeine 65mg', 'paracetamol caffeine'],
    // A name such as b12 or d3 keeps its digits.
    ['Vitamin B12 1000 mcg', 'vitamin b12'],
    ['Vitamin B6 50mg', 'vitamin b6'],
    ['Vitamin B1', 'vitamin b1'],
    ['Vitamin D3 1000 IU', 'vitamin d3'],
    // A ratio is one number; a word after it with no separator qualifies the medicine.
    ['Insulin 70/30 mixtard', 'insulin mixtard'],
    ['Amoxicillin 250 mg/5 ml suspension', 'amoxicillin'],
    ['Paracetamol 1,000 mg x30', 'paracetamol'],
  ])('%s is %s', (display, name) => expect(medicineName(display)).toBe(name));

  it.each([
    ['Codeine 30 paracetamol 500', ['codeine', 'paracetamol']],
    ['Artemether/Lumefantrine 20/120 mg', ['artemether', 'lumefantrine']],
    ['Amoxicillin and clavulanic acid 625 mg', ['amoxicillin', 'clavulanic acid']],
    ['Vitamin B12 1000 mcg', ['vitamin b12']],
    ['Insulin 70/30 mixtard', ['insulin mixtard']],
  ])('%s names the medicines %j', (display, names) => expect(medicineIngredients(display)).toEqual(names));

  const free = (medicationDisplay: string) => ({ medicationDisplay, medicationCodeSystem: null, medicationCode: null });
  it.each([
    // A combination product and one of its medicines: the double-dosing case, either way round.
    ['Paracetamol 1 g', 'Codeine 30 paracetamol 500', 'name'],
    ['Codeine 30 paracetamol 500', 'Paracetamol 500 mg tablets', 'name'],
    ['Paracetamol 1 g', 'Paracetamol 500 caffeine 65', 'name'],
    ['Artemether 80 mg injection', 'Artemether/Lumefantrine 20/120 mg', 'name'],
    ['Codeine 30 paracetamol 500', 'Codeine 30 paracetamol 500', 'name'],
    // Different medicines that only share a word or a number.
    ['Vitamin B12 1000 mcg', 'Vitamin B6 50mg', undefined],
    ['Vitamin B1', 'Vitamin B12 1000 mcg', undefined],
    ['Insulin', 'Insulin 70/30 mixtard', undefined],
    ['Codeine 30 mg', 'Paracetamol 500 caffeine 65', undefined],
  ])('%s against a current %s matches by %s', (display, current, kind) =>
    expect(matchKind({ medicationDisplay: display }, free(current))).toBe(kind));

  it.each([
    ['Amoxicillin-clavulanic acid 625 mg', ['amoxicillin', 'clavulanic acid']],
    ['Tenofovir-lamivudine-dolutegravir', ['tenofovir', 'lamivudine', 'dolutegravir']],
    ['Paracetamol 500 mg - caffeine 65 mg', ['paracetamol', 'caffeine']],
    ['Artemether\u2013Lumefantrine 20/120', ['artemether', 'lumefantrine']],
    // One name written with a hyphen: only a part that names a medicine is kept.
    ['Co-trimoxazole 480 mg', ['trimoxazole']],
    ['Vitamin-C 1000 mg', []],
    ['Anti-D 1500 IU', []],
    ['Potassium-chloride', []],
    // No hyphen between words: nothing to add, whatever the strength looks like.
    ['Amoxicillin-500mg', []],
    ['Coartem 20-120 mg', []],
    ['Amoxicillin/clavulanic acid', []],
    // After a strength: a form, a note or a maker, unless the part has a strength of its own.
    ['Enoxaparin 40 mg pre-filled syringe', ['enoxaparin']],
    ['Enoxaparin 40 mg pre-filled syringe 0.4 ml', ['enoxaparin']],
    ['Aspirin 75 mg enteric-coated', ['aspirin']],
    ['Paracetamol 120 mg/5 ml - Emzor', ['paracetamol']],
    ['Morphine 10 mg/ml - after meals', ['morphine']],
    ['Fentanyl 25 mcg/hour - extended-release patch', ['fentanyl']],
    ['Paracetamol 120 mg/5 ml - caffeine 10 mg/5 ml', ['paracetamol', 'caffeine']],
    ['Paracetamol 500 mg - Emzor', ['paracetamol']],
    ['Metformin 500 mg - take 1 tablet after meals', ['metformin']],
    ['Amoxicillin 500 mg-clavulanic acid 125', ['amoxicillin', 'clavulanic acid']],
    ['Artesunate 100 mg-amodiaquine 270 mg', ['artesunate', 'amodiaquine']],
    ['Lopinavir 200 mg/ritonavir 50 mg - Emzor', ['lopinavir', 'ritonavir']],
    ['5-fluorouracil-leucovorin', ['fluorouracil', 'leucovorin']],
    // A metal with its salt is a name; short names staff write.
    ['Ferrous sulphate-folic acid', ['ferrous sulphate', 'folic acid']],
    ['ORS-zinc', ['ors', 'zinc']],
    ['Zinc-oxide', []],
    ['TDF-3TC-DTG', ['tdf', 'lamivudine', 'dtg']],
  ])('a hyphen in %s joins %j', (display, parts) => expect(hyphenatedMedicines(display)).toEqual(parts));

  it.each([
    // The double-dosing case with a hyphen, either way round and between two combinations.
    ['Amoxicillin 500 mg', 'Amoxicillin-clavulanic acid 625 mg', 'name'],
    ['Amoxicillin-clavulanic acid 625 mg', 'Amoxicillin 500 mg', 'name'],
    ['Ampicillin-cloxacillin 500 mg', 'Cloxacillin 250 mg', 'name'],
    ['Artemether-lumefantrine 20/120 mg', 'Artemether 80 mg injection', 'name'],
    ['Artemether-Lumefantrine', 'Artemether/Lumefantrine 20/120 mg', 'name'],
    ['Lumefantrine-artemether', 'Artemether-lumefantrine', 'name'],
    ['Lamivudine-zidovudine', 'Tenofovir-lamivudine-dolutegravir', 'name'],
    ['Paracetamol 1 g', 'Paracetamol 500 mg - caffeine 65 mg', 'name'],
    ['N-acetylcysteine 600 mg', 'Acetylcysteine 200 mg', 'name'],
    // The same name with and without its hyphen still matches.
    ['Co-trimoxazole 480 mg', 'Co trimoxazole 960 mg', 'name'],
    ['Vitamin-C 100 mg', 'Vitamin C 1000 mg', 'name'],
    ['Ferrous-sulphate 200 mg', 'Ferrous sulphate 200 mg', 'name'],
    // Different medicines that share only a prefix, a salt, a group or a direction.
    ['Co-trimoxazole 480 mg', 'Co-amoxiclav 625 mg', undefined],
    ['Anti-D 1500 IU', 'Anti-tetanus serum', undefined],
    ['Vitamin-C 1000 mg', 'Vitamin-D 1000 IU', undefined],
    ['Sodium-chloride 0.9%', 'Potassium-chloride 600 mg', undefined],
    ['Sodium-valproate 200 mg', 'Sodium-bicarbonate', undefined],
    ['Ferrous-sulphate 200 mg', 'Magnesium-sulphate', undefined],
    ['Betamethasone-dipropionate', 'Beclometasone-dipropionate', undefined],
    ['Testosterone-enanthate', 'Fluphenazine-enanthate', undefined],
    ['Cefuroxime-axetil', 'Cefpodoxime-proxetil', undefined],
    ['Hepatitis-A vaccine', 'Hepatitis-B vaccine', undefined],
    ['Measles-vaccine', 'Polio-vaccine', undefined],
    // Given together on purpose.
    ['Anti-tetanus', 'Tetanus-toxoid', undefined],
    ['Anti-rabies', 'Rabies-vaccine', undefined],
    ['Insulin-glargine', 'Insulin-aspart', undefined],
    ['Insulin-glargine', 'Insulin', undefined],
    ['Depo-Provera 150 mg', 'Depo-Medrol 40 mg', undefined],
    ['Folic-acid 5 mg', 'Mefenamic-acid 500 mg', undefined],
    ['Aspirin once-daily', 'Metformin twice-daily', undefined],
    ['Alpha-tocopherol', 'Alpha-lipoic acid', undefined],
    // A form, a note or a maker after the strength, or before it.
    ['Salbutamol 100 mcg metered-dose inhaler', 'Beclometasone 100 mcg metered-dose inhaler', undefined],
    ['Salbutamol - metered-dose inhaler', 'Beclometasone - metered-dose inhaler', undefined],
    ['Enoxaparin 40 mg pre-filled syringe', 'Epoetin 4000 IU pre-filled syringe', undefined],
    ['Enoxaparin - pre-filled syringe', 'Epoetin - pre-filled syringe', undefined],
    ['Metformin 500 mg - after meals', 'Ibuprofen 400 mg - after meals', undefined],
    ['Metformin - after meals', 'Ibuprofen - after meals', undefined],
    ['Paracetamol 500 mg - Emzor', 'Amoxicillin 500 mg - Emzor', undefined],
    ['Paracetamol 120 mg/5 ml - Emzor', 'Amoxicillin 125 mg/5 ml - Emzor', undefined],
    ['Salbutamol-inh', 'Beclometasone-inh', undefined],
    // The same medicine with a form after its strength.
    ['Aspirin 75 mg enteric-coated', 'Aspirin 75 mg', 'name'],
    ['Aspirin enteric-coated 75 mg', 'Aspirin 75 mg', 'name'],
    ['Diclofenac sustained-release 100 mg', 'Diclofenac 50 mg', 'name'],
    ['Enoxaparin 40 mg pre-filled syringe', 'Enoxaparin 60 mg', 'name'],
    ['Paracetamol 120 mg/5 ml - Emzor', 'Paracetamol 500 mg', 'name'],
    ['Diclofenac 100 mg sustained-release', 'Tramadol 100 mg sustained-release', undefined],
    ...['sustained', 'delayed', 'prolonged', 'controlled', 'immediate', 'slow'].map((word): [string, string, undefined] =>
      [`Diclofenac - ${word}-release`, `Tramadol - ${word}-release`, undefined]),
    ['Leuprorelin - slow-releasing', 'Morphine - slow-releasing', undefined],
    ['Prednisolone - short-course', 'Artesunate - short-course', undefined],
    // The medicine before such a note is still read, and a second one with its own strength.
    ['Paracetamol 500 mg - Emzor', 'Paracetamol 1 g', 'name'],
    ['Amoxicillin 500 mg-clavulanic acid', 'Amoxicillin 250 mg', 'name'],
    ['Artesunate 100 mg-amodiaquine 270 mg', 'Amodiaquine 200 mg', 'name'],
    // A metal with its salt, and the short names staff write.
    ['Ferrous sulphate-folic acid', 'Ferrous sulphate 200 mg', 'name'],
    ['Ferrous sulphate-folic acid', 'Ferrous fumarate 200 mg', undefined],
    ['ORS-zinc', 'ORS', 'name'],
    ['AZT-3TC', 'AZT 300 mg', 'name'],
    ['AZT-3TC', 'Lamivudine 150 mg', 'name'],
    ['TDF-3TC-DTG', 'TDF/3TC/EFV', 'name'],
    ['Factor-VIII', 'Factor-IX', undefined],
    ['Normal-saline', 'Dextrose-saline', undefined],
    ['Acetyl-salicylic acid', 'Acetyl-cysteine', undefined],
    ['ORS-zinc', 'Zinc 20 mg', 'name'],
    ['Zinc-oxide', 'Zinc 20 mg', undefined],
    ['Losartan-HCTZ 50/12.5 mg', 'HCTZ 25 mg', 'name'],
    ['Tramadol-PCM 37.5/325 mg', 'PCM 1 g', 'name'],
    // A short-acting and a long-acting insulin are given together on purpose; the same one twice still warns.
    ['Humulin-R 100 IU/ml', 'Humulin-N 100 IU/ml', undefined],
    ['Wosulin-R', 'Wosulin-N', undefined],
    ['Insuman-Rapid', 'Insuman-Basal', undefined],
    ['Lantus-SoloStar', 'Apidra-SoloStar', undefined],
    ['NovoRapid-FlexPen', 'Levemir-FlexPen', undefined],
    ['Humalog-KwikPen', 'Basaglar-KwikPen', undefined],
    ['Humulin-R', 'Humulin R 100 IU/ml', 'name'],
    ['Lantus-SoloStar', 'Lantus 100 IU/ml', 'name'],
    // One name written with its hyphen and as one word.
    ['Co-trimoxazole 480 mg', 'Cotrimoxazole 960 mg', 'name'],
    ['Ampi-clox 500 mg', 'Ampiclox', 'name'],
    ['Nor-adrenaline', 'Noradrenaline 4 mg', 'name'],
    ['Co-trimoxazole', 'Co-amoxiclav', undefined],
    // A strength without a unit, a ratio or a percent sign before the hyphen.
    ['Metformin 500 - after meals', 'Metformin 850 mg', 'name'],
    ['Paracetamol 500 - Emzor', 'Paracetamol 1 g', 'name'],
    ['Coartem 20/120 - after meals', 'Coartem 80/480', 'name'],
    ['Timolol 0.5% - nocte', 'Timolol 0.5% eye drops', 'name'],
    ['5-fluorouracil', 'Fluorouracil 500 mg', 'name'],
    ['Paracetamol 500 - Emzor', 'Amoxicillin 500 - Emzor', undefined],
    ['Timolol 0.5% - nocte', 'Latanoprost 0.005% - nocte', undefined],
    // The strength before the name, or in brackets.
    ['Tab 500mg Paracetamol - Emzor', 'Tab Paracetamol 500mg', 'name'],
    ['Caps 500 mg Amoxicillin-clavulanic acid', 'Amoxicillin 500 mg', 'name'],
    ['Inj 80 mg Artemether-lumefantrine', 'Artemether', 'name'],
    ['500 mg Paracetamol - after meals', 'Paracetamol 1 g', 'name'],
    ['500 mg Paracetamol - Acme', '500 mg Amoxicillin - Acme', undefined],
    ['Tab 500mg Paracetamol - Acme', 'Tab 500mg Amoxicillin - Acme', undefined],
    ['Paracetamol (500 mg) - Acme', 'Amoxicillin (500 mg) - Acme', undefined],
    ['Paracetamol (500 mg) - Acme', 'Paracetamol 1 g', 'name'],
    ['Paracetamol (Panadol) - Acme', 'Paracetamol 1 g', 'name'],
    ['Gutt Timolol - right eye', 'Gutt Chloramphenicol - right eye', undefined],
    // INH is isoniazid beside another TB medicine, and an inhaler elsewhere.
    ['Rifampicin-INH', 'INH 300 mg', 'name'],
    ['Salbutamol-INH', 'Beclometasone-INH', undefined],
    // A direction, a route or a maker with no strength before it, and the rarer dashes.
    ['Clotrimazole cream - apply twice daily', 'Hydrocortisone cream - apply twice daily', undefined],
    ['Salbutamol - nebules', 'Ipratropium - nebules', undefined],
    ['Paracetamol - every 6 hours', 'Ibuprofen - every 8 hours', undefined],
    ['Paracetamol - Emzor', 'Amoxicillin - Emzor', undefined],
    ['500 mg Paracetamol - Fidson', '500 mg Amoxicillin - Fidson', undefined],
    ['Amoxicillin\u2212clavulanic acid', 'Amoxicillin 500 mg', 'name'],
    ['Amoxicillin -- clavulanic acid', 'Amoxicillin 500 mg', 'name'],
    ['Paracetamol sugar-free 120 mg/5 ml', 'Paracetamol 500 mg', 'name'],
  ])('%s against a current %s, one with a hyphen, matches by %s', (display, current, kind) => {
    expect(matchKind({ medicationDisplay: display }, free(current))).toBe(kind);
    expect(matchKind({ medicationDisplay: current }, free(display))).toBe(kind);
  });

  it.each([
    // The names a space or a slash separates are read as before, and lamivudine is added to them.
    ['AZT 3TC 300/150 mg', 'AZT 300 mg'],
    ['TDF 3TC DTG 300/300/50 mg', 'TDF 300 mg'],
    ['Zidovudine 3TC 300/150 mg', 'Zidovudine 300 mg'],
    ['AZT/3TC 300/150 mg', 'AZT 300 mg'],
    ['AZT 3TC 300/150 mg', 'Lamivudine 150 mg'],
    ['3TC 150 mg', 'Lamivudine 150 mg tablets'],
    ['3TC 150 mg', '3TC'],
  ])('%s against a current %s, with lamivudine written 3TC, matches by name', (display, current) => {
    expect(matchKind({ medicationDisplay: display }, free(current))).toBe('name');
    expect(matchKind({ medicationDisplay: current }, free(display))).toBe('name');
  });

  it('matches by code within the same code system, or by name', () => {
    expect(matchKind({ medicationDisplay: 'Amoxil', medicationCodeSystem: 'ATC', medicationCode: 'J01CA04' },
      { medicationDisplay: 'Amoxicillin', medicationCodeSystem: 'atc', medicationCode: 'j01ca04' })).toBe('code');
    expect(matchKind({ medicationDisplay: 'Amoxil', medicationCodeSystem: 'ATC', medicationCode: 'J01CA04' },
      { medicationDisplay: 'Something else', medicationCodeSystem: 'RxNorm', medicationCode: 'J01CA04' })).toBeUndefined();
    expect(matchKind({ medicationDisplay: 'Amoxicillin 500 mg' },
      { medicationDisplay: 'amoxicillin 250mg', medicationCodeSystem: null, medicationCode: null })).toBe('name');
    expect(matchKind({ medicationDisplay: 'Amoxicillin 500 mg' },
      { medicationDisplay: 'Ampicillin 500 mg', medicationCodeSystem: null, medicationCode: null })).toBeUndefined();
    expect(matchKind({ medicationDisplay: '500 mg' },
      { medicationDisplay: '500 mg', medicationCodeSystem: null, medicationCode: null })).toBeUndefined();
  });

  it('says it in plain words, and nothing when there is nothing', () => {
    expect(duplicateMessage(0)).toBeNull();
    expect(duplicateMessage(1)).toBe('This patient already has a current prescription for this medicine. Check it before you continue.');
    expect(duplicateMessage(2)).toBe('This patient already has 2 current prescriptions for this medicine. Check them before you continue.');
    expect(`${duplicateMessage(1)} ${duplicateMessage(3)}`).not.toMatch(/unverified/i);
  });
});

describe('the duplicate-medicine check (ORD-10 phase 1)', () => {
  it('warns about current prescriptions of the same medicine, read under consent, and audits counts only', async () => {
    const { checker, query, audits } = harness([
      row(1, 'Amoxicillin 250 mg', { status: 'on_hold', endsOn: '2026-11-30' }),
      row(2, 'Paracetamol 1 g'),
      row(3, 'Amoxil', { medicationCodeSystem: 'ATC', medicationCode: 'J01CA04', status: 'draft' }),
    ]);
    const answer = await checker.check(context, patientId, { medicationDisplay: 'Amoxicillin 500 mg capsules',
      medicationCodeSystem: 'ATC', medicationCode: 'J01CA04' });
    expect(answer).toEqual({ checked: true, message: 'This patient already has 2 current prescriptions for this medicine. Check them before you continue.',
      matches: [
        { prescriptionId: id(1), encounterId, medicationDisplay: 'Amoxicillin 250 mg', status: 'on_hold',
          startsOn: '2026-11-10', endsOn: '2026-11-30', createdAt: '2026-11-10T08:00:00.000Z', matchedBy: 'name' },
        { prescriptionId: id(3), encounterId, medicationDisplay: 'Amoxil', status: 'draft', startsOn: '2026-11-10',
          endsOn: null, createdAt: '2026-11-10T08:00:00.000Z', matchedBy: 'code' },
      ] });
    expect(query).toHaveBeenCalledWith(CURRENT_PRESCRIPTIONS_QUERY, [patientId, facilityId, null, 500]);
    expect(audits).toEqual([{ access: 'read_records', event: { action: 'ehr.prescription.duplicate-check',
      resourceType: 'prescription', resourceId: patientId }, details: { comparedCount: 3, matchCount: 2 } }]);
    expect(JSON.stringify(audits)).not.toMatch(/amoxicillin/i);
  });

  it('compares only current prescriptions at this facility, leaving out the one being changed', async () => {
    const { checker, query } = harness([]);
    const answer = await checker.check(context, patientId, { medicationDisplay: 'Amoxicillin', excludePrescriptionId: id(7) });
    expect(answer).toEqual({ checked: true, matches: [], message: null });
    expect(query).toHaveBeenCalledWith(CURRENT_PRESCRIPTIONS_QUERY, [patientId, facilityId, id(7), 500]);
    expect(CURRENT_PRESCRIPTIONS_QUERY).toMatch(/status in \('draft', 'active', 'on_hold'\)/);
    expect(CURRENT_PRESCRIPTIONS_QUERY).toMatch(/facility_id = \$2/);
    expect(CURRENT_PRESCRIPTIONS_QUERY).toMatch(/ends_on >= \(now\(\) at time zone 'Africa\/Lagos'\)::date/);
    expect(CURRENT_PRESCRIPTIONS_QUERY).not.toMatch(/\b(insert|update|delete|for update|for share)\b/i);
  });

  it('refuses rather than answer "no match" when the records cannot be read here', async () => {
    const { checker, query } = harness([row(1, 'Amoxicillin')], false);
    await expect(checker.check(context, patientId, { medicationDisplay: 'Amoxicillin' }))
      .rejects.toMatchObject({ status: 403, code: 'CONSENT_REQUIRED' });
    expect(query).not.toHaveBeenCalledWith(CURRENT_PRESCRIPTIONS_QUERY, expect.anything());
  });

  it('takes the medicine in the body only, with the same limits as a prescription', async () => {
    const check = (body: unknown) => validate(plainToInstance(DuplicateMedicineCheckDto, body),
      { whitelist: true, forbidNonWhitelisted: true });
    expect(await check({ medicationDisplay: 'Amoxicillin' })).toEqual([]);
    expect(await check({ medicationDisplay: '' })).not.toEqual([]);
    expect(await check({ medicationDisplay: 'A'.repeat(501) })).not.toEqual([]);
    expect(await check({ medicationDisplay: 'Amoxicillin', excludePrescriptionId: 'not-an-id' })).not.toEqual([]);
    expect(await check({ medicationDisplay: 'Amoxicillin', healthId: 'HID-ABC123' })).not.toEqual([]);
  });

  it('is POST ehr/patients/:patientId/duplicate-medicine-check, 200, for those who may prescribe', () => {
    const handler = DuplicateMedicinesController.prototype.check;
    expect(Reflect.getMetadata(PATH_METADATA, DuplicateMedicinesController)).toBe('ehr/patients/:patientId');
    expect(Reflect.getMetadata(PATH_METADATA, handler)).toBe('duplicate-medicine-check');
    expect(Reflect.getMetadata(METHOD_METADATA, handler)).toBe(RequestMethod.POST);
    expect(Reflect.getMetadata(HTTP_CODE_METADATA, handler)).toBe(200);
    expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, handler)).toEqual(['ehr.prescription.write']);
  });
});

describe('a new prescription carries the warning, and never fails because of it', () => {
  const request = { actor: { id: 'staff:doctor', subject: 'staff:doctor', accountId: id(91), roles: [], permissions: [],
    facilityIds: [facilityId], facilities: [], facility: { membershipId: id(90) }, authenticationMethod: 'local' },
  facilityId, correlationId: 'correlation-123456', method: 'POST',
  header: (name: string) => (name === 'x-purpose-of-use' ? 'direct-care' : undefined) } as unknown as HidRequest;
  const created = { id: id(5), medicationDisplay: 'Amoxicillin 500 mg', medicationCodeSystem: null,
    medicationCode: null, status: 'active' };

  it('adds duplicateMedicines, leaving the new prescription itself out', async () => {
    const { checker, query } = harness([row(1, 'Amoxicillin 250 mg')]);
    const prescriptions = { create: jest.fn().mockResolvedValue(created) };
    const controller = new PrescriptionsController(prescriptions as never, {} as never, checker);
    const answer = await controller.create(request, patientId, encounterId, 'idempotency-key-123456', {} as never);
    expect(answer).toMatchObject({ ...created, duplicateMedicines: { checked: true, matches: [{ prescriptionId: id(1) }] } });
    expect(query).toHaveBeenCalledWith(CURRENT_PRESCRIPTIONS_QUERY, [patientId, facilityId, id(5), 500]);
  });

  it('says the check did not run when it cannot, and still answers the create', async () => {
    const repository = { run: jest.fn().mockRejectedValue(new Error('identity down')) };
    const prescriptions = { create: jest.fn().mockResolvedValue(created) };
    const controller = new PrescriptionsController(prescriptions as never, {} as never,
      new DuplicateMedicineChecker(repository as never));
    expect(await controller.create(request, patientId, encounterId, 'idempotency-key-123456', {} as never))
      .toEqual({ ...created, duplicateMedicines: DUPLICATE_CHECK_NOT_RUN });
  });

  it('does not look for duplicates of a prescription created already ended', async () => {
    const { checker, repository } = harness([row(1, 'Amoxicillin')]);
    const answer = await checker.afterCreate(context, patientId, { ...created, status: 'cancelled' });
    expect(answer.duplicateMedicines).toEqual({ checked: true, matches: [], message: null });
    expect(repository.run).not.toHaveBeenCalled();
  });
});

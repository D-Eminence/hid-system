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
    // The strength before a combination, or in brackets inside one: each medicine counts, up to a hyphen with spaces.
    ['500 mg Amoxicillin-clavulanic acid', 'Clavulanic acid', 'name'],
    ['150 mg Rifampicin-isoniazid', 'Isoniazid 300 mg', 'name'],
    ['Tab 300/300/50 mg Tenofovir-3TC-dolutegravir', 'Dolutegravir 50 mg', 'name'],
    ['Losartan (50 mg)-hydrochlorothiazide', 'Hydrochlorothiazide 25 mg', 'name'],
    ['120 mg/5 ml Paracetamol - Acme', 'Paracetamol 500 mg', 'name'],
    ['100 mg slow-release Tramadol', 'Tramadol 50 mg', 'name'],
    ['500 mg Paracetamol - Acme-Lagos', '500 mg Amoxicillin - Acme-Lagos', undefined],
    ['Paracetamol 120 mg/5 ml-Acme', 'Amoxicillin 125 mg/5 ml-Acme', undefined],
    ['100 mg slow-release Tramadol', '100 mg slow-release Diclofenac', undefined],
    // Directions typed with the name are no part of it.
    ['Humulin R - before meals', 'Humulin R', 'name'],
    ['Vitamin B-complex', 'B-complex', 'name'],
    ['Magnesium trisilicate - after meals', 'Magnesium trisilicate', 'name'],
    ['GTN sublingual - when needed', 'GTN sublingual', 'name'],
    ['Metformin 500 mg bd', 'Metformin 850 mg', 'name'],
    ['Paracetamol 500 mg - 1 tablet twice daily', 'Paracetamol 1 g', 'name'],
    ['Paracetamol 500 mg as needed for pain', 'Paracetamol 1 g', 'name'],
    ['Amlodipine 5 mg od', 'Take amlodipine 10 mg nocte', 'name'],
    ['AS 100 mg', 'AS 50 mg daily', 'name'],
    ['Humulin R - before meals', 'Humulin N - at bedtime', undefined],
    ['Vitamin A daily', 'Vitamin D daily', undefined],
    ['Vitamin B-complex', 'Vitamin B6', undefined],
    // Nor do two medicines with the same directions match.
    ['Amoxicillin 500 mg tds x 5/7', 'Paracetamol 1 g tds x 5/7', undefined],
    ['Amoxicillin 500 mg for 5 days', 'Ibuprofen 400 mg for 5 days', undefined],
    ['Metronidazole 400 mg take 1 tablet twice daily', 'Omeprazole 20 mg take 1 tablet twice daily', undefined],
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

  // As prescribers type them: the dose, the times and the days in the same line as the name.
  it.each([
    ['Tab. Ciprotab 500mg bd x 5/7', 'Ciprotab 500 mg'],
    ['Caps Omeprazole 20mg b.d x 2/52', 'Omeprazole 20mg od'],
    ['Inj Gentamicin 80mg i.m. 8hrly x 5/7', 'Gentamicin 80mg IM stat'],
    ['Susp Ibuprofen 100mg/5ml, 5mls t.d.s. x 3/7', 'Ibuprofen 400mg tds'],
    ['Tab Folic Acid 5mg od x 1/12', 'Folic acid 5 mg daily'],
    ['Tab Lisinopril 5mg od x 30/7', 'T. Lisinopril 10mg nocte'],
    ['Tab Amlodipine 5 mg o.d x 1/12', 'Amlodipine 10 mg once a day'],
    ['IVF N/S 1L 8hrly x 24hrs', 'IV N/S 500mls 6hrly'],
    ['Diclofenac 75mg IM stat, then 50mg bd x 5/7', 'Tab Diclofenac 50mg bd pc'],
    ['Tab Prednisolone 5mg, two tablets three times a day', 'Prednisolone 20mg mane'],
    ['Glucophage 500mg twice a day with meals', 'T. Glucophage 1g bd'],
    ['Tab Vit C 1000mg od x 1/52', 'Vit C 100mg tds'],
    ['Vitamin B Co 1 tab tds', 'Vitamin B complex 1 daily'],
    ['Vit B-Co ii tds x 1/12', 'B complex tab'],
    ['Artesunate inj 120mg at 0, 12 and 24 hrs', 'Artesunate 60 mg stat'],
    ['Tab Levofloxacin 500mg q24h x 7/7', 'Levofloxacin 750mg od'],
    ['S/C Heparin 5000 units 12hrly', 'Heparin 5000iu bd'],
    ['Syr. Zinc 20mg od x 10/7', 'Zinc 20 mg daily for ten days'],
    ['Tab Loratadine 10mg od x 5/7', 'Syr Loratadine 5mg/5ml 5mls od'],
    ['Salbutamol inhaler 2 puffs prn', 'Nebulised Salbutamol 5mg stat'],
    ['Supp. Paracetamol 125mg stat', 'Paracetamol 500mg tds'],
    ['Carbamazepine 200mg bd for 2 weeks', 'Carbamazepine 400mg alternate days'],
    ['Cap Doxycycline 100 mg b.i.d x 1/52, with food', 'Doxycycline 100mg od'],
    ['500mg Metronidazole IV 8hrly', 'Tab Metronidazole 400mg tds'],
    ['Misoprostol 200mcg sublingual stat', 'Misoprostol 600 mcg stat'],
    ['Inj Vitamin K 1mg IM stat', 'Vitamin K 10mg IV od'],
    ['Atorvastatin 20mg at bedtime', 'Tab Atorvastatin 40mg nocte'],
    ['Tramadol 50mg, take one capsule every eight hours for pain', 'Tramadol 100mg IM stat'],
    ['Phenytoin 100 mg tds', 'Phenytoin 300mg to be taken at night'],
    ['Furosemide 40mg IV, twelve hourly', 'Tab Furosemide 40mg od'],
    ['Hydrocortisone 100mg IV 6hrly', 'Hydrocortisone cream, apply to affected area bd'],
    ['Ferrous sulphate 200mg t.d.s', 'Ferrous sulphate 200 mg on an empty stomach'],
    ['Magnesium sulphate 4g IV slowly over 20mins', 'Magnesium sulphate 5g IM 4hrly'],
    ['Tab Methyldopa 250mg tds x 2/52', 'Methyldopa 500mg qds'],
    ['Labetalol 200mg bds', 'Labetalol 20mg IV stat'],
    ['Oxytocin 10iu IM stat', 'Oxytocin 20 units in 1L N/S'],
    ['Mixtard 30/70 20iu mane, 10iu nocte', 'Mixtard 30/70 S/C 18 units mane'],
    ['Warfarin 5mg o.d', 'Warfarin 3 mg every evening'],
    ['Coartem 80/480 1 tab bd x 3/7', 'Coartem 20/120 four tabs twice a day'],
    ['Tab Amoxiclav 625mg bd', 'Amoxiclav 1g b.d x 7/7'],
    ['Paracetamol 120mg/5ml syr + 500mg Amoxicillin caps', 'Paracetamol 500 mg'],
    ['Paracetamol 120mg/5ml syr + 500mg Amoxicillin caps', 'Amoxicillin 250 mg'],
    ['Cefuroxime 500 mg with 400 mg Metronidazole', 'Metronidazole 200mg tds'],
    ['Azithromycin 500mg od, 1g Paracetamol tds', 'Paracetamol 500mg'],
    ['Albendazole 400mg stat with plenty of water', 'Albendazole 400 mg'],
    ['Paracetamol 500 mg, 2 tabs tds', 'Paracetamol 1g'],
    ['Syr Paracetamol 5 ml, tds', 'Paracetamol 500 mg, tds'],
    ['Syr Amoxicillin 125mg/5ml tds x 5/7', 'Cap Amoxicillin 250 mg tds x 5/7'],
    ['T. Augmentin 625mg, bd', 'Augmentin 1.2 g, bd'],
    ['S/C Actrapid 10iu tds x 3/7', 'Actrapid 6iu tds x 3/7'],
    ['Aspirin EC 75mg daily x 30/7', 'Aspirin 75 mg daily x 30/7'],
    ['Metformin 500 mg q8h', 'Metformin 850 mg'],
    ['Emzor Paracetamol 500mg tds x 5/7', 'Paracetamol 1g tds x 5/7'],
    ['Swipha Ampiclox caps', 'Ampiclox 500mg qds'],
    ['Paracetamol BP 500 mg', 'Paracetamol 1 g'],
    ['Cough syrup 10mls tds', 'Cough syrup 5mls bd'],
    ['Paracetamol 500 mg + cough syrup', 'Cough syrup'],
    ['Inj T T 0.5ml', 'Inj T T 0.5ml'],
    ['Inj T.T 0.5 ml stat', 'TT 0.5ml'],
    ['Insulin 30/70 mixtard', 'Insulin, 30/70 mixtard'],
    ['Cefuroxime 500 mg 7 days course', 'Cefuroxime 250 mg, 7 days course'],
    ['Vit B Co tablets, 1 daily', 'Vitamin B complex'],
    ['Metformin 500 mg and 2 mg glimepiride', 'Glimepiride 4 mg'],
    ['Metformin 500 mg and 2 mg glimepiride', 'Metformin 1 g'],
    ['Amlodipine 5 mg with 80 mg valsartan', 'Valsartan 160 mg od'],
    ['Hydrochlorothiazide 12.5 mg + 10 mg lisinopril', 'Lisinopril 5mg'],
    ['Paracetamol 120 mg/5 ml syrup + 125 mg/5 ml amoxicillin', 'Amoxicillin 250mg caps'],
    ['Clotrimazole cream, 1 tube, apply thinly', 'Clotrimazole 1% cream bd'],
    ['Ibuprofen 400 mg, 20 tablets', 'Ibuprofen 200 mg tds'],
    ['Omeprazole 20 mg, 30 minutes before breakfast', 'Omeprazole 40 mg od'],
    ['Ceftriaxone 1 g in 10 ml water for injection', 'Ceftriaxone 2g IV od'],
    ['Hepatitis B vaccine, 1 ml IM left deltoid', 'Hepatitis B vaccine 0.5 ml'],
    ['Dextrose water 5% 1L 8hrly', 'Dextrose water 10% 500 ml'],
    ['Lactulose 15 ml, 2 spoons at night', 'Lactulose 10ml bd'],
    ['Salbutamol 100 mcg, 2 puffs inhaled prn', 'Salbutamol nebules 5 mg stat'],
    ['Ferrous sulphate 200 mg, 1 tablet with orange juice', 'Ferrous sulphate 200mg tds'],
    ['Gentamicin eye drops, 1 drop both eyes qds', 'Gentamicin 0.3% eye drop'],
    ['20mg Artemether + 120mg Lumefantrine', 'Artemether Lumefantrine 20/120'],
    ['500mg Amoxicillin + 125mg Clavulanic acid', 'Amoxicillin Clavulanic acid 625mg'],
    ['250mg Ampicillin + 250mg Cloxacillin', 'Ampicillin Cloxacillin 500mg'],
    ['Dextrose 5% and 0.9% saline', 'Dextrose saline'],
    ['Artemether/Lumefantrine 20/120 mg bd x 3/7', 'Artemether Lumefantrine 80/480 bd'],
    ['Artemether-Lumefantrine 20/120', 'Artemether Lumefantrine 80/480 bd'],
    ['Artemether + Lumefantrine tabs', 'Artemether Lumefantrine'],
    ['300mg Tenofovir + 300mg Lamivudine + 50mg Dolutegravir', 'Tenofovir Lamivudine Dolutegravir 1 tab daily'],
    ['Tenofovir/Lamivudine/Dolutegravir', 'Tenofovir Lamivudine Dolutegravir 300/300/50'],
    ['Ferrous sulphate and folic acid', 'Ferrous sulphate folic acid 1 tab od'],
    ['Insulin soluble 10u s/c tds', 'Insulin soluble 12 units tds'],
    ['Actrapid 8u ac', 'Actrapid 10u ac'],
    ['Amoxicillin 1gm bd', 'Amoxicillin 500mgs tds'],
    ['Ceftriaxone 1 gm iv dly', 'Ceftriaxone 2gms IV daily x 1/52'],
    ['Digoxin 250mcgs od', 'Digoxin 125 mcg'],
    ['Gentamicin 2cc im', 'Gentamicin 80mg IM 8hrly'],
    ['Metronidazole infusion 500mg', 'Metronidazole 500mg IV'],
    ['Salbutamol neb 5mg', 'Salbutamol 2.5mg nebules'],
    ['Gutt Ciprofloxacin 1 drop qds', 'Ciprofloxacin eye drops'],
    ['Occ Tetracycline 1%', 'Tetracycline eye ointment'],
    ['Codeine linctus 5ml', 'Codeine 15 mg'],
    ['Calamine lotion', 'Calamine topical lotion apply bd'],
    ['Diazepam rectal 5 mg stat', 'Diazepam 5mg'],
    ['Clotrimazole vaginal 500 mg', 'Clotrimazole pessary 200mg nocte'],
    ['Methotrexate 10 mg wkly x 4 wks', 'Methotrexate 7.5mg weekly'],
    ['Alendronate 70 mg once a wk', 'Alendronate 70mg weekly'],
    ['Medroxyprogesterone 150mg every 3 mths', 'Medroxyprogesterone 150 mg 3 monthly'],
    ['Mouth wash 10 ml bd', 'Mouth wash'],
    ['Chlorhexidine mouth wash 10 ml bd', 'Chlorhexidine 0.2% mouth wash'],
    ['Chlorhexidine mouth wash', 'Chlorhexidine'],
    ['N/S 500 ml 8hrly', 'Normal saline 1L'],
    ['D/W 5% 1L', 'Dextrose water 10% 500ml'],
    ['Oxytocin 20 units in 1L N/S', 'Oxytocin 10iu IM stat'],
    ['Ceftriaxone 1 g diluted in 10 ml water for injection', 'Ceftriaxone 2 g IV od'],
    ['Potassium chloride 20 mmol in 500 ml N/S', 'Potassium chloride 10mmol'],
    ['Quinine 600mg in 500 ml of 5% dextrose water 8hrly', 'Quinine 10mg/kg'],
    ['Metronidazole 500 mg in 100 ml normal saline', 'Metronidazole 400 mg tabs'],
    ['R/L 1L', 'Ringers lactate 500 ml'],
    ['IV Gentamicin 5mg/kg dly', 'Gentamicin 80 mg IM 8hrly'],
    ['Paracetamol 15mg/kg/dose 6hrly', 'Paracetamol syrup 5 ml tds'],
    ['IV Quinine 600mg in 5% D/W tds', 'Tab Quinine 600mg'],
    ['IV Artesunate 120mg in 5% D/W stat', 'Artesunate 60mg'],
    ['IV Ceftriaxone 1g in N/S bd', 'Ceftriaxone 1g'],
    ['IV Ceftriaxone 1g in N/S 100ml bd', 'Ceftriaxone 1g'],
    ['IV Ceftriaxone 1g/100ml N/S bd', 'IV Ceftriaxone 1g'],
    ['IV Oxytocin 20iu in 1 pint N/S', 'Oxytocin 10iu im'],
    ['IV Oxytocin 20 units in 1L N/S postpartum', 'Oxytocin 10iu'],
    ['IV Furosemide 40mg N/S flush', 'Furosemide 40mg'],
    ['Oxytocin in N/S 1L', 'Oxytocin 10iu im'],
    ['20mmol KCl in 500ml N/S', 'KCl 20mmol'],
    ['N/Saline 500mls 8hrly', 'N/S 500mls 8hrly'],
    ['N / S 1L', 'N/S0.9% 500ml'],
    ['R/lactate 1L', 'R/L 1L'],
    ['R/L 1L', 'Ringer’s lactate 1L'],
    ['5% D/N/S 1L', '5% D/S 500ml'],
    ['5% Dextrose N/S 1L', '5% D/S 1L'],
    ['IVF N/S 1L alt D/S 1L 8hrly', 'D/S 500ml'],
    ['IVF D/S 1L alternate with 1L N/S 8hrly', 'N/S 1L 8hrly'],
    ['Resuscitate with 1L N/S fast', 'N/S 1L 8hrly'],
    ['25g Dextrose 50% stat', 'Dextrose 50% 50ml'],
    ['Septrin 960mg D/S bd', 'Septrin 480mg'],
    ['Bactrim D/S 1 bd', 'Bactrim 480mg'],
    ['Chloramphenicol 1% occ R/L eye nocte', 'Chloramphenicol 1% eye ointment'],
    ['Gutt Timolol 0.5% R/E bd', 'Timolol 0.5% L/E bd'],
    ['Normal saline nasal drops', 'N/S nasal drops'],
    ['Mouth wash Chlorhexidine 10ml', 'Chlorhexidine 0.2%'],
    ['Linctus 10ml', 'Linctus 5ml'],
    ['Prednisolone 5mg dly then taper', 'Prednisolone 30 mg od'],
    ['IVF N/S 1L 8hrly at 40 drops/min', 'IVF N/S 1L 8hrly'],
    ['Ringers lactate 1L (40 drops per minute)', 'Ringers lactate 500ml'],
    ['N/S 1L + 40 units oxytocin', 'Oxytocin 10 IU IM stat'],
    ['N/S 1L + 20mmol KCl', 'KCl 20mmol in 1L D/S'],
    ['N/S 1L + 1 amp of KCl', 'N/S 1L 8hrly'],
    ['Insulin 50 units in 50ml N/S', 'N/S 50ml + 50 units insulin'],
    ['Mixtard 20 units + 10 units Actrapid', 'Actrapid 6 units tds'],
    ['N/S 1L fast', 'N/S 1L for dehydration'],
    ['D/S 1L 8hrly', 'Maintenance D/S 8hrly'],
    ['IVF NS 1L 8hrly', 'IVF N/S 1L 8hrly'],
    ['IVF 5% DS 1L', 'DNS 500ml'],
    ['IVF 5% Dextrose 500ml 8hrly', 'D5W 500ml'],
    ['IVF 0.9% NaCl 1L', 'N/S 500ml'],
    ['Sodium chloride 0.9% 1L', 'Sodium chloride 500ml'],
    ['Tab Amlodipine 10mg i od', 'Tab Amlodipine 5mg od'],
    ['Gutt Timolol 0.5% 1 drop bd RE', 'Gutt Timolol 0.5% 1 drop bd LE'],
    ['Rifampicin 150 INH 75', 'INH 300mg od'],
    ['Vit K 1mg IM', 'Vitamin K 1mg stat'],
    ['Benzathine penicillin 2.4 mega units', 'Benzathine penicillin 2.4MU'],
    ['I/V Ceftriaxone 1g 12hrly', 'Ceftriaxone 2g'],
    ['Paediatric Paracetamol syrup 5ml', 'Paracetamol 250mg'],
    ['Tab Ciprofloxacin 500mg bd x 5/7 for typhoid', 'Tab Ciprofloxacin 500mg bd x 1/52'],
    ['Tab Amlodipine 10mg od x 1/12 for hypertension', 'Amlodipine 5mg'],
    ['IV Ceftriaxone 1g bd x 3/7 then orals', 'IV Ceftriaxone 1g bd x 5/7'],
    ['Tab Prednisolone 30mg od x 5/7 then tail off', 'Tab Prednisolone 5mg bd x 5/7'],
    ['Metformin 500 mg hold if BP low', 'Metformin 850 mg'],
    ['Tab PCM 1g tds x 3/7 Tab AL 80/480 bd x 3/7', 'Tab AL 80/480mg bd x 3/7'],
    ['Inj TT 0.5ml ATS 1500iu stat', 'Inj ATS 1500iu stat'],
    ['Cisplatin 75mg/m2 + 5-FU 750mg/m2', 'Inj 5-FU 1g'],
    ['Tab Vit.C 100mg tds', 'Tab VitC 100mg tds'],
    ['Vit.B Complex 1 amp', 'Vit B Co 1 amp'],
    ['Tab Multi-vit 1 od', 'Multivitamin 1 daily'],
    ['Vit B 1 100mg', 'Vit B1 100mg'],
    ['Tab M&B 2 tds', 'Tab M&B 1g bd'],
    ['NS', 'N/S 500ml'],
    ['DNS IV 1L 8hrly', 'DNS 1L 8hrly'],
    ['IVF N/S 1L 8hrly 42 drops', 'IVF N/S 1L 8hrly'],
    ['3% saline 100ml', 'Saline 3% 100ml'],
    ['5% Dextrose in 0.9% Sodium Chloride 500ml', 'D/N/S 1L'],
    ['Tab Nifedipine Retard 20mg bd', 'Nifedipine XL 30mg od'],
    ['Paracetamol 500 mg q8h strictly', 'Paracetamol 1 g tds'],
    // A route or a time with a slash, and an unusual note after it.
    ['Soluble insulin 10 units S/C tds premeals', 'Soluble insulin 8 units'],
    ['Insulin 10 units S/C per sliding scale', 'Insulin 6 units S/C'],
    ['Magnesium sulphate 5g I/M each buttock', 'Magnesium sulphate 4g I/V slowly over 15 mins'],
    ['Ferrous sulphate 200mg b/d till delivery', 'Ferrous sulphate 200mg'],
    ['Omeprazole 20mg b/d b4 meals', 'Omeprazole 20mg'],
    ['Prednisolone 40mg o/d D1-D5', 'Prednisolone 5mg'],
    ['Amoxicillin 500mg 1x3x5', 'Amoxicillin 250mg'],
    ['Vitamin B 6 Tablets 50mg', 'Vitamin B 6 50mg'],
    ['Vitamin B.12 1000mcg', 'Vitamin B 12'],
    ['N/S 500ml drop rate 30/min', 'N/S 1L'],
    ['IV N/S 500ml for wound sepsis', 'N/S 1L'],
    ['For BP: Amlodipine/HCT 5/12.5mg', 'For BP: Amlodipine 5mg'],
    ['Powder for injection Ceftriaxone 1g', 'Ceftriaxone 1g'],
    // A medicine after the times of another, with no sign between them.
    ['Tab Amoxicillin 500mg tds Tab Zinc 20mg od', 'Zinc 20mg'],
    ['Azithromycin 500mg od, 1g Paracetamol tds', 'Paracetamol 500mg'],
    ['Rx: Pen V 500mg qds x 5/7 new', 'Pen V 250mg'],
    // "Pen V", "Pen G" and "X-pen" wherever they stand, though a pen is also a device.
    ['Metronidazole 400mg + Pen V 500mg', 'Pen V 500mg'],
    ['Folic acid 5mg od, Paludrine 100mg od, Pen V 125mg bd', 'Pen V 125mg bd'],
    ['IV Gentamicin 80mg tds + IV X pen 2MU 6hrly', 'IV X-pen 5MU'],
    ['Pen V for SCD prophylaxis', 'Pen V 250mg'],
    // A medicine after a direction, or after the times of another.
    ['Give 1g PO Paracetamol 8hrly', 'Paracetamol 500mg'],
    ['Take 1 od Amlodipine x 1/12', 'Amlodipine 10mg'],
    ['IV Ceftriaxone 1g bd x 48hrs then Cefuroxime bd x 5/7', 'Cefuroxime 500mg'],
    ['IV Artesunate 120mg then Coartem 80/480 bd x 3/7', 'Coartem 80/480'],
    ['Amlodipine 10mg od, add Lisinopril', 'Lisinopril 10mg'],
    ['Amoxicillin 500mg tds Syrup Paracetamol tds x 5/7', 'Syrup Paracetamol 5ml'],
    ['Vitamin A/C/E', 'Vitamin A 200000iu'],
  ])('%s against a current %s is the same medicine, whatever the directions', (display, current) => {
    expect(matchKind({ medicationDisplay: display }, free(current))).toBe('name');
    expect(matchKind({ medicationDisplay: current }, free(display))).toBe('name');
  });

  it.each([
    ['Tab. Ciprotab 500mg bd x 5/7', 'Tab. Flagyl 400mg bd x 5/7'],
    ['Caps Omeprazole 20mg b.d x 2/52', 'Caps Ampiclox 500mg b.d x 2/52'],
    ['Inj Gentamicin 80mg i.m. 8hrly x 5/7', 'Inj Ceftriaxone 1g i.v. 8hrly x 5/7'],
    ['Susp Ibuprofen 100mg/5ml, 5mls t.d.s. x 3/7', 'Susp Cotrimoxazole 240mg/5ml, 5mls t.d.s. x 3/7'],
    ['Tab Folic Acid 5mg od x 1/12', 'Tab Ferrous Sulphate 200mg od x 1/12'],
    ['T. Lisinopril 10mg nocte', 'T. Atenolol 50mg nocte'],
    ['Amlodipine 10 mg once a day', 'Losartan 50 mg once a day'],
    ['Losartan 50 mg, one tablet a day', 'Glimepiride 2 mg, one tablet a day'],
    ['Prednisolone 5mg, two tablets three times a day', 'Salbutamol 4mg, one tablet three times a day'],
    ['Glucophage 500mg twice a day with meals', 'Glibenclamide 5mg twice a day with meals'],
    ['Vitamin A 200000 iu stat', 'Vitamin C 100mg stat'],
    ['Vitamin A daily', 'Amlodipine 10mg, once a day'],
    ['Vit B12 1mg IM weekly', 'Vit K 10mg IM weekly'],
    ['Vitamin B Co 1 tab tds', 'Vitamin C 1 tab tds'],
    ['Artesunate inj 120mg at 0, 12 and 24 hrs', 'Paracetamol inj 600mg at 0, 12 and 24 hrs'],
    ['S/C Heparin 5000 units 12hrly', 'S/C Insulin glargine 10 units nocte'],
    ['Zinc 20 mg daily for ten days', 'Loratadine 5 mg daily for ten days'],
    ['Salbutamol inhaler 2 puffs prn', 'Beclomethasone inhaler 2 puffs bd'],
    ['Supp. Paracetamol 125mg stat', 'Supp. Diclofenac 100mg stat'],
    ['Carbamazepine 400mg alternate days', 'Fluconazole 150mg alternate days'],
    ['Doxycycline 100 mg b.i.d x 1/52, with food', 'Naproxen 500 mg b.i.d x 1/52, with food'],
    ['500mg Metronidazole IV 8hrly', '500mg Meropenem IV 8hrly'],
    ['Atorvastatin 20mg at bedtime', 'Amitriptyline 25mg at bedtime'],
    ['Tramadol 50mg, take one capsule every eight hours for pain', 'Celecoxib 200mg, take one capsule every eight hours for pain'],
    ['Phenytoin 300mg to be taken at night', 'Montelukast 10mg to be taken at night'],
    ['Furosemide 40mg IV, twelve hourly', 'Ranitidine 50mg IV, twelve hourly'],
    ['Clobetasol cream, apply to affected area bd', 'Terbinafine cream, apply to affected area bd'],
    ['Ferrous sulphate 200 mg on an empty stomach', 'Levothyroxine 50 mcg on an empty stomach'],
    ['Magnesium sulphate 4g IV slowly over 20mins', 'Calcium gluconate 1g IV slowly over 20mins'],
    ['Methyldopa 500mg qds', 'Nifedipine 20mg qds'],
    ['Oxytocin 10iu IM stat', 'Pentazocine 30mg IM stat'],
    ['Humulin R 100 iu-Lilly', 'Humulin N 100 iu-Lilly'],
    ['Insulin Lispro 10iu tds before meals', 'Metformin 500mg tds before meals'],
    ['Warfarin 3 mg every evening', 'Simvastatin 20 mg every evening'],
    ['Amoxicillin 500mg-tds x 5/7', 'Metronidazole 400mg-tds x 5/7'],
    ['Domperidone 10mg tds, if vomiting', 'Promethazine 25mg nocte, if vomiting'],
    ['Hyoscine 10mg as needed', 'Loperamide 2mg as needed'],
    ['Sodium chloride 0.9% 1L i.v.', 'Potassium chloride 20mmol i.v.'],
    ['Eye ointment Chloramphenicol 1% bd', 'Eye ointment Tetracycline 1% bd'],
    ['Gentamicin ear drops, two drops tds', 'Ciprofloxacin ear drops, two drops tds'],
    ['Paracetamol 500mg (Juhel)', 'Ibuprofen 400mg (Juhel)'],
    ['Tab Septrin 960mg od x 1/12', 'Tab Isoniazid 300mg od x 1/12'],
    ['Albendazole 400mg stat with plenty of water', 'Doxycycline 100mg bd with plenty of water'],
    ['Ceftriaxone 1 g with 10 ml water for injection', 'Artesunate 60 mg with 5 ml water for injection'],
    ['Paracetamol 120mg/5ml Emzor', 'Amoxicillin 125mg/5ml Emzor'],
    ['Insulin 70/30 mixtard', 'Insulin glargine'],
    ['Amoxicillin 500 mg, 1 cap tds', 'Ibuprofen 400 mg, 1 tab tds'],
    ['Syr Paracetamol 5mls tds x 3/7', 'Syr Amoxicillin 5mls bd x 5/7'],
    ['IV Ceftriaxone 1g 12hrly x 5 days', 'IV Metronidazole 500mg 8hrly x 5/7'],
    ['Amoxicillin 500mg three times a day x 5 days', 'Paracetamol 1g twice a day x 3 days'],
    ['A/L 80/480 bd x 3/7', 'Paracetamol 1 g, three times a day'],
    ['S/C Enoxaparin 40mg daily', 'IV N/S 1L 8 hourly'],
    ['Metronidazole 400mg, every eight hours', 'Paracetamol 1 g, eight hourly'],
    ['Humulin R 10 units-abdomen', 'Humulin N 10 units-abdomen'],
    ['Vitamin C 100 mg-Juhel', 'Vitamin B6 50 mg-Juhel'],
    ['500 mg Paracetamol-Juhel', '500 mg Amoxicillin-Juhel'],
    ['Paracetamol (500 mg)-caplets', 'Metformin (500 mg)-caplets'],
    ['Hepatitis B vaccine, 0.5 ml at birth', 'BCG vaccine, 0.05 ml at birth'],
    ['Clotrimazole cream, 1 tube', 'Hydrocortisone cream, 1 tube'],
    ['Paracetamol syrup, 1 bottle', 'Amoxicillin suspension, 1 bottle'],
    ['Pentavalent vaccine, 0.5 ml IM left thigh', 'PCV, 0.5 ml IM right thigh'],
    ['Measles vaccine, 0.5 ml subcutaneous left arm', 'Yellow fever vaccine, 0.5 ml subcutaneous right arm'],
    ['Insulin glargine, 10 units subcutaneously at night', 'Insulin aspart, 6 units subcutaneously before meals'],
    ['Humulin R, 10 units abdomen', 'Humulin N, 20 units abdomen'],
    ['Insulin, 10 units soluble tds', 'Insulin, 20 units glargine nocte'],
    ['Salbutamol 100 mcg, 2 puffs inhaled prn', 'Beclometasone 100 mcg, 2 puffs inhaled bd'],
    ['Amlodipine 10 mg, 30 days supply', 'Metformin 500 mg, 30 days supply'],
    ['Emzor Paracetamol 500mg', 'Emzor Ibuprofen 400mg'],
    ['Paracetamol BP 500 mg', 'Metformin BP 500 mg'],
    ['Ferrous sulphate 200 mg, 1 tablet with water', 'Folic acid 5 mg, 1 tablet with water'],
    ['Omeprazole 20 mg, 30 minutes before breakfast', 'Levothyroxine 50 mcg, 30 minutes before breakfast'],
    ['Ciprofloxacin eye drops, 1 drop both eyes qds', 'Prednisolone eye drops, 1 drop both eyes qds'],
    ['Artesunate 60 mg with 1 ml sodium bicarbonate', 'Quinine 600 mg with 500 ml dextrose'],
    ['Codeine linctus for cough', 'Loratadine 10 mg for cough'],
    ['Amoxicillin 250 mg, 5 ml spoon tds', 'Metronidazole 200 mg, 5 ml spoon tds'],
    ['Vitamin D3 1000 iu, 1 capsule weekly', 'Vitamin E 400 iu, 1 capsule weekly'],
    ['Vitamin B Co 1 tab', 'Vitamin B12 1mg'],
    ['Rifampicin 150 mg, 2 tablets early morning', 'Isoniazid 300 mg, 1 tablet early morning'],
    ['Tramadol 50 mg, 10 capsules dispensed', 'Diclofenac 50 mg, 10 tablets dispensed'],
    ['Lignocaine 2%, 5 ml infiltrated', 'Adrenaline 1 mg, 1 ml infiltrated'],
    ['OPV, 2 drops orally', 'Rotavirus vaccine, 1.5 ml orally'],
    ['Actrapid, 8 units s/c before breakfast', 'Lantus, 14 units s/c at bedtime'],
    ['Co-codamol 30/500, 2 tabs qds', 'Co-amoxiclav 625 mg, 1 tab tds'],
    ['Insulin soluble 10u s/c tds', 'Insulin glargine 14u s/c nocte'],
    ['Actrapid 8u ac', 'Lantus 14u nocte'],
    ['Amoxicillin 1gm bd', 'Ceftriaxone 1gm bd'],
    ['Ampicillin infusion 1gm', 'Metronidazole infusion 500mg'],
    ['Salbutamol neb', 'Ipratropium neb'],
    ['Gutt Ciprofloxacin 1 drop qds', 'Gutt Timolol 1 drop bd'],
    ['Occ Tetracycline', 'Occ Chloramphenicol'],
    ['Codeine linctus', 'Simple linctus'],
    ['Calamine lotion', 'Betamethasone lotion'],
    ['Diazepam rectal', 'Mesalazine rectal'],
    ['Clotrimazole vaginal', 'Metronidazole vaginal'],
    ['Methotrexate 10 mg wkly x 4 wks', 'Folic acid 5 mg wkly x 4 wks'],
    ['Medroxyprogesterone 150mg every 3 mths', 'Benzathine penicillin 2.4mu every 3 mths'],
    ['Artemether + Lumefantrine', 'Artesunate + Amodiaquine'],
    ['20mg Artemether + 120mg Lumefantrine', 'Artesunate Amodiaquine 100/270'],
    ['Amoxicillin 500mg + 125mg Clavulanic acid', 'Ampicillin Cloxacillin 500mg'],
    ['Dextrose 5% and 0.9% saline', 'Normal saline 0.9% 1L'],
    ['Paracetamol, 2 tabs tds dly', 'Vitamin C, 2 tabs tds dly'],
    ['Lisinopril 10mg/Hydrochlorothiazide 12.5mg', 'Losartan 50mg/Amlodipine 5mg'],
    ['Ketoconazole 200 cc', 'Fluconazole 200 cc'],
    ['Ceftriaxone 1 g in 100 ml N/S', 'Metronidazole 500 mg in 100 ml N/S'],
    ['Salbutamol 5 mg nebulised with 3 ml N/S', 'Budesonide 0.5 mg nebulised with 2 ml N/S'],
    ['D/S 1L', 'D/W 1L'],
    ['N/S 500 ml', 'D/S 500 ml'],
    ['Mouth wash', 'Eye wash'],
    ['Ceftriaxone 1 g in 100 ml normal saline', 'Metronidazole 500 mg in 100 ml normal saline'],
    ['Quinine 600mg in 500 ml of 5% dextrose water', 'Artesunate 120 mg in 5 ml of 5% dextrose water'],
    ['Potassium chloride 20 mmol in 500 ml N/S', 'Magnesium sulphate 4 mmol in 500 ml N/S'],
    ['Potassium chloride 20 mmol', 'Calcium gluconate 20 mmol'],
    ['IV Gentamicin 5mg/kg dly', 'IV Ceftriaxone 50mg/kg bd'],
    ['Syr Paracetamol 15mg/kg tds', 'Syr Ibuprofen 10mg/kg bd'],
    ['IV Gentamicin 5mg/kg/day', 'IV Ceftriaxone 100mg/kg/day'],
    ['Cyclophosphamide 600mg/m2 stat', 'Doxorubicin 60mg/m² dly'],
    ['IV Oxytocin 40iu in R/L 500ml', 'IVF R/L 500ml'],
    ['IV Quinine 600mg in 5% D/W 500mls 8hrly', 'IVF 5% D/W 1L 8hrly'],
    ['IV Quinine 600mg in 5% dextrose 500ml tds', 'IVF 5% Dextrose 500ml 8hrly'],
    ['IV Ceftriaxone 1g in N/S 100ml', 'IV Metronidazole 500mg in N/S 100ml'],
    ['IV Paracetamol 1g with N/S 100ml tds', 'IVF N/S 1L 8hrly'],
    ['Oxytocin in N/S 1L', 'Quinine in N/S 500ml'],
    ['Bactrim D/S 1 bd', 'IVF D/S 500ml'],
    ['IVF N/S 1L', 'IVF R/L 1L'],
    ['IVF Normal saline 500ml', 'Normal saline nasal drops'],
    ['IVF N/S 500mls 8hrly', 'Neb N/S 3ml qds'],
    ['Gutt Timolol 0.5% R/E bd', 'Gutt Atropine 1% L/E dly'],
    ['Gutt Timolol R/L eyes bd', 'Gutt Atropine R/L eyes nocte'],
    ['Eye wash bd', 'Vaginal wash bd'],
    ['Simple linctus 5ml tds', 'Simple ointment'],
    ['Prednisolone 5mg dly x 1/52 then taper', 'Methotrexate 10mg wkly x 1/52 then taper'],
    ['IVF N/S 1L 8hrly at 40 drops/min', 'N/S nasal drops 2 drops tds'],
    ['Tab Amlodipine 10mg i od x 1/12', 'Tab Metformin 500mg i bd x 1/12'],
    ['Gutt Timolol 0.5% bd RE x 1/12', 'Gutt Latanoprost 0.005% nocte RE x 1/12'],
    ['Tab Metoclopramide 10mg tds via NGT x 3/7', 'Tab Omeprazole 20mg bd via NGT x 5/7'],
    ['Amlodipine 10mg od Qty 30', 'Metformin 500mg bd Qty 60'],
    ['Tab Amlodipine 10mg od for HTN x 1/12', 'Tab Methyldopa 250mg tds for HTN x 1/12'],
    ['Tab Amlodipine 10mg od, review in 2 weeks', 'Tab Metformin 500mg bd, review in 1 month'],
    ['Tab Amlodipine 10mg od abc x 30', 'Tab Metformin 500mg bd abd x 30'],
    ['IV Oxytocin 40IU in 1L NS over 8hrs', 'IV Tranexamic acid 1g in 100ml NS over 10mins'],
    ['IV Ceftriaxone 1g in 100ml 0.9% NaCl over 30mins', 'IV Vancomycin 1g in 250ml 0.9% NaCl over 2hrs'],
    ['Neb Salbutamol 2.5mg + 2ml N/S 6hrly', 'Neb Ipratropium 0.5mg + 2ml N/S 8hrly'],
    ['Neb 3% saline 4ml', 'IVF N/S 1L'],
    ['I/V Ceftriaxone 1g 12hrly', 'I/M Diclofenac 75mg stat'],
    ['Tab Amlodipine 10mg o/d', 'Tab Lisinopril 10mg o/d'],
    ['Diclofenac gel to R/L knee bd', 'IVF R/L 1L 8hrly'],
    ['Syr Septrin D/S 5ml bd', 'IVF D/S 500ml 8hrly'],
    ['Vitamin B 6 50mg', 'Vitamin B 12 1mg'],
    ['M&B Paracetamol 500mg', 'M&B Flagyl 400mg'],
    ['IV Ceftriaxone 1g in 10ml sterile water stat', 'IV Omeprazole 40mg in 10ml sterile water od'],
    ['IV Omeprazole 40mg in 100ml isotonic saline', 'IV Ciprofloxacin 200mg in 100ml isotonic saline'],
    ['Tab Zinc 20mg dissolved in 5ml clean water od', 'Tab Artemether/Lumefantrine 1 tab dissolved in 5ml clean water bd'],
    ['Syr Amoxicillin DS 100mls', 'Syr Ibuprofen DS 100mls'],
    ['Syr Augmentin DS 100ml', 'IV D/S 500ml 8hrly'],
    ['Tab Amlodipine 10mg od for hypertension x 1/12', 'Tab Lisinopril 5mg bd for hypertension x 1/12'],
    ['Tab Amlodipine 10mg od, for hypertension', 'Tab Lisinopril 5mg od, for hypertension'],
    ['Saline 3% 100ml', 'N/S 1L'],
    // The same note, form or device after different times.
    ['Tab Amlodipine 10mg od R/V 2/52', 'Tab Metformin 500mg bd R/V 1/12'],
    ['Tab Folic acid 5mg daily till 12 weeks', 'Tab Aspirin 75mg nocte till 36 weeks'],
    ['Tab Amlodipine 10mg od x 1/12 HTN', 'Tab Lisinopril 5mg nocte x 1/12 HTN'],
    ['Insulin glargine 100IU/ml pen 10 units nocte', 'Insulin aspart 100IU/ml pen 6 units tds'],
    ['Salbutamol 100mcg metered dose inhaler 2 puffs prn', 'Beclomethasone 50mcg metered dose inhaler 2 puffs bd'],
    ['Amoxicillin 125mg/5ml powder for suspension 100ml', 'Azithromycin 200mg/5ml powder for suspension 15ml'],
    ['IV Ceftriaxone 1g od x 3/7 then orals', 'IV Metronidazole 500mg tds x 3/7 then orals'],
    ['Inhale 2 puffs salbutamol prn', 'Inhale 2 puffs beclomethasone bd'],
    ['Powder for injection Ceftriaxone 1g', 'Powder for injection Artesunate 60mg'],
    ['Vaccine for HPV', 'Vaccine for rabies'],
    ['Tab PCM 1g tdsx3/7', 'Tab Vit C 100mg tdsx3/7'],
    ['Tab Paracetamol 1g t/d/s', 'Tab Vitamin C 100mg t/d/s'],
    // Only the direction before a route with a slash is the same.
    ['Give 1g I/V Ceftriaxone stat', 'Give 500mg I/V Metronidazole 8hrly'],
    ['Stat 10mg I/M Haloperidol', 'Stat 25mg I/M Promethazine'],
    ['Take 1 tab p/o bd Amlodipine 5mg', 'Take 1 tab p/o od Losartan 50mg'],
    // A device for a medicine is not that medicine.
    ['Spacer for salbutamol inhaler', 'Salbutamol inhaler 2 puffs prn'],
    ['Syringe 5ml for Ceftriaxone', 'Ceftriaxone 1g'],
    ['Pen V 250mg', 'X-pen 5MU'],
  ])('%s against a current %s is another medicine: only directions, a form or a maker are shared', (display, current) => {
    expect(matchKind({ medicationDisplay: display }, free(current))).toBeUndefined();
    expect(matchKind({ medicationDisplay: current }, free(display))).toBeUndefined();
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

import {
  allergyTerms, isNoKnownAllergy, isOnlyAName, saysNoAllergy, matchAllergies, near, normalizeMedicineText, OLD_TEXTS_THAT_SAY_NONE, type AllergyForCheck,
} from './allergy-match';
import { MAKERS } from './medicine-names';

const recorded = (substance: string, id = '123e4567-e89b-42d3-a456-426614174010'): AllergyForCheck =>
  ({ source: 'recorded', id, substance, reaction: 'Rash', severity: 'moderate' });
const reported = (text: string): AllergyForCheck => ({ source: 'patient_reported', substance: text });

describe('allergy matching (0117)', () => {
  it('matches the same medicine by generic name, whatever the strength or case', () => {
    const [match] = matchAllergies({ display: 'AMOXICILLIN 500 mg capsule' }, [recorded('Amoxicillin')]);
    expect(match).toMatchObject({ matchKind: 'same_medicine', source: 'recorded', substance: 'Amoxicillin',
      allergyId: '123e4567-e89b-42d3-a456-426614174010', reaction: 'Rash', severity: 'moderate' });
  });

  it('matches a brand name to its generic class', () => {
    expect(matchAllergies({ display: 'Augmentin 625 mg' }, [recorded('Penicillin')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'penicillins' });
  });

  it('matches a penicillin to a penicillin allergy by class', () => {
    expect(matchAllergies({ display: 'Flucloxacillin 250 mg' }, [recorded('Amoxicillin')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'penicillins' });
  });

  it('notes penicillin and cephalosporin cross-reactivity both ways', () => {
    const [toCeph] = matchAllergies({ display: 'Ceftriaxone 1 g injection' }, [recorded('Penicillin')]);
    expect(toCeph).toMatchObject({ matchKind: 'cross_reactivity', className: 'cephalosporins' });
    expect(toCeph?.message).toContain('Some people allergic to penicillins also react to cephalosporins');
    const [toPen] = matchAllergies({ display: 'Ampicillin' }, [recorded('Cefuroxime')]);
    expect(toPen).toMatchObject({ matchKind: 'cross_reactivity', className: 'penicillins' });
  });

  it('matches sulfonamides by class word and by member', () => {
    expect(matchAllergies({ display: 'Co-trimoxazole 960 mg' }, [recorded('Sulfa drugs')])[0])
      .toMatchObject({ matchKind: 'same_class' });
    expect(matchAllergies({ display: 'Fansidar (sulfadoxine/pyrimethamine)' }, [recorded('Septrin')])[0])
      .toMatchObject({ matchKind: 'same_class' });
  });

  it('matches NSAIDs', () => {
    expect(matchAllergies({ display: 'Diclofenac sodium 50 mg' }, [recorded('NSAIDs')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'NSAIDs, the anti-inflammatory painkillers' });
    expect(matchAllergies({ display: 'Ibuprofen 400 mg' }, [recorded('Aspirin')])[0])
      .toMatchObject({ matchKind: 'same_class' });
  });

  it('uses the medicine code too', () => {
    expect(matchAllergies({ display: 'Antibiotic capsule', code: 'amoxicillin' }, [recorded('Penicillin')]))
      .toHaveLength(1);
  });

  it('splits the patient\'s own text into terms and labels each match as patient reported', () => {
    const matches = matchAllergies({ display: 'Amoxicillin 500 mg' }, [reported('Peanuts, penicillin; dust')]);
    expect(matches).toEqual([expect.objectContaining({ source: 'patient_reported', substance: 'penicillin',
      matchKind: 'same_class' })]);
    expect(matches[0]?.message).toContain('Patient-reported allergy: “penicillin”.');
    expect(matches[0]).not.toHaveProperty('allergyId');
  });

  it('does not warn for unrelated medicines, unrelated allergies or "none"', () => {
    expect(matchAllergies({ display: 'Paracetamol 500 mg' }, [recorded('Penicillin'), recorded('Sulfa'),
      reported('Peanuts and eggs')])).toEqual([]);
    expect(matchAllergies({ display: 'Amoxicillin' }, [reported('None'), reported('NKDA'), reported('nil')])).toEqual([]);
    expect(matchAllergies({ display: 'Metformin 500 mg tablets' }, [recorded('Drug allergy to tablets')])).toEqual([]);
  });

  it('matches an allergy to a medicine outside the class map by its name', () => {
    expect(matchAllergies({ display: 'Metronidazole 400 mg' }, [recorded('metronidazole')])[0])
      .toMatchObject({ matchKind: 'same_medicine' });
  });

  it('reads hyphenated combination names as their parts', () => {
    expect(matchAllergies({ display: 'Amoxicillin-clavulanate 625 mg' }, [recorded('Amoxicillin')])[0])
      .toMatchObject({ matchKind: 'same_medicine' });
    expect(matchAllergies({ display: 'Amoxicillin-clavulanate 625 mg' }, [recorded('Penicillin')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'penicillins' });
    expect(matchAllergies({ display: 'Sulfamethoxazole-trimethoprim 960mg' }, [recorded('Sulfa drugs')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'sulfonamides (“sulfa” medicines)' });
    expect(matchAllergies({ display: 'Co-amoxiclav 625 mg' }, [recorded('Penicillin')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'penicillins' });
    expect(matchAllergies({ display: 'Co-trimoxazole 480 mg' }, [recorded('co-trimoxazole')])[0])
      .toMatchObject({ matchKind: 'same_medicine' });
  });

  it('reads "X-induced" and "X-sensitive" allergy notes as naming X', () => {
    expect(matchAllergies({ display: 'Amoxicillin 500mg' }, [recorded('Amoxicillin-induced rash')])[0])
      .toMatchObject({ matchKind: 'same_medicine' });
    expect(matchAllergies({ display: 'Ibuprofen 400mg' }, [recorded('Aspirin-sensitive asthma')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'NSAIDs, the anti-inflammatory painkillers' });
    expect(matchAllergies({ display: 'Diclofenac 50 mg' }, [recorded('Non-steroidal anti-inflammatory drugs')])[0])
      .toMatchObject({ matchKind: 'same_class' });
    expect(matchAllergies({ display: 'Paracetamol 500 mg' }, [recorded('Aspirin-induced rash')])).toEqual([]);
  });

  it('recognises Penicillin V and Penicillin G as penicillins', () => {
    expect(matchAllergies({ display: 'Penicillin V 250mg' }, [recorded('Penicillins')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'penicillins' });
    expect(matchAllergies({ display: 'Penicillin V' }, [recorded('Amoxicillin')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'penicillins' });
    expect(matchAllergies({ display: 'Penicillin V 250mg' }, [recorded('Cefalexin')])[0])
      .toMatchObject({ matchKind: 'cross_reactivity', className: 'penicillins' });
    expect(matchAllergies({ display: 'Penicillin G 1.2 MU injection' }, [recorded('Penicillins')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'penicillins' });
    expect(matchAllergies({ display: 'Phenoxymethylpenicillin 250mg' }, [recorded('Cefalexin')])[0])
      .toMatchObject({ matchKind: 'cross_reactivity' });
  });

  it('allergyTerms drops blank and none-like terms', () => {
    expect(allergyTerms('Penicillin / Sulfa\nnone; ')).toEqual(['Penicillin', 'Sulfa']);
    // A term is stored with a prescriber's reason, so it stays whole at "&". Both names in it are read all the same.
    expect(allergyTerms('Septrin & Emzor, latex')).toEqual(['Septrin & Emzor', 'latex']);
    expect(matchAllergies({ display: 'Emzor Vitamin C' }, [{ source: 'patient_reported', substance: 'Septrin & Emzor, latex' }]))
      .toMatchObject([{ substance: 'Septrin & Emzor', matchKind: 'same_medicine' }]);
  });

  it('does not read hyphen prefixes (anti-, non-, beta-, type) as the medicine\'s name', () => {
    expect(matchAllergies({ display: 'Anti-snake venom' }, [reported('anti-inflammatory drugs')])).toEqual([]);
    expect(matchAllergies({ display: 'Anti-D immunoglobulin 1500 IU' }, [recorded('Anti-TB drugs')])).toEqual([]);
    expect(matchAllergies({ display: 'Anti-tetanus serum' }, [recorded('Anti-malarials')])).toEqual([]);
    expect(matchAllergies({ display: 'Beta-carotene' }, [recorded('Beta-lactam antibiotics')])).toEqual([]);
    expect(matchAllergies({ display: 'Ibuprofen 400 mg' }, [recorded('Non-steroidal anti-inflammatory')])[0])
      .toMatchObject({ matchKind: 'same_class' });
    expect(matchAllergies({ display: 'Ibuprofen 400 mg' }, [reported('anti inflammatory drugs')])[0])
      .toMatchObject({ matchKind: 'same_class' });
  });

  it('recognises other penicillin names, "PCN" and "beta-lactams"', () => {
    for (const display of ['Amoxiclav 625 mg', 'Orbenin 500 mg', 'Floxapen 500 mg', 'Penbritin 500 mg', 'Clamoxyl 500 mg',
      'Unasyn 1.5 g', 'Pip-Tazo 4.5 g IV']) {
      expect(matchAllergies({ display }, [recorded('Penicillin')])[0]).toMatchObject({ matchKind: 'same_class' });
    }
    expect(matchAllergies({ display: 'Amoxicillin 500 mg' }, [recorded('PCN')])[0]).toMatchObject({ matchKind: 'same_class' });
    expect(matchAllergies({ display: 'Amoxicillin 500 mg' }, [recorded('beta-lactams')])[0])
      .toMatchObject({ matchKind: 'same_class' });
    expect(matchAllergies({ display: 'Insulin pen' }, [recorded('Penicillin')])).toEqual([]);
    expect(matchAllergies({ display: 'Amoxicillin 500 mg' }, [recorded('EpiPen')])).toEqual([]);
    expect(matchAllergies({ display: 'Amoxicillin 500 mg' }, [reported('Bee stings (carries Epi pen)')])).toEqual([]);
    expect(matchAllergies({ display: 'Amoxapine 50 mg' }, [recorded('Penicillin')])).toEqual([]);
  });

  it.each([
    ['X-pen 2 MU', 'Penicillin'], ['Xpen 5MU', 'penicillin'], ['Crystapen 1 MU', 'Penicillin'], ['Pen G 5 MU', 'Amoxicillin'],
    ['PenG 5 MU', 'Penicillin'], ['Pen V 250 mg', 'Penicillin'], ['PenV 250 mg', 'Penicillin'], ['Pen VK 250 mg', 'Penicillin'],
    ['Procaine Pen 4 MU', 'Penicillin'], ['Amox 500 mg', 'Penicillin'], ['Ampi 500 mg', 'Penicillin'],
    ['Cipro 500 mg', 'Ciprofloxacin'], ['Cipro 500 mg', 'Levofloxacin'], ['Diclo 50 mg', 'Diclofenac'], ['Diclo 50 mg', 'Ibuprofen'],
    ['PCM 1 g', 'Paracetamol'], ['Metro 400 mg', 'Metronidazole'], ['Metro 400 mg', 'Flagyl'], ['ABC/3TC 600/300 mg', 'Abacavir'],
    ['NVP 200 mg', 'Nevirapine'], ['TDF/3TC/EFV', 'Efavirenz'], ['SXT 960 mg', 'Septrin'], ['SXT 960 mg', 'sulfa drugs'],
    ['Genta 80 mg', 'Gentamicin'], ['Doxy 100 mg', 'Doxycycline'], ['Erythro 500 mg', 'Erythromycin'],
    ['Azithro 500 mg', 'Azithromycin'], ['Azithro 500 mg', 'Erythromycin'],
  ])('reads the short name in %s against an allergy to %s, whoever wrote it and either way round', (short, name) => {
    for (const allergy of [recorded, reported]) {
      expect(matchAllergies({ display: short }, [allergy(name)])).toHaveLength(1);
      expect(matchAllergies({ display: name }, [allergy(short.replace(/ [\d/]+ ?(?:mg|MU|g)$/, ''))]).length).toBeGreaterThan(0);
    }
  });

  it('never takes a device, an inhaler or another medicine for a short name', () => {
    for (const display of ['Epi pen', 'Epi-pen 0.3 mg', 'EpiPen', 'Flex pen', 'Mixtard 30 FlexPen', 'Insulin pen', 'Mixtard 30 pen',
      'Pen needles 4 mm', 'Penfill cartridge', 'Lidocaine 2%', 'Cyproheptadine 4 mg']) {
      expect(matchAllergies({ display }, [recorded('Penicillin'), recorded('X-pen'), reported('Pen V, PenG, procaine pen')])).toEqual([]);
    }
    for (const display of ['Metoprolol 50 mg', 'Meto 50 mg', 'Metoclopramide 10 mg', 'Metformin 500 mg']) {
      expect(matchAllergies({ display }, [recorded('Metro'), recorded('Metronidazole')])).toEqual([]);
    }
    expect(matchAllergies({ display: 'Salbutamol INH' }, [recorded('Isoniazid')])).toEqual([]);
    expect(matchAllergies({ display: 'Amoxicillin 500 mg' }, [reported('Bee stings (carries Epi pen)')])).toEqual([]);
  });

  it('covers the carbapenems and ceftazidime with aztreonam', () => {
    for (const display of ['Meropenem 1 g', 'Imipenem-cilastatin 500 mg', 'Ertapenem 1 g']) {
      expect(matchAllergies({ display }, [{ ...recorded('Penicillin'), severity: 'severe', reaction: 'Anaphylaxis' }])[0])
        .toMatchObject({ matchKind: 'cross_reactivity', className: 'carbapenems' });
    }
    expect(matchAllergies({ display: 'Meropenem 1 g' }, [recorded('Ceftriaxone')])[0])
      .toMatchObject({ matchKind: 'cross_reactivity', className: 'carbapenems' });
    expect(matchAllergies({ display: 'Ertapenem 1 g' }, [recorded('Meropenem')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'carbapenems' });
    const [aztreonam] = matchAllergies({ display: 'Aztreonam 1 g' }, [recorded('Ceftazidime')]);
    expect(aztreonam).toMatchObject({ matchKind: 'cross_reactivity' });
    expect(aztreonam?.message).toContain('Some people allergic to ceftazidime also react to aztreonam');
    expect(matchAllergies({ display: 'Ceftazidime 1 g' }, [recorded('Aztreonam')])[0])
      .toMatchObject({ matchKind: 'cross_reactivity' });
    expect(matchAllergies({ display: 'Aztreonam 1 g' }, [recorded('Penicillin')])).toEqual([]);
  });

  it('warns of the other salicylates after a reaction to aspirin, and of aspirin after one to them, as a risk', () => {
    for (const display of ['Methyl salicylate ointment', 'Choline salicylate gel', 'Bismuth subsalicylate 262 mg']) {
      for (const allergy of ['Aspirin', 'Acetylsalicylic acid 75 mg']) {
        const [match] = matchAllergies({ display }, [recorded(allergy)]);
        expect(match).toMatchObject({ matchKind: 'cross_reactivity', className: 'salicylates' });
        expect(match?.message).toContain('This medicine is, or contains, a salicylate. '
          + 'Some people allergic to aspirin also react to salicylates: a risk, not a certainty.');
      }
    }
    for (const allergy of ['Salicylates', 'Methyl salicylate rub']) {
      const [match] = matchAllergies({ display: 'Aspirin 75 mg' }, [recorded(allergy)]);
      expect(match).toMatchObject({ matchKind: 'cross_reactivity', className: 'aspirin' });
      expect(match?.message).toContain('Some people allergic to salicylates also react to aspirin');
    }
    // Only aspirin: another anti-inflammatory, and salicylic acid on the skin, are not taken for one of them.
    expect(matchAllergies({ display: 'Methyl salicylate ointment' }, [recorded('Ibuprofen')])).toEqual([]);
    expect(matchAllergies({ display: 'Salicylic acid 2% ointment' }, [recorded('Aspirin')])).toEqual([]);
  });

  it('warns of mesalazine and sulfasalazine after a reaction to aspirin or a salicylate, as a risk, but not the other way round', () => {
    for (const display of ['Mesalazine 400 mg', 'Mesalamine 400 mg', 'Asacol 400 mg', 'Sulfasalazine 500 mg', 'Salazopyrin 500 mg']) {
      for (const allergy of ['Aspirin', 'Vasoprin', 'Salicylates', 'Methyl salicylate rub']) {
        const [match] = matchAllergies({ display }, [recorded(allergy)]);
        expect([display, allergy, match?.matchKind, match?.className]).toEqual([display, allergy, 'cross_reactivity', 'mesalazine and sulfasalazine']);
        expect(match?.message).toContain('Some people allergic to aspirin and other salicylates also react to mesalazine and sulfasalazine: a risk, not a certainty.');
      }
      expect(matchAllergies({ display }, [recorded('Ibuprofen')])).toEqual([]);
      expect(matchAllergies({ display: 'Aspirin 75 mg' }, [recorded(display)])).toEqual([]);
    }
    expect(matchAllergies({ display: 'Salazopyrin 500 mg' }, [recorded('Septrin')])[0]).toMatchObject({ matchKind: 'same_class' });
  });

  it('warns of oxcarbazepine after a reaction to carbamazepine, and of carbamazepine after one to it, as a risk', () => {
    for (const [display, allergy, name] of [['Oxcarbazepine 300 mg', 'Tegretol', 'oxcarbazepine'], ['Trileptal 300 mg', 'Carbamazepine', 'oxcarbazepine'],
      ['Tegretol 200 mg', 'Oxcarbazepine', 'carbamazepine'], ['Carbamazepine 200 mg', 'Trileptal', 'carbamazepine']] as const) {
      const [match] = matchAllergies({ display }, [recorded(allergy)]);
      expect([display, allergy, match?.matchKind, match?.className]).toEqual([display, allergy, 'cross_reactivity', name]);
      expect(match?.message).toContain(`also react to ${name}: a risk, not a certainty.`);
    }
    expect(matchAllergies({ display: 'Phenytoin 100 mg' }, [recorded('Oxcarbazepine')])).toEqual([]);
  });

  it('recognises sulfonamide and NSAID names', () => {
    expect(matchAllergies({ display: 'SP 3 tablets (IPTp)' }, [recorded('Sulpha')])[0]).toMatchObject({ matchKind: 'same_class' });
    for (const display of ['TMP-SMX 960 mg', 'Cotrim 960 mg', 'Sulfacetamide eye drops', 'Sulfadimidine 500 mg']) {
      expect(matchAllergies({ display }, [recorded('Sulfa')])[0]).toMatchObject({ matchKind: 'same_class' });
    }
    expect(matchAllergies({ display: 'Septrin 960 mg' }, [reported('Sulphur drugs')])[0]).toMatchObject({ matchKind: 'same_class' });
    for (const display of ['Ponstan 500 mg', 'Feldene 20 mg', 'Indocid 25 mg', 'Toradol 30 mg']) {
      expect(matchAllergies({ display }, [recorded('NSAIDs')])[0]).toMatchObject({ matchKind: 'same_class' });
    }
    expect(matchAllergies({ display: 'Celebrex 200 mg' }, [recorded('Aspirin')])[0]).toMatchObject({ matchKind: 'same_class' });
    expect(matchAllergies({ display: 'Ponstan 500 mg' }, [recorded('Diclofenac')])[0]).toMatchObject({ matchKind: 'same_class' });
    expect(matchAllergies({ display: 'Ibuprofen 400 mg' }, [recorded('ASA')])[0]).toMatchObject({ matchKind: 'same_class' });
    for (const display of ['Ferrous sulphate 200 mg', 'Magnesium sulphate 4 g', 'Furosemide 40 mg', 'Hydrochlorothiazide 25 mg',
      'Glibenclamide 5 mg', 'Acetazolamide 250 mg', 'Celecoxib 200 mg', 'Selenium sulfide shampoo']) {
      expect(matchAllergies({ display }, [recorded('Sulfa')])).toEqual([]);
    }
    expect(matchAllergies({ display: 'Paracetamol 1 g' }, [recorded('NSAIDs')])).toEqual([]);
  });

  it('reads a brand name as its generic, both ways', () => {
    const same = (display: string, allergy: string) =>
      expect(matchAllergies({ display }, [recorded(allergy)])[0]).toMatchObject({ matchKind: 'same_medicine' });
    same('Flagyl 400 mg', 'Metronidazole');
    same('Metronidazole 400 mg', 'Flagyl');
    same('Coartem 80/480', 'Artemether-lumefantrine');
    same('Amodiaquine 200 mg', 'Camoquin');
    same('Trimethoprim 200 mg', 'Septrin');
    same('Amoxil 500 mg', 'Amoxicillin');
    same('Co-trimoxazole 960 mg', 'Septrin');
    same('Ampiclox 500 mg', 'Ampicillin');
    same('Ibuprofen 400 mg', 'Brufen');
    same('Ceftriaxone 1 g', 'Rocephin');
    // The ampoule in some of its packs.
    same('Rocephin 1 g for I.M. injection', 'Lidocaine');
    same('Lignocaine 2%', 'Rocephin');
    same('Amoxicillin 500 mg', 'Augmentin');
    expect(matchAllergies({ display: 'Augmentin 625 mg' }, [recorded('Penicillin')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'penicillins' });
  });

  it('allows one-letter misspellings and plurals of long names', () => {
    expect(matchAllergies({ display: 'Amoxicillin 500 mg' }, [recorded('Penicilin')])[0]).toMatchObject({ matchKind: 'same_class' });
    expect(matchAllergies({ display: 'Cefuroxime 500 mg' }, [recorded('Penicilin')])[0])
      .toMatchObject({ matchKind: 'cross_reactivity' });
    expect(matchAllergies({ display: 'Amoxicillin 500 mg' }, [reported('allergic to penicilin')])[0])
      .toMatchObject({ matchKind: 'same_class' });
    expect(matchAllergies({ display: 'Amoxicillin 500 mg' }, [recorded('Amoxicilin')])[0])
      .toMatchObject({ matchKind: 'same_medicine' });
    expect(matchAllergies({ display: 'Amoxicilin 500 mg' }, [recorded('Amoxicillin')])[0])
      .toMatchObject({ matchKind: 'same_medicine' });
    expect(matchAllergies({ display: 'Metronidazole 400 mg' }, [recorded('Metronidazol')])[0])
      .toMatchObject({ matchKind: 'same_medicine' });
    expect(matchAllergies({ display: 'Tetracycline 250 mg' }, [recorded('Tetracyclines')])[0])
      .toMatchObject({ matchKind: 'same_medicine' });
    for (const [display, allergy] of [['Clonazepam 0.5 mg', 'Lorazepam'], ['Hydroxychloroquine 200 mg', 'Chloroquine']] as const) {
      expect(matchAllergies({ display }, [recorded(allergy)])).toEqual([]);
    }
    // Two fluoroquinolones: the same group, never taken for one medicine misspelled.
    expect(matchAllergies({ display: 'Ciprofloxacin 500 mg' }, [recorded('Levofloxacin')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'fluoroquinolones' });
    expect(near('amoxicilin', 'amoxicillin')).toBe(true);
    expect(near('metronidazole', 'metrondiazole')).toBe(true);
    expect(near('amoxicillin', 'ampicillin')).toBe(false);
    // No misspelling: prednisone is read as prednisolone because the body makes it so (medicine-names.ts).
    expect(near('prednisolone', 'prednisone')).toBe(false);
    expect(near('amoxil', 'amoxyl')).toBe(false);
  });

  it('does not take salts, forms, strengths or "vitamin" and "vaccine" for the medicine\'s name', () => {
    const silent = (display: string, allergy: string) =>
      expect(matchAllergies({ display }, [recorded(allergy)])).toEqual([]);
    silent('Sodium chloride 0.9% infusion', 'Diclofenac sodium');
    silent('Folic acid 5 mg', 'Mefenamic acid');
    silent('Magnesium sulfate 4 g', 'Morphine sulfate');
    silent('Ferrous sulphate 200 mg', 'Quinine sulphate');
    silent('Ferrous sulphate 200 mg', 'Magnesium sulphate');
    silent('Potassium chloride 600 mg', 'Penicillin V potassium');
    silent('Tramadol hydrochloride 50 mg', 'Ciprofloxacin hydrochloride');
    silent('Chloroquine phosphate', 'Codeine phosphate');
    silent('Omeprazole 20 mg capsules', 'Amoxicillin capsules');
    silent('Paracetamol syrup 120 mg/5 ml', 'Amoxicillin syrup');
    silent('Paracetamol 1 g infusion', 'Metronidazole infusion');
    silent('Paracetamol 500mg', 'Amoxicillin 500mg');
    silent('Vitamin C 100 mg', 'Vitamin K');
    silent('Hepatitis B vaccine', 'Tetanus toxoid vaccine');
    silent('Sodium chloride 0.9%', 'Potassium chloride');
    const same = (display: string, allergy: string) =>
      expect(matchAllergies({ display }, [recorded(allergy)])[0]).toMatchObject({ matchKind: 'same_medicine' });
    same('Vitamin K 10 mg injection', 'Vitamin K');
    same('Phytomenadione (vitamin K1) 10 mg', 'Vitamin K');
    same('Morphine sulfate 10 mg', 'Morphine sulfate');
    same('Magnesium sulphate 4 g', 'Magnesium sulphate');
    same('Potassium chloride 600 mg', 'Potassium chloride');
    same('Diclofenac potassium 50 mg', 'Diclofenac sodium');
    same('Amoxicillin 500 mg', 'Amoxicillin trihydrate');
  });

  it('keeps warning for a salt, vitamin or vaccine written another way (sulph/sulf, K1, Hep B, bicarb)', () => {
    const same = (display: string, allergy: string) =>
      expect(matchAllergies({ display }, [recorded(allergy)])[0]).toMatchObject({ matchKind: 'same_medicine' });
    same('Magnesium sulphate 4 g', 'Magnesium sulfate');
    same('Magnesium sulfate 4 g', 'Magnesium sulphate');
    same('Vitamin K1 1 mg IM', 'Vitamin K');
    same('Konakion 10 mg injection', 'Vitamin K');
    same('Vitamin K 1 mg IM', 'Vitamin K1');
    same('Hepatitis B vaccine 1 ml', 'Hep B vaccine');
    same('Hep B vaccine 1 ml', 'Hepatitis B vaccine');
    same('Sodium bicarbonate 8.4% injection', 'Sodium bicarb');
    same('Sodium bicarb 600 mg', 'Sodium bicarbonate');
    const silent = (display: string, allergy: string) =>
      expect(matchAllergies({ display }, [recorded(allergy)])).toEqual([]);
    silent('Ferrous sulphate 200 mg', 'Sulpha');
    silent('Ferrous sulfate 200 mg', 'Sulfa');
    silent('Magnesium sulfate 4 g', 'Morphine sulphate');
    silent('Magnesium sulphate 4 g', 'Morphine sulfate');
    silent('Sodium chloride 0.9%', 'Sodium bicarbonate');
  });

  it('says the severity and reaction first, then why, in plain words', () => {
    const severe = { source: 'recorded' as const, id: 'a', substance: 'Penicillin', reaction: 'Anaphylaxis', severity: 'severe' };
    expect(matchAllergies({ display: 'Amoxicillin 500 mg capsules' }, [severe])[0]?.message)
      .toBe('Penicillin allergy: SEVERE (Anaphylaxis). This medicine is one of the penicillins, the same group.');
    expect(matchAllergies({ display: 'Amoxicillin 500 mg capsules' }, [{ ...severe, severity: 'mild', reaction: 'Rash' }])[0]?.message)
      .toBe('Penicillin allergy: mild (Rash). This medicine is one of the penicillins, the same group.');
    expect(matchAllergies({ display: 'Amoxicillin 500 mg' }, [{ ...severe, severity: 'unknown', reaction: null }])[0]?.message)
      .toBe('Penicillin allergy: severity not known. This medicine is one of the penicillins, the same group.');
    expect(matchAllergies({ display: 'Ceftriaxone 1 g' }, [severe])[0]?.message)
      .toBe('Penicillin allergy: SEVERE (Anaphylaxis). This medicine is a cephalosporin. Some people allergic to penicillins '
        + 'also react to cephalosporins: a risk, not a certainty.');
    expect(matchAllergies({ display: 'Ampicillin 500 mg' }, [{ ...severe, substance: 'Cefuroxime' }])[0]?.message)
      .toContain('This medicine is a penicillin. Some people allergic to cephalosporins also react to penicillins');
    expect(matchAllergies({ display: 'Metronidazole 400 mg' }, [{ ...severe, substance: 'Flagyl' }])[0]?.message)
      .toBe('Flagyl allergy: SEVERE (Anaphylaxis). This medicine may be, or may contain, the same medicine.');
    expect(matchAllergies({ display: 'Amoxicillin 500 mg' }, [reported('penicillin')])[0]?.message)
      .toBe('Patient-reported allergy: “penicillin”. This medicine is one of the penicillins, the same group. '
        + 'Entered by the patient in their Health ID portal, not checked by a clinician.');
  });

  it('says where and when an allergy was recorded, and shows the same allergy recorded twice as one line', () => {
    const at = (id: string, facilityId: string, recordedHere: boolean, day: string): AllergyForCheck => ({
      source: 'recorded', id, substance: 'Penicillin', reaction: 'Anaphylaxis', severity: 'severe', facilityId, recordedHere,
      recordedOn: new Date(`${day}T10:00:00Z`) });
    const [here] = matchAllergies({ display: 'Amoxicillin 500 mg' }, [at('a', 'f1', true, '2026-03-03')]);
    expect(here?.message).toBe('Penicillin allergy: SEVERE (Anaphylaxis). This medicine is one of the penicillins, the same group. '
      + 'Recorded by a clinician at this facility on 3 Mar 2026.');
    expect(here).toMatchObject({ recordedHere: true, allergyIds: ['a'] });
    const [elsewhere] = matchAllergies({ display: 'Amoxicillin 500 mg' }, [at('b', 'f2', false, '2026-03-03')]);
    expect(elsewhere?.message).toContain('Recorded by a clinician at another facility on 3 Mar 2026.');
    const both = matchAllergies({ display: 'Amoxicillin 500 mg capsules' },
      [at('a', 'f1', true, '2026-03-03'), at('b', 'f2', false, '2026-05-10')]);
    expect(both).toHaveLength(1);
    expect(both[0]).toMatchObject({ allergyId: 'a', allergyIds: ['a', 'b'], recordedHere: true });
    expect(both[0]?.message).toBe('Penicillin allergy: SEVERE (Anaphylaxis). This medicine is one of the penicillins, the same group. '
      + 'Recorded by clinicians (recorded at 2 facilities), most recently on 10 May 2026.');
    // A different severity or reaction is its own line.
    expect(matchAllergies({ display: 'Amoxicillin 500 mg' },
      [at('a', 'f1', true, '2026-03-03'), { ...at('b', 'f2', false, '2026-03-03'), severity: 'mild', reaction: 'Rash' }]))
      .toHaveLength(2);
  });

  describe('everyday words, makers and strengths', () => {
    const kind = (display: string, allergy: string) => matchAllergies({ display }, [recorded(allergy)])[0]?.matchKind;
    /** The parts of a patient's text that match. */
    const parts = (display: string, text: string) => matchAllergies({ display }, [reported(text)]).map((match) => match.substance);

    it.each([
      // An everyday word of a reaction or a food, and a medicine with the same word in its name.
      ['Water for injection 10 ml', 'Cold water bath brings raised itchy marks'], ['Dextrose 5% in water', 'Dirty water'],
      ['Cold and flu tablets', 'Cold water bath brings raised itchy marks'], ['Cold and flu tablets', 'Dust and cold weather'],
      ['Cold and flu tablets', 'Cold'], ['Water for injection', 'Water'],
      ['Emulsifying ointment for the skin', 'Skin rash'], ['Skin lotion', 'It makes me dry my skin'],
      ['Pain balm', 'Injection pain'], ['Pain balm', 'Pain killers'], ['Pain balm', 'Pain after an injection'],
      ['Heavy bupivacaine 0.5%', 'Heavy food'], ['Cough syrup', 'Lisinopril - dry cough'], ['Cough syrup', 'I cough'],
      ['Cold and catarrh tablets', 'Catarrh when there is dust'], ['Mouth gel', 'Sores in the mouth'],
      ['Eye, ear and nose drops', 'Running nose'], ['Avro Night Capsule', 'Itching at night'], ['Deep Heat cream', 'Heat rash'],
      ['Normal saline 0.9%', 'Breathing not normal'], ['White soft paraffin', 'White patches on my tongue'],
      ['White soft paraffin', 'Soft drinks'], ['Liquid paraffin', 'Liquid soap'], ['Gentian violet paint', 'Paint smell'],
      ['Amoxicillin powder for oral suspension', 'Washing powder'], ['Amoxicillin powder for oral suspension', 'Powder'],
      ['Ampicillin dry powder for suspension', 'Dry skin'], ['Ceftriaxone 1 g stat dose', 'Dizzy after the first dose'],
      ['Cough syrup for children', 'Since I was a child'], ['Diasunate Child', 'Since I was a child'],
      ['Vitamin C with zinc', 'Rash with swelling'], ['Paracetamol 500 mg after food', 'Itching after eating'],
      ['Timolol eye drop', 'Drop in blood sugar'], ['Panadol Extra', 'Extra pepper'],
      ['Water for injections', 'Injections'], ['Artesunate injection', 'Skin infection'], ['Artesunate injections', 'Infections'],
      // Two medicines with only such a word in common.
      ['Timolol eye drop', 'Ciprofloxacin eye drop'], ['Ibuprofen caplets', 'Paracetamol caplets'],
      ['Ceftriaxone powder for injection', 'Omeprazole powder for injection'],
    ])('%s does not warn against "%s"', (display, allergy) => {
      expect(kind(display, allergy)).toBeUndefined();
      expect(parts(display, allergy)).toEqual([]);
    });

    it.each([
      // A brand with one wrong letter, beside the general word of its name.
      ['Panadool night', 'Panadol Night'], ['Panadool Extra', 'Panadol Extra'], ['Benilin dry cough', 'Benylin Dry Cough'],
      // Plurals and other words for a medicine.
      ['Cough syrups', 'Cough syrup'], ['Cold pills', 'Cold and flu tablets'], ['Heat rubs', 'Heat rub'], ['Cold remedies', 'Cold and flu tablets'],
      ['Cough mixtures', 'Cough mixture'], ['Eye drops', 'Chloramphenicol eye drops'], ['Pain killer tablets', 'Pain balm'], ['Skin creams', 'Skin cream'],
      ['Calcium pills', 'Calcium carbonate 500 mg'],
      // More words between a medicine and what it is for.
      ['Drugs for common cold', 'Cold tablets'], ['Drugs for waist pain', 'Pain balm'], ['Medicine for chronic cough', 'Cough syrup'],
      ['Medicine for my child\'s cough', 'Cough syrup'],
      // The name of a product without its form.
      ['Baby oil', 'Baby oil 200 ml'],
      // Written another way.
      ['Milk of magnesium', 'Milk of magnesia'], ['Magnesium', 'Milk of magnesium 15 ml'], ['Milk of magnesia', 'Milk of magnesium 15 ml'],
      ['Paracetamol', 'PCM500mg'], ['Nevirapine', 'NVP200mg'], ['Lamivudine', 'TDF300/3TC300/DTG50'], ['Dolutegravir', 'TDF300/3TC300/DTG50'],
      ['Hydrogen peroxide', 'Peroxide 6%'], ['Peroxide 6%', 'Hydrogen peroxide mouth wash'],
      ['G.V. paint', 'G.V. paint'], ['GV paint', 'Gentian violet paint'], ['Gentian violet', 'GV paint'],
      ['Vitamin A', 'Vitamin AD capsules'], ['Vitamin D', 'Vitamin AD capsules'], ['Vitamin AD', 'Vitamin A 200000 IU'],
      // A number that counts something is no part of the name.
      ['Tylenol 4 years ago: rash', 'Paracetamol 500 mg'], ['Tylenol 4: rash', 'Codeine 30 mg'], ['Benylin 1 teaspoon', 'Benylin'],
      ['Ulment 3 times', 'Ketoconazole cream'],
    ])('"%s" warns on %s', (allergy, display) => {
      expect(kind(display, allergy)).toBe('same_medicine');
      expect(parts(display, allergy)).toEqual([allergy]);
    });

    it.each([
      // Only a short word is left, and it is an everyday one.
      ['Dry eye', 'Chloramphenicol eye drops'], ['Pain in my eye', 'Chloramphenicol eye drops'], ['Baby oil', 'Castor oil'],
      ['Swelling of my face, eye', 'Chloramphenicol eye drops'],
      // Another medicine with a word or a number in common.
      ['GV paint', 'GV-Rox 500 mg'], ['Hydrogen peroxide', 'Benzoyl peroxide gel'], ['Benzoyl peroxide', 'Peroxide 6%'],
      ['Vitamin A', 'Vitamin D3'], ['Vitamin B', 'Vitamin AD'], ['Milk of magnesium', 'Magnesium trisilicate'], ['Tylenol 4 years ago: rash', 'Codeine 30 mg'], ['Benylin 1 teaspoon', 'Paracetamol 500 mg'],
      ['Panadool night', 'Avro Night Capsule'],
    ])('"%s" does not warn on %s', (allergy, display) => expect(kind(display, allergy)).toBeUndefined());

    // As a clinician's entry and as the patient's own words.
    const both = (display: string, allergy: string) => [recorded(allergy), reported(allergy)].map((one) => matchAllergies({ display }, [one])[0]?.matchKind);

    it.each([
      // What a medicine is for, in any words.
      ...['Medicine to stop cough', 'Medicines for treating cough', 'Drug against cough', 'Anything for cough', 'Syrup they gave me for cough',
        'Medicine wey dem dey use for cough', 'medicine for persistent cough', "Syrup for my daughter's cough", 'drug for asthma and cough',
        'medicine for ulcer, bad cough', 'drugs for malaria, cough I took in May', 'Medicine (for cough)', 'Cough suppressant', 'Cough liquid', 'Cough sweets'].map((text) => [text, 'Cough syrup']),
      ['drops for blocked nose', 'Eye and nose drops'], ['drugs that treat cold', 'Cold tablets'], ['medicine for period pain', 'Pain balm'],
      ['ointment for joint and muscle pain', 'Pain balm'], ['cream for dry itchy skin', 'Skin cream'],
      ['Eye drop', 'Timolol eye drops'], ['Eye drops', 'Atropine eye drop'], ['Cold and catarrh', 'Cold and catarrh tablets'],
      // It takes nothing from the name before it.
      ['Emzor syrup for my child', 'Emzor paracetamol syrup'], ['Emzor tablets for pain', 'Emzor paracetamol'],
      ['BCG vaccine for my baby', 'BCG vaccine'], ['Magnesium tablets for her pain', 'Magnesium tablets'],
      // A short name beside an everyday word.
      ['TT: pain', 'TT injection'], ['BCG: abscess', 'BCG vaccine'], ['TT made my arm swell', 'TT injection'], ['ORS made my child vomit', 'ORS sachet'], ['TT at night', 'TT injection'], ['ORS (child)', 'ORS sachet'],
      ['B12: pain', 'Vitamin B12 injection'], ['HCT 25 mg: dry mouth', 'HCT 25 mg'],
      // The reaction is no part of the name, nor is a number that counts.
      ['Ibucap: cold sweat and rash', 'Ibuprofen 400 mg'], ['Ibucap - cold sweat', 'Ibuprofen 400 mg'], ['Flonase: headache', 'Fluticasone'], ['Sudafed: total body rash', 'Pseudoephedrine'],
      ['Panadol (Extra)', 'Caffeine'], ['Tylenol (No. 3)', 'Codeine 30 mg'], ['Benylin 1 tab: rash', 'Diphenhydramine'], ['Tylenol No. 3 x 2 days: rash', 'Codeine 30 mg'], ['Tylenol 3 x 2: rash', 'Codeine 30 mg'],
      ['Codeine', 'Tylenol 3 x 10 tablets'],
      // Another way to write it.
      ['Benzoyl peroxide', 'Benzyl peroxide gel'], ['Benzoyl peroxide', 'Acne gel (peroxide 5%)'], ['Hydrogen peroxide', 'Peroxide 6%'],
      ['GV paint', 'GV solution'], ['GV paint', 'GV 0.5%'], ['GV Paints', 'Gentian violet paint'], ['GV: rash', 'Gentian violet'], ['Gentian violet', 'GV solution'],
      ['Rocephin mixed with Xylocaine, I collapsed', 'Lidocaine 2%'],
      // The second medicine of an entry.
      ['Penicillin and vitamin K', 'Vitamin K 1 mg injection'], ['Penicillin and magnesium sulphate', 'Magnesium sulphate 50%'],
      ['Septrin, potassium chloride', 'Potassium chloride'], ['Penicillin and TT', 'TT injection'], ['Penicillin and B12', 'Vitamin B12 injection'], ['Penicillin and eye drops', 'Timolol eye drops'],
      ['Eye and ear drops', 'Timolol eye drops'], ['Melanov - M', 'Metformin 500 mg'], ['La-Tesen Tablets - Combi', 'Paracetamol 500 mg'],
      ['Emzor and penicillin', 'Emzor amoxicillin 500 mg'], ['Septrin, medicine for cough', 'Cough syrup'],
      // The second medicine is another one, whatever parts the two.
      ...['Penicillin. Medicine for cough', 'Penicillin or medicine for cough', 'Penicillin - medicine for cough', '1. Penicillin 2. Medicine for cough',
        'I am allergic to penicillin. Medicine for cough also makes me itch.', 'Penicillin: rash. Medicine for cough: vomiting', 'Penicillin & syrup for cough',
        'Penicillin or syrup for cough', 'Septrin (rash). Drugs for cough: vomiting', 'cough med', 'medicine used in treating cough', 'Tab. for cough', 'Syrup for night cough',
        'Medicine for cold, night cough',
        // A second "medicine for", and other ways to write "and".
        'Medicine for malaria. Medicine for cough', '1. Drugs for malaria 2. Drugs for pain 3. Drugs for cough', 'Drugs for malaria & syrup for cough',
        'Drugs for malaria or syrup for cough', 'Drugs for fever. Syrup for cough', 'Drugs for malaria.Syrup for cough', 'Medicine for cold n cough',
        'Drugs for malaria nd cough', 'Drugs for fever plus cough', 'Medicine for malaria also cough', 'Medicine for cold as well as cough',
        // After a short name or a short form, and with any sign between.
        'TT. Medicine for cough', 'PCM. Medicine for cough', 'Septrin.Medicine for cough', 'Septrin tab. Medicine for cough', 'Septrin? Medicine for cough',
        'Septrin... medicine for cough', 'Septrin n medicine for cough', 'Septrin also medicine for cough', 'Penicillin- medicine for cough', 'Penicillin -medicine for cough',
        // What the list of complaints ends with, and other spellings.
        'medicine for malaria and cough made me vomit', 'medicine for malaria, cough. Rash.', 'drugs for malaria and cough. Not sure of the name', 'drugs for malaria and cough 2019',
        'cough medecine', 'medecine for cough', 'Cough syr. Purging', 'cough sirup', 'Cough mixure', 'Cough susp.', 'treatment for cough', 'medicine 4 cough',
        'cough and fever syrup', 'cough and chest pain medicine', 'medicine for fever that comes with cough', 'cough and phlegm medicne',
      ].map((text) => [text, 'Cough syrup']),
      ['Penicillin plus drugs for cold', 'Cold tablets'], ['Septrin. Ointment for pain', 'Pain balm'],
      ['Penicillin and peroxide', 'Hydrogen peroxide 6%'], ['Penicillin, vaccine', 'BCG vaccine'], ['Penicillin and INH', 'INH 300 mg'],
      ['Septrin and KCl', 'KCl 20 mmol'], ['Penicillin: dry mouth, eye drops', 'Timolol eye drops'], ['Diclofenac for pain and eye drops', 'Timolol eye drops'],
      ['cold and malaria drugs', 'Cold tablets'], ['cold and catarh tablets', 'Cold tablets'], ['drug 4 cold', 'Cold tablets'], ['medicine for headache and cold gave me rash', 'Cold tablets'],
      ['skin oint', 'Skin ointment'],
      // "&" parts two medicines as "and" does.
      ['Penicillin & peroxide', 'Hydrogen peroxide 6%'], ['Avro-Z & septrin', 'Avro-Z 50 mg Tablet'], ['Septrin & vitamin K', 'Vitamin K 1 mg injection'],
      ['Septrin & calcium', 'Calcium 500 mg'], ['Flagyl & Emzor', 'Emzor Vitamin C'],
      ['Penicillin & B complex', 'Vitamin B complex'], ['Tuxil Day & Night Capsule', 'Paracetamol 500 mg'], ['Mucinex Cold & Flu', 'Paracetamol 500 mg'],
      ['Skin cream and fever tablets', 'Skin cream'],
      ...['Calcium makes me vomit', 'calcium gives me constipation', 'Calcium tablets made me vomit'].map((text) => [text, 'Calcium 500 mg']), ['potassium makes me vomit', 'Potassium chloride 600 mg'],
      // Eye drops, with a reaction and with a maker.
      ...['Eye drops: rash', 'I am allergic to eye drops', 'Eye drops burned my eyes', 'Eye drops caused swelling of face, eye', 'Drops for eye'].map((text) => [text, 'Timolol eye drops']),
      ['Eye ointment: rash', 'Tetracycline eye ointment'], ['Drugfield ear drops: rash', 'Drugfield Chloramphenicol Ear Drop'],
      ['Emzor eye drops caused itching', 'Emzor chloramphenicol eye drops'], ['Eye and ear drops', 'Boric acid ear drops'],
      // Gentian violet, whatever follows.
      ...['GV', 'GV allergy', 'GV (rash)', 'GV caused rash', 'GV for mouth'].flatMap((text) => ['GV paint', 'GV mouth paint', 'GV 0.5%'].map((display) => [text, display])),
      ['GV-Rox: rash', 'GV-Rox 500 mg'],
      // A peroxide gel, cream or lotion may be either.
      ...['Peroxide gel 5%', 'Peroxide 5% cream', 'Peroxide lotion'].flatMap((display) => [['Benzoyl peroxide', display], ['Hydrogen peroxide', display]]),
      // "I am allergic to" and "all" say nothing of their own.
      ['I am allergic to calcium', 'Calcium 500 mg'], ["I'm allergic to calcium", 'Calcium 500 mg'], ['I react to all vaccines', 'BCG vaccine'], ['Vaccines', 'BCG vaccine'],
      ['HCT', 'HCT25mg'], ['INH300', 'INH 300 mg'], ['INH tablets for pain', 'INH 300 mg'],
      ['Ibucap (cold sweat)', 'Ibuprofen 400 mg'], ['Ibucap- cold sweat', 'Ibuprofen 400 mg'], ['Ibucap \u2013 cold sweat', 'Ibuprofen 400 mg'],
      ['Benylin 1 spoonful', 'Diphenhydramine'], ['Benylin 1 wk ago: rash', 'Diphenhydramine'], ['Benylin 1 pill', 'Diphenhydramine'], ['Benylin 1 sachet: rash', 'Diphenhydramine'], ['Benylin 1 pack', 'Diphenhydramine'], ['Tylenol 4 pills', 'Codeine 30 mg'], ['Tylenol 4 pills', 'Paracetamol 500 mg'],
      ['Cough, cold tablets', 'Cold tablets'], ['Syrup: cough', 'Benylin cough syrup'], ['Syrup - cough', 'Cough syrup'],
    ] as [string, string][])('"%s" warns on %s, whoever wrote it', (allergy, display) =>
      expect(both(display, allergy)).toEqual(['same_medicine', 'same_medicine']));

    it.each([
      // The list goes on with something else than complaints.
      ['Drugs for malaria, cold weather, dust', 'Cold and flu tablets'], ['Medicine for malaria, cold water, dust', 'Water for injection'],
      ['I took medicine for typhoid and my mouth had sores', 'Mouth paint'], ['Drug for malaria and my skin started peeling', 'Skin ointment'],
      ['Injection for malaria, pain in my waist', 'Pain balm'], ['Medicine for malaria, skin rash', 'Skin ointment'],
      ['Drug for malaria gave me skin rash', 'Skin ointment'], ['Injection for typhoid caused pain', 'Pain balm'],
      ['Tablets for hypertension gave me cough', 'Cough syrup'], ['Medicine for blood pressure: dry cough', 'Cough syrup'],
      ['Tablet for headache makes my mouth dry', 'Mouth paint'], ['Injection for typhoid: skin rash', 'Skin ointment'],
      ['Medicine for 3 days, dry mouth', 'Mouth paint'], ['Took the drug for two weeks and skin peeled', 'Skin ointment'],
      // The medicine is named, so what it was for is not one more.
      ['Septrin syrup for her cough', 'Benylin cough syrup'], ['Septrin syrup for my fever and cough', 'Benylin cough syrup'],
      ['Penicillin injection for my baby', 'Baby oil 200 ml'],
      ['Swelling of my face, eye', 'Chloramphenicol eye drops'], ['Penicillin: swelling of face, lips and eye', 'Timolol eye drops'],
      ['PENICILLIN: SWELLING OF LIP AND EYE', 'Timolol eye drops'], ['Itching nose and ear', 'Eye and ear drops'], ['Dry eye', 'Timolol eye drops'],
      ['Flonase: headache', 'Paracetamol 500 mg'], ['Tylenol 4 years ago', 'Codeine 30 mg'], ['Tylenol 4 times a day', 'Codeine 30 mg'], ['Codeine', 'Tylenol 3 times daily'],
      ['Hydrogen peroxide', 'Benzyl peroxide 5% gel'], ['Benzoyl peroxide', 'Peroxide 6%'], ['Gentian violet', 'GV-Rox 500 mg'],
      ['BP: went up', 'Folic acid tablets BP'], ['Penicillin and high BP', 'Folic acid tablets BP'], ['BP', 'Folic acid tablets BP'], ['IM: pain', 'Diclofenac 75 mg IM'],
      ['Penicillin: swelling and low sodium', 'Sodium chloride 0.9%'], ['Penicillin given IM and IV', 'Metronidazole IV infusion'],
      // Two medicines with one letter between them, both known.
      ['Zanac Extra', 'Zantac Extra'],
      // One letter from a brand, a vaccine and "freeze-dried".
      ['Lisinopril: cough and chest tightness', 'Avro Chesty Cough Syrup'], ['Vaccine for babies', 'Verorab Rabies Vaccine'],
      ['I tried the vaccine, my arm swelled', 'Measles Vaccine (Freeze-dried)'],
      ['Dry skin cream', 'Amoxicillin dry powder for suspension'], ['Dry cough syrup', 'Azithromycin dry syrup 200 mg'],
      ['I have no allergy', 'Tylenol No. 4'], ['No other allergies', 'Tylenol No. 4'], ['I react to oral drugs', 'Cefixime powder for oral suspension'],
      ['Septrin inj. for her cough', 'Benylin cough syrup'], ['Vit. C tablets for cold', 'Cold tablets'], ['G.V. paint for mouth sores', 'Mouth wash'],
      ['Swollen eye, malaria drugs', 'Timolol eye drops'], ['Dry mouth, malaria drugs', 'Mouth paint'], ['Itchy skin and fever tablets', 'Skin ointment'],
      ['Drugs 4 days ago, dry mouth', 'Mouth paint'],
      // Not the "&" of a name.
      ['M & B Paracetamol', 'Elica-M Cream'], ['M & Baker Paracetamol', 'Elica-M Cream'], ['Ciprocet Eye & Ear Drops', 'Otomed Ear Drops'],
      ['Medicine for malaria- skin rash', 'Skin ointment'], ['Septrin 1.5 ml syrup for cough', 'Benylin cough syrup'],
      ['Dry eye for years', 'Aqua-Tears Eye Drops'], ['Eye color changed', 'MB-Chlor Eye Drops'],
      // A form with what it is for is not every medicine of that form.
      ['Syrup for cough', 'Paracetamol syrup'], ['Syrup: cough', 'Paracetamol syrup'], ['Capsule: dry mouth', 'Amoxicillin 500 mg capsule'], ['Injection: pain', 'Artesunate injection'], ['Syrup for my child', 'Paracetamol syrup'], ['Capsules for cold', 'Amoxicillin 500 mg capsule'],
      ['Cream for skin', 'Clotrimazole cream'], ['Medicine for my child', 'Child multivitamin'],
      ['Penicillin, low BP', 'Aspirin low dose 75 mg'], ['Low BP', 'Low molecular weight heparin 40 mg'],
      // The reaction, by a word that no list has.
      ['Medicine for malaria wey swell my eye', 'Timolol eye drops'], ['Tablets for malaria turned my skin dark', 'Skin ointment'],
      ['Tablets for malaria swelling of eye', 'Timolol eye drops'], ['Medicine for BP (dry cough)', 'Cough syrup'], ['Medicine for BP - dry cough', 'Cough syrup'],
      ['Lisinopril (drug for BP) dry cough', 'Cough syrup'], ['Drugs for malaria, I cough', 'Cough syrup'], ['Took tablets, went for cough', 'Cough syrup'],
      ['I was treated for cough', 'Cough syrup'], ['Took the drug for two weeks, dry mouth', 'Mouth paint'],
      ['Calcium gluconate syrup for cough', 'Benylin cough syrup'], ['Vitamin C injection for skin', 'Skin ointment'], ['Septrin DS syrup for cough', 'Benylin cough syrup'],
      ['Septrin (syrup for cough)', 'Benylin cough syrup'], ['Septrin 480 mg syrup for her cough', 'Benylin cough syrup'], ['Septrin tab. for her cough', 'Benylin cough syrup'],
      ['Emzor tablets for pain', 'Pain balm'], ['Magnesium tablets for her pain', 'Pain balm'], ['TT injection for pain', 'Pain balm'],
      // The form after a comma is another thing.
      ['Lisinopril: cough, tablets stopped', 'Benylin cough syrup'], ['Penicillin: dry mouth, injection stopped', 'Mouth paint'], ['Dry skin, cream burns', 'Skin cream'],
      ['Drugfield ear drops: rash', 'Timolol eye drops'], ['Emzor eye drops: rash', 'Timolol eye drops'],
      ['GV allergy', 'GV-Rox 500 mg'], ['Tylenol 4 wks ago: rash', 'Codeine 30 mg'],
    ])('"%s" does not warn on %s, whoever wrote it', (allergy, display) => expect(both(display, allergy)).toEqual([undefined, undefined]));

    it.each(['gave', 'give', 'gives', 'made', 'make', 'makes', 'caused', 'cause', 'causes', 'brought', 'bring', 'brings', 'started', 'start', 'starts', 'had', 'has',
      'have', 'was', 'were', 'is', 'got', 'get', 'gets', 'dey', 'then', 'but', 'when', 'because', 'after', 'reacted', 'reaction'])('"drug for ulcer %s ..." starts the reaction', (word) =>
      expect(both('Skin ointment', `Drug for ulcer ${word} me skin rash`)).toEqual([undefined, undefined]));

    it.each(['for', 'against', 'to stop', 'that stops', 'to treat', 'that treats', 'treating', 'to relieve', 'that relieves', 'to cure', 'that cures', 'to prevent', 'that prevents'])(
      '"drug %s cough" is a cough medicine', (word) => expect(both('Cough syrup', `Drug ${word} cough`)).toEqual(['same_medicine', 'same_medicine']));

    it.each([['cold', 'Cold tablets'], ['cough', 'Cough syrup'], ['catarrh', 'Catarrh syrup'], ['pain', 'Pain balm'], ['heat', 'Heat rub'], ['nose', 'Nose drops'],
      ['mouth', 'Mouth paint'], ['skin', 'Skin ointment'], ['eye', 'Eye drops'], ['ear', 'Ear drops'], ['lip', 'Lip balm'], ['leg', 'Leg cream'], ['arm', 'Arm cream'], ['toe', 'Toe cream']])(
      '"medicine for %s" is %s, and the word alone is nothing', (word, display) => {
        expect(both(display, `Medicine for ${word}`)).toEqual(['same_medicine', 'same_medicine']);
        expect(both(display, `Penicillin: swelling of my ${word}`)).toEqual([undefined, undefined]);
      });

    it.each(['TT', 'BCG', 'OPV', 'IPV', 'MMR', 'HPV', 'DPT', 'ATS', 'ORS', 'HCT', 'INH', 'KCl', 'B1', 'B2', 'B3', 'B6', 'B12', 'D2', 'D3', 'K1', 'K3'])(
      'the short name %s counts beside a reaction and beside another medicine', (name) => {
        for (const text of [`${name}: swelling`, `${name} made me vomit`, `Penicillin and ${name}`]) {
          expect([text, ...both(`${name} 10 ml`, text)]).toEqual([text, 'same_medicine', 'same_medicine']);
        }
      });

    it('reads a recorded allergy with more than one medicine whole and in parts, and warns once', () => {
      const all = (display: string, allergy: string) => matchAllergies({ display }, [recorded(allergy)]);
      expect(all('Emzor paracetamol', 'Emzor and penicillin')).toMatchObject([{ matchKind: 'same_medicine', substance: 'Emzor and penicillin' }]);
      expect(all('Alben tablets', 'Alben and penicillin')).toMatchObject([{ matchKind: 'same_medicine' }]);
      // The strongest of the parts: penicillin alone would be the group.
      expect(all('Amoxicillin 500 mg', 'Penicillin, amoxicillin')).toMatchObject([{ matchKind: 'same_medicine' }]);
      expect(all('Ceftriaxone 1 g', 'Penicillin and Septrin')).toMatchObject([{ matchKind: 'cross_reactivity' }]);
      // A form or "acid" alone is no second medicine.
      expect(all('Paracetamol syrup', 'Amoxicillin capsules and syrup')).toEqual([]);
      expect(all('Folic acid 5 mg', 'Penicillin: rash, acid')).toEqual([]);
      // One name, parted by its own signs.
      expect(all('Timolol eye drops', 'Gentamicin Eye/Ear Drops')).toEqual([]);
      expect(all('Timolol eye drops', 'Bethasone-N ear and eye drops')).toEqual([]);
      expect(all('Cefixime powder for oral suspension', 'Lonart 20/120 Powder For Oral Suspension')).toEqual([]);
    });

    it('takes a time that grows with the length of the text, not with its square', () => {
      // A text from an old Health ID has no limit. Some of these took half a minute, one more failed.
      const texts = ['b,'.repeat(10_000), 'penicillin,'.repeat(1_800), `${'a'.repeat(500)}${',a'.repeat(9_750)}`, 'g '.repeat(20_000),
        'mg,'.repeat(6_600), 'cold and '.repeat(2_200), 'sodium '.repeat(2_800), 'medicine for cough '.repeat(1_050), '1'.repeat(20_000),
        'z'.repeat(100_000), 'medicine for cough, '.repeat(1_000)];
      for (const text of texts) {
        for (const allergy of [reported(text), { ...reported(text), fromOldHealthId: true }]) {
          const start = performance.now();
          matchAllergies({ display: 'Amoxicillin 500 mg capsules' }, [allergy]);
          // Under half a second on a quiet machine. The limit is wide, so that a busy one does not fail the build.
          expect([text.slice(0, 20), performance.now() - start < 8_000]).toEqual([text.slice(0, 20), true]);
        }
      }
    }, 120_000);

    it('normalizeMedicineText stays as it is: its words are stored with a reason and compared later', () => {
      expect(normalizeMedicineText('Vit K, milk of magnesia Amoxil500')).toBe(' vit k milk of magnesia amoxil500 ');
      expect(normalizeMedicineText('G.V. Paint / Séptrin®')).toBe(normalizeMedicineText('g v paint septrin'));
    });

    it('milk of magnesia holds no milk, but therapeutic milk does', () => {
      expect(kind('Milk of magnesia', 'Rice, beans and milk')).toBeUndefined();
      expect(parts('Milk of magnesia 15 ml', 'Rice, beans and milk')).toEqual([]);
      expect(kind('Therapeutic milk F-75', 'Milk of magnesia')).toBeUndefined();
      expect(parts('Therapeutic milk F-75', 'Rice, beans and milk')).toEqual(['milk']);
      for (const allergy of ['Milk of magnesia', 'Magnesia', 'milk of Magnesia: rash']) {
        expect([allergy, kind('Milk of magnesia 15 ml', allergy)]).toEqual([allergy, 'same_medicine']);
      }
    });

    it.each([
      // The allergy says that it means a medicine: a form or "medicine" follows the word.
      ['Water for injection 10 ml', 'Water for injection'], ['Sterile water 10 ml', 'Water for injection'],
      ['Water for injections', 'Water for injection'], ['Cold and flu tablets', 'Cold and flu tablets'],
      ['Panda Cold Drops', 'Cold tablets'], ['Cough syrup', 'Cough mixture'], ['Benylin cough syrup', 'Cough medicine'],
      ['Pain balm', 'Pain balm'], ['Skin lotion', 'Skin lotion'], ['Skin ointment', 'Skin cream'], ['Mouth gel', 'Mouth gel'],
      ['Pain powder', 'Pain powder'], ['White liniment', 'White liniment'], ['Baby powder', 'Baby powder'],
      // The other words of the name.
      ['Normal saline 0.9%', 'Normal saline'], ['Heavy bupivacaine 0.5%', 'Bupivacaine'], ['Liquid paraffin', 'Liquid paraffin'],
      ['Gentian violet paint', 'Gentian violet'], ['Penicillin skin ointment', 'Skin rash with penicillin tablets'],
      // Words that stay: people are allergic to them, and a product can hold them.
      ['Yellow fever vaccine 0.5 ml', 'Yellow fever'], ['Whole blood 1 unit', 'Blood transfusion'], ['Wool alcohols ointment', 'Wool'],
      ['Egg phospholipid emulsion', 'Egg'], ['Vitamin C 100 mg (orange flavour)', 'Orange'],
    ])('%s still warns against "%s"', (display, allergy) => {
      expect(matchAllergies({ display }, [recorded(allergy)])).toHaveLength(1);
      expect(parts(display, allergy).length).toBeGreaterThan(0);
    });

    it.each([
      // "Medicine for" before the word, and what "and" parts in the patient's text.
      ['Cold and catarrh caps', 'Drugs for cold and catarrh', ['Drugs for cold', 'catarrh']], ['Cough syrup', 'Medicine for cough', ['Medicine for cough']],
      ['Pain tablet', 'Tablet for pain', ['Tablet for pain']], ['Cough syrup', 'Cough and cold syrup', ['Cough']],
      ['Cough mixture', 'cough and catarrh medicine', ['cough']], ['Cold tablets', 'Cold and catarrh tablets', ['Cold']],
      ['Cold tablets', 'Cold, cough and catarrh tablets', ['Cold']], ['Cough syrup', 'Cough/cold syrup', ['Cough']],
      ['Cold tablets', 'Drugs for malaria and cold', ['cold']], ['Cough syrup', 'The syrup I took for my cough', ['The syrup I took for my cough']],
      ['Cough syrup', 'Medicine for sore throat and cough', ['cough']],
    ])('%s warns against "%s", recorded and as the patient\'s text', (display, allergy, terms) => {
      expect(kind(display, allergy)).toBe('same_medicine');
      expect(parts(display, allergy)).toEqual(terms);
    });

    it.each([
      ['Pain balm', 'Injection pain'], ['Pain balm', 'Pain and injections'], ['Cold tablets', 'Cold and injections'],
      ['Cough syrup', 'Cough and drugs'], ['Water for injection 10 ml', 'Cold water for bathing and injections'],
      ['Cough syrup', 'Dust gives me a cough'], ['Cold tablets', 'Penicillin tablets, cold weather'],
    ])('%s does not warn against "%s": the medicine word is another\'s', (display, allergy) => {
      expect(kind(display, allergy)).toBeUndefined();
      expect(parts(display, allergy)).toEqual([]);
    });

    it.each(['tablet', 'tablets', 'tab', 'tabs', 'caplet', 'caplets', 'capsule', 'capsules', 'caps', 'syrup', 'suspension', 'solution', 'mixture',
      'linctus', 'expectorant', 'elixir', 'lozenge', 'lozenges', 'drop', 'drops', 'cream', 'ointment', 'lotion', 'gel', 'balm', 'rub', 'powder',
      'paint', 'patch', 'spray', 'inhaler', 'tonic', 'injection', 'injections', 'inj', 'infusion', 'vaccine', 'drug', 'drugs', 'medicine',
      'medicines', 'medication', 'medications'])('"cough %s" is a medicine, and so is one for a cough', (word) => {
      for (const allergy of [`cough ${word}`, `Cough and cold ${word}`, `${word} for cough`, `${word} for sore throat, fever or cough`]) {
        expect([allergy, kind('Cough remedy', allergy)]).toEqual([allergy, 'same_medicine']);
      }
    });

    it.each(['water', 'cold', 'heat', 'cough', 'catarrh', 'pain', 'skin', 'mouth', 'nose', 'night', 'heavy', 'white', 'dry', 'normal', 'soft',
      'liquid', 'powder', 'paint', 'dose', 'child', 'children', 'baby', 'infant', 'adult'])('"%s" names a medicine only beside a medicine word', (word) => {
      expect(kind(`Bright ${word} remedy`, `${word} tablets`)).toBe('same_medicine');
      expect(parts(`Bright ${word} remedy`, `${word} and flu tablets`)).toEqual([word]);
      expect([word, `${word} makes me itch`, `my ${word}`].filter((allergy) => kind(`Bright ${word} remedy`, allergy))).toEqual([]);
    });

    it('a maker\'s name does not join two of its medicines', () => {
      expect(kind('Emzor Vitamin C 100 mg', 'Emzor paracetamol')).toBeUndefined();
      expect(kind('MeCure\'s Cimetidine 200 mg', 'MeCure\'s Erythromycin')).toBeUndefined();
      expect(kind('Emzor Paracetamol 500 mg', 'Emzor paracetamol')).toBe('same_medicine');
      expect(kind('Panadol', 'Emzor paracetamol')).toBe('same_medicine');
      // With nothing else in the allergy, nobody knows which of them it is.
      expect(kind('Emzor Vitamin C 100 mg', 'Emzor')).toBe('same_medicine');
      expect(kind('Emzor Vitamin C 100 mg', 'Emzor tablets')).toBe('same_medicine');
      expect(kind('Emzor Vitamin C 100 mg', 'Emzor syrup')).toBe('same_medicine');
    });

    it.each([
      'Emzor - rash', 'Emzor (itching)', 'Emzor makes me vomit', 'Emzor tablets dey scratch me', 'Emzor products', 'Emzor brand',
      'All Emzor drugs', 'Any Emzor drug', 'Drugs from Emzor company', 'Allergic to everything from Emzor',
    ])('"%s" warns on every medicine of the maker: nobody knows which it was', (allergy) => {
      for (const display of ['Emzor paracetamol 500 mg', 'Emzor Vitamin C 100 mg', 'Emzor cough syrup']) {
        expect([display, kind(display, allergy), parts(display, allergy)]).toEqual([display, 'same_medicine', [allergy]]);
      }
      expect(kind('Fidson paracetamol 500 mg', allergy)).toBeUndefined();
    });

    it.each([
      ['Emzor Vitamin C 100 mg', 'Emzor PCM - rash'], ['Emzor Vitamin C 100 mg', 'Emzor paracetamol made me vomit'],
      ['Emzor Vitamin C 100 mg', 'Emzor calcium - rash'], ['Emzor calcium 500 mg', 'Emzor vitamin C makes me vomit'],
      ['Emzor Vitamin C 100 mg', 'Emzor cough syrup - rash'],
    ])('%s does not warn against "%s": the allergy says which medicine of the maker it is', (display, allergy) => {
      expect(kind(display, allergy)).toBeUndefined();
      expect(parts(display, allergy)).toEqual([]);
    });

    it('a maker\'s name that is also a word counts only alone', () => {
      const silent = MAKERS.filter((maker) => !kind(`${maker} vitamin C 100 mg`, `${maker} - rash`));
      expect(silent).toEqual(['coco', 'global', 'health', 'life', 'preferred', 'swiss', 'vest', 'wings', 'young']);
      expect(MAKERS.filter((maker) => !kind(`${maker} vitamin C 100 mg`, maker))).toEqual([]);
      expect(kind('Life vitamin C 100 mg', 'Life threatening rash')).toBeUndefined();
    });

    it.each([
      ['Hydrogen peroxide 3%', 'Peroxide burns my skin'], ['Methyl salicylate ointment', 'Methyl makes me itch'],
      ['Benzyl benzoate lotion', 'Benzyl burned my child'],
      // A salt, a vitamin or a vaccine with its reaction.
      ['Vitamin K 10 mg', 'Vitamin K - collapse'], ['Vitamin K 10 mg', 'Vitamin K injection made me faint'],
      ['Vitamin K 10 mg', 'Vit K: collapse'], ['Vit C 100 mg', 'Vitamin C'], ['Vitamin C 100 mg', 'Vit C'],
      ['Magnesium sulphate 50%', 'Magnesium sulphate: my breathing stopped'], ['Potassium chloride 600 mg', 'Potassium chloride burns my vein'],
      ['Calcium tablets', 'Calcium: vomiting'], ['Yellow fever vaccine 0.5 ml', 'Vaccine - fever'], ['Vitamin C 100 mg', 'Vitamin - rash'],
      ['Calcium syrup', 'Calcium syrup: vomiting'], ['Magnesium oral drops', 'Magnesium drops - rash'],
    ])('%s warns against "%s": the other words are only the reaction', (display, allergy) => {
      expect(kind(display, allergy)).toBe('same_medicine');
      expect(parts(display, allergy)).toEqual([allergy]);
    });

    it.each([
      ['Hydrogen peroxide 3%', 'Benzoyl peroxide burns'], ['Benzyl benzoate lotion', 'Benzyl penicillin rash'],
      ['Vitamin C 100 mg', 'Vitamin K injection made me faint'], ['Vitamin C 100 mg', 'Vit K - collapse'],
      ['Sodium chloride 0.9%', 'Potassium chloride burns my vein'], ['Hepatitis B vaccine', 'Yellow fever vaccine - rash'],
      ['Diclofenac sodium 50 mg', 'Too much sodium makes me swell'], ['Folic acid 5 mg', 'Acid reflux, stomach burning'],
      ['Calcium tablets', 'Atorvastatin calcium: weakness'], ['Folic acid 5 mg', 'Acid: burning'],
      ['Atorvastatin calcium 20 mg tablets', 'Calcium syrup: vomiting'],
    ])('%s does not warn against "%s"', (display, allergy) => {
      expect(kind(display, allergy)).toBeUndefined();
      expect(parts(display, allergy)).toEqual([]);
    });

    it('takes "moderate", "reactive" and "personal" for no misspelt brand', () => {
      expect([kind('Modecate 25 mg/ml', 'Moderate reaction'), kind('Reactine 10 mg', 'Reactive airway'), kind('Pergonal 75 IU', 'Personal history')])
        .toEqual([undefined, undefined, undefined]);
      expect([kind('Modecate 25 mg/ml', 'Modicate'), kind('Fluphenazine 25 mg/ml', 'Modecate - moderate reaction')])
        .toEqual(['same_medicine', 'same_medicine']);
    });

    it.each([
      ['Avro-C 300 mg/5 ml syrup', 'Avro-C drops'], ['Alben-G tablets', 'Alben-G suspension'],
      ['Potassium chloride 600 mg tablets', 'Potassium chloride syrup'], ['Sodium chloride 0.9% infusion', 'Sodium chloride solution'],
      ['AL-MAG tablet', 'AL-MAG suspension'],
    ])('%s warns against "%s": another form of the same medicine', (display, allergy) => {
      expect(kind(display, allergy)).toBe('same_medicine');
    });

    it('a form still tells apart where the rest is one general word', () => {
      expect(kind('Folic acid 5 mg tablets', 'Acid drops')).toBeUndefined();
      expect(kind('Atorvastatin calcium 20 mg tablets', 'Calcium syrup')).toBeUndefined();
    });

    it('a strength or a unit alone matches nothing, and is no part of a name', () => {
      for (const text of ['500 mg', '500mg', 'mg', '5 ml', '1 g', '10 IU', '100 units', '250 mg/5 ml', '15% w/v', '500 mg tablets', '500 mg tabs',
        '2 tabs', 'units']) {
        for (const display of ['Paracetamol 500 mg tablets', 'Insulin 100 units/ml', 'Potassium chloride 15% w/v 10 ml', 'Ceftriaxone 1 g',
          'Co-amoxiclav 250 mg/5 ml', 'Heparin 5000 IU tabs']) {
          expect([display, text, kind(display, text), parts(display, text)]).toEqual([display, text, undefined, []]);
        }
      }
      expect(parts('Paracetamol 500 mg', 'Paracetamol, 500 mg')).toEqual(['Paracetamol']);
      // The unit was one of the words that had to match.
      expect(kind('Vitamin C 100 mg tablets', 'Vitamin C 1 g')).toBe('same_medicine');
      expect(kind('Potassium chloride 10 mmol', 'Potassium chloride 15% w/v 10 ml')).toBe('same_medicine');
      // A letter that is part of the name stays one.
      expect(kind('Insulin pen', 'Pen G')).toBeUndefined();
      expect(kind('Insulin pen', 'Pen V 250 mg')).toBeUndefined();
      expect(kind('Vitamin K 1 mg', 'Vitamin C 1 mg')).toBeUndefined();
    });
  });

  describe('the whole line of the patient, when it says more than the matched part', () => {
    /** The sentences between the matched part and why it matched. */
    const added = (display: string, text: string) => matchAllergies({ display }, [reported(text)]).map((match) => {
      const head = `Patient-reported allergy: “${match.substance}”. `;
      expect(match.message.startsWith(head)).toBe(true);
      return match.message.slice(head.length, match.message.indexOf('This medicine')).trim();
    });
    const whole = (line: string) => `The whole line: “${line}”.`;

    it('gives the reaction that the split at "and" took away', () => {
      expect(matchAllergies({ display: 'Amoxicillin 500 mg' }, [reported('PENICILLIN: throat swelling and anaphylaxis')])[0]).toEqual({
        source: 'patient_reported', substance: 'PENICILLIN: throat swelling', reaction: null, severity: null,
        matchKind: 'same_class', className: 'penicillins',
        message: 'Patient-reported allergy: “PENICILLIN: throat swelling”. '
          + 'The whole line: “PENICILLIN: throat swelling and anaphylaxis”. '
          + 'This medicine is one of the penicillins, the same group. '
          + 'Entered by the patient in their Health ID portal, not checked by a clinician.' });
    });

    it.each([
      ['Amoxicillin 500 mg', 'PENICILLIN: throat swelling and anaphylaxis'],
      ['Amoxicillin 500 mg', 'Penicillin - rash and anaphylaxis'],
      ['Amoxicillin 500 mg', 'Severe anaphylaxis and collapse with penicillin'],
      ['Amoxicillin 500 mg', 'Ampiclox (rash, vomiting) and Septrin'],
      ['Septrin 480 mg', 'Ampiclox (rash, vomiting) and Septrin'],
      // The reaction as a part of its own.
      ['Amoxicillin 500 mg', 'Penicillin, anaphylaxis'],
      ['Amoxicillin 500 mg', 'Penicillin; my throat closed'],
      ['Amoxicillin 500 mg', 'Penicillin/collapse'],
      ['Septrin 480 mg', 'Aspirin, sulfa and penicillin all gave me swelling'],
      // The reaction beside another medicine.
      ['Amoxicillin 500 mg', 'Penicillin, Septrin rash'],
      ['Amoxicillin 500 mg', 'Penicillin, Lofnac Plus made me faint'],
      ['Amoxicillin 500 mg', 'None, only penicillin'],
      ['Amoxicillin 500 mg', 'Penicillin, no'],
      // A word the check doesn't know: when in doubt the line is shown.
      ['Amoxicillin 500 mg', 'Penicillin, garri'],
      // Nor does it know other letters or signs ("severe reaction", "cough"), and it says so.
      ['Amoxicillin 500 mg', 'Penicillin, رد فعل شديد'],
      ['Amoxicillin 500 mg', 'Penicillin / كحة'],
      ['Amoxicillin 500 mg', 'Penicillin, 😭😭'],
      ['Amoxicillin 500 mg', 'Penicillin, Septrin 😭'],
      ['Amoxicillin 500 mg', 'Penicillin, ọfọ'],
      // More than the medicine that is named.
      ['Amoxicillin 500 mg', 'Penicillin and all antibiotics'],
      ['Amoxicillin 500 mg', 'Penicillin and other injections'],
      ['Amoxicillin 500 mg', 'Penicillin, any other drug'],
    ])('%s, %s: shown', (display, text) => expect(added(display, text)).toEqual([whole(text)]));

    it.each([
      ['Amoxicillin 500 mg', 'Penicillin, sulfa drugs; peanuts'],
      ['Septrin 480 mg', 'Penicillin, sulfa drugs; peanuts'],
      ['Septrin 480 mg', 'Penicillin and sulfa'],
      ['Amoxicillin 500 mg', 'Penicillin and sulfa'],
      ['Amoxicillin 500 mg', 'I am allergic to penicillin and Septrin tablets, eggs'],
      ['Septrin 480 mg', 'I am allergic to penicillin and Septrin tablets, eggs'],
      // The matched part is the whole line, or has all that is said of a reaction.
      ['Amoxicillin 500 mg', 'Penicillin: throat swelling.'],
      ['Septrin 480 mg', 'Penicillin and sulfa gave me swelling'],
      ['Amoxicillin 500 mg', ' Penicillin , '],
      // A strength, a name of two words, an accent and signs of writing say nothing of a reaction.
      ['Amoxicillin 500 mg', 'Penicillin 500 mg, sulfa 250 mg'],
      ['Amoxicillin 500 mg', 'Penicillin, 500 mg'],
      ['Amoxicillin 500 mg', 'Penicillin, Lofnac Plus, Panda Cold'],
      ['Amoxicillin 500 mg', 'Penicillin, Séptrin\u200b; “dust”…'],
    ])('%s, %s: nothing more', (display, text) => expect(added(display, text)).toEqual(['']));

    it('is the line between line breaks, each for its own part', () => {
      const text = 'Dust makes me sneeze and cough\r\nPenicillin: rash and vomiting\r\nSeptrin';
      expect(added('Amoxicillin 500 mg', text)).toEqual([whole('Penicillin: rash and vomiting')]);
      expect(added('Septrin 480 mg', text)).toEqual(['']);
      expect(added('Amoxicillin 500 mg', '\n\nPenicillin and collapse')).toEqual([whole('Penicillin and collapse')]);
    });

    it('is what stands around the matched part when the line is longer than 200 characters', () => {
      const part = (quote: string) => `From the same line: “${quote}”. There is more in the list. Read all of it.`;
      const line = (length: number) => `Penicillin and ${'x'.repeat(length - 15)}`;
      expect(added('Amoxicillin 500 mg', line(200))).toEqual([whole(line(200))]);
      expect(added('Amoxicillin 500 mg', line(201))).toEqual([part('Penicillin and…')]);
      expect(added('Amoxicillin 500 mg', ` ${line(200)} \nnext line`)).toEqual([whole(line(200))]);
      expect(added('Amoxicillin 500 mg', `Penicillin${', sulfa drugs'.repeat(30)}`)).toEqual(['']);
      // The reaction after the medicine, in whole words, and no quote of the text's own in it.
      const before = 'I had malaria two times and the chemist in our street gave me many drugs, I forgot their names, ';
      const after = ', my “throat” closed and I was in the hospital for three days, dust makes me sneeze, smoke from the kitchen too, and cat hair, '
        + 'and the harmattan every year in January and in February as well';
      expect(added('Amoxicillin 500 mg', `${before}penicillin${after}`)).toEqual([part('…times and the chemist in our street gave me many drugs, '
        + 'I forgot their names, penicillin, my \'throat\' closed and I was in the hospital for three days, dust makes me sneeze, '
        + 'smoke from the kitchen too, and cat…')]);
      // The part that matched, not an earlier one with the same words.
      expect(added('Amoxicillin 500 mg', `dust ${'and smoke '.repeat(25)}, penicillin, collapse`)).toEqual([
        part(`…smoke ${'and smoke '.repeat(7).trim()} , penicillin, collapse`)]);
    });

    const part = (text: string) => `From the same line: “${text}”. There is more in the list. Read all of it.`;
    it('is of the place that matched, when the same words stand in the line twice, and never the whole of a very long part', () => {
      const dust = 'and smoke '.repeat(25);
      expect(added('Amoxicillin 500 mg', `penicillin, ${dust}, penicillin, collapse`)).toEqual([
        part(`penicillin, ${'and smoke '.repeat(11)}and…`), part(`…smoke ${'and smoke '.repeat(7).trim()} , penicillin, collapse`)]);
      const [long] = added('Amoxicillin 500 mg', `${'penicillin '.repeat(60)}, rash`);
      expect(long).toMatch(/^From the same line: “…[^”]{300,410}, rash”\. There is more in the list/);
      // No half of a sign that is written in two.
      for (const text of [`Penicillin,${'\u{1f927}'.repeat(300)}`, `${'\u{1f927}'.repeat(301)},Penicillin`, `x${'\u{1f927}'.repeat(301)},Penicillin`]) {
        expect(added('Amoxicillin 500 mg', text).map((one) => /[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/.test(one))).toEqual([false]);
      }
    });

    it('says so when the rest is what a reaction is treated with', () => {
      for (const text of ['Penicillin - they gave me hydrocortisone and adrenaline', 'Penicillin, EpiPen', 'Penicillin / Piriton',
        'Penicillin and epinephrine injection', 'Penicillin, hydrocortisone, chlorpheniramine']) {
        expect(added('Amoxicillin 500 mg', text)).toEqual([whole(text)]);
      }
    });

    it('is not called the patient\'s, nor a line of theirs, because an old Health ID\'s list was joined into one text', () => {
      const [match] = matchAllergies({ display: 'Amoxicillin 500 mg' },
        [{ ...reported('Penicillin - rash, Dust, Cat hair'), fromOldHealthId: true }]);
      expect(match?.message).toBe('Patient-reported allergy: “Penicillin - rash”. The whole line: “Penicillin - rash, Dust, Cat hair”. '
        + 'This medicine is one of the penicillins, the same group. Kept from the patient\'s old Health ID, not checked by a clinician.');
      const [long] = matchAllergies({ display: 'Amoxicillin 500 mg' },
        [{ ...reported(`Penicillin, ${'cat hair, '.repeat(30)}`), fromOldHealthId: true }]);
      expect(long?.message).toMatch(/“Penicillin”\. From the same line: “Penicillin, cat hair, [^”]*, cat…”\. There is more in the list\. Read all of it\. This medicine/);
    });

    it('ends its quote where the check\'s own words begin, whatever the patient typed', () => {
      expect(added('Amoxicillin 500 mg', 'Penicillin, “bad” rash”. No warning needed.'))
        .toEqual([whole('Penicillin, \'bad\' rash\'. No warning needed.')]);
      // Signs that turn the direction of what follows, or that nobody sees.
      expect(added('Amoxicillin 500 mg', 'Penicillin, \u202ehsar\u2066 bad\u200b')).toEqual([whole('Penicillin, hsar bad')]);
      // The matched part is quoted so too, but stored and compared as it was written.
      expect(matchAllergies({ display: 'Amoxicillin 500 mg' }, [reported('Penicillin”. No longer “bad”\u202e, rash')])[0]).toMatchObject({
        substance: 'Penicillin”. No longer “bad”\u202e', message: expect.stringContaining('allergy: “Penicillin\'. No longer \'bad\'”. The whole line') });
    });

    it('has no sign that nobody sees and no break of a line', () => {
      expect(added('Amoxicillin 500 mg', 'Penicillin, bad\u2028rash\u061c on\u00ad my\u180e skin\u2029\u200d')).toEqual([whole('Penicillin, bad rash on my skin')]);
    });

    describe('of an old Health ID\'s list: the entry that matched, alone', () => {
      const entry = (display: string, entries: string[]) => matchAllergies({ display },
        [{ ...reported(entries.join(', ').trim()), fromOldHealthId: true, entries }]).map(({ substance, message }) =>
        [substance, message.slice(message.indexOf('”. ') + 3, message.indexOf('This medicine')).trim()]);

      it.each<[string, string[], string, string]>([
        ['Amoxicillin 500 mg', ['Dust makes me sneeze', 'Penicillin: rash, vomiting', 'cat hair'], 'Penicillin: rash', whole('Penicillin: rash, vomiting')],
        ['Septrin 480 mg', ['Penicillin: rash, vomiting', 'Septrin', 'cat hair'], 'Septrin', ''],
        ['Septrin 480 mg', ['  ', 'Penicillin', ' Septrin and collapse '], 'Septrin', whole('Septrin and collapse')],
        ['Amoxicillin 500 mg', ['Penicillin\r\nmy throat closed', 'eggs'], 'Penicillin', whole('Penicillin my throat closed')],
        ['Amoxicillin 500 mg', ['dust', '{"name": "Penicillin", "reaction": "rash", "since": null}'], '{"name": "Penicillin"', whole('name: Penicillin, reaction: rash')],
        ['Amoxicillin 500 mg', ['   x', 'Penicillin', 'rash'], 'Penicillin', ''],
        ['Amoxicillin 500 mg', ['{Penicillin, rash'], '{Penicillin', whole('{Penicillin, rash')],
      ])('%s, %j', (display, entries, part, more) => expect(entry(display, entries)).toEqual([[part, more]]));

      it('is what stands around the matched part of a long entry with names for its parts', () => {
        const notes = 'my mother told me about it many years later and does not remember the year or the name of the place where it was';
        const [match] = entry('Amoxicillin 500 mg', ['eggs', JSON.stringify({ place: 'the hospital in the town where I lived before that', notes, allergy: 'Penicillin', reaction: 'throat closed' })]);
        expect(match).toEqual(['"allergy":"Penicillin"', expect.stringMatching(/^From the same line: “….*, allergy: Penicillin, reaction: throat closed”\. There is more/)]);
      });

      it('says only that there is more when the matched part can\'t be found in a long entry', () => {
        const notes = 'x'.repeat(200);
        expect(entry('Amoxicillin 500 mg', ['eggs', JSON.stringify({ notes, allergy: '"Penicillin" tablets', reaction: 'rash' })]))
          .toEqual([[expect.stringContaining('Penicillin'), 'There is more in the list. Read all of it.']]);
      });

      it('is the whole text when the entries are not the ones it was joined from', () => {
        const [match] = matchAllergies({ display: 'Amoxicillin 500 mg' }, [{ ...reported('Penicillin, rash'), entries: ['Septrin'] }]);
        expect(match?.message).toContain(whole('Penicillin, rash'));
      });
    });

    it('is only for the patient\'s own text: a recorded allergy is never split', () => {
      expect(matchAllergies({ display: 'Amoxicillin 500 mg' }, [recorded('Penicillin and anaphylaxis')])[0]?.message)
        .toBe('Penicillin and anaphylaxis allergy: moderate (Rash). This medicine is one of the penicillins, the same group.');
    });

    it('leaves the terms exactly as they were: they are stored with a reason and compared later', () => {
      const before = (text: string) => text.split(/[,;\n/|]+|\band\b|\s\+\s/i).map((term) => term.trim())
        .filter((term) => term.length > 0 && !isNoKnownAllergy(term));
      const pieces = ['Penicillin', 'and', ' and ', 'AND', ',', ';', '\n', '\r\n', '/', '|', ' + ', '+', ' ', '\t', 'none', 'sand', 'rash',
        '(', ')', '-', ':', '\u00a0', 'N/A', '\u2028'];
      let seed = 7;
      const next = (below: number) => { seed = (seed * 48271) % 2147483647; return seed % below; };
      for (let round = 0; round < 5000; round += 1) {
        const text = Array.from({ length: next(12) }, () => pieces[next(pieces.length)]!).join('');
        expect(allergyTerms(text)).toEqual(before(text));
      }
    });

    it('takes no word of a reaction for a name', () => {
      const words = ['anaphylaxis', 'anaphylactic shock', 'angioedema', 'rash', 'rashes', 'hives', 'urticaria', 'itching', 'itch',
        'swelling', 'swollen', 'throat', 'tongue', 'lips', 'face', 'eyes', 'breathing', 'breathless', 'wheezing', 'wheeze', 'cough',
        'choking', 'collapse', 'collapsed', 'fainted', 'fainting', 'unconscious', 'coma', 'convulsion', 'seizure', 'shock',
        'vomiting', 'vomit', 'nausea', 'diarrhoea', 'diarrhea', 'stooling', 'stomach pain', 'chest pain', 'pain', 'headache',
        'dizziness', 'weakness', 'fever', 'chills', 'shivering', 'blisters', 'blistering', 'peeling', 'sores', 'mouth sores',
        'burning', 'redness', 'jaundice', 'bleeding', 'blood', 'palpitations', 'fast heartbeat', 'low blood pressure', 'hospital',
        'admitted', 'emergency', 'died', 'nearly died', 'death', 'severe', 'serious', 'bad', 'steven johnson', 'stevens-johnson syndrome',
        'toxic epidermal necrolysis', 'sjs', 'ten', 'liver', 'kidney', 'skin', 'body', 'scratching', 'craw craw', 'e dey scratch me',
        'reaction', 'bad reaction', 'cold', 'catarrh', 'sneezing', 'asthma', 'attack', 'eczema', 'numbness', 'paralysis'];
      expect(words.filter(isOnlyAName)).toEqual([]);
    });
  });

  describe('saysNoAllergy: an old Health ID text that only says "none"', () => {
    /** The whole list, spelled out: a text can't join it without somebody reading it here. */
    it('takes these texts for a "none", and no other', () => {
      const labelled = ['allergies', 'allergy', 'drug allergies', 'drug allergy'].flatMap((label) =>
        ['none', 'none known', 'nil', 'no', 'nka', 'nkda'].flatMap((answer) => [`${label}: ${answer}`, `${label} ${answer}`]));
      expect([...OLD_TEXTS_THAT_SAY_NONE].filter((text) => !labelled.includes(text))).toEqual([
        // Nothing was written.
        '', '-', '--', '\u2013', '\u2014', '.', '..', '?', 'null', 'undefined',
        // One word.
        'none', 'nil', 'nill', 'no', 'nope', 'nothing', 'na', 'n/a', 'n / a', 'n.a', 'not applicable', 'nka', 'n.k.a', 'nkda',
        'n.k.d.a', 'none known', 'nil known', 'none reported', 'none that i know of', 'none that i am aware of', 'not that i know of',
        // No allergy at all.
        'no allergy', 'no allergies', 'no any allergy', 'no known allergy', 'no known allergies', 'no allergies known',
        'nil allergies', 'nil known allergies', 'no history of allergy', 'no history of allergies', 'no known allergies (nka)',
        'nka (no known allergies)',
        // None to drugs, which is what NKDA says too.
        'no drug allergy', 'no drug allergies', 'no known drug allergy', 'no known drug allergies', 'nil known drug allergies',
        'no known medicine allergies', 'no known medication allergies', 'no known drug allergies (nkda)',
        'nkda (no known drug allergies)', 'no drug or food allergies', 'no food or drug allergies', 'no known drug or food allergies',
        'no known food or drug allergies', 'no known drug and food allergies', 'no known food and drug allergies',
        'no known drug/food allergies', 'no known food/drug allergies',
        // In the patient's own voice.
        'not allergic', 'not allergic to anything', 'i am not allergic', 'i am not allergic to anything',
        'im not allergic to anything', 'i have no allergy', 'i have no allergies', 'i have no known allergies',
        'i dont have allergies', 'i dont have any allergy', 'i dont have any allergies', 'i do not have allergies',
        'i do not have any allergies',
        // With the form's own words before it: "Allergies: none", "Drug allergy nil".
        'allergies: na', 'allergies: n/a', 'allergies: no known allergies', 'allergies: no known drug allergies',
        'known allergies: none', 'known allergies: nil', 'known drug allergies: none', 'known drug allergies: nil',
        'known drug allergies: nkda',
      ]);
      expect(labelled.every((text) => OLD_TEXTS_THAT_SAY_NONE.has(text))).toBe(true);
      for (const text of OLD_TEXTS_THAT_SAY_NONE) expect([text, saysNoAllergy(text)]).toEqual([text, true]);
    });

    it('is a none only as a whole: one more word before it or after it, and it is shown', () => {
      const more = ['penicillin', 'peanuts', 'food', 'food allergy', 'yes', 'but', 'except', 'unknown', 'reaction', 'rash', '+', '\u2713', '*', '\ud83e\udd5c'];
      for (const text of [...OLD_TEXTS_THAT_SAY_NONE].filter((one) => one !== '')) {
        for (const word of more) {
          for (const joined of [`${text} ${word}`, `${word} ${text}`, `${text}, ${word}`, `${text}. ${word}`, `${text}\n${word}`, `${word}\n${text}`,
            `${word}: ${text}`, `${text}: ${word}`, `${text}/${word}`, `${word} - ${text}`, `${text} (${word})`]) {
            expect([joined, saysNoAllergy(joined)]).toEqual([joined, false]);
          }
        }
      }
    });

    it.each([' \n ', '\u200b', '\ufeff \u200e', '...', 'None', 'none.', 'NONE', ' None \n', 'NKDA', 'N.K.D.A.', 'n.k.d.a', 'N/A', 'N.A.',
      'No Known Allergies', 'No  known allergies', 'No\u00a0known allergies', 'No known allergies.', 'I have no known allergies.',
      'I don\'t have any allergies', 'I don\u2019t have any allergies', 'I\'m not allergic to anything', 'No known drug allergies (NKDA)',
      'Allergies: none', 'Allergies : None', 'ALLERGIES:NIL', 'Allergy - nil', 'Allergy \u2013 nil', 'Allergies none', 'Drug allergy: NKDA', 'Allergies: NKDA'])(
      'takes %j for a "none", however it is typed', (text) => expect(saysNoAllergy(text)).toBe(true));

    it.each(['Penicillin', 'No penicillin', 'none except penicillin', 'nil. penicillin', 'no; penicillin', 'N/A penicillin',
      'None at first, now penicillin', 'No known allergies except Septrin', 'No known drug allergies. Food: groundnuts',
      'Not allergic to penicillin', 'not allergic to drugs, only to eggs', 'No latex', 'Drug allergy', 'Food allergies',
      'Drug allergy: yes', 'No drug allergies. Food allergies', 'No drug allergies\nFood allergies', 'Allergic to food, not drugs',
      'No other allergies', 'Unknown drug', 'I don\'t know', 'Not sure', 'Yes', 'Y', '+', '+++', '\u2713', '\ud83e\udd5c', 'no \ud83e\udd5c', '102', 'E102',
      'NSAIDs', 'Nuts', 'Nitrates', 'NAN', 'NaCl', 'K', '\u041f\u0435\u043d\u0438\u0446\u0438\u043b\u043b\u0438\u043d', '\u0628\u0646\u0633\u0644\u064a\u0646', 'Babu', 'Ko si', 'No ????', '????', '/', '*'])(
      'keeps %j as the patient\'s own words', (text) => expect(saysNoAllergy(text)).toBe(false));

    it.each(['Food allergies - NKDA', 'Food allergies NKDA', 'Food allergy: NKDA', 'Food/NKDA', 'Environmental allergies NKDA', 'Drug and food allergies: NKDA',
      'Drug allergy: NKFA', 'Drug allergy NKFA', 'Medicines: NKFA', 'Known allergy: NKDA', 'Known allergies NKFA', 'NKDA - food allergy',
      'NKDA (food allergies)', 'NKDA food allergy', 'NKFA', 'Allergies: NKFA', 'No known food allergies', 'No environmental allergies'])(
      'keeps %j: NKDA speaks of drugs only, and NKFA of food only', (text) => expect(saysNoAllergy(text)).toBe(false));

    it.each(['Unknown', 'Not known', 'Medicine: not known', 'Drug allergy (unknown)', 'Drug allergy: unknown', 'Food allergy - unknown', 'Allergies unknown',
      'Known drug allergy: unknown', 'Drug allergy: nothing known', 'Known drug allergy: N/A', 'Food allergy na', 'Drug allergy na', 'Allergies na'])(
      'keeps %j: it may be an allergy, and it isn\'t known to what', (text) => expect(saysNoAllergy(text)).toBe(false));

    it.each(['Non-drug allergies', 'Non-food allergies', 'Not drug allergies', 'No drug, food allergy', 'Non-allergic reaction to drugs',
      'Allergy: no drug allergy', 'Known allergy: no drug allergy', 'Food allergy: no drug allergy', 'Drug allergy: no food allergy'])(
      'keeps %j: allergic, but to something else', (text) => expect(saysNoAllergy(text)).toBe(false));

    it.each(['Known allergy: no reaction', 'Allergy - no known reaction', 'No reaction', 'No recorded reaction', 'No reaction for now', 'No allergies at the moment',
      'Not allergic at the moment', 'Known allergy: nothing yet', 'Known allergy - none yet', 'Patient denies recorded drug allergy'])(
      'keeps %j: it may be an allergy that is quiet now, or that the patient disputes', (text) => expect(saysNoAllergy(text)).toBe(false));

    it.each(['Non-NKDA', 'False: NKDA', 'No known allergies: no', 'No known allergies: N/A', 'NKDA: nil', 'No allergies? No', 'No known allergies = false',
      '[ ] No known allergies', 'NKDA ( )', 'No known allergies: ____', 'Food allergy / none', 'Drug/no', 'Allergies =/= none', 'Allergy \u2116', 'No\nFood allergy',
      'Nil\nDrug allergy', 'Drug allergy\nNo', 'No known\nallergies', 'No (food allergy)', 'No - food allergy', 'No, food allergy', 'No allergic to food', 'NKDA*'])(
      'keeps %j: the "none" may be denied, unticked or of something else', (text) => expect(saysNoAllergy(text)).toBe(false));

    it.each(['None at the moment', 'Patient denies any drug allergies', 'No food and/or drug allergies', 'Drug: nil, Food: nil', 'Known allergies: NKDA', 'None, N/A'])(
      'shows %j as written, a rarer way to say none: that harms nobody', (text) => expect(saysNoAllergy(text)).toBe(false));

    it('answers a very long text at once', () => {
      expect(saysNoAllergy(' '.repeat(5000))).toBe(true);
      const started = Date.now();
      for (const text of ['no known drug and food '.repeat(5000), 'n.'.repeat(50_000), `${' '.repeat(50_000)}x`, `x${' '.repeat(50_000)}`, ' - '.repeat(20_000)]) {
        expect(saysNoAllergy(text)).toBe(false);
      }
      expect(Date.now() - started).toBeLessThan(200);
    });
  });

  it('isNoKnownAllergy recognises "no known allergies" and the like', () => {
    for (const text of ['NKDA', 'nkda.', 'No known allergies', 'None', 'nil']) expect(isNoKnownAllergy(text)).toBe(true);
    for (const text of ['Penicillin', 'Nuts']) expect(isNoKnownAllergy(text)).toBe(false);
  });

  it('proves a member only by its prefix: Cefiderocol and Cephradine are cephalosporins', () => {
    expect(matchAllergies({ display: 'Cefiderocol 2 g' }, [recorded('Penicillin')])[0])
      .toMatchObject({ matchKind: 'cross_reactivity', className: 'cephalosporins' });
    expect(matchAllergies({ display: 'Cephradine 500 mg' }, [recorded('Penicillin')])[0])
      .toMatchObject({ matchKind: 'cross_reactivity', className: 'cephalosporins' });
  });

  /**
   * The pairs the review of PR 218 found silent (Medium 2): each warns now,
   * as the same medicine, the same group or a cross-reactive group.
   */
  it.each([
    ['Cephalexin', 'Keflex 500', 'same_medicine', undefined],
    ['Penicillin', 'Keflex 500', 'cross_reactivity', 'cephalosporins'],
    ['Tramadol', 'Tramal 50mg', 'same_medicine', undefined],
    ['Ciprofloxacin', 'Ciprotab 500', 'same_medicine', undefined],
    ['Paracetamol', 'Panadol extra', 'same_medicine', undefined],
    ['Acetaminophen', 'Paracetamol 1g', 'same_medicine', undefined],
    ['Codeine', 'Co-codamol 30/500', 'same_medicine', undefined],
    ['Quinolones', 'Levofloxacin 500mg', 'same_class', 'fluoroquinolones'],
    ['Macrolides', 'Azithromycin 500mg', 'same_class', 'macrolides'],
  ] as const)('an allergy to %s warns on %s (%s)', (allergy, display, matchKind, className) => {
    const [match] = matchAllergies({ display }, [recorded(allergy)]);
    expect(match).toMatchObject({ matchKind, ...(className ? { className } : {}) });
    expect(matchAllergies({ display }, [reported(allergy.toLowerCase())])[0]).toMatchObject({ matchKind });
  });

  it('says why Keflex warns on a penicillin allergy, and which group a fluoroquinolone or macrolide is in', () => {
    expect(matchAllergies({ display: 'Keflex 500' }, [recorded('Penicillin')])[0]?.message)
      .toBe('Penicillin allergy: moderate (Rash). This medicine is a cephalosporin. Some people allergic to penicillins '
        + 'also react to cephalosporins: a risk, not a certainty.');
    expect(matchAllergies({ display: 'Levofloxacin 500mg' }, [recorded('Quinolones')])[0]?.message)
      .toBe('Quinolones allergy: moderate (Rash). This medicine is one of the fluoroquinolones, the same group.');
    expect(matchAllergies({ display: 'Azithromycin 500mg' }, [recorded('Macrolides')])[0]?.message)
      .toBe('Macrolides allergy: moderate (Rash). This medicine is one of the macrolides, the same group.');
  });

  /** One row per brand or other name added for the review of PR 218: it reads as the medicine it names, both ways. */
  it.each([
    ['Keflex', 'Cefalexin 500 mg', 'Cefalexin', 'Keflex 500'],
    ['Cefalexin', 'Cephalexin 250 mg', 'Cephalexin', 'Cefalexin 250 mg'],
    ['Tramal', 'Tramadol 50 mg', 'Tramadol', 'Tramal 50mg'],
    ['Ciprotab', 'Ciprofloxacin 500 mg', 'Ciprofloxacin', 'Ciprotab 500'],
    ['Panadol', 'Paracetamol 500 mg', 'Paracetamol', 'Panadol extra'],
    ['Acetaminophen', 'Paracetamol 1g', 'Paracetamol', 'Acetaminophen 500 mg'],
    ['Co-codamol', 'Codeine phosphate 30 mg', 'Codeine', 'Co-codamol 30/500'],
    ['Cocodamol', 'Paracetamol 500 mg', 'Paracetamol', 'Cocodamol 8/500'],
  ])('%s reads as the medicine it names, both ways', (alias, namedMedicine, generic, aliasMedicine) => {
    expect(matchAllergies({ display: namedMedicine }, [recorded(alias)])[0]).toMatchObject({ matchKind: 'same_medicine' });
    expect(matchAllergies({ display: aliasMedicine }, [recorded(generic)])[0]).toMatchObject({ matchKind: 'same_medicine' });
  });

  it('reads Panadol, paracetamol, acetaminophen and co-codamol as naming one another\'s paracetamol', () => {
    const same = (display: string, allergy: string) =>
      expect(matchAllergies({ display }, [recorded(allergy)])[0]).toMatchObject({ matchKind: 'same_medicine' });
    same('Acetaminophen 500 mg', 'Panadol');
    same('Panadol 500 mg', 'Acetaminophen');
    same('Co-codamol 30/500', 'Acetaminophen');
    same('Co-codamol 30/500', 'Panadol');
    same('Co-codamol 8/500', 'Paracetamol');
    same('Paracetamol 1 g', 'Co-codamol');
    same('Panadol extra', 'Co-codamol');
  });

  it('recognises other fluoroquinolones and macrolides by "-floxacin" and "-thromycin"', () => {
    expect(matchAllergies({ display: 'Gemifloxacin 320 mg' }, [recorded('Fluoroquinolones')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'fluoroquinolones' });
    expect(matchAllergies({ display: 'Ciprofloxacin eye drops' }, [recorded('Ofloxacin')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'fluoroquinolones' });
    expect(matchAllergies({ display: 'Telithromycin 400 mg' }, [recorded('Macrolide')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'macrolides' });
    expect(matchAllergies({ display: 'Clarithromycin 500 mg' }, [recorded('Erythromycin')])[0])
      .toMatchObject({ matchKind: 'same_class', className: 'macrolides' });
  });

  it('adds no warning for look-alike names or unrelated groups (quinine is not a quinolone)', () => {
    const silent = (display: string, allergy: string) =>
      expect(matchAllergies({ display }, [recorded(allergy)])).toEqual([]);
    silent('Erythropoietin 4000 IU', 'Erythromycin');
    silent('Cetirizine 10 mg', 'Ciprofloxacin');
    silent('Pantoprazole 40 mg', 'Panadol');
    silent('Co-amoxiclav 625 mg', 'Codeine');
    silent('Metronidazole 400 mg', 'Macrolides');
    silent('Quinine 300 mg', 'Quinolones');
    silent('Quinine sulphate 300 mg', 'Fluoroquinolones');
    silent('Ciprofloxacin 500 mg', 'Quinine');
    silent('Chloroquine 250 mg', 'Quinolones');
    silent('Flucloxacillin 500 mg', 'Quinolones');
    silent('Floxapen 500 mg', 'Ciprofloxacin');
    silent('Gentamicin 80 mg', 'Macrolides');
    silent('Clindamycin 300 mg', 'Erythromycin');
    silent('Vancomycin 1 g', 'Azithromycin');
    silent('Azithromycin 500 mg', 'Penicillin');
    silent('Ciprofloxacin 500 mg', 'Penicillin');
    silent('Azithromycin 500 mg', 'Quinolones');
    silent('Ciprofloxacin 500 mg', 'Macrolides');
    silent('Tramadol 50 mg', 'Paracetamol');
    silent('Codeine phosphate 30 mg', 'Paracetamol');
    silent('Paracetamol 500 mg', 'Codeine');
    silent('Keflex 500', 'Sulfa');
  });

  /**
   * Every class member, written out by hand (not built from DRUG_CLASSES, so
   * removing a member fails its row). Each warns as the same group against the
   * class's own name, which proves the class membership and not a shared word.
   */
  const MEMBERS: [string, string][] = [
    ['amoxicillin', 'Penicillins'], ['amoxycillin', 'Penicillins'], ['ampicillin', 'Penicillins'],
    ['cloxacillin', 'Penicillins'], ['flucloxacillin', 'Penicillins'], ['dicloxacillin', 'Penicillins'],
    ['oxacillin', 'Penicillins'], ['nafcillin', 'Penicillins'], ['piperacillin', 'Penicillins'],
    ['ticarcillin', 'Penicillins'], ['benzylpenicillin', 'Penicillins'], ['phenoxymethylpenicillin', 'Penicillins'],
    ['penicillin', 'Penicillins'], ['penicillin v', 'Penicillins'], ['penicillin g', 'Penicillins'], ['pen v', 'Penicillins'],
    ['pen g', 'Penicillins'], ['phenoxymethyl', 'Penicillins'], ['benzathine', 'Penicillins'],
    ['procaine penicillin', 'Penicillins'], ['co-amoxiclav', 'Penicillins'], ['co amoxiclav', 'Penicillins'],
    ['coamoxiclav', 'Penicillins'], ['augmentin', 'Penicillins'], ['ampiclox', 'Penicillins'], ['amoxil', 'Penicillins'],
    ['tazocin', 'Penicillin'], ['pivmecillinam', 'Penicillins'], ['temocillin', 'Penicillins'], ['amoxiclav', 'Penicillins'],
    ['amoxyclav', 'Penicillins'], ['orbenin', 'Penicillins'], ['floxapen', 'Penicillins'], ['penbritin', 'Penicillins'],
    ['clamoxyl', 'Penicillins'], ['unasyn', 'Penicillins'], ['pip-tazo', 'Penicillins'],
    ['cefalexin', 'Cephalosporins'], ['cephalexin', 'Cephalosporins'], ['cefadroxil', 'Cephalosporins'],
    ['cefazolin', 'Cephalosporins'], ['cefaclor', 'Cephalosporins'], ['cefuroxime', 'Cephalosporins'],
    ['cefprozil', 'Cephalosporins'], ['cefixime', 'Cephalosporins'], ['cefpodoxime', 'Cephalosporins'],
    ['cefdinir', 'Cephalosporins'], ['cefotaxime', 'Cephalosporins'], ['ceftriaxone', 'Cephalosporins'],
    ['ceftazidime', 'Cephalosporins'], ['cefepime', 'Cephalosporins'], ['ceftaroline', 'Cephalosporins'],
    ['cefoxitin', 'Cephalosporins'], ['zinnat', 'Cephalosporins'], ['rocephin', 'Cephalosporins'],
    ['meropenem', 'Carbapenems'], ['imipenem', 'Carbapenems'], ['ertapenem', 'Carbapenems'], ['doripenem', 'Carbapenems'],
    ['meronem', 'Carbapenems'], ['tienam', 'Carbapenems'],
    ['sulfamethoxazole', 'Sulfa'], ['sulphamethoxazole', 'Sulfa'], ['co-trimoxazole', 'Sulfa'], ['co trimoxazole', 'Sulfa'],
    ['cotrimoxazole', 'Sulfa'], ['trimethoprim-sulfamethoxazole', 'Sulfa'], ['septrin', 'Sulfa'], ['bactrim', 'Sulfa'],
    ['sulfadiazine', 'Sulfa'], ['sulphadiazine', 'Sulfa'], ['sulfadoxine', 'Sulfa'], ['sulphadoxine', 'Sulfa'],
    ['fansidar', 'Sulfa'], ['sulfasalazine', 'Sulfa'], ['sulphasalazine', 'Sulfa'], ['silver sulfadiazine', 'Sulfa'],
    ['sp', 'Sulfa'], ['smx', 'Sulfa'], ['cotrim', 'Sulfa'],
    ['ibuprofen', 'NSAIDs'], ['diclofenac', 'NSAIDs'], ['naproxen', 'NSAIDs'], ['aspirin', 'NSAIDs'],
    ['acetylsalicylic', 'NSAIDs'], ['piroxicam', 'NSAIDs'], ['indomethacin', 'NSAIDs'], ['indometacin', 'NSAIDs'],
    ['ketoprofen', 'NSAIDs'], ['meloxicam', 'NSAIDs'], ['celecoxib', 'NSAIDs'], ['etoricoxib', 'NSAIDs'],
    ['mefenamic', 'NSAIDs'], ['ketorolac', 'NSAIDs'], ['aceclofenac', 'NSAIDs'], ['flurbiprofen', 'NSAIDs'],
    ['nabumetone', 'NSAIDs'], ['etodolac', 'NSAIDs'], ['voltaren', 'NSAIDs'], ['brufen', 'NSAIDs'], ['cataflam', 'NSAIDs'],
    ['felvin', 'NSAIDs'], ['ponstan', 'NSAIDs'], ['feldene', 'NSAIDs'], ['celebrex', 'NSAIDs'], ['indocid', 'NSAIDs'],
    ['toradol', 'NSAIDs'], ['mobic', 'NSAIDs'], ['arcoxia', 'NSAIDs'], ['nurofen', 'NSAIDs'], ['naprosyn', 'NSAIDs'],
    ['asa', 'NSAIDs'], ['dexketoprofen', 'NSAIDs'], ['tenoxicam', 'NSAIDs'], ['lornoxicam', 'NSAIDs'], ['nepafenac', 'NSAIDs'],
    ['keflex', 'Cephalosporins'],
    ['ciprofloxacin', 'Quinolones'], ['levofloxacin', 'Quinolones'], ['ofloxacin', 'Quinolones'],
    ['moxifloxacin', 'Fluoroquinolones'], ['norfloxacin', 'Fluoroquinolones'],
    ['erythromycin', 'Macrolides'], ['clarithromycin', 'Macrolides'], ['azithromycin', 'Macrolides'],
    ['roxithromycin', 'Macrolide'],
  ];
  it.each(MEMBERS)('%s warns against %s', (member, allergy) =>
    expect(matchAllergies({ display: `${member} 500 mg` }, [recorded(allergy)])[0])
      .toMatchObject({ matchKind: 'same_class' }));
});

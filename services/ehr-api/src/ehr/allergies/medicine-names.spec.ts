import { matchAllergies, near, normalizeMedicineText, type AllergyForCheck, type AllergyMatchKind } from './allergy-match';
import { TWO_NAMES } from './medicine-names';

const recorded = (substance: string): AllergyForCheck =>
  ({ source: 'recorded', id: '123e4567-e89b-42d3-a456-426614174010', substance, reaction: 'Rash', severity: 'moderate' });
const reported = (text: string): AllergyForCheck => ({ source: 'patient_reported', substance: text });
const kind = (display: string, allergy: string): AllergyMatchKind | undefined =>
  matchAllergies({ display }, [recorded(allergy)])[0]?.matchKind;

describe('medicines with two official names', () => {
  const pairs = TWO_NAMES.flatMap((names) => names.flatMap((name) => names.filter((other) => other !== name)
    .map((other): [string, string] => [name, other])));

  it.each(pairs)('%s warns against an allergy to %s, whoever wrote it', (medicine, allergy) => {
    expect(kind(`${medicine.toUpperCase()} 5 mg`, allergy)).toBe('same_medicine');
    expect(matchAllergies({ display: `${medicine} 5 mg` }, [reported(`dust, ${allergy}`)])[0])
      .toMatchObject({ matchKind: 'same_medicine', substance: allergy });
  });

  it('has every name once, in the check\'s own spelling, and none the check\'s own lists hold for the same medicine', () => {
    const names = TWO_NAMES.flat();
    expect(names.filter((name) => normalizeMedicineText(name).trim() !== name)).toEqual([]);
    expect(names.filter((name, index) => names.indexOf(name) !== index)).toEqual([]);
    const firsts = TWO_NAMES.map(([first]) => first);
    expect(firsts).not.toEqual(expect.arrayContaining(['paracetamol']));
    // Two rows never hold names the check would take for a misspelling of each other.
    const alike = TWO_NAMES.flatMap((row, index) => TWO_NAMES.slice(index + 1).flatMap((other) => row.flatMap((a) =>
      other.filter((b) => !a.includes(' ') && !b.includes(' ') && near(a, b)).map((b) => `${a} / ${b}`))));
    expect(alike).toEqual([]);
  });

  it('reads the second name inside a longer text, on both sides', () => {
    expect(kind('Lignocaine 2% with adrenaline 1:80,000', 'Epinephrine')).toBe('same_medicine');
    expect(kind('Lidocaine 2% + epinephrine', 'adrenaline (palpitations)')).toBe('same_medicine');
    expect(kind('Furosemide 40 mg tablets', 'Frusemide tabs')).toBe('same_medicine');
    expect(kind('Phytonadione 10 mg injection', 'Vitamin K')).toBe('same_medicine');
    expect(kind('Crystalline penicillin 5 MU', 'Benzylpenicillin')).toBe('same_medicine');
    // A misspelling of the second name is still found on the first.
    expect(kind('Chlorphenamine 4 mg', 'Chlorpheniramin')).toBe('same_medicine');
    expect(kind('Chlorpheniramin 4 mg', 'Chlorphenamine')).toBe('same_medicine');
  });

  it('never takes another medicine for the second name', () => {
    for (const [medicine, allergy] of [
      ['Prednisolone 5 mg', 'Prednisone'], ['Aminophylline 100 mg', 'Theophylline'], ['Quinidine 200 mg', 'Quinine'],
      ['Noradrenaline 4 mg', 'Adrenaline'], ['Norepinephrine 4 mg', 'Epinephrine'], ['Ephedrine 30 mg', 'Epinephrine'],
      ['Cortisone 25 mg', 'Hydrocortisone'], ['Folic acid 5 mg', 'Leucovorin'], ['Vitamin D3 1000 IU', 'Vitamin K'],
      ['Vitamin C 100 mg', 'Vitamin B1'], ['Sulfasalazine 500 mg', 'Aspirin'], ['Mebendazole 100 mg', 'Methimazole'],
      ['Hyoscyamine 0.125 mg', 'Hyoscine'], ['Liothyronine 25 mcg', 'Thyroxine'], ['Esomeprazole 20 mg', 'Omeprazole'],
    ] as const) {
      expect([medicine, allergy, kind(medicine, allergy)]).toEqual([medicine, allergy, undefined]);
    }
    // Two penicillins stay two penicillins: a second name of more than one word is read, never added.
    expect(kind('Benzylpenicillin 1 MU', 'Penicillin V')).toBe('same_class');
    expect(kind('Phenoxymethylpenicillin 250 mg', 'Penicillin G')).toBe('same_class');
  });
});

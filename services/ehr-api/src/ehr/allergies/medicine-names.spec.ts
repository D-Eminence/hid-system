import { createHash } from 'node:crypto';
import { ALIASES, DRUG_CLASSES, matchAllergies, near, normalizeMedicineText, type AllergyForCheck, type AllergyMatchKind } from './allergy-match';
import { KNOWN_BRAND_PAGES, KNOWN_BRAND_SOURCES, KNOWN_BRANDS } from './known-brands';
import { BRANDS, HOLDS_OR_BECOMES, MAKERS, MAKERS_THAT_ARE_WORDS, MISSPELLINGS, SHORT_NAMES, TWO_NAMES } from './medicine-names';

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
    expect(names.filter((name) => name in ALIASES && name !== 'phytomenadione')).toEqual([]);
    // Two rows never hold names the check would take for a misspelling of each other.
    const alike = TWO_NAMES.flatMap((row, index) => TWO_NAMES.slice(index + 1).flatMap((other) => row.flatMap((a) =>
      other.filter((b) => !a.includes(' ') && !b.includes(' ') && near(a, b)).map((b) => `${a} / ${b}`))));
    expect(alike).toEqual([]);
    // Nor one it would take for a misspelling of another medicine in its own lists.
    const listed = new Set([...Object.keys(ALIASES), ...DRUG_CLASSES.flatMap((drugClass) => drugClass.members)]
      .map((name) => normalizeMedicineText(name).trim()));
    expect(TWO_NAMES.flatMap((row) => row.flatMap((a) => [...listed]
      .filter((b) => !a.includes(' ') && !row.includes(b) && near(a, b)).map((b) => `${a} / ${b}`)))).toEqual([]);
  });

  it('reads a strength written against the name, on both sides', () => {
    for (const [medicine, allergy] of [
      ['Paracetamol500mg', 'Paracetamol'], ['Paracetamol500mg', 'Panadol'], ['Augmentin625', 'Amoxicillin'],
      ['Emzoclav625', 'Amoxicillin'], ['Tegretol200mg tabs', 'Carbamazepine'], ['Zithromax250', 'Azithromycin'],
      ['Olfen 75mg', 'Lidocaine'], ['Frusemide40mg', 'Furosemide'],
    ] as const) {
      expect([medicine, kind(medicine, allergy)]).toEqual([medicine, 'same_medicine']);
      expect([medicine, kind(`${allergy} 5 mg`, medicine)]).toEqual([medicine, 'same_medicine']);
    }
    // The words stored with a prescriber's reason stay as they were written.
    expect(normalizeMedicineText('Amoxil500')).toBe(' amoxil500 ');
    // A strength is never what two texts have in common.
    expect(kind('Paracetamol500mg', 'Amoxil500mg')).toBeUndefined();
  });

  it('never matches on "methyl" or "vitamin" alone', () => {
    expect(kind('Methyldopa 250 mg', 'Methyl dopa')).toBe('same_medicine');
    expect(kind('Aldomet 250 mg', 'Methyl dopa')).toBe('same_medicine');
    expect(kind('Methylprednisolone 4 mg', 'Methyl prednisolone')).toBe('same_medicine');
    expect(kind('Methyl salicylate ointment', 'Methylsalicylate')).toBe('same_medicine');
    expect(kind('Vitamin A 200,000 IU', 'Allergic to vitamin A')).toBe('same_medicine');
    expect(kind('Retinol 200,000 IU', 'Vitamin A')).toBe('same_medicine');
    for (const [medicine, allergy] of [
      ['Salonpas', 'Methyl dopa'], ['Lofnac gel', 'Methyl prednisolone'], ['Methyl salicylate ointment', 'Methyl dopa'],
      ['Phytonadione 10 mg', 'Vitamin A'], ['Vitamin C 100 mg', 'Vitamin A'], ['Vitamin A 200,000 IU', 'Vitamin C'],
    ] as const) {
      expect([medicine, allergy, kind(medicine, allergy)]).toEqual([medicine, allergy, undefined]);
    }
  });

  it('reads the second name inside a longer text, on both sides', () => {
    expect(kind('Lignocaine 2% with adrenaline 1:80,000', 'Epinephrine')).toBe('same_medicine');
    expect(kind('Lidocaine 2% + epinephrine', 'adrenaline (palpitations)')).toBe('same_medicine');
    expect(kind('Furosemide 40 mg tablets', 'Frusemide tabs')).toBe('same_medicine');
    expect(kind('Phytonadione 10 mg injection', 'Vitamin K')).toBe('same_medicine');
    expect(kind('Crystalline penicillin 5 MU', 'Benzylpenicillin')).toBe('same_medicine');
    expect(kind('Benzylpenicillin 1 MU', 'Crystalline pen')).toBe('same_medicine');
    expect(kind('Ampicillin 500 mg', 'Cryst. pen')).toBe('same_class');
    expect(kind('Hydroxocobalamin 1 mg', 'Vitamin K')).toBeUndefined();
    expect(kind('Cyanocobalamin 1 mg', 'Vitamin B12')).toBe('same_medicine');
    // A misspelling of the second name is still found on the first.
    expect(kind('Chlorphenamine 4 mg', 'Chlorpheniramin')).toBe('same_medicine');
    expect(kind('Chlorpheniramin 4 mg', 'Chlorphenamine')).toBe('same_medicine');
    expect(kind('Augmentin 625 mg', 'Clavulanat')).toBe('same_medicine');
  });

  it('never takes another medicine for the second name', () => {
    for (const [medicine, allergy] of [
      ['Prednisolone 5 mg', 'Hydrocortisone'], ['Quinidine 200 mg', 'Quinine'],
      ['Noradrenaline 4 mg', 'Adrenaline'], ['Norepinephrine 4 mg', 'Epinephrine'], ['Ephedrine 30 mg', 'Epinephrine'],
      ['Cortisone 25 mg', 'Hydrocortisone'], ['Folic acid 5 mg', 'Leucovorin'], ['Vitamin D3 1000 IU', 'Vitamin K'],
      ['Vitamin C 100 mg', 'Vitamin B1'], ['Mebendazole 100 mg', 'Methimazole'],
      ['Hyoscyamine 0.125 mg', 'Hyoscine'], ['Liothyronine 25 mcg', 'Thyroxine'], ['Esomeprazole 20 mg', 'Lansoprazole'],
    ] as const) {
      expect([medicine, allergy, kind(medicine, allergy)]).toEqual([medicine, allergy, undefined]);
    }
    // One word of a longer name is not that name.
    expect(kind('Menopausal gonadotropin 75 IU', 'Menotropin')).toBe('same_medicine');
    expect(kind('Chorionic gonadotropin 5000 IU', 'Menotropin')).toBeUndefined();
    // Two penicillins stay two penicillins: a second name of more than one word is read, never added.
    expect(kind('Benzylpenicillin 1 MU', 'Penicillin V')).toBe('same_class');
    expect(kind('Phenoxymethylpenicillin 250 mg', 'Penicillin G')).toBe('same_class');
    expect(kind('Cloxacillin 500 mg', 'Flucloxacillin')).toBe('same_class');
    expect(kind('Flucloxacillin 500 mg', 'Cloxacillin')).toBe('same_class');
  });
});

describe('medicines that hold or become another', () => {
  it.each(HOLDS_OR_BECOMES.map(([medicine, other]): [string, string] => [medicine, other]))('%s and %s warn on each other', (medicine, other) => {
    expect([kind(`${medicine} 5 mg`, other), kind(`${other} 5 mg`, medicine)]).toEqual(['same_medicine', 'same_medicine']);
    expect(matchAllergies({ display: `${other} 5 mg` }, [reported(`eggs, ${medicine}`)])[0]).toMatchObject({ substance: medicine });
  });

  it('has every medicine once, in the check\'s own spelling and under its first name', () => {
    const medicines = HOLDS_OR_BECOMES.map(([medicine]) => medicine);
    expect(new Set(medicines).size).toBe(medicines.length);
    expect(HOLDS_OR_BECOMES.flat().filter((name) => normalizeMedicineText(name).trim() !== name)).toEqual([]);
    const second = new Set(TWO_NAMES.flatMap(([, ...others]) => others));
    expect(HOLDS_OR_BECOMES.flat().filter((name) => second.has(name) || name in ALIASES)).toEqual([]);
  });

  it('reads them from a brand and from a second name too', () => {
    expect(kind('Xyzal 5 mg', 'Cetirizine')).toBe('same_medicine');
    expect(kind('Hydroxocobalamin 1 mg', 'Vitamin B12')).toBe('same_medicine');
    expect(kind('Methimazole 5 mg', 'Carbimazole')).toBe('same_medicine');
    expect(kind('Levalbuterol inhaler', 'Ventolin')).toBe('same_medicine');
    // Two medicines that become the same one are the same to the patient; two that are only alike are not.
    expect(kind('Prednisone 5 mg', 'Methylprednisolone')).toBeUndefined();
    expect(kind('Theophylline 200 mg', 'Caffeine')).toBeUndefined();
    // What the labels of the second medicine say, by the names people use.
    expect(kind('Atarax 25 mg', 'Zyrtec')).toBe('same_medicine');
    expect(kind('Mysoline 250 mg', 'Phenobarbitone')).toBe('same_medicine');
    expect(kind('Lansoprazole 30 mg', 'Dexlansoprazole')).toBe('same_medicine');
    expect(kind('Famvir 250 mg', 'Penciclovir')).toBe('same_medicine');
  });
});

describe('short names and misspellings', () => {
  const written = [...SHORT_NAMES, ...MISSPELLINGS].map(([name, medicines]): [string, string] => [name, medicines]);

  it.each(written)('%s is read as %s, on both sides and in the patient\'s own text', (name, medicines) => {
    for (const medicine of medicines.split(' + ')) {
      expect([kind(`${name.toUpperCase()} 100 mg`, medicine), kind(`${medicine} 100 mg`, `${name}: rash`)]).toEqual(['same_medicine', 'same_medicine']);
      expect(matchAllergies({ display: `${medicine} 100 mg` }, [reported(`dust, ${name}`)])[0]).toMatchObject({ matchKind: 'same_medicine', substance: name });
    }
    expect(kind(name, name)).toBe('same_medicine');
  });

  it.each([
    ['Aspirin 75 mg', 'Asprin'], ['Ibuprofen 400 mg', 'Asprin'], ['Brufen 400 mg', 'Ibrufen'], ['Septrin 960 mg', 'Septrim'], ['Septrin 960 mg', 'Bactrin'],
    ['Septrin 960 mg', 'Sulpher drugs'], ['Septrin 960 mg', 'Co-trim'], ['Fansidar', 'Fansida'], ['Maldox', 'Septrim'], ['Amoxil 500 mg', 'Amplicox'],
    ['Metronidazole 400 mg', 'Flagil'], ['Panadol 500 mg', 'Panadole'], ['Lignocaine 2%', 'Xylocain'],
    ['3TC tablet', '3TC'], ['Lamivudine 150 mg', '3TC'], ['TDF/3TC/DTG', 'Lamivudine'], ['TDF/3TC/DTG', 'Dolutegravir'], ['Tenofovir 300 mg', 'TDF'],
    ['Retrovir', 'AZT'], ['Truvada', 'FTC'], ['Tivicay 50 mg', 'TLD'], ['5FU injection', '5-FU'], ['Fluorouracil 500 mg', '5FU'],
    ['Amoxicillin 500 mg', 'PPF'], ['Septrin 960 mg', 'M&B 693'], ['Vitamin K 10 mg', 'Vit K'],
  ])('%s warns against "%s"', (medicine, allergy) => {
    expect(kind(medicine, allergy)).toBeDefined();
    expect(matchAllergies({ display: medicine }, [reported(`${allergy} - rash`)])).toHaveLength(1);
  });

  it('has each of them once, in the check\'s own spelling and for medicines the tables have, and none that another list has', () => {
    const names = written.map(([name]) => name);
    expect(new Set(names).size).toBe(names.length);
    expect(names.filter((name) => normalizeMedicineText(name).trim() !== name)).toEqual([]);
    const medicines = new Set([...KNOWN_MEDICINES, ...KNOWN_BRANDS.flatMap(([, held]) => held.split(' + ')), 'fluorouracil', 'sulfur']);
    expect(written.flatMap(([, held]) => held.split(' + ')).filter((medicine) => !medicines.has(medicine))).toEqual([]);
    const others = new Set([...Object.keys(ALIASES), ...TWO_NAMES.flat(), ...HOLDS_OR_BECOMES.flat(), ...[...BRANDS, ...KNOWN_BRANDS].flatMap(([brand, held]) => [brand, ...held.split(' + ')]),
      ...DRUG_CLASSES.flatMap((drugClass) => [...drugClass.classWords, ...drugClass.members])].map((name) => normalizeMedicineText(name).trim()));
    expect(names.filter((name) => others.has(name) || (ORDINARY_WORDS.includes(name) || ALL_MAKERS.includes(name)))).toEqual([]);
    expect(SHORT_NAMES.filter(([, , source]) => !(source.split(' ')[0]! in KNOWN_BRAND_SOURCES))).toEqual([]);
  });

  it('has no misspelling that is one letter from another medicine\'s name, but for "cotrimazole", which warns on both', () => {
    const contents = new Map<string, string>([...Object.entries(ALIASES), ...[...BRANDS, ...KNOWN_BRANDS].map(([brand, held]): [string, string] => [brand, held])]);
    for (const name of [...contents.values()].flatMap((held) => held.split(' + '))) if (!contents.has(name)) contents.set(name, name);
    for (const name of [...TWO_NAMES.flat(), ...DRUG_CLASSES.flatMap((drugClass) => [...drugClass.classWords, ...drugClass.members])]) if (!contents.has(name)) contents.set(name, name);
    const oneLetter = (a: string, b: string) => {
      if (Math.abs(a.length - b.length) > 1) return false;
      const [short, long] = a.length <= b.length ? [a, b] : [b, a];
      let at = 0;
      while (at < short.length && short[at] === long[at]) at += 1;
      return short.slice(short.length === long.length ? at + 1 : at) === long.slice(at + 1);
    };
    const alike = MISSPELLINGS.flatMap(([name, held]) => [...contents].filter(([other]) => oneLetter(name, other) && !kind(held, contents.get(other)!))
      .map(([other]) => `${name} / ${other}`));
    // Quixin is an eye drop abroad: levofloxacin.
    expect(alike).toEqual(['cotrimazole / clotrimazole', 'quinin / quixin']);
    expect([kind('Clotrimazole cream', 'Cotrimazole'), kind('Septrin 960 mg', 'Cotrimazole')]).toEqual(['same_medicine', 'same_medicine']);
  });

  it('leaves out short names that mean more than one thing, and a maker\'s name alone', () => {
    for (const [medicine, allergy] of [['Isoniazid 300 mg', 'INH'], ['Ceftriaxone 1 g', 'CTX'], ['Coartem', 'AL'], ['Sulfapyridine 500 mg', 'M&B'],
      ['Vitamin C 100 mg', 'Vit'], ['Vitamin C 100 mg', 'Vit K']] as const) {
      expect([medicine, allergy, kind(medicine, allergy)]).toEqual([medicine, allergy, undefined]);
    }
  });
});

/** Every medicine a brand may stand for, as the check writes it. A new one is added here on purpose, never by a slip of the pen. */
const KNOWN_MEDICINES = `
  abacavir, aceclofenac, adapalene, adrenaline, albendazole, alfuzosin, amikacin, amlodipine, amodiaquine, amoxicillin,
  amphotericin, ampicillin, antazoline, aripiprazole, arteether, artemether, artemisinin, arterolane, artesunate, aspirin,
  atazanavir, atorvastatin, atovaquone, avibactam, azithromycin, bacitracin, beclometasone, bedaquiline, benzathine
  benzylpenicillin, benzylpenicillin, betamethasone, bilastine, bisacodyl, bismuth, bisoprolol, bromhexine, budesonide,
  cabotegravir, caffeine, capsaicin, captopril, carbamazepine, carbocisteine, cefadroxil, cefalexin, cefdinir, cefepime,
  cefixime, cefoperazone, cefotaxime, cefpodoxime, ceftaroline, ceftazidime, ceftriaxone, cefuroxime, celecoxib,
  cetalkonium, cetirizine, cetrimide, chloramphenicol, chlorhexidine, chloroquine, chlorphenamine, chlorpromazine, chlorpropamide,
  chlorzoxazone, choline salicylate, cilastatin, ciprofloxacin, clarithromycin, clavulanic, clindamycin, clioquinol,
  clobetasol, clopidogrel, clotrimazole, cloxacillin, clozapine, codeine, cyproheptadine, dapagliflozin, darunavir,
  dexamethasone, dexketoprofen, dextromethorphan, diclofenac, dicycloverine, dihydroartemisinin, dimetindene,
  diphenhydramine, dolutegravir, domperidone, doxycycline, doxylamine, econazole, efavirenz, empagliflozin, emtricitabine,
  enalapril, ephedrine, erythromycin, esomeprazole, etoricoxib, etravirine, fenpiverinium, fexofenadine, flucloxacillin,
  fluconazole, fludrocortisone, fluorometholone, fluphenazine, flurbiprofen, fluticasone, formoterol, fosfomycin,
  framycetin, furazolidone, fusidic, gabapentin, gemifloxacin, gentamicin, glibenclamide, gliclazide, glimepiride,
  glipizide, gramicidin, griseofulvin, guaifenesin, hydrochlorothiazide, hydrocortisone, hydroxychloroquine, ibuprofen,
  ichthammol, imipenem, indapamide, indometacin, insulin, isoniazid, itraconazole, ketoconazole, ketoprofen, ketorolac,
  ketotifen, lactobacillus, lamivudine, lansoprazole, levetiracetam, levocetirizine, levofloxacin, levonorgestrel,
  lidocaine, linagliptin, lincomycin, lisinopril, loperamide, lopinavir, loratadine, lornoxicam, lumefantrine, meclozine,
  medroxyprogesterone, mefenamic, mefloquine, meloxicam, mepacrine, meropenem, mesterolone, metformin, methocarbamol, methyl
  salicylate, methyldopa, methylprednisolone, metoprolol, metronidazole, miconazole, misoprostol, mometasone, montelukast,
  moxifloxacin, mupirocin, naphazoline, naproxen, neomycin, nepafenac, nevirapine, nifedipine, nitrofurantoin, norfloxacin,
  nystatin, ofloxacin, olanzapine, olopatadine, omeprazole, ondansetron, ornidazole, orphenadrine, oxetacaine, oxomemazine,
  oxytetracycline, paliperidone, paracetamol, pefloxacin, pentazocine, perindopril, phenobarbital, phenoxymethylpenicillin,
  phenylephrine, phenytoin, pioglitazone, piperacillin, piperaquine, piroxicam, pitofenone, pizotifen, polymyxin, povidone
  iodine, prednisolone, prednisone, pregabalin, procaine benzylpenicillin, proguanil, promethazine, propofol,
  proxymetacaine, pseudoephedrine, pyrimethamine, pyrithione, pyronaridine, quetiapine, quinine, rabeprazole, ramipril,
  rifampicin, rilpivirine, risperidone, ritonavir, roxithromycin, salbutamol, salicylate, salicylic, salmeterol,
  saxagliptin, secnidazole, serratiopeptidase, sitagliptin, sparfloxacin, streptomycin, sucralfate, sulbactam, sulfadiazine,
  sulfadoxine, sulfamerazine, sulfamethoxazole, sulfathiazole, sultamicillin, tazobactam, telmisartan, teneligliptin,
  tenofovir, tenoxicam, terbinafine, terbutaline, tetracycline, tetryzoline, theophylline, tinidazole, tioconazole, tizanidine, tobramycin,
  tolnaftate, topiramate, tramadol, triamcinolone, trimethoprim, triprolidine, valproate, vildagliptin, voglibose,
  zidovudine, zofenopril`.replace(/\s+/g, ' ').trim().split(', ');

/** Words people write in an allergy for another reason, and forms: never a brand of the table on their own. */
const ORDINARY_WORDS = `
  relief cold cough catarrh flu fever pain action energy power strong life care health family classic best star king queen
  angel lion eagle bee bees wasp ant shell shellfish fish egg eggs milk nut nuts peanut soya wheat gold silver nickel crystal
  sun dust smoke perfume pollen grass cat dog cotton wool latex plaster tape gloves catheter pump sensor patch strip strips
  skin eye ear nose mouth heart blood stomach bone baby child mother father man woman girl boy night day morning food water
  soap body head malaria typhoid ulcer worm iba agbo magani ogwu oogun ciwo zafi mama papa baba uwa
  tablet tablets capsule capsules syrup cream gel injection drops suspension powder ointment lotion inhaler forte plus extra
  retard soluble dispersible isophane sodium potassium acid vitamin vaccine antibiotic painkiller sulfa penicillin
  quinolone`.trim().split(/\s+/);

/** Makers: a brand may start with one, but none is a brand. MAKERS, and some with fewer products or none under their name. */
const ALL_MAKERS = [...MAKERS, ...`
  chemiron juhel evans greenlife vitabiotics pfizer gsk ranbaxy glenmark neimeth swipha`.trim().split(/\s+/)];

/** What an allergy to a brand warns on: not the lidocaine of the packs of ceftriaxone, which is there to mix it with. */
const warnsOn = (medicines: string): string[] => medicines.split(' + ').filter((medicine, _, all) =>
  !(medicine === 'lidocaine' && all.includes('ceftriaxone')));

describe('brands of the national register', () => {
  const brands = BRANDS.map(([brand]) => brand);
  const medicinesOf = new Map(BRANDS.map(([brand, medicines]) => [brand, medicines.split(' + ')]));

  it('warns on each medicine a brand holds, whichever side the brand is on', () => {
    const silent: string[] = [];
    for (const [brand, medicines] of BRANDS) {
      for (const medicine of medicines.split(' + ')) {
        if (kind(`${brand.toUpperCase()} 500 mg`, medicine) !== 'same_medicine') silent.push(`${brand} given, allergy to ${medicine}`);
        if ((kind(`${medicine} 5 mg`, brand) === 'same_medicine') !== warnsOn(medicines).includes(medicine)) silent.push(`${medicine} given, allergy to ${brand}`);
      }
    }
    expect(silent).toEqual([]);
  });

  it('warns on the lidocaine of a pack after a lidocaine allergy, not on lidocaine after an allergy to the pack', () => {
    for (const brand of ['Rocephin 1 g', 'Rocephine', 'Bleorcefin for I.M Injection', 'Syceph SB 1.5 g', 'Cevmid']) {
      for (const lidocaine of ['Lidocaine', 'Lignocaine', 'Xylocaine']) {
        expect([brand, lidocaine, kind(brand, lidocaine)]).toEqual([brand, lidocaine, 'same_medicine']);
        expect([brand, lidocaine, kind(`${lidocaine} 2%`, `${brand}: rash`)]).toEqual([brand, lidocaine, undefined]);
      }
      expect([brand, kind('Ceftriaxone 1 g', `${brand}: rash`)]).toEqual([brand, 'same_medicine']);
    }
    // Where the text says both, both count.
    expect(kind('Lidocaine 2%', 'Rocephin, xylocaine')).toBe('same_medicine');
    expect(kind('Lidocaine 2%', 'Rocephin with lignocaine: collapse')).toBe('same_medicine');
  });

  it('finds a brand in the patient\'s own text, which is parted at commas and at "and"', () => {
    const silent = BRANDS.filter(([brand, medicines]) => !warnsOn(medicines).every((medicine) =>
      matchAllergies({ display: `${medicine} 5 mg` }, [reported(`dust, ${brand}`)])[0]?.matchKind === 'same_medicine'));
    // "Avrolin cough" alone is also a linctus that holds none of these.
    expect(silent.map(([brand]) => brand)).toEqual(['avrolin cough and cold']);
  });

  it('has every brand once, in the check\'s own spelling and in order', () => {
    expect(brands.filter((brand) => normalizeMedicineText(brand).trim() !== brand)).toEqual([]);
    expect(brands.filter((brand, index) => brands.indexOf(brand) !== index)).toEqual([]);
    const lines = BRANDS.map(([brand, medicines]) => `${medicines} | ${brand}`);
    expect(BRANDS.findIndex(([brand, medicines], index) => index > 0
      && (medicines < BRANDS[index - 1]![1] || (medicines === BRANDS[index - 1]![1] && brand < BRANDS[index - 1]![0])))).toBe(-1);
    expect(new Set(lines).size).toBe(BRANDS.length);
  });

  it('has no brand that the check already lists, and none that is a medicine or a group itself', () => {
    const others = new Set([...Object.keys(ALIASES), ...TWO_NAMES.flat(), ...KNOWN_MEDICINES,
      ...DRUG_CLASSES.flatMap((drugClass) => drugClass.classWords)].map((name) => normalizeMedicineText(name).trim()));
    expect(brands.filter((brand) => others.has(brand))).toEqual([]);
    // Nor a brand the check would take for the misspelling of a medicine it does not hold.
    const medicineWords = [...new Set([...KNOWN_MEDICINES, ...TWO_NAMES.flat()].flatMap((name) => name.split(' ')))];
    expect(BRANDS.flatMap(([brand, medicines]) => brand.split(' ').flatMap((word) => medicineWords
      .filter((name) => name !== word && near(name, word) && !otherWords(medicines).has(name))
      .map((name) => `${brand} / ${name}`)))).toEqual([]);
  });

  it('has no ordinary word, form, body part or maker as a brand, and nothing under four letters', () => {
    for (const never of [new Set(ORDINARY_WORDS), new Set(ALL_MAKERS)]) {
      expect(brands.filter((brand) => brand.split(' ').every((word) => never.has(word) || /^\d+$/.test(word)))).toEqual([]);
    }
    // Three letters and the strength that belongs to the name: ibuprofen.
    expect(brands.filter((brand) => brand.replace(/[^a-z]/g, '').length < 4)).toEqual(['ebu 200', 'ebu 400']);
  });

  it('holds only medicines the check knows, each under its first name', () => {
    const known = new Set(KNOWN_MEDICINES);
    const second = new Set(TWO_NAMES.flatMap(([, ...others]) => others));
    const held = [...new Set([...medicinesOf.values()].flat())];
    expect(held.filter((medicine) => !known.has(medicine))).toEqual([]);
    expect(KNOWN_MEDICINES.filter((medicine) => !held.includes(medicine))).toEqual([]);
    expect(held.filter((medicine) => second.has(medicine))).toEqual([]);
    for (const [brand, medicines] of medicinesOf) {
      expect([brand, medicines]).toEqual([brand, [...new Set(medicines)].sort()]);
    }
  });

  it('names a registration for every brand, or the register\'s page of the few that have none', () => {
    const noRegistration = BRANDS.filter(([, , source]) => !/^(?!00-)[A-C]?\d{1,2}-\d{4,6}$/.test(source));
    expect(noRegistration.map(([brand, , source]) => `${brand}: ${source}`).sort())
      .toEqual(['avocomb: page 5576', 'gimbamol: page 7620', 'glamentin: page 7276', 'kescold: page 11221']);
  });

  it.each([
    ['Ospamox', 'Amoxicillin'], ['Clavulin 625', 'Amoxil'], ['Amoksiklav', 'Augmentin'], ['Clavulin', 'Clavulanate'],
    ['Tegretol 200', 'Carbamazepine'], ['Epilim', 'Valproic acid'], ['Zithromax', 'Azithromycin'], ['Dalacin C', 'Clindamycin'],
    ['Lonart DS', 'Coartem'], ['Amatem', 'Lumartem'], ['P-Alaxin', 'Piperaquine'], ['Camosunate', 'Camoquin'],
    ['Maldox', 'Fansidar'], ['Laridox-AQ', 'Sulfadoxine'], ['Triumeq', 'Abacavir'], ['Tivicay', 'Acriptega'],
    ['Nevimune', 'NVP'], ['Avonza', 'Efavirenz'], ['Truvada', 'Tenofovir'], ['Q-Tib', 'Co-trimoxazole'],
    ['Cotrikris', 'Septrin'], ['Loxagyl', 'Flagyl'], ['Tarivid', 'Ofloxacin'], ['Tavanic', 'Levofloxacin'],
    ['Orelox', 'Cefpodoxime'], ['Avroclox', 'Ampiclox'], ['Theoxone', 'Rocephin'], ['Fortwin', 'Pentazocine'],
    ['Tramacap', 'Tramal'], ['Piriton', 'Chlorpheniramine'], ['Piriton', 'Chlorphenamine'], ['Actifed', 'Pseudoephedrine'],
    ['Lofnac Plus', 'Panadol'], ['Olfen 75', 'Lignocaine'], ['Olfen 75', 'Voltaren'], ['Salonpas', 'Methyl salicylate'],
    ['Alabukun', 'Acetylsalicylic acid'], ['Glucophage XR', 'Metformin'], ['Galvus Met', 'Vildagliptin'],
    ['Coversyl', 'Perindopril'], ['Mixtard 30', 'Insulin'], ['Humulin N', 'Lantus'], ['Risperdal', 'Risperidone'],
    ['Lamisil', 'Terbinafine'], ['Maxitrol', 'Neomycin'], ['Funbact-A', 'Clotrimazole'], ['Seretide', 'Fluticasone'],
    ['Amplify 625 mg', 'Augmentin'], ['Betadine', 'Povidone-iodine'],
    // As people write them: another strength, no space, a plural, without the brand's ending, as one word.
    ['Amplify 625mg', 'Augmentin'], ['Amplify 228.5 mg powder for oral suspension', 'Amoxicillin'],
    ['Anchorage Tablets', 'Ampicillin'], ['Giga 1 g injection', 'Ceftriaxone'], ['Zanitin 625', 'Augmentin'],
    ['Moxikind625', 'Amoxicillin'], ['Laridox tablets', 'Fansidar'], ['Baxcef 1.5g', 'Rocephin'], ['Pepto-Bismol', 'Salicylate'],
    ['Palaxin', 'P-Alaxin DS'], ['Depoprovera 150mg', 'Medroxyprogesterone'], ['Tutolin cough', 'Diphenhydramine'],
    ['Andralocain AD', 'Adrenaline'],
    // No registration number in the register, and other names of its list.
    ['Glamentin 625mg', 'Augmentin'], ['Avocomb', 'Zidovudine'], ['Wosan mouth wash', 'Povidone iodine'],
    ['Savlon', 'Chlorhexidine'], ['Vixa Daytime', 'Guaifenesin'], ['Veelam', 'Pseudoephedrine'],
    // Names that are read only as they stand on the box, because the first word means something else too, or is a maker.
    ['Panda Caplets', 'Paracetamol'], ['Panda tablets', 'Panadol'], ['Rexall Tablet', 'Paracetamol'], ['Rexall Drops', 'Paracetamol'],
    ['Bioraj Pain Powder', 'Aspirin'], ['Zac Tablet', 'Diclofenac'], ['Zac tablets', 'Voltaren'], ['Osteo Tablets', 'Diclofenac'],
    ['GOZA Tablets', 'Diclofenac'], ['Baban Tablets', 'Diclofenac'], ['Kamal 50 mg Tablet', 'Diclofenac'], ['Panache Injection', 'Ketorolac'],
    ['EBU 200 Tablets', 'Ibuprofen'], ['Ebu 400mg', 'Brufen'], ['Protégé Capsules', 'Piroxicam'], ['Libre Plus Tablet', 'Aceclofenac'],
    ['KFC-P Injection', 'Pentazocine'], ['ACD 500 Tablet', 'Paracetamol'], ['Daga 500 mg Tablet', 'Paracetamol'], ['Mantra Drops', 'Paracetamol'],
    ['G.G. Mol Injection', 'Paracetamol'], ['Mujid Tablet', 'Artemether'], ['Mujid Tablet', 'Coartem'], ['Nickgrace 80 mg Tablets', 'Lumefantrine'],
    ['Lever 30 Injection', 'Artesunate'], ['Dorglory 500 mg Tablet', 'Azithromycin'], ['Clor 250 Capsules', 'Chloramphenicol'],
    ['Erythr Powder for Oral Suspension', 'Erythromycin'], ['Krishat Oxytetracycline', 'Tetracycline'], ['Krishat Oxytetracycline', 'Oxytetracycline'],
    ['BG Cream', 'Gentamicin'], ['Maureen Cream', 'Gentamicin'], ['Dermacol Cream', 'Gentamicin'], ['3-Xon Cream', 'Neomycin'],
    ['Defacto Cream', 'Neomycin'], ['3K Cream', 'Neomycin'], ['3-Beta Cream', 'Neomycin'], ['AGB-Cream', 'Neomycin'],
    ['Mcforis Ketoconazole Cream', 'Neomycin'], ['Jagsol Cream', 'Diclofenac'], ['Pain Doctor Cream', 'Methyl salicylate'],
  ])('%s and %s warn on each other', (one, other) => {
    expect([kind(one, other), kind(other, one)]).toEqual(['same_medicine', 'same_medicine']);
    expect(matchAllergies({ display: other }, [reported(`eggs, ${one}`)])[0]).toMatchObject({ substance: one });
  });

  it('reads the class of a brand too', () => {
    expect(kind('Ospamox 500 mg', 'Penicillin')).toBe('same_class');
    expect(kind('Zithromax 500 mg', 'Erythromycin')).toBe('same_class');
    expect(kind('Lofnac 100 mg', 'Aspirin')).toBe('same_class');
    expect(kind('Tarivid 200 mg', 'Ciprotab')).toBe('same_class');
    expect(kind('Maldox', 'Sulfa drugs')).toBe('same_class');
    expect(kind('Orelox 100 mg', 'Clavulin')).toBe('cross_reactivity');
  });

  it('reads every brand that holds an anti-inflammatory painkiller as one, and every salicylate as a risk after aspirin', () => {
    const painkillers = DRUG_CLASSES.find((drugClass) => drugClass.key === 'nsaids')!.members;
    const holding = (test: (medicine: string) => boolean) =>
      BRANDS.filter(([, medicines]) => medicines.split(' + ').some(test)).map(([brand]) => brand);
    const antiInflammatory = holding((medicine) => painkillers.includes(medicine));
    expect(antiInflammatory.length).toBeGreaterThan(300);
    expect(antiInflammatory.filter((brand) => kind(brand, 'NSAIDs') !== 'same_class')).toEqual([]);
    expect(antiInflammatory.filter((brand) => !kind(brand, 'Aspirin'))).toEqual([]);
    expect(holding((medicine) => /salicylate$/.test(medicine)).filter((brand) => !kind(brand, 'Aspirin'))).toEqual([]);
    expect([kind('Ketesse 25 mg', 'Aspirin'), kind('Tenex', 'Piroxicam'), kind('Lornomac 8 mg', 'NSAIDs')])
      .toEqual(['same_class', 'same_class', 'same_class']);
    expect([kind('Pepto-Bismol', 'Aspirin'), kind('Salonpas', 'Alabukun')]).toEqual(['cross_reactivity', 'cross_reactivity']);
  });

  it.each([
    ['Penicillins', /cillin/], ['Cephalosporins', /^cef/], ['Carbapenems', /penem$/], ['Sulfonamides', /^sulfa(?!te)/],
    ['Fluoroquinolones', /oxacin$/], ['Macrolides', /thromycin$/],
  ])('takes the brands for %s that hold one, and no other brand', (allergy, member) => {
    const taken = (text: string) => ['same_class', 'same_medicine'].includes(kind(text, allergy) ?? '');
    expect(BRANDS.filter(([brand, medicines]) =>
      taken(brand) !== medicines.split(' + ').some((medicine) => member.test(medicine)))).toEqual([]);
  });

  it('reads a brand that only sounds like a cephalosporin or a sulfonamide by what it holds', () => {
    for (const [medicine, allergy] of [['Ceflonac SP', 'Ospamox'], ['Cefulvin 500 mg', 'Penicillin'], ['Ceftriaxone 1 g', 'Ceflonac'],
      ['Ceflonac-SP Tablets', 'Septrin'], ['Ceflonac-SP Tablets', 'Fansidar (SP)'], ['Septrin', 'Ceflonac SP'],
      ['Fansidar', 'Ceflonac SP']] as const) {
      expect([medicine, allergy, kind(medicine, allergy)]).toEqual([medicine, allergy, undefined]);
    }
    expect(kind('Ceflonac SP', 'Aspirin')).toBe('same_class');
    expect(kind('Cefulvin 500 mg', 'Griseofulvin')).toBe('same_medicine');
    // What stands beside it still counts.
    expect(kind('Ceflonac SP and SP 3 tablets', 'Septrin')).toBe('same_class');
    expect(kind('SP 3 tablets (IPTp)', 'Sulfa')).toBe('same_class');
  });

  it.each([
    // The same brand with other contents.
    ['Lofnac 100 mg', 'Paracetamol'], ['Olfen 50', 'Lidocaine'], ['Benylin dry cough', 'Diphenhydramine'],
    ['Dapzin 10', 'Metformin'], ['Zedex Cold', 'Doxylamine'],
    // Look-alikes.
    ['Zantac 150 mg', 'Zanac'], ['Zanac', 'Zantac'], ['Lamictal 25 mg', 'Lamisil'], ['Zyrtec 10 mg', 'Zyprexa'],
    ['Lasix 40 mg', 'Losec'], ['Amaryl 2 mg', 'Amarol'], ['Claritek 500 mg', 'Clarityne'], ['Metrodine', 'Metformin'],
    ['Clotrimazole cream', 'Cotrikris'], ['Xanax 0.5 mg', 'Xanap'], ['Diflucan', 'Difenasol'], ['Panadol', 'Panfor'],
    // Forms of insulin are not words of the table.
    ['Aspirin soluble 300 mg', 'Mixtard'], ['Paracetamol soluble tablets', 'Actrapid'], ['Mixtard', 'Soluble aspirin'],
    ['Bro-Zedex', 'Dextromethorphan'],
    // A first word that is no name alone.
    ['Diclofenac 50 mg', 'Osteo arthritis'], ['Artemether injection', 'Mujid'], ['Artesunate injection', 'Lever'],
    // Words that also mean something else.
    ['Piriton 4 mg', 'Unknown allergin'], ['Isoflurane Piramal 250 ml', 'P-Alaxin'], 
    // Two brands with nothing in common.
    ['Ospamox', 'Loxagyl'], ['Tegretol', 'Epilim'], ['Lonart', 'Camosunate'], ['Glucophage', 'Amaryl'],
  ])('%s does not warn against %s', (medicine, allergy) => {
    expect(kind(medicine, allergy)).toBeUndefined();
  });

  it('never takes an ordinary word or a device for a medicine', () => {
    const medicines = BRANDS.map(([brand]) => `${brand} 5 mg`);
    const words = ['Cold weather', 'Pain relief patches', 'Bee stings', 'Shellfish', 'Gold jewellery', 'Crystal', 'Sun exposure',
      'Energy drinks', 'House dust', 'Peanuts', 'Eggs', 'Nickel', 'Latex gloves', 'Adhesive plaster', 'Freestyle Libre 2 sensor',
      'Dexcom sensor', 'Accu-Chek strips', 'Foley catheter', 'Contact lenses', 'Hair dye', 'Perfume', 'Smoke'];
    const taken = medicines.flatMap((display) => matchAllergies({ display }, words.map(recorded))
      .map((match) => `${display} / ${match.substance}`));
    // "Relief" stays a word that counts: only these brands have it, and "pain relief tablets" may be the allergy. "Libre" is
    // the very name of a painkiller of the register, and of a sensor.
    expect(taken).toEqual(['libre plus tablet 5 mg / Freestyle Libre 2 sensor', 'libre plus tablets 5 mg / Freestyle Libre 2 sensor',
      'krishat relief 5 mg / Pain relief patches', 'avro allergy relief plus 5 mg / Pain relief patches']);
    const common = ['Paracetamol 500 mg', 'Amoxicillin 500 mg', 'Artemether 80 mg + lumefantrine 480 mg', 'Metformin 500 mg',
      'Diclofenac 50 mg', 'Metronidazole 400 mg', 'Insulin glargine', 'Hydrocortisone cream', 'Clotrimazole pessary'];
    expect(common.flatMap((display) => matchAllergies({ display }, words.map(recorded)))).toEqual([]);
  });

  it('checks a medicine against fifty allergies in a few milliseconds', () => {
    const allergies = Array.from({ length: 50 }, (_, index) =>
      (index % 2 ? recorded : reported)(BRANDS[(index * 53) % BRANDS.length]![0]));
    const times = Array.from({ length: 60 }, (_, index) => {
      const start = performance.now();
      matchAllergies({ display: `${BRANDS[(index * 41) % BRANDS.length]![0]} tablets 500 mg` }, allergies);
      return performance.now() - start;
    }).sort((a, b) => a - b);
    // About 3 ms on a quiet machine. The limit is wide, so that a busy one does not fail the build.
    expect(times[30]).toBeLessThan(50);
  });
});

describe('well-known brands from other sources', () => {
  const brands = KNOWN_BRANDS.map(([brand]) => brand);
  const held = (medicines: string) => medicines.split(' + ');

  it('warns on each medicine a brand holds, whichever side the brand is on, and in the patient\'s own text', () => {
    const silent: string[] = [];
    for (const [brand, medicines] of KNOWN_BRANDS) {
      for (const medicine of held(medicines)) {
        if (kind(`${brand.toUpperCase()} 500 mg`, medicine) !== 'same_medicine') silent.push(`${brand} given, allergy to ${medicine}`);
        const expected = warnsOn(medicines).includes(medicine);
        if ((kind(`${medicine} 5 mg`, brand) === 'same_medicine') !== expected) silent.push(`${medicine} given, allergy to ${brand}`);
        if ((matchAllergies({ display: `${medicine} 5 mg` }, [reported(`dust, ${brand}`)])[0]?.substance === brand) !== expected) silent.push(`${brand} in a list`);
      }
    }
    expect(silent).toEqual([]);
  });

  it('has every brand once, in the check\'s own spelling and in order, and none that the check or the register\'s table has', () => {
    expect(brands.filter((brand) => normalizeMedicineText(brand).trim() !== brand)).toEqual([]);
    expect(new Set(brands).size).toBe(brands.length);
    expect(KNOWN_BRANDS.findIndex(([brand, medicines], index) => index > 0
      && (medicines < KNOWN_BRANDS[index - 1]![1] || (medicines === KNOWN_BRANDS[index - 1]![1] && brand < KNOWN_BRANDS[index - 1]![0])))).toBe(-1);
    const others = new Set([...Object.keys(ALIASES), ...TWO_NAMES.flat(), ...HOLDS_OR_BECOMES.flat(), ...BRANDS.map(([brand]) => brand),
      ...[...BRANDS, ...KNOWN_BRANDS].flatMap(([, medicines]) => held(medicines)), ...DRUG_CLASSES.flatMap((drugClass) => drugClass.classWords)]
      .map((name) => normalizeMedicineText(name).trim()));
    expect(brands.filter((brand) => others.has(brand))).toEqual([]);
  });

  it('has no ordinary word, form, body part or maker as a brand, and nothing under four letters', () => {
    for (const never of [new Set(ORDINARY_WORDS), new Set(ALL_MAKERS)]) {
      expect(brands.filter((brand) => brand.split(' ').every((word) => never.has(word) || /^\d+$/.test(word)))).toEqual([]);
    }
    expect(brands.filter((brand) => brand.replace(/[^a-z]/g, '').length < 4)).toEqual([]);
  });

  it('has no brand one letter from another medicine\'s name, but where both are of the same group', () => {
    const contents = new Map<string, string>([...KNOWN_BRANDS, ...BRANDS].map(([brand, medicines]) => [brand, medicines]));
    for (const [name, medicines] of Object.entries(ALIASES)) contents.set(name, medicines);
    for (const name of [...TWO_NAMES.flat(), ...[...BRANDS, ...KNOWN_BRANDS].flatMap(([, medicines]) => held(medicines).flatMap((name) => name.split(' '))),
      ...DRUG_CLASSES.flatMap((drugClass) => [...drugClass.members, ...drugClass.classWords])]) if (!contents.has(name)) contents.set(name, name);
    // Two names one letter apart have the same shape once one letter of each is a gap.
    const shapes = new Map<string, Set<string>>();
    const shapesOf = (name: string) => new Set([name, ...Array.from(name, (_, at) => `${name.slice(0, at)}_${name.slice(at + 1)}`),
      ...Array.from({ length: name.length + 1 }, (_, at) => `${name.slice(0, at)}_${name.slice(at)}`)]);
    for (const name of contents.keys()) for (const shape of shapesOf(name)) shapes.set(shape, (shapes.get(shape) ?? new Set()).add(name));
    const alike = KNOWN_BRANDS.flatMap(([brand]) => [...new Set([...shapesOf(brand)].flatMap((shape) => [...shapes.get(shape)!]))]
      .filter((name) => name !== brand && !kind(contents.get(brand)!, contents.get(name)!)).map((name) => `${brand} / ${name}`));
    expect(alike.sort()).toEqual([
      // Parts of a medicine's name that are no medicine: benzyl benzoate.
      'bentyl / benzyl',
      // Brands of an antibiotic, a painkiller, a malaria medicine or a local anaesthetic, and Zantac. Without the row the brand
      // itself, spelled right, gives no warning; with it only a slip of the pen gives a wrong one. No other name comes in this way.
      'ceftin / cetin', 'ceptaz / centaz', 'exocin / exotin', 'geopen / geofen', 'hedex / zedex', 'lodine / iodine', 'minocin / micocin',
      'ospen / espen', 'ospen / osven', 'riamet / diamet', 'surgam / sugam', 'toradol / tradol', 'ultracef / ultracet', 'ultracet / ultracef',
      'zantac / zanac', 'zitromax / vitromax', 'zydol / zadol',
    ].sort());
  });

  it('writes every medicine under its first name, in order, and none in two spellings', () => {
    const second = new Set(TWO_NAMES.flatMap(([, ...others]) => others));
    const medicines = [...new Set(KNOWN_BRANDS.flatMap(([, names]) => held(names)))];
    expect(medicines.filter((medicine) => second.has(medicine) || normalizeMedicineText(medicine).trim() !== medicine)).toEqual([]);
    expect(KNOWN_BRANDS.filter(([, names]) => names !== [...new Set(held(names))].sort().join(' + '))).toEqual([]);
    const words = [...new Set([...medicines, ...KNOWN_MEDICINES].flatMap((medicine) => medicine.split(' ')))];
    const alike = words.flatMap((word, index) => words.slice(index + 1).filter((other) => near(word, other)).map((other) => `${word} / ${other}`));
    // Two medicines, one letter apart.
    expect(alike).toEqual(['artemether / arteether']);
  });

  it('names a source for every row, and has no source that no row names', () => {
    const named = KNOWN_BRANDS.flatMap(([, , source]) => source.split(', '));
    const key = (source: string) => source.split(' ')[0]!;
    expect(named.filter((source) => !/^\w+ \S/.test(source) || (key(source) !== 'page' && !(key(source) in KNOWN_BRAND_SOURCES)))).toEqual([]);
    expect(Object.keys(KNOWN_BRAND_SOURCES).filter((name) => !named.some((source) => key(source) === name))).toEqual([]);
    expect([...new Set(named.filter((source) => key(source) === 'page').map((source) => Number(source.slice(5))))].sort((a, b) => a - b))
      .toEqual(KNOWN_BRAND_PAGES.map((_, index) => index + 1));
    expect([...Object.values(KNOWN_BRAND_SOURCES), ...KNOWN_BRAND_PAGES].filter((source) => !source.includes(': https://'))).toEqual([]);
  });

  it.each([
    ['Penicillins', /cillin/], ['Cephalosporins', /^cef|^loracarbef$/], ['Carbapenems', /penem$/],
    ['Sulfonamides', /^sulfa(?!te)|^mafenide$|^phthalylsulfathiazole$/], ['Fluoroquinolones', /floxacin$|^enoxacin$/],
    ['Macrolides', /thromycin$|^josamycin$|^spiramycin$/],
    ['NSAIDs', new RegExp(`^(?:${DRUG_CLASSES.find((drugClass) => drugClass.key === 'nsaids')!.members.join('|')})$`)],
  ])('takes the brands for %s that hold one, and no other brand', (allergy, member) => {
    const taken = (text: string) => ['same_class', 'same_medicine'].includes(kind(text, allergy) ?? '');
    expect(KNOWN_BRANDS.filter(([brand, medicines]) => taken(brand) !== held(medicines).some((medicine) => member.test(medicine)))).toEqual([]);
  });

  it.each([
    ['Phenergan', 'Promethazine'], ['Lasix', 'Furosemide'], ['Lasix', 'Frusemide'], ['Novalgin', 'Metamizole'], ['Novalgin', 'Dipyrone'],
    ['Largactil', 'Chlorpromazine'], ['Xylocaine', 'Lignocaine'], ['Marcaine', 'Bupivacaine'], ['Vermox', 'Mebendazole'],
    ['Plasil', 'Metoclopramide'], ['Buscopan', 'Hyoscine butylbromide'], ['Valium', 'Diazepam'], ['Daraprim', 'Pyrimethamine'],
    ['Amalar', 'Sulfadoxine'], ['Metakelfin', 'Sulfalene'], ['Camoquine', 'Amodiaquine'], ['Magnapen', 'Ampicillin'],
    ['Epanutin', 'Phenytoin'], ['Dilantin', 'Phenytoin'], ['Lamictal', 'Lamotrigine'], ['Stemetil', 'Prochlorperazine'],
    ['Disprin', 'Acetylsalicylic acid'], ['Tylenol', 'Paracetamol'], ['Advil', 'Ibuprofen'], ['Chloromycetin', 'Chloramphenicol'],
    ['Fosamax', 'Alendronate'], ['Actonel', 'Risedronate'], ['Urografin', 'Diatrizoate'], ['Omnipaque', 'Iohexol'],
    ['Voluven', 'Hetastarch'], ['Movicol', 'Polyethylene glycol'], ['Dettol', 'Chloroxylenol'], ['Tetmosol', 'Monosulfiram'],
    ['Maloxine', 'Pyrimethamine'], ['Septrine', 'Sulfamethoxazole'], ['Vasoprin', 'Aspirin'], ['Procold', 'Paracetamol'], ['Meftal', 'Mefenamic acid'],
    // As people write them.
    ['Furadantin 100mg', 'Nitrofurantoin'], ['Dalacine', 'Clindamycin'], ['Solu-Medrol', 'Methylprednisolone'], ['Entero-Vioform', 'Clioquinol'],
    // Other contents in another country: both.
    ['Benadryl', 'Diphenhydramine'], ['Benadryl', 'Cetirizine'], ['Theraflu', 'Phenylephrine'],
    ['Veganin', 'Aspirin'], ['Veganin', 'Codeine'], ['Phensedyl', 'Ephedrine'], ['Mycolog', 'Neomycin'], ['Mycolog', 'Gramicidin'],
    ['Panadol Cold & Flu Night', 'Piriton'], ['Panadol Cold', 'Dextromethorphan'], ['Alka-Seltzer Plus', 'Paracetamol'], ['Alka-Seltzer Plus', 'Aspirin'],
    ['Terra-Cortril', 'Polymyxin B'], ['Tantum Verde', 'Benzocaine'],
    // A version of a brand with other contents.
    ['Klacid Hp', 'Amoxil'], ['Klacid HP 7', 'Clarithromycin'], ['Prevpac', 'Amoxicillin'], ['HP-PAC', 'Amoxicillin'], ['Buscopan Plus', 'Panadol'],
    ['Buscopan Plus', 'Hyoscine butylbromide'], ['Darvon Compound-65', 'Aspirin'], ['Talwin Compound', 'Aspirin'], ['Prevacid NapraPAC', 'Naproxen'],
    ['Lemsip Max All Day', 'Ibuprofen'], ['Solpadeine Migraine', 'Ibuprofen'], ['Tylenol No. 3', 'Codeine'], ['Tylenol #3', 'Codeine'],
    ['Tylenol PM', 'Diphenhydramine'], ['Advil PM', 'Benadryl'], ['Aleve PM', 'Diphenhydramine'], ['Pred-G', 'Gentamicin'],
    ['Neosporin Plus Pain Relief', 'Pramocaine'], ['Mucinex Cold & Flu', 'Paracetamol'], ['Mucinex DS', 'Naproxen'], ['Mucinex Fast-Max', 'Paracetamol'],
    ['Sudafed PE Head Congestion', 'Ibuprofen'], ['Sudafed Sinus', 'Naproxen'], ['Benadryl Allergy Sinus', 'Paracetamol'], ['Actifed Plus', 'Paracetamol'],
    ['Vicks Sinex Pressure', 'Paracetamol'], ['Tantum Verde Gola', 'Flurbiprofen'], ['Strepsils Orange Zuckerfrei', 'Flurbiprofen'],
    ['Fluimucil Antibiotic', 'Thiamphenicol'], ['Difflam Plus Anaesthetic', 'Lidocaine'], ['Brufen Plus', 'Codeine'], ['Panadol Duo', 'Ibuprofen'],
    ['Robaxisal-C', 'Codeine'], ['Muscoril Dolore', 'Diclofenac'], ['Tramacet tablets', 'Tramadol'], ['Benylin Cold', 'Paracetamol'],
    // In although one letter from another medicine's name.
    ['Ospen', 'Phenoxymethylpenicillin'], ['Emla cream', 'Lidocaine'], ['Lodine 400 mg', 'Etodolac'], ['Riamet', 'Coartem'], ['Zitromax', 'Azithromycin'],
    ['Minocin', 'Minocycline'], ['Zydol', 'Tramadol'], ['Hedex', 'Paracetamol'], ['Zantac', 'Ranitidine'], ['Zantac', 'Famotidine'], ['Toradol', 'Ketorolac'],
    ['Ceftin', 'Cefuroxime'], ['Geopen', 'Carbenicillin'], ['Exocin', 'Ofloxacin'],
    // Balms.
    ['Aboniki Balm', 'Methyl salicylate'], ['Deep Heat', 'Methyl salicylate'], ['Robb Ointment', 'Methyl salicylate'],
    // Older brands.
    ['Flemoxin', 'Amoxicillin'], ['Moxipen', 'Amoxicillin'], ['Staphlipen', 'Flucloxacillin'], ['Flucloxin', 'Flucloxacillin'], ['Vidopen', 'Ampicillin'],
    ['Amfipen', 'Ampicillin'], ['Distaquaine', 'Penicillin V'], ['Kelfizina', 'Metakelfin'], ['Lidaprim', 'Trimethoprim'], ['Dagenan', 'Sulfapyridine'],
    ['Butacote', 'Phenylbutazone'], ['Proflex', 'Ibuprofen'], ['Histergan', 'Benadryl'], ['Secnidal', 'Secnidazole'], ['Triaxone', 'Rocephin'],
    ['Novalgine', 'Novalgin'], ['Mirena', 'Levonorgestrel'],
  ])('%s and %s warn on each other', (one, other) => {
    expect([kind(one, other), kind(other, one)]).toEqual(['same_medicine', 'same_medicine']);
    expect(matchAllergies({ display: other }, [reported(`eggs, ${one}`)])[0]).toMatchObject({ substance: one });
  });

  it('reads a product of the register by its own contents, not by those of its brand abroad', () => {
    expect(['Ibuprofen', 'Lidocaine', 'Amylmetacresol'].map((allergy) => kind('Strepsils Original lozenges', allergy))).toEqual([undefined, undefined, 'same_medicine']);
    expect(['Ibuprofen', 'Flurbiprofen'].map((allergy) => kind('Strepsils Intensive lozenges', allergy))).toEqual(['same_class', 'same_medicine']);
    // Which of them, nobody knows.
    expect([kind('Ibuprofen 400 mg', 'Strepsils'), kind('Strepsils lozenges', 'Ibuprofen')]).toEqual(['same_class', 'same_class']);
    expect(['Paracetamol', 'Xylometazoline'].map((allergy) => kind('Sinutab Children\'s Nasal Spray', allergy))).toEqual([undefined, 'same_medicine']);
    expect([kind('Paracetamol 500 mg', 'Sinutab'), kind('Sinutab tablets', 'Paracetamol')]).toEqual(['same_medicine', 'same_medicine']);
    expect(['Irbesartan', 'Hydrochlorothiazide'].map((allergy) => kind('Co-Aprovel 300/12.5 mg tablets', allergy))).toEqual(['same_medicine', 'same_medicine']);
    expect([kind('Skinserv methylated spirit', 'Chlorhexidine'), kind('Skinserv antiseptic liquid', 'Chlorhexidine')]).toEqual([undefined, 'same_medicine']);
  });

  it('reads a plain brand without what only another version of it holds', () => {
    for (const [medicine, allergy] of [['Klacid 500 mg', 'Penicillin'], ['Buscopan 10 mg', 'Paracetamol'], ['Tylenol 500 mg', 'Codeine'],
      ['Talwin injection', 'Aspirin'], ['Prevacid 30 mg', 'Naproxen'], ['Sudafed 60 mg', 'Ibuprofen'], ['Mucinex 600 mg', 'Paracetamol'],
      ['Difflam', 'Lidocaine'], ['Fluimucil 600 mg', 'Thiamphenicol'], ['Actifed', 'Paracetamol'], ['Flomax 0.4 mg', 'Ibuprofen'],
      ['Sudafed Sinus Congestion', 'Ibuprofen'], ['Salonpas', 'Lidocaine'], ['Paracetamol 500 mg', 'Buscopan']] as const) {
      expect([medicine, allergy, kind(medicine, allergy)]).toEqual([medicine, allergy, undefined]);
    }
  });

  it('reads the class of a brand too', () => {
    expect(kind('Klacid Hp', 'Penicillin')).toBe('same_class');
    expect(kind('Penicillin V 250 mg', 'Ospen')).toBe('same_medicine');
    expect(kind('Ospen 500', 'Penicillin')).toBe('same_class');
    expect(kind('Lodine 400 mg', 'Aspirin')).toBe('same_class');
    expect(kind('Sudafed Sinus', 'Aspirin')).toBe('same_class');
    expect([kind('Aboniki Balm', 'Aspirin'), kind('Deep Heat', 'Aspirin'), kind('Robb Ointment', 'Aspirin')])
      .toEqual(['cross_reactivity', 'cross_reactivity', 'cross_reactivity']);
    expect(kind('Septrin 960 mg', 'Nixoderm')).toBeUndefined();
    expect(kind('Magnapen 500 mg', 'Penicillin')).toBe('same_class');
    expect(kind('Amalar', 'Septrin')).toBe('same_class');
    expect(kind('Ibuprofen 400 mg', 'Disprin')).toBe('same_class');
    expect(kind('Clinoril 200 mg', 'Aspirin')).toBe('same_class');
    expect(kind('Aspirin 75 mg', 'Nimulid')).toBe('same_class');
    expect(kind('Rovamycine', 'Erythromycin')).toBe('same_class');
    expect(kind('Lorabid', 'Keflex')).toBe('same_class');
    expect(kind('Cefuroxime 500 mg', 'Magnapen')).toBe('cross_reactivity');
    expect(kind('Listerine Coolmint', 'Aspirin')).toBe('cross_reactivity');
  });

  it.each([
    // One letter from another medicine's name is not that name, and neither is a word.
    ['Diclofenac 50 mg', 'Zantac'], ['Zanac 50 mg', 'Zantac'], ['Pethidine 50 mg', 'Dilantin'], ['Povidone iodine', 'Lodine'], ['Lodine 400 mg', 'Iodine'],
    ['Arteether injection', 'Emla'], ['Emal injection', 'Lidocaine'], ['Diamet 500 mg', 'Riamet'], ['Tradol 50 mg', 'Aspirin'],
    ['Pioglitazone 15 mg', 'Actos'], ['Methyl salicylate ointment', 'Heat in my chest'], ['Methyl salicylate ointment', 'Robb'],
    // One word of a medicine's name is not that medicine.
    ['Benzyl benzoate lotion', 'Benzyl penicillin'], ['Benzyl benzoate lotion', 'Crystalline penicillin'],
    ['Benzoyl peroxide gel', 'Hydrogen peroxide'],
    // Two brands with nothing in common.
    ['Lasix', 'Largactil'], ['Phenergan', 'Epanutin'], ['Xylocaine', 'Xyzal'], ['Tylenol', 'Advil'],
  ])('%s does not warn against %s', (medicine, allergy) => {
    expect(kind(medicine, allergy)).toBeUndefined();
  });
});

describe('makers', () => {
  it('has every maker once and in order, and none that names a medicine', () => {
    expect([...new Set(MAKERS)].sort()).toEqual([...MAKERS]);
    expect(MAKERS.filter((maker) => !/^[a-z]{4,}$/.test(maker))).toEqual([]);
    const names = [...Object.keys(ALIASES), ...Object.values(ALIASES), ...TWO_NAMES.flat(), ...HOLDS_OR_BECOMES.flat(), ...KNOWN_MEDICINES,
      ...DRUG_CLASSES.flatMap((drugClass) => [...drugClass.classWords, ...drugClass.members])];
    expect(MAKERS.filter((maker) => names.some((name) => name.split(' ').some((word) => near(word, maker))))).toEqual([]);
    expect(MAKERS.filter((maker) => DRUG_CLASSES.some((drugClass) => kind(`${maker} tablets`, drugClass.classWords[0]!)))).toEqual([]);
  });
});

describe('the tables as a whole', () => {
  // A wrong row breaks no other test when it is well formed. So a row changes only on purpose: read the changed rows against
  // the register or a textbook once more, then write the new number and sum here.
  it.each([
    ['TWO_NAMES', TWO_NAMES, 144, 'f5a73a8f4b3b3f725461deb5227057146c0d14236f891e5ec962c9494f047e01'],
    ['HOLDS_OR_BECOMES', HOLDS_OR_BECOMES, 24, 'b42318ebb4a29b4cb35f218d7f562175ec67e9a770195b999dc2fa80d9558acd'],
    ['SHORT_NAMES', SHORT_NAMES, 10, 'eb708d73f730a34f25465e283f6297b207d19b1e3e9d4850252f3c7fc8b74fd6'],
    ['MISSPELLINGS', MISSPELLINGS, 32, '3aeaf8cbf5bcc3c1840731156172a2f74bdb853f295b6b05112f1a340385c0ef'],
    ['MAKERS', MAKERS, 122, '5115427b6951b7c317d595f63f16fef2fb3361cdb5218ca111198a03f119bc3d'],
    ['MAKERS_THAT_ARE_WORDS', MAKERS_THAT_ARE_WORDS, 9, 'fa63cce45a00c535caf99b8633975aa84d6052b61de1c1fbbe02a0b9ebe1d9d8'],
    ['BRANDS', BRANDS, 2669, 'afc3e22db3241360391c757e8540c25be662ad53f2ffe6fec180437f4c0966ff'],
    ['KNOWN_BRANDS', KNOWN_BRANDS, 2154, '746559c369cd09540f3dc9aa6f2f7ad9a5c7c6cbcc83836d059b08338915375f'],
    ['KNOWN_BRAND_PAGES', KNOWN_BRAND_PAGES, 34, '61b525759a2c7be7de3cd798cb537f95f2446853483fcc6fd7f2f303430ccde1'],
  ] as const)('%s has not changed by a slip', (_name, table, rows, sum) => {
    expect([table.length, createHash('sha256').update(JSON.stringify(table)).digest('hex')]).toEqual([rows, sum]);
  });
});

/** The words of the medicines in a row, with every other name of each. */
function otherWords(medicines: string): Set<string> {
  return new Set(medicines.split(' + ').flatMap((medicine) =>
    TWO_NAMES.find((names) => names.includes(medicine)) ?? [medicine]).flatMap((name) => name.split(' ')));
}

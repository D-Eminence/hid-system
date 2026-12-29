/**
 * Allergy check at prescribing (0117). A small, conservative matcher: it
 * warns when the medicine's name (display text and code) names the same
 * medicine as an allergy (brand names read as their generics, a medicine's
 * second official name as its first, and one that holds or becomes another as
 * that one too, medicine-names.ts and known-brands.ts; one-letter misspellings
 * of a long medicine name allowed, but a brand is found only as the list
 * spells it), a medicine of the same class (penicillins, cephalosporins,
 * carbapenems, sulfonamides, NSAIDs, fluoroquinolones, macrolides), or a
 * class with known cross-reactivity (the
 * beta-lactams; ceftazidime and aztreonam; aspirin and the other salicylates).
 * It is a safety prompt, not a full drug-interaction database: no match never
 * means "safe".
 */

import { KNOWN_BRANDS } from './known-brands';
import { BRANDS, HOLDS_OR_BECOMES, MAKERS, MAKERS_THAT_ARE_WORDS, MISSPELLINGS, SHORT_NAMES, TWO_NAMES } from './medicine-names';

export type AllergySource = 'recorded' | 'patient_reported';
export type AllergyMatchKind = 'same_medicine' | 'same_class' | 'cross_reactivity';

export interface AllergyForCheck {
  source: AllergySource;
  /** A recorded allergy's id; absent for the patient's own text. */
  id?: string;
  substance: string;
  reaction?: string | null;
  severity?: string | null;
  /** A recorded allergy's facility, whether that is the current facility, and when it was recorded. */
  facilityId?: string;
  recordedHere?: boolean;
  recordedOn?: Date;
  /** The patient's own text: kept from their old Health ID (0062), not entered here. */
  fromOldHealthId?: boolean;
}

export interface AllergyMatch {
  source: AllergySource;
  /** A recorded allergy's id (the first, when the same allergy was recorded more than once). */
  allergyId?: string;
  /** Every recorded allergy this line stands for (the same substance, severity and reaction recorded more than once). */
  allergyIds?: string[];
  substance: string;
  reaction: string | null;
  severity: string | null;
  matchKind: AllergyMatchKind;
  /** The class that matched, in plain words (e.g. "penicillins"); absent for the same medicine. */
  className?: string;
  /** Whether a recorded allergy was recorded at the current facility (any of them, when grouped). */
  recordedHere?: boolean;
  /** When a recorded allergy was recorded (the latest, when grouped). */
  recordedOn?: Date;
  /** Plain English for the prescriber: the allergy and its severity, why it matched, and where it came from. */
  message: string;
}

type ClassKey = 'penicillins' | 'cephalosporins' | 'carbapenems' | 'sulfonamides' | 'nsaids' | 'fluoroquinolones'
  | 'macrolides';

interface DrugClass {
  key: ClassKey;
  /** The class in plain words, plural ("penicillins"). */
  label: string;
  /** One member of the class, for the cross-reactivity sentence ("a penicillin"). */
  singular?: string;
  /** Words that name the class itself in an allergy ("penicillin allergy", "sulfa drugs"). */
  classWords: readonly string[];
  /** Generic and common brand names of members (lower case, whole words). */
  members: readonly string[];
  /** Name prefixes that identify members (e.g. "cef"). */
  prefixes?: readonly string[];
  /** Brands that read like a member and hold none (medicine-names.ts has what they hold). */
  notMembers?: readonly string[];
  /** Word patterns that identify members (e.g. "-cillin"), tested on each word. */
  patterns?: readonly RegExp[];
}

const BETA_LACTAM_WORDS = ['beta-lactam', 'beta-lactams', 'betalactam', 'betalactams'];

export const DRUG_CLASSES: readonly DrugClass[] = [
  {
    key: 'penicillins', label: 'penicillins', singular: 'penicillin',
    // No bare "pen": "Bee stings (carries Epi pen)" must not name the penicillins.
    classWords: ['penicillin', 'penicillins', 'pcn', ...BETA_LACTAM_WORDS],
    members: ['amoxicillin', 'amoxycillin', 'ampicillin', 'cloxacillin', 'flucloxacillin', 'dicloxacillin',
      'oxacillin', 'nafcillin', 'piperacillin', 'ticarcillin', 'benzylpenicillin', 'phenoxymethylpenicillin',
      // The plain name, as written on "Penicillin V 250mg" or "Penicillin G": the medicine side
      // recognises a class only by members, prefixes and patterns, so the name itself must be a member.
      'penicillin', 'penicillin v', 'penicillin g', 'pen v', 'pen g', 'phenoxymethyl',
      'benzathine', 'procaine penicillin', 'co-amoxiclav', 'co amoxiclav', 'coamoxiclav', 'augmentin', 'ampiclox', 'amoxil',
      'tazocin', 'pivmecillinam', 'temocillin',
      'amoxiclav', 'amoxyclav', 'orbenin', 'floxapen', 'penbritin', 'clamoxyl', 'unasyn', 'pip-tazo'],
    // "-cillin" (and the misspelling "-cilin"); "amoxi-"/"amoxy-" but never amoxapine.
    patterns: [/cill?in/, /^amox[iy]/],
  },
  {
    key: 'cephalosporins', label: 'cephalosporins', singular: 'cephalosporin',
    classWords: ['cephalosporin', 'cephalosporins', ...BETA_LACTAM_WORDS],
    members: ['cefalexin', 'cephalexin', 'cefadroxil', 'cefazolin', 'cefaclor', 'cefuroxime', 'cefprozil',
      'cefixime', 'cefpodoxime', 'cefdinir', 'cefotaxime', 'ceftriaxone', 'ceftazidime', 'cefepime',
      'ceftaroline', 'cefoxitin', 'zinnat', 'rocephin', 'keflex',
      // The international classification of medicines (ATC) has it among the cephalosporins.
      'loracarbef'],
    prefixes: ['cef', 'ceph'],
    // Aceclofenac and griseofulvin.
    notMembers: ['ceflonac', 'cefulvin'],
  },
  {
    key: 'carbapenems', label: 'carbapenems', singular: 'carbapenem',
    classWords: ['carbapenem', 'carbapenems', ...BETA_LACTAM_WORDS],
    members: ['meropenem', 'imipenem', 'ertapenem', 'doripenem', 'meronem', 'tienam'],
    patterns: [/penem$/],
  },
  {
    key: 'sulfonamides', label: 'sulfonamides (“sulfa” medicines)',
    classWords: ['sulfa', 'sulpha', 'sulfonamide', 'sulfonamides', 'sulphonamide', 'sulphonamides', 'sulphur', 'sulfur'],
    members: ['sulfamethoxazole', 'sulphamethoxazole', 'co-trimoxazole', 'co trimoxazole', 'cotrimoxazole', 'trimethoprim-sulfamethoxazole',
      'septrin', 'bactrim', 'sulfadiazine', 'sulphadiazine', 'sulfadoxine', 'sulphadoxine', 'fansidar',
      'sulfasalazine', 'sulphasalazine', 'silver sulfadiazine',
      // "SP" is the usual antenatal note for sulfadoxine-pyrimethamine (IPTp); "SMX" and "Cotrim" are common shorthand.
      'sp', 'smx', 'cotrim',
      // Sulfonamides of the ATC whose name does not start with "sulfa".
      'mafenide', 'phthalylsulfathiazole'],
    // Here "SP" is serratiopeptidase.
    notMembers: ['ceflonac sp'],
    // Sulfacetamide, sulfadimidine and the like; never sulfate or sulphate.
    patterns: [/^sul(f|ph)a(?!te)/],
  },
  {
    key: 'nsaids', label: 'NSAIDs, the anti-inflammatory painkillers',
    classWords: ['nsaid', 'nsaids', 'non-steroidal', 'nonsteroidal', 'anti-inflammatory', 'antiinflammatory'],
    members: ['ibuprofen', 'diclofenac', 'naproxen', 'aspirin', 'acetylsalicylic', 'piroxicam', 'indomethacin',
      'indometacin', 'ketoprofen', 'meloxicam', 'celecoxib', 'etoricoxib', 'mefenamic', 'ketorolac',
      'aceclofenac', 'flurbiprofen', 'nabumetone', 'etodolac', 'dexketoprofen', 'tenoxicam', 'lornoxicam', 'nepafenac',
      'voltaren', 'brufen', 'cataflam', 'felvin', 'ponstan', 'feldene', 'celebrex', 'indocid', 'toradol', 'mobic',
      'arcoxia', 'nurofen', 'naprosyn', 'asa',
      // Held by brands of known-brands.ts, and of this group in the ATC (diflunisal is a salicylate there, and an NSAID).
      'diflunisal', 'fenoprofen', 'meclofenamic', 'nimesulide', 'oxaprozin', 'oxyphenbutazone', 'parecoxib', 'phenylbutazone',
      'rofecoxib', 'sulindac', 'tiaprofenic', 'tolmetin', 'valdecoxib'],
  },
  {
    key: 'fluoroquinolones', label: 'fluoroquinolones',
    classWords: ['quinolone', 'quinolones', 'fluoroquinolone', 'fluoroquinolones'],
    members: ['ciprofloxacin', 'levofloxacin', 'ofloxacin', 'moxifloxacin', 'norfloxacin', 'enoxacin'],
    // "-floxacin". Quinine is not a quinolone (nor are chloroquine and the other quinolines): no word of it.
    patterns: [/floxacin/],
  },
  {
    key: 'macrolides', label: 'macrolides',
    classWords: ['macrolide', 'macrolides'],
    members: ['erythromycin', 'clarithromycin', 'azithromycin', 'roxithromycin', 'josamycin', 'spiramycin'],
    // "-thromycin", never the wider "-mycin" (gentamicin, vancomycin, clindamycin are not macrolides).
    patterns: [/thromycin/],
  },
];

/** Pairs with recognised cross-reactivity: [allergy class, medicine class]. */
const CROSS_REACTIVE: readonly (readonly [ClassKey, ClassKey])[] = [
  ['penicillins', 'cephalosporins'],
  ['cephalosporins', 'penicillins'],
  ['penicillins', 'carbapenems'],
  ['cephalosporins', 'carbapenems'],
  ['carbapenems', 'penicillins'],
  ['carbapenems', 'cephalosporins'],
];

/** The salicylates other than aspirin, by the word their names have: methyl, choline and bismuth (sub)salicylate. */
const SALICYLATES = ['salicylate', 'salicylates', 'subsalicylate'];

/** The bowel medicines that are salicylates in the body, under both names of the first. */
const BOWEL_SALICYLATES = ['mesalazine', 'mesalamine', 'sulfasalazine'];

/** Single medicines of which an allergy to one may be an allergy to the other: any word of the allergy, any of the medicine. */
const RELATED_MEDICINES: readonly {
  allergy: readonly string[]; medicine: readonly string[]; allergicTo: string; name: string; what: string;
}[] = [
  // They share a side chain.
  { allergy: ['ceftazidime'], medicine: ['aztreonam'], allergicTo: 'ceftazidime', name: 'aztreonam', what: 'is aztreonam' },
  { allergy: ['aztreonam'], medicine: ['ceftazidime'], allergicTo: 'aztreonam', name: 'ceftazidime', what: 'is ceftazidime' },
  // The labels of pain rubs, mouth gels and stomach medicines with a salicylate name an aspirin allergy.
  { allergy: ['aspirin'], medicine: SALICYLATES, allergicTo: 'aspirin', name: 'salicylates',
    what: 'is, or contains, a salicylate' },
  { allergy: SALICYLATES, medicine: ['aspirin'], allergicTo: 'salicylates', name: 'aspirin', what: 'is, or contains, aspirin' },
  // Their labels rule them out after an allergy to a salicylate. Not the other way round: that is for a pharmacist to say.
  { allergy: ['aspirin', ...SALICYLATES], medicine: BOWEL_SALICYLATES, allergicTo: 'aspirin and other salicylates',
    name: 'mesalazine and sulfasalazine', what: 'is, or contains, mesalazine or sulfasalazine' },
  // The label of oxcarbazepine: of the patients who reacted to carbamazepine, about a quarter react to it too.
  { allergy: ['carbamazepine'], medicine: ['oxcarbazepine'], allergicTo: 'carbamazepine', name: 'oxcarbazepine', what: 'is oxcarbazepine' },
  { allergy: ['oxcarbazepine'], medicine: ['carbamazepine'], allergicTo: 'oxcarbazepine', name: 'carbamazepine', what: 'is carbamazepine' },
];

/**
 * Brand and other names, with the generic names they are or contain. A text
 * that names one is read as naming the generics too, on both sides. The
 * brands of the national register and the medicines with two official names
 * are in medicine-names.ts, other well-known brands in known-brands.ts, and
 * are read in the same places.
 */
export const ALIASES: Readonly<Record<string, string>> = {
  'flagyl': 'metronidazole',
  'coartem': 'artemether lumefantrine',
  'camoquin': 'amodiaquine',
  'septrin': 'sulfamethoxazole trimethoprim',
  'bactrim': 'sulfamethoxazole trimethoprim',
  'co trimoxazole': 'sulfamethoxazole trimethoprim',
  'cotrimoxazole': 'sulfamethoxazole trimethoprim',
  'fansidar': 'sulfadoxine pyrimethamine',
  'augmentin': 'amoxicillin clavulanic',
  'co amoxiclav': 'amoxicillin clavulanic',
  'amoxiclav': 'amoxicillin clavulanic',
  'amoxil': 'amoxicillin',
  'ampiclox': 'ampicillin cloxacillin',
  'orbenin': 'cloxacillin',
  'floxapen': 'flucloxacillin',
  'penbritin': 'ampicillin',
  'tazocin': 'piperacillin tazobactam',
  'zinnat': 'cefuroxime',
  // Some packs for the muscle have an ampoule of lidocaine (the register's own, 04-7302), as other brands in BRANDS do.
  'rocephin': 'ceftriaxone lidocaine',
  'keflex': 'cefalexin',
  'cefalexin': 'cephalexin',
  'cephalexin': 'cefalexin',
  'brufen': 'ibuprofen',
  'nurofen': 'ibuprofen',
  'voltaren': 'diclofenac',
  'cataflam': 'diclofenac',
  'felvin': 'piroxicam',
  'feldene': 'piroxicam',
  'ponstan': 'mefenamic',
  'celebrex': 'celecoxib',
  'indocid': 'indomethacin',
  'ciprotab': 'ciprofloxacin',
  'tramal': 'tramadol',
  // Short names staff and patients write (the clinical lead's list, 29 December 2026). Left out on purpose, because they
  // mean more than one thing: "INH" (also "inhaler"), "CTX", "AL" and a bare "pen".
  'x pen': 'benzylpenicillin',
  'xpen': 'benzylpenicillin',
  'crystapen': 'benzylpenicillin',
  'pen g': 'benzylpenicillin',
  'peng': 'benzylpenicillin',
  'pen v': 'phenoxymethylpenicillin',
  'pen vk': 'phenoxymethylpenicillin',
  'crystalline pen': 'benzylpenicillin',
  'cryst pen': 'benzylpenicillin',
  'penv': 'phenoxymethylpenicillin',
  'procaine pen': 'procaine penicillin',
  'amox': 'amoxicillin',
  'ampi': 'ampicillin',
  'cipro': 'ciprofloxacin',
  'diclo': 'diclofenac',
  'pcm': 'paracetamol',
  'metro': 'metronidazole',
  'abc': 'abacavir',
  'nvp': 'nevirapine',
  'efv': 'efavirenz',
  'sxt': 'sulfamethoxazole trimethoprim',
  'genta': 'gentamicin',
  'doxy': 'doxycycline',
  'erythro': 'erythromycin',
  'azithro': 'azithromycin',
  'panadol': 'paracetamol',
  'acetaminophen': 'paracetamol',
  'paracetamol': 'acetaminophen',
  // Codeine with paracetamol: an allergy to either warns on it, and an allergy to it warns on either.
  'co codamol': 'codeine paracetamol',
  'cocodamol': 'codeine paracetamol',
  'phytomenadione': 'vitamin k',
  'vitamin k1': 'vitamin k',
  'konakion': 'vitamin k',
  'hep b': 'hepatitis b',
  'hepatitis b': 'hep b',
  'bicarb': 'bicarbonate',
  'bicarbonate': 'bicarb',
};

/** Words that are never an allergy on their own. */
const NOT_AN_ALLERGY = new Set(['none', 'nil', 'no', 'nkda', 'nka', 'n/a', 'na', 'unknown', 'not known',
  'no known allergies', 'no known drug allergies', 'no allergies', 'none known']);
const FILLER = new Set(['allergy', 'allergies', 'allergic', 'to', 'drug', 'drugs', 'medicine', 'medicines',
  'antibiotic', 'antibiotics', 'tablet', 'tablets', 'injection', 'class', 'group', 'and', 'or', 'the', 'of', 'a', 'an',
  // How allergy notes describe a reaction ("Amoxicillin-induced rash", "Aspirin-sensitive asthma").
  'induced', 'sensitive', 'sensitivity', 'intolerance', 'intolerant', 'reaction', 'related',
  // Prefixes a hyphen splits off ("Anti-TB drugs", "Beta-lactam antibiotics", "Non-steroidal").
  'anti', 'non', 'beta', 'type',
  // Short for a form, and words that join others: "Vitamin C with zinc", "rash with swelling", "I cough", "itching at night".
  'injections', 'tab', 'tabs', 'inj', 'with', 'after', 'for', 'in', 'on', 'at', 'i', 'my', 'me',
  // One letter from Modecate, Reactine and Pergonal: "Penicillin - moderate reaction", "Reactive airway", "Personal history".
  'moderate', 'reactive', 'personal']);
/** The forms of a medicine, as NON_SPECIFIC has them. */
const FORMS = new Set(['capsule', 'capsules', 'caps', 'caplet', 'caplets', 'syrup', 'suspension', 'solution', 'drops', 'drop',
  'cream', 'ointment', 'lotion', 'infusion', 'spray', 'inhaler', 'powder']);
/** Salts, and "vitamin": two of them together, or a vitamin with its letter, are a medicine ("Potassium chloride", "Vitamin K"). */
const SALTS = new Set(['sodium', 'potassium', 'calcium', 'magnesium', 'hydrochloride', 'sulfate', 'sulphate', 'phosphate', 'acetate',
  'citrate', 'maleate', 'tartrate', 'chloride', 'bromide', 'acid', 'vitamin']);
/**
 * Words that are part of a name only: they count when the term names no medicine the check knows, whatever else is in it.
 * "Methyl dopa" is not methyl salicylate, "benzyl penicillin" not benzyl benzoate, "benzoyl peroxide" not hydrogen peroxide,
 * "Emzor paracetamol" not Emzor vitamin C. But "Peroxide burns my skin" and "Emzor makes me vomit" have nothing else to go
 * by, and nobody knows which of Emzor's medicines it was.
 */
const PARTS_OF_NAMES = new Set(['methyl', 'benzyl', 'peroxide', ...MAKERS.filter((maker) => !MAKERS_THAT_ARE_WORDS.includes(maker))]);
/**
 * Words that do not name a medicine on their own: salts, forms and the like.
 * They count only when an allergy has nothing more specific ("Vitamin K",
 * "Potassium chloride"), and PARTS_OF_NAMES as said there.
 */
const NON_SPECIFIC = new Set([...FORMS, ...SALTS, ...PARTS_OF_NAMES, ...MAKERS_THAT_ARE_WORDS, 'oral', 'topical', 'vaccine', 'forte',
  'plus', 'extra']);

/**
 * Everyday words that stand in product names and in how people describe a reaction or a food. Such a word names nothing by
 * itself, in the medicine and in the allergy alike. It counts only where the allergy itself says that it means a medicine:
 * a form or "medicine" follows it (MEDICINE_WORDS), as in "cold tablets", "cough mixture" or "water for injection", or stands
 * before it with "for", as in "drugs for cold and catarrh".
 *
 * Never a word for something that people are allergic to and a product can hold (egg, soya, peanut, latex, iodine, wool,
 * honey, alcohol, a fruit whose flavour it may be), and never a medicine. "Milk" is not here because of therapeutic milk
 * (readText has milk of magnesia), "blood" because of a reaction to a transfusion, "fever" and "yellow" because of the
 * yellow fever vaccine, "food" because of therapeutic food.
 */
const EVERYDAY = new Set([
  'water', // "Cold water bath brings itchy marks": water for injection, dextrose in water.
  'cold', // "Cold weather", "cold drinks": cold and flu tablets.
  'heat', // "Heat rash": a heat rub.
  'cough', // "Lisinopril: dry cough": every cough syrup.
  'catarrh', // The usual word for a runny nose: cold and catarrh tablets.
  'pain', // "Stomach pain", "injection pain": pain balm.
  'skin', // "Skin rash": skin ointment.
  'mouth', // "Sores in the mouth": mouth gel, mouth paint.
  'nose', // "Running nose": eye, ear and nose drops.
  'night', // "Itching at night": night capsules, and "at night" typed after a medicine.
  'heavy', // "Heavy food": heavy bupivacaine.
  'white', // "White patches on my tongue": white soft paraffin.
  'dry', // "Dry skin", "dry cough": dry powder for suspension.
  'normal', // "Breathing not normal": normal saline.
  'soft', // "Soft drinks": soft gelatin capsules, white soft paraffin.
  'liquid', // "Liquid soap": antiseptic liquid, liquid paraffin.
  'powder', // "Washing powder", "perfume, powder": powder for injection or suspension.
  'paint', // "Paint smell": gentian violet paint.
  'dose', // "After the first dose": a vaccine's single dose, and "stat dose" typed after a medicine.
  'child', 'children', 'baby', 'infant', 'adult', // "Since I was a child", "my children too": cough syrup for children.
]);
/** Words that say that the everyday words before them name a medicine. */
const MEDICINE_WORDS = new Set(['tablet', 'tablets', 'tab', 'tabs', 'caplet', 'caplets', 'capsule', 'capsules', 'caps', 'syrup',
  'suspension', 'solution', 'mixture', 'linctus', 'expectorant', 'elixir', 'lozenge', 'lozenges', 'drop', 'drops', 'cream',
  'ointment', 'lotion', 'gel', 'balm', 'rub', 'powder', 'paint', 'patch', 'spray', 'inhaler', 'tonic', 'injection', 'injections',
  'inj', 'infusion', 'vaccine', 'drug', 'drugs', 'medicine', 'medicines', 'medication', 'medications']);
/** Words that may stand between the two: "cold and flu tablets", "water for injection". */
const BETWEEN = new Set(['and', 'or', 'for', 'of', 'flu', 'oral', ...EVERYDAY]);
/** And what else may, after "medicine for": "drugs for malaria and cold", "syrup for my cough". */
const TREATED = new Set(['malaria', 'fever', 'typhoid', 'headache', 'body', 'chest', 'stomach', 'back', 'throat', 'sore', 'running',
  'my', 'the', 'a']);

/** Units of a strength: after a number, or alone, they are no part of a name. "Penicillin G" and "Pen V" keep their letter. */
const UNITS = new Set(['mg', 'mcg', 'ug', 'g', 'gm', 'kg', 'ml', 'l', 'iu', 'mu', 'meq', 'mmol', 'unit', 'units', 'w', 'v']);

const SEVERITY_WORDS: Readonly<Record<string, string>> = {
  severe: 'SEVERE', moderate: 'moderate', mild: 'mild', unknown: 'severity not known',
};
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/**
 * Lower case, letters and digits kept; everything else, hyphens included, one
 * space. A hyphen separates words: "Amoxicillin-clavulanate" is two medicines
 * and "Amoxicillin-induced rash" names amoxicillin. List entries go through
 * the same function, so "co-amoxiclav" is "co amoxiclav" on both sides. The
 * British "sulph-" is spelled "sulf-", so "sulphate" and "sulfate" are one word.
 */
export function normalizeMedicineText(value: string): string {
  return ` ${value.toLowerCase().normalize('NFKD').replace(/[̀-ͯ]/g, '')
    .replace(/sulph/g, 'sulf')
    .replace(/[^a-z0-9]+/g, ' ').replace(/\s+/g, ' ').trim()} `;
}

/**
 * A text as the check reads it: normalized, and a strength written against a name parted from it, "Amoxil500" as "amoxil
 * 500". "Vit K" is vitamin K. Milk of magnesia holds no milk, so it is read as magnesia; milk in any other name stays, as in
 * "therapeutic milk".
 * Not in normalizeMedicineText: its words are stored with a prescriber's reason and compared with it later.
 */
function readText(value: string): string {
  return normalizeMedicineText(value).replace(/([a-z]{4,})(?=\d)/g, '$1 ').replace(/ milk of magnesia(?= )/g, ' magnesia')
    .replace(/ vit(?= [a-ek]\d{0,2} )/g, ' vitamin');
}

/** "No known allergies", "NKDA", "none" and the like: never recorded as an allergy. */
export function isNoKnownAllergy(text: string): boolean {
  return NOT_AN_ALLERGY.has(text.toLowerCase().replace(/[.!]+$/, '').trim());
}

/** What an old text's "Allergies:" is written as, and the answers to it that say "none", with a colon between or a space. */
const NONE_LABELS = ['allergies', 'allergy', 'drug allergies', 'drug allergy'];
const NONE_ANSWERS = ['none', 'none known', 'nil', 'no', 'nka', 'nkda'];

/**
 * Every text of an old Health ID that is taken for "there is no allergy" (saysNoAllergy), whole and in lower case. It is
 * a list to be read line by line, not a rule: a rule that puts "none", "food", "known" and "allergy" together also takes
 * "Food allergies - NKDA" for a none, which says that there is a food allergy and none to drugs. A text belongs here only
 * if nobody can read an allergy in it. Everything else, a rarer way to say none too, is shown as it was written.
 */
export const OLD_TEXTS_THAT_SAY_NONE: ReadonlySet<string> = new Set([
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
  ...NONE_LABELS.flatMap((label) => NONE_ANSWERS.flatMap((answer) => [`${label}: ${answer}`, `${label} ${answer}`])),
  'allergies: na', 'allergies: n/a', 'allergies: no known allergies', 'allergies: no known drug allergies',
  'known allergies: none', 'known allergies: nil', 'known drug allergies: none', 'known drug allergies: nil',
  'known drug allergies: nkda',
]);

/**
 * Whether a text kept from an old Health ID only says that there is no allergy, or says nothing. It is asked of the old
 * text alone, and only the texts listed above are; capitals, extra spaces, an apostrophe and one full stop at the end make no
 * difference, and a dash between spaces is read as a colon. When in doubt the text is shown: a "none" shown as written
 * harms nobody, a hidden allergy can.
 */
export function saysNoAllergy(text: string): boolean {
  // Far longer than any listed text: not worth reading.
  if (text.length > 200 && /[^\s\p{Cf}]/u.test(text)) return false;
  // A line break stays one: "Drug allergy" on one line and "No" on the next may be two answers.
  const whole = text.toLowerCase().replace(/[\t\p{Zs}\p{Cf}]+/gu, ' ').trim();
  return OLD_TEXTS_THAT_SAY_NONE.has(whole.replace(/['\u2019]/g, '').replace(/ ?\.$/, '').replace(/ ?: ?| [-\u2013\u2014] /g, ': '));
}

/** The names of the lists above, normalized once: a check looks for each of them in every allergy. */
const LISTED_NAMES: ReadonlyMap<string, string> = new Map([...Object.keys(ALIASES),
  ...DRUG_CLASSES.flatMap((drugClass) => [...drugClass.classWords, ...drugClass.members])]
  .map((name) => [name, normalizeMedicineText(name)]));

function hasWord(normalized: string, word: string): boolean {
  return normalized.includes(LISTED_NAMES.get(word) ?? normalizeMedicineText(word));
}

function words(normalized: string): string[] {
  return normalized.trim().split(' ').filter((word) => word.length > 0);
}

/** The generic names of every alias a text contains. */
function genericsIn(normalized: string): string[] {
  return Object.entries(ALIASES).filter(([alias]) => hasWord(normalized, alias)).map(([, generic]) => generic);
}

/** A name of medicine-names.ts or known-brands.ts, as its words, and the names it is read as. */
interface TableName { words: readonly string[]; readAs: readonly string[] }

/**
 * Every name of medicine-names.ts and known-brands.ts by its first word, the longest first, so that a text is read word by
 * word and not once for each of the names. A second name is read as the first, and a first name as the second ones too, so
 * that a misspelling of either is found. Only the second names of one word: "penicillin G" added to benzylpenicillin would
 * make it the same medicine as every other penicillin.
 */
const TABLE_NAMES: ReadonlyMap<string, readonly TableName[]> = (() => {
  const names = new Map<string, string[]>();
  const add = (name: string, readAs: readonly string[]) => names.set(name, [...names.get(name) ?? [], ...readAs]);
  for (const [name, medicines] of [...BRANDS, ...KNOWN_BRANDS, ...SHORT_NAMES, ...MISSPELLINGS]) add(name, medicines.split(' + '));
  for (const [medicine, other] of HOLDS_OR_BECOMES) add(medicine, [other]);
  for (const [first, ...others] of TWO_NAMES) {
    add(first, others.filter((other) => !other.includes(' ')));
    for (const other of others) add(other, [first]);
  }
  const byFirstWord = new Map<string, TableName[]>();
  for (const [name, readAs] of names) {
    const nameWords = name.split(' ');
    byFirstWord.set(nameWords[0]!, [...byFirstWord.get(nameWords[0]!) ?? [], { words: nameWords, readAs }]);
  }
  for (const entries of byFirstWord.values()) entries.sort((a, b) => b.words.length - a.words.length);
  return byFirstWord;
})();

/** What the names of the tables in a text are read as. The longest name counts: "Lofnac Plus" is not "Lofnac". */
function tableNamesIn(normalized: string): string[] {
  // "Olfen 75mg" is "Olfen 75", as the table writes it.
  const textWords = words(normalized.replace(/\b(\d+)(?=(?:mg|mcg|g|ml|iu)\b)/g, '$1 '));
  const found: string[] = [];
  for (let at = 0; at < textWords.length; at += 1) {
    const name = TABLE_NAMES.get(textWords[at]!)
      ?.find((entry) => entry.words.every((word, index) => textWords[at + index] === word));
    if (!name) continue;
    found.push(...name.readAs);
    at += name.words.length - 1;
  }
  return found;
}

/**
 * The names of the tables a text stands for, each a whole name, and what those stand for in turn: "Piriton" is
 * chlorphenamine, and so chlorpheniramine.
 */
function otherNames(normalized: string): string[] {
  const found = new Set<string>();
  const read = (text: string): void => {
    for (const name of tableNamesIn(text)) {
      if (found.has(name)) continue;
      found.add(name);
      read(` ${name} `);
      for (const generic of genericsIn(` ${name} `)) found.add(generic);
    }
  };
  for (const text of [normalized, ...genericsIn(normalized)]) read(text);
  return [...found];
}

/** The text with every other name of the medicines in it appended: its aliases' generic names, and the tables'. */
function expand(normalized: string): string {
  const names = [...genericsIn(normalized), ...otherNames(normalized)];
  return names.length ? `${normalized}${names.join(' ')} ` : normalized;
}

/**
 * The same word, or a likely misspelling or plural of it: both at least 8
 * letters and one letter inserted, deleted or changed, or two neighbouring
 * letters swapped.
 */
export function near(a: string, b: string): boolean {
  if (a === b) return true;
  if (a.length < 8 || b.length < 8 || Math.abs(a.length - b.length) > 1) return false;
  if (a.length === b.length) {
    const diff = [...a].flatMap((letter, index) => letter === b[index] ? [] : [index]);
    if (diff.length === 1) return true;
    return diff.length === 2 && diff[1] === diff[0]! + 1 && a[diff[0]!] === b[diff[1]!] && a[diff[1]!] === b[diff[0]!];
  }
  const [short, long] = a.length < b.length ? [a, b] : [b, a];
  let index = 0;
  while (index < short.length && short[index] === long[index]) index += 1;
  return short.slice(index) === long.slice(index + 1);
}

const CLASS_WORDS = new Set(DRUG_CLASSES.flatMap((drugClass) =>
  drugClass.classWords.map((word) => normalizeMedicineText(word).trim())));

function classesOf(normalized: string, includeClassWords: boolean): DrugClass[] {
  return DRUG_CLASSES.filter((drugClass) => {
    if (includeClassWords && drugClass.classWords.some((word) => hasWord(normalized, word))) return true;
    const text = withoutNotMembers(drugClass, normalized);
    const textWords = words(text);
    return drugClass.members.some((member) => hasWord(text, member)
      || (!/[ -]/.test(member) && textWords.some((word) => near(word, member))))
      || (drugClass.prefixes ?? []).some((prefix) => textWords.some((word) => word.startsWith(prefix) && word.length >= 6))
      || (drugClass.patterns ?? []).some((pattern) => textWords.some((word) => pattern.test(word)));
  });
}

/** The text without the brands that only read like a member of the class. */
function withoutNotMembers(drugClass: DrugClass, normalized: string): string {
  let text = normalized;
  for (const brand of drugClass.notMembers ?? []) while (text.includes(` ${brand} `)) text = text.replace(` ${brand} `, ' ');
  return text;
}

/** Known member names that appear in a text. */
function membersIn(normalized: string): string[] {
  return DRUG_CLASSES.flatMap((drugClass) => {
    const text = withoutNotMembers(drugClass, normalized);
    return drugClass.members.filter((member) => hasWord(text, member));
  });
}

/** Names by their first word, each as its words and the longest first, so that a text is read word by word. */
function byFirstWord(names: Iterable<string>): ReadonlyMap<string, readonly (readonly string[])[]> {
  const found = new Map<string, string[][]>();
  for (const name of new Set(names)) {
    const nameWords = name.trim().split(' ');
    found.set(nameWords[0]!, [...found.get(nameWords[0]!) ?? [], nameWords]);
  }
  for (const entries of found.values()) entries.sort((a, b) => b.length - a.length);
  return found;
}

/** Every name of a medicine, brand or class that the check knows. */
const MEDICINE_NAMES = byFirstWord([...LISTED_NAMES.values(), ...[...TABLE_NAMES.values()].flatMap((entries) =>
  entries.flatMap((entry) => [entry.words.join(' '), ...entry.readAs.map(normalizeMedicineText)]))]);

/** The name that stands at this place of a text, if one does. */
function nameAt(names: ReadonlyMap<string, readonly (readonly string[])[]>, textWords: readonly string[], at: number): readonly string[] | undefined {
  return names.get(textWords[at]!)?.find((name) => name.every((word, index) => textWords[at + index] === word));
}

/** Where a patient's text is parted into terms. */
const TERM_BREAK = /[,;\n/|]+|\band\b|\s\+\s/gi;

/** A term of the patient's text, the line of theirs it stands in, and the other parts of that line, before and after it. */
interface PatientTerm { term: string; line: string; before: readonly string[]; after: readonly string[] }

function patientTerms(text: string): PatientTerm[] {
  const breaks = [...text.matchAll(TERM_BREAK)];
  const parts = [0, ...breaks.map((found) => found.index + found[0].length)].map((from, index) => {
    const part = text.slice(from, breaks[index]?.index ?? text.length);
    // A part never holds a line break itself, so it stands in one line.
    const at = from + part.length - part.trimStart().length;
    return { term: part.trim(), start: text.lastIndexOf('\n', at - 1) + 1 };
  }).filter((part) => part.term.length > 0);
  return parts.flatMap((part, at) => {
    if (isNoKnownAllergy(part.term)) return [];
    const end = text.indexOf('\n', part.start);
    const inLine = (others: typeof parts) => others.filter((other) => other.start === part.start).map((other) => other.term);
    return [{ term: part.term, line: text.slice(part.start, end < 0 ? text.length : end).trim(),
      before: inLine(parts.slice(0, at)), after: inLine(parts.slice(at + 1)) }];
  });
}

/**
 * The allergy text as separate terms: a patient may write "Penicillin, sulfa
 * drugs; peanuts". Blank, "none" and similar are dropped.
 */
export function allergyTerms(text: string): string[] {
  return patientTerms(text).map((part) => part.term);
}

/** What people list beside their medicines: with one of these, a line is still only a list. */
const OTHER_ALLERGENS = ['peanut', 'peanuts', 'groundnut', 'groundnuts', 'nut', 'nuts', 'egg', 'eggs', 'milk', 'fish', 'seafood',
  'shellfish', 'crayfish', 'shrimp', 'shrimps', 'prawn', 'prawns', 'crab', 'crabs', 'soy', 'soya', 'wheat', 'gluten', 'beans',
  'dust', 'pollen', 'latex', 'iodine', 'perfume', 'perfumes'];
/** Words that may stand beside a name in a list and say nothing about a reaction. */
const LIST_WORDS = new Set(['i', 'am', 'm', 'have', 'react', 'allergic', 'to', 'allergy', 'allergies', 'a', 'an', 'the', 'all', 'any',
  'other', 'others', 'drug', 'drugs', 'medicine', 'medicines', 'antibiotic', 'antibiotics', 'tablet', 'tablets', 'capsule',
  'capsules', 'injection', 'injections', 'syrup']);

/** The allergens above and the makers. */
const OTHER_NAMES = byFirstWord([...OTHER_ALLERGENS, ...MAKERS]);

/** A letter or sign that normalizeMedicineText drops: another script, an emoji. Never an accent, a full stop or a space. */
const NOT_READ = /[^\p{ASCII}\p{M}\p{P}\p{Z}\p{Cf}\p{Cc}]/u;

/**
 * Whether a part of a patient's line is names and nothing else: "Sulfa drugs", never "Penicillin rash" or "anaphylaxis".
 * Nor what the check can't read (another script, an emoji), nor list words without a name: "all antibiotics" says more.
 */
export function isOnlyAName(part: string): boolean {
  if (NOT_READ.test(part.normalize('NFKD'))) return false;
  const partWords = words(readText(part));
  let named = partWords.every((_, at) => isStrength(partWords, at));
  for (let at = 0; at < partWords.length; at += 1) {
    if (LIST_WORDS.has(partWords[at]!) || isStrength(partWords, at)) continue;
    const name = nameAt(MEDICINE_NAMES, partWords, at) ?? nameAt(OTHER_NAMES, partWords, at);
    if (!name) return false;
    named = true;
    at += name.length - 1;
  }
  return named;
}

/** The longest line of a patient's that is shown whole. */
const WHOLE_LINE_LIMIT = 200;

/**
 * What a warning adds after the matched part of the patient's text: the text is parted at "and", commas and the like to
 * find the medicines, so the matched part may have lost the reaction ("Penicillin: throat swelling and anaphylaxis").
 * Nothing when the rest of the line is only names ("Penicillin, sulfa drugs; peanuts"): more words on every warning
 * would be read by nobody. Anything else in it, a word the check doesn't know too, and the whole line is shown.
 */
function restOfLine({ line, before, after }: PatientTerm): string {
  if ([...before, ...after].every(isOnlyAName)) return '';
  // Not "the patient wrote": a text from an old Health ID is perhaps not the patient's, and its entries were joined into one line.
  if (line.length > WHOLE_LINE_LIMIT) return 'There is more in the list. Read all of it.';
  // The quote ends where the check says it does: no “ or ” of the text's own in it, and no sign that turns the direction of what follows.
  return `The whole line: “${line.replace(/[“”]/g, '\'').replace(/[\u200b\u200e\u200f\u202a-\u202e\u2060-\u2069\ufeff]/g, '')}”.`;
}

/** Whether the word at this place is a strength or its unit: "500", "500mg", the "mg" of "500 mg", or a unit that starts the text. */
function isStrength(textWords: readonly string[], index: number): boolean {
  const word = textWords[index]!;
  return /^\d/.test(word) || (UNITS.has(word) && (index === 0 || isStrength(textWords, index - 1)));
}

/**
 * Whether the everyday word at this place is said to be a medicine: "cold and flu tablets" and "drugs for cold", never "cold
 * water bath" or "injection pain". A medicine word right after "and" stands for itself: "pain and injections".
 */
function saysMedicine(textWords: readonly string[], index: number): boolean {
  const next = textWords.findIndex((word, at) => at > index && (!BETWEEN.has(word) || MEDICINE_WORDS.has(word)));
  if (next >= 0 && MEDICINE_WORDS.has(textWords[next]!) && !['and', 'or'].includes(textWords[next - 1]!)) return true;
  let at = index - 1;
  while (at >= 0 && textWords[at] !== 'for' && (BETWEEN.has(textWords[at]!) || TREATED.has(textWords[at]!))) at -= 1;
  // "Medicine for", and "the drug I took for".
  return textWords[at] === 'for' && textWords.slice(Math.max(0, at - 3), at).some((word) => MEDICINE_WORDS.has(word));
}

/** Whether a term names a medicine, brand or class the check knows, other than by the words that name none alone. */
function namesAMedicine(textWords: readonly string[]): boolean {
  return textWords.some((_, at) => nameAt(MEDICINE_NAMES, textWords, at)?.some((word) => word.length >= 3 && !NON_SPECIFIC.has(word)))
    || classesOf(` ${textWords.join(' ')} `, true).length > 0;
}

/** Words of a term that name a medicine: every one of them must be in it, or any one is enough. */
interface NameWords { words: readonly string[]; every: boolean }

/**
 * The words of an allergy term that name a medicine (fillers, strengths and
 * everyday words dropped), in one or two ways. Salts, forms, makers and words
 * under 4 letters count only when nothing more specific is left, and then every
 * one of them must match; but "Emzor syrup" is every medicine of Emzor, as
 * "Emzor" is, and "Potassium chloride syrup" is also potassium chloride as a
 * tablet. A word that is no name the check knows may be the reaction, so then
 * the salts and makers count as well: "Vitamin K made me faint", "Emzor - rash".
 * `context` is what stands before and after the term in the patient's line.
 */
function nameWords(normalizedTerm: string, context: readonly [string, string] = ['', '']): NameWords[] {
  const before = words(context[0]);
  const all = words(normalizedTerm);
  const inLine = [...before, ...all, ...words(context[1])];
  // The "a" of "vitamin A" is its name: without it the term would be every vitamin.
  const letterOfVitamin = (index: number) => all[index - 1] === 'vitamin' && /^[a-ek]\d{0,2}$/.test(all[index]!);
  const everyday = (index: number) => EVERYDAY.has(all[index]!) && saysMedicine(inLine, before.length + index);
  const kept = all.filter((word, index) => (!FILLER.has(word) || letterOfVitamin(index)) && !isStrength(all, index)
    && (!EVERYDAY.has(word) || everyday(index)));
  const found: NameWords[] = [];
  const specific = kept.filter((word) => word.length >= 4 && !NON_SPECIFIC.has(word));
  if (specific.length) {
    found.push({ words: specific, every: false });
  } else {
    const withoutForm = kept.filter((word) => !FORMS.has(word));
    const says = withoutForm.length > 1 || withoutForm.some((word) => MAKERS.includes(word));
    found.push({ words: says ? withoutForm : kept, every: true });
  }
  if (namesAMedicine(all)) return found;
  const isSalt = (index: number) => index >= 0 && index < all.length && (SALTS.has(all[index]!) || letterOfVitamin(index));
  // Two or more next to each other: "Magnesium sulfate: my breathing stopped".
  for (let at = 0; at < all.length; at += 1) {
    if (!isSalt(at) || isSalt(at - 1) || !isSalt(at + 1)) continue;
    const end = all.findIndex((_, index) => index > at && !isSalt(index));
    found.push({ words: all.slice(at, end < 0 ? all.length : end), every: true });
  }
  // "Emzor calcium" and "Emzor cough syrup" say which of Emzor's medicines it was.
  const parts = kept.filter((word) => PARTS_OF_NAMES.has(word));
  const salts = all.filter((_, index) => isSalt(index));
  if (parts.length && !all.some((_, index) => everyday(index))) found.push({ words: [...parts, ...salts], every: salts.length > 0 });
  return found;
}

/** What a term may start with before a colon, a dash or a bracket, and be a medicine all the same: "Calcium: vomiting". */
const NAMED_FIRST = new Set(['sodium', 'potassium', 'calcium', 'magnesium', 'vitamin', 'vaccine']);

/** The salt, vitamin or vaccine a term starts with, when a colon, a dash or a bracket parts it from the reaction. */
function namedFirst(term: string): string | undefined {
  const first = term.split(/[:=([\u2013\u2014]|\s-|-\s/)[0]!;
  if (first === term) return undefined;
  const text = readText(first);
  const kept = words(text).filter((word, index, all) => !FILLER.has(word) && !isStrength(all, index));
  return kept.length > 0 && kept.every((word) => NAMED_FIRST.has(word)) ? text : undefined;
}

function formatDay(value: Date): string {
  // The day in Nigeria (UTC+1, no daylight saving).
  const day = new Date(value.getTime() + 60 * 60 * 1000);
  return `${day.getUTCDate()} ${MONTHS[day.getUTCMonth()]} ${day.getUTCFullYear()}`;
}

/** "Penicillin allergy: SEVERE (Anaphylaxis)." or "Patient-reported allergy: “penicillin”." */
function head(allergy: AllergyForCheck, term: string): string {
  if (allergy.source === 'patient_reported') return `Patient-reported allergy: “${term}”.`;
  const severity = SEVERITY_WORDS[allergy.severity ?? 'unknown'] ?? SEVERITY_WORDS.unknown;
  return `${allergy.substance} allergy: ${severity}${allergy.reaction ? ` (${allergy.reaction})` : ''}.`;
}

/** Where the allergy came from; empty for a recorded allergy with no date (tests). */
function origin(allergy: AllergyForCheck): string {
  if (allergy.source === 'patient_reported') {
    return allergy.fromOldHealthId ? 'Kept from the patient\'s old Health ID, not checked by a clinician.'
      : 'Entered by the patient in their Health ID portal, not checked by a clinician.';
  }
  if (!allergy.recordedOn) return '';
  return `Recorded by a clinician at ${allergy.recordedHere ? 'this facility' : 'another facility'} on ${formatDay(allergy.recordedOn)}.`;
}

function sentence(...parts: string[]): string {
  return parts.filter((part) => part.length > 0).join(' ');
}

/**
 * Every allergy that matches the medicine, at most one match per allergy term
 * (the strongest: same medicine, then same class, then cross-reactivity).
 * The same substance, severity and reaction recorded more than once (often at
 * different facilities) is one line, with every allergy id.
 */
export function matchAllergies(
  medicine: { display: string; code?: string | null },
  allergies: readonly AllergyForCheck[],
): AllergyMatch[] {
  const drugText = expand(readText(`${medicine.display} ${medicine.code ?? ''}`));
  // The misspellings of its name, not of its form: "infection" is one letter from "injection".
  const drugWords = words(drugText).filter((word) => !FILLER.has(word));
  const drugClasses = classesOf(drugText, false);
  const drugMembers = membersIn(drugText);
  const named = (word: string) => hasWord(drugText, word)
    || (word.length >= 8 && !CLASS_WORDS.has(word) && drugWords.some((drugWord) => near(word, drugWord)));
  const matches: AllergyMatch[] = [];
  const grouped = new Map<string, { match: AllergyMatch; allergies: AllergyForCheck[]; why: string }>();
  for (const allergy of allergies) {
    const terms: PatientTerm[] = allergy.source === 'patient_reported' ? patientTerms(allergy.substance)
      : [{ term: allergy.substance, line: allergy.substance, before: [], after: [] }];
    for (const part of terms) {
      const { term } = part;
      const found = matchTerm(part, drugText, drugClasses, drugMembers, named);
      if (!found) continue;
      const match: AllergyMatch = {
        source: allergy.source, ...(allergy.id ? { allergyId: allergy.id, allergyIds: [allergy.id] } : {}),
        substance: allergy.source === 'patient_reported' ? term : allergy.substance,
        reaction: allergy.reaction ?? null, severity: allergy.severity ?? null,
        matchKind: found.matchKind, ...(found.className ? { className: found.className } : {}),
        ...(allergy.recordedHere !== undefined ? { recordedHere: allergy.recordedHere } : {}),
        ...(allergy.recordedOn ? { recordedOn: allergy.recordedOn } : {}),
        message: sentence(head(allergy, term), restOfLine(part), found.why, origin(allergy)),
      };
      if (allergy.source !== 'recorded') {
        matches.push(match);
        continue;
      }
      const key = JSON.stringify([normalizeMedicineText(allergy.substance), allergy.severity ?? null,
        (allergy.reaction ?? '').trim().toLowerCase(), found.matchKind]);
      const group = grouped.get(key);
      if (!group) {
        grouped.set(key, { match, allergies: [allergy], why: found.why });
        matches.push(match);
        continue;
      }
      group.allergies.push(allergy);
      regroup(group.match, group.allergies, found.why);
    }
  }
  return matches;
}

/** One line for the same allergy recorded more than once. */
function regroup(match: AllergyMatch, allergies: AllergyForCheck[], why: string): void {
  const first = allergies[0]!;
  match.allergyIds = allergies.flatMap((allergy) => allergy.id ? [allergy.id] : []);
  match.recordedHere = allergies.some((allergy) => allergy.recordedHere === true);
  const dates = allergies.flatMap((allergy) => allergy.recordedOn ? [allergy.recordedOn] : []);
  const latest = dates.length ? new Date(Math.max(...dates.map((date) => date.getTime()))) : undefined;
  if (latest) match.recordedOn = latest;
  else delete match.recordedOn;
  const facilities = new Set(allergies.map((allergy, index) => allergy.facilityId ?? `unknown-${index}`));
  const where = facilities.size > 1
    ? `Recorded by clinicians (recorded at ${facilities.size} facilities)`
    : `Recorded ${allergies.length} times by clinicians at ${first.recordedHere ? 'this facility' : 'another facility'}`;
  match.message = sentence(head(first, first.substance), why, `${where}${latest ? `, most recently on ${formatDay(latest)}` : ''}.`);
}

function matchTerm(
  { term, before, after }: PatientTerm, drugText: string, drugClasses: DrugClass[], drugMembers: string[],
  named: (word: string) => boolean,
): { matchKind: AllergyMatchKind; className?: string; why: string } | undefined {
  const rawTerm = readText(term);
  const normalizedTerm = expand(rawTerm);
  // The term as written, or the generic names of a brand or other name in it, each on its own:
  // "Vitamin K1" names vitamin K, and its "k1" need not appear in the medicine.
  // The parts of a line were split at "and" and the like, so "cough" of "cough and cold syrup" is read with what follows it.
  const context = [before.map((part) => `${part} and `).join(''), after.map((part) => ` and ${part}`).join('')] as const;
  const first = namedFirst(term);
  const candidates = [...nameWords(rawTerm, [readText(context[0]), readText(context[1])]),
    ...[...genericsIn(rawTerm).map((generic) => normalizeMedicineText(generic)), ...(first ? [first] : [])].flatMap((name) => nameWords(name))];
  const sameMedicine = candidates.some((candidate) =>
    candidate.every ? candidate.words.length > 0 && candidate.words.every(named) : candidate.words.some(named))
    // A name of the tables counts only as a whole: "menotropin" is menopausal gonadotropin, not chorionic gonadotropin.
    || otherNames(rawTerm).some((name) => hasWord(drugText, name) || (!name.includes(' ') && named(name)))
    || drugMembers.some((member) => hasWord(normalizedTerm, member));
  if (sameMedicine) {
    return { matchKind: 'same_medicine', why: 'This medicine may be, or may contain, the same medicine.' };
  }
  const allergyClasses = classesOf(normalizedTerm, true);
  const shared = allergyClasses.find((allergyClass) => drugClasses.some((drugClass) => drugClass.key === allergyClass.key));
  if (shared) {
    return { matchKind: 'same_class', className: shared.label,
      why: `This medicine is one of the ${shared.label}, the same group.` };
  }
  const cross = CROSS_REACTIVE.find(([allergyKey, drugKey]) =>
    allergyClasses.some((allergyClass) => allergyClass.key === allergyKey)
    && drugClasses.some((drugClass) => drugClass.key === drugKey));
  if (cross) {
    const drugClass = DRUG_CLASSES.find((candidate) => candidate.key === cross[1])!;
    const allergyClass = DRUG_CLASSES.find((candidate) => candidate.key === cross[0])!;
    return { matchKind: 'cross_reactivity', className: drugClass.label,
      why: `This medicine is a ${drugClass.singular}. Some people allergic to ${allergyClass.label} `
        + `also react to ${drugClass.label}: a risk, not a certainty.` };
  }
  const related = RELATED_MEDICINES.find((pair) => pair.allergy.some((word) => hasWord(normalizedTerm, word))
    && pair.medicine.some((word) => hasWord(drugText, word)));
  if (related) {
    return { matchKind: 'cross_reactivity', className: related.name,
      why: `This medicine ${related.what}. Some people allergic to ${related.allergicTo} `
        + `also react to ${related.name}: a risk, not a certainty.` };
  }
  return undefined;
}

/**
 * Sensitive classes the OCR learning rules never cover (owner decision Q43 of 2026-11-11): ARVs and HIV, TB,
 * psychiatric, sickle cell, and since v4 six more (below). A reading holding any item of these classes stores no
 * correction observation (0172), no reading correction (0174) and shows no suggestion (0173), for the whole document:
 * the check is deliberately broad, and a false alarm only means one document teaches nothing.
 *
 * This is the versioned default list (coordinator, 2026-11-11: "use your list as the versioned default file"; it goes
 * to the owner with the phase-2 signature). Change it only with a new SENSITIVE_CLASSES_VERSION.
 *
 * Medicines are grouped by WHO ATC class: HIV agents J05AE, J05AF, J05AG, J05AJ, J05AR, J05AX; TB J04A (with
 * clofazimine); psychiatric N05A antipsychotics, N05AN lithium, N05B anxiolytics, N05C hypnotics, N06A
 * antidepressants, N06B psychostimulants; sickle cell disease: hydroxycarbamide, voxelotor, crizanlizumab,
 * L-glutamine; and their brand names in common use (v2, review of 2026-11-12: a reading that says only "Truvada 1 tab
 * daily" names no generic). Diagnoses by ICD-11 code: HIV 1C60-1C62, TB 1B10-1B14, chapter 06 (mental, behavioural or
 * neurodevelopmental), sickle cell 3A51. v3 (2026-12-26) extended the word list with shorthand in common use on
 * Nigerian records.
 *
 * v4 (2026-12-27, the clinical and the database review of the pull request):
 * - more spellings of the four classes above (H.I.V., HIV1/2, CD 4, antiretroviral, T.B., MDRTB, 2RHZE/4RH, Pott's,
 *   carbamazepine, HbAS, and the rest below);
 * - SIX NEW CLASSES: hepatitis B and C; sexually transmitted infections; pregnancy, pregnancy loss, fertility and
 *   contraception; sexual and domestic violence; alcohol and drug dependence; suicide and self-harm.
 *   THE SIX NEW CLASSES NEED THE OWNER'S AND THE DPO'S AGREEMENT BEFORE THE DECLARATION IS SIGNED: the four before them
 *   are the owner's own decision (Q43), these are a clinical recommendation. Until then they only make the reader learn
 *   less, never more;
 * - every text is written one plain way before it is compared (comparable, below), and a digit touching a word no
 *   longer hides it.
 * Some words are broad on purpose ("determine", "evacuation", "IVF", which is also intravenous fluid): a false alarm
 * means one document teaches nothing, a miss keeps something private. Never add AS, SS or AC alone: "as" is an
 * ordinary word, and "genotype" covers them on a laboratory form.
 */
import { matchDiagnosisName, ICD11_TITLES } from './lists/diagnosis-list';
import { matchDrugName } from './lists/drug-list';

export const SENSITIVE_CLASSES_VERSION = 'hid.ocr.sensitive/v4';

export type SensitiveClass = 'hiv' | 'tb' | 'psychiatric' | 'sickle_cell'
  // v4: these six need the owner's and the DPO's agreement (above).
  | 'hepatitis' | 'sexual_infection' | 'pregnancy' | 'violence' | 'dependence' | 'self_harm';

/** Generic names (lower case, as the drug list spells them) in each class. */
export const SENSITIVE_GENERICS: Readonly<Record<SensitiveClass, readonly string[]>> = {
  hiv: ['abacavir', 'atazanavir', 'bictegravir', 'cabotegravir', 'darunavir', 'didanosine', 'dolutegravir',
    'efavirenz', 'emtricitabine', 'etravirine', 'lamivudine', 'lopinavir', 'nevirapine', 'raltegravir', 'rilpivirine',
    'ritonavir', 'stavudine', 'tenofovir', 'tenofovir disoproxil', 'tenofovir alafenamide', 'zidovudine',
    'doravirine', 'fostemsavir', 'maraviroc', 'enfuvirtide', 'indinavir', 'saquinavir', 'nelfinavir', 'fosamprenavir'],
  tb: ['isoniazid', 'rifampicin', 'rifampin', 'rifapentine', 'rifabutin', 'pyrazinamide', 'ethambutol', 'streptomycin',
    'bedaquiline', 'delamanid', 'pretomanid', 'cycloserine', 'terizidone', 'ethionamide', 'prothionamide',
    'para-aminosalicylic acid', 'aminosalicylic acid', 'capreomycin', 'kanamycin', 'clofazimine', 'thioacetazone',
    'linezolid'],
  psychiatric: ['haloperidol', 'chlorpromazine', 'fluphenazine', 'olanzapine', 'risperidone', 'quetiapine',
    'aripiprazole', 'clozapine', 'trifluoperazine', 'flupentixol', 'zuclopenthixol', 'sulpiride', 'amisulpride',
    'paliperidone', 'ziprasidone', 'pimozide', 'perphenazine', 'thioridazine', 'lithium', 'lithium carbonate', 'diazepam', 'lorazepam', 'alprazolam',
    'bromazepam', 'chlordiazepoxide', 'clonazepam', 'nitrazepam', 'temazepam', 'zolpidem', 'zopiclone',
    'amitriptyline', 'imipramine', 'clomipramine', 'nortriptyline', 'fluoxetine', 'sertraline', 'paroxetine',
    'citalopram', 'escitalopram', 'fluvoxamine', 'mirtazapine', 'venlafaxine', 'duloxetine', 'trazodone',
    'methylphenidate', 'atomoxetine', 'benzhexol', 'trihexyphenidyl', 'donepezil', 'lamotrigine', 'carbamazepine',
    'valproate', 'valproic', 'valproex'],
  sickle_cell: ['hydroxycarbamide', 'hydroxyurea', 'voxelotor', 'crizanlizumab', 'l-glutamine'],
  hepatitis: ['entecavir', 'sofosbuvir', 'daclatasvir', 'velpatasvir', 'ledipasvir', 'ribavirin', 'peginterferon'],
  sexual_infection: [],
  pregnancy: ['misoprostol', 'mifepristone', 'levonorgestrel', 'medroxyprogesterone'],
  violence: [],
  dependence: ['methadone', 'buprenorphine', 'naltrexone', 'disulfiram'],
  self_harm: [],
};

/**
 * Brand names (lower case) in each class, matched as whole words anywhere in an item, a value or a page line: the
 * originator and the common generic-maker brands of the generics above (WHO prequalified, and those sold in Nigeria).
 */
export const SENSITIVE_BRANDS: Readonly<Record<SensitiveClass, readonly string[]>> = {
  hiv: ['atripla', 'truvada', 'descovy', 'kaletra', 'aluvia', 'biktarvy', 'triumeq', 'combivir', 'trizivir', 'symfi',
    'symfi lo', 'odefsey', 'genvoya', 'stribild', 'juluca', 'dovato', 'complera', 'eviplera', 'epzicom', 'kivexa',
    'epivir', 'retrovir', 'viread', 'vemlidy', 'emtriva', 'ziagen', 'sustiva', 'stocrin', 'viramune', 'isentress',
    'tivicay', 'prezista', 'prezcobix', 'reyataz', 'evotaz', 'norvir', 'intelence', 'edurant', 'selzentry',
    'celsentri', 'fuzeon', 'rukobia', 'cabenuva', 'vocabria', 'apretude', 'delstrigo', 'pifeltro', 'symtuza',
    'cimduo', 'temixys', 'triomune', 'duovir', 'duovir-n', 'lamivir', 'viraday', 'teevir', 'acriptega', 'avonza',
    'tenvir', 'tenvir-em', 'ricovir', 'ricovir-em'],
  tb: ['rifinah', 'rifater', 'rimactane', 'rifadin', 'myambutol', 'sirturo', 'deltyba', 'priftin', 'mycobutin',
    'akurit', 'akurit-4', 'forecox', 'voractiv', 'rimstar', 'rifafour', 'dovprela', 'lamprene', 'trecator'],
  psychiatric: ['largactil', 'haldol', 'serenace', 'modecate', 'zyprexa', 'risperdal', 'seroquel', 'abilify',
    'clozaril', 'stelazine', 'depixol', 'fluanxol', 'clopixol', 'invega', 'geodon', 'orap', 'melleril', 'priadel',
    'camcolit', 'valium', 'ativan', 'xanax', 'lexotan', 'librium', 'rivotril', 'klonopin', 'mogadon', 'restoril',
    'stilnox', 'ambien', 'imovane', 'tryptizol', 'elavil', 'tofranil', 'anafranil', 'prozac', 'zoloft', 'paxil',
    'seroxat', 'celexa', 'cipramil', 'lexapro', 'cipralex', 'luvox', 'faverin', 'remeron', 'effexor', 'cymbalta',
    'desyrel', 'ritalin', 'concerta', 'strattera', 'artane', 'tegretol', 'epilim'],
  sickle_cell: ['hydrea', 'siklos', 'droxia', 'oxbryta', 'adakveo', 'endari', 'niprisan', 'nicosan', 'ciklavit'],
  hepatitis: [],
  sexual_infection: [],
  pregnancy: ['implanon', 'jadelle', 'sayana', 'postinor', 'depo-provera'],
  violence: [],
  dependence: [],
  self_harm: [],
};

/** ICD-11 code prefixes in each class (codes from the diagnosis list's ICD11_TITLES). */
export const SENSITIVE_ICD_PREFIXES: Readonly<Record<SensitiveClass, readonly string[]>> = {
  hiv: ['1C60', '1C61', '1C62'],
  tb: ['1B10', '1B11', '1B12', '1B13', '1B14'],
  psychiatric: ['6'],
  sickle_cell: ['3A51'],
  hepatitis: ['1E50', '1E51'],
  sexual_infection: ['1A6', '1A7', '1A8', '1A9'],
  pregnancy: ['JA', 'JB', 'GA31', 'GB04'],
  violence: ['PJ2'],
  dependence: ['6C4'],
  self_harm: ['MB23', 'PC', 'PD'],
};

/**
 * Words and abbreviations that mark a document sensitive wherever they appear in an item (name, as written, plain
 * text or any field) or a page line: regimens written as abbreviations (TDF/3TC/DTG, RHZE), the conditions, and their
 * tests. Regular-expression fragments, matched as whole words on the comparable form of a text, so all are lower case.
 * 0172's ocr.learning_value_sensitive holds the same three lists (generics, brands, these) and runs them in
 * PostgreSQL's dialect: use only what both read alike (letters, digits, [..], (?:..), |, ?, *, {n,m} and an escaped
 * full stop; no \b, \d or \w). sensitive-classes-sql.spec.ts checks that the lists are the same, and the terms in
 * 0172's database suite are run against both.
 */
export const SENSITIVE_WORD_PATTERNS: readonly string[] = [
  'hiv', 'aids', 'plhiv', 'pvh', 'retroviral', 'rvs', 'r[/-]?v[/-]?d', 'haart', 'art', 'arvs?', 'cd4', 'viral load',
  'prep', 'pep', 'pre-exposure', 'post-exposure',
  'tdf', '3tc', 'dtg', 'efv', 'nvp', 'azt', 'lpv', 'atv', 'tld', 'tle', 'ftc',
  'tb', 'ptb', 'eptb', 'tuberculo[a-z]*', 'genexpert', 'gene xpert', 'afb', 'acid[- ]fast', 'mantoux', 'tuberculin',
  'rhze', 'rhz', 'rh', 'inh', 'dots',
  'psych[a-z]*', 'schizo[a-z]*', 'bipolar', 'depressi[a-z]*', 'mania', 'manic', 'anxiety', 'ssri', 'antipsychotic[a-z]*',
  'sickle[a-z]*', 'scd', 'sca', 'hbss', 'hb ss', 'genotype', 'electrophoresis',
  // v3: shorthand in common use on Nigerian records.
  'plwha', 'plwh', 'pmtct',
  'koch\'?s?', 'anti[- ]?koch[a-z\']*', 'akt[0-9]?',
  'neuropsych[a-z]*', 'mental(?:ly)? ill[a-z]*',
  'hb ?sc', 'hb ?s ?(?:beta|β)[a-z]*',
  // v4, HIV: other spellings, the counselling and testing words, the rapid tests by name.
  'h[ .-]{1,2}i[ .-]{1,2}v', 'immuno[- ]?deficien[a-z]*', '(?:anti[- ]?)?retrovir[a-z]*', 'cd[- ]?4',
  'viral?[- ]?load', 'vl',
  'retro[- ]?(?:[+](?: ?ve)?|- ?ve|pos[a-z]*|neg[a-z]*|reactive)',
  'sero[- ]?(?:positiv|negativ|discordan|concordan|convers)[a-z]*',
  'hts', 'htc', 'vct', 'eid', 'determine', 'uni[- ]?gold', 'stat[- ]?pak', 'western blot',
  'kaposi[a-z\']*', 'cryptococc[a-z]*',
  // Hausa and Yoruba for HIV, as the clinical list of 7 December has them.
  'k\'?anjamau', 'ko[ -]?gbo+[ -]?o*gun',
  // v4, TB: resistant TB, preventive treatment, sites, and the regimens (2RHZE/4RH is rhze and rh beside digits).
  't\\. b', '[mx]dr(?:[- ]?tb)?', '(?:dr|ds|rr)[- ]?tb', 'mtb', 'ltbi', 'tpt', 'ipt', '[136]hp', 'pott\'?s', 'scrofula',
  'miliary',
  '[2-5][- ]?fdc', 'hrze?', 'rhe',
  // v4, mental health and the brain.
  'ocd', 'ptsd', 'adhd', 'autis[a-z]*', 'dementia', 'panic (?:disorder|attack)s?', 'low mood', 'hallucinat[a-z]*',
  'delusion[a-z]*', 'ect',
  // v4, sickle cell.
  'hb[- ]{0,2}[asc] ?[/+]? ?[sc]', 'ha?emoglobinopath[a-z]*', 'vaso[- ]?occlu[a-z]*', 'voc', 'bone pains? cris[ei]s',
  'acute chest syndrome', 'sickling',
  // v4, hepatitis (new class).
  'hepatit[a-z]*', 'hep[- ]?[abcde]', 'h[ .]?b[ .]?[sce][ .-]?a[gb]', 'h[bc]v', 'anti[- ]?hcv',
  // v4, sexually transmitted infections (new class).
  'vdrl', 'tpha', 'rpr', 'syphil[a-z]*', 'gonor?rh?[a-z]*', 'gonococc[a-z]*', 'chlamyd[a-z]*', 'trichomon[a-z]*',
  'st[id]s?', 'genital (?:warts?|herpes|ulcers?|discharge)', '(?:urethral|vaginal) discharge', 'hpv',
  // v4, pregnancy, pregnancy loss, fertility and contraception (new class).
  'pregnan[a-z]*', 'upt', '(?:beta|b|β)?[- ]?hcg', '(?:primi|multi)?gravid[a-z]*', 'g[0-9]{1,2} ?p[0-9]{1,2}',
  'abort[a-z]*', 'miscarr[a-z]*', 'mva', 'evacuation', '(?:in|sub)?fertil[a-z]*', 'ivf',
  'contracept[a-z]*', 'family planning', 'iuc?d', 'cocp',
  // v4, sexual and domestic violence (new class).
  'rape[a-z]*', 'sexual(?:ly)? (?:assault|abuse)[a-z]*', 'defile[a-z]*', 'domestic violence', 'gbv', 'ipv',
  'child abuse', 'fgm',
  // v4, alcohol and drug dependence (new class).
  'alcoholi[a-z]*', 'alcohol (?:use|abuse|dependen[a-z]*|misuse|withdrawal)', 'cocaine', 'cannabis', 'heroin',
  'opioid (?:use|dependen[a-z]*)', 'addict[a-z]*', 'substance (?:use|abuse|misuse)',
  'drug (?:abuse|misuse|dependen[a-z]*)',
  // v4, suicide and self-harm (new class).
  '(?:para ?)?suicid[a-z]*', 'self[- ]?harm[a-z]*', 'overdose',
];

/** A brand as a pattern: its space or hyphen optional ("Duovir-N", "Duovir N", "DuovirN"). */
const brandPattern = (brand: string): string => brand.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/[ -]/g, '[ -]?');

/**
 * A whole word: no letter touches it. A digit may ("DTG50", "2RHZE", "HIV1/2"): since v4 only a letter on either side
 * makes it another word.
 */
const SENSITIVE_WORDS = new RegExp('(?<![a-z])(?:' + [
  ...SENSITIVE_WORD_PATTERNS, ...Object.values(SENSITIVE_BRANDS).flat().map(brandPattern),
].join('|') + ')(?![a-z])');

/** An id on its own (a reading item's, a UUID, a digest) is not text: "it-00000000000afb12" says nothing about AFB. */
const ID_ALONE = /^(?:it-[0-9a-f]{16}(?:-[0-9]+)?|[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9a-f]{32,})$/;

/**
 * A text written one plain way, the same in ocr.learning_value_sensitive (0172), step by step: accents, full-width and
 * raised or lowered characters as plain ones, and the Hausa hooked k as k; invisible characters gone; every dash "-"
 * and every apostrophe "'"; ASCII lower case (and the Greek beta), so no locale matters; one space for any run of
 * white space; and an abbreviation without the full stops inside it ("H.I.V." as "hiv.").
 */
export function comparable(text: string): string {
  return text.replace(/[\u00b4\u0060\u02bc\u2018\u2019]/g, '\'').replace(/[\u0198\u0199]/g, 'k')
    .normalize('NFKD')
    .replace(/[\u0300-\u036f\u00ad\u200b-\u200d\u2060\ufeff]/g, '')
    .replace(/[\u2010-\u2015\u2212]/g, '-')
    .replace(/[A-Z]/g, (letter) => letter.toLowerCase()).replace(/\u0392/g, 'β')
    .replace(/[ \t\n\r\f\v]+/g, ' ')
    .replace(/(?<![a-z0-9])([a-z])\.(?=[a-z](?![a-z]))/g, '$1');
}

const ALL_GENERICS = new Map<string, SensitiveClass>(
  (Object.entries(SENSITIVE_GENERICS) as [SensitiveClass, readonly string[]][])
    .flatMap(([kind, names]) => names.map((name) => [name, kind] as const)));
const GENERIC_NAMES = [...ALL_GENERICS.keys()];
const CODE_OF_TITLE = new Map(ICD11_TITLES.map(([title, code]) => [title, code]));

/**
 * The lists alone, as the database checks them too (0172's ocr.learning_value_sensitive answers the same for any text):
 * a generic name anywhere in the text, or a brand or word pattern as a whole word.
 */
export function textIsSensitive(text: string): boolean {
  const plain = comparable(text);
  if (ID_ALONE.test(plain)) return false;
  return GENERIC_NAMES.some((generic) => plain.includes(generic)) || SENSITIVE_WORDS.test(plain);
}

const strings = (value: unknown): string[] => {
  if (typeof value === 'string') return [value];
  if (Array.isArray(value)) return value.flatMap(strings);
  if (typeof value === 'object' && value !== null) return Object.values(value).flatMap(strings);
  return [];
};

/** The sensitive class a medicine name stands for on the drug list (any part of a combination), or null. */
export function sensitiveMedicine(name: string): SensitiveClass | null {
  const match = matchDrugName(name);
  if (!match) return null;
  const generic = match.generic.toLowerCase();
  const named = GENERIC_NAMES.find((name) => generic.includes(name));
  return named === undefined ? null : ALL_GENERICS.get(named) ?? null;
}

/** The sensitive class a diagnosis name stands for on the ICD-11 list, or null. */
export function sensitiveDiagnosis(name: string): SensitiveClass | null {
  const match = matchDiagnosisName(name);
  const code = match ? CODE_OF_TITLE.get(match.title) : null;
  if (!code) return null;
  for (const [kind, prefixes] of Object.entries(SENSITIVE_ICD_PREFIXES) as [SensitiveClass, readonly string[]][]) {
    if (prefixes.some((prefix) => code.startsWith(prefix))) return kind;
  }
  return null;
}

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value);

/**
 * Whether one reading item (any kind) belongs to a sensitive class: a sensitive word or a sensitive generic name
 * anywhere in it, or its name (a medicine's, a diagnosis's) grounded to a sensitive class on the lists.
 */
export function itemIsSensitive(item: unknown): boolean {
  if (strings(item).some(textIsSensitive)) return true;
  if (!isRecord(item)) return false;
  const fields = isRecord(item.fields) ? item.fields : {};
  const names = [fields.name, item.asWritten].filter((value): value is string =>
    typeof value === 'string' && value.length > 0 && value.length <= 120);
  if (item.kind === 'medicine') return names.some((name) => sensitiveMedicine(name) !== null);
  if (item.kind === 'diagnosis') return names.some((name) => sensitiveDiagnosis(name) !== null);
  return false;
}

/**
 * Whether one value (what a reviewer saved, or a rule's suggestion) stands for a sensitive class: a sensitive word, a
 * sensitive generic name, or a name grounded to a sensitive medicine or diagnosis. A correction to "Lamivudine" on a
 * reading that never named it is sensitive too, so it is never learned or suggested.
 */
export function valueIsSensitive(value: unknown): boolean {
  if (typeof value !== 'string' || !value.trim()) return false;
  if (textIsSensitive(value)) return true;
  return value.length <= 120 && (sensitiveMedicine(value) !== null || sensitiveDiagnosis(value) !== null);
}

/**
 * Whether a reading is sensitive: any item, or any line of its pages (an "ART clinic" heading or an "RVS +ve" line
 * that never became an item). Then it teaches nothing and shows no suggestion.
 */
export function readingIsSensitive(items: readonly unknown[], pageTexts: readonly string[] = []): boolean {
  return items.some(itemIsSensitive) || pageTexts.some(textIsSensitive);
}

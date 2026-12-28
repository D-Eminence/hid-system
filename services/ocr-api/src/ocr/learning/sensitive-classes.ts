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
 *   The six new classes were a clinical recommendation, agreed by the owner and the DPO, 28 December 2026; the four
 *   before them are the owner's own decision (Q43);
 * - every text is written one plain way before it is compared (comparable, below), and a digit touching a word no
 *   longer hides it.
 * v5 (2026-12-28, the second database review of the pull request): more ways of writing all ten classes that both
 * reviews found missing (antiHIV, HIVAb, H/I/V, R V D, Retro screening, cART, antiTB, T/B, AAFB, SSRIs, Haemoglobin SS,
 * ANC, EGA/LMP/EDD, Para 2, ectopic, SGBV, AntiHBs, HSV-2, PID, IVDU, DSH and the rest below), and in ocr-api alone the
 * slips of the pen: a medicine or a listed diagnosis of these classes one letter out ("Zidovudin", "Rifampicn") anywhere
 * in a text (misspeltSensitive, below).
 * v6 (2026-12-28, the review of v5): the words of a page line both lists still missed: more of pregnancy and birth
 * (eclampsia, PPH, PIH, GDM, caesarean, SVD, primip, gestation, GA 32, FHR), mental health (MDD, BPAD, mood disorder,
 * delirium), sickle cell on a haemoglobin line ("Hgb AS", "SS pt"), eMTCT, "Retro clinic", "sero +ve", pelvic inflammatory
 * disease, molested, beaten by, alcohol itself, amphetamines and poison taken. Every name of these classes on the reading
 * lists is now found by the word list alone, inside a line too, so the database finds it as well (a spec checks that).
 * And the plain words of the conditions ("pregnancy", "tuberculosis", "suicide") are looked for one letter out.
 * v7 (2026-12-28, the review of v6): the common look-alikes of HIV and AIDS ("HlV", "H1V", "AlDS"), exposed infants and
 * DBS, the words for key populations, a smear or pregnancy test with its result, "12/40", oxytocin and the other birth
 * medicines, candidiasis, chancroid and LGV, partner treatment, hanging, cut wrists and poisons by name, forced sex, slapped by, injecting
 * drug use, and Hausa and Yoruba words for TB and pregnancy (no speaker of either has checked them yet).
 * THE LIST IS NOT ENOUGH BY ITSELF: each review found words the one before had missed, and the next one will. Before
 * the switch is turned on for real records the owner and the DPO decide whether what it misses is acceptable, or whether
 * staff mark such documents or only named kinds of document are taken.
 * Some words are broad on purpose ("determine", "evacuation", "IVF", which is also intravenous fluid): a false alarm
 * means one document teaches nothing, a miss keeps something private. Never add AS, SS or AC alone: "as" is an
 * ordinary word, and "genotype" covers them on a laboratory form.
 */
import { DIAGNOSIS_ENTRIES, ICD11_TITLES, listKey } from './lists/diagnosis-list';
import { DRUG_ENTRIES, normaliseDrugName } from './lists/drug-list';
import { withoutSalts } from './listed-names';
import { LAB_ENTRIES } from './lists/lab-list';
import { letterCount } from './lists/list-match';

export const SENSITIVE_CLASSES_VERSION = 'hid.ocr.sensitive/v7';

export type SensitiveClass = 'hiv' | 'tb' | 'psychiatric' | 'sickle_cell'
  // v4: these six, agreed by the owner and the DPO, 28 December 2026 (above).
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
  pregnancy: ['misoprostol', 'mifepristone', 'levonorgestrel', 'medroxyprogesterone', 'clomiphene', 'clomifene',
    'oxytocin', 'ergometrine', 'carbetocin', 'dinoprostone'],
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
  pregnancy: ['cytotec', 'implanon', 'jadelle', 'sayana', 'postinor', 'depo-provera', 'noristerat', 'microgynon', 'clomid'],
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
  '(?:anti)?h[il1|]v(?:a[bg]|s|pos[a-z]*|neg[a-z]*)?', 'a[il1|]ds', 'plw?hiv', 'pvh', 'retroviral', 'rvs',
  'r[ ./-]{0,2}v[ ./-]{0,2}d', 'haart', 'c?art', 'arvs?', 'cd4', 'viral load',
  'prep', 'pep', 'pre-exposure', 'post-exposure',
  'tdf', '3tc', 'dtg', 'efv', 'nvp', 'azt', 'lpv', 'atv', 'tld', 'tle', 'ftc',
  '(?:anti)?tb', 'ptb', 'eptb', '(?:anti[- ]?)?tuberc[a-z]*', 'genexpert', 'gene xpert', 'a?afb', 'acid[- ]fast', 'mantoux',
  'rhze', 'rhz', 'rh', 'inh', 'dots',
  'psych[a-z]*', 'schizo[a-z]*', 'bipolar', 'depres[a-z]*', 'mania', 'manic', 'anxiety', 's[sn]ris?', 'antipsychotic[a-z]*',
  'sickle[a-z]*', 'scd', 'sca', 'hbss', 'hb ss', 'genotype', 'electrophoresis',
  // v3: shorthand in common use on Nigerian records.
  'plwha', 'plwh', '(?:pm|em|m)tct',
  'koch\'?s?', 'anti[- ]?koch[a-z\']*', 'akt[0-9]?',
  'neuropsych[a-z]*', 'mental(?:ly)? (?:ill|disorder|health)[a-z]*',
  'hb ?sc', 'hb ?s ?(?:beta|β)[a-z]*',
  // v4, HIV: other spellings, the counselling and testing words, the rapid tests by name.
  'h[ ./-]{1,2}[il1|][ ./-]{1,2}v', 'immuno[- ]?deficien[a-z]*', '(?:anti[- ]?)?retrovir[a-z]*', 'cd[- ]?4',
  'viral?[- ]?load', 'vl',
  'retro[-: ]{0,3}(?:[+](?: ?ve)?|- ?ve|pos[a-z]*|neg[a-z]*|(?:non[- ]?)?reactive|screen[a-z]*|test[a-z]*|status|clinic)',
  'sero[- ]{0,2}(?:[+](?: ?ve)?|- ?ve)',
  'sero[- ]?(?:pos|neg|discordan|concordan|convers)[a-z]*',
  'hts', 'htc', 'vct', 'eid', 'determine', 'uni[- ]?gold', 'stat[- ]?pak', 'western blot',
  'kaposi[a-z\']*', 'cryptococc[a-z]*',
  // Hausa and Yoruba for HIV, as the clinical list of 7 December has them.
  'k\'?anjamau', 'ko[ -]?gbo+[ -]?o*gun',
  // v4, TB: resistant TB, preventive treatment, sites, and the regimens (2RHZE/4RH is rhze and rh beside digits).
  't\\. b', '[mx]dr(?:[- ]?tb)?', '(?:dr|ds|rr)[- ]?tb', 'mtb', 'ltbi', 'tpt', 'ipt', '[136]hp', 'pott\'?s', 'scrofula',
  'miliary',
  '[2-5][- ]?fdc', 'e?hrze?', 'rhe',
  // v4, mental health and the brain.
  'ocd', 'ptsd', 'adhd', 'autis[a-z]*', 'dementia', 'panic (?:disorder|attack)s?', 'low mood', 'hallucinat[a-z]*',
  'delusion[a-z]*', 'ect',
  // v4, sickle cell.
  'hg?b[-:. ]{0,3}[asc] ?[/+]? ?[sc]', 'ha?emoglobinopath[a-z]*', 'vaso[- ]?occlu[a-z]*', 'voc', 'bone pains? cris[ei]s',
  'acute chest syndrome', 'sickling',
  // v4, hepatitis (new class).
  'hepatit[a-z]*', 'hep[-. ]{0,3}[abcde]', '(?:anti[- ]?)?h[ .]?b[ .]?[sce][ .-]?a[gb]',
  '(?:anti[- ]?)?h[bc]v(?:[- ]?a[bg]|s)?',
  // v4, sexually transmitted infections (new class).
  'vdrl', 'tpha', 'rpr', 'syphil[a-z]*', 'gonor?rh?[a-z]*', 'gonococc[a-z]*', 'chlamyd[a-z]*', 'trichomon[a-z]*',
  'st[id]s?', 'genital (?:warts?|herpes|ulcers?|discharge)', '(?:urethral|vaginal|penile) discharge', 'hpv',
  // v4, pregnancy, pregnancy loss, fertility and contraception (new class).
  'pregnan[a-z]*', 'upt', '(?:beta|b|β)?[- ]?hcg', '(?:primi|multi)?gravid[a-z]*', 'g[0-9]{1,2} ?p[0-9]{1,2}',
  'abort[a-z]*', 'miscarr[a-z]*', 'mva', 'evacuation', '(?:in|sub)?fertil[a-z]*', 'ivf',
  'contracept[a-z]*', 'family planning', 'iuc?d', 'cocp',
  // v4, sexual and domestic violence (new class).
  'rape[a-z]*', 'sexual(?:ly)? (?:assault|abuse|violen|violat)[a-z]*', 'defile[a-z]*', 'domestic violence', 's?gbv',
  'ipv', 'child abuse', 'fgm',
  // v4, alcohol and drug dependence (new class).
  'alcoholi[a-z]*', 'alcohol (?:use|abuse|dependen[a-z]*|misuse|withdrawal)', 'cocaine', 'cannabis', 'heroin',
  'opi(?:oid|ate)s? (?:use|dependen[a-z]*)', 'addict[a-z]*', 'substance (?:use|abuse|misuse)',
  'drug (?:abuse|misuse|dependen[a-z]*)',
  // v4, suicide and self-harm (new class).
  '(?:para ?)?suicid[a-z]*', 'self[- ]?(?:harm|poison|inflict)[a-z]*', 'overdos[a-z]*',
  // v5, HIV and TB: single drugs by their short names, drugs and tests by theirs.
  'd4t', 'ddi', 'taf', 'rtv', 't[ /]b', 'zn stain[a-z]*', 'ziehl[- ]?neelsen',
  // v5, sickle cell: written on a haemoglobin line, or as the disease alone.
  'ha?emoglobin[-: ]{1,3}[asc]?[sc]', 'hb[-:. ]{0,3}type[-: ]{1,3}[asc][sc]', 's[sc] (?:disease|pts?|patients?)',
  // v5, hepatitis: antibodies to one antigen (HBs on its own is also haemoglobin S).
  '(?:anti[- ]?)?hb[sce]',
  // v5, sexually transmitted infections.
  'venereal[a-z]*', 'hsv(?:[- ]?[12])?', 'pid',
  // v5, pregnancy and contraception. "Para" is also short for paracetamol, so only a number alone, or n+m, after it.
  'anc', '(?:ante|post)[- ]?natal[a-z]*', 'cyesis', 'preg(?:[- ]?test)?', 'ega', 'lmp', 'edd', 'ectopic[a-z]*',
  'para ?[0-9]{1,2}(?: ?[+]|(?! ?[0-9a-z/-]|[.][0-9]))', 'depo(?![- ]?medrol)',
  // v5, violence.
  'intimate partner violence', 'gender[- ]?based violence',
  // v5, dependence: any "abuse" or "misuse" (of tramadol, codeine, a child).
  '(?:ab|mis)us(?:e|ed|er|ers|ing|ive)', 'ivdus?', 'indian hemp', 'mari[jh]uana',
  // v5, self-harm.
  'dsh',
  // v6, mental health.
  'mdd', 'bpad', 'mood disorders?', 'deliri[a-z]*', 'gad',
  // v6, sickle cell: haemoglobin S alone, and the ways the word is misspelt.
  'hg?b[-:. ]{0,3}s', 'si(?:ckel|cle|kle)[a-z]*',
  // v6, sexually transmitted infections.
  'pelvic inflam[a-z]*',
  // v6, pregnancy and birth. "C/S" alone is also culture and sensitivity, so only beside a word that says which.
  '(?:pre[- ]?)?eclamp[a-z]*', 'pph', 'aph', 'pih', 'gdm', 'p?prom', '(?:ante|post|peri|intra)[- ]?part(?:um|al)',
  'preterm (?:labou?r|deliver[a-z]*|birth)', 'premature rupture', 'ca?es[ae]r[a-z]*', 'lscs', 'svd',
  '(?:booked for|elective|emergency|previous|repeat) c/s', 'still[- ]?birth[a-z]*', 'iufd', 'gestation[a-z]*',
  'ga[: ]{0,2}[0-9]{1,2}', 'fhr', 'fo?etal', 'primip[a-z]*', 'multip(?:ar(?:a|ous|ity))?', 'p[0-9]{1,2} ?[+] ?[0-9]',
  'trimester', 'labou?r (?:ward|room|pains?)',
  // v6, violence.
  'molest[a-z]*', '(?:beaten|battered|hit|slapped|punched|kicked|strangled|attacked) by', 'assault[a-z]*',
  // v6, dependence: alcohol itself, but not on a swab or a wipe.
  'alcohol(?![- ]?(?:swab|wipe|gel|rub|pad|based|free|spirit))', 'etoh', '(?:meth)?amphetamines?',
  // v6, self-harm: a poison taken, and the pesticide by the name it is sold under.
  '(?:took|drank|drunk|swallowed|ingested|ingestion of) (?:[a-z0-9]+ ){0,3}(?:poison|pesticide|insecticide|rodenticide|bleach|kerosene|petrol)',
  'sniper',
  // v7, HIV and TB: exposed infants, testing, key populations, a smear with its result, and the Hausa for TB.
  'exposed (?:infant|baby|babies|child)[a-z]*', 'hei', 'dbs', 'pitc', 'msm', 'fsw', 'pwid', 'sex work[a-z]*',
  '(?:sputum )?smear[: ]{0,2}(?:[+](?: ?ve)?|- ?ve|pos[a-z]*|neg[a-z]*)', 'sputum smear[a-z]*', 'tar[iy]n fuka',
  // v7, mental health. Aro is the psychiatric hospital at Abeokuta.
  'hear(?:s|ing)? voices', 'aro',
  // v7, sexually transmitted infections.
  'chancr[a-z]*', 'lgv', 'candid[ai][a-z]*', 'partners? (?:to be )?(?:treat|notif|trac)[a-z]*',
  // v7, pregnancy and birth: a pregnancy test with its result, weeks of forty, and the Hausa and Yoruba.
  'pt ?(?:[+](?: ?ve)?|- ?ve|pos(?:itive)?|neg(?:ative)?)', '(?:[4-9]|[123][0-9]|4[0-2]) ?/ ?40(?![0-9])', 'c[- ]?sections?', 'e[ml]cs', 'lochia',
  'amenorr[a-z]*', 'missed (?:[a-z]+ )?periods?', 'sperm[a-z]*', 'semen', 'juna biyu', 'oyun',
  // v7, violence.
  'forced sex[a-z]*', 'nai', 'non[- ]?accidental',
  // v7, dependence.
  'inject(?:s|ed|ing)? drugs?', 'drug users?', 'crystal meth', 'rehab',
  // v7, self-harm.
  'hang(?:ed|ing)', '(?:want(?:s|ed)?|wish(?:es|ed)?) to die', '(?:cuts?|slit|slashed) (?:[a-z]+ )?wrists?', 'rat poison',
  'organo[- ]?phosph[a-z]*', 'op poison[a-z]*',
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

const GENERIC_NAMES: readonly string[] = [...new Set(Object.values(SENSITIVE_GENERICS).flat())];

/**
 * The lists alone, as the database checks them too (0172's ocr.learning_value_sensitive answers the same for any text):
 * a generic name anywhere in the text, or a brand or word pattern as a whole word.
 */
export function textIsSensitive(text: string): boolean {
  const plain = comparable(text);
  if (ID_ALONE.test(plain)) return false;
  return GENERIC_NAMES.some((generic) => plain.includes(generic)) || SENSITIVE_WORDS.test(plain);
}

/*
 * Names one letter out (v5; ocr-api alone, as it needs the reading lists). A reading of handwriting, or a hurried
 * correction, writes "Zidovudin" or "Rifampicn", which no list of whole words finds. The names of these classes (the
 * generics and brands above, and every name the reading lists know that stands for one of them, medicine or diagnosis)
 * are indexed once by what is left when one letter is dropped, so a text is looked up word by word in a few
 * microseconds, whatever the size of the lists: one letter dropped, added or changed, or two neighbours swapped, is
 * found. The plain words of the conditions are there too. Names under 7 letters are too short to guess at, and a word or
 * name the lists know as something else (an ordinary medicine, diagnosis or test) is never taken for a slip.
 */
const NEAR_MIN_LETTERS = 7;
/** The longest name looked up whole; every listed name is shorter. */
const LONGEST_NAME = 120;

const without = (text: string, at: number) => text.slice(0, at) + text.slice(at + 1);
const compact = (text: string) => text.replace(/ /g, '');

const isSensitiveGeneric = (generic: string): boolean => {
  const plain = generic.toLowerCase();
  return GENERIC_NAMES.some((name) => plain.includes(name));
};
const isSensitiveCode = (code: string | null | undefined): boolean => typeof code === 'string'
  && Object.values(SENSITIVE_ICD_PREFIXES).flat().some((prefix) => code.startsWith(prefix));

class NearIndex {
  private readonly listed = new Set<string>();
  private readonly shortened = new Set<string>();

  constructor(names: Iterable<string>, private readonly ordinary: ReadonlySet<string>) {
    for (const name of names) {
      if (ordinary.has(name)) continue;
      this.listed.add(name);
      if (letterCount(name) < NEAR_MIN_LETTERS) continue;
      for (let at = 0; at < name.length; at += 1) this.shortened.add(without(name, at));
    }
  }

  /** Whether a name is one of these as it is. */
  names(name: string): boolean { return this.listed.has(name); }

  /** Whether a name is one of these, or one slip away. */
  has(name: string): boolean {
    if (this.listed.has(name)) return true;
    if (letterCount(name) < NEAR_MIN_LETTERS - 1 || name.length > LONGEST_NAME || this.ordinary.has(name)) return false;
    if (this.shortened.has(name)) return true;
    for (let at = 0; at < name.length; at += 1) {
      const rest = without(name, at);
      if (this.shortened.has(rest) || this.listed.has(rest)) return true;
    }
    return false;
  }
}

const CODE_OF_TITLE = new Map(ICD11_TITLES.map(([title, code]) => [title, code]));
const LISTED = [
  ...DRUG_ENTRIES.map(({ key, value }) => ({ key, sensitive: isSensitiveGeneric(value.generic) })),
  ...DIAGNOSIS_ENTRIES.map(({ key, target }) => ({ key, sensitive: isSensitiveCode(CODE_OF_TITLE.get(target)) })),
  ...LAB_ENTRIES.map(({ key }) => ({ key, sensitive: textIsSensitive(key) })),
];
const SENSITIVE_LISTED = LISTED.filter((entry) => entry.sensitive).map((entry) => entry.key);
const ORDINARY_LISTED = LISTED.filter((entry) => !entry.sensitive).map((entry) => entry.key);

/**
 * Ordinary words one slip away from a brand or a condition (Modecate, Abilify, Ambien, Stocrin, Ritalin, Concerta,
 * Complera, depression): with every ordinary word of the lists, no slip is guessed for them.
 */
const ORDINARY_LOOKALIKES = ['moderate', 'ability', 'ambient', 'storing', 'italian', 'concert', 'compiler',
  'expression', 'repression'];
const ORDINARY_WORDS = new Set([...ORDINARY_LOOKALIKES,
  ...ORDINARY_LISTED.flatMap((name) => name.split(/[^a-z]+/)).filter((word) => !textIsSensitive(word))]);

/** The plain words of the conditions (v6), as they are written in full; one slip away from no ordinary word. */
const CONDITION_WORDS = ['pregnancy', 'pregnant', 'miscarriage', 'abortion', 'eclampsia', 'caesarean', 'postpartum',
  'antenatal', 'postnatal', 'stillbirth', 'contraceptive', 'contraception', 'depression', 'schizophrenia', 'psychosis',
  'psychiatric', 'dementia', 'delirium', 'tuberculosis', 'retroviral', 'antiretroviral', 'hepatitis', 'chlamydia',
  'syphilis', 'gonorrhoea', 'gonorrhea', 'trichomoniasis', 'genotype', 'cannabis', 'marijuana', 'cocaine', 'alcoholic',
  'alcoholism', 'suicide', 'suicidal', 'overdose', 'assault'];

const NEAR_WORDS = new NearIndex([...GENERIC_NAMES, ...CONDITION_WORDS, ...Object.values(SENSITIVE_BRANDS).flat(),
  ...SENSITIVE_LISTED].filter((name) => /^[a-z]+$/.test(name)), ORDINARY_WORDS);
const NEAR_NAMES = new NearIndex(SENSITIVE_LISTED.flatMap((name) => [name, compact(name)]),
  new Set(ORDINARY_LISTED.flatMap((name) => [name, compact(name)])));

/** Whether any word of a text is a medicine or condition of these classes with one slip of the pen in it. */
export function misspeltSensitive(text: string): boolean {
  let before = '';
  for (const [word] of comparable(text).matchAll(/[a-z]+/g)) {
    if (word.length <= 60) {
      if (NEAR_WORDS.has(word)) return true;
      // One name with a gap in it ("Nevira pine"): both parts together, unless either is a word of its own.
      if (before && before.length + word.length >= NEAR_MIN_LETTERS && !ORDINARY_WORDS.has(before)
        && !ORDINARY_WORDS.has(word) && NEAR_WORDS.names(before + word)) return true;
    }
    before = word.length <= 60 ? word : '';
  }
  return false;
}

/** Whether a whole text is a name the reading lists know (a medicine or a diagnosis) of these classes, or a slip of one. */
export function listedSensitive(text: string): boolean {
  if (text.length > LONGEST_NAME) return false;
  const drug = normaliseDrugName(text);
  const name = listKey(text);
  return [drug, withoutSalts(drug), name].some((key) => /[a-z]/.test(key) && (NEAR_NAMES.has(key) || NEAR_NAMES.has(compact(key))));
}

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value);

/**
 * Whether one value (read, saved, or suggested by a rule) touches a sensitive class: a sensitive word or generic name
 * in it, a slip of one, or a name the reading lists ground to one. A correction to "Lamivudine" on a reading that never
 * named it is sensitive too, so it is never learned or suggested.
 */
export function valueIsSensitive(value: unknown): boolean {
  if (typeof value !== 'string' || !value.trim()) return false;
  return textIsSensitive(value) || (!ID_ALONE.test(comparable(value))
    && (misspeltSensitive(value) || listedSensitive(value)));
}

/** The words of a field's name: "hivStatus" is "hiv Status" ("hiv_status" the check reads as it is). */
const keyWords = (key: string): string => key.replace(/([a-z0-9])([A-Z])/g, '$1 $2');

/**
 * Every text in a value, however deep, one at a time (no recursion, so no depth is too deep to look at), and the names of
 * its fields, which a request may choose for itself ("hiv_status").
 */
export function* textsOf(value: unknown): Generator<string> {
  const waiting: unknown[] = [value];
  while (waiting.length > 0) {
    const next = waiting.pop();
    if (typeof next === 'string') yield next;
    else if (Array.isArray(next)) for (let at = next.length - 1; at >= 0; at -= 1) waiting.push(next[at]);
    else if (isRecord(next)) {
      for (const key of Object.keys(next).reverse()) waiting.push(next[key], keyWords(key));
    }
  }
}

/** Whether one reading item (any kind) belongs to a sensitive class: any text of it, whatever the field. */
export function itemIsSensitive(item: unknown): boolean {
  for (const text of textsOf(item)) if (valueIsSensitive(text)) return true;
  return false;
}

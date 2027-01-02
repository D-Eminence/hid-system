/**
 * Sensitive classes the OCR learning rules never cover (owner decision Q43 of 2026-11-11): ARVs and HIV, TB,
 * psychiatric, sickle cell, since v4 six more and since v9 four more (below). A reading holding any item of these classes stores no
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
 * neurodevelopmental), sickle cell 3A51; the codes of v9's classes are on SENSITIVE_ICD_PREFIXES. v3 (2026-12-26) extended the word list with shorthand in common use on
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
 * v8 (2026-12-28, two clinical reviews, of v6 and v7): the everyday Nigerian ways of writing all ten classes that both
 * missed (RVI, Retro: NR, Tenolam-E, G4P2A1, in labour, C/S x2, FNPH, G/type, the local-language names, poisons by
 * name), more medicines and brands, and an exclusion after words that also say something ordinary (O Rh positive, IVF
 * N/S, salbutamol inh, ANC as a neutrophil count, hit by a car, smear +ve for mp, BP 112/40). A WORD THAT IS ALSO A
 * PLACE, A PERSON OR A HOSPITAL IS NEVER LISTED ALONE (Idu, Ngu, Venerable, Immaculate Conception, and v7's Aro, now only
 * where it means the psychiatric hospital): it would silence every page of that hospital. Two are, as the everyday words
 * for the injection and for pregnancy: Depo, also a man's name, and Oyun, also a place in Kwara (left alone before LGA,
 * Kwara, road). Nor is "rehab" any more, which is as often physiotherapy. An exclusion names what is ordinary and never
 * just "on", "at" or a number, which a sensitive line has as often ("PT positive today", "hanged at home", "HEI 12
 * weeks"). A pattern whose every match another one finds as well is gone.
 * A SMEAR WITH ITS RESULT IS SENSITIVE WHATEVER IT IS OF, a malaria smear too ("MP smear neg"), but for a result "for MP":
 * it is often all that finds another result in the same line ("PT result +ve, MP smear neg", "Sputum sample: thick smear
 * pos"). "10/40" IS SENSITIVE ON PURPOSE, as ten weeks: it is a medicine's two strengths only directly before mg. A word
 * after it is often the next medicine or complaint ("10/40 Tab folic acid 5mg od", "10/40 daily vomiting").
 * Left out as too ambiguous: LAM and p24 alone, HCT, ASD, NVD, OPP, OCP, BTL, PET, CPD, IOL, "paracetamol OD".
 * THE LIST IS NOT ENOUGH BY ITSELF: each review found words the one before had missed, and the next one will. Before
 * the switch is turned on for real records the owner and the DPO decide whether what it misses is acceptable, or whether
 * staff mark such documents or only named kinds of document are taken.
 * v9 (2027-01-02): FOUR MORE CLASSES, the owner's answer of that day: cancer; genetic and family illness;
 * epilepsy; erectile dysfunction. Each with its medicines and brands, tests, treatments and everyday words.
 * Choices made on the broad side, easy to take back one by one:
 * - what is only looked for counts as the illness (a PSA, a biopsy, histology, a Pap smear, a breast lump, an EEG, a
 *   karyotype), as a test for HIV always did;
 * - a convulsion counts as epilepsy, a child's febrile one too, and G6PD as a genetic illness;
 * - THE FAMILY'S ILLNESSES ARE ANY LINE OF FAMILY HISTORY, whatever it says ("FHx: DM", "FHx nil", the printed heading
 *   of a clerking sheet): they are the illnesses of people nobody asked. So a full clerking sheet rarely teaches;
 * - A FORM THAT PRINTS ONE OF THESE WORDS TEACHES NOTHING, whatever is ticked on it: a request form or letterhead with
 *   Histology, Biopsy, PSA, G6PD or EEG, a history form with Epilepsy. So does a note that denies one ("no convulsion").
 *   Prescriptions, and the request forms and results without such a word, still teach;
 * - medicines used for other illnesses too are in (methotrexate, phenobarbital, sildenafil, testosterone);
 * - birth defects by their own names (cleft lip, spina bifida) are not in; "congenital" and "birth defect" are.
 * Left out as too ambiguous: fitting alone, ED alone (also the emergency department), METs, CaP (also Cap., a capsule),
 * Ca alone (also calcium), chop, gabapentin and pregabalin (mostly for pain), finasteride and an enlarged prostate,
 * cerebral palsy.
 * Some words are broad on purpose ("determine", "evacuation", "PID", which is also a patient's number): a false alarm
 * means one document teaches nothing, a miss keeps something private. Never add AS, SS or AC alone: "as" is an
 * ordinary word, and "genotype" covers them on a laboratory form.
 */
import { DIAGNOSIS_ENTRIES, ICD11_TITLES, listKey } from './lists/diagnosis-list';
import { DRUG_ENTRIES, normaliseDrugName } from './lists/drug-list';
import { withoutSalts } from './listed-names';
import { LAB_ENTRIES } from './lists/lab-list';
import { letterCount } from './lists/list-match';

export const SENSITIVE_CLASSES_VERSION = 'hid.ocr.sensitive/v9';

export type SensitiveClass = 'hiv' | 'tb' | 'psychiatric' | 'sickle_cell'
  // v4: these six, agreed by the owner and the DPO, 28 December 2026 (above).
  | 'hepatitis' | 'sexual_infection' | 'pregnancy' | 'violence' | 'dependence' | 'self_harm'
  // v9: these four, the owner's answer of 2 January 2027 (above).
  | 'cancer' | 'genetic_family' | 'epilepsy' | 'sexual_function';

/** Generic names (lower case, as the drug list spells them) in each class. */
export const SENSITIVE_GENERICS: Readonly<Record<SensitiveClass, readonly string[]>> = {
  hiv: ['abacavir', 'atazanavir', 'bictegravir', 'cabotegravir', 'darunavir', 'didanosine', 'dolutegravir',
    'efavirenz', 'emtricitabine', 'etravirine', 'lamivudine', 'lopinavir', 'nevirapine', 'raltegravir', 'rilpivirine',
    'ritonavir', 'stavudine', 'tenofovir', 'tenofovir disoproxil', 'tenofovir alafenamide', 'zidovudine',
    'doravirine', 'fostemsavir', 'maraviroc', 'enfuvirtide', 'indinavir', 'saquinavir', 'nelfinavir', 'fosamprenavir',
    'elvitegravir', 'lenacapavir', 'islatravir', 'tipranavir', 'dapivirine'],
  tb: ['isoniazid', 'rifampicin', 'rifampin', 'rifapentine', 'rifabutin', 'pyrazinamide', 'ethambutol', 'streptomycin',
    'bedaquiline', 'delamanid', 'pretomanid', 'cycloserine', 'terizidone', 'ethionamide', 'prothionamide',
    'para-aminosalicylic acid', 'aminosalicylic acid', 'capreomycin', 'kanamycin', 'clofazimine', 'thioacetazone',
    'linezolid'],
  psychiatric: ['haloperidol', 'chlorpromazine', 'fluphenazine', 'olanzapine', 'risperidone', 'quetiapine',
    'aripiprazole', 'clozapine', 'trifluoperazine', 'flupentixol', 'zuclopenthixol', 'sulpiride', 'amisulpride',
    'paliperidone', 'ziprasidone', 'pimozide', 'perphenazine', 'thioridazine', 'lithium', 'lithium carbonate',
    'diazepam', 'lorazepam', 'alprazolam', 'bromazepam', 'chlordiazepoxide', 'clonazepam', 'nitrazepam', 'temazepam',
    'zolpidem', 'zopiclone', 'amitriptyline', 'imipramine', 'clomipramine', 'nortriptyline', 'fluoxetine',
    'sertraline', 'paroxetine', 'citalopram', 'escitalopram', 'fluvoxamine', 'mirtazapine', 'venlafaxine',
    'duloxetine', 'trazodone', 'methylphenidate', 'atomoxetine', 'benzhexol', 'trihexyphenidyl', 'donepezil',
    'lamotrigine', 'carbamazepine', 'valproate', 'valproic', 'valproex', 'midazolam', 'bupropion', 'buspirone',
    'dosulepin', 'dothiepin', 'doxepin', 'maprotiline', 'mianserin', 'vortioxetine', 'memantine', 'rivastigmine',
    'galantamine', 'biperiden'],
  sickle_cell: ['hydroxycarbamide', 'hydroxyurea', 'voxelotor', 'crizanlizumab', 'l-glutamine'],
  hepatitis: ['entecavir', 'sofosbuvir', 'daclatasvir', 'velpatasvir', 'ledipasvir', 'ribavirin', 'peginterferon',
    'adefovir', 'telbivudine', 'voxilaprevir', 'glecaprevir', 'pibrentasvir', 'elbasvir', 'grazoprevir', 'simeprevir',
    'ravidasvir'],
  sexual_infection: [],
  pregnancy: ['misoprostol', 'mifepristone', 'levonorgestrel', 'medroxyprogesterone', 'clomiphene', 'clomifene',
    'oxytocin', 'ergometrine', 'carbetocin', 'dinoprostone', 'letrozole', 'dydrogesterone', 'norethisterone'],
  violence: [],
  dependence: ['methadone', 'buprenorphine', 'naltrexone', 'disulfiram', 'acamprosate', 'naloxone'],
  self_harm: [],
  cancer: ['anastrozole', 'exemestane', 'fulvestrant', 'tamoxifen', 'bicalutamide', 'flutamide', 'nilutamide',
    'enzalutamide', 'apalutamide', 'abiraterone', 'degarelix', 'goserelin', 'leuprorelin', 'leuprolide',
    'triptorelin', 'buserelin', 'megestrol', 'diethylstilbestrol', 'stilboestrol', 'bleomycin', 'busulfan', 'busulphan', 'capecitabine',
    'carboplatin', 'cisplatin', 'oxaliplatin', 'chlorambucil', 'chlormethine', 'mechlorethamine', 'cyclophosphamide', 'ifosfamide',
    'melphalan', 'bendamustine', 'lomustine', 'carmustine', 'temozolomide', 'dacarbazine', 'procarbazine',
    'cytarabine', 'azacitidine', 'decitabine', 'gemcitabine', 'fludarabine', 'cladribine', 'fluorouracil',
    'mercaptopurine', 'tioguanine', 'thioguanine', 'methotrexate', 'pemetrexed', 'daunorubicin', 'doxorubicin', 'epirubicin',
    'idarubicin', 'mitoxantrone', 'mitomycin', 'actinomycin', 'asparaginase', 'pegaspargase', 'docetaxel',
    'paclitaxel', 'cabazitaxel', 'etoposide', 'irinotecan', 'topotecan', 'vinblastine', 'vincristine', 'vinorelbine',
    'eribulin', 'imatinib', 'nilotinib', 'dasatinib', 'erlotinib', 'gefitinib', 'osimertinib', 'lapatinib',
    'sorafenib', 'sunitinib', 'ibrutinib', 'palbociclib', 'ribociclib', 'olaparib', 'bortezomib', 'lenalidomide',
    'thalidomide', 'trastuzumab', 'pertuzumab', 'bevacizumab', 'rituximab', 'cetuximab', 'pembrolizumab', 'nivolumab',
    'atezolizumab', 'mitotane', 'mesna', 'filgrastim', 'zoledronic acid'],
  genetic_family: [],
  epilepsy: ['phenytoin', 'phenobarbital', 'phenobarbitone', 'primidone', 'ethosuximide', 'levetiracetam',
    'brivaracetam', 'topiramate', 'oxcarbazepine', 'eslicarbazepine', 'vigabatrin', 'lacosamide', 'clobazam',
    'zonisamide', 'perampanel', 'rufinamide', 'paraldehyde'],
  sexual_function: ['sildenafil', 'tadalafil', 'vardenafil', 'avanafil', 'dapoxetine', 'alprostadil', 'yohimbine',
    'testosterone'],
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
    'tenvir', 'tenvir-em', 'ricovir', 'ricovir-em', 'tenolam', 'tenolam-e', 'lazid', 'lazid-n', 'zidolam',
    'zidolam-n', 'nevimune', 'lopimune', 'synthivan', 'abamune', 'zidovir', 'efavir', 'telura', 'atroiza', 'odimune',
    'sunlenca', 'yeztugo', 'q-tib'],
  tb: ['rifinah', 'rifater', 'rimactane', 'rifadin', 'myambutol', 'sirturo', 'deltyba', 'priftin', 'mycobutin',
    'akurit', 'akurit-4', 'forecox', 'voractiv', 'rimstar', 'rifafour', 'dovprela', 'lamprene', 'trecator',
    'rimactazid', 'r-cinex', 'myrin', 'myrin-p'],
  psychiatric: ['largactil', 'haldol', 'serenace', 'modecate', 'zyprexa', 'risperdal', 'seroquel', 'abilify',
    'clozaril', 'stelazine', 'depixol', 'fluanxol', 'clopixol', 'invega', 'geodon', 'orap', 'melleril', 'priadel',
    'camcolit', 'valium', 'ativan', 'xanax', 'lexotan', 'librium', 'rivotril', 'klonopin', 'mogadon', 'restoril',
    'stilnox', 'ambien', 'imovane', 'tryptizol', 'elavil', 'tofranil', 'anafranil', 'prozac', 'zoloft', 'paxil',
    'seroxat', 'celexa', 'cipramil', 'lexapro', 'cipralex', 'luvox', 'faverin', 'remeron', 'effexor', 'cymbalta',
    'desyrel', 'ritalin', 'concerta', 'strattera', 'artane', 'tegretol', 'epilim', 'lexotanil', 'rohypnol',
    'dormicum', 'oleanz', 'sizodon', 'nexito', 'prodep', 'qutipin', 'lonazep', 'wellbutrin', 'aricept', 'exelon',
    'ebixa', 'lexo', 'swinol', 'refnol', 'exol', 'exol-5'],
  sickle_cell: ['hydrea', 'siklos', 'droxia', 'oxbryta', 'adakveo', 'endari', 'niprisan', 'nicosan', 'ciklavit',
    'paludrine'],
  hepatitis: ['baraclude', 'zeffix', 'hepsera', 'sovaldi', 'harvoni', 'epclusa', 'maviret', 'mavyret', 'zepatier',
    'vosevi', 'pegasys'],
  sexual_infection: [],
  pregnancy: ['cytotec', 'implanon', 'jadelle', 'sayana', 'postinor', 'depo-provera', 'noristerat', 'microgynon',
    'clomid', 'pregnacare', 'pregnavit', 'elevit', 'syntocinon', 'syntometrine', 'pitocin', 'misoclear', 'miso-fem',
    'mistol', 'mifepack', 'mariprist', 'evabon', 'medabon', 'vanprazol', 'cyclogest', 'utrogestan', 'duphaston',
    'nexplanon', 'levoplant', 'norplant', 'mirena', 'primolut', 'levofem', 'microlut', 'postpill', 'rhogam',
    'gravindex'],
  violence: [],
  dependence: ['suboxone', 'subutex', 'antabuse', 'campral'],
  self_harm: [],
  cancer: ['zoladex', 'casodex', 'nolvadex', 'arimidex', 'aromasin', 'xeloda', 'herceptin', 'glivec', 'gleevec',
    'taxol', 'taxotere', 'endoxan', 'cytoxan', 'adriamycin', 'adriblastina', 'lupron', 'eligard', 'decapeptyl',
    'zometa', 'avastin', 'zytiga', 'xtandi', 'mabthera', 'rituxan', 'faslodex', 'leukeran', 'myleran', 'alkeran',
    'velcade', 'revlimid', 'nexavar', 'sutent', 'tarceva', 'iressa', 'keytruda', 'opdivo', 'tecentriq', 'kadcyla',
    'perjeta', 'ibrance', 'tasigna', 'sprycel', 'eloxatin', 'gemzar', 'camptosar', 'campto', 'oncovin', 'hycamtin',
    'temodal', 'temodar', 'purinethol', 'imbruvica', 'lynparza', 'tagrisso', 'erleada', 'holoxan', 'navelbine',
    'neupogen'],
  genetic_family: [],
  epilepsy: ['epanutin', 'dilantin', 'keppra', 'levipil', 'gardenal', 'topamax', 'trileptal', 'frisium', 'zarontin',
    'sabril', 'vimpat', 'mysoline', 'fycompa', 'briviact'],
  sexual_function: ['viagra', 'cialis', 'levitra', 'kamagra', 'penegra', 'vigora', 'caverta', 'caverject', 'spedra',
    'priligy', 'sustanon', 'nebido'],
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
  cancer: ['2A', '2B', '2C', '2D', '2E0', '2E2', '2E6'],
  genetic_family: ['3A10', '3B10', '3B11', '3B12', '5C5', '8C70', 'LD2', 'LD4', 'QC6'],
  epilepsy: ['8A6'],
  sexual_function: ['HA0', 'HA4'],
};

/**
 * Words and abbreviations that mark a document sensitive wherever they appear in an item (name, as written, plain
 * text or any field) or a page line: regimens written as abbreviations (TDF/3TC/DTG, RHZE), the conditions, and their
 * tests. Regular-expression fragments, matched as whole words on the comparable form of a text, so all are lower case.
 * 0172's ocr.learning_value_sensitive holds the same three lists (generics, brands, these) and runs them in
 * PostgreSQL's dialect: use only what both read alike (letters, digits, [..], (?:..), (?!..), |, ?, *, {n,m} and an
 * escaped full stop; no \b, \d or \w). Of the look-behinds only those of one character, (?<![0-9]) and (?<![0-9./]):
 * PostgreSQL asks a longer one after every character that is not a letter, which made this check up to half as slow again.
 * So weeks of forty have two patterns. 13 to 42 is no month: only a digit directly before it hides it ("112/40"). 4 to 12
 * right after a full stop or a slash is found from the word before that ("UTI/12/40"), and the date 1/12/40 is not.
 * sensitive-classes-sql.spec.ts checks that the lists are the same, and the terms in 0172's database suite are run
 * against both.
 */
export const SENSITIVE_WORD_PATTERNS: readonly string[] = [
  '(?:anti)?h[il1|]v(?:a[bg]|s|pos[a-z]*|neg[a-z]*)?', 'a[il1|]ds', 'plw?hiv', 'pvh', 'rvs',
  'r[ ./-]{0,2}v[ ./-]{0,2}d', 'haart', 'c?art(?! and (?:science|craft|design)s?(?![a-z]))', 'arvs?(?! vaccin)',
  'prep(?! (?:with (?:povidone|chlorhex|betadine|iodine|savlon|spirit)|done, drap|and drap|for (?:surgery|theatre|colonoscopy|endoscopy)))',
  'pep', 'tdf', '3tc', 'dtg', 'efv', 'nvp', 'azt', 'lpv', 'atv', 'tld', 'tle', 'ftc',
  '(?:anti)?tb(?![-: ]{0,3}[0-9.]+ ?(?:umol|μmol|mg/dl))', 'ptb', 'eptb', '(?:anti[- ]?)?tuberc[a-z]*', 'genexpert',
  'a?afb', 'acid[- ]fast', 'mantoux', 'rhze', 'rhz',
  'rh(?![-:;.,=(")\' ]{0,4}(?:(?:d[-:;.,=(")\' ]{0,4})?(?:pos|neg|[+-] ?ve|[+-](?! ?[a-z0-9]))|factor|typ|d(?![a-z0-9/])))',
  'inh(?![-: ]{0,3}(?:[0-9]+ ?puffs?|puffs?|[0-9/.]+ ?mcg|prn|(?:25|50|100|160|320)/(?:4[.]5|9|50|125|250|500)(?![0-9])))',
  'dots', 'psych[a-z]*', 'schizo[a-z]*', 'bipolar', 'depres[a-z]*', 'mania', 'manic', 'anxiety', 's[sn]ris?',
  'antipsychotic[a-z]*', 'sickle[a-z]*', 'scd', 'sca', 'electrophoresis',
  // v3: shorthand in common use on Nigerian records.
  'plwha', 'plwh', '(?:pm|em|m)tct', 'koch\'?s?', 'anti[- ]?koch[a-z\']*', 'akt[0-9]?', 'neuropsych[a-z]*',
  'mental(?:ly)? (?:ill|disorder|health)[a-z]*', 'hb ?s ?(?:beta|β)[a-z]*',
  // v4, HIV: other spellings, the counselling and testing words, the rapid tests by name.
  'h[ ./-]{1,2}[il1|][ ./-]{1,2}v', 'immuno[- ]?deficien[a-z]*', '(?:anti[- ]?)?retrovir[a-z]*', 'cd[- ]?4',
  'viral?[- ]?load', 'vl',
  'retro[-: ]{0,3}(?:[+](?: ?ve)?|- ?ve|pos[a-z]*|neg[a-z]*|(?:non[- ]?)?reactive|screen[a-z]*|test[a-z]*|status|clinic)',
  'sero[- ]{0,2}(?:[+](?: ?ve)?|- ?ve)', 'sero[- ]?(?:pos|neg|discordan|concordan|conver)[a-z]*', 'hts', 'htc', 'vct',
  'eid(?![- ](?:el|al|ul)[- ]|[- ](?:holiday|break|mubarak|fitr|adha|kabir))', 'determine', 'uni[- ]?gold',
  'western blot', 'kaposi[a-z\']*', 'cryptococc[a-z]*',
  // Hausa and Yoruba for HIV, as the clinical list of 7 December has them.
  'k[\' -]?anjamau', 'ko[ -]{0,3}g[ -]{0,3}b[ -]{0,3}o[o -]{0,5}gun',
  // v4, TB: resistant TB, preventive treatment, sites, and the regimens (2RHZE/4RH is rhze and rh beside digits).
  't\\. b', '[mx]dr(?:[- ]?tb)?', '(?:dr|ds|rr)[- ]?tb', 'mtb', 'ltbi', 'tpt', '[136]hp', 'pott\'?s(?! johnson)',
  'miliary', '[2-5][- ]?fdc', 'e?hrze?', 'rhe',
  // v4, mental health and the brain.
  'ocd', 'ptsd', 'adhd', 'autis[a-z]*', 'dementia', 'panic (?:disorder|attack)s?', 'low mood', 'delusion[a-z]*', 'ect',
  // v4, sickle cell.
  'hg?b[-:. ]{0,3}[asc] ?[/+]? ?[sc]', 'ha?emoglobinopath[a-z]*', 'vaso[- ]?occlu[a-z]*', 'voc', 'bone pains? cris[ei]s',
  'acute chest syndrome', 'sickling',
  // v4, hepatitis (new class).
  'hep[-. ]{0,3}[abcde]', '(?:anti[- ]?)?h[ .]?b[ .]?[sce][ .-]?a[gb]', '(?:anti[- ]?)?h[bc]v(?:[- ]?a[bg]|s)?',
  // v4, sexually transmitted infections (new class).
  'tpha', 'rpr', 'gonor?rh?[a-z]*', 'gonococc[a-z]*', 'chlamyd[a-z]*', 'trichomon[a-z]*', 'st[id]s?',
  '(?:urethral|vaginal|penile) discharge', 'hpv',
  // v4, pregnancy, pregnancy loss, fertility and contraception (new class).
  'upt', '(?:beta|b|β)?[- ]?hcg', '(?:primi|multi)?gravid[a-z]*', 'abort[a-z]*', 'miscarr[a-z]*', 'mva',
  'evacuation(?! (?:enema|of (?:bowel|haematoma|abscess|pus)))', '(?:in|sub)?fertil[a-z]*',
  'ivf(?![-:; ]{0,3}(?:n/?s|r/?l|d/?s|d5(?! ?(?:et|transfer|embryo|blast))|fluids?|normal|ringer|dextrose|darrow|[0-9.]+ ?(?:%|mls?|l|lit(?:re|er)s?)(?![a-z])))',
  'contracept[a-z]*', 'family planning', 'iuc?d', 'cocp',
  // v4, sexual and domestic violence (new class).
  'rape[a-z]*', 'sexual(?:ly)? (?:assault|abuse|violen|violat)[a-z]*', 'defile[a-z]*', 's?gbv',
  'ipv(?! ?[12](?![0-9]{3})(?! ?(?:ep|time|yr|year|x|case|w(?:ee)?k|month|day))|[,/ ]{1,3}(?:opv|penta|pcv|rota|vaccin))', 'fgm',
  // v4, alcohol and drug dependence (new class).
  'alcoholi[a-z]*', 'cocaine', 'heroin', 'opi(?:oid|ate)s? (?:use|dependen[a-z]*)', 'addict[a-z]*',
  'substance (?:use|abuse|misuse)', 'drug (?:abuse|misuse|dependen[a-z]*)',
  // v4, suicide and self-harm (new class).
  'self[- ]?(?:harm|poison|inflict)[a-z]*', 'overdos[a-z]*',
  // v5, HIV and TB: single drugs by their short names, drugs and tests by theirs.
  'd4t', 'ddi', 'taf', 'rtv', 't[ /]b(?! s(?![a-z]))', 'zn stain[a-z]*', 'ziehl[- ]?neelsen',
  // v5, sickle cell: written on a haemoglobin line, or as the disease alone.
  'ha?emoglobin[-: ]{1,3}[asc]?[sc]', 'hb[-:. ]{0,3}type[-: ]{1,3}[asc][sc]', 's[sc] (?:disease|pts?|patients?)',
  // v5, hepatitis: antibodies to one antigen (HBs on its own is also haemoglobin S).
  '(?:anti[- ]?)?hb[sce]',
  // v5, sexually transmitted infections.
  'hsv(?:[- ]?[12])?', 'pid(?![-:# ]{0,3}(?!(?:19|20)[0-9]{2}(?![0-9/-]))[0-9]{3})',
  // v5, pregnancy and contraception. "Para" is also short for paracetamol, so only a number alone, or n+m, after it.
  'anc(?![-: ]{0,3}[0-9]{1,4}(?:[.][0-9]{1,2})? ?(?:x ?10|[*] ?10|10(?![0-9a-z/. -])|10[39] ?/|cells|/(?:ul|mm)))',
  '(?:ante|post)[- ]?natal[a-z]*', 'cyesis', 'ega(?! (?:primary|phc|basic|health|clinic|ward|village|community))',
  'lmp', 'edd', 'ectopic[a-z]*', 'para ?[0-9]{1,2}(?: ?[+]|(?! ?[0-9a-z/-]|[.][0-9]))', 'depo(?![- ]?medrol)',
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
  'ga[-:=. ]{0,4}[0-9]{1,2}(?![0-9]* ?%)', 'fhr', 'fo?etal', 'multip(?:ar(?:a|ous|ity))?', 'p[0-9]{1,2} ?[+] ?[0-9]',
  'trimester',
  // v6, violence.
  'molest[a-z]*', 'beaten by(?! rain)',
  'hit by(?! (?:(?:an?|the|another|moving|speeding|commercial|on-?coming|unknown|articulated|heavy|stray) ){0,3}(?:car|vehicle|motor(?:cycle|cyclist|bike|car|ist)?|biker?|okada|keke|tricycle|truck|lorry|bus|trailer|train|taxi|ball|football|falling|stone|bullet|object|cow|tree|machine|plank|door)s?(?![a-z]))',
  '(?:slapped|punched|kicked|strangled|attacked) by(?! (?:(?:an?|the|his|her|their|another|stray|swarm of|neighbou?rs?|neighbou?r\'s) ){0,3}(?:cow|bull|goat|ram|sheep|horse|donkey|camel|dog|cat|monkey|snake|animal|bee|wasp|insect|hen|cock)(?:s|es)?(?![a-z]))',
  'assault[a-z]*',
  // v6, dependence: alcohol itself, but not on a swab or a wipe.
  'alcohol(?![- ]?(?:swab|wipe|gel|rub|pad|based|free|spirit))', 'etoh', '(?:meth)?amphetamines?',
  // v6, self-harm: a poison taken, and the pesticide by the name it is sold under.
  '(?:took|drank|drunk|swallowed|ingested|ingestion of) (?:[a-z0-9]+ ){0,3}(?:poison|pesticide|insecticide|rodenticide|bleach|kerosene|petrol)',
  'sniper',
  // v7, HIV and TB: exposed infants, testing, key populations, a smear with its result, and the Hausa for TB.
  'exposed (?:infant|baby|babies|child)[a-z]*',
  'hei(?![-: ]{0,3}(?:[3-6] ?(?:ft|feet|\')|(?:1[0-9]{2}|2[0-4][0-9]|[4-9][0-9]|[0-2][.][0-9]+)(?![0-9]|[.][0-9]| ?(?:/|(?:months?|mths?|weeks?|wks?|days?|years?|yrs?|w|d)(?![a-z])))))',
  'dbs', 'pitc', 'msm(?![-: ]{0,3}(?:tab|cap|cream|gel|[0-9]+ ?m?g))', 'fsw', 'sex work[a-z]*',
  'smear[: ]{0,2}(?:[+](?! ?ve)|[+-] ?ve|pos[a-z]*|neg[a-z]*)(?! (?:for )?(?:mps?|malaria|plasmodium)(?! ?(?:[-:=+]|pos|neg|nil|not|,? ?(?:(?:blood|peripheral|thick|thin|and|&|/) ?){0,4}(?:smear|film)))(?![a-z]))',
  'sputum (?:smear[a-z]*|pos[a-z]*|neg[a-z]*|[+-] ?ve|for tb)', 'tar[iy]n fuka',
  // v7, mental health. Aro is the psychiatric hospital at Abeokuta.
  'hear(?:s|ing)? voices', 'aro[ ,]{1,3}hosp[a-z]*',
  '(?:refer(?:red|ral)?|ref|transfer(?:red)?|admi(?:tted|ssion)|discharged|seen|treated|follow[- ]?up) (?:to|at|in|from) aro(?!,? (?:ward (?:[0-9]{1,2} )?)?(?:primary|phc|basic|health|clinic|village|community|market|road|street|ajakiri|ayedaade))',
  // v7, sexually transmitted infections.
  'chancr[a-z]*', 'lgv', 'candid[aio](?!t|cy)[a-z]*', 'partners? (?:to be )?(?:treat|notif|trac|test)[a-z]*',
  // v7, pregnancy and birth: a pregnancy test with its result, weeks of forty, and the Hausa and Yoruba.
  'p/?t[-:=]{0,2} ?(?:[+] ?ve|- ?ve|pos(?:itive)?|neg(?:ative)?)(?! (?:for(?! (?:[0-9]|repeat|review|booking|top(?![a-z])|confirm|gyn|obs(?![a-z])|(?:[a-z]+ )?(?:scan|uss)(?![a-z])))|to (?:the |all )?(?:mps?|malaria|plasmodium|typhoid|widal|m?rdts?|tests?)|on (?:(?:the |malaria )?m?rdts?|treatment|admission|arrival)|(?:mps?|m?rdts?)(?! ?(?:[-:=+]|pos|neg|nil|not|,? ?(?:(?:blood|peripheral|thick|thin|and|&|/) ?){0,4}(?:smear|film))))(?![a-z]))',
  'p/?t ?[+](?! ?(?:ve|(?:[0-9] |(?:his|her|the|both) )?(?:relatives?|relations?|family|husband|wife|mother|father|mum|dad|parents?|brother|sister|son|daughter|child(?:ren)?|carers?|care ?givers?|guardians?|escorts?|inr|a?ptt))(?![a-z]))',
  '(?<![0-9])(?:(?:1[3-9]|2[1-9]|3[0-9]|4[0-2])(?: ?[+] ?[0-6])?|20 ?[+] ?[0-6]) ?/ ?40(?![0-9]| ?(?:mgs?|mm|mm ?hg)(?![a-z0-9]))',
  '(?:(?<![0-9./])|(?:[a-z]+|(?<![0-9]))[./])(?:[4-9]|1[0-2])(?: ?[+] ?[0-6])? ?/ ?40(?![0-9]| ?(?:mgs?|mm|mm ?hg)(?![a-z0-9]))',
  '(?<![0-9])20 ?/ ?40 ?w(?:ee)?ks?', '(?:at|scan) 20 ?/ ?40(?![0-9]| ?(?:mgs?|mm|mm ?hg)(?![a-z0-9]))', 'c[- /.]?sections?',
  'e[ml]cs', 'lochia', 'amenorr[a-z]*', 'missed (?:[a-z]+ )?(?:periods?|menses)', '[a-z]*sperm(?!atic)[a-z]*',
  'semen', 'juna biyu', '(?:il|ab|l)?oyun(?!,? (?:lga|local|kwara|road|federal))',
  // v7, violence.
  'forc(?:ed|ible|ibly) (?:sex[a-z]*|intercourse|penetrat[a-z]*)', 'nai', 'non[- ]?accidental',
  // v7, dependence.
  'inject(?:s|ing) drugs?(?! (?:slowly|over [0-9a-z-]+ ?(?:min|sec|hr|hour)))',
  'inject(?:ed drugs?| drugs)(?! (?:slowly|over [0-9a-z-]+ ?(?:min|sec|hr|hour)|(?:into|as|via|through)(?![a-z])))',
  'drug (?:users?|rehab[a-z]*|habit|seeking|screen[a-z]*|dependan[a-z]*)', 'meth(?! ?blue|[.] ?(?:blue|[0-9]|(?:pred(?:n[a-z]*)?|dopa)(?![a-z])))',
  '(?:rehab|rehabilitation) for drugs?', 'rehab cent(?:re|er)s?',
  // v7, self-harm.
  'hanging(?! (?:drop|drip|scale|in ?situ|and running|well|on (?:drip|stand)|at [0-9])|,? ?[0-9]+ ?(?:dpm|drops|mls?))',
  'hanged(?! (?:up|on (?:a |the )?(?:drip|stand|iv|infusion)|at [0-9][0-9.:]*(?:[ap]m|hrs?)?|and running|in ?situ)(?![a-z]))',
  '(?:found|discovered|attempted|tried) hanging', 'want(?:s|ed)? to die', 'wish(?:es|ed)? to (?:die|be dead)',
  '(?:slit|slash[a-z]*) (?:[a-z]+[.]? ){0,2}wrists?',
  'cuts? (?:[a-z]+ ){0,2}wrists?(?! (?:(?:while )?at work|while (?:cooking|cutting|working|farming|opening|washing|peeling|playing|cleaning|weeding|slicing)|(?:on|by|against) (?:(?:a|an|the|some|broken|sharp|window|rusty|roofing|grinding) ){0,3}(?:glass|louvres?|metal|zinc|machine|nail))(?![a-z]))',
  'rat poison[a-z]*', 'organo[- ]?phosph[a-z]*',
  '(?:intentional|deliberate|op|pesticide|insecticide|drug) (?:self )?(?:poison|ingest|overdos)[a-z]*',
  // v8, HIV: every ending of the word (never "hives"), the letters misread, and the shorthand for retroviral.
  'hiv(?!e)[a-z]*', '(?:rapid|unigold|statpak|oraquick)(?:hiv|hcv)[a-z]*', 'cd[ ./-]{1,3}4',
  'c[ .-]{1,2}d[ .-]{1,2}4', 'rv(?:i|t|st)', 'r[.-]v[.-](?:i|s|t|st)', 'rv[- ](?:screen[a-z]*|test[a-z]*|status)',
  'retro(?![- ]{0,3}[a-z])', 'retro[- ]{1,3}(?:n/?r|r|ve|pts?|patients?)', 'sero[- ]?status', 'vls',
  'determine(?:h[a-z]*|tb[a-z]*|tp|syph[a-z]*|r)',
  'determined[-:( ]{1,3}(?:(?:non|weak[a-z]*|strong[a-z]*)[- ]?)?(?:reactive|pos[a-z]*|neg[a-z]*|nr|r|[+-] ?ve|results?|1/2|rdt|rapid|test|kit|combo|strip)',
  'ora[- .]?quick', 'uni[.]gold', 'stat[- .]?pac?k', 'double check gold', 'recency', 'cd4[a-z]*',
  'pre[- ]?marital[a-z]*', 'pict', 'heart[- ]to[- ]heart(?! (?:primary|phc|basic|health|hosp))',
  'hct (?:unit|cent(?:re|er)|clinic|counsel[a-z]*|offered)', 'p(?:re|ost)[- ]?exposure', 'dna[- ]?pcr',
  'dried blood spots?', '(?:infants?|bab(?:y|ies))(?:\'?s)? pcr', 'early infant diagnosis',
  'who[- ]?(?:clinical )?stage', 'immuno[- ]?(?:compromis|suppress(?:ed|ion))[a-z]*',
  'index (?:(?:case|client|contact) )?testing', 'enhanced adherence', 'eac sessions?', 'cr[- ]?ag(?! of)',
  'crypto(?:coccal)? ?(?:ag|antigen|mening[a-z]*)', 'india ink',
  'p[- ]?24 ?(?:ag|antigen|pos|neg|combo|reactive)[a-z]*',
  'pcp(?!:(?! ?(?:pos|neg|[+-]))| (?:dr|name|facility|code|hosp|provider|refer))', 'pjp', 'pneumocyst[a-z]*', 'ahd',
  '(?:septrin|co-?trimoxazole|ctx) prophyl[a-z]*', 'zdv', 'drv', 'rpv', 'pdtg', 'pald', 'cab[- ]?la',
  'lam[a-z]{0,2}v[a-z]{0,2}din[a-z]?', 'nascp', 'pepfar', 'karya garkuwa[a-z]*', 'mminwu', 'obiri ?n[a\']{0,2} ?aja',
  'ori nchekwa ahu', 'vir(?:al|ologic[a-z]*)[- ](?:suppress|fail|rebound)[a-z]*', 'npep', 'slim disease',
  // v8, TB.
  'anti[- ]?tbs?', 'x-?pert', 'scroful[a-z]*', 'tbm', 'tb ?lam', 'lf[- ]?lam', '(?:urine|alere)[- ]?lam',
  'lipoarabino[a-z]*', 'ppd', 'igra', 'quanti ?feron', 'heaf', 'line probe', 'rif(?:ampicin)?[- ]resist[a-z]*',
  'bpalm?', 'bdq', 'cfz', 'contact tracing(?! for (?:lassa|covid|ebola|cholera|measles|mpox|diphtheria))',
  'caseat[a-z]*', 'cold abscess[a-z]*', 'ntblcp', 'lupus vulgaris', 'cutar fuka', 'tarin tibi',
  'iko[- ](?:ife|awugbe)', 'ukwara nta', 'truenat', '(?:r[/ ]h|h[/ ]r)[/ ]z(?:[/ ]e)?',
  '(?:intensive|continuation) phase', 'lam[-: ]{1,3}(?:pos[a-z]*|neg[a-z]*|[+] ?ve|- ?ve|test)',
  // v8, mental health.
  'scz', 'talk(?:s|ing) to (?:him|her|them|one)?sel(?:f|ves)', 'irrational[a-z]*', 'paranoi[a-z]*', 'persecutory',
  'hypomani[a-z]*', 'elated', 'flight of ideas',
  'see(?:s|ing) things (?:others?|people|nobody|no(?: ?one)?|not|that(?! (?:are|is) (?:far|near|close|small|tiny|distant)(?![a-z])))',
  '(?:poor|no|partial) insight', 'insight[-: ]{1,3}(?:poor|absent|partial|nil)',
  'disorgani[sz]ed (?:speech|thought|behav)[a-z]*', 'sad mood', 'loss of interest', 'pressured? (?:of )?speech',
  'grandios[a-z]*', 'phq(?:[- ]?[29])?', 'hads', 'epds', 'mmse', 'mse',
  'mental(?:ly)?[- ](?:stat(?:e|us) exam[a-z]*|retard[a-z]*|patients?|unstable|challenged|subnormal[a-z]*|case|hospital|impair[a-z]*|behaviou?r[a-z]*|or behaviou?r[a-z]*)',
  'mental, behaviou?ral', 'obsessi[a-z]*', 'compulsi[a-z]*', 'post[- ]?traumatic stress',
  'attention[- ]deficit[a-z]*', 'asperger[a-z\']*', 'intellectual disab[a-z]*', 'learning (?:disab|difficult)[a-z]*',
  '(?:personality|conduct|conversion|dissociative|adjustment|eating|behaviou?ral) disorders?', 'somatoform',
  'somati[sz]ation', 'hysteri(?:a|cal)', 'alzheimer[a-z\']*', 'nervous breakdown', 'insan(?:e|ity)', 'lunati[a-z]*',
  'anorexia nervosa', 'bulimi[a-z]*', 'cataton[a-z]*', 'neuros[ei]s', 'phobi[a-z]*', 'cbt',
  'cognitive behaviou?r[a-z]*', 'fnph', 'anti[- ]?depress[a-z]*', 'neuroleptic[a-z]*', 'benzodiazepin[a-z]*',
  'hypnotics?', 'mood stabili[sz][a-z]*', 'cpz', 'li[- ]level', 'serum li', 'p[- ]t[- ]s[- ]d',
  'am[iy]t?r[iy]p[a-z]*', 'f[0-9]{2}[.][0-9]', 'hauka', 'tabin hankali', 'arun opolo', 'isi mgbaka', 'craz(?:e|y)',
  'head no correct', 'mental(?:ly)? derang[a-z]*', 'madness', 'talk(?:s|ing) alone', 'hall?uc[a-z]*nat[a-z]*',
  'anhedoni[a-z]*', 'baby blues', '(?:bizarre|abnormal) behaviou?r', 'bromaz', 'diaz ?[0-9]{1,2} ?mg',
  // v8, sickle cell.
  'g[-/ .]?types?', 'geno(?:t[a-z]*)?', 'gen[.:]{0,2} ?(?:aa|as|ac|ss|sc|cc)',
  'phenotype[-: ]{1,3}(?:aa|as|ac|ss|sc|cc)', 'h(?:a?emoglobin|g?b)[- ]?(?:phenotype?s?|typing|variants?|hplc)',
  's[sc] (?:in cris[ei]s|lady|man|boy|girl|male|female|child|adult)', '(?:as|ac) (?:trait|carriers?)',
  'carrier ?[-:] ?(?:as|ac)', 'hg?b[-:. ]{0,3}aa', 'solubility (?:test|screen)[a-z]*',
  's[iy](?:c|k|ck)[a-z]{0,3}[- ]?cells?', 'cicle[- ]?cells?',
  '(?:hyper[- ]?)?(?:ha?emolytic|sequestration|aplastic|painful|infarctive) cris[ei]s', 'dactylit[a-z]*',
  'hand[- ](?:and[- ])?foot syndrome', 'drepanocyt[a-z]*', 'hu [0-9]+ ?mg', 'tcd velocit[a-z]*', 'steady state',
  'known ss', 'thalass[a-z]*', 'proguanil (?:[0-9]+ ?mg )?(?:od|daily|dly)', 'sikila', 'amosanin jini',
  'f?\'?oniku ?-?f?\'?ola ?-?dide', 's[sc] cris[ei]s', 'gt ?[-:=] ?(?:aa|as|ac|ss|sc|cc)', 'gt (?:aa|ac|ss|sc)',
  'h(?:a?emoglobin|g?b)[- ]?elec[a-z]*', 'bon(?:e|y) cris[ei]s',
  // v8, hepatitis: the words cut short or misread, all five viruses, and the drugs written short.
  'hepat(?!i[ck]|o)[a-z]*', 'h[ae]?p[a-z]{0,3}tit[iy]s', 'viral hep', 'hep[-. ]{0,3}b[-. ]?[sce][-. ]?(?:a[bg])?',
  'h[b8]s[ .-]?a[bgq69]?', 'h[- ]b[- ]v', '(?:anti[- ]?)?h[ade]v(?:[- ]?(?:a[bg]|ig[gm]|rna))?', 'viral markers',
  'hbig', 'australia[- ]?(?:antigen|ag)', 'sof[/ +-]{1,3}(?:vel|dac|dcv|led|ldv)',
  'peg[- ]?(?:ylated )?(?:ifn|interferon|intron)[a-z]*', 'ciwon hanta', 'jedo ?jedo',
  'surface (?:antigen|antibod[a-z]*|ag|ab)', 'aust[.]? ?(?:antigen|ag)',
  // v8, sexually transmitted infections.
  'vdrls?', 'vdr[i1]', 'treponem[a-z]*', 'pallidum', 'fta[- ]?abs', 'tp[- .]?pa', 'syph[a-z]*',
  's[iy](?:ph|f)[iy]l[a-z]*', 'gnid', 'intracellular diplococc[a-z]*', 'gono', 'ct/ng', 'ng/ct', 'urethritis',
  'cervicitis', 'k?c?lamyd[a-z]*', 'clamid[a-z]*', '(?:c[ .]{0,2})?trachomatis', 't[ .]{0,2}vaginalis',
  'tr?icomon[a-z]*', 'tv[-: ]{0,3}(?:seen|[+]|pos[a-z]*|neg[a-z]*|nil|ag)', '(?:for|positive for) tv',
  'sexually[- ]transmi[a-z]*', 'vener(?!ab|at)[a-z]*', 'vd[.]? screen[a-z]*', 'tv wet (?:mount|prep)',
  'wet (?:mount|prep) (?:for tv|[(]hvs)',
  '(?:ano)?(?:genital|penile|vulval?r?|vaginal|perianal)[- ](?:warts?|herpes|ulcers?|sores?|discharge|blisters?|d/c)',
  'gud', 'herpes genitalis', 'condylom[a-z]*', 'donovanosis', 'granuloma inguinale', 'buboe?s',
  '(?:inguinal|groin) bubo', 'salpingitis', 'tubo-?ovarian abscess[a-z]*',
  'discharge (?:p/?v|per (?:vagin|urethr)[a-z]*|from (?:the )?(?:penis|vagina|urethra))',
  '(?:p/?v|vag[.]?|urethral|penile) (?:d/c|discharge)', 'urethral (?:swabs?|smears?)',
  '(?:warts?|ulcers?|sores?|discharge|blisters?) (?:on|from|in|over) (?:the |her |his )?(?:penis|vulva|vagina|genital[a-z]*|labia|glans|scrotum|anus)',
  'treat (?:the )?partner', 'sexual partners?', 'unprotected (?:sex[a-z]*|intercourse|s/?i)', 'upsi',
  'toilet infection', 'pubic lice', 'ciwon sanyi', 'atosi', 'tunjere', 'gc (?:culture|infection|rx|treat)[a-z]*',
  'pus (?:from|per) (?:the |his )?(?:penis|urethra)',
  // v8, pregnancy, birth and loss.
  'preg(?!ab|nen)[a-z]*', 'pr[ae]g?n?[ae]n?cy[a-z]*', 'g ?[0-9]{1,2}[ ,/]{0,2}p ?[0-9]{1,2}[a-z0-9]*',
  'g(?:i{1,3}|iv|vi{0,3})p(?:o|0|i{1,3}|iv|vi{0,3})', 'p[0-9]{1,2}a[0-9]{1,2}',
  '(?:nulli|secundi|grand ?multi|primi)(?:p|par|grav)[a-z]*', 'ga by (?:scan|dates|lmp|uss)', 'p/?t ?[(]urine',
  '(?:serum|urine)(?: for)? p/?t', 'sfh[-:= ]{0,3}[0-9]{1,2} ?(?:cm|w|/)[a-z]*', 'fh[ht]',
  'fo?etus(?:es)?(?! or newborn)', 'fund(?:al|us) (?:height|ht)', '(?:pres|presentation)[-: ]{1,3}ceph[a-z]*',
  'cephalic presentation', 'breech', 'quickening', 'unbooked',
  'booking ?(?:visit|bloods?|labs?|tests?|profile|bp|weight)', 'booked (?:at|@) ?[0-9]{1,2}',
  'labou?r(?! (?:party|union|congress|day|camp|office|abasawa)(?![a-z]))',
  '(?:cx|cervix|os)[-:= ]{0,3}[0-9]{1,2} ?cm', '(?:fully|cx|cervix) effaced', 'srom',
  'ruptured? (?:of )?(?:the )?(?:membranes?|uterus)', 'liquor', '(?:oligo|poly)[- ]?hydramnios',
  'chorio[- ]?amnion[a-z]*', 'iptp?', 'pre[- ]?natal[a-z]*', 'peri[- ]?natal[a-z]*',
  'obstetric (?:scan|hist|exam|uss|ultra|panel|profile|compl|emerg|patient)[a-z]*', 'obs (?:scan|uss|hx|history)',
  'sl?iu[fpg]', 'iup', 'intra[- ]?uterine', 'efw', 'bpd',
  'afi(?![-: ]{0,3}[0-9]+ ?/ ?(?:7|12|52)(?![0-9]))[-: ]{0,3}[0-9]', 'amnio[a-z]*', 'placenta[a-z]*',
  'abruptio[a-z]*', 'ctg', 'biophysical profile', 'cord (?:prolapse|round)', 'nuchal cord', 'hyperemesis', 'heg',
  'hellp', 'mgso4 (?:loading|maintenance)', 'nsvd',
  '(?:vaginal|vacuum|forceps|instrumental|assisted|breech|normal|post|abdominal)[- ]?deliver[a-z]*(?! of (?:drug|goods|item))',
  'delivered of', 'live (?:male|female|baby|birth)[a-z]*',
  '[0-9]{1,2} ?w(?:ee)?ks? (?:by (?:dates|lmp|scan|uss)|size)', 'apgar[a-z]*', 'e[ml]?lscs',
  '(?:post|prev(?:ious)?[.]?|emergency|elective) ?c[/.]?s', 'c/?s x ?[0-9](?! (?:sample|spec|bottle|day))',
  'c[ae]{1,3}s[ae]{1,2}r[aei]{1,3}ns?', 'episiotom[a-z]*', 'perineal tears?', 'vbac', 'iol at', 'partogra[a-z]*',
  'puerper[a-z]*', 'pnc', 'iugr', '[mf]sb', 'post[- ]?dates', 'anti[- ]d (?:ig|given|inj|immuno|prophyl)[a-z]*',
  '(?:missed|threatened|incomplete|inevitable|septic|induced) ab', '(?:previous|prior|[0-9]) tops?',
  'top (?:x ?[0-9]|at [0-9]{1,2} ?w[a-z]*)', 'termination x ?[0-9]', 'd ?& ?c', 'd and c (?:x|done|[0-9])',
  'curett?age', 'erpc', 'rpocs?', 'products of conception', 'blighted', 'anembryonic', 'embryo[a-z]*', 'hydatidiform',
  'nipt', '(?:urine|serum)hcg', 'papp-?a', '(?:triple|quad(?:ruple)?) (?:test|screen)', 'malpresentation',
  '[0-9] ?(?:months?|/12) (?:gone|pregnant)', 'expectant mother', 'still[- ]?born[a-z]*', 'cervical dilat[a-z]*',
  'cx os', 'cephalo[- ]?pelvic', 'c/?s (?:on account|o/a|for (?:cpd|fo?etal|fail|breech|prev))[a-z]*',
  '(?:had|by|via|through) c/?s(?! (?:done|result|sent))', 'edc[-: ]{0,3}[0-9]{1,2}/', 'yolk sac', 'morning sickness',
  '(?:p/?v|vaginal|per vagin[a-z]*) bleed[a-z]*', 'bleed[a-z]* (?:p/?v|per vagin[a-z]*)',
  '(?:wants?|requests?|requesting|had) top(?![- ]?up)',
  // v8, fertility and contraception.
  'ttc', 'conceiv[a-z]*',
  '(?:assisted|natural|spontaneous|delayed|desir[a-z]*|for|of|in|no|since|before|after) conception',
  'pre[- ]?conception[a-z]*', 'seminal', 'sfa', 'hsg', 'hysterosalping[a-z]*',
  'tubal (?:block|occlu|paten|factor|ligat)[a-z]*', 'follic[a-z]* (?:track|stud)[a-z]*', 'ovulat[a-z]*', 'pcos',
  'iui', 'icsi', 'clomi[a-z]*', '(?:chorio)?gonadotro[a-z]*', 'progest[a-z]*', 'miso',
  'fp(?::| (?:client|method|commod|counsel|clinic|unit|card)[a-z]*)', 'f/p', 'child[- ]spacing', 'dmpa',
  'copper[- ]?t', 'cu[- ]t', 'ius', 'coil (?:in situ|insert|remov|thread|check)[a-z]*',
  'ocps? (?:x|for|use|[0-9])[a-z]*', '(?:on|takes|taking|stopped|started) ocps?', 'combination[- ]?3',
  '(?:emergency|morning[- ]after) pills?', 'condoms?', 'btl done', '(?:for|post|had) btl', 'vasectom[a-z]*',
  'birth control', '(?:get|carry|carrying|commot|remove|removed) belle', '(?:mai|zubar da) ciki', '(?:di|afo) ime',
  'cocs',
  // v8, violence.
  'sarc', 'violence', 'mirabel cent(?:re|er)', 'non[- ]?consen[a-z]*', 'carnal[a-z]*', 'coerced?',
  'inappropriate(?:ly)? touch[a-z]*', 'touched inappropriately', 'incest[a-z]*', 'hymen[a-z]*',
  'forensic (?:swab|sample|exam|medical|nurs|evid)[a-z]*', '(?:wife|spousal|spouse|domestic) batter[a-z]*',
  'battered',
  '(?:slapped|punched|kicked|strangled|choked|beaten|beat|hit|pushed|stabbed|burnt|bitten|attacked|attack) (?:[a-z0-9]+ ){0,4}by (?:(?:her|his|ex)[- ]?)?(?:husband|(?:co-?)?wife|spouse|partner|boyfriend|girlfriend|step ?(?:mother|father)|in-?laws?)',
  '(?:husband|wife|spouse|partner|boyfriend) (?:beats?|has beaten|hits?|slaps?|slapped|punche[sd]|kick(?:s|ed)|dey beat|batters)',
  'child neglect', 'maltreat[a-z]*', 'female (?:genital )?(?:circumcis|mutilat|cutting)[a-z]*',
  'genital (?:mutilat|cutting)[a-z]*', 'traffick(?:ed|ers?)', '(?:human|sex|child) traffick[a-z]*', 'sodom[a-z]*',
  'anal penetrat[a-z]*', 'dv (?:case|survivor|desk)', 'sexual(?:ly)?[- ](?:harass|exploit|coerc|touch)[a-z]*',
  'harassed sexually', 'fyade', 'ifipabanilopo', 'idina n\'? ?ike', 'forced marriage', 'neglected child',
  'circumci[sz]ed (?:female|woman|girl)',
  // v8, dependence.
  'alch[a-z]*', '(?:heavy|chronic|binge|occasional|social|problem|habitual) drink(?:er|ers|ing)',
  'drinks? (?:heavily|gin|beer|stout|[0-9]+ (?:bottles?|shots?|sachets?|cans?)(?! of (?:pure )?(?:water|malt|coke|juice|milk|soft)))',
  'bottles? of (?:beer|stout|gin|spirits?|wine)', 'drunk(?:ard|en)?[a-z]*',
  'ogogoro(?! (?:primary|phc|basic|health|clinic|ward|village|community))', 'paraga', 'burukutu', 'local gin',
  'shan giya', 'ald', 'dts', 'wernicke[a-z\']*', 'korsakof[a-z]*', 'cage(?: score)?[: ]{1,2}[0-4]',
  'audit(?:-c)?(?: score)?[: ]{1,2}[0-9]{1,2}(?![0-9a-z])', 'aud', 'p?sud', 'weed',
  'smok(?:es?|ing|ed) (?:igbo|loud|skunk|colorado|kush|ganja|meth)', 'igbo smok[a-z]*', 'wee[- ]?wee', 'wiwi', 'skunk',
  'loud and colorado', 'ganja(?! (?:primary|phc|basic|health|clinic|ward|village|community))', 'thc',
  'cann?abi[a-z]*', 'mkpuru ?mmiri',
  '(?:tramadol|codeine|pentazocine|pethidine|morphine|fortwin|opi(?:oid|ate)s?|nicotine|tobacco|benzo[a-z]*) (?:depend|addict|withdraw|crav|seek|user)[a-z]*',
  'depend(?:ent|ant|ence) on (?:tramadol|codeine|pentazocine|pethidine|morphine|opi[a-z]*|drugs|alcohol|cannabis)',
  '(?:ab|mis)uses', 'substance[- ](?:induced|related)', 'ndlea',
  'get(?:s|ting)? high(?! (?:fever|bp|blood|temp[a-z]*|sugars?|glucose|readings?|grade|risk|after (?:meals?|food|eating))(?![a-z]))',
  'detox[a-z]*', '(?:iv|intravenous) drug (?:us|ab|mis)[a-z]*', 'pw[iu]ds?', 'idus',
  '(?:an|known|active|current|ex|hx of|h/o) idu', 'uds',
  '(?:opiates?|thc|cannabis|cocaine|benzo[a-z]*) (?:test|screen)[a-z]*', 'urine (?:drug|tox)[a-z]*',
  'toxicolog[a-z]*', 'intoxicat[a-z]*', 'sniff(?:s|ing|ed)? (?:glue|petrol|solution|gum)', 'shaye[- ]?shaye',
  'withdraw[a-z]* (?:symptoms?|seizures?|syndrome)', 'hard drugs?',
  'poly[- ]?(?:drug|substance) (?:use|abuse|misuse|user)[a-z]*',
  // v8, self-harm.
  '(?:para ?)?s[ui]{1,2}cid[a-z]*', 'si/hi', 'self[- ]?(?:inflict|injur|mutilat|immolat|hang|cut)[a-z]*', 'snipper',
  'ddvp', 'dichlorvos', 'ota ?pia ?pia', 'gammalin[a-z]*', 'paraquat',
  '(?:poisoning|ingestion)[-,:( ]{1,3}(?:intent|deliber)[a-z]*',
  '(?:drank|drunk|swallowed|ingested) (?:[a-z]+ ){0,2}(?:izal|hypo|jik|harpic|detergent|battery|kerosene|acid)',
  '(?:took|swallowed|ingested) [1-9][0-9] (?:tab|cap|pill)[a-z]*', 'over[- ]dos[a-z]*',
  'hang(?:ed)? (?:him|her|them|my)sel(?:f|ves)',
  '(?:kill|killed|killing|harm|harmed|harming|hurt|hurting|poisoned?|stabbed) (?:him|her|them|my)sel(?:f|ves)',
  'end(?:ing)? (?:his|her|my|their) (?:own )?life', 'death wish(?:es)?', 'life (?:is )?(?:not|no longer) worth',
  'tired of (?:life|living)', 'end it all',
  'jumped (?:off|from|into) (?:a |the )?(?:bridge|lagoon|balcony|roof|building|well|[0-9][a-z]{0,2} (?:floor|store?y))',
  'kashe kan(?:sa|ta)', 'igbu onwe', 'rat killer', 'od of (?:pcm|paracetamol|panadol|tabs?|tablets|pills?|drugs?)',
  'took (?:many|several|plenty|a lot of|handful of) (?:tab|pill|cap|drug|med)[a-z]*',
  'thoughts? of (?:death|dying|ending)', 'no (?:wish|desire|will) to live', '(?:not|no longer) want(?:s|ed)? to live',
  // v9, cancer, and what is looked for to find it.
  '(?:anti[- ]?)?cann?[cs]{1,2}[ae]r[a-z]*',
  'ca[.:/-]{0,2} ?(?:[(]?(?:of|in|the|l|r|lt|rt|left|right|b/l|urinary|small|large|head of)[)]? )*(?:breast|brst|cx|cvx|cervi[a-z]*|prost[a-z]*|colon|colorect[a-z]*|sigmoid|caecum|cecum|ascending|descending|rect[a-z]*|anal|anus|ano-?rect[a-z]*|bowel|stomach|gastric|duoden[a-z]*|liver|hepatic|biliary|bile|ampulla|lungs?|bronch[a-z]*|ovar[a-z]*|panc[a-z]*|bladder|kidney|renal|o?esoph[a-z]*|thyroid|laryn[a-z]*|(?:naso|oro|hypo)?phar[a-z]*|nasoph[a-z]*|tongue|lips?|palate|cheek|buccal|maxill[a-z]*|antrum|jaw|penis|penile|testi[a-z]*|scrot[a-z]*|vulva[a-z]*|vagin[a-z]*|endomet[a-z]*|uter[a-z]*|corpus|gall ?bladder|gb|ub|tonsil|parotid|skin|scalp|mouth|oral|eye|conjunctiva|bone|brain|head|[?] ?primary|unknown primary)(?! (?:function|enzyme|profile|panel|snip|scrap|glucose)[a-z]*)',
  '(?:breast|brst|br|cervical|cx|prost(?:r)?at(?:e|ic)|gastric|stomach|colon(?:ic)?|rectal|anal|colorectal|rectosigmoid|bladder|thyroid|tongue|oral|skin|renal|cell|ductal|ovarian|lung|hepatocellular|hepatic|pancreatic|laryngeal|o?esophageal|endometrial|vulval|penile|nasopharyngeal) ca(?! ?[:=0-9])',
  'ca[ -]{0,2}(?:125|15[-. ]?3|19[-. ]?9|27[.]29|72[-.]4)(?![0-9])', '[a-z]*carcin[a-z]*',
  '(?:adeno|chorio|cholangio)[- ]?ca', 'hepatoma[a-z]*', 'hcc', 'n?sclc', '[bs]cc', 'dcis',
  'cin[ -]?(?:[1-3]|i{1,3})(?![0-9/])',
  '(?:pre)?malig(?:nan[a-z]*)?(?! (?:hypertens|htn|hyperth|hyperpyr|malaria|tertian|otitis))',
  '(?:anti[- ]?)?neoplas[a-z]*', 'tumou?r[a-z]*(?! necro)', 'oncolog[a-z]*', 'onco', 'metasta[a-z]*',
  '(?:liver|lung|bone|brain|spin(?:e|al)|hepatic|pulmonary|nodal|distant|skeletal) mets?', '[a-z]*lymphoma[a-z]*',
  'leu[kc]a?emi[a-z]*', '[a-z]*sarcoma[a-z]*', '[a-z]*myeloma[a-z]*', 'melanoma[a-z]*', '[a-z]*blastoma[a-z]*',
  '[a-z]*gliomas?',
  '(?:astrocytom|meningiom|seminom|teratom|craniopharyngiom|mesotheliom|insulinom|thymom|ph?a?eochromocytom)a[a-z]*',
  'burkitt[a-z\']*', '(?:non[- ]?)?hodgkin(?:\'?s)?', 'nhl', '[ac]ml', 'cll', 'myelodysplas[a-z]*',
  'myelofibro[a-z]*', 'polycyth[a-z]* (?:rubra )?vera', 'chemo(?:[- ]?rad[a-z]*|port|[- ]?thera?p[a-z]*)?',
  'radio[- ]?therap[a-z]*', 'brachytherap[a-z]*',
  '(?:radiation (?:therapy|treatment|oncology|done|at)|(?:on|had|for) radiations?)', 'mastectom[a-z]*',
  'lumpectom[a-z]*', 'orchid?ectom[a-z]*', 'breast (?:lump|mass|nodule|biops|ulcer|lesion)[a-z]*',
  '(?:lump|mass|nodule|growth|swelling)s? (?:[(]?(?:in|on|of|the|her|his|my|l|r|lt|rt|left|right)[)]? ){0,4}breasts?',
  'peau d(?:e|\')? ?orange', 'mamm?ogra[a-z]*', '(?:bi|pi)[- ]?rads?', 'gleason[a-z\']*',
  'pap(?:anicolaou)?\'?s?[-. ]{0,2}(?:smear|test)[a-z]*', 'vili',
  'via[: ]{1,2}(?:[+-] ?ve|pos[a-z]*|neg[a-z]*|test|screen[a-z]*)', 'colposcop[a-z]*', 'll?etz',
  'leep(?! (?:primary|phc|basic|health|clinic|ward|village|community))', 'cervical (?:screen|smear|cytol)[a-z]*',
  'biops[a-z]*', 'histo(?:(?:log|path)[a-z]*)?', 'fna[bc]?', 'cytolog[a-z]*',
  'marrow (?:asp|biops|exam|transpl)[a-z]*', '[tf]?psa', 'prostat(?:e|ic)[- ]{0,3}specific', 'cea',
  'afp(?! (?:surveil|case|investig|polio|cholera|report|stool))', 'alpha[- ]?fo?eto[- ]?protein[a-z]*',
  'bence[- ]?jones', 'palliat[a-z]*', 'hospice', 'terminal(?:ly)? ill[a-z]*', '(?<![0-9])5[- ]?fu', 'mtx',
  'r[- ]?chop', 'chop (?:chemo[a-z]*|regimen|protocol|cycles?|x ?[0-9]|c ?[0-9]|#)',
  '(?:folfox|folfiri|folfirinox|capox|xelox|abvd|beacopp|cmf)',
  '[cpy]{0,2}t[0-4][a-d]?(?: ?n[0-3x][a-c]? ?m[01x]|n[0-3x][a-c]?)', 'figo',
  '(?:stage|stg) (?:i{1,3}|iv|[1-4])[abc]? (?:ca|disease|breast|cervi[a-z]*|prost[a-z]*)', 'fungating',
  'suspicious (?:mass|lesion|lump|node|nodule)[a-z]*', 'space[- ]?occupying', 'icsol',
  '[a-z]{3,}(?:tinib|ciclib|parib|rubicin|taxel|plas?tin)', 'jejere', '(?:ciwon|cutar) (?:dajin?|kansar?|sankarar?)',
  'sankarar (?:mama|nono|jini|mahaifa)', 'oria kansa', 'ca ?c(?:v|er)?x',
  'mets? (?:to|in) (?:the )?(?:bones?|liver|lungs?|brain|spine|nodes?)',
  '(?:multiple|widespread|extensive|no|nil|for) mets(?! ?[0-9])', 'secondaries', 'secondary deposits?',
  'bx(?! of [0-9])', 'tru[- ]?cut', '(?:immuno[- ]?histo[a-z]*|ihc)', 'fine[- ]?needle[a-z]*', '[hl]g?sil', 'asc-?us',
  'aceto-?white', 'visual inspection with acetic', 'cervical (?:dysplas|intraepith)[a-z]*',
  'radical (?:hyster|prostat|nephrec|cystec|vulvec)[a-z]*', 'mrm', 'modified radical', 'wide local excision',
  'axillary (?:clearance|node dissection)', 'sentinel (?:lymph )?nodes?', 'her-?2(?:[/ ]{0,2}neu)?',
  'her 2[/ ]{0,2}(?:neu|pos[a-z]*|neg[a-z]*|[+-]ve|status)', 'er ?/ ?pr', 'triple[- ]neg[a-z]*', 'tnbc',
  'ema[-/ ]?co', '(?:bep|caf|fac|fec|tac|cvp|copp|cop|flot|vac|mac) (?:regimen|protocol|chemo[a-z]*)',
  '(?:cis|carbo|oxali)[- ]?plat[a-z]*', 'cyclophos[a-z]*', 'anastra?zol[a-z]*', 'zol[ae]n?dron[a-z]*',
  'tamox[iy]?(?:f|ph)[a-z]*', 'femara', 'honvan', 'androcur', 'cyproterone[a-z]*', 'g-?csf', 'xrt', 'ebrt', 'linac',
  'tele-?therapy', '(?:in )?[0-9]+ ?(?:fractions?|#) (?:of )?(?:rt|radi)[a-z]*', 'rt [0-9]+ ?(?:fractions?|#|gy)',
  '[0-9]+ ?gy', 'onc[.]? (?:clinic|unit|ward|review|dept|team)',
  '(?:rad|med|medical|clinical|surg|surgical|gynae|paed|ha?em|ha?emato)[. -]{0,2}onc[a-z]*',
  'prostr?ate? (?:specific )?antigen', 'bcr[-/ ]?abl', 'blast (?:cells?|crisis)', '[0-9]+ ?% blasts', 'bone marrow',
  'all (?:in remission|on maintenance)', 'pre-?b all', 'dlbcl', 'plasma ?cytoma', 'para-?protein[a-z]*',
  'wilm\'?s\'?', 'ewing\'?s', 'marjolin[a-z\']*', 'paget\'?s? disease of (?:the )?(?:nipple|breast)',
  '(?:intracranial|intra-cranial|brain|cerebral|nasopharyngeal) (?:sol|mass|lesion)[a-z]*',
  'sol (?:in |of )?(?:the )?(?:brain|liver|lung)', '[a-z]*adenoma[a-z]*', 'prolactinoma[a-z]*', 'phyll[a-z]des',
  'nipple (?:retract|invers)[a-z]*', 'retracted nipple', 'kansar (?:mama|nono|mahaifa|jini|huhu|hanta)',
  'dajin (?:mama|nono|mahaifa)',
  // v9, genetic and family illness.
  'genetic[a-z]*', 'heredit[a-z]*', 'inherit[a-z]*', 'familial', 'consanguin[a-z]*', 'congenital[a-z]*',
  'inborn error[a-z]*', 'birth defects?', 'trisom[a-z]*', 'chromosom[a-z]*', 'karyotyp[a-z]*',
  '(?:down|turner|edward|patau|noonan|angelman|klinefelter|marfan|lynch|li[- ]fraumeni|alport)(?:\'?s)? (?:syndrome|synd|sy)',
  'mongol(?:ism|oid)', 'klinefelter[a-z\']*', 'marfan[a-z\']*', 'fragile[- ]x', 'prader[- ]willi',
  'huntington\'?s? (?:disease|chorea)', 'wilson\'?s? disease', 'ha?emophilia(?:c|cs)?', 'von ?willebrand[a-z\']*',
  'vwd', 'factor (?:viii|ix|8|9)', 'g[- ]?6[- ]?p[- ]?d[a-z]*', 'glucose[- ]6[- ]phos[a-z]*', 'favism',
  'spherocyt[a-z]*', 'cystic fibrosis', 'phenylketonuria', 'pku', 'galactosa?emia', 'ha?emochromatosis',
  'porphyri[a-z]*', 'gaucher[a-z\']*', 'tay[- ]sachs', 'albin(?:o|os|ism)', 'achondroplas[a-z]*', 'dwarfism',
  'osteogenesis imperfecta', 'ehlers[- ]?danlos', '(?:muscular|myotonic) dystroph[a-z]*', 'duchenne[a-z\']*',
  'spinal muscular atrophy', 'neurofibromatos[a-z]*', 'nf[- ]?[12]', 'tuberous sclerosis', 'retinitis pigmentosa',
  'polycystic kid[a-z]*', '(?:a[dr]?|ad|ar)?pc?kd', 'xeroderma', 'friedreich[a-z\']*', 'charcot[- ]marie',
  '(?:x|sex)[- ]linked', 'autosomal', 'brca[- ]?[12]?', 'mutat[a-z]*',
  'genes? (?:test|therap|mutat|defect|analys|panel|xpert sickle)[a-z]*', 'genom[a-z]*',
  'dna[: ]{1,2}(?:test|analys|result|profil|sequenc|match)[a-z]*', 'paternity (?:test|dispute|result|issue)[a-z]*',
  '(?:dna|disputed|dna for) paternity', 'carrier (?:status|test|screen|state)[a-z]*', 'dysmorph[a-z]*', 'syndromic',
  'ambiguous genitalia', 'intersex[a-z]*', 'f[./ ]{0,2}m?[./ ]{0,2}hx', 'f/?m?h[.]? ?[:=-]{1,2} ?[a-z]*',
  'f[&/ ]{0,2}m?[&/ ]{0,2}s[&/ ]{0,2}hx',
  'fam[a-z]{0,5}[.,:&/ -]{1,3}(?:(?:and|&|/|medical|med|social|soc|health|drug|past)[.&/ -]{1,3}){0,4}(?:hx|h/o|hist[a-z]*|background|illness[a-z]*|diseases?|traits?)',
  'family members? (?:(?:with|who|has|have|had|is|are|also|both|a|an|the|known|same|similar) )*(?:dm|htn|hypertens[a-z]*|diabet[a-z]*|asthma[a-z]*|strokes?|cva|scd|epilep[a-z]*|illness[a-z]*|diseases?|conditions?|complaints?|affected|sick|died|suffer[a-z]*|diagnos[a-z]*)',
  '(?:runs?|running|hx|history|h/o|common|known) in (?:the |her |his |their )?family',
  '(?:mother|father|mum|dad|brother|sister|sibling|twin|parent|uncle|aunt|cousin|grand ?(?:mother|father|parent|ma|pa))s?(?: ?[:=,-]{1,2})? (?:(?:is|was|are|were|has|have|had|both|also|a|an|the|known|k/c|kc|khx|late|with|who|on|suffer(?:s|ed)? from) ){0,5}(?:diabet[a-z]*|hypertens[a-z]*|k?dm|kht|k?htn|asthma[a-z]*|strokes?|cva|ckd|(?:kidney|heart|renal|liver) (?:disease|failure|problem)|(?:similar|same) (?:illness|condition|complaint|problem|disease|history)[a-z]*)',
  '(?:mother|father|mum|dad|brother|sister|sibling|twin|parent|uncle|aunt|cousin|grand ?(?:mother|father|parent|ma|pa))s? (?:[a-z]+ )?(?:died|dead|deceased)(?: [a-z0-9]+){0,3} (?:of|from|due to|following|after) [a-z]*',
  '(?:first|1st|second|2nd) cousins?', 'cousin marriage', 'arun idile', '(?:ciwon|cutar) (?:na )?gado', 'famhx',
  '(?:f/h|fh) ?(?:nil|nad|none|of|[+] ?ve|- ?ve|[+]|pos[a-z]*|neg[a-z]*|not|htn|dm|hypertens[a-z]*|diabet[a-z]*|asthma[a-z]*|sig[a-z]*|unremark[a-z]*)',
  '(?:no|nil|[+] ?ve|pos[a-z]*|neg[a-z]*|strong|known) f/?h', 'f/h/o',
  '(?:htn|dm|hypertens[a-z]*|diabet[a-z]*|asthma[a-z]*|atopy|scd|strokes?|cva|cancer|illness|diseases?|complaints?|condition|problem) in (?:the |her |his |their |both )?(?:family|parents?|siblings?)',
  'pedigree', 'genogram', 'down(?:\'s|s)? (?:syn(?:d[a-z]{0,4})?|baby|child|pt|patient|phenotype|facies)', 'down\'s',
  '4[5-8][, ]{0,2}x[xyo]{1,3}', '(?:wilson|huntington|christmas)\'?s? (?:dx|dz|disease)', 'neurofibrom[a-z]*',
  'fanconi[a-z\']*', 'vwf', 'g6dp', '(?:arun|aisan) (?:idile|iran|ajogunba|abinibi)',
  // v9, epilepsy, seizures and convulsions.
  '(?:anti[- ]?)?epil[ei]p[a-z]*', 's(?:ei|ie|e)[sz]i?ures?', 'seizing', '(?:anti[- ]?)?convuls[a-z]*',
  '(?:post|inter)?[- ]?ictal', 'tonic[- /]{0,3}clonic', 'gtcs', 'gtc (?:seiz|sz|conv|fit|epil|attack|x ?[0-9])[a-z]*',
  '(?:h/o|hx of|known) gtc', 'myoclon[a-z]*', 'grand[- ]?mal', 'petit[- ]?mal', 'absence attacks?',
  'todd\'?s? pa[rl][a-z]*', 'eeg', 'electro[- ]?encephalo[a-z]*',
  '(?:aeds|(?:on|started|start|commence|commenced|continue|stopped|stop|defaulted|not on|his|her|no|nil|current|dose of) aed|aed (?:levels?|compliance|dose))',
  '(?:had|has|having|have|h/o|hx of|history of|c/o|of|multiple|recurrent|several|frequent|nocturnal|febrile|further|more|[0-9]+x?) fits',
  'no fits', 'fits? (?:x ?[0-9]|since|disorder|attacks?|episodes?|last (?:night|week|month|year))',
  'had (?:a|an|another|one|first) (?:epileptic |single )?fit',
  'fitting (?:child|baby|episodes?|attacks?|x ?[0-9]|since|on arrival|actively|now|again|at home)',
  '(?:was|is|still|been|started|stopped|actively|child|baby|pt|patient) fitting(?! (?:well|snug|proper|him|her|in))',
  'jerking', 'jerky movements?',
  '(?:up[- ]?(?:ward )?roll(?:ed|ing)(?: of)?|rolling(?: up)?(?: of)?) (?:the |both |his |her )?eye(?:s|balls?)?',
  '(?:foam|froth)(?:ing|s|ed|y)? (?:at|from|in|dey) (?:the |his |her )?mouth', 'phen(?:o|or|ol) ?ba?r?b[a-z]*',
  'lev[a-z]*racetam', 'phen[iy]to[iy]n[a-z]*', 'luminal [0-9]+ ?m?g?', 'cbz', 'vpa', 'warapa', 'far?fa[dƀ-ʯ]iy{0,2}a',
  'oria akw?ukwu', 'aisan giri',
  '[?+]? ?fits(?! (?:well|snugly|properly|perfectly|tightly|loosely|comfortably|nicely|ok|good|him|her|his|the|in|into|criteria|all)(?![a-z])(?! contr))',
  '(?:last|previous|prior|nil|episodes? of|attacks? of|[0-9]+|had|another|eclamptic|epileptic|focal|febrile) fit(?! (?:for|and|to|note|cert|test|well)[a-z]*)',
  'no fit(?! ?[a-z])', 'fit[- ](?:free|charts?|frequen[a-z]*|lasted|lasting)', 'fitted (?:x ?[0-9]|twice|thrice)',
  '(?:child|baby|pt|patient) fitted(?! (?:with|for|w/)[a-z]*)',
  '(?:c/o|brought in|came in|noted|h/o|hx of|history of) fitting(?! (?:well|shoes|glasses|lens|denture)[a-z]*)',
  'szs?(?![: ]{0,2}[0-9])', '(?:feb|febrile|h/o|hx of|no|nil|multiple|recurrent|had|c/o)[.]? conv',
  'conv[.]? x ?[0-9]', 'infantile spasms?', 'lennox[- ]?gastaut', 'jacksonian', 'salaam attacks?', 'drop attacks?',
  'eyes? rolling', 'tongue[- ]bit[a-z]*', 'bit(?:ten|ing)? (?:his |her |the )?tongue', 'phenob[a-z]*',
  'pheno [0-9]+ ?mg', 'pht [0-9]+ ?mg', 'carba [0-9]+ ?mg', 'carba(?:maz|zep)[a-z]*', 'sod[.]? val[a-z]*',
  'depak[a-z]*', 'epival', 'valparin', 'lamictal', 'kepp?r+a', 'zeptol', '(?:giri mu|ni giri|giri x ?[0-9])',
  // v9, erectile dysfunction and sexual function.
  'erectile[a-z]*', 'erections?', 'impoten[a-z]*',
  'sex(?:ual)?(?:ly)? (?:dysf|function|weak|perform|inadequ|satisf|debil|drive|desire|arous|problem|difficult|urge|enhanc|stimul|stamina|therap)[a-z]*',
  '[a-z]*ejac[a-z]*', 'libido', 'peyronie[a-z\']*', 'an?orgasm[a-z]*', 'orgasm[a-z]*',
  '(?:weak|small|bent|curved) penis', 'manhood',
  '(?:penis|penile) (?:weak|dysfunc|implant|prosthe|pump|inject|doppler|curv|fract|enlarg)[a-z]*', 'pde[- ]?5[a-z]*',
  'iief(?:-?5)?', 'hypogonad[a-z]*', 'androlog[a-z]*', '[a-z]+denafil[a-z]*', 'aphrodisiac[a-z]*',
  '(?:c/o|known|dx|diagnosis|diagnosed|chronic|severe|mild|has|dm with|treat[a-z]*|drugs? for) ed(?! (?:visit|dept|department|attend|review|physician|doctor|nurse|admission|staff|team|triage|protocol|consultant|registrar|reg|card|follow|first)[a-z]*)',
  'ed (?:x ?[0-9]+ ?(?:/12|yr|year|month)[a-z]*|2 ?[°o]|2[a-z]{0,2} to (?:dm|diab|htn)[a-z]*|(?:secondary|sec|due) to (?:dm|diab|htn|hypert|drug|med)[a-z]*|drugs?|meds?)',
  'man[- ]?power (?:drugs?|medicines?|meds?|tabs?|tablets?|pills?|capsules?)', 'burantashi',
  '(?:karfin|raunin|mutuwar|maganin) (?:maza[a-z]*|gaba)',
  '(?:prick|preeq|preek|penis|manhood|my thing|it|e) (?:no|not|doesn\'?t) (?:dey |de |gree |fit )?(?:stand|rise|rising|erect)[a-z]*(?! up)',
  '(?:dx|diagnosis|imp|impression|assessment)[.]? ?[:=-]{1,2} ?ed(?! (?:visit|dept|department|attend|review|physician|doctor|nurse|admission|staff|team|triage|protocol)[a-z]*)',
  '(?:dm|htn|hypertension|diabetes|bph|pe|luts)(?: ?[,/+&] ?| and )ed(?! (?:visit|dept|department|attend|review|physician|doctor|nurse|admission|staff|team|triage|protocol)[a-z]*)',
  'priapism', 'weak sexually', 'interest in sex',
  '(?:unable to|cannot|can\'?t|not) satisfy (?:his |my |the )?(?:wife|partner|woman)',
  '(?:weak|strong|perform|performing|performance) in bed', 'testoviron', 'andriol', 'cenforce', 'suhagra', 'silagra',
  'tada(?:l[a-z]*|gra)', 'vigorex', 'vega ?100', '(?:black cobra|cobra 12[05])', 'max ?man', 'sildena[a-z]*',
  'bur[au]ntashi', 'saurin inzali', 'oko (?:mi |re |mi o |ko )?ko le',
];

/** A brand as a pattern: its space or hyphen optional ("Duovir-N", "Duovir N", "DuovirN"). */
const brandPattern = (brand: string): string => brand.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/[ -]/g, '[ -]?');

/**
 * A whole word: no letter touches it. A digit may ("DTG50", "2RHZE", "HIV1/2"): since v4 only a letter on either side
 * makes it another word.
 */
const WHOLE_WORDS = [...SENSITIVE_WORD_PATTERNS, ...Object.values(SENSITIVE_BRANDS).flat().map(brandPattern)];
/**
 * In pieces: past about 20,000 characters Node stops optimising a regular expression (this list as one took 60 to 100
 * times longer). A text matches one of the pieces exactly when it matches them all joined.
 */
const PIECE_WORDS = 250;
export const SENSITIVE_WORDS: readonly RegExp[] = Array.from({ length: Math.ceil(WHOLE_WORDS.length / PIECE_WORDS) },
  (_, at) => new RegExp(`(?<![a-z])(?:${WHOLE_WORDS.slice(at * PIECE_WORDS, (at + 1) * PIECE_WORDS).join('|')})(?![a-z])`));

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
  return GENERIC_NAMES.some((generic) => plain.includes(generic)) || SENSITIVE_WORDS.some((words) => words.test(plain));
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
/** Listed titles of v9's classes that have no code on the list. ("Tuberculosis" has none either and stays out: "TB" beside
 * a figure is total bilirubin.) */
const SENSITIVE_TITLES: readonly string[] = ['Epilepsy or seizures', 'Malignant neoplasms of breast'];
const LISTED = [
  ...DRUG_ENTRIES.map(({ key, value }) => ({ key, sensitive: isSensitiveGeneric(value.generic) })),
  ...DIAGNOSIS_ENTRIES.map(({ key, target }) => ({ key,
    sensitive: isSensitiveCode(CODE_OF_TITLE.get(target)) || SENSITIVE_TITLES.includes(target) })),
  ...LAB_ENTRIES.map(({ key }) => ({ key, sensitive: textIsSensitive(key) })),
];
const SENSITIVE_LISTED = LISTED.filter((entry) => entry.sensitive).map((entry) => entry.key);
const ORDINARY_LISTED = LISTED.filter((entry) => !entry.sensitive).map((entry) => entry.key);

/**
 * Ordinary words one slip away from a brand or a condition (Modecate, Abilify, Ambien, Stocrin, Ritalin, Concerta,
 * Complera, depression, and Kamagra, for the surname Kamara): with every ordinary word of the lists, no slip is guessed for them.
 */
const ORDINARY_LOOKALIKES = ['moderate', 'ability', 'ambient', 'storing', 'italian', 'concert', 'compiler',
  'expression', 'repression', 'generic', 'familiar', 'ejection', 'kamara'];
const ORDINARY_WORDS = new Set([...ORDINARY_LOOKALIKES,
  ...ORDINARY_LISTED.flatMap((name) => name.split(/[^a-z]+/)).filter((word) => !textIsSensitive(word))]);

/** The plain words of the conditions (v6), as they are written in full; one slip away from no ordinary word. */
const CONDITION_WORDS = ['pregnancy', 'pregnant', 'miscarriage', 'abortion', 'eclampsia', 'caesarean', 'postpartum',
  'antenatal', 'postnatal', 'stillbirth', 'contraceptive', 'contraception', 'depression', 'schizophrenia', 'psychosis',
  'psychiatric', 'dementia', 'delirium', 'tuberculosis', 'retroviral', 'antiretroviral', 'hepatitis', 'chlamydia',
  'syphilis', 'gonorrhoea', 'gonorrhea', 'trichomoniasis', 'genotype', 'cannabis', 'marijuana', 'cocaine', 'alcoholic',
  'alcoholism', 'suicide', 'suicidal', 'overdose', 'assault', 'carcinoma', 'malignancy', 'leukaemia',
  'leukemia', 'lymphoma', 'metastasis', 'metastatic', 'chemotherapy', 'radiotherapy', 'oncology', 'mastectomy', 'histology',
  'genetic', 'hereditary', 'familial', 'congenital', 'haemophilia', 'hemophilia', 'epilepsy', 'epileptic', 'seizure',
  'seizures', 'convulsion', 'convulsions', 'convulsing', 'erectile', 'impotence', 'impotent', 'ejaculation'];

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

/**
 * OCR learning, phase 2 (owner decision Q43 of 2026-11-11; migrations 0172 and 0173). From an accepted review,
 * ocr-api derives one observation per corrected field of a linked reading item: a digest of the value the reading
 * gave (the text never leaves this process) and the value the reviewer saved when it is a value of a closed list
 * (else NULL: a conflict). The database switches a rule on by itself after 5 identical corrections from 3 staff with
 * no conflict, and ocr-api shows an active rule as a plain suggestion beside the field, "Possibly X? Check the paper".
 * The saved value never changes, the suggestion never goes into the reader's prompt, and a document holding a
 * sensitive item (sensitive-classes.ts) neither teaches nor shows anything.
 *
 * Only linked items teach: Pharmacy medicines (name, strength, frequency) and Lab results (test name, unit) saved
 * with their itemId, and only where the reviewer said the reading was wrong (changeReason 'misread') and named the very
 * field: a value changed because the paper is out of date, or for a reason nobody gave, says nothing about the reading.
 * An item saved unchanged is neither support nor conflict and is not sent. EHR notes (whole text) and unlinked entries
 * teach nothing. 'diagnosis' is reserved: no review links a diagnosis yet.
 *
 * What is never shown (review of 2026-12-28). A rule knows how often a reading was wrong, never how often the same
 * reading was right, so it can question a right one. A strength, a frequency or a unit (another one is another
 * amount) is therefore only counted, never suggested (SHOWN_FIELDS, and 0173's ocr.reading_suggestions), and no name with
 * an amount in it is either; and a name or test the lists know is never questioned (isKnown). Nor is a name no list knows
 * answered with another one: it may be a medicine or test the lists do not have, read rightly ("Ramipril"). What is left to
 * suggest is the list's own spelling, one letter out, of the very word that was read (rightSpelling): "Amoxicillin" beside
 * "Amoxicilin". A rule to any other value is counted and never shown.
 */
import { createHash } from 'node:crypto';
import { listedDrug, listedLabTest, respelledDrug, respelledLabTest, SALT_WORDS, withoutSalts } from './listed-names';
import { listKey } from './lists/diagnosis-list';
import { normaliseDrugName, UNLISTED_LOOKALIKES } from './lists/drug-list';
import { UNLISTED_LAB_LOOKALIKES } from './lists/lab-list';
import { withinFuzzyThreshold } from './lists/list-match';
import { endSigns, FREQUENCY_TABLE, normFrequency, normName, normStrength, normText } from '../quality/normalise';
import { valueIsSensitive } from './sensitive-classes';

export const LEARNING_DIGEST_PREFIX = 'hid.ocr.learning/v1';
export const LEARNING_FIELDS = ['name', 'strength', 'frequency', 'test', 'unit', 'diagnosis'] as const;
export type LearningField = (typeof LEARNING_FIELDS)[number];

/** 0172's constraint on a stored value. */
const STORED_VALUE = /^[A-Za-z0-9][A-Za-z0-9 .,+/%()'-]*$/;
const STRENGTH = /^\d+(?:\.\d+)?(?:mcg|mg|g|ml|iu|%)(?:\/\d*(?:\.\d+)?(?:mcg|mg|g|ml))?$/;
/** A name, test or diagnosis with an amount or a how often in it, but for the one test named so (0172's constraint). */
const DOSED = /^(?!hba1c$).*(?:\d|\b(?:od|bd|bid|tds|tid|qds|qid|nocte|mane|stat|prn|daily|hourly|hrly|nightly|weekly|once|twice|thrice|times)\b)/i;
/**
 * Lab units a value may be saved in (after normStrength's unit spellings; spaces removed), of those 0172 can store:
 * "%", "/hpf" and "x10^9/l" it cannot, so a unit corrected to one of them counts as a value of no list.
 */
export const LAB_UNITS: ReadonlySet<string> = new Set(['g/dl', 'g/l', 'mg/dl', 'mg/l', 'mmol/l', 'umol/l', 'iu/l',
  'u/l', 'iu/ml', 'fl', 'pg', 'cells/ul', 'mm/hr', 'mm/h', 'meq/l',
  'ng/ml', 'pg/ml', 'miu/ml', 'uiu/ml', 'mg', 'g', 'ml', 'sec', 's', 'ratio']);

/**
 * The longest value learning looks at (0174 keeps no more of one either). A longer one is free writing, not a medicine,
 * a test or an amount: it has no key and stands for nothing on a list.
 */
export const MAX_VALUE = 500;
/** More linked entries than one review saves (the website sends at most 200): such a review teaches nothing. */
export const MAX_ENTRIES = 200;

const capitalise = (text: string) => text.charAt(0).toUpperCase() + text.slice(1);

/** A value without its spaces, but for one between two digits: "1 1/2" is one and a half, not "11/2". */
const tight = (text: string): string => text.replace(/(?<!\d) | (?!\d)/g, '');

/**
 * A value as it is compared to see whether the reviewer changed it: case, white space (but between two digits) and a
 * full stop or comma at the end do not count ("5mg", "5 mg" and "5 mg." are one value). 0172's
 * ocr.learning_plain_value does the same.
 */
export function plainValue(value: unknown): string {
  if (typeof value !== 'string') return '';
  const text = value.replace(/[ \t\n\r\f\v\u00a0]+/g, ' ').trim().toLowerCase();
  // A loop, not /[ .,;:]+$/, whose time grows with the square of a run of commas in the middle of a text.
  let end = text.length;
  while (end > 0 && ' .,;:'.includes(text.charAt(end - 1))) end -= 1;
  return tight(text.slice(0, end));
}

/** The reader's own mark after a word it guessed ("500mg?"): a mark, not part of the value (ocr-worker grounding.ts). */
const withoutGuess = (value: string): string => value.replace(/(?<=[^\s?[(])\?+/g, '');

/** "5.0mg" is 5mg, "2.50" is 2.5: a zero after the point is easily read as ten times the amount. */
const plainNumbers = (text: string): string => text.replace(/(\d+)\.(\d+)/g, (_, whole: string, rest: string) => {
  let end = rest.length;
  while (end > 0 && rest.charAt(end - 1) === '0') end -= 1;
  return end === 0 ? whole : `${whole}.${rest.slice(0, end)}`;
});

/** An amount or a unit in its one normal form. */
const amount = (value: string): string => plainNumbers(tight(normStrength(value)));

/** A plain weight in micrograms ("1g" and "1000mg" are one amount), or null. */
function weight(text: string): number | null {
  const found = /^(\d+(?:\.\d+)?)(mcg|mg|g)$/.exec(text);
  return found ? Math.round(Number(found[1]) * { mcg: 1e3, mg: 1e6, g: 1e9 }[found[2] as 'mcg' | 'mg' | 'g']) : null;
}

/** Whether an amount is so much in each ml ("250mg/5ml"): a liquid's, never a tablet's. */
const perMl = (text: string): boolean => /\/[\d.]*ml(?![a-z])/.test(text);

/**
 * The reader's marks for what it could not read or was not sure of (ocr-worker's prompt.ts and grounding.ts): anything in
 * square brackets ("[dose?]", "[unreadable]"), a second reading "(or X?)", what was crossed out, a query "(? on paper)", a
 * sign, and a word it saw cut off ("Am…", "Am...", "Amoxi-").
 */
const READER_MARK = /\[|…|\.\.|\(\s*(?:or\b|\?|sign\)|(?:crossed|struck|scratched)[\s-]*(?:out|through)\b)|-\s*\??\s*$/i;

/** Whether the reader read a value: one with a mark says nothing certain about the paper. */
const wasRead = (value: unknown): value is string => typeof value === 'string' && value.length <= MAX_VALUE
  && !READER_MARK.test(value);

/** The value a reading gave, normalised for the field (what the digest is made of). */
export function readKey(field: LearningField, value: unknown): string {
  if (typeof value !== 'string' || value.length > MAX_VALUE) return '';
  const text = withoutGuess(value);
  switch (field) {
    case 'name': return normName(text);
    case 'strength': return amount(text);
    case 'frequency': return normFrequency(text);
    case 'unit': return amount(text);
    default: return normText(text);
  }
}

/** SHA-256 hex of the prefix, the field and the normalised value read (0172's read_digest). */
export function readDigest(field: LearningField, key: string): string {
  return createHash('sha256').update(`${LEARNING_DIGEST_PREFIX}|${field}|${key}`, 'utf8').digest('hex');
}

/** The list's own spelling of a value a list has, whether or not it may be stored and suggested; else null. */
function listed(field: LearningField, saved: unknown): string | null {
  if (typeof saved !== 'string' || saved.length > MAX_VALUE || !saved.trim()) return null;
  let value: string | null = null;
  switch (field) {
    case 'name': {
      const match = listedDrug(saved);
      value = match ? capitalise(match.brand ?? match.generic) : null;
      break;
    }
    case 'strength': {
      const strength = amount(saved);
      value = STRENGTH.test(strength) ? strength : null;
      break;
    }
    case 'frequency': {
      const code = normFrequency(saved);
      value = Object.hasOwn(FREQUENCY_TABLE, code) ? code : null;
      break;
    }
    case 'test': {
      const title = listedLabTest(saved);
      value = title === null ? null : capitalise(title);
      break;
    }
    case 'unit': {
      const unit = amount(saved);
      value = LAB_UNITS.has(unit) ? unit : null;
      break;
    }
    default: value = null;
  }
  return value;
}

/**
 * The closed-list value a saved field stands for, or null when it is not one (then the observation is a conflict).
 * Exact list matches only: a value the reviewer typed is never respelled into another. A medicine or test whose name holds
 * an amount ("Dextran 70") is null too, so that no amount is ever suggested through a name.
 */
export function listValue(field: LearningField, saved: unknown): string | null {
  const value = listed(field, saved);
  return value !== null && value.length <= 120 && STORED_VALUE.test(value)
    && (CONTEXT_FIELD[field] !== undefined || !DOSED.test(value)) ? value : null;
}

type Rec = Record<string, unknown>;
const isRecord = (value: unknown): value is Rec => typeof value === 'object' && value !== null && !Array.isArray(value);

export interface ReadingItemLike { id: string | null; kind: string; fields: Rec }

/** The reading items of a stored payload, as far as learning needs them. */
export function learningItems(payload: unknown): (ReadingItemLike & { raw: Rec })[] {
  if (!isRecord(payload) || !Array.isArray(payload.items)) return [];
  return payload.items.filter(isRecord).map((item) => ({ raw: item,
    id: typeof item.id === 'string' ? item.id : null, kind: typeof item.kind === 'string' ? item.kind : 'other',
    fields: isRecord(item.fields) ? item.fields : {} }));
}

/** The reading fields learning looks at, per item kind: [field class, reading field name]. */
const READ_FIELDS: Readonly<Record<string, readonly (readonly [LearningField, string])[]>> = {
  medicine: [['name', 'name'], ['strength', 'strength'], ['frequency', 'frequency']],
  lab_result: [['test', 'test'], ['unit', 'unit']],
};

/**
 * What a field of a reading is known by (0172): its class, the digest of the value read, and for a strength,
 * frequency or unit the digest of the medicine or test it was read beside, so that "5 mg" of one medicine is never
 * evidence about another's. A medicine's dosage form and route are part of it: a syrup's strength says nothing about a
 * tablet's, and one whose form was not read stands apart as well. contextDigest is null for a name, test or diagnosis,
 * which stand on their own.
 */
export interface ReadingKey { field: LearningField; readDigest: string; contextDigest: string | null }

/** The field a value was read beside, for the classes that mean nothing without it. */
const CONTEXT_FIELD: Partial<Record<LearningField, 'name' | 'test'>> = { strength: 'name', frequency: 'name',
  unit: 'test' };

/**
 * Other spellings of one dosage form, and nothing more: "SR", "vaginal", "for injection" and every word not listed here
 * stay as they were read, and two forms that are given differently (a syrup and a suspension, an inhaler and a nebule)
 * stay two.
 */
const FORMS: Readonly<Record<string, readonly string[]>> = {
  tablet: ['tab', 'tabs', 'tablet', 'tablets', 'caplet', 'caplets'],
  capsule: ['cap', 'caps', 'capsule', 'capsules'],
  injection: ['inj', 'inject', 'injection', 'injections'],
  ampoule: ['amp', 'amps', 'ampoule', 'ampoules'],
  vial: ['vial', 'vials'],
  syrup: ['syr', 'syrup'],
  suspension: ['susp', 'suspension'],
  mixture: ['mist', 'mixture'],
  inhaler: ['inh', 'inhaler'],
  nebule: ['neb', 'nebs', 'nebule', 'nebules', 'nebuliser', 'nebulizer'],
  ointment: ['oint', 'ointment'],
  suppository: ['supp', 'suppository', 'suppositories'],
  pessary: ['pessary', 'pessaries'],
  drops: ['drop', 'drops', 'gtt'],
  cream: ['cream', 'creams'],
  gel: ['gel', 'gels'],
  lotion: ['lotion', 'lotions'],
};
/** The routes by the way they are written ("IV", "i.v.", "intravenous"). */
const ROUTES: Readonly<Record<string, readonly string[]>> = {
  iv: ['iv', 'intravenous', 'intravenously'],
  im: ['im', 'intramuscular', 'intramuscularly'],
  sc: ['sc', 'subcut', 'subcutaneous', 'subcutaneously'],
  po: ['po', 'oral', 'orally'],
  pr: ['pr', 'rectal', 'rectally'],
  pv: ['pv', 'vaginal', 'vaginally'],
  sl: ['sl', 'sublingual', 'sublingually'],
  top: ['top', 'topical', 'topically'],
  inh: ['inh', 'inhaled', 'inhalation'],
};
const spellings = (lists: Readonly<Record<string, readonly string[]>>) =>
  new Map(Object.entries(lists).flatMap(([one, words]) => words.map((word) => [word, one] as const)));
const FORM_OF_WORD = spellings(FORMS);
const ROUTE_OF_WORD = spellings(ROUTES);
const NO_SPELLINGS: ReadonlyMap<string, string> = new Map();

/** The words of a form or route: each once, in one spelling and one order. "i.v." is one word. */
function wordsOf(value: unknown, known: ReadonlyMap<string, string>): string[] {
  if (typeof value !== 'string' || value.length > MAX_VALUE) return [];
  return normText(withoutGuess(value)).replace(/(?<![a-z])([a-z])\.(?=[a-z](?![a-z]))/g, '$1').split(/[^a-z0-9]+/)
    .filter(Boolean).map((word) => known.get(word) ?? word);
}
const once = (words: readonly string[]): string => [...new Set(words)].sort().join(' ');

/** Two spellings of one salt. */
const SALT_SPELLINGS: ReadonlyMap<string, string> = new Map([['sulphate', 'sulfate'], ['hcl', 'hydrochloride']]);

/**
 * Whether two spellings of one medicine's name differ in the form, route or salt they name ("Inj Diclofenac" and "Tab
 * Diclofenac", "Diclofenac sodium" and "Diclofenac potassium"): another thing to give. One that names none says nothing.
 */
export function namesAnother(read: unknown, saved: unknown): boolean {
  const named = (name: unknown) => {
    const words = wordsOf(name, SALT_SPELLINGS);
    const forms = words.filter((word) => FORM_OF_WORD.has(word));
    const routes = words.filter((word) => !FORM_OF_WORD.has(word) && ROUTE_OF_WORD.has(word));
    const salts = words.filter((word) => SALT_WORDS.has(word) && !FORM_OF_WORD.has(word) && !ROUTE_OF_WORD.has(word));
    return [forms.map((word) => FORM_OF_WORD.get(word)!), routes.map((word) => ROUTE_OF_WORD.get(word)!), salts].map(once);
  };
  const after = named(saved);
  return named(read).some((one, at) => one !== '' && after[at] !== '' && one !== after[at]);
}

const LOOKALIKES: ReadonlySet<string> = new Set(UNLISTED_LOOKALIKES.map(normaliseDrugName));
const LAB_LOOKALIKES: ReadonlySet<string> = new Set(UNLISTED_LAB_LOOKALIKES.map(listKey));

/**
 * Whether a name or test as read is one the lists know: a listed one, in the reader's display form too, a real one they
 * keep as a look-alike ("Pefloxacin"), or either with a form, a route, a salt or an amount beside it ("Supp Paracetamol",
 * "Amlodipine 5mg"). It is a right reading as far as anybody can tell, so it is never questioned.
 */
function isKnown(field: LearningField, value: string): boolean {
  const read = withoutGuess(value);
  if (listed(field, value) !== null || listed(field, read) !== null) return true;
  if (field === 'test') return LAB_LOOKALIKES.has(listKey(read));
  const name = nameAlone(read, /\d|^(?:mcg|mg|g|ml|iu)$/);
  return LOOKALIKES.has(name) || listedDrug(name) !== null;
}

/** A medicine's name without the form, route, salt and amount written beside it. */
const nameAlone = (name: string, amounts: RegExp): string => normaliseDrugName(name).split(' ').filter((word) => !amounts.test(word)
  && !SALT_WORDS.has(word) && !FORM_OF_WORD.has(word) && !ROUTE_OF_WORD.has(word)).join(' ');

/**
 * The one value that may be suggested beside a name or test as read: the list's own spelling of the very word that was
 * read, one letter out by the reading lists' strict matching (same first letter, same numbers and short words, six letters
 * or more, one listed name only and no real one near it that the lists do not have), whatever form, route, salt or amount
 * stands beside it. Null for anything further off, which may be another medicine or test read rightly ("Uric acid"), and
 * where the list has the word under another name ("Adrenalin" is not on the paper as "Epinephrine").
 */
export function rightSpelling(field: LearningField, value: string): string | null {
  const read = withoutGuess(value);
  if (field === 'test') {
    const title = respelledLabTest(read);
    return title !== null && withinFuzzyThreshold(listKey(read), listKey(title)) ? capitalise(title) : null;
  }
  if (field !== 'name') return null;
  // "B12" is part of a name, "500mg" and "500" are not.
  for (const name of [normaliseDrugName(read), nameAlone(read, /^\d*(?:mcg|mg|g|ml|iu)?$/)]) {
    const match = respelledDrug(name);
    if (match === null) continue;
    const listedName = match.brand ?? match.generic;
    // "Sulphate" is "sulfate" ("Ferous sulphate": Ferrous sulfate).
    return [name, withoutSalts(name), name.replace(/sulph/g, 'sulf')]
      .some((one) => withinFuzzyThreshold(one, normaliseDrugName(listedName)))
      ? capitalise(listedName) : null;
  }
  return null;
}

/** The form and route words before a medicine's name ("Inj", "IV"), in one spelling; the name's last word is its own. */
function leadingWords(name: unknown): { forms: string[]; routes: string[] } {
  const found = { forms: [] as string[], routes: [] as string[] };
  for (const word of wordsOf(name, NO_SPELLINGS).slice(0, -1)) {
    const form = FORM_OF_WORD.get(word);
    const route = ROUTE_OF_WORD.get(word);
    if (form !== undefined) found.forms.push(form);
    else if (route !== undefined) found.routes.push(route);
    else break;
  }
  return found;
}

/**
 * The dosage form a medicine was read with: all the words of the item's own form field and any form word before its name
 * ("Syr Paracetamol", which normName drops); '' where neither says.
 */
export function readForm(itemFields: Record<string, unknown>): string {
  return once([...wordsOf(itemFields.form, FORM_OF_WORD), ...leadingWords(itemFields.name).forms]);
}

/** The route a medicine was read with: its own field, or a route written before its name ("IV Ceftriaxone"). */
export function readRoute(itemFields: Record<string, unknown>): string {
  return once([...wordsOf(itemFields.route, ROUTE_OF_WORD), ...leadingWords(itemFields.name).routes]);
}

/**
 * The key of one field of an item, or null when its value, or the name or test (or the form or route) it belongs to, was
 * not read: missing, or one of the reader's marks for what it could not read. A guess on such a mark would put a medicine
 * or an amount before the reviewer exactly where nothing could be read.
 */
function keyOf(field: LearningField, name: string, itemFields: Rec): ReadingKey | null {
  if (!wasRead(itemFields[name])) return null;
  const read = readKey(field, itemFields[name]);
  if (!read) return null;
  const contextField = CONTEXT_FIELD[field];
  if (contextField === undefined) return { field, readDigest: readDigest(field, read), contextDigest: null };
  if (!wasRead(itemFields[contextField])) return null;
  const context = readKey(contextField, itemFields[contextField]);
  if (!context) return null;
  if (contextField === 'test') {
    return { field, readDigest: readDigest(field, read), contextDigest: readDigest(contextField, context) };
  }
  for (const beside of [itemFields.form, itemFields.route]) if (typeof beside === 'string' && !wasRead(beside)) return null;
  return { field, readDigest: readDigest(field, read), contextDigest: readDigest(contextField,
    `${context}|form:${readForm(itemFields)}|route:${readRoute(itemFields)}`) };
}

const keyText = (key: ReadingKey) => `${key.field}|${key.readDigest}|${key.contextDigest ?? ''}`;

/** One field of a linked item: its key, what the reading gave and what the reviewer saved. */
export interface FieldPair { itemId: string; field: LearningField; key: ReadingKey | null; read: unknown;
  saved: unknown;
  /** What the reviewer saved as the dose, beside the strength: the reader has one amount for both. */
  dose?: unknown }

/** The linked field pairs of a review (Pharmacy medicines and Lab results with their itemId); none of an outsize one. */
export function linkedFieldPairs(targetDomain: string, acceptedFields: unknown, payload: unknown): FieldPair[] {
  const fields = isRecord(acceptedFields) ? acceptedFields : {};
  const items = new Map(learningItems(payload).filter((item) => item.id !== null)
    .map((item) => [item.id as string, item]));
  const pairs: FieldPair[] = [];
  const entries = (list: unknown) => (Array.isArray(list) && list.length <= MAX_ENTRIES ? list.filter(isRecord) : []);
  const add = (entry: Rec, kind: string, saved: Partial<Record<LearningField, string>>) => {
    const item = typeof entry.itemId === 'string' ? items.get(entry.itemId) : undefined;
    if (!item || item.kind !== kind) return;
    for (const [field, name] of READ_FIELDS[kind] ?? []) {
      pairs.push({ itemId: item.id as string, field, key: keyOf(field, name, item.fields), read: item.fields[name],
        saved: entry[saved[field] as string], ...(field === 'strength' ? { dose: entry.doseText } : {}) });
    }
  };
  if (targetDomain === 'PHARMACY') {
    for (const entry of entries(fields.medications)) {
      add(entry, 'medicine', { name: 'medicationText', strength: 'strengthText', frequency: 'frequencyText' });
    }
  } else if (targetDomain === 'LAB') {
    for (const entry of entries(fields.observations)) add(entry, 'lab_result', { test: 'testName', unit: 'unit' });
  }
  return pairs;
}

/**
 * What the reading says about one item, content-free (0174's columns of the 0172 observations): whether a line it
 * cites was read as handwritten, its confidence, whether it had a strength, dose or frequency check, who read it and
 * whether its page was a hard page. Codes and booleans only; null where the reading does not say.
 */
export interface ReadingFacts {
  sourceHandwritten: boolean | null;
  readingConfidence: 'clear' | 'check_carefully' | null;
  doseSpecificFlag: boolean | null;
  readBy: 'first_pass' | 'reread' | null;
  hardPage: boolean | null;
}

/** The reader's check reasons that are about a strength, dose or frequency (ocr-worker reading/items.ts, hard-page.ts). */
export const DOSE_CHECK_REASONS: ReadonlySet<string> = new Set(['strength_mismatch', 'strength_not_as_written',
  'strength_missing', 'number_not_in_text_read', 'frequency_mismatch', 'frequency_missing', 'readings_disagree']);

const NO_FACTS: ReadingFacts = { sourceHandwritten: null, readingConfidence: null, doseSpecificFlag: null,
  readBy: null, hardPage: null };

/** The facts of each item of a reading, by item id, from its structured payload and the extraction's provenance. */
export function readingFacts(payload: unknown, provenance?: unknown): Map<string, ReadingFacts> {
  const handwritten = new Map<string, boolean>();
  if (isRecord(payload) && Array.isArray(payload.pages)) {
    for (const page of payload.pages.filter(isRecord)) {
      for (const line of Array.isArray(page.lines) ? page.lines.filter(isRecord) : []) {
        if (typeof line.id === 'string' && typeof line.handwritten === 'boolean') handwritten.set(line.id, line.handwritten);
      }
    }
  }
  const reading = isRecord(provenance) && isRecord(provenance.reading) ? provenance.reading : undefined;
  const hardPages = reading && Array.isArray(reading.hardPages)
    ? new Set(reading.hardPages.filter((page): page is number => Number.isInteger(page))) : undefined;
  const facts = new Map<string, ReadingFacts>();
  for (const { raw, id } of learningItems(payload)) {
    if (id === null) continue;
    const cited = (Array.isArray(raw.lineIds) ? raw.lineIds : []).filter((line): line is string => typeof line === 'string')
      .filter((line) => handwritten.has(line));
    const reasons = Array.isArray(raw.checkReasons) ? raw.checkReasons.filter((code) => typeof code === 'string') : null;
    facts.set(id, {
      sourceHandwritten: cited.length === 0 ? null : cited.some((line) => handwritten.get(line)),
      readingConfidence: raw.confidence === 'clear' || raw.confidence === 'check_carefully' ? raw.confidence : null,
      doseSpecificFlag: reasons === null ? null : reasons.some((code) => DOSE_CHECK_REASONS.has(code as string)),
      readBy: raw.readBy === 'first_pass' || raw.readBy === 'reread' ? raw.readBy : null,
      hardPage: hardPages === undefined || !Number.isInteger(raw.page) ? null : hardPages.has(raw.page as number),
    });
  }
  return facts;
}

/** Two items with one key: a flag is true when either is, unknown only when neither says; the more careful code wins. */
function mergeFacts(a: ReadingFacts, b: ReadingFacts): ReadingFacts {
  const flag = (x: boolean | null, y: boolean | null) => (x === true || y === true ? true : x === null || y === null ? null : false);
  return {
    sourceHandwritten: flag(a.sourceHandwritten, b.sourceHandwritten),
    readingConfidence: a.readingConfidence === 'check_carefully' || b.readingConfidence === 'check_carefully'
      ? 'check_carefully' : a.readingConfidence ?? b.readingConfidence,
    doseSpecificFlag: flag(a.doseSpecificFlag, b.doseSpecificFlag),
    readBy: a.readBy === 'reread' || b.readBy === 'reread' ? 'reread' : a.readBy ?? b.readBy,
    hardPage: flag(a.hardPage, b.hardPage),
  };
}

/** itemId says which item of the review it came from: the database checks that it may teach, and keeps no id. */
export interface Observation extends ReadingFacts, ReadingKey { suggestValue: string | null; itemId: string }

/** What the reviewer said about one item they corrected. */
export interface ItemReview {
  /** They said the reading was wrong, and nothing else: only then does the item teach anything. */
  misread: boolean;
  /** They said the paper is out of date. */
  clinicalUpdate: boolean;
  /** They corrected its medicine or test name. */
  nameCorrected: boolean;
  /** The fields they corrected: only what they named was misread. */
  named: Set<LearningField>;
}

/**
 * The fields a correction's own field name stands for. A result is a value and its unit in one box, so a corrected
 * result names the unit; a dose is no field the reader has.
 */
const FIELDS_OF_CORRECTION: Readonly<Record<string, readonly LearningField[]>> = { medicationText: ['name'],
  strengthText: ['strength'], frequencyText: ['frequency'], test: ['test'], result: ['unit'] };
/** And the field classes it names (corrections[].fields); a laboratory test's name is its test. */
const FIELDS_OF_CLASS: Readonly<Record<string, readonly LearningField[]>> = { name: ['name', 'test'],
  strength: ['strength'], frequency: ['frequency'], unit: ['unit'] };
const fieldsNamed = (correction: Rec): LearningField[] => [
  ...(typeof correction.field === 'string' && Object.hasOwn(FIELDS_OF_CORRECTION, correction.field)
    ? FIELDS_OF_CORRECTION[correction.field] as readonly LearningField[] : []),
  ...(Array.isArray(correction.fields) ? correction.fields : []).flatMap((name) =>
    (typeof name === 'string' && Object.hasOwn(FIELDS_OF_CLASS, name) ? FIELDS_OF_CLASS[name] as readonly LearningField[] : [])),
];

/**
 * What a review's corrections say about each item. The website sends the reason (optional) on the item's first
 * correction, and it stands for the whole item; two different reasons, or one nobody knows, are no reason to learn.
 */
export function itemReviews(corrections: unknown): Map<string, ItemReview> {
  const reviews = new Map<string, ItemReview>();
  const unclear = new Set<string>();
  for (const correction of Array.isArray(corrections) ? corrections : []) {
    if (!isRecord(correction) || typeof correction.itemId !== 'string') continue;
    const review = reviews.get(correction.itemId) ?? { misread: false, clinicalUpdate: false, nameCorrected: false,
      named: new Set<LearningField>() };
    const reason = correction.changeReason;
    if (reason === 'misread') review.misread = true;
    else if (reason !== undefined && reason !== null) unclear.add(correction.itemId);
    if (reason === 'clinical_update') review.clinicalUpdate = true;
    for (const field of fieldsNamed(correction)) review.named.add(field);
    review.nameCorrected = review.named.has('name') || review.named.has('test');
    reviews.set(correction.itemId, review);
  }
  for (const itemId of unclear) reviews.get(itemId)!.misread = false;
  return reviews;
}

/**
 * The items whose medicine or test name was itself corrected. Their strength, frequency and unit were read beside a
 * name that was not on the paper, so a rule from them would be about the wrong medicine: "Atenolol 50mg" corrected to
 * "Amoxicillin 500mg" says nothing about atenolol.
 */
function misnamedItems(pairs: readonly FieldPair[], reviews: ReadonlyMap<string, ItemReview>): Set<string> {
  const misnamed = new Set([...reviews].filter(([, review]) => review.nameCorrected).map(([itemId]) => itemId));
  for (const pair of pairs) {
    if ((pair.field === 'name' || pair.field === 'test') && plainValue(pair.read) !== plainValue(pair.saved)) {
      misnamed.add(pair.itemId);
    }
  }
  return misnamed;
}

/** The item kinds 0174 records corrections of. A 'note' is free text about the patient and is never recorded. */
export const RECORDED_KINDS: ReadonlySet<string> = new Set(['medicine', 'diagnosis', 'allergy', 'lab_result', 'vital']);

/** Whether a review has a correction 0174 may record: one naming an item of the reading that is not a note. */
export function hasItemCorrections(corrections: unknown, payload: unknown): boolean {
  if (!Array.isArray(corrections)) return false;
  const recorded = new Set(learningItems(payload).filter((item) => RECORDED_KINDS.has(item.kind))
    .map((item) => item.id));
  return corrections.some((correction) => isRecord(correction) && typeof correction.itemId === 'string'
    && recorded.has(correction.itemId));
}

/**
 * Whether a value saved is the value read in other writing: case, spaces, unit and frequency spellings, the reader's own
 * guess mark, a zero after the point, or another name of the same list entry. The reader made no mistake there.
 */
export function sameReading(field: LearningField, read: unknown, saved: unknown): boolean {
  if (typeof read !== 'string' || typeof saved !== 'string') return false;
  const guessless = withoutGuess(read);
  if (plainValue(guessless) === plainValue(saved)) return true;
  const key = readKey(field, read);
  const savedKey = readKey(field, saved);
  if (key !== '' && key === savedKey) return true;
  if (field === 'strength' && weight(key) !== null && weight(key) === weight(savedKey)) return true;
  const entry = listed(field, read) ?? listed(field, guessless);
  return entry !== null && entry === listed(field, saved);
}

/**
 * Whether the correction only wrote the value read another way: the same reading, and nothing lost that makes it another
 * value, which the comparison drops: a minus sign ("-2.5", "O-"), or a name's form, route or salt.
 */
export const isRespelling = (field: LearningField, read: string, saved: string): boolean => sameReading(field, read, saved)
  && (field === 'name' ? !namesAnother(read, saved) : endSigns(read) === endSigns(saved));

/** The most corrections 0174 reads of one review. */
const MAX_CORRECTIONS = 1000;
/** Where each corrected field stands: the reading's own field, the list of accepted entries, and how it is compared. */
const CORRECTED: Readonly<Record<string, { list: string; saved: string; as: LearningField }>> = {
  medicationText: { list: 'medications', saved: 'medicationText', as: 'name' },
  strengthText: { list: 'medications', saved: 'strengthText', as: 'strength' },
  doseText: { list: 'medications', saved: 'doseText', as: 'strength' },
  frequencyText: { list: 'medications', saved: 'frequencyText', as: 'frequency' },
  test: { list: 'observations', saved: 'testName', as: 'test' },
  result: { list: 'observations', saved: 'valueText', as: 'strength' },
  reading: { list: 'items', saved: 'reading', as: 'diagnosis' },
};
const text = (value: unknown): string => (typeof value === 'string' || typeof value === 'number' ? String(value).trim() : '');

/** One corrected field, as ocr.record_reading_corrections (0174) knows it. */
export interface CorrectedField { itemId: string; field: string }

/**
 * The corrected fields whose saved value is the value read in other writing (isRespelling): "bd" typed as "twice daily",
 * "5mg" as "5 milligrams", "500mg?" without the reader's guess mark. The reviewer's one reason stands for the whole item,
 * so 0174 keeps such a correction, but never counts it as a misreading. The two values are the ones 0174 records: the
 * reader's own field, and what the review accepted for it, else the correction's new value. A dose is compared with the
 * one amount the reader reads. Each field of an item is looked at once, as 0174 records it once, and a value longer than
 * MAX_VALUE is free writing, never a respelling.
 */
export function respelledFields(corrections: unknown, acceptedFields: unknown, payload: unknown): CorrectedField[] {
  if (!Array.isArray(corrections) || corrections.length === 0) return [];
  const accepted = isRecord(acceptedFields) ? acceptedFields : {};
  const byId = <T>(entries: readonly T[], id: (entry: T) => unknown) => {
    const found = new Map<unknown, T>();
    for (const entry of entries) if (!found.has(id(entry))) found.set(id(entry), entry);
    return found;
  };
  const items = byId(learningItems(payload), (item) => item.id);
  const lists = new Map(['medications', 'observations', 'items'].map((name) => {
    const list = accepted[name];
    return [name, byId(Array.isArray(list) ? list.filter(isRecord) : [], (entry) => entry.itemId)] as const;
  }));
  const found: CorrectedField[] = [];
  const seen = new Set<string>();
  for (const correction of corrections) {
    if (seen.size >= MAX_CORRECTIONS) break;
    if (!isRecord(correction) || typeof correction.itemId !== 'string' || typeof correction.field !== 'string'
      || !Object.hasOwn(CORRECTED, correction.field)) continue;
    const item = items.get(correction.itemId);
    if (!item || seen.has(`${correction.itemId}|${correction.field}`)) continue;
    seen.add(`${correction.itemId}|${correction.field}`);
    const { list, saved: name, as } = CORRECTED[correction.field] as (typeof CORRECTED)[string];
    const entry = lists.get(list)?.get(correction.itemId);
    const fields = item.fields;
    const read = correction.field === 'reading' ? text(item.raw.plain) || text(item.raw.asWritten)
      : correction.field === 'result' ? `${text(fields.value)} ${text(fields.unit)}`.trim()
        : text(fields[as]);
    const saved = text(entry?.[name]) || (correction.field === 'result' ? `${text(entry?.value)} ${text(entry?.unit)}`.trim() : '')
      || text(correction.newValue ?? correction.correctedValue);
    if (read === '' || saved === '' || read.length > MAX_VALUE || saved.length > MAX_VALUE) continue;
    if (isRespelling(as, read, saved)) found.push({ itemId: correction.itemId, field: correction.field });
  }
  return found;
}

/**
 * The observations of a review: each corrected field once per key, of the items the reviewer said were misread (reviews,
 * itemReviews above). Not sent: a field no correction of the item names; a field saved as it was read (sameReading); a
 * strength, frequency or unit of an item whose name or test was corrected too; a strength saved beside a dose (the reader
 * has one amount for the two, so nobody can say which it read) or that is so much per ml where the one read was not (the
 * form was misread, which nobody can correct); and a unit whose entry has none of its own (it stands inside the value).
 * A field where a suggestion was shown is sent like any other: the database alone knows the rule's own value, and takes
 * the correction for a showing where it is that one, so a rule never feeds itself (0173). Two items with one key saved to different values (or one to a value off the lists) are one conflict. A strength,
 * frequency or unit whose medicine or test was not read is not sent.
 */
export function observationsFor(pairs: readonly FieldPair[], reviews: ReadonlyMap<string, ItemReview>,
  facts: ReadonlyMap<string, ReadingFacts> = new Map()): Observation[] {
  const byKey = new Map<string, Observation>();
  const misnamed = misnamedItems(pairs, reviews);
  for (const pair of pairs) {
    const review = reviews.get(pair.itemId);
    if (pair.key === null || !review?.misread || !review.named.has(pair.field)) continue;
    if (CONTEXT_FIELD[pair.field] !== undefined && misnamed.has(pair.itemId)) continue;
    if (sameReading(pair.field, pair.read, pair.saved)) continue;
    if (pair.field === 'unit' && text(pair.saved) === '') continue;
    const suggestValue = listValue(pair.field, pair.saved);
    if (pair.field === 'strength' && ((typeof pair.dose === 'string' && pair.dose.trim() !== '')
      || perMl(readKey('strength', pair.read)) !== perMl(readKey('strength', pair.saved)))) continue;
    const itemFacts = facts.get(pair.itemId) ?? NO_FACTS;
    const previous = byKey.get(keyText(pair.key));
    if (previous) {
      if (previous.suggestValue !== suggestValue) previous.suggestValue = null;
      Object.assign(previous, mergeFacts(previous, itemFacts));
      continue;
    }
    byKey.set(keyText(pair.key), { ...pair.key, suggestValue, itemId: pair.itemId, ...itemFacts });
  }
  return [...byKey.values()].slice(0, 200);
}

/** One key of a reading to look a suggestion up for, with its item and the only value it may show (rightSpelling). */
export interface SuggestionKey extends ReadingKey { itemId: string; spelling: string }

/** The fields a suggestion may be shown for: never an amount, its unit or how often (the header says why). */
export const SHOWN_FIELDS: ReadonlySet<LearningField> = new Set<LearningField>(['name', 'test']);
/** The most items of one reading looked at for suggestions, and the most keys one look-up takes (0173). */
const MAX_ITEMS = 500;
const MAX_KEYS = 500;

/**
 * The keys of one item a suggestion may be shown for: a name or test one letter out from a listed one. One the lists know
 * is never questioned, and one they do not know, and have nothing for, is not looked up.
 */
function keysOfItem(item: ReadingItemLike): SuggestionKey[] {
  const keys: SuggestionKey[] = [];
  if (item.id === null || !Object.hasOwn(READ_FIELDS, item.kind)) return keys;
  for (const [field, name] of READ_FIELDS[item.kind] ?? []) {
    const read = item.fields[name];
    if (!SHOWN_FIELDS.has(field) || !wasRead(read) || isKnown(field, read)) continue;
    const spelling = rightSpelling(field, read);
    const key = spelling === null ? null : keyOf(field, name, item.fields);
    if (spelling !== null && key !== null) keys.push({ itemId: item.id, spelling, ...key });
  }
  return keys;
}

/** The suggestion keys of a reading's items (medicines and lab results). */
export function suggestionKeys(payload: unknown): SuggestionKey[] {
  const keys: SuggestionKey[] = [];
  for (const item of learningItems(payload).slice(0, MAX_ITEMS)) {
    keys.push(...keysOfItem(item));
    if (keys.length >= MAX_KEYS) break;
  }
  return keys.slice(0, MAX_KEYS);
}

/** An active rule for a key, as ocr.reading_suggestions (0173) answers it. */
export interface RuleSuggestion extends ReadingKey { ruleId: string; scope: 'facility' | 'platform'; value: string }

/** The suggestion an item shows: one field, the list value, the sentence. */
export interface ItemSuggestion { field: LearningField; value: string; text: string; ruleId: string;
  scope: 'facility' | 'platform' }

/** The one suggestion each item shows, by item id: a medicine has one key it may be shown for, its name, a result its test. */
export function itemSuggestions(keys: readonly SuggestionKey[], rules: readonly RuleSuggestion[]):
  Map<string, ItemSuggestion> {
  const byKey = new Map(rules.map((rule) => [keyText(rule), rule]));
  const shown = new Map<string, ItemSuggestion>();
  for (const key of keys) {
    const rule = byKey.get(keyText(key));
    // Only the list's own spelling of the word that was read is ever suggested, whatever a rule holds: no other name, no
    // other text, no amount and no sensitive value.
    if (rule && SHOWN_FIELDS.has(rule.field) && rule.value === key.spelling
      && listValue(rule.field, rule.value) === rule.value && !valueIsSensitive(rule.value)) {
      shown.set(key.itemId, { field: rule.field, value: rule.value, ruleId: rule.ruleId, scope: rule.scope,
        text: `Possibly ${rule.value}? Check the paper` });
    }
  }
  return shown;
}

/** A suggestion the website displayed beside one item's field (the validation request's shownSuggestions). */
export interface ShownSuggestion { itemId: string; ruleId: string; field: LearningField; value: string }

/** A displayed suggestion bound to the reading's own item key (field and digests), which the database checks. */
export interface BoundSuggestion extends ShownSuggestion { readDigest: string; contextDigest: string | null }

/**
 * The displayed suggestions by item id (the first per item, as the website shows one per item), each bound to the
 * key of that item and field in the reviewed reading: a claim for an item or field the reading has no key for is
 * dropped, and the database accepts a showing only for a rule with exactly that key, so a client cannot record
 * showings of, or retire, a rule its reading never had. So is any claim for a field, name or test nothing is shown for
 * (keysOfItem, as for the look-up). The value the client says it showed decides nothing.
 */
export function displayedSuggestions(list: readonly ShownSuggestion[], payload: unknown): Map<string, BoundSuggestion> {
  const claims = list.slice(0, 200);
  const claimed = new Set(claims.map((suggestion) => suggestion.itemId));
  const keys = new Map((claims.length === 0 ? [] : learningItems(payload))
    .filter((item) => item.id !== null && claimed.has(item.id)).slice(0, MAX_ITEMS).flatMap(keysOfItem)
    .map((key) => [`${key.itemId}|${key.field}`, key]));
  const byItem = new Map<string, BoundSuggestion>();
  for (const suggestion of claims) {
    const key = keys.get(`${suggestion.itemId}|${suggestion.field}`);
    if (key === undefined || byItem.has(suggestion.itemId)) continue;
    byItem.set(suggestion.itemId, { ...suggestion, ruleId: suggestion.ruleId.toLowerCase(),
      readDigest: key.readDigest, contextDigest: key.contextDigest });
  }
  return byItem;
}

/**
 * What staff saved where each suggestion was shown on a linked item: the closed-list value, or null for anything else.
 * The database compares it with the rule's own value and decides whether the suggestion was taken: what the client says
 * it showed is never asked. One per rule (the database records one showing per rule and validation): two items saved to
 * different values are null, so not taken. countsIfTaken is false where the reviewer said the paper is out of date: taken
 * there, a suggestion is no word for the rule; one not taken always counts against it.
 */
export interface Showing extends ReadingKey { ruleId: string; savedValue: string | null; countsIfTaken: boolean }

export function showingsFor(pairs: readonly FieldPair[], reviews: ReadonlyMap<string, ItemReview>,
  shown: ReadonlyMap<string, Pick<BoundSuggestion, 'ruleId' | 'field' | 'readDigest' | 'contextDigest'>>):
  Showing[] {
  const showings = new Map<string, Showing>();
  if (shown.size === 0) return [];
  for (const pair of pairs) {
    const suggestion = shown.get(pair.itemId);
    if (!suggestion || suggestion.field !== pair.field) continue;
    const savedValue = listValue(pair.field, pair.saved);
    const countsIfTaken = !reviews.get(pair.itemId)?.clinicalUpdate;
    const previous = showings.get(suggestion.ruleId);
    if (previous) {
      if (previous.savedValue !== savedValue) previous.savedValue = null;
      previous.countsIfTaken ||= countsIfTaken;
      continue;
    }
    showings.set(suggestion.ruleId, { ruleId: suggestion.ruleId, savedValue, countsIfTaken,
      field: suggestion.field, readDigest: suggestion.readDigest, contextDigest: suggestion.contextDigest });
  }
  return [...showings.values()].slice(0, 200);
}

/**
 * The text of a reading's page lines (and page text), for the sensitive-word check, and each page's lines once more in
 * one run: a phrase may go on in the next line ("Attends family" / "planning unit"). 0174 looks at the same.
 */
export function pageTexts(payload: unknown): string[] {
  if (!isRecord(payload) || !Array.isArray(payload.pages)) return [];
  return payload.pages.filter(isRecord).flatMap((page) => {
    const lines = (Array.isArray(page.lines) ? page.lines.filter(isRecord) : []).map((line) => line.text)
      .filter((line): line is string => typeof line === 'string');
    return [...(typeof page.text === 'string' ? [page.text] : []), ...lines, lines.join(' ')];
  });
}

/** Whether a stored payload is a reading at all: when it could not be loaded, nobody can say what it holds. */
export function readingWasLoaded(payload: unknown): payload is Record<string, unknown> & { items: unknown[] } {
  return isRecord(payload) && Array.isArray(payload.items);
}

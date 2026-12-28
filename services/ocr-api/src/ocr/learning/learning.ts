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
 * with their itemId, and only where the reviewer said the reading was wrong (changeReason 'misread'): a value changed
 * because the paper is out of date, or for a reason nobody gave, says nothing about the reading. An item saved
 * unchanged is neither support nor conflict and is not sent. EHR notes (whole text) and unlinked entries teach nothing.
 * 'diagnosis' is reserved: no review links a diagnosis yet.
 */
import { createHash } from 'node:crypto';
import { listedDrug, listedLabTest } from './listed-names';
import { FREQUENCY_TABLE, normFrequency, normName, normStrength, normText } from '../quality/normalise';
import { valueIsSensitive } from './sensitive-classes';

export const LEARNING_DIGEST_PREFIX = 'hid.ocr.learning/v1';
export const LEARNING_FIELDS = ['name', 'strength', 'frequency', 'test', 'unit', 'diagnosis'] as const;
export type LearningField = (typeof LEARNING_FIELDS)[number];

/** 0172's constraint on a stored value. */
const STORED_VALUE = /^[A-Za-z0-9][A-Za-z0-9 .,+/%()'-]*$/;
const STRENGTH = /^\d+(?:\.\d+)?(?:mcg|mg|g|ml|iu|%)(?:\/\d*(?:\.\d+)?(?:mcg|mg|g|ml))?$/;
/** Lab units a value may be saved in (after normStrength's unit spellings; spaces removed). */
export const LAB_UNITS: ReadonlySet<string> = new Set(['g/dl', 'g/l', 'mg/dl', 'mg/l', 'mmol/l', 'umol/l', 'iu/l',
  'u/l', 'iu/ml', '%', 'fl', 'pg', 'x10^9/l', 'x10^12/l', 'cells/ul', '/ul', '/hpf', 'mm/hr', 'mm/h', 'meq/l',
  'ng/ml', 'pg/ml', 'miu/ml', 'uiu/ml', 'mg', 'g', 'ml', 'sec', 's', 'ratio']);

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
  return tight(value.replace(/[ \t\n\r\f\v\u00a0]+/g, ' ').trim().toLowerCase().replace(/[ .,;:]+$/, ''));
}

/** The value a reading gave, normalised for the field (what the digest is made of). */
export function readKey(field: LearningField, value: unknown): string {
  if (typeof value !== 'string') return '';
  switch (field) {
    case 'name': return normName(value);
    case 'strength': return tight(normStrength(value));
    case 'frequency': return normFrequency(value);
    case 'unit': return tight(normStrength(value));
    default: return normText(value);
  }
}

/** SHA-256 hex of the prefix, the field and the normalised value read (0172's read_digest). */
export function readDigest(field: LearningField, key: string): string {
  return createHash('sha256').update(`${LEARNING_DIGEST_PREFIX}|${field}|${key}`, 'utf8').digest('hex');
}

/**
 * The closed-list value a saved field stands for, or null when it is not one (then the observation is a conflict).
 * Exact list matches only: a value the reviewer typed is never respelled into another.
 */
export function listValue(field: LearningField, saved: unknown): string | null {
  if (typeof saved !== 'string' || !saved.trim()) return null;
  let value: string | null = null;
  switch (field) {
    case 'name': {
      const match = listedDrug(saved);
      value = match ? capitalise(match.brand ?? match.generic) : null;
      break;
    }
    case 'strength': {
      const strength = tight(normStrength(saved));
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
      const unit = tight(normStrength(saved));
      value = LAB_UNITS.has(unit) ? unit : null;
      break;
    }
    default: value = null;
  }
  return value !== null && value.length <= 120 && STORED_VALUE.test(value) ? value : null;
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
 * evidence about another's. A medicine's dosage form is part of it: a syrup's strength says nothing about a tablet's,
 * and one whose form was not read stands apart as well. contextDigest is null for a name, test or diagnosis, which
 * stand on their own.
 */
export interface ReadingKey { field: LearningField; readDigest: string; contextDigest: string | null }

/** The field a value was read beside, for the classes that mean nothing without it. */
const CONTEXT_FIELD: Partial<Record<LearningField, 'name' | 'test'>> = { strength: 'name', frequency: 'name',
  unit: 'test' };

/** The dosage forms by the way they are written (a route given by needle is an injection). */
const FORMS: Readonly<Record<string, readonly string[]>> = {
  tablet: ['tab', 'tabs', 'tablet', 'tablets', 'caplet', 'caplets'],
  capsule: ['cap', 'caps', 'capsule', 'capsules'],
  injection: ['inj', 'inject', 'injection', 'injections', 'iv', 'im', 'sc', 'amp', 'ampoule', 'vial'],
  liquid: ['syr', 'syrup', 'susp', 'suspension', 'mist', 'mixture', 'elixir', 'linctus', 'solution'],
  inhaler: ['inh', 'inhaler', 'neb', 'nebule', 'nebules'],
  cream: ['cream', 'oint', 'ointment', 'gel', 'lotion'],
  suppository: ['supp', 'suppository', 'suppositories', 'pessary', 'pessaries'],
  drops: ['drop', 'drops', 'gtt'],
};
const FORM_OF_WORD = new Map(Object.entries(FORMS).flatMap(([form, words]) => words.map((word) => [word, form] as const)));

/**
 * The dosage form a medicine was read with: the item's own form field, or a form word before its name ("Syr
 * Paracetamol", which normName drops). Both where they differ, and '' where neither says.
 */
export function readForm(itemFields: Record<string, unknown>): string {
  const words = (value: unknown) => normText(value).split(/[^a-z]+/).filter(Boolean);
  const field = words(itemFields.form);
  const named = field.map((word) => FORM_OF_WORD.get(word)).find((form) => form !== undefined) ?? field.join(' ');
  const leading = FORM_OF_WORD.get(words(itemFields.name)[0] ?? '') ?? '';
  return [...new Set([named, leading].filter(Boolean))].join('+');
}

/** The key of one field of an item, or null when its value, or the name or test it belongs to, was not read. */
function keyOf(field: LearningField, name: string, itemFields: Rec): ReadingKey | null {
  const read = readKey(field, itemFields[name]);
  if (!read) return null;
  const contextField = CONTEXT_FIELD[field];
  if (contextField === undefined) return { field, readDigest: readDigest(field, read), contextDigest: null };
  const context = readKey(contextField, itemFields[contextField]);
  if (!context) return null;
  return { field, readDigest: readDigest(field, read), contextDigest: readDigest(contextField,
    contextField === 'name' ? `${context}|form:${readForm(itemFields)}` : context) };
}

const keyText = (key: ReadingKey) => `${key.field}|${key.readDigest}|${key.contextDigest ?? ''}`;

/** One field of a linked item: its key, what the reading gave and what the reviewer saved. */
export interface FieldPair { itemId: string; field: LearningField; key: ReadingKey | null; read: unknown;
  saved: unknown }

/** The linked field pairs of a review (Pharmacy medicines and Lab results with their itemId). */
export function linkedFieldPairs(targetDomain: string, acceptedFields: unknown, payload: unknown): FieldPair[] {
  const fields = isRecord(acceptedFields) ? acceptedFields : {};
  const items = new Map(learningItems(payload).filter((item) => item.id !== null)
    .map((item) => [item.id as string, item]));
  const pairs: FieldPair[] = [];
  const entries = (list: unknown) => (Array.isArray(list) ? list.filter(isRecord) : []);
  const add = (entry: Rec, kind: string, saved: Partial<Record<LearningField, string>>) => {
    const item = typeof entry.itemId === 'string' ? items.get(entry.itemId) : undefined;
    if (!item || item.kind !== kind) return;
    for (const [field, name] of READ_FIELDS[kind] ?? []) {
      pairs.push({ itemId: item.id as string, field, key: keyOf(field, name, item.fields), read: item.fields[name],
        saved: entry[saved[field] as string] });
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
}

/**
 * What a review's corrections say about each item. The website sends the reason (optional) on the item's first
 * correction, and it stands for the whole item; two different reasons, or one nobody knows, are no reason to learn.
 */
export function itemReviews(corrections: unknown): Map<string, ItemReview> {
  const reviews = new Map<string, ItemReview>();
  const unclear = new Set<string>();
  for (const correction of Array.isArray(corrections) ? corrections : []) {
    if (!isRecord(correction) || typeof correction.itemId !== 'string') continue;
    const review = reviews.get(correction.itemId) ?? { misread: false, clinicalUpdate: false, nameCorrected: false };
    const reason = correction.changeReason;
    if (reason === 'misread') review.misread = true;
    else if (reason !== undefined && reason !== null) unclear.add(correction.itemId);
    if (reason === 'clinical_update') review.clinicalUpdate = true;
    if (correction.field === 'medicationText' || correction.field === 'test'
      || (Array.isArray(correction.fields) && correction.fields.includes('name'))) review.nameCorrected = true;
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
 * The observations of a review: each corrected field once per key, of the items the reviewer said were misread (reviews,
 * itemReviews above). Not sent: a field saved unchanged (also when the saved value is another spelling of the same list
 * entry, a synonym); a strength, frequency or unit of an item whose name or test was corrected too; and a field where a
 * suggestion was shown (an accepted suggestion is a showing, not new evidence, so a rule never feeds itself). Two items with one key saved to
 * different values (or one to a value off the lists) are one conflict. A strength, frequency or unit whose medicine or
 * test was not read is not sent.
 */
export function observationsFor(pairs: readonly FieldPair[], reviews: ReadonlyMap<string, ItemReview>,
  shown: ReadonlyMap<string, Pick<ShownSuggestion, 'field'>> = new Map(),
  facts: ReadonlyMap<string, ReadingFacts> = new Map()): Observation[] {
  const byKey = new Map<string, Observation>();
  const misnamed = misnamedItems(pairs, reviews);
  for (const pair of pairs) {
    if (!reviews.get(pair.itemId)?.misread || shown.get(pair.itemId)?.field === pair.field) continue;
    if (CONTEXT_FIELD[pair.field] !== undefined && misnamed.has(pair.itemId)) continue;
    if (pair.key === null || readKey(pair.field, pair.saved) === readKey(pair.field, pair.read)
      || plainValue(pair.saved) === plainValue(pair.read)) continue;
    const readList = listValue(pair.field, pair.read);
    const suggestValue = listValue(pair.field, pair.saved);
    if (readList !== null && readList === suggestValue) continue;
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

/** One key of a reading to look a suggestion up for, with the item and field it belongs to. */
export interface SuggestionKey extends ReadingKey { itemId: string }

/** The suggestion keys of a reading's items (medicines and lab results). */
export function suggestionKeys(payload: unknown): SuggestionKey[] {
  const keys: SuggestionKey[] = [];
  for (const item of learningItems(payload)) {
    if (item.id === null) continue;
    for (const [field, name] of READ_FIELDS[item.kind] ?? []) {
      const key = keyOf(field, name, item.fields);
      if (key) keys.push({ itemId: item.id, ...key });
    }
  }
  return keys.slice(0, 500);
}

/** An active rule for a key, as ocr.reading_suggestions (0173) answers it. */
export interface RuleSuggestion extends ReadingKey { ruleId: string; scope: 'facility' | 'platform'; value: string }

/** The suggestion an item shows: one field, the list value, the sentence. */
export interface ItemSuggestion { field: LearningField; value: string; text: string; ruleId: string;
  scope: 'facility' | 'platform' }

const SHOW_ORDER: readonly LearningField[] = ['name', 'test', 'strength', 'frequency', 'unit', 'diagnosis'];

/** The one suggestion each item shows (name first, then test, strength, frequency, unit), by item id. */
export function itemSuggestions(keys: readonly SuggestionKey[], rules: readonly RuleSuggestion[]):
  Map<string, ItemSuggestion> {
  const byKey = new Map(rules.map((rule) => [keyText(rule), rule]));
  const shown = new Map<string, ItemSuggestion>();
  const ordered = [...keys].sort((a, b) => SHOW_ORDER.indexOf(a.field) - SHOW_ORDER.indexOf(b.field));
  for (const key of ordered) {
    if (shown.has(key.itemId)) continue;
    const rule = byKey.get(keyText(key));
    // A sensitive value is never suggested, whatever a rule holds.
    if (rule && !valueIsSensitive(rule.value)) {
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
 * showings of, or retire, a rule its reading never had. A sensitive value is dropped, as it is never shown.
 */
export function displayedSuggestions(list: readonly ShownSuggestion[], payload: unknown): Map<string, BoundSuggestion> {
  const keys = new Map(suggestionKeys(payload).map((key) => [`${key.itemId}|${key.field}`, key]));
  const byItem = new Map<string, BoundSuggestion>();
  for (const suggestion of list.slice(0, 200)) {
    const key = keys.get(`${suggestion.itemId}|${suggestion.field}`);
    if (key === undefined || byItem.has(suggestion.itemId) || valueIsSensitive(suggestion.value)) continue;
    byItem.set(suggestion.itemId, { ...suggestion, ruleId: suggestion.ruleId.toLowerCase(),
      readDigest: key.readDigest, contextDigest: key.contextDigest });
  }
  return byItem;
}

/**
 * Whether staff took each suggestion that was shown on a linked item: taken when the saved value is the suggested
 * list value. One outcome per rule (not taken wins: the database records one showing per rule and validation). A
 * suggestion taken where the reviewer said the paper is out of date, or taken for a strength, frequency or unit read
 * beside a wrong name, is no word for the rule and is left out; one not taken always counts against it.
 */
export interface Showing extends ReadingKey { ruleId: string; outcome: 'accepted' | 'rejected' }

export function showingsFor(pairs: readonly FieldPair[], reviews: ReadonlyMap<string, ItemReview>,
  shown: ReadonlyMap<string, Pick<BoundSuggestion, 'ruleId' | 'field' | 'value' | 'readDigest' | 'contextDigest'>>):
  Showing[] {
  const outcomes = new Map<string, Showing>();
  const misnamed = misnamedItems(pairs, reviews);
  for (const pair of pairs) {
    const suggestion = shown.get(pair.itemId);
    if (!suggestion || suggestion.field !== pair.field) continue;
    const taken = listValue(pair.field, pair.saved) === suggestion.value;
    if (taken && (reviews.get(pair.itemId)?.clinicalUpdate
      || (CONTEXT_FIELD[pair.field] !== undefined && misnamed.has(pair.itemId)))) continue;
    if (outcomes.get(suggestion.ruleId)?.outcome !== 'rejected') {
      outcomes.set(suggestion.ruleId, { ruleId: suggestion.ruleId, outcome: taken ? 'accepted' : 'rejected',
        field: suggestion.field, readDigest: suggestion.readDigest, contextDigest: suggestion.contextDigest });
    }
  }
  return [...outcomes.values()].slice(0, 200);
}

/** The text of a reading's page lines (and page text), for the sensitive-word check. */
export function pageTexts(payload: unknown): string[] {
  if (!isRecord(payload) || !Array.isArray(payload.pages)) return [];
  return payload.pages.filter(isRecord).flatMap((page) => [
    ...(typeof page.text === 'string' ? [page.text] : []),
    ...(Array.isArray(page.lines) ? page.lines.filter(isRecord).map((line) => line.text)
      .filter((text): text is string => typeof text === 'string') : []),
  ]);
}

/** Whether a stored payload is a reading at all: when it could not be loaded, nobody can say what it holds. */
export function readingWasLoaded(payload: unknown): payload is Record<string, unknown> & { items: unknown[] } {
  return isRecord(payload) && Array.isArray(payload.items);
}

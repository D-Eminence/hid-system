/**
 * Look-ups on the reading lists by a map instead of a walk through every entry: matchDrugName and matchLabTestName
 * (lists/) take milliseconds for a name on no list. listedDrug and listedLabTest answer as they do where they say
 * `exact`, for what learning takes (only ever a name as it was written); respelledDrug and respelledLabTest as they do
 * where they respell a name one letter out, for what may be suggested beside it (listed-names.spec.ts checks every entry
 * against them), but for the slips of MORE_LOOKALIKES, which are answered with nothing.
 */
import { DRUG_ENTRIES, normaliseDrugName, UNLISTED_LOOKALIKES } from './lists/drug-list';
import { LAB_ENTRIES, UNLISTED_LAB_LOOKALIKES } from './lists/lab-list';
import { listKey } from './lists/diagnosis-list';
import { editDistance, fuzzyListMatch, letterCount, LOOKALIKE_DISTANCE, NOT_FOR_LISTS, type ListEntry } from './lists/list-match';

/** drug-list.ts's salt and dosage-form words (its SALT_WORDS, which it does not export). */
export const SALT_WORDS: ReadonlySet<string> = new Set(['hydrochloride', 'hcl', 'sodium', 'potassium', 'sulfate',
  'sulphate', 'maleate', 'phosphate', 'acetate', 'citrate', 'tab', 'tabs', 'tablet', 'tablets', 'cap', 'caps',
  'capsule', 'capsules', 'inj', 'injection', 'syrup', 'syr', 'susp', 'suspension', 'cream', 'oint', 'ointment',
  'drops', 'iv', 'im', 'po']);

export const withoutSalts = (name: string): string =>
  name.split(' ').filter((word) => !SALT_WORDS.has(word)).join(' ').trim();

/** The first entry of each key, as the lists' own look-up finds it. */
function firstByKey<T>(entries: readonly { key: string; value: T }[], key: (text: string) => string = (text) => text) {
  const found = new Map<string, T>();
  for (const entry of entries) if (!found.has(key(entry.key))) found.set(key(entry.key), entry.value);
  return found;
}
const squeezed = (text: string) => text.replace(/ /g, '');
const DRUGS = firstByKey(DRUG_ENTRIES);
const LABS = firstByKey(LAB_ENTRIES.map(({ key, target }) => ({ key, value: target })));
const LABS_SQUEEZED = firstByKey(LAB_ENTRIES.map(({ key, target }) => ({ key, value: target })), squeezed);

/** The reader's display form: "Flagyl? (metronidazole)" where it guessed, "Flagyl (metronidazole)" where it is sure. */
const DISPLAYED = /^(.*?)(\??) \((.+)\)$/;

/** The listed medicine a name is, as written (salt and form words aside) or as the reader displays it, or null. */
export function listedDrug(name: string): { generic: string; brand: string | null } | null {
  if (NOT_FOR_LISTS.test(name)) return null;
  const displayed = DISPLAYED.exec(name.trim());
  if (displayed) {
    const match = listedDrug(displayed[1] as string);
    if (match !== null && match.brand !== null && match.generic === displayed[3]) return match;
    if (displayed[2]) return null;
  }
  const whole = normaliseDrugName(name);
  return letterCount(whole) === 0 ? null : DRUGS.get(whole) ?? DRUGS.get(withoutSalts(whole)) ?? null;
}

/** The listed laboratory test a name is, as written or as the reader displays it ("As read? (listed test)"), or null. */
export function listedLabTest(name: string): string | null {
  const shown = name.trim();
  if (!shown || NOT_FOR_LISTS.test(shown)) return null;
  const displayed = DISPLAYED.exec(shown);
  if (displayed) {
    const named = listedLabTest(displayed[3] as string);
    if (displayed[2] || (named !== null && named === listedLabTest(displayed[1] as string))) return named;
  }
  const key = listKey(shown);
  return /[a-z]/.test(key) ? LABS.get(key) ?? LABS_SQUEEZED.get(squeezed(key)) ?? null : null;
}

/** A name, and what is left of it when one letter is dropped. */
const shortened = (name: string): string[] =>
  [name, ...Array.from({ length: name.length }, (_, at) => name.slice(0, at) + name.slice(at + 1))];

/**
 * The entries of a list that may be one letter from any of the names, in the list's own order (MAX_EDIT_DISTANCE is one:
 * two such names are the same when one of them, or each, drops a letter). The lists' strict matching decides among them.
 */
function entriesNear<T>(entries: readonly ListEntry<T>[]): (names: readonly string[]) => ListEntry<T>[] {
  const places = new Map<string, number[]>();
  entries.forEach(({ key }, place) => {
    for (const rest of new Set(shortened(key))) places.set(rest, [...places.get(rest) ?? [], place]);
  });
  return (names) => [...new Set(names.flatMap(shortened).flatMap((rest) => places.get(rest) ?? []))].sort((a, b) => a - b)
    .map((place) => entries[place] as ListEntry<T>);
}
const drugsNear = entriesNear(DRUG_ENTRIES);
const labsNear = entriesNear(LAB_ENTRIES);
/** Real medicines the lists do not have, two letters from a listed one, beside the lists' own UNLISTED_LOOKALIKES. */
export const MORE_LOOKALIKES: readonly string[] = ['cefepime'];
const DRUG_LOOKALIKES = [...UNLISTED_LOOKALIKES, ...MORE_LOOKALIKES].map(normaliseDrugName);
const LAB_LOOKALIKES = UNLISTED_LAB_LOOKALIKES.map(listKey);
const nearOneOf = (name: string, others: readonly string[]) =>
  others.some((other) => editDistance(name, other) <= LOOKALIKE_DISTANCE);
/** The longest name looked at; every listed name is shorter. */
const LONGEST_NAME = 120;

/** The one listed medicine a name on no list is one letter out from, and near no real medicine the lists do not have; or null. */
export function respelledDrug(name: string): { generic: string; brand: string | null } | null {
  const whole = normaliseDrugName(name);
  if (NOT_FOR_LISTS.test(name) || whole.length > LONGEST_NAME) return null;
  const names = [...new Set([whole, withoutSalts(whole)])].filter((one) => one.length > 0);
  if (names.some((one) => DRUGS.has(one))) return null;
  const best = fuzzyListMatch(names, drugsNear(names));
  return best === null || names.some((one) => nearOneOf(one, DRUG_LOOKALIKES)) ? null : best.entry.value;
}

/** The one listed laboratory test a name on no list is one letter out from, or null (as respelledDrug). */
export function respelledLabTest(name: string): string | null {
  const key = listKey(name);
  if (NOT_FOR_LISTS.test(name) || key.length > LONGEST_NAME || LABS.has(key) || LABS_SQUEEZED.has(squeezed(key))) return null;
  const best = fuzzyListMatch([key], labsNear([key]));
  return best === null || nearOneOf(key, LAB_LOOKALIKES) ? null : best.entry.target;
}

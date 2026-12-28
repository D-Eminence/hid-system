/**
 * Exact look-ups on the reading lists, by a map instead of a walk through every entry: matchDrugName and
 * matchLabTestName (lists/) also respell a name one letter out, which takes milliseconds for a name on no list, and
 * learning only ever takes a name as it was written. Same answers as theirs where they say `exact`
 * (listed-names.spec.ts checks every entry against them).
 */
import { DRUG_ENTRIES, normaliseDrugName } from './lists/drug-list';
import { LAB_ENTRIES } from './lists/lab-list';
import { listKey } from './lists/diagnosis-list';
import { letterCount, NOT_FOR_LISTS } from './lists/list-match';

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

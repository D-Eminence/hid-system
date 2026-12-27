import { DOSE_CHECK_REASONS, type DoseCheckReason, type PaperItem } from './contract';
import { type DoseChecks, type DoseLimitEntry, type DoseLimitsTable, formOf, quantityOf, type Quantity } from './dose-limits';
import { drugNameWithoutSalts, matchDrugName, normaliseDrugName } from './drug-list';
import { withoutCrossedOut } from './grounding';
import { checkReasonSentence } from './items';
import { NOT_FOR_LISTS } from './list-match';

/**
 * Dose checks (OCR_DOSE_CHECKS, off by default): each medicine item of a finished reading is compared with a dose
 * limits table (dose-limits.ts) and given a check reason where the comparison says a person should look again. Pure
 * functions; nothing is logged.
 *
 * They only ever ADD a reason (DOSE_CHECK_REASONS) and so mark the item check_carefully with the sentence of its
 * first reason (items.ts REASON_SENTENCES): no value, field or other reason is changed, removed or cleared, and a dose
 * is never corrected. A comparison that cannot be made (the medicine not in the table, a strength or frequency that
 * is not a plain number and unit or a known code, units of different kinds) adds nothing; it never counts as
 * evidence that a dose is fine. A value filled from context, and a medicine read as stopped or past, are checked
 * like any other (a doubtful dose still goes to a person).
 *
 * Every reading a field shows is checked: where the two readings of a hard page differ ("500mg? (or 50mg?)"), or a
 * name is shown with its generic ("Brand? (generic)"), each option is compared, and a reason is added when any of
 * them gives it. Writing crossed out on the paper ("(crossed out: X)") is not compared. A name with a word cut short
 * ("Am…") or a reading mark ("[?]", "[sign?]", "[drug?]") is never matched to the table.
 *
 * The table holds adult entries only (DOSE_POPULATIONS); the reader does not know the patient's age, and the checks
 * never guess it.
 */
export { DOSE_CHECK_REASONS };

/** A field's options: its own reading and each "(or ...)" option, with crossed-out writing taken out. */
export function optionsOf(text: string | null | undefined, keepBrackets = false): string[] {
  if (!text) return [];
  const live = withoutCrossedOut(text);
  const options: string[] = [];
  let depth = 0;
  let start = 0;
  let current = '';
  for (let index = 0; index < live.length; index += 1) {
    const char = live[index]!;
    if (char === '(') {
      if (depth === 0) { current += live.slice(start, index); start = index + 1; }
      depth += 1;
    } else if (char === ')' && depth > 0) {
      depth -= 1;
      if (depth === 0) {
        const inside = live.slice(start, index).trim();
        if (/^or\s/i.test(inside)) options.push(inside.replace(/^or\s+/i, ''));
        else if (keepBrackets) options.push(inside);
        start = index + 1;
      }
    }
  }
  // Brackets that do not close: not a reading that can be split, so nothing is compared.
  if (depth !== 0) return [];
  current += live.slice(start);
  return [current, ...options].map((option) => option.replace(/\s+/g, ' ').trim()).filter((option) => option !== '');
}

/** Guess marks ("500mg?", "tds?") taken off: they say the reading is unsure, not what it is. */
const withoutGuessMarks = (text: string) => text.replace(/(?<=[^\s?[(])\?+/gu, '').trim();

const STRENGTH = /^(\d{1,3}(?:,\d{3})+|\d+(?:\.\d+)?|\d{1,3}(?:,\d{3})+\.\d+)\s*([a-zµμ.]+)$/iu;

/** Each strength a field shows as an exact quantity; options that are not a plain number and unit are left out. */
export function strengthsOf(strength: string | null | undefined): Quantity[] {
  const found: Quantity[] = [];
  for (const option of optionsOf(strength)) {
    const parts = STRENGTH.exec(withoutGuessMarks(option));
    if (parts === null) continue;
    const quantity = quantityOf(parts[1]!, parts[2]!);
    if (quantity !== null) found.push(quantity);
  }
  return found;
}

/** Codes with an exact number of times a day (spaces, dots and hyphens taken out, lower case). */
const TIMES_PER_DAY: Readonly<Record<string, number>> = {
  // Once: "od" is also the right eye on eye drops (signs.ts); either way a dose given at all is given at least once.
  od: 1, qd: 1, daily: 1, oncedaily: 1, onceaday: 1, nocte: 1, mane: 1, stat: 1,
  bd: 2, bid: 2, twicedaily: 2, twiceaday: 2,
  tds: 3, tid: 3, thricedaily: 3, threetimesaday: 3, threetimesdaily: 3,
  qds: 4, qid: 4, fourtimesaday: 4, fourtimesdaily: 4,
};
const HOURLY = /^(?:(\d{1,2})(?:hrly|hourly|hr|hrs)|q(\d{1,2})h)$/;

/**
 * Two numbers with only a separator between them ("1-2 hourly", "q2-4h", "2 - 4 hourly", "1.2 hrly", "4/6"): a range
 * or a number that is not whole, never one exact count, so no times a day is taken from it.
 */
const NUMBER_RANGE = /\d[\s.,:;/\\~\-\u2010-\u2015]+\d/u;

/** Times a day a written frequency gives exactly, or null ("prn", anything as needed, or not one of the codes). */
export function timesPerDayOf(code: string): number | null {
  const bare = withoutGuessMarks(code).toLowerCase();
  if (NUMBER_RANGE.test(bare)) return null;
  const compact = bare.replace(/[\s.\-]/g, '');
  if (compact === '' || compact.includes('prn')) return null;
  if (Object.hasOwn(TIMES_PER_DAY, compact)) return TIMES_PER_DAY[compact]!;
  const hourly = HOURLY.exec(compact);
  if (hourly === null) return null;
  const hours = Number(hourly[1] ?? hourly[2]);
  return hours >= 1 && hours <= 24 && 24 % hours === 0 ? 24 / hours : null;
}

/**
 * Each exact times-a-day a frequency field shows. A bracketed explanation ("tds (three times a day)") is not an
 * option; anything as needed ("prn", "tds prn") gives none.
 */
export function frequenciesOf(frequency: string | null | undefined): number[] {
  if (!frequency || /prn/i.test(frequency)) return [];
  return optionsOf(frequency).map(timesPerDayOf).filter((times): times is number => times !== null);
}

/**
 * The table entries an item's name stands for: each option of the name (and a bracketed generic after a brand) is
 * looked up by the drug list's generic, then as written without salt and form words. None where the name has a
 * word cut short or a reading mark.
 */
export function entriesFor(name: string | null | undefined, table: DoseLimitsTable): DoseLimitEntry[] {
  if (!name || name.includes('…') || NOT_FOR_LISTS.test(withoutCrossedOut(name))) return [];
  const found = new Map<string, DoseLimitEntry>();
  for (const option of optionsOf(name, true)) {
    const bare = withoutGuessMarks(option);
    if (bare === '' || NOT_FOR_LISTS.test(bare)) continue;
    const normalised = normaliseDrugName(bare);
    const keys = [matchDrugName(bare)?.generic, normalised, drugNameWithoutSalts(normalised)];
    for (const key of keys) {
      const entry = key ? table.entries.get(key) : undefined;
      if (entry) { found.set(entry.key, entry); break; }
    }
  }
  return [...found.values()];
}

/** The reasons one entry gives for these strengths, times a day and form (in DOSE_CHECK_REASONS order). */
export function reasonsFor(entry: DoseLimitEntry, strengths: readonly Quantity[], timesPerDay: readonly number[],
  form: string | null): Set<DoseCheckReason> {
  const reasons = new Set<DoseCheckReason>();
  for (const strength of strengths) {
    const max = entry.maxSingleDose;
    if (max !== null && max.kind === strength.kind && strength.amount > max.amount) reasons.add('dose_above_limit');
    const daily = entry.maxDailyDose;
    if (daily !== null && daily.kind === strength.kind
      && timesPerDay.some((times) => strength.amount * BigInt(times) > daily.amount)) {
      reasons.add('daily_dose_above_limit');
    }
    // Only strengths in the same kind of unit can be compared; with none, the strength cannot be checked.
    const sameKind = (entry.strengths ?? []).filter((listed) => listed.quantity.kind === strength.kind);
    const listed = sameKind.some((listed) => listed.quantity.amount === strength.amount
      && (listed.form === null || form === null || listed.form === form));
    if (sameKind.length > 0 && !listed) reasons.add('strength_not_listed');
  }
  const most = entry.maxTimesPerDay;
  if (most !== null && timesPerDay.some((times) => times > most)) reasons.add('frequency_above_limit');
  return reasons;
}

/** The dose check reasons for one item, in DOSE_CHECK_REASONS order; none for an item that is not a medicine. */
export function doseCheckReasons(item: PaperItem, table: DoseLimitsTable): DoseCheckReason[] {
  if (item.kind !== 'medicine') return [];
  const entries = entriesFor(item.fields.name, table);
  if (entries.length === 0) return [];
  const strengths = strengthsOf(item.fields.strength);
  const timesPerDay = frequenciesOf(item.fields.frequency);
  const form = formOf(item.fields.form);
  const found = new Set<DoseCheckReason>();
  for (const entry of entries) for (const reason of reasonsFor(entry, strengths, timesPerDay, form)) found.add(reason);
  return DOSE_CHECK_REASONS.filter((reason) => found.has(reason));
}

/** Items given each reason (counts only), for provenance and the completion log. */
export type DoseCheckCounts = Partial<Record<DoseCheckReason, number>>;

/**
 * The items with the dose check reasons added, as new objects (the items given are not changed), and how many items
 * got each reason. An item with a new reason is check_carefully with the sentence of its first reason; any other item
 * is returned as it was.
 */
export function applyDoseChecks(items: readonly PaperItem[], checks: DoseChecks):
  { items: PaperItem[]; counts: DoseCheckCounts } {
  const counts: DoseCheckCounts = {};
  const checked = items.map((item) => {
    const added = doseCheckReasons(item, checks.table).filter((reason) => !item.checkReasons.includes(reason));
    if (added.length === 0) return item;
    for (const reason of added) counts[reason] = (counts[reason] ?? 0) + 1;
    const checkReasons = [...item.checkReasons, ...added];
    return { ...item, confidence: 'check_carefully', checkReasons,
      checkReason: checkReasonSentence(checkReasons) } as PaperItem;
  });
  const ordered: DoseCheckCounts = {};
  for (const reason of DOSE_CHECK_REASONS) if (counts[reason] !== undefined) ordered[reason] = counts[reason];
  return { items: checked, counts: ordered };
}

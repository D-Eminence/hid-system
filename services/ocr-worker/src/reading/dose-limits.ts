import { readFileSync } from 'node:fs';
import { z } from 'zod';
import { DOSE_LIMITS_STATUSES, type DoseLimitsStatus } from './contract';
import { drugLookalike, drugNameWithoutSalts, matchDrugName, normaliseDrugName } from './drug-list';
import { letterCount } from './list-match';

/**
 * The dose limits table the dose checks (dose-checks.ts) read: a versioned JSON file, schema DOSE_LIMITS_SCHEMA,
 * validated here before the worker starts. The repository ships no table for real medicines: the table used with
 * OCR_DOSE_CHECKS=on is supplied separately, signed by a pharmacist (status pharmacist_signed with its approval
 * block). Tables with status fictional_test name only invented medicines and are for tests.
 * Nothing in a table is ever logged or stored with a reading: only its version and status (provenance.reading
 * .doseChecks).
 *
 * Units: mcg (also µg, ug), mg and g are mass, converted exactly between each other; ml is volume; IU and units are
 * one unit. Nothing is converted between those three: a reading and a limit in different kinds of unit cannot be
 * compared, and that is "cannot check", never a flag. Numbers are compared exactly (decimal values to 6 places),
 * never as floating point.
 */
export const DOSE_LIMITS_SCHEMA = 'hid.ocr.dose-limits/v1';
export { DOSE_LIMITS_STATUSES, type DoseLimitsStatus };
/** The populations a v1 table may hold entries for. The checks use 'adult' entries; the reader never guesses an age. */
export const DOSE_POPULATIONS = ['adult'] as const;

export type UnitKind = 'mass' | 'volume' | 'units';
interface UnitInfo { kind: UnitKind; unit: string; factor: bigint }
/** Mass in micrograms; volume in ml; IU and units as one. */
const UNIT_TABLE: ReadonlyArray<readonly [readonly string[], UnitInfo]> = [
  [['mcg', 'µg', 'μg', 'ug', 'microgram', 'micrograms'], { kind: 'mass', unit: 'mcg', factor: 1n }],
  [['mg', 'mgs', 'milligram', 'milligrams'], { kind: 'mass', unit: 'mg', factor: 1_000n }],
  [['g', 'gm', 'gms', 'gram', 'grams', 'gramme', 'grammes'], { kind: 'mass', unit: 'g', factor: 1_000_000n }],
  [['ml', 'mls', 'millilitre', 'millilitres', 'milliliter', 'milliliters'], { kind: 'volume', unit: 'ml', factor: 1n }],
  [['iu', 'i.u.', 'i.u', 'unit', 'units', 'u'], { kind: 'units', unit: 'units', factor: 1n }],
];
const UNITS = new Map(UNIT_TABLE.flatMap(([names, info]) => names.map((name) => [name, info] as const)));

/** The unit a written unit stands for (case and a trailing full stop ignored), or null where it is not one of these. */
export function unitOf(text: string): UnitInfo | null {
  const key = text.trim().toLowerCase();
  return UNITS.get(key) ?? UNITS.get(key.replace(/\.$/, '')) ?? null;
}

/** Decimal places kept exactly. */
const SCALE = 6;
const SCALE_FACTOR = 10n ** BigInt(SCALE);

/** An amount in one kind of unit, exactly: `amount` is the value in the kind's base unit times 10^6. */
export interface Quantity { kind: UnitKind; amount: bigint }

const DECIMAL = /^(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d+))?$/;

/** A written number ("500", "0.25", "1,000") and a unit as an exact quantity, or null where either is not one. */
export function quantityOf(value: string, unit: string): Quantity | null {
  const info = unitOf(unit);
  const parts = DECIMAL.exec(value.trim());
  if (info === null || parts === null) return null;
  const fraction = parts[2] ?? '';
  if (fraction.length > SCALE) return null;
  const whole = BigInt(parts[1]!.replace(/,/g, ''));
  const scaled = whole * SCALE_FACTOR + BigInt(fraction.padEnd(SCALE, '0') || '0');
  if (scaled === 0n) return null;
  return { kind: info.kind, amount: scaled * info.factor };
}

/** Whether two quantities can be compared (the same kind of unit). */
export const comparable = (a: Quantity, b: Quantity) => a.kind === b.kind;

/** The forms a table or a reading may name, by the words written for them. */
const FORM_TABLE: ReadonlyArray<readonly [string, readonly string[]]> = [
  ['tablet', ['tab', 'tabs', 'tablet', 'tablets']],
  ['capsule', ['cap', 'caps', 'capsule', 'capsules']],
  ['injection', ['inj', 'injection', 'injections']],
  ['syrup', ['syr', 'syrup', 'syrups']],
  ['suspension', ['susp', 'suspension', 'suspensions']],
  ['suppository', ['supp', 'supps', 'suppository', 'suppositories']],
  ['cream', ['cream', 'creams']],
  ['ointment', ['oint', 'ointment', 'ointments']],
  ['drops', ['drop', 'drops']],
  ['inhaler', ['inhaler', 'inhalers']],
  ['sachet', ['sachet', 'sachets']],
  ['solution', ['soln', 'solution', 'solutions']],
];
const FORMS = new Map(FORM_TABLE.flatMap(([form, words]) => words.map((word) => [word, form] as const)));

/** The form a written form stands for ("Tabs" is tablet), or null where it is not one of these. */
export function formOf(text: string | null | undefined): string | null {
  if (!text) return null;
  const key = text.toLowerCase().replace(/\?/g, '').replace(/\./g, '').trim();
  return FORMS.get(key) ?? null;
}

const decimalNumber = z.number().finite().positive().max(1_000_000_000).refine(
  (value) => quantityOf(String(value), 'mg') !== null, { message: 'must be a plain decimal number with at most 6 places' });
const unitText = z.string().min(1).max(20).refine((unit) => unitOf(unit) !== null,
  { message: 'unit must be mcg, mg, g, ml, IU or units' });
const formText = z.string().min(1).max(40).refine((form) => formOf(form) !== null, { message: 'form not recognised' });
const amountSchema = z.strictObject({ value: decimalNumber, unit: unitText });
const strengthSchema = z.strictObject({ value: decimalNumber, unit: unitText, form: formText.optional() });
const text = (max: number) => z.string().trim().min(1).max(max);
const isoDate = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, { message: 'must be a date YYYY-MM-DD' }).refine((value) => {
  const date = new Date(`${value}T00:00:00Z`);
  return !Number.isNaN(date.getTime()) && date.toISOString().slice(0, 10) === value;
}, { message: 'must be a real calendar date' });

const entrySchema = z.strictObject({
  medicine: text(200),
  population: z.enum(DOSE_POPULATIONS),
  forms: z.array(formText).min(1).optional(),
  strengths: z.array(strengthSchema).min(1).optional(),
  maxSingleDose: amountSchema.optional(),
  maxDailyDose: amountSchema.optional(),
  maxTimesPerDay: z.number().int().min(1).max(24).optional(),
}).refine((entry) => entry.strengths !== undefined || entry.maxSingleDose !== undefined
  || entry.maxDailyDose !== undefined || entry.maxTimesPerDay !== undefined,
{ message: 'an entry needs strengths or a limit' });

export const doseLimitsFileSchema = z.strictObject({
  schema: z.literal(DOSE_LIMITS_SCHEMA),
  version: z.string().regex(/^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/,
    { message: 'version: letters, digits, ".", "_" and "-" only, at most 64' }),
  status: z.enum(DOSE_LIMITS_STATUSES),
  source: z.strictObject({ title: text(300), edition: text(100), pages: text(100) }),
  approval: z.strictObject({ pharmacistName: text(200), pcnRegistration: text(60), signedOn: isoDate }).optional(),
  notes: z.string().max(2_000).optional(),
  entries: z.array(entrySchema).min(1).max(5_000),
}).superRefine((table, context) => {
  if (table.status === 'pharmacist_signed' && table.approval === undefined) {
    context.addIssue({ code: 'custom', path: ['approval'], message: 'a pharmacist_signed table needs its approval block' });
  }
  // A signature dated after today (UTC, when the table is read at start-up) is not a signature yet.
  if (table.approval !== undefined && table.approval.signedOn > new Date().toISOString().slice(0, 10)) {
    context.addIssue({ code: 'custom', path: ['approval', 'signedOn'], message: 'must not be later than today (UTC)' });
  }
  if (table.status === 'fictional_test' && table.approval !== undefined) {
    context.addIssue({ code: 'custom', path: ['approval'], message: 'a fictional_test table carries no approval block' });
  }
});
export type DoseLimitsFile = z.infer<typeof doseLimitsFileSchema>;

/** One medicine's limits, ready to compare. */
export interface DoseLimitEntry {
  /** The key items are matched on: the drug list's generic name, or for an invented medicine its normalised name. */
  key: string;
  forms: readonly string[] | null;
  strengths: ReadonlyArray<{ quantity: Quantity; form: string | null }> | null;
  maxSingleDose: Quantity | null;
  maxDailyDose: Quantity | null;
  maxTimesPerDay: number | null;
}

/** A validated table: its version and status (the only parts ever recorded) and its entries by key. */
export interface DoseLimitsTable {
  version: string;
  status: DoseLimitsStatus;
  entries: ReadonlyMap<string, DoseLimitEntry>;
}

export class DoseLimitsError extends Error {
  constructor(message: string) {
    super(`Invalid OCR worker configuration: OCR_DOSE_LIMITS_PATH: ${message}`);
    this.name = 'DoseLimitsError';
  }
}

const quantity = (amount: { value: number; unit: string }) => quantityOf(String(amount.value), amount.unit)!;

/**
 * The key a table entry is matched on. A pharmacist_signed entry must name a medicine on the reader's drug list
 * exactly (generic, synonym or brand; no respelling), so a misspelt name is refused at start-up instead of never
 * matching; its key is the list's generic. A fictional_test entry cannot name a medicine on the reader's drug list or
 * near one (only the reader's list is checked); its key is its normalised name.
 */
export function entryKey(medicine: string, status: DoseLimitsStatus, drugList: DrugListLookup = matchDrugName):
  { key: string } | { error: string } {
  if (status === 'pharmacist_signed') {
    const match = drugList(medicine);
    return match !== null && match.exact ? { key: match.generic }
      : { error: 'names a medicine that is not on the reader\'s drug list as written' };
  }
  const key = drugNameWithoutSalts(normaliseDrugName(medicine));
  if (letterCount(key) === 0) return { error: 'has no letters' };
  if (matchDrugName(medicine) !== null || drugLookalike(medicine) !== null) {
    return { error: 'a fictional_test table may only name invented medicines' };
  }
  return { key };
}

/**
 * How a pharmacist_signed entry's name is found on the drug list: the reader's list (matchDrugName). Tests give a
 * list of invented names instead, so no test ever needs a real medicine's limits.
 */
export type DrugListLookup = (name: string) => { generic: string; exact: boolean } | null;

/** Validates a parsed table and builds its entries; throws DoseLimitsError with the first problems (paths only). */
export function compileDoseLimits(raw: unknown, drugList: DrugListLookup = matchDrugName): DoseLimitsTable {
  const parsed = doseLimitsFileSchema.safeParse(raw);
  if (!parsed.success) {
    const details = parsed.error.issues.slice(0, 5).map((issue) => `${issue.path.join('.') || '(table)'}: ${issue.message}`);
    throw new DoseLimitsError(`table is not valid (${details.join('; ')})`);
  }
  const table = parsed.data;
  const entries = new Map<string, DoseLimitEntry>();
  table.entries.forEach((entry, index) => {
    const resolved = entryKey(entry.medicine, table.status, drugList);
    if ('error' in resolved) throw new DoseLimitsError(`entries.${index}.medicine ${resolved.error}`);
    // One entry per medicine and population (only 'adult' in v1): two names for one medicine are refused too.
    const key = `${entry.population}:${resolved.key}`;
    if (entries.has(key)) throw new DoseLimitsError(`entries.${index}.medicine repeats an earlier entry`);
    entries.set(key, {
      key: resolved.key,
      forms: entry.forms ? entry.forms.map((form) => formOf(form)!) : null,
      strengths: entry.strengths ? entry.strengths.map((strength) => ({ quantity: quantity(strength),
        form: strength.form ? formOf(strength.form) : null })) : null,
      maxSingleDose: entry.maxSingleDose ? quantity(entry.maxSingleDose) : null,
      maxDailyDose: entry.maxDailyDose ? quantity(entry.maxDailyDose) : null,
      maxTimesPerDay: entry.maxTimesPerDay ?? null,
    });
  });
  const adult = new Map<string, DoseLimitEntry>();
  for (const [key, entry] of entries) if (key.startsWith('adult:')) adult.set(entry.key, entry);
  return { version: table.version, status: table.status, entries: adult };
}

/** The settings the dose checks run under (config.ts). */
export interface DoseChecksSettings {
  OCR_DOSE_CHECKS: 'off' | 'fictional_test' | 'on';
  OCR_DOSE_LIMITS_PATH?: string | undefined;
}

/** What the reader is given: the mode and the validated table. Null when the checks are off. */
export interface DoseChecks { mode: 'fictional_test' | 'on'; table: DoseLimitsTable }

/**
 * The dose checks for these settings, read once at start-up: null when off (no file is read); otherwise the table at
 * OCR_DOSE_LIMITS_PATH, which must exist, be valid, and have the status the mode needs ('on': pharmacist_signed with
 * a complete approval block; 'fictional_test': fictional_test). Any problem throws DoseLimitsError, so the worker
 * does not start. The deployment-profile rule for fictional_test is in config.ts.
 */
export function loadDoseChecks(settings: DoseChecksSettings, read: (path: string) => string =
(path) => readFileSync(path, 'utf8'), drugList: DrugListLookup = matchDrugName): DoseChecks | null {
  if (settings.OCR_DOSE_CHECKS === 'off') return null;
  const path = settings.OCR_DOSE_LIMITS_PATH;
  if (!path) throw new DoseLimitsError('required when OCR_DOSE_CHECKS is not off');
  let content: string;
  try {
    content = read(path);
  } catch {
    throw new DoseLimitsError('the file could not be read');
  }
  let raw: unknown;
  try {
    raw = JSON.parse(content);
  } catch {
    throw new DoseLimitsError('the file is not JSON');
  }
  const table = compileDoseLimits(raw, drugList);
  const needed: DoseLimitsStatus = settings.OCR_DOSE_CHECKS === 'on' ? 'pharmacist_signed' : 'fictional_test';
  if (table.status !== needed) {
    throw new DoseLimitsError(`OCR_DOSE_CHECKS=${settings.OCR_DOSE_CHECKS} needs a table with status ${needed}`);
  }
  return { mode: settings.OCR_DOSE_CHECKS, table };
}

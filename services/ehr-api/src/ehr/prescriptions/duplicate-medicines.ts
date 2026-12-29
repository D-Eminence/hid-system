import { Body, Controller, Header, HttpCode, Injectable, Param, ParseUUIDPipe, Post, Req } from '@nestjs/common';
import { Transform, type TransformFnParams } from 'class-transformer';
import { IsString, IsUUID, Length, MaxLength } from 'class-validator';
import type { PoolClient, QueryResultRow } from 'pg';
import { RequirePermissions } from '../../common/decorators';
import { DomainProblem } from '../../common/problem';
import type { DataAccessContext, HidRequest } from '../../common/request-context';
import { IsOptionalButNotNull } from '../../common/validation';
import { calendarDate } from '../shared/calendar-date';
import { clinicalContext } from '../shared/clinical-context';
import { ClinicalRepository } from '../shared/clinical.repository';
import { chartRecordIds, chartRecordSql, mergedReadDetails } from '../shared/patient-record-ids';

/*
 * ORD-10 phase 1: a duplicate-medicine warning. It never blocks: the
 * prescribing form asks before it saves (POST .../duplicate-medicine-check),
 * and a new prescription's answer carries the same warning
 * (`duplicateMedicines`). The new medicine is compared only with this
 * patient's prescriptions at this facility that the clinician may read under
 * consent, and only with current ones: draft, active or on hold, and not
 * ended before today (Lagos). Phase 1 matches the same medicine (the same
 * code, or the same medicine name once strength and form are set aside);
 * phase 2 (with Release B) adds medicines of the same class.
 */

const trim = ({ value }: TransformFnParams): unknown => typeof value === 'string' ? value.trim() : value;

export class DuplicateMedicineCheckDto {
  @Transform(trim) @IsString() @Length(1, 500)
  medicationDisplay!: string;

  @IsOptionalButNotNull() @Transform(trim) @IsString() @MaxLength(255)
  medicationCodeSystem?: string;

  @IsOptionalButNotNull() @Transform(trim) @IsString() @MaxLength(100)
  medicationCode?: string;

  /** The prescription being edited or activated, left out of the comparison. */
  @IsOptionalButNotNull() @IsUUID()
  excludePrescriptionId?: string;
}

export interface DuplicateMedicineMatch {
  prescriptionId: string;
  encounterId: string;
  medicationDisplay: string;
  status: 'draft' | 'active' | 'on_hold';
  startsOn: string | null;
  endsOn: string | null;
  createdAt: string;
  /** How it matched: the same code, or the same medicine name. */
  matchedBy: 'code' | 'name';
}

export interface DuplicateMedicineAnswer {
  /** False only when the check could not run; then there is no warning to show, and no promise of none. */
  checked: boolean;
  matches: DuplicateMedicineMatch[];
  /** Plain words for the form, or null when there is nothing to say. */
  message: string | null;
}

export const DUPLICATE_CHECK_NOT_RUN: DuplicateMedicineAnswer = Object.freeze({ checked: false, matches: [],
  message: null }) as DuplicateMedicineAnswer;

/** At most this many current prescriptions are compared (newest first); more is not a real medicine list. */
export const DUPLICATE_COMPARE_LIMIT = 500;

interface CurrentPrescriptionRow extends QueryResultRow {
  id: string; encounterId: string; medicationDisplay: string; medicationCodeSystem: string | null;
  medicationCode: string | null; status: DuplicateMedicineMatch['status']; startsOn: Date | string | null;
  endsOn: Date | string | null; createdAt: Date; patientId?: string;
}

/**
 * This patient's current prescriptions at this facility, newest first: $1
 * patient, $2 facility, $3 a prescription to leave out (or null), $4 limit.
 * ID-8b: the patient's own and those of a record linked to it by a merge
 * (identity.patient_record_ids), so a source's medicine is a duplicate on the
 * target. Row-level security applies as well. Exported for the tests.
 */
export const CURRENT_PRESCRIPTIONS_QUERY = `select id, encounter_id as "encounterId",
  medication_display as "medicationDisplay", medication_code_system as "medicationCodeSystem",
  medication_code as "medicationCode", status, starts_on as "startsOn", ends_on as "endsOn", created_at as "createdAt",
  patient_id as "patientId"
  from ehr.prescriptions
  where patient_id = any(${chartRecordIds(1)}) and facility_id = $2 and ($3::uuid is null or id <> $3::uuid)
    and status in ('draft', 'active', 'on_hold')
    and (ends_on is null or ends_on >= (now() at time zone 'Africa/Lagos')::date)
  order by created_at desc, id desc limit $4`;

/** Words that say how much or in what form, not which medicine. */
const FORM_WORDS = new Set(['mg', 'g', 'mcg', 'ug', 'µg', 'microgram', 'micrograms', 'milligram', 'milligrams', 'gram',
  'grams', 'ml', 'l', 'iu', 'unit', 'units', 'percent', 'tab', 'tabs', 'tablet', 'tablets', 'cap', 'caps', 'capsule',
  'capsules', 'syrup', 'suspension', 'injection', 'inj', 'solution', 'cream', 'ointment', 'gel', 'drops', 'drop',
  'eye', 'ear', 'nasal', 'oral', 'iv', 'im', 'sc', 'suppository', 'suppositories', 'sachet', 'sachets', 'inhaler',
  'spray', 'patch', 'vial', 'vials', 'ampoule', 'ampoules', 'amp', 'dose', 'doses', 'film', 'coated', 'chewable',
  'dispersible', 'extended', 'release', 'modified', 'sr', 'er', 'xr', 'mr', 'cr', 'dt', 'ds', 'forte', 'per',
  'in', 'of', 'and', 'x', 'by', 'w', 'v', 'mls', 'litre', 'litres', 't', 'syr', 'susp', 'mixture', 'caplet', 'caplets',
  'xl', 'ec', 'pessary', 'pessaries', 'nebules', 'nebulised', 'supp', 'supps', 'bottle',
  'bottles', 'tube', 'tubes', 'pack', 'packs', 'u', 'mu', 'gm', 'gms', 'mgs', 'mcgs', 'cc', 'infusion', 'neb', 'nebs', 'gutt',
  'occ', 'lotion', 'topical', 'rectal', 'vaginal', 'ivf', 'mmol', 'mmols', 'meq', 'kg', 'm2', 'bag', 'bags', 'pint', 'pints',
  'drip', 'fluid', 'fluids', 'amps', 'mega', 'ivi', 'gtt', 'gtts', 'paediatric', 'paed',
  'retard', 'oint', 'pess', 'shampoo']);

/** What a number counts when a medicine follows it: "+ 200 mg ibuprofen", "+ 40 units oxytocin", "+ 1 amp KCl". */
const STRENGTH_UNIT = /^(?:mgs?|gm?s?|mcgs?|ug|µg|%|iu|mu|u|units?|mmols?|meq|amps?|ampoules?|vials?)$/;

/** Words that join the medicines of a combination product. */
const JOIN_WORDS = new Set(['and', 'with', 'plus']);

/**
 * One token of a display: a number (with a decimal part or a ratio such as
 * "70/30"), a word that starts with a letter (kept whole, so "b12" and "d3"
 * stay names), a separator between medicines, or a percent sign.
 */
const TOKEN = /[0-9]+(?:[.,][0-9]+)?(?:\/[0-9]+(?:[.,][0-9]+)?)*|[a-zà-ɏµ][a-zà-ɏµ0-9]*|[/+&,;]|%/g;

/**
 * The medicines named in a free-text display, each lower case and without
 * anything in brackets, numbers, units and dose forms. A strength ends the
 * name of its medicine and a separator ("/", "+", "&", ",", "and", "with")
 * starts the next, so "Codeine 30 paracetamol 500" names codeine and
 * paracetamol, while "Vitamin B12 1000 mcg" names one, vitamin b12. Words
 * after the last strength with no separator before it qualify the medicine
 * before it ("Insulin 70/30 mixtard" names insulin mixtard). Only bare
 * numbers and FORM_WORDS are dropped; the word after a number is kept. A
 * number glued to a unit is split first ("500mg" is "500 mg"). Exported for
 * the tests.
 */
export function medicineIngredients(display: string): string[] {
  const text = display.toLowerCase()
    .replace(/\([^)]*\)|\[[^\]]*\]/g, ' ')
    // "500mg" -> "500 mg"; a digit after a letter ("b12") is left alone.
    .replace(/(^|[^a-zà-ɏµ0-9.,])([0-9]+(?:[.,][0-9]+)?)(?=[a-zà-ɏµ%])/g, '$1$2 ');
  const ingredients: string[] = [];
  let current: string[] = [];
  let lastBoundary: 'number' | 'separator' | null = null;
  // What a joining sign with no name after it yet may bring: "+", "&", "and", "with" and "plus" the next medicine, a comma
  // a note. A "/" brings neither: it also stands inside a strength ("120 mg/5 ml").
  let joined: 'medicine' | 'note' | null = null;
  // A strength straight after a "+" or an "and" belongs to the next medicine ("Paracetamol 500 mg + 200 mg ibuprofen").
  // Any other number, and any after a comma, starts a note (", 1 tube daily", "with 3 ml saline").
  let strengthAhead = false;
  // Such a note may still be part of the name before it ("Insulin, 30/70 mixtard"), so that is read with it and without.
  let note = false;
  const flush = () => { if (current.length > 0) ingredients.push(current.join(' ')); current = []; };
  const tokens = text.match(TOKEN) ?? [];
  for (const [at, token] of tokens.entries()) {
    if (/^[/+&,;]$/.test(token) || JOIN_WORDS.has(token)) {
      flush(); lastBoundary = 'separator';
      if (token !== '/') { joined = /^[,;]$/.test(token) ? 'note' : 'medicine'; strengthAhead = false; }
      continue;
    }
    // A strength, a percent sign or a pack count ("x30") ends the name before it.
    if (/^[0-9]/.test(token) || token === '%' || /^(?:x[0-9]+)+$/.test(token)) {
      flush();
      strengthAhead ||= joined === 'medicine' && (token === '%' || STRENGTH_UNIT.test(tokens[at + 1] ?? ''));
      lastBoundary = strengthAhead ? 'separator' : 'number';
      note = joined !== null;
      continue;
    }
    if (FORM_WORDS.has(token)) continue;
    current.push(token);
    joined = null; strengthAhead = false;
  }
  if (current.length > 0 && lastBoundary === 'number' && ingredients.length > 0) {
    const last = ingredients[ingredients.length - 1]!;
    const whole = `${last} ${current.join(' ')}`;
    if (note && namesAMedicine(last)) ingredients.push(whole);
    else ingredients[ingredients.length - 1] = whole;
  } else {
    flush();
  }
  return ingredients;
}

/**
 * The medicine name of a free-text display: its medicines, in order, joined
 * by a space, so "Amoxicillin 500 mg capsules" and "amoxicillin 250mg" are
 * the same medicine. Answers '' when nothing is left (then the name cannot
 * match). Exported for the tests.
 */
export function medicineName(display: string): string {
  return medicineIngredients(display).join(' ');
}

/** A display in lower case without anything in brackets. */
const plainText = (display: string) => display.toLowerCase().replace(/\([^)]*\)|\[[^\]]*\]/g, ' ');

/** Anything in brackets, and a bracket inside a hyphenated name. */
const BRACKETS = /\([^)]*\)|\[[^\]]*\]/g;
const BRACKET_IN_NAME = /\s*(?:\([^)]*\)|\[[^\]]*\])(?=[-\u2010-\u2015\u2212][a-zà-ɏµ])/g;

/** Lamivudine as staff write it, which medicineIngredients reads as a number. */
const LAMIVUDINE = /\b3tc\b/g;

/** A hyphen or dash before a word, as "Amoxicillin-clavulanic acid", "Paracetamol 500 mg - caffeine" and "Metformin 500 - after meals" have. */
const WORD_HYPHEN = /(?<=[a-zà-ɏµ0-9%.])(\s*[-\u2010-\u2015\u2212]+\s*)(?=[a-zà-ɏµ])/;

/** A hyphen inside a word: "Co-trimoxazole" is also written "Cotrimoxazole". */
const INNER_HYPHEN = /(?<=[a-zà-ɏµ])[-\u2010-\u2015\u2212](?=[a-zà-ɏµ])/g;

/** The separators and joining words of medicineIngredients, but never the "/" or "," inside "20/120" or "1,000". */
const BETWEEN_MEDICINES = /(?<![0-9])[/+&,;]|[/+&,;](?![0-9])|\b(?:and|with|plus)\b/;

/** A number after a word: a strength ("Paracetamol 500 mg"), not the start of a name ("5-fluorouracil"). */
const NUMBER_AFTER_WORD = /[a-zà-ɏµ][^0-9]*\s[0-9]/;

/** A strength with its unit, also before the name ("500mg Paracetamol") or in brackets. */
const STRENGTH = /(?<![a-zà-ɏµ0-9-])[0-9]+(?:[.,/][0-9]+)*\s*(?:%|(?:mgs?|gm?s?|mcgs?|ug|µg|iu|u|units?|micrograms?|milligrams?|grams?)(?![a-zà-ɏµ0-9]))/;

/** A strength of its own: a number after a word, with a unit of strength or nothing after it (never "take 1 tablet"). */
const OWN_STRENGTH =
  /[a-zà-ɏµ][^0-9]*\s[0-9]+(?:[.,/][0-9]+)*\s*(?:%|$|(?:mgs?|gm?s?|mcgs?|ug|µg|iu|u|units?|micrograms?|milligrams?|grams?)(?![a-zà-ɏµ0-9]))/;

/** The words after a part's last number: its unit, and the half of a form that the hyphen cut ("40 mg pre" of "pre-filled"). */
const AFTER_LAST_NUMBER = /(?<=(?:^|\s)[0-9]+(?:[.,/][0-9]+)*)[^0-9]*$/;

/** The first half of a form or a direction that the hyphen cut: "aspirin enteric" of "Aspirin enteric-coated". */
const CUT_FORM = /(?: (?:sustained|delayed|prolonged|controlled|immediate|slow|quick|fast|long|short|enteric|gastro|metered|sugar|dry|orally|pre|multi|single|once|twice|thrice))+$/;

/** The rest of a strength such as "120 mg/5 ml" or "25 mcg/hour", at the start of the piece after its "/". */
const PER_UNIT = /^\s*[0-9]*(?:[.,][0-9]+)?\s*(?:ml|l|mg|g|mcg|kg|dose|actuation|puff|spray|hour|hr|h|day|tablet|tab|capsule|cap|vial|sachet|drop)s?(?![a-zà-ɏµ0-9])/;

/** Metals and salts: neither names a medicine alone, the two together do ("ferrous sulphate"). */
const METALS = ['sodium', 'disodium', 'potassium', 'calcium', 'magnesium', 'aluminium', 'aluminum', 'ammonium', 'ferrous',
  'ferric', 'zinc'];
const SALTS = ['chloride', 'bromide', 'butylbromide', 'hydrobromide', 'hydrochloride', 'iodide', 'oxide', 'hydroxide',
  'sulphate', 'sulfate', 'carbonate', 'bicarbonate', 'phosphate', 'nitrate', 'citrate', 'acetate', 'lactate', 'tartrate',
  'maleate', 'fumarate', 'gluconate', 'succinate', 'mesylate', 'mesilate', 'besylate', 'besilate', 'stearate', 'palmitate',
  'valerate', 'propionate', 'dipropionate', 'furoate', 'decanoate', 'undecanoate', 'enanthate', 'cypionate', 'benzoate',
  'pamoate', 'embonate', 'diphosphate', 'dihydrochloride', 'dinitrate', 'mononitrate'];

/** Makers often written beside a name: "Emzor Paracetamol", "Paracetamol 500 mg-Juhel". */
const MAKERS = ['mandb', 'emzor', 'fidson', 'swipha', 'juhel', 'neimeth', 'greenlife', 'drugfield', 'mopson', 'tuyil', 'afrab', 'evans',
  'ranbaxy', 'sandoz', 'pfizer', 'novartis', 'sanofi', 'cipla', 'strides', 'macleods', 'lupin', 'shalina', 'lilly'];

/**
 * Words that name no medicine on their own, so two displays that share only
 * one of them are not the same medicine: "Sodium-chloride" and
 * "Potassium-chloride", "Hepatitis-A" and "Hepatitis-B", "Aspirin once-daily"
 * and "Metformin twice-daily". Read only for the parts of a hyphenated name;
 * words under 5 letters (co, anti, depo, acid) never count, but for
 * SHORT_NAMES. A word missing here can only add a warning, which never blocks.
 */
const NOT_A_MEDICINE_ALONE = new Set([
  ...METALS, ...SALTS, 'anhydrous', 'monohydrate', 'dihydrate', 'trihydrate', 'disoproxil', 'alafenamide', 'axetil',
  'proxetil', 'medoxomil', 'acetonide', 'butyrate', 'trisilicate', 'trometamol',
  // Groups and prefixes.
  'vitamin', 'insulin', 'interferon', 'vaccine', 'toxoid', 'serum', 'immunoglobulin', 'immune', 'globulin', 'factor',
  'alpha', 'gamma', 'normal', 'saline',
  'hydro', 'hydroxy', 'dextro', 'pseudo', 'methyl', 'ethyl', 'ethinyl', 'butyl', 'benzyl', 'phenyl', 'phenoxy', 'amino',
  'acetyl', 'human', 'recombinant', 'conjugate', 'liposomal', 'pegylated', 'biphasic', 'multi',
  // Insulin ranges and pens: a short-acting and a long-acting one are given together on purpose.
  'humulin', 'novolin', 'insugen', 'wosulin', 'insuman', 'huminsulin', 'rapid', 'basal', 'flexpen', 'kwikpen', 'solostar',
  'penfill',
  // Diseases a vaccine and an antiserum are both named for, given together on purpose.
  'hepatitis', 'tetanus', 'rabies', 'polio', 'virus',
  // Forms, routes and strengths FORM_WORDS leaves in the name.
  'infusion', 'lotion', 'liquid', 'powder', 'granules', 'mixture', 'elixir', 'emulsion', 'pessary', 'pessaries', 'topical',
  'rectal', 'rectally', 'vaginal', 'inhaled', 'metered', 'syringe', 'syringes', 'soluble', 'water', 'sugar', 'enteric', 'gastro',
  'resistant', 'retard', 'sustained', 'delayed', 'prolonged', 'controlled', 'immediate', 'releasing', 'short', 'course',
  'acting', 'lasting', 'strength', 'extra', 'ultra', 'plain', 'strong', 'double', 'single', 'triple', 'fixed', 'mixed',
  'premixed', 'ready', 'filled', 'prefilled', 'combination', 'combined', 'junior', 'infant', 'child', 'children',
  'paediatric', 'pediatric', 'adult', 'intravenous', 'intramuscular', 'subcutaneous', 'sublingual', 'ophthalmic', 'nebules',
  'nebuliser', 'nebulizer', 'nebulised', 'nebulized', 'evohaler', 'diskus', 'rotacaps', 'puffs', 'effervescent',
  'external', 'parenteral', 'linctus', 'supplement', 'complex',
  // Directions.
  'daily', 'twice', 'thrice', 'three', 'times', 'hourly', 'weekly', 'monthly', 'morning', 'evening', 'night', 'nocte',
  'before', 'after', 'meals', 'bedtime', 'needed', 'maximum', 'apply', 'affected', 'instil', 'right', 'every', 'required',
  'directed', 'loading', 'maintenance', 'hours', 'continue', 'repeat', 'refill',
  'tapering', 'necessary', 'thinly', 'breakfast',
  // Makers, and where an insulin is injected.
  ...MAKERS, 'abdomen', 'thigh',
]);

/** Short names staff write in a combination, which the 5-letter rule would leave out ("inh" is not one alone: it is also an inhaler). */
const SHORT_NAMES = new Set(['ors', 'azt', 'tdf', 'taf', 'ftc', 'abc', 'dtg', 'efv', 'nvp', 'lpv', 'atv', 'rtv', 'drv', 'rif',
  'pza', 'emb', 'hctz', 'hct', 'pcm', 'asa', 'iron', 'penv', 'peng', 'xpen']);

/** Names that count only beside another: the child's zinc with ORS ("Zinc-oxide" is a salt), and "inh" with a TB medicine. */
const BESIDE: Readonly<Record<string, readonly string[]>> = { zinc: ['ors'],
  inh: ['rif', 'rifampicin', 'rifampin', 'rifapentine', 'pza', 'pyrazinamide', 'emb', 'ethambutol'] };

/** Whether a part of a hyphenated name names a medicine on its own. */
function namesAMedicine(part: string): boolean {
  const words = part.split(' ');
  return words.some((word) => SHORT_NAMES.has(word) || (word.length >= 5 && !NOT_A_MEDICINE_ALONE.has(word)))
    || (words.some((word) => METALS.includes(word)) && words.some((word) => SALTS.includes(word)));
}

/**
 * The medicines a hyphen joins in a display: "Amoxicillin-clavulanic acid
 * 625 mg" holds amoxicillin and clavulanic acid. The same text may be one
 * name ("Co-trimoxazole", "Vitamin-C"), so these are only added to
 * medicineIngredients' names, never put in their place, and a part that names
 * no medicine on its own is left out. After a strength a hyphen mostly starts
 * a form, a note or a maker ("40 mg pre-filled syringe", "120 mg/5 ml -
 * after meals"), so a part there counts only with a strength of its own
 * ("Paracetamol 500 mg - caffeine 65 mg"), and the words between the strength
 * and the hyphen are left out, as is half of a form ("Aspirin enteric-coated").
 * With the strength first ("500 mg Amoxicillin-clavulanic acid") the names
 * follow it, up to a hyphen with spaces: "500 mg Paracetamol - Emzor".
 * Empty for a display with no hyphen between words. Exported for the tests.
 */
export function hyphenatedMedicines(display: string): string[] {
  const lower = display.toLowerCase().replace(LAMIVUDINE, 'lamivudine');
  // A strength in brackets is still a strength ("Paracetamol (500 mg) - Emzor"), and inside a combination it is
  // read past as well: "Losartan (50 mg)-hydrochlorothiazide".
  const strength = (inside: string) => ` ${STRENGTH.exec(inside)?.[0] ?? ''} `;
  const texts = new Set([lower, lower.replace(BRACKET_IN_NAME, '')].map((text) => text.replace(BRACKETS, strength)));
  return [...texts].flatMap(joinedByHyphens);
}

/** The medicines of one reading of a display: lower case, with its brackets already read. */
function joinedByHyphens(text: string): string[] {
  if (!WORD_HYPHEN.test(text)) return [];
  const products = text.split(BETWEEN_MEDICINES);
  const parts = products.flatMap((product, index) => {
    // The rest of a strength ("120 mg/5 ml") ends the name before it; with none before it, the name follows.
    let afterStrength = index > 0 && PER_UNIT.test(product) && medicineIngredients(products[index - 1]!).some(namesAMedicine);
    let strengthFirst = index > 0 && PER_UNIT.test(product) && !afterStrength;
    // The pieces, each with the hyphen after it.
    const pieces = product.split(WORD_HYPHEN);
    return pieces.flatMap((part, position) => {
      if (position % 2 === 1) {
        if (strengthFirst && /\s/.test(part)) afterStrength = true;
        return [];
      }
      const counts = !afterStrength || OWN_STRENGTH.test(part);
      const strength = NUMBER_AFTER_WORD.test(part) || STRENGTH.test(part);
      // With the strength before the name ("Tab 500mg Paracetamol - Emzor") the words after it are the medicine.
      const cut = strength ? medicineIngredients(part.replace(AFTER_LAST_NUMBER, '')) : [];
      const named = cut.some(namesAMedicine);
      if (strength && cut.some((name) => withoutDirections(name) !== '')) afterStrength = true;
      else if (strength) strengthFirst = true;
      if (!counts) return [];
      if (position === pieces.length - 1) return medicineIngredients(part);
      return (named ? cut : medicineIngredients(part)).map((name) => name.replace(CUT_FORM, ''));
    });
  });
  return parts.filter((part) => namesAMedicine(part) || BESIDE[part]?.some((other) => parts.includes(other)));
}

/**
 * Words that say when, how long or for what a medicine is taken, typed before
 * or after its name ("Metformin 500 mg bd", "Humulin R - before meals"). A
 * single letter is never one ("Vitamin A"), nor is "as" alone: AS is also
 * artesunate.
 */
const DIRECTIONS = new Set(['take', 'give', 'use', 'apply', 'start', 'one', 'two', 'three', 'once', 'twice', 'thrice', 'daily',
  'times', 'time', 'every', 'each', 'minute', 'minutes', 'mins', 'hour', 'hours', 'hourly', 'hrs', 'hr', 'day', 'days', 'week',
  'weeks', 'weekly', 'month', 'months', 'monthly', 'today', 'tonight', 'morning', 'afternoon', 'evening', 'night', 'nightly',
  'bedtime', 'before', 'after', 'meal', 'meals', 'food', 'breakfast', 'at', 'on', 'for', 'to', 'the', 'then', 'until', 'over',
  'slowly', 'when', 'if', 'needed', 'required', 'necessary', 'directed', 'loose', 'stool', 'stools', 'pain', 'fever', 'orally',
  'rectally', 'mouth', 'puff', 'puffs', 'right', 'left', 'both', 'eyes', 'ears', 'maximum', 'continue', 'repeat', 'refill',
  'ii', 'iii', 'four', 'five', 'six', 'seven', 'eight', 'ten', 'twelve', 'half', 'hrly', 'hly', 'wkly', 'alternate', 'other',
  'tsp', 'spoon', 'spoons', 'spoonful', 'teaspoonful', 'bed', 'noon', 'sleep', 'lunch', 'dinner', 'empty', 'stomach', 'be',
  'taken', 'into', 'affected', 'area', 'only', 'tomorrow', 'headache', 'vomiting', 'am', 'pm', 'an', 'during',
  'single', 'under', 'tongue', 'sublingual', 'sublingually', 'subcut', 'pr', 'pv', 'bolus', 'slow', 'wash', 'finished',
  'plenty', 'birth', 'glass', 'min', 'supply', 'refills', 'loading', 'immediately', 'inserted', 'inhaled',
  'subcutaneously', 'thigh', 'arm', 'upper', 'deltoid', 'abdomen',
  'dly', 'wk', 'wks', 'mth', 'mths', 'diluted', 'dilute', 'dissolved', 'dissolve', 'deep', 'own', 'nhis', 'monitor', 'complete', 'course', 'add', 'added', 'diluent', 'mix', 'mixed', 'reconstitute', 'reconstituted',
  'via', 'soluset', 'burette', 'flush', 'kvo', 'run', 'fast', 'rapidly', 'push', 'infuse', 'commence', 'maintenance', 'stop', 'hold',
  'review', 'divided', 'max', 'qty', 'disp', 'dispense', 'mitte', 'sig', 're', 'le', 'ou', 'sl', 'ngt', 'om', 'cs', 'premeal', 'rx', 'taper', 'tapering', 'alt', 'alternating', 'followed',
  'stat', 'prn', 'sos', 'od', 'bd', 'bds', 'bid', 'tds', 'tid', 'qds', 'qid', 'qd', 'hs', 'qhs', 'mane', 'nocte', 'ac', 'pc',
  'po', 'till', 'from', 'since', 'temp', 'now', 'premeals', 'buttock', 'buttocks', 'areas', 'thinly', 'sparingly', 'orals', 'swallow', 'eod', 'rv', 'cont',
  'inhale', 'insert', 'instill', 'instil', 'administer', 'transfuse', 'nebulise', 'nebulize', 'prescribe', 'kindly', 'please', 'pls', 'equivalent',
  'rectum', 'intravenously', 'intramuscularly', 'increase', 'reduce', 'switch', 'change', 'titrate']);

/** Words that say only in what form or device a medicine comes. They name none, so they never count beside one that does. */
const FORM_ONLY = new Set(['liquid', 'powder', 'granules', 'elixir', 'emulsion', 'syringe', 'syringes', 'sugar', 'enteric', 'gastro', 'resistant',
  'sustained', 'delayed', 'prolonged', 'controlled', 'immediate', 'releasing', 'short', 'long', 'acting', 'lasting', 'strength', 'pre', 'filled',
  'prefilled', 'intravenous', 'intramuscular', 'subcutaneous', 'ophthalmic', 'otic', 'inhaled', 'metered', 'mdi', 'evohaler', 'diskus',
  'turbuhaler', 'rotacaps', 'spacer', 'pen', 'pens', 'cartridge', 'cartridges', 'flexpen', 'kwikpen', 'solostar', 'penfill', 'effervescent',
  'ovule', 'ovules', 'softgel', 'softgels', 'soft', 'hard', 'dry', 'blister', 'strip', 'handihaler', 'adult', 'adults', 'child', 'children']);
const formOnly = (words: string) => words.split(' ').every((word) => FORM_ONLY.has(word));

/** Words beside a name that say neither which medicine nor how to take it: its maker, or the book its quality is judged by. */
const BESIDE_A_NAME = new Set([...MAKERS, 'bp', 'usp']);

/** "Mouth wash" and the others, read as one word. */
const WASH = /\b(mouth|eye|ear|nasal|vaginal)[\s-]*wash\b/gi;
const WASHES = new Set(['mouthwash', 'eyewash', 'earwash', 'nasalwash', 'vaginalwash']);

/** The words "as" belongs to in a direction: "as needed". */
const AS_DIRECTED = new Set(['needed', 'required', 'necessary', 'directed']);

/**
 * A name without the directions around it: "metformin bd" is metformin,
 * "humulin r before meals" is humulin r. '' when it is directions only ("tds"
 * of "Amoxicillin 500 mg tds x 5/7"), which names no medicine.
 */
function withoutDirections(name: string): string {
  // What follows "for" is the reason or the time, never the medicine: "od for hypertension".
  // After a form it is what the form is for ("Powder for injection ceftriaxone"), and a vaccine is named by it.
  const [form, use] = name.split(/ for (.*)/);
  if (use && /^(?:vaccines?|vitamins|supplements?|lozenges|mist)$/.test(form!)) return name;
  const words = (use && /^(?:dry )?(?:powder|granules|liquid)$/.test(form!) ? use : name.replace(/(?:^| )for(?: .*)?$/, '')).split(' ').filter(Boolean);
  if (words.length === 0) return '';
  let end = words.length;
  const direction = (at: number): boolean => {
    const word = words[at]!;
    // "as needed"; "twice a day", but never the A of "Vitamin A daily"; "for cough", but not "cough syrup"; and dextrose
    // water is a fluid.
    if (word === 'as') return AS_DIRECTED.has(words[at + 1] ?? '');
    if (word === 'a') return /^(?:day|week|month|wk|mth|glass)$/.test(words[at + 1] ?? '') && (at === 0 || DIRECTIONS.has(words[at - 1]!));
    // "i od" is one tablet a day; "Factor I" is a name.
    if (word === 'i') return DIRECTIONS.has(words[at + 1] ?? '');
    if (word === 'water') return words[at - 1] !== 'dextrose';
    if (word === 'linctus') return words[at - 1] !== 'simple';
    return WASHES.has(word) || DIRECTIONS.has(word) || BESIDE_A_NAME.has(word);
  };
  while (end > 0 && direction(end - 1)) end -= 1;
  let start = 0;
  while (start < end && direction(start)) start += 1;
  // M&B alone is a paracetamol tablet. A mouth wash or a linctus by that name alone; beside a medicine ("Chlorhexidine mouth wash") it says how it is used.
  if (start === end) return words.find((word) => WASHES.has(word) || word === 'linctus' || word === 'mandb') ?? '';
  return words.slice(start, end).join(' ');
}

/** Vitamin B complex, which is also written "B-complex", "Vit B complex" and "Vit B Co" (never the "Co-" of another name). */
const B_COMPLEX = /\bb[\s\-\u2010-\u2015\u2212]*(?:complex\b|co\b(?![\-\u2010-\u2015\u2212][a-z]|\s+(?:trimox|amox|codamol|dydramol|enzyme)))/;

/** Infusion fluids in the ways they are typed, among them "N/S", "N/Saline", "D/N/S", "D5W" and "0.9% NaCl". */
const FLUID = new RegExp('(?<![a-zà-ɏµ0-9/])(?:d\\s*/\\s*n\\s*/\\s*s|d5\\s*/?\\s*(?:w|n\\s*/?\\s*s)|d\\s*/\\s*(?:s(?:aline)?|w(?:ater)?)|r\\s*/\\s*l(?:actate)?'
  + '|dextrose(?:[\\s/+&-]*(?:[0-9.,]+\\s*%\\s*)?(?:[+&]\\s*|(?:in|and|with)\\s+)?(?:[0-9.,]+\\s*%\\s*)?(?:n\\s*/\\s*s|(?:normal\\s+)?saline|nacl|sodium chloride|water))?'
  + '|ringer(?:[\'’]?s)?(?: lactate)?|(?:(?:sterile|isotonic|warm)\\s+)?(?:n\\s*/\\s*s(?:aline)?|normal[\\s-]+saline|(?<!hypertonic |[0-8]\\s*%\\s*)saline(?!\\s*(?!0\\.9)[0-9.]+\\s*%))'
  + '|nacl|sodium chloride|(?:(?:sterile|distilled|clean|warm|boiled)\\s+)?water(?: for injection)?)(?![a-zà-ɏµ])', 'gi');
/** The one name of a fluid. The strength is no part of it, as with a medicine. Water keeps its own words. */
function fluidName(fluid: string): string | undefined {
  if (/^d(?!i)/i.test(fluid)) return /saline|s$|nacl|chloride/i.test(fluid) ? 'dextrose saline' : 'dextrose water';
  if (/^r/i.test(fluid)) return 'ringers lactate';
  if (/nacl|chloride/i.test(fluid)) return 'sodium chloride';
  return /water/i.test(fluid) ? undefined : 'normal saline';
}
/** NS, DNS, DS, DW and RL typed without the slash, where a volume, a strength, "IVF" or "in" says that a fluid is meant. */
const AFTER_A_VOLUME = new RegExp('((?:\\b(?:ivf|fluids?|in|into)|[0-9]\\s*(?:mls?|l|litres?|pints?|%))\\s*(?:of\\s+)?(?:[0-9.,]+\\s*%\\s*)?)'
  + '\\b(dns|ns|ds|dw|rl)\\b', 'gi');
const BEFORE_A_VOLUME = /\b(dns|ns|ds|dw|rl)(?=\s*(?:[0-9.,]+\s*%\s*)?(?:[0-9.]+\s*(?:l|litres?|pints?)|[0-9]{3,4}\s*(?:mls?|cc))\b)/gi;
/** What ends one order in a line and starts the next: "D/S 1 L alternate with N/S 1 L". */
const NEXT_ORDER = /[+,;&]|\b(?:and|then|plus|alternat[a-z]*|alt|followed)\b/i;
const MEDICINE_STRENGTH = /[0-9]\s*(?:mgs?|gm?s?|mcgs?|iu|mu|u|units?|mmols?|meq)(?![a-zà-ɏµ])/i;
const INTO_A_FLUID = /\b(?:dissolv|dilut|mix|reconstitut)/i;
/** "in", "in 500 ml of 5%" or a bare number, straight before a fluid. */
const IN_A_FLUID = /(?:\b(?:in|into)\s+(?:[0-9.,]+\s*(?:mls?|l|litres?|cc|pints?)\s+)?(?:bag\s+)?(?:of\s+)?(?:[0-9.,]+\s*%\s*)?|[0-9]\s*)$/i;
/** "D/S" after a medicine's name, with no volume of a drip (250 ml or more): double strength ("Bactrim D/S 1 bd", "Syr Septrin D/S 100 ml"). */
const NO_DRIP = /^(?!\s*(?:[0-9.,]+\s*%\s*)?(?:[0-9.,]+\s*(?:l|litres?|pints?)|(?:2[5-9][0-9]|[3-9][0-9]{2}|[0-9]{4})\s*(?:mls?|cc))(?![a-zà-ɏµ]))/i;
/** Up to 100 ml of a fluid added to a medicine only dilutes it: "Neb Salbutamol 2.5 mg + 2 ml N/S". */
const SMALL_VOLUME = /(?:[+&,]|\b(?:and|plus)\b)\s*(?:[1-9]?[0-9]|100)(?:\.[0-9]+)?\s*(?:mls?|cc)\s*(?:of\s+)?(?:[0-9.,]+\s*%\s*)?$/i;
/** Words that say a fluid is used in the nose, the airway, the eye, the mouth or on a wound, which no drip repeats ("40 drops/min" is a drip). */
/** NS, DNS, DW and RL as the whole name of a line, with no volume beside it: "DNS IV 8hrly". */
const FLUID_ALONE: ReadonlyMap<string, string> = new Map([['ns', 'normal saline'], ['dns', 'dextrose saline'], ['dw', 'dextrose water'],
  ['rl', 'ringers lactate']]);
const LOCAL_USE = /\b(?:nasal|nose|eyes?|ears?|gutt|occ|ointment|neb[a-z]*|(?:mouth|eye|ear|nasal|vaginal)wash|dress[a-z]*|wound|irrigat[a-z]*|gargl[a-z]*|rins[a-z]*|spray|puffs?|(?<![0-9]{2}\s*)drops?(?!\s*rate|\s*(?:\/|per|a|in)?\s*(?:[0-9]+\s*\/?\s*)?m(?:in[a-z]*)?\b))\b/i;
const BY_DRIP = /\b(?:iv|ivf|ivi)\b/i;

/**
 * The line with its fluids set apart, and the fluids it orders. A fluid that a
 * medicine is given in is no part of the medicine's name and no order of its
 * own, so it is left out: one that follows a medicine with its strength
 * ("Ceftriaxone 1 g in 100 ml N/S", "Quinine 600 mg D/W"), or that a medicine
 * is put "in". Any other fluid is an order and a name of its own, whatever
 * follows it ("IVF N/S 1 L alternate with D/S 1 L", "N/S 1 L fast"), and one
 * used locally another than the infusion ("N/S nasal drops").
 */
function fluidsSetApart(line: string): { rest: string; fluids: string[] } {
  const fluids: string[] = [];
  let from = 0;
  const medicines = (words: string) => medicineIngredients(words).filter((name) => withoutDirections(name) !== '');
  const rest = line.replace(FLUID, (fluid, at: number) => {
    const before = line.slice(from, at).split(NEXT_ORDER).at(-1)!;
    const all = line.slice(from, at);
    from = at + fluid.length;
    const after = line.slice(from).split(NEXT_ORDER)[0]!;
    if (INTO_A_FLUID.test(before)
      || ((MEDICINE_STRENGTH.test(before) || IN_A_FLUID.test(before)) && medicines(before).length > 0)
      || (SMALL_VOLUME.test(all) && medicines(all).length > 0)
      || (/^d\s*\/\s*s$/i.test(fluid) && NO_DRIP.test(after) && medicines(before).some(namesAMedicine))) return ' / ';
    const name = fluidName(fluid);
    if (name === undefined) return fluid;
    const names = name === 'sodium chloride' && (/0\.9\s*%\s*$/.test(before) || /^\s*0\.9\s*%/.test(after)) ? [name, 'normal saline'] : [name];
    const local = !BY_DRIP.test(`${before} ${after}`) && (LOCAL_USE.test(before) || LOCAL_USE.test(after)) ? 'local ' : '';
    fluids.push(...names.map((one) => local + one));
    return ` / ${local}${name} / `;
  });
  return { rest, fluids };
}

/** A hyphen after a unit, which joins no word: "500mg-tds". */
const AFTER_UNIT = /([0-9]\s*(?:mgs?|gm?s?|mcgs?|ug|µg|iu|u|mls?|units?))[-\u2010-\u2015\u2212]+(?=[a-z])/g;

const key = (value: string | null | undefined) => (value ?? '').trim().toLowerCase();

/** How a current prescription matches the new medicine, or undefined. Exported for the tests. */
export function matchKind(candidate: { medicationDisplay: string; medicationCodeSystem?: string | null;
  medicationCode?: string | null }, row: { medicationDisplay: string; medicationCodeSystem: string | null;
  medicationCode: string | null }): DuplicateMedicineMatch['matchedBy'] | undefined {
  const code = key(candidate.medicationCode);
  if (code && code === key(row.medicationCode)) {
    const system = key(candidate.medicationCodeSystem);
    const rowSystem = key(row.medicationCodeSystem);
    if (!system || !rowSystem || system === rowSystem) return 'code';
  }
  // The same medicine name, or one medicine named in both (a combination
  // product and one of its medicines: the double-dosing case).
  const current = new Set(namesIn(row.medicationDisplay));
  return namesIn(candidate.medicationDisplay).some((name) => current.has(name)) ? 'name' : undefined;
}

/** "R/L" is right and left beside a part of the body or in an eye prescription, else Ringer's lactate. */
const EYE_LINE = /\b(?:gutt|guttae?|occ|eyes?)\b/i;
const BOTH_SIDES = /\b(?:r\/l|l\/r)(?=\s*(?:ears?|knees?|legs?|foot|feet|arms?|hands?|wrists?|elbows?|ankles?|shoulders?|hips?|breasts?|nostrils?)\b)/gi;

/** A route or time with a slash after a dose, and all that follows it: "S/C tds premeals" of "Soluble insulin 10 units S/C tds premeals". */
const SHORT_AFTER_A_DOSE = /(?<=[0-9][^0-9/+&,;]*)\b(?:i\/[vm]|p\/[orv]|s\/[cl]|[ob]\/d|c\/s|[rlb]\/e)\b[\s\S]*$/i;

/** A unit of strength or volume. */
const UNIT = '(?:mgs?|gm?s?|mcgs?|iu|mu|u|units?|mls?|mmols?|meq|%)';
/** A form typed before a name, and the words that start an order in the middle of a line. */
const A_FORM = '\\b(?:tab(?:let)?s?|cap(?:sule)?s?|syr(?:up)?|susp(?:ension)?|inj(?:ection)?|iv|im|oral|gutt|neb|supp)\\b';
const ORDERS = '(?:\\b(?:then|start|commence|continue|cont|give|take|add|stat|po|pr|pv|sl)\\b|[a-z]\\.\\s)';

/** What follows the last number that stands alone, which "b4" and "D6" don't. */
const AFTER_A_NUMBER = /(?<=(?:^|[^a-zà-ɏµ0-9.,/])[0-9]+(?:[.,/][0-9]+)*)(?![0-9.,/]*[0-9])(?:[^0-9]|(?<=[a-zà-ɏµ][0-9]*)[0-9])*$/;

/** A line with the usual short forms written one way, which the word lists then know. */
function oneWayOfWriting(written: string): string {
  return written
    // Vitamins first: "Vit.C", "VitC", "Multi-vit".
    .replace(/\bmulti[\s.-]*vit(?:e|s|amins?)?\b/gi, 'multivitamin').replace(/\bvit(?=[a-ek](?:[0-9]{1,2})?\b)/gi, 'vitamin ')
    .replace(/\bvit\b(?:\.\s*|(?=-))/gi, 'vitamin ').replace(/\bvit\b/gi, 'vitamin')
    .replace(/\b(vitamin b)[\s.-]+(6|12)\b(?!\s*(?:tab|cap|h))/gi, '$1$2').replace(/\b(vitamin b)[\s.-]+([1-3])(?=\s+[0-9]+\s*m)/gi, '$1$2')
    // "Vit B 6 tab" may be B6, or six tablets of B: it counts as both.
    .replace(/\b(vitamin b)[\s.-]+(1|2|3|6|12)\b/gi, '$1$2 / $1 ')
    // "Pen V", "Pen G" and "X-pen" are one word, or V, G and X would be left out and a pen is also a device.
    .replace(/\bpen[\s.-]*(?:vk?\b|(g)\b)/gi, (_, g?: string) => (g ? 'peng' : 'penv')).replace(/\bx[\s.-]*pen\b/gi, 'xpen')
    // Routes and times: "s/c", "I/V", "o/d", "q8h". Sides: "R/E", "R/L eye". "T T" is tetanus toxoid (TT).
    .replace(/\b(?:i\/[vm]|p\/[orv]|s\/[cl]|[ob]\/d|t\/d\/s|(?<!\bvitamins? )[ap]\/c|c\/s|r\/v)\b/gi, (short) => short.replace(/\//g, ''))
    .replace(/\b(od|bd|tds|qds|hrly)(?=x[0-9])/gi, '$1 ')
    .replace(EYE_LINE.test(written) ? /\b(?:[rlb]\/e|r\/l|l\/r)\b/gi : /\b[rlb]\/e\b/gi, ' eye ').replace(BOTH_SIDES, ' ')
    .replace(/\/m²/g, '/m2').replace(/\bt\.?\s*t\b/gi, 'tt').replace(WASH, '$1wash').replace(/\bm\s*&\s*b\b/gi, 'mandb')
    .replace(/\b(?:q\s*)?([0-9]+)\s*h(?:rly|ourly)?\b/gi, '$1 hrly').replace(/\bq\s*([0-9]+)\s*hrs?\b/gi, '$1 hrly')
    // "For BP: Amlodipine".
    .replace(/^\s*for\b[^:0-9]*:/i, '')
    // "b.d", "t.d.s." and "i.v" without their dots.
    .replace(/\b(?:[a-z]\.)+(?:[a-z]\b\.?)?/gi, (short) => `${short.replace(/\./g, '')} `)
    .replace(/\b5\s*%?\s*(?=d(?:ns|w|s)\b)/gi, '5% ').replace(AFTER_A_VOLUME, (_, before: string, fluid: string) => before + fluid.split('').join('/'))
    .replace(BEFORE_A_VOLUME, (fluid) => fluid.split('').join('/'));
}

/** The names of a line, and the names of a combination together as one. */
function together(words: string): string[] {
  const each = medicineIngredients(words);
  return each.length > 1 ? [...each, each.join(' ')] : each;
}

/**
 * Every medicine a display may name: its names as written, those a hyphen
 * joins, the names with the hyphens inside words left out ("Co-trimoxazole"
 * is "Cotrimoxazole"), lamivudine where it says 3TC and B complex. The
 * medicines of a combination also count together, as one name, because the
 * next prescriber may type them with only a space between ("20mg Artemether +
 * 120mg Lumefantrine" and "Artemether Lumefantrine 20/120"). Each also counts
 * without the directions around it, and directions alone don't count beside a
 * medicine: two medicines taken "tds x 5/7" are not the same one.
 */
function namesIn(written: string): string[] {
  const beforeShort = written.replace(SHORT_AFTER_A_DOSE, '');
  return [...namesOf(written), ...(beforeShort === written ? [] : namesOf(beforeShort).filter((name) => withoutDirections(name) !== ''))];
}

function namesOf(written: string): string[] {
  const { rest: display, fluids } = fluidsSetApart(oneWayOfWriting(written));
  const text = plainText(display);
  const oneWord = text.replace(AFTER_UNIT, '$1 ').replace(INNER_HYPHEN, '');
  // A note after the last number joins the name before it, so that medicine counts without it too, but not a group such as
  // "insulin" of "Insulin 70/30 mixtard". The last number may also be one in the note ("b4 food", "D2-D6"), so it is read both ways.
  const withoutNote = [...new Set([text.replace(/(?<=[0-9])[^0-9]*$/, ''), text.replace(AFTER_A_NUMBER, '')])].flatMap(medicineIngredients)
    .filter((name) => namesAMedicine(name) || name.split(' ').some((word) => !NOT_A_MEDICINE_ALONE.has(word)));
  const names = [...together(display), ...withoutNote, ...hyphenatedMedicines(display), ...(oneWord === text ? [] : together(oneWord)), ...fluids,
    ...(text.match(LAMIVUDINE) ? ['lamivudine'] : []), ...(B_COMPLEX.test(text) ? ['b complex'] : [])];
  if (!LOCAL_USE.test(display)) names.push(...names.flatMap((name) => FLUID_ALONE.get(withoutDirections(name)) ?? []));
  const start = names.find((name) => withoutDirections(name) !== '') ?? '';
  const first = (name: string) => start.startsWith(name);
  const medicines = names.map((name) => [name, withoutDirections(name)] as const)
    .filter(([name, bare]) => bare !== '' && (first(name) || !formOnly(bare)));
  // What follows "od" or "tds" is mostly a note ("od R/V 2/52", "bd till 36 weeks"): it is a medicine's name at the start of the
  // line, or with a form before it or a strength beside it, or after "then", "give" and the like.
  const named = (name: string, bare: string) => {
    if (name.startsWith(bare) || first(name)) return true;
    const typed = bare.replace(/ /g, '\\W+');
    return new RegExp(`(?:^|\\n|${A_FORM}|[0-9]\\s*${UNIT})\\W*${typed}\\b|\\b${typed}\\b[^0-9]{0,15}(?:[0-9.,/]+\\s*${UNIT}|[0-9]+/[0-9]{3})`).test(text)
      || (namesAMedicine(bare) && new RegExp(`${ORDERS}\\W*${typed}\\b`).test(text));
  };
  return medicines.length === 0 ? names : medicines.flatMap(([name, bare]) => (named(name, bare) ? [name, bare] : [name]));
}

/** The plain words the form shows. Exported for the tests. */
export function duplicateMessage(count: number): string | null {
  if (count === 0) return null;
  return count === 1
    ? 'This patient already has a current prescription for this medicine. Check it before you continue.'
    : `This patient already has ${count} current prescriptions for this medicine. Check them before you continue.`;
}

@Injectable()
export class DuplicateMedicineChecker {
  constructor(private readonly repository: ClinicalRepository) {}

  /**
   * The warning for one medicine. Identity decides the read first (a refusal
   * is 403 CONSENT_REQUIRED and is audited); inside the transaction the
   * database must also allow the read of this patient's records here, so "no
   * match" never stands for "could not read". Audited with the patient: the
   * counts only, never the medicine.
   */
  check(context: DataAccessContext, patientId: string, input: DuplicateMedicineCheckDto): Promise<DuplicateMedicineAnswer> {
    return this.repository.run(
      context, patientId, 'read_records',
      { action: 'ehr.prescription.duplicate-check', resourceType: 'prescription', resourceId: patientId },
      async (client) => {
        await requireRecordRead(client, context, patientId);
        const rows = (await client.query<CurrentPrescriptionRow>(chartRecordSql(client, CURRENT_PRESCRIPTIONS_QUERY),
          [patientId, context.facilityId, input.excludePrescriptionId ?? null, DUPLICATE_COMPARE_LIMIT])).rows;
        const matches = rows.flatMap((row): DuplicateMedicineMatch[] => {
          const matchedBy = matchKind(input, row);
          return matchedBy ? [{ prescriptionId: row.id, encounterId: row.encounterId,
            medicationDisplay: row.medicationDisplay, status: row.status, startsOn: calendarDate(row.startsOn) ?? null,
            endsOn: calendarDate(row.endsOn) ?? null, createdAt: new Date(row.createdAt).toISOString(), matchedBy }] : [];
        });
        return { value: { checked: true, matches, message: duplicateMessage(matches.length) },
          details: { comparedCount: rows.length, matchCount: matches.length, ...mergedReadDetails(rows, patientId) } };
      },
    );
  }

  /**
   * The warning for a prescription just written (its answer's
   * `duplicateMedicines`). It never fails the create: when the check cannot
   * run, the answer says so (`checked: false`).
   */
  async afterCreate<Created extends { id: string; medicationDisplay: string; medicationCodeSystem?: string | null;
    medicationCode?: string | null; status?: unknown }>(context: DataAccessContext, patientId: string,
    created: Created): Promise<Created & { duplicateMedicines: DuplicateMedicineAnswer }> {
    if (created.status === 'cancelled' || created.status === 'entered_in_error' || created.status === 'completed') {
      return { ...created, duplicateMedicines: { checked: true, matches: [], message: null } };
    }
    const duplicateMedicines = await this.check(context, patientId, {
      medicationDisplay: created.medicationDisplay,
      ...(created.medicationCodeSystem ? { medicationCodeSystem: created.medicationCodeSystem } : {}),
      ...(created.medicationCode ? { medicationCode: created.medicationCode } : {}),
      excludePrescriptionId: created.id,
    }).catch(() => DUPLICATE_CHECK_NOT_RUN);
    return { ...created, duplicateMedicines };
  }
}

async function requireRecordRead(client: PoolClient, context: DataAccessContext, patientId: string): Promise<void> {
  const result = await client.query<{ allowed: boolean | null }>(
    `select ehr.context_allows($1::uuid, $2::uuid, 'read_records') as allowed`, [patientId, context.facilityId]);
  if (result.rows[0]?.allowed !== true) {
    throw new DomainProblem(403, 'CONSENT_REQUIRED',
      'Active consent to read the patient\'s records is required to check for the same medicine');
  }
}

/**
 * The check the prescribing form runs before it saves. Direct care only, for
 * those who may write prescriptions (as the allergy check). A POST so the
 * medicine stays out of the URL; it changes nothing.
 */
@Controller('ehr/patients/:patientId')
export class DuplicateMedicinesController {
  constructor(private readonly checker: DuplicateMedicineChecker) {}

  @Post('duplicate-medicine-check')
  @HttpCode(200)
  @Header('Cache-Control', 'no-store')
  @RequirePermissions('ehr.prescription.write')
  check(@Req() request: HidRequest, @Param('patientId', new ParseUUIDPipe()) patientId: string,
    @Body() input: DuplicateMedicineCheckDto) {
    return this.checker.check(clinicalContext(request), patientId, input);
  }
}

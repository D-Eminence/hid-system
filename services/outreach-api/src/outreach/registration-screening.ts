import { DomainProblem } from '../common/problem';
import type { SaveRegistrationScreeningDto } from './dto/registration-screening.dto';

/** One medicine given, as saved and answered. */
export interface ScreeningMedicine { name: string; dose: string | null }

/** A dipstick grade (0170): negative, trace, 1+ to 4+, or not done. */
export type DipstickGrade = 'negative' | 'trace' | 'plus1' | 'plus2' | 'plus3' | 'plus4' | 'not_done';
/** The meter showed LO (below) or HI (above) instead of a number (0170). */
export type MeterLimit = 'below' | 'above';

/**
 * The routine checks 0170 adds. For these keys only, a save that leaves a key
 * out keeps the stored value, and an explicit null clears it (INTERFACE_CONTRACT
 * §48.2): website pages and offline saves from before the release send bodies
 * without them, which must not erase what a newer device saved.
 */
export const SCREENING_CHECKS_0170 = Object.freeze(['respiratoryRate', 'spo2Percent', 'haemoglobinGDl',
  'haemoglobinMeterLimit', 'pcvPercent', 'urineProtein', 'urineGlucose', 'cholesterolValue', 'cholesterolUnit',
  'cholesterolMeterLimit', 'glucoseMeterLimit'] as const);
export type ScreeningCheck0170 = typeof SCREENING_CHECKS_0170[number];

/**
 * Keys saved together: when a save gives any key of a group, the group is
 * taken from the save (its other keys null when left out); when it gives
 * none, the stored group stays. A value and its meter limit never mix.
 */
const SCREENING_GROUPS_0170: readonly (readonly ScreeningCheck0170[])[] = [
  ['respiratoryRate'], ['spo2Percent'], ['haemoglobinGDl', 'haemoglobinMeterLimit'], ['pcvPercent'],
  ['urineProtein'], ['urineGlucose'], ['cholesterolValue', 'cholesterolUnit', 'cholesterolMeterLimit'],
];

/** The screening fields a save carries, each null when not given (0118, 0170). */
export interface ScreeningFields {
  bpSystolic: number | null;
  bpDiastolic: number | null;
  pulseBpm: number | null;
  temperatureC: number | null;
  weightKg: number | null;
  heightCm: number | null;
  glucoseValue: number | null;
  glucoseUnit: 'mmol/L' | 'mg/dL' | null;
  glucoseTiming: 'fasting' | 'random' | null;
  malariaRdt: 'positive' | 'negative' | 'not_done' | null;
  hearingLeft: 'pass' | 'refer' | 'not_done' | null;
  hearingRight: 'pass' | 'refer' | 'not_done' | null;
  mainComplaint: string | null;
  seenByClinician: boolean | null;
  clinicianName: string | null;
  outcome: string | null;
  medicinesGiven: ScreeningMedicine[];
  referred: boolean | null;
  referredTo: string | null;
  respiratoryRate: number | null;
  spo2Percent: number | null;
  haemoglobinGDl: number | null;
  haemoglobinMeterLimit: MeterLimit | null;
  pcvPercent: number | null;
  urineProtein: DipstickGrade | null;
  urineGlucose: DipstickGrade | null;
  cholesterolValue: number | null;
  cholesterolUnit: 'mmol/L' | 'mg/dL' | null;
  cholesterolMeterLimit: MeterLimit | null;
  glucoseMeterLimit: MeterLimit | null;
}

/** The screening of an outreach registration as the API answers it. */
export interface RegistrationScreening extends ScreeningFields {
  caseId: string;
  version: number;
  recordedAt: string;
  recordedByMembershipId: string;
  updatedAt: string;
}

export interface ScreeningRow {
  registration_case_id: string;
  bp_systolic: number | null;
  bp_diastolic: number | null;
  pulse_bpm: number | null;
  temperature_c: string | number | null;
  weight_kg: string | number | null;
  height_cm: number | null;
  glucose_value: string | number | null;
  glucose_unit: ScreeningFields['glucoseUnit'];
  glucose_timing: ScreeningFields['glucoseTiming'];
  malaria_rdt: ScreeningFields['malariaRdt'];
  hearing_left: ScreeningFields['hearingLeft'];
  hearing_right: ScreeningFields['hearingRight'];
  main_complaint: string | null;
  seen_by_clinician: boolean | null;
  clinician_name: string | null;
  outcome: string | null;
  medicines_given: unknown;
  referred: boolean | null;
  referred_to: string | null;
  respiratory_rate?: number | null;
  spo2_percent?: number | null;
  haemoglobin_g_dl?: string | number | null;
  haemoglobin_meter_limit?: MeterLimit | null;
  pcv_percent?: number | null;
  urine_protein?: DipstickGrade | null;
  urine_glucose?: DipstickGrade | null;
  cholesterol_value?: string | number | null;
  cholesterol_unit?: 'mmol/L' | 'mg/dL' | null;
  cholesterol_meter_limit?: MeterLimit | null;
  glucose_meter_limit?: MeterLimit | null;
  version: string | number;
  recorded_at: Date | string;
  recorded_by_membership_id: string;
  updated_at: Date | string;
  idempotency_key: string;
  request_sha256: string;
}

const text = (value: string | null | undefined): string | null => {
  const trimmed = typeof value === 'string' ? value.trim().replace(/\s+/g, ' ') : '';
  return trimmed === '' ? null : trimmed;
};
const nullable = <Value>(value: Value | null | undefined): Value | null => value ?? null;
const decimal = (value: string | number | null | undefined): number | null =>
  value === null || value === undefined ? null : Number(value);
const whole = (value: number | null | undefined): number | null =>
  value === null || value === undefined ? null : Number(value);

/** The 0170 keys a save gives (present, null included); any other is left out. */
export function givenChecks(input: SaveRegistrationScreeningDto): ReadonlySet<ScreeningCheck0170> {
  return new Set(SCREENING_CHECKS_0170.filter((key) => input[key] !== undefined));
}

/**
 * What a save's digest covers: 0118's fields as before, and only the 0170 keys
 * the save gives. A body without them (an older page, or an offline save
 * queued before the release) keeps the digest it had before, so its retry
 * replays instead of answering 409 IDEMPOTENCY_CONFLICT.
 */
export function screeningDigestPayload(caseId: string, fields: ScreeningFields,
  given: ReadonlySet<ScreeningCheck0170>): Record<string, unknown> {
  const payload: Record<string, unknown> = { caseId };
  for (const [key, value] of Object.entries(fields)) {
    if (!(SCREENING_CHECKS_0170 as readonly string[]).includes(key) || given.has(key as ScreeningCheck0170)) {
      payload[key] = value;
    }
  }
  return payload;
}

/** The stored 0170 checks of a screening row (null for a row read before 0170). */
function storedChecks(row: ScreeningRow): Pick<ScreeningFields, ScreeningCheck0170> {
  return {
    respiratoryRate: whole(row.respiratory_rate),
    spo2Percent: whole(row.spo2_percent),
    haemoglobinGDl: decimal(row.haemoglobin_g_dl),
    haemoglobinMeterLimit: row.haemoglobin_meter_limit ?? null,
    pcvPercent: whole(row.pcv_percent),
    urineProtein: row.urine_protein ?? null,
    urineGlucose: row.urine_glucose ?? null,
    cholesterolValue: decimal(row.cholesterol_value),
    cholesterolUnit: row.cholesterol_unit ?? null,
    cholesterolMeterLimit: row.cholesterol_meter_limit ?? null,
    glucoseMeterLimit: row.glucose_meter_limit ?? null,
  };
}

/**
 * The screening a save leaves: 0118's fields as the save gives them (an
 * omitted one is null), and each group of 0170 checks from the save when it
 * gives any key of the group, else as stored. The blood sugar's meter limit
 * belongs with 0118's blood sugar: left out, a stored limit stays while the
 * save gives no blood sugar value (an older page re-saving the person as
 * loaded, with or without the timing); a value clears it.
 */
export function mergeScreening(fields: ScreeningFields, given: ReadonlySet<ScreeningCheck0170>,
  current: ScreeningRow | undefined): ScreeningFields {
  if (!current) return fields;
  const stored = storedChecks(current);
  const merged: ScreeningFields = { ...fields };
  const kept: Partial<Pick<ScreeningFields, ScreeningCheck0170>> = {};
  for (const group of SCREENING_GROUPS_0170) {
    if (!group.some((key) => given.has(key))) {
      for (const key of group) Object.assign(kept, { [key]: stored[key] });
    }
  }
  Object.assign(merged, kept);
  if (!given.has('glucoseMeterLimit')) {
    merged.glucoseMeterLimit = fields.glucoseValue === null ? stored.glucoseMeterLimit : null;
  }
  return merged;
}

/** A save body with every field present (null when not given), texts trimmed. */
export function normalizeScreening(input: SaveRegistrationScreeningDto): ScreeningFields {
  return {
    bpSystolic: nullable(input.bpSystolic),
    bpDiastolic: nullable(input.bpDiastolic),
    pulseBpm: nullable(input.pulseBpm),
    temperatureC: nullable(input.temperatureC),
    weightKg: nullable(input.weightKg),
    heightCm: nullable(input.heightCm),
    glucoseValue: nullable(input.glucoseValue),
    glucoseUnit: nullable(input.glucoseUnit),
    glucoseTiming: nullable(input.glucoseTiming),
    malariaRdt: nullable(input.malariaRdt),
    hearingLeft: nullable(input.hearingLeft),
    hearingRight: nullable(input.hearingRight),
    mainComplaint: text(input.mainComplaint),
    seenByClinician: nullable(input.seenByClinician),
    clinicianName: text(input.clinicianName),
    outcome: text(input.outcome),
    medicinesGiven: (input.medicinesGiven ?? []).map((medicine) => ({
      name: text(medicine.name) ?? '', dose: text(medicine.dose) })),
    referred: nullable(input.referred),
    referredTo: text(input.referredTo),
    respiratoryRate: nullable(input.respiratoryRate),
    spo2Percent: nullable(input.spo2Percent),
    haemoglobinGDl: nullable(input.haemoglobinGDl),
    haemoglobinMeterLimit: nullable(input.haemoglobinMeterLimit),
    pcvPercent: nullable(input.pcvPercent),
    urineProtein: nullable(input.urineProtein),
    urineGlucose: nullable(input.urineGlucose),
    cholesterolValue: nullable(input.cholesterolValue),
    cholesterolUnit: nullable(input.cholesterolUnit),
    cholesterolMeterLimit: nullable(input.cholesterolMeterLimit),
    glucoseMeterLimit: nullable(input.glucoseMeterLimit),
  };
}

function incomplete(detail: string): DomainProblem {
  return new DomainProblem(422, 'OUTREACH_SCREENING_INCOMPLETE', detail);
}

function outOfRange(detail: string): DomainProblem {
  return new DomainProblem(422, 'OUTREACH_SCREENING_OUT_OF_RANGE', detail);
}

function within(value: number | null, minimum: number, maximum: number): boolean {
  return value === null || (value >= minimum && value <= maximum);
}

/**
 * The pairs and plausible ranges 0118's and 0170's checks enforce, answered
 * in plain words before anything is written: 422 OUTREACH_SCREENING_INCOMPLETE
 * for a part that means nothing alone (one blood pressure number, a blood
 * sugar or cholesterol value without its unit, a blood sugar timing with no
 * value or meter limit) or a value with a meter limit, 422
 * OUTREACH_SCREENING_OUT_OF_RANGE for a typo. A part left incomplete that
 * still means something saves (the owner's decision of 17 December 2026: no
 * field left empty stops a save): a blood sugar value without its timing
 * (fasting or random), a meter limit without its timing or unit, "referred
 * to" while "referred" is unanswered. The entry ranges are typo guards only;
 * the website's FLAG and REFER TODAY prompts are never saved.
 * storedGlucoseLimitPossible: the save leaves the blood sugar's meter limit
 * out, so a timing alone may belong to a stored limit (checked again on the
 * merged screening).
 */
export function assertScreeningPlausible(fields: ScreeningFields,
  options: { storedGlucoseLimitPossible?: boolean } = {}): void {
  if ((fields.bpSystolic === null) !== (fields.bpDiastolic === null)) {
    throw incomplete('Enter both blood pressure numbers (systolic and diastolic), or leave both empty.');
  }
  if (fields.glucoseMeterLimit !== null) {
    if (fields.glucoseValue !== null) {
      throw incomplete('Enter the blood sugar value or choose "below" or "above the meter\'s range", not both.');
    }
  } else {
    if ((fields.glucoseValue === null) !== (fields.glucoseUnit === null)) {
      throw incomplete('Enter the blood sugar value with its unit (mmol/L or mg/dL), or leave both empty.');
    }
    if (fields.glucoseValue === null && fields.glucoseTiming !== null && !options.storedGlucoseLimitPossible) {
      throw incomplete('Enter the blood sugar value, or leave whether it was fasting or random empty.');
    }
  }
  if (fields.haemoglobinGDl !== null && fields.haemoglobinMeterLimit !== null) {
    throw incomplete('Enter the haemoglobin value or choose "below" or "above the meter\'s range", not both.');
  }
  if (fields.cholesterolMeterLimit !== null) {
    if (fields.cholesterolValue !== null) {
      throw incomplete('Enter the cholesterol value or choose "below" or "above the meter\'s range", not both.');
    }
  } else if ((fields.cholesterolValue === null) !== (fields.cholesterolUnit === null)) {
    throw incomplete('Enter the cholesterol value with its unit (mmol/L or mg/dL), or leave both empty.');
  }
  if (fields.referredTo !== null && fields.referred === false) {
    throw incomplete('"Referred" says no: change it, or leave "referred to" empty.');
  }
  if (!within(fields.bpSystolic, 50, 300)) {
    throw outOfRange('Check the blood pressure: systolic must be 50–300 mmHg.');
  }
  if (!within(fields.bpDiastolic, 20, 200)) {
    throw outOfRange('Check the blood pressure: diastolic must be 20–200 mmHg.');
  }
  if (fields.bpSystolic !== null && fields.bpDiastolic !== null && fields.bpDiastolic >= fields.bpSystolic) {
    throw outOfRange('Check the blood pressure: diastolic must be lower than systolic.');
  }
  if (!within(fields.pulseBpm, 20, 250)) throw outOfRange('Check the pulse: it must be 20–250 beats per minute.');
  if (!within(fields.temperatureC, 30, 45)) throw outOfRange('Check the temperature: it must be 30.0–45.0 °C.');
  if (!within(fields.weightKg, 0.5, 400)) throw outOfRange('Check the weight: it must be 0.5–400 kg.');
  if (!within(fields.heightCm, 30, 250)) throw outOfRange('Check the height: it must be 30–250 cm.');
  if (fields.glucoseUnit === 'mmol/L' && !within(fields.glucoseValue, 1, 40)) {
    throw outOfRange('Check the blood sugar: in mmol/L it must be 1.0–40.0.');
  }
  if (fields.glucoseUnit === 'mg/dL' && !within(fields.glucoseValue, 18, 720)) {
    throw outOfRange('Check the blood sugar: in mg/dL it must be 18–720.');
  }
  if (!within(fields.respiratoryRate, 4, 100)) {
    throw outOfRange('Check the breathing rate: it must be 4–100 breaths a minute.');
  }
  if (!within(fields.spo2Percent, 50, 100)) throw outOfRange('Check the oxygen level: it must be 50–100 %.');
  if (!within(fields.haemoglobinGDl, 2, 25)) throw outOfRange('Check the haemoglobin: it must be 2.0–25.0 g/dL.');
  if (!within(fields.pcvPercent, 6, 75)) throw outOfRange('Check the PCV: it must be 6–75 %.');
  if (fields.cholesterolUnit === 'mmol/L' && !within(fields.cholesterolValue, 1, 20)) {
    throw outOfRange('Check the cholesterol: in mmol/L it must be 1.0–20.0.');
  }
  if (fields.cholesterolUnit === 'mg/dL' && !within(fields.cholesterolValue, 39, 770)) {
    throw outOfRange('Check the cholesterol: in mg/dL it must be 39–770.');
  }
}

export function registrationScreening(row: ScreeningRow): RegistrationScreening {
  const medicines = Array.isArray(row.medicines_given) ? row.medicines_given as { name?: unknown; dose?: unknown }[] : [];
  return {
    caseId: row.registration_case_id,
    bpSystolic: row.bp_systolic === null ? null : Number(row.bp_systolic),
    bpDiastolic: row.bp_diastolic === null ? null : Number(row.bp_diastolic),
    pulseBpm: row.pulse_bpm === null ? null : Number(row.pulse_bpm),
    temperatureC: decimal(row.temperature_c),
    weightKg: decimal(row.weight_kg),
    heightCm: row.height_cm === null ? null : Number(row.height_cm),
    glucoseValue: decimal(row.glucose_value),
    glucoseUnit: row.glucose_unit,
    glucoseTiming: row.glucose_timing,
    malariaRdt: row.malaria_rdt,
    hearingLeft: row.hearing_left,
    hearingRight: row.hearing_right,
    mainComplaint: row.main_complaint,
    seenByClinician: row.seen_by_clinician,
    clinicianName: row.clinician_name,
    outcome: row.outcome,
    medicinesGiven: medicines.map((medicine) => ({ name: String(medicine.name ?? ''),
      dose: typeof medicine.dose === 'string' ? medicine.dose : null })),
    referred: row.referred,
    referredTo: row.referred_to,
    ...storedChecks(row),
    version: Number(row.version),
    recordedAt: new Date(row.recorded_at).toISOString(),
    recordedByMembershipId: row.recorded_by_membership_id,
    updatedAt: new Date(row.updated_at).toISOString(),
  };
}

/**
 * 0118's refusals as problems: a redacted registration (55000) is 409, a case
 * the trigger cannot find is 404, and any remaining check violation (23514 on
 * a registration_screenings_* constraint, or the medicines check) is 422.
 * Undefined for any other error.
 */
export function screeningRefusal(error: unknown): DomainProblem | undefined {
  if (typeof error !== 'object' || error === null) return undefined;
  const { code, message, constraint } = error as { code?: unknown; message?: unknown; constraint?: unknown };
  if (message === 'OUTREACH_REGISTRATION_REDACTED') {
    return new DomainProblem(409, 'OUTREACH_REGISTRATION_REDACTED',
      'This registration has been removed, so its screening cannot be saved.');
  }
  if (code === '23514' && message === 'OUTREACH_REGISTRATION_NOT_FOUND') {
    return new DomainProblem(404, 'OUTREACH_REGISTRATION_NOT_FOUND', 'The Outreach registration case was not found');
  }
  if (code === '23514' && message === 'OUTREACH_SCREENING_MEDICINES_INVALID') {
    return outOfRange('Check the medicines: list up to 10, each with a name of up to 100 characters and a dose of up to 200.');
  }
  if (code === '23514' && typeof constraint === 'string' && constraint.startsWith('registration_screenings_')) {
    return outOfRange('Check the screening values: one of them is outside the range that can be saved.');
  }
  return undefined;
}

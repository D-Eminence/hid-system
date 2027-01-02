import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import type { PoolClient } from 'pg';
import type { DataAccessContext } from '../common/request-context';
import { SaveRegistrationScreeningDto } from './dto/registration-screening.dto';
import { SaveRegistrationSensitiveTestsDto } from './dto/registration-sensitive-tests.dto';
import { CAMPAIGN_WRITERS_MAY_CORRECT, ENDED_CAMPAIGN_RULES, LATE_FIRST_VALUES_ACCEPTED, lockCampaignEnd,
  savedResultsKept, screeningAfterEnd, sensitiveTestAfterEnd, type EndedCampaignRules } from './ended-campaign';
import { OutreachService } from './outreach.service';
import { givenChecks, mergeScreening, normalizeScreening, type ScreeningFields,
  type ScreeningRow } from './registration-screening';
import { normalizeSensitiveTests, resultsOf, SENSITIVE_TESTS, type SensitiveTestRow } from './registration-sensitive-tests';
import { SensitiveTestsService } from './sensitive-tests.service';

// Results after a campaign's end (INTERFACE_CONTRACT §48.9). Synthetic identifiers and values only.
const ids = { facility: '123e4567-e89b-42d3-a456-426614174001', account: '123e4567-e89b-42d3-a456-426614174002',
  membership: '123e4567-e89b-42d3-a456-426614174003', case: '123e4567-e89b-42d3-a456-426614174004',
  campaign: '123e4567-e89b-42d3-a456-426614174005' };
const key = 'after-the-end-key-0001';
const VOLUNTEER = ['outreach.campaign.read', 'outreach.registration.read', 'outreach.registration.write',
  'outreach.sensitive-test.read', 'outreach.sensitive-test.write'];
const contextWith = (permissions: readonly string[]): DataAccessContext => ({ correlationId: 'correlation-12345678',
  facilityId: ids.facility, membershipId: ids.membership, purposeOfUse: 'direct-care',
  actor: { id: 'staff:test', subject: 'staff:test', accountId: ids.account, authenticationMethod: 'local', roles: [],
    permissions, facilityIds: [ids.facility], facilities: [], facility: { id: ids.facility,
      membershipId: ids.membership, organizationId: ids.facility, name: 'Test', roles: [], permissions, isPrimary: true } } });
const volunteer = contextWith(VOLUNTEER);
const corrector = contextWith([...VOLUNTEER, 'outreach.campaign.write']);
const on: EndedCampaignRules = { lateFirstValues: true, campaignWritersCorrect: true };
const noLate: EndedCampaignRules = { ...on, lateFirstValues: false };
const refusedFor = (field: string, detail = 'This campaign is closed, so the saved result was not changed.') =>
  expect.objectContaining({ status: 409, code: 'OUTREACH_CAMPAIGN_ENDED', message: detail,
    problemOptions: { details: { field } } });
const NOT_ADDED = 'This campaign is closed, so a new result cannot be added.';

const columns: Record<string, keyof ScreeningFields> = { bp_systolic: 'bpSystolic', bp_diastolic: 'bpDiastolic',
  pulse_bpm: 'pulseBpm', temperature_c: 'temperatureC', weight_kg: 'weightKg', height_cm: 'heightCm',
  glucose_value: 'glucoseValue', glucose_unit: 'glucoseUnit', glucose_timing: 'glucoseTiming',
  malaria_rdt: 'malariaRdt', hearing_left: 'hearingLeft', hearing_right: 'hearingRight',
  main_complaint: 'mainComplaint', seen_by_clinician: 'seenByClinician', clinician_name: 'clinicianName',
  outcome: 'outcome', medicines_given: 'medicinesGiven', referred: 'referred', referred_to: 'referredTo',
  respiratory_rate: 'respiratoryRate', spo2_percent: 'spo2Percent', haemoglobin_g_dl: 'haemoglobinGDl',
  haemoglobin_meter_limit: 'haemoglobinMeterLimit', pcv_percent: 'pcvPercent', urine_protein: 'urineProtein',
  urine_glucose: 'urineGlucose', cholesterol_value: 'cholesterolValue', cholesterol_unit: 'cholesterolUnit',
  cholesterol_meter_limit: 'cholesterolMeterLimit', glucose_meter_limit: 'glucoseMeterLimit' };
const NUMERIC = ['temperature_c', 'weight_kg', 'glucose_value', 'haemoglobin_g_dl', 'cholesterol_value'];
/** A row as PostgreSQL returns it: numeric columns as text with one decimal, a medicine's keys in jsonb's order. */
function rowOf(input: SaveRegistrationScreeningDto, version = 1): ScreeningRow {
  const fields = normalizeScreening(input);
  const row: Record<string, unknown> = { registration_case_id: ids.case, version: String(version),
    recorded_at: new Date('2026-12-30T09:00:00.000Z'), updated_at: new Date('2026-12-30T09:00:00.000Z'),
    recorded_by_membership_id: ids.membership, idempotency_key: 'another-key-000000001', request_sha256: 'f'.repeat(64) };
  for (const [column, field] of Object.entries(columns)) {
    row[column] = NUMERIC.includes(column) && fields[field] !== null ? Number(fields[field]).toFixed(1) : fields[field];
  }
  row.medicines_given = fields.medicinesGiven.map(({ name, dose }) => ({ dose, name }));
  return row as unknown as ScreeningRow;
}
const save = (stored: SaveRegistrationScreeningDto | undefined, body: SaveRegistrationScreeningDto, rules = on) => {
  const current = stored && rowOf(stored);
  return screeningAfterEnd('closed', mergeScreening(normalizeScreening(body), givenChecks(body), current), current, rules);
};

/** One saved value per field, and another one that would replace it. */
const VALUES: [keyof ScreeningFields, SaveRegistrationScreeningDto, SaveRegistrationScreeningDto][] = [
  ['bpSystolic', { bpSystolic: 120, bpDiastolic: 80 }, { bpSystolic: 121, bpDiastolic: 80 }],
  ['bpDiastolic', { bpSystolic: 120, bpDiastolic: 80 }, { bpSystolic: 120, bpDiastolic: 81 }],
  ['pulseBpm', { pulseBpm: 72 }, { pulseBpm: 73 }],
  ['temperatureC', { temperatureC: 37 }, { temperatureC: 37.1 }],
  ['weightKg', { weightKg: 70.5 }, { weightKg: 70 }],
  ['heightCm', { heightCm: 160 }, { heightCm: 161 }],
  ['glucoseValue', { glucoseValue: 5.6, glucoseUnit: 'mmol/L' }, { glucoseValue: 5.7, glucoseUnit: 'mmol/L' }],
  ['glucoseUnit', { glucoseValue: 20, glucoseUnit: 'mmol/L' }, { glucoseValue: 20, glucoseUnit: 'mg/dL' }],
  ['glucoseTiming', { glucoseValue: 5, glucoseUnit: 'mmol/L', glucoseTiming: 'fasting' },
    { glucoseValue: 5, glucoseUnit: 'mmol/L', glucoseTiming: 'random' }],
  ['malariaRdt', { malariaRdt: 'negative' }, { malariaRdt: 'positive' }],
  ['hearingLeft', { hearingLeft: 'pass' }, { hearingLeft: 'refer' }],
  ['hearingRight', { hearingRight: 'refer' }, { hearingRight: 'pass' }],
  ['mainComplaint', { mainComplaint: 'Headache' }, { mainComplaint: 'Fever' }],
  ['outcome', { outcome: 'Rest' }, { outcome: 'Fluids and rest' }],
  ['respiratoryRate', { respiratoryRate: 18 }, { respiratoryRate: 19 }],
  ['spo2Percent', { spo2Percent: 98 }, { spo2Percent: 97 }],
  ['haemoglobinGDl', { haemoglobinGDl: 12 }, { haemoglobinGDl: 12.1 }],
  ['haemoglobinMeterLimit', { haemoglobinMeterLimit: 'below' }, { haemoglobinMeterLimit: 'above' }],
  ['pcvPercent', { pcvPercent: 36 }, { pcvPercent: 37 }],
  ['urineProtein', { urineProtein: 'trace' }, { urineProtein: 'plus1' }],
  ['urineGlucose', { urineGlucose: 'negative' }, { urineGlucose: 'plus1' }],
  ['cholesterolValue', { cholesterolValue: 5, cholesterolUnit: 'mmol/L' }, { cholesterolValue: 6, cholesterolUnit: 'mmol/L' }],
  ['cholesterolUnit', { cholesterolMeterLimit: 'above', cholesterolUnit: 'mmol/L' },
    { cholesterolMeterLimit: 'above', cholesterolUnit: 'mg/dL' }],
  ['cholesterolMeterLimit', { cholesterolMeterLimit: 'above' }, { cholesterolMeterLimit: 'below' }],
  ['glucoseMeterLimit', { glucoseMeterLimit: 'above' }, { glucoseMeterLimit: 'below' }],
];

describe('Health checks after a campaign\'s end', () => {
  const follow = ['seenByClinician', 'clinicianName', 'referred', 'referredTo', 'medicinesGiven'];

  it('has every field in this table: a value, a follow-up or the medicines', () => {
    expect([...VALUES.map(([field]) => field), ...follow].sort()).toEqual(Object.keys(normalizeScreening({})).sort());
  });

  it.each(VALUES)('%s: the same value changes nothing, another one or an empty one is refused', (field, stored, other) => {
    for (const rules of [on, noLate]) {
      expect(save(stored, stored, rules)).toEqual({ changed: false, fields: normalizeScreening(stored) });
      expect(() => save(stored, other, rules)).toThrow(refusedFor(field));
      // Explicitly empty, with what depends on it emptied too.
      const first = Object.keys(stored)[0] as keyof ScreeningFields;
      expect(() => save(stored, Object.fromEntries(Object.keys(stored).map((name) => [name, null])), rules))
        .toThrow(refusedFor(first === 'cholesterolMeterLimit' && field === 'cholesterolUnit' ? 'cholesterolUnit' : first));
    }
  });

  it.each(VALUES)('%s: a value nobody has saved is added with the constant on, and refused with it off', (_field, value) => {
    const added = save({ referred: true }, { referred: true, ...value });
    expect(added.changed).toBe(true);
    expect(added.fields).toEqual({ ...normalizeScreening(value), referred: true });
    expect(() => save({ referred: true }, { referred: true, ...value }, noLate))
      .toThrow(expect.objectContaining({ code: 'OUTREACH_CAMPAIGN_ENDED', message: NOT_ADDED }));
    expect(save(undefined, value)).toEqual({ changed: true, fields: normalizeScreening(value) });
    expect(() => save(undefined, value, noLate))
      .toThrow(expect.objectContaining({ code: 'OUTREACH_CAMPAIGN_ENDED', message: NOT_ADDED }));
  });

  /** The checks that have "not done", with every value each can become. */
  const NOT_DONE: [keyof ScreeningFields, string[]][] = [['malariaRdt', ['positive', 'negative']], ['hearingLeft', ['pass', 'refer']],
    ['hearingRight', ['pass', 'refer']], ['urineProtein', ['negative', 'trace', 'plus1', 'plus2', 'plus3', 'plus4']],
    ['urineGlucose', ['negative', 'trace', 'plus1', 'plus2', 'plus3', 'plus4']]];

  it.each(NOT_DONE)('%s: "not done" gives way to a value with the constant on; never the other way, and it is not emptied', (field, values) => {
    const with_ = (value: string | null) => ({ pulseBpm: 72, [field]: value }) as SaveRegistrationScreeningDto;
    for (const value of values) {
      expect(save(with_('not_done'), { ...with_(value), referred: true, weightKg: 70 }))
        .toEqual({ changed: true, fields: { ...normalizeScreening(with_(value)), referred: true, weightKg: 70 } });
      expect(() => save(with_('not_done'), with_(value), noLate)).toThrow(refusedFor(field, NOT_ADDED));
      for (const rules of [on, noLate]) expect(() => save(with_(value), with_('not_done'), rules)).toThrow(refusedFor(field));
    }
    for (const rules of [on, noLate]) {
      expect(save(with_('not_done'), with_('not_done'), rules).changed).toBe(false);
      expect(() => save(with_('not_done'), with_(null), rules)).toThrow(refusedFor(field));
    }
    // "Not done" where nothing is saved is a value nobody has saved yet.
    expect(save(with_(null), with_('not_done')).changed).toBe(true);
  });

  it('reads "not_done" as an answer only where a check has it: typed as a text it is a saved text', () => {
    for (const field of ['mainComplaint', 'outcome'] as const) {
      expect(() => save({ [field]: 'not_done' }, { [field]: 'Fever' })).toThrow(refusedFor(field));
    }
  });

  it('keeps a 0170 check the body leaves out, and refuses a 0118 field left out, which would empty it', () => {
    const stored = { pulseBpm: 72, respiratoryRate: 18, haemoglobinGDl: 12, cholesterolValue: 5, cholesterolUnit: 'mmol/L' as const };
    expect(save(stored, { pulseBpm: 72 })).toMatchObject({ changed: false, fields: { respiratoryRate: 18, haemoglobinGDl: 12 } });
    expect(() => save(stored, { respiratoryRate: 18 })).toThrow(refusedFor('pulseBpm'));
    // An older page re-saves a stored blood sugar limit it does not know.
    expect(save({ glucoseMeterLimit: 'above', glucoseTiming: 'random' }, { glucoseTiming: 'random' }).changed).toBe(false);
  });

  it('refuses a reading over its meter limit, and the limit over the reading', () => {
    expect(() => save({ glucoseMeterLimit: 'above' }, { glucoseValue: 30, glucoseUnit: 'mmol/L' })).toThrow(refusedFor('glucoseMeterLimit'));
    expect(() => save({ glucoseValue: 30, glucoseUnit: 'mmol/L' }, { glucoseMeterLimit: 'above', glucoseUnit: 'mmol/L' }))
      .toThrow(refusedFor('glucoseValue'));
    expect(() => save({ haemoglobinGDl: 3 }, { haemoglobinMeterLimit: 'below' })).toThrow(refusedFor('haemoglobinGDl'));
    expect(() => save({ cholesterolMeterLimit: 'above' }, { cholesterolValue: 9, cholesterolUnit: 'mmol/L' }))
      .toThrow(refusedFor('cholesterolMeterLimit'));
  });

  it('leaves the row as it is for a unit the page sends by itself beside a limit, when nothing may be added', () => {
    const body = { cholesterolMeterLimit: 'above' as const, cholesterolUnit: 'mmol/L' as const };
    expect(save({ cholesterolMeterLimit: 'above' }, body, noLate)).toMatchObject({ changed: false, fields: { cholesterolUnit: null } });
    expect(save({ cholesterolMeterLimit: 'above' }, body)).toMatchObject({ changed: true, fields: { cholesterolUnit: 'mmol/L' } });
  });

  it.each([on, noLate])('takes the follow-up whatever the constant says, and never lets go of it (%j)', (rules) => {
    expect(save({ pulseBpm: 72 }, { pulseBpm: 72, referred: true, referredTo: 'Clinic A', seenByClinician: true,
      clinicianName: 'Nurse Ada' }, rules)).toMatchObject({ changed: true, fields: { pulseBpm: 72, referred: true,
      referredTo: 'Clinic A', seenByClinician: true, clinicianName: 'Nurse Ada' } });
    expect(save(undefined, { referred: true, referredTo: 'Clinic A' }, rules).changed).toBe(true);
    expect(save({ referred: false, seenByClinician: false }, { referred: true, seenByClinician: true }, rules).fields)
      .toMatchObject({ referred: true, seenByClinician: true });
    expect(save({ referred: true, referredTo: 'Clinic A' }, { referred: true, referredTo: ' Clinic  B ' }, rules).fields.referredTo)
      .toBe('Clinic B');
    const stored = { referred: true, referredTo: 'Clinic A', seenByClinician: true, clinicianName: 'Nurse Ada' };
    expect(() => save(stored, { ...stored, seenByClinician: false }, rules)).toThrow(refusedFor('seenByClinician'));
    expect(() => save(stored, { ...stored, seenByClinician: null }, rules)).toThrow(refusedFor('seenByClinician'));
    expect(() => save(stored, { ...stored, clinicianName: null }, rules)).toThrow(refusedFor('clinicianName'));
    expect(() => save(stored, { ...stored, referredTo: null }, rules)).toThrow(refusedFor('referredTo'));
    expect(() => save(stored, { ...stored, referred: false, referredTo: null }, rules)).toThrow(refusedFor('referred'));
    expect(() => save({ referred: false }, { referred: null }, rules)).toThrow(refusedFor('referred'));
  });

  it('compares medicines by name and dose, in any order; one more or a missing dose may be added', () => {
    const a = { name: 'Paracetamol', dose: '500 mg' };
    const b = { name: 'ORS', dose: null };
    const stored = { medicinesGiven: [a, b] };
    expect(save(stored, { medicinesGiven: [b, a] }, noLate).changed).toBe(false);
    expect(save(stored, { medicinesGiven: [{ name: 'Zinc' }, b, a] }).fields.medicinesGiven)
      .toEqual([a, b, { name: 'Zinc', dose: null }]);
    expect(save(stored, { medicinesGiven: [a, { name: 'ORS', dose: '1 sachet' }] }).fields.medicinesGiven)
      .toEqual([a, { name: 'ORS', dose: '1 sachet' }]);
    // The one listed as it was keeps its empty dose; the other is one more medicine.
    expect(save(stored, { medicinesGiven: [{ name: 'ORS', dose: '1 sachet' }, a, b] }).fields.medicinesGiven)
      .toEqual([a, b, { name: 'ORS', dose: '1 sachet' }]);
    for (const medicinesGiven of [[a], [], null, [{ name: 'Paracetamol' }, b], [{ ...a, dose: '1 g' }, b], [{ ...a, name: 'Ibuprofen' }, b]]) {
      expect(() => save(stored, { medicinesGiven })).toThrow(refusedFor('medicinesGiven'));
    }
    expect(() => save(stored, { medicinesGiven: [a, b, { name: 'Zinc' }] }, noLate)).toThrow(refusedFor('medicinesGiven', NOT_ADDED));
  });

  describe('"Outcome or advice": something added to the saved text is not a change of it', () => {
    // As the website offers and writes them, the minus sign (U+2212) included.
    const GROUPS = ['A+', 'A\u2212', 'B+', 'B\u2212', 'AB+', 'AB\u2212', 'O+', 'O\u2212', 'Not known'];
    const advice = 'To hospital today';
    const late = { bpSystolic: 200, bpDiastolic: 125, referred: true, referredTo: 'Clinic A' };
    /** A save through the route's own DTO, as it reaches the service. */
    const send = (stored: string, sent: string) =>
      save({ outcome: stored }, plainToInstance(SaveRegistrationScreeningDto, { ...late, outcome: sent }));

    it.each(GROUPS)('blood group %s: advice after it, and the blood group before saved advice, with the rest of the save', (group) => {
      const both = `Blood group: ${group}. ${advice}`;
      for (const stored of [`Blood group: ${group}.`, advice]) {
        expect(send(stored, both)).toEqual({ changed: true, fields: { ...normalizeScreening(late), outcome: both } });
        expect(() => save({ outcome: stored }, { outcome: both }, noLate)).toThrow(refusedFor('outcome', NOT_ADDED));
      }
      expect(send(both, `${both} Seen again`).fields.outcome).toBe(`${both} Seen again`);
      expect(send('Genotype: AS.', `Genotype: AS. Blood group: ${group}.`).fields.outcome).toBe(`Genotype: AS. Blood group: ${group}.`);
    });

    it.each(['Blood group O+', 'Blood group is O+. Rest', 'Bloodgroup: O+', 'Blood type: O+', 'Blood group (ABO): O+', 'Group O+',
      'Rest. group ab \u2212', 'Group: o positive'])('refuses a blood group before a text that has one typed by hand: %s', (has) => {
      expect(() => send(has, `Blood group: A+. ${has}`)).toThrow(refusedFor('outcome'));
    });

    it.each(['Join the support group on Monday', 'Group session B at 10', 'To hospital today'])('accepts a blood group before "%s"', (text) => {
      expect(send(text, `Blood group: A+. ${text}`).fields.outcome).toBe(`Blood group: A+. ${text}`);
    });

    it('refuses another blood group, also "Not known" over one, and accepts one over "Not known"', () => {
      for (const before of GROUPS) {
        for (const after of GROUPS.filter((group) => group !== before)) {
          for (const more of ['', ` ${advice}`]) {
            const saves = [() => send(`Blood group: ${before}.${more}`, `Blood group: ${after}.${more}`),
              () => send(`Blood group: ${before}.`, `Blood group: ${after}. ${advice}`)];
            for (const attempt of saves) {
              if (before === 'Not known') expect(attempt().fields.outcome).toMatch(new RegExp(`^Blood group: ${after.replace('+', '\\+')}\\.`));
              else expect(attempt).toThrow(refusedFor('outcome'));
            }
          }
        }
        for (const has of [`Blood group: ${before}. Rest`, `Genotype: AS. Blood group: ${before}.`, `Rest. blood group: ${before}`]) {
          expect(() => send(has, `Blood group: O+. ${has}`)).toThrow(refusedFor('outcome'));
        }
      }
    });

    it.each([
      ['a full stop directly after it', advice, `${advice}. Rest`],
      ['a comma directly after it', advice, `${advice}, by car`],
      ['a semicolon directly after it', advice, `${advice}; rest`],
      ['the blood group before it and more after it', advice, `Blood group: O+. ${advice} Rest`],
      ['both, with a full stop', advice, `Blood group: O+. ${advice}. Rest`],
      ['a blood group over "Not known", and more', `Blood group: Not known. ${advice}`, `Blood group: O+. ${advice}, by car`],
      ['a blood group after an old genotype', `Genotype: AS. ${advice}`, `Genotype: AS. Blood group: O+. ${advice}`],
      ['the same, with more after a full stop', `Genotype: AS. ${advice}`, `Genotype: AS. Blood group: AB\u2212. ${advice}. Rest`],
      ['a blood group over "Not known" after an old genotype', 'Genotype: Not known. Blood group: Not known.', 'Genotype: Not known. Blood group: B+.'],
    ])('accepts %s', (_what, stored, sent) => {
      expect(send(stored, sent)).toEqual({ changed: true, fields: { ...normalizeScreening(late), outcome: sent } });
      expect(() => save({ outcome: stored }, { outcome: sent }, noLate)).toThrow(refusedFor('outcome', NOT_ADDED));
    });

    it.each([
      ['another genotype', `Genotype: AS. ${advice}`, `Genotype: AA. Blood group: O+. ${advice}`],
      ['the genotype left out', `Genotype: AS. ${advice}`, `Blood group: O+. ${advice}`],
      ['a genotype put before it', advice, `Genotype: AS. Blood group: O+. ${advice}`],
      ['the blood group before the genotype', `Genotype: AS. ${advice}`, `Blood group: O+. Genotype: AS. ${advice}`],
      ['a blood group over "Not known" with one typed by hand', 'Blood group: Not known. Group O+', 'Blood group: A+. Group O+'],
      ['two blood groups in one save', advice, `Blood group: O+. ${advice} Blood group: A+.`],
      ['two over "Not known"', 'Blood group: Not known.', 'Blood group: O+. Blood group: Not known.'],
      ['a blood group over "Not known" and other words', `Blood group: Not known. ${advice}`, 'Blood group: O+. To hospital'],
      ['a colon directly after it', advice, `${advice}: no`],
      ['only a full stop after it', advice, `${advice}.`],
      ['a full stop and no space', advice, `${advice}.Rest`],
    ])('refuses %s', (_what, stored, sent) => {
      expect(() => send(stored, sent)).toThrow(refusedFor('outcome'));
    });

    it.each([['shorter', 'To hospital'], ['emptied', ''], ['another word in it', 'To the hospital today'],
      ['a longer word at its end', 'To hospital todays'],
      ['other letters', 'to hospital today. Rest'], ['a word before it', 'Now To hospital today'],
      ['no blood group the website offers', 'Blood group: C+. To hospital today'],
      ['a blood group in other letters', 'blood group: o+. To hospital today'],
      ['a blood group without its full stop', 'Blood group: O+ To hospital today'],
      ['a blood group in place of it', 'Blood group: O+.'],
      ['a blood group before a changed text', 'Blood group: O+. To hospital'],
      ['a blood group after a genotype before it', 'Genotype: AS. Blood group: O+. To hospital today']])('refuses %s', (_what, sent) => {
      expect(() => send(advice, sent)).toThrow(refusedFor('outcome'));
      expect(() => save({ outcome: advice }, { outcome: sent }, noLate)).toThrow(refusedFor('outcome'));
    });

    it('compares and stores the text with its spaces and line breaks made one, as the route does', () => {
      const tidied = `${advice} Rest and fluids`;
      expect(send(advice, `  To  hospital\ntoday \n Rest  and fluids `).fields.outcome).toBe(tidied);
      expect(send(advice, `  To  hospital\ntoday  `)).toMatchObject({ fields: { outcome: advice, bpSystolic: 200 } });
      expect(save({ outcome: advice }, plainToInstance(SaveRegistrationScreeningDto, { outcome: ` ${advice}\n` })).changed).toBe(false);
      // A row from before the route tidied its texts.
      const row = { ...rowOf({}), outcome: 'To  hospital today ' };
      expect(screeningAfterEnd('closed', normalizeScreening({ outcome: tidied }), row, on).fields.outcome).toBe(tidied);
      expect(screeningAfterEnd('closed', normalizeScreening({ outcome: `Blood group: O+. ${advice}` }), row, on).fields.outcome)
        .toBe(`Blood group: O+. ${advice}`);
    });

    it('takes the whole 500 characters, and refuses a saved text cut to make room', async () => {
      const group = 'Blood group: AB+. ';
      const stored = 'x'.repeat(500 - group.length);
      const full = plainToInstance(SaveRegistrationScreeningDto, { outcome: group + stored });
      expect(await validate(full)).toEqual([]);
      expect(save({ outcome: stored }, full).fields.outcome).toBe(group + stored);
      expect(await validate(plainToInstance(SaveRegistrationScreeningDto, { outcome: `${group}${stored}x` }))).toHaveLength(1);
      expect(() => send('x'.repeat(500), (group + 'x'.repeat(500)).slice(0, 500))).toThrow(refusedFor('outcome'));
    });

    it('is only for this text: more words after a saved main complaint are a change', () => {
      expect(() => save({ mainComplaint: 'Headache' }, { mainComplaint: 'Headache and fever' })).toThrow(refusedFor('mainComplaint'));
    });

    it('still refuses the whole save when another field is changed', () => {
      expect(() => save({ outcome: 'Blood group: O+.', pulseBpm: 72 }, { outcome: `Blood group: O+. ${advice}`, pulseBpm: 73 }))
        .toThrow(refusedFor('pulseBpm'));
    });
  });

  it('refuses the whole save for one refused field, and says "ended" when only the end date has passed', () => {
    const merged = normalizeScreening({ pulseBpm: 73, referred: true });
    expect(() => screeningAfterEnd('past-end', merged, rowOf({ pulseBpm: 72 }), on))
      .toThrow(refusedFor('pulseBpm', 'This campaign has ended, so the saved result was not changed.'));
  });
});

const consent = { consented: true, consentMethod: 'self' as const, consentNoticeVersion: 'sensitive-notice-2026-12-17' };
const reactive = { test: 'hiv' as const, result: 'reactive' as const, ...consent, hivPretestCounselled: true, testerName: 'Bisi Tester' };
function testRow(entry: SaveRegistrationSensitiveTestsDto['tests'][number], setVersion = 1, version = 1): SensitiveTestRow {
  const fields = normalizeSensitiveTests([entry])[0]!;
  return { registration_case_id: ids.case, test: fields.test, result: fields.result, consented: fields.consented,
    consent_method: fields.consentMethod, guardian_name: fields.guardianName, consent_notice_version: fields.consentNoticeVersion,
    hiv_pretest_counselled: fields.hivPretestCounselled, repeated_after_invalid: fields.repeatedAfterInvalid,
    result_given_in_person: fields.resultGivenInPerson, posttest_counselled: fields.posttestCounselled,
    referred_to: fields.referredTo, tester_name: fields.testerName, counsellor_name: fields.counsellorName,
    tester_trained: fields.testerTrained, version, set_version: setVersion, recorded_at: new Date('2026-12-30T09:00:00.000Z'),
    recorded_by_membership_id: ids.membership, updated_by_membership_id: ids.membership,
    updated_at: new Date('2026-12-30T09:00:00.000Z'),
    idempotency_key: 'another-key-000000001', request_sha256: 'f'.repeat(64) };
}
type Entry = SaveRegistrationSensitiveTestsDto['tests'][number];
const saveTest = (stored: Entry | undefined, body: Entry, rules = on, version = 1) =>
  sensitiveTestAfterEnd('closed', body, normalizeSensitiveTests([body])[0]!, stored && testRow(stored, version, version), rules);
const testRefused = (test: string, field: string, message = 'This campaign is closed, so the saved result was not changed.') =>
  expect.objectContaining({ status: 409, code: 'OUTREACH_CAMPAIGN_ENDED', message, problemOptions: { details: { test, field } } });

describe('Sensitive tests after a campaign\'s end', () => {
  it.each(SENSITIVE_TESTS.map((test) => [test]))('%s: a first result with the constant on, refused with it off', (test) => {
    const body = { test, result: 'not_done' as const };
    expect(saveTest(undefined, body)).toEqual(normalizeSensitiveTests([body])[0]);
    expect(() => saveTest(undefined, body, noLate)).toThrow(testRefused(test, 'result', NOT_ADDED));
  });

  /** Every result of every test, against every other one, as stored and as sent. */
  const pairs = SENSITIVE_TESTS.flatMap((test) => resultsOf(test).flatMap((before) => resultsOf(test)
    .filter((after) => after !== before).map((after) => [test, before, after] as const)));
  /** What a "not done" or "invalid" nobody has changed (row version 1) may become. */
  const givesWay = (before: string, after: string) => before === 'not_done' || (before === 'invalid' && after !== 'not_done');

  it.each(pairs)('%s: %s to %s', (test, before, after) => {
    const stored = { test, result: before, testerName: 'Ada Desk' };
    const sent = { test, result: after, testerName: 'Bisi Tester' };
    if (givesWay(before, after)) {
      expect(saveTest(stored, sent)).toEqual(normalizeSensitiveTests([sent])[0]);
      expect(() => saveTest(stored, sent, noLate)).toThrow(testRefused(test, 'result', NOT_ADDED));
    } else {
      for (const rules of [on, noLate]) expect(() => saveTest(stored, sent, rules)).toThrow(testRefused(test, 'result'));
    }
    // Changed before, for example a result withdrawn as "not done": it stays.
    for (const rules of [on, noLate]) {
      for (const version of [2, 7]) expect(() => saveTest(stored, sent, rules, version)).toThrow(testRefused(test, 'result'));
    }
    expect(saveTest(stored, stored, on, 2)).toEqual(normalizeSensitiveTests([stored])[0]);
  });

  it('takes the whole entry over an unchanged "not done" or "invalid" as a first save, nothing of the old one kept', () => {
    const desk = { test: 'hiv' as const, consented: true, consentMethod: 'guardian' as const, guardianName: 'Mama Ada',
      consentNoticeVersion: 'sensitive-notice-2026-11-01', hivPretestCounselled: true, testerName: 'Ada Desk', testerTrained: true,
      counsellorName: 'Ada Desk', referredTo: 'Clinic A', resultGivenInPerson: true, posttestCounselled: true };
    for (const result of ['not_done', 'invalid'] as const) {
      for (const sent of [{ ...reactive, repeatedAfterInvalid: true }, { test: 'hiv' as const, result: 'reactive' as const }]) {
        expect(saveTest({ ...desk, result }, sent)).toEqual(normalizeSensitiveTests([sent])[0]);
      }
      // The same "not done" or "invalid" with another tester is no late result: the saved tester stays.
      expect(() => saveTest({ ...desk, result }, { ...desk, result, testerName: 'Bisi Tester' })).toThrow(testRefused('hiv', 'testerName'));
    }
  });

  it('reads the row version as PostgreSQL may return it, as a text', () => {
    const row = { ...testRow({ test: 'hiv', result: 'not_done' }), version: '1' };
    const [sent] = normalizeSensitiveTests([reactive]);
    expect(sensitiveTestAfterEnd('closed', reactive, sent!, row, on)).toEqual(sent);
    expect(() => sensitiveTestAfterEnd('closed', reactive, sent!, { ...row, version: '2' }, on)).toThrow(testRefused('hiv', 'result'));
  });

  it.each([on, noLate])('takes the follow-up and its corrections, and never lets go of it (%j)', (rules) => {
    const followed = { ...reactive, resultGivenInPerson: true, posttestCounselled: true, referredTo: 'Clinic A', counsellorName: 'Ada' };
    expect(saveTest(reactive, followed, rules)).toMatchObject({ resultGivenInPerson: true, posttestCounselled: true, referredTo: 'Clinic A', counsellorName: 'Ada' });
    expect(saveTest({ ...reactive, posttestCounselled: false }, { ...reactive, posttestCounselled: true }, rules).posttestCounselled).toBe(true);
    expect(saveTest(followed, { ...followed, referredTo: 'Clinic B', counsellorName: 'Bisi' }, rules)).toMatchObject({ referredTo: 'Clinic B', counsellorName: 'Bisi' });
    for (const [field, value] of [['resultGivenInPerson', false], ['resultGivenInPerson', null], ['posttestCounselled', false],
      ['posttestCounselled', null], ['referredTo', null], ['counsellorName', null]] as const) {
      expect(() => saveTest(followed, { ...followed, [field]: value }, rules)).toThrow(testRefused('hiv', field));
    }
  });

  it.each([on, noLate])('fills in an empty detail of the saved result, and refuses changing or emptying a saved one (%j)', (rules) => {
    const bare = { test: 'hiv' as const, result: 'reactive' as const };
    const full = { ...bare, ...consent, consentMethod: 'guardian' as const, guardianName: 'Mama Ada', hivPretestCounselled: true,
      repeatedAfterInvalid: true, testerName: 'Bisi', testerTrained: true };
    expect(saveTest(bare, full, rules)).toMatchObject(full);
    for (const change of [{ consented: false }, { consentMethod: 'self' as const }, { guardianName: null }, { guardianName: 'Baba Ada' },
      { consentNoticeVersion: 'sensitive-notice-2027-01-01' }, { hivPretestCounselled: false }, { repeatedAfterInvalid: false },
      { testerName: 'Ada' }, { testerTrained: false }]) {
      expect(() => saveTest(full, { ...full, ...change }, rules)).toThrow(testRefused('hiv', Object.keys(change)[0]!));
    }
    // Left out is not emptied; and a tick nobody made is the same as "no".
    expect(saveTest(full, bare, rules)).toMatchObject(full);
    expect(saveTest(bare, { ...bare, consented: false, hivPretestCounselled: false, resultGivenInPerson: false }, rules))
      .toEqual(normalizeSensitiveTests([bare])[0]);
  });

  it('reads an empty text in a request as emptied, not as left out', async () => {
    const body = plainToInstance(SaveRegistrationSensitiveTestsDto, { tests: [{ ...reactive, referredTo: '  ' }] });
    expect(await validate(body)).toEqual([]);
    expect(body.tests[0]?.referredTo).toBeNull();
    expect(() => saveTest({ ...reactive, referredTo: 'Clinic A' }, body.tests[0]!)).toThrow(testRefused('hiv', 'referredTo'));
  });
});

describe('The campaign lock', () => {
  const client = (rows: unknown[]) => ({ query: jest.fn(async (_sql: string, _values: unknown[]) => ({ rows })) });
  const lock = (fake: { query: jest.Mock }, campaign: string | null = ids.campaign) =>
    lockCampaignEnd(fake as unknown as PoolClient, campaign, volunteer);

  it('asks nothing for a registration without a campaign: it has no end', async () => {
    const fake = client([]);
    await expect(lock(fake, null)).resolves.toBeNull();
    expect(fake.query).not.toHaveBeenCalled();
  });

  it('locks the campaign FOR SHARE and judges the end date by the database\'s clock after the lock', async () => {
    const fake = client([{ status: 'active', past_end: false }]);
    await expect(lock(fake)).resolves.toBeNull();
    const [sql, values] = fake.query.mock.calls[0]!;
    expect(sql).toMatch(/materialized[\s\S]*for share of campaign\)[\s\S]*clock_timestamp\(\)[\s\S]*from locked/);
    expect(values).toEqual([ids.campaign, ids.facility]);
  });

  it.each([['closed', false, 'closed'], ['closed', true, 'closed'], ['active', true, 'past-end'], ['planned', true, 'past-end'],
    ['planned', false, null]])('status %s with its end passed %s reads %s', async (status, pastEnd, expected) => {
    await expect(lock(client([{ status, past_end: pastEnd }]))).resolves.toBe(expected);
  });

  it('refuses when the lock finds no row: never read as still running', async () => {
    await expect(lock(client([]))).rejects.toMatchObject({ status: 403, code: 'OUTREACH_CAMPAIGN_ACCESS_DENIED' });
  });
});

describe('Who may still correct', () => {
  it('has both constants on in this build', () => {
    expect([LATE_FIRST_VALUES_ACCEPTED, CAMPAIGN_WRITERS_MAY_CORRECT]).toEqual([true, true]);
    expect(ENDED_CAMPAIGN_RULES).toEqual(on);
  });

  it('is decided by outreach.campaign.write, never by a role, and only after the end', () => {
    expect(savedResultsKept('closed', volunteer, on)).toBe(true);
    expect(savedResultsKept('past-end', volunteer, on)).toBe(true);
    expect(savedResultsKept('closed', corrector, on)).toBe(false);
    expect(savedResultsKept('closed', corrector, { ...on, campaignWritersCorrect: false })).toBe(true);
    expect(savedResultsKept(null, volunteer, on)).toBe(false);
    expect(savedResultsKept(null, corrector, { ...on, campaignWritersCorrect: false })).toBe(false);
  });
});

describe('The two save routes after a campaign\'s end', () => {
  const audit = { recordWithClient: jest.fn() };
  beforeEach(() => jest.clearAllMocks());
  /** The service on a fake client that answers by what a statement reads. */
  function services(state: { campaign?: { status: string; past_end: boolean }; checks?: ScreeningRow; tests?: SensitiveTestRow[] },
    rules?: EndedCampaignRules) {
    const query = jest.fn(async (sql: string, _values?: unknown[]) => {
      if (/^(insert into|update) outreach.registration_screenings/.test(sql)) return { rows: [state.checks ?? rowOf({})] };
      if (/^(insert into|update) outreach.registration_sensitive_tests/.test(sql)) return { rows: [testRow(reactive, 2)] };
      if (sql.includes('outreach.campaigns')) return { rows: state.campaign ? [state.campaign] : [] };
      if (sql.includes('outreach.registration_cases')) return { rows: [{ id: ids.case, sex: 'female', campaign_id: ids.campaign }] };
      if (sql.includes('sensitive_tests_enabled')) return { rows: [{ enabled: [...SENSITIVE_TESTS] }] };
      if (sql.includes('registration_screenings')) return { rows: state.checks ? [state.checks] : [] };
      return { rows: state.tests ?? [] };
    });
    const database = { withTransaction: async (_context: unknown, operation: (client: unknown) => unknown) => operation({ query }) };
    class Outreach extends OutreachService { protected override readonly endedCampaignRules = rules ?? ENDED_CAMPAIGN_RULES; }
    class Sensitive extends SensitiveTestsService { protected override readonly endedCampaignRules = rules ?? ENDED_CAMPAIGN_RULES; }
    return { query, outreach: new Outreach(database as never, audit as never, {} as never),
      sensitive: new Sensitive(database as never, audit as never),
      writes: () => query.mock.calls.filter(([sql]) => /^(insert|update)/.test(sql)).length };
  }
  const closed = { status: 'closed', past_end: false };
  const running = { status: 'active', past_end: false };

  it('locks the campaign before it writes, and in a running campaign writes what the body says', async () => {
    const { outreach, query } = services({ campaign: running, checks: rowOf({ pulseBpm: 72, weightKg: 70 }) });
    await outreach.saveScreening(ids.case, { pulseBpm: 90 }, 1, key, volunteer);
    const statements = query.mock.calls.map(([sql]) => String(sql));
    const lock = statements.findIndex((sql) => sql.includes('for share of campaign'));
    const update = statements.findIndex((sql) => sql.startsWith('update outreach.registration_screenings'));
    expect(lock).toBeGreaterThan(-1);
    expect(update).toBeGreaterThan(lock);
    expect(query.mock.calls[update]?.[1]?.slice(3, 6)).toEqual([90, null, null]);
  });

  it('refuses a volunteer\'s change with nothing written or audited; a corrector\'s is saved as before', async () => {
    const state = { campaign: closed, checks: rowOf({ pulseBpm: 72 }), tests: [testRow(reactive)] };
    const { outreach, sensitive, writes } = services(state);
    await expect(outreach.saveScreening(ids.case, { pulseBpm: 90 }, 1, key, volunteer))
      .rejects.toMatchObject({ status: 409, code: 'OUTREACH_CAMPAIGN_ENDED' });
    // The first entry alone could be saved: one refused entry refuses them all.
    await expect(sensitive.save(ids.case, { tests: [{ test: 'hbsag', result: 'non_reactive' }, { ...reactive, result: 'non_reactive' }] },
      1, key, volunteer)).rejects.toMatchObject({ status: 409, code: 'OUTREACH_CAMPAIGN_ENDED' });
    expect(writes()).toBe(0);
    expect(audit.recordWithClient).not.toHaveBeenCalled();
    await expect(outreach.saveScreening(ids.case, { pulseBpm: 90 }, 1, key, corrector)).resolves.toMatchObject({ status: 200 });
    await expect(sensitive.save(ids.case, { tests: [{ ...reactive, result: 'non_reactive' }] }, 1, key, corrector))
      .resolves.toMatchObject({ status: 200 });
    expect(writes()).toBe(2);
    expect(audit.recordWithClient).toHaveBeenCalledTimes(2);
  });

  it('writes a late result over an unchanged "not done" as the next version of its row, and audits it', async () => {
    const stored = { ...reactive, result: 'not_done' as const, testerName: 'Ada Desk' };
    const { sensitive, query } = services({ campaign: closed, tests: [testRow(stored)] });
    await expect(sensitive.save(ids.case, { tests: [reactive] }, 1, key, volunteer)).resolves.toMatchObject({ status: 200 });
    const update = query.mock.calls.find(([sql]) => sql.startsWith('update outreach.registration_sensitive_tests'));
    expect(update?.[1]?.slice(1, 3)).toEqual(['hiv', 'reactive']);
    expect(update?.[1]).toContain('Bisi Tester');
    expect(audit.recordWithClient).toHaveBeenCalledTimes(1);
  });

  it('writes the outcome text as it was sent when the saved one is still in it, with the rest of the late save', async () => {
    const sent = 'Blood group: O+. To hospital today';
    for (const outcome of ['Blood group: O+.', 'To hospital today']) {
      const { outreach, writes, query } = services({ campaign: closed, checks: rowOf({ outcome }) });
      await expect(outreach.saveScreening(ids.case, { bpSystolic: 200, bpDiastolic: 125, outcome: sent, referred: true }, 1, key, volunteer))
        .resolves.toMatchObject({ status: 200 });
      expect(writes()).toBe(1);
      const update = query.mock.calls.find(([sql]) => sql.startsWith('update outreach.registration_screenings'));
      expect(update?.[1]).toEqual(expect.arrayContaining([200, 125, sent, true]));
    }
    expect(audit.recordWithClient).toHaveBeenCalledTimes(2);
    const other = services({ campaign: closed, checks: rowOf({ outcome: 'Blood group: O+.' }) });
    await expect(other.outreach.saveScreening(ids.case, { bpSystolic: 200, bpDiastolic: 125, outcome: 'Blood group: A+. To hospital today' },
      1, key, volunteer)).rejects.toMatchObject({ status: 409, code: 'OUTREACH_CAMPAIGN_ENDED' });
    expect(other.writes()).toBe(0);
  });

  it('with correcting off, a corrector follows the volunteers\' rule', async () => {
    const { outreach, sensitive, writes } = services({ campaign: closed, checks: rowOf({ pulseBpm: 72 }), tests: [testRow(reactive)] },
      { ...on, campaignWritersCorrect: false });
    await expect(outreach.saveScreening(ids.case, { pulseBpm: 90 }, 1, key, corrector)).rejects.toMatchObject({ code: 'OUTREACH_CAMPAIGN_ENDED' });
    await expect(sensitive.save(ids.case, { tests: [{ ...reactive, result: 'non_reactive' }] }, 1, key, corrector))
      .rejects.toMatchObject({ code: 'OUTREACH_CAMPAIGN_ENDED' });
    expect(writes()).toBe(0);
  });

  it('accepts the same values again and writes nothing', async () => {
    const { outreach, sensitive, writes } = services({ campaign: closed, checks: rowOf({ pulseBpm: 72, temperatureC: 37 }, 4), tests: [testRow(reactive)] });
    await expect(outreach.saveScreening(ids.case, { pulseBpm: 72, temperatureC: 37 }, 4, key, volunteer))
      .resolves.toMatchObject({ status: 200, screening: { version: 4, pulseBpm: 72 } });
    await expect(sensitive.save(ids.case, { tests: [reactive] }, 1, key, volunteer)).resolves.toMatchObject({ status: 200 });
    expect(writes()).toBe(0);
    expect(audit.recordWithClient).not.toHaveBeenCalled();
  });

  it('asks for the repeated Idempotency-Key and the version before the campaign', async () => {
    const checks = { ...rowOf({ pulseBpm: 72 }), idempotency_key: key };
    const replay = services({ campaign: closed, checks, tests: [{ ...testRow(reactive), idempotency_key: key }] });
    await expect(replay.outreach.saveScreening(ids.case, { pulseBpm: 90 }, 1, key, volunteer)).rejects.toMatchObject({ code: 'IDEMPOTENCY_CONFLICT' });
    await expect(replay.sensitive.save(ids.case, { tests: [reactive] }, 1, key, volunteer)).rejects.toMatchObject({ code: 'IDEMPOTENCY_CONFLICT' });
    const { outreach, sensitive, query } = services({ campaign: closed, checks: rowOf({ pulseBpm: 72 }), tests: [testRow(reactive)] });
    await expect(outreach.saveScreening(ids.case, { pulseBpm: 90 }, undefined, key, volunteer)).rejects.toMatchObject({ code: 'OUTREACH_SCREENING_EXISTS' });
    await expect(outreach.saveScreening(ids.case, { pulseBpm: 90 }, 7, key, volunteer)).rejects.toMatchObject({ status: 412, code: 'VERSION_CONFLICT' });
    await expect(sensitive.save(ids.case, { tests: [reactive] }, undefined, key, volunteer)).rejects.toMatchObject({ code: 'OUTREACH_SENSITIVE_TESTS_EXIST' });
    for (const fake of [replay.query, query]) {
      expect(fake.mock.calls.some(([sql]) => String(sql).includes('outreach.campaigns'))).toBe(false);
    }
  });

  it('refuses both routes when the campaign cannot be locked, for a corrector too', async () => {
    const { outreach, sensitive, writes } = services({ checks: rowOf({ pulseBpm: 72 }), tests: [testRow(reactive)] });
    for (const context of [volunteer, corrector]) {
      await expect(outreach.saveScreening(ids.case, { pulseBpm: 72 }, 1, key, context)).rejects.toMatchObject({ status: 403, code: 'OUTREACH_CAMPAIGN_ACCESS_DENIED' });
      await expect(sensitive.save(ids.case, { tests: [reactive] }, 1, key, context)).rejects.toMatchObject({ status: 403 });
    }
    expect(writes()).toBe(0);
  });

  it('does not lock the campaign for a first save, unless late first values are refused', async () => {
    const locks = (fake: { mock: { calls: unknown[][] } }): number =>
      fake.mock.calls.filter(([sql]) => String(sql).includes('outreach.campaigns')).length;
    const first = services({ campaign: closed });
    await expect(first.outreach.saveScreening(ids.case, { pulseBpm: 72 }, undefined, key, volunteer)).resolves.toMatchObject({ status: 201 });
    await expect(first.sensitive.save(ids.case, { tests: [reactive] }, undefined, key, volunteer)).resolves.toMatchObject({ status: 201 });
    expect(locks(first.query)).toBe(0);
    const refused = services({ campaign: closed }, { ...on, lateFirstValues: false });
    await expect(refused.outreach.saveScreening(ids.case, { pulseBpm: 72 }, undefined, key, volunteer)).rejects.toMatchObject({ code: 'OUTREACH_CAMPAIGN_ENDED' });
    await expect(refused.sensitive.save(ids.case, { tests: [reactive] }, undefined, key, volunteer)).rejects.toMatchObject({ code: 'OUTREACH_CAMPAIGN_ENDED' });
    expect(locks(refused.query)).toBe(2);
    expect(refused.writes()).toBe(0);
  });

  it('uses a code that no page takes for a clash: it would send again, or say something changed meanwhile', () => {
    // The website retries or rebases on CONFLICT and the EXISTS codes, and words any *_CONFLICT, *_STALE, *_VERSION or
    // *_PRECONDITION as "changed meanwhile" (§48.9).
    expect('OUTREACH_CAMPAIGN_ENDED').not.toMatch(/(^|_)(CONFLICT|STALE|VERSION|PRECONDITION)(_|$)/);
  });
});

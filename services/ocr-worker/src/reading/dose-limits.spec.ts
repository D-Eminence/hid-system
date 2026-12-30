/**
 * Dose limits table tests. Every medicine name and number here is INVENTED ("Fictamol", "Testazole", "Examplin",
 * "Mockacillin"; numbers such as 777 mg): no real medicine's dose, strength or limit appears in any test.
 */
import { readFileSync } from 'node:fs';
import { readOcrWorkerConfig } from '../config';
import { matchDrugName } from './drug-list';
import { compileDoseLimits, DOSE_LIMITS_SCHEMA, DoseLimitsError, entryKey, formOf, loadDoseChecks, quantityOf, unitOf,
  type DrugListLookup } from './dose-limits';
import { FICTIONAL_DOSE_LIMITS_PATH as FICTIONAL_TABLE_PATH } from './test-fixtures';

const fictional = () => JSON.parse(readFileSync(FICTIONAL_TABLE_PATH, 'utf8')) as Record<string, unknown>;
/** A drug list of invented names only, standing in for the reader's list in signed-table tests. */
const inventedList: DrugListLookup = (name) => ['fictamol', 'testazole'].includes(name.toLowerCase())
  ? { generic: name.toLowerCase(), exact: true } : null;
const signed = () => ({ ...fictional(), status: 'pharmacist_signed', version: 'signed-test-1',
  approval: { pharmacistName: 'Test Pharmacist Example', pcnRegistration: 'PCN-TEST-0000', signedOn: '2026-12-01' },
  entries: (fictional().entries as unknown[]).slice(0, 2) });
const entry = (overrides: Record<string, unknown>) => ({ ...fictional(),
  entries: [{ medicine: 'Fictamol', population: 'adult', maxTimesPerDay: 3, ...overrides }] });
const problem = (raw: unknown) => { try { compileDoseLimits(raw); return null; } catch (error) {
  expect(error).toBeInstanceOf(DoseLimitsError); return (error as Error).message; } };

describe('dose limits: the invented names', () => {
  it('none is on the reader\'s drug list or near a listed name', () => {
    for (const name of ['Fictamol', 'Testazole', 'Examplin', 'Mockacillin']) expect(matchDrugName(name)).toBeNull();
    expect(() => compileDoseLimits(fictional())).not.toThrow();
  });
});

describe('dose limits: units', () => {
  it('normalises the units written for mass, volume and units', () => {
    expect(['mcg', 'µg', 'μg', 'ug', 'MCG', 'microgram'].map((unit) => unitOf(unit)?.unit)).toEqual(Array(6).fill('mcg'));
    expect(['mg', 'MG', 'mgs'].map((unit) => unitOf(unit)?.unit)).toEqual(['mg', 'mg', 'mg']);
    expect(['g', 'gm', 'G', 'grams'].map((unit) => unitOf(unit)?.unit)).toEqual(['g', 'g', 'g', 'g']);
    expect(['ml', 'mL', 'mls'].map((unit) => unitOf(unit)?.unit)).toEqual(['ml', 'ml', 'ml']);
    expect(['IU', 'iu', 'i.u.', 'units', 'unit', 'u'].map((unit) => unitOf(unit)?.unit)).toEqual(Array(6).fill('units'));
    expect(['tabs', '%', 'l', 'mmol', ''].map(unitOf)).toEqual([null, null, null, null, null]);
  });

  it('converts exactly between mass units only, never between kinds', () => {
    expect(quantityOf('3', 'g')).toEqual(quantityOf('3000', 'mg'));
    expect(quantityOf('0.007', 'mg')).toEqual(quantityOf('7', 'mcg'));
    expect(quantityOf('1,234', 'mg')).toEqual(quantityOf('1.234', 'g'));
    expect(quantityOf('0.1', 'mg')!.amount + quantityOf('0.2', 'mg')!.amount).toBe(quantityOf('0.3', 'mg')!.amount);
    expect(quantityOf('3', 'ml')!.kind).toBe('volume');
    expect(quantityOf('3', 'IU')).toEqual(quantityOf('3', 'units'));
    expect(quantityOf('3', 'ml')).not.toEqual(quantityOf('3', 'mg'));
  });

  it('refuses numbers that are not plain decimals', () => {
    expect(['1e3', '-3', '0', '1.2.3', '1,23', '.5', '0.0000001'].map((value) => quantityOf(value, 'mg')))
      .toEqual(Array(7).fill(null));
  });

  it('reads the written forms', () => {
    expect(['Tabs', 'tab.', 'capsule', 'Inj', 'syr', 'susp'].map(formOf))
      .toEqual(['tablet', 'tablet', 'capsule', 'injection', 'syrup', 'suspension']);
    expect([null, '', 'pessary-ish'].map(formOf)).toEqual([null, null, null]);
  });
});

describe('dose limits: table validation', () => {
  it('accepts the fictional table and keeps its version, status and entries', () => {
    const table = compileDoseLimits(fictional());
    expect(table).toMatchObject({ version: 'fictional-test-1', status: 'fictional_test' });
    expect([...table.entries.keys()]).toEqual(['fictamol', 'testazole', 'examplin', 'mockacillin']);
    expect(table.entries.get('fictamol')).toMatchObject({ maxTimesPerDay: 3,
      maxSingleDose: quantityOf('777', 'mg'), maxDailyDose: quantityOf('1111', 'mg'), forms: ['tablet'] });
  });

  it('refuses each missing or invalid field', () => {
    const table = fictional();
    const without = (key: string) => Object.fromEntries(Object.entries(table).filter(([name]) => name !== key));
    for (const key of ['schema', 'version', 'status', 'source', 'entries']) expect(problem(without(key))).toMatch(key);
    expect(problem({ ...table, schema: 'hid.ocr.dose-limits/v2' })).toMatch(/schema/);
    expect(problem({ ...table, version: 'has spaces' })).toMatch(/version/);
    expect(problem({ ...table, status: 'draft' })).toMatch(/status/);
    expect(problem({ ...table, source: { title: 'Invented', edition: 'none' } })).toMatch(/source\.pages/);
    expect(problem({ ...table, source: { title: '', edition: 'none', pages: 'none' } })).toMatch(/source\.title/);
    expect(problem({ ...table, entries: [] })).toMatch(/entries/);
    expect(problem({ ...table, extra: true })).toMatch(/extra|Unrecognized/i);
    expect(problem(entry({ medicine: '' }))).toMatch(/entries\.0\.medicine/);
    expect(problem(entry({ population: 'child' }))).toMatch(/entries\.0\.population/);
    expect(problem(entry({ population: undefined }))).toMatch(/entries\.0\.population/);
    expect(problem(entry({ maxTimesPerDay: undefined }))).toMatch(/strengths or a limit/);
    expect(problem(entry({ maxTimesPerDay: 0 }))).toMatch(/maxTimesPerDay/);
    expect(problem(entry({ maxTimesPerDay: 2.5 }))).toMatch(/maxTimesPerDay/);
    expect(problem(entry({ strengths: [] }))).toMatch(/strengths/);
    expect(problem(entry({ strengths: [{ value: 7, unit: 'tabs' }] }))).toMatch(/unit must be/);
    expect(problem(entry({ strengths: [{ value: -7, unit: 'mg' }] }))).toMatch(/strengths\.0\.value/);
    expect(problem(entry({ strengths: [{ value: 7, unit: 'mg', form: 'scroll' }] }))).toMatch(/form not recognised/);
    expect(problem(entry({ maxSingleDose: { value: 7 } }))).toMatch(/maxSingleDose\.unit/);
    expect(problem(entry({ maxDailyDose: { value: 0.0000001, unit: 'mg' } }))).toMatch(/6 places/);
    expect(problem(entry({ forms: ['scroll'] }))).toMatch(/form not recognised/);
    expect(problem(entry({ unknownField: 1 }))).not.toBeNull();
  });

  it('refuses a medicine twice, under any spelling', () => {
    const table = fictional();
    for (const medicine of ['fictamol', 'FICTAMOL tabs?', 'Fictamol Tablets']) {
      expect(problem({ ...table, entries: [...(table.entries as unknown[]), { medicine, population: 'adult',
        maxTimesPerDay: 1 }] })).toMatch(/entries\.4\.medicine repeats an earlier entry/);
    }
    const twoNames = { ...signed(), entries: [{ medicine: 'Fictamol', population: 'adult', maxTimesPerDay: 1 },
      { medicine: 'Fictamol brand', population: 'adult', maxTimesPerDay: 2 }] };
    const brandList: DrugListLookup = (name) => inventedList(name) ?? (name === 'Fictamol brand'
      ? { generic: 'fictamol', exact: true } : null);
    expect(() => compileDoseLimits(twoNames, brandList)).toThrow(/entries\.1\.medicine repeats an earlier entry/);
  });

  it('refuses a fictional table naming a real medicine, so it can never carry real limits', () => {
    // The names only (a listed one and a one-letter slip of it), never with any dose or limit.
    for (const name of ['Paracetamol', 'Paracetamal']) {
      expect(entryKey(name, 'fictional_test')).toEqual({ error: 'a fictional_test table may only name invented medicines' });
    }
    expect(entryKey('Fictamol', 'fictional_test')).toEqual({ key: 'fictamol' });
  });

  it('refuses a pharmacist_signed table without its complete approval block', () => {
    expect(() => compileDoseLimits(signed(), inventedList)).not.toThrow();
    const { approval, ...noApproval } = signed();
    expect(approval).toBeDefined();
    expect(() => compileDoseLimits(noApproval, inventedList)).toThrow(/approval: a pharmacist_signed table needs/);
    for (const field of ['pharmacistName', 'pcnRegistration', 'signedOn']) {
      const partial = { ...signed(), approval: Object.fromEntries(Object.entries(signed().approval)
        .filter(([name]) => name !== field)) };
      expect(() => compileDoseLimits(partial, inventedList)).toThrow(new RegExp(`approval\\.${field}`));
    }
    expect(() => compileDoseLimits({ ...signed(), approval: { ...signed().approval, signedOn: '2026-02-30' } },
      inventedList)).toThrow(/real calendar date/);
    expect(() => compileDoseLimits({ ...signed(), approval: { ...signed().approval, pharmacistName: ' ' } },
      inventedList)).toThrow(/approval\.pharmacistName/);
  });

  it('refuses a signature dated after today (UTC) and accepts one dated today', () => {
    const today = new Date().toISOString().slice(0, 10);
    const tomorrow = new Date(Date.now() + 86_400_000).toISOString().slice(0, 10);
    for (const signedOn of ['2099-01-01', tomorrow]) {
      expect(() => compileDoseLimits({ ...signed(), approval: { ...signed().approval, signedOn } }, inventedList))
        .toThrow(/approval\.signedOn: must not be later than today/);
    }
    expect(compileDoseLimits({ ...signed(), approval: { ...signed().approval, signedOn: today } }, inventedList).status)
      .toBe('pharmacist_signed');
  });

  it('refuses a pharmacist_signed entry that is not on the drug list exactly', () => {
    expect(() => compileDoseLimits(signed())).toThrow(/not on the reader's drug list/);
    const misspelt = { ...signed(), entries: [{ medicine: 'Fictamoll', population: 'adult', maxTimesPerDay: 1 }] };
    expect(() => compileDoseLimits(misspelt, inventedList)).toThrow(/entries\.0\.medicine.*not on the reader's drug list/);
  });

  it('refuses an approval block on a fictional table', () => {
    expect(problem({ ...fictional(), approval: signed().approval })).toMatch(/fictional_test table carries no approval/);
  });
});

describe('dose limits: loading for each mode', () => {
  const read = jest.fn((file: string) => readFileSync(file, 'utf8'));
  beforeEach(() => read.mockClear());

  it('off reads no file at all', () => {
    expect(loadDoseChecks({ OCR_DOSE_CHECKS: 'off', OCR_DOSE_LIMITS_PATH: '/no/such/file.json' }, read)).toBeNull();
    expect(read).not.toHaveBeenCalled();
  });

  it('fictional_test loads a fictional table and refuses a signed one', () => {
    const checks = loadDoseChecks({ OCR_DOSE_CHECKS: 'fictional_test', OCR_DOSE_LIMITS_PATH: FICTIONAL_TABLE_PATH }, read);
    expect(checks).toMatchObject({ mode: 'fictional_test', table: { version: 'fictional-test-1', status: 'fictional_test' } });
    expect(() => loadDoseChecks({ OCR_DOSE_CHECKS: 'fictional_test', OCR_DOSE_LIMITS_PATH: 'signed.json' },
      () => JSON.stringify(signed()), inventedList)).toThrow(/needs a table with status fictional_test/);
  });

  it('on loads only a pharmacist_signed table with its approval', () => {
    expect(loadDoseChecks({ OCR_DOSE_CHECKS: 'on', OCR_DOSE_LIMITS_PATH: 'signed.json' }, () => JSON.stringify(signed()),
      inventedList)).toMatchObject({ mode: 'on', table: { status: 'pharmacist_signed', version: 'signed-test-1' } });
    expect(() => loadDoseChecks({ OCR_DOSE_CHECKS: 'on', OCR_DOSE_LIMITS_PATH: FICTIONAL_TABLE_PATH }, read))
      .toThrow(/needs a table with status pharmacist_signed/);
  });

  it('refuses to start without a path, an unreadable file or a file that is not JSON', () => {
    expect(() => loadDoseChecks({ OCR_DOSE_CHECKS: 'on' }, read)).toThrow(/required when OCR_DOSE_CHECKS is not off/);
    expect(() => loadDoseChecks({ OCR_DOSE_CHECKS: 'on', OCR_DOSE_LIMITS_PATH: '/no/such/file.json' }))
      .toThrow(/could not be read/);
    expect(() => loadDoseChecks({ OCR_DOSE_CHECKS: 'fictional_test', OCR_DOSE_LIMITS_PATH: 'x.json' }, () => '{ not json'))
      .toThrow(/not JSON/);
    // A start-up failure is reported as a configuration problem (main.ts INVALID_CONFIGURATION).
    expect(() => loadDoseChecks({ OCR_DOSE_CHECKS: 'on' }, read)).toThrow(/^Invalid OCR worker configuration/);
  });

  it('its schema id is the agreed one', () => {
    expect(DOSE_LIMITS_SCHEMA).toBe('hid.ocr.dose-limits/v1');
    expect(fictional().schema).toBe(DOSE_LIMITS_SCHEMA);
  });
});

describe('dose checks switch (config)', () => {
  const base = { NODE_ENV: 'test', OCR_PROVIDER: 'test', OCR_WORKER_DATABASE_URL: 'postgresql://worker:secret@localhost:5432/hid',
    OCR_WORKER_SUBJECT: 'workload:ocr:test' };
  const production = { ...base, NODE_ENV: 'production', OCR_PROVIDER: 'textract', OCR_WORKER_DATABASE_SSL: 'true',
    OCR_WORKER_DATABASE_SSL_ROOT_CERT_BASE64: 'trusted-ca' };

  it('is off by default, and an empty value is off', () => {
    expect(readOcrWorkerConfig(base).OCR_DOSE_CHECKS).toBe('off');
    expect(readOcrWorkerConfig({ ...base, OCR_DOSE_CHECKS: '' }).OCR_DOSE_CHECKS).toBe('off');
    expect(readOcrWorkerConfig(production).OCR_DOSE_CHECKS).toBe('off');
  });

  it('refuses any other value, and a mode that is not off without a path', () => {
    expect(() => readOcrWorkerConfig({ ...base, OCR_DOSE_CHECKS: 'yes' })).toThrow(/OCR_DOSE_CHECKS/);
    expect(() => readOcrWorkerConfig({ ...base, OCR_DOSE_CHECKS: 'on' })).toThrow(/OCR_DOSE_LIMITS_PATH/);
    expect(() => readOcrWorkerConfig({ ...base, OCR_DOSE_CHECKS: 'fictional_test' })).toThrow(/OCR_DOSE_LIMITS_PATH/);
  });

  it('accepts fictional_test only outside a staging or production profile', () => {
    const fictionalMode = { OCR_DOSE_CHECKS: 'fictional_test', OCR_DOSE_LIMITS_PATH: FICTIONAL_TABLE_PATH };
    expect(readOcrWorkerConfig({ ...base, ...fictionalMode }).OCR_DOSE_CHECKS).toBe('fictional_test');
    expect(() => readOcrWorkerConfig({ ...base, ...fictionalMode, HID_DEPLOYMENT_ENV: 'staging' }))
      .toThrow(/refused in a staging or production profile/);
    expect(() => readOcrWorkerConfig({ ...base, ...fictionalMode, HID_DEPLOYMENT_ENV: 'production' }))
      .toThrow(/refused in a staging or production profile/);
    expect(() => readOcrWorkerConfig({ ...production, ...fictionalMode }))
      .toThrow(/refused in a staging or production profile/);
  });

  it('accepts on in production (the table itself is checked at start-up)', () => {
    const config = readOcrWorkerConfig({ ...production, OCR_DOSE_CHECKS: 'on', OCR_DOSE_LIMITS_PATH: '/run/limits.json',
      HID_DEPLOYMENT_ENV: 'production' });
    expect(config).toMatchObject({ OCR_DOSE_CHECKS: 'on', OCR_DOSE_LIMITS_PATH: '/run/limits.json' });
  });
});

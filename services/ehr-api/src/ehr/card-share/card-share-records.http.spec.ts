import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { Global, type INestApplication, Logger, Module, type MiddlewareConsumer, type NestModule, ValidationPipe } from '@nestjs/common';
import { APP_GUARD, APP_INTERCEPTOR } from '@nestjs/core';
import { Test } from '@nestjs/testing';
import cookieParser from 'cookie-parser';
import { request as httpRequest } from 'node:http';
import type { AddressInfo } from 'node:net';
import { AuditInterceptor } from '../../audit/audit.interceptor';
import { AuditService } from '../../audit/audit.service';
import { RemoteSecurityGuard } from '../../auth/remote-security.guard';
import { CorrelationMiddleware } from '../../common/correlation.middleware';
import { DomainProblem, ProblemDetailsFilter } from '../../common/problem';
import { resetEnvironmentForTests } from '../../config/environment';
import { DatabaseService } from '../../database/database.service';
import { IdentityApiService } from '../../integrations/identity-api.service';
import { importedRecordsSql } from '../patient-records/imported-records.query';
import { CARD_NOTES_SQL, CARD_ONLY_HEALTH_SQL } from './card-share-records.service';
import { CardShareModule } from './card-share.module';

// GET /api/v1/card-share/records, as main.ts composes it: cookie parser,
// correlation middleware, the module's switch middleware, the real security
// guard, audit interceptor and problem filter, over a database stand-in.
// Synthetic values only.

const VIEW_ID = '7e300000-0000-4000-8000-000000000001';
const PATIENT_ID = 'e8b10000-0000-4000-8000-000000000001';
const SECRET = 'U3ludGhldGljVmlld1NlY3JldDAxMjM0NTY3ODlBQkM';
const COOKIE = `hid_cv_${VIEW_ID.replace(/-/g, '')}=${SECRET}`;
const environment = { ...process.env };

let app: INestApplication;
let baseUrl: string;
let authenticate: jest.Mock;
let settings: Array<[string, unknown[]]>;
let scope: 'card' | 'card_and_records';
let viewContext: () => unknown;
let transactions: number;
let statements: string[];
/** What the last check of the view answers, and how many rows each list holds. */
let stillOpen: boolean;
let rowCount: number;
/** What the patient's old Health ID kept, where they haven't saved any health information here. */
let oldHealth: Record<string, unknown> | null;
/** The old details as they are stored, for "Card and records". */
let oldProfile: Record<string, unknown> | null;

const profileRow = { blood_group: 'O+', genotype: 'AA', allergies: 'Synthetic allergy', current_medications: 'Synthetic medicine',
  chronic_conditions: 'Synthetic condition', medical_notes: 'Synthetic note' };

async function start(enabled: string | undefined, entries?: string): Promise<void> {
  Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: 'postgresql://synthetic:test@localhost/hid',
    CORS_ORIGINS: 'http://localhost', STORAGE_MODE: 'disabled' });
  if (enabled === undefined) delete process.env.CARD_LINKS_ENABLED; else process.env.CARD_LINKS_ENABLED = enabled;
  if (entries === undefined) delete process.env.PATIENT_ENTRIES_ENABLED; else process.env.PATIENT_ENTRIES_ENABLED = entries;
  resetEnvironmentForTests();
  settings = [];
  transactions = 0;
  statements = [];
  stillOpen = true;
  rowCount = 1;
  oldHealth = null;
  oldProfile = null;
  scope = 'card_and_records';
  viewContext = () => ({ rows: [{ patient_id: PATIENT_ID, share_id: '5e100000-0000-4000-8000-000000000001',
    view_id: VIEW_ID, scope }] });
  authenticate = jest.fn();
  const client = {
    query: jest.fn(async (sql: string) => {
      statements.push(sql);
      if (sql.includes('ehr.card_share_view_context')) return viewContext();
      if (sql.includes('select ehr.card_share_read_context(')) return { rows: [{ open: stillOpen }] };
      const list = (row: (id: number) => object) => ({ rows: Array.from({ length: rowCount }, (_, index) => row(index + 1)) });
      if (sql.includes('from ehr.encounters')) {
        return list((id) => ({ id: `e${id}`, status: 'completed', importedPaperRecords: false }));
      }
      if (sql.includes('from ehr.clinical_notes')) return list((id) => ({ id: `n${id}`, content: 'Synthetic note' }));
      if (sql.includes('from ehr.imported_medical_records')) {
        return list((id) => ({ id: `r${id}`, files: [{ id: 'f1', fileName: 'synthetic.pdf', mediaType: 'application/pdf',
          sizeBytes: 10, accessStatus: 'available', downloadUrl: 'https://should-never-appear.example' }] }));
      }
      if (sql === CARD_ONLY_HEALTH_SQL) {
        return { rows: [oldHealth ?? { ...profileRow, old_health_id: false, updated_at: null }] };
      }
      if (sql.includes('from ehr.imported_patient_health_profiles')) {
        return { rows: oldProfile ? [{ content: oldProfile, updatedAt: '2024-05-01T09:00:00.000Z' }] : [] };
      }
      if (sql.includes('from ehr.patient_reported_health_profiles')) return { rows: [profileRow] };
      if (sql.includes('from ehr.patient_entries')) return { rows: [] };
      throw new Error(`unexpected query: ${sql}`);
    }),
  };
  const database = {
    query: jest.fn(async (sql: string, values: unknown[] = []) => {
      if (sql.includes('platform.control_enabled')) return { rows: [{ enabled: values[0] !== 'maintenance_mode' }], rowCount: 1 };
      throw new Error(`unexpected pool query: ${sql}`);
    }),
    // As DatabaseService.withCardShareTransaction: the view context first, then the reads with it.
    withCardShareTransaction: jest.fn(async (digest: string, correlation: string,
      work: (c: unknown, view: unknown) => Promise<unknown>) => {
      transactions += 1;
      settings.push(['card', [digest, correlation]]);
      const view = (await client.query('select patient_id::text, share_id::text, view_id::text, scope from ehr.card_share_view_context()') as { rows: unknown[] }).rows[0];
      if (!view) throw Object.assign(new Error('CARD_SHARE_VIEW_ENDED'), { code: '55000' });
      return work(client, view);
    }),
    withPatientTransaction: jest.fn(async () => { throw new Error('no patient transaction expected'); }),
    withTransaction: jest.fn(async () => { throw new Error('no staff transaction expected'); }),
  };

  @Global()
  @Module({
    providers: [AuditService, { provide: DatabaseService, useValue: database },
      { provide: IdentityApiService, useValue: { authenticateRequest: authenticate, authorizeSelf: jest.fn() } }],
    exports: [AuditService, DatabaseService, IdentityApiService],
  })
  class TestGlobals {}

  @Module({
    imports: [TestGlobals, CardShareModule],
    providers: [{ provide: APP_GUARD, useClass: RemoteSecurityGuard }, { provide: APP_INTERCEPTOR, useClass: AuditInterceptor }],
  })
  class TestApplication implements NestModule {
    configure(consumer: MiddlewareConsumer): void {
      consumer.apply(CorrelationMiddleware).forRoutes('{*path}');
    }
  }

  const module = await Test.createTestingModule({ imports: [TestApplication] }).compile();
  app = module.createNestApplication({ logger: false });
  app.setGlobalPrefix('api/v1');
  app.use(cookieParser());
  app.useGlobalFilters(new ProblemDetailsFilter());
  app.useGlobalPipes(new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, transform: true,
    exceptionFactory: () => new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.') }));
  await app.listen(0, '127.0.0.1');
  baseUrl = `http://127.0.0.1:${(app.getHttpServer().address() as AddressInfo).port}`;
}

afterEach(async () => {
  await app?.close();
  for (const name of Object.keys(process.env)) if (!(name in environment)) delete process.env[name];
  Object.assign(process.env, environment);
  resetEnvironmentForTests();
});

interface Answer { status: number; body: Record<string, unknown>; headers: Record<string, unknown> }

function get(headers: Record<string, string>): Promise<Answer> {
  return new Promise((resolve, reject) => {
    const outgoing = httpRequest(`${baseUrl}/api/v1/card-share/records`, { method: 'GET',
      headers: { 'x-correlation-id': 'card-share-http-0001', ...headers } }, (response) => {
      let text = '';
      response.setEncoding('utf8');
      response.on('data', (chunk: string) => { text += chunk; });
      response.on('end', () => resolve({ status: response.statusCode ?? 0,
        body: text ? JSON.parse(text) as Record<string, unknown> : {}, headers: response.headers }));
    });
    outgoing.on('error', reject);
    outgoing.end();
  });
}

const RECORD_KEYS = ['diagnoses', 'documents', 'encounters', 'encountersMore', 'healthProfile', 'importedHealthProfile',
  'importedRecords', 'importedRecordsMore', 'labRequests', 'limit', 'notes', 'notesMore', 'patientEntries', 'patientEntriesMore', 'prescriptions', 'scope', 'vitals'];

describe('The card-link records read (0186) while CARD_LINKS_ENABLED is false (switched off)', () => {
  it('answers the plain 404, before any guard or database', async () => {
    await start('false');
    const answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
    expect(answer.status).toBe(404);
    expect(answer.body).toMatchObject({ status: 404, code: 'NOT_FOUND' });
    expect(transactions).toBe(0);
    expect(authenticate).not.toHaveBeenCalled();
  });
});

describe('The card-link records read (0186) while CARD_LINKS_ENABLED is unset (on by default since 4 Nov 2026)', () => {
  it('reads in a card-share transaction', async () => {
    await start(undefined);
    const answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
    expect(answer.status).toBe(200);
    expect(transactions).toBe(1);
    expect(authenticate).not.toHaveBeenCalled();
  });
});

describe('The card-link records read (0186) while on', () => {
  it('reads in a card-share transaction keyed by the SHA-256 of the view cookie, never a patient or staff session', async () => {
    await start('true');
    const answer = await get({ cookie: `${COOKIE}; hid_access=patient-session; hid_access_csrf=x`, 'x-card-view': VIEW_ID,
      authorization: 'Bearer patient-token' });
    expect(answer.status).toBe(200);
    expect(settings).toEqual([['card', [createHash('sha256').update(SECRET).digest('hex'), 'card-share-http-0001']]]);
    expect(authenticate).not.toHaveBeenCalled();
    expect(String(answer.headers['cache-control'])).toContain('no-store');
    expect(Object.keys(answer.body).sort()).toEqual(RECORD_KEYS);
    expect(answer.body).toMatchObject({ scope: 'card_and_records', encounters: [{ id: 'e1' }], notes: [{ id: 'n1' }],
      healthProfile: { bloodGroup: 'O+', genotype: 'AA', allergies: 'Synthetic allergy',
        chronicConditions: 'Synthetic condition', medications: 'Synthetic medicine', notes: 'Synthetic note' },
      importedHealthProfile: null, diagnoses: [], prescriptions: [], labRequests: [], vitals: [], documents: [], limit: 50 });
    // Files carry a name and a type only: nothing to download in v1.
    expect((answer.body.importedRecords as Array<{ files: unknown[] }>)[0]?.files).toEqual([
      { id: 'f1', fileName: 'synthetic.pdf', mediaType: 'application/pdf' }]);
    expect(JSON.stringify(answer.body)).not.toMatch(/download|url/i);
  });

  it('labels the "Imported paper records" visit and asks for it only once it holds a signed note, as the patient sees it',
    async () => {
      await start('true');
      const answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
      expect(answer.body.encounters).toEqual([{ id: 'e1', status: 'completed', importedPaperRecords: false }]);
      const visits = statements.filter((sql) => sql.includes('from ehr.encounters')).map((sql) => sql.replace(/\s+/g, ' '));
      expect(visits).toHaveLength(1);
      expect(visits[0]).toContain('imported_paper_records as "importedPaperRecords"');
      expect(visits[0]).toContain("status = 'completed'"
        + ' and (not imported_paper_records or ehr.imported_paper_records_signed(id, patient_id, facility_id))');
    });

  it('asks for the current version of each imported record alone, never one a newer version replaced (clinical decision, '
    + '28 December 2026)', async () => {
    await start('true');
    await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
    const imported = statements.filter((sql) => sql.includes('from ehr.imported_medical_records '));
    expect(imported).toEqual([importedRecordsSql(51, 'current')]);
    expect(imported[0]).toContain('where v.record_id=r.id and v.patient_id=r.patient_id and v.id=r.current_version_id)');
    // The patient's own read and the staff's keep every version.
    expect(importedRecordsSql(51, 'all')).toBe(imported[0]!.replace(' and v.id=r.current_version_id', ''));
    // The database suite runs the same text on a record with a replaced version, under 0186's row policies.
    expect(readFileSync(resolve(__dirname, '../../../test/database/card-links.integration.sql'), 'utf8'))
      .toContain(importedRecordsSql(51, 'current'));
  });

  it('asks for no note of a visit entered in error, whatever the note\'s own status', async () => {
    await start('true');
    await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
    expect(statements.filter((sql) => /ehr\.clinical_note/.test(sql))).toEqual([CARD_NOTES_SQL]);
    expect(CARD_NOTES_SQL).toContain('and not ehr.note_visit_entered_in_error(n.encounter_id, n.patient_id, n.facility_id)');
    // The database suite runs the same text, before and after the visit is entered in error, under 0186's row policies.
    expect(readFileSync(resolve(__dirname, '../../../test/database/card-links.integration.sql'), 'utf8'))
      .toContain(CARD_NOTES_SQL);
  });

  it('answers patientEntries null, not read, while PATIENT_ENTRIES_ENABLED is off, and an empty list only when there are none',
    async () => {
      const read = () => statements.filter((sql) => sql.includes('ehr.patient_entries')).length;
      await start('true', 'false');
      let answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
      expect(answer.status).toBe(200);
      expect(Object.keys(answer.body).sort()).toEqual(RECORD_KEYS);
      expect([answer.body.patientEntries, answer.body.patientEntriesMore, read()]).toEqual([null, false, 0]);
      await app.close();
      // "Card only" never shows them, on or off: always the empty list.
      await start('true', 'false');
      scope = 'card';
      answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
      expect(answer.body).toMatchObject({ scope: 'card', patientEntries: [], patientEntriesMore: false });
      for (const on of ['true', undefined]) {
        await app.close();
        await start('true', on);
        answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
        expect(answer.status).toBe(200);
        expect([answer.body.patientEntries, answer.body.patientEntriesMore, read()]).toEqual([[], false, 1]);
      }
    });

  it('answers "Card only" with the card part of the health information and every other key empty', async () => {
    await start('true');
    scope = 'card';
    const answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
    expect(answer.status).toBe(200);
    expect(Object.keys(answer.body).sort()).toEqual(RECORD_KEYS);
    expect(answer.body).toEqual({ scope: 'card', encounters: [], encountersMore: false, notes: [], notesMore: false,
      importedRecords: [], importedRecordsMore: false, importedHealthProfile: null,
      healthProfile: { bloodGroup: 'O+', genotype: 'AA', allergies: 'Synthetic allergy' }, patientEntries: [],
      patientEntriesMore: false, diagnoses: [], prescriptions: [], labRequests: [], vitals: [], documents: [], limit: 50 });
  });

  it('gives the old Health ID\'s three details under "Card only" until the patient first saves their own', async () => {
    await start('true');
    scope = 'card';
    oldHealth = { ...profileRow, blood_group: 'A+', genotype: 'AS', allergies: 'Synthetic old allergy', old_health_id: true,
      updated_at: new Date('2024-02-01T08:00:00.000Z') };
    const answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
    expect(answer.status).toBe(200);
    expect(answer.body).toMatchObject({ scope: 'card', healthProfile: null });
    expect(answer.body.importedHealthProfile).toEqual({ updatedAt: '2024-02-01T08:00:00.000Z',
      content: { blood_group: 'A+', genotype: 'AS', allergies: 'Synthetic old allergy' } });
    expect(JSON.stringify(answer.body)).not.toMatch(/Synthetic (medicine|condition|note)/);
  });

  it.each([['', null], [' \n ', null], [[], null], [['', ' '], null], ['Synthetic old allergy', 'Synthetic old allergy'],
    [['Synthetic one', ''], ['Synthetic one', '']], [undefined, undefined]])(
    'gives old allergies that are blank as null under "Card and records" too, everything else as stored (%j)', async (kept, given) => {
      await start('true');
      oldProfile = { blood_group: 'A+', chronic_conditions: '', ...(kept === undefined ? {} : { allergies: kept }) };
      const answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
      expect(answer.status).toBe(200);
      expect(answer.body.importedHealthProfile).toEqual({ updatedAt: '2024-05-01T09:00:00.000Z',
        content: { blood_group: 'A+', chronic_conditions: '', ...(given === undefined ? {} : { allergies: given }) } });
    });

  it('never reads the medicines, long-term conditions or notes under "Card only": the row policies admit the whole rows', async () => {
    await start('true');
    scope = 'card';
    const answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
    // Both the saved details and the old ones in the one statement, so a first save meanwhile can't leave neither.
    expect(statements.filter((sql) => /_health_profiles/.test(sql))).toEqual([CARD_ONLY_HEALTH_SQL]);
    // The database suite runs the same text, before and after the first save, under 0186's row policies.
    expect(readFileSync(resolve(__dirname, '../../../test/database/card-links.integration.sql'), 'utf8'))
      .toContain(CARD_ONLY_HEALTH_SQL);
    expect(statements.join(' ')).not.toMatch(/current_medications|chronic_conditions|medical_notes|select \*/);
    expect(JSON.stringify(answer.body)).not.toMatch(/Synthetic (medicine|condition|note)/);
  });

  it('says when a list has more than the 50 rows shown, so nothing is left out in silence', async () => {
    await start('true');
    rowCount = 50;
    let answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
    expect(answer.body).toMatchObject({ encountersMore: false, notesMore: false, importedRecordsMore: false });
    await app.close();
    await start('true');
    rowCount = 51;
    answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
    expect(answer.body).toMatchObject({ encountersMore: true, notesMore: true, importedRecordsMore: true, limit: 50 });
    for (const list of ['encounters', 'notes', 'importedRecords']) expect(answer.body[list]).toHaveLength(50);
  });

  it.each(['card', 'card_and_records'] as const)('answers 410 when the view ends while its records are read (%s): '
    + 'later statements see the end, so what was read may be part of a record', async (part) => {
    await start('true');
    scope = part;
    stillOpen = false;
    const answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
    expect(answer.status).toBe(410);
    expect(answer.body).toMatchObject({ code: 'CARD_SHARE_VIEW_ENDED' });
    expect(JSON.stringify(answer.body)).not.toContain('Synthetic');
    // Asked last, after every read.
    expect(statements.at(-1)).toContain('select ehr.card_share_read_context(');
  });

  it.each([
    ['no cookie', {}],
    ['no view header', { cookie: COOKIE }],
    ['a malformed view header', { cookie: COOKIE, 'x-card-view': 'not-a-uuid' }],
    ['the cookie of another view', { cookie: COOKIE, 'x-card-view': '7e300000-0000-4000-8000-000000000002' }],
  ])('answers 410 CARD_SHARE_VIEW_ENDED for %s, never 401, without reading', async (_label, headers) => {
    await start('true');
    const answer = await get(headers as Record<string, string>);
    expect(answer.status).toBe(410);
    expect(answer.body).toMatchObject({ code: 'CARD_SHARE_VIEW_ENDED', detail: 'This card is no longer shared with you.' });
    expect(transactions).toBe(0);
  });

  it('answers 410 when the view has ended, or names another view (two links in one browser)', async () => {
    await start('true');
    viewContext = () => { throw Object.assign(new Error('CARD_SHARE_VIEW_ENDED'), { code: '55000' }); };
    let answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
    expect(answer.status).toBe(410);
    expect(answer.body).toMatchObject({ code: 'CARD_SHARE_VIEW_ENDED' });
    viewContext = () => ({ rows: [{ patient_id: PATIENT_ID, share_id: '5e1', view_id: '7e300000-0000-4000-8000-000000000009',
      scope: 'card' }] });
    answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
    expect(answer.status).toBe(410);
  });

  it.each(['the view\'s context', 'a read'])('answers a missing database right (42501, %s) as its own fault, logged as an '
    + 'error without any patient value, never as a card no longer shared', async (where) => {
    const logged = jest.spyOn(Logger.prototype, 'error').mockImplementation(() => undefined);
    try {
      await start('true');
      const denied = () => { throw Object.assign(new Error(`permission denied for Synthetic allergy ${PATIENT_ID}`), { code: '42501' }); };
      if (where === 'a read') {
        scope = 'card';
        oldHealth = Object.defineProperty({}, 'blood_group', { get: denied });
      } else viewContext = denied;
      const answer = await get({ cookie: COOKIE, 'x-card-view': VIEW_ID });
      expect(answer.status).toBe(500);
      expect(answer.body).toMatchObject({ code: 'INTERNAL_ERROR', detail: 'The service could not complete the request.' });
      const lines = logged.mock.calls.map((call) => JSON.stringify(call));
      expect(lines.filter((line) => line.includes('event=card_share_right_missing code=42501 correlation=card-share-http-0001')))
        .toHaveLength(1);
      for (const value of ['Synthetic allergy', PATIENT_ID, SECRET, VIEW_ID]) {
        expect(lines.join(' ') + JSON.stringify(answer.body)).not.toContain(value);
      }
    } finally {
      logged.mockRestore();
    }
  });
});

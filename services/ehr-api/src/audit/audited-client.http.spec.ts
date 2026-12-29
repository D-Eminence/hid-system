import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Controller, Get, Global, type INestApplication, Module, NotFoundException, Post } from '@nestjs/common';
import { MODULE_METADATA, PATH_METADATA } from '@nestjs/common/constants';
import { APP_GUARD, APP_INTERCEPTOR } from '@nestjs/core';
import type { NestExpressApplication } from '@nestjs/platform-express';
import { Test } from '@nestjs/testing';
import cookieParser from 'cookie-parser';
import request from 'supertest';
import { AppModule } from '../app.module';
import { RemoteSecurityGuard } from '../auth/remote-security.guard';
import { CorrelationMiddleware } from '../common/correlation.middleware';
import { FacilityOptional, PatientAllowed, Public } from '../common/decorators';
import { ProblemDetailsFilter } from '../common/problem';
import type { HidRequest } from '../common/request-context';
import { createValidationPipe } from '../common/validation-pipe';
import { resetEnvironmentForTests } from '../config/environment';
import { DatabaseService } from '../database/database.service';
import { CardShareRecordsController } from '../ehr/card-share/card-share-records.controller';
import { CardShareModule } from '../ehr/card-share/card-share.module';
import { IdentityApiService } from '../integrations/identity-api.service';
import { AuditInterceptor } from './audit.interceptor';
import { AuditService } from './audit.service';
import { auditedClient, isPublicCardRoute } from './audited-client';

// audit.events keeps no network address and no browser for the public card
// routes (0186), and both for every other route. The real guard, interceptor,
// problem filter and audit service, over a database stand-in that keeps what
// is written. Synthetic values only.
const ADDRESS = '203.0.113.77';
const BROWSER = 'SyntheticBrowser/1.0 (audit test)';
const VIEW_ID = '7e300000-0000-4000-8000-000000000001';
const COOKIE = `hid_cv_${VIEW_ID.replace(/-/g, '')}=U3ludGhldGljVmlld1NlY3JldDAxMjM0NTY3ODlBQkM`;
const patient = { kind: 'patient', id: 'p', subject: 'patient:ada', accountId: '70000000-0000-4000-8000-000000000001',
  patientId: '50000000-0000-4000-8000-000000000001', roles: [], permissions: [], platformRoles: [], platformPermissions: [],
  facilityIds: [], facilities: [] };

/** Below the same path but audited, as a later card route might be: today's records read is audited by the database alone. */
@Controller('card-share')
@Public()
class LaterCardController {
  @Get('later/:id') read() { return { ok: true }; }
  @Post('later/:id') refuse() { throw new NotFoundException(); }
}

/** Ordinary routes, one of them public and one named like the card's. */
@Controller()
class OtherController {
  @Get('card-shares/:id') @Public() read() { return { ok: true }; }
  @Post('other/:path') @Public() refuse() { throw new NotFoundException(); }
  @Get('ehr/me/synthetic') @PatientAllowed() @FacilityOptional() own() { return { ok: true }; }
}

interface Row { action: string; outcome: string; sourceIp: unknown; userAgent: unknown; route: string }

describe('The network address and browser of an api.* audit row', () => {
  const environment = { ...process.env };
  let app: INestApplication;
  let rows: Row[];
  let read: () => Promise<unknown>;
  const authenticate = jest.fn();

  beforeEach(async () => {
    Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: 'postgresql://synthetic:test@localhost/hid',
      CORS_ORIGINS: 'http://localhost', STORAGE_MODE: 'disabled', CARD_LINKS_ENABLED: 'true' });
    resetEnvironmentForTests();
    rows = [];
    authenticate.mockResolvedValue(patient);
    const database = {
      query: jest.fn(async (sql: string, values: unknown[] = []) => {
        if (sql.includes('insert into audit.events')) {
          rows.push({ action: String(values[8]), outcome: String(values[11]), sourceIp: values[13], userAgent: values[14],
            route: (JSON.parse(String(values[15])) as { route: string }).route });
          return { rows: [] };
        }
        return { rows: [{ enabled: values[0] !== 'maintenance_mode' }] };
      }),
      withCardShareTransaction: jest.fn(() => read()),
    };
    const provided = [AuditService, { provide: DatabaseService, useValue: database },
      { provide: IdentityApiService, useValue: { authenticateRequest: authenticate } }];
    @Global()
    @Module({ providers: provided, exports: [AuditService, DatabaseService, IdentityApiService] })
    class TestGlobals {}
    const module = await Test.createTestingModule({
      imports: [TestGlobals, CardShareModule], controllers: [LaterCardController, OtherController],
      providers: [{ provide: APP_GUARD, useClass: RemoteSecurityGuard }, { provide: APP_INTERCEPTOR, useClass: AuditInterceptor }],
    }).compile();
    app = module.createNestApplication({ logger: false });
    (app as NestExpressApplication).set('trust proxy', true);
    app.setGlobalPrefix('api/v1');
    app.use(cookieParser());
    const correlation = new CorrelationMiddleware();
    app.use(correlation.use.bind(correlation));
    app.useGlobalPipes(createValidationPipe());
    app.useGlobalFilters(new ProblemDetailsFilter());
    await app.init();
  });

  afterEach(async () => {
    await app?.close();
    for (const name of Object.keys(process.env)) if (!(name in environment)) delete process.env[name];
    Object.assign(process.env, environment);
    resetEnvironmentForTests();
  });

  const call = (method: 'get' | 'post', path: string) => request(app.getHttpServer())[method](path)
    .set('X-Forwarded-For', ADDRESS).set('User-Agent', BROWSER);

  it('leaves both out below the public card path, for a success and a failure, however the path is written', async () => {
    expect((await call('get', '/api/v1/card-share/later/1')).status).toBe(200);
    expect((await call('post', '/API/v1/Card-Share/LATER/1/?path=/api/v1/ehr/me')).status).toBe(404);
    expect(rows).toEqual([
      { action: 'api.get./api/v1/card-share/later/:id', outcome: 'success', sourceIp: null, userAgent: null,
        route: '/api/v1/card-share/later/:id' },
      { action: 'api.post./api/v1/card-share/later/:id', outcome: 'failure', sourceIp: null, userAgent: null,
        route: '/api/v1/card-share/later/:id' }]);
  });

  it('the card\'s records read writes no api.* row at all: refused, ended, faulty, unknown or switched off', async () => {
    read = async () => { throw Object.assign(new Error('CARD_SHARE_VIEW_ENDED'), { code: '55000' }); };
    const records = () => call('get', '/api/v1/card-share/records').set('Cookie', COOKIE).set('X-Card-View', VIEW_ID);
    expect((await call('get', '/api/v1/card-share/records')).status).toBe(410);
    expect((await records()).status).toBe(410);
    read = async () => { throw Object.assign(new Error('synthetic fault'), { code: 'XX000' }); };
    expect((await records()).status).toBeGreaterThanOrEqual(500);
    expect((await call('get', '/api/v1/card-share/nothing-here')).status).toBe(404);
    expect((await call('post', '/api/v1/card-share/records').send({})).status).toBe(404);
    process.env.CARD_LINKS_ENABLED = 'false';
    expect((await records()).status).toBe(404);
    expect(rows).toEqual([]);
    expect(authenticate).not.toHaveBeenCalled();
  });

  it('keeps both on every other route, whatever the caller writes in the address: success and failure', async () => {
    const both = { sourceIp: ADDRESS, userAgent: BROWSER };
    expect((await call('get', '/api/v1/ehr/me/synthetic')).status).toBe(200);
    expect((await call('get', '/api/v1/card-shares/1')).status).toBe(200);
    expect((await call('post', '/api/v1/other/%2Fapi%2Fv1%2Fcard-share%2Frecords?route=/api/v1/card-share/records')
      .set('X-Original-URL', '/api/v1/card-share/records')).status).toBe(404);
    expect(rows).toEqual([
      expect.objectContaining({ ...both, outcome: 'success', route: '/api/v1/ehr/me/synthetic' }),
      expect.objectContaining({ ...both, outcome: 'success', route: '/api/v1/card-shares/:id' }),
      expect.objectContaining({ ...both, outcome: 'failure', route: '/api/v1/other/:path' }),
    ]);
  });
});

describe('Which of this service\'s routes are public card routes', () => {
  type Class = { name: string; prototype: Record<string, unknown> };
  /** Every controller of the running service, from AppModule down. */
  const controllers = (): Class[] => {
    const seen = new Set<unknown>();
    const found = new Set<Class>();
    const visit = (item: unknown): void => {
      const module = typeof item === 'object' && item !== null && 'forwardRef' in item
        ? (item as { forwardRef: () => unknown }).forwardRef() : item;
      const target = typeof module === 'object' && module !== null && 'module' in module
        ? (module as { module: unknown }).module : module;
      if (typeof target !== 'function' || seen.has(target)) return;
      seen.add(target);
      for (const part of (Reflect.getMetadata(MODULE_METADATA.IMPORTS, target) ?? []) as unknown[]) visit(part);
      for (const part of (Reflect.getMetadata(MODULE_METADATA.CONTROLLERS, target) ?? []) as Class[]) found.add(part);
    };
    visit(AppModule);
    return [...found];
  };
  const templates = (controller: Class): string[] => {
    const base = [Reflect.getMetadata(PATH_METADATA, controller) as string | string[]].flat();
    return Object.getOwnPropertyNames(controller.prototype)
      .map((name) => controller.prototype[name]).filter((handler): handler is () => unknown => typeof handler === 'function')
      .filter((handler) => Reflect.hasMetadata(PATH_METADATA, handler) && handler !== (controller as unknown))
      .flatMap((handler) => [Reflect.getMetadata(PATH_METADATA, handler) as string | string[]].flat())
      .flatMap((path) => base.map((start) => `/api/v1/${start}/${path}`.replace(/\/+/g, '/').replace(/(.)\/$/, '$1')));
  };

  it('the card\'s records read alone; every other route keeps address and browser', () => {
    const from = (path: string) => ({ route: { path }, ip: ADDRESS, header: () => BROWSER }) as unknown as HidRequest;
    let others = 0;
    for (const controller of controllers()) {
      for (const template of templates(controller)) {
        const card = controller === (CardShareRecordsController as unknown as Class);
        if (!card) others += 1;
        expect([template, auditedClient(from(template))]).toEqual([template,
          card ? {} : { sourceIp: ADDRESS, userAgent: BROWSER }]);
      }
    }
    expect(others).toBeGreaterThan(100);
    expect(templates(CardShareRecordsController as unknown as Class)).toEqual(['/api/v1/card-share/records']);
  });

  it('an unmatched or unknown route keeps both, and the prefix is the one main.ts sets', () => {
    for (const path of [undefined, null, '', '/api/v1/card-shares', '/card-share/records', '/api/v1/x/card-share/records']) {
      expect([path, isPublicCardRoute(path)]).toEqual([path, false]);
    }
    expect(readFileSync(join(__dirname, '../main.ts'), 'utf8')).toContain("app.setGlobalPrefix('api/v1');");
  });
});

jest.mock('jose', () => ({ createRemoteJWKSet: jest.fn(), jwtVerify: jest.fn() }));

import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Controller, Get, Global, type INestApplication, Module, NotFoundException, Post, ValidationPipe } from '@nestjs/common';
import { MODULE_METADATA, PATH_METADATA } from '@nestjs/common/constants';
import { APP_GUARD, APP_INTERCEPTOR, Reflector } from '@nestjs/core';
import type { NestExpressApplication } from '@nestjs/platform-express';
import { Test } from '@nestjs/testing';
import cookieParser from 'cookie-parser';
import request from 'supertest';
import { AppModule } from '../app.module';
import { NotificationOtpClient } from '../auth/notification-otp.client';
import { SecurityGuard } from '../auth/security.guard';
import { TokenService } from '../auth/token.service';
import { TurnstileService } from '../auth/turnstile.service';
import { CardLinksPublicController } from '../card-links/card-links-public.controller';
import { CardLinksModule } from '../card-links/card-links.module';
import { CorrelationMiddleware } from '../common/correlation.middleware';
import { NoAudit, Public } from '../common/decorators';
import { DomainProblem, ProblemDetailsFilter } from '../common/problem';
import type { ActorContext, HidRequest } from '../common/request-context';
import { resetEnvironmentForTests } from '../config/environment';
import { DatabaseService } from '../database/database.service';
import { AuditInterceptor } from './audit.interceptor';
import { AuditService } from './audit.service';
import { auditedClient, isPublicCardRoute } from './audited-client';

// audit.events keeps no network address and no browser for the public card
// routes (0186), and both for every other route. The real guard, interceptor,
// validation, problem filter and audit service, over a database stand-in that
// keeps what is written. Synthetic values only.
const origin = 'https://app.healthidentitydirectory.com';
const ADDRESS = '203.0.113.77';
const BROWSER = 'SyntheticBrowser/1.0 (audit test)';
const TOKEN = 'Q2FyZExpbmtUb2tlbjAxMjM0NTY3ODlBQkNERUZHSEk';
const VIEW_ID = '7e300000-0000-4000-8000-000000000001';
const patient: ActorContext = { kind: 'patient', id: 'patient:ada', subject: 'patient:ada',
  accountId: '70000000-0000-4000-8000-000000000001', patientId: '50000000-0000-4000-8000-000000000001',
  sessionId: '80000000-0000-4000-8000-000000000001', roles: [], permissions: [], platformRoles: [],
  platformPermissions: [], facilityIds: [], facilities: [], authenticationMethod: 'local' } as ActorContext;

/** Below the same path but audited on success too, as a later card route might be. */
@Controller('card-share')
@Public()
class LaterCardController {
  @Get('later/:id') read() { return { ok: true }; }
  @Post('later/:id') refuse() { throw new NotFoundException(); }
}

/** Public as well, and named like it: an ordinary route. */
@Controller()
@Public()
class OtherPublicController {
  @Get('card-shares/:id') read() { return { ok: true }; }
  @Get('other/card-share/:id') nested() { return { ok: true }; }
  @Post('other/:path') refuse() { throw new NotFoundException(); }
  @Get('unaudited') @NoAudit() quiet() { return { ok: true }; }
}

interface Row { action: string; outcome: string; sourceIp: unknown; userAgent: unknown; route: string; status: number }

describe('The network address and browser of an api.* audit row', () => {
  const originalEnvironment = { ...process.env };
  let app: INestApplication;
  let rows: Row[];
  let written: string;
  let answer: (sql: string) => unknown;
  const respond = jest.fn(async (sql: string, values: unknown[] = []) => {
    if (sql.includes('insert into audit.events')) {
      const details = JSON.parse(String(values[16])) as { route: string; status: number };
      rows.push({ action: String(values[8]), outcome: String(values[11]), sourceIp: values[14], userAgent: values[15],
        route: details.route, status: details.status });
      written += JSON.stringify(values);
      return { rows: [] };
    }
    if (sql.includes('platform.control_enabled($1)')) return { rows: [{ enabled: values[0] !== 'maintenance_mode' }] };
    return answer(sql);
  });
  const work = jest.fn(async (_context: unknown, run: (client: unknown) => Promise<unknown>) => run({ query: respond }));
  const database = { query: respond, withTransaction: work, withSystemTransaction: work };
  const tokens = { verify: jest.fn(), verifyCsrf: jest.fn(() => true) };
  const turnstile = { verify: jest.fn() };

  beforeEach(async () => {
    Object.assign(process.env, {
      NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid', CORS_ORIGINS: origin, CARD_LINKS_ENABLED: 'true',
      AUTH_MODE: 'local', AUTH_SIGNING_SECRET: '01234567890123456789012345678901',
      AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456', AUTH_COOKIE_SECURE: 'true',
      NIN_ENCRYPTION_KEY_B64: Buffer.alloc(32, 3).toString('base64'), NIN_KEY_VERSION: 'test-v1',
      OTP_HMAC_KEY_B64: Buffer.alloc(32, 5).toString('base64'),
    });
    resetEnvironmentForTests();
    rows = [];
    written = '';
    answer = () => ({ rows: [] });
    tokens.verify.mockResolvedValue({ actor: patient, claims: {} });
    turnstile.verify.mockResolvedValue(undefined);
    const audit = new AuditService(database as unknown as DatabaseService);
    const provided = [
      { provide: DatabaseService, useValue: database }, { provide: TokenService, useValue: tokens },
      { provide: AuditService, useValue: audit }, { provide: NotificationOtpClient, useValue: {} },
      { provide: TurnstileService, useValue: turnstile },
    ];
    @Global()
    @Module({ providers: provided, exports: provided.map((item) => item.provide) })
    class GlobalStubs {}
    const moduleRef = await Test.createTestingModule({
      imports: [GlobalStubs, CardLinksModule],
      controllers: [LaterCardController, OtherPublicController],
      providers: [
        { provide: APP_GUARD, useFactory: (reflector: Reflector) => new SecurityGuard(reflector,
          tokens as unknown as TokenService, audit, database as unknown as DatabaseService), inject: [Reflector] },
        { provide: APP_INTERCEPTOR, useFactory: (reflector: Reflector) => new AuditInterceptor(reflector, audit),
          inject: [Reflector] },
      ],
    }).compile();
    // As main.ts: the address comes from the proxy's header, bodies of at most 256 KB, the global prefix.
    app = moduleRef.createNestApplication({ logger: false, bodyParser: false });
    const express = app as NestExpressApplication;
    express.set('trust proxy', true);
    express.useBodyParser('json', { limit: 256 * 1024, strict: true, type: ['application/json', 'application/*+json'] });
    app.setGlobalPrefix('api/v1');
    app.use(cookieParser());
    const correlation = new CorrelationMiddleware();
    app.use(correlation.use.bind(correlation));
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true,
      transform: true, exceptionFactory: () => new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.') }));
    app.useGlobalFilters(new ProblemDetailsFilter());
    await app.init();
  });

  afterEach(async () => {
    await app?.close();
    for (const key of Object.keys(process.env)) if (!(key in originalEnvironment)) delete process.env[key];
    Object.assign(process.env, originalEnvironment);
    resetEnvironmentForTests();
  });

  const call = (method: 'get' | 'post', path: string) => request(app.getHttpServer())[method](path)
    .set('X-Forwarded-For', ADDRESS).set('User-Agent', BROWSER).set('Origin', origin);
  const fault = () => { throw Object.assign(new Error('synthetic fault'), { code: 'XX000' }); };

  it.each<[string, 'get' | 'post', string, object | undefined, Record<string, string>, (() => unknown) | undefined, number, string]>([
    ['a field the route does not know (validation)', 'post', 'code', { token: TOKEN, turnstileToken: 't'.repeat(30), other: 1 }, {},
      undefined, 400, 'code'],
    ['no body (validation)', 'post', 'verify', {}, {}, undefined, 400, 'verify'],
    ['no body (validation)', 'post', 'stop', {}, {}, undefined, 400, 'stop'],
    ['another site\'s Origin', 'post', 'verify', { token: TOKEN, code: '123456' }, { Origin: 'https://other.example' }, undefined,
      403, 'verify'],
    ['a malformed link', 'post', 'code', { token: 'short', turnstileToken: 't'.repeat(30) }, {}, undefined, 400, 'code'],
    ['a limit', 'post', 'code', { token: TOKEN, turnstileToken: 't'.repeat(30) }, {},
      () => ({ rows: [{ outcome: 'limited', retry_after_seconds: 60 }] }), 429, 'code'],
    ['a wrong code', 'post', 'verify', { token: TOKEN, code: '123456' }, {},
      () => ({ rows: [{ outcome: 'wrong', attempts_left: 4 }] }), 400, 'verify'],
    ['an ended view', 'get', 'view', undefined, { 'X-Card-View': VIEW_ID }, undefined, 410, 'view'],
    ['a database fault', 'post', 'verify', { token: TOKEN, code: '123456' }, {}, fault, 503, 'verify'],
    ['other letter case and a trailing slash', 'post', 'VERIFY/', {}, {}, undefined, 400, 'verify'],
    ['a query naming another route', 'post', 'verify?path=/api/v1/identity/me', {}, { 'X-Original-URL': '/api/v1/identity/me' },
      undefined, 400, 'verify'],
  ])('leaves both out of a failed public card request: %s', async (_name, method, path, body, headers, database_, status, route) => {
    if (database_) answer = database_;
    const answered = await call(method, `/${path === 'VERIFY/' ? 'API/v1/Card-Share' : 'api/v1/card-share'}/${path}`)
      .set(headers).send(body);
    expect(answered.status).toBe(status);
    expect(rows).toEqual([{ action: `api.card-share.${route}`, outcome: 'failure', sourceIp: null, userAgent: null,
      route: `/api/v1/card-share/${route}`, status }]);
    expect(written).not.toContain(ADDRESS);
    expect(written).not.toContain('SyntheticBrowser');
  });

  it('leaves both out of a success too, on any route below that path', async () => {
    expect((await call('get', '/api/v1/card-share/later/1')).status).toBe(200);
    expect((await call('post', '/api/v1/card-share/LATER/1')).status).toBe(404);
    expect(rows.map((row) => [row.outcome, row.sourceIp, row.userAgent, row.route])).toEqual([
      ['success', null, null, '/api/v1/card-share/later/:id'], ['failure', null, null, '/api/v1/card-share/later/:id']]);
  });

  it('writes no row at all for what never reaches a card route: no such route, a broken body, one too large', async () => {
    expect((await call('get', '/api/v1/card-share/nothing-here')).status).toBe(404);
    expect((await call('get', '/api/v1/card-share')).status).toBe(404);
    expect((await call('get', '/api/v1/card-share/verify')).status).toBe(404);
    expect((await call('post', '/api/v1/card-share/verify').set('Content-Type', 'application/json').send('{"token":')).status).toBe(400);
    expect((await call('post', '/api/v1/card-share/stop').send({ stopToken: 'x'.repeat(300 * 1024) })).status).toBe(413);
    process.env.CARD_LINKS_ENABLED = 'false';
    expect((await call('post', '/api/v1/card-share/verify').send({})).status).toBe(404);
    expect(rows).toEqual([]);
    expect(written).toBe('');
  });

  it('keeps both on every other route, whatever the caller writes in the address: success and failure', async () => {
    const both = { sourceIp: ADDRESS, userAgent: BROWSER };
    // The patient's own card links: the patient is signed in, and this is their own session.
    answer = () => { throw Object.assign(new Error('synthetic fault'), { code: 'XX000' }); };
    expect((await call('get', '/api/v1/identity/me/card-shares').set('Cookie', 'hid_access=session')).status).toBe(503);
    expect((await call('get', '/api/v1/card-shares/1')).status).toBe(200);
    expect((await call('get', '/api/v1/other/card-share/1')).status).toBe(200);
    expect((await call('post', '/api/v1/other/%2Fapi%2Fv1%2Fcard-share%2Fverify?route=/api/v1/card-share/verify')
      .set('X-Original-URL', '/api/v1/card-share/verify')).status).toBe(404);
    expect(rows).toEqual([
      expect.objectContaining({ ...both, outcome: 'failure', route: '/api/v1/identity/me/card-shares' }),
      expect.objectContaining({ ...both, outcome: 'success', route: '/api/v1/card-shares/:id' }),
      expect.objectContaining({ ...both, outcome: 'success', route: '/api/v1/other/card-share/:id' }),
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

  it('exactly those of the card links\' public controller; every other route keeps address and browser', () => {
    const all = controllers();
    expect(all.length).toBeGreaterThan(20);
    const request_ = (path: string) => ({ route: { path }, ip: ADDRESS, header: () => BROWSER }) as unknown as HidRequest;
    let others = 0;
    for (const controller of all) {
      for (const template of templates(controller)) {
        if (controller === (CardLinksPublicController as unknown as Class)) {
          expect([template, auditedClient(request_(template))]).toEqual([template, {}]);
        } else {
          others += 1;
          expect([template, auditedClient(request_(template))]).toEqual([template, { sourceIp: ADDRESS, userAgent: BROWSER }]);
        }
      }
    }
    expect(others).toBeGreaterThan(100);
    expect(templates(CardLinksPublicController as unknown as Class).sort()).toEqual(['availability', 'code', 'end-view', 'stop',
      'verify', 'view'].map((path) => `/api/v1/card-share/${path}`));
  });

  it('an unmatched or unknown route keeps both, and the prefix is the one main.ts sets', () => {
    for (const path of [undefined, null, '', '/api/v1/card-shares', '/card-share/verify', '/api/v1/x/card-share/verify']) {
      expect([path, isPublicCardRoute(path)]).toEqual([path, false]);
    }
    expect(readFileSync(join(__dirname, '../main.ts'), 'utf8')).toContain("app.setGlobalPrefix('api/v1');");
  });
});

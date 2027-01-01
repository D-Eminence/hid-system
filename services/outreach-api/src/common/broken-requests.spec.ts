import 'reflect-metadata';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { connect, type AddressInfo } from 'node:net';
import { join } from 'node:path';
import { gzipSync } from 'node:zlib';
import { type ArgumentsHost, Body, Controller, Module, Param, Post, ValidationPipe } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import type { NestExpressApplication } from '@nestjs/platform-express';
import { IsOptional, validateSync } from 'class-validator';
import {
  answerBrokenBody, failureOf, isCalendarDay, IsCalendarDay, MAX_BODY_LEVELS, originDenied, refuseTooDeep, storable, storableJson,
  tooDeep,
} from './broken-requests';
import { DomainProblem, ProblemDetailsFilter } from './problem';
import { sayWhyNotStarted, StartRefused } from './start-refusal';

/*
 * The same file in identity-api, ehr-api, lab-api, outreach-api, pharmacy-api and ocr-api, like the two files it tests.
 * A change to one copy is a change to all six: copy the files, then set the digests here.
 */
const DIGESTS = {
  'broken-requests.ts': '4b851937b520026436c82e7fc1e9c48be583588a6361fe49afe0b845cb995624',
  'start-refusal.ts': 'b3255a3ac3966fee1b173fd65bff6884a4580b282c9970819cb38a0b9944cf63',
};
const source = (file: string): string => readFileSync(join(__dirname, '..', file), 'utf8');
const nested = (levels: number): string => `{"value":${'['.repeat(levels - 1)}${']'.repeat(levels - 1)}}`;

class Saved {
  @IsOptional()
  value?: unknown;
}

@Controller()
class SaveController {
  @Post('save')
  save(@Body() body: Saved): { saved: boolean } {
    return { saved: body instanceof Saved };
  }

  @Post('save/:name')
  saveNamed(@Param('name') name: string): { name: string } {
    return { name };
  }
}

@Module({ controllers: [SaveController] })
class SaveModule {}

describe('requests that are broken before a route sees them', () => {
  let app: NestExpressApplication;
  let port: number;
  /** The status of every answer the filter gave, also where no one is left to read it. */
  const answered: number[] = [];

  class WatchedFilter extends ProblemDetailsFilter {
    override catch(exception: unknown, host: ArgumentsHost): void {
      super.catch(exception, host);
      answered.push(host.switchToHttp().getResponse<{ statusCode: number }>().statusCode);
    }
  }

  beforeAll(async () => {
    app = await NestFactory.create<NestExpressApplication>(SaveModule, { logger: false, bodyParser: false });
    // As main.ts does; the last test holds main.ts to it.
    app.useBodyParser('json', { limit: 256 * 1024, strict: true, type: ['application/json', 'application/*+json'] });
    app.enableCors({
      origin: (origin: string | undefined, callback: (error: Error | null, allow?: boolean) => void) => {
        if (!origin || origin === 'https://ours.example.test') callback(null, true);
        else callback(originDenied(origin));
      },
    });
    app.use(answerBrokenBody, refuseTooDeep);
    app.useGlobalPipes(new ValidationPipe({ whitelist: true, transform: true }));
    app.useGlobalFilters(new WatchedFilter());
    await app.listen(0, '127.0.0.1');
    port = (app.getHttpServer().address() as AddressInfo).port;
  });

  afterAll(async () => { await app.close(); });

  const send = async (body: string | Buffer, headers: Record<string, string> = {}, method = 'POST', path = '/save') => {
    const answer = await fetch(`http://127.0.0.1:${port}${path}`, {
      method,
      headers: { 'content-type': 'application/json', ...headers },
      ...(method === 'POST' ? { body: typeof body === 'string' ? body : new Uint8Array(body) } : {}),
    });
    const text = await answer.text();
    const { code, detail } = (text ? JSON.parse(text) : {}) as { code?: string; detail?: string };
    return { status: answer.status, code, detail };
  };
  const unreadable = { status: 400, code: 'BAD_REQUEST', detail: "This request can't be read." };

  it.each([
    ['5,000 levels', nested(5_000)],
    ['100,000 levels', nested(100_000)],
    ['one level too many', nested(MAX_BODY_LEVELS + 1)],
  ])('refuses a body of %s', async (_name, body) => {
    expect(await send(body)).toEqual(unreadable);
  });

  it('takes a body of exactly the most levels, which is far more than any body of ours', async () => {
    expect(MAX_BODY_LEVELS).toBe(500);
    expect(await send(nested(MAX_BODY_LEVELS))).toMatchObject({ status: 201 });
  });

  it('tells our own website so too: the answer carries its header', async () => {
    const answer = await fetch(`http://127.0.0.1:${port}/save`, { method: 'POST', body: nested(MAX_BODY_LEVELS + 1),
      headers: { 'content-type': 'application/json', origin: 'https://ours.example.test' } });
    expect([answer.status, answer.headers.get('access-control-allow-origin')]).toEqual([400, 'https://ours.example.test']);
  });

  it('leaves a zero character to the route: some take it out of the text', async () => {
    expect(await send(JSON.stringify({ value: 'a\0b', 'na\0me': ['\0'] }))).toMatchObject({ status: 201 });
    expect(await send('{}', {}, 'POST', '/save/a%00b')).toMatchObject({ status: 201 });
    expect(await send('{}', {}, 'POST', '/save?q=%00')).toMatchObject({ status: 201 });
  });

  it('refuses a body that says it is packed and is not, or is cut off, and takes a packed one', async () => {
    const packed = gzipSync(JSON.stringify({ value: 'x'.repeat(5_000) }));
    expect(await send('{"value":1}', { 'content-encoding': 'gzip' })).toEqual(unreadable);
    expect(await send(packed.subarray(0, 30), { 'content-encoding': 'gzip' })).toEqual(unreadable);
    expect(await send(packed, { 'content-encoding': 'gzip' })).toMatchObject({ status: 201 });
  });

  it('answers what it already answered as before', async () => {
    expect(await send('{"value":')).toMatchObject({ status: 400, code: 'BAD_REQUEST' });
    expect((await send('{"value":')).detail).not.toBe(unreadable.detail);
    expect(await send(JSON.stringify({ value: 'x'.repeat(300_000) }))).toMatchObject({ status: 413, code: 'PAYLOAD_TOO_LARGE' });
    expect(await send('{"value":1}', { 'content-encoding': 'zip' })).toMatchObject({ status: 415, code: 'UNSUPPORTED_MEDIA_TYPE' });
    expect(await send('{"value":1}', { 'content-type': 'application/json; charset=klingon' }))
      .toMatchObject({ status: 415, code: 'UNSUPPORTED_MEDIA_TYPE' });
  });

  it('refuses a browser on another website, also when it only asks first, and serves ours', async () => {
    const other = { status: 403, code: 'ORIGIN_DENIED', detail: 'Request origin is not allowed' };
    const origin = 'https://other.example.test';
    expect(await send('{}', { origin })).toEqual(other);
    expect(await send('', { origin, 'access-control-request-method': 'POST' }, 'OPTIONS')).toEqual(other);
    expect(await send('{}', { origin: 'https://ours.example.test' })).toMatchObject({ status: 201 });
    expect(await send('{}')).toMatchObject({ status: 201 });
  });

  it('names a website that it refused once in the log, and no more than twenty of them', async () => {
    const written = jest.spyOn(process.stdout, 'write').mockImplementation(() => true);
    try {
      const long = `https://${'x'.repeat(300)}.example.test`;
      for (const origin of ['https://second.example.test', 'https://second.example.test', long]) await send('{}', { origin });
      for (let number = 0; number < 30; number += 1) await send('{}', { origin: `https://number-${number}.example.test` });
      const lines = written.mock.calls.map(([line]) => String(line)).filter((line) => line.includes('hid.origin_denied'));
      expect(lines.slice(0, 2)).toEqual(['{"event":"hid.origin_denied","origin":"https://second.example.test"}\n',
        `{"event":"hid.origin_denied","origin":"${long.slice(0, 200)}"}\n`]);
      // The test before this one had the first of the twenty.
      expect(lines).toHaveLength(19);
    } finally {
      written.mockRestore();
    }
  });

  it('does not count a phone that goes away in the middle of a body as a fault of the service', async () => {
    answered.length = 0;
    const socket = connect(port, '127.0.0.1');
    socket.write('POST /save HTTP/1.1\r\nhost: a\r\ncontent-type: application/json\r\ncontent-length: 500\r\n\r\n{"value":1');
    await new Promise((next) => setTimeout(next, 50));
    socket.destroy();
    for (let tries = 0; answered.length === 0 && tries < 100; tries += 1) await new Promise((next) => setTimeout(next, 20));
    expect(answered).toEqual([400]);
  });

  it("leaves an error that is not the sender's alone", () => {
    const withStatus = (status: number): Error => Object.assign(new Error('x'), { status });
    const noMemory = Object.assign(withStatus(400), { code: 'Z_MEM_ERROR' });
    for (const error of [new Error('x'), withStatus(500), withStatus(413), noMemory, new DomainProblem(400, 'OWN', 'x'), 'x', null]) {
      const next = jest.fn();
      answerBrokenBody(error, {} as never, {} as never, next);
      expect(next).toHaveBeenCalledWith(error);
    }
  });

  it('finds nothing wrong with what is not a list or an object', () => {
    for (const body of [undefined, null, 'x', 1, true, {}, []]) expect(tooDeep(body)).toBe(false);
  });
});

describe('what the database refuses to store', () => {
  const refusal = (code: string, detail?: string): Error => Object.assign(new Error('synthetic'), { code, detail });

  it.each([
    ['a zero character in a text', refusal('22021')],
    ['a zero character in JSON', refusal('22P05', '\\u0000 cannot be converted to text.')],
    ['the first half of an emoji in JSON', refusal('22P02', 'Unicode high surrogate must not follow a high surrogate.')],
    ['the second half of an emoji in JSON', refusal('22P02', 'Unicode low surrogate must follow a high surrogate.')],
  ])('is answered as a field that is wrong: %s', (_name, error) => {
    expect(failureOf(error)).toBeInstanceOf(DomainProblem);
    // The database's own error stays with it, for the log.
    expect(failureOf(error)).toMatchObject({ status: 400, code: 'VALIDATION_FAILED', message: 'One or more request fields are invalid.', cause: error });
  });

  it('and every other error stays as it is', () => {
    for (const error of [refusal('22P02', 'Token "x" is invalid.'), refusal('22P02'), refusal('22008'), refusal('40001'), new Error('x'), 'x', null,
      new DomainProblem(409, 'CONFLICT', 'x')]) expect(failureOf(error)).toBe(error);
  });

  it('can be made storable, for a row that must be saved whatever the request held', () => {
    expect(storable('a\0b \ud83d c \ude00 \ud83d\ude00')).toBe('a\ufffdb \ufffd c \ufffd \ud83d\ude00');
    expect([storable(null), storable(undefined), storable(5)]).toEqual([null, undefined, 5]);
    expect(storableJson({ text: '\0', list: ['\ud83d', { deep: 'x\0' }, 1, null, true], left: undefined }))
      .toBe('{"text":"\ufffd","list":["\ufffd",{"deep":"x\ufffd"},1,null,true]}');
  });

  it('at the end of every transaction of this service', () => {
    const database = source('database/database.service.ts');
    expect(database.match(/query\('rollback'\)/gi)?.length).toBe(database.match(/throw failureOf\(error\)/g)?.length);
  });
});

describe('a day', () => {
  it('exists, in four, two and two figures', () => {
    for (const day of ['2026-02-28', '2028-02-29', '0001-01-01', '9999-12-31']) expect([day, isCalendarDay(day)]).toEqual([day, true]);
    for (const day of ['2026-02-29', '2026-02-30', '2026-13-01', '2026-00-10', '2026-01-00', '9999-99-99', '0000-01-01', '2026-1-1', '2026-01-01T00:00:00Z',
      ' 2026-01-01', '2026-01-01\n', '', 20260101, null, undefined, ['2026-01-01']]) expect([day, isCalendarDay(day)]).toEqual([day, false]);
  });

  it('is asked of a field in the same way, with its own words or the usual ones', () => {
    class Days {
      @IsCalendarDay() from: unknown = '2026-02-30';
      @IsCalendarDay({ message: 'own words' }) to: unknown = '2026-02-30';
      @IsCalendarDay() day: unknown = '2026-02-28';
    }
    expect(validateSync(new Days()).map(({ constraints }) => Object.values(constraints ?? {})))
      .toEqual([['from must be a real date (YYYY-MM-DD)'], ['own words']]);
  });
});

describe('a service that refuses to start', () => {
  const say = (error: Error): string => {
    const written = jest.spyOn(process.stderr, 'write').mockImplementation(() => true);
    try {
      expect(() => sayWhyNotStarted(error)).toThrow(error);
      return written.mock.calls.map(([line]) => String(line)).join('');
    } finally {
      written.mockRestore();
    }
  };

  it('gives its own reason in one line, and never the text of another error', () => {
    expect(say(new StartRefused('CORS_ORIGINS: required'))).toBe('{"event":"hid.start_refused","reason":"CORS_ORIGINS: required"}\n');
    expect(say(new Error('password=secret'))).toBe('');
  });
});

describe('the service itself', () => {
  it('has the same two files as the other five', () => {
    for (const [file, digest] of Object.entries(DIGESTS)) {
      expect([file, createHash('sha256').update(source(`common/${file}`)).digest('hex')]).toEqual([file, digest]);
    }
  });

  it('uses them: after the body parsers and the website check, and when it does not start', () => {
    const main = source('main.ts').replace(/\s+/g, ' ');
    const at = main.indexOf('app.use(answerBrokenBody, refuseTooDeep);');
    expect(at).toBeGreaterThan(main.lastIndexOf('app.useBodyParser('));
    expect(at).toBeGreaterThan(main.lastIndexOf(' json({'));
    expect(at).toBeGreaterThan(main.indexOf('app.enableCors('));
    expect(main).toContain('else callback(originDenied(origin));');
    expect(main).toContain('void bootstrap().catch(sayWhyNotStarted);');
  });

  const startWith = (settings: NodeJS.ProcessEnv): Error => {
    const before = process.env;
    let refusal: unknown;
    try {
      process.env = settings;
      jest.isolateModules(() => {
        const { getEnvironment } = require('../config/environment') as { getEnvironment: () => unknown };
        try { getEnvironment(); } catch (error) { refusal = error; }
      });
    } finally {
      process.env = before;
    }
    return refusal as Error;
  };
  const addresses = [...new Set(source('config/environment.ts').match(/\b[A-Z][A-Z0-9_]*_URL\b/g))];

  it.each(['production', 'development'])('says which address in its settings is unreadable, and not what it holds (%s)', (mode) => {
    expect(addresses).toContain('DATABASE_URL');
    for (const held of ['postgresql://made-up:pa#ss/word@db.internal:5432/hid', 'made-up.internal', '']) {
      const refusal = startWith({ NODE_ENV: mode, ...Object.fromEntries(addresses.map((name) => [name, held])) });
      expect([held, refusal.constructor.name]).toEqual([held, 'StartRefused']);
      expect(refusal.message).toContain('DATABASE_URL');
      expect(refusal.message).not.toMatch(/made-up|pa#ss/);
    }
  });
});

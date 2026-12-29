import * as nest from '@nestjs/common';
import { Body, Controller, Param, Post, Query, ValidationPipe, type ValidationError } from '@nestjs/common';
import { PATH_METADATA, ROUTE_ARGS_METADATA } from '@nestjs/common/constants';
import { IsString } from 'class-validator';
import { readdirSync, readFileSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';

// What the compiler records as the type of every route's body, query and param must be a type the global request
// validation (main.ts) can pass. A `type Body = ...` beside the imported decorator Body is recorded as the decorator
// itself, and then every write with a body answers 400 VALIDATION_FAILED before the controller runs, which a test
// that calls the controller's methods never sees. The same goes for a class with no validation decorator on any
// field. The same file is in every service that has controllers.

/** The fault itself, for the second test: the name of the imported decorator, at the top of the file. */
type Body = Record<string, unknown>;
type Constructor = new (...args: never[]) => object;
type Kind = 'body' | 'query' | 'param';
// Nest's RouteParamtypes: the parameters the global pipes are applied to.
const KINDS: Readonly<Record<string, Kind>> = { 3: 'body', 4: 'query', 5: 'param' };
const source = resolve(__dirname, '..');

/** The validation of main.ts, answering its errors instead of throwing a problem. */
class Refusal extends Error { constructor(readonly errors: ValidationError[]) { super('refused'); } }
const pipe = new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true, transform: true,
  transformOptions: { enableImplicitConversion: false }, exceptionFactory: (errors) => new Refusal(errors) });

/** Why the validation refuses every value of a recorded type, or null when a value of it can pass. */
async function refusedWhatever(type: Kind, metatype: unknown): Promise<string | null> {
  if (typeof metatype === 'function') {
    const decorator = Object.entries(nest).find(([, exported]) => exported === metatype)?.[0];
    if (decorator) return `recorded as ${decorator} of @nestjs/common`;
  }
  try {
    await pipe.transform({}, { type, metatype: metatype as Constructor, data: undefined });
    return null;
  } catch (error) {
    // A DTO refuses {} by its fields; a type with nothing to validate refuses the value itself.
    const refusal = error instanceof Refusal ? error.errors : undefined;
    if (refusal && !refusal.some((entry) => entry.constraints?.unknownValue)) return null;
    return `recorded as ${(metatype as Constructor).name || String(metatype)}, which has no validated field`;
  }
}

/** Each route parameter the validation always refuses, as "Controller.method body: why", and how many were checked. */
async function check(controllers: readonly Constructor[]): Promise<{ refused: string[]; checked: number }> {
  const refused: string[] = [];
  let checked = 0;
  for (const controller of controllers) {
    const names = new Set<string>();
    for (let level = controller.prototype as object; level && level !== Object.prototype;
      level = Object.getPrototypeOf(level) as object) Object.getOwnPropertyNames(level).forEach((name) => names.add(name));
    for (const name of names) {
      const parameters = Reflect.getMetadata(ROUTE_ARGS_METADATA, controller, name) as
        Record<string, { index: number; data?: unknown }> | undefined;
      const types = Reflect.getMetadata('design:paramtypes', controller.prototype as object, name) as unknown[] | undefined;
      for (const [id, { index, data }] of Object.entries(parameters ?? {})) {
        const kind = KINDS[id.split(':')[0] ?? ''];
        if (!kind) continue;
        checked += 1;
        const where = `${controller.name}.${name} ${kind}${typeof data === 'string' ? ` ${data}` : ''}`;
        const why = types ? await refusedWhatever(kind, types[index]) : 'no type was recorded (emitDecoratorMetadata)';
        if (why) refused.push(`${where}: ${why}`);
      }
    }
  }
  return { refused, checked };
}

/**
 * jose ships ES modules only, which this jest does not load, and no type depends on it. Not every service has it, and
 * one that has it must not get a virtual mock: jest keeps module ids between test files, so that mock goes unused
 * once another test has loaded the real module's path.
 */
function mockJose(): void {
  try { require.resolve('jose'); } catch { return; }
  jest.doMock('jose', () => ({ createRemoteJWKSet: jest.fn(), jwtVerify: jest.fn(), SignJWT: jest.fn() }));
}

/** Every controller class of the service's own source, and how many `@Controller` the source has. */
function serviceControllers(): { controllers: Constructor[]; declared: number } {
  mockJose();
  const controllers = new Set<Constructor>();
  let declared = 0;
  for (const file of readdirSync(source, { recursive: true, encoding: 'utf8' })) {
    if (!file.endsWith('.ts') || file.endsWith('.spec.ts') || file.endsWith('.d.ts')) continue;
    const found = readFileSync(join(source, file), 'utf8').match(/^@Controller\(/gm)?.length ?? 0;
    if (found === 0) continue;
    declared += found;
    const exported = Object.values(jest.requireActual<Record<string, unknown>>(`./${relative(__dirname, join(source, file))}`));
    for (const value of exported) {
      if (typeof value === 'function' && Reflect.hasOwnMetadata(PATH_METADATA, value)) controllers.add(value as Constructor);
    }
  }
  return { controllers: [...controllers], declared };
}

describe('the types recorded for route bodies, queries and params', () => {
  it('can all pass the global request validation', async () => {
    const { controllers, declared } = serviceControllers();
    expect(declared).toBeGreaterThan(0);
    // One that is not exported, or not loaded, would go unchecked.
    expect(controllers).toHaveLength(declared);
    expect((await check(controllers)).refused).toEqual([]);
  });

  it('are refused by this check when one is a decorator or has nothing to validate', async () => {
    const faulty = (() => {
      class Unvalidated { value?: string; }
      class Validated { @IsString() value!: string; }
      @Controller('request-types-probe')
      class Probe {
        @Post('a') decorator(@Body() body: Body) { return body; }
        @Post('b') unvalidated(@Body() body: Unvalidated, @Query() query: Unvalidated) { return [body, query]; }
        @Post('c/:id') sound(@Body() body: Validated, @Query() query: Record<string, unknown>, @Param('id') id: string) {
          return [body, query, id];
        }
      }
      return Probe;
    })();
    expect(await check([faulty])).toEqual({ checked: 6, refused: [
      'Probe.decorator body: recorded as Body of @nestjs/common',
      'Probe.unvalidated query: recorded as Unvalidated, which has no validated field',
      'Probe.unvalidated body: recorded as Unvalidated, which has no validated field',
    ] });
  });
});

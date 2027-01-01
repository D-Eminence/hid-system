import { ValidateBy, type ValidationOptions } from 'class-validator';
import type { NextFunction, Request, Response } from 'express';
import { DomainProblem } from './problem';

/*
 * Requests that are broken in themselves. That is the sender's fault, so the answer is a 4xx. Left alone they become an
 * unknown error: a 500, and a hid.server_problem line that the alarm counts. Nothing that a route can use is refused.
 *
 * The same file in every service with a public address; broken-requests.spec.ts holds the copies equal by their digest.
 */

/** How many lists and objects of a body may lie inside each other. No body of ours comes near it; from about 1,300 it broke. */
export const MAX_BODY_LEVELS = 500;

const unreadable = (): DomainProblem => new DomainProblem(400, 'BAD_REQUEST', "This request can't be read.");
const isHolder = (value: unknown): value is object => typeof value === 'object' && value !== null;

/** Thousands of lists inside each other exhaust the stack where the fields are checked. This goes level by level. */
export function tooDeep(body: unknown): boolean {
  let holders = [body].filter(isHolder);
  for (let level = 0; holders.length > 0; level += 1) {
    if (level >= MAX_BODY_LEVELS) return true;
    holders = holders.flatMap((holder): unknown[] => Object.values(holder)).filter(isHolder);
  }
  return false;
}

/**
 * After the body parsers. They mark each fault of the sender with status 400, but the filter knows only those that also
 * have a `type`: not a body that says it is packed and isn't, or one whose sender went away in the middle of it. When the
 * memory ran out while unpacking it is marked with 400 too, and that is our fault.
 */
export function answerBrokenBody(error: unknown, _request: Request, _response: Response, next: NextFunction): void {
  const { status, type, code } = (isHolder(error) ? error : {}) as { status?: unknown; type?: unknown; code?: unknown };
  const broken = status === 400 && type !== 'entity.parse.failed' && code !== 'Z_MEM_ERROR' && !(error instanceof DomainProblem);
  next(broken ? unreadable() : error);
}

/** After the body parsers and the website check, so that the answer carries its headers. */
export function refuseTooDeep(request: Request, _response: Response, next: NextFunction): void {
  next(tooDeep(request.body) ? unreadable() : undefined);
}

const originsTold = new Set<string>();

/**
 * A browser on a website that isn't ours. The request goes no further, as before; only the answer is no longer a 500.
 * The alarm no longer rings when an address of ours is missing in CORS_ORIGINS, so the log names each address once.
 */
export function originDenied(origin: string): DomainProblem {
  if (originsTold.size < 20 && !originsTold.has(origin)) {
    originsTold.add(origin);
    process.stdout.write(`${JSON.stringify({ event: 'hid.origin_denied', origin: origin.slice(0, 200) })}\n`);
  }
  return new DomainProblem(403, 'ORIGIN_DENIED', 'Request origin is not allowed');
}

/**
 * For the end of every transaction: the error to throw on. PostgreSQL stores no zero character (22021 in a text, 22P05 in
 * JSON) and no half of an emoji in JSON (22P02 with this detail). Such a text can only have come with the request: a text of
 * ours, or of a service that we ask, goes through storable() first. Whatever a route takes out of a text by itself never gets
 * here.
 */
export function failureOf(error: unknown): unknown {
  const { code, detail } = (isHolder(error) ? error : {}) as { code?: unknown; detail?: unknown };
  const unstorable = code === '22021' || code === '22P05'
    || (code === '22P02' && typeof detail === 'string' && /^Unicode (?:high|low) surrogate must/.test(detail));
  return unstorable
    ? Object.assign(new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.'), { cause: error })
    : error;
}

/**
 * A text as the database can store it: U+FFFD, the sign for an unreadable character, in the place of each zero character and
 * half emoji. For a row that must be saved whatever the request held (an audit row), and for a text that didn't come with the
 * request (a model's answer, the text read from a file): neither may refuse the request.
 */
export function storable<T>(value: T): T {
  return typeof value === 'string' ? value.replace(/[\0\p{Cs}]/gu, '\uFFFD') as T : value;
}

/** JSON of which every text is storable. */
export function storableJson(value: object): string {
  return JSON.stringify(value, (_key, part: unknown) => storable(part));
}

/** Whether a text is a day that exists, as YYYY-MM-DD: not 2026-02-30, and not the year 0, which PostgreSQL doesn't know. */
export function isCalendarDay(value: unknown): value is string {
  if (typeof value !== 'string' || !/^(?!0000)\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const time = Date.parse(`${value}T00:00:00Z`);
  return !Number.isNaN(time) && new Date(time).toISOString().startsWith(value);
}

export function IsCalendarDay(options?: ValidationOptions): PropertyDecorator {
  return ValidateBy({ name: 'isCalendarDay', validator: {
    validate: isCalendarDay,
    defaultMessage: (field) => `${field?.property ?? 'The day'} must be a real date (YYYY-MM-DD)`,
  } }, options);
}

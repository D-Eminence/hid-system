/**
 * One card's answer on the admin dashboard: its data, or why it cannot be
 * read now as a fixed code (never an upstream message, ARN or id).
 */
export type Section<Data> = { state: 'ok'; data: Data } | { state: 'unavailable'; reason: string };

/** A refusal with a fixed code that the section reports as its reason. */
export class SectionUnavailable extends Error {
  constructor(readonly code: string) { super(code); this.name = 'SectionUnavailable'; }
}

export const ok = <Data>(data: Data): Section<Data> => ({ state: 'ok', data });
export const unavailable = <Data = never>(reason: string): Section<Data> => ({ state: 'unavailable', reason });

const ACCESS_DENIED = new Set(['AccessDeniedException', 'AccessDenied', 'UnauthorizedOperation', 'AuthorizationError',
  'UnrecognizedClientException', 'ExpiredTokenException', 'InvalidClientTokenId', 'NotAuthorized']);
const NOT_FOUND = new Set(['ParameterNotFound', 'NoSuchKey', 'NoSuchBucket', 'NotFoundException', 'ResourceNotFoundException',
  'ClusterNotFoundException']);
// S3 says SlowDown.
const THROTTLED = new Set(['ThrottlingException', 'Throttling', 'TooManyRequestsException', 'LimitExceededException',
  'SlowDown']);
const TIMEOUT = new Set(['AbortError', 'TimeoutError', 'RequestTimeout', 'RequestTimeoutException']);

/** The fixed code for a failed read: never the upstream message, which can name ARNs or accounts. */
export function failureCode(error: unknown): string {
  if (error instanceof SectionUnavailable) return error.code;
  const name = typeof error === 'object' && error !== null && 'name' in error ? String((error as { name: unknown }).name) : '';
  const code = typeof error === 'object' && error !== null && 'code' in error ? String((error as { code: unknown }).code) : '';
  if (ACCESS_DENIED.has(name)) return 'AWS_ACCESS_DENIED';
  if (NOT_FOUND.has(name)) return 'NOT_FOUND';
  if (THROTTLED.has(name)) return 'AWS_THROTTLED';
  if (TIMEOUT.has(name) || code === 'ETIMEDOUT') return 'TIMEOUT';
  if (name === 'CredentialsProviderError') return 'AWS_CREDENTIALS_UNAVAILABLE';
  // PostgreSQL: the count functions refuse or are not there yet.
  if (code === '42501') return 'DATABASE_PERMISSION_DENIED';
  if (code === '42883' || code === '3F000' || code === '42P01') return 'DATABASE_NOT_MIGRATED';
  // A SQLSTATE always has a digit; Node's own five-letter codes (EPIPE, EPERM) are not database failures.
  if (/^(?=[A-Z]*[0-9])[0-9A-Z]{5}$/.test(code) || name === 'ServiceUnavailableException' || name === 'UnauthorizedException') {
    return 'DATABASE_UNAVAILABLE';
  }
  return 'UPSTREAM_UNAVAILABLE';
}

/**
 * Runs one section's read; whatever it throws becomes that section's fixed reason. With a deadline, a read that has
 * not answered by then is TIMEOUT: the section answers at the deadline whatever the read is still waiting for, and
 * the signal it was given is aborted so its AWS calls stop.
 */
export async function section<Data>(read: (signal: AbortSignal) => Promise<Data>, deadlineMs?: number): Promise<Section<Data>> {
  const controller = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  const late = deadlineMs === undefined ? undefined : new Promise<never>((_resolve, reject) => {
    timer = setTimeout(() => {
      controller.abort();
      reject(new SectionUnavailable('TIMEOUT'));
    }, deadlineMs);
  });
  try {
    const reading = read(controller.signal);
    return ok(await (late ? Promise.race([reading, late]) : reading));
  } catch (error) {
    return unavailable(controller.signal.aborted ? 'TIMEOUT' : failureCode(error));
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

/**
 * A value kept for a fixed time per key. Concurrent reads share one load; a
 * load that throws is not kept (the next read tries again).
 */
export class TtlCache<Value> {
  private readonly entries = new Map<string, { expiresAt: number; value: Promise<Value> }>();
  constructor(private readonly ttlMs: number, private readonly now: () => number = () => Date.now()) {}

  get(key: string, load: () => Promise<Value>): Promise<Value> {
    const hit = this.entries.get(key);
    if (hit && hit.expiresAt > this.now()) return hit.value;
    const value = load();
    this.entries.set(key, { expiresAt: this.now() + this.ttlMs, value });
    value.catch(() => { if (this.entries.get(key)?.value === value) this.entries.delete(key); });
    return value;
  }

  clear(): void { this.entries.clear(); }
}

export const round = (value: number, places: number) => {
  const factor = 10 ** places;
  return Math.round(value * factor) / factor;
};

export const isoOrNull = (value: unknown): string | null => {
  if (value instanceof Date) return Number.isNaN(value.getTime()) ? null : value.toISOString();
  if (typeof value === 'string' && value.length <= 64 && !Number.isNaN(Date.parse(value))) return new Date(value).toISOString();
  return null;
};

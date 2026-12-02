/**
 * The only tags an event may carry, each with the shape its value must have.
 * A value that does not match is dropped (scrub.ts), so a mistaken call site
 * cannot send a name, an identifier or free text as a tag.
 */

/**
 * A fixed problem or abnormality code: OTP_SEND_FAILED, INTERNAL_ERROR,
 * ECONNREFUSED. It starts with a letter, so an all-digit value (an 11-digit
 * NIN, a phone number, a 6-digit OTP) is never taken for a code; a numeric
 * SQLSTATE travels only in the `sqlstate` tag.
 */
export const CODE_PATTERN = /^[A-Z][A-Z0-9_]{1,63}$/;
/** A PostgreSQL SQLSTATE: five digits or upper-case letters. */
export const SQLSTATE_PATTERN = /^[0-9A-Z]{5}$/;
/** A correlation id is sent only when it is UUID-shaped (a caller may supply its own). */
export const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/** An HTTP status number. */
const STATUS_PATTERN = /^[1-5][0-9]{2}$/;
/** A Sentry cron monitor slug. */
export const MONITOR_SLUG_PATTERN = /^[a-z0-9][a-z0-9-]{0,63}$/;

const MAX_TAG_LENGTH = 200;
const anyText = (value: string) => value.length > 0 && value.length <= MAX_TAG_LENGTH;

export const TAG_RULES = {
  service: anyText,
  release_id: anyText,
  /** An Express route template (`/api/v1/patients/:pid`), never a concrete URL. */
  route: anyText,
  code: (value: string) => CODE_PATTERN.test(value),
  sqlstate: (value: string) => SQLSTATE_PATTERN.test(value),
  status: (value: string) => STATUS_PATTERN.test(value),
  correlation_id: (value: string) => UUID_PATTERN.test(value),
} as const satisfies Record<string, (value: string) => boolean>;

export type AllowedTag = keyof typeof TAG_RULES;

/** Per-event facts a caller may attach to a report; each is checked against TAG_RULES. */
export interface ReportTags {
  /** An Express route template, never a concrete URL. */
  route?: string;
  /** HTTP status number. */
  status?: number;
  /** A fixed code (CODE_PATTERN). */
  code?: string;
  /** A PostgreSQL SQLSTATE. */
  sqlstate?: string;
  /** Sent only when UUID-shaped. */
  correlationId?: string;
}

/** The checked tag map for a capture context; anything that does not match its rule is left out. */
export function checkedTags(tags: ReportTags | undefined): Record<string, string> {
  const out: Record<string, string> = {};
  if (!tags) return out;
  const candidates: Array<[AllowedTag, unknown]> = [
    ['route', tags.route],
    ['status', typeof tags.status === 'number' && Number.isInteger(tags.status) ? String(tags.status) : undefined],
    ['code', tags.code],
    ['sqlstate', tags.sqlstate],
    ['correlation_id', tags.correlationId],
  ];
  for (const [name, value] of candidates) {
    if (typeof value === 'string' && TAG_RULES[name](value)) out[name] = value;
  }
  return out;
}

/**
 * The SQLSTATE of a node-postgres error (or of the error a domain problem
 * wraps as its `cause`), never its message. A pg DatabaseError carries a
 * `severity`; other errors with a five-letter `code` are not taken as one.
 */
export function sqlStateOf(error: unknown): string | undefined {
  for (const candidate of [error, causeOf(error)]) {
    if (typeof candidate !== 'object' || candidate === null) continue;
    const { code, severity } = candidate as { code?: unknown; severity?: unknown };
    if (typeof code === 'string' && SQLSTATE_PATTERN.test(code) && typeof severity === 'string') return code;
  }
  return undefined;
}

function causeOf(error: unknown): unknown {
  try {
    return typeof error === 'object' && error !== null ? (error as { cause?: unknown }).cause : undefined;
  } catch {
    return undefined;
  }
}

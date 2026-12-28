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
const MAX_TAG_LENGTH = 200;
/** A PostgreSQL SQLSTATE: five digits or upper-case letters. */
export const SQLSTATE_PATTERN = /^[0-9A-Z]{5}$/;
/**
 * An Express route template: one or more "/segment" parts, each either a
 * literal of lower-case letters and hyphens that starts with a letter (`api`,
 * `open-patient`, `operations`), a version (`v1`, `v12`) or a parameter
 * (`:pid`, `:patientId`), and nothing else. Every literal segment of the
 * seven APIs' controllers has that shape. A literal never carries a digit
 * (except a version), an upper-case letter, a dot, an underscore, `@`, `+` or
 * a space, so a Health ID (`HID-7K9M2PQR`), a capitalised or dotted name
 * (`Adaeze`, `adaeze.okonkwo`), an email, a NIN, a phone number and any UUID
 * are refused; a UUID-shaped segment is also refused by itself (UUID_SEGMENT),
 * which covers the all-letter max UUID (`ffffffff-ffff-ffff-ffff-ffffffffffff`).
 * Free text, a query string, a trailing or doubled slash and a wildcard are
 * refused too, so a call site that passes something other than
 * `req.route.path` cannot send it as a tag. The root route is "/".
 *
 * A shape cannot tell an all-lower-case single word typed by a person from a
 * literal route segment (`/search/adaeze` and `/search/patients` look the
 * same), so the guarantee against those still rests on the only source being
 * `req.route.path` (routeTemplateOfRequest).
 */
export const ROUTE_PATTERN = /^(?:\/|(?:\/(?:[a-z][a-z-]{0,63}|v[0-9]{1,2}|:[A-Za-z][A-Za-z0-9_]{0,63}))+)$/;
/** A UUID of any version or variant, in either case, as one path segment. */
const UUID_SEGMENT = /(?:^|\/)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}(?:\/|$)/i;

/** True for an Express route template of the shape ROUTE_PATTERN describes, at most 200 characters. */
export function isRouteTemplate(value: string): boolean {
  return value.length <= MAX_TAG_LENGTH && ROUTE_PATTERN.test(value) && !UUID_SEGMENT.test(value);
}

const anyText = (value: string) => value.length > 0 && value.length <= MAX_TAG_LENGTH;

export const TAG_RULES = {
  service: anyText,
  release_id: anyText,
  /** An Express route template (`/api/v1/patients/:pid`), never a concrete URL (ROUTE_PATTERN). */
  route: isRouteTemplate,
  code: (value: string) => CODE_PATTERN.test(value),
  sqlstate: (value: string) => SQLSTATE_PATTERN.test(value),
} as const satisfies Record<string, (value: string) => boolean>;

export type AllowedTag = keyof typeof TAG_RULES;

/**
 * Per-event facts a caller may attach to a report; each is checked against
 * TAG_RULES. There is deliberately no correlation id (a pseudonymous key that
 * joins an event to a patient's request) and no status (every event still
 * sent is an unexpected 500 or a crash).
 */
export interface ReportTags {
  /** An Express route template, never a concrete URL. */
  route?: string;
  /** A fixed code (CODE_PATTERN). */
  code?: string;
  /** A PostgreSQL SQLSTATE. */
  sqlstate?: string;
}

/** The checked tag map for a capture context; anything that does not match its rule is left out. */
export function checkedTags(tags: ReportTags | undefined): Record<string, string> {
  const out: Record<string, string> = {};
  if (!tags) return out;
  const candidates: Array<[AllowedTag, unknown]> = [
    ['route', tags.route],
    ['code', tags.code],
    ['sqlstate', tags.sqlstate],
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

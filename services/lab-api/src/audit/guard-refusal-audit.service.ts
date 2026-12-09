import {
  HttpException,
  Inject,
  Injectable,
  Logger,
  type OnModuleDestroy,
  type OnModuleInit,
  Optional,
} from '@nestjs/common';
import { randomUUID } from 'node:crypto';
import { isIP } from 'node:net';
import { DomainProblem } from '../common/problem';
import type { ActorContext, HidRequest } from '../common/request-context';
import { type AuditEventInput, AuditService } from './audit.service';

/**
 * How many rows guard refusals write (#258, 7426112096). A window is a fixed
 * span of time. In each, one caller's refusals write at most `perCaller` rows,
 * and the callers of each kind at most `perWindow`: accounts Identity
 * authenticated have one budget and addresses another, so a flood of 401s
 * cannot spend the rows an account's refusals need. Every refusal past those
 * is counted, and each count is written as one row when its window ends: one
 * for each caller that had a row this window, and one for each kind's other
 * callers. So a window writes at most 2 * (2 * perWindow + 1) rows, and the
 * counters held in memory are bounded the same way.
 */
export interface RefusalAuditLimits {
  perCaller: number;
  perWindow: number;
  windowMs: number;
  /**
   * How long a refusal waits for its own row before it is answered (the row
   * is still written after, or its failure logged). The default when absent.
   */
  writeBudgetMs?: number;
}

export const DEFAULT_REFUSAL_AUDIT_LIMITS: Readonly<Required<RefusalAuditLimits>> = { perCaller: 10, perWindow: 600, windowMs: 60_000,
  writeBudgetMs: 200 };
export const REFUSAL_AUDIT_LIMITS = Symbol('REFUSAL_AUDIT_LIMITS');
/** The clock the windows run on (milliseconds); Date.now unless a test gives its own. */
export const REFUSAL_AUDIT_CLOCK = Symbol('REFUSAL_AUDIT_CLOCK');

/** The action of the row that counts the refusals a window did not write. */
export const SUPPRESSED_REFUSALS_ACTION = 'auth.refusal.suppressed';

/** A UUID as PostgreSQL's uuid type takes it, in its canonical form. */
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
/** A problem code as lab-api and Identity write them; anything else is stored as UNRECOGNIZED_CODE. */
const CODE = /^[A-Z][A-Z0-9_]{1,63}$/;
/** A count keeps at most this many codes by name; the rest are counted as OTHER. */
const MAX_CODES = 16;
/** The accounts' all-callers count names at most this many accounts; any more sets accountsTruncated. */
const MAX_LISTED_ACCOUNTS = 50;
const MAX_ACTION_LENGTH = 160;

type CallerKind = 'account' | 'address';

/**
 * Who a refusal is counted against: the account Identity named, else the
 * address the request came from (an IPv6 address by its /64, which one
 * subscriber or host usually holds whole). `any-account` and `any-address`
 * count the refusals of callers that had no row once their kind's rows for
 * the window were spent.
 */
export interface Caller {
  kind: CallerKind | 'any-account' | 'any-address';
  actor?: Pick<ActorContext, 'kind' | 'subject' | 'accountId'>;
  sourceIp?: string;
  /** An IPv6 caller's /64, as `2001:db8:1:2::/64`. */
  addressPrefix?: string;
}

interface Tally {
  caller: Caller;
  written: number;
  suppressed: number;
  codes: Map<string, number>;
  correlationId?: string;
  /** For `any-account`: the accounts it counted, at most MAX_LISTED_ACCOUNTS. */
  accountIds?: Set<string>;
  accountsTruncated?: boolean;
}

/** The refusals a window counted for one caller (or for callers of one kind), as its row reports them. */
export interface SuppressedRefusals {
  caller: Caller;
  suppressed: number;
  codes: Record<string, number>;
  correlationId?: string;
  accountIds?: string[];
  accountsTruncated?: boolean;
  windowStartedAt: number;
  windowEndedAt: number;
}

/**
 * The key a caller's refusals are counted under: `account:<id>`, else
 * `address:<IPv4>` or `address:<IPv6 /64>`, an IPv4-mapped IPv6 address
 * being its IPv4 address.
 */
export function callerOf(actor: Pick<ActorContext, 'kind' | 'subject' | 'accountId'> | undefined, ip: string | undefined):
  { key: string; caller: Caller } {
  if (actor) {
    return { key: `account:${actor.accountId}`,
      caller: { kind: 'account', actor: { kind: actor.kind, subject: actor.subject, accountId: actor.accountId } } };
  }
  const address = ip?.replace(/%.*$/, '').toLowerCase();
  if (!address || isIP(address) !== 6) return { key: `address:${address || 'unknown'}`, caller: { kind: 'address', sourceIp: ip } };
  const groups = ipv6Groups(address);
  if (groups.slice(0, 5).every((group) => group === 0) && groups[5] === 0xffff) {
    const ipv4 = groups.slice(6).flatMap((group) => [group >> 8, group & 0xff]).join('.');
    return { key: `address:${ipv4}`, caller: { kind: 'address', sourceIp: ip } };
  }
  const addressPrefix = `${groups.slice(0, 4).map((group) => group.toString(16)).join(':')}::/64`;
  return { key: `address:${addressPrefix}`, caller: { kind: 'address', sourceIp: ip, addressPrefix } };
}

/** A valid IPv6 address's eight 16-bit groups (a trailing dotted IPv4 part being the last two). */
function ipv6Groups(address: string): number[] {
  const parse = (part: string) => (part === '' ? [] : part.split(':').flatMap((group) => {
    if (!group.includes('.')) return [parseInt(group, 16)];
    const [a = 0, b = 0, c = 0, d = 0] = group.split('.').map(Number);
    return [(a << 8) | b, (c << 8) | d];
  }));
  const [head = '', tail] = address.split('::') as [string, string | undefined];
  const front = parse(head);
  if (tail === undefined) return front;
  const back = parse(tail);
  return [...front, ...Array<number>(8 - front.length - back.length).fill(0), ...back];
}

/**
 * The window arithmetic, with no I/O. The map holds only callers that had a
 * row written this window (at most perWindow of each kind). A caller in the
 * map is always counted against itself, so its count row names it; a refusal
 * from any other caller once its kind's rows are spent is counted against
 * `any-account` (which lists the accounts) or `any-address`.
 */
export class RefusalRateLimiter {
  private windowStartedAt: number;
  private readonly written: Record<CallerKind, number> = { account: 0, address: 0 };
  private readonly callers = new Map<string, Tally>();
  private overflow: Record<CallerKind, Tally> = RefusalRateLimiter.overflows();

  constructor(private readonly limits: RefusalAuditLimits, private readonly now: () => number) {
    this.windowStartedAt = now();
  }

  /** Whether this refusal gets its own row; when not, it is counted. */
  admit(key: string, caller: Caller, code: string, correlationId: string): boolean {
    const kind: CallerKind = caller.kind === 'account' ? 'account' : 'address';
    const tally = this.callers.get(key);
    if (this.written[kind] < this.limits.perWindow && (tally?.written ?? 0) < this.limits.perCaller) {
      if (tally) tally.written += 1;
      else this.callers.set(key, { ...RefusalRateLimiter.tally(caller), written: 1 });
      this.written[kind] += 1;
      return true;
    }
    const into = tally ?? this.overflow[kind];
    into.suppressed += 1;
    const name = into.codes.has(code) || into.codes.size < MAX_CODES ? code : 'OTHER';
    into.codes.set(name, (into.codes.get(name) ?? 0) + 1);
    into.correlationId = correlationId;
    const accountId = caller.actor?.accountId;
    if (into.accountIds && accountId && !into.accountIds.has(accountId)) {
      if (into.accountIds.size < MAX_LISTED_ACCOUNTS) into.accountIds.add(accountId);
      else into.accountsTruncated = true;
    }
    return false;
  }

  /** When the current window ends, by the windows' clock. */
  endsAt(): number {
    return this.windowStartedAt + this.limits.windowMs;
  }

  /** Ends the window when its time is up (or now, with `force`), returning what it counted. */
  roll(force = false): SuppressedRefusals[] {
    const now = this.now();
    if (!force && now < this.windowStartedAt + this.limits.windowMs) return [];
    const ended = [...this.callers.values(), this.overflow.account, this.overflow.address]
      .filter((tally) => tally.suppressed > 0)
      .map((tally) => ({ caller: tally.caller, suppressed: tally.suppressed, codes: Object.fromEntries(tally.codes),
        correlationId: tally.correlationId,
        ...(tally.accountIds ? { accountIds: [...tally.accountIds], accountsTruncated: tally.accountsTruncated === true } : {}),
        windowStartedAt: this.windowStartedAt, windowEndedAt: now }));
    this.callers.clear();
    this.overflow = RefusalRateLimiter.overflows();
    this.written.account = 0;
    this.written.address = 0;
    this.windowStartedAt = now;
    return ended;
  }

  private static tally(caller: Caller): Tally {
    return { caller, written: 0, suppressed: 0, codes: new Map() };
  }

  private static overflows(): Record<CallerKind, Tally> {
    return { account: { ...RefusalRateLimiter.tally({ kind: 'any-account' }), accountIds: new Set() },
      address: RefusalRateLimiter.tally({ kind: 'any-address' }) };
  }
}

/** A 4xx the guard refused with, by its status and code; anything else (a 503, a bug) is not a refusal. */
export function guardRefusal(error: unknown): { status: number; code: string } | undefined {
  if (!(error instanceof HttpException)) return undefined;
  const status = error.getStatus();
  if (status < 400 || status > 499) return undefined;
  const code = error instanceof DomainProblem ? error.code : `HTTP_${status}`;
  return { status, code: CODE.test(code) ? code : 'UNRECOGNIZED_CODE' };
}

/**
 * lab-api's guard runs before its audit interceptor, so a request the guard
 * refuses (401, 403 FACILITY_ACCESS_DENIED, 403 PERMISSION_DENIED, and any
 * other 4xx it or Identity answers) wrote no lab-api row (#258, 7426112096).
 * AuditedLabSecurityGuard hands each refusal here, which writes one ids-only
 * row for it, rate-limited per caller (RefusalRateLimiter).
 *
 * The row: `auth.refusal.<the route's audit action>`, outcome `denied`,
 * resource type `authentication`, source system `lab-api`, the caller's
 * address, and details { status, code, method, route } (the route's path
 * template, never its values). The actor's ids when Identity authenticated
 * one; the facility, membership and organization only when the guard bound
 * the actor to the facility (a 403 PERMISSION_DENIED). Otherwise a facility
 * id the request named goes in details.requestedFacilityId, and a 401 is a
 * `system` row with no actor, as Identity's and ehr-api's guards write theirs.
 * A UUID in the path's :patientId goes in details.requestedPatientId, never in
 * patient_id. Never the body, the query, a header's text or a name.
 *
 * A refusal's row never changes the refusal: a failure to write it is logged
 * (its SQLSTATE, never its text) and the refusal is answered as it was. Nor
 * does it hold the refusal up: the refusal waits for its row at most
 * writeBudgetMs (then the row is written after it), and never for a window's
 * count rows, which are written off the request path. Rows
 * for requests the guard admits stay fail-closed (a 503 when the interceptor's
 * row cannot be written).
 */
@Injectable()
export class GuardRefusalAuditService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(GuardRefusalAuditService.name);
  private readonly limits: RefusalAuditLimits;
  private readonly limiter: RefusalRateLimiter;
  private readonly now: () => number;
  /** Set for the current window's end while the service runs (between onModuleInit and onModuleDestroy). */
  private timer?: ReturnType<typeof setTimeout>;
  private running = false;
  /** The rows of ended windows' counts, written one after another off the request path. */
  private counting: Promise<void> = Promise.resolve();
  /** Refusal rows still being written after their refusal was answered. */
  private readonly pending = new Set<Promise<void>>();

  constructor(
    private readonly audit: AuditService,
    @Optional() @Inject(REFUSAL_AUDIT_LIMITS) limits?: RefusalAuditLimits,
    @Optional() @Inject(REFUSAL_AUDIT_CLOCK) now?: () => number,
  ) {
    this.limits = limits ?? DEFAULT_REFUSAL_AUDIT_LIMITS;
    this.now = now ?? Date.now;
    this.limiter = new RefusalRateLimiter(this.limits, this.now);
  }

  /** Writes each window's counts when it ends, though no refusal follows. */
  onModuleInit(): void {
    this.running = true;
    this.schedule();
  }

  /** Waits for the refusal rows still being written, and writes the current window's counts, before the database pool closes. */
  async onModuleDestroy(): Promise<void> {
    this.running = false;
    if (this.timer) clearTimeout(this.timer);
    await Promise.all([...this.pending]);
    await this.flush(true);
  }

  /**
   * The row for a request the guard refused with `error`, or a count of it;
   * `action` gives the route's audit action. Never throws; an error that is
   * not a 4xx is not recorded. It waits for the row at most writeBudgetMs,
   * and never for an ended window's counts, which are written off the
   * request path: a refusal's answer does not wait on the audit database.
   */
  async record(request: HidRequest, action: () => string, error: unknown): Promise<void> {
    const refusal = guardRefusal(error);
    if (!refusal) return;
    try {
      void this.flush();
      const actor = request.actor ?? request.authenticatedActor;
      const { key, caller } = callerOf(actor, request.ip);
      if (!this.limiter.admit(key, caller, refusal.code, request.correlationId)) return;
      const written = this.write(this.refusalEvent(request, actor, action(), refusal),
        { message: 'Guard refusal audit row was not written', ...refusal });
      this.pending.add(written);
      void written.finally(() => this.pending.delete(written));
      if (!(await this.settlesWithin(written, this.limits.writeBudgetMs ?? DEFAULT_REFUSAL_AUDIT_LIMITS.writeBudgetMs))) {
        this.logger.warn({ message: 'Guard refusal answered before its audit row was written', ...refusal,
          correlationId: request.correlationId, waitedMs: this.limits.writeBudgetMs ?? DEFAULT_REFUSAL_AUDIT_LIMITS.writeBudgetMs });
      }
    } catch (failure) {
      this.warn(request.correlationId, { message: 'Guard refusal audit row was not written', ...refusal }, failure);
    }
  }

  /**
   * Ends the window if its time is up (every window, with `force`) and queues
   * its count rows after any still being written. The promise settles once
   * they are all written or logged; it never rejects. A refusal does not
   * wait for it.
   */
  flush(force = false): Promise<void> {
    const endsAt = this.limiter.endsAt();
    const ended = this.limiter.roll(force);
    if (this.limiter.endsAt() !== endsAt) this.schedule();
    if (ended.length > 0) {
      this.counting = this.counting.then(async () => {
        for (const count of ended) {
          await this.write(this.suppressedEvent(count), { message: 'Guard refusal count row was not written', suppressed: count.suppressed });
        }
      }).catch((failure: unknown) => {
        this.warn('none', { message: 'Guard refusal count rows were not written', counts: ended.length }, failure);
      });
    }
    return this.counting;
  }

  /**
   * Sets the timer for the current window's end, by the windows' own clock
   * (a refusal can end a window, and so start the next, at any time), so a
   * window's counts are written when it ends though no refusal follows. A
   * timer that fires before the clock reaches the end only sets itself again.
   */
  private schedule(): void {
    if (!this.running) return;
    if (this.timer) clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      void this.flush();
      this.schedule();
    }, Math.max(1, this.limiter.endsAt() - this.now()));
    this.timer.unref();
  }

  /** Whether `work` (which never rejects) settles within `ms`. */
  private async settlesWithin(work: Promise<void>, ms: number): Promise<boolean> {
    let timer: ReturnType<typeof setTimeout> | undefined;
    const late = new Promise<false>((resolve) => { timer = setTimeout(() => resolve(false), ms); });
    try {
      return await Promise.race([work.then(() => true), late]);
    } finally {
      clearTimeout(timer);
    }
  }

  private refusalEvent(request: HidRequest, actor: ActorContext | undefined, action: string,
    refusal: { status: number; code: string }): AuditEventInput {
    // Only a facility the guard bound the actor to is the row's facility; a header is only what the request named.
    const assignment = actor?.facility;
    const requestedFacilityId = request.header('x-facility-id');
    const requestedPatientId = request.params?.patientId;
    const details = {
      status: refusal.status,
      code: refusal.code,
      method: request.method,
      route: typeof request.route?.path === 'string' ? request.route.path : 'unresolved',
      ...(!assignment && typeof requestedFacilityId === 'string' && UUID.test(requestedFacilityId) ? { requestedFacilityId } : {}),
      ...(typeof requestedPatientId === 'string' && UUID.test(requestedPatientId) ? { requestedPatientId } : {}),
    };
    const common = {
      correlationId: request.correlationId,
      action: `auth.refusal.${action}`.slice(0, MAX_ACTION_LENGTH),
      resourceType: 'authentication',
      outcome: 'denied' as const,
      sourceIp: request.ip,
      details,
      sourceSystem: 'lab-api',
    };
    if (!actor) return { ...common, actorType: 'system', provenance: 'system' };
    return {
      ...common,
      actorType: actor.kind === 'patient' ? 'patient' : 'staff',
      actorSubject: actor.subject,
      actorAccountId: actor.accountId,
      actorMembershipId: assignment?.membershipId,
      organizationId: assignment?.organizationId,
      facilityId: assignment?.id,
    };
  }

  private suppressedEvent(count: SuppressedRefusals): AuditEventInput {
    const actor = count.caller.actor;
    const common = {
      correlationId: count.correlationId ?? randomUUID(),
      action: SUPPRESSED_REFUSALS_ACTION,
      resourceType: 'authentication',
      outcome: 'denied' as const,
      sourceIp: count.caller.sourceIp,
      details: {
        suppressed: count.suppressed,
        caller: count.caller.kind,
        ...(count.caller.addressPrefix ? { addressPrefix: count.caller.addressPrefix } : {}),
        codes: count.codes,
        ...(count.accountIds ? { accountIds: count.accountIds, accountsTruncated: count.accountsTruncated === true } : {}),
        windowStartedAt: new Date(count.windowStartedAt).toISOString(),
        windowEndedAt: new Date(count.windowEndedAt).toISOString(),
        perCallerLimit: this.limits.perCaller,
        perWindowLimit: this.limits.perWindow,
      },
      sourceSystem: 'lab-api',
    };
    if (!actor) return { ...common, actorType: 'system', provenance: 'system' };
    return { ...common, actorType: actor.kind === 'patient' ? 'patient' : 'staff', actorSubject: actor.subject,
      actorAccountId: actor.accountId };
  }

  private async write(event: AuditEventInput, logged: Readonly<Record<string, string | number>>): Promise<void> {
    try {
      await this.audit.recordRefusal(event);
    } catch (failure) {
      this.warn(event.correlationId, logged, failure);
    }
  }

  /** The failure's SQLSTATE and kind, never its text: a driver message can carry SQL, identifiers or PHI. */
  private warn(correlationId: string, logged: Readonly<Record<string, string | number>>, failure: unknown): void {
    const sqlState = typeof failure === 'object' && failure !== null ? (failure as { code?: unknown }).code : undefined;
    this.logger.warn({
      ...logged,
      correlationId,
      sqlState: typeof sqlState === 'string' && /^[0-9A-Z]{5}$/.test(sqlState) ? sqlState : 'none',
      failure: failure instanceof Error ? failure.constructor.name : 'unknown',
    });
  }
}

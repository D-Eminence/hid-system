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
import { DomainProblem } from '../common/problem';
import type { ActorContext, HidRequest } from '../common/request-context';
import { type AuditEventInput, AuditService } from './audit.service';

/**
 * How many rows guard refusals write (#258, 7426112096). A window is a fixed
 * span of time; in each, one caller's refusals write at most `perCaller` rows
 * and all callers' at most `perWindow`. Every refusal past those is counted,
 * and each count is written as one row when its window ends. So a window
 * writes at most perWindow + perWindow / perCaller + 1 rows, and the
 * counters held in memory are bounded the same way.
 */
export interface RefusalAuditLimits {
  perCaller: number;
  perWindow: number;
  windowMs: number;
}

export const DEFAULT_REFUSAL_AUDIT_LIMITS: Readonly<RefusalAuditLimits> = { perCaller: 10, perWindow: 600, windowMs: 60_000 };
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
const MAX_ACTION_LENGTH = 160;

/** Who a refusal is counted against: the account Identity named, else the address the request came from. */
interface Caller {
  kind: 'account' | 'address' | 'any';
  actor?: Pick<ActorContext, 'kind' | 'subject' | 'accountId'>;
  sourceIp?: string;
}

interface Tally {
  caller: Caller;
  written: number;
  suppressed: number;
  codes: Map<string, number>;
  correlationId?: string;
}

/** The refusals a window counted for one caller (or for all, `kind: 'any'`), as its row reports them. */
export interface SuppressedRefusals {
  caller: Caller;
  suppressed: number;
  codes: Record<string, number>;
  correlationId?: string;
  windowStartedAt: number;
  windowEndedAt: number;
}

/**
 * The window arithmetic, with no I/O. The map holds only callers that had a
 * row written this window (at most perWindow); a refusal from any other caller
 * once the window's rows are spent is counted against `any`.
 */
export class RefusalRateLimiter {
  private windowStartedAt: number;
  private written = 0;
  private readonly callers = new Map<string, Tally>();
  private overflow: Tally = RefusalRateLimiter.tally({ kind: 'any' });

  constructor(private readonly limits: RefusalAuditLimits, private readonly now: () => number) {
    this.windowStartedAt = now();
  }

  /** Whether this refusal gets its own row; when not, it is counted. */
  admit(key: string, caller: Caller, code: string, correlationId: string): boolean {
    const tally = this.callers.get(key);
    if (this.written < this.limits.perWindow && (tally?.written ?? 0) < this.limits.perCaller) {
      if (tally) tally.written += 1;
      else this.callers.set(key, { ...RefusalRateLimiter.tally(caller), written: 1 });
      this.written += 1;
      return true;
    }
    const into = tally && tally.written >= this.limits.perCaller ? tally : this.overflow;
    into.suppressed += 1;
    const name = into.codes.has(code) || into.codes.size < MAX_CODES ? code : 'OTHER';
    into.codes.set(name, (into.codes.get(name) ?? 0) + 1);
    into.correlationId = correlationId;
    return false;
  }

  /** Ends the window when its time is up (or now, with `force`), returning what it counted. */
  roll(force = false): SuppressedRefusals[] {
    const now = this.now();
    if (!force && now < this.windowStartedAt + this.limits.windowMs) return [];
    const ended = [...this.callers.values(), this.overflow]
      .filter((tally) => tally.suppressed > 0)
      .map((tally) => ({ caller: tally.caller, suppressed: tally.suppressed, codes: Object.fromEntries(tally.codes),
        correlationId: tally.correlationId, windowStartedAt: this.windowStartedAt, windowEndedAt: now }));
    this.callers.clear();
    this.overflow = RefusalRateLimiter.tally({ kind: 'any' });
    this.written = 0;
    this.windowStartedAt = now;
    return ended;
  }

  private static tally(caller: Caller): Tally {
    return { caller, written: 0, suppressed: 0, codes: new Map() };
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
 * (its SQLSTATE, never its text) and the refusal is answered as it was. Rows
 * for requests the guard admits stay fail-closed (a 503 when the interceptor's
 * row cannot be written).
 */
@Injectable()
export class GuardRefusalAuditService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(GuardRefusalAuditService.name);
  private readonly limits: RefusalAuditLimits;
  private readonly limiter: RefusalRateLimiter;
  private timer?: ReturnType<typeof setInterval>;

  constructor(
    private readonly audit: AuditService,
    @Optional() @Inject(REFUSAL_AUDIT_LIMITS) limits?: RefusalAuditLimits,
    @Optional() @Inject(REFUSAL_AUDIT_CLOCK) now?: () => number,
  ) {
    this.limits = limits ?? DEFAULT_REFUSAL_AUDIT_LIMITS;
    this.limiter = new RefusalRateLimiter(this.limits, now ?? Date.now);
  }

  /** Writes each window's counts when it ends, though no refusal follows. */
  onModuleInit(): void {
    this.timer = setInterval(() => { void this.flush(); }, this.limits.windowMs);
    this.timer.unref();
  }

  /** Writes the current window's counts before the database pool closes. */
  async onModuleDestroy(): Promise<void> {
    if (this.timer) clearInterval(this.timer);
    await this.flush(true);
  }

  /**
   * The row for a request the guard refused with `error`, or a count of it;
   * `action` gives the route's audit action. Never throws; an error that is
   * not a 4xx is not recorded.
   */
  async record(request: HidRequest, action: () => string, error: unknown): Promise<void> {
    const refusal = guardRefusal(error);
    if (!refusal) return;
    try {
      await this.flush();
      const actor = request.actor ?? request.authenticatedActor;
      const caller: Caller = actor
        ? { kind: 'account', actor: { kind: actor.kind, subject: actor.subject, accountId: actor.accountId } }
        : { kind: 'address', sourceIp: request.ip };
      const key = actor ? `account:${actor.accountId}` : `address:${request.ip ?? 'unknown'}`;
      if (!this.limiter.admit(key, caller, refusal.code, request.correlationId)) return;
      await this.write(this.refusalEvent(request, actor, action(), refusal),
        { message: 'Guard refusal audit row was not written', ...refusal });
    } catch (failure) {
      this.warn(request.correlationId, { message: 'Guard refusal audit row was not written', ...refusal }, failure);
    }
  }

  /** Writes the counts of a window that has ended (every window's, with `force`). Never throws. */
  async flush(force = false): Promise<void> {
    for (const count of this.limiter.roll(force)) {
      await this.write(this.suppressedEvent(count), { message: 'Guard refusal count row was not written', suppressed: count.suppressed });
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
        codes: count.codes,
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

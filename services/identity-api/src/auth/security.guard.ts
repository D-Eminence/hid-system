import {
  CanActivate,
  ExecutionContext,
  HttpException,
  Injectable,
  Optional,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import type { Request } from 'express';
import { AuditService } from '../audit/audit.service';
import { DatabaseService } from '../database/database.service';
import { getEnvironment } from '../config/environment';
import {
  ACCOUNT_ONLY_ALLOWED,
  DELEGATED_BROWSER_REQUEST,
  ENDED_OUTREACH_MEMBERSHIP_WAITS,
  FACILITY_OPTIONAL,
  PUBLIC_ROUTE,
  PATIENT_ALLOWED,
  PATIENT_ONLY,
  REQUIRED_PERMISSIONS,
  SIGNED_OUT_ALLOWED,
} from '../common/decorators';
import { DomainProblem } from '../common/problem';
import type { HidRequest } from '../common/request-context';
import { isStaffProduct, NoActiveFacilityMembershipProblem } from './product-gate';
import { TokenService } from './token.service';
import { WorkloadAuthService } from './workload-auth.service';

const SAFE_METHODS = new Set(['GET', 'HEAD', 'OPTIONS']);

/**
 * Whether an account's only standing at a facility is a volunteer's membership
 * that was ended. The role exists at outreach groups only (0115).
 */
export const ENDED_OUTREACH_MEMBERSHIP_SQL = `select
         exists (select 1 from identity.staff_facility_memberships membership
                  where membership.account_id = $1::uuid
                    and membership.facility_id = $2::uuid
                    and membership.membership_role = 'outreach_volunteer'
                    and not membership.active
                    and membership.migration_hold_reason is null)
         and not exists (select 1 from identity.staff_facility_memberships membership
                          where membership.account_id = $1::uuid
                            and membership.facility_id = $2::uuid
                            and membership.active) as ended`;

/** A refusal that means "no valid sign-in": 401, nothing else. */
function unauthenticated(error: unknown): boolean {
  return error instanceof HttpException && error.getStatus() === 401;
}

@Injectable()
export class SecurityGuard implements CanActivate {
  private readonly environment = getEnvironment();
  private readonly allowedOrigins = new Set(this.environment.CORS_ORIGINS.split(',').map((origin) => origin.trim()));

  constructor(
    private readonly reflector: Reflector,
    private readonly tokens: TokenService,
    private readonly audit: AuditService,
    private readonly database: DatabaseService,
    // Optional so a guard built without it (older test harnesses) keeps the
    // strict behaviour: every cookie POST must prove Origin and CSRF.
    @Optional() private readonly workloadAuth?: WorkloadAuthService,
  ) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const request = context.switchToHttp().getRequest<HidRequest>();
    if (this.metadata<boolean>(PUBLIC_ROUTE, context)) return true;

    try {
      const signedIn = await this.signedIn(request, this.metadata<boolean>(SIGNED_OUT_ALLOWED, context) === true);
      // A route that answers a browser with no live sign-in (SignedOutAllowed): admitted with no actor.
      if (!signedIn) return true;
      const { verified, transport } = signedIn;
      request.actor = verified.actor;
      request.authTransport = transport;
      // Identity's own token (AUTH_MODE=local): its product and id, for SX-6's renewal.
      if (this.environment.AUTH_MODE === 'local') {
        const claims = verified.claims as { product?: unknown; jti?: unknown };
        if (isStaffProduct(claims.product)) request.sessionProduct = claims.product;
        if (typeof claims.jti === 'string') request.accessTokenId = claims.jti;
      }
      await this.enforceRuntimeControls(request);
      if (verified.actor.kind === 'patient' && !this.metadata<boolean>(PATIENT_ALLOWED, context)) {
        throw new DomainProblem(403, 'PATIENT_SCOPE_DENIED', 'This operation requires workforce authorization');
      }
      // A patient-only route refuses any other session here, before a handler
      // runs, so the refusal is answered and audited as one (A9).
      if (verified.actor.kind !== 'patient' && this.metadata<boolean>(PATIENT_ONLY, context)) {
        throw new DomainProblem(403, 'PATIENT_SESSION_REQUIRED', 'An active patient session is required');
      }
      // Q88-2: an account-only session reaches "Start an outreach group",
      // accepting an outreach invitation (0179) and the session routes they
      // need, nothing else.
      if (verified.actor.accountOnly && this.metadata<boolean>(ACCOUNT_ONLY_ALLOWED, context) !== true) {
        throw await this.endedOutreachMembership(request, context) ?? new NoActiveFacilityMembershipProblem();
      }
      if (transport === 'cookie' && !SAFE_METHODS.has(request.method)
        && !(await this.delegatedSafeBrowserRequest(request, context))) {
        this.assertCookieMutationSecurity(request, verified.claims);
      }

      const facilityOptional = this.metadata<boolean>(FACILITY_OPTIONAL, context);
      const facilityId = request.header('x-facility-id');
      if (!facilityOptional) {
        if (!facilityId || !this.uuid(facilityId)) {
          throw new DomainProblem(400, 'FACILITY_REQUIRED', 'A valid X-Facility-ID header is required');
        }
        const assignment = verified.actor.facilities.find((candidate) => candidate.id === facilityId);
        if (!assignment) {
          throw await this.endedOutreachMembership(request, context)
            ?? new DomainProblem(403, 'FACILITY_ACCESS_DENIED', 'The actor is not active at this facility');
        }
        request.facilityId = facilityId;
        request.actor = {
          ...verified.actor,
          facility: assignment,
          roles: assignment.roles,
          role: assignment.roles[0],
          permissions: assignment.permissions,
        };
      } else if (facilityId && verified.actor.facilityIds.includes(facilityId)) {
        request.facilityId = facilityId;
        const assignment = verified.actor.facilities.find((candidate) => candidate.id === facilityId);
        if (assignment) {
          request.actor = {
            ...verified.actor,
            facility: assignment,
            roles: assignment.roles,
            role: assignment.roles[0],
            permissions: assignment.permissions,
          };
        }
      }

      const required = this.metadata<readonly string[]>(REQUIRED_PERMISSIONS, context) ?? [];
      const available = new Set([
        ...(request.actor?.permissions ?? []),
        ...(request.actor?.platformPermissions ?? []),
      ]);
      const missing = required.filter((permission) => !available.has(permission));
      if (missing.length > 0) throw new DomainProblem(403, 'PERMISSION_DENIED', 'Required permission is missing');
      return true;
    } catch (error) {
      if (request.actor && request.facilityId) {
        await this.audit.record({
          correlationId: request.correlationId,
          actorType: request.actor.kind === 'patient' ? 'patient' : 'staff',
          actorSubject: request.actor.subject,
          actorAccountId: request.actor.accountId,
          actorMembershipId: request.actor.facility?.membershipId,
          organizationId: request.actor.facility?.organizationId,
          facilityId: request.facilityId,
          action: 'security.authorization',
          resourceType: 'http-request',
          outcome: 'denied',
          sourceIp: request.ip,
          userAgent: request.header('user-agent'),
          details: { method: request.method, route: this.routeTemplate(request) },
        });
      } else if (request.actor) {
        await this.audit.record({
          correlationId: request.correlationId,
          actorType: request.actor.kind === 'patient' ? 'patient' : 'staff',
          actorSubject: request.actor.subject,
          actorAccountId: request.actor.accountId,
          action: 'auth.authorization.denied',
          resourceType: 'authentication',
          outcome: 'denied',
          sourceIp: request.ip,
          userAgent: request.header('user-agent'),
          details: { method: request.method, route: this.routeTemplate(request) },
        });
      } else {
        await this.audit.record({
          correlationId: request.correlationId,
          actorType: 'system',
          action: 'security.authorization.denied',
          resourceType: 'authentication',
          outcome: 'denied',
          sourceIp: request.ip,
          userAgent: request.header('user-agent'),
          details: { method: request.method, route: this.routeTemplate(request) },
          provenance: 'system',
        });
      }
      if (error instanceof DomainProblem) throw error;
      throw new DomainProblem(401, 'AUTHENTICATION_REQUIRED', 'Valid authentication is required');
    }
  }

  /**
   * The request's verified access token. On a SignedOutAllowed route only, a
   * request with no access token, or one that does not verify (401), is no
   * sign-in (undefined) rather than a refusal; any other fault still throws.
   */
  private async signedIn(request: HidRequest, signedOutAllowed: boolean): Promise<{
    verified: Awaited<ReturnType<TokenService['verify']>>; transport: 'bearer' | 'cookie' } | undefined> {
    try {
      const { token, transport } = this.extractToken(request);
      return { verified: await this.tokens.verify(token), transport };
    } catch (error) {
      if (signedOutAllowed && unauthenticated(error)) return undefined;
      throw error;
    }
  }

  /**
   * On EndedOutreachMembershipWaits routes only: the 401 for a volunteer whose
   * membership of the requested group was ended (0179), whether they work
   * nowhere else, help another group or work at a hospital. Undefined for
   * anybody else (never a member, a hold, another role, still active there),
   * whose 403 stays.
   */
  private async endedOutreachMembership(request: HidRequest, context: ExecutionContext): Promise<DomainProblem | undefined> {
    const facilityId = request.header('x-facility-id');
    if (this.metadata<boolean>(ENDED_OUTREACH_MEMBERSHIP_WAITS, context) !== true
      || !request.actor?.accountId || !facilityId || !this.uuid(facilityId)) return undefined;
    const result = await this.database.query<{ ended: boolean }>(ENDED_OUTREACH_MEMBERSHIP_SQL,
      [request.actor.accountId, facilityId]);
    if (result.rows[0]?.ended !== true) return undefined;
    return new DomainProblem(401, 'OUTREACH_MEMBERSHIP_ENDED', 'You are no longer part of this outreach group');
  }

  private async enforceRuntimeControls(request: HidRequest): Promise<void> {
    const actor = request.actor;
    if (!actor) throw new DomainProblem(401, 'AUTHENTICATION_REQUIRED', 'Valid authentication is required');

    const isPlatformAdmin = actor.platformPermissions?.includes('platform.admin.access') ?? false;
    if (isPlatformAdmin) return;

    const maintenance = await this.controlEnabled('maintenance_mode');
    if (maintenance) {
      throw new DomainProblem(503, 'PLATFORM_MAINTENANCE', 'HID is temporarily in maintenance mode');
    }

    const portalControl = actor.kind === 'patient'
      ? 'patient_portal_enabled'
      : 'provider_portal_enabled';
    if (!(await this.controlEnabled(portalControl))) {
      throw new DomainProblem(423, 'PLATFORM_PORTAL_DISABLED', 'This portal is temporarily disabled');
    }
  }

  private async controlEnabled(controlKey: string): Promise<boolean> {
    try {
      const result = await this.database.query<{ enabled: boolean }>(
        'select platform.control_enabled($1) as enabled',
        [controlKey],
      );
      return result.rows[0]?.enabled === true;
    } catch (error) {
      if (isDatabaseError(error) && error.code === '55000') {
        if (String((error as { message?: unknown }).message ?? '').startsWith('PLATFORM_CONTROL_DISABLED:')) return false;
        throw new DomainProblem(503, 'PLATFORM_CONTROL_UNAVAILABLE', 'Platform runtime controls are unavailable');
      }
      throw error;
    }
  }

  private extractToken(request: HidRequest): { token: string; transport: 'bearer' | 'cookie' } {
    const authorization = request.header('authorization');
    if (authorization?.startsWith('Bearer ')) {
      const token = authorization.slice('Bearer '.length).trim();
      if (token) return { token, transport: 'bearer' };
    }
    const cookies = (request as Request & { cookies?: unknown }).cookies;
    if (typeof cookies === 'object' && cookies !== null) {
      const token = (cookies as Record<string, unknown>)[this.environment.AUTH_COOKIE_NAME];
      if (typeof token === 'string' && token) return { token, transport: 'cookie' };
    }
    throw new DomainProblem(401, 'AUTHENTICATION_REQUIRED', 'Valid authentication is required');
  }

  /**
   * EHR, OCR, Lab, Pharmacy and Outreach authorize the browser request they
   * serve by POSTing to Identity with the browser's cookie. Origin and CSRF
   * protect browser writes, but a same-origin browser GET carries neither, so
   * on a delegation route the browser method the service reports decides
   * whether the write check applies. The report counts only on a route marked
   * for delegation and only once the calling workload has authenticated here;
   * an unauthenticated caller, an unsafe or missing method, or any failure
   * leaves the write check in force. A skip is recorded on the request so the
   * route can refuse to authorize a write on the strength of a reported read.
   */
  private async delegatedSafeBrowserRequest(request: HidRequest, context: ExecutionContext): Promise<boolean> {
    const reported = request.header('x-hid-original-method');
    if (this.metadata<boolean>(DELEGATED_BROWSER_REQUEST, context) !== true || !this.workloadAuth
      || !reported || !SAFE_METHODS.has(reported)) return false;
    try {
      await this.workloadAuth.authenticateService(request.header('x-hid-internal-caller'),
        request.header('x-hid-service-authorization'), request.header('x-hid-service-token'));
      request.delegatedBrowserMethod = reported;
      return true;
    } catch {
      return false;
    }
  }

  private assertCookieMutationSecurity(request: HidRequest, claims: Parameters<TokenService['verifyCsrf']>[0]): void {
    const origin = request.header('origin');
    if (!origin || !this.allowedOrigins.has(origin)) {
      throw new DomainProblem(403, 'ORIGIN_DENIED', 'Request origin is not allowed');
    }
    const cookies = (request as Request & { cookies?: unknown }).cookies;
    const cookieRecord = typeof cookies === 'object' && cookies !== null ? cookies as Record<string, unknown> : {};
    const csrfCookie = cookieRecord[`${this.environment.AUTH_COOKIE_NAME}_csrf`];
    const csrfHeader = request.header('x-csrf-token');
    if (!this.tokens.verifyCsrf(
      claims,
      typeof csrfCookie === 'string' ? csrfCookie : undefined,
      csrfHeader,
    )) {
      throw new DomainProblem(403, 'CSRF_VALIDATION_FAILED', 'CSRF validation failed');
    }
  }

  private metadata<Value>(key: symbol, context: ExecutionContext): Value | undefined {
    return this.reflector.getAllAndOverride<Value>(key, [context.getHandler(), context.getClass()]);
  }

  private uuid(value: string): boolean {
    return /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
  }

  private routeTemplate(request: HidRequest): string {
    return typeof request.route?.path === 'string' ? request.route.path : 'unresolved';
  }
}

function isDatabaseError(value: unknown): value is { code: string; message?: string } {
  return typeof value === 'object'
    && value !== null
    && 'code' in value
    && typeof (value as { code?: unknown }).code === 'string';
}

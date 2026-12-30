import { applyDecorators, SetMetadata } from '@nestjs/common';

export const PUBLIC_ROUTE = Symbol('PUBLIC_ROUTE');
export const PATIENT_ALLOWED = Symbol('PATIENT_ALLOWED');
export const PatientAllowed = (): MethodDecorator & ClassDecorator => SetMetadata(PATIENT_ALLOWED, true);
export const REQUIRED_PERMISSIONS = Symbol('REQUIRED_PERMISSIONS');
export const AUDIT_ACTION = Symbol('AUDIT_ACTION');
export const FACILITY_OPTIONAL = Symbol('FACILITY_OPTIONAL');
export const NO_AUDIT = Symbol('NO_AUDIT');
export const AUDIT_FAILURES_ONLY = Symbol('AUDIT_FAILURES_ONLY');

export const Public = (): MethodDecorator & ClassDecorator => SetMetadata(PUBLIC_ROUTE, true);
export const FacilityOptional = (): MethodDecorator & ClassDecorator => SetMetadata(FACILITY_OPTIONAL, true);
export const RequirePermissions = (...permissions: string[]): MethodDecorator & ClassDecorator =>
  SetMetadata(REQUIRED_PERMISSIONS, permissions);
export const AuditAction = (action: string): MethodDecorator & ClassDecorator => SetMetadata(AUDIT_ACTION, action);
export const NoAudit = (): MethodDecorator & ClassDecorator => SetMetadata(NO_AUDIT, true);
export const AuditFailuresOnly = (): MethodDecorator & ClassDecorator => SetMetadata(AUDIT_FAILURES_ONLY, true);
export const AUDIT_SUCCESS_BEST_EFFORT = Symbol('AUDIT_SUCCESS_BEST_EFFORT');
/**
 * A route whose success has already been committed with its own audit row in
 * the same database transaction, and whose answer cannot be given again (0120's
 * create-unclaimed answers a one-time claim code). The interceptor still writes
 * its post-success audit row, but a failure of that write is logged (route and
 * correlation id only) and the answer is returned, instead of a 503 that would
 * lose it. Method-level only; never for a route whose audit is its only record.
 */
export const AuditSuccessBestEffort = (): MethodDecorator => SetMetadata(AUDIT_SUCCESS_BEST_EFFORT, true);
export const DELEGATED_BROWSER_REQUEST = Symbol('DELEGATED_BROWSER_REQUEST');
/**
 * A route through which another HID service (EHR, OCR, Lab, Pharmacy or
 * Outreach) asks Identity about the browser request it is serving, forwarding
 * the browser's cookie on its own POST. The guard trusts the browser method the
 * service reports in X-HID-Original-Method only after that workload has
 * authenticated, and then applies the browser-write Origin and CSRF check only
 * when the reported method is unsafe. When it skips the check it records the
 * reported method in request.delegatedBrowserMethod.
 */
export const DelegatedBrowserRequest = (): MethodDecorator => SetMetadata(DELEGATED_BROWSER_REQUEST, true);
export const ENDED_OUTREACH_MEMBERSHIP_WAITS = Symbol('ENDED_OUTREACH_MEMBERSHIP_WAITS');
/**
 * The route through which Outreach asks about its own requests. A volunteer
 * whose membership of the group in X-Facility-ID was ended by its organiser
 * (0179) is refused there with 401 OUTREACH_MEMBERSHIP_ENDED instead of a 403.
 * A phone keeps an entry waiting after a 401 and marks it refused after a named
 * 403, so what the person has not sent yet goes by itself once a new invitation
 * brings them back. Every other refusal on the route is as elsewhere.
 */
export const EndedOutreachMembershipWaits = (): MethodDecorator => SetMetadata(ENDED_OUTREACH_MEMBERSHIP_WAITS, true);
export const PATIENT_ONLY = Symbol('PATIENT_ONLY');
/**
 * A route only a patient session may use: patient allowed, facility optional,
 * and any other session refused by SecurityGuard with 403
 * PATIENT_SESSION_REQUIRED before the handler runs. The guard audits that
 * refusal as an auth.authorization.denied event with no facility, which the
 * audit layer accepts. Refused in the handler instead, it was recorded as a
 * staff api.* request with no facility, which the audit layer refuses, and the
 * answer became 503 with nothing recorded (A9).
 */
export const PatientOnly = (): MethodDecorator & ClassDecorator =>
  applyDecorators(SetMetadata(PATIENT_ONLY, true), PatientAllowed(), FacilityOptional());
export const ACCOUNT_ONLY_ALLOWED = Symbol('ACCOUNT_ONLY_ALLOWED');
/**
 * A route an account-only session (Q88-2: a verified staff login with no
 * facility membership, signed in on outreach.) may use: "Start an outreach
 * group", accepting an outreach invitation (0179: a volunteer whose access
 * ended comes back that way) and the session routes those pages need. SecurityGuard refuses an
 * account-only session on every other route with 403
 * NO_ACTIVE_FACILITY_MEMBERSHIP before a handler runs.
 */
export const AccountOnlyAllowed = (): MethodDecorator & ClassDecorator => SetMetadata(ACCOUNT_ONLY_ALLOWED, true);
export const SIGNED_OUT_ALLOWED = Symbol('SIGNED_OUT_ALLOWED');
/**
 * A route that also answers a request with no live sign-in: product sign-out
 * (POST /auth/sso/logout, ADR-070), which must still give the browser the
 * provider's end-session address after its sign-in has already ended. When
 * the request's access token verifies, every check runs exactly as on any
 * other route (Origin and CSRF for a cookie write, runtime controls, session
 * kind). Only when there is no access token, or it does not verify (401),
 * does SecurityGuard admit the request with no actor; any other fault is
 * answered as before. The handler then does its own Origin and CSRF checks.
 */
export const SignedOutAllowed = (): MethodDecorator => SetMetadata(SIGNED_OUT_ALLOWED, true);

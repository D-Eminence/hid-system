import { UnauthorizedException } from '@nestjs/common';
import type { AuditService } from '../audit/audit.service';
import type { HidRequest } from '../common/request-context';
import { AccountSuspendedProblem } from './account-suspended';
import type { AuthSessionAuditService } from './auth-session-audit.service';
import { countedTry } from './login-attempts.service';
import { loginPrincipalKey } from './patient-principal';
import { isProductGateRefusal, productForOrigin } from './product-gate';
import { sessionEventFromRequest } from './session-success-audit';

/**
 * The one answer to a refused credential at sign-in (LOGIN-DETAIL-ORACLE,
 * main D-Eminence/hid-system#76). A refusal raised after the password was
 * verified (an account that is not a patient, an inactive staff membership,
 * credentials changed during sign-in) gets the same 401 detail as a wrong
 * password, so the answer never confirms a correct password; the internal
 * reason stays out of the response. Other refusals keep their answer.
 * One carve-out (owner decision of 2026-10-28): the right password for a
 * suspended patient account answers 403 ACCOUNT_SUSPENDED
 * (AccountSuspendedProblem, raised only after the password was verified); it
 * is not an UnauthorizedException, so it passes through unchanged.
 */
function credentialRefusal(error: unknown): unknown {
  return error instanceof UnauthorizedException ? new UnauthorizedException('Invalid credentials') : error;
}

/**
 * One audit row for a sign-in that was refused although its password was
 * right: which account (`accountSubject`) and why (`code`). Not a failed
 * sign-in: it neither counts towards nor clears the lockout.
 */
export async function recordRightPasswordRefused(audit: AuditService, request: HidRequest, accountSubject: string | undefined,
  code: string): Promise<void> {
  const product = productForOrigin(request.header('origin'));
  await audit.record({
    correlationId: request.correlationId,
    actorType: 'staff',
    ...(accountSubject ? { actorSubject: accountSubject } : {}),
    action: 'auth.login.refused',
    resourceType: 'authentication',
    outcome: 'denied',
    sourceIp: request.ip,
    userAgent: request.header('user-agent'),
    details: { reason: code.toLowerCase(), ...(product ? { product } : {}) },
  });
}

/**
 * Records and counts a password sign-in that was refused, and gives back the
 * error to answer. Every route that takes an existing login's password to
 * open a session ends its refusals here (POST /auth/login, POST
 * /auth/patient/login and accepting an outreach invitation with a login), so
 * that wrong passwords count towards one lockout wherever they are tried.
 */
export async function refusedSignIn(
  records: { audit: AuditService; sessionAudit: AuthSessionAuditService },
  error: unknown, email: string, kind: 'staff' | 'patient', request: HidRequest,
): Promise<unknown> {
  const { audit, sessionAudit } = records;
  if (isProductGateRefusal(error)) {
    // Q88: the right password, but this site's product admits none of
    // the account's facilities, or the account has none yet. Not a failed
    // sign-in: it neither counts towards nor clears the lockout, and no
    // login_failed row is written. One audit row records the refusal.
    await recordRightPasswordRefused(audit, request, error.accountSubject, error.code);
    return error;
  }
  if (error instanceof UnauthorizedException) {
    await sessionAudit.recordLoginFailure(loginPrincipalKey(email, kind), countedTry(error, sessionEventFromRequest(request)));
  } else if (error instanceof AccountSuspendedProblem) {
    // The right password for a suspended account (patient sign-in only):
    // a denied sign-in on that account, not a failed password, so it
    // neither counts towards nor clears the principal's lockout.
    await sessionAudit.record({
      correlationId: request.correlationId,
      actorSubject: error.accountSubject,
      eventType: 'login_failed',
      outcome: 'denied',
      sourceIp: request.ip,
      userAgent: request.header('user-agent'),
      details: { reason: 'account_suspended' },
    });
  } else {
    await sessionAudit.record({
      correlationId: request.correlationId,
      eventType: 'login_failed',
      outcome: 'failure',
      sourceIp: request.ip,
      userAgent: request.header('user-agent'),
    });
  }
  return credentialRefusal(error);
}

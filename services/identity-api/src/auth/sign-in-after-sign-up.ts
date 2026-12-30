import { Logger } from '@nestjs/common';
import { reportServerProblem, reportServerProblemLine, routeTemplateOfRequest } from '@hid/server-telemetry';
import type { Response } from 'express';
import { answeredProblem } from '../common/problem';
import type { HidRequest } from '../common/request-context';
import type { Environment } from '../config/environment';
import type { AuthService } from './auth.service';
import type { LoginResult } from './auth.types';
import type { LoginDto } from './dto/login.dto';
import { setSessionCookies } from './session-cookies';
import { isOutreachOrigin } from './token.service';

const logger = new Logger('SignInAfterSignUp');

/**
 * Signs somebody in with the password they have just set (a new administrator, organiser or helper), as a staff sign-in
 * does: the session cookies and the x-csrf-token header. Their account is made by then, so a sign-in that can't be
 * completed is no failure of the sign-up: null and no cookie, and they sign in as anybody does (the patient's activation
 * answers `signedIn: false` alike). It is logged with the correlation id, the status and the kind of error only, and a
 * server fault is counted as one that was answered.
 *
 * `repeated`: this request made nothing and set no password, it found the account of an earlier one. The sign-in is then
 * all it does, so its error is the answer.
 */
export async function signInAfterSignUp(auth: Pick<AuthService, 'login'>, input: { email: string; password: string },
  request: HidRequest, response: Response, environment: Environment, repeated = false): Promise<LoginResult | null> {
  const origin = request.header('origin');
  let session: LoginResult;
  try {
    session = await auth.login(input as LoginDto, { correlationId: request.correlationId, sourceIp: request.ip,
      userAgent: request.header('user-agent'),
      // An outreach. sign-in locks sooner. A facility's site is not named: the new account has this one place.
      ...(isOutreachOrigin(origin) ? { origin } : {}) }, 'staff');
  } catch (error) {
    if (repeated) throw error;
    const { status, code } = answeredProblem(error);
    reportServerProblem(error, { status, code, route: routeTemplateOfRequest(request) }, request);
    reportServerProblemLine(status, code);
    logger.warn('The account was made, but the sign-in after it was not completed; the person signs in instead '
      + `(correlation ${request.correlationId}, status ${status}, ${error instanceof Error ? error.constructor.name : 'UnknownException'})`);
    return null;
  }
  setSessionCookies(response, session, environment);
  response.setHeader('x-csrf-token', session.csrfToken);
  return session;
}

/** What the answer says of the session: whose it is and until when, or that there is none. */
export function sessionInAnswer(session: LoginResult | null) {
  return session ? { signedIn: true as const, actor: session.actor, expiresAt: session.expiresAt.toISOString() }
    : { signedIn: false as const };
}

import { Body, Controller, Get, HttpCode, Param, ParseUUIDPipe, Post, Req, Res, UnauthorizedException } from '@nestjs/common';
import type { Response } from 'express';
import { AuditService } from '../audit/audit.service';
import { AuthService } from '../auth/auth.service';
import { AuthSessionAuditService } from '../auth/auth-session-audit.service';
import type { CredentialIdentity, LoginResult } from '../auth/auth.types';
import type { LoginDto } from '../auth/dto/login.dto';
import { recordRightPasswordRefused, refusedSignIn } from '../auth/refused-sign-in';
import { setSessionCookies } from '../auth/session-cookies';
import { sessionEventFromRequest, sessionSuccessAuditEvent } from '../auth/session-success-audit';
import { TurnstileService } from '../auth/turnstile.service';
import { AccountOnlyAllowed, AuditAction, AuditFailuresOnly, FacilityOptional, NoAudit, Public, RequirePermissions } from '../common/decorators';
import { assertAccountless, assertAllowedOrigin } from '../common/public-flow-guards';
import { DomainProblem } from '../common/problem';
import { type DataAccessContext, type HidRequest, requireRequestContext } from '../common/request-context';
import { getEnvironment } from '../config/environment';
import { accountOnlyContext } from '../identity/staff-invitations-signed-in.controller';
import { AcceptOutreachInvitationDto, AcceptOutreachInvitationWithLoginDto, CreateOutreachInvitationDto, OutreachInvitationProofDto,
  RemoveOutreachTeamMemberDto, SignedInOutreachInvitationDto } from './dto/outreach-organiser.dto';
import { OutreachInvitationsService } from './outreach-invitations.service';

/**
 * The organiser's team (plan PR-3): invite a helper by email, and list the
 * invitations. A staff session at the X-Facility-ID outreach organisation
 * with outreach.campaign.write; the service also requires the
 * outreach_organiser role there, and the database checks both again.
 */
@Controller('identity/outreach-invitations')
export class OutreachInvitationsController {
  constructor(private readonly invitations: OutreachInvitationsService) {}

  @Get()
  @RequirePermissions('outreach.campaign.read')
  @AuditAction('identity.outreach-invitation.list')
  list(@Req() request: HidRequest) {
    return this.invitations.list(requireRequestContext(request, 'healthcare-operations'));
  }

  /**
   * 201 { invitationId, expiresAt, deliveryOutcome }. 0115 keeps no
   * idempotency record: the same invitation sent again answers 409
   * OUTREACH_INVITATION_ALREADY_SENT, so a retry never sends a second email.
   */
  @Post()
  @RequirePermissions('outreach.campaign.write')
  @AuditAction('identity.outreach-invitation.create')
  create(@Body() input: CreateOutreachInvitationDto, @Req() request: HidRequest) {
    return this.invitations.create(requireRequestContext(request, 'healthcare-operations'), input);
  }

  /** Cancels a pending invitation. */
  @Post(':invitationId/revoke')
  @HttpCode(200)
  @RequirePermissions('outreach.campaign.write')
  @AuditAction('identity.outreach-invitation.revoke')
  revoke(@Param('invitationId', new ParseUUIDPipe({ version: '4' })) invitationId: string, @Req() request: HidRequest) {
    return this.invitations.revoke(requireRequestContext(request, 'healthcare-operations'), invitationId);
  }
}

/**
 * The organiser ends a volunteer's access to the group (0179). Who may is as
 * for inviting; no password, as inviting asks for none and the person can be
 * invited again.
 */
@Controller('identity/outreach-team')
export class OutreachTeamController {
  constructor(private readonly invitations: OutreachInvitationsService) {}

  /**
   * 200 { membershipId, status: 'ended', endedAt, campaignsHandedOver }. Sent
   * again for someone whose access has already ended, it answers the same
   * endedAt and changes nothing.
   */
  @Post(':membershipId/remove')
  @HttpCode(200)
  @RequirePermissions('outreach.campaign.write')
  @AuditAction('identity.outreach-team.remove')
  remove(@Param('membershipId', new ParseUUIDPipe({ version: '4' })) membershipId: string,
    @Body() input: RemoveOutreachTeamMemberDto, @Req() request: HidRequest) {
    return this.invitations.removeMember(requireRequestContext(request, 'healthcare-operations'), membershipId, input.reason);
  }
}

/**
 * What an invitation link shows before accepting (no sign-in): the group, who
 * invited, and whether to set a password or sign in first. Origin, then the
 * network's window, then the command (a wrong token counts against the link).
 */
@Controller('identity/outreach-invitations/preview')
@Public()
@AuditFailuresOnly()
export class OutreachInvitationsPreviewController {
  private readonly environment = getEnvironment();
  private readonly allowedOrigins = new Set(this.environment.CORS_ORIGINS.split(',').map((origin) => origin.trim()));

  constructor(private readonly invitations: OutreachInvitationsService) {}

  @Post()
  @HttpCode(200)
  @AuditAction('identity.outreach-invitation.preview')
  preview(@Body() input: OutreachInvitationProofDto, @Req() request: HidRequest) {
    assertAllowedOrigin(request, this.allowedOrigins);
    return this.invitations.preview(input, request.ip, request.correlationId);
  }
}

/** The invitation's answers that only its own link, opened with the invited account's email, can get. */
const OWN_INVITATION_ANSWERS: ReadonlySet<string> = new Set(['OUTREACH_INVITATION_PATIENT_LOGIN',
  'OUTREACH_INVITATION_NOT_ELIGIBLE']);

/**
 * Accepting an outreach invitation signed out. A helper without a Health ID
 * account sets a password (accept); someone with a login gives its email and
 * password (accept/with-login). Both are then signed in. Origin, the
 * signed-in check, Turnstile (action outreach-invitation, outreach. hosts
 * only), the network's window, then the password.
 */
@Controller('identity/outreach-invitations/accept')
@Public()
@AuditFailuresOnly()
export class OutreachInvitationsPublicController {
  private readonly environment = getEnvironment();
  private readonly allowedOrigins = new Set(this.environment.CORS_ORIGINS.split(',').map((origin) => origin.trim()));

  constructor(private readonly invitations: OutreachInvitationsService, private readonly turnstile: TurnstileService,
    private readonly auth: AuthService, private readonly audit: AuditService,
    private readonly sessionAudit: AuthSessionAuditService) {}

  @Post()
  @HttpCode(200)
  @AuditAction('identity.outreach-invitation.accept')
  async accept(@Body() input: AcceptOutreachInvitationDto, @Req() request: HidRequest,
    @Res({ passthrough: true }) response: Response) {
    await this.assertPublicTry(input, request);
    const accepted = await this.invitations.acceptWithPassword(input, request.ip, request.correlationId);
    const result = await this.auth.login(
      { email: accepted.email, password: input.password } as LoginDto,
      { correlationId: request.correlationId, sourceIp: request.ip, userAgent: request.header('user-agent'),
        origin: request.header('origin') },
      'staff',
    );
    return this.signedIn(accepted, result, response);
  }

  /**
   * One request for someone with a login: the password, the invitation, then
   * the session (owner decision of 30 December 2026). Staff whose work does
   * not open outreach. (Q97) are refused at its sign-in until they are in a
   * group; here they join first, so the session is an ordinary one that finds
   * the new membership, and the sign-in rule itself is unchanged.
   *
   * The password is checked, refused and counted exactly as at POST
   * /auth/login, and until it is right the answer says nothing about the
   * account or the invitation, which is not touched. With the right password
   * an invitation that cannot be accepted gives its own answer and no
   * session, and one audit row names the account, as for a right password
   * refused at the sign-in. If the session cannot be opened after accepting, the same
   * request again answers 409 OUTREACH_INVITATION_ALREADY_ACCEPTED. After a 5xx an
   * ordinary sign-in works from then on; after 403 PRODUCT_NOT_AUTHORISED (the
   * group's place is switched off) not before the place is switched on again.
   */
  @Post('with-login')
  @HttpCode(200)
  @AuditAction('identity.outreach-invitation.accept-with-login')
  async acceptWithLogin(@Body() input: AcceptOutreachInvitationWithLoginDto, @Req() request: HidRequest,
    @Res({ passthrough: true }) response: Response) {
    await this.assertPublicTry(input, request);
    await this.invitations.chargeTry(request.ip, request.correlationId);
    const event = sessionEventFromRequest(request);
    const refused = (error: unknown) => refusedSignIn({ audit: this.audit, sessionAudit: this.sessionAudit },
      error, input.email, 'staff', request);
    let identity: CredentialIdentity;
    let staffLogin: boolean;
    try {
      identity = await this.auth.checkPassword(input, event, 'staff');
      // An account that sign-in refuses like a wrong password (no staff login) gets that answer here too, unless it
      // holds its own invitation: any made-up link would otherwise tell that the password was right. The invitation then
      // stays as it was too (countRefusal).
      staffLogin = await this.auth.isStaffLogin(identity, event);
    } catch (error) {
      throw await refused(error);
    }
    let accepted: Awaited<ReturnType<OutreachInvitationsService['acceptForAccount']>>;
    try {
      accepted = await this.invitations.acceptForAccount(passwordCheckedContext(identity, request),
        { invitationId: input.invitationId, token: input.token }, { countRefusal: staffLogin });
    } catch (error) {
      if (error instanceof DomainProblem && error.getStatus() < 500) {
        if (!OWN_INVITATION_ANSWERS.has(error.code) && !staffLogin) {
          throw await refused(new UnauthorizedException('Not a staff login'));
        }
        await recordRightPasswordRefused(this.audit, request, identity.subject, error.code);
      }
      throw error;
    }
    try {
      const result = await this.auth.openSession(identity, input, event, 'staff');
      await this.audit.record(sessionSuccessAuditEvent('auth.login', result.actor, request));
      return this.signedIn(accepted, result, response);
    } catch (error) {
      throw await refused(error);
    }
  }

  private async assertPublicTry(input: { turnstileToken?: string; turnstileAction: 'outreach-invitation' },
    request: HidRequest): Promise<void> {
    assertAllowedOrigin(request, this.allowedOrigins);
    assertAccountless(request, this.environment.AUTH_COOKIE_NAME, { code: 'OUTREACH_INVITATION_REQUIRES_SIGN_OUT',
      detail: 'You are signed in to Health ID. Accept the invitation from your account, or sign out first.' });
    await this.turnstile.verify({ token: input.turnstileToken, action: input.turnstileAction,
      origin: request.header('origin'), remoteIp: request.ip });
  }

  private signedIn(accepted: { facilityId: string | null; membershipId: string | null; roleCode: string },
    result: LoginResult, response: Response) {
    setSessionCookies(response, result, this.environment);
    response.setHeader('x-csrf-token', result.csrfToken);
    return { accepted: true as const, facilityId: accepted.facilityId, membershipId: accepted.membershipId,
      roleCode: accepted.roleCode, actor: result.actor, expiresAt: result.expiresAt.toISOString() };
  }
}

/** The account whose password was just checked, as accountOnlyContext gives a signed-in one: no facility, no role. */
function passwordCheckedContext(identity: CredentialIdentity, request: HidRequest): DataAccessContext {
  return { correlationId: request.correlationId, facilityId: '', membershipId: '', purposeOfUse: 'healthcare-operations',
    actor: { kind: 'staff', id: identity.subject, subject: identity.subject, accountId: identity.accountId ?? '',
      roles: [], permissions: [], facilityIds: [], facilities: [], authenticationMethod: 'local' } };
}

/**
 * A signed-in Health ID account accepts an outreach invitation (owner
 * decision 5: the same login can work at a hospital and help an outreach
 * group). No X-Facility-ID and no permission; the command writes the audit
 * row at the outreach organisation. An account-only session may accept too: a
 * volunteer whose access ended and who works nowhere else signs in as one, and
 * a new invitation is how they come back (0179).
 */
@Controller('identity/outreach-invitations/signed-in')
@FacilityOptional()
@AccountOnlyAllowed()
@NoAudit()
export class OutreachInvitationsSignedInController {
  constructor(private readonly invitations: OutreachInvitationsService) {}

  @Post('accept')
  @HttpCode(200)
  accept(@Body() input: SignedInOutreachInvitationDto, @Req() request: HidRequest) {
    return this.invitations.acceptForAccount(accountOnlyContext(request), input);
  }
}

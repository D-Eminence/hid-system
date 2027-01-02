import { Injectable, MethodNotAllowedException } from '@nestjs/common';
import { getEnvironment } from '../config/environment';
import type { LoginDto } from './dto/login.dto';
import type { PatientLoginDto } from './dto/patient-login.dto';
import { LocalAuthProvider } from './local-auth.provider';
import { loginPrincipalKey } from './patient-principal';
import { TokenService, type SessionEventMetadata } from './token.service';
import type { CredentialIdentity, LoginResult } from './auth.types';

@Injectable()
export class AuthService {
  private readonly environment = getEnvironment();

  constructor(
    private readonly localProvider: LocalAuthProvider,
    private readonly tokens: TokenService,
  ) {}

  async login(input: LoginDto | PatientLoginDto, event: SessionEventMetadata, actorKind: 'staff' | 'patient' = 'staff'): Promise<LoginResult> {
    return this.openSession(await this.checkPassword(input, event, actorKind), input, event, actorKind);
  }

  /** The first half of login: whose password it is, or 401 (refusedSignIn counts it). No session is opened. */
  async checkPassword(input: Pick<LoginDto, 'email' | 'password'>, event: SessionEventMetadata,
    actorKind: 'staff' | 'patient' = 'staff'): Promise<CredentialIdentity> {
    if (this.environment.AUTH_MODE === 'oidc') {
      throw new MethodNotAllowedException('Password login is disabled; use the configured OIDC authorization flow');
    }
    return this.localProvider.authenticate(input.email, input.password, actorKind, event.correlationId);
  }

  /** The second half of login: the session of the account checkPassword answered. */
  async openSession(identity: CredentialIdentity, input: Pick<LoginDto, 'email'>, event: SessionEventMetadata,
    actorKind: 'staff' | 'patient' = 'staff'): Promise<LoginResult> {
    return this.tokens.issue({ ...identity, actorKind }, {
      ...event,
      // The lockout's key: a phone's E.164 number, so 0803... and +234803...
      // share one lockout (owner decision of 2026-10-28).
      principalHmac: this.localProvider.principalHash(loginPrincipalKey(input.email, actorKind)),
      ...(actorKind === 'patient' && identity.accountId
        ? { personHmac: this.localProvider.personHash(identity.accountId) } : {}),
      pepperVersion: this.environment.AUTH_LOGIN_PEPPER_VERSION,
    });
  }

  /**
   * Whether the account checkPassword answered is a staff login: false when
   * login answers a right password for it like a wrong one (a patient's
   * account, or a staff record that is not active or not verified).
   */
  isStaffLogin(identity: CredentialIdentity, event: SessionEventMetadata): Promise<boolean> {
    return this.tokens.isStaffLogin(identity.subject, event);
  }

  refresh(refreshToken: string, event: SessionEventMetadata): Promise<LoginResult> {
    return this.tokens.refresh(refreshToken, event);
  }

  revoke(
    sessionId: string | undefined,
    actorSubject: string | undefined,
    event: SessionEventMetadata,
  ): Promise<void> {
    return this.tokens.revoke(sessionId, actorSubject, event);
  }
}

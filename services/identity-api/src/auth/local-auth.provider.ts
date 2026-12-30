import { randomBytes } from 'node:crypto';
import { Injectable, UnauthorizedException } from '@nestjs/common';
import * as argon2 from 'argon2';
import bcrypt from 'bcryptjs';
import { DatabaseService } from '../database/database.service';
import { getEnvironment } from '../config/environment';
import type { CredentialIdentity } from './auth.types';
import { AccountSuspendedProblem } from './account-suspended';
import { patientPhoneLookupValue } from '../identity/contact-lookup';
import { accountLoginCounters } from './account-login-counters';
import {
  type LoginAttemptKeys, type LoginTryOutcome, LoginAttemptsService, loginCounterHmac, patientAccountCounter, RefusedLoginTry,
} from './login-attempts.service';
import { PasswordCheckQueue } from './password-check-queue';
import { loginPrincipalKey, patientPrincipal } from './patient-principal';

interface AccountRow {
  id: string;
  subject: string;
  email: string | null;
  display_name: string;
  password_hash: string | null;
  password_algorithm: string | null;
  row_version: string;
  token_version: string;
  status: string;
  /** disabled_until is in the future: how hid-1.0 bans were migrated. */
  disabled_now: boolean;
  /**
   * The account has (or had) a role, a staff record or a facility membership:
   * a clinician or platform administrator. Selected for patient sign-in only.
   */
  workforce?: boolean;
}

/** The account states a patient is told about once the password is right. */
const SUSPENDED_STATUSES = new Set(['disabled', 'locked']);

@Injectable()
export class LocalAuthProvider {
  private readonly environment = getEnvironment();
  private readonly dummyHash = argon2.hash(randomBytes(32), {
    type: argon2.argon2id,
    memoryCost: 65_536,
    timeCost: 3,
    parallelism: 1,
  });
  /**
   * A bcrypt hash at cost 10, hid-1.0's (Supabase's) cost, verified on every
   * attempt whose account holds no bcrypt hash (see authenticate).
   */
  private readonly dummyBcryptHash = bcrypt.hash(randomBytes(32).toString('base64'), 10);

  private readonly passwordChecks = new PasswordCheckQueue();

  constructor(private readonly database: DatabaseService, private readonly attempts: LoginAttemptsService) {}

  async authenticate(principal: string, password: string,
    actorKind: 'staff' | 'patient' = 'staff', correlationId?: string): Promise<CredentialIdentity> {
    // A name that is locked is refused here, before any lookup. A patient's
    // own counter is looked at only after the password check (settle below),
    // so that a try by a locked person takes as long as any other, and does
    // not tell that two names belong to one person. For the same reason such a
    // try counts for the name it was made with (settleSql).
    if (await this.isLockedOut(principal, actorKind)) {
      throw new UnauthorizedException('Invalid credentials');
    }
    const { account, accepted } = await this.passwordChecks.run(async (waited) => {
      // Looked at again after a wait: tries sent together end here once the first of them have locked the name.
      if (waited && await this.isLockedOut(principal, actorKind)) throw new UnauthorizedException('Invalid credentials');
      return this.checkAndSettle(principal, password, actorKind, correlationId);
    });
    if (!account || !accepted) throw new RefusedLoginTry();
    // Only now, with the password proved right: a suspended, blocked or
    // disabled patient account is told so (403 ACCOUNT_SUSPENDED). Its hash
    // is never upgraded and no session is issued. A workforce account (or a
    // row without the flag) falls through to the uniform 401 below.
    if (actorKind === 'patient' && account.workforce === false
      && (SUSPENDED_STATUSES.has(account.status) || account.disabled_now === true)) {
      throw new AccountSuspendedProblem(account.subject);
    }
    if (account.status !== 'active' || account.disabled_now === true) {
      throw new UnauthorizedException('Invalid credentials');
    }

    const expectedRowVersion = Number(account.row_version);
    const verifiedTokenVersion = Number(account.token_version);
    if (!Number.isSafeInteger(expectedRowVersion) || expectedRowVersion < 1
      || !Number.isSafeInteger(verifiedTokenVersion) || verifiedTokenVersion < 1) {
      throw new UnauthorizedException('Invalid credentials');
    }
    const passwordUpgrade = account.password_algorithm === 'bcrypt_legacy'
      ? {
          hash: await argon2.hash(password, {
            type: argon2.argon2id,
            memoryCost: 65_536,
            timeCost: 3,
            parallelism: 1,
          }),
          expectedRowVersion,
        }
      : undefined;

    return {
      subject: account.subject,
      accountId: account.id,
      ...(account.email ? { email: account.email } : {}),
      displayName: account.display_name,
      facilities: [],
      authenticationMethod: 'local',
      ...(passwordUpgrade ? { passwordUpgrade } : {}),
      verifiedAccount: { rowVersion: expectedRowVersion, tokenVersion: verifiedTokenVersion },
    };
  }

  /** The account a name finds, and whether the password is its own and the try may go on (LoginAttemptsService.settle). */
  private async checkAndSettle(principal: string, password: string, actorKind: 'staff' | 'patient',
    correlationId: string | undefined): Promise<{ account: AccountRow | undefined; accepted: boolean }> {
    // A patient signs in with an email, a Health ID or a phone number (owner
    // decision of 2026-10-28); staff with an email only.
    const patient = actorKind === 'patient' ? patientPrincipal(principal) : undefined;
    // A patient sign-in also finds a suspended account (any status but
    // 'deleted'; accounts_email_ci_uq allows one per email), so that, once the
    // password is proved right, it can say the account is suspended (owner
    // decision of 2026-10-28). A wrong password, an unknown principal and
    // every other state still get the one 'Invalid credentials'. Staff
    // sign-in finds active accounts only, as before.
    // The patient lookup also says whether the account is a workforce account:
    // any platform or facility role (revoked ones too), staff record or
    // facility membership, active or not. Email lookup is not limited to
    // patient accounts, and a departed clinician or administrator is disabled
    // with roles revoked and memberships ended, so all of them count. A
    // workforce account is never told it is suspended on this route, so the
    // patient route is no password oracle for staff or admin credentials.
    const workforceSql = actorKind === 'patient'
      ? `,
            (exists (select 1 from auth.account_roles role_assignment where role_assignment.account_id = account.id)
              or exists (select 1 from identity.staff staff_record where staff_record.account_id = account.id)
              or exists (select 1 from identity.staff_facility_memberships staff_membership where staff_membership.account_id = account.id)
            ) as workforce`
      : '';
    let account: AccountRow | undefined;
    if (patient?.kind === 'hid' || patient?.kind === 'phone') {
      // By Health ID or phone (its contact lookup HMAC) through 0093's
      // auth.find_patient_account: identity.patients' RLS lets this service
      // read public-enrollment patients only, so a direct query never found a
      // patient migrated from hid-1.0. It answers the one active patient's
      // account (any status but deleted, as the email lookup below) or
      // nothing, also when a phone matches more than one account. A Nigerian
      // number is looked up in both its stored forms (+234... and +2340...,
      // as hid-1.0 kept a trunk 0), still under the one lockout above.
      const lookup = patient.kind === 'phone' ? patientPhoneLookupValue(patient.value) : patient.value;
      account = (await this.database.withSystemTransaction(correlationId ?? 'auth-patient-login-lookup',
        (client) => client.query<AccountRow>(
          `select found.account_id::text as id, found.account_subject as subject, found.email,
                  found.display_name, found.password_hash, found.password_algorithm,
                  found.row_version::text, found.token_version::text, found.account_status as status,
                  found.disabled_now, found.workforce
             from auth.find_patient_account($1, $2) found`,
          [patient.kind, lookup]))).rows[0];
    } else if (patient?.kind !== 'invalid') {
      const accountSql = `select account.id::text, account.subject, account.email,
            account.display_name, account.password_hash, account.password_algorithm,
            account.row_version::text, account.token_version::text, account.status,
            coalesce(account.disabled_until > clock_timestamp(), false) as disabled_now${workforceSql}
       from auth.accounts account
      where lower(account.email) = lower($1)
        and ${actorKind === 'patient'
          ? "account.status <> 'deleted'"
          : `account.status = 'active'
        and (account.disabled_until is null or account.disabled_until <= clock_timestamp())`}
      limit 1`;
      account = (await this.database.query<AccountRow>(accountSql, [principal.trim()])).rows[0];
    }
    // Every attempt runs one bcrypt and one argon2 verification, in that
    // order, the account's hash in its own algorithm and a dummy hash in the
    // other (both dummies without an account), so that timing tells neither
    // which accounts still hold a hid-1.0 bcrypt hash (by email, Health ID or
    // phone) nor whether a refused password was right.
    const passwordValid = await this.verifyStoredPassword(password, account?.password_hash, account?.password_algorithm);
    // The try is decided and, when refused, counted under the lock of its
    // counters: the name typed and, for a patient, the person, so that tries
    // sent together, or by the person's other names, share the five. A name
    // with no account has a stand-in for the person: the same work either way.
    const person = account?.id ?? `none:${loginPrincipalKey(principal, actorKind)}`;
    const outcome = await this.attempts.settle([
      this.lockoutKey(principal, actorKind).principalHmac,
      ...(patient ? [this.personHash(person)] : []),
    ], passwordValid);
    return { account, accepted: outcome === 'accepted' };
  }

  /**
   * Whether sign-in is locked for this principal now (auth.login_attempts:
   * five wrong passwords in 15 minutes lock it for 15 minutes). A read only:
   * it never counts a try. SX-6's password change asks it before checking the
   * current password, so a locked person is told so (429) instead of the
   * try counting again. A try that passes it is still decided by
   * LoginAttemptsService.settle once its password is checked.
   */
  async isLockedOut(principal: string, actorKind: 'staff' | 'patient' = 'staff'): Promise<boolean> {
    const key = this.lockoutKey(principal, actorKind);
    const attempt = await this.database.query<{ locked: boolean }>(
      `select locked_until is not null and locked_until > clock_timestamp() as locked
         from auth.login_attempts
        where principal_hmac = $1 and pepper_version = $2`,
      [key.principalHmac, key.pepperVersion],
    );
    return attempt.rows[0]?.locked === true;
  }

  /** The auth.login_attempts key of a principal: what a sign-in's success clears. */
  lockoutKey(principal: string, actorKind: 'staff' | 'patient' = 'staff'): { principalHmac: string; pepperVersion: number } {
    return { principalHmac: this.principalHash(loginPrincipalKey(principal, actorKind)),
      pepperVersion: this.environment.AUTH_LOGIN_PEPPER_VERSION };
  }

  /**
   * Decides a staff member's re-entered password once it is checked, as a
   * sign-in's is decided; one that is not accepted is counted (the caller
   * writes its login_failed row with `tryCounted`).
   */
  settleStaffTry(email: string, passwordRight: boolean): Promise<LoginTryOutcome> {
    return this.attempts.settle([this.lockoutKey(email, 'staff').principalHmac], passwordRight);
  }

  /**
   * Every counter of one account that Identity can work out, a patient's own
   * among them (accountLoginCounters): what SX-6's password change clears.
   */
  async accountLockoutKeys(account: { id: string; email: string }, correlationId: string):
    Promise<{ principalHmacs: LoginAttemptKeys; pepperVersion: number }> {
    return { principalHmacs: await this.database.withSystemTransaction(correlationId,
      (client) => accountLoginCounters(client, account)), pepperVersion: this.environment.AUTH_LOGIN_PEPPER_VERSION };
  }

  /** The auth.login_attempts key of a patient's own counter, one for all the names the patient signs in with. */
  personHash(accountId: string): string {
    return patientAccountCounter(accountId);
  }

  /**
   * Whether `password` is the one a stored hash holds. Every check runs one
   * bcrypt and one argon2 verification, in that order: the stored hash in its
   * own algorithm and a dummy hash in the other (both dummies without a hash),
   * so that timing tells neither which accounts still hold a hid-1.0 bcrypt
   * hash nor whether a refused password was right. Only argon2id and
   * bcrypt_legacy hashes can be right.
   */
  async verifyStoredPassword(password: string, hash: string | null | undefined,
    algorithm: string | null | undefined): Promise<boolean> {
    const legacy = algorithm === 'bcrypt_legacy';
    const bcryptValid = await bcrypt.compare(password,
      legacy && hash ? hash : await this.dummyBcryptHash).catch(() => false);
    const argonValid = await argon2.verify(!legacy && hash ? hash : await this.dummyHash, password).catch(() => false);
    return Boolean(hash) && ['argon2id', 'bcrypt_legacy'].includes(algorithm ?? '') && (legacy ? bcryptValid : argonValid);
  }

  principalHash(email: string): string {
    return loginCounterHmac(email);
  }
}

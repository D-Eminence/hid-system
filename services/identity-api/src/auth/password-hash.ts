import * as argon2 from 'argon2';
import { length } from 'class-validator';
import { DomainProblem } from '../common/problem';
import { isCommonPassword } from './common-passwords';

/**
 * The password hash of an account created by a public flow (provider
 * activation, clinician self sign-up): argon2id with 64 MiB, three passes and
 * one lane, the parameters the database commands require
 * ('$argon2id$v=19$m=65536,t=3,p=1$').
 */
export const ACCOUNT_PASSWORD_HASH = { type: argon2.argon2id, memoryCost: 65_536, timeCost: 3, parallelism: 1 } as const;

/**
 * What every route that sets a password asks of the new one, before it reads
 * or spends anything (a code, a link, an invitation's attempts): 8 to 256
 * characters, counted as the request types count them, else 400
 * PASSWORD_INVALID; and not a very common password (common-passwords.ts), else
 * 400 PASSWORD_TOO_COMMON, so the person can send another one at once. Never
 * asked of a password someone signs in with.
 */
export function assertNewPassword(password: unknown): asserts password is string {
  if (!length(password, 8, 256)) {
    throw new DomainProblem(400, 'PASSWORD_INVALID', 'Password must be 8–256 characters');
  }
  if (isCommonPassword(password as string)) {
    throw new DomainProblem(400, 'PASSWORD_TOO_COMMON', 'This password is too easy to guess. Choose another one.');
  }
}

export function hashAccountPassword(password: string): Promise<string> {
  return argon2.hash(password, ACCOUNT_PASSWORD_HASH);
}

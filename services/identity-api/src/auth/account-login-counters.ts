import type { PoolClient } from 'pg';
import { normalizePatientPhone, patientPhoneLookupValue } from '../identity/contact-lookup';
import { PatientProfileCrypto } from '../patient-profile/patient-profile-crypto';
import { type LoginAttemptKeys, loginCounterHmac, patientAccountCounter } from './login-attempts.service';

interface EnrollmentPhoneRow {
  id: string;
  key_version: string;
  contact_channel: 'phone' | 'email' | null;
  contact_ciphertext: Buffer | null;
  signup_phone_ciphertext: Buffer | null;
}

/**
 * The sign-in counters (auth.login_attempts) of one account, as a new password
 * clears them, so that it signs in at once: the email's, the person's and, for
 * a patient, the Health ID's and the phone's. The phone's only when sign-up or
 * the NIN route stored it and it still finds this account: other phones (one
 * migrated from hid-1.0, one changed since) are not readable here, and their
 * own counter ends by itself. In a transaction of system:auth.
 */
export async function accountLoginCounters(client: PoolClient, account: { id: string; email: string | null }):
  Promise<LoginAttemptKeys> {
  const hid = (await client.query<{ patient_hid_code: string | null }>(
    'select patient_hid_code from auth.find_patient_account($1, $2)', ['account', account.id])).rows[0]?.patient_hid_code;
  const phone = hid ? await enrollmentPhone(client, account.id) : undefined;
  return [...(account.email?.trim() ? [loginCounterHmac(account.email)] : []), patientAccountCounter(account.id),
    ...(hid ? [loginCounterHmac(hid)] : []), ...(phone ? [loginCounterHmac(phone)] : [])];
}

async function enrollmentPhone(client: PoolClient, accountId: string): Promise<string | undefined> {
  const row = (await client.query<EnrollmentPhoneRow>(
    `select id::text, key_version, contact_channel, contact_ciphertext, signup_phone_ciphertext
       from identity.public_patient_enrollments where account_id = $1::uuid and state = 'active'`, [accountId])).rows[0];
  if (!row) return undefined;
  const crypto = new PatientProfileCrypto();
  const stored = crypto.decryptEnrollment(row.id, 'phone', row.key_version, row.signup_phone_ciphertext)
    ?? (row.contact_channel === 'phone'
      ? crypto.decryptEnrollment(row.id, 'contact', row.key_version, row.contact_ciphertext) : undefined);
  // As sign-in counts it: the NIN route keeps a trunk 0 typed after +234.
  const phone = stored ? normalizePatientPhone(stored) : undefined;
  if (!phone) return undefined;
  let lookup: string;
  try {
    lookup = patientPhoneLookupValue(phone);
  } catch {
    return undefined; // Without the lookup key no one signs in by phone either.
  }
  const holder = (await client.query<{ account_id: string }>(
    'select account_id::text from auth.find_patient_account($1, $2)', ['phone', lookup])).rows[0];
  return holder?.account_id === accountId ? phone : undefined;
}

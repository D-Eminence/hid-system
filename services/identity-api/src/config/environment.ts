import { isIP } from 'node:net';
import { z } from 'zod';
import { ssoConfigurationIssues } from '../auth/sso/sso-config';

/**
 * A bounded count limit (an outreach volunteer's, or patient sign-ups or NIN
 * starts per network): a whole number from 1 to max; anything else (unset, empty, 0,
 * negative, fractional, too large, not a number) is the default.
 */
function outreachLimit(max: number, fallback: number) {
  return z.preprocess((value) => {
    if (typeof value !== 'string' || !/^\d{1,6}$/.test(value.trim())) return fallback;
    const parsed = Number(value.trim());
    return parsed >= 1 && parsed <= max ? parsed : fallback;
  }, z.number().int().min(1).max(max));
}

const emptyToUndefined = (value: unknown): unknown =>
  typeof value === 'string' && value.trim() === '' ? undefined : value;

const optionalString = z.preprocess(emptyToUndefined, z.string().trim().min(1).optional());
const optionalUrl = z.preprocess(emptyToUndefined, z.string().url().optional());
const optionalSecret = z.preprocess(emptyToUndefined, z.string().min(32).optional());
const booleanString = z.enum(['true', 'false']).default('false').transform((value) => value === 'true');
const uniqueValues = (values: readonly string[]) => new Set(values).size === values.length;
const emergencyContactChannels = z.preprocess(emptyToUndefined, z.string().default('email'))
  .transform((value) => value.split(',').map((channel) => channel.trim()))
  .pipe(z.array(z.enum(['email', 'sms'])).min(1).refine(uniqueValues, 'Channels must be unique'));
const pilotAccountIds = z.preprocess(emptyToUndefined, z.string().optional())
  .transform((value) => value ? value.split(',').map((accountId) => accountId.trim().toLowerCase()) : [])
  .pipe(z.array(z.string().regex(/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/,
    'Pilot account IDs must be UUIDs')).max(20).refine(uniqueValues, 'Pilot account IDs must be unique'));

/** The code default of PROVIDER_SELF_SERVICE_QOREID_DAILY_CAP (owner decision Q2, 2026-10-24). */
export const PROVIDER_SELF_SERVICE_QOREID_DAILY_CAP_DEFAULT = 200;
/**
 * The platform-wide daily cap on QoreID CAC lookups made by facility self
 * sign-up (P4 A6): an integer from 1 to 100000, 200 when unset. Any other value
 * becomes null, which keeps self sign-up closed (423) instead of refusing to
 * boot: a boot refusal would stop every Identity route (Novu's register).
 */
const selfServiceDailyCap = z.preprocess(emptyToUndefined, z.string().optional())
  .transform((value): number | null => {
    if (value === undefined) return PROVIDER_SELF_SERVICE_QOREID_DAILY_CAP_DEFAULT;
    const text = value.trim();
    if (!/^[0-9]{1,6}$/.test(text)) return null;
    const cap = Number(text);
    return cap >= 1 && cap <= 100_000 ? cap : null;
  });

function validProxyCidr(value: string): boolean {
  const [address, prefix, extra] = value.split('/');
  if (!address || extra !== undefined) return false;
  const version = isIP(address);
  if (version === 0) return false;
  if (prefix === undefined) return true;
  if (!/^\d{1,3}$/.test(prefix)) return false;
  const bits = Number(prefix);
  return bits >= 0 && bits <= (version === 4 ? 32 : 128);
}

function databaseUrlOverridesTls(connectionString: string): boolean {
  const url = new URL(connectionString);
  return ['ssl', 'sslmode', 'sslcert', 'sslkey', 'sslrootcert', 'sslnegotiation']
    .some((parameter) => url.searchParams.has(parameter));
}

const environmentSchema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  NODE_TLS_REJECT_UNAUTHORIZED: optionalString,
  PORT: z.coerce.number().int().min(1).max(65_535).default(3001),
  DATABASE_URL: z.string().url().startsWith('postgresql://'),
  DATABASE_SSL: booleanString,
  DATABASE_SSL_ROOT_CERT_BASE64: optionalString,
  DATABASE_POOL_MAX: z.coerce.number().int().min(2).max(100).default(10),
  CORS_ORIGINS: z.string().min(1),
  TRUST_PROXY_CIDRS: optionalString,
  AUTH_MODE: z.enum(['local', 'oidc']),
  AUTH_SIGNING_SECRET: optionalString,
  AUTH_ISSUER: z.string().min(3).default('hid-identity'),
  AUTH_AUDIENCE: z.string().min(3).default('hid-api'),
  AUTH_ACCESS_TTL_SECONDS: z.coerce.number().int().min(300).max(3600).default(900),
  // Staff and platform sessions: 8 hours idle, 24 hours at most.
  AUTH_REFRESH_TTL_SECONDS: z.coerce.number().int().min(900).max(604800).default(28800),
  AUTH_ABSOLUTE_TTL_SECONDS: z.coerce.number().int().min(3600).max(2592000).default(86400),
  // Patient sessions only (owner decision of 2026-10-28): 7 days idle, 30 days
  // at most. Production sets neither key, so these code defaults are what it
  // runs; the staff pair above is unchanged, so clinicians on shared hospital
  // computers keep 8 hours and 24 hours. A refresh lifetime above its absolute
  // lifetime is capped at it (TokenService), never refused at boot.
  AUTH_PATIENT_REFRESH_TTL_SECONDS: z.coerce.number().int().min(900).max(604800).default(604800),
  AUTH_PATIENT_ABSOLUTE_TTL_SECONDS: z.coerce.number().int().min(3600).max(2592000).default(2592000),
  // Staff sessions used from an outreach. site: how long a session may sit
  // unused. Owner decision of 2026-11-14 (event morning): "15 minutes is too
  // small. Leave them auto login for 24hrs" - so by default a volunteer stays
  // signed in for the staff absolute lifetime (24 hours from sign-in) however
  // long the phone sits idle. Applied at sign-in and at every refresh whose
  // Origin is an outreach. host; never past the absolute lifetime.
  AUTH_OUTREACH_REFRESH_TTL_SECONDS: z.coerce.number().int().min(300).max(86400).default(86400),
  AUTH_LOGIN_PEPPER: optionalString,
  AUTH_LOGIN_PEPPER_VERSION: z.coerce.number().int().min(1).max(32767).default(1),
  AUTH_COOKIE_NAME: z.string().regex(/^[A-Za-z0-9_-]+$/).default('hid_access'),
  AUTH_COOKIE_SECURE: booleanString,
  AUTH_COOKIE_DOMAIN: optionalString,
  // Single sign-on on auth. (ADR-070; 0127; the product side): each product
  // host is an OpenID Connect relying party of the provider on auth. Off
  // unless AUTH_SSO_ISSUER is set; with all four unset, no SSO route exists
  // and sign-in, refresh and sign-out are exactly as before. Every cookie
  // stays host-only. Formats and start-up refusals: auth/sso/sso-config.ts.
  AUTH_SSO_ISSUER: optionalString,
  AUTH_SSO_INTERNAL_BASE_URL: optionalString,
  AUTH_SSO_CLIENTS: z.preprocess(emptyToUndefined, z.string().trim().max(16_384).optional()),
  // Client keys or secrets from the secret store; never logged or echoed.
  AUTH_SSO_CLIENT_CREDENTIALS: z.preprocess(emptyToUndefined, z.string().trim().max(65_536).optional()),
  HID_DEPLOYMENT_ENV: z.enum(['staging', 'production']).optional(),
  TURNSTILE_MODE: z.enum(['disabled', 'required']).default('disabled'),
  TURNSTILE_SECRET_KEY: optionalString,
  TURNSTILE_SITEVERIFY_URL: z.string().url().default('https://challenges.cloudflare.com/turnstile/v0/siteverify'),
  TURNSTILE_TIMEOUT_MS: z.coerce.number().int().min(250).max(10_000).default(3_000),
  OTP_HMAC_KEY_B64: optionalString,
  CONTACT_LOOKUP_HMAC_KEY_B64: optionalString,
  OTP_HMAC_KEY_VERSION: z.string().trim().min(1).max(64).default('local-v1'),
  OTP_EXPIRY_SECONDS: z.coerce.number().int().min(60).max(600).default(300),
  OTP_MAX_ATTEMPTS: z.coerce.number().int().min(1).max(10).default(5),
  OTP_RESEND_COOLDOWN_SECONDS: z.coerce.number().int().min(10).max(600).default(60),
  OTP_RATE_WINDOW_SECONDS: z.coerce.number().int().min(60).max(86_400).default(900),
  OTP_RATE_MAX_REQUESTS: z.coerce.number().int().min(1).max(100).default(5),
  // Patient sign-up without a NIN: network charges one public address may make
  // per OTP_RATE_WINDOW_SECONDS, in a bucket of its own (owner, 18 Dec 2026:
  // many people sign up at once behind one shared public address, so the
  // per-network count cannot be the tight one). A sign-up and each code it
  // asks for count once each. The per-email, per-enrollment and code-failure
  // limits still apply unchanged, and the NIN path has its own network budget
  // (NIN_START_NETWORK_MAX). An unset, empty or invalid value (not a whole
  // number from 1 to 5000) falls back to the default, never to 0 or to no limit.
  PATIENT_SIGNUP_NETWORK_MAX: outreachLimit(5000, 1000),
  // Sign-up with a NIN: starts one public address may make per
  // OTP_RATE_WINDOW_SECONDS (owner, 28 Dec 2026: its own higher limit). Much
  // lower than PATIENT_SIGNUP_NETWORK_MAX, because a start with a NIN not
  // checked before is a paid QoreID check. The codes these sign-ups ask for
  // count apart, at three times this number, so they never use up starts.
  // Turnstile and the per-contact, per-enrollment and code-failure limits are
  // unchanged. An unset, empty or invalid value (not a whole number from 1 to
  // 500) falls back to the default, never to 0 or to no limit.
  NIN_START_NETWORK_MAX: outreachLimit(500, 60),
  // The same starts per 24 hours (owner, 28 Dec 2026: 1,000 a day), so that a
  // run of full windows is not 96 times the number above. A start refused by
  // the short window does not count here. An unset, empty or invalid value
  // (not a whole number from 1 to 50000) falls back to the default.
  NIN_START_NETWORK_DAILY_MAX: outreachLimit(50_000, 1000),
  // One budget of wrong recovery codes per account, across its challenges and
  // purposes: the OTP_VERIFY_FAILURE_MAX-th wrong code within the window
  // suspends recovery for that account for one window, even for a correct
  // code. The defaults follow the platform MFA budget (the fifth failure in
  // 15 minutes blocks for 15 minutes). Never keyed by client IP.
  OTP_VERIFY_FAILURE_MAX: z.coerce.number().int().min(2).max(100).default(5),
  OTP_VERIFY_FAILURE_WINDOW_SECONDS: z.coerce.number().int().min(60).max(86_400).default(900),
  // Outreach Health ID (0119): what one volunteer may send at a busy outreach
  // (owner, 2026-11-13: "we are attending to hundreds of people"). Codes per
  // OTP_RATE_WINDOW_SECONDS, and per 24 hours; the database keeps a fixed
  // backstop of 2000 a day. Per person and per email the limits stay fixed.
  // An unset, empty or invalid value (not a whole number in range) falls back
  // to the default, never to 0 or to no limit.
  OUTREACH_HEALTH_ID_VOLUNTEER_WINDOW_MAX: outreachLimit(1000, 120),
  OUTREACH_HEALTH_ID_VOLUNTEER_DAILY_MAX: outreachLimit(2000, 1000),
  // 0120: Health IDs with no contact one volunteer may create in an hour.
  OUTREACH_HEALTH_ID_CREATIONS_PER_HOUR: outreachLimit(1000, 150),
  NOTIFICATION_API_URL: z.string().url().default('http://127.0.0.1:3007'),
  NOTIFICATION_SERVICE_IDENTITY_MODE: z.enum(['local-secret', 'jwt']).default('local-secret'),
  NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN: optionalSecret,
  NOTIFICATION_IDENTITY_WORKLOAD_TOKEN_FILE: optionalString,
  // Emergency-contact verification codes and emergency-access alerts reach
  // people who are not Health ID users. On by default: D-Eminence approved
  // production delivery for every patient on 2026-10-24, and production's task
  // definitions do not set the key; notification-api switched on one release
  // earlier. Only an explicit EMERGENCY_CONTACT_DELIVERY_ENABLED=false switches
  // it off (while off, adding a contact and sending a code answer 409). dev's
  // Terraform does not write "false" yet, so until it does the off switch is a
  // release that flips this default back. Unlike main, production is not
  // refused (it would crash-loop sign-in).
  EMERGENCY_CONTACT_DELIVERY_ENABLED: z.enum(['true', 'false']).default('true').transform((value) => value === 'true'),
  // The channels a contact may be added and alerted on. Production's
  // email-brevo profile cannot send SMS.
  EMERGENCY_CONTACT_CHANNELS: emergencyContactChannels,
  // When set, only these accounts (at most 20) may add contacts or send codes,
  // and every other patient is told delivery is off. Empty means every patient.
  EMERGENCY_CONTACT_PILOT_ACCOUNT_IDS: pilotAccountIds,
  // Interval for dispatching emergency-contact notifications while delivery is
  // enabled (owner decision O9: every 60 s). Zero disables it.
  // The outreach retention sweeper (owner decision 3 of 11 Nov 2026:
  // outreach registrations never linked to a Health ID are kept 1 year, then
  // redacted by 0116's sweep). 0 turns the timer off; never under NODE_ENV=test.
  OUTREACH_RETENTION_SWEEP_SECONDS: z.coerce.number().int().min(0).max(86_400).default(3_600),
  PATIENT_LIFECYCLE_SWEEP_SECONDS: z.coerce.number().int().min(0).max(3600).default(60),
  // Patient sharing (B4, migration 0095): a code default, on; production's
  // task definitions set no new key. While false, the patient and staff share
  // routes answer 404 as an older Identity does, and the website hides them.
  PATIENT_SHARES_ENABLED: z.enum(['true', 'false']).default('true').transform((value) => value === 'true'),
  // The "your records were opened" email (0095, D9): a code default, on. While
  // false the inbox notice is still written and no email is sent.
  RECORD_ACCESS_EMAIL_ENABLED: z.enum(['true', 'false']).default('true').transform((value) => value === 'true'),
  // APPT-1 (0155, 0156): appointments. Off by default: GET identity/appointment-call-list answers 503
  // APPOINTMENTS_NOT_AVAILABLE and the sweeper sends no appointment email or SMS. On in staging; in
  // production only after the clinical lead's checklist and the owner's go-live. SMS also needs the
  // Platform control appointment_sms_reminders_enabled, which 0156 seeds off.
  APPOINTMENTS_ENABLED: booleanString,
  // Delete my account (B5, migration 0096): a code default, on; production's
  // task definitions set no new key. While false, the patient routes answer
  // 404 as an older Identity does and the website hides the card; deletions
  // already scheduled still complete and their emails are still sent.
  ACCOUNT_DELETION_ENABLED: z.enum(['true', 'false']).default('true').transform((value) => value === 'true'),
  // Phone and computer notifications (B6, migration 0097): the VAPID public
  // key (87 base64url characters) and contact (mailto: or https:). Both plain
  // optional strings, never refused at boot: web-push.config.ts decides
  // whether push is on, and anything missing or invalid is off (the routes
  // answer 404 and nothing is sent). Production sets neither until the owner
  // creates the key pair. Identity never holds the private key.
  WEB_PUSH_VAPID_PUBLIC_KEY: optionalString,
  WEB_PUSH_SUBJECT: optionalString,
  // notification-api may spend two provider timeouts on one alert. The
  // dispatcher sends five alerts under a 120-second lease, so five of these
  // must stay below it (20 s at most).
  EMERGENCY_CONTACT_ALERT_TIMEOUT_MS: z.coerce.number().int().min(1000).max(20_000).default(12_000),
  OIDC_ISSUER_URL: optionalUrl,
  OIDC_AUDIENCE: optionalString,
  OIDC_JWKS_URL: optionalUrl,
  GOOGLE_OIDC_CLIENT_IDS: z.preprocess(emptyToUndefined, z.string().trim().min(3).max(4000).optional()),
  NIN_PROVIDER_MODE: z.enum(['unavailable', 'deferred', 'test']).default('unavailable'),
  NIN_LOOKUP_HMAC_KEY_B64: optionalString,
  NIN_ENCRYPTION_KEY_B64: optionalString,
  NIN_KEY_VERSION: z.string().trim().min(1).max(64).default('local-v1'),
  // QoreID is a separate, server-only verification integration. It must not
  // change the governed NIN-registration provider mode above.
  QOREID_ENABLED: booleanString,
  // The public NIN documentation still requires name claims. This separate
  // gate must remain false until QoreID confirms the NIN-only contract.
  QOREID_NIN_ONLY_ENROLLMENT_ENABLED: booleanString,
  // The signed-in "Verify NIN" (POST /identity/me/verification/nin) binds a NIN
  // on a name and date-of-birth match, without proof that the patient holds
  // it. On when unset (owner decision of 2026-10-27: sign-up has no NIN, and
  // this is how a patient adds one later); an explicit 'false' answers 503
  // before any lookup, quota charge or evidence write.
  QOREID_PATIENT_SELF_NIN_BINDING_ENABLED: z.enum(['true', 'false']).default('true').transform((value) => value === 'true'),
  QOREID_BASE_URL: z.string().url().default('https://api.qoreid.com'),
  QOREID_CLIENT_ID: optionalString,
  QOREID_CLIENT_SECRET: optionalString,
  // How long Identity waits for one QoreID request: 11 s by default (owner
  // Q118; #271 had 12 s), at most 20 s. The 20 s bounds one QoreID request
  // only: with 0137's wait for another check of the same NIN, a sign-up start
  // or a desk request can take up to 2 x QOREID_TIMEOUT_MS + 3 s plus database
  // time, and a sign-up start adds Turnstile (up to 2 x TURNSTILE_TIMEOUT_MS).
  // 11 s keeps a desk request's worst case inside the gateway's 30 s when the
  // database answers or fails at once (docs/INTERFACE_CONTRACT.md, Q108).
  // Every AWS environment (staging and production) sets 5 s
  // (infra/aws/src/hid-regional-stack.ts); this default applies only where it
  // is unset (local, CI). QoreID charges a check whether or not HID waits for
  // its answer (owner, 18 November 2026).
  QOREID_TIMEOUT_MS: z.coerce.number().int().min(250).max(20_000).default(11_000),
  // How long a patient NIN check keeps reading QoreID's answer after the
  // caller stopped waiting (QOREID_TIMEOUT_MS) (0137, Q109): QoreID charges the
  // check whether or not HID reads the answer, so the answer is read and kept
  // for the resubmit instead of being thrown away. Never less than
  // QOREID_TIMEOUT_MS. Not set in production's infrastructure configuration:
  // the default applies.
  QOREID_NIN_ANSWER_CEILING_MS: z.coerce.number().int().min(1_000).max(120_000).default(90_000),
  // QoreID's POST endpoints do not publish an idempotency contract. Keep
  // retries explicitly disabled rather than risking duplicate verification.
  QOREID_MAX_RETRIES: z.coerce.number().int().min(0).max(0).default(0),
  // Facility self sign-up's platform-wide daily QoreID CAC lookup cap (P4 A6).
  // Null when the value is invalid: self sign-up then stays closed.
  PROVIDER_SELF_SERVICE_QOREID_DAILY_CAP: selfServiceDailyCap,
  // One budget of wrong public-enrollment contact codes per recipient, across
  // its challenges and enrollments: the PATIENT_ENROLLMENT_CONTACT_FAILURE_MAX-th
  // wrong code within the window refuses every code for that recipient, a
  // correct one too, for one window. The defaults follow the documented budget
  // for a six-digit code (the fifth failure in 15 minutes blocks for 15
  // minutes); the bounds allow at most ten failures per 15 minutes. Never
  // keyed by client IP.
  PATIENT_ENROLLMENT_CONTACT_FAILURE_MAX: z.coerce.number().int().min(2).max(10).default(5),
  PATIENT_ENROLLMENT_CONTACT_FAILURE_WINDOW_SECONDS: z.coerce.number().int().min(900).max(86_400).default(900),
  IDENTITY_SERVICE_IDENTITY_MODE: z.enum(['local-secret', 'jwt']).default('local-secret'),
  IDENTITY_EHR_INTERNAL_SERVICE_TOKEN: optionalSecret,
  IDENTITY_LAB_INTERNAL_SERVICE_TOKEN: optionalSecret,
  IDENTITY_PHARMACY_INTERNAL_SERVICE_TOKEN: optionalSecret,
  IDENTITY_OCR_INTERNAL_SERVICE_TOKEN: optionalSecret,
  OUTREACH_IDENTITY_INTERNAL_SERVICE_TOKEN: optionalSecret,
  // Local development only: support-api's secret for the support Health ID check (0109).
  IDENTITY_SUPPORT_INTERNAL_SERVICE_TOKEN: optionalSecret,
  WORKLOAD_ISSUER_URL: optionalUrl,
  WORKLOAD_AUDIENCE: z.string().trim().min(3).default('hid-identity-api'),
  WORKLOAD_JWKS_URL: optionalUrl,
  IDENTITY_EHR_CALLER_SUBJECT: optionalString,
  IDENTITY_LAB_CALLER_SUBJECT: optionalString,
  IDENTITY_PHARMACY_CALLER_SUBJECT: optionalString,
  IDENTITY_OCR_CALLER_SUBJECT: optionalString,
  OUTREACH_CALLER_SUBJECT: optionalString,
  // The one workload subject the support Health ID check accepts (support-api). Set by Terraform only while the
  // support bot exists; without it the check answers 503, so support-api sends nothing to Lex.
  IDENTITY_SUPPORT_CALLER_SUBJECT: optionalString,
  ADMIN_IDENTITY_STATUS_URL: optionalUrl,
  ADMIN_EHR_STATUS_URL: optionalUrl,
  ADMIN_LAB_STATUS_URL: optionalUrl,
  ADMIN_PHARMACY_STATUS_URL: optionalUrl,
  ADMIN_OCR_STATUS_URL: optionalUrl,
  ADMIN_OUTREACH_STATUS_URL: optionalUrl,
  ADMIN_EVENT_DISPATCHER_STATUS_URL: optionalUrl,
  ADMIN_OPERATIONS_TIMEOUT_MS: z.coerce.number().int().min(250).max(5000).default(1500),
  // The admin System health page (monitoring plan, owner 3 Dec 2026). Every
  // value is optional and never refuses a boot: a missing or unusable one
  // makes only its card say it cannot be read. The alarm name prefixes read
  // (comma-separated; production keeps the legacy hid-staging- names), the
  // backup vault, the rescan status parameter, the release receipts' bucket
  // (default hid-staging-releases-<account>-<region>, as the deploy controller
  // names it) and prefix, and the AWS Budgets budget (default: the largest
  // monthly cost budget).
  OPS_HEALTH_ALARM_PREFIXES: z.preprocess(emptyToUndefined, z.string().default('hid-staging-,hid-production-')),
  OPS_HEALTH_BACKUP_VAULT: z.preprocess(emptyToUndefined, z.string().trim().default('hid-staging-backup')),
  OPS_HEALTH_RESCAN_PARAMETER: z.preprocess(emptyToUndefined, z.string().trim().default('/hid/production/ops/daily-image-rescan')),
  OPS_HEALTH_RELEASE_BUCKET: optionalString,
  OPS_HEALTH_RELEASE_PREFIX: z.preprocess(emptyToUndefined, z.string().trim().default('production/releases/')),
  OPS_HEALTH_BUDGET_NAME: optionalString,
  // The admin's security scan findings (GET /admin/operations/security-findings):
  // the private report bucket the daily image rescan writes (default
  // hid-production-rescan-reports-<account>-<region>, as Terraform names it)
  // and the one object identity-api may read in it. Optional: unset or
  // unusable, the findings list says it cannot be read.
  OPS_HEALTH_RESCAN_REPORT_BUCKET: optionalString,
  OPS_HEALTH_RESCAN_REPORT_KEY: z.preprocess(emptyToUndefined, z.string().trim().default('reports/latest.json')),
  // Public-site visits (Cloudflare Web Analytics for healthidentitydirectory.com
  // only): the account and site tags (not secret, from Terraform) and an API
  // token with Account Analytics Read only (Secrets Manager
  // /hid/production/cloudflare-analytics-read). Any one missing: the visits
  // card says not configured.
  CLOUDFLARE_ACCOUNT_TAG: optionalString,
  CLOUDFLARE_WEB_ANALYTICS_SITE_TAG: optionalString,
  CLOUDFLARE_ANALYTICS_TOKEN: optionalString,
  // A staff member's chosen facility, kept per sign-in (0129): 'off' (the
  // default) is today's behaviour, and reads and stores nothing, so an image
  // can ship before 0129. 'keep' stores the choice made with POST
  // /auth/facility and reports it on GET /auth/session and POST /auth/refresh;
  // 'ask' does the same and also answers 'default' while a staff sign-in has
  // made no choice, so the website asks where the user is working. Set it in
  // AWS with HID_STAFF_FACILITY_SELECTION_MODE at synth time, only once 0129
  // is applied: with it on, Identity refuses to start while the table or one
  // of its grants is missing (FacilitySelectionStartupCheck). Empty means off;
  // any other value refuses to boot.
  STAFF_FACILITY_SELECTION_MODE: z.preprocess(emptyToUndefined, z.enum(['off', 'keep', 'ask']).default('off')),
  // SX-8 (0140): keep the patient a staff sign-in has open across a reload,
  // for at most 8 hours, at one facility. Off (the default): the two
  // open-patient routes answer 404 and GET /auth/session never carries
  // openPatient. Set it in AWS with HID_STAFF_OPEN_PATIENT_ENABLED at synth
  // time, only once 0140 is applied: with it on, Identity refuses to start
  // while the table or one of its grants is missing (OpenPatientStartupCheck).
  STAFF_OPEN_PATIENT_ENABLED: booleanString,
  // SX-6 (0173): change your own password while signed in (POST
  // /identity/me/password). Off (the default): the route answers 404 and SX-5's
  // canChange.password stays false. Only with AUTH_MODE=local (Identity's own
  // sessions); with AUTH_MODE=oidc the route answers 404 whatever this says.
  // Turn it on only once 0173 is applied: with it on, Identity refuses to
  // start while 0173's function or its EXECUTE is missing
  // (StaffProfileChangeStartupCheck). The AWS synth setting
  // (HID_STAFF_PASSWORD_CHANGE_ENABLED) is a separate infra change, as SX-8's was.
  STAFF_PASSWORD_CHANGE_ENABLED: booleanString,
  // SX-6 (0173): edit your own name (POST /identity/me/staff-profile). Off
  // (the default): the route answers 404, SX-5's canChange.name stays false
  // and its answer carries no profileVersion. Also only with AUTH_MODE=local:
  // with AUTH_MODE=oidc a session has no Identity session id for 0173 to
  // check, so the route answers 404 whatever this says. The same start-up
  // check as the password change; the AWS synth setting
  // (HID_STAFF_NAME_CHANGE_ENABLED) is the same separate infra change.
  STAFF_NAME_CHANGE_ENABLED: booleanString,
  // ID-8a (0174): merge requests and the review list (no merge until ID-8b,
  // 0175). Off (the default): every /identity/patient-merges route answers
  // 404. Turn it on only once 0174 is applied: with it on, Identity refuses to
  // start while one of 0174's five functions or the runtime's EXECUTE on it
  // is missing (PatientMergeStartupCheck). 'true' or 'false' only; any other
  // value refuses to boot.
  PATIENT_MERGE_REQUESTS_ENABLED: booleanString,
  // ID-8b (0175): approve and undo carry out the merge (a link) and unlink it.
  // Off (the default): both routes answer 503 MERGE_UNAVAILABLE with a denied
  // audit row, as in ID-8a. Turn it on last, only once 0175, the service
  // reads and both suites are green on the integrated build: with it on,
  // Identity refuses to start while identity.approve_patient_merge,
  // identity.undo_patient_merge or the runtime's EXECUTE on either is missing
  // (PatientMergeStartupCheck). It does nothing while
  // PATIENT_MERGE_REQUESTS_ENABLED is false (every merge route answers 404).
  // 'true' or 'false' only; any other value refuses to boot.
  PATIENT_MERGE_APPROVE_ENABLED: booleanString,
  // CHW-1 (0176, owner decision Q130 A): the community health worker role.
  // Off (the default): Identity leaves community_health_worker out of the
  // Staff page's inviteOptions.roles and refuses an invitation or an SX-4
  // add naming it (400 STAFF_INVITATION_ROLE_NOT_ALLOWED), so the role stays
  // hidden even after 0176 applies. Exactly 'true' or 'false'. Set it in AWS
  // with HID_COMMUNITY_HEALTH_WORKER_ENABLED at synth time, only once 0176 is
  // applied and the website's screens for the role ship.
  COMMUNITY_HEALTH_WORKER_ENABLED: booleanString,
  // SX-7 (0206): a staff member's language and up to 12 Home shortcuts per
  // membership. Off (the default): GET and POST /identity/me/preferences and
  // POST /identity/me/shortcuts answer 404, and SX-5's
  // canChange.preferences stays false. Turn it on only once 0206 is applied:
  // with it on, the routes answer 503 while one of 0206's functions or the
  // runtime's EXECUTE on it is missing, and Identity logs that at start-up
  // (StaffPreferencesStartupCheck).
  // 'true' or 'false' only; any other value refuses to boot.
  STAFF_PREFERENCES_ENABLED: booleanString,
}).superRefine((environment, context) => {
  if (environment.AUTH_MODE === 'local') {
    if (!environment.AUTH_SIGNING_SECRET || environment.AUTH_SIGNING_SECRET.length < 32) {
      context.addIssue({ code: 'custom', path: ['AUTH_SIGNING_SECRET'], message: 'A minimum 32-character signing secret is required for local auth' });
    }
    if (!environment.AUTH_LOGIN_PEPPER || environment.AUTH_LOGIN_PEPPER.length < 32) {
      context.addIssue({ code: 'custom', path: ['AUTH_LOGIN_PEPPER'], message: 'A minimum 32-character independent login-attempt pepper is required' });
    }
  }
  if (environment.AUTH_MODE === 'oidc') {
    for (const key of ['OIDC_ISSUER_URL', 'OIDC_AUDIENCE', 'OIDC_JWKS_URL'] as const) {
      if (!environment[key]) context.addIssue({ code: 'custom', path: [key], message: `${key} is required for OIDC auth` });
    }
  }
  if (environment.GOOGLE_OIDC_CLIENT_IDS) {
    const clientIds = environment.GOOGLE_OIDC_CLIENT_IDS.split(',').map((value) => value.trim());
    if (environment.AUTH_MODE !== 'local') {
      context.addIssue({ code: 'custom', path: ['GOOGLE_OIDC_CLIENT_IDS'], message: 'Google cookie sessions require AUTH_MODE=local' });
    }
    if (clientIds.some((value) => value.length < 3 || value.length > 255)
        || new Set(clientIds).size !== clientIds.length) {
      context.addIssue({ code: 'custom', path: ['GOOGLE_OIDC_CLIENT_IDS'], message: 'Google client IDs must be unique, non-empty values' });
    }
  }
  // ADR-070: a single sign-on configuration with any issue never starts, in
  // any environment; with nothing set there is nothing to check.
  for (const message of ssoConfigurationIssues(environment)) {
    context.addIssue({ code: 'custom', path: ['AUTH_SSO_ISSUER'], message });
  }
  if (environment.NIN_PROVIDER_MODE === 'test') {
    if (environment.NODE_ENV !== 'test') context.addIssue({ code: 'custom', path: ['NIN_PROVIDER_MODE'], message: 'The deterministic NIN provider is test-only' });
    if (environment.HID_DEPLOYMENT_ENV === 'staging') context.addIssue({ code: 'custom', path: ['NIN_PROVIDER_MODE'], message: 'Staging NIN verification is deferred; test verification cannot be enabled' });
  }
  if (environment.NIN_PROVIDER_MODE === 'deferred' && environment.HID_DEPLOYMENT_ENV !== 'staging') {
    context.addIssue({ code: 'custom', path: ['NIN_PROVIDER_MODE'], message: 'Deferred NIN mode requires the explicit staging deployment profile' });
  }
  if (environment.QOREID_ENABLED) {
    for (const key of ['QOREID_CLIENT_ID', 'QOREID_CLIENT_SECRET'] as const) {
      if (!environment[key]) context.addIssue({ code: 'custom', path: [key], message: `${key} is required when QoreID verification is enabled` });
    }
    const qoreIdUrl = new URL(environment.QOREID_BASE_URL);
    if (qoreIdUrl.origin !== 'https://api.qoreid.com'
      || qoreIdUrl.username || qoreIdUrl.password
      || qoreIdUrl.pathname !== '/' || qoreIdUrl.search || qoreIdUrl.hash) {
      context.addIssue({ code: 'custom', path: ['QOREID_BASE_URL'], message: 'Enabled QoreID verification must use the approved QoreID API origin' });
    }
  }
  if (environment.QOREID_NIN_ONLY_ENROLLMENT_ENABLED && !environment.QOREID_ENABLED) {
    context.addIssue({ code: 'custom', path: ['QOREID_NIN_ONLY_ENROLLMENT_ENABLED'],
      message: 'NIN-only enrollment requires enabled QoreID verification' });
  }
  if (environment.NIN_LOOKUP_HMAC_KEY_B64 && !isBase64Key(environment.NIN_LOOKUP_HMAC_KEY_B64, 32)) {
    context.addIssue({ code: 'custom', path: ['NIN_LOOKUP_HMAC_KEY_B64'], message: 'The NIN lookup key must be exactly 32 base64-encoded bytes' });
  }
  if (environment.NIN_ENCRYPTION_KEY_B64 && !isBase64Key(environment.NIN_ENCRYPTION_KEY_B64, 32)) {
    context.addIssue({ code: 'custom', path: ['NIN_ENCRYPTION_KEY_B64'], message: 'The NIN encryption key must be exactly 32 base64-encoded bytes' });
  }
  if (environment.OTP_HMAC_KEY_B64 && !isBase64Key(environment.OTP_HMAC_KEY_B64, 32)) {
    context.addIssue({ code: 'custom', path: ['OTP_HMAC_KEY_B64'], message: 'The OTP HMAC key must be exactly 32 base64-encoded bytes' });
  }
  if (environment.CONTACT_LOOKUP_HMAC_KEY_B64 && !isBase64Key(environment.CONTACT_LOOKUP_HMAC_KEY_B64, 32)) {
    context.addIssue({ code: 'custom', path: ['CONTACT_LOOKUP_HMAC_KEY_B64'], message: 'The contact lookup key must be exactly 32 base64-encoded bytes' });
  }
  if (environment.NOTIFICATION_SERVICE_IDENTITY_MODE === 'local-secret'
      && !environment.NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN && environment.NODE_ENV !== 'test') {
    context.addIssue({ code: 'custom', path: ['NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN'], message: 'Local Identity-to-Notification calls require an ephemeral secret' });
  }
  if (environment.NOTIFICATION_SERVICE_IDENTITY_MODE === 'jwt'
      && !environment.NOTIFICATION_IDENTITY_WORKLOAD_TOKEN_FILE) {
    context.addIssue({ code: 'custom', path: ['NOTIFICATION_IDENTITY_WORKLOAD_TOKEN_FILE'], message: 'JWT Identity-to-Notification calls require a workload token file' });
  }
  if (environment.NODE_ENV === 'production') {
    if (environment.NODE_TLS_REJECT_UNAUTHORIZED === '0') context.addIssue({ code: 'custom',
      path: ['NODE_TLS_REJECT_UNAUTHORIZED'], message: 'Production TLS verification cannot be disabled globally' });
    if (databaseUrlOverridesTls(environment.DATABASE_URL)) context.addIssue({ code: 'custom',
      path: ['DATABASE_URL'], message: 'Production database URL must not override verified TLS configuration' });
    if (environment.IDENTITY_SERVICE_IDENTITY_MODE !== 'jwt') context.addIssue({ code: 'custom', path: ['IDENTITY_SERVICE_IDENTITY_MODE'], message: 'Production Identity callers require JWT workload identity' });
    for (const key of ['WORKLOAD_ISSUER_URL', 'WORKLOAD_JWKS_URL', 'IDENTITY_EHR_CALLER_SUBJECT', 'IDENTITY_LAB_CALLER_SUBJECT', 'IDENTITY_PHARMACY_CALLER_SUBJECT', 'IDENTITY_OCR_CALLER_SUBJECT', 'OUTREACH_CALLER_SUBJECT'] as const) {
      if (!environment[key]) context.addIssue({ code: 'custom', path: [key], message: `${key} is required in production` });
    }
    for (const key of ['IDENTITY_EHR_INTERNAL_SERVICE_TOKEN', 'IDENTITY_LAB_INTERNAL_SERVICE_TOKEN', 'IDENTITY_PHARMACY_INTERNAL_SERVICE_TOKEN', 'IDENTITY_OCR_INTERNAL_SERVICE_TOKEN', 'OUTREACH_IDENTITY_INTERNAL_SERVICE_TOKEN', 'IDENTITY_SUPPORT_INTERNAL_SERVICE_TOKEN'] as const) {
      if (environment[key]) context.addIssue({ code: 'custom', path: [key], message: 'Local service tokens are forbidden in production' });
    }
    for (const url of ['WORKLOAD_ISSUER_URL', 'WORKLOAD_JWKS_URL', 'OIDC_ISSUER_URL', 'OIDC_JWKS_URL'] as const) {
      if (environment[url] && new URL(environment[url]).protocol !== 'https:') context.addIssue({ code: 'custom', path: [url], message: `${url} must use HTTPS in production` });
    }
    const origins = environment.CORS_ORIGINS.split(',').map((origin) => origin.trim());
    for (const origin of origins) {
      try {
        const parsed = new URL(origin);
        if (parsed.origin !== origin || parsed.protocol !== 'https:') throw new Error('invalid origin');
      } catch {
        context.addIssue({ code: 'custom', path: ['CORS_ORIGINS'], message: 'Production CORS origins must be exact HTTPS origins without paths' });
        break;
      }
    }
    if (!environment.DATABASE_SSL) context.addIssue({ code: 'custom', path: ['DATABASE_SSL'], message: 'TLS is required in production' });
    if (!environment.DATABASE_SSL_ROOT_CERT_BASE64) context.addIssue({ code: 'custom', path: ['DATABASE_SSL_ROOT_CERT_BASE64'], message: 'The trusted PostgreSQL CA certificate is required in production' });
    if (!environment.AUTH_COOKIE_SECURE) context.addIssue({ code: 'custom', path: ['AUTH_COOKIE_SECURE'], message: 'Secure cookies are required in production' });
    if (environment.AUTH_COOKIE_DOMAIN) context.addIssue({ code: 'custom', path: ['AUTH_COOKIE_DOMAIN'], message: 'Production sessions must use host-only cookies; AUTH_COOKIE_DOMAIN must be absent' });
    if (!environment.HID_DEPLOYMENT_ENV) context.addIssue({ code: 'custom', path: ['HID_DEPLOYMENT_ENV'], message: 'A production or staging deployment profile is required' });
    if (environment.TURNSTILE_MODE !== 'required') context.addIssue({ code: 'custom', path: ['TURNSTILE_MODE'], message: 'Turnstile is required for public production authentication' });
    if (!environment.TURNSTILE_SECRET_KEY) context.addIssue({ code: 'custom', path: ['TURNSTILE_SECRET_KEY'], message: 'The server-only Turnstile secret is required in production' });
    if (new URL(environment.TURNSTILE_SITEVERIFY_URL).origin !== 'https://challenges.cloudflare.com') context.addIssue({ code: 'custom', path: ['TURNSTILE_SITEVERIFY_URL'], message: 'Production Turnstile validation must use Cloudflare Siteverify' });
    if (!environment.TRUST_PROXY_CIDRS) context.addIssue({ code: 'custom', path: ['TRUST_PROXY_CIDRS'], message: 'Approved reverse-proxy CIDRs are required in production' });
    else if (environment.TRUST_PROXY_CIDRS.split(',').map((value) => value.trim()).some((value) => !validProxyCidr(value))) context.addIssue({ code: 'custom', path: ['TRUST_PROXY_CIDRS'], message: 'TRUST_PROXY_CIDRS must contain only explicit IP addresses or CIDR ranges' });
    if (!environment.OTP_HMAC_KEY_B64) context.addIssue({ code: 'custom', path: ['OTP_HMAC_KEY_B64'], message: 'The server-only OTP HMAC key is required in production' });
    if (!environment.CONTACT_LOOKUP_HMAC_KEY_B64) context.addIssue({ code: 'custom', path: ['CONTACT_LOOKUP_HMAC_KEY_B64'], message: 'The server-only contact lookup key is required in production' });
    if (environment.NOTIFICATION_SERVICE_IDENTITY_MODE !== 'jwt') context.addIssue({ code: 'custom', path: ['NOTIFICATION_SERVICE_IDENTITY_MODE'], message: 'Production Identity-to-Notification calls require JWT workload identity' });
    if (environment.NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN) context.addIssue({ code: 'custom', path: ['NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN'], message: 'Local Notification service tokens are forbidden in production' });
    if (new URL(environment.NOTIFICATION_API_URL).protocol !== 'https:') context.addIssue({ code: 'custom', path: ['NOTIFICATION_API_URL'], message: 'Production Notification API URL must use HTTPS' });
  }
});

function isBase64Key(value: string, requiredBytes: number): boolean {
  try {
    const decoded = Buffer.from(value, 'base64');
    return decoded.length === requiredBytes && decoded.toString('base64') === value;
  } catch {
    return false;
  }
}

export type Environment = z.infer<typeof environmentSchema>;
export type StaffFacilitySelectionMode = Environment['STAFF_FACILITY_SELECTION_MODE'];
let cachedEnvironment: Environment | undefined;

export function getEnvironment(): Environment {
  if (cachedEnvironment) return cachedEnvironment;
  const result = environmentSchema.safeParse(process.env);
  if (!result.success) {
    const details = result.error.issues.map((issue) => `${issue.path.join('.') || 'environment'}: ${issue.message}`).join('; ');
    throw new Error(`Invalid Identity service configuration: ${details}`);
  }
  cachedEnvironment = result.data;
  return result.data;
}

export function resetEnvironmentForTests(): void {
  cachedEnvironment = undefined;
}

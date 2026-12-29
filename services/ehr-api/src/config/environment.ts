import { isIP } from 'node:net';
import { z } from 'zod';

const emptyToUndefined = (value: unknown): unknown =>
  typeof value === 'string' && value.trim() === '' ? undefined : value;

const optionalString = z.preprocess(emptyToUndefined, z.string().trim().min(1).optional());
const optionalUrl = z.preprocess(emptyToUndefined, z.string().url().optional());
const optionalSecret = z.preprocess(emptyToUndefined, z.string().min(32).optional());
const optionalPostgresUrl = z.preprocess(
  emptyToUndefined,
  z.string().url().startsWith('postgresql://').optional(),
);
const booleanString = z
  .enum(['true', 'false'])
  .default('false')
  .transform((value) => value === 'true');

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

/**
 * OFFLINE_ESCROW_KEYS is `{"<version>":"<base64url of 32 bytes>"}`. Returns the
 * versions and their secrets, or undefined when the value is missing or any
 * entry is malformed (a partly valid set is never used).
 */
export function parseOfflineEscrowKeys(value: string | undefined): ReadonlyMap<number, Buffer> | undefined {
  if (!value) return undefined;
  let parsed: unknown;
  try {
    parsed = JSON.parse(value);
  } catch {
    return undefined;
  }
  if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) return undefined;
  const keys = new Map<number, Buffer>();
  for (const [version, secret] of Object.entries(parsed)) {
    if (!/^[1-9][0-9]{0,5}$/.test(version) || typeof secret !== 'string' || !/^[A-Za-z0-9_-]{43}$/.test(secret)) {
      return undefined;
    }
    const bytes = Buffer.from(secret, 'base64url');
    if (bytes.length !== 32) return undefined;
    keys.set(Number(version), bytes);
  }
  return keys.size > 0 ? keys : undefined;
}

const environmentSchema = z
  .object({
    NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
    NODE_TLS_REJECT_UNAUTHORIZED: optionalString,
    PORT: z.coerce.number().int().min(1).max(65_535).default(3002),
    AI_ENABLED: booleanString,
    AI_GENERATION_MODEL_ID: z.string().trim().min(1).default('claude-sonnet-4-6'),
    ANTHROPIC_API_KEY: z.preprocess(emptyToUndefined, z.string().min(20).regex(/^\S+$/).optional()),
    ANTHROPIC_PROCESSING_APPROVED: booleanString,
    AI_EMBEDDING_MODEL_ID: z.string().trim().min(1).default('amazon.titan-embed-text-v2:0'),
    AI_REQUEST_TIMEOUT_MS: z.coerce.number().int().min(1000).max(60_000).default(20_000),
    DATABASE_URL: z.string().url().startsWith('postgresql://'),
    LAB_API_URL: z.string().url().default('http://127.0.0.1:3003'),
    LAB_INTERNAL_SERVICE_TOKEN: optionalSecret,
    LAB_SERVICE_IDENTITY_MODE: z.enum(['local-secret','jwt']).default('local-secret'),
    LAB_EHR_WORKLOAD_TOKEN_FILE: optionalString,
    PHARMACY_API_URL: z.string().url().default('http://127.0.0.1:3004'),
    PHARMACY_INTERNAL_SERVICE_TOKEN: optionalSecret,
    PHARMACY_SERVICE_IDENTITY_MODE: z.enum(['local-secret','jwt']).default('local-secret'),
    PHARMACY_EHR_WORKLOAD_TOKEN_FILE: optionalString,
    IDENTITY_API_URL: z.string().url().default('http://127.0.0.1:3001'),
    IDENTITY_SERVICE_IDENTITY_MODE: z.enum(['local-secret', 'jwt']).default('local-secret'),
    IDENTITY_EHR_INTERNAL_SERVICE_TOKEN: optionalSecret,
    IDENTITY_EHR_WORKLOAD_TOKEN_FILE: optionalString,
    EHR_INTERNAL_SERVICE_TOKEN: optionalSecret,
    EHR_SERVICE_IDENTITY_MODE: z.enum(['local-secret', 'jwt']).default('local-secret'),
    EHR_WORKLOAD_ISSUER_URL: optionalUrl,
    EHR_WORKLOAD_AUDIENCE: optionalString,
    EHR_WORKLOAD_JWKS_URL: optionalUrl,
    EHR_OCR_CALLER_SUBJECT: optionalString,
    OUTREACH_IDENTITY_SERVICE_IDENTITY_MODE: z.enum(['unavailable', 'local-secret', 'jwt']).default('unavailable'),
    OUTREACH_IDENTITY_INTERNAL_SERVICE_TOKEN: optionalSecret,
    OUTREACH_CALLER_SUBJECT: optionalString,
    DATABASE_SSL: booleanString,
    DATABASE_SSL_ROOT_CERT_BASE64: optionalString,
    DATABASE_POOL_MAX: z.coerce.number().int().min(2).max(100).default(10),
    WORKLOAD_DATABASE_URL: optionalPostgresUrl,
    WORKLOAD_DATABASE_POOL_MAX: z.coerce.number().int().min(1).max(20).default(3),
    CORS_ORIGINS: z.string().min(1),
    TRUST_PROXY_CIDRS: optionalString,
    STORAGE_MODE: z.enum(['s3', 'disabled']),
    S3_ENDPOINT: optionalUrl,
    S3_REGION: z.string().min(1).default('eu-west-1'),
    S3_BUCKET: optionalString,
    S3_ACCESS_KEY_ID: optionalString,
    S3_SECRET_ACCESS_KEY: optionalString,
    S3_FORCE_PATH_STYLE: booleanString,
    S3_KMS_KEY_ID: optionalString,
    OFFLINE_ESCROW_ENABLED: booleanString,
    OFFLINE_ESCROW_KEYS: optionalString,
    // Prescription strength, form, duration, quantity and priority (0125): off by default, off is exactly as before.
    PRESCRIPTION_DISPENSING_DETAILS_ENABLED: booleanString,
    // Refills on new prescriptions (ORD-12, needs 0154): off by default, separate from 0125's setting; off is exactly
    // as before (refillsAllowed refused like any field the route does not take).
    PRESCRIPTION_REFILLS_ENABLED: booleanString,
    // APPT-1 (0155, 0156): appointments. Off by default; every appointment route answers 503
    // APPOINTMENTS_NOT_AVAILABLE and the reminder sweep does not run. On in staging and at the sealed
    // demo and QA facilities; in production only after the clinical lead's checklist and the owner's go-live.
    APPOINTMENTS_ENABLED: booleanString,
    // BILL-1 (0157-0162): patient billing. Off by default; the sealed QA and demo facilities are on regardless.
    COMMERCIAL_BILLING_ENABLED: booleanString,
    // BILL-3: pay-before for pharmacy and lab may be saved only once the clinical lead signs it.
    COMMERCIAL_PAY_BEFORE_ENABLED: booleanString,
    // BILL-14: paying online through the facility's own Paystack account; off everywhere until approved.
    COMMERCIAL_ONLINE_PAYMENT_ENABLED: booleanString,
    // ED-1 (0163, 0164): the emergency department board. Off by default; every board route answers 503
    // ED_BOARD_NOT_AVAILABLE. One switch for the whole process: it does not look at the facility. Production is the
    // one deployment and serves the sealed demo and QA facilities beside the real ones (0098), so it cannot be on for
    // the demo and QA facilities alone: they get the board at the go-live with every other facility. Off in
    // production until the clinical lead's checklist (the triage scale first) and the owner's go-live; on only for
    // local development and tests.
    ED_BOARD_ENABLED: booleanString,
    // A lab request by its test name only (0166): off by default, off is exactly as before. Stays off until 0165's
    // sensitive-test list build is live. The first switch-on in production is recorded (hid-system#258); after it
    // lab-api stays at or above 0166's image.
    LAB_REQUEST_NAME_ONLY_ENABLED: booleanString,
    // A diagnosis by its name only, and codeStatus on a diagnosis create (0166): off by default, off is exactly as before.
    // Stays off until 0165's sensitive-test list build is live, as the lab request setting does. The first switch-on in
    // production is recorded (hid-system#258); after it lab-api stays at or above 0166's image.
    DIAGNOSIS_NAME_ONLY_ENABLED: booleanString,
    // Notices to the ordering doctor (ORD-11, needs 0168): off by default. Off, the four routes answer 503
    // ORDER_NOTICES_UNAVAILABLE without reading the database, and the sweep does not run.
    ORDER_NOTICES_ENABLED: booleanString,
    // Several tests in one lab request (ORD-6, 0169): off by default. It stops new groups only: while off POST
    // .../lab-request-groups refuses a new group (503 LAB_REQUEST_GROUPS_UNAVAILABLE) and answers a same-key retry of
    // a stored one, the catalogue status's labRequestGroups is false, and createInTransaction writes a null group
    // (option (b), so an order set's tests are saved as separate requests). Groups already written are always
    // answered (requestGroupId, the list's ?requestGroupId=). This image selects the column whatever the setting, so
    // it needs 0169 applied.
    LAB_REQUEST_GROUPS_ENABLED: booleanString,
    // Records patients add themselves (0185): on by default (the owner's decision of 4 November 2026), so production
    // always has the setting written, 'true' or 'false', by Terraform. 'false' answers a plain 404 on their routes and
    // leaves them out of the records answer and both chats. This image needs 0185 applied, or 'false', and 'false' until
    // the website that reads them is live (INTERFACE_CONTRACT.md, "Records patients add themselves").
    PATIENT_ENTRIES_ENABLED: z.enum(['true', 'false']).default('true').transform((value) => value === 'true'),
    // Card links (0186): a code default, on since the owner's decision of 4 Nov 2026 after legal approval (NDPA,
    // D13); written in production as the setting above. false switches it off: GET card-share/records answers a plain
    // 404.
    CARD_LINKS_ENABLED: z.enum(['true', 'false']).default('true').transform((value) => value === 'true'),
    // Photos and files on those records (0187), their own switch (4 Nov 2026), OFF by default (28 Dec 2026): patients'
    // uploads wait for the written approval. Off answers the upload routes' plain 404, leaves documents empty and the
    // records answer's patientEntryFiles flag out, and no chat reads the files. Text entries are unaffected. 'true' needs
    // 0187 applied, that approval, and the website that reads the files live first (INTERFACE_CONTRACT.md section 60).
    PATIENT_ENTRY_FILES_ENABLED: booleanString,
  })
  .superRefine((environment, context) => {
    if (environment.AI_ENABLED) {
      if (!/^claude-[a-z0-9-]+$/.test(environment.AI_GENERATION_MODEL_ID)) context.addIssue({ code: 'custom', path: ['AI_GENERATION_MODEL_ID'],
        message: 'Direct Claude generation requires a first-party Claude model ID' });
      if (!environment.ANTHROPIC_API_KEY) context.addIssue({ code: 'custom', path: ['ANTHROPIC_API_KEY'],
        message: 'Direct Claude generation requires a server-side API key' });
      if (!environment.ANTHROPIC_PROCESSING_APPROVED) context.addIssue({ code: 'custom', path: ['ANTHROPIC_PROCESSING_APPROVED'],
        message: 'Direct Claude generation requires approved US processing' });
    }
    if (environment.EHR_SERVICE_IDENTITY_MODE === 'local-secret'
        && !environment.EHR_INTERNAL_SERVICE_TOKEN && environment.NODE_ENV !== 'test') {
      context.addIssue({ code: 'custom', path: ['EHR_INTERNAL_SERVICE_TOKEN'],
        message: 'Local OCR-to-EHR service identity requires an ephemeral secret' });
    }
    if (environment.EHR_SERVICE_IDENTITY_MODE === 'jwt') {
      for (const key of ['EHR_WORKLOAD_ISSUER_URL', 'EHR_WORKLOAD_AUDIENCE',
        'EHR_WORKLOAD_JWKS_URL', 'EHR_OCR_CALLER_SUBJECT'] as const) {
        if (!environment[key]) context.addIssue({ code: 'custom', path: [key],
          message: `${key} is required for JWT OCR workload identity` });
      }
    }
    if(environment.NODE_ENV==='production'&&environment.LAB_SERVICE_IDENTITY_MODE!=='jwt')context.addIssue({code:'custom',path:['LAB_SERVICE_IDENTITY_MODE'],message:'Production Lab calls require JWT workload identity'});
    if(environment.NODE_ENV==='production'&&environment.PHARMACY_SERVICE_IDENTITY_MODE!=='jwt')context.addIssue({code:'custom',path:['PHARMACY_SERVICE_IDENTITY_MODE'],message:'Production Pharmacy calls require JWT workload identity'});
    if(environment.NODE_ENV==='production'&&environment.IDENTITY_SERVICE_IDENTITY_MODE!=='jwt')context.addIssue({code:'custom',path:['IDENTITY_SERVICE_IDENTITY_MODE'],message:'Production Identity calls require JWT workload identity'});
    if(environment.NODE_ENV==='production'&&environment.EHR_SERVICE_IDENTITY_MODE!=='jwt')context.addIssue({code:'custom',path:['EHR_SERVICE_IDENTITY_MODE'],message:'Production OCR-to-EHR calls require JWT workload identity'});
    if(environment.NODE_ENV==='production'&&environment.LAB_INTERNAL_SERVICE_TOKEN)context.addIssue({code:'custom',path:['LAB_INTERNAL_SERVICE_TOKEN'],message:'Local Lab service tokens are forbidden in production'});
    if(environment.NODE_ENV==='production'&&environment.PHARMACY_INTERNAL_SERVICE_TOKEN)context.addIssue({code:'custom',path:['PHARMACY_INTERNAL_SERVICE_TOKEN'],message:'Local Pharmacy service tokens are forbidden in production'});
    if(environment.NODE_ENV==='production'&&environment.IDENTITY_EHR_INTERNAL_SERVICE_TOKEN)context.addIssue({code:'custom',path:['IDENTITY_EHR_INTERNAL_SERVICE_TOKEN'],message:'Local Identity service tokens are forbidden in production'});
    if(environment.NODE_ENV==='production'&&environment.EHR_INTERNAL_SERVICE_TOKEN)context.addIssue({code:'custom',path:['EHR_INTERNAL_SERVICE_TOKEN'],message:'Local EHR service tokens are forbidden in production'});
    if(environment.LAB_SERVICE_IDENTITY_MODE==='jwt'&&!environment.LAB_EHR_WORKLOAD_TOKEN_FILE)context.addIssue({code:'custom',path:['LAB_EHR_WORKLOAD_TOKEN_FILE'],message:'LAB_EHR_WORKLOAD_TOKEN_FILE is required for JWT workload identity'});
    if(environment.PHARMACY_SERVICE_IDENTITY_MODE==='jwt'&&!environment.PHARMACY_EHR_WORKLOAD_TOKEN_FILE)context.addIssue({code:'custom',path:['PHARMACY_EHR_WORKLOAD_TOKEN_FILE'],message:'PHARMACY_EHR_WORKLOAD_TOKEN_FILE is required for JWT workload identity'});
    if(environment.IDENTITY_SERVICE_IDENTITY_MODE==='jwt'&&!environment.IDENTITY_EHR_WORKLOAD_TOKEN_FILE)context.addIssue({code:'custom',path:['IDENTITY_EHR_WORKLOAD_TOKEN_FILE'],message:'IDENTITY_EHR_WORKLOAD_TOKEN_FILE is required for JWT workload identity'});
    if(environment.OUTREACH_IDENTITY_SERVICE_IDENTITY_MODE==='local-secret'&&!environment.OUTREACH_IDENTITY_INTERNAL_SERVICE_TOKEN)context.addIssue({code:'custom',path:['OUTREACH_IDENTITY_INTERNAL_SERVICE_TOKEN'],message:'Local Outreach-to-Identity calls require an ephemeral secret'});
    if(environment.OUTREACH_IDENTITY_SERVICE_IDENTITY_MODE==='jwt'&&!environment.OUTREACH_CALLER_SUBJECT)context.addIssue({code:'custom',path:['OUTREACH_CALLER_SUBJECT'],message:'OUTREACH_CALLER_SUBJECT is required for JWT workload identity'});
    if(environment.NODE_ENV==='production'&&environment.OUTREACH_IDENTITY_SERVICE_IDENTITY_MODE!=='jwt')context.addIssue({code:'custom',path:['OUTREACH_IDENTITY_SERVICE_IDENTITY_MODE'],message:'Production Outreach-to-Identity calls require JWT workload identity'});
    if(environment.NODE_ENV==='production'&&environment.OUTREACH_IDENTITY_INTERNAL_SERVICE_TOKEN)context.addIssue({code:'custom',path:['OUTREACH_IDENTITY_INTERNAL_SERVICE_TOKEN'],message:'Local Outreach service tokens are forbidden in production'});
    const workloadKeys = [
      'WORKLOAD_DATABASE_URL',
    ] as const;
    const workloadConfigured = workloadKeys.some((key) => Boolean(environment[key]));
    if (workloadConfigured || environment.NODE_ENV === 'production') {
      for (const key of workloadKeys) {
        if (!environment[key]) {
          context.addIssue({
            code: 'custom',
            path: [key],
            message: `${key} is required for the isolated document-scanner workload`,
          });
        }
      }
    }
    if (environment.OFFLINE_ESCROW_ENABLED && !parseOfflineEscrowKeys(environment.OFFLINE_ESCROW_KEYS)) {
      context.addIssue({ code: 'custom', path: ['OFFLINE_ESCROW_KEYS'],
        message: 'Offline escrow requires OFFLINE_ESCROW_KEYS as a JSON object of key versions to 32-byte base64url secrets' });
    }
    if (environment.STORAGE_MODE === 's3') {
      for (const key of ['S3_BUCKET'] as const) {
        if (!environment[key]) {
          context.addIssue({ code: 'custom', path: [key], message: `${key} is required for S3 storage` });
        }
      }
      if (Boolean(environment.S3_ACCESS_KEY_ID) !== Boolean(environment.S3_SECRET_ACCESS_KEY)) {
        context.addIssue({ code: 'custom', path: ['S3_ACCESS_KEY_ID'], message: 'S3 access key and secret must be provided together' });
      }
    }
    if (environment.NODE_ENV === 'production') {
      if (environment.NODE_TLS_REJECT_UNAUTHORIZED === '0') context.addIssue({ code: 'custom',
        path: ['NODE_TLS_REJECT_UNAUTHORIZED'], message: 'Production TLS verification cannot be disabled globally' });
      for (const [key, value] of [['DATABASE_URL', environment.DATABASE_URL],
        ['WORKLOAD_DATABASE_URL', environment.WORKLOAD_DATABASE_URL]] as const) {
        if (value && databaseUrlOverridesTls(value)) context.addIssue({ code: 'custom', path: [key],
          message: 'Production database URL must not override verified TLS configuration' });
      }
      const origins = environment.CORS_ORIGINS.split(',').map((origin) => origin.trim());
      for (const origin of origins) {
        try {
          const parsed = new URL(origin);
          if (parsed.origin !== origin || parsed.protocol !== 'https:') throw new Error('invalid origin');
        } catch {
          context.addIssue({
            code: 'custom', path: ['CORS_ORIGINS'],
            message: 'Production CORS origins must be exact HTTPS origins without paths',
          });
          break;
        }
      }
      if (!environment.DATABASE_SSL) {
        context.addIssue({ code: 'custom', path: ['DATABASE_SSL'], message: 'TLS is required in production' });
      }
      if (!environment.DATABASE_SSL_ROOT_CERT_BASE64) {
        context.addIssue({
          code: 'custom', path: ['DATABASE_SSL_ROOT_CERT_BASE64'],
          message: 'The trusted PostgreSQL CA certificate is required in production',
        });
      }
      if (!environment.TRUST_PROXY_CIDRS) {
        context.addIssue({
          code: 'custom', path: ['TRUST_PROXY_CIDRS'],
          message: 'Approved reverse-proxy CIDRs are required in production',
        });
      } else if (environment.TRUST_PROXY_CIDRS.split(',')
        .map((cidr) => cidr.trim())
        .some((cidr) => !validProxyCidr(cidr))) {
        context.addIssue({
          code: 'custom', path: ['TRUST_PROXY_CIDRS'],
          message: 'TRUST_PROXY_CIDRS must contain only explicit IP addresses or CIDR ranges',
        });
      }
      if (environment.STORAGE_MODE !== 's3') {
        context.addIssue({ code: 'custom', path: ['STORAGE_MODE'], message: 'S3 storage is required in production' });
      }
      if (!environment.S3_KMS_KEY_ID) {
        context.addIssue({
          code: 'custom', path: ['S3_KMS_KEY_ID'],
          message: 'A KMS key is required for production PHI storage',
        });
      }
      for (const key of [
        'LAB_API_URL',
        'PHARMACY_API_URL',
        'IDENTITY_API_URL',
        'EHR_WORKLOAD_ISSUER_URL',
        'EHR_WORKLOAD_JWKS_URL',
        'S3_ENDPOINT',
      ] as const) {
        if (environment[key] && new URL(environment[key]).protocol !== 'https:') {
          context.addIssue({ code: 'custom', path: [key], message: `${key} must use HTTPS in production` });
        }
      }
    }
  });

export type Environment = z.infer<typeof environmentSchema>;

let cachedEnvironment: Environment | undefined;

export function getEnvironment(): Environment {
  if (cachedEnvironment) return cachedEnvironment;
  const result = environmentSchema.safeParse(process.env);
  if (!result.success) {
    const details = result.error.issues
      .map((issue) => `${issue.path.join('.') || 'environment'}: ${issue.message}`)
      .join('; ');
    throw new Error(`Invalid server configuration: ${details}`);
  }
  cachedEnvironment = result.data;
  return result.data;
}

export function resetEnvironmentForTests(): void {
  cachedEnvironment = undefined;
}

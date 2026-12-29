import { z } from 'zod';

const empty = (value: unknown) => typeof value === 'string' && !value.trim() ? undefined : value;
const optional = z.preprocess(empty, z.string().trim().min(1).optional());
const optionalUrl = z.preprocess(empty, z.string().url().optional());

const schema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  HID_DEPLOYMENT_ENV: z.enum(['development', 'staging', 'production']).default('production'),
  NODE_TLS_REJECT_UNAUTHORIZED: optional,
  PORT: z.coerce.number().int().min(1).max(65_535).default(3007),
  NOTIFICATION_PROVIDER_MODE: z.enum(['disabled', 'test', 'live']).default('disabled'),
  NOTIFICATION_DELIVERY_PROFILE: z.enum(['full', 'email-only', 'email-brevo', 'email-sms-brevo']).default('full'),
  NOTIFICATION_PROVIDER_TIMEOUT_MS: z.coerce.number().int().min(250).max(15_000).default(5_000),
  NOTIFICATION_WORKLOAD_IDENTITY_MODE: z.enum(['local-secret', 'jwt']).default('local-secret'),
  NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN: optional,
  WORKLOAD_ISSUER_URL: optionalUrl,
  WORKLOAD_JWKS_URL: optionalUrl,
  WORKLOAD_AUDIENCE: z.string().trim().min(3).default('hid-notification-api'),
  IDENTITY_CALLER_SUBJECT: optional,
  AWS_REGION: optional,
  AWS_ACCESS_KEY_ID: optional,
  AWS_SECRET_ACCESS_KEY: optional,
  SES_FROM_ADDRESS: z.preprocess(empty, z.string().email().optional()),
  TERMII_BASE_URL: optionalUrl,
  TERMII_API_KEY: optional,
  TERMII_SENDER_ID: optional,
  TERMII_CHANNEL: z.string().trim().min(1).max(32).default('generic'),
  META_GRAPH_BASE_URL: z.string().url().default('https://graph.facebook.com'),
  META_GRAPH_API_VERSION: z.string().regex(/^v\d+\.\d+$/).default('v25.0'),
  META_PHONE_NUMBER_ID: optional,
  META_ACCESS_TOKEN: optional,
  META_OTP_TEMPLATE_NAME: optional,
  META_OTP_TEMPLATE_LANGUAGE: z.string().trim().min(2).max(16).default('en_US'),
  BREVO_API_KEY: optional,
  BREVO_EMAIL_FROM: z.preprocess(empty, z.string().email().optional()),
  BREVO_SMS_SENDER: optional,
  BREVO_WHATSAPP_SENDER: optional,
  // Emergency-contact verification codes and emergency-access alerts reach
  // people who are not Health ID users. On by default: D-Eminence approved
  // production delivery on 2026-10-24, and production's task definition does
  // not set the key. Only an explicit EMERGENCY_CONTACT_DELIVERY_ENABLED=false
  // switches it off. dev's Terraform does not write "false" yet (it leaves the
  // key out when its switch is off), so until it does the off switch is a
  // release that flips this default back. Switch identity-api off first.
  EMERGENCY_CONTACT_DELIVERY_ENABLED: z.enum(['true', 'false']).default('true').transform((value) => value === 'true'),
  // Health ID support, named in every alert for stopping alerts and, when the
  // facility has no alert phone, for questions. Configured in this service only.
  EMERGENCY_CONTACT_SUPPORT_PHONE: z.preprocess(empty, z.string().trim().regex(/^\+[1-9]\d{7,14}$/, 'must be an E.164 phone number').default('+2347026717252')),
  EMERGENCY_CONTACT_SUPPORT_EMAIL: z.preprocess(empty, z.string().trim().email().max(254).default('support@healthidentitydirectory.com')),
  // Phone and computer notifications (B6, 0097): the VAPID key pair and
  // contact. Plain optional strings, never refused at boot (no production
  // requirement below): providers/web-push.ts decides whether push is on, and
  // anything missing, invalid or mismatched is off (N1 answers 404). The
  // private key is an ECS secret (webPushVapidPrivateKey in the
  // notification-provider secret) and never appears in a log or answer.
  WEB_PUSH_VAPID_PUBLIC_KEY: optional,
  WEB_PUSH_VAPID_PRIVATE_KEY: optional,
  WEB_PUSH_SUBJECT: optional,
  // Card links (0186): a code default, on since the owner's decision of 4 Nov
  // 2026 after legal approval (NDPA, D13), so production always has it
  // written, true or false, by Terraform. false switches it off: the four
  // card-link email routes answer 404 and send nothing.
  CARD_LINKS_ENABLED: z.enum(['true', 'false']).default('true').transform((value) => value === 'true'),
}).superRefine((value, context) => {
  if (value.NOTIFICATION_PROVIDER_MODE === 'test' && value.NODE_ENV !== 'test') {
    context.addIssue({ code: 'custom', path: ['NOTIFICATION_PROVIDER_MODE'], message: 'Deterministic notification providers are test-only' });
  }
  if (value.NODE_ENV === 'production') {
    if (value.NODE_TLS_REJECT_UNAUTHORIZED === '0') context.addIssue({ code: 'custom', path: ['NODE_TLS_REJECT_UNAUTHORIZED'], message: 'Production TLS verification cannot be disabled' });
    if (value.NOTIFICATION_PROVIDER_MODE !== 'live') context.addIssue({ code: 'custom', path: ['NOTIFICATION_PROVIDER_MODE'], message: 'Live providers are required in production' });
    if (value.NOTIFICATION_WORKLOAD_IDENTITY_MODE !== 'jwt') context.addIssue({ code: 'custom', path: ['NOTIFICATION_WORKLOAD_IDENTITY_MODE'], message: 'JWT workload identity is required in production' });
    for (const key of ['WORKLOAD_ISSUER_URL','WORKLOAD_JWKS_URL','IDENTITY_CALLER_SUBJECT','AWS_REGION','SES_FROM_ADDRESS'] as const) {
      if (!value[key]) context.addIssue({ code: 'custom', path: [key], message: `${key} is required in production` });
    }
    if (value.NOTIFICATION_DELIVERY_PROFILE === 'full') {
      for (const key of ['TERMII_BASE_URL','TERMII_API_KEY','TERMII_SENDER_ID','META_PHONE_NUMBER_ID','META_ACCESS_TOKEN','META_OTP_TEMPLATE_NAME','BREVO_API_KEY'] as const) {
        if (!value[key]) context.addIssue({ code: 'custom', path: [key], message: `${key} is required in production` });
      }
    }
    if (['email-brevo', 'email-sms-brevo'].includes(value.NOTIFICATION_DELIVERY_PROFILE)) {
      for (const key of ['BREVO_API_KEY', 'BREVO_EMAIL_FROM'] as const) {
        if (!value[key]) context.addIssue({ code: 'custom', path: [key], message: `${key} is required for email fallback` });
      }
    }
    if (value.NOTIFICATION_DELIVERY_PROFILE === 'email-sms-brevo') {
      for (const key of ['TERMII_BASE_URL', 'TERMII_API_KEY', 'TERMII_SENDER_ID', 'BREVO_SMS_SENDER'] as const) {
        if (!value[key]) context.addIssue({ code: 'custom', path: [key], message: `${key} is required for SMS delivery` });
      }
    }
    if (value.AWS_ACCESS_KEY_ID || value.AWS_SECRET_ACCESS_KEY) context.addIssue({ code: 'custom', path: ['AWS_ACCESS_KEY_ID'], message: 'Static AWS credentials are forbidden in production' });
    for (const key of ['WORKLOAD_ISSUER_URL','WORKLOAD_JWKS_URL','TERMII_BASE_URL'] as const) {
      if (value[key] && new URL(value[key]).protocol !== 'https:') context.addIssue({ code: 'custom', path: [key], message: `${key} must use HTTPS` });
    }
  }
});

export type Environment = z.infer<typeof schema>;
let cached: Environment | undefined;
export function getEnvironment(): Environment {
  if (cached) return cached;
  const parsed = schema.safeParse(process.env);
  if (!parsed.success) throw new Error(`Invalid Notification API configuration: ${parsed.error.issues.map(issue => `${issue.path.join('.')}: ${issue.message}`).join('; ')}`);
  return cached = parsed.data;
}
export function resetEnvironmentForTests() { cached = undefined; }

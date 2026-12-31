import { alertTime, type MessageContent } from './provider.types';

/**
 * The Health ID team's inbox for "Book a demo" and "Earn with Health ID"
 * (owner decision of 31 December 2026). Fixed here: no caller can name
 * another recipient. The website shows the same address (demo-request.ts).
 */
export const DEMO_REQUEST_INBOX = 'hello@healthidentitydirectory.com';

export const DEMO_PRODUCT_LABELS = {
  ehr: 'Health ID EHR',
  migrate: 'Health ID Migrate',
  laboratory: 'Health ID Lab',
  pharmacy: 'Health ID Pharmacy',
  outreach: 'Health ID Outreach',
  api: 'Health ID API',
  general: 'General enquiry',
} as const;
export type DemoProductCode = keyof typeof DEMO_PRODUCT_LABELS;
export const DEMO_PRODUCT_CODES = Object.keys(DEMO_PRODUCT_LABELS) as readonly DemoProductCode[];

/** The page section the website's "Earn with Health ID" form sends (referral.ts). */
export const REFERRAL_SECTION = 'referral';

export interface DemoRequestDetails {
  contactName: string;
  contactEmail: string;
  contactPhone?: string;
  contactRole?: string;
  organizationName?: string;
  organizationType?: string;
  productCode: DemoProductCode;
  message?: string;
  sourcePage?: string;
  sourceSection?: string;
  ctaLabel?: string;
}

const ADMIN_ORIGINS = {
  production: 'https://admin.healthidentitydirectory.com',
  staging: 'https://admin.staging.healthidentitydirectory.com',
  development: 'http://localhost:5173',
} as const;

/** One line of what a visitor typed: control and format characters out, spaces together. */
function line(value: string | undefined, limit = 200): string {
  return Array.from((value ?? '').replace(/[\p{Cc}\p{Cf}\u2028\u2029]/gu, ' ').replace(/\s+/g, ' ').trim())
    .slice(0, limit).join('');
}

/** The visitor's message, with its line breaks. */
function paragraphs(value: string | undefined): string {
  return (value ?? '').split(/\r\n|[\n\r\u2028\u2029]/).map((part) => line(part, 2000)).join('\n')
    .replace(/\n{3,}/g, '\n\n').trim();
}

/**
 * One request from the public website, to the Health ID team. Plain text
 * only, so nothing a visitor typed can be markup. Replying answers the
 * visitor (`replyTo`). Outside production the subject says it is a test.
 */
export function demoRequestContent(input: DemoRequestDetails & {
  receivedAt: Date;
  deployment: 'development' | 'staging' | 'production';
}): MessageContent {
  const referral = input.sourceSection === REFERRAL_SECTION;
  const kind = referral ? 'referral' : 'demo request';
  const who = line(input.organizationName, 80) || line(input.contactName, 80);
  const message = paragraphs(input.message);
  const page = [line(input.sourcePage), line(input.ctaLabel, 120)].filter(Boolean).join(', button ');
  const facts: ReadonlyArray<readonly [string, string]> = [
    ['Name', line(input.contactName)],
    ['Email', line(input.contactEmail, 254)],
    ['Phone', line(input.contactPhone)],
    ['Role', line(input.contactRole)],
    ['Organisation', line(input.organizationName)],
    ['Type', line(input.organizationType)],
    ['Interested in', DEMO_PRODUCT_LABELS[input.productCode]],
    ['Received', `${alertTime(input.receivedAt)} (Nigerian time)`],
    ['Sent from', page],
  ];
  return {
    subject: `${input.deployment === 'production' ? '' : '[Test] '}New ${kind}: ${who}`,
    text: `A new ${kind} came in from the website.\n\n`
      + facts.filter(([, value]) => value).map(([label, value]) => `${label}: ${value}`).join('\n')
      + (message ? `\n\nMessage:\n${message}` : '')
      + `\n\nReply to this email to answer ${line(input.contactName, 80)}.\n`
      + `See every request: ${ADMIN_ORIGINS[input.deployment]}/admin/demos\n\n`
      + 'A visitor typed these details and nobody has checked them. Be careful with links in the message.',
    replyTo: input.contactEmail,
  };
}

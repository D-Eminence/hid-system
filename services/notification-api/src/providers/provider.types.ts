export type DeliveryOutcome = 'accepted' | 'definitive_failure' | 'unknown';
export type OtpChannel = 'email' | 'sms' | 'whatsapp';

export interface ProviderResult {
  outcome: DeliveryOutcome;
  provider: 'ses' | 'termii' | 'meta-whatsapp' | 'brevo' | 'disabled-test';
  providerMessageId?: string;
  safeCode?: string;
}

export interface MessageContent {
  subject: string;
  text: string;
  /**
   * The HTML part of an email (the patient emails in hid-1.0's design),
   * sent with the text part as multipart/alternative. SMS and WhatsApp use
   * the text only.
   */
  html?: string;
}

export interface OtpMessage {
  channel: OtpChannel;
  recipient: string;
  code: string;
  purpose: string;
  idempotencyKey: string;
  /** Fixed, server-rendered content (emergency-contact alerts, invitations, the patient emails). */
  content?: MessageContent;
}

export interface OtpProvider {
  readonly name: ProviderResult['provider'];
  send(message: OtpMessage): Promise<ProviderResult>;
}

export function classifyHttp(provider: ProviderResult['provider'], response: Response, messageId?: string): ProviderResult {
  if (response.ok) return { outcome: 'accepted', provider, ...(messageId ? { providerMessageId: messageId } : {}) };
  if (response.status >= 400 && response.status < 500 && response.status !== 408 && response.status !== 429) {
    return { outcome: 'definitive_failure', provider, safeCode: `http_${response.status}` };
  }
  return { outcome: 'unknown', provider, safeCode: `http_${response.status}` };
}

export function genericOtpText(code: string): string {
  return `Your HID verification code is ${code}. It expires shortly. Do not share this code.`;
}

/**
 * An emergency contact is not a Health ID user: the code is relayed to the
 * patient who is adding them, so the generic "do not share" OTP wording does
 * not apply. The message names no patient and contains no clinical information.
 */
export function emergencyContactVerificationText(code: string): string {
  return `Someone is adding you as their emergency contact on Health ID. If you agree, read this code to them: ${code}. `
    + 'It expires shortly. If you were not expecting this, ignore this message.';
}

/** The longest outreach group name an outreach Health ID code email carries. */
export const OUTREACH_GROUP_NAME_LIMIT = 80;

/**
 * An outreach group's name as the code email carries it: control and format
 * characters removed, whitespace collapsed, at most 80 characters; empty when
 * nothing is left. The email is plain text only, so nothing in it is markup.
 */
export function outreachGroupName(value: string | undefined): string {
  if (typeof value !== 'string') return '';
  const name = Array.from(value.replace(/[\p{Cc}\p{Cf}\u2028\u2029]/gu, ' ').replace(/\s+/g, ' ').trim())
    .slice(0, OUTREACH_GROUP_NAME_LIMIT).join('').trim();
  // Organiser names are self-service: a name that carries a link or a
  // domain-like token is not put in the email (the caller says "An outreach
  // team" instead), so the code email can never carry a link.
  return OUTREACH_GROUP_NAME_LINK.test(name) ? '' : name;
}

/** A URL scheme, "www.", or a domain-like token (a dot followed by two or more letters). */
const OUTREACH_GROUP_NAME_LINK = /:\/\/|www\.|\S\.[a-z]{2,}/i;

/**
 * The first sentence of both emails a test (sealed QA) outreach group sends:
 * its helper invitation and its Health ID code. Whoever goes on gets a sealed
 * test login on that address, for good. Identity decides that a group is a
 * test group from its database (QA item B3, 0221) and says so with
 * `testGroup`; nothing here reads it from the group's name, which an email
 * may leave out.
 */
export const TEST_GROUP_SENTENCE = 'This is a test. If you go on, this email address gets a test login for good, '
  + 'and you can\'t use it for a real Health ID later.';

/** A test group's email: the subject marked, and the sentence above before everything else. */
function forTestGroup(content: MessageContent, testGroup: boolean | undefined): MessageContent {
  if (testGroup !== true) return content;
  return { ...content, subject: `[Test] ${content.subject}`, text: `${TEST_GROUP_SENTENCE}\n\n${content.text}` };
}

/**
 * The code that proves a person's email when an outreach volunteer creates
 * their Health ID (0119, OUTREACH_HEALTH_ID_VERIFY): plain text only, in the
 * owner's words, naming the group (or "An outreach team") and how long the
 * code works. The code is never in the subject. A test group's begins with
 * TEST_GROUP_SENTENCE.
 */
export function outreachHealthIdCodeContent(input: { groupName?: string; code: string; expiresInMinutes: number;
  testGroup?: boolean }): MessageContent {
  const group = outreachGroupName(input.groupName) || 'An outreach team';
  const minutes = `${input.expiresInMinutes} minute${input.expiresInMinutes === 1 ? '' : 's'}`;
  return forTestGroup({
    subject: 'Your Health ID code',
    text: `${group} is creating a Health ID for you. Your code is ${input.code}. It works for ${minutes}. `
      + 'If you are with their volunteer now, read this code to them. If you didn\'t ask for this, ignore this email: '
      + 'no Health ID is made without the code. Afterwards, set your password in the Health ID app with '
      + '\'Forgot password\'.',
  }, input.testGroup);
}

export function messageContent(message: OtpMessage): MessageContent {
  if (message.content) return message.content;
  if (message.purpose === 'EMERGENCY_CONTACT_VERIFY') {
    return { subject: 'Health ID emergency contact verification', text: emergencyContactVerificationText(message.code) };
  }
  return { subject: 'Your HID verification code', text: genericOtpText(message.code) };
}

/**
 * WhatsApp delivery uses a pre-approved OTP template only. Purposes with
 * their own wording never go through it.
 */
export function isTemplateOtp(message: OtpMessage): boolean {
  return !message.content && message.purpose !== 'EMERGENCY_CONTACT_VERIFY';
}

// `d MMM yyyy, HH:mm` in Lagos time. The month is spelt from a fixed table:
// en-GB short months vary by ICU version (September is "Sept" on Node 22).
const ALERT_TIME = new Intl.DateTimeFormat('en-GB', {
  timeZone: 'Africa/Lagos', day: 'numeric', month: 'numeric', year: 'numeric', hour: '2-digit', minute: '2-digit',
  hourCycle: 'h23',
});
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'] as const;

export function alertTime(value: Date): string {
  const parts = Object.fromEntries(ALERT_TIME.formatToParts(value).map((part) => [part.type, part.value]));
  return `${Number(parts.day)} ${MONTHS[Number(parts.month) - 1]} ${parts.year}, ${parts.hour}:${parts.minute}`;
}

/** A Nigerian number as `+234 XXX XXX XXXX`; any other E.164 number as is. */
export function displayPhone(e164: string): string {
  const nigerian = /^\+234(\d{3})(\d{3})(\d{4})$/.exec(e164);
  return nigerian ? `+234 ${nigerian[1]} ${nigerian[2]} ${nigerian[3]}` : e164;
}

/**
 * The emergency-access alert to a verified contact: the patient's full name,
 * the last four characters of their Health ID, who opened the record and
 * where, the fixed reason "for emergency care", the time, and whom to call.
 * Every value is validated by the alert DTO; there is no free-text slot, so
 * the clinician's typed break-glass reason can never be sent.
 */
export function emergencyContactAlertContent(input: {
  patientFullName: string;
  patientHidSuffix: string;
  clinicianName: string | null;
  facilityName: string | null;
  facilityPhone: string | null;
  occurredAt: Date;
  supportPhone: string;
  supportEmail: string;
}): MessageContent {
  const where = input.facilityName ? ` at ${input.facilityName}` : '';
  const support = `contact Health ID support on ${displayPhone(input.supportPhone)} or ${input.supportEmail}.`;
  const contact = input.facilityPhone
    ? `For more information, call ${input.facilityName || 'the facility'} on ${displayPhone(input.facilityPhone)}. `
      + `To stop these alerts, ${support}`
    : `For more information, or to stop these alerts, ${support}`;
  return {
    subject: 'Health ID emergency access notice',
    text: `Health ID safety notice: ${input.patientFullName} (Health ID ending ${input.patientHidSuffix}), who listed you `
      + 'as an emergency contact, had their health record opened for emergency care by '
      + `${input.clinicianName || 'a health worker'}${where} on ${alertTime(input.occurredAt)} (WAT). ${contact}`,
  };
}

/**
 * The lower-case role label a staff invitation names (P4b, SPEC 4.2): the
 * roles a self-signed-up facility may invite, as identity-api's
 * STAFF_ROLE_LABELS: the billing roles cashier and billing officer (0157,
 * BILL-5) and the community health worker (CHW-1, 0176, at hospitals and
 * clinics) among them. No other role can be sent.
 */
export const STAFF_ROLE_LABELS = {
  doctor: 'doctor',
  nurse: 'nurse',
  lab: 'laboratory scientist',
  pharmacist: 'pharmacist',
  receptionist: 'receptionist',
  cashier: 'cashier',
  billing_officer: 'billing officer',
  community_health_worker: 'community health worker',
} as const;
export type FacilityStaffInvitationRole = keyof typeof STAFF_ROLE_LABELS;
/**
 * The role an outreach organiser's invitation grants (open sign-up on
 * outreach.): a helper in the organiser's own outreach group. Its email has
 * its own words and opens on outreach.
 */
export const OUTREACH_VOLUNTEER_ROLE = 'outreach_volunteer' as const;
export type StaffInvitationRole = FacilityStaffInvitationRole | typeof OUTREACH_VOLUNTEER_ROLE;
export const STAFF_INVITATION_ROLES = [...Object.keys(STAFF_ROLE_LABELS), OUTREACH_VOLUNTEER_ROLE] as readonly StaffInvitationRole[];

/** The staff sites a link in a staff email opens on: each is a product's own site. */
export type StaffSite = 'ehr' | 'lab' | 'pharmacy' | 'outreach';

const STAFF_SITE_ORIGINS: Readonly<Record<'staging' | 'production', Readonly<Record<StaffSite, string>>>> = Object.freeze({
  production: Object.freeze({ ehr: 'https://ehr.healthidentitydirectory.com', lab: 'https://lab.healthidentitydirectory.com',
    pharmacy: 'https://pharmacy.healthidentitydirectory.com', outreach: 'https://outreach.healthidentitydirectory.com' }),
  staging: Object.freeze({ ehr: 'https://ehr.staging.healthidentitydirectory.com',
    lab: 'https://lab.staging.healthidentitydirectory.com', pharmacy: 'https://pharmacy.staging.healthidentitydirectory.com',
    outreach: 'https://outreach.staging.healthidentitydirectory.com' }),
});

/**
 * The staff site a facility role works on, as the website's staffSiteForRole
 * (D-Eminence/health productHostname.ts): laboratory scientists on lab,
 * pharmacists on pharmacy, outreach volunteers and community health workers
 * (CHW-1, 0176: an Outreach-only role, refused on ehr. by the product gate)
 * on outreach, everyone else on ehr. The invitation is opened and accepted
 * there, and the new member signs in there.
 */
export function staffSiteForRole(role: StaffInvitationRole): StaffSite {
  if (role === OUTREACH_VOLUNTEER_ROLE || role === 'community_health_worker') return 'outreach';
  return role === 'lab' ? 'lab' : role === 'pharmacist' ? 'pharmacy' : 'ehr';
}

/** The sites Identity may name for a billing role's invitation (the `site` field). */
export const STAFF_INVITATION_SITES = ['ehr', 'lab', 'pharmacy'] as const;
export type StaffInvitationSite = (typeof STAFF_INVITATION_SITES)[number];
/** The roles whose site depends on the facility, not on the role (0157). */
const BILLING_ROLES: ReadonlySet<StaffInvitationRole> = new Set(['cashier', 'billing_officer']);

/**
 * The staff site an invitation opens on. A cashier or billing officer works
 * where its facility's billing is (owner decision "1A and migrate too", 2
 * December 2026): ehr. at a hospital or clinic, lab. at a laboratory,
 * pharmacy. at a pharmacy. Only Identity knows the facility's kind, so it
 * names the site, and only for these two roles. Every other role opens where
 * staffSiteForRole says, whatever `site` says. Without `site`, a billing role
 * opens on ehr. (staffSiteForRole).
 */
export function staffInvitationSite(role: StaffInvitationRole, site?: StaffInvitationSite): StaffSite {
  return site && BILLING_ROLES.has(role) ? site : staffSiteForRole(role);
}

/**
 * Where a link in a staff email opens: the staff site `site` of this
 * deployment, fixed by HID_DEPLOYMENT_ENV and never taken from a request
 * (SPEC 4.6), so a caller cannot point the link at another site. Never the
 * patient portal (app.), which is for patients only (owner, 1 November 2026).
 * Development serves every site at one local address.
 */
export function staffSiteOrigin(deployment: 'development' | 'staging' | 'production', site: StaffSite): string {
  if (deployment === 'development') return 'http://localhost:5173';
  return STAFF_SITE_ORIGINS[deployment][site];
}

/** The invitation's reference for support: the first 8 hex characters of its id, upper case (S10.4). */
export function staffInvitationReference(invitationId: string): string {
  return invitationId.replace(/-/g, '').slice(0, 8).toUpperCase();
}

/**
 * A facility staff invitation (P4b, SPEC 4.6), plain text (only the patient
 * emails of patient-emails.ts have an HTML part). It names no person: no invitee, no inviter and no free text (S3).
 * The facility's name appears only when Identity sent one that the DTO
 * accepted (no link-like or domain-like text); otherwise "a facility". The
 * link carries the invitation id and its 256-bit token in the fragment, which
 * browsers do not send to any server; the 6-digit code is the typed fallback.
 */
export function staffInvitationContent(input: {
  facilityName?: string | null;
  roleCode: StaffInvitationRole;
  invitationId: string;
  token: string;
  code: string;
  expiresAt: Date;
  origin: string;
  supportEmail: string;
  /** outreach_volunteer only: the group is a test group (TEST_GROUP_SENTENCE). */
  testGroup?: boolean;
}): MessageContent {
  if (input.roleCode === OUTREACH_VOLUNTEER_ROLE) return outreachInvitationContent(input);
  const facility = input.facilityName || 'a facility';
  const page = `${input.origin}/provider/invitation`;
  return {
    subject: `Invitation to join ${facility} on Health ID`,
    text: 'Hello,\n\n'
      + `The administrator of ${facility} has invited you to join the facility on Health ID as a ${STAFF_ROLE_LABELS[input.roleCode as FacilityStaffInvitationRole]}.\n\n`
      + `To accept, open this link:\n${page}#${input.invitationId}.${input.token}\n\n`
      + `If the link does not open, go to ${page} and enter this email address and the code ${input.code}.\n\n`
      + `The invitation expires on ${alertTime(input.expiresAt)} (WAT). If you were not expecting it, you can ignore this email: `
      + 'nothing happens unless you accept. To report it, write to Health ID support at '
      + `${input.supportEmail} and quote reference ${staffInvitationReference(input.invitationId)}.`,
  };
}

/**
 * An outreach organiser's invitation to a helper: the group's name when
 * Identity found it safe, otherwise "an outreach group". The link opens the
 * outreach site's invitation page. Outreach invitations are accepted by
 * link only (0115), so no code is shown. A test group's begins with
 * TEST_GROUP_SENTENCE.
 */
function outreachInvitationContent(input: {
  facilityName?: string | null;
  invitationId: string;
  token: string;
  code: string;
  expiresAt: Date;
  origin: string;
  supportEmail: string;
  testGroup?: boolean;
}): MessageContent {
  const group = input.facilityName || 'an outreach group';
  const page = `${input.origin}/provider/outreach-invitation`;
  return forTestGroup({
    subject: `Invitation to help ${group} on Health ID Outreach`,
    text: 'Hello,\n\n'
      + `The organiser of ${group} has invited you to help register people at their outreach events on Health ID.\n\n`
      + `To accept, open this link:\n${page}#${input.invitationId}.${input.token}\n\n`
      + 'If the link does not open, copy all of it into your browser\'s address bar.\n\n'
      + `The invitation expires on ${alertTime(input.expiresAt)} (WAT). If you were not expecting it, you can ignore this email: `
      + 'nothing happens unless you accept. To report it, write to Health ID support at '
      + `${input.supportEmail} and quote reference ${staffInvitationReference(input.invitationId)}.`,
  }, input.testGroup);
}

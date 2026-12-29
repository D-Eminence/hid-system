import { BadRequestException, Inject, Injectable, Optional, ServiceUnavailableException } from '@nestjs/common';
import { getEnvironment, type Environment } from '../config/environment';
import { BrevoFallbackProvider } from '../providers/brevo.provider';
import { MetaWhatsAppProvider } from '../providers/meta.provider';
import { emergencyContactAlertContent, outreachHealthIdCodeContent, type OtpMessage, type OtpProvider, type ProviderResult, staffInvitationContent,
  type StaffInvitationRole, staffInvitationSite, type StaffInvitationSite, staffSiteOrigin } from '../providers/provider.types';
import { contactChangedContent, emailChangeCodeContent, passwordResetCodeContent, passwordUpdatedContent,
  staffPasswordResetCodeContent,
  patientWelcomeContent } from '../providers/patient-emails';
import { accountDeletionContent, type AccountDeletionNoticeKind } from '../providers/account-deletion-emails';
import { patientShareInvitationContent, recordAccessAlertContent, shareReceivedContent, type ShareDuration,
  type ShareLevel } from '../providers/sharing-emails';
import { cardCodeContent, cardCreatedContent, cardLinkContent, cardOpenedContent, patientSiteOrigin }
  from '../providers/card-link-emails';
import { SesEmailProvider } from '../providers/ses.provider';
import { TermiiSmsProvider } from '../providers/termii.provider';
import { appointmentReminderSmsText, appointmentUpdateEmailContent, type AppointmentNoticeKind }
  from '../providers/appointment-notices';

const NOTIFICATION_PROVIDER_OVERRIDES = Symbol('NOTIFICATION_PROVIDER_OVERRIDES');
type ProviderName = 'ses' | 'termii' | 'meta-whatsapp' | 'brevo';
export type DeliveryResult = { primary: ProviderResult; fallback?: ProviderResult; outcome: ProviderResult['outcome'] };
type DeliveryPlan = { capability: OtpMessage['channel']; primary: ProviderName; fallback: ProviderName | null;
  configuration: Partial<Record<ProviderName, Record<string, string>>> };
const supported: Record<OtpMessage['channel'], readonly ProviderName[]> = {
  email: ['ses', 'brevo'], sms: ['termii', 'brevo'], whatsapp: ['meta-whatsapp', 'brevo'],
};
const settings: Record<ProviderName, Record<string, RegExp>> = {
  ses: { fromAddress: /^[^\s@]+@[^\s@]+\.[^\s@]+$/ },
  // Retain the operator-selected Health ID spelling; account approval is a
  // separate activation gate. Other names follow the documented 3-11 format.
  termii: { senderId: /^(?:[A-Za-z0-9]{3,11}|Health ID)$/, channel: /^(generic|dnd)$/ },
  'meta-whatsapp': { phoneNumberId: /^\d{5,30}$/, templateName: /^[A-Za-z0-9_]{2,120}$/,
    templateLanguage: /^[a-z]{2}_[A-Z]{2}$/ },
  brevo: { emailFrom: /^[^\s@]+@[^\s@]+\.[^\s@]+$/,
    smsSender: /^(?:[A-Za-z0-9]{3,11}|[0-9]{12,15})$/, whatsappSender: /^\+[1-9]\d{7,14}$/ },
};

@Injectable()
export class NotificationService {
  private readonly environment = getEnvironment();
  private readonly primary: Readonly<Record<OtpMessage['channel'], OtpProvider>>;
  private readonly fallback: OtpProvider;
  private readonly overridden: boolean;

  constructor(
    @Optional()
    @Inject(NOTIFICATION_PROVIDER_OVERRIDES)
    providers?: { primary: Readonly<Record<OtpMessage['channel'], OtpProvider>>; fallback: OtpProvider },
  ) {
    this.overridden = Boolean(providers);
    this.primary = providers?.primary ?? {
      email: new SesEmailProvider(this.environment), sms: new TermiiSmsProvider(this.environment),
      whatsapp: new MetaWhatsAppProvider(this.environment),
    };
    this.fallback = providers?.fallback ?? new BrevoFallbackProvider(this.environment);
  }

  deliverOtp(message: OtpMessage, rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver(message, rawPlan);
  }

  /**
   * The outreach assisted Health ID code (0119), OTP purpose
   * OUTREACH_HEALTH_ID_VERIFY: plain text only, rendered here with the
   * group's name (or "An outreach team") and the code's lifetime, delivered
   * by email like any OTP (profile checks, delivery plan and fallback). The
   * content is set, so no WhatsApp template is ever used.
   */
  deliverOutreachHealthIdCode(input: { recipient: string; code: string; groupName?: string; expiresInMinutes: number;
    idempotencyKey: string }, rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: input.code, purpose: 'OUTREACH_HEALTH_ID_VERIFY',
      idempotencyKey: input.idempotencyKey,
      content: outreachHealthIdCodeContent({ ...(input.groupName !== undefined ? { groupName: input.groupName } : {}),
        code: input.code, expiresInMinutes: input.expiresInMinutes }),
    }, rawPlan);
  }

  /**
   * Renders the fixed emergency-access alert and delivers it like an OTP: the
   * same profile checks (email-brevo refuses SMS), delivery plan and fallback.
   */
  deliverEmergencyContactAlert(input: {
    channel: 'email' | 'sms';
    recipient: string;
    patientFullName: string;
    patientHidSuffix: string;
    clinicianName: string | null;
    facilityName: string | null;
    facilityPhone: string | null;
    occurredAt: Date;
    idempotencyKey: string;
  }, rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: input.channel, recipient: input.recipient, code: '', purpose: 'EMERGENCY_CONTACT_ALERT',
      idempotencyKey: input.idempotencyKey,
      content: emergencyContactAlertContent({
        patientFullName: input.patientFullName, patientHidSuffix: input.patientHidSuffix,
        clinicianName: input.clinicianName, facilityName: input.facilityName, facilityPhone: input.facilityPhone,
        occurredAt: input.occurredAt, supportPhone: this.environment.EMERGENCY_CONTACT_SUPPORT_PHONE,
        supportEmail: this.environment.EMERGENCY_CONTACT_SUPPORT_EMAIL,
      }),
    }, rawPlan);
  }

  /**
   * Renders a facility staff invitation (P4b) and delivers it by email like an
   * OTP: the same profile checks, delivery plan and fallback. The content is
   * set, so no WhatsApp OTP template is ever used. The link opens on the
   * staff site the role works on in this deployment (HID_DEPLOYMENT_ENV):
   * lab for a laboratory scientist, pharmacy for a pharmacist, ehr for the
   * others, and for a cashier or billing officer the site Identity names
   * from its facility's kind (staffInvitationSite); never the patient
   * portal. Health ID support's address is the alerts'
   * EMERGENCY_CONTACT_SUPPORT_EMAIL.
   */
  deliverStaffInvitation(input: {
    recipient: string;
    facilityName: string | null;
    roleCode: StaffInvitationRole;
    site?: StaffInvitationSite;
    invitationId: string;
    token: string;
    code: string;
    expiresAt: Date;
    idempotencyKey: string;
  }, rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'STAFF_INVITATION',
      idempotencyKey: input.idempotencyKey,
      content: staffInvitationContent({
        facilityName: input.facilityName, roleCode: input.roleCode, invitationId: input.invitationId,
        token: input.token, code: input.code, expiresAt: input.expiresAt,
        origin: staffSiteOrigin(this.environment.HID_DEPLOYMENT_ENV, staffInvitationSite(input.roleCode, input.site)),
        supportEmail: this.environment.EMERGENCY_CONTACT_SUPPORT_EMAIL,
      }),
    }, rawPlan);
  }

  /**
   * The patient emails in hid-1.0's design (owner decision of 2026-10-28):
   * rendered here from fixed fields, with text and HTML parts, and delivered
   * by email like an OTP (the same profile checks, delivery plan and
   * fallback). The content is set, so no WhatsApp template is ever used.
   */
  deliverPatientWelcome(input: { recipient: string; firstName?: string; healthId: string; idempotencyKey: string },
    rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'PATIENT_WELCOME',
      idempotencyKey: input.idempotencyKey,
      content: patientWelcomeContent({ ...(input.firstName ? { firstName: input.firstName } : {}),
        healthId: input.healthId }),
    }, rawPlan);
  }

  deliverPasswordResetCode(input: { recipient: string; code: string; firstName?: string; healthId: string;
    expiresInMinutes: number; idempotencyKey: string }, rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'PASSWORD_RESET',
      idempotencyKey: input.idempotencyKey,
      content: passwordResetCodeContent({ ...(input.firstName ? { firstName: input.firstName } : {}),
        healthId: input.healthId, code: input.code, expiresInMinutes: input.expiresInMinutes }),
    }, rawPlan);
  }

  deliverStaffPasswordResetCode(input: { recipient: string; code: string; firstName?: string;
    expiresInMinutes: number; idempotencyKey: string }, rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'PASSWORD_RESET',
      idempotencyKey: input.idempotencyKey,
      content: staffPasswordResetCodeContent({ ...(input.firstName ? { firstName: input.firstName } : {}),
        code: input.code, expiresInMinutes: input.expiresInMinutes }),
    }, rawPlan);
  }

  deliverPasswordUpdated(input: { recipient: string; firstName?: string; healthId?: string; idempotencyKey: string },
    rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'PASSWORD_UPDATED',
      idempotencyKey: input.idempotencyKey,
      content: passwordUpdatedContent({ ...(input.firstName ? { firstName: input.firstName } : {}),
        ...(input.healthId ? { healthId: input.healthId } : {}),
        supportEmail: this.environment.EMERGENCY_CONTACT_SUPPORT_EMAIL }),
    }, rawPlan);
  }

  /** The code that confirms a new email address (0094), to the new address, naming no one. */
  deliverEmailChangeCode(input: { recipient: string; code: string; expiresInMinutes: number; idempotencyKey: string },
    rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'EMAIL_VERIFY',
      idempotencyKey: input.idempotencyKey,
      content: emailChangeCodeContent({ code: input.code, expiresInMinutes: input.expiresInMinutes }),
    }, rawPlan);
  }

  /** "Your Health ID email / phone number was changed" (0094). */
  deliverContactChanged(input: { recipient: string; kind: 'email' | 'phone'; newContactHint: string; firstName?: string;
    healthId?: string; idempotencyKey: string }, rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'CONTACT_CHANGED',
      idempotencyKey: input.idempotencyKey,
      content: contactChangedContent({ kind: input.kind, newContactHint: input.newContactHint,
        ...(input.firstName ? { firstName: input.firstName } : {}),
        ...(input.healthId ? { healthId: input.healthId } : {}),
        supportEmail: this.environment.EMERGENCY_CONTACT_SUPPORT_EMAIL }),
    }, rawPlan);
  }

  /**
   * E1 (0095): a patient's invitation to share, to the invited address; no
   * patient, no invitee name. Its sign-in and facility sign-up links open on
   * this deployment's EHR site: the invitee is a health worker, and the
   * patient portal is for patients only.
   */
  deliverPatientShareInvitation(input: { recipient: string; reference: string; level: ShareLevel; duration: ShareDuration;
    expiresAt: Date; idempotencyKey: string }, rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'PATIENT_SHARE_INVITATION',
      idempotencyKey: input.idempotencyKey,
      content: patientShareInvitationContent({ reference: input.reference, level: input.level, duration: input.duration,
        expiresAt: input.expiresAt, origin: staffSiteOrigin(this.environment.HID_DEPLOYMENT_ENV, 'ehr') }),
    }, rawPlan);
  }

  /** E2 (0095): a patient shared their record with this clinician; the facility only. */
  deliverShareReceived(input: { recipient: string; facilityName?: string; idempotencyKey: string },
    rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'SHARE_RECEIVED',
      idempotencyKey: input.idempotencyKey,
      content: shareReceivedContent(input.facilityName ? { facilityName: input.facilityName } : {}),
    }, rawPlan);
  }

  /** E3 (0095): "Your Health ID records were opened"; the time only, never the facility. */
  deliverRecordAccessAlert(input: { recipient: string; occurredAt: Date; idempotencyKey: string },
    rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'RECORD_ACCESS_ALERT',
      idempotencyKey: input.idempotencyKey,
      content: recordAccessAlertContent({ occurredAt: input.occurredAt,
        supportEmail: this.environment.EMERGENCY_CONTACT_SUPPORT_EMAIL }),
    }, rawPlan);
  }

  /**
   * APPT-1 (0156): an appointment notice. The email is generic for every kind
   * (no time, facility, clinic or reason); the SMS is the reminder only, with
   * the facility's name and the start time in Lagos (Identity sends none while
   * the Platform control appointment_sms_reminders_enabled is off).
   */
  deliverAppointmentNotice(input: { channel: 'email' | 'sms'; recipient: string; kind: AppointmentNoticeKind;
    facilityName?: string; startsAt?: Date; idempotencyKey: string }, rawPlan?: unknown): Promise<DeliveryResult> {
    if (input.channel === 'sms') {
      const text = appointmentReminderSmsText({ facilityName: input.facilityName!, startsAt: input.startsAt! });
      return this.deliver({ channel: 'sms', recipient: input.recipient, code: '', purpose: 'APPOINTMENT_REMINDER',
        idempotencyKey: input.idempotencyKey, content: { subject: 'Appointment reminder', text } }, rawPlan);
    }
    return this.deliver({ channel: 'email', recipient: input.recipient, code: '', purpose: 'APPOINTMENT_NOTICE',
      idempotencyKey: input.idempotencyKey, content: appointmentUpdateEmailContent() }, rawPlan);
  }

  /** E4 (0096): the account deletion was scheduled (with its date), cancelled or completed; nothing else. */
  deliverAccountDeletion(input: { recipient: string; kind: AccountDeletionNoticeKind; scheduledFor?: Date;
    idempotencyKey: string }, rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'ACCOUNT_DELETION',
      idempotencyKey: input.idempotencyKey,
      content: accountDeletionContent({ kind: input.kind, ...(input.scheduledFor ? { scheduledFor: input.scheduledFor } : {}),
        supportEmail: this.environment.EMERGENCY_CONTACT_SUPPORT_EMAIL }),
    }, rawPlan);
  }

  /** E5 (0182): the card link, built here on this deployment's patient site; plain text, the link only. */
  deliverCardShareLink(input: { recipient: string; token: string; reference: string; expiresAt: Date; stopToken: string;
    idempotencyKey: string }, rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'CARD_SHARE_LINK',
      idempotencyKey: input.idempotencyKey,
      content: cardLinkContent({ token: input.token, reference: input.reference, expiresAt: input.expiresAt,
        stopToken: input.stopToken, origin: patientSiteOrigin(this.environment.HID_DEPLOYMENT_ENV) }),
    }, rawPlan);
  }

  /** E6 (0182): the one-time code; plain text, never the card link. */
  deliverCardShareCode(input: { recipient: string; code: string; reference: string; stopToken: string;
    idempotencyKey: string }, rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'CARD_SHARE_CODE',
      idempotencyKey: input.idempotencyKey,
      content: cardCodeContent({ code: input.code, reference: input.reference, stopToken: input.stopToken,
        origin: patientSiteOrigin(this.environment.HID_DEPLOYMENT_ENV) }),
    }, rawPlan);
  }

  /** E7 (0182): to the patient, the first open of a link each Lagos day. */
  deliverCardShareOpened(input: { recipient: string; reference: string; openedAt: Date; idempotencyKey: string },
    rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'CARD_SHARE_OPENED',
      idempotencyKey: input.idempotencyKey,
      content: cardOpenedContent({ reference: input.reference, openedAt: input.openedAt }),
    }, rawPlan);
  }

  /** E8 (0182): to the patient, every new link. */
  deliverCardShareCreated(input: { recipient: string; reference: string; recipientHint: string; expiresAt: Date;
    linkEmailed: boolean; idempotencyKey: string }, rawPlan?: unknown): Promise<DeliveryResult> {
    return this.deliver({
      channel: 'email', recipient: input.recipient, code: '', purpose: 'CARD_SHARE_CREATED',
      idempotencyKey: input.idempotencyKey,
      content: cardCreatedContent({ reference: input.reference, recipientHint: input.recipientHint,
        expiresAt: input.expiresAt, linkEmailed: input.linkEmailed }),
    }, rawPlan);
  }

  private async deliver(message: OtpMessage, rawPlan?: unknown): Promise<DeliveryResult> {
    const profile = this.environment.NOTIFICATION_DELIVERY_PROFILE;
    if (profile === 'email-sms-brevo' && message.channel === 'whatsapp') {
      throw new BadRequestException('This delivery profile does not support WhatsApp OTP');
    }
    if (['email-only', 'email-brevo'].includes(profile) && message.channel !== 'email') {
      throw new BadRequestException('This delivery profile supports email OTP only');
    }
    if (this.environment.NOTIFICATION_PROVIDER_MODE === 'disabled') {
      return { primary: { outcome: 'definitive_failure', provider: 'disabled-test', safeCode: 'providers_disabled' }, outcome: 'definitive_failure' };
    }
    if (rawPlan === undefined && this.environment.NOTIFICATION_PROVIDER_MODE === 'live') {
      throw new ServiceUnavailableException('Delivery policy is unavailable');
    }
    const plan = rawPlan === undefined ? null : this.validatePlan(message.channel, rawPlan);
    if (this.environment.NOTIFICATION_DELIVERY_PROFILE === 'email-only' && plan && plan.primary !== 'ses') {
      throw new ServiceUnavailableException('Email delivery is unavailable');
    }
    const first = plan ? this.provider(plan.primary, plan.configuration[plan.primary] ?? {}, message.channel)
      : this.primary[message.channel];
    const primary = await first.send(message);
    this.observe(primary);
    if (primary.outcome !== 'definitive_failure') return { primary, outcome: primary.outcome };
    // The email-only profile uses SES only. An unavailable primary remains a
    // real failure; inactive providers are neither attempted nor reported as sent.
    if (this.environment.NOTIFICATION_DELIVERY_PROFILE === 'email-only') return { primary, outcome: primary.outcome };
    const next = plan ? (plan.fallback ? this.provider(plan.fallback, plan.configuration[plan.fallback] ?? {}, message.channel) : null)
      : this.fallback;
    if (!next) return { primary, outcome: primary.outcome };
    const fallback = await next.send(message);
    this.observe(fallback);
    return { primary, fallback, outcome: fallback.outcome };
  }

  private observe(result: ProviderResult): void {
    if (this.environment.NOTIFICATION_PROVIDER_MODE === 'live') {
      console.log(JSON.stringify({ event: 'hid.provider.result', provider: result.provider,
        outcome: result.outcome, ...(result.safeCode ? { code: result.safeCode } : {}) }));
    }
  }

  private provider(name: ProviderName, configuration: Record<string, string>, channel: OtpMessage['channel']): OtpProvider {
    if (this.overridden) {
      if (this.primary[channel].name === name) return this.primary[channel];
      if (this.fallback.name === name) return this.fallback;
      throw new ServiceUnavailableException('Selected provider is unavailable');
    }
    const env: Environment = { ...this.environment,
      ...(name === 'ses' && configuration.fromAddress ? { SES_FROM_ADDRESS: configuration.fromAddress } : {}),
      ...(name === 'termii' ? {
        ...(configuration.senderId ? { TERMII_SENDER_ID: configuration.senderId } : {}),
        ...(configuration.channel ? { TERMII_CHANNEL: configuration.channel } : {}),
      } : {}),
      ...(name === 'meta-whatsapp' ? {
        ...(configuration.phoneNumberId ? { META_PHONE_NUMBER_ID: configuration.phoneNumberId } : {}),
        ...(configuration.templateName ? { META_OTP_TEMPLATE_NAME: configuration.templateName } : {}),
        ...(configuration.templateLanguage ? { META_OTP_TEMPLATE_LANGUAGE: configuration.templateLanguage } : {}),
      } : {}),
      ...(name === 'brevo' ? {
        ...(configuration.emailFrom ? { BREVO_EMAIL_FROM: configuration.emailFrom } : {}),
        ...(configuration.smsSender ? { BREVO_SMS_SENDER: configuration.smsSender } : {}),
        ...(configuration.whatsappSender ? { BREVO_WHATSAPP_SENDER: configuration.whatsappSender } : {}),
      } : {}),
    };
    if (name === 'ses') return new SesEmailProvider(env);
    if (name === 'termii') return new TermiiSmsProvider(env);
    if (name === 'meta-whatsapp') return new MetaWhatsAppProvider(env);
    return new BrevoFallbackProvider(env);
  }

  private validatePlan(channel: OtpMessage['channel'], value: unknown): DeliveryPlan {
    const plan = this.record(value);
    if (!plan || plan.capability !== channel || typeof plan.primary !== 'string'
      || !supported[channel].includes(plan.primary as ProviderName)
      || (plan.fallback !== null && (typeof plan.fallback !== 'string'
        || !supported[channel].includes(plan.fallback as ProviderName)))
      || plan.fallback === plan.primary) throw new BadRequestException('Invalid delivery policy');
    const configurations = this.record(plan.configuration);
    if (!configurations || Object.keys(configurations).some((name) =>
      name !== plan.primary && name !== plan.fallback)) throw new BadRequestException('Invalid delivery policy');
    for (const [name, raw] of Object.entries(configurations)) {
      const config = this.record(raw);
      const allowlist = settings[name as ProviderName];
      if (!config || !allowlist || Object.entries(config).some(([key, field]) =>
        typeof field !== 'string' || field.length > 120 || !allowlist[key]?.test(field))) {
        throw new BadRequestException('Invalid delivery policy');
      }
    }
    return plan as DeliveryPlan;
  }

  private record(value: unknown): Record<string, unknown> | null {
    return typeof value === 'object' && value !== null && !Array.isArray(value)
      ? value as Record<string, unknown> : null;
  }
}

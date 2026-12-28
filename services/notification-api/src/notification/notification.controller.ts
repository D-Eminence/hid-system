import { BadRequestException, Body, ConflictException, Controller, ForbiddenException, Headers, HttpCode, NotFoundException,
  Optional, Post, Req, ServiceUnavailableException } from '@nestjs/common';
import type { Request } from 'express';
import { randomUUID } from 'node:crypto';
import { WorkloadAuthService } from '../auth/workload-auth.service';
import { getEnvironment } from '../config/environment';
import { WebPushProvider, webPushServiceOf } from '../providers/web-push';
import { DeliverAccountDeletionDto } from './dto/deliver-account-deletion.dto';
import { DeliverCardCodeDto, DeliverCardCreatedDto, DeliverCardLinkDto, DeliverCardOpenedDto }
  from './dto/deliver-card-link-emails.dto';
import { DeliverEmergencyContactAlertDto } from './dto/deliver-emergency-contact-alert.dto';
import { DeliverOtpDto, OtpPurpose, validateRecipient } from './dto/deliver-otp.dto';
import { DeliverContactChangedDto, DeliverEmailChangeCodeDto, DeliverPasswordResetCodeDto, DeliverPasswordUpdatedDto,
  DeliverAppointmentNoticeDto, DeliverPatientWelcomeDto, DeliverStaffPasswordResetCodeDto } from './dto/deliver-patient-emails.dto';
import { DeliverPatientShareInvitationDto, DeliverRecordAccessAlertDto, DeliverShareReceivedDto }
  from './dto/deliver-sharing-emails.dto';
import { DeliverStaffInvitationDto } from './dto/deliver-staff-invitation.dto';
import { DeliverWebPushDto } from './dto/deliver-web-push.dto';
import { type DeliveryResult, NotificationService } from './notification.service';

@Controller('notifications')
export class NotificationController {
  constructor(private readonly auth: WorkloadAuthService, private readonly notifications: NotificationService,
    @Optional() private readonly webPush?: WebPushProvider) {}

  @Post('otp') @HttpCode(202)
  async otp(@Body() input: DeliverOtpDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.auth.authenticate(request.header('x-hid-internal-caller'), request.header('x-hid-service-authorization'), request.header('x-hid-service-token'));
    if (!idempotencyKey || !/^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$/.test(idempotencyKey)) {
      throw new BadRequestException('A valid idempotency key is required');
    }
    if (!validateRecipient(input.channel, input.recipient)) {
      throw new BadRequestException('Recipient does not match the selected channel');
    }
    // Emergency-contact codes reach people who are not Health ID users.
    if (input.purpose === OtpPurpose.EMERGENCY_CONTACT_VERIFY
        && (!getEnvironment().EMERGENCY_CONTACT_DELIVERY_ENABLED || (input.channel !== 'email' && input.channel !== 'sms'))) {
      throw new ForbiddenException('Emergency-contact delivery is disabled');
    }
    // The outreach assisted Health ID code (0119): email only, with its own words.
    const outreachHealthId = input.purpose === OtpPurpose.OUTREACH_HEALTH_ID_VERIFY;
    if (!outreachHealthId && (input.groupName !== undefined || input.expiresInMinutes !== undefined)) {
      throw new BadRequestException('groupName and expiresInMinutes belong to OUTREACH_HEALTH_ID_VERIFY only');
    }
    if (outreachHealthId) {
      if (input.channel !== 'email') throw new BadRequestException('Outreach Health ID codes are delivered by email only');
      if (input.expiresInMinutes === undefined) throw new BadRequestException('An outreach Health ID code needs its expiry');
      const result = await this.notifications.deliverOutreachHealthIdCode({ recipient: input.recipient,
        code: input.code, ...(input.groupName !== undefined ? { groupName: input.groupName } : {}),
        expiresInMinutes: input.expiresInMinutes, idempotencyKey }, input.plan);
      return this.response(result);
    }
    const { groupName: _groupName, expiresInMinutes: _expiresInMinutes, ...otp } = input;
    const result = await this.notifications.deliverOtp({ ...otp, idempotencyKey }, input.plan);
    return this.response(result);
  }

  @Post('emergency-contact-alert') @HttpCode(202)
  async emergencyContactAlert(@Body() input: DeliverEmergencyContactAlertDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.auth.authenticate(request.header('x-hid-internal-caller'), request.header('x-hid-service-authorization'), request.header('x-hid-service-token'));
    if (!idempotencyKey || !/^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$/.test(idempotencyKey)) {
      throw new BadRequestException('A valid idempotency key is required');
    }
    // 503, not 403: identity-api retries a 5xx, so an alert sent while the two
    // services' switches disagree stays pending instead of closing as failed.
    if (!getEnvironment().EMERGENCY_CONTACT_DELIVERY_ENABLED) {
      throw new ServiceUnavailableException({ statusCode: 503, error: 'Service Unavailable',
        code: 'EMERGENCY_CONTACT_DELIVERY_DISABLED', message: 'Emergency-contact delivery is disabled' });
    }
    if (input.channel !== 'email' && input.channel !== 'sms') {
      throw new BadRequestException('Emergency-contact alerts are delivered by email or SMS only');
    }
    if (!validateRecipient(input.channel, input.recipient)) {
      throw new BadRequestException('Recipient does not match the selected channel');
    }
    const result = await this.notifications.deliverEmergencyContactAlert({
      channel: input.channel, recipient: input.recipient, patientFullName: input.patientFullName,
      patientHidSuffix: input.patientHidSuffix, clinicianName: input.clinicianName ?? null,
      facilityName: input.facilityName ?? null, facilityPhone: input.facilityPhone ?? null,
      occurredAt: new Date(input.occurredAt), idempotencyKey,
    }, input.plan);
    return this.response(result);
  }

  /**
   * A facility staff invitation (P4b): fixed fields, email only, workload
   * authentication and idempotency key exactly as the alert. There is no
   * delivery switch here: Identity's staff_invitations_enabled control gates
   * every invitation before it calls this route.
   */
  @Post('staff-invitation') @HttpCode(202)
  async staffInvitation(@Body() input: DeliverStaffInvitationDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.auth.authenticate(request.header('x-hid-internal-caller'), request.header('x-hid-service-authorization'), request.header('x-hid-service-token'));
    if (!idempotencyKey || !/^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$/.test(idempotencyKey)) {
      throw new BadRequestException('A valid idempotency key is required');
    }
    if (input.channel !== 'email' || !validateRecipient('email', input.recipient)) {
      throw new BadRequestException('Recipient does not match the selected channel');
    }
    const result = await this.notifications.deliverStaffInvitation({
      recipient: input.recipient, facilityName: input.facilityName ?? null, roleCode: input.roleCode,
      ...(input.site ? { site: input.site } : {}),
      invitationId: input.invitationId, token: input.token, code: input.code,
      expiresAt: new Date(input.expiresAt), idempotencyKey,
    }, input.plan);
    return this.response(result);
  }

  /**
   * "Your Health ID is ready" (owner decision of 2026-10-28): the welcome
   * email of a first activation. Fixed fields, email only, workload
   * authentication and idempotency key as the invitation.
   */
  @Post('patient-welcome') @HttpCode(202)
  async patientWelcome(@Body() input: DeliverPatientWelcomeDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.authenticateEmailRequest(request, idempotencyKey, input);
    const result = await this.notifications.deliverPatientWelcome({ recipient: input.recipient,
      ...(input.firstName ? { firstName: input.firstName } : {}), healthId: input.healthId,
      idempotencyKey: idempotencyKey! }, input.plan);
    return this.response(result);
  }

  /**
   * A patient's password reset code in hid-1.0's design (owner decision of
   * 2026-10-28). Its own route, not new fields on POST otp, so an older
   * notification-api answers a newer Identity 404 and Identity sends the
   * generic code instead.
   */
  @Post('password-reset-code') @HttpCode(202)
  async passwordResetCode(@Body() input: DeliverPasswordResetCodeDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.authenticateEmailRequest(request, idempotencyKey, input);
    const result = await this.notifications.deliverPasswordResetCode({ recipient: input.recipient,
      code: input.code, ...(input.firstName ? { firstName: input.firstName } : {}), healthId: input.healthId,
      expiresInMinutes: input.expiresInMinutes, idempotencyKey: idempotencyKey! }, input.plan);
    return this.response(result);
  }

  /**
   * A staff account's password reset code in the patient code's design (owner
   * decision of 17 November 2026, Q89). Its own route, so an older
   * notification-api answers a newer Identity 404 and Identity sends the
   * generic code instead.
   */
  @Post('staff-password-reset-code') @HttpCode(202)
  async staffPasswordResetCode(@Body() input: DeliverStaffPasswordResetCodeDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.authenticateEmailRequest(request, idempotencyKey, input);
    const result = await this.notifications.deliverStaffPasswordResetCode({ recipient: input.recipient,
      code: input.code, ...(input.firstName ? { firstName: input.firstName } : {}),
      expiresInMinutes: input.expiresInMinutes, idempotencyKey: idempotencyKey! }, input.plan);
    return this.response(result);
  }

  /** "Your Health ID password was updated", after a completed reset (owner decision of 2026-10-28). */
  @Post('password-updated') @HttpCode(202)
  async passwordUpdated(@Body() input: DeliverPasswordUpdatedDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.authenticateEmailRequest(request, idempotencyKey, input);
    const result = await this.notifications.deliverPasswordUpdated({ recipient: input.recipient,
      ...(input.firstName ? { firstName: input.firstName } : {}),
      ...(input.healthId ? { healthId: input.healthId } : {}), idempotencyKey: idempotencyKey! }, input.plan);
    return this.response(result);
  }

  /**
   * The code that confirms a patient's new email address (0094). Its own
   * route, so an older notification-api answers a newer Identity 404 and
   * Identity sends the generic EMAIL_VERIFY code instead.
   */
  @Post('email-change-code') @HttpCode(202)
  async emailChangeCode(@Body() input: DeliverEmailChangeCodeDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.authenticateEmailRequest(request, idempotencyKey, input);
    const result = await this.notifications.deliverEmailChangeCode({ recipient: input.recipient, code: input.code,
      expiresInMinutes: input.expiresInMinutes, idempotencyKey: idempotencyKey! }, input.plan);
    return this.response(result);
  }

  /** "Your Health ID email / phone number was changed" (0094): fixed fields, the new contact masked. */
  @Post('contact-changed') @HttpCode(202)
  async contactChanged(@Body() input: DeliverContactChangedDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.authenticateEmailRequest(request, idempotencyKey, input);
    const result = await this.notifications.deliverContactChanged({ recipient: input.recipient, kind: input.kind,
      newContactHint: input.newContactHint, ...(input.firstName ? { firstName: input.firstName } : {}),
      ...(input.healthId ? { healthId: input.healthId } : {}), idempotencyKey: idempotencyKey! }, input.plan);
    return this.response(result);
  }

  /**
   * E1 (0095): a patient's invitation to share, to the address the patient
   * typed. Fixed fields only: the reference, the level, the duration and the
   * end; never the patient, their Health ID or the invitee's name.
   */
  @Post('patient-share-invitation') @HttpCode(202)
  async patientShareInvitation(@Body() input: DeliverPatientShareInvitationDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.authenticateEmailRequest(request, idempotencyKey, input);
    const result = await this.notifications.deliverPatientShareInvitation({ recipient: input.recipient,
      reference: input.reference, level: input.level, duration: input.duration, expiresAt: new Date(input.expiresAt),
      idempotencyKey: idempotencyKey! }, input.plan);
    return this.response(result);
  }

  /** E2 (0095): to the clinician a patient shared with; the facility's name only. */
  @Post('share-received') @HttpCode(202)
  async shareReceived(@Body() input: DeliverShareReceivedDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.authenticateEmailRequest(request, idempotencyKey, input);
    const result = await this.notifications.deliverShareReceived({ recipient: input.recipient,
      ...(input.facilityName ? { facilityName: input.facilityName } : {}), idempotencyKey: idempotencyKey! }, input.plan);
    return this.response(result);
  }

  /** E3 (0095): "Your Health ID records were opened"; the time only. */
  @Post('record-access-alert') @HttpCode(202)
  async recordAccessAlert(@Body() input: DeliverRecordAccessAlertDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.authenticateEmailRequest(request, idempotencyKey, input);
    const result = await this.notifications.deliverRecordAccessAlert({ recipient: input.recipient,
      occurredAt: new Date(input.occurredAt), idempotencyKey: idempotencyKey! }, input.plan);
    return this.response(result);
  }

  /**
   * APPT-1 (0156): an appointment notice from Identity's senders. Email: the
   * generic "There is an update to your appointments" for every kind. SMS: the
   * reminder only, "Reminder: you have an appointment at {facility} on {day}
   * at {time}." (Lagos), never the clinic or reason. An older
   * notification-api answers 404, which Identity records as a failure.
   */
  @Post('appointment-notice') @HttpCode(202)
  async appointmentNotice(@Body() input: DeliverAppointmentNoticeDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.auth.authenticate(request.header('x-hid-internal-caller'), request.header('x-hid-service-authorization'), request.header('x-hid-service-token'));
    if (!idempotencyKey || !/^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$/.test(idempotencyKey)) {
      throw new BadRequestException('A valid idempotency key is required');
    }
    if (!validateRecipient(input.channel, input.recipient)) {
      throw new BadRequestException('Recipient does not match the selected channel');
    }
    if (input.channel === 'sms' && (input.kind !== 'reminder' || !input.facilityName || !input.startsAt)) {
      throw new BadRequestException('An appointment SMS is a reminder with the facility name and the start time');
    }
    if (input.channel === 'email' && (input.facilityName !== undefined || input.startsAt !== undefined)) {
      throw new BadRequestException('An appointment email carries no facility or time');
    }
    const result = await this.notifications.deliverAppointmentNotice({ channel: input.channel, recipient: input.recipient,
      kind: input.kind, ...(input.facilityName ? { facilityName: input.facilityName } : {}),
      ...(input.startsAt ? { startsAt: new Date(input.startsAt) } : {}), idempotencyKey }, input.plan);
    return this.response(result);
  }

  /**
   * E4 (0096): "Your Health ID account is scheduled for deletion" (the date),
   * "... deletion was cancelled" or "... account was deleted". Fixed fields
   * only: the kind and the date; never a name, a Health ID or a record.
   */
  @Post('account-deletion') @HttpCode(202)
  async accountDeletion(@Body() input: DeliverAccountDeletionDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.authenticateEmailRequest(request, idempotencyKey, input);
    if (input.kind === 'scheduled' && !input.scheduledFor) {
      throw new BadRequestException('A scheduled deletion email needs its date');
    }
    const result = await this.notifications.deliverAccountDeletion({ recipient: input.recipient, kind: input.kind,
      ...(input.kind === 'scheduled' && input.scheduledFor ? { scheduledFor: new Date(input.scheduledFor) } : {}),
      idempotencyKey: idempotencyKey! }, input.plan);
    return this.response(result);
  }

  /**
   * E5 to E8 (0182, card links): workload authentication, the idempotency
   * key and an email recipient as every email route; 404 while
   * CARD_LINKS_ENABLED is false (on by default), before anything is sent.
   * Identity keys E5 card-share:<link>, E6 card-share-code:<code> and E7/E8
   * card-share-email:<row>. Nothing here logs a recipient, token or code.
   */
  @Post('card-share') @HttpCode(202)
  async cardShareLink(@Body() input: DeliverCardLinkDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    this.assertCardLinksOn();
    await this.authenticateEmailRequest(request, idempotencyKey, input);
    const result = await this.notifications.deliverCardShareLink({ recipient: input.recipient, token: input.token,
      reference: input.reference, expiresAt: new Date(input.expiresAt), stopToken: input.stopToken,
      idempotencyKey: idempotencyKey! }, input.plan);
    return this.response(result);
  }

  @Post('card-share-code') @HttpCode(202)
  async cardShareCode(@Body() input: DeliverCardCodeDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    this.assertCardLinksOn();
    await this.authenticateEmailRequest(request, idempotencyKey, input);
    const result = await this.notifications.deliverCardShareCode({ recipient: input.recipient, code: input.code,
      reference: input.reference, stopToken: input.stopToken, idempotencyKey: idempotencyKey! }, input.plan);
    return this.response(result);
  }

  @Post('card-share-opened') @HttpCode(202)
  async cardShareOpened(@Body() input: DeliverCardOpenedDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    this.assertCardLinksOn();
    await this.authenticateEmailRequest(request, idempotencyKey, input);
    const result = await this.notifications.deliverCardShareOpened({ recipient: input.recipient,
      reference: input.reference, openedAt: new Date(input.openedAt), idempotencyKey: idempotencyKey! }, input.plan);
    return this.response(result);
  }

  @Post('card-share-created') @HttpCode(202)
  async cardShareCreated(@Body() input: DeliverCardCreatedDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    this.assertCardLinksOn();
    await this.authenticateEmailRequest(request, idempotencyKey, input);
    const result = await this.notifications.deliverCardShareCreated({ recipient: input.recipient,
      reference: input.reference, recipientHint: input.recipientHint, expiresAt: new Date(input.expiresAt),
      linkEmailed: input.linkEmailed, idempotencyKey: idempotencyKey! }, input.plan);
    return this.response(result);
  }

  /**
   * N1 (B6, 0097): one empty, VAPID-signed web push to a browser subscription
   * Identity holds. Not routed by the gateway (VPC only). The DTO through the
   * pipe, then workload authentication and the idempotency key as every
   * route; then 404 WEB_PUSH_NOT_CONFIGURED while the key pair is not
   * configured (Identity retries; it never removes a subscription for it),
   * 400 WEB_PUSH_ENDPOINT_NOT_ALLOWED outside rule E, 409
   * WEB_PUSH_KEY_MISMATCH for another key id; then the send. 202 with the
   * push service's answer classified; never the endpoint or the token.
   */
  @Post('web-push') @HttpCode(202)
  async deliverWebPush(@Body() input: DeliverWebPushDto, @Req() request: Request,
    @Headers('idempotency-key') idempotencyKey: string | undefined) {
    await this.auth.authenticate(request.header('x-hid-internal-caller'), request.header('x-hid-service-authorization'), request.header('x-hid-service-token'));
    if (!idempotencyKey || !/^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$/.test(idempotencyKey)) {
      throw new BadRequestException('A valid idempotency key is required');
    }
    const webPush = this.webPush;
    if (!webPush?.on) {
      throw new NotFoundException({ statusCode: 404, error: 'Not Found', code: 'WEB_PUSH_NOT_CONFIGURED',
        message: 'Web push is not configured' });
    }
    const pushService = webPushServiceOf(input.endpoint);
    if (!pushService) {
      throw new BadRequestException({ statusCode: 400, error: 'Bad Request', code: 'WEB_PUSH_ENDPOINT_NOT_ALLOWED',
        message: 'The endpoint is not an allowed push service' });
    }
    if (input.vapidKeyId !== webPush.keyId) {
      throw new ConflictException({ statusCode: 409, error: 'Conflict', code: 'WEB_PUSH_KEY_MISMATCH',
        message: 'The subscription was made with another key' });
    }
    const result = await webPush.send(input.endpoint, pushService);
    return { requestId: randomUUID(), outcome: result.outcome, pushStatus: result.pushStatus,
      retryAfterSeconds: result.retryAfterSeconds, safeCode: result.safeCode };
  }

  /** 404 while CARD_LINKS_ENABLED is off: the route reads as not served, as on an older notification-api. */
  private assertCardLinksOn(): void {
    if (!getEnvironment().CARD_LINKS_ENABLED) throw new NotFoundException();
  }

  /** Workload authentication first, then the idempotency key, then an email recipient on the email channel. */
  private async authenticateEmailRequest(request: Request, idempotencyKey: string | undefined,
    input: { channel: string; recipient: string }): Promise<void> {
    await this.auth.authenticate(request.header('x-hid-internal-caller'), request.header('x-hid-service-authorization'), request.header('x-hid-service-token'));
    if (!idempotencyKey || !/^[A-Za-z0-9][A-Za-z0-9._:-]{15,127}$/.test(idempotencyKey)) {
      throw new BadRequestException('A valid idempotency key is required');
    }
    if (input.channel !== 'email' || !validateRecipient('email', input.recipient)) {
      throw new BadRequestException('Recipient does not match the selected channel');
    }
  }

  private response(result: DeliveryResult) {
    return {
      requestId: randomUUID(), outcome: result.outcome,
      primary: { provider: result.primary.provider, outcome: result.primary.outcome, safeCode: result.primary.safeCode },
      ...(result.fallback ? { fallback: { provider: result.fallback.provider, outcome: result.fallback.outcome, safeCode: result.fallback.safeCode } } : {}),
    };
  }
}

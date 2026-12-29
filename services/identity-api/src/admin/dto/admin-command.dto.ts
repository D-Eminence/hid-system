import { Transform } from 'class-transformer';
import { IsBoolean, IsIn, IsString, Length, Matches, MaxLength, MinLength, ValidateIf } from 'class-validator';

export class FacilityStatusCommandDto {
  @IsIn(['verified', 'rejected', 'suspended'])
  status!: 'verified' | 'rejected' | 'suspended';

  @IsString() @MinLength(8) @MaxLength(500)
  reason!: string;
}

/**
 * The phone an emergency-contact alert gives for the facility. Null clears it;
 * the alert then gives Health ID support instead. The service normalizes a
 * national `0…` number or an E.164 one.
 */
export class FacilityAlertPhoneCommandDto {
  @ValidateIf((_input: unknown, value: unknown) => value !== null) @IsString() @MaxLength(32)
  phone!: string | null;

  @IsString() @MinLength(8) @MaxLength(500)
  reason!: string;
}

/**
 * Support's removal of an emergency contact who asked to stop receiving alerts.
 * The destination is normalized and keyed in the service and is never stored,
 * logged or audited.
 */
export class EmergencyContactOptOutCommandDto {
  @IsIn(['email', 'sms'])
  channel!: 'email' | 'sms';

  @Transform(({ value }: { value: unknown }) => typeof value === 'string' ? value.trim() : value)
  @IsString() @Length(5, 254)
  destination!: string;

  @IsString() @MinLength(8) @MaxLength(500)
  reason!: string;
}

export class AccountStatusCommandDto {
  @IsIn(['active', 'disabled'])
  status!: 'active' | 'disabled';

  @IsString() @MinLength(8) @MaxLength(500)
  reason!: string;
}

export class PlatformRoleCommandDto {
  @Matches(/^(platform_super_admin|platform_operations_admin|identity_review_admin|facility_review_admin|security_auditor|support_admin)$/)
  roleCode!: string;

  @IsIn(['grant', 'revoke'])
  action!: 'grant' | 'revoke';

  @IsString() @MinLength(8) @MaxLength(500)
  reason!: string;
}

export class RevokeSessionsCommandDto {
  @IsString() @MinLength(8) @MaxLength(500)
  reason!: string;
}


export class PlatformControlCommandDto {
  // provider_self_service_enabled: facility self sign-up (P4, migration 0086).
  // staff_invitations_enabled: facility staff invitations (P4b, migration 0086).
  // cross_facility_orders_enabled: sending and accepting orders between facilities (P4c, migration 0086).
  // cross_facility_route_access_enabled: work on accepted orders between facilities (P4c, migration 0086).
  // outreach_organiser_signup_enabled: open sign-up to run outreach on outreach. (seeded off).
  // appointment_sms_reminders_enabled: appointment reminder SMS (APPT-1, migration 0156; seeded off; on only
  // after the SMS budget, the Termii sender ID and the DPO's notice).
  // qa_external_mail_enabled: test (sealed QA) outreach groups' emails to outside addresses (QA item B3, migration
  // 0221; seeded off; on only when the website says first that it is a test).
  @Matches(/^(patient_portal_enabled|provider_portal_enabled|outreach_portal_enabled|maintenance_mode|uploads_enabled|break_glass_enabled|provider_self_service_enabled|staff_invitations_enabled|cross_facility_orders_enabled|cross_facility_route_access_enabled|outreach_organiser_signup_enabled|appointment_sms_reminders_enabled|qa_external_mail_enabled)$/)
  controlKey!: string;
  @IsBoolean()
  enabled!: boolean;
  @IsString() @MinLength(8) @MaxLength(500)
  reason!: string;
}

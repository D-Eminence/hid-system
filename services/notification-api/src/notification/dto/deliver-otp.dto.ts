import { IsBoolean, IsEnum, IsIn, IsInt, IsObject, IsOptional, IsString, Matches, Max, MaxLength, Min, ValidateIf }
  from 'class-validator';

export enum OtpPurpose {
  SIGNUP_VERIFY='SIGNUP_VERIFY', EMAIL_VERIFY='EMAIL_VERIFY', PHONE_VERIFY='PHONE_VERIFY',
  PASSWORD_RESET='PASSWORD_RESET', LOGIN_STEP_UP='LOGIN_STEP_UP', ADMIN_STEP_UP='ADMIN_STEP_UP',
  SENSITIVE_ACTION='SENSITIVE_ACTION', LEGACY_ACCOUNT_RECOVERY='LEGACY_ACCOUNT_RECOVERY',
  LEGACY_SESSION_FALLBACK='LEGACY_SESSION_FALLBACK', EMERGENCY_CONTACT_VERIFY='EMERGENCY_CONTACT_VERIFY',
  /** A person's email code when an outreach volunteer creates their Health ID (0119): email only. */
  OUTREACH_HEALTH_ID_VERIFY='OUTREACH_HEALTH_ID_VERIFY',
}

export class DeliverOtpDto {
  @IsIn(['email','sms','whatsapp']) channel!: 'email' | 'sms' | 'whatsapp';
  @IsString() @MaxLength(320) recipient!: string;
  @IsString() @Matches(/^\d{6}$/) code!: string;
  @IsEnum(OtpPurpose) purpose!: OtpPurpose;
  @IsOptional() @IsObject() plan?: Record<string, unknown>;
  /** OUTREACH_HEALTH_ID_VERIFY only: the outreach group's name (sanitized and capped at 80 when rendered). */
  @IsOptional() @IsString() @MaxLength(200) groupName?: string;
  /** OUTREACH_HEALTH_ID_VERIFY only (required there): how long the code works. */
  @IsOptional() @IsInt() @Min(1) @Max(60) expiresInMinutes?: number;
  /**
   * OUTREACH_HEALTH_ID_VERIFY only: the group is a test (sealed QA) group, so the email begins by saying that this is a
   * test. true or false when given: null and anything else are refused.
   */
  @ValidateIf((_input, value) => value !== undefined) @IsBoolean() testGroup?: boolean;
}

export function validateRecipient(channel: DeliverOtpDto['channel'], recipient: string): boolean {
  if (channel === 'email') return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(recipient) && recipient.length <= 254;
  return /^\+[1-9]\d{7,14}$/.test(recipient);
}

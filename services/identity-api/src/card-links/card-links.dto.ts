import { Allow, IsIn, IsOptional, IsString, Matches, MaxLength } from 'class-validator';
import { PERSON_NAME } from '../consent/dto/patient-share.dto';

/** "Card only" (the card face, blood group, genotype, allergies) or "Card and records". */
export const CARD_SHARE_SCOPES = ['card', 'card_and_records'] as const;
export type CardShareScope = (typeof CARD_SHARE_SCOPES)[number];
/** 24 hours (the default the website shows) or 7 days; 30 days is not offered in v1. */
export const CARD_SHARE_DURATIONS = ['24h', '7d'] as const;
export type CardShareDuration = (typeof CARD_SHARE_DURATIONS)[number];

/** The patient sends their card. The service checks the address, whatever was sent as one (CARD_SHARE_EMAIL_INVALID). */
export class CreateCardShareDto {
  @Allow() email!: unknown;
  /** "Who is this? (only you see this)": encrypted with the address, never emailed. */
  @IsOptional() @IsString() @MaxLength(80) @Matches(PERSON_NAME) label?: string;
  @IsIn(CARD_SHARE_SCOPES) scope!: CardShareScope;
  @IsIn(CARD_SHARE_DURATIONS) duration!: CardShareDuration;
}

/** "Email me a code". The service checks the token, whatever was sent as one (CARD_SHARE_LINK_INVALID), never echoed. */
export class RequestCardCodeDto {
  @Allow() token!: unknown;
  @IsString() @MaxLength(2048) turnstileToken!: string;
}

/** "Open the card". The service checks the token (CARD_SHARE_LINK_INVALID), then the code (CARD_SHARE_CODE_FORMAT). */
export class VerifyCardCodeDto {
  @Allow() token!: unknown;
  @Allow() code!: unknown;
}

/** "Stop these emails". The service checks the token (CARD_SHARE_LINK_INVALID). */
export class StopCardEmailsDto {
  @Allow() stopToken!: unknown;
}

import { IsDateString, IsEmail, IsIn, IsObject, IsOptional, IsString, MaxLength, MinLength } from 'class-validator';
import { DEMO_PRODUCT_CODES, type DemoProductCode } from '../../providers/demo-request-email';

/**
 * A "Book a demo" or "Earn with Health ID" request, as Identity stored it
 * (CreateDemoRequestDto's limits). There is no recipient: the team's inbox is
 * fixed in this service, and the global pipe refuses an unknown field.
 */
export class DeliverDemoRequestDto {
  @IsString() @MinLength(2) @MaxLength(160) contactName!: string;
  @IsEmail() @MaxLength(254) contactEmail!: string;
  @IsOptional() @IsString() @MaxLength(32) contactPhone?: string;
  @IsOptional() @IsString() @MaxLength(120) contactRole?: string;
  @IsOptional() @IsString() @MaxLength(200) organizationName?: string;
  @IsOptional() @IsString() @MaxLength(40) organizationType?: string;
  @IsIn(DEMO_PRODUCT_CODES) productCode!: DemoProductCode;
  @IsOptional() @IsString() @MaxLength(2000) message?: string;
  @IsOptional() @IsString() @MaxLength(200) sourcePage?: string;
  @IsOptional() @IsString() @MaxLength(120) sourceSection?: string;
  @IsOptional() @IsString() @MaxLength(120) ctaLabel?: string;
  @IsDateString({ strict: true }) receivedAt!: string;
  @IsOptional() @IsObject() plan?: Record<string, unknown>;
}

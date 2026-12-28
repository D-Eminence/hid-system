import { Transform } from 'class-transformer';
import { IsInt, IsOptional, IsString, IsUUID, Max, MaxLength, Min } from 'class-validator';

/**
 * Optional paging of the "Follow-up needed" list: one campaign's people, a page size of 1-100, and the nextCursor
 * of the previous page.
 */
export class ListSensitiveFollowUpsQueryDto {
  @IsOptional() @IsUUID('4')
  campaignId?: string;

  @IsOptional()
  @Transform(({ value }: { value: unknown }) => typeof value === 'string' && /^\d{1,3}$/.test(value) ? Number(value) : value)
  @IsInt({ message: 'limit must be a whole number from 1 to 100' }) @Min(1) @Max(100)
  limit?: number;

  @IsOptional() @IsString() @MaxLength(96)
  before?: string;
}

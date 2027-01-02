import { Transform } from 'class-transformer';
import { IsInt, IsOptional, IsString, Max, MaxLength, Min, MinLength } from 'class-validator';
import { trimmedText } from './registration-screening.dto';

/** A correction of a registration's age (0180): the right age, and the one the page showed. */
export class CorrectRegistrationAgeDto {
  @IsInt()
  @Min(0)
  @Max(130)
  ageYears!: number;

  @IsInt()
  @Min(0)
  @Max(130)
  expectedAgeYears!: number;

  /** The parent or guardian who agreed, as at registration; an empty value is treated as not given. */
  @IsOptional()
  @Transform(trimmedText)
  @IsString() @MinLength(2) @MaxLength(120)
  guardianName?: string;
}

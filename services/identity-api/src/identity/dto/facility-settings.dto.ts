import { Transform } from 'class-transformer';
import { IsBoolean, IsString, MaxLength, MinLength } from 'class-validator';

const trim = ({ value }: { value: unknown }) => typeof value === 'string' ? value.trim() : value;

/**
 * Switch One-person lab (owner decision 33.3, migration 0178): the target state and a typed reason of 10 to 500
 * characters after trimming (JavaScript's trim, the whitespace 0178's setter trims too).
 */
export class SetOnePersonLabDto {
  @IsBoolean()
  enabled!: boolean;

  @Transform(trim) @IsString() @MinLength(10) @MaxLength(500)
  reason!: string;
}

import { Transform } from 'class-transformer';
import { IsInt, IsNumber, IsOptional, IsString, IsUUID, Length, Max, Min, ValidateIf } from 'class-validator';

const trim = ({ value }: { value: unknown }) => typeof value === 'string' ? value.trim() : value;

export class CreateDispensingDto {
  @IsInt() @Min(1) expectedWorkItemVersion!: number;
  /** At most what the database keeps (numeric(12,4), 0023): a scanned barcode in this field is refused, not a fault. */
  @IsNumber({ maxDecimalPlaces: 4 }) @Min(0.0001) @Max(99_999_999.9999) quantityDispensed!: number;
  @Transform(trim) @IsString() @Length(1, 80) quantityUnit!: string;
  @Transform(trim) @IsString() @Length(8, 500) reason!: string;
  /** BILL-1 (0162): take a stock-kept item from this batch only (else expiry first). */
  @IsOptional() @IsUUID() batchId?: string;
}

/**
 * ORD-12 (refills, 0154), the body while PRESCRIPTION_REFILLS_ENABLED is on
 * (CreateDispensingBodyPipe): today's fields and `fillNumber`, the fill this
 * dispensing records: 1 for the first fill, 2 and above for refills, at most
 * 12 (0154's CHECK). Left out, it is the first fill, so today's clients keep
 * working. An explicit null is refused, as any other value outside 1-12.
 * Off, the body is CreateDispensingDto and `fillNumber` is refused like any
 * field the route does not take.
 */
export class CreateRefillDispensingDto extends CreateDispensingDto {
  @ValidateIf((_object: unknown, value: unknown) => value !== undefined) @IsInt() @Min(1) @Max(12) fillNumber?: number;
}

export class ReverseDispensingDto {
  @IsInt() @Min(1) expectedDispensingVersion!: number;
  @Transform(trim) @IsString() @Length(8, 500) reason!: string;
}

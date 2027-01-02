import { Type } from 'class-transformer';
import { ArrayMaxSize, ArrayMinSize, IsArray, IsDateString, IsInt, IsOptional, IsString, MaxLength,
  Min, ValidateNested } from 'class-validator';
import { MinTrimmedLength } from '../../common/validation';
import { REASON_MIN } from './execution.dto';

export class SpecimenRequirementDto {
  @IsString() @MinTrimmedLength(1) @MaxLength(240) specimenType!: string;
  @IsOptional() @IsString() @MaxLength(240) containerType?: string;
  @IsOptional() @IsString() @MaxLength(1000) notes?: string;
}

export class CreateAccessionDto {
  @IsArray() @ArrayMinSize(1) @ArrayMaxSize(50)
  @ValidateNested({ each: true }) @Type(() => SpecimenRequirementDto)
  requirements!: SpecimenRequirementDto[];
  @IsString() @MinTrimmedLength(REASON_MIN) @MaxLength(500) reason!: string;
}

export class CollectSpecimenDto {
  @IsInt() @Min(1) expectedVersion!: number;
  /** When it was really taken; left out, now by the server's clock. */
  @IsOptional() @IsDateString() collectedAt?: string;
  @IsOptional() @IsString() @MaxLength(1000) notes?: string;
}

export class ReceiveSpecimenDto {
  @IsInt() @Min(1) expectedVersion!: number;
  /** The time of the press; left out, now by the server's clock. */
  @IsOptional() @IsDateString() receivedAt?: string;
  @IsOptional() @IsString() @MaxLength(500) condition?: string;
}

export class RejectSpecimenDto {
  @IsInt() @Min(1) expectedVersion!: number;
  @IsString() @MinTrimmedLength(REASON_MIN) @MaxLength(500) reason!: string;
}

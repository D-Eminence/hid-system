import { IsDateString, IsIn, IsInt, IsNumber, IsOptional, IsString, MaxLength, Min } from 'class-validator';
import { MinTrimmedLength } from '../../common/validation';

/**
 * The fewest characters Lab keeps in a required reason, not counting spaces
 * at either end: an accession, a rejected sample, a test's start, a check, a
 * release and a correction. The database keeps 3 to 500 of each (0019, 0020,
 * 0021). A shorter reason is refused 400 here, never 500 there.
 */
export const REASON_MIN = 3;

export class StartExecutionDto {
 @IsInt() @Min(1) expectedSpecimenVersion!:number;
 @IsDateString() startedAt!:string;
 @IsOptional() @IsString() @MaxLength(240) method?:string;
 @IsString() @MinTrimmedLength(REASON_MIN) @MaxLength(500) reason!:string;
}
export class CompleteExecutionDto {
 @IsInt() @Min(1) expectedVersion!:number;
 @IsDateString() completedAt!:string;
 @IsOptional() @IsString() @MaxLength(1000) notes?:string;
}
export class EnterResultDto {
 @IsInt() @Min(1) expectedExecutionVersion!:number;
 @IsIn(['numeric','text']) resultType!:'numeric'|'text';
 @IsOptional() @IsNumber() numericValue?:number;
 @IsOptional() @IsString() @MaxLength(4000) textValue?:string;
 @IsOptional() @IsString() @MaxLength(80) unit?:string;
 @IsOptional() @IsString() @MaxLength(240) referenceRange?:string;
 @IsOptional() @IsIn(['normal','high','low','abnormal','critical_candidate','unknown']) abnormalFlag?:string;
}
export class CorrectResultDto extends EnterResultDto {
 @IsInt() @Min(1) expectedResultVersion!:number;
  @IsString() @MinTrimmedLength(REASON_MIN) @MaxLength(500) reason!:string;
  @IsOptional() @IsIn(['correction','amendment']) revisionKind?:'correction'|'amendment';
}
export class GovernResultDto {
 @IsInt() @Min(1) expectedResultVersion!:number;
 @IsDateString() occurredAt!:string;
 @IsString() @MinTrimmedLength(REASON_MIN) @MaxLength(500) reason!:string;
}
/**
 * Why a result is withdrawn: one of these codes, never free text, so no name can be typed. The code itself is stored
 * as the reason of lab.result_invalidations (8 to 500 characters, 0021); the website holds the words.
 */
export const WITHDRAWAL_REASONS=['other_person','sample_mix_up','sample_unusable','result_not_reliable','wrong_test_or_double'] as const;
export type WithdrawalReason=(typeof WITHDRAWAL_REASONS)[number];
export class WithdrawResultDto {
 @IsInt() @Min(1) expectedResultVersion!:number;
 @IsIn(WITHDRAWAL_REASONS) reason!:WithdrawalReason;
}

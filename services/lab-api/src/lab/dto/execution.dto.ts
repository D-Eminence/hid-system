import { IsBoolean, IsDateString, IsIn, IsInt, IsNumber, IsOptional, IsString, MaxLength, Min } from 'class-validator';
import { IsOptionalButNotNull, MinTrimmedLength } from '../../common/validation';

/**
 * The fewest characters Lab keeps in a check, release or correction reason,
 * not counting spaces at either end: the database keeps 3 to 500
 * (lab.result_verifications, lab.result_releases, 0021; the correction reason
 * of lab.result_revisions, 0020), and the website asks for as many
 * (REASON_MIN). A shorter reason is refused 400 here, never 500 there.
 */
export const REASON_MIN = 3;

export class StartExecutionDto {
 @IsInt() @Min(1) expectedSpecimenVersion!:number;
 @IsDateString() startedAt!:string;
 @IsOptional() @IsString() @MaxLength(240) method?:string;
 @IsString() @MaxLength(500) reason!:string;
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
 * The fewest characters of a self-check's typed reason, not counting the whitespace at either end: 0178's
 * result_verifications_self_check_ck keeps 10 to 500 for a self-check (owner decision 33.3).
 */
export const SELF_CHECK_REASON_MIN = 10;
/**
 * A check (verify). selfCheck true asks the One-person lab self-check (owner decision 33.3, migration 0178) of a
 * version the member entered; the reason is then the reason the member typed, 10 to 500 characters after trimming,
 * counted in code points. GovernResultDto's rules come first, as for every check, and answer 400 VALIDATION_FAILED:
 * MinTrimmedLength(REASON_MIN) counts after trimming, so a reason of fewer than 3 characters after trimming (one of
 * only whitespace included) is refused here; MaxLength(500) counts before trimming, as class-validator counts (it does
 * not count the variation selectors U+FE0E and U+FE0F). Any other reason outside 10 to 500 characters after trimming
 * is refused 400 LAB_RESULT_SELF_CHECK_REASON_INVALID by the service before the database. Absent or false is the
 * ordinary check, as before 0178. null and anything not a boolean are refused 400 VALIDATION_FAILED. Release keeps
 * GovernResultDto, so selfCheck there is refused as an unknown field.
 */
export class VerifyResultDto extends GovernResultDto {
 @IsOptionalButNotNull() @IsBoolean() selfCheck?:boolean;
}

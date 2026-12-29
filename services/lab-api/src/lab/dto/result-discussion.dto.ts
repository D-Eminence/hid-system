import type { LabResultDiscussionReasonCode } from '@hid/api-client';
import { Transform } from 'class-transformer';
import { IsIn, IsInt, IsOptional, IsString, IsUUID, Matches, Max, MaxLength, Min } from 'class-validator';
import { MinTrimmedLength } from '../../common/validation';

/**
 * Why a "Discussed with the patient" mark is withdrawn (0180 D-D): the codes of
 * 0180's result_discussion_events_reason_ck, and @hid/api-client's
 * LAB_RESULT_DISCUSSION_REASON_CODES (result-discussions.service.spec.ts holds
 * all three the same).
 */
export const WITHDRAWAL_REASON_CODES = ['marked_in_error', 'not_yet_discussed', 'wrong_patient', 'other'] as const satisfies
  readonly LabResultDiscussionReasonCode[];
export type WithdrawalReasonCode = (typeof WITHDRAWAL_REASON_CODES)[number];

/**
 * The largest version a request may name: an integer JavaScript holds exactly. The database's bigint takes more, but
 * a larger number (1e19, 1e21) failed there as 22003 or 22P02, which answered 503; it now answers 400 here (the backend
 * review of #404, nit).
 */
export const RESULT_VERSION_MAX = Number.MAX_SAFE_INTEGER;

/** POST lab/patients/:patientId/results/:resultId/discussion: the released version the clinician discussed. */
export class RecordResultDiscussionDto {
  @IsInt() @Min(1) @Max(RESULT_VERSION_MAX)
  resultVersion!: number;
}

/**
 * A withdrawal reason's bounds in characters (code points), as 0180 counts
 * them: lab.withdraw_result_discussion and the event table's check keep
 * length(reason) of the trimmed text between 8 and 500, so a character
 * outside the Basic Multilingual Plane counts once (the clinical owner's call S4). The
 * request check is execution.dto.ts's: MinTrimmedLength on the trimmed text
 * and MaxLength on the text as sent. The service counts the trimmed text's
 * code points again, since MaxLength counts a character with a variation
 * selector once where the database counts two.
 */
export const WITHDRAWAL_REASON_MIN = 8;
export const WITHDRAWAL_REASON_MAX = 500;

/**
 * POST .../discussion/withdrawal. The reason is stored only in the Lab's
 * event table; it is never audited, logged or answered (only its code is).
 */
export class WithdrawResultDiscussionDto {
  @IsInt() @Min(1) @Max(RESULT_VERSION_MAX)
  resultVersion!: number;

  @IsIn(WITHDRAWAL_REASON_CODES)
  reasonCode!: WithdrawalReasonCode;

  // No NUL character: PostgreSQL's text refuses it (22021), which answered 503; it now answers 400 (the backend review of
  // #404, nit).
  @IsString() @MinTrimmedLength(WITHDRAWAL_REASON_MIN) @MaxLength(WITHDRAWAL_REASON_MAX)
  @Matches(/^[^\u0000]*$/, { message: 'reason must not contain a NUL character' })
  reason!: string;
}

/** Page bounds for GET .../result-discussions (the clinical owner's call S2), as GET lab/imports bounds its pages. */
export const RESULT_DISCUSSION_PAGE_DEFAULT = 50;
export const RESULT_DISCUSSION_PAGE_MAX = 100;

/**
 * GET lab/patients/:patientId/result-discussions: one page of the patient's
 * gated results this facility can see, newest released first. The cursor is
 * the previous page's nextCursor: the id of the release (or released routed
 * report) its last row showed, a v4 UUID as every release id is. Query values
 * arrive as strings (implicit conversion is off), so limit is parsed only when
 * it is plain digits; anything else fails IsInt (as ListLabImportsQueryDto).
 */
export class ListResultDiscussionsQueryDto {
  @IsOptional() @IsUUID('4') cursor?: string;

  @IsOptional()
  @Transform(({ value }) => (typeof value === 'string' && /^[0-9]{1,3}$/.test(value) ? Number(value) : value))
  @IsInt() @Min(1) @Max(RESULT_DISCUSSION_PAGE_MAX)
  limit?: number;
}

import type { LabResultDiscussionReasonCode } from '@hid/api-client';
import { Transform } from 'class-transformer';
import { IsIn, IsInt, IsOptional, IsString, IsUUID, Length, Max, Min } from 'class-validator';

/**
 * Why a "Discussed with the patient" mark is withdrawn (0179 D-D): the codes of
 * 0179's result_discussion_events_reason_ck, and @hid/api-client's
 * LAB_RESULT_DISCUSSION_REASON_CODES (result-discussions.service.spec.ts holds
 * all three the same).
 */
export const WITHDRAWAL_REASON_CODES = ['marked_in_error', 'not_yet_discussed', 'wrong_patient', 'other'] as const satisfies
  readonly LabResultDiscussionReasonCode[];
export type WithdrawalReasonCode = (typeof WITHDRAWAL_REASON_CODES)[number];

/** POST lab/patients/:patientId/results/:resultId/discussion: the released version the clinician discussed. */
export class RecordResultDiscussionDto {
  @IsInt() @Min(1)
  resultVersion!: number;
}

/**
 * POST .../discussion/withdrawal. The reason is stored only in the Lab's
 * event table; it is never audited, logged or answered (only its code is).
 */
export class WithdrawResultDiscussionDto {
  @IsInt() @Min(1)
  resultVersion!: number;

  @IsIn(WITHDRAWAL_REASON_CODES)
  reasonCode!: WithdrawalReasonCode;

  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value))
  @IsString() @Length(8, 500)
  reason!: string;
}

/** Page bounds for GET .../result-discussions (Ola's call S2), as GET lab/imports bounds its pages. */
export const RESULT_DISCUSSION_PAGE_DEFAULT = 50;
export const RESULT_DISCUSSION_PAGE_MAX = 100;

/**
 * GET lab/patients/:patientId/result-discussions: one page of the patient's
 * gated results this facility can see, newest released first. The cursor is
 * the result id the previous page's nextCursor gave. Query values arrive as
 * strings (implicit conversion is off), so limit is parsed only when it is
 * plain digits; anything else fails IsInt (as ListLabImportsQueryDto).
 */
export class ListResultDiscussionsQueryDto {
  @IsOptional() @IsUUID('4') cursor?: string;

  @IsOptional()
  @Transform(({ value }) => (typeof value === 'string' && /^[0-9]{1,3}$/.test(value) ? Number(value) : value))
  @IsInt() @Min(1) @Max(RESULT_DISCUSSION_PAGE_MAX)
  limit?: number;
}

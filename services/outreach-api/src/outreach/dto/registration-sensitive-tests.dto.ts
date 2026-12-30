import { Transform, Type } from 'class-transformer';
import { ArrayMaxSize, ArrayMinSize, IsArray, IsBoolean, IsIn, IsOptional, IsString, Matches, MaxLength,
  ValidateNested } from 'class-validator';
import { CONSENT_METHODS, SENSITIVE_TEST_RESULTS, SENSITIVE_TESTS } from '../registration-sensitive-tests';
import { trimmedText } from './registration-screening.dto';

/** As trimmedText, but an empty text is an explicit null: sent as empty, not left out (ended-campaign.ts). */
const trimmedOrNull = ({ value }: { value: unknown }) =>
  typeof value === 'string' ? trimmedText({ value }) ?? null : value;

/**
 * One test's result (0171). Shapes and lengths are checked here (400); the
 * result each test has and HIV-only pre-test counselling by the service (422)
 * and again by the database. Every other field is optional: nothing a person
 * leaves empty stops a save (the owner's decisions of 17 December 2026).
 */
export class SaveSensitiveTestDto {
  @IsIn(SENSITIVE_TESTS) test!: typeof SENSITIVE_TESTS[number];
  @IsIn(SENSITIVE_TEST_RESULTS) result!: typeof SENSITIVE_TEST_RESULTS[number];
  /**
   * The person (or a parent or guardian) agreed to this test: an optional answer (false when left out); the
   * registration's consent covers the sensitive tests (the owner's decision of 17 December 2026).
   */
  @IsOptional() @IsBoolean() consented?: boolean | null;
  @IsOptional() @IsIn(CONSENT_METHODS) consentMethod?: typeof CONSENT_METHODS[number] | null;
  @IsOptional() @Transform(trimmedOrNull) @IsString() @MaxLength(100) guardianName?: string | null;
  /** The version of the website's sensitive-test notice read to the person. */
  @IsOptional() @IsString() @Matches(/^[a-z0-9][a-z0-9.-]{2,63}$/) consentNoticeVersion?: string | null;
  @IsOptional() @IsBoolean() hivPretestCounselled?: boolean | null;
  @IsOptional() @IsBoolean() repeatedAfterInvalid?: boolean | null;
  @IsOptional() @IsBoolean() resultGivenInPerson?: boolean | null;
  @IsOptional() @IsBoolean() posttestCounselled?: boolean | null;
  @IsOptional() @Transform(trimmedOrNull) @IsString() @MaxLength(200) referredTo?: string | null;
  /** Who did the test; optional. */
  @IsOptional() @Transform(trimmedOrNull) @IsString() @MaxLength(100) testerName?: string | null;
  /**
   * Who did the test and the counselling ("Tested and counselled by"; may be the tester): optional for every test
   * (the owner's decision of 17 December 2026: trained-tester status is not enforced in the app).
   */
  @IsOptional() @Transform(trimmedOrNull) @IsString() @MaxLength(100) counsellorName?: string | null;
  /** An optional tick that they are trained to test and counsel for this test; never required (false by default). */
  @IsOptional() @IsBoolean() testerTrained?: boolean | null;
}

/**
 * A registration's sensitive results (0171): the tests this save records or
 * changes, each once. A stored test left out stays as it is (a result is
 * never deleted; it may be withdrawn by saving it as not_done).
 */
export class SaveRegistrationSensitiveTestsDto {
  @IsArray() @ArrayMinSize(1) @ArrayMaxSize(SENSITIVE_TESTS.length)
  @ValidateNested({ each: true }) @Type(() => SaveSensitiveTestDto)
  tests!: SaveSensitiveTestDto[];
}

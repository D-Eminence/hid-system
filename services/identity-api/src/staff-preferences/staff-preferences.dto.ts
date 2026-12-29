import { Type } from 'class-transformer';
import { IsArray, IsInt, IsObject, IsString, Length, Matches, Max, Min, ValidateNested } from 'class-validator';
import { SHORTCUT_PAGE_MAX_LENGTH, SHORTCUT_PAGE_MIN_LENGTH, SHORTCUT_PAGE_SHAPE } from './staff-shortcut-pages';

/**
 * POST /identity/me/preferences: exactly these two fields. `notices` (and
 * `criticalResult` within it) and any other field are refused with 400
 * VALIDATION_FAILED by the global ValidationPipe (forbidNonWhitelisted): the
 * notice choices are not stored until ORD-11 reads them. The language is
 * checked by the service (LANGUAGE_NOT_AVAILABLE for anything but 'en').
 */
export class SaveStaffPreferencesDto {
  @IsString()
  language!: string;

  /** The version read: 0 for the first save. */
  @IsInt()
  @Min(0)
  @Max(Number.MAX_SAFE_INTEGER)
  expectedVersion!: number;
}

/**
 * One shortcut: a page address only, never a patient. A value that has not
 * the shape of a page address, or any other field, is VALIDATION_FAILED on
 * `items`; the value itself is never sent back.
 */
export class StaffShortcutItemDto {
  @IsString()
  @Length(SHORTCUT_PAGE_MIN_LENGTH, SHORTCUT_PAGE_MAX_LENGTH)
  @Matches(SHORTCUT_PAGE_SHAPE)
  page!: string;
}

/**
 * POST /identity/me/shortcuts: the facility's shortcuts in order and the
 * version read. How many (SHORTCUTS_TOO_MANY), repeats (SHORTCUT_DUPLICATE)
 * and which pages exist (SHORTCUT_UNKNOWN) are the service's checks, so they
 * answer their own codes.
 */
export class SaveStaffShortcutsDto {
  // ValidateNested alone goes into a list inside the list and passes it.
  @IsArray()
  @IsObject({ each: true })
  @ValidateNested({ each: true })
  @Type(() => StaffShortcutItemDto)
  items!: StaffShortcutItemDto[];

  /** The version read: 0 for the first save at this facility. */
  @IsInt()
  @Min(0)
  @Max(Number.MAX_SAFE_INTEGER)
  expectedVersion!: number;
}

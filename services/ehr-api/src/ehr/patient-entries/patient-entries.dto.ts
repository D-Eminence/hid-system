import { IsArray, IsIn, IsOptional, IsString, Matches, MaxLength } from 'class-validator';

/** The kinds of ehr.patient_entries (0185). imaging is a scan or X-ray, chosen on the website as "Scan or X-ray". */
export const PATIENT_ENTRY_KINDS = ['visit', 'test', 'imaging', 'medicine', 'diagnosis', 'vaccination', 'other'] as const;
export type PatientEntryKind = typeof PATIENT_ENTRY_KINDS[number];

/** What each field takes, in the words the patient sees. */
export const PATIENT_ENTRY_MESSAGES = {
  kind: 'Choose visit, test, scan or X-ray, medicine, diagnosis, vaccination or other.',
  title: 'Use 2 to 160 characters, on one line.',
  facilityName: 'Use at most 160 characters, on one line.',
  occurredOn: 'Use a real date from 1 January 1900 to today.',
  notes: 'Use at most 1000 characters of plain text.',
  files: 'Photos can\'t be added yet. Save the record without them.',
} as const;

/**
 * POST ehr/me/patient-entries (0185). The shapes are checked here; the exact
 * limits after trimming (PatientEntriesService, normalizePatientEntry: title
 * and place at most 160, notes at most 1000), as the health profile does. attachments and fileIds are declared so that a
 * non-empty list answers 422 PATIENT_ENTRY_FILES_NOT_READY, not the
 * ValidationPipe's 400, until photos and files are served.
 */
export class CreatePatientEntryDto {
  @IsIn(PATIENT_ENTRY_KINDS, { message: PATIENT_ENTRY_MESSAGES.kind })
  kind!: PatientEntryKind;

  @IsString({ message: PATIENT_ENTRY_MESSAGES.title }) @MaxLength(1000, { message: PATIENT_ENTRY_MESSAGES.title })
  title!: string;

  @IsOptional()
  @IsString({ message: PATIENT_ENTRY_MESSAGES.facilityName })
  @MaxLength(1000, { message: PATIENT_ENTRY_MESSAGES.facilityName })
  facilityName?: string | null;

  @IsString({ message: PATIENT_ENTRY_MESSAGES.occurredOn })
  @Matches(/^\d{4}-\d{2}-\d{2}$/, { message: PATIENT_ENTRY_MESSAGES.occurredOn })
  occurredOn!: string;

  @IsOptional()
  @IsString({ message: PATIENT_ENTRY_MESSAGES.notes })
  @MaxLength(8000, { message: PATIENT_ENTRY_MESSAGES.notes })
  notes?: string | null;

  @IsOptional() @IsArray({ message: PATIENT_ENTRY_MESSAGES.files })
  attachments?: unknown[];

  @IsOptional() @IsArray({ message: PATIENT_ENTRY_MESSAGES.files })
  fileIds?: unknown[];
}

/**
 * GET ehr/me/patient-entries and GET ehr/patients/:patientId/patient-entries:
 * `before`, the cursor a page answered (nextBefore), for the page after it.
 * Its shape is checked here; whether it is one issued for this list, by
 * decodePatientEntryCursor (400 INVALID_CURSOR).
 */
export class PatientEntriesPageDto {
  @IsOptional()
  @IsString({ message: 'Load the list again from the start.' })
  @Matches(/^[A-Za-z0-9_-]{16,512}$/, { message: 'Load the list again from the start.' })
  before?: string;
}

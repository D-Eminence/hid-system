import { patientEntriesEnabled } from './patient-entries.flag';

/**
 * PATIENT_ENTRY_FILES_ENABLED (0187; its own switch since 4 Nov 2026, off by
 * default since 28 Dec 2026: patients' uploads wait for the written approval;
 * 'true' switches it on). Files hang off the records patients add, so they are
 * served only while PATIENT_ENTRIES_ENABLED is on too. While off, the upload
 * routes answer a plain 404 as if not built, every record's documents list is
 * empty, the records answer carries no patientEntryFiles flag, and no chat or
 * scanner route reads the files, so this image also runs on a database without
 * 0187. Text entries (0185) are unaffected by it.
 *
 * It reads only its own variables, with the rule environment.ts applies to
 * each: this one is on only when exactly 'true', patientEntriesEnabled unless
 * exactly 'false'.
 */
export function patientEntryFilesEnabled(): boolean {
  return patientEntriesEnabled() && process.env.PATIENT_ENTRY_FILES_ENABLED === 'true';
}

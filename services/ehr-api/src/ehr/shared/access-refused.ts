/**
 * The database refused what was done for somebody: its row policies ("new row violates row-level security policy"), or a
 * trigger that asks for the membership and the account itself (ehr.capture_record_version). A right that our own role is
 * missing has the same code, and stays a fault of ours.
 */
export function isAccessRefused(error: unknown): boolean {
  return typeof error === 'object' && error !== null && (error as { code?: unknown }).code === '42501'
    && !/^(permission denied|must be owner)/.test(String((error as { message?: unknown }).message));
}

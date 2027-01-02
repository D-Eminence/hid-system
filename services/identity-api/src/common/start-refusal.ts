/*
 * Why a service did not start. The last line of a process that stops on an error gives the error's type only, because an
 * unknown error's text can hold personal details. A StartRefused is our own text about a setting, a function or a table.
 * It never holds an address, a password or a key, so it may be written.
 *
 * The same file in every service that uses it; broken-requests.spec.ts holds the copies equal by their digest.
 */
export class StartRefused extends Error {}

/** For bootstrap().catch: one line with the reason, then the process stops as it would have without it. */
export function sayWhyNotStarted(error: unknown): never {
  if (error instanceof StartRefused) {
    process.stderr.write(`${JSON.stringify({ event: 'hid.start_refused', reason: error.message })}\n`);
  }
  throw error;
}

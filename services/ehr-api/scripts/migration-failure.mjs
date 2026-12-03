// What the migration runner prints when it stops. A database error's message can echo the values it
// refused (a unique index naming the duplicate key, a check naming the row), and the runner's output goes to the
// release log and CloudWatch, so only text known to carry no data is printed:
// - a migration file's own refusal, raised by its SQL with its four-digit number first, then a colon ("0154: ...
//   stayed busy for 5 seconds; ...") or a space and a lower-case word ("0136 stopped, nothing was changed: ...",
//   "0145 post-check ..."): authored text the release reads, naming objects and counts, never row values.
//   PostgreSQL's own messages never start with four digits;
// - the runner's own plain errors (a checksum mismatch, a missing variable, a cycle): fixed text naming files and
//   settings;
// - anything else as its type, a fixed code and its SQLSTATE only ("DatabaseError SQLSTATE 23505").

const SQLSTATE = /^[0-9A-Z]{5}$/;
// Starts with a letter, so an all-digit value (a NIN, a phone number) on an error's `code` is never printed.
const CODE = /^[A-Z][A-Z0-9_]{1,63}$/;
const SAFE_TYPE = /^[A-Z][A-Za-z0-9_$]{0,99}$/;
const OWN_REFUSAL = /^\d{4}(?:: | [a-z])/;

/** The SQLSTATE of a node-postgres error, or undefined. */
export function sqlStateOf(error) {
  const code = error?.code;
  return typeof code === 'string' && SQLSTATE.test(code) && typeof error?.severity === 'string' ? code : undefined;
}

function typeOf(error) {
  const name = typeof error?.name === 'string' ? error.name : '';
  if (SAFE_TYPE.test(name) && name !== 'Error') return name;
  const constructorName = error?.constructor?.name ?? '';
  return SAFE_TYPE.test(constructorName) ? constructorName : 'Error';
}

function oneLine(text) {
  return text.replace(/\s+/g, ' ').trim();
}

/** Text safe to print for one error (see above). */
export function safeErrorText(error) {
  if (!(error instanceof Error)) return 'NonErrorThrown';
  const message = typeof error.message === 'string' ? oneLine(error.message) : '';
  const sqlstate = sqlStateOf(error);
  if (sqlstate) return OWN_REFUSAL.test(message) ? message : `${typeOf(error)} SQLSTATE ${sqlstate}`;
  const code = typeof error.code === 'string' ? error.code : undefined;
  // The runner's own errors are plain Errors with no code; anything with a code or a class of its own came from a
  // library or the network and is named by type and code.
  if (error.constructor === Error && code === undefined) return message;
  return code !== undefined && CODE.test(code) ? `${typeOf(error)} ${code}` : typeOf(error);
}

/** The text after "Migration failed: ": a dry run's file failure keeps its "Migration <file>: " prefix. */
export function migrationFailureText(error) {
  if (error?.name === 'MigrationFileError' && typeof error.version === 'string') {
    return `Migration ${error.version}: ${safeErrorText(error.cause)}`;
  }
  return safeErrorText(error);
}

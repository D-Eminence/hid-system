import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { MigrationFileError } from './dry-run-attempts.mjs';
import { migrationFailureText, safeErrorText } from './migration-failure.mjs';

const scripts = path.dirname(fileURLToPath(import.meta.url));

/** node-postgres's DatabaseError: `name` is the protocol message type, `severity` and `code` are set. */
class DatabaseError extends Error {
  constructor(message, code) {
    super(message);
    this.name = 'error';
    this.severity = 'ERROR';
    this.code = code;
  }
}

test('a database error is printed as its type and SQLSTATE, never its message', () => {
  const error = new DatabaseError('could not create unique index; Key (nin)=(12345678901) is duplicated.', '23505');
  assert.equal(migrationFailureText(error), 'DatabaseError SQLSTATE 23505');
  assert.equal(migrationFailureText(new MigrationFileError('0170_adt.sql', error)), 'Migration 0170_adt.sql: DatabaseError SQLSTATE 23505');
});

test('a migration file\'s own refusal keeps its authored text, on one line', () => {
  const refusal = new DatabaseError('0154: pharmacy.dispensings stayed busy for 5 seconds; nothing applied;\n run the release again at a quieter time', '55P03');
  assert.equal(migrationFailureText(refusal),
    '0154: pharmacy.dispensings stayed busy for 5 seconds; nothing applied; run the release again at a quieter time');
  assert.equal(migrationFailureText(new MigrationFileError('0154_prescription_refills.sql', refusal)),
    'Migration 0154_prescription_refills.sql: 0154: pharmacy.dispensings stayed busy for 5 seconds; nothing applied; '
    + 'run the release again at a quieter time');
});

test('the runner\'s own errors keep their text; library errors keep type and code only', () => {
  assert.equal(safeErrorText(new Error('Checksum mismatch for already-applied migration 0101_x.sql')),
    'Checksum mismatch for already-applied migration 0101_x.sql');
  assert.equal(safeErrorText(Object.assign(new Error('connect ECONNREFUSED 10.0.0.5:5432'), { code: 'ECONNREFUSED' })),
    'Error ECONNREFUSED');
  assert.equal(safeErrorText(new TypeError('Cannot read properties of undefined (reading \'Adaeze\')')), 'TypeError');
  assert.equal(safeErrorText('Adaeze Okonkwo'), 'NonErrorThrown');
  assert.equal(safeErrorText(Object.assign(new Error('x'), { code: 'patient 12345678901' })), 'Error');
});

test('the runner prints only migrationFailureText', async () => {
  const runner = await readFile(path.join(scripts, 'apply-migrations.mjs'), 'utf8');
  assert.match(runner, /process\.stderr\.write\(`Migration failed: \$\{migrationFailureText\(error\)\}\\n`\);/);
  assert.doesNotMatch(runner, /error\.message|\.stack\b/);
});

test('a migration file\'s own refusal in the "NNNN word" form keeps its authored text too', () => {
  const stopped = new DatabaseError('0136 stopped, nothing was changed: real staff would be affected, and the owner approved 0136 only up to its maximums; line 1 (receptionist gains ehr.document.write) is now 1 (1 staff logins)', 'P0001');
  assert.match(migrationFailureText(stopped), /^0136 stopped, nothing was changed: real staff would be affected/);
  const postCheck = new DatabaseError('0145 post-check failed: 2 rows', 'P0001');
  assert.equal(migrationFailureText(postCheck), '0145 post-check failed: 2 rows');
});

test('four digits that are not a migration refusal stay hidden', () => {
  // A value echoed first (four digits, then a capital or a digit or nothing) is never mistaken for authored text.
  for (const message of ['1234 Adaeze Okonkwo is duplicated', '12345678901 is duplicated', '2026-12-03 row 5', '0136', '0136:no space']) {
    assert.equal(migrationFailureText(new DatabaseError(message, '23505')), 'DatabaseError SQLSTATE 23505', message);
  }
});

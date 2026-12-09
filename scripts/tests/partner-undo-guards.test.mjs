import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import test from 'node:test'

// EARN-1: a partner undo document's first statement after its lock (the do $rows$ block) refuses the undo while the
// tables it drops hold a row, unless the export's sha256 and the owner's written approval are named first. The suite
// runs a copy of it, so the copy must be the document's statement, character for character, and the statement must
// count every table the undo drops.
const repository = resolve(import.meta.dirname, '..', '..')
const read = (path) => readFileSync(resolve(repository, path), 'utf8')
const guards = [
  {
    document: 'docs/rollback/0213_partner_commission_ledger.md',
    suite: 'services/ehr-api/test/database/partner-ledger-migration.integration.sql',
  },
  {
    document: 'docs/rollback/0214_partner_payments_and_reports.md',
    suite: 'services/ehr-api/test/database/partner-payments-migration.integration.sql',
  },
]

/** The document's do $rows$ blocks, each without its final semicolon. */
const documentBlocks = (text) => [...text.matchAll(/^do \$rows\$\n[\s\S]*?\n\$rows\$(?=;$)/gm)].map((match) => match[0])
/** The suite's copies, each held between $guard$ quotes. */
const suiteBlocks = (text) => [...text.matchAll(/\$guard\$(do \$rows\$\n[\s\S]*?\n\$rows\$)\$guard\$/g)].map((match) => match[1])
/** The tables a statement names, in order of first mention. */
const tables = (text) => [...new Set([...text.matchAll(/partner\.[a-z_]+/g)].map((match) => match[0]))]

for (const { document, suite } of guards) {
  const undo = read(document)
  const blocks = documentBlocks(undo)

  test(`${document}: one guard, and the suite runs it as the document has it`, () => {
    assert.equal(blocks.length, 1)
    const copies = suiteBlocks(read(suite))
    assert.equal(copies.length, 1)
    assert.equal(copies[0], blocks[0])
  })

  test(`${document}: the guard runs after the lock and before anything is dropped`, () => {
    const at = (pattern) => pattern.exec(undo)?.index ?? -1
    const lock = at(/^lock table [^;]* in access exclusive mode nowait;$/m)
    const guard = at(/^do \$rows\$$/m)
    const firstDrop = at(/^drop (table|function) /m)
    assert.ok(lock > 0, 'the lock')
    assert.ok(guard > lock, 'the guard after the lock')
    assert.ok(firstDrop > guard, 'the drops after the guard')
  })

  test(`${document}: the guard counts every table the undo drops, and the sha256 must be lower-case hex`, () => {
    const dropped = /^drop table ([^;]*);$/m.exec(undo)
    assert.ok(dropped, 'the drop table statement')
    assert.deepEqual(tables(blocks[0]).sort(), tables(dropped[1]).sort())
    assert.match(blocks[0], /current_setting\('hid\.undo_export_sha256', true\), ''\) !~ '\^\[0-9a-f\]\{64\}\$'/)
    assert.match(blocks[0], /btrim\(coalesce\(current_setting\('hid\.undo_owner_approval', true\), ''\)\) = ''/)
  })
}

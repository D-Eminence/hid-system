import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import test from 'node:test'

// 0185 to 0187: the website's list (INTERFACE_CONTRACT.md section 61) and the release section of the runbook hold to what
// the code does. (A service test may not read docs/: a change there would not select the service's tests.)
const repository = resolve(import.meta.dirname, '..', '..')
const read = (path) => readFileSync(resolve(repository, path), 'utf8')
const contract = read('docs/INTERFACE_CONTRACT.md')
const runbook = read('docs/MIGRATION_RUNBOOK.md')
const migration = (name) => read(`services/ehr-api/database/migrations/${name}.sql`)

/** The text from a heading line to the next heading of the same or a higher level. */
function section(text, heading) {
  const start = text.indexOf(`\n${heading}`)
  assert.ok(start >= 0, `no heading ${heading}`)
  const next = new RegExp(`\\n#{1,${heading.match(/^#+/)[0].length}} `, 'g')
  next.lastIndex = start + heading.length + 1
  const end = next.exec(text)
  return text.slice(start, end ? end.index : text.length)
}
const list = section(contract, '## 61. For the website: everything 0185, 0186 and 0187 add, in one list')
const release = section(runbook, '## Before 0185 to 0187: ')
const flat = (text) => text.replace(/\s+/g, ' ')

const controllers = {
  'ehr-api': ['ehr/patient-entries/patient-entries.controller.ts', 'ehr/patient-entries/patient-entry-documents.controller.ts',
    'ehr/card-share/card-share-records.controller.ts'],
  'identity-api': ['card-links/card-links.controller.ts', 'card-links/card-links-public.controller.ts'],
}

test('the website\'s list names every route of the three features, and no other', () => {
  const built = Object.entries(controllers).flatMap(([service, files]) => files.flatMap((file) => {
    const text = read(`services/${service}/src/${file}`)
    const base = text.match(/@Controller\('([^']+)'\)/)[1]
    return [...text.matchAll(/@(Get|Post|Put|Patch|Delete)\((?:'([^']*)')?\)/g)]
      .map(([, method, path]) => `${method.toUpperCase()} /${[base, path].filter(Boolean).join('/')} ${service}`)
  }))
  const listed = [...section(list, '### Routes').matchAll(/^\| `((?:GET|POST|PUT|PATCH|DELETE) [^`]+)` \| (\S+) \|/gm)]
    .map(([, route, service]) => `${route} ${service}`)
  assert.equal(built.length, 17)
  assert.deepEqual([...listed].sort(), [...built].sort())
})

test('the list names every Activity action, inbox item and source kind the three files add', () => {
  const actions = [...read('services/identity-api/src/auth/patient-access-log.ts')
    .match(/ACCESS_LOG_ACTIONS = \[([^\]]+)\]/)[1].matchAll(/'([a-z_]+)'/g)].map(([, action]) => action)
  const added = actions.slice(actions.indexOf('card_shared'))
  assert.deepEqual(added, ['card_shared', 'card_opened', 'card_ended', 'result_discussed', 'result_discussion_withdrawn'])
  const codes = [...new Set(migration('0186_card_links').match(/'SHARED_CARD_[A-Z]+'/g).map((code) => code.slice(1, -1)))]
  assert.equal(codes.length, 4)
  for (const name of [...added, ...codes, 'card_recipient', 'patient_entry', 'patient_entry_document', 'patientEntries',
    'patientEntriesMore', 'patientEntriesNextBefore']) assert.ok(list.includes(`\`${name}\``), name)
  assert.ok(list.includes('`patientEntryFiles: true`'))
})

test('the switches are off and on as the contract, the runbook and the examples say: only the files are off', () => {
  const example = read('services/ehr-api/.env.example')
  assert.match(example, /^PATIENT_ENTRIES_ENABLED=true$/m)
  assert.match(example, /^PATIENT_ENTRY_FILES_ENABLED=false$/m)
  const environment = read('services/ehr-api/src/config/environment.ts')
  assert.ok(environment.includes('    PATIENT_ENTRY_FILES_ENABLED: booleanString,\n'))
  assert.match(environment, /const booleanString = z\n\s+\.enum\(\['true', 'false'\]\)\n\s+\.default\('false'\)/)
  assert.match(environment, /PATIENT_ENTRIES_ENABLED: [^\n]*'true'/)
  assert.ok(flat(list).includes('files is `PATIENT_ENTRY_FILES_ENABLED` (ehr-api, **off**; it needs entries too)'))
  assert.match(release, /^\| `PATIENT_ENTRIES_ENABLED` \| ehr-api \| on \|/m)
  assert.match(release, /^\| `CARD_LINKS_ENABLED` \| identity-api, ehr-api, notification-api \| on \|/m)
  assert.match(release, /^\| `PATIENT_ENTRY_FILES_ENABLED` \| ehr-api \| \*\*off\*\* \|/m)
})

test('the runbook quotes the three files: what each asks for, and the section their busy refusals point to', () => {
  for (const [file, asks] of [['0185_patient_entries', '0001-0108 and 0175'], ['0186_card_links', '0001-0145 and 0185'],
    ['0187_patient_entry_documents', '0001-0108 and 0185']]) {
    const number = file.slice(0, 4)
    assert.ok(migration(file).includes(`${number}: ${asks} must be applied first`), `${number} asks for ${asks}`)
    assert.ok(flat(release).includes(`${number} "${asks}"`), `the runbook: ${number}`)
  }
  for (const file of ['0186_card_links', '0187_patient_entry_documents']) {
    assert.ok(migration(file).includes('docs/MIGRATION_RUNBOOK.md, "Before 0185 to 0187"'), file)
  }
  // Everything arrives switched off. The website reads patient_entry before the records are switched on; no patient can
  // send a card before the gateway passes the receiver's routes on.
  const steps = [...release.matchAll(/^(\d)\. \*\*([^*]+?)[.,]?\*\*/gm)].slice(0, 7).map(([, , name]) => name)
  assert.deepEqual(steps, ['The database', 'The website, health#442', 'notification-api', 'ehr-api',
    'identity-api with `CARD_LINKS_ENABLED=false`', 'The gateway', 'The switches are set to `true`'])
})

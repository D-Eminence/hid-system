import test from 'node:test';
import assert from 'node:assert/strict';
import { loadConfiguration, verifyMachineConfiguration } from '../scripts/verify-release-contract.mjs';

test('release accepts 166 retained filenames through 0210, including duplicate prefixes and the unused 0065 slot', async () => {
  const configuration = await loadConfiguration();
  assert.equal(configuration.components.migration.count, 166);
  assert.equal(configuration.components.migration.last, '0210');
  assert.ok(!configuration.components.migration.files.some(file => file.name.startsWith('0065_')));
  await verifyMachineConfiguration(configuration);
});
test('release rejects omission, checksum substitution and duplicate retained filenames', async () => {
  for (const mutation of [
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0033_patient_record_embeddings.sql'), 1); c.migration.count--; },
    c => { c.migration.files.find(f => f.name === '0034_legacy_patient_access_secret_preservation.sql').sha256 = 'a'.repeat(64); },
    c => { c.migration.files.push(c.migration.files[0]); c.migration.count++; },
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0067_patient_chat_evidence.sql'), 1); c.migration.count--; },
  ]) {
    const configuration = await loadConfiguration(); mutation(configuration.components);
    await assert.rejects(verifyMachineConfiguration(configuration));
  }
});
test('EARN-1 E1 provisional 0210: only the numbers after the last earlier file may be absent, and only by name', async () => {
  for (const mutation of [
    // The last earlier file is still required (it is not absorbed into the gap before 0210).
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0164_emergency_department_board_access.sql'), 1); c.migration.count--; },
    // A middle file too.
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0163_emergency_department_board.sql'), 1); c.migration.count--; },
    // Another name at 0210 gets no exception.
    c => { c.migration.files.find(f => f.name === '0210_partner_codes_and_schema.sql').name = '0210_partner_codes_and_schema_x.sql'; },
  ]) {
    const configuration = await loadConfiguration(); mutation(configuration.components);
    await assert.rejects(verifyMachineConfiguration(configuration), /missing migration prefix/);
  }
});

import test from 'node:test';
import assert from 'node:assert/strict';
import { loadConfiguration, verifyMachineConfiguration } from '../scripts/verify-release-contract.mjs';

test('release accepts 167 retained filenames through 0209, including duplicate prefixes and the unused 0065 slot', async () => {
  const configuration = await loadConfiguration();
  assert.equal(configuration.components.migration.count, 167);
  assert.equal(configuration.components.migration.last, '0209');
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
// Fictional records (name and a sha256 of zeros) before 0209: the prefix rule refuses before any file is read.
function addBefore0209(components, prefixes) {
  const at = components.migration.files.findIndex(f => f.name === '0209_platform_role_no_self_change.sql');
  components.migration.files.splice(at, 0, ...prefixes.map(p => ({ name: `${p}_fictional_earlier_file.sql`, sha256: '0'.repeat(64) })));
  components.migration.count += prefixes.length;
}
test('the no-self-grant rule\'s provisional 0209: only the numbers after the pinned floor 0165 may be absent, and only by name', async () => {
  for (const mutation of [
    // The last earlier file is still required (it is not absorbed into the gap before 0209).
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0165_catalog_facility_items.sql'), 1); c.migration.count--; },
    // A middle file too.
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0164_emergency_department_board_access.sql'), 1); c.migration.count--; },
    // Another name at 0209 gets no exception.
    c => { c.migration.files.find(f => f.name === '0209_platform_role_no_self_change.sql').name = '0209_platform_role_no_self_change_x.sql'; },
    // The floor is pinned at 0165: later files below 0209 are refused until NOSELF_BASE_LAST is raised on purpose.
    c => addBefore0209(c, ['0166']),
    c => addBefore0209(c, ['0166', '0167', '0168', '0169']),
    // A file inside the gap alone is refused too.
    c => addBefore0209(c, ['0205']),
  ]) {
    const configuration = await loadConfiguration(); mutation(configuration.components);
    await assert.rejects(verifyMachineConfiguration(configuration), /missing migration prefix/);
  }
});

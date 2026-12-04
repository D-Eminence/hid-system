import test from 'node:test';
import assert from 'node:assert/strict';
import { awaitedMigrationPrefixes, loadConfiguration, verifyMachineConfiguration } from '../scripts/verify-release-contract.mjs';

test('release accepts 166 retained filenames through 0167, including duplicate prefixes and the unused 0065 slot', async () => {
  const configuration = await loadConfiguration();
  assert.equal(configuration.components.migration.count, 166);
  assert.equal(configuration.components.migration.last, '0167');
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
test('release J: 0165 and 0166 are skipped only while no configured migration file has them', async () => {
  const configuration = await loadConfiguration();
  const numbers = configuration.components.migration.files.map(({ name }) => name.slice(0, 4))
    .filter(prefix => prefix !== '0165' && prefix !== '0166');
  // Absent: both are skipped.
  assert.deepEqual(awaitedMigrationPrefixes(numbers), ['0165', '0166']);
  // Present: each is required again as its pull request lands (#347's 0165, #346's 0166), so the exception ends by itself.
  assert.deepEqual(awaitedMigrationPrefixes([...numbers, '0165']), ['0166']);
  assert.deepEqual(awaitedMigrationPrefixes([...numbers, '0166']), ['0165']);
  assert.deepEqual(awaitedMigrationPrefixes([...numbers, '0165', '0166']), []);
});
test('release refuses a missing prefix other than the awaited 0165 and 0166', async () => {
  const configuration = await loadConfiguration();
  const files = configuration.components.migration.files;
  files.splice(files.findIndex(file => file.name.startsWith('0164_')), 1);
  configuration.components.migration.count--;
  await assert.rejects(verifyMachineConfiguration(configuration), /components config\.migration\.files: missing migration prefix/);
});

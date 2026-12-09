import test from 'node:test';
import assert from 'node:assert/strict';
import { loadConfiguration, verifyMachineConfiguration } from '../scripts/verify-release-contract.mjs';

test('release accepts 172 retained filenames through 0214, including duplicate prefixes and the unused 0065 slot', async () => {
  const configuration = await loadConfiguration();
  assert.equal(configuration.components.migration.count, 172);
  assert.equal(configuration.components.migration.last, '0214');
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
// Fictional records (name and a sha256 of zeros) before 0210: the prefix rule refuses before any file is read.
function addBefore0210(components, prefixes) {
  const at = components.migration.files.findIndex(f => f.name === '0210_partner_codes_and_schema.sql');
  components.migration.files.splice(at, 0, ...prefixes.map(p => ({ name: `${p}_fictional_release_j_file.sql`, sha256: '0'.repeat(64) })));
  components.migration.count += prefixes.length;
}
test('EARN-1 E1 provisional 0210: the last file below it is exactly the pinned floor 0209', async () => {
  for (const mutation of [
    // The last earlier file, 0209, is still required (E1's floor; without it 0209's own exception is gone too).
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0209_platform_role_no_self_change.sql'), 1); c.migration.count--; },
    // A middle file too.
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0165_catalog_facility_items.sql'), 1); c.migration.count--; },
    // The floors are pinned (0209's at 0165, E1's at 0209): release J's files 0166-0174, all of them or some, are
    // refused until both are changed on purpose.
    c => addBefore0210(c, ['0166', '0167', '0168', '0169', '0170', '0171', '0172', '0173', '0174']),
    c => addBefore0210(c, ['0166', '0167', '0168']),
    // A file inside the gap alone is refused too.
    c => addBefore0210(c, ['0205']),
  ]) {
    const configuration = await loadConfiguration(); mutation(configuration.components);
    await assert.rejects(verifyMachineConfiguration(configuration), /missing migration prefix/);
  }
  // No number lies between the floor 0209 and 0210, so E1's exception lets nothing be absent: under another name
  // 0210 passes the prefix rule and is refused by the file check instead.
  const configuration = await loadConfiguration();
  configuration.components.migration.files.find(f => f.name === '0210_partner_codes_and_schema.sql').name = '0210_partner_codes_and_schema_x.sql';
  await assert.rejects(verifyMachineConfiguration(configuration));
});
test('EARN-1 E2 provisional 0211: E1\'s 0210 is still required, and E2 is accepted only by its own name', async () => {
  for (const mutation of [
    // Without E1's file 0210 is a missing prefix (0209's own exception ends at 0208).
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0210_partner_codes_and_schema.sql'), 1); c.migration.count--; },
    // E2's file under another name.
    c => { c.migration.files.find(f => f.name === '0211_partner_members_and_agreements.sql').name = '0211_partner_members_x.sql'; },
    // E2's file without its record.
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0211_partner_members_and_agreements.sql'), 1); c.migration.count--; c.migration.last = '0210'; },
  ]) {
    const configuration = await loadConfiguration(); mutation(configuration.components);
    await assert.rejects(verifyMachineConfiguration(configuration));
  }
  const configuration = await loadConfiguration();
  configuration.components.migration.files.splice(
    configuration.components.migration.files.findIndex(f => f.name === '0210_partner_codes_and_schema.sql'), 1);
  configuration.components.migration.count--;
  await assert.rejects(verifyMachineConfiguration(configuration), /missing migration prefix/);
});
test('EARN-1 E3 provisional 0212: E2\'s 0211 is still required, and E3 is accepted only by its own name', async () => {
  for (const mutation of [
    // Without E2's file 0211 is a missing prefix inside EARN-1's block (it is not in the gap before 0210).
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0211_partner_members_and_agreements.sql'), 1); c.migration.count--; },
    // E3's file under another name.
    c => { c.migration.files.find(f => f.name === '0212_partner_leads_and_catalogue.sql').name = '0212_partner_leads_x.sql'; },
    // E3's file without its record.
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0212_partner_leads_and_catalogue.sql'), 1); c.migration.count--; c.migration.last = '0211'; },
  ]) {
    const configuration = await loadConfiguration(); mutation(configuration.components);
    await assert.rejects(verifyMachineConfiguration(configuration));
  }
  const configuration = await loadConfiguration();
  configuration.components.migration.files.splice(
    configuration.components.migration.files.findIndex(f => f.name === '0211_partner_members_and_agreements.sql'), 1);
  configuration.components.migration.count--;
  await assert.rejects(verifyMachineConfiguration(configuration), /missing migration prefix/);
});
test('EARN-1 E4 provisional 0213: E3\'s 0212 is still required, and E4 is accepted only by its own name', async () => {
  for (const mutation of [
    // Without E3's file 0212 is a missing prefix inside EARN-1's block (it is not in the gap before 0210).
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0212_partner_leads_and_catalogue.sql'), 1); c.migration.count--; },
    // E4's file under another name.
    c => { c.migration.files.find(f => f.name === '0213_partner_commission_ledger.sql').name = '0213_partner_ledger_x.sql'; },
    // E4's file without its record.
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0213_partner_commission_ledger.sql'), 1); c.migration.count--; c.migration.last = '0212'; },
  ]) {
    const configuration = await loadConfiguration(); mutation(configuration.components);
    await assert.rejects(verifyMachineConfiguration(configuration));
  }
  const configuration = await loadConfiguration();
  configuration.components.migration.files.splice(
    configuration.components.migration.files.findIndex(f => f.name === '0212_partner_leads_and_catalogue.sql'), 1);
  configuration.components.migration.count--;
  await assert.rejects(verifyMachineConfiguration(configuration), /missing migration prefix/);
});
test('EARN-1 E5 provisional 0214: E4\'s 0213 is still required, and E5 is accepted only by its own name', async () => {
  for (const mutation of [
    // Without E4's file 0213 is a missing prefix inside EARN-1's block (it is not in the gap before 0210).
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0213_partner_commission_ledger.sql'), 1); c.migration.count--; },
    // E5's file under another name.
    c => { c.migration.files.find(f => f.name === '0214_partner_payments_and_reports.sql').name = '0214_partner_payments_x.sql'; },
    // E5's file without its record.
    c => { c.migration.files.splice(c.migration.files.findIndex(f => f.name === '0214_partner_payments_and_reports.sql'), 1); c.migration.count--; c.migration.last = '0213'; },
  ]) {
    const configuration = await loadConfiguration(); mutation(configuration.components);
    await assert.rejects(verifyMachineConfiguration(configuration));
  }
  const configuration = await loadConfiguration();
  configuration.components.migration.files.splice(
    configuration.components.migration.files.findIndex(f => f.name === '0213_partner_commission_ledger.sql'), 1);
  configuration.components.migration.count--;
  await assert.rejects(verifyMachineConfiguration(configuration), /missing migration prefix/);
});

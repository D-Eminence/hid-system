"""Records patients add, their files, and card links (hid-system #481, 0185 to
0187) are off in production, and written as "false".

The names and defaults are the ones the services parse (each in its
src/config/environment.ts):

  ehr-api           PATIENT_ENTRIES_ENABLED      true | false, default true
  ehr-api           PATIENT_ENTRY_FILES_ENABLED  true | false, default false
  identity-api      CARD_LINKS_ENABLED           true | false, default true
  ehr-api           CARD_LINKS_ENABLED           true | false, default true
  notification-api  CARD_LINKS_ENABLED           true | false, default true

An absent key would therefore turn the added records and card links on, so
Terraform always writes each key, never leaves one out, and any other spelling
would stop the service at start-up. tests/patient-record-switches.tftest.hcl
checks the registered task definitions themselves.

These tests pin the production values: switching one on commits true in
production.tfvars, the matching PRODUCTION entry below and the assertions in the
tftest file in the same change.
"""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
ENVIRONMENTS = ROOT / 'environments'

# Terraform variable -> the production value.
PRODUCTION = {
    'patient_entries_enabled': 'false',
    'patient_entry_files_enabled': 'false',
    'card_links_services_enabled': 'false',
    'card_links_enabled': 'false',
}

# Local map in workloads.tf -> (its keys and the variable of each, the services that get it).
WIRING = {
    'patient_entries_environment': (
        {'PATIENT_ENTRIES_ENABLED': 'patient_entries_enabled',
         'PATIENT_ENTRY_FILES_ENABLED': 'patient_entry_files_enabled'}, ('ehr-api',)),
    'card_links_identity_environment': (
        {'CARD_LINKS_ENABLED': 'card_links_enabled'}, ('identity-api',)),
    'card_links_services_environment': (
        {'CARD_LINKS_ENABLED': 'card_links_services_enabled'}, ('ehr-api', 'notification-api')),
}
SERVICES = ('identity-api', 'ehr-api', 'lab-api', 'pharmacy-api', 'ocr-api', 'outreach-api', 'notification-api',
            'notification-worker')


def assignments(text, name):
    return re.findall(rf'(?m)^\s*{re.escape(name)}\s*=\s*(\S+)\s*$', text)


def service_block(workloads, service):
    """The text of one workload's entry in local.workload_environment."""
    start = workloads.index(f'\n    {service} = merge(')
    following = re.compile(r'\n    [a-z-]+ = |\n  }\n').search(workloads, start + 1)
    return workloads[start:following.start()]


class ProductionPatientRecordSwitches(unittest.TestCase):
    def test_production_sets_each_switch_once(self):
        text = (ENVIRONMENTS / 'production.tfvars').read_text()
        for name, value in PRODUCTION.items():
            with self.subTest(name=name):
                self.assertEqual(assignments(text, name), [value])

    def test_production_values_keep_the_order(self):
        """identity-api sends the links, so it is never on without the other
        two; the files are read only with the records they belong to."""
        self.assertTrue(PRODUCTION['card_links_enabled'] == 'false'
                        or PRODUCTION['card_links_services_enabled'] == 'true')
        self.assertTrue(PRODUCTION['patient_entry_files_enabled'] == 'false'
                        or PRODUCTION['patient_entries_enabled'] == 'true')

    def test_other_environments_leave_the_defaults(self):
        others = [p for p in sorted(ENVIRONMENTS.glob('*.tfvars*')) if p.name != 'production.tfvars']
        self.assertGreaterEqual(len(others), 3)
        for path in others:
            text = path.read_text()
            for name in PRODUCTION:
                with self.subTest(file=path.name, name=name):
                    self.assertEqual(assignments(text, name), [])

    def test_defaults_are_off(self):
        for path in (ROOT / 'variables.tf', ROOT / 'modules' / 'application' / 'variables.tf'):
            text = path.read_text()
            for name in PRODUCTION:
                with self.subTest(file=str(path.relative_to(ROOT)), name=name):
                    block = re.search(rf'variable "{name}" {{(.*?)\n}}', text, re.S)
                    self.assertIsNotNone(block, f'{name} must be declared')
                    self.assertRegex(block.group(1), r'(?m)^\s*type\s*=\s*bool\s*$')
                    self.assertRegex(block.group(1), r'(?m)^\s*default\s*=\s*false\s*$')

    def test_root_module_passes_each_variable_on(self):
        main = (ROOT / 'main.tf').read_text()
        for name in PRODUCTION:
            with self.subTest(name=name):
                self.assertRegex(main, rf'(?m)^\s*{name}\s*=\s*var\.{name}\s*$')

    def test_each_switch_is_always_written(self):
        """The maps hold no condition: off writes "false" instead of nothing."""
        workloads = re.sub(r'\s+', ' ', (ROOT / 'modules' / 'application' / 'workloads.tf').read_text())
        for name, (keys, _) in WIRING.items():
            written = ' '.join(f'{key} = tostring(var.{variable})' for key, variable in keys.items())
            with self.subTest(map=name):
                self.assertIn(f'{name} = {{ {written} }}', workloads)

    def test_each_switch_reaches_only_its_services(self):
        workloads = (ROOT / 'modules' / 'application' / 'workloads.tf').read_text()
        for name, (_, readers) in WIRING.items():
            for service in SERVICES:
                with self.subTest(map=name, service=service):
                    self.assertEqual(f'local.{name}' in service_block(workloads, service), service in readers)


if __name__ == '__main__':
    unittest.main()

"""production.tfvars keeps the room for many sign-ups (owner, 28 December 2026).

production-capacity.tftest.hcl checks what these numbers do; this checks the
production file itself, so removing or lowering them fails here.
"""
import re
import unittest
from pathlib import Path

PRODUCTION = Path(__file__).resolve().parents[1] / "environments" / "production.tfvars"
EXPECTED = {"identity-api": (2, 6), "gateway": (2, 6), "ehr-api": (2, 4), "ocr-worker": (1, 4)}


class ProductionCapacity(unittest.TestCase):
    def setUp(self):
        self.text = PRODUCTION.read_text(encoding="utf-8")

    def test_floors_and_ceilings(self):
        block = re.search(r"^production_capacity = \{\n(.*?)^\}", self.text, re.M | re.S)
        self.assertIsNotNone(block)
        rows = re.findall(r"^\s*([\w-]+)\s*=\s*\{ min = (\d+), max = (\d+) \}$", block.group(1), re.M)
        self.assertEqual({name: (int(low), int(high)) for name, low, high in rows}, EXPECTED)

    def test_connection_budget(self):
        self.assertRegex(self.text, r"(?m)^production_connection_budget = 152$")


if __name__ == "__main__":
    unittest.main()

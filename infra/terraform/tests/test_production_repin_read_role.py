"""Pins the website re-pin's read role (owner decision Q94 5).

health's .github/workflows/production-backend-repin.yml on main assumes only
this role. It reads what scripts/production_deployment_repin.py reads, nothing
else: the production release index and the receipts it names (GetObject),
kms:Decrypt through S3, and the production row of the deployment lease
(GetItem). Its trust pins the frontend subject, the branch and that one
workflow file. tests/production-automation.tftest.hcl checks the rendered
trust and policy; this checks the source, so no write, list, version read or
image pull can be added and the trust keeps all four conditions.
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "modules" / "application" / "deployment_automation.tf"


def block(text, header):
    """The text of one top-level block, from its header to its closing brace."""
    start = text.index(header)
    end = text.index("\n}\n", start)
    return text[start:end + 2]


class RepinReadRoleTests(unittest.TestCase):
    def setUp(self):
        self.text = SOURCE.read_text()
        self.role = block(self.text, 'resource "aws_iam_role" "repin_read" {')
        self.policy = block(self.text, 'resource "aws_iam_role_policy" "repin_read" {')

    def test_policy_keeps_its_name_and_role(self):
        self.assertIn('name  = "website-repin-read"', self.policy)
        self.assertIn("role  = aws_iam_role.repin_read[0].id", self.policy)

    def test_only_the_three_reads(self):
        actions = sorted(a for found in re.findall(r"Action\s*=\s*\[([^\]]*)\]", self.policy)
                         for a in re.findall(r'"([^"]+)"', found))
        self.assertEqual(actions, ["dynamodb:GetItem", "kms:Decrypt", "s3:GetObject"])
        for action in actions:
            for forbidden in ("Put", "Delete", "Update", "List", "Version", "ecr:", "*"):
                self.assertNotIn(forbidden, action, action)
        for forbidden in ("NotAction", "NotResource", 'Resource = "*"'):
            self.assertNotIn(forbidden, self.policy, forbidden)

    def test_reads_only_the_index_the_receipts_and_the_lease_row(self):
        self.assertIn('/${local.release_environment}/current.json"', self.policy)
        self.assertIn('/${local.release_environment}/releases/*/complete.json"', self.policy)
        self.assertIn('"kms:ViaService" = "s3.${var.aws_region}.amazonaws.com"', self.policy)
        self.assertIn('"dynamodb:LeadingKeys" = ["hid-${local.release_environment}"]', self.policy)

    def test_trust_pins_subject_branch_and_workflow(self):
        for key in ("aud", "sub", "ref", "job_workflow_ref"):
            self.assertIn(f'"token.actions.githubusercontent.com:{key}"', self.role, key)
        self.assertIn("StringEquals", self.role)
        self.assertNotIn("StringLike", self.role)
        self.assertNotIn("IfExists", self.role)
        self.assertIn('repin_workflow_ref = "D-Eminence/health/.github/workflows/production-backend-repin.yml@refs/heads/'
                      '${local.deployment_branches.frontend}"', self.text)

    def test_the_release_read_role_is_unchanged_and_separate(self):
        self.assertIn('name                 = "${var.name_prefix}-github-repin-read"', self.role)
        self.assertNotIn("release_read", self.role + self.policy)


if __name__ == "__main__":
    unittest.main()

"""Pins the read-only GitHub release-read role's inline policy.

The daily rescan of the live production images assumes only this role, so it
must stay read-only: the release index and receipts, kms:Decrypt through S3,
and image pulls from the workload repositories. tests/production-automation.tftest.hcl
checks the rendered policy; this checks the source, so the policy keeps its name
(an in-place update) and no push or write action can be added beside the pulls.
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "modules" / "application" / "deployment_automation.tf"

PULL_ACTIONS = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:BatchCheckLayerAvailability"]
ALLOWED_ACTIONS = {"s3:GetObject", "s3:GetObjectVersion", "kms:Decrypt", "ecr:GetAuthorizationToken", *PULL_ACTIONS}


def block(text, header):
    """The text of one top-level block, from its header to its closing brace."""
    start = text.index(header)
    end = text.index("\n}\n", start)
    return text[start:end + 2]


def statements(policy):
    """Each `{ Effect = ... }` statement in the policy, as one line of text."""
    body = re.sub(r"\s+", " ", policy[policy.index("Statement = ["):])
    found, depth, current = [], 0, ""
    for char in body[len("Statement = ["):]:
        if char == "{":
            depth += 1
        if depth:
            current += char
        if char == "}":
            depth -= 1
            if depth == 0:
                found.append(current.strip())
                current = ""
        if char == "]" and depth == 0:
            break
    return found


class ReleaseReadRoleTests(unittest.TestCase):
    def setUp(self):
        self.text = SOURCE.read_text()
        self.policy = block(self.text, 'resource "aws_iam_role_policy" "release_read" {')
        self.statements = statements(self.policy)

    def test_policy_keeps_its_name_and_role(self):
        # A new name would replace the policy instead of updating it in place.
        self.assertIn('name  = "staging-release-metadata-read"', self.policy)
        self.assertIn("role  = aws_iam_role.release_read[0].id", self.policy)

    def test_only_read_and_pull_actions(self):
        self.assertEqual(self.policy.count("Action"), 4)
        lists = re.findall(r"Action\s*=\s*\[([^\]]*)\]", self.policy)
        self.assertEqual(len(lists), 4)
        actions = {action for listed in lists for action in re.findall(r'"([^"]+)"', listed)}
        self.assertEqual(actions, ALLOWED_ACTIONS)
        self.assertNotIn("NotAction", self.policy)
        self.assertNotIn("NotResource", self.policy)
        self.assertNotIn('"Deny"', self.policy)

    def test_four_statements_in_order(self):
        self.assertEqual(len(self.statements), 4, self.statements)
        self.assertIn('Action = ["s3:GetObject", "s3:GetObjectVersion"]', self.statements[0])
        self.assertIn("/${local.release_environment}/current.json", self.statements[0])
        self.assertIn("/${local.release_environment}/releases/*", self.statements[0])
        self.assertIn('Action = ["kms:Decrypt"], Resource = aws_kms_key.deployment_releases[0].arn', self.statements[1])
        self.assertIn('"kms:ViaService" = "s3.${var.aws_region}.amazonaws.com"', self.statements[1])

    def test_authorization_token_is_the_only_unscoped_action(self):
        # GetAuthorizationToken has no resource-level permission, so AWS requires "*".
        self.assertEqual(self.statements[2],
                         '{ Effect = "Allow", Action = ["ecr:GetAuthorizationToken"], Resource = "*" }')
        self.assertEqual(self.policy.count('"*"'), 1)

    def test_pulls_only_from_the_workload_repositories(self):
        pull = self.statements[3]
        self.assertIn('Action = ["' + '", "'.join(PULL_ACTIONS) + '"]', pull)
        self.assertTrue(pull.endswith("Resource = local.automation_repository_arns }"), pull)
        # The same repository list the backend deploy role's ECR statement uses.
        self.assertIn("automation_repository_arns = [for name in keys(local.runtime_workloads) : "
                      "aws_ecr_repository.workload[name].arn]", self.text)


if __name__ == "__main__":
    unittest.main()

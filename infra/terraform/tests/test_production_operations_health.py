"""Pins the source side of the operations-health change (monitoring plan,
owner 3 December 2026).

tests/operations-health-alarms.tftest.hcl and
tests/operations-health-production.tftest.hcl check the rendered plan. This
checks what a plan cannot show: production.tfvars (the Sentry list and the
Cloudflare tags), that the duplicate notification queue alarm stays deleted,
that the sweep names match the services' monitors, and that the handover
names every resource the owner has to act on.
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
PRODUCTION = ROOT / "environments" / "production.tfvars"
HANDOVER = ROOT.parent / "DEVOPS_HANDOVER.md"

SWEEPS = [
    "consultation-draft-sweep",
    "appointment-reminder-sweep",
    "outreach-retention-sweep",
    "patient-lifecycle-sweep",
    "verification-quota-prune",
]


def assignment_block(text, name):
    """The body of `name = { ... }` in a tfvars file."""
    match = re.search(r"(?m)^" + re.escape(name) + r"\s*=\s*\{\n(.*?)\n\}", text, re.S)
    if not match:
        raise AssertionError(f"{name} not found")
    return match.group(1)


class ProductionSettings(unittest.TestCase):
    def setUp(self):
        self.text = PRODUCTION.read_text()

    def test_only_event_dispatcher_leaves_sentry(self):
        keys = re.findall(r"(?m)^\s*([a-z-]+)\s*=", assignment_block(self.text, "sentry_dsns"))
        self.assertNotIn("event-dispatcher", keys)
        # ocr-worker keeps STARTUP_FAILED, WORKER_INTERNAL_ERROR and loop-error
        # reports until an owner decision after its alarms are proven.
        self.assertIn("ocr-worker", keys)
        self.assertEqual(sorted(keys), sorted([
            "ehr-api", "identity-api", "lab-api", "notification-api", "notification-worker",
            "ocr-api", "ocr-worker", "outreach-api", "pharmacy-api", "support-api",
        ]))

    def test_cloudflare_tags_only(self):
        for name in ["cloudflare_account_tag", "cloudflare_web_analytics_site_tag"]:
            match = re.search(r'(?m)^' + name + r'\s*=\s*"([^"]*)"', self.text)
            self.assertIsNotNone(match, name)
            self.assertRegex(match.group(1), r"^([0-9a-f]{32})?$")
        # The token lives in Secrets Manager, never in a tfvars file.
        for path in (ROOT / "environments").glob("*.tfvars*"):
            self.assertNotIn("CLOUDFLARE_ANALYTICS_TOKEN", path.read_text(), path.name)
            self.assertNotRegex(path.read_text(), r"(?im)^\s*cloudflare_analytics_token\s*=", path.name)


class Source(unittest.TestCase):
    def test_duplicate_queue_alarm_is_gone(self):
        application = "".join(p.read_text() for p in (ROOT / "modules" / "application").glob("*.tf"))
        self.assertNotIn('"notification_queue_age"', application)
        self.assertIn('resource "aws_cloudwatch_metric_alarm" "notification_backlog_age"',
                      (ROOT / "modules" / "operations" / "runtime.tf").read_text())

    def test_sweep_names(self):
        main = (ROOT / "main.tf").read_text()
        block = main[main.index("sweep_definitions = {"):]
        block = block[:block.index("\n  }\n")]
        self.assertEqual(re.findall(r"(?m)^\s*([a-z-]+)\s*=\s*\{ service", block), SWEEPS)

    def test_whole_secret_value(self):
        workloads = (ROOT / "modules" / "application" / "workloads.tf").read_text()
        migration = (ROOT / "modules" / "application" / "ecs-migration.tf").read_text()
        self.assertIn('valueFrom = spec.key == "" ? spec.arn : "${spec.arn}:${spec.key}::"', workloads)
        # Both task definitions (the retired cluster's and hid-production's)
        # render their secrets from the same bindings.
        self.assertIn("secrets = local.workload_secret_bindings[each.key]", workloads)
        self.assertIn("secrets = local.workload_secret_bindings[each.key]", migration)
        self.assertNotIn("valueFrom = \"${spec.arn}:${spec.key}::\"", workloads + migration)
        status = (ROOT / "modules" / "application" / "ops_status.tf").read_text()
        self.assertIn('{ name = "CLOUDFLARE_ANALYTICS_TOKEN", arn = aws_secretsmanager_secret.cloudflare_analytics[0].arn, key = "" }', status)
        # Terraform never holds the token.
        self.assertNotIn("aws_secretsmanager_secret_version", status)

    def test_findings_report_bucket_is_kept(self):
        reports = (ROOT / "modules" / "application" / "rescan_reports.tf").read_text()
        bucket = reports[reports.index('resource "aws_s3_bucket" "rescan_reports"'):]
        bucket = bucket[:bucket.index("\n}\n")]
        self.assertIn("lifecycle { prevent_destroy = true }", bucket)
        self.assertIn("force_destroy = false", bucket)
        # Same gate as release-receipts-read, so the release key exists.
        self.assertIn("rescan_reports_enabled  = local.operations_health_enabled && local.automation_enabled", reports)
        # The writer gets no read: no Get, List or Decrypt anywhere in its policy.
        writer = reports[reports.index('resource "aws_iam_role_policy" "rescan_report_writer"'):]
        writer = writer[:writer.index("\n}\n")]
        self.assertNotRegex(writer, r"s3:Get|s3:List|kms:Decrypt")

    def test_rescan_value_left_to_the_job(self):
        status = (ROOT / "modules" / "application" / "ops_status.tf").read_text()
        parameter = status[status.index('resource "aws_ssm_parameter" "rescan_status"'):]
        parameter = parameter[:parameter.index("\n}\n")]
        self.assertIn("ignore_changes = [value]", parameter)
        self.assertIn('type        = "String"', parameter)


class Handover(unittest.TestCase):
    def test_names_the_owner_needs(self):
        text = HANDOVER.read_text()
        section = text[text.index("### Operations health"):text.index("## 5. Build flow")]
        for name in [
            "/hid/production/ops/daily-image-rescan",
            "hid-production-rescan-status-writer",
            "RESCAN_STATUS_ROLE_ARN",
            "/hid/production/cloudflare-analytics-read",
            "CLOUDFLARE_ACCOUNT_TAG",
            "CLOUDFLARE_WEB_ANALYTICS_SITE_TAG",
            "CLOUDFLARE_ANALYTICS_TOKEN",
            "hid-staging-daily-image-rescan-missed",
            "hid-staging-notification-queue-age",
            *SWEEPS,
        ]:
            self.assertIn(name, section)

    def test_writer_trust_follows_the_live_subject_and_fails_closed(self):
        # The writer role's sub uses the same immutable-ID prefix as the build
        # role that production image builds assume today.
        builds = (ROOT.parent / "github-builds" / "main.tf").read_text()
        automation = (ROOT / "modules" / "application" / "deployment_automation.tf").read_text()
        prefix = re.search(r'oidc_prefix = "([^"]+)"', builds).group(1)
        self.assertIn(f'backend  = "{prefix}"', automation)
        status = (ROOT / "modules" / "application" / "ops_status.tf").read_text()
        trust = status[status.index('resource "aws_iam_role" "rescan_status_writer"'):]
        trust = trust[:trust.index("\n}\n")]
        self.assertIn("StringEquals", trust)
        self.assertNotIn("IfExists", trust)
        self.assertNotIn("StringLike", trust)
        self.assertIn("${local.github_subject_prefixes.backend}:ref:refs/heads/", trust)
        text = HANDOVER.read_text()
        section = text[text.index("### Operations health"):text.index("## 5. Build flow")]
        for phrase in ["Writer role trust", "token.actions.githubusercontent.com:ref",
                       "job_workflow_ref", "fails closed", "workflow_dispatch",
                       "StringEqualsIfExists"]:
            self.assertIn(phrase, section)

    def test_findings_report_is_a_separate_apply(self):
        text = HANDOVER.read_text()
        section = text[text.index("### Operations health"):text.index("## 5. Build flow")]
        for name in [
            "hid-production-rescan-reports-659225405023-eu-west-1",
            "rescan-report-write",
            "rescan-findings-read",
            "reports/latest.json",
            "RESCAN_REPORT_BUCKET",
            "RELEASE_KMS_KEY_ARN",
            "DenyReadToWriters",
        ]:
            self.assertIn(name, section)
        order = section[section.index("#### Order and checks"):]
        # Apply 3 follows the rescan step and leaves apply 1 and 2 as they were.
        self.assertLess(order.index("4. Apply 2"), order.index("6. Apply 3"))
        self.assertLess(order.index("5. Rescan"), order.index("6. Apply 3"))
        self.assertLess(order.index("6. Apply 3"), order.index("7. Visits"))
        step = order[order.index("6. Apply 3"):order.index("7. Visits")]
        self.assertIn("Expected plan (apply 3)", step)
        self.assertIn("gh variable set RESCAN_REPORT_BUCKET", step)
        self.assertIn("Rollback (apply 3)", step)
        self.assertIn("gh variable delete RESCAN_REPORT_BUCKET", step)
        plan = section[section.index("#### Expected plan (apply 1)"):section.index("#### Order and checks")]
        self.assertNotIn("rescan_reports", plan)
        # #405 is already in apply 1; dev is never applied for it.
        self.assertIn("#405", step)
        self.assertIn("module.data.aws_s3_bucket_policy.documents[0]", step)
        self.assertIn("Do not apply dev for it", step)
        # Applies 1 and 2 are commits named by hash, and the older ones that
        # would undo the sign-up capacity are ruled out.
        first = order[order.index("1. Apply 1"):order.index("2. Prove delivery")]
        self.assertRegex(first, r"head of `feature/ops-apply1-on-dev`,\n   `[0-9a-f]{40}`")
        older = first[first.index("Never plan these"):]
        for commit in ["36dcabd118e3c3911ccb8477dd13f09e3a0cb0b3", "8ca1e30496b2c3721937abdf7966493f68b1b35f",
                       "f5c26f2f3aec3eb3bb4608131a5cf39d9195b5ae", "4c21c9e5", "9128f084"]:
            self.assertIn(commit, older)
        second = order[order.index("4. Apply 2"):order.index("5. Rescan")]
        self.assertRegex(second, r"`[0-9a-f]{40}`, whose parent is apply 1")
        self.assertIn("keep the commit \"Production: keep the sign-up capacity", section)

    def test_rollback_after_apply_3_is_not_a_plain_revert(self):
        text = HANDOVER.read_text()
        section = text[text.index("### Operations health"):text.index("## 5. Build flow")]
        rollback = section[section.index("Rollback after apply 3"):]
        self.assertIn("a plain revert of this branch no longer works", rollback)
        self.assertNotIn("leave its commit\nin place when reverting the others", section)
        # Removing everything: stop the writes, empty the bucket, then revert all.
        stop = rollback.index("`RESCAN_REPORT_BUCKET` and `RESCAN_STATUS_ROLE_ARN`")
        empty = rollback.index("Empty `hid-production-rescan-reports-659225405023-eu-west-1`")
        revert = rollback.index("Then revert this branch's commits on dev, apply 3 included")
        self.assertLess(stop, empty)
        self.assertLess(empty, revert)

    def test_sentry_removal_waits_for_delivery_proof(self):
        text = HANDOVER.read_text()
        section = text[text.index("### Operations health"):text.index("## 5. Build flow")]
        order = section[section.index("#### Order and checks"):]
        proof = order.index("hid-production-gateway-running-tasks")
        self.assertLess(order.index("hid-staging-abnormalities"), order.index("4. Apply 2"))
        self.assertLess(proof, order.index("4. Apply 2"))
        self.assertIn("hid-staging-service-task-stopped", order[:order.index("4. Apply 2")])
        self.assertIn("Successfully executed action", order[:order.index("4. Apply 2")])
        self.assertIn("#372", section)
        # Apply 1 changes no setting and no scaling. Task definitions change only
        # to record a release that ran since the last apply.
        plan = section[section.index("#### Expected plan (apply 1)"):section.index("#### Order and checks")]
        self.assertIn("**No `aws_appautoscaling_target` change.**", plan)
        self.assertIn("this apply changes no setting", plan)
        self.assertNotIn("SENTRY_DSN", plan)
        # ocr-worker leaves Sentry only after an alarm exists for each capture.
        step = order[order.index("4. Apply 2"):order.index("5. Rescan")]
        for alarm in ["hid-staging-ocr-worker-startup-failed", "hid-staging-ocr-worker-loop-errors",
                      "hid-staging-ocr-worker-internal-errors"]:
            self.assertIn(alarm, step)


if __name__ == "__main__":
    unittest.main()

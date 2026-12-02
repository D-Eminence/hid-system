"""Pins the Sentry HTTPS egress rule of event-dispatcher and ocr-worker.

Neither worker calls the internal load balancer, so the general provider_https
rule does not cover them, and without a rule of their own their Sentry events
are dropped at the security group. tests/sentry-egress.tftest.hcl checks the
planned rules; this checks the source, so the rule stays 443 only, is created
only for a worker with a Sentry DSN (or ocr-worker holding the Claude key), and
ocr-worker's existing Claude API rule is moved
into it (kept in state) instead of being destroyed and created again beside an
identical rule, which AWS refuses.
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "modules" / "application" / "platform.tf"
HANDOVER = ROOT.parent / "DEVOPS_HANDOVER.md"


def block(text, header):
    """The text of one top-level block, from its header to its closing brace."""
    start = text.index(header)
    end = text.index("\n}\n", start)
    return text[start:end + 2]


def one_line(text):
    return re.sub(r"\s+", " ", text)


class SentryEgressTests(unittest.TestCase):
    def setUp(self):
        self.text = SOURCE.read_text()
        self.rule = block(self.text, 'resource "aws_vpc_security_group_egress_rule" "sentry_https" {')
        self.claude = block(self.text, 'resource "aws_vpc_security_group_egress_rule" "ocr_worker_anthropic_https" {')

    def local_block(self):
        return one_line(block(self.text, "locals {\n  # Backend workers that are not internal load balancer callers"))

    def test_only_the_two_workers_get_the_rule(self):
        local = self.local_block()
        self.assertIn('for name in ["event-dispatcher", "ocr-worker"] : name', local)
        self.assertIn("!contains(keys(local.internal_lb_callers), name)", local)
        self.assertIn("for name, workload in local.runtime_workloads : name => workload", local)
        self.assertIn("for_each = local.worker_https_workloads\n", self.rule)

    def test_no_rule_without_a_dsn_or_the_claude_key(self):
        # No DSN means no Sentry destination, so no new internet egress
        # (staging has no DSNs). ocr-worker keeps 443 only for the Claude key.
        local = self.local_block()
        self.assertIn('contains(local.worker_https_candidates, name) && lookup(var.sentry_dsns, name, "") != ""', local)
        self.assertIn("contains(keys(local.sentry_https_workloads), name) || "
                      "(local.anthropic_enabled && contains(local.anthropic_key_workloads, name))", local)
        for switch in ("enable_ai", "ocr_ai"):
            self.assertNotIn(switch, self.rule)

    def test_rule_is_https_only(self):
        self.assertIn('cidr_ipv4         = "0.0.0.0/0"', self.rule)
        self.assertIn('ip_protocol       = "tcp"', self.rule)
        self.assertIn("from_port         = 443", self.rule)
        self.assertIn("to_port           = 443", self.rule)
        self.assertEqual(len(re.findall(r"_port\s*=", self.rule)), 2)
        self.assertNotIn("cidr_ipv6", self.rule)
        self.assertNotIn('"-1"', self.rule)

    def test_why_any_address_is_documented(self):
        above = self.text[:self.text.index('resource "aws_vpc_security_group_egress_rule" "sentry_https"')]
        comment = one_line(" ".join(line.lstrip("# ") for line in above.splitlines()[-10:] if line.startswith("#")))
        self.assertIn("Sentry publishes no fixed or stable IP ranges", comment)
        self.assertIn("security groups cannot name a host", comment)

    def test_claude_rule_moves_into_the_sentry_rule(self):
        moved = one_line(block(self.text, "moved {\n  from = aws_vpc_security_group_egress_rule.ocr_worker_anthropic_https"))
        self.assertIn('from = aws_vpc_security_group_egress_rule.ocr_worker_anthropic_https["ocr-worker"]', moved)
        self.assertIn('to = aws_vpc_security_group_egress_rule.sentry_https["ocr-worker"]', moved)

    def test_claude_rule_never_duplicates_the_sentry_rule(self):
        # Two identical rules in one security group are refused by AWS, and the
        # moved block's source must never be declared again.
        self.assertIn("!contains(local.worker_https_candidates, name)", one_line(self.claude))
        self.assertIn("!contains(keys(local.internal_lb_callers), name)", one_line(self.claude))

    def test_handover_states_the_expected_plan(self):
        handover = one_line(HANDOVER.read_text())
        self.assertIn("### Sentry egress for event-dispatcher and ocr-worker", HANDOVER.read_text())
        self.assertIn('module.application.aws_vpc_security_group_egress_rule.sentry_https["event-dispatcher"]', handover)
        self.assertIn('has moved to module.application.aws_vpc_security_group_egress_rule.sentry_https["ocr-worker"]',
                      handover)
        self.assertIn("Staging, which has no Sentry DSNs, plans no change", handover)


if __name__ == "__main__":
    unittest.main()

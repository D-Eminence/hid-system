"""Feeds the services' exact log lines through the operations-health metric
filter patterns (modules/operations/ops_health.tf).

A metric filter that matches a line no service writes never counts anything,
and its alarm never fires. The lines below are copied verbatim from the
writers' own tests in the backend: @hid/server-telemetry
test/ops-log.spec.ts (hid.abnormality, hid.sweep.*, hid.server_problem) and
notification-api server-error-reporting.filter.spec.ts. They are written with
process.stderr.write (awslogs ships stderr to the same log group), one JSON
object per log event, not through the Nest logger. event-dispatcher and ocr-worker write
{"timestamp":...,"level":...,"event":...,...} with JSON.stringify (ocr-worker's
startup failure and errors go to stderr, which awslogs also ships).

The evaluator handles only the CloudWatch JSON filter syntax these patterns
use: `$.field = "string"`, `$.field = number`, `$.field >= number` and the
like, joined by `&&` or `||` (no parentheses). It fails on anything else, so
a new pattern needs a matching line here before it can pass.
"""
from pathlib import Path
import json
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
OPS_HEALTH = ROOT / "modules" / "operations" / "ops_health.tf"
ERROR_ALERTS = ROOT / "modules" / "operations" / "error_alerts.tf"

CONDITION = re.compile(r'^\$\.([A-Za-z_][A-Za-z0-9_.]*)\s*(=|!=|>=|<=|>|<)\s*(?:"([^"]*)"|(-?\d+(?:\.\d+)?))$')


def filter_pattern(resource, source=OPS_HEALTH):
    """The decoded pattern of aws_cloudwatch_log_metric_filter.<resource>."""
    text = source.read_text()
    match = re.search(
        r'resource "aws_cloudwatch_log_metric_filter" "' + re.escape(resource) + r'" \{.*?\n  pattern\s*=\s*"((?:[^"\\]|\\.)*)"',
        text, re.S)
    if not match:
        raise AssertionError(f"metric filter {resource} not found")
    return json.loads(f'"{match.group(1)}"')


def field(event, path):
    value = event
    for part in path.split("."):
        if not isinstance(value, dict) or part not in value:
            return None
        value = value[part]
    return value


def holds(event, condition):
    match = CONDITION.match(condition.strip())
    if not match:
        raise AssertionError(f"unsupported condition: {condition!r}")
    path, operator, text, number = match.groups()
    value = field(event, path)
    if text is not None:
        if operator not in ("=", "!="):
            raise AssertionError(f"unsupported string comparison: {condition!r}")
        equal = isinstance(value, str) and value == text
        return equal if operator == "=" else not equal
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return False
    limit = float(number)
    return {
        "=": value == limit, "!=": value != limit, ">=": value >= limit,
        "<=": value <= limit, ">": value > limit, "<": value < limit,
    }[operator]


def matches(pattern, line):
    """True when CloudWatch would count `line` under the JSON `pattern`."""
    body = pattern.strip()
    if not (body.startswith("{") and body.endswith("}")):
        raise AssertionError(f"not a JSON filter pattern: {pattern!r}")
    body = body[1:-1]
    if "(" in body or ("&&" in body and "||" in body):
        raise AssertionError(f"unsupported pattern: {pattern!r}")
    try:
        event = json.loads(line)
    except ValueError:
        return False
    if not isinstance(event, dict):
        return False
    if "||" in body:
        return any(holds(event, part) for part in body.split("||"))
    return all(holds(event, part) for part in body.split("&&"))


# A Nest logger line on the same stream: never JSON with an event field.
NEST_ERROR_LINE = ("[Nest] 1  - 12/03/2026, 10:00:00 AM   ERROR [ProblemDetailsFilter] "
                   "Object(5) {\"message\":\"Request failed before a safe response could be produced\",\"status\":500}")


class ServerProblemFilter(unittest.TestCase):
    def setUp(self):
        self.pattern = filter_pattern("server_problems")

    def test_counts_every_line_the_writer_emits(self):
        for line in [
            '{"event":"hid.server_problem","status":503,"code":"PLATFORM_CONTROL_UNAVAILABLE"}',
            '{"event":"hid.server_problem","status":500,"code":"INTERNAL_ERROR"}',
            '{"event":"hid.server_problem","status":502,"code":"NOVU_PROVIDER_FAILED"}',
            # support-api failure-reporting.mjs, for each chat message it answers 503.
            '{"event":"hid.server_problem","status":503,"code":"SUPPORT_BOT_UNAVAILABLE"}',
            '{"event":"hid.server_problem","status":503,"code":"UNCODED_SERVER_PROBLEM"}',
            '{"event":"hid.server_problem","status":500,"code":"UNCODED_SERVER_PROBLEM"}',
        ]:
            self.assertTrue(matches(self.pattern, line), line)

    def test_ignores_other_lines(self):
        for line in [
            NEST_ERROR_LINE,
            '{"event":"hid.server_problem","status":404,"code":"NOT_FOUND"}',
            '{"event":"hid.server_problem","status":"500","code":"INTERNAL_ERROR"}',
            '{"event":"hid.abnormality","code":"OTP_SEND_FAILED"}',
            '{"message":"Request failed before a safe response could be produced","status":500,"code":"INTERNAL_ERROR"}',
        ]:
            self.assertFalse(matches(self.pattern, line), line)

    def test_event_name_is_the_writers(self):
        # SERVER_PROBLEM_EVENT in @hid/server-telemetry src/ops-log.ts.
        self.assertIn('$.event = "hid.server_problem"', self.pattern)


class OpsLogFilters(unittest.TestCase):
    def test_abnormality(self):
        pattern = filter_pattern("abnormalities")
        self.assertTrue(matches(pattern, '{"event":"hid.abnormality","code":"OTP_SEND_FAILED"}'))
        self.assertTrue(matches(pattern, '{"event":"hid.abnormality","code":"RECORD_ACCESS_NOTICE_FAILED","sqlstate":"57P01"}'))
        self.assertFalse(matches(pattern, '{"event":"hid.sweep.failed","sweep":"patient-lifecycle-sweep"}'))

    def test_abnormality_by_code(self):
        # The breakdown metric counts the same lines, by the writer's code field.
        pattern = filter_pattern("abnormalities_by_code")
        self.assertEqual(pattern, filter_pattern("abnormalities"))
        text = OPS_HEALTH.read_text()
        block = text[text.index('resource "aws_cloudwatch_log_metric_filter" "abnormalities_by_code"'):]
        block = block[:block.index("\n}\n")]
        self.assertIn('name       = "AbnormalitiesByCode"', block)
        self.assertIn('dimensions = { Code = "$.code" }', block)
        line = '{"event":"hid.abnormality","code":"OTP_SEND_FAILED"}'
        self.assertTrue(matches(pattern, line))
        self.assertEqual(field(json.loads(line), "code"), "OTP_SEND_FAILED")

    def test_sweeps(self):
        completed = filter_pattern("sweep_completed")
        failed = filter_pattern("sweep_failed")
        heartbeat = '{"event":"hid.sweep.completed","sweep":"consultation-draft-sweep"}'
        failure = ('{"event":"hid.sweep.failed","sweep":"verification-quota-prune",'
                   '"step":"prune_verification_quotas","code":"SWEEP_STEP_FAILED"}')
        self.assertTrue(matches(completed, heartbeat))
        self.assertFalse(matches(completed, failure))
        self.assertTrue(matches(failed, failure))
        self.assertFalse(matches(failed, heartbeat))


class WorkerFilters(unittest.TestCase):
    def test_event_dispatcher(self):
        terminal = filter_pattern("event_failed_terminal")
        loop = filter_pattern("event_loop_errors")
        persistence = filter_pattern("event_persistence_failures")
        prefix = '{"timestamp":"2026-12-03T10:00:00.000Z","level":"error",'
        self.assertTrue(matches(terminal, prefix + '"event":"event_dispatcher.failed_terminal","code":"X"}'))
        self.assertFalse(matches(terminal, prefix + '"event":"event_dispatcher.retry_scheduled","code":"X"}'))
        self.assertTrue(matches(loop, prefix + '"event":"event_dispatcher.loop_error","workerIndex":0}'))
        self.assertTrue(matches(persistence, prefix + '"event":"event_dispatcher.delivery_state_persistence_failed"}'))
        self.assertTrue(matches(persistence, prefix + '"event":"event_dispatcher.failure_state_persistence_failed"}'))

    def test_ocr_internal_error(self):
        pattern = filter_pattern("ocr_internal_errors")
        prefix = '{"timestamp":"2026-12-03T10:00:00.000Z","level":"warn","event":"ocr.job.failed",'
        self.assertTrue(matches(pattern, prefix + '"code":"WORKER_INTERNAL_ERROR"}'))
        self.assertFalse(matches(pattern, prefix + '"code":"DOCUMENT_UNREADABLE"}'))

    def test_ocr_startup_failed(self):
        # ocr-worker src/main.ts: process.stderr.write(JSON.stringify({ timestamp,
        # level: 'error', event: 'ocr.worker.startup_failed', code, acceptingClaims: false })).
        pattern = filter_pattern("ocr_startup_failures")
        prefix = '{"timestamp":"2026-12-03T10:00:00.000Z","level":"error","event":"ocr.worker.startup_failed",'
        self.assertTrue(matches(pattern, prefix + '"code":"STARTUP_FAILED","acceptingClaims":false}'))
        self.assertTrue(matches(pattern, prefix + '"code":"INVALID_CONFIGURATION","acceptingClaims":false}'))
        self.assertFalse(matches(pattern, '{"timestamp":"2026-12-03T10:00:00.000Z","level":"info",'
                                          '"event":"ocr.worker.ready","provider":"textract"}'))

    def test_ocr_loop_error(self):
        # ocr-worker src/worker.ts: this.log('error', 'ocr.worker.loop_error',
        # { workerIndex, code, consecutiveErrors }). The filter is error_alerts.tf's;
        # ops_health.tf adds a low-rate alarm on its metric.
        pattern = filter_pattern("ocr_worker_errors", ERROR_ALERTS)
        prefix = '{"timestamp":"2026-12-03T10:00:00.000Z","level":"error",'
        self.assertTrue(matches(pattern, prefix + '"event":"ocr.worker.loop_error","workerIndex":0,"code":"UNKNOWN","consecutiveErrors":1}'))
        self.assertFalse(matches(pattern, prefix + '"event":"ocr.source_deletion.failed","stage":"round","code":"UNKNOWN"}'))
        alarms = OPS_HEALTH.read_text()
        low_rate = alarms[alarms.index('resource "aws_cloudwatch_metric_alarm" "ocr_loop_errors_low_rate"'):]
        self.assertIn("aws_cloudwatch_log_metric_filter.ocr_worker_errors[0].metric_transformation[0].name",
                      low_rate[:low_rate.index("\n}\n")])


if __name__ == "__main__":
    unittest.main()

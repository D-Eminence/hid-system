# Operations health (owner-approved monitoring plan, 3 December 2026).
#
# Problems that are not crashes are no longer sent to Sentry. Each one is a
# fixed JSON log line that carries no patient data (codes and counts only), a
# metric filter and an alarm on the alerts topic, and the admin System health
# page reads the same alarms and metrics. Every alarm is named
# "${var.name_prefix}-*", so the existing topic and key statements admit it.
# The EventBridge rules and the RDS event subscription publish as other AWS
# services, so each has its own topic and key statement in main.tf, scoped to
# its own source ARN.
#
# Log lines the services write (one JSON object per line, on stderr, which
# awslogs ships to the same log group as stdout):
#   {"event":"hid.abnormality","code":"<CODE>","sqlstate":"<optional>"}
#   {"event":"hid.sweep.completed","sweep":"<name>"}
#   {"event":"hid.sweep.failed","sweep":"<name>","step":"<step>","code":"<CODE>","sqlstate":"<optional>"}
#   {"event":"hid.server_problem","status":<5xx>,"code":"<CODE>"}  (reported 5xx only:
#     never a deliberate "switched off" 503 such as PLATFORM_MAINTENANCE or *_DISABLED)
# The backend writes these with @hid/server-telemetry ops-log.ts
# (reportAbnormality, reportSweepCompleted, reportSweepFailed,
# reportServerProblemLine), straight to stderr and not through the Nest
# logger, so each is one bare JSON object per log event. The deliberate-503
# exclusion is the writer's (isDeliberateUnavailable): the filter counts every
# line it writes. tests/test_operations_log_patterns.py feeds the writer's
# exact lines through these patterns.
# and, already today, event_dispatcher.* and ocr.job.failed.

locals {
  ops_metric_namespace    = "HID/${var.environment}/Ops"
  events_metric_namespace = "HID/${var.environment}/Events"

  # The rescan job publishes its heartbeat itself (no log group); the namespace
  # is fixed because its IAM grant is limited to it.
  rescan_metric_namespace = "HID/Ops"
  rescan_metric_name      = "DailyImageRescanCompleted"

  # The gateway is nginx and writes no application lines.
  abnormality_log_groups = { for name, group in var.service_log_groups : name => group if name != "gateway" }

  # Services that write hid.server_problem: the six ProblemDetails filters,
  # notification-api's ServerErrorReportingFilter and support-api's
  # failure-reporting.mjs (each chat message it answers 503).
  problem_services   = ["identity-api", "ehr-api", "lab-api", "pharmacy-api", "ocr-api", "outreach-api", "notification-api", "support-api"]
  problem_log_groups = { for name, group in var.service_log_groups : name => group if contains(local.problem_services, name) }

  # One sweep filter per log group that carries at least one monitored sweep.
  sweep_log_groups = {
    for service in distinct([for sweep in values(var.sweep_heartbeats) : sweep.service]) :
    service => var.service_log_groups[service] if contains(keys(var.service_log_groups), service)
  }
  monitored_sweeps = { for name, sweep in var.sweep_heartbeats : name => sweep if contains(keys(local.sweep_log_groups), sweep.service) }

  event_dispatcher_log_group = lookup(var.service_log_groups, "event-dispatcher", null)

  backup_failure_rule_name = "${var.name_prefix}-backup-job-failed"
  backup_failure_rule_arn  = "arn:aws:events:${var.aws_region}:${var.aws_account_id}:rule/${local.backup_failure_rule_name}"
  aws_health_rule_name     = "${var.name_prefix}-aws-health"
  aws_health_rule_arn      = "arn:aws:events:${var.aws_region}:${var.aws_account_id}:rule/${local.aws_health_rule_name}"
  database_events_name     = "${var.name_prefix}-database-events"
  database_events_arn      = "arn:aws:rds:${var.aws_region}:${var.aws_account_id}:es:${local.database_events_name}"
  # RDS publishes an event with the ARN of the resource the event is about as
  # aws:SourceArn (here the DB instance, arn:aws:rds:...:db:<name>), not the
  # subscription's ARN; the RDS User Guide's topic policy example scopes
  # events.rds.amazonaws.com by the db: ARN. The subscription ARN is listed
  # too, so the statement holds either way; both are this account's own.
  database_event_source_arns = compact([var.database_arn, local.database_events_arn])

  notify_database_events = var.notify_database_events && var.enable_database && var.database_identifier != null
  notify_backup_failures = var.notify_backup_failures && var.enable_backup_plan

  # Extra publishers for the topic and key policies, in a fixed order.
  eventbridge_publishers = concat(
    local.notify_backup_failures ? [{ name = "BackupFailure", source_arn = local.backup_failure_rule_arn }] : [],
    var.notify_aws_health ? [{ name = "AwsHealth", source_arn = local.aws_health_rule_arn }] : [],
  )
}

# 1. Abnormalities: handled failures someone should look at (an after-response
# email that was not sent, NOTIFICATION_WORKLOAD_TOKEN_UNAVAILABLE,
# PATIENT_RECIPIENT_LOOKUP_FAILED, a NIN check failure). The alarm reads one
# metric with no code dimension. A second filter on the same lines counts
# AbnormalitiesByCode with dimension Code, which the admin page reads with
# ListMetrics and GetMetricData for its breakdown, so identity-api needs no
# read of the log groups themselves. The codes are fixed constants in the
# writer (anything else is written as INVALID_ABNORMALITY_CODE), so the
# number of Code values, and of metrics, stays small. A filter with
# dimensions cannot have a default value.
resource "aws_cloudwatch_log_metric_filter" "abnormalities" {
  for_each       = local.abnormality_log_groups
  name           = "${var.name_prefix}-${each.key}-abnormalities"
  log_group_name = each.value
  pattern        = "{ $.event = \"hid.abnormality\" }"
  metric_transformation {
    name          = "Abnormalities"
    namespace     = local.ops_metric_namespace
    value         = "1"
    default_value = 0
  }
}

resource "aws_cloudwatch_log_metric_filter" "abnormalities_by_code" {
  for_each       = local.abnormality_log_groups
  name           = "${var.name_prefix}-${each.key}-abnormalities-by-code"
  log_group_name = each.value
  pattern        = "{ $.event = \"hid.abnormality\" }"
  metric_transformation {
    name       = "AbnormalitiesByCode"
    namespace  = local.ops_metric_namespace
    value      = "1"
    dimensions = { Code = "$.code" }
  }
}

resource "aws_cloudwatch_metric_alarm" "abnormalities" {
  count               = length(local.abnormality_log_groups) > 0 ? 1 : 0
  alarm_name          = "${var.name_prefix}-abnormalities"
  alarm_description   = "Three or more handled failures (for example an email that was not sent or a recipient that could not be found) in 5 minutes. The admin System health page shows which codes."
  namespace           = local.ops_metric_namespace
  metric_name         = "Abnormalities"
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# 2. Sweeps: a heartbeat per run, and failures. A sweep that stops running
# (timer lost, every task gone, a hang) logs nothing, so missing data is a
# breach; the window is about three runs, so a deployment does not trip it.
resource "aws_cloudwatch_log_metric_filter" "sweep_completed" {
  for_each       = local.sweep_log_groups
  name           = "${var.name_prefix}-${each.key}-sweep-completed"
  log_group_name = each.value
  pattern        = "{ $.event = \"hid.sweep.completed\" }"
  metric_transformation {
    name       = "SweepCompleted"
    namespace  = local.ops_metric_namespace
    value      = "1"
    dimensions = { Sweep = "$.sweep" }
  }
}

resource "aws_cloudwatch_log_metric_filter" "sweep_failed" {
  for_each       = local.sweep_log_groups
  name           = "${var.name_prefix}-${each.key}-sweep-failed"
  log_group_name = each.value
  pattern        = "{ $.event = \"hid.sweep.failed\" }"
  metric_transformation {
    name       = "SweepFailures"
    namespace  = local.ops_metric_namespace
    value      = "1"
    dimensions = { Sweep = "$.sweep" }
  }
}

resource "aws_cloudwatch_metric_alarm" "sweep_missed" {
  for_each            = local.monitored_sweeps
  alarm_name          = "${var.name_prefix}-${each.key}-missed"
  alarm_description   = "${each.key} (${each.value.service}) has not completed a run in the last ${each.value.period_seconds / 60} minutes. It has stopped or keeps failing; check the service's log group."
  namespace           = local.ops_metric_namespace
  metric_name         = "SweepCompleted"
  dimensions          = { Sweep = each.key }
  statistic           = "Sum"
  period              = each.value.period_seconds
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
  depends_on          = [aws_cloudwatch_log_metric_filter.sweep_completed]
}

resource "aws_cloudwatch_metric_alarm" "sweep_failing" {
  for_each            = local.monitored_sweeps
  alarm_name          = "${var.name_prefix}-${each.key}-failing"
  alarm_description   = "${each.key} (${each.value.service}) failed ${each.value.failure_threshold} or more times in ${each.value.period_seconds / 60} minutes."
  namespace           = local.ops_metric_namespace
  metric_name         = "SweepFailures"
  dimensions          = { Sweep = each.key }
  statistic           = "Sum"
  period              = each.value.period_seconds
  evaluation_periods  = 1
  threshold           = each.value.failure_threshold
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
  depends_on          = [aws_cloudwatch_log_metric_filter.sweep_failed]
}

# 3. Server problems at a low rate. The load balancer alarms need 10 per
# service or 5% of traffic in 5 minutes; a route that fails every few minutes
# stays under both. Three reported 5xx from one service in 15 minutes alarm.
resource "aws_cloudwatch_log_metric_filter" "server_problems" {
  for_each       = local.problem_log_groups
  name           = "${var.name_prefix}-${each.key}-server-problems"
  log_group_name = each.value
  pattern        = "{ $.event = \"hid.server_problem\" && $.status >= 500 }"
  metric_transformation {
    name          = "${each.key}-server-problems"
    namespace     = local.ops_metric_namespace
    value         = "1"
    default_value = 0
  }
}

resource "aws_cloudwatch_metric_alarm" "server_problems" {
  for_each            = local.problem_log_groups
  alarm_name          = "${var.name_prefix}-${each.key}-server-problems"
  alarm_description   = "${each.key} answered 3 or more requests with a server error in 15 minutes (switched-off 503s are not counted). Check its log group for hid.server_problem lines."
  namespace           = local.ops_metric_namespace
  metric_name         = aws_cloudwatch_log_metric_filter.server_problems[each.key].metric_transformation[0].name
  statistic           = "Sum"
  period              = 900
  evaluation_periods  = 1
  threshold           = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# 4. Event delivery. The dispatcher already logs these lines; until now no
# metric read them (its /metrics endpoint is read only by the admin page).
resource "aws_cloudwatch_log_metric_filter" "event_failed_terminal" {
  count          = local.event_dispatcher_log_group == null ? 0 : 1
  name           = "${var.name_prefix}-event-dispatcher-failed-terminal"
  log_group_name = local.event_dispatcher_log_group
  pattern        = "{ $.event = \"event_dispatcher.failed_terminal\" }"
  metric_transformation {
    name          = "DeliveryFailedTerminal"
    namespace     = local.events_metric_namespace
    value         = "1"
    default_value = 0
  }
}

resource "aws_cloudwatch_log_metric_filter" "event_loop_errors" {
  count          = local.event_dispatcher_log_group == null ? 0 : 1
  name           = "${var.name_prefix}-event-dispatcher-loop-errors"
  log_group_name = local.event_dispatcher_log_group
  pattern        = "{ $.event = \"event_dispatcher.loop_error\" }"
  metric_transformation {
    name          = "DispatcherLoopErrors"
    namespace     = local.events_metric_namespace
    value         = "1"
    default_value = 0
  }
}

resource "aws_cloudwatch_log_metric_filter" "event_persistence_failures" {
  count          = local.event_dispatcher_log_group == null ? 0 : 1
  name           = "${var.name_prefix}-event-dispatcher-persistence-failures"
  log_group_name = local.event_dispatcher_log_group
  pattern        = "{ $.event = \"event_dispatcher.delivery_state_persistence_failed\" || $.event = \"event_dispatcher.failure_state_persistence_failed\" }"
  metric_transformation {
    name          = "DispatcherPersistenceFailures"
    namespace     = local.events_metric_namespace
    value         = "1"
    default_value = 0
  }
}

resource "aws_cloudwatch_metric_alarm" "event_failed_terminal" {
  count               = local.event_dispatcher_log_group == null ? 0 : 1
  alarm_name          = "${var.name_prefix}-event-delivery-failed-terminal"
  alarm_description   = "An outbox event gave up after its last retry and will not be delivered. The admin System health page lists the count."
  namespace           = local.events_metric_namespace
  metric_name         = aws_cloudwatch_log_metric_filter.event_failed_terminal[0].metric_transformation[0].name
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "event_loop_errors" {
  count               = local.event_dispatcher_log_group == null ? 0 : 1
  alarm_name          = "${var.name_prefix}-event-dispatcher-loop-errors"
  alarm_description   = "The event dispatcher failed to claim events 3 or more times in 5 minutes (usually the database). Events are not being delivered."
  namespace           = local.events_metric_namespace
  metric_name         = aws_cloudwatch_log_metric_filter.event_loop_errors[0].metric_transformation[0].name
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "event_persistence_failures" {
  count               = local.event_dispatcher_log_group == null ? 0 : 1
  alarm_name          = "${var.name_prefix}-event-dispatcher-persistence-failures"
  alarm_description   = "The event dispatcher could not record a delivery or a failure. The event may be delivered twice or retried late."
  namespace           = local.events_metric_namespace
  metric_name         = aws_cloudwatch_log_metric_filter.event_persistence_failures[0].metric_transformation[0].name
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# 5. OCR: an unexpected exception while reading a document. The worker logs
# ocr.job.failed with code WORKER_INTERNAL_ERROR; the uploader sees the failed
# job, nobody else did.
resource "aws_cloudwatch_log_metric_filter" "ocr_internal_errors" {
  count          = local.ocr_alarms_enabled ? 1 : 0
  name           = "${var.name_prefix}-ocr-worker-internal-errors"
  log_group_name = var.ocr_worker_log_group
  pattern        = "{ $.event = \"ocr.job.failed\" && $.code = \"WORKER_INTERNAL_ERROR\" }"
  metric_transformation {
    name          = "WorkerInternalErrors"
    namespace     = local.ocr_metric_namespace
    value         = "1"
    default_value = 0
  }
}

resource "aws_cloudwatch_metric_alarm" "ocr_internal_errors" {
  count               = local.ocr_alarms_enabled ? 1 : 0
  alarm_name          = "${var.name_prefix}-ocr-worker-internal-errors"
  alarm_description   = "The OCR worker failed a Migrate document with an unexpected error (WORKER_INTERNAL_ERROR)."
  namespace           = local.ocr_metric_namespace
  metric_name         = aws_cloudwatch_log_metric_filter.ocr_internal_errors[0].metric_transformation[0].name
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# 5b. OCR worker crashes that Sentry reports today, as alarms, so ocr-worker
# can leave Sentry later (an owner decision) without losing them:
# - startup: main.ts writes {"event":"ocr.worker.startup_failed","code":...}
#   to stderr when the worker cannot start (STARTUP_FAILED, the Sentry
#   capture, or INVALID_CONFIGURATION). ECS restarts the task, so this
#   repeats until fixed.
# - claim loop: worker.ts writes {"event":"ocr.worker.loop_error",...} for
#   every failed claim (each one a Sentry capture). error_alerts.tf already
#   counts these (metric WorkerLoopErrors) and alarms on 5 in 5 minutes; this
#   alarm on the same metric catches a low rate (3 in 15 minutes), as Sentry
#   would. No second filter.
resource "aws_cloudwatch_log_metric_filter" "ocr_startup_failures" {
  count          = local.ocr_alarms_enabled ? 1 : 0
  name           = "${var.name_prefix}-ocr-worker-startup-failures"
  log_group_name = var.ocr_worker_log_group
  pattern        = "{ $.event = \"ocr.worker.startup_failed\" }"
  metric_transformation {
    name          = "WorkerStartupFailures"
    namespace     = local.ocr_metric_namespace
    value         = "1"
    default_value = 0
  }
}

resource "aws_cloudwatch_metric_alarm" "ocr_startup_failures" {
  count               = local.ocr_alarms_enabled ? 1 : 0
  alarm_name          = "${var.name_prefix}-ocr-worker-startup-failed"
  alarm_description   = "An OCR worker could not start (STARTUP_FAILED: a defect or a dependency at boot; INVALID_CONFIGURATION: a setting). Migrate documents are not being read. Check the ocr-worker log group for ocr.worker.startup_failed."
  namespace           = local.ocr_metric_namespace
  metric_name         = aws_cloudwatch_log_metric_filter.ocr_startup_failures[0].metric_transformation[0].name
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "ocr_loop_errors_low_rate" {
  count               = local.ocr_alarms_enabled ? 1 : 0
  alarm_name          = "${var.name_prefix}-ocr-worker-loop-errors"
  alarm_description   = "The OCR worker failed to pick up jobs 3 or more times in 15 minutes (ocr.worker.loop_error). A steady trickle; ${var.name_prefix}-ocr-worker-errors covers a burst of 5 in 5 minutes."
  namespace           = local.ocr_metric_namespace
  metric_name         = aws_cloudwatch_log_metric_filter.ocr_worker_errors[0].metric_transformation[0].name
  statistic           = "Sum"
  period              = 900
  evaluation_periods  = 1
  threshold           = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# 6. The workload token issuer: every service-to-service call needs a token
# from it, so an error or a throttle is an outage in the making.
resource "aws_cloudwatch_metric_alarm" "workload_issuer" {
  for_each            = var.workload_issuer_function_name == null ? {} : { errors = "Errors", throttles = "Throttles" }
  alarm_name          = "${var.name_prefix}-workload-issuer-${each.key}"
  alarm_description   = "The workload token issuer (${var.workload_issuer_function_name}) had ${lower(each.value)} in the last 5 minutes. Services may not be able to call each other."
  namespace           = "AWS/Lambda"
  metric_name         = each.value
  dimensions          = { FunctionName = var.workload_issuer_function_name }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# 7. Slow answers: the 95th percentile of gateway response time over 3 seconds
# for 15 minutes.
resource "aws_cloudwatch_metric_alarm" "gateway_response_time" {
  count               = contains(keys(var.load_balancer_targets), "gateway") ? 1 : 0
  alarm_name          = "${var.name_prefix}-gateway-response-time-p95"
  alarm_description   = "For 15 minutes, 1 in 20 API requests took longer than 3 seconds. People find the Health ID sites slow now."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "TargetResponseTime"
  extended_statistic  = "p95"
  dimensions          = { LoadBalancer = local.gateway_target.load_balancer, TargetGroup = local.gateway_target.target_group }
  period              = 300
  evaluation_periods  = 3
  datapoints_to_alarm = 3
  threshold           = 3
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# 8. The daily image rescan reports completion itself (GitHub job, role
# hid-production-rescan-status-writer). The job puts DailyImageRescanCompleted
# only for a completed run, status clean or findings; an incomplete run puts
# none. So no completed rescan for 36 hours is a breach, whether the job did
# not run, could not report, or ran but was incomplete.
resource "aws_cloudwatch_metric_alarm" "rescan_missed" {
  count               = var.rescan_heartbeat_enabled ? 1 : 0
  alarm_name          = "${var.name_prefix}-daily-image-rescan-missed"
  alarm_description   = "No completed daily image rescan (status clean or findings) has reported for 36 hours: the rescan did not run, could not report, or every run since was incomplete. The security scan result on the admin page is stale or incomplete."
  namespace           = local.rescan_metric_namespace
  metric_name         = local.rescan_metric_name
  statistic           = "Sum"
  period              = 3600
  evaluation_periods  = 36
  datapoints_to_alarm = 36
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

# 9. AWS events that are not alarms. Each publisher has its own topic and key
# statement in main.tf, scoped to its own source ARN.
resource "aws_db_event_subscription" "database" {
  count            = local.notify_database_events ? 1 : 0
  name             = local.database_events_name
  sns_topic        = aws_sns_topic.alerts.arn
  source_type      = "db-instance"
  source_ids       = [var.database_identifier]
  event_categories = ["availability", "failover", "failure", "low storage", "maintenance", "recovery", "restoration"]
  depends_on       = [aws_sns_topic_policy.alerts, aws_kms_key.alerts]
}

resource "aws_cloudwatch_event_rule" "backup_failed" {
  count       = local.notify_backup_failures ? 1 : 0
  name        = local.backup_failure_rule_name
  description = "A ${var.name_prefix}-backup vault backup job failed or was aborted."
  event_pattern = jsonencode({
    source        = ["aws.backup"]
    "detail-type" = ["Backup Job State Change"]
    detail = {
      state           = ["FAILED", "ABORTED"]
      backupVaultName = ["${var.name_prefix}-backup"]
    }
  })
}

resource "aws_cloudwatch_event_target" "backup_failed" {
  count     = local.notify_backup_failures ? 1 : 0
  rule      = aws_cloudwatch_event_rule.backup_failed[0].name
  target_id = "operations-alerts"
  arn       = aws_sns_topic.alerts.arn

  input_transformer {
    input_paths = {
      state = "$.detail.state"
      vault = "$.detail.backupVaultName"
      time  = "$.time"
    }
    input_template = "\"Health ID ${var.environment}: a database backup job ended <state> in vault <vault>. Time (UTC): <time>. Check AWS Backup jobs; the next nightly copy runs at 02:00 UTC.\""
  }
}

# AWS Health events that concern this account's own resources in this region
# (eventScopeCode ACCOUNT_SPECIFIC), not public service issues that affect
# everyone in the region. AWS delivers global and account-wide notices (no
# region) in us-east-1 only; this rule is in this region and does not see
# them. Those stay in the AWS Health Dashboard and the account's email.
resource "aws_cloudwatch_event_rule" "aws_health" {
  count       = var.notify_aws_health ? 1 : 0
  name        = local.aws_health_rule_name
  description = "AWS Health events specific to this account's resources in ${var.aws_region} (not public events; global notices arrive only in us-east-1)."
  event_pattern = jsonencode({
    source        = ["aws.health"]
    "detail-type" = ["AWS Health Event"]
    detail = {
      eventScopeCode    = ["ACCOUNT_SPECIFIC"]
      eventTypeCategory = ["issue", "scheduledChange", "accountNotification"]
    }
  })
}

resource "aws_cloudwatch_event_target" "aws_health" {
  count     = var.notify_aws_health ? 1 : 0
  rule      = aws_cloudwatch_event_rule.aws_health[0].name
  target_id = "operations-alerts"
  arn       = aws_sns_topic.alerts.arn

  input_transformer {
    input_paths = {
      service  = "$.detail.service"
      type     = "$.detail.eventTypeCode"
      category = "$.detail.eventTypeCategory"
      time     = "$.time"
    }
    input_template = "\"Health ID ${var.environment}: AWS Health reports <category> <type> for <service>. Time (UTC): <time>. Details are in the AWS Health Dashboard.\""
  }
}

output "operations_health" {
  description = "Names the admin System health page and the tests read: metric namespaces, metric names, alarm names by group. No values."
  value = {
    ops_metric_namespace    = local.ops_metric_namespace
    events_metric_namespace = local.events_metric_namespace
    ocr_metric_namespace    = local.ocr_metric_namespace
    rescan_metric           = { namespace = local.rescan_metric_namespace, name = local.rescan_metric_name }
    abnormality_metrics     = { alarm = "Abnormalities", by_code = "AbnormalitiesByCode", dimension = "Code" }
    sweeps                  = { for name, alarm in aws_cloudwatch_metric_alarm.sweep_missed : name => { missed = alarm.alarm_name, failing = aws_cloudwatch_metric_alarm.sweep_failing[name].alarm_name, period_seconds = alarm.period } }
    alarms = concat(
      aws_cloudwatch_metric_alarm.abnormalities[*].alarm_name,
      [for alarm in values(aws_cloudwatch_metric_alarm.sweep_missed) : alarm.alarm_name],
      [for alarm in values(aws_cloudwatch_metric_alarm.sweep_failing) : alarm.alarm_name],
      [for alarm in values(aws_cloudwatch_metric_alarm.server_problems) : alarm.alarm_name],
      aws_cloudwatch_metric_alarm.event_failed_terminal[*].alarm_name,
      aws_cloudwatch_metric_alarm.event_loop_errors[*].alarm_name,
      aws_cloudwatch_metric_alarm.event_persistence_failures[*].alarm_name,
      aws_cloudwatch_metric_alarm.ocr_internal_errors[*].alarm_name,
      aws_cloudwatch_metric_alarm.ocr_startup_failures[*].alarm_name,
      aws_cloudwatch_metric_alarm.ocr_loop_errors_low_rate[*].alarm_name,
      [for alarm in values(aws_cloudwatch_metric_alarm.workload_issuer) : alarm.alarm_name],
      aws_cloudwatch_metric_alarm.gateway_response_time[*].alarm_name,
      aws_cloudwatch_metric_alarm.rescan_missed[*].alarm_name,
    )
    database_event_subscription = try(aws_db_event_subscription.database[0].name, null)
    event_rules                 = concat(aws_cloudwatch_event_rule.backup_failed[*].name, aws_cloudwatch_event_rule.aws_health[*].name)
  }
}

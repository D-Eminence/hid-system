# Operations health alarms (owner-approved monitoring plan, 3 December 2026):
# abnormalities, sweep heartbeats and failures, low-rate server problems,
# event delivery, OCR internal errors, the workload issuer, gateway latency,
# the daily rescan heartbeat, and the RDS, AWS Backup and AWS Health
# publishers with their own topic and key statements. All values synthetic.
mock_provider "aws" {
  mock_resource "aws_sns_topic" {
    override_during = plan
    defaults = {
      arn = "arn:aws:sns:eu-west-1:123456789012:hid-staging-operations-alerts"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

variables {
  name_prefix                = "hid-staging"
  ecs_cluster_name           = "hid-production"
  runtime_services           = { "hid-production-gateway" = 1, "hid-production-identity-api" = 1 }
  environment                = "staging"
  enable_database            = true
  database_arn               = "arn:aws:rds:eu-west-1:123456789012:db:hid-staging-postgres"
  database_identifier        = "hid-staging-postgres"
  database_kms_key_arn       = "arn:aws:kms:eu-west-1:123456789012:key/11111111-1111-1111-1111-111111111111"
  database_connection_budget = 120
  backup_retention_days      = 30
  enable_backup_plan         = true
  alert_email                = "operations@example.invalid"
  aws_account_id             = "123456789012"
  aws_region                 = "eu-west-1"
  load_balancer_targets = {
    gateway      = { load_balancer = "app/public/id", target_group = "targetgroup/gate/id" }
    identity-api = { load_balancer = "app/internal/id", target_group = "targetgroup/identity/id" }
  }
  notification_queue_names = { notification = "hid-staging-notification", dead_letter = "hid-staging-notification-dead-letter" }
  provider_log_groups      = { notification-api = "/hid/staging/notification-api" }
  ocr_worker_log_group     = "/hid/staging/ocr-worker"
  notify_stopped_tasks     = true
  service_log_groups = {
    gateway             = "/hid/staging/gateway"
    identity-api        = "/hid/staging/identity-api"
    ehr-api             = "/hid/staging/ehr-api"
    lab-api             = "/hid/staging/lab-api"
    notification-api    = "/hid/staging/notification-api"
    notification-worker = "/hid/staging/notification-worker"
    event-dispatcher    = "/hid/staging/event-dispatcher"
    ocr-worker          = "/hid/staging/ocr-worker"
  }
  sweep_heartbeats = {
    consultation-draft-sweep   = { service = "ehr-api", period_seconds = 1800, failure_threshold = 2 }
    appointment-reminder-sweep = { service = "ehr-api", period_seconds = 1800, failure_threshold = 2 }
    outreach-retention-sweep   = { service = "identity-api", period_seconds = 10800, failure_threshold = 1 }
    patient-lifecycle-sweep    = { service = "identity-api", period_seconds = 600, failure_threshold = 3 }
    verification-quota-prune   = { service = "identity-api", period_seconds = 10800, failure_threshold = 1 }
    # A sweep whose service has no log group here gets nothing.
    elsewhere-sweep = { service = "pharmacy-api", period_seconds = 600, failure_threshold = 1 }
  }
  workload_issuer_function_name = "hid-staging-workload-issuer"
  notify_database_events        = true
  notify_backup_failures        = true
  notify_aws_health             = true
  rescan_heartbeat_enabled      = true
}

run "abnormalities_are_one_metric" {
  command = plan

  module {
    source = "./modules/operations"
  }

  assert {
    condition = (
      toset(keys(aws_cloudwatch_log_metric_filter.abnormalities)) == toset(["identity-api", "ehr-api", "lab-api", "notification-api", "notification-worker", "event-dispatcher", "ocr-worker"]) &&
      alltrue([for filter in values(aws_cloudwatch_log_metric_filter.abnormalities) :
        filter.pattern == "{ $.event = \"hid.abnormality\" }" &&
        filter.metric_transformation[0].name == "Abnormalities" &&
        filter.metric_transformation[0].namespace == "HID/staging/Ops" &&
        length(coalesce(filter.metric_transformation[0].dimensions, {})) == 0
      ])
    )
    error_message = "Every service but the nginx gateway must count hid.abnormality lines into the one Abnormalities metric, with no code dimension."
  }

  # The admin page's breakdown: the same lines, a second metric with dimension
  # Code, in the same namespace (read with ListMetrics and GetMetricData).
  assert {
    condition = (
      keys(aws_cloudwatch_log_metric_filter.abnormalities_by_code) == keys(aws_cloudwatch_log_metric_filter.abnormalities) &&
      alltrue([for name, filter in aws_cloudwatch_log_metric_filter.abnormalities_by_code :
        filter.name == "hid-staging-${name}-abnormalities-by-code" &&
        filter.log_group_name == aws_cloudwatch_log_metric_filter.abnormalities[name].log_group_name &&
        filter.pattern == aws_cloudwatch_log_metric_filter.abnormalities[name].pattern &&
        filter.metric_transformation[0].name == "AbnormalitiesByCode" &&
        filter.metric_transformation[0].namespace == aws_cloudwatch_log_metric_filter.abnormalities[name].metric_transformation[0].namespace &&
        filter.metric_transformation[0].value == "1" &&
        jsonencode(filter.metric_transformation[0].dimensions) == jsonencode({ Code = "$.code" }) &&
        filter.metric_transformation[0].default_value == null
      ]) &&
      jsonencode(output.operations_health.abnormality_metrics) == jsonencode({ alarm = "Abnormalities", by_code = "AbnormalitiesByCode", dimension = "Code" })
    )
    error_message = "Every abnormality log group must also count AbnormalitiesByCode with dimension Code from $.code, in the Abnormalities namespace."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.abnormalities[0].alarm_name == "hid-staging-abnormalities" &&
      aws_cloudwatch_metric_alarm.abnormalities[0].threshold == 3 &&
      aws_cloudwatch_metric_alarm.abnormalities[0].period == 300 &&
      aws_cloudwatch_metric_alarm.abnormalities[0].comparison_operator == "GreaterThanOrEqualToThreshold" &&
      length(coalesce(aws_cloudwatch_metric_alarm.abnormalities[0].dimensions, {})) == 0
    )
    error_message = "Three or more abnormalities in 5 minutes must alarm, on the metric without dimensions."
  }
}

run "every_sweep_has_a_heartbeat_and_a_failure_alarm" {
  command = plan

  module {
    source = "./modules/operations"
  }

  assert {
    condition = (
      toset(keys(aws_cloudwatch_log_metric_filter.sweep_completed)) == toset(["ehr-api", "identity-api"]) &&
      toset(keys(aws_cloudwatch_log_metric_filter.sweep_failed)) == toset(["ehr-api", "identity-api"]) &&
      aws_cloudwatch_log_metric_filter.sweep_completed["identity-api"].pattern == "{ $.event = \"hid.sweep.completed\" }" &&
      aws_cloudwatch_log_metric_filter.sweep_failed["identity-api"].pattern == "{ $.event = \"hid.sweep.failed\" }" &&
      jsonencode(aws_cloudwatch_log_metric_filter.sweep_completed["ehr-api"].metric_transformation[0].dimensions) == jsonencode({ Sweep = "$.sweep" }) &&
      aws_cloudwatch_log_metric_filter.sweep_failed["ehr-api"].metric_transformation[0].name == "SweepFailures"
    )
    error_message = "Each log group that carries a monitored sweep needs one completed and one failed filter, dimensioned by sweep name."
  }

  assert {
    condition = (
      toset(keys(aws_cloudwatch_metric_alarm.sweep_missed)) == toset(["consultation-draft-sweep", "appointment-reminder-sweep", "outreach-retention-sweep", "patient-lifecycle-sweep", "verification-quota-prune"]) &&
      alltrue([for name, alarm in aws_cloudwatch_metric_alarm.sweep_missed :
        alarm.alarm_name == "hid-staging-${name}-missed" &&
        alarm.metric_name == "SweepCompleted" &&
        jsonencode(alarm.dimensions) == jsonencode({ Sweep = name }) &&
        alarm.treat_missing_data == "breaching" &&
        alarm.comparison_operator == "LessThanThreshold" && alarm.threshold == 1 &&
        alarm.evaluation_periods == 1
      ]) &&
      aws_cloudwatch_metric_alarm.sweep_missed["patient-lifecycle-sweep"].period == 600 &&
      aws_cloudwatch_metric_alarm.sweep_missed["verification-quota-prune"].period == 10800
    )
    error_message = "Each sweep's heartbeat alarm must treat missing data as breaching over its own window."
  }

  assert {
    condition = (
      alltrue([for name, alarm in aws_cloudwatch_metric_alarm.sweep_failing :
        alarm.alarm_name == "hid-staging-${name}-failing" &&
        alarm.metric_name == "SweepFailures" && jsonencode(alarm.dimensions) == jsonencode({ Sweep = name }) &&
        alarm.treat_missing_data == "notBreaching"
      ]) &&
      aws_cloudwatch_metric_alarm.sweep_failing["patient-lifecycle-sweep"].threshold == 3 &&
      aws_cloudwatch_metric_alarm.sweep_failing["outreach-retention-sweep"].threshold == 1 &&
      length(aws_cloudwatch_metric_alarm.sweep_failing) == 5
    )
    error_message = "Each monitored sweep needs a failure alarm with its own threshold."
  }
}

run "low_rate_server_problems_per_api" {
  command = plan

  module {
    source = "./modules/operations"
  }

  assert {
    condition = (
      toset(keys(aws_cloudwatch_log_metric_filter.server_problems)) == toset(["identity-api", "ehr-api", "lab-api", "notification-api"]) &&
      aws_cloudwatch_log_metric_filter.server_problems["ehr-api"].pattern == "{ $.event = \"hid.server_problem\" && $.status >= 500 }" &&
      aws_cloudwatch_log_metric_filter.server_problems["ehr-api"].log_group_name == "/hid/staging/ehr-api" &&
      aws_cloudwatch_metric_alarm.server_problems["ehr-api"].alarm_name == "hid-staging-ehr-api-server-problems" &&
      aws_cloudwatch_metric_alarm.server_problems["ehr-api"].metric_name == "ehr-api-server-problems" &&
      aws_cloudwatch_metric_alarm.server_problems["ehr-api"].threshold == 3 &&
      aws_cloudwatch_metric_alarm.server_problems["ehr-api"].period == 900
    )
    error_message = "Each service that writes hid.server_problem must alarm on 3 reported server problems in 15 minutes."
  }
}

run "event_delivery_ocr_issuer_latency_and_rescan" {
  command = plan

  module {
    source = "./modules/operations"
  }

  assert {
    condition = (
      aws_cloudwatch_log_metric_filter.event_failed_terminal[0].log_group_name == "/hid/staging/event-dispatcher" &&
      aws_cloudwatch_log_metric_filter.event_failed_terminal[0].pattern == "{ $.event = \"event_dispatcher.failed_terminal\" }" &&
      aws_cloudwatch_log_metric_filter.event_loop_errors[0].pattern == "{ $.event = \"event_dispatcher.loop_error\" }" &&
      aws_cloudwatch_log_metric_filter.event_persistence_failures[0].pattern == "{ $.event = \"event_dispatcher.delivery_state_persistence_failed\" || $.event = \"event_dispatcher.failure_state_persistence_failed\" }" &&
      aws_cloudwatch_metric_alarm.event_failed_terminal[0].alarm_name == "hid-staging-event-delivery-failed-terminal" &&
      aws_cloudwatch_metric_alarm.event_failed_terminal[0].threshold == 1 &&
      aws_cloudwatch_metric_alarm.event_loop_errors[0].alarm_name == "hid-staging-event-dispatcher-loop-errors" &&
      aws_cloudwatch_metric_alarm.event_persistence_failures[0].alarm_name == "hid-staging-event-dispatcher-persistence-failures"
    )
    error_message = "Terminal delivery failures, loop errors and persistence failures of the event dispatcher must each alarm."
  }

  assert {
    condition = (
      aws_cloudwatch_log_metric_filter.ocr_internal_errors[0].log_group_name == "/hid/staging/ocr-worker" &&
      aws_cloudwatch_log_metric_filter.ocr_internal_errors[0].pattern == "{ $.event = \"ocr.job.failed\" && $.code = \"WORKER_INTERNAL_ERROR\" }" &&
      aws_cloudwatch_metric_alarm.ocr_internal_errors[0].alarm_name == "hid-staging-ocr-worker-internal-errors" &&
      aws_cloudwatch_metric_alarm.ocr_internal_errors[0].threshold == 1
    )
    error_message = "One unexpected OCR job failure (WORKER_INTERNAL_ERROR) must alarm."
  }

  # ocr-worker's other Sentry captures, as alarms: a failed start, and a low
  # rate of claim-loop errors on error_alerts.tf's WorkerLoopErrors metric.
  assert {
    condition = (
      aws_cloudwatch_log_metric_filter.ocr_startup_failures[0].log_group_name == "/hid/staging/ocr-worker" &&
      aws_cloudwatch_log_metric_filter.ocr_startup_failures[0].pattern == "{ $.event = \"ocr.worker.startup_failed\" }" &&
      aws_cloudwatch_log_metric_filter.ocr_startup_failures[0].metric_transformation[0].namespace == "HID/staging/OCR" &&
      aws_cloudwatch_metric_alarm.ocr_startup_failures[0].alarm_name == "hid-staging-ocr-worker-startup-failed" &&
      aws_cloudwatch_metric_alarm.ocr_startup_failures[0].metric_name == "WorkerStartupFailures" &&
      aws_cloudwatch_metric_alarm.ocr_startup_failures[0].threshold == 1 &&
      aws_cloudwatch_metric_alarm.ocr_startup_failures[0].period == 300 &&
      aws_cloudwatch_metric_alarm.ocr_loop_errors_low_rate[0].alarm_name == "hid-staging-ocr-worker-loop-errors" &&
      aws_cloudwatch_metric_alarm.ocr_loop_errors_low_rate[0].namespace == "HID/staging/OCR" &&
      aws_cloudwatch_metric_alarm.ocr_loop_errors_low_rate[0].metric_name == aws_cloudwatch_log_metric_filter.ocr_worker_errors[0].metric_transformation[0].name &&
      aws_cloudwatch_metric_alarm.ocr_loop_errors_low_rate[0].threshold == 3 &&
      aws_cloudwatch_metric_alarm.ocr_loop_errors_low_rate[0].period == 900 &&
      aws_cloudwatch_metric_alarm.ocr_loop_errors_low_rate[0].alarm_actions == toset(["arn:aws:sns:eu-west-1:123456789012:hid-staging-operations-alerts"]) &&
      aws_cloudwatch_metric_alarm.ocr_startup_failures[0].ok_actions == toset(["arn:aws:sns:eu-west-1:123456789012:hid-staging-operations-alerts"])
    )
    error_message = "One failed OCR worker start, or 3 claim-loop errors in 15 minutes, must alarm on the alerts topic before ocr-worker can leave Sentry."
  }

  assert {
    condition = (
      toset(keys(aws_cloudwatch_metric_alarm.workload_issuer)) == toset(["errors", "throttles"]) &&
      aws_cloudwatch_metric_alarm.workload_issuer["errors"].metric_name == "Errors" &&
      aws_cloudwatch_metric_alarm.workload_issuer["throttles"].metric_name == "Throttles" &&
      jsonencode(aws_cloudwatch_metric_alarm.workload_issuer["errors"].dimensions) == jsonencode({ FunctionName = "hid-staging-workload-issuer" }) &&
      aws_cloudwatch_metric_alarm.workload_issuer["errors"].alarm_name == "hid-staging-workload-issuer-errors"
    )
    error_message = "The workload issuer Lambda must alarm on errors and throttles."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.gateway_response_time[0].alarm_name == "hid-staging-gateway-response-time-p95" &&
      aws_cloudwatch_metric_alarm.gateway_response_time[0].extended_statistic == "p95" &&
      jsonencode(aws_cloudwatch_metric_alarm.gateway_response_time[0].dimensions) == jsonencode({ LoadBalancer = "app/public/id", TargetGroup = "targetgroup/gate/id" }) &&
      aws_cloudwatch_metric_alarm.gateway_response_time[0].threshold == 3
    )
    error_message = "The gateway's 95th percentile response time must alarm above 3 seconds."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.rescan_missed[0].alarm_name == "hid-staging-daily-image-rescan-missed" &&
      aws_cloudwatch_metric_alarm.rescan_missed[0].namespace == "HID/Ops" &&
      aws_cloudwatch_metric_alarm.rescan_missed[0].metric_name == "DailyImageRescanCompleted" &&
      aws_cloudwatch_metric_alarm.rescan_missed[0].treat_missing_data == "breaching" &&
      aws_cloudwatch_metric_alarm.rescan_missed[0].period * aws_cloudwatch_metric_alarm.rescan_missed[0].evaluation_periods == 129600 &&
      aws_cloudwatch_metric_alarm.rescan_missed[0].datapoints_to_alarm == aws_cloudwatch_metric_alarm.rescan_missed[0].evaluation_periods &&
      startswith(aws_cloudwatch_metric_alarm.rescan_missed[0].alarm_description, "No completed daily image rescan (status clean or findings) has reported for 36 hours")
    )
    error_message = "No DailyImageRescanCompleted report (put only for a clean or findings run) for 36 hours must alarm, and say so."
  }
}

run "aws_publishers_have_their_own_scoped_statements" {
  command = plan

  module {
    source = "./modules/operations"
  }

  assert {
    condition = (
      aws_db_event_subscription.database[0].name == "hid-staging-database-events" &&
      aws_db_event_subscription.database[0].source_ids == toset(["hid-staging-postgres"]) &&
      contains(aws_db_event_subscription.database[0].event_categories, "failure") &&
      jsondecode(aws_cloudwatch_event_rule.backup_failed[0].event_pattern).detail == { state = ["FAILED", "ABORTED"], backupVaultName = ["hid-staging-backup"] } &&
      jsondecode(aws_cloudwatch_event_rule.aws_health[0].event_pattern).source == ["aws.health"] &&
      jsondecode(aws_cloudwatch_event_rule.aws_health[0].event_pattern).detail.eventScopeCode == ["ACCOUNT_SPECIFIC"]
    )
    error_message = "RDS events, failed backup jobs of hid-staging-backup and AWS Health events for this account's resources (not public events) must reach the alerts topic."
  }

  assert {
    condition = (
      [for statement in jsondecode(aws_kms_key.alerts.policy).Statement : statement.Sid] == ["AccountAdministration", "ScopedCloudWatchAlerts", "ScopedCloudWatchRunningTaskAlerts", "ScopedEventBridgeStoppedTaskAlerts", "ScopedEventBridgeBackupFailureAlerts", "ScopedEventBridgeAwsHealthAlerts", "ScopedRdsEventAlerts"] &&
      [for statement in jsondecode(aws_sns_topic_policy.alerts.policy).Statement : statement.Sid] == ["AccountAdministration", "ScopedCloudWatchPublish", "ScopedCloudWatchRunningTaskPublish", "ScopedEventBridgeStoppedTaskPublish", "ScopedEventBridgeBackupFailurePublish", "ScopedEventBridgeAwsHealthPublish", "ScopedRdsEventPublish"]
    )
    error_message = "Each new publisher needs one key and one topic statement, after the existing ones, which keep their order."
  }

  assert {
    condition = alltrue(flatten([for policy in [aws_kms_key.alerts.policy, aws_sns_topic_policy.alerts.policy] : [
      for statement in slice(jsondecode(policy).Statement, 4, 7) :
      statement.Condition.StringEquals["aws:SourceAccount"] == "123456789012" &&
      length(keys(statement.Condition)) == 2
    ]]))
    error_message = "Each new publisher statement must be limited to this account and to one source ARN condition."
  }

  # RDS publishes with the ARN of the DB instance the event is about (the RDS
  # User Guide's topic policy example scopes it by the db: ARN), so that is
  # the ARN that must be admitted; the subscription's ARN is kept beside it.
  assert {
    condition = alltrue([for policy in [aws_kms_key.alerts.policy, aws_sns_topic_policy.alerts.policy] :
      [for statement in slice(jsondecode(policy).Statement, 4, 7) : statement.Condition.ArnEquals["aws:SourceArn"]] == [
        "arn:aws:events:eu-west-1:123456789012:rule/hid-staging-backup-job-failed",
        "arn:aws:events:eu-west-1:123456789012:rule/hid-staging-aws-health",
        ["arn:aws:rds:eu-west-1:123456789012:db:hid-staging-postgres", "arn:aws:rds:eu-west-1:123456789012:es:hid-staging-database-events"],
      ]
    ])
    error_message = "Each rule statement must name its own rule ARN, and the RDS statements the DB instance ARN RDS publishes with (and the subscription's)."
  }

  assert {
    condition = (
      jsondecode(aws_kms_key.alerts.policy).Statement[6].Principal == { Service = "events.rds.amazonaws.com" } &&
      jsondecode(aws_sns_topic_policy.alerts.policy).Statement[6].Action == "sns:Publish" &&
      jsondecode(aws_kms_key.alerts.policy).Statement[4].Principal == { Service = "events.amazonaws.com" }
    )
    error_message = "RDS publishes as events.rds.amazonaws.com and the rules as events.amazonaws.com."
  }

  # Every new alarm is admitted by the existing hid-staging-* statements.
  assert {
    condition = alltrue(flatten([for policy in [aws_kms_key.alerts.policy, aws_sns_topic_policy.alerts.policy] : [
      for name in output.operations_health.alarms : anytrue([for statement in jsondecode(policy).Statement :
        can(regex("^${replace(statement.Condition.ArnLike["aws:SourceArn"], "*", ".*")}$", "arn:aws:cloudwatch:eu-west-1:123456789012:alarm:${name}"))
        if try(statement.Principal.Service, "") == "cloudwatch.amazonaws.com"
      ])
    ]])) && length(output.operations_health.alarms) == 25
    error_message = "Every operations-health alarm must be allowed to publish to the alerts topic and use its key."
  }
}

run "nothing_new_when_not_asked" {
  command = plan

  module {
    source = "./modules/operations"
  }

  variables {
    service_log_groups            = {}
    sweep_heartbeats              = {}
    workload_issuer_function_name = null
    notify_database_events        = false
    notify_backup_failures        = false
    notify_aws_health             = false
    rescan_heartbeat_enabled      = false
    load_balancer_targets         = {}
    ocr_worker_log_group          = null
  }

  assert {
    condition = (
      length(output.operations_health.alarms) == 0 &&
      length(aws_cloudwatch_log_metric_filter.abnormalities) == 0 &&
      length(aws_cloudwatch_log_metric_filter.abnormalities_by_code) == 0 &&
      output.operations_health.database_event_subscription == null &&
      length(output.operations_health.event_rules) == 0 &&
      length(jsondecode(aws_kms_key.alerts.policy).Statement) == 4 &&
      length(jsondecode(aws_sns_topic_policy.alerts.policy).Statement) == 4
    )
    error_message = "With every operations-health input off, nothing is created and the policies keep their four statements."
  }
}

run "backup_rule_needs_the_backup_plan" {
  command = plan

  module {
    source = "./modules/operations"
  }

  variables {
    enable_backup_plan = false
  }

  assert {
    condition     = length(aws_cloudwatch_event_rule.backup_failed) == 0 && !contains([for statement in jsondecode(aws_sns_topic_policy.alerts.policy).Statement : statement.Sid], "ScopedEventBridgeBackupFailurePublish")
    error_message = "Without the backup plan there is no backup rule and no statement for it."
  }
}

run "sweep_windows_are_checked" {
  command = plan

  module {
    source = "./modules/operations"
  }

  variables {
    sweep_heartbeats = { too-short = { service = "identity-api", period_seconds = 90, failure_threshold = 1 } }
  }

  expect_failures = [var.sweep_heartbeats]
}

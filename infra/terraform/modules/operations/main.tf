locals {
  alarm_arn_prefix        = "arn:aws:cloudwatch:${var.aws_region}:${var.aws_account_id}:alarm:"
  prefix_alarm_source_arn = "${local.alarm_arn_prefix}${var.name_prefix}-*"

  # The running-task alarms are named after the ECS cluster
  # ("<cluster>-<service>-running-tasks"). In production the cluster is
  # hid-production while every other alarm keeps the retained hid-staging
  # prefix, so CloudWatch may also publish for exactly those alarms there.
  # Where the prefix already covers them, the policies stay as they were.
  runtime_alarm_source_arns = length(var.runtime_services) > 0 && !startswith("${var.ecs_cluster_name}-", "${var.name_prefix}-") ? [
    "${local.alarm_arn_prefix}${var.ecs_cluster_name}-*-running-tasks"
  ] : []
}

# Shared operational alert channel
resource "aws_sns_topic" "alerts" {
  name              = "${var.name_prefix}-operations-alerts"
  kms_master_key_id = aws_kms_key.alerts.arn
}

# CloudWatch requires permission on the encryption key used by its SNS target.
# An AWS managed key cannot be edited to grant the scoped service permission.
resource "aws_kms_key" "alerts" {
  description             = "Encrypted operational alerts for ${var.name_prefix}"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      { Sid       = "AccountAdministration", Effect = "Allow",
        Principal = { AWS = "arn:aws:iam::${var.aws_account_id}:root" },
      Action = "kms:*", Resource = "*" },
      { Sid       = "ScopedCloudWatchAlerts", Effect = "Allow",
        Principal = { Service = "cloudwatch.amazonaws.com" },
        Action    = ["kms:Decrypt", "kms:GenerateDataKey*"], Resource = "*",
        Condition = {
          StringEquals = { "aws:SourceAccount" = var.aws_account_id }
          ArnLike      = { "aws:SourceArn" = local.prefix_alarm_source_arn }
      } }
      ], [for source_arn in local.runtime_alarm_source_arns : {
        Sid       = "ScopedCloudWatchRunningTaskAlerts", Effect = "Allow",
        Principal = { Service = "cloudwatch.amazonaws.com" },
        Action    = ["kms:Decrypt", "kms:GenerateDataKey*"], Resource = "*",
        Condition = {
          StringEquals = { "aws:SourceAccount" = var.aws_account_id }
          ArnLike      = { "aws:SourceArn" = source_arn }
        }
        }], var.notify_stopped_tasks ? [{
        Sid       = "ScopedEventBridgeStoppedTaskAlerts", Effect = "Allow",
        Principal = { Service = "events.amazonaws.com" },
        Action    = ["kms:Decrypt", "kms:GenerateDataKey*"], Resource = "*",
        Condition = {
          StringEquals = { "aws:SourceAccount" = var.aws_account_id }
          ArnEquals    = { "aws:SourceArn" = local.stopped_task_rule_arn }
        }
        }] : [], [for publisher in local.eventbridge_publishers : {
        Sid       = "ScopedEventBridge${publisher.name}Alerts", Effect = "Allow",
        Principal = { Service = "events.amazonaws.com" },
        Action    = ["kms:Decrypt", "kms:GenerateDataKey*"], Resource = "*",
        Condition = {
          StringEquals = { "aws:SourceAccount" = var.aws_account_id }
          ArnEquals    = { "aws:SourceArn" = publisher.source_arn }
        }
        }], local.notify_database_events ? [{
        Sid       = "ScopedRdsEventAlerts", Effect = "Allow",
        Principal = { Service = "events.rds.amazonaws.com" },
        Action    = ["kms:Decrypt", "kms:GenerateDataKey*"], Resource = "*",
        Condition = {
          StringEquals = { "aws:SourceAccount" = var.aws_account_id }
          ArnEquals    = { "aws:SourceArn" = local.database_event_source_arns }
        }
    }] : [])
  })
}

resource "aws_kms_alias" "alerts" {
  name          = "alias/${var.name_prefix}-operations-alerts"
  target_key_id = aws_kms_key.alerts.key_id
}

resource "aws_sns_topic_policy" "alerts" {
  arn = aws_sns_topic.alerts.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      { Sid       = "AccountAdministration", Effect = "Allow",
        Principal = { AWS = "arn:aws:iam::${var.aws_account_id}:root" },
        Action = ["sns:GetTopicAttributes", "sns:SetTopicAttributes", "sns:AddPermission", "sns:RemovePermission",
      "sns:DeleteTopic", "sns:Subscribe", "sns:ListSubscriptionsByTopic", "sns:Publish"], Resource = aws_sns_topic.alerts.arn },
      { Sid       = "ScopedCloudWatchPublish", Effect = "Allow",
        Principal = { Service = "cloudwatch.amazonaws.com" },
        Action    = "sns:Publish", Resource = aws_sns_topic.alerts.arn,
        Condition = {
          StringEquals = { "aws:SourceAccount" = var.aws_account_id }
          ArnLike      = { "aws:SourceArn" = local.prefix_alarm_source_arn }
      } }
      ], [for source_arn in local.runtime_alarm_source_arns : {
        Sid       = "ScopedCloudWatchRunningTaskPublish", Effect = "Allow",
        Principal = { Service = "cloudwatch.amazonaws.com" },
        Action    = "sns:Publish", Resource = aws_sns_topic.alerts.arn,
        Condition = {
          StringEquals = { "aws:SourceAccount" = var.aws_account_id }
          ArnLike      = { "aws:SourceArn" = source_arn }
        }
        }], var.notify_stopped_tasks ? [{
        Sid       = "ScopedEventBridgeStoppedTaskPublish", Effect = "Allow",
        Principal = { Service = "events.amazonaws.com" },
        Action    = "sns:Publish", Resource = aws_sns_topic.alerts.arn,
        Condition = {
          StringEquals = { "aws:SourceAccount" = var.aws_account_id }
          ArnEquals    = { "aws:SourceArn" = local.stopped_task_rule_arn }
        }
        }] : [], [for publisher in local.eventbridge_publishers : {
        Sid       = "ScopedEventBridge${publisher.name}Publish", Effect = "Allow",
        Principal = { Service = "events.amazonaws.com" },
        Action    = "sns:Publish", Resource = aws_sns_topic.alerts.arn,
        Condition = {
          StringEquals = { "aws:SourceAccount" = var.aws_account_id }
          ArnEquals    = { "aws:SourceArn" = publisher.source_arn }
        }
        }], local.notify_database_events ? [{
        Sid       = "ScopedRdsEventPublish", Effect = "Allow",
        Principal = { Service = "events.rds.amazonaws.com" },
        Action    = "sns:Publish", Resource = aws_sns_topic.alerts.arn,
        Condition = {
          StringEquals = { "aws:SourceAccount" = var.aws_account_id }
          ArnEquals    = { "aws:SourceArn" = local.database_event_source_arns }
        }
    }] : [])
  })
}

resource "aws_sns_topic_subscription" "email" {
  count     = var.alert_email == "" ? 0 : 1
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# PostgreSQL health and capacity alarms
resource "aws_cloudwatch_metric_alarm" "database_cpu" {
  count = var.enable_database ? 1 : 0

  alarm_name          = "${var.name_prefix}-database-cpu"
  namespace           = "AWS/RDS"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 3
  datapoints_to_alarm = 3
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = var.database_connection_budget == 0 ? "notBreaching" : "breaching"
  dimensions          = { DBInstanceIdentifier = var.database_identifier }
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "database_storage" {
  count = var.enable_database ? 1 : 0

  alarm_name          = "${var.name_prefix}-database-free-storage"
  namespace           = "AWS/RDS"
  metric_name         = "FreeStorageSpace"
  statistic           = "Minimum"
  period              = 300
  evaluation_periods  = 2
  threshold           = 21474836480
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = var.database_connection_budget == 0 ? "notBreaching" : "breaching"
  dimensions          = { DBInstanceIdentifier = var.database_identifier }
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "database_connections" {
  count = var.enable_database && var.database_connection_budget > 0 ? 1 : 0

  alarm_name          = "${var.name_prefix}-database-connections"
  namespace           = "AWS/RDS"
  metric_name         = "DatabaseConnections"
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 3
  threshold           = floor(var.database_connection_budget * 0.85)
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "breaching"
  dimensions          = { DBInstanceIdentifier = var.database_identifier }
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

# Optional daily PostgreSQL backup plan
data "aws_iam_policy_document" "backup_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["backup.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "backup" {
  count              = var.enable_backup_plan ? 1 : 0
  name_prefix        = "${var.name_prefix}-backup-"
  assume_role_policy = data.aws_iam_policy_document.backup_assume.json
}

resource "aws_iam_role_policy_attachment" "backup" {
  count      = var.enable_backup_plan ? 1 : 0
  role       = aws_iam_role.backup[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup"
}

resource "aws_backup_vault" "main" {
  count       = var.enable_backup_plan ? 1 : 0
  name        = "${var.name_prefix}-backup"
  kms_key_arn = var.database_kms_key_arn
}

resource "aws_backup_plan" "main" {
  count = var.enable_backup_plan ? 1 : 0
  name  = "${var.name_prefix}-daily"
  rule {
    rule_name         = "daily"
    target_vault_name = aws_backup_vault.main[0].name
    schedule          = "cron(0 2 * * ? *)"
    lifecycle {
      delete_after = var.backup_retention_days
    }
  }
}

resource "aws_backup_selection" "database" {
  count        = var.enable_backup_plan && var.enable_database ? 1 : 0
  name         = "${var.name_prefix}-database"
  iam_role_arn = aws_iam_role.backup[0].arn
  plan_id      = aws_backup_plan.main[0].id
  resources    = [var.database_arn]
}

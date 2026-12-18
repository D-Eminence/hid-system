variable "name_prefix" {
  type = string
}
variable "environment" {
  type = string
}
variable "enable_database" {
  type = bool
}
variable "database_arn" {
  type    = string
  default = null
}
variable "database_identifier" {
  type    = string
  default = null
}
variable "database_kms_key_arn" {
  type = string
}
variable "database_connection_budget" {
  type = number
}
variable "backup_retention_days" {
  type = number
}
variable "enable_backup_plan" {
  type = bool
}
variable "alert_email" {
  type = string
}
variable "aws_account_id" {
  type = string
}
variable "aws_region" {
  type = string
}
variable "ecs_cluster_name" {
  type = string
}
variable "runtime_services" {
  type    = map(number)
  default = {}
}
variable "load_balancer_targets" {
  type    = map(object({ load_balancer = string, target_group = string }))
  default = {}
}
variable "notification_queue_names" {
  type    = map(string)
  default = {}
}
variable "provider_log_groups" {
  type    = map(string)
  default = {}
}
variable "alert_subscribers" {
  description = "Extra people who receive every operational alert. Each entry is { protocol = \"email\" or \"sms\", endpoint = mailbox or E.164 phone number }. Set at apply time; never commit real addresses."
  type        = list(object({ protocol = string, endpoint = string }))
  default     = []
  validation {
    condition = alltrue([for subscriber in var.alert_subscribers : (
      (subscriber.protocol == "email" && can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", subscriber.endpoint))) ||
      (subscriber.protocol == "sms" && can(regex("^\\+[1-9][0-9]{7,14}$", subscriber.endpoint)))
    )])
    error_message = "Each alert subscriber must be an email (a mailbox address) or sms (a phone number in +<country><number> form, for example +2348000000000)."
  }
}
variable "notify_stopped_tasks" {
  description = "Send an alert when a service task stops because it crashed or failed its health checks."
  type        = bool
  default     = false
}
variable "ocr_worker_running" {
  description = "Whether the OCR worker is scaled above zero. The source-deletion alarm treats a missing sweep round as a breach, so it exists only while the worker runs (a staging sleep or economy profile can scale the worker to zero)."
  type        = bool
  default     = true
}
variable "ocr_worker_log_group" {
  description = "The OCR worker's log group; its queue-age, loop-error and source-deletion lines feed the OCR alarms. Null turns those alarms off."
  type        = string
  default     = null
}

# Operations health (owner-approved monitoring plan, 3 December 2026). Every
# input defaults to off or empty, so a configuration that does not set them
# creates nothing new and leaves the topic and key policies as they were.
variable "service_log_groups" {
  description = "Log group per running service. Feeds the abnormality, server-problem and sweep metric filters; services missing here get none."
  type        = map(string)
  default     = {}
}
variable "sweep_heartbeats" {
  description = "Periodic sweeps that log {\"event\":\"hid.sweep.completed\",\"sweep\":<name>} each run, by sweep name: the service whose log group carries the line, the alarm window in seconds (about three runs; no completed run in the window is a breach) and how many hid.sweep.failed lines in the window raise the failure alarm."
  type = map(object({
    service           = string
    period_seconds    = number
    failure_threshold = number
  }))
  default = {}
  validation {
    condition = alltrue([for sweep in values(var.sweep_heartbeats) :
      sweep.period_seconds >= 300 && sweep.period_seconds <= 86400 && sweep.period_seconds % 60 == 0 && sweep.failure_threshold >= 1
    ])
    error_message = "Each sweep window must be whole minutes from 5 minutes to 1 day, with a failure threshold of at least 1."
  }
}
variable "workload_issuer_function_name" {
  description = "The workload token issuer Lambda; null creates no issuer alarms."
  type        = string
  default     = null
}
variable "notify_database_events" {
  description = "Send RDS failure, failover, availability, low-storage and maintenance events for the database instance to the alerts topic."
  type        = bool
  default     = false
}
variable "notify_backup_failures" {
  description = "Send failed or aborted AWS Backup jobs of the backup vault to the alerts topic (needs the backup plan)."
  type        = bool
  default     = false
}
variable "notify_aws_health" {
  description = "Send AWS Health events that are specific to this account's resources in this region (issues, scheduled changes, account notifications; eventScopeCode ACCOUNT_SPECIFIC) to the alerts topic. Public events are not sent, and global notices, which AWS delivers only in us-east-1, are not caught."
  type        = bool
  default     = false
}
variable "rescan_heartbeat_enabled" {
  description = "Alarm when no completed daily image rescan (status clean or findings) has reported DailyImageRescanCompleted (namespace HID/Ops) for 36 hours; an incomplete run reports none."
  type        = bool
  default     = false
}

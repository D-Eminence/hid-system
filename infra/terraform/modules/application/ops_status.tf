# Operations health (owner-approved monitoring plan, 3 December 2026): what
# identity-api's admin System health page and the public-site visit figures
# need. Off (the default) creates and changes nothing.
#
# - The daily image rescan's result, written by its GitHub job into one SSM
#   parameter (counts only) through a role only that workflow can assume.
# - identity-api's task role: reads of alarms, metrics, its own ECS services,
#   that parameter, the release receipts, backup jobs and budgets, and a Logs
#   Insights count of hid.abnormality codes over the application log groups.
# - Cloudflare Web Analytics for the public site: a token secret (the owner
#   stores its value) and the account and site tags. Nothing reaches the task
#   definition until both tags are set, so the secret can be filled first.

variable "enable_operations_health" {
  description = "Create the rescan status parameter and its writer role, the Cloudflare analytics token secret and identity-api's read grants for the admin System health page. Production only."
  type        = bool
  default     = false
}

variable "cloudflare_account_tag" {
  description = "Cloudflare account tag (32 hex characters) for the Web Analytics GraphQL query. Not a secret. Empty leaves visits off."
  type        = string
  default     = ""
}

variable "cloudflare_web_analytics_site_tag" {
  description = "Cloudflare Web Analytics site tag of the public site (32 hex characters). Not a secret. Empty leaves visits off."
  type        = string
  default     = ""
}

locals {
  operations_health_enabled = var.enable_operations_health && contains(keys(local.runtime_workloads), "identity-api")
  operations_account_id     = var.deployment_account_id

  rescan_status_parameter_name = "/hid/${local.runtime_environment}/ops/daily-image-rescan"
  rescan_status_parameter_arn  = "arn:aws:ssm:${var.aws_region}:${local.operations_account_id}:parameter${local.rescan_status_parameter_name}"
  rescan_status_role_name      = "hid-${local.runtime_environment}-rescan-status-writer"
  rescan_metric_namespace      = "HID/Ops"
  # The only workflow that may write the status: the daily rescan on the
  # backend release branch, through GitHub's OIDC token for that job.
  # - sub follows this repository's subject (the immutable-ID prefix GitHub's
  #   OIDC customization API returns), as the live build, deploy and
  #   release-read roles do; it pins repository, owner and branch.
  # - ref and job_workflow_ref are condition keys STS evaluates for this
  #   provider (IAM Service Authorization Reference, sts
  #   AssumeRoleWithWebIdentity; see DEVOPS_HANDOVER.md, "Writer role
  #   trust"). StringEquals on a key the token lacks fails, so the role fails
  #   closed, never open.
  rescan_workflow_ref = "D-Eminence/hid-system/.github/workflows/daily-image-rescan.yml@refs/heads/${local.deployment_branches.backend}"

  cloudflare_analytics_secret_name = "/hid/${local.runtime_environment}/cloudflare-analytics-read"
  cloudflare_analytics_configured  = local.operations_health_enabled && var.cloudflare_account_tag != "" && var.cloudflare_web_analytics_site_tag != ""
  cloudflare_analytics_environment = local.cloudflare_analytics_configured ? {
    CLOUDFLARE_ACCOUNT_TAG            = var.cloudflare_account_tag
    CLOUDFLARE_WEB_ANALYTICS_SITE_TAG = var.cloudflare_web_analytics_site_tag
  } : {}
  # The whole secret value is the token (plain text, no JSON key).
  cloudflare_analytics_secret_specs = local.cloudflare_analytics_configured ? [
    { name = "CLOUDFLARE_ANALYTICS_TOKEN", arn = aws_secretsmanager_secret.cloudflare_analytics[0].arn, key = "" }
  ] : []

  # The abnormality breakdown: a Logs Insights count by code over the log
  # groups the Abnormalities metric filters read (modules/operations
  # ops_health.tf: every service log group but the gateway, which is nginx).
  abnormality_query_log_group_arns = flatten([
    for name, group in aws_cloudwatch_log_group.workload : [
      "arn:aws:logs:${var.aws_region}:${local.operations_account_id}:log-group:${group.name}",
      "arn:aws:logs:${var.aws_region}:${local.operations_account_id}:log-group:${group.name}:*",
    ] if name != "gateway"
  ])

  # Release receipts the Release card reads: the backend controller's and the
  # website deploy's, both under <environment>/releases/ in the release bucket.
  release_receipt_prefix = "${local.release_environment}/releases/"
}

# Written by the rescan job; Terraform creates it once with a placeholder that
# the admin page shows as "missed" and never resets the value afterwards.
resource "aws_ssm_parameter" "rescan_status" {
  count       = local.operations_health_enabled ? 1 : 0
  name        = local.rescan_status_parameter_name
  description = "Daily image rescan result (counts only), written by the daily-image-rescan workflow."
  type        = "String"
  tier        = "Standard"
  value = jsonencode({
    status            = "incomplete"
    generatedAt       = "1970-01-01T00:00:00Z"
    scannedCount      = 0
    notScannedCount   = 0
    grypeDbBuilt      = null
    approvalsExpireAt = null
    findingsHigh      = 0
    findingsCritical  = 0
  })

  lifecycle {
    ignore_changes = [value]
  }
}

resource "aws_iam_role" "rescan_status_writer" {
  count                = local.operations_health_enabled ? 1 : 0
  name                 = local.rescan_status_role_name
  description          = "Daily image rescan: write its result parameter and heartbeat metric only"
  max_session_duration = 3600
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow", Action = "sts:AssumeRoleWithWebIdentity",
      Principal = { Federated = "arn:aws:iam::${local.operations_account_id}:oidc-provider/token.actions.githubusercontent.com" },
      Condition = { StringEquals = {
        "token.actions.githubusercontent.com:aud"              = "sts.amazonaws.com"
        "token.actions.githubusercontent.com:sub"              = "${local.github_subject_prefixes.backend}:ref:refs/heads/${local.deployment_branches.backend}"
        "token.actions.githubusercontent.com:ref"              = "refs/heads/${local.deployment_branches.backend}"
        "token.actions.githubusercontent.com:job_workflow_ref" = local.rescan_workflow_ref
      } }
    }]
  })
}

resource "aws_iam_role_policy" "rescan_status_writer" {
  count = local.operations_health_enabled ? 1 : 0
  name  = "rescan-status-write"
  role  = aws_iam_role.rescan_status_writer[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "WriteRescanStatus", Effect = "Allow", Action = ["ssm:PutParameter"],
      Resource = aws_ssm_parameter.rescan_status[0].arn },
      # PutMetricData has no resource-level permission; the namespace condition
      # keeps it to HID/Ops (metric DailyImageRescanCompleted).
      { Sid = "RescanHeartbeat", Effect = "Allow", Action = ["cloudwatch:PutMetricData"], Resource = "*",
      Condition = { StringEquals = { "cloudwatch:namespace" = local.rescan_metric_namespace } } }
    ]
  })
}

# The token (Cloudflare API token with Account Analytics Read only). No value
# here: the owner stores it, then sets the two tags.
resource "aws_secretsmanager_secret" "cloudflare_analytics" {
  count                   = local.operations_health_enabled ? 1 : 0
  name                    = local.cloudflare_analytics_secret_name
  description             = "Cloudflare API token, Account Analytics Read only, for public-site visits on the admin dashboard. Plain-text value; set outside Terraform."
  recovery_window_in_days = 30
  # The key identity-api's execution role may already decrypt.
  kms_key_id = var.document_kms_key_arn
}

resource "aws_iam_role_policy" "identity_operations_read" {
  count = local.operations_health_enabled ? 1 : 0
  name  = "operations-health-read"
  role  = aws_iam_role.task["identity-api"].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "ReadAlarms", Effect = "Allow", Action = ["cloudwatch:DescribeAlarms"],
      Resource = "arn:aws:cloudwatch:${var.aws_region}:${local.operations_account_id}:alarm:*" },
      # GetMetricData has no resource-level permission.
      { Sid = "ReadMetrics", Effect = "Allow", Action = ["cloudwatch:GetMetricData"], Resource = "*" },
      { Sid = "ReadServices", Effect = "Allow", Action = ["ecs:DescribeServices"],
      Resource = "arn:aws:ecs:${var.aws_region}:${local.operations_account_id}:service/${local.active_ecs_cluster.name}/*" },
      { Sid = "ReadRescanStatus", Effect = "Allow", Action = ["ssm:GetParameter"],
      Resource = aws_ssm_parameter.rescan_status[0].arn },
      # ListBackupJobs has no resource-level permission.
      { Sid = "ReadBackupJobs", Effect = "Allow", Action = ["backup:ListBackupJobs"], Resource = "*" },
      { Sid = "ReadBudgets", Effect = "Allow", Action = ["budgets:ViewBudget"],
      Resource = "arn:aws:budgets::${local.operations_account_id}:budget/*" },
      # The abnormality breakdown (codes and counts of the one Abnormalities
      # metric). DescribeMetricFilters is called by metric name with no log
      # group, so it is scoped to this account's log groups in this region; it
      # returns filter definitions only, no log data.
      { Sid = "FindAbnormalityLogGroups", Effect = "Allow", Action = ["logs:DescribeMetricFilters"],
      Resource = "arn:aws:logs:${var.aws_region}:${local.operations_account_id}:log-group:*" },
      # StartQuery runs only over the application log groups that carry
      # hid.abnormality lines (both ARN spellings AWS evaluates).
      { Sid = "QueryAbnormalityLogs", Effect = "Allow", Action = ["logs:StartQuery"],
      Resource = local.abnormality_query_log_group_arns },
      # GetQueryResults and StopQuery take only a query id, not a log group:
      # StopQuery has no resource type at all, and GetQueryResults cannot be
      # matched to a log group ARN from its request, so both need "*". Neither
      # can start a query; the log groups a query reads are fixed by StartQuery.
      { Sid = "ReadAbnormalityQueries", Effect = "Allow", Action = ["logs:GetQueryResults", "logs:StopQuery"], Resource = "*" }
    ]
  })
}

# The Release card: list and read the receipts, and the live index, in the
# release bucket (exists only with deployment automation).
resource "aws_iam_role_policy" "identity_release_receipts_read" {
  count = local.operations_health_enabled && local.automation_enabled ? 1 : 0
  name  = "release-receipts-read"
  role  = aws_iam_role.task["identity-api"].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid      = "ListReleaseReceipts", Effect = "Allow", Action = ["s3:ListBucket"],
        Resource = aws_s3_bucket.deployment_releases[0].arn,
      Condition = { StringLike = { "s3:prefix" = [local.release_receipt_prefix, "${local.release_receipt_prefix}*"] } } },
      { Sid = "ReadReleaseReceipts", Effect = "Allow", Action = ["s3:GetObject"],
        Resource = ["${aws_s3_bucket.deployment_releases[0].arn}/${local.release_receipt_prefix}*",
      "${aws_s3_bucket.deployment_releases[0].arn}/${local.release_environment}/current.json"] },
      { Sid = "DecryptReleaseReceipts", Effect = "Allow", Action = ["kms:Decrypt"], Resource = aws_kms_key.deployment_releases[0].arn,
      Condition = { StringEquals = { "kms:ViaService" = "s3.${var.aws_region}.amazonaws.com" } } }
    ]
  })
}

output "operations_health_access" {
  description = "Names and rendered policies of the operations-health resources, for tests and the handover; no secret values."
  value = local.operations_health_enabled ? {
    rescan_status_parameter    = local.rescan_status_parameter_name
    rescan_status_role         = local.rescan_status_role_name
    rescan_status_trust        = jsondecode(aws_iam_role.rescan_status_writer[0].assume_role_policy)
    rescan_status_policy       = jsondecode(aws_iam_role_policy.rescan_status_writer[0].policy)
    identity_read_policy       = jsondecode(aws_iam_role_policy.identity_operations_read[0].policy)
    abnormality_log_groups     = sort([for name, group in aws_cloudwatch_log_group.workload : group.name if name != "gateway"])
    identity_release_policy    = try(jsondecode(aws_iam_role_policy.identity_release_receipts_read[0].policy), null)
    cloudflare_secret_name     = local.cloudflare_analytics_secret_name
    cloudflare_configured      = local.cloudflare_analytics_configured
    identity_environment_names = sort(keys(local.cloudflare_analytics_environment))
    identity_secret_names      = sort([for spec in local.workload_secret_specs["identity-api"] : spec.name])
    cloudflare_token_from      = one([for binding in local.workload_secret_bindings["identity-api"] : binding.valueFrom if binding.name == "CLOUDFLARE_ANALYTICS_TOKEN"])
    # identity-api reaches api.cloudflare.com and the AWS APIs above through
    # the NAT gateway with its 0.0.0.0/0:443 rule (provider_https).
    identity_https_egress = contains(keys(aws_vpc_security_group_egress_rule.provider_https), "identity-api")
  } : null
}

# The two AWS roles of the GitHub apply job (.github/workflows/production-infrastructure.yml).
# The owner applies this root by hand from CloudShell, once, with its own state key. The job
# never runs it, so the job cannot change its own permissions.
# infra/DEVOPS_HANDOVER.md, section 4, "GitHub apply job".
terraform {
  required_version = ">= 1.7.0"
  backend "s3" {}
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
}

provider "aws" {
  region              = "eu-west-1"
  allowed_account_ids = ["659225405023"]
  default_tags {
    tags = {
      Project = "HID", Environment = "production", ManagedBy = "Terraform",
      Owner   = "HID", CostCenter = "HID", aws-apn-id = "pc:elrusap42k3opao8syw9gd5s1"
    }
  }
}

variable "open_until" {
  description = "AWS refuses both roles from this UTC time on. The default is in the past: closed. A session already started keeps running (plan 1 hour, apply 2 hours at most)."
  type        = string
  default     = "2000-01-01T00:00:00Z"
  validation {
    condition     = can(regex("^20[0-9]{2}-[01][0-9]-[0-3][0-9]T[0-2][0-9]:[0-5][0-9]:[0-5][0-9]Z$", var.open_until)) && can(formatdate("YYYY", var.open_until))
    error_message = "open_until must be a UTC time such as 2027-02-01T12:00:00Z."
  }
  validation {
    condition     = try(timecmp(var.open_until, timeadd(plantimestamp(), "168h")) <= 0, false)
    error_message = "open_until may be at most 7 days ahead."
  }
}

locals {
  oidc         = "token.actions.githubusercontent.com"
  arn_suffix   = "eu-west-1:659225405023"
  environments = { plan = "production-infrastructure-plan", apply = "production-infrastructure-apply" }

  state_bucket  = "arn:aws:s3:::health-identity-tfstate-a9a5ea0aaedf638c8a164acb43"
  state         = "${local.state_bucket}/health-identity/production/terraform.tfstate"
  state_lock    = "${local.state}.tflock"
  runs          = "${local.state_bucket}/health-identity/production/apply-runs/*"
  release_index = "arn:aws:s3:::hid-staging-releases-659225405023-eu-west-1/production/current.json"
  release_key   = "arn:aws:kms:${local.arn_suffix}:key/2d4e52a0-14fb-4165-921a-f78b95f4b710"
  lease_table   = "arn:aws:dynamodb:${local.arn_suffix}:table/hid-staging-deployment-leases"
  origin_secret = "arn:aws:secretsmanager:${local.arn_suffix}:secret:/hid/staging/cloudflare-origin-??????"

  components = ["identity-api", "ehr-api", "lab-api", "pharmacy-api", "ocr-api", "ocr-worker",
  "outreach-api", "notification-api", "notification-worker", "event-dispatcher", "gateway", "support-api"]
  # The existing ECS roles that a task definition of this stack already names.
  task_roles = concat(
    flatten([for name in local.components : [for kind in ["task", "execution"] : "arn:aws:iam::659225405023:role/hid-staging-${name}-${kind}"]]),
  ["arn:aws:iam::659225405023:role/hid-staging-migration-exec-*", "arn:aws:iam::659225405023:role/hid-staging-migration-task-*"])

  # ---- Both roles: what the release helper needs beside reading ----
  helper = [
    { Effect = "Allow", Action = ["s3:GetObject", "s3:GetObjectVersion"], Resource = [local.state, local.state_lock, local.release_index] },
    { Effect = "Allow", Action = ["s3:PutObject", "s3:DeleteObject"], Resource = local.state_lock },
    # The private copy of the plan and the apply log. These roles can write it, not read it.
    { Effect = "Allow", Action = "s3:PutObject", Resource = local.runs },
    { Effect = "Allow", Action = ["dynamodb:GetItem", "dynamodb:UpdateItem"], Resource = local.lease_table,
    Condition = { "ForAllValues:StringEquals" = { "dynamodb:LeadingKeys" = ["hid-production"] } } },
    { Effect = "Allow", Action = "secretsmanager:GetSecretValue", Resource = local.origin_secret },
    { Effect = "Allow", Action = "kms:Decrypt", Resource = local.release_key,
    Condition = { StringEquals = { "kms:ViaService" = "s3.eu-west-1.amazonaws.com" } } },
    { Effect = "Allow", Action = "kms:Decrypt", Resource = "arn:aws:kms:${local.arn_suffix}:key/*",
      Condition = {
        StringEquals = { "kms:ViaService" = "secretsmanager.eu-west-1.amazonaws.com" }
        StringLike   = { "kms:EncryptionContext:SecretARN" = local.origin_secret }
    } },
  ]

  # ---- Both roles: ReadOnlyAccess can also read data. Terraform reads settings, not data ----
  no_data = [
    { Sid = "NoObjects", Effect = "Deny", Action = "s3:GetObject*", NotResource = [local.state, local.state_lock, local.release_index] },
    { Sid = "NoItems", Effect = "Deny", Action = ["dynamodb:GetItem", "dynamodb:UpdateItem"], NotResource = local.lease_table },
    { Sid = "NoSecrets", Effect = "Deny", Action = ["secretsmanager:GetSecretValue", "secretsmanager:BatchGetSecretValue"], NotResource = local.origin_secret },
    # Status counts only; the parameter Terraform itself declares there must stay readable.
    { Sid = "NoParameters", Effect = "Deny", Action = "ssm:GetParameter*", NotResource = "arn:aws:ssm:${local.arn_suffix}:parameter/hid/production/ops/*" },
    { Sid = "NoData", Effect = "Deny", Resource = "*", Action = [
      "dynamodb:BatchGetItem", "dynamodb:Scan", "dynamodb:Query", "dynamodb:PartiQL*", "dynamodb:GetRecords",
      "logs:GetLogEvents", "logs:FilterLogEvents", "logs:GetLogRecord", "logs:GetLogObject", "logs:GetQueryResults",
      "logs:StartQuery", "logs:StartLiveTail", "logs:Unmask", "sqs:ReceiveMessage",
      "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "rds:Download*", "rds-data:*", "rds-db:*",
      "lex:ListSession*", "lex:ListUtterance*", "textract:*", "athena:Get*", "kinesis:Get*",
      # Query text, mail recipients and chat sessions.
      "pi:*", "ses:ListSuppressed*", "ses:GetSuppressed*", "ses:GetMessageInsights", "lex:GetSession",
    ] },
  ]

  # ---- Both roles: never, even if a later change allows it by mistake ----
  never = [
    # Patterns, not the exact list above: AWS limits a role's inline policies to 10,240 characters.
    { Sid = "NoOtherRoles", Effect = "Deny", Action = "iam:PassRole", NotResource = [
    for name in ["*-task", "*-execution", "migration-exec-*", "migration-task-*"] : "arn:aws:iam::659225405023:role/hid-staging-${name}"] },
    { Sid = "NoOtherWrites", Effect = "Deny", Action = "s3:PutObject", NotResource = [local.state, local.state_lock, local.release_index, local.runs] },
    { Sid = "NoObjectDeletes", Effect = "Deny", Action = "s3:DeleteObject", NotResource = local.state_lock },
    { Sid = "Never", Effect = "Deny", Resource = "*", Action = [
      # Its own role, any other identity, and the GitHub trust.
      "iam:Add*", "iam:Attach*", "iam:Change*", "iam:Create*", "iam:Deactivate*", "iam:Delete*", "iam:Detach*",
      "iam:Disable*", "iam:Enable*", "iam:Put*", "iam:Remove*", "iam:Reset*", "iam:Resync*", "iam:Set*", "iam:Tag*",
      "iam:Untag*", "iam:Update*", "iam:Upload*", "sts:AssumeRole*", "sts:GetFederationToken",
      # Keys, databases and backups.
      "kms:Cancel*", "kms:Create*", "kms:Delete*", "kms:Disable*", "kms:Put*", "kms:Replicate*", "kms:Retire*",
      "kms:Revoke*", "kms:Schedule*", "kms:Update*",
      "rds:Add*", "rds:Copy*", "rds:Create*", "rds:Delete*", "rds:Failover*", "rds:Modify*", "rds:Promote*",
      "rds:Reboot*", "rds:Remove*", "rds:Restore*", "rds:Start*", "rds:Stop*",
      "backup:Create*", "backup:Delete*", "backup:Disassociate*", "backup:Put*", "backup:Start*", "backup:Stop*", "backup:Update*",
      # Audit and detection.
      "cloudtrail:Delete*", "cloudtrail:Put*", "cloudtrail:Stop*", "cloudtrail:Update*",
      "guardduty:Create*", "guardduty:Delete*", "guardduty:Disassociate*", "guardduty:Stop*", "guardduty:Update*",
      "cloudwatch:DeleteAlarms", "cloudwatch:DisableAlarmActions", "logs:Delete*", "logs:PutRetentionPolicy", "logs:PutSubscriptionFilter",
      # Buckets: clinical documents, releases, state and audit.
      "s3:BypassGovernanceRetention", "s3:DeleteBucket*", "s3:DeleteObjectVersion", "s3:PutAccountPublicAccessBlock",
      "s3:PutBucketAcl", "s3:PutBucketOwnershipControls", "s3:PutBucketPolicy", "s3:PutBucketPublicAccessBlock",
      "s3:PutBucketVersioning", "s3:PutEncryptionConfiguration", "s3:PutLifecycleConfiguration", "s3:PutObjectAcl",
      "s3:PutReplicationConfiguration",
      # Running code by hand, and secrets.
      "ecs:Delete*", "ecs:ExecuteCommand", "ecs:RunTask", "ecs:StartTask", "ssm:SendCommand", "ssm:StartSession",
      "lambda:Add*", "lambda:Create*", "lambda:Delete*", "lambda:Invoke*", "lambda:Put*", "lambda:Update*",
      "secretsmanager:Create*", "secretsmanager:Delete*", "secretsmanager:Put*", "secretsmanager:Update*",
    ] },
  ]

  # ---- Apply role only ----
  # One entry for each resource type in CHANGES (infra/terraform/scripts/production_apply_job.py);
  # test_production_apply_job.py fails if the two lists, or the names in them, differ. The script also limits which
  # settings may change, which AWS cannot do. A type added here also
  # needs a reviewed change there, and the owner's CloudShell apply of this root.
  change_writes = {
    aws_cloudwatch_log_metric_filter = [
      { Effect = "Allow", Action = "logs:PutMetricFilter", Resource = "arn:aws:logs:${local.arn_suffix}:log-group:/hid/*" },
    ]
    aws_cloudwatch_metric_alarm = [
      { Effect = "Allow", Action = ["cloudwatch:PutMetricAlarm", "cloudwatch:TagResource"], Resource = "arn:aws:cloudwatch:${local.arn_suffix}:alarm:hid-*" },
    ]
    aws_ecs_service = [
      { Effect = "Allow", Action = "ecs:UpdateService", Resource = "arn:aws:ecs:${local.arn_suffix}:service/hid-production/hid-production-*" },
    ]
    aws_ecs_task_definition = [
      # Not limited to a family here (as for the backend deploy role). The job itself refuses
      # anything but a released image and environment variables in an existing family.
      { Effect = "Allow", Action = "ecs:RegisterTaskDefinition", Resource = "*" },
      { Effect = "Allow", Action = "ecs:TagResource", Resource = "arn:aws:ecs:${local.arn_suffix}:task-definition/*",
      Condition = { StringEquals = { "ecs:CreateAction" = "RegisterTaskDefinition" } } },
      { Effect = "Allow", Action = "iam:PassRole", Resource = local.task_roles,
      Condition = { StringEquals = { "iam:PassedToService" = "ecs-tasks.amazonaws.com" } } },
    ]
    aws_lb_target_group = [
      { Effect = "Allow", Action = ["elasticloadbalancing:ModifyTargetGroup", "elasticloadbalancing:ModifyTargetGroupAttributes"],
      Resource = "arn:aws:elasticloadbalancing:${local.arn_suffix}:targetgroup/*" },
    ]
    aws_s3_bucket_cors_configuration = [
      { Effect = "Allow", Action = "s3:PutBucketCORS", Resource = "arn:aws:s3:::hid-staging-documents-*" },
    ]
    terraform_data = [] # Exists only in the state. The script refuses provisioners.
  }
  record = [
    { Effect = "Allow", Action = "s3:PutObject", Resource = [local.state, local.release_index] },
    { Effect = "Allow", Action = "kms:GenerateDataKey", Resource = local.release_key,
    Condition = { StringEquals = { "kms:ViaService" = "s3.eu-west-1.amazonaws.com" } } },
  ]
}

resource "aws_iam_role" "job" {
  for_each             = local.environments
  name                 = "hid-production-infrastructure-${each.key}"
  description          = each.key == "plan" ? "GitHub apply job: plans infra/terraform, changes nothing" : "GitHub apply job: applies an approved plan, routine changes only"
  max_session_duration = each.key == "plan" ? 3600 : 7200
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = "arn:aws:iam::659225405023:oidc-provider/${local.oidc}" }
      Condition = {
        StringEquals = {
          "${local.oidc}:aud" = "sts.amazonaws.com"
          # Carries the owner's and the repository's permanent IDs.
          "${local.oidc}:sub" = "repo:D-Eminence@182018869/hid-system@1317340803:environment:${each.value}"
          # ref is the branch of the run. Without it, a workflow on any branch could call
          # production-infrastructure.yml@refs/heads/dev and match job_workflow_ref.
          "${local.oidc}:ref"              = "refs/heads/dev"
          "${local.oidc}:job_workflow_ref" = "D-Eminence/hid-system/.github/workflows/production-infrastructure.yml@refs/heads/dev"
        }
        DateLessThan = { "aws:CurrentTime" = var.open_until }
      }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "read" {
  for_each   = local.environments
  role       = aws_iam_role.job[each.key].name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

resource "aws_iam_role_policy" "limits" {
  for_each = local.environments
  name     = "never"
  role     = aws_iam_role.job[each.key].id
  policy   = jsonencode({ Version = "2012-10-17", Statement = concat(local.no_data, local.never) })
}

resource "aws_iam_role_policy" "helper" {
  for_each = local.environments
  name     = "release-helper"
  role     = aws_iam_role.job[each.key].id
  policy   = jsonencode({ Version = "2012-10-17", Statement = local.helper })
}

resource "aws_iam_role_policy" "changes" {
  name   = "routine-changes"
  role   = aws_iam_role.job["apply"].id
  policy = jsonencode({ Version = "2012-10-17", Statement = concat(local.record, flatten(values(local.change_writes))) })
}

output "role_arns" {
  value = { for name, role in aws_iam_role.job : name => role.arn }
}

output "open_until" {
  value = var.open_until
}

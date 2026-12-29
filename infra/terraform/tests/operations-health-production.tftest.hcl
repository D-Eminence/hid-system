# Operations health in the production shape (owner-approved monitoring plan,
# 3 December 2026): the rescan status parameter and its writer role, the
# private findings report bucket (7 December 2026), the identity-api read
# grants, the Cloudflare analytics secret and settings, the sweep heartbeats
# and the AWS publishers. Inputs follow
# production-automation.tftest.hcl; every value is synthetic.
mock_provider "aws" {
  mock_resource "aws_lb" {
    override_during = plan
    defaults        = { arn_suffix = "app/fixture/id", arn = "arn:aws:elasticloadbalancing:eu-west-1:659225405023:loadbalancer/app/fixture/id" }
  }
  mock_resource "aws_lb_target_group" {
    override_during = plan
    defaults        = { arn_suffix = "targetgroup/fixture/id", arn = "arn:aws:elasticloadbalancing:eu-west-1:659225405023:targetgroup/fixture/id" }
  }
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "659225405023"
      arn        = "arn:aws:iam::659225405023:root"
      user_id    = "659225405023"
    }
  }

  mock_data "aws_region" {
    defaults = {
      region = "eu-west-1"
    }
  }

  mock_data "aws_ec2_managed_prefix_list" {
    defaults = {
      id   = "pl-12345678"
      name = "com.amazonaws.eu-west-1.s3"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      id   = "mock-policy"
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_resource "aws_api_gateway_rest_api" {
    override_during = plan
    defaults = {
      id            = "abc123"
      execution_arn = "arn:aws:execute-api:eu-west-1:659225405023:abc123"
    }
  }
}

mock_provider "awscc" {}

mock_provider "external" {
  mock_data "external" { defaults = { result = { valid = "true" } } }
}
variables {
  expected_account_id                       = "659225405023"
  environment                               = "production"
  promote_existing_staging                  = true
  activate_production_runtime               = true
  production_workload_token_agent_image_uri = "659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/identity-api@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  production_api_certificate_arn            = "arn:aws:acm:eu-west-1:659225405023:certificate/33333333-3333-3333-3333-333333333333"
  production_hosts = {
    admin    = "admin.healthidentitydirectory.com"
    web      = "app.healthidentitydirectory.com"
    ehr      = "ehr.healthidentitydirectory.com"
    lab      = "lab.healthidentitydirectory.com"
    pharmacy = "pharmacy.healthidentitydirectory.com"
    ocr      = "migrate.healthidentitydirectory.com"
    outreach = "outreach.healthidentitydirectory.com"
    public   = "healthidentitydirectory.com"
    api      = "api.healthidentitydirectory.com"
  }
  ecs_migration_phase                    = "retired"
  production_deployment_approval_mode    = "automatic"
  use_existing_secrets                   = true
  staging_mode                           = "sleep"
  staging_worker_min_capacity            = 1
  availability_zones                     = ["eu-west-1a", "eu-west-1b"]
  public_subnet_cidrs                    = ["10.30.0.0/24", "10.30.1.0/24"]
  application_subnet_cidrs               = ["10.30.10.0/24", "10.30.11.0/24"]
  database_subnet_cidrs                  = ["10.30.20.0/24", "10.30.21.0/24"]
  enable_database                        = true
  enable_runtime                         = true
  enable_migration_task                  = true
  enable_deployment_automation           = true
  deployment_automation_bootstrap        = true
  appointments_enabled                   = true
  emergency_contact_delivery_enabled     = true
  emergency_contact_notification_enabled = true
  emergency_contact_dispatch_seconds     = 60
  enable_ingress                         = true
  enable_backup_plan                     = true
  staging_novu_api_url                   = "https://eu.api.novu.co"
  notification_delivery_profile          = "email-sms-brevo"
  enable_ai                              = true
  ai_allow_eu_processing                 = true
  enable_support_bot                     = true
  support_contact                        = "mailto:support@example.invalid"
  support_faqs = {
    Help = {
      utterances = ["I need help", "How do I get help"]
      answer     = "Please contact the support team for help."
    }
  }
  rds_ca_bundle_base64     = "dGVzdC1jYS1idW5kbGU="
  regional_certificate_arn = "arn:aws:acm:eu-west-1:659225405023:certificate/11111111-1111-1111-1111-111111111111"
  internal_certificate_arn = "arn:aws:acm:eu-west-1:659225405023:certificate/22222222-2222-2222-2222-222222222222"
  cloudflare_origin_secret = "0123456789abcdef0123456789abcdef"
  migration_image_uri      = "659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/ehr-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  image_uris = {
    identity-api        = "659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/identity-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    ehr-api             = "659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/ehr-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    lab-api             = "659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/lab-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    pharmacy-api        = "659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/pharmacy-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    ocr-api             = "659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/ocr-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    ocr-worker          = "659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/ocr-worker@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    outreach-api        = "659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/outreach-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    notification-api    = "659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/notification-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    notification-worker = "659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/notification-worker@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    event-dispatcher    = "659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/event-dispatcher@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    support-api         = "659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/support-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    gateway             = "659225405023.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/gateway@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  }
}

override_resource {
  target          = module.application.aws_ecr_repository.workload
  override_during = plan
  values          = { arn = "arn:aws:ecr:eu-west-1:659225405023:repository/staging/hid/workload" }
}
override_resource {
  target          = module.application.aws_s3_bucket.deployment_releases
  override_during = plan
  values          = { arn = "arn:aws:s3:::hid-staging-releases-659225405023-eu-west-1" }
}
override_resource {
  target          = module.application.aws_kms_key.deployment_releases
  override_during = plan
  values          = { arn = "arn:aws:kms:eu-west-1:659225405023:key/44444444-4444-4444-8444-444444444444" }
}
override_resource {
  target          = module.application.aws_ssm_parameter.rescan_status
  override_during = plan
  values          = { arn = "arn:aws:ssm:eu-west-1:659225405023:parameter/hid/production/ops/daily-image-rescan" }
}
override_resource {
  target          = module.application.aws_secretsmanager_secret.cloudflare_analytics
  override_during = plan
  values          = { arn = "arn:aws:secretsmanager:eu-west-1:659225405023:secret:/hid/production/cloudflare-analytics-read-AbCdEf" }
}
override_resource {
  target          = module.application.aws_s3_bucket.rescan_reports
  override_during = plan
  values          = { arn = "arn:aws:s3:::hid-production-rescan-reports-659225405023-eu-west-1" }
}
override_resource {
  target          = module.application.aws_iam_role.rescan_status_writer
  override_during = plan
  values          = { arn = "arn:aws:iam::659225405023:role/hid-production-rescan-status-writer" }
}
override_resource {
  target          = module.application.aws_iam_role.release_read
  override_during = plan
  values          = { arn = "arn:aws:iam::659225405023:role/hid-staging-github-release-read" }
}

run "rescan_status_writer_is_one_workflow_and_one_parameter" {
  command = plan

  assert {
    condition = (
      module.application.operations_health_access.rescan_status_parameter == "/hid/production/ops/daily-image-rescan" &&
      module.application.operations_health_access.rescan_status_role == "hid-production-rescan-status-writer"
    )
    error_message = "The rescan writes /hid/production/ops/daily-image-rescan through hid-production-rescan-status-writer."
  }

  assert {
    condition = (
      length(module.application.operations_health_access.rescan_status_trust.Statement) == 1 &&
      module.application.operations_health_access.rescan_status_trust.Statement[0].Action == "sts:AssumeRoleWithWebIdentity" &&
      module.application.operations_health_access.rescan_status_trust.Statement[0].Principal == { Federated = "arn:aws:iam::659225405023:oidc-provider/token.actions.githubusercontent.com" } &&
      module.application.operations_health_access.rescan_status_trust.Statement[0].Condition == { StringEquals = {
        "token.actions.githubusercontent.com:aud"              = "sts.amazonaws.com"
        "token.actions.githubusercontent.com:sub"              = "repo:D-Eminence@182018869/hid-system@1317340803:ref:refs/heads/staging-novu-ci-20261005"
        "token.actions.githubusercontent.com:ref"              = "refs/heads/staging-novu-ci-20261005"
        "token.actions.githubusercontent.com:job_workflow_ref" = "D-Eminence/hid-system/.github/workflows/daily-image-rescan.yml@refs/heads/staging-novu-ci-20261005"
      } }
    )
    error_message = "Only daily-image-rescan.yml on staging-novu-ci-20261005 of hid-system may assume the writer role."
  }

  assert {
    condition = (
      length(module.application.operations_health_access.rescan_status_policy.Statement) == 2 &&
      module.application.operations_health_access.rescan_status_policy.Statement[0].Action == ["ssm:PutParameter"] &&
      module.application.operations_health_access.rescan_status_policy.Statement[0].Resource == "arn:aws:ssm:eu-west-1:659225405023:parameter/hid/production/ops/daily-image-rescan" &&
      module.application.operations_health_access.rescan_status_policy.Statement[1].Action == ["cloudwatch:PutMetricData"] &&
      module.application.operations_health_access.rescan_status_policy.Statement[1].Condition == { StringEquals = { "cloudwatch:namespace" = "HID/Ops" } }
    )
    error_message = "The writer may put that one parameter and HID/Ops metrics, nothing else."
  }

  # The private findings report: a second policy on the same role, write-only.
  assert {
    condition = (
      [for statement in module.application.operations_health_access.rescan_report_policy.Statement : statement.Sid] == ["WriteRescanReports", "EncryptRescanReports"] &&
      module.application.operations_health_access.rescan_report_policy.Statement[0].Action == ["s3:PutObject"] &&
      module.application.operations_health_access.rescan_report_policy.Statement[0].Resource == [
        "arn:aws:s3:::hid-production-rescan-reports-659225405023-eu-west-1/reports/daily/*",
        "arn:aws:s3:::hid-production-rescan-reports-659225405023-eu-west-1/reports/latest.json",
      ] &&
      module.application.operations_health_access.rescan_report_policy.Statement[1].Action == ["kms:GenerateDataKey"] &&
      module.application.operations_health_access.rescan_report_policy.Statement[1].Resource == "arn:aws:kms:eu-west-1:659225405023:key/44444444-4444-4444-8444-444444444444" &&
      module.application.operations_health_access.rescan_report_policy.Statement[1].Condition == { StringEquals = {
        "kms:ViaService"                   = "s3.eu-west-1.amazonaws.com"
        "kms:EncryptionContext:aws:s3:arn" = "arn:aws:s3:::hid-production-rescan-reports-659225405023-eu-west-1"
      } }
    )
    error_message = "The writer may put the dated reports and reports/latest.json, and encrypt through S3 for that bucket only."
  }

  assert {
    condition = alltrue([for statement in module.application.operations_health_access.rescan_report_policy.Statement :
      statement.Effect == "Allow" && !can(statement.NotAction) && !can(statement.NotResource) &&
      length(setintersection(toset(statement.Action), toset(["s3:GetObject", "s3:GetObjectVersion", "s3:ListBucket", "kms:Decrypt", "s3:*", "kms:*"]))) == 0
    ])
    error_message = "The writer must not read, list or decrypt the reports."
  }
}

run "identity_reads_only_what_the_health_page_shows" {
  command = plan

  assert {
    condition = (
      [for statement in module.application.operations_health_access.identity_read_policy.Statement : statement.Sid] == ["ReadAlarms", "ReadMetrics", "ReadServices", "ReadRescanStatus", "ReadBackupJobs", "ReadBudgets", "ListAbnormalityCodes"] &&
      module.application.operations_health_access.identity_read_policy.Statement[0].Resource == "arn:aws:cloudwatch:eu-west-1:659225405023:alarm:*" &&
      module.application.operations_health_access.identity_read_policy.Statement[2].Resource == "arn:aws:ecs:eu-west-1:659225405023:service/hid-production/*" &&
      module.application.operations_health_access.identity_read_policy.Statement[3].Resource == "arn:aws:ssm:eu-west-1:659225405023:parameter/hid/production/ops/daily-image-rescan" &&
      module.application.operations_health_access.identity_read_policy.Statement[5].Resource == "arn:aws:budgets::659225405023:budget/*"
    )
    error_message = "identity-api reads alarms, metrics, the hid-production services, the rescan parameter, backup jobs and budgets, scoped where AWS allows."
  }

  assert {
    condition = (
      [for statement in module.application.operations_health_access.identity_release_policy.Statement : statement.Sid] == ["ListReleaseReceipts", "ReadReleaseReceipts", "DecryptReleaseReceipts"] &&
      module.application.operations_health_access.identity_release_policy.Statement[0].Condition == { StringLike = { "s3:prefix" = ["production/releases/", "production/releases/*"] } } &&
      module.application.operations_health_access.identity_release_policy.Statement[1].Resource == "arn:aws:s3:::hid-staging-releases-659225405023-eu-west-1/production/releases/*" &&
      module.application.operations_health_access.identity_release_policy.Statement[2].Condition == { StringEquals = { "kms:ViaService" = "s3.eu-west-1.amazonaws.com" } }
    )
    error_message = "The Release card lists and reads only production/releases/ (not the release index), decrypting through S3 only."
  }

  # The abnormality breakdown comes from the AbnormalitiesByCode metric
  # (ListMetrics, then GetMetricData), so identity-api reads no log group:
  # no logs action at all, as before this page existed.
  assert {
    condition = (
      module.application.operations_health_access.identity_read_policy.Statement[6].Action == ["cloudwatch:ListMetrics"] &&
      module.application.operations_health_access.identity_read_policy.Statement[6].Resource == "*" &&
      length(flatten([for statement in module.application.operations_health_access.identity_read_policy.Statement : [for action in statement.Action : action if startswith(action, "logs:")]])) == 0 &&
      length(flatten([for statement in module.application.operations_health_access.identity_release_policy.Statement : [for action in statement.Action : action if startswith(action, "logs:")]])) == 0
    )
    error_message = "identity-api reads the abnormality breakdown with cloudwatch:ListMetrics and GetMetricData only; it must have no logs action (no Logs Insights, no log group reads)."
  }

  # The admin page's findings list: reports/latest.json only, decrypted
  # through S3 for the report bucket only.
  assert {
    condition = (
      [for statement in module.application.operations_health_access.identity_findings_policy.Statement : statement.Sid] == ["ReadRescanFindings", "DecryptRescanFindings"] &&
      module.application.operations_health_access.identity_findings_policy.Statement[0].Action == ["s3:GetObject"] &&
      module.application.operations_health_access.identity_findings_policy.Statement[0].Resource == "arn:aws:s3:::hid-production-rescan-reports-659225405023-eu-west-1/reports/latest.json" &&
      module.application.operations_health_access.identity_findings_policy.Statement[1].Action == ["kms:Decrypt"] &&
      module.application.operations_health_access.identity_findings_policy.Statement[1].Resource == "arn:aws:kms:eu-west-1:659225405023:key/44444444-4444-4444-8444-444444444444" &&
      module.application.operations_health_access.identity_findings_policy.Statement[1].Condition == { StringEquals = {
        "kms:ViaService"                   = "s3.eu-west-1.amazonaws.com"
        "kms:EncryptionContext:aws:s3:arn" = "arn:aws:s3:::hid-production-rescan-reports-659225405023-eu-west-1"
      } }
    )
    error_message = "identity-api reads only reports/latest.json of the findings report (no list, no dated reports), decrypting through S3 for that bucket only."
  }

  # Reads only.
  assert {
    condition = alltrue([for statement in concat(module.application.operations_health_access.identity_read_policy.Statement, module.application.operations_health_access.identity_release_policy.Statement, module.application.operations_health_access.identity_findings_policy.Statement) :
      statement.Effect == "Allow" && !can(statement.NotAction) && !can(statement.NotResource) &&
      alltrue([for action in statement.Action : can(regex("^[a-z0-9]+:(Describe|Get|List|View)[A-Za-z]*$", action)) || action == "kms:Decrypt"])
    ])
    error_message = "identity-api's operations grants must be reads only."
  }

  assert {
    condition     = module.application.operations_health_access.identity_https_egress
    error_message = "identity-api must reach api.cloudflare.com and the AWS APIs over 443 through the NAT gateway."
  }
}

run "rescan_reports_bucket_is_private_and_encrypted" {
  command = plan

  assert {
    condition = (
      module.application.operations_health_access.rescan_report_bucket == "hid-production-rescan-reports-659225405023-eu-west-1" &&
      module.application.rescan_report_store.bucket == "hid-production-rescan-reports-659225405023-eu-west-1" &&
      !module.application.rescan_report_store.force_destroy &&
      module.application.rescan_report_store.ownership == "BucketOwnerEnforced" &&
      module.application.rescan_report_store.public_access_block == {
        block_public_acls       = true
        block_public_policy     = true
        ignore_public_acls      = true
        restrict_public_buckets = true
      } &&
      module.application.rescan_report_store.versioning == "Enabled"
    )
    error_message = "The findings report bucket is hid-production-rescan-reports-659225405023-eu-west-1: owner-enforced, fully blocked from public access, versioned and never force-destroyed."
  }

  assert {
    condition = jsonencode(module.application.rescan_report_store.encryption) == jsonencode([{
      sse_algorithm      = "aws:kms"
      kms_master_key_id  = "arn:aws:kms:eu-west-1:659225405023:key/44444444-4444-4444-8444-444444444444"
      bucket_key_enabled = true
    }])
    error_message = "The findings report is encrypted with the release key (no new key) and a bucket key."
  }

  assert {
    condition = (
      [for rule in module.application.rescan_report_store.lifecycle : rule.id] == ["daily-90d", "latest-history", "abort-mpu", "daily-delete-markers"] &&
      alltrue([for rule in module.application.rescan_report_store.lifecycle : rule.status == "Enabled"]) &&
      module.application.rescan_report_store.lifecycle[0].prefix == "reports/daily/" &&
      module.application.rescan_report_store.lifecycle[0].expiration_days == 90 &&
      module.application.rescan_report_store.lifecycle[0].noncurrent_days == 1 &&
      module.application.rescan_report_store.lifecycle[1].prefix == "reports/latest.json" &&
      module.application.rescan_report_store.lifecycle[1].expiration_days == null &&
      module.application.rescan_report_store.lifecycle[1].noncurrent_days == 30 &&
      module.application.rescan_report_store.lifecycle[2].abort_multipart_days == 1 &&
      module.application.rescan_report_store.lifecycle[2].expiration_days == null &&
      module.application.rescan_report_store.lifecycle[3].prefix == "reports/daily/" &&
      module.application.rescan_report_store.lifecycle[3].delete_markers == true
    )
    error_message = "Dated reports expire after 90 days, earlier versions of reports/latest.json after 30, unfinished uploads after 1, and the delete markers expired dated reports leave are removed."
  }

  assert {
    condition = (
      [for statement in module.application.rescan_report_store.policy.Statement : statement.Sid] == ["DenyInsecureTransport", "RequireKmsWrites", "RequireReportKey", "ImmutableDailyReports", "DenyReadToWriters"] &&
      alltrue([for statement in module.application.rescan_report_store.policy.Statement : statement.Effect == "Deny" && statement.Principal == "*" && !can(statement.NotPrincipal) && !can(statement.NotAction) && !can(statement.NotResource)]) &&
      module.application.rescan_report_store.policy.Statement[0].Action == "s3:*" &&
      module.application.rescan_report_store.policy.Statement[0].Resource == [
        "arn:aws:s3:::hid-production-rescan-reports-659225405023-eu-west-1",
        "arn:aws:s3:::hid-production-rescan-reports-659225405023-eu-west-1/*",
      ] &&
      module.application.rescan_report_store.policy.Statement[0].Condition == { Bool = { "aws:SecureTransport" = "false" } } &&
      alltrue([for statement in slice(module.application.rescan_report_store.policy.Statement, 1, 4) : statement.Action == "s3:PutObject"]) &&
      module.application.rescan_report_store.policy.Statement[1].Resource == "arn:aws:s3:::hid-production-rescan-reports-659225405023-eu-west-1/*" &&
      module.application.rescan_report_store.policy.Statement[1].Condition == { StringNotEquals = { "s3:x-amz-server-side-encryption" = "aws:kms" } } &&
      module.application.rescan_report_store.policy.Statement[2].Resource == "arn:aws:s3:::hid-production-rescan-reports-659225405023-eu-west-1/*" &&
      module.application.rescan_report_store.policy.Statement[2].Condition == { StringNotEquals = { "s3:x-amz-server-side-encryption-aws-kms-key-id" = "arn:aws:kms:eu-west-1:659225405023:key/44444444-4444-4444-8444-444444444444" } } &&
      module.application.rescan_report_store.policy.Statement[3].Resource == "arn:aws:s3:::hid-production-rescan-reports-659225405023-eu-west-1/reports/daily/*" &&
      module.application.rescan_report_store.policy.Statement[3].Condition == { StringNotEquals = { "s3:if-none-match" = "*" } } &&
      module.application.rescan_report_store.policy.Statement[4].Action == "s3:GetObject*" &&
      module.application.rescan_report_store.policy.Statement[4].Resource == "arn:aws:s3:::hid-production-rescan-reports-659225405023-eu-west-1/*" &&
      module.application.rescan_report_store.policy.Statement[4].Condition == { ArnEquals = { "aws:PrincipalArn" = [
        "arn:aws:iam::659225405023:role/hid-production-rescan-status-writer",
        "arn:aws:iam::659225405023:role/hid-staging-github-release-read",
      ] } }
    )
    error_message = "The bucket policy only denies: plain HTTP to the bucket and its objects, writes without aws:kms or without the release key, overwriting a dated report, and reads of any object by the two GitHub roles."
  }
}

run "cloudflare_stays_out_of_the_task_until_both_tags_are_set" {
  command = plan

  assert {
    condition = (
      module.application.operations_health_access.cloudflare_secret_name == "/hid/production/cloudflare-analytics-read" &&
      !module.application.operations_health_access.cloudflare_configured &&
      length(module.application.operations_health_access.identity_environment_names) == 0 &&
      !contains(module.application.operations_health_access.identity_secret_names, "CLOUDFLARE_ANALYTICS_TOKEN") &&
      module.application.operations_health_access.cloudflare_token_from == null
    )
    error_message = "With no tags, the secret exists but identity-api gets no Cloudflare setting and no token."
  }
}

run "cloudflare_tags_bring_the_token" {
  command = plan

  variables {
    cloudflare_account_tag            = "0123456789abcdef0123456789abcdef"
    cloudflare_web_analytics_site_tag = "fedcba9876543210fedcba9876543210"
  }

  assert {
    condition = (
      module.application.operations_health_access.cloudflare_configured &&
      jsonencode(module.application.operations_health_access.identity_environment_names) == jsonencode(["CLOUDFLARE_ACCOUNT_TAG", "CLOUDFLARE_WEB_ANALYTICS_SITE_TAG"]) &&
      contains(module.application.operations_health_access.identity_secret_names, "CLOUDFLARE_ANALYTICS_TOKEN") &&
      module.application.operations_health_access.cloudflare_token_from == "arn:aws:secretsmanager:eu-west-1:659225405023:secret:/hid/production/cloudflare-analytics-read-AbCdEf"
    )
    error_message = "With both tags, identity-api gets the two tags and the token, the whole plain-text value of the secret."
  }
}

run "cloudflare_tags_are_checked" {
  command = plan

  variables {
    cloudflare_account_tag = "not-a-tag"
  }

  expect_failures = [var.cloudflare_account_tag]
}

run "production_alarms_and_publishers" {
  command = plan

  assert {
    condition = (
      toset(keys(module.operations.operations_health.sweeps)) == toset(["consultation-draft-sweep", "appointment-reminder-sweep", "outreach-retention-sweep", "patient-lifecycle-sweep", "verification-quota-prune"]) &&
      module.operations.operations_health.sweeps["patient-lifecycle-sweep"].period_seconds == 600 &&
      module.operations.operations_health.sweeps["consultation-draft-sweep"].period_seconds == 1800 &&
      module.operations.operations_health.sweeps["outreach-retention-sweep"].period_seconds == 10800 &&
      module.operations.operations_health.sweeps["verification-quota-prune"].missed == "hid-staging-verification-quota-prune-missed"
    )
    error_message = "The five monitored sweeps must have heartbeat alarms over three runs, at least 10 minutes."
  }

  assert {
    condition = (
      module.operations.operations_health.ops_metric_namespace == "HID/staging/Ops" &&
      module.operations.operations_health.rescan_metric == { namespace = "HID/Ops", name = "DailyImageRescanCompleted" } &&
      contains(module.operations.operations_health.alarms, "hid-staging-daily-image-rescan-missed") &&
      contains(module.operations.operations_health.alarms, "hid-staging-workload-issuer-errors") &&
      contains(module.operations.operations_health.alarms, "hid-staging-event-delivery-failed-terminal") &&
      contains(module.operations.operations_health.alarms, "hid-staging-ocr-worker-internal-errors") &&
      contains(module.operations.operations_health.alarms, "hid-staging-ocr-worker-startup-failed") &&
      contains(module.operations.operations_health.alarms, "hid-staging-ocr-worker-loop-errors") &&
      contains(module.operations.operations_health.alarms, "hid-staging-gateway-response-time-p95") &&
      length([for name in module.operations.operations_health.alarms : name if endswith(name, "-server-problems")]) == 8 &&
      contains(module.operations.operations_health.alarms, "hid-staging-support-api-server-problems") &&
      contains(module.operations.operations_health.alarms, "hid-staging-notification-api-server-problems") &&
      length(module.operations.operations_health.alarms) == 29 &&
      alltrue([for name in module.operations.operations_health.alarms : startswith(name, "hid-staging-")])
    )
    error_message = "Production keeps the hid-staging- alarm prefix and gets every operations-health alarm."
  }

  assert {
    condition = (
      module.operations.operations_health.database_event_subscription == "hid-staging-database-events" &&
      module.operations.operations_health.event_rules == ["hid-staging-backup-job-failed", "hid-staging-aws-health"]
    )
    error_message = "Production sends RDS events, failed backups and AWS Health events to the alerts topic."
  }
}

run "no_appointment_sweep_while_appointments_are_off" {
  command = plan

  variables {
    appointments_enabled = false
  }

  assert {
    condition     = !contains(keys(module.operations.operations_health.sweeps), "appointment-reminder-sweep") && length(module.operations.operations_health.sweeps) == 4
    error_message = "The appointment reminder sweep does not run, so it has no heartbeat alarm, while appointments are off."
  }
}

run "not_before_the_production_runtime" {
  command = plan

  # The stack before the cutover: the old cluster, no automation.
  variables {
    activate_production_runtime     = false
    ecs_migration_phase             = "legacy"
    enable_deployment_automation    = false
    deployment_automation_bootstrap = false
  }

  assert {
    condition = (
      module.application.operations_health_access == null &&
      module.application.rescan_report_store == null &&
      !contains(module.operations.operations_health.alarms, "hid-staging-daily-image-rescan-missed")
    )
    error_message = "Outside the production runtime there is no rescan parameter, writer role, findings report bucket, Cloudflare secret, read grant or rescan alarm."
  }
}

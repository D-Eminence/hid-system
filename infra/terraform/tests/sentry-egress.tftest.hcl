mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
      arn        = "arn:aws:iam::123456789012:root"
      user_id    = "123456789012"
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

  # Known key ARNs at plan time, so the execution roles' decrypt lists can be checked.
  mock_resource "aws_kms_key" {
    override_during = plan
    defaults = {
      arn = "arn:aws:kms:eu-west-1:123456789012:key/00000000-0000-0000-0000-000000000000"
    }
  }

  mock_resource "aws_api_gateway_rest_api" {
    override_during = plan
    defaults = {
      id            = "abc123"
      execution_arn = "arn:aws:execute-api:eu-west-1:123456789012:abc123"
    }
  }
}

mock_provider "awscc" {}

# event-dispatcher and ocr-worker report errors to Sentry but call no internal
# load balancer, so the general provider_https rule does not cover them. Each
# gets its own 443 rule (Sentry has no fixed IPs) when it has a Sentry DSN,
# whatever the AI switches say. Without a DSN it gets none, unless ocr-worker
# holds the Claude key, and then the one rule is its Claude API rule.
variables {
  expected_account_id      = "123456789012"
  environment              = "production"
  availability_zones       = ["eu-west-1a", "eu-west-1b", "eu-west-1c"]
  public_subnet_cidrs      = ["10.40.0.0/24", "10.40.1.0/24", "10.40.2.0/24"]
  application_subnet_cidrs = ["10.40.10.0/24", "10.40.11.0/24", "10.40.12.0/24"]
  database_subnet_cidrs    = ["10.40.20.0/24", "10.40.21.0/24", "10.40.22.0/24"]
  enable_database          = true
  enable_runtime           = true
  enable_ingress           = true
  rds_ca_bundle_base64     = "dGVzdC1jYS1idW5kbGU="
  regional_certificate_arn = "arn:aws:acm:eu-west-1:123456789012:certificate/11111111-1111-1111-1111-111111111111"
  internal_certificate_arn = "arn:aws:acm:eu-west-1:123456789012:certificate/22222222-2222-2222-2222-222222222222"
  cloudflare_origin_secret = "0123456789abcdef0123456789abcdef"
  migration_image_uri      = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/production/hid/ehr-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  image_uris = {
    identity-api        = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/production/hid/identity-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    ehr-api             = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/production/hid/ehr-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    lab-api             = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/production/hid/lab-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    pharmacy-api        = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/production/hid/pharmacy-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    ocr-api             = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/production/hid/ocr-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    ocr-worker          = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/production/hid/ocr-worker@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    outreach-api        = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/production/hid/outreach-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    notification-api    = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/production/hid/notification-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    notification-worker = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/production/hid/notification-worker@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    event-dispatcher    = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/production/hid/event-dispatcher@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    gateway             = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/production/hid/gateway@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  }
  enable_ai                        = true
  ai_generation_provider           = "anthropic"
  ai_allow_anthropic_us_processing = true
  anthropic_secret_arn             = "arn:aws:secretsmanager:eu-west-1:123456789012:secret:/hid/production/anthropic-ABCDEF"
  anthropic_secret_kms_key_arn     = "arn:aws:kms:eu-west-1:123456789012:key/33333333-3333-3333-3333-333333333333"
  ocr_ai_us_processing_approved    = true
  sentry_dsns = {
    event-dispatcher = "https://0123456789abcdef@o1.ingest.de.sentry.io/11"
    ocr-worker       = "https://fedcba9876543210@o1.ingest.de.sentry.io/12"
  }
}

run "both_workers_can_reach_sentry_with_the_claude_api_on" {
  command = plan

  assert {
    condition = jsonencode(module.application.error_reporting_https_egress) == jsonencode({
      event-dispatcher = "tcp/443-443 0.0.0.0/0"
      ocr-worker       = "tcp/443-443 0.0.0.0/0"
    })
    error_message = "event-dispatcher and ocr-worker, and only they, need a Sentry rule: HTTPS out on 443 only."
  }

  assert {
    condition = jsonencode(module.application.worker_https_egress) == jsonencode({
      event-dispatcher = "event-dispatcher to Sentry error reporting (no fixed IPs)"
      ocr-worker       = "ocr-worker to Sentry error reporting (no fixed IPs)"
    })
    error_message = "With a DSN, the one 443 rule of each worker is described as its Sentry rule."
  }

  assert {
    condition = (
      !contains(module.application.anthropic_runtime_access.general_https_workloads, "event-dispatcher") &&
      !contains(module.application.anthropic_runtime_access.general_https_workloads, "ocr-worker") &&
      !contains(module.application.anthropic_runtime_access.general_https_workloads, "gateway") &&
      contains(module.application.anthropic_runtime_access.general_https_workloads, "ehr-api")
    )
    error_message = "The API callers keep provider_https; the two workers must not get a second identical rule from it."
  }

  assert {
    condition     = jsonencode(module.application.anthropic_runtime_access.https_egress_workloads) == jsonencode(["ocr-worker"])
    error_message = "With the Claude API on, ocr-worker reaches it through its Sentry rule; no second rule is planned."
  }
}

run "ocr_worker_keeps_sentry_without_the_ocr_approval" {
  command = plan

  variables {
    ocr_ai_us_processing_approved = false
  }

  assert {
    condition     = jsonencode(keys(module.application.error_reporting_https_egress)) == jsonencode(["event-dispatcher", "ocr-worker"])
    error_message = "Withdrawing the OCR approval must not cut ocr-worker off from Sentry."
  }

  assert {
    condition = (
      length(module.application.anthropic_runtime_access.https_egress_workloads) == 0 &&
      length(module.application.ai_generation_configuration.ocr_secret_fields) == 0 &&
      module.application.anthropic_runtime_access.ocr_worker_ai_environment.OCR_AI_MODE == "off"
    )
    error_message = "Without the OCR approval ocr-worker gets no Claude key and AI mode stays off; the Sentry rule is not a Claude grant."
  }
}

run "ocr_worker_keeps_sentry_with_ai_off" {
  command = plan

  variables {
    enable_ai                     = false
    ocr_ai_us_processing_approved = false
    anthropic_secret_arn          = ""
    anthropic_secret_kms_key_arn  = ""
  }

  assert {
    condition     = jsonencode(keys(module.application.error_reporting_https_egress)) == jsonencode(["event-dispatcher", "ocr-worker"])
    error_message = "event-dispatcher always, and ocr-worker with the Claude API off, keep HTTPS out to Sentry."
  }

  assert {
    condition = (
      length(module.application.anthropic_runtime_access.https_egress_workloads) == 0 &&
      length(module.application.ai_generation_configuration.ocr_secret_fields) == 0
    )
    error_message = "With AI off no workload holds the Claude key."
  }
}

run "no_new_egress_without_a_dsn" {
  command = plan

  # Staging today: no DSNs and no OCR approval.
  variables {
    sentry_dsns                   = {}
    ocr_ai_us_processing_approved = false
  }

  assert {
    condition     = length(module.application.error_reporting_https_egress) == 0 && length(module.application.worker_https_egress) == 0
    error_message = "A worker with no Sentry DSN and no Claude key must get no internet rule."
  }
}

run "only_the_worker_with_a_dsn_gets_a_sentry_rule" {
  command = plan

  variables {
    sentry_dsns = {
      event-dispatcher = "https://0123456789abcdef@o1.ingest.de.sentry.io/11"
    }
  }

  assert {
    condition = jsonencode(module.application.worker_https_egress) == jsonencode({
      event-dispatcher = "event-dispatcher to Sentry error reporting (no fixed IPs)"
      ocr-worker       = "ocr-worker to the Claude API (api.anthropic.com)"
    })
    error_message = "event-dispatcher gets its Sentry rule; ocr-worker, with no DSN, keeps only its Claude API rule, unchanged."
  }

  assert {
    condition     = jsonencode(keys(module.application.error_reporting_https_egress)) == jsonencode(["event-dispatcher"])
    error_message = "Only a worker with a DSN counts as having a Sentry rule."
  }
}

run "no_sentry_rule_without_the_runtime" {
  command = plan

  variables {
    enable_runtime = false
    enable_ingress = false
  }

  assert {
    condition     = length(module.application.error_reporting_https_egress) == 0
    error_message = "No workload security group exists before the runtime gate, so no Sentry rule either."
  }
}

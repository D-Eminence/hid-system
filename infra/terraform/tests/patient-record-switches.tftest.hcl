mock_provider "aws" {
  # Known at plan time, so that the plan renders every container definition.
  mock_resource "aws_kms_key" {
    override_during = plan
    defaults = {
      key_id = "00000000-0000-0000-0000-000000000000"
      arn    = "arn:aws:kms:eu-west-1:123456789012:key/00000000-0000-0000-0000-000000000000"
    }
  }
  mock_resource "aws_s3_bucket" {
    override_during = plan
    defaults = {
      id  = "fixture-bucket"
      arn = "arn:aws:s3:::fixture-bucket"
    }
  }
  mock_resource "aws_secretsmanager_secret" {
    override_during = plan
    defaults        = { arn = "arn:aws:secretsmanager:eu-west-1:123456789012:secret:fixture" }
  }
  mock_resource "aws_cloudwatch_event_bus" {
    override_during = plan
    defaults        = { arn = "arn:aws:events:eu-west-1:123456789012:event-bus/fixture" }
  }
  mock_resource "aws_sqs_queue" {
    override_during = plan
    defaults = {
      url = "https://sqs.eu-west-1.amazonaws.com/123456789012/fixture"
      arn = "arn:aws:sqs:eu-west-1:123456789012:fixture"
    }
  }
  mock_resource "aws_lb" {
    override_during = plan
    defaults = {
      arn_suffix = "app/fixture/id"
      arn        = "arn:aws:elasticloadbalancing:eu-west-1:123456789012:loadbalancer/app/fixture/id"
    }
  }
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

  mock_resource "aws_api_gateway_rest_api" {
    override_during = plan
    defaults = {
      id            = "abc123"
      execution_arn = "arn:aws:execute-api:eu-west-1:123456789012:abc123"
    }
  }
}

mock_provider "awscc" {}

override_resource {
  target          = module.application.aws_lb_target_group.gateway[0]
  override_during = plan
  values = {
    arn_suffix = "targetgroup/legacy-gateway/id"
    arn        = "arn:aws:elasticloadbalancing:eu-west-1:123456789012:targetgroup/legacy-gateway/id"
  }
}
override_resource {
  target          = module.application.aws_lb_target_group.production_gateway[0]
  override_during = plan
  values = {
    arn_suffix = "targetgroup/production-gateway/id"
    arn        = "arn:aws:elasticloadbalancing:eu-west-1:123456789012:targetgroup/production-gateway/id"
  }
}

# The Lex bot and alias IDs come from the support bot's CloudFormation stack.
# Known synthetic values let the plan render the support-api containers.
override_resource {
  target          = module.support_bot[0].aws_cloudformation_stack.support
  override_during = plan
  values = {
    outputs = {
      BotId    = "SUPPORTBOT"
      AliasId  = "SUPPORTALS"
      AliasArn = "arn:aws:lex:eu-west-1:123456789012:bot-alias/SUPPORTBOT/SUPPORTALS"
    }
  }
}

mock_provider "external" {
  mock_data "external" {
    defaults = { result = { valid = "true" } }
  }
}

variables {
  expected_account_id           = "123456789012"
  environment                   = "production"
  staging_mode                  = "sleep"
  staging_worker_min_capacity   = 1
  availability_zones            = ["eu-west-1a", "eu-west-1b"]
  public_subnet_cidrs           = ["10.30.0.0/24", "10.30.1.0/24"]
  application_subnet_cidrs      = ["10.30.10.0/24", "10.30.11.0/24"]
  database_subnet_cidrs         = ["10.30.20.0/24", "10.30.21.0/24"]
  enable_database               = true
  enable_runtime                = true
  enable_ingress                = true
  enable_backup_plan            = false
  staging_novu_api_url          = "https://eu.api.novu.co"
  notification_delivery_profile = "email-sms-brevo"
  enable_ai                     = true
  ai_allow_eu_processing        = true
  enable_support_bot            = true
  support_contact               = "mailto:support@example.invalid"
  support_faqs = {
    Help = {
      utterances = ["I need help", "How do I get help"]
      answer     = "Public: https://www.staging.healthidentitydirectory.com/about Patient: https://staging.healthidentitydirectory.com/sign-in"
    }
  }
  rds_ca_bundle_base64     = "dGVzdC1jYS1idW5kbGU="
  regional_certificate_arn = "arn:aws:acm:eu-west-1:123456789012:certificate/11111111-1111-1111-1111-111111111111"
  internal_certificate_arn = "arn:aws:acm:eu-west-1:123456789012:certificate/22222222-2222-2222-2222-222222222222"
  cloudflare_origin_secret = "0123456789abcdef0123456789abcdef"
  migration_image_uri      = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/ehr-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  image_uris = {
    identity-api        = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/identity-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    ehr-api             = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/ehr-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    lab-api             = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/lab-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    pharmacy-api        = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/pharmacy-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    ocr-api             = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/ocr-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    ocr-worker          = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/ocr-worker@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    outreach-api        = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/outreach-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    notification-api    = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/notification-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    notification-worker = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/notification-worker@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    event-dispatcher    = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/event-dispatcher@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    support-api         = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/support-api@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    gateway             = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/gateway@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  }
  promote_existing_staging                  = true
  use_existing_secrets                      = true
  production_workload_token_agent_image_uri = "123456789012.dkr.ecr.eu-west-1.amazonaws.com/staging/hid/identity-api@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  activate_production_runtime               = true
  production_hosts = {
    admin    = "admin.healthidentitydirectory.com"
    web      = "healthidentitydirectory.com"
    ehr      = "ehr.healthidentitydirectory.com"
    lab      = "lab.healthidentitydirectory.com"
    pharmacy = "pharmacy.healthidentitydirectory.com"
    ocr      = "migrate.healthidentitydirectory.com"
    outreach = "outreach.healthidentitydirectory.com"
    public   = "www.healthidentitydirectory.com"
    api      = "api.healthidentitydirectory.com"
  }
  production_api_certificate_arn = "arn:aws:acm:eu-west-1:123456789012:certificate/33333333-3333-3333-3333-333333333333"
  # Production\'s phase: both task definition families exist, as they do there.
  ecs_migration_phase = "retired"
}

# Records patients add, their files, and card links (hid-system #481, 0185 to
# 0187; each service's src/config/environment.ts):
#   ehr-api           PATIENT_ENTRIES_ENABLED      true | false, default true
#   ehr-api           PATIENT_ENTRY_FILES_ENABLED  true | false, default false
#   identity-api      CARD_LINKS_ENABLED           true | false, default true
#   ehr-api           CARD_LINKS_ENABLED           true | false, default true
#   notification-api  CARD_LINKS_ENABLED           true | false, default true
# Because an absent key means on for two of the three, each is always written.
# Every run compares the complete list of these settings in the registered task
# definitions, so one that is lost, doubled, on a wrong service or in one family
# only fails here.
run "patient_record_switches_explicitly_off_by_default" {
  command = plan

  assert {
    condition = alltrue([for family in ["legacy", "production"] :
      jsonencode(module.application.patient_record_feature_settings[family]) == jsonencode([
        "ehr-api CARD_LINKS_ENABLED=false",
        "ehr-api PATIENT_ENTRIES_ENABLED=false",
        "ehr-api PATIENT_ENTRY_FILES_ENABLED=false",
        "identity-api CARD_LINKS_ENABLED=false",
        "notification-api CARD_LINKS_ENABLED=false",
      ])
    ])
    error_message = "Without any input the five settings must be written as \"false\" in both families, and nowhere else: without a key the added records and card links are on."
  }
}

run "patient_record_switches_production_values" {
  command = plan

  # The values production.tfvars sets, read from the file itself.
  variables {
    patient_entries_enabled     = regex("(?m)^patient_entries_enabled\\s*=\\s*(true|false)\\s*$", file("environments/production.tfvars"))[0] == "true"
    patient_entry_files_enabled = regex("(?m)^patient_entry_files_enabled\\s*=\\s*(true|false)\\s*$", file("environments/production.tfvars"))[0] == "true"
    card_links_services_enabled = regex("(?m)^card_links_services_enabled\\s*=\\s*(true|false)\\s*$", file("environments/production.tfvars"))[0] == "true"
    card_links_enabled          = regex("(?m)^card_links_enabled\\s*=\\s*(true|false)\\s*$", file("environments/production.tfvars"))[0] == "true"
  }

  assert {
    condition = alltrue([for key in ["patient_entries_enabled", "patient_entry_files_enabled", "card_links_services_enabled", "card_links_enabled"] :
      length(regexall("(?m)^${key}\\s*=", file("environments/production.tfvars"))) == 1
    ]) && !var.patient_entries_enabled && !var.patient_entry_files_enabled && !var.card_links_services_enabled && !var.card_links_enabled
    error_message = "environments/production.tfvars must set each of the four inputs exactly once, all false until its own reviewed commit."
  }

  assert {
    condition = alltrue([for family in ["legacy", "production"] :
      jsonencode(module.application.patient_record_feature_settings[family]) == jsonencode([
        "ehr-api CARD_LINKS_ENABLED=false",
        "ehr-api PATIENT_ENTRIES_ENABLED=false",
        "ehr-api PATIENT_ENTRY_FILES_ENABLED=false",
        "identity-api CARD_LINKS_ENABLED=false",
        "notification-api CARD_LINKS_ENABLED=false",
      ])
    ])
    error_message = "Production must write the five settings, each \"false\", until its own reviewed commit."
  }
}

run "card_link_services_first" {
  command = plan
  variables { card_links_services_enabled = true }

  assert {
    condition = alltrue([for family in ["legacy", "production"] :
      jsonencode(module.application.patient_record_feature_settings[family]) == jsonencode([
        "ehr-api CARD_LINKS_ENABLED=true",
        "ehr-api PATIENT_ENTRIES_ENABLED=false",
        "ehr-api PATIENT_ENTRY_FILES_ENABLED=false",
        "identity-api CARD_LINKS_ENABLED=false",
        "notification-api CARD_LINKS_ENABLED=true",
      ])
    ])
    error_message = "card_links_services_enabled alone must turn ehr-api and notification-api on and keep identity-api, which sends the links, off."
  }
}

run "patient_entries_without_files" {
  command = plan
  variables { patient_entries_enabled = true }

  assert {
    condition = alltrue([for family in ["legacy", "production"] :
      jsonencode(module.application.patient_record_feature_settings[family]) == jsonencode([
        "ehr-api CARD_LINKS_ENABLED=false",
        "ehr-api PATIENT_ENTRIES_ENABLED=true",
        "ehr-api PATIENT_ENTRY_FILES_ENABLED=false",
        "identity-api CARD_LINKS_ENABLED=false",
        "notification-api CARD_LINKS_ENABLED=false",
      ])
    ])
    error_message = "patient_entries_enabled alone must turn the added records on, and neither their files nor card links."
  }
}

run "patient_record_switches_all_on" {
  command = plan
  variables {
    patient_entries_enabled     = true
    patient_entry_files_enabled = true
    card_links_services_enabled = true
    card_links_enabled          = true
  }

  assert {
    condition = alltrue([for family in ["legacy", "production"] :
      jsonencode(module.application.patient_record_feature_settings[family]) == jsonencode([
        "ehr-api CARD_LINKS_ENABLED=true",
        "ehr-api PATIENT_ENTRIES_ENABLED=true",
        "ehr-api PATIENT_ENTRY_FILES_ENABLED=true",
        "identity-api CARD_LINKS_ENABLED=true",
        "notification-api CARD_LINKS_ENABLED=true",
      ])
    ])
    error_message = "With all four inputs on every setting must be exactly \"true\", the only other spelling the services accept."
  }
}

run "reject_card_links_without_their_services" {
  command = plan
  variables { card_links_enabled = true }
  expect_failures = [terraform_data.deployment_guard]
}

run "reject_files_without_patient_entries" {
  command = plan
  variables { patient_entry_files_enabled = true }
  expect_failures = [terraform_data.deployment_guard]
}

run "other_environments_leave_patient_record_switches_alone" {
  command = plan

  assert {
    condition = !var.patient_entries_enabled && !var.patient_entry_files_enabled && !var.card_links_services_enabled && !var.card_links_enabled && length(fileset("environments", "*.tfvars")) >= 3 && alltrue(flatten([
      for name in fileset("environments", "*.tfvars") : [
        for key in ["patient_entries_enabled", "patient_entry_files_enabled", "card_links_services_enabled", "card_links_enabled"] :
        length(regexall("(?m)^\\s*${key}\\s*=", file("environments/${name}"))) == 0
      ] if name != "production.tfvars"
    ]))
    error_message = "Only production's inputs may set these switches; everywhere else the defaults write \"false\"."
  }
}

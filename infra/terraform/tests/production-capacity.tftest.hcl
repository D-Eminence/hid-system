# Room for many people signing up at once (owner, 28 December 2026): the floors
# and ceilings set by hand in AWS on 18 December 2026 live in
# environments/production.tfvars, so an apply keeps them. The values here are
# the same; test_production_capacity.py checks the tfvars file itself.
mock_provider "aws" {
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
    defaults = { region = "eu-west-1" }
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
  ecs_migration_phase            = "retired"
  production_capacity = {
    identity-api = { min = 2, max = 6 }
    gateway      = { min = 2, max = 6 }
    ehr-api      = { min = 2, max = 4 }
    ocr-worker   = { min = 1, max = 4 }
  }
  production_connection_budget = 152
}

run "sign_up_services_keep_their_room" {
  command = plan

  assert {
    condition = alltrue([
      for name, capacity in output.runtime_capacity_configuration : (
        capacity.desired_count == lookup({ identity-api = 2, gateway = 2, ehr-api = 2 }, name, 1) &&
        capacity.max_capacity == lookup({ identity-api = 6, gateway = 6, ehr-api = 4, ocr-worker = 4 }, name, 2)
      )
    ])
    error_message = "The named services keep their raised room; every other service stays at one task and a ceiling of two."
  }

  assert {
    condition     = alltrue([for name, count in output.ecs_migration_configuration.production_desired_counts : count == lookup({ identity-api = 2, gateway = 2, ehr-api = 2 }, name, 1)])
    error_message = "The running services must start from the same floors as their scaling."
  }

  assert {
    condition     = local.normal_database_connection_demand == 152 && local.allowed_database_connections == 152
    error_message = "All services at their ceilings may open exactly the approved 152 database connections."
  }

  assert {
    condition     = local.profile.database_connection_budget == 120
    error_message = "The connections alarm must keep the profile's budget, so it still warns above 102."
  }
}

run "without_the_setting_production_is_one_to_two" {
  command = plan

  variables {
    production_capacity          = {}
    production_connection_budget = null
  }

  assert {
    condition     = alltrue([for name, capacity in output.runtime_capacity_configuration : capacity.desired_count == 1 && capacity.max_capacity == 2]) && local.normal_database_connection_demand == 98
    error_message = "Leaving the setting out must keep the promoted baseline."
  }
}

run "ceilings_past_the_usual_budget_need_the_approved_one" {
  command = plan

  variables {
    production_connection_budget = null
  }

  expect_failures = [terraform_data.deployment_guard]
}

run "ceilings_past_the_approved_budget_are_refused" {
  command = plan

  variables {
    production_capacity = {
      identity-api = { min = 2, max = 7 }
      gateway      = { min = 2, max = 6 }
      ehr-api      = { min = 2, max = 4 }
      ocr-worker   = { min = 1, max = 4 }
    }
  }

  expect_failures = [terraform_data.deployment_guard]
}

run "budget_past_the_emergency_one_is_refused" {
  command = plan

  variables {
    production_connection_budget = 181
  }

  expect_failures = [terraform_data.deployment_guard]
}

run "unknown_service_is_refused" {
  command = plan

  variables {
    production_capacity = { identity = { min = 2, max = 6 } }
  }

  expect_failures = [terraform_data.deployment_guard]
}

run "floor_above_ceiling_is_refused" {
  command = plan

  variables {
    production_capacity = { identity-api = { min = 3, max = 2 } }
  }

  expect_failures = [var.production_capacity]
}

run "standalone_environments_cannot_use_it" {
  command = plan

  variables {
    environment                 = "staging"
    staging_mode                = "economy"
    promote_existing_staging    = false
    activate_production_runtime = false
    enable_runtime              = false
    enable_ingress              = false
    ecs_migration_phase         = "legacy"
  }

  expect_failures = [terraform_data.deployment_guard]
}

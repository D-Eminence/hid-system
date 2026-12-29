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

  mock_resource "aws_api_gateway_rest_api" {
    override_during = plan
    defaults = {
      id            = "abc123"
      execution_arn = "arn:aws:execute-api:eu-west-1:123456789012:abc123"
    }
  }
}

mock_provider "awscc" {}

# Records patients add, their files, and card links (hid-system #481, 0185 to
# 0187; each service's src/config/environment.ts):
#   ehr-api           PATIENT_ENTRIES_ENABLED      true | false, default true
#   ehr-api           PATIENT_ENTRY_FILES_ENABLED  true | false, default false
#   identity-api      CARD_LINKS_ENABLED           true | false, default true
#   ehr-api           CARD_LINKS_ENABLED           true | false, default true
#   notification-api  CARD_LINKS_ENABLED           true | false, default true
# Because an absent key means on for two of the three, each is always written.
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
}

run "patient_record_switches_explicitly_off_by_default" {
  command = plan

  assert {
    condition = module.application.patient_record_feature_environment["ehr-api"] == {
      PATIENT_ENTRIES_ENABLED     = "false"
      PATIENT_ENTRY_FILES_ENABLED = "false"
      CARD_LINKS_ENABLED          = "false"
    }
    error_message = "ehr-api must receive all three switches as \"false\": without a key it has the added records and card links on."
  }

  assert {
    condition = alltrue([for name in ["identity-api", "notification-api"] :
      module.application.patient_record_feature_environment[name] == { CARD_LINKS_ENABLED = "false" }
    ])
    error_message = "identity-api and notification-api must receive CARD_LINKS_ENABLED=false, and neither of the other two."
  }

  assert {
    condition = alltrue([for name, environment in module.application.patient_record_feature_environment :
      length(environment) == 0 if !contains(["identity-api", "ehr-api", "notification-api"], name)
    ])
    error_message = "No other container may receive one of these switches."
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
    condition = alltrue(flatten([for name, environment in module.application.patient_record_feature_environment :
      [for value in values(environment) : value == "false"]
      ])) && sum([for name, environment in module.application.patient_record_feature_environment :
      length(environment)
    ]) == 5
    error_message = "Production must write the five keys (three on ehr-api, one each on identity-api and notification-api), each \"false\"."
  }
}

run "card_link_services_first" {
  command = plan

  variables { card_links_services_enabled = true }

  assert {
    condition = (
      module.application.patient_record_feature_environment["notification-api"] == { CARD_LINKS_ENABLED = "true" } &&
      module.application.patient_record_feature_environment["ehr-api"]["CARD_LINKS_ENABLED"] == "true" &&
      module.application.patient_record_feature_environment["identity-api"] == { CARD_LINKS_ENABLED = "false" }
    )
    error_message = "card_links_services_enabled alone must turn ehr-api and notification-api on and keep identity-api, which sends the links, off."
  }

  assert {
    condition = (
      module.application.patient_record_feature_environment["ehr-api"]["PATIENT_ENTRIES_ENABLED"] == "false" &&
      module.application.patient_record_feature_environment["ehr-api"]["PATIENT_ENTRY_FILES_ENABLED"] == "false"
    )
    error_message = "Card links must not turn the added records or their files on."
  }
}

run "patient_entries_without_files" {
  command = plan

  variables { patient_entries_enabled = true }

  assert {
    condition = (
      module.application.patient_record_feature_environment["ehr-api"] == {
        PATIENT_ENTRIES_ENABLED     = "true"
        PATIENT_ENTRY_FILES_ENABLED = "false"
        CARD_LINKS_ENABLED          = "false"
      } &&
      alltrue([for name in ["identity-api", "notification-api"] :
        module.application.patient_record_feature_environment[name] == { CARD_LINKS_ENABLED = "false" }
      ])
    )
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
    condition = (
      module.application.patient_record_feature_environment["ehr-api"] == {
        PATIENT_ENTRIES_ENABLED     = "true"
        PATIENT_ENTRY_FILES_ENABLED = "true"
        CARD_LINKS_ENABLED          = "true"
      } &&
      alltrue([for name in ["identity-api", "notification-api"] :
        module.application.patient_record_feature_environment[name] == { CARD_LINKS_ENABLED = "true" }
      ])
    )
    error_message = "With all four inputs on every key must be exactly \"true\", the only other spelling the services accept."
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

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

# Staff features built behind service settings (hid-system
# staging-novu-ci-20261005: identity-api at 4c843270, ehr-api, lab-api and
# pharmacy-api at 06f98040). Each service parses its own setting and is off
# by default:
#   identity-api  STAFF_FACILITY_SELECTION_MODE            off | keep | ask (0129)
#   lab-api       OWN_WORK_PATIENT_CARD_ENABLED           true | false (0124, 0133 D4)
#   pharmacy-api  OWN_WORK_PATIENT_CARD_ENABLED           true | false (0124, 0133 D4)
#   ehr-api       PRESCRIPTION_DISPENSING_DETAILS_ENABLED true | false (0125)
#   pharmacy-api  PRESCRIPTION_DISPENSING_DETAILS_ENABLED true | false (0125)
#   identity-api  STAFF_OPEN_PATIENT_ENABLED              true | false (SX-8, 0140)
# Department go-live switches, the same pattern (true | false, default false):
#   identity-api  APPOINTMENTS_ENABLED        (0155, 0156)
#   ehr-api       APPOINTMENTS_ENABLED
#   ehr-api       COMMERCIAL_BILLING_ENABLED  (0157-0162)
#   pharmacy-api  COMMERCIAL_BILLING_ENABLED
#   ehr-api       ED_BOARD_ENABLED            (0163, 0164)
# Held settings (PRESCRIPTION_REFILLS_ENABLED, COMMERCIAL_PAY_BEFORE_ENABLED,
# COMMERCIAL_ONLINE_PAYMENT_ENABLED, OFFLINE_ESCROW_ENABLED,
# OFFLINE_ESCROW_KEYS) are never written, whatever the inputs.
# Off writes nothing, so the default plan changes no task definition.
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

run "staff_features_off_by_default" {
  command = plan

  assert {
    condition = alltrue([for name, environment in module.application.staff_feature_environment :
      length(environment) == 0
    ])
    error_message = "With every staff feature off no container may receive STAFF_FACILITY_SELECTION_MODE, OWN_WORK_PATIENT_CARD_ENABLED, PRESCRIPTION_DISPENSING_DETAILS_ENABLED or STAFF_OPEN_PATIENT_ENABLED."
  }
}

run "staff_features_production_values" {
  command = plan

  # The values production.tfvars sets, read from the file itself.
  variables {
    staff_facility_selection_mode           = regex("(?m)^staff_facility_selection_mode\\s*=\\s*\"([a-z]+)\"\\s*$", file("environments/production.tfvars"))[0]
    own_work_patient_card_enabled           = regex("(?m)^own_work_patient_card_enabled\\s*=\\s*(true|false)\\s*$", file("environments/production.tfvars"))[0] == "true"
    prescription_dispensing_details_enabled = regex("(?m)^prescription_dispensing_details_enabled\\s*=\\s*(true|false)\\s*$", file("environments/production.tfvars"))[0] == "true"
    staff_open_patient_enabled              = regex("(?m)^staff_open_patient_enabled\\s*=\\s*(true|false)\\s*$", file("environments/production.tfvars"))[0] == "true"
  }

  assert {
    condition = alltrue([for key in ["staff_facility_selection_mode", "own_work_patient_card_enabled", "prescription_dispensing_details_enabled", "staff_open_patient_enabled"] :
      length(regexall("(?m)^${key}\\s*=", file("environments/production.tfvars"))) == 1
    ]) && var.staff_facility_selection_mode == "keep" && var.own_work_patient_card_enabled && var.prescription_dispensing_details_enabled && var.staff_open_patient_enabled
    error_message = "environments/production.tfvars must set each staff feature exactly once: staff_facility_selection_mode = \"keep\", own_work_patient_card_enabled = true, prescription_dispensing_details_enabled = true, staff_open_patient_enabled = true."
  }

  assert {
    condition = module.application.staff_feature_environment["identity-api"] == {
      STAFF_FACILITY_SELECTION_MODE = "keep"
      STAFF_OPEN_PATIENT_ENABLED    = "true"
    }
    error_message = "identity-api must receive STAFF_FACILITY_SELECTION_MODE=keep and STAFF_OPEN_PATIENT_ENABLED=true, and no other staff feature."
  }

  assert {
    condition     = module.application.staff_feature_environment["lab-api"] == { OWN_WORK_PATIENT_CARD_ENABLED = "true" }
    error_message = "lab-api must receive OWN_WORK_PATIENT_CARD_ENABLED=true only."
  }

  assert {
    condition = module.application.staff_feature_environment["pharmacy-api"] == {
      OWN_WORK_PATIENT_CARD_ENABLED           = "true"
      PRESCRIPTION_DISPENSING_DETAILS_ENABLED = "true"
    }
    error_message = "pharmacy-api must receive OWN_WORK_PATIENT_CARD_ENABLED=true and PRESCRIPTION_DISPENSING_DETAILS_ENABLED=true."
  }

  assert {
    condition     = module.application.staff_feature_environment["ehr-api"] == { PRESCRIPTION_DISPENSING_DETAILS_ENABLED = "true" }
    error_message = "ehr-api must receive PRESCRIPTION_DISPENSING_DETAILS_ENABLED=true only."
  }

  assert {
    condition = alltrue([for name, environment in module.application.staff_feature_environment :
      length(environment) == 0 if !contains(["identity-api", "ehr-api", "lab-api", "pharmacy-api"], name)
    ])
    error_message = "No other container may receive a staff feature setting."
  }
}

run "staff_facility_selection_ask" {
  command = plan

  variables { staff_facility_selection_mode = "ask" }

  assert {
    condition     = module.application.staff_feature_environment["identity-api"] == { STAFF_FACILITY_SELECTION_MODE = "ask" }
    error_message = "identity-api must receive the mode exactly as set."
  }
}

run "staff_open_patient_alone" {
  command = plan

  # SX-8 on by itself: identity-api only, with exactly the spelling Identity parses.
  variables { staff_open_patient_enabled = true }

  assert {
    condition     = module.application.staff_feature_environment["identity-api"] == { STAFF_OPEN_PATIENT_ENABLED = "true" }
    error_message = "identity-api must receive STAFF_OPEN_PATIENT_ENABLED=true and nothing else."
  }

  assert {
    condition = alltrue([for name, environment in module.application.staff_feature_environment :
      length(environment) == 0 if name != "identity-api"
    ])
    error_message = "No container but identity-api may receive STAFF_OPEN_PATIENT_ENABLED."
  }
}

run "reject_unknown_facility_selection_mode" {
  command = plan
  variables { staff_facility_selection_mode = "on" }
  expect_failures = [var.staff_facility_selection_mode]
}

run "other_environments_keep_staff_features_off" {
  command = plan

  assert {
    condition = var.staff_facility_selection_mode == "off" && !var.own_work_patient_card_enabled && !var.prescription_dispensing_details_enabled && !var.staff_open_patient_enabled && length(fileset("environments", "*.tfvars")) >= 3 && alltrue(flatten([
      for name in fileset("environments", "*.tfvars") : [
        for key in ["staff_facility_selection_mode", "own_work_patient_card_enabled", "prescription_dispensing_details_enabled", "staff_open_patient_enabled"] :
        length(regexall("(?m)^\\s*${key}\\s*=", file("environments/${name}"))) == 0
      ] if name != "production.tfvars"
    ]))
    error_message = "Only production turns these staff features on; no other environment's inputs may set them, and their defaults are off."
  }
}

run "go_live_features_off_by_default" {
  command = plan

  assert {
    condition = alltrue([for name, environment in module.application.go_live_feature_environment :
      length(environment) == 0
    ])
    error_message = "With every go-live switch off no container may receive APPOINTMENTS_ENABLED, COMMERCIAL_BILLING_ENABLED or ED_BOARD_ENABLED."
  }

  assert {
    condition     = alltrue([for name, keys in module.application.held_feature_names : length(keys) == 0])
    error_message = "No container may receive a held setting (refills, pay-before, online payment, offline escrow)."
  }
}

run "go_live_features_production_values" {
  command = plan

  # Everything production.tfvars turns on in this file's scope, read from the
  # file itself, so the held check below runs with the production switches on.
  variables {
    appointments_enabled                    = regex("(?m)^appointments_enabled\\s*=\\s*(true|false)\\s*$", file("environments/production.tfvars"))[0] == "true"
    commercial_billing_enabled              = regex("(?m)^commercial_billing_enabled\\s*=\\s*(true|false)\\s*$", file("environments/production.tfvars"))[0] == "true"
    ed_board_enabled                        = regex("(?m)^ed_board_enabled\\s*=\\s*(true|false)\\s*$", file("environments/production.tfvars"))[0] == "true"
    staff_facility_selection_mode           = regex("(?m)^staff_facility_selection_mode\\s*=\\s*\"([a-z]+)\"\\s*$", file("environments/production.tfvars"))[0]
    own_work_patient_card_enabled           = regex("(?m)^own_work_patient_card_enabled\\s*=\\s*(true|false)\\s*$", file("environments/production.tfvars"))[0] == "true"
    prescription_dispensing_details_enabled = regex("(?m)^prescription_dispensing_details_enabled\\s*=\\s*(true|false)\\s*$", file("environments/production.tfvars"))[0] == "true"
    staff_open_patient_enabled              = regex("(?m)^staff_open_patient_enabled\\s*=\\s*(true|false)\\s*$", file("environments/production.tfvars"))[0] == "true"
  }

  assert {
    condition = alltrue([for key in ["appointments_enabled", "commercial_billing_enabled", "ed_board_enabled"] :
      length(regexall("(?m)^${key}\\s*=", file("environments/production.tfvars"))) == 1
    ]) && var.appointments_enabled && var.commercial_billing_enabled && var.ed_board_enabled
    error_message = "environments/production.tfvars must set each go-live switch exactly once: appointments_enabled = true, commercial_billing_enabled = true, ed_board_enabled = true."
  }

  assert {
    condition     = module.application.go_live_feature_environment["identity-api"] == { APPOINTMENTS_ENABLED = "true" }
    error_message = "identity-api must receive APPOINTMENTS_ENABLED=true and no other go-live setting."
  }

  assert {
    condition = module.application.go_live_feature_environment["ehr-api"] == {
      APPOINTMENTS_ENABLED       = "true"
      COMMERCIAL_BILLING_ENABLED = "true"
      ED_BOARD_ENABLED           = "true"
    }
    error_message = "ehr-api must receive APPOINTMENTS_ENABLED, COMMERCIAL_BILLING_ENABLED and ED_BOARD_ENABLED, each exactly \"true\"."
  }

  assert {
    condition     = module.application.go_live_feature_environment["pharmacy-api"] == { COMMERCIAL_BILLING_ENABLED = "true" }
    error_message = "pharmacy-api must receive COMMERCIAL_BILLING_ENABLED=true and no other go-live setting."
  }

  assert {
    condition = alltrue([for name, environment in module.application.go_live_feature_environment :
      length(environment) == 0 if !contains(["identity-api", "ehr-api", "pharmacy-api"], name)
    ])
    error_message = "No other container may receive a go-live setting."
  }

  assert {
    condition     = alltrue([for name, keys in module.application.held_feature_names : length(keys) == 0])
    error_message = "With production's switches on, no container may receive a held setting (refills, pay-before, online payment, offline escrow)."
  }
}

run "appointments_alone" {
  command = plan

  variables { appointments_enabled = true }

  assert {
    condition = alltrue([for name, environment in module.application.go_live_feature_environment :
      contains(["identity-api", "ehr-api"], name) ? environment == { APPOINTMENTS_ENABLED = "true" } : length(environment) == 0
    ])
    error_message = "APPOINTMENTS_ENABLED=true must reach identity-api and ehr-api, and nothing else may change."
  }
}

run "commercial_billing_alone" {
  command = plan

  variables { commercial_billing_enabled = true }

  assert {
    condition = alltrue([for name, environment in module.application.go_live_feature_environment :
      contains(["ehr-api", "pharmacy-api"], name) ? environment == { COMMERCIAL_BILLING_ENABLED = "true" } : length(environment) == 0
    ])
    error_message = "COMMERCIAL_BILLING_ENABLED=true must reach ehr-api and pharmacy-api, and nothing else may change."
  }
}

run "ed_board_alone" {
  command = plan

  variables { ed_board_enabled = true }

  assert {
    condition = alltrue([for name, environment in module.application.go_live_feature_environment :
      name == "ehr-api" ? environment == { ED_BOARD_ENABLED = "true" } : length(environment) == 0
    ])
    error_message = "ED_BOARD_ENABLED=true must reach ehr-api only."
  }
}

run "other_environments_keep_go_live_off" {
  command = plan

  assert {
    condition = !var.appointments_enabled && !var.commercial_billing_enabled && !var.ed_board_enabled && length(fileset("environments", "*.tfvars")) >= 3 && alltrue(flatten([
      for name in fileset("environments", "*.tfvars") : [
        for key in ["appointments_enabled", "commercial_billing_enabled", "ed_board_enabled"] :
        length(regexall("(?m)^\\s*${key}\\s*=", file("environments/${name}"))) == 0
      ] if name != "production.tfvars"
    ]))
    error_message = "Only production turns the go-live switches on; no other environment's inputs may set them, and their defaults are off."
  }
}

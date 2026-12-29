# Terraform check blocks only warn. These preconditions reject unsafe plans.
resource "terraform_data" "deployment_guard" {
  input = var.environment

  lifecycle {
    precondition {
      condition     = alltrue([for name in keys(var.sentry_dsns) : contains(keys(local.workloads), name) && name != "gateway"])
      error_message = "sentry_dsns may only name backend services that exist in this environment (not the nginx gateway)."
    }
    precondition {
      condition     = !var.staging_prelaunch_sizing || (var.environment == "staging" && var.staging_mode == "economy")
      error_message = "Pre-launch sizing is permitted only for staging economy."
    }
    precondition {
      condition = !var.enable_ai || var.ai_generation_provider != "anthropic" || (
        var.ai_allow_anthropic_us_processing &&
        startswith(var.anthropic_secret_arn, "arn:aws:secretsmanager:${var.aws_region}:${var.expected_account_id}:secret:")
      )
      error_message = "Direct Claude requires approved US processing and an existing secret in this deployment account/region."
    }
    precondition {
      condition = var.anthropic_secret_arn == "" || startswith(var.anthropic_secret_arn,
      "arn:aws:secretsmanager:${var.aws_region}:${var.expected_account_id}:secret:")
      error_message = "Anthropic credential secret must belong to this deployment account and region."
    }
    precondition {
      condition = var.anthropic_secret_kms_key_arn == "" || (
        var.anthropic_secret_arn != "" && startswith(var.anthropic_secret_kms_key_arn,
        "arn:aws:kms:${var.aws_region}:${var.expected_account_id}:key/")
      )
      error_message = "Anthropic customer managed key requires a credential secret and the same account/region."
    }
    precondition {
      condition     = !var.qoreid_enabled || startswith(var.qoreid_secret_arn, "arn:aws:secretsmanager:${var.aws_region}:${var.expected_account_id}:secret:")
      error_message = "QoreID secret must belong to this deployment account and region."
    }
    precondition {
      condition     = var.qoreid_secret_kms_key_arn == "" || (var.qoreid_enabled && startswith(var.qoreid_secret_kms_key_arn, "arn:aws:kms:${var.aws_region}:${var.expected_account_id}:key/"))
      error_message = "A QoreID customer managed key requires enabled QoreID in the same account and region."
    }
    precondition {
      condition     = !var.qoreid_enabled || var.qoreid_secret_arn != ""
      error_message = "QoreID enablement requires an existing entitled credential secret ARN."
    }
    precondition {
      condition     = !var.qoreid_nin_only_enrollment_enabled || var.qoreid_enabled
      error_message = "NIN-only enrollment requires QoreID enablement and accepted source readiness."
    }
    precondition {
      condition     = !var.emergency_contact_delivery_enabled || var.emergency_contact_notification_enabled
      error_message = "Identity emergency-contact delivery requires notification-api delivery; switch emergency_contact_notification_enabled on first and off last."
    }
    precondition {
      condition     = !var.card_links_enabled || var.card_links_services_enabled
      error_message = "Identity's card links require ehr-api's and notification-api's; switch card_links_services_enabled on first and off last."
    }
    precondition {
      condition     = !var.patient_entry_files_enabled || var.patient_entries_enabled
      error_message = "Files on the records patients add require those records; ehr-api reads the files only while patient_entries_enabled is on."
    }
    precondition {
      condition     = !var.web_push_enabled || var.web_push_vapid_public_key != ""
      error_message = "Web push requires web_push_vapid_public_key, and webPushVapidPrivateKey already stored in the notification-provider secret."
    }
    precondition {
      condition     = var.ecr_tagged_image_expiry_days == null || var.enable_deployment_automation || var.promote_existing_staging || var.environment == "production"
      error_message = "Age-based ECR expiry needs the retain- rule that keeps live and rollback images (production or deployment automation)."
    }
    precondition {
      condition     = var.environment == "staging" || var.staging_mode == "sleep"
      error_message = "staging_mode is only meaningful for staging; leave it at sleep elsewhere."
    }

    precondition {
      condition = (
        length(var.availability_zones) == length(var.public_subnet_cidrs) &&
        length(var.availability_zones) == length(var.application_subnet_cidrs) &&
        length(var.availability_zones) == length(var.database_subnet_cidrs) &&
        (var.environment == "production" && !var.promote_existing_staging ? length(var.availability_zones) == 3 : length(var.availability_zones) == 2)
      )
      error_message = "Subnet lists must match the AZ count: two for development/staging and three for production."
    }

    precondition {
      condition = !var.enable_runtime || (
        length(setsubtract(toset(keys(local.workloads)), toset(keys(var.image_uris)))) == 0 &&
        var.migration_image_uri != "" &&
        var.rds_ca_bundle_base64 != "" &&
        (
          var.environment != "development" || (
            var.workload_issuer_url != "" &&
            var.workload_jwks_url != "" &&
            length(setsubtract(
              toset(["identity", "ehr", "lab", "pharmacy", "ocr", "outreach"]),
              toset(keys(var.workload_subjects))
            )) == 0
          )
        )
      )
      error_message = "Runtime requires every workload image, the migration image, the RDS CA bundle, and development workload identity settings."
    }

    precondition {
      condition = !var.enable_migration_task || (
        var.enable_database &&
        var.migration_image_uri != "" &&
        var.rds_ca_bundle_base64 != ""
      )
      error_message = "The one-shot migration task requires the database, a digest-qualified migration image, and the RDS CA bundle."
    }

    precondition {
      condition = (
        (var.migration_source_bucket_arn == "" && var.migration_source_kms_key_arn == "") ||
        (var.migration_source_bucket_arn != "" && var.migration_source_kms_key_arn != "")
      )
      error_message = "The protected migration-source bucket and KMS key ARNs must be set together."
    }

    precondition {
      condition = !var.enable_ingress || (
        var.enable_runtime &&
        var.regional_certificate_arn != "" &&
        var.internal_certificate_arn != "" &&
        length(var.cloudflare_origin_secret) >= 32
      )
      error_message = "Ingress requires runtime, both ACM certificates, and the Cloudflare origin secret."
    }

    precondition {
      condition = (
        (!var.enable_runtime || (var.enable_database && var.enable_ingress)) &&
        (!var.enable_backup_plan || var.enable_database) &&
        (!var.enable_ai || var.enable_database) &&
        (local.deployment_profile != "sleep" || (!var.enable_runtime && !var.enable_ingress))
      )
      error_message = join(" ", [
        "Runtime requires the database and ingress together; backup and AI require the database;",
        "the staging sleep profile cannot run services or load balancers."
      ])
    }

    precondition {
      condition     = !var.enable_support_bot || (length(var.support_faqs) > 0 && var.support_contact != "")
      error_message = "The support bot requires approved support_faqs and a public support_contact before it can be created."
    }

    precondition {
      condition     = !var.use_existing_secrets || local.resource_environment == "staging"
      error_message = "Existing secret lookup must retain the verified staging resource namespace."
    }

    precondition {
      condition     = !var.enable_runtime || local.resource_environment != "staging" || var.staging_novu_api_url != ""
      error_message = "Staging runtime requires the API endpoint for HID's existing Novu environment."
    }

    precondition {
      condition     = local.deployment_profile == "sleep" || local.normal_database_connection_demand <= local.allowed_database_connections
      error_message = "Workload scaling ceilings exceed the allowed database connection budget."
    }

    precondition {
      condition     = local.allowed_database_connections <= local.profile.emergency_connection_budget
      error_message = "production_connection_budget must stay within the database's emergency connection budget."
    }

    precondition {
      condition = var.promote_existing_staging || (
        length(var.production_capacity) == 0 && var.production_connection_budget == null
      )
      error_message = "production_capacity and production_connection_budget are for the adopted production stack only."
    }

    precondition {
      condition     = alltrue([for name in keys(var.production_capacity) : contains(keys(local.workloads), name)])
      error_message = "production_capacity may only name services that exist in this environment."
    }

    precondition {
      condition     = !var.enable_cost_governance || can(regex("^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", var.cost_notification_email))
      error_message = "Cost governance requires a valid notification email address."
    }
  }
}

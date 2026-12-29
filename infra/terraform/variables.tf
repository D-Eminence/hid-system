variable "aws_region" {
  description = "Approved AWS region. HID currently targets Ireland."
  type        = string
  default     = "eu-west-1"

  validation {
    condition     = var.aws_region == "eu-west-1"
    error_message = "The approved HID region is eu-west-1. Change this only after a documented residency decision."
  }
}

variable "expected_account_id" {
  description = "Expected AWS account ID; prevents plans against the wrong account."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.expected_account_id))
    error_message = "expected_account_id must be a 12-digit AWS account ID."
  }
}

variable "environment" {
  type = string

  validation {
    condition     = contains(["development", "staging", "production"], var.environment)
    error_message = "environment must be development, staging, or production."
  }
}

variable "staging_mode" {
  description = "Staging cost/capacity profile."
  type        = string
  default     = "sleep"

  validation {
    condition     = contains(["sleep", "economy", "fidelity"], var.staging_mode)
    error_message = "staging_mode must be sleep, economy, or fidelity."
  }
}

variable "staging_prelaunch_sizing" {
  description = "Opt in to measured pre-launch task sizes for staging economy only."
  type        = bool
  default     = false
}

variable "staging_worker_min_capacity" {
  description = "Keep one worker per staging service running during connected acceptance; zero retains the economy default."
  type        = number
  default     = 0

  validation {
    condition     = contains([0, 1], var.staging_worker_min_capacity)
    error_message = "staging_worker_min_capacity must be zero or one."
  }
}

variable "production_capacity" {
  description = "Adopted production only: the fewest and most tasks for a named service. A service left out keeps the profile's one task and ceiling of two."
  type = map(object({
    min = number
    max = number
  }))
  default = {}

  validation {
    condition = alltrue([
      for capacity in values(var.production_capacity) :
      floor(capacity.min) == capacity.min && floor(capacity.max) == capacity.max &&
      capacity.min >= 1 && capacity.min <= capacity.max && capacity.max <= 12
    ])
    error_message = "production_capacity needs whole numbers with 1 <= min <= max <= 12."
  }
}

variable "production_connection_budget" {
  description = "Adopted production only: the database connections the scaling ceilings may need together. Null keeps the profile's budget. The connections alarm keeps the profile's budget either way."
  type        = number
  default     = null
}

variable "availability_zones" {
  description = "Explicit AZ names: two for development/staging, three for production."
  type        = list(string)

  validation {
    condition = (
      length(var.availability_zones) >= 2 &&
      length(var.availability_zones) <= 3 &&
      length(distinct(var.availability_zones)) == length(var.availability_zones)
    )
    error_message = "Provide two or three distinct availability zones."
  }
}

variable "public_subnet_cidrs" {
  type = list(string)
}

variable "application_subnet_cidrs" {
  type = list(string)
}

variable "database_subnet_cidrs" {
  type = list(string)
}

variable "root_domain_name" {
  type    = string
  default = "healthidentitydirectory.com"
}

variable "enable_database" {
  description = "Create PostgreSQL after the plan and migration design are approved."
  type        = bool
  default     = false
}

variable "use_existing_secrets" {
  description = "Reference the pre-existing staging secret containers without managing their lifecycle."
  type        = bool
  default     = false
}

variable "enable_runtime" {
  description = "Create task definitions and ECS services after images and secret values exist."
  type        = bool
  default     = false
}

variable "enable_migration_task" {
  description = "Create the one-shot database schema migration task before the application runtime."
  type        = bool
  default     = false
}

variable "enable_ingress" {
  description = "Create public/internal ALBs and WAF."
  type        = bool
  default     = false
}

variable "enable_backup_plan" {
  type    = bool
  default = false
}

variable "backup_retention_days" {
  type        = number
  default     = 30
  description = "Rolling retention for RDS automated backups and the optional AWS Backup plan."

  validation {
    condition     = var.backup_retention_days >= 1 && var.backup_retention_days <= 35 && floor(var.backup_retention_days) == var.backup_retention_days
    error_message = "backup_retention_days must be a whole number from 1 to 35 for RDS."
  }
}

variable "application_log_retention_days" {
  type        = number
  default     = 90
  description = "CloudWatch retention for ECS application and migration technical logs."

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.application_log_retention_days)
    error_message = "application_log_retention_days must be an AWS CloudWatch Logs retention value."
  }
}

variable "security_log_retention_days" {
  type        = number
  default     = 365
  description = "CloudWatch retention for identity and infrastructure authentication logs."

  validation {
    condition     = contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.security_log_retention_days)
    error_message = "security_log_retention_days must be an AWS CloudWatch Logs retention value."
  }
}

variable "enable_ai" {
  description = "Give the EHR API private Bedrock access for patient-record chat. Requires enable_database."
  type        = bool
  default     = false
}

# Production sets 1 (owner approved 1 November 2026, about USD 8 a month); every
# other environment leaves it null and keeps the endpoint in every subnet.
variable "bedrock_endpoint_az_count" {
  description = "null keeps the Bedrock runtime endpoint in every application subnet. A number keeps it in only the first that many (one network interface each, USD 0.011 an hour)."
  type        = number
  default     = null

  validation {
    condition = var.bedrock_endpoint_az_count == null || try(
      var.bedrock_endpoint_az_count >= 1 && floor(var.bedrock_endpoint_az_count) == var.bedrock_endpoint_az_count,
    false)
    error_message = "bedrock_endpoint_az_count must be null or a whole number of at least 1."
  }
}

variable "ai_allow_eu_processing" {
  description = "Set only after approval to process Sonnet 4.6 prompts across EU AWS regions."
  type        = bool
  default     = false
}

variable "ai_generation_provider" {
  description = "Generation transport; select anthropic only with its approved credential/configuration and new EHR image."
  type        = string
  default     = "bedrock"
  validation {
    condition     = contains(["bedrock", "anthropic"], var.ai_generation_provider)
    error_message = "Generation provider must be bedrock or anthropic."
  }
}

variable "anthropic_model_id" {
  type    = string
  default = "claude-sonnet-4-6"
  validation {
    condition     = can(regex("^claude-[a-z0-9-]+$", var.anthropic_model_id))
    error_message = "Use a first-party Claude model ID, not a Bedrock inference profile."
  }
}

variable "anthropic_secret_arn" {
  description = "Existing server-only Anthropic credential secret ARN; no key value enters Terraform."
  type        = string
  default     = ""
}

variable "anthropic_secret_json_key" {
  type    = string
  default = "apiKey"
  validation {
    condition     = can(regex("^[A-Za-z0-9_-]+$", var.anthropic_secret_json_key))
    error_message = "Use an explicit simple JSON key for the Anthropic credential."
  }
}

variable "anthropic_secret_kms_key_arn" {
  type    = string
  default = ""
}

variable "ocr_ai_us_processing_approved" {
  description = "Explicit HID approval for ocr-worker to send text read from paper records to the direct Claude API, processed in the United States only (inference_geo us). Sets OCR_AI_US_PROCESSING_APPROVED; the worker refuses Claude without it. Needs the direct Claude API to be on."
  type        = bool
  default     = false
}

variable "ai_allow_anthropic_us_processing" {
  description = "Explicit HID approval for US processing/storage of staging chat through the direct Claude API."
  type        = bool
  default     = false
}

variable "enable_support_bot" {
  description = "Create the Lex support bot and support API workload after FAQ text is approved."
  type        = bool
  default     = false
}

variable "support_faqs" {
  description = "Approved non-clinical support intents with sample questions and responses."
  type = map(object({
    utterances = list(string)
    answer     = string
  }))
  default = {}

  validation {
    condition = length(var.support_faqs) <= 40 && alltrue([for name, faq in var.support_faqs :
      can(regex("^[A-Za-z][A-Za-z0-9_]{1,49}$", name)) && !contains(["Fallback", "FallbackIntent"], name) &&
      length(faq.utterances) >= 2 && length(faq.utterances) <= 20 &&
      alltrue([for utterance in faq.utterances : length(trimspace(utterance)) >= 3 && length(utterance) <= 200]) &&
      length(trimspace(faq.answer)) >= 10 && length(faq.answer) <= 1000
    ])
    error_message = "Each FAQ needs a valid intent name, 2 to 20 sample questions, and an answer of at least ten characters."
  }
}

variable "enable_deployment_automation" {
  description = "Create environment-scoped release resources; deployment stays behind GitHub approval and an explicit enable flag."
  type        = bool
  default     = false
}

variable "production_deployment_approval_mode" {
  description = "Production release policy; protected requires reviewers, automatic requires successful candidate checks and exact branch admission."
  type        = string
  default     = "protected"
  validation {
    condition     = contains(["automatic", "protected"], var.production_deployment_approval_mode)
    error_message = "Production approval mode must be automatic or protected."
  }
}

variable "enforce_release_index" {
  description = "Require the bootstrapped verified release index and shared lease for automation-managed Terraform operations."
  type        = bool
  default     = false
}

variable "deployment_automation_bootstrap" {
  description = "Explicit first-install exception before the verified release index exists; never use for ordinary infrastructure updates."
  type        = bool
  default     = false
}

variable "release_index_version_id" {
  type    = string
  default = ""
}

variable "release_index_sha256" {
  type    = string
  default = ""
}

variable "release_lease_holder" {
  type    = string
  default = ""
}

variable "release_lease_generation" {
  type    = string
  default = ""
}

variable "support_contact" {
  description = "Approved public escalation mailto or HTTPS address; test recipients are not automatically support contacts."
  type        = string
  default     = ""
  validation {
    condition     = var.support_contact == "" || (length(var.support_contact) <= 200 && can(regex("^(mailto:[A-Za-z0-9._+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}|https://[A-Za-z0-9.-]+(/[A-Za-z0-9/_-]*)?)$", var.support_contact)))
    error_message = "Support contact must be a reviewed mailto address or HTTPS support URL."
  }
}

variable "image_uris" {
  description = "Workload name to immutable ECR repository@sha256 URI."
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for uri in values(var.image_uris) : can(regex(".+@sha256:[a-f0-9]{64}$", uri))])
    error_message = "Every image URI must be digest-qualified."
  }
}

variable "workload_token_agent_image_uri" {
  description = "Optional separate immutable image pin for the unchanged workload-token sidecar."
  type        = string
  default     = ""

  validation {
    condition     = var.workload_token_agent_image_uri == "" || can(regex(".+@sha256:[a-f0-9]{64}$", var.workload_token_agent_image_uri))
    error_message = "workload_token_agent_image_uri must be empty or digest-qualified."
  }
}

variable "migration_image_uri" {
  type    = string
  default = ""

  validation {
    condition     = var.migration_image_uri == "" || can(regex(".+@sha256:[a-f0-9]{64}$", var.migration_image_uri))
    error_message = "migration_image_uri must be empty or digest-qualified."
  }
}

variable "migration_source_bucket_arn" {
  type    = string
  default = ""
}

variable "migration_source_kms_key_arn" {
  type    = string
  default = ""
}

variable "regional_certificate_arn" {
  type    = string
  default = ""
}

variable "internal_certificate_arn" {
  type    = string
  default = ""
}

variable "cloudflare_origin_secret" {
  description = "Independent origin secret checked by AWS WAF. Stored in encrypted Terraform state."
  type        = string
  default     = ""
  sensitive   = true

  validation {
    condition     = var.cloudflare_origin_secret == "" || length(var.cloudflare_origin_secret) >= 32
    error_message = "cloudflare_origin_secret must contain at least 32 characters."
  }
}

variable "rds_ca_bundle_base64" {
  type    = string
  default = ""
}

variable "workload_issuer_url" {
  type    = string
  default = ""
}

variable "workload_jwks_url" {
  type    = string
  default = ""
}

variable "workload_subjects" {
  description = "Development service identity subjects, keyed by identity, ehr, lab, pharmacy, ocr, and outreach. Staging and production create their own issuer and subjects."
  type        = map(string)
  default     = {}
}

variable "google_oidc_client_ids" {
  description = "Public Google web client IDs accepted by Identity; configure matching frontend IDs and allowed origins."
  type        = list(string)
  default     = []
  validation {
    condition = length(distinct(var.google_oidc_client_ids)) == length(var.google_oidc_client_ids) && alltrue([
      for id in var.google_oidc_client_ids : can(regex("^[A-Za-z0-9._-]+\\.apps\\.googleusercontent\\.com$", id))
    ])
    error_message = "Google web client IDs must be unique and use the Google OAuth client ID format."
  }
}

variable "qoreid_enabled" {
  type    = bool
  default = false
}

variable "qoreid_nin_only_enrollment_enabled" {
  description = "Enable only after the entitled NIN-only contract and legacy NIN inventory are accepted."
  type        = bool
  default     = false
}

# Staff features built behind service settings, off by default. Off writes
# nothing into the container environment, so no task definition changes.
variable "staff_facility_selection_mode" {
  description = "identity-api STAFF_FACILITY_SELECTION_MODE (0129): off, keep (a reload opens at the facility the staff member chose) or ask (as keep, and the website asks at sign-in). Needs migration 0129."
  type        = string
  default     = "off"
  validation {
    condition     = contains(["off", "keep", "ask"], var.staff_facility_selection_mode)
    error_message = "staff_facility_selection_mode must be off, keep or ask."
  }
}

variable "own_work_patient_card_enabled" {
  description = "lab-api and pharmacy-api OWN_WORK_PATIENT_CARD_ENABLED (0124, 0133 D4): the patient's name, sex, date of birth and Health ID ending on this facility's own work. Needs migrations 0124 and 0133."
  type        = bool
  default     = false
}

variable "prescription_dispensing_details_enabled" {
  description = "ehr-api and pharmacy-api PRESCRIPTION_DISPENSING_DETAILS_ENABLED (0125): strength, form, duration, quantity to dispense and priority on new prescriptions and on the pharmacy's own work. Needs migration 0125."
  type        = bool
  default     = false
}

variable "staff_open_patient_enabled" {
  description = "identity-api STAFF_OPEN_PATIENT_ENABLED (SX-8, 0140): the patient a staff sign-in has open is kept across a reload, for at most 8 hours, at one facility, granting nothing. Needs migration 0140; with it on, identity-api refuses to start while auth.session_open_patient or its grants are missing."
  type        = bool
  default     = false
}

# Department go-live switches, off by default. Off writes nothing into the
# container environment, so no task definition changes. Held switches
# (prescription refills, commercial pay-before, commercial online payment,
# offline escrow) deliberately have no variable here: a tfvars line cannot
# turn them on.
variable "appointments_enabled" {
  description = "identity-api and ehr-api APPOINTMENTS_ENABLED (migrations 0155 and 0156): appointment booking, the call list and reminders by inbox, push and email. The two services go on together. SMS reminders stay behind the appointment_sms_reminders_enabled platform control and the delivery profile, not this switch."
  type        = bool
  default     = false
}

variable "commercial_billing_enabled" {
  description = "ehr-api and pharmacy-api COMMERCIAL_BILLING_ENABLED (migrations 0157-0162): patient billing, price lists, payments, receipts and pharmacy stock billing (pharmacy-api derives STOCK_BILLING_ENABLED from it). The two services go on together. A facility bills only once it has saved payment settings and a price list. Pay-before and online payment are separate service settings that this Terraform never writes."
  type        = bool
  default     = false
}

variable "ed_board_enabled" {
  description = "ehr-api ED_BOARD_ENABLED (migrations 0163 and 0164, five-level triage since 0135): the emergency department board, triage and disposition, for every facility at once."
  type        = bool
  default     = false
}

# Records patients add, their files, and card links (hid-system #481,
# migrations 0185 to 0187). Always written into the container environment,
# "true" or "false": without a key the services have the added records and card
# links on. See DEVOPS_HANDOVER.md "Records patients add and card links".
variable "patient_entries_enabled" {
  description = "ehr-api PATIENT_ENTRIES_ENABLED (0185): the records patients add themselves. Needs migration 0185 and, live before it, the website that reads them."
  type        = bool
  default     = false
}

variable "patient_entry_files_enabled" {
  description = "ehr-api PATIENT_ENTRY_FILES_ENABLED (0187): photos and files on those records. Requires patient_entries_enabled, migration 0187 and the written approval for patients' uploads."
  type        = bool
  default     = false
}

variable "card_links_services_enabled" {
  description = "ehr-api and notification-api CARD_LINKS_ENABLED (0186): what an opened card shows, and the card link emails. Switch on before, and off after, card_links_enabled."
  type        = bool
  default     = false
}

variable "card_links_enabled" {
  description = "identity-api CARD_LINKS_ENABLED (0186): a patient sends their card by email, opened with a one-time code. Requires card_links_services_enabled, and the gateway that passes /api/v1/card-share/ on."
  type        = bool
  default     = false
}

variable "qoreid_secret_arn" {
  description = "Existing secret containing clientId and secret. Terraform never stores their values."
  type        = string
  default     = ""
  validation {
    condition     = var.qoreid_secret_arn == "" || can(regex("^arn:aws:secretsmanager:[a-z0-9-]+:[0-9]{12}:secret:", var.qoreid_secret_arn))
    error_message = "Supply a Secrets Manager ARN, not QoreID credentials."
  }
}

variable "notification_delivery_profile" {
  description = "Enabled delivery channels: email-only, email-brevo, email-sms-brevo, or full including WhatsApp. Empty selects the environment default."
  type        = string
  default     = ""
  validation {
    condition     = contains(["", "full", "email-only", "email-brevo", "email-sms-brevo"], var.notification_delivery_profile)
    error_message = "Choose full, email-only, email-brevo, email-sms-brevo, or the environment default."
  }
}

variable "qoreid_secret_kms_key_arn" {
  description = "Customer managed KMS key for the QoreID secret, if used; empty for the AWS managed Secrets Manager key."
  type        = string
  default     = ""
  validation {
    condition     = var.qoreid_secret_kms_key_arn == "" || can(regex("^arn:aws:kms:[a-z0-9-]+:[0-9]{12}:key/[a-f0-9-]+$", var.qoreid_secret_kms_key_arn))
    error_message = "Supply a KMS key ARN, not an alias or secret value."
  }
}

variable "staging_novu_api_url" {
  description = "API endpoint for HID's existing Novu staging environment; select its actual region before enabling runtime."
  type        = string
  default     = ""

  validation {
    condition     = var.staging_novu_api_url == "" || contains(["https://api.novu.co", "https://eu.api.novu.co"], var.staging_novu_api_url)
    error_message = "Use the endpoint for HID's existing Novu environment."
  }
}

variable "emergency_contact_notification_enabled" {
  description = "Let notification-api send emergency-contact verification codes and emergency-access alerts (EMERGENCY_CONTACT_DELIVERY_ENABLED). Switch on before, and off after, emergency_contact_delivery_enabled."
  type        = bool
  default     = false
}

variable "emergency_contact_delivery_enabled" {
  description = "Let identity-api accept emergency contacts, send their verification codes and dispatch emergency-access alerts (EMERGENCY_CONTACT_DELIVERY_ENABLED). Requires emergency_contact_notification_enabled."
  type        = bool
  default     = false
}

variable "emergency_contact_dispatch_seconds" {
  description = "Seconds between identity-api emergency-access alert dispatch runs (PATIENT_LIFECYCLE_SWEEP_SECONDS); used only while emergency_contact_delivery_enabled."
  type        = number
  default     = 60

  validation {
    condition     = var.emergency_contact_dispatch_seconds >= 1 && var.emergency_contact_dispatch_seconds <= 3600 && floor(var.emergency_contact_dispatch_seconds) == var.emergency_contact_dispatch_seconds
    error_message = "emergency_contact_dispatch_seconds must be a whole number from 1 to 3600."
  }
}

variable "emergency_contact_pilot_account_ids" {
  description = "Patient account UUIDs, at most 20, that alone may use emergency contacts while identity delivery is on (EMERGENCY_CONTACT_PILOT_ACCOUNT_IDS). Empty means every patient."
  type        = list(string)
  default     = []

  validation {
    condition = (
      length(var.emergency_contact_pilot_account_ids) <= 20 &&
      length(distinct([for id in var.emergency_contact_pilot_account_ids : lower(id)])) == length(var.emergency_contact_pilot_account_ids) &&
      alltrue([for id in var.emergency_contact_pilot_account_ids :
        can(regex("^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[1-8][0-9A-Fa-f]{3}-[89ABab][0-9A-Fa-f]{3}-[0-9A-Fa-f]{12}$", id))
      ])
    )
    error_message = "emergency_contact_pilot_account_ids must be at most 20 unique patient account UUIDs."
  }
}

variable "web_push_enabled" {
  description = "Turn on patient web push (B6): WEB_PUSH_VAPID_PUBLIC_KEY and WEB_PUSH_SUBJECT on identity-api and notification-api, and WEB_PUSH_VAPID_PRIVATE_KEY (notification-provider secret key webPushVapidPrivateKey) on notification-api only. Store the private key first: a missing key stops notification-api's new tasks from starting."
  type        = bool
  default     = false
}

variable "web_push_vapid_public_key" {
  description = "VAPID public key (87 base64url characters) whose private half is webPushVapidPrivateKey in the notification-provider secret. Required while web_push_enabled; never the private key."
  type        = string
  default     = ""

  validation {
    condition     = var.web_push_vapid_public_key == "" || can(regex("^[A-Za-z0-9_-]{87}$", var.web_push_vapid_public_key))
    error_message = "web_push_vapid_public_key must be empty or the 87-character base64url VAPID public key."
  }
}

variable "web_push_subject" {
  description = "VAPID subject the push services may contact (WEB_PUSH_SUBJECT): mailto: and an address, or an https URL."
  type        = string
  default     = "mailto:support@healthidentitydirectory.com"

  validation {
    condition = length(var.web_push_subject) <= 256 && (
      can(regex("^mailto:[^@/?#\\s]+@[^@/?#\\s]+\\.[^@/?#\\s]+$", var.web_push_subject)) ||
      can(regex("^https://[^/?#@\\s]+(/\\S*)?$", var.web_push_subject))
    )
    error_message = "web_push_subject must be mailto: and an address, or an https URL with a host, at most 256 characters."
  }
}

# ECR clean-up. Images with a retain- tag (the image each service runs, the
# previous release and every earlier production release) never expire: the
# release helpers tag them and refuse to deploy unless lifecycle rule 1 keeps
# every retain- image. These settings only time the other images.
variable "ecr_untagged_image_expiry_days" {
  description = "Days after push before an untagged image (build residue) expires. ECR never expires an image that an image index still references."
  type        = number
  default     = 7

  validation {
    condition     = var.ecr_untagged_image_expiry_days >= 1 && var.ecr_untagged_image_expiry_days <= 365 && floor(var.ecr_untagged_image_expiry_days) == var.ecr_untagged_image_expiry_days
    error_message = "ecr_untagged_image_expiry_days must be a whole number of days from 1 to 365."
  }
}

variable "ecr_tagged_image_expiry_days" {
  description = "null keeps the profile's count rule (images beyond the newest repository_image_count expire at any age). A number expires tagged images without a retain- tag that many days after push instead, so no image younger than that expires."
  type        = number
  default     = null

  validation {
    condition = var.ecr_tagged_image_expiry_days == null || try(
      var.ecr_tagged_image_expiry_days >= 30 && var.ecr_tagged_image_expiry_days <= 3650 &&
      floor(var.ecr_tagged_image_expiry_days) == var.ecr_tagged_image_expiry_days,
    false)
    error_message = "ecr_tagged_image_expiry_days must be null or a whole number of days from 30 to 3650."
  }
}

# Document virus scanning (owner decisions D1-D5, 31 October 2026). Every flag
# is off, so an apply without a tfvars change creates nothing. The owner turns
# them on in the staged applies of DEVOPS_HANDOVER.md "Document virus
# scanning"; the workload issuer limit (six to eight callers) is applied first.
variable "enable_document_malware_protection" {
  description = "Stage 3: GuardDuty Malware Protection for S3 on clinical/objects/ of the documents bucket (plan, plan role, bucket EventBridge notification). No GuardDuty detector."
  type        = bool
  default     = false
}

variable "enable_document_scanning" {
  description = "Stage 3: the result bridge (rule, queue, DLQ, Lambda, seventh workload caller, reconcile schedule, alarms). Needs enable_document_malware_protection."
  type        = bool
  default     = false
}

variable "document_scan_bridge_mode" {
  description = "observe (stage 3, the default) logs what the bridge would write; write (stage 3, after the demo checks) appends scan events and runs reconcile scans."
  type        = string
  default     = "observe"
  validation {
    condition     = contains(["observe", "write"], var.document_scan_bridge_mode)
    error_message = "document_scan_bridge_mode must be observe or write."
  }
}

variable "document_scan_reconcile_enabled" {
  description = "Stage 4, after the backfill: run reconcile every 15 minutes."
  type        = bool
  default     = false
}

variable "document_scan_enforce_tags" {
  description = "Stage 5, only after the backfill check passes (owner decision D4): S3 refuses reads of clinical objects GuardDuty has not tagged clean, except GuardDuty and ehr-api."
  type        = bool
  default     = false
}

variable "alert_email" {
  type    = string
  default = ""
}

variable "alert_subscribers" {
  description = "More people who receive every operational alert, besides alert_email: [{ protocol = \"email\", endpoint = \"name@example.com\" }, { protocol = \"sms\", endpoint = \"+2348000000000\" }]. Set in the environment's tfvars at apply time; do not commit real addresses."
  type        = list(object({ protocol = string, endpoint = string }))
  default     = []
}

variable "enable_cost_governance" {
  description = "Create budgets only after checking existing account budgets."
  type        = bool
  default     = false
}

variable "cost_notification_email" {
  type    = string
  default = ""
}

variable "cost_notification_sns_arn" {
  type    = string
  default = ""
}

variable "monthly_cash_budget_usd" {
  type    = number
  default = 416.67
}

variable "monthly_gross_budget_usd" {
  type    = number
  default = 416.67
}

variable "cost_anomaly_threshold_usd" {
  type    = number
  default = 10
}

variable "database_multi_az" {
  description = "Keep a standby copy of the database in a second availability zone (RDS Multi-AZ). Null keeps the capacity profile's choice."
  type        = bool
  default     = null
}

variable "sentry_dsns" {
  description = "Sentry DSN per backend workload name. A workload listed here gets SENTRY_DSN and SENTRY_ENVIRONMENT and reports scrubbed errors; an empty map (the default) keeps error reporting off everywhere."
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for dsn in values(var.sentry_dsns) : can(regex("^https://[A-Za-z0-9]+@([a-z0-9-]+\\.)+sentry\\.io/[0-9]+$", dsn))])
    error_message = "Each Sentry DSN must look like https://<public key>@<org>.ingest.<region>.sentry.io/<project id>, with no secret part, path or port."
  }
}

variable "document_scan_bridge_reserved_concurrency" {
  description = "Concurrent executions reserved for the scan bridge. AWS refuses any reservation that leaves fewer than its minimum unreserved, so use -1 (none) until the account limit is above 102. The SQS trigger's maximum concurrency of 2 bounds the bridge either way."
  type        = number
  default     = 2

  validation {
    condition     = contains([-1, 1, 2], var.document_scan_bridge_reserved_concurrency)
    error_message = "Reserve 1 or 2 executions for the scan bridge, or -1 for none."
  }
}

# Public-site visits on the admin dashboard (owner-approved monitoring plan,
# 3 December 2026): Cloudflare Web Analytics for healthidentitydirectory.com
# only, read through the Cloudflare GraphQL Analytics API. The token is the
# plain-text value of /hid/production/cloudflare-analytics-read (Account
# Analytics Read only), stored by the owner before these two are set.
variable "cloudflare_account_tag" {
  description = "Cloudflare account tag for the Web Analytics query (32 hex characters). Not a secret. Empty (the default) leaves visits off and adds nothing to identity-api."
  type        = string
  default     = ""

  validation {
    condition     = can(regex("^([0-9a-f]{32})?$", var.cloudflare_account_tag))
    error_message = "cloudflare_account_tag must be empty or 32 lowercase hex characters."
  }
}

variable "cloudflare_web_analytics_site_tag" {
  description = "Cloudflare Web Analytics site tag of the public site, healthidentitydirectory.com (32 hex characters). Not a secret. Empty (the default) leaves visits off."
  type        = string
  default     = ""

  validation {
    condition     = can(regex("^([0-9a-f]{32})?$", var.cloudflare_web_analytics_site_tag))
    error_message = "cloudflare_web_analytics_site_tag must be empty or 32 lowercase hex characters."
  }
}

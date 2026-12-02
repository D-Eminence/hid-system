locals {
  # An empty runtime_workloads map prevents task-level resources from being
  # created until the runtime activation gate is enabled.
  runtime_workloads = var.enable_runtime ? var.workloads : {}
  api_workloads = {
    for name, workload in local.runtime_workloads : name => workload
    if workload.browser_routed && name != "gateway"
  }
  database_workloads = {
    for name, workload in local.runtime_workloads : name => workload if workload.database_connections > 0
  }
  service_host_labels = {
    identity-api        = "identity"
    ehr-api             = "ehr"
    lab-api             = "lab"
    pharmacy-api        = "pharmacy"
    ocr-api             = "ocr"
    outreach-api        = "outreach"
    event-dispatcher    = "dispatcher"
    notification-api    = "notification"
    notification-worker = "notification-worker"
    support-api         = "support"
  }
  internal_workloads = {
    for name, label in local.service_host_labels : name => var.workloads[name]
    if var.enable_runtime && contains(keys(var.workloads), name)
  }
  private_zone_name = "internal.${var.environment}.${var.root_domain_name}"
  internal_lb_callers = {
    for name, workload in local.runtime_workloads : name => workload
    if !contains(["gateway", "ocr-worker", "event-dispatcher"], name)
  }
}

# One immutable registry per application workload
resource "aws_ecr_repository" "workload" {
  for_each = setunion(toset(keys(var.workloads)), var.registry_workload_names)

  name                 = "${var.environment}/hid/${each.key}"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = var.environment == "development"

  image_scanning_configuration { scan_on_push = true }
  encryption_configuration { encryption_type = "AES256" }
}

locals {
  # Manual production releases need the same live/rollback image protection as
  # automated releases. This creates no deployment roles or release resources.
  protect_release_images = var.enable_deployment_automation || var.deployment_release_environment == "production"

  # ECR expires an image under at most one rule: the first, by priority, whose
  # tags it matches. Rule 1 must stay exactly as it is: the release helpers tag
  # the image each service runs and the previous one retain-<digest hex> and
  # refuse to deploy unless rule 1 keeps every retain- image.
  ecr_lifecycle_rules = concat(local.protect_release_images ? [{
    description = "Protect named live and rollback digests from lower priority cleanup"
    selection = {
      tagStatus     = "tagged"
      tagPrefixList = ["retain-"]
      countType     = "imageCountMoreThan"
      countNumber   = 1000000
    }
    action = { type = "expire" }
    }] : [], [
    {
      description = "Expire untagged build residue"
      selection = {
        tagStatus   = "untagged"
        countType   = "sinceImagePushed"
        countUnit   = "days"
        countNumber = var.ecr_untagged_image_expiry_days
      }
      action = {
        type = "expire"
      }
    }], var.ecr_tagged_image_expiry_days == null ? [
    {
      description = "Bound retained immutable releases"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = var.repository_image_count
      }
      action = {
        type = "expire"
      }
    }] : [], var.ecr_tagged_image_expiry_days == null ? [] : [
    {
      description = "Expire images older than ${var.ecr_tagged_image_expiry_days} days that carry no retain- tag"
      selection = {
        tagStatus   = "any"
        countType   = "sinceImagePushed"
        countUnit   = "days"
        countNumber = var.ecr_tagged_image_expiry_days
      }
      action = {
        type = "expire"
      }
  }])
}

resource "aws_ecr_lifecycle_policy" "workload" {
  for_each   = aws_ecr_repository.workload
  repository = each.value.name
  # The root deployment guard refuses age-based expiry where rule 1 is absent.
  policy = jsonencode({ rules = [for index, rule in local.ecr_lifecycle_rules :
  merge(rule, { rulePriority = index + 1 })] })
}

resource "aws_ecs_cluster" "main" {
  count = local.legacy_ecs_retired ? 0 : 1
  name  = var.name_prefix
  setting {
    name  = "containerInsights"
    value = var.ecs_container_insights
  }
}

# Private DNS registration for service discovery
resource "aws_service_discovery_private_dns_namespace" "main" {
  name        = "services.${var.environment}.hid"
  description = "Private HID service discovery"
  vpc         = var.vpc_id
}

resource "aws_service_discovery_service" "workload" {
  for_each = {
    for name, workload in local.runtime_workloads : name => workload
    if !contains(["gateway", "ocr-worker"], name)
  }

  name = each.key
  dns_config {
    namespace_id   = aws_service_discovery_private_dns_namespace.main.id
    routing_policy = "MULTIVALUE"
    dns_records {
      ttl  = 10
      type = "A"
    }
  }
  # An empty block is omitted by AWS. Explicit threshold enables ECS-managed
  # custom health for private service discovery.
  health_check_custom_config {
    failure_threshold = 1
  }
}

resource "aws_security_group" "workload" {
  for_each = local.runtime_workloads

  name_prefix = "${var.name_prefix}-${each.key}-"
  description = "Network boundary for ${each.key}"
  vpc_id      = var.vpc_id
  # Rules are owned by standalone resources below; inline empty rules would
  # remove those existing connections on the next Terraform refresh/apply.
}

# Workload access to private AWS endpoints and S3
resource "aws_vpc_security_group_ingress_rule" "endpoint_from_workload" {
  for_each = local.runtime_workloads

  security_group_id            = var.endpoint_security_group_id
  referenced_security_group_id = aws_security_group.workload[each.key].id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_vpc_security_group_egress_rule" "workload_to_endpoint" {
  for_each = local.runtime_workloads

  security_group_id            = aws_security_group.workload[each.key].id
  referenced_security_group_id = var.endpoint_security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_vpc_security_group_egress_rule" "workload_to_s3" {
  for_each = local.runtime_workloads

  security_group_id = aws_security_group.workload[each.key].id
  prefix_list_id    = var.s3_prefix_list_id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "provider_https" {
  for_each = local.internal_lb_callers

  security_group_id = aws_security_group.workload[each.key].id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

locals {
  # Backend workers that are not internal load balancer callers, so
  # provider_https above does not cover them. They get a 443 rule of their own
  # only when they need one, so an environment without Sentry gives them no
  # new internet egress.
  worker_https_candidates = [
    for name in ["event-dispatcher", "ocr-worker"] : name
    if contains(keys(local.runtime_workloads), name) && !contains(keys(local.internal_lb_callers), name)
  ]
  # Workers with a Sentry DSN in this environment.
  sentry_https_workloads = {
    for name, workload in local.runtime_workloads : name => workload
    if contains(local.worker_https_candidates, name) && lookup(var.sentry_dsns, name, "") != ""
  }
  # Workers that need 443 out: a Sentry DSN, or (ocr-worker) the Claude key.
  worker_https_workloads = {
    for name, workload in local.runtime_workloads : name => workload
    if contains(local.worker_https_candidates, name) && (
      contains(keys(local.sentry_https_workloads), name) ||
      (local.anthropic_enabled && contains(local.anthropic_key_workloads, name))
    )
  }
}

# event-dispatcher and ocr-worker send error events to Sentry
# (o<org>.ingest.de.sentry.io) over HTTPS through the NAT gateway. Sentry
# publishes no fixed or stable IP ranges for ingest, and security groups cannot
# name a host, so this is 443 to any address, the same as provider_https. A
# worker gets the rule only when it has a Sentry DSN, or, for ocr-worker, when
# it holds the Claude key: one rule serves both, because AWS refuses two
# identical rules in one security group. Without either, no rule. What leaves
# for Sentry is limited by the services' allow-list reporters (fixed codes,
# status numbers, route templates and correlation ids only).
resource "aws_vpc_security_group_egress_rule" "sentry_https" {
  for_each = local.worker_https_workloads

  security_group_id = aws_security_group.workload[each.key].id
  description       = contains(keys(local.sentry_https_workloads), each.key) ? "${each.key} to Sentry error reporting (no fixed IPs)" : "${each.key} to the Claude API (api.anthropic.com)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

# ocr-worker's Claude API rule became its entry in sentry_https: the same 443
# permission, kept in state instead of destroyed and recreated. AWS refuses a
# second identical rule in one security group, so the two cannot both exist.
# The Claude API rule below never covers the two workers, so this source
# address is never declared again.
moved {
  from = aws_vpc_security_group_egress_rule.ocr_worker_anthropic_https["ocr-worker"]
  to   = aws_vpc_security_group_egress_rule.sentry_https["ocr-worker"]
}

# A workload that receives the Claude key calls the Claude API
# (api.anthropic.com) over HTTPS through the NAT gateway. Security groups
# cannot name a host, so this is 443 to any address. A key workload that has no
# 443 rule yet gets one. Today no key workload needs it: ehr-api has
# provider_https and ocr-worker's is in sentry_https.
resource "aws_vpc_security_group_egress_rule" "ocr_worker_anthropic_https" {
  for_each = local.anthropic_enabled ? {
    for name, workload in local.runtime_workloads : name => workload
    if contains(local.anthropic_key_workloads, name) && !contains(keys(local.internal_lb_callers), name) && !contains(local.worker_https_candidates, name)
  } : {}

  security_group_id = aws_security_group.workload[each.key].id
  description       = "${each.key} to the Claude API (api.anthropic.com)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

# Workload access to PostgreSQL
resource "aws_vpc_security_group_egress_rule" "workload_to_database" {
  for_each = var.database_enabled ? local.database_workloads : {}

  security_group_id            = aws_security_group.workload[each.key].id
  referenced_security_group_id = var.database_security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_vpc_security_group_ingress_rule" "database_from_workload" {
  for_each = var.database_enabled ? local.database_workloads : {}

  security_group_id            = var.database_security_group_id
  referenced_security_group_id = aws_security_group.workload[each.key].id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_vpc_security_group_egress_rule" "gateway_to_api" {
  for_each = local.api_workloads

  security_group_id            = aws_security_group.workload["gateway"].id
  referenced_security_group_id = aws_security_group.workload[each.key].id
  ip_protocol                  = "tcp"
  from_port                    = each.value.port
  to_port                      = each.value.port
}

resource "aws_vpc_security_group_ingress_rule" "api_from_gateway" {
  for_each = local.api_workloads

  security_group_id            = aws_security_group.workload[each.key].id
  referenced_security_group_id = aws_security_group.workload["gateway"].id
  ip_protocol                  = "tcp"
  from_port                    = each.value.port
  to_port                      = each.value.port
}

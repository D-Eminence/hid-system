mock_provider "aws" {}

run "closed_by_default_and_pinned_to_one_workflow" {
  command = plan

  assert {
    condition     = output.open_until == "2000-01-01T00:00:00Z"
    error_message = "Without an explicit date, AWS must refuse both roles."
  }

  assert {
    condition = alltrue([for name, role in aws_iam_role.job : jsondecode(role.assume_role_policy) == {
      Version = "2012-10-17"
      Statement = [{
        Effect    = "Allow"
        Action    = "sts:AssumeRoleWithWebIdentity"
        Principal = { Federated = "arn:aws:iam::659225405023:oidc-provider/token.actions.githubusercontent.com" }
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud"              = "sts.amazonaws.com"
            "token.actions.githubusercontent.com:sub"              = "repo:D-Eminence@182018869/hid-system@1317340803:environment:production-infrastructure-${name}"
            "token.actions.githubusercontent.com:ref"              = "refs/heads/dev"
            "token.actions.githubusercontent.com:job_workflow_ref" = "D-Eminence/hid-system/.github/workflows/production-infrastructure.yml@refs/heads/dev"
          }
          DateLessThan = { "aws:CurrentTime" = "2000-01-01T00:00:00Z" }
        }
      }]
    }])
    error_message = "Each role trusts only production-infrastructure.yml on dev, in its own environment, until open_until."
  }

  assert {
    condition = (
      aws_iam_role.job["plan"].name == "hid-production-infrastructure-plan" && aws_iam_role.job["plan"].max_session_duration == 3600 &&
      aws_iam_role.job["apply"].name == "hid-production-infrastructure-apply" && aws_iam_role.job["apply"].max_session_duration == 7200 &&
      length(aws_iam_role.job) == 2
    )
    error_message = "Exactly two short-session roles, with the names the workflow expects."
  }
}

run "opens_only_until_the_date_given" {
  command = plan
  # An hour inside the limit of 7 days, so the clock cannot change the result.
  variables { open_until = timeadd(timestamp(), "167h") }
  assert {
    condition = output.open_until != "2000-01-01T00:00:00Z" && alltrue([for role in aws_iam_role.job :
    jsondecode(role.assume_role_policy).Statement[0].Condition.DateLessThan["aws:CurrentTime"] == output.open_until])
    error_message = "Both roles must stop at the owner's date."
  }
}

run "refuses_to_stay_open_for_more_than_a_week" {
  command = plan
  variables { open_until = timeadd(timestamp(), "169h") }
  expect_failures = [var.open_until]
}

run "refuses_a_date_aws_could_misread" {
  command = plan
  variables { open_until = "1 February 2027" }
  expect_failures = [var.open_until]
}

run "the_plan_role_cannot_change_the_stack" {
  command = plan

  assert {
    condition = toset(flatten([for s in jsondecode(aws_iam_role_policy.helper["plan"].policy).Statement : s.Action])) == toset([
      "s3:GetObject", "s3:GetObjectVersion", "s3:PutObject", "s3:DeleteObject", "dynamodb:GetItem", "dynamodb:UpdateItem",
    "secretsmanager:GetSecretValue", "kms:Decrypt"])
    error_message = "The plan role reads, takes the release lease and writes only the state lock and the private copy."
  }

  assert {
    condition = toset(flatten([for s in jsondecode(aws_iam_role_policy.helper["plan"].policy).Statement : s.Resource if contains(flatten([s.Action]), "s3:PutObject")])) == toset([
      "arn:aws:s3:::health-identity-tfstate-a9a5ea0aaedf638c8a164acb43/health-identity/production/terraform.tfstate.tflock",
    "arn:aws:s3:::health-identity-tfstate-a9a5ea0aaedf638c8a164acb43/health-identity/production/apply-runs/*"])
    error_message = "The plan role must not write the state."
  }

  assert {
    condition     = aws_iam_role_policy_attachment.read["plan"].policy_arn == "arn:aws:iam::aws:policy/ReadOnlyAccess" && length(aws_iam_role_policy_attachment.read) == 2
    error_message = "ReadOnlyAccess is the only managed policy."
  }
}

run "the_apply_role_is_limited" {
  command = plan

  assert {
    condition = toset(flatten([for s in jsondecode(aws_iam_role_policy.changes.policy).Statement : s.Action])) == toset([
      "s3:PutObject", "kms:GenerateDataKey", "logs:PutMetricFilter", "cloudwatch:PutMetricAlarm", "cloudwatch:TagResource",
      "ecs:UpdateService", "ecs:RegisterTaskDefinition", "ecs:TagResource", "iam:PassRole",
    "elasticloadbalancing:ModifyTargetGroup", "elasticloadbalancing:ModifyTargetGroupAttributes", "s3:PutBucketCORS"])
    error_message = "Every write the apply role has is listed here on purpose. PassRole is its only IAM action."
  }

  assert {
    condition = [for s in jsondecode(aws_iam_role_policy.changes.policy).Statement : s.Action if contains(flatten([s.Resource]), "*")
    ] == ["ecs:RegisterTaskDefinition"]
    error_message = "Only RegisterTaskDefinition may name every resource."
  }

  assert {
    condition = alltrue([for s in jsondecode(aws_iam_role_policy.changes.policy).Statement :
      s.Condition.StringEquals["iam:PassedToService"] == "ecs-tasks.amazonaws.com" && length(s.Resource) == 26 &&
      alltrue([for r in s.Resource : can(regex("^arn:aws:iam::659225405023:role/hid-staging-([a-z-]+-(task|execution)|migration-(task|exec)-\\*)$", r))])
    if s.Action == "iam:PassRole"])
    error_message = "Only the stack's own ECS task and execution roles may be passed, and only to ECS tasks."
  }

  assert {
    condition = alltrue(flatten([for name in ["plan", "apply"] : [
      for action in ["iam:Create*", "iam:Put*", "iam:Attach*", "iam:Update*", "iam:Delete*", "sts:AssumeRole*", "kms:Schedule*", "kms:Put*",
        "rds:Delete*", "rds:Modify*", "backup:Delete*", "cloudtrail:Stop*", "cloudtrail:Delete*", "guardduty:Delete*", "s3:DeleteBucket*",
      "s3:PutBucketPolicy", "s3:DeleteObjectVersion", "s3:PutBucketPublicAccessBlock", "ecs:RunTask", "ecs:ExecuteCommand", "lambda:Invoke*"] :
      contains(one([for s in jsondecode(aws_iam_role_policy.limits[name].policy).Statement : s.Action if try(s.Sid, "") == "Never"]), action)
    ]]))
    error_message = "Both roles need the explicit denies: identities, keys, database, backups, audit, buckets."
  }

  assert {
    condition = alltrue(flatten([for name in ["plan", "apply"] : [
      for action in ["logs:GetLogEvents", "sqs:ReceiveMessage", "ecr:BatchGetImage", "pi:*", "ses:ListSuppressed*", "ses:GetMessageInsights", "lex:GetSession"] :
      contains(one([for s in jsondecode(aws_iam_role_policy.limits[name].policy).Statement : s.Action if try(s.Sid, "") == "NoData"]), action)
    ]]))
    error_message = "ReadOnlyAccess must not become a way to read data: logs, messages, images, query text, mail recipients."
  }

  assert {
    condition = alltrue(flatten([for name in ["plan", "apply"] : [
      for s in jsondecode(aws_iam_role_policy.limits[name].policy).Statement : s.Effect == "Deny"
    ]]))
    error_message = "The limits policy only denies."
  }

  assert {
    condition = (
      length(aws_iam_role_policy.limits["apply"].policy) + length(aws_iam_role_policy.helper["apply"].policy) +
    length(aws_iam_role_policy.changes.policy)) <= 10240
    error_message = "AWS allows 10,240 characters of inline policy for a role."
  }
}

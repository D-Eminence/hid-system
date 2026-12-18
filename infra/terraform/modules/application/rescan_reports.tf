# Private findings report of the daily image rescan (owner decision, 7
# December 2026): the full report the SSM status record cannot hold (it keeps
# counts only), in its own bucket, readable by the owner in the AWS console.
#
# - The rescan's existing writer role may only put objects: dated reports
#   under reports/daily/ (never overwritten) and reports/latest.json. It
#   cannot read, list or decrypt.
# - identity-api may read reports/latest.json only, for the admin System
#   health page's findings list.
# - Encrypted with the release key (no new key and its monthly cost), bound
#   to this bucket by the S3 encryption context.
#
# Created only with operations health and deployment automation, the same
# gate as the release-receipts-read policy, so the release key always exists.

locals {
  rescan_reports_enabled  = local.operations_health_enabled && local.automation_enabled
  rescan_report_bucket    = "hid-${local.runtime_environment}-rescan-reports-${var.deployment_account_id}-${var.aws_region}"
  rescan_report_daily     = "reports/daily/"
  rescan_report_latest    = "reports/latest.json"
  rescan_report_s3_domain = "s3.${var.aws_region}.amazonaws.com"
}

resource "aws_s3_bucket" "rescan_reports" {
  count         = local.rescan_reports_enabled ? 1 : 0
  bucket        = local.rescan_report_bucket
  force_destroy = false
  lifecycle { prevent_destroy = true }
}

resource "aws_s3_bucket_ownership_controls" "rescan_reports" {
  count  = local.rescan_reports_enabled ? 1 : 0
  bucket = aws_s3_bucket.rescan_reports[0].id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "rescan_reports" {
  count                   = local.rescan_reports_enabled ? 1 : 0
  bucket                  = aws_s3_bucket.rescan_reports[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "rescan_reports" {
  count  = local.rescan_reports_enabled ? 1 : 0
  bucket = aws_s3_bucket.rescan_reports[0].id
  versioning_configuration { status = "Enabled" }
}

# The release key with a bucket key: the encryption context is the bucket
# ARN, which the grants below require.
resource "aws_s3_bucket_server_side_encryption_configuration" "rescan_reports" {
  count  = local.rescan_reports_enabled ? 1 : 0
  bucket = aws_s3_bucket.rescan_reports[0].id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.deployment_releases[0].arn
    }
    bucket_key_enabled = true
  }
}

# Dated reports are kept 90 days. Earlier versions of reports/latest.json
# are kept 30 days, to compare runs or check that one was overwritten. On a
# versioned bucket each expired dated report leaves a delete marker; the last
# rule removes it once no version is left under it.
resource "aws_s3_bucket_lifecycle_configuration" "rescan_reports" {
  count  = local.rescan_reports_enabled ? 1 : 0
  bucket = aws_s3_bucket.rescan_reports[0].id

  rule {
    id     = "daily-90d"
    status = "Enabled"
    filter {
      prefix = local.rescan_report_daily
    }
    expiration {
      days = 90
    }
    noncurrent_version_expiration {
      noncurrent_days = 1
    }
  }

  rule {
    id     = "latest-history"
    status = "Enabled"
    filter {
      prefix = local.rescan_report_latest
    }
    noncurrent_version_expiration {
      noncurrent_days = 30
    }
  }

  rule {
    id     = "abort-mpu"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }

  rule {
    id     = "daily-delete-markers"
    status = "Enabled"
    filter {
      prefix = local.rescan_report_daily
    }
    expiration {
      expired_object_delete_marker = true
    }
  }

  depends_on = [aws_s3_bucket_versioning.rescan_reports]
}

# No allow-list deny, so the owner's own access through IAM is never locked
# out; reads are limited by IAM, and the two GitHub roles are denied them.
resource "aws_s3_bucket_policy" "rescan_reports" {
  count  = local.rescan_reports_enabled ? 1 : 0
  bucket = aws_s3_bucket.rescan_reports[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid      = "DenyInsecureTransport", Effect = "Deny", Principal = "*", Action = "s3:*",
        Resource = [aws_s3_bucket.rescan_reports[0].arn, "${aws_s3_bucket.rescan_reports[0].arn}/*"],
      Condition = { Bool = { "aws:SecureTransport" = "false" } } },
      { Sid      = "RequireKmsWrites", Effect = "Deny", Principal = "*", Action = "s3:PutObject",
        Resource = "${aws_s3_bucket.rescan_reports[0].arn}/*",
      Condition = { StringNotEquals = { "s3:x-amz-server-side-encryption" = "aws:kms" } } },
      { Sid      = "RequireReportKey", Effect = "Deny", Principal = "*", Action = "s3:PutObject",
        Resource = "${aws_s3_bucket.rescan_reports[0].arn}/*",
      Condition = { StringNotEquals = { "s3:x-amz-server-side-encryption-aws-kms-key-id" = aws_kms_key.deployment_releases[0].arn } } },
      { Sid      = "ImmutableDailyReports", Effect = "Deny", Principal = "*", Action = "s3:PutObject",
        Resource = "${aws_s3_bucket.rescan_reports[0].arn}/${local.rescan_report_daily}*",
      Condition = { StringNotEquals = { "s3:if-none-match" = "*" } } },
      { Sid      = "DenyReadToWriters", Effect = "Deny", Principal = "*", Action = "s3:GetObject*",
        Resource = "${aws_s3_bucket.rescan_reports[0].arn}/*",
      Condition = { ArnEquals = { "aws:PrincipalArn" = [aws_iam_role.rescan_status_writer[0].arn, aws_iam_role.release_read[0].arn] } } }
    ]
  })

  depends_on = [aws_s3_bucket_public_access_block.rescan_reports]
}

# The rescan's writer role: put the report objects, encrypt through S3 for
# this bucket only. No read, list or decrypt; a single-part put needs none.
resource "aws_iam_role_policy" "rescan_report_writer" {
  count = local.rescan_reports_enabled ? 1 : 0
  name  = "rescan-report-write"
  role  = aws_iam_role.rescan_status_writer[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "WriteRescanReports", Effect = "Allow", Action = ["s3:PutObject"],
      Resource = ["${aws_s3_bucket.rescan_reports[0].arn}/${local.rescan_report_daily}*", "${aws_s3_bucket.rescan_reports[0].arn}/${local.rescan_report_latest}"] },
      { Sid = "EncryptRescanReports", Effect = "Allow", Action = ["kms:GenerateDataKey"], Resource = aws_kms_key.deployment_releases[0].arn,
        Condition = { StringEquals = {
          "kms:ViaService"                   = local.rescan_report_s3_domain
          "kms:EncryptionContext:aws:s3:arn" = aws_s3_bucket.rescan_reports[0].arn
      } } }
    ]
  })
}

# identity-api: the latest findings only, for the admin page. The
# release-receipts-read policy already allows kms:Decrypt through S3; this
# grant stays explicit and bound to this bucket so it survives any later
# narrowing of that one.
resource "aws_iam_role_policy" "identity_rescan_findings_read" {
  count = local.rescan_reports_enabled ? 1 : 0
  name  = "rescan-findings-read"
  role  = aws_iam_role.task["identity-api"].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "ReadRescanFindings", Effect = "Allow", Action = ["s3:GetObject"],
      Resource = "${aws_s3_bucket.rescan_reports[0].arn}/${local.rescan_report_latest}" },
      { Sid = "DecryptRescanFindings", Effect = "Allow", Action = ["kms:Decrypt"], Resource = aws_kms_key.deployment_releases[0].arn,
        Condition = { StringEquals = {
          "kms:ViaService"                   = local.rescan_report_s3_domain
          "kms:EncryptionContext:aws:s3:arn" = aws_s3_bucket.rescan_reports[0].arn
      } } }
    ]
  })
}

output "rescan_report_store" {
  description = "Settings of the private findings report bucket, for tests and the handover; no report content."
  value = length(aws_s3_bucket.rescan_reports) == 1 ? {
    bucket        = aws_s3_bucket.rescan_reports[0].bucket
    force_destroy = aws_s3_bucket.rescan_reports[0].force_destroy
    ownership     = one(aws_s3_bucket_ownership_controls.rescan_reports[0].rule).object_ownership
    public_access_block = {
      block_public_acls       = aws_s3_bucket_public_access_block.rescan_reports[0].block_public_acls
      block_public_policy     = aws_s3_bucket_public_access_block.rescan_reports[0].block_public_policy
      ignore_public_acls      = aws_s3_bucket_public_access_block.rescan_reports[0].ignore_public_acls
      restrict_public_buckets = aws_s3_bucket_public_access_block.rescan_reports[0].restrict_public_buckets
    }
    versioning = one(aws_s3_bucket_versioning.rescan_reports[0].versioning_configuration).status
    encryption = [for rule in aws_s3_bucket_server_side_encryption_configuration.rescan_reports[0].rule : {
      sse_algorithm      = one(rule.apply_server_side_encryption_by_default).sse_algorithm
      kms_master_key_id  = one(rule.apply_server_side_encryption_by_default).kms_master_key_id
      bucket_key_enabled = rule.bucket_key_enabled
    }]
    lifecycle = [for rule in aws_s3_bucket_lifecycle_configuration.rescan_reports[0].rule : {
      id                   = rule.id
      status               = rule.status
      prefix               = try(one(rule.filter).prefix, null)
      expiration_days      = try(one(rule.expiration).days, null)
      delete_markers       = try(one(rule.expiration).expired_object_delete_marker, null)
      noncurrent_days      = try(one(rule.noncurrent_version_expiration).noncurrent_days, null)
      abort_multipart_days = try(one(rule.abort_incomplete_multipart_upload).days_after_initiation, null)
    }]
    policy = jsondecode(aws_s3_bucket_policy.rescan_reports[0].policy)
  } : null
}

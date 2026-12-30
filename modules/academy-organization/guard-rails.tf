# Service control policies: the most that anybody in the Academy's account can
# do, its administrator and its root user too. They give no right by
# themselves. AWS's own service-linked roles are not bound by them.

locals {
  automatic_role = "OrganizationAccountAccessRole"

  # Services that are global or answer from another region. Everything else
  # stays in the region of the server.
  outside_the_region = [
    "account:*", "artifact:*", "billing:*", "budgets:*", "ce:*",
    "cloudtrail:LookupEvents", "consolidatedbilling:*", "cur:*",
    "ec2:DescribeRegions", "freetier:*", "health:*", "iam:*",
    "invoicing:*", "notifications:*", "notifications-contacts:*",
    "organizations:*", "payments:*", "pricing:*",
    "s3:GetAccountPublicAccessBlock", "s3:GetBucketLocation",
    "s3:ListAllMyBuckets", "s3:PutAccountPublicAccessBlock",
    "sso:*", "sts:*", "support:*", "supportplans:*",
    "tag:GetResources", "tax:*", "trustedadvisor:*",
  ]

  always = {
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "OneRegion"
        Effect    = "Deny"
        NotAction = local.outside_the_region
        Resource  = "*"
        Condition = { StringNotEquals = { "aws:RequestedRegion" = local.region } }
      },
      {
        Sid    = "TheLogStaysOn"
        Effect = "Deny"
        Action = [
          "cloudtrail:DeleteTrail", "cloudtrail:PutEventSelectors",
          "cloudtrail:StopLogging", "cloudtrail:UpdateTrail",
        ]
        Resource = "*"
      },
      {
        Sid      = "NoStoredKeys"
        Effect   = "Deny"
        Action   = ["iam:CreateAccessKey", "iam:CreateLoginProfile", "iam:CreateUser"]
        Resource = "*"
      },
      {
        Sid    = "NoCopyOfTheDisk"
        Effect = "Deny"
        Action = [
          "ebs:StartSnapshot",
          "ec2:CopyImage", "ec2:CopySnapshot", "ec2:CopyVolumes",
          "ec2:CreateImage", "ec2:CreateInstanceExportTask",
          "ec2:CreateSnapshot", "ec2:CreateSnapshots",
          "ec2:CreateStoreImageTask", "ec2:ExportImage",
          "ec2:ModifyImageAttribute", "ec2:ModifySnapshotAttribute",
        ]
        Resource = "*"
      },
      {
        Sid      = "StaysInTheOrganisation"
        Effect   = "Deny"
        Action   = ["account:CloseAccount", "organizations:LeaveOrganization"]
        Resource = "*"
      },
    ]
  }

  # Attached after the first apply of the server: until then Terraform sets the
  # rules of the backup bucket, through the automatic role or the sign-in.
  after_first_apply = {
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "BackupsStay"
        Effect = "Deny"
        Action = [
          "s3:DeleteBucket", "s3:DeleteBucketPolicy", "s3:DeleteObject",
          "s3:DeleteObjectVersion", "s3:PutBucketAcl",
          "s3:PutBucketOwnershipControls", "s3:PutBucketPolicy",
          "s3:PutBucketPublicAccessBlock", "s3:PutBucketVersioning",
          "s3:PutEncryptionConfiguration", "s3:PutLifecycleConfiguration",
          "s3:PutReplicationConfiguration",
        ]
        Resource = [
          "arn:${local.partition}:s3:::${var.backup_bucket_name}",
          "arn:${local.partition}:s3:::${var.backup_bucket_name}/*",
        ]
      },
      {
        Sid       = "TheAutomaticRoleDoesNothing"
        Effect    = "Deny"
        Action    = "*"
        Resource  = "*"
        Condition = { ArnLike = { "aws:PrincipalArn" = "arn:${local.partition}:iam::*:role/${local.automatic_role}" } }
      },
    ]
  }
}

resource "aws_organizations_policy" "always" {
  name        = "academy-always"
  description = "The Academy's account: one region, no stored keys, no copy of the disk, the log stays on"
  type        = "SERVICE_CONTROL_POLICY"
  content     = jsonencode(local.always)
  tags        = var.tags

  depends_on = [aws_organizations_organization.this]
}

resource "aws_organizations_policy_attachment" "always" {
  policy_id = aws_organizations_policy.always.id
  target_id = aws_organizations_organizational_unit.academy.id
}

resource "aws_organizations_policy" "after_first_apply" {
  name        = "academy-backups-stay"
  description = "The Academy's account: nobody deletes a backup or changes its rules; the automatic admin role does nothing"
  type        = "SERVICE_CONTROL_POLICY"
  content     = jsonencode(local.after_first_apply)
  tags        = var.tags

  depends_on = [aws_organizations_organization.this]
}

resource "aws_organizations_policy_attachment" "after_first_apply" {
  count = var.server_is_built ? 1 : 0

  policy_id = aws_organizations_policy.after_first_apply.id
  target_id = aws_organizations_organizational_unit.academy.id
}

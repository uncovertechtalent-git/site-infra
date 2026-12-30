# The guard rails of the Academy's account. They give no right by themselves.
#
#   Service control policies   the most that anybody in the account can do, its
#                              administrator and its root user too
#   Resource control policy    who from outside may touch what is in the account
#
# AWS's own service-linked roles are not bound by them. That is why the account
# may use only the services on a short list: a service that is not on it cannot
# be switched on, and so its role cannot copy a disk either.
#
#   always           from the first day
#   backups_locked   after the first apply of the server
#   set_up_done      after the automatic admin role is no longer needed; stays on

locals {
  automatic_role = "OrganizationAccountAccessRole"

  # Services that are global or answer from another region.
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

  # What the server, its operators and Terraform need in the region.
  in_the_region = [
    "access-analyzer:*", "cloudtrail:*", "cloudwatch:*", "ec2:*",
    "ec2messages:*", "kms:*", "logs:*", "s3:*", "servicequotas:*",
    "ssm:*", "ssmmessages:*",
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
        Sid       = "OnlyTheseServices"
        Effect    = "Deny"
        NotAction = concat(local.outside_the_region, local.in_the_region)
        Resource  = "*"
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
        Action   = ["iam:CreateAccessKey", "iam:CreateLoginProfile", "iam:CreateSAMLProvider", "iam:CreateUser"]
        Resource = "*"
      },
      {
        Sid    = "NoCopyOfTheDisk"
        Effect = "Deny"
        Action = [
          "ec2:CopyImage", "ec2:CopySnapshot", "ec2:CopyVolumes",
          "ec2:CreateImage", "ec2:CreateInstanceExportTask",
          "ec2:CreateSnapshot", "ec2:CreateSnapshots",
          "ec2:CreateStoreImageTask", "ec2:ExportImage",
          "ec2:ModifyImageAttribute", "ec2:ModifySnapshotAttribute",
        ]
        Resource = "*"
      },
      {
        # A request through an access point carries another name than the bucket.
        Sid    = "NoSideDoorToABucket"
        Effect = "Deny"
        Action = [
          "s3:CreateAccessPoint", "s3:CreateAccessPointForObjectLambda",
          "s3:CreateMultiRegionAccessPoint",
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

  backups_locked = {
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
    ]
  }

  set_up_done = {
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "TheAutomaticRoleDoesNothing"
        Effect    = "Deny"
        Action    = "*"
        Resource  = "*"
        Condition = { ArnLike = { "aws:PrincipalArn" = "arn:${local.partition}:iam::*:role/${local.automatic_role}" } }
      },
      {
        # GitHub's is there by now, and no other issuer of tokens is trusted.
        Sid    = "NoOtherIssuer"
        Effect = "Deny"
        Action = [
          "iam:AddClientIDToOpenIDConnectProvider",
          "iam:CreateOpenIDConnectProvider",
          "iam:UpdateOpenIDConnectProviderThumbprint",
        ]
        Resource = "*"
      },
    ]
  }

  # Sign-ins of people and GitHub's tokens come in through other calls
  # (AssumeRoleWithSAML, AssumeRoleWithWebIdentity) and are not touched.
  nobody_from_outside = {
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "OnlyThisAccount"
        Effect    = "Deny"
        Principal = "*"
        Action    = ["s3:*", "sts:AssumeRole"]
        Resource  = "*"
        Condition = {
          StringNotEqualsIfExists = { "aws:PrincipalAccount" = aws_organizations_account.academy.id }
          BoolIfExists            = { "aws:PrincipalIsAWSService" = "false" }
        }
      },
    ]
  }

  switched = {
    backups_locked      = { on = var.backups_locked, type = "SERVICE_CONTROL_POLICY", content = local.backups_locked, name = "academy-backups-stay", description = "Nobody deletes a backup or changes the rules of its bucket" }
    set_up_done         = { on = var.set_up_done, type = "SERVICE_CONTROL_POLICY", content = local.set_up_done, name = "academy-set-up-done", description = "The automatic admin role does nothing; no other issuer of tokens" }
    nobody_from_outside = { on = var.set_up_done, type = "RESOURCE_CONTROL_POLICY", content = local.nobody_from_outside, name = "academy-nobody-from-outside", description = "No other account takes over a role or reads a bucket" }
  }
}

resource "aws_organizations_policy" "always" {
  name        = "academy-always"
  description = "One region, a short list of services, no stored keys, no copy of the disk, the log stays on"
  type        = "SERVICE_CONTROL_POLICY"
  content     = jsonencode(local.always)
  tags        = var.tags

  depends_on = [aws_organizations_organization.this]
}

resource "aws_organizations_policy_attachment" "always" {
  policy_id = aws_organizations_policy.always.id
  target_id = aws_organizations_organizational_unit.academy.id
}

resource "aws_organizations_policy" "switched" {
  for_each = local.switched

  name        = each.value.name
  description = each.value.description
  type        = each.value.type
  content     = jsonencode(each.value.content)
  tags        = var.tags

  depends_on = [aws_organizations_organization.this]
}

resource "aws_organizations_policy_attachment" "switched" {
  for_each = { for k, p in local.switched : k => p if p.on }

  policy_id = aws_organizations_policy.switched[each.key].id
  target_id = aws_organizations_organizational_unit.academy.id
}

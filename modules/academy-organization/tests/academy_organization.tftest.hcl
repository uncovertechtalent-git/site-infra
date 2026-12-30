mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-central-1" }
  }
  mock_data "aws_ssoadmin_instances" {
    defaults = { arns = ["arn:aws:sso:::instance/ssoins-example"], identity_store_ids = ["d-example"] }
  }
  mock_data "aws_identitystore_user" {
    defaults = { user_id = "11111111-2222-3333-4444-555555555555" }
  }
  mock_resource "aws_organizations_organization" {
    defaults = { id = "o-exampleexample", roots = [{ id = "r-exam", arn = "arn:aws:organizations::111111111111:root/o-exampleexample/r-exam", name = "Root", policy_types = [] }] }
  }
  mock_resource "aws_organizations_organizational_unit" {
    defaults = { id = "ou-exam-exampleu" }
  }
  mock_resource "aws_organizations_policy" {
    defaults = { id = "p-exampleexa" }
  }
  mock_resource "aws_organizations_account" {
    defaults = { id = "222222222222" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::example-log" }
  }
  mock_resource "aws_ssoadmin_permission_set" {
    defaults = { arn = "arn:aws:sso:::permissionSet/ssoins-example/ps-example" }
  }
}

variables {
  academy_account_name  = "Example"
  academy_account_email = "aws@example.org"
  backup_bucket_name    = "example-backups"
  state_bucket_name     = "example-state"
  log_bucket_name       = "example-log"
  change_user           = "owner"
  read_user             = "desk"
  server_is_built       = false
}

run "guard_rails_from_the_first_day" {
  command = apply

  assert {
    condition     = toset([for s in local.always.Statement : s.Sid]) == toset(["OneRegion", "TheLogStaysOn", "NoStoredKeys", "NoCopyOfTheDisk", "StaysInTheOrganisation"]) && alltrue([for s in local.always.Statement : s.Effect == "Deny" && s.Resource == "*"])
    error_message = "Five rules, all of them deny, for everything."
  }

  assert {
    condition     = one([for s in local.always.Statement : s if s.Sid == "OneRegion"]).Condition == { StringNotEquals = { "aws:RequestedRegion" = "eu-central-1" } }
    error_message = "One region."
  }

  assert {
    condition     = !anytrue([for a in local.outside_the_region : can(regex("^(\\*|ec2:\\*|s3:\\*|lambda:|rds:|ebs:|ssm:|cloudtrail:\\*)", a))])
    error_message = "No service that holds data or runs code is allowed outside the region."
  }

  assert {
    condition     = length(setsubtract(["iam:CreateUser", "iam:CreateAccessKey", "iam:CreateLoginProfile"], one([for s in local.always.Statement : s if s.Sid == "NoStoredKeys"]).Action)) == 0
    error_message = "No user, no key, no password."
  }

  assert {
    condition     = length(setsubtract(["ec2:CreateSnapshot", "ec2:CreateSnapshots", "ec2:CopySnapshot", "ec2:CopyVolumes", "ec2:CreateImage", "ec2:CopyImage", "ec2:ExportImage", "ec2:CreateInstanceExportTask", "ec2:CreateStoreImageTask", "ebs:StartSnapshot"], one([for s in local.always.Statement : s if s.Sid == "NoCopyOfTheDisk"]).Action)) == 0
    error_message = "Every way to copy the disk is closed."
  }

  assert {
    condition     = aws_organizations_policy_attachment.always.target_id == aws_organizations_organizational_unit.academy.id && aws_organizations_account.academy.parent_id == aws_organizations_organizational_unit.academy.id
    error_message = "The rules hang on the unit that the account is in."
  }

  assert {
    condition     = length(jsonencode(local.always)) < 10240 && length(jsonencode(local.after_first_apply)) < 10240
    error_message = "AWS accepts 10,240 characters for one policy."
  }

  assert {
    condition     = length(aws_organizations_policy_attachment.after_first_apply) == 0
    error_message = "The backup rules wait for the first apply of the server."
  }
}

run "backups_are_locked_after_the_first_apply" {
  command = apply

  variables {
    server_is_built = true
  }

  assert {
    condition     = length(aws_organizations_policy_attachment.after_first_apply) == 1
    error_message = "Attached."
  }

  assert {
    condition     = length(setsubtract(["s3:DeleteBucket", "s3:DeleteObject", "s3:DeleteObjectVersion", "s3:PutLifecycleConfiguration", "s3:PutBucketPolicy", "s3:DeleteBucketPolicy", "s3:PutBucketVersioning", "s3:PutEncryptionConfiguration", "s3:PutBucketPublicAccessBlock"], one([for s in local.after_first_apply.Statement : s if s.Sid == "BackupsStay"]).Action)) == 0
    error_message = "No file goes and no rule changes."
  }

  assert {
    condition     = toset(one([for s in local.after_first_apply.Statement : s if s.Sid == "BackupsStay"]).Resource) == toset(["arn:aws:s3:::example-backups", "arn:aws:s3:::example-backups/*"])
    error_message = "The bucket and everything in it, no other bucket."
  }

  assert {
    condition     = one([for s in local.after_first_apply.Statement : s if s.Sid == "TheAutomaticRoleDoesNothing"]).Condition.ArnLike["aws:PrincipalArn"] == "arn:aws:iam::*:role/OrganizationAccountAccessRole"
    error_message = "The automatic admin role is shut."
  }
}

run "two_sign_ins" {
  command = apply

  assert {
    condition     = alltrue([for p in aws_ssoadmin_permission_set.this : p.session_duration == "PT1H"])
    error_message = "One hour, the shortest that AWS offers."
  }

  assert {
    condition     = aws_ssoadmin_managed_policy_attachment.this["read"].managed_policy_arn == "arn:aws:iam::aws:policy/SecurityAudit"
    error_message = "The reading sign-in has AWS's audit policy, no more."
  }

  assert {
    condition = anytrue([
      for s in jsondecode(aws_ssoadmin_permission_set_inline_policy.read.inline_policy).Statement :
      s.Effect == "Deny" && contains(s.Action, "s3:GetObject") && s.Resource == "arn:aws:s3:::example-backups/*"
    ])
    error_message = "The reading sign-in is refused every backup file."
  }

  assert {
    condition = alltrue(flatten([
      for s in jsondecode(aws_ssoadmin_permission_set_inline_policy.read.inline_policy).Statement :
      [for a in s.Action : can(regex(":(Get|List|Describe)", a))]
    ]))
    error_message = "It reads."
  }
}

run "the_log_covers_every_account" {
  command = apply

  assert {
    condition     = aws_cloudtrail.organisation.is_organization_trail && aws_cloudtrail.organisation.is_multi_region_trail && aws_cloudtrail.organisation.enable_log_file_validation
    error_message = "Every account, every region, with proof against changes."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_s3_bucket_policy.log.policy).Statement :
      s.Condition.StringEquals["aws:SourceArn"] == "arn:aws:cloudtrail:eu-central-1:111111111111:trail/organisation" if s.Effect == "Allow"
    ])
    error_message = "Only this trail writes into the bucket."
  }
}

run "one_person_with_both_sign_ins_is_refused" {
  command = plan
  variables {
    read_user = "owner"
  }
  expect_failures = [var.read_user]
}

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
  backups_locked        = true
  set_up_done           = true
  github_subjects = [
    "repo:example@1111/app@2222:ref:refs/heads/main",
    "repo:example@1111/infra@3333:environment:academy-production",
  ]
}

run "guard_rails_from_the_first_day" {
  command = apply

  variables {
    backups_locked = false
    set_up_done    = false
  }

  # The plan warns while a switch is off.
  expect_failures = [check.every_guard_rail_is_on]

  assert {
    condition     = toset([for s in local.always.Statement : s.Sid]) == toset(["OneRegion", "TheLogStaysOn", "OnlyTheseServices", "NoStoredKeys", "NoCopyOfTheDisk", "NoSideDoorToABucket", "NoPublicBucketInTheAccount", "StaysInTheOrganisation"]) && alltrue([for s in local.always.Statement : s.Effect == "Deny" && s.Resource == "*"])
    error_message = "All of them deny, for everything."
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
    condition     = toset(one([for s in local.always.Statement : s if s.Sid == "OnlyTheseServices"]).NotAction) == toset(concat(local.outside_the_region, local.in_the_region)) && !contains(local.in_the_region, "*")
    error_message = "A list of services, without a wildcard for all."
  }

  assert {
    condition = !anytrue([
      for a in concat(local.outside_the_region, local.in_the_region) :
      contains(["access-analyzer", "backup", "cognito-identity", "datasync", "dlm", "drs", "ebs", "ec2-instance-connect", "guardduty", "inspector2", "iot", "lambda", "mgn", "ram", "rolesanywhere"], split(":", a)[0])
    ])
    error_message = "No service that copies a disk with a role of its own, hands out access, or runs code."
  }

  assert {
    condition     = length(setsubtract(["iam:CreateUser", "iam:CreateAccessKey", "iam:CreateLoginProfile", "iam:CreateSAMLProvider"], one([for s in local.always.Statement : s if s.Sid == "NoStoredKeys"]).Action)) == 0
    error_message = "No user, no key, no password."
  }

  assert {
    condition     = length(setsubtract(["ec2:CreateSnapshot", "ec2:CreateSnapshots", "ec2:CopySnapshot", "ec2:CopyVolumes", "ec2:CreateImage", "ec2:CopyImage", "ec2:ExportImage", "ec2:CreateInstanceExportTask", "ec2:CreateStoreImageTask"], one([for s in local.always.Statement : s if s.Sid == "NoCopyOfTheDisk"]).Action)) == 0
    error_message = "Every way to copy the disk is closed."
  }

  assert {
    condition     = keys(aws_organizations_policy_attachment.first_day) == ["always", "no_public_bucket", "only_our_github_callers"] && alltrue([for a in aws_organizations_policy_attachment.first_day : a.target_id == aws_organizations_organizational_unit.academy.id]) && aws_organizations_account.academy.parent_id == aws_organizations_organizational_unit.academy.id
    error_message = "The rules hang on the unit that the account is in."
  }

  assert {
    condition     = alltrue([for p in concat([for s in values(local.from_the_first_day) : s.content], [for s in values(local.switched) : s.content]) : length(jsonencode(p)) < 5120])
    error_message = "Short enough for every kind of policy."
  }

  assert {
    condition     = length(aws_organizations_policy_attachment.switched) == 0
    error_message = "The other rules wait for their switch."
  }
}

run "no_public_bucket_from_the_first_day" {
  command = apply

  assert {
    condition     = aws_organizations_policy.first_day["no_public_bucket"].type == "S3_POLICY" && jsondecode(aws_organizations_policy.first_day["no_public_bucket"].content).s3_attributes.public_access_block_configuration["@@assign"] == "all"
    error_message = "All four parts of the block, for every bucket, set above the account."
  }

  assert {
    condition     = contains(aws_organizations_organization.this.enabled_policy_types, "S3_POLICY")
    error_message = "The organisation has this kind of policy switched on."
  }

  assert {
    condition     = one([for s in local.always.Statement : s if s.Sid == "NoPublicBucketInTheAccount"]).Action == "s3:PutAccountPublicAccessBlock"
    error_message = "Nobody in the account changes the account's setting."
  }

  assert {
    condition     = one([for s in local.backups_locked.Statement : s if s.Sid == "NoBucketOpensItsBlock"]).Action == "s3:PutBucketPublicAccessBlock" && one([for s in local.backups_locked.Statement : s if s.Sid == "NoBucketOpensItsBlock"]).Resource == "*"
    error_message = "Nor a bucket's own setting, on any bucket, once the buckets are made."
  }
}

run "github_tokens_of_strangers_are_refused" {
  command = apply

  assert {
    condition     = aws_organizations_policy.first_day["only_our_github_callers"].type == "RESOURCE_CONTROL_POLICY" && one(local.only_our_github_callers.Statement).Effect == "Deny" && one(local.only_our_github_callers.Statement).Action == "sts:AssumeRoleWithWebIdentity" && one(local.only_our_github_callers.Statement).Principal == "*"
    error_message = "The kind of policy that binds callers from outside, for this one call."
  }

  # The rule worked out for each token as AWS does it: both conditions must hold
  # for the deny, and StringNotEquals compares exactly. null: no such key.
  assert {
    condition = alltrue([
      for token in [
        { sub = "repo:example@1111/app@2222:ref:refs/heads/main", refused = false },
        { sub = "repo:example@1111/infra@3333:environment:academy-production", refused = false },
        { sub = "repo:stranger@9999/app@8888:ref:refs/heads/main", refused = true },
        { sub = "repo:example@9999/app@2222:ref:refs/heads/main", refused = true },
        { sub = "repo:example@1111/app@2222:ref:refs/heads/other", refused = true },
        { sub = "repo:example@1111/app@2222:pull_request", refused = true },
        { sub = "repo:example@1111/infra@3333:ref:refs/heads/main", refused = true },
        { sub = "repo:example/app:ref:refs/heads/main", refused = true },
        { sub = null, refused = false },
      ] :
      token.refused == alltrue([
        one(local.only_our_github_callers.Statement).Condition.Null["token.actions.githubusercontent.com:sub"] == tostring(token.sub == null),
        !contains([for s in one(local.only_our_github_callers.Statement).Condition.StringNotEquals["token.actions.githubusercontent.com:sub"] : s], token.sub == null ? "" : token.sub),
      ])
    ])
    error_message = "Our two callers pass, every other token of GitHub is refused, and a call without one is left alone."
  }
}

run "a_subject_with_a_wildcard_is_refused" {
  command = plan
  variables {
    github_subjects = ["repo:example@1111/*", "repo:example@1111/infra@3333:environment:academy-production"]
  }
  expect_failures = [var.github_subjects]
}

run "a_subject_without_fixed_ids_is_refused" {
  command = plan
  variables {
    github_subjects = ["repo:example/app:ref:refs/heads/main", "repo:example@1111/infra@3333:environment:academy-production"]
  }
  expect_failures = [var.github_subjects]
}

run "backups_are_locked_after_the_first_apply" {
  command = apply

  variables {
    set_up_done = false
  }

  expect_failures = [check.every_guard_rail_is_on]

  assert {
    condition     = keys(aws_organizations_policy_attachment.switched) == ["backups_locked"]
    error_message = "This rule and no other."
  }

  assert {
    condition     = length(setsubtract(["s3:DeleteBucket", "s3:DeleteObject", "s3:DeleteObjectVersion", "s3:PutLifecycleConfiguration", "s3:PutBucketPolicy", "s3:DeleteBucketPolicy", "s3:PutBucketVersioning", "s3:PutEncryptionConfiguration", "s3:PutBucketPublicAccessBlock"], one([for s in local.backups_locked.Statement : s if s.Sid == "BackupsStay"]).Action)) == 0
    error_message = "No file goes and no rule changes."
  }

  assert {
    condition     = toset(one([for s in local.backups_locked.Statement : s if s.Sid == "BackupsStay"]).Resource) == toset(["arn:aws:s3:::example-backups", "arn:aws:s3:::example-backups/*"])
    error_message = "The bucket and everything in it, no other bucket."
  }
}

run "after_the_set_up_nobody_comes_in_from_outside" {
  command = apply

  variables {
    backups_locked = false
  }

  expect_failures = [check.every_guard_rail_is_on]

  assert {
    condition     = keys(aws_organizations_policy_attachment.switched) == ["nobody_from_outside", "set_up_done"]
    error_message = "Independent of the backup rule: opening the bucket rules does not open the account."
  }

  assert {
    condition     = one([for s in local.set_up_done.Statement : s if s.Sid == "TheAutomaticRoleDoesNothing"]).Condition.ArnLike["aws:PrincipalArn"] == "arn:aws:iam::*:role/OrganizationAccountAccessRole"
    error_message = "The automatic admin role is shut."
  }

  assert {
    condition     = one(local.nobody_from_outside.Statement).Condition.StringNotEqualsIfExists["aws:PrincipalAccount"] == "222222222222" && toset(one(local.nobody_from_outside.Statement).Action) == toset(["s3:*", "sts:AssumeRole"])
    error_message = "Only principals of this account take over a role in it or reach a bucket. An anonymous request is refused too: its account is \"anonymous\"."
  }

  assert {
    condition     = aws_organizations_policy.switched["nobody_from_outside"].type == "RESOURCE_CONTROL_POLICY"
    error_message = "The kind of policy that binds callers from outside."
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
      s.Effect == "Deny" && contains(flatten([s.Action]), "s3:GetObject") && s.Resource == "arn:aws:s3:::example-backups/*"
    ])
    error_message = "The reading sign-in is refused every backup file."
  }

  assert {
    condition = alltrue(flatten([
      for s in jsondecode(aws_ssoadmin_permission_set_inline_policy.read.inline_policy).Statement :
      [for a in flatten([s.Action]) : can(regex(":(Get|List|Describe)", a))]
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

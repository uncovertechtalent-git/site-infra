# What the top account of the organisation holds: the Academy's account, its
# guard rails, the log of sign-ins and changes, and who may sign in to it. No
# workload lives in this account.
#
#   main.tf          the organisation (made in the console, imported) and the account
#   guard-rails.tf   what nobody can do in the Academy's account, or to it from outside
#   log.tf           one CloudTrail trail for every account, in a bucket here
#   sign-in.tf       IAM Identity Center: the two sign-ins of the Academy's account

data "aws_partition" "current" {}
data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  partition  = data.aws_partition.current.partition
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region
}

resource "aws_organizations_organization" "this" {
  feature_set          = "ALL"
  enabled_policy_types = ["RESOURCE_CONTROL_POLICY", "S3_POLICY", "SERVICE_CONTROL_POLICY"]
  aws_service_access_principals = [
    "cloudtrail.amazonaws.com",
    "iam.amazonaws.com",
    "sso.amazonaws.com",
  ]

  lifecycle {
    prevent_destroy = true
  }
}

# Member accounts have no root password. It can be allowed from here when it is
# needed, and taken away again.
resource "aws_iam_organizations_features" "root_access" {
  enabled_features = ["RootCredentialsManagement", "RootSessions"]

  depends_on = [aws_organizations_organization.this]
}

resource "aws_organizations_organizational_unit" "academy" {
  name      = "academy"
  parent_id = aws_organizations_organization.this.roots[0].id
  tags      = var.tags
}

resource "aws_organizations_account" "academy" {
  name                       = var.academy_account_name
  email                      = var.academy_account_email
  parent_id                  = aws_organizations_organizational_unit.academy.id
  role_name                  = local.automatic_role
  iam_user_access_to_billing = "DENY"
  close_on_deletion          = false
  tags                       = var.tags

  lifecycle {
    prevent_destroy = true
    # AWS does not report these two back.
    ignore_changes = [role_name, iam_user_access_to_billing]
  }

  # The guard rails are on the unit before the account moves in.
  depends_on = [aws_organizations_policy_attachment.first_day]
}

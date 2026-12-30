# Two sign-ins for the Academy's account, both with a passkey and both gone
# after an hour or less:
#
#   change   full rights inside the guard rails. The owner approves each sign-in
#   read     the configuration, for plans and checks. Refused the backup files
#
# Identity Center is switched on by hand, once, in the region of the server. The
# people are made there too, so that AWS mails them their first link; here they
# are looked up by name.

data "aws_ssoadmin_instances" "this" {}

locals {
  instance_arn      = one(data.aws_ssoadmin_instances.this.arns)
  identity_store_id = one(data.aws_ssoadmin_instances.this.identity_store_ids)
  sign_ins = {
    change = { name = "AcademyChange", duration = "PT1H", user = var.change_user, description = "Change the Academy's account, inside the guard rails" }
    read   = { name = "AcademyRead", duration = "PT1H", user = var.read_user, description = "Read the configuration of the Academy's account" }
  }
}

data "aws_identitystore_user" "this" {
  for_each = local.sign_ins

  identity_store_id = local.identity_store_id

  alternate_identifier {
    unique_attribute {
      attribute_path  = "UserName"
      attribute_value = each.value.user
    }
  }
}

resource "aws_ssoadmin_permission_set" "this" {
  for_each = local.sign_ins

  instance_arn     = local.instance_arn
  name             = each.value.name
  description      = each.value.description
  session_duration = each.value.duration
  tags             = var.tags
}

resource "aws_ssoadmin_managed_policy_attachment" "this" {
  for_each = { change = "AdministratorAccess", read = "SecurityAudit" }

  instance_arn       = local.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.key].arn
  managed_policy_arn = "arn:${local.partition}:iam::aws:policy/${each.value}"
}

# SecurityAudit reads settings, no file contents. A plan also reads the state,
# the number of Ubuntu's image, and the release command.
resource "aws_ssoadmin_permission_set_inline_policy" "read" {
  instance_arn       = local.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this["read"].arn
  inline_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "State"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:ListBucket"]
        Resource = ["arn:${local.partition}:s3:::${var.state_bucket_name}", "arn:${local.partition}:s3:::${var.state_bucket_name}/*"]
      },
      {
        Sid      = "Documents"
        Effect   = "Allow"
        Action   = ["ssm:DescribeDocument", "ssm:DescribeDocumentPermission", "ssm:GetDocument", "ssm:ListTagsForResource"]
        Resource = "*"
      },
      {
        # AWS's public list of images, no parameter of this account.
        Sid      = "NumberOfTheImage"
        Effect   = "Allow"
        Action   = "ssm:GetParameter"
        Resource = "arn:${local.partition}:ssm:${local.region}::parameter/aws/service/canonical/*"
      },
      {
        # Listing stays possible: the monthly check looks for files that are too old.
        Sid      = "NeverABackupFile"
        Effect   = "Deny"
        Action   = ["s3:GetObject", "s3:GetObjectVersion"]
        Resource = "arn:${local.partition}:s3:::${var.backup_bucket_name}/*"
      },
    ]
  })
}

resource "aws_ssoadmin_account_assignment" "this" {
  for_each = local.sign_ins

  instance_arn       = local.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.key].arn
  principal_type     = "USER"
  principal_id       = data.aws_identitystore_user.this[each.key].user_id
  target_type        = "AWS_ACCOUNT"
  target_id          = aws_organizations_account.academy.id

  depends_on = [aws_ssoadmin_managed_policy_attachment.this, aws_ssoadmin_permission_set_inline_policy.read]
}

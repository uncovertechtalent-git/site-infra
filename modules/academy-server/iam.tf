# Three roles, no key anywhere:
#
#   server    the machine: reached through Session Manager and Run Command,
#             reads packages, adds backups
#   packing    the app repository's main branch: adds packages
#   release   one GitHub environment of this repository, with a reviewer: runs
#             the release command on this server

locals {
  token = "token.actions.githubusercontent.com"
  subjects = {
    packing = "${local.repository_subject.packing}:ref:refs/heads/main"
    release = "${local.repository_subject.release}:environment:${var.release_environment}"
  }
  # GitHub's immutable subject: names with their numeric ids.
  repository_subject = {
    for k, r in { packing = var.app_repository, release = var.release_repository } :
    k => "repo:${split("/", r.name)[0]}@${r.owner_id}/${split("/", r.name)[1]}@${r.id}"
  }
  role_policies = {
    packing = [
      {
        Sid      = "AddPackages"
        Effect   = "Allow"
        Action   = "s3:PutObject"
        Resource = "${aws_s3_bucket.this["packages"].arn}/packages/*"
      },
    ]
    release = [
      {
        Sid      = "OneCommand"
        Effect   = "Allow"
        Action   = "ssm:SendCommand"
        Resource = aws_ssm_document.release.arn
      },
      {
        Sid       = "OnOneServer"
        Effect    = "Allow"
        Action    = "ssm:SendCommand"
        Resource  = "arn:${local.partition}:ec2:${local.region}:${local.account_id}:instance/*"
        Condition = { StringEquals = { "ssm:resourceTag/Service" = var.name } }
      },
      {
        # AWS offers no narrower resource for reading the outcome.
        Sid      = "ReadTheOutcome"
        Effect   = "Allow"
        Action   = "ssm:ListCommandInvocations"
        Resource = "*"
      },
    ]
  }
}

resource "aws_iam_role" "github" {
  for_each = local.subjects

  name                 = "${var.name}-github-${each.key}"
  description          = "GitHub Actions: ${each.key} of ${var.name}"
  max_session_duration = 3600
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Federated = var.oidc_provider_arn }
        Action    = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "${local.token}:aud" = "sts.amazonaws.com"
            "${local.token}:sub" = each.value
          }
        }
      },
    ]
  })
  tags = var.tags
}

resource "aws_iam_role_policy" "github" {
  for_each = local.role_policies

  name   = each.key
  role   = aws_iam_role.github[each.key].id
  policy = jsonencode({ Version = "2012-10-17", Statement = each.value })
}

resource "aws_iam_role" "server" {
  name        = "${var.name}-server"
  description = "The ${var.name} server: managed through Systems Manager, reads packages, adds backups"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Service = "ec2.amazonaws.com" }
        Action    = "sts:AssumeRole"
      },
    ]
  })
  tags = var.tags
}

resource "aws_iam_instance_profile" "server" {
  name = "${var.name}-server"
  role = aws_iam_role.server.name
  tags = var.tags
}

# Written out instead of the managed policy AmazonSSMManagedInstanceCore, which
# also reads every parameter of the account.
resource "aws_iam_role_policy" "server" {
  name = "server"
  role = aws_iam_role.server.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "SystemsManagerAgent"
        Effect = "Allow"
        Action = [
          "ssm:UpdateInstanceInformation",
          "ssmmessages:CreateControlChannel",
          "ssmmessages:CreateDataChannel",
          "ssmmessages:OpenControlChannel",
          "ssmmessages:OpenDataChannel",
        ]
        Resource = "*"
      },
      {
        Sid      = "ReadPackages"
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = "${aws_s3_bucket.this["packages"].arn}/packages/*"
      },
      {
        Sid      = "AddBackups"
        Effect   = "Allow"
        Action   = "s3:PutObject"
        Resource = "${aws_s3_bucket.this["backups"].arn}/*"
      },
    ]
  })
}

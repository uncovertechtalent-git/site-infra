mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-central-1" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::example" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/example" }
  }
  mock_resource "aws_ssm_document" {
    defaults = { arn = "arn:aws:ssm:eu-central-1:123456789012:document/example-release" }
  }
}

variables {
  name                = "example"
  availability_zone   = "eu-central-1a"
  site_host           = "app.example.org"
  age_recipient       = "age1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq"
  app_settings        = { EXAMPLE_URL = "https://app.example.org" }
  package_bucket_name = "example-packages"
  backup_bucket_name  = "example-backups"
  oidc_provider_arn   = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
  app_repository      = { name = "example/app", owner_id = 1, id = 2 }
  release_repository  = { name = "example/infra", owner_id = 1, id = 3 }
  release_environment = "example-production"
}

run "only_web_ports_are_open" {
  command = apply

  assert {
    condition     = toset([for r in aws_vpc_security_group_ingress_rule.web : r.from_port]) == toset([80, 443]) && alltrue([for r in aws_vpc_security_group_ingress_rule.web : r.from_port == r.to_port])
    error_message = "80 and 443 in, nothing else."
  }

  assert {
    condition     = toset([for r in aws_vpc_security_group_egress_rule.out : r.from_port]) == toset([80, 443, 465])
    error_message = "Web and mail out, nothing else."
  }
}

run "machine_settings" {
  command = apply

  assert {
    condition     = aws_instance.this.instance_type == "t4g.micro" && aws_instance.this.credit_specification[0].cpu_credits == "standard"
    error_message = "The small machine, without credits that cost extra."
  }

  assert {
    condition     = aws_instance.this.metadata_options[0].http_tokens == "required" && aws_instance.this.metadata_options[0].http_put_response_hop_limit == 1
    error_message = "The metadata address needs a token and answers this machine only."
  }

  assert {
    condition     = aws_instance.this.root_block_device[0].encrypted && aws_ebs_volume.data.encrypted
    error_message = "Both disks are encrypted."
  }

  assert {
    condition     = local.user_data_bytes > 1000 && local.user_data_bytes <= 16384
    error_message = "The setup fits into the 16 KB that EC2 accepts."
  }
}

run "the_server_adds_backups_and_nothing_else" {
  command = apply

  assert {
    condition = toset(flatten([for s in jsondecode(aws_iam_role_policy.server.policy).Statement : s.Action])) == toset([
      "ssm:UpdateInstanceInformation",
      "ssmmessages:CreateControlChannel", "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel", "ssmmessages:OpenDataChannel",
      "s3:GetObject", "s3:PutObject",
    ])
    error_message = "No list, no delete, no parameter, no other service."
  }

  assert {
    condition     = [for s in jsondecode(aws_iam_role_policy.server.policy).Statement : s.Resource if s.Action == "s3:GetObject"] == ["arn:aws:s3:::example/packages/*"]
    error_message = "It reads packages, never backups."
  }

  assert {
    condition = alltrue([for k in ["packages", "backups"] : anytrue([
      for s in jsondecode(aws_s3_bucket_policy.this[k].policy).Statement :
      s.Effect == "Deny" && s.Action == "s3:PutObject" && try(s.Condition.Null["s3:if-none-match"], "") == "true"
    ])])
    error_message = "A name that exists is never written again."
  }

  assert {
    condition     = one(aws_s3_bucket_lifecycle_configuration.this["backups"].rule).expiration[0].days == 28
    error_message = "A backup lives 28 days."
  }
}

run "who_may_pack_and_who_may_release" {
  command = apply

  assert {
    condition     = jsondecode(aws_iam_role.github["packing"].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == "repo:example@1/app@2:ref:refs/heads/main"
    error_message = "Packages come from the main branch of the app repository only."
  }

  assert {
    condition     = jsondecode(aws_iam_role.github["release"].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == "repo:example@1/infra@3:environment:example-production"
    error_message = "A release comes from the environment with the reviewer only."
  }

  assert {
    condition     = toset(flatten([for s in jsondecode(aws_iam_role_policy.github["packing"].policy).Statement : s.Action])) == toset(["s3:PutObject"])
    error_message = "The packing job adds packages, nothing else."
  }

  assert {
    condition     = toset(flatten([for s in jsondecode(aws_iam_role_policy.github["release"].policy).Statement : s.Action])) == toset(["ssm:SendCommand", "ssm:ListCommandInvocations"])
    error_message = "The release role runs a command and reads the outcome."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_role_policy.github["release"].policy).Statement :
      s.Resource == aws_ssm_document.release.arn || try(s.Condition.StringEquals["ssm:resourceTag/Service"], "") == "example"
      if s.Action == "ssm:SendCommand"
    ])
    error_message = "One document, on the server with this tag."
  }

  assert {
    condition     = jsondecode(aws_ssm_document.release.content).parameters.commit.allowedPattern == "^[0-9a-f]{40}$"
    error_message = "The only input is a full commit id."
  }
}

run "the_private_key_is_refused" {
  command = plan
  variables {
    age_recipient = "AGE-SECRET-KEY-1EXAMPLE"
  }
  expect_failures = [var.age_recipient]
}

run "a_password_in_the_settings_is_refused" {
  command = plan
  variables {
    app_settings = { EXAMPLE_PASSWORD = "x" }
  }
  expect_failures = [var.app_settings]
}

run "a_setting_cannot_redirect_the_backup" {
  command = plan
  variables {
    app_settings = { BACKUP_BUCKET = "elsewhere" }
  }
  expect_failures = [var.app_settings]
}

run "older_than_thirty_days_is_refused" {
  command = plan
  variables {
    backup_days = 31
  }
  expect_failures = [var.backup_days]
}

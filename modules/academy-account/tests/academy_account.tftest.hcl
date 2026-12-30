mock_provider "aws" {
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::example-state" }
  }
}

variables {
  state_bucket_name = "example-state"
  state_writer_arns = ["arn:aws:iam::222222222222:role/aws-reserved/sso.amazonaws.com/*/AWSReservedSSO_Example_*"]
}

run "account_settings" {
  command = apply

  assert {
    condition     = aws_iam_openid_connect_provider.github.url == "https://token.actions.githubusercontent.com" && toset(aws_iam_openid_connect_provider.github.client_id_list) == toset(["sts.amazonaws.com"])
    error_message = "GitHub's issuer, for AWS only."
  }
}

run "a_window_on_the_server_lasts_an_hour_and_is_not_recorded" {
  command = apply

  assert {
    condition     = aws_ssm_document.session.name == "SSM-SessionManagerRunShell" && jsondecode(aws_ssm_document.session.content).inputs.maxSessionDuration == "60"
    error_message = "Session Manager reads this document; an hour at most."
  }

  assert {
    condition     = jsondecode(aws_ssm_document.session.content).inputs.s3BucketName == "" && jsondecode(aws_ssm_document.session.content).inputs.cloudWatchLogGroupName == ""
    error_message = "Nothing typed there is stored."
  }
}

run "every_role_of_every_account_is_refused" {
  command = plan
  variables {
    state_writer_arns = ["*"]
  }
  expect_failures = [var.state_writer_arns]
}

# The Academy's server, in the Academy's own account. Applied by the operator in
# a sign-in that the owner approves. CI validates and tests it and never plans
# it: no role of CI exists in that account. The academy-base stack comes first. Host name, bucket names, repository of the app, settings
# and the public backup key are in the operator's tfvars.
# Runbook: docs/academy.md.

data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

module "server" {
  source = "../../modules/academy-server"

  name                = "academy"
  availability_zone   = var.availability_zone
  site_host           = var.site_host
  age_recipient       = var.age_recipient
  app_settings        = var.app_settings
  package_bucket_name = var.package_bucket_name
  backup_bucket_name  = var.backup_bucket_name
  oidc_provider_arn   = data.aws_iam_openid_connect_provider.github.arn
  app_repository      = var.app_repository
  release_repository  = var.release_repository
  release_environment = "academy-production"
}

# The Academy's server. Operator-applied, like bootstrap: it brings roles of its
# own, and the CI apply role has no IAM permission. CI validates and tests it
# and never plans it. Host name, bucket names, repository of the app, settings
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

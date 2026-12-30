# The top account of the organisation: the Academy's account, its guard rails,
# the log of sign-ins and changes, and the sign-ins. Applied by the operator in
# a sign-in that the owner approves, never from the operator host (scripts/tf.sh
# refuses it there). CI validates
# and tests it and never plans it. Runbook: docs/academy.md, "Accounts".

# The organisation is made once in the console. From then on it is managed here.
import {
  to = module.academy.aws_organizations_organization.this
  id = var.organization_id
}

module "academy" {
  source = "../../modules/academy-organization"

  academy_account_name  = var.academy_account_name
  academy_account_email = var.academy_account_email
  backup_bucket_name    = var.backup_bucket_name
  state_bucket_name     = var.state_bucket_name
  log_bucket_name       = var.log_bucket_name
  change_user           = var.change_user
  read_user             = var.read_user
  github_subjects       = var.github_subjects
  backups_locked        = var.backups_locked
  set_up_done           = var.set_up_done
}

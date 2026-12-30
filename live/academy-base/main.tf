# The base of the Academy's account: state bucket, trust in GitHub's tokens,
# and settings for the whole account. It comes before the academy stack.
# Applied by the operator in a sign-in that the owner approves; CI validates
# and tests it and never plans it. Runbook: docs/academy.md, "Accounts".

module "account" {
  source = "../../modules/academy-account"

  state_bucket_name = var.state_bucket_name
  state_writer_arns = concat(
    ["arn:aws:iam::${var.aws_account_id}:role/aws-reserved/sso.amazonaws.com/*/AWSReservedSSO_AcademyChange_*"],
    var.automatic_role_exists ? ["arn:aws:iam::${var.aws_account_id}:role/OrganizationAccountAccessRole"] : [],
  )
}

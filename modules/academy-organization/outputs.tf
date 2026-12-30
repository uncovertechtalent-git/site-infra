output "academy_account_id" {
  description = "Number of the Academy's account, for the tfvars of its stacks."
  value       = aws_organizations_account.academy.id
}

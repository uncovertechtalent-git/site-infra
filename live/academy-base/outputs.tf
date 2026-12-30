output "state_bucket_name" {
  description = "State bucket, for the backend file of the Academy's stacks."
  value       = module.account.state_bucket_name
}

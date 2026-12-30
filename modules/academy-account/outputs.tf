output "state_bucket_name" {
  description = "State bucket, for the backend file of the Academy's stacks."
  value       = module.state_bucket.bucket_name
}

output "oidc_provider_arn" {
  description = "Trust in GitHub's tokens, used by the roles of the server."
  value       = aws_iam_openid_connect_provider.github.arn
}

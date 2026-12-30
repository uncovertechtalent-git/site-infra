output "public_ip" {
  description = "Fixed address of the server, for the DNS entry."
  value       = module.server.public_ip
}

output "instance_id" {
  description = "Machine id, for Session Manager."
  value       = module.server.instance_id
}

output "packing_role_arn" {
  description = "Variable AWS_PACKING_ROLE_ARN of the app repository."
  value       = module.server.packing_role_arn
}

output "packing_bucket" {
  description = "Variable AWS_PACKING_BUCKET of the app repository."
  value       = module.server.package_bucket_name
}

output "packing_region" {
  description = "Variable AWS_PACKING_REGION of the app repository."
  value       = module.server.region
}

output "release_role_arn" {
  description = "Secret AWS_RELEASE_ROLE_ARN of the environment academy-production."
  value       = module.server.release_role_arn
}

output "github_subjects" {
  description = "The two callers with a token of GitHub: the same as github_subjects in the organization stack."
  value       = module.server.github_subjects
}

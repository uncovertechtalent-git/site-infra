output "public_ip" {
  description = "Fixed address of the server, for the DNS entry."
  value       = module.server.public_ip
}

output "instance_id" {
  description = "Machine id, for Session Manager."
  value       = module.server.instance_id
}

output "packing_role_arn" {
  description = "Secret AWS_PACKING_ROLE_ARN of the app repository."
  value       = module.server.packing_role_arn
}

output "release_role_arn" {
  description = "Secret AWS_RELEASE_ROLE_ARN of the environment academy-production."
  value       = module.server.release_role_arn
}

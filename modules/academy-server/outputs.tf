output "public_ip" {
  description = "Fixed address of the server, for the DNS entry."
  value       = aws_eip.this.public_ip
}

output "instance_id" {
  description = "Machine id, for Session Manager."
  value       = aws_instance.this.id
}

output "packing_role_arn" {
  description = "Role of the app repository's packing job."
  value       = aws_iam_role.github["packing"].arn
}

output "package_bucket_name" {
  description = "Bucket that the packing job adds packages to."
  value       = aws_s3_bucket.this["packages"].bucket
}

output "region" {
  description = "Region of the server and its buckets."
  value       = local.region
}

output "release_role_arn" {
  description = "Role of the release workflow."
  value       = aws_iam_role.github["release"].arn
}

output "github_subjects" {
  description = "The two callers with a token of GitHub, for the guard rail in the organization stack."
  value       = values(local.subjects)
}

output "release_document" {
  description = "Name of the release command."
  value       = aws_ssm_document.release.name
}

output "user_data_bytes" {
  description = "Size of the first-boot setup; EC2 accepts 16384."
  value       = local.user_data_bytes
}

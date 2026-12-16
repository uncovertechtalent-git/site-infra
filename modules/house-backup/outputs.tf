output "bucket_name" {
  description = "Backup bucket: the target in Hyper Backup."
  value       = aws_s3_bucket.this.bucket
}

output "user_name" {
  description = "IAM user whose access key the NAS uses."
  value       = aws_iam_user.nas.name
}

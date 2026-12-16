variable "bucket_name" {
  description = "Name of the backup bucket. Set in tfvars and pushed with tf.sh push-vars."
  type        = string
}

variable "user_name" {
  description = "Name of the IAM user the NAS signs in as."
  type        = string
  default     = "house-backup-nas"
}

variable "noncurrent_version_days" {
  description = "Days a replaced or deleted object version stays recoverable."
  type        = number
  default     = 90
}

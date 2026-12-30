variable "aws_account_id" {
  description = "Number of the Academy's account, the only one this stack may change. Set in local tfvars."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "aws_account_id must be 12 digits."
  }
}

variable "region" {
  description = "Region of the Academy."
  type        = string
  default     = "eu-central-1"
}

variable "state_bucket_name" {
  description = "Bucket for the state of the Academy's stacks. Set in local tfvars."
  type        = string
}

variable "automatic_role_exists" {
  description = "True during the set-up. False once the automatic admin role is deleted."
  type        = bool
  default     = true
}

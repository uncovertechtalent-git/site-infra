variable "state_bucket_name" {
  description = "Bucket for the Terraform state of the Academy's stacks."
  type        = string
}

variable "state_writer_arns" {
  description = "Roles that may write the state: the sign-in for changes, and the automatic role until it is deleted. Wildcards are allowed inside the name that Identity Center makes."
  type        = list(string)

  validation {
    condition     = length(var.state_writer_arns) > 0 && alltrue([for a in var.state_writer_arns : can(regex("^arn:[a-z-]+:iam::[0-9]{12}:role/.+", a))])
    error_message = "Name at least one role, with the number of its account."
  }
}

variable "tags" {
  description = "Tags, on top of the provider default tags."
  type        = map(string)
  default     = {}
}

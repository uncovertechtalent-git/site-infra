variable "aws_account_id" {
  description = "Number of the top account, the only one this stack may change. Set in local tfvars."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "aws_account_id must be 12 digits."
  }
}

variable "region" {
  description = "Region of the log and of Identity Center. The guard rails keep the Academy's account in it."
  type        = string
  default     = "eu-central-1"
}

variable "organization_id" {
  description = "Id of the organisation (o-...). Set in local tfvars."
  type        = string

  validation {
    condition     = can(regex("^o-[a-z0-9]{10,32}$", var.organization_id))
    error_message = "organization_id looks like o-0123456789."
  }
}

variable "academy_account_name" {
  description = "Name of the Academy's account."
  type        = string
  default     = "Academy"
}

variable "academy_account_email" {
  description = "Address of the Academy account's root user. Set in local tfvars."
  type        = string
}

variable "backup_bucket_name" {
  description = "Backup bucket of the server. Set in local tfvars, the same as in the academy stack."
  type        = string
}

variable "state_bucket_name" {
  description = "State bucket of the Academy's stacks. Set in local tfvars, the same as in the academy-base stack."
  type        = string
}

variable "log_bucket_name" {
  description = "Bucket for the log of sign-ins and changes. Set in local tfvars."
  type        = string
}

variable "change_user" {
  description = "Identity Center user name for changes. Set in local tfvars."
  type        = string
}

variable "read_user" {
  description = "Identity Center user name for reading. Set in local tfvars."
  type        = string
}

variable "github_subjects" {
  description = "The two callers with a token of GitHub, with their fixed ids. Set in local tfvars; the academy stack puts out the same two."
  type        = list(string)
}

variable "backups_locked" {
  description = "Set to true after the first apply of the academy stack."
  type        = bool
  default     = false
}

variable "set_up_done" {
  description = "Set to true once both sign-ins work. It stays true."
  type        = bool
  default     = false
}

variable "academy_account_name" {
  description = "Name of the Academy's account."
  type        = string
}

variable "academy_account_email" {
  description = "Address of the account's root user. It belongs to no other AWS account and does not lead to a mailbox whose password is on a server."
  type        = string
}

variable "backup_bucket_name" {
  description = "Backup bucket of the server, for the guard rail that keeps its files."
  type        = string
}

variable "state_bucket_name" {
  description = "State bucket in the Academy's account, for the sign-in that reads."
  type        = string
}

variable "log_bucket_name" {
  description = "Bucket in this account for the log of sign-ins and changes."
  type        = string
}

variable "log_days" {
  description = "Days to keep the log."
  type        = number
  default     = 365

  validation {
    condition     = var.log_days >= 90
    error_message = "Keep the log for at least 90 days."
  }
}

variable "change_user" {
  description = "Identity Center user name of the person who changes the Academy's account."
  type        = string
}

variable "read_user" {
  description = "Identity Center user name of the operator who reads its configuration."
  type        = string

  validation {
    condition     = var.read_user != var.change_user
    error_message = "Two users: one sign-in on a machine opens every role of its user."
  }
}

variable "server_is_built" {
  description = "True after the first apply of the server: locks the backup bucket and shuts the automatic admin role."
  type        = bool
}

variable "tags" {
  description = "Tags, on top of the provider default tags."
  type        = map(string)
  default     = {}
}

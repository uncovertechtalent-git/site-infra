variable "aws_account_id" {
  description = "Number of the Academy's account, the only one this stack may change. Set in local tfvars."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "aws_account_id must be 12 digits."
  }
}

variable "region" {
  description = "Region of the server and its buckets."
  type        = string
  default     = "eu-central-1"
}

variable "availability_zone" {
  description = "Zone of the server and its data disk."
  type        = string
  default     = "eu-central-1a"
}

variable "site_host" {
  description = "Host name of the site. Set in local tfvars."
  type        = string
}

variable "age_recipient" {
  description = "Public half of the owner's age key for the backups. Set in local tfvars."
  type        = string
}

variable "app_settings" {
  description = "Settings of the app, without secrets. Set in local tfvars."
  type        = map(string)
}

variable "package_bucket_name" {
  description = "Bucket for the app's packages. Set in local tfvars."
  type        = string
}

variable "backup_bucket_name" {
  description = "Bucket for the encrypted backups. Set in local tfvars."
  type        = string
}

variable "app_repository" {
  description = "Repository of the app: name and numeric ids. Set in local tfvars."
  type        = object({ name = string, owner_id = number, id = number })
}

variable "release_repository" {
  description = "This repository: name and numeric ids (public; GitHub's immutable OIDC subject uses them)."
  type        = object({ name = string, owner_id = number, id = number })
  default     = { name = "uncovertechtalent-git/site-infra", owner_id = 257729892, id = 1421056340 }
}

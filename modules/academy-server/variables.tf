variable "name" {
  description = "Name of the server and prefix of everything that belongs to it."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}$", var.name))
    error_message = "name: lower case letters, digits and dashes."
  }
}

variable "site_host" {
  description = "The one host name the web server answers for."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9-]+\\.)+[a-z]{2,}$", var.site_host))
    error_message = "site_host is one host name, without https:// and without a port."
  }
}

variable "age_recipient" {
  description = "Public half of the owner's age key. Backups are encrypted to it; the private half never comes near the server."
  type        = string

  validation {
    condition     = can(regex("^age1[02-9ac-hj-np-z]{58}$", var.age_recipient))
    error_message = "age_recipient is an age public key (age1...). A key that starts with AGE-SECRET-KEY is the private half: never put it here."
  }
}

variable "app_settings" {
  description = "Settings of the app, as environment variables. No secret belongs here: a password is typed on the server and the setting names its file."
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for k, v in var.app_settings : can(regex("^[A-Z][A-Z0-9_]*$", k)) && !can(regex("[\"\\\\$`\\n]", v))])
    error_message = "Names in capitals; values without quotes, backslashes, dollar signs, backticks or line breaks."
  }

  validation {
    condition     = alltrue([for k in keys(var.app_settings) : !can(regex("^(PATH|HOST|PORT|HOME|USER|SHELL|IFS|ENV|BASH_.*|LD_.*|AWS_.*|NODE_.*|ACADEMY_DATA_DIR|DATA_VOLUME_ID|PACKAGE_BUCKET|BACKUP_BUCKET|AGE_RECIPIENT|SITE_HOST|APP_PORT|HEALTH_PATH|REMOVED_FILE|BACKUP_TIME_FILE)$", k))])
    error_message = "This name belongs to the server or its shell, not to the app."
  }

  validation {
    condition     = alltrue([for k in keys(var.app_settings) : !can(regex("(PASSWORD|SECRET|TOKEN)$", k))])
    error_message = "A secret does not belong in the settings. Name the file that holds it (..._FILE)."
  }
}

variable "health_path" {
  description = "Path of the app's health address. It answers JSON with \"database\": true when the database works."
  type        = string
  default     = "/health"

  validation {
    condition     = can(regex("^/[A-Za-z0-9/_-]*$", var.health_path))
    error_message = "health_path is a plain path."
  }
}

variable "backup_time_file" {
  description = "File in the data folder with the time of the last stored backup. The app reads it for its health address."
  type        = string
  default     = "last-backup"

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]*$", var.backup_time_file))
    error_message = "A plain file name."
  }
}

variable "removed_ids_file" {
  description = "File in the data folder with the ids of removed learners. Stored next to the backups, encrypted, whenever it changes."
  type        = string
  default     = "removed-ids"

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]*$", var.removed_ids_file))
    error_message = "A plain file name."
  }
}

variable "app_port" {
  description = "Port of the app on the local machine."
  type        = number
  default     = 3000
}

variable "mail_port" {
  description = "Port for outgoing mail over TLS."
  type        = number
  default     = 465
}

variable "node_major" {
  description = "Node release line, from NodeSource's package source."
  type        = number
  default     = 24
}

variable "instance_type" {
  description = "Machine type (ARM)."
  type        = string
  default     = "t4g.micro"

  validation {
    condition     = can(regex("^t4g\\.", var.instance_type))
    error_message = "The image and the package sources are for ARM (t4g)."
  }
}

variable "root_disk_gb" {
  description = "Size of the system disk."
  type        = number
  default     = 12
}

variable "data_disk_gb" {
  description = "Size of the data disk."
  type        = number
  default     = 8
}

variable "availability_zone" {
  description = "Zone of the machine and its data disk."
  type        = string
}

variable "vpc_cidr" {
  description = "Address range of the network."
  type        = string
  default     = "10.60.0.0/24"
}

variable "package_bucket_name" {
  description = "Bucket for the app's packages."
  type        = string
}

variable "backup_bucket_name" {
  description = "Bucket for the encrypted backups."
  type        = string
}

variable "backup_days" {
  description = "Days a backup lives. S3 deletes with a delay, so 28 keeps the promise of 30."
  type        = number
  default     = 28

  validation {
    condition     = var.backup_days >= 1 && var.backup_days <= 28
    error_message = "At most 28 days: nothing may be older than 30."
  }
}

variable "package_days" {
  description = "Days a package lives. The server keeps the versions it runs on its own disk."
  type        = number
  default     = 180
}

variable "oidc_provider_arn" {
  description = "ARN of the IAM OIDC provider for token.actions.githubusercontent.com."
  type        = string
}

variable "app_repository" {
  description = "Repository of the app: name (owner/name) and numeric ids. Its main branch adds packages."
  type        = object({ name = string, owner_id = number, id = number })
}

variable "release_repository" {
  description = "Repository with the release workflow: name (owner/name) and numeric ids."
  type        = object({ name = string, owner_id = number, id = number })
}

variable "release_environment" {
  description = "GitHub environment, with a required reviewer, whose jobs may release."
  type        = string
}

variable "tags" {
  description = "Tags, on top of the provider default tags."
  type        = map(string)
  default     = {}
}

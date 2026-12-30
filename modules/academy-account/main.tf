# The base of the Academy's account, before any server: the bucket for its
# Terraform state, the trust in GitHub's tokens, and settings that hold for the
# whole account.

module "state_bucket" {
  source = "../state-bucket"

  bucket_name           = var.state_bucket_name
  writer_principal_arns = var.state_writer_arns
  tags                  = var.tags
}

# Trust in the issuer only. Which repository may do what is in the roles of the
# server (modules/academy-server/iam.tf).
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  tags           = var.tags
}

resource "aws_s3_account_public_access_block" "this" {
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_ebs_encryption_by_default" "this" {
  enabled = true
}

# Session Manager takes its settings from the document with this name. A window
# on the server closes after an hour, or after 15 quiet minutes. Nothing typed
# there is recorded: a password and the second factor are typed in one.
resource "aws_ssm_document" "session" {
  name            = "SSM-SessionManagerRunShell"
  document_type   = "Session"
  document_format = "JSON"
  content = jsonencode({
    schemaVersion = "1.0"
    description   = "Session Manager: one hour, no recording"
    sessionType   = "Standard_Stream"
    inputs = {
      maxSessionDuration          = "60"
      idleSessionTimeout          = "15"
      s3BucketName                = ""
      s3KeyPrefix                 = ""
      s3EncryptionEnabled         = false
      cloudWatchLogGroupName      = ""
      cloudWatchEncryptionEnabled = false
      cloudWatchStreamingEnabled  = false
      kmsKeyId                    = ""
      runAsEnabled                = false
      runAsDefaultUser            = ""
      shellProfile                = { linux = "", windows = "" }
    }
  })
  tags = var.tags
}

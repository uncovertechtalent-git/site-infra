mock_provider "aws" {
  mock_resource "aws_s3_bucket" {
    defaults = {
      arn = "arn:aws:s3:::example-backup"
    }
  }

  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }
}

variables {
  bucket_name = "example-backup"
}

run "the_nas_user_cannot_destroy_history" {
  command = apply

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_user_policy.nas.policy).Statement :
      alltrue([for a in flatten([s.Action]) : !contains(["s3:*", "s3:DeleteObjectVersion", "s3:PutBucketVersioning", "s3:PutLifecycleConfiguration", "s3:DeleteBucket", "s3:PutBucketPolicy"], a)])
    ])
    error_message = "The NAS key must not delete versions or change the bucket."
  }

  assert {
    condition     = aws_s3_bucket_versioning.this.versioning_configuration[0].status == "Enabled"
    error_message = "Versioning keeps deleted objects recoverable."
  }
}

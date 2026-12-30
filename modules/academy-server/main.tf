# One small server for one Node app with one file of data, and what belongs to
# it: network, firewall, role, two buckets, and the command that puts a new
# version live. The machine holds nothing that cannot be built again: the app's
# data, the certificates and the installed versions are on a disk of their own.
#
#   network.tf   VPC with one public subnet; ports 80 and 443 in, nothing else
#   storage.tf   data disk, package bucket, backup bucket (add only, 28 days)
#   iam.tf       role of the server, role of the packing job, role of the release
#   release.tf   the one command the release role may run
#   setup.tf     what the machine installs and writes at first boot

data "aws_partition" "current" {}
data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  partition  = data.aws_partition.current.partition
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region
}

data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/26.04/stable/current/arm64/hvm/ebs-gp3/ami-id"
}

resource "aws_instance" "this" {
  ami                         = data.aws_ssm_parameter.ubuntu.insecure_value
  instance_type               = var.instance_type
  iam_instance_profile        = aws_iam_instance_profile.server.name
  user_data_base64            = local.user_data
  user_data_replace_on_change = true

  primary_network_interface {
    network_interface_id = aws_network_interface.this.id
  }

  # "unlimited" is the default of this machine type and can add charges.
  credit_specification {
    cpu_credits = "standard"
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "disabled"
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = var.root_disk_gb
    encrypted   = true
  }

  tags = merge(var.tags, { Name = var.name, Service = var.name })

  # The first boot installs packages, so the way out has to be there before it.
  depends_on = [aws_eip.this, aws_route.internet, aws_route_table_association.public, aws_vpc_security_group_egress_rule.out]

  lifecycle {
    # Ubuntu publishes images all the time. A running server updates itself; a
    # new image is used when the server is built again (-replace).
    ignore_changes = [ami]

    precondition {
      condition     = local.user_data_bytes <= 16384
      error_message = "The setup is larger than the 16 KB that EC2 accepts."
    }
  }
}

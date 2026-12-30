# The one command of the release role. Its input is a commit id, checked here
# and again on the server.
resource "aws_ssm_document" "release" {
  name            = "${var.name}-release"
  document_type   = "Command"
  document_format = "JSON"
  target_type     = "/AWS::EC2::Instance"
  content = jsonencode({
    schemaVersion = "2.2"
    description   = "Puts one version of ${var.name} live"
    parameters = {
      commit = {
        type           = "String"
        description    = "Full commit id"
        allowedPattern = "^[0-9a-f]{40}$"
      }
    }
    mainSteps = [
      {
        action = "aws:runShellScript"
        name   = "release"
        inputs = {
          timeoutSeconds = "900"
          runCommand     = ["/usr/local/sbin/academy-release {{ commit }}"]
        }
      },
    ]
  })
  tags = var.tags
}

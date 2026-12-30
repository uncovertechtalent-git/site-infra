# First boot, as cloud-init: package sources with their keys from this
# repository, settings, scripts and services, then academy-setup.

locals {
  files = "${path.module}/files"

  # Settings the server itself owns. The app's own settings come in through
  # var.app_settings.
  app_env = merge(var.app_settings, {
    HOST             = "127.0.0.1"
    PORT             = tostring(var.app_port)
    ACADEMY_DATA_DIR = "/srv/academy/data"
  })
  server_env = {
    AWS_REGION       = local.region
    DATA_VOLUME_ID   = aws_ebs_volume.data.id
    PACKAGE_BUCKET   = aws_s3_bucket.this["packages"].bucket
    BACKUP_BUCKET    = aws_s3_bucket.this["backups"].bucket
    AGE_RECIPIENT    = var.age_recipient
    SITE_HOST        = var.site_host
    APP_PORT         = tostring(var.app_port)
    HEALTH_PATH      = var.health_path
    REMOVED_FILE     = var.removed_ids_file
    BACKUP_TIME_FILE = var.backup_time_file
  }

  programs = ["academy", "academy-backup", "academy-release", "academy-setup"]
  units    = ["academy.service", "academy-backup.service", "academy-backup.timer", "academy-removed.service"]

  write_files = concat(
    [for f in local.programs : { path = "/usr/local/sbin/${f}", permissions = "0755", content = file("${local.files}/${f}") }],
    [for f in local.units : { path = "/etc/systemd/system/${f}", permissions = "0644", content = file("${local.files}/${f}") }],
    [
      {
        path        = "/etc/systemd/system/academy-removed.path"
        permissions = "0644"
        content     = templatefile("${local.files}/academy-removed.path.tftpl", { file = var.removed_ids_file })
      },
      {
        path        = "/etc/caddy/Caddyfile"
        permissions = "0644"
        content     = templatefile("${local.files}/Caddyfile.tftpl", { host = var.site_host, port = var.app_port })
      },
      { path = "/etc/academy/server.env", permissions = "0644", content = join("", [for k, v in local.server_env : "${k}=\"${v}\"\n"]) },
      { path = "/etc/academy/app.env", permissions = "0640", content = join("", [for k, v in local.app_env : "${k}=\"${v}\"\n"]) },
      { path = "/etc/nftables.conf", permissions = "0755", content = file("${local.files}/nftables.conf") },
      { path = "/etc/apt/apt.conf.d/52academy-updates", permissions = "0644", content = file("${local.files}/52academy-updates") },
      { path = "/etc/apt/preferences.d/nodejs", permissions = "0644", content = "Package: nodejs\nPin: origin deb.nodesource.com\nPin-Priority: 700\n" },
      { path = "/etc/needrestart/conf.d/50-academy.conf", permissions = "0644", content = "$nrconf{restart} = 'a';\n" },
      # Whole days are dropped, so one file covers one day.
      { path = "/etc/systemd/journald.conf.d/50-academy.conf", permissions = "0644", content = "[Journal]\nMaxFileSec=1day\nMaxRetentionSec=6day\nSystemMaxUse=300M\n" },
    ],
  )

  cloud_config = {
    package_update  = true
    package_upgrade = true
    swap            = { filename = "/swapfile", size = 1073741824 }
    apt = {
      conf = "DPkg::Lock::Timeout \"300\";\nAcquire::Retries \"5\";"
      sources = {
        "nodesource.list" = {
          source = "deb [arch=arm64 signed-by=$KEY_FILE] https://deb.nodesource.com/node_${var.node_major}.x nodistro main"
          key    = file("${local.files}/nodesource.asc")
        }
        "caddy.list" = {
          source = "deb [signed-by=$KEY_FILE] https://dl.cloudsmith.io/public/caddy/stable/deb/debian any-version main"
          key    = file("${local.files}/caddy.asc")
        }
      }
    }
    packages    = ["age", "awscli", "caddy", "jq", "needrestart", "nftables", "nodejs", "unattended-upgrades"]
    snap        = { commands = [["snap", "install", "amazon-ssm-agent", "--classic"]] }
    write_files = local.write_files
    runcmd      = [["/usr/local/sbin/academy-setup"]]
  }

  user_data = base64gzip("#cloud-config\n${jsonencode(local.cloud_config)}\n")
  # Base64 is 4 characters for every 3 bytes; EC2 counts the bytes.
  user_data_bytes = floor(length(local.user_data) / 4) * 3
}

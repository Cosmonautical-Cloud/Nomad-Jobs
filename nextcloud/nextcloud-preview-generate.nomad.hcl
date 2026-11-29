job "nextcloud-preview-generate" {
  datacenters = ["cosmonautical"]

  constraint {
    attribute = "${meta.inventory_groups}"
    operator  = "set_contains"
    value     = "cosmonautical"
  }
  type        = "batch"

  periodic {
    crons            = ["*/15 * * * *"]
    prohibit_overlap = true
  }

  group "preview-generate" {
    task "preview-generate" {
      driver = "raw_exec"

      artifact {
        source      = "https://download.nextcloud.com/server/releases/nextcloud-35.0.3.tar.bz2?archive=false"
        destination = "local/nextcloud-35.0.3.tar.bz2"
        mode        = "file"

        options {
          checksum = "sha256:58401440ce81b7f8d445a8c2a8027572b616ef83592f96b121fd15ec8a1aed35"
        }
      }

      env {
        NEXTCLOUD_APP_DIR                   = "${NOMAD_ALLOC_DIR}/data/nextcloud"
        NEXTCLOUD_DATA_DIR                  = "/Volumes/Cosmonautical/nextcloud/data"
        OBJC_DISABLE_INITIALIZE_FORK_SAFETY = "YES"
        PATH                                = "/opt/homebrew/opt/php@8.4/bin:/opt/homebrew/opt/php@8.4/sbin:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
        PHP_INI_SCAN_DIR                    = "/opt/homebrew/etc/php/8.4/conf.d:${NOMAD_TASK_DIR}/php-conf"
        PGGSSENCMODE = "disable"
      }

      template {
        data        = <<EOT
memory_limit = 2G
EOT
        destination = "local/php-conf/nextcloud.ini"
      }

      template {
        data        = <<EOT
POSTGRES_PASSWORD={{ key "nextcloud/DB_PASSWORD" }}
REDIS_PASSWORD={{ key "redis/PASSWORD" }}
REDIS_HOST={{ range service "redis" }}{{ .Address }}{{ end }}
REDIS_PORT={{ range service "redis" }}{{ .Port }}{{ end }}
EOT
        destination = "secrets/nextcloud.env"
        env         = true
      }

      template {
        data        = <<EOT
#!/bin/sh
set -eu

app="$NEXTCLOUD_APP_DIR"
persistent="/Volumes/Cosmonautical/nextcloud/persistent"

mkdir -p "${NOMAD_ALLOC_DIR}/data"
/usr/bin/tar -xjf "$NOMAD_TASK_DIR/nextcloud-35.0.3.tar.bz2" -C "${NOMAD_ALLOC_DIR}/data"

rm -rf "$app/config" "$app/custom_apps"
ln -s "$persistent/config" "$app/config"
ln -s "$persistent/custom_apps" "$app/custom_apps"

cd "$app"
exec /opt/homebrew/opt/php@8.4/bin/php occ preview:pre-generate
EOT
        destination = "local/run.sh"
        perms       = "755"
      }

      config {
        command = "${NOMAD_TASK_DIR}/run.sh"
      }

      resources {
        cpu    = 2
        memory = 2048
      }
    }
  }
}

job "dispatcharr" {
  datacenters = ["cosmonautical"]
  type        = "service"

  group "server" {
    count = 1

    # /data lives in the alloc dir on the node's own disk, restored from
    # and synced back to NFS by seed-data / sync-data. Sticky + migrate
    # carries it to the next alloc, so NFS is only read on a fresh node.
    ephemeral_disk {
      size    = 2048
      sticky  = true
      migrate = true
    }

    network {
      port "http" {
        static = 9191
      }
    }

    task "seed-data" {
      driver = "raw_exec"

      lifecycle {
        hook    = "prestart"
        sidecar = false
      }

      config {
        command = "/bin/sh"
        args = [
          "-c",
          <<-EOT
          set -eu
          durable_dir="/Volumes/Cosmonautical/dispatcharr"
          local_dir="$NOMAD_ALLOC_DIR/dispatcharr-data"

          # Once seeded (any restart on the same node, since the disk is
          # sticky), don't touch NFS at all, so an NFS outage can't block it.
          if [ -e "$local_dir/.seeded" ]; then
            echo "local data already seeded"
          else
            attempts=0
            until /sbin/mount | /usr/bin/grep -Fq " on /Volumes/Cosmonautical (nfs"; do
              attempts=$((attempts + 1))
              if [ "$attempts" -ge 30 ]; then
                echo "Cosmonautical NFS mount did not appear" >&2
                exit 1
              fi
              /bin/sleep 2
            done

            # Fails (and so fails the task) if the share is mounted but unusable.
            mkdir -p "$durable_dir" "$local_dir"
            echo "no local data found, restoring from $durable_dir"
            /usr/bin/rsync -a "$durable_dir/" "$local_dir/"
            touch "$local_dir/.seeded"
          fi

          mkdir -p "$local_dir/backups" "$local_dir/recordings" "$local_dir/uploads" "$local_dir/plugins"
          EOT
        ]
      }

      resources {
        cpu    = 1
        memory = 64
      }
    }

    task "sync-data" {
      driver = "raw_exec"

      lifecycle {
        hook    = "poststart"
        sidecar = true
      }

      config {
        command = "/bin/sh"
        args = [
          "-c",
          <<-EOT
          durable_dir="/Volumes/Cosmonautical/dispatcharr"
          local_dir="$NOMAD_ALLOC_DIR/dispatcharr-data"

          # No --delete: a broken local dir must never empty the backup.
          sync_data() {
            /usr/bin/rsync -a \
              --exclude=/.seeded --exclude=/cache/ --exclude=/logs/ \
              --exclude=/db/ --exclude='*.pid' \
              "$local_dir/" "$durable_dir/" || echo "sync to $durable_dir failed" >&2
          }

          trap 'sync_data; exit 0' INT TERM

          while true; do
            /bin/sleep 300 &
            wait $!
            sync_data
          done
          EOT
        ]
      }

      resources {
        cpu    = 1
        memory = 64
      }

      # Client max_kill_timeout is 30s; anything longer is silently capped.
      kill_timeout = "30s"
    }

    task "dispatcharr" {
      driver = "container"

      config {
        image = "ghcr.io/dispatcharr/dispatcharr:0.34.1-arm64"

        ports = ["http"]

        # The driver reports image isolation, so ${NOMAD_ALLOC_DIR} here
        # would be the in-container /alloc; spell out the host path instead.
        volumes = [
          "/opt/nomad/alloc/${NOMAD_ALLOC_ID}/alloc/dispatcharr-data:/data"
        ]
      }

      env {
        DISPATCHARR_ENV       = "modular"
        POSTGRES_HOST         = "postgres.service.consul"
        POSTGRES_PORT         = "5432"
        POSTGRES_DB           = "dispatcharr"
        POSTGRES_USER         = "dispatcharr"
        REDIS_HOST            = "redis.service.consul"
        REDIS_PORT            = "6379"
        DISPATCHARR_LOG_LEVEL = "info"
        DISPATCHARR_LOG_DIR = "/tmp/dispatcharr-logs"
        PUID = "1000"
        PGID = "1000"
      }

      template {
        data        = <<EOT
POSTGRES_PASSWORD={{ key "dispatcharr/DB_PASSWORD" }}
REDIS_PASSWORD={{ key "redis/PASSWORD" }}
EOT
        destination = "secrets/db.env"
        env         = true
      }

      service {
				name = "dispatcharr"
        port = "http"
        check {
          name     = "tcp"
          type     = "tcp"
          port     = "http"
          interval = "60s"
          timeout  = "15s"
        }
      }

      resources {
        cpu    = 1
        memory = 2048
      }
    }

    task "celery" {
      driver = "container"

      config {
        image = "ghcr.io/dispatcharr/dispatcharr:0.34.1-arm64"

        entrypoint = "/app/docker/entrypoint.celery.sh"

        volumes = [
          "/opt/nomad/alloc/${NOMAD_ALLOC_ID}/alloc/dispatcharr-data:/data"
        ]
      }

      env {
        DISPATCHARR_ENV       = "modular"
        POSTGRES_HOST         = "postgres.service.consul"
        POSTGRES_PORT         = "5432"
        POSTGRES_DB           = "dispatcharr"
        POSTGRES_USER         = "dispatcharr"
        REDIS_HOST            = "redis.service.consul"
        REDIS_PORT            = "6379"
        DISPATCHARR_WEB_HOST  = "dispatcharr.service.consul"
        DISPATCHARR_PORT      = "9191"
        DISPATCHARR_LOG_LEVEL = "info"
        DISPATCHARR_LOG_DIR = "/tmp/dispatcharr-logs"
        CELERY_MAX_WORKERS = "2"
        CELERY_MIN_WORKERS = "1"
        PUID = "1000"
        PGID = "1000"
      }

      template {
        data        = <<EOT
POSTGRES_PASSWORD={{ key "dispatcharr/DB_PASSWORD" }}
REDIS_PASSWORD={{ key "redis/PASSWORD" }}
EOT
        destination = "secrets/db.env"
        env         = true
      }

      resources {
        cpu    = 1
        memory = 2048
      }
    }
  }
}

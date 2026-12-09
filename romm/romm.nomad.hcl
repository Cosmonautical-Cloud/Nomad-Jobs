job "romm" {
  datacenters = ["cosmonautical"]

  constraint {
    attribute = "${meta.inventory_groups}"
    operator  = "set_contains"
    value     = "cosmonautical"
  }
  type        = "service"

  group "romm" {
    count = 1

    network {
      port "http" { static = 8086 }
    }

    # Idempotent bootstrap, re-run on every deploy: creates the `romm`
    # Postgres role/database on the shared postgres cluster if not already
    # there. RomM runs its own Alembic migrations against it on container
    # start - unlike guacamole's JDBC extension, no schema needs loading
    # here, and no user-bootstrap step either (OIDC_ALLOW_REGISTRATION
    # creates RomM's user record automatically on first Keycloak login).
    task "schema-init" {
      driver = "raw_exec"

      lifecycle {
        hook    = "prestart"
        sidecar = false
      }

      template {
        data        = <<-EOT
        #!/bin/sh
        set -eu

        psql="/opt/homebrew/opt/postgresql@18/bin/psql"
        host="{{ range service "postgres" }}{{ .Address }}{{ end }}"
        port="{{ range service "postgres" }}{{ .Port }}{{ end }}"

        export PGPASSWORD="{{ key "postgres/PATRONI_SUPERUSER_PASSWORD" }}"
        "$psql" -h "$host" -p "$port" -U violet -d postgres -v ON_ERROR_STOP=1 \
          -v romm_pw="{{ key "romm/DB_PASSWORD" }}" <<'SQL'
        SELECT 'CREATE ROLE romm LOGIN PASSWORD ' || quote_literal(:'romm_pw')
          WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'romm')\gexec
        SELECT 'CREATE DATABASE romm OWNER romm'
          WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'romm')\gexec
        SQL
        EOT
        destination = "secrets/schema-init.sh"
        perms       = "755"
      }

      config {
        command = "${NOMAD_SECRETS_DIR}/schema-init.sh"
      }

      resources {
        cpu    = 1
        memory = 64
      }
    }

    # assets/config/resources live in the alloc dir on the node's own disk;
    # /Volumes/Cosmonautical/romm is only a backup (seed-data / sync-data).
    # Sticky + migrate carries them to the next alloc, so NFS is only read
    # on a fresh node. The 1.3 TB ROM library can't move and stays on NFS.
    ephemeral_disk {
      size    = 4096
      sticky  = true
      migrate = true
    }

    # Restores /Volumes/Cosmonautical/romm into a fresh alloc (skipping NFS
    # entirely once seeded, so a restart during an NFS outage still comes
    # up), then writes config.yml. One task, not two, because prestart
    # tasks start in parallel. config.yml is idempotent and re-written on
    # every deploy: RomM 5.x no longer auto-detects a
    # `{platform}/roms/{game}` + `{platform}/bios` layout (our library's
    # actual structure) - without it config_manager logs a CRITICAL and the
    # startup script exits 0, which looks like a plain crash loop. Found
    # 2026-09-30 - see CHANGELOG.md.
    task "seed-data" {
      driver = "raw_exec"

      lifecycle {
        hook    = "prestart"
        sidecar = false
      }

      template {
        data        = <<-EOT
        #!/bin/sh
        set -eu
        local_dir="$NOMAD_ALLOC_DIR/romm-data"
        durable_dir="/Volumes/Cosmonautical/romm"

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
          /usr/bin/rsync -a --exclude=/resources/tmp/ "$durable_dir/" "$local_dir/"
          touch "$local_dir/.seeded"
        fi

        mkdir -p "$local_dir/assets" "$local_dir/config" "$local_dir/resources"
        cat > "$local_dir/config/config.yml" <<'YAML'
        filesystem:
          structure:
            default: "{platform}/roms/{game}"
            firmware: "{platform}/bios"
        YAML
        EOT
        destination = "local/seed-data.sh"
        perms       = "755"
      }

      config {
        command = "${NOMAD_TASK_DIR}/seed-data.sh"
      }

      resources {
        cpu    = 1
        memory = 64
      }
    }

    # assets (saves, states, screenshots) every 2 minutes; resources (~100k
    # files of re-downloadable cover art, slow to walk over NFS) every 30;
    # both once more on shutdown, assets first since the 30s kill timeout
    # may cut resources short. No --delete: a broken local dir must never
    # empty the backup.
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
          local_dir="$NOMAD_ALLOC_DIR/romm-data"
          durable_dir="/Volumes/Cosmonautical/romm"

          sync_dir() {
            /usr/bin/rsync -a --exclude=/tmp/ \
              "$local_dir/$1/" "$durable_dir/$1/" || echo "sync of $1 failed" >&2
          }

          trap 'sync_dir assets; sync_dir resources; exit 0' INT TERM

          n=0
          while true; do
            /bin/sleep 120 &
            wait $!
            sync_dir assets
            n=$((n + 1))
            if [ "$n" -ge 15 ]; then
              sync_dir resources
              n=0
            fi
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

    task "romm" {
      driver = "container"

      config {
        image = "rommapp/romm:5.5.2"
        ports = ["http"]

        # /Volumes/ROMs is the same NFS-backed ROM library nextcloud-roms-scan
        # indexes into Nextcloud. Originally mounted read-only so RomM
        # couldn't be a second writer into it, but RomM's own "add platform"
        # UI needs to create the platform's folder on disk - flipped to rw
        # 2026-09-30 once that was actually wanted (see CHANGELOG.md).
        # The rest bind the local alloc-dir copy. The driver reports image
        # isolation, so ${NOMAD_ALLOC_DIR} here would be the in-container
        # /alloc; spell out the host path instead.
        volumes = [
          "/Volumes/ROMs:/romm/library",
          "/opt/nomad/alloc/${NOMAD_ALLOC_ID}/alloc/romm-data/assets:/romm/assets",
          "/opt/nomad/alloc/${NOMAD_ALLOC_ID}/alloc/romm-data/config:/romm/config",
          "/opt/nomad/alloc/${NOMAD_ALLOC_ID}/alloc/romm-data/resources:/romm/resources"
        ]
      }

      env {
        ROMM_DB_DRIVER = "postgresql"
        DB_PORT        = "5432"
        DB_NAME        = "romm"
        DB_USER        = "romm"

        ROMM_PORT = "8086"

        # Auth: Keycloak OIDC (confidential client, authorization code flow -
        # unlike guacamole's OpenID extension, RomM supports a client secret
        # directly, so no public/implicit-flow workaround needed). RomM
        # creates its own user record on first login (OIDC_ALLOW_REGISTRATION
        # defaults true) - no JDBC-style authorization bootstrap required.
        OIDC_ENABLED   = "true"
        OIDC_CLIENT_ID = "romm"

        # Default (4) spawns 4 gunicorn workers on top of nginx, the RQ
        # worker/scan-worker, and the cron scheduler - all separate Python
        # processes loading the full app/SQLAlchemy metadata. That got a
        # worker OOM-killed at this job's original memory = 768 (see
        # CHANGELOG.md, 2026-09-30). 2 is plenty for single-tenant use and
        # keeps the footprint down even after the memory bump below.
        WEB_SERVER_CONCURRENCY = "2"
      }

      # Non-sensitive, deployment-specific config (URLs) - Nomad Variables,
      # not hardcoded here, so this spec is reusable against a different
      # environment/domain without editing the .hcl file. Sensitive values
      # stay in Consul KV (below) - see ../.agents/AGENTS.md's "Non-secret
      # config (Nomad Variables)" section. Populate via the HTTP API:
      # PUT /v1/var/nomad/jobs/romm {"Items": {"ROMM_BASE_URL": "...", ...}}
      # with all four keys read below.
      template {
        data        = <<EOT
{{ with nomadVar "nomad/jobs/romm" }}
ROMM_BASE_URL={{ .ROMM_BASE_URL }}
OIDC_PROVIDER={{ .OIDC_PROVIDER }}
OIDC_REDIRECT_URI={{ .OIDC_REDIRECT_URI }}
OIDC_SERVER_APPLICATION_URL={{ .OIDC_SERVER_APPLICATION_URL }}
{{ end }}
EOT
        destination = "local/romm-config.env"
        env         = true
      }

      template {
        data        = <<EOT
DB_HOST={{ range service "postgres" }}{{ .Address }}{{ end }}
DB_PASSWD={{ key "romm/DB_PASSWORD" }}
REDIS_HOST={{ range service "redis" }}{{ .Address }}{{ end }}
REDIS_PORT={{ range service "redis" }}{{ .Port }}{{ end }}
REDIS_PASSWORD={{ key "redis/PASSWORD" }}
ROMM_AUTH_SECRET_KEY={{ key "romm/AUTH_SECRET_KEY" }}
OIDC_CLIENT_SECRET={{ key "romm/OIDC_CLIENT_SECRET" }}
EOT
        destination = "secrets/romm.env"
        env         = true
      }

      # Metadata-provider credentials - keyOrDefault (not key) so the
      # template still renders, and the job still deploys, before these are
      # populated in Consul KV. RomM treats an empty value the same as the
      # var being unset (scraping for that provider just stays disabled).
      # See README's "Consul KV keys" table for where to get each key.
      template {
        data        = <<EOT
IGDB_CLIENT_ID={{ keyOrDefault "romm/IGDB_CLIENT_ID" "" }}
IGDB_CLIENT_SECRET={{ keyOrDefault "romm/IGDB_CLIENT_SECRET" "" }}
STEAMGRIDDB_API_KEY={{ keyOrDefault "romm/STEAMGRIDDB_API_KEY" "" }}
RETROACHIEVEMENTS_API_KEY={{ keyOrDefault "romm/RETROACHIEVEMENTS_API_KEY" "" }}
EOT
        destination = "secrets/romm-metadata.env"
        env         = true
      }

      service {
        name = "romm"
        port = "http"

        tags = [
          "traefik.enable=true",
          "traefik.http.routers.romm.rule=Host(`roms.cosmonautical.cloud`)",
          "traefik.http.routers.romm.entrypoints=websecure",
          "traefik.http.routers.romm.tls.certresolver=cf-dns"
        ]

        check {
          name     = "tcp"
          type     = "tcp"
          port     = "http"
          interval = "30s"
          timeout  = "10s"
        }
      }

      resources {
        cpu    = 2
        memory = 1536
      }
    }
  }
}

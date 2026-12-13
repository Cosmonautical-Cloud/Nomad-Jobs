# Rendered by both tasks. The Postgres address comes from Consul's catalog
# (only the Patroni primary passes the "postgres" service's checks), not from
# postgres.service.consul: Semaphore's Go resolver ignores macOS's
# /etc/resolver/consul and asks the LAN's DNS server, which can't resolve
# .consul. In the main task, a failover re-renders the file and restarts
# Semaphore onto the new primary.
locals {
  semaphore_config = <<-EOT
  {
    "postgres": {
      "host": "{{ range service "postgres" }}{{ .Address }}:{{ .Port }}{{ end }}",
      "user": "semaphore",
      "pass": "{{ key "semaphore/DB_PASSWORD" }}",
      "name": "semaphore",
      "options": {
        "sslmode": "disable"
      }
    },
    "dialect": "postgres",

    "port": ":3000",
    "web_host": "https://semaphore.cosmonautical.cloud",
    "tmp_path": "/opt/nomad/semaphore-tmp",

    "cookie_hash": "{{ key "semaphore/COOKIE_HASH" }}",
    "cookie_encryption": "{{ key "semaphore/COOKIE_ENCRYPTION" }}",
    "access_key_encryption": "{{ key "semaphore/ACCESS_KEY_ENCRYPTION" }}",

    "oidc_providers": {
      "keycloak": {
        "display_name": "Sign in with Cosmonautical",
        "provider_url": "https://auth.cosmonautical.cloud/realms/cosmonautical",
        "client_id": "semaphore",
        "client_secret": "{{ key "semaphore/OIDC_CLIENT_SECRET" }}",
        "redirect_url": "https://semaphore.cosmonautical.cloud/api/auth/oidc/keycloak/redirect"
      }
    }
  }
  EOT
}

job "semaphore" {
  datacenters = ["cosmonautical"]

  constraint {
    attribute = "${meta.inventory_groups}"
    operator  = "set_contains"
    value     = "cosmonautical"
  }
  type        = "service"

  group "semaphore" {
    count = 1

    ephemeral_disk {
      size    = 500
      migrate = true
      sticky  = true
    }

    network {
      port "http" { static = 3000 }
    }

    # Idempotent bootstrap, run once before the server starts:
    #   1. creates the `semaphore` Postgres role/database on the cluster's
    #      existing Patroni cluster (postgres.nomad.hcl) - safe to re-run,
    #      skips creation if they already exist.
    #   2. creates a pinned ansible venv at a fixed host-local path (outside
    #      this job's ephemeral_disk, same shape as minecraft.nomad.hcl's
    #      fetch-jdk) - skipped once already present.
    #   3. fetches the Semaphore binary itself, checksum-pinned, into this
    #      allocation's shared alloc dir so the main task can exec it.
    #   4. renders config.json (Postgres + OIDC + secrets) for the user
    #      commands below. The main task renders its own copy.
    #   5. provisions violet as an external (OIDC-only) admin account, plus
    #      a local break-glass admin for if Keycloak is ever unreachable -
    #      both skipped if they already exist.
    task "bootstrap" {
      driver = "raw_exec"

      lifecycle {
        hook    = "prestart"
        sidecar = false
      }

      template {
        data        = local.semaphore_config
        destination = "secrets/config.json"
      }

      template {
        data        = <<-EOT
        #!/bin/sh
        set -eu

        psql="/opt/homebrew/opt/postgresql@18/bin/psql"
        pg_host="{{ range service "postgres" }}{{ .Address }}{{ end }}"
        pg_port="{{ range service "postgres" }}{{ .Port }}{{ end }}"
        export PGPASSWORD="{{ key "postgres/PATRONI_SUPERUSER_PASSWORD" }}"

        "$psql" -h "$pg_host" -p "$pg_port" -U violet -d postgres -v ON_ERROR_STOP=1 \
          -v semaphore_pw="{{ key "semaphore/DB_PASSWORD" }}" <<'SQL'
        SELECT 'CREATE ROLE semaphore LOGIN PASSWORD ' || quote_literal(:'semaphore_pw')
          WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'semaphore')\gexec
        SELECT 'CREATE DATABASE semaphore OWNER semaphore'
          WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'semaphore')\gexec
        SQL

        # The venv lives on the host and outlives allocs, so reinstall
        # whenever the installed ansible doesn't match the pin.
        venv_dir="/opt/nomad/semaphore-ansible-venv"
        # renovate: datasource=pypi depName=ansible
        ansible_version="14.4.0"
        installed="$("$venv_dir/bin/python" -c 'import importlib.metadata as m; print(m.version("ansible"))' 2>/dev/null || true)"
        if [ "$installed" != "$ansible_version" ]; then
          [ -x "$venv_dir/bin/python" ] || /opt/homebrew/bin/python3.14 -m venv "$venv_dir"
          "$venv_dir/bin/pip" install --upgrade pip
          "$venv_dir/bin/pip" install "ansible==$ansible_version"
        fi

        bin_dir="$NOMAD_ALLOC_DIR/semaphore"
        mkdir -p "$bin_dir"
        if [ ! -x "$bin_dir/semaphore" ]; then
          tmp_tgz="$NOMAD_TASK_DIR/semaphore.tar.gz"
          curl -fsSL -o "$tmp_tgz" \
            "https://github.com/semaphoreui/semaphore/releases/download/v2.20.23/semaphore_2.20.23_darwin_arm64.tar.gz"
          echo "19138a60b4df64dbd701fe501f03775e362c0e76f84572819c3b5fada34507a4  $tmp_tgz" | shasum -a 256 -c -
          tar -xzf "$tmp_tgz" -C "$bin_dir" semaphore
          chmod 755 "$bin_dir/semaphore"
        fi

        if ! "$bin_dir/semaphore" user get --login violet --config "$NOMAD_SECRETS_DIR/config.json" >/dev/null 2>&1; then
          "$bin_dir/semaphore" user add --external --admin \
            --login violet --email "violet@cosmonautical.cloud" --name "Violet" \
            --config "$NOMAD_SECRETS_DIR/config.json"
        fi

        if ! "$bin_dir/semaphore" user get --login admin --config "$NOMAD_SECRETS_DIR/config.json" >/dev/null 2>&1; then
          "$bin_dir/semaphore" user add --admin \
            --login admin --email "admin@cosmonautical.cloud" --name "Break-glass admin" \
            --password "{{ key "semaphore/BOOTSTRAP_ADMIN_PASSWORD" }}" \
            --config "$NOMAD_SECRETS_DIR/config.json"
        fi
        EOT
        destination = "secrets/bootstrap.sh"
        perms       = "755"
      }

      config {
        command = "${NOMAD_SECRETS_DIR}/bootstrap.sh"
      }

      resources {
        cpu    = 2
        memory = 512
      }
    }

    task "semaphore" {
      driver = "raw_exec"

      config {
        command = "${NOMAD_ALLOC_DIR}/semaphore/semaphore"
        args    = ["server", "--config", "${NOMAD_SECRETS_DIR}/config.json"]
      }

      template {
        data        = local.semaphore_config
        destination = "secrets/config.json"
      }

      env {
        # ansible venv first so `ansible-playbook`/`ansible-galaxy` resolve
        # there; system git (needed for repo cloning) comes from /usr/bin.
        PATH = "/opt/nomad/semaphore-ansible-venv/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
      }

      service {
        name = "semaphore"
        port = "http"

        tags = [
          "traefik.enable=true",
          "traefik.http.routers.semaphore.rule=Host(`semaphore.cosmonautical.cloud`)",
          "traefik.http.routers.semaphore.entrypoints=websecure",
          "traefik.http.routers.semaphore.tls.certresolver=cf-dns"
        ]

        check {
          name     = "ping"
          type     = "http"
          path     = "/api/ping"
          port     = "http"
          interval = "10s"
          timeout  = "2s"
        }
      }

      resources {
        cpu    = 2
        memory = 1024
      }
    }
  }
}

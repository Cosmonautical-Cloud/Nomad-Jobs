job "mlx" {
  datacenters = ["cosmonautical"]
  type        = "service"

  # One model split across taurus (rank 0, serves the API) and orion
  # (rank 1) over a Thunderbolt 5 cable, with MLX's jaccl backend (RDMA).
  # The link addresses come from Nomadintosh's thunderbolt_link role, and the
  # rdma_enN names in each ibv_devices.json must match its interfaces.

  group "rank0" {
    count = 1

    constraint {
      attribute = "${attr.unique.hostname}"
      value     = "taurus.cosmonautical.cloud"
    }

    network {
      port "api" { static = 11435 }
      port "coordinator" { static = 11436 }
    }

    task "install" {
      driver = "raw_exec"

      lifecycle {
        hook    = "prestart"
        sidecar = false
      }

      artifact {
        source      = "https://files.pythonhosted.org/packages/py3/u/uv/uv-0.13.13-py3-none-macosx_11_0_arm64.whl"
        destination = "local/uv"

        options {
          archive  = "zip"
          checksum = "sha256:c2fb77e3002ee32e993f964a0f5edb2df289bf4e20ca0cc4f0b82e0668910c02"
        }
      }

      artifact {
        source      = "https://files.pythonhosted.org/packages/py3/m/mlx-lm/mlx_lm-0.32.2-py3-none-any.whl"
        destination = "local/wheels"

        options {
          checksum = "sha256:5c0991248cfff5872503d74f466d2532dd8cb7fb3670cb9be7a06d7305dadc04"
        }
      }

      env {
        HOME    = "/Users/violet"
        HF_HOME = "/Volumes/WD Black/huggingface"
      }

      config {
        command = "/bin/sh"
        args = [
          "-c",
          <<-EOT
          set -eu
          uv=$(echo "$NOMAD_TASK_DIR"/uv/uv-*.data/scripts/uv)
          chmod +x "$uv"
          venv="$NOMAD_ALLOC_DIR/venv"
          if [ ! -e "$venv/.installed" ]; then
            "$uv" venv --clear --managed-python --python 3.12 "$venv"
            "$uv" pip install --python "$venv/bin/python" "$NOMAD_TASK_DIR"/wheels/*.whl
            touch "$venv/.installed"
          fi
          mkdir -p "$HF_HOME/hub"
          EOT
        ]
      }

      resources {
        cpu    = 1
        memory = 512
      }
    }

    task "mlx" {
      driver = "raw_exec"

      template {
        destination = "local/ibv_devices.json"
        data        = <<-EOT
        [[null, "rdma_en4"], ["rdma_en3", null]]
        EOT
      }

      env {
        HOME                  = "/Users/violet"
        HF_HOME               = "/Volumes/WD Black/huggingface"
        MLX_RANK              = "0"
        MLX_JACCL_COORDINATOR = "172.31.250.1:${NOMAD_PORT_coordinator}"
        MLX_IBV_DEVICES       = "${NOMAD_TASK_DIR}/ibv_devices.json"
      }

      config {
        command = "${NOMAD_ALLOC_DIR}/venv/bin/mlx_lm.server"
        args = [
          "--host=0.0.0.0",
          "--port=${NOMAD_PORT_api}",
          "--max-tokens=8192",
        ]
      }

      service {
        name = "mlx"
        port = "api"

        check {
          type     = "http"
          path     = "/health"
          port     = "api"
          interval = "30s"
          timeout  = "5s"

          check_restart {
            limit = 2
            grace = "2m"
          }
        }

        check {
          name     = "generation"
          type     = "script"
          command  = "/bin/sh"
          interval = "5m"
          timeout  = "150s"

          args = [
            "-c",
            <<-EOT
            model=$(cat $(ls -tr "$NOMAD_ALLOC_DIR"/logs/mlx.stderr.[0-9]*) | sed -n 's#.*huggingface.co/api/models/\(.*\)/revision/main.*#\1#p' | tail -n 1)
            [ -n "$model" ] || { echo "no model loaded yet"; exit 0; }
            curl -sS -m 120 -o /dev/null "http://127.0.0.1:$NOMAD_PORT_api/v1/chat/completions" \
              -H 'Content-Type: application/json' \
              -d '{"model":"'"$model"'","max_tokens":1,"messages":[{"role":"user","content":"ping"}]}'
            code=$?
            [ "$code" -ne 28 ] || { echo "$model: no reply in 120s"; exit 2; }
            echo "$model: curl exit $code"
            EOT
          ]

          check_restart {
            limit = 3
            grace = "5m"
          }
        }
      }

      restart {
        attempts = 10
        interval = "30m"
        delay    = "15s"
        mode     = "delay"
      }

      resources {
        cpu    = 4
        memory = 8192
      }

      kill_timeout = "10s"
    }
  }

  group "rank1" {
    count = 1

    constraint {
      attribute = "${attr.unique.hostname}"
      value     = "orion.cosmonautical.cloud"
    }

    task "install" {
      driver = "raw_exec"

      lifecycle {
        hook    = "prestart"
        sidecar = false
      }

      artifact {
        source      = "https://files.pythonhosted.org/packages/py3/u/uv/uv-0.13.13-py3-none-macosx_11_0_arm64.whl"
        destination = "local/uv"

        options {
          archive  = "zip"
          checksum = "sha256:c2fb77e3002ee32e993f964a0f5edb2df289bf4e20ca0cc4f0b82e0668910c02"
        }
      }

      artifact {
        source      = "https://files.pythonhosted.org/packages/py3/m/mlx-lm/mlx_lm-0.32.2-py3-none-any.whl"
        destination = "local/wheels"

        options {
          checksum = "sha256:5c0991248cfff5872503d74f466d2532dd8cb7fb3670cb9be7a06d7305dadc04"
        }
      }

      env {
        HOME    = "/Users/violet"
        HF_HOME = "/Users/violet/.cache/huggingface"
      }

      config {
        command = "/bin/sh"
        args = [
          "-c",
          <<-EOT
          set -eu
          uv=$(echo "$NOMAD_TASK_DIR"/uv/uv-*.data/scripts/uv)
          chmod +x "$uv"
          venv="$NOMAD_ALLOC_DIR/venv"
          if [ ! -e "$venv/.installed" ]; then
            "$uv" venv --clear --managed-python --python 3.12 "$venv"
            "$uv" pip install --python "$venv/bin/python" "$NOMAD_TASK_DIR"/wheels/*.whl
            touch "$venv/.installed"
          fi
          mkdir -p "$HF_HOME/hub"
          EOT
        ]
      }

      resources {
        cpu    = 1
        memory = 512
      }
    }

    task "mlx" {
      driver = "raw_exec"

      template {
        destination = "local/ibv_devices.json"
        data        = <<-EOT
        [[null, "rdma_en4"], ["rdma_en3", null]]
        EOT
      }

      env {
        HOME                  = "/Users/violet"
        HF_HOME               = "/Users/violet/.cache/huggingface"
        MLX_RANK              = "1"
        MLX_JACCL_COORDINATOR = "172.31.250.1:11436"
        MLX_IBV_DEVICES       = "${NOMAD_TASK_DIR}/ibv_devices.json"
      }

      config {
        command = "${NOMAD_ALLOC_DIR}/venv/bin/mlx_lm.server"
        args = [
          "--max-tokens=8192",
        ]
      }

      service {
        name = "mlx-rank1"

        check {
          name     = "rank0 health over the link"
          type     = "script"
          command  = "/usr/bin/curl"
          args     = ["-fsS", "-m", "5", "-o", "/dev/null", "http://172.31.250.1:11435/health"]
          interval = "30s"
          timeout  = "10s"

          check_restart {
            limit = 2
            grace = "5m"
          }
        }
      }

      restart {
        attempts = 3
        interval = "2m"
        delay    = "15s"
        mode     = "delay"
      }

      resources {
        cpu    = 4
        memory = 2048
      }

      kill_timeout = "10s"
    }
  }
}

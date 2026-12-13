job "prowlarr" {
  datacenters = ["cosmonautical"]
  type        = "service"

  group "prowlarr" {
    count = 1

    # Its config and database are host-local on orion, not on NFS.
    constraint {
      attribute = "${attr.unique.hostname}"
      value     = "orion.cosmonautical.cloud"
    }

    network {
      port "http" {
        static = 9696
      }
    }

    task "prowlarr" {
      driver = "container"

      config {
        image = "linuxserver/prowlarr:3.1.0.5799-ls172"
        ports = ["http"]

        volumes = [
          "/Users/violet/Library/Application Support/Prowlarr:/config",
        ]

        env = {
          PUID = "501"
          PGID = "20"
        }
      }

      service {
        name = "prowlarr"
        port = "http"

        check {
          name     = "tcp"
          type     = "tcp"
          port     = "http"
          interval = "10s"
          timeout  = "2s"
        }
      }

      resources {
        cpu    = 1
        memory = 256
      }
    }
  }
}

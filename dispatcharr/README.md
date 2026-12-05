# dispatcharr

Runs [Dispatcharr](https://github.com/Dispatcharr/Dispatcharr)
(`ghcr.io/dispatcharr/dispatcharr:0.34.1-arm64`, container driver) — IPTV/EPG
management — as two tasks: `dispatcharr` (the web server, port `9191`) and `celery` (background
worker, same image, `entrypoint.celery.sh`, 1–2 workers).

Backed by its own database/role on the shared [`postgres`](../postgres)
cluster and DB index on [`redis`](../redis). **Points at `postgres.service.consul`
/ `redis.service.consul` directly as static env vars**, rather than the
`{{ range service "..." }}{{ .Address }}{{ end }}` template pattern most
other jobs here use — functionally equivalent (both resolve through Consul
DNS to the current leader/master), just a different mechanism; worth knowing
if `postgres`'s or `redis`'s Consul service naming ever changes.

All of `/data` lives on the node's own disk, in the alloc dir
(`$NOMAD_ALLOC_DIR/dispatcharr-data`, on a sticky, migrating ephemeral
disk). NFS is only a backup: `seed-data` (prestart) restores
`/Volumes/Cosmonautical/dispatcharr` into a fresh alloc. Once the alloc
dir is seeded (any restart on the same node) it doesn't touch NFS at all,
so a restart during an NFS outage still comes up. `sync-data` (poststart
sidecar) rsyncs it back every 5 minutes and once more on shutdown (within
the client's 30s `max_kill_timeout`), skipping `cache/`, `logs/`, `db/` and
`*.pid`. The sync never deletes, so a file removed locally stays in the
backup until removed there too. Nothing NFS-backed is bind-mounted into the
containers.

## Consul KV keys

| Key | Used for |
|---|---|
| `dispatcharr/DB_PASSWORD` | Postgres role password |
| `redis/PASSWORD` | Redis auth |

For history/rationale, see [`CHANGELOG.md`](../CHANGELOG.md).

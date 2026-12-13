# prowlarr

Runs Prowlarr (indexer manager for the *arr stack) from the
`linuxserver/prowlarr` image on the `container` driver, pinned to orion.
Its config and database live on orion's own disk
(`~/Library/Application Support/Prowlarr`, mounted at `/config`), not on
NFS, so moving it to another host means copying that directory first. No
Traefik tags: internal-only, like [`lidarr`](../lidarr),
[`radarr`](../radarr) and [`sonarr`](../sonarr).

The image tag is pinned (`<version>-ls<build>`) so Renovate can track it.
`renovate.json` has a `versioning` rule for linuxserver's tag format.

## Consul KV keys

None — no `template`/`{{ key ... }}` references in this job's spec.

For history/rationale, see [`CHANGELOG.md`](../CHANGELOG.md).

# Changelog

History and rationale for jobs managed in this repo. Job spec (`.nomad.hcl`)
files themselves stay lean — the "why" behind a decision, a fix, or a
workaround lives here instead, dated, so it's still findable without reading
through commit-by-commit diffs. This replaces the older convention (still
used in the separate hand-deployed `nomad-jobs` repo) of writing that
history as long inline HCL comments — same departure the jellify sibling
repo made.

Newest entries first, grouped by job.

## Renovate coverage (prowlarr, deemix, home-assistant, semaphore)

### 2026-12-13

An audit of every version running on the cluster found pins Renovate couldn't see:
- **prowlarr was in neither repo**, running the untagged `linuxserver/prowlarr` image. Added here
  as it was registered (job v8), with the image pinned to `3.1.0.5799-ls172` (what `latest`
  points at today) and a `versioning` rule for linuxserver's `<version>-ls<build>` tags.
  Terraform's first apply re-registers the existing job; no `terraform import` needed (see the
  README's "How these ended up under Terraform").
- **deemix** ran `:latest`. Pinned to `v4.8.0`, the same digest `latest` points at today.
- **home-assistant**'s node, zigbee2mqtt, ldap3, zeroconf and esphome locals, and node-red's two
  npm packages (moved into locals), now carry `# renovate:` comments. A new regex manager reads
  them, the same one the jellify repo uses. The esphome pair is grouped into one PR.
- **semaphore**'s `ansible==` pin is tracked the same way. Its venv is on the host and was only
  installed when missing, so a bump would never have applied. It now reinstalls when the
  installed version doesn't match the pin.

## mlx

### 2026-12-24

- **Added a `generation` check and shortened rank 1's restart delay.** Rank 1 died twice with
  `[METAL] ... kIOGPUCommandBufferCallbackErrorTimeout` (Dec 15 and Dec 24), each time on the
  first request after days idle. Rank 0 kept spinning with `/health` at 200, so nothing restarted
  it, and the second hang failed a Jellify release. On Dec 24, 7.6 GB of rank 0's 8.8 GB of GPU
  memory was swapped out. The likely cause is that rank 1's GPU times out waiting for rank 0 to
  page the weights back in, though this hasn't been reproduced. A one-token request every
  5 minutes should prevent that, and restarts rank 0 if it does hang.

### 2026-12-09

- **rank0's uv artifact checksum fixed.** Renovate's uv 0.13.13 bump (#52) set a checksum that
  doesn't match PyPI's `uv-0.13.13-py3-none-macosx_11_0_arm64.whl`. ae2b417 corrected it for
  rank1 and open-webui but missed rank0. rank0's `install` task failed with `Checksums did not
  match` (got `c2fb77e3…`), so mlx had been down since the 01:09 deploy, with rank1 waiting in
  its restart delay for a rank0 to join.

## Server-pinned raw_exec jobs

### 2026-12-09

- **Constrained to the `cosmonautical` inventory group** (`${meta.inventory_groups}`
  `set_contains "cosmonautical"`): guacamole, keycloak, nextcloud (+ cron, preview-generate,
  roms-scan, s3-backup), open-webui, openldap, postgres, postgres-backup, radarr, redis, romm,
  sabnzbd, seaweedfs-filer, semaphore, slskd, sonarr, traefik.
- Why: hubble (10.10.37.67), an Intel Mac in the `iot` group, is a client in the same
  `cosmonautical` datacenter with `raw_exec`. These jobs only had `distinct_hosts` (or nothing),
  so when taurus rebooted, Nomad placed the taurus Redis sentinel and Semaphore on hubble. Both
  failed (no `redis-sentinel`, no `psql`), and Semaphore's unlimited reschedule kept picking
  hubble. That left 2/3 sentinels and Semaphore down until hubble was made ineligible.
- Left alone: home-assistant (zigbee2mqtt runs on hubble on purpose), container-only jobs
  (hubble has no container driver), jobs already pinned by hostname (audiomuse-ai, jellyfin,
  lidarr, mlx, seaweedfs-nfs-backup), and the seaweedfs system job (hubble lacks the
  `seaweedfs-data` host volume, so it's never placed there).
- `nomad job plan`: in-place for every running group, Postgres and Redis included, so no
  restarts. Semaphore's plan replaces its failed hubble alloc.
## romm

### 2026-12-04

- **assets/config/resources are local; NFS is only a backup.** Same fix as
  dispatcharr's 2026-12-03 entry: RomM had to be restarted by hand on
  2026-11-30 and 2026-12-02 during the NFS trouble. The container now binds
  `$NOMAD_ALLOC_DIR/romm-data/{assets,config,resources}` on a sticky,
  migrating 4 GB ephemeral disk (~1.6 GB in use at the time). `seed-data`
  restores `/Volumes/Cosmonautical/romm` into a fresh alloc and skips NFS
  entirely once seeded, so a restart during an NFS outage still comes up.
  `sync-data` rsyncs
  `assets/` back every 2 minutes and `resources/` every 30, both on
  shutdown, without `--delete`.
- `ensure-config` is folded into `seed-data` and writes `config.yml` into
  the local `config/` dir: Nomad starts prestart tasks in parallel, so a
  separate task could race the seed's rsync.
- `/Volumes/ROMs` (1.3 TB, shared with `nextcloud-roms-scan`) stays a
  direct NFS bind mount, so a stale ROM library mount still breaks scans and
  downloads.
- `kill_timeout` is `30s`, the client's `max_kill_timeout`; dispatcharr's
  `60s` is silently capped to that.

## dispatcharr

### 2026-12-05

- **`seed-data` skips NFS once seeded.** It used to wait up to 60s for the
  Cosmonautical NFS mount before checking `.seeded`, so even a restart on
  the same node, with `/data` already local, failed while NFS was down. It
  now checks `.seeded` first and only waits for NFS when it has to restore,
  the same as romm and penpot (2026-12-04).
- `sync-data`'s `kill_timeout` is `30s`, the client's `max_kill_timeout`.
  The `60s` it had was silently capped to that anyway.

### 2026-12-03

- **`/data` is local; NFS is only a backup.** Container tasks' NFS bind
  mounts kept going stale (EBADF on `/data/plugins`, 2026-11-29 and
  2026-11-30) while the host's own mount was fine. Both containers now bind
  only `$NOMAD_ALLOC_DIR/dispatcharr-data` on a sticky, migrating ephemeral
  disk, the same pattern as the jellify game servers. `seed-data` restores
  it from `/Volumes/Cosmonautical/dispatcharr` on a fresh alloc;
  `sync-data` rsyncs it back every 5 minutes and on shutdown.
- **Fixes a reschedule trap.** #35 dropped the orion pin, but `/data` was
  still the host path `~/dispatcharr-local/data`, which only exists on
  orion. Anywhere else it would have started with an empty `/data`.
- The volume binds spell out `/opt/nomad/alloc/${NOMAD_ALLOC_ID}/alloc/...`:
  `nomad-driver-container` reports image isolation, so `${NOMAD_ALLOC_DIR}`
  in task config interpolates to the in-container `/alloc`.
- `/Volumes/Cosmonautical/dispatcharr` was seeded by hand from orion's
  `~/dispatcharr-local/data` (minus `cache/`, `logs/`, and the unused
  embedded-Postgres `db/`) plus the old `dispatcharr-plugins` share. The old
  `dispatcharr-{backups,recordings,uploads,plugins}` shares and orion's
  local dir are no longer used.

## ollama

### 2026-11-24

- **Removed.** MLX ([`mlx`](mlx)) replaced it as Open WebUI's model
  backend, and the job was already gone from the cluster. Dropping its
  `main.tf` resource keeps the next apply from bringing it back. The
  Homebrew `ollama` formula on taurus and its models on
  `/Volumes/WD Black/ollama-models` are left in place.

## mlx

### 2026-11-29

- **Rank 0 uses `rdma_en4`.** The Thunderbolt 5 cable was replaced, and on
  taurus it now sits in Thunderbolt 3 (`en4`) instead of Thunderbolt 1
  (`en2`). Orion's end is still `en3`. Nomadintosh's `thunderbolt_link`
  inventory for taurus moved to `en4` too.

### 2026-11-25

- **Down since 2026-11-24 19:08.** Rank 0 failed its health check and was
  restarted, but rank 1 on orion never exited. It sat at 100% CPU for 36
  hours with its coordinator connection in `CLOSE_WAIT`, so none of the 34
  rank 0 restarts could join it. Rank 0 then hit the default restart policy
  (2 attempts, `fail`) and waited on delayed reschedules. Fixed by restarting
  rank 1, then forcing a rank 0 reschedule.
- **Rank 1 now has a health check**: a `script` check on a new `mlx-rank1`
  service curls rank 0's `/health` over the Thunderbolt link, and
  `check_restart` (limit 2, grace 5m) restarts rank 1 when rank 0 is gone.
  Rank 0's `/health` check stays as it was: it returns 503 only when the
  generation thread has died, so it wasn't misfiring.
- **Rank 0 restarts in `delay` mode** (10 attempts per 30m, 15s apart, the
  same as rank 1) instead of giving up after 2.
- After the restarts, the link itself turned out broken: Nomadintosh's
  `thunderbolt_link` script had written each host's own MAC into its ARP
  entry for the peer. That's fixed in Nomadintosh 6.5.2
  (Cosmonautical-Cloud/Nomadintosh#40).

### Unreleased

- **Split across taurus and orion over Thunderbolt 5.** The single `mlx`
  group became `rank0` (taurus, serves the API) and `rank1` (orion), joined
  by MLX's `jaccl` backend (RDMA over Thunderbolt). This fits models up to
  roughly twice the size either 24 GB Mac could hold alone. mlx-lm's server
  shares each request with every rank, so model swapping still works. The
  distributed env (`MLX_RANK`, `MLX_JACCL_COORDINATOR`, `MLX_IBV_DEVICES`)
  is set per group rather than with `mlx.launch`, which would start orion's
  half over SSH outside Nomad. Needs RDMA enabled from Recovery on both and
  Nomadintosh's `thunderbolt_link` role. Rank 1 reserves 2 GB, as Nomad had
  ~2.5 GB of orion left to allocate (orion had ~15 GB actually free).

### 2026-11-23

- **New job: `mlx_lm.server` 0.32.2 on taurus**, port `11435`, to try MLX
  in place of Ollama. Runs next to `ollama` for now, with both connected in
  Open WebUI. mlx-lm and uv are PyPI wheels fetched by go-getter, and the
  venv is built by a prestart task, so no Homebrew formula is needed.
  Models aren't fetched at deploy time. The server downloads one on its
  first request, and models are added from Open WebUI's connection Model
  IDs. Gemma 4 12B on MLX is `gemma4_unified`, which this mlx-lm can't
  load. Memory is 8 GB, which
  is what taurus has left while Ollama keeps its 8 GB.

## open-webui

### 2026-12-04

- **`install` artifacts moved from `local/` to `tmp/`.** The sticky
  ephemeral disk migrates each task's `local/` into the new alloc, so the
  uv 0.13.9 → 0.13.12 / open-webui 0.13.4 → 0.13.5 bump left both versions
  side by side. The `uv-*.data` glob then matched two paths, `chmod` failed,
  and `install` crash-looped until the alloc failed. The task's `tmp/` isn't
  migrated, so each alloc only sees the artifacts from its own job version.
  (The venv was never affected: it lives in `alloc/`, outside `alloc/data`,
  so it's rebuilt for every new alloc.)

### 2026-11-24

- **Ollama connection dropped** with the `ollama` job:
  `OLLAMA_BASE_URL` is gone and `ENABLE_OLLAMA_API = "false"`. Both only
  seed a fresh database. On the running instance, turn the Ollama API off
  in Admin Settings > Connections.

### 2026-11-23

- **0.12.4 → 0.13.4, and no longer pinned to taurus.** It used to run from
  a hand-made miniconda env on taurus (Python 3.11), with `DATA_DIR`
  defaulting to that env's `site-packages/open_webui/data`. An `install`
  prestart now fetches uv and the Open WebUI wheel with go-getter and
  builds a Python 3.12 venv in the alloc, so any node can run it.
- **Uploads moved to SeaweedFS S3** (`open-webui` bucket), and `DATA_DIR`
  moved to the alloc's sticky, migrating ephemeral disk (Chroma, caches).
  The old file rows hold absolute paths into the conda env, so at cutover
  the 6 existing uploads are copied to the bucket and their `file.path`
  rewritten to `s3://open-webui/<filename>`.
- 0.13.0/0.13.1 include database migrations, so `openwebui` is `pg_dump`ed
  right before the apply. The old conda env stays on taurus as the
  rollback path.

## nextcloud

### 2026-11-20

- **Nextcloud 34.0.6 → 35.0.3 (major), with its checksum.** Renovate #27
  was merged as-is despite its PR note, so it bumped the version but left
  34.0.6's sha256. Job v85 then failed every artifact download, with v84
  already stopped, so Nextcloud was down. The new checksum matches
  upstream's `nextcloud-35.0.3.tar.bz2.sha256`. 35 supports PHP 8.3-8.5
  (the job uses 8.4) and upgrades from 34.0.

### 2026-11-18

- **Version bumps now actually upgrade the server.** `start.sh` only
  unpacked the release when `version.php` was missing, and the sticky
  ephemeral disk carries the previous alloc's tree forward. So the 34.0.6
  bump below left the service on 34.0.4 (the periodic jobs unpack fresh
  each run and did get 34.0.6). The script now re-extracts whenever
  `version.php` doesn't match the pinned `release`. `config` and
  `custom_apps` are symlinks into the alloc dir and the NAS, so they
  survive the `rm -rf`.
- **`occ upgrade` timeout 90s → 25m, `check_restart` grace 90s → 30m.**
  `occ upgrade` also updates App Store apps, copying them onto the NFS
  `custom_apps`. On the 34.0.6 rollout the 90s `kill -9` landed mid-copy
  and left the Music app with 323 of its 467 files. Every `occ` call then
  failed on a missing class, and the job went `failed` until the app was
  re-extracted by hand. The check grace has to outlast the upgrade, or
  `check_restart` kills it the same way.

## semaphore

### 2026-11-20

- **Semaphore follows a Patroni failover.** `config.json` held the
  primary's literal IP, rendered by the `bootstrap` prestart task, which
  never re-renders. When postgres v28 (the `shared_buffers` bootstrap
  change) replaced all three Patroni allocs, the primary moved orion →
  taurus. Semaphore kept writing to orion and failed with `cannot execute
  ... in a read-only transaction` until its alloc was restarted by hand. It
  now uses `postgres.service.consul:5432`, like Keycloak and Dispatcharr.
  Consul DNS returns only the member whose `primary` check passes, and
  every new connection re-resolves it. The other Postgres-backed jobs
  render the address in their main task, so a failover re-renders the
  template and restarts them onto the new primary.

## repo-wide

### 2026-11-20

- **Renovate now tracks Nextcloud, Caddy and rclone.** They're
  checksum-pinned downloads like Keycloak/Lidarr/slskd/Semaphore, but no
  custom manager matched them, so Renovate never saw them at all. Each now
  has a `github-releases` regex manager (`nextcloud/server`,
  `caddyserver/caddy`, `rclone/rclone`) and gets the same "update the
  checksum by hand" PR note. The Nextcloud manager matches every
  `nextcloud-X.Y.Z.tar.bz2` plus `release="X.Y.Z"`, so one PR bumps all
  five `nextcloud/` jobs. 34.0.6 is already the newest 34.x, so the first
  PR will be the 35.0.3 major.

### 2026-11-18

- **Semaphore 2.20.23 actually deploys.** Renovate #20 was merged as-is,
  even though its PR note says not to. It bumped only the release tag, so
  the bootstrap task fetched `v2.20.23/semaphore_2.19.21_darwin_arm64.tar.gz`,
  got a 404 (curl exit 56) and failed the job. The filename and sha256 are
  now 2.20.23's, and the checksum matches upstream's
  `semaphore_2.20.23_checksums.txt`. 2.20 never started against the
  database, so 2.20.23 is still a clean upgrade from 2.19.21. This also
  overrides the earlier note below to wait on 2.20.
- **New test: a release URL's filename must carry its tag's version.**
  `test_release_download_filename_matches_tag` fails a tag-only bump like
  #20 in CI, so it can't be merged by accident again.
- **Renovate's custom managers now match the job specs.** Renovate 41+
  treats a `managerFilePatterns` entry as a glob unless it's wrapped in
  `/.../`, so `"\\.nomad\\.hcl$"` matched nothing: the Dependency
  Dashboard listed only GitHub Actions and Terraform, and no image or
  release-tarball bump was ever raised. All five managers now use
  `"/\\.nomad\\.hcl$/"`.
- **App upgrades.** Every checksum was recomputed from the downloaded
  release and matched the one upstream publishes (Nextcloud, rclone, Caddy,
  Keycloak).
  - Nextcloud 34.0.4 → 34.0.6 (all five jobs). 35.x is a major upgrade and
    is left for its own change.
  - Caddy 2.11.4 → 2.11.9 and rclone 1.75.2 → 1.76.0.
  - Keycloak 26.7.5 → 26.8.2. Nothing in the 26.8 upgrading notes applies
    here: no custom login theme, no `multi-site` feature.
  - slskd 0.24.1 → 0.26.2. 0.25 moved the `global`/`groups`/`integration`
    keys and 0.26 moved `permissions.file.mode`; the live `slskd.yml` sets
    none of them.
  - Semaphore 2.19.12 → 2.19.21, the latest patch on 2.19. 2.20.23 is the
    first stable 2.20 (released 2026-11-10); since Semaphore deploys
    everything else, the minor bump waits until it has had more time out.
  - Lidarr 3.1.6.5078 → 3.2.1.5196 (develop channel, as before).
  - Dispatcharr 0.33.0 → 0.34.1 and Seerr 3.5.1 → 3.5.2 (three security
    fixes).
- **`slskd`/`sabnzbd`: `ensure-backup-bucket` is idempotent again.**
  `weed shell` now exits 1 when `s3.bucket.create` hits an existing bucket,
  which failed the prestart task on every start after the first. The script
  treats "already exists" as success and still fails on any other error.

### 2026-11-17

- **`orion` replaces `betelgeuse` in the cosmonautical datacenter.** orion
  is a new Mac mini that takes over betelgeuse's Consul/Nomad server seat.
  betelgeuse moves to the jellify datacenter as a client-only host.
  - `dispatcharr` and `lidarr` are now pinned to orion instead of
    betelgeuse. Their local state (`~/dispatcharr-local/data`,
    `~/lidarr-local/config`) has to be copied over with the jobs stopped.
  - `seaweedfs`'s `-peers`/`-mserver` and `seaweedfs-filer`'s `-master` now
    list orion instead of betelgeuse. betelgeuse's 35 volumes were evacuated
    to orion first (`volumeServer.evacuate -target`), so each keeps its other
    replica on cassiopeia or taurus. orion's master can only start once it's
    in its own `-peers`; Raft membership is fixed up after the apply with
    `cluster.raft.add`/`cluster.raft.remove`.
  - `audiomuse-ai` is now pinned to orion. It was only ever on taurus
    because that was the one host with the `.app` and its local state, not
    because of a constraint.
  - `guacamole` gains an `orion` VNC connection; betelgeuse's stays, since
    the Mac is still on the LAN at the same address.

## traefik

### 2026-12-09

- **`update-port-forward` now uses the node's advertised address
  (`attr.unique.network.ip-address`) and refuses anything off
  `10.10.37.0/24`** (#55). When the alloc moved to orion, Nomad gave the
  `web` port orion's IPv6 address (every other port got `10.10.37.27`). The
  script's IPv6 fallback took the first `inet` from `ifconfig`, which was
  `en3`, the Thunderbolt 5 link to taurus (`172.31.250.2`). Every UniFi rule
  was pointed there, so public ingress went nowhere while the script logged
  success. taurus has the same link, so it was exposed too.

### 2026-12-06

- **Added a `bedrock-signaling` TCP entrypoint on `:19132`, next to the
  existing `bedrock` UDP one.** Geyser now defaults to NetherNet and has
  dropped RakNet-only mode (GeyserMC 2026-10-26 / 2026-10-31). Every Bedrock
  join starts with an HTTP signaling request to Geyser on TCP 19132, then
  moves to WebRTC on UDP 19132. With only the UDP entrypoint, signaling hit a
  closed port on this host and every client failed with "Terracotta" /
  `InitialConnection-149`. The jellify `minecraft` job tags its
  `minecraft-bedrock` service with the matching TCP router.
- **Raised the `bedrock` entrypoint's UDP session timeout from Traefik's 3s
  default to 60s.** A WebRTC session pins to its 5-tuple. If Traefik expires
  the session during a gap in client traffic and opens a new one, Geyser sees
  a different source port and the connection breaks. RakNet tolerated this;
  NetherNet doesn't.

### 2026-10-13

- **Added a dedicated `accessLog` for fail2ban.** Only 403/404/418/999
  responses are logged, to a fixed host-local path
  (`/opt/homebrew/var/log/traefik/access.log`) rather than anywhere under
  `NOMAD_ALLOC_DIR`, so it survives this job migrating between hosts. Pairs
  with a new `traefik-abuse` fail2ban jail (8 hits / 10 min ban) — the
  jail/filter config and the `pf` anchor it needs are provisioned host-side
  via Nomadintosh, not tracked in this repo. See `traefik/README.md`.

## repo-wide

### 2026-10-05

- **SSO buttons now say "Sign in with Cosmonautical."** Semaphore's
  `display_name` changed from "Sign in with Keycloak". RomM's
  `OIDC_PROVIDER` Nomad Variable changed from `keycloak` to `Cosmonautical`;
  RomM hardcodes the "Login with" verb, so it reads "Login with
  Cosmonautical". The convention is documented in `.agents/AGENTS.md`'s "SSO
  button label".

### 2026-10-02

- **Collapsed the five Nextcloud jobs into one `nextcloud/` stack folder**
  (`nextcloud/<job-id>.nomad.hcl`) instead of five sibling directories at
  the repo root, and merged their five READMEs into one
  `nextcloud/README.md`. `main.tf`'s resource labels are unchanged — only
  the `file()` paths moved, and the jobspec contents are byte-identical, so
  `plan` should be a no-op. `tests/test_conventions.py` now tolerates
  several job specs sharing one directory/README.
- **Same collapse for `postgres/`** (`postgres` + `postgres-backup`) **and
  `seaweedfs/`** (`seaweedfs` + `seaweedfs-filer` + `seaweedfs-nfs-backup`)
  — documented together in the root README's new "Stack folders" section.
  Also reworded `seaweedfs-nfs-backup`'s stale "job ID doesn't match its
  directory/file name" note: they do match; the rename was from the legacy
  repo's `seaweedfs-backup.nomad.ncl`.

### 2026-09-30

- **All three of this repo's first commits were actually applied by
  Semaphore** (its Terraform App plan/approve/apply flow), not just
  committed — confirmed by reading Terraform state directly out of Consul
  (`nomad-jobs-cosmonautical` key): every resource this repo defines is
  present. No `terraform import` step happened first; see the root
  README's "How these ended up under Terraform" for the full story of why
  that turned out safe for 26 of 27 jobs and not for `guacamole` (below).
  This repo (not the legacy `nomad-jobs` repo) is now the thing actually
  driving the cluster for every job it covers.
- Added `renovate.json` — Docker image tags (custom regex manager, Nomad
  job specs aren't a format Renovate parses natively) and Terraform
  provider versions (native `config:recommended` support) get automatic PRs.
  Also tracks release versions for the checksum-pinned binary downloads
  (`keycloak`, `lidarr`, `slskd`, `semaphore`) via `github-releases` — those
  PRs are a signal only, they can't recompute the sha256 a human still has
  to update by hand.

## home-assistant

### 2026-11-24 (zigbee2mqtt network)

- **zigbee2mqtt's network settings come from Consul KV, not `GENERATE`.**
  The job set `ZIGBEE2MQTT_CONFIG_ADVANCED_NETWORK_KEY`/`PAN_ID`/`EXT_PAN_ID`
  to `GENERATE` as env vars. Env vars override `configuration.yaml` on every
  start, so each start made up a new key and PAN ID. The first start formed a
  network with one set, and the first restart afterwards failed with
  `configuration-adapter mismatch`. The values now come from
  `home-assistant/ZIGBEE_NETWORK_KEY`, `ZIGBEE_PAN_ID` and
  `ZIGBEE_EXT_PAN_ID`, seeded from the network already on hubble's stick
  (PAN 5324, channel 11), so paired devices keep working. Having them in KV
  also means the network can be rebuilt on a replacement stick.
- **Touchlink works on the `ezsp` adapter.** zigbee-herdsman's
  `sendZclFrameInterPANBroadcast` never assigns the waiter it creates
  (`this.waitForInternal(...)` instead of `response = ...`), so it always
  returns `undefined` and every Touchlink scan, identify and factory reset
  fails with `Cannot read properties of undefined (reading 'address')`. Still
  unfixed upstream as of herdsman 11.2.5. `prepare` patches the installed
  copy with an idempotent `sed`, a no-op once upstream fixes it. Touchlink
  is the only way to factory-reset Hue bulbs without a Hue bridge or dimmer.

### 2026-11-24 (home-assistant)

- **HomeKit Bridge reachable from the LAN.** Adding it in the Home app
  failed with "Accessory Not Found". orion could see the advert (`HASS
  Bridge D933D7`), but only on `bridge100`, the container network. macOS
  doesn't forward mDNS from there, and port 21064 wasn't published. The
  group now publishes static port `homekit` (21064). A new `homekit-mdns`
  sidecar (raw_exec, `zeroconf` 0.154.0) re-registers the bridge's
  `_hap._tcp` advert on the LAN with the host's IP, and keeps its TXT
  record in sync. Apple `container` has no host or bridged networking, so
  relaying the advert was the smallest fix. Running Home Assistant itself
  under raw_exec would have meant an unsupported macOS core install.
- **Removed the `http:` block from `configuration.yaml`.** Home Assistant
  2026.11 imports it into `.storage/http` once, as a pending config that
  has to be confirmed in the UI within 5 minutes, and ignores the YAML after
  that. The import trusted `192.168.65.0/24`, but Traefik's requests reach
  the container from `192.168.64.1`, the Apple container network's gateway.
  Nothing coming through Traefik could confirm it, so it reverted to no
  proxy support and `casa.cosmonautical.cloud` returned 400. The settings
  were fixed in the UI (trusted proxies `10.10.37.0/24`, `192.168.64.0/24`).
  The leftover YAML only raised a "migrated and now ignored" repair.
- **hubble's HUSBZB-1 flashed to EmberZNet 6.7.8.** zigbee2mqtt crash-looped
  on the stock 5.4.1 firmware (EZSP v4, `Failure send clearTransientLinkKeys`).
  After the flash it formed the network and started, still on `ezsp` at 57600.

### 2026-11-23

- **New `esphome` group: ESPHome Device Builder at
  `esphome.cosmonautical.cloud`.** It runs under `raw_exec` from a venv
  (Homebrew `python@3.14`, ESPHome 2026.11.0, Device Builder 1.28.1)
  instead of the `ghcr.io/esphome/esphome` container, so mDNS works for
  device status and OTA by hostname. ESPHome 2026.11 removed the built-in
  `esphome dashboard`, and Device Builder replaces it. It's
  password-protected (`home-assistant/ESPHOME_PASSWORD`) because Device
  Builder has no SSO.
- **zigbee2mqtt split into its own group, so it can run on an Intel Mac.**
  The Zigbee coordinator is going on a 2012 Intel Mac mini. Apple
  `container` only runs on Apple silicon, so Mosquitto couldn't share a
  group with zigbee2mqtt on that host. `mqtt` now holds only Mosquitto and
  can run on any cosmonautical node. The new `zigbee2mqtt` group keeps the
  `iot` and adapter constraints, waits for a healthy `mqtt` service, and
  reaches the broker at an address rendered from Consul with
  `change_mode = "restart"`. Its `raw_exec` tasks inherit `nomad`'s Local
  Network permission, so loopback isn't needed anymore.
- **zigbee2mqtt uses the deprecated `ezsp` driver for hubble's HUSBZB-1.**
  Its EM3581 Zigbee radio can't run EmberZNet 7.4 (EZSP v13), which `ember`
  needs. zigbee-herdsman 11.2 (zigbee2mqtt 2.14.3) still ships `ezsp` for
  pre-7.4 firmware. The stick talks at 57600 baud, so the group now also
  requires `meta.zigbee_adapter_baudrate`, passed as `serial.baudrate`.
- **zigbee2mqtt's state is local to its host, not on NFS.** It's in
  `/Users/violet/zigbee2mqtt-local/data`, like dispatcharr's and lidarr's
  local dirs. The group can only run where the coordinator is plugged in,
  so NFS bought nothing, and hubble then doesn't need the NFS share at all.
- **Node for zigbee2mqtt comes from nodejs.org instead of Homebrew.**
  `prepare` downloads Node 24.22.3 for the host's architecture and checks it
  against `SHASUMS256.txt`. The hardcoded `/opt/homebrew/opt/node@24` path
  doesn't exist on Intel Homebrew (`/usr/local`), and Intel Homebrew support
  is winding down. The `node@24` `group_vars/iot.yml` prerequisite is gone.
- **Home Assistant's MQTT broker is `mqtt.service.consul:1883`.** The old
  comment saying containers can't resolve `*.service.consul` was stale.
  Dispatcharr, Keycloak and Open WebUI all resolve it through
  `/etc/resolver/consul`. Mosquitto's port stays static because DNS returns
  only the address.
- **Version bumps before first deploy:** Home Assistant 2026.9.4 →
  2026.11.2, Node-RED 5.0.7 → 5.0.10, zigbee2mqtt 2.14.2 → 2.14.3 (still
  supports Node 24), Mosquitto 2.0.22 → 2.0.23,
  `node-red-contrib-home-assistant-websocket` 0.81.0 → 0.83.0. The
  2026.10/2026.11 breaking changes don't touch this job. It doesn't use the
  removed legacy mode of the `homeassistant` auth provider, and it has no
  YAML-defined MQTT entities. Mosquitto stays on 2.0.x for now; 2.1 is a
  separate bump.
- **Mosquitto memory 64 → 256 MB.** Apple `container` refuses VMs under
  200 MiB, so it would have failed its first start, the same way guacd did.
  The memory-floor convention test caught it after the rebase.

### 2026-10-05

- **New job: Home Assistant, Node-RED, Mosquitto and zigbee2mqtt.** These
  run as three groups in one job, so they deploy together but can be
  scheduled on separate nodes. Startup order is enforced with `wait-for-*`
  prestarts that poll Consul health, because Nomad has no cross-group
  dependency ordering.
- **zigbee2mqtt runs under `raw_exec`, not a container.** Apple's
  `container` VMs have no USB passthrough. It's pinned to `iot` hosts that
  publish `meta.zigbee_adapter`/`zigbee_adapter_type`, and uses Homebrew
  `node@24` because Homebrew's unversioned `node` (26.5) is past
  zigbee2mqtt 2.14's supported range (<=26.2).
- **Config files go onto NFS from raw_exec prestarts.** The container
  driver doesn't mount Nomad's `/local`, `/secrets` or `/alloc` into the
  VM (checked with `container inspect` on romm), so container tasks only
  receive env vars. Mosquitto's password file is built inside the container
  from env.
- **Home Assistant LDAP login is a `command_line` provider using vendored
  `ldap3`.** The 2026.9.4 image has no `ldapsearch`, its curl is built
  without LDAP, and `ldap3` isn't installed. That was checked by running
  the image.
- **Node-RED SSO requires `Admins` in the ID token's `groups` claim.** The
  check needs the raw ID token, so the `verify` callback takes five
  arguments: `passport-openidconnect` chooses what to pass by the callback's
  arity, and Node-RED 5 keeps that arity when it wraps `verify`.

## romm

### 2026-09-30

- **New job.** [RomM](https://github.com/rommapp/romm) — self-hosted ROM
  library manager, `container` driver, Keycloak OIDC SSO
  (`roms.cosmonautical.cloud`). Originally scoped as SQLite + Litestream
  (matching `slskd`/`sabnzbd`'s pattern), but RomM dropped SQLite support in
  3.0+ (MariaDB/MySQL/PostgreSQL only) — so it runs `ROMM_DB_DRIVER=postgresql`
  against the shared `postgres` cluster instead, same as `guacamole`/`seerr`,
  with no Litestream involved and no new backing service. ROM library mount
  is read-only (`/Volumes/ROMs`, the same NFS library `nextcloud-roms-scan`
  indexes into Nextcloud) so RomM can't become a second writer into it.

- **First deploy failed placement, then crash-looped, for two unrelated
  reasons** — both found live on `betelgeuse` right after the first push:
  1. *Placement*: the job's combined `cpu` ask (schema-init `1` + romm `2`
     = `3`) was enough to exhaust free CPU on all three cosmonautical hosts
     at once — the same class of incident as `guacamole`'s (see "macOS CPU
     fingerprint" in `.agents/AGENTS.md`). Resolved once `dispatcharr`'s own
     `cpu` was lowered, freeing enough on `betelgeuse` for Nomad's blocked-eval
     retry to place it.
  2. *Crash loop*: RomM 5.x no longer auto-detects a `{platform}/roms/{game}`
     + `{platform}/bios` layout (our library's actual structure) — without an
     explicit `config.yml` declaring it, `config_manager` logs a `CRITICAL`
     and the startup script exits 0, which looks like a plain crash loop from
     Nomad's side (no error visible in `container logs` unless you catch a
     still-running instance mid-startup — diagnosed via `container run`
     against the same image/volumes by hand on `betelgeuse`). Fixed with an
     `ensure-config` idempotent prestart task, same pattern as `slskd`/
     `sabnzbd`'s `ensure-backup-bucket`.
  3. Once past both: a gunicorn worker got OOM-killed at the job's original
     `memory = 768` (default `WEB_SERVER_CONCURRENCY=4` means 4 gunicorn
     workers plus nginx, the RQ worker/scan-worker, and the cron scheduler
     all as separate Python processes). Fixed by bumping to `memory = 1536`
     (betelgeuse had ~2.7 GB free at the time) and setting
     `WEB_SERVER_CONCURRENCY=2` — plenty for single-tenant use, and keeps
     the footprint down regardless.

- **Library mount flipped from `:ro` to `:rw`.** Adding a platform through
  RomM's UI (`ios`/`mac`/`xbox360`/`xbox`/`series-x-s`, none of which existed
  in the library yet) failed with `[Errno 30] Read-only file system` — that
  feature needs to create the platform's folder on disk. Read-only was a
  deliberate choice to keep RomM from being a second writer alongside
  `nextcloud-roms-scan`, but the UI-driven platform management was wanted
  more than that protection, so the mount is now read-write.

## slskd / sabnzbd

### 2026-09-30

- **Litestream replication for both jobs was silently broken since their
  current allocations started** (confirmed via live investigation on
  `cassiopeia`/`betelgeuse`: `litestream.stdout` logs showed thousands of
  consecutive `NoSuchBucket` errors, and the `slskd-backups`/
  `sabnzbd-backups` buckets simply didn't exist on `seaweedfs-filer` — its
  `/buckets/` listing had only the built-in `.system` entry). Root cause:
  Litestream (v0.5.17) doesn't issue `CreateBucket` itself, and these
  buckets had apparently never actually been created, going all the way
  back before today's Terraform migration — there's no prior evidence
  either job's replication ever worked. Fixed live by creating both
  buckets via `weed shell -filer=betelgeuse.cosmonautical.cloud:8888`'s
  `s3.bucket.create` (no S3 credentials needed — this goes through the
  filer's native bucket management, not the S3 gateway's auth layer);
  Litestream's pending backlog flushed through immediately
  (`sync recovered` + a real compaction in both jobs' logs within two
  minutes). Both job specs now also get an `ensure-backup-bucket` prestart
  task doing the same idempotent `s3.bucket.create` on every deploy, so
  this can't silently regress if a bucket is ever lost again — see each
  job's own README and `seaweedfs-filer`'s README.

## guacamole

### 2026-11-24

- **`hubble` VNC connection.** The Intel Mac mini with the Zigbee
  coordinator (10.10.37.67), for approving its CP210x driver extension
  and other on-screen prompts. It isn't in Consul or Nomad yet, but
  Screen Sharing doesn't need either.

### 2026-11-18

- **Port mapping fixed: `to = 8080`.** The image's Tomcat listens on 8080,
  but the driver publishes `static:to` and `to` defaults to the static
  port, so host 8084 forwarded to an empty container port and Traefik
  returned 502. The TCP check still passed, because the port forwarder
  accepts connections with nothing behind it. It's now an HTTP check.
- **guacd memory 128 → 256 MB.** The first deploy failed on every node:
  Apple `container` won't start a VM below 200 MiB ("minimum memory amount
  allowed"), and Nomad treated the driver failure as unrecoverable, so the
  alloc failed, got rescheduled and failed again. A new convention test
  catches any `container` task under the floor.
- **Deployed, Senior Cosmonauts only.** Back in `main.tf` (and out of
  `test_conventions.py`'s exemption list). Free capacity was checked first:
  each cosmonautical node has CPU to spare, and the tightest, orion, still
  has ~2.5 GB of memory free against the job's ~1.2 GB.
- **Access is gated on the `Senior Cosmonaut` realm role**, twice: a new
  Keycloak `guacamole` client (public, implicit flow) uses the
  `browser-senior-cosmonaut` flow that already gated `semaphore`, and a
  `Senior Cosmonaut` JDBC user group gets `READ` on every connection, matched
  by name against a `groups` claim of realm roles. Before this, only violet
  had a Guacamole user row; yuri, also a Senior Cosmonaut, would have logged
  in to an empty connection list.
- **Fixed the bootstrap SQL, which had never run.** It referenced psql
  variables (`:'hash_hex'`, `:'vnc_user'`, …) inside a `DO $do$ … $do$`
  block. psql doesn't substitute variables inside dollar-quoted strings, so
  the first deploy would have failed on a syntax error at `:`. The values now
  go through `set_config()`/`current_setting()`. Verified against the real
  1.6.0 schema in a throwaway Postgres: two runs give the same 6
  connections and grants.
- **`betelgeuse` connection renamed `lovelace`.** Same Mac, same address
  (`10.10.37.193`); it became `lovelace.jellify.app` after leaving the
  cosmonautical server set.
- `EXTENSION_PRIORITY=openid` so the login page redirects straight to
  Keycloak (with JDBC also loaded, Guacamole would otherwise show its own
  login form first).

### 2026-09-30

- **Pulled out of `main.tf`, not currently deployed.** Its first real
  `apply` (part of the same-day batch above) tried to schedule all 3 of its
  tasks for the first time — unlike every other job in that batch, this one
  had apparently never actually been successfully registered before, so
  this wasn't a no-op re-registration like the rest. The cluster's 3
  cosmonautical hosts were all near capacity from the rest of the batch
  starting up at the same time, so `guacamole`'s allocation got stuck
  blocked/unscheduled (confirmed via a blocked evaluation showing
  `ResourcesExhausted` on all 3 nodes). Rather than leave it half-working,
  the `nomad_job.guacamole` resource was removed from `main.tf` — the job
  spec and its README stay as reference. Re-add it once there's a reason to
  actually test it, ideally after confirming the cluster has free capacity.

## audiomuse-ai / openldap / deemix / dispatcharr / guacamole / jellyfin / keycloak / lidarr / ollama / open-webui / radarr / sabnzbd / seerr / semaphore / slskd / sonarr

### 2026-09-30

- **Brought under Terraform**, migrated unmodified from the legacy
  `nomad-jobs` repo. This is the rest of the cluster's active jobs — with
  this batch plus the two prior ones (nextcloud stack, core infra tier),
  every job that was in the legacy repo is now mirrored here (28 total).
  The legacy repo remains the deployed source of truth until each job is
  actually `terraform import`ed (none are yet).
  - `auth.nomad.hcl` → directory/file renamed to `openldap` to match its
    actual job ID (`job "openldap"`) — same situation as
    `seaweedfs-nfs-backup` from the prior batch, the legacy filename didn't
    match its own job ID. The `auth.cosmonautical.cloud` hostname actually
    belongs to `keycloak`, not this job.
  - `lidarr.nomad`, `radarr.nomad`, `sabnzbd.nomad`, `slskd.nomad`,
    `sonarr.nomad` → renamed to `.nomad.hcl` for extension consistency;
    content unchanged.
  - **`jellyfin`, `open-webui`, and `seerr` all run as cosmonautical jobs
    but serve `*.jellify.app` domains** — not a mistake, `traefik` is a
    single cluster-wide ingress (see its README) and domain names follow
    the app, not the datacenter it happens to run in.
  - **Security fix (the one deliberate deviation from "migrate unmodified"
    in this repo)**: `keycloak.nomad.hcl` had `KEYCLOAK_ADMIN_PASSWORD =
    "changeme"` hardcoded in plaintext in its `env` block — the only literal
    secret found anywhere in this repo (confirmed via a full-repo scan,
    see `.agents/AGENTS.md`'s "This repo is public" section), and this repo
    is public. Found before push, fixed before push: wired to the
    pre-existing Consul KV key `keycloak/BOOTSTRAP_ADMIN_PASSWORD` via
    `template` instead, same pattern as every other credential here.
  - All sixteen were already registered/running before this migration —
    each needs `terraform import` before the first `apply` (see README's
    "Bringing an already-running job under Terraform"). `keycloak` and
    `semaphore` carry above-average blast radius (auth; the eventual CI
    system for this repo) if an import or plan goes wrong.

## postgres

### 2026-11-20

- **`shared_buffers` 128MB → 256MB**, as Nextcloud 35's admin overview
  recommends. Applied live with `PATCH /config` on Patroni's REST API
  (cluster-wide, stored in Consul), then a rolling `POST /restart`:
  replicas first, waiting for `streaming`, then the primary. Leader
  (orion) didn't change. It's also in `bootstrap.dcs` here, but that block
  only seeds a brand-new cluster; for a live one, change it in the DCS.

## postgres / postgres-backup / redis / traefik / seaweedfs / seaweedfs-filer / seaweedfs-nfs-backup

### 2026-09-30

- **Brought under Terraform**, migrated unmodified from the legacy
  `nomad-jobs` repo (`postgres/postgres.nomad.hcl`,
  `postgres/postgres-backup.nomad.hcl`, `redis.nomad.hcl`, `traefik.nomad`,
  `seaweedfs/seaweedfs.nomad.hcl`, `seaweedfs/seaweedfs-filer.nomad.hcl`,
  `seaweedfs/seaweedfs-backup.nomad.ncl`). No behavioral changes, just the
  move — this is the shared infra tier the `nextcloud` jobs (and future app
  jobs) already depend on via Consul service discovery, now brought under
  the same management as everything else here.
  - `seaweedfs-backup.nomad.ncl` → directory/file renamed to
    `seaweedfs-nfs-backup` to match its actual job ID
    (`job "seaweedfs-nfs-backup"`), per this repo's job-ID-based naming
    convention — the legacy repo's filename didn't match its own job ID.
  - `traefik.nomad` → renamed to `traefik.nomad.hcl` for extension
    consistency with every other job spec here; content unchanged.
  - `seaweedfs/replication.toml` was **not** copied over — confirmed (via
    the legacy repo's own README) to be a dead leftover duplicate of the
    `template` block already embedded in `seaweedfs-nfs-backup`'s job spec,
    never read by anything.
  - All seven were already registered/running before this migration —
    each needs `terraform import` before the first `apply` (see README's
    "Bringing an already-running job under Terraform"). `traefik` and
    `seaweedfs` carry the widest blast radius of anything in this repo if
    an import or plan goes wrong — front-load care there.

## nextcloud / nextcloud-cron / nextcloud-preview-generate / nextcloud-s3-backup / nextcloud-roms-scan

### 2026-09-30

- **Brought under Terraform**, migrated unmodified from the legacy
  `nomad-jobs` repo's `nextcloud/` directory (hand-deployed against the
  cluster's HTTP API). All five specs moved as-is — no behavioral changes
  as part of this migration, just the move. Each job keeps its own
  top-level directory and its own `nomad_job` resource in `main.tf`, per
  this repo's one-directory-per-job convention (see README's "Why five
  directories for one app").
  - `nextcloud` — the main service job (Caddy + PHP-FPM on `:8083`,
    Traefik-routed at `drive.cosmonautical.cloud`).
  - `nextcloud-cron` (`*/5 * * * *`), `nextcloud-preview-generate`
    (`*/15 * * * *`), `nextcloud-s3-backup` (`0 3 * * *`), and
    `nextcloud-roms-scan` (`0 0 * * *`) — periodic batch jobs, schedules
    deliberately staggered against each other and the main service to
    avoid saturating the NAS's NFS mounts under concurrent I/O (see
    `.agents/AGENTS.md`, carried over from the legacy repo's own gotcha
    #5).
  - All five were already registered/running before this migration —
    needs `terraform import` before the first `apply` for each (see
    README's "Bringing an already-running job under Terraform").

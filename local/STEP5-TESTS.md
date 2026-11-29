# Step 5a test log: the API in rootless Podman

What was tested for step 5a (the API as a rootless Podman Quadlet unit, `STEP5.md`), where it ran, what passed and what wasn't tested yet. Tested 2026-11-29/30 on branch `infra/podman-app`, merged as #49; tests 15 and 16 ran on `master` (`08e420f`, tagged `v1.32.0`) after the merge.

## Environment

| Machine | Role | Details |
|---|---|---|
| Controller | Runs Ansible from the repo checkout | Ubuntu 24.04.5 LTS, 10.0.2.4, ansible-core 2.16.3, Podman 4.9.3 (used for `quadlet -dryrun` and to extract the binary). No ansible-lint, no Node. |
| node1, inventory `local-app` | App server | Ubuntu Server 24.04.5 LTS (minimized), x86_64, 1 vCPU, 1 GB RAM, 10 GB disk, 10.0.2.15 (DHCP). Podman 4.9.3 from apt, crun, cgroup v2, systemd 255. |
| node2, inventory `local-db` | Database server | Full clone of node1 (new MAC, machine ID and host keys), 10.0.2.5. **Native** Ubuntu PostgreSQL 16 (Postgres in Podman is 5b). |

- All three VMs are on one VirtualBox NAT Network. Both servers have a `fresh` snapshot, taken right after install and key setup.
- The lab inventory (`ansible/inventory-local`) uses throwaway secrets (no vault), `tls_enabled: false` and `offsite_backup_enabled: false`.
- The app image is `ghcr.io/uranury/oci-platform`: `v1.31.0` and `sha-83782e3`, the only tags on GHCR, both the same image.

**Differences from production:**
- The lab is x86_64; production is aarch64. The image is multi-arch, but arm64 wasn't run here.
- No TLS, no OCI metadata service, no off-site backup.
- The controller reaches local-db directly. Production jumps through mainapp, so the lab adds an extra firewall rule for the controller.

## Results

### Passed

| # | Test | How | Result |
|---|---|---|---|
| 1 | Quadlet keys exist in Podman 4.9 | `quadlet -dryrun -user` on the controller (4.9.3) with the unit's keys: `Pull`, `Network`, `EnvironmentFile`, `ReadOnly`, `NoNewPrivileges`, `DropCapability` | Pass: all accepted, `podman run` line generated as expected |
| 2 | Syntax | `ansible-playbook site.yml restore.yml --syntax-check` | Pass |
| 3 | Full `site.yml` | First run as `node1` (bootstrap). Run 2 as `alibi`. | Pass, after two fixes (see "Found and fixed"). Run 2 had 0 failures, including all `verify` tasks and the controller's external checks. |
| 4 | Idempotence | `scripts/check-idempotence.sh -i inventory-local/hosts.yml` | Pass: changed=0 on local-app, local-db and localhost |
| 5 | Smoke tests (verify) for the container | Part of runs 2 and 3 | Pass. Details below the table. |
| 6 | Database over TLS from the app VM | verify's existing psql check | Pass: `TLSv1.3`. The API migrated, seeded and served `/healthz` 200. |
| 7 | Deploy a newer tag | `--tags deploy -e deploy_release_tag=sha-83782e3` | Pass: pulled first, unit rewritten and restarted, healthz 200. History is `v1.31.0 sha-83782e3`; both tags stay pulled. |
| 8 | Deploy a tag that isn't published | `-e deploy_release_tag=v9.9.9` | Pass: fails at the registry check ("… is not on the registry: has CI's publish job finished?"). The VM isn't touched and the old tag keeps running. |
| 9 | Deploy a broken tag, roll back | A local image `v0.0.0-broken` (the real image with `ENTRYPOINT ["/does-not-exist"]`), deployed with `deploy_release_check_registry=false` | Pass: start fails, unit pointed back at `sha-83782e3`, restarted, healthz 200. The play fails with "…did not come up …; rolled back to sha-83782e3, which answers /healthz". The journal shows one clean start afterwards, no restart loop. |
| 10 | Default tag and pruning | `--tags deploy` with no tag (uses `git describe` → `v1.31.0`) | Pass: deploys `v1.31.0` and removes the leftover `v0.0.0-broken`. History `sha-83782e3 v1.31.0`. |
| 11 | Deploy bot's sudo rule | As `deploy`: `sudo -n systemctl --user --machine=tsis1linux@ restart tsis1linux.service`, then `... stop ...` | Pass: restart works, stop is refused ("a password is required") |
| 12 | Reboot | Reboot both VMs together (`ansible -m reboot`) | Pass: the API's user unit started 8.5 s after boot (linger + `WantedBy=default.target`), on `v1.31.0`, healthz 200 |
| 13 | Database down while the API starts | Stop PostgreSQL on local-db, restart the API, wait 20 s, start PostgreSQL | Pass: the API exits and `Restart=on-failure` retries every 5 s (healthz 000 meanwhile, start limit never hit). It comes back once Postgres is up, healthz 200. |
| 14 | ansible-lint | `ansible-lint site.yml restore.yml` with ansible-lint 6.17.2 (Ubuntu's package) and ansible-core 2.16.3 | Pass: 0 failures, 0 warnings on 36 files, `production` profile. CI installs the latest ansible-lint from pip, which has more rules, so CI may still find issues 6.17 doesn't. |
| 15 | One clean run from `fresh` | Both VMs restored to `fresh`, then one `site.yml` run as `node1` (bootstrap), uninterrupted, then `scripts/check-idempotence.sh` | Pass: 0 failed on all hosts, all `verify` tasks passed, 4 min 22 s. It deployed `v1.32.0` (the default from `git describe`): pulled from GHCR, healthz 200. Idempotence: changed=0 on local-app, local-db and localhost. |
| 16 | Guard test | Both VMs restored to `fresh`; native `master` (`83782e3`) `site.yml` with the native binary taken out of the image (`deploy_release_binary`), plus the new lab inventory and `base`'s `iptables` package copied in (old master predates both), then current `master` as `alibi` | Pass: the native run finished with 0 failures (systemd `tsis1linux.service` active, `/opt/tsis1linux/current`, healthz 200). The Podman run failed at `native_guard`, local-app's second task ("local-app still has the native API (/etc/systemd/system/tsis1linux.service, /opt/tsis1linux/current) …"), with changed=0. Podman wasn't installed, `/var/lib/tsis1linux` wasn't created, and the native API stayed active with healthz 200. local-db ran on with changed=0 (it still runs native PostgreSQL in 5a). |

**Test 5 (verify) checks:** linger is set; the unit is active and wanted by `default.target`; the running image equals the unit's pinned tag and isn't `latest`; the root filesystem is read-only and the network is host; the API's process runs as host uid 1065531, a subuid of `tsis1linux`, not the account itself or root; the metadata guard refuses both the `tsis1linux` uid and the container's subuid (curl rc 7); file modes and owners of the env file (0640 `root:tsis1linux`), the home and the Quadlet file are correct; no native `tsis1linux.service` exists; the API listens on loopback only.

### Not tested yet

| Test | Why |
|---|---|
| aarch64 (production's architecture) | The lab is x86_64. The image is multi-arch, but arm64 wasn't run. |
| Upgrading to a real newer release | The upgrade path (test 7) used `sha-83782e3` standing in. `v1.32.0` now exists and test 15 deployed it to a fresh VM, but an upgrade from `v1.31.0` to `v1.32.0` hasn't run. |
| `apt_online=false` / no egress | Belongs to 5b (pulling Postgres on main-db). The app VM always has internet. |
| 5b (Postgres in Podman), 5c (off-site backup in containers), restore (`restore.yml`, testing-plan step 4a) | Out of scope for this round, which covers the app only. local-db runs the existing native PostgreSQL role. |
| TLS (Let's Encrypt), off-site backup, metadata service reachability | Disabled in the lab (no domain, no OCI instance principal). The metadata guard is tested for denials only. |

### Found and fixed during testing

1. **Minimized Ubuntu has no `iptables`.** The firewall role flushes iptables INPUT and verify reads `iptables -S`, so local-db failed at the firewall role. Fix: `base` now installs `iptables`. This is a no-op on OCI's image, which ships it.
2. **deploy_release pruning tried to untag the live tag.** In a folded YAML string, `'\n'` reaches Jinja as a literal backslash-n, so the history file was never split into lines. Fix: `splitlines()`.

3. **ansible-lint findings, from a lint run outside this lab** (2026-11-30):
   - a line over 160 characters;
   - list concatenation (`+ [...]`) that lint can't render;
   - Jinja spacing;
   - a template in the middle of a task name.

   Rewritten without list `+`. The first rewrite used `union`, which turned out not to keep order: the lab showed the deploy history out of order. That was replaced with an order-preserving join/split. Retested on the lab: syntax check, deploy `sha-83782e3` then the default tag (history `sha-83782e3 v1.31.0`, newest last), `--tags verify`, then `check-idempotence.sh` with changed=0 on all hosts. ansible-lint then passed on the controller (see test 14).

### Seen, not changed

- **The firewall role after a failed run.** If a run fails after the role arms its 3-minute rollback timer, the next run within those 3 minutes fails with "Unit tsis1linux-fw-rollback.timer was already loaded". This predates step 5. Cleared by hand with `systemctl stop` and `reset-failed`. It could be fixed by stopping or resetting a leftover timer before arming it.

## Files changed (branch `infra/podman-app`)

- **New roles:**
  - `podman`: packages, subuid/subgid with an overlap check, linger, the user manager, the Quadlet directory.
  - `native_guard`: refuses a host that still has `/etc/systemd/system/tsis1linux.service` or `/opt/tsis1linux/current`.
- **Rewritten:**
  - `app`: env file 0640 `root:tsis1linux`, restart handler for the user unit.
  - `deploy_release`: tag in, registry HEAD check, pull first, rollback, prune to `deploy_release_keep`.
- **Changed:**
  - `users`: `tsis1linux` gets a home at `/var/lib/tsis1linux`.
  - `sudoers`: deploy bot rule becomes `systemctl --user --machine=tsis1linux@ restart`.
  - `verify`: container checks, guard checks for the subuid.
  - `base`: installs `iptables`.
  - `site.yml`: role order.
  - `group_vars`: `app_image`, `app_home`, `app_quadlet_file`, `podman_users`; `app_dir` removed.
- **Lab inventory:** `local-app` (10.0.2.15) and `local-db` (10.0.2.5), `local-db.yml` added, `group_vars/db.yml` symlink, the 26.04 workarounds removed.
- **Not updated yet:** `ansible/README.md`, `CLAUDE.md`, `PLAN.md`, `DONE.md`.

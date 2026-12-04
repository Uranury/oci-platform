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

---

# Step 5b test log: PostgreSQL in rootless Podman

What was tested for step 5b (PostgreSQL as a rootless Podman Quadlet unit on main-db). Tested 2026-12-02 on branch `feat/podman-postgres-5b` (PR #52), after Ubuntu's archive was reachable again. Same lab as 5a (see above), except that local-db now runs PostgreSQL in Podman (`docker.io/library/postgres:16.16-bookworm`). Neither VM was reset to `fresh`: local-db already had the 5b database from the earlier partial run, and local-app had stopped at `base : Upgrade installed packages` before the admin account was created.

## Results

### Passed

| # | Test | How | Result |
|---|---|---|---|
| 1 | Full `site.yml` | One run as `node1` (bootstrap, `-e @~/.lab-become.yml`) | Pass: 0 failed on all hosts, 3 min 20 s. local-app was built from its partial state (changed=52); local-db changed=1 (apt cache). All `verify` tasks passed. |
| 2 | Smoke tests (verify) for the database | Part of run 1 and every later run | Pass. Details below the table. |
| 3 | App → database over TLS | verify's psql check from local-app with `sslmode=require` | Pass: `TLSv1.3`. The API migrated, seeded and passed the controller's API and frontend checks. |
| 4 | Idempotence | `scripts/check-idempotence.sh -i inventory-local/hosts.yml` as `alibi` | Pass: changed=0 on local-app, local-db and localhost. Repeated at the end of the round, still changed=0. |
| 5 | Reboot | Both VMs together (`ansible all -b -m reboot`), then `--tags verify` | Pass: `postgres.service` (user unit) active 9 s after boot, 5432 bound on `127.0.0.1` and `10.0.2.5` (the private address was there in time), API healthz 200. `--tags verify`: 0 failed. |
| 6 | Offline, image missing | Stopped the unit, `podman rmi` the image as `postgres` (the `systemd-pgdata` volume stays), then `site.yml --limit local-db -e apt_online=false` | Pass: fails at `postgresql : Fail if the image is missing and there is no internet` with "docker.io/library/postgres:16.16-bookworm is not in postgres's image store and local-db is offline (apt_online=false). Attach the temporary public IP and run with -e apt_online=true.", changed=0. |
| 7 | Recovery after test 6 | `site.yml -e apt_online=true` | Pass: pulled the image, started the unit on the existing volume (changed=2 on local-db), all `verify` tasks passed with the earlier data intact. |
| 8 | Guard against native PostgreSQL | Created `/etc/postgresql` on local-db as a marker, then `site.yml --limit local-db`; marker removed afterwards | Pass: fails at `native_guard`'s second task, before any other role, with "local-db still has the native setup (/etc/postgresql) …", changed=0. |
| 9 | Syntax | `ansible-playbook site.yml restore.yml --syntax-check` | Pass |
| 10 | ansible-lint | ansible-lint 6.17.2 on the controller; CI runs the latest from pip | 6.17.2: pass. CI's newer lint had failed on `var-naming[no-role-prefix]` (registers and facts in `postgresql`) and `partial-become` (`restore.yml`); fixed, see below. |

**Test 2 (verify) checks on local-db:** no native PostgreSQL installed; linger set; unit active and wanted by `default.target`; running image `docker.io/library/postgres:16.16-bookworm`, read-only root filesystem, network `host`; the server runs as host uid 1000998, a subuid of `postgres`; `listen_addresses` is `localhost, 10.0.2.5`, ssl on; 5432 bound on loopback and the private address only; `pg_hba` has one network rule, `hostssl` for the app role from local-app; the auditor reads `pg_hba.conf` and PostgreSQL's journal but not `server.key` or the data; file modes and owners as expected; a backup restored into a scratch database has the application tables.

### Not tested yet

| Test | Why |
|---|---|
| Guard with Ubuntu's real `postgresql` package | Test 8 used a marker path. Installing the package on local-db would also change the existing `postgres` account that runs the container; do it from the `fresh` snapshot. |
| `restore.yml` | Downloads from the OCI bucket; off-site backup is disabled in the lab. |
| From `fresh` in one run | Both VMs started from earlier partial runs, not the `fresh` snapshot. |
| aarch64 | The lab is x86_64. |

### Found and fixed during testing

1. **ansible-lint in CI (newer than 6.17):**
   - `var-naming[no-role-prefix]`: the `postgresql` role's registers and facts are renamed from `pg_*` to `postgresql_*`. The `pg_*` inventory variables stay as they are.
   - `partial-become`: `restore.yml`'s block and tasks with `become_user` now set `become: true` next to it. The play already had `become: true`, so behaviour doesn't change.

2. **`perf/run.sh` couldn't read the containers' network mode.** It runs `podman inspect` as `tsis1linux`/`postgres` from the admin's SSH session, whose working directory is `/home/alibi` (0750); podman exits with "cannot chdir to /home/alibi: Permission denied", so the check saw an empty mode and the run stopped after its first switch. Fix: `cd /` first.
3. **`perf/compare.py` read the wrong pgbench latency.** The per-transaction log's `time_us` was 0 for about 60% of `pg-query` transactions, and with `-C` it leaves out the reconnect (`pg-connect` showed ~1.5 ms against pgbench's own 17.7 ms average). Fix: one client in a closed loop, so latency is now the gap between consecutive completion timestamps. This agrees with pgbench's averages (1.50 ms and 17.7 ms).

## Host vs pasta (`perf/run.sh`)

Run `20261201T201316Z`, 2026-12-02: 3 ABBA rounds per mode, k6 at 50 req/s for 60 s, pgbench 30 s, release `v1.32.2`, Podman 4.9.3, passt `0.0~git20240220.1e6f92b-1`, 1 vCPU per VM. The run left the lab on `Network=host`.

Latency in ms: median of the rounds' values [min–max across rounds].

| Test | Stat | host | pasta | pasta − host |
|---|---|---|---|---|
| healthz (nginx → API) | p50 | 1.369 [1.347–1.400] | 1.570 [1.527–1.736] | +0.20 (+15%) |
| | p95 | 1.929 [1.844–1.955] | 2.269 [2.211–2.495] | +0.34 (+18%) |
| | p99 | 2.557 [2.331–2.831] | 3.002 [2.852–3.613] | +0.45 (+17%) |
| exercises (+ API → db) | p50 | 3.870 [3.786–4.072] | 3.998 [3.917–4.324] | +0.13 (+3%) |
| | p95 | 5.183 [5.051–5.461] | 5.310 [5.224–5.716] | +0.13 (+2%) |
| | p99 | 5.876 [5.871–6.655] | 6.164 [6.038–6.719] | +0.29 (+5%) |
| pg-query (open TLS connection) | p50 | 1.395 [1.382–1.507] | 1.353 [1.315–1.388] | −0.04 (−3%) |
| | p95 | 2.571 [2.530–2.844] | 2.549 [2.545–2.718] | −0.02 (−1%) |
| | p99 | 3.179 [3.103–3.592] | 3.178 [3.141–3.705] | 0.00 |
| pg-connect (new TLS connection each time) | p50 | 17.570 [17.186–18.047] | 18.008 [17.853–18.086] | +0.44 (+2.5%) |
| | p95 | 19.789 [19.136–20.223] | 20.135 [19.570–20.194] | +0.35 (+2%) |
| | p99 | 21.319 [21.097–22.485] | 21.844 [21.028–21.892] | +0.53 (+2.5%) |

CPU seconds during a run (median of rounds): app VM busy 41.1% (host) vs 40.7% (pasta), `pasta` 3.25 s on the app; db VM busy 22.2% vs 23.4%, `pasta` 15.87 s on the db, while `postgres` itself dropped from 2.48 s to 0.99 s.

**Reading:**
- **healthz:** the only clear difference. The ranges don't overlap: pasta adds about 0.2 ms at p50 and 0.45 ms at p99 on the nginx → API loopback hop, which in pasta mode goes through pasta's port forwarding.
- **exercises, pg-connect:** pasta is slightly slower, but the ranges overlap, so this is within noise.
- **pg-query:** no difference.
- **CPU:** overall VM load is about the same in both modes. On the db, much of the work shows up under `pasta` instead of `postgres`.
- **What this test does and doesn't show:** it measures only the cost of pasta, not what pasta gains. The gain is isolation: each container gets its own network namespace. It can't reach services on the VM's loopback, it can't listen on the VM's addresses, and only the published ports reach it. The measured price is a fraction of a millisecond per request, so pasta is a realistic option.
- **Before pasta could be the production setting:** `verify` checks for `Network=host`, so it needs a pasta variant. The full test round would then have to run in pasta mode, including the metadata guard (with pasta, outgoing connections are owned by the account's own uid) and the source addresses seen by nftables. pgbench already shows pg_hba sees local-app's real address. Until then, 5b keeps `Network=host`, the mode that was tested.

# Step 5c test log: the off-site backup in rootless Podman

`pg_dump` (`pg_image`) and the OCI CLI (`oci_cli_image`, pinned by digest) run as two rootless containers of `tsis1linux-backup`, one after the other, from a user timer of that account. The lab has no instance principal, so the upload and `verify`'s bucket checks can only pass on OCI (step 6, Micro pair).

Tested 2026-12-04/05 on `master` (`8141a74`, #53), with the two fixes below applied on top (not committed yet). Same lab as 5a/5b. Both VMs started from `fresh`; first run as `node1` (bootstrap), later runs as `alibi`, all with `-e offsite_backup_enabled=true` (the lab's host_vars set it to `false`). Images: `docker.io/library/postgres:16.16-bookworm` and `ghcr.io/oracle/oci-cli@sha256:1c8d20a2…` (tag `20261202`, oci-cli 3.97.1).

**In the lab, `verify` always stops on local-app at "Metadata guard: the backup user gets through"**: curl as `tsis1linux-backup` times out (rc 28) because no metadata service answers. A timeout means the guard let it through (a refusal is rc 7), but the task fails, so local-app's later `verify` tasks (the off-site backup checks) don't run. Those were checked by hand (see test 1). `scripts/check-idempotence.sh` exits on any failure, so idempotence was read from the play recap instead.

## Results

### Passed

| # | Test | How | Result |
|---|---|---|---|
| 1 | Full run from `fresh` | `site.yml -i inventory-local/hosts.yml -e bootstrap_user=node1 -e @~/.lab-become.yml -e offsite_backup_enabled=true` | Pass, 5 min 21 s: local-db and localhost 0 failed (all API and frontend checks), local-app failed=1 at the metadata guard task above, earlier than the plan expected (the bucket read). Checked by hand: `tsis1linux-backup` (uid 996) has home `/var/lib/tsis1linux-backup` (0750), shell `nologin`, linger, subuid/subgid `1100000:65536`; both images pulled; timer enabled and active, next run 01:00 UTC; `/etc/tsis1linux-backup/db.env` 0640 `root:tsis1linux-backup`, readable by the backup account only (not `tsis1linux`, `auditor` or `deploy`), not writable by it; `tsis1linux` can't list the backup home. |
| 2 | Idempotence | `site.yml` as `alibi` with the same `-e` | Pass: changed=0 on local-app, local-db and localhost (local-app failed=1, the same metadata task). Repeated after the fixes: changed=0 on all three, the same single failure. |
| 3 | The run up to the upload | `sudo systemctl --user --machine=tsis1linux-backup@ start tsis1linux-offsite-backup.service`, then `journalctl _SYSTEMD_USER_UNIT=tsis1linux-offsite-backup.service` | Pass after fixes 1 and 2 (failed before, see below). The dump and `pg_restore --list` pass; the upload fails with "Instance principals authentication can only be used on OCI compute instances" (metadata timeout), logged under the unit as `tsis1linux-offsite-backup.sh`. The unit is in `auto-restart` (10 min). No `dump.*` folder left, no line twice, no container output under a `libpod-*.scope`, no `imds-denied`. The run takes about 6 min, almost all of it the CLI's metadata retries. |
| 4 | keep-id passes the guard | As `tsis1linux-backup`: `podman run --rm --network=host --userns=keep-id --user 996:988 --entrypoint python3 <oci_cli_image> -c "…create_connection(('169.254.169.254', 80), 5)"` | Pass after fix 1: uid 996 in the container, `socket.timeout`, no `imds-denied`. Without `--user` (the plan's original command) it failed, see below. |
| 5 | Without keep-id the guard refuses | The same command without `--userns=keep-id` and `--user` | Pass: uid 1000 in the container, `ConnectionRefusedError` (the plan said "reset"; Python reports the TCP reset as refused), `imds-denied: … UID=1100999` in `journalctl -k`. |
| 6 | Read-only, keep-id, passthrough on Podman 4.9 | Part of test 3 | Pass after fix 2: no error about `/etc/passwd` or the log driver, container output under the unit. |
| 7 | The auditor reads the journal | verify's "Logs:" commands by hand (`--tags verify` stops at the metadata task first): `journalctl -n 5 _SYSTEMD_USER_UNIT=…` as root and as `auditor` | Pass: identical output. Before fix 2 those lines were only podman events; the backup's own messages weren't under the unit. |
| 8 | Reboot | `ansible local-app -b -m reboot` | Pass: timer active without a login session for the account, next run 01:00 UTC; API healthz 200. |
| 9 | Pin change | `--tags offsite_backup -e oci_cli_image=ghcr.io/oracle/oci-cli@sha256:8e1b4831…` (tag `20261125`), then without the `-e` | Pass: each way changed=3 (script, pull, removal); only the pinned digest is left in the store. A third run: changed=0. |
| 11 | Lint | `--syntax-check`; ansible-lint 6.17.2 | Pass: 0 failures, 0 warnings on 34 files, `production` profile, before and after the fixes. |

### Not tested yet

| Test | Why |
|---|---|
| 10: the CLI image against the real bucket (`put --no-overwrite`, `head --query`) | No OCI session (`~/.oci`) on the controller. |
| A real upload, `verify` with 0 failed (including the fixed bucket check), `restore.yml` from a container-made dump | Needs OCI's instance principal (step 6). |
| A failed run's 3 retries end to end | The first retry was seen (`auto-restart`), not all three. |
| aarch64 | The lab is x86_64. |

### Found and fixed during testing

1. **The OCI CLI container didn't run as the backup account.** The image sets `USER oracle` (uid 1000), and that wins over `--userns=keep-id`: the CLI ran as host uid 1100999, a subuid. It couldn't read the dump (0600 in a 0700 directory, owned by 996): `Error: Invalid value for '--file': '/dump/db.dump': Permission denied`, exit 2. And `imds_guard` refused it (`imds-denied … UID=1100999`), so on OCI the instance principal would have failed too. verify missed it: its guard check runs curl on the host as the account, not in the container. Fix: `ctr()` in `offsite-backup.sh.j2` adds `--user "$(id -u):$(id -g)"`; verify's bucket listing gets the same option (it had the same bug). Comments in `group_vars/app.yml` and `ansible/README.md` updated.
2. **The containers' output wasn't in the unit's journal.** With passthrough, journald files a container's lines under its own `libpod-<id>.scope` (the writer's cgroup), not under `tsis1linux-offsite-backup.service`. The CLI's error from item 1 wasn't in the journal at all, so the unit failed with exit 2 and no reason. Fix: `--cgroups=split`, which keeps the containers in the unit's cgroup; it also removes conmon's `memory.events` warning. (`--log-driver=none` worked too, but drops passthrough.)

### Seen, not changed

- **The first run is slow on 1 vCPU:** creating the first container from each image took 33 s (postgres) and 201 s (OCI CLI), apparently keep-id preparing the image layers for the account; the run used 53 s of CPU. Later runs start their containers in about a second. Harmless for a nightly job.

## Plan, corrected

Run on the controller with `-e offsite_backup_enabled=true`, from the `fresh` snapshot.

| # | Test | How | Expect |
|---|---|---|---|
| 1 | Full run | `site.yml -i inventory-local/hosts.yml -e offsite_backup_enabled=true` | In the lab, `verify` fails on local-app at "Metadata guard: the backup user gets through" (curl times out: no metadata service); everything before passes. Then check by hand: home, linger, subuid `1100000:65536`, both images pulled, timer enabled and active. |
| 2 | Idempotence | `site.yml` with the same `-e`; read the recap (`check-idempotence.sh` exits on the lab's failure) | changed=0. |
| 3 | The run up to the upload | `sudo systemctl --user --machine=tsis1linux-backup@ start tsis1linux-offsite-backup.service`, then `journalctl _SYSTEMD_USER_UNIT=tsis1linux-offsite-backup.service` | The dump and `pg_restore --list` pass. The upload fails with an instance-principal error, shown under the unit, and the unit retries 10 minutes later. No `dump.*` folder left. Each line once. |
| 4 | keep-id passes the guard | As `tsis1linux-backup`: `podman run --rm --network=host --userns=keep-id --user "$(id -u):$(id -g)" --entrypoint python3 <oci_cli_image> -c "import socket; socket.create_connection(('169.254.169.254', 80), 5)"` | A timeout, not a refusal. No `imds-denied` line in `journalctl -k`. |
| 5 | Without keep-id the guard refuses | The same command without `--userns=keep-id` and `--user` | `ConnectionRefusedError`, and `imds-denied: ... UID=11xxxxx` (a subuid) in `journalctl -k`. |
| 6 | Read-only, keep-id, passthrough on Podman 4.9 | Part of test 3 | No error about `/etc/passwd` or the log driver; no container lines under a `libpod-*.scope`. |
| 7 | The auditor reads the journal | verify's "Logs:" task (by hand in the lab) | Same lines as root, including the backup's own messages. |
| 8 | Reboot | `ansible local-app -b -m reboot` | Timer active again without a login. |
| 9 | Pin change | `--tags offsite_backup -e oci_cli_image=<another digest>`, then without it | The new image is pulled and the old one removed, both ways. |
| 10 | The CLI image against the real bucket | On the controller: `podman run --rm -v ~/.oci:/oracle/.oci:ro <oci_cli_image> --auth security_token os object list ...` with a valid session | The `put --no-overwrite` and `head --query` forms the script uses work in this CLI version. |
| 11 | Lint | `ansible-lint site.yml restore.yml`, `--syntax-check` | Pass. |

On OCI (step 6): a real upload, `verify` with 0 failed, `restore.yml` from a dump the containers made.

## Files changed

- `ansible/roles/offsite_backup/templates/offsite-backup.sh.j2`: `ctr()` adds `--user "$(id -u):$(id -g)"` and `--cgroups=split`.
- `ansible/roles/verify/tasks/app.yml`: the bucket listing adds `--user`.
- `ansible/inventory/group_vars/app.yml`, `ansible/README.md`: why keep-id needs `--user`, and `--cgroups=split`.

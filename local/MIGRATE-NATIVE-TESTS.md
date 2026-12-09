# migrate-native.yml: lab tests

What to test for `ansible/migrate-native.yml` (mainapp from the native API to the rootless Podman container, in place), and the results. Run on the lab, with this branch checked out on the controller. The staging rehearsal (OCI, arm64-free but with the off-site backup's archive and timer) comes after.

## Environment

The lab from `STEP5-TESTS.md`: controller, local-app and local-db (x86_64, Ubuntu 24.04.5), inventory `ansible/inventory-local` (throwaway secrets, `tls_enabled: false`, `offsite_backup_enabled: false`), become password in `~/.lab-become.yml`.

**A native local-app, as production is:** both VMs from `fresh`; local-db from this branch (`site.yml --limit local-db`, as `node1` the first time); local-app from a `83782e3` worktree as in STEP5 test 16: its `site.yml --limit local-app` with the lab inventory and `base`'s `iptables` copied in, and the native binary taken out of an image of the release under test (`deploy_release_binary`). Check: `tsis1linux.service` active, `/opt/tsis1linux/current`, healthz 200. Take a snapshot `native` of local-app: most tests start from it.

Not in the lab: arm64 (production is A1; the preflight pull checks the image's architecture there), the off-site backup (off in the lab: the fresh native dump, the archived backup units and the containerised backup run are skipped; covered by the staging rehearsal), TLS.

## Tests

| # | Test | How | Expect | Result |
|---|---|---|---|---|
| 1 | Syntax and lint | `ansible-playbook migrate-native.yml site.yml --syntax-check`; `ansible-lint migrate-native.yml` | No errors | |
| 2 | Refuses a migrated or never-native host | local-app from `fresh`, built with this branch's `site.yml`; then `migrate-native.yml` | Fails at "Refuse a host without the native API", naming both paths; changed=0 | |
| 3 | Refuses `--check` | From `native`: `migrate-native.yml --check` | Fails at the first task; changed=0 | |
| 4 | Preflight catches a missing tag | From `native`: `-e deploy_release_tag=v0.0.0-missing` | Fails at "Pull every image once"; the native API still serves (healthz 200), no archive, the unit still enabled | |
| 5 | **The migration** | From `native`, before it: register a user and log a workout through the API (`.devtools`-style curl, or the UI via nginx). Then `migrate-native.yml`, timing the downtime (`while :; do curl -s -o /dev/null -w '%{http_code}\n' localhost/healthz; sleep 0.5; done` on local-app) | 0 failed. Downtime a few seconds (note it). `/var/lib/tsis1linux-native/root` holds the unit, `/etc/tsis1linux`, `20-deployers` and the `current` link; the native unit is gone and `/opt/tsis1linux/releases` still there. `tsis1linux` has home `/var/lib/tsis1linux` and linger; the API runs in the container on pasta. The user from before logs in and sees the workout | |
| 6 | Second run: nothing to change | `site.yml` (whole), then `scripts/check-idempotence.sh -i inventory-local/hosts.yml` | Every `verify` task passes; changed=0 on every host | |
| 7 | The deploy bot | On local-app: `sudo -u <deploy_user> sudo -n systemctl --user --machine=tsis1linux@ restart tsis1linux.service` | Restarts; healthz 200 after | |
| 8 | Reboot after the migration | `ansible -i inventory-local/hosts.yml local-app -m reboot`, then `site.yml --tags verify` | The container is back at boot (linger), no native API; verify passes | |
| 9 | **The way back** | From `native` (data as in test 5): `migrate-native.yml -e migrate_fail_for_test=true` | Fails with "The migration failed at Fail on purpose …: Back on the native API, which answers /healthz." The container is stopped, its Quadlet file in `/var/lib/tsis1linux-native/failed`; `tsis1linux.service` active and enabled; `/etc/tsis1linux/tsis1linux.env` is the native one again (`LISTEN_HOST=127.0.0.1`, `ss -tlnp` shows only 127.0.0.1:8080); the old user still logs in | |
| 10 | Reboot after the way back | Reboot local-app | Only the native API starts (no container: no Quadlet file); healthz 200 | |
| 11 | Migrate again after the way back | `migrate-native.yml` (no test flag), then `site.yml` | Passes as in tests 5 and 6 | |

## Found and fixed

## Seen, not changed

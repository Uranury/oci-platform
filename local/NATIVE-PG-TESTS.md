# Native PostgreSQL on main-db: lab tests

What to test for the db roles going back to Ubuntu's PostgreSQL package (branch `infra/native-postgres`), and the results. The API stays a rootless Podman container on mainapp. Production's main-db already runs this package, so test 6 is the one that matters most: it shows what this playbook would change on a main-db built by the native-era roles.

## Environment

The lab from `STEP5-TESTS.md`: controller, local-app and local-db on one VirtualBox NAT Network (x86_64, Ubuntu 24.04.5), inventory `ansible/inventory-local` (throwaway secrets, `tls_enabled: false`, `offsite_backup_enabled: false`), become password in `~/.lab-become.yml`.

- Start both servers from their `fresh` snapshot: local-db still has the step-5b PostgreSQL container from earlier rounds.
- Not in the lab: arm64, the OCI network and metadata service, the bucket (`restore.yml` downloads from it), TLS for the site. Those are covered by the staging rebuild (`infra/staging/rebuild.sh`) and the migration's preflight.

## Tests

| # | Test | How | Expect | Result |
|---|---|---|---|---|
| 1 | Syntax and lint | `ansible-playbook site.yml restore.yml --syntax-check`; `ansible-lint site.yml restore.yml` | No errors | |
| 2 | Full `site.yml` from `fresh` | Both from `fresh`; one run as `node1` (bootstrap), `-e @~/.lab-become.yml` | 0 failed on all hosts, every `verify` task passes: PostgreSQL 16, listen on localhost + private IP, TLS on, `pg_hba` with exactly one network rule (`hostssl` from local-app), the backup round trip | |
| 3 | Idempotence | `scripts/check-idempotence.sh -i inventory-local/hosts.yml` | changed=0 on local-app, local-db and localhost | |
| 4 | TLS only | On local-app: `psql "host=<db ip> dbname=appdb user=appuser sslmode=disable"`, then the same with `sslmode=require` | The first is refused by `pg_hba` ("no pg_hba.conf entry … no encryption"), the second connects (`SELECT version FROM pg_stat_ssl WHERE pid = pg_backend_pid()` shows TLSv1.3) | |
| 5 | Local backup | On local-db: `sudo -u postgres /usr/local/bin/tsis1linux-backup.sh`; list `/var/backups/tsis1linux` | Today's `appdb-<date>.dump`, mode 0600, no `.part` left behind | |
| 6 | **Production's state → this playbook** | Both from `fresh`. local-db: the native-era db play from a `83782e3` worktree (lab inventory and `base`'s `iptables` copied in, as in STEP5 test 16), so it looks like today's main-db. Then this branch: `site.yml --limit local-db --check --diff`, then the real run, then `--tags verify` | `--check --diff` shows only expected changes: `pg_hba.conf` replaced by the three rules (and a reload), the `.part`/`umask` backup script, the roles added since `83782e3` (swap, users, base, firewall details). No package removal, no data touched. The real run and verify pass. **Paste the diff summary here: it's the preview of production's step.** | |
| 7 | Data survives test 6 | Before test 6's real run: as `postgres`, create a table in `appdb` with a row. After: read it back | The row is still there | |
| 8 | Offline with the package installed | `site.yml --limit local-db -e apt_online=false` | Passes, changed=0 (nothing needs the archive) | |
| 9 | Offline without the package | local-db from `fresh`, `site.yml --limit local-db -e apt_online=false` | Fails early with "postgresql-16 is not installed and local-db is offline (apt_online=false). Attach the temporary public IP and run with -e apt_online=true." (or at `base`, if a package there is missing first: note which) | |
| 10 | Reboot | `ansible -i inventory-local/hosts.yml all -m reboot` | PostgreSQL comes back at boot, the API reconnects, healthz 200, `--tags verify` passes | |

## Found and fixed

## Seen, not changed

# tsis1linux: Ansible

One playbook, `site.yml`, takes two plain Ubuntu 24.04 ARM64 VMs on OCI to the
current state of `mainapp` (nginx + the API as a rootless Podman container)
and `main-db` (PostgreSQL 16 + backups), then runs smoke tests. It replaces
the scripts in `../deploy/` and `../local/scripts/`, plus the manual steps
from the SIS #1–#3 reports.

## Layout

```
ansible/
  ansible.cfg                 inventory path, roles_path, pipelining, ssh options
  site.yml                    single entry point
  restore.yml                 restore the newest off-site dump (test or real)
  migrate-native.yml          one-off: mainapp from the native API to the container, in place
  requirements.yml            collections: ansible.posix, community.postgresql, community.general
  inventory/
    hosts.yml                 groups app (mainapp) and db (main-db, via mainapp)
    group_vars/all/vars.yml   accounts, groups, app name, private IPs, timezone
    group_vars/all/vault.yml  ENCRYPTED: vault_db_password, vault_jwt_secret
    group_vars/app.yml        firewall rules, package versions, release retention, off-site bucket
    group_vars/db.yml         firewall rule, listen_addresses, backup settings
  files/keys/*.pub            public halves only: admin (per machine) and deploy bot
  roles/                      one role per piece of the old setup (table below)
  scripts/check-idempotence.sh
```

`group_vars` sits next to the inventory (not next to `site.yml`) so that ad-hoc
commands such as `ansible all -m ping` see the same variables as the playbook.

| Role | Hosts | Replaces |
|---|---|---|
| `base` | all | SIS #1 checklist: upgrade, hostname, timezone, `ncurses-term`, `acl`; SIS #3: purge `rpcbind`/`nfs-common` |
| `swap` | all | new: a swapfile of `swap_size_mb` (0, none, except on the 1 GB staging Micros), `vm.swappiness` 10 |
| `users` | all | `setup-users.sh` |
| `sudoers` | all | `setup-sudoers.sh` (`visudo -cf` before install) |
| `ssh` | all | `setup-ssh.sh key` / `harden` (`sshd -t` before install) |
| `firewall` | all | `setup-firewall.sh app\|db` + `confirm` (`nft -c`, 3-minute rollback timer) |
| `packages` | app | `setup-packages.sh` (jq/netcat, PGDG client 17, hurl 8.0.1 by checksum) |
| `postgresql` | db | SIS #1 report 3.5 (manual) |
| `backup` | db | `setup-fs.sh db` |
| `nginx` | app | manual install + site from `setup-fs.sh app` (`nginx -t` before reload); HTTPS with a Let's Encrypt certificate (certbot) |
| `native_guard` | app | new: refuses a mainapp that still has the native API (runs first; `migrate-native.yml` moves it aside) |
| `podman` | app | new: Podman, subordinate uid/gid ranges, linger and the Quadlet directory for `podman_users` |
| `app` | app | `setup-fs.sh app`: the environment file (0640 `root:tsis1linux`, read by Podman) |
| `offsite_backup` | app | new: nightly `pg_dump` to OCI Object Storage (`infra/`): two rootless containers (`pg_image`, `oci_cli_image`) from a user timer of `tsis1linux-backup` |
| `imds_guard` | app | new: nftables output rule, only listed users may reach the metadata service (`nft -c` first) |
| `deploy_release` | app | `push-release.sh` + `activate-release.sh`: point the Quadlet unit at the followed tag (`stable`, staging `latest`) and turn on Podman's auto-update timer, or pin a release; pull, health check, roll back on failure |
| `acl` | all | `setup-perms.sh` (runs last in each play) |
| `bootstrap_cleanup` | all | SIS #3 §6: remove the `ubuntu` login |
| `verify` | all + controller | `verify.sh` + `local/scripts/smoke.sh` |

## Requirements on the laptop

- Ansible (ansible-core 2.16+) and the collections:
  `ansible-galaxy collection install -r requirements.yml`
- Nothing to build: the image comes from GHCR, built by CI, so no Go or
  Node is needed. Which release runs is the `stable` tag there (see
  "Automatic deploys"), not the checkout
- A CA bundle for Ansible's Python: the smoke tests call the site over HTTPS
  and check its certificate. A python.org Python on macOS ships none
  (`CERTIFICATE_VERIFY_FAILED` even for google.com): run its
  `Install Certificates.command`, or `export SSL_CERT_FILE=/etc/ssl/cert.pem`
- The private keys referenced in `inventory/hosts.yml`:
  `~/.ssh/mainapp_keys` (mainapp), `~/.ssh/maindbprivate.key` (main-db),
  optionally `~/.ssh/tsis1-deploy` (only for the bot login check)
- The vault password: `--ask-vault-pass`, or put it in `ansible/.vault_pass`
  (gitignored, mode 600) and use `--vault-password-file .vault_pass`

## Variables to set

| Where | Variable | Meaning |
|---|---|---|
| `inventory/hosts.yml` | `app_public_ip` | mainapp's public IP |
| `inventory/hosts.yml` | `main-db.ansible_host` | main-db's private IP |
| `inventory/hosts.yml` | `app_ssh_key`, `db_ssh_key` | private keys chosen for the VMs in the OCI console |
| `group_vars/all/vars.yml` | `app_private_ip`, `db_private_ip` | private IPs (firewall, pg_hba, DATABASE_URL) |
| `group_vars/all/vars.yml` | `remove_bootstrap_user` | `true` (default) removes `ubuntu` as in SIS #3; `false` keeps it as break-glass |
| `group_vars/all/vault.yml` | `vault_db_password`, `vault_jwt_secret` | `ansible-vault edit inventory/group_vars/all/vault.yml` |
| `group_vars/app.yml` | `tls_domains` | names on the certificate; the first is canonical, the rest redirect to it. Their DNS A records must point at `app_public_ip` |
| `group_vars/app.yml` | `tls_hsts_max_age` | HSTS lifetime, 300 s while HTTPS is new; raise to 31536000 once it is proven |
| `-e` | `tls_staging=true` | get an untrusted certificate from Let's Encrypt staging (no rate limits) to try the setup; the next run without it swaps in a real one |
| `-e` | `bootstrap_user=ubuntu` | first run only: log in as the cloud image user |
| `-e` | `apt_online=true` | while main-db has its temporary public IP |
| `group_vars/app.yml` | `deploy_release_follow`, `deploy_release_update_calendar` | the tag the API follows (`stable`; staging's host_vars: `latest`) and how often Podman checks it (every 15 minutes) |
| `-e` | `deploy_release_tag=v1.40.1` | pin this release instead of following (rollback, debugging); auto-update stays off until a run without it. v1.40.0 or newer |

## Bootstrapping new VMs

1. In the OCI console create two VMs from the default Canonical Ubuntu 24.04
   image (shape `VM.Standard.A1.Flex`, same VCN and subnet). Upload
   `~/.ssh/mainapp_keys.pub` for the app VM and the main-db public key for the
   db VM. Attach NSG `devops-tokyNSG` to the app VM and `db-nsg` to the db VM.
   Give the db VM a **temporary** public IP (it needs the Ubuntu archive once).
2. Put the new IPs in `inventory/hosts.yml` (and `group_vars/all/vars.yml` if
   the private IPs changed). If an IP was used before, drop its old host key:
   `ssh-keygen -R <ip>`.
3. Make sure the DNS records for `tls_domains` point at the app VM's public IP
   (`dig +short overlift.xyz`): the certificate is requested on the first run.
4. First run, as `ubuntu`, with internet on main-db:

   ```
   cd ansible
   ansible-galaxy collection install -r requirements.yml
   ansible-playbook site.yml --ask-vault-pass -e bootstrap_user=ubuntu -e apt_online=true
   ```

   On the way the playbook creates `alibi`, checks that `alibi` can log in,
   hardens sshd, applies the firewall, installs everything, deploys the
   newest release tag, then logs in as `alibi` and deletes the `ubuntu` account.
5. Remove the temporary public IP from main-db in the OCI console.
6. Every later run (as `alibi`) must change nothing:

   ```
   scripts/check-idempotence.sh --ask-vault-pass
   ```

   Run it with the same tags fetched as step 4: a newer tag is a new deploy.
7. Reboot test: reboot both VMs, then run only the tests:

   ```
   ansible-playbook site.yml --ask-vault-pass --tags verify
   ```

## Staging (the E2.1.Micro pair)

`infra/staging/` (OpenTofu, its own state) creates two Always Free
VM.Standard.E2.1.Micro VMs, `staging-app` (10.0.0.80, ephemeral public IP,
HTTP from `admin_cidr` only) and `staging-db` (10.0.0.123, no public IP), in
production's subnet with their own NSGs. `inventory-staging/` runs the same
roles on them, with a 1 GB swapfile, plain HTTP, its own random secrets and
no off-site backups: staging-app has no `overlift.role = app` tag, so it can't
reach the bucket (the policy can't limit the app tag to a prefix, so a tagged
staging could add objects under production's `db/`). `restore.yml` downloads
production's newest dump with your own OCI login, so a staging rebuild still
restores real data. `tofu destroy` there can't touch production. The order from scratch is
in `inventory-staging/hosts.yml`; `infra/staging/rebuild.sh` runs all of it,
from `tofu destroy` to a clean `tofu plan` and the list of running VMs.
What must outlive a run lives outside the checkout, in
`~/.config/overlift-staging/` (`OVERLIFT_STAGING_HOME`): `terraform.tfvars`,
OpenTofu's state, staging's generated secrets and a log of every run.
`infra/staging/terraform.tfvars` may be a link to that file, for running
`tofu` there by hand.

### Staging from GitHub (the single button)

Actions → **Staging: rebuild from scratch** → Run workflow runs
`rebuild.sh --yes` on a self-hosted runner on the operator's laptop, so the
OCI login, SSH keys, state and secrets never become GitHub secrets. The run's
log shows a summary (step banners with times, the smoke tests' recap, the VMs
as OCI lists them); run logs of a public repository are public, so the full
log, with addresses, OCIDs and the email OCI tags resources with, stays in
`~/.config/overlift-staging/logs/`.

Set up the runner once:

1. Repository Settings → Actions → Runners → New self-hosted runner, macOS
   ARM64. Download and unpack it outside the repository, e.g. `~/actions-runner`.
2. `./config.sh --url https://github.com/Uranury/oci-platform --token <token from that page> --name <laptop> --labels overlift-staging --unattended`
3. Settings → Actions → General → "Approval for running fork pull request
   workflows from contributors": **Require approval for all external
   contributors**. In a public repository a pull request from a fork runs its
   *own* workflow files, so without approval anyone could aim a job at this
   runner, which runs as your account on your laptop.

For each run:

1. `oci session authenticate --profile-name DEFAULT --region eu-frankfurt-1`
   (the run refreshes it, for up to 24 hours).
2. In `~/actions-runner`: `./run.sh`, and leave it in the foreground. Don't
   install it as a service: online only while you need it.
3. Press the button. Stop the runner (Ctrl-C) when the run is over.

## Migrating mainapp from the native API

Production's mainapp still runs the native API (a system unit and a binary
under `/opt/tsis1linux`, from the roles at `83782e3`), and `native_guard`
keeps `site.yml` off it. `migrate-native.yml` converts it in place; the VM is
never recreated. Rehearse on a native-built staging pair first.

1. `git fetch --tags`; the newest `v*` tag is what gets deployed, pinned (or
   pass `-e deploy_release_tag=…`). Step 3's `site.yml` then follows
   `stable`. Check that the off-site backup is healthy.
2. `ansible-playbook migrate-native.yml --ask-vault-pass`
   - **Preflight** (the native API keeps serving): refuses a host without the
     native API, and `--check`; runs base (with its upgrade), ssh, firewall,
     packages and nginx; installs Podman and pulls the app, `pg_image` and
     OCI CLI images once as root, checking they are for this CPU, then deletes
     them. A missing tag or arm64 variant fails here, with nothing switched.
   - **Switch:** a fresh off-site dump with the native backup; copies the
     native units, `/etc/tsis1linux`, the deployers' sudoers file, the backup
     script and the `current` link into `/var/lib/tsis1linux-native/root`
     (paths kept); stops and removes the native units; then users, sudoers,
     podman, app, deploy_release (the API is down from the stop to here:
     an image pull and a start), offsite_backup, imds_guard, acl, and one run
     of the containerised off-site backup.
   - **The way back is automatic:** if anything in the switch fails, the
     container is stopped and its Quadlet file moved to
     `/var/lib/tsis1linux-native/failed`, the archive is copied back, and the
     native API and its backup timer start again; the play then fails with
     what went wrong. Fix it and run the playbook again.
3. `ansible-playbook site.yml --ask-vault-pass`: must change nothing; its
   `verify` runs every check.
4. A quiet week later, the cleanup (archive, `/opt/tsis1linux`, `/opt/oci-cli`,
   `postgresql-client-16`, `native_guard`).

By hand, while the archive exists, the same way back: stop the container
(`systemctl --user --machine=tsis1linux@ stop tsis1linux.service`) and move
its Quadlet file out of `~tsis1linux/.config/containers/systemd/`, then
`cp -a /var/lib/tsis1linux-native/root/. /`, `systemctl daemon-reload` and
`systemctl enable --now tsis1linux.service tsis1linux-offsite-backup.timer`
(after disabling the containerised backup timer, the same way as the API).

## Automatic deploys

Every merge to master is a release: CI tags it (`v1.X.Y`) and pushes the
image under that version, `sha-<short>` and `latest`. The VMs pull; nothing
reaches into them and no credentials leave the laptop.

- **Staging follows `latest`** (`deploy_release_follow` in
  `inventory-staging/host_vars/staging-app.yml`), so it runs each release
  within about 15 minutes of CI publishing it.
- **Production follows `stable`**, which only the **Promote to production**
  workflow moves (Actions → Promote to production → Run workflow, with the
  release tag). It checks that the release is on GHCR for amd64 and arm64
  and is v1.40.0 or newer, then points `stable` at the release's own image
  index (same digest). mainapp picks it up within about 15 minutes.
- **How:** the Quadlet unit names the moving tag with
  `AutoUpdate=registry`, and the API account's own
  `podman-auto-update.timer` (Podman's, schedule from
  `deploy_release_update_calendar` through a drop-in) asks the registry
  whether the tag's digest changed. If so it pulls, restarts the unit and,
  if the new container doesn't send `READY=1` in time, tags the previous
  image again and restarts that. What it did is in
  `sudo journalctl _SYSTEMD_USER_UNIT=podman-auto-update.service`.
- **Its limits:** auto-update has no `/healthz` check (a release that
  starts but answers badly stays) and no hook to take a dump first. A
  rolled-back release is tried again on every timer run until the tag
  moves: each time two restarts (about a second of downtime each) and up
  to 90 s on the bad release, serving if it listens or down if it crashes,
  so promote only what ran on staging. Migrations are never rolled back, which is why they must keep
  the previous release working (`CONTRIBUTING.md`); the nightly off-site
  dump is the way back for data.
- **Rollback:** promote the previous release (production goes back within
  15 minutes), or right away: `--tags deploy -e deploy_release_tag=v1.X.Y`
  pins it and turns the timer off. A pin survives reboots and stays until
  a deploy without `deploy_release_tag`, which follows again. Only releases
  from v1.40.0 can be pinned (older images never send `READY=1`). Going
  back past a release that added a migration works from v1.41.1 on: the
  older release finds a schema newer than its own migrations, logs
  "database schema is newer than this release" and runs on it (the
  migrations are expand-then-contract). Older releases refuse such a
  schema and never start, so the rollback itself is rolled back. A failed
  migration is the exception: the database stays marked dirty and the API
  stays down until `schema_migrations` is reset by hand
  ([`migrations/README.md`](../migrations/README.md), gap 2 and its runbook).
- **Which release runs:** on mainapp (or staging-app), as the API's
  rootless account (plain `sudo podman` looks at root's containers):

  ```
  cd /
  sudo -u tsis1linux env XDG_RUNTIME_DIR=/run/user/$(id -u tsis1linux) \
    podman inspect tsis1linux --format '{{ index .Config.Labels "org.opencontainers.image.version" }}'
  ```

  It prints the release, e.g. `v1.43.0`. What production *should* run,
  from the laptop: the same label on the registry's `stable`
  (`docker buildx imagetools inspect ghcr.io/uranury/oci-platform:stable
  --format '{{ index (index .Image "linux/arm64").Config.Labels "org.opencontainers.image.version" }}'`).
  If they differ, a release was rolled back or pinned, or the timer
  hasn't run yet (up to 15 minutes): the auto-update journal above says
  which.
- **Checks:** `--tags verify` passes when the unit follows the expected tag
  with the timer on and `podman auto-update --dry-run` has nothing pending,
  or when it is pinned to a release with the timer off (it says so).
- **The first time** on production: promote a release before running the
  playbook (the deploy refuses a `stable` that isn't on GHCR), then
  `--tags deploy`.

## Everyday commands

```
ansible-playbook site.yml --ask-vault-pass --tags verify       # smoke tests only
ansible-playbook site.yml --ask-vault-pass --tags deploy       # follow stable now (pull, restart if it moved, timer on)
ansible-playbook site.yml --ask-vault-pass --tags deploy -e deploy_release_tag=v1.40.1   # pin a release, timer off
ansible-playbook site.yml --ask-vault-pass --check --diff      # dry run (skips verify)
ansible-playbook site.yml restore.yml --syntax-check && ansible-lint site.yml restore.yml

ansible-playbook restore.yml --ask-vault-pass                  # restore test of the newest off-site dump (needs a valid OCI session)
ansible-playbook restore.yml --ask-vault-pass -e restore_target=appdb   # real restore (empty appdb only)
ssh mainapp sudo systemctl --user --machine=tsis1linux-backup@ start tsis1linux-offsite-backup.service   # off-site backup now
```

## Design notes

- **HTTPS.** certbot `certonly --webroot`, not `--nginx`: the nginx plugin
  edits the site file Ansible owns, so the idempotence check would fail. The
  site template only adds the 443 servers once
  `/etc/letsencrypt/live/<first domain>/` exists: on the first run nginx serves
  the HTTP-01 challenge from `tls_webroot` over port 80, certbot gets the
  certificate, and the same run rewrites the site with HTTPS. Port 80 then
  redirects everything to `https://<first domain>` except
  `/.well-known/acme-challenge/`, which renewals need. Renewal is certbot's own
  `certbot.timer` (renews 30 days before expiry); a deploy hook reloads nginx.
  A certificate from the other CA (staging vs production) or for other names
  than `tls_domains` is replaced automatically. `verify` checks the expiry
  date, the timer, the redirects, the challenge path and the HSTS header, and
  sends every API check over HTTPS with certificate validation. No contact
  e-mail is registered: Let's Encrypt no longer sends expiry mails.
  The lab inventories set `tls_enabled: false` (no domain points at them).

- **Bootstrap user.** `ansible_user` is `{{ connect_user }}`, which is
  `bootstrap_user` if given, otherwise `alibi`. Tasks that must prove the admin
  login (in `ssh`, `bootstrap_cleanup` and `verify`) override `connect_user`.
- **main-db through mainapp.** `ansible_ssh_common_args` uses
  `ProxyCommand="ssh -W %h:%p -i <app key> …"`, the long form of ProxyJump:
  `-o ProxyJump` cannot be given the jump host's key on the command line.
- **Firewall lockout protection.** The ruleset is checked with `nft -c` first.
  Before it is loaded, a systemd timer is armed to delete the table after 3
  minutes. Ansible then drops its connection (`meta: reset_connection`) and
  must open a new one (`wait_for_connection`) before the timer is cancelled.
  The OCI security list and NSGs remain the outer layer.
- **ACLs last.** Every module that rewrites a file replaces its inode and loses
  its ACL, so `acl` runs after `sudoers` and `postgresql`.
- **The API in rootless Podman.** The API is the public multi-arch image
  `ghcr.io/uranury/oci-platform` (`app_image`), which CI pushes for every
  release tag. It runs as a Quadlet user unit of the `tsis1linux` account
  (`~/.config/containers/systemd/tsis1linux.container` under
  `/var/lib/tsis1linux`), started at boot through linger, so neither Podman
  nor the container has root. The image runs as uid 65532, which the account's
  subordinate range (`podman_users`, from 1000000) maps to host uid 1065531.
  `Network=pasta` (`container_network`): the API has its own network
  namespace and binds 127.0.0.1:8080 inside it (`LISTEN_HOST` in the
  environment file); pasta publishes that port on the VM's loopback for nginx.
  So the API can't be reached any other way, and can't see the VM's loopback
  services or abstract Unix sockets. Its database connections still leave
  from the VM's own address, which `pg_hba` and main-db's firewall allow.
  pasta costs a user-space hop per connection; nginx's access log carries
  `rt=`/`uct=`/`urt=` timings to watch it. To go back to the VM's own stack,
  set `container_network: host` and run `--tags deploy` on mainapp (seconds
  of downtime; `perf/README.md`). Read-only root
  filesystem, no capabilities, `NoNewPrivileges`. Manage it as that user:
  `sudo systemctl --user --machine=tsis1linux@ status tsis1linux` and
  `sudo journalctl _SYSTEMD_USER_UNIT=tsis1linux.service`.
- **Deploys.** See "Automatic deploys" for the two modes. Either way
  `deploy_release` checks on the laptop that GHCR has the tag (before
  touching the VM), pulls it while the old container keeps serving, writes
  the unit, restarts if the unit or the image changed and waits for
  `/healthz`. If the new one doesn't come up, it puts the previous unit back,
  points the previous tag at the previous image ID (which also undoes a
  moving tag's pull), restarts that and fails the play. `Notify=true`: the
  API sends `READY=1` once it has migrated, reached the database and bound
  its port, and only then is the unit started, so a release that can't do
  that fails its start (after `TimeoutStartSec`, 90 s) instead of half
  running. A pinned unit never pulls (`Pull=never`) and the last
  `deploy_release_keep` pinned tags stay pulled; following keeps only the
  followed tag. The deploy bot may only run
  `systemctl --user --machine=tsis1linux@ restart tsis1linux.service`.
- **PostgreSQL is Ubuntu's package.** `postgresql-16` on main-db, so security
  updates arrive with unattended-upgrades and nothing on that side is
  deployed. The role sets `listen_addresses`, keeps TLS on (the package's
  snakeoil certificate: `sslmode=require` needs TLS, not a trusted issuer) and
  replaces `pg_hba.conf` with three rules: `postgres` by peer and the app role
  on the local socket, and the app role from mainapp only, over TLS only.
  The nightly local dump is a cron job of `postgres`.
- **The native API.** `native_guard` stops the app play on a mainapp that
  still has the native API (`/etc/systemd/system/tsis1linux.service` or
  `/opt/tsis1linux/current`): two APIs would fight for port 8080. Today's
  mainapp is still native: until `migrate-native.yml` has moved it aside (see
  "Migrating mainapp from the native API"), run the app play against
  production from the last commit before the Podman roles (`83782e3`), e.g.
  in a worktree. main-db already matches this
  playbook's db play; run that with `--check --diff` first (it replaces the
  package's `pg_hba.conf` with the three rules above).
- **Off-site backups.** main-db has no public IP, and this tenancy allows no
  service or NAT gateway, so it can't reach Object Storage. mainapp makes the
  off-site copy instead: `pg_dump` (from `pg_image`, the same major version
  as main-db's PostgreSQL, so main-db's `pg_restore` can read it) over its own database connection,
  checked with `pg_restore --list`, uploaded with Oracle's OCI CLI image
  (`oci_cli_image`, pinned by digest) as the VM itself (instance principal: the
  `overlift-app` dynamic group matches the tag `overlift.role = app`; no key
  on the VM). The bucket policy lets mainapp add and list dumps only: it
  can't read, delete or overwrite them, so a compromised mainapp gets neither
  past dumps nor a way to wipe them. A lifecycle rule deletes them after 14 days.
  Both run as rootless containers, one after the other, from a timer of the
  fixed system account `tsis1linux-backup`'s user manager (linger, its own
  subordinate range from 1100000), with its own credentials file
  (`/etc/tsis1linux-backup/db.env`, no JWT secret). Nothing PostgreSQL or
  Python is installed on the host for it. The containers run with
  `--userns=keep-id` and `--user` set to the account's uid, so their
  processes have the account's own host uid, which `imds_guard` allows;
  otherwise they would get a subordinate uid and be refused (keep-id alone
  isn't enough: the OCI CLI image sets `USER oracle`, uid 1000). Read-only root filesystem, no capabilities, `no-new-privileges`;
  the dump is staged in the account's private home. Output goes to the
  journal (`--cgroups=split` keeps the containers in the unit's cgroup, so
  their lines are filed under the unit): `sudo journalctl _SYSTEMD_USER_UNIT=tsis1linux-offsite-backup.service`
  (the auditor can read it too). A failed run is retried up to 3 times, 10
  minutes apart. main-db's local nightly dump stays as the second copy.
- **Who gets the instance principal.** Any process that can reach the
  metadata service (`169.254.169.254`, tcp/80) can fetch the VM's
  credentials; the service can't tell local users apart. `imds_guard` adds an
  nftables output table that lets through only `imds_allowed_users`
  (`group_vars/app.yml`: root, the backup user and the Oracle Cloud Agent's
  `snap_daemon` and `ocarun`) and resets everyone else's connection,
  including the API's (both the `tsis1linux` uid and the container's
  subordinate uid), logging `imds-denied:` to the kernel log. Root stays
  allowed because it could remove the rule anyway. DNS and NTP use the same
  address on other ports and are untouched. The rule holds numeric uids
  resolved at run time, so re-run the role if one of those users is
  recreated. `verify` checks the API's user is refused and the backup user
  gets through, the latter also from the backup's own container options
  (listing the bucket).
- **Restores.** `restore.yml` downloads on the laptop with your own OCI session (main-db
  can't reach the bucket, mainapp may not read it) and copies the dump to
  main-db; it picks the newest by upload time, which the uploader can't
  fake. `verify` checks the newest off-site dump is under 26 hours old. The bucket, IAM and tag are in `infra/`.
- **Out of scope.** Everything outside the VMs is OpenTofu's (`infra/`): the
  network, NSGs, both VMs, mainapp's reserved IP and the backup bucket with
  its IAM. Ansible only configures what runs inside the VMs.

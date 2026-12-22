# Staging environment

Staging is a second, disposable copy of Overlift on Oracle Cloud
(eu-frankfurt-1). It runs the same Ansible roles and the same container image
as the target production setup, on production's real data, and the whole
thing can be deleted and rebuilt from nothing with one command or one button
in GitHub.

| | |
|---|---|
| **Cloud** | Oracle Cloud Infrastructure, Always Free tier |
| **Provisioning** | OpenTofu (`infra/staging/`) |
| **Configuration** | Ansible (`ansible/site.yml`, inventory `ansible/inventory-staging/`) |
| **Runtime** | The API as a rootless Podman container in its own network namespace (pasta); PostgreSQL 16 from Ubuntu's package |
| **Rebuild** | `infra/staging/rebuild.sh`, or the *Staging: rebuild from scratch* workflow |
| **Last full rebuild** | 2026-12-05, 36 min 49 s, `tofu plan` clean afterwards |

## Architecture

```mermaid
flowchart LR
  op["Operator's laptop<br/>OpenTofu · Ansible · OCI CLI<br/>self-hosted GitHub runner"]
  gh["GitHub Actions<br/>workflow_dispatch"]
  ghcr["GHCR<br/>ghcr.io/uranury/oci-platform"]
  bucket[("Production backup bucket<br/>overlift-backups")]

  subgraph vcn["Production VCN 10.0.0.0/16 · subnet 10.0.0.0/24"]
    subgraph appnsg["NSG overlift-staging-app"]
      app["overlift-staging-app<br/>10.0.0.80 + ephemeral public IP<br/>nginx · API container"]
    end
    subgraph dbnsg["NSG overlift-staging-db"]
      db["overlift-staging-db<br/>10.0.0.123 · no public IP<br/>PostgreSQL 16"]
    end
  end

  gh -- "runs rebuild.sh" --> op
  op -- "HTTP :80 (admin_cidr only)" --> app
  op -- "SSH" --> app
  op -. "SSH via jump through app" .-> db
  app -- "PostgreSQL :5432" --> db
  app -- "pulls image" --> ghcr
  op -- "downloads newest dump<br/>(operator's own login)" --> bucket
```

## What's in it

Two `VM.Standard.E2.1.Micro` instances (x86_64, 1/8 OCPU, 1 GB RAM, 50 GB
boot volume, Ubuntu 24.04, AD-2). Both are Always Free, so staging costs
nothing.

| VM | Private IP | Public IP | Runs |
|---|---|---|---|
| `overlift-staging-app` | 10.0.0.80 | Ephemeral, new on every rebuild | nginx (plain HTTP), the API container from GHCR |
| `overlift-staging-db` | 10.0.0.123 | None, except briefly during a build | PostgreSQL 16 (Ubuntu package) |

Production uses .70 and .113. The staging addresses are fixed too, so the
Ansible inventory never changes between rebuilds.

## Isolation from production

Staging shares production's VCN and subnet. A second network would need
quota the tenancy doesn't have. Everything else is kept apart:

- **Separate OpenTofu state.** `infra/staging/` is its own configuration with
  its own state file, stored in `~/.config/overlift-staging/`. It only
  *reads* production's subnet. `tofu destroy` there cannot touch a production
  resource.
- **Its own network security groups.** Production's database accepts
  PostgreSQL only from production's app NSG, and staging-db only from
  staging-app's NSG. Staging cannot reach production's database, and the
  reverse is also true.
- **HTTP only from the operator.** staging-app accepts port 80 from
  `admin_cidr` (one address) only. Staging serves a copy of real data
  without TLS, so a validation rule in `variables.tf` refuses `0.0.0.0/0`.
- **No bucket access.** Production's app VM gets access to the backup bucket
  through a tag (`overlift.role = app`) that puts it in an IAM dynamic group.
  That policy can't be limited to one prefix, so staging gets no tag and no
  access, and it makes no off-site backups (`offsite_backup_enabled: false`).
- **Its own secrets.** The database password and JWT secret are generated
  at random on the first run and kept in `~/.config/overlift-staging/secrets/`.
  Production's vault is never read.

## Production data, safely

Each rebuild restores **production's newest nightly dump** into staging's
database. Every release is therefore tested against real data and the real
migration history, and every rebuild also proves that the off-site backups
can be restored.

The dump is downloaded with the operator's own OCI login (`restore.yml`), not
by the VM. The restore runs *before* the API ever starts. Otherwise the API
would run its migrations on an empty database, and the restore refuses to
write into a database that isn't empty.

## The single button

`infra/staging/rebuild.sh` deletes the environment, builds it again from
plain Ubuntu, and checks the result. Timings are from the 2026-12-05 run:

| # | Step | At |
|---|---|---|
| 1 | Preflight: tools, tfvars, SSH keys, a valid OCI session | 0:00 |
| 2 | `tofu init` and the Ansible collections | 0:03 |
| 3 | `tofu destroy`: VMs, NSGs, public IPs | 0:11 |
| 4 | `tofu apply -var db_public_ip=true`: staging-db gets temporary outbound access | 1:33 |
| 5 | Forget the old SSH host keys, wait for SSH and cloud-init | 2:25 |
| 6 | Ansible on staging-db: hardening, firewall, PostgreSQL, empty `appdb` | 3:51 |
| 7 | `tofu apply`: the temporary public IP is removed | 15:53 |
| 8 | Restore production's newest dump into `appdb` | 16:02 |
| 9 | Ansible on staging-app: nginx, the API container (then the newest `v*` release tag; now it follows `latest`) | 16:22 |
| 10 | Ansible on both again: must change nothing, runs every smoke test | 28:46 |
| 11 | `tofu plan -detailed-exitcode`: must show no drift | 36:42 |
| 12 | List the running VMs as OCI sees them | 36:48 |

Steps 10 and 11 are what make the result trustworthy. A second Ansible run
that changes nothing shows the configuration is idempotent. A clean
`tofu plan` shows the infrastructure is exactly what the code describes.

**Why the temporary IP (steps 4 and 7):** the tenancy's limits allow no NAT or
service gateway, so a VM without a public IP has no way out to the internet.
staging-db gets one only for as long as it needs apt. After that, it is
reachable only from inside the VCN.

### From GitHub

Actions → **Staging: rebuild from scratch** → *Run workflow*
(`.github/workflows/staging-rebuild.yml`).

- **Self-hosted runner.** The workflow runs on a runner on the operator's
  laptop (label `overlift-staging`), started by hand for a run. The OCI
  login, SSH keys, OpenTofu state and staging secrets therefore never become
  GitHub secrets.
- **Who can run it and how often.** Only users with write access can trigger
  it (`workflow_dispatch`). A concurrency group allows one rebuild at a time,
  and a run times out after 4 hours.
- **Summary-only public logs.** The repository is public, so the Actions log
  shows only the step banners, the smoke-test recap and the VM list. The full
  log, with addresses, OCIDs and the account email, stays in
  `~/.config/overlift-staging/logs/`.
- **Session kept alive.** An OCI session lasts an hour and a rebuild can take
  longer, so the script refreshes it every 30 minutes in the background.

## Running it by hand

```sh
oci session authenticate --profile-name DEFAULT --region eu-frankfurt-1
infra/staging/rebuild.sh          # asks you to type "staging" before destroying
infra/staging/rebuild.sh --yes    # never asks
```

Needs `tofu`, `ansible-playbook`, the `oci` CLI, the admin SSH keys named in
`ansible/inventory-staging/hosts.yml`, and
`~/.config/overlift-staging/terraform.tfvars` (see
`infra/staging/terraform.tfvars.example`).

## Where things live

| What | Where |
|---|---|
| OpenTofu config | `infra/staging/` (`main.tf`, `network.tf`, `instances.tf`, `variables.tf`, `outputs.tf`) |
| Rebuild script | `infra/staging/rebuild.sh` |
| GitHub workflow | `.github/workflows/staging-rebuild.yml` |
| Ansible inventory | `ansible/inventory-staging/`: shares production's `group_vars` through symlinks, overrides in `host_vars/` |
| App IP for Ansible | `ansible/inventory-staging/group_vars/all/tofu.yml`, written by `tofu apply` (gitignored) |
| State, tfvars, secrets, logs | `~/.config/overlift-staging/`, outside the checkout, so the runner and the working copy share them |

## Staging vs. production

| | Production | Staging |
|---|---|---|
| Shape | 2 × A1.Flex (ARM, 1 OCPU, 6 GB) | 2 × E2.1.Micro (x86, 1/8 OCPU, 1 GB + 1 GB swap) |
| Origin | Made in the console, imported into OpenTofu | Created by OpenTofu from scratch |
| Public address | Reserved IP, DNS `overlift.xyz`, HTTPS | Ephemeral IP, plain HTTP, operator only |
| Image | Pinned Ubuntu build | Newest Ubuntu 24.04 build at each rebuild |
| Data | Live | Production's newest nightly dump |
| Off-site backups | Nightly to the bucket | None, and no bucket access |
| Secrets | Ansible vault | Generated per environment, on the operator's machine |
| Teardown | Protected (`prevent_destroy` on IP, bucket, tags) | `tofu destroy` removes everything it created |

Both run the same setup: the API in a rootless Podman container and PostgreSQL
from Ubuntu's package. Production's API was native until 2026-12-09, when it
moved to the container in place, without recreating the VM
(`ansible/migrate-native.yml`).

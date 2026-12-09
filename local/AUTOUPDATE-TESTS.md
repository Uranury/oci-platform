# Automatic deploys: staging tests

What to test for PR B (`deploy_release` follow/pin modes, Podman auto-update, the Promote workflow, `verify`), and the results. Run on staging (`-i inventory-staging/hosts.yml`), with this branch checked out on the controller.

Tested 2026-12-09 on branch `feat/auto-update`, releases v1.40.0, v1.40.1 (and v1.39.0 as the broken image). Tests 1 to 11 pass, after one fix (see "Found and fixed"); 13 passed on production by accident; 12 runs after the merge (GitHub offers `workflow_dispatch` only for workflows on the default branch).

## Environment

Staging from `infra/staging`, both VMs built by master's playbook, the API on a release from v1.40.0 (it sends `READY=1`). Ubuntu 24.04: Podman 4.9.3, systemd 255. Commands below run from `ansible/`; `S` is `-i inventory-staging/hosts.yml`.

**A registry staging controls, for the auto-update tests.** `latest` on GHCR can't be made to point at a broken image, so tests 4 to 6 point the API at a registry on staging-app's loopback: `docker.io/library/registry:2` as the admin on `127.0.0.1:5000`, and in `tsis1linux`'s `~/.config/containers/registries.conf` a `[[registry]]` with `location = "127.0.0.1:5000"` and `insecure = true`. Copy releases into it with `skopeo copy --all --dest-tls-verify=false docker://ghcr.io/uranury/oci-platform:<tag> docker://127.0.0.1:5000/overlift:<tag>` (or `podman push`). The broken image is `v1.39.0`: the last release without `READY=1`, so under `Notify=true` it never starts, exactly the failure auto-update rolls back on. Deploy with `-e app_image=127.0.0.1:5000/overlift -e deploy_release_check_registry=false`. Remove the registry, the file and the images afterwards, then test 9.

## Tests

| # | Test | How | Expect | Result |
|---|---|---|---|---|
| 1 | Follow, first run | `site.yml $S --tags deploy` on a unit pinned by the old role | Unit: `Image=…:latest`, `AutoUpdate=registry`, `Notify=true`, no `Pull=never`; restarted once; timer enabled and active with the drop-in's `OnCalendar=*:0/15`; `deployed-tags` gone; only `latest` stays pulled || Pass (after the fix): restarted once; unit `…:latest`, `AutoUpdate=registry`, `Notify=true`, no `Pull`; timer enabled, `OnCalendar=*-*-* *:00/15:00`; `deployed-tags` gone; only `latest` pulled (v1.40.1's `02f8a7862ead`); dry run `false`, healthz 200. changed=7 |
| 2 | Follow, again | the same | changed=0 || Pass: changed=0 |
| 3 | verify | `site.yml $S --tags verify` | "follows latest, auto-update timer on"; the dry run says `false`; unit Type is `notify` || Pass: "follows latest, auto-update timer on", "…:latest is up to date"; 0 failed on both VMs and the controller |
| 4 | Auto-update picks up a new image | Local registry: deploy following `latest` = `v1.40.0`; push `v1.40.1` as `latest`; `systemctl --user --machine=tsis1linux@ start podman-auto-update.service` | The container runs v1.40.1's image ID; healthz 200; the journal shows the pull and one restart; verify passes || Pass: `podman auto-update` reports `true`; the API stopped at 16:33:30.6 and listened again at 16:33:31.7 on `02f8a7862ead`; v1.40.0's image removed by the service's prune; dry run `false`, healthz 200 |
| 5 | Auto-update rolls back a broken image | Then push `v1.39.0` as `latest`; start the service again | The start fails after ~90 s, `latest` points at the previous image again, the API runs it, healthz 200; `podman auto-update` reports `rolled back` || Pass: the service took 94 s; `tsis1linux.service: Failed with result 'timeout'`; `latest` retagged to `02f8a7862ead` and restarted; reported `rolled back`; healthz 200; the dry run then says `pending`, so verify would fail. v1.39.0 listens, so it served during its 90 s: the cost was two ~1 s restarts |
| 6 | deploy_release rolls back a broken moving tag | `latest` still broken: `--tags deploy` (following) | The restart fails, the role puts the unit back, tags `latest` at the previous image ID, restarts it, healthz 200; the play fails with "… rolled back to …:latest (<id>), which answers /healthz" || Pass: "…:latest did not come up …; rolled back to 127.0.0.1:5000/overlift:latest (02f8a7862ead), which answers /healthz"; timer untouched. The broken image stays dangling (the play fails before pruning; the next deploy or auto-update run prunes it) |
| 7 | Pin | `--tags deploy -e deploy_release_tag=v1.40.1` | Unit `Image=…:v1.40.1`, `Pull=never`, no `AutoUpdate`; timer disabled and inactive; `deployed-tags` is `v1.40.1`; verify: "PINNED to …" and passes || Pass: `Pull=never`, no `AutoUpdate`; timer `disabled`/`inactive`; `deployed-tags` `v1.40.1`; verify 0 failed, "PINNED to ghcr.io/uranury/oci-platform:v1.40.1: …" |
| 8 | Pin refuses old or odd tags | `-e deploy_release_tag=v1.39.0`, then `sha-e59d3b7`, then `latest` | Each fails at "Check a pinned tag", before the VM is touched || Pass: all three fail at "Check a pinned tag" ("… can't be pinned: give a release tag (vX.Y.Z) from v1.40.0 on …"), changed=0 |
| 9 | Follow again | `--tags deploy` | Back to test 1's state; `v1.40.1` removed unless it is `latest`'s image || Pass: as test 1; `v1.40.1` untagged (the same image as `latest`). Test registry, its images and `registries.conf` removed first; root's image store empty |
| 10 | Reboot | `sudo reboot` staging-app | The API comes back on its own; the timer is active; verify passes || Pass: back in 63 s; the API active under `Notify=true`, timer active, dry run `false`, healthz 200 |
| 11 | Nothing to change | `site.yml $S` (both VMs, every check) | changed=0, verify passes || Pass: 0 failed; changed=1 on staging-app, `base`'s apt cache refresh (the cache is old after a reboot), 0 elsewhere |
| 12 | Promote workflow | Actions → Promote to production with `v1.40.1`; then again; then `v1.39.0`, `v9.9.9` | `stable` has `v1.40.1`'s digest (the summary shows it); the second run skips the copy; the last two fail at their checks and leave `stable` alone | |
| 13 | `stable` missing | Before test 12, with `-e deploy_release_follow=stable` | Fails at "Fail if the tag is not published", naming the Promote workflow || Pass, on production: run by mistake from this branch, it failed at "Fail if the tag is not published" with "…:stable is not on the registry: run the \"Promote to production\" workflow on GitHub first"; mainapp untouched |

## Found and fixed

1. **The container's image was read with an unquoted format.** `--format {{.ImageName}} {{.Image}}` reached `podman` as two arguments, so both reads failed: the one after the restart failed the deploy (the new image had started fine), and the one before it, under `failed_when: false`, left the previous image empty, so the rollback message said "rolled back to  ()". The rescue still put the old unit back. Fix: the format quoted, and the read before the deploy only tolerates "no such container".

## Production, after the merge

Promote a release (test 12 does it), then `site.yml --ask-vault-pass --tags deploy` and `--tags verify` on mainapp.

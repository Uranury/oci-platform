# Automatic deploys: staging tests

What to test for PR B (`deploy_release` follow/pin modes, Podman auto-update, the Promote workflow, `verify`), and the results. Run on staging (`-i inventory-staging/hosts.yml`), with this branch checked out on the controller. Not run yet.

## Environment

Staging from `infra/staging`, both VMs built by master's playbook, the API on a release from v1.40.0 (it sends `READY=1`). Ubuntu 24.04: Podman 4.9.3, systemd 255. Commands below run from `ansible/`; `S` is `-i inventory-staging/hosts.yml`.

**A registry staging controls, for the auto-update tests.** `latest` on GHCR can't be made to point at a broken image, so tests 4 to 6 point the API at a registry on staging-app's loopback: `docker.io/library/registry:2` as the admin on `127.0.0.1:5000`, and in `tsis1linux`'s `~/.config/containers/registries.conf` a `[[registry]]` with `location = "127.0.0.1:5000"` and `insecure = true`. Copy releases into it with `skopeo copy --all --dest-tls-verify=false docker://ghcr.io/uranury/oci-platform:<tag> docker://127.0.0.1:5000/overlift:<tag>` (or `podman push`). The broken image is `v1.39.0`: the last release without `READY=1`, so under `Notify=true` it never starts, exactly the failure auto-update rolls back on. Deploy with `-e app_image=127.0.0.1:5000/overlift -e deploy_release_check_registry=false`. Remove the registry, the file and the images afterwards, then test 9.

## Tests

| # | Test | How | Expect | Result |
|---|---|---|---|---|
| 1 | Follow, first run | `site.yml $S --tags deploy` on a unit pinned by the old role | Unit: `Image=…:latest`, `AutoUpdate=registry`, `Notify=true`, no `Pull=never`; restarted once; timer enabled and active with the drop-in's `OnCalendar=*:0/15`; `deployed-tags` gone; only `latest` stays pulled | |
| 2 | Follow, again | the same | changed=0 | |
| 3 | verify | `site.yml $S --tags verify` | "follows latest, auto-update timer on"; the dry run says `false`; unit Type is `notify` | |
| 4 | Auto-update picks up a new image | Local registry: deploy following `latest` = `v1.40.0`; push `v1.40.1` as `latest`; `systemctl --user --machine=tsis1linux@ start podman-auto-update.service` | The container runs v1.40.1's image ID; healthz 200; the journal shows the pull and one restart; verify passes | |
| 5 | Auto-update rolls back a broken image | Then push `v1.39.0` as `latest`; start the service again | The start fails after ~90 s, `latest` points at the previous image again, the API runs it, healthz 200; `podman auto-update` reports `rolled back` | |
| 6 | deploy_release rolls back a broken moving tag | `latest` still broken: `--tags deploy` (following) | The restart fails, the role puts the unit back, tags `latest` at the previous image ID, restarts it, healthz 200; the play fails with "… rolled back to …:latest (<id>), which answers /healthz" | |
| 7 | Pin | `--tags deploy -e deploy_release_tag=v1.40.1` | Unit `Image=…:v1.40.1`, `Pull=never`, no `AutoUpdate`; timer disabled and inactive; `deployed-tags` is `v1.40.1`; verify: "PINNED to …" and passes | |
| 8 | Pin refuses old or odd tags | `-e deploy_release_tag=v1.39.0`, then `sha-e59d3b7`, then `latest` | Each fails at "Check a pinned tag", before the VM is touched | |
| 9 | Follow again | `--tags deploy` | Back to test 1's state; `v1.40.1` removed unless it is `latest`'s image | |
| 10 | Reboot | `sudo reboot` staging-app | The API comes back on its own; the timer is active; verify passes | |
| 11 | Nothing to change | `site.yml $S` (both VMs, every check) | changed=0, verify passes | |
| 12 | Promote workflow | Actions → Promote to production with `v1.40.1`; then again; then `v1.39.0`, `v9.9.9` | `stable` has `v1.40.1`'s digest (the summary shows it); the second run skips the copy; the last two fail at their checks and leave `stable` alone | |
| 13 | `stable` missing | Before test 12, with `-e deploy_release_follow=stable` | Fails at "Fail if the tag is not published", naming the Promote workflow | |

## Production, after the merge

Promote a release (test 12 does it), then `site.yml --ask-vault-pass --tags deploy` and `--tags verify` on mainapp.

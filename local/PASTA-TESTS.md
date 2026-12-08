# The API on Network=pasta: lab tests

What to test for the API container's own network namespace (branch `infra/api-pasta`, stacked on `infra/native-postgres`), and the results. Run after `NATIVE-PG-TESTS.md`, on the same lab (see there), with this branch checked out on the controller.

## Tests

| # | Test | How | Expect | Result |
|---|---|---|---|---|
| 1 | Syntax and lint | `ansible-playbook site.yml restore.yml --syntax-check`; `ansible-lint site.yml restore.yml` | No errors | |
| 2 | Full `site.yml` from `fresh` | Both from `fresh`; one run as `node1` (bootstrap), `-e @~/.lab-become.yml` | 0 failed; `passt` installed on local-app; every `verify` task passes, including "the port belongs to pasta" (its message shows `pasta` or `pasta.avx2`) and the API → PostgreSQL TLS check (pasta keeps local-app's address, so `pg_hba`'s `hostssl` rule matches) | |
| 3 | Idempotence | `scripts/check-idempotence.sh -i inventory-local/hosts.yml` | changed=0 on all hosts | |
| 4 | The namespace | On local-app: `sudo ss -Htlnp sport = :8080`; `curl -s localhost:8080/healthz`; `sudo nsenter -t $(pgrep -f '^/app$') -n ss -Htln` | Host side: one listener on 127.0.0.1:8080, owned by pasta. Healthz 200 through it. Inside the container's namespace: only the API's own 127.0.0.1:8080 | |
| 5 | Metadata guard | Part of `verify` | Still refused for `tsis1linux` and the container's subuid (curl rc 7) | |
| 6 | nginx timings | A few requests through nginx, then `tail -3 /var/log/nginx/access.log` | Each proxied line ends with `rt=… uct=… urt=…` | |
| 7 | Reboot | `ansible -i inventory-local/hosts.yml all -m reboot` | The API comes back on pasta at boot (linger), healthz 200, `--tags verify` passes | |
| 8 | Switch to host and back | `site.yml --limit local-app --tags deploy -e container_network=host`, then `--tags verify -e container_network=host`; then `site.yml --limit local-app --tags podman,deploy` and `--tags verify` | The unit is rewritten and the API restarted both times (a few seconds); verify expects `app` on the port with host, `pasta` again after | |
| 9 | perf (optional) | `perf/run.sh 3` | Runs both modes and ends on pasta; note the `exercises` and `pg-query` medians and their difference here | |

## Found and fixed

## Seen, not changed

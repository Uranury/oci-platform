# perf: Network=host vs Network=pasta

Measures whether the containers' network mode changes request latency on the
lab VMs (`ansible/inventory-local`). Production runs `Network=host` without
`PublishPort` (`container_network: host`, `ansible/inventory/group_vars/all/vars.yml`);
`pasta` exists only for this comparison.

Both modes use Podman 4.9 from Ubuntu 24.04, as production does. 4.9 supports
pasta once `passt` is installed (the `podman` role adds it when
`container_network=pasta`); Podman 5 only makes it the default.

## What is measured

| test | path | what host vs pasta changes |
|---|---|---|
| `healthz` | k6 on the controller → nginx → API, `GET /healthz` | the nginx → API loopback hop (pasta splices it into the container's loopback) |
| `exercises` | the same plus API → PostgreSQL, `GET /exercises` | adds the API VM → database VM hop (pasta forwards it into the container's namespace) |
| `pg-query` | pgbench on local-app, `SELECT 1` on one open TLS connection | the database hop alone, as the API's connection pool uses it |
| `pg-connect` | pgbench, a new connection per `SELECT 1` (`-C`) | connection setup: TCP, TLS, scram |

The k6 tests use a fixed, low arrival rate (`RATE`, default 50/s), so latency
is measured on an idle system, not at saturation. pgbench runs one client in a
throwaway `postgres` container with the host's network on local-app, so the
client side is the same in both modes.

Alongside, `sample-cpu.sh` records the CPU time of the processes on the path
(pasta, postgres, the API, nginx, conmon) and of each VM, and `vmstat 1` runs
on both VMs. Nothing is installed for this: no exporters running during the
measurement.

## Running it

Needs the lab after a full `site.yml` run (admin login `alibi`, key
`~/.ssh/ansKeys`), `k6` on the controller's PATH, and internet on local-app
(pulls the `postgres` image for pgbench) and on both VMs for `passt` the first
time pasta is used.

```
perf/run.sh            # 3 rounds
RATE=50 DURATION=60s PG_SECONDS=30 perf/run.sh 5
```

Each round measures both modes in ABBA order (host, pasta / pasta, host / …),
so slow drift on the VirtualBox host doesn't favour one of them. Switching runs
`site.yml --tags podman,postgresql,deploy -e container_network=<mode>` and
checks the running containers' network mode. The script always ends on
`Network=host`, also when it fails or is interrupted.

A round takes about 2 × (2 × DURATION + 2 × PG_SECONDS + switch time), about
8 minutes with the defaults.

Results go to `perf/results/<UTC timestamp>/` (gitignored): one directory per
run (`r<round>-<mode>/`: k6 JSON, pgbench per-transaction logs and summaries,
CPU samples, vmstat), `meta.txt` (versions, settings) and `summary.md`, written
by:

```
python3 perf/compare.py perf/results/<timestamp>
```

## Reading the results

`summary.md` gives, per test and mode, the median of the rounds' p50/p95/p99
with the range across rounds, and the difference pasta − host.

- A difference smaller than the range between rounds of the same mode is noise.
  The lab's three VMs share one host, and k6 competes with them for CPU.
- pasta's cost is per packet in user space: expect tens of microseconds per hop,
  visible in `pg-query` before it is visible in `exercises`, where it is a small
  part of a millisecond-sized request.
- CPU: pasta does in user space what the kernel does for host networking, so look
  at pasta's own CPU seconds and the VM busy share, not only at latency.
- `pg-*` are closed loops: the faster mode completes more transactions in the
  same time (`n` in the table).
- The numbers describe the lab (VirtualBox, x86_64, 1 vCPU/1 GB), not
  production (OCI A1, aarch64). The direction and the order of magnitude carry
  over; the exact values don't.
- Pasta keeps the client's source address for forwarded connections, so
  pg_hba's `hostssl appdb appuser <app IP>/32` still applies: the `exercises`
  and `pg-*` tests only pass if that holds.

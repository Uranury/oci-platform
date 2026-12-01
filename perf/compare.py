#!/usr/bin/env python3
"""Summarise a perf/run.sh results directory: host vs pasta.

    python3 perf/compare.py perf/results/<timestamp>

For every test the latency percentiles of each run, then the median across
rounds per mode, the spread between rounds (min-max of the run medians) and
the difference pasta - host. A difference smaller than the spread between
rounds of the same mode is noise, not a result.
"""
import json
import re
import statistics
import sys
from pathlib import Path

MODES = ("host", "pasta")
K6_TESTS = ("healthz", "exercises")
PG_TESTS = ("pg-query", "pg-connect")
STATS = ("p50", "p95", "p99")
CPU_PROCS = ("pasta", "pasta.avx2", "passt", "postgres", "app", "nginx", "conmon")


def percentile(sorted_values, q):
    """Nearest-rank percentile of an already sorted list."""
    if not sorted_values:
        return float("nan")
    k = max(0, min(len(sorted_values) - 1, round(q / 100 * len(sorted_values) + 0.5) - 1))
    return sorted_values[k]


def k6_stats(path):
    # "measured" (k6/lib.js): the scenario's own requests, without setup().
    m = json.loads(path.read_text())["measured"]
    d = m["http_req_duration"]
    return {"p50": d["med"], "p95": d["p(95)"], "p99": d["p(99)"], "n": int(m["http_reqs"])}


def pgbench_stats(path):
    # Per-transaction log: client_id transaction_no time_us script_no epoch epoch_us
    # time_us isn't usable: pgbench logs many fast transactions as 0 and, with
    # -C, leaves out the reconnect. One client in a closed loop, so the gap
    # between consecutive completions (epoch, epoch_us) is the time per
    # transaction, reconnect included; the first transaction has no gap.
    done = [int(f[4]) * 1_000_000 + int(f[5])
            for f in (line.split() for line in path.read_text().splitlines()) if f]
    lat = sorted((b - a) / 1000 for a, b in zip(done, done[1:]))
    return {"p50": percentile(lat, 50), "p95": percentile(lat, 95),
            "p99": percentile(lat, 99), "n": len(lat)}


def cpu_sample(path):
    out = {}
    for line in path.read_text().splitlines():
        name, value = line.split()
        out[name] = int(value)
    return out


def cpu_used(run_dir, vm):
    """CPU seconds per process name during the run, and the VM's busy share."""
    before = cpu_sample(run_dir / f"cpu-{vm}-before.txt")
    after = cpu_sample(run_dir / f"cpu-{vm}-after.txt")
    tck = after["CLK_TCK"]
    used = {p: (after.get(p, 0) - before.get(p, 0)) / tck for p in CPU_PROCS if p in after}
    total = after["VM_TOTAL"] - before["VM_TOTAL"]
    used["VM busy %"] = 100 * (after["VM_BUSY"] - before["VM_BUSY"]) / total if total else float("nan")
    return used


def main(results):
    runs = {}  # (test, mode) -> list of stats per round
    cpu = {}   # (vm, mode) -> list of {proc: seconds}
    for run_dir in sorted(p for p in results.iterdir() if p.is_dir()):
        m = re.fullmatch(r"r(\d+)-(host|pasta)", run_dir.name)
        if not m:
            continue
        mode = m.group(2)
        for t in K6_TESTS:
            f = run_dir / f"{t}.json"
            if f.exists():
                runs.setdefault((t, mode), []).append(k6_stats(f))
        for t in PG_TESTS:
            f = run_dir / f"{t}.log"
            if f.exists() and f.stat().st_size:
                runs.setdefault((t, mode), []).append(pgbench_stats(f))
        for vm in ("app", "db"):
            if (run_dir / f"cpu-{vm}-after.txt").exists():
                cpu.setdefault((vm, mode), []).append(cpu_used(run_dir, vm))

    meta = results / "meta.txt"
    print(f"# Network=host vs Network=pasta: {results.name}\n")
    if meta.exists():
        print("```\n" + meta.read_text().strip() + "\n```\n")
    print("Latency in ms. Per mode: median of the rounds' values, [min-max across rounds]. "
          "Δ = pasta - host of the medians; treat it as noise when it is smaller than the ranges.\n")
    print("| test | stat | host | pasta | Δ ms | Δ % |")
    print("|---|---|---|---|---|---|")
    for t in K6_TESTS + PG_TESTS:
        if (t, "host") not in runs or (t, "pasta") not in runs:
            continue
        for s in STATS:
            cells = []
            med = {}
            for mode in MODES:
                vals = [r[s] for r in runs[(t, mode)]]
                med[mode] = statistics.median(vals)
                cells.append(f"{med[mode]:.3f} [{min(vals):.3f}-{max(vals):.3f}]")
            delta = med["pasta"] - med["host"]
            pct = 100 * delta / med["host"] if med["host"] else float("nan")
            print(f"| {t} | {s} | {cells[0]} | {cells[1]} | {delta:+.3f} | {pct:+.1f}% |")
        counts = {mode: statistics.median(r["n"] for r in runs[(t, mode)]) for mode in MODES}
        print(f"| {t} | n (median) | {counts['host']:.0f} | {counts['pasta']:.0f} | | |")

    if cpu:
        print("\nCPU seconds used during a run (median of rounds), per process name on each VM.\n")
        print("| VM | process | host | pasta |")
        print("|---|---|---|---|")
        for vm in ("app", "db"):
            procs = sorted({p for mode in MODES for r in cpu.get((vm, mode), []) for p in r})
            for p in procs:
                cells = []
                for mode in MODES:
                    vals = [r[p] for r in cpu.get((vm, mode), []) if p in r]
                    cells.append(f"{statistics.median(vals):.2f}" if vals else "-")
                print(f"| {vm} | {p} | {cells[0]} | {cells[1]} |")
        print("\npg-query/pg-connect are closed loops (one client, as fast as it can): "
              "the faster mode also does more transactions in the same time, see n.")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(Path(sys.argv[1]))

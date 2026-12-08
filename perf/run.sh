#!/usr/bin/env bash
# Latency comparison of the API container's network mode on the lab VMs:
# Network=pasta (the default, container_network) vs Network=host. PostgreSQL
# is Ubuntu's package, the same in both. See perf/README.md.
#
#   perf/run.sh [rounds]                  default 3 rounds
#   RATE=50 DURATION=60s PG_SECONDS=30 perf/run.sh 5
#
# Each round measures both modes, in ABBA order (host,pasta / pasta,host / ...)
# so slow drift on the VirtualBox host doesn't favour one mode. Every run:
#   healthz    k6, controller -> nginx -> API              (loopback hop)
#   exercises  k6, controller -> nginx -> API -> database  (+ database hop)
#   pg-query   pgbench on local-app in the API's mode, SELECT 1 on one open
#              TLS connection
#   pg-connect the same, a new connection per SELECT 1 (-C)
# plus CPU samples (sample-cpu.sh) and vmstat on both VMs. The lab is left
# on the inventory's container_network at the end, also when a run fails.
set -euo pipefail
cd "$(dirname "$0")"
PERF_DIR=$PWD
ANSIBLE_DIR=$PERF_DIR/../ansible
INV=$ANSIBLE_DIR/inventory-local/hosts.yml

ROUNDS=${1:-3}
RATE=${RATE:-50}
DURATION=${DURATION:-60s}
PG_SECONDS=${PG_SECONDS:-30}
WARMUP=${WARMUP:-10s}
SSH_KEY=${SSH_KEY:-$HOME/.ssh/ansKeys}
ADMIN=${ADMIN:-alibi}

command -v k6 >/dev/null || { echo "k6 is not on PATH" >&2; exit 1; }

# Addresses, image and the lab's throwaway db password from the inventory.
inv() { ansible-inventory -i "$INV" --host "$1" | python3 -c "import json,sys; print(json.load(sys.stdin)['$2'])"; }
APP_IP=$(inv local-app ansible_host)
DB_IP=$(inv local-db ansible_host)
DB_PASSWORD=$(inv local-app db_password)
DEFAULT_MODE=$(inv local-app container_network)
PG_IMAGE=docker.io/library/postgres:16.16-bookworm
[[ $DB_PASSWORD != *'{{'* ]] || { echo "db_password is templated (vault?): lab inventory only" >&2; exit 1; }

ssh_to() { local host=$1; shift; ssh -o BatchMode=yes -i "$SSH_KEY" "$ADMIN@$host" "$@"; }

OUT=$PERF_DIR/results/$(date -u +%Y%m%dT%H%M%SZ)
mkdir -p "$OUT"
echo "results: $OUT"

container_mode() {  # <host> <account> <container>: its network mode
    # cd /: podman exits if it can't enter the admin's home (0750) as <account>.
    ssh_to "$1" "cd / && sudo runuser -u $2 -- env XDG_RUNTIME_DIR=/run/user/\$(id -u $2) \
        podman inspect $3 --format '{{.HostConfig.NetworkMode}}'"
}

switch_to() {
    local mode=$1
    echo "== switching the API to Network=$mode"
    (cd "$ANSIBLE_DIR" && ansible-playbook site.yml -i "$INV" --limit local-app \
        --tags podman,deploy -e container_network="$mode") > "$OUT/switch-$mode-$(date +%s).log" 2>&1 \
        || { echo "switch to $mode failed: see $OUT/switch-$mode-*.log" >&2; return 1; }
    # The play waits for /healthz itself; double-check what is running.
    local app_mode
    app_mode=$(container_mode "$APP_IP" tsis1linux tsis1linux)
    [[ $app_mode == "$mode" ]] || { echo "want $mode, the API runs $app_mode" >&2; return 1; }
}

restore_default() {
    switch_to "$DEFAULT_MODE" >/dev/null || echo "WARNING: could not switch back to Network=$DEFAULT_MODE" >&2
}
finish() {
    local rc=$?
    (( rc == 0 )) && return
    echo "failed or interrupted (exit $rc): switching back to Network=$DEFAULT_MODE" >&2
    restore_default
}
trap finish EXIT
trap 'exit 130' INT TERM

# pgbench runs on local-app in a throwaway container in the mode being
# measured, so its path to the database is the API's: through pasta, or the
# VM's own stack.
ssh_to "$APP_IP" "podman image exists $PG_IMAGE || podman pull -q $PG_IMAGE >/dev/null"
pgbench_run() {  # <name> <dir> <mode> [extra pgbench args]
    local name=$1 dir=$2 mode=$3; shift 3
    ssh_to "$APP_IP" "set -e; read -r PGPASSWORD; export PGPASSWORD
        w=\$(mktemp -d); trap 'rm -rf \$w' EXIT
        cat > \$w/select1.sql
        podman run --rm --network=$mode -e PGPASSWORD -e PGSSLMODE=require \
            -v \$w:/w $PG_IMAGE \
            pgbench -n -h $DB_IP -U appuser -d appdb -c 1 -j 1 -T $PG_SECONDS $* \
                -f /w/select1.sql -l --log-prefix=/w/log > \$w/summary.txt
        cat \$w/summary.txt >&2; cat \$w/log.*" \
        < <(printf '%s\n' "$DB_PASSWORD"; cat pgbench/select1.sql) \
        > "$dir/$name.log" 2> "$dir/$name.txt"
}

sample() {  # <dir> <before|after>
    ssh_to "$APP_IP" "sudo bash -s" < sample-cpu.sh > "$1/cpu-app-$2.txt"
    ssh_to "$DB_IP" "sudo bash -s" < sample-cpu.sh > "$1/cpu-db-$2.txt"
}

measure() {  # <mode> <round>
    local mode=$1 round=$2 dir="$OUT/r$2-$1"
    mkdir -p "$dir"
    echo "== round $round, Network=$mode"
    # Warm up connections, caches and the API's database pool; not recorded.
    # The API was just restarted, so a few failures here are expected.
    RATE=$RATE DURATION=$WARMUP k6 run -q k6/exercises.js > /dev/null || true
    local secs=$(( ${DURATION%s} * 2 + PG_SECONDS * 2 + 30 ))
    ssh_to "$APP_IP" "vmstat -n 1 $secs" > "$dir/vmstat-app.txt" 2>&1 & local v1=$!
    ssh_to "$DB_IP" "vmstat -n 1 $secs" > "$dir/vmstat-db.txt" 2>&1 & local v2=$!
    sample "$dir" before
    for s in healthz exercises; do
        printf '   %-10s ' "$s"
        RATE=$RATE DURATION=$DURATION OUT="$dir/$s.json" k6 run -q k6/$s.js
    done
    printf '   %-10s ' pg-query;   pgbench_run pg-query "$dir" "$mode";      grep -h 'latency average' "$dir/pg-query.txt"
    printf '   %-10s ' pg-connect; pgbench_run pg-connect "$dir" "$mode" -C; grep -h 'latency average' "$dir/pg-connect.txt"
    sample "$dir" after
    kill "$v1" "$v2" 2>/dev/null || true; wait "$v1" "$v2" 2>/dev/null || true
}

{
    echo "date: $(date -u +%FT%TZ)"
    echo "rounds: $ROUNDS  rate: $RATE/s  duration: $DURATION  pgbench: ${PG_SECONDS}s"
    echo "k6: $(k6 version | head -1)"
    echo "release: $(git -C "$PERF_DIR" describe --tags --abbrev=0 --match 'v*')"
    echo "podman app: $(ssh_to "$APP_IP" podman --version)"
    echo "postgresql db: $(ssh_to "$DB_IP" psql --version)"
    echo "passt: $(ssh_to "$APP_IP" "dpkg-query -W -f='\${Version}' passt 2>/dev/null || echo none")"
    echo "nproc app/db: $(ssh_to "$APP_IP" nproc)/$(ssh_to "$DB_IP" nproc)"
} > "$OUT/meta.txt"
cat "$OUT/meta.txt"

for (( r = 1; r <= ROUNDS; r++ )); do
    if (( r % 2 )); then order=(host pasta); else order=(pasta host); fi
    for mode in "${order[@]}"; do
        switch_to "$mode"
        measure "$mode" "$r"
    done
done

restore_default
echo "== back on Network=$DEFAULT_MODE"
python3 "$PERF_DIR/compare.py" "$OUT" | tee "$OUT/summary.md"

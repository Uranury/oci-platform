#!/usr/bin/env bash
# Runs on a lab VM as root (perf/run.sh: ssh ... sudo bash -s < sample-cpu.sh).
# Prints CPU time used so far, in clock ticks (utime + stime, /proc/<pid>/stat
# fields 14-15), summed per process name for the processes on the request
# path, plus the whole VM's busy ticks. run.sh takes one sample before and one
# after a run; the difference is what the run cost.
set -euo pipefail
for d in /proc/[0-9]*; do
    read -r stat < "$d/stat" 2>/dev/null || continue
    comm=${stat#*(}; comm=${comm%)*}
    set -- ${stat##*) }        # $1 is field 3 (state), so utime/stime are $12/$13
    echo "$comm $(( ${12} + ${13} ))"
done | awk '$1 ~ /^(pasta|pasta\.avx2|passt|postgres|app|nginx|conmon|slirp4netns|rootlessport)$/ { t[$1] += $2 }
            END { for (c in t) print c, t[c] }'
# /proc/stat: user nice system idle iowait irq softirq steal
read -r _ user nice system idle iowait irq softirq steal _ < /proc/stat
echo "VM_BUSY $(( user + nice + system + irq + softirq + steal ))"
echo "VM_TOTAL $(( user + nice + system + idle + iowait + irq + softirq + steal ))"
echo "CLK_TCK $(getconf CLK_TCK)"

#!/usr/bin/env bash
# Log per-GPU power (all GPUs) every INTERVAL_MS while a process pattern is alive.
# CodeCarbon's machine-level GPU energy sums every card, including idle draw of GPUs the
# benchmark does not use; this lets the benchmark GPU be integrated on its own.
# Usage: scripts/log_gpu_power.sh OUT_CSV WATCH [INTERVAL_MS]   (WATCH: pgrep -f pattern, or ^PID$)
set -u
export LC_ALL=C
out=$1; pattern=$2; interval=${3:-5000}
[ -f "$out" ] || echo "epoch,gpu_index,power_w,util_pct" > "$out"
alive() { if [[ $pattern =~ ^\^([0-9]+)\$$ ]]; then kill -0 "${BASH_REMATCH[1]}" 2>/dev/null; else pgrep -f "$pattern" >/dev/null; fi; }
while alive; do
  t=$(date +%s.%N)
  nvidia-smi --query-gpu=index,power.draw,utilization.gpu --format=csv,noheader,nounits \
    | awk -v t="$t" -F', *' '{printf "%.3f,%s,%s,%s\n", t, $1, $2, $3}' >> "$out" \
    || echo "$(date +%s),NVIDIA_SMI_ERROR,," >> "$out"
  sleep "$(awk -v ms="$interval" 'BEGIN{print ms/1000}')"
done

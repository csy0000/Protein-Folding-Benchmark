#!/usr/bin/env bash
# Log Intel RAPL package/DRAM energy (machine level) while a process pattern is alive.
# Usage: scripts/log_rapl.sh OUT_CSV WATCH [INTERVAL_S]   (WATCH: pgrep -f pattern, or ^PID$)
# CodeCarbon's RAM figure is a fixed estimate even when RAPL is readable; this records the
# measured DRAM domain alongside it. Counters wrap at max_energy_range_uj; deltas handle it.
set -u
export LC_ALL=C
out=$1; pattern=$2; interval=${3:-5}
doms=(/sys/class/powercap/intel-rapl:0 /sys/class/powercap/intel-rapl:0:0)
[ -f "$out" ] || echo "timestamp,epoch,pkg_energy_uj,dram_energy_uj,pkg_w,dram_w" > "$out"
read_e() { cat "$1/energy_uj"; }
pmax=$(cat "${doms[0]}/max_energy_range_uj"); dmax=$(cat "${doms[1]}/max_energy_range_uj")
p0=$(read_e "${doms[0]}"); d0=$(read_e "${doms[1]}"); t0=$(date +%s.%N)
alive() { if [[ $pattern =~ ^\^([0-9]+)\$$ ]]; then kill -0 "${BASH_REMATCH[1]}" 2>/dev/null; else pgrep -f "$pattern" >/dev/null; fi; }
while alive; do
  sleep "$interval"
  p=$(read_e "${doms[0]}"); d=$(read_e "${doms[1]}"); t=$(date +%s.%N)
  python3 - "$p0" "$p" "$pmax" "$d0" "$d" "$dmax" "$t0" "$t" >> "$out" <<'PY'
import sys,datetime
p0,p,pm,d0,d,dm=map(int,sys.argv[1:7]); t0,t=map(float,sys.argv[7:9])
dp=(p-p0)%pm; dd=(d-d0)%dm; dt=t-t0
print(f"{datetime.datetime.fromtimestamp(t).isoformat(timespec='seconds')},{t:.3f},{p},{d},{dp/1e6/dt:.2f},{dd/1e6/dt:.2f}")
PY
  p0=$p; d0=$d; t0=$t
done

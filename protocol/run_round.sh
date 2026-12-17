#!/usr/bin/env bash
# One complete round (= one replicate) of the protocol: step 1 -> step 2 -> step 3 -> summary,
# strictly serial on one GPU, with the RAPL/per-GPU power cross-check logs running throughout.
#   nohup setsid bash protocol/run_round.sh rep1 > results/protocol_v1_rep1.log 2>&1 < /dev/null &
# Stops at the first failed step; status in $PROTOCOL_ROOT/<rep>/status.
source "$(dirname "$0")/lib.sh"; load_protocol
rep="${1:?usage: $0 <rep>}"
root="${PROTOCOL_ROOT}/${rep}"
mkdir -p "$root"
STATUS_FILE="${root}/status"
preflight || { status "ABORTED: preflight"; exit 1; }
cp protocol/config.env "${root}/config.env"
git rev-parse HEAD > "${root}/git_commit.txt" 2>/dev/null
git status --porcelain -- protocol scripts runners > "${root}/git_uncommitted.txt" 2>/dev/null

bash scripts/log_rapl.sh "${root}/rapl.csv" "^$$\$" 5 &        rapl_pid=$!
bash scripts/log_gpu_power.sh "${root}/gpu_power.csv" "^$$\$" 5000 & gpu_pid=$!
trap "kill ${rapl_pid} ${gpu_pid} 2>/dev/null" EXIT

run_step() {
  local name="$1"; shift
  status "${rep}: ${name} running"
  local start; start="$(date +%s)"
  "$@" || { status "ABORTED: ${rep} ${name} failed"; exit 1; }
  echo "${name},${start},$(date +%s)" >> "${root}/step_times.csv"
}
run_step 01_msa_mmseqs2 bash protocol/01_msa_mmseqs2.sh "$rep"
run_step 02_msa_af2     bash protocol/02_msa_af2.sh "$rep"
run_step 03_inference   bash protocol/03_inference.sh "$rep"
grep -q "ALL REPS COMPLETE" "${root}/03_inference/status" || { status "ABORTED: ${rep} 03_inference incomplete"; exit 1; }
run_step 04_summary     conda run -n folding-benchmark python protocol/04_summarize.py "$root"
status "${rep}: COMPLETE"

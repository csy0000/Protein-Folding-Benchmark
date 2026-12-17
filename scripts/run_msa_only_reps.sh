#!/usr/bin/env bash
# Re-measure the shared ColabFold/MMseqs2 MSA build only (no inference) for extra replicates.
#
# Why: from 2026-08 to 2026-10 the same MSA search (same mmseqs/ColabFold builds, same
# databases, byte-identical A3M output) became ~1.7x slower on this machine, while every
# model's inference stayed within ~1-2%. MSA-build cost is re-measured here under one
# fixed environment; inference cost comes from the full replicates.
#
#   REPS="rep5 rep6" nohup bash scripts/run_msa_only_reps.sh > results/run_msa_only_reps.log 2>&1 &
#
# Targets: the 45 used by the full replicates (taken from SOURCE_RUN's manifest_used.csv),
# in manifest order. Each target runs exactly runners/run_colabfold.sh's msa_build stage:
# same env (colabfold, CodeCarbon 3.2.7), same run_command_with_codecarbon.py wrapper,
# same colabfold_search arguments, same wall-clock timing.

set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

REPS="${REPS:-rep5 rep6}"
GPU="${GPU:-1}"
MANIFEST="${MANIFEST:-data/casp15_casp16_target_manifest_prefiltered_use.csv}"
SOURCE_RUN="${SOURCE_RUN:-results/20261211_135505_casp15_casp16_unique_lt1000_all_default_colabfold_rep4}"
COLABFOLD_DB="${COLABFOLD_DB:-/data/chen/protein_folding_databases/colabfold}"
COLABFOLD_MMSEQS="${COLABFOLD_MMSEQS:-/data/chen/software/mmseqs/bin/mmseqs}"
UTIL_IDLE_MAX="${UTIL_IDLE_MAX:-5}"
MONITOR_SECONDS="${MONITOR_SECONDS:-60}"
MONITOR_LOG="${MONITOR_LOG:-results/run_msa_only_reps.machine_load.csv}"
EXPECTED_CODECARBON="${EXPECTED_CODECARBON:-3.2.7}"   # what the full replicates recorded
STATUS_FILE="${STATUS_FILE:-results/run_msa_only_reps.status}"

# Reuse log() and the whole-machine load monitor from the full-replicate driver.
eval "$(sed -n '/^log()/p;/^monitor_machine_load()/,/^}/p' scripts/run_two_more_reps.sh)"
status() { echo "$*" > "$STATUS_FILE"; log "STATUS: $*"; }

# CodeCarbon reads CPU and DRAM energy from Intel RAPL. The counters are root-only by default
# and their permissions reset at every reboot; unreadable, CodeCarbon silently falls back to a
# constant TDP/2 CPU estimate (82.5 W here instead of ~16 W measured) and a fixed RAM estimate.
require_rapl_readable() {
  local f
  for f in /sys/class/powercap/intel-rapl:*/energy_uj; do
    if ! cat "$f" >/dev/null 2>&1; then
      log "ABORT: ${f} is not readable, so CPU/RAM energy would be estimated, not measured."
      log "       Fix (needs root, resets at reboot): sudo chmod o+r /sys/class/powercap/intel-rapl:*/energy_uj"
      return 1
    fi
  done
}

source "$(conda info --base)/etc/profile.d/conda.sh"
conda activate colabfold   # as runners/run_colabfold.sh: CodeCarbon must match the replicates
export CUDA_DEVICE_ORDER=PCI_BUS_ID CUDA_VISIBLE_DEVICES="$GPU"

# Provenance: the environment this MSA cost was measured in.
log "kernel=$(uname -r) driver=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1)" \
    "microcode=$(grep -m1 microcode /proc/cpuinfo | awk '{print $3}')" \
    "codecarbon=$(python -c 'import codecarbon; print(codecarbon.__version__)')"
nvidia-smi --query-gpu=index,name,pci.bus_id,utilization.gpu,power.draw --format=csv,noheader

require_rapl_readable || { status "ABORTED: RAPL energy counters unreadable"; exit 1; }

monitor_machine_load &
monitor_pid=$!
# Measured DRAM (CodeCarbon's RAM is a fixed 70 W estimate) and per-GPU power (CodeCarbon's
# GPU figure sums all three cards). Both stop when this script's PID disappears.
RAPL_LOG="${RAPL_LOG:-results/run_msa_only_reps.rapl.csv}"
GPU_POWER_LOG="${GPU_POWER_LOG:-results/run_msa_only_reps.gpu_power.csv}"
bash scripts/log_rapl.sh "${RAPL_LOG}" "^$$\$" 5 &
rapl_pid=$!
bash scripts/log_gpu_power.sh "${GPU_POWER_LOG}" "^$$\$" 5000 &
gpu_log_pid=$!
trap "kill ${monitor_pid} ${rapl_pid} ${gpu_log_pid} 2>/dev/null" EXIT

for rep in $REPS; do
  ts="$(date +%Y%m%d_%H%M%S)"
  out="results/${ts}_colabfold_msa_only_${rep}"
  mkdir -p "$out"
  python - "$MANIFEST" "$SOURCE_RUN/manifest_used.csv" "$out/targets.csv" <<'PY'
import csv, sys
manifest, used, dest = sys.argv[1:]
keep = {r["target_id"] for r in csv.DictReader(open(used))}
rows = [r for r in csv.DictReader(open(manifest)) if r["target_id"] in keep]
assert len(rows) == len(keep), (len(rows), len(keep))
with open(dest, "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=list(rows[0])); w.writeheader(); w.writerows(rows)
print(f"{len(rows)} targets -> {dest}")
PY
  status "${rep}: MSA build only (kernel $(uname -r)) -> ${out}"
  failed=0
  while IFS=, read -r target_id sequence; do
    tdir="${out}/predictions/${target_id}/colabfold"
    mkdir -p "$tdir" "${out}/sequences" "${out}/logs"
    fasta="${out}/sequences/${target_id}.fasta"
    cp "${SOURCE_RUN}/sequences/${target_id}.fasta" "$fasta" || { log "${rep}: no FASTA for ${target_id} in ${SOURCE_RUN}"; exit 1; }
    log "${rep}: ${target_id}"
    # --- identical to runners/run_colabfold.sh msa_build stage ---
    msa_start_epoch="$(date +%s)"
    python scripts/run_command_with_codecarbon.py \
      --metadata-json "${tdir}/msa_build_carbon.json" \
      --carbon-dir "${tdir}/carbon" \
      --label "colabfold_msa_build" \
      -- \
      colabfold_search \
      --mmseqs "$COLABFOLD_MMSEQS" \
      --gpu 1 \
      --threads 64 \
      "$fasta" \
      "$COLABFOLD_DB" \
      "${tdir}/tmp_colabfold_msa_search" > "${out}/logs/${target_id}_colabfold_msa.log" 2>&1
    rc=$?
    msa_end_epoch="$(date +%s)"
    # ---
    a3m="$(find "${tdir}/tmp_colabfold_msa_search" -maxdepth 1 -name '*.a3m' | head -1)"
    echo "${target_id},${rc},$(( msa_end_epoch - msa_start_epoch )),${a3m}" >> "${out}/msa_runtimes.csv"
    if (( rc != 0 )) || [[ -z "$a3m" ]]; then failed=$(( failed + 1 )); log "${rep}: ${target_id} FAILED rc=${rc}"; fi
    # The energy figures are only comparable with the replicates' if CodeCarbon matches.
    cc_version="$(python -c "import csv,glob,sys; print(list(csv.DictReader(open(glob.glob(sys.argv[1])[0])))[-1]['codecarbon_version'])" \
      "${tdir}/carbon/*msa_build*emissions.csv" 2>/dev/null)"
    if [[ "$cc_version" != "$EXPECTED_CODECARBON" ]]; then
      status "ABORTED: ${rep} ${target_id} measured with CodeCarbon '${cc_version}', expected ${EXPECTED_CODECARBON}"
      exit 1
    fi
  done < <(python -c "import csv,sys; [print(r['target_id']+','+''.join(r['sequence'].split()).upper()) for r in csv.DictReader(open(sys.argv[1]))]" "$out/targets.csv")
  log "${rep}: MSA builds done, failed=${failed}"
  if (( failed > 0 )); then
    status "ABORTED: ${rep} had ${failed} failed MSA builds; see ${out}/logs"
    exit 1
  fi
done
status "ALL MSA-ONLY REPS COMPLETE: ${REPS}"

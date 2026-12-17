#!/usr/bin/env bash
# Run the full 8-model CASP15/CASP16 benchmark two more times (rep2, rep3) to reach
# 3 total repeats for performance / time / CO2 statistics.
#
# Self-gating: waits (hourly) until ALL GPUs are idle AND the NVIDIA driver is healthy
# (nvidia-smi / NVML must work), then runs each rep end-to-end pinned to physical GPU 1.
# Designed to be launched detached (nohup ... &) so it survives a session drop.
#
#   nohup bash scripts/run_two_more_reps.sh > results/run_two_more_reps.log 2>&1 &
#
# Every rep = 3 backend-group prediction sub-runs -> combine -> references -> score,
# producing results/<TS>_combine-8models-gpu_<rep>/.
#
# The msa-free and colabfold groups rebuild their MSAs every rep. AF2 does NOT: it
# reuses the features.pkl from the rep1 AF2 run (AF2_REUSE_FEATURES_ROOT), which cuts
# ~20 h/rep of CPU jackhmmer search. Consequence for reporting: AF2's MSA cost stays
# n=1 (measured once, in rep1); only AF2 *inference* gets a per-rep measurement.

set -uo pipefail   # NOT -e: a single model/target failure must not abort the whole job.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

REPS="${REPS:-rep2 rep3}"
# Physical GPU to pin (CUDA_VISIBLE_DEVICES). NOT 0: GPU 0 (0000:19:00.0) hangs under
# sustained load -- it killed rep2 twice on 2026-07-31 (once from a fresh boot) and again
# on 2026-08-01. A hung GPU 0 poisons CUDA init process-wide and only a reboot recovers it,
# so keep it idle.
GPU="${GPU:-1}"

# The 45-target benchmark set. The msa-free group's own default is the 71-row manifest
# (63 targets <=999 aa), whose extra 18 targets the combine step discards -- so pin all
# three groups to the same _use.csv list.
MANIFEST_USE="${MANIFEST_USE:-data/casp15_casp16_target_manifest_prefiltered_use.csv}"

# AF2 MSA reuse: predictions/ root of a completed AF2 run holding per-target
# <target>/af2/af2_features/features.pkl. Read-only. Set to "" to force a full
# ~20 h/rep database search instead.
AF2_REUSE_FEATURES_ROOT="${AF2_REUSE_FEATURES_ROOT-${REPO_ROOT}/results/20260604_134750_casp15_casp16_unique_lt1000_all_default-af2/predictions}"
# Shared ColabFold MSA reuse, per rep: "rep7:results/<TS>_colabfold_msa_only_rep5 ...".
# A listed rep feeds colabfold (and through it boltz2/openfold/protenix) the A3Ms of that
# MSA-only run instead of searching, and is charged that run's CodeCarbon msa_build cost.
# Unlisted reps search as before (~10 h).
COLABFOLD_MSA_FROM="${COLABFOLD_MSA_FROM:-}"
# Precomputed AF2 features (protocol/03_msa_af2.sh layout: <root>/<target>/af2/{af2_features,
# precomputed_cost.json, carbon/}). With both roots set, af2 loads the features and is charged
# their recorded msa_features cost; a target without features is an error, not a new search.
AF2_REUSE_FEATURES_COST_ROOT="${AF2_REUSE_FEATURES_COST_ROOT:-}"
# Where run directories are written (default: results/).
RESULTS_ROOT="${RESULTS_ROOT:-results}"
# 1 = after scoring, also run af2_mmseqs2 on the rep's shared MSA and build a 9-model folder.
RUN_AF2_MMSEQS2="${RUN_AF2_MMSEQS2:-0}"
# Every env that hosts a CodeCarbon tracker must carry this version, or the run refuses to
# start: mixing 2.2.2 and 3.2.7 changed CPU/RAM estimates by ~40-60% (README, "How energy
# is measured"). Empty = no check.
EXPECTED_CODECARBON="${EXPECTED_CODECARBON:-3.2.7}"
CODECARBON_ENVS="${CODECARBON_ENVS:-folding-benchmark af2 colabfold}"
RAPL_LOG="${RAPL_LOG:-results/run_two_more_reps.rapl.csv}"
GPU_POWER_LOG="${GPU_POWER_LOG:-results/run_two_more_reps.gpu_power.csv}"
POLL_SECONDS="${POLL_SECONDS:-3600}"    # hourly idle checks
MAX_WAIT_HOURS="${MAX_WAIT_HOURS:-72}"  # give up waiting after this many hours
UTIL_IDLE_MAX="${UTIL_IDLE_MAX:-5}"     # %; GPU counts as idle at or below this
STATUS_FILE="${STATUS_FILE:-results/run_two_more_reps.status}"
CONDA_SH="${CONDA_SH:-$(conda info --base 2>/dev/null)/etc/profile.d/conda.sh}"

log()    { echo "[$(date -Iseconds)] $*"; }
status() { echo "$*" > "$STATUS_FILE"; log "STATUS: $*"; }

# ---------------------------------------------------------------------------
# GPU idle gate (driver-mismatch aware)
# ---------------------------------------------------------------------------
# Echoes exactly one of: DRIVER_ERROR | BUSY | IDLE
gpu_state() {
  local util_out apps_out
  util_out="$(nvidia-smi --query-gpu=index,utilization.gpu --format=csv,noheader,nounits 2>&1)"
  # A driver-wide failure is fatal; a single dead card is not. When one GPU has hung
  # ("Unable to determine the device handle for GPUn"), nvidia-smi still reports the
  # healthy ones and exits 0 -- gate on those rather than blocking forever.
  if grep -qiE 'Failed to initialize NVML|driver/library version mismatch|couldn.t communicate' <<<"$util_out"; then
    echo "DRIVER_ERROR"; return
  fi
  # NOTE: stderr only. gpu_state's stdout IS its return value (captured by $(...)),
  # so anything logged to stdout here corrupts the state string.
  if grep -qiE 'Unable to determine the device handle' <<<"$util_out"; then
    log "WARN: at least one GPU is unreadable (hung/failed); gating on the remaining GPUs only." >&2
  fi
  # The GPU we intend to pin to must itself be readable.
  if ! grep -qE "^[[:space:]]*${GPU}[[:space:]]*," <<<"$util_out"; then
    echo "DRIVER_ERROR"; return
  fi
  # Any CUDA compute (C-type) process => busy. Graphics (Xorg) is not listed here.
  apps_out="$(nvidia-smi --query-compute-apps=pid --format=csv,noheader 2>/dev/null)"
  if [[ -n "$(tr -d '[:space:]' <<<"$apps_out")" ]]; then
    echo "BUSY"; return
  fi
  # Every readable GPU must be at/below the idle utilization threshold.
  local busy=0 readable=0
  while IFS=',' read -r idx util; do
    util="$(tr -d '[:space:]' <<<"$util")"
    [[ "$util" =~ ^[0-9]+$ ]] || continue
    readable=$(( readable + 1 ))
    if (( util > UTIL_IDLE_MAX )); then busy=1; fi
  done <<<"$util_out"
  (( readable == 0 )) && { echo "DRIVER_ERROR"; return; }
  [[ "$busy" -eq 0 ]] && echo "IDLE" || echo "BUSY"
}

wait_for_idle() {
  local waited=0 max_seconds=$(( MAX_WAIT_HOURS * 3600 ))
  status "waiting for all GPUs idle + healthy driver (polling every ${POLL_SECONDS}s)"
  while true; do
    local st1 st2
    st1="$(gpu_state)"
    if [[ "$st1" == "IDLE" ]]; then
      sleep 10
      st2="$(gpu_state)"          # confirm across two samples
      if [[ "$st2" == "IDLE" ]]; then
        status "GPUs idle + driver healthy -> proceeding"
        return 0
      fi
    fi
    if [[ "$st1" == "DRIVER_ERROR" ]]; then
      log "GATE: nvidia-smi/NVML unhealthy (driver-library mismatch?) - NOT launching. Needs a driver reload/reboot."
    else
      log "GATE: GPUs $st1 - continuing to wait."
    fi
    if (( waited >= max_seconds )); then
      status "GAVE UP after ${MAX_WAIT_HOURS}h waiting for idle GPUs"
      log "ERROR: exceeded MAX_WAIT_HOURS=${MAX_WAIT_HOURS}; aborting."
      return 1
    fi
    sleep "$POLL_SECONDS"
    waited=$(( waited + POLL_SECONDS ))
  done
}

# CodeCarbon reads CPU and DRAM energy from Intel RAPL. The counters are root-only by default
# and their permissions reset at every reboot; unreadable, CodeCarbon silently falls back to a
# constant TDP/2 CPU estimate (82.5 W here instead of ~16 W measured) and a fixed RAM estimate.
require_codecarbon_version() {
  [[ -z "$EXPECTED_CODECARBON" ]] && return 0
  local env version bad=0
  for env in $CODECARBON_ENVS; do
    version="$(conda run -n "$env" python -c 'import codecarbon; print(codecarbon.__version__)' 2>/dev/null | tail -1)"
    log "CodeCarbon in env ${env}: ${version:-<missing>}"
    [[ "$version" == "$EXPECTED_CODECARBON" ]] || bad=1
  done
  if (( bad )); then
    log "ABORT: every env in '${CODECARBON_ENVS}' must have codecarbon==${EXPECTED_CODECARBON}"
    return 1
  fi
}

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

# ---------------------------------------------------------------------------
# Whole-machine load monitor
# ---------------------------------------------------------------------------
# CodeCarbon runs in tracking_mode=machine and sums ALL GPUs and CPUs, so any other
# workload during a rep is charged to the benchmark (the likely cause of rep1's energy
# anomaly). The idle gate only checks at launch; this logs every GPU (including the
# untrusted GPU 0) and the CPU load for the whole run, and flags foreign load.
MONITOR_SECONDS="${MONITOR_SECONDS:-60}"
MONITOR_LOG="${MONITOR_LOG:-results/run_two_more_reps.machine_load.csv}"

monitor_machine_load() {
  echo "timestamp,gpu_index,util_pct,power_w,mem_used_mib,loadavg_1m,flag" >> "$MONITOR_LOG"
  while true; do
    local ts load1 out
    ts="$(date -Iseconds)"
    load1="$(cut -d' ' -f1 /proc/loadavg)"
    out="$(nvidia-smi --query-gpu=index,utilization.gpu,power.draw,memory.used \
           --format=csv,noheader,nounits 2>&1)"
    if grep -qiE 'NVML|Unable to determine|couldn.t communicate' <<<"$out"; then
      echo "${ts},,,,,${load1},NVIDIA_SMI_ERROR: $(tr ',\n' '; ' <<<"$out")" >> "$MONITOR_LOG"
      log "MONITOR: nvidia-smi error: ${out}" >&2
    else
      while IFS=',' read -r idx util power mem; do
        idx="$(tr -d '[:space:]' <<<"$idx")"; util="$(tr -d '[:space:]' <<<"$util")"
        local flag=""
        if [[ "$idx" != "$GPU" && "$util" =~ ^[0-9]+$ ]] && (( util > UTIL_IDLE_MAX )); then
          flag="FOREIGN_GPU_LOAD"
          log "MONITOR: WARN GPU ${idx} (not the pinned GPU ${GPU}) at ${util}% - its energy is being counted." >&2
        fi
        echo "${ts},${idx},${util},$(tr -d ' ' <<<"$power"),$(tr -d ' ' <<<"$mem"),${load1},${flag}" >> "$MONITOR_LOG"
      done <<<"$out"
    fi
    sleep "$MONITOR_SECONDS"
  done
}

# ---------------------------------------------------------------------------
# Per-group success gate
# ---------------------------------------------------------------------------
# The group scripts exit 0 even when most targets fail, so a mid-run GPU fault
# ("CUDA error: unspecified launch failure", card falling off the bus) would
# otherwise burn hours producing unusable predictions. Fail fast instead.
MIN_SUCCESS_RATE="${MIN_SUCCESS_RATE:-0.90}"

group_success_ok() {
  local dir="$1" label="$2"
  local manifest="${dir}/metadata/prediction_manifest.csv"
  if [[ ! -f "$manifest" ]]; then
    log "GUARD: ${label}: no manifest at ${manifest}"
    return 1
  fi
  python - "$manifest" "$MIN_SUCCESS_RATE" "$label" <<'PY'
import csv, sys
path, threshold, label = sys.argv[1], float(sys.argv[2]), sys.argv[3]
rows = list(csv.DictReader(open(path)))
total = len(rows)
ok = sum(1 for r in rows if str(r.get("success", "")).strip().lower() == "true")
rate = ok / total if total else 0.0
print(f"GUARD: {label}: {ok}/{total} predictions succeeded ({rate:.1%}); threshold {threshold:.0%}")
sys.exit(0 if total and rate >= threshold else 1)
PY
}

require_group() {
  local dir="$1" label="$2"
  if ! group_success_ok "$dir" "$label"; then
    status "ABORTED: ${label} below ${MIN_SUCCESS_RATE} success rate"
    log "ABORT: ${label} mostly failed. Check GPU health (nvidia-smi) and ${dir}/logs."
    return 1
  fi
  return 0
}

# ---------------------------------------------------------------------------
# One full 8-model run for a given rep label
# ---------------------------------------------------------------------------
run_one_rep() {
  local rep="$1"
  local ts; ts="$(date +%Y%m%d_%H%M%S)"
  local base="${RESULTS_ROOT}/${ts}_casp15_casp16_unique_lt1000_all_default"
  local msa_free_dir="${base}_msa-free_${rep}"
  local colabfold_dir="${base}_colabfold_${rep}"
  local af2_dir="${base}-af2_${rep}"
  local combine_dir="${RESULTS_ROOT}/${ts}_combine-8models-gpu_${rep}"

  # AF2 inference is seeded per rep so the run is reproducible. The seed drives MSA
  # subsampling: fixed seed reproduces to ~1e-4 lDDT (GPU float noise), a different
  # seed moves lDDT by ~0.02. rep1's seed was never recorded, so it is not reproducible.
  local af2_seed="${rep//[!0-9]/}"
  af2_seed="${af2_seed:-1}"

  status "${rep}: msa-free group -> ${msa_free_dir}"
  MANIFEST="$MANIFEST_USE" RESULTS_DIR="$msa_free_dir" \
    bash scripts/run_casp15_casp16_unique_lt1000_all_default_benchmark-msa-free.sh --no-resume
  log "${rep}: msa-free group rc=$?"
  require_group "$msa_free_dir" "${rep} msa-free group" || return 1

  local msa_from="" pair precomputed_env=()
  for pair in $COLABFOLD_MSA_FROM; do
    [[ "${pair%%:*}" == "$rep" ]] && msa_from="${pair#*:}"
  done
  if [[ -n "$msa_from" ]]; then
    local precomputed="${RESULTS_ROOT}/${ts}_precomputed_msa_${rep}"
    python scripts/make_precomputed_msa_from_msa_only.py --msa-only-run "$msa_from" --out "$precomputed" \
      || { log "ERROR: could not build precomputed MSA tree from ${msa_from}"; return 1; }
    precomputed_env=(COLABFOLD_PRECOMPUTED_MSA_ROOT="${REPO_ROOT}/${precomputed}/mmseqs2"
                     COLABFOLD_PRECOMPUTED_COST_ROOT="${REPO_ROOT}/${precomputed}/mmseqs2_cost")
    echo "colabfold_msa_from=${msa_from}" > "${RESULTS_ROOT}/colabfold_msa_from_${rep}.txt"
    status "${rep}: colabfold shared-MSA group, A3Ms + MSA cost from ${msa_from} -> ${colabfold_dir}"
  else
    status "${rep}: colabfold shared-MSA group -> ${colabfold_dir}"
  fi
  env "${precomputed_env[@]}" MANIFEST="$MANIFEST_USE" RESULTS_DIR="$colabfold_dir" \
    bash scripts/run_casp15_casp16_unique_lt1000_all_default_benchmark-colabfold.sh --no-resume
  log "${rep}: colabfold group rc=$?"
  require_group "$colabfold_dir" "${rep} colabfold group" || return 1

  if [[ -n "$AF2_REUSE_FEATURES_ROOT" ]]; then
    status "${rep}: af2 group (inference only, reusing MSA features; seed=${af2_seed}) -> ${af2_dir}"
  else
    status "${rep}: af2 group (full CPU jackhmmer MSA, slow; seed=${af2_seed}) -> ${af2_dir}"
  fi
  if [[ -n "$AF2_REUSE_FEATURES_ROOT" && -n "$AF2_REUSE_FEATURES_COST_ROOT" ]]; then
    local missing_features
    missing_features="$(python - "$MANIFEST_USE" "$AF2_REUSE_FEATURES_ROOT" "$AF2_REUSE_FEATURES_COST_ROOT" <<'PY'
import csv, sys
from pathlib import Path
manifest, feat, cost = sys.argv[1:]
# Same selection as the group scripts (--max-length 999): the 45 benchmark targets.
ids = [r["domain_id"] for r in csv.DictReader(open(manifest)) if int(r["target_length"]) <= 999]
print(" ".join(t for t in ids if not (Path(feat, t, "af2", "af2_features", "features.pkl").is_file()
                                      and Path(cost, t, "af2", "precomputed_cost.json").is_file())))
PY
)"
    if [[ -n "$missing_features" ]]; then
      log "ERROR: precomputed AF2 features/cost missing for: ${missing_features}"
      return 1
    fi
  fi
  MANIFEST="$MANIFEST_USE" RESULTS_DIR="$af2_dir" \
    AF2_REUSE_FEATURES_ROOT="$AF2_REUSE_FEATURES_ROOT" AF2_REUSE_FEATURES_COST_ROOT="$AF2_REUSE_FEATURES_COST_ROOT" \
    AF2_RANDOM_SEED="$af2_seed" \
    bash scripts/run_casp15_casp16_unique_lt1000_all_default_benchmark-af2.sh --no-resume
  log "${rep}: af2 group rc=$?"
  # HHblits on full BFD fails for some targets (T1185s1/T1185s2 in every rep so far).
  # Retry only the failed ones with the query-only BFD fallback, as
  # run_af2_full_search_reps.sh does, so all reps treat them the same way.
  local af2_failed
  af2_failed="$(python -c "import csv,sys; print(sum(r['success'].lower()!='true' for r in csv.DictReader(open(sys.argv[1]))))" \
    "${af2_dir}/metadata/prediction_manifest.csv" 2>/dev/null || echo 0)"
  if [[ -z "$AF2_REUSE_FEATURES_ROOT" && "$af2_failed" != "0" ]]; then
    status "${rep}: retrying ${af2_failed} failed af2 target(s) with AF2_DB_PRESET=full_dbs_query_only_bfd"
    MANIFEST="$MANIFEST_USE" RESULTS_DIR="$af2_dir" \
      AF2_REUSE_FEATURES_ROOT="" AF2_RANDOM_SEED="$af2_seed" AF2_DB_PRESET=full_dbs_query_only_bfd \
      bash scripts/run_casp15_casp16_unique_lt1000_all_default_benchmark-af2.sh --resume
    log "${rep}: af2 fallback retry rc=$?"
  fi
  require_group "$af2_dir" "${rep} af2 group" || return 1

  # Provenance: record which three source dirs feed this rep's combine.
  { echo "msa_free_dir=$msa_free_dir"
    echo "colabfold_dir=$colabfold_dir"
    echo "af2_dir=$af2_dir"
    echo "combine_dir=$combine_dir"; } > "${RESULTS_ROOT}/combine_sources_${rep}.txt"

  status "${rep}: combine 8 models -> ${combine_dir}"
  python scripts/combine_8model_predictions.py --dest "$combine_dir" \
    --msa-free-dir "$msa_free_dir" \
    --colabfold-dir "$colabfold_dir" \
    --af2-dir "$af2_dir"
  log "${rep}: combine rc=$?"

  # Boltz-2 is fed a pre-copied A3M, so its runner records no MSA-build stage. Charge it
  # the shared ColabFold build cost from THIS rep's own colabfold rows, as rep1 was. Without
  # this, boltz2 looks ~11x faster in rep2/rep3 -- an accounting artifact, not variance.
  status "${rep}: restore boltz2 shared-MSA attribution"
  python scripts/fix_boltz2_shared_msa_attribution.py --run-dir "$combine_dir"
  log "${rep}: boltz2 attribution rc=$?"

  status "${rep}: build combined references"
  python scripts/build_combined_references.py --run-dir "$combine_dir" --cache-dir data/cache/rcsb
  log "${rep}: references rc=$?"

  status "${rep}: score combined 8 models"
  conda run -n folding-benchmark python scripts/score_combined_8models.py \
    --run-dir "$combine_dir" --match-mode sequence
  log "${rep}: score rc=$?"

  if [[ "$RUN_AF2_MMSEQS2" == "1" ]]; then
    local mm_prefix="${RESULTS_ROOT}/${ts}_af2_mmseqs2"
    local combine9="${RESULTS_ROOT}/${ts}_combine-9models-gpu_${rep}"
    status "${rep}: af2_mmseqs2 on the shared MSA -> ${mm_prefix}_${rep}"
    bash scripts/run_af2_mmseqs2.sh --rep "$rep" --source-run "$colabfold_dir" \
      --combine-dir "$combine_dir" --out-prefix "$mm_prefix" --manifest "$MANIFEST_USE"
    log "${rep}: af2_mmseqs2 rc=$?"
    require_group "${mm_prefix}_${rep}" "${rep} af2_mmseqs2" || return 1
    status "${rep}: 9-model folder -> ${combine9}"
    python scripts/add_af2_mmseqs2_to_combine.py --src "$combine_dir" \
      --af2-mmseqs2-run "${mm_prefix}_${rep}" --features-root "${mm_prefix}_features_${rep}" \
      --dest "$combine9"
    python scripts/fix_boltz2_shared_msa_attribution.py --run-dir "$combine9" --model af2_mmseqs2
    conda run -n folding-benchmark python scripts/score_combined_8models.py \
      --run-dir "$combine9" --match-mode sequence
    log "${rep}: 9-model folder rc=$?"
    echo "combine9_dir=$combine9" >> "${RESULTS_ROOT}/combine_sources_${rep}.txt"
  fi

  status "${rep}: DONE -> ${combine_dir}"
  log "${rep}: complete. Deliverable: ${combine_dir}"
}

# ---------------------------------------------------------------------------
main() {
  mkdir -p results
  log "run_two_more_reps starting. reps='${REPS}', GPU=${GPU}, repo=${REPO_ROOT}"

  # Conda base env for orchestration python + scoring (model runners self-activate
  # their own envs). Also puts `conda` on PATH for the runners' `conda info --base`.
  if [[ -f "$CONDA_SH" ]]; then
    # shellcheck disable=SC1090
    source "$CONDA_SH"
    conda activate folding-benchmark || log "WARN: could not activate folding-benchmark env"
  else
    log "WARN: conda.sh not found at ${CONDA_SH}; relying on ambient PATH."
  fi

  # GPU pinning: inside the masked process the selected GPU is exposed as cuda:0.
  export CUDA_DEVICE_ORDER=PCI_BUS_ID   # nvidia-smi numbering; CUDA defaults to fastest-first
  export CUDA_VISIBLE_DEVICES="${GPU}"
  export OPENFOLD_DEVICE=cuda:0
  export CHAI1_DEVICE=cuda:0
  export BOLTZ_ACCELERATOR=gpu
  export ESMFOLD_CPU_ONLY=0
  export OMEGAFOLD_DEVICE=cuda:0
  export COLABFOLD_SEARCH_GPU=1
  log "GPU env: CUDA_VISIBLE_DEVICES=${CUDA_VISIBLE_DEVICES} (exposed as cuda:0 inside runners)"

  if ! wait_for_idle; then
    exit 1
  fi
  require_rapl_readable || { status "ABORTED: RAPL energy counters unreadable"; exit 1; }
  require_codecarbon_version || { status "ABORTED: CodeCarbon version mismatch"; exit 1; }
  log "kernel=$(uname -r) driver=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1)"

  monitor_machine_load &
  local monitor_pid=$!
  # Cross-checks for CodeCarbon: RAPL package/DRAM and per-GPU power, every 5 s.
  # POWER_LOGGERS=0 when a caller (protocol/run_round.sh) already runs them.
  local rapl_pid="" gpu_log_pid=""
  if [[ "${POWER_LOGGERS:-1}" == "1" ]]; then
    bash scripts/log_rapl.sh "$RAPL_LOG" "^$$\$" 5 &
    rapl_pid=$!
    bash scripts/log_gpu_power.sh "$GPU_POWER_LOG" "^$$\$" 5000 &
    gpu_log_pid=$!
  fi
  trap "kill ${monitor_pid} ${rapl_pid} ${gpu_log_pid} 2>/dev/null" EXIT
  log "Machine-load monitor pid=${monitor_pid} -> ${MONITOR_LOG}"

  for rep in $REPS; do
    log "===== BEGIN ${rep} ====="
    if ! run_one_rep "$rep"; then
      log "ABORT: ${rep} failed a group success gate; not starting any remaining reps."
      status "ABORTED during ${rep}"
      exit 1
    fi
    log "===== END ${rep} ====="
  done

  status "ALL REPS COMPLETE"
  log "All requested reps finished."
}

main "$@"

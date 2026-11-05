#!/usr/bin/env bash
# Re-run AF2's full jackhmmer/HHblits database search in replicates 2 and 3, so that AF2's
# MSA build cost gets n=3 like the ColabFold/MMseqs2 MSA (the published rep2/rep3 AF2 runs
# reused rep1's features.pkl, leaving the AF2 MSA cost at n=1).
#
#   nohup bash scripts/run_af2_full_search_reps.sh > results/run_af2_full_search_reps.log 2>&1 &
#
# Each rep: full AF2 search + inference for the 45 targets (seed = rep number, as in the
# published replicates), then a retry of failed targets with the documented
# full_dbs_query_only_bfd fallback (HHblits on full BFD failed for T1185s1/T1185s2 in rep1).
# Output: results/<TS>_af2_full_search_<rep>/. Existing replicate folders are not touched.
# Reps run serially (~21.6 h each, as rep1's search + inference); never in parallel, because
# concurrent searches would distort the measured runtime and energy.
set -uo pipefail   # not -e: one failed target must not abort the rep

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

REPS="${REPS:-rep2 rep3}"
# NOT 0: GPU 0 hangs under sustained load (see run_two_more_reps.sh).
GPU="${GPU:-1}"
MANIFEST_USE="${MANIFEST_USE:-data/casp15_casp16_target_manifest_prefiltered_use.csv}"
MIN_SUCCESS_RATE="${MIN_SUCCESS_RATE:-0.90}"
STATUS_FILE="${STATUS_FILE:-results/run_af2_full_search_reps.status}"
TS="$(date +%Y%m%d_%H%M%S)"

log()    { echo "[$(date -Iseconds)] $*"; }
status() { echo "$*" > "$STATUS_FILE"; log "STATUS: $*"; }

CONDA_BASE="$(conda info --base)"
source "${CONDA_BASE}/etc/profile.d/conda.sh"
conda activate folding-benchmark || { log "ERROR: cannot activate folding-benchmark"; exit 1; }

export CUDA_DEVICE_ORDER=PCI_BUS_ID
export CUDA_VISIBLE_DEVICES="${GPU}"

gpu_snapshot() {
  nvidia-smi --query-gpu=index,name,utilization.gpu,memory.used,temperature.gpu --format=csv,noheader 2>&1 \
    | sed 's/^/  GPU: /'
}

group_ok() {
  python - "$1/metadata/prediction_manifest.csv" "$MIN_SUCCESS_RATE" "$2" <<'PY'
import csv, sys
path, threshold, label = sys.argv[1], float(sys.argv[2]), sys.argv[3]
rows = list(csv.DictReader(open(path)))
ok = sum(1 for r in rows if str(r.get("success", "")).strip().lower() == "true")
rate = ok / len(rows) if rows else 0.0
print(f"GATE {label}: {ok}/{len(rows)} succeeded ({rate:.1%}), threshold {threshold:.0%}")
sys.exit(0 if rows and rate >= threshold else 1)
PY
}

# Count targets that ran and failed (non-zero return code). Pending rows (never ran) do not
# count: they must get the standard full_dbs search, not the fallback.
count_failed() {
  python -c "import csv,sys; print(sum(r['success'].lower()!='true' and r['return_code'] not in ('','0') for r in csv.DictReader(open(sys.argv[1]))))" "$1/metadata/prediction_manifest.csv" 2>/dev/null || echo 0
}
count_pending() {
  python -c "import csv,sys; print(sum(r['success'].lower()!='true' and r['return_code']=='' for r in csv.DictReader(open(sys.argv[1]))))" "$1/metadata/prediction_manifest.csv" 2>/dev/null || echo 45
}

for rep in $REPS; do
  seed="${rep//[!0-9]/}"
  # Resume an existing folder for this rep if given (e.g. OUT_rep2=results/..._rep2).
  out_var="OUT_${rep}"
  out="${!out_var:-results/${TS}_af2_full_search_${rep}}"
  status "${rep}: full AF2 search + inference (GPU ${GPU}, seed ${seed}) -> ${out}"
  gpu_snapshot
  # --resume keeps targets that already have rank_001.pdb (only relevant when resuming).
  MANIFEST="$MANIFEST_USE" RESULTS_DIR="$out" AF2_REUSE_FEATURES_ROOT="" AF2_RANDOM_SEED="$seed" \
    bash scripts/run_casp15_casp16_unique_lt1000_all_default_benchmark-af2.sh --resume
  log "${rep}: main pass rc=$?"
  gpu_snapshot
  pending="$(count_pending "$out")"
  if [[ "$pending" != "0" ]]; then
    status "${rep}: ${pending} target(s) never ran (the batch loop stopped early); not retrying with the fallback"
    exit 1
  fi
  failed="$(count_failed "$out")"
  if [[ "$failed" != "0" ]]; then
    status "${rep}: retrying ${failed} failed target(s) with AF2_DB_PRESET=full_dbs_query_only_bfd"
    MANIFEST="$MANIFEST_USE" RESULTS_DIR="$out" AF2_REUSE_FEATURES_ROOT="" AF2_RANDOM_SEED="$seed" \
      AF2_DB_PRESET=full_dbs_query_only_bfd \
      bash scripts/run_casp15_casp16_unique_lt1000_all_default_benchmark-af2.sh --resume
    log "${rep}: retry rc=$?"
  fi
  group_ok "$out" "${rep} af2 full search" || { status "${rep}: FAILED gate; not starting later reps"; exit 1; }
  status "${rep}: DONE -> ${out}"
done
status "ALL DONE: ${REPS}"

#!/usr/bin/env bash
# Aggregate the finished replicates and print the result tables, then compare them with
# the published reference numbers.
#
#   bash reproduction/scripts/06_report.sh
#
# Writes:
#   reproduction_output/replicate_summary/   cross-replicate CSVs (scripts/06_summarize_across_reps.py)
#   reproduction_output/RESULTS.md           accuracy, cost, MSA-vs-inference tables
#   reproduction_output/COMPARISON.md        your numbers vs the reference, with PASS/FAIL
#
# Finds each round's deliverable automatically:
#   MSA_SOURCE=build        results/repro_protocol/<rep>/03_inference/*_combine-9models-gpu_<rep>
#   MSA_SOURCE=precomputed  results/repro_<rep>_combine9 (written by 07_af2_mmseqs2.sh),
#                           falling back to the 8-model results/repro_<rep>_combine
# With MSA_SOURCE=precomputed it also checks that every MSA build cost is exactly the
# published one. Exits non-zero if accuracy, the CodeCarbon setup, or those costs fail.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_config
conda activate folding-benchmark

# Where this round's scored deliverable is, for the configured MSA_SOURCE.
deliverable_for() {
  local rep="$1" d
  if [[ "$MSA_SOURCE" == "build" ]]; then
    d="$(find "results/repro_protocol/${rep}/03_inference" -maxdepth 1 -name "*_combine-9models-gpu_${rep}" 2>/dev/null | sort | tail -1)"
    [[ -n "$d" ]] || die "No 9-model deliverable for ${rep} under results/repro_protocol/${rep}/03_inference. Finish it first: bash reproduction/scripts/05_run_replicate.sh ${rep}"
  else
    d="results/repro_${rep}_combine9"
    if [[ ! -f "${d}/scores/all_targets_model_summary.csv" ]]; then
      [[ -f "results/repro_${rep}_combine/scores/all_targets_model_summary.csv" ]] \
        || die "${rep} has no scored deliverable; finish it first: bash reproduction/scripts/05_run_replicate.sh ${rep}"
      log "NOTE: ${rep} has no combine9 folder; using the 8-model results/repro_${rep}_combine."
      log "      The reference reports 9 models. Run 07_af2_mmseqs2.sh ${rep} to add af2_mmseqs2."
      d="results/repro_${rep}_combine"
    fi
  fi
  [[ -f "${d}/scores/all_targets_model_summary.csv" ]] || die "${d} has no scores; finish ${rep} first"
  echo "$d"
}

RUN_DIRS=(); LABELS=()
for rep in $REPS; do
  RUN_DIRS+=("$(deliverable_for "$rep")"); LABELS+=("$rep")
done
log "Reporting on ${RUN_DIRS[*]}"
SUMMARY_DIR="${OUTPUT_DIR}/replicate_summary"

python scripts/06_summarize_across_reps.py --run-dirs "${RUN_DIRS[@]}" --rep-labels "${LABELS[@]}" --out-dir "$SUMMARY_DIR"

python "${REPRO_DIR}/scripts/make_results_tables.py" \
  --run-dirs "${RUN_DIRS[@]}" --labels "${LABELS[@]}" \
  --summary-dir "$SUMMARY_DIR" \
  --out "${OUTPUT_DIR}/RESULTS.md" --accuracy-csv "${OUTPUT_DIR}/accuracy_per_rep.csv" \
  --msa-source "$MSA_SOURCE"

PRECOMPUTED_ARGS=()
[[ "$MSA_SOURCE" == "precomputed" ]] && PRECOMPUTED_ARGS=(--precomputed-msa-dir "$PRECOMPUTED_MSA_DIR")

set +e
python "${REPRO_DIR}/scripts/compare_to_reference.py" \
  --accuracy-csv "${OUTPUT_DIR}/accuracy_per_rep.csv" \
  --run-dirs "${RUN_DIRS[@]}" --summary-dir "$SUMMARY_DIR" \
  --out "${OUTPUT_DIR}/COMPARISON.md" "${PRECOMPUTED_ARGS[@]+"${PRECOMPUTED_ARGS[@]}"}"
rc=$?
set -e
log "Wrote ${OUTPUT_DIR}/RESULTS.md and ${OUTPUT_DIR}/COMPARISON.md"
if (( rc == 0 )); then
  log "Reproduction PASSED: accuracy within tolerance and every stage measured under protocol v1."
else
  log "Reproduction has FAILURES: see the verdict lines at the end of ${OUTPUT_DIR}/COMPARISON.md"
fi
exit $rc

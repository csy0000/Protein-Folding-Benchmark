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
# Uses the 9-model folders (results/repro_<rep>_combine9, written by 07_af2_mmseqs2.sh) when
# every replicate has one, otherwise the 8-model folders. With MSA_SOURCE=precomputed it also
# checks that every MSA build cost is exactly the published one.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_config
conda activate folding-benchmark

SUFFIX="combine9"
for rep in $REPS; do
  [[ -f "results/repro_${rep}_combine9/scores/all_targets_model_summary.csv" ]] || SUFFIX="combine"
done
RUN_DIRS=(); LABELS=()
for rep in $REPS; do
  d="results/repro_${rep}_${SUFFIX}"
  [[ -f "${d}/scores/all_targets_model_summary.csv" ]] || die "${d} has no scores; finish ${rep} first (05_run_replicate.sh ${rep})"
  RUN_DIRS+=("$d"); LABELS+=("$rep")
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
exit $rc

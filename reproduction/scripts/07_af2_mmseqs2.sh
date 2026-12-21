#!/usr/bin/env bash
# Step 7 (MSA_SOURCE=precomputed only, and REQUIRED there): the 9th model, official
# AlphaFold2 run like the other MSA-based models (af2_mmseqs2): on the shared ColabFold/
# GPU-MMseqs2 MSA and without templates.
#
# With MSA_SOURCE=build you do NOT run this: protocol/run_round.sh already runs all 9
# models in every round, and this script would double-count af2_mmseqs2.
#
# Same DeepMind AF2 code, params_model_1 weights and seed as `af2`; no jackhmmer/HHblits/
# HHsearch search. Needs step 5 to have finished for the replicate (it reads
# repro_<rep>_colabfold and repro_<rep>_combine). ~1.7 h of GPU inference per replicate.
# The A3M is the one that replicate's colabfold used.
#
#   bash reproduction/scripts/07_af2_mmseqs2.sh rep1     # one replicate
#   bash reproduction/scripts/07_af2_mmseqs2.sh all      # every rep in REPS, then the report
#   bash reproduction/scripts/07_af2_mmseqs2.sh report   # only the cross-replicate report
#
# Per replicate (nothing under repro_<rep>_af2 or repro_<rep>_combine is modified):
#   results/repro_af2_mmseqs2_features_<rep>/  AF2 features: MMseqs2 MSA, 0 templates
#   results/repro_af2_mmseqs2_<rep>/           the predictions
#   results/repro_af2_mmseqs2_score_<rep>/     af2, af2_mmseqs2, colabfold, openfold scored together
#   results/repro_<rep>_combine9/              the 8-model folder + af2_mmseqs2, charged the
#                                              ColabFold MSA build + AF2 inference; 06_report.sh
#                                              uses these once every replicate has one
# and reproduction_output/AF2_MMSEQS2.md across replicates. `all` then re-runs 06_report.sh.
#
# Options (environment variables):
#   TARGETS_CSV=<csv>        target manifest (default: the pinned 45 targets)
#   SKIP_GPU_IDLE_CHECK=1    do not wait for idle GPUs (not recommended: skews timing)
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_config
source "${REPRO_DIR}/scripts/lib_run.sh"
export_gpu_env
conda activate folding-benchmark || die "cannot activate folding-benchmark env"

[[ "$MSA_SOURCE" == "precomputed" ]] || die "MSA_SOURCE=${MSA_SOURCE}: af2_mmseqs2 already ran as
     part of every protocol round (all 9 models). Running it again here would double-count it.
     Go straight to: bash reproduction/scripts/06_report.sh"

TARGETS_CSV="${TARGETS_CSV:-${REPRO_DIR}/reference/casp15_casp16_targets_45.csv}"
PREFIX="results/repro_af2_mmseqs2"
# AF2's own searched MSAs/features: the plumbing check and the report compare against them.
if [[ "$MSA_SOURCE" == "precomputed" ]]; then
  require_precomputed_msas
  AF2_ROOT="$(precomputed_af2_root rep1)"
else
  AF2_ROOT="results/repro_rep1_af2/predictions"
fi

run_af2_mmseqs2() {
  local rep="$1" rep_log="${OUTPUT_DIR}/logs/${1}_af2_mmseqs2.log"
  local colabfold_dir="results/repro_${rep}_colabfold" combine_dir="results/repro_${rep}_combine"
  for d in "$colabfold_dir/predictions" "$combine_dir/scores" "$AF2_ROOT"; do
    [[ -d "$d" ]] || { log "ERROR: ${d} missing. Finish step 5 for ${rep} (and rep1) first." | tee -a "$rep_log"; return 1; }
  done
  # Plumbing check: AF2's own FASTA and MSA files, rebuilt by the same feature code, must
  # reproduce the sequence and MSA features of rep1's (or the precomputed) af2 features.pkl exactly.
  log "${rep}: plumbing check (must be IDENTICAL for every target)" | tee -a "$rep_log"
  CUDA_VISIBLE_DEVICES="" PYTHONPATH="${REPO_ROOT}/models/alphafold" conda run --no-capture-output -n af2 \
    python scripts/build_af2_mmseqs2_features.py --verify-original --targets-csv "$TARGETS_CSV" \
    --af2-root "$AF2_ROOT" 2>&1 | grep -v Warning | tee -a "$rep_log"
  [[ ${PIPESTATUS[0]} -eq 0 ]] || { log "ERROR: plumbing check failed; do not trust af2_mmseqs2 numbers" | tee -a "$rep_log"; return 1; }

  wait_for_idle_gpus
  bash scripts/run_af2_mmseqs2.sh --rep "$rep" --source-run "$colabfold_dir" --combine-dir "$combine_dir" \
    --out-prefix "$PREFIX" --manifest "$TARGETS_CSV" 2>&1 | tee -a "$rep_log" | grep -E "^\[|^model|^[a-z0-9_]+ +[0-9]+ +[0-9.]+$|succeeded"
  [[ ${PIPESTATUS[0]} -eq 0 ]] || { log "ERROR: ${rep} af2_mmseqs2 failed, see ${rep_log}"; return 1; }
  require_group "${PREFIX}_${rep}" "${rep} af2_mmseqs2" | tee -a "$rep_log"; [[ ${PIPESTATUS[0]} -eq 0 ]] || return 1

  # The 9-model replicate folder for the headline tables. Derived data only: rebuilt from
  # scratch if a previous attempt stopped before scoring.
  local combine9="results/repro_${rep}_combine9"
  if [[ -f "${combine9}/scores/all_targets_model_summary.csv" ]]; then
    log "${rep}: ${combine9} already scored; keeping it" | tee -a "$rep_log"; return 0
  fi
  rm -rf "$combine9"
  log "${rep}: building ${combine9} (8 models + af2_mmseqs2)" | tee -a "$rep_log"
  { python scripts/add_af2_mmseqs2_to_combine.py --src "$combine_dir" --af2-mmseqs2-run "${PREFIX}_${rep}" \
      --features-root "${PREFIX}_features_${rep}" --dest "$combine9" \
    && python scripts/fix_boltz2_shared_msa_attribution.py --run-dir "$combine9" --model af2_mmseqs2 \
    && python scripts/score_combined_8models.py --run-dir "$combine9" --match-mode sequence; } >>"$rep_log" 2>&1 \
    || { log "ERROR: building ${combine9} failed, see ${rep_log}"; return 1; }
  log "${rep}: ${combine9} scored" | tee -a "$rep_log"
}

report() {
  local dirs=() labels=() rep
  for rep in $REPS; do
    [[ -d "${PREFIX}_score_${rep}/scores" ]] && { dirs+=("${PREFIX}_score_${rep}"); labels+=("$rep"); }
  done
  [[ ${#dirs[@]} -gt 0 ]] || die "no ${PREFIX}_score_<rep> folders yet"
  python "${REPRO_DIR}/scripts/af2_mmseqs2_report.py" --score-dirs "${dirs[@]}" --labels "${labels[@]}" \
    --features-root "${PREFIX}_features_${labels[0]}" --af2-root "$AF2_ROOT" \
    --out "${OUTPUT_DIR}/AF2_MMSEQS2.md"
}

[[ $# -ge 1 ]] || die "usage: $0 <rep label, e.g. rep1> | all | report"
case "$1" in
  all)
    for rep in $REPS; do run_af2_mmseqs2 "$rep" || die "${rep} af2_mmseqs2 failed; fix it, then re-run (finished targets are kept)"; done
    report
    bash "${REPRO_DIR}/scripts/06_report.sh" ;;
  report) report ;;
  *) run_af2_mmseqs2 "$1" || die "$1 af2_mmseqs2 failed; fix it, then re-run (finished targets are kept)" ;;
esac

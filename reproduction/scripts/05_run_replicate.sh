#!/usr/bin/env bash
# Run one full benchmark replicate (8 models x 45 targets -> combine -> references -> score),
# or all replicates listed in REPS (config.env) in order.
#
#   bash reproduction/scripts/05_run_replicate.sh rep1
#   bash reproduction/scripts/05_run_replicate.sh all          # runs $REPS serially
#   nohup bash reproduction/scripts/05_run_replicate.sh all > reproduction_output/logs/replicates.log 2>&1 &
#
# Output per replicate <rep>:
#   results/repro_<rep>_msa-free/    chai1, esmfold, omegafold
#   results/repro_<rep>_colabfold/   colabfold (builds the MMseqs2 MSA), then boltz2,
#                                     openfold, protenix (reuse that MSA)
#   results/repro_<rep>_af2/         af2 (rep1: full jackhmmer/HHblits search;
#                                     later reps: reuse rep1's features.pkl)
#
# MSA_SOURCE=precomputed (config.env) skips both MSA searches: colabfold is fed the
# published A3M and af2 the published features.pkl, and each is charged the published
# MSA build runtime/energy/CO2 (AF2: first replicate only, as in the reference).
#   results/repro_<rep>_combine/     the deliverable: predictions, references, scores
#
# Re-running the same rep RESUMES: predictions that already have rank_001.pdb are kept,
# failed ones are re-run. To start a rep from scratch, move its four folders away first.
#
# Options (environment variables):
#   TARGETS_CSV=<csv>   target manifest (default: the pinned 45 targets)
#   AF2_REUSE_ACROSS_REPS=0   force a full AF2 database search in every rep (+~20 h/rep;
#                             MSA_SOURCE=build only)
#   SKIP_GPU_IDLE_CHECK=1     do not wait for idle GPUs (not recommended: skews timing)
set -uo pipefail   # not -e: one failed prediction must not abort the replicate
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_config
source "${REPRO_DIR}/scripts/lib_run.sh"
export_gpu_env
conda activate folding-benchmark || die "cannot activate folding-benchmark env"

TARGETS_CSV="${TARGETS_CSV:-${REPRO_DIR}/reference/casp15_casp16_targets_45.csv}"
[[ "$MSA_SOURCE" == "precomputed" ]] && require_precomputed_msas
AF2_REUSE_ACROSS_REPS="${AF2_REUSE_ACROSS_REPS:-1}"
REFERENCE_PDB_DIR="${REPRO_DIR}/reference/references"

run_replicate() {
  local rep="$1"
  local base="results/repro_${rep}"
  local msa_free_dir="${base}_msa-free" colabfold_dir="${base}_colabfold"
  local af2_dir="${base}_af2" combine_dir="${base}_combine"
  local seed="${rep//[!0-9]/}"; seed="${seed:-1}"
  local rep_log="${OUTPUT_DIR}/logs/${rep}.log"
  log "===== ${rep}: start (GPU ${GPU}, AF2 seed ${seed}, MSA_SOURCE=${MSA_SOURCE}, log ${rep_log})" | tee -a "$rep_log"

  wait_for_idle_gpus

  log "${rep}: msa-free group (chai1, esmfold, omegafold) -> ${msa_free_dir}" | tee -a "$rep_log"
  run_group msa-free "$msa_free_dir" >>"$rep_log" 2>&1
  require_group "$msa_free_dir" "${rep} msa-free" | tee -a "$rep_log"; [[ ${PIPESTATUS[0]} -eq 0 ]] || return 1

  local colabfold_env=()
  if [[ "$MSA_SOURCE" == "precomputed" ]]; then
    local cost_rep; cost_rep="$(precomputed_cost_rep "$rep")"
    colabfold_env=(COLABFOLD_PRECOMPUTED_MSA_ROOT="${PRECOMPUTED_MSA_DIR}/mmseqs2"
                   COLABFOLD_PRECOMPUTED_COST_ROOT="${PRECOMPUTED_MSA_DIR}/mmseqs2_cost/${cost_rep}")
    log "${rep}: colabfold group (precomputed MMseqs2 MSA, charged published ${cost_rep} MSA cost; boltz2, openfold, protenix reuse it) -> ${colabfold_dir}" | tee -a "$rep_log"
  else
    log "${rep}: colabfold group (colabfold builds MSA; boltz2, openfold, protenix reuse it) -> ${colabfold_dir}" | tee -a "$rep_log"
  fi
  run_group colabfold "$colabfold_dir" "${colabfold_env[@]+"${colabfold_env[@]}"}" >>"$rep_log" 2>&1
  require_group "$colabfold_dir" "${rep} colabfold" | tee -a "$rep_log"; [[ ${PIPESTATUS[0]} -eq 0 ]] || return 1

  local reuse_root="" reuse_cost_root=""
  if [[ "$MSA_SOURCE" == "precomputed" ]]; then
    # The published AF2 search ran once (rep1) and later replicates reused it for free.
    # Mirror that: the first replicate (and the smoke test) is charged its published cost.
    reuse_root="${PRECOMPUTED_MSA_DIR}/af2/predictions"
    if [[ "$rep" == "rep1" || "$rep" == "smoke" ]]; then
      reuse_cost_root="$reuse_root"
      log "${rep}: af2 group (precomputed AF2 features, charged the published search cost) -> ${af2_dir}" | tee -a "$rep_log"
    else
      log "${rep}: af2 group (precomputed AF2 features, reused like the reference's later replicates) -> ${af2_dir}" | tee -a "$rep_log"
    fi
  elif [[ "$rep" != "rep1" && "$AF2_REUSE_ACROSS_REPS" == "1" ]]; then
    reuse_root="${REPO_ROOT}/results/repro_rep1_af2/predictions"
    [[ -d "$reuse_root" ]] || { log "ERROR: ${reuse_root} missing. Run rep1 first, or set AF2_REUSE_ACROSS_REPS=0." | tee -a "$rep_log"; return 1; }
    log "${rep}: af2 group (inference only; reusing rep1 features.pkl) -> ${af2_dir}" | tee -a "$rep_log"
  else
    log "${rep}: af2 group (full AF2 database search, ~20 h for 45 targets) -> ${af2_dir}" | tee -a "$rep_log"
  fi
  run_group af2 "$af2_dir" AF2_REUSE_FEATURES_ROOT="$reuse_root" AF2_REUSE_FEATURES_COST_ROOT="$reuse_cost_root" \
    AF2_RANDOM_SEED="$seed" >>"$rep_log" 2>&1
  # Reference-run behaviour: HHblits against full BFD failed for T1185s1/T1185s2, and those
  # two were re-run with the documented query-only-BFD fallback. Do the same for any AF2
  # target that failed its full search (resume mode re-runs only the failed ones).
  if [[ -z "$reuse_root" && "$(failed_count "$af2_dir")" != "0" ]]; then
    log "${rep}: retrying failed af2 targets with AF2_DB_PRESET=full_dbs_query_only_bfd" | tee -a "$rep_log"
    run_group af2 "$af2_dir" AF2_DB_PRESET=full_dbs_query_only_bfd AF2_RANDOM_SEED="$seed" >>"$rep_log" 2>&1
  fi
  require_group "$af2_dir" "${rep} af2" | tee -a "$rep_log"; [[ ${PIPESTATUS[0]} -eq 0 ]] || return 1

  log "${rep}: combine -> ${combine_dir}" | tee -a "$rep_log"
  python scripts/combine_8model_predictions.py --dest "$combine_dir" \
    --msa-free-dir "$msa_free_dir" --colabfold-dir "$colabfold_dir" --af2-dir "$af2_dir" >>"$rep_log" 2>&1 \
    || { log "ERROR: combine failed, see ${rep_log}" | tee -a "$rep_log"; return 1; }

  # boltz2 is fed a pre-copied A3M, so its runner records no MSA stage; charge it this
  # rep's own ColabFold MSA cost like openfold/protenix. Skipping this makes boltz2 look ~11x cheaper.
  python scripts/fix_boltz2_shared_msa_attribution.py --run-dir "$combine_dir" >>"$rep_log" 2>&1 \
    || { log "ERROR: boltz2 MSA attribution failed, see ${rep_log}" | tee -a "$rep_log"; return 1; }

  python scripts/build_combined_references.py --run-dir "$combine_dir" --cache-dir data/cache/rcsb >>"$rep_log" 2>&1 \
    || { log "ERROR: reference build failed, see ${rep_log}" | tee -a "$rep_log"; return 1; }
  # Score against the exact reference PDBs the published numbers used. RCSB occasionally
  # remediates entries, so a freshly cut reference can differ by a few atoms.
  local changed=0 f
  for f in "${REFERENCE_PDB_DIR}"/*.pdb; do
    local dest="${combine_dir}/references/$(basename "$f")"
    [[ -f "$dest" ]] || continue
    cmp -s "$f" "$dest" || changed=$((changed + 1))
    cp "$f" "$dest"
  done
  log "${rep}: references pinned to shipped copies (${changed} differed from the fresh RCSB cut)" | tee -a "$rep_log"

  log "${rep}: scoring" | tee -a "$rep_log"
  python scripts/score_combined_8models.py --run-dir "$combine_dir" --match-mode sequence >>"$rep_log" 2>&1 \
    || { log "ERROR: scoring failed, see ${rep_log}" | tee -a "$rep_log"; return 1; }

  python - "$combine_dir" <<'PY' | tee -a "$rep_log"
import csv, sys
from pathlib import Path
rows = list(csv.DictReader(open(Path(sys.argv[1]) / "scores" / "all_targets_model_summary.csv")))
print(f"{'model':<10} {'targets ok':>10} {'mean lDDT-Ca':>13}")
for r in sorted(rows, key=lambda r: -float(r["mean_best_lddt_ca"] or 0)):
    print(f"{r['model']:<10} {r['n_targets_success']:>10} {float(r['mean_best_lddt_ca']):>13.4f}")
PY
  { echo "msa_free_dir=$msa_free_dir"; echo "colabfold_dir=$colabfold_dir"
    echo "af2_dir=$af2_dir"; echo "combine_dir=$combine_dir"; } > "${OUTPUT_DIR}/combine_sources_${rep}.txt"
  log "===== ${rep}: DONE -> ${combine_dir}" | tee -a "$rep_log"
}

[[ $# -ge 1 ]] || die "usage: $0 <rep label, e.g. rep1> | all"
if [[ "$1" == "all" ]]; then
  for rep in $REPS; do
    run_replicate "$rep" || die "${rep} failed; not starting later replicates. See reproduction_output/logs/${rep}.log"
  done
  log "All replicates done: ${REPS}. Next: bash reproduction/scripts/06_report.sh"
else
  run_replicate "$1" || die "$1 failed. See reproduction_output/logs/$1.log"
fi

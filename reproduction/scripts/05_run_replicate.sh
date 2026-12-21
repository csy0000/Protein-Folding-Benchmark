#!/usr/bin/env bash
# Run one measurement round (= one replicate), or every round listed in REPS.
#
#   bash reproduction/scripts/05_run_replicate.sh rep1
#   bash reproduction/scripts/05_run_replicate.sh all          # runs $REPS serially
#   nohup bash reproduction/scripts/05_run_replicate.sh all > reproduction_output/logs/replicates.log 2>&1 &
#
# WHAT ACTUALLY RUNS depends on MSA_SOURCE (config.env):
#
# MSA_SOURCE=build -> protocol/run_round.sh, the exact driver that produced the published
#   numbers. Three serial steps on one GPU, ~42 h per round:
#     1  ColabFold/GPU-MMseqs2 search, the shared MSA              ~10 h
#     2  AlphaFold2's own jackhmmer/HHblits search -> features.pkl ~20 h
#     3  inference of all 9 models on those MSAs, then combine,
#        references and scoring                                   ~12 h
#   Output: results/repro_protocol/<rep>/, deliverable
#   results/repro_protocol/<rep>/03_inference/*_combine-9models-gpu_<rep>/
#   This kit only supplies the machine-specific paths; every measurement setting comes from
#   protocol/config.env and cannot be overridden (protocol/lib.sh refuses).
#   NOT resumable: each protocol step refuses to write into a directory that already has
#   results. To redo a round, move results/repro_protocol/<rep> aside first.
#
# MSA_SOURCE=precomputed -> this script's own driver, which skips both MSA searches and
#   runs inference only, on the published MSAs, under the same CodeCarbon setup:
#     results/repro_<rep>_msa-free/    chai1, esmfold, omegafold
#     results/repro_<rep>_colabfold/   colabfold (fed the published A3M), then boltz2,
#                                      openfold, protenix reusing it
#     results/repro_<rep>_af2/         af2 on the published features.pkl
#     results/repro_<rep>_combine/     8-model deliverable; step 7 adds af2_mmseqs2 and
#                                      writes results/repro_<rep>_combine9/
#   Each model is charged that round's published MSA build cost; only inference is measured
#   here. Re-running a rep RESUMES: predictions that already have rank_001.pdb are kept.
#   Step 7 (07_af2_mmseqs2.sh) is REQUIRED to reach the 9 models the reference reports.
#
# Options (environment variables):
#   TARGETS_CSV=<csv>         target manifest (default: the pinned 45 targets)
#   SKIP_GPU_IDLE_CHECK=1     do not wait for idle GPUs (not recommended: skews timing)
#   AF2_REUSE_ACROSS_REPS=1   precomputed mode only; reuse rep1's AF2 features in later reps
set -uo pipefail   # not -e: one failed prediction must not abort the replicate
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_config
source "${REPRO_DIR}/scripts/lib_run.sh"
export_gpu_env
conda activate folding-benchmark || die "cannot activate folding-benchmark env"

TARGETS_CSV="${TARGETS_CSV:-${REPRO_DIR}/reference/casp15_casp16_targets_45.csv}"
[[ "$MSA_SOURCE" == "precomputed" ]] && require_precomputed_msas
AF2_REUSE_ACROSS_REPS="${AF2_REUSE_ACROSS_REPS:-0}"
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
    # The published AF2 search ran in every replicate: load this replicate's features and
    # charge its published search cost.
    reuse_root="$(precomputed_af2_root "$rep")"
    reuse_cost_root="$reuse_root"
    log "${rep}: af2 group (precomputed AF2 features from ${reuse_root#"${PRECOMPUTED_MSA_DIR}"/}, charged its published search cost) -> ${af2_dir}" | tee -a "$rep_log"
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

# --- MSA_SOURCE=build: run the published protocol driver itself ----------------------

PROTOCOL_REPRO_ROOT="results/repro_protocol"

# protocol/config.env holds this machine's paths for the reference run. Hand the protocol
# our paths through PROTOCOL_SITE_ENV, which protocol/lib.sh accepts for site values only
# and rejects if it tries to set a measurement setting.
write_site_env() {
  local out="${OUTPUT_DIR}/protocol_site.env"
  cat > "$out" <<EOF
# Written by reproduction/scripts/05_run_replicate.sh from reproduction/config.env.
# Machine-specific values only; protocol/lib.sh refuses measurement settings here.
GPU=${GPU}
UTIL_IDLE_MAX=${UTIL_IDLE_MAX}
TARGETS_CSV=${TARGETS_CSV}
COLABFOLD_DB=${COLABFOLD_DB}
COLABFOLD_MMSEQS=${COLABFOLD_MMSEQS}
AF2_DATA_DIR=${AF2_DATA_DIR}
PROTOCOL_ROOT=${PROTOCOL_REPRO_ROOT}
EOF
  echo "$out"
}

run_protocol_round() {
  local rep="$1"
  local round_dir="${PROTOCOL_REPRO_ROOT}/${rep}"
  local rep_log="${OUTPUT_DIR}/logs/${rep}.log"
  if [[ -e "${round_dir}/summary/summary.md" ]]; then
    log "${rep}: already complete at ${round_dir}; skipping. Move it aside to redo the round." | tee -a "$rep_log"
    return 0
  fi
  if [[ -d "$round_dir" ]]; then
    die "${round_dir} exists but is not finished. The protocol steps refuse to write into a
     directory that already has results, so a partial round cannot be resumed. Move it aside:
       mv ${round_dir} ${round_dir}.partial.\$(date +%Y%m%d_%H%M%S)
     then re-run this step."
  fi
  rapl_readable || die "Intel RAPL counters are unreadable, so CodeCarbon would estimate CPU
     energy instead of measuring it. Fix first: ${RAPL_FIX_HINT}"
  local site_env; site_env="$(write_site_env)"
  log "===== ${rep}: protocol round via protocol/run_round.sh (~42 h; log ${rep_log})" | tee -a "$rep_log"
  log "${rep}: site paths in ${site_env}; measurement settings from protocol/config.env" | tee -a "$rep_log"
  PROTOCOL_SITE_ENV="$site_env" bash protocol/run_round.sh "$rep" >>"$rep_log" 2>&1
  local rc=$?
  local status; status="$(cat "${round_dir}/status" 2>/dev/null || echo "<no status file>")"
  if (( rc != 0 )) || [[ "$status" != *COMPLETE* ]]; then
    log "ERROR: ${rep} protocol round did not complete: ${status}" | tee -a "$rep_log"
    return 1
  fi
  log "${rep}: ${status}" | tee -a "$rep_log"
  local deliverable
  deliverable="$(find "${round_dir}/03_inference" -maxdepth 1 -name "*_combine-9models-gpu_${rep}" | head -1)"
  [[ -n "$deliverable" ]] || { log "ERROR: no 9-model deliverable in ${round_dir}/03_inference" | tee -a "$rep_log"; return 1; }
  echo "combine_dir=${deliverable}" > "${OUTPUT_DIR}/combine_sources_${rep}.txt"
  log "===== ${rep}: DONE -> ${deliverable}" | tee -a "$rep_log"
}

run_one() {
  if [[ "$MSA_SOURCE" == "build" ]]; then run_protocol_round "$1"; else run_replicate "$1"; fi
}

[[ $# -ge 1 ]] || die "usage: $0 <rep label, e.g. rep1> | all"
if [[ "$1" == "all" ]]; then
  for rep in $REPS; do
    run_one "$rep" || die "${rep} failed; not starting later rounds. See reproduction_output/logs/${rep}.log"
  done
  if [[ "$MSA_SOURCE" == "build" ]]; then
    log "All rounds done: ${REPS}. Next: bash reproduction/scripts/06_report.sh"
  else
    log "All rounds done: ${REPS}. Next: bash reproduction/scripts/07_af2_mmseqs2.sh all (required for the 9th model), which then runs 06_report.sh"
  fi
else
  run_one "$1" || die "$1 failed. See reproduction_output/logs/$1.log"
fi

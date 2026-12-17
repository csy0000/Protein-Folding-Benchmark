#!/usr/bin/env bash
# Step 2: AlphaFold2's own database search (jackhmmer/HHblits/HHsearch -> features.pkl) for
# every target, one at a time, no inference. CPU-bound; $GPU stays visible but idle.
# HHblits on full BFD fails for some targets (T1185s1/T1185s2 so far); those are retried
# once with AF2_DB_PRESET=full_dbs_query_only_bfd and the retry is what is recorded.
#   bash protocol/02_msa_af2.sh rep1
# Output: $PROTOCOL_ROOT/<rep>/02_msa_af2/
#   feature_runtimes.csv (target,rc,seconds,db_preset),
#   <target>/af2/{af2_features/features.pkl, precomputed_cost.json,
#                 carbon/<target>_af2_msa_features_emissions.csv, af2_stage_metadata.csv}
source "$(dirname "$0")/lib.sh"; load_protocol
rep="${1:?usage: $0 <rep>}"
preflight || exit 1
out="${PROTOCOL_ROOT}/${rep}/02_msa_af2"
[[ -e "${out}/feature_runtimes.csv" ]] && { log "ABORT: ${out} already has results"; exit 1; }
mkdir -p "${out}/logs"
write_fastas "$out"
failed=0
for target in $(target_ids); do
  tdir="${out}/${target}/af2"
  for preset in "$AF2_DB_PRESET" full_dbs_query_only_bfd; do
    [[ "$preset" == full_dbs_query_only_bfd && "$AF2_DB_PRESET" == full_dbs_query_only_bfd ]] && break
    rm -rf "$tdir"; mkdir -p "$tdir"
    log "${rep} step2 AF2 MSA/features: ${target} (${preset})"
    start="$(date +%s)"
    AF2_FEATURES_ONLY=1 AF2_DB_PRESET="$preset" AF2_DATA_DIR="$AF2_DATA_DIR" \
      AF2_CARBON_MEASURE_POWER_SECS="$MEASURE_POWER_SECS" \
      bash runners/run_af2.sh "${out}/sequences/${target}.fasta" "$tdir" 1 \
      > "${out}/logs/${target}_${preset}.log" 2>&1
    rc=$?
    echo "${target},${rc},$(( $(date +%s) - start )),${preset}" >> "${out}/feature_runtimes.csv"
    [[ $rc -eq 0 && -s "${tdir}/af2_features/features.pkl" && -s "${tdir}/precomputed_cost.json" ]] && break
    log "${target} ${preset} FAILED rc=${rc}"
  done
  [[ -s "${tdir}/precomputed_cost.json" ]] || failed=$(( failed + 1 ))
done
(( failed == 0 )) || { log "step2: ${failed} target(s) without features"; exit 1; }
log "step2 done -> ${out}"

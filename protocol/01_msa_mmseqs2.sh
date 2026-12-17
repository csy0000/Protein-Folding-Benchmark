#!/usr/bin/env bash
# Step 1: shared ColabFold/GPU-MMseqs2 MSA for every target, one at a time on $GPU.
# Each target runs exactly runners/run_colabfold.sh's msa_build stage under CodeCarbon.
#   bash protocol/01_msa_mmseqs2.sh rep1
# Output: $PROTOCOL_ROOT/<rep>/01_msa_mmseqs2/
#   sequences/, manifest_used.csv, targets.csv, msa_runtimes.csv (target,rc,seconds,a3m),
#   predictions/<target>/colabfold/{carbon/colabfold_msa_build_emissions.csv,
#                                   msa_build_carbon.json, tmp_colabfold_msa_search/*.a3m}
source "$(dirname "$0")/lib.sh"; load_protocol
rep="${1:?usage: $0 <rep>}"
preflight || exit 1
out="${PROTOCOL_ROOT}/${rep}/01_msa_mmseqs2"
[[ -e "${out}/msa_runtimes.csv" ]] && { log "ABORT: ${out} already has results"; exit 1; }
mkdir -p "${out}/logs"
write_fastas "$out"
cp "${out}/manifest_used.csv" "${out}/targets.csv"
conda activate colabfold
failed=0
for target in $(target_ids); do
  tdir="${out}/predictions/${target}/colabfold"; mkdir -p "$tdir"
  log "${rep} step1 MMseqs2 MSA: ${target}"
  start="$(date +%s)"
  python scripts/run_command_with_codecarbon.py \
    --metadata-json "${tdir}/msa_build_carbon.json" --carbon-dir "${tdir}/carbon" \
    --label colabfold_msa_build --measure-power-secs "$MEASURE_POWER_SECS" -- \
    colabfold_search --mmseqs "$COLABFOLD_MMSEQS" --gpu 1 --threads 64 \
      "${out}/sequences/${target}.fasta" "$COLABFOLD_DB" "${tdir}/tmp_colabfold_msa_search" \
    > "${out}/logs/${target}.log" 2>&1
  rc=$?
  a3m="$(find "${tdir}/tmp_colabfold_msa_search" -maxdepth 1 -name '*.a3m' 2>/dev/null | head -1)"
  echo "${target},${rc},$(( $(date +%s) - start )),${a3m}" >> "${out}/msa_runtimes.csv"
  if (( rc != 0 )) || [[ -z "$a3m" ]]; then failed=$(( failed + 1 )); log "${target} FAILED rc=${rc}"; fi
done
(( failed == 0 )) || { log "step1: ${failed} target(s) failed"; exit 1; }
log "step1 done -> ${out}"

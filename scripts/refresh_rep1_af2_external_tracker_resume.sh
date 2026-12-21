#!/usr/bin/env bash
# Resume refresh_rep1_af2_external_tracker.sh from the combine step.
#
# The af2 inference re-run (external tracker, seed 1) already succeeded: 45/45, all
# CodeCarbon 3.2.3, RAM 0.0170 kWh against rounds 2-3's 0.0170. Only the post-processing
# failed, because the colabfold group's manifest held just openfold's 45 rows: the
# 2026-12-17 OpenFold weights re-run rewrote it with only the model it ran and the merge
# that restores the other three did not take effect. Repaired separately from
# metadata/prediction_manifest.before_openfold_weights.csv (180 rows, verified: all 45
# openfold rows match the superseded combine folder exactly).
#
#   bash scripts/refresh_rep1_af2_external_tracker_resume.sh
source "$(dirname "$0")/../protocol/lib.sh"; load_protocol
R=results/protocol_v1/rep1; I=$R/03_inference; TS=20261216_202908
CF=$I/${TS}_casp15_casp16_unique_lt1000_all_default_colabfold_rep1
MF=$I/${TS}_casp15_casp16_unique_lt1000_all_default_msa-free_rep1
AF=$I/${TS}_casp15_casp16_unique_lt1000_all_default-af2_rep1
C8=$I/${TS}_combine-8models-gpu_rep1; C9=$I/${TS}_combine-9models-gpu_rep1
MM=$I/${TS}_af2_mmseqs2_rep1; MMF=$I/${TS}_af2_mmseqs2_features_rep1

# What went wrong last time: a short group manifest silently yields a short combine
# (225 rows instead of 360). Refuse to build on one.
check_rows() {  # <manifest> <expected>
  local n; n=$(python3 -c "import csv,sys;print(sum(1 for _ in csv.DictReader(open(sys.argv[1]))))" "$1")
  [[ "$n" == "$2" ]] || { log "ABORT: $1 has $n rows, expected $2"; exit 1; }
  log "ok: $1 has $n rows"
}
check_rows "$CF/metadata/prediction_manifest.csv" 180
check_rows "$MF/metadata/prediction_manifest.csv" 135
check_rows "$AF/metadata/prediction_manifest.csv" 45

preflight || exit 1
source "$(conda info --base)/etc/profile.d/conda.sh"; conda activate folding-benchmark
log "tracker env: $CONDA_DEFAULT_ENV codecarbon $(python -c 'import codecarbon;print(codecarbon.__version__)' 2>/dev/null)"

OLD="$R/_superseded/af2_in_process_tracker_20261221_081714"
[[ -d "$C8" ]] && { mkdir -p "$OLD"; mv "$C8" "$OLD/combine-8models-gpu_rep1_partial_225rows"; }
[[ -d "$C9" ]] && mv "$C9" "$OLD/combine-9models-gpu_rep1_partial"

tmp_rapl="$(mktemp)"; bash scripts/log_rapl.sh "$tmp_rapl" "^$$\$" 5 & rapl_pid=$!
trap 'kill $rapl_pid 2>/dev/null' EXIT

status "rep1: rebuild the 8-model folder -> $C8"
python scripts/combine_8model_predictions.py --dest "$C8" \
  --msa-free-dir "$MF" --colabfold-dir "$CF" --af2-dir "$AF" || exit 1
check_rows "$C8/metadata/prediction_manifest.csv" 360
python scripts/fix_boltz2_shared_msa_attribution.py --run-dir "$C8" || exit 1
# openfold consumed the shared MSA but its rows carry no MSA build, because the weights
# re-run ran MODELS=openfold alone and no colabfold ran in that invocation. Charge it
# rep1's own colabfold cost, the way rounds 2-3 get it from their own pipeline.
python scripts/fix_boltz2_shared_msa_attribution.py --run-dir "$C8" --model openfold || exit 1
python scripts/build_combined_references.py --run-dir "$C8" --cache-dir data/cache/rcsb || exit 1
python scripts/score_combined_8models.py --run-dir "$C8" --match-mode sequence || exit 1

status "rep1: af2_mmseqs2 on the shared MSA -> $MM"
bash scripts/run_af2_mmseqs2.sh --rep rep1 --source-run "$CF" \
  --combine-dir "$C8" --out-prefix "$I/${TS}_af2_mmseqs2" --manifest "$TARGETS_CSV" \
  >> "$R/af2_external_tracker_rerun.log" 2>&1 || { log "af2_mmseqs2 re-run FAILED"; exit 1; }

status "rep1: rebuild the 9-model folder -> $C9"
python scripts/add_af2_mmseqs2_to_combine.py --src "$C8" --af2-mmseqs2-run "$MM" \
  --features-root "$MMF" --dest "$C9" || exit 1
check_rows "$C9/metadata/prediction_manifest.csv" 405
python scripts/fix_boltz2_shared_msa_attribution.py --run-dir "$C9" --model af2_mmseqs2 || exit 1
python scripts/fix_boltz2_shared_msa_attribution.py --run-dir "$C9" --model openfold || exit 1
python scripts/score_combined_8models.py --run-dir "$C9" --match-mode sequence || exit 1

kill $rapl_pid 2>/dev/null; tail -n +2 "$tmp_rapl" >> "$R/rapl.csv"; rm -f "$tmp_rapl"

status "rep1: regenerate summaries"
python protocol/04_summarize.py "$R" > "$R/summary/summary_stdout.log" 2>&1 || exit 1
python scripts/06_summarize_across_reps.py --protocol-v1 \
  --run-dirs results/protocol_v1/rep*/03_inference/*_combine-9models-gpu_rep* \
  --rep-labels rep1 rep2 rep3 \
  --nondeterministic-models af2,af2_mmseqs2,boltz2,chai1,openfold,protenix,colabfold \
  --cpu-corrections rep1=results/protocol_v1/rep1/summary/rapl_corrections.csv \
                    rep2=results/protocol_v1/rep2/summary/rapl_corrections.csv \
                    rep3=results/protocol_v1/rep3/summary/rapl_corrections.csv \
  --out-dir results/protocol_v1/replicate_summary_9models || exit 1
status "rep1: AF2 external-tracker refresh COMPLETE"

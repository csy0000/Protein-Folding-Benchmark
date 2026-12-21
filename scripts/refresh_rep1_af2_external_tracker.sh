#!/usr/bin/env bash
# One-off: re-run round 1's AF2 *inference* with the external CodeCarbon tracker, so all
# three rounds measure AF2 the same way.
#
# Why: round 1 ran the tracker inside the AF2 process. Besides the RAPL glitch (corrected
# separately), that double-counted the folding process's own memory. Round 1 reads
# af2 RAM 0.0445 kWh and af2_mmseqs2 0.0448 kWh against 0.0170/0.0169 in rounds 2-3;
# CPU and GPU are unaffected. This re-run replaces those two stages.
#
# Only inference is re-run. Step 1's A3Ms and step 2's features.pkl are reused as-is
# (45/45 of each verified present), so the 20 h AF2 MSA search is NOT repeated. Round 1's
# af2 seed was 1 (recorded in results/protocol_v1_rep1.log), and the seed drives MSA
# subsampling, so re-running at seed 1 reproduces the same structures to ~1e-4 lDDT:
# the accuracy numbers should not move, only the energy.
#
# Step 2's own RAM is +0.0149 kWh (+4%) high for the same reason and is NOT re-run:
# that would cost 20 h and 2.45 kWh to correct 0.0149 kWh. It stays documented instead.
#
#   bash scripts/refresh_rep1_af2_external_tracker.sh
source "$(dirname "$0")/../protocol/lib.sh"; load_protocol
R=results/protocol_v1/rep1; I=$R/03_inference; TS=20261216_202908
CF=$I/${TS}_casp15_casp16_unique_lt1000_all_default_colabfold_rep1
MF=$I/${TS}_casp15_casp16_unique_lt1000_all_default_msa-free_rep1
AF=$I/${TS}_casp15_casp16_unique_lt1000_all_default-af2_rep1
C8=$I/${TS}_combine-8models-gpu_rep1; C9=$I/${TS}_combine-9models-gpu_rep1
MM=$I/${TS}_af2_mmseqs2_rep1; MMF=$I/${TS}_af2_mmseqs2_features_rep1
MMS=$I/${TS}_af2_mmseqs2_score_rep1
FEAT=$R/02_msa_af2
for d in "$CF" "$MF" "$AF" "$C8" "$C9" "$MM" "$MMF" "$FEAT"; do
  [[ -d "$d" ]] || { log "missing $d"; exit 1; }
done
# The whole point of the re-run: refuse to start if the fix is not switched on.
[[ "${AF2_EXTERNAL_TRACKER:-0}" == "1" ]] || { log "ABORT: AF2_EXTERNAL_TRACKER != 1"; exit 1; }
n_feat=$(find "$FEAT" -name features.pkl | wc -l)
[[ "$n_feat" == "45" ]] || { log "ABORT: expected 45 features.pkl in $FEAT, found $n_feat"; exit 1; }
preflight || exit 1
# The tracker runs in whatever env the shell has active (03_inference.sh does the same):
# without this, the outer python is base miniforge, whose CodeCarbon is 3.2.7, not 3.2.3.
source "$(conda info --base)/etc/profile.d/conda.sh"; conda activate folding-benchmark
log "tracker env: $CONDA_DEFAULT_ENV codecarbon $(python -c 'import codecarbon;print(codecarbon.__version__)' 2>/dev/null)"

# Keep the superseded folders outside 03_inference: protocol/04_summarize.py globs
# *_combine-9models-gpu_* etc. there and aborts if a glob matches more than one.
OLD="$R/_superseded/af2_in_process_tracker_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$OLD"
status "rep1: moving the in-process-tracker AF2 folders to $OLD"
for d in "$AF" "$MM" "$MMF" "$MMS" "$C8" "$C9"; do
  [[ -d "$d" ]] && mv "$d" "$OLD/$(basename "$d")"
done

# Extend the round's RAPL log so protocol/04_summarize.py can glitch-check the new stages too.
tmp_rapl="$(mktemp)"; bash scripts/log_rapl.sh "$tmp_rapl" "^$$\$" 5 & rapl_pid=$!
trap 'kill $rapl_pid 2>/dev/null' EXIT

status "rep1: af2 inference, external tracker, reusing step-2 features (seed=1) -> $AF"
MANIFEST="$TARGETS_CSV" RESULTS_DIR="$AF" \
  AF2_REUSE_FEATURES_ROOT="${REPO_ROOT}/${FEAT}" AF2_REUSE_FEATURES_COST_ROOT="${REPO_ROOT}/${FEAT}" \
  AF2_RANDOM_SEED=1 \
  bash scripts/run_casp15_casp16_unique_lt1000_all_default_benchmark-af2.sh --no-resume \
  > "$R/af2_external_tracker_rerun.log" 2>&1 || { log "af2 re-run FAILED"; exit 1; }

status "rep1: rebuild the 8-model folder -> $C8"
python scripts/combine_8model_predictions.py --dest "$C8" \
  --msa-free-dir "$MF" --colabfold-dir "$CF" --af2-dir "$AF" || exit 1
python scripts/fix_boltz2_shared_msa_attribution.py --run-dir "$C8" || exit 1
# openfold's rows come from the colabfold group, where the weights re-run left them with no
# MSA build charged (it ran MODELS=openfold alone, so no colabfold ran in that invocation).
# Charge it rep1's own colabfold MSA cost, as rounds 2-3 get from their own pipeline.
python scripts/fix_boltz2_shared_msa_attribution.py --run-dir "$C8" --model openfold || exit 1
python scripts/build_combined_references.py --run-dir "$C8" --cache-dir data/cache/rcsb || exit 1
python scripts/score_combined_8models.py --run-dir "$C8" --match-mode sequence || exit 1

status "rep1: af2_mmseqs2 on the shared MSA -> ${I}/${TS}_af2_mmseqs2_rep1"
bash scripts/run_af2_mmseqs2.sh --rep rep1 --source-run "$CF" \
  --combine-dir "$C8" --out-prefix "$I/${TS}_af2_mmseqs2" --manifest "$TARGETS_CSV" \
  >> "$R/af2_external_tracker_rerun.log" 2>&1 || { log "af2_mmseqs2 re-run FAILED"; exit 1; }

status "rep1: rebuild the 9-model folder -> $C9"
python scripts/add_af2_mmseqs2_to_combine.py --src "$C8" --af2-mmseqs2-run "$MM" \
  --features-root "$MMF" --dest "$C9" || exit 1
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

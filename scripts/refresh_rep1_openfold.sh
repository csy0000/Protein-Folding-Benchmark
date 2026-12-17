#!/usr/bin/env bash
# One-off: re-run round 1's openfold with OpenFold's own weights (protocol/config.env), so
# round 1 matches rounds 2-3. Same shared MMseqs2 A3Ms, same GPU, CodeCarbon 3.2.3 as usual.
# Rebuilds the 8- and 9-model folders, re-scores, and regenerates the summaries.
#   bash scripts/refresh_rep1_openfold.sh
source "$(dirname "$0")/../protocol/lib.sh"; load_protocol
R=results/protocol_v1/rep1; I=$R/03_inference; TS=20261216_202908
CF=$I/${TS}_casp15_casp16_unique_lt1000_all_default_colabfold_rep1
MF=$I/${TS}_casp15_casp16_unique_lt1000_all_default_msa-free_rep1
AF=$I/${TS}_casp15_casp16_unique_lt1000_all_default-af2_rep1
C8=$I/${TS}_combine-8models-gpu_rep1; C9=$I/${TS}_combine-9models-gpu_rep1
MM=$I/${TS}_af2_mmseqs2_rep1; MMF=$I/${TS}_af2_mmseqs2_features_rep1
for d in "$CF" "$MF" "$AF" "$C8" "$C9" "$MM" "$MMF"; do [[ -d "$d" ]] || { log "missing $d"; exit 1; }; done
preflight || exit 1
# The tracker runs in whatever env the shell has active (03_inference.sh does the same):
# without this, the outer python is base miniforge, whose CodeCarbon is 3.2.7, not 3.2.3.
source "$(conda info --base)/etc/profile.d/conda.sh"; conda activate folding-benchmark
log "tracker env: $CONDA_DEFAULT_ENV codecarbon $(python -c 'import codecarbon;print(codecarbon.__version__)' 2>/dev/null)"
# Extend the round's RAPL log so protocol/04_summarize.py can glitch-check the new stages too.
tmp_rapl="$(mktemp)"; bash scripts/log_rapl.sh "$tmp_rapl" "^$$\$" 5 & rapl_pid=$!
trap 'kill $rapl_pid 2>/dev/null' EXIT
bak="$CF/metadata/prediction_manifest.before_openfold_weights.csv"
[[ -e "$bak" ]] || cp "$CF/metadata/prediction_manifest.csv" "$bak"
status "rep1: re-running openfold with OpenFold weights -> $CF"
MANIFEST="$TARGETS_CSV" RESULTS_DIR="$CF" MODELS=openfold \
  bash scripts/run_casp15_casp16_unique_lt1000_all_default_benchmark-colabfold.sh --no-resume \
  > "$R/openfold_weights_rerun.log" 2>&1 || { log "openfold re-run FAILED"; exit 1; }
# run_manifest_predictions.sh rewrites the manifest with only the models it ran: put the
# other three models' rows back, keeping the fresh openfold rows.
conda run -n folding-benchmark python - "$bak" "$CF/metadata/prediction_manifest.csv" <<'PY'
import csv, sys
old, new = sys.argv[1], sys.argv[2]
rows_old = list(csv.DictReader(open(old))); rows_new = list(csv.DictReader(open(new)))
fresh = {(r["domain_id"], r["model"]): r for r in rows_new if r["model"] == "openfold"}
assert len(fresh) == 45, f"expected 45 fresh openfold rows, got {len(fresh)}"
merged = [fresh.get((r["domain_id"], r["model"]), r) for r in rows_old]
assert len(merged) == len(rows_old)
with open(new, "w", newline="") as f:
    w = csv.DictWriter(f, fieldnames=list(rows_old[0])); w.writeheader(); w.writerows(merged)
print(f"manifest merged: {len(merged)} rows, {len(fresh)} openfold refreshed")
PY
status "rep1: refresh openfold in the 8-model folder"
python scripts/combine_8model_predictions.py --dest "$C8" --msa-free-dir "$MF" \
  --colabfold-dir "$CF" --af2-dir "$AF" --only-models openfold || exit 1
python scripts/fix_boltz2_shared_msa_attribution.py --run-dir "$C8" || exit 1
conda run -n folding-benchmark python scripts/score_combined_8models.py --run-dir "$C8" --match-mode sequence || exit 1
status "rep1: rebuild the 9-model folder"
# Keep the old folder outside 03_inference: protocol/04_summarize.py globs
# *_combine-9models-gpu_* there and aborts if it matches more than one.
mkdir -p "$R/_superseded"; mv "$C9" "$R/_superseded/combine-9models-gpu_rep1_$(date +%H%M%S)"
python scripts/add_af2_mmseqs2_to_combine.py --src "$C8" --af2-mmseqs2-run "$MM" \
  --features-root "$MMF" --dest "$C9" || { log "9-model rebuild FAILED"; exit 1; }
python scripts/fix_boltz2_shared_msa_attribution.py --run-dir "$C9" --model af2_mmseqs2 || exit 1
conda run -n folding-benchmark python scripts/score_combined_8models.py --run-dir "$C9" --match-mode sequence || exit 1
kill $rapl_pid 2>/dev/null; tail -n +2 "$tmp_rapl" >> "$R/rapl.csv"; rm -f "$tmp_rapl"
status "rep1: regenerate summaries"
conda run -n folding-benchmark python protocol/04_summarize.py "$R" > "$R/summary/summary_stdout.log" 2>&1 || exit 1
conda run -n folding-benchmark python scripts/06_summarize_across_reps.py --protocol-v1 \
  --run-dirs "$C9" --rep-labels rep1 \
  --cpu-corrections "rep1=$R/summary/rapl_corrections.csv" \
  --out-dir results/protocol_v1/replicate_summary_9models || exit 1
status "rep1: openfold weights refresh COMPLETE"

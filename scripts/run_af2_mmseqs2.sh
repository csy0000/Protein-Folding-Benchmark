#!/usr/bin/env bash
# af2_mmseqs2 for one replicate: official AlphaFold2 (params_model_1) on the shared
# ColabFold/GPU-MMseqs2 MSA with no templates, i.e. run like colabfold/openfold/boltz2/protenix.
#
#   bash scripts/run_af2_mmseqs2.sh \
#     --rep rep1 \
#     --source-run results/20260603_142659_casp15_casp16_unique_lt1000_all_default_colabfold \
#     --combine-dir results/2026-06-09-combine-8models-gpu \
#     --out-prefix results/20261024_af2_mmseqs2
#
# --source-run  the colabfold-group run whose A3Ms openfold/protenix consumed in this rep
# --combine-dir the rep's 8-model deliverable; af2/colabfold/openfold predictions, references
#               and manifest rows are copied from it for side-by-side scoring (read only)
#
# Writes <out-prefix>_features_<rep>/, <out-prefix>_<rep>/ (predictions) and
# <out-prefix>_score_<rep>/ (af2, af2_mmseqs2, colabfold, openfold scored together).
# Resumable: existing features and rank_001.pdb are kept. Seed = the rep number, as for af2.
set -euo pipefail

REP="" SOURCE_RUN="" COMBINE_DIR="" OUT_PREFIX="" MANIFEST="${MANIFEST:-data/casp15_casp16_target_manifest_prefiltered_use.csv}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --rep) REP="$2"; shift 2 ;;
    --source-run) SOURCE_RUN="$2"; shift 2 ;;
    --combine-dir) COMBINE_DIR="$2"; shift 2 ;;
    --out-prefix) OUT_PREFIX="$2"; shift 2 ;;
    --manifest) MANIFEST="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done
[[ -n "$REP" && -n "$SOURCE_RUN" && -n "$COMBINE_DIR" && -n "$OUT_PREFIX" ]] \
  || { echo "usage: $0 --rep REP --source-run DIR --combine-dir DIR --out-prefix PREFIX [--manifest CSV]" >&2; exit 2; }

CONDA_BASE="$(conda info --base)"
source "${CONDA_BASE}/etc/profile.d/conda.sh"
conda activate folding-benchmark

SEED="${REP//[!0-9]/}"; SEED="${SEED:-1}"
FEAT_ROOT="${OUT_PREFIX}_features_${REP}"
RUN_DIR="${OUT_PREFIX}_${REP}"
SCORE_DIR="${OUT_PREFIX}_score_${REP}"
log() { echo "[$(date -Iseconds)] $*"; }

log "${REP}: building features (MMseqs2 MSA, no templates) -> ${FEAT_ROOT}"
mkdir -p "$FEAT_ROOT"
if ! CUDA_VISIBLE_DEVICES="" PYTHONPATH="${PWD}/models/alphafold" conda run --no-capture-output -n af2 \
    python scripts/build_af2_mmseqs2_features.py --source-run "$SOURCE_RUN" --out-root "$FEAT_ROOT" \
    >"${FEAT_ROOT}/build.log" 2>&1; then
  grep -v Warning "${FEAT_ROOT}/build.log" | grep FAILED >&2 || true
  log "ERROR: feature building failed, see ${FEAT_ROOT}/build.log"; exit 1
fi

log "${REP}: af2_mmseqs2 inference (seed ${SEED}) -> ${RUN_DIR}"
MANIFEST="$MANIFEST" RESULTS_DIR="$RUN_DIR" MODELS=af2_mmseqs2 \
  AF2_REUSE_FEATURES_ROOT="${PWD}/${FEAT_ROOT}" AF2_RANDOM_SEED="$SEED" \
  bash scripts/run_casp15_casp16_unique_lt1000_all_default_benchmark-af2.sh --resume

log "${REP}: assembling ${SCORE_DIR}"
rm -rf "$SCORE_DIR"
mkdir -p "${SCORE_DIR}/metadata" "${SCORE_DIR}/references"
python - "$COMBINE_DIR" "$RUN_DIR" "$SCORE_DIR" <<'PY'
import csv, shutil, sys
from pathlib import Path
combine, run, score = map(Path, sys.argv[1:4])
compare = {"af2", "colabfold", "openfold"}
run_rows = list(csv.DictReader(open(run / "metadata" / "prediction_manifest.csv")))
ok = [r for r in run_rows if r["success"].lower() == "true"]
print(f"af2_mmseqs2: {len(ok)}/{len(run_rows)} predictions succeeded")
targets = {r["target_id"] for r in run_rows}
st = [r for r in csv.DictReader(open(combine / "metadata" / "scoring_targets.csv")) if r["target_id"] in targets]
for r in st:
    t = r["target_id"]
    for m in compare:
        shutil.copytree(combine / "predictions" / t / m, score / "predictions" / t / m)
    src = run / "predictions" / t / "af2_mmseqs2"
    if (src / "rank_001.pdb").is_file():
        shutil.copytree(src, score / "predictions" / t / "af2_mmseqs2")
    shutil.copy2(r["reference_pdb"], score / "references" / f"{t}.pdb")
    r["reference_pdb"] = str(score / "references" / f"{t}.pdb")
with open(score / "metadata" / "scoring_targets.csv", "w", newline="") as fh:
    w = csv.DictWriter(fh, fieldnames=list(st[0])); w.writeheader(); w.writerows(st)
rows = [r for r in csv.DictReader(open(combine / "metadata" / "prediction_manifest.csv"))
        if r["model"] in compare and r["target_id"] in targets] + run_rows
fields = list(dict.fromkeys(k for r in rows for k in r))
with open(score / "metadata" / "prediction_manifest.csv", "w", newline="") as fh:
    w = csv.DictWriter(fh, fieldnames=fields, restval=""); w.writeheader(); w.writerows(rows)
PY

# Like boltz2, af2_mmseqs2 reads a prebuilt MSA: charge it this rep's ColabFold MSA build cost.
python scripts/fix_boltz2_shared_msa_attribution.py --run-dir "$SCORE_DIR" --model af2_mmseqs2 >/dev/null

log "${REP}: scoring"
python scripts/score_combined_8models.py --run-dir "$SCORE_DIR" --match-mode sequence >"${SCORE_DIR}/scoring.log" 2>&1 \
  || { log "ERROR: scoring failed, see ${SCORE_DIR}/scoring.log"; exit 1; }
python - "$SCORE_DIR" <<'PY'
import csv, sys
from pathlib import Path
rows = list(csv.DictReader(open(Path(sys.argv[1]) / "scores" / "all_targets_model_summary.csv")))
print(f"{'model':<12} {'targets ok':>10} {'mean lDDT-Ca':>13}")
for r in sorted(rows, key=lambda r: -float(r["mean_best_lddt_ca"] or 0)):
    print(f"{r['model']:<12} {r['n_targets_success']:>10} {float(r['mean_best_lddt_ca']):>13.4f}")
PY
log "${REP}: DONE -> ${SCORE_DIR}"

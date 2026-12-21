#!/usr/bin/env bash
# End-to-end smoke test on ONE target (T1104, 117 residues): every model, the MSAs
# (MSA_SOURCE=build: the full AF2 database search and a MMseqs2 search, through the real
# protocol driver; precomputed: the package's MSAs), combine, references, scoring.
# ~1-2 h with build, minutes with precomputed. Also downloads every model's weights on
# first use. Run this before committing days of GPU time to 05_run_replicate.sh.
#
#   bash reproduction/scripts/04_smoke_test.sh
#
# PASS = every model produced a structure, and each model's lDDT-Cα on T1104 is close to
# the reference (deterministic models within 0.01, sampling models within 0.10).
# With MSA_SOURCE=build the smoke round runs all 9 models (protocol v1); with precomputed
# it runs the 8 that step 5 covers, and af2_mmseqs2 is checked later by step 7.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_config

SMOKE_TARGET="${SMOKE_TARGET:-T1104}"
smoke_csv="${OUTPUT_DIR}/smoke_targets.csv"
python3 - "${REPRO_DIR}/reference/casp15_casp16_targets_45.csv" "$smoke_csv" "$SMOKE_TARGET" <<'PY'
import csv, sys
src, dst, target = sys.argv[1:]
rows = list(csv.DictReader(open(src)))
keep = [r for r in rows if r["domain_id"] == target]
if not keep:
    sys.exit(f"{target} is not in the 45-target list")
w = csv.DictWriter(open(dst, "w", newline=""), fieldnames=rows[0].keys())
w.writeheader(); w.writerows(keep)
PY

for d in results/repro_smoke_msa-free results/repro_smoke_colabfold results/repro_smoke_af2 \
         results/repro_smoke_combine results/repro_protocol/smoke; do
  if [[ -e "$d" ]]; then
    log "Removing previous smoke output ${d}"
    rm -rf "$d"
  fi
done

TARGETS_CSV="$smoke_csv" AF2_REUSE_ACROSS_REPS=0 MIN_SUCCESS_RATE=1.0 \
  bash "${REPRO_DIR}/scripts/05_run_replicate.sh" smoke

# build mode runs the protocol driver, whose deliverable is named by timestamp; precomputed
# mode writes results/repro_smoke_combine. 05 records whichever it produced.
SMOKE_COMBINE="$(sed -n 's/^combine_dir=//p' "${OUTPUT_DIR}/combine_sources_smoke.txt" 2>/dev/null | tail -1)"
SMOKE_COMBINE="${SMOKE_COMBINE:-results/repro_smoke_combine}"
[[ -d "${SMOKE_COMBINE}/scores" ]] || die "no scores in ${SMOKE_COMBINE}; the smoke round did not finish"
log "Smoke deliverable: ${SMOKE_COMBINE}"

conda run --no-capture-output -n folding-benchmark python - "$SMOKE_TARGET" "${REPRO_DIR}/reference/expected_per_target_scores.csv" "$SMOKE_COMBINE" <<'PY'
import csv, statistics, sys
from pathlib import Path
target, ref_csv, combine_dir = sys.argv[1:]
ref = {}
for r in csv.DictReader(open(ref_csv)):
    if r["target_id"] == target and r["lddt_ca"]:
        ref.setdefault(r["model"], []).append(float(r["lddt_ca"]))
yours = {r["model"]: float(r["lddt_ca"]) for r in csv.DictReader(open(Path(combine_dir) / "scores" / f"{target}_scores.csv")) if r.get("lddt_ca")}
deterministic = {"esmfold", "omegafold"}
bad = 0
print(f"{'model':<10} {'reference':>10} {'yours':>8} {'delta':>8}  verdict")
for model in sorted(ref):
    r = statistics.fmean(ref[model])
    if model not in yours:
        # Only step 7 produces af2_mmseqs2 in precomputed mode; absent here is not a failure.
        if model == "af2_mmseqs2":
            print(f"{model:<10} {r:>10.4f} {'n/a':>8}            skipped (step 7)"); continue
        print(f"{model:<10} {r:>10.4f} {'missing':>8}            FAIL"); bad += 1; continue
    tol = 0.01 if model in deterministic else 0.10
    d = yours[model] - r
    ok = abs(d) <= tol
    bad += not ok
    print(f"{model:<10} {r:>10.4f} {yours[model]:>8.4f} {d:>+8.4f}  {'PASS' if ok else 'FAIL'} (tol {tol})")
print("SMOKE TEST:", "PASS" if bad == 0 else f"FAIL ({bad} model(s))")
sys.exit(1 if bad else 0)
PY
log "Smoke timings per model: see ${SMOKE_COMBINE}/metadata/prediction_manifest.csv (total_runtime_sec)"

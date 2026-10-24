# Run helpers shared by 05_run_replicate.sh and 07_af2_mmseqs2.sh. Source after common.sh
# and load_config.

# Runtime and energy are what is measured, so never share the GPUs with another job.
wait_for_idle_gpus() {
  [[ "${SKIP_GPU_IDLE_CHECK:-0}" == "1" ]] && return 0
  local tries=0
  while [[ -n "$(nvidia-smi --query-compute-apps=pid --format=csv,noheader 2>/dev/null | tr -d '[:space:]')" ]]; do
    (( tries >= 60 )) && die "GPUs still busy after 60 min; another job is running. Timing would be skewed."
    log "GPU busy (another CUDA process is running); waiting 60 s"
    sleep 60
    tries=$((tries + 1))
  done
  nvidia-smi -i "$GPU" >/dev/null 2>&1 || die "GPU ${GPU} is not healthy (nvidia-smi fails). A hung GPU needs a reboot."
}

# Exit 1 if fewer than MIN_SUCCESS_RATE of a group's predictions succeeded. The group
# scripts exit 0 even when everything failed, so this is the only reliable signal.
require_group() {
  local dir="$1" label="$2"
  python - "${dir}/metadata/prediction_manifest.csv" "$MIN_SUCCESS_RATE" "$label" <<'PY'
import csv, sys
path, threshold, label = sys.argv[1], float(sys.argv[2]), sys.argv[3]
try:
    rows = list(csv.DictReader(open(path)))
except FileNotFoundError:
    print(f"GATE {label}: no manifest at {path}"); sys.exit(1)
ok = [r for r in rows if str(r.get("success", "")).lower() == "true"]
bad = [f"{r['domain_id']}/{r['model']}" for r in rows if r not in ok]
rate = len(ok) / len(rows) if rows else 0.0
print(f"GATE {label}: {len(ok)}/{len(rows)} succeeded ({rate:.1%}), threshold {threshold:.0%}")
if bad:
    print("  failed: " + ", ".join(bad))
sys.exit(0 if rows and rate >= threshold else 1)
PY
}

failed_count() {
  python - "$1/metadata/prediction_manifest.csv" <<'PY'
import csv, sys
rows = list(csv.DictReader(open(sys.argv[1])))
print(sum(1 for r in rows if str(r.get("success", "")).lower() != "true"))
PY
}

run_group() {   # <group script suffix> <results dir> [extra env assignments...]
  local suffix="$1" dir="$2"; shift 2
  env MANIFEST="$TARGETS_CSV" RESULTS_DIR="$dir" "$@" \
    bash "scripts/run_casp15_casp16_unique_lt1000_all_default_benchmark-${suffix}.sh" --resume
}

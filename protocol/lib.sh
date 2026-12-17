# Shared helpers for the protocol scripts. Source from the repo root after config.env.
set -uo pipefail
log()    { echo "[$(date -Iseconds)] $*"; }
status() { echo "$*" > "${STATUS_FILE:-/dev/null}"; log "STATUS: $*"; }

load_protocol() {
  REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  cd "$REPO_ROOT"
  set -a; source protocol/config.env; set +a
  # A smoke test may override the target list; everything else is fixed.
  TARGETS_CSV="${PROTOCOL_TARGETS_OVERRIDE:-$TARGETS_CSV}"
  PROTOCOL_ROOT="${PROTOCOL_ROOT_OVERRIDE:-$PROTOCOL_ROOT}"
  source "$(conda info --base)/etc/profile.d/conda.sh"
  export CUDA_DEVICE_ORDER=PCI_BUS_ID CUDA_VISIBLE_DEVICES="$GPU"
  export PFB_CARBON_TRACKING_MODE PFB_CARBON_COUNTRY
}

# CodeCarbon reads CPU energy from Intel RAPL; the counters are root-only after every reboot.
require_rapl_readable() {
  local f
  for f in /sys/class/powercap/intel-rapl:*/energy_uj; do
    cat "$f" >/dev/null 2>&1 && continue
    log "ABORT: ${f} unreadable; CodeCarbon would estimate CPU energy instead of measuring it."
    log "       Fix (root, resets at reboot): sudo chmod o+r /sys/class/powercap/intel-rapl:*/energy_uj"
    return 1
  done
}

require_codecarbon_version() {
  local env version bad=0
  for env in $CODECARBON_ENVS; do
    version="$(conda run -n "$env" python -c 'import codecarbon; print(codecarbon.__version__)' 2>/dev/null | tail -1)"
    log "CodeCarbon in ${env}: ${version:-<missing>}"
    [[ "$version" == "$CODECARBON_VERSION" ]] || bad=1
  done
  (( bad == 0 )) || { log "ABORT: run protocol/00_setup_codecarbon.sh (need ${CODECARBON_VERSION} everywhere)"; return 1; }
}

require_gpus_idle() {
  local busy
  busy="$(nvidia-smi --query-gpu=index,utilization.gpu,memory.used --format=csv,noheader,nounits \
          | awk -F', *' -v m="$UTIL_IDLE_MAX" '$2>m || $3>500 {print "GPU" $1 " util=" $2 "% mem=" $3 "MiB"}')"
  [[ -z "$busy" ]] || { log "ABORT: GPUs not idle: ${busy}"; return 1; }
}

log_environment() {
  log "protocol=${PROTOCOL_VERSION} kernel=$(uname -r) driver=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1)" \
      "microcode=$(grep -m1 microcode /proc/cpuinfo | awk '{print $3}') tracking_mode=${PFB_CARBON_TRACKING_MODE} country=${PFB_CARBON_COUNTRY}"
  nvidia-smi --query-gpu=index,name,pci.bus_id,utilization.gpu,power.draw --format=csv,noheader
}

preflight() {
  log_environment
  require_rapl_readable && require_codecarbon_version && require_gpus_idle
}

# FASTAs exactly as the inference pipeline writes them (the header ends up in A3M names).
write_fastas() {
  local out="$1"
  conda run -n folding-benchmark python scripts/prepare_manifest_fastas.py \
    --manifest "$TARGETS_CSV" --out-root "$out" --include-status All --max-length 999 >/dev/null
}

target_ids() { python3 -c "import csv,sys; [print(r['domain_id']) for r in csv.DictReader(open(sys.argv[1])) if int(r['target_length'])<=999]" "$TARGETS_CSV"; }

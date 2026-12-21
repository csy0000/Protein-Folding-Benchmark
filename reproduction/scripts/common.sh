# Shared helpers, sourced by every reproduction script. Not meant to be run directly.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
REPRO_DIR="${REPO_ROOT}/reproduction"
CONFIG_FILE="${CONFIG_FILE:-${REPRO_DIR}/config.env}"
OUTPUT_DIR="${REPO_ROOT}/reproduction_output"
mkdir -p "${OUTPUT_DIR}/logs"

log()  { echo "[$(date -Iseconds)] $*"; }
die()  { echo "[$(date -Iseconds)] ERROR: $*" >&2; exit 1; }

load_config() {
  [[ -f "$CONFIG_FILE" ]] || die "No config at ${CONFIG_FILE}. Run: cp reproduction/scripts/config.env.example reproduction/config.env  and edit it."
  # shellcheck disable=SC1090
  source "$CONFIG_FILE"
  command -v conda >/dev/null 2>&1 || die "conda is not on PATH. Install Miniforge first (see reproduction/README.md)."
  CONDA_BASE="$(conda info --base)"
  # shellcheck disable=SC1091
  source "${CONDA_BASE}/etc/profile.d/conda.sh"
  export OPENFOLD_BIN="${OPENFOLD_BIN:-${CONDA_BASE}/envs/openfold/bin}"
  export AF2_DATA_DIR COLABFOLD_DB COLABFOLD_MMSEQS PROTENIX_MODEL_NAME
  export AF2_MODEL_PRESET AF2_DB_PRESET AF2_MAX_TEMPLATE_DATE COLABFOLD_SEARCH_THREADS
  # Measurement protocol v1. Defaults match protocol/config.env, so a config.env written
  # for an older version of this kit still runs under the published setup.
  export CODECARBON_VERSION="${CODECARBON_VERSION:-3.2.3}"
  export CODECARBON_ENVS="${CODECARBON_ENVS:-folding-benchmark af2 colabfold}"
  export PFB_CARBON_TRACKING_MODE="${PFB_CARBON_TRACKING_MODE:-process}"
  export PFB_CARBON_COUNTRY="${PFB_CARBON_COUNTRY:-KOR}"
  export WORLD_INTENSITY_G_PER_KWH="${WORLD_INTENSITY_G_PER_KWH:-475}"
  export MEASURE_POWER_SECS="${MEASURE_POWER_SECS:-1}"
  export AF2_EXTERNAL_TRACKER="${AF2_EXTERNAL_TRACKER:-1}"
  export AF2_CARBON_MEASURE_POWER_SECS="${MEASURE_POWER_SECS}"
  export OPENFOLD_PARAMS_DIR="${OPENFOLD_PARAMS_DIR:-weights/openfold_params}"
  export OPENFOLD_PARAM_PATH="${OPENFOLD_PARAM_PATH:-weights/openfold_params/finetuning_ptm_2.pt}"
  export OPENFOLD_CONFIG_PRESET="${OPENFOLD_CONFIG_PRESET:-model_1_ptm}"
  export UTIL_IDLE_MAX="${UTIL_IDLE_MAX:-5}"
  case "${MSA_SOURCE:-}" in
    precomputed|build) ;;
    *) die "MSA_SOURCE in ${CONFIG_FILE} must be 'precomputed' or 'build' (got '${MSA_SOURCE:-}'). Ask the person which one they want (agent_instruction.md, step 0)." ;;
  esac
  cd "$REPO_ROOT"
}

# --- Protocol v1 measurement gates -------------------------------------------------
# CodeCarbon reads CPU energy from Intel RAPL, whose counters are root-readable only after
# every reboot. Without them CodeCarbon silently switches to a TDP estimate, which is a
# different quantity from the reference's measured CPU energy.
rapl_readable() {
  local f
  for f in /sys/class/powercap/intel-rapl:*/energy_uj; do
    cat "$f" >/dev/null 2>&1 || return 1
  done
  # No RAPL at all (AMD, a VM, a non-Intel host) is also a failure to measure it.
  compgen -G "/sys/class/powercap/intel-rapl:*/energy_uj" >/dev/null
}

RAPL_FIX_HINT='sudo chmod o+r /sys/class/powercap/intel-rapl:*/energy_uj   (needs root; resets at every reboot)'

# Every env that hosts a tracker must have the pinned CodeCarbon, or the energy columns of
# different stages are produced by different measurement methods.
codecarbon_version_in() { conda run -n "$1" python -c 'import codecarbon; print(codecarbon.__version__)' 2>/dev/null | tail -1; }

check_codecarbon_envs() {   # prints one "<env> <version>" line per env; returns 1 on any mismatch
  local env version bad=0
  for env in $CODECARBON_ENVS; do
    version="$(codecarbon_version_in "$env")"
    echo "${env} ${version:-<missing>}"
    [[ "$version" == "$CODECARBON_VERSION" ]] || bad=1
  done
  return $bad
}

# Precomputed-MSA package (MSA_SOURCE=precomputed). 02_download_databases.sh writes the
# .verified marker after every file passed its SHA-256 check.
precomputed_msas_ready() {
  [[ -f "${PRECOMPUTED_MSA_DIR}/.verified" && -f "${PRECOMPUTED_MSA_DIR}/SHA256SUMS" ]]
}

require_precomputed_msas() {
  precomputed_msas_ready || die "MSA_SOURCE=precomputed but ${PRECOMPUTED_MSA_DIR} is not a verified package. Run: bash reproduction/scripts/02_download_databases.sh precomputed"
}

# Cost records of the published replicate whose MSA build cost a kit replicate is charged.
# Replicates beyond the published ones (and the smoke test) use rep1's.
precomputed_cost_rep() {
  if [[ -d "${PRECOMPUTED_MSA_DIR}/mmseqs2_cost/$1" ]]; then echo "$1"; else echo "rep1"; fi
}

# AF2 features + published search cost for a kit replicate: af2/<rep>/predictions (package
# v2, one search per published replicate), rep1's for other labels, or af2/predictions
# (package v1, which shipped only rep1's search).
precomputed_af2_root() {
  local d
  for d in "${PRECOMPUTED_MSA_DIR}/af2/$1/predictions" "${PRECOMPUTED_MSA_DIR}/af2/rep1/predictions" \
           "${PRECOMPUTED_MSA_DIR}/af2/predictions"; do
    [[ -d "$d" ]] && { echo "$d"; return 0; }
  done
  die "No AF2 features in ${PRECOMPUTED_MSA_DIR}/af2"
}

# Same GPU pinning the original replicate driver used. Inside the masked process the
# chosen physical GPU is exposed as cuda:0.
export_gpu_env() {
  # CUDA numbers GPUs fastest-first by default, which differs from nvidia-smi on mixed-model
  # machines. PCI order makes GPU=<n> the card nvidia-smi calls <n>.
  export CUDA_DEVICE_ORDER=PCI_BUS_ID
  export CUDA_VISIBLE_DEVICES="${GPU}"
  export OPENFOLD_DEVICE=cuda:0
  export CHAI1_DEVICE=cuda:0
  export BOLTZ_ACCELERATOR=gpu
  export ESMFOLD_CPU_ONLY=0
  export OMEGAFOLD_DEVICE=cuda:0
  export COLABFOLD_SEARCH_GPU=1   # boolean: run colabfold_search on GPU
}

# OpenFold's own released weights. The aqlaboratory/openfold download link has been down,
# so the reference run took the file from the community mirror below; the checksum is the
# one the published rounds ran with, and 01_install.sh refuses anything else.
OPENFOLD_PARAM_URL="https://huggingface.co/nz/OpenFold/resolve/main/finetuning_ptm_2.pt"
OPENFOLD_PARAM_SHA256="aff88a4534f500bcd4509584c2a6ce824417b31f4efaa5b17d19b4c97a8aaa49"

# The 8 conda environments the benchmark uses (env name == file in reproduction/envs/).
BENCH_ENVS=(folding-benchmark esmfold omegafold boltz chai1 colabfold openfold protenix af2)

# Model source trees cloned under models/, pinned to the commits the reference run used.
# name|url|commit
MODEL_REPOS=(
  "alphafold|https://github.com/google-deepmind/alphafold.git|c77e5d2"
  "boltz|https://github.com/jwohlwend/boltz.git|cb04aec"
  "chai-lab|https://github.com/chaidiscovery/chai-lab.git|c544fb1"
  "esmfold|https://github.com/facebookresearch/esm.git|2b36991"
  "omegafold|https://github.com/HeliXonProtein/OmegaFold.git|313c873"
  "openfold|https://github.com/aqlaboratory/openfold.git|4b41059"
  "protenix|https://github.com/bytedance/Protenix.git|c3bfc36"
)

#!/usr/bin/env bash
# Preflight check. Read-only: prints PASS/WARN/FAIL for everything the benchmark needs
# and exits non-zero if anything is FAIL. Safe to run at any time, as often as you like.
#
#   bash reproduction/scripts/00_check_prereqs.sh            # full check
#   bash reproduction/scripts/00_check_prereqs.sh --stage install   # skip DB/weight checks
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

STAGE="all"
[[ "${1:-}" == "--stage" ]] && STAGE="${2:-all}"

FAILS=0; WARNS=0
pass() { printf '  [PASS] %s\n' "$*"; }
warn() { printf '  [WARN] %s\n' "$*"; WARNS=$((WARNS + 1)); }
fail() { printf '  [FAIL] %s\n' "$*"; FAILS=$((FAILS + 1)); }

load_config

echo "== System"
[[ "$(uname -s)" == "Linux" ]] && pass "Linux" || fail "Linux required (got $(uname -s))"
if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi >/dev/null 2>&1; then
  pass "nvidia-smi works"
  nvidia-smi --query-gpu=index,name,memory.total,driver_version --format=csv,noheader | sed 's/^/         /'
  mem="$(nvidia-smi -i "$GPU" --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null | tr -d ' ')"
  if [[ -z "$mem" ]]; then fail "GPU=${GPU} from config.env is not visible"
  elif (( mem < 23000 )); then warn "GPU ${GPU} has ${mem} MiB; reference used 24 GB. Long targets may OOM."
  else pass "GPU ${GPU}: ${mem} MiB"; fi
else
  fail "nvidia-smi missing or failing (NVIDIA driver not working)"
fi
cores="$(nproc)"; (( cores >= 16 )) && pass "${cores} CPU threads" || warn "${cores} CPU threads; AF2 MSA search will be very slow"
ram_gb="$(awk '/MemTotal/ {print int($2/1024/1024)}' /proc/meminfo)"
(( ram_gb >= 128 )) && pass "${ram_gb} GiB RAM" || warn "${ram_gb} GiB RAM; MMseqs2 GPU search and AF2 jackhmmer want >=128 GiB"
for tool in git wget aria2c rsync; do
  command -v "$tool" >/dev/null 2>&1 && pass "$tool" || warn "$tool not on PATH (needed for downloads)"
done

echo "== Repository"
for f in scripts/run_two_more_reps.sh scripts/combine_8model_predictions.py scripts/run_af2_split_pipeline.py; do
  [[ -f "$f" ]] && pass "$f" || fail "$f missing"
done
grep -q -- '--msa-free-dir' scripts/combine_8model_predictions.py \
  && pass "combine script supports --msa-free-dir (replicate support present)" \
  || fail "scripts/combine_8model_predictions.py lacks --msa-free-dir: repository is older than the reproduction kit"
grep -q 'AF2_REUSE_FEATURES_ROOT' scripts/run_manifest_predictions.sh \
  && pass "AF2 feature reuse supported" \
  || fail "scripts/run_manifest_predictions.sh lacks AF2_REUSE_FEATURES_ROOT: repository is older than the reproduction kit"

echo "== Model source trees (models/)"
for entry in "${MODEL_REPOS[@]}"; do
  IFS='|' read -r name _url commit <<<"$entry"
  if [[ -d "models/${name}/.git" ]]; then
    head="$(git -C "models/${name}" rev-parse --short=7 HEAD)"
    [[ "$head" == "${commit:0:7}" ]] && pass "models/${name} @ ${head}" || warn "models/${name} @ ${head}, reference used ${commit}"
  else
    fail "models/${name} not cloned"
  fi
done

echo "== Conda environments"
for env in "${BENCH_ENVS[@]}"; do
  if conda env list | awk '{print $1}' | grep -qx "$env"; then pass "env ${env}"; else fail "env ${env} missing"; fi
done
if conda env list | awk '{print $1}' | grep -qx folding-benchmark; then
  for bin in USalign TMscore; do
    conda run -n folding-benchmark which "$bin" >/dev/null 2>&1 && pass "$bin in folding-benchmark" || fail "$bin not in folding-benchmark env"
  done
fi
echo "== Measurement protocol v1 (energy numbers depend on all of this)"
while read -r env version; do
  if [[ "$version" == "$CODECARBON_VERSION" ]]; then pass "codecarbon ${version} in ${env}"
  else fail "codecarbon in ${env} is ${version}, protocol v1 needs ${CODECARBON_VERSION} (run: bash protocol/00_setup_codecarbon.sh)"; fi
done < <(check_codecarbon_envs)
if rapl_readable; then
  pass "Intel RAPL counters readable (CodeCarbon measures CPU energy)"
else
  fail "Intel RAPL counters unreadable: CodeCarbon would ESTIMATE CPU energy from TDP instead of measuring it, which is not the reference's quantity. Fix: ${RAPL_FIX_HINT}"
fi
[[ "$PFB_CARBON_TRACKING_MODE" == "process" ]] && pass "tracking_mode=process" \
  || fail "PFB_CARBON_TRACKING_MODE=${PFB_CARBON_TRACKING_MODE}, protocol v1 uses process"
[[ "$PFB_CARBON_COUNTRY" == "KOR" ]] && pass "grid ${PFB_CARBON_COUNTRY}" \
  || warn "PFB_CARBON_COUNTRY=${PFB_CARBON_COUNTRY}; the reference used KOR (world-average CO2 is derived separately and is unaffected)"
[[ "$AF2_EXTERNAL_TRACKER" == "1" ]] && pass "AF2 external CodeCarbon tracker enabled" \
  || fail "AF2_EXTERNAL_TRACKER=${AF2_EXTERNAL_TRACKER}; protocol v1 needs 1, or AF2's RAM and CPU energy are over-counted"
[[ -f scripts/run_af2_tracked.py ]] && pass "scripts/run_af2_tracked.py (external tracker wrapper)" \
  || fail "scripts/run_af2_tracked.py missing: repository predates the AF2 external tracker"
n_gpu="$(nvidia-smi --query-gpu=index --format=csv,noheader 2>/dev/null | wc -l)"
busy="$(nvidia-smi --query-gpu=index,utilization.gpu,memory.used --format=csv,noheader,nounits 2>/dev/null \
        | awk -F', *' -v m="$UTIL_IDLE_MAX" '$2>m || $3>500 {printf "GPU%s ", $1}')"
[[ -z "$busy" ]] && pass "all ${n_gpu} GPU(s) idle" \
  || warn "GPUs in use: ${busy}- a round must have the whole machine to itself, or its timing and energy are wrong"

# The MSA search tools only run with MSA_SOURCE=build.
search_tool_missing() { if [[ "$MSA_SOURCE" == "build" ]]; then fail "$@"; else warn "$* (only MSA_SOURCE=build uses it)"; fi; }
for bin in jackhmmer hhblits hhsearch kalign; do
  [[ -x "${OPENFOLD_BIN}/${bin}" ]] && pass "${OPENFOLD_BIN}/${bin}" || search_tool_missing "${OPENFOLD_BIN}/${bin} missing (AF2 database search)"
done
if [[ -x "$COLABFOLD_MMSEQS" ]]; then
  pass "MMseqs2 $("$COLABFOLD_MMSEQS" version 2>/dev/null)"
else
  search_tool_missing "COLABFOLD_MMSEQS=${COLABFOLD_MMSEQS} not executable"
fi

if [[ "$STAGE" == "install" ]]; then
  echo; echo "Summary: ${FAILS} FAIL, ${WARNS} WARN (install stage only)"; exit $(( FAILS > 0 ))
fi

echo "== MSA inputs (MSA_SOURCE=${MSA_SOURCE})"
if [[ "$MSA_SOURCE" == "precomputed" ]]; then
  if precomputed_msas_ready; then
    pass "precomputed MSAs verified at ${PRECOMPUTED_MSA_DIR}"
  else
    fail "precomputed MSAs not downloaded/verified at ${PRECOMPUTED_MSA_DIR} (run 02_download_databases.sh precomputed)"
  fi
  n_a3m="$(find "${PRECOMPUTED_MSA_DIR}/mmseqs2" -name '*.a3m' 2>/dev/null | wc -l)"
  # Package v2 ships one AF2 search per published replicate (af2/<rep>/), v1 only rep1's.
  n_pkl="$(find "${PRECOMPUTED_MSA_DIR}/af2" -name features.pkl 2>/dev/null | wc -l)"
  (( n_a3m >= 45 )) && pass "${n_a3m} MMseqs2 A3Ms" || fail "only ${n_a3m}/45 MMseqs2 A3Ms in the package"
  (( n_pkl >= 45 )) && pass "${n_pkl} AF2 feature sets" || fail "only ${n_pkl}/45 AF2 features.pkl in the package"
  [[ -e "${AF2_DATA_DIR}/params/params_model_1.npz" ]] && pass "AF2 params/params_model_1.npz" \
    || fail "AF2 weights missing: ${AF2_DATA_DIR}/params/params_model_1.npz (run 02_download_databases.sh precomputed)"
else
  for marker in DOWNLOADS_READY COLABDB_READY uniref30_2302_db.GPU_READY colabfold_envdb_202108_db.GPU_READY; do
    [[ -e "${COLABFOLD_DB}/${marker}" ]] && pass "ColabFold ${marker}" || fail "ColabFold DB not ready: ${COLABFOLD_DB}/${marker} missing"
  done
  for p in uniref90/uniref90.fasta mgnify/mgy_clusters_2022_05.fa \
           bfd/bfd_metaclust_clu_complete_id30_c90_final_seq.sorted_opt_a3m.ffdata \
           uniref30/UniRef30_2021_03_a3m.ffdata pdb70/pdb70_a3m.ffdata pdb_mmcif/obsolete.dat \
           params/params_model_1.npz; do
    [[ -e "${AF2_DATA_DIR}/${p}" ]] && pass "AF2 ${p}" || fail "AF2 DB missing: ${AF2_DATA_DIR}/${p}"
  done
  [[ -d "${AF2_DATA_DIR}/pdb_mmcif/mmcif_files" ]] && pass "AF2 pdb_mmcif/mmcif_files" || fail "AF2 pdb_mmcif/mmcif_files missing"
fi

echo "== Weights (weights/; every model downloads its own on first use, i.e. during 04_smoke_test.sh)"
[[ -f weights/colabfold/params/params_model_1.npz ]] && pass "colabfold params" || warn "weights/colabfold/params/params_model_1.npz not yet downloaded"
if [[ -f "$OPENFOLD_PARAM_PATH" ]]; then
  pass "openfold own weights ${OPENFOLD_PARAM_PATH}"
else
  fail "${OPENFOLD_PARAM_PATH} missing: OpenFold must run its OWN weights, not AF2's (run: bash reproduction/scripts/01_install.sh openfold-weights)"
fi
[[ -f "weights/protenix/checkpoint/${PROTENIX_MODEL_NAME}.pt" ]] && pass "protenix ${PROTENIX_MODEL_NAME}" || warn "weights/protenix/checkpoint/${PROTENIX_MODEL_NAME}.pt not yet downloaded"
for d in boltz chai1 torch; do
  [[ -n "$(ls -A "weights/${d}" 2>/dev/null)" ]] && pass "weights/${d}" || warn "weights/${d} not yet downloaded"
done

echo "== Targets and references"
[[ -f reproduction/reference/casp15_casp16_targets_45.csv ]] && pass "45-target manifest" || fail "reproduction/reference/casp15_casp16_targets_45.csv missing"
n_cif="$(find data/cache/rcsb -name '*.cif' 2>/dev/null | wc -l)"
(( n_cif >= 25 )) && pass "${n_cif} reference mmCIFs cached" || fail "only ${n_cif}/25 reference mmCIFs in data/cache/rcsb (run 03_prepare_targets.sh)"

echo "== Disk"
for d in "$REPO_ROOT" "$DB_ROOT" "$(dirname "$PRECOMPUTED_MSA_DIR")"; do
  [[ -d "$d" ]] || continue
  free_gb="$(df -BG --output=avail "$d" | tail -1 | tr -dc 0-9)"
  echo "         ${d}: ${free_gb} GB free"
done
repo_free="$(df -BG --output=avail "$REPO_ROOT" | tail -1 | tr -dc 0-9)"
(( repo_free >= 50 )) && pass "repo has >=50 GB free for predictions" || warn "repo has ${repo_free} GB free; 3 replicates need ~10 GB of predictions plus ~40 GB weights"

echo
echo "Summary: ${FAILS} FAIL, ${WARNS} WARN"
exit $(( FAILS > 0 ))

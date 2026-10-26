#!/usr/bin/env bash
# Download what the MSAs need. Which part depends on MSA_SOURCE in config.env.
#
# MSA_SOURCE=precomputed (~180 MB package, 2.1 GB unpacked, + 5.3 GB AF2 weights; minutes):
#   bash reproduction/scripts/02_download_databases.sh precomputed
#     Fetches PRECOMPUTED_MSA_URL (or uses a copy already unpacked at PRECOMPUTED_MSA_DIR),
#     checks every file against SHA256SUMS, and downloads the AlphaFold2 weights (params/).
#   bash reproduction/scripts/02_download_databases.sh af2-params   # only the AF2 weights
#
# MSA_SOURCE=build (~4.2 TB on disk, 1-3 days):
#   bash reproduction/scripts/02_download_databases.sh --yes-download-4tb colabfold
#   bash reproduction/scripts/02_download_databases.sh --yes-download-4tb alphafold
#   bash reproduction/scripts/02_download_databases.sh --yes-download-4tb all
#
# colabfold  ~1.4 TB  uniref30_2302 + colabfold_envdb_202108 (+ PDB100 templates),
#                     prebuilt and GPU-indexed (GPU=1), exactly as the reference run.
# alphafold  ~2.7 TB  official AlphaFold2 v2.3 full_dbs + model params.
#
# All downloads resume when re-run. Run them inside tmux/screen or with nohup:
# they take far longer than an interactive session lasts.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_config

af2_params() {
  if [[ -f "${AF2_DATA_DIR}/params/params_model_1.npz" ]]; then
    log "AF2 weights already at ${AF2_DATA_DIR}/params"
    return 0
  fi
  [[ -d models/alphafold/scripts ]] || die "Clone model repos first: bash reproduction/scripts/01_install.sh repos"
  command -v aria2c >/dev/null 2>&1 || die "aria2c is required (e.g. 'conda install -n base -c conda-forge aria2')"
  log "== AlphaFold2 weights (5.3 GB) -> ${AF2_DATA_DIR}/params (log: reproduction_output/logs/db_af2_params.log)"
  mkdir -p "$AF2_DATA_DIR"
  bash models/alphafold/scripts/download_alphafold_params.sh "$AF2_DATA_DIR" 2>&1 | tee "${OUTPUT_DIR}/logs/db_af2_params.log"
  [[ -f "${AF2_DATA_DIR}/params/params_model_1.npz" ]] || die "AF2 weights download did not produce params_model_1.npz"
}

precomputed() {
  if precomputed_msas_ready; then
    log "Precomputed MSAs already verified at ${PRECOMPUTED_MSA_DIR}"
    return 0
  fi
  if [[ ! -f "${PRECOMPUTED_MSA_DIR}/SHA256SUMS" ]]; then
    [[ -n "$PRECOMPUTED_MSA_URL" ]] || die "PRECOMPUTED_MSA_URL is empty in config.env and ${PRECOMPUTED_MSA_DIR} holds no package. Ask the person for the package's download link, or unpack a copy so that ${PRECOMPUTED_MSA_DIR}/SHA256SUMS exists."
    command -v wget >/dev/null 2>&1 || die "wget is required"
    local parent tarball
    parent="$(dirname "$PRECOMPUTED_MSA_DIR")"
    # Fixed name: hosted URLs (e.g. Google Drive's ".../download?id=...") carry no file name.
    tarball="${parent}/$(basename "$PRECOMPUTED_MSA_DIR").tar.gz"
    mkdir -p "$parent"
    log "== Precomputed MSAs (~180 MB) ${PRECOMPUTED_MSA_URL} -> ${tarball}"
    wget -c -O "$tarball" "$PRECOMPUTED_MSA_URL" 2>&1 | tee "${OUTPUT_DIR}/logs/db_precomputed.log"
    # A share link that is not public, or a "/view" page link, yields an HTML page, not the tarball.
    gzip -t "$tarball" 2>/dev/null \
      || die "${tarball} is not a gzip archive (got: $(file -b "$tarball" | cut -c1-60)). The link may not be a public direct-download link; delete the file and check PRECOMPUTED_MSA_URL."
    if [[ -n "$PRECOMPUTED_MSA_SHA256" ]]; then
      echo "${PRECOMPUTED_MSA_SHA256}  ${tarball}" | sha256sum -c - \
        || die "${tarball} does not match PRECOMPUTED_MSA_SHA256; delete it and re-run"
    fi
    log "Unpacking ${tarball} into ${parent}"
    tar -xzf "$tarball" -C "$parent"
    [[ -f "${PRECOMPUTED_MSA_DIR}/SHA256SUMS" ]] \
      || die "Unpacked, but ${PRECOMPUTED_MSA_DIR}/SHA256SUMS is missing. Does PRECOMPUTED_MSA_DIR name the folder inside the tarball?"
  fi
  log "Checking every file of ${PRECOMPUTED_MSA_DIR} against SHA256SUMS"
  (cd "$PRECOMPUTED_MSA_DIR" && sha256sum -c --quiet SHA256SUMS) \
    || die "Checksum mismatch in ${PRECOMPUTED_MSA_DIR}; delete it and re-run"
  touch "${PRECOMPUTED_MSA_DIR}/.verified"
  log "Precomputed MSAs verified: $(find "${PRECOMPUTED_MSA_DIR}/mmseqs2" -name '*.a3m' | wc -l) MMseqs2 A3Ms," \
      "$(find "${PRECOMPUTED_MSA_DIR}/af2/predictions" -name features.pkl | wc -l) AF2 feature sets"
}

case "${1:-}" in
  precomputed)
    precomputed
    af2_params
    log "Done. Verify with: bash reproduction/scripts/00_check_prereqs.sh"
    exit 0 ;;
  af2-params)
    af2_params
    exit 0 ;;
esac

if [[ "${1:-}" != "--yes-download-4tb" ]]; then
  cat >&2 <<EOF
Refusing to start: this downloads ~4.2 TB.
Confirm disk space under DB_ROOT=${DB_ROOT} first, then re-run with
  --yes-download-4tb {colabfold|alphafold|all}
For MSA_SOURCE=precomputed, run instead: $0 precomputed
EOF
  exit 2
fi
[[ "$MSA_SOURCE" == "build" ]] || log "NOTE: MSA_SOURCE=${MSA_SOURCE}; the benchmark runs will not use these databases."
WHICH="${2:-all}"
for tool in aria2c rsync wget; do
  command -v "$tool" >/dev/null 2>&1 || die "$tool is required (e.g. 'conda install -n base -c conda-forge aria2 rsync wget')"
done
mkdir -p "$DB_ROOT"
free_gb="$(df -BG --output=avail "$DB_ROOT" | tail -1 | tr -dc 0-9)"
log "DB_ROOT=${DB_ROOT} has ${free_gb} GB free"

if [[ "$WHICH" == "colabfold" || "$WHICH" == "all" ]]; then
  (( free_gb >= 1500 )) || die "ColabFold DBs need ~1.5 TB free during setup; only ${free_gb} GB"
  [[ -x "$COLABFOLD_MMSEQS" ]] || die "Install MMseqs2 first: bash reproduction/scripts/01_install.sh mmseqs"
  log "== ColabFold databases -> ${COLABFOLD_DB} (log: reproduction_output/logs/db_colabfold.log)"
  mkdir -p "$COLABFOLD_DB"
  cp "${REPRO_DIR}/scripts/vendor/colabfold_setup_databases.sh" "${COLABFOLD_DB}/setup_databases.sh"
  # GPU=1 builds the GPU-compatible padded databases that `colabfold_search --gpu 1` needs.
  PATH="$(dirname "$COLABFOLD_MMSEQS"):${PATH}" GPU=1 \
    bash "${COLABFOLD_DB}/setup_databases.sh" "$COLABFOLD_DB" \
    2>&1 | tee "${OUTPUT_DIR}/logs/db_colabfold.log"
fi

if [[ "$WHICH" == "alphafold" || "$WHICH" == "all" ]]; then
  free_gb="$(df -BG --output=avail "$DB_ROOT" | tail -1 | tr -dc 0-9)"
  (( free_gb >= 2800 )) || die "AlphaFold DBs need ~2.8 TB free; only ${free_gb} GB"
  [[ -d models/alphafold/scripts ]] || die "Clone model repos first: bash reproduction/scripts/01_install.sh repos"
  log "== AlphaFold2 full_dbs -> ${AF2_DATA_DIR} (log: reproduction_output/logs/db_alphafold.log)"
  mkdir -p "$AF2_DATA_DIR"
  bash models/alphafold/scripts/download_all_data.sh "$AF2_DATA_DIR" full_dbs \
    2>&1 | tee "${OUTPUT_DIR}/logs/db_alphafold.log"
fi

log "Database step finished. Verify with: bash reproduction/scripts/00_check_prereqs.sh"

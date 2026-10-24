#!/usr/bin/env bash
# Download and index the two sequence-database sets. ~4.2 TB on disk, 1-3 days.
#
#   bash reproduction/scripts/02_download_databases.sh --yes-download-4tb colabfold
#   bash reproduction/scripts/02_download_databases.sh --yes-download-4tb alphafold
#   bash reproduction/scripts/02_download_databases.sh --yes-download-4tb all
#
# colabfold  ~1.4 TB  uniref30_2302 + colabfold_envdb_202108 (+ PDB100 templates),
#                     prebuilt and GPU-indexed (GPU=1), exactly as the reference run.
# alphafold  ~2.7 TB  official AlphaFold2 v2.3 full_dbs + model params.
#
# Both downloads resume when re-run. Run them inside tmux/screen or with nohup:
# they take far longer than an interactive session lasts.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_config

if [[ "${1:-}" != "--yes-download-4tb" ]]; then
  cat >&2 <<EOF
Refusing to start: this downloads ~4.2 TB.
Confirm disk space under DB_ROOT=${DB_ROOT} first, then re-run with
  --yes-download-4tb {colabfold|alphafold|all}
EOF
  exit 2
fi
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

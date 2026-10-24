#!/usr/bin/env bash
# Download the 25 experimental mmCIFs the reference structures are cut from.
# Small (~100 MB) and quick. Idempotent. The target list itself is read directly from
# reproduction/reference/casp15_casp16_targets_45.csv by 05_run_replicate.sh.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_config

TARGETS="${REPRO_DIR}/reference/casp15_casp16_targets_45.csv"
mkdir -p data/cache/rcsb

mapfile -t PDBS < <(python3 -c "
import csv, sys
print('\n'.join(sorted({r['pdb_id'].lower() for r in csv.DictReader(open(sys.argv[1]))})))" "$TARGETS")
log "Fetching ${#PDBS[@]} mmCIFs from RCSB into data/cache/rcsb/"
for pdb in "${PDBS[@]}"; do
  out="data/cache/rcsb/${pdb}/${pdb}.cif"
  if [[ -s "$out" ]]; then continue; fi
  mkdir -p "data/cache/rcsb/${pdb}"
  wget -q -O "${out}.gz" "https://files.rcsb.org/download/${pdb^^}.cif.gz" || die "download failed for ${pdb}"
  gunzip -f "${out}.gz"
done
n="$(find data/cache/rcsb -name '*.cif' | wc -l)"
log "${n} mmCIFs cached. Next: bash reproduction/scripts/04_smoke_test.sh"

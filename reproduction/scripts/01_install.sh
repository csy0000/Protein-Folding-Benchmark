#!/usr/bin/env bash
# Install software: model source trees, 9 conda environments, TMscore, MMseqs2-GPU.
# Idempotent: every step is skipped when its result already exists, so re-run freely
# after fixing a failure. Takes ~1-2 h, mostly conda solves. No databases are touched.
#
#   bash reproduction/scripts/01_install.sh                # everything
#   bash reproduction/scripts/01_install.sh repos envs     # only some steps
#
# Steps: repos envs codecarbon openfold-weights tmscore mmseqs
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_config

STEPS=("$@")
[[ ${#STEPS[@]} -eq 0 ]] && STEPS=(repos envs codecarbon openfold-weights tmscore mmseqs)
want() { local s; for s in "${STEPS[@]}"; do [[ "$s" == "$1" ]] && return 0; done; return 1; }

if want repos; then
  log "== Cloning model source trees into models/ (pinned commits)"
  mkdir -p models
  for entry in "${MODEL_REPOS[@]}"; do
    IFS='|' read -r name url commit <<<"$entry"
    if [[ ! -d "models/${name}/.git" ]]; then
      git clone "$url" "models/${name}"
    fi
    git -C "models/${name}" fetch --quiet origin || true
    git -C "models/${name}" checkout --quiet "$commit"
    log "models/${name} @ $(git -C "models/${name}" rev-parse --short=7 HEAD)"
  done
  # The reference run used OpenFold without its compiled attn_core_inplace_cuda kernel;
  # this patch adds the pure-PyTorch fallback it ran with. ESMFold imports it too.
  patch_file="${REPRO_DIR}/patches/openfold_torch_attention_fallback.patch"
  if git -C models/openfold apply --reverse --check "$patch_file" >/dev/null 2>&1; then
    log "OpenFold attention-fallback patch already applied"
  else
    git -C models/openfold apply "$patch_file" || die "could not apply ${patch_file} to models/openfold"
    log "applied OpenFold attention-fallback patch"
  fi
fi

if want envs; then
  log "== Creating conda environments from reproduction/envs/*.yml"
  for env in "${BENCH_ENVS[@]}"; do
    if conda env list | awk '{print $1}' | grep -qx "$env"; then
      log "env ${env} exists, skipping (delete it with 'conda env remove -n ${env}' to rebuild)"
      continue
    fi
    log "creating env ${env} (log: reproduction_output/logs/env_${env}.log)"
    if ! conda env create -f "${REPRO_DIR}/envs/${env}.yml" >"${OUTPUT_DIR}/logs/env_${env}.log" 2>&1; then
      tail -30 "${OUTPUT_DIR}/logs/env_${env}.log" >&2
      die "conda env create failed for ${env}. See reproduction/agent_instruction.md, section 'Environment build failures'."
    fi
  done
  # Source-tree installs that the exported specs cannot express.
  if ! conda run -n omegafold python -c "import omegafold" >/dev/null 2>&1; then
    log "installing OmegaFold from models/omegafold (editable, no deps)"
    conda run -n omegafold pip install --no-deps -e models/omegafold
  fi
  log "verifying imports"
  conda run -n folding-benchmark python -c "import pandas, numpy, Bio, codecarbon" || die "folding-benchmark imports failed"
  conda run -n openfold env PYTHONPATH=models/openfold python -c "import openfold.model.model" || die "openfold import failed"
  conda run -n esmfold env PYTHONPATH=models/esmfold:models/openfold python -c "import esm.esmfold.v1.pretrained" || die "esmfold import failed"
  conda run -n omegafold python -c "import omegafold" || die "omegafold import failed"
  conda run -n boltz python -c "import boltz" || die "boltz import failed"
  conda run -n chai1 python -c "import chai_lab" || die "chai1 import failed"
  conda run -n colabfold python -c "import colabfold" || die "colabfold import failed"
  conda run -n protenix python -c "import protenix" || die "protenix import failed"
  conda run -n af2 env PYTHONPATH=models/alphafold python -c "import alphafold.model.model" || die "af2 import failed"
  log "GPU visibility per framework (each must print True / a GPU device):"
  conda run -n chai1 python -c "import torch; print('chai1 torch.cuda', torch.cuda.is_available())"
  conda run -n colabfold python -c "import jax; print('colabfold jax', jax.devices())"
  conda run -n af2 python -c "import jax; print('af2 jax', jax.devices())"
fi

if want codecarbon; then
  log "== Pinning CodeCarbon ${CODECARBON_VERSION} in: ${CODECARBON_ENVS}"
  # Protocol v1's energy numbers are only comparable when every tracker is the same build:
  # CodeCarbon versions differ in how they obtain CPU energy (RAPL counter vs TDP estimate).
  snap="${OUTPUT_DIR}/env_snapshots"; mkdir -p "$snap"
  for env in $CODECARBON_ENVS; do
    have="$(codecarbon_version_in "$env")"
    if [[ "$have" == "$CODECARBON_VERSION" ]]; then
      log "codecarbon ${have} already in ${env}"
      continue
    fi
    log "installing codecarbon==${CODECARBON_VERSION} in ${env} (was ${have:-<missing>})"
    conda run -n "$env" pip freeze > "${snap}/${env}_pip_freeze_before_codecarbon_$(date +%Y%m%d_%H%M%S).txt"
    conda run -n "$env" pip install -q "codecarbon==${CODECARBON_VERSION}" \
      || die "pip install codecarbon==${CODECARBON_VERSION} failed in ${env}"
  done
  check_codecarbon_envs | sed 's/^/         /' \
    || die "CodeCarbon is still not ${CODECARBON_VERSION} everywhere; fix the envs above before measuring anything."
fi

if want openfold-weights; then
  # OpenFold runs its OWN released weights, not AlphaFold2's. Downloaded here rather than
  # on first use, because getting this wrong silently changes OpenFold's accuracy.
  if [[ -f "$OPENFOLD_PARAM_PATH" ]]; then
    log "OpenFold weights present: ${OPENFOLD_PARAM_PATH}"
  else
    log "== Downloading OpenFold weights (375 MB) -> ${OPENFOLD_PARAM_PATH}"
    mkdir -p "$(dirname "$OPENFOLD_PARAM_PATH")"
    wget -q --show-progress -O "${OPENFOLD_PARAM_PATH}.part" "$OPENFOLD_PARAM_URL" \
      || die "download failed: ${OPENFOLD_PARAM_URL}"
    got="$(sha256sum "${OPENFOLD_PARAM_PATH}.part" | awk '{print $1}')"
    [[ "$got" == "$OPENFOLD_PARAM_SHA256" ]] \
      || die "checksum mismatch for OpenFold weights: got ${got}, expected ${OPENFOLD_PARAM_SHA256}. Delete ${OPENFOLD_PARAM_PATH}.part and retry."
    mv "${OPENFOLD_PARAM_PATH}.part" "$OPENFOLD_PARAM_PATH"
    log "OpenFold weights verified (sha256 ${got})"
  fi
fi

if want tmscore; then
  bin_dir="$(conda run -n folding-benchmark python -c 'import sys, os; print(os.path.join(sys.prefix, "bin"))')"
  if [[ -x "${bin_dir}/TMscore" ]]; then
    log "TMscore already installed in ${bin_dir}"
  else
    log "== Building TMscore (Zhang lab) into ${bin_dir}"
    tmp="$(mktemp -d)"
    wget -q -O "${tmp}/TMscore.cpp" https://zhanggroup.org/TM-score/TMscore.cpp
    conda run -n folding-benchmark bash -c "command -v g++ >/dev/null || conda install -y -c conda-forge gxx_linux-64"
    g++ -static -O3 -ffast-math -lm -o "${bin_dir}/TMscore" "${tmp}/TMscore.cpp" \
      || g++ -O3 -ffast-math -o "${bin_dir}/TMscore" "${tmp}/TMscore.cpp" -lm
    rm -rf "$tmp"
  fi
  conda run -n folding-benchmark which USalign TMscore
fi

if want mmseqs; then
  if [[ -x "$COLABFOLD_MMSEQS" ]]; then
    log "MMseqs2 present: $("$COLABFOLD_MMSEQS" version)"
  else
    target_dir="$(dirname "$(dirname "$COLABFOLD_MMSEQS")")"
    log "== Installing MMseqs2 GPU build into ${target_dir} (COLABFOLD_MMSEQS from config.env)"
    mkdir -p "$target_dir"
    tmp="$(mktemp -d)"
    wget -q -O "${tmp}/mmseqs.tar.gz" https://github.com/soedinglab/MMseqs2/releases/download/18-8cc5c/mmseqs-linux-gpu.tar.gz
    tar -xzf "${tmp}/mmseqs.tar.gz" -C "$tmp"
    cp -r "${tmp}/mmseqs/." "$target_dir/"
    rm -rf "$tmp"
    [[ -x "$COLABFOLD_MMSEQS" ]] || die "MMseqs2 binary not found at ${COLABFOLD_MMSEQS} after install; fix COLABFOLD_MMSEQS in config.env"
    log "MMseqs2 installed: $("$COLABFOLD_MMSEQS" version)"
  fi
fi

log "Install steps done: ${STEPS[*]}. Next: bash reproduction/scripts/00_check_prereqs.sh --stage install"
if ! rapl_readable; then
  log "NOTE: Intel RAPL counters are not readable, so CodeCarbon would estimate CPU energy"
  log "      instead of measuring it. Before running a round: ${RAPL_FIX_HINT}"
fi

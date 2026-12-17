#!/usr/bin/env bash
# Step 0 (once per machine): pin CodeCarbon to the protocol version in every env that hosts
# a tracker, after saving each env's package list for rollback.
#   bash protocol/00_setup_codecarbon.sh
source "$(dirname "$0")/lib.sh"; load_protocol
snap="results/env_snapshots"; mkdir -p "$snap"
for env in $CODECARBON_ENVS; do
  conda run -n "$env" pip freeze > "${snap}/${env}_pip_freeze_before_codecarbon${CODECARBON_VERSION}_$(date +%Y%m%d_%H%M%S).txt"
  conda run -n "$env" pip install -q "codecarbon==${CODECARBON_VERSION}" || { log "pip install failed in ${env}"; exit 1; }
done
require_codecarbon_version && log "CodeCarbon ${CODECARBON_VERSION} in: ${CODECARBON_ENVS}"

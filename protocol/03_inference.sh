#!/usr/bin/env bash
# Step 3: inference for all 9 models, one prediction at a time on $GPU, reusing steps 1-2:
#   chai1, esmfold, omegafold            no MSA
#   colabfold, boltz2, openfold, protenix  step-1 A3M (colabfold is fed it; the others reuse it)
#   af2                                  step-2 features.pkl, seed = rep number
#   af2_mmseqs2                          step-1 A3M converted to AF2 features, seed = rep number
# then combine, references and scoring. Every model's inference is its own CodeCarbon stage;
# the MSA rows copied in from steps 1-2 carry those steps' own measurements.
#   bash protocol/03_inference.sh rep1
# Output: $PROTOCOL_ROOT/<rep>/03_inference/ (run_two_more_reps.sh layout; the 9-model
# deliverable is *_combine-9models-gpu_<rep>/).
source "$(dirname "$0")/lib.sh"; load_protocol
rep="${1:?usage: $0 <rep>}"
root="${PROTOCOL_ROOT}/${rep}"
for f in "${root}/01_msa_mmseqs2/msa_runtimes.csv" "${root}/02_msa_af2/feature_runtimes.csv"; do
  [[ -s "$f" ]] || { log "ABORT: ${f} missing; run steps 1 and 2 first"; exit 1; }
done
mkdir -p "${root}/03_inference"
conda activate folding-benchmark
REPS="$rep" GPU="$GPU" MANIFEST_USE="$TARGETS_CSV" RESULTS_ROOT="${root}/03_inference" \
COLABFOLD_MSA_FROM="${rep}:${root}/01_msa_mmseqs2" \
AF2_REUSE_FEATURES_ROOT="${REPO_ROOT}/${root}/02_msa_af2" \
AF2_REUSE_FEATURES_COST_ROOT="${REPO_ROOT}/${root}/02_msa_af2" \
RUN_AF2_MMSEQS2=1 EXPECTED_CODECARBON="$CODECARBON_VERSION" CODECARBON_ENVS="$CODECARBON_ENVS" \
UTIL_IDLE_MAX="$UTIL_IDLE_MAX" POLL_SECONDS=300 POWER_LOGGERS=0 \
STATUS_FILE="${root}/03_inference/status" MONITOR_LOG="${root}/03_inference/machine_load.csv" \
  bash scripts/run_two_more_reps.sh

# Measurement protocol v1: runtime, energy and CO₂ of 9 structure predictors

One **round** = one replicate: every MSA is built and every model is run on the 45 CASP15/CASP16 targets under one fixed setup, with runtime and CodeCarbon energy recorded for every step. Run the same round three times for n=3. Every fixed setting is in `protocol/config.env`; changing any of them makes a new protocol version, not a new replicate.

## What is fixed

| Item | Setting |
|---|---|
| Targets | `reproduction/reference/casp15_casp16_targets_45.csv` (45 monomer domains, ≤999 aa) |
| Hardware | one GPU (`GPU=1`, nvidia-smi index, PCI bus order); every other GPU idle; nothing else running |
| Order | step 1 → step 2 → step 3, strictly serial, one prediction at a time |
| CodeCarbon | **3.2.3** in every conda env that hosts a tracker (`folding-benchmark`, `af2`, `colabfold`) |
| Tracking mode | `process` (`PFB_CARBON_TRACKING_MODE`) |
| Grid | CodeCarbon country **KOR** (`PFB_CARBON_COUNTRY`), as the other Carbon4Science tasks; world-average CO₂ derived from the same energy × 475 g/kWh |
| Sampling | `measure_power_secs = 1` |
| CPU energy | Intel RAPL must be readable (checked before every round) |
| AF2 seed | the replicate number (rep1 → 1) |

What CodeCarbon 3.2.3 measures here, in `process` mode with RAPL readable:

- **CPU**: the RAPL package counter, i.e. the whole CPU package (CodeCarbon does not apportion RAPL by process). This is why nothing else may run during a round.
- **GPU**: NVML energy of the GPU in `CUDA_VISIBLE_DEVICES` only.
- **RAM**: CodeCarbon's DIMM-count estimate applied to the memory (RSS) of the tracked process and its children. It is an estimate, not a measurement.

Independently of CodeCarbon, `scripts/log_rapl.sh` (RAPL package + DRAM) and `scripts/log_gpu_power.sh` (every GPU) log power every 5 s for the whole round, as a cross-check.

## Steps

| Step | Script | What runs | Time (A5000 + Xeon 6240R) |
|---|---|---|---|
| 0 | `protocol/00_setup_codecarbon.sh` | once per machine: pins CodeCarbon 3.2.3 in the three envs (package lists saved to `results/env_snapshots/`) | minutes |
| 1 | `protocol/01_msa_mmseqs2.sh <rep>` | ColabFold/GPU-MMseqs2 search (`colabfold_search`) per target: the shared MSA | ~10 h |
| 2 | `protocol/02_msa_af2.sh <rep>` | AlphaFold2's own jackhmmer/HHblits/HHsearch search + `features.pkl` per target, no inference. A target whose HHblits fails on BFD/UniRef30 is retried once with `full_dbs_query_only_bfd`. This always happens for T1185s1/T1185s2: HHblits aborts on the database entry UniRef100_Q0F0S0 in UniRef30_2021_03, which is kept unpatched on purpose (see README, *Known limitation: T1185s1/T1185s2*); only the retry is counted | ~20 h |
| 3 | `protocol/03_inference.sh <rep>` | inference of all 9 models on the step 1–2 MSAs, then combine, references, scoring | ~12 h |
| 4 | `protocol/04_summarize.py <round dir>` | per-step and per-model runtime, energy, CO₂ (KOR and world), after removing CodeCarbon RAPL glitches confirmed by the round's own RAPL log | seconds |

Step 3 model inputs: chai1, esmfold, omegafold need no MSA. colabfold, boltz2, openfold and protenix use the step 1 A3M, and af2_mmseqs2 uses it after conversion to AF2 features. af2 uses the step 2 `features.pkl`. Each model's inference is its own CodeCarbon stage. A per-model cost is that inference plus the MSA step it consumes: step 1 for the five shared-MSA models, step 2 for af2. Step 1 is built once and charged to five models, so per-model totals are **not additive** across models.

## Running a round

```bash
cd Protein-Folding-Benchmark

# once per machine
bash protocol/00_setup_codecarbon.sh

# after every reboot (needs root; resets at boot)
sudo chmod o+r /sys/class/powercap/intel-rapl:*/energy_uj

# one round (~42 h); repeat with rep2, rep3
nohup setsid bash protocol/run_round.sh rep1 > results/protocol_v1_rep1.log 2>&1 < /dev/null &
cat results/protocol_v1/rep1/status
```

`run_round.sh` refuses to start, and each step refuses to continue, if RAPL is unreadable, any env has a different CodeCarbon version, or a GPU is busy. It stops at the first failed step. Steps can also be run one at a time with the step scripts; each refuses to overwrite results already in its directory.

Smoke test before a real round, on two targets in a separate directory:

```bash
head -3 reproduction/reference/casp15_casp16_targets_45.csv > /tmp/targets_2.csv
PROTOCOL_TARGETS_OVERRIDE=/tmp/targets_2.csv PROTOCOL_ROOT_OVERRIDE=results/protocol_v1_smoke \
  bash protocol/run_round.sh smoke1
```

## Output

```
results/protocol_v1/<rep>/
  status, config.env, git_commit.txt, git_uncommitted.txt, step_times.csv
  rapl.csv, gpu_power.csv                      5 s cross-check logs
  01_msa_mmseqs2/  msa_runtimes.csv, predictions/<t>/colabfold/{carbon/*.csv, tmp_colabfold_msa_search/*.a3m}
  02_msa_af2/      feature_runtimes.csv, <t>/af2/{af2_features/features.pkl, precomputed_cost.json, carbon/*.csv}
  03_inference/    *_combine-9models-gpu_<rep>/ (predictions, scores, prediction_manifest.csv)
  summary/         per_target.csv, steps.csv, models.csv, rapl_corrections.csv, summary.md
```

Every number in `summary/` is traceable to one CodeCarbon CSV, listed in `per_target.csv`, and the summary reports the CodeCarbon version, tracking mode and country found in those CSVs, so a mixed setup is visible. `rapl_corrections.csv` lists every stage where CodeCarbon's CPU energy exceeded the round's RAPL log (`rapl.csv`) by a whole number of counter ranges and was corrected; the raw values stay in the `*_raw` columns of `per_target.csv` (see the README, *Known issue: RAPL counter glitch*).

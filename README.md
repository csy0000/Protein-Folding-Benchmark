# Protein-Folding-Benchmark (branch `codecarbon323`: protocol v1, CodeCarbon 3.2.3)

Local benchmark harness for protein structure prediction. Runs 9 predictors on 45 CASP15/CASP16 monomer targets, scores each prediction against experimental references, and records runtime and energy/CO₂e at every step with CodeCarbon 3.2.3.

> **This branch holds only the results of [protocol v1](protocol/PROTOCOL.md)** (CodeCarbon 3.2.3, `tracking_mode=process`, Korea's grid + world average, Intel RAPL readable). The earlier replicates, which mixed CodeCarbon 2.2.2 and 3.2.7 and estimated CPU energy, remain on `main`; their numbers are not repeated or mixed in here.

## Benchmark Scope

- **Targets:** 45 unique CASP15/CASP16 monomer domains (<1000 residues): 33 from CASP15 (2022) and 12 from CASP16 (2024), defined by `reproduction/reference/casp15_casp16_targets_45.csv`.
- **Models:** 9 — ESMFold, OmegaFold, Boltz-2, Chai-1, ColabFold, OpenFold, Protenix, AlphaFold2 (`af2`, own database search) and AlphaFold2 on the shared MMseqs2 MSA (`af2_mmseqs2`).
- **Metrics:** lDDT-Cα (primary), TM-score (USalign), GDT_TS (0–1 and %), Cα-RMSD.
- **Carbon accounting:** CodeCarbon **3.2.3** in every environment, `tracking_mode=process`, `country_iso_code=KOR`, `measure_power_secs=1`; CO₂ is reported for Korea's grid (CodeCarbon's own figure) and for the world average (475 g CO₂e/kWh × the same energy). See [How energy is measured](#how-energy-is-measured).
- **Deliverable:** `results/protocol_v1/rep{1,2,3}/03_inference/<ts>_combine-9models-gpu_rep*/` — per-model JSONs, manifests and scoring targets for each round (predictions, references and scores stay out of git).

## Results

**Current results: protocol v1, three rounds (`rep1`–`rep3`, 2026-12-15 to 2026-12-21), n=3.** Each value is first a mean over the 45 targets, then mean ± std **across the three rounds**. The ± is therefore round-to-round reproducibility, not spread between targets, which is far larger.

| Model | Mean lDDT-Cα | Mean TM-score | Mean GDT_TS (%) | Mean Cα-RMSD (Å) | MSA |
|---|---:|---:|---:|---:|---|
| colabfold | 0.8760 ± 0.0001 | 0.7687 ± 0.0008 | 70.89 ± 0.05 | 11.966 ± 0.007 | ColabFold/MMseqs2 |
| af2_mmseqs2 | 0.8752 ± 0.0014 | 0.7686 ± 0.0021 | 71.22 ± 0.38 | 11.792 ± 0.104 | ColabFold/MMseqs2 (shared), no templates |
| protenix | 0.8712 ± 0.0008 | 0.7467 ± 0.0011 | 69.52 ± 0.07 | 15.493 ± 0.173 | ColabFold/MMseqs2 (shared) |
| openfold | 0.8668 ± 0.0034 | 0.7586 ± 0.0030 | 70.25 ± 0.46 | 14.768 ± 0.135 | ColabFold/MMseqs2 (shared) |
| af2 | 0.8652 ± 0.0022 | 0.7597 ± 0.0021 | 69.83 ± 0.26 | 11.152 ± 0.142 | Official AF2 DBs |
| boltz2 | 0.8614 ± 0.0006 | 0.7264 ± 0.0014 | 68.00 ± 0.04 | 17.739 ± 0.040 | ColabFold/MMseqs2 (shared) |
| esmfold | 0.8101 ± 0.0000 | 0.7042 ± 0.0000 | 64.08 ± 0.00 | 15.397 ± 0.000 | None (language model) |
| chai1 | 0.7989 ± 0.0022 | 0.6971 ± 0.0069 | 62.77 ± 0.47 | 17.492 ± 0.033 | None (embedding) |
| omegafold | 0.7697 ± 0.0000 | 0.6690 ± 0.0000 | 59.19 ± 0.00 | 17.345 ± 0.000 | None (language model) |

All 405 predictions succeeded in all three rounds (45 targets × 9 models × 3). Full per-target and per-model scores: `results/protocol_v1/replicate_summary_9models/` and each round's `scores/all_targets_model_summary.csv` (not in git).

**esmfold and omegafold reproduce exactly** — ±0.0000 on every metric is three bit-identical rounds, not rounding. Both are MSA-free single-sequence models with deterministic inference. Every other model varies run to run; see [Caveats](#caveats).

### af2_mmseqs2: official AlphaFold2 run like the other MSA-based models

`af2_mmseqs2` is the official DeepMind AlphaFold2 code with the same `params_model_1` weights and the same per-replicate seed as `af2`, but fed the way colabfold, openfold, boltz2 and protenix are: the **shared ColabFold/GPU-MMseqs2 A3M of the same replicate, with no templates**. `af2` instead searches UniRef90/MGnify (jackhmmer) and BFD/UniRef30 (HHblits) and adds pdb70 templates (HHsearch). There is no official AF2 MMseqs2 mode; `scripts/build_af2_mmseqs2_features.py` builds AF2's `features.pkl` from the A3M with AF2's own feature code (rebuilding AF2's original MSAs through the same path reproduces `af2`'s sequence and MSA features exactly, 45/45), and `scripts/run_af2_mmseqs2.sh` runs inference through the normal af2 runner.

Its cost is the round's shared MMseqs2 MSA build for the target + AF2 inference, exactly as for boltz2/openfold/protenix.

### Protocol v1: how a round is run

Each round runs, serially on GPU 1 with the other GPUs idle, four steps; every step checks the CodeCarbon version, RAPL readability and GPU idleness before it starts ([`protocol/PROTOCOL.md`](protocol/PROTOCOL.md), driver `protocol/run_round.sh <rep>`):

1. **MMseqs2 MSA** (`protocol/01_msa_mmseqs2.sh`): the shared ColabFold/MMseqs2 search for all 45 targets, GPU-accelerated prefilter, 64 threads.
2. **AF2 MSA build** (`protocol/02_msa_af2.sh`): AlphaFold2's own jackhmmer/HHblits/HHsearch search and `features.pkl`, no inference.
3. **Inference** (`protocol/03_inference.sh`): all 9 models, consuming the MSAs from steps 1 and 2; then combine, reference building and scoring.
4. **Summary** (`protocol/04_summarize.py`): runtime, energy and CO₂ per step and per model.

| Step | Wall time (h) | CPU (kWh) | GPU (kWh) | RAM (kWh) | Energy (kWh) | CO₂ KOR (g) | CO₂ world (g) |
|---|---:|---:|---:|---:|---:|---:|---:|
| 1. MMseqs2 MSA (45 targets) | 10.34 ± 0.05 | 0.517 ± 0.010 | 0.256 ± 0.001 | 0.324 ± 0.002 | 1.097 ± 0.009 | 472 ± 4 | 521 ± 4 |
| 2. AF2 MSA build (45 targets) | 20.41 ± 0.04 | 1.715 ± 0.003 | 0.379 ± 0.002 | 0.361 ± 0.009 | 2.455 ± 0.004 | 1057 ± 2 | 1166 ± 2 |
| 3. Inference (9 models × 45 targets) | 11.36 ± 0.01 | 0.759 ± 0.001 | 1.339 ± 0.000 | 0.110 ± 0.000 | 2.208 ± 0.001 | 951 ± 1 | 1049 ± 1 |
| **Round total** | **42.11 ± 0.04** | | | | **5.760 ± 0.006** | **2480 ± 3** | **2736 ± 3** |

Wall time for steps 1–2 is the step's own clock (including per-target overhead; failed T1185 attempts excluded); for step 3 it is the sum of the per-model inference runtimes in the prediction manifest. Per-model and per-target rows: `results/protocol_v1/rep*/summary/`. All energy and CO₂ figures in this README are after the [RAPL glitch correction](#known-issue-rapl-counter-glitch-in-the-af2-environment) (round 1 only: 2 AF2 stages, 0.1456 kWh removed; rounds 2 and 3 needed none).

**Round-to-round reproducibility is 0.11 % on energy** (5.753 / 5.762 / 5.764 kWh) and **0.09 % on wall time** (42.08 / 42.15 / 42.10 h). Every per-model runtime CV is ≤ 0.47 %.

#### Cost (n=3)

Attributed per-model cost: correct for comparing models to each other, but **not additive across models**, because the shared MMseqs2 MSA is built once per round and charged to colabfold, openfold, protenix, boltz2 and af2_mmseqs2.

| Model | Total runtime (h) | Inference runtime (h) | Energy (kWh) | CO₂ KOR (g) | CO₂ world (g) |
|---|---:|---:|---:|---:|---:|
| af2 | 22.21 ± 0.04 | 1.78 ± 0.00 | 2.773 ± 0.003 | 1194 ± 2 | 1317 ± 2 |
| af2_mmseqs2 | 12.14 ± 0.05 | 1.78 ± 0.00 | 1.414 ± 0.009 | 609 ± 4 | 671 ± 4 |
| colabfold | 12.08 ± 0.05 | 1.71 ± 0.00 | 1.360 ± 0.009 | 586 ± 4 | 646 ± 4 |
| protenix | 11.46 ± 0.05 | 1.09 ± 0.00 | 1.232 ± 0.009 | 530 ± 4 | 585 ± 4 |
| openfold | 11.23 ± 0.05 | 0.86 ± 0.00 | 1.318 ± 0.008 | 568 ± 4 | 626 ± 4 |
| boltz2 | 11.13 ± 0.05 | 0.76 ± 0.00 | 1.237 ± 0.009 | 532 ± 4 | 587 ± 4 |
| chai1 | 1.49 ± 0.00 | 1.49 ± 0.00 | 0.330 ± 0.000 | 142 ± 0 | 157 ± 0 |
| omegafold | 1.35 ± 0.00 | 1.35 ± 0.00 | 0.358 ± 0.000 | 154 ± 0 | 170 ± 0 |
| esmfold | 0.74 ± 0.00 | 0.74 ± 0.00 | 0.127 ± 0.000 | 55 ± 0 | 60 ± 0 |

Whole-benchmark cost with each MSA counted once (`benchmark_incremental_*`): **42.34 ± 0.04 h, 5.76 ± 0.01 kWh, 2,480 ± 3 g CO₂ (KOR) / 2,736 ± 3 g (world)** per round. Almost half of the runtime is AF2's own MSA search (20.4 h), a quarter the shared MMseqs2 search (10.3 h).

Without the RAPL glitch correction, round 1's af2 would read 2.922 kWh instead of 2.777 (≈1,258 g instead of 1,195). Rounds 2 and 3 need no correction at all, and after round 1's AF2 inference was re-measured both remaining corrections fall in step 2, not in inference.

#### How energy is measured

| Column | Source | Measured? |
|---|---|---|
| CPU energy | Intel RAPL package counter (`/sys/class/powercap/intel-rapl:0`) | **Yes**, whole package: RAPL cannot be split by process, so process mode does not reduce it |
| GPU energy | NVML, GPU 1 only (CodeCarbon 3.2.3 follows `CUDA_VISIBLE_DEVICES`) | **Yes** |
| RAM energy | CodeCarbon's estimate from the resident memory of the tracked process and its children (process mode) | **No**, an estimate: ~10 W during inference, ~32 W during the MMseqs2 search |
| CO₂ KOR | CodeCarbon's Korea grid intensity × energy | — |
| CO₂ world | 475 g CO₂e/kWh × energy, computed in the summary | — |

- The RAPL counters are root-only after every reboot. Make them readable before a round with `sudo chmod o+r /sys/class/powercap/intel-rapl:*/energy_uj`; every protocol step refuses to start otherwise. Readable RAPL counters are a known side channel (the "Platypus" attack), which is why they are root-only by default.
- Alongside CodeCarbon, each round logs RAPL package and DRAM power every 5 s (`scripts/log_rapl.sh` → `rapl.csv`) and every GPU's power (`scripts/log_gpu_power.sh` → `gpu_power.csv`). These are cross-checks only; reported figures are CodeCarbon's readout.

#### Known issue: RAPL counter glitch in the AF2 environment

**CodeCarbon 3.2.3 sometimes adds one or two whole RAPL counter ranges (0.0729 kWh each, `max_energy_range_uj`) to the CPU energy of AF2 stages. Round 1's figures are corrected for it.**

- **Cause** (diagnosed with an instrumented re-run, `results/diagnostics/rapl_glitch_20261217/`, not in git): CodeCarbon starts a new measurement thread every second, and its RAPL reader is not thread-safe. In the AF2 runs the tracker runs inside the AF2 Python process, where JAX keeps the CPU busy; the measurement threads then stall (gaps of up to 22 s) and fire several at once. When two update the counter at the same time, one compares an older reading with the newer stored value, takes it for a counter wrap and adds a full range; both threads can then pick up the inflated delta, adding two ranges. The other models and the MMseqs2 step run the tracker in a separate, mostly idle wrapper process and never showed it (0 of 360 stages in round 1).
- **Correction (round 1):** `protocol/04_summarize.py` integrates the round's independent RAPL log (`rapl.csv`, 5 s samples) over each stage's window. Where CodeCarbon's CPU energy exceeds it by a whole number of ranges (within 0.002 kWh), exactly those ranges are removed; energy and both CO₂ figures follow. Round 1 originally needed this on **8 of 495 stages**, all in the AF2 environment (0.5825 kWh). After its AF2 inference was re-measured with the external tracker (below), **2 stages remain**: the step-2 MSA build of T1137s7 and T1299, 0.1456 kWh. After correction these agree with the RAPL log to within 0.0001 kWh; every other stage already agreed to within 0.0002 kWh. Raw values stay in the CodeCarbon CSVs and in the `*_raw` columns of `summary/per_target.csv`; the list is `results/protocol_v1/rep1/summary/rapl_corrections.csv`, and `scripts/06_summarize_across_reps.py --cpu-corrections rep1=…` applies it to the cross-round tables. Rounds 2 and 3 need no correction.
- **Rounds 2 and 3** track AF2 like every other model, with the CodeCarbon 3.2.3 tracker in a separate wrapper process (`scripts/run_af2_tracked.py`, enabled by `AF2_EXTERNAL_TRACKER=1`). This was tested before round 2 (`results/diagnostics/external_tracker_20261217/`, not in git): the same instrumentation that made the glitch hit 2 of 2 in-process MSA builds produced **0 glitches in 8 runs** (3 MSA builds, 5 `af2_mmseqs2` inferences), with CPU power back to a plausible 69–75 W instead of 2,337–2,489 W. The cause is gone rather than merely absent: across 3,949 readings there were **zero** out-of-order updates and the scheduler fired exactly once per second (1,226 readings in 1,226 s), against stalls of up to 22 s in-process. Exactly one CodeCarbon file per stage confirms AF2's own tracker is suppressed. The glitch check still runs on every round.
- **Round 1's AF2 inference was re-run the same way** on 2026-12-21 (`scripts/refresh_rep1_af2_external_tracker.sh`), reusing step 1's A3Ms and step 2's `features.pkl` at the original seed 1, so only inference was repeated (1 h 47 m, not the 20 h MSA search). The in-process folders are kept under `rep1/_superseded/`. Besides the glitch, the in-process tracker also **double-counted the folding process's own memory**; the re-run removes both:

  | round 1, `af2` inference | in-process | external | rounds 2–3 |
  |---|---:|---:|---:|
  | RAM (kWh) | 0.0445 | **0.0170** | 0.0170 |
  | CPU, raw (kWh) | 0.4793 | **0.1172** | 0.1175 / 0.1174 |
  | GPU (kWh) | 0.1804 | 0.1834 | 0.1836 / 0.1837 |

  The raw CPU now lands within 1.7 % of the 0.1152 the glitch correction had reconstructed, which is an independent check on that correction. Accuracy did not move: re-scoring gives the same mean lDDT-Cα to ±0.0000 for eight models and −0.0006 for `af2` itself, well inside GPU nondeterminism and far below the ~0.02 a different seed would cause.
- **Step 2's MSA build was deliberately not re-run.** Its RAM is still +0.0149 kWh (+4 %) high in round 1 for the same reason (0.3708 against 0.3557 / 0.3561). Re-running it would cost 20 h and 2.45 kWh to correct 0.0149 kWh — a 164× loss on a benchmark that measures energy. The difference sits inside the n=3 error bar, and RAM is the one column that is an estimate rather than a measurement.
- **The CodeCarbon defect itself is unfixed** (`codecarbon/core/rapl.py`, `RAPLFile.delta` is an unlocked read-modify-write). Any tracker running in-process inside a busy workload remains exposed to it.

#### Known limitation: T1185s1/T1185s2

**AF2's BFD/UniRef30 HHblits search cannot be run for T1185s1 and T1185s2 on our database set.** HHblits (hh-suite 3.3.0, from the `openfold` env) completes the search and then aborts while merging hits into the MSA:

```
ERROR: Error in .../hhalignment.cpp:3539: MergeMasterSlave:
       did not find 494 match states in sequence 1 of UniRef100_Q0F0S0
```

Both targets (two domains of the same CASP15 protein; its third domain in the set, T1185s4, is unaffected) hit the same database entry, UniRef100_Q0F0S0, whose stored alignment is inconsistent with its profile in UniRef30_2021_03 (AlphaFold2's standard release). The failure is deterministic: it happens after ~20 min at the same point in every replicate and every protocol round, and no other target is affected. We deliberately keep this database release and do not patch it, so all runs use identical inputs.

For these two targets af2 therefore runs with `AF2_DB_PRESET=full_dbs_query_only_bfd`: the UniRef90 and MGnify (jackhmmer) and pdb70 template (HHsearch) searches run as normal, and the BFD/UniRef30 MSA is replaced by the query sequence alone. The run is tagged `msa_mode=official_af2_full_dbs_query_only_bfd_fallback`. Their af2 MSAs are therefore shallower than a full search would give, which may lower af2's accuracy on them. The failed ~20 min attempt is kept in the logs (`02_msa_af2/logs/<target>_full_dbs.log`, rc=1 in `feature_runtimes.csv`) but not counted in runtime or energy. Models using the shared MMseqs2 MSA are unaffected.


#### Energy by device (n=3)

CPU / GPU / RAM energy from the per-(target, model, stage) CodeCarbon CSVs, summed over all stages, with the shared MSA charged to every model that consumes it (not additive across models). This is a device split of energy, not of wall time. Source: `results/protocol_v1/replicate_summary_9models/reps_device_energy_{summary,per_rep,by_stage}.csv`.

| Model | CPU (kWh, RAPL) | GPU (kWh, NVML) | RAM (kWh, estimate) | Total (kWh) | GPU share (%) | Stage wall time (h) |
|---|---:|---:|---:|---:|---:|---:|
| af2 | 1.8319 ± 0.0035 | 0.5630 ± 0.0017 | 0.3779 ± 0.0086 | 2.7728 ± 0.0034 | 20.3 ± 0.1 | 22.17 ± 0.04 |
| af2_mmseqs2 | 0.6334 ± 0.0105 | 0.4394 ± 0.0005 | 0.3409 ± 0.0023 | 1.4136 ± 0.0089 | 31.1 ± 0.2 | 12.09 ± 0.05 |
| colabfold | 0.6377 ± 0.0107 | 0.3826 ± 0.0007 | 0.3400 ± 0.0023 | 1.3603 ± 0.0093 | 28.1 ± 0.2 | 12.03 ± 0.05 |
| openfold | 0.5771 ± 0.0103 | 0.4091 ± 0.0006 | 0.3322 ± 0.0023 | 1.3183 ± 0.0083 | 31.0 ± 0.2 | 11.18 ± 0.05 |
| boltz2 | 0.5631 ± 0.0104 | 0.3423 ± 0.0005 | 0.3312 ± 0.0023 | 1.2365 ± 0.0090 | 27.7 ± 0.2 | 11.08 ± 0.05 |
| protenix | 0.5841 ± 0.0105 | 0.3134 ± 0.0007 | 0.3344 ± 0.0023 | 1.2318 ± 0.0091 | 25.4 ± 0.2 | 11.41 ± 0.05 |
| omegafold | 0.0827 ± 0.0002 | 0.2620 ± 0.0000 | 0.0129 ± 0.0000 | 0.3576 ± 0.0002 | 73.3 ± 0.0 | 1.33 ± 0.00 |
| chai1 | 0.0896 ± 0.0001 | 0.2263 ± 0.0000 | 0.0143 ± 0.0000 | 0.3301 ± 0.0002 | 68.5 ± 0.0 | 1.47 ± 0.00 |
| esmfold | 0.0568 ± 0.0002 | 0.0621 ± 0.0001 | 0.0077 ± 0.0001 | 0.1266 ± 0.0004 | 49.0 ± 0.1 | 0.72 ± 0.00 |

The MSA steps are CPU-bound: GPU 1 averages 26.5 W during the MMseqs2 search (busy >10% in 3.4% of samples) and is idle (20 W) during AF2's search, so most of their GPU energy is idle draw.

## Repository Layout

```
Protein-Folding-Benchmark/
├── protocol/                         # Protocol v1: config, step scripts, PROTOCOL.md
├── scripts/                          # Pipeline scripts used by the protocol
├── runners/                          # Per-model bash wrappers (run_<model>.sh)
├── envs/                             # Conda environment YAML files
├── reproduction/                     # Reproduction kit for protocol v1 (drives protocol/); reference structures
├── results/protocol_v1/
│   ├── rep1/
│   │   ├── 01_msa_mmseqs2/           # Step 1: per-target runtimes (A3Ms not in git)
│   │   ├── 02_msa_af2/               # Step 2: per-target runtimes (features not in git)
│   │   ├── 03_inference/<ts>_combine-{8,9}models-gpu_rep1/   # Deliverable (see below)
│   │   ├── summary/                  # Per-step / per-model / per-target cost
│   │   └── config.env, git_commit.txt, git_uncommitted.txt, step_times.csv
│   └── replicate_summary_9models/    # Cross-round tables (scripts/06_summarize_across_reps.py --protocol-v1)
├── weights/                          # Model weights (local, not committed)
├── databases/ -> /data/chen/protein_folding_databases   # Symlink to shared DB storage
└── docs/                             # Scoring metrics, installation notes
```

### Deliverable structure (`<ts>_combine-9models-gpu_rep1/`)

```
<ts>_combine-9models-gpu_rep1/
├── predictions/<target>/<model>/      # rank_001.pdb, metadata.json, carbon/ (not in git)
├── references/<target>.pdb            # Experimental reference (not in git)
├── scores/                            # Per-target and summary scores (not in git)
├── metadata/
│   ├── prediction_manifest.csv        # One row per (target, model): paths, timing, carbon, MSA provenance
│   └── scoring_targets.csv            # 45 targets: pdb_id, chain_id, sequence, reference_pdb
├── <model>.json × 9                   # Per-model JSON: aggregate_summary + per_target array
└── manifest_used.csv
```

## Models

| Method | Publication | DOI | GitHub | Parameters | MSA in this benchmark |
|---|---|---|---|---:|---|
| ESMFold | Lin et al., 2023, *Science* | [`10.1126/science.ade2574`](https://doi.org/10.1126/science.ade2574) | [`facebookresearch/esm`](https://github.com/facebookresearch/esm) | 3.53 B (2.84 B ESM-2 + 693 M folding) | None — single-sequence language model |
| OmegaFold | Wu et al., 2022, bioRxiv | [`10.1101/2022.07.21.500999`](https://doi.org/10.1101/2022.07.21.500999) | [`HeliXonProtein/OmegaFold`](https://github.com/HeliXonProtein/OmegaFold) | 795 M (671 M OmegaPLM + 124 M folding) | None — single-sequence model |
| Boltz-2 | Passaro et al., 2025, bioRxiv | [`10.1101/2025.06.14.659707`](https://doi.org/10.1101/2025.06.14.659707) | [`jwohlwend/boltz`](https://github.com/jwohlwend/boltz) | 521 M | None — explicit no-MSA mode |
| Chai-1 | Boitreaud et al., 2024, bioRxiv | [`10.1101/2024.10.10.615955`](https://doi.org/10.1101/2024.10.10.615955) | [`chaidiscovery/chai-lab`](https://github.com/chaidiscovery/chai-lab) | 3.15 B (2.84 B ESM-2 + 316 M) | None — native embedding without MSA |
| ColabFold | Mirdita et al., 2022, *Nat. Methods* | [`10.1038/s41592-022-01488-1`](https://doi.org/10.1038/s41592-022-01488-1) | [`sokrypton/ColabFold`](https://github.com/sokrypton/ColabFold) | 93.2 M | Yes — local ColabFold/MMseqs2 (`mmseqs2_uniref_env`) |
| OpenFold | Ahdritz et al., 2024, *Nat. Methods* | [`10.1038/s41592-024-02272-z`](https://doi.org/10.1038/s41592-024-02272-z) | [`aqlaboratory/openfold`](https://github.com/aqlaboratory/openfold) | 93.2 M | Yes — shared ColabFold/MMseqs2 A3M from colabfold run. Uses OpenFold's own released weights, `finetuning_ptm_2.pt` (`model_1_ptm` preset), the highest-scoring checkpoint of that release (validation lDDT-Cα 0.9097). All three rounds use them: round 1 was re-run on them on 2026-12-17 (before that this row used AlphaFold2's `params_model_1.npz`), and rounds 2 and 3 ran after that date and used them from the start. |
| Protenix | Zhang et al., 2026, bioRxiv | [`10.64898/2026.02.05.703733`](https://doi.org/10.64898/2026.02.05.703733) | [`bytedance/Protenix`](https://github.com/bytedance/Protenix) | 368 M | Yes — shared ColabFold/MMseqs2 A3M converted to paired/unpaired Protenix format |
| AlphaFold2 (af2) | Jumper et al., 2021, *Nature* | [`10.1038/s41586-021-03819-2`](https://doi.org/10.1038/s41586-021-03819-2) | [`google-deepmind/alphafold`](https://github.com/google-deepmind/alphafold) | 93.2 M | Yes — official AlphaFold2 full database search + JAX inference, split into separate MSA-feature and inference CodeCarbon stages |
| AlphaFold2 (af2_mmseqs2) | Jumper et al., 2021, *Nature* | [`10.1038/s41586-021-03819-2`](https://doi.org/10.1038/s41586-021-03819-2) | [`google-deepmind/alphafold`](https://github.com/google-deepmind/alphafold) | 93.2 M | Yes — official AlphaFold2 code and `params_model_1` on the shared ColabFold/MMseqs2 A3M, no templates |

Parameters are counted from the local weights (summed `tensor.numel()` / `.npz` array sizes) and include every weight loaded at inference, protein language models included: ESMFold and Chai-1 load the ESM-2 3B language model (`esm2_t36_3B_UR50D`, 2.84 B) as a separate checkpoint, and OmegaFold's checkpoint contains its own OmegaPLM. The language models replace the MSA as the source of evolutionary information.

## Environments

One driver/scoring environment plus one isolated conda environment per model. Do not co-install folding models.

| Environment | Purpose |
|---|---|
| `folding-benchmark` | Pipeline driver, scoring, and export scripts |
| `esmfold` | ESMFold backend |
| `omegafold` | OmegaFold backend |
| `boltz` | Boltz-2 backend (backend ID `boltz2`) |
| `chai1` | Chai-1 backend |
| `colabfold` | ColabFold backend |
| `openfold` | OpenFold backend; also provides hhblits/jackhmmer/hhsearch for af2 MSA search |
| `protenix` | Protenix backend |
| `af2` | Official AlphaFold2 backend |

Environment YAML files are in `envs/`. See `model-installation/` for per-model setup notes.

## Reproduction

Follow [`protocol/PROTOCOL.md`](protocol/PROTOCOL.md). In short, on a machine with the environments, weights and databases installed:

```bash
sudo chmod o+r /sys/class/powercap/intel-rapl:*/energy_uj   # once per boot
bash protocol/00_setup_codecarbon.sh                         # once: CodeCarbon 3.2.3 in every env
for rep in rep1 rep2 rep3; do bash protocol/run_round.sh $rep; done   # ~42 h each, serial
conda run -n folding-benchmark python scripts/06_summarize_across_reps.py --protocol-v1 \
  --run-dirs results/protocol_v1/rep*/03_inference/*_combine-9models-gpu_rep* \
  --rep-labels rep1 rep2 rep3 \
  --cpu-corrections rep1=results/protocol_v1/rep1/summary/rapl_corrections.csv \
                    rep2=results/protocol_v1/rep2/summary/rapl_corrections.csv \
                    rep3=results/protocol_v1/rep3/summary/rapl_corrections.csv \
  --out-dir results/protocol_v1/replicate_summary_9models
```

`PROTOCOL.md` also gives a 2-target smoke test (~1.5 h).

To reproduce these results on another machine, use the kit in [`reproduction/`](reproduction/). It installs the stack (including the CodeCarbon 3.2.3 pin and OpenFold's own weights), checks the measurement setup, and then runs `protocol/run_round.sh` itself with that machine's paths, so a reproduction executes this same code rather than a stand-in. It can also reuse the published MSAs instead of rebuilding them, which cuts the compute from ~127 h to ~35 h at the cost of quoting the MSA figures rather than measuring them. `reproduction/reference/` holds the expected n=3 values, regenerated from the three rounds by `reproduction/scripts/make_reference.py`.

## Scoring Methodology

| Metric | Tool | Description |
|---|---|---|
| lDDT-Cα | Internal (lddt library) | Primary ranking metric. Local distance difference test on Cα atoms. |
| TM-score | USalign | Normalized by reference length. Reports TM-score vs. reference and vs. prediction. |
| GDT_TS | TMscore executable | Reported on both 0–1 (`gdt_ts`) and 0–100 (`gdt_ts_percent`) scales. |
| Cα-RMSD | Internal | Diagnostic geometry metric. |

All metrics use **match-mode `sequence`** (Needleman-Wunsch Cα alignment) so that the residue correspondence respects sequence identity rather than structure alone. See `docs/scoring_metrics.md` for full column definitions and caveats.

## Hardware

- **CPU:** Intel Xeon Gold 6240R, 1 socket, 24 cores / 48 threads
- **RAM:** 251 GiB
- **GPUs:** GPU 0 NVIDIA RTX A4500 (unused), GPU 1 NVIDIA RTX A5000 (benchmark GPU), GPU 2 NVIDIA RTX A5000 (unused)
- **NVIDIA driver:** 580.196.07
- **OS/kernel:** Ubuntu Linux, kernel `6.8.0-155-generic`, x86_64

## Caveats

1. **Seven of the nine models are not reproducible run to run.** Measured across the three rounds, per target:

   | Model | Max lDDT-Cα deviation | Targets differing by >0.001 |
   |---|---:|---:|
   | chai1 | 0.176 | 45 / 45 |
   | af2 | 0.154 | 39 / 45 |
   | openfold | 0.135 | 38 / 45 |
   | af2_mmseqs2 | 0.101 | 37 / 45 |
   | boltz2 | 0.092 | 45 / 45 |
   | protenix | 0.045 | 20 / 45 |
   | colabfold | 0.007 | 9 / 45 |
   | esmfold | 0.000 | 0 / 45 |
   | omegafold | 0.000 | 0 / 45 |

   **esmfold and omegafold are bit-identical** across all three rounds. The others vary for different reasons: af2 and af2_mmseqs2 draw a per-round seed that drives MSA subsampling; chai1, boltz2 and protenix are diffusion samplers; OpenFold additionally tunes its chunk size from machine timing. All of them also sit on non-deterministic GPU kernels.

   This is per-target scatter, and it largely averages out: the 45-target **mean** is stable to ±0.0034 or better for every model (the ± column in the results table). It does mean a single round cannot resolve small per-target differences.

2. **Boltz-2 CASP15 leakage.** Boltz-2's training-data PDB cutoff is 2023-06-01, which postdates CASP15. The 33 CASP15 targets (released 2022–2023) may overlap Boltz-2's training data. Interpret Boltz-2's CASP15 target numbers with that caveat. The 12 CASP16 targets (released 2024) are unaffected.

3. **Training-data cutoffs.** All other models have cutoffs that predate CASP15: af2/colabfold = 2018-04-30; ESMFold = 2020-05-01; Chai-1 = 2021-01-12; Protenix = 2021-09-30. OmegaFold's cutoff is not documented by the authors. OpenFold does not document a cutoff for its released weights; the related [OpenProteinSet paper](https://arxiv.org/abs/2308.05326) from the same group reports a December 2021 PDB cutoff for its AlphaFold2 replication. Either value predates CASP15 (2022) and CASP16 (2024).

4. **Close ranks are not separated, even at n=3.** The accuracy table is ordered by mean lDDT-Cα, but several gaps are smaller than the round-to-round spread and should not be read as a ranking. colabfold (0.8760 ± 0.0001) vs af2_mmseqs2 (0.8752 ± 0.0014) differ by 0.0008, inside af2_mmseqs2's own ±; openfold (0.8668 ± 0.0034) vs af2 (0.8652 ± 0.0022) differ by 0.0016, well inside both. Separated with confidence are: the top six as a group over esmfold, chai1 and omegafold, and protenix over boltz2. Three rounds fix the mean to ~±0.003; resolving the close pairs would need many more.

5. **GDT_TS caveat.** GDT_TS requires the external `TMscore` binary. Without it the scoring script falls back to an internal Cα-only approximation, which may differ slightly.

6. **Timing and carbon.** For MSA-using models, total runtime and CO₂ include the MSA step they consume (step 1 for the shared-MSA models, step 2 for af2) plus inference. For the MSA-free models (esmfold, omegafold, chai1), only inference is measured.

## Documentation

- `protocol/PROTOCOL.md` — protocol v1: settings, steps, how to run, output layout
- `docs/scoring_metrics.md` — full definitions of all score and metadata columns
- `docs/multitarget_benchmark.md` — protocol notes and run history
- `docs/model_installation_status.md` — per-model installation status
- `model-installation/` — per-model setup guides

# Protein-Folding-Benchmark

Local benchmark harness for protein structure prediction. Runs 8 predictors on 45 CASP15/CASP16 monomer targets, scores each prediction against experimental references, and records runtime, MSA provenance, and CO₂e via CodeCarbon.

## Benchmark Scope

- **Targets:** 45 unique CASP15/CASP16 monomer domains (<1000 residues): 33 from CASP15 (2022) and 12 from CASP16 (2024). The working target set is defined by `results/2026-06-06-combine-8models/metadata/scoring_targets.csv`.
- **Models:** 8 — ESMFold, OmegaFold, Boltz-2, Chai-1, ColabFold, OpenFold, Protenix, AlphaFold2 (af2).
- **Metrics:** lDDT-Cα (primary), TM-score (USalign), GDT_TS (0–1 and %), Cα-RMSD.
- **Carbon accounting:** [Protocol v1](protocol/PROTOCOL.md): CodeCarbon **3.2.3** in every environment, `tracking_mode=process`, `country_iso_code=KOR` (Korea's grid, as in the other Carbon4Science tasks), with the world average (475 g CO₂e/kWh) also reported from the same energy; Intel RAPL readable. Runtime and carbon are recorded at every step: MMseqs2 MSA → AF2 MSA/features → inference. Replicates before protocol v1 mixed CodeCarbon 2.2.2 and 3.2.7, ran in machine mode and, in reps 1–4, without RAPL; see [CodeCarbon version](#codecarbon-version).
- **Deliverable:** `results/2026-06-06-combine-8models/` — self-contained folder with 360 predicted structures (45 targets × 8 models), reference structures, scores, and metadata.

## Results

**Current results: 3 replicates (n=3, 2026-08-03), plus `af2_mmseqs2` added to the same three replicates on 2026-10-24, and AF2's own MSA search re-run in replicates 2 and 3 on 2026-11-04 so that it too is n=3.** Every value is **mean ± sample std across the three replicates**, where each replicate value is itself a mean over the 45 targets. This is a different quantity from the across-target std in the score CSVs.

| Model | Mean lDDT-Cα | Mean TM-score | Mean GDT_TS (%) | Mean Cα-RMSD (Å) | MSA |
|---|---:|---:|---:|---:|---|
| colabfold | 0.8760 ± 0.0002 | 0.7698 ± 0.0007 | 70.87 ± 0.03 | 11.964 ± 0.023 | ColabFold/MMseqs2 |
| openfold | 0.8753 ± 0.0018 | 0.7698 ± 0.0033 | 71.22 ± 0.33 | 11.695 ± 0.033 | ColabFold/MMseqs2 (shared) |
| af2_mmseqs2 | 0.8752 ± 0.0014 | 0.7687 ± 0.0022 | 71.23 ± 0.37 | 11.794 ± 0.105 | ColabFold/MMseqs2 (shared), no templates |
| protenix | 0.8709 ± 0.0008 | 0.7444 ± 0.0006 | 69.45 ± 0.09 | 15.361 ± 0.001 | ColabFold/MMseqs2 (shared) |
| af2 | 0.8676 ± 0.0005 | 0.7617 ± 0.0015 | 70.13 ± 0.21 | 11.221 ± 0.156 | Official AF2 DBs |
| boltz2 | 0.8627 ± 0.0018 | 0.7321 ± 0.0026 | 68.39 ± 0.13 | 17.579 ± 0.151 | ColabFold/MMseqs2 (shared) |
| esmfold | 0.8101 ± 0.0000 | 0.7042 ± 0.0000 | 64.08 ± 0.00 | 15.397 ± 0.000 | None (language model) |
| chai1 | 0.7977 ± 0.0009 | 0.6928 ± 0.0025 | 62.12 ± 0.13 | 17.479 ± 0.679 | None (embedding) |
| omegafold | 0.7697 ± 0.0000 | 0.6690 ± 0.0000 | 59.19 ± 0.00 | 17.345 ± 0.000 | None (language model) |

Cost with the same error bars is in the [Cost (n=3)](#cost-n3) table below. Full per-target and per-model scores: `results/replicate_summary_9models/` (all 9 models; `results/replicate_summary/` is the original 8-model summary, identical for those 8) and each replicate's `scores/all_targets_model_summary.csv`.

### af2_mmseqs2: official AlphaFold2 run like the other MSA-based models (2026-10-24)

`af2_mmseqs2` is the official DeepMind AlphaFold2 code with the same `params_model_1` weights and the same per-replicate seed as `af2`, but fed the way colabfold, openfold, boltz2 and protenix are: the **shared ColabFold/GPU-MMseqs2 A3M of the same replicate, with no templates**. `af2` instead searches UniRef90/MGnify (jackhmmer) and BFD/UniRef30 (HHblits) and adds pdb70 templates (HHsearch). There is no official AF2 MMseqs2 mode; `scripts/build_af2_mmseqs2_features.py` builds AF2's `features.pkl` from the A3M with AF2's own feature code (rebuilding AF2's original MSAs through the same path reproduces `af2`'s sequence and MSA features exactly, 45/45), and `scripts/run_af2_mmseqs2.sh` runs inference through the normal af2 runner.

- **Replicates:** `results/20261024_combine-9models-gpu_rep1` and `results/20261105_combine-9models-gpu_rep{2,3}` = the three published 8-model folders (their 8 models' scores and costs are identical in the copies) plus `af2_mmseqs2`, built with `scripts/add_af2_mmseqs2_to_combine.py`. 135/135 predictions succeeded.
- **Cost = that replicate's ColabFold MSA build for the target + AF2 inference**, exactly as for boltz2/openfold/protenix (`fix_boltz2_shared_msa_attribution.py --model af2_mmseqs2`). In the whole-benchmark total the MSA is still counted once.
- **Accuracy:** af2_mmseqs2, colabfold and openfold are within each other's across-replicate std, so the top three are a tie. Against `af2` the paired per-target difference is +0.0076 ± 0.0407 lDDT-Cα (better on 10 targets, worse on 5, within ±0.01 on 30), and almost all of the mean comes from one target (T1266, +0.25; +0.0021 without it). Swapping AF2's own MSA + templates for the shallower shared MMseqs2 MSA (median depth 2611 vs 4943 sequences) and no templates does not cost AF2 accuracy on these targets, and takes 8.3 h instead of ~21.6 h per replicate. Per-target detail: `results/replicate_summary_9models/AF2_MMSEQS2.md`.
- af2_mmseqs2 was run on 2026-10-24, after the original replicates, on the same machine (one RTX A5000). Its inference ± is therefore a same-day spread (±0.4 g CO₂), and its CO₂ ± (84 g) comes entirely from the charged ColabFold MSA, which carries the rep1 energy anomaly described below.

### Replicate design and what the error bars mean (n=3, 2026-08-03)

The full 8-model benchmark was run three times end to end on GPU, to put error bars on cost (runtime / energy / CO₂). It turned out to be necessary for accuracy as well — see below. All **1080/1080 predictions succeeded** (45 targets × 8 models × 3 reps).

- **Replicates:** `results/2026-06-09-combine-8models-gpu` (rep1), `results/20261105_combine-8models-gpu_rep2`, `results/20261105_combine-8models-gpu_rep3`. The rep2/rep3 folders are the original `results/20260802_082154_combine-8models-gpu_rep2` and `results/20260803_005751_combine-8models-gpu_rep3` (kept for provenance) with af2 replaced by a run that searched its own MSA (`results/20261028_080926_af2_full_search_rep2`, `results/20261102_231035_af2_full_search_rep3`; driver `scripts/run_af2_full_search_reps.sh`). The other seven models are identical in both versions.
- **Driver:** `scripts/run_two_more_reps.sh` (serial, pinned to one GPU). **Aggregator:** `scripts/06_summarize_across_reps.py` → `results/replicate_summary/`.
- GDT_TS uses the `external_tmscore_matched` method (2026-07-30 re-scoring); it is **not** comparable with `internal_iterative_ca` values published earlier. lDDT-Cα, TM-score and Cα-RMSD are unaffected by that change.

**Only 2 of 8 models are deterministic.** esmfold and omegafold reproduce exactly (0.000000 spread on all 45 targets). At the per-target level, 152 of the 315 non-af2 (target, model) pairs exceed a 1e-3 lDDT-Cα tolerance — max spread boltz2 0.105, openfold 0.089, chai1 0.082, protenix 0.062, colabfold 0.0055. **chai1 is MSA-free**, so its spread cannot come from MSA rebuild; that isolates genuine sampling nondeterminism in the diffusion-based models. Per-target detail: `results/replicate_summary/reps_accuracy_consistency.csv`.

Per-target variation largely averages out at the benchmark level (all across-rep stds ≤ 0.0018 lDDT-Cα), so the overall ranking is stable — **except at the top**: colabfold leads openfold by 0.0007 lDDT-Cα, smaller than openfold's own across-rep std of 0.0018, and the order flips by metric (openfold leads on GDT_TS, they tie on TM-score to 4 d.p.). **colabfold and openfold are not separable in this benchmark.**

#### Cost (n=3)

Attributed per-model cost — correct for comparing models to each other, but **not additive across models**, because the shared ColabFold/MMseqs2 MSA is built once per replicate and re-charged to colabfold, openfold, protenix, boltz2 and af2_mmseqs2.

| Model | Total runtime (h) | Inference runtime (h) | CO₂ (g) |
|---|---:|---:|---:|
| af2 | 21.57 ± 0.05 | 1.76 ± 0.03 | 2066 ± 32 |
| colabfold | 8.36 ± 0.18 | 1.81 ± 0.04 | 393 ± 112 |
| af2_mmseqs2 | 8.27 ± 0.17 | 1.72 ± 0.00 | 486 ± 84 |
| protenix | 7.72 ± 0.19 | 1.17 ± 0.03 | 378 ± 57 |
| openfold | 7.43 ± 0.17 | 0.88 ± 0.06 | 401 ± 67 |
| boltz2 | 7.38 ± 0.17 | 0.82 ± 0.01 | 362 ± 58 |
| chai1 | 1.67 ± 0.30 | 1.67 ± 0.30 | 208 ± 20 |
| omegafold | 1.42 ± 0.10 | 1.42 ± 0.10 | 210 ± 26 |
| esmfold | 0.78 ± 0.10 | 0.78 ± 0.10 | 79 ± 7 |

Whole-benchmark cost with the shared MSA counted once (`benchmark_incremental_*`): **36.7 ± 0.6 h** per replicate for the 8 models, **38.4 ± 0.6 h** with af2_mmseqs2 (it adds only its 1.72 h of inference). More than half of it is AF2's MSA search (19.8 h).

Three caveats on the cost figures:

- **AF2's MSA search is the single largest cost item:** 19.81 ± 0.02 h, 3,883 ± 52 Wh and 1,844 ± 25 g CO₂ per replicate (n=3); it takes longer than all other models' inference combined. Until 2026-11-04 replicates 2 and 3 reused replicate 1's `features.pkl`, so this was a single measurement; both were re-run with a full search. In every replicate HHblits on BFD/UniRef30 fails for T1185s1/T1185s2, which use the `full_dbs_query_only_bfd` fallback; see [Known limitation: T1185s1/T1185s2](#known-limitation-t1185s1t1185s2). Unlike the MMseqs2 A3M, AF2's MSAs are not byte-identical across replicates (HHblits returns a few sequences more or fewer, e.g. 4,249 vs 4,254 for T1112), which is one reason af2's accuracy varies between replicates.
- **Energy/CO₂ error bars are inflated by rep1, which should be excluded from energy figures.** rep2 and rep3 agree to within ~1% on energy, while rep1 is a systematic outlier in both directions by model group (~30–58% higher for the shared-MSA consumers, 14–20% lower for the MSA-free ones). rep1 ran seven of eight models under a different CodeCarbon version, which uses a different CPU estimate (see [How energy is measured](#how-energy-is-measured)). Its GPU energy is also ~2× that of rep2/rep3 even for colabfold, which ran under the same CodeCarbon version in every replicate. That remains unexplained: rep1 had no idle check and no per-GPU log, so other work on the machine, or a different GPU selection, cannot be ruled out. rep1's inference runtime is also 12–26% longer for chai1, esmfold, omegafold and openfold, so it is not a clean runtime replicate either; its accuracy is unaffected.
- Runtime reproducibility is ~2% CV for the MSA-dominated models. The higher CV for the MSA-free models (chai1 18%, esmfold 13%) reflects their small totals, not instability.

#### How energy is measured

Checked on 2026-12-14, after a reboot made the Intel RAPL energy counters root-only and CodeCarbon visibly fell back to an estimate. The counters had never been readable before: every replicate up to rep4 ran with them root-only. What each CodeCarbon column actually is on this machine:

| Column | Source | Measured? |
|---|---|---|
| GPU energy | NVML (NVIDIA driver) | **Yes**, but which GPUs it covers depends on the CodeCarbon version. v3.2.7 (colabfold, and the shared MSA build, in every replicate) follows `CUDA_VISIBLE_DEVICES` and measures GPU 1 alone. v2.2.2 (the other models in reps 2–4, and af2 in every replicate) ignores it and sums all three GPUs, including the idle draw of the two the benchmark does not use: ~15 W in rep4 after GPU 0 was replaced by an RTX A4500, ~39 W during the October AF2 searches. In those rows this adds 0.015–0.04 kWh per hour of stage time, depending on the period. |
| CPU energy, reps 1–4 | CodeCarbon estimate. v2.2.2 (most models in reps 2–4): constant 42.5 W. v3.2.7 (colabfold in all reps, most models in rep1): 165 W × (0.1 + 0.9 × load³), floor 16.5 W | **No.** For the shared MSA build the estimate is ~8 W average, where RAPL measures ~44–53 W. |
| CPU energy, MSA-only reps (rep5, rep6) | Intel RAPL package domain | **Yes** |
| RAM energy | CodeCarbon's fixed 70 W estimate, in every run | **No.** RAPL measures ~12 W of DRAM draw on this machine. |

Consequences:

- **GPU energy is the only figure measured in every replicate** and is the one to use for comparing models, once the idle draw of GPUs 0 and 2 is removed from the v2.2.2 rows. For rep4 this can be done from the per-GPU log (`results/run_rep4.machine_load.csv`); reps 2–3 have no per-GPU log, so that correction would have to be estimated. Total energy and CO₂ include CPU and RAM estimates, so they depend on which CodeCarbon version a stage ran under; treat them as estimates.
- The shared ColabFold/MMseqs2 MSA build is CPU-bound, so its estimated cost is the least reliable. It is being re-measured in MSA-only replicates (`scripts/run_msa_only_reps.sh`, rep5 and rep6, 2026-12-14) with RAPL readable. Alongside CodeCarbon, `scripts/log_rapl.sh` records RAPL package and DRAM power and `scripts/log_gpu_power.sh` records power for each GPU, so the MSA figure can use GPU 1 alone. `scripts/06_summarize_across_reps.py --msa-only-dirs … --rapl-log … --gpu-power-log …` reports these measurements in their own table.
- The rep1 energy anomaly is explained by this: rep1 ran most models under CodeCarbon 3.2.7 (CPU-load estimate) where reps 2–4 used 2.2.2 (constant 42.5 W), which is why rep1's CPU energy is 3–4× lower. Its higher GPU energy is not explained by this and remains unexplained (no idle check, no per-GPU log in rep1).
- AF2's ~10% lower energy in rep4 at the same runtime comes from the replacement of GPU 0, which lowered the idle draw of the unused cards: AF2's CPU-only MSA stage drew 58 W of GPU power in reps 2–3 and 37 W in rep4. It is not a change in AF2 itself.
- To make RAPL readable after a reboot (it resets every boot): `sudo chmod o+r /sys/class/powercap/intel-rapl:*/energy_uj`. Both launch scripts refuse to start if the counters are unreadable. Note that readable RAPL counters are a known side channel (the "Platypus" attack), which is why they are root-only by default.

#### Protocol v1 results (CodeCarbon 3.2.3)

Round 1 (`rep1`, 2026-12-15 to 2026-12-17) of [protocol v1](protocol/PROTOCOL.md) is recorded under `results/protocol_v1/`, in the same format as the replicates above. Rounds 2 and 3 will be added the same way.

| Path | Content |
|---|---|
| `results/protocol_v1/rep1/03_inference/20261216_202908_combine-9models-gpu_rep1/` | per-model JSONs, `manifest_used.csv`, `metadata/` (9 models) |
| `results/protocol_v1/rep1/03_inference/20261216_202908_combine-8models-gpu_rep1/` | the same for the 8 original models |
| `results/protocol_v1/replicate_summary_9models/` | cross-replicate tables from `scripts/06_summarize_across_reps.py` (n=1 so far) |
| `results/protocol_v1/rep1/summary/` | per-step and per-model cost from `protocol/04_summarize.py`, with CO₂ for Korea's grid and the world average |
| `results/protocol_v1/rep1/{01_msa_mmseqs2,02_msa_af2}/` | per-target runtimes of the two MSA steps |
| `results/protocol_v1/rep1/{config.env,git_commit.txt,git_uncommitted.txt,step_times.csv}` | settings, code version and per-step wall time of the round |

All 495 CodeCarbon stages are 3.2.3, `tracking_mode=process`, `country_iso_code=KOR`. In the `replicate_summary_9models` tables, `co2` columns are therefore Korea's grid, not the world average used for the replicates above.

**Known glitch, not yet corrected:** 7 of the 135 AF2-environment stages (step-2 MSA build for T1299; `af2` inference for T1104, T1114s2, T1145, T1159, T1272s9; `af2_mmseqs2` inference for T1137s7) report exactly one RAPL counter range (0.0729 kWh) too much CPU energy. The independent RAPL log recorded alongside the round confirms this. The values here are CodeCarbon's raw readout; the cause is being investigated.

#### Known limitation: T1185s1/T1185s2

**AF2's BFD/UniRef30 HHblits search cannot be run for T1185s1 and T1185s2 on our database set.** HHblits (hh-suite 3.3.0, from the `openfold` env) completes the search and then aborts while merging hits into the MSA:

```
ERROR: Error in .../hhalignment.cpp:3539: MergeMasterSlave:
       did not find 494 match states in sequence 1 of UniRef100_Q0F0S0
```

Both targets (two domains of the same CASP15 protein; its third domain in the set, T1185s4, is unaffected) hit the same database entry, UniRef100_Q0F0S0, whose stored alignment is inconsistent with its profile in UniRef30_2021_03 (AlphaFold2's standard release). The failure is deterministic: it happens after ~20 min at the same point in every replicate and every protocol round, and no other target is affected. We deliberately keep this database release and do not patch it, so all runs use identical inputs.

For these two targets af2 therefore runs with `AF2_DB_PRESET=full_dbs_query_only_bfd`: the UniRef90 and MGnify (jackhmmer) and pdb70 template (HHsearch) searches run as normal, and the BFD/UniRef30 MSA is replaced by the query sequence alone. The run is tagged `msa_mode=official_af2_full_dbs_query_only_bfd_fallback`. Their af2 MSAs are therefore shallower than a full search would give, which may lower af2's accuracy on them. The failed ~20 min attempt is kept in the logs (`02_msa_af2/logs/<target>_full_dbs.log`, rc=1 in `feature_runtimes.csv`) but not counted in runtime or energy. Models using the shared MMseqs2 MSA are unaffected.

#### CodeCarbon version

**Cost figures come from [protocol v1](protocol/PROTOCOL.md)** (from 2026-12-15): CodeCarbon 3.2.3 in every environment that hosts a tracker (`folding-benchmark`, which wraps all models except colabfold; `af2`, which wraps AF2's split pipeline; and `colabfold`), `tracking_mode=process`, `country_iso_code=KOR`, `measure_power_secs=1`. This matches the other Carbon4Science tasks (Retro, Forward, MLIP). The world-average figure (475 g CO₂e/kWh) is computed from the same energy. Each round runs, serially on GPU 1: (1) the shared ColabFold/MMseqs2 MSA for all targets, (2) AF2's full-database MSA and feature build, (3) inference for all nine models consuming those MSAs, and (4) a summary. Every step checks the CodeCarbon version, RAPL readability and that the GPUs are idle before it starts. Environment package lists from before each CodeCarbon change are in `results/env_snapshots/`.

In process mode with RAPL readable, CodeCarbon 3.2.3 still reports CPU energy for the whole package (RAPL cannot be split by process); RAM is estimated from the resident memory of the tracked process and its children, and GPU energy is NVML for GPU 1.

| Runs | CodeCarbon | Mode | CPU energy | GPU energy covers |
|---|---|---|---|---|
| rep1 (2026-06) | 3.2.7, except af2 on 2.2.2 | machine | estimated | GPU 1 (3.2.7 rows) / all three GPUs (2.2.2 rows) |
| reps 2–4 (2026-08 to 2026-12) | 2.2.2, except colabfold and the shared MSA build on 3.2.7 | machine | estimated | all three GPUs (2.2.2 rows) / GPU 1 (3.2.7 rows) |
| MSA-only rep5, rep6 (2026-12-14/15) | 3.2.7 | machine | RAPL | GPU 1 |
| protocol v1 rounds (from 2026-12-15) | 3.2.3 | process | RAPL | GPU 1 |

The version matters: for the same inference work, 2.2.2 recorded 40–60% more total energy than 3.2.7, mostly through its fixed RAM estimate (94 W vs ~35 W) and its constant 42.5 W CPU. Figures from different versions or modes are therefore not averaged together, and pre-protocol replicates (reps 1–6) are not mixed with protocol v1 rounds. Reps 1–4 remain valid for accuracy and runtime.

#### Energy by device (n=3)

CPU / GPU / RAM energy from the per-(target, model, stage) CodeCarbon CSVs, summed over all stages. **This is a device split of energy, not of wall time.** The prediction manifest records no device at all, and a stage occupies wall-clock while both CPU and GPU are partly busy, so there is no meaningful per-device wall time to report. Source: `results/replicate_summary/reps_device_energy_{summary,per_rep,by_stage}.csv`.

As in the runtime table, the shared ColabFold MSA is **charged to every model that consumes it** (openfold, boltz2, protenix, af2_mmseqs2) even though it is built once, under colabfold. Per-model figures therefore compare models to each other but are **not additive across models**.

| Model | CPU (kWh) | GPU (kWh) | RAM (kWh) | GPU share (%) | Measured wall time (h) |
|---|---:|---:|---:|---:|---:|
| af2 | 0.9529 ± 0.0183 | 1.4758 ± 0.0869 | 2.0956 ± 0.0395 | 32.6 ± 0.9 | 22.42 ± 0.43 |
| colabfold | 0.0824 ± 0.0018 | 0.4571 ± 0.2356 | 0.2871 ± 0.0063 | 53.1 ± 11.4 | 8.31 ± 0.18 |
| af2_mmseqs2 | 0.1254 ± 0.0017 | 0.5268 ± 0.1780 | 0.3705 ± 0.0059 | 50.6 ± 7.9 | 8.22 ± 0.17 |
| protenix | 0.0893 ± 0.0237 | 0.3952 ± 0.1832 | 0.3109 ± 0.0421 | 48.2 ± 14.6 | 7.67 ± 0.18 |
| openfold | 0.0793 ± 0.0161 | 0.4766 ± 0.1838 | 0.2874 ± 0.0278 | 55.2 ± 11.5 | 7.38 ± 0.17 |
| boltz2 | 0.0782 ± 0.0157 | 0.4001 ± 0.1644 | 0.2841 ± 0.0282 | 51.2 ± 12.3 | 7.32 ± 0.17 |
| chai1 | 0.0474 ± 0.0266 | 0.2745 ± 0.0233 | 0.1158 ± 0.0398 | 63.5 ± 12.3 | 1.65 ± 0.30 |
| omegafold | 0.0422 ± 0.0256 | 0.2981 ± 0.0133 | 0.1016 ± 0.0421 | 68.5 ± 12.3 | 1.40 ± 0.10 |
| esmfold | 0.0229 ± 0.0124 | 0.0893 ± 0.0182 | 0.0547 ± 0.0204 | 54.4 ± 16.5 | 0.76 ± 0.10 |

Three stages are measured: `inference` (all 9 models), `msa_build` (colabfold's shared MMseqs2 search, charged on to its four consumers), and `msa_features` (AF2's jackhmmer/HHblits stage: 20.68 ± 0.40 h and 4.06 ± 0.13 kWh of AF2's 22.42 h and 4.52 kWh). `reps_device_energy_by_stage.csv` carries an `attributed` flag separating what each model actually ran from what it is charged.

**Wall time here is CodeCarbon's own stage timer, independent of the manifest runtime columns**, so the two cross-check each other. With the shared MSA charged on, all five shared-MSA models agree with their manifest totals to within 0.6% (colabfold 8.31 vs 8.36 h; af2_mmseqs2 8.22 vs 8.27; protenix 7.67 vs 7.72; openfold 7.38 vs 7.43; boltz2 7.32 vs 7.38), as do the MSA-free models (chai1 1.65 vs 1.67; omegafold 1.40 vs 1.42; esmfold 0.76 vs 0.78).

**rep1's CPU energy is a different estimate, not a different machine state.** Comparing the `inference` stage alone across reps, rep1's CPU energy is 3–4× lower for most models (boltz2 0.0075 vs 0.0337/0.0339 kWh; esmfold 0.0087 vs 0.0300/0.0302; openfold 0.0081 vs 0.0350/0.0353) at nearly identical wall-clock. Those models ran under CodeCarbon 3.2.7 in rep1 (CPU-load estimate, floor 16.5 W) and 2.2.2 in rep2/rep3 (constant 42.5 W). colabfold's `msa_build` CPU energy is the one figure stable across all three reps (0.0527 / 0.0517 / 0.0550 kWh) because it ran under 3.2.7 in every replicate. None of these CPU figures is measured; see [How energy is measured](#how-energy-is-measured). **Exclude rep1 from energy and CO₂ figures**; its accuracy is unaffected.

### Superseded: single-run results (2026-06-06)

Retained for provenance. This is a **different run**, not a replicate of the set above: `results/2026-06-06-combine-8models`, single run, chai1/boltz2/esmfold executed on CPU, and GDT_TS from the older `internal_iterative_ca` method. Its boltz2 value in particular (0.765) is not reproduced by any of the three GPU replicates (0.8627 ± 0.0018) and should not be quoted alongside them.

| Model | Mean lDDT-Cα | Mean TM-score | Mean GDT_TS (%) | Mean Cα-RMSD (Å) | MSA |
|---|---:|---:|---:|---:|---|
| colabfold | 0.876 | 0.770 | 60.96 | 11.972 | ColabFold/MMseqs2 |
| openfold | 0.875 | 0.771 | 60.84 | 11.734 | ColabFold/MMseqs2 (shared) |
| protenix | 0.871 | 0.744 | 57.50 | 15.361 | ColabFold/MMseqs2 (shared) |
| af2 | 0.868 | 0.761 | 59.15 | 11.379 | Official AF2 DBs |
| esmfold | 0.811 | 0.704 | 52.36 | 15.395 | None (language model) |
| chai1 | 0.798 | 0.695 | 48.79 | 17.648 | None (embedding) |
| omegafold | 0.770 | 0.669 | 47.18 | 17.345 | None (language model) |
| boltz2 | 0.765 | 0.714 | 51.82 | 17.605 | None (explicit no-MSA) |

Scores: `results/2026-06-06-combine-8models/scores/all_targets_model_summary.csv`.

### MSA cross-mode variants (2026-07-09)

A follow-up run flips the MSA mode of four models on the **same 45 targets**, to isolate the effect of the MSA alone. Each variant uses a distinct model label; the eight-model results above are unchanged. Baseline (default-mode) values below are the GPU 8-model set (`results/2026-06-09-combine-8models-gpu`).

- **Source run:** `results/20260709_casp15_casp16_unique_lt1000_msa-variants` (45/45 predicted on GPU and scored, `--match-mode sequence`).
- **Per-model JSON + scores:** `results/20260709_.../{chai1_msa,boltz2_nomsa,colabfold_nomsa,openfold_nomsa}.json` and `results/20260709_.../scores/all_targets_model_summary.csv`.
- For `chai1_msa`, the shared ColabFold/MMseqs2 A3M is converted to Chai-1's `.aligned.pqt` format; the three `*_nomsa` variants take single-sequence input.
- **GDT_TS** is computed with the TMscore binary on the sequence-matched Cα atoms; **CO₂/job** and **Time/job** are CodeCarbon world-average emissions and wall-clock per target. Sequence matching used a mean of **284 aligned Cα** per target (range 70–632), identical across variants.

| Variant | Mode vs default | Mean lDDT-Cα | Mean TM-score | Mean GDT_TS (%) | Mean Cα-RMSD (Å) | CO₂/job (g) | Time/job (s) | Base (lDDT-Cα) |
|---|---|---:|---:|---:|---:|---:|---:|---|
| chai1_msa | +ColabFold MSA (default: none) | 0.562 | 0.533 | 43.89 | 24.996 | 3.29 | 141 | chai1 0.799 |
| boltz2_nomsa | −MSA, single-sequence (default: MSA) | 0.421 | 0.387 | 27.12 | 29.835 | 1.31 | 67 | boltz2 0.864 |
| colabfold_nomsa | −MSA, single-sequence (default: MSA) | 0.307 | 0.290 | 16.89 | 32.431 | 2.07 | 128 | colabfold 0.876 |
| openfold_nomsa | −MSA, single-sequence (default: MSA) | 0.307 | 0.288 | 16.92 | 32.839 | 1.92 | 70 | openfold 0.875 |

`chai1_msa` reuses the shared ColabFold MSA and is not re-charged its MSA-build cost, so its carbon is inference-only; the `*_nomsa` variants build no MSA. Removing the MSA collapses the three MSA-dependent models as expected: ColabFold and OpenFold run AlphaFold2 Evoformer weights and lose almost all accuracy without an alignment (lDDT-Cα ≈ 0.31), and Boltz-2 drops from 0.864 to 0.421. Feeding the ColabFold MSA to Chai-1 is the notable case — it lowers the mean (0.562 vs 0.799 single-sequence) and is strongly bimodal: it improves 10/45 targets (e.g. T1145 +0.32, T1159 +0.30) but degrades 22/45, several to near-unfolded structures (T1185s2 −0.72, T1272s4 −0.67), concentrated on the multi-domain CASP subdomain targets (T1137sX / T1272sX / T1114sX / T1185sX). This is **genuine Chai-1 behavior, not an artifact of our conversion**: re-folding all 45 targets with Chai-1's own online MSA server (properly source-tagged and species-paired) gives mean 0.563 vs our ColabFold-A3M 0.562 (mean |Δ| = 0.005, max 0.025 lDDT-Cα per target), collapsing on the same targets. It is consistent with reported "MSA can hurt AF3-style models" behavior, acknowledged by Chai-1's maintainers ([chai-lab #277](https://github.com/chaidiscovery/chai-lab/discussions/277)) and reported for Boltz ([#627](https://github.com/jwohlwend/boltz/issues/627)) — though those cases concern irrelevant MSAs on designed proteins, whereas here it is natural targets with deep, relevant alignments. The online-MSA folds are a diagnostic only (remote MSA server, so not carbon-valid) and are not part of the benchmark.

## Repository Layout

```
Protein-Folding-Benchmark/
├── scripts/                          # Pipeline scripts (see Reproduction below)
├── runners/                          # Per-model bash wrappers (run_<model>.sh)
├── envs/                             # Conda environment YAML files
├── configs/models.yaml               # Model enable/disable and MSA config
├── data/
│   ├── targets/                      # Target list CSVs (smoke sets, prepared lists)
│   ├── references/                   # mmCIF source files for reference building
│   ├── sequences/                    # Target FASTA inputs
│   └── cache/                        # Cached RCSB mmCIF + CASP manifest downloads
├── results/
│   ├── 2026-06-06-combine-8models/   # Canonical deliverable (see below)
│   ├── 20260601_..._msa-free/        # Source run: chai1, esmfold, omegafold
│   ├── 20260603_..._colabfold/       # Source run: colabfold, boltz2, openfold, protenix
│   └── 20260604_...-af2/             # Source run: af2
├── weights/                          # Model weights (local, ~30 GB, not committed)
├── databases/ -> /data/chen/protein_folding_databases   # Symlink to shared DB storage
├── docs/                             # Scoring metrics, installation notes, handoff docs
└── model-installation/               # Per-model setup notes
```

### Deliverable structure (`results/2026-06-06-combine-8models/`)

```
2026-06-06-combine-8models/
├── predictions/
│   └── <target>/
│       └── <model>/
│           ├── rank_001.pdb           # Top-ranked prediction
│           ├── metadata.json          # Runner metadata
│           ├── carbon/                # CodeCarbon emissions CSV(s) per stage
│           └── af2_stage_metadata.csv # (af2 only) split MSA-feature + inference metadata
├── references/
│   └── <target>.pdb                   # Experimental reference (chain A, residue-range clipped)
├── scores/
│   ├── all_targets_model_summary.csv  # Headline: one row per model, mean scores across 45 targets
│   ├── <target>_scores.csv            # Per-target, per-model individual scores
│   └── <target>_model_summary.{csv,md}
├── metadata/
│   ├── prediction_manifest.csv        # One row per (target, model): paths, timing, carbon, MSA provenance
│   └── scoring_targets.csv            # 45 targets: pdb_id, chain_id, sequence, reference_pdb
├── sequences/
│   └── <target>.fasta
├── <model>.json × 8                   # Per-model JSON: aggregate_summary + per_target array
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
| OpenFold | Ahdritz et al., 2024, *Nat. Methods* | [`10.1038/s41592-024-02272-z`](https://doi.org/10.1038/s41592-024-02272-z) | [`aqlaboratory/openfold`](https://github.com/aqlaboratory/openfold) | 93.2 M (AF2 weights) | Yes — shared ColabFold/MMseqs2 A3M from colabfold run. **Note:** this benchmark uses AlphaFold2 `params_model_1.npz` weights through the OpenFold inference engine (not OpenFold's own retrained weights). |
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

> **To reproduce the current n=3 results on a new machine, use the kit in [`reproduction/`](reproduction/README.md).** It installs the pinned environments, downloads the databases, runs 3 replicates and prints the same tables, along with a PASS/FAIL comparison against these results. It is written to be driven by a Claude agent ([`reproduction/agent_instruction.md`](reproduction/agent_instruction.md)). The steps below document the original single-run pipeline.
>
> The kit can also skip the MSA searches: with `MSA_SOURCE=precomputed` every model runs on the published MSAs (a ~480 MB package, 6.2 GB unpacked, built by `scripts/package_precomputed_msas.py`) instead of the ~4.2 TB databases. Accuracy is reproduced in full and inference cost is measured, while the MSA build runtime, energy and CO₂ reported are the published measurements (ColabFold/MMseqs2 6.55 ± 0.17 h, 574 ± 177 Wh, 273 ± 84 g per replicate; AF2 search 19.81 ± 0.02 h, 3,883 ± 52 Wh, 1,844 ± 25 g per replicate). The runners take this through environment variables: `COLABFOLD_PRECOMPUTED_A3M` / `COLABFOLD_PRECOMPUTED_COST_DIR` for `runners/run_colabfold.sh`, and `AF2_REUSE_FEATURES_COST_FROM` for AF2 feature reuse.

### Prerequisites

- All 8 conda environments installed (see `envs/`).
- Model weights in `weights/` (af2, colabfold, openfold share `colabfold/params/params_model_1.npz`; others have their own).
- Databases in `databases/` (symlink or directory): ColabFold/MMseqs2 databases at `databases/colabfold/`; AlphaFold2 databases at `databases/alphafold/`.
- `USalign` and `TMscore` executables on PATH (for TM-score and GDT_TS scoring).

### Step 1 — Build target manifest

Scrapes CASP15/CASP16 target lists, resolves each target's experimental PDB chain and residue range, and classifies `should_use` ∈ {`Yes`, `Check`, `No`}.

```bash
python scripts/build_casp_target_manifest_prefiltered.py \
  --only-round both \
  --out-dir data \
  --cache-dir data/cache/casp_target_manifest
```

Outputs: `data/casp15_casp16_target_manifest_prefiltered.csv`. The 45-target subset used for colabfold and af2 runs is `data/casp15_casp16_target_manifest_prefiltered_use.csv` (select `should_use=Yes` rows, <1000 residues).

### Step 2 — Run predictions: MSA-free models (chai1, esmfold, omegafold)

```bash
bash scripts/run_casp15_casp16_unique_lt1000_all_default_benchmark-msa-free.sh
```

Produces: `results/<timestamp>_casp15_casp16_unique_lt1000_all_default_msa-free/`. Each target/model subdirectory contains `rank_001.pdb`, `metadata.json`, and `carbon/` emissions CSVs.

### Step 3 — Run predictions: ColabFold-MSA models (colabfold, boltz2, openfold, protenix)

```bash
bash scripts/run_casp15_casp16_unique_lt1000_all_default_benchmark-colabfold.sh
```

Produces: `results/<timestamp>_casp15_casp16_unique_lt1000_all_default_colabfold/`. **Important:** `colabfold` must complete first for each target because `boltz2`, `openfold`, and `protenix` reuse its `.a3m` as a shared MSA. The model order in the script ensures this.

### Step 4 — Run predictions: official AlphaFold2 (af2)

```bash
bash scripts/run_casp15_casp16_unique_lt1000_all_default_benchmark-af2.sh
```

Produces: `results/<timestamp>_casp15_casp16_unique_lt1000_all_default-af2/`. AF2 runs a split pipeline — MSA/feature generation and JAX inference are separate CodeCarbon stages, recorded in `af2_stage_metadata.csv`.

For long runs, use the watchdog to auto-resume if the process dies:

```bash
bash scripts/watch_af2_benchmark_resume.sh \
  --results-dir results/<timestamp>_...-af2 \
  --interval-sec 1800
```

### Step 4b — Optional: official AlphaFold2 on the shared MMseqs2 MSA (af2_mmseqs2)

Needs the colabfold run (Step 3) and the 8-model combine folder (Step 5) of the same replicate.

```bash
bash scripts/run_af2_mmseqs2.sh --rep rep1 \
  --source-run results/<timestamp>_..._colabfold \
  --combine-dir results/<timestamp>_combine-8models-gpu \
  --out-prefix results/<date>_af2_mmseqs2
python scripts/add_af2_mmseqs2_to_combine.py --src results/<timestamp>_combine-8models-gpu \
  --af2-mmseqs2-run results/<date>_af2_mmseqs2_rep1 --features-root results/<date>_af2_mmseqs2_features_rep1 \
  --dest results/<date>_combine-9models-gpu_rep1
python scripts/fix_boltz2_shared_msa_attribution.py --run-dir results/<date>_combine-9models-gpu_rep1 --model af2_mmseqs2
python scripts/score_combined_8models.py --run-dir results/<date>_combine-9models-gpu_rep1 --match-mode sequence
```

The first command builds features from the ColabFold A3M (no templates) and predicts with seed = replicate number. The second copies the 8-model folder (the source is left untouched) and adds `af2_mmseqs2` as a shared-MSA consumer, so its cost is the ColabFold MSA build + AF2 inference.

### Step 5 — Combine into one deliverable folder

Intersects the three source runs to the 45 targets common to all, copies essential outputs (`rank_*.pdb`, `metadata.json`, `carbon/`), and merges manifest rows.

```bash
python scripts/combine_8model_predictions.py \
  --dest results/2026-06-06-combine-8models
```

Source-run → model mapping:

| Source run | Models |
|---|---|
| `..._msa-free/` | chai1, esmfold, omegafold |
| `..._colabfold/` | boltz2, colabfold, openfold, protenix |
| `...-af2/` | af2 |

To update a single model after re-running it:

```bash
python scripts/combine_8model_predictions.py \
  --dest results/2026-06-06-combine-8models \
  --only-targets T1104,T1106s1 --only-models af2
```

### Step 6 — Build experimental reference structures

Extracts per-target reference PDBs from cached mmCIF files using the exact `chain_id`, `residue_start`, and `residue_end` from the prediction manifest (not a generic chain A assumption). Renames the extracted chain to `A`.

```bash
python scripts/build_combined_references.py \
  --run-dir results/2026-06-06-combine-8models \
  --cache-dir data/cache/rcsb
```

Outputs: `results/2026-06-06-combine-8models/references/<target>.pdb` (45 files).

### Step 7 — Score predictions

Runs lDDT-Cα, TM-score (USalign), GDT_TS, and Cα-RMSD for all 45 × 8 = 360 (target, model) pairs. Uses Needleman-Wunsch Cα alignment (`--match-mode sequence`) as the residue correspondence method.

```bash
conda run -n folding-benchmark python scripts/score_combined_8models.py \
  --run-dir results/2026-06-06-combine-8models \
  --match-mode sequence
```

Outputs: `scores/<target>_scores.csv` (per-model structural scores + merged timing/carbon columns), `scores/all_targets_model_summary.csv`, and one `<model>.json` per model.

### Step 8 — Export to carbon4science (optional)

Converts the combined run into the carbon4science.github.io data format:

```bash
conda run -n folding-benchmark python scripts/export_combined_to_carbon4science.py \
  --run-dir results/2026-06-06-combine-8models \
  --out-dir ../carbon4science.github.io/results
```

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
- **GPUs:** 3 × NVIDIA RTX A5000, 24,564 MiB each
- **NVIDIA driver:** 580.159.03
- **CUDA (driver-reported):** 13.0
- **OS/kernel:** Ubuntu Linux, kernel `6.8.0-117-generic`, x86_64

Carbon accounting uses **CodeCarbon** in offline mode with `carbon_intensity_mode=world_average` (475 g CO₂e/kWh, `carbon_country_iso_code=WORLD`) unless otherwise stated.

## Caveats

1. **OpenFold uses AlphaFold2 weights.** Our OpenFold backend loads `alphafold2/params/params_model_1.npz` (MD5 `e2c73bf2…`) through the OpenFold inference engine — the same weights as the `af2` backend. It does *not* use OpenFold's own retrained weights. This is why OpenFold's accuracy and parameter count (93.2 M) track AlphaFold2 closely, and why both share a training-data PDB cutoff of 2018-04-30.

2. **Boltz-2 CASP15 leakage.** Boltz-2's training-data PDB cutoff is 2023-06-01, which postdates CASP15. The 33 CASP15 targets (released 2022–2023) may overlap Boltz-2's training data. Interpret Boltz-2's CASP15 target numbers with that caveat. The 12 CASP16 targets (released 2024) are unaffected.

3. **Training-data cutoffs.** All other models have cutoffs that predate CASP15: af2/colabfold/openfold = 2018-04-30; ESMFold = 2020-05-01; Chai-1 = 2021-01-12; Protenix = 2021-09-30. OmegaFold's cutoff is not documented by the authors.

4. **45-target set.** The 45 scored targets are the intersection of targets successfully predicted across all three source runs. They are defined by `results/2026-06-06-combine-8models/metadata/scoring_targets.csv`, not by a standalone file in `data/targets/`.

5. **GDT_TS caveat.** GDT_TS requires the external `TMscore` binary. Without it the scoring script falls back to an internal Cα-only approximation, which may differ slightly.

6. **Timing and carbon.** For MSA-using models (colabfold, openfold, protenix, af2), total_runtime_sec and total_carbon_emissions_g include both MSA build and inference stages. For the MSA-free models (esmfold, omegafold, boltz2, chai1), only inference is measured.

## Documentation

- `docs/scoring_metrics.md` — full definitions of all score and metadata columns
- `docs/multitarget_benchmark.md` — protocol notes and run history
- `docs/model_installation_status.md` — per-model installation status
- `model-installation/` — per-model setup guides
- `results/2026-06-06-combine-8models/scores/all_targets_model_summary.md` — rendered results table
- Carbon4Science publication: [`carbon4science.github.io/results/`](https://carbon4science.github.io/results/) — per-model JSON + benchmark CSVs exported from this run

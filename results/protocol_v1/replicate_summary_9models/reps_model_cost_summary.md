# Cross-replicate cost summary

Replicates (n=3): rep1, rep2, rep3

- `rep1` -> `/home/chen/projects/Protein-Folding-Benchmark/results/protocol_v1/rep1/03_inference/20261216_202908_combine-9models-gpu_rep1`
- `rep2` -> `/home/chen/projects/Protein-Folding-Benchmark/results/protocol_v1/rep2/03_inference/20261218_235501_combine-9models-gpu_rep2`
- `rep3` -> `/home/chen/projects/Protein-Folding-Benchmark/results/protocol_v1/rep3/03_inference/20261220_192817_combine-9models-gpu_rep3`

All mean ± std below are **across replicates**, not across targets.

**Protocol v1: CodeCarbon 3.2.3 in every environment, `tracking_mode=process`, `country_iso_code=KOR`, Intel RAPL readable.** CPU energy is the RAPL package counter (measured; whole package, RAPL cannot be split by process). GPU energy is NVML for the benchmark GPU only. RAM energy is CodeCarbon's estimate from the resident memory of the tracked process tree. CO2 columns use Korea's grid as recorded by CodeCarbon; the GPU-only CO2 column uses the world average (475 g/kWh). Where --cpu-corrections is given, whole RAPL counter ranges that CodeCarbon added by mistake (a thread-safety glitch seen in the AF2 environment) have been removed, as listed in each round's summary/rapl_corrections.csv.

## Per-model cost

Per-model cost is *attributed* cost: correct for comparing models to each other, but **not additive across models**, because the shared ColabFold/MMseqs2 MSA is built once and re-charged to every model that reuses it. For a whole-benchmark figure use `benchmark_incremental_*` in the next section.

| model | n_reps | msa_role | total runtime (h) | inference runtime (h) | energy (kWh) | CO2 (g, KOR) | runtime CV |
| --- | --- | --- | --- | --- | --- | --- | --- |
| af2 | 3 | builder | 22.21 ± 0.04 | 1.78 ± 0.00 | 2.7728 ± 0.0034 | 1193.9 ± 1.5 | 0.0019 |
| af2_mmseqs2 | 3 | reuser | 12.14 ± 0.05 | 1.78 ± 0.00 | 1.4136 ± 0.0089 | 608.7 ± 3.9 | 0.0041 |
| colabfold | 3 | builder | 12.08 ± 0.05 | 1.71 ± 0.00 | 1.3603 ± 0.0093 | 585.7 ± 4.0 | 0.0040 |
| protenix | 3 | reuser | 11.46 ± 0.05 | 1.09 ± 0.00 | 1.2318 ± 0.0091 | 530.4 ± 3.9 | 0.0044 |
| openfold | 3 | reuser | 11.23 ± 0.05 | 0.86 ± 0.00 | 1.3183 ± 0.0083 | 567.6 ± 3.6 | 0.0047 |
| boltz2 | 3 | reuser | 11.13 ± 0.05 | 0.76 ± 0.00 | 1.2365 ± 0.0090 | 532.4 ± 3.9 | 0.0045 |
| chai1 | 3 | none | 1.49 ± 0.00 | 1.49 ± 0.00 | 0.3301 ± 0.0002 | 142.1 ± 0.1 | 0.0011 |
| omegafold | 3 | none | 1.35 ± 0.00 | 1.35 ± 0.00 | 0.3576 ± 0.0002 | 154.0 ± 0.1 | 0.0020 |
| esmfold | 3 | none | 0.74 ± 0.00 | 0.74 ± 0.00 | 0.1266 ± 0.0004 | 54.5 ± 0.2 | 0.0045 |

## Whole-benchmark cost per replicate (shared MSA counted once)

| rep | inference (h) | MSA dedup (h) | incremental total (h) | naive sum (h) | overcount (h) | CO2 incremental (g) |
| --- | --- | --- | --- | --- | --- | --- |
| rep1 | 11.532 | 30.780 | 42.312 | 83.897 | 41.586 | 2477.0 |
| rep2 | 11.546 | 30.838 | 42.385 | 83.985 | 41.600 | 2481.1 |
| rep3 | 11.559 | 30.773 | 42.332 | 83.570 | 41.238 | 2482.0 |

## Energy by device (CPU / GPU / RAM)

From the per-(target, model, stage) CodeCarbon CSVs -- the only device-resolved measurement in the pipeline, since the prediction manifest records no device. This splits **energy, not wall time**: a stage occupies wall-clock while both CPU and GPU are partly busy, so there is no meaningful per-device wall time.

| model | n_reps | GPU (kWh, NVML) | GPU CO2 (g, world 475) | CPU (kWh, RAPL) | RAM (kWh, process estimate) | CodeCarbon total (kWh) | GPU share (%) | stage wall time (h) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| af2 | 3 | 0.5630 ± 0.0017 | 267.4 ± 0.8 | 1.8319 ± 0.0035 | 0.3779 ± 0.0086 | 2.7728 ± 0.0034 | 20.3 ± 0.1 | 22.17 ± 0.04 |
| af2_mmseqs2 | 3 | 0.4394 ± 0.0005 | 208.7 ± 0.2 | 0.6334 ± 0.0105 | 0.3409 ± 0.0023 | 1.4136 ± 0.0089 | 31.1 ± 0.2 | 12.09 ± 0.05 |
| openfold | 3 | 0.4091 ± 0.0006 | 194.3 ± 0.3 | 0.5771 ± 0.0103 | 0.3322 ± 0.0023 | 1.3183 ± 0.0083 | 31.0 ± 0.2 | 11.18 ± 0.05 |
| colabfold | 3 | 0.3826 ± 0.0007 | 181.7 ± 0.3 | 0.6377 ± 0.0107 | 0.3400 ± 0.0023 | 1.3603 ± 0.0093 | 28.1 ± 0.2 | 12.03 ± 0.05 |
| boltz2 | 3 | 0.3423 ± 0.0005 | 162.6 ± 0.3 | 0.5631 ± 0.0104 | 0.3312 ± 0.0023 | 1.2365 ± 0.0090 | 27.7 ± 0.2 | 11.08 ± 0.05 |
| protenix | 3 | 0.3134 ± 0.0007 | 148.9 ± 0.3 | 0.5841 ± 0.0105 | 0.3344 ± 0.0023 | 1.2318 ± 0.0091 | 25.4 ± 0.2 | 11.41 ± 0.05 |
| omegafold | 3 | 0.2620 ± 0.0000 | 124.5 ± 0.0 | 0.0827 ± 0.0002 | 0.0129 ± 0.0000 | 0.3576 ± 0.0002 | 73.3 ± 0.0 | 1.33 ± 0.00 |
| chai1 | 3 | 0.2263 ± 0.0000 | 107.5 ± 0.0 | 0.0896 ± 0.0001 | 0.0143 ± 0.0000 | 0.3301 ± 0.0002 | 68.5 ± 0.0 | 1.47 ± 0.00 |
| esmfold | 3 | 0.0621 ± 0.0001 | 29.5 ± 0.1 | 0.0568 ± 0.0002 | 0.0077 ± 0.0001 | 0.1266 ± 0.0004 | 49.0 ± 0.1 | 0.72 ± 0.00 |

Stages present: inference, msa_build, msa_features. Per-stage and per-replicate breakdowns are in reps_device_energy_by_stage.csv and reps_device_energy_per_rep.csv.

## Accuracy consistency across replicates

Tolerance on lDDT-Ca: 0.001. Fixed-seed GPU nondeterminism alone moves lDDT by ~1e-4.

- **af2**: OK, max deviation 0.154464 (exempt: nondeterministic by design)
- **af2_mmseqs2**: OK, max deviation 0.101346 (exempt: nondeterministic by design)
- **boltz2**: OK, max deviation 0.091926 (exempt: nondeterministic by design)
- **chai1**: OK, max deviation 0.175768 (exempt: nondeterministic by design)
- **colabfold**: OK, max deviation 0.006595 (exempt: nondeterministic by design)
- **esmfold**: OK, max deviation 0.000000
- **omegafold**: OK, max deviation 0.000000
- **openfold**: OK, max deviation 0.135286 (exempt: nondeterministic by design)
- **protenix**: OK, max deviation 0.044558 (exempt: nondeterministic by design)

## MSA attribution drift

None: every model is charged the shared MSA consistently across reps.

## Dropped (target, model) pairs

None: every pair succeeded in every replicate.

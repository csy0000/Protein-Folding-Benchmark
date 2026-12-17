# Cross-replicate cost summary

Replicates (n=1): rep1

- `rep1` -> `/home/chen/projects/Protein-Folding-Benchmark/results/protocol_v1/rep1/03_inference/20261216_202908_combine-9models-gpu_rep1`

All mean ± std below are **across replicates**, not across targets.

**Protocol v1: CodeCarbon 3.2.3 in every environment, `tracking_mode=process`, `country_iso_code=KOR`, Intel RAPL readable.** CPU energy is the RAPL package counter (measured; whole package, RAPL cannot be split by process). GPU energy is NVML for the benchmark GPU only. RAM energy is CodeCarbon's estimate from the resident memory of the tracked process tree. CO2 columns use Korea's grid as recorded by CodeCarbon; the GPU-only CO2 column uses the world average (475 g/kWh). Where --cpu-corrections is given, whole RAPL counter ranges that CodeCarbon added by mistake (a thread-safety glitch seen in the AF2 environment) have been removed, as listed in each round's summary/rapl_corrections.csv.

## Per-model cost

Per-model cost is *attributed* cost: correct for comparing models to each other, but **not additive across models**, because the shared ColabFold/MMseqs2 MSA is built once and re-charged to every model that reuses it. For a whole-benchmark figure use `benchmark_incremental_*` in the next section.

| model | n_reps | msa_role | total runtime (h) | inference runtime (h) | energy (kWh) | CO2 (g, KOR) | runtime CV |
| --- | --- | --- | --- | --- | --- | --- | --- |
| af2 | 1 | builder | 22.13 | 1.74 | 2.7993 | 1205.3 |  |
| af2_mmseqs2 | 1 | reuser | 12.14 | 1.75 | 1.4266 | 614.3 |  |
| colabfold | 1 | builder | 12.10 | 1.71 | 1.3496 | 581.1 |  |
| protenix | 1 | reuser | 11.48 | 1.09 | 1.2213 | 525.9 |  |
| openfold | 1 | reuser | 11.22 | 0.82 | 1.3007 | 560.1 |  |
| boltz2 | 1 | reuser | 11.15 | 0.76 | 1.2262 | 528.0 |  |
| chai1 | 1 | none | 1.49 | 1.49 | 0.3300 | 142.1 |  |
| omegafold | 1 | none | 1.35 | 1.35 | 0.3573 | 153.9 |  |
| esmfold | 1 | none | 0.73 | 0.73 | 0.1262 | 54.3 |  |

## Whole-benchmark cost per replicate (shared MSA counted once)

| rep | inference (h) | MSA dedup (h) | incremental total (h) | naive sum (h) | overcount (h) | CO2 incremental (g) |
| --- | --- | --- | --- | --- | --- | --- |
| rep1 | 11.429 | 30.780 | 42.209 | 83.795 | 41.586 | 2493.3 |

## Energy by device (CPU / GPU / RAM)

From the per-(target, model, stage) CodeCarbon CSVs -- the only device-resolved measurement in the pipeline, since the prediction manifest records no device. This splits **energy, not wall time**: a stage occupies wall-clock while both CPU and GPU are partly busy, so there is no meaningful per-device wall time.

| model | n_reps | GPU (kWh, NVML) | GPU CO2 (g, world 475) | CPU (kWh, RAPL) | RAM (kWh, process estimate) | CodeCarbon total (kWh) | GPU share (%) | stage wall time (h) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| af2 | 1 | 0.5581 | 265.1 | 1.8259 | 0.4154 | 2.7993 | 19.9 | 22.09 |
| af2_mmseqs2 | 1 | 0.4359 | 207.1 | 0.6203 | 0.3704 | 1.4266 | 30.6 | 12.09 |
| openfold | 1 | 0.4079 | 193.8 | 0.5594 | 0.3334 | 1.3007 | 31.4 | 11.17 |
| colabfold | 1 | 0.3822 | 181.5 | 0.6259 | 0.3415 | 1.3496 | 28.3 | 12.05 |
| boltz2 | 1 | 0.3420 | 162.4 | 0.5515 | 0.3327 | 1.2262 | 27.9 | 11.10 |
| protenix | 1 | 0.3130 | 148.7 | 0.5724 | 0.3359 | 1.2213 | 25.6 | 11.43 |
| omegafold | 1 | 0.2620 | 124.5 | 0.0824 | 0.0129 | 0.3573 | 73.3 | 1.33 |
| chai1 | 1 | 0.2263 | 107.5 | 0.0895 | 0.0143 | 0.3300 | 68.6 | 1.47 |
| esmfold | 1 | 0.0619 | 29.4 | 0.0566 | 0.0077 | 0.1262 | 49.0 | 0.71 |

Stages present: inference, msa_build, msa_features. Per-stage and per-replicate breakdowns are in reps_device_energy_by_stage.csv and reps_device_energy_per_rep.csv.

## Accuracy consistency across replicates

Tolerance on lDDT-Ca: 0.001. Fixed-seed GPU nondeterminism alone moves lDDT by ~1e-4.

- **af2**: OK, max deviation 0.000000 (exempt: nondeterministic by design)
- **af2_mmseqs2**: OK, max deviation 0.000000 (exempt: nondeterministic by design)
- **boltz2**: OK, max deviation 0.000000
- **chai1**: OK, max deviation 0.000000
- **colabfold**: OK, max deviation 0.000000
- **esmfold**: OK, max deviation 0.000000
- **omegafold**: OK, max deviation 0.000000
- **openfold**: OK, max deviation 0.000000
- **protenix**: OK, max deviation 0.000000

## MSA attribution drift

None: every model is charged the shared MSA consistently across reps.

## Dropped (target, model) pairs

None: every pair succeeded in every replicate.

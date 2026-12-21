# Benchmark results

Replicates:

- `rep1` → `results/protocol_v1/rep1/03_inference/20261216_202908_combine-9models-gpu_rep1`
- `rep2` → `results/protocol_v1/rep2/03_inference/20261218_235501_combine-9models-gpu_rep2`
- `rep3` → `results/protocol_v1/rep3/03_inference/20261220_192817_combine-9models-gpu_rep3`

## Accuracy (n=3)

Mean ± sample std **across replicates**; each replicate value is the mean over the 45 targets.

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

## Cost per model (attributed)

Hours and grams CO₂e summed over the 45 targets, mean ± std across replicates. The shared ColabFold MSA is charged to every model that consumes it, so these rows compare models but are **not additive**. A model whose MSA was built in some replicates and reused in others (af2) is shown split by stage instead of averaged.

| Model | Total runtime (h) | Inference runtime (h) | MSA build (h) | Total CO₂ (g) | Inference CO₂ (g) |
|---|---:|---:|---:|---:|---:|
| colabfold | 12.08 ± 0.05 | 1.71 ± 0.00 | 10.37 ± 0.05 | 586 ± 4 | 113 ± 0 |
| af2_mmseqs2 | 12.14 ± 0.05 | 1.78 ± 0.00 | 10.37 ± 0.05 | 609 ± 4 | 136 ± 0 |
| openfold | 11.23 ± 0.05 | 0.86 ± 0.00 | 10.37 ± 0.05 | 568 ± 4 | 95 ± 0 |
| protenix | 11.46 ± 0.05 | 1.09 ± 0.00 | 10.37 ± 0.05 | 530 ± 4 | 58 ± 0 |
| af2 | 22.21 ± 0.04 | 1.78 ± 0.00 | 20.43 ± 0.04 | 1194 ± 1 | 137 ± 0 |
| boltz2 | 11.13 ± 0.05 | 0.76 ± 0.00 | 10.37 ± 0.05 | 532 ± 4 | 60 ± 0 |
| esmfold | 0.74 ± 0.00 | 0.74 ± 0.00 | — | 55 ± 0 | 55 ± 0 |
| chai1 | 1.49 ± 0.00 | 1.49 ± 0.00 | — | 142 ± 0 | 142 ± 0 |
| omegafold | 1.35 ± 0.00 | 1.35 ± 0.00 | — | 154 ± 0 | 154 ± 0 |

### Whole benchmark per replicate (shared MSA counted once)

| Replicate | Inference (h) | MSA, deduplicated (h) | Incremental total (h) | Incremental CO₂ (g) |
|---|---:|---:|---:|---:|
| rep1 | 11.53 | 30.78 | 42.31 | 2477 |
| rep2 | 11.55 | 30.84 | 42.38 | 2481 |
| rep3 | 11.56 | 30.77 | 42.33 | 2482 |

## MSA build vs inference (CodeCarbon stages, as actually run)

One row per (model, stage) that the model itself executed; re-charged shared-MSA copies are excluded. Wall time is CodeCarbon's stage timer summed over 45 targets.

| Model | Stage | Wall time (h) | Energy (kWh) | CPU (kWh) | GPU (kWh) | RAM (kWh) | n reps |
|---|---|---:|---:|---:|---:|---:|---:|
| colabfold | msa_build | 10.34 ± 0.05 | 1.0970 ± 0.0089 | 0.5166 ± 0.0104 | 0.2563 ± 0.0006 | 0.3240 ± 0.0023 | 3 |
| colabfold | inference | 1.69 ± 0.00 | 0.2633 ± 0.0004 | 0.1211 ± 0.0004 | 0.1262 ± 0.0001 | 0.0160 ± 0.0000 | 3 |
| af2_mmseqs2 | inference | 1.76 ± 0.00 | 0.3167 ± 0.0001 | 0.1167 ± 0.0002 | 0.1830 ± 0.0002 | 0.0169 ± 0.0000 | 3 |
| openfold | inference | 0.84 ± 0.00 | 0.2214 ± 0.0006 | 0.0604 ± 0.0001 | 0.1528 ± 0.0005 | 0.0082 ± 0.0000 | 3 |
| protenix | inference | 1.07 ± 0.00 | 0.1349 ± 0.0002 | 0.0674 ± 0.0001 | 0.0571 ± 0.0001 | 0.0104 ± 0.0000 | 3 |
| af2 | msa_features | 20.41 ± 0.04 | 2.4549 ± 0.0038 | 1.7145 ± 0.0033 | 0.3794 ± 0.0016 | 0.3609 ± 0.0086 | 3 |
| af2 | inference | 1.76 ± 0.00 | 0.3179 ± 0.0003 | 0.1174 ± 0.0001 | 0.1836 ± 0.0002 | 0.0170 ± 0.0000 | 3 |
| boltz2 | inference | 0.74 ± 0.00 | 0.1395 ± 0.0002 | 0.0464 ± 0.0001 | 0.0859 ± 0.0001 | 0.0072 ± 0.0000 | 3 |
| esmfold | inference | 0.72 ± 0.00 | 0.1266 ± 0.0004 | 0.0568 ± 0.0002 | 0.0621 ± 0.0001 | 0.0077 ± 0.0001 | 3 |
| chai1 | inference | 1.47 ± 0.00 | 0.3301 ± 0.0002 | 0.0896 ± 0.0001 | 0.2263 ± 0.0000 | 0.0143 ± 0.0000 | 3 |
| omegafold | inference | 1.33 ± 0.00 | 0.3576 ± 0.0002 | 0.0827 ± 0.0002 | 0.2620 ± 0.0000 | 0.0129 ± 0.0000 | 3 |


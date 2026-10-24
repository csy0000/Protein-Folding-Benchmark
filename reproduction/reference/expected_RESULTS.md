# Benchmark results

Replicates:

- `rep1` → `results/20261024_combine-9models-gpu_rep1`
- `rep2` → `results/20261024_combine-9models-gpu_rep2`
- `rep3` → `results/20261024_combine-9models-gpu_rep3`

## Accuracy (n=3)

Mean ± sample std **across replicates**; each replicate value is the mean over the 45 targets.

| Model | Mean lDDT-Cα | Mean TM-score | Mean GDT_TS (%) | Mean Cα-RMSD (Å) | MSA |
|---|---:|---:|---:|---:|---|
| colabfold | 0.8760 ± 0.0002 | 0.7698 ± 0.0007 | 70.87 ± 0.03 | 11.964 ± 0.023 | ColabFold/MMseqs2 |
| openfold | 0.8753 ± 0.0018 | 0.7698 ± 0.0033 | 71.22 ± 0.33 | 11.695 ± 0.033 | ColabFold/MMseqs2 (shared) |
| af2_mmseqs2 | 0.8752 ± 0.0014 | 0.7687 ± 0.0022 | 71.23 ± 0.37 | 11.794 ± 0.105 | ColabFold/MMseqs2 (shared), no templates |
| protenix | 0.8709 ± 0.0008 | 0.7444 ± 0.0006 | 69.45 ± 0.09 | 15.361 ± 0.001 | ColabFold/MMseqs2 (shared) |
| af2 | 0.8673 ± 0.0034 | 0.7626 ± 0.0026 | 70.15 ± 0.12 | 11.138 ± 0.244 | Official AF2 DBs |
| boltz2 | 0.8627 ± 0.0018 | 0.7321 ± 0.0026 | 68.39 ± 0.13 | 17.579 ± 0.151 | ColabFold/MMseqs2 (shared) |
| esmfold | 0.8101 ± 0.0000 | 0.7042 ± 0.0000 | 64.08 ± 0.00 | 15.397 ± 0.000 | None (language model) |
| chai1 | 0.7977 ± 0.0009 | 0.6928 ± 0.0025 | 62.12 ± 0.13 | 17.479 ± 0.679 | None (embedding) |
| omegafold | 0.7697 ± 0.0000 | 0.6690 ± 0.0000 | 59.19 ± 0.00 | 17.345 ± 0.000 | None (language model) |

## Cost per model (attributed)

Hours and grams CO₂e summed over the 45 targets, mean ± std across replicates. The shared ColabFold MSA is charged to every model that consumes it, so these rows compare models but are **not additive**. A model whose MSA was built in some replicates and reused in others (af2) is shown split by stage instead of averaged.

| Model | Total runtime (h) | Inference runtime (h) | MSA build (h) | Total CO₂ (g) | Inference CO₂ (g) |
|---|---:|---:|---:|---:|---:|
| colabfold | 8.36 ± 0.18 | 1.81 ± 0.04 | 6.55 ± 0.17 | 393 ± 112 | 120 ± 28 |
| openfold | 7.43 ± 0.17 | 0.88 ± 0.06 | 6.55 ± 0.17 | 401 ± 67 | 128 ± 17 |
| protenix | 7.72 ± 0.19 | 1.17 ± 0.03 | 6.55 ± 0.17 | 378 ± 57 | 105 ± 28 |
| af2 | MSA 19.83 (n=1) + inference 1.75 ± 0.04 | 1.75 ± 0.04 | 19.83 (n=1) | MSA 1873 (n=1) + inference 217 ± 13 | 217 ± 13 |
| boltz2 | 7.38 ± 0.17 | 0.82 ± 0.01 | 6.55 ± 0.17 | 362 ± 58 | 89 ± 26 |
| esmfold | 0.78 ± 0.10 | 0.78 ± 0.10 | — | 79 ± 7 | 79 ± 7 |
| chai1 | 1.67 ± 0.30 | 1.67 ± 0.30 | — | 208 ± 20 | 208 ± 20 |
| omegafold | 1.42 ± 0.10 | 1.42 ± 0.10 | — | 210 ± 26 | 210 ± 26 |
| af2_mmseqs2 | 8.27 ± 0.17 | 1.72 ± 0.00 | 6.55 ± 0.17 | 486 ± 84 | 213 ± 0 |

### Whole benchmark per replicate (shared MSA counted once)

| Replicate | Inference (h) | MSA, deduplicated (h) | Incremental total (h) | Incremental CO₂ (g) |
|---|---:|---:|---:|---:|
| rep1 | 12.75 | 26.34 | 39.09 | 3514 |
| rep2 | 11.64 | 6.41 | 18.05 | 1617 |
| rep3 | 11.69 | 6.74 | 18.43 | 1669 |

## MSA build vs inference (CodeCarbon stages, as actually run)

One row per (model, stage) that the model itself executed; re-charged shared-MSA copies are excluded. Wall time is CodeCarbon's stage timer summed over 45 targets.

| Model | Stage | Wall time (h) | Energy (kWh) | CPU (kWh) | GPU (kWh) | RAM (kWh) | n reps |
|---|---|---:|---:|---:|---:|---:|---:|
| colabfold | msa_build | 6.52 ± 0.17 | 0.5744 ± 0.1766 | 0.0531 ± 0.0017 | 0.2966 ± 0.1778 | 0.2247 ± 0.0059 | 3 |
| colabfold | inference | 1.79 ± 0.04 | 0.2522 ± 0.0600 | 0.0293 ± 0.0006 | 0.1605 ± 0.0578 | 0.0625 ± 0.0017 | 3 |
| openfold | inference | 0.86 ± 0.06 | 0.2689 ± 0.0363 | 0.0262 ± 0.0156 | 0.1800 ± 0.0082 | 0.0628 ± 0.0260 | 3 |
| protenix | inference | 1.15 ± 0.03 | 0.2210 ± 0.0596 | 0.0362 ± 0.0232 | 0.0986 ± 0.0106 | 0.0862 ± 0.0405 | 3 |
| af2 | msa_features | 21.15 (n=1) | 4.2075 (n=1) | 0.8987 (n=1) | 1.3230 (n=1) | 1.9858 (n=1) | 1 |
| af2 | inference | 1.73 ± 0.04 | 0.4577 ± 0.0280 | 0.0736 ± 0.0015 | 0.2345 ± 0.0230 | 0.1496 ± 0.0050 | 3 |
| boltz2 | inference | 0.80 ± 0.01 | 0.1879 ± 0.0556 | 0.0250 ± 0.0152 | 0.1035 ± 0.0149 | 0.0594 ± 0.0265 | 3 |
| esmfold | inference | 0.76 ± 0.10 | 0.1669 ± 0.0146 | 0.0229 ± 0.0124 | 0.0893 ± 0.0182 | 0.0547 ± 0.0204 | 3 |
| chai1 | inference | 1.65 ± 0.30 | 0.4376 ± 0.0431 | 0.0474 ± 0.0266 | 0.2745 ± 0.0233 | 0.1158 ± 0.0398 | 3 |
| omegafold | inference | 1.40 ± 0.10 | 0.4419 ± 0.0544 | 0.0422 ± 0.0256 | 0.2981 ± 0.0133 | 0.1016 ± 0.0421 | 3 |
| af2_mmseqs2 | inference | 1.70 ± 0.00 | 0.4484 ± 0.0008 | 0.0723 ± 0.0001 | 0.2302 ± 0.0003 | 0.1458 ± 0.0004 | 3 |


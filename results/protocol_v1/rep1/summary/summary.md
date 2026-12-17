# Protocol round rep1

CodeCarbon stages: 495. Provenance (version, tracking mode, country -> stages):

- 3.2.3, process, KOR: 495

## Steps

| step | model | stages | wall (h) | CPU (kWh) | GPU (kWh) | RAM (kWh) | energy (kWh) | CO2 KOR (g) | CO2 world (g) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 1_msa_mmseqs2 | shared_mmseqs2 | 45 | 10.40 | 0.505 | 0.256 | 0.326 | 1.087 | 467.9 | 516.2 |
| 2_msa_af2 | af2 | 45 | 20.47 | 1.856 | 0.378 | 0.371 | 2.605 | 1121.5 | 1237.3 |
| 3_inference | af2 | 45 | 1.73 | 0.479 | 0.180 | 0.045 | 0.704 | 303.2 | 334.5 |
| 3_inference | af2_mmseqs2 | 45 | 1.73 | 0.188 | 0.180 | 0.045 | 0.413 | 177.7 | 196.1 |
| 3_inference | boltz2 | 45 | 0.74 | 0.046 | 0.086 | 0.007 | 0.140 | 60.1 | 66.3 |
| 3_inference | chai1 | 45 | 1.47 | 0.089 | 0.226 | 0.014 | 0.330 | 142.1 | 156.8 |
| 3_inference | colabfold | 45 | 1.69 | 0.121 | 0.126 | 0.016 | 0.263 | 113.2 | 124.9 |
| 3_inference | esmfold | 45 | 0.71 | 0.057 | 0.062 | 0.008 | 0.126 | 54.3 | 59.9 |
| 3_inference | omegafold | 45 | 1.33 | 0.082 | 0.262 | 0.013 | 0.357 | 153.9 | 169.7 |
| 3_inference | openfold | 45 | 0.80 | 0.054 | 0.152 | 0.008 | 0.214 | 92.2 | 101.7 |
| 3_inference | protenix | 45 | 1.07 | 0.067 | 0.057 | 0.010 | 0.135 | 58.0 | 64.0 |

Wall time: steps 1-2 from the step's own clock, step 3 from CodeCarbon's stage timer.

## Per-model cost (inference + consumed MSA; not additive across models)

| model | MSA | inference (h) | total (h) | energy (kWh) | CO2 KOR (g) | CO2 world (g) |
|---|---|---:|---:|---:|---:|---:|
| af2 | step2 AF2 | 1.73 | 22.09 | 3.309 | 1424.8 | 1571.8 |
| af2_mmseqs2 | step1 MMseqs2 | 1.73 | 12.09 | 1.499 | 645.6 | 712.2 |
| colabfold | step1 MMseqs2 | 1.69 | 12.05 | 1.350 | 581.1 | 641.1 |
| openfold | step1 MMseqs2 | 0.80 | 11.17 | 1.301 | 560.1 | 617.8 |
| boltz2 | step1 MMseqs2 | 0.74 | 11.10 | 1.226 | 528.0 | 582.4 |
| protenix | step1 MMseqs2 | 1.07 | 11.43 | 1.221 | 525.9 | 580.1 |
| chai1 | none | 1.47 | 1.47 | 0.330 | 142.1 | 156.8 |
| omegafold | none | 1.33 | 1.33 | 0.357 | 153.9 | 169.7 |
| esmfold | none | 0.71 | 0.71 | 0.126 | 54.3 | 59.9 |

# Protocol round rep2

CodeCarbon stages: 495. Provenance (version, tracking mode, country -> stages):

- 3.2.3, process, KOR: 495

RAPL glitch corrections (whole counter ranges removed, see rapl_corrections.csv): 0 stage(s), 0.0000 kWh.

## Steps

| step | model | stages | wall (h) | CPU (kWh) | GPU (kWh) | RAM (kWh) | energy (kWh) | CO2 KOR (g) | CO2 world (g) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 1_msa_mmseqs2 | shared_mmseqs2 | 45 | 10.40 | 0.520 | 0.257 | 0.325 | 1.102 | 474.4 | 523.4 |
| 2_msa_af2 | af2 | 45 | 20.45 | 1.717 | 0.381 | 0.356 | 2.453 | 1056.2 | 1165.2 |
| 3_inference | af2 | 45 | 1.76 | 0.117 | 0.184 | 0.017 | 0.318 | 136.9 | 151.1 |
| 3_inference | af2_mmseqs2 | 45 | 1.76 | 0.117 | 0.183 | 0.017 | 0.317 | 136.3 | 150.4 |
| 3_inference | boltz2 | 45 | 0.74 | 0.046 | 0.086 | 0.007 | 0.139 | 60.0 | 66.2 |
| 3_inference | chai1 | 45 | 1.47 | 0.089 | 0.226 | 0.014 | 0.330 | 142.1 | 156.7 |
| 3_inference | colabfold | 45 | 1.69 | 0.121 | 0.126 | 0.016 | 0.263 | 113.4 | 125.1 |
| 3_inference | esmfold | 45 | 0.72 | 0.057 | 0.062 | 0.008 | 0.127 | 54.6 | 60.2 |
| 3_inference | omegafold | 45 | 1.33 | 0.083 | 0.262 | 0.013 | 0.358 | 154.0 | 169.9 |
| 3_inference | openfold | 45 | 0.84 | 0.060 | 0.152 | 0.008 | 0.221 | 95.1 | 104.9 |
| 3_inference | protenix | 45 | 1.07 | 0.067 | 0.057 | 0.010 | 0.135 | 58.1 | 64.1 |

Wall time: steps 1-2 from the step's own clock, step 3 from CodeCarbon's stage timer. Energy and CO2 are after the RAPL glitch correction.

## Per-model cost (inference + consumed MSA; not additive across models)

| model | MSA | inference (h) | total (h) | energy (kWh) | CO2 KOR (g) | CO2 world (g) |
|---|---|---:|---:|---:|---:|---:|
| af2 | step2 AF2 | 1.76 | 22.18 | 2.771 | 1193.1 | 1316.3 |
| af2_mmseqs2 | step1 MMseqs2 | 1.76 | 12.13 | 1.418 | 610.7 | 673.7 |
| colabfold | step1 MMseqs2 | 1.69 | 12.06 | 1.365 | 587.8 | 648.4 |
| openfold | step1 MMseqs2 | 0.84 | 11.21 | 1.323 | 569.5 | 628.3 |
| boltz2 | step1 MMseqs2 | 0.74 | 11.11 | 1.241 | 534.4 | 589.5 |
| protenix | step1 MMseqs2 | 1.07 | 11.44 | 1.237 | 532.5 | 587.5 |
| chai1 | none | 1.47 | 1.47 | 0.330 | 142.1 | 156.7 |
| omegafold | none | 1.33 | 1.33 | 0.358 | 154.0 | 169.9 |
| esmfold | none | 0.72 | 0.72 | 0.127 | 54.6 | 60.2 |

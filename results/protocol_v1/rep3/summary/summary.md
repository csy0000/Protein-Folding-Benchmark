# Protocol round rep3

CodeCarbon stages: 495. Provenance (version, tracking mode, country -> stages):

- 3.2.3, process, KOR: 495

RAPL glitch corrections (whole counter ranges removed, see rapl_corrections.csv): 0 stage(s), 0.0000 kWh.

## Steps

| step | model | stages | wall (h) | CPU (kWh) | GPU (kWh) | RAM (kWh) | energy (kWh) | CO2 KOR (g) | CO2 world (g) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 1_msa_mmseqs2 | shared_mmseqs2 | 45 | 10.31 | 0.525 | 0.256 | 0.321 | 1.102 | 474.7 | 523.6 |
| 2_msa_af2 | af2 | 45 | 20.48 | 1.716 | 0.380 | 0.356 | 2.452 | 1055.9 | 1164.9 |
| 3_inference | af2 | 45 | 1.76 | 0.117 | 0.184 | 0.017 | 0.318 | 137.0 | 151.1 |
| 3_inference | af2_mmseqs2 | 45 | 1.76 | 0.117 | 0.183 | 0.017 | 0.317 | 136.4 | 150.5 |
| 3_inference | boltz2 | 45 | 0.74 | 0.047 | 0.086 | 0.007 | 0.140 | 60.2 | 66.4 |
| 3_inference | chai1 | 45 | 1.47 | 0.090 | 0.226 | 0.014 | 0.330 | 142.2 | 156.9 |
| 3_inference | colabfold | 45 | 1.69 | 0.122 | 0.126 | 0.016 | 0.264 | 113.6 | 125.3 |
| 3_inference | esmfold | 45 | 0.72 | 0.057 | 0.062 | 0.008 | 0.127 | 54.7 | 60.3 |
| 3_inference | omegafold | 45 | 1.33 | 0.083 | 0.262 | 0.013 | 0.358 | 154.0 | 169.9 |
| 3_inference | openfold | 45 | 0.84 | 0.060 | 0.153 | 0.008 | 0.221 | 95.2 | 105.0 |
| 3_inference | protenix | 45 | 1.07 | 0.068 | 0.057 | 0.010 | 0.135 | 58.1 | 64.1 |

Wall time: steps 1-2 from the step's own clock, step 3 from CodeCarbon's stage timer. Energy and CO2 are after the RAPL glitch correction.

## Per-model cost (inference + consumed MSA; not additive across models)

| model | MSA | inference (h) | total (h) | energy (kWh) | CO2 KOR (g) | CO2 world (g) |
|---|---|---:|---:|---:|---:|---:|
| af2 | step2 AF2 | 1.76 | 22.21 | 2.771 | 1192.9 | 1316.0 |
| af2_mmseqs2 | step1 MMseqs2 | 1.76 | 12.04 | 1.419 | 611.0 | 674.1 |
| colabfold | step1 MMseqs2 | 1.69 | 11.97 | 1.366 | 588.2 | 648.9 |
| openfold | step1 MMseqs2 | 0.84 | 11.12 | 1.324 | 569.9 | 628.7 |
| boltz2 | step1 MMseqs2 | 0.74 | 11.02 | 1.242 | 534.8 | 590.0 |
| protenix | step1 MMseqs2 | 1.07 | 11.35 | 1.237 | 532.8 | 587.8 |
| chai1 | none | 1.47 | 1.47 | 0.330 | 142.2 | 156.9 |
| omegafold | none | 1.33 | 1.33 | 0.358 | 154.0 | 169.9 |
| esmfold | none | 0.72 | 0.72 | 0.127 | 54.7 | 60.3 |

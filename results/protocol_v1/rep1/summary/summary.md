# Protocol round rep1

CodeCarbon stages: 495. Provenance (version, tracking mode, country -> stages):

- 3.2.3, process, KOR: 495

RAPL glitch corrections (whole counter ranges removed, see rapl_corrections.csv): 8 stage(s), 0.5825 kWh.
- 2_msa_af2 T1137s7 af2: 0.2816 -> 0.2088 kWh (1 range(s); RAPL log 0.2087)
- 2_msa_af2 T1299 af2: 0.0967 -> 0.0239 kWh (1 range(s); RAPL log 0.0239)
- 3_inference T1104 af2: 0.0749 -> 0.0021 kWh (1 range(s); RAPL log 0.0020)
- 3_inference T1114s2 af2: 0.0755 -> 0.0026 kWh (1 range(s); RAPL log 0.0026)
- 3_inference T1137s7 af2_mmseqs2: 0.0771 -> 0.0042 kWh (1 range(s); RAPL log 0.0042)
- 3_inference T1145 af2: 0.0767 -> 0.0039 kWh (1 range(s); RAPL log 0.0039)
- 3_inference T1159 af2: 0.0746 -> 0.0018 kWh (1 range(s); RAPL log 0.0017)
- 3_inference T1272s9 af2: 0.0750 -> 0.0022 kWh (1 range(s); RAPL log 0.0021)

## Steps

| step | model | stages | wall (h) | CPU (kWh) | GPU (kWh) | RAM (kWh) | energy (kWh) | CO2 KOR (g) | CO2 world (g) |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 1_msa_mmseqs2 | shared_mmseqs2 | 45 | 10.40 | 0.505 | 0.256 | 0.326 | 1.087 | 467.9 | 516.2 |
| 2_msa_af2 | af2 | 45 | 20.47 | 1.711 | 0.378 | 0.371 | 2.459 | 1058.8 | 1168.1 |
| 3_inference | af2 | 45 | 1.73 | 0.115 | 0.180 | 0.045 | 0.340 | 146.5 | 161.6 |
| 3_inference | af2_mmseqs2 | 45 | 1.73 | 0.115 | 0.180 | 0.045 | 0.340 | 146.4 | 161.5 |
| 3_inference | boltz2 | 45 | 0.74 | 0.046 | 0.086 | 0.007 | 0.140 | 60.1 | 66.3 |
| 3_inference | chai1 | 45 | 1.47 | 0.089 | 0.226 | 0.014 | 0.330 | 142.1 | 156.8 |
| 3_inference | colabfold | 45 | 1.69 | 0.121 | 0.126 | 0.016 | 0.263 | 113.2 | 124.9 |
| 3_inference | esmfold | 45 | 0.71 | 0.057 | 0.062 | 0.008 | 0.126 | 54.3 | 59.9 |
| 3_inference | omegafold | 45 | 1.33 | 0.082 | 0.262 | 0.013 | 0.357 | 153.9 | 169.7 |
| 3_inference | openfold | 45 | 0.84 | 0.061 | 0.153 | 0.008 | 0.222 | 95.6 | 105.5 |
| 3_inference | protenix | 45 | 1.07 | 0.067 | 0.057 | 0.010 | 0.135 | 58.0 | 64.0 |

Wall time: steps 1-2 from the step's own clock, step 3 from CodeCarbon's stage timer. Energy and CO2 are after the RAPL glitch correction.

## Per-model cost (inference + consumed MSA; not additive across models)

| model | MSA | inference (h) | total (h) | energy (kWh) | CO2 KOR (g) | CO2 world (g) |
|---|---|---:|---:|---:|---:|---:|
| af2 | step2 AF2 | 1.73 | 22.09 | 2.799 | 1205.3 | 1329.7 |
| af2_mmseqs2 | step1 MMseqs2 | 1.73 | 12.09 | 1.427 | 614.3 | 677.6 |
| colabfold | step1 MMseqs2 | 1.69 | 12.05 | 1.350 | 581.1 | 641.1 |
| openfold | step1 MMseqs2 | 0.84 | 11.21 | 1.309 | 563.5 | 621.7 |
| boltz2 | step1 MMseqs2 | 0.74 | 11.10 | 1.226 | 528.0 | 582.4 |
| protenix | step1 MMseqs2 | 1.07 | 11.43 | 1.221 | 525.9 | 580.1 |
| chai1 | none | 1.47 | 1.47 | 0.330 | 142.1 | 156.8 |
| omegafold | none | 1.33 | 1.33 | 0.357 | 153.9 | 169.7 |
| esmfold | none | 0.71 | 0.71 | 0.126 | 54.3 | 59.9 |

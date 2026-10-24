# AlphaFold2 with the GPU-MMseqs2 MSA (af2_mmseqs2)

Replicates: rep1, rep2, rep3 (n=3). Targets: 45.
af2_mmseqs2 runs the official AF2 code with `params_model_1` and the same seed as `af2`, but the way colabfold/openfold/boltz2/protenix run here: on the shared ColabFold/GPU-MMseqs2 A3M and without templates. af2 uses its jackhmmer/HHblits MSA and pdb70 templates.

## Accuracy (mean over targets; ± is the std across replicates)

| Model | lDDT-Cα | TM-score | GDT_TS | Cα-RMSD (Å) |
|---|---:|---:|---:|---:|
| af2_mmseqs2 | 0.8752 ± 0.0014 | 0.7687 ± 0.0022 | 0.7123 ± 0.0037 | 11.79 ± 0.11 |
| af2 | 0.8673 ± 0.0034 | 0.7626 ± 0.0026 | 0.7015 ± 0.0012 | 11.14 ± 0.24 |
| colabfold | 0.8760 ± 0.0002 | 0.7698 ± 0.0007 | 0.7087 ± 0.0003 | 11.96 ± 0.02 |
| openfold | 0.8753 ± 0.0018 | 0.7698 ± 0.0033 | 0.7122 ± 0.0033 | 11.70 ± 0.03 |

## Paired difference af2_mmseqs2 − af2 (lDDT-Cα, per target, averaged over replicates)

Mean +0.0079, std 0.0359 over 45 targets. Better with MMseqs2/no templates: 11; worse: 6; within ±0.01: 28.

| Target | Δ lDDT-Cα | MSA depth AF2 | MSA depth MMseqs2 | AF2 templates |
|---|---:|---:|---:|---:|
| T1106s1 | -0.0368 | 345 | 106 | 10 |
| T1272s6 | -0.0220 | 7766 | 2305 | 10 |
| T1280 | -0.0211 | 12111 | 11257 | 20 |
| T1145 | -0.0167 | 3812 | 2810 | 18 |
| T1272s3 | -0.0146 | 2103 | 599 | 2 |
| T1114s2 | -0.0103 | 7810 | 6830 | 20 |
| T1106s2 | -0.0099 | 1433 | 232 | 20 |
| T1122 | -0.0084 | 1 | 1 | 5 |
| T1120 | -0.0071 | 2279 | 195 | 8 |
| T1137s6 | -0.0064 | 14841 | 6431 | 20 |
| T1137s3 | -0.0060 | 14775 | 4119 | 20 |
| T1157s2 | -0.0056 | 13084 | 22721 | 20 |
| T1114s3 | -0.0039 | 13028 | 6902 | 20 |
| T1185s2 | -0.0034 | 10258 | 6750 | 20 |
| T1159 | -0.0028 | 201 | 172 | 19 |
| T1272s4 | -0.0022 | 3522 | 1648 | 2 |
| T1137s9 | -0.0008 | 12182 | 6532 | 10 |
| T1272s9 | +0.0004 | 1256 | 624 | 14 |
| T1227s1 | +0.0006 | 12074 | 5913 | 13 |
| T1134s2 | +0.0008 | 4914 | 2299 | 20 |
| T1133 | +0.0012 | 10842 | 3745 | 20 |
| T1299 | +0.0016 | 2009 | 872 | 20 |
| T1112 | +0.0016 | 4943 | 2611 | 20 |
| T1155 | +0.0023 | 165 | 104 | 20 |
| T1137s1 | +0.0023 | 11399 | 4222 | 14 |
| T1137s2 | +0.0027 | 13030 | 8022 | 20 |
| T1272s7 | +0.0029 | 1451 | 1215 | 20 |
| T1137s7 | +0.0034 | 14831 | 18075 | 20 |
| T1185s4 | +0.0038 | 6699 | 1566 | 20 |
| T1185s1 | +0.0039 | 10309 | 5217 | 20 |
| T1272s2 | +0.0039 | 2924 | 964 | 3 |
| T1134s1 | +0.0041 | 11825 | 2143 | 20 |
| T1151s2 | +0.0044 | 1585 | 6967 | 4 |
| T1137s8 | +0.0086 | 12258 | 10617 | 10 |
| T1137s5 | +0.0106 | 14687 | 6457 | 20 |
| T1183 | +0.0114 | 4792 | 2258 | 20 |
| T1272s5 | +0.0118 | 3547 | 1675 | 2 |
| T1212 | +0.0133 | 13863 | 9665 | 18 |
| T1114s1 | +0.0141 | 2184 | 552 | 5 |
| T1147 | +0.0160 | 3498 | 4216 | 10 |
| T1137s4 | +0.0161 | 15421 | 5669 | 20 |
| T1129s2 | +0.0257 | 69 | 78 | 0 |
| T1194 | +0.0717 | 1188 | 18 | 5 |
| T1104 | +0.0927 | 382 | 125 | 10 |
| T1266 | +0.2008 | 13120 | 4008 | 20 |

Median MSA depth (sequences): AF2 4943, MMseqs2 2611. AF2 template counts are hits before AF2 keeps the top 4.

## Cost per replicate (summed over targets)

| Replicate | Model | MSA build (h) | MSA build (kWh) | Inference (h) | Inference (kWh) |
|---|---|---:|---:|---:|---:|
| rep1 | af2_mmseqs2 | 6.51 | 0.778 | 1.72 | 0.449 |
| rep1 | af2 | 19.83 | 3.943 | 1.79 | 0.484 |
| rep2 | af2_mmseqs2 | 6.41 | 0.461 | 1.71 | 0.448 |
| rep2 | af2 | 0.00 | 0.000 | 1.72 | 0.428 |
| rep3 | af2_mmseqs2 | 6.74 | 0.484 | 1.72 | 0.448 |
| rep3 | af2 | 0.00 | 0.000 | 1.73 | 0.461 |

af2's MSA build is non-zero only in rep1 (later replicates reuse its features). af2_mmseqs2's MSA build is that replicate's ColabFold GPU-MMseqs2 search, which colabfold, boltz2, openfold and protenix share, so it is not extra cost for the benchmark.


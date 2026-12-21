# Reproducing the 9-model protein-folding benchmark

This folder is a kit for re-running the benchmark on your own machine under **measurement
protocol v1** and getting the same tables as the main [README](../README.md):

- **Accuracy:** 9 structure predictors on 45 CASP15/CASP16 monomer targets, scored with
  lDDT-Cα, TM-score, GDT_TS and Cα-RMSD.
- **Cost:** runtime, energy and CO₂e per model, with MSA building and inference measured
  separately by CodeCarbon.
- **Rounds:** 3 full rounds, so every number gets a mean ± std across rounds.

With `MSA_SOURCE=build` this kit does not re-implement the benchmark: it supplies your
machine's paths and then runs [`protocol/run_round.sh`](../protocol/run_round.sh), the same
driver that produced the published numbers. See [`protocol/PROTOCOL.md`](../protocol/PROTOCOL.md)
for what a round is.

You do not need to know protein-structure software to use it. It is written so that you
can hand it to a Claude agent (Claude Code), which does the work while you approve the
expensive steps. **If you use an agent, point it at
[`agent_instruction.md`](agent_instruction.md) and let it drive.** The rest of this page
is the human overview.

---

## What protocol v1 fixes, and why you cannot change it

Energy is only comparable when it was obtained the same way. These settings live in
[`protocol/config.env`](../protocol/config.env); `reproduction/config.env` mirrors them and
the scripts refuse to run with anything else.

| Setting | Value | Why it is fixed |
|---|---|---|
| CodeCarbon | **3.2.3** in every env that hosts a tracker (`folding-benchmark`, `af2`, `colabfold`) | Versions differ in *how* they get CPU energy — the RAPL package counter versus a TDP-fraction estimate. Those are different quantities, not different precisions of one quantity. |
| `tracking_mode` | `process` | Charges RAM to the tracked process tree rather than to the whole machine. |
| Grid | CodeCarbon country `KOR`; world-average derived as energy × 475 g/kWh | The emissions column of every CSV. |
| `measure_power_secs` | 1 | Sampling interval. |
| Intel RAPL | must be **readable** | Otherwise CodeCarbon silently estimates CPU energy from TDP instead of measuring it. |
| AF2 tracker | `AF2_EXTERNAL_TRACKER=1` | The tracker runs in a separate idle wrapper process. Inside the busy AF2/JAX process its measurement threads stall and overlap, which over-counts RAM and makes a stale reading look like a RAPL counter wrap. See the main README, *Known issue: RAPL counter glitch*. |
| OpenFold weights | OpenFold's own `finetuning_ptm_2.pt` (`model_1_ptm`) | Not AlphaFold2's `params_model_1.npz`. Using AF2's weights changes OpenFold's accuracy. |
| AF2 seed | the round number (`rep1` → 1) | Drives MSA subsampling; ~0.02 lDDT between seeds. |
| Hardware | one GPU, every other GPU idle, nothing else running | Runtime and energy are what is being measured. In `process` mode CodeCarbon still reads the whole CPU package from RAPL, so a neighbouring job lands in your numbers. |

`06_report.sh` reads the CodeCarbon version, tracking mode and grid out of every CSV your
run produced and fails if any stage was recorded differently. A reproduction that passes on
accuracy but fails this check has valid structures and meaningless energy figures.

## Two ways to get the MSAs

Six of the nine models need a multiple sequence alignment (MSA) per target. Choose one
way with `MSA_SOURCE` in `config.env`. An agent following `agent_instruction.md` asks you first.

| | `precomputed` (reuse the published MSAs) | `build` (search the databases, as the reference did) |
|---|---|---|
| Download | ~480 MB package (6.2 GB unpacked) + 5.3 GB AF2 weights | ~4.2 TB of sequence databases (1–3 days) |
| Compute for 3 rounds | ~35 h | ~127 h |
| RAM | only what model inference needs | ≥ 128 GB for jackhmmer and MMseqs2 |
| Runs | this kit's own inference driver | `protocol/run_round.sh`, the published driver |
| Accuracy | fully reproduced, the MSAs are the same bytes | fully reproduced |
| Inference runtime / energy / CO₂ | measured on your machine | measured on your machine |
| MSA build runtime / energy / CO₂ | **the published measurement** (below) | measured on your machine |

The published MSA build cost that `precomputed` reports, summed over the 45 targets
(mean ± std over the three published rounds):

| MSA | Runtime | Energy | CO₂ (KOR) |
|---|---:|---:|---:|
| ColabFold/MMseqs2, per round | 10.37 ± 0.05 h | 1,097 ± 9 Wh | 472 ± 4 g |
| Official AlphaFold2 search, per round | 20.43 ± 0.04 h | 2,455 ± 4 Wh | 1,057 ± 2 g |

The package is on Google Drive; `PRECOMPUTED_MSA_URL` and `PRECOMPUTED_MSA_SHA256` in
`config.env` point to it, and `02_download_databases.sh precomputed` downloads and verifies
it, so you do not need to fetch it by hand.

It holds the MMseqs2 A3M of every target (byte-identical in all three published
rounds), each round's AF2 `features.pkl` and raw jackhmmer/HHblits MSAs (AF2 searched
in every round, and HHblits returns a few sequences more or fewer each time), the
per-target CodeCarbon records of each build, and a `SHA256SUMS` file. The older v1 package
(177 MB) shipped only round 1's AF2 search; with it, every round loads and is charged
that one search. In `precomputed` mode the runners skip `colabfold_search` and AF2's
database search, load these files, and record the published cost in place of a measurement
(`msa_precomputed: true` in each `metadata.json`). The cost tables therefore keep the same
MSA + inference structure, and `COMPARISON.md` checks that every MSA build cost equals the
published value.

> **Note.** `precomputed` does not run the protocol driver, because protocol steps 1 and 2
> *are* the two searches it skips. It runs this kit's own inference driver under the same
> CodeCarbon setup instead. Accuracy and inference cost are reproduced; the MSA cost is
> quoted, not measured.

## What you need

| Resource | Requirement | Why |
|---|---|---|
| OS | Linux x86_64 with an NVIDIA driver (reference: 580.x, CUDA 13) | All model stacks are CUDA builds |
| CPU | Intel with readable **RAPL** counters (reference: Xeon Gold 6240R, 24 c / 48 t) | CodeCarbon measures CPU energy from RAPL; without it the energy figures are estimates, not measurements |
| GPU | 1 NVIDIA GPU with **≥ 24 GB** (reference: RTX A5000 24 GB) | Smaller GPUs may run out of memory on the longest targets |
| RAM | **≥ 128 GB** for `build` (reference: 251 GB) | AF2's jackhmmer/HHblits search and MMseqs2 |
| Disk, databases | `build`: **~4.2 TB** (fast local disk; ColabFold 1.4 TB + AlphaFold2 2.7 TB). `precomputed`: ~10 GB | Sequence databases for MSA search, or the MSA package + AF2 weights |
| Disk, repo | ~60 GB (weights ~30 GB, predictions ~10 GB, conda envs ~40 GB elsewhere) | |
| Network | `build`: ~2 TB of compressed data. `precomputed`: ~40 GB | Databases or MSA package, + model weights |
| Software | `git`, `wget`, `aria2c`, `rsync`, [Miniforge](https://github.com/conda-forge/miniforge) (conda) | |
| Time | `build`: ~1–3 days of downloads + **~127 h of compute**. `precomputed`: ~2 h of setup + **~35 h of compute** | See the timeline below |

You need root **once**, to make the RAPL counters readable (see below). Otherwise only for
installing the NVIDIA driver or `aria2c`.

### RAPL, the one thing that needs root

```bash
sudo chmod o+r /sys/class/powercap/intel-rapl:*/energy_uj
```

This resets at **every reboot**, and both `00_check_prereqs.sh` and the protocol's own
preflight refuse to start a round without it. Do not reboot during a round.

## Timeline

| Step | Script | Wall time | Unattended? |
|---|---|---|---|
| 0. Preflight check | `00_check_prereqs.sh` | 1 min | yes |
| 1. Install software (9 conda envs, model repos, CodeCarbon 3.2.3, OpenFold weights, TMscore, MMseqs2-GPU) | `01_install.sh` | 1–2 h | yes |
| 2. `precomputed`: MSA package + AF2 weights | `02_download_databases.sh precomputed` | minutes | yes |
| 2. `build`: download databases (**4.2 TB**, needs your OK) | `02_download_databases.sh --yes-download-4tb all` | 1–3 days | yes, in `tmux` |
| 3. Targets + reference mmCIFs | `03_prepare_targets.sh` | 2 min | yes |
| 4. Smoke test: 1 target, every model | `04_smoke_test.sh` | 1–2 h | yes |
| 5. Rounds 1, 2 and 3 | `05_run_replicate.sh rep1` / `rep2` / `rep3` | `build` ~42 h, `precomputed` ~10–11 h each | yes, in `tmux` |
| 6. *`precomputed` only:* the 9th model, `af2_mmseqs2` | `07_af2_mmseqs2.sh all` | ~1.8 h per round | yes, in `tmux` |
| 7. Aggregate, print tables, compare to reference | `06_report.sh` | 2 min | yes |

With `build`, step 6 is skipped and refuses to run: every protocol round already runs all
nine models, so running it again would double-count `af2_mmseqs2`.

Rounds must run **one after another, never in parallel**, and nothing else should use the
machine while they run.

## Quick start (by hand)

```bash
git clone https://github.com/csy0000/Protein-Folding-Benchmark.git
cd Protein-Folding-Benchmark

cp reproduction/scripts/config.env.example reproduction/config.env
$EDITOR reproduction/config.env               # set MSA_SOURCE, DB_ROOT, GPU (and COLABFOLD_MMSEQS for build)

bash reproduction/scripts/01_install.sh
bash reproduction/scripts/00_check_prereqs.sh --stage install
bash reproduction/scripts/02_download_databases.sh precomputed          # MSA_SOURCE=precomputed
# tmux new -s dbs 'bash reproduction/scripts/02_download_databases.sh --yes-download-4tb all'   # MSA_SOURCE=build
bash reproduction/scripts/03_prepare_targets.sh

sudo chmod o+r /sys/class/powercap/intel-rapl:*/energy_uj   # resets at every reboot
bash reproduction/scripts/00_check_prereqs.sh  # must end with 0 FAIL
bash reproduction/scripts/04_smoke_test.sh     # must end with SMOKE TEST: PASS

tmux new -s bench 'bash reproduction/scripts/05_run_replicate.sh all'
# MSA_SOURCE=precomputed only:
# tmux new -s af2mm 'bash reproduction/scripts/07_af2_mmseqs2.sh all'
bash reproduction/scripts/06_report.sh
```

Your results land in `reproduction_output/`:

| File | Content |
|---|---|
| `RESULTS.md` | The headline tables: accuracy (mean ± std over rounds), cost per model, whole-benchmark cost, and MSA build vs inference with the CPU/GPU/RAM energy split |
| `COMPARISON.md` | Your numbers next to the reference, with a verdict per model, plus the CodeCarbon setup check |
| `replicate_summary/` | Every cross-round CSV (cost, energy by device and stage, per-target accuracy spread) |
| `protocol_site.env` | `build` only: the machine paths this kit handed to the protocol driver |
| `logs/` | One log per round and per install/download step |

Per-round deliverables (structures, references, per-target scores, provenance manifest) are in:

- `build`: `results/repro_protocol/<rep>/03_inference/*_combine-9models-gpu_<rep>/`, with the
  round's own `summary/` (per-step and per-model energy) and the 5 s `rapl.csv` /
  `gpu_power.csv` cross-check logs next to it.
- `precomputed`: `results/repro_<rep>_combine9/` (or `results/repro_<rep>_combine/` before step 6).

## What counts as a successful reproduction

- **Accuracy must match.** `COMPARISON.md` checks each model's mean lDDT-Cα over rounds
  against the reference with a tolerance of `max(0.005, 3·σ)`, where σ combines both runs'
  spreads. ESMFold and OmegaFold are deterministic, so they are also checked per target.
  Expect all 9 PASS. A WARN is worth a look but is not alarming for the diffusion models
  (Boltz-2, Chai-1, Protenix), whose sampling is not seeded.
- **The measurement setup must match.** Every CodeCarbon record in your run must say
  `3.2.3` / `process` / `KOR`. This is a hard FAIL, because energy recorded any other way
  is not the same quantity.
- **With `precomputed`,** `COMPARISON.md` must also report that every MSA build cost equals
  the published value. Only the inference cost was measured on your machine.
- **Cost will not match exactly, and that is expected.** It depends on your GPU, CPU and
  disk. `COMPARISON.md` reports ratios (yours / reference) without a verdict. What
  *should* reproduce is the cost **ranking** and the structure of the result: the MSA
  search dominates the cost of every MSA model, and AF2's database search alone costs more
  than one whole round of everything else.

Reference values are in [`reference/expected_RESULTS.md`](reference/expected_RESULTS.md);
[`reference/PROVENANCE.md`](reference/PROVENANCE.md) records which rounds they came from.
They are generated by `make_reference.py`, never edited by hand.

## What exactly is being reproduced

| Model | Version used | MSA input in this benchmark |
|---|---|---|
| ESMFold | `facebookresearch/esm` @ 2b36991 | none (language model) |
| OmegaFold | `HeliXonProtein/OmegaFold` @ 313c873 | none (language model) |
| Chai-1 | chai-lab 0.6.1 | none (default single-sequence mode) |
| Boltz-2 | boltz 2.2.1 | shared ColabFold/MMseqs2 A3M |
| ColabFold | colabfold 1.6.1, `alphafold2_ptm`, 3 recycles | local `colabfold_search` with GPU MMseqs2 (uniref30_2302 + colabfold_envdb_202108); **this is the shared MSA** |
| OpenFold | `aqlaboratory/openfold` @ 4b41059 with **OpenFold's own** `finetuning_ptm_2.pt` (`model_1_ptm`) | shared ColabFold A3M |
| Protenix | protenix 2.0.0 code, `protenix_base_default_v1.0.0` checkpoint | shared ColabFold A3M |
| AlphaFold2 (`af2`) | `google-deepmind/alphafold` @ c77e5d2 (v2.3.2+), `monomer` preset | official `full_dbs` jackhmmer/HHblits search on CPU |
| AlphaFold2 (`af2_mmseqs2`) | same code and weights as `af2` | shared ColabFold A3M, no templates |

Things that are deliberately pinned, and why:

- **One MSA for five models.** ColabFold builds a GPU-MMseqs2 MSA once per target, and
  Boltz-2, OpenFold, Protenix and `af2_mmseqs2` reuse it. Their cost tables are still
  charged that MSA ("attributed cost"), so per-model rows compare fairly but **must not be
  summed**. The whole-benchmark row counts it once.
- **AF2 searches its MSA in every round.** Each round runs the ~20 h database search
  and inference with seed = round number, so AF2's MSA cost is n=3 like everything else.
  In `precomputed` mode, each round loads that round's published `features.pkl` and is
  charged its published search cost.
- **AF2 BFD fallback.** HHblits against full BFD fails for T1185s1 and T1185s2 on
  `UniRef30_2021_03`, which is kept unpatched on purpose; those two use AF2's
  query-only-BFD fallback preset, and only the retry is counted. The kit applies the same
  fallback to any AF2 target whose full search fails.
- **OpenFold's own weights.** `finetuning_ptm_2.pt` is the highest-scoring checkpoint of
  OpenFold's release (validation lDDT-Cα 0.9097) and the one its README uses.
  `01_install.sh` downloads it and verifies its SHA-256.
- **Reference structures** are shipped in `reference/references/`, so every reproduction
  scores against byte-identical references, even if RCSB later remediates an entry.
- **Protenix checkpoint.** A fresh install defaults to `protenix-v2`, but the reference used
  `protenix_base_default_v1.0.0`. `config.env` pins the latter.

## Known limitations

- **Most models are not reproducible bit-for-bit.** Measured max per-target lDDT-Cα
  deviation across the three published rounds, and how many of the 45 targets moved by
  more than 0.001:

  | Model | Max deviation | Targets affected |
  |---|---:|---:|
  | chai1 | 0.176 | 45 |
  | af2 | 0.154 | 39 |
  | openfold | 0.135 | 38 |
  | af2_mmseqs2 | 0.101 | 37 |
  | boltz2 | 0.092 | 45 |
  | protenix | 0.045 | 20 |
  | colabfold | 0.007 | 9 |
  | esmfold | 0.000 | 0 |
  | omegafold | 0.000 | 0 |

  Only ESMFold and OmegaFold reproduce bit-identically. Benchmark-level means are stable
  to ~0.003, which is why the tolerances are per model rather than at zero.
- **GPU floating-point drift.** Even same-seed runs move lDDT-Cα by ~1e-4 on the same GPU,
  and more on a different GPU model.
- **A round is not resumable** in `build` mode: each protocol step refuses to write into a
  directory that already holds results, so a round that dies partway must be moved aside
  and restarted. `precomputed` mode resumes per prediction.
- **Energy figures are machine-specific.** Protocol v1 makes them *comparable in method*,
  not in value: CPU energy is the whole RAPL package, GPU energy is NVML for one card, and
  RAM is CodeCarbon's DIMM-count estimate (an estimate, not a measurement) over the tracked
  process tree.
- **Database snapshots.** `pdb_mmcif` is downloaded fresh by AF2's script, so AF2's template
  pool will be newer than the reference's (May 2026). The reference run found no target's
  own PDB entry among AF2's templates, and a newer snapshot could in principle change that.
  If AF2 accuracy is suspiciously high, check the `template_domain_names` in its `features.pkl`.

## Folder layout

```
reproduction/
├── README.md                 this file (for humans)
├── agent_instruction.md      step-by-step protocol for a Claude agent
├── envs/                     exact conda specs of the 9 environments used (conda env export)
├── reference/
│   ├── casp15_casp16_targets_45.csv     the pinned 45-target list
│   ├── references/ + references.md5     the 45 reference PDBs scored against
│   ├── PROVENANCE.md                    which rounds the expected_* files came from
│   ├── expected_RESULTS.md              the reference tables (n=3, 9 models)
│   ├── expected_accuracy_per_rep.csv    per-round, per-model accuracy
│   ├── expected_per_target_scores.csv   every (round, target, model) score
│   ├── expected_cost_per_rep.csv        per-round, per-model cost
│   ├── expected_benchmark_cost_totals.csv          whole benchmark, 9 models
│   └── expected_accuracy_consistency.csv
└── scripts/
    ├── config.env.example    copy to reproduction/config.env and edit
    ├── common.sh             shared helpers, protocol settings, pinned model-repo commits
    ├── 00_check_prereqs.sh   read-only preflight, PASS/WARN/FAIL
    ├── 01_install.sh         repos, envs, CodeCarbon 3.2.3, OpenFold weights, TMscore, MMseqs2-GPU
    ├── 02_download_databases.sh  `precomputed` (MSA package + AF2 weights), or 4.2 TB with --yes-download-4tb
    ├── 03_prepare_targets.sh targets + 25 RCSB mmCIFs
    ├── 04_smoke_test.sh      1 target end to end, checks against reference
    ├── 05_run_replicate.sh   one round (or `all`): protocol/run_round.sh, or the
    │                         precomputed-MSA driver
    ├── 06_report.sh          aggregate + tables + comparison + CodeCarbon setup check
    ├── 07_af2_mmseqs2.sh     precomputed only: the 9th model, af2_mmseqs2
    ├── lib_run.sh            GPU-idle wait, success gates, group runner
    ├── make_reference.py     regenerate reference/expected_* from finished protocol rounds
    ├── make_results_tables.py
    ├── compare_to_reference.py
    ├── af2_mmseqs2_report.py
    └── vendor/colabfold_setup_databases.sh   the exact ColabFold DB setup script used
```

The kit drives the repository's own pipeline (`protocol/`, `scripts/`, `runners/`). It adds
no second implementation of prediction, measurement or scoring, so reproduction runs the
same code that produced the published numbers.

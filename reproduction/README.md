# Reproducing the 8-model protein-folding benchmark

This folder is a kit for re-running the benchmark on your own machine and getting the
same tables as the main [README](../README.md):

- **Accuracy:** 8 structure predictors on 45 CASP15/CASP16 monomer targets, scored with
  lDDT-Cα, TM-score, GDT_TS and Cα-RMSD.
- **Cost:** runtime, energy and CO₂e per model, with MSA building and inference measured separately.
- **Replicates:** 3 full runs, so every number gets a mean ± std across runs.

You do not need to know protein-structure software to use it. It is written so that you
can hand it to a Claude agent (Claude Code), which does the work while you approve the
expensive steps. **If you use an agent, point it at
[`agent_instruction.md`](agent_instruction.md) and let it drive.** The rest of this page
is the human overview.

---

## Two ways to get the MSAs

Six of the nine models need a multiple sequence alignment (MSA) per target. Choose one
way with `MSA_SOURCE` in `config.env`. An agent following `agent_instruction.md` asks you first.

| | `precomputed` (reuse the published MSAs) | `build` (search the databases, like the reference) |
|---|---|---|
| Download | ~480 MB package (6.2 GB unpacked) + 5.3 GB AF2 weights | ~4.2 TB of sequence databases (1–3 days) |
| Compute for 3 replicates | ~31 h | ~111 h |
| RAM | only what model inference needs | ≥ 128 GB for jackhmmer and MMseqs2 |
| Accuracy | fully reproduced, the MSAs are the same bytes | fully reproduced |
| Inference runtime / energy / CO₂ | measured on your machine | measured on your machine |
| MSA build runtime / energy / CO₂ | **the published measurement** (below) | measured on your machine |

The published MSA build cost that `precomputed` reports, summed over the 45 targets:

| MSA | Runtime | Energy | CO₂ |
|---|---:|---:|---:|
| ColabFold/MMseqs2, per replicate (n=3) | 6.55 ± 0.17 h | 574 ± 177 Wh | 273 ± 84 g |
| Official AlphaFold2 search, per replicate (n=3) | 19.81 ± 0.02 h | 3,883 ± 52 Wh | 1,844 ± 25 g |

The package is on Google Drive; `PRECOMPUTED_MSA_URL` and `PRECOMPUTED_MSA_SHA256` in
`config.env` point to it, and `02_download_databases.sh precomputed` downloads and verifies
it, so you do not need to fetch it by hand.

It holds the MMseqs2 A3M of every target (byte-identical in all three published
replicates), each replicate's AF2 `features.pkl` and raw jackhmmer/HHblits MSAs (AF2 searched
in every replicate, and HHblits returns a few sequences more or fewer each time), the
per-target CodeCarbon records of each build, and a `SHA256SUMS` file. The older v1 package
(177 MB) shipped only replicate 1's AF2 search; with it, every replicate loads and is charged
that one search. In `precomputed` mode the runners skip
`colabfold_search` and AF2's database search, load these files, and record the published
cost in place of a measurement (`msa_precomputed: true` in each `metadata.json`). The cost
tables therefore keep the same MSA + inference structure. `COMPARISON.md` checks that every
MSA build cost equals the published value.

## What you need

| Resource | Requirement | Why |
|---|---|---|
| OS | Linux x86_64 with an NVIDIA driver (reference: 580.x, CUDA 13) | All model stacks are CUDA builds |
| GPU | 1 NVIDIA GPU with **≥ 24 GB** (reference: RTX A5000 24 GB) | Smaller GPUs may run out of memory on the longest targets |
| CPU / RAM | ≥ 16 cores, **≥ 128 GB RAM** for `build` (reference: Xeon Gold 6240R 24 c / 48 t, 251 GB) | AF2's jackhmmer/HHblits search and MMseqs2 |
| Disk, databases | `build`: **~4.2 TB** (fast local disk; ColabFold 1.4 TB + AlphaFold2 2.7 TB). `precomputed`: ~10 GB | Sequence databases for MSA search, or the MSA package + AF2 weights |
| Disk, repo | ~60 GB (weights ~30 GB, predictions ~10 GB, conda envs ~40 GB elsewhere) | |
| Network | `build`: ~2 TB of compressed data. `precomputed`: ~40 GB | Databases or MSA package, + model weights |
| Software | `git`, `wget`, `aria2c`, `rsync`, [Miniforge](https://github.com/conda-forge/miniforge) (conda) | |
| Time | `build`: ~1–3 days of downloads + **~115 h of compute**. `precomputed`: ~2 h of setup + **~36 h of compute** | See the timeline below |

You do **not** need root, except possibly for installing the NVIDIA driver or `aria2c`.

## Timeline

| Step | Script | Wall time | Unattended? |
|---|---|---|---|
| 0. Preflight check | `00_check_prereqs.sh` | 1 min | yes |
| 1. Install software (9 conda envs, model repos, TMscore, MMseqs2-GPU) | `01_install.sh` | 1–2 h | yes |
| 2. `precomputed`: MSA package + AF2 weights | `02_download_databases.sh precomputed` | minutes | yes |
| 2. `build`: download databases (**4.2 TB**, needs your OK) | `02_download_databases.sh --yes-download-4tb all` | 1–3 days | yes, in `tmux` |
| 3. Targets + reference mmCIFs | `03_prepare_targets.sh` | 2 min | yes |
| 4. Smoke test: 1 target, all 8 models | `04_smoke_test.sh` | 1–2 h | yes |
| 5. Replicates 1, 2 and 3 (`build`: each includes AF2's ~20 h database search) | `05_run_replicate.sh rep1` / `rep2` / `rep3` | `build` ~37 h, `precomputed` ~10–11 h each | yes, in `tmux` |
| 6. Aggregate, print tables, compare to reference | `06_report.sh` | 2 min | yes |
| 7. *Optional:* the 9th model, official AF2 on the MMseqs2 MSA with no templates (`af2_mmseqs2`); re-runs step 6 with 9 models | `07_af2_mmseqs2.sh all` | ~1.7 h per replicate | yes, in `tmux` |

Replicates must run **one after another, never in parallel**, and nothing else should use
the machine while they run. Runtime and energy are what is being measured, so parallel
jobs corrupt the measurement.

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
bash reproduction/scripts/00_check_prereqs.sh  # must end with 0 FAIL
bash reproduction/scripts/04_smoke_test.sh     # must end with SMOKE TEST: PASS
tmux new -s bench 'bash reproduction/scripts/05_run_replicate.sh all'
bash reproduction/scripts/06_report.sh
```

Your results land in `reproduction_output/`:

| File | Content |
|---|---|
| `RESULTS.md` | The headline tables: accuracy (mean ± std over replicates), cost per model, whole-benchmark cost, and MSA build vs inference with the CPU/GPU/RAM energy split |
| `COMPARISON.md` | Your numbers next to the reference, with a PASS/WARN/FAIL verdict per model |
| `replicate_summary/` | Every cross-replicate CSV (cost, energy by device and stage, per-target accuracy spread) |
| `logs/` | One log per replicate and per install/download step |

Per-replicate deliverables (structures, references, per-target scores, provenance manifest)
are in `results/repro_<rep>_combine/`, or `results/repro_<rep>_combine9/` once step 7 has added
`af2_mmseqs2`. `06_report.sh` uses the 9-model folders when every replicate has one.

## What counts as a successful reproduction

- **Accuracy must match.** `COMPARISON.md` checks each model's mean lDDT-Cα over replicates against the reference
  with a tolerance of `max(0.005, 3·σ)`, where σ combines both runs' replicate spreads.
  ESMFold and OmegaFold are deterministic, so they are also checked per target. Expect all
  8 PASS (9 with step 7; without it, `af2_mmseqs2` is listed as "not run", not as a failure). A WARN is worth a look but is not alarming for the diffusion models (Boltz-2,
  Chai-1, Protenix), whose sampling is not seeded.
- **With `precomputed`,** `COMPARISON.md` must also report that every MSA build cost equals
  the published value. Only the inference cost was measured on your machine.
- **Cost will not match exactly, and that is expected.** It depends on your GPU, CPU and
  disk. `COMPARISON.md` reports ratios (yours / reference) without a verdict. What
  *should* reproduce is the cost **ranking** and the structure of the result. The MSA
  search dominates the cost of every MSA model, and AF2's database search alone costs more
  than one whole replicate of everything else.

Reference values are in [`reference/expected_RESULTS.md`](reference/expected_RESULTS.md).

## What exactly is being reproduced

| Model | Version used | MSA input in this benchmark |
|---|---|---|
| ESMFold | `facebookresearch/esm` @ 2b36991 | none (language model) |
| OmegaFold | `HeliXonProtein/OmegaFold` @ 313c873 | none (language model) |
| Chai-1 | chai-lab 0.6.1 | none (default single-sequence mode) |
| Boltz-2 | boltz 2.2.1 | shared ColabFold/MMseqs2 A3M (built by the ColabFold run) |
| ColabFold | colabfold 1.6.1, `alphafold2_ptm`, 3 recycles | local `colabfold_search` with GPU MMseqs2 (uniref30_2302 + colabfold_envdb_202108); **this run builds the shared MSA** |
| OpenFold | `aqlaboratory/openfold` @ 4b41059 with AF2 `params_model_1` | shared ColabFold A3M |
| Protenix | protenix 2.0.0 code, `protenix_base_default_v1.0.0` checkpoint | shared ColabFold A3M |
| AlphaFold2 | `google-deepmind/alphafold` @ c77e5d2 (v2.3.2+), `monomer` preset | official `full_dbs` jackhmmer/HHblits search on CPU |

Things that are deliberately pinned, and why:

- **One MSA for four models.** ColabFold builds a GPU-MMseqs2 MSA once per target, and
  Boltz-2, OpenFold and Protenix reuse it. Their cost tables are still charged that MSA
  ("attributed cost"), so per-model rows compare fairly but **must not be summed**. The
  whole-benchmark row counts it once.
- **AF2 searches its MSA in every replicate.** Each replicate runs the ~20 h database search
  and inference with seed = replicate number, so AF2's MSA cost is n=3 like everything else.
  (`AF2_REUSE_ACROSS_REPS=1` reuses replicate 1's `features.pkl` instead and saves ~40 h, but
  then AF2's MSA cost is a single measurement, unlike the reference.) In `precomputed` mode,
  each replicate loads that replicate's published `features.pkl` and is charged its published
  search cost.
- **AF2 BFD fallback.** In the reference run, HHblits against full BFD failed for T1185s1
  and T1185s2, and those two used AF2's query-only-BFD fallback preset. The kit applies the
  same fallback automatically to any AF2 target whose full search fails.
- **Reference structures** are shipped in `reference/references/`, so every reproduction
  scores against byte-identical references, even if RCSB later remediates an entry.
- **Protenix checkpoint.** A fresh install defaults to `protenix-v2`, but the reference used
  `protenix_base_default_v1.0.0`. `config.env` pins the latter.

## Known limitations

- **Diffusion models are not seeded.** Boltz-2, Chai-1 and Protenix (and OpenFold through
  its MSA sampling) differ from run to run, by up to ~0.1 lDDT-Cα on single targets.
  Their benchmark-level means are stable to ~0.002, which is why the tolerances are set
  per model rather than at zero.
- **GPU floating-point drift.** Even same-seed runs move lDDT-Cα by ~1e-4 on the same GPU,
  and somewhat more on a different GPU model.
- **Energy/CO₂** come from CodeCarbon in offline mode at the world-average intensity
  (475 g CO₂e/kWh). CPU energy is estimated from TDP when RAPL counters are not readable,
  so energy figures from different machines are only roughly comparable.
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
│   ├── expected_RESULTS.md              the reference tables (n=3, 9 models incl. af2_mmseqs2)
│   ├── expected_accuracy_per_rep.csv    per-replicate, per-model accuracy
│   ├── expected_per_target_scores.csv   every (rep, target, model) score
│   ├── expected_cost_per_rep.csv        per-replicate, per-model cost
│   ├── expected_benchmark_cost_totals.csv          whole benchmark, 8 models
│   ├── expected_benchmark_cost_totals_9models.csv  whole benchmark, with af2_mmseqs2
│   └── expected_accuracy_consistency.csv
└── scripts/
    ├── config.env.example    copy to reproduction/config.env and edit
    ├── common.sh             shared helpers + pinned model-repo commits
    ├── 00_check_prereqs.sh   read-only preflight, PASS/WARN/FAIL
    ├── 01_install.sh         repos, envs, TMscore, MMseqs2-GPU (idempotent)
    ├── 02_download_databases.sh  `precomputed` (MSA package + AF2 weights), or 4.2 TB with --yes-download-4tb
    ├── 03_prepare_targets.sh targets + 25 RCSB mmCIFs
    ├── 04_smoke_test.sh      1 target end to end, checks against reference
    ├── 05_run_replicate.sh   one replicate (or `all`), resumable
    ├── 06_report.sh          aggregate + tables + comparison
    ├── 07_af2_mmseqs2.sh     optional 9th model: official AF2 on the shared MMseqs2 MSA, no templates
    ├── lib_run.sh            GPU-idle wait, success gates, group runner (used by 05 and 07)
    ├── make_results_tables.py
    ├── compare_to_reference.py
    ├── af2_mmseqs2_report.py
    └── vendor/colabfold_setup_databases.sh   the exact ColabFold DB setup script used
```

The kit drives the repository's own pipeline (`scripts/`, `runners/`). It adds no second
implementation of prediction or scoring, so reproduction runs the same code that produced
the published numbers.

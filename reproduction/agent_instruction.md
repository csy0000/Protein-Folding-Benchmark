# Agent instructions: reproduce the protein-folding benchmark

You are a coding agent (e.g. Claude Code) helping a person who has **no experience with
protein-structure software** reproduce this benchmark. Your goal is to make
`reproduction_output/RESULTS.md` and `reproduction_output/COMPARISON.md` exist, with
`COMPARISON.md` ending in **Overall accuracy verdict: PASS**, and then explain the outcome
to the person in plain language.

Everything needed is already scripted in `reproduction/scripts/`. Your job is to run the
scripts in order, check each one's success criterion, fix environment problems, and keep
the person informed. **Do not write a new pipeline, and do not edit the benchmark's
`scripts/` or `runners/`** unless a step below tells you to. The published numbers came
from that exact code.

Read `reproduction/README.md` once for context before starting.

---

## Ground rules

1. **Ask before anything expensive or irreversible.** Before each of these, get an explicit yes:
   - starting the 4.2 TB database download (step 2);
   - starting the replicates (step 5, ~70 h of exclusive machine time);
   - using `sudo`, installing system packages, or touching the NVIDIA driver;
   - deleting anything outside `reproduction_output/` and `results/repro_*`.
2. **One GPU job at a time.** Never run two replicates, or a replicate and the smoke test,
   concurrently. Don't run other GPU or CPU-heavy work while a replicate is running. Cost
   is part of what is measured.
3. **Never edit `reproduction/reference/`.** It holds the reference answers.
4. **Long jobs go in `tmux` (or `nohup`)** so they survive your session ending. Check on
   them by reading their logs; don't keep a foreground command attached for hours.
5. **Report honestly.** If a step fails, say which step, quote the error, and say what you
   tried. Don't present partial results as complete.
6. **Keep a short running log** for the person in `reproduction_output/AGENT_LOG.md`: date,
   step, command, outcome, any fix you applied. They will need it if something has to be
   debugged later.

## Step 0: Configure and check the machine

```bash
cp reproduction/scripts/config.env.example reproduction/config.env
```

Edit `reproduction/config.env` together with the person:

| Variable | How to choose it |
|---|---|
| `DB_ROOT` | A directory on a disk with **≥ 4.5 TB free**, outside the repo. Check with `df -h`. |
| `COLABFOLD_MMSEQS` | Where the MMseqs2 binary will be installed, e.g. `$HOME/software/mmseqs/bin/mmseqs`. Step 1 installs it there. |
| `GPU` | Index of the GPU to use (`nvidia-smi` lists them). Pick a healthy card with ≥ 24 GB that nobody else uses. |
| everything else | Leave as is. These settings pin the run to the reference. |

Then run:

```bash
bash reproduction/scripts/00_check_prereqs.sh --stage install
```

Expected now: FAILs for missing envs/repos/binaries, which step 1 fixes. **Stop and talk to
the person** if any of these FAIL, since you cannot fix them yourself:

- `nvidia-smi` fails: the NVIDIA driver is missing or broken and needs an administrator.
- GPU memory is below 20 GB: the benchmark may not fit, so they should decide whether to go on.
- RAM is below 128 GB: AF2's search and MMseqs2 will likely fail or swap.

If `conda` is not installed, install Miniforge for the user (no root needed):

```bash
wget https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-x86_64.sh
bash Miniforge3-Linux-x86_64.sh -b -p "$HOME/miniforge3"
"$HOME/miniforge3/bin/conda" init bash   # then open a new shell
```

## Step 1: Install software (1–2 h, unattended)

```bash
bash reproduction/scripts/01_install.sh
bash reproduction/scripts/00_check_prereqs.sh --stage install
```

**Success:** the second command ends with `0 FAIL`.

`01_install.sh` is idempotent and takes step names (`repos envs tmscore mmseqs`), so after
fixing a problem, re-run only the failed step.

### Environment build failures

The env specs in `reproduction/envs/` are exact exports of the reference machine. On other
machines, the usual problems and their fixes are:

| Symptom | Fix |
|---|---|
| `ResolvePackageNotFound` / solver conflict on one conda package | Remove that one pin's version (`pkg=1.2.3` → `pkg`) in a **copy** of the yml, create from the copy, and note it in `AGENT_LOG.md`. Never loosen `torch`, `jax`, `jaxlib`, or the model packages (`boltz`, `chai-lab`, `colabfold`, `protenix`, `alphafold-colabfold`). |
| pip fails on `torch==…+cu113` (omegafold env) | The yml already adds the PyTorch cu113 index. If your driver is too new or old for cu113, install the nearest `torch==1.12.*` CUDA build and note it. |
| pip fails on `jaxlib==0.4.26+cuda12.cudnn89` (af2 env) | The yml adds the JAX releases index. If that wheel is no longer hosted, use `pip install "jax[cuda12]==0.4.26"` inside the env. |
| `jax.devices()` prints only `CpuDevice` (colabfold or af2 env) | `conda run -n colabfold pip install "jax[cuda12]==0.5.3"` or `conda run -n af2 pip install "jax[cuda12]==0.4.26"`. GPU visibility is mandatory: CPU fallback silently makes AF2/ColabFold 50× slower. |
| `torch.cuda.is_available()` is `False` | The env's torch build doesn't match the driver. Check `nvidia-smi` for the driver's CUDA version and install the matching torch wheel of the **same torch version**. |
| A failed half-built env | `conda env remove -n <env>` and re-run `01_install.sh envs`. |

The final lines of `01_install.sh envs` print GPU visibility for chai1 (torch), colabfold
(jax) and af2 (jax). All three must show the GPU.

## Step 2: Download databases (needs the person's OK; 1–3 days)

Tell the person: *"The next step downloads about 4.2 TB of sequence databases to
`<DB_ROOT>`. It takes one to three days and can be resumed if interrupted. OK to start?"*

After they say yes:

```bash
tmux new -d -s dbs 'bash reproduction/scripts/02_download_databases.sh --yes-download-4tb all'
```

Monitor with `tail -f reproduction_output/logs/db_colabfold.log` (then `db_alphafold.log`).
Both sub-steps resume if re-run. If one source fails repeatedly (e.g. a mirror is down),
run the other with `... --yes-download-4tb colabfold` or `... alphafold` and retry later.

**While waiting**, do step 3. Don't start step 4 until the downloads finish.

## Step 3: Targets and reference structures (2 min)

```bash
bash reproduction/scripts/03_prepare_targets.sh
```

**Success:** `25 mmCIFs cached` (or more).

When the downloads have finished:

```bash
bash reproduction/scripts/00_check_prereqs.sh
```

**Success:** `0 FAIL`. WARNs about weights are expected; step 4 downloads them.

## Step 4: Smoke test (1–2 h)

```bash
tmux new -d -s smoke 'bash reproduction/scripts/04_smoke_test.sh > reproduction_output/logs/smoke_console.log 2>&1'
```

This runs target T1104 through all 8 models, including the full AF2 database search, then
combines, builds references and scores it. On first use every model also downloads its
weights (~30 GB total) into `weights/`.

**Success:** the console log ends with `SMOKE TEST: PASS`, and the per-model table shows
all 8 models. Check progress in `reproduction_output/logs/smoke.log`; per-model logs are
in `results/repro_smoke_*/logs/T1104_<model>.log`.

If a model fails, open its per-model log. The runner's error is near the end. Typical fixes:

| Model log shows | Fix |
|---|---|
| `CUDA out of memory` | Another process is on the GPU (`nvidia-smi`), or the card is < 24 GB. |
| `COLABFOLD_DB does not exist` / `not executable` | Fix `COLABFOLD_DB` / `COLABFOLD_MMSEQS` in `config.env`. |
| colabfold_search error mentioning GPU / `.idx` | DB was not built with `GPU=1`. Re-run step 2 for colabfold. |
| openfold/boltz2/protenix: `SHARED_MSA_A3M_FILE=<missing>` | ColabFold failed first; fix ColabFold. These three reuse its MSA. |
| af2: HHblits/jackhmmer not found | `OPENFOLD_BIN` must point at the `openfold` env's `bin/` (left empty, it is auto-detected). |
| af2: HHblits BFD failure | Handled automatically (query-only-BFD fallback, as in the reference). Only a failure *after* the retry needs attention. |
| protenix: checkpoint download / name error | Keep `PROTENIX_MODEL_NAME=protenix_base_default_v1.0.0`. If auto-download fails, get that checkpoint from the Protenix GitHub release and place it at `weights/protenix/checkpoint/protenix_base_default_v1.0.0.pt`. |
| weight download timeouts | Re-run the smoke test. Downloads resume or restart cleanly. |

The smoke test deletes and recreates only `results/repro_smoke_*`, so re-running is safe.

Report the smoke result and the per-model runtimes to the person
(`results/repro_smoke_combine/metadata/prediction_manifest.csv`, column
`total_runtime_sec`). They give a first idea of how this machine compares with the reference.

## Step 5: The three replicates (needs the person's OK; ~70 h)

Tell the person: *"The smoke test passed. The full benchmark is 3 replicates × 45 targets ×
8 models. Expect about 37 h for replicate 1 (it includes AF2's database search) and about
17 h each for replicates 2 and 3, roughly 3 days in total, on hardware like the reference
(1 × RTX A5000). Nothing else should run on this machine meanwhile. OK to start?"*

After they say yes:

```bash
tmux new -d -s bench 'bash reproduction/scripts/05_run_replicate.sh all > reproduction_output/logs/replicates_console.log 2>&1'
```

To monitor, check every few hours rather than continuously:

```bash
tail -5 reproduction_output/logs/rep1.log          # current phase + gate results
grep -h GATE reproduction_output/logs/rep*.log      # per-group success rates
nvidia-smi                                           # GPU busy and healthy?
```

Each replicate runs its 3 model groups in this order: msa-free (chai1, esmfold, omegafold),
then colabfold (colabfold, boltz2, openfold, protenix), then af2. After that come combine,
references and scoring. After each group, a **gate** requires ≥ 90 % successful predictions.
If a gate fails, the script stops before wasting hours.

**If it stops:**

1. Read the end of `reproduction_output/logs/<rep>.log`. The gate line lists the failed
   `target/model` pairs.
2. Look at those pairs' logs in `results/repro_<rep>_<group>/logs/`.
3. **GPU fault pattern:** `CUDA error: unspecified launch failure`, then every later
   prediction fails, then `nvidia-smi` can't read the card. A hung GPU can't be reset in
   software and poisons CUDA for *all* GPUs. Pinning another GPU won't help. Tell the
   person the machine needs a **reboot**, and suggest pinning a different `GPU` afterwards.
4. Once the cause is fixed, **re-run the same command**. A replicate resumes: finished
   predictions are kept, and only failed ones re-run. `all` re-enters finished replicates
   quickly, because everything resumes.

Re-running a single replicate: `bash reproduction/scripts/05_run_replicate.sh rep2`.
Replicates 2 and 3 need replicate 1's AF2 output (`results/repro_rep1_af2/`), so **never
delete it**.

**Success per replicate:** its log ends with `===== repN: DONE` and a table of 8 models,
each with `45` targets ok.

## Step 6: Report (2 min)

```bash
bash reproduction/scripts/06_report.sh
```

**Success:** exit code 0 and `COMPARISON.md` ends with `Overall accuracy verdict: PASS`.

### Interpreting the comparison

- **All PASS:** the reproduction succeeded.
- **WARN for boltz2 / chai1 / protenix / openfold:** these models sample stochastically
  and are unseeded. A WARN is within plausible run-to-run variation, so mention it but
  don't treat it as a failure.
- **FAIL:** first check for a setup cause before calling it a scientific discrepancy:
  - Wrong model version or checkpoint? Compare `metadata.json` in a prediction folder
    (e.g. Protenix `model_name` must be `protenix_base_default_v1.0.0`).
  - A model ran on CPU? Its inference runtime will be 10–50× the reference in `COMPARISON.md`.
  - Deterministic models (esmfold/omegafold) off on many targets? That points to an
    environment difference (torch/CUDA version), not randomness.
  - AF2 noticeably *better* than the reference? Check for template leakage from a newer
    `pdb_mmcif` snapshot: inspect `template_domain_names` in
    `results/repro_rep1_af2/predictions/<target>/af2/af2_features/features.pkl` for the
    target's own PDB ID (listed in `reproduction/reference/casp15_casp16_targets_45.csv`).
- **Cost ratios** are informational. Different hardware gives different numbers. Point out
  whether the *ranking* of models by cost matches the reference.

## Step 7 (optional): AlphaFold2 with an MMseqs2 MSA (`af2_mmseqs2`, the 9th model)

Do this only after step 6 passes, and only if the person wants it. The published results
include `af2_mmseqs2` as a 9th model (added 2026-10-24 to the same three replicates), so
the reference has numbers for it. It answers a question the 8-model benchmark leaves open.

### Why it is needed

ColabFold and OpenFold share AlphaFold2's weights, but **neither one is AF2 with a
different MSA**. Comparing them with `af2` changes several things at once:

| | `af2` | `colabfold` | `openfold` |
|---|---|---|---|
| Code | Official DeepMind AF2 (JAX) | ColabFold's modified fork (`alphafold-colabfold`) | Independent PyTorch reimplementation |
| Weights | `params_model_1` | `model_1_ptm` | AF2 `params_model_1`, loaded into OpenFold |
| MSA | jackhmmer/HHblits on the AF2 databases | GPU-MMseqs2 (UniRef30 2302 + ColabFold env DB) | the same MMseqs2 A3M as ColabFold |
| Templates | yes (pdb70) | no | effectively none |

The benchmark runs official AF2 with its own MSA and templates, while every other MSA model
uses the shared MMseqs2 MSA and no templates. The `af2_mmseqs2` variant runs **official AF2
the same way as the others**: the same DeepMind code, `params_model_1` weights and seed as
`af2`, on the shared ColabFold/MMseqs2 A3M and **without templates**. It is the
official-AF2 counterpart of ColabFold as run here. Against `af2`, it shows what the
cheaper GPU MSA path costs or gains for AF2. Against `colabfold`/`openfold`, what remains is
code and weights only.

### How it works

1. **Build features, don't search.** `scripts/build_af2_mmseqs2_features.py` (run in the
   `af2` env) builds each target's `features.pkl` from scratch, with AF2's own
   functions and no database search:
   - sequence features from the target FASTA (`pipeline.make_sequence_features`);
   - MSA features from the A3M the replicate's openfold consumed
     (`parsers.parse_a3m` + `pipeline.make_msa_features`);
   - empty template features, exactly what AF2 produces when HHsearch finds no hit.
     T1129s2 in the reference `af2` run had 0 templates and ran normally.
2. **Inference through the normal AF2 path.** `af2_mmseqs2` is a model label in
   `scripts/run_manifest_predictions.sh`. It is mapped to `runners/run_af2.sh` with the
   prebuilt features, and it never falls back to a database search. It uses the same
   `AF2_RANDOM_SEED` as that replicate's `af2`. `scripts/run_af2_mmseqs2.sh` drives one
   replicate end to end.
3. **Cost.** `af2_mmseqs2` records no MSA stage, so like boltz2 it is charged that
   replicate's ColabFold MSA build cost
   (`fix_boltz2_shared_msa_attribution.py --model af2_mmseqs2`).
4. **Side-by-side scoring.** af2, af2_mmseqs2, colabfold and openfold are copied into
   `results/repro_af2_mmseqs2_score_<rep>/` and scored there for `AF2_MMSEQS2.md`.
5. **9-model replicate folder.** `scripts/add_af2_mmseqs2_to_combine.py` copies
   `results/repro_<rep>_combine/` to `results/repro_<rep>_combine9/` and adds `af2_mmseqs2`
   as a shared-MSA consumer, so its total cost = that replicate's ColabFold MSA build + AF2
   inference; the whole-benchmark total still counts the MSA once. The copy is re-scored.
   `results/repro_<rep>_combine/` is not modified. `07 ... all` finishes by re-running
   `06_report.sh`, which uses the `combine9` folders once every replicate has one, so
   `RESULTS.md` and `COMPARISON.md` then cover 9 models.

### Run it

```bash
tmux new -s af2mm 'bash reproduction/scripts/07_af2_mmseqs2.sh all'   # ~1.7 h GPU per replicate
```

Or run `07_af2_mmseqs2.sh rep1`, then `rep2`, then `rep3`, and then
`07_af2_mmseqs2.sh report` and `06_report.sh`. It is resumable: finished predictions are kept.

Ask the person before starting. It is ~5 h of GPU time, and nothing else may run during it.

### Validation that is built in

- **Plumbing check.** Before running, the script rebuilds every target's sequence and MSA
  features from rep1 `af2`'s **own** FASTA and uniref90/BFD/MGnify files with the same code.
  It requires them to be bit-identical to that `features.pkl`, and stops if any target
  differs. On the reference run, all 45 targets (including the two BFD-fallback targets) are
  IDENTICAL, so the feature code itself introduces no difference.
- Each built feature set has a `msa_provenance.json`. It records the A3M used (with md5)
  and its depth (`num_alignments`). The report puts it next to AF2's own MSA depth and
  template count. Shallow MSAs and lost templates explain most accuracy drops.

### What to report

`reproduction_output/AF2_MMSEQS2.md` has everything below. Summarize it for the person:

- Mean ± std across replicates of lDDT-Cα, TM-score, GDT_TS and Cα-RMSD for
  `af2_mmseqs2`, next to `af2`, `colabfold` and `openfold`.
- The **paired** per-target difference `af2_mmseqs2 − af2` (mean, std, and how many targets
  improve or worsen), because the two share everything except the MSA.
- Cost: MSA build time/energy for MMseqs2 (≈ 6.5 h / 45 targets in the reference) vs
  jackhmmer/HHblits (≈ 19.8 h, n=1). This is the cost side of the same comparison.
- One sentence that answers the question: *how much accuracy does AF2 lose or gain with the
  ~3× cheaper GPU-MMseqs2 MSA?*
- The `af2_mmseqs2` verdict in `COMPARISON.md`. Reference: 0.8752 ± 0.0014 lDDT-Cα; paired
  difference to `af2` +0.0079 ± 0.0359 (much of it from T1266); total 8.27 ± 0.17 h per
  replicate (6.55 h MSA + 1.72 h inference).

## Final report to the person

Write it in plain language, at most one screen:

1. Whether the reproduction succeeded (the verdict), in one sentence.
2. The accuracy table from `reproduction_output/RESULTS.md`, next to the reference values.
3. Cost: total machine time used, and how this machine's speed compares with the reference.
4. Anything you had to change from the defaults (env pins, GPU swaps, reruns), from `AGENT_LOG.md`.
5. Where the files are: `reproduction_output/` for summaries, `results/repro_rep*_combine/`
   for structures and per-target scores.

## Things that look like bugs but are not

- **openfold, boltz2 and protenix total runtimes are almost equal to colabfold's.** They are
  charged the shared MSA that colabfold built. This is intended ("attributed cost"). Never
  sum per-model totals; the whole-benchmark table counts the MSA once.
- **AF2 costs ~20 h in replicate 1 and ~1.7 h in replicates 2–3.** Replicates 2–3 reuse rep1's
  MSA features by design. Its MSA cost is n=1.
- **`msa_build_included_in_runtime` says `false` for openfold/protenix** even though their
  totals include the MSA. This is a known stale column, so don't "fix" totals based on it.
- **esmfold/omegafold show ± 0.0000.** They are deterministic, so this is correct.
- **Energy differs a lot between machines while runtime is similar.** CodeCarbon's CPU
  power estimate depends on what counters the machine exposes.

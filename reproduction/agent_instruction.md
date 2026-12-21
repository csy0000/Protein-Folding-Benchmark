# Agent instructions: reproduce the protein-folding benchmark

You are a coding agent (e.g. Claude Code) helping a person who has **no experience with
protein-structure software** reproduce this benchmark. Your goal is to make
`reproduction_output/RESULTS.md` and `reproduction_output/COMPARISON.md` exist, with
`COMPARISON.md` ending in **Overall accuracy verdict: PASS** *and* **Measurement setup:
PASS**, and then explain the outcome to the person in plain language.

Both verdicts matter. The first says the structures are right; the second says the energy
numbers were recorded the way the published ones were (CodeCarbon 3.2.3, `tracking_mode=
process`, grid KOR, Intel RAPL readable). A run that passes only the first has valid
structures and meaningless energy figures.

Everything needed is already scripted in `reproduction/scripts/`. Your job is to run the
scripts in order, check each one's success criterion, fix environment problems, and keep
the person informed. **Do not write a new pipeline, and do not edit the benchmark's
`scripts/` or `runners/`** unless a step below tells you to. The published numbers came
from that exact code.

Read `reproduction/README.md` once for context before starting.

---

## Ground rules

1. **Ask before anything expensive or irreversible.** Before each of these, get an explicit yes:
   - the MSA source (step 0): the person chooses, never you;
   - starting the 4.2 TB database download (step 2B, `MSA_SOURCE=build` only);
   - starting the rounds (step 5: ~35 h of exclusive machine time with precomputed
     MSAs, ~127 h when building them);
   - using `sudo`, installing system packages, or touching the NVIDIA driver;
   - deleting anything outside `reproduction_output/` and `results/repro_*`.
2. **One GPU job at a time.** Never run two rounds, or a round and the smoke test,
   concurrently, and don't run other GPU or CPU-heavy work while a round is running. Cost
   is part of what is measured, and in `process` mode CodeCarbon still reads the whole CPU
   package from RAPL, so a neighbouring job lands in the person's numbers.
   **Never reboot the machine during a round**, and remember that rebooting resets the RAPL
   permission (see step 1).
3. **Never edit `reproduction/reference/`.** It holds the reference answers, generated
   from the published rounds by `reproduction/scripts/make_reference.py`.
4. **Never change a protocol setting to make something pass.** CodeCarbon's version,
   `tracking_mode`, the grid, the sampling interval, `AF2_EXTERNAL_TRACKER` and OpenFold's
   weights define protocol v1. `protocol/lib.sh` refuses to take them from this kit, and
   `06_report.sh` fails if the recorded values differ. If one of them cannot be satisfied,
   say so to the person; do not work around it.
4. **Long jobs go in `tmux` (or `nohup`)** so they survive your session ending. Check on
   them by reading their logs; don't keep a foreground command attached for hours.
5. **Report honestly.** If a step fails, say which step, quote the error, and say what you
   tried. Don't present partial results as complete.
6. **Keep a short running log** for the person in `reproduction_output/AGENT_LOG.md`: date,
   step, command, outcome, any fix you applied. They will need it if something has to be
   debugged later.

## Step 0: Choose the MSA source (ask the person), then configure

Six of the nine models need a multiple sequence alignment (MSA) per target, and building
those MSAs is what needs the big sequence databases. The published MSAs can be reused
instead. **Before anything else, ask the person which they want.** Don't choose for them,
and don't start a download before they answer. Ask in these words (adapt the language,
keep the numbers):

> *"Before we start, one choice: where should the MSAs (the sequence alignments six of the
> models need) come from?*
>
> ***A. Reuse the published MSAs (recommended unless you want to measure the MSA cost
> yourself).*** *We download a ~480 MB package (6.2 GB unpacked) with the exact MSAs the
> published run used, plus the 5.3 GB AlphaFold2 weights. No sequence databases, no MSA
> search. The MSA cost in the results is the published measurement, not this machine's:*
>
> | *MSA* | *Runtime* | *Energy* | *CO₂* |
> |---|---:|---:|---:|
> | *ColabFold/MMseqs2 (per round)* | *10.37 ± 0.05 h* | *1,097 ± 9 Wh* | *472 ± 4 g* |
> | *Official AlphaFold2 search (per round)* | *20.43 ± 0.04 h* | *2,455 ± 4 Wh* | *1,057 ± 2 g* |
>
> *Accuracy is fully reproduced, and inference runtime, energy and CO₂ are measured on
> this machine. Setup takes about an hour and the three rounds about 35 h.*
>
> ***B. Build the MSAs from the sequence databases, like the reference run.*** *We download
> ~4.2 TB of databases (1–3 days, needs ≥ 4.5 TB free disk and ≥ 128 GB RAM), and the
> rounds take about 127 h (~42 h each) because each includes the ~20 h AlphaFold2
> search and a ~10 h MMseqs2 search. The MSA cost is then measured on this machine too,
> and the run uses the published driver itself rather than a stand-in.*
>
> *Which do you prefer?"*

Write the answer into `reproduction/config.env` as `MSA_SOURCE=precomputed` (A) or
`MSA_SOURCE=build` (B), and note it in `AGENT_LOG.md`. Every script refuses to run while
`MSA_SOURCE` is empty. Both paths run the same model code on the same MSAs: the MMseqs2
search returned byte-identical A3Ms in all three published rounds, so option A feeds
the models exactly what option B would.

The choice also decides **what runs** in step 5:

- **B (`build`)** runs `protocol/run_round.sh`, the published driver, with this machine's
  paths handed to it through `reproduction_output/protocol_site.env`. All 9 models, three
  serial steps, ~42 h per round. Step 7 is then skipped.
- **A (`precomputed`)** runs this kit's own inference driver, because protocol steps 1 and
  2 *are* the two searches option A skips. 8 models in step 5; step 7 adds the 9th and is
  **required**, not optional.

```bash
cp reproduction/scripts/config.env.example reproduction/config.env
```

Edit `reproduction/config.env` together with the person:

| Variable | How to choose it |
|---|---|
| `MSA_SOURCE` | `precomputed` or `build`, from the person's answer above. |
| `PRECOMPUTED_MSA_DIR`, `PRECOMPUTED_MSA_URL`, `PRECOMPUTED_MSA_SHA256` | Option A only. Keep the shipped URL and checksum. Put the directory on any disk with ≥ 3 GB free. |
| `DB_ROOT` | Option B: a directory on a disk with **≥ 4.5 TB free**, outside the repo (check with `df -h`). Option A: any disk with ≥ 10 GB free; only the AlphaFold2 weights go there. |
| `COLABFOLD_MMSEQS` | Where the MMseqs2 binary will be installed, e.g. `$HOME/software/mmseqs/bin/mmseqs`. Step 1 installs it there. |
| `GPU` | Index of the GPU to use (`nvidia-smi` lists them). Pick a healthy card with ≥ 24 GB that nobody else uses. |
| everything else | **Leave as is.** The "Measurement protocol v1" block pins the run to the reference and `06_report.sh` checks it. |

Then run:

```bash
bash reproduction/scripts/00_check_prereqs.sh --stage install
```

Expected now: FAILs for missing envs/repos/binaries, which step 1 fixes. **Stop and talk to
the person** if any of these FAIL, since you cannot fix them yourself:

- `nvidia-smi` fails: the NVIDIA driver is missing or broken and needs an administrator.
- GPU memory is below 20 GB: the benchmark may not fit, so they should decide whether to go on.
- RAM is below 128 GB (option B only): AF2's search and MMseqs2 will likely fail or swap.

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

`01_install.sh` is idempotent and takes step names (`repos envs codecarbon openfold-weights
tmscore mmseqs`), so after fixing a problem, re-run only the failed step.

Two of those steps exist for protocol v1 and must not be skipped:

- `codecarbon` pins **CodeCarbon 3.2.3** in `folding-benchmark`, `af2` and `colabfold`
  (saving each env's `pip freeze` first). Other versions obtain CPU energy differently —
  RAPL counter versus TDP estimate — so mixing them makes the energy columns incomparable.
- `openfold-weights` downloads OpenFold's **own** `finetuning_ptm_2.pt` (375 MB) and
  verifies its SHA-256. OpenFold must not run AlphaFold2's `params_model_1.npz`; that
  changes its accuracy.

### Make the RAPL counters readable (needs `sudo`, once per boot)

CodeCarbon measures CPU energy from Intel RAPL. The counters are root-only after every
reboot, and without them CodeCarbon silently **estimates** CPU energy from TDP instead,
which is not the quantity the reference reports. Ask the person to run (or to approve):

```bash
sudo chmod o+r /sys/class/powercap/intel-rapl:*/energy_uj
```

`00_check_prereqs.sh` FAILs without it, and so does the protocol's own preflight. It resets
at every reboot, so re-run it after any restart — and never reboot during a round.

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

## Step 2: Get the MSA inputs

### 2A. `MSA_SOURCE=precomputed` (minutes to an hour)

```bash
bash reproduction/scripts/02_download_databases.sh precomputed
```

This downloads the package (177 MB, hosted on Google Drive; the shipped
`PRECOMPUTED_MSA_URL` is its direct-download link) from `PRECOMPUTED_MSA_URL`, checks the tarball against
`PRECOMPUTED_MSA_SHA256`, unpacks it into `PRECOMPUTED_MSA_DIR`, checks every file against
the package's `SHA256SUMS`, and then downloads the AlphaFold2 weights into
`${AF2_DATA_DIR}/params`. It needs `wget` and `aria2c`.

**Success:** `Precomputed MSAs verified: 45 MMseqs2 A3Ms, 135 AF2 feature sets` (45 with the
older v1 package) and a
`params_model_1.npz` under `${AF2_DATA_DIR}/params`.

If the download fails or yields an HTML page instead of a gzip archive, fetch the package by
hand from https://drive.google.com/file/d/1pt8Fnr8DrkWra5tDtMM0QZAecGxri0_h/view, save it
as `$(dirname PRECOMPUTED_MSA_DIR)/precomputed_msas_v1.tar.gz`, and re-run the command (it
resumes from that file and still checks its SHA-256). If `PRECOMPUTED_MSA_URL` is empty, ask
the person where the package is. A copy that has
already been unpacked so that `${PRECOMPUTED_MSA_DIR}/SHA256SUMS` exists is also accepted;
the same command then only verifies it. A checksum mismatch means a corrupt download:
delete the tarball and the directory and re-run.

### 2B. `MSA_SOURCE=build` (needs the person's OK; 1–3 days)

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

When the downloads have finished, run the full preflight:

```bash
bash reproduction/scripts/00_check_prereqs.sh
```

**Success:** `0 FAIL`. WARNs about weights are expected; step 4 downloads them. With
`MSA_SOURCE=precomputed`, WARNs about MMseqs2 and jackhmmer/HHblits are expected too: only
the database search uses them.

The `== Measurement protocol v1` block must be all PASS: CodeCarbon 3.2.3 in all three
envs, RAPL readable, `tracking_mode=process`, grid KOR, the AF2 external tracker enabled,
and OpenFold's own weights present. **Do not continue with a FAIL there.** The round would
still produce structures, but its energy numbers could not be compared with the reference,
and you would only find out ~42 h later.

## Step 4: Smoke test (1–2 h)

```bash
tmux new -d -s smoke 'bash reproduction/scripts/04_smoke_test.sh > reproduction_output/logs/smoke_console.log 2>&1'
```

This runs target T1104 through every model, then combines, builds references and scores
it. With `MSA_SOURCE=build` it goes through the real protocol driver and includes the full
AF2 database search, a MMseqs2 search and all 9 models; with `precomputed` both searches
are replaced by the package's MSAs, the smoke test is much quicker, and it covers the 8
models step 5 runs (`af2_mmseqs2` is reported as `skipped (step 7)`, which is not a
failure). On first use every model also downloads its weights (~30 GB total) into
`weights/`.

**Success:** the console log ends with `SMOKE TEST: PASS`. Check progress in
`reproduction_output/logs/smoke.log`; per-model logs are in
`results/repro_smoke_*/logs/T1104_<model>.log` (`precomputed`) or under
`results/repro_protocol/smoke/` (`build`).

If a model fails, open its per-model log. The runner's error is near the end. Typical fixes:

| Model log shows | Fix |
|---|---|
| `CUDA out of memory` | Another process is on the GPU (`nvidia-smi`), or the card is < 24 GB. |
| `COLABFOLD_DB does not exist` / `not executable` | Fix `COLABFOLD_DB` / `COLABFOLD_MMSEQS` in `config.env`. |
| colabfold_search error mentioning GPU / `.idx` | DB was not built with `GPU=1`. Re-run step 2 for colabfold. |
| openfold/boltz2/protenix: `SHARED_MSA_A3M_FILE=<missing>` | ColabFold failed first; fix ColabFold. These three reuse its MSA. |
| colabfold: `COLABFOLD_PRECOMPUTED_A3M is not a non-empty file` | Precomputed package missing or incomplete. Re-run `02_download_databases.sh precomputed`. |
| af2 (precomputed): `running full MSA search`, then jackhmmer errors | The package has no `features.pkl` for that target. Re-run `02_download_databases.sh precomputed`; never let it search. |
| af2: HHblits/jackhmmer not found | `OPENFOLD_BIN` must point at the `openfold` env's `bin/` (left empty, it is auto-detected). |
| af2: HHblits BFD failure | Handled automatically (query-only-BFD fallback, as in the reference). Only a failure *after* the retry needs attention. |
| protenix: checkpoint download / name error | Keep `PROTENIX_MODEL_NAME=protenix_base_default_v1.0.0`. If auto-download fails, get that checkpoint from the Protenix GitHub release and place it at `weights/protenix/checkpoint/protenix_base_default_v1.0.0.pt`. |
| weight download timeouts | Re-run the smoke test. Downloads resume or restart cleanly. |

The smoke test deletes and recreates only `results/repro_smoke_*`, so re-running is safe.

Report the smoke result and the per-model runtimes to the person. The deliverable path is
printed by the script as `Smoke deliverable: <dir>`; the runtimes are in that directory's
`metadata/prediction_manifest.csv`, column `total_runtime_sec`. They give a first idea of
how this machine compares with the reference.

## Step 5: The three rounds (needs the person's OK; ~35 h precomputed, ~127 h build)

Tell the person (numbers for hardware like the reference, 1 × RTX A5000):

- `MSA_SOURCE=precomputed`: *"The smoke test passed. The full benchmark is 3 rounds × 45
  targets. With the precomputed MSAs, each round takes about 10–11 h, about 35 h in total
  including the 9th model. Nothing else should run on this machine meanwhile, and the
  machine must not be rebooted. OK to start?"*
- `MSA_SOURCE=build`: *"The smoke test passed. The full benchmark is 3 rounds × 45
  targets × 9 models. Expect about 42 h per round (each includes AF2's ~20 h database
  search and a ~10 h MMseqs2 search), roughly 5.5 days in total. Nothing else should run
  on this machine meanwhile, and the machine must not be rebooted. OK to start?"*

After they say yes:

```bash
tmux new -d -s bench 'bash reproduction/scripts/05_run_replicate.sh all > reproduction_output/logs/replicates_console.log 2>&1'
```

To monitor, check every few hours rather than continuously:

```bash
tail -5 reproduction_output/logs/rep1.log           # current phase
nvidia-smi                                           # GPU busy and healthy?
# MSA_SOURCE=build:
cat results/repro_protocol/rep1/status               # which protocol step is running
cat results/repro_protocol/rep1/step_times.csv       # finished steps
# MSA_SOURCE=precomputed:
grep -h GATE reproduction_output/logs/rep*.log       # per-group success rates
```

**With `MSA_SOURCE=build`,** each round is `protocol/run_round.sh`: step 1 (MMseqs2 MSA,
~10 h) → step 2 (AF2 search → `features.pkl`, ~20 h) → step 3 (all 9 models' inference,
combine, references, scoring, ~12 h) → step 4 (summary). It stops at the first failed step
and writes the reason to `results/repro_protocol/<rep>/status`. Before each step it re-checks
that RAPL is readable, that every env still has CodeCarbon 3.2.3, and that the GPUs are idle.

**With `MSA_SOURCE=precomputed`,** each round runs 3 model groups in this order: msa-free
(chai1, esmfold, omegafold), then colabfold (colabfold, boltz2, openfold, protenix), then
af2; then combine, references and scoring. After each group a **gate** requires ≥ 90 %
successful predictions, so a bad run stops before wasting hours.

**If it stops:**

1. Read the end of `reproduction_output/logs/<rep>.log`, and with `build` also
   `results/repro_protocol/<rep>/status`. With `precomputed` the gate line lists the failed
   `target/model` pairs.
2. Look at those pairs' logs: `results/repro_<rep>_<group>/logs/` (`precomputed`) or
   `results/repro_protocol/<rep>/0*/logs/` (`build`).
3. **GPU fault pattern:** `CUDA error: unspecified launch failure`, then every later
   prediction fails, then `nvidia-smi` can't read the card. A hung GPU can't be reset in
   software and poisons CUDA for *all* GPUs. Pinning another GPU won't help. Tell the
   person the machine needs a **reboot**, and suggest pinning a different `GPU` afterwards.
   After any reboot, re-apply the RAPL permission (step 1) before restarting.

**Restarting differs by mode, and this matters:**

- `precomputed` **resumes**: re-run the same command. Finished predictions are kept and
  only failed ones re-run; `all` re-enters finished rounds quickly.
- `build` does **not resume**. Every protocol step refuses to write into a directory that
  already holds results, so a round that died partway must be moved aside and restarted
  from the beginning:

  ```bash
  mv results/repro_protocol/rep2 results/repro_protocol/rep2.partial.$(date +%Y%m%d_%H%M%S)
  bash reproduction/scripts/05_run_replicate.sh rep2
  ```

  `05_run_replicate.sh` refuses to start rather than half-overwriting, and tells you this.
  A *finished* round is skipped, so re-running `all` is safe. Tell the person before
  discarding a partial round: with `build` that is up to 42 h of machine time.

With `precomputed`, every round reads AF2's features from the package.

**Success per round:** its log ends with `===== repN: DONE -> <deliverable>`. With `build`,
`results/repro_protocol/<rep>/status` reads `repN: COMPLETE` and
`results/repro_protocol/<rep>/summary/summary.md` exists.

## Step 6: Report (2 min)

```bash
bash reproduction/scripts/06_report.sh
```

**Success:** exit code 0, and `COMPARISON.md` ends with **both** `Overall accuracy
verdict: PASS` and `Measurement setup: PASS`.

The "Measurement setup (CodeCarbon)" section lists every distinct combination of CodeCarbon
version, `tracking_mode` and grid found in the run's own CSVs. It must show one row,
`3.2.3 / process / KOR`, covering every stage. Any other row means some stage was recorded
by a different method, so its energy cannot be compared with the reference; the script then
exits 1. Do not paper over it — find which env drifted (`bash protocol/00_setup_codecarbon.sh`)
and re-run the affected round.
With `MSA_SOURCE=precomputed`, `COMPARISON.md` also has a section "MSA build cost
(precomputed MSAs)". It must say that all MSA build costs equal the published values; a
mismatch is a pipeline problem (the script then exits 1), not a hardware difference.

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
- **Precomputed MSAs:** the MSA build parts of every total (and the "MSA build" rows of
  the stage table) are the published numbers by construction. Compare this machine only on
  inference. Say this explicitly in the final report, because the whole-benchmark totals
  still include the published MSA hours that this machine did not spend.

## Step 7 (`MSA_SOURCE=precomputed` only, and required): AlphaFold2 with an MMseqs2 MSA

`af2_mmseqs2` is the benchmark's 9th model and the reference reports it, so a `precomputed`
reproduction is **not complete without this step** — run it after step 5, then re-run
step 6. It is not optional, and `06_report.sh` warns when a round has only 8 models.

**With `MSA_SOURCE=build`, skip this step entirely.** Every protocol round already runs all
9 models, and `07_af2_mmseqs2.sh` refuses to start in that mode rather than double-counting
`af2_mmseqs2`. Go straight from step 5 to step 6.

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
   - MSA features from the A3M the round's openfold consumed
     (`parsers.parse_a3m` + `pipeline.make_msa_features`);
   - empty template features, exactly what AF2 produces when HHsearch finds no hit.
     T1129s2 in the reference `af2` run had 0 templates and ran normally.
2. **Inference through the normal AF2 path.** `af2_mmseqs2` is a model label in
   `scripts/run_manifest_predictions.sh`. It is mapped to `runners/run_af2.sh` with the
   prebuilt features, and it never falls back to a database search. It uses the same
   `AF2_RANDOM_SEED` as that round's `af2`. `scripts/run_af2_mmseqs2.sh` drives one
   round end to end.
3. **Cost.** `af2_mmseqs2` records no MSA stage, so like boltz2 it is charged that
   round's ColabFold MSA build cost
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
tmux new -s af2mm 'bash reproduction/scripts/07_af2_mmseqs2.sh all'   # ~1.8 h GPU per round
```

Or run `07_af2_mmseqs2.sh rep1`, then `rep2`, then `rep3`, and then
`07_af2_mmseqs2.sh report` and `06_report.sh`. It is resumable: finished predictions are kept.

Ask the person before starting. It is ~5.5 h of GPU time, and nothing else may run during it.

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
- Cost: MSA build time/energy for MMseqs2 (10.37 ± 0.05 h per round over the 45 targets in
  the reference) vs AF2's own jackhmmer/HHblits search (20.43 ± 0.04 h). This is the cost
  side of the same comparison. (With precomputed MSAs these are the published values.)
- One sentence that answers the question: *how much accuracy does AF2 lose or gain with the
  ~3× cheaper GPU-MMseqs2 MSA?*
- The `af2_mmseqs2` verdict in `COMPARISON.md`. Reference (n=3): 0.8752 ± 0.0014 lDDT-Cα
  against `af2`'s 0.8652 ± 0.0022; paired per-target difference +0.0100 ± 0.0463 over 135
  (round, target) pairs, better on 71 and worse on 64, so the spread is far larger than the
  mean shift; total 12.14 ± 0.05 h per round (10.37 h MSA + 1.78 h inference) against
  `af2`'s 22.21 ± 0.04 h (20.43 h MSA + 1.78 h inference). Same inference cost, about half
  the MSA cost.

## Final report to the person

Write it in plain language, at most one screen:

1. Whether the reproduction succeeded (the verdict), in one sentence.
2. The accuracy table from `reproduction_output/RESULTS.md`, next to the reference values.
3. Cost: total machine time used, and how this machine's speed compares with the reference.
   With precomputed MSAs, say that MSA cost is the published measurement and only
   inference was measured here.
4. Anything you had to change from the defaults (env pins, GPU swaps, reruns), from `AGENT_LOG.md`.
5. Where the files are: `reproduction_output/` for summaries, and for structures and
   per-target scores either
   `results/repro_protocol/<rep>/03_inference/*_combine-9models-gpu_<rep>/` (`build`, which
   also has that round's own `summary/` and its 5 s `rapl.csv` / `gpu_power.csv` logs) or
   `results/repro_<rep>_combine9/` (`precomputed`).

## Things that look like bugs but are not

- **openfold, boltz2 and protenix total runtimes are almost equal to colabfold's.** They are
  charged the shared MSA that colabfold built. This is intended ("attributed cost"). Never
  sum per-model totals; the whole-benchmark table counts the MSA once.
- **With precomputed MSAs, AF2 shows ~22 h per round although it ran for ~1.8 h.** Each
  round is charged that round's published ~20 h search (`msa_cost_source` in its
  `metadata.json`). With the older v1 package, which has only round 1's search, every
  round loads and is charged that one.
- **With precomputed MSAs, colabfold's metadata says `msa_reused: false`.** It is accounted
  as the MSA builder (charged the published build cost), so the shared MSA is still counted
  once in the whole-benchmark totals. `msa_precomputed: true` and `msa_cost_source` in its
  `metadata.json` record where the cost came from.
- **`msa_build_included_in_runtime` says `false` for openfold/protenix** even though their
  totals include the MSA. This is a known stale column, so don't "fix" totals based on it.

- **Energy differs a lot between machines while runtime is similar.** CPU energy is the
  whole RAPL package, so it depends on the CPU model and on what else the machine does.
  This is why the protocol requires an idle machine. It is a hardware difference, not a
  reproduction failure — as long as "Measurement setup" says PASS.
- **`af2`'s RAM energy looks small next to its CPU energy.** AF2's tracker runs in a
  separate idle wrapper process (`AF2_EXTERNAL_TRACKER=1`). Tracking it from inside the
  busy AF2 process is what over-counts RAM; the small number is the corrected one.
- **A round reports two "RAPL corrections" in its own `summary/`.** Protocol round 1 had
  two step-2 stages where CodeCarbon's CPU energy exceeded the round's independent 5 s RAPL
  log by a whole counter range; the summary subtracts them and lists them in
  `rapl_corrections.csv`, keeping the raw values in the `*_raw` columns. Seeing a few is
  normal; seeing them in step 3 would mean the AF2 external tracker is not active.
- **Only esmfold and omegafold show ± 0.0000.** Every other model moves between rounds; see
  the nondeterminism table in `reproduction/README.md` for the measured size.

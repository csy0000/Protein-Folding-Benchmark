#!/usr/bin/env python3
"""Aggregate runtime / energy / CO2 across benchmark replicates (mean +/- std over reps).

Every other summary in this repo takes mean/std across the 45 *targets*. This one takes
them across *runs*, which is what an error bar on a cost measurement actually needs.

Two accounting subtleties it exists to get right:

1. The ColabFold/MMseqs2 MSA is built once per rep and re-charged to boltz2, openfold and
   protenix. Summing total_runtime_sec over all rows therefore counts it 4x -- 56.9 h
   against a true 37.4 h for rep1. Per-model attributed cost is correct for comparing
   models to each other, but is NOT additive across models. Only benchmark_incremental_*
   is a defensible whole-benchmark figure.

2. A model charged the shared MSA in one rep and not another shows enormous fake variance.
   The attribution-drift check catches that before it reaches a table.

Usage:
    python scripts/06_summarize_across_reps.py \
        --run-dirs results/<TS>_combine-8models-gpu_rep2 \
                   results/<TS>_combine-8models-gpu_rep3 \
                   results/<TS>_combine-8models-gpu_rep4 \
        --msa-only-dirs results/<TS>_colabfold_msa_only_rep5 results/<TS>_colabfold_msa_only_rep6 \
        --rapl-log results/run_msa_only_reps.rapl.csv \
        --gpu-power-log results/run_msa_only_reps.gpu_power.csv

rep1 is excluded from energy: most of its models ran under CodeCarbon 3.2.7 (CPU-load
estimate) where reps 2-4 used 2.2.2 (constant), and its GPU energy is ~2x reps 2-3 even for
colabfold (same CodeCarbon version in every rep) -- unexplained; rep1 had no idle gate.
"""

import argparse
import re
import sys
from datetime import datetime
from collections import defaultdict
from pathlib import Path

import numpy as np
import pandas as pd


REPO_ROOT = Path(__file__).resolve().parent.parent

KEY = ["target_id", "model"]

# (manifest column, output prefix)
COST_METRICS = [
    ("total_runtime_sec", "total_runtime_sec"),
    ("inference_runtime_sec", "inference_runtime_sec"),
    ("msa_build_runtime_sec", "msa_build_runtime_sec"),
    ("total_energy_consumed_kwh", "total_energy_kwh"),
    ("inference_energy_consumed_kwh", "inference_energy_kwh"),
    ("total_carbon_emissions_g", "total_co2_g"),
    ("inference_carbon_emissions_g", "inference_co2_g"),
]

# Models expected to differ run-to-run. AF2 draws a random seed that drives MSA
# subsampling; measured effect is ~0.02 lDDT between seeds, vs ~1e-4 at fixed seed.
# af2_mmseqs2 is the same AF2 code with the same per-replicate seed.
#
# The rest were added after protocol v1's three rounds measured them (max per-target
# lDDT-Ca deviation across rep1-rep3): chai1 0.176, af2 0.154, openfold 0.135,
# af2_mmseqs2 0.101, boltz2 0.092, protenix 0.045, colabfold 0.007. chai1, boltz2 and
# protenix are diffusion samplers; openfold also tunes its chunk size from machine
# timing. Only esmfold and omegafold reproduce bit-identically (0.000, 0/45 targets),
# so they stay out of this list and a change in them is a real regression.
DEFAULT_NONDETERMINISTIC = "af2,af2_mmseqs2,boltz2,chai1,colabfold,openfold,protenix"

# Models allowed to change MSA builder/reuser role between reps (deliberate reuse).
DEFAULT_EXPECT_MSA_REUSE = "af2"


def mean_value(series: pd.Series) -> float:
    valid = pd.to_numeric(series, errors="coerce").dropna()
    if valid.empty:
        return np.nan
    return float(valid.mean())


def sample_std(series: pd.Series) -> float:
    valid = pd.to_numeric(series, errors="coerce").dropna()
    if len(valid) < 2:
        return np.nan
    return float(valid.std(ddof=1))


def cv(mean: float, std: float) -> float:
    if pd.isna(mean) or pd.isna(std) or mean == 0:
        return np.nan
    return float(std / mean)


def resolve(path_str: str) -> Path:
    path = Path(path_str)
    return path if path.is_absolute() else REPO_ROOT / path


def load_manifest(run_dir: Path, rep: str) -> pd.DataFrame:
    path = run_dir / "metadata" / "prediction_manifest.csv"
    if not path.is_file():
        raise SystemExit(f"Manifest not found for rep {rep}: {path}")
    df = pd.read_csv(path, low_memory=False)
    before = len(df)
    df = df.drop_duplicates(KEY, keep="last")
    if len(df) < before:
        print(f"WARNING: {rep}: dropped {before - len(df)} duplicate (target_id, model) rows",
              file=sys.stderr)
    df["rep"] = rep
    df["success_bool"] = df["success"].astype(str).str.strip().str.lower().eq("true")
    for column, _ in COST_METRICS:
        if column not in df.columns:
            df[column] = np.nan
        df[column] = pd.to_numeric(df[column], errors="coerce")
    for column in ("msa_build_carbon_emissions_g", "msa_build_energy_consumed_kwh"):
        if column not in df.columns:
            df[column] = np.nan
        df[column] = pd.to_numeric(df[column], errors="coerce")
    return df


# Manifest (energy, CO2) column pairs touched by a RAPL glitch correction, by CodeCarbon stage.
CORRECTION_COLUMNS = {
    "inference": [("inference_energy_consumed_kwh", "inference_carbon_emissions_g"),
                  ("af2_inference_energy_consumed_kwh", "af2_inference_carbon_emissions_g")],
    "msa_features": [("msa_build_energy_consumed_kwh", "msa_build_carbon_emissions_g"),
                     ("msa_feature_energy_consumed_kwh", "msa_feature_carbon_emissions_g")],
}


def load_cpu_corrections(specs: list[str]) -> dict[str, pd.DataFrame]:
    """rep=path pairs -> that round's rapl_corrections.csv (protocol/04_summarize.py)."""
    out = {}
    for spec in specs:
        rep, _, path = spec.partition("=")
        df = pd.read_csv(resolve(path))
        out[rep] = df[["target_id", "model", "stage", "kwh_removed"]]
        print(f"{rep}: applying {len(df)} RAPL glitch correction(s), {df.kwh_removed.sum():.4f} kWh")
    return out


def correct_manifest(df: pd.DataFrame, corr: pd.DataFrame | None) -> pd.DataFrame:
    """Remove glitch energy from the manifest; CO2 is reduced at that column's own intensity."""
    if corr is None:
        return df
    df = df.copy()
    for _, c in corr.iterrows():
        m = (df["target_id"] == c.target_id) & (df["model"] == c.model)
        pairs = [("total_energy_consumed_kwh", "total_carbon_emissions_g")] + CORRECTION_COLUMNS.get(c.stage, [])
        for e_col, g_col in pairs:
            if e_col not in df.columns or g_col not in df.columns:
                continue
            e = pd.to_numeric(df.loc[m, e_col], errors="coerce")
            g = pd.to_numeric(df.loc[m, g_col], errors="coerce")
            df.loc[m, g_col] = g - c.kwh_removed * g / e
            df.loc[m, e_col] = e - c.kwh_removed
    return df


def correct_device(df: pd.DataFrame, corr: pd.DataFrame | None) -> pd.DataFrame:
    if corr is None or df.empty:
        return df
    df = df.copy()
    for _, c in corr.iterrows():
        m = ((df["target_id"] == c.target_id) & (df["model"] == c.model)
             & (df["stage"] == c.stage) & ~df["attributed"])
        df.loc[m, "cpu_energy"] -= c.kwh_removed
        df.loc[m, "energy_consumed"] -= c.kwh_removed
    return df


def load_accuracy(run_dir: Path, rep: str) -> pd.DataFrame:
    """Per (model, target) best lDDT-Ca from the per-target model summaries."""
    scores_dir = run_dir / "scores"
    frames = []
    for path in sorted(scores_dir.glob("*_model_summary.csv")):
        if path.name.startswith("all_targets"):
            continue
        target_id = path.name[: -len("_model_summary.csv")]
        df = pd.read_csv(path)
        if "best_lddt_ca" not in df.columns:
            continue
        df = df[["model", "best_lddt_ca"]].copy()
        df["target_id"] = target_id
        frames.append(df)
    if not frames:
        print(f"WARNING: {rep}: no per-target model summaries under {scores_dir}", file=sys.stderr)
        return pd.DataFrame(columns=["rep", "target_id", "model", "best_lddt_ca"])
    out = pd.concat(frames, ignore_index=True)
    out["rep"] = rep
    out["best_lddt_ca"] = pd.to_numeric(out["best_lddt_ca"], errors="coerce")
    return out[["rep", "target_id", "model", "best_lddt_ca"]]


# CodeCarbon writes one CSV per (target, model, stage). The stage is only recoverable
# from the filename suffix: msa_build is the shared ColabFold/MMseqs2 search (colabfold
# rows only), msa_features is AF2's jackhmmer/HHblits stage (af2 only, and absent from
# any rep that reuses features.pkl).
CARBON_STAGE_SUFFIXES = (
    ("msa_build_emissions.csv", "msa_build"),
    ("msa_features_emissions.csv", "msa_features"),
    ("inference_emissions.csv", "inference"),
)

DEVICE_ENERGY_COLS = ["cpu_energy", "gpu_energy", "ram_energy", "energy_consumed"]

# CodeCarbon offline world average, as used by every run in this repo.
CARBON_INTENSITY_G_PER_KWH = 475.0

# What each CodeCarbon device column actually is on this machine (verified 2026-12-14):
# Intel RAPL was root-only for every replicate up to rep4, so CPU energy is an estimate
# (CodeCarbon 2.2.2: constant 42.5 W; 3.2.7: 165 W x (0.1 + 0.9 x load^3), floor 16.5 W).
# RAM is always CodeCarbon's fixed 70 W estimate, even with RAPL readable (measured DRAM
# draw is ~12 W). Only GPU energy (NVML) is measured in every replicate. CodeCarbon 3.2.7
# follows CUDA_VISIBLE_DEVICES (benchmark GPU only); 2.2.2 ignores it and sums all three
# cards, including the idle draw of the two unused ones (~15 W in rep4, ~39 W in Oct 2026).
MEASUREMENT_NOTE = (
    "**Only GPU energy is measured in every replicate.** GPU energy comes from NVML. "
    "CodeCarbon 3.2.7 rows (colabfold and the shared MSA build) cover the benchmark GPU only; "
    "2.2.2 rows (other models in reps 2-4, af2 everywhere) sum all three GPUs, including the "
    "idle draw of the two unused cards (~15 W in rep4, ~39 W in Oct 2026), i.e. an extra "
    "0.015-0.04 kWh per hour of stage time. "
    "Through rep4 the Intel RAPL counters were root-only, so CodeCarbon *estimated* CPU "
    "energy (v2.2.2: constant 42.5 W; v3.2.7: 165 W x (0.1 + 0.9 x load^3), floor 16.5 W). "
    "RAM is always CodeCarbon's fixed 70 W estimate (measured DRAM draw on this machine is "
    "~12 W). CPU, RAM, total energy and total CO2 are therefore model-based estimates and "
    "depend on the CodeCarbon version; use the GPU columns for cross-model comparison. The "
    "shared MSA build, which is CPU-bound, is reported separately from RAPL-measured "
    "MSA-only replicates where available."
)

# Protocol v1 (protocol/PROTOCOL.md): CodeCarbon 3.2.3 everywhere, tracking_mode=process,
# country KOR, RAPL readable. Selected with --protocol-v1.
PROTOCOL_V1 = False
MEASUREMENT_NOTE_V1 = (
    "**Protocol v1: CodeCarbon 3.2.3 in every environment, `tracking_mode=process`, "
    "`country_iso_code=KOR`, Intel RAPL readable.** CPU energy is the RAPL package counter "
    "(measured; whole package, RAPL cannot be split by process). GPU energy is NVML for the "
    "benchmark GPU only. RAM energy is CodeCarbon's estimate from the resident memory of the "
    "tracked process tree. CO2 columns use Korea's grid as recorded by CodeCarbon; the "
    "GPU-only CO2 column uses the world average (475 g/kWh). Where --cpu-corrections is given, "
    "whole RAPL counter ranges that CodeCarbon added by mistake (a thread-safety glitch seen in "
    "the AF2 environment) have been removed, as listed in each round's "
    "summary/rapl_corrections.csv."
)
LABELS = {
    "energy": "energy (kWh, CPU/RAM estimated)", "co2": "CO2 (g, CPU/RAM estimated)",
    "gpu": "GPU (kWh, measured)", "gpu_co2": "GPU CO2 (g, measured)",
    "cpu": "CPU (kWh, estimated)", "ram": "RAM (kWh, estimated)",
}
LABELS_V1 = {
    "energy": "energy (kWh)", "co2": "CO2 (g, KOR)",
    "gpu": "GPU (kWh, NVML)", "gpu_co2": "GPU CO2 (g, world 475)",
    "cpu": "CPU (kWh, RAPL)", "ram": "RAM (kWh, process estimate)",
}


def shared_msa_consumers(run_dir: Path) -> dict[str, set[str]]:
    """target_id -> models fed a pre-built ColabFold A3M they did not build themselves.

    Keyed on a non-empty shared_msa_a3m_file, which is the only signal that holds in
    every rep: msa_mode drifts between `shared_precomputed_msa` and `mmseqs2_uniref_env`,
    and shared_msa_source_model is blank for boltz2 in rep1. Deliberately excludes af2,
    which reuses its *own* features.pkl rather than the ColabFold alignment.
    """
    path = run_dir / "metadata" / "prediction_manifest.csv"
    consumers: dict[str, set[str]] = defaultdict(set)
    if not path.is_file():
        return consumers
    df = pd.read_csv(path, low_memory=False)
    if "shared_msa_a3m_file" not in df.columns:
        return consumers
    a3m = df["shared_msa_a3m_file"].astype(str).str.strip().str.lower()
    for _, row in df[a3m.ne("") & a3m.ne("nan")].iterrows():
        consumers[str(row["target_id"])].add(str(row["model"]))
    return consumers


def load_device_energy(run_dir: Path, rep: str) -> pd.DataFrame:
    """Per (target, model, stage) CPU/GPU/RAM energy from the CodeCarbon CSVs.

    This is the only device-resolved measurement in the pipeline: the prediction
    manifest records no device at all. Note it splits *energy*, not wall time --
    a stage occupies wall-clock while both CPU and GPU are partly busy, so there is
    no meaningful per-device wall time to report.
    """
    rows = []
    for path in sorted(run_dir.glob("predictions/*/*/carbon/*.csv")):
        stage = next((s for suffix, s in CARBON_STAGE_SUFFIXES if path.name.endswith(suffix)), None)
        if stage is None:
            continue
        try:
            df = pd.read_csv(path)
        except Exception:
            continue
        record = {
            "rep": rep,
            "target_id": path.parent.parent.parent.name,
            "model": path.parent.parent.name,
            "stage": stage,
        }
        for column in DEVICE_ENERGY_COLS + ["duration"]:
            record[column] = (
                float(pd.to_numeric(df[column], errors="coerce").fillna(0).sum())
                if column in df.columns else np.nan
            )
        record["attributed"] = False
        rows.append(record)
    if not rows:
        print(f"WARNING: {rep}: no CodeCarbon CSVs under {run_dir}/predictions", file=sys.stderr)
        return pd.DataFrame(rows)

    # Charge the shared ColabFold MSA to the models that consume it, matching how the
    # manifest already bills them. The build ran once (under colabfold); these rows are
    # copies, flagged attributed=True, so per-model cost stays comparable between models
    # while remaining NOT additive across them.
    consumers = shared_msa_consumers(run_dir)
    builds = {r["target_id"]: r for r in rows if r["stage"] == "msa_build"}
    for target_id, models in consumers.items():
        build = builds.get(target_id)
        if build is None:
            continue
        for model in models:
            if model == build["model"]:
                continue
            rows.append({**build, "model": model, "attributed": True})
    return pd.DataFrame(rows)


def load_rapl_log(path: Path | None) -> pd.DataFrame:
    """Machine-level RAPL samples written by scripts/log_rapl.sh (epoch, pkg_w, dram_w)."""
    if path is None or not path.is_file():
        return pd.DataFrame()
    df = pd.read_csv(path)
    return df.sort_values("epoch").reset_index(drop=True)


def integrate_rapl(rapl: pd.DataFrame, start: float, end: float) -> tuple[float, float, float]:
    """(pkg kWh, dram kWh, covered fraction) over [start, end]; each sample covers the
    interval ending at its epoch."""
    if rapl.empty or end <= start:
        return np.nan, np.nan, 0.0
    ends = rapl["epoch"].to_numpy()
    begins = np.concatenate([[ends[0] - 5.0], ends[:-1]])
    overlap = np.clip(np.minimum(ends, end) - np.maximum(begins, start), 0, None)
    covered = float(overlap.sum()) / (end - start)
    pkg = float((overlap * rapl["pkg_w"].to_numpy()).sum()) / 3.6e6
    dram = float((overlap * rapl["dram_w"].to_numpy()).sum()) / 3.6e6
    return pkg, dram, covered


def load_gpu_log(path: Path | None) -> pd.DataFrame:
    """Per-GPU power samples written by scripts/log_gpu_power.sh (epoch, gpu_index, power_w)."""
    if path is None or not path.is_file():
        return pd.DataFrame()
    df = pd.read_csv(path)
    df = df[pd.to_numeric(df["gpu_index"], errors="coerce").notna()]
    for column in ("epoch", "gpu_index", "power_w"):
        df[column] = pd.to_numeric(df[column], errors="coerce")
    return df.dropna(subset=["epoch", "power_w"]).sort_values("epoch")


def integrate_gpu(gpu_log: pd.DataFrame, gpu: int, start: float, end: float) -> float:
    """kWh drawn by one GPU over [start, end] (trapezoid over samples); NaN if poorly covered."""
    if gpu_log.empty:
        return np.nan
    g = gpu_log[gpu_log["gpu_index"] == gpu]
    g = g[(g["epoch"] >= start) & (g["epoch"] <= end)]
    if len(g) < 2 or (g["epoch"].iat[-1] - g["epoch"].iat[0]) < 0.95 * (end - start) - 10:
        return np.nan
    return float(np.trapezoid(g["power_w"], g["epoch"])) / 3.6e6 * (end - start) / (
        g["epoch"].iat[-1] - g["epoch"].iat[0])


def load_msa_only(run_dir: Path, rep: str, rapl: pd.DataFrame,
                  gpu_log: pd.DataFrame | None = None, benchmark_gpu: int = 1) -> pd.DataFrame:
    """Per-target shared-MSA build cost from an MSA-only replicate (run_msa_only_reps.sh).

    These runs had RAPL readable, so CodeCarbon's cpu_energy is measured. The RAM column is
    still CodeCarbon's fixed estimate; when a RAPL log covers the run, the measured DRAM
    energy is integrated over each target's window and reported next to it.
    """
    rows = []
    for path in sorted(run_dir.glob("predictions/*/colabfold/carbon/*msa_build_emissions.csv")):
        df = pd.read_csv(path)
        r = df.iloc[-1]
        duration = float(r["duration"])
        # CodeCarbon writes naive local time; fromisoformat().timestamp() treats it as local.
        end = datetime.fromisoformat(str(r["timestamp"])).timestamp()
        pkg, dram, covered = integrate_rapl(rapl, end - duration, end)
        if covered < 0.95:
            pkg = dram = np.nan
        gpu_b = integrate_gpu(gpu_log, benchmark_gpu, end - duration, end)
        cpu, gpu = float(r["cpu_energy"]), float(r["gpu_energy"])
        rows.append({
            "rep": rep, "target_id": path.parent.parent.parent.name,
            "codecarbon_version": r.get("codecarbon_version"),
            "cpu_power_w_last": float(r["cpu_power"]),
            "wall_time_sec": duration,
            "cpu_energy_kwh": cpu, "gpu_energy_kwh": gpu,
            "ram_energy_kwh_codecarbon_estimate": float(r["ram_energy"]),
            "rapl_pkg_kwh": pkg, "rapl_dram_kwh": dram, "rapl_coverage": covered,
            "benchmark_gpu_energy_kwh": gpu_b,
            # Measured total: RAPL package (via CodeCarbon) + NVML GPU + RAPL DRAM if logged.
            # Measured total: RAPL package (via CodeCarbon) + benchmark GPU only (falls back to
            # CodeCarbon's all-GPU figure if no per-GPU log) + RAPL DRAM. NaN if DRAM unlogged.
            "measured_energy_kwh": cpu + (gpu if np.isnan(gpu_b) else gpu_b) + dram,
        })
    if not rows:
        print(f"WARNING: {rep}: no msa_build CSVs under {run_dir}", file=sys.stderr)
    return pd.DataFrame(rows)


def msa_only_tables(msa: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame]:
    """(per rep totals, across-rep mean/std) for the MSA-only replicates."""
    if msa.empty:
        return pd.DataFrame(), pd.DataFrame()
    cols = ["wall_time_sec", "cpu_energy_kwh", "gpu_energy_kwh", "benchmark_gpu_energy_kwh",
            "ram_energy_kwh_codecarbon_estimate", "rapl_dram_kwh", "measured_energy_kwh"]
    # A replicate's total is only defined if every target was measured: skipna=False.
    per_rep = msa.groupby("rep")[cols].agg(lambda x: x.sum(skipna=False)).reset_index()
    per_rep["n_targets"] = msa.groupby("rep")["target_id"].nunique().to_numpy()
    per_rep["measured_co2_g"] = per_rep["measured_energy_kwh"] * CARBON_INTENSITY_G_PER_KWH
    row = {"n_reps": len(per_rep)}
    for metric in cols + ["measured_co2_g"]:
        m, s = mean_value(per_rep[metric]), sample_std(per_rep[metric])
        row[f"mean_{metric}"], row[f"std_{metric}"] = m, s
    return per_rep, pd.DataFrame([row])


def device_energy_tables(dev: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame, pd.DataFrame]:
    """(per rep x model x stage, per rep x model, across-rep mean/std per model)."""
    if dev.empty:
        return (pd.DataFrame(),) * 3
    agg = dict(
        cpu_energy_kwh=("cpu_energy", "sum"),
        gpu_energy_kwh=("gpu_energy", "sum"),
        ram_energy_kwh=("ram_energy", "sum"),
        measured_energy_kwh=("energy_consumed", "sum"),
        # CodeCarbon's own wall-clock for the stage. Independent of the manifest's
        # runtime columns, so the two are a cross-check on each other. Wall time is
        # meaningful per *stage*; it is not attributable per device.
        wall_time_sec=("duration", "sum"),
        n_files=("target_id", "count"),
    )
    # by_stage keeps the attributed flag so a reader can separate what a model actually
    # ran from what it is charged; by_model is the attributed total, matching the
    # manifest's per-model convention.
    by_stage = dev.groupby(["rep", "model", "stage", "attributed"], sort=True).agg(**agg).reset_index()
    by_model = dev.groupby(["rep", "model"], sort=True).agg(**agg).reset_index()

    def gpu_share(frame: pd.DataFrame) -> pd.Series:
        device_total = frame["cpu_energy_kwh"] + frame["gpu_energy_kwh"] + frame["ram_energy_kwh"]
        return 100.0 * frame["gpu_energy_kwh"] / device_total.replace(0, np.nan)

    by_stage["gpu_share_pct"] = gpu_share(by_stage)
    by_model["gpu_share_pct"] = gpu_share(by_model)
    for frame in (by_stage, by_model):
        frame["gpu_co2_g"] = frame["gpu_energy_kwh"] * CARBON_INTENSITY_G_PER_KWH

    metrics = ["cpu_energy_kwh", "gpu_energy_kwh", "ram_energy_kwh",
               "measured_energy_kwh", "gpu_share_pct", "wall_time_sec", "gpu_co2_g"]
    rows = []
    for model, group in by_model.groupby("model", sort=True):
        row = {"model": model, "n_reps": int(group["rep"].nunique())}
        for metric in metrics:
            m, s = mean_value(group[metric]), sample_std(group[metric])
            row[f"mean_{metric}"] = m
            row[f"std_{metric}"] = s
            row[f"cv_{metric}"] = cv(m, s)
        rows.append(row)
    across = pd.DataFrame(rows).sort_values("mean_gpu_energy_kwh", ascending=False, na_position="last")
    return by_stage, by_model, across


def classify_msa_roles(df: pd.DataFrame) -> pd.DataFrame:
    """Label each row builder / reuser / none, from the data rather than a model list."""
    reused = df.get("msa_reused", pd.Series("", index=df.index)).astype(str).str.lower().eq("true")
    mode = df.get("msa_mode", pd.Series("", index=df.index)).astype(str)
    reused = reused | mode.str.contains("shared_precomputed", na=False)
    charged = df["msa_build_runtime_sec"].fillna(0) > 0

    role = pd.Series("none", index=df.index)
    role[reused] = "reuser"
    role[charged & ~reused] = "builder"
    df = df.copy()
    df["msa_role"] = role
    df["msa_charged"] = charged
    return df


def intersect_reps(manifests: list[pd.DataFrame]) -> tuple[set[tuple[str, str]], pd.DataFrame]:
    """Keep (target, model) pairs successful in EVERY rep; report the rest."""
    per_rep_ok = []
    per_rep_present = []
    for df in manifests:
        per_rep_ok.append(set(map(tuple, df.loc[df["success_bool"], KEY].values)))
        per_rep_present.append(set(map(tuple, df[KEY].values)))
    keep = set.intersection(*per_rep_ok) if per_rep_ok else set()
    universe = set.union(*per_rep_present) if per_rep_present else set()

    dropped_rows = []
    for target_id, model in sorted(universe - keep):
        missing, failed = [], []
        for df in manifests:
            rep = df["rep"].iloc[0]
            if (target_id, model) not in set(map(tuple, df[KEY].values)):
                missing.append(rep)
            elif (target_id, model) not in set(map(tuple, df.loc[df["success_bool"], KEY].values)):
                failed.append(rep)
        dropped_rows.append({
            "target_id": target_id,
            "model": model,
            "n_reps_missing": len(missing),
            "n_reps_failed": len(failed),
            "reps_missing": "|".join(missing),
            "reps_failed": "|".join(failed),
            "reason": "absent_from_rep" if missing else "failed_in_rep",
        })
    return keep, pd.DataFrame(dropped_rows)


def attribution_drift(df: pd.DataFrame, expect_reuse: set[str]) -> pd.DataFrame:
    """Flag models charged the shared MSA in some reps but not others."""
    rows = []
    for model, group in df.groupby("model", sort=True):
        by_rep = group.groupby("rep")["msa_charged"].any()
        roles = sorted(set(group["msa_role"]))
        if by_rep.nunique() > 1:
            expected = model in expect_reuse
            rows.append({
                "model": model,
                "charged_in_reps": "|".join(sorted(by_rep[by_rep].index)),
                "uncharged_in_reps": "|".join(sorted(by_rep[~by_rep].index)),
                "roles_seen": "|".join(roles),
                "expected": expected,
                "severity": "note" if expected else "ERROR",
            })
    return pd.DataFrame(rows)


def per_rep_model_cost(df: pd.DataFrame) -> pd.DataFrame:
    agg = {out: (col, "sum") for col, out in COST_METRICS}
    agg["n_targets"] = ("target_id", "nunique")
    per_rep = df.groupby(["rep", "model"], sort=True).agg(**agg).reset_index()
    per_rep["per_target_total_runtime_sec"] = per_rep["total_runtime_sec"] / per_rep["n_targets"]
    per_rep["per_target_total_co2_g"] = per_rep["total_co2_g"] / per_rep["n_targets"]
    return per_rep


def aggregate_across_reps(per_rep: pd.DataFrame, roles: dict[str, str],
                          drift_models: set[str]) -> pd.DataFrame:
    metrics = [out for _, out in COST_METRICS] + [
        "per_target_total_runtime_sec", "per_target_total_co2_g",
    ]
    rows = []
    all_reps = set(per_rep["rep"])
    for model, group in per_rep.groupby("model", sort=True):
        row = {
            "model": model,
            "n_reps": int(group["rep"].nunique()),
            "reps_present": "|".join(sorted(group["rep"])),
            "model_in_all_reps": set(group["rep"]) == all_reps,
            "n_targets": int(group["n_targets"].max()),
            "msa_role": roles.get(model, ""),
            # A model charged the shared MSA in only some reps has a *total* cost that
            # mixes accounting with machine variance; its inference cost stays valid.
            "total_cost_comparable": model not in drift_models,
        }
        for metric in metrics:
            m, s = mean_value(group[metric]), sample_std(group[metric])
            row[f"mean_{metric}"] = m
            row[f"std_{metric}"] = s
            row[f"cv_{metric}"] = cv(m, s)
        rows.append(row)
    out = pd.DataFrame(rows)
    return out.sort_values("mean_total_runtime_sec", ascending=False, na_position="last")


def per_target_spread(df: pd.DataFrame, flag_cv: float) -> pd.DataFrame:
    rows = []
    for (model, target_id), group in df.groupby(["model", "target_id"], sort=True):
        m = mean_value(group["total_runtime_sec"])
        s = sample_std(group["total_runtime_sec"])
        mi = mean_value(group["inference_runtime_sec"])
        si = sample_std(group["inference_runtime_sec"])
        rows.append({
            "model": model,
            "target_id": target_id,
            "n_reps": int(group["rep"].nunique()),
            "mean_total_runtime_sec": m,
            "std_total_runtime_sec": s,
            "cv_total_runtime_sec": cv(m, s),
            "min_total_runtime_sec": float(group["total_runtime_sec"].min()),
            "max_total_runtime_sec": float(group["total_runtime_sec"].max()),
            "mean_inference_runtime_sec": mi,
            "std_inference_runtime_sec": si,
            "cv_inference_runtime_sec": cv(mi, si),
            "flagged_unstable": bool(cv(mi, si) > flag_cv) if not pd.isna(cv(mi, si)) else False,
        })
    out = pd.DataFrame(rows)
    return out.sort_values("cv_total_runtime_sec", ascending=False, na_position="last")


def accuracy_consistency(acc: pd.DataFrame, keep: set[tuple[str, str]], tol: float,
                         nondeterministic: set[str]) -> pd.DataFrame:
    if acc.empty:
        return pd.DataFrame()
    mask = acc.apply(lambda r: (r["target_id"], r["model"]) in keep, axis=1)
    acc = acc[mask]
    rows = []
    for (model, target_id), group in acc.groupby(["model", "target_id"], sort=True):
        values = pd.to_numeric(group["best_lddt_ca"], errors="coerce").dropna()
        if values.empty:
            continue
        spread = float(values.max() - values.min())
        exempt = model in nondeterministic
        rows.append({
            "model": model,
            "target_id": target_id,
            "n_reps": int(group["rep"].nunique()),
            "mean_best_lddt_ca": float(values.mean()),
            "std_best_lddt_ca": sample_std(values),
            "min_best_lddt_ca": float(values.min()),
            "max_best_lddt_ca": float(values.max()),
            "max_abs_dev_lddt_ca": spread,
            "tolerance": tol,
            "exempt_nondeterministic": exempt,
            "violation": bool(spread > tol and not exempt),
            "per_rep_values": "|".join(
                f"{r}={v:.6f}" for r, v in zip(group["rep"], group["best_lddt_ca"])
            ),
        })
    return pd.DataFrame(rows)


def benchmark_totals(df: pd.DataFrame) -> pd.DataFrame:
    """Per-rep whole-benchmark cost, with the shared MSA counted once."""
    rows = []
    for rep, group in df.groupby("rep", sort=True):
        builders = group[group["msa_role"] == "builder"]
        entry = {
            "rep": rep,
            "n_models": int(group["model"].nunique()),
            "n_targets": int(group["target_id"].nunique()),
            "n_msa_builds_counted": int(len(builders)),
            "n_msa_recharges_excluded": int(((group["msa_role"] == "reuser") & group["msa_charged"]).sum()),
        }
        for inf_col, msa_col, total_col, label in (
            ("inference_runtime_sec", "msa_build_runtime_sec", "total_runtime_sec", "runtime_sec"),
            ("inference_energy_consumed_kwh", "msa_build_energy_consumed_kwh", "total_energy_consumed_kwh", "energy_kwh"),
            ("inference_carbon_emissions_g", "msa_build_carbon_emissions_g", "total_carbon_emissions_g", "co2_g"),
        ):
            inference = float(pd.to_numeric(group[inf_col], errors="coerce").fillna(0).sum())
            msa_dedup = float(pd.to_numeric(builders[msa_col], errors="coerce").fillna(0).sum())
            attributed = float(pd.to_numeric(group[total_col], errors="coerce").fillna(0).sum())
            entry[f"sum_inference_{label}"] = inference
            entry[f"sum_msa_build_dedup_{label}"] = msa_dedup
            entry[f"benchmark_incremental_{label}"] = inference + msa_dedup
            entry[f"sum_attributed_{label}_DO_NOT_SUM_ACROSS_MODELS"] = attributed
            entry[f"shared_msa_overcount_{label}"] = attributed - (inference + msa_dedup)
        rows.append(entry)
    return pd.DataFrame(rows)


def write_markdown(summary: pd.DataFrame, totals: pd.DataFrame, acc: pd.DataFrame,
                   drift: pd.DataFrame, dropped: pd.DataFrame, reps: list[str],
                   run_dirs: list[Path], tol: float, output: Path,
                   dev_across: pd.DataFrame | None = None,
                   dev_by_stage: pd.DataFrame | None = None,
                   msa_per_rep: pd.DataFrame | None = None,
                   msa_across: pd.DataFrame | None = None) -> None:
    def fmt(value: object, places: int = 5) -> str:
        if pd.isna(value):
            return ""
        if isinstance(value, (float, np.floating)):
            return f"{value:.{places}f}"
        return str(value)

    def pm(mean: object, std: object, scale: float = 1.0, places: int = 2) -> str:
        if pd.isna(mean):
            return ""
        if pd.isna(std):
            return f"{mean / scale:.{places}f}"
        return f"{mean / scale:.{places}f} ± {std / scale:.{places}f}"

    L = LABELS_V1 if PROTOCOL_V1 else LABELS
    lines = [
        "# Cross-replicate cost summary",
        "",
        f"Replicates (n={len(reps)}): " + ", ".join(reps),
        "",
    ]
    for rep, run_dir in zip(reps, run_dirs):
        lines.append(f"- `{rep}` -> `{run_dir}`")
    lines += [
        "",
        "All mean ± std below are **across replicates**, not across targets.",
        "",
        MEASUREMENT_NOTE_V1 if PROTOCOL_V1 else MEASUREMENT_NOTE,
        "",
        "## Per-model cost",
        "",
        "Per-model cost is *attributed* cost: correct for comparing models to each other, "
        "but **not additive across models**, because the shared ColabFold/MMseqs2 MSA is "
        "built once and re-charged to every model that reuses it. For a whole-benchmark "
        "figure use `benchmark_incremental_*` in the next section.",
        "",
    ]
    headers = ["model", "n_reps", "msa_role", "total runtime (h)", "inference runtime (h)",
               L["energy"], L["co2"], "runtime CV"]
    lines += ["| " + " | ".join(headers) + " |",
              "| " + " | ".join(["---"] * len(headers)) + " |"]
    incomparable = []
    for _, row in summary.iterrows():
        comparable = bool(row.get("total_cost_comparable", True))
        if comparable:
            total_cell = pm(row["mean_total_runtime_sec"], row["std_total_runtime_sec"], 3600.0)
            energy_cell = pm(row["mean_total_energy_kwh"], row["std_total_energy_kwh"], 1.0, 4)
            co2_cell = pm(row["mean_total_co2_g"], row["std_total_co2_g"], 1.0, 1)
            cv_cell = fmt(row["cv_total_runtime_sec"], 4)
        else:
            total_cell = energy_cell = co2_cell = cv_cell = "not comparable †"
            incomparable.append(str(row["model"]))
        lines.append("| " + " | ".join([
            str(row["model"]),
            str(int(row["n_reps"])),
            str(row["msa_role"]),
            total_cell,
            pm(row["mean_inference_runtime_sec"], row["std_inference_runtime_sec"], 3600.0),
            energy_cell,
            co2_cell,
            cv_cell,
        ]) + " |")
    if incomparable:
        lines += [
            "",
            "† " + ", ".join(incomparable) + ": the shared MSA is charged in some replicates "
            "but not others (deliberate MSA reuse), so the *total* cost mixes accounting with "
            "machine variance and no mean ± std over reps is meaningful. The **inference** "
            "column is unaffected and is the comparable quantity for these models. Per-rep "
            "totals are in reps_per_rep_model_cost.csv.",
        ]

    lines += ["", "## Whole-benchmark cost per replicate (shared MSA counted once)", ""]
    t_headers = ["rep", "inference (h)", "MSA dedup (h)", "incremental total (h)",
                 "naive sum (h)", "overcount (h)", "CO2 incremental (g)"]
    lines += ["| " + " | ".join(t_headers) + " |",
              "| " + " | ".join(["---"] * len(t_headers)) + " |"]
    for _, row in totals.iterrows():
        lines.append("| " + " | ".join([
            str(row["rep"]),
            fmt(row["sum_inference_runtime_sec"] / 3600, 3),
            fmt(row["sum_msa_build_dedup_runtime_sec"] / 3600, 3),
            fmt(row["benchmark_incremental_runtime_sec"] / 3600, 3),
            fmt(row["sum_attributed_runtime_sec_DO_NOT_SUM_ACROSS_MODELS"] / 3600, 3),
            fmt(row["shared_msa_overcount_runtime_sec"] / 3600, 3),
            fmt(row["benchmark_incremental_co2_g"], 1),
        ]) + " |")

    if dev_across is not None and not dev_across.empty:
        lines += [
            "", "## Energy by device (CPU / GPU / RAM)", "",
            "From the per-(target, model, stage) CodeCarbon CSVs -- the only device-resolved "
            "measurement in the pipeline, since the prediction manifest records no device. "
            "This splits **energy, not wall time**: a stage occupies wall-clock while both CPU "
            "and GPU are partly busy, so there is no meaningful per-device wall time.",
            "",
        ]
        d_headers = ["model", "n_reps", L["gpu"], L["gpu_co2"],
                     L["cpu"], L["ram"],
                     "CodeCarbon total (kWh)", "GPU share (%)", "stage wall time (h)"]
        lines += ["| " + " | ".join(d_headers) + " |",
                  "| " + " | ".join(["---"] * len(d_headers)) + " |"]
        for _, row in dev_across.iterrows():
            lines.append("| " + " | ".join([
                str(row["model"]),
                str(int(row["n_reps"])),
                pm(row["mean_gpu_energy_kwh"], row["std_gpu_energy_kwh"], 1.0, 4),
                pm(row["mean_gpu_co2_g"], row["std_gpu_co2_g"], 1.0, 1),
                pm(row["mean_cpu_energy_kwh"], row["std_cpu_energy_kwh"], 1.0, 4),
                pm(row["mean_ram_energy_kwh"], row["std_ram_energy_kwh"], 1.0, 4),
                pm(row["mean_measured_energy_kwh"], row["std_measured_energy_kwh"], 1.0, 4),
                pm(row["mean_gpu_share_pct"], row["std_gpu_share_pct"], 1.0, 1),
                pm(row["mean_wall_time_sec"], row["std_wall_time_sec"], 3600.0, 2),
            ]) + " |")
        if dev_by_stage is not None and not dev_by_stage.empty:
            stages = sorted(set(dev_by_stage["stage"]))
            lines += [
                "",
                f"Stages present: {', '.join(stages)}. Per-stage and per-replicate breakdowns are "
                "in reps_device_energy_by_stage.csv and reps_device_energy_per_rep.csv.",
            ]

    if msa_across is not None and not msa_across.empty:
        a = msa_across.iloc[0]
        lines += [
            "", "## Shared ColabFold/MMseqs2 MSA build, measured (MSA-only replicates)", "",
            "Separate MSA-only runs with Intel RAPL readable: CPU energy is the RAPL package "
            "domain; GPU benchmark is GPU 1 alone, integrated from scripts/log_gpu_power.sh "
            "(GPU CodeCarbon is CodeCarbon's NVML figure, for comparison); DRAM is the RAPL DRAM domain "
            "integrated from scripts/log_rapl.sh. The measured total uses CPU + GPU benchmark "
            "+ DRAM. CodeCarbon's fixed 70 W RAM estimate is shown for "
            "comparison only. Whole benchmark (45 targets), per replicate.",
            "",
        ]
        m_headers = ["rep", "targets", "wall time (h)", "CPU (kWh)", "GPU CodeCarbon (kWh)",
                     "GPU benchmark (kWh)", "DRAM (kWh)",
                     "measured total (kWh)", "measured CO2 (g)", "RAM est. (kWh, not used)"]
        lines += ["| " + " | ".join(m_headers) + " |",
                  "| " + " | ".join(["---"] * len(m_headers)) + " |"]
        for _, row in msa_per_rep.iterrows():
            lines.append("| " + " | ".join([
                str(row["rep"]), str(int(row["n_targets"])),
                fmt(row["wall_time_sec"] / 3600, 2), fmt(row["cpu_energy_kwh"], 3),
                fmt(row["gpu_energy_kwh"], 3), fmt(row["benchmark_gpu_energy_kwh"], 3),
                fmt(row["rapl_dram_kwh"], 3),
                fmt(row["measured_energy_kwh"], 3), fmt(row["measured_co2_g"], 1),
                fmt(row["ram_energy_kwh_codecarbon_estimate"], 3),
            ]) + " |")
        lines.append("| " + " | ".join([
            f"mean (n={int(a['n_reps'])})", "",
            pm(a["mean_wall_time_sec"], a["std_wall_time_sec"], 3600.0, 2),
            pm(a["mean_cpu_energy_kwh"], a["std_cpu_energy_kwh"], 1.0, 3),
            pm(a["mean_gpu_energy_kwh"], a["std_gpu_energy_kwh"], 1.0, 3),
            pm(a["mean_benchmark_gpu_energy_kwh"], a["std_benchmark_gpu_energy_kwh"], 1.0, 3),
            pm(a["mean_rapl_dram_kwh"], a["std_rapl_dram_kwh"], 1.0, 3),
            pm(a["mean_measured_energy_kwh"], a["std_measured_energy_kwh"], 1.0, 3),
            pm(a["mean_measured_co2_g"], a["std_measured_co2_g"], 1.0, 1),
            pm(a["mean_ram_energy_kwh_codecarbon_estimate"],
               a["std_ram_energy_kwh_codecarbon_estimate"], 1.0, 3),
        ]) + " |")

    lines += ["", "## Accuracy consistency across replicates", ""]
    if acc.empty:
        lines.append("No per-target scores found; accuracy consistency not checked.")
    else:
        violations = acc[acc["violation"]]
        lines.append(f"Tolerance on lDDT-Ca: {tol}. "
                     f"Fixed-seed GPU nondeterminism alone moves lDDT by ~1e-4.")
        lines.append("")
        for model, group in acc.groupby("model", sort=True):
            n_bad = int(group["violation"].sum())
            exempt = bool(group["exempt_nondeterministic"].any())
            worst = float(group["max_abs_dev_lddt_ca"].max())
            note = " (exempt: nondeterministic by design)" if exempt else ""
            verdict = "OK" if n_bad == 0 else f"{n_bad} VIOLATION(S)"
            lines.append(f"- **{model}**: {verdict}, max deviation {worst:.6f}{note}")
        if not violations.empty:
            lines += ["", "Violations:", ""]
            for _, row in violations.iterrows():
                lines.append(f"  - {row['model']} / {row['target_id']}: "
                             f"spread {row['max_abs_dev_lddt_ca']:.6f} ({row['per_rep_values']})")

    lines += ["", "## MSA attribution drift", ""]
    if drift.empty:
        lines.append("None: every model is charged the shared MSA consistently across reps.")
    else:
        for _, row in drift.iterrows():
            lines.append(f"- **{row['severity']}** {row['model']}: charged in "
                         f"[{row['charged_in_reps']}], uncharged in [{row['uncharged_in_reps']}]")

    lines += ["", "## Dropped (target, model) pairs", ""]
    if dropped.empty:
        lines.append("None: every pair succeeded in every replicate.")
    else:
        lines.append(f"{len(dropped)} pair(s) excluded because they did not succeed in all reps; "
                     "see reps_dropped_pairs.csv.")

    output.write_text("\n".join(lines) + "\n")


def main() -> None:
    parser = argparse.ArgumentParser(description="Aggregate cost metrics across benchmark replicates.")
    parser.add_argument("--run-dirs", nargs="+", required=True,
                        help="Combine run directories, one per replicate.")
    parser.add_argument("--rep-labels", nargs="*", default=None,
                        help="Labels for each run dir (default: directory name).")
    parser.add_argument("--out-dir", default="results/replicate_summary")
    parser.add_argument("--lddt-tol", type=float, default=1e-3,
                        help="Max lDDT-Ca spread across reps before flagging (default 1e-3; "
                             "fixed-seed GPU nondeterminism alone is ~1e-4).")
    parser.add_argument("--runtime-cv-flag", type=float, default=0.25,
                        help="Per-target inference CV above which a target is flagged unstable.")
    parser.add_argument("--nondeterministic-models", default=DEFAULT_NONDETERMINISTIC,
                        help="Comma list exempt from the accuracy-consistency gate.")
    parser.add_argument("--expect-msa-reuse", default=DEFAULT_EXPECT_MSA_REUSE,
                        help="Comma list allowed to change MSA builder/reuser role between reps.")
    parser.add_argument("--msa-only-dirs", nargs="*", default=[],
                        help="MSA-only replicate dirs (scripts/run_msa_only_reps.sh), RAPL readable.")
    parser.add_argument("--rapl-log", default=None,
                        help="CSV from scripts/log_rapl.sh covering the MSA-only runs (DRAM energy).")
    parser.add_argument("--gpu-power-log", default=None,
                        help="CSV from scripts/log_gpu_power.sh covering the MSA-only runs.")
    parser.add_argument("--benchmark-gpu", type=int, default=1,
                        help="nvidia-smi index of the GPU the benchmark ran on (default 1).")
    parser.add_argument("--cpu-corrections", nargs="*", default=[], metavar="REP=CSV",
                        help="apply a round's RAPL glitch corrections (summary/rapl_corrections.csv "
                             "from protocol/04_summarize.py), e.g. rep1=results/protocol_v1/rep1/summary/rapl_corrections.csv")
    parser.add_argument("--protocol-v1", action="store_true",
                        help="label tables for protocol v1 (CodeCarbon 3.2.3, process mode, KOR, RAPL)")
    parser.add_argument("--strict", action="store_true",
                        help="Exit 1 if any violation, drift ERROR, or dropped pair is found.")
    args = parser.parse_args()
    global PROTOCOL_V1
    PROTOCOL_V1 = args.protocol_v1

    run_dirs = [resolve(d) for d in args.run_dirs]
    for run_dir in run_dirs:
        if not run_dir.is_dir():
            raise SystemExit(f"Run directory not found: {run_dir}")
    if args.rep_labels:
        if len(args.rep_labels) != len(run_dirs):
            raise SystemExit("--rep-labels must have the same length as --run-dirs")
        reps = list(args.rep_labels)
    else:
        reps = [d.name for d in run_dirs]
    if len(set(reps)) != len(reps):
        raise SystemExit(f"Replicate labels must be unique, got: {reps}")
    if len(run_dirs) < 2:
        print("WARNING: fewer than 2 replicates; every std will be undefined.", file=sys.stderr)

    nondeterministic = {m.strip() for m in args.nondeterministic_models.split(",") if m.strip()}
    expect_reuse = {m.strip() for m in args.expect_msa_reuse.split(",") if m.strip()}

    corrections = load_cpu_corrections(args.cpu_corrections)
    manifests = [classify_msa_roles(correct_manifest(load_manifest(d, r), corrections.get(r)))
                 for d, r in zip(run_dirs, reps)]
    keep, dropped = intersect_reps(manifests)
    if not keep:
        raise SystemExit("No (target, model) pair succeeded in every replicate; nothing to compare.")
    print(f"Kept {len(keep)} (target, model) pairs present and successful in all {len(reps)} reps.")
    if not dropped.empty:
        print(f"WARNING: dropped {len(dropped)} pair(s) not successful in all reps.", file=sys.stderr)

    combined = pd.concat(manifests, ignore_index=True)
    combined = combined[combined.apply(lambda r: (r["target_id"], r["model"]) in keep, axis=1)]

    drift = attribution_drift(combined, expect_reuse)
    for _, row in drift.iterrows():
        stream = sys.stderr if row["severity"] == "ERROR" else sys.stdout
        print(f"{row['severity']}: model '{row['model']}' is charged the shared MSA in "
              f"[{row['charged_in_reps']}] but not in [{row['uncharged_in_reps']}]. "
              f"Cost statistics for this model mix accounting with machine variance.",
              file=stream)

    roles = {m: g["msa_role"].mode().iat[0] for m, g in combined.groupby("model")}
    drift_models = set(drift["model"]) if not drift.empty else set()
    per_rep = per_rep_model_cost(combined)
    summary = aggregate_across_reps(per_rep, roles, drift_models)
    spread = per_target_spread(combined, args.runtime_cv_flag)
    totals = benchmark_totals(combined)

    acc_frames = [load_accuracy(d, r) for d, r in zip(run_dirs, reps)]
    acc = accuracy_consistency(pd.concat(acc_frames, ignore_index=True), keep,
                               args.lddt_tol, nondeterministic)

    dev_frames = [correct_device(load_device_energy(d, r), corrections.get(r)) for d, r in zip(run_dirs, reps)]
    dev = pd.concat(dev_frames, ignore_index=True) if dev_frames else pd.DataFrame()
    dev_by_stage, dev_by_model, dev_across = device_energy_tables(dev)

    rapl = load_rapl_log(resolve(args.rapl_log) if args.rapl_log else None)
    gpu_log = load_gpu_log(resolve(args.gpu_power_log) if args.gpu_power_log else None)

    def msa_label(path: Path) -> str:
        match = re.search(r"(rep\d+)$", path.name)
        return match.group(1) if match else path.name

    msa_frames = [load_msa_only(resolve(d), msa_label(resolve(d)), rapl, gpu_log, args.benchmark_gpu)
                  for d in args.msa_only_dirs]
    msa = pd.concat(msa_frames, ignore_index=True) if msa_frames else pd.DataFrame()
    msa_per_rep, msa_across = msa_only_tables(msa)

    out_dir = resolve(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    if not msa.empty:
        msa.to_csv(out_dir / "msa_only_measured_per_target.csv", index=False)
        msa_per_rep.to_csv(out_dir / "msa_only_measured_per_rep.csv", index=False)
    summary.to_csv(out_dir / "reps_model_cost_summary.csv", index=False)
    per_rep.to_csv(out_dir / "reps_per_rep_model_cost.csv", index=False)
    spread.to_csv(out_dir / "reps_model_target_cost_spread.csv", index=False)
    totals.to_csv(out_dir / "reps_benchmark_cost_totals.csv", index=False)
    if not acc.empty:
        acc.to_csv(out_dir / "reps_accuracy_consistency.csv", index=False)
    if not dropped.empty:
        dropped.to_csv(out_dir / "reps_dropped_pairs.csv", index=False)
    if not drift.empty:
        drift.to_csv(out_dir / "reps_attribution_drift.csv", index=False)
    if not dev_across.empty:
        dev_by_stage.to_csv(out_dir / "reps_device_energy_by_stage.csv", index=False)
        dev_by_model.to_csv(out_dir / "reps_device_energy_per_rep.csv", index=False)
        dev_across.to_csv(out_dir / "reps_device_energy_summary.csv", index=False)
    write_markdown(summary, totals, acc, drift, dropped, reps, run_dirs,
                   args.lddt_tol, out_dir / "reps_model_cost_summary.md", dev_across, dev_by_stage,
                   msa_per_rep, msa_across)

    display = summary[["model", "n_reps", "msa_role", "mean_total_runtime_sec",
                       "std_total_runtime_sec", "cv_total_runtime_sec", "mean_total_co2_g"]]
    print(display.to_string(index=False))
    print(f"\nCross-replicate summary written to: {out_dir}")

    violations = 0 if acc.empty else int(acc["violation"].sum())
    errors = 0 if drift.empty else int((drift["severity"] == "ERROR").sum())
    if violations:
        print(f"WARNING: {violations} accuracy-consistency violation(s).", file=sys.stderr)
    if args.strict and (violations or errors or not dropped.empty):
        raise SystemExit(1)


if __name__ == "__main__":
    main()

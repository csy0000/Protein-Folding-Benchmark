#!/usr/bin/env python3
"""Step 4: runtime, energy and CO2 of one protocol round, per step and per model.

    python protocol/04_summarize.py results/protocol_v1/rep1

Reads only CodeCarbon CSVs and the step runtime logs; writes <round>/summary/:
    per_target.csv   one row per (step, target, model) CodeCarbon stage
    steps.csv        totals per step (1 MMseqs2 MSA, 2 AF2 MSA, 3 inference per model)
    models.csv       per-model cost = inference + the MSA step(s) it consumes
    summary.md       the same as tables, plus a provenance check

CO2 is reported twice from the same energy: CodeCarbon's own emissions for the protocol
country (CSV `emissions`, KOR) and world average (energy x WORLD_INTENSITY_G_PER_KWH).
The MSA of step 1 is built once per target and consumed by colabfold, boltz2, openfold,
protenix and af2_mmseqs2, so per-model totals are for comparing models and are NOT additive.
"""
from __future__ import annotations

import csv
import sys
from pathlib import Path

import pandas as pd

ROOT = Path(__file__).resolve().parent.parent
CONFIG = dict(
    line.split("#")[0].strip().split("=", 1)
    for line in (ROOT / "protocol" / "config.env").read_text().splitlines()
    if "=" in line.split("#")[0]
)
WORLD = float(CONFIG["WORLD_INTENSITY_G_PER_KWH"])
SHARED_MSA_CONSUMERS = ["colabfold", "boltz2", "openfold", "protenix", "af2_mmseqs2"]
MODELS = ["af2", "af2_mmseqs2", "colabfold", "openfold", "boltz2", "protenix", "chai1", "omegafold", "esmfold"]


def stage_row(path: Path, step: str, target: str, model: str) -> dict:
    r = list(csv.DictReader(open(path)))[-1]
    energy = float(r["energy_consumed"])
    return {
        "step": step, "target_id": target, "model": model,
        "duration_sec": float(r["duration"]),
        "cpu_energy_kwh": float(r["cpu_energy"]), "gpu_energy_kwh": float(r["gpu_energy"]),
        "ram_energy_kwh": float(r["ram_energy"]), "energy_kwh": energy,
        "co2_country_g": float(r["emissions"]) * 1000.0, "co2_world_g": energy * WORLD,
        "codecarbon_version": r.get("codecarbon_version", ""),
        "tracking_mode": r.get("tracking_mode", ""), "country_iso_code": r.get("country_iso_code", ""),
        "csv": str(path.relative_to(ROOT)) if path.is_relative_to(ROOT) else str(path),
    }


def wall_times(path: Path, cols: list[str]) -> dict[str, float]:
    """Last recorded wall time per target (step 2 may hold a failed attempt before the retry)."""
    out = {}
    for row in csv.reader(open(path)):
        out[row[0]] = float(row[2])
    return out


def main() -> None:
    rnd = Path(sys.argv[1]).resolve()
    rows = []
    s1 = rnd / "01_msa_mmseqs2"
    wall1 = wall_times(s1 / "msa_runtimes.csv", [])
    for t in wall1:
        r = stage_row(s1 / "predictions" / t / "colabfold" / "carbon" / "colabfold_msa_build_emissions.csv",
                      "1_msa_mmseqs2", t, "shared_mmseqs2")
        r["wall_sec"] = wall1[t]; rows.append(r)
    s2 = rnd / "02_msa_af2"
    wall2 = wall_times(s2 / "feature_runtimes.csv", [])
    for t in wall2:
        (csv_path,) = sorted((s2 / t / "af2" / "carbon").glob("*_msa_features_emissions.csv"))
        r = stage_row(csv_path, "2_msa_af2", t, "af2")
        r["wall_sec"] = wall2[t]; rows.append(r)
    (combine9,) = sorted((rnd / "03_inference").glob("*_combine-9models-gpu_*"))
    for model_dir in sorted(combine9.glob("predictions/*/*")):
        t, model = model_dir.parent.name, model_dir.name
        for csv_path in sorted((model_dir / "carbon").glob("*inference_emissions.csv")):
            rows.append(stage_row(csv_path, "3_inference", t, model))

    df = pd.DataFrame(rows)
    out = rnd / "summary"; out.mkdir(exist_ok=True)
    df.to_csv(out / "per_target.csv", index=False)

    num = ["duration_sec", "cpu_energy_kwh", "gpu_energy_kwh", "ram_energy_kwh", "energy_kwh",
           "co2_country_g", "co2_world_g"]
    steps = df.groupby(["step", "model"])[num + ["wall_sec"]].sum(min_count=1).reset_index()
    steps.insert(2, "n_stages", df.groupby(["step", "model"]).size().to_numpy())
    steps.to_csv(out / "steps.csv", index=False)

    inf = steps[steps.step == "3_inference"].set_index("model")
    msa1 = steps[steps.step == "1_msa_mmseqs2"][num].sum()
    msa2 = steps[steps.step == "2_msa_af2"][num].sum()
    models = []
    for m in MODELS:
        if m not in inf.index:
            continue
        msa = msa1 if m in SHARED_MSA_CONSUMERS else (msa2 if m == "af2" else msa1 * 0)
        row = {"model": m, "msa_source": "step1 MMseqs2" if m in SHARED_MSA_CONSUMERS else ("step2 AF2" if m == "af2" else "none")}
        for k in num:
            row[f"inference_{k}"] = inf.loc[m, k]
            row[f"msa_{k}"] = msa[k]
            row[f"total_{k}"] = inf.loc[m, k] + msa[k]
        models.append(row)
    mdf = pd.DataFrame(models)
    mdf.to_csv(out / "models.csv", index=False)

    prov = df.groupby(["codecarbon_version", "tracking_mode", "country_iso_code"]).size()
    h = lambda s: f"{s / 3600:.2f}"
    lines = [f"# Protocol round {rnd.name}", "",
             f"CodeCarbon stages: {len(df)}. Provenance (version, tracking mode, country -> stages):", ""]
    lines += [f"- {k[0]}, {k[1]}, {k[2]}: {v}" for k, v in prov.items()]
    lines += ["", "## Steps", "",
              "| step | model | stages | wall (h) | CPU (kWh) | GPU (kWh) | RAM (kWh) | energy (kWh) | CO2 KOR (g) | CO2 world (g) |",
              "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for _, r in steps.iterrows():
        wall = r["wall_sec"] if pd.notna(r["wall_sec"]) else r["duration_sec"]
        lines.append(f"| {r.step} | {r.model} | {r.n_stages} | {h(wall)} | {r.cpu_energy_kwh:.3f} | "
                     f"{r.gpu_energy_kwh:.3f} | {r.ram_energy_kwh:.3f} | {r.energy_kwh:.3f} | "
                     f"{r.co2_country_g:.1f} | {r.co2_world_g:.1f} |")
    lines += ["", "Wall time: steps 1-2 from the step's own clock, step 3 from CodeCarbon's stage timer.",
              "", "## Per-model cost (inference + consumed MSA; not additive across models)", "",
              "| model | MSA | inference (h) | total (h) | energy (kWh) | CO2 KOR (g) | CO2 world (g) |",
              "|---|---|---:|---:|---:|---:|---:|"]
    for _, r in mdf.iterrows():
        lines.append(f"| {r.model} | {r.msa_source} | {h(r.inference_duration_sec)} | {h(r.total_duration_sec)} | "
                     f"{r.total_energy_kwh:.3f} | {r.total_co2_country_g:.1f} | {r.total_co2_world_g:.1f} |")
    (out / "summary.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()

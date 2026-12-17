#!/usr/bin/env python3
"""Expose an MSA-only replicate (scripts/run_msa_only_reps.sh) as a precomputed-MSA tree.

runners/run_colabfold.sh then feeds each target's A3M to colabfold_batch instead of
searching, and records that MSA-only run's own CodeCarbon msa_build CSV as the build cost:

    <out>/mmseqs2/<target>/<name>.a3m
    <out>/mmseqs2_cost/<target>/{precomputed_cost.json, msa_build_carbon.json,
                                 carbon/colabfold_msa_build_emissions.csv}

Use with run_manifest_predictions.sh via
    COLABFOLD_PRECOMPUTED_MSA_ROOT=<out>/mmseqs2 COLABFOLD_PRECOMPUTED_COST_ROOT=<out>/mmseqs2_cost

Usage:
    python scripts/make_precomputed_msa_from_msa_only.py \
        --msa-only-run results/<TS>_colabfold_msa_only_rep5 --out results/<TS>_precomputed_msa_rep5
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import shutil
import sys
from pathlib import Path

WORLD_G_PER_KWH = 475.0


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--msa-only-run", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True, help="must not exist")
    args = ap.parse_args()
    run, out = args.msa_only_run, args.out
    if out.exists():
        sys.exit(f"{out} already exists")
    runtimes = {r["target"]: r for r in csv.DictReader(open(run / "msa_runtimes.csv"),
                                                       fieldnames=["target", "rc", "seconds", "a3m"])}
    targets = [r["target_id"] for r in csv.DictReader(open(run / "targets.csv"))]
    missing = [t for t in targets if t not in runtimes or runtimes[t]["rc"] != "0"]
    if missing:
        sys.exit(f"{run}: no successful MSA for {missing}")
    for target in targets:
        src = run / "predictions" / target / "colabfold"
        a3ms = sorted((src / "tmp_colabfold_msa_search").glob("*.a3m"))
        if len(a3ms) != 1:
            sys.exit(f"{target}: expected one A3M, found {len(a3ms)}")
        a3m = a3ms[0]
        (out / "mmseqs2" / target).mkdir(parents=True)
        shutil.copy2(a3m, out / "mmseqs2" / target / a3m.name)
        cost_dir = out / "mmseqs2_cost" / target
        (cost_dir / "carbon").mkdir(parents=True)
        shutil.copy2(src / "msa_build_carbon.json", cost_dir / "msa_build_carbon.json")
        emissions = src / "carbon" / "colabfold_msa_build_emissions.csv"
        shutil.copy2(emissions, cost_dir / "carbon" / "colabfold_msa_build_emissions.csv")
        row = list(csv.DictReader(open(emissions)))[-1]
        energy = float(row["energy_consumed"])
        cost = {
            "tool": "colabfold_search (GPU MMseqs2)",
            "replicate": run.name,
            "target_id": target,
            "msa_build_runtime_sec": float(runtimes[target]["seconds"]),
            "msa_build_energy_consumed_kwh": energy,
            "msa_build_carbon_emissions_g": energy * WORLD_G_PER_KWH,
            "codecarbon_version": row.get("codecarbon_version", ""),
            "source_run": str(run),
            "a3m_md5": hashlib.md5(a3m.read_bytes()).hexdigest(),
        }
        (cost_dir / "precomputed_cost.json").write_text(json.dumps(cost, indent=2) + "\n")
    print(f"{len(targets)} targets -> {out}")


if __name__ == "__main__":
    main()

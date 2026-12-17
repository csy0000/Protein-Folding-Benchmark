#!/usr/bin/env python3
"""Run scripts/run_af2_split_pipeline.py under an external CodeCarbon tracker.

    python scripts/run_af2_tracked.py <run_af2_split_pipeline.py arguments>

Selected by runners/run_af2.sh when AF2_EXTERNAL_TRACKER=1 (protocol v1, from round 2 on).

Why: CodeCarbon 3.2.3's RAPL reader is not thread-safe. Inside the AF2 process, where JAX
keeps the CPU busy, its per-second measurement threads stall and then overlap, and a stale
counter reading is taken for a counter wrap: one or two whole RAPL ranges (0.0729 kWh each)
are added to the stage's CPU energy (8 of 135 AF2 stages in round 1). This wrapper tracks
AF2 the way every other model is tracked: the tracker runs in this small, otherwise idle
process and AF2 runs as its child, so process-mode RAM still covers AF2.

Exactly one stage is tracked per call: the msa_features stage (--features-only / step 2) or
the inference stage with reused features (step 3). Runtime and energy then cover the same
window, the whole AF2 process (start-up, model loading and the stage), as for the other
models. After a successful run the stage's runtime and carbon fields are written into
af2_stage_metadata.csv, and into precomputed_cost.json (msa_features) or metadata.json
(inference), where the in-process tracker would have put them. The CodeCarbon CSV keeps the
in-process name, <target>_af2_<stage>_emissions.csv.

Deliberately imports nothing from AlphaFold/JAX: the tracker process must stay idle.
"""
from __future__ import annotations

import argparse
import csv
import json
import os
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from carbon_tracking import CarbonRunTracker  # noqa: E402

PIPELINE = HERE / "run_af2_split_pipeline.py"
CARBON_FIELDS = {  # af2_stage_metadata.csv column -> CarbonRunTracker.stop() key
    "stage_carbon_emissions_kg": "carbon_emissions_kg",
    "stage_carbon_emissions_g": "carbon_emissions_g",
    "stage_energy_consumed_kwh": "carbon_energy_consumed_kwh",
    "stage_carbon_country_iso_code": "carbon_country_iso_code",
    "stage_carbon_intensity_mode": "carbon_intensity_mode",
    "stage_carbon_intensity_g_per_kwh": "carbon_intensity_g_per_kwh",
}
NOTE = " CodeCarbon tracked externally (scripts/run_af2_tracked.py): runtime and energy cover the whole AF2 process."


def target_id_from_fasta(path: Path) -> str:
    """Same rule as run_af2_split_pipeline.read_fasta()."""
    for line in path.read_text().splitlines():
        if line.strip().startswith(">"):
            return line.strip()[1:].split()[0] or path.stem
    return path.stem


def update_stage_rows(path: Path, stage: str, runtime_sec: float, carbon: dict) -> dict | None:
    if not path.is_file():
        return None
    with path.open(newline="") as f:
        reader = csv.DictReader(f)
        fields, rows = reader.fieldnames, list(reader)
    idx = max((i for i, r in enumerate(rows) if r["stage"] == stage), default=None)
    if idx is None:
        return None
    row = rows[idx]
    row["stage_runtime_sec"] = f"{runtime_sec:.6f}"
    for col, key in CARBON_FIELDS.items():
        row[col] = carbon.get(key, "")
    row["notes"] = (row.get("notes") or "") + NOTE
    with path.open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)
    return row


def num(value) -> float:
    try:
        return float(value or 0.0)
    except (TypeError, ValueError):
        return 0.0


def main() -> None:
    argv = [a for a in sys.argv[1:] if a != "--track-carbon"]
    p = argparse.ArgumentParser(add_help=False)
    p.add_argument("--fasta", required=True)
    p.add_argument("--output-dir", required=True)
    p.add_argument("--stage-metadata-csv", default=os.environ.get("AF2_STAGE_METADATA_CSV", ""))
    p.add_argument("--carbon-output-dir", default=os.environ.get("AF2_CARBON_OUTPUT_DIR", ""))
    p.add_argument("--carbon-country-iso-code", default=os.environ.get("AF2_CARBON_COUNTRY_ISO_CODE", "WORLD"))
    p.add_argument("--carbon-project-name", default=os.environ.get("AF2_CARBON_PROJECT_NAME", "protein_folding_benchmark"))
    p.add_argument("--carbon-measure-power-secs", type=float,
                   default=float(os.environ.get("AF2_CARBON_MEASURE_POWER_SECS", "1.0")))
    p.add_argument("--features-only", action="store_true", default=os.environ.get("AF2_FEATURES_ONLY", "") == "1")
    p.add_argument("--reuse-features-from", default=os.environ.get("AF2_REUSE_FEATURES_FROM", ""))
    args, _ = p.parse_known_args(argv)

    if args.features_only:
        stage = "msa_features"
    elif args.reuse_features_from:
        stage = "inference"
    else:
        raise SystemExit("run_af2_tracked.py tracks one stage per call: use --features-only, "
                         "or reuse features (AF2_REUSE_FEATURES_FROM) for inference")

    out = Path(args.output_dir)
    carbon_dir = Path(args.carbon_output_dir) if args.carbon_output_dir else out / "carbon"
    target_id = target_id_from_fasta(Path(args.fasta))
    tracker = CarbonRunTracker(
        enabled=True,
        output_dir=carbon_dir,
        country_iso_code=args.carbon_country_iso_code,
        project_name=args.carbon_project_name,
        measure_power_secs=args.carbon_measure_power_secs,
        run_label=f"{target_id}_af2_{stage}",
    )
    start = time.perf_counter()
    tracker.start()
    try:
        rc = subprocess.run([sys.executable, str(PIPELINE), *argv], check=False).returncode
    finally:
        carbon = tracker.stop()
    runtime = time.perf_counter() - start
    if rc != 0:
        raise SystemExit(rc)

    stage_csvs = {out / "af2_stage_metadata.csv"}
    if args.stage_metadata_csv:
        stage_csvs.add(Path(args.stage_metadata_csv))
    rows = [r for r in (update_stage_rows(path, stage, runtime, carbon) for path in stage_csvs) if r]
    if not rows:
        raise SystemExit(f"no {stage} row in {sorted(map(str, stage_csvs))}")
    row = rows[0]

    if stage == "msa_features":
        cost_path = out / "precomputed_cost.json"
        cost = json.loads(cost_path.read_text())
        cost.update({
            "msa_feature_runtime_sec": row["stage_runtime_sec"],
            "msa_feature_energy_consumed_kwh": row["stage_energy_consumed_kwh"],
            "msa_feature_carbon_emissions_g": row["stage_carbon_emissions_g"],
            "af2_feature_stage": row,
            "carbon_tracking": "external (scripts/run_af2_tracked.py)",
        })
        cost_path.write_text(json.dumps(cost, indent=2) + "\n")
    else:
        meta_path = out / "metadata.json"
        meta = json.loads(meta_path.read_text())
        meta.update({
            "af2_inference_runtime_sec": row["stage_runtime_sec"],
            "af2_inference_carbon_emissions_g": num(row["stage_carbon_emissions_g"]),
            "af2_inference_energy_consumed_kwh": num(row["stage_energy_consumed_kwh"]),
            "af2_inference_stage": row,
            "carbon_tracking": "external (scripts/run_af2_tracked.py)",
        })
        meta["total_runtime_sec"] = f"{num(meta['msa_feature_runtime_sec']) + runtime:.6f}"
        meta["total_carbon_emissions_g"] = num(meta["msa_feature_carbon_emissions_g"]) + meta["af2_inference_carbon_emissions_g"]
        meta["total_energy_consumed_kwh"] = num(meta["msa_feature_energy_consumed_kwh"]) + meta["af2_inference_energy_consumed_kwh"]
        meta_path.write_text(json.dumps(meta, indent=2) + "\n")


if __name__ == "__main__":
    main()

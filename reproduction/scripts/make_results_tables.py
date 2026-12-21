#!/usr/bin/env python3
"""Print the benchmark's headline tables (accuracy, cost, MSA split, device energy).

Reads the per-replicate combine folders plus the output of
scripts/06_summarize_across_reps.py and writes one Markdown file with the same
tables the main README reports. Every "mean ± std" is across replicates; each
replicate value is itself a mean (accuracy) or a sum (cost) over the 45 targets.

Usage (from repo root):
    python reproduction/scripts/make_results_tables.py \
        --run-dirs results/<TS>_combine-8models-gpu_rep1 \
                   results/<TS>_combine-8models-gpu_rep2 \
                   results/<TS>_combine-8models-gpu_rep3 \
        --summary-dir results/replicate_summary \
        --out reproduction_output/RESULTS.md \
        --accuracy-csv reproduction_output/accuracy_per_rep.csv
"""

from __future__ import annotations

import argparse
import csv
import statistics
import sys
from pathlib import Path

MODEL_ORDER = ["colabfold", "af2_mmseqs2", "openfold", "protenix", "af2", "boltz2",
               "esmfold", "chai1", "omegafold"]
MSA_LABEL = {
    "colabfold": "ColabFold/MMseqs2",
    "openfold": "ColabFold/MMseqs2 (shared)",
    "protenix": "ColabFold/MMseqs2 (shared)",
    "boltz2": "ColabFold/MMseqs2 (shared)",
    "af2": "Official AF2 DBs",
    "af2_mmseqs2": "ColabFold/MMseqs2 (shared), no templates",
    "esmfold": "None (language model)",
    "chai1": "None (embedding)",
    "omegafold": "None (language model)",
}
# (summary column, table header, digits)
ACCURACY_METRICS = [
    ("mean_best_lddt_ca", "Mean lDDT-Cα", 4),
    ("mean_best_tmalign_tm_score_ref", "Mean TM-score", 4),
    ("mean_best_gdt_ts_percent", "Mean GDT_TS (%)", 2),
    ("mean_best_ca_rmsd", "Mean Cα-RMSD (Å)", 3),
]


def read_csv(path: Path) -> list[dict[str, str]]:
    if not path.is_file():
        raise SystemExit(f"Missing required file: {path}")
    with path.open(newline="") as fh:
        return list(csv.DictReader(fh))


def num(value: str | None) -> float | None:
    try:
        return float(value) if value not in (None, "") else None
    except ValueError:
        return None


def mean_std(values: list[float]) -> tuple[float, float]:
    mean = statistics.fmean(values)
    std = statistics.stdev(values) if len(values) > 1 else 0.0
    return mean, std


def fmt(values: list[float], digits: int, scale: float = 1.0) -> str:
    if not values:
        return "n/a"
    mean, std = mean_std([v * scale for v in values])
    if len(values) == 1:
        return f"{mean:.{digits}f} (n=1)"
    return f"{mean:.{digits}f} ± {std:.{digits}f}"


def ordered(models) -> list[str]:
    models = set(models)
    return [m for m in MODEL_ORDER if m in models] + sorted(models - set(MODEL_ORDER))


def accuracy_section(run_dirs: list[Path], labels: list[str], accuracy_csv: Path | None) -> list[str]:
    per_rep: dict[str, dict[str, dict[str, float]]] = {}
    long_rows = []
    for label, run_dir in zip(labels, run_dirs):
        for row in read_csv(run_dir / "scores" / "all_targets_model_summary.csv"):
            model = row["model"]
            values = {col: num(row.get(col)) for col, _, _ in ACCURACY_METRICS}
            per_rep.setdefault(model, {})[label] = values
            long_rows.append({"rep": label, "model": model,
                              "n_targets_success": row.get("n_targets_success", ""),
                              **{col: values[col] for col, _, _ in ACCURACY_METRICS}})
    if accuracy_csv:
        accuracy_csv.parent.mkdir(parents=True, exist_ok=True)
        with accuracy_csv.open("w", newline="") as fh:
            writer = csv.DictWriter(fh, fieldnames=list(long_rows[0].keys()))
            writer.writeheader()
            writer.writerows(long_rows)

    lines = [
        f"## Accuracy (n={len(run_dirs)})",
        "",
        "Mean ± sample std **across replicates**; each replicate value is the mean over the 45 targets.",
        "",
        "| Model | " + " | ".join(h for _, h, _ in ACCURACY_METRICS) + " | MSA |",
        "|---|" + "---:|" * len(ACCURACY_METRICS) + "---|",
    ]
    models = sorted(per_rep, key=lambda m: -statistics.fmean(
        v["mean_best_lddt_ca"] for v in per_rep[m].values() if v["mean_best_lddt_ca"] is not None))
    for model in models:
        cells = []
        for col, _, digits in ACCURACY_METRICS:
            vals = [v[col] for v in per_rep[model].values() if v[col] is not None]
            cells.append(fmt(vals, digits))
        lines.append(f"| {model} | " + " | ".join(cells) + f" | {MSA_LABEL.get(model, '')} |")
    return lines + [""]


def cost_section(summary_dir: Path) -> list[str]:
    per_rep = read_csv(summary_dir / "reps_per_rep_model_cost.csv")
    by_model: dict[str, list[dict[str, str]]] = {}
    for row in per_rep:
        by_model.setdefault(row["model"], []).append(row)

    lines = [
        "## Cost per model (attributed)",
        "",
        "Hours and grams CO₂e summed over the 45 targets, mean ± std across replicates. The shared "
        "ColabFold MSA is charged to every model that consumes it, so these rows compare models "
        "but are **not additive**. A model whose MSA was built in some replicates and reused in "
        "others (af2) is shown split by stage instead of averaged.",
        "",
        "| Model | Total runtime (h) | Inference runtime (h) | MSA build (h) | Total CO₂ (g) | Inference CO₂ (g) |",
        "|---|---:|---:|---:|---:|---:|",
    ]
    for model in ordered(by_model):
        rows = by_model[model]
        msa = [num(r["msa_build_runtime_sec"]) or 0.0 for r in rows]
        inf_h = [num(r["inference_runtime_sec"]) / 3600 for r in rows]
        inf_co2 = [num(r["inference_co2_g"]) for r in rows]
        if any(m > 0 for m in msa) and not all(m > 0 for m in msa):
            built = [r for r in rows if (num(r["msa_build_runtime_sec"]) or 0) > 0]
            msa_h = [num(r["msa_build_runtime_sec"]) / 3600 for r in built]
            msa_co2 = [num(r["total_co2_g"]) - num(r["inference_co2_g"]) for r in built]
            lines.append(
                f"| {model} | MSA {fmt(msa_h, 2)} + inference {fmt(inf_h, 2)} | {fmt(inf_h, 2)} | "
                f"{fmt(msa_h, 2)} | MSA {fmt(msa_co2, 0)} + inference {fmt(inf_co2, 0)} | {fmt(inf_co2, 0)} |"
            )
            continue
        total_h = [num(r["total_runtime_sec"]) / 3600 for r in rows]
        total_co2 = [num(r["total_co2_g"]) for r in rows]
        msa_h = [m / 3600 for m in msa]
        lines.append(
            f"| {model} | {fmt(total_h, 2)} | {fmt(inf_h, 2)} | "
            f"{fmt(msa_h, 2) if any(msa_h) else '—'} | {fmt(total_co2, 0)} | {fmt(inf_co2, 0)} |"
        )

    totals = read_csv(summary_dir / "reps_benchmark_cost_totals.csv")
    lines += [
        "",
        "### Whole benchmark per replicate (shared MSA counted once)",
        "",
        "| Replicate | Inference (h) | MSA, deduplicated (h) | Incremental total (h) | Incremental CO₂ (g) |",
        "|---|---:|---:|---:|---:|",
    ]
    for row in totals:
        lines.append(
            f"| {row['rep']} | {num(row['sum_inference_runtime_sec']) / 3600:.2f} | "
            f"{num(row['sum_msa_build_dedup_runtime_sec']) / 3600:.2f} | "
            f"{num(row['benchmark_incremental_runtime_sec']) / 3600:.2f} | "
            f"{num(row['benchmark_incremental_co2_g']):.0f} |"
        )
    return lines + [""]


def msa_section(summary_dir: Path) -> list[str]:
    """MSA build vs inference, per MSA *builder* only (no re-charged copies)."""
    stages = read_csv(summary_dir / "reps_device_energy_by_stage.csv")
    own = [r for r in stages if r["attributed"].strip().lower() == "false"]
    groups: dict[tuple[str, str], list[dict[str, str]]] = {}
    for row in own:
        groups.setdefault((row["model"], row["stage"]), []).append(row)
    lines = [
        "## MSA build vs inference (CodeCarbon stages, as actually run)",
        "",
        "One row per (model, stage) that the model itself executed; re-charged shared-MSA copies "
        "are excluded. Wall time is CodeCarbon's stage timer summed over 45 targets.",
        "",
        "| Model | Stage | Wall time (h) | Energy (kWh) | CPU (kWh) | GPU (kWh) | RAM (kWh) | n reps |",
        "|---|---|---:|---:|---:|---:|---:|---:|",
    ]
    stage_rank = {"msa_features": 0, "msa_build": 1, "inference": 2}
    for (model, stage) in sorted(groups, key=lambda k: (ordered(m for m, _ in groups).index(k[0]),
                                                         stage_rank.get(k[1], 9))):
        rows = groups[(model, stage)]
        col = lambda c: [num(r[c]) for r in rows if num(r[c]) is not None]  # noqa: E731
        lines.append(
            f"| {model} | {stage} | {fmt([w / 3600 for w in col('wall_time_sec')], 2)} | "
            f"{fmt(col('measured_energy_kwh'), 4)} | {fmt(col('cpu_energy_kwh'), 4)} | "
            f"{fmt(col('gpu_energy_kwh'), 4)} | {fmt(col('ram_energy_kwh'), 4)} | {len(rows)} |"
        )
    return lines + [""]


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--run-dirs", nargs="+", required=True, type=Path)
    ap.add_argument("--labels", nargs="*", default=None)
    ap.add_argument("--summary-dir", required=True, type=Path,
                    help="Output dir of scripts/06_summarize_across_reps.py")
    ap.add_argument("--out", required=True, type=Path)
    ap.add_argument("--accuracy-csv", type=Path, default=None,
                    help="Also write per-replicate, per-model accuracy as a long CSV.")
    ap.add_argument("--msa-source", choices=["build", "precomputed"], default="build",
                    help="precomputed: the MSA build costs are published values; say so in the output")
    args = ap.parse_args()

    labels = args.labels or [f"rep{i + 1}" for i in range(len(args.run_dirs))]
    if len(labels) != len(args.run_dirs):
        raise SystemExit("--labels must match --run-dirs in length")
    for run_dir in args.run_dirs:
        if not run_dir.is_dir():
            raise SystemExit(f"Run directory not found: {run_dir}")

    lines = ["# Benchmark results", "", "Replicates:", ""]
    lines += [f"- `{label}` → `{run_dir}`" for label, run_dir in zip(labels, args.run_dirs)]
    lines += [""]
    if args.msa_source == "precomputed":
        lines += [
            "> **MSA source: precomputed.** Every model ran on the published MSAs. The MSA build "
            "runtime, energy and CO₂ below (MSA build columns, `msa_build`/`msa_features` stages) "
            "are the published measurements shipped with those MSAs, not this machine's. "
            "Inference cost is measured on this machine.",
            "",
        ]
    lines += accuracy_section(args.run_dirs, labels, args.accuracy_csv)
    lines += cost_section(args.summary_dir)
    lines += msa_section(args.summary_dir)

    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text("\n".join(lines) + "\n")
    sys.stdout.write("\n".join(lines) + "\n")
    print(f"\nWrote {args.out}", file=sys.stderr)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Compare a reproduction's results against the published reference numbers.

Accuracy gets a PASS/WARN/FAIL verdict per model. Cost is hardware-dependent, so it
is reported as a ratio (yours / reference) with no verdict.

Tolerances, per model, on the across-replicate mean lDDT-Cα:
  * PASS  |Δ| <= max(0.005, 3 * sqrt(std_ref² + std_yours²))
  * WARN  |Δ| <= 2 × the PASS tolerance
  * FAIL  otherwise
0.005 is the floor because even fixed-seed GPU runs drift ~1e-4 per target and a
different GPU model changes floating-point reduction order. esmfold and omegafold are
deterministic on one machine, so they are also checked per target.

Usage (from repo root):
    python reproduction/scripts/compare_to_reference.py \
        --accuracy-csv reproduction_output/accuracy_per_rep.csv \
        --run-dirs <rep1 combine dir> <rep2 combine dir> <rep3 combine dir> \
        --summary-dir results/replicate_summary \
        --out reproduction_output/COMPARISON.md
"""

from __future__ import annotations

import argparse
import csv
import math
import statistics
import sys
from pathlib import Path

REFERENCE_DIR = Path(__file__).resolve().parent.parent / "reference"
DETERMINISTIC = ("esmfold", "omegafold")
# Protocol v1 runs all nine models in every round, so a missing model is a failure.
PER_TARGET_TOL = 0.01


def read_csv(path: Path) -> list[dict[str, str]]:
    if not path.is_file():
        raise SystemExit(f"Missing required file: {path}")
    with path.open(newline="") as fh:
        return list(csv.DictReader(fh))


def stats(values: list[float]) -> tuple[float, float]:
    return statistics.fmean(values), (statistics.stdev(values) if len(values) > 1 else 0.0)


def per_model(rows: list[dict[str, str]], column: str) -> dict[str, list[float]]:
    out: dict[str, list[float]] = {}
    for row in rows:
        try:
            out.setdefault(row["model"], []).append(float(row[column]))
        except (TypeError, ValueError):
            continue
    return out


def per_target_lddt(run_dirs: list[Path]) -> dict[tuple[str, str, str], float]:
    """(rep label, target, model) -> lDDT-Cα from each run dir's per-target score CSVs."""
    out = {}
    for i, run_dir in enumerate(run_dirs):
        for path in sorted((run_dir / "scores").glob("*_scores.csv")):
            for row in read_csv(path):
                target = row.get("target_id") or path.name.replace("_scores.csv", "")
                if row.get("model") and row.get("lddt_ca"):
                    out[(f"rep{i + 1}", target, row["model"])] = float(row["lddt_ca"])
    return out


def subset_means(scores: dict[tuple[str, str, str], float], targets: set[str]) -> dict[str, list[float]]:
    """model -> one mean-over-targets value per replicate, restricted to `targets`."""
    by: dict[tuple[str, str], list[float]] = {}
    for (rep, target, model), value in scores.items():
        if target in targets:
            by.setdefault((model, rep), []).append(value)
    out: dict[str, list[float]] = {}
    for (model, _rep), values in sorted(by.items()):
        out.setdefault(model, []).append(statistics.fmean(values))
    return out


def accuracy_lines(yours_csv: Path, run_dirs: list[Path]) -> tuple[list[str], int]:
    ref_scores = {(r["rep"], r["target_id"], r["model"]): float(r["lddt_ca"])
                  for r in read_csv(REFERENCE_DIR / "expected_per_target_scores.csv") if r["lddt_ca"]}
    your_scores = per_target_lddt(run_dirs)
    ref_targets = {t for _, t, _ in ref_scores}
    your_targets = {t for _, t, _ in your_scores}
    common = ref_targets & your_targets
    if your_targets == ref_targets:
        ref = per_model(read_csv(REFERENCE_DIR / "expected_accuracy_per_rep.csv"), "mean_best_lddt_ca")
        yours = per_model(read_csv(yours_csv), "mean_best_lddt_ca")
        scope = f"all {len(common)} targets"
    else:
        # Partial run (e.g. a test on a few targets): compare like with like, i.e. the
        # reference restricted to the same targets.
        ref = subset_means(ref_scores, common)
        yours = subset_means(your_scores, common)
        scope = f"SUBSET of {len(common)} targets ({', '.join(sorted(common))}); not the full benchmark"
    lines = [
        "## Accuracy: mean lDDT-Cα across replicates",
        "",
        f"Scope: {scope}.",
        "",
        "| Model | Reference | Yours | Δ | Tolerance | Verdict |",
        "|---|---:|---:|---:|---:|---|",
    ]
    failures = 0
    for model in sorted(ref, key=lambda m: -stats(ref[m])[0]):
        r_mean, r_std = stats(ref[model])
        if model not in yours:
            lines.append(f"| {model} | {r_mean:.4f} | missing | | | FAIL |")
            failures += 1
            continue
        y_mean, y_std = stats(yours[model])
        tol = max(0.005, 3 * math.sqrt(r_std ** 2 + y_std ** 2))
        delta = y_mean - r_mean
        verdict = "PASS" if abs(delta) <= tol else ("WARN" if abs(delta) <= 2 * tol else "FAIL")
        failures += verdict == "FAIL"
        lines.append(f"| {model} | {r_mean:.4f} ± {r_std:.4f} | {y_mean:.4f} ± {y_std:.4f} | "
                     f"{delta:+.4f} | {tol:.4f} | {verdict} |")
    return lines + [""], failures


def per_target_lines(run_dirs: list[Path]) -> list[str]:
    ref: dict[tuple[str, str], list[float]] = {}
    for row in read_csv(REFERENCE_DIR / "expected_per_target_scores.csv"):
        if row["model"] in DETERMINISTIC and row["lddt_ca"]:
            ref.setdefault((row["target_id"], row["model"]), []).append(float(row["lddt_ca"]))
    yours: dict[tuple[str, str], list[float]] = {}
    for run_dir in run_dirs:
        for path in sorted((run_dir / "scores").glob("*_scores.csv")):
            for row in read_csv(path):
                target = row.get("target_id") or path.name.replace("_scores.csv", "")
                if row.get("model") in DETERMINISTIC and row.get("lddt_ca"):
                    yours.setdefault((target, row["model"]), []).append(float(row["lddt_ca"]))
    lines = [
        f"## Per-target check for deterministic models ({', '.join(DETERMINISTIC)})",
        "",
        f"Targets whose lDDT-Cα differs from the reference by more than {PER_TARGET_TOL}. "
        "Same software + same weights should land within ~1e-3 even on a different GPU.",
        "",
    ]
    off = []
    your_targets = {t for t, _ in yours}
    for key, ref_vals in sorted(ref.items()):
        if key[0] not in your_targets:
            continue
        if key not in yours:
            off.append(f"- {key[1]} {key[0]}: missing in your results")
            continue
        delta = statistics.fmean(yours[key]) - statistics.fmean(ref_vals)
        if abs(delta) > PER_TARGET_TOL:
            off.append(f"- {key[1]} {key[0]}: Δ {delta:+.4f}")
    lines += off or ["All targets within tolerance."]
    return lines + [""]


def cost_lines(summary_dir: Path, full: bool) -> list[str]:
    if not full:
        return ["## Cost", "", "Skipped: the reference cost is summed over all 45 targets, so a "
                "partial run cannot be compared. See RESULTS.md for this run's own cost tables.", ""]
    ref = per_model(read_csv(REFERENCE_DIR / "expected_cost_per_rep.csv"), "inference_runtime_sec")
    yours = per_model(read_csv(summary_dir / "reps_per_rep_model_cost.csv"), "inference_runtime_sec")
    lines = [
        "## Cost: ratio to reference (informational, hardware-dependent)",
        "",
        "Reference hardware: 1 × RTX A5000 (24 GB), Xeon Gold 6240R (24 cores). A ratio far from 1 "
        "is expected on different hardware and is **not** a reproduction failure.",
        "",
        "| Model | Reference inference (h) | Yours (h) | Ratio |",
        "|---|---:|---:|---:|",
    ]
    for model in sorted(ref):
        r = stats(ref[model])[0] / 3600
        if model not in yours:
            lines.append(f"| {model} | {r:.2f} | missing | |")
            continue
        y = stats(yours[model])[0] / 3600
        lines.append(f"| {model} | {r:.2f} | {y:.2f} | {y / r:.2f} |")

    your_rows = read_csv(summary_dir / "reps_benchmark_cost_totals.csv")
    n_models = your_rows[0].get("n_models", "9") if your_rows else "9"
    if n_models != "9":
        lines += ["", f"**Only {n_models} models in your totals; protocol v1 rounds carry 9.**"]
    ref_tot = [float(r["benchmark_incremental_runtime_sec"]) / 3600
               for r in read_csv(REFERENCE_DIR / "expected_benchmark_cost_totals.csv")]
    your_tot = [float(r["benchmark_incremental_runtime_sec"]) / 3600 for r in your_rows]
    lines += ["", "Whole-benchmark incremental runtime per round, 9 models (h): reference "
              + ", ".join(f"{v:.2f}" for v in ref_tot) + "; yours " + ", ".join(f"{v:.2f}" for v in your_tot)
              + ". Every round includes AF2's ~20 h database search (step 2)."]
    return lines + [""]


# Protocol v1's fixed measurement setup (protocol/config.env). Energy numbers recorded
# under any other combination are not comparable with the reference, so they get their own
# verdict rather than being silently folded into the cost table.
PROTOCOL_CODECARBON = "3.2.3"
PROTOCOL_TRACKING_MODE = "process"
PROTOCOL_COUNTRY = "KOR"


def measurement_lines(run_dirs: list[Path]) -> tuple[list[str], int]:
    """Every CodeCarbon record in the run must carry protocol v1's version/mode/grid."""
    seen: dict[tuple[str, str, str], int] = {}
    for run_dir in run_dirs:
        for path in run_dir.glob("**/*emissions*.csv"):
            for row in read_csv(path):
                key = (row.get("codecarbon_version", "?"), row.get("tracking_mode", "?"),
                       row.get("country_iso_code", "?"))
                seen[key] = seen.get(key, 0) + 1
    want = (PROTOCOL_CODECARBON, PROTOCOL_TRACKING_MODE, PROTOCOL_COUNTRY)
    total = sum(seen.values())
    lines = [
        "## Measurement setup (CodeCarbon)",
        "",
        f"Protocol v1 records every stage with CodeCarbon **{PROTOCOL_CODECARBON}**, "
        f"`tracking_mode={PROTOCOL_TRACKING_MODE}`, grid `{PROTOCOL_COUNTRY}`. A different "
        "CodeCarbon version measures CPU energy by a different method, so its kWh are not "
        "comparable with the reference even on identical hardware.",
        "",
        "| CodeCarbon | tracking_mode | country | stages | |",
        "|---|---|---|---:|---|",
    ]
    for key in sorted(seen, key=lambda k: -seen[k]):
        lines.append(f"| {key[0]} | {key[1]} | {key[2]} | {seen[key]} | "
                     + ("as protocol v1" if key == want else "**does not match protocol v1**") + " |")
    if not seen:
        lines.append("| | | | 0 | **no CodeCarbon records found** |")
    off = total - seen.get(want, 0)
    fix = ("Re-run `bash protocol/00_setup_codecarbon.sh` and check that RAPL is readable "
           "(`sudo chmod o+r /sys/class/powercap/intel-rapl:*/energy_uj`), then re-run the "
           "affected round. Accuracy is unaffected; energy and CO2 are.")
    if not seen:
        lines += ["", "**No CodeCarbon records were found in these run directories at all**, so "
                  "nothing about the energy numbers could be verified. " + fix]
        return lines + [""], 1
    if off:
        lines += ["", f"**{off} of {total} stage(s) were not recorded under protocol v1's "
                  f"setup.** " + fix]
        return lines + [""], off
    lines += ["", f"All {total} stages match protocol v1."]
    return lines + [""], 0


def precomputed_msa_lines(run_dirs: list[Path], package: Path) -> tuple[list[str], int]:
    """With precomputed MSAs, every MSA build cost must be the published one, per target.

    colabfold carries its replicate's MMseqs2 build and af2 its replicate's AF2 search
    (rep1's for replicates the package does not have; package v1 has AF2 for rep1 only).
    Anything else means the cost plumbing broke.
    """
    published: dict[tuple[str, str, str], dict[str, str]] = {
        (r["msa"], r["rep"], r["target_id"]): r for r in read_csv(package / "msa_cost_per_target.csv")}
    package_reps = {msa: {rep for m, rep, _ in published if m == msa} for msa in ("mmseqs2", "af2")}
    bad, checked = [], 0
    for i, run_dir in enumerate(run_dirs):
        label = f"rep{i + 1}"
        for row in read_csv(run_dir / "metadata" / "prediction_manifest.csv"):
            model, target = row["model"], row["domain_id"]
            msa = {"colabfold": "mmseqs2", "af2": "af2"}.get(model)
            if msa is None:
                continue
            want = published.get((msa, label if label in package_reps[msa] else "rep1", target))
            if want is None:
                bad.append(f"- {label} {model} {target}: not in the precomputed package")
                continue
            checked += 1
            got_rt = float(row.get("msa_build_runtime_sec") or 0)
            got_co2 = float(row.get("msa_build_carbon_emissions_g") or 0)
            if abs(got_rt - float(want["runtime_sec"])) > 1e-3 or abs(got_co2 - float(want["co2_g"])) > 1e-6:
                bad.append(f"- {label} {model} {target}: {got_rt:.1f} s / {got_co2:.2f} g, "
                           f"published {float(want['runtime_sec']):.1f} s / {float(want['co2_g']):.2f} g")
    lines = [
        "## MSA build cost (precomputed MSAs)",
        "",
        "This run used the published MSAs (`MSA_SOURCE=precomputed`), so the MSA build runtime, "
        "energy and CO₂ in RESULTS.md are the **published measurements**, not this machine's. "
        "Inference cost is measured here. Check that each MSA build row carries exactly the "
        f"published value: {checked} rows checked, {len(bad)} mismatched.",
        "",
    ]
    lines += bad or ["All MSA build costs equal the published values."]
    return lines + [""], len(bad)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--accuracy-csv", required=True, type=Path,
                    help="Written by make_results_tables.py --accuracy-csv")
    ap.add_argument("--run-dirs", nargs="+", required=True, type=Path)
    ap.add_argument("--summary-dir", required=True, type=Path)
    ap.add_argument("--out", required=True, type=Path)
    ap.add_argument("--precomputed-msa-dir", type=Path, default=None,
                    help="The run used MSA_SOURCE=precomputed with this package: check its MSA costs")
    args = ap.parse_args()

    acc, failures = accuracy_lines(args.accuracy_csv, args.run_dirs)
    full = not any("SUBSET" in line for line in acc)
    setup, setup_off = measurement_lines(args.run_dirs)
    lines = (["# Reproduction vs reference", ""] + acc + per_target_lines(args.run_dirs)
             + setup + cost_lines(args.summary_dir, full))
    cost_mismatches = 0
    if args.precomputed_msa_dir:
        msa_lines, cost_mismatches = precomputed_msa_lines(args.run_dirs, args.precomputed_msa_dir)
        lines += msa_lines
    lines.append(f"**Overall accuracy verdict: {'FAIL' if failures else 'PASS'}** "
                 f"({failures} model(s) outside tolerance).")
    lines.append(f"**Measurement setup: {'FAIL' if setup_off else 'PASS'}** "
                 f"({setup_off} stage(s) not under protocol v1's CodeCarbon setup).")
    if cost_mismatches:
        lines.append(f"**Precomputed MSA cost check: FAIL** ({cost_mismatches} row(s) differ from the published value).")
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text("\n".join(lines) + "\n")
    print("\n".join(lines))
    sys.exit(1 if failures or cost_mismatches or setup_off else 0)


if __name__ == "__main__":
    main()

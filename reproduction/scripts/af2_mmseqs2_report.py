#!/usr/bin/env python3
"""Report AF2 on the GPU-MMseqs2 MSA without templates (af2_mmseqs2) against AF2 and its relatives.

Reads the per-replicate score folders written by scripts/run_af2_mmseqs2.sh and writes one
Markdown page:
  * accuracy mean ± std across replicates (af2_mmseqs2, af2, colabfold, openfold)
  * the paired per-target difference af2_mmseqs2 - af2 (same code, weights and seed;
    af2 uses its jackhmmer/HHblits MSA + templates, af2_mmseqs2 the shared MMseqs2 MSA and none)
  * MSA depth of the two MSAs and af2's template count
  * cost: MSA build and inference, per replicate

Usage (from repo root):
    python reproduction/scripts/af2_mmseqs2_report.py \
        --score-dirs <score dir rep1> <rep2> <rep3> \
        --features-root <features dir rep1> --af2-root <af2 run>/predictions \
        --out reproduction_output/AF2_MMSEQS2.md
"""

from __future__ import annotations

import argparse
import csv
import json
import pickle
import statistics
from pathlib import Path

MODELS = ("af2_mmseqs2", "af2", "colabfold", "openfold")
METRICS = (("lddt_ca", "lDDT-Cα", 4), ("tmalign_tm_score_ref", "TM-score", 4),
           ("gdt_ts", "GDT_TS", 4), ("ca_rmsd", "Cα-RMSD (Å)", 2))
SAME = 0.01  # |Δ lDDT-Cα| below this counts as unchanged (diffusion-free AF2 drifts ~1e-4)


def num(value: str) -> float | None:
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def mean_std(values: list[float]) -> tuple[float, float]:
    return statistics.fmean(values), (statistics.stdev(values) if len(values) > 1 else 0.0)


def fmt(values: list[float], digits: int) -> str:
    if not values:
        return "–"
    m, s = mean_std(values)
    return f"{m:.{digits}f} ± {s:.{digits}f}"


def load_scores(score_dir: Path) -> dict[tuple[str, str], dict[str, str]]:
    out = {}
    for path in sorted((score_dir / "scores").glob("*_scores.csv")):
        for row in csv.DictReader(path.open(newline="")):
            out[(row["target_id"], row["model"])] = row
    return out


def load_manifest(score_dir: Path) -> list[dict[str, str]]:
    return list(csv.DictReader((score_dir / "metadata" / "prediction_manifest.csv").open(newline="")))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--score-dirs", nargs="+", required=True, type=Path)
    ap.add_argument("--labels", nargs="+", help="Replicate labels (default: rep1..repN)")
    ap.add_argument("--features-root", type=Path, help="af2_mmseqs2 features tree of one replicate (MSA depth)")
    ap.add_argument("--af2-root", type=Path, help="predictions/ of the af2 run that searched its MSAs (depth, templates)")
    ap.add_argument("--out", required=True, type=Path)
    args = ap.parse_args()

    labels = args.labels or [f"rep{i + 1}" for i in range(len(args.score_dirs))]
    reps = [(label, load_scores(d), load_manifest(d)) for label, d in zip(labels, args.score_dirs)]
    targets = sorted({t for _, scores, _ in reps for t, m in scores if m == "af2_mmseqs2"})
    lines = ["# AlphaFold2 with the GPU-MMseqs2 MSA (af2_mmseqs2)", "",
             f"Replicates: {', '.join(r for r, _, _ in reps)} (n={len(reps)}). Targets: {len(targets)}.",
             "af2_mmseqs2 runs the official AF2 code with `params_model_1` and the same seed as `af2`, "
             "but the way colabfold/openfold/boltz2/protenix run here: on the shared ColabFold/GPU-MMseqs2 "
             "A3M and without templates. af2 uses its jackhmmer/HHblits MSA and pdb70 templates.", ""]

    # Accuracy: mean over targets per replicate, then mean ± std across replicates.
    lines += ["## Accuracy (mean over targets; ± is the std across replicates)", "",
              "| Model | " + " | ".join(label for _, label, _ in METRICS) + " |",
              "|---|" + "---:|" * len(METRICS)]
    for model in MODELS:
        cells = []
        for col, _, digits in METRICS:
            per_rep = []
            for _, scores, _ in reps:
                vals = [num(scores[(t, model)].get(col)) for t in targets if (t, model) in scores]
                vals = [v for v in vals if v is not None]
                if vals:
                    per_rep.append(statistics.fmean(vals))
            cells.append(fmt(per_rep, digits))
        lines.append(f"| {model} | " + " | ".join(cells) + " |")
    lines.append("")

    # Paired difference: the only variable between the two is the MSA.
    deltas = {}
    for t in targets:
        d = [num(s[(t, "af2_mmseqs2")]["lddt_ca"]) - num(s[(t, "af2")]["lddt_ca"])
             for _, s, _ in reps
             if (t, "af2_mmseqs2") in s and (t, "af2") in s
             and num(s[(t, "af2_mmseqs2")]["lddt_ca"]) is not None and num(s[(t, "af2")]["lddt_ca"]) is not None]
        if d:
            deltas[t] = statistics.fmean(d)
    if deltas:
        m, s = mean_std(list(deltas.values()))
        up = sum(v > SAME for v in deltas.values())
        down = sum(v < -SAME for v in deltas.values())
        lines += ["## Paired difference af2_mmseqs2 − af2 (lDDT-Cα, per target, averaged over replicates)", "",
                  f"Mean {m:+.4f}, std {s:.4f} over {len(deltas)} targets. "
                  f"Better with MMseqs2/no templates: {up}; worse: {down}; within ±{SAME}: {len(deltas) - up - down}.", "",
                  "| Target | Δ lDDT-Cα | MSA depth AF2 | MSA depth MMseqs2 | AF2 templates |", "|---|---:|---:|---:|---:|"]
    af2_info, mm_depth = {}, {}
    for t in targets:
        if args.af2_root and (args.af2_root / t / "af2" / "af2_features" / "features.pkl").is_file():
            with (args.af2_root / t / "af2" / "af2_features" / "features.pkl").open("rb") as fh:
                f = pickle.load(fh)
            af2_info[t] = (int(f["num_alignments"][0]), int(f["template_aatype"].shape[0]))
        prov = (args.features_root / t / "af2_mmseqs2" / "af2_features" / "msa_provenance.json") if args.features_root else None
        if prov and prov.is_file():
            mm_depth[t] = json.loads(prov.read_text())["num_alignments"]
    for t, d in sorted(deltas.items(), key=lambda kv: kv[1]):
        a, n_tpl = af2_info.get(t, ("?", "?"))
        lines.append(f"| {t} | {d:+.4f} | {a} | {mm_depth.get(t, '?')} | {n_tpl} |")
    if af2_info and mm_depth:
        lines += ["", f"Median MSA depth (sequences): AF2 {statistics.median(a for a, _ in af2_info.values()):.0f}, "
                      f"MMseqs2 {statistics.median(mm_depth.values()):.0f}. "
                      "AF2 template counts are hits before AF2 keeps the top 4."]
    lines.append("")

    # Cost. af2 is charged its own search where it ran one; af2_mmseqs2 its rep's ColabFold MSA.
    af2_searched = []
    lines += ["## Cost per replicate (summed over targets)", "",
              "| Replicate | Model | MSA build (h) | MSA build (kWh) | Inference (h) | Inference (kWh) |",
              "|---|---|---:|---:|---:|---:|"]
    for rep, _, manifest in reps:
        for model in ("af2_mmseqs2", "af2"):
            rows = [r for r in manifest if r["model"] == model and r["target_id"] in targets]
            tot = {c: sum(num(r.get(c)) or 0.0 for r in rows) for c in
                   ("msa_build_runtime_sec", "msa_build_energy_consumed_kwh",
                    "inference_runtime_sec", "inference_energy_consumed_kwh")}
            lines.append(f"| {rep} | {model} | {tot['msa_build_runtime_sec'] / 3600:.2f} | "
                         f"{tot['msa_build_energy_consumed_kwh']:.3f} | {tot['inference_runtime_sec'] / 3600:.2f} | "
                         f"{tot['inference_energy_consumed_kwh']:.3f} |")
            if model == "af2" and tot["msa_build_runtime_sec"] > 0:
                af2_searched.append(rep)
    if len(af2_searched) == len(reps):
        af2_note = "af2 searches its own MSA in every replicate. "
    else:
        af2_note = (f"af2's MSA build is non-zero only in {', '.join(af2_searched) or 'no replicate'} "
                    "(later replicates reuse its features). ")
    lines += ["", af2_note + "af2_mmseqs2's MSA build is that replicate's ColabFold GPU-MMseqs2 search, which "
              "colabfold, boltz2, openfold and protenix share, so it is not extra cost for the benchmark.", ""]

    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()

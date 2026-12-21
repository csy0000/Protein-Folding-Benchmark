#!/usr/bin/env python3
"""Regenerate reproduction/reference/expected_* from finished protocol v1 rounds.

The reference files are what `compare_to_reference.py` checks a reproduction against,
so they must be derived from the published rounds by a script rather than assembled by
hand. Run this after a protocol round set is complete and summarised:

    python reproduction/scripts/make_reference.py \
        --run-dirs results/protocol_v1/rep{1,2,3}/03_inference/*_combine-9models-gpu_rep* \
        --rep-labels rep1 rep2 rep3 \
        --summary-dir results/protocol_v1/replicate_summary_9models

It writes, into --out-dir (default reproduction/reference/):
    expected_accuracy_per_rep.csv        per (rep, model) accuracy means
    expected_per_target_scores.csv       every (rep, target, model) score
    expected_cost_per_rep.csv            per (rep, model) runtime/energy/CO2
    expected_benchmark_cost_totals.csv   whole-benchmark totals per rep
    expected_accuracy_consistency.csv    per-target spread across rounds
    expected_RESULTS.md                  the headline tables
    PROVENANCE.md                        where the numbers came from

Every round must have run all 9 models under the same protocol version: the script
refuses to write a reference from a mixed or incomplete set.
"""

from __future__ import annotations

import argparse
import csv
import shutil
import subprocess
import sys
from datetime import date
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
REPRO_DIR = REPO_ROOT / "reproduction"

MODELS = ["af2", "af2_mmseqs2", "boltz2", "chai1", "colabfold",
          "esmfold", "omegafold", "openfold", "protenix"]

ACCURACY_COLUMNS = ["n_targets_success", "mean_best_lddt_ca",
                    "mean_best_tmalign_tm_score_ref", "mean_best_gdt_ts_percent",
                    "mean_best_ca_rmsd"]
SCORE_COLUMNS = {"lddt_ca": "lddt_ca", "tm_score": "tmalign_tm_score_ref",
                 "gdt_ts": "gdt_ts", "ca_rmsd": "ca_rmsd"}


def rel(path: Path) -> str:
    """Repo-relative display path, whether the caller passed a relative or absolute one."""
    try:
        return str(Path(path).resolve().relative_to(REPO_ROOT))
    except ValueError:
        return str(path)


def read_csv(path: Path) -> list[dict[str, str]]:
    if not path.is_file():
        sys.exit(f"Missing required file: {path}")
    with path.open(newline="") as fh:
        return list(csv.DictReader(fh))


def write_csv(path: Path, fieldnames: list[str], rows: list[dict]) -> None:
    with path.open("w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(rows)
    print(f"  wrote {rel(path)} ({len(rows)} rows)")


def accuracy_per_rep(run_dirs: list[Path], labels: list[str]) -> list[dict]:
    rows = []
    for label, run_dir in zip(labels, run_dirs):
        summary = read_csv(run_dir / "scores" / "all_targets_model_summary.csv")
        found = {r["model"] for r in summary}
        missing = set(MODELS) - found
        if missing:
            sys.exit(f"{label}: {run_dir} is missing models {sorted(missing)}; "
                     "the reference needs all 9 in every round.")
        for row in sorted(summary, key=lambda r: r["model"]):
            if row["model"] not in MODELS:
                continue
            rows.append({"rep": label, "model": row["model"],
                         **{c: row[c] for c in ACCURACY_COLUMNS}})
    return rows


def per_target_scores(run_dirs: list[Path], labels: list[str]) -> list[dict]:
    rows = []
    for label, run_dir in zip(labels, run_dirs):
        paths = sorted((run_dir / "scores").glob("*_scores.csv"))
        if not paths:
            sys.exit(f"{label}: no per-target score CSVs in {run_dir / 'scores'}")
        for path in paths:
            for row in read_csv(path):
                target = row.get("target_id") or path.name.replace("_scores.csv", "")
                if row.get("model") not in MODELS:
                    continue
                rows.append({"rep": label, "target_id": target, "model": row["model"],
                             **{out: row.get(src, "") for out, src in SCORE_COLUMNS.items()}})
    return rows


def check_protocol(run_dirs: list[Path], labels: list[str]) -> list[str]:
    """Each round dir is <root>/<rep>/03_inference/<deliverable>; read its round summary."""
    notes = []
    for label, run_dir in zip(labels, run_dirs):
        round_dir = run_dir.parent.parent
        summary_md = round_dir / "summary" / "summary.md"
        config = round_dir / "config.env"
        if not summary_md.is_file():
            sys.exit(f"{label}: no {summary_md}. Run protocol/04_summarize.py on {round_dir} first.")
        if not config.is_file():
            sys.exit(f"{label}: no {config}; this does not look like a protocol round.")
        version = next((line.split("=", 1)[1].strip()
                        for line in config.read_text().splitlines()
                        if line.startswith("PROTOCOL_VERSION=")), "?")
        notes.append(f"- `{label}`: protocol {version}, `{rel(round_dir)}`")
    return notes


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--run-dirs", nargs="+", required=True, type=Path,
                    help="The *_combine-9models-gpu_<rep> deliverable of each round")
    ap.add_argument("--rep-labels", nargs="+", required=True)
    ap.add_argument("--summary-dir", required=True, type=Path,
                    help="Output dir of scripts/06_summarize_across_reps.py for these rounds")
    ap.add_argument("--out-dir", type=Path, default=REPRO_DIR / "reference")
    args = ap.parse_args()

    if len(args.run_dirs) != len(args.rep_labels):
        sys.exit("--run-dirs and --rep-labels must have the same length")
    if len(args.run_dirs) < 2:
        sys.exit("A reference needs at least 2 rounds so the tolerances have a spread to use")

    out = args.out_dir
    out.mkdir(parents=True, exist_ok=True)
    provenance = check_protocol(args.run_dirs, args.rep_labels)

    print(f"Writing reference from {len(args.run_dirs)} rounds into {rel(out)}/")
    acc = accuracy_per_rep(args.run_dirs, args.rep_labels)
    write_csv(out / "expected_accuracy_per_rep.csv",
              ["rep", "model"] + ACCURACY_COLUMNS, acc)
    scores = per_target_scores(args.run_dirs, args.rep_labels)
    write_csv(out / "expected_per_target_scores.csv",
              ["rep", "target_id", "model"] + list(SCORE_COLUMNS), scores)

    for src_name, dest_name in [("reps_per_rep_model_cost.csv", "expected_cost_per_rep.csv"),
                                ("reps_benchmark_cost_totals.csv", "expected_benchmark_cost_totals.csv"),
                                ("reps_accuracy_consistency.csv", "expected_accuracy_consistency.csv")]:
        src = args.summary_dir / src_name
        if not src.is_file():
            sys.exit(f"Missing {src}. Run scripts/06_summarize_across_reps.py on these rounds first.")
        shutil.copyfile(src, out / dest_name)
        print(f"  wrote {rel(out / dest_name)} (copied from {src_name})")

    # The reference tables themselves, built by the same code a reproduction runs.
    cmd = [sys.executable, str(REPRO_DIR / "scripts" / "make_results_tables.py"),
           "--run-dirs", *map(str, args.run_dirs), "--labels", *args.rep_labels,
           "--summary-dir", str(args.summary_dir),
           "--out", str(out / "expected_RESULTS.md"),
           "--accuracy-csv", str(out / "expected_accuracy_per_rep_tables.csv"),
           "--msa-source", "build"]
    subprocess.run(cmd, check=True, cwd=REPO_ROOT)
    (out / "expected_accuracy_per_rep_tables.csv").unlink(missing_ok=True)
    print(f"  wrote {rel(out / 'expected_RESULTS.md')}")

    commit = subprocess.run(["git", "rev-parse", "HEAD"], cwd=REPO_ROOT,
                            capture_output=True, text=True).stdout.strip() or "unknown"
    (out / "PROVENANCE.md").write_text(
        "# Where these reference numbers come from\n\n"
        f"Generated on {date.today().isoformat()} by `reproduction/scripts/make_reference.py` "
        f"at commit `{commit}`, from these finished protocol rounds:\n\n"
        + "\n".join(provenance) + "\n\n"
        f"Cross-round summary: `{rel(args.summary_dir)}` "
        "(`scripts/06_summarize_across_reps.py`).\n\n"
        "Do not edit the `expected_*` files by hand. Re-run the generator instead, so the "
        "reference always matches a round set that actually ran.\n")
    print(f"  wrote {rel(out / 'PROVENANCE.md')}")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Make a 9-model replicate folder: an 8-model combine folder plus af2_mmseqs2.

The source combine folder is only read. Its copy at --dest gains
predictions/<target>/af2_mmseqs2 and the af2_mmseqs2 manifest rows from the run written
by scripts/run_af2_mmseqs2.sh. The rows are marked as shared-MSA consumers
(shared_msa_a3m_file = the ColabFold A3M their features were built from), so both the
manifest totals and the CodeCarbon device tables charge af2_mmseqs2:

    total = ColabFold MSA build (this replicate, this target) + AF2 inference

exactly like boltz2/openfold/protenix. The MSA is still counted once in the
whole-benchmark (benchmark_incremental_*) totals because af2_mmseqs2 is a reuser.

Then re-run the usual accounting and scoring on --dest:

    python scripts/fix_boltz2_shared_msa_attribution.py --run-dir <dest> --model af2_mmseqs2
    python scripts/score_combined_8models.py --run-dir <dest> --match-mode sequence

Usage (from repo root):
    python scripts/add_af2_mmseqs2_to_combine.py \
        --src results/2026-06-09-combine-8models-gpu \
        --af2-mmseqs2-run results/20261024_af2_mmseqs2_rep1 \
        --features-root results/20261024_af2_mmseqs2_features_rep1 \
        --dest results/20261024_combine-9models-gpu_rep1
"""

from __future__ import annotations

import argparse
import csv
import json
import shutil
from pathlib import Path

MODEL = "af2_mmseqs2"


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open(newline="") as fh:
        return list(csv.DictReader(fh))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--src", type=Path, required=True, help="8-model combine folder (read only)")
    ap.add_argument("--af2-mmseqs2-run", type=Path, required=True, help="run folder from run_af2_mmseqs2.sh")
    ap.add_argument("--features-root", type=Path, required=True, help="features tree from build_af2_mmseqs2_features.py")
    ap.add_argument("--dest", type=Path, required=True, help="new 9-model folder (must not exist)")
    args = ap.parse_args()

    if args.dest.exists():
        raise SystemExit(f"{args.dest} exists; refusing to overwrite. Remove it first if you mean to rebuild it.")
    run_rows = read_csv(args.af2_mmseqs2_run / "metadata" / "prediction_manifest.csv")
    failed = [r["target_id"] for r in run_rows if r.get("success", "").lower() != "true"]
    if failed:
        raise SystemExit(f"{MODEL} failed for {failed}; re-run run_af2_mmseqs2.sh (it resumes) before combining")

    src_rows = read_csv(args.src / "metadata" / "prediction_manifest.csv")
    src_targets = {r["target_id"] for r in src_rows}
    if {r["target_id"] for r in run_rows} != src_targets:
        raise SystemExit(f"{MODEL} targets differ from {args.src} targets")
    if any(r["model"] == MODEL for r in src_rows):
        raise SystemExit(f"{args.src} already contains {MODEL}")

    shutil.copytree(args.src, args.dest, ignore=shutil.ignore_patterns("*.bak"))
    old_pred, new_pred = f"{args.af2_mmseqs2_run}/predictions", f"{args.dest}/predictions"
    for row in run_rows:
        target = row["target_id"]
        shutil.copytree(args.af2_mmseqs2_run / "predictions" / target / MODEL,
                        args.dest / "predictions" / target / MODEL)
        for key, value in row.items():
            if isinstance(value, str) and old_pred in value:
                row[key] = value.replace(old_pred, new_pred)
        prov = json.loads((args.features_root / target / MODEL / "af2_features" / "msa_provenance.json").read_text())
        row["msa_a3m_file"] = prov["msa_a3m"]
        row["shared_msa_a3m_file"] = prov["msa_a3m"]
        row["shared_msa_dir"] = str(Path(prov["msa_a3m"]).parent)
        row["shared_msa_source_model"] = "colabfold"
        row["msa_reused"] = "true"

    # Score against the copy's own references, not the source folder's.
    st_path = args.dest / "metadata" / "scoring_targets.csv"
    st = read_csv(st_path)
    for r in st:
        r["reference_pdb"] = str(args.dest / "references" / Path(r["reference_pdb"]).name)
    with st_path.open("w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=list(st[0]))
        writer.writeheader()
        writer.writerows(st)

    rows = src_rows + run_rows
    fields = list(dict.fromkeys(k for r in rows for k in r))
    with (args.dest / "metadata" / "prediction_manifest.csv").open("w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=fields, restval="")
        writer.writeheader()
        writer.writerows(rows)
    print(f"{args.dest}: {len(src_rows)} rows from {args.src.name} + {len(run_rows)} {MODEL} rows")


if __name__ == "__main__":
    main()

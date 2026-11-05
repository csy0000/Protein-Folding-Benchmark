#!/usr/bin/env python3
"""Package the published MSAs, with their measured build cost, for the reproduction kit.

The kit's precomputed mode (reproduction/, MSA_SOURCE=precomputed) runs every model on
these MSAs instead of searching the ~4.2 TB databases. The MSA build runtime, energy and
CO2 it reports are the published measurements shipped here, so the cost tables keep the
same shape (MSA + inference) while only the inference part is measured on the new machine.

Layout of the package (paths mirror the prediction trees the runners read):

    README.md, SHA256SUMS, msa_cost_per_target.csv
    mmseqs2/<target>/<name>.a3m                    ColabFold/MMseqs2 A3M (identical in all reps)
    mmseqs2_cost/<rep>/<target>/precomputed_cost.json
    mmseqs2_cost/<rep>/<target>/msa_build_carbon.json
    mmseqs2_cost/<rep>/<target>/carbon/colabfold_msa_build_emissions.csv
    af2/sequences/<target>.fasta                   FASTA the AF2 search ran on
    af2/<rep>/predictions/<target>/af2/af2_features/features.pkl, msas/
    af2/<rep>/predictions/<target>/af2/precomputed_cost.json
    af2/<rep>/predictions/<target>/af2/carbon/*_msa_features_emissions.csv

AF2 searched in every replicate. Unlike the MMseqs2 A3M, its MSAs are not byte-identical
across replicates (HHblits returns a few sequences more or fewer), so each replicate's
features are shipped. (v1 shipped rep1 only, under af2/predictions/.)

Usage (from repo root):
    python scripts/package_precomputed_msas.py \
        --combine-dirs results/20261024_combine-9models-gpu_rep1 \
                       results/20261105_combine-9models-gpu_rep2 \
                       results/20261105_combine-9models-gpu_rep3 \
        --labels rep1 rep2 rep3 --version v2 --out dist/precomputed_msas_v2
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import shutil
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
EXPECTED_COST = REPO_ROOT / "reproduction" / "reference" / "expected_cost_per_rep.csv"


def resolve(path: str) -> Path:
    p = Path(path)
    return p if p.is_absolute() else REPO_ROOT / p


def load_json(path: Path) -> dict:
    if not path.is_file():
        raise SystemExit(f"Missing {path}")
    return json.loads(path.read_text())


def copy(src: Path, dest: Path) -> None:
    if not src.is_file():
        raise SystemExit(f"Missing {src}")
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dest)


def one(paths: list[Path], what: str) -> Path:
    if len(paths) != 1:
        raise SystemExit(f"Expected exactly one {what}, found {len(paths)}: {paths}")
    return paths[0]


def package_mmseqs2(combine_dirs: list[Path], labels: list[str], out: Path, targets: list[str]) -> list[dict]:
    rows = []
    a3m_md5: dict[str, str] = {}
    for label, combine in zip(labels, combine_dirs):
        for target in targets:
            pred = combine / "predictions" / target / "colabfold"
            meta = load_json(pred / "metadata.json")
            a3m = resolve(meta["msa_a3m_file"])
            digest = hashlib.md5(a3m.read_bytes()).hexdigest()
            # The kit feeds one A3M to every replicate, which is only faithful if the
            # published replicates all searched to the same alignment.
            if a3m_md5.setdefault(target, digest) != digest:
                raise SystemExit(f"{target}: {label} A3M differs from rep1; cannot ship one A3M per target")
            if label == labels[0]:
                copy(a3m, out / "mmseqs2" / target / a3m.name)

            cost_dir = out / "mmseqs2_cost" / label / target
            # msa_build_carbon.json lives in the colabfold run that searched; the combine dir
            # keeps only the carbon CSVs.
            copy(a3m.parent.parent / "msa_build_carbon.json", cost_dir / "msa_build_carbon.json")
            copy(pred / "carbon" / "colabfold_msa_build_emissions.csv",
                 cost_dir / "carbon" / "colabfold_msa_build_emissions.csv")
            cost = {
                "tool": "colabfold_search (GPU MMseqs2)",
                "replicate": label,
                "target_id": target,
                "msa_build_runtime_sec": meta["msa_build_runtime_sec"],
                "msa_build_energy_consumed_kwh": meta["msa_build_energy_consumed_kwh"],
                "msa_build_carbon_emissions_g": meta["msa_build_carbon_emissions_g"],
                "source_run": str(a3m.parent.parent.parent.parent.parent.relative_to(REPO_ROOT)),
                "a3m_md5": digest,
            }
            (cost_dir / "precomputed_cost.json").write_text(json.dumps(cost, indent=2) + "\n")
            rows.append({"msa": "mmseqs2", "rep": label, "target_id": target,
                         "runtime_sec": cost["msa_build_runtime_sec"],
                         "energy_wh": float(cost["msa_build_energy_consumed_kwh"]) * 1000,
                         "co2_g": cost["msa_build_carbon_emissions_g"]})
    return rows


def package_af2(combine_dirs: list[Path], labels: list[str], out: Path, targets: list[str]) -> list[dict]:
    rows = []
    for combine, label in zip(combine_dirs, labels):
        rows += package_af2_rep(combine, label, out, targets)
    return rows


def package_af2_rep(combine: Path, label: str, out: Path, targets: list[str]) -> list[dict]:
    rows = []
    for target in targets:
        pred = combine / "predictions" / target / "af2"
        meta = load_json(pred / "metadata.json")
        if str(meta.get("msa_reused", "")).lower() == "true":
            raise SystemExit(f"{target}: {label} af2 reused its features; pass replicates that searched")
        features = resolve(meta["af2_features_dir"])
        dest = out / "af2" / label / "predictions" / target / "af2"
        copy(features / "features.pkl", dest / "af2_features" / "features.pkl")
        for msa in sorted((features / "msas").iterdir()):
            copy(msa, dest / "af2_features" / "msas" / msa.name)
        # features_dir = <run>/predictions/<target>/af2/af2_features
        if label == "rep1":
            copy(features.parents[3] / "sequences" / f"{target}.fasta", out / "af2" / "sequences" / f"{target}.fasta")
        emissions = one(sorted((pred / "carbon").glob("*_msa_features_emissions.csv")), f"{target} AF2 MSA emissions CSV")
        copy(emissions, dest / "carbon" / emissions.name)
        stage = meta["af2_feature_stage"]
        cost = {
            "tool": "AlphaFold2 jackhmmer/HHblits/HHsearch (official AF2 data pipeline)",
            "replicate": label,
            "target_id": target,
            "af2_db_preset": meta.get("af2_db_preset", ""),
            "msa_feature_runtime_sec": meta["msa_feature_runtime_sec"],
            "msa_feature_energy_consumed_kwh": meta["msa_feature_energy_consumed_kwh"],
            "msa_feature_carbon_emissions_g": meta["msa_feature_carbon_emissions_g"],
            "af2_feature_stage": stage,
            "source_run": str(features.parents[3].relative_to(REPO_ROOT)),
        }
        (dest / "precomputed_cost.json").write_text(json.dumps(cost, indent=2) + "\n")
        rows.append({"msa": "af2", "rep": label, "target_id": target,
                     "runtime_sec": cost["msa_feature_runtime_sec"],
                     "energy_wh": float(cost["msa_feature_energy_consumed_kwh"]) * 1000,
                     "co2_g": cost["msa_feature_carbon_emissions_g"]})
    return rows


def check_against_reference(rows: list[dict]) -> list[str]:
    """Per-rep sums must equal the published MSA build cost exactly."""
    ref = {(r["rep"], r["model"]): r for r in csv.DictReader(EXPECTED_COST.open())}
    lines = []
    for (msa, model) in (("mmseqs2", "colabfold"), ("af2", "af2")):
        for rep in sorted({r["rep"] for r in rows if r["msa"] == msa}):
            mine = [r for r in rows if r["msa"] == msa and r["rep"] == rep]
            runtime = sum(float(r["runtime_sec"]) for r in mine)
            co2 = sum(float(r["co2_g"]) for r in mine)
            want = ref[(rep, model)]
            want_runtime = float(want["msa_build_runtime_sec"])
            want_co2 = float(want["total_co2_g"]) - float(want["inference_co2_g"])
            ok = abs(runtime - want_runtime) < 1e-3 and abs(co2 - want_co2) < 1e-6
            lines.append(f"{msa:8} {rep}: {runtime:10.1f} s, {co2:8.1f} g CO2  "
                         f"(reference {want_runtime:.1f} s, {want_co2:.1f} g) {'OK' if ok else 'MISMATCH'}")
            if not ok:
                raise SystemExit("\n".join(lines) + "\nPackaged MSA cost does not match the reference")
    return lines


README = """# Precomputed MSAs for the protein-folding benchmark ({version})

The MSAs the published n=3 benchmark used, with each MSA build's measured runtime, energy
and CO2. The reproduction kit's precomputed mode (`MSA_SOURCE=precomputed` in
`reproduction/config.env`) runs every model on these instead of searching the ~4.2 TB
databases. See `reproduction/README.md`.

| MSA | Used by | Targets | Built in | Files |
|---|---|---:|---|---|
| ColabFold/MMseqs2 A3M | colabfold, openfold, boltz2, protenix, af2_mmseqs2 | {n} | every replicate (byte-identical result) | `mmseqs2/<target>/*.a3m` |
| Official AF2 (jackhmmer/HHblits) + templates | af2 | {n} | every replicate (a few sequences differ between replicates) | `af2/<rep>/predictions/<target>/af2/af2_features/` |

## Published MSA build cost (sum over {n} targets)

| MSA | Replicate | Runtime (h) | Energy (Wh) | CO2 (g) |
|---|---|---:|---:|---:|
{cost_rows}

Energy and CO2 were measured with CodeCarbon (world-average 475 g CO2/kWh) on 1 x RTX A5000 +
Xeon Gold 6240R. Per-target values are in `msa_cost_per_target.csv`; the raw CodeCarbon
records are in the `carbon/` folders.

Check integrity with `sha256sum -c SHA256SUMS` from this directory.
"""


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--combine-dirs", nargs="+", required=True, type=Path,
                    help="Published per-replicate combine dirs, rep1 first (each must hold its own AF2 search)")
    ap.add_argument("--labels", nargs="+", required=True)
    ap.add_argument("--out", required=True, type=Path)
    ap.add_argument("--version", default="v1")
    args = ap.parse_args()
    if len(args.labels) != len(args.combine_dirs):
        raise SystemExit("--labels must match --combine-dirs")
    if args.out.exists():
        raise SystemExit(f"{args.out} exists; remove it first")

    combine_dirs = [resolve(str(d)) for d in args.combine_dirs]
    targets = sorted(p.parent.parent.name for p in (combine_dirs[0] / "predictions").glob("*/colabfold/metadata.json"))
    if not targets:
        raise SystemExit(f"No colabfold predictions under {combine_dirs[0]}")
    out = args.out
    rows = package_mmseqs2(combine_dirs, args.labels, out, targets)
    rows += package_af2(combine_dirs, args.labels, out, targets)
    for line in check_against_reference(rows):
        print(line)

    with (out / "msa_cost_per_target.csv").open("w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)

    cost_rows = []
    for msa, name in (("mmseqs2", "ColabFold/MMseqs2"), ("af2", "Official AF2")):
        for rep in sorted({r["rep"] for r in rows if r["msa"] == msa}):
            mine = [r for r in rows if r["msa"] == msa and r["rep"] == rep]
            cost_rows.append(f"| {name} | {rep} | {sum(float(r['runtime_sec']) for r in mine) / 3600:.2f} | "
                             f"{sum(r['energy_wh'] for r in mine):.0f} | {sum(float(r['co2_g']) for r in mine):.1f} |")
    (out / "README.md").write_text(README.format(version=args.version, n=len(targets), cost_rows="\n".join(cost_rows)))

    files = sorted(p for p in out.rglob("*") if p.is_file() and p.name != "SHA256SUMS")
    with (out / "SHA256SUMS").open("w") as fh:
        for path in files:
            fh.write(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.relative_to(out)}\n")
    size = sum(p.stat().st_size for p in files)
    print(f"Wrote {out}: {len(targets)} targets, {len(files)} files, {size / 1e6:.0f} MB")


if __name__ == "__main__":
    sys.exit(main())

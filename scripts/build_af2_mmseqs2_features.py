#!/usr/bin/env python3
"""Build AlphaFold2 features from the shared ColabFold/GPU-MMseqs2 MSA, without templates (af2_mmseqs2).

af2_mmseqs2 is official AlphaFold2 (DeepMind code, params_model_1) run the way the other
MSA-based models in this benchmark run: on the ColabFold MMseqs2 A3M that colabfold,
boltz2, openfold and protenix share, and with no templates. No jackhmmer/HHblits/HHsearch
search is done, so the features depend on nothing but the target FASTA and that A3M:

  * sequence features  pipeline.make_sequence_features (as AF2's DataPipeline)
  * MSA features       pipeline.make_msa_features on the A3M (as AF2's DataPipeline)
  * template features  empty, exactly what AF2's TemplateHitFeaturizer returns for zero hits

Output is laid out the way run_manifest_predictions.sh expects for AF2_REUSE_FEATURES_ROOT:

    <out-root>/<target>/af2_mmseqs2/af2_features/features.pkl
    <out-root>/<target>/af2_mmseqs2/af2_features/msa_provenance.json

Run in the af2 env with models/alphafold on PYTHONPATH:

    PYTHONPATH=models/alphafold conda run -n af2 python scripts/build_af2_mmseqs2_features.py \
        --source-run results/2026-06-09-combine-8models-gpu \
        --out-root results/<new>_af2_mmseqs2_features

--source-run is a colabfold-group or combine directory: it supplies sequences/<target>.fasta
and the A3M each target's openfold row consumed (metadata/prediction_manifest.csv,
msa_a3m_file), falling back to the largest *.a3m under predictions/<target>/colabfold.

--verify-original --af2-root <af2 run>/predictions is the plumbing check: it rebuilds the
sequence and MSA features from an official AF2 run's own FASTA and uniref90/BFD/MGnify
files with this script's code and requires them to equal that run's features.pkl exactly.
It writes nothing.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import pickle
import sys
from pathlib import Path

import numpy as np
from alphafold.data import parsers, pipeline, templates

MODEL_LABEL = "af2_mmseqs2"
SEQUENCE_KEYS = ("aatype", "between_segment_residues", "domain_name", "residue_index", "seq_length", "sequence")
MSA_KEYS = ("msa", "deletion_matrix_int", "num_alignments", "msa_species_identifiers")
# DataPipeline defaults; the stored .sto files are already truncated to these, and
# re-applying them mirrors AF2's own use_precomputed_msas path.
UNIREF_MAX_HITS = 10000
MGNIFY_MAX_HITS = 501


def read_fasta(path: Path) -> tuple[str, str]:
    seqs, descs = parsers.parse_fasta(path.read_text())
    if len(seqs) != 1:
        raise ValueError(f"{path}: expected exactly one sequence, found {len(seqs)}")
    return seqs[0], descs[0]


def sequence_features(fasta: Path) -> dict:
    seq, desc = read_fasta(fasta)
    return pipeline.make_sequence_features(sequence=seq, description=desc, num_res=len(seq))


def empty_template_features() -> dict:
    # Same as AF2's TemplateHitFeaturizer output when HHsearch finds no hit (e.g. T1129s2).
    return {k: np.array([], dtype=dtype) for k, dtype in templates.TEMPLATE_FEATURES.items()}


def parse_colabfold_a3m(path: Path, query: str) -> parsers.Msa:
    # ColabFold A3Ms start with a "#<len>\t<cardinality>" line and may hold NUL bytes
    # between concatenated database hits; AF2's FASTA parser accepts neither.
    text = path.read_text().replace("\x00", "")
    text = "\n".join(line for line in text.splitlines() if not line.startswith("#"))
    msa = parsers.parse_a3m(text)
    if not msa.sequences or msa.sequences[0] != query:
        raise ValueError(f"{path}: first A3M sequence does not match the target sequence")
    bad = {len(s) for s in msa.sequences} - {len(query)}
    if bad:
        raise ValueError(f"{path}: aligned rows of length {sorted(bad)} != query length {len(query)}")
    return msa


def af2_original_msas(msa_dir: Path) -> tuple[parsers.Msa, parsers.Msa, parsers.Msa]:
    """uniref90, BFD, MGnify, read exactly as DataPipeline.process reads precomputed MSAs."""
    uniref90 = parsers.parse_stockholm(
        parsers.truncate_stockholm_msa(str(msa_dir / "uniref90_hits.sto"), UNIREF_MAX_HITS))
    mgnify = parsers.parse_stockholm(
        parsers.truncate_stockholm_msa(str(msa_dir / "mgnify_hits.sto"), MGNIFY_MAX_HITS))
    bfd = parsers.parse_a3m((msa_dir / "bfd_uniref_hits.a3m").read_text())
    return uniref90, bfd, mgnify


def differing_keys(a: dict, b: dict, keys: tuple[str, ...]) -> list[str]:
    return [k for k in keys if not np.array_equal(np.asarray(a[k]), np.asarray(b[k]))]


def shared_a3m_by_target(source_run: Path) -> dict[str, Path]:
    """The A3M each target's openfold row consumed, i.e. the shared ColabFold MSA."""
    manifest = source_run / "metadata" / "prediction_manifest.csv"
    out = {}
    if manifest.is_file():
        for row in csv.DictReader(manifest.open(newline="")):
            if row.get("model") == "openfold" and row.get("msa_a3m_file"):
                out[row["target_id"]] = Path(row["msa_a3m_file"])
    return out


def largest_a3m(source_run: Path, target: str) -> Path | None:
    found = sorted((source_run / "predictions" / target / "colabfold").rglob("*.a3m"),
                   key=lambda p: p.stat().st_size, reverse=True)
    return found[0] if found else None


def md5(path: Path) -> str:
    return hashlib.md5(path.read_bytes()).hexdigest()


def target_list(args: argparse.Namespace) -> list[str]:
    if args.targets_csv:
        with open(args.targets_csv, newline="") as fh:
            return [r.get("domain_id") or r["target_id"] for r in csv.DictReader(fh)]
    if args.verify_original:
        return sorted(p.name for p in args.af2_root.iterdir() if (p / "af2" / "af2_features" / "features.pkl").is_file())
    return sorted(p.stem for p in (args.source_run / "sequences").glob("*.fasta"))


def verify(args: argparse.Namespace, target: str) -> bool:
    src = args.af2_root / target / "af2" / "af2_features"
    with (src / "features.pkl").open("rb") as fh:
        original = pickle.load(fh)
    rebuilt = {**sequence_features(args.af2_root.parent / "sequences" / f"{target}.fasta"),
               **pipeline.make_msa_features(af2_original_msas(src / "msas"))}
    diff = differing_keys(original, rebuilt, SEQUENCE_KEYS + MSA_KEYS)
    print(f"{target}: rebuilt AF2 sequence+MSA features {'IDENTICAL' if not diff else f'DIFFER in {diff}'}")
    return not diff


def build(args: argparse.Namespace, target: str, a3m_by_target: dict[str, Path]) -> None:
    dest = args.out_root / target / MODEL_LABEL / "af2_features"
    if (dest / "features.pkl").is_file() and not args.overwrite:
        print(f"{target}: exists, skipping ({dest})")
        return
    fasta = args.source_run / "sequences" / f"{target}.fasta"
    a3m = a3m_by_target.get(target)
    if a3m is None or not a3m.is_file():
        a3m = largest_a3m(args.source_run, target)
    if a3m is None:
        raise FileNotFoundError(f"no ColabFold A3M for {target} in {args.source_run}")
    seq_feats = sequence_features(fasta)
    query = seq_feats["sequence"][0].decode()
    msa_feats = pipeline.make_msa_features([parse_colabfold_a3m(a3m, query)])
    features = {**seq_feats, **msa_feats, **empty_template_features()}
    dest.mkdir(parents=True, exist_ok=True)
    with (dest / "features.pkl").open("wb") as fh:
        pickle.dump(features, fh, protocol=4)
    provenance = {
        "target_id": target,
        "model": MODEL_LABEL,
        "fasta": str(fasta),
        "msa_a3m": str(a3m),
        "msa_a3m_md5": md5(a3m),
        "num_alignments": int(msa_feats["num_alignments"][0]),
        "num_templates": 0,
    }
    (dest / "msa_provenance.json").write_text(json.dumps(provenance, indent=2) + "\n")
    print(f"{target}: {provenance['num_alignments']} MSA sequences, 0 templates ({a3m.name})")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--source-run", type=Path, help="colabfold-group or combine dir with the shared A3Ms")
    ap.add_argument("--out-root", type=Path, help="New features tree")
    ap.add_argument("--targets-csv", default="", help="Optional target manifest (domain_id column)")
    ap.add_argument("--verify-original", action="store_true",
                    help="Plumbing check against an official AF2 run; writes nothing")
    ap.add_argument("--af2-root", type=Path, help="predictions/ dir of an official AF2 run (for --verify-original)")
    ap.add_argument("--overwrite", action="store_true")
    args = ap.parse_args()
    if args.verify_original and args.af2_root is None:
        ap.error("--verify-original needs --af2-root")
    if not args.verify_original and (args.source_run is None or args.out_root is None):
        ap.error("--source-run and --out-root are required")

    a3m_by_target = {} if args.verify_original else shared_a3m_by_target(args.source_run)
    failures = 0
    for target in target_list(args):
        try:
            if args.verify_original:
                failures += not verify(args, target)
            else:
                build(args, target, a3m_by_target)
        except Exception as exc:  # one bad target must not stop the others
            failures += 1
            print(f"{target}: FAILED: {exc}", file=sys.stderr)
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Rebuild rep1's colabfold-group prediction_status.csv from the combine manifest.

The 2026-12-17 OpenFold re-run overwrote the group's prediction_status.csv with
only its own 45 rows, dropping boltz2/colabfold/protenix, and wrote those rows
without the shared-MSA attribution that every other round carries.

Source of truth: results/protocol_v1/rep1/03_inference/*combine-9models*/metadata/
prediction_manifest.csv, which holds all 180 rows of this group with their
original timestamps.  Two transforms are applied:
  1. combine-dir paths -> group-dir paths
  2. the shared-MSA convention verified against all 360 rows of rep2 and rep3:
     included_in_* true only for the builder (colabfold), msa_reused true for
     the consumers, total = msa_build + inference in every row.
"""
import csv, glob, shutil, sys, os
from pathlib import Path

REPO = Path("/home/chen/projects/Protein-Folding-Benchmark")
os.chdir(REPO)
APPLY = "--apply" in sys.argv

GROUP = Path(glob.glob("results/protocol_v1/rep1/03_inference/*_colabfold_rep1")[0])
MANIFEST = Path(glob.glob("results/protocol_v1/rep1/03_inference/*combine-9models*/metadata/prediction_manifest.csv")[0])
STATUS = GROUP / "metadata" / "prediction_status.csv"
COMBINE_TOKEN = "20261216_202908_combine-8models-gpu_rep1"
MODELS = ("colabfold", "boltz2", "openfold", "protenix")
BUILDER = "colabfold"

def fnum(x):
    return float(x) if x not in ("", None) else 0.0

header = next(csv.reader(STATUS.open()))
old = list(csv.DictReader(STATUS.open()))
man = [r for r in csv.DictReader(MANIFEST.open()) if r["model"] in MODELS]
assert len(man) == 180, f"manifest gave {len(man)} rows, expected 180"

old_by_key = {(r["target_id"], r["model"]): r for r in old}

order, seen = [], set()
for r in man:
    if r["target_id"] not in seen:
        seen.add(r["target_id"]); order.append(r["target_id"])
man_by_key = {(r["target_id"], r["model"]): r for r in man}

out, problems, path_misses = [], [], []
for t in order:
    for model in MODELS:
        r = dict(man_by_key[(t, model)])
        # 1. paths back to the group directory
        for k, v in r.items():
            if v and COMBINE_TOKEN in v:
                r[k] = v.replace(COMBINE_TOKEN, GROUP.name)
        # 2. shared-MSA convention
        builder = model == BUILDER
        r["msa_build_included_in_runtime"] = "true" if builder else "false"
        r["msa_build_included_in_carbon"] = "true" if builder else "false"
        r["msa_reused"] = "false" if builder else "true"
        r["total_runtime_sec"] = repr(fnum(r["msa_build_runtime_sec"]) + fnum(r["inference_runtime_sec"]))
        r["total_carbon_emissions_g"] = repr(fnum(r["msa_build_carbon_emissions_g"]) + fnum(r["inference_carbon_emissions_g"]))
        r["total_energy_consumed_kwh"] = repr(fnum(r["msa_build_energy_consumed_kwh"]) + fnum(r["inference_energy_consumed_kwh"]))
        # check: surviving openfold rows must keep their inference values
        o = old_by_key.get((t, model))
        if o:
            for c in ("inference_runtime_sec", "inference_carbon_emissions_g",
                      "inference_energy_consumed_kwh", "start_time", "end_time",
                      "success", "return_code"):
                if o[c] != r[c]:
                    problems.append(f"{t}/{model}: {c} {o[c]!r} -> {r[c]!r}")
        # check: every path still points at something real
        for c in ("input_fasta", "output_dir", "output_pdb", "output_structure",
                  "log_file", "msa_a3m_file", "shared_msa_a3m_file", "shared_msa_dir",
                  "shared_msa_metadata_file"):
            v = r.get(c)
            if v and not Path(v).exists():
                path_misses.append(f"{t}/{model}: {c} -> {v}")
        out.append(r)

# check: energy/carbon agree with each prediction's own CodeCarbon csv
carbon_bad = []
for r in out:
    note = r.get("stage_metadata_note", "")
    if "runner CodeCarbon output: " not in note:
        continue
    p = Path(note.split("runner CodeCarbon output: ")[1].split()[0].rstrip(";"))
    if not p.exists():
        carbon_bad.append(f"{r['target_id']}/{r['model']}: missing {p}"); continue
    rows = list(csv.DictReader(p.open()))
    if not rows:
        carbon_bad.append(f"{r['target_id']}/{r['model']}: empty {p}"); continue
    e = sum(float(x["energy_consumed"]) for x in rows)
    if abs(e - fnum(r["inference_energy_consumed_kwh"])) > 1e-9 * max(1, e) + 1e-12:
        carbon_bad.append(f"{r['target_id']}/{r['model']}: csv {e} vs row {r['inference_energy_consumed_kwh']}")

print(f"rows rebuilt            : {len(out)} ({len(out)//4} targets x 4 models)")
print(f"surviving-row conflicts : {len(problems)}")
for p in problems[:5]: print("   ", p)
print(f"paths not on disk       : {len(path_misses)}")
for p in path_misses[:5]: print("   ", p)
print(f"carbon csv mismatches   : {len(carbon_bad)}")
for p in carbon_bad[:5]: print("   ", p)

if problems or path_misses or carbon_bad:
    print("\nNOT WRITING: checks failed")
    sys.exit(1)

if not APPLY:
    print("\ndry run OK -- rerun with --apply to write")
    sys.exit(0)

bak = STATUS.with_name("prediction_status.csv.truncated_20261217.bak")
shutil.copy2(STATUS, bak)
with STATUS.open("w", newline="") as fh:
    w = csv.DictWriter(fh, fieldnames=header)
    w.writeheader()
    w.writerows(out)
print(f"\nwrote {STATUS} ({len(out)} rows); previous file kept at {bak}")

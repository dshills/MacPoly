"""Run the Debug viewport's native mouse handlers in an isolated, hidden window."""
import argparse
import os
from pathlib import Path
import subprocess

from keyboard import ROOT, build_probe


def run(derived, work):
    work.mkdir(parents=True, exist_ok=False)
    exe = build_probe(derived, work, Path(__file__).with_suffix(".swift"))
    env = {k: os.environ[k] for k in ("PATH", "TMPDIR")}
    env.update(HOME=str(work), CFFIXED_USER_HOME=str(work), MACPOLY_ISOLATED_DEFAULTS="1",
               MACPOLY_RECOVERY_DIR=str(work / "recovery"))
    subprocess.run([exe, ROOT / "Examples/HypercarStudioReveal.macpoly"], env=env, check=True, timeout=90)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--derived-data", type=Path, default=ROOT / ".build/DerivedData")
    parser.add_argument("--out", type=Path, required=True, help="A fresh scratch directory")
    args = parser.parse_args()
    run(args.derived_data.resolve(), args.out.resolve())

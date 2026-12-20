"""Build and freeze an independently checkable local candidate. Does not qualify it."""
import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

import catalogue

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Scripts"))
from build_identity import digest, product_identity


def revision():
    def git(*args):
        return subprocess.check_output(["git", "-C", ROOT, *args], text=True).strip()
    if git("status", "--porcelain=v1", "--untracked-files=normal"):
        raise ValueError("Freeze requires a clean checkout. Keep output under .build or outside the checkout.")
    return git("rev-parse", "--verify", "HEAD")


def validate_benchmark(report, commit, product):
    record = report["machine"]
    if record["configuration"] != "Release" or record["architecture"] != "arm64" or report["quickMode"] is not False:
        raise ValueError("Require the full arm64 Release benchmark")
    if record["gitCommit"] != commit or record["gitDirty"] is not False:
        raise ValueError("Source revision changed during build")
    for key in ("productVersion", "productBuild", "executableDigestsSHA256"):
        if product[key] != report[key]:
            raise ValueError(f"Mismatch between benchmark and frozen product at {key}")


def copy_verified(source, target):
    if source.is_symlink() or not source.is_file() or not source.stat().st_size:
        raise ValueError(f"Not a regular nonempty source file: {source}")
    target.parent.mkdir(parents=True, exist_ok=True)
    with source.open("rb") as src, target.open("xb") as dst:
        shutil.copyfileobj(src, dst, length=1 << 20)
    shutil.copymode(source, target)
    if digest(target) != digest(source):
        raise ValueError(f"File changed during copy: {source}")


def publish(root, metadata):
    files = {}
    names = set()
    for path in sorted(root.rglob("*")):
        member = path.relative_to(root).as_posix()
        if (path.is_symlink() or member.casefold() in names or "\\" in member
                or any(ord(c) < 32 for c in member)):
            raise ValueError(f"Invalid archive member {member}")
        names.add(member.casefold())
        if path.is_dir():
            continue
        if not path.is_file() or not path.stat().st_size:
            raise ValueError(f"Empty or nonregular archive member {member}")
        files[member] = digest(path)
    candidate = root / "candidate.json"
    with candidate.open("xb") as f:
        f.write(catalogue.canonical({**metadata, "files": files}) + b"\n")
    return digest(candidate)


def reference(role, binary, archive, work):
    folder = archive / "references" / role
    folder.mkdir(parents=True)
    fingerprint = digest(binary)
    inventory = catalogue.capture(binary, work)
    if inventory != catalogue.capture(binary, work):
        raise ValueError(f"Inconsistent factory inventories for {role}")
    if role == "pinned" and catalogue.digest(inventory) != catalogue.load(catalogue.FIXTURES / "lock.json")["reference"]:
        raise ValueError("The pinned inventory differs from P00")
    (folder / "reference.json").write_bytes(catalogue.canonical(inventory))
    copy_verified(binary, folder / "Blender")
    if digest(folder / "Blender") != fingerprint:
        raise ValueError("Blender changed during enumeration")
    return dict(version=inventory["version"], build=inventory["build"],
                binary=f"references/{role}/Blender", inventory=f"references/{role}/reference.json")


def freeze(destination, pinned, stable):
    commit = revision()
    destination.mkdir(parents=True, exist_ok=False)
    scratch = ROOT / ".build"
    scratch.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="freeze-", dir=scratch) as tmp:
        work = Path(tmp)
        env = {**os.environ, "MACPOLY_DERIVED_DATA": str(work / "DerivedData"),
               "MACPOLY_REPORTS_DIR": str(work), "MACPOLY_BENCH_DIR": str(work / "bench")}
        subprocess.run(["bash", "Scripts/benchmark.sh"], env=env, cwd=ROOT, check=True)
        products = work / "DerivedData/Build/Products/Release"
        product = product_identity(products)
        report = catalogue.load(work / "benchmark.json")
        validate_benchmark(report, commit, product)
        copy_verified(work / "benchmark.json", destination / "baseline/benchmark.json")
        copy_verified(work / "bench/release-build.log", destination / "baseline/release-build.log")
        app = products / "MacPoly.app"
        shutil.copytree(app, destination / "products/MacPoly.app", symlinks=True)
        copy_verified(products / "macpoly", destination / "products/macpoly")
        if product_identity(destination / "products") != product:
            raise ValueError("Archived product failed identity check")
        subprocess.run(["git", "archive", "--format=tar.gz", f"--output={destination}/source.tar.gz", commit],
                       cwd=ROOT, check=True)
        for path in [*sorted((ROOT/"docs").glob("PARITY*.md")), *sorted((ROOT/"specs").glob("BLENDER_PARITY*.md"))]:
            copy_verified(path, destination / path.relative_to(ROOT))
        refs = {"pinned": reference("pinned", pinned, destination, work)}
        if stable is not None:
            refs["stable"] = reference("stable", stable, destination, work)
            old, new = [catalogue.load(destination / refs[key]["inventory"]) for key in ("pinned", "stable")]
            (destination / "references/diff.json").write_bytes(catalogue.canonical(catalogue.delta(old, new)))
        if revision() != commit:
            raise ValueError("Checkout changed while recording candidate")
        metadata = dict(schema=1, commit=commit, dirty=False, configuration="Release",
                        version=product["productVersion"], build=product["productBuild"],
                        created=datetime.now(timezone.utc).isoformat(), references=refs,
                        products={"app": "products/MacPoly.app/Contents/MacOS/MacPoly", "cli": "products/macpoly"})
        return publish(destination, metadata)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help="Fresh local directory, preferably under .build")
    parser.add_argument("--pinned", type=Path, default=Path(catalogue.BLENDER))
    parser.add_argument("--stable", type=Path, help="Separately confirmed then-stable executable, if available")
    args = parser.parse_args()
    result = freeze(args.archive.absolute(), args.pinned.absolute(), args.stable.absolute() if args.stable else None)
    print("Candidate SHA-256", result)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        sys.exit(f"Freeze failed: {exc}")

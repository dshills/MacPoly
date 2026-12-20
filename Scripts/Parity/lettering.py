"""Build the Q12 authoring probe and create a new, verified two-scene sign package."""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path, help="A new .macpoly path, e.g. .build/Alpine.macpoly")
    parser.add_argument("--configuration", choices=("Debug", "Release"), default="Release")
    args = parser.parse_args()
    products = ROOT / ".build/DerivedData/Build/Products" / args.configuration
    for library in ("PolyStorage", "PolyCore", "PolyGeometry"):
        if not (products / f"lib{library}.a").exists():
            parser.error(f"Build the {args.configuration} MacPoly targets before running this probe.")
    path = args.package.absolute()
    if path.suffix != ".macpoly" or path.exists() or path.is_symlink():
        parser.error("Use a new .macpoly path. Existing packages are left untouched.")
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="lettering-", dir=ROOT / ".build") as scratch:
        runner = Path(scratch) / "lettering"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "6", "-target", "arm64-apple-macos15.0",
            "-module-cache-path", ROOT / ".build/ParitySwiftCache",
            "-parse-as-library", "-I", products, "-L", products,
            "-I", ROOT / "Sources/PolyGeometry/include",
            "-lPolyStorage", "-lPolyCore", "-lPolyGeometry", "-lc++",
            HERE / "lettering.swift", "-o", runner,
        ], check=True)
        output = subprocess.check_output([runner, path], text=True)
    print(json.dumps(json.loads(output), indent=2, sort_keys=True))


if __name__ == "__main__":
    main()

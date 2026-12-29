"""Check real CPU and Metal tile reuse across edited packages and cameras in fresh processes."""
import argparse
import json
from pathlib import Path
import subprocess

from production_delivery import launch, sha
from production_frames import ROOT, decode, require, validate, varied


def run(products, out):
    out.mkdir(parents=True, exist_ok=False)
    cli = products / "macpoly"
    binary = sha(cli.read_bytes())
    generator = out / "fixture"
    scene = out / "scenes"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-target", "arm64-apple-macos15.0",
                    "-I", products, "-L", products, "-I", ROOT / "Sources/PolyGeometry/include",
                    Path(__file__).with_suffix(".swift"), "-lPolyStorage", "-lPolyCore", "-lPolyGeometry",
                    "-lc++", "-lz", "-o", generator], check=True)
    subprocess.run([generator, scene], check=True)
    # All cases and backends share one cache. A repeat can only use its own entries.
    cache = out / "tiles"
    hashes, rows = {}, []
    for engine in ("cpu", "metal"):
        originals = {}
        for phase in ("populate", "fresh", "reuse"):
            for variant, camera in (("plain", "A"), ("glass", "A"), ("coat", "A"), ("skin", "A"), ("plain", "B")):
                key = variant + camera
                stem = out / f"{engine}-{phase}-{key}"
                path = stem.with_suffix(".png")
                args = [cli, "render-tiles", scene / (variant + ".macpoly"), "--engine", engine, "--camera", camera,
                        "--frame", "0", "--width", "256", "--height", "256", "--tile-size", "64",
                        "--spp", "8", "--bounces", "2", "--no-denoise", "--output", path, "--json"]
                if phase != "fresh":
                    args.extend(["--checkpoint-dir", cache])
                receipt, _ = launch(args, stem, False)
                require(receipt["documentHash"] == hashes.setdefault(variant, receipt["documentHash"]),
                        "Unexpected change to package")
                metrics = validate(receipt, path, (256, 256), 64, phase == "reuse", spp=8, engine=engine)
                rgba = decode(path, 256, 256)
                require(varied(rgba), "Expected visible cube")
                pair = (sha(path.read_bytes()), sha(rgba))
                require(pair == originals.setdefault(key, pair), f"Changed image for {stem.name}")
                # Coat and skin affect this Metal fixture. On CPU these edits
                # exercise cache separation but can render like the base scene.
                if key in ("glassA", "plainB") or (engine == "metal" and key != "plainA"):
                    require(pair[1] != originals["plainA"][1], f"Ineffective control for {stem.name}")
                rows.append(dict(name=stem.name, pngSHA256=pair[0], rgbaSHA256=pair[1], resumed=metrics["resumedTiles"]))
                print(stem.name, metrics["resumedTiles"], pair[1][:12], flush=True)
    require(sha(cli.read_bytes()) == binary, "CLI changed during test")
    result = dict(schema=1, cliSHA256=binary, documentHashes=hashes, renders=rows)
    (out / "report.json").write_text(json.dumps(result, indent=2) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("products", type=Path, help="Xcode products directory containing macpoly and static libraries")
    parser.add_argument("out", type=Path, help="New directory for the generated scenes, images and receipts")
    args = parser.parse_args()
    run(args.products.resolve(), args.out.resolve())

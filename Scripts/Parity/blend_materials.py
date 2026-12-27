#!/usr/bin/env python3
"""Compare every material slot between MacPoly and Blender by value.

Blender bakes each Principled input of a native file. Then the native importer
reads the file that Blender saved again and a file wired by a Blender artist.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

# Half an 8-bit step plus Blender's lookup precision in linear color.
TOLERANCE = 0.006


def main():
    scripts = Path(__file__).resolve().parent
    repo = scripts.parents[1]
    parser = argparse.ArgumentParser()
    parser.add_argument("--products", type=Path, default=repo / ".build/dd/Build/Products/Debug")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--shared", action="store_true", help="Test shared source-copy edits without rendering or baking.")
    args = parser.parse_args()
    products = args.products.resolve()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="materials-", dir=args.output.parent) as temp:
        root = Path(temp).resolve()
        probe = root / "probe"

        def run(*command, env=None):
            # A guarded Blender crash exits with its signal number.
            result = subprocess.run(command, env=env, text=True, capture_output=True, timeout=300)
            if result.returncode != 0:
                raise RuntimeError(f"{command[0]} exited {result.returncode}\n{result.stdout[-900:]}\n{result.stderr[-900:]}")
            return result.stdout

        run("xcrun", "swiftc", "-j2", "-parse-as-library", "-target", "arm64-apple-macos15.0", "-swift-version", "6",
            "-module-cache-path", root / "cache", "-I", products, "-I", repo / "Sources/PolyGeometry/include",
            "-L", products, "-lPolyExchange", "-lPolyStorage", "-lPolyEvaluation", "-lPolyCore", "-lPolyGeometry",
            "-lc++", "-lz", scripts / "blend_materials.swift", "-o", probe)
        if args.shared:
            out = run(args.blender, "--background", "--factory-startup", "--disable-autoexec", "--threads", "1",
                      "--python-exit-code", "1", "--python", scripts / "blend_shared_materials.py", "--", root,
                      env=dict(os.environ, HOME=str(root), TMPDIR=str(root), OMP_NUM_THREADS="1",
                               BLENDER_USER_CONFIG=str(root / "config"), BLENDER_USER_SCRIPTS=str(root / "scripts"),
                               BLENDER_USER_DATAFILES=str(root / "data"), BLENDER_USER_EXTENSIONS=str(root / "extensions")))
            if "SHARED OK" not in out:
                raise RuntimeError(out[-900:])
            report = json.loads((root / "shared.json").read_text())
            args.output.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
            print(f"Blender {report['version']} shared material. {report['controls']} controls, "
                  f"{len(report['images'])} packed images, {len(report['refusals'])} refusals verified.")
            return
        (root / "expected.json").write_text(run(probe, "author", root / "Materials.blend"))
        out = run(args.blender, "--background", "--factory-startup", "--disable-autoexec", "--python-exit-code", "1",
                  "--python", scripts / "blend_materials_blender.py", "--", root,
                  env=dict(os.environ, HOME=str(root), TMPDIR=str(root)))
        assert "CHECK OK" in out, out[-900:]
        report = json.loads((root / "measured.json").read_text())
        assert len(report["maximumError"]) == 14
        for channel, error in report["maximumError"].items():
            assert error < TOLERANCE, f"{channel} differs by {error}"
        for name, image in report["images"].items():
            assert image["space"] == ("Non-Color" if ".data." in name else "sRGB"), (name, image)
        direct, resaved, artist = (json.loads(run(probe, "describe", root / f"{name}.blend"))
                                   for name in ["Materials", "Resaved", "Artist"])
        assert direct["materials"] == resaved["materials"], "Blender's saved copy reads differently."
        texels = json.loads((root / "artist.json").read_text())
        maps = artist["materials"]["Artist"]["maps"]
        combined, bumps = maps["combined"]["pixels"], maps["normal"]["pixels"]
        for i in range(16):
            # MacPoly packs roughness in green and metallic in blue. Blender
            # feeds a scalar input with the luminance of a color.
            for channel, name in [(1, "Rough"), (2, "Metal")]:
                r, g, b = texels[name][i * 3:i * 3 + 3]
                wanted = 0.2126 * r + 0.7152 * g + 0.0722 * b
                assert abs(combined[i * 4 + channel] - wanted) <= 1.01, (name, i, combined[i * 4 + channel], wanted)
            r, g, b = texels["Bumps"][i * 3:i * 3 + 3]
            assert bumps[i * 4:i * 4 + 3] == [r, 255 - g, b], (i, bumps[i * 4:i * 4 + 3], r, g, b)
        report.update(resaved="identical", artistLosses=artist["losses"], tolerance=TOLERANCE)
    args.output.write_text(json.dumps(report, indent=1, sort_keys=True) + "\n")
    print(f"Largest shading error {max(report['maximumError'].values()):.4f}. Saved copy identical. Artist maps match.")
    print("Artist losses:", *report["artistLosses"], sep="\n  ")


if __name__ == "__main__":
    main()

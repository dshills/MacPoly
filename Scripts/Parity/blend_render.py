#!/usr/bin/env python3
"""Render, bake and save MacPoly .blend files again in Blender.

Opening a file proves little. Blender crashes later if render settings that it
expects are missing, and saving the file again does not repair them.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

STEPS = ["settings", "CYCLES", "BLENDER_EEVEE", "BLENDER_WORKBENCH", "bake"]


def main():
    scripts = Path(__file__).resolve().parent
    repo = scripts.parents[1]
    parser = argparse.ArgumentParser()
    parser.add_argument("--products", type=Path, default=repo / ".build/dd/Build/Products/Debug")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    products = args.products.resolve()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    checks, details = {}, {}
    with TemporaryDirectory(prefix="render-", dir=args.output.parent) as temp:
        root = Path(temp).resolve()
        author = root / "author"
        subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-target", "arm64-apple-macos15.0",
                        "-swift-version", "6", "-module-cache-path", root / "cache", "-I", products,
                        "-I", repo / "Sources/PolyGeometry/include", "-L", products, "-lPolyExchange", "-lPolyStorage",
                        "-lPolyEvaluation", "-lPolyCore", "-lPolyGeometry", "-lc++", "-lz",
                        scripts / "blend_render.swift", "-o", author], check=True, capture_output=True)
        subprocess.run([author, root], check=True)

        def blender(name, mode, source, target):
            env = dict(os.environ, HOME=str(root), TMPDIR=str(root))
            result = subprocess.run([args.blender, "--background", "--factory-startup", "--disable-autoexec",
                                     "--python-exit-code", "1", "--python", scripts / "blend_render_blender.py",
                                     "--", mode, source, target], env=env, text=True, capture_output=True, timeout=300)
            # A crash exits with the signal number. Nothing but 0 is a pass.
            passed = result.returncode == 0 and "CHECK OK" in result.stdout
            checks[name] = "pass" if passed else f"FAIL exit {result.returncode}"
            if not passed:
                details[name] = (result.stdout + result.stderr)[-900:]
            return passed

        # The control proves that this machine and script can render at all.
        control = root / "Control.blend"
        blender("Control/save", "author", "factory", control)
        for name in ["Control", "Plain", "Textured"]:
            source = root / f"{name}.blend"
            resaved = root / f"{name}-Resaved.blend"
            for step in STEPS:
                blender(f"{name}/{step}", step, source, root / "frame.png")
            if blender(f"{name}/resave", "resave", source, resaved):
                for step in STEPS:
                    blender(f"{name}/resaved/{step}", step, resaved, root / "frame.png")
    failed = sorted(name for name, result in checks.items() if result != "pass")
    args.output.write_text(json.dumps(dict(checks=checks, details=details, failed=failed), indent=1) + "\n")
    print(f"{len(checks) - len(failed)} passed, {len(failed)} failed")
    for name in failed:
        print(name, checks[name])
    raise SystemExit(1 if failed else 0)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Native scene writer and independent Blender edit/re-open check for Q32."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


def main():
    scripts = Path(__file__).resolve().parent
    repo = scripts.parents[1]
    parser = argparse.ArgumentParser()
    parser.add_argument("--products", type=Path, default=repo / ".build/DerivedData/Build/Products/Release")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--cli", type=Path)
    parser.add_argument("--author", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    products = args.products.resolve()
    cli = args.cli.resolve() if args.cli else products / "macpoly"
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="native-blend-", dir=args.output.parent) as temp:
        root = Path(temp).resolve()
        isolated = dict(HOME=str(root), TMPDIR=str(root), PATH="/nonexistent")

        def run(*cmd, env=None, code=0):
            result = subprocess.run(cmd, env=env, text=True, capture_output=True, timeout=180)
            if result.returncode != code:
                raise RuntimeError(f"{cmd} exited {result.returncode}\n{result.stdout[-700:]}\n{result.stderr[-700:]}")
            return result.stdout

        author = args.author.resolve() if args.author else root / "author"
        if not args.author:
            run("xcrun", "swiftc", "-parse-as-library", "-target", "arm64-apple-macos15.0",
                "-swift-version", "6", "-module-cache-path", root / "cache",
                "-I", products, "-I", repo / "Sources/PolyGeometry/include", "-L", products,
                "-lPolyStorage", "-lPolyCore", "-lPolyGeometry", "-lc++", "-lz",
                scripts / "blend_save_fixture.swift", "-o", author)
        run(author, root, env=isolated)

        def native(*command, code=0):
            out = run(cli, "blend", *command, env=isolated, code=code)
            return json.loads(out) if out else None

        source = root / "Study.macpoly"
        unsupported = root / "Unsupported.macpoly"
        dest = root / "Study.blend"
        assert not list(root.glob("*.blend"))
        report = native("preflight", source)
        assert report["losses"] and not report["errors"] and report["objects"] == 5
        blocked = native("preflight", unsupported, code=4)
        assert blocked["errors"]
        native("save", unsupported, dest, "--accept-losses", code=4)
        native("save", source, dest, code=4)
        assert not dest.exists()
        assert native("save", source, dest, "--accept-losses") == report
        content = dest.read_bytes()
        native("save", source, dest, "--accept-losses", code=5)
        native("save", source, root / "Repeat.blend", "--accept-losses")
        assert dest.read_bytes() == content == (root / "Repeat.blend").read_bytes()
        first = native("inspect", dest)
        native("convert", dest, root / "Reopened.macpoly", "--accept-losses")
        # The first Blender process runs only after the writer and native
        # reader both finished with an empty executable search path.
        log = run(args.blender, "-b", "--factory-startup", "--disable-autoexec", "-t", "1",
                  "--python-exit-code", "1", "--python", scripts / "blend_save_blender.py", "--", root,
                  env=dict(os.environ, HOME=str(root), OMP_NUM_THREADS="1"))
        result = json.loads((root / "reopen.json").read_text())
        assert dest.read_bytes() == content
        edited = root / "Edited.blend"
        returned = native("convert", edited, root / "Returned.macpoly", "--accept-losses")
        levels = "OBLeft/modifier/Polish/levels"
        for inventory, expected in [(first, 1), (returned, 2)]:
            controls = {item["path"]: item["value"] for item in inventory["controls"]}
            assert controls[levels] == expected
        result.update(bytes=len(content), sha256=hashlib.sha256(content).hexdigest(),
                      schema=first["schemaSHA256"], returnedSchema=returned["schemaSHA256"],
                      overwriteRefused=True, repeatIdentical=True, preflight=report, blocked=blocked["errors"],
                      warnings=[line for line in log.splitlines() if line.startswith("Warning:")])
        args.output.write_text(json.dumps(result, sort_keys=True, indent=2)+"\n")


if __name__ == "__main__":
    main()

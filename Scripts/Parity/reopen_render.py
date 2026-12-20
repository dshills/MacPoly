"""Render the same project before and after a native Save Copy and relocation."""
import argparse
from pathlib import Path
import json
import subprocess

from motion import mcp
from fixtures import ROOT, digest

def run(args):
    cli, root = args.cli.resolve(), args.output.resolve()
    source = args.project.resolve()
    saved = root / "saved" / source.name
    moved = root / "relocated" / source.name
    root.mkdir(parents=True, exist_ok=False)
    saved.parent.mkdir()
    def inventory():
        return {str(p.relative_to(source)): digest(p) for p in source.rglob("*") if p.is_file()}
    original = inventory()
    mcp(cli, source, [("scene_save", {"path": str(saved), "saveCopy": True})])
    saved.parent.rename(moved.parent)
    captures = []
    for name, package in (("before", source), ("after", moved)):
        info = json.loads(subprocess.check_output([cli, "inspect", package, "--json"]))["result"]
        target = root / (name + ".png")
        result = json.loads(subprocess.check_output([
            cli, "render", package, "--frame", "0", "--width", "1600", "--height", "900",
            "--engine", "pathtracer", "--spp", "128", "--bounces", "6", "--output", target, "--json"
        ]))
        if result["exitCode"] or not target.is_file() or result["documentHash"] != info["semanticHash"]:
            raise RuntimeError("Render did not match the reopened document")
        captures.append(dict(document=info["documentUUID"], semantic=info["semanticHash"],
                             triangles=info["counts"]["evaluatedTriangles"], png=digest(target)))
    before, after = captures
    passed = (original == inventory() and before["document"] != after["document"]
              and all(before[key] == after[key] for key in ("semantic", "triangles", "png")))
    summary = dict(passed=passed, project=source.name, cli=digest(cli), before=before, after=after)
    (root / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary, indent=2))
    return passed


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--project", type=Path, default=ROOT / "Examples/JadeTeaCeremony.macpoly")
    parser.add_argument("--cli", type=Path, default=ROOT / ".build/DerivedData/Build/Products/Release/macpoly")
    raise SystemExit(int(not run(parser.parse_args())))

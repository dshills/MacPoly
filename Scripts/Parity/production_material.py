"""Compare Blender-reopened Principled constants to converted packages and a fixed oracle."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from blend_inspect import mcp, require


HERE = Path(__file__).resolve().parent


def expected(name):
    return dict(color=[0.125, 0.25, 0.5], metal=0.875 if name == "Brass" else 0.125, rough=0.25,
                transmission=0.875 if name in ("Direct", "Glass") else 0,
                ior=1.75 if name in ("Direct", "Glass", "IOR", "InactiveGroup") else 1.5,
                glow=[0.25, 0.5, 1] if name == "Glow" else [0, 0, 0])


def verify(package, oracle):
    materials = [json.loads(path.read_text()) for path in (package / "materials").glob("*.json")]
    by_name = {m["name"]: m for m in materials}
    require(len(materials) == len(by_name) == 16, by_name.keys())
    for name, target in oracle.items():
        mat = by_name[name]
        actual = dict(color=mat["baseColorFactor"][:3], metal=mat["metallicFactor"], rough=mat["roughnessFactor"],
                      transmission=mat.get("transmissionFactor", 0), ior=mat.get("ior", 1.5), glow=mat["emissiveFactor"])
        require(actual == target, (name, actual, target))
        if name in ("Brass", "ActiveGroup", "Cycles"):
            graph = mat["shaderGraph"]["program"]
            nodes = {n["id"]: n for n in graph["nodes"]}
            group, = graph["groups"]
            require(nodes["roughness"]["key"] == group["id"] and group["nodes"][0]["value"]["float"]["_0"] == 0.25,
                    "Lost editable roughness")
            require(nodes["color"]["value"]["color"]["_0"] == target["color"] + [1], "Duplicated coverage")
        else:
            require("shaderGraph" not in mat, f"{name} graph would override material constants")
    for name in ("Mixed", "MixedDisconnected", "Disconnected", "MutedSurface"):
        mat = by_name[name]
        require("shaderGraph" not in mat and mat["baseColorFactor"] == [0.75, 0.5, 0.25, 1] and
                mat["roughnessFactor"] == 0.375 and mat["metallicFactor"] == 0.5 and mat.get("ior", 1.5) == 1.5,
                f"{name} took shader values despite an unavailable or ambiguous output")
    linked = by_name["Linked"]
    require("shaderGraph" in linked and linked.get("ior", 1.5) == 1.5, "Baked linked IOR")
    for name in ("Muted", "Animated", "OtherSocket"):
        require("shaderGraph" not in by_name[name] and by_name[name]["roughnessFactor"] != 0.25, name)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--products", required=True, type=Path)
    parser.add_argument("--blender", default="/Applications/Blender.app/Contents/MacOS/Blender")
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    cli = args.products.resolve() / "macpoly"
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=args.output.parent, prefix="principled-") as temp:
        root = Path(temp).resolve()
        env = dict(os.environ, HOME=str(root), MACPOLY_SIMULATE_NO_METAL="1", MACPOLY_ISOLATED_DEFAULTS="1")

        def run(*cmd, stdin=None, code=0):
            result = subprocess.run(cmd, text=True, input=stdin, capture_output=True, env=env, timeout=180)
            require(result.returncode == code, (cmd, result.stderr[-500:], result.stdout[-500:]))
            return result.stdout

        run(args.blender, "-b", "--factory-startup", "--disable-autoexec", "--offline-mode", "-t", "1",
            "--python-exit-code", "1", "--python", HERE / "production_material_blender.py", "--", root)
        source = root / "Brass.blend"
        digest = hashlib.sha256(source.read_bytes()).hexdigest()
        oracle = {n: expected(n) for n in ("Direct", "Glass", "Brass", "IOR", "Glow",
                                            "ActiveGroup", "InactiveGroup", "Cycles")}
        require(json.loads((root / "reopened.json").read_text()) == oracle, "Blender socket values changed")
        warnings = json.loads(run(cli, "blend", "inspect", source))["conversionLosses"]
        for name, note in (("Glass", "Scalar groups"), ("Glow", "Scalar groups"), ("IOR", "Scalar groups"),
                           ("Muted", "muted"), ("Animated", "roughness"), ("OtherSocket", "roughness"),
                           ("Linked", "IOR is driven"), ("Mixed", "different render engines"),
                           ("MixedDisconnected", "different render engines"), ("Disconnected", "Viewport factors"),
                           ("MutedSurface", "Viewport factors")):
            require(any(w.startswith(f"Material {name}:") and note in w for w in warnings), warnings)
        local, tool, script = [root / f"{route}.macpoly" for route in ("CLI", "MCP", "Python")]
        run(cli, "blend", "convert", source, local, code=4)
        require(not local.exists(), "Saved an unapproved conversion")
        run(cli, "blend", "convert", source, local, "--accept-losses")
        reply, = mcp(cli, run, ("convert_blend", dict(path=str(source), destination=str(tool), acceptLosses=True)))
        require(not reply.get("isError"), reply)
        client = root / "convert.py"
        client.write_text('import macpoly\nwith macpoly.script("Brass", needs=["tools.run"]) as scene:\n'
                          '    scene.tools.convert_blend(path="Brass.blend", destination="Python.macpoly", '
                          'accept_losses=True)\n')
        run(cli, "script", "run", client, "--libraries", HERE.parent, "--json", "--allow", "tools.run",
            "--files", root, "--output", root / "Session.macpoly")
        for package in (local, tool, script):
            run(cli, "validate", package)
            verify(package, oracle)
        require(hashlib.sha256(source.read_bytes()).hexdigest() == digest, "Modified source")
        args.output.write_text(json.dumps(dict(sourceSHA256=digest, warnings=warnings, checked=oracle,
                                               routes=["CLI", "MCP", "Python"]), indent=2) + "\n")


if __name__ == "__main__":
    main()

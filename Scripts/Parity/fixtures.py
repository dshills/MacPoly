"""Reproduce P00 synthetic inputs and local feasibility probes in a new directory."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
RECIPES = ROOT / "Fixtures" / "Parity" / "Recipes"


def recipes():
    return json.loads((RECIPES / "v1.json").read_text())


def references():
    return json.loads((RECIPES / "reference-v1.json").read_text())


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def motion(frame, orbit):
    """Common basis, quaternion order XYZW. Independent of both animation engines."""
    a = frame * math.pi / 24
    return {
        "Tip": [-2.25 * math.sin(a), 3 + 2.25 * math.cos(a), 1.25],
        "Tower": [3 * math.cos(a / 2), 0, 3 * math.sin(a / 2)] if orbit else [0, 2, 0],
        "RotorXYZW": [0, 0, math.sin(a / 2), math.cos(a / 2)],
    }


def write_json(path, value):
    path.write_text(json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False))


def packages(out, cases):
    """Derive fixed fixture IDs and bytes without rewriting shipped examples."""
    original = cases["windmill"]
    source = ROOT / original["source"]
    if digest(source / "manifest.json") != original["manifestSHA256"]:
        raise ValueError("Windmill manifest changed. Review and version the recipe first.")
    manifest = json.loads((source / "manifest.json").read_text())
    base = out / "Windmill.macpoly"
    base.mkdir()
    for entry in manifest["inventory"]:
        src, dst = source / entry["path"], base / entry["path"]
        if src.is_symlink() or src.stat().st_size != entry["bytes"] or digest(src) != entry["sha256"]:
            raise ValueError(f"Windmill source mismatch at {entry['path']}")
        dst.parent.mkdir(exist_ok=True)
        shutil.copyfile(src, dst)
    shutil.copyfile(source / "manifest.json", base / "manifest.json")
    variant = cases["orbit"]
    orbit = out / "Orbit.macpoly"
    shutil.copytree(base, orbit)
    scene_path = orbit / "scene.json"
    scene = json.loads(scene_path.read_text())
    tower, = [obj for obj in scene["objects"] if obj["name"] == variant["object"]]
    tower["constraints"] = [variant["constraint"]]
    write_json(scene_path, scene)
    manifest["documentUUID"] = variant["documentUUID"]
    entry, = [e for e in manifest["inventory"] if e["path"] == "scene.json"]
    entry.update(sha256=digest(scene_path), bytes=scene_path.stat().st_size)
    write_json(orbit / "manifest.json", manifest)


def generate(out, blender=None):
    out = Path(out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    if any(out.iterdir()):
        raise ValueError(f"Use a new or empty output directory: {out}")
    book = recipes()
    shutil.copyfile(RECIPES / "v1.json", out / "recipes.json")
    shutil.copyfile(RECIPES / "reference-v1.json", out / "references.json")
    packages(out, book["cases"])
    scripts = [Path(__file__), Path(__file__).with_name("probe_blender.py")]
    if blender:
        with tempfile.TemporaryDirectory(prefix="mp-fixture-") as profile:
            env = dict(os.environ)
            for key in list(env):
                if key.startswith(("BLENDER_", "PYTHON")) or key == "OCIO":
                    del env[key]
            env.update(BLENDER_USER_RESOURCES=profile, HOME=profile, TMPDIR=profile)
            subprocess.run([str(blender), "--background", "--factory-startup", "--disable-autoexec",
                            "--python-exit-code", "1", "--python", str(scripts[1]),
                            "--", str(out)], check=True, cwd=out, env=env)
        observations = json.loads((out / "probes.json").read_text())
        if observations["version"] != book["version"]:
            raise ValueError("Wrong probe revision")
    files = {str(path.relative_to(out)): digest(path)
             for path in sorted(out.rglob("*")) if path.is_file()}
    manifest = {"version": book["version"], "seed": book["seed"], "filesSHA256": files,
                "mode": "blender" if blender else "recipes-only",
                "scriptsSHA256": {s.name: digest(s) for s in scripts}}
    write_json(out / "manifest.json", manifest)
    return manifest


if __name__ == "__main__":
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--output", type=Path, required=True)
    args.add_argument("--blender", default=os.getenv("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender"))
    args.add_argument("--recipes-only", action="store_true", help="Only generate deterministic packages and descriptors")
    opts = args.parse_args()
    manifest = generate(opts.output, None if opts.recipes_only else opts.blender)
    print(f"{len(manifest['filesSHA256'])} artifacts in {opts.output}")

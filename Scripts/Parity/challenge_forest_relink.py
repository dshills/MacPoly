"""Restore and exercise one editable tree mesh in the returned static MacPoly fixture."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time

from challenge_forest_return import check, load, negative, shape
from fixtures import ROOT, digest, write_json
from production_frames import require


def package_state(project):
    manifest = load(project / "manifest.json")
    objects = load(project / "scene.json")["objects"]
    trees = {o["name"]: o.pop("meshID") for o in objects if o["name"].startswith("Placement_")}
    require(len(trees) == 731, "Missing serialized placements")
    materials = {item["path"]: item["sha256"] for item in manifest["inventory"]
                 if item["path"].startswith("materials/")}
    return manifest["documentUUID"], trees, objects, materials


def verify_sharing(trees):
    require(len(trees) == 731 and len(set(trees.values())) == 1, "Detached tree")


def inventory(project):
    return {p.relative_to(project): (p.stat().st_size, digest(p)) for p in project.rglob("*") if p.is_file()}


def run(growth, delivery, products, out):
    require(not any(p in out.parents for p in (growth, delivery, products)), "Choose an independent directory")
    receipt = load(delivery / "report.json")
    require(receipt["frame"] == 10 and not receipt["animated"] and
            receipt["glbSHA256"] == digest(delivery / "Autumn-10.glb"), "Expected a verified static return")
    source = delivery / "Autumn-10.macpoly"
    original = inventory(source)
    doc, previous, objects, materials = package_state(source)
    require(len(set(previous.values())) == 633, "Expected separate tint meshes")
    final = load(growth / "final.json")
    exported = load(delivery / "export.json")
    prototype = next(iter(exported.values()))
    check(exported, final, shape(prototype))

    out.mkdir(parents=True)
    helper = out / "relink"
    libs = ("PolyStorage", "PolyEvaluation", "PolyAutomation", "PolyCore", "PolyGeometry")
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-swift-version", "6", "-target",
                    "arm64-apple-macos15.0", "-O", "-j", "2", "-module-cache-path", out / "Modules",
                    "-I", products, "-L", products, "-I", ROOT / "Sources/PolyGeometry/include",
                    *["-l" + lib for lib in libs], "-lc++", "-lz", Path(__file__).with_suffix(".swift"),
                    Path(__file__).with_name("challenge_forest_measure.swift"), "-o", helper],
                   check=True, timeout=180)
    start = time.perf_counter()
    subprocess.run([helper, source, out], check=True, timeout=180,
                   env=dict(os.environ, MACPOLY_SIMULATE_NO_METAL="1", MACPOLY_ISOLATED_DEFAULTS="1"))
    report = dict(seconds=time.perf_counter()-start, sourceBytes=sum(size for size, _ in original.values()),
                  sourceMeshes=633, glbSHA256=receipt["glbSHA256"], undoRedo=True,
                  librarySHA256={lib: digest(products / f"lib{lib}.a") for lib in libs})
    require(inventory(source) == original, "Input package changed")
    docs = {doc}
    for stage in ("linked", "raised"):
        project = out / f"Autumn-{stage}.macpoly"
        identity, trees, current, colors = package_state(project)
        require(identity not in docs and trees.keys() == previous.keys(), "Wrong document or tree IDs")
        docs.add(identity)
        require(current == objects and colors == materials, "Changed object properties or material data")
        verify_sharing(trees)
        if stage == "raised":
            # The source is Blender's triangle stream in native coordinates.
            # Predict the new shape without referring to MacPoly vertex IDs.
            tips = [p for p in prototype["geometry"][0] if p[1] > 2.5]
            require(len(tips) == 7 and all(abs(p[1]-2.6) < 1e-5 for p in tips), "Wrong tip")
            for p in tips:
                p[1] += 0.125
        expected = shape(prototype)
        measured = load(out / f"{stage}.json")
        report[stage] = check(measured, final, expected)
        report[stage].update(meshes=1, bytes=sum(size for size, _ in inventory(project).values()))
    negative(measured, final, expected)
    trees[next(iter(trees))] = "detached"
    try:
        verify_sharing(trees)
    except ValueError as exc:
        require(str(exc) == "Detached tree", str(exc))
    else:
        raise ValueError("Missed detached tree")
    report["rejected"] = ["different input geometry", "detached tree", "translation", "tint", "winding"]
    write_json(out / "report.json", report)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("growth", type=Path, help="Native measurements from challenge_forest_growth.py")
    parser.add_argument("delivery", type=Path, help="Static return from challenge_forest_return.py")
    parser.add_argument("products", type=Path, help="Matching build products directory")
    parser.add_argument("out", type=Path, help="New output directory")
    args = parser.parse_args()
    run(args.growth.resolve(), args.delivery.resolve(), args.products.resolve(), args.out.resolve())

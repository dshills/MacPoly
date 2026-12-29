"""Assemble two frozen forest exports in Blender and verify a discrete visibility cut."""
import argparse
import json
import os
from pathlib import Path
import struct
import subprocess
import time

from fixtures import digest
from production_frames import require


def check_snapshot(source, frame, count):
    receipt = json.loads((source / f"export-{frame}.json").read_text())
    target = source / f"forest-{frame}.glb"
    record, = receipt["outputs"]
    require(receipt["status"] == "ok" and record["frame"] == frame and record["sha256"] == digest(target),
            "Unexpected frozen GLB")
    with target.open("rb") as stream:
        magic, version, size, length, tag = struct.unpack("<4sIII4s", stream.read(20))
        require((magic, version, size, tag) == (b"glTF", 2, target.stat().st_size, b"JSON"), "Invalid GLB")
        graph = json.loads(stream.read(length))
    require(not graph.get("animations"), "Expected a frozen frame")
    nodes = graph["nodes"]
    host, = [node for node in nodes if node["name"] == "Autumn Island"]
    require(set(host) == {"name", "mesh", "children"}, "Expected an untransformed island")
    native = json.loads((source / f"native-{frame}.json").read_text())
    keys = set()
    for index in host["children"]:
        node = nodes[index]
        key = node["extras"]["macpolyStableID"]
        require(key in native and key not in keys and node["matrix"] == native[key]["matrix"]
                and node["extras"]["macpolyColor"] == native[key]["tint"], f"Invalid GLB tree {key}")
        keys.add(key)
    require(keys == native.keys() and len(keys) == count, f"Wrong tree inventory at {frame}")
    return receipt["documentHash"], native


def run(source, out, blender):
    require(source not in out.parents, "Use a separate output folder")
    out.mkdir(parents=True)
    inputs = [source / f"{stem}-{frame}.{suffix}" for frame in (0, 10)
              for stem, suffix in (("forest", "glb"), ("export", "json"), ("native", "json"))]
    before = {p.name: digest(p) for p in inputs}
    document, initial = check_snapshot(source, 0, 645)
    later, final = check_snapshot(source, 10, 731)
    require(later == document and all(final.get(k) == tree for k, tree in initial.items()),
            "Only unchanged trees plus additions are supported")
    config = out / "config"
    config.mkdir()
    driver = Path(__file__).with_name("challenge_forest_motion_blender.py")
    project = out / "Autumn-hold.blend"
    timings = {}
    for phase in ("make", "check"):
        start = time.perf_counter()
        with (out / (phase + ".log")).open("x") as log:
            subprocess.run([blender, "-b", "-t", "2", "--factory-startup", "--offline-mode",
                            "--disable-autoexec", "--python-exit-code", "1", "--python", driver,
                            "--", phase, source, out], env=dict(os.environ, BLENDER_USER_CONFIG=str(config)),
                           stdout=log, stderr=subprocess.STDOUT, check=True, timeout=180)
        timings[phase] = time.perf_counter() - start
        if phase == "make":
            saved = digest(project)
    require(digest(project) == saved, "Verification modified the Blender project")
    require({p.name: digest(p) for p in inputs} == before, "Changed source file")
    report = json.loads((out / "verified.json").read_text())
    require(report["animated"] == 86 and report["hiddenNewTreeRejected"] and report["movedSurvivorRejected"],
            "Incomplete visibility checks")
    report.update(documentHash=document, inputs=before, blendSHA256=saved,
                  bytes=project.stat().st_size, seconds=timings)
    text = json.dumps(report, indent=2, allow_nan=False)
    (out / "report.json").write_text(text)
    print(text)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Directory created by challenge_forest.py")
    parser.add_argument("out", type=Path, help="New output directory")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    run(args.source.resolve(), args.out.resolve(), args.blender)

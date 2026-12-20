#!/usr/bin/env python3
"""Q11 independent individual extrusion comparison. Requires a Release build."""
import argparse
import json
import math
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


def strip(z, distance, selection):
    # The third quad is intentionally unselected.
    return dict(vertices=[[0, 0, 0], [1, 0, 0], [2, 0, z], [0, 1, 0], [1, 1, 0], [2, 1, z],
                          [3, 0, z], [3, 1, z]],
                faces=[[0, 1, 4, 3], [1, 2, 5, 4], [2, 6, 7, 5]], selection=selection, distance=distance,
                uv=[[i+0.125, 0.5-i/16] for i in range(12)],
                detail=[[i/32, 3-i/8] for i in range(12)],
                color=[[i/16, 0.25, 0.5, 1] for i in range(12)])


def canonical(case, data):
    # Corresponding cap vertices use source loop labels. Coordinates alone
    # cannot identify the coincident but topologically separate cap vertices.
    original = [tuple(p) for p in case["vertices"]]
    ids = {}
    for face in data["faces"]:
        if face["selected"]:
            for loop in face["loops"]:
                assert loop["v"] not in ids
                ids[loop["v"]] = len(original) + int(loop["uv"][0])
    assert len(ids) == sum(len(case["faces"][f]) for f in case["selection"])
    for i, p in enumerate(data["vertices"]):
        if i not in ids:
            ids[i] = original.index(tuple(p))
    assert len(set(ids.values())) == len(ids)
    points = {name: data["vertices"][i] for i, name in ids.items()}
    edges = sorted((min(ids[a], ids[b]), max(ids[a], ids[b]), flags) for a, b, flags in data["edges"])
    faces = []
    for f in data["faces"]:
        loops = [(ids[l["v"]], l["uv"], l["detail"], l["color"]) for l in f["loops"]]
        # Rotation of the starting corner is immaterial, reversal is not.
        loops = min(loops[i:] + loops[:i] for i in range(len(loops)))
        faces.append((f["selected"], f["material"], f["smooth"], loops))
    return points, edges, sorted(faces)


def main():
    scripts = Path(__file__).resolve().parent
    repo = scripts.parents[1]
    parser = argparse.ArgumentParser()
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--products", type=Path, default=repo / ".build/DerivedData/Build/Products/Release")
    parser.add_argument("--native", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    cases = [strip(0, 0.25, [0, 1]), strip(0.75, 0.375, [1, 0]), strip(-0.5, -0.125, [0, 1])]
    with TemporaryDirectory(dir=args.output.parent) as folder:
        root = Path(folder).resolve()
        source = root / "input.json"
        source.write_text(json.dumps(cases))
        native = args.native.resolve() if args.native else root / "probe"
        if not args.native:
            subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-target", "arm64-apple-macos15.0",
                            "-swift-version", "6", "-module-cache-path", root / "cache", "-I", args.products,
                            "-I", repo / "Sources/PolyGeometry/include", "-L", args.products, "-lPolyCore",
                            "-lPolyGeometry", "-lc++", "-lz", scripts / "extrude_individual.swift", "-o", native],
                           check=True, timeout=120)
        actual = json.loads(subprocess.run([native], input=source.read_bytes(), capture_output=True,
                                          check=True, timeout=30).stdout)
        out = root / "expected.json"
        subprocess.run([args.blender, "--background", "--factory-startup", "--disable-autoexec", "--threads", "1",
                        "--python-exit-code", "1", "--python", scripts / "extrude_individual_blender.py", "--", source, out],
                       env=dict(os.environ, HOME=str(root), TMPDIR=str(root)), check=True, timeout=60)
        result = json.loads(out.read_text())
        differences = []
        for case, sample, model in zip(cases, result["samples"], actual, strict=True):
            expected, edges, faces = canonical(case, sample)
            got, actual_edges, actual_faces = canonical(case, model)
            assert edges == actual_edges and faces == actual_faces and got.keys() == expected.keys()
            maximum = max(math.dist(expected[k], got[k]) for k in expected)
            assert maximum < 1e-6, maximum
            differences.append(dict(maxVertexDistanceMeters=maximum, vertices=len(expected),
                                    edges=len(edges), faces=len(faces), loops=sum(len(f[-1]) for f in faces)))
        result.update(inputs=cases, native=actual, comparisons=differences)
        args.output.write_text(json.dumps(result, sort_keys=True)+"\n")


if __name__ == "__main__":
    main()

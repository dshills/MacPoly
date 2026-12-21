"""Independent Q07 sanitizer campaign and Q08 Blender topology/attribute readback."""
import argparse
import hashlib
from itertools import product
import json
import math
import os
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
POSITION = 1e-5
UV = 1e-5
NORMAL_DEGREES = 0.1


def recipes():
    def strip(op, n=1, flags=3, offset=(3, 0, 0), rotation=(0, 0, 0), scale=(1, 1, 1)):
        x = -0.5 if op == "bisect" else 0.5
        # Noncoplanar pair of quads. A UV seam, two material slots and authored edge flags
        # all meet at the common edge. Attributes must stay attached through reindexing.
        vertices = [[x+i, j*(1+i/8), (0, 0.25, -0.125)[i]] for j in range(2) for i in range(3)]
        uv = [[0, 0], [1, 0], [1, 1], [0, 1], [0.125, 0.25], [1, 0.25], [1, 1], [0.125, 1]]
        return dict(op=op, n=n, vertices=vertices, uv=uv, flags=flags,
                    offset=offset, rotation=rotation, scale=scale)
    return {"mirror": strip("mirror"), "bisectWeld": strip("bisect"), "array257": strip("array", 257),
            "arrayTRS": strip("array", 4, offset=(3, 0.25, -0.5), rotation=(0.125, -0.25, 0.3),
                              scale=(1.125, 0.875, 1)),
            "creased": strip("subdivide", flags=7), "subdivision4": strip("subdivide", 4)}


def wire(case):
    values = [case["op"], case["n"], case["flags"]]
    for group in ("vertices", "uv"):
        for row in case[group]:
            values.extend(row)
    for key in ("offset", "rotation", "scale"):
        values.extend(case[key])
    return " ".join(map(str, values)) + "\n"


def bijection(reference, actual):
    if len(reference) != len(actual):
        raise ValueError(f"Expected {len(reference)} vertices, got {len(actual)}")
    def bucket(point):
        if len(point) != 3:
            raise ValueError("Invalid vertex")
        return tuple(math.floor(x/POSITION) for x in point)
    grid = {}
    for i, p in enumerate(reference):
        grid.setdefault(bucket(p), []).append(i)
    mapping, used = [], set()
    worst = 0
    for p in actual:
        matches = []
        for key in product(*(range(x-1, x+2) for x in bucket(p))):
            for i in grid.get(key, ()):
                err = math.dist(p, reference[i])
                if err <= POSITION:
                    matches.append((i, err))
        if len(matches) != 1 or matches[0][0] in used:
            raise ValueError(f"No unique vertex for {p}")
        i, err = matches[0]
        used.add(i)
        mapping.append(i)
        worst = max(worst, err)
    return mapping, worst


def canonical(mesh, mapping):
    def vertex(i):
        if not 0 <= i < len(mapping):
            raise ValueError(f"Invalid index {i}")
        return mapping[i]
    edges, faces = {}, {}
    for a, b, flags in mesh["edges"]:
        key = tuple(sorted((vertex(a), vertex(b))))
        if key in edges or a == b:
            raise ValueError(f"Duplicate or degenerate edge {key}")
        edges[key] = flags
    for material, normal, loops in mesh["faces"]:
        if not all(math.isfinite(u) and math.isfinite(v) for _, u, v in loops):
            raise ValueError("Invalid corner UV")
        ring = [vertex(i) for i, u, v in loops]
        if len(set(ring)) != len(ring) or len(ring) < 3:
            raise ValueError("Invalid polygon")
        start = ring.index(min(ring))
        key = tuple(ring[start:]+ring[:start])
        if key in faces:
            raise ValueError(f"Duplicate face {key}")
        faces[key] = material, normal, [(u, v) for i, u, v in loops[start:]+loops[:start]]
    return edges, faces


def compare(reference, actual):
    mapping, position = bijection(reference["vertices"], actual["vertices"])
    edges, faces = canonical(reference, list(range(len(mapping))))
    got_edges, got_faces = canonical(actual, mapping)
    if edges != got_edges:
        differences = [(key, edges.get(key), got_edges.get(key))
                       for key in sorted(edges.keys() | got_edges.keys()) if edges.get(key) != got_edges.get(key)]
        raise ValueError(f"Edge endpoints or flags mismatch (expected, actual) {differences[:4]}")
    if faces.keys() != got_faces.keys():
        raise ValueError("Face count, incidence, winding or corner cycles differ")
    uv = angle = 0
    for key, (slot, n, coords) in faces.items():
        got_slot, got_n, got_coords = got_faces[key]
        if slot != got_slot:
            raise ValueError(f"Wrong material slot on {key}")
        uv = max(uv, *(math.dist(a, b) for a, b in zip(coords, got_coords)))
        for vector in (n, got_n):
            if len(vector) != 3 or not abs(math.hypot(*vector) - 1) < 1e-4:
                raise ValueError(f"Invalid unit normal on {key}")
        dot = sum(a*b for a, b in zip(n, got_n)) / (math.hypot(*n)*math.hypot(*got_n))
        angle = max(angle, math.degrees(math.acos(min(1, max(-1, dot)))))
    if uv > UV or angle > NORMAL_DEGREES:
        raise ValueError(f"Max UV error {uv}, normal error {angle} degrees")
    return {"vertices": len(mapping), "edges": len(edges), "faces": len(faces),
            "maxPositionMeters": position, "maxUV": uv, "maxNormalDegrees": angle}


def fingerprint(paths):
    return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}


def run(geometry, blender, output, seed=421):
    output = output.resolve()
    geometry = geometry.resolve()
    output.mkdir(parents=True, exist_ok=True)
    if any(output.iterdir()):
        raise ValueError("Use a new evidence directory")
    cases = recipes()
    (output/"recipes.json").write_text(json.dumps(cases, indent=2))
    # Freeze the Blender observation before the MacPoly verifier runs.
    worker = HERE/"geometry_blender.py"
    with tempfile.TemporaryDirectory(prefix="mp-geometry-") as temp:
        env = {k: v for k, v in os.environ.items() if not k.startswith(("BLENDER_", "PYTHON")) and k != "OCIO"}
        env.update(HOME=temp, TMPDIR=temp, BLENDER_USER_RESOURCES=temp)
        with (output/"blender.log").open("w") as log:
            subprocess.run([blender, "--background", "--factory-startup", "--disable-autoexec",
                            "--python-exit-code", "1", "--python", worker, "--", output],
                           cwd=temp, env=env, check=True, timeout=180, stdout=log, stderr=subprocess.STDOUT)
    reference = json.loads((output/"blender.json").read_text())
    if (reference["blender"], reference["build"]) != ("5.3.0", "02f0899d78e3"):
        raise ValueError("Blender build differs from the P00 reference")
    if reference["cases"].keys() != cases.keys():
        raise ValueError("Missing Blender observations")
    drivers = [HERE/"geometry_probe.cpp", HERE/"geometry.py", worker]
    kernel = [geometry/"src"/f"pg_{name}.cpp" for name in
              ("mesh_core", "mesh_layers", "modeling", "edge_route", "modifiers", "mpmesh", "primitives", "selection", "uv")]
    files = [*drivers, *kernel, *(geometry/"src").glob("*.hpp"), *(geometry/"include").glob("*.h")]
    sources = fingerprint(files)
    binary = output/"geometry-probe"
    flags = ["-std=c++20", "-O1", "-gline-tables-only", "-fsanitize=address,undefined",
             "-fno-sanitize-recover=all", "-fno-omit-frame-pointer"]
    # Build every participating object with instrumentation. Linking a Release kernel
    # would leave the actual publication and decoding paths unchecked.
    with (output/"compiler.log").open("w") as log:
        subprocess.run(["clang++", *flags, "-I", geometry/"include", "-I", geometry/"src",
                        drivers[0], *kernel, "-o", binary], cwd=output, stdout=log,
                       stderr=subprocess.STDOUT, timeout=360, check=True)
    if sources != fingerprint(files):
        raise ValueError("Kernel or probe changed while building")
    with (output/"sanitizers.log").open("w") as errors:
        stats = json.loads(subprocess.check_output([binary, str(seed), "100000"], stderr=errors, timeout=300))
        if stats != dict(seed=seed, operations=100000, checkedOutputs=50000, rejected=25000, corruptInputs=25000):
            raise ValueError(f"Incomplete validation corpus {stats}")
        native = subprocess.check_output([binary], text=True, input="".join(map(wire, cases.values())),
                                         stderr=errors, timeout=60)
    if len(native.splitlines()) != len(cases):
        raise ValueError("Missing native mesh")
    observed = dict(zip(cases, map(json.loads, native.splitlines())))
    (output/"native.json").write_text(json.dumps(observed, allow_nan=False))
    reports = {}
    failed = []
    for name in cases:
        try:
            reports[name] = compare(reference["cases"][name], observed[name])
        except ValueError as error:
            reports[name] = {"failure": str(error)}
            failed.append(name)
    summary = {"version": 1, "corpus": stats, "cases": reports, "failures": failed,
               "blender": reference["blender"], "build": reference["build"],
               "compiler": subprocess.check_output(["clang++", "--version"], text=True).splitlines()[0],
               "flags": flags, "sourceSHA256": sources,
               "artifactSHA256": fingerprint([binary, output/"recipes.json", output/"blender.json", output/"native.json"])}
    (output/"summary.json").write_text(json.dumps(summary, indent=2, sort_keys=True, allow_nan=False) + "\n")
    print("Validation corpus", stats, "Blender cases", len(reports), "Failures", failed)
    return not failed


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--geometry", type=Path, default=ROOT/"Sources/PolyGeometry")
    parser.add_argument("--blender", default=os.getenv("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--seed", type=int, default=421)
    opts = parser.parse_args()
    if not 0 <= opts.seed < 2**64:
        parser.error("seed must fit UInt64")
    raise SystemExit(int(not run(opts.geometry, opts.blender, opts.output, opts.seed)))

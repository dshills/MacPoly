"""Verify Q08 materialized expansion and Boolean → Bevel surfaces against Blender."""
import argparse
from collections import Counter
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
DISTANCE_METERS = 0.0001
VOLUME_FRACTION = 0.001


def blender_reference():
    import bpy

    def triangles(obj):
        evaluated = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
        mesh = evaluated.to_mesh()
        try:
            mesh.calc_loop_triangles()
            return [[list(mesh.vertices[v].co) for v in tri.vertices] for tri in mesh.loop_triangles]
        finally:
            evaluated.to_mesh_clear()

    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.mesh.primitive_cube_add(size=2)
    box = bpy.context.object
    bpy.ops.mesh.primitive_cube_add(size=1, location=(1, 0, 0))
    cutter = bpy.context.object
    modifier = box.modifiers.new("Cut", "BOOLEAN")
    modifier.operation = 'DIFFERENCE'
    modifier.solver = 'EXACT'
    modifier.object = cutter
    difference = triangles(box)
    bevel = box.modifiers.new("Chamfer", "BEVEL")
    bevel.limit_method = 'ANGLE'
    bevel.angle_limit = math.radians(30)
    bevel.offset_type = 'OFFSET'
    bevel.width = 0.05
    bevel.segments = 1
    return {"version": bpy.app.version_string, "build": bpy.app.build_hash.decode(),
            "difference": difference, "bevel": triangles(box)}


def closed_volume(triangles):
    # Validate directed incidence after welding only exact copies of the same position.
    edges = Counter()
    terms = []
    for tri in triangles:
        a, b, c = map(tuple, tri)
        if len({a, b, c}) != 3 or not all(math.isfinite(v) for p in tri for v in p):
            raise ValueError("Invalid triangle")
        edges.update(((a, b), (b, c), (c, a)))
        terms.append(sum(a[i]*(b[(i+1)%3]*c[(i+2)%3]-b[(i+2)%3]*c[(i+1)%3]) for i in range(3)))
    if any(n != 1 or edges[(b, a)] != 1 for (a, b), n in edges.items()):
        raise ValueError("Surface has an open, duplicate or inconsistently wound edge")
    volume = math.fsum(terms)/6
    if not volume > 0:
        raise ValueError("Expected positive signed volume")
    return volume


def directed_samples(source, target):
    # Blender's BVH is independent of the native triangulation and query code.
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree

    tree = BVHTree.FromPolygons([p for tri in target for p in tri],
                                [(3*i, 3*i+1, 3*i+2) for i in range(len(target))], all_triangles=True)
    worst = {"meters": -1}
    for tri in source:
        a, b, c = map(Vector, tri)
        samples = [(a+b+c)/3]
        samples.extend((i*a+j*b+(8-i-j)*c)/8 for i in range(9) for j in range(9-i))
        for p in samples:
            q, _, _, distance = tree.find_nearest(p)
            if q is None or not math.isfinite(distance):
                raise ValueError("No finite surface distance")
            if distance > worst["meters"]:
                worst = {"meters": distance, "sample": list(p), "closest": list(q)}
    return worst


def measure(output):
    reference = blender_reference()
    if (reference["version"], reference["build"]) != ("5.3.0", "02f0899d78e3"):
        raise ValueError("Unexpected Blender build")
    (output/"blender.json").write_text(json.dumps(reference, allow_nan=False))
    native = json.loads((output/"native.json").read_text())
    report = {}
    for stage in ("difference", "bevel"):
        a, b = native[stage], reference[stage]
        va, vb = closed_volume(a), closed_volume(b)
        if stage == "difference" and abs(vb - 7.5) > 1e-6:
            raise ValueError("Unexpected reference volume for the half-cube recess")
        ab, ba = directed_samples(a, b), directed_samples(b, a)
        volume_error = abs(va-vb)/vb
        passed = (volume_error <= VOLUME_FRACTION and max(ab["meters"], ba["meters"]) <= DISTANCE_METERS)
        report[stage] = {"status": "pass" if passed else "fail", "nativeVolume": va, "blenderVolume": vb,
                         "relativeVolumeError": volume_error, "nativeTriangles": len(a), "blenderTriangles": len(b),
                         "nativeToBlender": ab, "blenderToNative": ba}
    (output/"surfaces.json").write_text(json.dumps(report, indent=2, allow_nan=False))


def run(args):
    output, library = args.output.resolve(), args.library.resolve()
    output.mkdir(parents=True, exist_ok=True)
    if any(output.iterdir()):
        raise ValueError("Use a fresh evidence directory")
    worker = HERE/"geometry_models.py"
    native = HERE/"geometry_models.cpp"
    binary = output/"geometry-models"
    library_hash = hashlib.sha256(library.read_bytes()).hexdigest()
    subprocess.run(["clang++", "-std=c++20", "-O3", "-DNDEBUG", "-I", ROOT/"Sources/PolyGeometry/include",
                    native, library, "-o", binary], check=True)
    if library_hash != hashlib.sha256(library.read_bytes()).hexdigest():
        raise ValueError("Library changed during link")
    with (output/"native.json").open("w") as file:
        subprocess.run([binary], check=True, stdout=file, timeout=60)
    large = json.loads(subprocess.check_output([binary, "--large"], timeout=180))
    if large["triangles"] != 5013504 or not large["deniedDefaultAndOneBelow"]:
        raise ValueError("Large output or budget enforcement failed")
    (output/"large.json").write_text(json.dumps(large))
    with tempfile.TemporaryDirectory(prefix="mp-models-") as temp:
        env = {k: v for k, v in os.environ.items() if not k.startswith(("BLENDER_", "PYTHON")) and k != "OCIO"}
        env.update(HOME=temp, TMPDIR=temp, BLENDER_USER_RESOURCES=temp)
        with (output/"blender.log").open("w") as log:
            subprocess.run([args.blender, "--background", "--factory-startup", "--disable-autoexec",
                            "--python-exit-code", "1", "--python", worker, "--", output],
                           cwd=temp, env=env, check=True, timeout=180, stdout=log, stderr=subprocess.STDOUT)
    surfaces = json.loads((output/"surfaces.json").read_text())
    failures = [key for key in ("difference", "bevel") if surfaces[key]["status"] != "pass"]
    summary = {"version": 1, "librarySHA256": library_hash, "cases": surfaces, "large": large,
               "samplesPerTriangle": 46, "distanceLimitMeters": DISTANCE_METERS,
               "relativeVolumeLimit": VOLUME_FRACTION, "failures": failures}
    (output/"summary.json").write_text(json.dumps(summary, indent=2, allow_nan=False) + "\n")
    print("Materialized triangles", large["triangles"], "Surface failures", failures)
    return not failures


if __name__ == "__main__":
    if "--" in sys.argv:
        measure(Path(sys.argv[sys.argv.index("--")+1]))
    else:
        parser = argparse.ArgumentParser(description=__doc__)
        parser.add_argument("--output", type=Path, required=True)
        parser.add_argument("--library", type=Path, default=ROOT/".build/DerivedData/Build/Products/Release/libPolyGeometry.a")
        parser.add_argument("--blender", default=os.getenv("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender"))
        raise SystemExit(int(not run(parser.parse_args())))

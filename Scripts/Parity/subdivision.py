#!/usr/bin/env python3
"""Build and check P03 Catmull-Clark against the Blender build locked by P00.

Run python3 Scripts/Parity/subdivision.py [--sanitize] from the project root.
The native executable also checks cache lifetime, concurrent reuse, attribute
propagation and budget refusal. A reference mismatch exits non-zero.
"""
import argparse
import json
import math
from itertools import product
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def evaluate_reference(bpy, case):
    src = case["source"]
    mesh = bpy.data.meshes.new("Subdivision oracle")
    loops = [corners for _, corners in src["faces"]]
    mesh.from_pydata(src["vertices"], [], [[v for v, _, _ in row] for row in loops])
    for i in range(2):
        mesh.materials.append(bpy.data.materials.new(f"Slot {i}"))
    uv = mesh.uv_layers.new()
    for poly, (slot, row) in zip(mesh.polygons, src["faces"], strict=True):
        poly.material_index = slot
        for corner, (_, u, v) in zip(poly.loop_indices, row, strict=True):
            uv.data[corner].uv = (u, v)
    creases = {tuple(sorted(pair)) for pair in src["creases"]}
    attr = mesh.attributes.new("crease_edge", "FLOAT", "EDGE")
    for edge in mesh.edges:
        if tuple(sorted(edge.vertices)) in creases:
            attr.data[edge.index].value = 1
    mesh.update()
    obj = bpy.data.objects.new("Oracle", mesh)
    bpy.context.scene.collection.objects.link(obj)
    sub = obj.modifiers.new("Catmull-Clark", "SUBSURF")
    sub.subdivision_type = 'CATMULL_CLARK'
    sub.levels = case["levels"]
    sub.uv_smooth = 'NONE'
    sub.use_limit_surface = False
    sub.use_creases = True
    sub.boundary_smooth = 'PRESERVE_CORNERS' if case["pin"] else 'ALL'
    ref = obj.evaluated_get(bpy.context.evaluated_depsgraph_get()).data
    vertices = [tuple(v.co) for v in ref.vertices]
    faces = [(p.material_index, [(ref.loops[i].vertex_index, *ref.uv_layers.active.data[i].uv)
                                  for i in p.loop_indices]) for p in ref.polygons]
    bpy.data.objects.remove(obj, do_unlink=True)
    return vertices, faces


def check(case, vertices, faces):
    candidate = case["result"]
    if len(candidate["vertices"]) != len(vertices) or len(candidate["faces"]) != len(faces):
        raise ValueError("Vertex or face counts differ")
    mapping = {}
    errors = []
    # Small, non-coincident fixtures. Match every vertex bijectively before
    # comparing wound loops, per-corner UVs and face material partitions.
    for i, point in enumerate(candidate["vertices"]):
        error, target = min((math.dist(point, v), j) for j, v in enumerate(vertices))
        if not error <= 1e-5 or target in mapping.values():
            raise ValueError(f"Vertex {i} {point} vs {vertices[target]} (error {error} m)")
        mapping[i] = target
        errors.append(error)

    def keyed(rows, ids):
        result = {}
        for slot, row in rows:
            items = [(ids[v], (u, w)) for v, u, w in row]
            start = items.index(min(items))
            rotated = items[start:] + items[:start]
            result[tuple(v for v, _ in rotated)] = (slot, [uv for _, uv in rotated])
        if len(result) != len(rows):
            raise ValueError("Duplicate face")
        return result

    native = keyed(candidate["faces"], mapping)
    oracle = keyed(faces, range(len(vertices)))
    if native.keys() != oracle.keys():
        raise ValueError("Oriented face loops differ")
    for key, (slot, row) in native.items():
        if slot != oracle[key][0]:
            raise ValueError("Material slots differ")
        for a, b in zip(row, oracle[key][1], strict=True):
            if not math.dist(a, b) <= 1e-6:
                raise ValueError(f"UV differs on {key}: {a} vs {b}")
    return max(errors)


def verify(path, lock):
    import bpy
    locked = json.loads(lock.read_text())
    if bpy.app.build_hash.decode() != locked["build"] or bpy.app.version_string != locked["version"]:
        raise ValueError("Blender version or build differs from P00")
    cases = [json.loads(line) for line in path.read_text().splitlines()]
    combinations = {(c["closed"], c["crease"], c["pin"], c["levels"]) for c in cases}
    if len(cases) != 16 or combinations != set(product((0, 1), (0, 1), (0, 1), (1, 2))):
        raise ValueError("Expected 16 distinct subdivision cases")
    maximum = 0
    failures = []
    for case in cases:
        description = {key: case[key] for key in ("closed", "crease", "pin", "levels")}
        try:
            vertices, faces = evaluate_reference(bpy, case)
            maximum = max(maximum, check(case, vertices, faces))
            if case is cases[0]:
                for altered_vertices, altered_faces in (
                    ([(99, 99, 99)] + vertices[1:], faces),
                    (vertices, [(slot, list(reversed(row))) for slot, row in faces]),
                    (vertices, [(slot, [(v, u + 0.01, w) for v, u, w in row]) for slot, row in faces]),
                    (vertices, [(slot + 1, row) for slot, row in faces]),
                ):
                    try:
                        check(case, altered_vertices, altered_faces)
                    except ValueError:
                        continue
                    raise ValueError("Deliberate oracle corruption was accepted")
        except ValueError as error:
            failures.append((description, str(error)))
    if failures:
        raise ValueError(f"Subdivision mismatch {failures}")
    print(f"{len(cases)} subdivision cases passed, maximum position error {maximum:.9g} m")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--sanitize', action='store_true')
    parser.add_argument('--blender', default='/Applications/Blender.app/Contents/MacOS/Blender')
    args = parser.parse_args()
    build = Path('.build/parity').resolve()
    build.mkdir(parents=True, exist_ok=True)
    geo = Path('Sources/PolyGeometry')
    script = Path(__file__).resolve()
    lock = Path('Fixtures/Parity/Catalogue/lock.json').resolve()
    with tempfile.TemporaryDirectory(dir=build) as work:
        temp = Path(work)
        binary = temp / "subdivision"
        flags = ["-O1", "-g", "-fsanitize=address,undefined", "-fno-sanitize-recover=all"] if args.sanitize else ["-O3"]
        sources = [geo / 'src' / (name + '.cpp') for name in
                   ('pg_mesh_core', 'pg_mesh_layers', 'pg_primitives', 'pg_modifiers', 'pg_modeling', 'pg_edge_route')]
        subprocess.run(['xcrun', 'clang++', '-std=c++20', *flags, '-I', geo / 'include', '-I', geo / 'src',
                        script.with_suffix('.cpp'), *sources, '-o', binary], check=True)
        path = temp / 'cases.jsonl'
        with path.open('w') as output:
            subprocess.run([binary], stdout=output, check=True, timeout=120)
        env = {key: val for key, val in os.environ.items() if not key.startswith(('BLENDER_', 'PYTHON'))}
        for key in ('BLENDER_USER_CONFIG', 'BLENDER_USER_SCRIPTS', 'BLENDER_USER_DATAFILES',
                    'BLENDER_USER_EXTENSIONS', 'TMPDIR'):
            folder = temp / key
            folder.mkdir()
            env[key] = str(folder)
        subprocess.run([args.blender, '-b', '--factory-startup', '--disable-autoexec', '--python-exit-code',
                        '1', '-P', script, '--', path, lock], cwd=temp, env=env, timeout=120, check=True)


if __name__ == "__main__":
    if "--" in sys.argv:
        verify(*map(Path, sys.argv[sys.argv.index("--") + 1:]))
    else:
        main()

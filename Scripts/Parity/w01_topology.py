"""Untimed W01 comparison of every distinct measured full-quality geometry.

The disabled and resident cases share a static shape. Compare it and all nine
dirty shapes against the pinned Blender worker. This checks kernel results
separately from the cache counters and timed data consumption in w01.py.
"""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
OPS = ("MIRROR", "ARRAY", "SUBSURF", "STACK")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read(stream, shape, dtype):
    import numpy as np
    count = math.prod(shape)
    data = stream.read(count * np.dtype(dtype).itemsize)
    return np.frombuffer(data, dtype=dtype, count=count).reshape(shape)


def canonical(xyz, edges, faces, uv, normals):
    import numpy as np
    require(np.isfinite(xyz).all() and np.isfinite(uv).all(), "nonfinite data")
    length = np.linalg.norm(normals, axis=1)
    require(np.all(np.abs(length-1) < 1e-4), "invalid face normal")
    # The W01 grids lie on an XZ lattice. This indexes candidates only.
    # Compare all three coordinates at full precision after bijective matching.
    xz = np.rint(xyz[:, [0, 2]] * 4096).astype(np.int64)
    order = np.lexsort(xz.T)
    keys = xz[order]
    require(np.any(keys[:-1] != keys[1:], axis=1).all(), "ambiguous vertex")
    inverse = np.empty(len(xyz), dtype=np.int32)
    inverse[order] = np.arange(len(order))
    pairs = np.sort(inverse[edges[:, :2]], axis=1)
    edge_rows = np.column_stack((pairs, edges[:, 2]))[np.lexsort(pairs.T)]
    rings = inverse[faces[:, :4]]
    cycle = (np.argmin(rings, axis=1)[:, None] + np.arange(4)) % 4
    rings = np.take_along_axis(rings, cycle, axis=1)
    uv = np.take_along_axis(uv, cycle[:, :, None], axis=1)
    face_order = np.lexsort(rings.T)
    rows = np.column_stack((rings, faces[:, 4]))[face_order]
    return (keys, xyz[order], edge_rows, rows, uv[face_order], (normals/length[:, None])[face_order])


def reference(mesh):
    import numpy as np

    def get(domain, property_name, *dimensions, dtype=np.float32):
        data = np.empty((len(domain), *dimensions), dtype=dtype)
        domain.foreach_get(property_name, data.ravel())
        return data

    xyz = get(mesh.vertices, "co", 3).astype(np.float64)
    flags = get(mesh.edges, "use_edge_sharp", dtype=np.bool_).astype(np.int32)
    flags += 2 * get(mesh.edges, "use_seam", dtype=np.bool_)
    crease = mesh.attributes.get("crease_edge")
    if crease:
        flags += 4 * (get(crease.data, "value") != 0)
    edges = np.column_stack((get(mesh.edges, "vertices", 2, dtype=np.int32), flags))
    require((get(mesh.polygons, "loop_total", dtype=np.int32) == 4).all(), "expected quads")
    cycles = get(mesh.loops, "vertex_index", dtype=np.int32).reshape(-1, 4)
    faces = np.column_stack((cycles, get(mesh.polygons, "material_index", dtype=np.int32)))
    normals = get(mesh.polygons, "normal", 3).astype(np.float64)
    uv = get(mesh.uv_layers.active.uv, "vector", 2).reshape(-1, 4, 2)
    return canonical(xyz, edges, faces, uv, normals)


def compare(stream, n, operation, edit, mesh):
    import numpy as np
    nv, ne, nf = len(mesh.vertices), len(mesh.edges), len(mesh.polygons)
    header = list(map(int, read(stream, (6,), "<u4")))
    require(header == [n, operation, edit, nv, ne, nf], f"case order or count mismatch {header}")
    native = canonical(read(stream, (nv, 3), "<f8"), read(stream, (ne, 3), "<u4"),
                       read(stream, (nf, 5), "<u4"), read(stream, (nf, 4, 2), "<f4"),
                       read(stream, (nf, 3), "<f8"))
    blender = reference(mesh)
    for index, what in ((0, "lattice"), (2, "edge endpoints or flags"), (3, "corner cycles or slots")):
        require(np.array_equal(native[index], blender[index]), f"{what} differ")
    position = float(np.linalg.norm(native[1] - blender[1], axis=1).max())
    uv = float(np.linalg.norm(native[4] - blender[4], axis=2).max())
    dot = (native[5]*blender[5]).sum(axis=1)
    angle = math.degrees(math.acos(float(np.clip(dot.min(), -1, 1))))
    require(position <= 1e-5 and uv <= 1e-5 and angle <= .1, f"position {position} UV {uv} normal {angle}")
    return dict(vertices=nv, edges=ne, faces=nf, maxPositionMeters=position, maxUV=uv, maxNormalDegrees=angle)


def verify(out, sizes):
    import bpy
    # Reuse the pinned Blender recipes, with an empty size list to skip all timings.
    sys.argv = [sys.argv[0], "--", os.devnull]
    worker = runpy.run_path(str(HERE/"w01_blender.py"))
    results = {}
    with subprocess.Popen([out/"w01-topology", *sizes], stdout=subprocess.PIPE) as native:
        try:
            for n in map(int, sizes):
                for index, op in enumerate(OPS):
                    base = worker["grid"](n, op == "STACK")
                    obj = worker["create"](base, op)
                    bpy.context.scene.collection.objects.link(obj)
                    for edit in (0, *range(3, 12)):
                        case = f"{n}-{op}-" + (f"trial{edit-3}" if edit else "static")
                        if op == "STACK":
                            obj.modifiers[0].constant_offset_displace.x = 3 + edit/64
                        else:
                            base.vertices[len(base.vertices)//2].co.y = edit/2048
                            base.update()
                        mesh = obj.evaluated_get(bpy.context.evaluated_depsgraph_get()).data
                        try:
                            results[case] = compare(native.stdout, n, index, edit, mesh)
                        except ValueError as error:
                            raise ValueError(f"{case}: {error}") from error
                    bpy.data.objects.remove(obj, do_unlink=True)
                    bpy.data.meshes.remove(base)
            require(not native.stdout.read(1), "extra native data")
            require(native.wait() == 0, "native worker failed")
        finally:
            if native.poll() is None:
                native.kill()
    (out/"cases.json").write_text(json.dumps(results, indent=2, allow_nan=False) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--sizes", nargs="+", choices=("32", "128"), default=["32", "128"])
    parser.add_argument("--library", type=Path, default=ROOT/".build/DerivedData/Build/Products/Release/libPolyGeometry.a")
    parser.add_argument("--blender", default=os.getenv("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    require(len(set(args.sizes)) == len(args.sizes), "duplicate sizes")
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    script = Path(__file__).resolve()
    sources = [script, script.with_suffix(".cpp"), HERE/"w01_blender.py", args.library]

    def digest():
        return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sources}

    hashes = digest()
    subprocess.run(["clang++", "-std=c++20", "-O3", "-DNDEBUG", "-I", ROOT/"Sources/PolyGeometry/include",
                    script.with_suffix(".cpp"), args.library, "-o", out/"w01-topology"], check=True)
    with tempfile.TemporaryDirectory() as temp, (out/"blender.log").open("w") as log:
        env = {k: v for k, v in os.environ.items() if not k.startswith(("BLENDER_", "PYTHON")) and k != "OCIO"}
        env.update(HOME=temp, TMPDIR=temp, BLENDER_USER_RESOURCES=temp)
        subprocess.run([args.blender, "--background", "--factory-startup", "--disable-autoexec",
                        "--python-exit-code", "1", "--python", script, "--", out, *args.sizes],
                       cwd=temp, env=env, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=300)
    require(hashes == digest(), "candidate changed during comparison")
    cases = json.loads((out/"cases.json").read_text())
    require(len(cases) == len(OPS)*10*len(args.sizes), "missing shape")
    summary = dict(cases=len(cases), sha256=hashes, sizes=args.sizes, blender="5.3.0 02f0899d78e3",
                   **{k: max(row[k] for row in cases.values()) for k in ("maxPositionMeters", "maxUV", "maxNormalDegrees")})
    (out/"summary.json").write_text(json.dumps(summary, indent=2, allow_nan=False) + "\n")
    print(f"Verified {len(cases)} W01 shapes")


if __name__ == "__main__":
    if "--" in sys.argv:
        path, *sizes = sys.argv[sys.argv.index("--")+1:]
        verify(Path(path), sizes)
    else:
        main()

"""P05 independent Blender checks for projection, signed offset, corner transfer, lattices and finishing."""
import argparse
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


def reference(path):
    import bpy

    if (bpy.app.version_string, bpy.app.build_hash.decode()) != ("5.3.0", "02f0899d78e3"):
        raise ValueError("Expected the P00 Blender build")
    bpy.ops.wm.read_factory_settings(use_empty=True)

    def make(name, points, faces):
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(points, [], faces)
        mesh.uv_layers.new(name="Surface")
        mesh.update()
        obj = bpy.data.objects.new(name, mesh)
        bpy.context.scene.collection.objects.link(obj)
        return obj

    points = [(x, 1 + x/4 + z/8, z) for x, z in ((-2, -2), (-2, 2), (2, 2), (2, -2))]
    target = make("Target", points, [(0, 1, 2, 3)])
    for i, (x, y, z) in enumerate(points):
        target.data.uv_layers.active.uv[i].vector = (x/4 + .5, z/4 + .5)
    target.data.update()
    grid = [(i/4-1, 0, j/4-1) for j in range(9) for i in range(9)]
    faces = [(b, b+9, b+10, b+1) for j in range(8) for i in range(8) for b in (9*j+i,)]
    source = make("Cage", grid, faces)
    for corner in source.data.uv_layers.active.uv:
        corner.vector = (0, 0)
    source.data.update()

    def evaluated():
        return source.evaluated_get(bpy.context.evaluated_depsgraph_get()).data

    result = {}
    wrap = source.modifiers.new("Wrap", "SHRINKWRAP")
    wrap.target = target
    wrap.wrap_mode = "ABOVE_SURFACE"
    wrap.wrap_method = "NEAREST_SURFACEPOINT"
    result["nearest"] = [list(v.co) for v in evaluated().vertices]
    wrap.offset = 0.125
    result["offset"] = [list(v.co) for v in evaluated().vertices]
    wrap.wrap_method = "PROJECT"
    wrap.offset = 0
    wrap.use_project_x = wrap.use_project_z = False
    wrap.use_project_y = wrap.use_positive_direction = True
    wrap.use_negative_direction = False
    result["project"] = [list(v.co) for v in evaluated().vertices]
    source.modifiers.remove(wrap)

    transfer = source.modifiers.new("Transfer", "DATA_TRANSFER")
    transfer.object = target
    transfer.use_loop_data = True
    transfer.data_types_loops = {"UV"}
    transfer.loop_mapping = "POLYINTERP_NEAREST"
    transfer.layers_uv_select_src = "ALL"
    transfer.layers_uv_select_dst = "NAME"
    result["uv"] = [list(c.vector) for c in evaluated().uv_layers.active.uv]
    # Three layers exercise control points, interior cells and samples outside the cage.
    from mathutils import Matrix
    points = [(x/2-2, y, z*.375-1.5) for y in (-1.5, .25, 1.375) for z in range(9) for x in range(9)]
    faces = [(b, b+9, b+10, b+1) for layer in range(3) for z in range(8) for x in range(8)
             for b in (81*layer + 9*z + x,)]
    source = make("Layers", points, faces)
    modes = ("KEY_LINEAR", "KEY_CARDINAL", "KEY_CATMULL_ROM", "KEY_BSPLINE")
    for case in range(6):
        lattice = bpy.data.lattices.new("Grid")
        lattice.points_u = 4
        lattice.points_v = 1 if case == 5 else 3
        lattice.points_w = 1 if case == 5 else 4
        interp = modes[case] if case < 4 else modes[0]
        lattice.interpolation_type_u = interp
        lattice.interpolation_type_v = modes[3] if case == 4 else interp
        lattice.interpolation_type_w = modes[2] if case == 4 else interp
        cage = bpy.data.objects.new("Lattice", lattice)
        bpy.context.scene.collection.objects.link(cage)
        cage.matrix_world = Matrix(((0, -.75, 0, .125), (1.25, 0, 0, -.25),
                                    (0, 0, 1.5, .375), (0, 0, 0, 1)))
        for idx, p in enumerate(lattice.points):
            i, j, k = idx % 4, (idx//4) % lattice.points_v, idx//(4*lattice.points_v)
            p.co_deform = (p.co.x + .025*(j-1)*(k-1.5), p.co.y + .03*(i-1.5)**2-.04*k,
                           p.co.z - .025*(i-1.5)*j)
        mod = source.modifiers.new("Lattice", "LATTICE")
        mod.object = cage
        mod.strength = .625
        result[f"lattice{case}"] = [list(v.co) for v in evaluated().vertices]
        source.modifiers.remove(mod)
        bpy.data.objects.remove(cage, do_unlink=True)
    # Compare every loop normal. The slanted upper edge makes angle,
    # area and combined contributions distinct at both shared vertices.
    hinge = make("Hinge", [(0,0,0), (2,0,0), (3,3,0), (0,3,0), (2,0,1), (0,0,1)],
                 [(0,1,2,3), (1,0,5,4)])
    weight = hinge.modifiers.new("Normals", "WEIGHTED_NORMAL")
    for i, (mode, bias, keep) in enumerate([
        ("FACE_AREA", 50, False), ("CORNER_ANGLE", 50, False),
        ("FACE_AREA_WITH_ANGLE", 50, False), ("FACE_AREA", 60, False),
        ("FACE_AREA", 25, False), ("FACE_AREA", 50, True),
    ]):
        weight.mode, weight.weight, weight.keep_sharp = mode, bias, keep
        geo = hinge.evaluated_get(bpy.context.evaluated_depsgraph_get()).data
        result[f"normal{i}"] = [list(c.vector) for c in geo.corner_normals]
    strips = make("Strips", [(-1,0,0), (0,0,0), (0,1,0), (-1,1,0),
                             (.01,0,0), (1,0,0), (1,1,0), (.01,1,0)],
                  [(0,1,2,3), (4,5,6,7)])
    weld = strips.modifiers.new("Weld", "WELD")
    weld.merge_threshold = .02
    for mode in ("ALL", "CONNECTED"):
        weld.mode = mode
        geo = strips.evaluated_get(bpy.context.evaluated_depsgraph_get()).data
        result[f"weld{mode}"] = sorted(list(v.co) for v in geo.vertices)
    path.write_text(json.dumps(result, allow_nan=False))


def run():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--blender", default=os.getenv("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--library", type=Path, default=ROOT/".build/DerivedData/Build/Products/Release/libPolyGeometry.a")
    args = parser.parse_args()
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    script = Path(__file__).resolve()
    binary = out/"surface"
    library = args.library.resolve()
    with tempfile.TemporaryDirectory() as temp, (out/"blender.log").open("w") as log:
        env = {k: v for k, v in os.environ.items() if not k.startswith(("BLENDER_", "PYTHON")) and k != "OCIO"}
        env.update(HOME=temp, TMPDIR=temp, BLENDER_USER_RESOURCES=temp)
        subprocess.run([args.blender, "--background", "--factory-startup", "--disable-autoexec",
                        "--python-exit-code", "1", "--python", script, "--", out/"blender.json"],
                       cwd=temp, env=env, stdout=log, stderr=subprocess.STDOUT, timeout=90, check=True)
    digest = hashlib.sha256(library.read_bytes()).hexdigest()
    subprocess.run(["clang++", "-std=c++20", "-O3", "-I", ROOT/"Sources/PolyGeometry/include",
                    script.with_suffix(".cpp"), library, "-o", binary], check=True)
    if digest != hashlib.sha256(library.read_bytes()).hexdigest():
        raise ValueError("Geometry library changed")
    with (out/"native.json").open("w") as stream:
        subprocess.run([binary], stdout=stream, check=True, timeout=30)
    native, blender = [json.loads((out/name).read_text()) for name in ("native.json", "blender.json")]
    errors = {}
    counts = {"nearest": 81, "offset": 81, "project": 81, "uv": 256}
    counts.update({f"lattice{i}": 243 for i in range(6)})
    counts.update({f"normal{i}": 8 for i in range(6)})
    counts.update(weldALL=6, weldCONNECTED=8)
    for name, count in counts.items():
        pairs = list(zip(native[name], blender[name], strict=True))
        if len(pairs) != count or not all(math.isfinite(math.dist(a, b)) for a, b in pairs):
            raise ValueError(f"Incomplete or nonfinite {name} samples")
        errors[name] = max(math.dist(a, b) for a, b in pairs)
    report = dict(blender="5.3.0 02f0899d78e3", librarySHA256=digest, maxError=errors)
    (out/"summary.json").write_text(json.dumps(report, allow_nan=False, indent=2) + "\n")
    print(errors)
    # Blender stores custom loop normals in a quantized fan basis. Compare
    # decoded unit vectors with an absolute tolerance of 0.0005 (~0.029°).
    if any(err > (5e-4 if key.startswith("normal") else 1e-5) for key, err in errors.items()):
        raise ValueError("Maximum position, UV or normal error exceeds the fixture tolerance")


if __name__ == "__main__":
    if "--" in sys.argv:
        reference(Path(sys.argv[-1]))
    else:
        run()

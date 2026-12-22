"""Independent Blender producer/consumer for the Q30 mesh profiles."""
import ctypes

# End on a crash with the signal number and no system dialog.
libc = ctypes.CDLL(None)
libc.signal.argtypes = [ctypes.c_int, ctypes.c_void_p]
libc.signal.restype = ctypes.c_void_p
for number in (4, 6, 8, 10, 11):
    libc.signal(number, ctypes.cast(libc._exit, ctypes.c_void_p))

import itertools
import json
import sys
from pathlib import Path
from xml.etree import ElementTree

import bpy
from mathutils import Vector

mode, directory = sys.argv[sys.argv.index("--") + 1:]
root = Path(directory)
axes = dict(forward_axis="NEGATIVE_Z", up_axis="Y")


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def produce():
    (root / "foreign.svg").write_text(
        "<svg width='1000mm' height='2000mm' viewBox='1500 -5000 1000 2000'>"
        "<path d='M1500 -5000 h1000 v2000 h-1000 z'/></svg>")
    reset()
    bpy.ops.mesh.primitive_cube_add(size=1, location=(2, 3, 4))
    bpy.context.object.scale = 1, 3, 2
    bpy.context.view_layer.update()
    bpy.ops.wm.stl_export(filepath=str(root / "foreign.stl"), global_scale=1000, **axes)
    bpy.ops.wm.ply_export(filepath=str(root / "foreign.ply"), export_uv=False,
                          export_normals=False, export_colors='NONE', **axes)
    bpy.ops.wm.alembic_export(filepath=str(root / "foreign.abc"), start=1, end=1,
                              triangulate=True, as_background_job=False)
    # Force vertex and index arrays above the compression threshold.
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.mesh.subdivide(number_cuts=4)
    bpy.ops.object.mode_set(mode="OBJECT")
    bpy.ops.export_scene.fbx(filepath=str(root / "foreign.fbx"), object_types={"MESH"},
                            bake_anim=False, axis_forward="-Z", axis_up="Y")
    payload = (root / "foreign.fbx").read_bytes()
    p = payload.index(b"Verticesd") + len(b"Verticesd")
    assert int.from_bytes(payload[p+4:p+8], "little") == 1, "FBX was not compressed"


def consume_mesh(ext):
    reset()
    path = str(root / ("native." + ext))
    if ext == "fbx":
        bpy.ops.wm.fbx_import(filepath=path)
    elif ext == "abc":
        bpy.ops.wm.alembic_import(filepath=path, as_background_job=False)
    elif ext == "stl":
        bpy.ops.wm.stl_import(filepath=path, global_scale=0.001, use_facet_normal=True, **axes)
    else:
        bpy.ops.wm.ply_import(filepath=path, **axes)
    bpy.context.view_layer.update()
    obj, = [x for x in bpy.data.objects if x.type == 'MESH']
    vertices = [obj.matrix_world @ v.co for v in obj.data.vertices]
    expected = [Vector(p) for p in itertools.product([1.5, 2.5], [1.5, 4.5], [3, 5])]
    assert len(obj.data.polygons) == 12
    err = max(max(min((p-q).length for q in b) for p in a)
              for a, b in [(expected, vertices), (vertices, expected)])
    assert err < 1e-5, (ext, err, vertices)
    volume = 0
    for face in obj.data.polygons:
        a, b, c = (vertices[i] for i in face.vertices)
        # FBX keeps the reflected transform, which turns the winding around in world space.
        cross = (b-a).cross(c-a) * (-1 if obj.matrix_world.determinant() < 0 else 1)
        assert cross.dot(a-Vector((2, 3, 4))) > 0, (ext, "reversed face")
        volume += a.dot(b.cross(c)) / 6 * (-1 if obj.matrix_world.determinant() < 0 else 1)
    assert abs(volume-6) < 0.0001, (ext, volume)
    return {"maxPositionErrorMeters": err, "signedVolume": volume, "outwardFaces": 12}


def consume_svg():
    reset()
    path = root / "native.svg"
    vector = ElementTree.parse(path).getroot()
    assert list(map(float, vector.get('viewBox').split())) == [1500, -5000, 1000, 2000]
    expected = set(itertools.product([1500, 2500], [-5000, -3000]))
    coords = {tuple(map(float, pair.split(','))) for shape in vector for pair in shape.get('points').split()}
    assert coords == expected
    bpy.ops.import_curve.svg(filepath=str(path))
    bpy.context.view_layer.update()
    curves = [o for o in bpy.data.objects if o.type == "CURVE"]
    assert len(curves) == 4
    err = max((o.dimensions - Vector((1, 2, 0))).length for o in curves)
    # Blender re-centres imported curves and rounds CSS units. Test vector
    # coordinates separately, and check all four curve extents within 0.5 mm.
    assert err < 0.0005
    return {"maxBlenderExtentErrorMeters": err, "vectorPositionError": 0, "curves": len(curves)}


if mode == "produce":
    produce()
else:
    result = {ext: consume_mesh(ext) for ext in ["fbx", "abc", "stl", "ply"]}
    result["svg"] = consume_svg()
    result["consumer"] = bpy.app.version_string
    (root / "blender.json").write_text(json.dumps(result, indent=2))

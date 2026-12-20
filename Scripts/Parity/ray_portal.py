"""CPU Cycles oracle for the Ray Portal closure. Run via Blender --python."""
import json
from pathlib import Path
import sys
import tempfile

import bpy
import OpenEXR


def panel(name, position):
    bpy.ops.mesh.primitive_plane_add(size=2, location=position)
    material = bpy.data.materials.new(name)
    bpy.context.object.data.materials.append(material)
    tree = material.node_tree
    tree.nodes.clear()
    return tree, tree.nodes.new("ShaderNodeOutputMaterial").inputs["Surface"]


def emitter(position, rgb):
    tree, output = panel("Emitter", position)
    shader = tree.nodes.new("ShaderNodeEmission")
    shader.inputs["Color"].default_value = (*rgb, 1)
    tree.links.new(shader.outputs[0], output)


def portal(position, offset=None, direction=None, relative=False):
    tree, output = panel("Portal", position)
    shader = tree.nodes.new("ShaderNodeBsdfRayPortal")
    shader.inputs["Color"].default_value = (.5, .25, .75, 1)
    for socket, value in [("Position", offset), ("Direction", direction)]:
        if value is None:
            continue
        expr = tree.nodes.new("ShaderNodeVectorMath")
        expr.operation = 'ADD'
        expr.inputs[0].default_value = value
        if socket == "Position" and relative:
            geometry = tree.nodes.new("ShaderNodeNewGeometry")
            tree.links.new(geometry.outputs["Position"], expr.inputs[1])
        tree.links.new(expr.outputs[0], shader.inputs[socket])
    tree.links.new(shader.outputs[0], output)


def test(root, name, offset=None, direction=None, relative=False, chain=False, limit=8):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    render = scene.render
    render.engine = 'CYCLES'
    scene.cycles.device = 'CPU'
    scene.cycles.samples = 1
    scene.cycles.use_denoising = False
    scene.cycles.max_bounces = 0
    scene.cycles.transparent_max_bounces = limit
    render.resolution_x = render.resolution_y = 8
    render.resolution_percentage = 100
    render.film_transparent = True
    render.image_settings.file_format = 'OPEN_EXR'
    render.image_settings.color_depth = '32'
    render.filepath = str(root / (name + ".exr"))
    bpy.ops.object.camera_add(location=(0, 0, 2))
    scene.camera = bpy.context.object
    scene.camera.data.type = 'ORTHO'
    scene.camera.data.ortho_scale = 1.2
    portal((0, 0, 0), offset, direction, relative)
    emitter((0, 0, -1), (.8, .1, .2))
    emitter((4, 0, -1), (.2, .4, .6))
    emitter((4, 0, 1), (.1, .2, .8))
    if chain:
        portal((4, 0, 0), (0, 0, -.2), (0, 0, -1))
    bpy.ops.render.render(write_still=True)
    with OpenEXR.File(render.filepath, separate_channels=True) as exr:
        rgba = [float(exr.channels()[key].pixels[4, 4]) for key in "RGBA"]
    return dict(name=name, offset=offset, direction=direction, relative=relative, chain=chain, rgba=rgba)


def compare(root):
    return [
        test(root, "unlinked"),
        test(root, "fixed", (4, 0, .2)),
        test(root, "relative", (4, 0, 0), relative=True),
        test(root, "zero_vector", (4, 0, 0), (0, 0, 0)),
        test(root, "redirect", direction=(1, 0, -.25)),
        test(root, "reverse", (4, 0, 0), (0, 0, 8)),
        test(root, "sky", (9, 0, 0)),
        test(root, "cycle", (0, 0, .2)),
        test(root, "chain", (4, 0, .2), chain=True),
    ]


if __name__ == "__main__":
    out = Path(sys.argv[sys.argv.index("--") + 1]).resolve()
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as scratch:
        root = Path(scratch)
        payload = dict(blender=bpy.app.version_string, build=bpy.app.build_hash.decode(),
                       engine="Cycles CPU", maxBounces=0, transparentMaxBounces=8,
                       cases=compare(root),
                       chainAtLimitOne=test(root, "limit", (4, 0, .2), chain=True, limit=1)["rgba"])
    out.write_text(json.dumps(payload, sort_keys=True, indent=2, allow_nan=False) + "\n")

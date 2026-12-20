"""Independently author, relocate and re-open the Q32 references in Blender."""
import hashlib
import json
from pathlib import Path
import sys

import bpy

mode, path = sys.argv[sys.argv.index("--")+1:]
root = Path(path)
source = root / "Author"
publish = root / "Publish" / "Proofs"
image_path = source / "assets" / "Grain 100%2F.png"


def load(project):
    bpy.ops.wm.open_mainfile(filepath=str(project), load_ui=False, use_scripts=False)


def capture(project):
    load(project)
    image = bpy.data.images[image_path.name]
    image.reload()
    rgba = list(image.pixels[:])
    assert image.has_data and list(image.size) == [4, 4] and len(rgba) == 64
    assert max(rgba[0:3]) > 0 and rgba[3] == 1
    rig = bpy.data.objects["LinkedRig"]
    assert rig.library and not rig.is_missing and rig.data.name == "ControlBones"
    assert Path(bpy.path.abspath(rig.library.filepath)).resolve() == source / "library.blend"
    assert Path(bpy.path.abspath(image.filepath)).resolve() == image_path
    return dict(paths=sorted(bpy.utils.blend_paths()), bones=len(rig.data.bones),
                pixelDigest=hashlib.sha256(json.dumps(rgba).encode()).hexdigest(),
                size=list(image.size), end=bpy.data.scenes["Alternate"].frame_end,
                frameCount=bpy.data.scenes["Stage"].frame_end,
                action=bpy.data.objects["Controller"].animation_data.action.name,
                script=hashlib.sha256(bpy.data.texts["inert.py"].as_string().encode()).hexdigest())


if mode == "author":
    load(source / "source.blend")
    image_path.parent.mkdir()
    image = bpy.data.images.new("Grain", width=4, height=4)
    image.pixels[:] = [v for i in range(16) for v in (i/15, (15-i)/15, 0.5, 1)]
    image.filepath_raw = str(image_path)
    image.file_format = "PNG"
    image.save()
    bpy.data.images.remove(image)
    image = bpy.data.images.load(str(image_path))
    image.use_fake_user = True
    image.filepath = "//assets/" + image_path.name
    for filename, compress in [("links.blend", False), ("links-zstd.blend", True)]:
        bpy.ops.wm.save_as_mainfile(filepath=str(source / filename), relative_remap=True, compress=compress)
    bpy.ops.wm.save_as_mainfile(filepath=str(publish / "oracle.blend"), copy=True,
                               relative_remap=True, compress=False)
    previous = bpy.context.scene.render.filepath
    bpy.context.scene.render.filepath = "//render/output_"
    bpy.ops.wm.save_as_mainfile(filepath=str(source / "unsupported.blend"), copy=True, compress=False)
    bpy.context.scene.render.filepath = previous
    image.pack()
    bpy.ops.wm.save_as_mainfile(filepath=str(source / "packed.blend"), copy=True, compress=False)
elif mode == "check":
    result = {name: capture(project) for name, project in [
        ("before", source / "links.blend"), ("blender", publish / "oracle.blend"),
        ("copy", publish / "copy.blend"), ("edited", publish / "edited.blend"),
        ("returned", source / "returned.blend")]}
    result.update(build=bpy.app.build_hash.decode(), version=bpy.app.version_string)
    (root / "reopened.json").write_text(json.dumps(result, sort_keys=True, indent=2))
else:
    raise ValueError(mode)

"""Independent RNA producer and TEXT_EDITOR control probe. Never run a document's text."""
import bpy
import json
from pathlib import Path

folder = Path.cwd()
area = next(area for area in bpy.context.screen.areas if area.type == "VIEW_3D")
area.type = "TEXT_EDITOR"
editor = area.spaces.active
sample = bpy.data.texts.new("Find.txt")
sample.write("hello\nMacPoly\nthere")
sample.cursor_set(0, character=0)
editor.text = sample
with bpy.context.temp_override(area=area, region=next(r for r in area.regions if r.type == "WINDOW")):
    editor.find_text = "MacPoly"
    editor.replace_text = "Harbor"
    if (bpy.ops.text.find() != {"FINISHED"} or bpy.ops.text.replace() != {"FINISHED"}
            or sample.as_string() != "hello\nHarbor\nthere" or bpy.ops.text.jump(line=3) != {"FINISHED"}
            or sample.current_line_index != 2):
        raise RuntimeError("Blender text editing correspondence failed")
editor.text = None
bpy.data.texts.remove(sample)
specimens = {
    "Readme.txt": "Café\n\nA 📐B\n" + "Long line " * 750,
    "Automation.py": "import bpy\nbpy.ops.mesh.primitive_cube_add(location=(1, 2, 3))\n",
    "Inert.py": "raise RuntimeError('A stored text must never run')\n",
    "Empty": "",
}
blocks = {}
for name, source in specimens.items():
    block = bpy.data.texts.new(name)
    block.write(source)
    block.use_module = name == "Inert.py"
    block.use_fake_user = True
    blocks[block.name] = block.as_string()
editor.text = bpy.data.texts["Automation.py"]
report = dict(version=bpy.app.version_string, build=bpy.app.build_hash.decode(),
              findReplaceAndJump=True, area=area.type, syntax=editor.show_syntax_highlight, numbers=editor.show_line_numbers,
              controls=sorted(name for name in dir(bpy.ops.text) if not name.startswith("_")),
              blocks=blocks)
for compressed in (False, True):
    name = "Packed.blend" if compressed else "Plain.blend"
    if bpy.ops.wm.save_as_mainfile(filepath=str(folder / name), compress=compressed) != {"FINISHED"}:
        raise RuntimeError("Could not save text fixture")
(folder / "reference.json").write_text(json.dumps(report, sort_keys=True, indent=2))

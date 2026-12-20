"""Probe the installed wm.otio_import using only the generated test timeline."""
import json
from pathlib import Path
import sys

import bpy

base = Path(sys.argv[-1]).resolve()
bpy.ops.wm.save_as_mainfile(filepath=str(base / "Host.blend"))
op = bpy.ops.wm.otio_import
has_option = "relative_path" in op.get_rna_type().properties
report = {"version": bpy.app.version_string, "build": bpy.app.build_hash.decode(),
          "relative_path_option": has_option, "runs": {}}
for name in ("portable", "local"):
    path = str(base / f"{name}.otio")
    previous = {s.name for s in bpy.data.scenes}
    if has_option and name == "portable":
        try:
            result = op(filepath=path)
            report["default"] = sorted(result)
        except RuntimeError as error:
            report["default"] = str(error)
    if previous == {s.name for s in bpy.data.scenes}:
        args = {"relative_path": False} if has_option else {}
        assert op(filepath=path, **args) == {"FINISHED"}
    scene, = [s for s in bpy.data.scenes if s.name not in previous]
    rows = []
    for strip in scene.sequence_editor.strips:
        source = strip.sound.filepath if strip.type == "SOUND" else strip.filepath
        actual = Path(bpy.path.abspath(source))
        path_ok = actual.is_file() and actual.resolve().parent == base / "Media"
        rows.append({"name": strip.name, "type": strip.type, "channel": strip.channel,
                     "start": strip.left_handle - scene.frame_start,
                     "duration": strip.duration, "source_in": strip.left_handle_offset,
                     "media": source, "resolved": path_ok})
    report["runs"][name] = {"timecode_start": scene.frame_start,
                            "rate": scene.render.fps / scene.render.fps_base, "strips": rows}
    if name == "local":
        with bpy.context.temp_override(sequencer_scene=scene):
            assert bpy.ops.wm.otio_export(filepath=str(base / "blender.otio")) == {"FINISHED"}

(base / "report.json").write_text(json.dumps(report, indent=2) + "\n")
expected = [("A", "MOVIE", 1, 2, 7, 5), ("B", "MOVIE", 1, 9, 12, 12),
            ("Music", "SOUND", 2, 3, 18, 1)]
for result in report["runs"].values():
    assert result["timecode_start"] == 48 and abs(result["rate"] - 24000/1001) < 0.000002
    actual = [(s["name"], s["type"], s["channel"], s["start"], s["duration"], s["source_in"])
              for s in result["strips"]]
    assert actual == expected, actual
assert all(r["resolved"] for r in report["runs"]["local"]["strips"])
if report["build"] in ("6dba84d904e6", "02f0899d78e3"):
    assert has_option == (report["build"] == "02f0899d78e3")
    assert not any(r["resolved"] for r in report["runs"]["portable"]["strips"])
    if has_option:
        assert "//portable.otio" in report["default"]

"""Check one disposable cube through AppKit, stdio MCP and a Python tool binding."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

from keyboard import ROOT, build_probe
from motion import mcp


def check(derived, work):
    cli = derived / "Build/Products/Debug/macpoly"
    exe = build_probe(derived, work, Path(__file__).with_suffix(".swift"))
    env = dict(os.environ, MACPOLY_ISOLATED_DEFAULTS="1", MACPOLY_RECOVERY_DIR=str(work / "recovery"))
    subprocess.run([exe, work], env=env, check=True, timeout=45)
    project = work / "Study.macpoly"

    def source():
        return {p.relative_to(project): hashlib.sha256(p.read_bytes()).digest()
                for p in project.rglob("*") if p.is_file()}

    original = source()
    assert original
    target = work / "mcp.blend"
    settings = {"outputPath": str(target)}
    refused, = mcp(cli, project, [("export_blend", settings)], expect_error=True)
    assert refused["isError"] and not target.exists(), refused
    alias = work / "linked-project"
    alias.symlink_to(project, target_is_directory=True)
    for folder in (project, alias):
        inside = folder / "inside.blend"
        refused, = mcp(cli, project, [("export_blend", {"outputPath": str(inside), "acceptLosses": True})],
                       expect_error=True)
        assert refused["isError"] and not inside.exists() and source() == original, refused
    review, saved = mcp(cli, project, [("export_blend", {}), ("export_blend", dict(settings, acceptLosses=True))])
    assert review["meshes"] == 1 and review["polygons"] == 6 and review["losses"] and not review["blocked"]
    assert saved.pop("outputPath") == str(target) and review == saved
    script = work / "copy.py"
    output = work / "python.blend"
    for preview, approve in [(False, False), (True, True), (False, True)]:
        script.write_text(f'''import macpoly
with macpoly.script("Blender copy", needs=["tools.run"]) as scene:
    report = scene.tools.export_blend().result
    assert report == {review!r}
    scene.tools.export_blend(output_path="python.blend", accept_losses={approve})
''')
        mode = ["--preview"] if preview else ["--output", work / "copy.macpoly"]
        run = subprocess.run([cli, "script", "run", script, "--project", project, *mode,
                              "--libraries", ROOT / "Scripts", "--allow", "tools.run", "--files", work, "--json"],
                             timeout=90, capture_output=True, text=True)
        allowed = approve and not preview
        assert (run.returncode == 0) == allowed and output.exists() == allowed, (run.stdout, run.stderr)
        if preview:
            assert "preview cannot export" in run.stdout + run.stderr, (run.stdout, run.stderr)
        if not approve:
            assert "Blender supplies workspace" in run.stdout + run.stderr, (run.stdout, run.stderr)
    native = (work / "native.blend").read_bytes()
    assert native.startswith(b"BLENDER") and native == target.read_bytes() == output.read_bytes()
    assert source() == original
    print(json.dumps(dict(surfaces=["AppKit controller", "stdio MCP", "Python"], bytes=len(native),
                          polygons=review["polygons"], refusals=6, sourceUnchanged=True)))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir=ROOT / ".build", prefix="blend-surfaces-") as folder:
        check(Path(os.getenv("MACPOLY_DERIVED_DATA", ROOT / ".build/DerivedData")).resolve(), Path(folder))

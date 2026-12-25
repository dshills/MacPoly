"""saveopen.py macpoly  Saves a project, opens it in a new helper and compares the finished shape."""
import sys, tempfile, pathlib, json
sys.path.insert(0, "/Volumes/T9/MacPoly/.claude/worktrees/pick-by-meaning/Scripts/first_try")
import first_try, measure, references
with tempfile.TemporaryDirectory() as f:
    f = pathlib.Path(f)
    with first_try.Helper(sys.argv[1]) as h:
        h.call("build_steps", label="Build", steps=references.chair())
        h.call("scene_save", path=str(f / "a.macpoly")); h.call("export_glb", outputPath=str(f / "a.glb"), allowLoss=["all"])
    with first_try.Helper(sys.argv[1]) as h:
        h.call("scene_open", path=str(f / "a.macpoly")); h.call("export_glb", outputPath=str(f / "b.glb"), allowLoss=["all"])
    a, b = (measure.Asset(f / n) for n in ("a.glb", "b.glb"))
    same = (a.triangles, a.size, sorted(a.nodes), [m.get("name") for m in a.materials]) == (b.triangles, b.size, sorted(b.nodes), [m.get("name") for m in b.materials])
    print("save and open:", "the same" if same else "DIFFERENT", a.triangles, "triangles")
    sys.exit(not same)

"""Q29 explicit project creation, library controls and relocation. Use a fresh scratch directory."""
import argparse
import json
import os
from pathlib import Path
import platform
import subprocess
import sys


def blender_probe():
    import bpy
    work = Path.cwd()
    root = work / "Origin"
    area = next(area for area in bpy.context.screen.areas if area.type == "VIEW_3D")

    def check(result):
        if result != {"FINISHED"}:
            raise RuntimeError(f"Unexpected operator result {result}")

    def describe(library):
        return dict(name=library.name, folder=library.path, enabled=library.enabled,
                    method=library.import_method, relative=library.use_relative_path)

    check(bpy.ops.project.new(directory=str(root), name="Harbor"))
    area.type = "PROJECT"
    editor = area.type
    section = area.spaces.active.active_section
    try:
        area.spaces.active.active_section = "ASSETS"
        assets = area.spaces.active.active_section
    except TypeError:
        assets = "not selectable"
    (root / "Assets").mkdir()
    check(bpy.ops.project.asset_library_add(name="Rigs", directory=str(root / "Assets"), type="LOCAL"))
    library = bpy.data.project.asset_libraries[0]
    methods = sorted(item.identifier for item in library.bl_rna.properties["import_method"].enum_items)
    defaults = describe(library)
    library.enabled = False
    library.use_relative_path = False
    library.import_method = "LINK"
    edited = describe(library)
    check(bpy.ops.project.config_save())
    check(bpy.ops.project.close(skip_save_check=True))
    moved = root.rename(work / "Relocated")
    check(bpy.ops.project.open(directory=str(moved)))
    project = bpy.data.project
    if Path(project.root_path).resolve() != moved.resolve():
        raise RuntimeError("Project retained its former root")
    result = dict(name=project.name, root=moved.name, defaults=defaults, edited=edited,
                  reopened=describe(project.asset_libraries[0]), methods=methods,
                  editor=editor, activeSection=section, assetsSection=assets,
                  registeredPanels=sorted(key for key in dir(bpy.types) if key.startswith("PROJECT_PT_")),
                  version=bpy.app.version_string, build=bpy.app.build_hash.decode())
    check(bpy.ops.project.close(skip_save_check=True))
    (work / "blender.json").write_text(json.dumps(result, indent=2))


def compare():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--products", type=Path, required=True)
    parser.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    script = Path(__file__).resolve()
    root = args.repo.resolve()
    work = args.output.resolve()
    products = args.products.resolve()
    blender = work / "blender"
    native = work / "native"
    work.mkdir(parents=True, exist_ok=False)
    native.mkdir()
    blender.mkdir()
    subprocess.run(["xcrun", "swiftc", "-j", "1", "-parse-as-library", "-swift-version", "6",
                    "-target", f"{platform.machine()}-apple-macos15.0", "-module-cache-path", work / "cache",
                    "-I", products, "-I", root / "Sources/PolyGeometry/include", "-L", products,
                    "-lPolyStorage", "-lPolyCore", "-lPolyGeometry", "-lc++", "-lz",
                    script.with_suffix(".swift"), "-o", work / "probe"], check=True, timeout=120)
    subprocess.run([work / "probe"], check=True, cwd=native, timeout=90)
    env = os.environ.copy()
    for suffix in ("CONFIG", "SCRIPTS", "DATAFILES"):
        path = blender / suffix.lower()
        path.mkdir()
        env[f"BLENDER_USER_{suffix}"] = str(path)
    subprocess.run([args.blender.resolve(), "-b", "--factory-startup", "--disable-autoexec", "-t", "1",
                    "--python-exit-code", "1", "--python", script, "--", "probe-project"],
                   env=env, cwd=blender, check=True, timeout=90)
    mac = json.loads((native / "native.json").read_text())
    ref = json.loads((blender / "blender.json").read_text())
    expected = dict(name="Rigs", folder="{project_root}/Assets", enabled=True, relative=True, method="PACK")
    edited = dict(expected, enabled=False, relative=False, method="LINK")
    for side in (mac, ref):
        if side["defaults"] != expected or side["edited"] != edited or side["root"] != "Relocated" or side["name"] != "Harbor":
            raise RuntimeError(f"Controls or root mismatch {side}")
        for key in ("name", "method", "folder"):
            if side["reopened"][key] != edited[key]:
                raise RuntimeError(f"Reopened library changed {key}")
    if ref["editor"] != "PROJECT" or mac["reopened"] != edited or mac["resolvedLinkAfterEnabling"] != "Assets/Rig.macpoly":
        raise RuntimeError("Editor registration or native relocation failed")
    delta = [key for key in edited if ref["reopened"][key] != mac["reopened"][key]]
    result = dict(blender=ref, macpoly=mac, reopenedDifferences=delta,
                  missingImportMethods=sorted(set(ref["methods"]) - set(mac["methods"])))
    (work / "comparison.json").write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")
    print(work / "comparison.json")


if __name__ == "__main__":
    if "bpy" in sys.modules and sys.argv[-1] == "probe-project":
        blender_probe()
    else:
        compare()

#!/usr/bin/env python3
"""CPU-only Blender 5.3 edit and evaluated mesh comparison for live Solidify."""
import argparse
from collections import Counter
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

CASES = ("rim", "open", "pair", "pair-open", "disabled")
UNSUPPORTED = ("mixed", "animated", "weighted", "even", "complex", "cage", "flip", "rim-only",
               "clamp", "crease", "material", "mixed-visibility", "fold", "skew", "far", "tiny", "negative", "zero")


def blender(root):
    import bpy

    assert bpy.app.version[:2] == (5, 3), bpy.app.version
    prefs = bpy.context.preferences.filepaths
    prefs.file_preview_type = "NONE"
    prefs.save_version = 0

    def load(path):
        bpy.ops.wm.open_mainfile(filepath=str(path), load_ui=False, use_scripts=False)
        obj = bpy.data.objects["Panel"]
        assert len(obj.modifiers) == 1
        return obj, obj.modifiers["Shell"]

    def describe(mesh):
        uv = mesh.uv_layers.active
        faces = []
        for face in mesh.polygons:
            faces.append(dict(ids=list(face.vertices), normal=list(face.normal), smooth=face.use_smooth,
                              slot=face.material_index, uv=[list(uv.data[i].uv) for i in face.loop_indices],
                              normals=[list(mesh.corner_normals[i].vector) for i in face.loop_indices]))
        return dict(vertices=[list(v.co) for v in mesh.vertices], edges=[list(e.vertices) for e in mesh.edges],
                    faces=faces, layers=list(mesh.uv_layers.keys()))

    for tag in CASES:
        for edited in (False, True):
            path = root / (tag + ("-edited.blend" if edited else ".blend"))
            obj, mod = load(path)
            assert mod.type == "SOLIDIFY" and mod.solidify_mode == "EXTRUDE"
            assert mod.show_render == mod.show_viewport == (tag != "disabled")
            assert mod.show_in_editmode and not mod.show_on_cage
            assert mod.offset == -1 and mod.use_rim == (not tag.endswith("open"))
            assert math.isclose(mod.thickness, 0.025 if edited else 0.01, abs_tol=1e-9)
            graph = bpy.context.evaluated_depsgraph_get()
            result = dict(base=describe(obj.data), evaluated=describe(obj.evaluated_get(graph).data))
            Path(str(path) + ".blender.json").write_text(json.dumps(result))
            if not edited:
                mod.thickness = 0.025
                bpy.ops.wm.save_as_mainfile(filepath=str(root / (tag + "-edited.blend")), compress=False)

    for case in UNSUPPORTED:
        obj, mod = load(root / "pair.blend")
        settings = {"even": ("use_even_offset", True), "complex": ("solidify_mode", "NON_MANIFOLD"),
                    "cage": ("show_on_cage", True), "flip": ("use_flip_normals", True),
                    "rim-only": ("use_rim_only", True), "clamp": ("thickness_clamp", 0.2),
                    "crease": ("edge_crease_inner", 0.25), "material": ("material_offset", 1),
                    "mixed-visibility": ("show_render", False), "tiny": ("thickness", 1e-8),
                    "negative": ("thickness", -0.025), "zero": ("thickness", 0)}
        if case in settings:
            setattr(mod, *settings[case])
        elif case == "mixed":
            obj.modifiers.new("More", "SUBSURF")
        elif case == "animated":
            mod.keyframe_insert(data_path="thickness", frame=1)
            mod.thickness = 0.025
            mod.keyframe_insert(data_path="thickness", frame=5)
        elif case == "weighted":
            group = obj.vertex_groups.new(name="Mask")
            group.add([0, 1], 0.5, "REPLACE")
            mod.vertex_group = group.name
        elif case == "fold":
            for index in (4, 5):
                obj.data.vertices[index].co.z = 1
        elif case == "skew":
            obj.data.vertices[5].co.x = 1.5
        elif case == "far":
            for vertex in obj.data.vertices:
                vertex.co.z = 1e6
        else:
            raise ValueError(case)
        bpy.ops.wm.save_as_mainfile(filepath=str(root / f"unsupported-{case}.blend"), compress=False)
    (root / "version.txt").write_text(bpy.app.version_string)
    print("SOLIDIFY OK", bpy.app.version_string)


def compare(ref, native):
    vertices = ref["vertices"]
    mapping = [min(range(len(vertices)), key=lambda i: math.dist(p, vertices[i])) for p in native["vertices"]]
    assert sorted(mapping) == list(range(len(vertices)))
    distance = max(math.dist(p, vertices[i]) for p, i in zip(native["vertices"], mapping))
    assert distance <= 1e-6 and ref["layers"] == native["layers"]
    identity = list(range(len(vertices)))

    def edges(mesh, ids):
        return Counter(tuple(sorted((ids[a], ids[b]))) for a, b in mesh["edges"])

    def faces(mesh, ids):
        # Cyclic shifts are harmless. Reversal changes the winding.
        result = {}
        for face in mesh["faces"]:
            cycle = [ids[i] for i in face["ids"]]
            start = cycle.index(min(cycle))
            key = tuple(cycle[start:] + cycle[:start])
            assert key not in result and len(set(key)) == len(key)
            result[key] = dict(face, **{k: face[k][start:] + face[k][:start] for k in ("uv", "normals")})
        return result

    assert edges(ref, identity) == edges(native, mapping)
    a, b = faces(ref, identity), faces(native, mapping)
    assert a.keys() == b.keys()
    uv = normal = 0
    for key, face in a.items():
        peer = b[key]
        assert face["smooth"] == peer["smooth"] and face["slot"] == peer["slot"]
        normal = max(normal, math.dist(face["normal"], peer["normal"]))
        for i in range(len(key)):
            uv = max(uv, math.dist(face["uv"][i], peer["uv"][i]))
            normal = max(normal, math.dist(face["normals"][i], peer["normals"][i]))
    assert uv <= 1e-6 and normal <= 1e-5, (uv, normal)
    return dict(vertices=len(vertices), edges=len(ref["edges"]), faces=len(a),
                maxPosition=distance, maxUV=uv, maxNormal=normal)


def main():
    scripts = Path(__file__).resolve().parent
    repo = scripts.parents[1]
    parser = argparse.ArgumentParser()
    parser.add_argument("--products", type=Path, default=repo / ".build/DerivedData/Build/Products/Debug")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    products = args.products.resolve()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="solidify-", dir=args.output.parent) as temp:
        root = Path(temp).resolve()
        author = root / "author"
        subprocess.run(["xcrun", "swiftc", "-j2", "-parse-as-library", "-target", "arm64-apple-macos15.0",
                        "-swift-version", "6", "-module-cache-path", root / "cache", "-I", products,
                        "-I", repo / "Sources/PolyGeometry/include", "-L", products, "-lPolyExchange", "-lPolyStorage",
                        "-lPolyEvaluation", "-lPolyCore", "-lPolyGeometry", "-lc++", "-lz",
                        scripts / "blend_solidify.swift", "-o", author], check=True)
        subprocess.run([author, root, "author"], check=True)
        originals = {p: hashlib.sha256(p.read_bytes()).digest() for p in root.glob("*.blend")}
        env = dict(os.environ, HOME=str(root), BLENDER_USER_RESOURCES=str(root / "resources"),
                   BLENDER_USER_CONFIG=str(root / "config"), BLENDER_USER_CACHE=str(root / "cache"),
                   OMP_NUM_THREADS="1", OPENBLAS_NUM_THREADS="1")
        run = subprocess.run([args.blender, "--background", "--factory-startup", "--disable-autoexec", "--offline-mode",
                              "--threads", "1", "--python-exit-code", "1", "--python", Path(__file__).resolve(),
                              "--", root], env=env, text=True, capture_output=True, timeout=180)
        if run.returncode or "SOLIDIFY OK" not in run.stdout:
            raise RuntimeError((run.stdout + run.stderr)[-2000:])
        assert len(list(root.glob("unsupported-*.blend"))) == len(UNSUPPORTED)
        subprocess.run([author, root, "verify"], check=True)
        results = {}
        for tag in CASES:
            for suffix in (".blend", "-edited.blend"):
                name = tag + suffix
                ref, native = [json.loads((root / f"{name}.{kind}.json").read_text()) for kind in ("blender", "native")]
                results[name] = {k: compare(ref[k], native[k]) for k in ("base", "evaluated")}
            compare(json.loads((root / f"{tag}.blend.native.json").read_text())["base"],
                    json.loads((root / f"{tag}-edited.blend.native.json").read_text())["base"])
        assert all(hashlib.sha256(p.read_bytes()).digest() == digest for p, digest in originals.items())
        report = dict(blender=(root / "version.txt").read_text(), originalThickness=0.01, editedThickness=0.025,
                      results=results, refused=UNSUPPORTED)
        args.output.write_text(json.dumps(report, indent=2) + "\n")
        print(f"Blender {report['blender']}, {len(results)} comparisons, {len(UNSUPPORTED)} refusal controls passed")


if __name__ == "__main__":
    if "--" in sys.argv:
        blender(Path(sys.argv[-1]))
    else:
        main()

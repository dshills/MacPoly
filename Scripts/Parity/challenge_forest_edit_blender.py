"""Relink tint variants, edit a single mesh, and verify in a fresh Blender process."""
import json
import math
from pathlib import Path
import sys

import bpy

mode, source, out = sys.argv[-3:]
source, out = Path(source), Path(out)
original = source / "Autumn-growth.blend"
project = out / "Autumn-crowns.blend"
final = json.loads((source / "final.json").read_text())
samples = json.loads((source / "samples.json").read_text())
timing = json.loads((source / "births.json").read_text())


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def load(path):
    require(bpy.ops.wm.open_mainfile(filepath=str(path), load_ui=False, use_scripts=False) == {"FINISHED"},
            "Open failed")
    scene = bpy.context.scene
    require((scene.frame_start, scene.frame_end, scene.render.fps, scene.render.fps_base,
             scene.camera.name) == (0, 10, 24, 1, "From the lake"), "Wrong timeline or camera")
    scene.frame_set(10)
    trees = {}
    for obj in scene.objects:
        if obj.name.startswith("Placement_") or "macpolyStableID" in obj:
            key = obj["macpolyStableID"]
            require(key not in trees and obj.name == "Placement_" + key and obj.type == "MESH" and
                    obj.parent.name == "Autumn Island" and not obj.modifiers, f"Invalid placement {key}")
            trees[key] = obj
    require(trees.keys() == final.keys(), "Tree inventory changed")
    require({k for k, obj in trees.items() if obj.animation_data} == timing["arrivals"].keys(),
            "Animated trees changed")
    return trees


def geometry(mesh):
    return ([tuple(v.co) for v in mesh.vertices],
            [(p.material_index, tuple(p.vertices), p.use_smooth) for p in mesh.polygons])


def colors(trees, link):
    variants, worst = {}, 0
    for key, obj in trees.items():
        tint = tuple(final[key]["tint"])
        pair = tuple(slot.material.name for slot in obj.material_slots)
        require(len(pair) == 2, "Wrong material count")
        for slot, factor in zip(obj.material_slots, [(0.93, 0.92, 0.93, 1), (0.4, 0.14, 0.05, 1)]):
            bsdf, = [n for n in slot.material.node_tree.nodes if n.type == "BSDF_PRINCIPLED"]
            color = bsdf.inputs["Base Color"]
            error = math.dist(color.default_value, [a*b for a, b in zip(tint, factor)])
            require(slot.link == link and not color.is_linked and error < 1e-5, f"Wrong tint {key}")
            worst = max(worst, error)
        require(variants.setdefault(tint, pair) == pair, "Lost material sharing")
    require(len(variants) == len(set(variants.values())) == 633, "Collapsed material variants")
    return variants, worst


def dimensions(points, ids):
    return (min(points[i][2] for i in ids), max(points[i][2] for i in ids),
            max(math.hypot(*points[i][:2]) for i in ids))


def source_shape(trees):
    meshes = {obj.data for obj in trees.values()}
    require(len(meshes) == 633 and sum(m.users for m in meshes) == len(trees), "Unexpected mesh users")
    shape = geometry(next(iter(meshes)))
    require(all(geometry(m) == shape for m in meshes), "Different geometry, cannot link")
    points, faces = shape
    require(len(faces) == 52 and sum(slot == 0 for slot, _, _ in faces) == 24 and
            all(slot in (0, 1) and len(ids) == 3 for slot, ids, _ in faces), "Tree topology")
    crown, bark = [{i for slot, ids, _ in faces if slot == role for i in ids} for role in (0, 1)]
    require(not crown & bark and crown | bark == set(range(len(points))), "Invalid crown partition")
    require(math.dist(dimensions(points, crown), (0.4, 2.16, 0.62)) < 1e-5 and
            math.dist(dimensions(points, bark), (0, 0.5, 0.07)) < 1e-5, "Wrong prototype")
    return points, faces, crown


def edit(trees, crown):
    mesh = trees[min(trees)].data
    for obj in trees.values():
        pair = [slot.material for slot in obj.material_slots]
        obj.data = mesh
        for slot, material in zip(obj.material_slots, pair):
            slot.link = "OBJECT"
            slot.material = material
    # Uniform scale about the bottom of the foliage preserves its normals and bark contact.
    for i in crown:
        v = mesh.vertices[i]
        v.co.z -= 0.4
        v.co *= 1.25
        v.co.z += 0.4
    mesh.update()
    bpy.context.scene.frame_set(0)
    require(bpy.ops.wm.save_as_mainfile(filepath=str(project), compress=True) == {"FINISHED"}, "Save failed")


def shared_mesh(trees):
    meshes = {obj.data for obj in trees.values()}
    require(len(meshes) == 1, "Detached tree")
    mesh, = meshes
    require(mesh.users == len(trees), "Extra mesh user")
    return mesh


def growth(trees):
    worst = 0
    for row in samples + samples[::-1]:
        tick = row["tick"]
        frame, sub = divmod(tick, timing["ticksPerFrame"])
        bpy.context.scene.frame_set(frame, subframe=sub / timing["ticksPerFrame"])
        expected = set(row["ids"])
        require({k for k, o in trees.items() if o.visible_get()} == expected and
                {k for k, o in trees.items() if not o.hide_render} == expected, f"Visibility at {tick}")
        for key in expected:
            m = trees[key].matrix_world
            values = [v for c in (m.col[0], m.col[2], -m.col[1], m.col[3]) for v in (c.x, c.z, -c.y, c.w)]
            error = math.dist(final[key]["matrix"], values)
            require(error < 1e-5, f"Moved {key} at {tick}")
            worst = max(worst, error)
    return worst


def check(before, faces, crown, variants):
    trees = load(project)
    mesh = shared_mesh(trees)
    actual, color_error = colors(trees, "OBJECT")
    require(actual == variants, "Material pairs reassigned")
    after, topology = geometry(mesh)
    require(faces == topology and len(before) == len(after), "Topology changed")
    worst = 0
    for i, (x, y, z) in enumerate(before):
        target = (x + x/4, y + y/4, z + (z-0.4)/4) if i in crown else (x, y, z)
        error = math.dist(target, after[i])
        require(error < 1e-5 if i in crown else error == 0, f"Wrong vertex {i}")
        worst = max(worst, error)
    base, top, radius = dimensions(after, crown)
    require(math.dist((base, top, radius), (0.4, 2.6, 0.775)) < 1e-5, "Wrong crown size")
    matrix_error = growth(trees)

    # Probe a second edit after reopening. Check the evaluated geometry, including late arrivals.
    bpy.context.scene.frame_set(10)
    tip = max(crown, key=lambda i: after[i][2])
    mesh.vertices[tip].co.z += 0.125
    mesh.update()
    graph = bpy.context.evaluated_depsgraph_get()
    graph.update()
    propagated = sum(abs(obj.evaluated_get(graph).data.vertices[tip].co.z - 2.725) < 1e-5
                     for obj in trees.values())
    require(propagated == len(trees), "Edit missed an evaluated tree")

    # These probes stay in memory. A duplicate looks identical until the next shape edit.
    obj = trees[min(timing["arrivals"])]
    obj.data = mesh.copy()
    try:
        shared_mesh(trees)
    except ValueError as exc:
        require(str(exc) == "Detached tree", str(exc))
    else:
        raise ValueError("Detached newcomer missed")
    obj.data = mesh
    obj.material_slots[0].material = obj.material_slots[1].material
    try:
        colors(trees, "OBJECT")
    except ValueError as exc:
        require(str(exc).startswith("Wrong tint "), str(exc))
    else:
        raise ValueError("Wrong crown material missed")
    report = dict(version=bpy.app.version_string, placements=len(trees), sourceMeshes=633, editedMeshes=1,
                  variants=len(actual), crownBase=base, crownTop=top, crownRadius=radius,
                  maxVertexError=worst, maxColorError=color_error, maxMatrixError=matrix_error,
                  seeks=2*len(samples), propagated=propagated, detachedRejected=True, tintSwapRejected=True)
    (out / "verified.json").write_text(json.dumps(report, allow_nan=False))


source_trees = load(original)
reference, topology, leaves = source_shape(source_trees)
source_variants, _ = colors(source_trees, "DATA")
if mode == "edit":
    edit(source_trees, leaves)
elif mode == "check":
    check(reference, topology, leaves, source_variants)
else:
    raise ValueError(mode)

"""Run inside a factory-empty Blender, passing the evidence directory after --."""
import json
import math
from pathlib import Path
import sys
import time

import bpy
from mathutils import Matrix, Vector
from mathutils.kdtree import KDTree


def require(ok, message):
    if not ok:
        raise ValueError(message)


def native(v):
    return (v.x, v.z, -v.y)


def return_glb(path):
    require(not path.exists(), "Use a fresh evidence folder")
    require("FINISHED" in bpy.ops.export_scene.gltf(
        filepath=str(path), export_format="GLB", export_frame_range=False,
        export_animation_mode="ACTIONS", export_optimize_animation_size=False), "Return GLB export")


def edit_wave(root, scene, rig, wave):
    """Add a world-space wrist turn to nine existing pose keys in the Wave action."""
    require(rig.animation_data.action.name == "Mira Wave", "Unexpected active action")
    hand = rig.pose.bones["Hand.R"]
    require(hand.rotation_mode == "QUATERNION", "Wrist rotation mode")
    return_glb(root / "Control.glb")
    frames = {s["frame"]: s for s in wave["samples"]}
    for frame in range(36, 45):
        scene.frame_set(frame)
        turn = math.radians(20 - 4 * abs(frame - 40))
        world = rig.matrix_world @ hand.matrix
        pivot = world.translation
        rotated = Matrix.Translation(pivot) @ Matrix.Rotation(turn, 4, "Z") @ Matrix.Translation(-pivot)
        hand.matrix = rig.matrix_world.inverted() @ rotated @ world
        require(hand.keyframe_insert(data_path="rotation_quaternion", frame=frame), "Wrist key insertion")
    scene.frame_set(40)
    tip = native(rig.matrix_world @ rig.pose.bones["Fingertips.R"].head)
    require(math.dist(tip, frames[40]["heads"]["Fingertips.R"]) > 0.001, "No visible wrist edit")
    return_glb(root / "Edited.glb")


def main(root):
    n = json.loads((root / "native.json").read_text())
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 30
    start = time.perf_counter()
    require("FINISHED" in bpy.ops.import_scene.gltf(filepath=str(root / "Mira.glb")), "Import failed")
    imported = time.perf_counter()
    saved = root / "Mira.blend"
    require(not saved.exists(), "Use a fresh evidence folder")
    require("FINISHED" in bpy.ops.wm.save_as_mainfile(filepath=str(saved)), "Saving Blender scene")
    bpy.ops.wm.read_factory_settings(use_empty=True)
    require("FINISHED" in bpy.ops.wm.open_mainfile(filepath=str(saved), use_scripts=False), "Reopening Blender scene")
    reopened = time.perf_counter()
    scene = bpy.context.scene
    rig, = [o for o in scene.objects if o.type == "ARMATURE"]
    meshes = {o.data.name: o for o in scene.objects if o.type == "MESH" and o.find_armature() == rig}
    require(sorted(meshes) == n["skins"] == ["Mira", "Mira Hair", "Mira Pleated Skirt"], "Skin set")
    require(len(rig.pose.bones) == 57 and len(bpy.data.actions) == 2, "Rig or clip count")
    require({a.name for a in bpy.data.actions} == {"Mira Idle", "Mira Wave"}, "Unexpected action")
    trees, weights, colors = {}, {}, {}
    for name, mesh in meshes.items():
        vertices = mesh.data.vertices
        require(len(vertices) > 0, name)
        tree = KDTree(len(vertices))
        worst = 0
        for vertex in vertices:
            total = sum(g.weight for g in vertex.groups if mesh.vertex_groups[g.group].name in rig.pose.bones)
            require(math.isfinite(total), "Invalid skin")
            worst = max(worst, abs(total - 1))
            tree.insert(native(mesh.matrix_world @ vertex.co), vertex.index)
        tree.balance()
        trees[name] = tree
        weights[name] = worst
        require(worst < 1e-5, f"Bad weights on {name} {worst}")
        for slot in {p.material_index for p in mesh.data.polygons}:
            m = mesh.data.materials[slot]
            shader, = [x for x in m.node_tree.nodes if x.type == "BSDF_PRINCIPLED"]
            value = shader.inputs["Base Color"]
            if value.is_linked:
                mix = value.links[0].from_node
                if mix.type == "ATTRIBUTE":  # a white factor is an identity multiplication
                    colors[m.name] = math.dist((1, 1, 1), n["materials"][m.name][:3])
                    continue
                require(mix.type == "MIX" and mix.blend_type == "MULTIPLY" and
                        mix.data_type == "RGBA" and mix.inputs[0].default_value == 1, m.name)
                value, = [x for x in mix.inputs if x.name == "B" and x.type == "RGBA"]
                require(not value.is_linked, m.name)
            colors[m.name] = math.dist(value.default_value[:3], n["materials"][m.name][:3])
    require("Mira Drawn Hair" in meshes["Mira Hair"].data.materials and
            "Mira Pleated Skirt" in meshes["Mira Pleated Skirt"].data.materials, "Costume materials")
    require(len(colors) == len(n["materials"]) == 24 and max(colors.values()) < 1e-5, colors)
    results = []
    # Blender gives each action one slot per animated ID, including the mesh shape keys.
    targets = [o for o in scene.objects if o.animation_data and o.animation_data.action]
    targets += [key for key in bpy.data.shape_keys if key.animation_data and key.animation_data.action]
    slots = [(o.animation_data, o.animation_data.action_slot.identifier) for o in targets]
    for motion in n["motions"]:
        action = bpy.data.actions[motion["name"]]
        samples = motion["samples"]
        require(motion["fps"] == scene.render.fps and tuple(action.frame_range) ==
                (samples[0]["frame"], samples[-1]["frame"]), "Action timing")
        for animation, slot in slots:
            animation.action = action
            animation.action_slot = next(s for s in action.slots if s.identifier == slot)
        worst, count, displacement = 0, 0, 0
        errors = {"Mira Hair": [], "Mira Pleated Skirt": []}
        require(len(samples) == (73 if action.name == "Mira Idle" else 81), "Clip length")
        for sample in samples:
            scene.frame_set(sample["frame"])
            require(set(sample["heads"]) == set(rig.pose.bones.keys()), "Joint names")
            for bone in rig.pose.bones:
                head = native(rig.matrix_world @ bone.head)
                error = math.dist(head, sample["heads"][bone.name])
                require(math.isfinite(error), bone.name)
                worst = max(worst, error)
                count += 1
                displacement = max(displacement, math.dist(head, samples[0]["heads"][bone.name]))
            for name, points in sample["skin"].items():
                posed = meshes[name].evaluated_get(bpy.context.evaluated_depsgraph_get())
                for point in points:
                    matches = trees[name].find_range(Vector(point["rest"]), 1e-5)
                    require(matches, f"Unmatched point on {name}")
                    for _, index, _ in matches:
                        actual = native(posed.matrix_world @ posed.data.vertices[index].co)
                        error = math.dist(actual, point["posed"])
                        require(math.isfinite(error), name)
                        errors[name].append(error)
        metrics = dict(action=action.name, frames=len(samples), heads=count, maxHeadMM=worst*1000,
                       movementM=displacement, surfaceSamples={k: len(v) for k, v in errors.items()},
                       maxSurfaceMM={k: max(v)*1000 for k, v in errors.items()})
        print(metrics, flush=True)
        results.append(metrics)
    report = dict(blender=bpy.app.version_string, importSeconds=imported-start, actions=results,
                  maxWeightError=weights, colorsChecked=len(colors), maxColorError=max(colors.values()),
                  saveReopenSeconds=reopened-imported, evaluationSeconds=time.perf_counter()-reopened, losses=n["losses"], nativeSeconds=n["seconds"])
    (root / "consumer.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    for r in results:
        require(r["movementM"] > 0.001 and r["maxHeadMM"] <= 0.1, r)
        require(all(x >= 192 for x in r["surfaceSamples"].values()), r)
        require(max(r["maxSurfaceMM"].values()) <= 0.1, r)

    edit_wave(root, scene, rig, n["motions"][-1])


main(Path(sys.argv[sys.argv.index("--") + 1]).resolve())

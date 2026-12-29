"""Measure Mira's planted soles before and after a Blender wrist edit. Run inside Blender."""
import hashlib
import json
from pathlib import Path
import sys

import bpy
from mathutils import Vector
import numpy as np


LIMIT_MM = 0.1
ACTIONS = {"Mira Idle": 72, "Mira Wave": 80}
FILES = ("Mira", "Control", "Edited")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def position(mesh, indices):
    coords = np.empty(3 * len(mesh.data.vertices), dtype=np.float32)
    mesh.data.vertices.foreach_get("co", coords)
    matrix = np.array(mesh.matrix_world, dtype=np.float64)
    points = coords.reshape(-1, 3)[indices] @ matrix[:3, :3].T + matrix[:3, 3]
    require(np.isfinite(points).all(), "Nonfinite shoe surface")
    return points * 1000


def load(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 30
    require("FINISHED" in bpy.ops.import_scene.gltf(filepath=str(path)), path)
    rig, = [o for o in scene.objects if o.type == "ARMATURE"]
    body, = [o for o in scene.objects if o.type == "MESH" and o.data.name == "Mira"]
    require(body.find_armature() == rig, "Detached body")
    material = body.data.materials.find("Mira Shoes")
    require(material >= 0, "Missing shoe material")
    indices = sorted({i for p in body.data.polygons if p.material_index == material for i in p.vertices})
    require(indices and {a.name for a in bpy.data.actions} == set(ACTIONS), "Missing shoes or action")
    targets = [o for o in [*scene.objects, *bpy.data.shape_keys] if o.animation_data and o.animation_data.action]
    slots = [(o.animation_data, o.animation_data.action_slot.identifier) for o in targets]
    return scene, rig, body, indices, slots


def worst(points):
    return float(np.linalg.norm(points, axis=-1).max())


def contact(rest, positions, samples):
    """Measure persistent surface points. A moving nearest point can hide slip."""
    sides = {}
    for side, sign in (("L", 1), ("R", -1)):
        shoe = rest[:, 0] * sign > 0
        sole = shoe & (np.abs(rest[:, 2]) <= LIMIT_MM)
        heel, toe = sole & (rest[:, 1] >= 0), sole & (rest[:, 1] <= -107.4)
        require(heel.any() and toe.any(), "Need heel and toe on the nominal floor")
        tracked = positions[:, sole]
        slip = np.linalg.norm(tracked[:, :, :2] - tracked[0, :, :2], axis=-1)
        floor = positions[:, shoe, 2].min(axis=1)
        keys = np.asarray(samples) % 1 == 0
        sides[side] = dict(solePoints=int(sole.sum()), heelPoints=int(heel.sum()), toePoints=int(toe.sum()),
                           maxSlipMM=float(slip.max()), worstSlipFrame=float(samples[slip.max(axis=1).argmax()]),
                           maxVerticalDriftMM=float(np.abs(tracked[:, :, 2] - tracked[0, :, 2]).max()),
                           lowestMM=float(floor.min()), lowestFrame=float(samples[floor.argmin()]),
                           lowestWholeFrameMM=float(floor[keys].min()), highestMinimumMM=float(floor.max()))
    return sides


def planted(metrics):
    return all(max(m["maxSlipMM"], m["maxVerticalDriftMM"], abs(m["lowestMM"]),
                   abs(m["highestMinimumMM"])) <= LIMIT_MM for m in metrics.values())


def compare(before, after):
    """Match by world bind position, independent of vertex order and seam duplication."""
    rest, motion = before
    target, returned = after
    squared = ((rest[:, None] - target[None, :]) ** 2).sum(axis=2)
    require(max(squared.min(axis=0).max(), squared.min(axis=1).max()) <= 0.01**2, "Sole geometry changed")
    return max(worst(motion[:, squared.argmin(axis=0)] - returned),
               worst(returned[:, squared.argmin(axis=1)] - motion))


def measure(path):
    scene, rig, body, indices, slots = load(path)
    rest = position(body, indices)
    sole = np.abs(rest[:, 2]) <= LIMIT_MM
    traces, reports, tips = {}, {}, {}
    for name, end in ACTIONS.items():
        action = bpy.data.actions[name]
        require(tuple(action.frame_range) == (0, end), "Action timing")
        for animation, slot in slots:
            animation.action = action
            animation.action_slot = next(s for s in action.slots if s.identifier == slot)
        samples = np.arange(end*2 + 1) / 2
        positions, fingers = [], []
        for frame in samples:
            scene.frame_set(int(frame), subframe=float(frame % 1))
            evaluated = body.evaluated_get(bpy.context.evaluated_depsgraph_get())
            positions.append(position(evaluated, indices))
            fingers.append(tuple(rig.matrix_world @ rig.pose.bones["Fingertips.R"].head))
        positions = np.stack(positions)
        tips[name] = np.array(fingers) * 1000
        require(worst(tips[name] - tips[name][0]) > 1, "Stationary action")
        traces[name] = rest[sole], positions[:, sole]
        reports[name] = dict(samples=len(samples), feet=contact(rest, positions, samples))
        # Real, unsaved rig perturbation after measuring the edited clip.
        if path.stem == "Edited" and name == "Mira Wave":
            scene.frame_set(40)
            foot = rig.pose.bones["Foot.L"]
            moved = foot.matrix.copy()
            moved.translation += rig.matrix_world.inverted().to_3x3() @ Vector((0.010, 0, 0))
            foot.matrix = moved
            bpy.context.view_layer.update()
            shifted = position(body.evaluated_get(bpy.context.evaluated_depsgraph_get()), indices)
            control = contact(rest, np.stack([positions[0], shifted]), [0, 40])
            reports["negativeControl"] = control
            require(not planted(control) and abs(control["L"]["maxSlipMM"] - 10) <= LIMIT_MM
                    and planted({"R": control["R"]}), "Failed to isolate 10 mm left slide")
    if path.stem == "Edited":
        require("negativeControl" in reports, "Missing negative control")
    return traces, reports, tips


def main(source, output):
    output.parent.mkdir(parents=True, exist_ok=True)
    paths = [source / (name + ".glb") for name in FILES]

    def hashes():
        return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}

    report = dict(blender=bpy.app.version_string, glbSHA256=hashes(), limitMM=LIMIT_MM, files={})
    traces, tips = {}, {}
    for path in paths:
        traces[path.stem], report["files"][path.stem], tips[path.stem] = measure(path)
    checks = {}
    for action in ACTIONS:
        motion = {key: traces[key][action] for key in FILES}
        checks[action] = dict(sourceToControlMM=compare(motion["Mira"], motion["Control"]),
                              sourceToEditMM=compare(motion["Mira"], motion["Edited"]),
                              controlToEditMM=compare(motion["Control"], motion["Edited"]))
    delta = tips["Edited"]["Mira Wave"][80] - tips["Control"]["Mira Wave"][80]
    report.update(maxSoleErrorMM=checks, waveFrame40FingertipChangeMM=worst(delta))
    require(report["glbSHA256"] == hashes(), "Inputs changed")
    with output.open("x") as stream:
        json.dump(report, stream, indent=2, allow_nan=False)
    print(json.dumps(checks, indent=2))
    require(report["waveFrame40FingertipChangeMM"] > 1, "Missing wrist edit")
    for action, errors in checks.items():
        require(max(errors.values()) <= LIMIT_MM, f"{action} round-trip drift")
        for name in FILES:
            require(planted(report["files"][name][action]["feet"]), f"{name} {action} foot contact")


if __name__ == "__main__":
    root, report_path = sys.argv[sys.argv.index("--") + 1:]
    main(Path(root).resolve(), Path(report_path).resolve())

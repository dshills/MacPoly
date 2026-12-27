"""Blender 5.3 background only. Expects a private copy of Walk.blend."""
import json
from math import dist, isfinite
from pathlib import Path
import sys
import bpy
from mathutils import Matrix

BONES = ("Hand.L", "Hand.R", "Foot.L", "Foot.R")
HAND = "Hand.L"
STEP = 0.020  # world metres, along one local coordinate towards the shoulder
ROOT = Path(sys.argv[sys.argv.index("--") + 1]).resolve()


def require(ok, why):
    if not ok:
        raise RuntimeError(str(why))


def native(p):
    return [float(p.x), float(p.z), float(-p.y)]


def curves(owner):
    ad = owner.animation_data
    require(ad and ad.action and not ad.drivers, (owner.name, "expected direct action"))
    action = ad.action
    require(len(action.layers) == 1 and len(action.layers[0].strips) == 1, owner.name)
    bags = action.layers[0].strips[0].channelbags
    require(len(bags) == 1, (owner.name, "channel bags", len(bags)))
    result = list(bags[0].fcurves)
    require(result and all(c.is_valid and not c.mute and not c.lock and
                           c.keyframe_points and not c.sampled_points for c in result),
            (owner.name, "missing, sampled or disabled curves"))
    require(not any("Thigh." in c.data_path or "Shin." in c.data_path for c in result),
            (owner.name, "unexpected keyed legs"))
    return result


def load(filename):
    path = ROOT / filename
    require("FINISHED" in bpy.ops.wm.open_mainfile(filepath=str(path), load_ui=False, use_scripts=False), path)
    scene = bpy.context.scene
    scene.frame_set(scene.frame_start)
    hero = scene.objects["Hero"]
    rig = hero.find_armature()
    require(rig and rig.pose.bones.keys() == rig.data.bones.keys(), "Hero pose channel order")
    require(set(hero.vertex_groups.keys()) == set(rig.data.bones.keys()), "Hero skin palette")
    curves(rig)
    goals = {}
    for b in rig.pose.bones:
        for c in b.constraints:
            if c.type != "IK":
                continue
            require(b.name not in goals and c.is_valid and not c.mute and c.influence == 1
                    and c.target and not c.subtarget and not c.use_tail and c.chain_count == 2,
                    (filename, b.name, "expected one live two-link head IK"))
            goals[b.name] = c.target
    require(set(goals) == set(BONES) and len({g.name for g in goals.values()}) == 4, "four unique goals")
    lanes = {}
    for name, goal in goals.items():
        fcs = [c for c in curves(goal) if c.data_path == "location"]
        require(len(fcs) == 3 and {c.array_index for c in fcs} == {0, 1, 2}, (name, "XYZ"))
        lanes[name] = sorted(fcs, key=lambda c: c.array_index)
    require(scene.render.fps_base == 1 and 1 <= scene.render.fps <= 120, "nonintegral rate")
    return scene, rig, goals, lanes


def sample(filename, scene, rig, goals, lanes):
    start, end = scene.frame_start, scene.frame_end
    closing = end + 1
    keys = {}
    for name in BONES:
        keys[name] = []
        for c in lanes[name]:
            sign = -1 if c.array_index == 1 else 1
            points = [dict(frame=float(k.co.x), value=float(sign*k.co.y)) for k in c.keyframe_points]
            require(points[0]["frame"] == start and points[-1]["frame"] == closing,
                    (filename, name, c.array_index, "missing boundary key", start, closing))
            keys[name].append(dict(axis=(0, 2, 1)[c.array_index], points=points))
    rows, maximum = [], dict.fromkeys(BONES, 0.0)
    for f in range(start, closing + 1):
        scene.frame_set(f)
        graph = bpy.context.evaluated_depsgraph_get()
        arm = rig.evaluated_get(graph)
        bones = {}
        for name in BONES:
            tip = arm.pose.bones[name]
            ik = [c for c in tip.constraints if c.type == "IK"]
            require(len(ik) == 1 and ik[0].is_valid and not ik[0].mute and ik[0].influence == 1
                    and ik[0].target and ik[0].target.name == goals[name].name, (f, name, "inactive IK"))
            require((tip.head - tip.matrix.translation).length < 1e-6, (filename, f, name, "head vs matrix"))
            target = goals[name].evaluated_get(graph).matrix_world.translation
            point = arm.matrix_world @ tip.head
            error = (point - target).length
            require(error < 0.0001, (filename, f, name, "unreached goal", error))
            maximum[name] = max(maximum[name], error)
            bones[name] = dict(goal=native(target), tip=native(point))
        rows.append(dict(frame=f, bones=bones))
    for name in BONES:
        require(len({tuple(row["bones"][name]["goal"]) for row in rows}) > 2, (filename, name, "static"))
    print(filename, "maximum Blender head-goal error (m)", maximum, flush=True)
    return dict(start=start, end=end, fps=scene.render.fps, rig=rig.name,
                targets={n: goals[n].name for n in BONES}, keys=keys, frames=rows, maxReach=maximum)


def move_one_key(scene, rig, goals, lanes):
    goal = goals[HAND]
    start, end = scene.frame_start, scene.frame_end
    candidates = {}
    for c in lanes[HAND]:
        for i, key in enumerate(c.keyframe_points):
            f = int(round(key.co.x))
            if 0 < i < len(c.keyframe_points)-1 and start < f < end and key.co.x == f:
                candidates.setdefault(f, []).append((c, i))
    for f in sorted(candidates, key=lambda t: (abs(t - (start+end+1)/2), t)):
        scene.frame_set(f)
        graph = bpy.context.evaluated_depsgraph_get()
        arm = rig.evaluated_get(graph)
        tip = arm.pose.bones[HAND]
        shoulder, elbow, wrist = (arm.matrix_world @ b.head for b in (tip.parent.parent, tip.parent, tip))
        upper, lower = (elbow - shoulder).length, (wrist - elbow).length
        center = goal.evaluated_get(graph).matrix_world.translation.copy()
        basis = Matrix.Identity(3)
        if goal.parent:
            require(goal.parent_type == "OBJECT", "unsupported goal parent space")
            basis = (goal.parent.evaluated_get(graph).matrix_world @ goal.matrix_parent_inverse).to_3x3()
        inward = shoulder - center
        ranked = []
        for c, i in candidates[f]:
            axis = basis.col[c.array_index].copy()
            require(axis.length > 1e-8, "singular target parent")
            projection = axis.normalized().dot(inward)
            delta = (STEP if projection > 0 else -STEP) / axis.length
            span = (center + axis*delta - shoulder).length
            if abs(upper-lower)+0.002 < span < upper+lower-0.002 and span < inward.length:
                ranked.append((abs(projection), c, i, delta, span))
        if not ranked:
            continue
        _, c, index, delta, span = max(ranked, key=lambda candidate: candidate[0])
        k = c.keyframe_points[index]
        old, left, right = k.co.y, k.handle_left.y, k.handle_right.y
        k.co.y = old + delta
        k.handle_left.y, k.handle_right.y = left + delta, right + delta
        c.update()
        goal.animation_data.action.update_tag()
        goal.update_tag()
        scene.frame_set(start)
        return dict(bone=HAND, frame=f, blenderAxis=c.array_index, nativeAxis=(0, 2, 1)[c.array_index],
                    oldLocal=old, newLocal=c.keyframe_points[index].co.y, step=STEP,
                    span=span, minReach=abs(upper-lower), maxReach=upper+lower)
    raise RuntimeError("No reachable interior hand key")


def main():
    for name in ("EditedWalk.blend", "blender.json"):
        require(not (ROOT / name).exists(), "Use a fresh output directory")
    require(bpy.app.version[:2] == (5, 3), bpy.app.version_string)
    scene, rig, goals, lanes = load("Walk.blend")
    before = sample("Walk.blend", scene, rig, goals, lanes)
    edit = move_one_key(scene, rig, goals, lanes)
    print("Selected edit", edit, flush=True)
    require("FINISHED" in bpy.ops.wm.save_as_mainfile(filepath=str(ROOT / "EditedWalk.blend"),
            compress=False, copy=True, relative_remap=False), "save failed")
    after = sample("EditedWalk.blend", *load("EditedWalk.blend"))
    for k in ("start", "end", "fps", "targets", "rig"):
        require(before[k] == after[k], ("metadata changed", k))
    differences = []
    for bone in BONES:
        for a, b in zip(before["keys"][bone], after["keys"][bone]):
            require(a["axis"] == b["axis"] and len(a["points"]) == len(b["points"]), (bone, "retimed"))
            for old, new in zip(a["points"], b["points"]):
                require(old["frame"] == new["frame"], "retimed key")
                if old["value"] != new["value"]:
                    differences.append((bone, a["axis"], old["frame"]))
    require(differences == [(HAND, edit["nativeAxis"], edit["frame"])], ("changed keys", differences))
    for a, b in zip(before["frames"], after["frames"]):
        f = a["frame"]
        for name in BONES:
            orig, edited = a["bones"][name], b["bones"][name]
            dg, dt = (dist(orig[k], edited[k]) for k in ("goal", "tip"))
            require(isfinite(dg) and isfinite(dt), (name, f))
            if name != HAND or f in (before["start"], before["end"]+1):
                require(dg < 1e-6 and dt < 0.0005, (name, f, "unrelated movement", dg, dt))
            if name == HAND and f == edit["frame"]:
                require(abs(dg-STEP) < 1e-6 and dt > 0.01, ("no real edit", dg, dt))
                edit.update(goalMotion=dg, tipMotion=dt)
    payload = dict(blender=bpy.app.version_string, edit=edit, before=before, after=after)
    with (ROOT / "blender.json").open("x") as out:
        json.dump(payload, out, indent=2, allow_nan=False)
    print("Blender comparison ready", edit, flush=True)


main()

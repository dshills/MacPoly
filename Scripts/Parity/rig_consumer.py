"""Read a native-exported animated glTF through Blender and check the evaluated rig."""
import argparse
import json
import math
from pathlib import Path
import sys
import bpy
from mathutils.kdtree import KDTree


def require(ok, message):
    if not ok:
        raise ValueError(message)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("glb", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--joints", type=int, default=120)
    parser.add_argument("--shapes", type=int, default=8)
    parser.add_argument("--frames", type=int, default=240)
    parser.add_argument("--fps", type=int, default=24)
    parser.add_argument("--reference", type=Path, help="Native frames with heads, weights and surface or per-object points")
    parser.add_argument("--action", help="Require just this action and verify it plays on import")
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = args.fps
    require("FINISHED" in bpy.ops.import_scene.gltf(filepath=str(args.glb.resolve())), "Blender rejected the GLB")
    rigs = [o for o in scene.objects if o.type == "ARMATURE"]
    rig = next((o for o in rigs if len(o.pose.bones) == args.joints), None)
    require(rig is not None, f"Expected {args.joints} joints, found {[len(o.pose.bones) for o in rigs]}")
    if args.action:
        require([a.name for a in bpy.data.actions] == [args.action], "GLB did not contain just the requested move")
        require(rig.animation_data and rig.animation_data.action == bpy.data.actions[args.action],
                "Blender did not select the requested move")
    meshes = [o for o in scene.objects if o.type == "MESH" and o.find_armature() == rig]
    mesh = next((o for o in meshes if o.data.shape_keys and
                 len(o.data.shape_keys.key_blocks) == args.shapes + 1), None)
    require(mesh is not None, f"Expected a skinned mesh with {args.shapes} morph targets")
    joint_ids = {g.index for g in mesh.vertex_groups if g.name in rig.pose.bones}
    max_sum_error = 0
    require(len(mesh.data.vertices) > 0, "Empty skinned mesh")
    for vertex in mesh.data.vertices:
        weights = [g.weight for g in vertex.groups if g.group in joint_ids and g.weight != 0]
        require(0 < len(weights) <= 4 and all(0 < w <= 1 for w in weights), f"Bad weights at {vertex.index}")
        max_sum_error = max(max_sum_error, abs(sum(weights) - 1))
    require(max_sum_error <= 1e-5, "Weights are not normalized")
    reference = json.loads(args.reference.read_text()) if args.reference else [
        {"frame": i} for i in sorted({0, args.frames // 4, args.frames // 2, args.frames * 3 // 4, args.frames - 1})
    ]
    frames = []
    per_object = {}
    max_mm = max_weight_error = max_surface_mm = surface_count = 0
    for sample in reference:
        frame = sample["frame"]
        scene.frame_set(frame)
        heads = {}
        for bone in rig.pose.bones:
            p = rig.matrix_world @ bone.head
            heads[bone.name] = [p.x, p.z, -p.y]  # glTF Y-up to Blender Z-up
        weights = {k.name: k.value for k in list(mesh.data.shape_keys.key_blocks)[1:]}
        require(all(math.isfinite(n) for v in heads.values() for n in v), "Nonfinite joint")
        require(all(math.isfinite(w) and 0 <= w <= 1 for w in weights.values()), "Nonfinite or invalid morph weight")
        for name, expected in sample.get("heads", {}).items():
            max_mm = max(max_mm, math.dist(expected, heads[name]) * 1000)
        for name, expected in sample.get("weights", {}).items():
            max_weight_error = max(max_weight_error, abs(expected - weights[name]))
        surfaces = dict(sample.get("points", {}))
        if sample.get("surface"):
            surfaces[mesh.name] = sample["surface"]
        for name, points in surfaces.items():
            # Blender can put the name on an empty and suffix the skinned object.
            part = scene.objects.get(name)
            if not part or part.type != "MESH":
                matches = [o for o in meshes if o.data.name == name]
                require(len(matches) == 1, f"Cannot identify skinned surface {name}")
                part = matches[0]
            evaluated = part.evaluated_get(bpy.context.evaluated_depsgraph_get())
            require(len(evaluated.data.vertices) and points, f"Empty surface sample for {name}")
            tree = KDTree(len(evaluated.data.vertices))
            for vertex in evaluated.data.vertices:
                p = evaluated.matrix_world @ vertex.co
                tree.insert((p.x, p.z, -p.y), vertex.index)
            tree.balance()
            for expected in points:
                _, _, distance = tree.find(expected)
                require(math.isfinite(distance), f"Nonfinite sample for {name}")
                per_object[name] = max(per_object.get(name, 0), 1000 * distance)
                max_surface_mm = max(max_surface_mm, per_object[name])
                surface_count += 1
        frames.append({"frame": frame, "heads": heads, "weights": weights})
    moving = [name for name in frames[0]["heads"]
              if any(math.dist(s["heads"][name], frames[0]["heads"][name]) > 1e-5 for s in frames[1:])]
    result = dict(blender=bpy.app.version_string, mesh=mesh.name, joints=len(rig.pose.bones),
                  targets=args.shapes, importedVertices=len(mesh.data.vertices), weightSumError=max_sum_error,
                  maxJointPositionErrorMM=max_mm if args.reference else None,
                  maxMorphWeightError=max_weight_error if args.reference else None,
                  surfaceSamples=surface_count, maxSurfaceErrorMM=max_surface_mm if surface_count else None,
                  movingJoints=moving, samples=frames)
    if args.action:
        result["action"] = args.action
    if any("points" in sample for sample in reference):
        result["surfaceErrorMM"] = per_object
    args.output.write_text(json.dumps(result, indent=2, allow_nan=False) + "\n")
    require(moving, "No changing joint positions after import")
    require(max_mm <= 0.1, f"Joint sample differed by {max_mm} mm")
    require(max_surface_mm <= 0.1, f"Vertex sample differed by {max_surface_mm} mm")
    require(max_weight_error <= 1e-4, f"Morph error {max_weight_error}")
    print("Verified", len(rig.pose.bones), "joints,", args.shapes, "morphs,", len(moving),
          "moving joints and", len(mesh.data.vertices), "normalized skin vertices")


if __name__ == "__main__":
    main()

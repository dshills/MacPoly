# Run by check_godot.sh in a throwaway project: says what a Godot game gets from each file.
extends SceneTree

func low(mesh: Mesh, at: Transform3D) -> float:
    var y := INF
    for v in mesh.get_faces(): y = min(y, (at * v).y)
    return y

func place(node: Node3D, scene: Node) -> Transform3D:
    var t := node.transform
    var up := node.get_parent()
    while node != scene and up is Node3D:
        t = up.transform * t
        if up == scene: break
        up = up.get_parent()
    return t

func _initialize() -> void:
    for file in ["Hero", "Tree", "Rock", "Chest", "Lantern"]:
        var packed = load("res://%s.glb" % file)
        if packed == null:
            print("FAILED %s does not import" % file)
            continue
        var scene: Node = packed.instantiate()
        root.add_child(scene)
        print("== ", file)
        for node in scene.find_children("*", "MeshInstance3D", true, false):
            var tris := 0
            for i in node.mesh.get_surface_count(): tris += node.mesh.surface_get_array_index_len(i) / 3
            print("  mesh %s: %d triangles, %d materials, lowest point %.4f, size %s, visible %s, range %.1f-%.1f" % [node.name, tris, node.mesh.get_surface_count(), low(node.mesh, place(node, scene)), node.mesh.get_aabb().size, node.visible, node.visibility_range_begin, node.visibility_range_end])
        for node in scene.find_children("*", "CollisionShape3D", true, false):
            print("  collision %s: %s" % [node.name, node.shape.get_class()])
        for skeleton in scene.find_children("*", "Skeleton3D", true, false):
            var names := []
            for i in skeleton.get_bone_count(): names.append(skeleton.get_bone_name(i))
            print("  skeleton: %d bones %s" % [names.size(), names])
            var map := SkeletonProfileHumanoid.new()
            var wanted := 0
            for i in map.bone_size: if map.is_required(i): wanted += 1
            print("  Godot's humanoid needs %d bones" % wanted)
            for player in scene.find_children("*", "AnimationPlayer", true, false):
                for clip in player.get_animation_list():
                    var a: Animation = player.get_animation(clip)
                    player.play(clip)
                    var first := []
                    var worst := 0.0
                    var floor_ := INF
                    for step in range(0, 25):
                        player.seek(a.length * step / 24.0, true)
                        for i in skeleton.get_bone_count():
                            var p: Vector3 = skeleton.get_bone_global_pose(i).origin
                            if String(skeleton.get_bone_name(i)).begins_with("Toes"): floor_ = min(floor_, p.y)
                            if step == 0: first.append(p)
                            elif step == 24: worst = max(worst, first[i].distance_to(p))
                    print("  clip %s: %.3f s, %d tracks, loops %s, jump at the seam %.4f m, lowest toe joint %.4f m" % [clip, a.length, a.get_track_count(), a.loop_mode != Animation.LOOP_NONE, worst, floor_])
    quit()

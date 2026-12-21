# Run inside a disposable, headless project via consumers.py.
extends SceneTree

func _initialize() -> void:
    call_deferred("run")

func windmill(scene: Node, tower: ImporterMeshInstance3D) -> Dictionary:
    var blade := scene.find_child("Blade_0", true, false) as ImporterMeshInstance3D
    var arrays := blade.mesh.get_surface_arrays(0)
    var material := blade.mesh.get_surface_material(0) as StandardMaterial3D
    var image := material.albedo_texture.get_image()
    var colors := []
    for p in [Vector2i(48, 48), Vector2i(464, 48), Vector2i(48, 464), Vector2i(464, 464),
              Vector2i(256, 80), Vector2i(256, 432)]:
        var pixel := image.get_pixelv(p)
        colors.append([pixel.r8, pixel.g8, pixel.b8])
    var corners := []
    for i in arrays[Mesh.ARRAY_INDEX]:
        var p: Vector3 = arrays[Mesh.ARRAY_VERTEX][i]
        var n: Vector3 = arrays[Mesh.ARRAY_NORMAL][i]
        var uv: Vector2 = arrays[Mesh.ARRAY_TEX_UV][i]
        corners.append([[p.x, p.y, p.z], [n.x, n.y, n.z], [uv.x, uv.y]])
    var bounds := tower.global_transform * tower.mesh.get_mesh().get_aabb()
    var a := bounds.position
    var b := bounds.end
    return {"towerBounds": [[a.x, a.y, a.z], [b.x, b.y, b.z]],
            "bladeCorners": corners, "imageSize": [image.get_width(), image.get_height()],
            "colors": colors, "metallic": material.metallic, "roughness": material.roughness}

func sample(path: String, frames: Array, rate: int) -> Dictionary:
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    if doc.append_from_file(path, state) != OK:
        return {}
    var scene := doc.generate_scene(state) if rate == 0 else doc.generate_scene(state, float(rate))
    if scene == null:
        return {}
    root.add_child(scene)
    var tower := scene.find_child("Tower", true, false) as Node3D
    var rotor := scene.find_child("Rotor", true, false) as Node3D
    var tip := scene.find_child("Tip", true, false) as Node3D
    var player := scene.find_child("AnimationPlayer", true, false) as AnimationPlayer
    var frozen := path.ends_with("-pose.glb")
    if not tower or not rotor or not tip:
        scene.free()
        return {}
    var counts := {}
    if not frozen:
        if not player or not player.has_animation("Turn"):
            scene.free()
            return {}
        var clip := player.get_animation("Turn")
        if not is_equal_approx(clip.length, 2.0):
            scene.free()
            return {}
        for index in range(clip.get_track_count()):
            counts[str(clip.track_get_path(index)) + ":" + str(index)] = clip.track_get_key_count(index)
        player.play("Turn")
    var rows := []
    for frame in frames:
        if not frozen:
            player.seek(float(frame) / 24.0, true)
        var a := tower.global_position
        var b := tip.global_position
        var r := rotor.global_basis.get_rotation_quaternion()
        var scales := []
        for obj in [tower, tip, rotor]:
            var s: Vector3 = obj.global_basis.get_scale()
            scales.append_array([s.x, s.y, s.z])
        rows.append([[a.x, a.y, a.z], [b.x, b.y, b.z], [r.x, r.y, r.z, r.w], scales])
    var result := {"version": Engine.get_version_info().string, "bakeFPS": rate if rate else "default",
            "keys": counts, "samples": rows}
    if "--windmill" in OS.get_cmdline_user_args():
        player.seek(0, true)
        result["geometry"] = windmill(scene, tower)
    scene.free()
    return result

func run() -> void:
    var args := OS.get_cmdline_user_args()
    var schedule = JSON.parse_string(FileAccess.get_file_as_string(args[1] + "/schedule.json"))
    for case_name in schedule:
        for rate in [0, 240]:
            var result := sample(args[0] + "/" + case_name + ".glb", schedule[case_name], rate)
            if result.is_empty():
                push_error("Cannot load the expected Turn animation in " + case_name)
                quit(1)
                return
            var label := "godot-default" if rate == 0 else "godot"
            var file := FileAccess.open(args[1] + "/" + case_name + "-" + label + ".json", FileAccess.WRITE)
            if not file:
                quit(1)
                return
            file.store_string(JSON.stringify(result, "", true, true))
            file.close()
    quit(0)

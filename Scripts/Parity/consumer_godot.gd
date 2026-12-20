# Run inside a disposable, headless project via consumers.py.
extends SceneTree

func _initialize() -> void:
    call_deferred("run")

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
    scene.free()
    return {"version": Engine.get_version_info().string, "bakeFPS": rate if rate else "default",
            "keys": counts, "samples": rows}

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

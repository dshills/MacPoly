# Test a relocated scene without a source GLB, import cache or sidecar textures.
extends SceneTree

func _initialize() -> void:
    call_deferred("run")

func sample(scene: Node, schedule: Array) -> Dictionary:
    var tower := scene.get_node_or_null("Tower") as Node3D
    var rotor := scene.get_node_or_null("Rotor") as Node3D
    var tip := scene.get_node_or_null("Rotor/Tip") as Node3D
    var player := scene.get_node_or_null("AnimationPlayer") as AnimationPlayer
    if not tower or not rotor or not tip or not player or not player.has_animation("Turn"):
        return {}
    var clip := player.get_animation("Turn")
    if not is_equal_approx(clip.length, 2.0):
        return {}
    var paths := []
    for node in scene.find_children("*", "", true, false):
        paths.append(str(scene.get_path_to(node)))
    for i in range(4):
        var blade := scene.get_node_or_null("Rotor/Blade_%d" % i) as MeshInstance3D
        if not blade or not blade.mesh:
            return {}
        var mat := blade.get_active_material(0) as BaseMaterial3D
        if not mat or not mat.albedo_texture or mat.albedo_texture.get_width() < 1:
            return {}
    var keys := {}
    for i in range(clip.get_track_count()):
        keys[str(clip.track_get_path(i))] = clip.track_get_key_count(i)
    player.play("Turn")
    var rows := []
    for frame in schedule:
        player.seek(float(frame) / 24.0, true)
        var a := tower.global_position
        var b := tip.global_position
        var r := rotor.global_basis.get_rotation_quaternion()
        var scales := []
        for obj in [tower, tip, rotor]:
            var s: Vector3 = obj.global_basis.get_scale()
            scales.append_array([s.x, s.y, s.z])
        rows.append([[a.x, a.y, a.z], [b.x, b.y, b.z], [r.x, r.y, r.z, r.w], scales])
    return {"version": Engine.get_version_info().string, "paths": paths, "keys": keys, "samples": rows}

func run() -> void:
    var resource := load("res://relocated.scn") as PackedScene
    if not resource:
        return quit(1)
    var scene := resource.instantiate()
    root.add_child(scene)
    var result := sample(scene, JSON.parse_string(FileAccess.get_file_as_string("res://schedule.json")))
    scene.free()
    if result.is_empty():
        push_error("Missing Windmill hierarchy, animation or embedded blade texture")
        return quit(1)
    var file := FileAccess.open("res://samples.json", FileAccess.WRITE)
    if not file:
        return quit(1)
    file.store_string(JSON.stringify(result, "", true, true))
    file.close()
    quit(0)

# Run via godot_import.py in its private staging project.
extends SceneTree

const BAKE_FPS := 240.0
const TARGET := "res://delivery.scn"

func _initialize() -> void:
    call_deferred("convert")

func reject(message: String) -> void:
    push_error(message)
    quit(1)

func describe(scene: Node) -> Dictionary:
    var paths := {}
    var tracks := {}
    var nodes := scene.find_children("*", "", true, false)
    nodes.push_front(scene)
    for node in nodes:
        var path := str(scene.get_path_to(node))
        paths[path] = node.get_class()
        if node is MeshInstance3D:
            if not node.mesh:
                return {}
            paths[path] += "/" + str(node.mesh.get_surface_count())
        if node is AnimationPlayer:
            for clip_name in node.get_animation_list():
                var clip: Animation = node.get_animation(clip_name)
                var keys := {}
                for index in range(clip.get_track_count()):
                    var target := clip.track_get_path(index)
                    var address := str(target.get_concatenated_names())
                    if not node.get_node(node.root_node).has_node(address):
                        return {}
                    var label := "%d:%s:%d" % [index, target, clip.track_get_type(index)]
                    keys[label] = clip.track_get_key_count(index)
                tracks[path + "/" + clip_name] = {"length": clip.length, "keys": keys}
    return {"root": str(scene.name), "paths": paths, "clips": tracks}

func convert() -> void:
    var doc := GLTFDocument.new()
    var state := GLTFState.new()
    state.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED
    if doc.append_from_file("res://source.glb", state) != OK:
        return reject("Godot could not read the GLB.")
    var scene := doc.generate_scene(state, BAKE_FPS)
    if not scene:
        return reject("Godot could not generate a scene.")
    var before := describe(scene)
    var packed := PackedScene.new()
    if before.is_empty() or packed.pack(scene) != OK:
        scene.free()
        return reject("The scene could not be packed with valid mesh and animation targets.")
    scene.free()
    if ResourceSaver.save(packed, TARGET, ResourceSaver.FLAG_BUNDLE_RESOURCES) != OK:
        return reject("Cannot stage the packed scene.")
    var loaded := ResourceLoader.load(TARGET, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE_DEEP) as PackedScene
    if not loaded or not ResourceLoader.get_dependencies(TARGET).is_empty():
        return reject("The staged scene could not be read as a self-contained resource.")
    var instance := loaded.instantiate()
    if not instance:
        return reject("The staged scene could not be instantiated.")
    var after := describe(instance)
    instance.free()
    if before != after:
        return reject("Node paths, mesh counts or animation tracks changed after save.")
    after["version"] = Engine.get_version_info().string
    after["bakeFPS"] = BAKE_FPS
    var receipt := FileAccess.open("res://receipt.json", FileAccess.WRITE)
    if not receipt:
        return reject("Cannot write import report.")
    receipt.store_string(JSON.stringify(after, "", true, true))
    receipt.close()
    quit(0)

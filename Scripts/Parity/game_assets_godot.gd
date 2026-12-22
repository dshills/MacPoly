# Run by game_assets_godot.sh inside a disposable project that already imported the files.
# Reads the scenes Godot's own importers produced and prints what a game would get.
extends SceneTree

var checks := 0
var failures := 0

func expect(ok: bool, what: String) -> void:
    checks += 1
    if not ok:
        failures += 1
        print("GAME ASSETS FAILED " + what)

func near(a: Vector3, b: Vector3) -> bool:
    return a.distance_to(b) < 1e-3

func shapes(scene: Node) -> Array:
    var result := []
    for node in scene.find_children("*", "CollisionShape3D", true, false):
        result.append(node)
    return result

func kinds(scene: Node) -> Dictionary:
    var result := {}
    for node in shapes(scene):
        var kind: String = node.shape.get_class()
        result[kind] = result.get(kind, 0) + 1
    return result

func global_of(node: Node3D, scene: Node) -> Transform3D:
    var result := node.transform
    var parent := node.get_parent()
    while parent != null and parent is Node3D:
        result = parent.transform * result
        if parent == scene:
            break
        parent = parent.get_parent()
    return result

func open(path: String) -> Node:
    var packed = load(path)
    expect(packed != null, path + " imports")
    return packed.instantiate()

func _initialize() -> void:
    # OMI physics, imported natively.
    var scene := open("res://prop-gltf.glb")
    var found := kinds(scene)
    expect(found == {"BoxShape3D": 1, "SphereShape3D": 1, "ConvexPolygonShape3D": 2, "ConcavePolygonShape3D": 1}, "OMI shapes %s" % found)
    expect(scene.find_children("*", "StaticBody3D", true, false).size() == 5, "OMI static bodies")
    for node in shapes(scene):
        if node.shape is BoxShape3D:
            expect(near(node.shape.size, Vector3(1, 2, 3)), "box size %s" % node.shape.size)
            # Owner at (1,2,3); the box is half a metre above it.
            expect(near(global_of(node, scene).origin, Vector3(1, 2.5, 3)), "box position %s" % global_of(node, scene).origin)
        if node.shape is SphereShape3D:
            expect(absf(node.shape.radius - 0.75) < 1e-4, "sphere radius")
            # Two metres along the owner's Z, which points down world X after a quarter turn about Y.
            expect(near(global_of(node, scene).origin, Vector3(3, 2, 3)), "sphere position %s" % global_of(node, scene).origin)
    expect(scene.find_children("*", "MeshInstance3D", true, false).size() == 1, "only LOD0 is visible")
    scene.free()

    for path in ["res://prop-godot.glb", "res://prop-godot.fbx"]:
        if not ResourceLoader.exists(path):
            continue
        scene = open(path)
        found = kinds(scene)
        expect(found == {"ConvexPolygonShape3D": 4, "ConcavePolygonShape3D": 1}, "%s shapes %s" % [path, found])
        var meshes := scene.find_children("*", "MeshInstance3D", true, false)
        expect(meshes.size() == 1, "%s shows only the render mesh" % path)
        if meshes.size() == 1:
            var box: AABB = global_of(meshes[0], scene) * meshes[0].mesh.get_aabb()
            expect(near(box.get_center(), Vector3(1, 2, 3)) and absf(box.size.y - 2) < 1e-3, "%s placement %s" % [path, box])
        for node in shapes(scene):
            if node.shape is ConcavePolygonShape3D:
                var bounds := AABB(global_of(node, scene) * node.shape.get_faces()[0], Vector3.ZERO)
                for p in node.shape.get_faces():
                    bounds = bounds.expand(global_of(node, scene) * p)
                expect(near(bounds.get_center(), Vector3(1, 2, 3)), "%s collision placement %s" % [path, bounds])
        scene.free()

    for path in ["res://arm.glb", "res://arm-godot.fbx"]:
        if not ResourceLoader.exists(path):
            continue
        scene = open(path)
        var skeleton := scene.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
        var player := scene.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
        var names := player.get_animation_list()
        expect(names.size() == 1 and String(names[0]).contains("Bend"), "%s clip %s" % [path, names])
        root.add_child(scene)
        expect(absf(player.get_animation(names[0]).length - 0.5) < 1e-3, "%s length %f" % [path, player.get_animation(names[0]).length])
        player.play(names[0])
        player.seek(0.5, true)
        # Ninety degrees at the elbow swings the tip from (0,2,0) to (-1,1,0).
        var to_scene := global_of(skeleton, scene)
        var tip := to_scene * skeleton.get_bone_global_pose(skeleton.find_bone("End")).origin
        expect(near(tip, Vector3(-1, 1, 0)), "%s tip %s" % [path, tip])
        var arm := scene.find_children("Arm*", "MeshInstance3D", true, false)[0] as MeshInstance3D
        expect(arm.skin != null and arm.skin.get_bind_count() >= 2, "%s skin" % path)
        expect(arm.get_blend_shape_count() == 1, "%s blend shapes" % path)
        expect(absf(arm.get_blend_shape_value(0) - 1) < 1e-3, "%s flex %f" % [path, arm.get_blend_shape_value(0)])
        scene.free()

    if failures > 0:
        quit(1)
        return
    print("GAME ASSETS OK %d checks in Godot %s" % [checks, Engine.get_version_info().string])
    quit(0)

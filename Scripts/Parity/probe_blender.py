"""Blender-only half of fixtures.py. No app installation or network changes."""
import json
import math
from pathlib import Path
import struct
import sys
import wave
import zlib

import bpy
from mathutils import Vector
import numpy as np

OUT = Path(sys.argv[sys.argv.index("--") + 1]).resolve()
BOOK = json.loads((OUT / "recipes.json").read_text())
REF = json.loads((OUT / "references.json").read_text())
CASES = BOOK["cases"]


def check(value, message):
    if not value:
        raise ValueError(message)


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.preferences.filepaths.save_version = 0
    scene = bpy.context.scene
    scene.render.fps = 24
    scene.frame_start = 0
    return scene


def save(name):
    path = OUT / (name + ".blend")
    check("FINISHED" in bpy.ops.wm.save_as_mainfile(
        filepath=str(path), compress=True, check_existing=False), f"Cannot save {name}")
    return path


def write_rgb(path, pixels):
    def chunk(key, payload):
        return struct.pack(">I", len(payload)) + key + payload + struct.pack(">I", zlib.crc32(key + payload))
    height, width, channels = pixels.shape
    header = struct.pack(">2I5B", width, height, 8, {3: 2, 4: 6}[channels], 0, 0, 0)
    rows = b"".join(b"\0" + row.tobytes() for row in pixels)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
                     + chunk(b"IDAT", zlib.compress(rows, 1)) + chunk(b"IEND", b""))


def texture(path, dimension, index):
    # Mirror BenchmarkCommand.generateDeterministicTextures, including UInt64 wrapping.
    state = BOOK["seed"] ^ ((index + 1) * 0x9E3779B97F4A7C15)
    strip = np.empty((dimension, 4), np.uint8)
    for x in range(dimension):
        state = (state * 6364136223846793005 + 1442695040888963407) % (1 << 64)
        strip[x] = (state >> 56, (state >> 48) & 255, (state >> 40) & 255, 255)
    rows = np.array([np.roll(strip, -(y * 7 + index * 13), axis=0) for y in range(dimension)])
    write_rgb(path, rows)


def material(obj):
    mat = bpy.data.materials.new(obj.name)
    obj.data.materials.append(mat)
    return mat.node_tree, mat.node_tree.nodes["Principled BSDF"]


def grid(name, case):
    scene = reset()
    nx, nz = case["quads"]
    sx, sz = case["size"]
    count = [0, 0]
    tiles = case.get("originsXZ", [[case.get("translateX", 0), 0]])
    for i, (ox, oz) in enumerate(tiles):
        seed = BOOK["seed"] + i * case.get("seedStride", 0)
        px = math.radians(seed % 360)
        pz = math.radians((seed * 2654435761 % (1 << 32)) % 360)
        u, v = np.meshgrid(np.arange(nx + 1) / nx, np.arange(nz + 1) / nz)
        x, z = (u.ravel() - 0.5) * sx, (v.ravel() - 0.5) * sz
        fx, fz = 6 * math.pi / sx, 4 * math.pi / sz
        y = case.get("height", 0) * (0.6 * np.sin(x * fx + px) * np.cos(z * fz + pz)
                                     + 0.4 * np.sin((x + z) * fx * 0.5 + pz))
        coords = np.column_stack([x + ox, -(z + oz), y]).astype(np.float32)
        ids = np.arange(len(x), dtype=np.int32).reshape(u.shape)
        a = ids[:-1, :-1].ravel()
        corners = np.column_stack([a, a + nx + 1, a + nx + 2, a + 1])
        if case.get("triangles"):
            corners = corners[:, [0, 1, 2, 0, 2, 3]].reshape(-1, 3)
        mesh = bpy.data.meshes.new(name)
        mesh.vertices.add(len(coords))
        mesh.vertices.foreach_set("co", coords.ravel())
        mesh.loops.add(corners.size)
        mesh.loops.foreach_set("vertex_index", corners.ravel())
        mesh.polygons.add(len(corners))
        mesh.polygons.foreach_set("loop_start", np.arange(len(corners), dtype=np.int32) * corners.shape[1])
        mesh.update(calc_edges=True)
        check(not mesh.validate(), f"{name} required mesh repair")
        uv = np.column_stack([u.ravel(), 1 - v.ravel()])[corners].astype(np.float32)
        if "seamU" in case:
            seam = case["seamU"]
            uv[uv[:, :, 0].min(axis=1) >= seam, :, 0] += 0.25
            for edge in mesh.edges:
                edge.use_seam = all(u.ravel()[j] == seam for j in edge.vertices)
        mesh.uv_layers.new().data.foreach_set("uv", uv.ravel())
        obj = bpy.data.objects.new(name, mesh)
        scene.collection.objects.link(obj)
        count[0] += len(mesh.vertices)
        count[1] += len(mesh.polygons)
        if "mapDimension" in case:
            tree, shader = material(obj)
            for j, slot in enumerate(["Base Color", "Roughness"]):
                k = i * case["mapsPerTile"] + j
                path = OUT / f"map{k}.png"
                texture(path, case["mapDimension"], k)
                image = bpy.data.images.load(str(path))
                if j:
                    image.colorspace_settings.name = "Non-Color"
                node = tree.nodes.new("ShaderNodeTexImage")
                node.image = image
                tree.links.new(node.outputs[0], shader.inputs[slot])
    check(count == REF["meshCountsVF"][name], f"{name} count mismatch: {count}")
    if "mapDimension" in case:
        bpy.ops.object.light_add(type="SUN", rotation=(0.4, 0.5, 0.6))
    result = {"meshCountsVF": count}
    if name in REF["subdivisionCountsVF"]:
        mod = obj.modifiers.new("Subdivision", "SUBSURF")
        mod.levels = 1
        mod.boundary_smooth = "ALL"
        mod.use_limit_surface = False
        evaluated = obj.evaluated_get(bpy.context.evaluated_depsgraph_get()).data
        sizes = [len(evaluated.vertices), len(evaluated.polygons)]
        check(sizes == REF["subdivisionCountsVF"][name], name)
        result["subdivisionCountsVF"] = sizes
        obj.modifiers.remove(mod)
    save(name)
    return result


def prop(c):
    reset()
    bpy.ops.mesh.primitive_cube_add(size=c["size"])
    obj = bpy.context.object
    obj.name = "Prop"
    mesh = obj.data
    for idx in range(1, c["maps"]):
        layer = mesh.uv_layers.new(name=f"Detail{idx}")
        for face in mesh.polygons:
            tile = c["tiles"][face.index % len(c["tiles"])] - 1001
            for j in face.loop_indices:
                layer.data[j].uv += Vector((tile % 10, tile // 10))
    tree, shader = material(obj)
    for index, tile in enumerate(c["tiles"]):
        texture(OUT / f"prop.{tile}.png", c["mapDimension"], index)
    image = bpy.data.images.load(str(OUT / "prop.1001.png"))
    image.source = "TILED"
    image.filepath = str(OUT / "prop.<UDIM>.png")
    image.reload()
    uv = tree.nodes.new("ShaderNodeUVMap")
    uv.uv_map = layer.name
    node = tree.nodes.new("ShaderNodeTexImage")
    node.image = image
    tree.links.new(uv.outputs[0], node.inputs[0])
    tree.links.new(node.outputs[0], shader.inputs["Base Color"])
    tiles = sorted(tile.number for tile in image.tiles)
    check(tiles == c["tiles"] and len(mesh.uv_layers) == c["maps"], "UDIM grids and UV sets")
    save("prop")
    return {"tiles": tiles, "uvLayers": len(mesh.uv_layers)}


def ball(c):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=c["segments"], ring_count=c["rings"], radius=c["radius"])
    obj = bpy.context.object
    obj.name = "Ball"
    _, shader = material(obj)
    shader.inputs["Metallic"].default_value = c["metallic"]
    shader.inputs["Roughness"].default_value = c["roughness"]
    return obj


def interior(c):
    scene = reset()
    obj = ball(CASES["ball"])
    obj.location.z = CASES["ball"]["radius"]
    x, y, z = c["room"]
    for center, dims in [((0, 0, -0.05), (x, z, 0.1)), ((0, z/2, y/2), (x, 0.1, y)),
                         ((-x/2, 0, y/2), (0.1, z, y)), ((x/2, 0, y/2), (0.1, z, y))]:
        bpy.ops.mesh.primitive_cube_add(size=1, location=center)
        bpy.context.object.dimensions = dims
    bpy.ops.object.light_add(type="AREA", location=(1, -2, 3.8))
    bpy.context.object.data.energy = c["lightWatts"]
    bpy.ops.object.camera_add(location=(0, -5, 2))
    scene.camera = bpy.context.object
    scene.camera.rotation_euler = (obj.location - scene.camera.location).to_track_quat("-Z", "Y").to_euler()
    scene.camera.data.lens = c["focalLengthMM"]
    save("interior")


def rig(c):
    scene = reset()
    scene.frame_end = c["frames"] - 1
    scene.render.fps = c["fps"]
    nx, ny = c["verticesXY"]
    bpy.ops.mesh.primitive_grid_add(x_subdivisions=nx-1, y_subdivisions=ny-1, size=2)
    surface = bpy.context.object
    surface.shape_key_add(name="Basis")
    count = len(surface.data.vertices)
    xyz = np.empty(3 * count, np.float32)
    surface.data.vertices.foreach_get("co", xyz)
    for i in range(c["correctives"]):
        key = surface.shape_key_add(name=f"Flex{i}")
        key.value = 0.125
        coords = xyz.copy()
        coords[2::3] = np.sin((i + 1) * math.pi * coords[1::3]) * 0.02
        key.data.foreach_set("co", coords)
    bpy.ops.object.armature_add(enter_editmode=True)
    arm = bpy.context.object
    bones = arm.data.edit_bones
    n = c["bones"]
    for i in range(n):
        bone = bones[0] if i == 0 else bones.new(f"Segment{i}")
        bone.head = (0, -1 + 2 * i / n, 0)
        bone.tail = (0, -1 + 2 * (i + 1) / n, 0)
        if i:
            bone.parent = previous
            bone.use_connect = True
        previous = bone
    bpy.ops.object.mode_set(mode="OBJECT")
    for i, bone in enumerate(arm.data.bones):
        group = surface.vertex_groups.new(name=bone.name)
        group.add(list(range((i * ny // n) * nx, ((i+1) * ny // n) * nx)), 1, "REPLACE")
    surface.modifiers.new("Skin", "ARMATURE").object = arm
    bpy.ops.object.empty_add(location=(0, 1, 0))
    target = bpy.context.object
    ik = arm.pose.bones[-1].constraints.new("IK")
    ik.chain_count = 12
    ik.target = target
    for frame, position in [(0, (0, 1, 0)), (120, (0.08, 0.9, 0.03)), (239, (0, 1, 0))]:
        target.location = position
        target.keyframe_insert("location", frame=frame)
    # Layer independent local translations on the armature. Keep the IK target separate.
    for channel in range(c["actionLayers"]):
        for frame, value in [(0, 0), (120, 0.01), (239, 0)]:
            arm.location[channel] = value
            arm.keyframe_insert("location", index=channel, frame=frame)
        animation = arm.animation_data
        action = animation.action
        animation.action = None
        track = animation.nla_tracks.new()
        strip = track.strips.new(f"Layer{channel}", 0, action)
        strip.blend_type = "ADD"
    report = dict(actionLayers=len(arm.animation_data.nla_tracks), bones=len(arm.data.bones), vertices=count, correctives=len(surface.data.shape_keys.key_blocks)-1)
    check(report == REF["rig"], "rig")
    save("rig")
    return report


def scatter(c):
    scene = reset()
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=c["prototypeRadius"])
    proto = bpy.context.object
    n = c["placements"]
    rng = np.random.Generator(np.random.PCG64(BOOK["seed"]))
    ids = np.arange(n)
    coords = np.column_stack([ids % c["width"], ids // c["width"], np.zeros(n)])
    coords += rng.uniform(-0.1, 0.1, coords.shape)
    mesh = bpy.data.meshes.new("Sites")
    mesh.vertices.add(n)
    mesh.vertices.foreach_set("co", coords.astype(np.float32).ravel())
    mesh.update()
    obj = bpy.data.objects.new("Scatter", mesh)
    scene.collection.objects.link(obj)
    mod = obj.modifiers.new("Instances", "NODES")
    graph = bpy.data.node_groups.new("Forest", "GeometryNodeTree")
    graph.interface.new_socket(name="Geometry", in_out="INPUT", socket_type="NodeSocketGeometry")
    graph.interface.new_socket(name="Geometry", in_out="OUTPUT", socket_type="NodeSocketGeometry")
    inp = graph.nodes.new("NodeGroupInput")
    output = graph.nodes.new("NodeGroupOutput")
    info = graph.nodes.new("GeometryNodeObjectInfo")
    info.inputs["Object"].default_value = proto
    info.inputs["As Instance"].default_value = True
    scatter_node = graph.nodes.new("GeometryNodeInstanceOnPoints")
    graph.links.new(inp.outputs["Geometry"], scatter_node.inputs["Points"])
    graph.links.new(info.outputs["Geometry"], scatter_node.inputs["Instance"])
    graph.links.new(scatter_node.outputs["Instances"], output.inputs["Geometry"])
    mod.node_group = graph
    check(len(obj.data.vertices) == REF["scatterPlacements"], "scatter")
    observed = sum(instance.is_instance for instance in bpy.context.evaluated_depsgraph_get().object_instances)
    check(observed == n, f"Expected {n} placements, saw {observed}")
    save("scatter")
    return {"sites": observed, "prototypeFaces": len(proto.data.polygons)}


def tank(c):
    import openvdb as vdb

    scene = reset()
    scene.frame_end = c["frames"] - 1
    scene.render.fps = c["fps"]
    side = c["side"]
    bpy.ops.mesh.primitive_cube_add(size=side)
    container = bpy.context.object
    container.name = "Tank"
    container.display_type = "WIRE"
    dim = round(side / c["voxelSize"])
    depth = round(c["waterDepth"] / c["voxelSize"])
    grid = vdb.FloatGrid()
    grid.name = "density"
    grid.transform = vdb.createLinearTransform(voxelSize=c["voxelSize"])
    grid.transform.postTranslate((-side / 2 + c["voxelSize"] / 2,) * 3)
    grid.fill((0, 0, 0), (dim-1, dim-1, depth-1), 1.0)
    file = str(OUT / "tank.vdb")
    vdb.write(file, grid)
    readback = vdb.read(file, "density")
    check(readback.activeVoxelCount() == dim * dim * depth, "density count")
    check(grid.transform.indexToWorld((0, 0, 0)) == readback.transform.indexToWorld((0, 0, 0)), "origin")
    check(grid.transform.voxelSize() == readback.transform.voxelSize(), "voxel size")
    check(readback.getAccessor().getValue((0, 0, depth-1)) == 1.0, "density value")
    check("FINISHED" in bpy.ops.object.volume_import(filepath=file), "Blender VDB import")
    volume = bpy.context.object.data
    volume.grids.load()
    check("density" in volume.grids, "Blender grid names")
    save("tank")
    return {"library": list(vdb.LIBRARY_VERSION), "activeVoxels": readback.activeVoxelCount(),
            "voxelSize": list(grid.transform.voxelSize()), "grid": grid.name}


def simulation():
    scene = reset()
    scene.frame_start = 1
    scene.frame_end = 25
    scene.frame_set(1)
    bpy.ops.mesh.primitive_cube_add(location=(0, 0, 8))
    body = bpy.context.object
    bpy.ops.rigidbody.object_add()
    body.rigid_body.linear_damping = 0
    scene.rigidbody_world.substeps_per_frame = 16
    save("freefall")
    positions = []
    for f in range(1, 26):
        scene.frame_set(f)
        positions.append(body.matrix_world.translation.z)
    travel = -scene.gravity.z / 2
    error = abs((positions[0] - positions[-1]) / travel - 1)
    check(error < 0.01, f"freefall error {error}")
    return {"solver": "Bullet", "substeps": 16, "relativeError": error, "positionZ": positions}


def plate(c):
    width, height = c["resolution"]
    directory = OUT / "plate"
    directory.mkdir()
    points = [[40 + 80 * (i % 6), 40 + 64 * (i // 6), 4 + i % 5] for i in range(c["markers"])]
    track = []
    for frame in range(c["frames"]):
        pixels = np.zeros((height, width, 3), np.uint8)
        markers = []
        for index, (x, y, depth) in enumerate(points):
            # Principal point at image center. Rounded pinhole projection of horizontal motion.
            px = round(x - 72 * math.sin(math.tau * frame / c["frames"]) / depth)
            pixels[y-6:y+7, px-6:px+7] = 255
            pixels[y-4:y+5, px-4:px+5] = (index * 9, 45, 60)
            pixels[y-1:y+2, px-1:px+2] = 255
            markers.append([px, y])
        track.append(markers)
        write_rgb(directory / f"{frame:04}.png", pixels)
    (directory / "tracks.json").write_text(json.dumps(dict(pixelOrigin="top left", restXYDepth=points,
        focalPx=360, fps=c["fps"], framesXY=track)))
    result = {"frames": len(track), "markerCount": len(points)}
    check(result == REF["plate"], "plate")
    return result


def timeline(c):
    sample_rate = c["sampleRate"]
    samples = np.zeros(c["durationSeconds"] * sample_rate, dtype="<i2")
    offsets = list(range(0, len(samples), sample_rate * c["pulsePeriodSeconds"]))
    check(offsets == REF["timeline"]["pulseSampleOffsets"], "sync pulses")
    samples[offsets] = 24000
    sound = OUT / "sync.wav"
    with wave.open(str(sound), "wb") as audio:
        audio.setparams((1, 2, sample_rate, 0, "NONE", "not compressed"))
        audio.writeframes(samples.tobytes())
    counts = []
    for num, den in c["rates"]:
        scene = reset()
        scene.render.fps = num // 1000
        scene.render.fps_base = den / 1000
        count = round(c["durationSeconds"] * num / den)
        scene.frame_end = count - 1
        strips = scene.sequence_editor_create().strips
        strips.new_sound("Pulse", str(sound), 1, 0)
        for i in range(10):
            start = round(i * count / 10)
            end = round((i+1) * count / 10)
            shot = strips.new_image(str(i), str(OUT / "plate" / f"{i:04}.png"), 2, start)
            shot.duration = end - start
        save(f"timeline{num}")
        counts.append(count)
    check(counts == REF["timeline"]["frames"], "timeline rate")
    return {"frames": counts, "pulseCount": len(offsets)}


def interchange():
    reset()
    obj = ball(CASES["ball"])
    obj.modifiers.new("Refine", "SUBSURF").levels = 1
    path = save("ball")
    # Serialized IDs vary. Compare only the compressed container signature and editable state.
    header = path.read_bytes()[:4].hex()
    bpy.ops.wm.open_mainfile(filepath=str(path), load_ui=False, use_scripts=False)
    obj = bpy.data.objects["Ball"]
    mod = obj.modifiers["Refine"]
    mesh_count = len(obj.data.vertices)
    evaluated = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
    before = len(evaluated.data.vertices)
    mod.levels = 2
    after = len(obj.evaluated_get(bpy.context.evaluated_depsgraph_get()).data.vertices)
    check(after > before, "modifier was flattened on .blend round trip")
    mod.levels = 1
    bpy.context.view_layer.update()
    fbx = str(OUT / "ball.fbx")
    check("FINISHED" in bpy.ops.export_scene.fbx(filepath=fbx, bake_anim=False,
            use_mesh_modifiers=False, use_subsurf=False), "FBX export")
    reset()
    check("FINISHED" in bpy.ops.wm.fbx_import(filepath=fbx), "FBX import")
    imported, = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    check(len(imported.data.vertices) == mesh_count, "FBX count mismatch")
    return {"blendHeaderHex": header, "base": mesh_count, "evaluatedLevels": [before, after],
            "fbxVertices": len(imported.data.vertices), "fbxStack": [m.type for m in imported.modifiers]}


def color():
    import OpenEXR
    import PyOpenColorIO as ocio

    reset()
    # Unclamped float32 values and an auxiliary depth channel.
    values = np.array([[-0.25, 0.18], [1.0, 8.0]], np.float32)
    channels = {name: values.copy() for name in ("R", "G", "B", "Z")}
    path = str(OUT / "patches.exr")
    OpenEXR.File({}, channels).write(path)
    with OpenEXR.File(path, separate_channels=True) as f:
        for name in channels:
            np.testing.assert_array_equal(f.channels()[name].pixels, values)
    image = bpy.data.images.load(path)
    peak = max(image.pixels)
    check(peak >= 8, "highlights clamped")
    config = ocio.GetCurrentConfig()
    actual = config.getProcessor("sRGB", "scene_linear").getDefaultCPUProcessor().applyRGB([0.5]*3)[0]
    error = abs(((0.5 + 0.055)/1.055) ** 2.4 - actual)
    check(error <= 1e-5, "transfer curve error")
    return {"exr": OpenEXR.__version__, "ocio": ocio.__version__, "peak": peak, "halfGray": actual,
            "linearError": error, "sceneLinear": config.getColorSpace("scene_linear").getName()}


def api():
    scene = reset()
    bpy.ops.mesh.primitive_cube_add()
    source = bpy.context.object
    events = []

    def marker(sc, depsgraph):
        events.append(sc.frame_current)

    bpy.app.handlers.frame_change_post.append(marker)
    try:
        for f in range(1, 6):
            scene.frame_set(f)
    finally:
        bpy.app.handlers.frame_change_post.remove(marker)
    check(events == [1, 2, 3, 4, 5], "scene callback")
    present = [p.identifier for p in bpy.types.Window.bl_rna.properties if "present" in p.identifier]
    return {"python": sys.version.split()[0], "operatorVertices": len(source.data.vertices),
            "background": bpy.app.background, "frameChangeEvents": events,
            "windowPresentationProperties": present, "displayLatency": "unverified"}


def main():
    report = {"version": BOOK["version"], "blender": bpy.app.version_string,
              "build": bpy.app.build_hash.decode(), "python": api(),
              "subdivision": list(bpy.app.opensubdiv.version),
              "grids": {k: grid(k, c) for k, c in CASES.items() if "quads" in c},
              "prop": prop(CASES["prop"]), "interchange": interchange(), "color": color(),
              "rig": rig(CASES["rig"]), "scatter": scatter(CASES["scatter"]),
              "volume": tank(CASES["tank"]), "simulation": simulation(),
              "plate": plate(CASES["plate"]), "timeline": timeline(CASES["timeline"])}
    interior(CASES["interior"])
    (OUT / "probes.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")


if __name__ == "__main__":
    main()

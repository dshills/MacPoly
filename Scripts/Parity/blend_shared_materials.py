"""CPU-only Blender 5.3 acceptance case for blend_materials.py --shared."""
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import sys
import zlib

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: F401
import bpy

root = Path(sys.argv[sys.argv.index("--") + 1])
images = {}


def check(ok, detail):
    if not ok:
        raise RuntimeError(str(detail))


def sha(data):
    return hashlib.sha256(data).hexdigest()


def probe(command, source, *args):
    result = subprocess.run([root / "probe", command, source, *args], check=True,
                            capture_output=True, text=True, timeout=30)
    return json.loads(result.stdout)


def save(label):
    path = root / (label + ".blend")
    check(bpy.ops.wm.save_as_mainfile(filepath=str(path), compress=False) == {"FINISHED"}, label)
    return path


def load(path):
    check(bpy.ops.wm.open_mainfile(filepath=str(path), load_ui=False, use_scripts=False) == {"FINISHED"}, path)
    return bpy.data.objects["Right"].active_material.node_tree


def packed(name, seed, space):
    # Same opaque pattern as MaterialProbe.pixels. Leave only the packed stream.
    def chunk(tag, body):
        return struct.pack(">I", len(body)) + tag + body + struct.pack(">I", zlib.crc32(tag + body))

    rgba = bytes((seed*37+i*(23+k*14)+k*61) % 216 + 20 if k < 3 else 255 for i in range(16) for k in range(4))
    scan = b"".join(b"\0" + rgba[i:i+16] for i in range(0, 64, 16))
    png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 4, 4, 8, 6, 0, 0, 0)) +
           chunk(b"IDAT", zlib.compress(scan)) + chunk(b"IEND", b""))
    path = root / name
    path.write_bytes(png)
    image = bpy.data.images.load(str(path), check_existing=False)
    image.colorspace_settings.name = space
    image.pack()
    images[name] = (sha(png), space, list(rgba))
    path.unlink()
    return image


def slot(sockets, identifier):
    return next(s for s in sockets if s.identifier == identifier)


def create(texture=False):
    mat = bpy.data.materials.new("Packed" if texture else "Shared Grain")
    mat.use_nodes = True
    mat.diffuse_color = (.125, .25, .5, 1)
    mat.roughness = .875
    mat.metallic = .125
    for who in (("Control",) if texture else ("Left", "Right")):
        mesh = bpy.data.meshes.new(who + "Mesh")
        mesh.from_pydata([(-1, -1, 0), (1, -1, 0), (1, 1, 0), (-1, 1, 0)], [], [(0, 1, 2, 3)])
        uv = mesh.uv_layers.new(name="UVMap")
        for loop, xy in zip(uv.data, [(0, 0), (1, 0), (1, 1), (0, 1)], strict=True):
            loop.uv = xy
        mesh.materials.append(mat)
        obj = bpy.data.objects.new(who, mesh)
        bpy.context.scene.collection.objects.link(obj)
    tree = mat.node_tree
    tree.nodes.clear()

    def add(kind, name):
        node = tree.nodes.new("ShaderNode" + kind)
        node.name = name
        return node

    def link(a, out_id, b, in_id):
        tree.links.new(slot(a.outputs, out_id), slot(b.inputs, in_id))

    uv = add("UVMap", "Coordinates")
    uv.uv_map = "UVMap"
    mix = add("Mix", "Color Mix")
    mix.data_type = "RGBA"
    mix.blend_type = "MULTIPLY" if texture else "MIX"
    mix.clamp_factor = True
    mix.clamp_result = False
    slot(mix.inputs, "Factor_Float").default_value = 1 if texture else .25
    slot(mix.inputs, "B_Color").default_value = (.75, .5, .25, 1)
    p = add("BsdfPrincipled", "Surface")
    p.inputs["Base Color"].default_value = (.75, .25, .125, 1)
    p.inputs["Roughness"].default_value = .3125
    p.inputs["Metallic"].default_value = .25
    link(mix, "Result_Color", p, "Base Color")
    link(p, "BSDF", add("OutputMaterial", "Output"), "Surface")
    if texture:
        color, data = add("TexImage", "Pigment"), add("TexImage", "Channels")
        color.image = packed("color.png", 1, "sRGB")
        data.image = packed("data.png", 2, "Non-Color")
        for tex in (color, data):
            tex.interpolation = "Closest"
            link(uv, "UV", tex, "Vector")
        split = add("SeparateColor", "RGB")
        link(color, "Color", mix, "A_Color")
        link(data, "Color", split, "Color")
        link(split, "Green", p, "Roughness")
        link(split, "Blue", p, "Metallic")
        return
    noise = add("TexNoise", "Grain")
    noise.noise_dimensions, noise.noise_type, noise.normalize = "3D", "FBM", True
    for k, v in {"Scale": 3.25, "Detail": 2, "Roughness": .375, "Lacunarity": 2, "Distortion": 0}.items():
        noise.inputs[k].default_value = v
    ramp = add("ValToRGB", "Palette")
    band = ramp.color_ramp
    band.color_mode, band.interpolation = "RGB", "LINEAR"
    band.elements[0].position, band.elements[0].color = .125, (.03125, .125, .25, 1)
    band.elements[1].position, band.elements[1].color = .75, (.875, .5, .125, 1)
    link(uv, "UV", noise, "Vector")
    link(noise, "Fac", ramp, "Fac")
    link(ramp, "Color", mix, "A_Color")
    link(noise, "Fac", p, "Roughness")


def layout(data):
    # Independent oracle for this uncompressed upstream 5.3 fixture only. Follow
    # the block headers and the socket list, never search the blob for a value.
    check(data[:17] == b"BLENDER17-01v0503", "signature")
    blocks = {}
    nodes = {}
    links = []
    i = 17
    active = False
    while i < len(data):
        code, index, address, size, count = struct.unpack_from("<4sIQQQ", data, i)
        i += 32
        if code != b"DATA":
            active = code == b"MA\0\0" and data[i+40:i+55] == b"MAShared Grain\0"
        elif active:
            blocks[address] = i
            if index == 472:
                tree = i
            if index == 467:
                kind = data[i+120:i+184].split(b"\0")[0].decode()
                nodes[kind] = i
            if index == 469:
                links.append(i)
        i += size
    check(len(nodes) == len(links) == 6, "fixture topology")

    def pointer(offset):
        return blocks[struct.unpack_from("<Q", data, offset)[0]]

    def input_socket(kind, name):
        address = struct.unpack_from("<Q", data, nodes[kind] + 16)[0]
        while address:
            s = blocks[address]
            if data[s+24:s+88].split(b"\0")[0].decode() == name:
                return s
            address = struct.unpack_from("<Q", data, s)[0]
        raise ValueError(name)

    ids = {k: struct.unpack_from("<i", data, v+112)[0] for k, v in nodes.items()}
    check(min(ids.values()) > 0 and len(set(ids.values())) == 6, ids)
    fields = {}

    def field(kind, key, offset):
        fields[f"MAShared Grain/node/{ids[kind]}/{key}"] = offset

    noise, ramp, mix = "ShaderNodeTexNoise", "ShaderNodeValToRGB", "ShaderNodeMix"
    scale = input_socket(noise, "Scale")
    rough = input_socket(noise, "Roughness")
    field(noise, "Scale", pointer(scale+240)+4)
    field(noise, "Roughness", pointer(rough+240)+4)
    first = pointer(nodes[ramp]+224)+8
    for n in (0, 1):
        start = first+24*n
        field(ramp, f"stop/{n}/position", start+16)
        for j, c in enumerate("rgb"):
            field(ramp, f"stop/{n}/{c}", start+4*j)
    field(mix, "Factor_Float", pointer(input_socket(mix, "Factor_Float")+240)+4)
    color = pointer(input_socket(mix, "B_Color")+240)
    for j, c in enumerate("rgb"):
        field(mix, "B_Color." + c, color+4*j)

    def at(offset, size=8):
        return data[offset:offset+size]

    duplicate = bytearray(data[tree-32:tree+752])
    struct.pack_into("<Q", duplicate, 8, max(blocks) + 1)
    corruptions = {
        "extraTree": (tree+752, bytes(duplicate), "tree"),
        "wrongTreeOwner": (tree+416, bytes(8), "embedded"),
        "wrongType": (scale+160, struct.pack("<h", 2), "socket"),
        "nanDetail": (pointer(input_socket(noise, "Detail")+240)+4, struct.pack("<f", float("nan")), "finite"),
        "duplicateID": (nodes[ramp]+112, at(nodes[noise]+112, 4), "identifier"),
        "socketAlias": (scale+240, at(rough+240), "socket"),
        "wrongOwner": (links[0]+16, at(links[1]+16), "link"),
        "wrongSocket": (links[0]+32, at(links[1]+32), "link"),
        "badStorage": (nodes[ramp]+224, at(nodes[noise]+224), "storage"),
        "reversedStops": (first+16, struct.pack("<f", .875), "stop"),
        "nan": (pointer(scale+240)+4, struct.pack("<f", float("nan")), "finite"),
    }
    return ids, fields, corruptions


def values(tree):
    grain = next(n for n in tree.nodes if n.type == "TEX_NOISE")
    mix = tree.nodes["Color Mix"]
    stops = tree.nodes["Palette"].color_ramp.elements
    return [grain.inputs["Scale"].default_value, grain.inputs["Roughness"].default_value,
            *(v for stop in stops for v in [stop.position, *stop.color[:3]]),
            slot(mix.inputs, "Factor_Float").default_value, *slot(mix.inputs, "B_Color").default_value[:3]]


def snapshot(expected):
    left, right, control = (bpy.data.objects[k] for k in ("Left", "Right", "Control"))
    mat = left.active_material
    check(left.data != right.data and mat == right.active_material and mat.users == 2, "sharing")
    for obj in (left, right):
        check(len(obj.material_slots) == 1 and obj.material_slots[0].link == "DATA" and
              obj.data.name == obj.name + "Mesh" and obj.data.polygons[0].material_index == 0, "slot")
        tree = obj.active_material.node_tree
        check(values(tree) == expected, (obj.name, values(tree), expected))
        check(all(s.color[3] == 1 for s in tree.nodes["Palette"].color_ramp.elements) and
              slot(tree.nodes["Color Mix"].inputs, "B_Color").default_value[3] == 1, "alpha")
    for name, (digest, space, _) in images.items():
        im = bpy.data.images[name]
        check(sha(bytes(im.packed_file.data)) == digest and im.colorspace_settings.name == space, name)
    result = {}
    for item in (mat, control.active_material):
        tree = item.node_tree
        check(all(link.is_valid and not link.is_muted for link in tree.links), item.name)
        result[item.name] = sorted((l.from_node.bl_idname, l.from_socket.identifier,
                                    l.to_node.bl_idname, l.to_socket.identifier) for l in tree.links)
    return result


def inspect(path, expected):
    data = path.read_bytes()
    ids, fields, _ = layout(data)
    check(ids == original_ids, "node identity")
    native = probe("shared", path)
    inventory = native["inventory"]
    check(inventory["sourceSHA256"] == sha(data), "wrong source")
    controls = {c["path"]: c["value"] for c in inventory["controls"] if c["path"].startswith("MA")}
    check(controls == dict(zip(fields, expected, strict=True)), (controls, expected))
    check(native["users"] == {"Shared Grain": ["Left", "Right"], "Packed": ["Control"]}, native["users"])
    check(native["strictRefused"] and not native["graphs"], "unexpected editable conversion")
    surface = native["materials"]["Shared Grain"]
    check(surface["color"] == [.125, .25, .5, 1] and surface["roughness"] == .875 and
          surface["metallic"] == .25 and not surface["maps"], surface)
    losses = " ".join(inventory["conversionLosses"])
    for phrase in ["base color", "roughness", "Noise", "Color Ramp", "Mix"]:
        check(phrase in losses, losses)
    packed = native["materials"]["Packed"]
    check(native["images"] == 2 and packed["color"] == [.75, .5, .25, 1] and
          packed["roughness"] == packed["metallic"] == 1, packed)
    for key, name in (("base", "color.png"), ("combined", "data.png")):
        image = packed["maps"][key]
        check(image["sha"] == images[name][0] and image["pixels"] == images[name][2], (key, image))
    return inventory


def edit(source, label, values):
    data = source.read_bytes()
    _, fields, _ = layout(data)
    target = root / (label + ".blend")
    wanted = bytearray(data)
    changes = {}
    for (key, offset), value in zip(fields.items(), values, strict=True):
        if struct.unpack_from("<f", data, offset)[0] != value:
            struct.pack_into("<f", wanted, offset, value)
            changes[key] = value
    result = probe("copy", source, target, json.dumps(dict(sourceSHA256=sha(data), values=changes)))
    check("error" not in result, result.get("error"))
    check(source.read_bytes() == data and target.read_bytes() == wanted, "unexpected byte changes")
    check(inspect(target, values) == result, "published inventory")
    check(snapshot_after_load(target, values) == links, "socket links")
    return target


def snapshot_after_load(path, expected):
    load(path)
    return snapshot(expected)


def refuse(path, label, edits, reason, digest=None, target=None):
    data = path.read_bytes()
    target = target or root / "Rejected.blend"
    before = target.read_bytes() if target.exists() else None
    changes = dict(sourceSHA256=digest or sha(data), values=edits)
    error = probe("copy", path, target, json.dumps(changes)).get("error", "")
    check(reason.lower() in error.lower(), (label, error))
    check(path.read_bytes() == data and (target.read_bytes() if target.exists() else None) == before, label)
    refusals[label] = error


def unsupported(path, label, reason):
    inventory = probe("inventory", path)
    check(not any(c["path"].startswith("MA") for c in inventory["controls"]), label)
    diagnostic = next((line for line in inventory["conversionLosses"] if "source-copy" in line.lower()), "")
    check(reason.lower() in diagnostic.lower(), (label, diagnostic))
    refuse(path, label, {scale: 2}, "unknown")
    refusals[label] = diagnostic


def variant(label, reason, mutate):
    tree = load(source)
    mutate(tree)
    unsupported(save(label), label, reason)


check(bpy.app.background and bpy.app.version[:2] == (5, 3), bpy.app.version_string)
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.context.preferences.filepaths.save_version = 0
bpy.context.preferences.filepaths.file_preview_type = "NONE"
create()
create(texture=True)
source = save("Source")
data = source.read_bytes()
original_ids, fields, corruptions = layout(data)
initial = [3.25, .375, .125, .03125, .125, .25, .75, .875, .5, .125, .25, .75, .5, .25]
links = snapshot_after_load(source, initial)
inventory = inspect(source, initial)

# Change every field. Both stops move past the old high stop in a single transaction.
first = [9.5, .6875, .8125, .125, .25, .375, .875, .25, .75, .375, .625, .125, .375, .875]
copy = edit(source, "MacPoly", first)
tree = bpy.data.objects["Right"].active_material.node_tree
tree.nodes["Grain"].inputs["Scale"].default_value = 6.25
tree.nodes["Grain"].name = "Renamed by artist"
tree.nodes["Palette"].color_ramp.elements[1].color = (.875, .25, .75, 1)
slot(tree.nodes["Color Mix"].inputs, "Factor_Float").default_value = .5
artist = first.copy()
artist[0], artist[7:10], artist[10] = 6.25, [.875, .25, .75], .5
check(snapshot(artist) == links, "shared Blender edit")
saved = save("Artist")
check(snapshot_after_load(saved, artist) == links, "artist reopen")
inspect(saved, artist)
last = artist.copy()
last[1] = .5
edit(saved, "Final", last)

refusals = {}
scale, rough, low, high = (list(fields)[i] for i in (0, 1, 2, 6))


def check_duplicate_ids():
    # A second local material can reuse every numeric node ID, including the
    # Noise ID. Only the addressed owner's two slots may see the patch.
    load(source)
    twin = bpy.data.materials["Shared Grain"].copy()
    twin.name = "Twin"
    for who in ("Left", "Right"):
        mesh = bpy.data.objects[who].data.copy()
        mesh.materials[0] = twin
        bpy.context.scene.collection.objects.link(bpy.data.objects.new(who + "Twin", mesh))
    twins = save("Twins")
    shared = probe("inventory", twins)
    paths = {c["path"] for c in shared["controls"] if c["path"].startswith("MA")}
    check(paths == set(fields) | {p.replace("MAShared Grain/", "MATwin/") for p in fields}, paths)
    target = root / "TwinEdit.blend"
    plan = dict(sourceSHA256=shared["sourceSHA256"], values={scale: 7.5})
    result = probe("copy", twins, target, json.dumps(plan))
    check("error" not in result, result.get("error"))
    load(target)
    for who in ("Left", "Right"):
        check(values(bpy.data.objects[who].active_material.node_tree) == [7.5] + initial[1:], who)
        check(values(bpy.data.objects[who + "Twin"].active_material.node_tree) == initial, who + "Twin")


check_duplicate_ids()
refuse(source, "stale", {scale: 1}, "exact source", digest=sha(copy.read_bytes()))
refuse(source, "overwrite", {scale: 1}, "exist", target=copy)
refuse(source, "unknown", {scale: 2, scale+"/other": 3}, "unknown")
refuse(source, "scale", {scale: 1001}, "range")
refuse(source, "roughness", {rough: -.01}, "range")
refuse(source, "color", {list(fields)[-1]: 1.1}, "range")
refuse(source, "crossed", {low: .875}, "stop")
refuse(source, "floatCollision", {low: .5, high: .500000001}, "stop")
for label, (offset, replacement, reason) in corruptions.items():
    damaged = root / (label + ".blend")
    end = offset if label == "extraTree" else offset + len(replacement)
    damaged.write_bytes(data[:offset] + replacement + data[end:])
    unsupported(damaged, label, reason)
variant("driver", "animation", lambda t: t.nodes["Grain"].inputs["Scale"].driver_add("default_value"))
variant("animated", "animation", lambda t: t.nodes["Palette"].color_ramp.elements[0].keyframe_insert("position", frame=1))
variant("muted", "muted", lambda t: setattr(t.nodes["Palette"], "mute", True))
variant("mutedLink", "link", lambda t: setattr(t.links[0], "is_muted", True))
variant("constant", "link", lambda t: t.links.remove(t.nodes["Surface"].inputs["Roughness"].links[0]))
variant("extraConsumer", "link", lambda t: t.links.new(t.nodes["Grain"].outputs["Fac"], t.nodes["Surface"].inputs["IOR"]))
variant("extraNode", "node", lambda t: t.nodes.new("ShaderNodeRGB"))
variant("mixMode", "mix", lambda t: setattr(t.nodes["Color Mix"], "blend_type", "MULTIPLY"))
variant("nonlinear", "ramp", lambda t: setattr(t.nodes["Palette"].color_ramp, "interpolation", "EASE"))
variant("threeStops", "ramp", lambda t: t.nodes["Palette"].color_ramp.elements.new(.5))
variant("noise4D", "noise", lambda t: setattr(t.nodes["Grain"], "noise_dimensions", "4D"))
variant("singleUser", "mesh", lambda t: bpy.data.objects["Right"].data.materials.clear())
variant("wrongUV", "UV", lambda t: setattr(t.nodes["Coordinates"], "uv_map", "Missing"))


def extra_curve(_):
    curve = bpy.data.curves.new("Unexpected", "CURVE")
    curve.materials.append(bpy.data.materials["Shared Grain"])
    bpy.context.scene.collection.objects.link(bpy.data.objects.new("Third", curve))


def override_slot(_):
    s = bpy.data.objects["Left"].material_slots[0]
    s.link = "OBJECT"
    s.material = bpy.data.materials["Packed"]


def reroute_roughness(t):
    rough = t.nodes["Surface"].inputs["Roughness"]
    t.links.remove(rough.links[0])
    t.links.new(t.nodes["Grain"].outputs["Color"], rough)


variant("thirdCurve", "mesh", extra_curve)
variant("overrideSlot", "mesh", override_slot)
variant("alternateLink", "link", reroute_roughness)
variant("materialKeys", "animation", lambda t: bpy.data.materials["Shared Grain"].keyframe_insert("roughness", frame=2))
variant("alpha", "opaque", lambda t: setattr(t.nodes["Palette"].color_ramp.elements[1], "alpha", .5))
variant("hsv", "ramp", lambda t: setattr(t.nodes["Palette"].color_ramp, "color_mode", "HSV"))
variant("clamp", "mix", lambda t: setattr(t.nodes["Color Mix"], "clamp_result", True))
variant("unnormalized", "noise", lambda t: setattr(t.nodes["Grain"], "normalize", False))
variant("missingUV", "UV", lambda t: setattr(bpy.data.objects["Left"].data.uv_layers.active, "name", "Missing"))
check(source.read_bytes() == data, "original archive changed")
report = dict(version=bpy.app.version_string, build=bpy.app.build_hash.decode(), source=sha(data),
              ids=original_ids, links=links, images={k: v[0] for k, v in images.items()},
              controls=len(fields), users=["Left", "Right"], isolatedTwin=True, edits=[initial, first, artist, last],
              refusals=refusals, losses=inventory["conversionLosses"])
(root / "shared.json").write_text(json.dumps(report))
print("SHARED OK", bpy.app.version_string, flush=True)

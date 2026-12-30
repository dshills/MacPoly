"""Author and reopen small editable Principled materials, without rendering."""
import json
from pathlib import Path
import sys

import bpy

root = Path(sys.argv[-1])
source = root / "Brass.blend"
bpy.ops.wm.read_factory_settings(use_empty=True)
outputs = ("ActiveGroup", "InactiveGroup", "Disconnected", "MutedSurface", "Mixed", "MixedDisconnected", "Cycles")
for name in ("Direct", "Glass", "Brass", "IOR", "Glow", "Muted", "Animated", "OtherSocket", "Linked", *outputs):
    bpy.ops.mesh.primitive_cube_add()
    material = bpy.data.materials.new(name)
    if not material.node_tree:
        material.use_nodes = True
    bpy.context.object.data.materials.append(material)
    tree = material.node_tree
    inputs = tree.nodes["Principled BSDF"].inputs
    inputs["Base Color"].default_value = (0.125, 0.25, 0.5, 0.25)
    inputs["Metallic"].default_value = 0.875 if name == "Brass" else 0.125
    inputs["Roughness"].default_value = 0.25 if name == "Direct" else 0.625
    if name in ("Glass", "Direct", "IOR"):
        inputs["IOR"].default_value = 1.75
    if name in ("Glass", "Direct"):
        inputs["Transmission Weight"].default_value = 0.875
    if name == "Glow":
        inputs["Emission Color"].default_value = (0.125, 0.25, 0.5, 1)
        inputs["Emission Strength"].default_value = 2
    if name == "Linked":
        driver = tree.nodes.new("ShaderNodeValue")
        driver.outputs[0].default_value = 1.75
        tree.links.new(driver.outputs[0], inputs["IOR"])
    if name == "Direct":
        continue
    group = bpy.data.node_groups.new(name, "ShaderNodeTree")
    group.interface.new_socket(name="Drive", in_out="OUTPUT", socket_type="NodeSocketFloat")
    if name == "OtherSocket":
        group.interface.new_socket(name="Unused", in_out="OUTPUT", socket_type="NodeSocketFloat")
    signal = group.nodes.new("ShaderNodeValue").outputs[0]
    signal.default_value = 0.25
    if name == "Animated":
        signal.keyframe_insert(data_path="default_value", frame=1)
        signal.default_value = 0.75
        signal.keyframe_insert(data_path="default_value", frame=2)
    output = group.nodes.new("NodeGroupOutput")
    group.links.new(signal, output.inputs[0])
    instance = tree.nodes.new("ShaderNodeGroup")
    instance.node_tree = group
    instance.mute = name == "Muted"
    tree.links.new(instance.outputs[1 if name == "OtherSocket" else 0], inputs["Roughness"])

    if name in outputs:
        material.diffuse_color = (0.75, 0.5, 0.25, 1)
        material.metallic, material.roughness = 0.5, 0.375
        original = tree.nodes["Material Output"]
        if name == "Cycles":
            original.target = "CYCLES"
            continue
        alternate = tree.nodes.new("ShaderNodeOutputMaterial")
        if name.startswith("Mixed"):
            alternate.target = "CYCLES"
        if name not in ("Disconnected", "MixedDisconnected"):
            second = tree.nodes.new("ShaderNodeBsdfPrincipled")
            second.inputs["Base Color"].default_value = (0.125, 0.25, 0.5, 1)
            second.inputs["Metallic"].default_value = 0.125
            second.inputs["Roughness"].default_value = 0.25
            second.inputs["IOR"].default_value = 1.75
            link = tree.links.new(second.outputs[0], alternate.inputs["Surface"])
            link.is_muted = name == "MutedSurface"
        alternate.is_active_output = True
        if name == "ActiveGroup":
            original.is_active_output = True

bpy.ops.wm.save_as_mainfile(filepath=str(source), compress=False)
bpy.ops.wm.open_mainfile(filepath=str(source), use_scripts=False)
values = {}
for obj in bpy.context.scene.objects:
    mat = obj.active_material
    output = mat.node_tree.get_output_node("CYCLES")
    if mat.name in outputs:
        general = mat.node_tree.get_output_node("ALL")
        if mat.name.startswith("Mixed"):
            assert general and general != output
        elif mat.name == "Cycles":
            assert general is None
        else:
            assert general == output
        assert output.is_active_output
        links = output.inputs["Surface"].links
        if mat.name in ("Disconnected", "MixedDisconnected"):
            assert not links
            continue
        if mat.name == "MutedSurface":
            assert links[0].is_muted
            continue
        if mat.name == "Mixed":
            assert links[0].from_node.inputs["IOR"].default_value == 1.75
            assert general.inputs["Surface"].links[0].from_node.inputs["IOR"].default_value == 1.5
            continue
    inputs = output.inputs["Surface"].links[0].from_node.inputs
    rough = inputs["Roughness"]
    if rough.is_linked:
        group = rough.links[0].from_node
        if mat.name in ("OtherSocket", "Muted", "Animated", "Linked"):
            continue
        rough = group.node_tree.nodes["Group Output"].inputs["Drive"].links[0].from_socket
    values[mat.name] = dict(color=list(inputs["Base Color"].default_value[:3]),
                            metal=inputs["Metallic"].default_value, rough=rough.default_value,
                            transmission=inputs["Transmission Weight"].default_value,
                            ior=inputs["IOR"].default_value,
                            glow=[c * inputs["Emission Strength"].default_value
                                  for c in inputs["Emission Color"].default_value[:3]])
(root / "reopened.json").write_text(json.dumps(values))

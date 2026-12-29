"""Author and reopen small editable Principled materials, without rendering."""
import json
from pathlib import Path
import sys

import bpy

root = Path(sys.argv[-1])
source = root / "Brass.blend"
bpy.ops.wm.read_factory_settings(use_empty=True)
for name in ("Direct", "Glass", "Brass", "IOR", "Glow", "Muted", "Animated", "OtherSocket", "Linked"):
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

bpy.ops.wm.save_as_mainfile(filepath=str(source), compress=False)
bpy.ops.wm.open_mainfile(filepath=str(source), use_scripts=False)
values = {}
for obj in bpy.context.scene.objects:
    mat = obj.active_material
    inputs = mat.node_tree.nodes["Principled BSDF"].inputs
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

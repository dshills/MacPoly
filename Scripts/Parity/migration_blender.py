"""Independent author and reader for the Blender 5.3 migration profile."""
import json
import sys
from pathlib import Path

import bpy

mode, directory = sys.argv[sys.argv.index("--")+1:]
root = Path(directory)


def save(name, compress=False):
    bpy.ops.wm.save_as_mainfile(filepath=str(root / (name+".blend")),compress=compress,relative_remap=True)


def author():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.object.armature_add()
    rig = bpy.context.object
    rig.name = "LinkedRig"
    rig.data.name = "ControlBones"
    save("library")
    bpy.ops.wm.read_factory_settings(use_empty=True)
    main = bpy.context.scene
    main.name = "Stage"
    main.frame_end = 20
    bpy.ops.mesh.primitive_cube_add(size=2)
    cube = bpy.context.object
    cube.name = "Controller"
    cube.data.name = "Cage"
    mod = cube.modifiers.new("Refine", "SUBSURF")
    mod.levels = 1
    mod.render_levels = 1
    mod.use_limit_surface = False
    for frame, value in [(1, 0), (11, 2)]:
        cube.location.x = value
        cube.keyframe_insert(data_path="location",index=0,frame=frame)
    cube.animation_data.action.name = "Travel"
    mat = bpy.data.materials.new("Surface")
    if mat.node_tree is None:
        mat.use_nodes = True
    group = bpy.data.node_groups.new("Signal", "ShaderNodeTree")
    group.interface.new_socket(name="Result", in_out="OUTPUT", socket_type="NodeSocketFloat")
    value = group.nodes.new("ShaderNodeValue")
    value.name = "Drive"
    value.outputs[0].default_value = 0.25
    output = group.nodes.new("NodeGroupOutput")
    group.links.new(value.outputs[0],output.inputs[0])
    instance = mat.node_tree.nodes.new("ShaderNodeGroup")
    instance.node_tree = group
    mat.node_tree.links.new(instance.outputs[0],mat.node_tree.nodes.get("Principled BSDF").inputs['Roughness'])
    cube.data.materials.append(mat)
    with bpy.data.libraries.load(str(root / "library.blend"),link=True,relative=True) as (source,dest):
        dest.objects = ["LinkedRig"]
    main.collection.objects.link(dest.objects[0])
    alternate = bpy.data.scenes.new("Alternate")
    alternate.collection.objects.link(cube)
    alternate.frame_end = 40
    script = bpy.data.texts.new("inert.py")
    script.write("from pathlib import Path\nPath("+repr(str(root / "unexpected-autoexec"))+").touch()\n")
    script.use_module = True
    main.frame_set(1)
    save("source")
    save("compressed",True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.mesh.primitive_cube_add(size=2,location=(1,2,3))
    obj = bpy.context.object
    obj.name = "NativeCage"
    mod = obj.modifiers.new("Refine", "SUBSURF")
    mod.levels = mod.render_levels = 1
    mod.use_limit_surface = False
    save("editable")


def examine(name):
    bpy.ops.wm.open_mainfile(filepath=str(root / (name+".blend")),load_ui=False,use_scripts=False)
    cube = bpy.data.objects['Controller']
    stage = bpy.data.scenes['Stage']
    samples = []
    for frame in (1, 4, 6, 8, 11):
        stage.frame_set(frame)
        samples.append(cube.matrix_world.translation.x)
    evaluated = cube.evaluated_get(bpy.context.evaluated_depsgraph_get())
    mat = cube.data.materials[0]
    rough = mat.node_tree.nodes.get("Principled BSDF").inputs['Roughness']
    group = rough.links[0].from_node.node_tree
    output = group.nodes['Group Output'].inputs[0].links[0].from_socket
    report = dict(samples=samples,vertices=len(evaluated.data.vertices),levels=cube.modifiers['Refine'].levels,
                  end=bpy.data.scenes['Alternate'].frame_end,shared=cube in bpy.data.scenes['Alternate'].objects.values(),
                  linkedRig=bpy.data.objects['LinkedRig'].library is not None,
                  bones=len(bpy.data.objects['LinkedRig'].data.bones),signal=output.default_value,
                  action=cube.animation_data.action.name,location=list(cube.matrix_world.translation),
                  script=bpy.data.texts['inert.py'].as_string())
    (root/(name+'.json')).write_text(json.dumps(report,indent=2))
    if name == 'edited':
        cube.modifiers['Refine'].levels = 3
        cube.modifiers["Refine"].render_levels = 3
        output.default_value = 0.375
        save('returned')


if mode == "produce":
    author()
else:
    examine(mode)

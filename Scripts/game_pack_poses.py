"""Render transparent previews of each CC0 rig and motion with Blender 5.3, independently of MacPoly."""
from pathlib import Path
import sys
import zipfile

import bpy
from mathutils import Vector


def light(location, color, energy):
    bpy.ops.object.light_add(type='AREA', location=location)
    key = bpy.context.object
    key.data.energy = energy
    key.data.color = color
    key.data.shape = 'DISK'
    key.data.size = 4
    key.rotation_euler = (Vector((0, 0, 1)) - key.location).to_track_quat('-Z', 'Y').to_euler()


def render_poses(path, pack, rest, include_clips):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 30
    scene.render.engine = "CYCLES"
    scene.cycles.device = 'CPU'
    scene.cycles.samples = 48
    scene.cycles.max_bounces = 1
    scene.cycles.use_denoising = True
    scene.render.film_transparent = True
    scene.render.resolution_x = 196
    scene.render.resolution_y = 148
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "WEBP"
    scene.render.image_settings.color_mode = "RGBA"
    scene.render.image_settings.quality = 78
    scene.world = bpy.data.worlds.new('Fill')
    scene.world.color = (0.64, 0.74, 1.0)
    scene.view_settings.view_transform = 'AgX'
    scene.view_settings.look = 'AgX - Medium High Contrast'
    light((3, -5, 6), (1, .91, .80), 660)
    light((1, 3, 3), (.56, .82, 1), 390)
    light((-3, -2, 2), (.65, .84, 1), 90)
    bpy.ops.object.camera_add()
    camera = scene.camera = bpy.context.object
    camera.data.type = 'ORTHO'
    bpy.ops.import_scene.gltf(filepath=str(path))
    arm = next(obj for obj in scene.objects if obj.type == 'ARMATURE')
    obj = next(obj for obj in scene.objects if obj.type == 'MESH' and obj.name.startswith('Mannequin'))
    body = (.035, .40, .94, 1) if pack == 'ual1' else (.95, .31, .045, 1)
    for material in obj.data.materials:
        color = (.045, .11, .19, 1) if 'joint' in material.name.lower() else body
        shader = next(n for n in material.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
        shader.inputs['Base Color'].default_value = color
        shader.inputs['Roughness'].default_value = .33
    if arm.animation_data:
        for track in arm.animation_data.nla_tracks:
            track.mute = True
    actions = ([None] if rest else []) + (list(bpy.data.actions) if include_clips else [])
    for a in actions:
        arm.data.pose_position = 'POSE' if a else 'REST'
        if a:
            arm.animation_data.action = a
            arm.animation_data.action_slot = a.slots[0]
            fraction = .02 if a.name.startswith(('Walk', 'Sprint', 'Crouch', 'Jog')) else .4
            scene.frame_set(int(a.frame_range[0] + fraction * (a.frame_range[1] - a.frame_range[0])))
        ev = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
        view = Vector((.95, -1, .28) if a else (.35, -1, .20)).normalized()
        rot = (-view).to_track_quat('-Z', 'Y')
        projected = rot.inverted().to_matrix().to_4x4() @ ev.matrix_world
        xyz = list(zip(*[projected @ v.co for v in ev.data.vertices]))
        extents = [max(axis) - min(axis) for axis in xyz]
        center = rot @ Vector([(min(axis) + max(axis)) / 2 for axis in xyz])
        camera.location = center + view * 5
        camera.rotation_euler = rot.to_euler()
        camera.data.ortho_scale = max(extents[0], extents[1] * scene.render.resolution_x / scene.render.resolution_y) * 1.08
        scene.render.filepath = str(path.parent / "poses" / pack / ((a.name if a else rest) + '.webp'))
        bpy.ops.render.render(write_still=True)


folder = Path(sys.argv[sys.argv.index('--') + 1]).resolve()
with zipfile.ZipFile(folder / 'ual2.zip') as archive:
    for slug, member in [('ual2', 'Unreal-Godot/UAL2_Standard.glb'), ('mannequin', 'Female Mannequin/Unreal-Godot/Mannequin_F.glb')]:
        (folder / (slug + '.glb')).write_bytes(archive.read('Universal Animation Library 2[Standard]/' + member))
render_poses(folder / 'ual.glb', 'ual1', 'mannequin', True)
render_poses(folder / 'ual2.glb', 'ual2', None, True)
render_poses(folder / 'mannequin.glb', 'ual2', 'mannequin-female', False)

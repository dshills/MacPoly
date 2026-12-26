"""Measure a mirrored Draw stroke on a six-level cube using Blender 5.3 in background mode."""
import math
import statistics
import time

import bpy
import numpy as np
from mathutils import Vector


def coordinates(obj):
    evaluated = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
    mesh = evaluated.to_mesh()
    xyz = np.empty((len(mesh.vertices), 3), np.float32)
    mesh.vertices.foreach_get("co", xyz.ravel())
    evaluated.to_mesh_clear()
    return xyz


ctx = bpy.context
bpy.ops.ed.undo_push(message="Set up sculpt benchmark")
area = next(a for a in ctx.screen.areas if a.type == "VIEW_3D")
region = next(r for r in area.regions if r.type == "WINDOW")
with ctx.temp_override(area=area, region=region):
    obj = ctx.active_object
    m = obj.modifiers.new("Multires", "MULTIRES")
    for _ in range(6):
        assert bpy.ops.object.multires_subdivide(modifier=m.name, mode="CATMULL_CLARK") == {"FINISHED"}
    m.levels = m.sculpt_levels = 6
    region3d = area.spaces.active.region_3d
    obj.rotation_euler = region3d.view_matrix.inverted().to_euler()
    obj.use_mesh_mirror_x = True
    ctx.view_layer.update()
    matrix = region3d.perspective_matrix @ obj.matrix_world
    data = []
    for i in range(300):
        t = i / 300
        loc = Vector((0.5 * t - 0.08, 0.16 * math.sin(9 * t), 1)).normalized() * 0.84
        projected = matrix @ loc.to_4d()
        mouse = ((1 + projected.x / projected.w) * region.width / 2,
                 (1 + projected.y / projected.w) * region.height / 2)
        data.append(dict(name="", location=loc, mouse=mouse, mouse_event=mouse,
                         pressure=1, size=20, x_tilt=0, y_tilt=0, time=i / 120, is_start=i == 0))
    before = coordinates(obj)
    assert len(before) == 24_578
    times = []
    template = obj.data.copy()
    for trial in range(6):
        # Reset the displacement. No undo or mesh extraction is timed.
        obj.data = template.copy()
        ctx.view_layer.update()
        bpy.ops.object.mode_set(mode="SCULPT")
        sculpt = ctx.scene.tool_settings.sculpt
        brush = sculpt.brush
        settings = sculpt.unified_paint_settings
        brush.stroke_method = "DOTS"
        brush.use_pressure_size = brush.use_pressure_strength = False
        brush.size = settings.size = 20
        brush.strength = settings.strength = 0.01
        brush.use_locked_size = settings.use_locked_size = "SCENE"
        # Scene brush diameter of 0.32 corresponds to a MacPoly radius of 0.16.
        brush.unprojected_size = settings.unprojected_size = 0.32
        start = time.perf_counter()
        status = bpy.ops.sculpt.brush_stroke(stroke=data, override_location=False)
        times.append((time.perf_counter() - start) * 1000)
        assert status == {"FINISHED"}
        bpy.ops.object.mode_set(mode="OBJECT")
        displacement = np.linalg.norm(coordinates(obj) - before, axis=1)
        changed = np.count_nonzero(displacement > 1e-6)
        print("SCULPT", trial, times[-1], changed, displacement.max())
        assert changed > 500
    print("BLENDER", bpy.app.version_string, "SCULPT 300 samples 6 levels, warm median ms", statistics.median(times[1:]))

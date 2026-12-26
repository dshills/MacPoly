"""Measure native projective paint in background Blender. No window or plug-ins required."""
import bpy, math, time, statistics
from mathutils import Vector
import numpy as np

ctx = bpy.context
bpy.ops.object.select_all(action='SELECT')
bpy.ops.object.delete()
bpy.ops.mesh.primitive_plane_add(size=2)
bpy.ops.ed.undo_push(message='Set up paint benchmark')
area = next(a for a in ctx.screen.areas if a.type == 'VIEW_3D')
region = next(r for r in area.regions if r.type == 'WINDOW')
N, size, radius = 2048, 900, 40
image = bpy.data.images.new('Surface', width=N, height=N)
image.generated_color = (.07, .1, .15, 1)
with ctx.temp_override(area=area, region=region):
    # The factory viewport has no live GPU in background mode. Fit the plane to its existing projection.
    inv = area.spaces.active.region_3d.perspective_matrix.inverted()
    plane = ctx.active_object
    for p in plane.data.vertices:
        q = inv @ Vector((p.co.x * size / region.width, p.co.y * size / region.height, .999, 1))
        p.co = q.xyz / q.w
    plane.data.update()
    ctx.view_layer.update()
    bpy.ops.object.mode_set(mode='TEXTURE_PAINT')
    paint = ctx.scene.tool_settings.image_paint
    paint.mode, paint.canvas = 'IMAGE', image
    brush = paint.brush
    # Blender 5.3 stores brush diameter but stroke input samples take a radius.
    brush.size, brush.strength, brush.spacing = radius * 2, 1, 10
    u = paint.unified_paint_settings
    u.size, u.strength = radius * 2, 1
    brush.use_pressure_size = brush.use_pressure_strength = False
    data = []
    for i in range(400):
        t = i / 400
        mouse = (region.width / 2 - 300 + 600 * t, region.height / 2 - 150 * math.sin(t * 9))
        data.append(dict(name='', location=(0,0,0), mouse=mouse, mouse_event=mouse, pressure=1, size=radius,
                         x_tilt=0, y_tilt=0, time=i/120, is_start=(i==0)))
    times = []
    rgba = np.empty((N, N, 4), np.float32)
    image.pixels.foreach_get(rgba.ravel())
    old = rgba[:, :, 0].copy()
    for trial in range(6):
        u.color = brush.color = ((.75, .05, .01) if trial%2 else (.04, .03, .8))
        start = time.perf_counter()
        status = bpy.ops.paint.image_paint(stroke=data)
        times.append((time.perf_counter() - start)*1000)
        assert status == {"FINISHED"}
        image.pixels.foreach_get(rgba.ravel())
        changed = int(np.count_nonzero(rgba[:,:,0] != old))
        print('STROKE', trial, times[-1], changed)
        assert 300_000 < changed < 600_000
        old[:] = rgba[:,:,0]
    print('BLENDER', bpy.app.version_string, N, 'px, 400 input points, projected color, warm median ms', statistics.median(times[1:]))

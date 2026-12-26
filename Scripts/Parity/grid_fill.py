"""Run under Blender --factory-startup --background --python-exit-code 1 --python SCRIPT -- JSON."""
import bmesh
import bpy
import json
from math import cos, sin, tau
from pathlib import Path
import sys

def solve(label, contour, span, offset=0, simple=True, tube=False, timings=None):
    from time import perf_counter_ns
    if timings is None:
        bpy.ops.wm.read_factory_settings(use_empty=True)
    else:
        for ob in list(bpy.data.objects):
            bpy.data.objects.remove(ob,do_unlink=True)
    n = len(contour)
    outer = [(x,y,z-2) if tube else (x*2,y*2,z) for x,y,z in contour]
    faces = [(i, n+i, n+(i+1)%n, (i+1)%n) for i in range(n)]
    mesh = bpy.data.meshes.new("Boundary")
    mesh.from_pydata(contour + outer, [], faces)
    obj = bpy.data.objects.new("Rim",mesh)
    bpy.context.collection.objects.link(obj)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type="EDGE")
    bpy.ops.mesh.select_all(action="DESELECT")
    bm = bmesh.from_edit_mesh(mesh)
    bm.verts.ensure_lookup_table()
    for e in bm.edges:
        if all(v.index < n for v in e.verts):
            e.select_set(True)
    bm.select_history.add(bm.verts[0])
    bmesh.update_edit_mesh(mesh)
    start = perf_counter_ns()
    result = bpy.ops.mesh.fill_grid(span=span,offset=offset,use_interp_simple=simple)
    if timings is not None:
        timings.append((perf_counter_ns() - start) / 1000)
    if result != {"FINISHED"}:
        raise RuntimeError(f"Grid Fill refused {label}")
    bpy.ops.object.mode_set(mode="OBJECT")
    points = [list(v.co) for v in mesh.vertices]
    cap = [list(p.vertices) for p in mesh.polygons if p.index>=n]
    return dict(label=label,span=span,offset=offset,simple=simple,tube=tube,contour=contour,
                added=points[2*n:],quads=cap)

def ring(n):
    return [(cos(i*tau/n),sin(i*tau/n),0.0) for i in range(n)]

def box(w,h):
    return [(x-w/2,-h/2,0.0) for x in range(w)] + [(w/2,y-h/2,0.0) for y in range(h)] + \
        [(w/2-x,h/2,0.0) for x in range(w)] + [(-w/2,h/2-y,0.0) for y in range(h)]

def benchmark():
    from statistics import median
    bpy.ops.wm.read_factory_settings(use_empty=True)
    rows = []
    for n in (16,32,48,64,96,128):
        for phase in (0,1):
            timings = []
            contour = [(1.25*x,y,.43*sin(2*i*tau/n + phase)) for i,(x,y,z) in enumerate(ring(n))]
            label = f"wave{n}-{phase}"
            for _ in range(32):
                row = solve(label,contour,n//4,simple=False,tube=True,timings=timings)
            print(label, "median_us", median(timings[1:]))
            rows.append(row)
    return rows

if "--bench" in sys.argv[sys.argv.index("--")+1:]:
    cases = benchmark()
else:
    wave = [(x,y,0.25*sin(i*tau/6)) for i,(x,y,z) in enumerate(ring(12))]
    cases = [solve("wave",wave,3,tube=True), solve("aligned_rectangle",box(3,2),2), solve("square",box(2,2),2), solve("rectangle",box(3,2),3), solve("tube",ring(8),2,tube=True),
             solve("round",ring(12),3), solve("rounded",ring(12),3,simple=False),
             solve("offset",ring(12),2,1), solve("backwards",ring(12),2,-1),
             solve("sixteen",ring(16),4), solve("sixteen-smooth",ring(16),4,simple=False)]
    # Smooth profiles also exercise unequal widths, uneven rail spacing,
    # varying surface normals and a signed change of the starting corner.
    ellipse = [(1.8*x, .8*y, .14*sin(i*tau/10)) for i,(x,y,z) in enumerate(ring(20))]
    tilted = box(4,4)
    tilted[4] = (2.1, -2, .4)
    cases.extend([solve("wave-smooth",wave,3,simple=False,tube=True),
                  solve("offset-smooth",ring(16),3,-2,simple=False),
                  solve("lifted-corner",tilted,4,simple=False,tube=True),
                  solve("ellipse-smooth",ellipse,5,simple=False,tube=True)])
Path(sys.argv[-1]).write_text("[\n" + ",\n".join("  "+json.dumps(x) for x in cases) + "\n]\n")

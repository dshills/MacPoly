"""Blender reference. Run through spin_profile.sh with the factory profile."""
import json
import math
from pathlib import Path
import statistics
import sys
import time

sys.path.insert(0, str(Path(__file__).parent))
import blender_guard  # noqa: F401,E402
import bmesh  # noqa: E402
import bpy  # noqa: E402

profile = [(r, h, 0) for r, h in [
    (0.65, -1.60), (0.67, -1.54), (0.66, -1.49), (0.56, -1.45),
    (0.56, -1.34), (0.74, -1.15), (0.92, -0.90), (1.04, -0.63),
    (1.10, -0.32), (1.10, -0.14), (1.08, 0.04), (1.02, 0.22),
    (0.92, 0.40), (0.78, 0.56), (0.64, 0.69), (0.48, 0.81),
    (0.40, 0.92), (0.36, 1.05), (0.35, 1.18), (0.36, 1.30),
    (0.40, 1.41), (0.50, 1.49), (0.53, 1.53), (0.53, 1.59), (0.50, 1.60)
]]


def measure(angle, steps):
    ms = []
    for run in range(12):
        mesh = bmesh.new()
        verts = [mesh.verts.new(p) for p in profile]
        edges = [mesh.edges.new(pair) for pair in zip(verts, verts[1:])]
        start = time.perf_counter_ns()
        bmesh.ops.spin(mesh, geom=verts + edges, cent=(0, 0, 0), axis=(0, 1, 0),
                       angle=math.radians(angle), steps=steps, use_merge=abs(angle) == 360,
                       use_duplicate=False)
        mesh.normal_update()
        ms.append((time.perf_counter_ns() - start)/1e6)
        if run == 11:
            print(angle, len(mesh.verts), len(mesh.faces), statistics.median(ms[1:]))
            result = dict(degrees=angle, steps=steps, ms=ms[1:], points=[list(v.co) for v in mesh.verts],
                          edges=len(mesh.edges), faces=len(mesh.faces),
                          boundary=sum(e.is_boundary for e in mesh.edges))
        mesh.free()
    return result


Path(sys.argv[-1]).write_text(json.dumps(dict(version=bpy.app.version_string, profile=profile,
                                             runs=[measure(210, 28), measure(-90, 12), measure(360, 48)])))

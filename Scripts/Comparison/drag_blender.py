"""Headless Blender side of drag.py. Read the evaluated object without a mesh copy."""
import json
from pathlib import Path
import resource
import sys
from time import perf_counter_ns

import bpy

SPLIT_LIMIT_DEG = 0.1


def peak_rss():
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss  # Darwin bytes


def grid(n, dense):
    # Same vertex order, +Y winding and per-corner UVs as pg_mesh_create_plane.
    verts = [(1 + 2 * x / n, 0, -1 + 2 * z / n) for z in range(n + 1) for x in range(n + 1)]
    faces = []
    for z in range(n):
        for x in range(n):
            i = z * (n + 1) + x
            faces.append((i, i + n + 1, i + n + 2, i + 1))
    mesh = bpy.data.meshes.new("Grid")
    mesh.from_pydata(verts, [], faces)
    uv = mesh.uv_layers.new()
    normals = []
    for loop in mesh.loops:
        x, _, z = verts[loop.vertex_index]
        right = dense and (loop.index // 4) % n >= n // 2
        uv.uv[loop.index].vector = ((x - 1) / 2 + (0.25 if right else 0), (z + 1) / 2)
        if dense:
            # Authored tilt stays off the moving patch. Blender stores it in
            # local frames which rotate when the vertex moves on that patch.
            flat = n//4 <= (loop.index // 4) % n < 3*n//4
            normals.append((0, 1, 0) if flat else (0.6 if right else -0.6, 0.8, 0))
    if dense:
        for edge in mesh.edges:
            edge.use_seam = all(verts[i][0] == 2 for i in edge.vertices)
        for face in mesh.polygons:
            face.use_smooth = True
        mesh.normals_split_custom_set(normals)
    mesh.update()
    obj = bpy.data.objects.new("Grid", mesh)
    bpy.context.collection.objects.link(obj)
    mirror = obj.modifiers.new("Mirror", 'MIRROR')
    mirror.use_axis = (True, False, False)
    mirror.use_mirror_merge = False
    sub = obj.modifiers.new("Subdivision", 'SUBSURF')
    sub.levels = 1
    sub.use_custom_normals = dense
    sub.boundary_smooth = 'ALL'
    sub.uv_smooth = 'NONE'
    sub.use_limit_surface = False
    array = obj.modifiers.new("Array", 'ARRAY')
    array.count = 2
    array.use_relative_offset = False
    array.use_constant_offset = True
    array.constant_offset_displace = (8, 0, 0)
    array.use_merge_vertices = False
    return obj


def surface(mesh):
    uv = mesh.uv_layers.active.uv
    return dict(positions=[list(v.co) for v in mesh.vertices],
                faces=[dict(v=list(f.vertices), normal=list(f.normal),
                            uv=[list(uv[i].vector) for i in f.loop_indices]) for f in mesh.polygons])


def verify_dense(mesh, n, folder, axis):
    """Compare the final native and Blender surfaces after the last RSS sample."""
    import numpy as np

    def require(value, message):
        if not value:
            raise ValueError(message)

    def get(domain, field, width=1, dtype=np.float32):
        a = np.empty((len(domain), width), dtype=dtype)
        domain.foreach_get(field, a.ravel())
        return a

    # The four disjoint sheets occupy [-3,-1], [1,3], [5,7], [9,11].
    # The slide and smoothed boundary move less than half a refined cell.
    # Recover lattice identities from geometry alone, never from UVs or flags.
    side = 2*n + 1
    nv, nf = 4*side**2, 16*n*n
    require(mesh.has_custom_normals, "Blender discarded custom normals")
    require(len(mesh.vertices) == nv and len(mesh.polygons) == nf and
            np.all(get(mesh.polygons, "loop_total", dtype=np.int32) == 4), "Unexpected Blender topology")

    def order(xyz, loops):
        require(np.isfinite(xyz).all() and loops.max() < nv and loops.min() >= 0, "Invalid coordinate or index")
        sheet = np.rint((xyz[:, 0] + 2) / 4).astype(np.int32)
        x = np.rint((xyz[:, 0] + 3 - 4*sheet) * n).astype(np.int32)
        z = np.rint((xyz[:, 2] + 1) * n).astype(np.int32)
        require(x.min() >= 0 and z.min() >= 0 and max(x.max(), z.max()) < side, "Off-grid vertex")
        key = (sheet * side + z) * side + x
        vertices = np.argsort(key)
        require(np.array_equal(key[vertices], np.arange(nv)), "Missing or duplicate grid vertex")
        cells = key[loops].reshape(nf, 4)
        start = cells.argmin(axis=1)
        first = cells.min(axis=1)
        faces = np.argsort(first)
        corners = 4*faces[:, None] + (start[faces, None] + np.arange(4)) % 4
        base = first[faces]
        require(np.all(np.diff(base) > 0) and np.all(base % side < side - 1) and
                np.all(base // side % side < side - 1), "Missing or duplicate cell")
        require(np.array_equal(key[loops[corners]], base[:, None] + [0, side, side+1, 1]),
                "Connectivity or winding changed")
        return vertices, faces, corners.ravel()

    xyz = get(mesh.vertices, "co", 3)
    loops = get(mesh.loops, "vertex_index", dtype=np.int32).ravel()
    vertices, faces, corners = order(xyz, loops)
    reference = xyz[vertices]
    geometric = get(mesh.polygons, "normal", 3)[faces]
    uv = get(mesh.uv_layers.active.uv, "vector", 2)[corners]
    split = get(mesh.corner_normals, "vector", 3)[corners]
    # Require the two authored bands and the neutral central patch. This
    # would fail even if both tools silently regenerated flat normals.
    # Columns are sorted by lattice position. A mirror swaps the two outer
    # bands but preserves the extent of the neutral middle half.
    tilted = np.ones((4, 2*n, 2*n, 4), dtype=bool)
    tilted[:, :, n//2:3*n//2, :] = False
    tilted = tilted.ravel()
    require(np.array_equal(np.abs(split[:, 0]) > 0.5, tilted), "Incorrect authored split-normal bands")
    # A frozen neutral band used to pass the slide and fail the lift. Check
    # independently that the reference actually exercises this distinction.
    central = split[~tilted]
    rest_angles = np.degrees(np.arctan2(np.hypot(central[:, 0], central[:, 2]), central[:, 1]))
    moved = int((rest_angles > SPLIT_LIMIT_DEG).sum())
    require((moved > 0) == (axis == 1), "Unexpected neutral-band normal response")
    seam = get(mesh.edges, "use_seam", dtype=np.bool_).ravel()
    flags = seam[get(mesh.loops, "edge_index", dtype=np.int32).ravel()[corners]]
    # Both sides of every seam must have the flag and separate atlas coordinates.
    expected = np.zeros((4, 2*n, 2*n, 4), dtype=bool)
    expected[:, :, n-1, 2] = expected[:, :, n, 0] = True
    require(seam.sum() == 8*n and np.array_equal(flags, expected.ravel()), "Incorrect Blender seam edges")
    atlas = uv.reshape(4, 2*n, 2*n, 4, 2)
    require(np.allclose(np.sort(atlas[:, :, [n-1, n], [2, 0], 0], axis=-1),
                        [0.5, 0.75], rtol=0, atol=1e-5), "Collapsed UV islands")

    def error(a, b):
        return float(np.linalg.norm(a-b, axis=1).max())

    # Read the stack capture after drag.py has required byte-identical scene
    # and stack captures. Memmap avoids a second in-memory file copy.
    path = folder / "stack.json.bin"
    offset = 0

    def read(dtype, shape):
        nonlocal offset
        a = np.memmap(path, mode="r", dtype=dtype, offset=offset, shape=shape)
        offset += a.nbytes
        return a

    points = read("<f8", (nv, 3))
    normals = read("<f4", (nf, 3))
    indices = read("<u4", (4*nf,))
    seams = read("u1", (4*nf,))
    uvs = read("<f4", (4*nf, 2))
    splits = read("<f4", (4*nf, 3))
    require(offset == path.stat().st_size, "Wrong capture length")
    v, f, c = order(points, indices)
    require(np.array_equal(seams[c], flags), "Native seam flag mismatch")
    native = splits[c]
    require(np.all(np.abs(np.linalg.norm(native, axis=1)-1) < 1e-4) and
            np.all(np.abs(np.linalg.norm(split, axis=1)-1) < 1e-4), "Invalid split normals")
    angle = float(np.degrees(np.arctan2(np.linalg.norm(np.cross(native, split), axis=1),
                                         (native*split).sum(axis=1))).max())
    result = dict(vertices=nv, faces=nf, corners=4*nf, seams=int(seam.sum()), winding_errors=0,
                  tilted_split_corners=int(tilted.sum()), moved_neutral_corners=moved,
                  max_neutral_tilt_deg=float(rest_angles.max()),
                  max_position_error=error(points[v], reference), max_uv_error=error(uvs[c], uv),
                  max_normal_error=error(normals[f], geometric), max_split_angle_deg=angle)
    result["equal"] = (result["max_position_error"] <= 1e-5 and result["max_uv_error"] <= 1e-5 and
                       result["max_normal_error"] <= 1e-4 and angle <= SPLIT_LIMIT_DEG)
    return result


def run(gesture, folder):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if bpy.app.version[:2] != (5, 3) or bpy.context.scene.render.threads != 1:
        raise RuntimeError("Expected Blender 5.3 with -t 1")
    n, axis = gesture["n"], gesture["axis"]
    dense = gesture.get("dense", False)
    obj = grid(n, dense)
    center = obj.data.vertices[len(obj.data.vertices) // 2]
    origin = center.co.copy()
    setup = peak_rss()
    samples = []
    for offset in gesture["offsets"]:
        target = origin.copy()
        target[axis] += offset
        start = perf_counter_ns()
        center.co = target
        obj.data.update()
        edited = perf_counter_ns()
        deps = bpy.context.evaluated_depsgraph_get()
        mesh = obj.evaluated_get(deps).data
        end = perf_counter_ns()
        peak = peak_rss()
        probe = min(mesh.vertices, key=lambda v: (v.co - origin).length_squared).co[axis] - origin[axis]
        samples.append(dict(ms=(end - start) / 1e6, edit_ms=(edited - start) / 1e6, peak_bytes=peak,
                            cage_faces=len(obj.data.polygons), vertices=len(mesh.vertices),
                            faces=len(mesh.polygons), probe=probe))
    result = dict(version=bpy.app.version_string, build=bpy.app.build_hash.decode(),
                  threads=bpy.context.scene.render.threads, setup_peak_bytes=setup, samples=samples)
    if dense:
        result["checks"] = verify_dense(mesh, n, folder, axis)
    else:
        result["surface"] = surface(mesh)
    return result


if __name__ == "__main__":
    source, output = map(Path, sys.argv[sys.argv.index("--") + 1:])
    output.write_text(json.dumps(run(json.loads(source.read_text()), source.parent), allow_nan=False))

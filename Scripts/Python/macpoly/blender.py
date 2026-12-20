"""Explicit, geometry-only Blender bridges. Importing this module has no side effects."""
from __future__ import annotations
from typing import Any
from . import Mesh


def from_object(obj: Any, *, meters_per_unit: float = 1.0) -> Mesh:
    """Bake one Blender mesh into metre-space Y-up world coordinates."""
    if obj.type != "MESH" or meters_per_unit <= 0:
        raise ValueError("Expected a Blender mesh and a positive scene scale")
    matrix = obj.matrix_world
    flip = matrix.to_3x3().determinant() < 0
    points = []
    for vertex in obj.data.vertices:
        x, y, z = matrix @ vertex.co
        points.append((meters_per_unit*x, meters_per_unit*z, -meters_per_unit*y))
    faces = [tuple(reversed(f.vertices)) if flip else tuple(f.vertices) for f in obj.data.polygons]
    return Mesh(points, faces)


def to_object(mesh: Mesh, name: str, collection: Any, *, meters_per_unit: float = 1.0) -> Any:
    """Create a new Blender object in a specific collection without executing operators."""
    import bpy
    if meters_per_unit <= 0:
        raise ValueError("Expected a positive scene scale")
    data = bpy.data.meshes.new(name)
    obj = None
    try:
        points = [(x/meters_per_unit, -z/meters_per_unit, y/meters_per_unit) for x,y,z in mesh.positions]
        data.from_pydata(points, [], mesh.faces)
        if data.validate():
            raise ValueError("Blender rejected one or more polygons")
        data.update()
        obj = bpy.data.objects.new(name, data)
        collection.objects.link(obj)
        return obj
    except Exception:
        if obj is not None:
            bpy.data.objects.remove(obj, do_unlink=True)
        bpy.data.meshes.remove(data)
        raise

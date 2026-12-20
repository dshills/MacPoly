"""Geometry-only adapter smoke in a factory Blender process."""
from pathlib import Path
import sys
import bpy
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Python"))
from macpoly import Client, Transaction
from macpoly.blender import from_object, to_object

binary, source, work = map(Path, sys.argv[-3:])
obj = bpy.context.active_object
obj.location = (2,3,4)
obj.scale = (-1,2,3)
bpy.context.view_layer.update()
original = from_object(obj)
tx = Transaction("Imported Blender mesh")
handle = tx.add("Imported", mesh=original)
dest = work / "via-blender.macpoly"
client = Client(binary)
client.run(source, tx, output=dest)
loaded = client.mesh(dest, handle)
if original != loaded:
    raise ValueError("Geometry changed through native package")
recreated = to_object(loaded, "Recreated", bpy.context.collection)
if from_object(recreated) != original:
    raise ValueError("Geometry changed in Blender")
print("Q31 Blender mesh adapter has matching transformed positions and polygon winding")

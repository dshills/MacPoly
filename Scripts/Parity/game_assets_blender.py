"""Check exported game assets with Blender's own importers.

1. MACPOLY_ASSET_DIR=<dir> xcrun xctest PolyExchangeTests.xctest   (writes the fixtures)
2. Blender --background --factory-startup --python-exit-code 1 --python game_assets_blender.py -- <dir>

Expected values are derived from the fixtures' authored numbers, not from MacPoly's readers.

A crash inside Blender ends the process with the signal number as its exit code and
no system dialog. Treat 4, 6, 8, 10 or 11 as a failed check of the exported file.
"""
import ctypes

libc = ctypes.CDLL(None)
libc.signal.argtypes = [ctypes.c_int, ctypes.c_void_p]
libc.signal.restype = ctypes.c_void_p
for number in (4, 6, 8, 10, 11):
    libc.signal(number, ctypes.cast(libc._exit, ctypes.c_void_p))

import math
import sys
from pathlib import Path

import bpy

folder = Path(sys.argv[sys.argv.index("--") + 1])
checks = 0


def close(actual, expected, what, tolerance=1e-3):
    global checks
    checks += 1
    limit = tolerance * max(1.0, abs(expected))
    assert abs(actual - expected) <= limit, f"{what}: {actual} is not {expected}"


def vector(actual, expected, what, tolerance=1e-3):
    for axis, a, b in zip("xyz", actual, expected):
        close(a, b, f"{what}.{axis}", tolerance)


def fresh():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def lights():
    fresh()
    bpy.ops.import_scene.gltf(filepath=str(folder / "lights.glb"))
    sun, bulb, lamp = (bpy.data.objects[n] for n in ("Sun", "Bulb", "Lamp"))
    assert [o.data.type for o in (sun, bulb, lamp)] == ["SUN", "POINT", "SPOT"]
    # Blender is Z up: (x, y, z) arrives as (x, -z, y).
    vector(bulb.matrix_world.translation, (1, -3, 2), "bulb position")
    vector(-sun.matrix_world.col[2].xyz, (0, 0, -1), "sun direction")
    close(sun.data.energy, 1366 / 683, "sun W/m2")
    close(bulb.data.energy, 100 * 4 * math.pi / 683, "bulb W")
    vector(bulb.data.color, (1, 0.5, 0.25), "bulb color")
    close(lamp.data.energy, 50 * 4 * math.pi / 683, "lamp W")
    close(lamp.data.spot_size, math.pi / 2, "lamp full cone")
    close(lamp.data.spot_blend, 1 - 20 / 45, "lamp blend")

    fresh()
    bpy.ops.import_scene.gltf(filepath=str(folder / "lights_calibrated.glb"))
    # Watts must come back as the same watts.
    close(bpy.data.objects["Sun"].data.energy, 100, "calibrated sun W/m2")
    close(bpy.data.objects["Bulb"].data.energy, 100, "calibrated bulb W")


lights()
print(f"GAME ASSETS OK {checks} checks in Blender {bpy.app.version_string}")

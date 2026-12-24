"""Builds a stool. Give a number of legs to get something other than three."""
import math
import sys

import macpoly

legs = int(sys.argv[1]) if len(sys.argv) > 1 else 3
front = 2.0  # meters from the middle of the scene, toward you

with macpoly.script("Make a stool", needs=["document.edit", "mesh.read", "mesh.edit", "material.edit", "modifier.edit"]) as scene:
    oak = scene.add_material("Oak", base_color=(0.62, 0.42, 0.24, 1), roughness=0.55, surface_pattern="woodGrain")

    seat = scene.add("Seat", "cylinder", position=(0, 0.46, front), size=(0.36, 0.04, 0.36))
    points, faces = seat.mesh.read()
    top = max(range(len(faces)), key=lambda i: sum(points[p][1] for p in faces[i]) / len(faces[i]))
    seat.mesh.inset(0.027, faces=[top])
    seat.mesh.extrude(-0.008, target="result")
    seat.modifiers.bevel(width=0.004, segments=3)
    seat.set_material(oak)
    parts = [seat]

    for number in range(legs):
        turn = 2 * math.pi * number / legs
        x, z = math.cos(turn), math.sin(turn)
        lean = math.radians(8)
        leg = scene.add(f"Leg {number + 1}", "cylinder", position=(0.14 * x, 0.22, front + 0.14 * z), size=(0.028, 0.45, 0.028),
                        rotation=(z * math.sin(lean / 2), 0, -x * math.sin(lean / 2), math.cos(lean / 2)))
        leg.set_material(oak)
        parts.append(leg)
    scene.selection = parts
    print(f"Made a stool with {legs} legs")

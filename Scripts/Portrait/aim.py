"""Edit the scan study's separate optical parts using the public MacPoly bridge."""
from math import asin, atan2, degrees, hypot

import macpoly


def fit_eye(scene, side, *, center=None, radius=None, target=None, pupil=None):
    """Use millimeters in the study's head space. Fit before aiming."""
    pivot = scene.find(side + " gaze")
    if center is not None:
        pivot.place(position=[x / 1000 for x in center])
    if radius is not None:
        if radius <= 0:
            raise ValueError("Expected a positive globe radius")
        pivot.place(scale=[radius / 14.4] * 3)
    if target is not None:
        x, y, z = [t - 1000 * p for t, p in zip(target, pivot.read()["translation"])]
        if z <= 0:
            raise ValueError("Choose a target in front of both eyes")
        pitch = -degrees(asin(y / hypot(x, y, z)))
        pivot.place(degrees=[pitch, degrees(atan2(x, z)), 0])
    if pupil is not None:
        if not 1 <= pupil <= 3.6:
            raise ValueError("Use a pupil radius between 1 and 3.6 mm")
        scene.find(side + " pupil").place(scale=[pupil / 2.18, pupil / 2.18, 1])


with macpoly.script("Warm irises, side glance", needs=[
    "document.read", "document.edit", "material.read", "material.edit"
]) as scene:
    for side in ("Right", "Left"):
        fit_eye(scene, side, target=[325, -6, 1200], pupil=2.75)
    scene.find_material("Iris").set(base_color=[0.35, 0.17, 0.08, 1])

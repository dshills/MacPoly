"""CPU-only Hypercar wheel regression. Run with python3 Scripts/Parity/hypercar_wheels.py."""
import json
import math
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
PACKAGE = ROOT / "Examples/HypercarStudioReveal.macpoly"
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "Scripts/examples"))
from scenes import HypercarStudioReveal as car


class Capture:
    """Collect the real generator inputs without launching MacPoly or rendering."""
    def __init__(self):
        self.parts, self.materials = {}, {}

    def tool(self, *args, **kwargs):
        pass

    def material(self, name, *args, **kwargs):
        self.materials[name] = kwargs

    def mesh(self, name, mesh, slots, at=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
        if name.startswith(("Wheel_", "Brake_")) or name == "Underside":
            mesh.clean()
            self.parts[name] = mesh, slots, at, rot, scale

    def instance(self, source, name, at, rot=(0, 0, 0), scale=(1, 1, 1)):
        if source in self.parts:
            self.parts[name] = (*self.parts[source][:2], at, rot, scale)


def main():
    scene = Capture()
    car.build(scene)
    objects = {obj["name"]: obj for obj in json.loads((PACKAGE / "scene.json").read_text())["objects"]}
    materials = {p.stem: json.loads(p.read_text()) for p in (PACKAGE / "materials").glob("*.json")}
    errors = []

    def check(ok, reason):
        if not ok:
            errors.append(reason)

    for corner, spin in zip(("FL", "FR", "RL", "RR"), (18, 40, -9, 62)):
        front = corner[0] == "F"
        roll = -90 if corner[1] == "L" else 90
        for part, angle in (("Wheel", spin), ("Brake", 90 if front else -90)):
            name = f"{part}_{corner}"
            _, slots, at, rot, scale = scene.parts[name]
            obj = objects[name]
            t = obj["transform"]
            check(tuple(rot) == (0, angle, roll), f"{name} generator axle or spin")
            # Quaternion xyzw for Rz(roll) Ry(angle). Both signs describe the same rotation.
            y, z = map(math.radians, (angle / 2, roll / 2))
            q = (-math.sin(z)*math.sin(y), math.cos(z)*math.sin(y),
                 math.sin(z)*math.cos(y), math.cos(z)*math.cos(y))
            check(min(math.dist(t["rotation"], [sign*x for x in q]) for sign in (-1, 1)) < 1e-7,
                  f"{name} packaged rotation")
            check(math.dist(at, t["translation"]) < 1e-7 and math.dist(scale, t["scale"]) < 1e-7,
                  f"{name} packaged position or scale")
            check(obj["meshID"] == objects[f"{part}_FL"]["meshID"], f"{name} unlinked mesh")
            check([materials[key]["name"] for key in obj["materialSlots"]] == slots,
                  f"{name} packaged material slots")

    wheel, slots, *_ = scene.parts["Wheel_FL"]
    rim = materials[objects["Wheel_FL"]["materialSlots"][1]]
    check(slots[1] == "ForgedBrushedRim" and rim["doubleSided"] and scene.materials[slots[1]].get("doubleSided"),
          "Rim must be double-sided in the generator and package")
    keys = {tuple(sorted(wheel.points[i] for i in face)) for face in wheel.faces}
    check(len(keys) == len(wheel.faces), f"Wheel has {len(wheel.faces) - len(keys)} duplicate faces")
    barrel = [[wheel.points[i][1] for i in f] for f, s in zip(wheel.faces, wheel.slots) if s == 1]
    check(any(min(ys) < 0 < max(ys) for ys in barrel), "Missing rim barrel")

    # The tray spans both axles. Local wheel Y points outwards on either side.
    under = scene.parts["Underside"][0]
    tray = [list(zip(*(under.points[i] for i in face))) for face in under.faces]
    width = max(abs(x) for xs, _, zs in tray if min(zs) <= -1.32 and max(zs) >= 1.32 for x in xs)
    inner = min(p[1] for p in wheel.points)
    gaps = [abs(at[0]) + inner*scale[1] - width
            for name, (_, _, at, _, scale) in scene.parts.items() if name.startswith("Wheel_")]
    check(min(gaps) > 0, f"Undertray clearance {min(gaps)*1000:.3f} mm")

    brake = scene.parts["Brake_FL"][0]

    def axial(slot):
        return [brake.points[i][1] for f, s in zip(brake.faces, brake.slots) if s == slot for i in f]

    rotor, caliper, label = map(axial, (0, 1, 3))
    gap = min(caliper) - max(rotor)
    check(gap > 0, f"Rotor to caliper clearance {gap*1000:.3f} mm")
    check(abs(min(label) - max(caliper)) < 1e-7, "Brake lettering must sit on the caliper")
    if errors:
        raise SystemExit("\n".join(errors))
    print(f"Hypercar passes for all four wheels. Minimum tray clearance {min(gaps)*1000:.3f} mm, "
          f"rotor to caliper {gap*1000:.3f} mm.")


if __name__ == "__main__":
    main()

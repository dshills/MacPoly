"""One good build of each brief, in build_steps, and broken ones that must fail on what is wrong with them."""
import base64
import math
import struct


class Build:
    def __init__(self):
        self.steps = []

    def material(self, name, color, **settings):
        self.steps.append({"op": "material.add", "name": name, "settings": {"baseColor": [*color, 1], "roughness": 0.7, **settings}})

    def wear(self, name, material):
        self.steps.append({"op": "material.assign", "id": name, "materialID": material})

    def shape(self, name, material, size, at, kind="cube", turn=None):
        # A ring keeps its circle in "size", so an oval one is scaled from its first size.
        ring = kind == "torus"
        self.steps.append({"op": "object.add", "name": name, "primitive": kind, **({} if ring else {"size": list(size)})})
        self.steps.append({"op": "object.transform", "id": name, "translation": list(at), **({"degrees": list(turn)} if turn else {}),
                           **({"scale": [size[0] / 2.5, size[1] / 0.5, size[2] / 2.5]} if ring else {})})
        self.wear(name, material)

    def mesh(self, name, material, points, faces, at=(0, 0, 0)):
        def pack(code, numbers): return base64.b64encode(struct.pack(f"<{len(numbers)}{code}", *numbers)).decode()
        self.steps.append({"op": "mesh.add", "name": name, "positions": pack("d", [v for p in points for v in p]),
                           "counts": pack("I", [len(f) for f in faces]), "indices": pack("I", [i for f in faces for i in f])})
        self.steps.append({"op": "object.transform", "id": name, "translation": list(at)})
        self.wear(name, material)

    def turned(self, name, material, outline, at=(0, 0, 0), around=32):
        """A closed body from (radius, height) points, that go up the outside and come down the inside or end on the axis."""
        points = [(r * math.sin(2 * math.pi * i / around), h, r * math.cos(2 * math.pi * i / around)) for r, h in outline for i in range(around)]
        faces = [(k * around + i, k * around + (i + 1) % around, (k + 1) * around + (i + 1) % around, (k + 1) * around + i) for k in range(len(outline) - 1) for i in range(around)]
        last = (len(outline) - 1) * around
        faces += [tuple(reversed(range(around))), tuple(range(last, last + around))]
        self.mesh(name, material, points, faces, at)

    def block(self, name, material, low, high, at=(0, 0, 0)):
        """A box with its origin where at is."""
        points = [(x, y, z) for x in (low[0], high[0]) for y in (low[1], high[1]) for z in (low[2], high[2])]
        self.mesh(name, material, points, [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)], at)


WOOD, IRON = (0.5, 0.3, 0.15), (0.3, 0.3, 0.32)


def crate(back=0.04, size=1, lift=0, name="Panels", top=None):
    b = Build()
    b.material("Pine", WOOD)
    half, bar = size / 2, 0.1
    b.shape(name, "Pine", (size - 2 * back, size - 2 * back - (top or 0), size - 2 * back), (0, half + lift - (top or 0) / 2, 0))
    for axis in range(3):
        for s in (-1, 1):
            for t in (-1, 1):
                long = [bar] * 3
                long[axis] = size
                at = [0, half + lift, 0]
                for i, sign in zip([i for i in range(3) if i != axis], (s, t)):
                    at[i] += sign * (half - bar / 2)
                b.shape(f"Frame {'xyz'[axis]} {'-+'[s > 0]}{'-+'[t > 0]}", "Pine", long, at)
    return b.steps


def mug(wall=0.004, floor=0.006, room=0.03, side=1):
    b = Build()
    b.material("Glazed clay", (0.8, 0.8, 0.75))
    b.turned("Mug body", "Glazed clay", [(0.043, 0), (0.043, 0.1), (0.043 - wall, 0.1), (0.043 - wall, floor)])
    for y, end in ((0.025, "lower"), (0.075, "upper")):
        b.shape(f"Handle {end}", "Glazed clay", (room + 0.009, 0.008, 0.012), (side * (0.042 + (room + 0.009) / 2), y, 0))
    b.shape("Handle grip", "Glazed clay", (0.008, 0.058, 0.012), (side * (0.043 + room + 0.004), 0.05, 0))
    return b.steps


def barrel(belly=0.33, hoops=(0.15, 0.75), metal=1, lid=0.9):
    b = Build()
    b.material("Oak", WOOD)
    b.material("Iron", IRON, metallic=metal)
    def wide(h): return 0.27 + (belly - 0.27) * (1 - (2 * h / 0.9 - 1) ** 2)
    outline = [(wide(0.9 * i / 12), 0.9 * i / 12) for i in range(13)]
    b.turned("Barrel body", "Oak", outline if lid == 0.9 else outline + [(0.24, 0.9), (0.24, lid)])
    for i, h in enumerate(hoops):
        b.turned(f"Hoop {i + 1}", "Iron", [(wide(h - 0.02) - 0.01, h - 0.02), (wide(h - 0.02) + 0.006, h - 0.02), (wide(h + 0.02) + 0.006, h + 0.02), (wide(h + 0.02) - 0.01, h + 0.02)])
    return b.steps


def chair(seat=0.46, legs=4, back=-1, gap=0, bar=None):
    b = Build()
    b.material("Beech", WOOD)
    b.shape("Seat", "Beech", (0.44, 0.03, 0.44), (0, seat - 0.015, 0))
    for i in range(legs):
        x, z = (-1, 1)[i % 2] * 0.195, (-1, 1)[i // 2] * 0.195
        b.shape(f"Leg {i + 1}", "Beech", (0.04, seat - 0.03 - gap, 0.04), (x, (seat - 0.03 - gap) / 2, z))
    for x in (-1, 1):
        b.shape(f"Back post {'left' if x < 0 else 'right'}", "Beech", (0.04, 0.46, 0.03), (x * 0.195, seat + 0.23, back * 0.2))
    b.shape("Back board", "Beech", (0.42, 0.14, 0.02), (0, seat + 0.37, back * 0.2))
    if bar:
        b.shape("Bar", "Beech", (0.4, 0.03, 0.03), (0, bar, 0.195))
    return b.steps


def table(kind="cylinder", foot=0.5, column=0.1, gap=0):
    b = Build()
    b.material("Walnut", WOOD)
    b.shape("Table top", "Walnut", (1, 0.03, 1), (0, 0.725, 0), kind)
    b.shape("Column", "Walnut", (column, 0.67 - gap, column), (0, 0.04 + (0.67 - gap) / 2, 0), "cylinder")
    b.shape("Foot", "Walnut", (foot, 0.04, foot), (0, 0.02, 0), "cylinder")
    return b.steps


def lantern(clear=True, glow=5, handle=0.05, flame=0):
    b = Build()
    b.material("Black iron", IRON, metallic=1)
    b.material("Glass", (0.9, 0.95, 1), **({"transmission": 1, "alphaMode": "blend"} if clear else {}))
    b.material("Flame", (1, 0.6, 0.2), emissive=[glow, glow * 0.5, glow * 0.1])
    b.shape("Lantern base", "Black iron", (0.18, 0.02, 0.18), (0, 0.01, 0))
    b.shape("Lantern roof", "Black iron", (0.18, 0.06, 0.18), (0, 0.27, 0), "cylinder")
    for x in (-1, 1):
        for z in (-1, 1):
            b.shape(f"Post {'left' if x < 0 else 'right'} {'back' if z < 0 else 'front'}", "Black iron", (0.012, 0.22, 0.012), (x * 0.07, 0.13, z * 0.07))
        b.shape(f"Side pane {'left' if x < 0 else 'right'}", "Glass", (0.004, 0.22, 0.13), (x * 0.07, 0.13, 0))
        b.shape(f"{'Front' if x > 0 else 'Back'} pane", "Glass", (0.13, 0.22, 0.004), (0, 0.13, x * 0.07))
    b.shape("Candle flame", "Flame", (0.03, 0.08, 0.03), (flame, 0.06, 0), "cylinder")
    b.shape("Handle", "Black iron", (handle + 0.03, 0.01, 0.08), (0, 0.335, 0), "torus", (90, 0, 0))
    return b.steps


def sword(wide=0.05, thick=0.008, guard=0.2, height=0.2, point=0.0, blade="Steel"):
    b = Build()
    b.material("Steel", (0.8, 0.8, 0.82), metallic=1, roughness=0.3)
    b.material("Leather", (0.2, 0.1, 0.05))
    x, z = wide / 2, thick / 2
    rows = [(0, 1), (0.85 - height + 0.0, 1), (1 - height, max(point, 0.002) * 1)]
    points = [(sx * x * (s if s < 1 else 1), h, sz * z) for h, s in rows for sx, sz in ((-1, -1), (-1, 1), (1, 1), (1, -1))]
    faces = [(k * 4 + i, k * 4 + (i + 1) % 4, k * 4 + 4 + (i + 1) % 4, k * 4 + 4 + i) for k in range(2) for i in range(4)] + [(3, 2, 1, 0), (8, 9, 10, 11)]
    b.mesh("Blade", blade, points, faces, (0, height, 0))
    b.shape("Guard", "Steel", (guard, 0.02, 0.03), (0, height, 0))
    b.shape("Grip", "Leather", (0.028, height - 0.01, 0.028), (0, (height - 0.01) / 2, 0), "cylinder")
    return b.steps


def hut(name="Door", hinge=True, opening=True, solid=False, roof=True):
    b = Build()
    b.material("Planks", WOOD)
    b.material("Thatch", (0.6, 0.5, 0.25))
    b.shape("Back wall", "Planks", (3, 2.2, 0.1), (0, 1.1, -1.45))
    for x, side in ((-1, "Left"), (1, "Right")):
        b.shape(f"{side} wall", "Planks", (0.1, 2.2, 2.8), (x * 1.45, 1.1, 0))
        b.shape(f"Front wall {side.lower()}", "Planks", (1.05, 2.2, 0.1), (x * 0.975, 1.1, 1.45))
    b.shape("Lintel", "Planks", (0.9, 0.2, 0.1), (0, 2.1, 1.45))
    if not opening:
        b.shape("Filled doorway", "Planks", (0.9, 2, 0.05), (0, 1, 1.4))
    start = -0.45 if hinge else 0
    b.block(name, "Planks", (-0.45 - start, 0, -0.025), (0.45 - start, 2, 0.025), (start, 0, 1.475))
    if roof:
        ends = [(-1.6, 2.2), (1.6, 2.2), (0, 3.2)]
        b.mesh("Roof", "Thatch", [(x, y, z) for z in (-1.6, 1.6) for x, y in ends], [(0, 2, 1), (3, 4, 5), (0, 1, 4, 3), (1, 2, 5, 4), (2, 0, 3, 5)])
    if solid:
        b.shape("Stove", "Planks", (0.5, 1.2, 0.5), (0, 0.6, 0))
    return b.steps


def ladder(rungs=8, push=0, rails=2, short=0):
    b = Build()
    b.material("Ash", WOOD)
    for x in (-1, 1)[:rails]:
        b.shape(f"Rail {'left' if x < 0 else 'right'}", "Ash", (0.04, 2.5, 0.06), (x * 0.21, 1.25, 0))
    for i in range(rungs):
        b.shape(f"Rung {i + 1}", "Ash", (0.4 - short, 0.03, 0.03), (0, 0.2 + 0.3 * i + (push if i == 3 else 0), 0), "cube")
    return b.steps


def stairs(rise=0.18, flip=1, steps=5):
    b = Build()
    b.material("Stone", (0.5, 0.5, 0.5))
    for i in range(steps):
        b.shape(f"Step {i + 1}", "Stone", (1, rise * (i + 1), 0.28), (0, rise * (i + 1) / 2, flip * (0.56 - 0.28 * i)))
    return b.steps


def inside_out(steps):
    """Turns the faces of the first object inside out."""
    name = next(s["name"] for s in steps if s["op"] in ("object.add", "mesh.add"))
    return steps + [{"op": "mesh.edit", "id": name, "operation": "flipNormals", "target": "all"}]


# What is broken, and a check that must notice.
BROKEN = {
    "crate": [(crate(back=0.002), "front panel lies back"), (crate(top=0.08), "top panel lies back"), (crate(size=1.2), "width"), (crate(lift=0.1), "stands on the ground"),
              (crate(name="Cube 3"), "objects have names"), (inside_out(crate()), "faces look outward")],
    "mug": [(mug(floor=0.095), "open at the top"), (mug(wall=0.015), "wall"), (mug(room=0.008), "the handle leaves room for a finger, on the +X side"), (mug(side=-1), "the handle leaves room for a finger, on the +X side")],
    "barrel": [(barrel(belly=0.27), "belly against the top"), (barrel(hoops=(0.4,)), "two or more metal hoops"), (barrel(metal=0), "two or more metal hoops"), (barrel(lid=0.1), "closed at the top")],
    "chair": [(chair(seat=0.6), "seat height"), (chair(legs=3), "four separate legs"), (chair(back=1), "the back is at -Z"), (chair(gap=0.02), "nothing floats"), (chair(bar=0.15), "four separate legs")],
    "table": [(table("cube"), "round top, as a share of its square"), (table(foot=0.2), "the foot is at least 0.4 m wide"), (table(column=0.4), "one column"), (table(gap=0.03), "nothing floats")],
    "lantern": [(lantern(clear=False), "glass that shows what is behind it"), (lantern(glow=0), "something inside glows"), (lantern(flame=0.1), "something inside glows"), (lantern(handle=0.01), "a handle on top to reach through")],
    "sword": [(sword(thick=0.03), "blade thickness"), (sword(wide=0.1, guard=0.3), "blade width"), (sword(guard=0.07), "guard at least twice as wide as the blade"), (sword(point=0.95), "runs to a point"),
              (sword(blade="Leather"), "blade and grip differ in material")],
    "hut": [(hut(name="Entrance"), "the door is an object named Door"), (hut(hinge=False), "the door turns at its hinge side"), (hut(opening=False), "an opening behind the door, at 50% of its width"),
            (hut(solid=True), "a roof above and room inside"), (hut(roof=False), "a roof above and room inside")],
    "ladder": [(ladder(rungs=7), "eight rungs"), (ladder(push=0.06), "evenly spaced"), (ladder(rails=1), "two rails"), (ladder(short=0.03), "nothing floats")],
    "stairs": [(stairs(rise=0.2), "height"), (stairs(flip=-1), "step 1"), (stairs(steps=4), "depth")],
}


def edit(name, operation, part=None, **settings):
    return {"op": "mesh.edit", "id": name, "operation": operation, **({"part": part} if part else {"target": "result"}), "settings": settings}


def crate_in_words():
    b = Build()
    b.material("Pine", WOOD)
    b.shape("Crate", "Pine", (1, 1, 1), (0, 0.5, 0))
    return b.steps + [edit("Crate", "bevel", "vertical edges and top rim", width=0.004), edit("Crate", "inset", "top", thickness=0.09), edit("Crate", "extrude", distance=-0.04),
                      *[step for side in ("bottom", "left", "right", "front", "back") for step in (edit("Crate", "inset", side, thickness=0.09), edit("Crate", "extrude", distance=-0.04))]]


def mug_in_words():
    steps = [s for s in mug() if "Mug body" not in (s.get("name"), s.get("id"))]
    b = Build()
    b.shape("Mug body", "Glazed clay", (0.086, 0.1, 0.086), (0, 0.05, 0), "cylinder")
    return steps + b.steps + [edit("Mug body", "inset", "top", thickness=0.004), edit("Mug body", "extrude", distance=-0.094), edit("Mug body", "bevel", "outer top rim and bottom rim", width=0.0015)]


GOOD = {name: [globals()[name]()] for name in BROKEN}
GOOD["crate"].append(crate_in_words())
# Known faults in MacPoly that keep a good asset from being built. Take the line out when the repair is in.
WAITING = {("crate", len(GOOD["crate"]) - 1): "an inset past small bevelled corners is refused, repair on claude/inset-past-corners"}
GOOD["mug"].append(mug_in_words())

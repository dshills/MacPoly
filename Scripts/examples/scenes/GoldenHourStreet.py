"""An old town street that climbs toward the low sun after rain: wet cobbles, a cafe, washing on the line."""
from kit import *
from scenes.parts_goldenhourstreet import *

SLOPE = .06          # the street climbs toward -Z
TILT = 180 / pi * atan2(SLOPE, 1)
EDGE = 3.2           # house fronts stand this far from the middle
AZIMUTH, HEIGHT = 10.0, 12.7   # the sun, degrees to the right of the street and above the horizon

POOLS = ((0, -.018, 3, (-.002, 0)), (-6, .001, 8, (.010, .003)), (-13.5, -.008, 5, (-.012, 0)), (-27, -.008, 11, (.008, 0)))      # Z, height over the street, seed, lean.
PAINTS = {"teal": "Shutters Teal", "sea": "Shutters Sea", "olive": "Shutters Olive", "brown": "Shutters Brown"}


def ground(z): return -SLOPE * z


def rad(d): return d * pi / 180


def mul3(a, b): return tuple(x * y for x, y in zip(a, b))


class Stock:
    """Shapes that many houses share. Each is stored once."""
    def __init__(self, s): self.s, self.made, self.count = s, {}, {}

    def put(self, kind, make, materials, name, at, yaw, scale=(1, 1, 1), swap=None):
        self.count[name] = self.count.get(name, 0) + 1
        label = name if self.count[name] == 1 else f"{name} {self.count[name]}"
        if kind not in self.made:
            put(self.s, label, make(), materials, at, (0, yaw, 0), scale)
            self.made[kind] = label
        else: self.s.instance(self.made[kind], label, at, (0, yaw, 0), scale)
        for slot, material in (swap or {}).items(): self.s.tool("material_assign", object=label, material=material, slot=slot)
        return label


WINDOWS = {"open": ((.95, 1.5, (172, 168)), {}), "ajar": ((.95, 1.5, (171, 118)), {}), "both": ((.95, 1.5, (142, 154)), {}), "tall": ((1.05, 2.15, (171, 132)), dict(head=False, sill=False)), "small": ((.85, .95, (130, 171)), {})}


class House:
    """A house front along the street. u runs from its near end, y from the street there."""
    def __init__(self, side, z0, w, h, colour, seed, paint="teal", out=0.0):
        self.side, self.z0, self.w, self.h, self.colour, self.seed, self.paint = side, z0, w, h, colour, seed, PAINTS[paint]
        self.at, self.yaw = (side * (EDGE - out), ground(z0), z0 - w / 2), -90 * side
        self.holes, self.parts = [], []

    def x(self, u): return -self.side * (u - self.w / 2)

    def world(self, u, y, out): return add(rotate((self.x(u), y, out), (0, self.yaw, 0)), self.at)

    def window(self, u, y, kind="open", glow=False, tall=1.0, flip=False):
        w, h = WINDOWS[kind][0][:2]
        self.holes.append((self.x(u) - w / 2, self.x(u) + w / 2, y, y + h * tall))
        self.parts.append((kind, u, y, glow, tall, flip))

    def door(self, u, paint="brown", lift=.02, wide=1.0):
        y = SLOPE * u + lift
        self.holes.append((self.x(u) - .575 * wide, self.x(u) + .575 * wide, y, y + 2.6))
        self.parts.append(("door", u, y, PAINTS[paint], wide, False))

    def make(self, s, stock, name, roof=True):
        put(s, name, wall(self.w, self.h, self.holes, self.colour, self.seed, gable=roof), ["Old Plaster", "Trim Plaster"], self.at, (0, self.yaw, 0), colour=True, uv=plaster_uv(self.w, self.seed))
        for kind, u, y, extra, size, flip in self.parts:
            if kind == "door":
                stock.put("door", door, ["Pale Stone", "Shutters Teal", "Wrought Iron", "Lamplit Room"], "Front Door", self.world(u, y, 0), self.yaw, (size, 1, 1), {1: extra})
                continue
            shape, more = WINDOWS[kind]
            stock.put(kind, lambda: window(*shape, **more), ["Pale Stone", "Shutters Teal", "Window Wood", "Window Glass", "Lace"], "Window", self.world(u, y, 0), self.yaw, (-1 if flip else 1, size, 1),
                      {1: self.paint, **({3: "Lamplit Room", 4: "Lamplit Lace"} if extra else {})})
        if roof: tiles(s, name, self.w, self.h, self.at, self.yaw)
        return self


def tiles(s, name, w, h, at, yaw, depth=7.0):
    """Rows of shared clay tiles on both slopes."""
    n = max(1, round(w / 2))
    ridge, k = h + 1.067 + .20, depth / 7.0
    for back in (0, 180):
        if back and n > 0:
            pass
        for i in range(n):
            p = rotate((-w / 2 + (i + .5) * w / n, ridge, -depth / 2), (0, yaw, 0))
            label = f"{name} Roof {i + 1}{' Back' if back else ''}"
            if back and i: continue
            if back:
                s.instance("Roof Tiles", label, add(rotate((0, ridge, -depth / 2), (0, yaw, 0)), at), (17, yaw + 180, 0), (w / 2, 1, k))
            elif not tiles.made:
                tiles.made = True
                put(s, "Roof Tiles", roof_strip(), ["Clay", "Rafter Wood"], add(p, at), (17, yaw, 0), (w / n / 2, 1, k), colour=True)
            else: s.instance("Roof Tiles", label, add(p, at), (17, yaw, 0), (w / n / 2, 1, k))


def materials(s):
    s.material("Old Plaster", (1, 1, 1), .9)
    baked = pictures(s)
    dress(s, "Old Plaster", baked["Plaster"])
    s.material("Trim Plaster", (1, 1, 1), .85)
    s.material("Pale Stone", (.50, .44, .35), .7)
    s.material("Shutters Teal", (.045, .165, .16), .5, doubleSided=True)
    s.material("Shutters Sea", (.10, .24, .23), .5, doubleSided=True)
    s.material("Shutters Olive", (.10, .13, .055), .5, doubleSided=True)
    s.material("Shutters Brown", (.13, .06, .03), .5, doubleSided=True)
    s.material("Window Wood", (.30, .24, .17), .55)
    s.material("Window Glass", (.014, .017, .02), .06)
    s.material("Lace", (.33, .30, .25), .12)
    s.material("Lamplit Room", (.42, .17, .045), .5, emissive=[1.55, .54, .10])
    s.material("Lamplit Lace", (.9, .6, .35), .5, emissive=[1.9, .92, .34])
    s.material("Wrought Iron", (.022, .021, .021), .42, .6)
    s.material("Clay", (1, 1, 1), .72)
    s.material("Rafter Wood", (.11, .065, .038), .8)
    s.material("Terracotta Pot", (.44, .17, .085), .8)
    s.material("Leaves", (0.12, 0.24, 0.045), .5, doubleSided=True, emissive=[0.03, 0.045, 0.004])
    s.material("Red Petals", (0.74, 0.035, 0.025), .55, doubleSided=True, emissive=[0.16, 0.012, 0.006])
    s.material("Pink Petals", (0.8, 0.17, 0.24), .55, doubleSided=True, emissive=[0.17, 0.035, 0.035])
    s.material("White Petals", (0.82, 0.76, 0.63), .55, doubleSided=True, emissive=[0.16, 0.125, 0.07])
    s.material("Bougainvillea Petals", (0.74, 0.06, 0.3), .6, doubleSided=True, emissive=[0.17, 0.012, 0.055])
    s.material("Bark", (.13, .09, .06), .85)
    for i, c in enumerate(((.185, .172, .155), (.140, .134, .128), (.25, .228, .195), (.100, .098, .098), (.205, .150, .115))):
        s.material(f"Wet Granite {i + 1}", mul3(c, (.88, .81, .70)), .60, ior=1.5, clearcoat=.24, clearcoatRoughness=.46)
        dress(s, f"Wet Granite {i + 1}", baked["Granite"])
    for i, c in enumerate(((.092, .085, .077), (.072, .069, .066), (.120, .109, .093), (.052, .051, .051), (.102, .076, .059))):
        s.material(f"Soaked Granite {i + 1}", mul3(c, (.95, .88, .77)), .52, ior=1.5, clearcoat=.34, clearcoatRoughness=.40)
        dress(s, f"Soaked Granite {i + 1}", baked["Granite"])
    s.material("Joint Moss", (.040, .062, .016), .85)
    s.material("Wet Slabs", (.20, .176, .145), .88, ior=1.25)
    dress(s, "Wet Slabs", baked["Granite"])
    s.material("Wet Sand", (.045, .037, .029), .4)
    for i, (shade, average) in enumerate(((houses_shade, .755), (clouds_shade(4), .715), (clouds_shade(9), .742), (None, 1))):
        # The realistic view dims the water's own colour by the shade, so that colour starts higher by the shade's average.
        s.material(f"Rain Water {i + 1}", tuple(c / average for c in (.016, .012, .009)), .03, ior=1.6)
        if shade: shade_water(s, f"Rain Water {i + 1}", shade)
    s.material("Canvas Cream", (.72, .62, .46), .85, doubleSided=True)
    s.material("Canvas Terracotta", (.62, .24, .11), .85, doubleSided=True)
    s.material("Marble Top", (.62, .59, .54), .18, clearcoat=.5, clearcoatRoughness=.1)
    s.material("Brass", (.72, .47, .18), .3, 1)
    s.material("Chair Paint", (.07, .22, .21), .4)
    s.material("China", (.80, .77, .70), .15, clearcoat=.6)
    s.material("Coffee", (.035, .014, .006), .1)
    s.material("Steel", (.6, .58, .55), .22, 1)
    s.material("Tumbler Glass", (.75, .85, .82), .05, transmission=.9)
    s.material("Blue Glaze", (.10, .28, .27), .15, clearcoat=.8)
    s.material("Board Wood", (.24, .12, .055), .6)
    s.material("Slate Board", (.022, .026, .025), .75)
    s.material("Chalk", (.75, .73, .66), .95)
    s.material("Washing White", (0.74, 0.7, 0.62), .9, doubleSided=True, emissive=[.17, .115, .06])
    s.material("Washing Blue", (0.24, 0.42, 0.56), .9, doubleSided=True, emissive=[.045, .06, .065])
    s.material("Washing Rose", (0.72, 0.33, 0.23), .9, doubleSided=True, emissive=[.13, .045, .022])
    s.material("Washing Ochre", (0.76, 0.48, 0.13), .9, doubleSided=True, emissive=[.16, .08, .015])
    s.material("Rope", (.35, .29, .21), .9)
    s.material("Lamp Flame", (1, .8, .5), .4, emissive=[8, 4.2, 1.4])
    s.material("Copper", (.24, .115, .065), .45, .7)
    s.material("Chain Guard Paint", (.05, .19, .19), .42)
    s.material("Bicycle Paint", (.05, .19, .19), .22, .1, clearcoat=1, clearcoatRoughness=.05)
    s.material("Bicycle Rubber", (.022, .02, .019), .7)
    s.material("Bicycle Steel", (.6, .58, .54), .22, 1)
    s.material("Saddle Leather", (.21, .085, .032), .4)
    s.material("Wicker", (.36, .22, .10), .7)
    s.material("Ginger Fur", (1, 1, 1), .85, emissive=[.05, .022, .008], doubleSided=True)
    s.material("Cat Eye", (1, 1, 1), .06, clearcoat=1)
    s.material("Cat Nose", (1, 1, 1), .5, doubleSided=True)
    s.material("Cat Black", (1, 1, 1), .12)
    s.material("Cat White", (1, 1, 1), .5, doubleSided=True)
    s.material("Swallow Feathers", (.018, .02, .035), .5, doubleSided=True)
    s.material("Tower Bronze", (1, 1, 1), .5, .5)
    s.material("Hill Near", (.075, .085, .04), .95)
    s.material("Cypress Bark", (.08, .055, .04), .9)
    s.material("Cypress Dark", (.022, .04, .016), .8, doubleSided=True)
    s.material("Cypress Light", (.05, .075, .022), .8, doubleSided=True)


def street(s):
    """Setts in arcs, slabs beside the houses and pools of rain. The setts near the camera carry a live bevel."""
    setts = [f"Wet Granite {i + 1}" for i in range(5)] + ["Wet Sand", "Joint Moss"]
    soaked = [f"Soaked Granite {i + 1}" for i in range(5)] + ["Wet Sand", "Joint Moss"]
    for i in range(40):
        z, name = 8.25 - 1.5 * i, f"Cobbles {i + 1:02d}"
        near, far = dip(z + .75), dip(z - .75)
        at, rot, scale = (0, ground(z) - (near + far) / 2, z), (atan2(SLOPE * 1.5 + near - far, 1.5) * 180 / pi, 0, 0), (1 if i % 2 else -1, 1, 1)
        if not i: put(s, name, cobbles(), setts, at, rot, scale)
        else: s.instance("Cobbles 01", name, at, rot, scale)
        if near + far > 0:
            for slot in range(5): s.tool("material_assign", object=name, material=soaked[slot], slot=slot)
    for i in range(19):         # Only now, because a copy takes over the modifiers its original already has.
        z = 8.25 - 1.5 * i
        s.modifier(f"Cobbles {i + 1:02d}", "bevel", width=.024, segments=3 if 3 > z > -1.5 else 2 if 3 > z > -7 else 1)
    for i in range(20):
        z = 7.5 - 3 * i
        for e, side in ((-1, "Left"), (1, "Right")):
            at, rot, name = (e * 2.985, ground(z), z), (-TILT, 180, 0) if (i + (e > 0)) % 2 else (TILT, 0, 0), f"Paving {side} {i + 1:02d}"
            if not i and e < 0: put(s, name, kerb_slabs(length=3.0).bend(lambda x, y, z_: (x, y + .083, z_)), "Wet Slabs", at, rot)
            else: s.instance("Paving Left 01", name, at, rot)
    for e, side in ((-1, "Left"), (1, "Right")): s.instance("Paving Left 01", f"Paving {side} Behind", (e * 2.985, ground(10.9), 10.905), (-TILT, 180, 0), (1, 1, 3.81 / 3))
    s.mesh("Street Bed", box(7.4, .3, 62), "Wet Sand", (0, ground(-21) - .378, -21), (TILT, 0, 0))
    for i, (z, level, seed, lean) in enumerate(POOLS):
        put(s, f"Puddle {i + 1}", puddle(z, level, seed, lean), f"Rain Water {i + 1}", (0, ground(z) + level, z), (TILT, 0, 0), uv=lambda p, n: (p[0] / WATER + .5, p[2] / WATER + .5))


def far_house(s, name, side, z0, w, floors, colour, trim, seed, front=3, balconies=.4, height=3.0):
    at = (side * (EDGE + 3.5), ground(z0) - .1, z0 - w / 2)
    s.tool("building_add", name=name, position=[0, 0, 0], width=w, depth=7, floors=floors, front=front, side=2, height=height, windowWidth=.95, windowHeight=1.5, balconies=balconies, lights=.12, seed=seed,
           wallColor=[*colour, 1], trimColor=[*trim, 1], groundColor=[*shade(colour, .7), 1])
    s.place(name, at, (0, -90 * side, 0))
    tiles(s, name, w, floors * height + .1, (side * EDGE, at[1], at[2]), -90 * side)


def build(s):
    open_with_sky(s, rad(33.7 - AZIMUTH))
    tiles.made = False
    materials(s)
    street(s)
    stock = Stock(s)

    # ---- The cafe, first on the left, in the sun.
    cafe = House(-1, -.4, 8.4, 9.7, (.95, .50, .115), 3, "teal")
    cafe.holes.append((cafe.x(6.5), cafe.x(1.9)) + (.27, 3.12))
    cafe.holes[-1] = (min(cafe.holes[-1][:2]), max(cafe.holes[-1][:2]), .27, 3.12)
    cafe.window(1.35, 4.35, "tall"), cafe.window(4.2, 4.35, "tall", flip=True), cafe.window(7.0, 4.35, "tall", glow=True)
    cafe.window(1.35, 7.55, "open"), cafe.window(4.2, 7.55, "ajar"), cafe.window(7.0, 7.55, "both")
    cafe.make(s, stock, "Cafe House")
    put(s, "Cafe Front", shopfront(), ["Shutters Teal", "Chair Paint", "Lamplit Room", "Lamp Flame"], cafe.world(4.2, .27, 0), (0, cafe.yaw, 0))
    corner = House(-1, 2.7, 3.1, 8.6, (.95, .60, .36), 4, "sea", .05)
    corner.window(1.6, 1.5, "ajar"), corner.window(1.6, 4.5, "open"), corner.window(1.6, 6.9, "small")
    corner.make(s, stock, "Corner House")
    # ---- A rose house, then a tall cream one.
    rose = House(-1, -8.8, 6.6, 8.3, (.86, .29, .15), 6, "olive", .12)
    rose.door(1.5, "brown", wide=1.15)
    rose.window(4.6, 1.55, "both"), rose.window(1.5, 4.5, "ajar"), rose.window(4.7, 4.5, "open"), rose.window(1.5, 6.7, "small", glow=True), rose.window(4.7, 6.7, "small", flip=True)
    rose.make(s, stock, "Rose House")
    cream = House(-1, -15.4, 7.2, 10.2, (.98, .76, .40), 8, "sea", -.1)
    cream.door(1.4, "teal")
    for i, (u, y) in enumerate(((3.6, 1.5), (5.8, 1.5), (1.4, 4.4), (3.6, 4.4), (5.8, 4.4), (1.4, 7.4), (3.6, 7.4), (5.8, 7.4))): cream.window(u, y, ("open", "ajar", "both")[i * 2 % 3], glow=i == 6, flip=i % 2 == 1)
    cream.make(s, stock, "Cream House")

    # ---- Right side, in blue shade.
    door = House(1, 2.8, 8.4, 9.2, (.90, .42, .24), 11, "sea")
    door.window(1.7, 1.45, "ajar", glow=True), door.door(5.1, "teal", .34), door.window(7.2, 1.75, "both")
    door.window(1.7, 4.4, "both"), door.window(5.1, 4.4, "tall"), door.window(7.2, 4.4, "ajar", flip=True)
    door.window(1.7, 7.1, "open"), door.window(5.1, 7.1, "ajar"), door.window(7.2, 7.1, "open")
    door.make(s, stock, "Blue Door House")
    ochre = House(1, -7.8, 7.2, 7.9, (.94, .58, .17), 14, "olive", .08)
    ochre.window(1.4, 1.5, "ajar", flip=True), ochre.window(3.4, 1.6, "both", glow=True), ochre.door(5.4, "brown")
    ochre.window(1.4, 4.5, "open"), ochre.window(3.5, 4.5, "ajar"), ochre.window(5.6, 4.5, "both")
    ochre.make(s, stock, "Ochre House")
    pale = House(1, -15.0, 6.8, 6.6, (.92, .64, .42), 17, "teal", -.05)
    pale.door(1.4, "teal"), pale.window(3.6, 1.5, "open"), pale.window(5.5, 1.6, "both")
    pale.window(1.4, 4.2, "ajar", glow=True), pale.window(3.5, 4.2, "open"), pale.window(5.5, 4.2, "ajar", flip=True)
    pale.make(s, stock, "Pale House")

    # ---- Farther up the street.
    stone = (.60, .52, .40)
    far_house(s, "Uphill House 1", -1, -22.6, 8, 3, (.60, .25, .12), stone, 3)
    far_house(s, "Uphill House 2", -1, -30.6, 7, 2, (.66, .46, .20), stone, 8, 2)
    far_house(s, "Uphill House 3", -1, -37.6, 9, 3, (.60, .34, .16), stone, 15, 3)
    far_house(s, "Uphill House 4", 1, -21.8, 8, 2, (.62, .36, .15), stone, 21, 3)
    far_house(s, "Uphill House 5", 1, -29.8, 8, 1, (.60, .28, .17), stone, 32, 3, height=2.8)
    far_house(s, "Uphill House 6", 1, -37.8, 9, 1, (.66, .50, .28), stone, 44, 3, height=2.8)
    # Beside and behind the camera, for a look around. The sun throws their shadows away from the picture.
    left = House(-1, 11.7, 9, 9, (.94, .63, .34), 13, "olive")
    left.window(1.5, 1.5, "both"), left.door(4.4, "brown"), left.window(7.2, 1.84, "ajar")
    left.window(1.5, 4.7, "open", glow=True), left.window(4.4, 4.75, "ajar"), left.window(7.2, 4.75, "both")
    for u in (1.5, 4.4, 7.2): left.window(u, 7.1, "small")
    left.make(s, stock, "Lower House 1")
    right = House(1, 10.8, 8, 9, (.92, .52, .22), 16, "brown")
    right.window(1.3, 1.5, "open"), right.door(3.9, "teal"), right.window(6.1, 1.77, "both", flip=True)
    right.window(1.3, 4.7, "both", glow=True), right.window(3.9, 4.7, "open"), right.window(6.1, 4.7, "ajar")
    for u in (1.3, 3.9, 6.1): right.window(u, 7.1, "small", flip=True)
    right.make(s, stock, "Lower House 2")
    for name, h in (("Corner Stones Left", left), ("Corner Stones Right", right)):
        at, turn = h.world(h.w, 0, 0), (1 if h.side < 0 else -1)
        stock.put("quoins", lambda: corner_stones(8.62, .1), "Pale Stone", name, at, h.yaw, (-turn, 1, 1))

    # ---- Balconies and flowers.
    put(s, "Balcony", iron_balcony(), ["Pale Stone", "Wrought Iron"], cafe.world(4.2, 4.33, 0), (0, cafe.yaw, 0))
    s.instance("Balcony", "Balcony Blue Door", door.world(5.1, 4.38, 0), (0, door.yaw, 0), (.9, 1, .9))
    s.instance("Balcony", "Balcony Cafe Near", cafe.world(1.35, 4.33, 0), (0, cafe.yaw, 0), (.8, 1, .8))
    s.instance("Balcony", "Balcony Cafe Far", cafe.world(7.0, 4.33, 0), (0, cafe.yaw, 0), (.8, 1, .8))
    s.instance("Balcony", "Balcony Cream", cream.world(3.6, 4.28, 0), (0, cream.yaw, 0), (.85, 1, .85))
    flowers = ["Terracotta Pot", "Leaves", "Red Petals"]
    blooms = ("Red Petals", "Pink Petals", "White Petals")
    def boxes(tone, house, u, y, out=.10, scale=1.0, n=[0]):
        n[0] += 1
        stock.put("box", flower_box, flowers, "Geranium Box", house.world(u, y, out), house.yaw, (scale * (-1) ** n[0], scale, scale), {2: blooms[tone]})
    boxes(0, cafe, 4.2 - .5, 4.75, .67), boxes(0, cafe, 4.2 + .5, 4.75, .67)
    boxes(1, cafe, 1.35, 4.75, .52), boxes(0, cafe, 7.0, 4.75, .52)
    for u in (1.35, 4.2, 7.0): boxes(int(u) % 3 % 2, cafe, u, 7.48)
    boxes(0, rose, 4.6, 1.50), boxes(1, rose, 1.5, 4.55), boxes(0, rose, 4.7, 4.55), boxes(0, rose, 4.7, 6.8)
    for u in (3.6, 5.8): boxes(0, cream, u, 1.45)
    boxes(1, cream, 1.4, 4.25), boxes(0, cream, 5.8, 4.25), boxes(0, cream, 1.4, 7.25), boxes(1, cream, 5.8, 7.25)
    boxes(0, door, 1.7, 1.40), boxes(1, door, 7.2, 1.65), boxes(0, door, 7.2, 4.35), boxes(1, door, 1.7, 4.35), boxes(0, door, 5.1, 4.80, .6)
    boxes(0, ochre, 1.4, 1.45), boxes(2, ochre, 3.4, 1.55), boxes(0, ochre, 3.5, 4.45), boxes(1, ochre, 5.6, 4.45)
    boxes(1, pale, 3.6, 1.45), boxes(0, pale, 3.5, 4.15), boxes(0, pale, 5.5, 4.15)
    boxes(1, left, 7.2, 1.79), boxes(0, left, 7.2, 4.70), boxes(0, left, 1.5, 4.65), boxes(0, right, 6.1, 1.72), boxes(2, right, 6.1, 4.65), boxes(1, right, 1.3, 1.45)

    # ---- Gutters.
    for i, (h, u) in enumerate(((cafe, .25), (rose, 6.35), (door, 8.1), (ochre, .3), (pale, 6.5), (cream, .3), (left, 8.4), (right, 7.44))):
        put(s, f"Gutter {i + 1}", Tinted().join(gutter(h.w, h.h - (.5 if h not in (left, right) else .2) - SLOPE * u, h.x(u))), "Copper", add(h.at, rotate((0, h.h - .06, .68), (0, h.yaw, 0))), (0, h.yaw, 0))

    # ---- Cafe terrace.
    s_ = SLOPE * 4.2
    put(s, "Cafe Awning", awning(), ["Canvas Cream", "Canvas Terracotta", "Wrought Iron"], cafe.world(4.2, 3.62, .06), (0, cafe.yaw, 0))
    def street_y(x, z): return ground(z) + (.083 if abs(x) > 2.6 else camber(x) - dip(z))
    tables = [(-1.95, -2.5), (-2.15, -5.3)]
    for i, (x, z) in enumerate(tables):
        y = street_y(x, z)
        if not i:
            put(s, "Cafe Table", bistro_table(), ["Marble Top", "Wrought Iron", "Brass"], (x, y, z))
            put(s, "Cafe Chair", bistro_chair(), ["Chair Paint", "Wrought Iron"], (x + .05, y - .02, z + .62), (0, 172, 0))
            s.mesh("Coffee Cup", cup(), ["China", "Coffee", "Steel"], (x + .10, y + .73, z + .13), (0, 40, 0))
            s.mesh("Water Glass", tumbler(), "Tumbler Glass", (x - .08, y + .73, z + .17))
            put(s, "Little Vase", little_vase(), ["Blue Glaze", "Leaves", "White Petals"], (x - .04, y + .73, z - .06))
        else:
            s.instance("Cafe Table", "Cafe Table 2", (x, y, z), (0, 50, 0))
            s.instance("Coffee Cup", "Coffee Cup 3", (x + .02, y + .73, z + .16), (0, 160, 0))
            s.instance("Little Vase", "Little Vase 2", (x - .03, y + .73, z - .05), (0, 90, 0))
    x, z = tables[0]
    s.instance("Cafe Chair", "Cafe Chair 2", (x + .10, street_y(x, z), z - .62), (0, 14, 0))
    s.instance("Coffee Cup", "Coffee Cup 2", (x + .06, street_y(x, z) + .73, z - .19), (0, 200, 0))
    x, z = tables[1]
    s.instance("Cafe Chair", "Cafe Chair 3", (x + .15, street_y(x, z) - .02, z + .64), (0, 196, 0))
    s.instance("Cafe Chair", "Cafe Chair 4", (x - .05, street_y(x, z), z - .62), (0, -6, 0))
    put(s, "Menu Board", chalkboard(4), ["Board Wood", "Slate Board", "Chalk"], (-2.78, street_y(-2.8, -.55), -.55), (0, 24, 0))

    # ---- The blue door: steps, cat, pots and a bicycle.
    dx, dz = door.world(5.1, 0, 0)[0], door.world(5.1, 0, 0)[2]
    y0 = ground(dz) + .083
    steps = Tinted()
    steps.join(box(1.9, .47, .80, .02, 2), (0, -.30, .40), ink=(.40, .35, .28)).join(box(1.6, .16, .42, .02, 2), (0, .17, .21), ink=(.46, .41, .33))
    put(s, "Door Steps", steps, "Wet Slabs", (dx, y0 - .02, dz), (0, -90, 0))
    put(s, "Ginger Cat", cat(), ["Ginger Fur", "Cat Eye", "Cat Nose", "Cat Black", "Cat White"], (dx - .24, y0 + .312, dz + .55), (0, -70, 0), 1.2, colour=True)
    put(s, "Geranium Pot", flower_pot(.34, .19, 1), flowers, (dx - .24, y0, dz - 1.95), (0, 30, 0), .95)
    s.instance("Geranium Pot", "White Flower Pot", (dx - .30, y0, dz - 1.25), (0, 200, 0), .78), s.tool("material_assign", object="White Flower Pot", material="White Petals", slot=2)
    s.instance("Geranium Pot", "Geranium Pot 2", (dx - .24, y0 + .02, dz - 2.45), (0, 120, 0), 1.15)
    s.instance("White Flower Pot", "White Flower Pot 2", (-2.95, street_y(-3, -7.4), -7.35), (0, 70, 0), 1.25)
    s.instance("Geranium Pot", "Geranium Pot 3", (-2.93, street_y(-3, -7.9), -7.85), (0, 200, 0), 1.2)
    put(s, "Bicycle", bicycle(), ["Bicycle Paint", "Bicycle Rubber", "Bicycle Steel", "Saddle Leather", "Wicker", "Chain Guard Paint"], (2.73, street_y(2.75, .8) + .003, .95), (-7.5, -90 - 2, 0))

    # ---- Petals that the rain brought down.
    rng, m = random.Random(8), Mesh()
    for spot, count, wide in (((-2.35, -8.2), 60, .42), ((2.35, -6.7), 60, .42), ((2.2, -4.5), 36, .34)):
        for _ in range(count):
            x, z = clamp(rng.gauss(spot[0], wide), -3.1, 3.1), rng.gauss(spot[1], wide * 1.4)
            a, q = rng.uniform(0, tau), rng.uniform(.011, .019)
            facing(m, [(x + q * k * cos(a + b), street_y(x, z) + .011 + .006 * (b > 3), z + q * k * sin(a + b)) for b, k in ((0, 1.5), (pi / 2, .9), (pi, 1.2), (4.7, .9))], (0, 1, 0), rng.random() < .3)
    put(s, "Fallen Petals", m, ["Bougainvillea Petals", "Red Petals"])

    # ---- A garden wall between two houses, with bougainvillea.
    garden = House(1, -5.6, 2.2, 2.7, (.80, .64, .44), 23, "teal", -.15)
    garden.make(s, stock, "Garden Wall", roof=False)
    def climber(name, house, at, path, sprigs, seed):
        rng, line = random.Random(seed), curve(path, 6)
        put(s, name, vine(path, seed), "Bark", at, (0, house.yaw, 0))
        for i in range(sprigs):
            t_ = .30 + .70 * i / (sprigs - 1)
            p = add(line[min(len(line) - 1, int(t_ * len(line)))], (rng.uniform(-.28, .28), rng.uniform(-.2, .2), rng.uniform(-.03, .06)))
            k = rng.uniform(.75, 1.2) * (.7 + .5 * t_)
            stock.put("sprig", sprig, ["Leaves", "Bougainvillea Petals"], "Bougainvillea Spray", add(rotate(p, (0, house.yaw, 0)), at), house.yaw + rng.uniform(-14, 14), (k * rng.choice((-1, 1)), k * rng.uniform(.8, 1.15), k))
    climber("Garden Vine", garden, garden.world(1.1, 0, 0), [(-.9, 0, .05), (-.8, 1.2, .08), (-.5, 2.3, .05), (.0, 2.75, .10), (.6, 2.8, .16), (1.1, 2.5, .2)], 9, 3)
    climber("Cafe Vine", cafe, cafe.world(8.0, SLOPE * 8, 0), [(.0, 0, .06), (.1, 1.6, .08), (-.02, 3.0, .06), (.18, 4.2, .08), (.05, 5.4, .1), (.35, 6.4, .12)], 13, 6)

    # ---- Between the houses: an old supporting arch, washing and lamps.
    a = Tinted()
    n, span, z = 22, 6.5, -26.0
    base = ground(z) + 4.6
    for i in range(n):
        t0, t1 = pi * i / n, pi * (i + 1) / n
        p = [(-span / 2 * cos(t), .95 * sin(t)) for t in (t0, t1)]
        top = 1.42
        a.join(prism([(p[0][0], p[0][1]), (p[1][0], p[1][1]), (p[1][0], top), (p[0][0], top)], .55), (0, 0, 0), slot=0, ink=shade((.50, .34, .19), .85 + .3 * noise(i * .7, 3)))
        a.join(prism([(p[0][0], p[0][1] - .02), (p[1][0], p[1][1] - .02), (p[1][0] * .985, p[1][1] + .24), (p[0][0] * .985, p[0][1] + .24)], .62), (0, 0, 0), slot=1, ink=shade((.44, .19, .10), .75 + .5 * ((i * 7) % 5) / 5))
    a.join(box(span, .08, .74, .02, 1), (0, 1.42, 0), slot=1, ink=(.42, .19, .10))
    put(s, "Supporting Arch", a, ["Trim Plaster", "Trim Plaster"], (0, base, z), colour=True)
    lines = [(-10.4, 6.15, [("sheet", "White", -1.55, 1), ("shirt", "Blue", -.35, 2), ("sock", "Rose", .10, 3), ("sock", "Rose", .28, 4), ("towel", "Ochre", .74, 5), ("shirt", "White", 1.28, 6)]),
             (-19.5, 6.6, [("shirt", "Rose", -1.9, 7), ("sheet", "White", -.55, 8), ("towel", "Blue", .85, 9), ("towel", "White", 1.5, 10)])]
    pegs, shapes = [], {}
    for i, (z, y, items) in enumerate(lines):
        y += ground(z)
        def hang(x): return y - .28 * (1 - (x / 3.2) ** 2)
        s.mesh(f"Washing Line {i + 1}", tube([(x, hang(x), z) for x in (-3.3 + 6.6 * k / 24 for k in range(25))], .006, 5), "Rope")
        for kind, colour, x, seed in items:
            label = {"sheet": "Sheet", "shirt": "Shirt", "sock": "Sock", "towel": "Towel"}[kind] + f" {seed}"
            wide = {"sheet": .80, "shirt": .20, "sock": .03, "towel": .24}[kind]
            lean = atan2(hang(x + wide) - hang(x - wide), 2 * wide) * 180 / pi
            put(s, label, garment(kind, seed), "Washing " + colour, (x, hang(x) - .004, z), (0, 0, lean))
            for e in ((-.95, 0, .95) if kind == "sheet" else (-.8, .8) if kind != "sock" else (0,)): pegs.append((x + e * wide, hang(x + e * wide), z))
    m = Mesh()
    for p in pegs: m.join(peg(), p)
    s.mesh("Clothes Pegs", m, "Rafter Wood")
    for i, (h, u, y) in enumerate(((cafe, .75, 3.35), (rose, 3.1, 3.5), (cream, 2.5, 3.6), (door, 3.55, 3.35), (ochre, 4.5, 3.45), (pale, 2.5, 3.5))):
        at = h.world(u, y + SLOPE * u, 0)
        if not i: s.mesh("Street Lamp", wall_lamp(), ["Wrought Iron", "Lamp Flame"], at, (0, h.yaw, 0))
        else: s.instance("Street Lamp", f"Street Lamp {i + 1}", at, (0, h.yaw, 0))

    # ---- Beyond the top of the street. All of it is small and near, on the lines of sight from the camera: a small scene keeps
    # the shadows of the live view sharp. The hills behind are part of the sky.
    eye = (.5, 1.62 + ground(7.2), 7.2)
    def nearer(p, k): return tuple(e + (v - e) * k for e, v in zip(eye, p))
    put(s, "Church Tower", bell_tower(16.5, 3.3), ["Trim Plaster", "Trim Plaster", "Clay", "Tower Bronze"], nearer((-2.2, 1.6, -118), .56), (0, 14, 0), (.56,) * 3, colour=True)
    s.mesh("Church", box(11, 9, 10), "Hill Near", nearer((-9.6, -1, -119), .56), (0, 14, 0), .56)
    for i, (x, y, z, k) in enumerate(((-2.3, ground(-55) - .5, -56, 1), (-4.3, 2, -58, 1.15), (3.4, 2, -60, .8), (6.8, 2, -66, .95), (-.6, 2, -72, .85), (12, 2, -74, 1.1))):
        near = 62 / (7.2 - z)
        if i: s.instance("Cypress", f"Cypress {i + 1}", nearer((x, y, z), near), (0, 70 * (i - 1), 0), k * near)
        else: s.mesh("Cypress", slim_cypress(), ["Cypress Bark", "Cypress Dark", "Cypress Light"], nearer((x, y, z), near), (0, 0, 0), k * near)
    s.mesh("Near Hill", heightfield(26, 14, lambda x, z: ground(-51) - .6 - 2.2 * smoothstep(-4, 7, -z) + .3 * fbm(x * .1, z * .1), 12, 7), "Hill Near", (0, 0, -57.5))
    rng = random.Random(12)
    s.mesh("Swallow", swallow(.6), "Swallow Feathers", (-1.6, 9.2, -19), (24, 200, 10), 1.5)
    s.mesh("Gliding Swallow", swallow(-.15), "Swallow Feathers", (1.2, 11.4, -24), (-20, 160, 12), 1.5)
    for i in range(9): s.instance(("Swallow", "Gliding Swallow")[i % 2], f"Swallow {i + 3}", (rng.uniform(-6, 5), rng.uniform(9.5, 19), rng.uniform(-22, -50)), (rng.uniform(-40, 40), rng.uniform(90, 270), rng.uniform(-15, 20)), 1.6)

    # ---- Light, air and camera.
    e, a = rad(HEIGHT), rad(AZIMUTH)
    sun = (sin(a) * cos(e), sin(e), -cos(a) * cos(e))
    s.tool("environment_set", hdriRotationDegrees=0, ambientIntensity=1, exposureStops=-.8, hdriVisibleInBackground=True, hdriBackgroundBlur=0)
    s.tool("object_add_light", name="Low Sun", kind="directional", position=list(mul(sun, 60)), target=[0, 0, 0], color=[1, .58, .24], intensity=58, castsShadows=True)
    s.tool("object_add_light", name="Sky Fill", kind="directional", position=[-6, 14, 16], target=[0, 0, -8], color=[.42, .52, 1], intensity=2.8, castsShadows=False)
    s.tool("object_add_light", name="Cafe Glow", kind="point", position=list(add(cafe.world(4.2, 2.5, .7), (0, .3, 0))), color=[1, .62, .28], intensity=3.5, castsShadows=False)
    for i, z in enumerate((-6.5, -17.5)):
        s.tool("object_add_light", name=f"Bounced Gold {i + 1}", kind="point", position=[-.4, ground(z) + 6.4, z], color=[1, .60, .27], intensity=110, castsShadows=False)
    # No haze: the finished look was chosen without it, because saved scenes used to lose it.
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="goldenHour", filmGrain=.01, bloomIntensity=.11, bloomThreshold=1.6, vignetteIntensity=.2, ssaoIntensity=.7, ssaoRadius=.4)
    s.tool("object_add_camera", name="Street View", position=[.5, 1.62 + ground(7.2), 7.2], target=[.42, 1.62 + ground(7.2) + .55, -9], focalLengthMM=35, setActive=True)
    s.camera, s.fstop, s.focus = "Street View", 5.6, 10.0
    s.tool("camera_edit", action="set", camera="Street View", blur=True, fStop=5.6, focusDistance=10.0)
    s.spp, s.usdz_animation = 300, False


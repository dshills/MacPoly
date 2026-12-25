"""An old stone smithy at dusk: a sword blade glows on the anvil in front of a roaring brick forge."""
from scenes.parts_blacksmithforge import *

HX = -.75                       # middle of the forge
ANVIL = (.20, .47, .45)
FACE = .47 + .34


def ramp(*stops): return [{"position": p, "color": list(c)} for p, c in stops]


def steel(s, name, target, dark, light, rough=(.26, .62), size=512, scale=9, bump=.35):
    """Scratched, smoke-stained steel, made for one object."""
    s.tool("material_nodes_set", material=name, followObject=target, resolution=size, nodes=[
        {"id": "at", "kind": "texCoord"},
        {"id": "stain", "kind": "noiseTexture", "settings": {"scale": scale, "detail": 6, "roughness": .62}},
        {"id": "long", "kind": "mapping", "settings": {"scale": [6, 60, 90], "rotation": [0, 24, 0]}},
        {"id": "scratch", "kind": "noiseTexture", "settings": {"scale": 3, "detail": 4, "roughness": .7}},
        {"id": "pits", "kind": "noiseTexture", "settings": {"scale": 85, "detail": 3, "roughness": .6}},
        {"id": "sum", "kind": "math", "settings": {"operation": "multiplyAdd", "valueB": .38}},
        {"id": "tone", "kind": "colorRamp", "ramp": ramp((.38, (*dark, 1)), (.55, (*mix(dark, light, .45), 1)), (.74, (*light, 1)))},
        {"id": "dull", "kind": "mapRange", "settings": {"fromMin": .35, "fromMax": .8, "toMin": rough[1], "toMax": rough[0]}},
        {"id": "bump", "kind": "bump", "settings": {"strength": bump, "distance": .0016}},
        {"id": "out", "kind": "principledOutput", "settings": {"metallic": .86}}],
        links=[{"from": a, "to": b} for a, b in (("at.Object", "stain.Vector"), ("at.Object", "long.Vector"), ("long.Vector", "scratch.Vector"), ("at.Object", "pits.Vector"),
               ("scratch.Fac", "sum.ValueA"), ("stain.Fac", "sum.ValueC"), ("sum.Value", "tone.Fac"), ("tone.Color", "out.BaseColor"), ("sum.Value", "dull.Value"),
               ("dull.Value", "out.Roughness"), ("pits.Fac", "bump.Height"), ("bump.Normal", "out.Normal"))])


def materials(s):
    m = s.material
    # Stone and brick.
    for i, c in enumerate(((.150, .128, .108), (.108, .098, .092), (.190, .160, .128)), 1): m(f"Fieldstone {i}", c, .86, surfacePattern="venetianPlaster", patternScale=6)
    m("Old Lime Mortar", (.105, .090, .074), .95)
    for i, c in enumerate(((.112, .096, .082), (.070, .066, .066), (.150, .122, .094), (.052, .047, .045)), 1): m(f"Flagstone {i}", c, .62, surfacePattern="venetianPlaster", patternScale=13)
    m("Packed Earth", (.030, .024, .019), .95)
    m("Red Brick", (.215, .070, .036), .82, surfacePattern="venetianPlaster", patternScale=13)
    m("Burnt Brick", (.135, .042, .024), .85, surfacePattern="venetianPlaster", patternScale=13)
    m("Pale Brick", (.270, .118, .062), .85, surfacePattern="venetianPlaster", patternScale=13)
    m("Sooty Brick", (.045, .024, .018), .88)
    m("Soot", (.013, .011, .010), .93)
    m("Smoky Mortar", (.070, .056, .046), .95)
    # Wood and leather.
    m("Smoked Oak Beam", (.105, .056, .028), .68, surfacePattern="woodGrain", patternScale=5)
    m("Oiled Oak", (.180, .088, .036), .46, surfacePattern="woodGrain", patternScale=9)
    m("Cask Oak", (.150, .080, .038), .60, surfacePattern="woodGrain", patternScale=8)
    m("Ash Handle", (.340, .185, .080), .42, surfacePattern="woodGrain", patternScale=24)
    m("Oak Bark", (.120, .082, .052), .9)
    m("Cut Oak", (.260, .150, .070), .72, surfacePattern="woodGrain", patternScale=11)
    m("Ceiling Boards", (.070, .040, .022), .8, surfacePattern="woodGrain", patternScale=4)
    m("Bellows Leather", (.105, .036, .016), .46, surfacePattern="venetianPlaster", patternScale=16)
    m("Grip Leather", (.050, .020, .011), .5)
    # Metal.
    m("Black Iron", (.095, .090, .088), .48, .9, surfacePattern="hammeredMetal", patternScale=16)
    m("Rusty Iron", (.150, .070, .038), .66, .55, surfacePattern="hammeredMetal", patternScale=14)
    m("Tool Steel", (.330, .320, .310), .36, 1.0, surfacePattern="hammeredMetal", patternScale=20)
    m("Bright Steel", (.660, .670, .690), .20, 1.0, surfacePattern="brushedMetal", patternScale=14)
    m("Aged Brass", (.620, .390, .150), .32, 1.0)
    m("Dark Hole", (.004, .004, .004), .9)
    # Shield.
    m("Oxblood Paint", (.170, .016, .012), .52, surfacePattern="venetianPlaster", patternScale=9)
    m("Bone Paint", (.430, .330, .205), .58, surfacePattern="venetianPlaster", patternScale=9)
    # Coal, fire, water, dusk.
    m("Coal", (.014, .013, .014), .34)
    m("Coal Dust", (.022, .020, .019), .72)
    m("Dull Ember", (.02, .008, .004), .9, emissive=[1.3, .13, .008])
    m("Ember", (.05, .012, .005), .9, emissive=[4.6, .85, .05])
    m("Bright Ember", (.08, .03, .01), .9, emissive=[8, 2.1, .16])
    m("White Spark", (1, .8, .5), .5, emissive=[9, 4.4, 1.1])
    m("Yellow Spark", (1, .6, .2), .5, emissive=[10, 3.9, .55])
    m("Orange Spark", (1, .4, .1), .5, emissive=[7, 1.6, .10])
    m("Quench Water", (.006, .010, .013), .05, clearcoat=1.0, clearcoatRoughness=.03)
    m("Pine Shadow", (.006, .012, .020), .95, doubleSided=True)
    m("Evening Snow", (.24, .33, .50), .8, emissive=[.020, .045, .11])
    m("Candle Wax", (.70, .55, .34), .5)


def room(s):
    rng = random.Random(8)
    s.mesh("Flagstone Floor", flagstones(2.7, 2.8, .385), ["Flagstone 1", "Flagstone 2", "Flagstone 3", "Flagstone 4", "Packed Earth"], (.75, 0, 1.1))
    s.modifier("Flagstone Floor", "subdivide", levels=2, pinBoundaryCorners=True)
    s.modifier("Flagstone Floor", "displace", strength=.013, noiseScale=9, octaves=6)
    for i, (x, z) in enumerate(((.75, -1.7), (-1.95, 1.1), (-1.95, -1.7)), 2): s.instance("Flagstone Floor", f"Flagstone Floor {i}", (x, 0, z))
    stone = ["Fieldstone 1", "Fieldstone 2", "Fieldstone 3"]
    behind = lambda x, y: not (-1.40 < x - .375 < -.12 and y < 2.2)
    s.mesh("Back Wall", rubble(5.05, 2.62, 4, (1.495, 2.175, 1.28, 2.00), keep=behind, course=.19, long=.33), stone, (-.375, 0, -2.40))
    s.mesh("Right Wall", rubble(3.8, 2.62, 11, course=.25, long=.48), stone, (2.15, 0, -.50), (0, -90, 0))
    for n in ("Back Wall", "Right Wall"):
        s.modifier(n, "subdivide", levels=2, pinBoundaryCorners=True)
        s.modifier(n, "displace", strength=.012, noiseScale=12, octaves=5)
    s.instance("Right Wall", "Left Wall", (-2.90, 0, -.50), (0, 90, 0))
    # The thickness of the walls, which also keeps the evening light out.
    shell = Mesh()
    x0, x1 = 1.12, 1.80
    for a, b, c, d in ((-3.4, x0, -.25, 2.8), (x1, 2.6, -.25, 2.8), (x0, x1, -.25, 1.28), (x0, x1, 2.00, 2.8)):
        shell.join(box(b - a, d - c, .42), ((a + b) / 2, c, -2.62))
    shell.join(box(.45, 3.05, 3.9), (2.39, -.25, -.5)).join(box(.45, 3.05, 3.9), (-3.14, -.25, -.5))
    shell.join(box(6.0, .14, 4.4), (-.375, 2.69, -.6))
    s.mesh("Wall Core", shell, "Old Lime Mortar")
    boards = Mesh()
    for i in range(17):
        boards.join(box(5.1, .03, .245), (rng.uniform(-.02, .02), rng.uniform(0, .008), -2.3 + i * .25))
    s.mesh("Ceiling Boards", boards, "Ceiling Boards", (-.375, 2.64, 0))
    s.mesh("Ceiling Beam 1", timber(4.1, .17, .15, 2), "Smoked Oak Beam", (.42, 2.55, -.45), (0, 90, 0))
    for i, x in enumerate((-2.55, 1.05, 1.68), 2): s.instance("Ceiling Beam 1", f"Ceiling Beam {i}", (x, 2.55 + .01 * i, -.45), (0, 90 if i % 2 else -90, 0))
    s.mesh("Cross Beam", timber(2.35, .20, .19, 5), "Smoked Oak Beam", (1.05, 2.30, -1.55))
    s.mesh("Oak Post", timber(2.25, .17, .17, 6), "Smoked Oak Beam", (2.0, 1.12, -1.52), (0, 0, 90))
    brace = timber(.75, .11, .10, 7)
    s.mesh("Oak Brace", brace, "Smoked Oak Beam", (1.74, 1.98, -1.54), (0, 0, -48))

    # Window.
    frame_, w, h = Mesh(), x1 - x0, .72
    sides = Mesh()
    for y in (0, h - .05): frame_.join(box(w, .05, .07, .006, 1), (0, y, 0))
    frame_.join(box(w - .06, .026, .035, .004, 1), (0, h * .36, 0)).join(box(w - .06, .026, .035, .004, 1), (0, h * .68, 0))
    s.mesh("Window Rails", frame_, "Smoked Oak Beam", (1.46, 1.28, -2.62))
    for x, t in ((-w / 2 + .025, .05), (w / 2 - .025, .05), (-w / 6, .026), (w / 6, .026)): sides.join(box(h, t, .06 if t == .05 else .034, .005, 1), (0, x - t / 2, 0))
    s.mesh("Window Stiles", sides, "Smoked Oak Beam", (1.46, 1.64, -2.62), (0, 0, 90))
    reveal = Mesh()
    for x in (-1, 1):
        for k in range(3): reveal.join(box(.05, h / 3 - .008, .44 + .02 * (k % 2), .008, 1), (x * (w / 2 + .005), k * h / 3 + .004, .006 * k), slot=k % 2)
    s.mesh("Window Jambs", reveal, ["Fieldstone 3", "Fieldstone 1"], (1.46, 1.28, -2.58))
    s.mesh("Window Sill", box(w + .20, .065, .52, .012, 2).bend(lambda x, y, z: (x, y + .006 * noise(x * 6, z * 6, 0, 1), z)), "Fieldstone 3", (1.46, 1.222, -2.53))
    s.mesh("Window Lintel", timber(w + .34, .13, .30, 14), "Smoked Oak Beam", (1.46, 2.065, -2.47))

    # Outside: a blue evening with pines.
    s.material("Evening Sky", (0, 0, 0), 1, emissive=[1, 1, 1])
    sky = Mesh()
    sky.grid([[(x, y, 0) for x in (0, 1)] for y in (0, 1)])
    s.mesh("Evening Sky", sky, "Evening Sky", (-6, -1, -13), scale=(18, 9, 1))
    s.tool("material_nodes_set", material="Evening Sky", resolution=256, nodes=[
        {"id": "at", "kind": "texCoord"}, {"id": "parts", "kind": "separateVector"},
        {"id": "ramp", "kind": "colorRamp", "ramp": ramp((.12, (.40, .40, .58, 1)), (.22, (.13, .22, .56, 1)), (.36, (.045, .10, .36, 1)), (.75, (.012, .03, .14, 1)))},
        {"id": "out", "kind": "principledOutput", "settings": {"baseColor": [0, 0, 0, 1], "emissionStrength": .62}}],
        links=[{"from": "at.UV", "to": "parts.Vector"}, {"from": "parts.Y", "to": "ramp.Fac"}, {"from": "ramp.Color", "to": "out.Emission"}])
    s.mesh("Snowy Ground", heightfield(16, 10, lambda x, z: .25 * fbm(x * .4, z * .4, 0, 3, 5) + .3 * smoothstep(0, -5, z), 16, 10), "Evening Snow", (3, .1, -8.2))
    s.mesh("Pine 1", fir(2.7, 3), "Pine Shadow", (2.15, .1, -8.0))
    for i, (x, z, k) in enumerate(((3.15, -9.2, 1.05), (2.75, -10.5, .92), (1.55, -9.6, 1.0), (3.9, -8.4, .9)), 2): s.instance("Pine 1", f"Pine {i}", (x, .1, z), (0, 70 * i, 0), k)


def forge(s):
    rng = random.Random(21)
    tones = ["Red Brick", "Burnt Brick", "Pale Brick", "Sooty Brick", "Soot", "Smoky Mortar"]
    def tone(heat):
        """More soot and burnt faces where heat goes to 1."""
        def pick(x, y):
            h = clamp(heat(x, y) + rng.uniform(-.28, .28))
            return rng.choices(range(5), ((1 - h) * 3, 1.2 + h, (1 - h) * .8, h * 2.6, max(0, h - .45) * 5))[0]
        return pick
    m = Mesh()
    half, spring = .26, .24
    def hole(a, b, y0, y1):
        for x in (a + .02, b - .02):
            if abs(x) < half + .095 and (y0 + .02 < spring or hypot(x, y0 + .02 - spring) < half + .095): return False
        return not (a < 0 < b and y0 < spring + half + .08)
    base = lambda x, y: .15 + .5 * smoothstep(.45, .74, y)
    bricks(m, 1.5, .74, rng, lambda x, y, z: (HX + x, y, -1.375 + z), tone(base), hole)
    # Mortar behind the front, with the arch left open.
    for x0, x1, y0, y1 in ((-.75, -half - .02, 0, .74), (half + .02, .75, 0, .74), (-half - .02, half + .02, spring + half + .02, .74)):
        m.grid([[(HX + x, y, -1.362) for x in (x0, x1)] for y in (y0, y1)], slot=5)
    steps = 13
    for i in range(steps):
        a = pi * (i + .5) / steps
        v = box(.060, .10, .13, .006, 1, slot=(0, 1, 3, 0, 2)[i % 5])
        m.join(v.bend(lambda x, y, z: (x * (1 + y * 2.2), y, z)), (HX + (half - .004) * cos(a), spring + (half - .004) * sin(a), -1.372), (0, 0, a * 180 / pi - 90))
    for side in (-1, 1):
        for k in range(3):
            m.join(box(.10, .068, .13, .006, 1, slot=(1, 0, 3)[k]), (HX + side * (half + .046), .004 + k * .078, -1.372))
    # The coal store behind the arch.
    vault = [(half * cos(pi * i / 16), spring + half * sin(pi * i / 16)) for i in range(17)]
    vault = [(half, 0)] + vault + [(-half, 0)]
    m.grid([[(HX + x, y, z) for x, y in vault] for z in (-1.37, -2.1)], slot=4, flip=True)
    m.grid([[(HX + x, y, -2.1) for x in (-half, half)] for y in (0, spring + half)], slot=4)
    # Sides, piers and the scorched niche.
    bricks(m, 1.03, .74, rng, lambda x, y, z: (z - .025, y, -1.875 - x), tone(base))
    bricks(m, 1.03, .74, rng, lambda x, y, z: (-1.475 - z, y, -1.875 + x), tone(base))
    near = lambda x, y: .35 + .35 * smoothstep(.3, .9, y)
    top = .81
    for side, x in ((-1, -1.38), (1, -.12)):
        bricks(m, .24, .87, rng, lambda a, y, z, x=x: (x + a, top + y, -1.445 + z), tone(near))
        out = 1 if side > 0 else -1
        bricks(m, .96, .87, rng, lambda a, y, z, x=x, o=out: (x + o * (.095 + z), top + y, -1.90 - o * a), tone(near))
        bricks(m, .96, .87, rng, lambda a, y, z, x=x, o=out: (x - o * (.095 + z), top + y, -1.90 + o * a), tone(lambda a, y: .86 + .3 * y))
    bricks(m, 1.10, 1.18, rng, lambda x, y, z: (HX + x, top + y, -2.36 + z), tone(lambda x, y: .95 + .2 * smoothstep(.15, .9, y) - .18 * exp(-(x / .3) ** 2 - ((y - .25) / .3) ** 2)))
    # Chimney breast.
    def breast(x, y, z): return (HX + x * (1 - .16 * y), 1.90 + y, -1.42 - .22 * y + z)
    bricks(m, 1.42, .74, rng, breast, tone(lambda x, y: .25 + .35 * exp(-y / .2)))
    for o in (-1, 1):
        bricks(m, .96, .74, rng, lambda a, y, z, o=o: (HX + o * (.71 * (1 - .16 * y) - .025 + z), 1.90 + y, -1.90 - o * a), tone(lambda x, y: .3))
    s.mesh("Brick Forge", m, tones)
    slab = box(1.60, .075, 1.10, .014, 2).bend(lambda x, y, z: (x + .006 * noise(z * 7, y, 0, 3), y + .004 * noise(x * 7, z * 7, 0, 1), z + .007 * noise(x * 6, y, 0, 2)))
    s.mesh("Hearth Stone", slab, "Flagstone 4", (HX, .738, -1.86))
    s.mesh("Charred Mantel Beam", timber(1.74, .21, .22, 31), "Smoked Oak Beam", (HX, 1.79, -1.43))
    s.mesh("Hood Throat", box(1.06, .6, .02), "Soot", (HX, 1.92, -1.52))
    s.mesh("Fire Bed", coal_heap(.42, .115, 120, .052, 5, .72, .31), ["Coal", "Coal Dust", "Dull Ember", "Ember", "Bright Ember"], (HX, .812, -1.86))
    s.modifier("Fire Bed", "subdivide", levels=1)
    s.modifier("Fire Bed", "displace", strength=.016, noiseScale=34, octaves=3)
    s.mesh("Coal Store", coal_heap(.30, .20, 90, .054, 6, .9), ["Coal", "Coal Dust"], (HX, 0, -1.56))
    s.modifier("Coal Store", "subdivide", levels=1)
    s.modifier("Coal Store", "displace", strength=.018, noiseScale=30, octaves=3)
    spill = Mesh()
    r2 = random.Random(3)
    for _ in range(46):
        a, r = r2.uniform(-.1, pi + .1), abs(r2.gauss(0, .24))
        z = r2.uniform(.012, .030)
        lump(r2, z, spill, (r * cos(a) * 1.3, z * .55, r * sin(a)), r2.randrange(2))
    s.mesh("Spilled Coal", spill, ["Coal", "Coal Dust"], (HX + .05, 0, -1.26))
    # A hidden core gives the fire a clean shape to burn from.
    s.mesh("Fire Source", lathe([(0, 0), (.31, 0), (.28, .04), (.16, .085), (0, .10)], 24), "Bright Ember", (HX, .83, -1.88), scale=(1, 1, .68))


def props(s):
    s.mesh("Oak Stump", stump(.275, .47), ["Oak Bark", "Cut Oak", "Rusty Iron"], (ANVIL[0], 0, ANVIL[2]), (0, 0, 90))
    s.modifier("Oak Stump", "subdivide", levels=1)
    s.modifier("Oak Stump", "displace", strength=.005, noiseScale=22, octaves=4)
    s.material("Anvil Steel", (.4, .4, .4), .4, 1.0)
    s.mesh("Anvil", anvil(), ["Anvil Steel", "Dark Hole"], ANVIL, (0, -35, 0))
    steel(s, "Anvil Steel", "Anvil", (.060, .054, .050), (.540, .515, .490))

    # The hot blade.
    s.material("Hot Steel", (.05, .04, .035), .7, emissive=[1, 1, 1])
    s.mesh("Glowing Blade", blade(), "Hot Steel", (ANVIL[0] - .139 - .33, FACE + .0002, ANVIL[2] - .0975 + .023), (0, 4, 0))
    s.tool("material_nodes_set", material="Hot Steel", followObject="Glowing Blade", resolution=512, nodes=[
        {"id": "at", "kind": "texCoord"}, {"id": "parts", "kind": "separateVector"},
        {"id": "scale", "kind": "noiseTexture", "settings": {"scale": 38, "detail": 5, "roughness": .62}},
        {"id": "wave", "kind": "noiseTexture", "settings": {"scale": 7, "detail": 2}},
        {"id": "a", "kind": "math", "settings": {"operation": "multiplyAdd", "valueB": .16}},
        {"id": "b", "kind": "math", "settings": {"operation": "multiplyAdd", "valueB": .10}},
        {"id": "along", "kind": "mapRange", "settings": {"fromMin": 0, "fromMax": 1, "toMin": 0, "toMax": .86}},
        # Hottest in the middle, cooling to dull red at the tang and the tip.
        {"id": "heat", "kind": "colorRamp", "ramp": ramp((.13, (.004, 0, 0, 1)), (.25, (.075, .006, 0, 1)), (.36, (.30, .042, .001, 1)), (.46, (.75, .20, .008, 1)), (.54, (1, .50, .09, 1)),
                                                          (.62, (1, .78, .36, 1)), (.70, (1, .72, .28, 1)), (.77, (.92, .36, .035, 1)), (.84, (.50, .10, .003, 1)), (.92, (.17, .017, 0, 1)))},
        {"id": "bump", "kind": "bump", "settings": {"strength": .4, "distance": .001}},
        {"id": "out", "kind": "principledOutput", "settings": {"baseColor": [.045, .036, .032, 1], "roughness": .72, "metallic": .2, "emissionStrength": 3.0}}],
        links=[{"from": a, "to": b} for a, b in (("at.Object", "scale.Vector"), ("at.Object", "wave.Vector"), ("at.Generated", "parts.Vector"), ("scale.Fac", "a.ValueA"), ("parts.X", "along.Value"), ("along.Value", "a.ValueC"),
               ("wave.Fac", "b.ValueA"), ("a.Value", "b.ValueC"), ("b.Value", "heat.Fac"), ("heat.Color", "out.Emission"), ("scale.Fac", "bump.Height"), ("bump.Normal", "out.Normal"))])
    at = (ANVIL[0] - .055, FACE + .018, ANVIL[2] - .085)
    s.mesh("Sparks 1", spark_burst(240, 14, .5, 1.1), ["White Spark", "Yellow Spark", "Orange Spark"], at)
    s.instance("Sparks 1", "Sparks 2", at, (0, 130, 0), 1.45)
    s.mesh("Hammer on the Anvil", hammer(0), ["Tool Steel", "Ash Handle"], (ANVIL[0] + .074, FACE - .001, ANVIL[2] + .052), (0, -122, 0))

    # Quench barrel, with a pair of tongs.
    s.mesh("Quench Barrel", barrel(), ["Cask Oak", "Rusty Iron", "Quench Water"], (1.30, 0, -1.02), (0, 0, 90))
    s.modifier("Quench Barrel", "array", count=11, offset=[0, 0, 0], rotationDegrees=[360 / 11, 0, 0])
    s.instance("Quench Barrel", "Coal Bucket", (-1.02, 0, .22), (25, 0, 90), .5)
    s.instance("Coal Store", "Coal in the Bucket", (-1.02, .30, .22), (0, 50, 0), (.345, .50, .37))
    # Bellows on their frame.
    s.mesh("Bellows", bellows(), ["Oiled Oak", "Bellows Leather", "Black Iron", "Aged Brass"], (-1.86, .80, -1.55), (0, 196, 0))
    legs = Mesh()
    for x in (.12, .72):
        for z in (-.2, .2): legs.join(box(.78, .07, .07, .008, 1), (0, x, z))
    s.mesh("Bellows Legs", legs, "Smoked Oak Beam", (-1.86, .39, -1.55), (16, 0, 90))

    # Tool rack on the back wall.
    s.mesh("Tool Rail", timber(1.75, .085, .045, 41), "Smoked Oak Beam", (1.06, 1.105, -2.315))
    pegs = Mesh()
    xs = [.27 + i * .148 for i in range(12)]
    for x in xs: pegs.join(tube([(x, 1.112, -2.30), (x, 1.112, -2.245), (x, 1.124, -2.225)], .0065, 5))
    s.mesh("Rack Pegs", pegs, "Black Iron")
    s.mesh("Hanging Tongs 1", tongs(.50, .045), "Black Iron", (.345, 1.100, -2.262), (0, 0, 2))
    s.instance("Hanging Tongs 1", "Tongs in the Barrel", (1.18, .80, -.86), (-24, 30, 172))
    s.instance("Hanging Tongs 1", "Hanging Tongs 2", (.64, 1.098, -2.262), (0, 0, -3), (1, 1.12, 1))
    s.instance("Hanging Tongs 1", "Hanging Tongs 3", (.94, 1.10, -2.262), (0, 180, 2), (1.25, .9, 1))
    s.mesh("Hanging Hammer 1", hammer(1), ["Tool Steel", "Ash Handle"], (1.24, 1.140, -2.262), (90, 0, -90))
    s.instance("Hammer on the Anvil", "Hanging Hammer 2", (1.53, 1.140, -2.262), (90, 0, -88), .95)
    s.instance("Hanging Hammer 1", "Hanging Hammer 3", (1.83, 1.140, -2.262), (90, 0, -91), .8)

    # Shield and sword.
    s.mesh("Finished Sword", sword(), ["Bright Steel", "Black Iron", "Grip Leather", "Aged Brass"], (.255, 1.985, -2.285), (0, 0, -47), (1.05,) * 3)
    s.mesh("Round Shield", shield(), ["Oxblood Paint", "Bone Paint", "Black Iron", "Grip Leather"], (.545, 1.68, -2.30), (-3, 0, 12), (.92,) * 3)

    # Horseshoes and chains.
    s.mesh("Horseshoe 1", horseshoe(), "Rusty Iron", (HX, 1.785, -1.316), (90, 0, 180), 1.15)
    for i, (at, rot) in enumerate((((.165, 1.47, -2.30), (90, 0, 176)), ((-.42, .004, -.62), (0, 40, 0)), ((-.30, .011, -.56), (6, 160, 3)), ((1.02, .004, .25), (0, 200, 0))), 2):
        s.instance("Horseshoe 1", f"Horseshoe {i}", at, rot)
    s.mesh("Hanging Chain", link().bend(lambda x, y, z: (x * 1.25, y * 1.25, z * 1.25)), "Black Iron", (1.42, 2.18, -1.48))
    s.modifier("Hanging Chain", "subdivide", levels=1)
    s.modifier("Hanging Chain", "array", count=17, offset=[0, -.0375, 0], rotationDegrees=[0, 90, 0])
    s.mesh("Pot Hook", hook(.13), "Black Iron", (1.42, 1.555, -1.48))
    loop = [(.17 * (1 + .12 * sin(a * 1.7)) * cos(a) * (1 - .03 * a), .008 + .0016 * a, .14 * sin(a) * (1 - .03 * a)) for a in (i * .16 for i in range(54))]
    s.mesh("Chain on the Floor", chain(loop, 1.25), "Rusty Iron", (-.62, 0, -.30))
    s.modifier("Chain on the Floor", "subdivide", levels=1)
    # Iron stock in the corner.
    stock, r = Mesh(), random.Random(4)
    for i in range(7):
        x = .09 * i + r.uniform(-.02, .02)
        stock.join(tube([(x, .0, .30 + r.uniform(-.05, .05)), (x + r.uniform(-.07, .07), 1.35 + r.uniform(-.25, .2), .03)], r.uniform(.007, .012), 6 if i % 2 else 4))
    s.mesh("Iron Bars", stock, "Rusty Iron", (1.45, 0, -2.30))


def fire(s):
    # It starts to burn 30 frames early, so a big fire stands in the hearth when the project opens at frame 0.
    s.tool("scene_volume", action="add", kind="fire", name="Forge Fire", position=[HX, 1.50, -1.82], size=[.92, 1.36, .74], cells=44, startFrame=-30, endFrame=35,
           emitters=[{"object": "Fire Source", "smoke": .8, "heat": 12, "fuel": 30, "speed": .9}], obstacles=[],
           buoyancy=9, swirl=1.2, turbulence=2.5, cooling=.9, fade=1.4, burn=2.0, density=5, glow=42, temperature=1780, flameDetail=.75, color=[.42, .40, .38], seed=5)
    s.tool("volume_bake", action="run", object="Forge Fire")


def lights(s):
    add = lambda **k: s.tool("object_add_light", **k)
    add(name="Evening Light", kind="directional", position=[2.9, 2.75, -6.0], target=[.35, .75, .3], color=[.22, .44, 1], intensity=13, castsShadows=True)
    s.tool("add_area_light", name="Window Glow", position=[1.46, 1.66, -2.12], target=[.7, .6, .4], width=.66, height=.70, color=[.24, .46, 1], intensity=24, range=4, castsShadows=True)
    add(name="Fire Light", kind="point", position=[HX, 1.30, -1.62], color=[1, .40, .11], intensity=3.2, range=4.5, castsShadows=True)
    s.tool("add_area_light", name="Hearth Glow", position=[HX, 1.20, -1.30], target=[.3, .55, 1.2], width=.9, height=.6, color=[1, .42, .13], intensity=24, range=5.5, castsShadows=True)
    add(name="Blade Glow", kind="point", position=[ANVIL[0] + .02, FACE + .10, ANVIL[2] + .02], color=[1, .50, .16], intensity=.65, range=1.6, castsShadows=False)
    add(name="Warm Bounce", kind="point", position=[-.1, 2.15, -.35], color=[1, .56, .30], intensity=.95, range=4.2, castsShadows=False)
    s.tool("add_area_light", name="Soft Fill", position=[-1.2, 2.2, 2.6], target=[.2, .7, 0], width=1.6, height=1.2, color=[1, .74, .56], intensity=3.8, castsShadows=True)


def build(s):
    s.tool("scene_new", template="empty", name="BlacksmithForge")
    materials(s)
    room(s)
    forge(s)
    props(s)
    fire(s)
    lights(s)
    s.tool("environment_set", preset="studio", backgroundColor=[.004, .007, .016], exposureStops=0, ambientIntensity=.045, hdriVisibleInBackground=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", bloomEnabled=True, bloomIntensity=.35, bloomThreshold=1.2, vignetteIntensity=.25, ssaoIntensity=1.1, ssaoRadius=.35, filmGrain=0)
    at, target = (.58, 1.50, 2.30), (.10, .96, -.10)
    s.tool("object_add_camera", name="Smithy Camera", position=list(at), target=list(target), focalLengthMM=29, setActive=True)
    s.camera = "Smithy Camera"
    s.focus, s.fstop = 2.10, 1.8
    s.tool("camera_edit", action="set", camera="Smithy Camera", blur=True, fStop=s.fstop, focusDistance=s.focus)
    s.tool("clip_create", name="Forge Fire", startFrame=0, endFrame=35, fps=24)
    # The fire flickers and sparks burst from the blade.
    rng = random.Random(9)
    for name, base in (("Fire Light", 3.2), ("Hearth Glow", 24)):
        first = 1.0
        for f in range(0, 36, 3):
            k = 1.0 if f in (0, 30) else rng.uniform(.80, 1.14)
            s.tool("keyframe_insert", object=name, channel="lightIntensity", frame=f, value=base * k, interpolation="linear")
    for name, start, size in (("Sparks 1", 6, 1.0), ("Sparks 2", 11, 1.45)):
        if start == 11: s.tool("keyframe_insert", object=name, channel="scale", frame=0, value=[size * (.12 + .50 / 3)] * 3, interpolation="linear")      # one frame into a burst
        for f in range(-12 + start, 36, 12):
            for d, k in ((0, .12), (3, .62), (6, 1.0), (11, 1.34)):
                if 0 <= f + d < 36: s.tool("keyframe_insert", object=name, channel="scale", frame=f + d, value=[size * k] * 3, interpolation="step" if d == 11 else "linear")
    s.usdz_animation = False
    s.spp, s.denoise = 300, False

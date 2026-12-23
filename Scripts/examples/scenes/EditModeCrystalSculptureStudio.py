"""Four sculptures and a hanging canopy, each shaped with an edit-mode tool.

Poke Faces makes the starburst, To Sphere rounds the jade lattice, Shrink/Fatten raises the ribs of the ring,
Symmetrize makes the second half of the wing, and Proportional Editing shapes the canopy."""
from kit import *
from scenes.parts_studio import *

PLACES = (-4.2, -1.4, 1.4, 4.2)
TOP = .82


def build(s):
    s.spp = 560  # dim room, grainy at the usual count
    s.base()
    remove(s, "GalleryFloor", "Pedestal_1", "Pedestal_2", "Pedestal_3", "Pedestal_4", "StarburstCrystal", "CircularizedJadeForm",
           "ProportionalCrimsonSculpt", "SymmetrizedWing", "ProportionalWaveCanopy", "KeySoftbox", "CoolRimLight", "WarmFill",
           "Key Light", "Camera", "HeroCam")
    materials(s)
    room(s)
    starburst(s)
    jade(s)
    ring(s)
    wing(s)
    canopy(s)
    light(s)
    s.tool("scene_purge_unused_materials")


def materials(s):
    s.material("Star Gold", (.95, .66, .24), .16, 1.0)
    s.material("Star Core", (.35, .16, .04), .3, 1.0)
    s.material("Jade", (.03, .30, .17), .14, clearcoat=.6, subsurface=.5, subsurfaceColor=[.3, .9, .5])
    s.material("Crimson Lacquer", (.48, .012, .03), .16, clearcoat=1.0, clearcoatRoughness=.05)
    s.material("Sapphire Enamel", (.012, .07, .42), .2, .6, clearcoat=.8, clearcoatRoughness=.08)
    s.material("Wave Titanium", (.72, .74, .82), .2, .95, iridescence=.8, iridescenceThicknessNM=430)
    s.material("Plaster", (.27, .25, .235), .85, surfacePattern="venetianPlaster", patternScale=.8)
    s.material("Niche Plaster", (.50, .38, .27), .9)
    s.material("Warm Brass", (.80, .56, .28), .28, 1.0)
    s.material("Pale Stone", (.74, .71, .66), .4, surfacePattern="marble", patternScale=1.1)
    s.material("Slab A", (.055, .058, .066), .13)
    s.material("Slab B", (.066, .068, .075), .18)
    s.material("Slab C", (.046, .049, .057), .1)
    s.material("Joint", (.03, .03, .032), .8)
    s.material("Black Steel", (.025, .025, .028), .45, .6)
    s.material("Lamp Lens", (1, .9, .75), .3, emissive=[2.2, 1.8, 1.3])
    s.material("Oak", (.42, .25, .13), .5, surfacePattern="woodGrain", patternScale=3)
    s.material("Oak Dark", (.36, .21, .11), .55, surfacePattern="woodGrain", patternScale=3.3)


def room(s):
    s.mesh("GalleryFloor", slabs(19.2, 4.8, 1.2, .007), ["Slab A", "Slab B", "Slab C", "Joint"], (0, 0, -3))
    for i in (1, 2, 3):
        s.instance("GalleryFloor", f"GalleryFloor_{i + 1}", (0, 0, -3 + 4.8 * i), (0, 180 * (i % 2), 0))
    s.mesh("NicheWall_1", niche_wall(1, 2.8, 6.6, 2.0, 3.35, .5, 1.0), ["Plaster", "Niche Plaster", "Warm Brass"], (-7, 0, -2.2))
    for i in range(1, 6):
        s.instance("NicheWall_1", f"NicheWall_{i + 1}", (-7 + 2.8 * i, 0, -2.2))
    s.mesh("Cornice", moulding(16.8, [(0, 0), (.05, .02), (.07, .08), (.12, .12), (.13, .2), (0, .2)]), "Plaster", (0, 4.6, -2.2))
    s.mesh("Pedestal_1", round_plinth(.92, .76), ["Pale Stone", "Warm Brass"], (PLACES[0], 0, 0))
    for i in (1, 2, 3):
        s.instance("Pedestal_1", f"Pedestal_{i + 1}", (PLACES[i], 0, 0), (0, 70 * i, 0))
    rail = Mesh()
    rail.join(box(13, .04, .05, .004, 1), (0, 5.3, 2.4))
    for x in (-6, -2, 2, 6): rail.join(cylinder(.008, 1.4, 10), (x, 5.33, 2.4))
    s.mesh("LampTrack", rail, "Black Steel")
    s.mesh("Lamp_1", track_lamp(38), ["Black Steel", "Lamp Lens"], (-4.6, 5.3, 2.4))
    for i, x in enumerate((-3.8, -1.8, -1.0, 1.0, 1.8, 3.8, 4.6), 2):
        s.instance("Lamp_1", f"Lamp_{i}", (x, 5.3, 2.4))


def starburst(s):
    """A geodesic ball whose faces are poked outward into spikes."""
    s.mesh("StarburstCrystal", icosphere(.56, 1), "Star Gold", (PLACES[0], 1.72, 0), (15, 30, 8))
    s.tool("mesh_poke_faces", object="StarburstCrystal", offset=.36)
    s.mesh("StarburstStand", stand(.13), "Black Steel", (PLACES[0], .76, 0))


def jade(s):
    """A cube turned round with To Sphere, then opened into a lattice with live modifiers."""
    cube = Mesh()
    n = 6
    for turn in ((0, 0, 0), (90, 0, 0), (180, 0, 0), (270, 0, 0), (0, 90, 0), (0, 270, 0)):
        side = Mesh()
        side.grid([[(.5 * (2 * i / n - 1), .5 * (2 * j / n - 1), .5) for i in range(n + 1)] for j in range(n + 1)])
        cube.join(side, rot=turn)
    s.mesh("CircularizedJadeForm", weld(cube), "Jade", (PLACES[1], 1.62, 0), (10, 32, 14))
    s.tool("mesh_to_sphere", object="CircularizedJadeForm", radius=.76, factor=.93)
    s.modifier("CircularizedJadeForm", "wireframe", thickness=.085)
    s.mesh("JadeHeart", sphere(.36, 56, 28), "Star Gold", (PLACES[1], 1.62, 0))
    s.mesh("JadeStand", stand(.12), "Black Steel", (PLACES[1], .76, 0))


def ring(s):
    """A ring whose winding rows of points are fattened into ribs."""
    sides, tube_sides, ribs = 140, 24, 7
    base = torus(.56, .2, sides, tube_sides).clean()
    height = [cos(ribs * atan2(z, x) + 3 * atan2(y, hypot(x, z) - .56)) for x, y, z in base.points]
    s.mesh("ProportionalCrimsonSculpt", base, "Crimson Lacquer", (PLACES[2], 1.62, 0), (78, 0, -18))
    for limit in (-.5, -.2, .1, .35, .6, .85):
        s.tool("mesh_shrink_fatten", object="ProportionalCrimsonSculpt", distance=.013,
               vertexIDs=[k + 1 for k, h in enumerate(height) if h > limit])
    s.tool("mesh_proportional_transform", object="ProportionalCrimsonSculpt", center=[.56, 0, 0], radius=.9, falloff="smooth",
           translation=[.10, 0, 0], scale=[1.12, 1.25, 1.12])
    s.modifier("ProportionalCrimsonSculpt", "smooth", factor=.5, iterations=5)
    s.modifier("ProportionalCrimsonSculpt", "subdivide", levels=1)
    s.mesh("RingStand", stand(.12), "Black Steel", (PLACES[2], .76, 0))


def wing(s):
    """Half a wing of blades. Symmetrize makes the other half."""
    m = Mesh()
    for k in range(9):
        t = k / 8
        a = lerp(.12, 1.42, t)
        size = lerp(.72, 1.18, sin(pi * (.15 + .75 * t)))
        path = [(.045 + size * f * cos(a + .55 * f * (1 - t * .7)), .02 + .05 * k + size * f * sin(a + .55 * f * (1 - t * .7)), .03 * k - .12 + .22 * f * f * (1 - t))
                for f in (i / 18 for i in range(19))]
        m.join(blade(path, lambda f: .004 + .095 * sin(pi * min(1, .12 + f * .88)) ** .7, .016, (-sin(a), cos(a), .35), 14))
    s.mesh("SymmetrizedWing", m, "Sapphire Enamel", (PLACES[3], .98, 0), (0, -14, 0))
    s.tool("mesh_symmetrize", object="SymmetrizedWing", axis="x", positiveToNegative=True)
    spine = lathe([(0, 0), (.16, 0), (.17, .012), (.16, .03), (.07, .06), (.04, .12), (.034, .3), (.045, .5), (.03, .72), (.012, .9), (0, .95)], 64)
    s.mesh("WingSpine", spine, "Star Gold", (PLACES[3], .76, 0))


def canopy(s):
    """A flat sheet pulled into waves with soft falloffs, then given a live thickness."""
    sheet = Mesh()
    nx, nz = 110, 26
    sheet.grid([[(11.2 * (i / nx - .5), 0, 2.3 * (j / nz - .5)) for i in range(nx + 1)] for j in range(nz + 1)], flip=True)
    s.mesh("ProportionalWaveCanopy", sheet, "Wave Titanium", (0, 3.75, -.3))
    pulls = [((-4.1, .3), .75, 2.0, "smooth"), ((-1.5, -.4), -.6, 1.8, "smooth"), ((1.3, .5), .85, 2.1, "smooth"), ((4.0, -.3), -.45, 1.9, "smooth"),
             ((-2.8, 1.15), .45, 1.2, "smooth"), ((2.8, -1.15), .5, 1.3, "smooth"), ((0, 1.15), -.35, 1.1, "smooth"), ((5.6, 0), .55, 1.5, "smooth"), ((-5.6, 0), -.3, 1.4, "smooth")]
    for (x, z), up, radius, falloff in pulls:
        s.tool("mesh_proportional_transform", object="ProportionalWaveCanopy", center=[x, 0, z], radius=radius, falloff=falloff, translation=[0, up, 0])
    s.modifier("ProportionalWaveCanopy", "solidify", thickness=.035)
    def height(x, z):
        total = 0
        for (px, pz), up, radius, _ in pulls:
            t = clamp(1 - hypot(x - px, z - pz) / radius)
            total += up * t * t * (3 - 2 * t)
        return total
    cables = Mesh()
    for x in (-5, -2.5, 0, 2.5, 5):
        for z in (-1, .8):
            y = 3.75 + height(x, z)
            cables.join(cylinder(.005, 7 - y, 8), (x, y, z - .3)).join(cylinder(.03, .03, 20, .012), (x, y + .012, z - .3))
    s.mesh("CanopyCables", cables, "Black Steel")


def light(s):
    s.tool("environment_set", preset="studio", ambientIntensity=.14, exposureStops=0, hdriVisibleInBackground=False, backgroundColor=[.03, .03, .035])
    softbox(s, "KeySoftbox", (-6.5, 6.2, 6.5), (0, 1.2, 0), (2.6, 1.8), 34, (1, .93, .84))
    softbox(s, "CoolRimLight", (7.5, 5.2, 2.5), (1, 1.6, -.4), (2.2, 2.2), 15, (.62, .8, 1))
    for i, x in enumerate((-7, *PLACES, 7), 1):
        softbox(s, f"NicheLight_{i}", (x, 2.95, -2.5), (x, 1.0, -3.2), (1.2, .5), 11, (1, .74, .46))
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", bloomIntensity=.1, vignetteIntensity=.15)
    camera(s, "HeroCam", (0, 2.45, 11.6), (0, 2.12, 0), 37)


def stand(height):
    """A small turned foot under a sculpture."""
    return lathe([(0, 0), (.2, 0), (.205, .01), (.2, .022), (.07, .035), (.04, .06), (.035, height + .1), (0, height + .1)], 56)

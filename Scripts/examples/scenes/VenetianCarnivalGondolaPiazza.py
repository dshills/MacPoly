"""Venetian Grand Canal Palazzo: a wide golden-hour canal with gothic palazzi, the bell tower of Saint Mark's, gondolas and Murano glass."""
from kit import *
from scenes.parts_coast import *

LEFT, RIGHT = 90, -90
OLD = ["scene_create_canal_corridor", "PalazzoOchreL1", "PalazzoCrimsonL2", "PalazzoCrimsonR1", "PalazzoOchreR2", "RialtoCanalBridge", "SanMarcoBellCampanile",
       "MuranoQuayPlinth", "MuranoSwirlAmphora", "MuranoArtOrb", "MuranoOrbPlinth", "VeniceLanternL1", "VeniceLanternR1", "VeniceLanternL2", "VeniceLanternR2",
       "configure_atmosphere", "configure_post_process", "environment_set"]


def amphora():
    """A blown glass vase. Slots: 0 glass, 1 gold."""
    m = lathe([(0, .04), (.13, .05), (.26, .16), (.35, .32), (.37, .48), (.32, .66), (.2, .82), (.13, .93), (.115, 1.02), (.15, 1.12), (.24, 1.2), (.22, 1.2), (.13, 1.11), (.095, 1.02), (.1, .9), (0, .8)], 36, crease=70)
    m.join(lathe([(0, 0), (.2, 0), (.21, .02), (.13, .05), (0, .05)], 40), slot=1).join(torus(.236, .012, 40, 8), (0, 1.2, 0), slot=1).join(torus(.12, .014, 32, 8), (0, .99, 0), slot=1)
    for e in (-1, 1):
        m.join(tube([(e * .11, 1.04, 0), (e * .3, 1.09, 0), (e * .41, .96, 0), (e * .4, .78, 0), (e * .31, .68, 0)], [.022, .024, .024, .022, .026], 10), slot=1)
    return m


def plinth(r=.5, h=1.0):
    return lathe([(0, 0), (r * 1.2, 0), (r * 1.2, h * .1), (r * 1.12, h * .13), (r * 1.08, h * .2), (r * .92, h * .25), (r * .9, h * .78), (r * .96, h * .8), (r * .98, h * .84), (r * 1.12, h * .88), (r * 1.14, h), (0, h)], 48, crease=40)


def drape(width=1.1, drop=1.25):
    """A festive cloth over a balcony rail, with a gold hem. Slots: 0 cloth, 1 gold."""
    def at(u, v): return (width * (u - .5) * (1 - .06 * v), -drop * v, .035 + .035 * (.4 + v) * sin(u * 19) + .03 * v)
    m = sheet([[at(i / 26, 1 - j / 8 * .93) for i in range(27)] for j in range(9)], 0)
    m.join(sheet([[at(i / 26, 1.0 + .02 - v) for i in range(27)] for v in (0, .1)], 1), (0, 0, .006))
    for i in range(14): m.join(lathe([(0, -.09), (.018, -.08), (.012, -.01), (0, 0)], 6), add(at((i + .5) / 14, 1.02), (0, 0, .006)), slot=1)
    return m


def build(s):
    s.base(drop=OLD, change={
        "GrandCanalRipples": dict(baseColor=[.012, .06, .075, 1], metallic=0.0, roughness=.03, surfacePattern="none"),
        "PalazzoOchreFresco": dict(baseColor=[.66, .36, .16, 1], roughness=.86, patternScale=.5),
        "PalazzoCrimsonFresco": dict(baseColor=[.52, .15, .10, 1], roughness=.86, patternScale=.5),
        "IstrianWhiteMarble": dict(baseColor=[.70, .66, .58, 1], roughness=.5, clearcoat=0.0, surfacePattern="none"),
        "CampanileTerracottaBrick": dict(baseColor=[.46, .17, .10, 1], roughness=.88, patternScale=2.6),
        "SpirePatinaCopper": dict(patternScale=.8),
        "WarmPalazzoGlow": dict(baseColor=[.9, .58, .26, 1], emissive=[1.0, .55, .18], emissiveStrength=1.6),
        "GoldFiligreeTrim": dict(patternScale=5.0),
        "VenetianMuranoGlass": dict(patternScale=2.4, metallic=.05),
        "VeniceGoldenSun": dict(position=[20, 13, 17], target=[-3.0, 2.5, -7.0], color=[1.0, .70, .40], intensity=6.0),
        "MuranoKeyLight": dict(intensity=8.0), "OrbKeyLight": dict(intensity=8.0)})
    venice_materials(s)
    s.material("GondolaLacquer", (.012, .012, .015), .12, clearcoat=1.0, clearcoatRoughness=.04)
    s.material("FelzeVelvet", (.34, .02, .035), .85)
    s.material("CarnivalCloth", (.36, .015, .06), .6, doubleSided=True)
    s.material("CarnivalBlue", (.03, .07, .30), .6, doubleSided=True)
    s.material("HemGold", (.85, .58, .2), .35, .9, doubleSided=True)
    s.material("PalazzoCream", (.62, .50, .32), .86, surfacePattern="renaissanceFresco", patternScale=.5)
    s.material("PalazzoRose", (.58, .30, .24), .86, surfacePattern="renaissanceFresco", patternScale=.5)
    stone, iron = "IstrianWhiteMarble", "WroughtIronLantern"
    stock = venice_stock(s, stone, "WarmPalazzoGlow", iron, brass="HemGold", velvet="FelzeVelvet")
    stock.add("DrapeRed", drape, ["CarnivalCloth", "HemGold"])
    stock.add("DrapeBlue", drape, ["CarnivalBlue", "HemGold"])

    sea(s, "GrandCanal", "GrandCanalRipples", (0, 14.5), 0, spread=84, near=1.2, far=600, rows=52, columns=36, wave=.05, size=1.5, calm=30, chop=.025)
    top = .5
    for side, x0, x1 in ((-1, -7.0, -4.3), (1, 4.3, 7.0)):
        quay(s, stock, "QuayWest" if side < 0 else "QuayEast", x0, x1, -17.0, 12.0, top, side, [stone, "DampStone", "PavingA", "PavingB", "PavingC"], .5)

    door = "DoorArch"
    green, brown = "SquareDark+ShuttersGreen", "SquareDark+ShuttersBrown"
    palazzo(s, stock, "PalazzoOchreL1", "PalazzoOchreFresco", stone, 10.4, 10.6, (-7, top, 2.6), LEFT, [
        (0, [(-3.8, door), (-1.2, "GothicDark"), (.9, door), (3.2, "GothicLit")]),
        (4.1, [(-3.7, "GothicLit+BalconySmall"), (-.6, "LoggiaLit+BalconyWide"), (2.7, "GothicDark+BalconySmall"), (4.3, "GothicDark")]),
        (8.1, [(-3.8, green), (-1.3, green), (1.2, "SquareLit+ShuttersGreen"), (3.8, green)])], seed=3)
    palazzo(s, stock, "PalazzoCrimsonL2", "PalazzoCrimsonFresco", stone, 9.0, 9.4, (-7, top, -7.3), LEFT, [
        (0, [(-2.8, door), (0, "GothicLit"), (2.6, door)]),
        (3.8, [(-3.4, "GothicDark"), (-.6, "LoggiaLit+BalconyWide"), (2.8, "GothicDark+BalconySmall")]),
        (7.2, [(-3.2, brown), (-1.0, "SquareLit+ShuttersBrown"), (1.2, brown), (3.4, brown)])], seed=11, chimneys=[(-2, -1.6)])
    palazzo(s, stock, "PalazzoCrimsonR1", "PalazzoRose", stone, 10.4, 11.0, (7, top, 2.6), RIGHT, [
        (0, [(3.9, door), (1.4, "GothicLit"), (-.9, door), (-3.4, "GothicDark")]),
        (4.1, [(3.8, "GothicDark+BalconySmall"), (.8, "LoggiaLit+BalconyWide"), (-2.6, "GothicLit+BalconySmall"), (-4.3, "GothicDark")]),
        (8.2, [(3.7, brown), (1.2, brown), (-1.3, "SquareLit+ShuttersBrown"), (-3.8, brown)])], seed=8)
    palazzo(s, stock, "PalazzoOchreR2", "PalazzoCream", stone, 9.0, 8.8, (7, top, -7.3), RIGHT, [
        (0, [(2.8, door), (0, "GothicDark"), (-2.6, door)]),
        (3.6, [(2.6, "GothicLit+BalconySmall"), (-.8, "LoggiaLit+BalconyWide"), (-3.6, "GothicDark")]),
        (6.8, [(-3.2, green), (-1.0, green), (1.2, "SquareLit+ShuttersGreen"), (3.4, green)])], seed=6, chimneys=[(1.5, -1.5)])
    for x, z, yaw, kind in ((-7, 3.2, LEFT, "Red"), (7, 1.8, RIGHT, "Blue"), (7, -6.5, RIGHT, "Red")):
        stock.put("Drape" + kind, turned((0, top + 4.1 + (-.5 if z < -6 else 0) + .72, .67), yaw, (x, 0, z)), yaw)

    footbridge(s, "RialtoCanalBridge", ["OldBrick", stone, "PavingC"], (0, 0, -13.6), span=8.9, width=2.8, rise=2.3, thick=.5, landing=1.6, parapet=.85, sides=34)
    s.mesh("SanMarcoBellCampanile", campanile(19, 3.4), ["CampanileTerracottaBrick", stone, "SpirePatinaCopper", "DarkGlass", "HemGold"], (.4, .3, -31), (0, 12, 0))
    s.mesh("PiazzaShore", box(60, 1.0, 14), "PavingA", (0, -.5, -33))
    palazzo(s, stock, "PiazzaHouse", "PalazzoCream", stone, 9, 7.2, (-13, .5, -29), 0, [
        (0, [(-2.6, door), (0, door), (2.6, door)]), (3.5, [(-2.9, "GothicDark"), (-1, "GothicLit"), (1, "GothicDark"), (2.9, "GothicLit")])], seed=20)
    for part, y in (("", 0), ("Cornice", 7.2)): s.instance("PiazzaHouse" + part, "PiazzaHouseEast" + part, (13.5, .5 + y, -29))
    for x, part in ((10.9, door), (13.5, door), (16.1, door)): stock.put(part, (x, .5, -29))
    for x, part in ((10.6, "GothicLit"), (12.5, "GothicDark"), (14.5, "GothicLit"), (16.4, "GothicDark")): stock.put(part, (x, 4.0, -29))
    for x in (9.6, 11.6, 13.5, 15.4, 17.4): stock.put("Eaves", (x, 8.48, -29.55), 0, 1, 16)

    s.mesh("MuranoQuayPlinth", plinth(), stone, (-4.95, top, 2.9))
    s.mesh("MuranoSwirlAmphora", amphora(), ["VenetianMuranoGlass", "GoldFiligreeTrim"], (-4.95, top + 1.0, 2.9), (0, 20, 0), 1.05)
    s.instance("MuranoQuayPlinth", "MuranoOrbPlinth", (4.95, top, 2.9))
    s.mesh("MuranoArtOrb", sphere(.42, 44, 22), "VenetianMuranoGlass", (4.95, top + 1.5, 2.9))
    s.mesh("MuranoOrbStand", lathe([(0, 0), (.3, 0), (.31, .03), (.2, .07), (.17, .11), (.24, .16), (.22, .16), (0, .1)], 40), "HemGold", (4.95, top + 1.0, 2.9))

    stock.add("VeniceLantern", lambda: lamp(3.5, 3, .6, 4), [iron, "WarmPalazzoGlow"])
    for x, z, yaw in ((-4.95, .8, 0), (4.95, .8, 180), (-4.95, -8.0, 40), (4.95, -8.0, 220)): stock.put("VeniceLantern", (x, top, z), yaw)
    stock.add("VenetianGondola", lambda: gondola(8.2), ["GondolaLacquer", "HemGold", "FelzeVelvet", "DoorWood", "Steel"])
    stock.put("VenetianGondola", (1.55, .06, 3.4), 190)
    stock.put("VenetianGondola", (-3.25, .06, -4.6), 178)
    stock.put("VenetianGondola", (3.3, .06, -7.0), 3)
    for x, z, lean, kind in ((-3.95, 6.2, 2, "Red"), (-3.8, 1.6, -2, "Red"), (-3.9, -1.2, 2, "Blue"), (-3.85, -8.6, -1, "Red"),
                             (3.95, 6.3, -2, "Red"), (3.85, 2.0, 2, "Red"), (3.9, -2.6, -2, "Blue"), (3.85, -11.0, 1, "Red")):
        stock.put("Palina" + kind, (x, -.9, z), 0, 1.1, lean)

    s.tool("environment_set", preset="sunset", backgroundColor=[.74, .42, .24], exposureStops=-.3, ambientIntensity=.45, hdriRotationDegrees=-24.0,
           hdriBackgroundBlur=0.0, hdriVisibleInBackground=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="goldenHour", filmGrain=.04, anamorphicGlare=.12, vignetteIntensity=.18)
    s.tool("configure_atmosphere", fogDensity=.005, fogColor=[.8, .5, .36], fogHeightFalloff=.08, fogBaseHeight=2.2, fogStartDistance=18.0, fogMaxOpacity=.4)
    s.camera = "VeniceGrandCanalCam"

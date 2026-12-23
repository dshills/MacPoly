"""Venetian Canal Twilight: a stone and brick footbridge over a narrow canal, with gothic palazzi, lamps and a gondola."""
from kit import *
from scenes.parts_coast import *

LEFT, RIGHT = 90, -90
OLD = ["GrandCanal", "LeftQuay", "RightQuay", "RialtoFootbridge", "PalazzoLeft", "PalazzoRight", "LeftCanalArch", "RightCanalArch",
       "CorniceLeft", "CorniceRight", "WinL1", "WinL2", "WinR1", "WinR2", "CanalLamp_L", "CanalLamp_R", "VenetianGondola", "GondolaCushion",
       "MooringPole_L", "MooringPole_R", "DistantCampanile", "CampanileBelfry", "CampanileSpire", "configure_atmosphere", "configure_post_process", "environment_set"]


def build(s):
    s.base(drop=OLD, change={
        "CanalWater": dict(baseColor=[.012, .045, .05, 1], roughness=.03),
        "IstrianStone": dict(baseColor=[.60, .56, .48, 1], roughness=.72),
        "PalazzoOchre": dict(baseColor=[.60, .31, .12, 1], roughness=.86, surfacePattern="venetianPlaster", patternScale=.9),
        "PalazzoTerracotta": dict(baseColor=[.46, .13, .085, 1], roughness=.86, surfacePattern="venetianPlaster", patternScale=.9),
        "CrimsonVelvet": dict(baseColor=[.36, .02, .035, 1]),
        "WarmLampGlass": dict(emissive=[3.4, 1.9, .65]),
        "WarmWindowGlow": dict(baseColor=[.9, .55, .22, 1], emissive=[1.15, .55, .15]),
        "LampLight_L": dict(position=[-2.42, 2.95, -.55], intensity=30.0, range=16.0),
        "LampLight_R": dict(position=[2.42, 2.95, -.55], intensity=30.0, range=16.0),
        "TwilightKey": dict(position=[5, 12, 14], intensity=1.6)})
    venice_materials(s)
    s.material("PalazzoRose", (.55, .30, .24), .86, surfacePattern="venetianPlaster", patternScale=.9)
    s.material("PalazzoCream", (.58, .47, .31), .86, surfacePattern="venetianPlaster", patternScale=.9)
    s.material("TowerBrick", (.42, .15, .09), .9, surfacePattern="brick", patternScale=2.4)
    stone = "IstrianStone"
    stock = venice_stock(s, stone, "WarmWindowGlow", "WroughtIron")

    sea(s, "GrandCanal", "CanalWater", (.55, 10), 0, spread=80, near=1.2, far=260, rows=62, columns=44, wave=.035, size=1.1, calm=30, chop=.02)
    top = .42
    for side, x0, x1 in ((-1, -4.0, -2.7), (1, 2.7, 4.0)):
        quay(s, stock, "QuayLeft" if side < 0 else "QuayRight", x0, x1, -9.0, 8.0, top, side, [stone, "DampStone", "PavingA", "PavingB", "PavingC"])

    door, lit, dark = "DoorArch", "SquareLit+ShuttersGreen", "SquareDark+ShuttersGreen"
    palazzo(s, stock, "PalazzoLeft", "PalazzoOchre", stone, 10.6, 9.6, (-4, top, 1.2), LEFT, [
        (0, [(-3.9, door), (-1.5, "GothicDark"), (.9, door), (3.3, "WallLantern")]),
        (3.75, [(-3.8, "GothicLit+BalconySmall"), (-.9, "LoggiaLit+BalconyWide"), (2.4, "GothicDark+BalconySmall"), (4.2, "GothicLit")]),
        (7.4, [(-3.9, dark), (-1.4, lit), (1.1, dark), (3.6, dark)])], seed=3)
    palazzo(s, stock, "PalazzoRight", "PalazzoTerracotta", stone, 10.6, 10.0, (4, top, 1.2), RIGHT, [
        (0, [(4.0, door), (1.7, "GothicLit"), (-.6, door), (-3.0, "GothicDark")]),
        (3.75, [(3.9, "GothicDark"), (1.4, "GothicLit+BalconySmall"), (-1.6, "LoggiaLit+BalconyWide"), (-4.4, "GothicDark")]),
        (7.5, [(3.7, "SquareLit+ShuttersBrown"), (1.2, "SquareDark+ShuttersBrown"), (-1.3, "SquareDark+ShuttersBrown"), (-3.8, "SquareLit+ShuttersBrown")])], seed=8)
    palazzo(s, stock, "PalazzoFarLeft", "PalazzoRose", stone, 7.0, 7.8, (-3.5, .0, -13.0), LEFT, [
        (.3, [(-2, door), (1.2, "GothicLit")]), (3.5, [(-1.25, "LoggiaDark"), (2.2, "GothicLit")]), (5.9, [(-2, dark), (0, lit), (2, dark)])], seed=5, chimneys=[(-2, -1.4)])
    palazzo(s, stock, "PalazzoFarRight", "PalazzoCream", stone, 7.0, 7.2, (3.5, .0, -13.0), RIGHT, [
        (.3, [(2, door), (-1.2, "GothicDark")]), (3.4, [(1.6, "LoggiaLit"), (-2.0, "GothicDark")]), (5.6, [(-2, lit), (0, dark), (2, dark)])], seed=6, chimneys=[(1.5, -1.3)])

    for x, y, kind in ((-5.0, 3.4, "GothicLit"), (-6.6, 3.4, "GothicDark"), (-5.0, 5.9, dark), (5.0, 3.3, "GothicDark"), (5.0, 5.4, lit)):
        for part in kind.split("+"): stock.put(part, (x, y, -9.5), 0)

    footbridge(s, "RialtoFootbridge", ["OldBrick", stone, "PavingC"], (0, 0, -4.2), span=5.5, width=2.3, rise=1.75, thick=.44, landing=1.1, parapet=.8, sides=30)
    s.mesh("DistantCampanile", campanile(15.5, 2.7), ["TowerBrick", stone, "ShutterGreen", "DarkGlass", "PolishedBrass"], (.9, .2, -34), (0, 8, 0))

    stock.add("CanalLamp", lambda: lamp(3.2), ["WroughtIron", "WarmLampGlass"])
    stock.put("CanalLamp", (-3.05, top, -.95), 0)
    stock.put("CanalLamp", (3.05, top, -.95), 180)
    s.mesh("VenetianGondola", gondola(7.2), ["GondolaLacquer", "PolishedBrass", "CrimsonVelvet", "DoorWood", "Steel"], (-.95, .06, 1.9), (0, 174, 0))
    for x, z, lean in ((-2.35, 4.2, 2), (-2.3, .5, -3), (2.35, 3.2, -2), (2.3, -.6, 2)):
        stock.put("PalinaRed" if x < 0 else "PalinaBlue", (x, -.9, z), 0, tilt=lean)
    for x, z, yaw in ((-3.75, 2.9, 90), (3.75, 4.3, -90)): stock.put("WindowBox", (x, top, z), yaw)

    s.tool("environment_set", preset="sunset", backgroundColor=[.05, .08, .16], exposureStops=-.3, ambientIntensity=.3, hdriRotationDegrees=152.0,
           hdriBackgroundBlur=.1, hdriVisibleInBackground=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", vignetteIntensity=.2)
    s.tool("configure_atmosphere", fogDensity=.02, fogColor=[.2, .22, .32], fogHeightFalloff=.2, fogBaseHeight=.15, fogStartDistance=9.0, fogMaxOpacity=.7)
    s.camera = "CanalHeroCam"

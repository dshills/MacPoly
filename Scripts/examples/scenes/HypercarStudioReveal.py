from scenes.parts_car import *

DECK = .12


def build(s):
    """A crimson mid-engined hypercar on a lit turntable, under long softbox ribbons."""
    s.spp = 1280  # quick to render, and dark gloss shows every speckle
    s.tool("scene_new", template="empty", name="HypercarStudioReveal")
    s.material("LiquidCrimsonPaint", (.36, .002, .007), .34, .12, clearcoat=1.0, clearcoatRoughness=.02)
    s.material("TintedCanopyGlass", (.008, .010, .013), .03, .1, clearcoat=1.0, clearcoatRoughness=.01)
    s.material("ForgedCarbonAero", (.030, .032, .036), .3, .2, clearcoat=.7, clearcoatRoughness=.08, surfacePattern="carbonWeave", patternScale=14, doubleSided=True)
    s.material("PanelGap", (.004, .004, .004), .7, doubleSided=True)
    s.material("IntakeMesh", (.008, .008, .009), .5, .3, doubleSided=True, surfacePattern="hexMosaic", patternScale=22)
    s.material("LampGlass", (.010, .011, .013), .04, .2, clearcoat=1.0, clearcoatRoughness=.01, doubleSided=True)
    s.material("SignatureLEDBlade", (1, .97, .9), .3, emissive=[9, 9.4, 10], doubleSided=True)
    s.material("TailLED", (1, .05, .03), .3, emissive=[7, .25, .12], doubleSided=True)
    s.material("PerformanceTire", (.018, .018, .019), .72)
    s.material("TyreLettering", (.30, .30, .30), .7)
    s.material("ForgedBrushedRim", (.62, .63, .66), .2, 1.0, doubleSided=True)
    s.material("DarkMetal", (.05, .05, .055), .4, .9)
    s.material("BrakeSteel", (.50, .50, .52), .3, 1.0)
    s.material("GoldBrakeCaliper", (.92, .56, .10), .3, .5, clearcoat=.8, clearcoatRoughness=.06)
    s.material("WhitePaint", (.85, .85, .85), .4)
    s.material("StudioObsidianFloor", (.018, .020, .024), .16, .1, clearcoat=.6, clearcoatRoughness=.08)
    s.material("TurntableDeck", (.030, .032, .037), .3, .5, clearcoat=.4, clearcoatRoughness=.1)
    s.material("DeckTrim", (.55, .57, .6), .25, 1.0)
    s.material("StudioWall", (.045, .050, .062), .6)
    s.material("TurntableRimGlow", (.3, .7, 1), .5, emissive=[1.0, 2.6, 4.6])
    s.material("SoftboxLightStrip", (1, .98, .95), .5, emissive=[5, 4.9, 4.7])

    # Stage.
    floor = Mesh()
    for i in range(12):
        floor.join(box(1.992, .06, 1.992, .004, 1), ((i - 5.5) * 2, -.06, 0))
    s.mesh("KeynoteStageFloor", floor, "StudioObsidianFloor", (0, 0, 11))
    for j in range(1, 12):
        s.instance("KeynoteStageFloor", f"KeynoteStageFloor{j + 1}", (0, 0, 11 - 2 * j))
    s.mesh("RevealTurntable", lathe([(0, 0), (3.38, 0), (3.38, .035), (3.42, .035), (3.42, .105), (3.405, .12), (3.2, .12), (3.2, .116), (3.17, .116), (3.17, .12), (0, .12)], 160), "TurntableDeck")
    s.mesh("TurntableTrim", torus(3.42, .008, 160, 8).join(torus(3.185, .006, 160, 6), (0, .010, 0)), "DeckTrim", (0, .108, 0))
    s.mesh("TurntableNeonRing", torus(3.41, .012, 160, 8), "TurntableRimGlow", (0, .022, 0))
    wall = Mesh()
    for i in range(33):
        a = -1.25 + 2.5 * i / 32
        wall.join(box(.70, 5.2, .10, .02, 1), (-10.6 * sin(a), 0, -10.6 * cos(a) + 1), (0, a * 180 / pi, 0))
    s.mesh("StudioWall", wall, "StudioWall")

    # Car.
    at = (0, DECK, 0)
    body, arches = shell()
    s.mesh("ApexV12Hypercar", body, "LiquidCrimsonPaint", at)
    lip = Mesh()
    for line in arches:
        for side in (-1, 1):
            lip.join(tube([(side * (x - .004), y, z) for x, y, z in resample(line, 40)], .009, 8, caps=True))
    s.mesh("ArchTrim", lip, "ForgedCarbonAero", at)
    s.mesh("Canopy", canopy(), ["LiquidCrimsonPaint", "TintedCanopyGlass", "PanelGap"], at)
    s.mesh("CanopyTrim", canopy_trim(), ["PanelGap", "ForgedCarbonAero"], at)
    s.mesh("PanelGaps", seams(), "PanelGap", at)
    s.mesh("Headlights", lamps(), ["LampGlass", "SignatureLEDBlade"], at)
    s.mesh("Intakes", intakes(), ["IntakeMesh", "ForgedCarbonAero"], at)
    s.mesh("Underside", underside(), ["ForgedCarbonAero", "PanelGap"], at)
    s.mesh("RearWing", wing(), ["ForgedCarbonAero", "LiquidCrimsonPaint"], at)
    s.mesh("Mirrors", both(mirror()), "ForgedCarbonAero", at)
    s.mesh("TailLights", tail(), ["LampGlass", "TailLED", "BrakeSteel"], at)
    badge = [p for p in on(SHELL, [(0, 2.20)], TOP_VIEW, .002, t_range=(0, .1), v_range=(.05, .3))][0]
    s.mesh("NoseBadge", cylinder(.026, .004, 40, bevel=.0015).join(lettering("M", .024, .16, .001), (0, .004, 0), slot=1), ["LampGlass", "WhitePaint"], add(at, badge[0]), (atan2(badge[1][2], badge[1][1]) * 180 / pi, 0, 0))

    tyre = ["PerformanceTire", "ForgedBrushedRim", "DarkMetal", "GoldBrakeCaliper", "TyreLettering"]
    # Both meshes revolve around local Y. Spin first, then turn the axle out along ±X.
    # Place each front caliper toward the rear and each rear caliper toward the front.
    s.mesh("Wheel_FL", wheel_parts(.355, .27), tyre, (.845, DECK + .355, FRONT[0]), (0, 18, -90))
    s.instance("Wheel_FL", "Wheel_FR", (-.845, DECK + .355, FRONT[0]), (0, 40, 90))
    s.instance("Wheel_FL", "Wheel_RL", (.850, DECK + .370, REAR[0]), (0, -9, -90), (1.042, 1.18, 1.042))
    s.instance("Wheel_FL", "Wheel_RR", (-.850, DECK + .370, REAR[0]), (0, 62, 90), (1.042, 1.18, 1.042))
    s.mesh("Brake_FL", brake(.355), ["BrakeSteel", "GoldBrakeCaliper", "DarkMetal", "WhitePaint"], (.80, DECK + .355, FRONT[0]), (0, 90, -90))
    s.instance("Brake_FL", "Brake_FR", (-.80, DECK + .355, FRONT[0]), (0, 90, 90))
    s.instance("Brake_FL", "Brake_RL", (.805, DECK + .370, REAR[0]), (0, -90, -90))
    s.instance("Brake_FL", "Brake_RR", (-.805, DECK + .370, REAR[0]), (0, -90, 90))

    # Light ribbons and lighting.
    for name, x, y, w, d, turn in (("LightRibbon_Center", 0, 3.75, .42, 7.0, 0), ("LightRibbon_SideL", 2.3, 3.3, .26, 6.4, -20), ("LightRibbon_SideR", -2.3, 3.3, .26, 6.4, 20)):
        s.mesh(name, box(w, .05, d, .01, 2), "SoftboxLightStrip", (x, y, 0), (0, 0, turn))
    s.tool("environment_set", preset="studio", backgroundColor=[.012, .014, .02], exposureStops=0.0, ambientIntensity=.10, hdriRotationDegrees=50.0, hdriVisibleInBackground=False)
    light(s, "OverheadKeyRibbon", (.3, 3.6, .3), (0, .6, 0), (1.4, 5.4), (1, .98, .95), 9)
    light(s, "FrontRimSoftbox", (4.6, 1.5, 2.4), (0, .6, .4), (3.2, .9), (.84, .91, 1), 7)
    light(s, "NoseSoftbox", (.8, 2.2, 6.2), (0, .5, 1.5), (2.6, .7), (1, .97, .92), 5)
    light(s, "RearWarmAccent", (-4.2, 1.9, -3.2), (0, .7, -.4), (2.4, 1.2), (1, .66, .40), 9)
    light(s, "WallWash", (0, .5, -5.5), (0, 2.6, -9.6), (7, .3), (.40, .62, 1), 7)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx")
    camera(s, "HypercarHeroCam", (3.75, 1.38, 4.75), (.02, .60, .12), 41, 6.3, 5.3)

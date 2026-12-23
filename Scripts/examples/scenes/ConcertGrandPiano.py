"""A concert grand on a hall stage: real keys, strings, plate and pedals, a pleated velvet curtain, and a moulded proscenium with sconces."""
from scenes.parts_interior import *


def sconce():
    """A two-arm wall light that faces +Z. Slots: brass, shade."""
    m = Mesh()
    m.join(lathe([(0, 0), (.075, 0), (.08, .01), (.06, .022), (.03, .03), (0, .034)], 32), rot=(90, 0, 0))
    m.join(blade([(0, -.20, .012), (0, .0, .02), (0, .22, .012)], [.012, .035, .008], .012, (0, 0, 1), 10))
    for s in (-1, 1):
        m.join(tube(smooth_line([(0, -.05, .02), (s * .06, -.12, .08), (s * .13, -.08, .13), (s * .15, .02, .14)], 5), .007, 8))
        m.join(lathe([(0, 0), (.03, .0), (.034, .012), (.012, .02), (.011, .07), (0, .07)], 20), (s * .15, .02, .14))
        m.join(lathe([(.062, .07), (.045, .19), (.043, .19), (.060, .07)], 28, 1), (s * .15, .02, .14))
    return m


def build(s):
    s.spp = 1280  # quick to render, and the polished lid shows every speckle
    bare(s, ["StageKeySoftbox", "CoolBlueStageRim", "OverheadStageSpot", "configure_atmosphere"], {
        "PianoEbonyLacquer": {"baseColor": [.012, .012, .014, 1], "roughness": .09, "metallic": 0},
        "HallMarble": {"baseColor": [.62, .54, .44, 1], "roughness": .5, "surfacePattern": "marble", "patternScale": 1.1},
        "StageCurtain": {"doubleSided": True, "baseColor": [.26, .012, .02, 1], "sheenColor": [.5, .06, .08]},
        "CognacLeather": {"baseColor": [.16, .045, .014, 1], "roughness": .42},
        "HallSconceGlow": {"emissive": [2.6, 1.5, .55], "doubleSided": True},
        "ConcertHeroCam": {"position": [2.95, 1.86, 4.35], "target": [-.22, .98, -.25], "focalLengthMM": 36.0}})
    s.focus = 5.2
    s.material("OakA", (.23, .115, .05), .30, clearcoat=.5, clearcoatRoughness=.18, surfacePattern="woodGrain", patternScale=9)
    s.material("OakB", (.19, .09, .038), .34, clearcoat=.45, clearcoatRoughness=.2, surfacePattern="woodGrain", patternScale=9)
    s.material("OakC", (.27, .14, .065), .30, clearcoat=.5, clearcoatRoughness=.18, surfacePattern="woodGrain", patternScale=9)
    s.material("Spruce", (.55, .33, .13), .38, clearcoat=.5, surfacePattern="woodGrain", patternScale=5)
    s.material("EbonyKeys", (.012, .011, .012), .28)
    s.material("Felt", (.35, .02, .03), .95)
    s.material("StringSteel", (.75, .76, .78), .22, 1.0)
    s.material("StringCopper", (.72, .33, .15), .28, 1.0)
    s.material("PanelPaint", (.36, .27, .19), .55)
    s.material("Gilding", (.80, .55, .22), .32, 1.0)
    s.material("Fringe", (.62, .40, .14), .55, .6)
    s.material("Paper", (.86, .83, .75), .8)

    floor = boards(6, 6, .13, 4, 3, 2.2)
    tile_floor(s, "ConcertStage", floor, 6, ["OakA", "OakB", "OakC"], -9, 9, -5.4, 6.6)
    s.mesh("SteinwayConcertGrand", grand_piano(38), ["PianoEbonyLacquer", "CastGoldHarp", "IvoryKeys", "EbonyKeys", "Felt", "StringSteel", "Spruce", "StringCopper"], (-.15, 0, 0), (0, -34, 0))
    s.mesh("ConcertPianoBench", piano_bench(), ["PianoEbonyLacquer", "CognacLeather", "CastGoldHarp"], (-1.07, 0, 1.38), (0, -34, 0))
    music = Mesh()
    for k, side in enumerate((-1, 1)):
        music.join(heightfield(.21, .29, lambda x, z: .012 * sin((x * side + .105) / .21 * pi) * 1.2, 8, 1), (side * .106, 0, 0), (0, 0, side * 2))
        for i in range(8):
            for line in range(5): music.join(box(.17, .0006, .0007, slot=1), (side * .106, .0165, -.118 + .032 * i + line * .0032))
    at = rotate((0, 1.139, .752), (0, -34, 0))
    s.mesh("SheetMusic", music, ["Paper", "EbonyKeys"], add((-.15, 0, 0), at), (0, 0, 0))
    s.calls.pop()
    s.tool("object_transform", object="SheetMusic", translation=list(add((-.15, 0, 0), at)), rotationDegrees=[74, -34, 0], scale=[1, 1, 1])

    # The proscenium, its columns and the curtain behind them.
    s.mesh("BackVelvetCurtain", curtain(5.6, 6.2, 17, .11, 3, 8, 12), "StageCurtain", (-2.8, .02, -4.1))
    s.instance("BackVelvetCurtain", "BackVelvetCurtain_R", (2.78, .02, -4.12))
    s.mesh("CurtainHem", rail(12, [(0, 0), (.02, 0), (.024, .05), (.012, .07), (0, .07)]), "Fringe", (0, .0, -4.32))
    s.mesh("HallProsceniumArch", moulded_arch(7.4, 3.2, .5, .55, .8, 20), "HallMarble", (0, 0, -3.35))
    s.mesh("HallCol_L", doric(5.4, .25, 22), "HallMarble", (-4.75, .0, -2.95))
    s.instance("HallCol_L", "HallCol_R", (4.75, 0, -2.95))
    wall = panel_wall(5.0, 6.4, 3, 1.05)
    s.mesh("HallPanels_L", wall, ["PanelPaint", "Gilding"], (-6.9, 0, -3.3))
    s.instance("HallPanels_L", "HallPanels_R", (6.9, 0, -3.3))
    s.instance("HallPanels_L", "HallPanels_Side", (-6.6, 0, -.8), (0, 90, 0))
    s.instance("HallPanels_L", "HallPanels_Side2", (-6.6, 0, 4.2), (0, 90, 0))
    s.mesh("HallSconce_L", sconce(), ["CastGoldHarp", "HallSconceGlow"], (-5.75, 2.25, -3.26))
    s.instance("HallSconce_L", "HallSconce_R", (5.75, 2.25, -3.26))
    s.instance("HallSconce_L", "HallSconce_Side", (-6.56, 2.25, -.8), (0, 90, 0))

    s.tool("object_add_light", name="OverheadStageSpot", kind="spot", position=[1.6, 5.4, 2.6], target=[-.1, .85, -.1], color=[1, .88, .70], intensity=170, range=16, innerConeDegrees=16, outerConeDegrees=34, castsShadows=True)
    s.tool("add_area_light", name="StageKeySoftbox", position=[4.2, 3.4, 1.6], target=[0, .9, -.4], width=2.4, height=2.0, color=[1, .88, .72], intensity=11, castsShadows=True)
    s.tool("add_area_light", name="CoolBlueStageRim", position=[-4.6, 3.6, -1.6], target=[-.2, .9, 0], width=1.6, height=1.6, color=[.55, .72, 1], intensity=8, castsShadows=True)
    s.tool("object_add_light", name="CurtainWash", kind="spot", position=[-1.5, 5.6, -1.2], target=[.8, 1.6, -4.1], color=[1, .80, .62], intensity=42, range=12, innerConeDegrees=20, outerConeDegrees=62, castsShadows=True)
    for x in (-5.75, 5.75):
        s.tool("object_add_light", name=f"SconceGlow_{'L' if x < 0 else 'R'}", kind="point", position=[x, 2.55, -2.75], color=[1, .72, .40], intensity=5, range=5, castsShadows=False)

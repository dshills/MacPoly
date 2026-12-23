from scenes.parts_chess import *

SQUARE, TOP = .06, .024
# Closed Ruy Lopez after twelve moves. Each side has lost a pawn.
GOLD = "Kg1 Qd1 Ra1 Re1 Bc1 Bc2 Nd2 Nf3 Pa2 Pb2 Pc3 Pe4 Pf2 Pg2 Ph3"
TITANIUM = "Kg8 Qc7 Ra8 Rf8 Bc8 Be7 Nf6 Na5 Pa6 Pb5 Pc5 Pe5 Pf7 Pg7 Ph7"


def place(square):
    return ((ord(square[0]) - 97 - 3.5) * SQUARE, TOP, (3.5 - (int(square[1]) - 1)) * SQUARE)


def board():
    """Slots: 0 light stone, 1 dark stone, 2 walnut, 3 gold."""
    m = Mesh()
    side = 8 * SQUARE
    for c in range(8):
        for r in range(8):
            m.join(box(SQUARE - .0008, .006, SQUARE - .0008, .0009, 2), ((c - 3.5) * SQUARE, TOP - .006, (r - 3.5) * SQUARE), slot=(c + r) % 2)
    m.join(box(side, .012, side), (0, .004, 0), slot=3)
    edge = lambda half: [(half * a, half * b) for a, b in ((1, 1), (-1, 1), (-1, -1), (1, -1))]
    m.join(plate(edge(side / 2 + .0035), .0236, .0006, edge(side / 2 + .0002), 3))
    half = side / 2 + .058
    for k in range(4):
        shape = [(-side / 2 - .0035, 0), (side / 2 + .0035, 0), (half, -.0545), (-half, -.0545)]
        m.join(plate(shape[::-1], .0225, .0016, slot=2, steps=3), rotate((0, 0, side / 2 + .0035), (0, 90 * k, 0)), (0, 90 * k, 0))
    m.join(plate(edge(half + .006), .009, .002, slot=2, steps=3))
    for k in range(4):
        for i in range(8):
            text = "ABCDEFGH"[i] if k % 2 == 0 else str(8 - i if k == 1 else i + 1)
            at = {0: ((i - 3.5) * SQUARE, half - .028), 2: ((i - 3.5) * SQUARE, -half + .028), 1: (half - .028, (i - 3.5) * SQUARE), 3: (-half + .028, (3.5 - i) * SQUARE)}[k]
            m.join(lettering(text, .0115, .13, .0005), (at[0], .0222, at[1]), (0, 180 if k == 2 else 0, 0), slot=3)
    for k in range(4):
        shape = [(-half + .012, .0006), (half - .012, .0006), (half - .012, -.0006), (-half + .012, -.0006)]
        m.join(plate(shape[::-1], .0004, slot=3), rotate((0, .0223, half - .011), (0, 90 * k, 0)), (0, 90 * k, 0))
    return m


def clock():
    """A two-faced chess clock. Slots: 0 wood, 1 dial, 2 brass, 3 black."""
    m = plate(round_rect(.23, .115, .02), .055, .004, steps=3)
    m = Mesh().join(m, (0, .0675, 0), (90, 0, 0)).join(box(.25, .012, .075, .003, 3), (0, 0, .0275))
    for x in (-.056, .056):
        m.join(cylinder(.044, .003, 64, slot=1), (x, .068, .0545), (90, 0, 0))
        m.join(Mesh().join(torus(.0445, .0028, 64, 12, 2), rot=(90, 0, 0)), (x, .068, .056))
        for i in range(12):
            a = tau * i / 12
            m.join(box(.0022 if i % 3 else .0036, .009, .001), (x + .037 * sin(a), .068 + .037 * cos(a), .0575), slot=3) if i % 3 == 0 and i % 6 == 0 else m.join(cylinder(.0017, .001, 12, slot=3), (x + .037 * sin(a), .068 + .037 * cos(a), .0572), (90, 0, 0))
        for a, l, w in ((40 if x < 0 else -70, .031, .0022), (-50 if x < 0 else -25, .021, .003)):
            hand = plate([(-w / 2, -.005), (w / 2, -.005), (w / 4, l), (-w / 4, l)], .0008, slot=3)
            m.join(Mesh().join(hand, rot=(90, 0, 0)), (x, .068, .0585), (0, 0, a))
        m.join(cylinder(.008, .014, 32, bevel=.002, slot=2), (x, .125, .0275))
    return m


def candle(height):
    """Slots: 0 brass, 1 wax, 2 flame."""
    m = lathe(turned([(0, 0), (.036, 0)], [(.036, 0), (.037, .003), (.03, .007), (.012, .012), (.007, .03)], [(.007, .03), (.011, .036), (.007, .042)], [(.007, .042), (.006, height - .03), (.012, height - .012)],
                     [(.012, height - .012), (.02, height - .01), (.02, height - .007), (.01, height - .006)]), 48)
    m.join(cylinder(.0095, .07, 32, .008, .0015, 1), (0, height - .008, 0))
    return m.join(lathe([(0, 0), (.0028, .004), (.0036, .009), (.0024, .018), (0, .028)], 20, 2, crease=90), (0, height + .064, 0))


def build(s):
    """Staunton chessmen in gold and anodized titanium on a stone board, seen low from behind the gold knight."""
    s.spp = 1280  # the blurred background needs many samples
    s.tool("scene_new", template="empty", name="GrandChessAtelier")
    s.material("ChessPiecesGold", (.94, .62, .22), .16, 1.0)
    s.material("ChessPiecesAnodized", (.17, .10, .36), .2, 1.0, clearcoat=.6, clearcoatRoughness=.08, iridescence=.35, iridescenceThicknessNM=380)
    s.material("BoardMarble", (.72, .68, .60), .14, clearcoat=.6, clearcoatRoughness=.05, surfacePattern="marble", patternScale=16)
    s.material("BoardObsidian", (.018, .019, .024), .12, clearcoat=.8, clearcoatRoughness=.04, surfacePattern="marble", patternScale=11)
    s.material("BoardWalnut", (.17, .075, .032), .3, clearcoat=.7, clearcoatRoughness=.08, surfacePattern="woodGrain", patternScale=26)
    s.material("InlayGold", (.92, .65, .28), .24, 1.0)
    s.material("TableWalnut", (.16, .068, .03), .32, clearcoat=.5, clearcoatRoughness=.12, surfacePattern="woodGrain", patternScale=9)
    s.material("CrystalGobletGlass", (.99, 1, 1), .01, transmission=1.0, ior=1.5)
    s.material("RedWine", (.32, .005, .02), .02, transmission=.96, ior=1.34)
    s.material("ClockDial", (.86, .82, .72), .4)
    s.material("BlackEnamel", (.01, .01, .01), .3)
    s.material("CandleWax", (.86, .76, .58), .45, subsurface=.7, subsurfaceColor=[1, .62, .3])
    s.material("WarmCandleBokeh", (1, .7, .35), .5, emissive=[26, 13, 3.6])
    s.material("StudyWall", (.05, .032, .028), .7)

    table = Mesh()
    for i in range(9):
        table.join(box(3.2, .03, .2385, .0012, 1), (0, -.03, (i - 5.4) * .24))
    s.mesh("StudyTable", table, "TableWalnut")
    s.mesh("StudyWall", box(8, 4, .1), "StudyWall", (0, -1, -3.2))
    s.mesh("Chessboard", board(), ["BoardMarble", "BoardObsidian", "BoardWalnut", "InlayGold"])

    made = {}
    rng = random.Random(4)
    for side, material, pieces in (("Gold", "ChessPiecesGold", GOLD), ("Titanium", "ChessPiecesAnodized", TITANIUM)):
        for piece in pieces.split():
            kind, square = piece[0], piece[1:]
            name = f"{side}{NAMES[kind]}_{square}"
            turn = (180 if side == "Gold" else 0) + rng.uniform(-9, 9)
            if name == "GoldKnight_f3": turn = 118
            if name == "TitaniumKnight_f6": turn = 28
            if kind in made:
                recolor(s, s.instance(made[kind], name, place(square), (0, turn, 0), .001), material)
            else:
                s.mesh(name, PIECES[kind](), material, place(square), (0, turn, 0), (.001,) * 3)
                s.modifier(name, "subdivide", levels=1, pinBoundaryCorners=True)
                made[kind] = name
    recolor(s, s.instance(made["P"], "CapturedPawn", (.392, .0138, .115), (79.5, 0, 0), .001), "ChessPiecesAnodized")
    s.instance(made["P"], "CapturedPawnGold", (.40, 0, -.03), (0, 40, 0), .001)

    s.mesh("AtelierWineGlass", goblet(.21, .042, .036, .42, 40), ["CrystalGobletGlass", "RedWine"], (-.335, 0, -.30))
    s.modifier("AtelierWineGlass", "subdivide", levels=1)
    s.mesh("ChessClock", clock(), ["BoardWalnut", "ClockDial", "InlayGold", "BlackEnamel"], (.10, 0, -.58), (0, -5, 0))
    s.mesh("CandleBokeh1", candle(.075), ["InlayGold", "CandleWax", "WarmCandleBokeh"], (-.36, 0, -.85))
    for i, (x, z, k) in enumerate(((-.24, -.98, 1.35), (.38, -1.1, 1.2), (.52, -.95, 1.5), (-.68, -1.1, 1.6)), 2):
        s.instance("CandleBokeh1", f"CandleBokeh{i}", (x, 0, z), scale=k)

    s.tool("environment_set", preset="studio", backgroundColor=[.02, .016, .018], exposureStops=0.0, ambientIntensity=.2, hdriRotationDegrees=35.0, hdriVisibleInBackground=False)
    light(s, "KeySoftboxWarm", (.9, .85, .1), (0, .04, 0), (.6, .45), (1, .85, .66), 12)
    light(s, "RimSoftboxCool", (-.95, .65, -.7), (0, .05, 0), (.7, .4), (.6, .76, 1), 10)
    light(s, "FrontCard", (-.4, .6, 1.1), (0, .05, 0), (.6, .3), (1, .9, .8), 4)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx")
    camera(s, "ChessMacroCam", (.125, .135, .53), (.035, .052, .0), 50, 5.6, .455)

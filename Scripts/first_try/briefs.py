"""Ten things to build, each with the words an agent gets and the measurements that decide.

Whatever is measured is said in the brief. Lengths are in meters, Y is up and the front is +Z.
"""
import re

COMMON = ("It stands on the ground at y = 0, centered on x = 0 and z = 0, with its front toward +Z. Lengths are real, in meters. Every piece touches another, "
          "so nothing floats. Faces look outward. Give every object and material a name that says what it is. Keep it to {budget:,} triangles at most.")
PLAIN = re.compile(r"(cube|box|plane|sphere|uv ?sphere|geo ?sphere|cylinder|cone|torus|circle|mesh|object|node|material|default)?[ ._-]*\d*", re.I)


class Checks:
    def __init__(self, asset):
        self.asset, self.results = asset, []

    def __call__(self, what, passed, found):
        self.results.append({"check": what, "passed": bool(passed), "found": found})

    def near(self, what, value, low, high):
        self(what, value is not None and low <= value <= high, f"{'nothing there' if value is None else format(value, '.3f')}, wanted {low:g} to {high:g}")

    def size(self, **ranges):
        for axis, (low, high) in ranges.items():
            self.near({"x": "width", "y": "height", "z": "depth"}[axis], self.asset.size["xyz".index(axis)], low, high)


def common(check, budget, materials):
    a = check.asset
    ground = max(0.01 * a.size[1], 0.002)
    check("stands on the ground", abs(a.low[1]) <= ground, f"lowest point at y = {a.low[1]:.3f}")
    loose = a.loose()
    check("nothing floats", not loose, f"floating: {', '.join(loose[:5])}" if loose else "every piece is held")
    turned = sorted({p.name for p in a.pieces if p.volume < -1e-9 * a.reach ** 3})
    check("faces look outward", not turned, f"inside out: {', '.join(turned[:5])}" if turned else "all outward")
    check("within the triangle budget", a.triangles <= budget, f"{a.triangles:,} of {budget:,}")
    plain = sorted({p.name for p in a.pieces if PLAIN.fullmatch(p.name)})
    check("objects have names", not plain, f"plain: {', '.join(plain[:5])}" if plain else "all named")
    used = {m for p in a.pieces for m in p.materials}
    names = [a.materials[m].get("name", "") for m in used if m is not None]
    check(f"at least {materials} named material{'s' * (materials > 1)}", None not in used and len({n for n in names if not PLAIN.fullmatch(n)}) >= materials, ", ".join(sorted(names)) or "none")


def materials(asset, wanted):
    """The pieces with a material of some kind."""
    return [p for p in asset.pieces if any(m is not None and wanted(asset.materials[m]) for m in p.materials)]


def crate(check):
    a = check.asset
    check.size(x=(0.97, 1.03), y=(0.97, 1.03), z=(0.97, 1.03))
    for axis, sides in ((0, ("left", "right")), (1, ("bottom", "top")), (2, ("back", "front"))):
        others = [a.low[i] + a.size[i] / 2 for i in range(3) if i != axis]
        spans = a.solid(axis, others)
        for side, depth in zip(sides, (spans[0][0] - a.low[axis], a.high[axis] - spans[-1][1]) if spans else (None, None)):
            check.near(f"{side} panel lies back", depth, 0.018, 0.062)
        rim = a.solid(axis, [a.low[i] + 0.03 for i in range(3) if i != axis])
        check(f"frame along the edges, {sides[0]} to {sides[1]}", rim and sum(e - s for s, e in rim) > 0.95 * a.size[axis], f"{sum(e - s for s, e in rim):.2f} of {a.size[axis]:.2f} m")


def mug(check):
    a = check.asset
    check.size(y=(0.09, 0.11), z=(0.07, 0.1))
    down, across = a.solid(1, (0, 0)), a.solid(0, (a.size[1] / 2, 0))
    check("open at the top", down and down[-1][1] < 0.2 * a.size[1], f"in the middle it is filled up to {down[-1][1] if down else 0:.3f}")
    check("has a floor", bool(down), "there" if down else "none")
    wall = next((e - s for s, e in reversed(across) if e < 0), None)
    check.near("wall", wall, 0.0025, 0.0075)
    # Left wall, right wall, handle. The middle of the mug lies between the first two.
    walls = len(across) == 3 and across[0][1] < 0 < across[1][0]
    check("the handle leaves room for a finger, on the +X side", walls and across[2][0] - across[1][1] >= 0.02,
          f"{across[2][0] - across[1][1]:.3f} m of room" if walls else "a line through the middle does not meet wall, wall and handle in this order")


def barrel(check):
    a = check.asset
    check.size(y=(0.86, 0.94), x=(0.5, 0.75))
    ends = [max((s["size"][0] for s in a.cut(1, a.low[1] + a.size[1] * h)), default=0) for h in (0.02, 0.5, 0.98)]
    for name, end in (("bottom", ends[0]), ("top", ends[2])):
        check.near(f"belly against the {name}", ends[1] / end if end else None, 1.08, 1.4)
    metal = materials(a, lambda m: m.get("pbrMetallicRoughness", {}).get("metallicFactor", 1) >= 0.5)
    hoops = sorted((p.low[1] + p.high[1]) / 2 for p in metal if min(p.size[0], p.size[2]) > 0.4) if metal else []
    apart = [h for i, h in enumerate(hoops) if i == 0 or h - hoops[i - 1] > 0.05]
    check("two or more metal hoops", len(apart) >= 2, f"{len(apart)} at different heights")
    lid = a.solid(1, (0, 0))
    check("closed at the top", lid and lid[-1][1] > 0.9 * a.high[1], f"reaches {lid[-1][1] if lid else 0:.2f} m in the middle")


def chair(check):
    a = check.asset
    check.size(x=(0.36, 0.55), y=(0.8, 1.1), z=(0.36, 0.65))
    seat = [end for _, end in a.solid(1, (0, 0)) if end < 0.7]
    check.near("seat height", seat[-1] if seat else None, 0.42, 0.5)
    legs = a.cut(1, 0.15)
    check("four separate legs", len(legs) == 4, f"{len(legs)} at a height of 0.15 m")
    back = a.cut(1, a.high[1] * 0.85)
    middle = sum(s["area"] * (s["low"][1] + s["high"][1]) / 2 for s in back) / sum(s["area"] for s in back) if back else None
    check("the back is at -Z", middle is not None and middle < -0.1, f"z = {middle:.2f}" if back else "no back")


def table(check):
    a = check.asset
    check.size(x=(0.97, 1.03), y=(0.72, 0.76), z=(0.97, 1.03))
    top = max(a.cut(1, a.high[1] - 0.01), key=lambda s: s["area"], default=None)
    check.near("round top, as a share of its square", top["area"] / (top["size"][0] * top["size"][1]) if top else None, 0.75, 0.8)
    middle, foot = a.cut(1, a.size[1] / 2), a.cut(1, a.low[1] + 0.01)
    check("one column", len(middle) == 1 and max(middle[0]["size"]) < 0.25, f"{len(middle)} at half height, {max((max(s['size']) for s in middle), default=0):.2f} m wide")
    wide = [max(s["high"][i] for s in foot) - min(s["low"][i] for s in foot) for i in (0, 1)] if foot else [0]
    check("the foot is at least 0.4 m wide", min(wide) >= 0.4, f"{min(wide):.2f} m")


def lantern(check):
    a = check.asset
    check.size(x=(0.12, 0.25), y=(0.3, 0.42), z=(0.12, 0.25))
    clear = materials(a, lambda m: m.get("alphaMode") == "BLEND" or m.get("extensions", {}).get("KHR_materials_transmission", {}).get("transmissionFactor", 0) > 0)
    glow = materials(a, lambda m: max(m.get("emissiveFactor", (0,))) > 0)
    check("glass that shows what is behind it", clear, ", ".join(sorted({p.name for p in clear})) or "none")
    check("something inside glows", clear and any(all(min(c.low[i] for c in clear) <= g.low[i] and g.high[i] <= max(c.high[i] for c in clear) for i in (0, 2)) for g in glow),
          ", ".join(sorted({p.name for p in glow})) or "nothing glows")
    metal = materials(a, lambda m: m.get("pbrMetallicRoughness", {}).get("metallicFactor", 1) >= 0.5)
    check("metal frame", metal, ", ".join(sorted({p.name for p in metal})[:4]) or "none")
    room = 0
    for step in range(40):
        for axis in (0, 2):
            spans = a.solid(axis, (a.low[1] + a.size[1] * (0.7 + step * 0.0075), 0) if axis == 0 else (0, a.low[1] + a.size[1] * (0.7 + step * 0.0075)))
            room = max([room] + [t[0] - s[1] for s, t in zip(spans, spans[1:]) if s[1] < 0 < t[0]])
    check("a handle on top to reach through", room >= 0.03, f"{room:.3f} m of room, wanted 0.030")


def sword(check):
    a = check.asset
    check.size(y=(0.95, 1.05))
    def widest(height): return max(a.cut(1, a.low[1] + a.size[1] * height), key=lambda s: s["area"], default={"size": (0, 0)})["size"]
    blade, tip = widest(0.6), widest(0.99)
    check.near("blade width", blade[0], 0.035, 0.065)
    check.near("blade thickness", blade[1], 0.002, 0.012)
    check("runs to a point", 0 < tip[0] < 0.5 * blade[0], f"{tip[0]:.3f} m wide just below the tip")
    rows = [(0.02 + 0.01 * i, widest(0.02 + 0.01 * i)[0]) for i in range(45)]
    height, guard = max(rows, key=lambda r: r[1])
    check("guard at least twice as wide as the blade", guard >= 2 * blade[0], f"{guard:.3f} m")
    check.near("grip below the guard", height * a.size[1], 0.1, 0.3)
    def worn(share): return {m for p in a.pieces if p.low[1] <= a.low[1] + a.size[1] * share <= p.high[1] for m in p.materials}
    check("blade and grip differ in material", worn(0.6).isdisjoint(worn(height / 2)), "they do" if worn(0.6).isdisjoint(worn(height / 2)) else "the same")


def hut(check):
    a = check.asset
    check.size(x=(2.8, 4), y=(2.5, 4), z=(2.8, 4))
    doors = [n for n in a.nodes if n.lower() == "door"]
    parts = [p for p in a.pieces if p.name in doors]
    check("the door is an object named Door", parts, ", ".join(doors) or "none")
    inside = a.solid(1, (0, 0))
    check("a roof above and room inside", inside and inside[-1][0] > 2 and not any(s < 1.8 and e > 0.3 for s, e in inside), "from the floor up: " + ", ".join(f"{s:.2f}-{e:.2f}" for s, e in inside))
    if not parts:
        return
    low, high = [min(p.low[i] for p in parts) for i in range(3)], [max(p.high[i] for p in parts) for i in range(3)]
    check.near("door height", high[1] - low[1], 1.8, 2.15)
    check.near("door width", high[0] - low[0], 0.75, 1.05)
    check("the door is in the front", low[2] > 0.5, f"z = {low[2]:.2f}")
    pivot = a.nodes[doors[0]][12:15]
    check("the door turns at its hinge side", min(abs(pivot[0] - low[0]), abs(pivot[0] - high[0])) <= 0.05, f"it turns at x = {pivot[0]:.2f}, and its sides are at {low[0]:.2f} and {high[0]:.2f}")
    for x, y in ((0.5, 0.5), (0.15, 0.2), (0.85, 0.9)):
        at = (low[0] + (high[0] - low[0]) * x, low[1] + (high[1] - low[1]) * y)
        blocked = [s for s in a.solid(2, at, leave_out=doors) if s[1] > low[2] - 0.4 and s[0] < high[2] + 0.4]
        check(f"an opening behind the door, at {x:.0%} of its width", not blocked, "open" if not blocked else f"blocked at z = {blocked[0][0]:.2f}")


def ladder(check):
    a = check.asset
    check.size(x=(0.38, 0.52), y=(2.4, 2.6))
    rungs = sorted((s["low"][0] + s["high"][0]) / 2 for s in a.cut(0, 0, rows=500))
    check("eight rungs", len(rungs) == 8, str(len(rungs)))
    gaps = [b - a for a, b in zip(rungs, rungs[1:])]
    check("evenly spaced", gaps and max(gaps) - min(gaps) <= 0.05 * max(gaps) + 2 * a.size[1] / 500, f"{min(gaps):.3f} to {max(gaps):.3f} m apart" if gaps else "none")
    between = a.cut(1, (rungs[0] + rungs[1]) / 2) if len(rungs) > 1 else []
    check("two rails", len(between) == 2, str(len(between)))


def stairs(check):
    a = check.asset
    check.size(x=(0.97, 1.03), y=(0.88, 0.92), z=(1.36, 1.44))
    for i in range(5):
        spans = a.solid(1, (0, a.high[2] - 0.28 * (i + 0.5)))
        check.near(f"step {i + 1}", spans[-1][1] if spans else None, 0.18 * (i + 1) - 0.01, 0.18 * (i + 1) + 0.01)


BRIEFS = {
    "crate": (crate, 5000, 1, "Build a wooden crate, 1 m wide, high and deep. A frame runs along all twelve edges. The panels of all six sides lie 2 to 6 cm behind the frame."),
    "mug": (mug, 6000, 1, "Build a mug, 10 cm high and 8 to 9 cm across without the handle. It is open at the top, with a wall 3 to 7 mm thick and a floor. The round body, not the handle, is "
                          "centered on x = 0 and z = 0. The handle is on the +X side, around half the height, with at least 2 cm of room between it and the wall."),
    "barrel": (barrel, 8000, 2, "Build a closed wooden barrel, 90 cm high and 50 to 75 cm wide. Its belly is 10 to 35% wider than its ends. At least two metal hoops go around it at different heights, as pieces of their own."),
    "chair": (chair, 5000, 1, "Build a chair, 38 to 53 cm wide, 40 to 63 cm deep and 80 to 110 cm high. The seat is 43 to 49 cm high. It has four separate legs with no bars between them below 20 cm. The back is at the rear, toward -Z."),
    "table": (table, 5000, 1, "Build a round table, 1 m across and 74 cm high. The top is at least 2 cm thick. It stands on one central column under 25 cm wide, with a foot at least 40 cm wide."),
    "lantern": (lantern, 8000, 3, "Build a lantern to carry, 31 to 41 cm high and 13 to 24 cm wide and deep. It has a metal frame, glass that one can see through, something inside that glows, "
                                 "and a handle on top with at least 3 cm of room to reach through."),
    "sword": (sword, 5000, 2, "Build a sword that stands upright with the point at the top, 1 m long. The blade is 4 to 6 cm wide from left to right, 3 to 11 mm thick from front to back, and runs to a point. "
                              "The guard is at least twice as wide as the blade and 10 to 30 cm above the lower end. Blade and grip have materials of their own."),
    "hut": (hut, 15000, 2, "Build a hut that one can walk into, 2.8 to 4 m wide and deep and 2.5 to 4 m high, roof included. It has walls, a roof, and nothing standing in the middle. "
                           "The door is closed, in the middle of the front, and an object of its own named Door, 80 cm to 1 m wide and 1.8 to 2.1 m high. It turns at its hinge: its origin is at its left or right side. "
                           "Behind the door is a real opening in the wall."),
    "ladder": (ladder, 5000, 1, "Build a straight ladder that stands upright, 2.5 m high and 40 to 50 cm wide. It has two rails and exactly eight rungs, evenly spaced."),
    "stairs": (stairs, 5000, 1, "Build a flight of five steps, 1 m wide. Each step is 18 cm high and 28 cm deep. One goes up from the front at +Z toward the back at -Z."),
}


def words(name):
    _, budget, _, text = BRIEFS[name]
    return f"{text} {COMMON.format(budget=budget)}"


def score(name, asset):
    measure, budget, amount, _ = BRIEFS[name]
    check = Checks(asset)
    common(check, budget, amount)
    measure(check)
    return check.results

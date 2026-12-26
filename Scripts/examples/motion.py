"""Makes the motion of a packed example smaller. The file format stays the same.

A simulation is stored with every digit it has, and small pieces with keys that nobody could miss. Here a key goes when its neighbors
give its place to a tenth of a millimeter, or its turn to a hundredth of a degree, and the numbers keep five digits after the point."""
import hashlib, json, math

PLACE, TURN, DIGITS = 1e-4, math.radians(.01), 5


def between(a, b, t):
    """The turn between two turns, the way playback finds it."""
    d = sum(x * y for x, y in zip(a, b))
    if d < 0: b, d = [-x for x in b], -d
    if d > .9999999: v = [x + (y - x) * t for x, y in zip(a, b)]
    else:
        o = math.acos(d)
        v = [(math.sin((1 - t) * o) * x + math.sin(t * o) * y) / math.sin(o) for x, y in zip(a, b)]
    n = math.hypot(*v)
    return [x / n for x in v]


def angle(a, b):
    if sum(x * y for x, y in zip(a, b)) < 0: b = [-x for x in b]
    return 4 * math.asin(min(1, math.dist(a, b) / 2))


def lighter(keys, turns):
    """The keys that are needed. Splits at the worst one until all others are close enough."""
    ticks, values = [int(k["tick"]) for k in keys], [k["value"] for k in keys]
    keep, todo = {0, len(keys) - 1}, [(0, len(keys) - 1)]
    while todo:
        a, b = todo.pop()
        worst, most = None, TURN if turns else PLACE
        for i in range(a + 1, b):
            t = (ticks[i] - ticks[a]) / (ticks[b] - ticks[a])
            miss = angle(between(values[a], values[b], t), values[i]) if turns else math.dist([p + (q - p) * t for p, q in zip(values[a], values[b])], values[i])
            if miss > most: worst, most = i, miss
        if worst is not None:
            keep.add(worst)
            todo += [(a, worst), (worst, b)]
    return [{**keys[i], "value": [round(x, DIGITS) for x in values[i]]} for i in sorted(keep)]


def lighten(package):
    """Rewrites the clip with the simulated motion, and what the package says about that file."""
    scene, manifest = json.loads((package / "scene.json").read_text()), json.loads((package / "manifest.json").read_text())
    path = f"clips/{scene['physics']['result']['clipID']}.json"
    entry = next(e for e in manifest["inventory"] if e["path"] == path)
    clip = json.loads((package / path).read_text())
    for channel in clip["channels"]:
        if channel["property"] in ("translation", "rotation") and channel["keys"] and all(k["interpolation"] == "linear" for k in channel["keys"]):
            channel["keys"] = lighter(channel["keys"], channel["property"] == "rotation")
    data = json.dumps(clip, separators=(",", ":"), ensure_ascii=False).encode()
    (package / path).write_bytes(data)
    before, entry["bytes"], entry["sha256"] = entry["bytes"], len(data), hashlib.sha256(data).hexdigest()
    (package / "manifest.json").write_text(json.dumps(manifest, separators=(",", ":"), ensure_ascii=False))
    return before, len(data)

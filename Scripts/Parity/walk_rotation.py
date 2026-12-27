#!/usr/bin/env python3
"""Compare the wrists, hands and planted boots of an exported walk with Blender.

    walk_rotation.py report FOLDER [--expect-failure BONE]
    walk_rotation.py freeze SOURCE.glb TARGET.glb BONE

`report` reads what walk_rotation.swift and rig_consumer.py wrote. `freeze` takes the rotation keys of one bone out of
a copy of the file, so that the comparison can prove that it notices.
"""
import argparse
import json
import math
from pathlib import Path
import struct

DEGREES, MM = 0.05, 0.1  # The most that Blender may differ.
LEAST_ROLL = 5  # Degrees. Below that a walk says nothing about the wrist.


def product(a, b):
    return [[sum(a[r][k] * b[k][c] for k in range(3)) for c in range(3)] for r in range(3)]


def transposed(a):
    return [list(row) for row in zip(*a)]


def columns(m):
    """The normalized axes of a matrix that was written column by column, as rows of a rotation."""
    axes = [m[4 * c:4 * c + 3] for c in range(3)]
    return transposed([[x / math.hypot(*axis) for x in axis] for axis in axes])


def quaternion(m):
    """x, y, z, w with w >= 0. Uses the largest part, so half turns stay exact."""
    t = [m[0][0], m[1][1], m[2][2]]
    squares = [1 + t[0] - t[1] - t[2], 1 - t[0] + t[1] - t[2], 1 - t[0] - t[1] + t[2], 1 + sum(t)]
    k = max(range(4), key=squares.__getitem__)
    s = 2 * math.sqrt(max(squares[k], 0))
    a, b, c = m[2][1] - m[1][2], m[0][2] - m[2][0], m[1][0] - m[0][1]
    d, e, f = m[0][1] + m[1][0], m[0][2] + m[2][0], m[1][2] + m[2][1]
    q = [[s / 4, d / s, e / s, a / s], [d / s, s / 4, f / s, b / s], [e / s, f / s, s / 4, c / s], [a / s, b / s, c / s, s / 4]][k]
    return q if q[3] >= 0 else [-x for x in q]


def roll_and_bend(turn, axis):
    """How far a rotation rolls around an axis, and how far it bends that axis away. In degrees."""
    q = quaternion(turn)
    along = sum(q[i] * axis[i] for i in range(3))
    roll = math.degrees(2 * math.atan2(along, q[3]))
    way = [sum(turn[r][c] * axis[c] for c in range(3)) for r in range(3)]
    cross = math.hypot(*(way[(i + 1) % 3] * axis[(i + 2) % 3] - way[(i + 2) % 3] * axis[(i + 1) % 3] for i in range(3)))
    return (roll + 180) % 360 - 180, math.degrees(math.atan2(cross, sum(a * b for a, b in zip(way, axis))))


def apart(a, b):
    return abs((a - b + 180) % 360 - 180)


def steps(paths, fixture, key):
    """The lowest point of a boot for each pair of frames in which its foot stands. The height alone does not tell: the toe
    of a boot also skims the floor by a millimeter or two while the foot swings forward."""
    cycle, chosen = fixture["frames"] - 1, []
    for k, (a, b) in enumerate(zip(paths, paths[1:])):
        since = (k / cycle - fixture["strikes"][key]) % 1
        stands = since + 1 / cycle <= fixture["stance"] + 1e-9
        chosen.append(min(range(len(a)), key=lambda i: a[i][1] + b[i][1]) if stands else None)
    return chosen


def slide(paths, chosen, fixture):
    """The farthest a planted boot drifts over ground that passes at the speed of the walk, in mm."""
    ground = [-x * fixture["speed"] / fixture["fps"] for x in fixture["forward"]]
    worst, drift = 0, [0, 0]
    # Begin in the air, so that a step across the start of the loop counts as one.
    pairs = list(zip(paths, paths[1:], chosen))
    start = next(i for i, pair in enumerate(pairs) if pair[2] is None)
    for a, b, i in pairs[start:] + pairs[:start]:
        if i is None:
            drift = [0, 0]
            continue
        drift = [drift[0] + b[i][0] - a[i][0] - ground[0], drift[1] + b[i][2] - a[i][2] - ground[2]]
        worst = max(worst, math.hypot(*drift))
    return 1000 * worst


def report(folder):
    fixture, bind, native, seen = (json.loads((folder / f"{name}.json").read_text()) for name in ("fixture", "bind", "reference", "consumer"))
    assert [s["frame"] for s in native] == [s["frame"] for s in seen["samples"]] and len(native) == fixture["frames"], "Frames differ"
    failed, out = [], {"clip": fixture["clip"], "turn": fixture["turn"], "swing": fixture["swing"], "frames": fixture["frames"], "blender": seen["blender"], "sides": {}}
    rest = {name: columns(m) for name, m in bind["bones"].items()}

    def limit(label, value, most):
        if not value <= most:
            failed.append(f"{label} differs by {value:.4g}, more than {most}")

    rotation = seen["boneRotationErrorDegrees"]
    assert set(rotation) == set(rest), "Not every bone was compared"
    out["worstRotation"] = max(((v, k) for k, v in rotation.items()))
    out["positionMM"], out["trackedMM"], out["surfaceMM"] = seen["maxJointPositionErrorMM"], seen["trackedErrorMM"], seen["maxSurfaceErrorMM"]
    for bone, error in sorted(rotation.items()):
        limit(f"Rotation of {bone} (degrees)", error, DEGREES)
    limit("A bone position (mm)", out["positionMM"], MM)
    for name, error in out["trackedMM"].items():
        limit(f"A followed point of {name} (mm)", error, MM)
    if out["surfaceMM"] is not None:
        limit("A held object (mm)", out["surfaceMM"], MM)

    for key, bones in fixture["bones"].items():
        side = out["sides"][key] = {}
        reach = [bind["bones"][bones["hand"]][12 + i] - bind["bones"][bones["forearm"]][12 + i] for i in range(3)]
        axis = [x / math.hypot(*reach) for x in reach]
        for part in ("twist", "hand"):
            name, mine, theirs = bones[part], [], []
            for a, b in zip(native, seen["samples"]):
                turns = {n: product(columns(a["matrices"][n]), transposed(rest[n])) for n in (bones["forearm"], name)}
                mine.append(roll_and_bend(product(transposed(turns[bones["forearm"]]), turns[name]), axis))
                theirs.append(roll_and_bend(product(transposed(b["turns"][bones["forearm"]]), b["turns"][name]), axis))
            rolls = [r for r, _ in mine]
            side[part] = {"roll": [min(rolls), max(rolls)], "bend": [min(b for _, b in mine), max(b for _, b in mine)],
                          "blenderRoll": [min(r for r, _ in theirs), max(r for r, _ in theirs)],
                          "rollError": max(apart(a[0], b[0]) for a, b in zip(mine, theirs)),
                          "bendError": max(abs(a[1] - b[1]) for a, b in zip(mine, theirs))}
            limit(f"Roll of {name} (degrees)", side[part]["rollError"], DEGREES)
            limit(f"Bend of {name} (degrees)", side[part]["bendError"], DEGREES)
        for part in ("hand", "foot", "toes"):
            side[part + "PositionMM"] = max(1000 * math.dist(a["heads"][bones[part]], b["heads"][bones[part]]) for a, b in zip(native, seen["samples"]))
        mine, theirs = ([[s["tracked"][fixture["boots"]][i] for i in fixture["soles"][key]] for s in samples] for samples in (native, seen["samples"]))
        chosen = steps(mine, fixture, key)
        # Blender's own choice of the standing point has to lead to the same drift.
        own = steps(theirs, fixture, key)
        side["plantedSteps"] = sum(i is not None for i in chosen)
        side["slideMM"], side["blenderSlideMM"] = slide(mine, chosen, fixture), slide(theirs, own, fixture)
        side["slideErrorMM"] = abs(side["slideMM"] - slide(theirs, chosen, fixture))
        side["lowestMM"], side["blenderLowestMM"] = (1000 * (min(p[1] for f in paths for p in f) - fixture["floor"]) for paths in (mine, theirs))
        if side["plantedSteps"] < fixture["frames"] // 3:
            failed.append(f"The {key} boot stands for {side['plantedSteps']} steps only, so its drift says nothing")
        limit(f"Planted drift of the {key} boot (mm)", side["slideErrorMM"], MM)
        limit(f"Lowest point of the {key} boot (mm)", abs(side["lowestMM"] - side["blenderLowestMM"]), MM)
    most = max(abs(r) for side in out["sides"].values() for r in side["twist"]["roll"])
    if most < LEAST_ROLL:
        failed.append(f"No forearm rolls more than {most:.2f} degrees, so this walk cannot test the wrist")
    out["failed"] = failed
    return out


def show(out):
    print(f"{out['clip']}, turned {out['turn']:g} degrees, wrists swing {out['swing']:g}, {out['frames']} frames, Blender {out['blender']}")
    print(f"  rotation {out['worstRotation'][0]:.5f} degrees at most ({out['worstRotation'][1]}), bone position {out['positionMM']:.5f} mm, followed points "
          + ", ".join(f"{name} {error:.5f} mm" for name, error in out["trackedMM"].items())
          + ("" if out["surfaceMM"] is None else f", held object {out['surfaceMM']:.5f} mm"))
    for key, side in out["sides"].items():
        for part in ("twist", "hand"):
            s = side[part]
            print(f"  {key} {part}: roll {s['roll'][0]:.2f} to {s['roll'][1]:.2f}, in Blender {s['blenderRoll'][0]:.2f} to {s['blenderRoll'][1]:.2f}, "
                  f"bend {s['bend'][0]:.2f} to {s['bend'][1]:.2f}, errors {s['rollError']:.5f} and {s['bendError']:.5f} degrees")
        print(f"  {key} positions: hand {side['handPositionMM']:.5f}, foot {side['footPositionMM']:.5f}, toes {side['toesPositionMM']:.5f} mm")
        print(f"  {key} boot: stands for {side['plantedSteps']} steps, drifts {side['slideMM']:.3f} mm, in Blender {side['blenderSlideMM']:.3f} mm, "
              f"lowest {side['lowestMM']:.3f} mm from the floor, in Blender {side['blenderLowestMM']:.3f} mm")


def freeze(source, target, bone):
    data = source.read_bytes()
    magic, version, _, length, kind = struct.unpack_from("<4sIII4s", data)
    assert (magic, version, kind) == (b"glTF", 2, b"JSON"), "Not a GLB"
    scene, rest = json.loads(data[20:20 + length]), data[20 + length:]
    nodes = [i for i, n in enumerate(scene["nodes"]) if n.get("name") == bone]
    assert len(nodes) == 1, f"{len(nodes)} nodes are called {bone}"
    gone = 0
    for clip in scene["animations"]:
        kept = [c for c in clip["channels"] if (c["target"].get("node"), c["target"]["path"]) != (nodes[0], "rotation")]
        gone += len(clip["channels"]) - len(kept)
        clip["channels"] = kept
    assert gone == 1, f"{bone} has {gone} rotation channels"
    text = json.dumps(scene, separators=(",", ":")).encode()
    text += b" " * (-len(text) % 4)
    target.write_bytes(struct.pack("<4sIII4s", b"glTF", 2, 20 + len(text) + len(rest), len(text), b"JSON") + text + rest)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    one = commands.add_parser("report")
    one.add_argument("folder", type=Path)
    one.add_argument("--expect-failure", metavar="BONE", help="Succeed only when the rotation of just this frozen bone is found")
    two = commands.add_parser("freeze")
    two.add_argument("source", type=Path)
    two.add_argument("target", type=Path)
    two.add_argument("bone")
    args = parser.parse_args()
    if args.command == "freeze":
        return freeze(args.source, args.target, args.bone)
    out = report(args.folder)
    (args.folder / "report.json").write_text(json.dumps(out, indent=2, allow_nan=False) + "\n")
    show(out)
    for line in out["failed"]:
        print("  noticed:" if args.expect_failure else "  FAILED", line)
    if args.expect_failure:
        turned = [line for line in out["failed"] if line.startswith("Rotation of ")]
        assert len(turned) == 1 and turned[0].startswith(f"Rotation of {args.expect_failure} "), "The frozen bone was not the only one found"
        # The skin around the bone moves along, and the boot of that side. Anything else has another cause.
        bone, side = args.expect_failure, args.expect_failure[-1]
        allowed = tuple(f"{what} of {bone} " for what in ("Rotation", "Roll", "Bend")) + ("A followed point of ", f"Planted drift of the {side} boot ", f"Lowest point of the {side} boot ")
        other = [line for line in out["failed"] if not line.startswith(allowed)]
        assert not other, f"Unrelated differences: {other}"
        assert out["positionMM"] <= MM, "Bone positions noticed as well, so this control proves nothing about rotations"
    elif out["failed"]:
        raise SystemExit(1)


if __name__ == "__main__":
    main()

"""Check geometry and authored winding independently of agreement between tools."""
from itertools import product
import json
from pathlib import Path
import sys

TOLERANCE = 1e-5


def subtract(a, b):
    return tuple(x - y for x, y in zip(a, b))


def determinant(a, b, c):
    return (a[0] * (b[1]*c[2] - b[2]*c[1])
            - a[1] * (b[0]*c[2] - b[2]*c[0])
            + a[2] * (b[0]*c[1] - b[1]*c[0]))


def world_volume(row, host):
    # Matrices contain columns. Sum oriented tetrahedra about the centroid
    # using the emitted face loops, independent of polygon enumeration order.
    points = [tuple(sum(host[j][i] * x for j, x in enumerate((*p, 1))) for i in range(3))
              for p in row["output"]]
    center = tuple(sum(axis) / len(points) for axis in zip(*points))
    return sum(determinant(*(subtract(points[i], center) for i in face))
               for face in row["outputFaces"]) / 6


def canonical(faces):
    # A cyclic shift preserves winding. Reversing a triangle changes it.
    return sorted(min(face[i:] + face[:i] for i in range(3)) for face in faces)


def check_solid(ref, row):
    origin, *other = ref["vertices"]
    original = determinant(*(subtract(p, origin) for p in other)) / 6
    host, source = ref["host"], ref["source"]
    world = source if ref["space"] == "relative" else host
    predicted = original * determinant(*world[:3])
    mirrored = determinant(*world[:3]) * determinant(*host[:3]) < 0
    assert abs(predicted) > TOLERANCE
    result = {key: ref[key] for key in ("label", "space", "shared")}
    result["authoredWorldVolume"] = predicted
    result["relativeReflection"] = mirrored
    for tool, data in [("blender", ref), ("macpoly", row)]:
        observed = canonical(data["outputFaces"])
        reversed_order = observed != canonical(ref["faces"])
        if reversed_order:
            assert mirrored and observed == canonical([f[::-1] for f in ref["faces"]]), (tool, result)
        volume = world_volume(data, host)
        # Also measure old baselines that reversed every face under reflection.
        expected = -predicted if reversed_order else predicted
        assert abs(volume - expected) <= TOLERANCE, (tool, result, volume)
        result[tool] = dict(reversed=reversed_order, worldVolume=volume, error=abs(volume - expected))
    return result


def counts_match(data, faces):
    return (len(data["output"]) == 4 and len(data["outputFaces"]) == faces
            and data["edges"] == (6 if faces else 0) and data["corners"] == 3 * faces
            and all(len(f) == 3 for f in data["outputFaces"]))


def check(folder, name):
    refs = json.loads((folder / "reference.json").read_text())
    rows = json.loads((folder / f"{name}.json").read_text())
    expected = set(product(["nonuniform", "mirrored source", "mirrored host"],
                           ["relative", "original"], [False, True], [0, 4]))
    assert len(rows) == len(refs) == len(expected)
    metrics = ["localError", "worldError", "blenderWorldError"]
    passed, solids = [], []
    for ref, row in zip(refs, rows):
        key = (ref["label"], ref["space"], ref["shared"], len(ref["faces"]))
        expected.remove(key)
        assert key == (row["label"], row["space"], row["shared"], row["faces"])
        faces = key[-1]
        assert len(ref["vertices"]) == 4 and counts_match(ref, faces), key
        if not row["counts"] or not counts_match(row, faces) or row["vertices"] != 4:
            print(name, "count mismatch", key)
            continue
        if all(0 <= row[k] <= TOLERANCE for k in metrics):
            passed.append(row)
        if faces:
            solids.append(check_solid(ref, row))
    print(name, len(passed), "of", len(rows), "positions and counts matched,",
          sum(r["vertices"] for r in rows), "vertices")
    for key in metrics:
        print(key, max((r[key] for r in rows if r["counts"]), default=None))
    differences = [s for s in solids if s["blender"]["reversed"] != s["macpoly"]["reversed"]]
    print(name, "winding differences", len(differences), "of", len(solids), "solids")
    for tool in ("blender", "macpoly"):
        print(tool, "peak volume error", max((s[tool]["error"] for s in solids), default=None))
    for item in differences:
        print(item["label"], item["space"], "shared", item["shared"],
              "Blender", item["blender"]["worldVolume"], "MacPoly", item["macpoly"]["worldVolume"])
    (folder / f"{name}-volumes.json").write_text(json.dumps(solids, indent=2) + "\n")
    if name == "after":
        assert len(passed) == 24 and len(solids) == 12
        # Agreement alone could hide a shared reversal. Require the input
        # orientation and therefore the signed determinant prediction in both.
        for solid in solids:
            assert not solid["blender"]["reversed"] and not solid["macpoly"]["reversed"], solid


if __name__ == "__main__":
    check(Path(sys.argv[1]), sys.argv[2])

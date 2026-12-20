"""Verify native Copper Hill data, every simulation chunk and the delivered contact and movie."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import subprocess


def check(ok, reason):
    if not ok:
        raise ValueError(reason)


def read(path):
    return json.loads(path.read_bytes())


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def package(path):
    entries = read(path / "manifest.json")["inventory"]
    for entry in entries:
        file = path / entry["path"]
        check(file.resolve().is_relative_to(path.resolve()) and file.stat().st_size == entry["bytes"]
              and digest(file) == entry["sha256"], f"Package mismatch in {file.name}")
    scene = read(path / "scene.json")
    layers = read(path / "clips" / (scene["activeClipID"] + ".json"))["action"]["layers"]
    check([layer["strips"][0]["mix"] for layer in layers] == ["replace", "add"]
          and not any(layer["muted"] or layer["strips"][0]["muted"] for layer in layers), "Layered action")
    objects = {o["name"]: o for o in scene["objects"]}
    rig = read(path / "skeletons" / (objects["Waving paw"]["skinBinding"]["skeletonID"] + ".json"))
    check(len(rig["joints"]) == 2 and scene["sculpts"][0]["record"]["activeLevel"] == 4, "Sculpt or rig")
    return scene, objects, rig


def cache(folder):
    index = read(folder / "simulation-v1.json")
    check(index["identity"]["solver"] == "solid-cloth"
          and [c["frame"] for c in index["chunks"]] == list(range(48)), "Missing simulation frames")
    states = []
    for chunk in index["chunks"]:
        n = chunk["frame"]
        p = folder / f"simulation-v1-{n}-{chunk['checksum']}.chunk"
        check(p.stat().st_size == chunk["byteCount"] and digest(p) == chunk["checksum"], f"Bad chunk {p}")
        state = read(p)
        points = state["positions"]
        check(state["frame"] == n and len(points) == 148 and state["maxPinDrift"] < 1e-5
              and all(len(x) == 3 and all(map(math.isfinite, x)) for x in points), f"Bad state at {n}")
        check(not states or points[1:8] == states[0][1:8], "Scarf pins moved")
        states.append(points)
    return index, states


def receipt(root, name, expected, semantic):
    job = read(root / name)
    folder = root / job["generation"]
    check(folder.resolve().parent == root.resolve(), "Expected local generation")
    report = read(folder / "delivery.json")
    evidence = report["source"]
    check(report["complete"] and evidence["source"] == semantic and evidence["plan"] == job
          and set(report["outputs"]) == set(expected), "Delivery inputs or outputs changed")
    for path in ["cache.json", "Wind/simulation-v1.json"]:
        check(evidence["dependencies"][path] == digest(root / path), f"Source changed {path}")
    for file in expected:
        check(digest(folder / file) == report["outputs"][file], f"Changed output {file}")
    return folder


def rgb(image):
    data = subprocess.check_output(["ffmpeg", "-v", "error", "-xerror", "-i", image,
                                    "-pix_fmt", "rgb24", "-f", "rawvideo", "-"])
    check(len(data) == 1600 * 960 * 3, "Missing or wrong-size contact")
    return data


def video(root, semantic):
    stills = ["Unbaked-0020.png", "Woven-0020.png"]
    folder = receipt(root, "still.json", stills, semantic)
    raw, cloth = (rgb(folder / name) for name in stills)
    # The two jobs differ only by the simulated tail. Count measurable changes near the knot.
    changed = 0
    for y in range(530, 875):
        for x in range(757, 1160):
            i = 3 * (y * 1600 + x)
            changed += max(abs(raw[i+c] - cloth[i+c]) for c in range(3)) >= 12
    check(changed > 250, "Cached scarf has no visible effect")
    names = [f"Gust-{i:04d}.png" for i in range(48)] + ["Gust.mp4"]
    film = receipt(root, "job.json", names, semantic) / "Gust.mp4"
    stream, = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0",
                        "-show_streams", "-of", "json", film]))["streams"]
    check((stream["codec_name"], stream["width"], stream["height"], stream["r_frame_rate"]) ==
          ("h264", 960, 576, "24/1"), "Movie format")
    data = subprocess.check_output(["ffmpeg", "-v", "error", "-xerror", "-i", film, "-map", "0:v:0",
                                    "-f", "framemd5", "-"], text=True)
    rows = [line.split(",") for line in data.splitlines() if line and not line.startswith("#")]
    check([int(row[2]) for row in rows] == list(range(48)) and len({row[-1] for row in rows}) >= 44,
          "Missing or frozen frames")
    return {"frames": len(rows), "changedScarfPixels": changed}


def verify(root, cache_only=False):
    report = read(root / "changes.json")
    hashes = report["hashes"]
    check(len(set(hashes)) == 3 and hashes == [hashes[i] for i in (0, 1, 2, 1, 0, 1, 2)], "Undo or redo")
    old, objs0, rig0 = package(root / "Draft.macpoly")
    new, objs1, rig1 = package(root / "CopperHill.macpoly")
    shot, objs2, rig2 = package(root / "CopperHill-20.macpoly")
    check(old["grooms"] == new["grooms"] == shot["grooms"] and len(new["grooms"]) == 1
          and report["guides"] == 10_000, "Groom changed")
    check(rig0["joints"][0]["restLocalTransform"] != rig1["joints"][0]["restLocalTransform"]
          and rig0["id"] == rig1["id"] and rig1 == rig2, "Shoulder edit")
    graphs = [objs["Copper Hill"]["geometryGraph"] for objs in [objs0, objs1, objs2]]
    check(graphs[1] == graphs[2] and len(graphs[1]["nodes"]) == len(graphs[0]["nodes"]) + 2
          and report["originalPrototype"] != report["finalPrototype"], "Tree edit")
    check(new["activeClipID"] == shot["activeClipID"] == read(root / "job.json")["shots"][0]["clip"], "Shot clip")
    original, before = cache(root / "Original")
    edited, after = cache(root / "Wind")
    control, independent = cache(root / "Independent")
    check(original["identity"] == edited["identity"] and edited == control and after == independent,
          "Fresh bake mismatch")
    diff = [a["frame"] for a, b in zip(original["chunks"], edited["chunks"]) if a != b]
    check(diff == list(range(9, 48)) and report["firstInvalid"] == report["reused"] == 9
          and report["computed"] == len(diff), "Cache invalidation")
    solid = read(root / "cache.json")["tracks"][0]["source"]["solid"]
    check([k["frame"] for k in solid["keys"]] == list(range(1, 48))
          and solid["objects"] == [objs1["Woven tail"]["id"], objs1["Paw collider"]["id"]]
          and all(math.dist(k["translation"], after[k["frame"]][0]) < 1e-8 for k in solid["keys"]),
          "Wrong paw track")
    distances = [math.dist(a, b) for a, b in zip(before[20], after[20])]
    check(distances[0] > 0.1 and max(distances[1:]) > 0.01
          and math.isclose(max(distances[1:]), report["scarfDelta"])
          and math.isclose(distances[0], report["pawDelta"]), "No independent cloth response")
    result = {"trees": report["trees"], "recomputed": len(diff), "scarfMeters": max(distances[1:]),
              "renderChecked": not cache_only}
    if not cache_only:
        result.update(video(root, hashes[-1]))
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--cache-only", action="store_true", help="Skip the movie and paired stills")
    args = parser.parse_args()
    print(json.dumps(verify(args.directory, args.cache_only), sort_keys=True))

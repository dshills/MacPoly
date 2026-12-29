"""Check the Watch focus pull against a pinhole view at frame zero."""
import argparse
import json
from pathlib import Path

from motion import mcp
from production_frames import ROOT, decode, require

WATCH = ROOT / "Examples/CinematicWatchMacro.macpoly"
SETTINGS = dict(width=800, height=450, camera="MacroBokehCam", frame=0, engine="pathtracer",
                spp=32, denoise=False, bounces=6, shutter=0, includeBase64Image=False)
SHOTS = {"sharp": (0, 4.9), "dial": (2.8, 4.9), "near": (2.8, 4.15), "far": (2.8, 5.65)}


def render(cli, out, saved_camera):
    out.mkdir(parents=True)
    for label, (stop, focus) in SHOTS.items():
        args = dict(SETTINGS, apertureFStop=stop, focusDistance=focus, outputPath=str(out / (label + ".png")))
        result, = mcp(cli, WATCH, [("render_frame", args)])
        (out / (label + ".json")).write_text(json.dumps(dict(args=args, result=result), indent=2))
        print(label, flush=True)
    if saved_camera:
        stop, focus = SHOTS["dial"]
        copy = out / "Focused.macpoly"
        mcp(cli, WATCH, [
            ("camera_edit", dict(action="set", camera=SETTINGS["camera"], blur=True,
                                 fStop=stop, focusDistance=focus)),
            ("scene_save", dict(path=str(copy), saveCopy=True))])
        args = dict(SETTINGS, outputPath=str(out / "saved.png"))
        result, = mcp(cli, copy, [("render_frame", args)])
        (out / "saved.json").write_text(json.dumps(dict(args=args, result=result), indent=2))


def dial_regions():
    # Unproject pixel centers with the fixture's quaternion and intersect
    # the marker plane. Depth is axial, not distance along a normalized ray.
    scene = json.loads((WATCH / "scene.json").read_text())
    objects = {o["name"]: o for o in scene["objects"]}
    camera = objects[SETTINGS["camera"]]
    markers = objects["HourMarkers"]
    require(camera["parentID"] is None and markers["parentID"] is None, "Unexpected object parent")
    eye = camera["transform"]["translation"]
    transform = markers["transform"]
    cx, plane, cz = transform["translation"]
    require(transform["rotation"] == [0, 0, 0, 1] and transform["scale"] == [1, 1, 1],
            "Expected a horizontal dial at original scale")
    x, y, z, w = camera["transform"]["rotation"]
    right = (1-2*(y*y+z*z), 2*(x*y+w*z), 2*(x*z-w*y))
    up = (2*(x*y-w*z), 1-2*(x*x+z*z), 2*(y*z+w*x))
    forward = (-2*(x*z+w*y), -2*(y*z-w*x), 2*(x*x+y*y)-1)
    lens = camera["camera"]
    require(lens["projection"] == "perspective", "Expected perspective projection")
    width, height = SETTINGS["width"], SETTINGS["height"]
    focal = width * lens["focalLengthMM"] / lens["sensorWidthMM"]
    regions = {label: [] for label in SHOTS if label != "sharp"}
    for j in range(1, height-1):
        row = [(height/2-j-0.5)*u/focal + f for f, u in zip(forward, up)]
        for i in range(1, width-1):
            a = (i+0.5-width/2)/focal
            depth = (plane-eye[1]) / (row[1]+a*right[1])
            px = eye[0] - cx + depth*(row[0]+a*right[0])
            pz = eye[2] - cz + depth*(row[2]+a*right[2])
            if 0.73**2 <= px*px+pz*pz <= 0.88**2:
                for label in regions:
                    if abs(SHOTS[label][1] - depth) <= 0.25:
                        regions[label].append(4*(j*width+i))
    return regions


def gradient(image, region):
    # Signed RGB differences across adjacent pixels preserve edge direction.
    return [image[p+c+d] - image[p+c] for p in region for c in range(3)
            for d in (4, 4*SETTINGS["width"])]


def check(out, saved_camera):
    images, report = {}, {}
    width, height = SETTINGS["width"], SETTINGS["height"]
    for label, (stop, focus) in SHOTS.items():
        record = json.loads((out / (label + ".json")).read_text())
        path = out / (label + ".png")
        expected = dict(SETTINGS, apertureFStop=stop, focusDistance=focus)
        result = record["result"]
        for key, value in expected.items():
            require(record["args"][key] == value, f"{label} unexpected request {key}")
            if key not in ("includeBase64Image", "shutter", "spp"):
                require(result[key] == value, f"{label} unexpected result {key}")
        require(result["samplesRendered"] == SETTINGS["spp"] and result["byteCount"] == path.stat().st_size,
                f"{label} incomplete render")
        images[label] = decode(path, width, height)
        require(images[label][3::4] == b"\xff" * (width*height), f"{label} unexpected transparency")
    if saved_camera:
        record = json.loads((out / "saved.json").read_text())
        result = record["result"]
        expected = dict(SETTINGS, outputPath=str(out / "saved.png"))
        require(record["args"] == expected, "Expected a saved camera without lens overrides")
        require((result["apertureFStop"], result["focusDistance"]) == SHOTS["dial"] and
                result["camera"] == SETTINGS["camera"], "Wrong evaluated lens in receipt")
        require(result["samplesRendered"] == SETTINGS["spp"] and
                result["byteCount"] == (out / "saved.png").stat().st_size and
                decode(out / "saved.png", width, height) == images["dial"],
                "Reopened camera differs from explicit focus")
    require(len(set(images.values())) == len(images), "Focus change produced duplicate frames")
    for label, region in dial_regions().items():
        require(len(region) >= 3000, f"{label} insufficient dial pixels")
        ref = gradient(images["sharp"], region)
        energy = sum(x*x for x in ref)
        require(energy > 0, f"{label} featureless pinhole")
        scores = {key: sum(a*b for a, b in zip(ref, gradient(image, region)))/energy
                  for key, image in images.items() if key != "sharp"}
        report[label] = dict(pixels=len(region), scores=scores)
    print(json.dumps(report, indent=2))
    for label, region in report.items():
        scores = region["scores"]
        best = scores[label]
        require(best > 0.20 and all(best > v for k, v in scores.items() if k != label),
                f"{label} detail did not peak at intended focus")
        if label == "dial":
            require(best >= 1.05 * max(scores["near"], scores["far"]), "Weak central focus")
        else:
            other = "near" if label == "far" else "far"
            require(best >= 1.10 * scores[other], f"Weak {label} rack focus")


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("cli", type=Path)
    p.add_argument("out", type=Path)
    p.add_argument("--check-only", action="store_true")
    p.add_argument("--saved-camera", action="store_true")
    args = p.parse_args()
    if not args.check_only:
        render(args.cli, args.out.resolve(), args.saved_camera)
    check(args.out.resolve(), args.saved_camera)

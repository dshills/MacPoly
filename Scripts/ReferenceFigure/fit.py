"""Fit a MacPoly rig to a single standing character illustration."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys
import time

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "examples"))
from core import Scene
from measure import measure


def detect(file):
    return json.loads(subprocess.check_output(["xcrun", "swift", str(HERE / "Detect.swift"), str(file)]))


def build(s, file, out, report, height, movie):
    fit, size, sole = measure(report, height)
    colors = dict(report["colors"], eyes="#54784a", lips="#ad4540", belt="#713e29")
    name = "Rowan"
    s.tool("scene_new", template="empty")
    s.tool("scene_reference_picture", action="add", name="Veyra source", path=str(file), height=height / size,
           position=[-height * .76, (sole - .5) * height / size, -.28], facing="front", locked=True)
    s.tool("character_add", name=name, faceStyle="anime", detail="medium", hair="layered", colors=colors,
           moves=["idle", "walk", "run", "jump"], **fit)
    s.tool("character_face", character=name, preset="gentle")
    s.tool("character_dress", character=name, pieces=["jacket"], color=colors["top"],
           trim="#b58743", sleeves=1, looseness=.16, length=.56)
    s.tool("character_dress", character=name, pieces=["boots"], color=colors["shoes"],
           trim="#643b25", length=.32)
    s.tool("character_strap", character=name, set="belt")
    s.tool("environment_set", preset="studio", backgroundColor=[.46,.42,.36], ambientIntensity=.7,
           hdriVisibleInBackground=False)
    floor = s.material("Sandstone", [.53,.48,.42], rough=.85)
    s.tool("object_add_primitive", kind="plane", name="Floor", width=45, depth=45,
           translation=[0,-.01,0], material=floor)
    for label, power, xyz, color in [("Key", 2.0, [-2,3,3], [1,.94,.86]), ("Rim", 2.2, [2,3,-3], [1,.83,.62]),
                                     ("Fill", .85, [2,2,3], [.77,.87,1])]:
        s.tool("object_add_light", name=label, kind="directional", intensity=power, position=xyz,
               target=[0,1,0], color=color)
    for label, x, z in [("Front", 0, 2.8), ("Stride", 1.98, 1.98)]:
        s.tool("object_add_camera", name=label, position=[x*height,.64*height,z*height],
               target=[0,.51*height,0], focalLengthMM=110, setActive=label=="Front")
    s.tool("animation_clip", clip=name+" Idle", activate=True)
    s.tool("motion_check", skeleton=name)
    s.tool("scene_validate")
    s.tool("scene_save", path=str(out/"Rowan.macpoly"))
    for view, clip, frame in [("Front","Idle",0), ("Stride","Walk",3)]:
        s.tool("render_frame", camera=view, clip=name+" "+clip, engine="raster", frame=frame, samples=4,
               width=900, height=1350, outputPath=str(out/(view+".png")), includeBase64Image=False)
    if movie:
        for clip in ["Walk", "Run", "Jump"]:
            s.tool("render_movie", camera="Stride", clip=name+" "+clip, engine="raster", samples=4,
                   width=720, height=1080, format="mp4H264", outputPath=str(out/(clip+".mp4")))
    return fit


def main():
    from scenes.parts_alice import HAIR_COLORS
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--height", type=float, help="Courier height in meters (default 1.72)")
    output = parser.add_mutually_exclusive_group()
    output.add_argument("--movie", action="store_true")
    output.add_argument("--rig-only", action="store_true", help="With --alice, save only the editable rig and skip staging and rendering.")
    parser.add_argument("--alice", action="store_true", help="Use the costumed Alice rig with its fixed height and mallet.")
    parser.add_argument("--hair", choices=HAIR_COLORS, help="Override the sampled hair color on the fitted Alice rig.")
    args = parser.parse_args()
    if args.hair and not args.alice:
        parser.error("--hair requires --alice.")
    if args.rig_only and not args.alice:
        parser.error("--rig-only requires --alice.")
    if args.height is not None and args.alice:
        parser.error("Alice has a fitted costume with a fixed height.")
    if args.height is None:
        args.height = 1.72
    if not 1.2 <= args.height <= 2.4:
        parser.error("Height must be between 1.2 and 2.4 meters.")
    file = args.source.resolve(strict=True)
    out = args.output.resolve()
    if out.exists():
        parser.error("Choose a new output directory.")
    report = detect(file)
    s = Scene("Alice" if args.alice else "Rowan")
    try:
        if args.alice:
            import alice
            fit = alice.build(s, file, out, report, args.movie, rig_only=args.rig_only, hair_preset=args.hair)
        else:
            fit = build(s, file, out, report, args.height, args.movie)
        out.mkdir(parents=True, exist_ok=False)
        print("Proportions", fit, "Colors", report["colors"], flush=True)
        report["fit"] = fit
        (out/"Measurements.json").write_text(json.dumps(report, indent=2))
        start = time.monotonic()
        replies = s._run(s.calls, 1800)
        receipts = {key: reply for (key, _), reply in zip(s.calls, replies)
                    if key in ("motion_check", "scene_validate", "character_add")}
        receipts["grips"] = [dict(clip=args["clip"], side=args["side"], prop=args["grip"],
                                  fingers=reply["fingersTouching"].get(args["side"]), notes=reply["notes"])
                             for (key, args), reply in zip(s.calls, replies)
                             if key == "character_hands" and "grip" in args]
        receipts["movies"] = [reply for (key, _), reply in zip(s.calls, replies) if key == "render_movie"]
        (out/"Validation.json").write_text(json.dumps(receipts, indent=2))
        if not receipts["scene_validate"]["isValid"]:
            raise ValueError("The scene failed validation. See Validation.json.")
        print("Valid scene, seconds", round(time.monotonic()-start, 1))
    finally:
        shutil.rmtree(s._temp, ignore_errors=True)


if __name__ == "__main__":
    main()

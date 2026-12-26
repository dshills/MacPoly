"""Fit an illustrated Alice to a native rig and photograph her in the Queen's garden."""
import argparse
import json
from pathlib import Path
import shutil
import time

from fit import Scene
from review import render
from alice import garden, dusk

# Manual corrections for the single Atelier drawing, in top-left picture coordinates.
ATELIER_MARKS = dict(leftElbow=[.747, .27], leftWrist=[.665, .352],
                     rightElbow=[.307, .274], rightWrist=[.225, .182])


def build(scene, source, out, marks=False, movie=False):
    if not source.is_file() or source.suffix.lower() != ".png":
        raise ValueError("Choose a full-length PNG of one standing figure.")
    if any(p.suffix.lower() == ".macpoly" for p in out.parents):
        raise ValueError("Keep the study outside any saved project.")
    out.mkdir(parents=True, exist_ok=False)
    scene.tool("scene_new", template="empty")
    scene.tool("scene_reference_picture", action="add", name="Atelier", path=str(source), height=2.1,
               position=[-1.7, .84, -.25], locked=True)
    settings = {"armMarks": ATELIER_MARKS, "head": .124, "legs": .60} if marks else {}
    scene.tool("character_add", name="Alice", picture="Atelier", matchPose=True,
               mallet=True, pictureHands={"left": "hip", "right": "hold"}, moves=["idle", "walk"],
               facePreset="atelier", hair="ribbonBraids", skirt="storybook", bareLegs=True,
               colors={"shoes": "#512c22", "lips": "#a51a2e", "eyes": "#88b9d0", "hair": "#cc894b",
                       "skin": "#ecb08d", "top": "#70182b", "bottom": "#f2cfad"}, **settings)
    scene.tool("character_face", character="Alice", look="smirk", amount=.32)
    scene.tool("character_hands", character="Alice", side="left", pose="hip", clip="Alice Shoulder Carry")
    scene.tool("animation_clip", clip="Alice Shoulder Carry", activate=True)
    dusk.light(scene, wide=True)
    scene.tool("light_edit", action="set", light="Sunset", intensity=1.85)
    scene.tool("object_add_light", name="Bounce", kind="directional", position=[-2.2, 1.6, 3.4],
               target=[0, 1, 0], intensity=.78, color=[.88, .85, 1], castsShadows=False)
    scene.tool("object_add_camera", name="Hero", position=[0, 1, 4.6], target=[0, .88, 0],
               focalLengthMM=107, setActive=True)
    scene.tool("motion_check", skeleton="Alice")
    scene.tool("scene_validate")
    scene.tool("scene_save", path=str(out / "Carry.macpoly"))
    scene.tool("render_frame", camera="Hero", clip="Alice Shoulder Carry", frame=0, engine="raster",
               samples=4, width=960, height=1440, outputPath=str(out / "Studio.png"), includeBase64Image=False)
    garden.materials(scene)
    dusk.stage(scene, quick=True, wide=True)
    for name, position, aim, lens, distance in [
            ("Garden", [.38, .89, 4.34], [.018, .88, 0], 106, 4.33),
            ("Portrait", [-.11, 1.62, 1.54], [-.036, 1.48, .04], 79, 1.47),
            ("March", [-1.29, 1.06, 4.36], [0, .91, 0], 101, 4.50)]:
        scene.tool("object_add_camera", name=name, position=position, target=aim,
                   focalLengthMM=lens, setActive=name == "Garden")
        scene.tool("camera_edit", action="set", camera=name, blur=True, focusDistance=distance,
                   fStop=9 if name == "Portrait" else 5.6)
    scene.tool("scene_validate")
    scene.tool("scene_save", path=str(out / "Alice.macpoly"))
    for name, camera, pose, frame in [("Stand", "Garden", "Shoulder Carry", 0),
                                      ("Portrait", "Portrait", "Shoulder Carry", 0),
                                      ("Walk", "March", "Carry Walk", 7)]:
        scene.tool("render_frame", camera=camera, clip="Alice " + pose, frame=frame, engine="raster", samples=4,
                   width=1280, height=1400 if camera == "Portrait" else 1920,
                   outputPath=str(out / (name + ".png")), includeBase64Image=False)
    if movie:
        scene.tool("render_movie", camera="March", clip="Alice Carry Walk", engine="raster", samples=4,
                   width=720, height=1080, format="mp4H264", outputPath=str(out / "Walk.mp4"))


def review(source, out, checks):
    """Check both saved projects and the clip-specific pickup before writing the gallery."""
    scene = Scene("Atelier review")
    try:
        projects = ["Carry", "Alice"]
        clips = ["Shoulder Carry", "Carry Walk", "Picture Pose", "Idle", "Walk"]
        for title in projects:
            scene.tool("scene_open", path=str(out / (title + ".macpoly")))
            scene.tool("scene_validate")
            scene.tool("motion_check", skeleton="Alice")
            scene.tool("character_face", character="Alice")
            for clip in clips:
                scene.tool("object_attach_to_bone", action="list", character="Alice", clip="Alice " + clip, frame=0)
        replies = scene._run(scene.calls, 360)
        evidence = {}
        for index, title in enumerate(projects):
            start = index * (4 + len(clips))
            actual, motion, face = replies[start + 1:start + 4]
            held = {}
            for i, clip in enumerate(clips):
                items = replies[start + 4 + i]["attached"]
                held[clip] = [a["bone"] for a in items if a["object"] == "Alice Mallet" and a["bone"]]
            evidence[title] = dict(validation=actual, motion=motion, mallet=held, face=face)
        (out / "Resume.json").write_text(json.dumps(evidence, indent=2))
        for i, title in enumerate(projects):
            saved = evidence[title]
            if not saved["validation"]["isValid"] or saved["validation"]["semanticHash"] != checks[i]["semanticHash"]:
                raise RuntimeError(f"Reopening {title} changed the scene. See Resume.json.")
            face = saved["face"]
            if (face.get("preset"), face.get("look"), face.get("amount")) != ("atelier", "smirk", .32):
                raise RuntimeError(f"Reopening {title} lost the face or expression. See Resume.json.")
            expected = {clip: ["Hand.R"] if "Carry" in clip else [] for clip in clips}
            if not saved["motion"]["ok"] or saved["mallet"] != expected:
                raise RuntimeError(f"Check the motion or grip in {title}. See Resume.json.")
        views = [
            ("Garden", out / "Stand.png", "Shoulder Carry · Garden camera"),
            ("Art", source, "Original illustration"),
            ("Face", out / "Portrait.png", "Atelier · Smirk at 32%"),
            ("Rig", out / "Studio.png", "The editable rig before adding scenery"),
            ("Step", out / "Walk.png", "Carry Walk · Frame 7"),
        ]
        if (out / "Walk.mp4").is_file():
            views.append(("Walk", out / "Walk.mp4", "Carry Walk · In the garden"))
        html = render(views, out / "Stand.png", out, source, compare_starter=True)
        with (out / "Compare.html").open("x", encoding="utf-8") as page:
            page.write(html)
    finally:
        shutil.rmtree(scene._temp, ignore_errors=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("out", type=Path, help="A new study folder")
    parser.add_argument("--atelier-marks", action="store_true", help="Use the arm corrections for Atelier.png only")
    parser.add_argument("--movie", action="store_true", help="Also render one walk cycle in the garden")
    args = parser.parse_args()
    out = args.out.resolve()
    scene = Scene("Atelier")
    try:
        start = time.monotonic()
        build(scene, args.source.resolve(strict=True), out, args.atelier_marks, args.movie)
        replies = scene._run(scene.calls, 1800)
        data = {tool: reply for (tool, _), reply in zip(scene.calls, replies)
                if tool in ("character_add", "character_moves", "character_hands", "motion_check", "render_movie")}
        checks = [r for (tool, _), r in zip(scene.calls, replies) if tool == "scene_validate"]
        data.update(checks=checks, seconds=time.monotonic() - start)
        (out / "Validation.json").write_text(json.dumps(data, indent=2))
        if not all(check["isValid"] for check in checks) or not data["motion_check"]["ok"]:
            raise RuntimeError("Inspect the scene and motion findings in Validation.json")
        review(args.source, out, checks)
        print("Saved the rig, garden and offline review in", round(time.monotonic() - start, 2), "seconds")
    finally:
        shutil.rmtree(scene._temp, ignore_errors=True)


if __name__ == "__main__":
    main()

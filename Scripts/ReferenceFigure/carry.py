"""Give the native Alice starter a mallet and two editable carry loops."""
import argparse
import json
from pathlib import Path
import shutil
import time

from fit import Scene
from alice import hammer, F
from review import carry_gallery


def build(scene, source, out, hip=False):
    if source.suffix.lower() != ".macpoly" or not source.is_dir():
        raise ValueError("Choose the editable Alice starter package.")
    if any(parent.suffix.lower() == ".macpoly" for parent in out.parents):
        raise ValueError("Choose a destination outside any saved project.")
    out.mkdir(parents=True, exist_ok=False)
    scene.tool("scene_open", path=str(source))
    equip(scene, hip)
    scene.tool("motion_check", skeleton="Alice")
    scene.tool("scene_validate")
    scene.tool("scene_save", path=str(out / "Carry.macpoly"))
    for pose, frame, name in [("Shoulder Carry", 0, "Stand"), ("Carry Walk", 7, "Walk")]:
        scene.tool("render_frame", clip="Alice " + pose, frame=frame, engine="raster", samples=4,
                   width=960, height=1440, camera="Hero", outputPath=str(out / (name + ".png")),
                   includeBase64Image=False)


def equip(scene, hip):
    F.anime_materials(scene)
    F.piece(scene, "Alice Mallet", hammer(), (1.3, .263, 0))
    scene.tool("character_moves", skeleton="Alice Rig", moves=["shoulderCarry", "carryWalk"],
               carryObject="Alice Mallet")
    if hip:
        scene.tool("character_hands", character="Alice", side="left", pose="hip", clip="Alice Shoulder Carry")
    scene.tool("animation_clip", clip="Alice Shoulder Carry", activate=True)


def review(out, art, expected_hash):
    # Reopen in a separate process. The portrait camera stays out of the project.
    scene = Scene("Review")
    try:
        scene.tool("scene_open", path=str(out / "Carry.macpoly"))
        scene.tool("scene_validate")
        scene.tool("motion_check", skeleton="Alice")
        scene.tool("object_add_camera", name="Carry close", position=[-.73, 1.74, 2.6],
                   target=[-.13, 1.52, 0], focalLengthMM=113, setActive=False)
        for pose, camera, name, w, h in [("Shoulder Carry", "Carry close", "Portrait", 1200, 1040),
                                         ("Picture Pose", "Hero", "Original", 960, 1440)]:
            scene.tool("render_frame", clip="Alice " + pose, frame=0, camera=camera, width=w, height=h,
                       engine="raster", samples=4, outputPath=str(out / (name + ".png")), includeBase64Image=False)
        for pose, name in [("Carry Walk", "Walk"), ("Shoulder Carry", "Stand")]:
            scene.tool("render_movie", camera="Hero", clip="Alice " + pose, engine="raster", samples=4,
                       width=720, height=1080, format="mp4H264", outputPath=str(out / (name + ".mp4")))
        replies = scene._run(scene.calls, 480)
        if replies[1]["semanticHash"] != expected_hash or not replies[1]["isValid"] or not replies[2]["ok"]:
            raise RuntimeError("The saved scene did not pass the reopen checks.")
        with (out / "Compare.html").open("x", encoding="utf-8") as page:
            page.write(carry_gallery(art, out))
    finally:
        shutil.rmtree(scene._temp, ignore_errors=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("starter", type=Path, help="Native Alice starter with Alice Rig and Hero camera")
    parser.add_argument("out", type=Path, help="New output folder")
    parser.add_argument("--hip", action="store_true", help="Also fit the free hand to the waist in the standing loop")
    parser.add_argument("--review", type=Path, help="Original PNG to compare with the saved pose and both movies")
    args = parser.parse_args()
    if args.review and (args.review.suffix.lower() != ".png" or not args.review.is_file()):
        parser.error("--review needs an existing PNG illustration")
    source = args.starter.resolve(strict=True)
    out = args.out.resolve()
    scene = Scene("Carry")
    try:
        build(scene, source, out, args.hip)
        start = time.monotonic()
        replies = scene._run(scene.calls, 480)
        evidence = {tool: reply for (tool, _), reply in zip(scene.calls, replies)
                    if tool in ("character_hands", "motion_check", "scene_validate", "character_moves")}
        evidence["seconds"] = time.monotonic() - start
        (out / "Stats.json").write_text(json.dumps(evidence, indent=2))
        if not evidence["scene_validate"]["isValid"] or not evidence["motion_check"]["ok"]:
            raise RuntimeError("Check the scene and motion findings in Stats.json")
        if args.review:
            review(out, args.review, evidence["scene_validate"]["semanticHash"])
        print(evidence["character_moves"]["carry"], round(evidence["seconds"], 2), "seconds")
    finally:
        shutil.rmtree(scene._temp, ignore_errors=True)


if __name__ == "__main__":
    main()

"""Pose a copy of the fitted Alice rig, optionally taking her stance from a picture."""
from pathlib import Path
import argparse
import json
import shutil

from fit import Scene, detect
from alice import challenge, measurements, stand
from portrait import expression


def has_curls(package):
    """Older fitted projects have plait bones but no temple controls."""
    for path in (package / "skeletons").glob("*.json"):
        rig = json.loads(path.read_bytes())
        if rig.get("name") == "Hammer Alice Rig":
            joints = {joint["name"] for joint in rig["joints"]}
            return {"Curl.L", "Curl.R"} <= joints
    return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--clip", help="Name for this variation. Pick a fresh name when adding poses to a copy.")
    parser.add_argument("--stance-from", type=Path, help="Read a new standing hammer pose from an upright illustration")
    parser.add_argument("--lift-cm", type=float, default=0, help="Adjust the gripping hand by -5 to +5 cm in a new stance")
    parser.add_argument("--look", type=float, help="Head turn relative to chest in degrees (0 to 55)")
    parser.add_argument("--wind", type=float, default=0, help="Sweep braids and clothes left (-1) or right (+1)")
    parser.add_argument("--hem", type=float, default=0, help="Lower (-1) or lift (+1) the train tip independently")
    parser.add_argument("--smirk", type=float, help="Lift a corner of the mouth (0 to 1)")
    parser.add_argument("--arch", type=float, help="Raise her right brow (-1) or left brow (+1)")
    parser.add_argument("--wink", choices=["left", "right"], help="Close one eye, from her point of view")
    args = parser.parse_args()
    if args.look is None:
        args.look = 1 if args.stance_from else 19
    if not -5 <= args.lift_cm <= 5 or (args.lift_cm and not args.stance_from):
        parser.error("Use --lift-cm from -5 to 5 with --stance-from.")
    if not -1 <= args.hem <= 1:
        parser.error("Use --hem from -1 to 1.")
    if args.smirk is not None and not 0 <= args.smirk <= 1:
        parser.error("Use --smirk from 0 to 1.")
    if args.arch is not None and not -1 <= args.arch <= 1:
        parser.error("Use --arch from -1 to 1.")
    if not 0 <= args.look <= 55 or not -1 <= args.wind <= 1:
        parser.error("Use --look from 0 to 55 and --wind from -1 to 1.")
    source = args.source.resolve(strict=True)
    out = args.output.resolve()
    if source in out.parents:
        parser.error("Keep the output outside the source package.")
    fit = measurements(detect(args.stance_from.resolve(strict=True))) if args.stance_from else None
    title = "Stance" if fit else "Challenge"
    clip = args.clip.strip() if args.clip is not None else title + " variation"
    if not clip or clip.casefold() in ("hammer stand", "hammer walk", "challenge"):
        parser.error("Give the variation a name of its own.")
    camera = (clip if args.clip else title) + " view"
    curls = has_curls(source)
    out.mkdir(parents=True, exist_ok=False)
    s = Scene(title)
    try:
        s.tool("scene_open", path=str(source))
        if fit:
            stand(s, fit, clip=clip, reuse_rig=True, yaw=args.look, lift=args.lift_cm/100,
                  wind=args.wind, hem=args.hem, curls=curls)
            s.tool("animation_clip", clip=clip, activate=True)
            s.tool("motion_check", skeleton="Hammer Alice Rig", clips=[clip])
            pos, aim, mm = [-.27,.91,4.34], [-.015,.874,0], 99
        else:
            challenge(s, clip=clip, yaw=args.look, wind=args.wind, hem=args.hem, curls=curls)
            pos, aim, mm = [.52,.84,4.35], [0,1,0], 97
        expression(s, clip, smirk=args.smirk, arch=args.arch, wink=args.wink)
        s.tool("object_add_camera", name=camera, position=pos, target=aim, focalLengthMM=mm, setActive=True)
        s.tool("scene_reference_picture", action="list")
        s.tool("scene_validate")
        s.tool("scene_save", path=str(out/(title+".macpoly")))
        s.tool("render_frame", camera=camera, clip=clip, frame=0, engine="raster",
               width=1080, height=1620, samples=4, outputPath=str(out/(title+".png")), includeBase64Image=False)
        replies = s._run(s.calls, 900)
        checks = {tool: reply for (tool, _), reply in zip(s.calls, replies)
                  if tool in ("motion_check", "animation_clip", "scene_validate", "scene_reference_picture", "rig_animate")}
        checks["grips"] = [reply for (tool, args), reply in zip(s.calls, replies)
                           if tool == "character_hands" and "grip" in args]
        if fit:
            checks["fit"] = fit
        (out/"Validation.json").write_text(json.dumps(checks, indent=2))
        if fit and not checks["motion_check"]["ok"]:
            print("Motion check flagged this pose. See Validation.json and try less wind or hem lift.")
        if not checks["scene_validate"]["isValid"]:
            raise ValueError("See Validation.json for errors.")
    finally:
        shutil.rmtree(s._temp, ignore_errors=True)


if __name__ == "__main__":
    main()

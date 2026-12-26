"""Give a saved Alice rig a new look direction in a copy, retaining the original clips."""
from pathlib import Path
import argparse
import json
import shutil

from fit import Scene
from alice import challenge
from portrait import expression


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--look", type=float, default=19, help="Head turn relative to chest in degrees (0 to 55)")
    parser.add_argument("--wind", type=float, default=0, help="Sweep braids and clothes left (-1) or right (+1)")
    parser.add_argument("--hem", type=float, default=0, help="Lower (-1) or lift (+1) the train tip independently")
    parser.add_argument("--smirk", type=float, help="Lift a corner of the mouth (0 to 1)")
    parser.add_argument("--arch", type=float, help="Raise her right brow (-1) or left brow (+1)")
    parser.add_argument("--wink", choices=["left", "right"], help="Close one eye, from her point of view")
    args = parser.parse_args()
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
    out.mkdir(parents=True, exist_ok=False)
    s = Scene("Challenge")
    try:
        s.tool("scene_open", path=str(source))
        challenge(s, clip="Challenge variation", yaw=args.look, wind=args.wind, hem=args.hem)
        expression(s, "Challenge variation", smirk=args.smirk, arch=args.arch, wink=args.wink)
        s.tool("object_add_camera", name="Challenge view", position=[.52,.84,4.35],
               target=[0,1,0], focalLengthMM=97, setActive=True)
        s.tool("scene_reference_picture", action="list")
        s.tool("scene_validate")
        s.tool("scene_save", path=str(out/"Challenge.macpoly"))
        s.tool("render_frame", camera="Challenge view", clip="Challenge variation", frame=0, engine="raster",
               width=1080, height=1620, samples=4, outputPath=str(out/"Challenge.png"), includeBase64Image=False)
        replies = s._run(s.calls, 900)
        checks = {tool: reply for (tool, _), reply in zip(s.calls, replies)
                  if tool in ("animation_clip", "scene_validate", "scene_reference_picture", "rig_animate")}
        (out/"Validation.json").write_text(json.dumps(checks, indent=2))
        if not checks["scene_validate"]["isValid"]:
            raise ValueError("See Validation.json for errors.")
    finally:
        shutil.rmtree(s._temp, ignore_errors=True)


if __name__ == "__main__":
    main()

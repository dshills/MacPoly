"""Build an editable MacPoly project and matching character portrait. No packages required."""
import argparse
from pathlib import Path
import shutil
import time
from core import Scene
from scenes import QueenGarden, CheshireCat, parts_trickster, HammerWindUp
from scenes.parts_alice import HAIR_COLORS


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("character", choices=["alice", "cheshire", "trickster"])
    parser.add_argument("folder", type=Path)
    parser.add_argument("--portrait", action="store_true", help="Render Alice’s face and braids with the Mirror camera")
    parser.add_argument("--morning", action="store_true", help="Use Alice’s original garden in daylight")
    parser.add_argument("--pose", choices=["stand", "walk", "windup", "leap", "seated"], default="stand",
                        help="Alice can walk or wind up. The trickster can sit or leap.")
    parser.add_argument("--hair", choices=HAIR_COLORS, default="honey", help="Alice's hair color")
    parser.add_argument("--width", type=int, default=1440)
    parser.add_argument("--draft", action="store_true", help="Fewer details and one sample")
    parser.add_argument("--samples", type=int, choices=[1, 4], help="Override the raster sample count")
    args = parser.parse_args()
    if not 320 <= args.width <= 3000:
        parser.error("Choose a width from 320 to 3000 pixels.")
    if args.character != "alice" and (args.morning or args.hair != "honey"):
        parser.error("--morning and --hair are for Alice only.")
    if args.portrait and (args.character != "alice" or args.pose not in ("walk", "stand")):
        parser.error("--portrait uses Alice's standing or walking pose.")
    if args.pose in ("walk", "windup") and args.character != "alice":
        parser.error("Choose alice for walk or windup.")
    if args.pose in ("seated", "leap") and args.character != "trickster":
        parser.error("Choose trickster for seated or leap.")
    root = args.folder.resolve()
    root.mkdir(parents=True, exist_ok=True)
    alice = args.character == "alice"
    if args.morning and args.pose == "windup":
        parser.error("The wide wind-up stance uses the twilight court.")
    name = {"alice": "HammerWindUp" if args.pose == "windup" else "QueenGarden",
            "trickster": {"leap": "SableLeap", "seated": "SableSeated"}.get(args.pose, "Sable"), "cheshire": "CheshireCat"}[args.character]
    project, picture = root / f"{name}.macpoly", root / f"{name}.png"
    if project.exists() or picture.exists():
        parser.error(f"Choose another folder to keep the existing {name} files.")
    s = Scene(name)
    try:
        start = time.monotonic()
        if alice and args.pose == "windup":
            HammerWindUp.build(s, quick=args.draft, hair=args.hair)
        elif alice:
            QueenGarden.build(s, pose=args.pose, hair=args.hair, quick=args.draft, morning=args.morning)
            if args.portrait:
                s.camera, s.width, s.height = "Mirror", 1120, 1160
        elif args.character == "trickster":
            parts_trickster.build(s, quick=args.draft, pose=args.pose)
        else:
            CheshireCat.build(s)
        clip = s.calls[-1][1]["clip"]
        s.tool("scene_validate")
        s.tool("scene_inspect")
        s.tool("scene_save", path=str(project))
        s.tool("render_frame", engine="raster", samples=args.samples or (1 if args.draft else 4), camera=s.camera,
               clip=clip, frame=0, width=args.width, height=round(s.height * args.width / s.width),
               outputPath=str(picture), includeBase64Image=False)
        results = s._run(s.calls, timeout=1200)
        counts = results[-3]["counts"]
        print(f'{name} · {counts["objects"]} objects · {counts["visibleTriangles"]:,} triangles · '
              f'{time.monotonic() - start:.2f} seconds\n{project}\n{picture}')
    finally:
        shutil.rmtree(s._temp, ignore_errors=True)


if __name__ == "__main__":
    main()

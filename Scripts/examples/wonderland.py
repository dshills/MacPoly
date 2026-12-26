"""Build an editable MacPoly project and matching character portrait. No packages required."""
import argparse
from pathlib import Path
import shutil
import time
from core import Scene
from scenes import QueenGarden, CheshireCat
from scenes.parts_alice import HAIR_COLORS


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("character", choices=["alice", "cheshire"])
    parser.add_argument("folder", type=Path)
    parser.add_argument("--pose", choices=["stand", "walk"], default="stand", help="Alice's pose")
    parser.add_argument("--hair", choices=HAIR_COLORS, default="honey", help="Alice's hair color")
    parser.add_argument("--width", type=int, default=1440)
    parser.add_argument("--draft", action="store_true", help="Fewer distant leaves and two samples")
    args = parser.parse_args()
    if not 320 <= args.width <= 3000:
        parser.error("Choose a width from 320 to 3000 pixels.")
    if args.character == "cheshire" and (args.pose != "stand" or args.hair != "honey"):
        parser.error("--pose and --hair are for Alice only.")
    root = args.folder.resolve()
    root.mkdir(parents=True, exist_ok=True)
    alice = args.character == "alice"
    name = "QueenGarden" if alice else "CheshireCat"
    project, picture = root / f"{name}.macpoly", root / f"{name}.png"
    if project.exists() or picture.exists():
        parser.error(f"Choose another folder to keep the existing {name} files.")
    s = Scene(name)
    try:
        start = time.monotonic()
        if alice:
            QueenGarden.build(s, pose=args.pose, hair=args.hair, quick=args.draft)
        else:
            CheshireCat.build(s)
        clip = s.calls[-1][1]["clip"]
        s.tool("scene_validate")
        s.tool("scene_inspect")
        s.tool("scene_save", path=str(project))
        s.tool("render_frame", engine="raster", samples=2 if args.draft else 4, camera=s.camera,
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

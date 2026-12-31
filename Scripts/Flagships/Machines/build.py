"""Run python3 Scripts/Flagships/Machines/build.py velocity observatory.

Generate editable packages under .build/Flagships and render a preview from
each saved camera. Use --lock to share a render queue across worktrees.
"""
import argparse
import fcntl
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / ".build" / "Flagships"
sys.path.insert(0, str(ROOT / "Scripts" / "examples"))

from core import BINARY, Scene
import velocity
import observatory


def main():
    projects = {"velocity": ("Velocity", velocity), "observatory": ("The Observatory", observatory)}
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("projects", choices=projects, nargs="+")
    parser.add_argument("--lock", type=Path, default=OUT.parent / "Gallery-render.lock")
    parser.add_argument("--spp", type=int, default=16)
    parser.add_argument("--replace", action="store_true", help="Overwrite previously generated packages and previews")
    args = parser.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    for key in args.projects:
        name, module = projects[key]
        package = OUT / (name + ".macpoly")
        picture = OUT / (name + ".png")
        if not args.replace and (package.exists() or picture.exists()):
            parser.error(f"Existing output for {name} in {OUT}. Use --replace to regenerate.")
        s = Scene(name)
        try:
            s.tool("scene_new", template="empty", name=name)
            module.build(s)
            s._run(s.calls + [("scene_validate", {}), ("scene_save", {"path": str(package)})], 240)
        finally:
            shutil.rmtree(s._temp)
        for op in ["validate", "inspect"]:
            subprocess.run([BINARY, op, package], check=True)
        with args.lock.open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            subprocess.run([BINARY, "render", package, "--frame", "0", "--engine", "pathtracer",
                            "--width", str(s.width), "--height", str(s.height), "--spp", str(args.spp),
                            "--bounces", "4", "--output", picture, "--overwrite"], check=True)


if __name__ == "__main__":
    main()

"""Run python3 Scripts/Flagships/Craft/build.py [watch|bee] to build local studies."""
from pathlib import Path
import argparse
import fcntl
import os
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "examples"))
from core import Scene, BINARY, ROOT


def build(study, width, samples, replace):
    module = __import__(study)
    folder = ROOT / ".build" / "Flagships"
    folder.mkdir(parents=True, exist_ok=True)
    package = folder / (module.TITLE + ".macpoly")
    if not replace and (package.exists() or package.with_suffix(".png").exists()):
        raise FileExistsError(f"{package.stem} already exists. Save your edits elsewhere or use --replace.")
    scene = Scene(module.TITLE)
    scene.tool("scene_new", template="empty", name=scene.name)
    module.compose(scene)
    if scene.fstop > 0:
        scene.tool("camera_edit", action="set", camera=scene.camera, blur=True,
                   fStop=scene.fstop, focusDistance=scene.focus)
    scene.tool("configure_post_process", preset="cinema", toneMapper="agx",
               bloomIntensity=.16, vignetteIntensity=.26, filmGrain=.02)
    scene.tool("scene_save", path=str(package))
    scene._run(scene.calls, 240)
    scene._temp.rmdir()
    subprocess.run([BINARY, "validate", package], check=True)
    # Parallel nested gallery worktrees share one Metal render slot.
    shared = ROOT.parent if ROOT.parent.name == ".build" else ROOT / ".build"
    lock = Path(os.environ.get("GALLERY_LOCK", shared / "Gallery-render.lock"))
    with lock.open("a") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        subprocess.run([BINARY, "render", package, "--frame", "0", "--output", package.with_suffix(".png"),
                        "--engine", "pathtracer", "--width", str(width), "--height", str(width * 9 // 16),
                        "--spp", str(samples), "--bounces", "5", "--dof-fstop", str(scene.fstop),
                        "--focus-distance", str(scene.focus), "--overwrite"], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("study", nargs="?", choices=("watch", "bee", "train"))
    parser.add_argument("--width", type=int, default=1600)
    parser.add_argument("--spp", type=int, default=64)
    parser.add_argument("--replace", action="store_true", help="Replace existing packages and previews")
    args = parser.parse_args()
    for name in ([args.study] if args.study else ["watch", "bee"]):
        build(name, args.width, args.spp, args.replace)

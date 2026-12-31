"""Run python3 Scripts/Flagships/Places/build.py [cathedral|glass|coast] [--preview].

Writes editable packages under .build/Flagships. Each rebuild keeps the previous
package and preview in a numbered backup folder. The retired coast study
is available by explicit request only.
"""
import argparse
import fcntl
import importlib
from pathlib import Path
import subprocess
import sys
import tempfile
from time import time_ns

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "Scripts/examples"))
from core import Scene, BINARY

OUT = ROOT / ".build/Flagships"
# All local worktrees queue for the same Metal device.
GIT_DIR = subprocess.check_output(["git", "-C", ROOT, "rev-parse", "--path-format=absolute", "--git-common-dir"], text=True)
LOCK = Path(GIT_DIR.strip()).parent / ".build/Gallery-render.lock"
STUDIES = {"cathedral": "The Cathedral Below", "glass": "The Glasshouse"}
NAMES = {**STUDIES, "coast": "After the Storm"}


def build(key, preview):
    title = NAMES[key]
    package = OUT / (title + ".macpoly")
    OUT.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=OUT) as directory:
        candidate = Path(directory) / package.name
        old_temp = tempfile.tempdir
        tempfile.tempdir = directory
        try:
            scene = Scene(title)
            scene.tool("scene_new", template="empty", name=title)
            importlib.import_module(key).compose(scene)
            scene.tool("scene_inspect")
            scene.tool("scene_validate")
            scene.tool("scene_save", path=str(candidate))
            counts = scene._run(scene.calls, 300)[-3]["counts"]
            print(title, counts, flush=True)
        finally:
            tempfile.tempdir = old_temp
        subprocess.run([BINARY, "validate", candidate], check=True)
        backup = OUT / "Backups" / str(time_ns())
        for old in (package, package.with_suffix(".png")):
            if old.exists():
                backup.mkdir(parents=True, exist_ok=True)
                old.rename(backup / old.name)
        candidate.rename(package)
    if preview:
        LOCK.parent.mkdir(parents=True, exist_ok=True)
        with LOCK.open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            subprocess.run([BINARY, "render", package, "--frame", "1", "--output", package.with_suffix(".png"),
                            "--width", "1280", "--height", "720", "--spp", "32", "--bounces", "4",
                            "--engine", "pathtracer", "--overwrite"], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scene", nargs="?", choices=NAMES)
    parser.add_argument("--preview", action="store_true")
    args = parser.parse_args()
    for choice in [args.scene] if args.scene else STUDIES:
        build(choice, args.preview)

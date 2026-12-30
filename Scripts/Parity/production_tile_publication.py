"""Exercise render-tiles publication against a live competitor on a chosen volume."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import signal
import subprocess

def require(ok, message):
    if not ok:
        raise RuntimeError(message)

def check(cli, scene, folder, suffix):
    target = folder / ("shot." + suffix)
    env = dict(os.environ, MACPOLY_SIMULATE_NO_METAL="1", MACPOLY_ISOLATED_DEFAULTS="1")
    cmd = [str(cli), "render-tiles", str(scene), "--engine", "cpu", "--tile-size", "64",
           "--width", "512", "--height", "288", "--spp", "4", "--bounces", "4", "--no-denoise",
           "--json", "--output", str(target)]
    # Stop only our own process once its private writer is active. The second
    # writer must be able to finish before the first gets to publish.
    def pause(replace):
        child = subprocess.Popen(cmd + (["--overwrite"] if replace else []),
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
        try:
            for line in child.stderr:
                if line.startswith(b"Tiles 1/"):
                    child.send_signal(signal.SIGSTOP)
                    _, status = os.waitpid(child.pid, os.WUNTRACED)
                    require(os.WIFSTOPPED(status), "Writer did not stop")
                    return child
            raise RuntimeError("Missing tile progress")
        except BaseException:
            child.kill()
            child.wait()
            raise

    child = pause(False)
    try:
        result = subprocess.run(cmd, capture_output=True, env=env, timeout=90, check=True)
        require(json.loads(result.stdout)["status"] == "ok", "Second writer failed")
        original = target.read_bytes()
        inode = target.stat().st_ino
        child.send_signal(signal.SIGCONT)
        raw, err = child.communicate(timeout=90)
        receipt = json.loads(raw)
        require(child.returncode == 5 and receipt["outputs"] == [] and
                receipt["status"] == "error" and b"Tiles 40/40" in err, "Late collision was not refused")
        require(target.stat().st_ino == inode and target.read_bytes() == original, "Winner replaced")
    finally:
        if child.poll() is None:
            child.kill()
            child.wait()
    child = pause(True)
    try:
        child.kill()
        child.wait(timeout=20)
        require(child.returncode == -signal.SIGKILL and target.stat().st_ino == inode and
                target.read_bytes() == original, "Hard stop changed published image")
    finally:
        if child.poll() is None:
            child.kill()
            child.wait()
    layer = ["-layer", "ViewLayer.Combined"] if suffix == "exr" else []
    pixels = subprocess.check_output(["ffmpeg", "-loglevel", "error", "-xerror", *layer, "-i", str(target),
                                      "-pix_fmt", "rgba", "-f", "rawvideo", "-"], timeout=30)
    require(len(pixels) == 512 * 288 * 4 and len(set(pixels)) > 16, "Incomplete image")
    return dict(bytes=len(original), rgba=hashlib.sha256(pixels).hexdigest(), collisionRefused=True,
                stoppedReplacementPreserved=True)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    folder = args.out.resolve()
    folder.mkdir(parents=True)
    scene = Path(__file__).resolve().parents[2] / "Examples/CinematicWatchMacro.macpoly"
    sentinels = {folder / name: os.urandom(32) for name in (".film-existing.tmp", ".tile-existing.tmp")}
    for path, data in sentinels.items():
        path.write_bytes(data)
    results = {ext: check(args.cli.resolve(), scene, folder, ext) for ext in ("png","exr")}
    require(all(p.read_bytes() == v for p,v in sentinels.items()), "Unrelated file changed")
    expected = set(sentinels) | {folder / "shot.png", folder / "shot.exr"}
    leftovers = sorted(p.name for p in set(folder.iterdir()) - expected)
    require(not leftovers, f"Stray stages in the export directory: {leftovers}")
    print(json.dumps(results, indent=2))

if __name__ == "__main__":
    main()

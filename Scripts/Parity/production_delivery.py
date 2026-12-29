"""Exercise uninterrupted, interrupted and resumed deliveries in fresh CLI processes."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import signal
import subprocess
import time

from production_frames import ROOT, decode, require, validate, varied, verify_crop

# Recheck the fixtures before accepting a change to their document fingerprints.
SCENES = {
    "CinematicWatchMacro": "85b09fc990b2be8ad37394d34977ccb05d839dd35b2800979d6dc46bd4b511c1",
    "HypercarStudioReveal": "78bce18c1a7d2aca16a2c9c16b8d93dd65c44c82d1eff507a9b1b3b0c80b8567",
    "EmeraldForestVikingFjord": "6368f0a52e52e011e1d9d887612084782f8d266d26445688792211af6273e4bf"
}
CROP = (503, 251, 273, 263)  # crosses both axes of the default grid


def sha(data):
    return hashlib.sha256(data).hexdigest()


def launch(args, stem, interrupt):
    """Only signal the child we started, after it acknowledged a completed tile."""
    env = {key: os.environ[key] for key in ("PATH", "HOME", "TMPDIR") if key in os.environ}
    start = time.monotonic()
    sent = False
    with stem.with_suffix(".json").open("xb") as out, stem.with_suffix(".log").open("xb") as log:
        with subprocess.Popen(args, env=env, stdout=out, stderr=subprocess.PIPE) as child:
            for line in child.stderr:
                log.write(line)
                if interrupt and not sent and line.strip() == b"Tiles 1/221, resumed 0":
                    child.send_signal(signal.SIGINT)
                    sent = True
            code = child.wait()
    elapsed = time.monotonic() - start
    receipt = json.loads(stem.with_suffix(".json").read_bytes())
    require(sent == interrupt and code == receipt["exitCode"] == (130 if interrupt else 0),
            f"{stem.name} unexpected exit {code}")
    require(receipt["command"] == "render" and not receipt["warnings"], f"{stem.name} unexpected response")
    return receipt, elapsed


def exercise(cli, out, report):
    width, height = report["width"], report["height"]
    scene = ROOT / "Examples" / (report["scene"] + ".macpoly")
    frames = report["renders"]

    def capture(label, crop=None, tile=256):
        stem = out / label
        path = stem.with_suffix(".png")
        args = [cli, "render-tiles", scene, "--engine", "metal", "--frame", "0", "--width", str(width),
                "--height", str(height), "--spp", "4", "--bounces", "4", "--no-denoise", "--json", "--output", path]
        if tile != 256:
            args.extend(["--tile-size", str(tile)])
        if crop:
            args.extend(["--crop", ",".join(map(str, crop))])
        if label in ("interrupt", "resume", "cached"):
            args.extend(["--checkpoint-dir", out / "cache"])
        report["stage"] = label
        receipt, seconds = launch(args, stem, label == "interrupt")
        require(receipt["documentHash"] == SCENES[report["scene"]] and
                report.setdefault("documentHash", receipt["documentHash"]) == receipt["documentHash"],
                "Scene changed during delivery")
        if label == "interrupt":
            require(receipt["status"] == "cancelled" and receipt["outputs"] == [] and not path.exists()
                    and receipt["result"] is None and [e["code"] for e in receipt["errors"]] == ["cli.tiles"],
                    "Interrupted job published an image")
            frames[label] = dict(exitCode=130, published=False)
            return
        require(len(receipt["outputs"]) == 1 and receipt["outputs"][0]["kind"] == "png",
                "Expected one PNG")
        size = crop[2:] if crop else (width, height)
        metrics = validate(receipt, path, size, tile, label in ("resume", "cached"), partial=label == "resume")
        rgba = decode(path, *size)
        frames[label] = dict(wallSeconds=seconds, metrics=metrics, pngSHA256=sha(path.read_bytes()),
                             rgbaSHA256=sha(rgba), tileSize=tile, crop=crop)
        print(label, round(seconds, 3), metrics["resumedTiles"], frames[label]["rgbaSHA256"], flush=True)
        return rgba

    full = capture("full")
    require(varied(full), "Uniform full frame")
    repeat = capture("repeat")
    require(repeat == full and frames["full"]["pngSHA256"] == frames["repeat"]["pngSHA256"],
            "Fresh full frame changed")
    del repeat
    verify_crop(full, width, *CROP, capture("odd", CROP))
    # An alternate grid and a larger crop give the CLI time to stop mid-job.
    region = (width // 2 - 513, height // 2 - 383, 1027, 769)
    capture("interrupt", region, 64)
    for label in ("resume", "cached"):
        verify_crop(full, width, *region, capture(label, region, 64))
    require(frames["resume"]["pngSHA256"] == frames["cached"]["pngSHA256"], "Checkpoint changed PNG bytes")


def run(cli, scene, width, out):
    out.mkdir(parents=True, exist_ok=False)
    report = dict(schema=1, scene=scene, width=width, height=width*9//16,
                  machine=subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip(),
                  macOS=platform.mac_ver()[0], cliSHA256=sha(cli.read_bytes()), renders={},
                  checkout=subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip())
    try:
        exercise(cli.resolve(), out.resolve(), report)
        require(sha(cli.read_bytes()) == report["cliSHA256"], "CLI changed during delivery")
        report.update(status="passed", stage="complete")
    except Exception as error:
        report.update(status="failed", error=str(error))
        raise
    finally:
        (out / "report.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("scene", choices=SCENES)
    parser.add_argument("--width", type=int, choices=(3840, 7680), default=3840)
    args = parser.parse_args()
    run(args.cli, args.scene, args.width, args.out)

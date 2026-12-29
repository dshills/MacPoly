"""Measure Release Metal at two sizes and verify the delivered PNG against alternate tile grids."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
from statistics import median
import struct
import subprocess
import time


ROOT = Path(__file__).resolve().parents[2]
SCENES = ("CinematicWatchMacro", "MidCenturyLounge", "HypercarStudioReveal", "P10-Solstice")


def require(condition, detail):
    if not condition:
        raise ValueError(detail)


def decode(path, width, height):
    with path.open("rb") as file:
        header = file.read(24)
    require(header[:8] == b"\x89PNG\r\n\x1a\n" and header[12:16] == b"IHDR" and
            struct.unpack(">II", header[16:24]) == (width, height), "Wrong image dimensions")
    pixels = subprocess.check_output(["ffmpeg", "-v", "error", "-xerror", "-i", path,
                                      "-vf", "format=rgba", "-f", "rawvideo", "-"])
    require(len(pixels) == width * height * 4, "Incomplete PNG")
    return pixels


def verify_crop(full, width, x, y, w, h, crop):
    require(0 <= x < x+w <= width and y >= 0 and h > 0 and (y+h)*width*4 <= len(full)
            and len(crop) == w*h*4, "Invalid crop bounds")
    expected = b"".join(full[(row*width+x)*4:(row*width+x+w)*4] for row in range(y, y+h))
    if expected != crop:
        errors = [abs(a-b) for a, b in zip(expected, crop) if a != b]
        raise ValueError(f"{len(errors)} channel mismatches, maximum difference {max(errors)}")
    return hashlib.sha256(crop).hexdigest()


def verify_repeat(out, width, height, index, pixels, full_hash, repeat_hash):
    if repeat_hash == full_hash:
        return

    # Only a failed repeat needs the baseline pixels again. Keep the examples bounded
    # even when every pixel differs and include alpha in the same strict comparison.
    stem = f"{width}-repeat-{index}"
    baseline = out / f"{width}-full.png"
    full = decode(baseline, width, height)
    require(hashlib.sha256(full).hexdigest() == full_hash, "Baseline changed since capture")
    require(len(pixels) == len(full), "Incomplete repeat")
    count = maximum = 0
    left, top, right, bottom = width, height, -1, -1
    examples = []
    pairs = zip(struct.iter_unpack("4B", full), struct.iter_unpack("4B", pixels))
    for offset, (before, after) in enumerate(pairs):
        if before == after:
            continue
        y, x = divmod(offset, width)
        count += 1
        maximum = max(maximum, max(abs(a-b) for a, b in zip(before, after)))
        left, top = min(left, x), min(top, y)
        right, bottom = max(right, x), max(bottom, y)
        if len(examples) < 8:
            examples.append(dict(x=x, y=y, fullRGBA=before, repeatRGBA=after))

    detail = dict(full=baseline.name, repeat=stem + ".png", width=width, height=height,
                  fullRGBASHA256=full_hash, repeatRGBASHA256=repeat_hash,
                  changedPixels=count, maxChannelDelta=maximum, origin="top-left, zero-based",
                  boundsInclusive=dict(left=left, top=top, right=right, bottom=bottom),
                  firstChanges=examples)
    path = out / f"{stem}-diff.json"
    with path.open("x") as stream:
        json.dump(detail, stream, indent=2)
        stream.write("\n")
    raise ValueError(f"Nonrepeatable pixels at {width} on run {index}, {count} changed, "
                     f"max channel delta {maximum}, bounds ({left},{top})–({right},{bottom}), see {path}")


def validate(receipt, path, size, tile, resumed):
    result = receipt["result"]
    w, h = size
    tiles = math.ceil(w/tile) * math.ceil(h/tile)
    info = receipt["outputs"][0]
    require(receipt["status"] == "ok" and not receipt["errors"] and
            info["frame"] == 0 and info["bytes"] == path.stat().st_size and
            Path(info["path"]).resolve() == path.resolve() and receipt["documentHash"] and
            (result["width"], result["height"], result["engine"], result["sampleStart"],
             result["samplesPerPixel"]) == (w, h, "metal", 0, 4), "Wrong frame or settings")
    m = result["metrics"]
    require((m["completedTiles"], m["totalTiles"], m["resumedTiles"], m["retriedTiles"]) ==
            (tiles, tiles, tiles if resumed else 0, 0), "Wrong tile counts")
    duration = m["elapsedMilliseconds"]
    require(math.isfinite(duration) and duration > 0 and m["denoiseMilliseconds"] == 0,
            "Invalid timing or denoising unexpectedly enabled")
    return m


def run(cli, scene, out, repeats):
    out.mkdir(parents=True, exist_ok=False)
    root = "docs/milestones" if scene == "P10-Solstice" else "Examples"
    package = ROOT / root / (scene + ".macpoly")
    env = {k: os.environ[k] for k in ("PATH", "TMPDIR", "HOME") if k in os.environ}
    digest = hashlib.sha256(cli.read_bytes()).hexdigest()
    report = dict(scene=scene, cliSHA256=digest, renders={})

    def capture(width, height, label, crop=None):
        tile = 64 if crop else 256
        size = crop[2:] if crop else (width, height)
        path = out / f"{width}-{label}.png"
        args = [cli, "render-tiles", package, "--engine", "metal", "--frame", "0", "--width", str(width),
                "--height", str(height), "--spp", "4", "--bounces", "4", "--tile-size", str(tile),
                "--no-denoise", "--json", "--output", path]
        if crop:
            args.extend(["--crop", ",".join(map(str, crop)), "--checkpoint-dir", out / f"cache-{width}"])
        with path.with_suffix(".json").open("xb") as stream, path.with_suffix(".log").open("xb") as log:
            start = time.monotonic()
            subprocess.run(args, env=env, check=True, stdout=stream, stderr=log)
            elapsed = time.monotonic() - start
        receipt = json.loads(path.with_suffix(".json").read_bytes())
        metrics = validate(receipt, path, size, tile, label == "resume")
        require(report.setdefault("documentHash", receipt["documentHash"]) == receipt["documentHash"],
                "Document changed")
        pixels = decode(path, *size)
        means = [sum(pixels[i::4]) / (len(pixels)//4) for i in range(3)]
        if not crop:
            require(any(max(pixels[i::4]) - min(pixels[i::4]) > 1 for i in range(3)), "Uniform frame")
        print(scene, path.name, round(elapsed, 3), "s", round(metrics["elapsedMilliseconds"]), "ms",
              [round(x, 3) for x in means], flush=True)
        report["renders"][path.stem] = dict(wallSeconds=elapsed, metrics=metrics, meanRGB=means,
                                            rgbaSHA256=hashlib.sha256(pixels).hexdigest(),
                                            crop=crop, warnings=receipt["warnings"])
        return pixels

    for factor in (1, 2):
        w, h = 1920*factor, 1080*factor
        full = capture(w, h, "full")
        region = (923*factor, 497*factor, 97*factor, 89*factor)
        for name in ("crop", "resume"):
            part = capture(w, h, name, region)
            verify_crop(full, w, *region, part)
        del full
    # Each repeat launches a new CLI process and builds fresh acceleration structures.
    timings = {1920: [], 3840: []}
    for index in range(repeats):
        for w in ([1920, 3840] if index % 2 == 0 else [3840, 1920]):
            label = f"repeat-{index}"
            pixels = capture(w, w*9//16, label)
            trial = report["renders"][f"{w}-{label}"]
            timings[w].append(trial["wallSeconds"])
            verify_repeat(out, w, w*9//16, index, pixels,
                          report["renders"][f"{w}-full"]["rgbaSHA256"], trial["rgbaSHA256"])
            del pixels
    if repeats:
        report["medianWallSeconds"] = {w: median(times) for w, times in timings.items()}
    require(hashlib.sha256(cli.read_bytes()).hexdigest() == digest, "CLI changed")
    (out / "report.json").write_text(json.dumps(report, indent=2, allow_nan=False)+"\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("scene", choices=SCENES)
    parser.add_argument("--repeats", type=int, choices=range(11), default=3,
                        help="Fresh full-frame launches per size after the initial image")
    options = parser.parse_args()
    run(options.cli.resolve(), options.scene, options.out.resolve(), options.repeats)

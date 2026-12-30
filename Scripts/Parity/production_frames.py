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
EDGE_CROP = (1024, 256, 256, 256)
EDGE_PIXEL = (1212, 295)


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


def frame_prefix(width, edge):
    return f"{width}-edge" if edge else str(width)


def edge_rgba(pixels):
    x, y = EDGE_PIXEL
    left, top, width, _ = EDGE_CROP
    offset = ((y-top)*width + x-left)*4
    return list(pixels[offset:offset+4])


def verify_repeat(out, width, height, index, pixels, full_hash, repeat_hash, edge=False):
    if repeat_hash == full_hash:
        return

    # Only a failed repeat needs the baseline pixels again. Keep the examples bounded
    # even when every pixel differs and include alpha in the same strict comparison.
    prefix = frame_prefix(width, edge)
    stem = f"{prefix}-repeat-{index}"
    baseline = out / f"{prefix}-full.png"
    origin_x, origin_y, w, h = EDGE_CROP if edge else (0, 0, width, height)
    full = decode(baseline, w, h)
    require(hashlib.sha256(full).hexdigest() == full_hash, "Baseline changed since capture")
    require(len(pixels) == len(full), "Incomplete repeat")
    count = maximum = 0
    left, top, right, bottom = width, height, -1, -1
    examples = []
    pairs = zip(struct.iter_unpack("4B", full), struct.iter_unpack("4B", pixels))
    for offset, (before, after) in enumerate(pairs):
        if before == after:
            continue
        y, x = divmod(offset, w)
        x += origin_x
        y += origin_y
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
    if edge:
        detail.update(crop=EDGE_CROP, origin="full frame, top-left, zero-based",
                      target=dict(x=EDGE_PIXEL[0], y=EDGE_PIXEL[1], fullRGBA=edge_rgba(full),
                                  repeatRGBA=edge_rgba(pixels)))
    path = out / f"{stem}-diff.json"
    with path.open("x") as stream:
        json.dump(detail, stream, indent=2)
        stream.write("\n")
    raise ValueError(f"Nonrepeatable pixels at {width} on run {index}, {count} changed, "
                     f"max channel delta {maximum}, bounds ({left},{top})–({right},{bottom}), see {path}")


def validate(receipt, path, size, tile, resumed, sample_start=0, spp=4, *, partial=False, engine="metal", denoised=False):
    result = receipt["result"]
    w, h = size
    tiles = math.ceil(w/tile) * math.ceil(h/tile)
    info = receipt["outputs"][0]
    require(receipt["status"] == "ok" and not receipt["errors"] and
            info["frame"] == 0 and info["bytes"] == path.stat().st_size and
            Path(info["path"]).resolve() == path.resolve() and receipt["documentHash"] and
            (result["width"], result["height"], result["engine"], result["sampleStart"],
             result["samplesPerPixel"]) == (w, h, engine, sample_start, spp), "Wrong frame or settings")
    m = result["metrics"]
    validate_metrics(m, tiles, resumed, partial, denoised=denoised)
    return m


def validate_metrics(m, tiles, resumed, partial, *, denoised=False):
    require(all(type(m[k]) is int for k in ("completedTiles", "totalTiles", "retriedTiles", "resumedTiles")),
            "Expected integer tile counts")
    require((m["completedTiles"], m["totalTiles"], m["retriedTiles"]) == (tiles, tiles, 0),
            "Wrong tile counts")
    if partial:
        require(resumed and 0 < m["resumedTiles"] < tiles, "Expected a partially resumed render")
    else:
        require(m["resumedTiles"] == (tiles if resumed else 0), "Wrong tile counts")
    duration = m["elapsedMilliseconds"]
    tracing = m["tracingMilliseconds"]
    require(all(type(v) in (int, float) and math.isfinite(v)
                for v in (duration, tracing, m["denoiseMilliseconds"])), "Invalid timing type")
    require(tracing == 0 if resumed and not partial else tracing > 0, "Tracing contradicts cache use")
    denoise = m["denoiseMilliseconds"]
    require(duration > 0 and (denoise > 0 if denoised else denoise == 0),
            "Invalid timing or unexpected denoising state")


def varied(pixels):
    # Invisible RGB values must not count as a visible image.
    if pixels[3::4].count(255) == len(pixels)//4:
        return any(max(pixels[i::4]) - min(pixels[i::4]) > 1 for i in range(3))
    for i in range(3):
        lo, hi = 255*255, 0
        for channel, alpha in zip(pixels[i::4], pixels[3::4]):
            value = channel * alpha
            lo, hi = min(lo, value), max(hi, value)
            if hi - lo > 255:
                return True
    return False


def run(cli, scene, out, repeats, edge=False):
    if edge:
        require(scene == "HypercarStudioReveal" and repeats > 0,
                "Use --hypercar-edge with HypercarStudioReveal and at least one repeat")
    else:
        require(0 <= repeats <= 10, "Use 0 to 10 full-frame repeats")
    out.mkdir(parents=True, exist_ok=False)
    root = "docs/milestones" if scene == "P10-Solstice" else "Examples"
    package = ROOT / root / (scene + ".macpoly")
    env = {k: os.environ[k] for k in ("PATH", "TMPDIR", "HOME") if k in os.environ}
    digest = hashlib.sha256(cli.read_bytes()).hexdigest()
    report = dict(scene=scene, cliSHA256=digest, renders={})
    sample_start, spp = (2, 1) if edge else (0, 4)
    if edge:
        report["hypercarEdge"] = dict(width=1920, height=1080, crop=EDGE_CROP, target=EDGE_PIXEL,
                                      sampleStart=sample_start, samplesPerPixel=spp, tileSize=256)

    def capture(width, height, label, crop=None):
        tile = 64 if crop and not edge else 256
        size = crop[2:] if crop else (width, height)
        prefix = frame_prefix(width, edge)
        path = out / f"{prefix}-{label}.png"
        args = [cli, "render-tiles", package, "--engine", "metal", "--frame", "0", "--width", str(width),
                "--height", str(height), "--spp", str(spp), "--bounces", "4", "--tile-size", str(tile),
                "--no-denoise", "--json", "--output", path]
        if crop:
            args.extend(["--crop", ",".join(map(str, crop))])
            if edge:
                args.extend(["--sample-start", str(sample_start)])
            else:
                args.extend(["--checkpoint-dir", out / f"cache-{width}"])
        with path.with_suffix(".json").open("xb") as stream, path.with_suffix(".log").open("xb") as log:
            start = time.monotonic()
            subprocess.run(args, env=env, check=True, stdout=stream, stderr=log)
            elapsed = time.monotonic() - start
        receipt = json.loads(path.with_suffix(".json").read_bytes())
        metrics = validate(receipt, path, size, tile, label == "resume", sample_start, spp)
        require(report.setdefault("documentHash", receipt["documentHash"]) == receipt["documentHash"],
                "Document changed")
        pixels = decode(path, *size)
        means = [sum(pixels[i::4]) / (len(pixels)//4) for i in range(3)]
        if not crop or edge:
            require(varied(pixels), "Uniform frame")
        print(scene, path.name, round(elapsed, 3), "s", round(metrics["elapsedMilliseconds"]), "ms",
              [round(x, 3) for x in means], flush=True)
        report["renders"][path.stem] = dict(wallSeconds=elapsed, metrics=metrics, meanRGB=means,
                                            rgbaSHA256=hashlib.sha256(pixels).hexdigest(),
                                            crop=crop, warnings=receipt["warnings"])
        if edge:
            report["renders"][path.stem]["targetRGBA"] = edge_rgba(pixels)
        return pixels

    widths = (1920,) if edge else (1920, 3840)
    for w in widths:
        if edge:
            capture(w, 1080, "full", EDGE_CROP)
            continue
        factor = w // 1920
        h = 1080*factor
        full = capture(w, h, "full")
        region = (923*factor, 497*factor, 97*factor, 89*factor)
        for name in ("crop", "resume"):
            part = capture(w, h, name, region)
            verify_crop(full, w, *region, part)
        del full
    # Each repeat launches a new CLI process and builds fresh acceleration structures.
    timings = {w: [] for w in widths}
    for index in range(repeats):
        for w in (widths if index % 2 == 0 else reversed(widths)):
            prefix = frame_prefix(w, edge)
            label = f"repeat-{index}"
            pixels = capture(w, w*9//16, label, EDGE_CROP if edge else None)
            trial = report["renders"][f"{prefix}-{label}"]
            timings[w].append(trial["wallSeconds"])
            verify_repeat(out, w, w*9//16, index, pixels,
                          report["renders"][f"{prefix}-full"]["rgbaSHA256"], trial["rgbaSHA256"], edge)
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
    parser.add_argument("--hypercar-edge", action="store_true",
                        help="Repeat sample 2 of the HypercarStudioReveal 1080p tile containing (1212,295)")
    parser.add_argument("--repeats", type=int, default=3,
                        help="Fresh launches after the baseline (0–10 full-frame, 1 or more for --hypercar-edge)")
    options = parser.parse_args()
    run(options.cli.resolve(), options.scene, options.out.resolve(), options.repeats, options.hypercar_edge)

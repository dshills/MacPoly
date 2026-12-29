"""Render the original and revised production packages with one fixed preview preset."""
import argparse
import hashlib
import json
import os
from pathlib import Path
from statistics import median
import subprocess
import time

from challenge_lounge import inventory
from fixtures import digest, write_json
from production_frames import decode, require, validate_metrics, varied


def preview(cli, source, target, frame, clip, cache, reused):
    cmd = [cli, "render-tiles", source, "--engine", "metal", "--frame", str(frame),
           "--width", "768", "--height", "432", "--tile-size", "256", "--spp", "4",
           "--bounces", "4", "--output", target, "--json"]
    if clip:
        cmd.extend(["--clip", clip])
    if cache:
        cmd.extend(["--checkpoint-dir", cache])
    env = {k: v for k, v in os.environ.items() if k in ("PATH", "HOME", "TMPDIR")}
    env["MACPOLY_ISOLATED_DEFAULTS"] = "1"
    start = time.perf_counter()
    run = subprocess.run(cmd, env=env, capture_output=True, timeout=180)
    elapsed = time.perf_counter() - start
    target.with_suffix(".log").write_bytes(run.stderr)
    target.with_suffix(".json").write_bytes(run.stdout)
    receipt = json.loads(run.stdout)
    require(run.returncode == 0 and receipt["status"] == "ok" and not receipt["errors"] and
            not receipt["warnings"], str(receipt)[:600])
    info, = receipt["outputs"]
    result = receipt["result"]
    require(info["frame"] == frame and info["bytes"] == target.stat().st_size and
            Path(info["path"]).resolve() == target.resolve() and receipt["documentHash"] and
            (result["width"], result["height"], result["engine"], result["sampleStart"],
             result["samplesPerPixel"]) == (768, 432, "metal", 0, 4), "Wrong output")
    m = result["metrics"]
    validate_metrics(m, 6, reused, False, denoised=not reused)
    pixels = decode(target, 768, 432)
    require(varied(pixels), "Flat preview")
    return pixels, dict(seconds=elapsed, sha256=hashlib.sha256(pixels).hexdigest(), tiles=m["totalTiles"],
                        hits=m["resumedTiles"], firstTileMS=m["firstTileMilliseconds"],
                        traceMS=m["tracingMilliseconds"], denoiseMS=m["denoiseMilliseconds"])


def run(cli, source, changed, out, frame, clip):
    before = inventory(source), inventory(changed), digest(cli)
    out.mkdir(parents=True)
    cache = out / "cache"
    frames, records = {}, {}
    for label, package, checkpoint, reuse in [
        ("original", source, None, False), ("changed", changed, None, False),
        ("repeat", changed, None, False), ("repeat2", changed, None, False),
        ("cold", source, cache, False), ("revised", changed, cache, False), ("resume", changed, cache, True)]:
        pixels, records[label] = preview(cli, package, out / (label + ".png"), frame, clip, checkpoint, reuse)
        state = "initial" if package == source else "edited"
        frames.setdefault(state, pixels)
        records[label]["differentPixels"] = sum(pixels[i:i+4] != frames[state][i:i+4]
                                               for i in range(0, len(pixels), 4)) if pixels != frames[state] else 0
        print(label, round(records[label]["seconds"], 3), records[label]["differentPixels"], flush=True)
    require(before == (inventory(source), inventory(changed), digest(cli)), "An input changed")
    a, b = frames["initial"], frames["edited"]
    changed_count = sum(a[i:i+4] != b[i:i+4] for i in range(0, len(a), 4))
    ready = median(records[k]["seconds"] for k in ("changed", "repeat", "repeat2"))
    report = dict(frame=frame, clip=clip, cliSHA256=before[2], renders=records,
                  changedPixels=changed_count, deliveryMedian=ready)
    write_json(out / "preview.json", report)
    require(changed_count > 0, "Revision did not change image")
    require(not any(item["differentPixels"] for item in records.values()), "Preview replay changed")
    return report


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("cli", "source", "edited", "out"):
        p.add_argument(key, type=Path)
    p.add_argument("--frame", type=int, default=0)
    p.add_argument("--clip")
    args = p.parse_args()
    run(args.cli.resolve(), args.source.resolve(), args.edited.resolve(), args.out.resolve(), args.frame, args.clip)

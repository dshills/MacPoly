"""Exercise a disposable Hypercar CPU frame sequence, cancellation and cache repair.

    python3 -B Scripts/Parity/workflow_car_endurance.py /path/to/macpoly .build/new-run

The render range and delivery commands require Metal. This driver schedules
render-tiles per frame. MacPoly owns tile recovery and atomic PNG publication.
Requires ffmpeg for independent decoding. No movie encoding or GPU work.
"""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import resource
import signal
import subprocess
import sys
import time

from challenge_car import CLIP, SOURCE, SPINS, check, expected, inventory
from fixtures import digest, write_json
from motion import mcp
from production_frames import decode, validate_metrics, varied

WIDTH, HEIGHT, TILE, SPP = 256, 144, 32, 4
FRAMES, CUT = range(25), 12
TOTAL = math.ceil(WIDTH/TILE)*math.ceil(HEIGHT/TILE)


def author(cli, out, package):
    calls = [("clip_create", dict(name=CLIP, fps=24, startFrame=0, endFrame=24))]
    for corner, spin in SPINS.items():
        side = 1 if corner.endswith("L") else -1
        for f in range(0, 25, 6):
            calls.append(("keyframe_insert", dict(object="Wheel_"+corner, clip=CLIP, channel="rotation",
                                                  frame=f, value=[0, spin+side*f*15, -90*side],
                                                  interpolation="linear")))
    calls.extend([("animation_clip", dict(clip=CLIP, activate=True)), ("scene_save", dict(path=str(package)))])
    mcp(cli, SOURCE, calls)
    pairs = [(f, part+c) for f in FRAMES for part in ("Wheel_", "Brake_") for c in SPINS]
    rows = mcp(cli, package, [("pose_evaluate", dict(frame=f, object=n, clip=CLIP)) for f, n in pairs])
    poses = {(r["frame"], r["name"]): r["worldMatrixColumnMajor"] for r in rows}
    errors = [math.dist(poses[f, n], expected(n, f)) for f, n in pairs]
    check(all(d < 1e-5 for d in errors), "Unexpected wheel motion or brake drift")
    write_json(out / "poses.json", rows)
    return max(errors)


def payload(tile):
    data = tile.read_bytes()
    check(hashlib.sha256(data[:-32]).digest() == data[-32:], "Bad checkpoint checksum")
    offset = 4+int.from_bytes(data[:4], "little")
    check(json.loads(data[4:offset])["identity"] == tile.parent.name, "Wrong frame identity")
    return data[offset:-32]


def launch(args, stem, stop):
    start = time.monotonic()
    sent = False
    with stem.with_suffix(".json").open("xb") as output, stem.with_suffix(".log").open("xb") as log:
        with subprocess.Popen(args, stdout=output, stderr=subprocess.PIPE) as child:
            for line in child.stderr:
                log.write(line)
                if stop and not sent and line.strip() == f"Tiles 12/{TOTAL}, resumed 0".encode():
                    child.send_signal(signal.SIGINT)
                    sent = True
            code = child.wait()
    elapsed = time.monotonic()-start
    body = json.loads(stem.with_suffix(".json").read_bytes())
    check(sent == stop and code == body["exitCode"] and body["command"] == "render" and not body["warnings"],
          f"{stem.name}: unexpected response")
    return body, elapsed


def run(cli, out):
    out.mkdir(parents=True, exist_ok=False)
    os.environ.update(MACPOLY_ISOLATED_DEFAULTS="1", MACPOLY_SIMULATE_NO_METAL="1")
    start = time.monotonic()
    source = inventory(SOURCE)
    package, cache = out / "Roll.macpoly", out / "tiles"
    for folder in ("sequence", "fresh", "receipts"):
        (out / folder).mkdir()
    error = author(cli, out, package)
    saved = inventory(package)
    check(all(saved.get(k) == v for k, v in source.items() if k.parts[0] in ("meshes", "materials")),
          "Native assets changed")
    stages = [dict(name="Author and reopen 200 poses", seconds=time.monotonic()-start)]
    records, documents = {}, set()

    def image(f, folder="sequence"):
        return out / folder / f"Roll-{f:04d}.png"

    def render(f, mode="sequence", reuse=0):
        label = f"{mode}-{f:04d}"
        fresh = mode == "fresh"
        tile = WIDTH if fresh else TILE
        target = image(f, "fresh" if fresh else "sequence")
        args = [cli, "render-tiles", package, "--engine", "cpu", "--clip", CLIP, "--frame", str(f),
                "--width", str(WIDTH), "--height", str(HEIGHT), "--tile-size", str(tile),
                "--spp", str(SPP), "--bounces", "3", "--no-denoise", "--output", target, "--json"]
        if not fresh:
            args += ["--checkpoint-dir", cache]
        if mode == "repair":
            args.append("--overwrite")
        body, seconds = launch(args, out / "receipts" / label, mode == "interrupt")
        row = records[label] = dict(seconds=seconds, code=body["exitCode"])
        check(not list(target.parent.glob(".tile-*.tmp")), "Unpublished staging file left behind")
        if mode in ("interrupt", "refuse"):
            check(body["outputs"] == [] and body["result"] is None, label+" returned output")
            if mode == "interrupt":
                check(row["code"] == 130 and body["status"] == "cancelled" and not target.exists(),
                      "Cancelled frame published")
            else:
                check(row["code"] == 5 and "Output exists" in body["errors"][0]["message"], "Wrong refusal")
            return
        result = body["result"]
        check(row["code"] == 0 and body["status"] == "ok" and not body["errors"] and
              (result["width"], result["height"], result["samplesPerPixel"], result["engine"]) ==
              (WIDTH, HEIGHT, SPP, "cpu"), label+" render failure")
        info, = body["outputs"]
        check((info["frame"], info["path"], info["bytes"]) == (f, str(target), target.stat().st_size),
              label+" wrong frame")
        documents.add(body["documentHash"])
        m = result["metrics"]
        validate_metrics(m, 1 if fresh else TOTAL, reuse > 0, 0 < reuse < TOTAL)
        check(m["resumedTiles"] == reuse, label+" wrong reuse")
        row.update(tilesReused=reuse, tileBudgetBytes=m["peakTileBytes"], pngSHA256=digest(target))

    for f in range(CUT):
        render(f)
    prior = inventory(out / "sequence")
    previous = set(cache.iterdir())
    check(len(prior) == len(previous) == CUT, "Missing frame or checkpoint collision")
    render(CUT, "interrupt")
    check(inventory(out / "sequence") == prior, "Interruption disturbed completed frames")
    partial, = set(cache.iterdir())-previous
    tiles = sorted(partial.glob("*.mptile"))
    check(12 <= len(tiles) < TOTAL, "Expected a partial checkpoint")
    originals = {tile: payload(tile) for tile in tiles}
    # Damage a payload, then substitute a valid same-coordinate tile from a different frame.
    broken = bytearray(tiles[0].read_bytes())
    broken[len(broken)//2] ^= 1
    tiles[0].write_bytes(broken)
    other = sorted(previous)[0] / tiles[1].name
    payload(other)
    tiles[1].write_bytes(other.read_bytes())
    render(CUT, reuse=len(tiles)-2)
    check(all(payload(tile) == raw for tile, raw in originals.items()), "Checkpoint repair changed a plane")
    for f in range(CUT+1, len(FRAMES)):
        render(f)
    check(len(list(cache.glob("*/*.mptile"))) == TOTAL*len(FRAMES), "Incomplete checkpoint set")

    # A valid but wrong frame defeats PNG decodability alone. The driver checks
    # its digest, then asks the native renderer to republish from verified tiles.
    path = image(CUT)
    good = digest(path)
    path.write_bytes(image(CUT-1).read_bytes())
    wrong = digest(path)
    check(good != wrong, "No visible motion across interruption")
    render(CUT, "refuse")
    check(digest(path) == wrong, "Existing PNG overwritten without permission")
    render(CUT, "repair", TOTAL)
    check(digest(path) == good, "Published frame not restored")
    for f in FRAMES:
        render(f, "fresh")
    # At this point every child was the CLI. The independent decoders run later.
    rss = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss
    check(len(documents) == 1 and all(documents) and inventory(SOURCE) == source and inventory(package) == saved,
          "Inputs changed")
    hashes = []
    for f in FRAMES:
        pixels = decode(image(f), WIDTH, HEIGHT)
        check(varied(pixels) and pixels == decode(image(f, "fresh"), WIDTH, HEIGHT), f"Frame {f} mismatch")
        h = hashlib.sha256(pixels).hexdigest()
        records[f"sequence-{f:04d}"]["rgbaSHA256"] = h
        hashes.append(h)
    check(hashes[0] == hashes[-1] and len(set(hashes)) == 24, "Wrong frame repeated or incomplete loop")
    for key in ("sequence", "interrupt", "refuse", "repair", "fresh"):
        stages.append(dict(name=key, seconds=sum(v["seconds"] for k, v in records.items() if k.startswith(key+"-"))))
    write_json(out / "frames.json", records)
    report = dict(project="Hypercar Studio Reveal", task="Dynamometer CPU preview recovery",
                  cliSHA256=digest(cli), stages=stages, elapsedSeconds=time.monotonic()-start,
                  size=[WIDTH, HEIGHT], samples=SPP, fps=24, frames=len(FRAMES),
                  peakChildRSSBytes=rss if sys.platform == "darwin" else rss*1024,
                  checks=dict(poses=200, maxMatrixError=error, interruptedFrame=CUT, framesPreserved=CUT,
                              savedTiles=len(tiles), rejectedTiles=2, verifiedTilesReused=len(tiles)-2,
                              overwriteRefused=True, repairedFromTiles=TOTAL, distinctFrames=len(set(hashes)), loopClosed=True,
                              matchedPixels=WIDTH*HEIGHT*len(FRAMES)),
                  limitations=["Scripted per-frame dispatch and damaged PNG detection. Native CPU tile recovery.",
                               "Different PNG chunk boundaries are allowed. Every decoded RGBA byte must match.",
                               "Small previews only. No GPU, range delivery, movie encoding or long-lived memory test."])
    write_json(out / "workflow.json", report)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    run(args.cli.resolve(), args.out.resolve())

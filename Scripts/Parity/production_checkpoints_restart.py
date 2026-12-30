"""Measure a real CPU tile interruption and verify a static camera edit cannot reuse the old image."""
import argparse
import json
import os
from pathlib import Path
import signal
from statistics import median
import subprocess
import time

from production_delivery import SCENES, sha
from production_frames import ROOT, decode, require, validate, varied

WIDTH, HEIGHT, TILE, SPP = 768, 432, 64, 4
TOTAL, STOP = 84, 48  # 12 columns, 7 rows. Progress arrives every eight tiles.


def launch(args, stem, action, stop_at=STOP, reused=0):
    env = {key: os.environ[key] for key in ("PATH", "HOME", "TMPDIR") if key in os.environ}
    env.update(MACPOLY_SIMULATE_NO_METAL="1", MACPOLY_ISOLATED_DEFAULTS="1")
    stem.with_suffix(".command.json").write_text(json.dumps(list(map(str, args))) + "\n")
    before = time.monotonic()
    sent = False
    stop = {"stop": signal.SIGINT, "kill": signal.SIGKILL}.get(action)
    progress = f"Tiles {stop_at}/{TOTAL}, resumed {reused}".encode()
    # SIGKILL cannot emit a cancellation receipt. Keep its raw stdout separate.
    stdout = stem.with_suffix(".stdout" if action == "kill" else ".json")
    with stdout.open("xb") as output, stem.with_suffix(".log").open("xb") as log:
        with subprocess.Popen(args, stdout=output, stderr=subprocess.PIPE, env=env) as child:
            for line in child.stderr:
                log.write(line)
                if stop and not sent and line.strip() == progress:
                    child.send_signal(stop)
                    sent = True
            code = child.wait()
    seconds = time.monotonic() - before
    if action == "kill":
        require(sent and code == -signal.SIGKILL and stdout.stat().st_size == 0,
                f"{stem.name}: missing hard stop or unexpected publication")
        return None, seconds
    receipt = json.loads(stdout.read_bytes())
    require(sent == (action == "stop") and code == receipt["exitCode"] == {"stop": 130, "refuse": 5, "run": 0}[action],
            f"Unexpected response from {stem.name}, exit {code}")
    require(receipt["command"] == "render" and not receipt["warnings"], "Unexpected command or warning")
    return receipt, seconds


def hard_stops(out, capture, prior):
    # Use an isolated copy of an existing, visibly different export as the replacement target.
    folder = out / "abrupt"
    folder.mkdir()
    path, cache = folder / "watch.png", folder / "cache"
    previous = prior.read_bytes()
    with path.open("xb") as copy:
        copy.write(previous)

    def stages():
        return {p.name: p.stat().st_size for p in folder.glob(".tile-*.tmp")}

    expected = [f"{y}-{x}.mptile" for y in range(0, HEIGHT, TILE) for x in range(0, WIDTH, TILE)]
    prefix = {}

    def verify_prefix():
        files = list(cache.glob("*/*.mptile"))
        require(len({p.parent for p in files}) == 1 and
                {p.name for p in files} == set(expected[:len(files)]), "Incomplete checkpoint prefix")
        for tile in files:
            data = tile.read_bytes()
            require(len(data) > 36 and sha(data[:-32]) == data[-32:].hex(), "Invalid checkpoint checksum")
            require(prefix.setdefault(tile, data[-32:]) == data[-32:], "Reused checkpoint changed")
        require(len(files) == len(prefix), "Lost an earlier checkpoint")
        return len(files)

    attempts, saved = [], 0
    for stop in (STOP, 72):
        require(saved < stop, "Renderer passed the next stop point before termination")
        capture(f"kill-{stop}", cache, saved, action="kill", destination=path, stop_at=stop)
        require(path.read_bytes() == previous, "Killed job replaced an existing export")
        # SIGKILL can arrive after another atomic tile commit. Count the on-disk prefix, not log lines.
        count = verify_prefix()
        require(stop <= count < TOTAL, "Expected a partial cache after termination")
        attempts.append(dict(requestedStop=stop, resumedBeforeStop=saved, savedTiles=count, stages=stages()))
        saved = count

    capture("kill-refused", cache, action="refuse", destination=path)
    require(path.read_bytes() == previous, "Restart replaced an export without permission")
    capture("kill-resume", cache, saved, destination=path, overwrite=True)
    require(path.read_bytes() == (out / "fresh-0.png").read_bytes(), "Restart differs from fresh PNG")
    require(verify_prefix() == TOTAL, "Missing checkpoint after successful restart")
    remaining = stages()
    require(remaining.items() <= attempts[-1]["stages"].items(), "Successful restart leaked a new stage")
    return dict(attempts=attempts, checkpointsVerified=len(prefix), priorPreserved=True, orphanStages=remaining,
                orphanBytes=sum(remaining.values()), resumedTiles=saved)


def run(cli, products, out, abrupt=False):
    name = "CinematicWatchMacro"
    original = ROOT / "Examples" / (name + ".macpoly")
    require(original not in out.parents, "Choose an output directory outside the original document")
    out.mkdir(parents=True, exist_ok=False)
    edited = out / "Watch70.macpoly"
    binary = sha(cli.read_bytes())

    def inventory():
        return {p.relative_to(original): sha(p.read_bytes()) for p in original.rglob("*") if p.is_file()}

    before = inventory()
    generator = out / "edit"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-target", "arm64-apple-macos15.0", "-j", "2",
                    "-module-cache-path", out / "Modules", "-I", products, "-L", products,
                    "-I", ROOT / "Sources/PolyGeometry/include", Path(__file__).with_suffix(".swift"),
                    "-lPolyStorage", "-lPolyCore", "-lPolyGeometry", "-lc++", "-lz", "-o", generator],
                   check=True, timeout=180)
    subprocess.run([generator, original, edited], check=True, timeout=60)
    documents = {"56": SCENES[name]}
    rows, pictures = {}, {}

    def capture(label, cache=None, reused=0, lens="56", action="run", destination=None, *,
                stop_at=STOP, overwrite=False):
        stem = out / label
        path = destination or stem.with_suffix(".png")
        args = [cli, "render-tiles", original if lens == "56" else edited, "--engine", "cpu", "--frame", "0",
                "--width", str(WIDTH), "--height", str(HEIGHT), "--tile-size", str(TILE), "--spp", str(SPP),
                "--bounces", "4", "--no-denoise", "--output", path, "--json"]
        if cache:
            args.extend(["--checkpoint-dir", cache])
        if action in ("stop", "kill") or overwrite:
            # Exercise cancellation of a replacement, protecting a prior, different successful export.
            args.append("--overwrite")
        receipt, seconds = launch(args, stem, action, stop_at, reused)
        if action == "kill":
            rows[label] = dict(wallSeconds=seconds, signal="SIGKILL", returnCode=-signal.SIGKILL)
            return
        require(receipt["documentHash"] == documents.setdefault(lens, receipt["documentHash"]), "Changed document")
        row = rows[label] = dict(wallSeconds=seconds, exitCode=receipt["exitCode"])
        require(not list(out.glob(".tile-*.tmp")), "Unpublished staging file left behind")
        if action != "run":
            require(receipt["status"] == ("cancelled" if action == "stop" else "error") and
                    receipt["outputs"] == [] and receipt["result"] is None and
                    [e["code"] for e in receipt["errors"]] == ["cli.tiles"] and
                    sha(path.read_bytes()) == pictures["70"][0], "Prior export changed")
            if action == "refuse":
                require("Output exists" in receipt["errors"][0]["message"], "Wrong refusal")
            return
        require(len(receipt["outputs"]) == 1 and receipt["outputs"][0]["kind"] == "png", "Missing PNG")
        metrics = validate(receipt, path, (WIDTH, HEIGHT), TILE, reused > 0, spp=SPP,
                           partial=0 < reused < TOTAL, engine="cpu")
        require(metrics["resumedTiles"] == reused, f"{label}: unexpected cache hits")
        pixels = decode(path, WIDTH, HEIGHT)
        pair = sha(path.read_bytes()), sha(pixels)
        require(varied(pixels) and pair == pictures.setdefault(lens, pair), f"{label}: different frame")
        row.update(metrics=metrics, pngSHA256=pair[0], rgbaSHA256=pair[1])
        print(label, f"{seconds:.3f}s", reused, pair[0][:12], flush=True)

    capture("old-export", lens="70")
    prior = out / "old-export.png"
    capture("refused", action="refuse", destination=prior)
    trials = []
    for i in range(3):
        cache = out / f"cache-{i}"
        clean, restart = f"fresh-{i}", f"resume-{i}"
        # Alternate order. Each uninterrupted job also writes a fresh checkpoint set.
        if i % 2 == 0:
            capture(clean, out / f"new-{i}")
        capture(f"stop-{i}", cache, action="stop", destination=prior)
        saved = len(list(cache.glob("*/*.mptile")))
        require(STOP <= saved < TOTAL, "Expected partial checkpoints")
        capture(restart, cache, saved)
        if i % 2:
            capture(clean, out / f"new-{i}")
        fresh, resumed = rows[clean]["wallSeconds"], rows[restart]["wallSeconds"]
        trials.append(dict(savedTiles=saved, freshSeconds=fresh, resumeSeconds=resumed,
                           savedSeconds=fresh-resumed, savedFraction=1-resumed/fresh,
                           totalWithInterruptionSeconds=rows[f"stop-{i}"]["wallSeconds"] + resumed))
    require(documents["56"] != documents["70"] and pictures["56"][1] != pictures["70"][1],
            "Camera edit had no visible effect")
    old, = [p for p in cache.iterdir() if p.is_dir()]
    capture("edited", cache, lens="70")
    new, = [p for p in cache.iterdir() if p.is_dir() and p != old]
    # Only damage scratch files. A complete tile from the previous camera has a valid checksum.
    wrong, short = new / "128-320.mptile", new / "128-384.mptile"
    def payload(path):
        data = path.read_bytes()
        length = int.from_bytes(data[:4], "little")
        require(0 < length <= 8192 and length + 36 < len(data), "Invalid checkpoint header")
        return sha(data[4+length:-32])

    expected = [payload(wrong), payload(short)]
    require(payload(old / wrong.name) != expected[0], "Camera change missed the substituted tile")
    wrong.write_bytes((old / wrong.name).read_bytes())
    short.write_bytes(short.read_bytes()[:32])
    capture("repaired", cache, TOTAL-2, "70")
    require([payload(wrong), payload(short)] == expected, "Repair did not restore both tile payloads")
    capture("cached", cache, TOTAL, "70")
    capture("back-to-original", cache, TOTAL)
    crash = hard_stops(out, capture, prior) if abrupt else None
    require(sha(prior.read_bytes()) == pictures["70"][0] and inventory() == before and sha(cli.read_bytes()) == binary,
            "Changed original inputs or prior export")
    result = dict(schema=1, scene=name, cliSHA256=binary, documentHashes=documents, renders=rows,
                  trials=trials, medianSavedSeconds=median(t["savedSeconds"] for t in trials),
                  medianSavedFraction=median(t["savedFraction"] for t in trials))
    if crash:
        result["abrupt"] = crash
        print("abrupt", json.dumps(crash), flush=True)
    (out / "report.json").write_text(json.dumps(result, indent=2, allow_nan=False) + "\n")
    print(json.dumps(trials, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("products", type=Path, help="Release build products with MacPoly libraries")
    parser.add_argument("out", type=Path, help="New disposable output directory")
    parser.add_argument("--cli", type=Path, help="Release macpoly executable if separate from products")
    parser.add_argument("--abrupt", action="store_true",
                        help="Also SIGKILL two disposable child renders and report abandoned staging files")
    args = parser.parse_args()
    run((args.cli or args.products / "macpoly").resolve(), args.products.resolve(), args.out.resolve(), args.abrupt)

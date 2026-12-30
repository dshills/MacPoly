"""Measure a fresh macpoly raster process through exit. Preserve every first run.

python3 -B Scripts/Parity/workflow_launch.py CLI OUT --mira Source.macpoly \
    --reference RASTER_BASELINE --repeats 5

The reference contains Watch, Lounge, Mira, Autumn and Hypercar directories,
each with the prior open.png and the original CLI result.json receipt.
"""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import selectors
from statistics import median
import subprocess
import time

from fixtures import digest, write_json
from production_frames import ROOT, decode, require, varied

SIZE = 768, 432


def observe(cmd, home, timeout=120, *, deterministic_hashing=False):
    """Timestamp pipe arrivals before saving outputs or decoding any pixels."""
    env = dict(PATH=os.environ["PATH"], HOME=str(home), CFFIXED_USER_HOME=str(home),
               MACPOLY_ISOLATED_DEFAULTS="1", MACPOLY_RECOVERY_DIR=str(home / "Recovery"))
    if deterministic_hashing:
        env["SWIFT_DETERMINISTIC_HASHING"] = "1"
    if "TMPDIR" in os.environ:
        env["TMPDIR"] = os.environ["TMPDIR"]
    events = []
    with selectors.DefaultSelector() as selector:
        start = time.perf_counter()
        with subprocess.Popen(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as proc:
            spawned = time.perf_counter() - start
            try:
                selector.register(proc.stderr, selectors.EVENT_READ, "stderr")
                selector.register(proc.stdout, selectors.EVENT_READ, "stdout")
                while selector.get_map():
                    left = timeout - (time.perf_counter() - start)
                    if left <= 0 or not (ready := selector.select(left)):
                        raise subprocess.TimeoutExpired(cmd, timeout)
                    for key, _ in ready:
                        data = os.read(key.fd, 65536)
                        if data:
                            events.append((key.data, time.perf_counter() - start, data))
                        else:
                            selector.unregister(key.fd)
                proc.wait(timeout=max(0, timeout - (time.perf_counter() - start)))
                wall = time.perf_counter() - start
            finally:
                if proc.poll() is None:
                    proc.kill()
    stdout = b"".join(data for stream, _, data in events if stream == "stdout")
    stderr = [(stamp, data) for stream, stamp, data in events if stream == "stderr"]
    (home / "result.json").write_bytes(stdout)
    (home / "stderr.log").write_bytes(b"".join(data for _, data in stderr))
    require(proc.returncode == 0, f"Render failed in {home}")
    return spawned, wall, stderr, next(t for s, t, _ in events if s == "stdout")


def phases(spawned, wall, stderr, stdout, frame, elapsed):
    # Split progress writes may cross pipe reads. Use the arrival of the last byte.
    first = f"Rendering frame {frame} (0/1, 0%)...".encode()
    buffer = b""
    begin = end = None
    for stamp, chunk in stderr:
        buffer += chunk
        while b"\n" in buffer:
            line, buffer = buffer.split(b"\n", 1)
            if line == first:
                require(begin is None and end is None, "Duplicate or late progress")
                begin = stamp
            elif line.startswith(b"Completed 1/1 frame(s) in "):
                require(begin is not None and end is None, "Unexpected completion")
                end = stamp
    require(begin is not None and end is not None, "Missing render progress or completion")
    require(0 <= spawned <= begin <= end <= wall and spawned <= stdout <= wall, "Invalid observation order")
    require(type(elapsed) in (int, float) and math.isfinite(elapsed) and 0 < elapsed <= wall,
            "Invalid CLI elapsedSeconds")
    return {key: seconds * 1000 for key, seconds in dict(
        wall=wall, spawn=spawned, toFirstProgress=begin, spawnToProgress=begin-spawned,
        progressToCompletion=end-begin, completionToExit=wall-end, stdoutToExit=wall-stdout,
        render=elapsed, outsideRender=wall-elapsed).items()}


def validate(folder, frame, clip, reference=False):
    target = folder / "open.png"
    receipt = json.loads((folder / "result.json").read_bytes())
    require(receipt["command"] == "render" and receipt["status"] == "ok" and receipt["exitCode"] == 0 and
            not receipt["errors"] and not receipt["warnings"] and receipt["documentHash"], f"Bad receipt in {folder}")
    info, = receipt["outputs"]
    result = receipt["result"]
    require(info["kind"] == "png" and info["frame"] == frame and info["bytes"] == target.stat().st_size and
            info["sha256"] == digest(target) and (reference or Path(info["path"]).resolve() == target.resolve()),
            f"Wrong output in {folder}")
    require(result["kind"] == "render" and result["mode"] == "single" and result.get("engine", "raster") == "raster"
            and (result["width"], result["height"]) == SIZE and result["samples"] == 1 and
            (result["framesRendered"], result["framesReused"], result["framesFailed"]) == (1, 0, 0) and
            (clip is None or result["clipName"] == clip), f"Wrong job in {folder}")
    pixels = decode(target, *SIZE)
    require(varied(pixels), f"Blank image in {folder}")
    identity = dict(document=receipt["documentHash"], clip=result["clipID"], camera=result["cameraID"],
                    rgba=hashlib.sha256(pixels).hexdigest())
    return identity, result["elapsedSeconds"]


def run(cli, out, mira, reference, repeats):
    require(repeats > 0, "Need at least one launch")
    scenes = [("Watch", ROOT / "Examples/CinematicWatchMacro.macpoly", 0, None),
              ("Lounge", ROOT / "Examples/MidCenturyLounge.macpoly", 0, None),
              ("Mira", mira, 40, "Mira Wave"),
              ("Autumn", ROOT / "docs/milestones/P06-AutumnIsland.macpoly", 10, None),
              ("Hypercar", ROOT / "Examples/HypercarStudioReveal.macpoly", 0, None)]
    out.mkdir(parents=True)
    build = digest(cli)
    anchors = {name: validate(reference / name, frame, clip, reference=True)[0]
               for name, _, frame, clip in scenes}
    records = {name: [] for name in anchors}
    mismatches = []
    for index in range(repeats):
        for name, source, frame, clip in (scenes if index % 2 == 0 else reversed(scenes)):
            home = out / str(index+1) / name
            home.mkdir(parents=True)
            cmd = [cli, "render", source, "--engine", "raster", "--frame", str(frame), "--width", "768",
                   "--height", "432", "--samples", "1", "--output", home / "open.png", "--json"]
            if clip:
                cmd.extend(["--clip", clip])
            observed = observe(cmd, home)
            identity, elapsed = validate(home, frame, clip)
            expected = anchors[name]
            require(all(identity[k] == expected[k] for k in ("document", "camera", "clip")),
                    f"Document, camera or clip changed in {home}")
            if identity["rgba"] != expected["rgba"]:
                # Preserve the rest of the scheduled coverage, never publish a passing launch report.
                mismatches.append(dict(scene=name, run=index+1, expected=expected["rgba"], actual=identity["rgba"]))
                write_json(home / "mismatch.json", mismatches[-1])
            ms = phases(*observed, frame, elapsed)
            write_json(home / "timings.json", ms)
            records[name].append(ms)
            print(index+1, name, "wall / first progress / render / tail (ms)",
                  *(round(ms[k], 1) for k in ("wall", "toFirstProgress", "render", "completionToExit")), flush=True)
    require(digest(cli) == build, "CLI changed")
    if mismatches:
        write_json(out / "mismatches.json", dict(cliSHA256=build, reference=str(reference), mismatches=mismatches))
        raise ValueError(f"RGBA changed on {len(mismatches)} launches. See {out / 'mismatches.json'}")
    medians = {name: {k: median(row[k] for row in rows) for k in rows[0]} for name, rows in records.items()}
    write_json(out / "launch.json", dict(cliSHA256=build, reference=str(reference), anchors=anchors,
                                        samplesMS=records, medianMS=medians, notes=[
        "Fresh processes with existing system caches. Scene order reverses on each even pass.",
        "First progress follows package load, Metal backend creation and preflight.",
        "Pipe arrivals may coalesce. stdoutToExit can overlap completionToExit.",
        "Render is result.elapsedSeconds, including job execution and output writes."]))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--mira", type=Path, required=True)
    parser.add_argument("--reference", type=Path, required=True)
    parser.add_argument("--repeats", type=int, default=5)
    args = parser.parse_args()
    run(args.cli.resolve(), args.out.resolve(), args.mira.resolve(), args.reference.resolve(), args.repeats)

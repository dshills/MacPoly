#!/usr/bin/env python3
"""Compare two sealed deliveries of the 48-frame ProofScene fixture.

Run with Python 3 and ffmpeg on PATH. The reference and candidate arguments
are directories containing job.json, .Proof.distributed and Proof. Use --report
to retain per-frame hashes, all linear 64 × 64 regions and decoded PNG motion
measurements. Exit 1 means a numerical failure, 2 an invalid proof.
"""
import argparse
import base64
import hashlib
import json
import math
from pathlib import Path
import re
import struct
import subprocess

from compare import compare


WIDTH, HEIGHT, BLOCK = 640, 360, 64
RGB_BYTES = WIDTH * HEIGHT * 3
SHOTS = {"Hold": range(24), "Slide": range(24, 48)}
TASKS = [(shot, number) for shot, numbers in SHOTS.items() for number in numbers]
MOTION_LIMIT = 1 / 255


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def encoded(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":")).encode()


def read(path):
    return json.loads(path.read_bytes())


def png_name(shot, number):
    return f"{shot}-{number:04d}.png"


def inventory(root):
    """Match each lease to its exact journal task and each published digest to its receipt."""
    journal = root / ".Proof.distributed"
    published = root / "Proof"
    plan = read(root / "job.json")
    job = read(journal / "job.json")
    manifest = read(published / "delivery.json")
    source = manifest["source"]
    require(manifest["complete"] is True and source["plan"] == plan and plan["generation"] == "Proof",
            f"Missing seal or mismatched frozen job in {root}")
    require((plan["width"], plan["height"]) == (WIDTH, HEIGHT)
            and plan["rate"] == {"numerator": 24, "denominator": 1}
            and plan["tracing"]["samplesPerPixel"] == 64 and plan["tracing"]["maxBounces"] == 4,
            f"Expected 640 × 360, 24 fps, 64 samples and four bounces in {root}")
    require([(s["name"], s["start"], s["end"], s["movie"]) for s in plan["shots"]] ==
            [("Hold", 0, 23, "proRes422"), ("Slide", 24, 47, "proRes422")],
            f"Incorrect shot ranges in {root}")
    require([(f["shot"], f["frame"]) for f in source["tasks"]] == TASKS,
            f"Incorrect delivery schedule in {root}")
    plan_frames = job["plan"]["frames"]
    require([(f["shot"], f["frame"]) for f in plan_frames] == TASKS,
            f"Incorrect distributed schedule in {root}")
    require(len(list(journal.glob("*.receipt"))) == len(TASKS)
            and len(list(journal.glob("*.film"))) == len(TASKS), f"Unexpected frame set in {root}")

    frames = []
    for entry in plan_frames:
        shot, number = entry["shot"], entry["frame"]
        stem = journal / (sha(shot.encode()) + "-" + str(number))
        receipt = read(stem.with_suffix(".receipt"))
        lease = receipt["lease"]
        require(lease == read(stem.with_suffix(".attempt"))["lease"] and lease["frame"] == entry
                and lease["jobID"] == job["jobID"] and lease["workerID"] == entry["pinnedWorker"]
                and receipt["bytes"] == WIDTH * HEIGHT * 16 and re.fullmatch("[0-9a-f]{64}", entry["sceneDigest"]),
                f"Unexpected lease or receipt for {stem}")
        frames.append(dict(film=str(stem.with_suffix(".film")), hash=receipt["sha256"],
                           scene=entry["sceneDigest"], worker=lease["workerID"]))

    # Recreate DeliveryRunner's receipt identity from the exact frozen source,
    # each portable scene digest and, for movies, the ordered PNG digests.
    seed = sha(encoded([base64.b64encode(encoded(source)).decode()]))
    outputs = manifest["outputs"]
    expected = {png_name(*t) for t in TASKS} | {s + ".mov" for s in SHOTS}
    require(outputs.keys() == expected and {p.name for p in published.glob("*.receipt")} ==
            {n + ".receipt" for n in expected}, f"Unexpected publication set in {root}")

    def verified(name, inputs):
        data = (published / name).read_bytes()
        receipt = read(published / (name + ".receipt"))
        require(sha(data) == outputs[name] == receipt["digest"]
                and receipt["identity"] == sha(encoded([seed, name] + inputs)),
                f"Publication receipt failed for {published / name}")
        return data

    pngs = bytearray()
    for (shot, number), entry in zip(TASKS, frames):
        image = verified(png_name(shot, number), [entry["scene"]])
        require(image[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack_from(">IIBB", image, 16) ==
                (WIDTH, HEIGHT, 8, 2), "Expected an 8-bit RGB PNG at proof dimensions")
        pngs.extend(image)
    for shot, numbers in SHOTS.items():
        verified(shot + ".mov", [outputs[png_name(shot, n)] for n in numbers])
    # Decode only the PNG bytes just hashed. No glob ordering, color transform,
    # video compression, frame dropping or duplicate-frame insertion.
    rgb = subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-xerror", "-threads", "1",
                          "-f", "image2pipe", "-framerate", "24", "-c:v", "png", "-i", "pipe:0",
                          "-pix_fmt", "rgb24", "-fps_mode", "passthrough", "-f", "rawvideo", "pipe:1"],
                         input=pngs, stdout=subprocess.PIPE, timeout=60, check=True).stdout
    require(len(rgb) == RGB_BYTES * len(TASKS), "Wrong number of decoded PNGs")
    return frames, memoryview(rgb), source, outputs


def transition(ref, test, i):
    """RMS of (test[t] - test[t-1]) - (reference[t] - reference[t-1])."""
    a, b, c = (i - 1) * RGB_BYTES, i * RGB_BYTES, (i + 1) * RGB_BYTES
    errors = ((x - y) - (u - v) for x, y, u, v in zip(test[b:c], test[a:b], ref[b:c], ref[a:b]))
    squared = sum(e * e for e in errors)
    rms = math.sqrt(squared / RGB_BYTES) / 255
    return dict(previous=i - 1, frame=i, residual_rms=rms, passed=rms <= MOTION_LIMIT)


def check(reference, candidate):
    ref, ref_rgb, source, ref_outputs = inventory(reference)
    test, test_rgb, other, test_outputs = inventory(candidate)
    require(all(source[k] == other[k] for k in ("plan", "dependencies", "source", "packageInventory")),
            "Source document, package, dependencies or plan differ")
    require(all(a["scene"] == b["scene"] for a, b in zip(ref, test)), "Portable scene digests differ")

    frames, motion = [], []
    for (shot, number), a, b in zip(TASKS, ref, test):
        linear = compare([a["film"], b["film"]], WIDTH, HEIGHT, "cross", BLOCK, [])
        require(linear["inputs"]["reference"]["sha256"] == a["hash"]
                and linear["inputs"]["test"]["sha256"] == b["hash"], f"Changed raw film at {number}")
        frames.append(dict(shot=shot, frame=number, scene=a["scene"], reference_worker=a["worker"],
                           candidate_worker=b["worker"], linear=linear))
        if number:
            motion.append(transition(ref_rgb, test_rgb, number))

    def maximum(rows):
        value, frame, xy = max(rows)
        return dict(frame=frame, value=value, location=xy)

    worst_frame = maximum((f["linear"]["frame"]["relative_rgb_rms"], f["frame"], None) for f in frames)
    worst_block = maximum((r["relative_rgb_rms"], f["frame"], r["bounds"])
                          for f in frames for r in f["linear"]["blocks"] if r["relative_rgb_rms"] is not None)
    peak = max((f["linear"]["frame"]["peak_rgb"]["error"], f["frame"]) for f in frames)
    worst_motion = max(motion, key=lambda t: t["residual_rms"])
    failed_frames = [f["frame"] for f in frames if not f["linear"]["numeric_pass"]]
    failed_motion = [t["frame"] for t in motion if not t["passed"]]
    summary = dict(passed=not failed_frames and not failed_motion,
                   matched_scenes=len(frames), verified_films=2 * len(frames),
                   verified_publications=len(ref_outputs) + len(test_outputs),
                   identical_films=sum(f["linear"]["byte_equal"] for f in frames),
                   identical_pngs=sum(ref_outputs[png_name(*t)] == test_outputs[png_name(*t)] for t in TASKS),
                   regions=sum(len(f["linear"]["blocks"]) for f in frames), transitions=len(motion),
                   worst_relative_rgb_rms=worst_frame, worst_region_relative_rgb_rms=worst_block,
                   max_alpha_error=max(f["linear"]["frame"]["max_alpha_error"] for f in frames),
                   peak_rgb=dict(frame=peak[1], **frames[peak[1]]["linear"]["frame"]["peak_rgb"]),
                   worst_transition=worst_motion, failed_frames=failed_frames, failed_transitions=failed_motion)
    return dict(summary=summary, limits=dict(**frames[0]["linear"]["limits"], motion_rms=MOTION_LIMIT),
                reference=dict(renderer=source["renderer"], outputs=ref_outputs),
                candidate=dict(renderer=other["renderer"], outputs=test_outputs),
                frames=frames, transitions=motion)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--report", type=Path, help="New detailed JSON output file")
    args = parser.parse_args()
    try:
        report = check(args.reference, args.candidate)
        if args.report:
            with args.report.open("x") as stream:
                json.dump(report, stream, allow_nan=False, separators=(",", ":"))
                stream.write("\n")
    except (OSError, KeyError, TypeError, ValueError, struct.error, subprocess.SubprocessError) as error:
        parser.error(str(error))
    print(json.dumps(report["summary"], allow_nan=False, indent=2))
    return 0 if report["summary"]["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())

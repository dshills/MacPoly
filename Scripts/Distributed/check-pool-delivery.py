#!/usr/bin/env python3
"""Verify a local and pooled Proof delivery with Python 3, ffprobe and ffmpeg.

Report decoded RGB errors in 8-bit code values. The motion gate applies to
every adjacent pair, including cuts. Display measurements do not establish
linear-film parity. Exit 1 for a failed motion gate, 2 for invalid evidence.
"""
import argparse
from array import array
import base64
from fractions import Fraction
import hashlib
import json
import math
import operator
from pathlib import Path
import re
import struct
import subprocess


MAX_PER_SHOT = {(640, 360): 12, (1920, 1080): 4}
SHOTS = ["Hold", "Slide", "Side"]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def encoded(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()


def read(path):
    require(path.is_file() and not path.is_symlink(), f"Expected regular file at {path}")
    return path.read_bytes()


def inputs(local, pool):
    job = read(local / "job.json")
    require(job == read(pool / "job.json"), "Different job.json bytes")
    plan = json.loads(job)
    size = plan["width"], plan["height"]
    require(plan["generation"] == "Proof" and plan["package"] == "Source.macpoly"
            and plan["engine"] == "pathTracer" and not plan.get("transparent")
            and size in MAX_PER_SHOT
            and plan["rate"] == dict(numerator=24, denominator=1)
            and [s["name"] for s in plan["shots"]] == SHOTS, "Unexpected proof plan")
    frames = {}
    for shot in plan["shots"]:
        require(shot["movie"] == "proRes422" and shot.get("image", "png") == "png"
                and 0 <= shot["start"] <= shot["end"] < 48
                and shot["end"] - shot["start"] < MAX_PER_SHOT[size], f"Invalid shot {shot}")
        frames[shot["name"]] = range(shot["start"], shot["end"] + 1)

    def package(root):
        folder = root / "Source.macpoly"
        files = {}
        for path in folder.rglob("*"):
            require(not path.is_symlink(), f"Symlink in source {path}")
            if not path.is_dir():
                files[path.relative_to(folder).as_posix()] = read(path)
        return files

    files = package(local)
    require(files == package(pool), "Source.macpoly file sets or bytes differ")
    inventory = files.pop("manifest.json")
    expected = json.loads(inventory)["inventory"]
    actual = {name: (len(data), sha(data)) for name, data in files.items()}
    require(len(actual) == len(expected) and
            actual == {e["path"]: (e["bytes"], e["sha256"]) for e in expected}, "Source inventory mismatch")
    return plan, frames, dict(job=sha(job), inventory=sha(inventory), files=len(files) + 1,
                              bytes=len(inventory) + sum(map(len, files.values())))


def leases(directory, tasks, film_bytes):
    job = json.loads(read(directory / "job.json"))
    plan = job["plan"]
    entries, pins, profiles, attempts = {}, {}, {}, set()
    require([(f["shot"], f["frame"]) for f in plan["frames"]] == tasks, "Wrong pool schedule")
    for extension in ("attempt", "receipt", "film"):
        require(len(list(directory.glob("*." + extension))) == len(tasks), f"Wrong {extension} count")
    for f in plan["frames"]:
        shot, number, worker = f["shot"], f["frame"], f["pinnedWorker"]
        stem = directory / f"{sha(shot.encode())}-{number}"
        attempt = json.loads(read(stem.with_suffix(".attempt")))
        receipt = json.loads(read(stem.with_suffix(".receipt")))
        lease = receipt["lease"]
        require(worker in plan["allowedWorkers"] and pins.setdefault(shot, worker) == worker
                and profiles.setdefault(worker, f["profile"]) == f["profile"]
                and lease == attempt["lease"] and lease["attempt"] > 0 and lease["epoch"] > 0
                and lease["frame"] == f and lease["workerID"] == worker and lease["jobID"] == job["jobID"]
                and lease["attemptID"] not in attempts and re.fullmatch("[0-9a-f]{64}", f["sceneDigest"]),
                f"Invalid lease for {stem}")
        attempts.add(lease["attemptID"])
        film = read(stem.with_suffix(".film"))
        require(len(film) == receipt["bytes"] == film_bytes and sha(film) == receipt["sha256"],
                f"Invalid film for {stem}")
        entries[shot, number] = dict(scene=f["sceneDigest"], worker=worker, film=receipt["sha256"],
                                     attempt=lease["attemptID"])
    assigned = set(pins.values())
    require(len(assigned) == 3 and assigned == set(plan["allowedWorkers"]),
            "Expected three reviewed workers, one per shot")
    return entries, pins


def publication(root, plan, frames, inventory, journal=None):
    folder = root / "Proof"
    delivery = json.loads(read(folder / "delivery.json"))
    source, outputs = delivery["source"], delivery["outputs"]
    tasks = [dict(shot=s, frame=n) for s in frames for n in frames[s]]
    require(delivery["complete"] is True and source["plan"] == plan and source["tasks"] == tasks
            and source["packageInventory"] == inventory and not source["dependencies"]
            and source["renderer"].startswith("distributed/") == (journal is not None),
            f"Unsealed or mismatched delivery at {root}")
    # DeliveryRunner binds each PNG to its frozen source and, on the pool,
    # the portable scene digest. Movies depend on the ordered PNG hashes.
    seed = sha(encoded([base64.b64encode(encoded(source)).decode()]))
    files = {}

    def verify(name, dependencies):
        data = read(folder / name)
        receipt = json.loads(read(folder / (name + ".receipt")))
        require(outputs[name] == receipt["digest"] == sha(data)
                and receipt["identity"] == sha(encoded([seed, name] + dependencies)),
                f"Bad receipt for {folder / name}")
        files[name] = dict(bytes=len(data), sha256=outputs[name])
        return data

    for shot, numbers in frames.items():
        hashes = []
        for n in numbers:
            name = f"{shot}-{n:04}.png"
            data = verify(name, [journal[shot, n]["scene"]] if journal else [])
            require(data[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack_from(">IIBB", data, 16) ==
                    (plan["width"], plan["height"], 8, 2), f"Invalid RGB8 PNG at {folder / name}")
            hashes.append(outputs[name])
        verify(shot + ".mov", hashes)
    require(outputs.keys() == files.keys() and {f.name for f in folder.iterdir()} ==
            set(files) | {name + ".receipt" for name in files} | {"delivery.json"},
            f"Unexpected output set at {root}")
    return source, files


def decode(root, shot, numbers, kind, size):
    folder = root / "Proof"
    if kind == "png":
        args = ["-f", "image2pipe", "-framerate", "24", "-c:v", "png", "-i", "pipe:0"]
        data = b"".join(read(folder / f"{shot}-{n:04}.png") for n in numbers)
    else:
        path = folder / (shot + ".mov")
        info = json.loads(subprocess.check_output([
            "ffprobe", "-v", "error", "-threads", "1", "-select_streams", "v", "-show_entries",
            "stream=codec_name,codec_tag_string,width,height,avg_frame_rate,time_base:frame=pts",
            "-of", "json", path], timeout=60))
        video, = info["streams"]
        require(video["codec_name"] == "prores" and video["codec_tag_string"] == "apcn"
                and (video["width"], video["height"]) == size
                and Fraction(video["avg_frame_rate"]) == 24
                and [int(frame["pts"]) * Fraction(video["time_base"]) for frame in info["frames"]]
                == [Fraction(i, 24) for i in range(len(numbers))], f"Wrong format or timing at {path}")
        args, data = ["-i", path], None
    raw = subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-xerror", "-threads", "1", "-filter_threads", "1",
        *args, "-map", "0:v:0", "-fps_mode", "passthrough", "-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1"
    ], input=data, timeout=60)
    require(len(raw) == 3 * math.prod(size) * len(numbers), f"Decoded frame count mismatch at {folder / shot} ({kind})")
    return raw


def metrics(delta):
    if not delta:
        return dict(max8=0, rms8=0.0)
    peak = max(max(delta), -min(delta))
    square = math.sumprod(delta, delta) if hasattr(math, "sumprod") else sum(map(operator.mul, delta, delta))
    return dict(max8=peak, rms8=math.sqrt(square / len(delta)))


def compare(local, pool, frames, kind, size):
    stride = 3 * math.prod(size)
    rows, motion = [], []
    previous = None
    for shot, numbers in frames.items():
        a, b = (decode(root, shot, numbers, kind, size) for root in (local, pool))
        for i, number in enumerate(numbers):
            part = slice(i * stride, (i + 1) * stride)
            ref, test = a[part], b[part]
            delta = array("h", map(operator.sub, test, ref)) if ref != test else None
            rows.append(dict(shot=shot, frame=number, **metrics(delta)))
            if len(rows) > 1:
                # Subtract signed deltas. None denotes an all-zero frame.
                diff = array("h", map(operator.sub, delta, previous)) if delta and previous else delta or previous
                residual = metrics(diff)
                motion.append(dict(shot=shot, frame=number, passed=residual["rms8"] <= 1, **residual))
            previous = delta
    summary = dict(frames=len(rows), identical=sum(r["max8"] == 0 for r in rows),
                   max8=max(r["max8"] for r in rows), rms8=math.sqrt(sum(r["rms8"]**2 for r in rows) / len(rows)),
                   worstFrame=max(rows, key=lambda r: r["rms8"]), transitions=len(motion),
                   maxMotion8=max(r["max8"] for r in motion), worstMotion=max(motion, key=lambda r: r["rms8"]),
                   failed=sum(not r["passed"] for r in motion))
    return dict(frames=rows, motion=motion), summary


def run(local, pool):
    plan, frames, inputs_report = inputs(local, pool)
    tasks = [(s, n) for s in frames for n in frames[s]]
    size = plan["width"], plan["height"]
    film_bytes = math.prod(size) * 16
    journal, pins = leases(pool / ".Proof.distributed", tasks, film_bytes)
    a, left = publication(local, plan, frames, inputs_report["inventory"])
    b, right = publication(pool, plan, frames, inputs_report["inventory"], journal)
    require(a["source"] == b["source"], "Mismatched source document hashes")
    summary = dict(workers=pins, width=size[0], height=size[1], films=len(tasks), filmBytes=film_bytes * len(tasks),
                   receiptsPerDelivery=len(left), temporalLimit8=1)
    report = dict(inputs=inputs_report, summary=summary,
                  leases=[dict(shot=s, frame=n, **journal[s, n]) for s, n in tasks],
                  local=dict(renderer=a["renderer"], files=left), pool=dict(renderer=b["renderer"], files=right))
    for kind, suffix in [("png", ".png"), ("proRes", ".mov")]:
        report[kind], summary[kind] = compare(local, pool, frames, kind, size)
        names = [n for n in left if n.endswith(suffix)]
        summary[kind].update(files=len(names), identicalFiles=sum(left[n] == right[n] for n in names),
                             localBytes=sum(left[n]["bytes"] for n in names), poolBytes=sum(right[n]["bytes"] for n in names))
    summary["motionPassed"] = not (summary["png"]["failed"] or summary["proRes"]["failed"])
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("local", type=Path)
    parser.add_argument("pool", type=Path)
    parser.add_argument("--report", required=True, type=Path)
    args = parser.parse_args()
    try:
        result = run(args.local, args.pool)
        with args.report.open("x") as stream:
            json.dump(result, stream, allow_nan=False, indent=2)
            stream.write("\n")
    except (OSError, KeyError, TypeError, ValueError, ZeroDivisionError, struct.error, subprocess.SubprocessError) as error:
        parser.error(str(error))
    print(json.dumps(result["summary"], indent=2))
    raise SystemExit(0 if result["summary"]["motionPassed"] else 1)

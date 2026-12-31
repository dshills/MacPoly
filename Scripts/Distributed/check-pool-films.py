#!/usr/bin/env python3
"""Replay the checked pool scenes on local Metal, outside the delivery timer."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile

from compare import compare


def replay_film(command, shot, frame):
    """Drain stderr as the process runs, preserving diagnostics and the receipt format."""
    resets = 0
    with subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE) as replay:
        print(shot, frame, "replay PID", replay.pid, flush=True)
        for line in replay.stderr:
            if line.startswith(b"RENDER_GRAPHICS_RESET "):
                resets += 1
            sys.stderr.write(line.decode(errors="replace"))
        if replay.wait():
            raise subprocess.CalledProcessError(replay.returncode, replay.args)
        return replay.pid, resets


def qualified(rows):
    return bool(rows) and all(row["numeric_pass"] and row["replayResets"] == 0 for row in rows)


def check(trial, cli):
    metrics = json.loads((trial / "metrics.json").read_bytes())
    job = trial / "pool/job.json"
    if hashlib.sha256(job.read_bytes()).hexdigest() != metrics["inputs"]["job"]:
        raise ValueError("Job changed after delivery checks")
    w, h = (metrics["summary"][key] for key in ("width", "height"))
    leases = metrics["leases"]
    if not leases or len(leases) != metrics["summary"]["films"]:
        raise ValueError("Missing checked frames")
    rows = []
    for lease in leases:
        shot, frame = lease["shot"], lease["frame"]
        key = hashlib.sha256(shot.encode()).hexdigest()
        film = job.parent / ".Proof.distributed" / f"{key}-{int(frame)}.film"
        with tempfile.TemporaryDirectory(dir=trial) as scratch:
            scene = Path(scratch) / "scene"
            reference = Path(scratch) / "local.rgba"
            export = subprocess.check_output([cli, "distributed", "export", job, shot, str(frame), scene])
            if json.loads(export)["scene"] != lease["scene"]:
                raise ValueError(f"Scene changed at {shot} {frame}")
            pid, resets = replay_film([cli, "distributed", "replay", scene, reference], shot, frame)
            result = compare([reference, film], w, h, "cross", 64, [])
        for entry in result["inputs"].values():
            del entry["path"]
        if result["inputs"]["test"]["sha256"] != lease["film"]:
            raise ValueError(f"Returned film changed at {shot} {frame}")
        rows.append(dict(shot=shot, number=frame, replayPID=pid, replayResets=resets,
                         scene=lease["scene"],
                         worker=lease["worker"], **result))
        print(shot, frame, "numeric", result["numeric_pass"], "resets", resets, flush=True)
    return rows


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trial", type=Path, help="Directory verified with check-pool-delivery.py")
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    rows = check(args.trial, args.cli)
    with args.report.open("x") as output:
        json.dump(rows, output, allow_nan=False, indent=2)
        output.write("\n")
    raise SystemExit(0 if qualified(rows) else 1)

"""Independently decode Regatta and verify the published generation and its source caches."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess


def verify(root):
    plan = json.loads((root / "job.json").read_bytes())
    shot, = plan["shots"]
    first, last = shot["start"], shot["end"]
    count = last - first + 1
    folder = root / plan["generation"]
    report = json.loads((folder / "delivery.json").read_bytes())
    if not report["complete"] or len(report["outputs"]) != count + 1:
        raise ValueError("Missing delivery output")
    names = [f"Wind-{i:04d}.png" for i in range(first, last+1)] + ["Wind.mp4"]
    for name in names:
        if hashlib.sha256((folder / name).read_bytes()).hexdigest() != report["outputs"][name]:
            raise ValueError(f"Changed delivery file {name}")
    cache_bytes = {}
    for track in ["Main", "Jib", "Tide"]:
        directory = root / track
        data = json.loads((directory / "simulation-v1.json").read_bytes())
        if [chunk["frame"] for chunk in data["chunks"]] != list(range(last+1)):
            raise ValueError(f"Incomplete bake for {track}")
        cache_bytes[track] = 0
        for chunk in data["chunks"]:
            name = "simulation-v1-{}-{}.chunk".format(chunk["frame"], chunk["checksum"])
            raw = (directory / name).read_bytes()
            if len(raw) != chunk["byteCount"] or hashlib.sha256(raw).hexdigest() != chunk["checksum"]:
                raise ValueError(f"Changed simulation chunk {name}")
            cache_bytes[track] += len(raw)
    movie = folder / names[-1]
    stream, = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0",
                       "-show_streams", "-of", "json", movie]))["streams"]
    if (stream["width"], stream["height"], stream["r_frame_rate"], stream["codec_name"]) != (960, 720, "24/1", "h264"):
        raise ValueError("Wrong picture format")
    rows = subprocess.check_output(["ffmpeg", "-v", "error", "-xerror", "-i", movie, "-map", "0:v:0",
                                    "-f", "framemd5", "-"], text=True).splitlines()
    decoded = [row.split(",") for row in rows if row and not row.startswith("#")]
    if [int(row[2]) for row in decoded] != list(range(count)) or len({row[-1] for row in decoded}) != count:
        raise ValueError("Missing or repeated frames")
    return dict(frames=count, duration=stream["duration"], cacheBytes=cache_bytes)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    print(json.dumps(verify(parser.parse_args().directory)))

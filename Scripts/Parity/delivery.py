#!/usr/bin/env python3
"""Q24 independent decode. Supply a fresh work directory and a camera-ready package."""
import argparse
import json
import math
from pathlib import Path
import shutil
import struct
import subprocess
import wave


def verify(binary, package, root):
    root.mkdir(parents=True, exist_ok=False)
    shutil.copytree(package, root / "Turn.macpoly")
    with wave.open(str(root / "test.wav"), "wb") as wav:
        wav.setparams((1, 2, 48000, 0, "NONE", "not compressed"))
        wav.writeframes(b"".join(struct.pack("<h", int(6000 * math.sin(i * math.tau * 440 / 48000)))
                                 for i in range(3 * 48000)))
    shots = []
    for codec in ("proRes4444", "mp4H264", "mp4HEVC", "proRes422"):
        alpha = codec == "proRes4444"
        shot = {"name": "Turn", "start": 0, "end": 47, "movie": codec, "audio": "test.wav"}
        if alpha:
            shot["timecodeStart"] = 86400
        job = {"version": 1, "package": "Turn.macpoly", "generation": codec,
               "width": 192, "height": 128, "transparent": alpha, "shots": [shot],
               "rate": {"numerator": 24000, "denominator": 1001}}
        path = root / (codec + ".json")
        path.write_text(json.dumps(job, indent=2))
        for resume in (False, True):
            args = [binary, "deliver", path, "--json"] + (["--resume"] if resume else [])
            result = json.loads(subprocess.check_output(args))["result"]
            if result["frames"] != 48 or result["reused"] != (48 if resume else 0):
                raise ValueError(result)
        target = root / codec / ("Turn.mov" if codec.startswith("proRes") else "Turn.mp4")
        streams = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-count_frames",
                                "-show_streams", "-of", "json", target]))["streams"]
        video = next(s for s in streams if s["codec_type"] == "video")
        audio = next(s for s in streams if s["codec_type"] == "audio")
        expected = {"mp4H264": "h264", "mp4HEVC": "hevc"}.get(codec, "prores")
        if (video["codec_name"] != expected or video["nb_read_frames"] != "48"
                or video["r_frame_rate"] != "24000/1001" or video["color_transfer"] != "bt709"
                or abs(float(video["duration"]) - 2.002) > 0.0001
                or audio["sample_rate"] != "48000" or audio["codec_name"] != "aac"
                or abs(float(audio["duration"]) - 2.002) > 0.001):
            raise ValueError(streams)
        if alpha:
            plane = subprocess.check_output(["ffmpeg", "-loglevel", "error", "-i", target,
                "-frames:v", "1", "-vf", "alphaextract", "-pix_fmt", "gray", "-f", "rawvideo", "-"])
            if (min(plane), max(plane)) != (0, 255) or video["tags"]["timecode"] != "01:00:00:00":
                raise ValueError("Expected opaque foreground, clear background and source timecode")
        shots.append({"file": str(target), "codec": expected, "frames": video["nb_read_frames"],
                      "rate": video["r_frame_rate"], "alphaChecked": alpha})
    print(json.dumps(shots, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("macpoly", type=Path)
    parser.add_argument("package", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    verify(args.macpoly.resolve(), args.package.resolve(), args.output.resolve())

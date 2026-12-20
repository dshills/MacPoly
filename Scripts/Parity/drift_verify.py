"""Check ordered delivery against externally decoded movie samples. Use Blender's Python."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

import numpy as np


def decode(args, width, height):
    cmd = ["ffmpeg", "-v", "error", *args, "-map", "0:v:0", "-pix_fmt", "rgb24", "-f", "rawvideo", "-"]
    return np.frombuffer(subprocess.check_output(cmd), dtype=np.uint8).reshape(-1, height, width, 3)


def check(directory, repeat=None, crossing=False):
    name, extension = ("Clean", "mp4") if crossing else ("Flight", "mov")
    path = directory / f"{name}.{extension}"
    stream = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0",
                         "-count_frames", "-show_streams", "-of", "json", path]))["streams"][0]
    w, h, n = stream["width"], stream["height"], int(stream["nb_read_frames"])
    timecode = stream.get("tags", {}).get("timecode")
    assert (w, h, stream["r_frame_rate"]) == (800, 560 if crossing else 500, "24/1")
    if crossing:
        assert n == 96 and stream["codec_name"] == "h264" and float(stream["duration"]) == 4
    else:
        assert stream["codec_name"] == "prores" and timecode == "01:00:00:00"
    assert stream["color_transfer"] == "bt709"
    movie = decode(["-i", path], w, h)
    frames = decode(["-framerate", "24", "-i", directory / f"{name}-%04d.png"], w, h)
    assert movie.shape == frames.shape == (n, h, w, 3)
    if repeat:
        again = decode(["-framerate", "24", "-i", repeat / f"{name}-%04d.png"], w, h)
        assert again.shape == frames.shape
        difference = np.max(abs(again.astype(np.int16) - frames.astype(np.int16)), axis=3)
        print(json.dumps(dict(differentPixels=int(np.sum(difference > 0)), maxRGB=int(difference.max()),
                              beyondTwo=int(np.sum(difference > 2)), totalPixels=difference.size)))
        if difference.max() > 2:
            raise ValueError("A fresh render changed a pixel by more than two display levels.")
    unique = len({hashlib.sha256(image).digest() for image in movie})
    assert n == unique, "Repeated decoded frame"
    # Compare spatial order after removing each channel's display offset and gain.
    # This tests the edit and ordering. Rec.709 and sRGB have different transfer functions.
    def signature(images):
        reduced = images.reshape(n, h//4, 4, w//4, 4, 3).mean(axis=(2,4), dtype=np.float32)
        reduced -= reduced.mean(axis=(1,2), keepdims=True)
        reduced /= np.maximum(1e-5, reduced.std(axis=(1,2), keepdims=True))
        return reduced.reshape(n,-1)
    a, b = signature(movie), signature(frames)
    correlation = a @ b.T / a.shape[1]
    assert np.array_equal(correlation.argmax(axis=1), np.arange(n)), "Frame content or order mismatch"
    assert np.min(correlation.diagonal()) > 0.98
    print(json.dumps(dict(frames=n, distinct=unique, duration=float(stream["duration"]),
                          minCorrelation=float(np.min(correlation.diagonal())), timecode=timecode)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--repeat", type=Path)
    parser.add_argument("--crossing", action="store_true", help="Verify the 4-second H.264 carrier change")
    args = parser.parse_args()
    check(args.directory, args.repeat, args.crossing)

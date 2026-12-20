"""Check Signal's retake, exported movie and PCM mix with Blender's Python and FFmpeg."""
from pathlib import Path
import argparse
import json
import subprocess

import numpy as np


def sound(file):
    raw = subprocess.check_output(["ffmpeg", "-v", "error", "-xerror", "-i", file, "-map", "0:a",
                                   "-ac", "1", "-ar", "48000", "-f", "f32le", "-"])
    return np.frombuffer(raw, dtype="<f4")


def verify(root):
    timeline = json.loads((root / "Contact.mpsequence").read_bytes())
    n = timeline["root"]["duration"]
    start = 3*n//4
    assert len(timeline["nested"][0]["strips"]) == 3
    first = json.loads((root / "Take/delivery.json").read_bytes())
    update = json.loads((root / "Contact/delivery.json").read_bytes())
    assert first["complete"] and update["complete"]
    assert set(first["outputs"]) == {f"Orbiter-{i:04d}.png" for i in range(n)}
    assert set(update["outputs"]) == {f"Orbiter-{i:04d}.png" for i in range(start,n)}
    assert all(first["outputs"][key] != digest for key, digest in update["outputs"].items())

    movie = root / "Final/movie.mp4"
    info = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-show_streams",
                                                "-of", "json", movie]))["streams"]
    video, = [s for s in info if s["codec_type"] == "video"]
    audio, = [s for s in info if s["codec_type"] == "audio"]
    assert (video["codec_name"], video["width"], video["height"], video["r_frame_rate"]) == ("h264", 960, 600, "24/1")
    assert (audio["codec_name"], audio["sample_rate"], audio["channels"]) == ("aac", "48000", 2)
    assert abs(float(video["duration"]) - n/24) < 0.0001
    frames = subprocess.check_output(["ffmpeg", "-v", "error", "-xerror", "-i", movie, "-map", "0:v:0",
                                      "-f", "framemd5", "-"], text=True)
    values = [line.split(",") for line in frames.splitlines() if line and not line.startswith("#")]
    assert [int(row[2]) for row in values] == list(range(n))
    assert len({row[-1] for row in values}) == n

    original = sound(root / "Chimes.wav")
    pcm = sound(root / "Final/mix.wav")
    decoded = sound(movie)
    assert len(pcm) == len(original) == n*2000 and abs(len(decoded)-len(pcm)) <= 1024
    # Chimes has a linear five-frame tail in the authored edit.
    expected = original.copy()
    expected[-10000:] *= np.arange(10000, 0, -1, dtype=np.float32)/10000
    # Recover every musical attack by matching a quarter-second of waveform.
    # Limit to ±1/2 frame, including a one-sample margin to detect boundary hits.
    offsets = []
    for step in range(8):
        k = ((step*n+7)//8)*2000
        end = min(k+12000, len(original))
        ref = expected[k:end]
        lo = max(0, k-1001)
        hi = min(len(decoded), end+1001)
        pair = []
        for recording in [pcm, decoded]:
            segment = recording[lo:hi]
            dot = np.correlate(segment, ref, mode="valid")
            energy = np.concatenate(([0.0], np.cumsum(segment.astype(np.float64)**2)))
            gain = np.sqrt((energy[len(ref):]-energy[:-len(ref)]) * (ref @ ref))
            matching = dot / np.maximum(gain, 1e-10)
            assert np.max(matching) > 0.99, "Lost or changed note"
            pair.append(int(np.argmax(matching)) + lo - k)
        assert abs(pair[0]) <= 1 and abs(pair[1]) <= 1000, pair
        offsets.append(pair)
    return dict(frames=n, newFrames=n-start, distinct=n, samples=len(pcm), noteOffsetsPCMAndAAC=offsets)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    print(json.dumps(verify(parser.parse_args().directory)))

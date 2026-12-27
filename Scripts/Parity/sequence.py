#!/usr/bin/env python3
"""Q28. Generate minute pulses, render two ten-minute edits, verify independently with FFmpeg."""
import argparse
import json
import math
from pathlib import Path
import subprocess
import wave

import numpy as np

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
HZ = 48000


def build(products, target):
    subprocess.run(["xcrun", "swiftc", "-O", "-parse-as-library", "-target", "arm64-apple-macos15.0",
                    "-module-cache-path", str(target.parent / "modules"), "-I", str(products),
                    "-I", str(ROOT / "Sources/PolyGeometry/include"), "-L", str(products),
                    str(HERE / "sequence_probe.swift"), "-lPolyJobs", "-lPolyMetal", "-lPolyEvaluation",
                    "-lPolyStorage", "-lPolyExchange", "-lPolyAutomation", "-lPolyCore", "-lPolyGeometry", "-lc++", "-lz",
                    "-o", str(target)], check=True)


def sound(path):
    with wave.open(str(path), "wb") as f:
        f.setparams((1, 2, HZ, 0, "NONE", ""))
        data = np.zeros(HZ, dtype="<i2")
        for second in range(301):
            data[0] = 30000 if second and second % 30 == 0 else 0
            f.writeframes(data.tobytes())


def decode(path, *options):
    return subprocess.check_output(["ffmpeg", "-v", "error", "-i", str(path), *options, "-"])


def report(folder, numerator):
    output = folder/"final"
    movie = output/"movie.mp4"
    info = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-show_streams",
                                               "-of", "json", str(movie)]))["streams"]
    video = next(x for x in info if x["codec_type"] == "video")
    audio = next(x for x in info if x["codec_type"] == "audio")
    rate = f"{numerator}/1001"
    if video["r_frame_rate"] != rate or int(audio["sample_rate"]) != HZ or audio["channels"] != 2:
        raise ValueError("Unexpected encoded frame rate or sound layout")
    expected = math.ceil(600*numerator/1001) + 2
    pixels = np.frombuffer(decode(movie, "-map", "0:v:0", "-fps_mode", "passthrough",
                                  "-pix_fmt", "rgb24", "-f", "rawvideo"), np.uint8).reshape(-1,32,32,3)
    labels = np.argmax(pixels.mean(axis=(1,2)), axis=1)
    target = np.full(expected, 2)
    target[10:25] = 0
    target[25:50] = 1
    np.testing.assert_array_equal(labels, target)
    # The alternating 1/0.12 linear pattern is absent from the proxy.
    contrast = float(np.std(pixels[12,:,:,0]))
    if contrast < 4:
        raise ValueError("The final video used a proxy")
    checks = {}
    for key, path in [("wav", output/"mix.wav"), ("aac", movie)]:
        # FFmpeg applies sample trimming from the AAC container edit list.
        values = np.frombuffer(decode(path, "-map", "0:a:0", "-ac", "1", "-f", "f32le"), "<f4")
        delta = []
        for minute in range(1,11):
            expected_sample = HZ * minute * 60
            a = expected_sample - 5000
            area = np.abs(values[a:expected_sample+5000])
            if area.size < 5001 or area.max() < 0.05:
                raise ValueError(f"{key} missing pulse at minute {minute}")
            delta.append(int(np.argmax(area)) + a - expected_sample)
        tolerance = 1 if key == "wav" else HZ*1001/(2*numerator)
        if max(map(abs, delta)) > tolerance:
            raise ValueError(f"{key} sync outside tolerance {tolerance}: {delta}")
        checks[key] = dict(sampleDeltas=delta, decodedSamples=values.size)
    return dict(rate=rate, frames=expected, cuts=[10,25,50], sourceContrast=contrast, **checks)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--products", type=Path, default=ROOT/".build/DerivedData/Build/Products/Release")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--probe", type=Path)
    parser.add_argument("--check-only", action="store_true")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    probe = args.probe.resolve() if args.probe else out/"sequence-probe"
    if not args.probe and not args.check_only:
        build(args.products.resolve(), probe)
    results = []
    for numerator in (24000,30000):
        folder = out/str(numerator)
        if not args.check_only:
            folder.mkdir()
            sound(folder/"sync.wav")
            subprocess.run([probe, folder, str(numerator)], check=True)
        results.append(report(folder,numerator))
    (out/"sequence-check.json").write_text(json.dumps(results,indent=2))
    print(json.dumps(results,indent=2))


if __name__ == "__main__":
    main()

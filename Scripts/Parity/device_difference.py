"""Compare every delivered 4K RGBA pixel, preserving an exact map of the peak RGB change."""
import argparse
import json
from pathlib import Path

import numpy as np

from production_frames import decode, require
from verify import file_hash


def compare(a, b, width, height):
    require(width > 0 and height > 0 and len(a) == len(b) == width*height*4, "Wrong RGBA length")
    before, after = (np.frombuffer(p, np.uint8).reshape(height, width, 4) for p in (a, b))
    change = after.astype(np.int16) - before
    rgb = change[:, :, :3]
    peak = np.abs(rgb).max(axis=2).astype(np.uint8)
    histogram = np.bincount(peak.ravel(), minlength=256)
    largest = []
    for value in np.flatnonzero(histogram)[::-1]:
        if value == 0:
            break
        for index in np.flatnonzero(peak == value)[:3-len(largest)]:
            y, x = divmod(int(index), width)
            largest.append(dict(x=x, y=y, peak=int(value), before=before[y, x].tolist(),
                                after=after[y, x].tolist()))
        if len(largest) == 3:
            break
    tile_max = [[int(peak[y:y+256, x:x+256].max()) for x in range(0, width, 256)]
                for y in range(0, height, 256)]
    report = dict(width=width, height=height, alphaChanged=int(np.count_nonzero(change[:, :, 3])),
                  rgbChanged=int(np.count_nonzero(peak)), histogram=histogram.tolist(),
                  above={str(t): int(histogram[t+1:].sum()) for t in (1, 4, 16, 64, 128)},
                  rgbMeanAbsolute=float(np.abs(rgb).mean()), signedMean=rgb.mean(axis=(0, 1)).tolist(),
                  rgbRMSE=float(np.sqrt(np.square(rgb, dtype=np.float64).mean())),
                  peak=int(peak.max()), largest=largest, tileMax256=tile_max)
    return report, peak.tobytes()


def verified(path, digest):
    require(file_hash(path) == digest, f"Unexpected SHA-256 for {path}")
    return decode(path, 3840, 2160)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("before", "after"):
        p.add_argument(name, type=Path)
        p.add_argument(name + "_sha256")
    p.add_argument("out", type=Path)
    args = p.parse_args()
    data, pixel_map = compare(verified(args.before, args.before_sha256),
                              verified(args.after, args.after_sha256), 3840, 2160)
    data.update(beforeSHA256=args.before_sha256, afterSHA256=args.after_sha256)
    args.out.mkdir(parents=True, exist_ok=False)
    # Top-left origin, one unsigned byte per pixel, lossless even for one-step changes.
    path = args.out / "peak.pgm"
    path.write_bytes(b"P5\n3840 2160\n255\n" + pixel_map)
    data["mapSHA256"] = file_hash(path)
    (args.out / "report.json").write_text(json.dumps(data, indent=2, allow_nan=False) + "\n")

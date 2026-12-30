#!/usr/bin/env python3
"""Compare premultiplied, top-down little-endian Float32 RGBA films without dependencies.

python3 Scripts/Distributed/compare.py reference.rgba test.rgba 640 360 --gate cross
python3 Scripts/Distributed/compare.py ref1.rgba test1.rgba 640 360 ref0.rgba test0.rgba

Use the same blocks and optional regions for every run. Exit 0 means the numerical
checks passed, 1 means a tolerance failed and 2 means malformed input. Review
diagnostic IDs, geometry, materials and motion separately before qualifying a pool.
"""
import argparse
from contextlib import ExitStack
import hashlib
import json
import math
import os
import struct

PIXEL = struct.Struct("<4f")


def display(value):
    """Premultiplied linear RGB over black, no tone map, zero stops, continuous sRGB."""
    if value >= 1:
        return 1.0
    if value <= 0.0031308:
        return 12.92 * max(0.0, value)
    return 1.055 * value ** (1 / 2.4) - 0.055


def peak(error, x, y, channel):
    return dict(error=error, x=x, y=y, channel=channel)


class Region:
    def __init__(self, x, y, width, height):
        self.bounds = (x, y, width, height)
        self.energy = self.error = 0.0
        self.rgb_changed = self.alpha_changed = 0
        self.alpha_max = 0.0
        self.peak = peak(0.0, x, y, "R")

    def add(self, x, y, energy, error, largest, channel, alpha):
        self.energy += energy
        self.error += error
        self.rgb_changed += largest != 0
        self.alpha_changed += alpha != 0
        self.alpha_max = max(self.alpha_max, alpha)
        if largest > self.peak["error"]:
            self.peak = peak(largest, x, y, channel)

    def report(self, rgb_limit, alpha_limit):
        _, _, width, height = self.bounds
        pixels = width * height
        absolute = math.sqrt(self.error / (3 * pixels))
        relative = math.sqrt(self.error / self.energy) if self.energy else None
        ok = absolute <= 0.0001 if relative is None else relative <= rgb_limit
        return dict(bounds=self.bounds, pixels=pixels, rgb_changed=self.rgb_changed,
                    alpha_changed=self.alpha_changed, max_alpha_error=self.alpha_max,
                    peak_rgb=self.peak, absolute_rgb_rms=absolute, relative_rgb_rms=relative,
                    passed=ok and self.alpha_max <= alpha_limit)


def compare(paths, width, height, gate, block, rectangles):
    """Accumulate in binary64 from complete RGBA rows, preserving linear highlights."""
    same = gate == "same"
    frame_limit, alpha_limit = (0.0001, 0.00001) if same else (0.005, 0.001)
    frame = Region(0, 0, width, height)
    blocks = []
    regions = [Region(*bounds) for bounds in rectangles]
    temporal = len(paths) == 4
    residual_sum = 0.0
    residual_peak = peak(0.0, 0, 0, "R")
    byte_equal = True
    hashes = [hashlib.sha256() for _ in paths]
    with ExitStack() as stack:
        files = [stack.enter_context(open(path, "rb")) for path in paths]
        row_bytes = width * PIXEL.size
        for f in files:
            if os.fstat(f.fileno()).st_size != row_bytes * height:
                raise ValueError(f"{f.name} must contain exactly {row_bytes * height} bytes")
        for y in range(height):
            if y % block == 0:
                strip = [Region(x, y, min(block, width - x), min(block, height - y))
                         for x in range(0, width, block)]
                blocks.extend(strip)
            spans = [(r.bounds[0], r.bounds[0] + r.bounds[2], r) for r in regions
                     if r.bounds[1] <= y < r.bounds[1] + r.bounds[3]]
            rows = []
            for f, digest in zip(files, hashes):
                row = f.read(row_bytes)
                if len(row) != row_bytes:
                    raise ValueError(f"{f.name} truncated at row {y}")
                digest.update(row)
                rows.append(row)
            byte_equal &= rows[0] == rows[1]
            for x, colors in enumerate(zip(*(PIXEL.iter_unpack(row) for row in rows))):
                for i, (r, g, b, a) in enumerate(colors):
                    if not (math.isfinite(r) and math.isfinite(g) and math.isfinite(b) and 0 <= a <= 1):
                        raise ValueError(f"Invalid film component in {paths[i]} at ({x},{y})")
                (r, g, b, a), (u, v, w, t) = colors[:2]
                dr, dg, db = abs(u - r), abs(v - g), abs(w - b)
                largest = max(dr, dg, db)
                channel = "R" if largest == dr else "G" if largest == dg else "B"
                energy = r*r + g*g + b*b
                error = dr*dr + dg*dg + db*db
                alpha = abs(t - a)
                frame.add(x, y, energy, error, largest, channel, alpha)
                strip[x // block].add(x, y, energy, error, largest, channel, alpha)
                for start, end, region in spans:
                    if start <= x < end:
                        region.add(x, y, energy, error, largest, channel, alpha)
                if temporal:
                    ref, test, prev_ref, prev_test = colors
                    for i in range(3):
                        delta = display(test[i]) - display(prev_test[i])
                        control = display(ref[i]) - display(prev_ref[i])
                        residual = abs(delta - control)
                        residual_sum += residual * residual
                        if residual > residual_peak["error"]:
                            residual_peak = peak(residual, x, y, "RGB"[i])
        if any(f.read(1) for f in files):
            raise ValueError("Film size changed during comparison")

    stats = frame.report(frame_limit, alpha_limit)
    tiles = [r.report(0.01, alpha_limit) for r in blocks]
    extra = [r.report(0.01, alpha_limit) for r in regions]
    passed = stats["passed"] and (same or all(r["passed"] for r in tiles + extra))
    motion = None
    if temporal:
        rms = math.sqrt(residual_sum / (3 * width * height))
        motion = dict(display="sRGB over black, zero exposure stops", residual_rms=rms,
                      peak=residual_peak, limit=1/255, passed=rms <= 1/255)
        passed &= motion["passed"]
    roles = ("reference", "test", "previous_reference", "previous_test")
    inputs = {role: dict(path=path, sha256=d.hexdigest()) for role, path, d in zip(roles, paths, hashes)}
    return dict(gate=gate, numeric_pass=passed, byte_equal=byte_equal, inputs=inputs,
                limits=dict(relative_rgb_rms=frame_limit, max_alpha_error=alpha_limit,
                            black_absolute_rgb_rms=0.0001, cross_region_relative_rgb_rms=0.01),
                frame=stats, temporal=motion, block_size=block, blocks=tiles, regions=extra)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("reference")
    parser.add_argument("test")
    parser.add_argument("width", type=int)
    parser.add_argument("height", type=int)
    parser.add_argument("previous_reference", nargs="?")
    parser.add_argument("previous_test", nargs="?")
    parser.add_argument("--gate", choices=["same", "cross"], default="cross",
                        help="same device (frame only) or cross device (frame and regions)")
    parser.add_argument("--block", type=int, default=64, help="square block side in pixels (default 64)")
    parser.add_argument("--region", metavar="X,Y,W,H", action="append", default=[],
                        help="additional top-left region, repeatable")
    args = parser.parse_args()
    w, h, step = args.width, args.height, args.block
    if not (1 <= w <= 4096 and 1 <= h <= 4096 and step > 0):
        parser.error("Expected two dimensions in 1…4096 and a positive block size")
    if math.ceil(w/step) * math.ceil(h/step) > 16384:
        parser.error("Choose a larger block size to stay within 16384 blocks")
    paths = [args.reference, args.test]
    if (args.previous_reference is None) != (args.previous_test is None):
        parser.error("Temporal comparison needs both previous films")
    if args.previous_reference is not None:
        paths.extend([args.previous_reference, args.previous_test])
    rectangles = []
    try:
        for region in args.region:
            x, y, width, height = map(int, region.split(","))
            if not (0 <= x < x + width <= w and 0 <= y < y + height <= h):
                parser.error(f"Invalid region {region}")
            rectangles.append((x, y, width, height))
        report = compare(paths, w, h, args.gate, step, rectangles)
    except (OSError, ValueError) as error:
        parser.error(str(error))
    print(json.dumps(report, allow_nan=False, indent=2))
    return 0 if report["numeric_pass"] else 1


if __name__ == "__main__":
    raise SystemExit(main())

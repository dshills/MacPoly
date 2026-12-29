"""Locate recurring changes in native previews. Emit JSON and exit 1 on any changed pixel.

Compares PNG filter types None and Sub from workflow_replay.py output directories.
python3 -B Scripts/Parity/workflow_replay_analysis.py .build/p38/{base,fast,prepared}-{shots,rest} \
    .build/p38/reverse .build/p38/isolated/*
"""
import argparse
from array import array
from collections import Counter, defaultdict
from hashlib import sha256
from itertools import accumulate
import json
from pathlib import Path
import struct
import sys
import zlib

WIDTH, HEIGHT = 768, 432
ACTIONS = ("open", "edit", "undo", "redo", "undo2", "redo2", "undo3", "redo3")


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def decode(data):
    """Read the panel's noninterlaced 8-bit RGB(A) PNGs without FFmpeg or color conversion."""
    require(data[:8] == b"\x89PNG\r\n\x1a\n", "PNG signature")
    pos, channels, compressed = 8, None, bytearray()
    while True:
        length, tag = struct.unpack_from(">I4s", data, pos)
        end = pos + 8 + length
        payload = data[pos + 8:end]
        require(zlib.crc32(data[pos+4:end]) == struct.unpack_from(">I", data, end)[0], "PNG chunk CRC")
        if tag == b"IHDR":
            w, h, bits, mode, method, filter_type, interlace = struct.unpack(">IIBBBBB", payload)
            require(pos == 8 and (w, h, bits) == (WIDTH, HEIGHT, 8) and mode in (2, 6) and
                    not (method or filter_type or interlace), "Unexpected panel format")
            channels = 3 if mode == 2 else 4
        elif tag == b"IDAT":
            compressed.extend(payload)
        elif tag == b"IEND":
            require(not payload and end + 4 == len(data), "Incomplete PNG")
            break
        else:
            require(tag[0] & 32 and tag != b"tRNS", f"Unsupported PNG chunk {tag}")
        pos = end + 4
    require(channels is not None, "Missing PNG header")
    stride = WIDTH * channels + 1
    stream = zlib.decompressobj()
    raw = stream.decompress(compressed, stride * HEIGHT + 1)
    require(stream.eof and not stream.unused_data and len(raw) == stride * HEIGHT, "Bad PNG rows")
    rgba = bytearray(b"\xff") * (WIDTH * HEIGHT * 4)
    for row in range(HEIGHT):
        start = row * stride
        method = raw[start]
        require(method in (0, 1), f"Unsupported panel PNG filter {method}")
        for c in range(channels):
            values = raw[start+1+c:start+stride:channels]
            if method == 1:  # Sub, cumulative sum modulo 256 for each byte lane.
                sums = array("I", accumulate(values))
                low = 0 if sys.byteorder == "little" else sums.itemsize - 1
                values = sums.tobytes()[low::sums.itemsize]
            rgba[row*WIDTH*4+c:(row+1)*WIDTH*4:4] = values
    return bytes(rgba)


def changed(a, b):
    require(len(a) == len(b) and len(a) % 4 == 0, "Inconsistent image lengths")
    if a == b:
        return set()
    left, right = memoryview(a).cast("I"), memoryview(b).cast("I")
    return {i for i, (x, y) in enumerate(zip(left, right)) if x != y}


def summarize(frames, bitmaps):
    """Group pixels with identical change histories, independent of sign or amplitude."""
    counts = Counter(f["rgba"] for f in frames)
    reference = bitmaps[frames[0]["rgba"]]
    points = set()
    for h in counts:
        points.update(changed(reference, bitmaps[h]))
    # Preserve exact union size and fail even if a stale whole frame makes clustering impractical.
    result = dict(frames=frames, variants=counts, variablePixels=len(points))
    if len(points) > 4096:
        result["clusterLimitExceeded"] = True
        return result
    groups = defaultdict(list)
    worst = 0
    for index in sorted(points):
        colors = {h: bitmaps[h][4*index:4*index+4] for h in counts}
        labels = {}
        pattern = tuple(labels.setdefault(colors[f["rgba"]], len(labels)) for f in frames)
        delta = max(max(channel) - min(channel) for channel in zip(*labels))
        worst = max(worst, delta)
        groups[pattern].append(dict(x=index % WIDTH, y=index // WIDTH, maxChannel=delta,
                                    rgba=[list(v) for v in labels]))
    clusters = []
    for pattern, pixels in groups.items():
        x, y = ([p[k] for p in pixels] for k in ("x", "y"))
        tiles = sorted({(a//16*16, b//8*8) for a, b in zip(x, y)})
        clusters.append(dict(pattern=pattern, pixels=pixels, groupOrigins16x8=tiles,
                             boundsInclusive=[min(x), min(y), max(x), max(y)]))
    return dict(**result, maxChannel=worst, clusters=clusters)


def analyze(folders):
    projects = defaultdict(list)
    for folder in folders:
        reports = json.loads((folder / "replay.json").read_bytes())
        require(reports and set(reports) == {p.parent.name for p in folder.glob("*/native.json")},
                f"Missing panel in {folder}")
        for name, report in reports.items():
            projects[name].append((folder, report))
    result = {}
    for name, panels in projects.items():
        states = {"open": [], "edit": []}
        bitmaps, decoded = {}, {}
        for folder, report in panels:
            panel = folder / name
            native = json.loads((panel / "native.json").read_bytes())
            samples = native["samples"]
            require(native["scene"] == name and tuple(s["action"] for s in samples) == ACTIONS and
                    len(report["rgba"]) == len(samples), f"Invalid history in {panel}")
            if "burst" in native:
                samples.append(dict(action="burst", ready=native["burst"]["lastInputToReady"]))
            require({p.stem for p in panel.glob("*.png")} == {s["action"] for s in samples},
                    f"Unexpected PNG inventory in {panel}")
            anchors = {}
            for i, sample in enumerate(samples):
                action = sample["action"]
                state = ACTIONS[i % 2]
                if action != "burst":
                    require(sample["undoCount"] == i % 2, f"Unexpected undo depth at {panel}/{action}")
                data = (panel / (action + ".png")).read_bytes()
                key = sha256(data).digest()
                if key not in decoded:
                    pixels = decode(data)
                    h = sha256(pixels).hexdigest()
                    decoded[key] = h
                    bitmaps[h] = pixels
                h = decoded[key]
                if action != "burst":
                    require(report["rgba"][i] == h, f"Decoded RGBA disagrees with replay at {panel}/{action}")
                anchor = anchors.setdefault(state, h)
                states[state].append(dict(run=folder.name, action=action, rgba=h, differsFromLocalAnchor=h != anchor,
                                          readySeconds=sample["ready"], prepared=native.get("shaderPreparation")))
            require(anchors["open"] != anchors["edit"], f"Invisible edit in {panel}")
        result[name] = {state: summarize(frames, bitmaps) for state, frames in states.items()}
    return result


def negative_control():
    # Two synchronous flips across a 16x8 boundary, plus one independent alpha change.
    original = bytes(4 * WIDTH * 9)
    other = bytearray(original)
    for i in (15, 16):
        other[4*i] = 1
    alpha = bytearray(original)
    alpha[-1] = 1
    bitmaps = dict(a=original, b=bytes(other), c=bytes(alpha))
    require(summarize([dict(rgba="a")] * 2, bitmaps)["variablePixels"] == 0, "Identical frames diverged")
    test = summarize([dict(rgba=k) for k in "abca"], bitmaps)
    require(test["variablePixels"] == 3 and test["maxChannel"] == 1 and len(test["clusters"]) == 2 and
            test["clusters"][0]["groupOrigins16x8"] == [(0, 0), (16, 0)] and
            test["clusters"][1]["boundsInclusive"] == [WIDTH-1, 8, WIDTH-1, 8], "Missed injected changes")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folders", type=Path, nargs="+")
    args = parser.parse_args()
    require(len({p.name for p in args.folders}) == len(args.folders), "Use distinct run names")
    negative_control()
    projects = analyze(args.folders)
    exact = all(not s["variablePixels"] for states in projects.values() for s in states.values())
    report = dict(exact=exact, projects=projects, origin="top-left, zero-based",
                  pattern="Each number selects a pixel RGBA value, in frame order.",
                  groups="16x8 bins describe spatial coincidence. They cannot identify a rendering stage.")
    print(json.dumps(report, allow_nan=False))
    sys.exit(0 if exact else 1)

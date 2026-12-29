"""Read actual foot rotation key times from Mira's GLB without the native importer."""
import hashlib
import json
import math
from pathlib import Path
import struct
import sys


def inspect(data, wave_rate=30, rotations=None, tilt=None):
    size, kind = struct.unpack_from("<I4s", data, 12)
    if kind != b"JSON" or data[24 + size:28 + size] != b"BIN\x00":
        raise ValueError("Expected a GLB with embedded animation data")
    doc = json.loads(data[20:20 + size])
    clips = {}
    for action in doc["animations"]:
        name = action["name"]
        rate = {"Mira Idle": 30, "Mira Wave": wave_rate}[name]
        frames = {"Mira Idle": 73, "Mira Wave": 161 if rate == 60 else 81}[name]
        if name in clips:
            raise ValueError("Ambiguous action")
        clips[name] = {}
        for channel in action["channels"]:
            target = channel["target"]
            joint = doc["nodes"][target["node"]]["name"]
            if target["path"] != "rotation" or joint not in ("Foot.L", "Foot.R"):
                continue
            # The tilted control can subdivide the interval immediately after its edited key.
            extra = tilt if name == "Mira Wave" and joint == "Foot.L" else None
            grid = list(range(frames))
            if extra is not None:
                grid.insert(extra + 1, extra + 0.5)
            sampler = action["samplers"][channel["sampler"]]
            accessor = doc["accessors"][sampler["input"]]
            if (joint in clips[name] or sampler.get("interpolation", "LINEAR") != "LINEAR" or
                    accessor["type"] != "SCALAR" or accessor["componentType"] != 5126 or
                    accessor["count"] != len(grid) or "sparse" in accessor):
                raise ValueError(f"Unexpected {name} {joint} key layout")
            view = doc["bufferViews"][accessor["bufferView"]]
            start = size + 28 + view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
            for i, expected in enumerate(grid):
                seconds, = struct.unpack_from("<f", data, start + i * view.get("byteStride", 4))
                if not abs(seconds * rate - expected) < 1e-5:
                    raise ValueError(f"{name} {joint} no longer sampled at {rate} fps")
            if rotations is not None:
                out = doc["accessors"][sampler["output"]]
                if out["type"] != "VEC4" or out["componentType"] != 5126 or out["count"] != len(grid) or "sparse" in out:
                    raise ValueError("Unexpected rotation accessor")
                values = doc["bufferViews"][out["bufferView"]]
                offset = size + 28 + values.get("byteOffset", 0) + out.get("byteOffset", 0)
                keys = [struct.unpack_from("<4f", data, offset + i * values.get("byteStride", 16))
                        for i in range(len(grid))]
                if extra is not None:
                    mid = keys.pop(extra + 1)
                    half = angle(keys[extra], keys[extra + 1]) / 2
                    if max(abs(angle(mid, key) - half) for key in keys[extra:extra + 2]) > 0.001:
                        raise ValueError("Unexpected rotation at adaptive key")
                rotations[name, joint] = keys
            clips[name][joint] = len(grid)
    if len(clips) != 2 or any(len(joints) != 2 for joints in clips.values()):
        raise ValueError("Missing clip or foot")
    return dict(rotationKeys=clips, bytes=len(data), sha256=hashlib.sha256(data).hexdigest())


def angle(a, b):
    if not all(abs(math.hypot(*q) - 1) < 1e-5 for q in (a, b)):
        raise ValueError("Bad foot rotation")
    cosine = abs(sum(x * y for x, y in zip(a, b))) / (math.hypot(*a) * math.hypot(*b))
    return math.degrees(2 * math.acos(min(1, cosine)))


def doubled(original, directory):
    """Both soles must keep all authored whole frames. Only the tilted key may differ."""
    old, current = {}, {}
    inspect(original.read_bytes(), rotations=old)
    report = inspect((directory / "Wave60.glb").read_bytes(), 60, current)
    changes = [angle(a, b) for key, values in old.items() for a, b in
               zip(values, current[key][::2 if key[0] == "Mira Wave" else 1])]
    report["maxExistingKeyChangeDegrees"] = max(changes)
    if max(changes) > 0.001:
        raise ValueError("Doubling changed an existing foot key")
    for n, trial in [(1, "Half"), (2, "Whole")]:
        test = {}
        info = inspect((directory / (trial + ".glb")).read_bytes(), 60, test, tilt=n)
        report[trial + "FootKeys"] = info["rotationKeys"]["Mira Wave"]["Foot.L"]
        for key, reference in current.items():
            for i, (a, b) in enumerate(zip(reference, test[key])):
                expected = 4 if key == ("Mira Wave", "Foot.L") and i == n else 0
                degrees = angle(a, b)
                if abs(degrees - expected) > 0.001:
                    raise ValueError(f"Unexpected {trial} tilt at {key} {i}: {degrees}")
                if expected:
                    report[trial + "Degrees"] = degrees
    return report


if __name__ == "__main__":
    original, directory = map(Path, sys.argv[1:3])
    if sys.argv[3:] == ["--double"]:
        report = doubled(original, directory)
    else:
        data = (directory / "Wave-midpoints.glb").read_bytes()
        report = inspect(data)
        if data != original.read_bytes():
            raise ValueError("Re-export changed the original bake")
    with (directory / "times.json").open("x") as stream:
        json.dump(report, stream, indent=2)
    print(json.dumps(report))

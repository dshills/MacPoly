"""Read actual foot rotation key times from Mira's GLB without the native importer."""
import hashlib
import json
from pathlib import Path
import struct
import sys


def inspect(data):
    size, kind = struct.unpack_from("<I4s", data, 12)
    if kind != b"JSON" or data[24 + size:28 + size] != b"BIN\x00":
        raise ValueError("Expected a GLB with embedded animation data")
    doc = json.loads(data[20:20 + size])
    clips = {}
    for action in doc["animations"]:
        name = action["name"]
        frames = {"Mira Idle": 73, "Mira Wave": 81}[name]
        if name in clips:
            raise ValueError("Ambiguous action")
        clips[name] = {}
        for channel in action["channels"]:
            target = channel["target"]
            joint = doc["nodes"][target["node"]]["name"]
            if target["path"] != "rotation" or joint not in ("Foot.L", "Foot.R"):
                continue
            sampler = action["samplers"][channel["sampler"]]
            accessor = doc["accessors"][sampler["input"]]
            if (joint in clips[name] or sampler.get("interpolation", "LINEAR") != "LINEAR" or
                    accessor["type"] != "SCALAR" or accessor["componentType"] != 5126 or
                    accessor["count"] != frames or "sparse" in accessor):
                raise ValueError(f"Unexpected {name} {joint} key layout")
            view = doc["bufferViews"][accessor["bufferView"]]
            start = size + 28 + view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
            for i in range(frames):
                seconds, = struct.unpack_from("<f", data, start + i * view.get("byteStride", 4))
                if not abs(seconds * 30 - i) < 1e-5:
                    raise ValueError(f"{name} {joint} no longer sampled at 30 fps")
            clips[name][joint] = frames
    if len(clips) != 2 or any(len(joints) != 2 for joints in clips.values()):
        raise ValueError("Missing clip or foot")
    return dict(rotationKeys=clips, bytes=len(data), sha256=hashlib.sha256(data).hexdigest())


if __name__ == "__main__":
    original, directory = map(Path, sys.argv[1:])
    data = (directory / "Wave-midpoints.glb").read_bytes()
    report = inspect(data)
    if data != original.read_bytes():
        raise ValueError("Re-export changed the original bake")
    with (directory / "times.json").open("x") as stream:
        json.dump(report, stream, indent=2)
    print(json.dumps(report))

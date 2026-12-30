"""Explicit hardware regressions. Usage: python3 Workers/Portable/test_gpu.py <binary>"""
import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile

binary = Path(sys.argv[1]).resolve(strict=True)
chart = Path(__file__).resolve().parents[2] / "Fixtures/Distributed/Chart"


def replay(name, code=0, mode="replay", **settings):
    out = root / (name + ".rgba")
    run = subprocess.run([binary, "distributed", mode, scene, out],
                         env=dict(os.environ, **settings), timeout=60, capture_output=True, text=True)
    if run.returncode != code or out.exists() != (code == 0):
        raise RuntimeError(f"{name} exited {run.returncode} instead of {code}: {run.stderr}")
    return out.read_bytes() if code == 0 else None


def srgb_ramp(scene):
    """A 16 × 16 texture with every byte value once in each channel."""
    def blob(payload):
        digest = hashlib.sha256(payload).hexdigest()
        (scene / "blobs" / digest).write_bytes(payload)
        return digest

    # Reuse the chart triangle order, +Z normals and white material. With
    # focal scale 2 and z = -2 this square fills the entire 64 × 64 film.
    data = json.loads((chart / "scene.json").read_bytes())
    data.update(width=64, height=64, instances=data["instances"][:1])
    data["camera"]["projection"][5] = 2
    data["instances"][0]["transform"][12:15] = [0, 0, -2]
    mesh = data["meshes"][0]
    mesh["positions"] = blob(struct.pack("<12f", -1, -1, 0, 1, -1, 0, 1, 1, 0, -1, 1, 0))
    # Shift the first pixel center onto texel zero. Subsequent pixels land
    # at quarter-texel intervals, including repeat across both boundaries.
    lo, hi = 3 / 128, 1 + 3 / 128
    mesh["uvs"] = blob(struct.pack("<8f", lo, hi, hi, hi, hi, lo, lo, lo))
    pixels = [(i, 255 - i, (73 * i + 19) % 256, 255) for i in range(256)]
    rgba = blob(b"".join(bytes(pixel) for pixel in pixels))
    data["materials"][0]["texture"] = dict(width=16, height=16, rgba=rgba)
    (scene / "scene.json").write_text(json.dumps(data, sort_keys=True, separators=(",", ":")))
    return pixels


def check_srgb(film, pixels):
    def decode(byte):
        s = byte / 255
        linear = s / 12.92 if s <= 0.04045 else ((s + 0.055) / 1.055) ** 2.4
        return round(linear * 4095) / 4095

    if len(film) != 64 * 64 * 16:
        raise RuntimeError("Incomplete albedo ramp")
    texels = [tuple(map(decode, pixel)) for pixel in pixels]
    for index, rgba in enumerate(struct.iter_unpack("<4f", film)):
        y, x = divmod(index, 64)
        i, u = divmod(x, 4)
        j, v = divmod(y, 4)
        # Quantization must precede filtering. Integer weights sum to 16.
        for channel, actual in enumerate(rgba):
            expected = sum(texels[((j + dy) % 16) * 16 + (i + dx) % 16][channel] * wx * wy
                           for dy, wy in enumerate((4 - v, v))
                           for dx, wx in enumerate((4 - u, u))) / 16
            # Allow ray/UV roundoff well below one 12-bit step (1/4095).
            if not math.isclose(actual, expected, rel_tol=0, abs_tol=1e-5):
                raise RuntimeError(f"Albedo ({x},{y}) channel {channel}: {actual} != {expected}")


with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    scene = root / "fixture"
    shutil.copytree(chart, scene)
    source = scene / "scene.json"
    reference = replay("base")
    replay("missing", 1, CUDA_VISIBLE_DEVICES="")
    replay("orphan", 1, MACPOLY_WORKER_PID="0")
    data = json.loads(source.read_bytes())
    # Translating the entire chart must preserve sub-unit offsets in the two
    # card transforms and the point light, even beyond Float32 unit precision.
    for i, delta in enumerate([100000000, -100000000, 100000000]):
        data["camera"]["view"][12 + i] -= delta
        for instance in data["instances"]:
            instance["transform"][12 + i] += delta
        for light in data["lights"]:
            light["position"][i] += delta

    def save():
        source.write_text(json.dumps(data, sort_keys=True, separators=(",", ":")))

    save()
    if replay("translated", MACPOLY_WORKER_PID=str(os.getpid())) != reference:
        raise RuntimeError("Camera-relative chart changed after translation")
    data.update(width=768, height=512)
    save()
    replay("over-budget", 75, MACPOLY_CUDA_BUDGET_MIB="1")
    if len(replay("restored")) != 768 * 512 * 16:
        raise RuntimeError("Expected a complete film after restoring capacity")
    print("PASS: translated chart, missing device, orphan prevention, allocation limit and recovery")
    pixels = srgb_ramp(scene)
    check_srgb(replay("ramp", mode="albedo"), pixels)
    print("PASS: 256 sRGB levels, 12-bit linear texels, bilinear filtering and repeat")

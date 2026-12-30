"""Explicit hardware regressions. Usage: python3 Workers/Portable/test_gpu.py <binary>"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

binary = Path(sys.argv[1]).resolve(strict=True)
chart = Path(__file__).resolve().parents[2] / "Fixtures/Distributed/Chart"


def replay(name, code=0, **settings):
    out = root / (name + ".rgba")
    run = subprocess.run([binary, "distributed", "replay", scene, out],
                         env=dict(os.environ, **settings), timeout=60, capture_output=True, text=True)
    if run.returncode != code or out.exists() != (code == 0):
        raise RuntimeError(f"{name} exited {run.returncode} instead of {code}: {run.stderr}")
    return out.read_bytes() if code == 0 else None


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

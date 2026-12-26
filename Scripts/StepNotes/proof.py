"""Exercise a measured gap through the actual MCP server. Requires only Python 3.10+.

python3 Scripts/StepNotes/proof.py --before /path/to/baseline --after /path/to/macpoly --output /tmp/check
"""
import argparse
import json
from pathlib import Path
import statistics
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "examples"))
import core


def bench(binary, rounds):
    core.BINARY = str(binary.resolve())
    scene = core.Scene("Clearance")
    scene.tool("scene_new", template="empty")
    scene.tool("object_add_primitive", kind="cube", name="Stand", size=[0.4, 1, 0.4], translation=[0, 0.5, 0])
    scene.tool("object_add_primitive", kind="cube", name="Shelf", size=[2, 0.2, 1], translation=[0, 1.1, 0])
    for i in range(100):
        scene.tool("object_transform", object="Shelf", translation=[0, 1.2 if i % 2 == 0 else 1.1, 0])
    times = []
    for _ in range(rounds + 1):
        start = time.monotonic()
        results = scene._run(scene.calls, 90)[-100:]
        times.append(1000 * (time.monotonic() - start))
    hits = [any(n["kind"] == "gap" for n in r.get("stepNotes", [])) for r in results]
    return dict(medianMS=round(statistics.median(times[1:]), 2), runsMS=[round(t, 2) for t in times[1:]],
                reported=sum(hits[::2]), falsePositives=sum(hits[1::2]))


def render(binary, out, spp):
    core.BINARY = str(binary.resolve())
    s = core.Scene("Orbit pedestal")
    s.tool("scene_new", template="empty")
    s.material("Floor", [0.023, 0.032, 0.049], 0.45)
    s.material("Wall", [0.015, 0.022, 0.041], 0.87)
    s.material("Brass", [0.65, 0.32, 0.09], 0.28, 0.82)
    s.material("Lagoon", [0.014, 0.18, 0.19], 0.3, 0.18)
    s.material("Coral", [0.85, 0.075, 0.018], 0.28, 0.06)

    def box(name, size, height, material):
        s.tool("object_add_rounded_box", name=name, width=size[0], height=size[1], depth=size[2],
               bevelRadius=min(0.021, size[1]*0.21), segments=1 if name in ("Tabletop", "Capital") else 3,
               translation=[0, height, 0], material=material)

    s.tool("object_add_primitive", kind="cube", name="Studio", size=[50, 0.05, 50],
           translation=[0, -0.025, 0], material="Floor")
    s.tool("object_add_primitive", kind="cube", name="Backdrop", size=[22, 10, 0.1],
           translation=[0, 5, -3], material="Wall")
    box("Foot", [1.02, 0.065, 0.85], 0.0325, "Lagoon")
    box("Foot bevel", [0.96, 0.025, 0.79], 0.0775, "Brass")
    box("Stand", [0.42, 0.82, 0.42], 0.50, "Lagoon")
    box("Capital", [0.58, 0.09, 0.58], 0.955, "Brass")
    box("Tabletop", [1.9, 0.14, 1.15], 1.19, "Lagoon")
    top = len(s.calls) - 1
    s.tool("object_add_primitive", kind="uvSphere", name="Sun", radius=0.29, segments=64, rings=32,
           translation=[0, 1.55, 0], material="Coral")
    s.tool("object_add_primitive", kind="torus", name="Orbit", majorRadius=0.435, minorRadius=0.032,
           segments=64, minorSegments=24, rotationDegrees=[90, 20, 0], translation=[0, 1.727, 0], material="Brass")
    for name in ("Sun", "Orbit"):
        s.tool("object_reparent", object=name, parent="Tabletop", preserveWorld=True)
    s.tool("object_add_camera", name="Portrait", position=[2.35, 1.58, 5], target=[0, 1.08, 0], focalLengthMM=68)
    for name, position, color, intensity in [
        ("Window", [-3, 5, 3], [1, 0.85, 0.66], 27),
        ("Rim", [2, 3, -2], [0.57, 0.77, 1], 25)
    ]:
        s.tool("object_add_light", kind="area", name=name, position=position, target=[0, 1, 0], color=color,
               width=2.7, height=1.8, intensity=intensity, castsShadows=True)
    for suffix in ("Before", "After"):
        if suffix == "After":
            s.tool("object_transform", object="Tabletop", relative=True, translation=[0, -0.12, 0])
        s.tool("render_frame", engine="pathtracer", width=1200, height=1400, spp=spp, bounces=4,
               denoise=True, outputPath=str((out / f"Pedestal{suffix}.png").resolve()), includeBase64Image=False)
    replies = s._run(s.calls, 540, "draft")
    return dict(before=replies[top].get("stepNotes", []), after=replies[-2].get("stepNotes", []))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--before", type=Path)
    parser.add_argument("--after", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--spp", type=int, default=96)
    args = parser.parse_args()
    args.output.mkdir(exist_ok=True, parents=True)
    report = {}
    if args.before:
        report["before"] = bench(args.before, args.rounds)
    report["after"] = bench(args.after, args.rounds)
    print(report, flush=True)
    if args.spp:
        report["example"] = render(args.after, args.output, args.spp)
    (args.output / "StepNotes.json").write_text(json.dumps(report, indent=2) + "\n")
    if args.spp and (not any(n["kind"] == "gap" and "[0, -0.12, 0]" in n["advice"]
                             for n in report["example"]["before"]) or report["example"]["after"]):
        raise SystemExit("Expected one measured 12 cm gap and a clean repair")
    if report["after"]["reported"] != 50 or report["after"]["falsePositives"]:
        raise SystemExit("Expected 50 gaps and no warnings after repair")

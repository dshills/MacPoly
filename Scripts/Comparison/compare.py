"""Compare Release PolyGeometry with local Blender and check two animated GLBs."""
import csv
import json
import os
from pathlib import Path
from statistics import median
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = ROOT / "Scripts/Comparison"
RELEASE = ROOT / ".build/DerivedData/Build/Products/Release"
CLI = RELEASE / "macpoly"
BLENDER = os.getenv("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender")
EXAMPLE = ROOT / "Examples/Windmill.macpoly"


def mcp(file, calls):
    requests = [("initialize", dict(protocolVersion="2025-03-26", capabilities={},
                                    clientInfo=dict(name="Comparison", version="1")))]
    requests.extend(("tools/call", dict(name=op, arguments=args)) for op, args in calls)
    frames = "".join(json.dumps(dict(jsonrpc="2.0", id=i, method=m, params=p)) + "\n"
                     for i, (m, p) in enumerate(requests, 1))
    proc = subprocess.run([CLI, "mcp", "--file", file], input=frames,
                          capture_output=True, text=True, check=True)
    replies = {item["id"]: item for item in map(json.loads, proc.stdout.splitlines())}
    for i in range(2, len(requests) + 1):
        result = replies[i]["result"]
        if result["isError"]:
            raise RuntimeError(result)
        yield json.loads(result["content"][0]["text"])


def exchange(out):
    orbit = out / "Orbit.macpoly"
    list(mcp(EXAMPLE, [
        ("constraint_add", dict(object="Tower", kind="orbitAround", radius=3,
                                speedDegreesPerSecond=90)),
        ("scene_save", dict(path=str(orbit), saveCopy=True)),
    ]))
    poses = mcp(orbit, [("pose_evaluate", dict(clip="Turn", frame=f, object="Tower"))
                        for f in (0, 24)])
    report = {"orbit_m": {p["frame"]: dict(position=p["worldPosition"],
                                            boundsCenter=p["worldBounds"]["center"])
                          for p in poses}}
    for package in (EXAMPLE, orbit):
        output = out / (package.stem + ".glb")
        raw = subprocess.check_output([CLI, "export", package, "--format", "glb",
                                       "--allow-loss", "lighting", "--output", output, "--json"])
        result = json.loads(raw)
        report[package.stem] = dict(sha256=result["outputs"][0]["sha256"],
                                    warnings=[w["code"] for w in result["warnings"]])
    report["identical_glbs"] = (out / "Windmill.glb").read_bytes() == (out / "Orbit.glb").read_bytes()
    return report


def summarize(out):
    def read(name):
        with (out / name).open() as file:
            return list(csv.reader(file))
    mac, blender = read("macpoly.csv"), read("blender.csv")
    if len(mac) != 54 or len(blender) != 54:
        raise ValueError("Incomplete timing run")
    cases = {}
    for a, b in zip(mac, blender):
        if a[:3] != b[:3] or list(map(float, a[4:])) != list(map(float, b[4:])):
            raise ValueError(f"Mesh counts or bounds disagree: {a} {b}")
        key = f"{a[0]} {a[1]}"
        case = cases.setdefault(key, dict(vertices=int(a[4]), faces=int(a[5]),
                                          macpoly_ms=[], blender_ms=[]))
        case["macpoly_ms"].append(float(a[3]))
        case["blender_ms"].append(float(b[3]))
    for name, case in cases.items():
        samples = (out / (name.replace(" ", "") + ".validation")).read_text()
        case["warm_validation_ms"] = list(map(float, samples.splitlines()))
        m, b = median(case["macpoly_ms"]), median(case["blender_ms"])
        print(f"{name:15} MacPoly {m:8.3f} ms  Blender {b:7.3f} ms  ratio {m/b:6.1f}"
              f"  revalidation {median(case['warm_validation_ms']):7.3f} ms")
    return cases


def main():
    os.chdir(ROOT)
    out = Path(tempfile.mkdtemp(dir=ROOT / ".build", prefix="comparison-"))
    print("Evidence directory", out, flush=True)
    subprocess.run(["clang++", "-O3", "-std=c++20", "-I", "Sources/PolyGeometry/include",
                    SCRIPTS / "modifiers.cpp", RELEASE / "libPolyGeometry.a",
                    "-o", out / "modifiers"], check=True)
    result = {"commit": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
              "exchange": exchange(out)}
    with (out / "macpoly.csv").open("w") as file:
        subprocess.run([out / "modifiers", out], stdout=file, check=True)
    subprocess.run([BLENDER, "-b", "--factory-startup", "--python-exit-code", "1",
                    "--python", SCRIPTS / "blender.py", "--", out], check=True)
    result["blender"] = json.loads((out / "blender.json").read_text())
    result["modifiers"] = summarize(out)
    (out / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    print("Constraint and baseline exports identical:", result["exchange"]["identical_glbs"])
    for key in ("fresh", "bundled"):
        print(key, "max Tip error (mm)", max(result["blender"][key]["tip_error_mm"].values()))


if __name__ == "__main__":
    main()

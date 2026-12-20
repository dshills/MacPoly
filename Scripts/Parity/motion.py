"""End-to-end Q03/Q04 Windmill check against a built MacPoly CLI and independent readers."""
import argparse
import json
import math
from pathlib import Path
import random
import shutil
import subprocess

import consumers
from consumer_path import make_follow_path
from fixtures import ROOT, digest, packages, recipes, write_json

CASES = (*consumers.CASES, "FollowPath")
NAMES = ("Tower", "Tip", "Rotor")
PROFILE = consumers.PROFILE
FORMATS = ("glb", "usdz")


def mcp(cli, package, calls, expect_error=False):
    """Each invocation loads the package in a fresh process. Calls share one session."""
    requests = [("initialize", {"protocolVersion": "2025-03-26", "capabilities": {},
                               "clientInfo": {"name": "Windmill", "version": "1"}})]
    requests.extend(("tools/call", {"name": op, "arguments": args}) for op, args in calls)
    data = "".join(json.dumps({"jsonrpc": "2.0", "id": i, "method": op, "params": params}) + "\n"
                   for i, (op, params) in enumerate(requests, 1))
    proc = subprocess.run([cli, "mcp", "--file", package], input=data, check=True, timeout=180,
                          capture_output=True, text=True)
    replies = {r["id"]: r["result"] for r in map(json.loads, proc.stdout.splitlines())}
    results = []
    for i in range(2, len(requests)+1):
        if replies[i]["isError"] and not expect_error:
            raise ValueError(replies[i])
        if expect_error:
            results.append(replies[i])
        else:
            results.append(json.loads(replies[i]["content"][0]["text"]))
    return results


def scene_objects(path):
    return {o["name"]: o for o in json.loads((path / "scene.json").read_text())["objects"]}


def generate_and_relocate(cli, out):
    generated, saved, relocated = (out / key for key in ("generated", "saved", "relocated"))
    generated.mkdir()
    saved.mkdir()
    packages(generated, recipes()["cases"])
    make_follow_path(generated)
    for name in CASES:
        source = generated / f"{name}.macpoly"
        destination = saved / source.name
        mcp(cli, source, [("scene_save", {"path": str(destination), "saveCopy": True})])
    saved.rename(relocated)
    for name in CASES:
        original = scene_objects(generated / f"{name}.macpoly")["Tower"].get("constraints", [])
        reopened = scene_objects(relocated / f"{name}.macpoly")["Tower"].get("constraints", [])
        for c in original + reopened:
            c["id"] = c["id"].lower()
        if reopened != original:
            raise ValueError(f"Native {name} constraints changed on save")
    return relocated


def check_poses(cli, package, out):
    """Check raw authoring state separately from evaluated poses and mesh bounds."""
    seq = list(range(PROFILE["lastFrame"]+1))
    shuffled = seq.copy()
    random.Random(recipes()["seed"]).shuffle(shuffled)
    requests = [(frame, name) for frame in seq + shuffled for name in NAMES]
    rows = mcp(cli, package, [("pose_evaluate", {"clip": PROFILE["clip"], "frame": f, "object": n})
                              for f, n in requests])
    write_json(out / f"{package.stem}-poses.json", rows)
    worst = {}
    raw_missing = False
    for (frame, name), row in zip(requests, rows):
        if row["name"] != name or row["frame"] != frame:
            raise ValueError("Mismatched MCP reply")
        pose = consumers.expected_motion(package.stem, frame)
        target = [0, 3, 1.25] if name == "Rotor" else pose[name]
        angle = 0 if name == "Tower" else frame * math.pi / 24
        x, y = math.cos(angle), math.sin(angle)
        basis = [x, y, 0, 0, -y, x, 0, 0, 0, 0, 1, 0]
        mat = row["worldMatrixColumnMajor"]
        if len(mat) != 16 or mat[15] != 1:
            raise ValueError("Invalid MCP affine transform")
        errors = {"positionMM": math.dist(row["worldPosition"], target)*1000,
                  "matrixPositionMM": math.dist(mat[12:15], target)*1000,
                  "basis": max(abs(a-b) for a, b in zip(mat, basis))}
        if name == "Tower":
            bounds = row["worldBounds"]
            if not bounds["valid"]:
                raise ValueError("Missing Tower mesh bounds")
            errors["boundsMM"] = math.dist(bounds["center"], target)*1000
            if "rawWorldPosition" in row and "rawWorldMatrixColumnMajor" in row:
                errors["rawMM"] = math.dist(row["rawWorldPosition"], [0, 2, 0])*1000
                errors["rawMatrix"] = math.dist(row["rawWorldMatrixColumnMajor"], basis+[0, 2, 0, 1])
            else:
                raw_missing = True
        for key, err in errors.items():
            if not math.isfinite(err):
                raise ValueError("Invalid MCP numeric value")
            if key not in worst or worst[key]["error"] < err:
                worst[key] = {"error": err, "frame": frame, "object": name}
    passed = not raw_missing and all(
        v["error"] <= (PROFILE["positionToleranceMeters"]*1000 if k.endswith("MM") else 0.0001)
        for k, v in worst.items())
    return {"status": "pass" if passed else "fail", "samples": len(rows),
            "missingRawPosition": raw_missing, "worst": worst}


def check_cli(cli, package, out):
    frames = [24, 0, 12, 48, 3, 36, 24]
    samples = []
    for frame in frames:
        proc = subprocess.run([cli, "inspect", package, "--clip", PROFILE["clip"],
                               "--frame", str(frame), "--json"], timeout=30, capture_output=True,
                              check=True, text=True)
        pose = json.loads(proc.stdout)["result"]["pose"]
        if pose["frame"] != frame or pose["tick"] != frame * 27720000 // 24:
            raise ValueError("CLI frame mismatch")
        tower, = [row for row in pose["objects"] if row["name"] == "Tower"]
        target = consumers.expected_motion(package.stem, frame)["Tower"]
        bounds = tower["bounds"]
        center = [(a + b) / 2 for a, b in zip(bounds["min"], bounds["max"])]
        if not bounds["valid"] or any(math.dist(value, target) > PROFILE["positionToleranceMeters"]
                                     for value in (tower["worldPosition"], tower["worldMatrixColumnMajor"][12:15], center)):
            raise ValueError(f"CLI pose mismatch for {package.name} at {frame}")
        samples.append(pose)
    write_json(out / f"{package.stem}-cli.json", samples)
    return {"status": "pass", "samples": len(samples)}


def export(cli, package, target, frozen=False, deny=None):
    fmt = target.suffix[1:]
    args = [cli, "export", package, "--format", fmt, "--output", target,
            "--clip", PROFILE["clip"], "--json"]
    if fmt == "glb":
        args.extend(["--allow-loss", "lighting"])
    if frozen:
        args.extend(["--current-pose", str(consumers.POSE_FRAME)])
        if not deny:
            args.extend(["--allow-loss", "animation"])
    if deny:
        marker = b"preserve this existing destination"
        with target.open("xb") as file:
            file.write(marker)
        args.append("--overwrite")
    proc = subprocess.run(args, capture_output=True, text=True, timeout=180)
    report = json.loads(proc.stdout)
    write_json(target.with_name(f"{target.stem}-{fmt}.json"), report)
    if proc.returncode != report["exitCode"]:
        raise ValueError("CLI exit status disagrees with JSON")
    if deny:
        protected = target.read_bytes() == marker
        errors = report["errors"]
        expected = {"loss": ("loss.animation",), "cycle": ("cycle", "tower", "rotor"),
                    "exhaustion": ("sampling limit",)}[deny]
        codes = (4,) if deny == "loss" else (3, 4)
        rejected = (proc.returncode in codes and report["status"] == "error" and not report["outputs"]
                    and all(word in json.dumps(errors).lower() for word in expected))
        return {"status": "pass" if protected and rejected else "fail", "preserved": protected,
                "codes": [e["code"] for e in errors]}
    if proc.returncode or report["errors"] or report["status"] != "ok":
        raise ValueError(f"Failed to export {target.name}: {report['errors']}")
    record, = report["outputs"]
    if record["sha256"] != digest(target) or record["bytes"] != target.stat().st_size:
        raise ValueError(f"CLI reported incorrect bytes for {target.name}")


def denial_fixture(package, target, cycle):
    """Inject a dependency loop or motion faster than the authorized sampling budget."""
    shutil.copytree(package, target)
    scene_path = target / "scene.json"
    scene = json.loads(scene_path.read_text())
    objects = {o["name"]: o for o in scene["objects"]}
    if cycle:
        for index, (source, other) in enumerate((("Tower", "Rotor"), ("Rotor", "Tower"))):
            objects[source]["constraints"] = [{
                "id": f"c436d9c2-9195-5fcf-9185-e186888e1f6{index}", "kind": "copyLocation",
                "targetObjectID": objects[other]["id"], "name": "Cycle", "enabled": True, "influence": 1,
            }]
    else:
        # More than 1/8 turn per interval even after 12 subdivisions of a 24 fps frame.
        objects["Tower"]["constraints"][0]["speedDegreesPerSecond"] = 10_000_000
    write_json(scene_path, scene)
    manifest = json.loads((target / "manifest.json").read_text())
    manifest["documentUUID"] = f"190b6d65-ebe3-5c7b-88cc-75633e50654{int(cycle)}"
    record, = [r for r in manifest["inventory"] if r["path"] == "scene.json"]
    record.update(bytes=scene_path.stat().st_size, sha256=digest(scene_path))
    write_json(target / "manifest.json", manifest)
    return target


def run(args):
    out, cli = args.output.resolve(), args.cli.resolve()
    out.mkdir(exist_ok=True, parents=True)
    if any(out.iterdir()):
        raise ValueError("Use a fresh output directory")
    identity = digest(cli)
    relocated = generate_and_relocate(cli, out)
    exports = out / "exports"
    denied = out / "denied"
    exports.mkdir()
    denied.mkdir()
    checks = {}
    for case in CASES:
        package = relocated / f"{case}.macpoly"
        before = {p: digest(p) for p in package.rglob("*") if p.is_file()}
        for fmt in FORMATS:
            export(cli, package, exports / f"{case}.{fmt}")
            export(cli, package, exports / f"{case}-pose.{fmt}", frozen=True)
        checks[case] = check_poses(cli, package, out)
        checks[f"cli-{case}"] = check_cli(cli, package, out)
        if before != {p: digest(p) for p in package.rglob("*") if p.is_file()}:
            raise ValueError(f"Export or MCP modified {package.name}")
    orbit = relocated / "Orbit.macpoly"
    cycle = denial_fixture(relocated / "Windmill.macpoly", denied / "Dependencies.macpoly", cycle=True)
    fast = denial_fixture(orbit, denied / "Fast.macpoly", cycle=False)
    reply, = mcp(cli, cycle, [("pose_evaluate", {"clip": "Turn", "frame": 12, "object": "Tower"})],
                 expect_error=True)
    write_json(denied / "cycle-mcp.json", reply)
    text = json.dumps(reply).lower()
    blocked = (reply["isError"] and all(w in text for w in ("cycle", "tower", "rotor"))
               and "worldposition" not in text)
    checks["cycle-mcp"] = {"status": "pass" if blocked else "fail"}
    for fmt in FORMATS:
        for reason, source in (("cycle", cycle), ("exhaustion", fast), ("loss", orbit)):
            checks[f"{reason}-{fmt}"] = export(cli, source, denied / f"{reason}.{fmt}",
                                             frozen=reason == "loss", deny=reason)
    imports = consumers.run(exports, out / "imports", args.blender, args.godot, args.validator.resolve(),
                            include_path=True, include_pose=True)
    failures = [key for key, row in checks.items() if row["status"] != "pass"]
    passed = not failures and imports["explicitProfile"] == "pass"
    if digest(cli) != identity:
        raise ValueError("CLI changed during evidence collection")
    verdict = {"native": checks, "nativeFailures": failures, "consumerFailures": imports["failures"],
               "cliSHA256": identity, "explicitProfile": "pass" if passed else "fail",
               "defaultConsumerGap": imports["defaultConsumerGap"]}
    (out / "summary.json").write_text(json.dumps(verdict, indent=2, allow_nan=False) + "\n")
    print("Explicit profile", verdict["explicitProfile"], "Failures", failures + imports["failures"])
    return consumers.accepted(verdict, args.require_default)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    consumers.reader_arguments(parser)
    parser.add_argument("--cli", type=Path, default=ROOT / ".build/DerivedData/Build/Products/Release/macpoly")
    raise SystemExit(int(not run(parser.parse_args())))

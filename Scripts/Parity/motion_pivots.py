"""Run the existing Q03/Q04 checks, then recheck an opt-in GLB copy in the same readers."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess

import consumers
import motion
from fixtures import ROOT, digest, write_json


def compare(args):
    root, cli = args.output.resolve(), args.cli.resolve()
    root.mkdir(parents=True, exist_ok=False)
    baseline = root / "ordinary"
    ordinary = argparse.Namespace(**vars(args))
    ordinary.output = baseline
    ordinary.require_default = False  # record the standard export's actual default-import result separately
    if not motion.run(ordinary):
        raise ValueError("The ordinary export failed its original explicit profile")
    source = baseline / "relocated"
    exports = root / "exports"
    exports.mkdir()

    def contents():
        return {p: digest(p) for p in source.rglob("*") if p.is_file()}

    before = contents()
    sentinel = root / "protected.glb"
    sentinel.write_bytes(b"preserve existing destination")
    for case, more in (("Windmill", ["--format", "glb"]), ("Orbit", ["--format", "usdz"]),
                       ("Orbit", ["--format", "glb", "--current-pose", "12"])):
        cmd = [cli, "export", source / (case + ".macpoly"), "--motion-pivots", "--overwrite",
               "--allow-loss", "lighting", "--json", "--output", sentinel, *more]
        attempt = subprocess.run(cmd, capture_output=True, timeout=180)
        refusal = json.loads(attempt.stdout)
        if (attempt.returncode == 0 or refusal["outputs"] or "pivot" not in str(refusal["errors"]).lower()
                or sentinel.read_bytes() != b"preserve existing destination"):
            raise ValueError("Ineligible pivot request did not protect the destination")
        write_json(root / ("denied-" + case + "-" + more[-1] + ".json"), refusal)
    for path in (baseline / "exports").iterdir():
        if path.suffix == ".usdz" or path.name in {"Windmill.glb", "Windmill-pose.glb", "Orbit-pose.glb", "FollowPath-pose.glb"}:
            shutil.copyfile(path, exports / path.name)
    for case in ("Orbit", "FollowPath"):
        package = source / (case + ".macpoly")
        target = exports / (case + ".glb")
        command = [cli, "export", package, "--format", "glb", "--output", target, "--allow-loss",
                   "lighting", "--clip", "Turn", "--motion-pivots", "--json"]
        proc = subprocess.run(command, check=True, capture_output=True, timeout=180)
        result = json.loads(proc.stdout)
        write_json(exports / (case + "-glb.json"), result)
        if digest(target) != result["outputs"][0]["sha256"] or "Added rigid parent" not in str(result["result"]["informationalConversions"]):
            raise ValueError("Missing pivot disclosure or GLB output mismatch")
        tower = motion.scene_objects(package)["Tower"]
        mapping = [dict(objectID=tower["id"].lower(), originalPath=["Tower"],
                        exportedPath=["Tower_MotionPivot", "Tower"])]
        if result["result"].get("motionPathChanges") != mapping:
            raise ValueError("Missing or incorrect root path mapping")
        rpc_target = root / (case + "-mcp.glb")
        rpc, = motion.mcp(cli, package, [("export_glb", dict(outputPath=str(rpc_target),
                          allowLoss=["lighting"], motionPivots=True, overwrite=False))])
        if rpc.get("motionPathChanges") != mapping or digest(target) != digest(rpc_target):
            raise ValueError("CLI and MCP motion exports differ")
        if consumers.schedule(target) != consumers.schedule(baseline / "exports" / target.name):
            raise ValueError("Export changed sampling schedule")
        replay = root / (case + "-replay.glb")
        motion.export(cli, package, replay)
        if digest(replay) != digest(baseline / "exports" / target.name):
            raise ValueError("Ordinary export changed during pivot check")

    candidate = consumers.run(exports, root / "imports", args.blender, args.godot, args.validator.resolve(),
                              include_path=True, include_pose=True)
    original = json.loads((baseline / "summary.json").read_text())
    if contents() != before or digest(cli) != original["cliSHA256"]:
        raise ValueError("CLI or input changed")
    report = dict(cliSHA256=original["cliSHA256"], ordinaryFailures=original["consumerFailures"],
                  motionPivotFailures=candidate["failures"], defaultConsumerGap=original["defaultConsumerGap"])
    write_json(root / "summary.json", report)
    print(json.dumps(report, sort_keys=True))
    return (consumers.accepted(candidate, require_default=True)
            and not (args.require_default and report["defaultConsumerGap"]))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    consumers.reader_arguments(parser)
    parser.add_argument("--cli", type=Path, default=ROOT / ".build/DerivedData/Build/Products/Release/macpoly")
    raise SystemExit(int(not compare(parser.parse_args())))

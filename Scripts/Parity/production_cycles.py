"""Measure paired Solstice renders to a fixed quality target. Run with Blender's Python."""
import argparse
from contextlib import ExitStack
import json
import math
from pathlib import Path
import shutil
from statistics import median
import subprocess
import sys
import time

import artist_render
import production_frames
import studio_report
from verify import PINNED, REFERENCES, file_hash, require

HERE = Path(__file__).resolve().parent
DRIVER = HERE / "studio_reference.py"
COMPARE = HERE / "studio_compare.py"
STUDIO_SHA = "403af5577bcde779816ef8a1420bba642e710bbce4ff71c1162adad56e63df4e"
LEVELS = (256, 512, 1024, 2048, 4096)
TRIALS = {"macpoly": (0, 8192), "cycles": (9041, 9042)}

# Execute after the unmodified reference driver. Capture factory settings
# (particularly the indirect clamp) that its own timing receipt omits.
CYCLES_SETTINGS = """
import bpy, json
from pathlib import Path
scene = bpy.context.scene
c = scene.cycles
prefs = bpy.context.preferences.addons["cycles"].preferences
settings = dict(engine=scene.render.engine, device=c.device,
                devices=[[d.type, d.name] for d in prefs.devices if d.use],
                samples=c.samples, seed=c.seed, adaptive=c.use_adaptive_sampling,
                denoise=c.use_denoising, clampIndirect=c.sample_clamp_indirect,
                bounces=[c.max_bounces, c.diffuse_bounces, c.glossy_bounces, c.transmission_bounces])
Path(scene.render.filepath).with_suffix(".settings.json").write_text(json.dumps(settings))
"""


def save(path, value):
    temp = path.with_suffix(".tmp")
    temp.write_text(json.dumps(value, allow_nan=False, indent=2) + "\n")
    temp.replace(path)


def duration(value):
    require(type(value) in (float, int) and math.isfinite(value) and value > 0, "Invalid duration")
    return value


def mac_timing(receipt, image, spp, start, document):
    result = receipt["result"]
    require(receipt["command"] == "render" and receipt["exitCode"] == 0 and
            receipt["documentHash"] == document and len(receipt["outputs"]) == 1 and
            receipt["outputs"][0]["kind"] == "exr" and result["indirectClamp"] == 10 and
            type(result["sampleStart"]) is int, "Wrong MacPoly studio, output or clamp")
    metrics = production_frames.validate(receipt, image, (800, 560), 128, False, start, spp)
    elapsed = metrics["elapsedMilliseconds"]
    encoding = duration(result["encodingMilliseconds"])
    output = duration(metrics["outputMilliseconds"])
    require(output <= min(encoding, elapsed) and metrics["tracingMilliseconds"] <= elapsed,
            "Inconsistent output duration")
    # The tile callback's EXR writes occur inside both CLI timers.
    return dict(elapsedSeconds=elapsed / 1000, encodingSeconds=encoding / 1000,
                outputSeconds=output / 1000, renderAndEncodeSeconds=(elapsed + encoding - output) / 1000)


def cycles_timing(receipt, settings, spp, seed, *, fixture="Solstice.json", triangles=24836, bounces=8):
    devices = receipt["device"]
    require(isinstance(devices, list) and devices and all(isinstance(d, str) and d for d in devices)
            and receipt["version"] == PINNED and receipt["fixture"] == fixture
            and receipt["engine"] == "cycles" and receipt["triangles"] == triangles
            and (receipt["width"], receipt["height"], receipt["samples"], receipt["seed"])
            == (800, 560, spp, seed), "Wrong Cycles studio, version or sample schedule")
    require(settings == dict(engine="CYCLES", device="GPU", devices=[["METAL", d] for d in devices],
                             samples=spp, seed=seed, adaptive=False, denoise=False,
                             clampIndirect=10, bounces=[bounces]*4), "Unexpected Cycles settings")
    return dict(seconds=duration(receipt["seconds"]))


def command(engine, spp, trial, image, cli, blender):
    if engine == "macpoly":
        return [cli, "render-tiles", artist_render.STUDIO, "--engine", "metal",
                "--width", "800", "--height", "560", "--tile-size", "128", "--spp", str(spp),
                "--sample-start", str(trial), "--bounces", "8", "--clamp-indirect", "10",
                "--no-denoise", "--output", image, "--json"]
    return [blender, "-b", "--factory-startup", "--disable-autoexec", "--python-exit-code", "1",
            "--python", DRIVER, "--python-expr", CYCLES_SETTINGS, "--",
            image.parent, "cycles", str(spp), str(trial)]


def measure(engine, spp, trial, output, cli, blender, reference, identities, document):
    image = output / f"{engine}-{spp}-{trial}.exr"
    receipt_path = image.with_suffix(".json")
    args = command(engine, spp, trial, image, cli, blender)
    print(f"Starting {image.stem}", flush=True)
    for path in (image, receipt_path, image.with_suffix(".settings.json"), image.with_suffix(".png")):
        require(not path.exists(), f"Output already exists at {path}")
    with ExitStack() as stack:
        log = stack.enter_context(image.with_suffix(".log").open("xb"))
        stdout = stack.enter_context(receipt_path.open("xb")) if engine == "macpoly" else log
        before = time.perf_counter()
        subprocess.run(args, stdout=stdout, stderr=log, check=True)
        wall = duration(time.perf_counter() - before)
    require(image.stat().st_size > 0, "Empty render")
    receipt = json.loads(receipt_path.read_bytes())
    row = dict(image=image.name, sha256=file_hash(image), receiptSHA256=file_hash(receipt_path),
               command=list(map(str, args)), wallSeconds=wall)
    if engine == "macpoly":
        row.update(sampleStart=trial, timing=mac_timing(receipt, image, spp, trial, document))
        engine_seconds = row["timing"]["renderAndEncodeSeconds"]
    else:
        settings = json.loads(image.with_suffix(".settings.json").read_bytes())
        require(image.with_suffix(".png").stat().st_size > 0, "Missing Cycles preview")
        row.update(seed=trial, settings=settings, timing=cycles_timing(receipt, settings, spp, trial))
        engine_seconds = row["timing"]["seconds"]
    require(engine_seconds <= wall, "Renderer duration exceeds its process wall time")
    # Preserve the process timing even if scoring is interrupted.
    save(image.with_suffix(".candidate.json"), row)
    metrics = json.loads(subprocess.check_output([sys.executable, "-B", COMPARE, reference, image]))
    require(metrics["candidate"] == image.name and metrics["reference"] == reference.name,
            "Comparator used a different image")
    require(file_hash(image) == row["sha256"] and file_hash(receipt_path) == row["receiptSHA256"],
            "Candidate changed during comparison")
    for path, expected in identities.items():
        require(file_hash(path) == expected, f"Input changed during benchmark at {path}")
    row["metrics"] = metrics
    return row


def benchmark(report, path, candidate):
    report.update(complete=False, passed=False, engines={name: dict(firstPassingSPP=None, levels=[])
                                                        for name in TRIALS})
    save(path, report)
    for spp in LEVELS:
        for engine, trials in TRIALS.items():
            record = report["engines"][engine]
            if record["firstPassingSPP"] is not None:
                continue
            level = dict(spp=spp, passed=False, trials=[])
            record["levels"].append(level)
            save(path, report)
            for trial in trials:
                row = candidate(engine, spp, trial)
                row["checks"] = artist_render.checks(row["metrics"])
                require(row["checks"], "Missing quality checks")
                row["passed"] = all(row["checks"].values())
                level["trials"].append(row)
                save(path, report)
                print(engine, spp, trial, f'wall {row["wallSeconds"]:.3f}s', row["timing"],
                      row["checks"], flush=True)
            rows = level["trials"]
            require(rows[0]["sha256"] != rows[1]["sha256"], "Identical independent trials")
            level["passed"] = all(r["passed"] for r in rows)
            level["medianWallSeconds"] = median(r["wallSeconds"] for r in rows)
            level["medianTiming"] = {key: median(r["timing"][key] for r in rows)
                                     for key in rows[0]["timing"]}
            if level["passed"]:
                record["firstPassingSPP"] = spp
            save(path, report)
            print(engine, spp, "passed" if level["passed"] else "failed",
                  f'median wall {level["medianWallSeconds"]:.3f}s', flush=True)
        if all(e["firstPassingSPP"] for e in report["engines"].values()):
            report["passed"] = True
            break
    report["complete"] = True
    save(path, report)
    return report["passed"]


def run(folder, output, cli, blender):
    require(not output.exists(), "Choose a new output folder")
    fixture = folder / "Solstice.json"
    require(file_hash(fixture) == STUDIO_SHA, "Expected the current Solstice fixture")
    require(file_hash(blender) == REFERENCES[PINNED][1], "Expected pinned Blender")
    binary = file_hash(cli)
    # The calibration archive predates the current fixture and driver. Use
    # only its MacPoly document identity, never its old reference images.
    calibration = artist_render.STUDIO.with_name("Calibrated.json")
    document = json.loads(calibration.read_bytes())["documentHash"]
    valid = json.loads(subprocess.check_output([cli, "validate", artist_render.STUDIO, "--json"]))
    require(valid["status"] == "ok" and valid["documentHash"] == document and
            valid["result"]["valid"] is True, "Wrong MacPoly studio document")
    reference, identity = studio_report.verify_reference(folder, 32)
    require(identity["inputs"]["studio"] == STUDIO_SHA and
            identity["inputs"]["blender"] == REFERENCES[PINNED][1] and
            identity["inputs"]["driver"] == file_hash(DRIVER), "Mismatched reference inputs")
    output.mkdir(parents=True, exist_ok=False)
    local = output / "Solstice.json"
    shutil.copyfile(fixture, local)
    identities = {local: STUDIO_SHA, cli: binary, blender: REFERENCES[PINNED][1],
                  DRIVER: identity["inputs"]["driver"], COMPARE: file_hash(COMPARE),
                  reference: identity["images"][reference.name]}
    report = dict(schema=1, documentHash=document, cliSHA256=binary, reference=identity,
                  samplesPerPixel=LEVELS, macpolySampleStarts=TRIALS["macpoly"], cyclesSeeds=TRIALS["cycles"],
                  referenceSHA256=identities[reference], comparatorSHA256=identities[COMPARE],
                  scope="Solstice 800 × 560. First level where both trials pass all artist checks. "
                        "MacPoly sample counts are requested limits. Adaptive termination is possible "
                        "above 256 samples with calibrated lighting. Cycles uses fixed sample counts.",
                  timingScope="Fresh process wall time includes startup, scene loading and EXR output. "
                              "Blender wall time also includes its PNG preview. Cycles seconds cover "
                              "render and EXR write only. MacPoly elapsed and encoding overlap by "
                              "outputSeconds. Verification and comparison are outside candidate times.")
    audit_file = folder / "replay-audit.json"
    if audit_file.exists():
        audit = json.loads(audit_file.read_bytes())
        require(audit["images"] == identity["images"] and audit["inputs"] == identity["inputs"]
                and audit["correctedRelativeRMSE"] == identity["relativeRMSE"]
                and [d[d["selected"]]["image"] for d in audit["decisions"]] ==
                    [b["image"] for b in identity["batches"]], "Replay audit does not match reference")
        identities[audit_file] = file_hash(audit_file)
        report["replayAudit"] = dict(sha256=identities[audit_file],
                                     originalRelativeRMSE=audit["originalRelativeRMSE"],
                                     replayed=[d["seed"] for d in audit["decisions"] if d["selected"] != "original"])
    return benchmark(report, output / "report.json",
                     lambda *args: measure(*args, output, cli, blender, reference, identities, document))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--cli", type=Path, required=True, help="Release macpoly executable")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    sys.exit(0 if run(args.reference.resolve(), args.output.resolve(),
                      args.cli.resolve(), args.blender.resolve()) else 1)

#!/usr/bin/env python3
"""Time fresh local and three-worker deliveries of the synthetic ProofScene fixture."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import sys
import time


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def read(path):
    return json.loads(path.read_bytes())


def write(path, data):
    path.write_text(json.dumps(data, indent=2, sort_keys=True, allow_nan=False) + "\n")


def fixture(root, length, samples):
    # Keep disjoint contiguous ranges, and turn the original camera cut into
    # a shot boundary. All three workers receive the same number of frames.
    plan = read(root / "job.json")
    hold, slide = plan["shots"]
    cut, = slide.pop("cuts")
    require((plan["package"], plan["generation"], plan["engine"]) ==
            ("Source.macpoly", "Proof", "pathTracer") and
            (plan["width"], plan["height"], plan["tracing"]["maxBounces"]) == (640, 360, 4)
            and (hold["name"], hold["start"], hold["end"]) == ("Hold", 0, 23)
            and (slide["name"], slide["start"], slide["end"], cut["frame"]) == ("Slide", 24, 47, 36)
            and all(s["image"] == "png" and s["movie"] == "proRes422" for s in (hold, slide)),
            "Use the default 24-frame-per-shot ProofScene")
    hold["start"] = 24 - length
    slide["end"] = 23 + length
    plan["shots"].append(dict(slide, name="Side", start=36, end=35 + length, camera=cut["camera"]))
    plan["tracing"]["samplesPerPixel"] = samples
    return plan


def run(root, name, command):
    start = time.monotonic()
    samples = []
    if name == "run" and root.name == "pool":
        # Some external volumes only preserve whole-second mtimes. Sample
        # actual outstanding attempts instead of inferring times after the run.
        journal = root / ".Proof.distributed"
        with (root / "run.json").open("wb") as out, (root / "run.log").open("wb") as err:
            with subprocess.Popen(command, stdout=out, stderr=err) as child:
                while child.poll() is None:
                    names = {f.stem for f in journal.glob("*.attempt")}
                    names.difference_update(f.stem for f in journal.glob("*.receipt"))
                    if len(names) >= 3:
                        samples.append((time.monotonic() - start, sorted(names)))
                    time.sleep(0.05)
        elapsed = time.monotonic() - start
        write(root / "overlap.json", samples)
        require(child.returncode == 0, f"Delivery failed. See {root}/run.log")
        return elapsed, read(root / "run.json")
    process = subprocess.run(command, capture_output=True)
    elapsed = time.monotonic() - start
    (root / (name + ".log")).write_bytes(process.stderr)
    (root / (name + ".json")).write_bytes(process.stdout)
    require(process.returncode == 0, f"Delivery failed. See {root}/{name}.log and {name}.json")
    return elapsed, json.loads(process.stdout)


def overlap(root, workers, transfers):
    """Confirm at least one sample has a distinct lease on each worker."""
    owners = {}
    by_id = {t["attempt"]: t for t in transfers}
    journal = root / ".Proof.distributed"
    for path in journal.glob("*.receipt"):
        attempt = path.with_suffix(".attempt")
        receipt = read(path)
        lease = receipt["lease"]
        require(lease == read(attempt)["lease"] and lease["attempt"] == 1, "Retried or changed lease")
        worker = lease["workerID"]
        require(worker == lease["frame"]["pinnedWorker"] and worker in workers, "Unexpected worker")
        transfer = by_id.pop(lease["attemptID"])
        require(transfer["workerID"] == worker and transfer["scene"] == lease["frame"]["sceneDigest"]
                and transfer["sha256"] == receipt["sha256"], "Mismatched transfer receipt")
        owners[path.stem] = worker
    require(not by_id, "Incomplete lease history")
    samples = read(root / "overlap.json")
    require(samples and all({owners[name] for name in names} == workers for _, names in samples),
            "No three-way lease overlap")
    return len(samples)


def delivery(args, plan, peers, folder, mode):
    root = folder / mode
    root.mkdir()
    write(root / "job.json", plan)
    shutil.copytree(args.fixture / plan["package"], root / plan["package"])
    count = args.frames * 3
    timings = {}
    if mode == "pool":
        inputs = [root / "job.json", sys.executable, args.driver]
        review_time, review = run(root, "review", [args.cli, "distributed", "check", *inputs, *args.pairs])
        assignment = {s["name"]: peer["id"] for s, peer in zip(plan["shots"], peers)}
        require(review["assignment"] == assignment and review["frames"] == count and
                review["backends"] == {s["name"]: p["backend"] for s, p in zip(plan["shots"], peers)},
                "Unexpected assignment")
        wall, result = run(root, "run", [args.cli, "distributed", "run", *inputs, review["reviewID"], *args.pairs])
        timings.update(reviewSeconds=review_time, assignment=assignment)
        transfers = [json.loads(line) for line in (root / "run.log").read_bytes().splitlines()
                     if line.startswith(b"{")]
        returned = plan["width"] * plan["height"] * 16
        require(len(transfers) == count and len({r["attempt"] for r in transfers}) == count
                and all(r["returned"] == returned and r["transport"] == "rgb32f-opaque"
                        and r["wireBytes"] == returned * 3 // 4 for r in transfers),
                "Missing or unexpected film transfers")
        timings["threeWaySamples"] = overlap(root, set(assignment.values()), transfers)
        timings["workers"] = {}
        for worker in assignment.values():
            group = [r for r in transfers if r["workerID"] == worker]
            require(len(group) == args.frames, "Missing worker results")
            timings["workers"][worker] = {key: sum(r[key] for r in group) for key in
                                          ("prepareSeconds", "renderSeconds", "returnSeconds",
                                           "uploaded", "wireBytes", "returned")}
    else:
        wall, envelope = run(root, "run", [args.cli, "deliver", root / "job.json", "--json"])
        result = envelope["result"]
        # A graphics reset can be recovered without changing the exit code.
        timings["warnings"] = [w["code"] for w in envelope["warnings"]]
        if timings["warnings"]:
            print(folder.name, "local warnings", timings["warnings"], file=sys.stderr)
    require(result["frames"] == count and result["movies"] == 3 and result["reused"] == 0
            and read(root / "Proof/delivery.json")["complete"], "Incomplete or reused generation")
    timings.update(seconds=wall, totalSeconds=wall + timings.get("reviewSeconds", 0), source=result["sourceHash"])
    print(folder.name, mode, round(timings["totalSeconds"], 3), flush=True)
    return timings


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("fixture", "cli", "output"):
        parser.add_argument("--" + name, required=True, type=Path)
    parser.add_argument("--driver", type=Path, default=Path(__file__).with_name("transfer.py"))
    parser.add_argument("--pairs", nargs=3, required=True, type=Path,
                        help="M1 mini, M1 Pro and RTX pairings in shot order")
    parser.add_argument("--frames", type=int, default=12, help="Frames per shot, 2–12 or 2–4 with --hd")
    parser.add_argument("--hd", action="store_true", help="Render at 1920 × 1080")
    parser.add_argument("--samples", type=int, default=16, choices=[16, 64])
    parser.add_argument("--runs", type=int, default=4)
    args = parser.parse_args()
    require(2 <= args.frames <= (4 if args.hd else 12) and args.runs > 0, "Invalid frame or run count")
    peers = [read(path) for path in args.pairs]
    require(len({p["id"] for p in peers}) == 3 and [p["backend"] for p in peers] ==
            ["metal", "metal", "cudaOptix"], "Choose two Metal workers and one RTX worker")
    plan = fixture(args.fixture, args.frames, args.samples)
    if args.hd:
        plan.update(width=1920, height=1080)
    package = args.fixture / plan["package"]
    require(not package.is_symlink() and package.is_dir() and
            not any(path.is_symlink() for path in package.rglob("*")), "Use a fixture package without symbolic links")
    args.output.mkdir()
    report = dict(frames=args.frames * 3, samples=args.samples, rounds=[],
                  width=plan["width"], height=plan["height"],
                  cliSHA256=hashlib.sha256(args.cli.read_bytes()).hexdigest(),
                  builds={p["id"]: p["build"] for p in peers})
    for index in range(args.runs):
        folder = args.output / f"trial-{index + 1}"
        folder.mkdir()
        order = ["pool", "local"] if index % 2 else ["local", "pool"]
        pair = {mode: delivery(args, plan, peers, folder, mode) for mode in order}
        require(pair["local"]["source"] == pair["pool"]["source"], "Source changed")
        report["rounds"].append(dict(order=order, **pair))
        write(args.output / "timings.json", report)
    for mode in ("local", "pool"):
        totals = [r[mode]["totalSeconds"] for r in report["rounds"]]
        median = statistics.median(totals)
        report[mode] = dict(medianSeconds=median, fps=report["frames"] / median)
    report["speedup"] = report["local"]["medianSeconds"] / report["pool"]["medianSeconds"]
    report["local"]["resetTrials"] = [
        i for i, r in enumerate(report["rounds"], 1) if "RENDER_GRAPHICS_RESET" in r["local"]["warnings"]
    ]
    write(args.output / "timings.json", report)
    print("Local / pool wall time", report["speedup"])


if __name__ == "__main__":
    os.umask(0o077)
    main()

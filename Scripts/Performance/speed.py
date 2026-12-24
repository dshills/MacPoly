#!/usr/bin/env python3
"""Measure what people wait for in the reference scenes, and compare it with the targets.

  speed.py measure --cli .build/dd/Build/Products/Release/macpoly --output results/m1-pro
  speed.py report results/m1-pro
  speed.py guard --before OLD/macpoly --after NEW/macpoly --output results/guard

Add --wrap with a command that takes turns on a shared Mac. Everything runs one at a time."""
import argparse
import json
import os
import platform
import re
import shutil
import statistics
import subprocess
import sys
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CONFIG = json.loads((Path(__file__).with_name("speed_targets.json")).read_text())
PARTS = ("live", "traced", "reference", "final")


def environment():
    """Only what the tool needs, so that no key in the shell can end up in a log."""
    return {k: os.environ[k] for k in ("HOME", "PATH", "TMPDIR") if k in os.environ}


def text(*command):
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=20, env=environment()).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""


def others_cpu(rows, own):
    """Percent of one core used by processes that are not ours. rows holds (pid, parent, percent)."""
    ours, grew = set(own), True
    while grew:
        more = {pid for pid, parent, _ in rows if parent in ours} - ours
        ours |= more
        grew = bool(more)
    return round(sum(p for pid, _, p in rows if pid not in ours), 1)


def processes():
    rows = []
    for line in text("ps", "-Axo", "pid=,ppid=,pcpu=").splitlines():
        pid, parent, percent = line.split()
        rows.append((int(pid), int(parent), float(percent)))
    return rows


def graphics_use():
    """How busy the graphics chip is, in percent. Only useful before our own work starts."""
    found = re.findall(r'"Device Utilization %"=(\d+)', text("ioreg", "-r", "-c", "IOAccelerator"))
    return max(map(int, found), default=None)


def machine():
    return {"chip": text("sysctl", "-n", "machdep.cpu.brand_string").strip(), "macOS": platform.mac_ver()[0],
            "cores": os.cpu_count(), "memoryGB": int(text("sysctl", "-n", "hw.memsize") or 0) >> 30,
            "onPower": "AC Power" in text("pmset", "-g", "batt")}


def column(chip, heavy, target):
    family = "M4 Pro" if chip == "Apple M4 Pro" else "M1"
    return target.get(f"{family} heavy", target[family]) if heavy else target[family]


def run_part(cli, scene, part, output, references, wrap, quick):
    """One part in a fresh process. Watches the neighbours while it runs."""
    if wrap:
        # Start this script again behind the lock, so that the wait for a turn is not measured.
        inner = [*wrap, sys.executable, __file__, "part", str(cli), scene, part, str(output), str(references)] + (["--quick"] if quick else [])
        done = subprocess.run(inner, capture_output=True, text=True, env=environment(), cwd=ROOT)
        if not output.exists():
            return {"scene": scene, "part": part, "error": done.stderr[-800:] or f"exit {done.returncode}", "load": {"quiet": False}}
        row = json.loads(output.read_text())
        hangs = re.search(r"hangs: (\d+)", done.stdout)
        row["graphicsHangs"] = int(hangs.group(1)) if hangs else None
        return row
    command = [str(cli), "benchmark", "--scene", str(ROOT / CONFIG["scenes"][scene]["path"]), "--waits", part,
               "--references", str(references), "--output", str(output)] + (["--quick"] if quick else [])
    seen, stop = [], threading.Event()
    gpu = [graphics_use() for _ in range(3) if not time.sleep(0.3)]
    before = os.getloadavg()[0]

    def watch():
        while not stop.wait(2):
            seen.append(others_cpu(processes(), [os.getpid()]))

    watcher = threading.Thread(target=watch, daemon=True)
    watcher.start()
    start = time.time()
    done = subprocess.run(command, capture_output=True, text=True, env=environment(), cwd=ROOT)
    stop.set()
    watcher.join()
    load = {"loadBefore": round(before, 2), "graphicsBefore": max((g for g in gpu if g is not None), default=None),
            "othersCPU": statistics.median(seen) if seen else others_cpu(processes(), [os.getpid()]),
            "seconds": round(time.time() - start, 1)}
    load["quiet"] = load["othersCPU"] < 100 and (load["graphicsBefore"] or 0) < 10
    if done.returncode != 0 or not output.exists():
        return {"scene": scene, "part": part, "error": done.stderr[-800:] or f"exit {done.returncode}", "load": load}
    row = json.loads(output.read_text())
    row.update(scene=scene, load=load)
    return row


def waits(row):
    """The waits in the targets table that one part measured, in milliseconds. None means it was never reached."""
    out, timings = {}, row.get("timings", {})

    def take(name, key, statistic):
        if key in timings:
            out[name] = timings[key][statistic]

    if row["part"] == "live":
        take("open", "open", "median")
        take("turn", "turn", "p95")
        changes = [timings[k]["p95"] for k in ("changeMaterial", "changeLight", "changePosition") if k in timings]
        if changes:
            out["change"] = max(changes)
    elif row["part"] == "traced":
        take("tracedFirst", "tracedFirstPicture", "median")
        good = [p["milliseconds"] for p in row["pictures"] if (p.get("similarity") or 0) >= CONFIG["judgeSimilarity"]]
        out["tracedJudge"] = min(good, default=None)
    elif row["part"] == "final":
        for name, key in (("final1080", "finalClean"), ("final4K", "finalClean4K"), ("animation", "animationFrame")):
            out[name] = timings[key]["median"] if key in timings else None
    return out


def summarize(rows, chip):
    """Median of the runs for every scene and wait, with a verdict. A part that failed has no verdict but is listed."""
    values, busy = {}, set()
    for row in rows:
        if "error" in row:
            continue
        for name, value in waits(row).items():
            values.setdefault((row["scene"], name), []).append(value)
            if not row["load"]["quiet"]:
                busy.add((row["scene"], name))
    out = []
    for scene, details in CONFIG["scenes"].items():
        for name, target in CONFIG["targets"].items():
            got = values.get((scene, name))
            if not got:
                continue
            limit = column(chip, details.get("heavy", False), target)
            value = None if None in got else statistics.median(got)
            out.append({"scene": scene, "wait": name, "milliseconds": value, "target": limit, "runs": len(got),
                        "quiet": (scene, name) not in busy, "pass": value is not None and value <= limit})
    return out


def costs(rows):
    """What a missed live target is made of, in milliseconds from the middle frame, largest first."""
    out = {}
    for scene in CONFIG["scenes"]:
        runs = [r["timings"] for r in rows if r["scene"] == scene and r.get("part") == "live" and "error" not in r]

        def middle(key):
            found = [t[key]["median"] for t in runs if key in t]
            return statistics.median(found) if found else 0
        # Builds that draw a moving view smaller also time it at full size, which is what the parts add up to.
        turn = middle("turnAllPixels") or middle("turn")
        if not turn:
            continue
        effects = max(0, turn - middle("turnWithoutEffects"))
        # Three quarters of the pixels went away, so all of them cost four thirds of what that saved.
        pixels = min(turn, max(0, turn - middle("turnQuarterPixels")) * 4 / 3)
        parts = {"screen effects": effects, "other work per pixel": max(0, pixels - effects),
                 "processor": middle("turnAllPixelsProcessor") or middle("turnProcessor")}
        parts["shapes and the rest"] = max(0, turn - sum(parts.values()))
        kinds = [k for k in ("changeMaterial", "changeLight", "changePosition") if middle(k)]
        change = {}
        if kinds:
            worst = max(kinds, key=middle)
            solve = middle(worst + "Evaluate")
            change = {"drawing the view": turn, "working out the scene again": solve,
                      "shadows and the rest": max(0, middle(worst) - solve - turn)}
        out[scene] = {name: sorted(((k, round(v, 1)) for k, v in part.items() if v >= 0.1), key=lambda kv: -kv[1])
                      for name, part in (("turn", parts), ("change", change)) if part}
    return out


def load_rows(folder):
    return [json.loads(p.read_text()) for p in sorted(Path(folder).glob("*.run*.json"))]


def shown(ms):
    if ms is None:
        return "not reached"
    return f"{ms / 1000:.2f} s" if ms >= 1000 else f"{ms:.1f} ms"


def report(folder):
    folder = Path(folder)
    rows, info = load_rows(folder), json.loads((folder / "machine.json").read_text())
    summary = summarize(rows, info["chip"])
    lines = [f"# Speed on {info['chip']}, macOS {info['macOS']}", ""]
    for name, target in CONFIG["targets"].items():
        found = [s for s in summary if s["wait"] == name]
        if not found:
            continue
        lines += [f"## {target['label']}", "", "| Scene | Measured | Target | Result | Runs | Quiet |", "| --- | ---: | ---: | --- | ---: | --- |"]
        lines += [f"| {s['scene']} | {shown(s['milliseconds'])} | {shown(s['target'])} | {'pass' if s['pass'] else 'miss'} | "
                  f"{s['runs']} | {'yes' if s['quiet'] else 'no'} |" for s in found]
        lines.append("")
    spent = costs(rows)
    if spent:
        lines += ["## Where the time goes in the live view", "", "| Scene | Turning | Changing something |", "| --- | --- | --- |"]
        lines += [f"| {scene} | " + " | ".join(", ".join(f"{k} {v} ms" for k, v in parts.get(n, [])) for n in ("turn", "change")) + " |"
                  for scene, parts in spent.items()]
        lines.append("")
    failed = [r for r in rows if "error" in r]
    lines += [f"Failed: {r['scene']} {r['part']}: {r['error'].strip()}" for r in failed]
    (folder / "summary.json").write_text(json.dumps({"machine": info, "results": summary, "costs": spent}, indent=1))
    (folder / "summary.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))
    return bool(failed)


def finished(references, scene):
    return (references / f"{Path(CONFIG['scenes'][scene]['path']).stem}-1080p.rgba").exists()


def measure(args):
    folder = Path(args.output).resolve()
    folder.mkdir(parents=True, exist_ok=True)
    references = Path(args.references).resolve() if args.references else folder / "pictures"
    info = machine() | {"commit": text("git", "-C", str(ROOT), "rev-parse", "HEAD").strip(), "quick": args.quick}
    (folder / "machine.json").write_text(json.dumps(info, indent=1))
    for run in range(1, args.runs + 1):
        for scene in args.scenes:
            for part in args.parts:
                if part == "reference" and finished(references, scene):
                    continue
                output = folder / f"{scene}.{part}.run{run}.json"
                if part != "reference" and output.exists() and "error" not in json.loads(output.read_text()):
                    continue
                while True:
                    output.unlink(missing_ok=True)
                    row = run_part(args.cli, scene, part, output, references, args.wrap, args.quick)
                    output.write_text(json.dumps(row, indent=1))
                    print(run, scene, part, row.get("error", "ok").strip(), *(row.get("notes", []) if part == "reference" else []), row["load"], flush=True)
                    if row.get("graphicsHangs"):
                        sys.exit("The graphics chip was reset. Stopping.")
                    # A reference grows by a few minutes at a time, so that others get their turn on the graphics chip.
                    if part != "reference" or "error" in row or finished(references, scene):
                        break
    return report(folder)


def compare(before, after):
    """Waits that got slower and pictures that changed, from rows of two builds measured in turns."""
    def collect(rows):
        times, looks = {}, {}
        for row in rows:
            if "error" in row:
                continue
            for name, value in waits(row).items():
                times.setdefault((row["scene"], name), []).append(value)
            for p in row.get("pictures", []):
                looks.setdefault((row["scene"], row["part"], p["samples"], p["denoised"]), []).append(p.get("similarity"))
        return times, looks
    (old, old_looks), (new, new_looks) = collect(before), collect(after)
    problems = [f"{r['scene']} {r['part']} failed: {r['error'].strip()}" for r in after if "error" in r]
    for key in sorted(old.keys() - new.keys()):
        problems.append(f"{key[0]} {key[1]}: missing in the new build")
    for key in sorted(old.keys() & new.keys()):
        a, b = old[key], new[key]
        if None in b:
            if None not in a:
                problems.append(f"{key[0]} {key[1]}: no longer reached")
            continue
        if None in a:
            continue
        slower = statistics.median(b) - statistics.median(a)
        # Beyond the limit in the middle, and the best new run is worse than the middle old one, so noise alone rarely reports.
        if slower > max(CONFIG["slowerLimit"] * statistics.median(a), CONFIG["slowerFloorMilliseconds"]) and min(b) > statistics.median(a):
            problems.append(f"{key[0]} {key[1]}: {shown(statistics.median(a))} to {shown(statistics.median(b))}, "
                            f"{slower / statistics.median(a):.0%} slower")
    for key in sorted(old_looks.keys() & new_looks.keys()):
        a, b = [[v for v in looks[key] if v is not None] for looks in (old_looks, new_looks)]
        if b and (statistics.median(a) if a else 1) - statistics.median(b) > CONFIG["similarityDrop"]:
            problems.append(f"{key[0]} {key[1]} at {key[2]} samples looks different: {statistics.median(b):.4f} similar")
    return problems


def guard(args):
    folder = Path(args.output).resolve()
    if folder.exists():
        sys.exit("Choose a new output folder, so old results are not mixed in.")
    folder.mkdir(parents=True)
    rows = {"before": [], "after": []}
    # The old build makes the pictures that both are compared with. Then the builds take turns.
    for scene in args.scenes:
        for part in args.parts:
            for run in range(1, args.runs + 1):
                for side in ("before", "after"):
                    if part == "reference" and (side == "after" or run > 1):
                        continue
                    output = folder / f"{side}.{scene}.{part}.run{run}.json"
                    row = run_part(getattr(args, side), scene, part, output, folder / "pictures", args.wrap, args.quick)
                    output.write_text(json.dumps(row, indent=1))
                    rows[side].append(row)
                    print(side, run, scene, part, row.get("error", "ok").strip(), row["load"], flush=True)
                    if row.get("graphicsHangs"):
                        sys.exit("The graphics chip was reset. Stopping.")
    problems = compare(rows["before"], rows["after"])
    if any(not r["load"]["quiet"] for side in rows.values() for r in side):
        print("The Mac was busy, so repeat this before trusting a small difference.")
    print("\n".join(problems) or "No wait got more than 5 percent slower and no picture changed.")
    return bool(problems)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("measure", "guard"):
        p = commands.add_parser(name)
        p.add_argument("--output", required=True)
        p.add_argument("--scenes", nargs="+", choices=list(CONFIG["scenes"]), default=list(CONFIG["scenes"]))
        p.add_argument("--parts", nargs="+", choices=PARTS, default=list(PARTS))
        p.add_argument("--runs", type=int, default=3)
        p.add_argument("--quick", action="store_true", help="fewer frames and samples, to try the script")
        p.add_argument("--wrap", nargs="+", default=[], help="command placed in front of each measurement")
    commands.choices["measure"].add_argument("--cli", required=True, type=lambda p: Path(p).resolve(strict=True))
    commands.choices["measure"].add_argument("--references", help="folder with finished pictures to reuse")
    for side in ("--before", "--after"):
        commands.choices["guard"].add_argument(side, required=True, type=lambda p: Path(p).resolve(strict=True))
    commands.add_parser("report").add_argument("folder")
    one = commands.add_parser("part")  # Used by --wrap.
    for name in ("cli", "scene", "part", "output", "references"):
        one.add_argument(name)
    one.add_argument("--quick", action="store_true")
    args = parser.parse_args()
    if args.command == "part":
        row = run_part(args.cli, args.scene, args.part, Path(args.output), args.references, [], args.quick)
        Path(args.output).write_text(json.dumps(row, indent=1))
        return "error" in row
    if args.command == "report":
        return report(args.folder)
    if shutil.disk_usage(Path(args.output).resolve().anchor).free < 5 << 30:
        sys.exit("Less than 5 GB is free.")
    return measure(args) if args.command == "measure" else guard(args)


if __name__ == "__main__":
    sys.exit(main())

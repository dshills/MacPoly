"""Fresh process to an empty, editable, presented native MacPoly window."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import statistics
import selectors
import subprocess
import time
import tempfile

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / ".build/DerivedData/Build/Products/Release/MacPoly.app"


def launch(app, recovery):
    env = dict(os.environ, MACPOLY_ISOLATED_DEFAULTS="1", MACPOLY_RECOVERY_DIR=recovery, MACPOLY_SKIP_RECOVERY_DIALOG="1")
    command = [app, "--empty", "--measure-empty-launch", "-ApplePersistenceIgnoreState", "YES"]
    start = time.perf_counter_ns()
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env) as child:
        try:
            with selectors.DefaultSelector() as selector:
                selector.register(child.stdout, selectors.EVENT_READ)
                output = b""
                while b"MACPOLY_EMPTY_READY " not in output:
                    if not selector.select(timeout=12):
                        raise subprocess.TimeoutExpired(command, 12)
                    chunk = os.read(child.stdout.fileno(), 4096)
                    if not chunk:
                        break
                    output += chunk
                elapsed = (time.perf_counter_ns() - start) / 1e6
            more, errors = child.communicate(timeout=5)
            output += more
        except subprocess.TimeoutExpired:
            child.terminate()
            child.communicate(timeout=5)
            raise
        ack = [line.split() for line in output.splitlines() if line.startswith(b"MACPOLY_EMPTY_READY ")]
        if child.returncode or len(ack) != 1 or int(ack[0][1]) < 1 or float(ack[0][2]) <= 0:
            raise RuntimeError(f"Launch not confirmed, exit {child.returncode}: {errors[-500:]!r}")
        return dict(through_ready_ms=elapsed, frame=int(ack[0][1]), presented=float(ack[0][2]))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--app", type=Path, default=APP, help="Path to a local MacPoly.app")
    parser.add_argument("--baseline", type=Path, help="Previous launch.json on the same machine")
    parser.add_argument("--enforce", action="store_true")
    args = parser.parse_args()
    executable = args.app.resolve() / "Contents/MacOS/MacPoly"
    args.output.mkdir(parents=True, exist_ok=False)
    rows = []
    for _ in range(5):
        with tempfile.TemporaryDirectory(prefix="macpoly-launch-") as recovery:
            rows.append(launch(executable, recovery))
    summary = dict(sha256=hashlib.sha256(executable.read_bytes()).hexdigest(), runs=rows,
                   median_ms=statistics.median(row["through_ready_ms"] for row in rows))
    issues = []
    if summary["median_ms"] > 3000:
        issues.append("Empty launch exceeded 3 seconds")
    if args.baseline:
        before = json.loads(args.baseline.read_text())
        if summary["median_ms"] > 1.2 * before["median_ms"]:
            issues.append("Launch median regressed over 20%")
    summary.update(issues=issues, process="fresh", system_cache="uncontrolled")
    (args.output / "launch.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(summary)
    if args.enforce and issues:
        raise SystemExit(1)

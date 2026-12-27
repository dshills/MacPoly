#!/usr/bin/env bash
# Opt-in Debug CPU test loop or build-only preparation of PolyMetalTests.
#
# --narrow builds only the selected CPU bundle and its dependencies. This is
# always the behavior for PolyCoreTests. Other CPU selectors refresh all five
# bundles by default. --build-metal-tests prepares Metal tests without running
# them. All modes share a lock, FocusedDerivedData, FocusedLogs and tmp under
# .build/ in this checkout, separate from Scripts/check.sh caches and reports.
#
# Usage:
#   Scripts/focused_cpu.sh [--jobs N] [--narrow] <Bundle.TestClass[/testMethod]>
#   Scripts/focused_cpu.sh [--jobs N] --build-metal-tests
#   Scripts/focused_cpu.sh --list-bundles
#   Scripts/focused_cpu.sh --help
#
# Examples:
#   Scripts/focused_cpu.sh PolyCoreTests.AnimationCurveEditingTests
#   Scripts/focused_cpu.sh --narrow --jobs 2 PolyEvaluationTests.AnimationCurveEvaluationTests
#   Scripts/focused_cpu.sh PolyEvaluationTests.AnimationCurveEvaluationTests/testRotationOvershootsItsKey
#
# Optional environment variable:
#   MACPOLY_FOCUSED_JOBS  Positive integer passed to xcodebuild -jobs

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec python3 - "$ROOT_DIR" "$@" <<'PY'
from __future__ import annotations

import datetime
import fcntl
import os
import re
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

NARROW_SCHEMES = {
    "PolyGeometryTests": "MacPoly-Focused-GeometryTests",
    "PolyCoreTests": "MacPoly-Focused-CoreTests",
    "PolyStorageTests": "MacPoly-Focused-StorageTests",
    "PolyEvaluationTests": "MacPoly-Focused-EvaluationTests",
    "PolyExchangeTests": "MacPoly-Focused-ExchangeTests",
}
SELECTOR_RE = re.compile(
    r"^([A-Za-z_][A-Za-z0-9_]*)\.([A-Za-z_][A-Za-z0-9_]*)(?:/([A-Za-z_][A-Za-z0-9_]*))?$"
)
POS_INT_RE = re.compile(r"^[1-9][0-9]*$")
EXEC_RE = re.compile(
    r"Executed\s+(\d+)\s+tests?,\s+with\s+(?:(\d+)\s+tests?\s+skipped\s+and\s+)?(\d+)\s+failures?"
)
SELECTED_RE = re.compile(r"Test Suite 'Selected tests'\s+(passed|failed)")
CASE_RE = re.compile(r"Test Case '.*'\s+(passed|failed|skipped)\b")

USAGE = """\
Usage: Scripts/focused_cpu.sh [--jobs N] [--narrow] <Bundle.TestClass[/testMethod]>
       Scripts/focused_cpu.sh [--jobs N] --build-metal-tests
       Scripts/focused_cpu.sh --list-bundles
       Scripts/focused_cpu.sh --help

Builds Debug into .build/FocusedDerivedData. A CPU selector runs one XCTest class or method.
Use --narrow to build only the selected CPU bundle and its dependencies.
PolyCoreTests always uses MacPoly-Focused-CoreTests. Omit --narrow with any
other CPU selector to refresh all five CPU bundles with MacPoly-Focused.
--build-metal-tests uses MacPoly-Focused-MetalTests to build PolyMetalTests.xctest
and its dependencies only. It accepts no selector and runs no tests or app.
Other bundles may be stale after a narrow build. Rebuild them before use.

Supported CPU test bundles:
  PolyGeometryTests
  PolyCoreTests
  PolyStorageTests
  PolyEvaluationTests
  PolyExchangeTests

Examples:
  Scripts/focused_cpu.sh --jobs 2 --build-metal-tests
  Scripts/focused_cpu.sh PolyCoreTests.AnimationCurveEditingTests
  Scripts/focused_cpu.sh --narrow --jobs 2 PolyEvaluationTests.AnimationCurveEvaluationTests
  Scripts/focused_cpu.sh PolyEvaluationTests.AnimationCurveEvaluationTests/testRotationOvershootsItsKey

Options:
  -j, --jobs N             Limit concurrent xcodebuild jobs (positive integer)
      --narrow             Build only the selected CPU bundle and its dependencies
      --build-metal-tests  Build the Metal test bundle only, without running it
      --list-bundles       Print supported CPU test bundles and exit
  -h, --help               Show this help message and exit

Environment override:
  MACPOLY_FOCUSED_JOBS  Default -jobs value when --jobs is not passed"""


def die(msg: str, code: int = 2, show_usage: bool = False) -> None:
    print(msg, file=sys.stderr)
    if show_usage:
        print(USAGE, file=sys.stderr)
    sys.exit(code)


def parse_args(argv: list[str]) -> tuple[str | None, str | None, bool]:
    """Return jobs, CPU selector and narrow mode. Only explicit Metal build mode returns no selector."""
    build_metal = False
    narrow = False
    jobs = os.environ.get("MACPOLY_FOCUSED_JOBS") or None
    selector: str | None = None
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg in ("-h", "--help"):
            print(USAGE)
            sys.exit(0)
        if arg == "--list-bundles":
            print("\n".join(NARROW_SCHEMES))
            sys.exit(0)
        if arg == "--narrow":
            if narrow:
                die("ERROR: --narrow may only be specified once.")
            narrow = True
            i += 1
            continue
        if arg == "--build-metal-tests":
            if build_metal:
                die("ERROR: --build-metal-tests may only be specified once.")
            build_metal = True
            i += 1
            continue
        if arg in ("-j", "--jobs"):
            if i + 1 >= len(argv):
                die(f"ERROR: {arg} requires a positive integer argument.")
            jobs = argv[i + 1]
            i += 2
            continue
        if arg.startswith("--jobs="):
            jobs = arg.split("=", 1)[1]
            i += 1
            continue
        if arg == "--":
            rest = argv[i + 1 :]
            if len(rest) != 1 or selector is not None:
                die("ERROR: Expected exactly one selector <Bundle.TestClass[/testMethod]>.", show_usage=True)
            selector = rest[0]
            break
        if arg.startswith("-"):
            die(f"ERROR: Unknown option '{arg}'.", show_usage=True)
        if selector is not None:
            die(f"ERROR: Expected exactly one selector, got extra argument '{arg}'.", show_usage=True)
        selector = arg
        i += 1

    if build_metal and narrow:
        die("ERROR: --narrow cannot be combined with --build-metal-tests.")
    if build_metal and selector is not None:
        die("ERROR: --build-metal-tests cannot be combined with a test selector.")
    if not build_metal and not selector:
        die("ERROR: Missing required selector <Bundle.TestClass[/testMethod]>.", show_usage=True)
    if jobs is not None and not POS_INT_RE.match(jobs):
        die(f"ERROR: jobs must be a positive integer (got '{jobs}').")
    return jobs, selector, narrow


def parse_xctest_log(log_path: Path) -> tuple[int, int, int, int, int, int]:
    lines = log_path.read_text(encoding="utf-8", errors="replace").splitlines()
    selected_counts = None
    last_counts = None
    passed_cases = failed_cases = skipped_cases = 0

    for idx, line in enumerate(lines):
        cm = CASE_RE.search(line)
        if cm:
            outcome = cm.group(1)
            if outcome == "passed":
                passed_cases += 1
            elif outcome == "failed":
                failed_cases += 1
            elif outcome == "skipped":
                skipped_cases += 1

        m = EXEC_RE.search(line)
        if m:
            last_counts = (int(m.group(1)), int(m.group(2) or 0), int(m.group(3)))

        if SELECTED_RE.search(line):
            for follow in lines[idx + 1 : idx + 4]:
                fm = EXEC_RE.search(follow)
                if fm:
                    selected_counts = (int(fm.group(1)), int(fm.group(2) or 0), int(fm.group(3)))
                    break

    if selected_counts is not None:
        executed, skipped, failed = selected_counts
    elif last_counts is not None:
        executed, skipped, failed = last_counts
    else:
        executed, skipped, failed = -1, 0, -1
    return executed, skipped, failed, passed_cases, failed_cases, skipped_cases


def main() -> int:
    root = Path(sys.argv[1])
    jobs, selector, narrow = parse_args(sys.argv[2:])

    if selector is None:
        bundle, scheme = "PolyMetalTests", "MacPoly-Focused-MetalTests"
    else:
        m = SELECTOR_RE.match(selector)
        if not m:
            die(
                f"ERROR: Invalid test selector '{selector}'.\n"
                "Expected <Bundle.TestClass> or <Bundle.TestClass/testMethod> "
                "(e.g., PolyCoreTests.AnimationCurveEditingTests)."
            )

        bundle = m.group(1)
        if bundle not in NARROW_SCHEMES:
            die(
                f"ERROR: Unknown or non-CPU test bundle '{bundle}'.\n"
                f"Allowed CPU bundles: {' '.join(NARROW_SCHEMES)}"
            )

        narrow = narrow or bundle == "PolyCoreTests"
        scheme = NARROW_SCHEMES[bundle] if narrow else "MacPoly-Focused"
    project_path = root / "MacPoly.xcodeproj"
    scheme_path = project_path / "xcshareddata" / "xcschemes" / f"{scheme}.xcscheme"
    if not project_path.is_dir() or not scheme_path.is_file():
        die(
            f"ERROR: Missing {scheme_path}.\n"
            f"Ensure MacPoly.xcodeproj contains the shared {scheme} scheme.",
            code=1,
        )

    build_root = root / ".build"
    derived_data = build_root / "FocusedDerivedData"
    log_dir = build_root / "FocusedLogs"
    tmp_dir = build_root / "tmp"
    lock_path = build_root / "FocusedDerivedData.lock"

    derived_data.mkdir(parents=True, exist_ok=True)
    log_dir.mkdir(parents=True, exist_ok=True)
    tmp_dir.mkdir(parents=True, exist_ok=True)

    # Kernel-held non-blocking exclusive advisory lock on a private non-truncating file.
    # Held by this process (O_CLOEXEC) and released automatically by the kernel on exit/crash.
    try:
        lock_fd = os.open(str(lock_path), os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    except OSError as exc:
        die(f"ERROR: Unable to open lock file {lock_path}: {exc}", code=1)

    try:
        fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        os.close(lock_fd)
        die("ERROR: Another Scripts/focused_cpu.sh run is active in this checkout.", code=1)

    def handle_term(_signum, _frame):
        sys.exit(143)

    signal.signal(signal.SIGTERM, handle_term)

    try:
        stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
        run_log_dir = Path(tempfile.mkdtemp(prefix=f"run-{stamp}-", dir=str(log_dir)))
        build_log = run_log_dir / "build.log"

        child_env = os.environ.copy()
        child_env["TMPDIR"] = str(tmp_dir) + "/"

        total_start = time.monotonic()

        if selector is None:
            print("=== MacPoly Focused Metal Tests (build only) ===", flush=True)
        else:
            print("=== MacPoly Focused CPU Test ===", flush=True)
            print(f"Selector:    {selector}", flush=True)
        print(f"Scheme:      {scheme} (Debug)", flush=True)
        if selector is None or narrow:
            print("Other bundles may be stale. Rebuild them with this runner before use.", flush=True)
        print(f"DerivedData: {derived_data}", flush=True)
        if jobs is not None:
            print(f"Jobs:        {jobs}", flush=True)

        build_cmd = [
            "xcodebuild",
            "build-for-testing",
            "-project",
            str(project_path),
            "-scheme",
            scheme,
            "-configuration",
            "Debug",
            "-derivedDataPath",
            str(derived_data),
            "ARCHS=arm64",
            "ONLY_ACTIVE_ARCH=YES",
        ]
        if jobs is not None:
            build_cmd.extend(["-jobs", jobs])

        build_start = time.monotonic()
        with build_log.open("wb") as bf:
            build_proc = subprocess.run(
                build_cmd, cwd=str(root), env=child_env, stdout=bf, stderr=subprocess.STDOUT
            )
        build_sec = time.monotonic() - build_start

        if build_proc.returncode != 0:
            print(
                f"ERROR: xcodebuild build-for-testing failed (exit {build_proc.returncode}, "
                f"{build_sec:.2f}s) — see {build_log}",
                file=sys.stderr,
            )
            return build_proc.returncode

        bundle_path = derived_data / "Build" / "Products" / "Debug" / f"{bundle}.xctest"
        if not bundle_path.is_dir():
            print(f"ERROR: Built test bundle not found at {bundle_path}", file=sys.stderr)
            return 1

        if selector is None:
            print(f"Built: {bundle_path} ({build_sec:.3f}s). No tests or app were run.")
            print(f"Log: {build_log}")
            return 0

        sanitized = selector.replace(".", "_").replace("/", "__")
        test_log = run_log_dir / f"xctest-{sanitized}.log"
        test_start = time.monotonic()
        with test_log.open("wb") as tf:
            test_proc = subprocess.run(
                ["xcrun", "xctest", "-XCTest", selector, str(bundle_path)],
                cwd=str(root),
                env=child_env,
                stdout=tf,
                stderr=subprocess.STDOUT,
            )
        test_end = time.monotonic()
        test_sec = test_end - test_start
        total_sec = test_end - total_start

        executed, skipped, failed, passed_cases, failed_cases, skipped_cases = parse_xctest_log(test_log)

        if test_proc.returncode != 0:
            if executed >= 0:
                print(
                    f"FAIL: {selector} — {executed} test(s), {failed} failure(s), {skipped} skipped "
                    f"(exit {test_proc.returncode}, build {build_sec:.2f}s, test {test_sec:.2f}s, "
                    f"total {total_sec:.2f}s) — see {test_log}",
                    file=sys.stderr,
                )
            else:
                print(
                    f"FAIL: {selector} (exit {test_proc.returncode}, build {build_sec:.2f}s, "
                    f"test {test_sec:.2f}s, total {total_sec:.2f}s) — see {test_log}",
                    file=sys.stderr,
                )
            return test_proc.returncode

        if executed < 0:
            print(
                f"ERROR: Could not parse XCTest execution summary for '{selector}' — see {test_log}",
                file=sys.stderr,
            )
            return 1

        total_cases = passed_cases + failed_cases + skipped_cases
        if executed == 0 or total_cases == 0:
            print(
                f"ERROR: No tests matched selector '{selector}' (Executed {executed} tests) — see {test_log}",
                file=sys.stderr,
            )
            return 2

        if failed > 0 or failed_cases > 0:
            print(
                f"FAIL: {selector} — {executed} test(s), {failed} failure(s), {skipped} skipped "
                f"(build {build_sec:.2f}s, test {test_sec:.2f}s, total {total_sec:.2f}s) — see {test_log}",
                file=sys.stderr,
            )
            return 1

        if passed_cases == 0 or skipped >= executed:
            print(
                f"FAIL (all skipped): {selector} — {executed} test(s) executed, {skipped} skipped, "
                f"0 passed (build {build_sec:.2f}s, test {test_sec:.2f}s, total {total_sec:.2f}s) "
                f"— see {test_log}",
                file=sys.stderr,
            )
            return 3

        if skipped > 0:
            print(
                f"PASS: {selector} — {executed} test(s) ({passed_cases} passed, {skipped} skipped, "
                f"0 failures; build {build_sec:.2f}s, test {test_sec:.2f}s, total {total_sec:.2f}s)"
            )
        else:
            print(
                f"PASS: {selector} — {executed} test(s), 0 failures "
                f"(build {build_sec:.2f}s, test {test_sec:.2f}s, total {total_sec:.2f}s)"
            )
        print(f"Logs: {build_log} | {test_log}")
        return 0
    finally:
        os.close(lock_fd)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
PY

#!/usr/bin/env bash
# Opt-in fast Debug CPU edit-to-test loop for a single named XCTest class (or method).
#
# Uses the MacPoly-Focused scheme (5 CPU libraries + 5 CPU test bundles) and an
# isolated checkout DerivedData directory (.build/FocusedDerivedData) so it never
# modifies or overwrites Scripts/check.sh caches (.build/DerivedData) or reports
# (.build/reports).
#
# Usage:
#   Scripts/focused_cpu.sh [--jobs N] <Bundle.TestClass[/testMethod]>
#   Scripts/focused_cpu.sh --list-bundles
#   Scripts/focused_cpu.sh --help
#
# Examples:
#   Scripts/focused_cpu.sh PolyCoreTests.AnimationCurveEditingTests
#   Scripts/focused_cpu.sh --jobs 3 PolyEvaluationTests.AnimationCurveEvaluationTests
#   Scripts/focused_cpu.sh PolyEvaluationTests.AnimationCurveEvaluationTests/testRotationOvershootsItsKey
#
# Optional environment variable:
#   MACPOLY_FOCUSED_JOBS  Positive integer passed to xcodebuild -jobs

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_PATH="$ROOT_DIR/MacPoly.xcodeproj"
SCHEME_NAME="MacPoly-Focused"
SCHEME_PATH="$PROJECT_PATH/xcshareddata/xcschemes/${SCHEME_NAME}.xcscheme"

ALLOWED_BUNDLES=(
    PolyGeometryTests
    PolyCoreTests
    PolyStorageTests
    PolyEvaluationTests
    PolyExchangeTests
)

usage() {
    cat <<'EOF'
Usage: Scripts/focused_cpu.sh [--jobs N] <Bundle.TestClass[/testMethod]>
       Scripts/focused_cpu.sh --list-bundles
       Scripts/focused_cpu.sh --help

Opt-in focused Debug CPU test runner using the MacPoly-Focused scheme.
Builds the 5 CPU libraries and test bundles into .build/FocusedDerivedData,
then runs one named XCTest class (or single test method) via xcrun xctest.

Supported CPU test bundles:
  PolyGeometryTests
  PolyCoreTests
  PolyStorageTests
  PolyEvaluationTests
  PolyExchangeTests

Examples:
  Scripts/focused_cpu.sh PolyCoreTests.AnimationCurveEditingTests
  Scripts/focused_cpu.sh --jobs 3 PolyEvaluationTests.AnimationCurveEvaluationTests
  Scripts/focused_cpu.sh PolyEvaluationTests.AnimationCurveEvaluationTests/testRotationOvershootsItsKey

Options:
  -j, --jobs N        Limit concurrent xcodebuild jobs (positive integer)
      --list-bundles  Print supported CPU test bundles and exit
  -h, --help          Show this help message and exit

Environment override:
  MACPOLY_FOCUSED_JOBS  Default -jobs value when --jobs is not passed
EOF
}

is_allowed_bundle() {
    local candidate="$1"
    local bundle
    for bundle in "${ALLOWED_BUNDLES[@]}"; do
        if [ "$candidate" = "$bundle" ]; then
            return 0
        fi
    done
    return 1
}

validate_positive_int() {
    local value="$1"
    local label="$2"
    if [[ ! "$value" =~ ^[1-9][0-9]*$ ]]; then
        echo "ERROR: $label must be a positive integer (got '$value')." >&2
        exit 2
    fi
}

JOBS="${MACPOLY_FOCUSED_JOBS:-}"
SELECTOR=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --list-bundles)
            printf '%s\n' "${ALLOWED_BUNDLES[@]}"
            exit 0
            ;;
        -j|--jobs)
            if [ "$#" -lt 2 ]; then
                echo "ERROR: $1 requires a positive integer argument." >&2
                exit 2
            fi
            JOBS="$2"
            shift 2
            ;;
        --jobs=*)
            JOBS="${1#--jobs=}"
            shift
            ;;
        --)
            shift
            if [ "$#" -ne 1 ] || [ -n "$SELECTOR" ]; then
                echo "ERROR: Expected exactly one selector <Bundle.TestClass[/testMethod]>." >&2
                usage >&2
                exit 2
            fi
            SELECTOR="$1"
            shift
            ;;
        -*)
            echo "ERROR: Unknown option '$1'." >&2
            usage >&2
            exit 2
            ;;
        *)
            if [ -n "$SELECTOR" ]; then
                echo "ERROR: Expected exactly one selector, got extra argument '$1'." >&2
                usage >&2
                exit 2
            fi
            SELECTOR="$1"
            shift
            ;;
    esac
done

if [ -z "$SELECTOR" ]; then
    echo "ERROR: Missing required selector <Bundle.TestClass[/testMethod]>." >&2
    usage >&2
    exit 2
fi

if [ -n "$JOBS" ]; then
    validate_positive_int "$JOBS" "jobs"
fi

# Strictly validate selector syntax: Bundle.TestClass or Bundle.TestClass/testMethod
if [[ ! "$SELECTOR" =~ ^([A-Za-z_][A-Za-z0-9_]*)\.([A-Za-z_][A-Za-z0-9_]*)(/([A-Za-z_][A-Za-z0-9_]*))?$ ]]; then
    echo "ERROR: Invalid test selector '$SELECTOR'." >&2
    echo "Expected <Bundle.TestClass> or <Bundle.TestClass/testMethod> (e.g., PolyCoreTests.AnimationCurveEditingTests)." >&2
    exit 2
fi

BUNDLE="${BASH_REMATCH[1]}"
TEST_CLASS="${BASH_REMATCH[2]}"
TEST_METHOD="${BASH_REMATCH[4]:-}"

if ! is_allowed_bundle "$BUNDLE"; then
    echo "ERROR: Unknown or non-CPU test bundle '$BUNDLE'." >&2
    echo "Allowed CPU bundles: ${ALLOWED_BUNDLES[*]}" >&2
    exit 2
fi

if [ ! -d "$PROJECT_PATH" ] || [ ! -f "$SCHEME_PATH" ]; then
    echo "ERROR: Missing $SCHEME_PATH." >&2
    echo "Ensure MacPoly.xcodeproj contains the shared $SCHEME_NAME scheme." >&2
    exit 1
fi

DERIVED_DATA="$ROOT_DIR/.build/FocusedDerivedData"
LOG_DIR="$ROOT_DIR/.build/FocusedLogs"
TMP_DIR="$ROOT_DIR/.build/tmp"
LOCK_DIR="$ROOT_DIR/.build/FocusedDerivedData.lock"

mkdir -p "$DERIVED_DATA" "$LOG_DIR" "$TMP_DIR"
export TMPDIR="$TMP_DIR/"

LOCK_ACQUIRED=0
cleanup_lock() {
    if [ "$LOCK_ACQUIRED" -eq 1 ]; then
        rm -rf "$LOCK_DIR"
    fi
}
trap cleanup_lock EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

acquire_lock() {
    if mkdir "$LOCK_DIR" 2>/dev/null; then
        printf '%s\n' "$$" >"$LOCK_DIR/pid"
        LOCK_ACQUIRED=1
        return 0
    fi

    # Brief check for a stale lock left behind by a killed process.
    local lock_pid=""
    if [ -f "$LOCK_DIR/pid" ]; then
        lock_pid="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
    else
        sleep 0.05
        if [ -f "$LOCK_DIR/pid" ]; then
            lock_pid="$(cat "$LOCK_DIR/pid" 2>/dev/null || true)"
        fi
    fi

    if [[ "$lock_pid" =~ ^[1-9][0-9]*$ ]] && ! kill -0 "$lock_pid" 2>/dev/null; then
        rm -rf "$LOCK_DIR"
        if mkdir "$LOCK_DIR" 2>/dev/null; then
            printf '%s\n' "$$" >"$LOCK_DIR/pid"
            LOCK_ACQUIRED=1
            return 0
        fi
    fi

    if [[ "$lock_pid" =~ ^[1-9][0-9]*$ ]]; then
        echo "ERROR: Another Scripts/focused_cpu.sh run (pid $lock_pid) is active in this checkout." >&2
    else
        echo "ERROR: Another Scripts/focused_cpu.sh run is active in this checkout (lock: $LOCK_DIR)." >&2
    fi
    exit 1
}

acquire_lock

SANITIZED_SELECTOR="${BUNDLE}_${TEST_CLASS}"
if [ -n "$TEST_METHOD" ]; then
    SANITIZED_SELECTOR="${SANITIZED_SELECTOR}__${TEST_METHOD}"
fi
RUN_STAMP="$(date +%Y%m%d-%H%M%S)"
RUN_LOG_DIR="$(mktemp -d "$LOG_DIR/run-${RUN_STAMP}-XXXXXX")"
BUILD_LOG="$RUN_LOG_DIR/build.log"
TEST_LOG="$RUN_LOG_DIR/xctest-${SANITIZED_SELECTOR}.log"

cd "$ROOT_DIR"

now_monotonic() {
    python3 -c 'import time; print(f"{time.monotonic():.6f}")'
}

elapsed_seconds() {
    python3 - "$1" "$2" <<'PY'
import sys
print(f"{float(sys.argv[2]) - float(sys.argv[1]):.2f}")
PY
}

TOTAL_START="$(now_monotonic)"

echo "=== MacPoly Focused CPU Test ==="
echo "Selector:    $SELECTOR"
echo "Scheme:      $SCHEME_NAME (Debug)"
echo "DerivedData: $DERIVED_DATA"
if [ -n "$JOBS" ]; then
    echo "Jobs:        $JOBS"
fi

BUILD_ARGS=(
    build-for-testing
    -project "$PROJECT_PATH"
    -scheme "$SCHEME_NAME"
    -configuration Debug
    -derivedDataPath "$DERIVED_DATA"
    ARCHS=arm64
    ONLY_ACTIVE_ARCH=YES
)
if [ -n "$JOBS" ]; then
    BUILD_ARGS+=(-jobs "$JOBS")
fi

BUILD_START="$(now_monotonic)"
set +e
xcodebuild "${BUILD_ARGS[@]}" >"$BUILD_LOG" 2>&1
BUILD_RC=$?
set -e
BUILD_END="$(now_monotonic)"
BUILD_SEC="$(elapsed_seconds "$BUILD_START" "$BUILD_END")"

if [ "$BUILD_RC" -ne 0 ]; then
    echo "ERROR: xcodebuild build-for-testing failed (exit $BUILD_RC, ${BUILD_SEC}s) — see $BUILD_LOG" >&2
    exit "$BUILD_RC"
fi

BUNDLE_PATH="$DERIVED_DATA/Build/Products/Debug/${BUNDLE}.xctest"
if [ ! -d "$BUNDLE_PATH" ]; then
    echo "ERROR: Built test bundle not found at $BUNDLE_PATH" >&2
    exit 1
fi

TEST_START="$(now_monotonic)"
set +e
xcrun xctest -XCTest "$SELECTOR" "$BUNDLE_PATH" >"$TEST_LOG" 2>&1
TEST_RC=$?
set -e
TEST_END="$(now_monotonic)"
TEST_SEC="$(elapsed_seconds "$TEST_START" "$TEST_END")"
TOTAL_SEC="$(elapsed_seconds "$TOTAL_START" "$TEST_END")"

PARSED="$(python3 - "$TEST_LOG" <<'PY'
import re, sys

log_path = sys.argv[1]
with open(log_path, "r", encoding="utf-8", errors="replace") as f:
    lines = f.readlines()

exec_re = re.compile(
    r"Executed\s+(\d+)\s+tests?,\s+with\s+(?:(\d+)\s+tests?\s+skipped\s+and\s+)?(\d+)\s+failures?"
)
selected_re = re.compile(r"Test Suite 'Selected tests'\s+(passed|failed)")
case_re = re.compile(r"Test Case '.*'\s+(passed|failed|skipped)\b")

selected_counts = None
last_counts = None
passed_cases = 0
failed_cases = 0
skipped_cases = 0

for idx, line in enumerate(lines):
    cm = case_re.search(line)
    if cm:
        outcome = cm.group(1)
        if outcome == "passed":
            passed_cases += 1
        elif outcome == "failed":
            failed_cases += 1
        elif outcome == "skipped":
            skipped_cases += 1

    m = exec_re.search(line)
    if m:
        last_counts = (int(m.group(1)), int(m.group(2) or 0), int(m.group(3)))

    if selected_re.search(line):
        for follow in lines[idx + 1 : idx + 4]:
            fm = exec_re.search(follow)
            if fm:
                selected_counts = (int(fm.group(1)), int(fm.group(2) or 0), int(fm.group(3)))
                break

if selected_counts is not None:
    executed, skipped, failed = selected_counts
elif last_counts is not None:
    executed, skipped, failed = last_counts
else:
    executed, skipped, failed = -1, 0, -1

print(f"{executed} {skipped} {failed} {passed_cases} {failed_cases} {skipped_cases}")
PY
)"

read -r EXECUTED SKIPPED FAILED PASSED_CASES FAILED_CASES SKIPPED_CASES <<< "$PARSED"

if [ "$TEST_RC" -ne 0 ]; then
    if [ "$EXECUTED" -ge 0 ]; then
        echo "FAIL: $SELECTOR — $EXECUTED test(s), $FAILED failure(s), $SKIPPED skipped (exit $TEST_RC, build ${BUILD_SEC}s, test ${TEST_SEC}s, total ${TOTAL_SEC}s) — see $TEST_LOG" >&2
    else
        echo "FAIL: $SELECTOR (exit $TEST_RC, build ${BUILD_SEC}s, test ${TEST_SEC}s, total ${TOTAL_SEC}s) — see $TEST_LOG" >&2
    fi
    exit "$TEST_RC"
fi

if [ "$EXECUTED" -lt 0 ]; then
    echo "ERROR: Could not parse XCTest execution summary for '$SELECTOR' — see $TEST_LOG" >&2
    exit 1
fi

TOTAL_CASES=$((PASSED_CASES + FAILED_CASES + SKIPPED_CASES))
if [ "$EXECUTED" -eq 0 ] || [ "$TOTAL_CASES" -eq 0 ]; then
    echo "ERROR: No tests matched selector '$SELECTOR' (Executed $EXECUTED tests) — see $TEST_LOG" >&2
    exit 2
fi

if [ "$FAILED" -gt 0 ] || [ "$FAILED_CASES" -gt 0 ]; then
    echo "FAIL: $SELECTOR — $EXECUTED test(s), $FAILED failure(s), $SKIPPED skipped (build ${BUILD_SEC}s, test ${TEST_SEC}s, total ${TOTAL_SEC}s) — see $TEST_LOG" >&2
    exit 1
fi

if [ "$PASSED_CASES" -eq 0 ] || [ "$SKIPPED" -ge "$EXECUTED" ]; then
    echo "FAIL (all skipped): $SELECTOR — $EXECUTED test(s) executed, $SKIPPED skipped, 0 passed (build ${BUILD_SEC}s, test ${TEST_SEC}s, total ${TOTAL_SEC}s) — see $TEST_LOG" >&2
    exit 3
fi

if [ "$SKIPPED" -gt 0 ]; then
    echo "PASS: $SELECTOR — $EXECUTED test(s) ($PASSED_CASES passed, $SKIPPED skipped, 0 failures; build ${BUILD_SEC}s, test ${TEST_SEC}s, total ${TOTAL_SEC}s)"
else
    echo "PASS: $SELECTOR — $EXECUTED test(s), 0 failures (build ${BUILD_SEC}s, test ${TEST_SEC}s, total ${TOTAL_SEC}s)"
fi
echo "Logs: $BUILD_LOG | $TEST_LOG"

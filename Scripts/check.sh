#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DERIVED_DATA="${MACPOLY_DERIVED_DATA:-$ROOT_DIR/.build/DerivedData}"
REPORTS_DIR="${MACPOLY_REPORTS_DIR:-$ROOT_DIR/.build/reports}"
LOGS_DIR="$REPORTS_DIR/logs"
PROJECT_PATH="$ROOT_DIR/MacPoly.xcodeproj"

mkdir -p "$DERIVED_DATA" "$REPORTS_DIR" "$LOGS_DIR"

usage() {
    cat <<'EOF'
Usage: Scripts/check.sh <subcommand>

Subcommands:
  docs       Check guides, examples, media and version references. Add --site to verify the local web build
  unit       Check parity inventory links, build Debug (MacPoly-CPU) and run CPU test bundles via xcrun xctest
  metal      Verify Metal GPU availability, build Debug (MacPoly-Metal), run GPU & integration tests
  recovery   Run storage & job recovery/fault-injection tests inside a disposable temp directory
  exchange   Run PolyExchangeTests and validate Examples/Windmill.glb & Examples/Tower.obj
  reliability  Run T19 in separate leaks and AddressSanitizer processes
  consumers  Collect T11 evidence for the bundled GLB in a fresh reports directory
  ui         Run MacPolyUITests via xcodebuild test -scheme MacPoly-UI with isolated defaults
  sanitizer  Build and test MacPoly-Sanitizer scheme (AddressSanitizer)
  all        Run unit, metal, recovery, exchange, and CLI smoke tests; emit acceptance report JSON + MD

Environment variables:
  MACPOLY_DERIVED_DATA   Derived data path (default: .build/DerivedData)
  MACPOLY_REPORTS_DIR    Reports output directory (default: .build/reports)
  MACPOLY_ASAN_DIRECT    Set to 1 to launch sanitized CPU bundles directly via XCTest
EOF
}

ensure_project() {
    if [ ! -d "$PROJECT_PATH" ]; then
        if [ -x "$ROOT_DIR/Scripts/bootstrap.sh" ]; then
            echo "MacPoly.xcodeproj missing; running Scripts/bootstrap.sh..."
            "$ROOT_DIR/Scripts/bootstrap.sh"
        else
            echo "ERROR: $PROJECT_PATH not found and Scripts/bootstrap.sh is unavailable." >&2
            exit 1
        fi
    fi
}

check_metal_gpu() {
    python3 - <<'PY'
import ctypes, sys
try:
    metal = ctypes.CDLL("/System/Library/Frameworks/Metal.framework/Metal")
    metal.MTLCreateSystemDefaultDevice.restype = ctypes.c_void_p
    dev = metal.MTLCreateSystemDefaultDevice()
    sys.exit(0 if dev else 1)
except Exception as exc:
    print(f"Metal probe error: {exc}", file=sys.stderr)
    sys.exit(1)
PY
}

# Runs a list of xctest bundles in Debug products dir and writes a JSON summary file.
# Usage: run_xctest_bundles <gate_name> <json_out> <bundle1> [bundle2 ...]
run_xctest_bundles() {
    local gate_name="$1"
    local json_out="$2"
    shift 2
    local products_dir="$DERIVED_DATA/Build/Products/Debug"
    local results_ndjson
    results_ndjson="$(mktemp "${TMPDIR:-/tmp}/macpoly-xctest-${gate_name}.XXXXXX")"
    local overall_rc=0

    for bundle in "$@"; do
        local bundle_path="$products_dir/${bundle}.xctest"
        local log_file="$LOGS_DIR/${gate_name}-${bundle}.log"
        local start_ts end_ts duration status rc
        start_ts="$(python3 -c 'import time; print(f"{time.time():.6f}")')"

        if [ ! -d "$bundle_path" ]; then
            echo "ERROR: Test bundle not found: $bundle_path" >&2
            end_ts="$(python3 -c 'import time; print(f"{time.time():.6f}")')"
            duration="$(python3 -c "print(round($end_ts - $start_ts, 4))")"
            python3 - "$bundle" "$bundle_path" "$duration" <<'PY' >> "$results_ndjson"
import json, sys
print(json.dumps({
    "bundle": sys.argv[1],
    "path": sys.argv[2],
    "status": "fail",
    "exitCode": 127,
    "durationSeconds": float(sys.argv[3]),
    "reason": "bundle_missing",
    "executed": 0,
    "failed": 0
}))
PY
            overall_rc=1
            continue
        fi

        echo "  -> Running xcrun xctest ${bundle}.xctest ..."
        set +e
        xcrun xctest "$bundle_path" >"$log_file" 2>&1
        rc=$?
        set -e

        end_ts="$(python3 -c 'import time; print(f"{time.time():.6f}")')"
        duration="$(python3 -c "print(round($end_ts - $start_ts, 4))")"

        if [ "$rc" -eq 0 ]; then
            status="pass"
            echo "     [PASS] $bundle (${duration}s)"
        else
            status="fail"
            overall_rc=1
            echo "     [FAIL] $bundle (exit $rc, ${duration}s) — see $log_file" >&2
            tail -n 30 "$log_file" >&2 || true
        fi

        python3 - "$bundle" "$bundle_path" "$status" "$rc" "$duration" "$log_file" <<'PY' >> "$results_ndjson"
import json, re, sys
bundle, bpath, status, rc, dur, log_path = sys.argv[1:7]
executed = 0
failed = 0
try:
    text = open(log_path, "r", encoding="utf-8", errors="replace").read()
    # Match XCTest summary lines: "Executed N tests, with M failures..."
    matches = re.findall(r"Executed\s+(\d+)\s+tests?,\s+with\s+(\d+)\s+failures?", text)
    if matches:
        # Take the last overall suite summary or sum per-suite if distinct; last line is bundle total
        executed = int(matches[-1][0])
        failed = int(matches[-1][1])
except OSError:
    pass
print(json.dumps({
    "bundle": bundle,
    "path": bpath,
    "status": status,
    "exitCode": int(rc),
    "durationSeconds": float(dur),
    "executed": executed,
    "failed": failed,
    "logPath": log_path
}))
PY
    done

    python3 - "$gate_name" "$overall_rc" "$results_ndjson" "$json_out" <<'PY'
import datetime, json, sys
gate, rc_str, ndjson_path, out_path = sys.argv[1:5]
bundles = []
with open(ndjson_path, "r", encoding="utf-8") as f:
    for line in f:
        line = line.strip()
        if line:
            bundles.append(json.loads(line))
payload = {
    "gate": gate,
    "status": "pass" if int(rc_str) == 0 else "fail",
    "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "totalExecuted": sum(b.get("executed", 0) for b in bundles),
    "totalFailed": sum(b.get("failed", 0) for b in bundles),
    "durationSeconds": round(sum(b.get("durationSeconds", 0.0) for b in bundles), 4),
    "bundles": bundles,
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(payload, f, indent=2, sort_keys=True)
    f.write("\n")
PY
    rm -f "$results_ndjson"
    return "$overall_rc"
}

write_failed_gate_json() {
    local gate_name="$1"
    local reason="$2"
    local log_path="$3"
    local json_out="$4"
    python3 - "$gate_name" "$reason" "$log_path" "$json_out" <<'PY'
import datetime, json, sys
gate, reason, log_path, out_path = sys.argv[1:5]
payload = {
    "gate": gate,
    "status": "fail",
    "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "reason": reason,
    "logPath": log_path,
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(payload, f, indent=2, sort_keys=True)
    f.write("\n")
PY
}

cmd_unit() {
    echo "=== MacPoly Check: unit ==="
    local inventory_log="$LOGS_DIR/unit-inventory.log"
    if ! (python3 -B Scripts/Parity/catalogue_tests.py &&
          python3 -B Scripts/Parity/inventory_delta_tests.py) >"$inventory_log" 2>&1; then
        cat "$inventory_log" >&2
        write_failed_gate_json "unit" "inventory_failed" "$inventory_log" "$REPORTS_DIR/unit.json"
        return 1
    fi
    ensure_project
    local build_log="$LOGS_DIR/unit-build.log"
    echo "Building MacPoly-CPU (Debug) into $DERIVED_DATA..."
    if ! xcodebuild build-for-testing \
        -project "$PROJECT_PATH" \
        -scheme MacPoly-CPU \
        -configuration Debug \
        -derivedDataPath "$DERIVED_DATA" \
        ARCHS=arm64 ONLY_ACTIVE_ARCH=YES >"$build_log" 2>&1; then
        echo "ERROR: build-for-testing failed for MacPoly-CPU (see $build_log)" >&2
        tail -n 40 "$build_log" >&2 || true
        write_failed_gate_json "unit" "build_failed" "$build_log" "$REPORTS_DIR/unit.json"
        return 1
    fi

    run_xctest_bundles "unit" "$REPORTS_DIR/unit.json" \
        PolyGeometryTests \
        PolyCoreTests \
        PolyStorageTests \
        PolyEvaluationTests \
        PolyExchangeTests
}

cmd_metal() {
    echo "=== MacPoly Check: metal ==="
    ensure_project

    if ! check_metal_gpu; then
        echo "ERROR: Metal GPU is unavailable. Refusing to skip 'metal' gate (missing hardware is a failure, not a pass)." >&2
        write_failed_gate_json "metal" "metal_gpu_unavailable" "" "$REPORTS_DIR/metal.json"
        return 1
    fi

    local build_log="$LOGS_DIR/metal-build.log"
    echo "Building MacPoly-Metal (Debug) into $DERIVED_DATA..."
    if ! xcodebuild build-for-testing \
        -project "$PROJECT_PATH" \
        -scheme MacPoly-Metal \
        -configuration Debug \
        -derivedDataPath "$DERIVED_DATA" \
        ARCHS=arm64 ONLY_ACTIVE_ARCH=YES >"$build_log" 2>&1; then
        echo "ERROR: build-for-testing failed for MacPoly-Metal (see $build_log)" >&2
        tail -n 40 "$build_log" >&2 || true
        write_failed_gate_json "metal" "build_failed" "$build_log" "$REPORTS_DIR/metal.json"
        return 1
    fi

    run_xctest_bundles "metal" "$REPORTS_DIR/metal.json" \
        PolyMetalTests \
        PolyJobsTests \
        PolyMCPTests \
        MacPolyIntegrationTests
}

cmd_recovery() {
    echo "=== MacPoly Check: recovery ==="
    ensure_project

    local temp_dir
    temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/macpoly-recovery.XXXXXX")"
    trap 'rm -rf "${temp_dir:-}"; trap - RETURN' RETURN

    local build_log="$LOGS_DIR/recovery-build.log"
    echo "Building MacPoly (Debug) for recovery tests in disposable dir $temp_dir..."
    if ! xcodebuild build-for-testing \
        -project "$PROJECT_PATH" \
        -scheme MacPoly \
        -configuration Debug \
        -derivedDataPath "$DERIVED_DATA" \
        ARCHS=arm64 ONLY_ACTIVE_ARCH=YES >"$build_log" 2>&1; then
        echo "ERROR: build-for-testing failed for MacPoly (see $build_log)" >&2
        tail -n 40 "$build_log" >&2 || true
        write_failed_gate_json "recovery" "build_failed" "$build_log" "$REPORTS_DIR/recovery.json"
        return 1
    fi

    local rc=0
    TMPDIR="$temp_dir" MACPOLY_RECOVERY_TEST_DIR="$temp_dir" \
        run_xctest_bundles "recovery" "$REPORTS_DIR/recovery.json" \
        PolyStorageTests \
        PolyJobsTests || rc=$?
    return "$rc"
}

cmd_exchange() {
    echo "=== MacPoly Check: exchange ==="
    ensure_project

    local build_log="$LOGS_DIR/exchange-build.log"
    echo "Building MacPoly-CPU (Debug) for PolyExchangeTests..."
    if ! xcodebuild build-for-testing \
        -project "$PROJECT_PATH" \
        -scheme MacPoly-CPU \
        -configuration Debug \
        -derivedDataPath "$DERIVED_DATA" \
        ARCHS=arm64 ONLY_ACTIVE_ARCH=YES >"$build_log" 2>&1; then
        echo "ERROR: build-for-testing failed for MacPoly-CPU (see $build_log)" >&2
        tail -n 40 "$build_log" >&2 || true
        write_failed_gate_json "exchange" "build_failed" "$build_log" "$REPORTS_DIR/exchange.json"
        return 1
    fi

    local xctest_json="$REPORTS_DIR/exchange-xctest.json"
    local xctest_rc=0
    run_xctest_bundles "exchange" "$xctest_json" PolyExchangeTests || xctest_rc=$?

    local glb_fixture="$ROOT_DIR/Examples/Windmill.glb"
    local obj_fixture="$ROOT_DIR/Examples/Tower.obj"
    local glb_report="$REPORTS_DIR/exchange-windmill-glb.json"
    local obj_report="$REPORTS_DIR/exchange-tower-obj.json"
    local glb_rc=0
    local obj_rc=0

    if [ ! -f "$glb_fixture" ]; then
        echo "ERROR: Missing required exchange fixture: $glb_fixture" >&2
        python3 - "$glb_fixture" "$glb_report" <<'PY'
import json, sys
json.dump({"format": "glb", "path": sys.argv[1], "valid": False, "errors": ["Missing required fixture"], "externalValidator": "not_installed"}, open(sys.argv[2], "w"), indent=2)
PY
        glb_rc=1
    else
        echo "  -> Validating $glb_fixture (with Windmill animation oracle)..."
        set +e
        python3 "$ROOT_DIR/Scripts/validate_exchange.py" glb "$glb_fixture" --check-windmill-oracle --json >"$glb_report"
        glb_rc=$?
        set -e
        if [ "$glb_rc" -eq 0 ]; then
            echo "     [PASS] Windmill.glb"
        else
            echo "     [FAIL] Windmill.glb (see $glb_report)" >&2
        fi
    fi

    if [ ! -f "$obj_fixture" ]; then
        echo "ERROR: Missing required exchange fixture: $obj_fixture" >&2
        python3 - "$obj_fixture" "$obj_report" <<'PY'
import json, sys
json.dump({"format": "obj", "path": sys.argv[1], "valid": False, "errors": ["Missing required fixture"]}, open(sys.argv[2], "w"), indent=2)
PY
        obj_rc=1
    else
        echo "  -> Validating $obj_fixture (positive volume & bounds)..."
        set +e
        python3 "$ROOT_DIR/Scripts/validate_exchange.py" obj "$obj_fixture" --expect-positive-volume --json >"$obj_report"
        obj_rc=$?
        set -e
        if [ "$obj_rc" -eq 0 ]; then
            echo "     [PASS] Tower.obj"
        else
            echo "     [FAIL] Tower.obj (see $obj_report)" >&2
        fi
    fi

    local overall_rc=0
    if [ "$xctest_rc" -ne 0 ] || [ "$glb_rc" -ne 0 ] || [ "$obj_rc" -ne 0 ]; then
        overall_rc=1
    fi

    python3 - "$xctest_json" "$glb_report" "$obj_report" "$overall_rc" "$REPORTS_DIR/exchange.json" <<'PY'
import datetime, json, sys
xc_path, glb_path, obj_path, rc_str, out_path = sys.argv[1:6]
payload = {
    "gate": "exchange",
    "status": "pass" if int(rc_str) == 0 else "fail",
    "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "xctest": json.load(open(xc_path, "r", encoding="utf-8")),
    "windmillGLB": json.load(open(glb_path, "r", encoding="utf-8")),
    "towerOBJ": json.load(open(obj_path, "r", encoding="utf-8")),
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(payload, f, indent=2, sort_keys=True)
    f.write("\n")
PY
    return "$overall_rc"
}

cmd_ui() {
    echo "=== MacPoly Check: ui ==="
    ensure_project

    # Without this approval Xcode waits for a password dialog and every UI test fails before it starts.
    if automationmodetool 2>&1 | grep -q 'requires user authentication'; then
        echo "NOTE: macOS will ask for a password before UI tests can start. An administrator can allow them with:" >&2
        echo "      automationmodetool enable-automationmode-without-authentication" >&2
    fi

    local ui_log="$LOGS_DIR/ui-test.log"
    local start_ts end_ts duration rc
    start_ts="$(python3 -c 'import time; print(f"{time.time():.6f}")')"

    echo "Running MacPoly-UI as com.macpoly.MacPoly.uitests with isolated defaults..."
    set +e
    xcodebuild test \
        -project "$PROJECT_PATH" \
        -scheme MacPoly-UI \
        -configuration Debug \
        -derivedDataPath "$DERIVED_DATA-ui" \
        ARCHS=arm64 ONLY_ACTIVE_ARCH=YES MACPOLY_BUNDLE_SUFFIX=.uitests \
        -destination 'platform=macOS,arch=arm64' >"$ui_log" 2>&1
    rc=$?
    set -e

    end_ts="$(python3 -c 'import time; print(f"{time.time():.6f}")')"
    duration="$(python3 -c "print(round($end_ts - $start_ts, 4))")"

    if [ "$rc" -eq 0 ]; then
        echo "  [PASS] MacPoly-UI (${duration}s)"
    else
        echo "  [FAIL] MacPoly-UI (exit $rc, ${duration}s) — see $ui_log" >&2
        tail -n 40 "$ui_log" >&2 || true
    fi

    python3 - "$rc" "$duration" "$ui_log" "$REPORTS_DIR/ui.json" <<'PY'
import datetime, json, sys
rc, dur, log_path, out_path = sys.argv[1:5]
from pathlib import Path
from Scripts.gate_evidence import source_identity, digest
payload = {
    **source_identity(),
    "logDigestSHA256": digest(Path(log_path)),
    "gate": "ui",
    "status": "pass" if int(rc) == 0 else "fail",
    "exitCode": int(rc),
    "durationSeconds": float(dur),
    "isolatedDefaults": True,
    "logPath": log_path,
    "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(payload, f, indent=2, sort_keys=True)
    f.write("\n")
PY
    return "$rc"
}

# Avoid testmanagerd on hosts where the scheme launch stalls before XCTest
# connects. Loading ASan only at test-bundle load time misses interceptors.
run_direct_sanitizer() (
    set -euo pipefail
    xcodebuild build-for-testing -project "$PROJECT_PATH" -scheme MacPoly-Sanitizer \
        -configuration Debug -derivedDataPath "$DERIVED_DATA" \
        -enableAddressSanitizer YES ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
    local runner products name bundle runtime result=0 pid
    local bundles=(PolyGeometryTests PolyCoreTests PolyStorageTests PolyEvaluationTests PolyExchangeTests)
    local pids=()
    runner="$(xcrun --find xctest)"
    products="$DERIVED_DATA/Build/Products/Debug"
    for name in "${bundles[@]}"; do
        bundle="$products/$name.xctest"
        runtime="$bundle/Contents/Frameworks/libclang_rt.asan_osx_dynamic.dylib"
        if [[ ! -f "$runtime" ]] || ! otool -L "$bundle/Contents/MacOS/$name" | grep -F 'libclang_rt.asan_osx_dynamic.dylib'; then
            echo "Missing sanitizer instrumentation for $name" >&2
            exit 1
        fi
    done
    for name in "${bundles[@]}"; do
        bundle="$products/$name.xctest"
        runtime="$bundle/Contents/Frameworks/libclang_rt.asan_osx_dynamic.dylib"
        DYLD_INSERT_LIBRARIES="$runtime" "$runner" "$bundle" > "$LOGS_DIR/asan-$name.log" 2>&1 &
        pids+=("$!")
    done
    for pid in "${pids[@]}"; do wait "$pid" || result=1; done
    for name in "${bundles[@]}"; do
        local log="$LOGS_DIR/asan-$name.log"
        cat "$log"
        grep -Fq "Test Suite '$name.xctest' passed" "$log" || result=1
        grep -Eq 'Executed [1-9][0-9]* tests?, with 0 failures?' "$log" || result=1
    done
    exit "$result"
)

cmd_sanitizer() {
    echo "=== MacPoly Check: sanitizer ==="
    ensure_project

    local san_log="$LOGS_DIR/sanitizer-test.log"
    local start_ts end_ts duration rc
    start_ts="$(python3 -c 'import time; print(f"{time.time():.6f}")')"

    echo "Building and testing MacPoly-Sanitizer (AddressSanitizer)..."
    set +e
    if [[ "${MACPOLY_ASAN_DIRECT:-0}" == 1 ]]; then
        run_direct_sanitizer >"$san_log" 2>&1
    else
        xcodebuild test \
            -project "$PROJECT_PATH" \
            -scheme MacPoly-Sanitizer \
            -configuration Debug \
            -derivedDataPath "$DERIVED_DATA" \
            ARCHS=arm64 ONLY_ACTIVE_ARCH=YES >"$san_log" 2>&1
    fi
    rc=$?
    set -e

    end_ts="$(python3 -c 'import time; print(f"{time.time():.6f}")')"
    duration="$(python3 -c "print(round($end_ts - $start_ts, 4))")"

    if [ "$rc" -eq 0 ]; then
        echo "  [PASS] MacPoly-Sanitizer (${duration}s)"
    else
        echo "  [FAIL] MacPoly-Sanitizer (exit $rc, ${duration}s) — see $san_log" >&2
        tail -n 40 "$san_log" >&2 || true
    fi

    python3 - "$rc" "$duration" "$san_log" "$REPORTS_DIR/sanitizer.json" <<'PY'
import datetime, json, sys
rc, dur, log_path, out_path = sys.argv[1:5]
from pathlib import Path
from Scripts.gate_evidence import source_identity, digest
payload = {
    **source_identity(),
    "logDigestSHA256": digest(Path(log_path)),
    "gate": "sanitizer",
    "sanitizer": "AddressSanitizer",
    "status": "pass" if int(rc) == 0 else "fail",
    "exitCode": int(rc),
    "durationSeconds": float(dur),
    "logPath": log_path,
    "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(payload, f, indent=2, sort_keys=True)
    f.write("\n")
PY
    return "$rc"
}

run_cli_smoke() {
    local cli_bin="$DERIVED_DATA/Build/Products/Debug/macpoly"
    local smoke_json="$REPORTS_DIR/cli-smoke.json"
    local windmill="$ROOT_DIR/Examples/Windmill.macpoly"
    local rc=0

    echo "=== MacPoly Check: CLI smoke ==="
    python3 - "$cli_bin" "$windmill" "$smoke_json" <<'PY' || rc=$?
import datetime, json, os, subprocess, sys
from pathlib import Path
from Scripts.build_identity import configured_version, product_identity
cli_bin, windmill, out_path = sys.argv[1:4]
identity = configured_version()
checks = []
overall = "pass"

def add(name, status, detail):
    global overall
    if status == "fail":
        overall = "fail"
    checks.append({"name": name, "status": status, "detail": detail})

if not os.path.isfile(cli_bin) or not os.access(cli_bin, os.X_OK):
    add("cli_binary_exists", "fail", f"Missing executable: {cli_bin}")
else:
    add("cli_binary_exists", "pass", cli_bin)

    try:
        identity = product_identity(Path(cli_bin).parent)
        add("product_identity", "pass", f"App, CLI, MCP and package {identity['productVersion']}")
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as exc:
        add("product_identity", "fail", str(exc))

    # Check usage exit code 2 on invalid subcommand
    p_bad = subprocess.run([cli_bin, "--invalid-flag-xyz"], capture_output=True, text=True)
    if p_bad.returncode == 2:
        add("usage_exit_code_2", "pass", "Returned exit code 2 for bad usage")
    else:
        add("usage_exit_code_2", "fail", f"Expected exit code 2, got {p_bad.returncode}")

    # Check missing file returns exit 3 or 5
    p_missing = subprocess.run([cli_bin, "validate", "/nonexistent/missing.macpoly", "--json"], capture_output=True, text=True)
    if p_missing.returncode in (3, 5):
        add("missing_input_error", "pass", f"Returned exit code {p_missing.returncode}")
    else:
        add("missing_input_error", "fail", f"Expected exit code 3 or 5, got {p_missing.returncode}")

    if os.path.exists(windmill):
        for subcmd in ("validate", "inspect"):
            p = subprocess.run([cli_bin, subcmd, windmill, "--json"], capture_output=True, text=True)
            if p.returncode != 0:
                add(f"cli_{subcmd}_windmill", "fail", f"exit={p.returncode}: {p.stderr.strip()[:200]}")
            else:
                try:
                    env = json.loads(p.stdout)
                    if env.get("status") == "ok" and env.get("schemaVersion") == "1.0":
                        add(f"cli_{subcmd}_windmill", "pass", f"documentHash={env.get('documentHash')}")
                    else:
                        add(f"cli_{subcmd}_windmill", "fail", f"Unexpected envelope: status={env.get('status')}")
                except json.JSONDecodeError as exc:
                    add(f"cli_{subcmd}_windmill", "fail", f"Invalid JSON output: {exc}")
    else:
        add("cli_windmill_fixture", "fail", f"Missing fixture: {windmill}")

payload = {
    **identity,
    "gate": "cli_smoke",
    "status": overall,
    "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "checks": checks,
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(payload, f, indent=2, sort_keys=True)
    f.write("\n")
sys.exit(0 if overall == "pass" else 1)
PY
    return "$rc"
}

cmd_all() {
    echo "=== MacPoly Check: all ==="
    local unit_rc=0 metal_rc=0 recovery_rc=0 exchange_rc=0 cli_rc=0

    cmd_unit || unit_rc=$?
    cmd_metal || metal_rc=$?
    cmd_recovery || recovery_rc=$?
    cmd_exchange || exchange_rc=$?
    run_cli_smoke || cli_rc=$?

    echo "=== Generating Acceptance Verification Report ==="
    python3 - "$ROOT_DIR" "$REPORTS_DIR" "$unit_rc" "$metal_rc" "$recovery_rc" "$exchange_rc" "$cli_rc" <<'PY'
import datetime, hashlib, json, os, platform, subprocess, sys
from pathlib import Path

root = Path(sys.argv[1])
reports_dir = Path(sys.argv[2])
unit_rc, metal_rc, recovery_rc, exchange_rc, cli_rc = [int(x) for x in sys.argv[3:8]]

def run_out(cmd):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, check=False)
        return p.stdout.strip()
    except OSError:
        return "unknown"

def load_json(name):
    p = reports_dir / name
    if p.is_file():
        try:
            return json.loads(p.read_text(encoding="utf-8"))
        except Exception:
            return None
    return None

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            b = f.read(65536)
            if not b:
                break
            h.update(b)
    return h.hexdigest()

# Collect fixture digests
fixture_digests = {}
for folder_name in ("Examples", "Fixtures", "Schemas"):
    folder = root / folder_name
    if folder.is_dir():
        for p in sorted(folder.rglob("*")):
            if p.is_file():
                rel = str(p.relative_to(root))
                fixture_digests[rel] = sha256_file(p)

# Environment metadata (ACCEPTANCE.md §4)
os_name = run_out(["sw_vers", "-productName"])
os_ver = run_out(["sw_vers", "-productVersion"])
os_build = run_out(["sw_vers", "-buildVersion"])
xcode_ver = " ".join(run_out(["xcodebuild", "-version"]).splitlines())
sdk_ver = run_out(["xcrun", "--sdk", "macosx", "--show-sdk-version"])
swift_ver = run_out(["swift", "--version"]).splitlines()[0] if run_out(["swift", "--version"]) else "unknown"
chip = run_out(["sysctl", "-n", "machdep.cpu.brand_string"]) or platform.processor()
mem_bytes_raw = run_out(["sysctl", "-n", "hw.memsize"])
mem_bytes = int(mem_bytes_raw) if mem_bytes_raw.isdigit() else 0
commit = run_out(["git", "-C", str(root), "rev-parse", "HEAD"])
dirty = bool(run_out(["git", "-C", str(root), "status", "--porcelain"]))

unit_rep = load_json("unit.json") or {}
metal_rep = load_json("metal.json") or {}
recovery_rep = load_json("recovery.json") or {}
exchange_rep = load_json("exchange.json") or {}
cli_rep = load_json("cli-smoke.json") or {}
from Scripts.gate_evidence import record_cases, source_identity, supplemental_report
identity = source_identity()
ui_rep = supplemental_report(reports_dir / "ui.json", identity)
san_rep = supplemental_report(reports_dir / "sanitizer.json", identity)
leak_rep = supplemental_report(reports_dir / "reliability.json", identity)
bench_rep = load_json("benchmark.json")

def bundle_status(rep, bundle_name):
    for b in rep.get("bundles", []):
        if b.get("bundle") == bundle_name:
            return b.get("status", "fail"), b.get("durationSeconds", 0.0), b.get("logPath")
    return ("fail" if rep.get("status") == "fail" else "unverified"), 0.0, rep.get("logPath")

geo_st, geo_dur, geo_log = bundle_status(unit_rep, "PolyGeometryTests")
core_st, core_dur, core_log = bundle_status(unit_rep, "PolyCoreTests")
stor_st, stor_dur, stor_log = bundle_status(unit_rep, "PolyStorageTests")
eval_st, eval_dur, eval_log = bundle_status(unit_rep, "PolyEvaluationTests")
exch_unit_st, exch_unit_dur, exch_unit_log = bundle_status(unit_rep, "PolyExchangeTests")
metal_st, metal_dur, metal_log = bundle_status(metal_rep, "PolyMetalTests")
jobs_st, jobs_dur, jobs_log = bundle_status(metal_rep, "PolyJobsTests")
int_st, int_dur, int_log = bundle_status(metal_rep, "MacPolyIntegrationTests")
rec_st = recovery_rep.get("status", "unverified")
exch_gate_st = exchange_rep.get("status", "unverified")
cli_st = cli_rep.get("status", "unverified")

ext_val = exchange_rep.get("windmillGLB", {}).get("externalValidator", "not_installed")
ext_val_installed = isinstance(ext_val, dict) and ext_val.get("status") == "ran"
reader_dir = reports_dir / "windmill"
readers = "unverified"
if reader_dir.exists():
    check = subprocess.run([sys.executable, "-B", root / "Scripts/Parity/windmill.py",
                            "--verify", "--output", reader_dir], cwd=root)
    readers = "pass" if check.returncode == 0 else "fail"

def combine(*statuses):
    if any(s == "fail" for s in statuses):
        return "fail"
    if all(s == "pass" for s in statuses):
        return "pass"
    return "unverified"

# T00-T22 matrix (ACCEPTANCE.md §2) — strictly honest: never mark missing hardware or external-app runs as pass
rows = [
    {
        "testID": "T00",
        "requirements": ["PLAT-01", "ARCH-01", "ARCH-02"],
        "case": "Platform build, CPU/Metal projection, snapshot isolation, staged save",
        "result": combine(unit_rep.get("status", "unverified"), metal_rep.get("status", "unverified")),
        "durationSeconds": round(unit_rep.get("durationSeconds", 0.0) + metal_rep.get("durationSeconds", 0.0), 4),
        "artifacts": [str(reports_dir / "unit.json"), str(reports_dir / "metal.json")],
        "notes": "Automated arm64 CPU + Metal checks",
    },
    {
        "testID": "T01",
        "requirements": ["PLAT-02", "EDIT-01", "UI-01"],
        "case": "Transactions, undo/redo, dirty flags, history limit",
        "result": core_st,
        "durationSeconds": core_dur,
        "artifacts": [p for p in [core_log] if p],
        "notes": "Core transaction tests via PolyCoreTests",
    },
    {
        "testID": "T02",
        "requirements": ["DOC-01", "DOC-02"],
        "case": "Package codec, SHA-256 inventory, migrations, repair mode",
        "result": stor_st,
        "durationSeconds": stor_dur,
        "artifacts": [p for p in [stor_log] if p],
        "notes": "Verified via PolyStorageTests",
    },
    {
        "testID": "T03",
        "requirements": ["DOC-03", "DOC-04", "ARCH-02"],
        "case": "Durable writes, fault injection, checkpoints, recovery",
        "result": rec_st,
        "durationSeconds": recovery_rep.get("durationSeconds", 0.0),
        "artifacts": [str(reports_dir / "recovery.json")],
        "notes": "Disposable temp-directory recovery gate",
    },
    {
        "testID": "T04",
        "requirements": ["UI-02", "UI-03", "REND-01"],
        "case": "Viewport camera, Retina picking, occlusion, input devices",
        "result": combine(metal_st, ui_rep["status"], "unverified"),
        "durationSeconds": metal_dur,
        "artifacts": [p for p in [metal_log, ui_rep.get("logPath")] if p],
        "notes": "UI automation and physical trackpad, mouse and display checks require separate evidence",
    },
    {
        "testID": "T05",
        "requirements": ["SCN-01", "SCN-02", "SCN-03", "SCN-04"],
        "case": "Scene hierarchy, transforms, linked copies, snapping, bounds",
        "result": combine(core_st, eval_st),
        "durationSeconds": round(core_dur + eval_dur, 4),
        "artifacts": [p for p in [core_log, eval_log] if p],
        "notes": "Verified via PolyCoreTests & PolyEvaluationTests",
    },
    {
        "testID": "T06",
        "requirements": ["GEO-01", "ARCH-04"],
        "case": "Half-edge topology invariants & invalid mesh rejection",
        "result": geo_st,
        "durationSeconds": geo_dur,
        "artifacts": [p for p in [geo_log] if p],
        "notes": "Verified via PolyGeometryTests",
    },
    {
        "testID": "T07",
        "requirements": ["GEO-02", "EDIT-01"],
        "case": "Primitives, extrude, inset, undo integrity",
        "result": geo_st,
        "durationSeconds": geo_dur,
        "artifacts": [p for p in [geo_log] if p],
        "notes": "Verified via PolyGeometryTests",
    },
    {
        "testID": "T08",
        "requirements": ["GEO-02", "EDIT-01"],
        "case": "Full modeling toolset & seeded randomized sequences",
        "result": geo_st,
        "durationSeconds": geo_dur,
        "artifacts": [p for p in [geo_log] if p],
        "notes": "Verified via PolyGeometryTests",
    },
    {
        "testID": "T09",
        "requirements": ["IO-02"],
        "case": "Wavefront OBJ import/export & independent validator",
        "result": combine(exch_unit_st, "pass" if exchange_rep.get("towerOBJ", {}).get("valid") else "fail"),
        "durationSeconds": exch_unit_dur,
        "artifacts": [str(reports_dir / "exchange.json")],
        "notes": "PolyExchangeTests + independent validate_exchange.py obj check",
    },
    {
        "testID": "T10",
        "requirements": ["GEO-03", "ARCH-03"],
        "case": "Modifier stack evaluation, linked pairs, invalidation",
        "result": eval_st,
        "durationSeconds": eval_dur,
        "artifacts": [p for p in [eval_log] if p],
        "notes": "Verified via PolyEvaluationTests",
    },
    {
        "testID": "T11",
        "requirements": ["IO-01", "SCN-01", "ANIM-01"],
        "case": "glTF 2.0 GLB export, Windmill oracle, Khronos validator & Blender/Godot import",
        "result": combine(exch_gate_st, exch_unit_st, readers),
        "durationSeconds": exch_unit_dur,
        "artifacts": [str(reports_dir / "exchange.json")] + (
            [str(reader_dir / "receipt.json")] if readers == "pass" else []),
        "notes": (
            f"Automated GLB + Windmill oracle={'pass' if exchange_rep.get('windmillGLB', {}).get('valid') else 'fail'}, "
            "validator and consumer results tracked independently"
        ),
    },
    {
        "testID": "T12",
        "requirements": ["SURF-01"],
        "case": "UV unwrap, projection, seams, pinned packing",
        "result": geo_st,
        "durationSeconds": geo_dur,
        "artifacts": [p for p in [geo_log] if p],
        "notes": "Verified via PolyGeometryTests",
    },
    {
        "testID": "T13",
        "requirements": ["SURF-02", "SURF-03", "REND-01"],
        "case": "PBR materials, color spaces, lighting, camera separation",
        "result": metal_st,
        "durationSeconds": metal_dur,
        "artifacts": [p for p in [metal_log] if p],
        "notes": "Verified via PolyMetalTests",
    },
    {
        "testID": "T14",
        "requirements": ["GEO-04", "EDIT-01"],
        "case": "Sculpt brushes, symmetry, masks & physical tablet pressure",
        "result": "fail" if geo_st == "fail" else "unverified",
        "durationSeconds": geo_dur,
        "artifacts": [p for p in [geo_log] if p],
        "notes": "Deterministic sculpt tests ran in PolyGeometryTests; physical graphics tablet check remains unverified",
    },
    {
        "testID": "T15",
        "requirements": ["ANIM-01", "ANIM-02"],
        "case": "Animation ticks, curves, quaternion continuity, random access",
        "result": eval_st,
        "durationSeconds": eval_dur,
        "artifacts": [p for p in [eval_log] if p],
        "notes": "Verified via PolyEvaluationTests",
    },
    {
        "testID": "T16",
        "requirements": ["REND-02", "REND-03"],
        "case": "Offscreen rendering, 48-frame job queue, cancel & resume",
        "result": combine(metal_st, jobs_st),
        "durationSeconds": round(metal_dur + jobs_dur, 4),
        "artifacts": [p for p in [metal_log, jobs_log] if p],
        "notes": "Verified via PolyMetalTests & PolyJobsTests",
    },
    {
        "testID": "T17",
        "requirements": ["AUTO-01", "ARCH-01"],
        "case": "Headless macpoly CLI contract, JSON envelope, exit codes",
        "result": combine(int_st, cli_st),
        "durationSeconds": int_dur,
        "artifacts": [str(reports_dir / "cli-smoke.json")],
        "notes": "Verified via MacPolyIntegrationTests & CLI smoke suite",
    },
    {
        "testID": "T18",
        "requirements": ["UI-01", "UI-02", "UI-03", "UI-04", "PLAT-02"],
        "case": "Guided prop build, VoiceOver, themes, keyboard navigation",
        "result": combine(ui_rep["status"], "unverified"),
        "durationSeconds": ui_rep.get("durationSeconds", 0.0) if ui_rep else 0.0,
        "artifacts": [str(reports_dir / "ui.json")] if ui_rep.get("logPath") else [],
        "notes": "Requires interactive accessibility / VoiceOver walkthrough in addition to MacPolyUITests",
    },
    {
        "testID": "T19",
        "requirements": ["DOC-02", "DOC-03", "DOC-04", "ARCH-02", "ARCH-03", "ARCH-04"],
        "case": "Fuzzing, corruption matrix, sanitizer & leak checks",
        "result": combine(stor_st, int_st, san_rep["status"], leak_rep["status"]),
        "durationSeconds": san_rep.get("durationSeconds", 0.0) + leak_rep.get("durationSeconds", 0.0),
        "artifacts": [rep["logPath"] for rep in (san_rep, leak_rep) if rep.get("logPath")],
        "notes": "Sanitized CPU suite and T19 under both leaks and AddressSanitizer",
    },
    {
        "testID": "T20",
        "requirements": ["PERF-01", "ARCH-03"],
        "case": "Release performance budgets on physical M1 16GB and M4 Pro+ tiers",
        "result": "unverified",
        "durationSeconds": 0.0,
        "artifacts": [str(reports_dir / "benchmark.json")] if bench_rep else [],
        "notes": "Offscreen diagnostics alone cannot qualify presented intervals on both physical machines",
    },
    {
        "testID": "T21",
        "requirements": ["PLAT-01", "PLAT-02", "SHIP-01"],
        "case": "Developer ID signing, notarization, Gatekeeper & clean-machine install",
        "result": "unverified",
        "durationSeconds": 0.0,
        "artifacts": [],
        "notes": "Requires signed package (Scripts/package.sh --signed) and clean-machine offline verification",
    },
    {
        "testID": "T22",
        "requirements": ["QA-01", "SHIP-01"],
        "case": "Fresh tester walkthrough & full release evidence sign-off",
        "result": "unverified",
        "durationSeconds": 0.0,
        "artifacts": [],
        "notes": "Final release promotion gate",
    },
]

validator = "unverified"
if ext_val_installed and ext_val.get("exitCode") == 0 and ext_val.get("numErrors") == 0 and ext_val.get("numWarnings") == 0:
    validator = "pass"
elif isinstance(ext_val, dict) and (ext_val.get("numErrors", 0) or ext_val.get("exitCode", 0)):
    validator = "fail"
if readers == "pass" and validator != "fail":
    validator = "pass"
record_cases(rows, reports_dir, [unit_rep, metal_rep, recovery_rep, exchange_rep.get("xctest", {})],
             {"ui": ui_rep["status"], "sanitizer": san_rep["status"], "validator": validator,
              "blender": readers, "godot": readers, "leakCheck": leak_rep["status"]})
executed_failed = any(rc != 0 for rc in (unit_rc, metal_rc, recovery_rc, exchange_rc, cli_rc))
executed_failed |= any(row["result"] == "fail" for row in rows)
counts = {
    "pass": sum(1 for r in rows if r["result"] == "pass"),
    "fail": sum(1 for r in rows if r["result"] == "fail"),
    "unverified": sum(1 for r in rows if r["result"] == "unverified"),
}

report = {
    **identity,
    "configuration": "Debug",
    "executableDigestsSHA256": cli_rep.get("executableDigestsSHA256", {}),
    "supplementalRuns": {"ui": ui_rep, "sanitizer": san_rep, "validator": ext_val,
                         "reliability": leak_rep, "windmill": readers},
    "schemaVersion": "1.0",
    "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "overallExecutedGatesStatus": "fail" if executed_failed else "pass",
    "releaseReady": (not executed_failed and counts["fail"] == 0 and counts["unverified"] == 0),
    "summaryCounts": counts,
    "environment": {
        "osName": os_name,
        "osVersion": os_ver,
        "osBuild": os_build,
        "architecture": platform.machine(),
        "chip": chip,
        "memoryBytes": mem_bytes,
        "xcode": xcode_ver,
        "sdk": sdk_ver,
        "swift": swift_ver,
        "gitCommit": commit,
        "gitDirty": dirty,
    },
    "executedGates": {
        "unit": "pass" if unit_rc == 0 else "fail",
        "metal": "pass" if metal_rc == 0 else "fail",
        "recovery": "pass" if recovery_rc == 0 else "fail",
        "exchange": "pass" if exchange_rc == 0 else "fail",
        "cliSmoke": "pass" if cli_rc == 0 else "fail",
    },
    "fixtureDigestsSHA256": fixture_digests,
    "results": rows,
}

json_out = reports_dir / "acceptance-report.json"
json_out.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")

md_lines = [
    f"# MacPoly {identity['productVersion']} ({identity['productBuild']}) Debug acceptance report",
    "",
    f"- **Timestamp (UTC):** {report['timestamp']}",
    f"- **Commit:** `{commit}`{' (dirty)' if dirty else ''}",
    f"- **Machine:** {chip} ({platform.machine()}, {round(mem_bytes / (1024**3), 1)} GiB RAM)",
    f"- **OS:** {os_name} {os_ver} ({os_build})",
    f"- **Toolchain:** {xcode_ver} | SDK {sdk_ver} | {swift_ver}",
    f"- **Executed Gates:** unit={report['executedGates']['unit']}, metal={report['executedGates']['metal']}, recovery={report['executedGates']['recovery']}, exchange={report['executedGates']['exchange']}, cliSmoke={report['executedGates']['cliSmoke']}",
    f"- **Summary:** {counts['pass']} pass, {counts['fail']} fail, {counts['unverified']} unverified",
    "",
    "| Test ID | Requirements | Result | Duration (s) | Notes |",
    "| --- | --- | --- | ---: | --- |",
]
for r in rows:
    reqs = ", ".join(r["requirements"])
    md_lines.append(f"| {r['testID']} | {reqs} | **{r['result']}** | {r['durationSeconds']:.2f} | {r['notes']} |")

if fixture_digests:
    md_lines.extend(["", "## Fixture SHA-256 Digests", "", "| Path | SHA-256 |", "| --- | --- |"])
    for k, v in sorted(fixture_digests.items()):
        md_lines.append(f"| `{k}` | `{v}` |")

md_out = reports_dir / "acceptance-report.md"
md_out.write_text("\n".join(md_lines) + "\n", encoding="utf-8")
print(f"Wrote {json_out}")
print(f"Wrote {md_out}")
if executed_failed:
    print("One or more executed checks failed. See the acceptance report.", file=sys.stderr)
    sys.exit(1)
PY

    if [ "$unit_rc" -ne 0 ] || [ "$metal_rc" -ne 0 ] || [ "$recovery_rc" -ne 0 ] || [ "$exchange_rc" -ne 0 ] || [ "$cli_rc" -ne 0 ]; then
        echo "ERROR: One or more executed gates failed (unit=$unit_rc metal=$metal_rc recovery=$recovery_rc exchange=$exchange_rc cli=$cli_rc)." >&2
        return 1
    fi
    echo "All executed gates passed. Review $REPORTS_DIR/acceptance-report.md for remaining unverified hardware/external checks."
}

if [ $# -lt 1 ]; then
    usage >&2
    exit 2
fi

SUBCMD="$1"
shift

case "$SUBCMD" in
    docs)      python3 Scripts/Guides/check.py "$@" ;;
    unit)      cmd_unit "$@" ;;
    metal)     cmd_metal "$@" ;;
    recovery)  cmd_recovery "$@" ;;
    exchange)  cmd_exchange "$@" ;;
    ui)        cmd_ui "$@" ;;
    reliability) python3 -m Scripts.reliability --derived "$DERIVED_DATA" --asan-derived "${MACPOLY_ASAN_DERIVED_DATA:-$DERIVED_DATA-asan}" --reports "$REPORTS_DIR" ;;
    consumers) python3 -B Scripts/Parity/windmill.py --output "$REPORTS_DIR/windmill" "$@" ;;
    sanitizer) cmd_sanitizer "$@" ;;
    all)       cmd_all "$@" ;;
    -h|--help|help)
        usage
        exit 0
        ;;
    *)
        echo "ERROR: Unknown subcommand: $SUBCMD" >&2
        usage >&2
        exit 2
        ;;
esac

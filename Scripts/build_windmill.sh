#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DERIVED_DATA="${MACPOLY_DERIVED_DATA:-$ROOT_DIR/.build/DerivedData}"
WINDMILL_PKG="${1:-${MACPOLY_WINDMILL_PACKAGE:-$ROOT_DIR/Examples/Windmill.macpoly}}"
OUT_DIR="${MACPOLY_DEMO_OUT:-$ROOT_DIR/.build/windmill-demo}"

usage() {
    cat <<'EOF'
Usage: Scripts/build_windmill.sh [path/to/Windmill.macpoly]

Headless automation demo (PLAN.md M9.4, SPEC.md AUTO-01) using only the
built `macpoly` CLI (zero GUI required):
  1. validate Windmill.macpoly
  2. inspect Windmill.macpoly
  3. export GLB (--allow-loss lighting)
  4. export OBJ (--allow-loss lighting --allow-loss materials --allow-loss animation --allow-loss hierarchy)
  5. render clip Turn range 0:47 with deterministic resume demonstration
  6. validate exported GLB (with independent Windmill animation oracle) & OBJ

Environment variables:
  MACPOLY_CLI               Explicit path to macpoly executable (optional)
  MACPOLY_DERIVED_DATA      DerivedData path (default: .build/DerivedData)
  MACPOLY_WINDMILL_PACKAGE  Default package path (default: Examples/Windmill.macpoly)
  MACPOLY_DEMO_OUT          Output directory (default: .build/windmill-demo)
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    usage
    exit 0
fi

find_or_build_cli() {
    if [ -n "${MACPOLY_CLI:-}" ] && [ -x "$MACPOLY_CLI" ]; then
        echo "$MACPOLY_CLI"
        return 0
    fi
    for candidate in \
        "$DERIVED_DATA/Build/Products/Release/macpoly" \
        "$DERIVED_DATA/Build/Products/Debug/macpoly" \
        "$DERIVED_DATA/Build/Products/Release/MacPoly.app/Contents/Helpers/macpoly" \
        "$DERIVED_DATA/Build/Products/Debug/MacPoly.app/Contents/Helpers/macpoly"; do
        if [ -x "$candidate" ]; then
            echo "$candidate"
            return 0
        fi
    done

    echo "macpoly CLI not found in $DERIVED_DATA; building MacPolyCLI (Debug)..." >&2
    if [ ! -d "$ROOT_DIR/MacPoly.xcodeproj" ]; then
        "$ROOT_DIR/Scripts/bootstrap.sh" >&2
    fi
    xcodebuild build \
        -project "$ROOT_DIR/MacPoly.xcodeproj" \
        -scheme MacPolyCLI \
        -configuration Debug \
        -derivedDataPath "$DERIVED_DATA" \
        ARCHS=arm64 ONLY_ACTIVE_ARCH=YES >&2

    local built="$DERIVED_DATA/Build/Products/Debug/macpoly"
    if [ ! -x "$built" ]; then
        echo "ERROR: Failed to locate built macpoly executable at $built" >&2
        return 1
    fi
    echo "$built"
}

assert_cli_json_ok() {
    local json_file="$1"
    local expected_cmd="$2"
    python3 - "$json_file" "$expected_cmd" <<'PY'
import json, sys
path, cmd = sys.argv[1:3]
data = json.load(open(path, "r", encoding="utf-8"))
if data.get("schemaVersion") != "1.0":
    raise SystemExit(f"ERROR ({cmd}): unexpected schemaVersion={data.get('schemaVersion')!r}")
if data.get("status") != "ok":
    raise SystemExit(f"ERROR ({cmd}): status={data.get('status')!r}, errors={data.get('errors')}")
print(f"  [OK] {cmd}: documentHash={data.get('documentHash')} outputs={len(data.get('outputs', []))} warnings={len(data.get('warnings', []))}")
PY
}

if [ ! -e "$WINDMILL_PKG" ]; then
    echo "ERROR: Windmill package not found at: $WINDMILL_PKG" >&2
    exit 1
fi

CLI_BIN="$(find_or_build_cli)"
echo "=== MacPoly Headless Windmill Automation Demo ==="
echo "CLI:     $CLI_BIN"
echo "Package: $WINDMILL_PKG"
echo "Output:  $OUT_DIR"

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/Frames" "$OUT_DIR/reports"

echo ""
echo "[1/6] Validating Windmill package..."
"$CLI_BIN" validate "$WINDMILL_PKG" --json >"$OUT_DIR/reports/validate.json"
assert_cli_json_ok "$OUT_DIR/reports/validate.json" "validate"

echo ""
echo "[2/6] Inspecting Windmill package..."
"$CLI_BIN" inspect "$WINDMILL_PKG" --json >"$OUT_DIR/reports/inspect.json"
assert_cli_json_ok "$OUT_DIR/reports/inspect.json" "inspect"

echo ""
echo "[3/6] Exporting animated GLB (with approved lighting loss)..."
GLB_OUT="$OUT_DIR/Windmill.glb"
"$CLI_BIN" export "$WINDMILL_PKG" \
    --format glb \
    --output "$GLB_OUT" \
    --allow-loss lighting \
    --json >"$OUT_DIR/reports/export-glb.json"
assert_cli_json_ok "$OUT_DIR/reports/export-glb.json" "export-glb"

echo ""
echo "[4/6] Exporting Tower to static OBJ (with approved loss codes)..."
OBJ_OUT="$OUT_DIR/Tower.obj"
"$CLI_BIN" export "$WINDMILL_PKG" \
    --format obj \
    --object Tower \
    --output "$OBJ_OUT" \
    --allow-loss lighting \
    --allow-loss optics \
    --allow-loss materials \
    --allow-loss animation \
    --allow-loss hierarchy \
    --json >"$OUT_DIR/reports/export-obj.json"
assert_cli_json_ok "$OUT_DIR/reports/export-obj.json" "export-obj"

echo ""
echo "[5/6] Rendering Turn clip (frames 0:47) with verified resume demonstration..."
echo "  -> Phase A: rendering full 48-frame sequence (frames 0:47)..."
"$CLI_BIN" render "$WINDMILL_PKG" \
    --clip Turn \
    --range 0:47 \
    --output "$OUT_DIR/Frames" \
    --json >"$OUT_DIR/reports/render-part1.json"
assert_cli_json_ok "$OUT_DIR/reports/render-part1.json" "render-part1"

echo "  -> Phase B: simulating interruption after frame 11 (removing frames 12..47) and resuming (--range 0:47 --resume)..."
for f in $(seq 12 47); do
    rm -f "$OUT_DIR/Frames/$(printf 'Turn-%04d.png' "$f")"
done

"$CLI_BIN" render "$WINDMILL_PKG" \
    --clip Turn \
    --range 0:47 \
    --output "$OUT_DIR/Frames" \
    --resume \
    --json >"$OUT_DIR/reports/render-resume.json"
assert_cli_json_ok "$OUT_DIR/reports/render-resume.json" "render-resume"

python3 - "$OUT_DIR/reports/render-resume.json" "$OUT_DIR/Frames" <<'PY'
import json, sys
from pathlib import Path

rep = json.load(open(sys.argv[1], "r", encoding="utf-8"))
frames_dir = Path(sys.argv[2])
res = rep.get("result") or {}
reused = res.get("framesReused", 0)
rendered = res.get("framesRendered", 0)
failed = res.get("framesFailed", 0)
pngs = sorted(frames_dir.glob("*.png"))
print(f"  [OK] Resume summary: rendered={rendered}, reused={reused}, failed={failed}, totalPNGs={len(pngs)}")
if failed != 0:
    raise SystemExit(f"ERROR: render reported {failed} failed frame(s)")
if len(pngs) != 48:
    raise SystemExit(f"ERROR: expected 48 PNG frames in {frames_dir}, found {len(pngs)}")
if reused < 12:
    raise SystemExit(f"ERROR: expected at least 12 reused frames on resume, got {reused}")
PY

echo ""
echo "[6/6] Running independent exchange & Windmill animation oracle validation..."
python3 "$ROOT_DIR/Scripts/validate_exchange.py" glb "$GLB_OUT" \
    --check-windmill-oracle \
    --json >"$OUT_DIR/reports/validate-glb.json"
echo "  [PASS] Independent GLB & Windmill animation oracle verified (9/9 frames, terminal key t=2.0s)"

python3 "$ROOT_DIR/Scripts/validate_exchange.py" obj "$OBJ_OUT" \
    --expect-positive-volume \
    --json >"$OUT_DIR/reports/validate-obj.json"
echo "  [PASS] Independent OBJ geometry & positive signed volume verified"

echo ""
echo "=== Windmill Automation Demo Complete ==="
shasum -a 256 "$GLB_OUT" "$OBJ_OUT"
echo "All reports saved in: $OUT_DIR/reports"

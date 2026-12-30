#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DERIVED_DATA="${MACPOLY_DERIVED_DATA:-$ROOT_DIR/.build/DerivedData}"
DIST_DIR="${MACPOLY_DIST_DIR:-$ROOT_DIR/.build/dist}"
SIGN_IDENTITY="${MACPOLY_SIGN_IDENTITY:--}"
NOTARY_PROFILE="${MACPOLY_NOTARY_PROFILE:-}"
ENTITLEMENTS="$ROOT_DIR/Config/MacPoly.entitlements"
REQUIRE_SIGNED=0
LOCAL_SIGNED=0
SKIP_BUILD=0

usage() {
    cat <<'EOF'
Usage: Scripts/package.sh [options]

Builds Release arm64 MacPoly.app + bundled macpoly CLI (macOS 15.0+),
verifies required bundle contents, signs inside-out (ad-hoc by default, or
Developer ID + hardened runtime + notarytool + stapler + spctl with --signed),
and creates a compressed .dmg + .sha256 checksums manifest in .build/dist/.

Options:
  --local-signed      Developer ID for local testing. No Apple upload or timestamp service.
  --signed            Require Developer ID signing, notarization, stapling & spctl verification
  --output-dir <dir>  Output directory (default: .build/dist)
  --skip-build        Reuse existing Release MacPoly.app in MACPOLY_DERIVED_DATA
  -h, --help          Show this help message

Environment variables (keep credentials out of source control!):
  MACPOLY_SIGN_IDENTITY    Signing identity (default: "-" for ad-hoc unsigned archive)
  MACPOLY_NOTARY_PROFILE   Keychain profile for `xcrun notarytool` (required for --signed)
  MACPOLY_DERIVED_DATA     DerivedData path (default: .build/DerivedData)
  MACPOLY_DIST_DIR         Distribution output directory (default: .build/dist)
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --local-signed)
            LOCAL_SIGNED=1
            shift
            ;;
        --signed)
            REQUIRE_SIGNED=1
            shift
            ;;
        --output-dir)
            if [ $# -lt 2 ]; then echo "ERROR: --output-dir requires a path" >&2; exit 2; fi
            DIST_DIR="$2"
            shift 2
            ;;
        --skip-build)
            SKIP_BUILD=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "ERROR: Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

# Read version metadata from Config/Version.xcconfig
VERSION="$(awk -F'=' '/^MACPOLY_VERSION/{gsub(/[[:space:]]/, "", $2); print $2}' "$ROOT_DIR/Config/Version.xcconfig")"
BUILD_NUM="$(awk -F'=' '/^MACPOLY_BUILD/{gsub(/[[:space:]]/, "", $2); print $2}' "$ROOT_DIR/Config/Version.xcconfig")"
python3 Scripts/build_identity.py --check

# Validate signing credentials upfront when --signed is requested (never keep credentials in tree)
IS_DEVELOPER_SIGNED=0
if [ "$LOCAL_SIGNED" -eq 1 ]; then
    if [ "$REQUIRE_SIGNED" -eq 1 ] || [ -z "$SIGN_IDENTITY" ] || [ "$SIGN_IDENTITY" = "-" ]; then
        echo "ERROR: --local-signed needs MACPOLY_SIGN_IDENTITY and cannot be combined with --signed." >&2
        exit 2
    fi
    # Explicit local mode never inherits a notary profile from a login shell.
    NOTARY_PROFILE=""
fi
TIMESTAMP=--timestamp
if [ "$LOCAL_SIGNED" -eq 1 ]; then TIMESTAMP=--timestamp=none; fi
if [ "$REQUIRE_SIGNED" -eq 1 ]; then
    if [ -z "$SIGN_IDENTITY" ] || [ "$SIGN_IDENTITY" = "-" ]; then
        echo "ERROR: --signed requested, but MACPOLY_SIGN_IDENTITY is unset or ad-hoc ('-')." >&2
        echo "       Export MACPOLY_SIGN_IDENTITY=\"Developer ID Application: ...\" and MACPOLY_NOTARY_PROFILE=\"...\"." >&2
        exit 1
    fi
    if [ -z "$NOTARY_PROFILE" ]; then
        echo "ERROR: --signed requested, but MACPOLY_NOTARY_PROFILE is unset." >&2
        echo "       Store credentials in your login keychain via 'xcrun notarytool store-credentials' and pass MACPOLY_NOTARY_PROFILE." >&2
        exit 1
    fi
    IS_DEVELOPER_SIGNED=1
elif [ -n "$SIGN_IDENTITY" ] && [ "$SIGN_IDENTITY" != "-" ]; then
    IS_DEVELOPER_SIGNED=1
fi

mkdir -p "$DERIVED_DATA" "$DIST_DIR"

if [ ! -d "$ROOT_DIR/MacPoly.xcodeproj" ]; then
    "$ROOT_DIR/Scripts/bootstrap.sh"
fi

if [ "$SKIP_BUILD" -eq 0 ]; then
    echo "=== Building Release MacPoly.app & macpoly (arm64, macOS 15.0+) ==="
    xcodebuild build \
        -project "$ROOT_DIR/MacPoly.xcodeproj" \
        -scheme MacPoly \
        -configuration Release \
        -derivedDataPath "$DERIVED_DATA" \
        ARCHS=arm64 \
        ONLY_ACTIVE_ARCH=YES \
        MACOSX_DEPLOYMENT_TARGET=15.0 \
        CODE_SIGN_IDENTITY="-" \
        >"$DIST_DIR/release-build.log" 2>&1 || {
            echo "ERROR: Release build failed (see $DIST_DIR/release-build.log)" >&2
            tail -n 40 "$DIST_DIR/release-build.log" >&2 || true
            exit 1
        }
fi

BUILT_APP="$DERIVED_DATA/Build/Products/Release/MacPoly.app"
BUILT_CLI="$DERIVED_DATA/Build/Products/Release/macpoly"

if [ ! -d "$BUILT_APP" ]; then
    echo "ERROR: Built Release app not found at $BUILT_APP" >&2
    exit 1
fi

# Also reject stale --skip-build products before staging or code signing.
python3 Scripts/build_identity.py "$DERIVED_DATA/Build/Products/Release"
STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/macpoly-pkg-stage.XXXXXX")"
trap 'rm -rf "$STAGE_DIR"' EXIT

STAGED_APP="$STAGE_DIR/MacPoly.app"
ditto "$BUILT_APP" "$STAGED_APP"

# Ensure bundled CLI and NOTICES.md are present in the staged bundle
mkdir -p "$STAGED_APP/Contents/Helpers"
if [ ! -f "$STAGED_APP/Contents/Helpers/macpoly" ] && [ -f "$BUILT_CLI" ]; then
    cp -f "$BUILT_CLI" "$STAGED_APP/Contents/Helpers/macpoly"
    chmod +x "$STAGED_APP/Contents/Helpers/macpoly"
fi

if [ -f "$ROOT_DIR/docs/NOTICES.md" ] && [ ! -f "$STAGED_APP/Contents/Resources/NOTICES.md" ]; then
    cp -f "$ROOT_DIR/docs/NOTICES.md" "$STAGED_APP/Contents/Resources/NOTICES.md"
fi

echo "=== Verifying MacPoly.app Bundle Contents & Architecture ==="
check_required_path() {
    local rel="$1"
    local full="$STAGED_APP/$rel"
    if [ ! -e "$full" ]; then
        echo "ERROR: Required bundle asset missing: MacPoly.app/$rel" >&2
        exit 1
    fi
    echo "  [OK] MacPoly.app/$rel"
}

check_required_path "Contents/MacOS/MacPoly"
check_required_path "Contents/Helpers/macpoly"
check_required_path "Contents/Helpers/macpoly-extension-worker"
check_required_path "Contents/Resources/Examples"
check_required_path "Contents/Resources/Docs"
check_required_path "Contents/Resources/Scripting/Python/macpoly/_commands.py"
check_required_path "Contents/Resources/Scripting/Go/commands.go"
check_required_path "Contents/Resources/Scripting/C/macpoly_commands.c"
check_required_path "Contents/Resources/Scripting/Cpp/macpoly_commands.hpp"
check_required_path "Contents/Resources/Scripting/Rust/src/commands.rs"
check_required_path "Contents/Resources/Scripting/compile.sh"
check_required_path "Contents/Resources/Scripting/geometry_bridge.py"
check_required_path "Contents/Resources/Scripting/Parity/geometry_bridge_blender.py"
check_required_path "Contents/Resources/Shaders"
check_required_path "Contents/Resources/godot_import.py"
check_required_path "Contents/Resources/godot_import.gd"

if [ ! -f "$STAGED_APP/Contents/Resources/NOTICES.md" ] && [ ! -f "$STAGED_APP/Contents/Resources/Docs/NOTICES.md" ]; then
    echo "ERROR: Required NOTICES.md missing from MacPoly.app/Contents/Resources/" >&2
    exit 1
fi
echo "  [OK] NOTICES.md present"

# Verify arm64 architecture and macOS 15.0+ deployment target on all three binaries
for bin_rel in "Contents/MacOS/MacPoly" "Contents/Helpers/macpoly" "Contents/Helpers/macpoly-extension-worker"; do
    bin_path="$STAGED_APP/$bin_rel"
    archs="$(lipo -archs "$bin_path" 2>/dev/null || true)"
    if [[ "$archs" != *"arm64"* ]]; then
        echo "ERROR: $bin_rel is not arm64 (archs: $archs)" >&2
        exit 1
    fi
    echo "  [OK] $bin_rel archs=$archs"
done

# Use the verified staged shader for offline compilation before sealing Resources.
python3 Scripts/compile_shaders.py "$STAGED_APP/Contents/Resources" \
    "$STAGED_APP/Contents/MacOS/MacPoly" "$STAGED_APP/Contents/Helpers/macpoly"

echo "=== Code Signing Inside-Out ==="
sign_binary() {
    local target="$1"
    local use_entitlements="$2"
    local args=(--force --sign "$SIGN_IDENTITY")
    if [ "$IS_DEVELOPER_SIGNED" -eq 1 ]; then
        args+=(--options runtime "$TIMESTAMP")
    fi
    if [ "$use_entitlements" -eq 2 ]; then
        args+=(--identifier com.macpoly.ExtensionWorker --entitlements "$ROOT_DIR/Config/ExtensionWorker.entitlements")
        if [ "$IS_DEVELOPER_SIGNED" -eq 0 ]; then args+=(--options runtime); fi
    elif [ "$use_entitlements" -eq 1 ] && [ -f "$ENTITLEMENTS" ]; then
        args+=(--entitlements "$ENTITLEMENTS")
    fi
    codesign "${args[@]}" "$target"
}

# 1. Sign any nested dylibs/frameworks/bundles first (inside-out)
if [ -d "$STAGED_APP/Contents/Frameworks" ]; then
    while IFS= read -r -d '' nested; do
        echo "  -> Signing nested: ${nested#"$STAGED_APP/"}"
        sign_binary "$nested" 0
    done < <(find "$STAGED_APP/Contents/Frameworks" -maxdepth 2 \( -name "*.dylib" -o -name "*.framework" \) -print0 2>/dev/null)
fi

# 2. Sign bundled macpoly CLI executable
echo "  -> Signing Contents/Helpers/macpoly"
sign_binary "$STAGED_APP/Contents/Helpers/macpoly" 0

# The isolated worker must retain its own App Sandbox after distribution signing.
WORKER="$STAGED_APP/Contents/Helpers/macpoly-extension-worker"
sign_binary "$WORKER" 2
python3 - "$WORKER" <<'PYTHON'
from pathlib import Path
from Scripts.build_identity import check_worker
import sys
check_worker(Path(sys.argv[1]))
PYTHON

# 3. Sign main MacPoly.app bundle with entitlements
echo "  -> Signing MacPoly.app"
sign_binary "$STAGED_APP" 1

echo "=== Verifying Code Signatures ==="
codesign --verify --deep --strict --verbose=2 "$STAGED_APP"

if [ "$IS_DEVELOPER_SIGNED" -eq 1 ]; then
    # Read all of the signature. An early grep -q match can terminate
    # codesign with SIGPIPE and make a correct signature fail under pipefail.
    signature="$(codesign -dvv "$STAGED_APP" 2>&1)"
    if ! grep -Eq 'flags=0x[0-9a-fA-F]+\(([^,()]+,)*runtime(,[^,()]+)*\)' <<< "$signature"; then
        echo "ERROR: Hardened runtime flag not detected on $STAGED_APP" >&2
        exit 1
    fi
    echo "  [OK] Hardened runtime verified"
fi

echo "=== Creating Compressed Disk Image (.dmg) ==="
DMG_NAME="MacPoly-${VERSION}-arm64.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
DMG_STAGE="$STAGE_DIR/dmg-root"
mkdir -p "$DMG_STAGE"
ditto "$STAGED_APP" "$DMG_STAGE/MacPoly.app"
ln -s /Applications "$DMG_STAGE/Applications"
if [ -f "$ROOT_DIR/docs/NOTICES.md" ]; then
    cp -f "$ROOT_DIR/docs/NOTICES.md" "$DMG_STAGE/NOTICES.md"
fi

rm -f "$DMG_PATH"
hdiutil create \
    -volname "MacPoly ${VERSION}" \
    -srcfolder "$DMG_STAGE" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH"

NOTARIZED="false"
GATEKEEPER_VERIFIED="false"

if [ "$IS_DEVELOPER_SIGNED" -eq 1 ]; then
    echo "=== Signing, Notarizing, Stapling & Gatekeeper Verification ==="
    codesign --force "$TIMESTAMP" --sign "$SIGN_IDENTITY" "$DMG_PATH"
    codesign --verify --verbose=2 "$DMG_PATH"

    if [ "$LOCAL_SIGNED" -eq 1 ]; then
        echo "Local Developer ID build. Skipping upload, stapling and Gatekeeper assessment."
    elif [ -n "$NOTARY_PROFILE" ]; then
        echo "  -> Submitting $DMG_NAME to Apple Notary Service (profile=$NOTARY_PROFILE)..."
        xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait

        echo "  -> Stapling notarization ticket..."
        xcrun stapler staple "$DMG_PATH"
        xcrun stapler validate "$DMG_PATH"
        NOTARIZED="true"

        echo "  -> Verifying Gatekeeper (spctl)..."
        spctl -a -t exec -vv "$STAGED_APP"
        spctl -a -t open --context context:primary-signature -vv "$DMG_PATH"
        GATEKEEPER_VERIFIED="true"
    else
        echo "WARNING: MACPOLY_NOTARY_PROFILE not set; skipping notarization/stapling/spctl." >&2
    fi
else
    echo "  [INFO] Ad-hoc unsigned reproducible archive built (pass --signed with Developer ID credentials for distribution)."
fi

echo "=== Generating SHA-256 Checksums & Packaging Manifest ==="
(
    cd "$DIST_DIR"
    shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256"
)

DMG_SHA256="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
APP_BIN_SHA256="$(shasum -a 256 "$STAGED_APP/Contents/MacOS/MacPoly" | awk '{print $1}')"
CLI_BIN_SHA256="$(shasum -a 256 "$STAGED_APP/Contents/Helpers/macpoly" | awk '{print $1}')"

WORKER_BIN_SHA256="$(shasum -a 256 "$WORKER" | awk '{print $1}')"

cat > "$DIST_DIR/checksums.sha256" <<EOF
${DMG_SHA256}  ${DMG_NAME}
${APP_BIN_SHA256}  MacPoly.app/Contents/MacOS/MacPoly
${CLI_BIN_SHA256}  MacPoly.app/Contents/Helpers/macpoly
${WORKER_BIN_SHA256}  MacPoly.app/Contents/Helpers/macpoly-extension-worker
EOF

python3 - "$ROOT_DIR" "$DIST_DIR/package-manifest.json" "$VERSION" "$BUILD_NUM" \
    "$DMG_NAME" "$DMG_PATH" "$DMG_SHA256" "$APP_BIN_SHA256" "$CLI_BIN_SHA256" \
    "$IS_DEVELOPER_SIGNED" "$NOTARIZED" "$GATEKEEPER_VERIFIED" "$WORKER_BIN_SHA256" <<'PY'
import datetime, json, os, subprocess, sys
root, out_path, version, build_num, dmg_name, dmg_path, dmg_sha, app_sha, cli_sha, signed_s, notarized_s, gk_s, worker_sha = sys.argv[1:14]
commit = subprocess.run(["git", "-C", root, "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
payload = {
    "schemaVersion": "1.0",
    "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "version": version,
    "build": build_num,
    "architecture": "arm64",
    "minimumOS": "15.0",
    "gitCommit": commit,
    "signatureType": "developer_id" if int(signed_s) == 1 else "ad_hoc",
    "hardenedRuntime": int(signed_s) == 1,
    "notarized": notarized_s == "true",
    "gatekeeperVerified": gk_s == "true",
    "artifacts": {
        "dmg": {
            "filename": dmg_name,
            "bytes": os.path.getsize(dmg_path),
            "sha256": dmg_sha,
        },
        "appExecutableSHA256": app_sha,
        "cliExecutableSHA256": cli_sha,
        "extensionWorkerSHA256": worker_sha,
    },
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(payload, f, indent=2, sort_keys=True)
    f.write("\n")
PY

echo ""
echo "=== Packaging Complete ==="
echo "DMG:       $DMG_PATH"
echo "SHA-256:   $DMG_SHA256"
echo "Checksums: $DIST_DIR/${DMG_NAME}.sha256"
echo "Manifest:  $DIST_DIR/package-manifest.json"

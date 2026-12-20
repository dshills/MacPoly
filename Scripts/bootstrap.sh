#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "=== MacPoly Bootstrap ==="
echo "Xcode: $(xcodebuild -version | tr '\n' ' ')"
echo "SDK: $(xcrun --sdk macosx --show-sdk-version)"
echo "Swift: $(swift --version | head -n 1)"

if ! command -v xcodegen >/dev/null 2>&1; then
    echo "ERROR: xcodegen is required. Install XcodeGen 2.49.x." >&2
    exit 1
fi

XCG_VERSION="$(xcodegen --version)"
echo "XcodeGen: $XCG_VERSION"

mkdir -p Examples docs Fixtures Schemas .build/DerivedData
python3 Scripts/build_identity.py --generate
xcodegen generate --spec project.yml
echo "Generated MacPoly.xcodeproj successfully."

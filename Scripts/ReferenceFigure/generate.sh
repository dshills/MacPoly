#!/bin/bash
# Use a separate scratch directory and the requested local Veyra runtime.
set -euo pipefail
if [[ $# -ne 4 ]]; then
    echo "Usage: $0 VEYRA_REPO MODEL_DIRECTORY REQUESTS_JSON NEW_OUTPUT_DIRECTORY" >&2
    exit 2
fi
here="$(cd "$(dirname "$0")" && pwd)"
build="$here/../../.build/ReferenceFigure"
resources="${VEYRA_RESOURCES:-$1/.build/Veyra.app/Contents/Resources}"
[[ -d "$resources" && -d "$2" && -f "$3" && ! -e "$4" ]] || {
    echo "Check the Veyra resources, local model, request file and unused output path." >&2
    exit 2
}
swift build --package-path "$1" --scratch-path "$build" --target VeyraCore -j 4
if [[ -f "$build/out/Products/Debug/VeyraCore.o" ]]; then
    modules="$build/out/Products/Debug"
    objects=("$modules/VeyraCore.o")
else
    modules="$build/debug/Modules"
    objects=("$build/debug/VeyraCore.build/"*.o)
fi
xcrun swiftc -swift-version 6 -parse-as-library -I "$modules" "$here/Generate.swift" \
    "${objects[@]}" -lsqlite3 -o "$build/Generate"
"$build/Generate" "$resources" "$4" "$2" "$3"

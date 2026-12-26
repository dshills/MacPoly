#!/bin/bash
# Use a separate scratch directory and the requested local Veyra runtime.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
build="$here/../../.build/ReferenceFigure"
if [[ $# -eq 2 && "$1" == --prepare ]]; then
    repo="$2"
elif [[ $# -eq 4 && "$1" != --prepare ]]; then
    repo="$1"
    resources="${VEYRA_RESOURCES:-$repo/.build/Veyra.app/Contents/Resources}"
    [[ -d "$resources" && -d "$2" && -f "$3" && ! -e "$4" ]] || {
        echo "Check the Veyra resources, local model, request file and unused output path." >&2
        exit 2
    }
else
    echo "Usage: $0 --prepare VEYRA_REPO" >&2
    echo "       $0 VEYRA_REPO MODEL_DIRECTORY REQUESTS_JSON NEW_OUTPUT_DIRECTORY" >&2
    exit 2
fi
swift build --package-path "$repo" --scratch-path "$build" --target VeyraCore -j 4
if [[ -f "$build/out/Products/Debug/VeyraCore.o" ]]; then
    modules="$build/out/Products/Debug"
    objects=("$modules/VeyraCore.o")
else
    modules="$build/debug/Modules"
    objects=("$build/debug/VeyraCore.build/"*.o)
fi
xcrun swiftc -swift-version 6 -parse-as-library -I "$modules" "$here/Generate.swift" \
    "${objects[@]}" -lsqlite3 -o "$build/Generate"
if [[ "$1" == --prepare ]]; then
    echo "$build/Generate"
else
    "$build/Generate" "$resources" "$4" "$2" "$3"
fi

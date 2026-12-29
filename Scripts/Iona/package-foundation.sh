#!/bin/bash
# Assemble a separate, local app. Do not modify the input bundle or starter.
set -eu
if [[ $# != 3 || ! -d "$1/Contents" || ! -f "$2/manifest.json" || -e "$3" || "$3" != *.app ]]; then
    echo "Usage: package-foundation.sh BUILT.app SOURCE.macpoly NEW.app" >&2
    exit 2
fi
resources="$3/Contents/Resources/CharacterStudio"
ditto "$1" "$3"
mkdir -p "$resources"
ditto "$2" "$resources/Iona.macpoly"
codesign --force --sign - --preserve-metadata=identifier,entitlements,flags "$3"
codesign --verify --strict --deep "$3"

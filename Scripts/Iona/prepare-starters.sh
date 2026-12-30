#!/bin/bash
# Stage approved private portraits for local builds. Never touch the original studies.
set -euo pipefail
mode=original
gallery=CharacterStudio
case "${1:-}" in
    --contact) mode=contact; shift ;;
    --detail) mode=detail; gallery=CharacterStudioDetail; shift ;;
esac
source_dir="${1:?Pass the local Head-XXII, Studio-38 or Studio-47 folder}"
dest="${2:-$(cd "$(dirname "$0")/../.." && pwd)/LocalAssets/$gallery}"
if [[ -e "$dest" ]]; then echo "Choose a fresh output directory: $dest" >&2; exit 1; fi
mkdir -p "$(dirname "$dest")"
scratch=$(mktemp -d "$dest.XXXXXXXX")
for name in Kenji Evan Amara Priya; do
    src="$source_dir/$name/$name.macpoly"
    preview="$source_dir/$name/After-Studio.png"
    if [[ $mode != original ]]; then
        src="$source_dir/Projects/$name.macpoly"
        preview="$source_dir/Portraits/$name/Front.png"
    fi
    test -f "$src/manifest.json" && test -f "$preview" || { echo "Missing $name portrait" >&2; exit 1; }
    ditto "$src" "$scratch/$name.macpoly"
    cp "$preview" "$scratch/$name.png"
done
mv "$scratch" "$dest"
echo "Prepared four Studio portraits in $dest"

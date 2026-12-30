#!/bin/bash
# Stage approved private portraits for local builds. Never touch the original studies.
set -euo pipefail
mode=original
if [[ "${1:-}" == --contact ]]; then mode=contact; shift; fi
source_dir="${1:?Pass the local Head-XXII or Studio-38 folder}"
dest="${2:-$(cd "$(dirname "$0")/../.." && pwd)/LocalAssets/CharacterStudio}"
if [[ -e "$dest" ]]; then echo "Choose a fresh output directory: $dest" >&2; exit 1; fi
mkdir -p "$(dirname "$dest")"
scratch=$(mktemp -d "$dest.XXXXXXXX")
for name in Kenji Evan Amara Priya; do
    src="$source_dir/$name/$name.macpoly"
    preview="$source_dir/$name/After-Studio.png"
    if [[ $mode == contact ]]; then
        src="$source_dir/Projects/$name.macpoly"
        preview="$source_dir/Portraits/$name/Front.png"
    fi
    test -f "$src/manifest.json" && test -f "$preview" || { echo "Missing $name portrait" >&2; exit 1; }
    ditto "$src" "$scratch/$name.macpoly"
    cp "$preview" "$scratch/$name.png"
done
mv "$scratch" "$dest"
echo "Prepared four Studio portraits in $dest"

#!/bin/bash
# Stage approved private portraits for local builds. Never touch the original studies.
set -euo pipefail
source_dir="${1:?Pass the local Head-XXII folder}"
dest="${2:-$(cd "$(dirname "$0")/../.." && pwd)/LocalAssets/CharacterStudio}"
if [[ -e "$dest" ]]; then echo "Choose a fresh output directory: $dest" >&2; exit 1; fi
mkdir -p "$(dirname "$dest")"
scratch=$(mktemp -d "$dest.XXXXXXXX")
for name in Kenji Evan Amara Priya; do
    src="$source_dir/$name/$name.macpoly"
    test -f "$src/manifest.json" && test -f "$source_dir/$name/After-Studio.png" || { echo "Missing $name portrait" >&2; exit 1; }
    ditto "$src" "$scratch/$name.macpoly"
    cp "$source_dir/$name/After-Studio.png" "$scratch/$name.png"
done
mv "$scratch" "$dest"
echo "Prepared four Studio portraits in $dest"

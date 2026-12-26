#!/bin/bash
# Puts the example projects into the app, much smaller than they are in the repository:
#  - The library shows each picture at 520 pixels, so the app gets copies at half size.
#  - Nothing in the app opens the .usdz copies. File > Export makes one whenever somebody wants it.
#  - Projects are copied as they are.
# Usage: app_examples.sh <Examples folder> <destination> <file that remembers what was copied>
set -euo pipefail
examples="$1" destination="$2" stamp="$3"

# Extra Academy files stay below the top level so the scene gallery stays unchanged.
root="$(cd "$examples/.." && pwd)"
extras=(docs/milestones/Clockwork.macpoly docs/milestones/Clockwork.mp4 Fixtures/Parity/cad/Before.cadlink)
state=$({
    shasum -a 256 "$0"
    cd "$root"
    find Examples "${extras[@]}" -type f ! -name .DS_Store -exec stat -f '%N %z %m' {} + | sort
} | shasum -a 256)
if [ -d "$destination" ] && [ "$state" = "$(cat "$stamp" 2>/dev/null || true)" ]; then exit 0; fi

work="$destination.new"
rm -rf "$work"
mkdir -p "$work"
trap 'rm -rf "$work"' EXIT
/usr/bin/rsync -a --exclude .DS_Store --exclude '*.usdz' --exclude '/*.png' --exclude '/*.html' --exclude '/*.stl' \
    --exclude '/*_AOVs' "$examples/" "$work/"
for picture in "$examples"/*.png; do
    [ -f "$picture" ] || continue
    name=$(basename "$picture" .png)
    if [ -d "$examples/$name.macpoly" ]; then printf '%s\0' "$picture" "$work/$name.jpg"; fi
done | xargs -0 -n 2 -P 4 sh -c '/usr/bin/sips -s format jpeg -s formatOptions 90 --resampleWidth 1280 "$0" --out "$1" >/dev/null'
mkdir -p "$work/Academy"
for file in "${extras[@]}"; do
    /usr/bin/rsync -a --exclude .DS_Store "$root/$file" "$work/Academy/"
done
rm -rf "$destination"
mv "$work" "$destination"
mkdir -p "$(dirname "$stamp")"
echo "$state" > "$stamp"

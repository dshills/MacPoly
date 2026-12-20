#!/bin/bash
# Run after building MacPoly. Blender's Python is used only by the independent probe.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${1:?Usage: bash Scripts/Parity/otio.sh NEW_DIRECTORY BUILD_PRODUCTS}"
: "${2:?Supply the Release or Debug products directory}"
mkdir "$1"
root=$(cd "$1" && pwd -P)
products=$(cd "$2" && pwd -P)
blender=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
py=${OTIO_PYTHON:-$(dirname "$blender")/../Resources/5.3/python/bin/python3.13}
xcrun swiftc -module-cache-path "$root/cache" -swift-version 6 -target arm64-apple-macos15.0 -I "$products" -L "$products" \
  -I Sources/PolyGeometry/include -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyCore \
  -lPolyGeometry -lc++ -lz Scripts/Parity/otio.swift -o "$root/probe"
mkdir -p "$root/Original/Media" "$root/home"
ffmpeg -hide_banner -loglevel error -f lavfi -i color=c=blue:size=1920x1080:rate=24000/1001 \
  -frames:v 32 -c:v png -threads 1 "$root/Original/Media/Angle 1.mov"
ffmpeg -hide_banner -loglevel error -f lavfi -i sine=frequency=440:sample_rate=48000 \
  -t 2 -threads 1 "$root/Original/Media/Warm.wav"
"$root/probe" write "$root/Original"
mv "$root/Original" "$root/Moved"
"$root/probe" move "$root/Moved"
"$py" -I -B Scripts/Parity/otio_reader.py "$root/Moved"
"$root/probe" read "$root/Moved"
HOME="$root/home" "$blender" --background --factory-startup --disable-autoexec --threads 1 \
  --python-exit-code 1 --python Scripts/Parity/otio_blender.py -- "$root/Moved"
cat "$root/Moved/report.json"
"$root/probe" blender "$root/Moved"
printf 'Verified OTIO readback of the Blender export.\n'

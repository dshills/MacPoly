#!/bin/zsh
# Import game-asset fixtures with Godot's editor importers and check the result.
# usage: game_assets_godot.sh <fixture folder>   (see game_assets_blender.py for writing fixtures)
set -euo pipefail
here=${0:A:h}
godot=${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}
work=$(mktemp -d "${TMPDIR:-/tmp}/mp-godot-XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/home" "$work/project"
cp $1/(prop-gltf|prop-godot|arm).glb $1/*-godot.fbx(N) "$work/project/"
print 'config_version=5' > "$work/project/project.godot"
export HOME="$work/home"
"$godot" --headless --path "$work/project" --import > "$work/import.log" 2>&1 || { cat "$work/import.log"; exit 1; }
"$godot" --headless --path "$work/project" --script "$here/game_assets_godot.gd" 2>&1 | tee "$work/check.log"
grep -q "GAME ASSETS OK" "$work/check.log"

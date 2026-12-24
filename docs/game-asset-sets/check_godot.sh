#!/bin/zsh
# usage: check_godot.sh <folder with the GLB files>. Uses its own project and home folder, without a window.
set -euo pipefail
here=${0:A:h}; godot=${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}
work=$(mktemp -d "${TMPDIR:-/tmp}/mp-godot-XXXXXX"); trap 'rm -rf "$work"' EXIT
mkdir "$work/home" "$work/project"; cp $1/*.glb "$work/project/"; print 'config_version=5' > "$work/project/project.godot"
export HOME="$work/home"
"$godot" --headless --path "$work/project" --import > "$work/import.log" 2>&1 || { cat "$work/import.log"; exit 1; }
grep -iE 'error|warning' "$work/import.log" || true
"$godot" --headless --path "$work/project" --script "$here/check.gd" 2>&1

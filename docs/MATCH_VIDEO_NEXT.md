# Match Video: where to pick up

Stopped on 2026-12-25 because Davin asked for a stopping point. The code is finished at `224e44f1`, and only this note came after it. The branch is `claude/match-video`, first in line for `main`.

## At the merge

- `Schemas/tools-v1.json` and all script libraries changed. After joining, build, then run `macpoly script describe --tools > Schemas/tools-v1.json` and `python3 Scripts/scripting/generate.py`.
- The number of tools is 433 here, in `docs/MCP.md` and `docs/COMPATIBILITY.md`. `ScriptToolsTests` says the new number if it changed.
- Expect small conflicts in `MCPTools.swift` (`footageSchemas` in `listedSchemas`), `InterfaceSnapshots.swift` (`footage` in `all`) and the Xcode project, which `xcodegen generate` writes again.
- There is no new stored data.

## Checked

- The Debug test build of the joined code, `FootageMovieTests` and `ScriptToolsTests`.
- `DroppedFilesTests`, `FootageSolverTests` and `FootageToolTests` passed before the last join with `main` and were not repeated after it.
- Pictures of the window, off screen. After the last join only the opening window was drawn again.

## Not checked yet

- The full test suites.
- Saving a project with a matched video and opening it again.
- The window with a real pointer: dropping a clip, clicking the floor, dragging a length, playing.
- Real footage. Every clip so far was made by us. Try a phone clip with blur, rolling shutter, changing focus and people walking through.

## Next, in this order

1. A shadow catcher (package 11): the floor of the video takes the shadow of an object and stays clear otherwise. Nothing is written yet. The clip itself never shows in renders, so also decide how the finished picture gets the video behind it.
2. A plain stand-in shape for things in the video that are in front of the object.
3. Light that roughly suits the clip, in direction and warmth.
4. Clear advice when real footage is not good enough.

## Pictures of the window

Run the Debug app with `MACPOLY_FOOTAGE=<clip>` and the names that begin with `footage-`, as described at the top of `InterfaceSnapshots.swift`.

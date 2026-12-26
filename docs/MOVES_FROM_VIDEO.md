# Give a character a move

## Try a ready figure first

Open **Add → Characters That Move** for a quick walk, **Detailed Characters That Move → Anime** for a face with adjustable features and hair, or **Animals That Move** for a dog, horse or deer. The first figure in an empty project starts playing. Select an animal to adjust its proportions in the **Animal** inspector. Changing its shape rebuilds its mesh and can discard hand edits.

An agent can use these starting points.

| Ask for | Tool and settings |
| --- | --- |
| Make a tall figure walk | `character_add` with `{"name":"Alex","build":"tall","moves":["walk"],"style":"natural"}` |
| Give Alex a gentle face | Create Alex with `faceStyle: "anime"` and at least medium detail, then call `character_face` with `{"character":"Alex","preset":"gentle"}` |
| Make a horse trot | `animal_add` with `{"name":"Pip","animal":"horse","moves":["trot"]}` |
| Check for sliding feet | `motion_check` with `{"skeleton":"Alex"}` |

[The preset script](../Scripts/character_presets.py) lists choices from the running CLI's schemas. Give it a phrase or a unique part of one to see the exact calls. Add `--save` to build and check a fresh project in a separate process. Choose an unused path. With `macpoly` on your PATH or `MACPOLY_BIN` set to your binary, run these from the repository root.

```sh
python3 Scripts/character_presets.py
python3 Scripts/character_presets.py "give Alex a gentle face"
python3 Scripts/character_presets.py "horse" --save Pip.macpoly
python3 Scripts/Parity/character_presets_check.py
```

## Copy a movement from a video

Use a video you have permission to use. For the clearest result, use a fixed camera and keep one person's whole body in view. MP4, MOV and M4V clips up to 60 seconds are supported. MacPoly processes the video locally.

1. Select a figure and choose **Bring a Move from Elsewhere… → Video…**.
2. Trim the video to the motion you want. Compare the source and target previews, especially at the shoulders and knees. Try **Plant the Feet** for a planted stance.
3. Choose **Bring Move** to add the clip. Review the speed and any sliding feet before using it in a game.

An agent can preview the match using `move_transfer` with the following settings. Replace the path and figure name. Remove `dryRun` to create the clip. Optional `startFrame` and `endFrame` count from zero.

```json
{"to":"Alex","path":"/path/to/walk.mp4","plantFeet":true,"dryRun":true}
```

Video tracking is experimental. Depth and foot positions are estimates. Expect to pose hands and faces separately. A successful detection can still give the wrong stride length or speed. For figures already in the same project, transfer the original clip directly with `{"from":"Alex","clip":"Alex Walk","to":"Morgan"}`.

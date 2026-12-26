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

## Hold a stance while the upper body moves

Trim a video to the part where one or both shoes stay flat in one place. Turn on **Plant the Feet** and choose **Foot lock → Left**, **Right** or **Both**. Left and right belong to the performer. For a kick with the left leg supporting the body, choose **Left**. The other leg can still rise. The selected shoe keeps one position and heading for the entire trim. The body can sway relative to the support foot. This overrides the Path control. Preview before bringing the move into the project.

Use **Auto** for steps, turns on the toes and jumps. It follows changing contacts and allows the shoe to roll. Locking a foot through a long stride can distort the pose. Trim more tightly or use Auto. Turning off Plant the Feet also disables the lock.

### Check ankle and toe drift

Run `bash Scripts/Parity/foot_lock.sh <fresh-output-directory> <built-products-directory>` on an Apple silicon Mac. Set `BASELINE_PRODUCTS` to a prior build to compare binaries. Otherwise it compares Auto and Left in the same build. The synthetic take starts after video detection. Its 49 samples at 24 fps include 45 mm of sideways camera sway, 13° of yaw noise in each direction and a lifted right foot.

In this take the maximum displacement from the first sample fell from 14.07 mm at the left ankle and 40.56 mm at the left toe to below 0.001 mm at both. The right ankle still rose 169.00 mm. An independent Blender 5.3.0 two-bone IK solve using the corrected take’s hip path and initial stance as inputs held both markers within 0.002 mm. The comparison measures contact stability on sampled poses, excluding landmark recognition, in-between frames and transfer speed.

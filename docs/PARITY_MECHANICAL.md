# Bearing · Windmill mechanical delivery

The original Windmill clip still turns one revolution at 24 fps. A red tracer identifies the tracked sail. An added brass gauge aims at that sail through an editable Track To constraint. The pointer turns around its own pivot. Its ivory marker sits 1.105 metres along its local Y axis. A fixed 61 mm camera frames both instruments and a pair of directional lights illuminates the cabinet.

[Recorded measurements and conversion reports](milestones/P16-Bearing.json) cover this local demonstration. The same Release CLI inspected the native scene, rendered the frames and exported the four interchange files. The two recorded executable digests match. This evidence does not qualify a delivered build.

## Replay

Build the Release products with the two exchange corrections included. The replay uses Apple silicon, the macOS 15 deployment target, Metal, Xcode command line tools, Python 3, Node, the pinned glTF validator package and FFmpeg with libx264 and ffprobe. Point the executable paths at trusted Blender installs. Both tested builds include the OpenUSD Python bindings. No package manager or network is used during replay.

```sh
python3 -m unittest discover -s Scripts/Parity -p 'mechanical_tests.py'
python3 Scripts/Parity/mechanical.py \
  --products .build/DerivedData/Build/Products/Release \
  --blender /Applications/Blender.app/Contents/MacOS/Blender \
  --stable-blender .build/parity/p16-root/stable/Blender.app/Contents/MacOS/Blender \
  --validator .build/parity/tools/node_modules/gltf-validator \
  --output .build/parity/bearing-replay
```

The validator directory should contain gltf-validator 2.0.0-dev.3.10. Use a fresh output directory. The secondary Blender option repeats the consumer checks on byte-identical copies. Omit it for a pinned-only run. Each authoring session allocates new resource and document identifiers. Compare the loss codes, transforms, frame count and tolerances across runs. Use the recorded hashes to verify a particular delivery.

Open `Relocated/Bearing.macpoly` and select the Turn clip. Scrub frames 0, 12, 24 and 36. The tracer passes top, left, bottom and right in order. The gauge initially points up and left, then left, down and left, and left again. Disable Follow sail on Follower to see its raw upward direction. Frame 48 is the closing key. The movie uses frames 0 through 47 so the first pose is never held twice at a loop boundary.

## Verification

The Swift author opens the pinned example, stages the cabinet and lighting as one edit, then adds the constraint as another. Undo restores the first edit and redo restores the second. The observed revisions are 0, 1, 2, 1, 2. A verified copy is relocated and reopened. Its identity differs from the source. The constraint and semantic hash match the edited project.

The oracle derives the rotor and Tip from the original radius and phase, aims the gauge from (4.28, 3, 1.25) toward Tip, and constructs the child marker and camera bases independently. It checks full matrices in metres, including handedness, scale, position and orientation. It also checks the camera field of view at the actual 16:9 frame, light count, hierarchy, animated channels and the frame-12 frozen exports. It includes integer frames, exported key times and unseen fractional samples. The acceptance bounds are 0.1 mm and 0.1°.

| Reader | Animated sample times | Maximum position error | Maximum rotation error |
| --- | ---: | ---: | ---: |
| Native scene, packet and CLI | 49 each | <0.000001 mm | <0.000002° |
| MCP sequential and shuffled | 98 | <0.000001 mm | <0.000002° |
| Blender 5.3.0 and 5.3.1, GLB | 4,394 each | 0.011245 mm | 0.000584° |
| OpenUSD 0.26.8 in both builds, USDZ | 7,717 each | 0.016456 mm | 0.000854° |

The scene and CLI measurements cover Rotor, Tip, Follower, Ruby and ShotCamera. The packet check covers the visible Follower and Ruby mesh instances. The animated GLB has Rotor rotation plus Follower translation, rotation and scale. The USDZ carries both objects' local transform channels. Both formats bake the constrained rotation. Only the native project retains the editable relationship. GLB requires approval for omitted lighting. The still GLB also requires animation approval. The animated USDZ requires no loss approval for this scene. The still USDZ requires animation approval. All three denied writes left their existing destination bytes intact. Both GLBs passed Khronos validation with zero errors and warnings.

The CLI raster pass rendered 48 fresh 1920 × 1080 four-sample PNGs. FFmpeg encoded them as a two-second H.264 movie. The probe checked each PNG digest, decoded all movie frames, found 48 distinct RGB hashes, and located the moving tracer and pointer at their projected positions in every frame. It found 16 of 16 red tracer samples and at least 23 of 25 pointer samples per frame.

## Regression and limits

A shared dense sample grid previously added 607 rotation keys to the uniformly turning rotor. In OpenUSD, interpolation of close quaternion values produced a non-unit intermediate value. The resulting Tip displacement exceeded tolerance at 13 of 7,717 times, peaking at 0.124119 mm. Removing only redundant same-arc subframe orientations retained 49 integral rotation keys. The nonlinear pointer retained its 607 rotation samples. At the identical measurement times the corrected Tip error stayed below 0.000001 mm.

The corrected CLI also passed the existing `Scripts/Parity/motion.py` explicit sampling profile on Windmill, Orbit and Follow Path. The previously documented Godot default import failures on Orbit and Follow Path remain. Neither the two Blender versions nor their shared OpenUSD version establish compatibility with every downstream reader. The demonstration supplies evidence for the mechanical workflow in Q03 and Q04. Physical hardware qualification, artist testing and distribution checks remain separate.

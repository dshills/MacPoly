# Studio portrait motion review

Use an isolated checkout with Debug PolyStorage and PolyEvaluation built. Point
`MACPOLY_DERIVED_DATA` to its DerivedData directory if it differs from
`.build/DerivedData`. Run from the repository root.

```sh
bash Scripts/StudioPortrait/replay.sh Scripts/StudioPortrait/Theo.mpcharacter
```

The review reopens a copy of the recipe and calls Character Studio's animated
preview. Use a natural character with a shirt, both body motion helpers and an
active motion. The supplied Jump includes keyed gaze, a left wink and a raised
arm. Compare the eyes at frame 21 and the fitted shirt across takeoff and
landing. All frames are native software captures. If ffmpeg is available the
script also makes a silent H.264 movie with a plain background at the clip rate.

For a matched review, build Debug PolyExchange and PolyMetal in the same
private products directory. Pass a second argument to the command above.

* --portrait renders the same software movie with iris fibers. The software
  renderer cannot reproduce all of the skin and coat lighting in Metal.
* --check compares joint tracks, skinning, face keys and fitted vertices
  at the start, during takeoff, at frame 21 and at the end. It explicitly
  writes the temporary preview copy to a scratch package and GLB and checks
  reimport. Studio's normal insert, save and GLB actions still use the recipe.
* --metal renders the original and portrait versions of frames 8 and 21
  under matched lights with Metal ray tracing. Run serially on a free GPU.

Use Morgan.mpcharacter to exercise the asymmetric support mask on Jump.
Its 40 frames have no keyed wink. Theo.mpcharacter has 42 frames. Both
fixtures use the original character mesh, rig and clothing. The preview
samples the existing eye surface, without adding another eyeball or lid.

Robin.mpcharacter is the M7 free Jump control with four lower-body helpers.
Run the same --check to compare the face and shirt against the original
performance at frames 0, 7.5, 8, 8.5, 9, 21, 37 and the last frame.
Portrait skin uses a separate rest-pose UV layer for complexion and pore
normals. The recipe skin color remains the underlying tint.

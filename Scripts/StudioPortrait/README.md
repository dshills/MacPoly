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

# A gust on Copper Hill

This two-second character and environment demonstration uses the saved P08 Hazel, including 10,000 combed guides and a level-four sculpt. The right paw moves the end of a windblown scarf. A seeded field colors the trees on the ridge.

## Reproduce

Build Release first. Run from the repository root with a fresh output directory. Override `MACPOLY_DERIVED_DATA` if needed. The full independent check uses Python 3.9 or newer, FFmpeg and ffprobe.

```bash
export MACPOLY_DERIVED_DATA="${MACPOLY_DERIVED_DATA:-.build/DerivedData}"
cli="$MACPOLY_DERIVED_DATA/Build/Products/Release/macpoly"
o=.build/parity/new-hill
bash Scripts/Parity/habitat.sh "$o" Release
python3 Scripts/Parity/habitat_verify.py "$o" --cache-only
"$cli" deliver "$o/still.json" --json
"$cli" deliver "$o/job.json" --json
"$cli" deliver "$o/job.json" --resume --json
python3 Scripts/Parity/habitat_verify.py "$o"
```

Compare `Contact/Unbaked-0020.png` and `Contact/Woven-0020.png` at 1600 × 960. Only the latter consumes the bake. Watch `Flight/Gust.mp4` for 48 raster frames at 960 × 576 and 24 fps. The editable source is `CopperHill.macpoly`. Keep both job files, `cache.json` and `Wind/` beside it when moving the delivery.

For the [path-traced still](milestones/P16-CopperHill.png), use the separate package with the frame-20 cloth applied. The [portable folder](milestones/P16-CopperHill) contains the editable source, both jobs and their external cloth cache. The authoring script also emits the standalone posed copy.

```bash
"$cli" render-tiles "$o/CopperHill-20.macpoly" --clip "A gust on Copper Hill" --frame 20 \
  --width 1600 --height 960 --spp 160 --bounces 6 --tile-size 192 --output "$o/CopperHill.png"
```

## Inspect the edits

1. Compare `Draft.macpoly` and `CopperHill.macpoly`. Select **Copper Hill** and inspect the geometry graph. **Leader** and **Boughs** add a second tier to the cone prototype. The script compares the ordered placement IDs, transforms and colors and verifies that no cloth frames recompute.
2. Inspect **Waving paw** and the **Hazel • greeting** skeleton. The revised **Swing** pivot moves 218 mm inward. **Wave** compensates in rest space. The **Reach** and additive **Greeting** strips drive shoulder and wrist rotation. At frame 20, the script checks for real motion in the cloth separately from the collider. Both edits go through the document history. The seven hashes in `changes.json` cover initial, tree, rig, two undos and two redos.
3. Compare `Original/`, `Wind/` and `Independent/`. The first contains the draft bake. The edited cache must accept frame 8, reject stale frame 9 and then regenerate frames 9–47. Every chunk must agree with an independent cold bake after reopening. The Python verifier reads all 144 chunks, checks their byte counts and SHA-256 hashes, compares pin locations and checks the approved prefix. It also checks package inventory, delivery receipts, decoded scarf pixels and movie timestamps.

The cloth uses seven fixed attachment vertices and a sphere keyed from the center of the skinned paw. This is a sampled collider. After changing the motion or bind pose, regenerate its keys and rebake before delivery. Opening the source alone shows the rest cloth while the standalone still holds its simulated shape fixed. The movie job samples the external cache. Native object IDs are newly allocated on each build, so compare hashes within one run. This demonstration supplements the Q13–Q22, Q25–Q26 and W05–W07 matrix. It does not establish those gates, full-body rigging, two-way dynamics or sustained path-tracing performance.

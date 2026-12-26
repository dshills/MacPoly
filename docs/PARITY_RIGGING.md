# Character rigs and exchange

Open **Edit Rig, Poses & Weights** in the armature inspector. Each applied edit participates in document undo.

* **Edit** adds children, changes rest offsets and axes, and reparents a bone with the option to retain its rest-world transform. Mirror Branch X reflects an entire subtree through the rig origin. Names ending in `.L`, `_L`, `-L` and their right-side counterparts swap. Bind repair increments a stored revision and regenerates inverse bind matrices without reordering joint indices. A cycle, singular transform or duplicate mirror name cancels the edit.
* **Pose** stores rest-relative offsets normalized by bone length. Retarget From maps matching names onto another skeleton. The core API also accepts an explicit one-to-one mapping. Constraint targets are constant transforms in rest-local, parent or world coordinates. The current solver combines their influenced channels in authored order before IK. Pose library entries capture local pose overrides. To capture an IK solution, match to FK first.
* **Match to FK** writes the solved chain into local pose overrides. **Match to IK** aligns a static target to the solved tip and the two-bone pole to the elbow. Both operations verify the resulting static pose to 0.1 mm and 0.1° and fail without editing if another constraint or external target would cause a jump. Keyed animation can override these static poses. Align moving external targets separately before switching.
* **Corrective shapes** use the solved local rotation. Smooth angular falloff controls influence, and the current shape weight supplies a lower bound.
* **Weight** inspects sums, missing vertices, obsolete IDs and invalid influences. Normalize preserves locked joints and refuses to invent a binding for missing vertices. Transfer From interpolates the closest source triangle in world space between meshes using the same armature. Four influences per vertex are stored. For painted or transferred weights the strongest unlocked channels fill remaining slots after locks. The weight brush applies a spherical dab in world meters. Automatic binding initializes an entire skin.
* **GLB** exports frame-sampled IK, action and corrective motion on a copy. Preflight requests approval for the loss of editable controls and for dual-quaternion conversion to linear skinning. Unbound vertices, unknown joints, mismatched topology and undeclared losses block delivery. The importer rejects extra influence sets and a skin shared across incompatible bind spaces. **USD** exports evaluated geometry and reports lost skin and morph data. Animated IK requires a single evaluated USD pose or a baked GLB.
* **Blender** files keep editable bones, weights, poses, shape keys and constraints. See [characters and constraints](PARITY_BLEND.md#characters-and-constraints).

## Independent playback

From the repository root after building Debug, run the following commands.

```sh
out=.build/parity/arm
p=.build/DerivedData/Build/Products/Debug
mkdir -p "$out"
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 -I "$p" -L "$p" \
  -I Sources/PolyGeometry/include -lPolyCore -lPolyEvaluation -lPolyExchange \
  -lPolyStorage -lPolyGeometry -lc++ Scripts/Parity/arm.swift -o "$out/arm"
"$out/arm" "$out"
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
  --python-exit-code 1 --python Scripts/Parity/rig_consumer.py -- \
  "$out/Reach.glb" "$out/Reach.received.json" --joints 3 --shapes 1 --frames 25 \
  --reference "$out/Reach.json"
```

The small sleeve has a translated mesh bind, two rotating segments, a moving target and a morph. Blender imports the GLB, evaluates all 25 frames, converts joint heads back to Y-up coordinates, checks weights and compares deformed vertices with the native surface. Nearest-vertex distance permits UV and normal splits in the exported topology. A failure above 0.1 mm for heads or surfaces, 0.0001 for morphs or 0.00001 for normalized sums exits with an error. The W06 defaults in the same consumer expect 120 joints, eight morph targets and 240 frames. Only runs with native reference samples can claim cross-reader numerical agreement.

## Dressed walk in Blender

Use the studio project produced by the [Atelier recipe](../Scripts/ReferenceFigure/README.md).
From the project root, pass the studio package, a new directory and a matching
build of the command line tool and libraries.

```sh
bash Scripts/Parity/atelier_walk.sh Study/Carry.macpoly .build/atelier-check .build/DerivedData/Build/Products/Debug
```

The check exports only **Alice Carry Walk**. It allows sampling of the animation
and conversion of the lighting and materials for this fixture. Blender opens
the GLB with factory settings at 30 fps. The check requires the requested action
to play directly, 158 bones, 22 morph targets and normalized body weights.
It compares bone heads on all 28 frames, then measures every face-connected
body vertex and a sample of each accessory, garment and the hair on frames
0, 7, 14, 21 and 27. The tolerance is 0.1 mm to the nearest imported vertex of
the same object. This measures positions. It does not compare pixels, prove
identical topology or transfer editable IK, constraints or procedural materials.

On the local Blender 5.3.0 run, the peak joint error was 0.00057 mm and
the peak surface error across 49,815 samples was 0.00076 mm. The earlier
native walk exposed 163 extra skin vertices on four sampled frames because
the evaluator chose hidden faces after a bend split some quads. With static
group masks on the rest body, all five frames used the same 6,177 body points.

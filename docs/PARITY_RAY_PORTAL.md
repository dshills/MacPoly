# Q16 · Ray Portal

The P15 review flagged `node:ShaderNodeBsdfRayPortal` because the surface closures could not redirect rays. This follow-up covers one bounded, editable closure in the CPU and Metal path tracers. The historical inventory remains unchanged.

## Authoring

In the shader node editor select a material, then choose **Surface → Ray Portal**. The preset shifts the hit two meters along world X. Edit linear RGB tint, XYZ scale, offset and direction in the surface nodes. Trace a frame to inspect the effect. The raster preview shows the tint. Changes support undo and redo.

* Exit coordinates in world meters equal the hit position multiplied per axis by scale, plus offset. **Fixed** sets scale to zero so every hit leaves from the offset point. **Relative** sets scale to one, preserving each hit's displacement.
* **Keep incoming** sets direction to zero. Other vectors are normalized. A tint of one passes all light. Repeated crossings multiply the tint.
* The typed `rayPortal` closure accepts color, position and direction. Position supports a constant point, hit position or a mapping of hit position by constant scale and offset. Tint and direction must be constant. Groups can supply these inputs. The graph rejects mixed closures, varying tint or direction, masked or blended coverage and baked portal maps. Tint must lie in 0–1, absolute scale at most 64 and absolute offset and direction at most 1,000,000 per component.

The MCP tool `material_ray_portal` sets the same controls on an existing material by name or UUID. For example, to direct rays upward from one fixed point, use these arguments.

```json
{"material":"Window","tint":[0.5,0.25,0.75],"scale":[0,0,0],"offset":[4,0,0],"direction":[0,0,1]}
```

Omitted controls default to white tint, unit scale, zero offset and incoming direction. Replacing an unrelated graph requires `"replace":true`. Native documents containing the closure declare `ray-portal.v1` and require reader 1.12.0. GLB and USD require approval for material loss because the surface projection retains tint without redirection.

## Scope of the comparison

Each path can cross eight portals independently of its ordinary bounce count. A ninth crossing terminates that path. A camera ray trapped in a loop returns opaque black. A tinted ray reaching a transparent sky has alpha equal to one minus mean accumulated transmission. Primary surface passes describe the reached surface. Shadow rays treat portals as blockers. No through-portal light sampling, arbitrary shader-driven direction, configurable transparent bounce count, exact coincident-surface behavior or general Cycles parity is claimed. To avoid self-intersection, place the exit a short distance clear of other surfaces.

`Fixtures/Parity/RayPortal/reference.json` contains unclamped linear EXR center samples from Blender 5.3.1 build `6dba84d904e6`. Reproduce with a Blender executable on PATH.

```sh
OMP_NUM_THREADS=1 blender --background --factory-startup --disable-autoexec --threads 1 \
  --python-exit-code 1 --python Scripts/Parity/ray_portal.py -- /tmp/portal.json
cmp /tmp/portal.json Fixtures/Parity/RayPortal/reference.json
```

Two CPU captures matched byte for byte. The Cycles probe uses 8×8 orthographic frames with one sample, zero ordinary bounces and eight transparent bounces. The native probe uses 32×32 frames with one sample and one ordinary surface evaluation. Flat emitters and uniform regions isolate the transport behavior. The maximum native CPU absolute channel error across combined RGBA and emission RGB was zero over nine center samples. The cases cover unlinked inputs, a fixed exit, a relative exit, zero direction, an angled redirect, reversal, a transparent miss, a cycle and a two-portal chain. A separate Cycles control reduced transparent bounces to one and stopped that chain.

`RayPortalTests` also verifies eight versus nine crossings, crop, checkpoint resume and invalidation after edits. `PortalMetalTests` runs the same transport checks on hardware with ray tracing. On M4 Pro the Metal test passed the same nine center comparisons within 0.00001 per channel and the eight- and nine-crossing limits. These checks use uniform targets and do not cover arbitrary materials or off-center samples. `RayPortalProgramTests`, `RayPortalStorageTests`, `RayPortalToolTests` and `RayPortalExchangeTests` cover validation, persistence, undo, automation and export losses.

## Elsewhere

[Watch Sol](milestones/Elsewhere.mp4) · [View the still](milestones/Elsewhere.png) · [Open the native scene](milestones/Elsewhere.macpoly)

The arch sits in front of an opaque terracotta wall. Its material shifts hit positions 32 m along X and sends the rays along negative Z toward a separate set of hills, water, sun and birds. The shot animates the camera, sun, flock and glints over 72 frames at 24 fps. Use path tracing to see through the arch. Both geometry sets and the shader graph are in the package.

Build Release first. Generate a fresh scene with `bash Scripts/Parity/elsewhere.sh .build/new-gallery Release` or render the published package as follows. Use a new output directory. To check restart, repeat the still command with the same checkpoint folder and a different PNG filename.

```sh
cli=.build/DerivedData/Build/Products/Release/macpoly
scene=docs/milestones/Elsewhere.macpoly
out=.build/gallery-check
mkdir "$out"
"$cli" render-tiles "$scene" --frame 46 --width 1600 --height 1080 --spp 160 --bounces 8 \
  --tile-size 192 --checkpoint-dir "$out/tiles" --output "$out/print.png" --json > "$out/print.json"
"$cli" render "$scene" --clip Sol --range 0:71 --width 960 --height 648 --format mp4 \
  --engine pathtracer --spp 24 --bounces 5 --output "$out/passage.mp4"
for engine in cpu metal
do
  "$cli" render-tiles "$scene" --output "$out/$engine.exr" --engine "$engine" \
    --width 400 --height 270 --frame 46 --tile-size 128 --no-denoise --bounces 4 \
    --passes --spp 8 --json > "$out/$engine-passes.json"
done
"$py" Scripts/Parity/elsewhere_verify.py "$out"
```

Use Blender’s bundled Python for `py`. The independent EXR reader checks the material-specific Solar RGBA and scene-wide Polish X passes. Solar records the sun beyond the portal. Both renderers returned linear RGB (5.9, 3.94, 1.33) times coverage within 0.000002. CPU recorded 1,550 nonzero pixels and Metal 1,554. Their summed coverages were 1,497.625 and 1,496.5 respectively. Polish peaked at 0.90 and was zero at the sampled sun center. The still needed three tile retries. Replaying all 54 checkpoints reproduced the identical PNG. FFmpeg decoded 72 distinct movie frames.

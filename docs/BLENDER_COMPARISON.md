# Can MacPoly replace Blender on a Mac?

20 December 2026 · MacPoly commit `ab760e8` · Blender 5.3.0 Release `02f0899d78e3` · [Measurements](BLENDER_COMPARISON.json)

**For a prop or a short, keyframed mechanical animation, MacPoly is worth piloting. For a general Blender production pipeline, keep Blender.** The strongest evidence for MacPoly is an animated asset that survived a real Blender import. The biggest risks are silent loss of constrained animation and the time needed to rebuild even moderately sized meshes.

The [original specification](../specs/SPEC.md) prioritizes props, stylized environments and mechanical motion. The [9.6 release report](RELEASE_REPORT.md) claims full Blender parity. The implementation has grown well beyond the original scope, but the broader claim fails both workflow and speed checks. The reported 48–92× compositor improvement compares MacPoly versions 9.5 and 9.6. It tells us nothing about Blender's speed. The app metadata still says 9.5 and the CLI reports 1.0.0, so use the commit to identify this build.

## Where I would use each application

| Job | Recommendation | Reason |
|---|---|---|
| Model a prop, create a turntable or deliver an Apple Quick Look asset | Pilot MacPoly | Native editing, reusable materials, scripted scene creation, USDZ and ProRes are a practical combination. Check the actual recipient's file. |
| Export a short animation made with ordinary transform keys | Pilot MacPoly with a consumer test | The reference windmill passed the positional test below. |
| Export a shot driven by constraints | Keep Blender in the pipeline | MacPoly silently omitted the tested orbit. Inspect the motion in the receiving app before delivery. |
| Iterate on dense modifier stacks or large procedural scatters | Prefer Blender | Rebuilding geometry was substantially faster in Blender. MacPoly expands point instances into mesh data. |
| Rig characters, sculpt at multiple resolutions or simulate fluids | Prefer Blender | MacPoly has some of the building blocks. Major editing and simulation workflows are missing. |
| Finish a multilayer VFX shot or maintain an existing .blend pipeline | Keep Blender | Missing project compatibility, add-on runtime, pass-based compositing, tracking and sequence editing prevent a direct switch. |

## What actually crossed the application boundary

**Pass on ordinary keys.** I exported the native Windmill example with the Release CLI and imported both that GLB and the bundled GLB into separate fresh Blender scenes. At 24 fps, the Tip marker followed the [specified path](../specs/ACCEPTANCE.md) at frames 0, 6, 12, 18, 24, 30, 36, 42 and 48. Worst positional error was **0.00034 mm** against a 0.1 mm tolerance. Each import had 12 objects and one action. This checks position, leaving orientation, texture fidelity, editability and Godot acceptance open.

**Release blocker on a constrained variant.** On an independent copy, I added a 3 m, 90°/s Y-axis orbit to Tower, saved, reopened and evaluated the Turn clip. Coordinates below are in MacPoly world meters, with rounding.

| Data source | Frame 0 | Frame 24 |
|---|---|---|
| MacPoly evaluated Tower bounds center | (3, 0, 0) | (0, 0, 3) |
| MacPoly MCP `pose_evaluate.worldPosition` | (0, 2, 0) | (0, 2, 0) |
| Tower origin imported in Blender | (0, 2, 0) | (0, 2, 0) |

The fresh baseline and constrained exports were **byte-identical** in all five runs. Both exports succeeded and warned only about lighting. The discrepancy exists before Blender reads the file. The native copy retained the constraint.

[Scene evaluation](../Sources/PolyEvaluation/SceneEvaluator.swift#L137) applies constraints after computing hierarchy matrices. [MCP pose inspection](../Sources/PolyMCP/MCPTools.swift#L6287) recomputes matrices without that step while taking bounds from the evaluated scene. [GLB animation export](../Sources/PolyExchange/GLBExporter.swift#L616) iterates authored tracks. A constraint can move an object without creating a track. The first fix should make these consumers agree and require an explicit loss warning whenever a motion cannot be represented.

## Speed on the same Mac

Apple M4 Pro, 14 CPU cores, 20 GPU cores, 64 GiB, macOS 27.2.1, AC power. Lower times are better. Each row reports pooled medians from five runs of nine timed operations per application, after two warmups per case per run.

| Input quads | Fresh modifier evaluation | MacPoly | Blender | MacPoly time ÷ Blender time |
|---:|---|---:|---:|---:|
| 1,024 | Mirror X, no weld | 3.91 ms | 0.309 ms | 12.7× |
| 1,024 | Array, four total copies | 8.03 ms | 0.315 ms | 25.5× |
| 1,024 | Catmull–Clark, one level | 8.10 ms | 1.657 ms | 4.9× |
| 16,384 | Mirror X, no weld | 70.62 ms | 0.513 ms | 137.7× |
| 16,384 | Array, four total copies | 147.90 ms | 0.622 ms | 237.9× |
| 16,384 | Catmull–Clark, one level | 148.47 ms | 20.837 ms | 7.1× |

A fresh four-copy array on the larger grid takes about **nine 60 Hz frame intervals** in MacPoly before drawing. Orbiting a cached result can still feel fast. These ratios apply only to the measured operations.

**Method and limits.** Identical flat 2 m square grids, shifted +2 m on X, one UV layer, constant 3 m array spacing. MacPoly calls the Release C++ modifier API directly, including topology construction and validation. Blender recreates the modifier, then times dependency graph evaluation through obtaining a mesh with `to_mesh()`. Setup, teardown, viewport presentation and undo are excluded. Both produce the same vertex and face counts and bounds on every trial. Sorted vertex positions matched within 0.00001 m on the last trial of each case in every run. UVs, connectivity, normals and editable metadata were not compared. The two APIs do different internal work. One run showed unusually high MacPoly times, including a 364 ms median for large Mirror. All samples remain included.

**Where to profile first.** The [modifier paths](../Sources/PolyGeometry/src/pg_modifiers.cpp#L307) rebuild topology and [validate the candidate](../Sources/PolyGeometry/src/pg_mesh_core.cpp#L714). In the final three runs I separately revalidated already-built large outputs. Median validation alone took 47 ms for Mirror, 94 ms for Array and 102 ms for subdivision. This separate warm measurement identifies a promising target. It cannot assign exact percentages of the original operation. Profile memory allocation, index construction and repeated validation. Preserve full checks on published edits and untrusted inputs.

### What MacPoly's own benchmarks establish

| Release workload | Result | Samples |
|---|---:|---:|
| 250k triangles, solid, 1080p offscreen | 3.70 ms p95 | 20 |
| 1M triangles, material preview, 1080p offscreen | 14.45 ms p95 | 15 |
| 250k triangles, pick buffer and readback | 2.13 ms p95 | 30 |
| 50k triangles, proportional edit and CPU evaluation | 7.88 ms p95 | 30 |
| Native package read / save, reported payload 118.7 MiB | 476 / 95 ms median | 5 each |
| Cancel to cleanup | 29.62 ms maximum | 5 |

The native driver reported a 2.05 GiB process peak. All six workloads passed its thresholds. The [driver](../Sources/MacPolyCLI/BenchmarkCommand.swift) times offscreen frames, a pick pass and CPU evaluation. The [acceptance protocol](../specs/ACCEPTANCE.md#3-measurement-protocol) calls for actual presentation timestamps, five 30-second runs, 200 interactions of each kind, a 100 ± 1 MiB package and two hardware tiers. **Interactive FPS, input latency, launch, relative memory use and equal-quality render speed versus Blender remain unknown.** Blender also [supports Metal for Cycles](https://docs.blender.org/manual/en/5.1/render/cycles/gpu_rendering.html).

## Functional gaps by workflow

These are implementation findings unless a test is described above. Missing means I found no equivalent in this checkout. Counts help locate differences in scope. They do not translate to a percentage of parity.

| Workflow | MacPoly today | What a Blender user would miss |
|---|---|---|
| Mesh modeling | C++ edit tools, booleans, bevels, proportional editing and [15 modifier kinds](../Sources/PolyCore/Resources.swift#L158). The [default stack limits](../Sources/PolyEvaluation/ModifierStackEvaluator.swift#L155) are 5M triangles, 256 array copies and three subdivision levels. | [Shrinkwrap](https://docs.blender.org/manual/en/5.3/modeling/modifiers/deform/shrinkwrap.html), lattice deformation, multiresolution and faster dense edits. |
| Sculpting and painting | 14 brushes, masks, symmetry, filters and voxel remesh. [Sculpt mode](../Sources/MacPoly/SculptPanelView.swift#L19) requires triangulation and uses fixed connectivity during strokes. | [Multiresolution sculpting](https://docs.blender.org/manual/en/latest/modeling/modifiers/generate/multiresolution.html?highlight=multiresolution), dynamic topology and a workflow that retains an editable quad cage. |
| UVs, materials and shaders | [LSCM unwrap, painting, PBR maps and baking](../Sources/MacPoly/UVMaterialWorkspaceView.swift). Ten shader graph node kinds plus built-in surface presets. | Multi-UV and UDIM pipelines, broad shader networks and lossless material transfer. [GLB import](../Sources/PolyExchange/GLBImporter.swift#L1239) handles one UV set and maps alpha blend to a cutout with a warning. |
| Geometry Nodes | [20 kinds](../Sources/PolyCore/NodeGraphTypes.swift#L107), including group input/output. Scattering [expands copies into arrays of vertices and faces](../Sources/PolyEvaluation/GeometryNodeEvaluator.swift#L923). | General fields, reusable node groups, [nested instances](https://docs.blender.org/manual/en/5.3/modeling/geometry_nodes/instances.html) and [simulation zones with caches](https://docs.blender.org/manual/en/latest/physics/simulation_nodes.html). |
| Rigging and animation | Graph editor, clips, [eight object constraint kinds](../Sources/PolyCore/AnimationTypes.swift#L210), shape keys, skinning, two-bone IK and FABRIK. | [Action layering and blending](https://docs.blender.org/manual/en/5.3/editors/nla/introduction.html), [drivers](https://docs.blender.org/manual/en/latest/animation/), broader keyable properties and dependable export of evaluated motion. |
| Hair, particles and physics | Strand generation, five [emitter presets](../Sources/PolyCore/CurvesHairParticles.swift), cloth drape and [rigid-body baking](../Sources/PolyEvaluation/PhysicsSimulator.swift#L259) with simplified collision shapes. | Editable grooming, [fluid simulation](https://docs.blender.org/manual/en/5.3/modeling/modifiers/physics/fluid.html), soft bodies and a general shot cache workflow. |
| Rendering and compositing | Metal raster and hardware path tracer, denoising, [albedo, normal, depth and float TIFF](../Sources/PolyMetal/MetalPathTracer.swift#L599). [Seven effects](../Sources/PolyCore/CompositorGraph.swift) run in order from an [8-bit sRGB PNG](../Sources/PolyMetal/CompositorProcessor.swift#L18). Render dimension cap of 4,096 px, or 16,384 px for a single path traced picture. | [Multilayer EXR input and render layers](https://docs.blender.org/manual/en/5.3/compositing/types/input/scene/render_layers.html), [Cryptomatte](https://docs.blender.org/manual/en/latest/render/layers/passes.html), scene-linear branching composites and larger output. |
| Finishing and interoperability | [GLB, OBJ, USD/USDZ and STL](../Sources/MacPoly/MainMenuBuilder.swift#L112), movie encoding, headless CLI and live MCP. | Existing .blend projects, FBX/Alembic paths, [Python add-ons](https://docs.blender.org/manual/en/5.3/advanced/extensions/addons.html), [Grease Pencil](https://docs.blender.org/manual/en/latest/grease_pencil/introduction.html), [tracking and video editing](https://docs.blender.org/manual/en/5.3/getting_started/about/index.html). |

## Recommended order of work

1. **Protect delivered motion.** Add a regression test for the orbit above. Compare rendered transforms, MCP and Blender at intermediate frames. Bake parent-relative constrained transforms or refuse silent loss. Repeat with Follow Path, IK and parented objects.
2. **Reduce rebuild time.** Start with Array and Mirror. Profile the hot paths above, separate preview geometry from committed topology where safe, and keep instances shared until a tool requires real geometry. Rerun both grids plus a beveled production asset after each change.
3. **Measure artist-visible speed.** In both apps replay the same edits, camera orbit and animation on the same assets. Capture p50 and p95 presented intervals, event-to-visible response, peak memory and time to complete an edit. Compare Metal path tracing with Cycles Metal using matched framing, lighting and an agreed image-error threshold. Report cold and warm runs separately.
4. **Qualify one complete replacement workflow at a time.** Start with a textured prop edited from scratch, reopened, revised, animated and delivered. Then require a rigged character with layered animation, a dense procedural environment and a multilayer composite. Include an experienced artist's completion time and identify every required handoff to Blender.

## Reproduction and evidence

Run from the repository root on Apple Silicon with Xcode, Python 3 and Blender installed. Set `BLENDER` to override the default app executable. The comparison runs Blender in background factory sessions and writes copies into a fresh directory under `.build`.

```sh
MACPOLY_REPORTS_DIR="$PWD/.build/comparison" bash Scripts/check.sh all
MACPOLY_REPORTS_DIR="$PWD/.build/comparison" MACPOLY_BENCH_DIR="$PWD/.build/comparison/bench" bash Scripts/benchmark.sh
python3 Scripts/Comparison/compare.py
```

The [comparison runner](../Scripts/Comparison/compare.py) prints one run at a time. [C++](../Scripts/Comparison/modifiers.cpp) and [Blender](../Scripts/Comparison/blender.py) perform the timed operations. The [archived JSON](BLENDER_COMPARISON.json) contains five runs, common exchange results, the native benchmark and suite counts as [executed, failed]. The first two runs preceded the extra revalidation probe. The dirty flag reflects creation of comparison files during the audit. Application sources were unchanged.

The main Debug suites passed **100 CPU and 85 Metal, job, MCP and integration tests**. Recovery, exchange and CLI smoke checks passed. The generated acceptance summary marked **15 of 23 gates passed and eight unverified**. Remaining evidence includes physical input, complete external exchange, tablet, accessibility, sanitizer, two-tier performance, clean installation and final promotion. This review did not run the separate UI or sanitizer suites.

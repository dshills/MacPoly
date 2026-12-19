# MacPoly implementation plan

**Baseline 1.0 · Proposed milestones · No implementation assumed**

[Product specification](SPEC.md) · [Acceptance suite](ACCEPTANCE.md)

## 1. Delivery strategy

The first engineering proof is a saved cube. A user has to be able to change it with the mouse, undo that change, save it, quit and recover the exact same object. That small exercise passes through the editor, geometry bridge, renderer and file system. Solve ownership and coordinate errors there before adding a shelf of modeling tools.

Use the windmill in [ACCEPTANCE.md](ACCEPTANCE.md) as a continuously improving sample. Every milestone ends with a runnable build, a demonstration, regression tests, a short limitations list and a local commit for the completed work. Preserve a known-good build and fixture at every delivery boundary. Record actual time and bottlenecks after M2 and M5 before committing to calendar dates. These milestones vary greatly in effort. In particular M4 and M5 each include several separately testable tool families.

| Milestone | Depends on | Observable result | Exit tests |
| --- | --- | --- | --- |
| M0 · Prove the platform | None | Native window and four small technical experiments | T00 |
| M1 · Document core | M0 | Two independent windows with persistent, undoable scenes | T01, T02, T03 |
| M2 · Interactive prototype | M1 | Select, move and save a cube with accurate picking on Retina displays | T04, T05 |
| M3 · Editable mesh | M2 | Construct a watertight tower and roof from components | T06, T07 |
| M4 · Modeling tools | M3 | Build detailed parts and transfer a static OBJ | T08, T09 |
| M5 · Modeling preview | M4 | Edit linked blades through a modifier stack and export a static GLB | T10, T11 static |
| M6 · Surface authoring | M5 | UV-map, shade, light and exchange a textured prop | T12, T13, T11 textured |
| M7 · Sculpt | M5 | Sculpt a stone base and restore its exact prior shape | T14 |
| M8 · Motion | M5 | Animate a rotor and export a stable two-second loop | T15, T11 animated |
| M9 · Rendering and automation | M6, M8 | Render 48 frames and resume an interrupted job from the CLI | T16, T17 |
| M10 · Studio beta | M7, M9 | Complete the reference workflow, including failure recovery | T18, T19, T20 |
| M11 · Release | M10 | Ship a signed build verified on physical Macs | T21, T22 and all previous tests |

M6, M7 and M8 may proceed independently after M5 once the mesh, pose, scene and material contracts are frozen. They share a single integration fixture. Changes to common storage, shader layouts and interchange fixtures need coordinated review. Re-run every affected earlier test at integration, even if its original milestone passed.

## 2. Proposed repository and build

Use an XcodeGen `project.yml` as the target definition, shared build settings, shared app and command-line schemes, Swift 6 strict concurrency, a C++20 library with a C module map and a compiled Metal shader library. Generate the project reproducibly. Pin XcodeGen and record the Xcode and SDK versions in the build log. Build arm64 with a macOS 15 deployment target. Check the minimum OS on a real installation before promising it. Keep deployment credentials out of the tree.

```text
Config/                  xcconfig, entitlements, exported types, version and signing templates
Sources/
  PolyGeometry/          include/, C bridge, mesh, operations, UV, subdivision, queries
  PolyCore/              IDs, components, selection, transactions, command registry
  PolyEvaluation/        dependency graph, snapshots, frame sampling, render packets
  PolyStorage/           schema, package reader/writer, migration, recovery
  PolyExchange/          GLB, OBJ, loss reports, validation and conversion
  PolyMetal/             shaders, pipeline layouts, viewport, picking, offscreen passes
  PolyJobs/              snapshots, output staging, queues, manifests and progress
  MacPoly/               document, menus, workspace, tools, inspector, accessibility
  MacPolyCLI/            command parsing, JSON results and process exit handling
Tests/                   geometry, core, storage, renderer, integration, CLI and XCUITest
Fixtures/                generators, golden packages, invalid inputs, approved references
Examples/                redistributable artist projects and guided tutorials
Schemas/                 package schemas, binary layout and CLI result schemas
Scripts/                 reproducible build, checks, performance, exchange and packaging
docs/                    design decisions, user help, compatibility and release records
specs/                   SPEC.md, PLAN.md and ACCEPTANCE.md
```

These are **future paths and commands**. Add each script in the milestone where it first becomes useful. Keep build products under a configurable derived-data directory. Fail a requested gate when tools, fixtures or hardware are absent and report the missing prerequisite. Do not count a skipped check as a pass.

| Command to implement | First use | Contract |
| --- | --- | --- |
| `Scripts/bootstrap.sh` | M0 | Check tools, verify pins and generate the project without modifying system packages |
| `Scripts/check.sh unit` | M0 | Build Debug, run deterministic CPU tests, publish test results |
| `Scripts/check.sh metal` | M0 | Compile shaders, render offscreen on an Apple GPU, capture validation errors |
| `Scripts/check.sh ui` | M2 | Launch fresh test documents with isolated preferences, exercise menus, gestures and keyboard |
| `Scripts/check.sh exchange` | M4 | Compare OBJ fixtures, then add GLB validator, Blender and Godot checks at M5 |
| `Scripts/check.sh recovery` | M1 | Inject failures in disposable copies, never target an artist's documents |
| `Scripts/benchmark.sh` | M2 | Run release workloads, emit JSON samples, signposts and machine metadata |
| `Scripts/check.sh all` | M10 | Combine checks and produce a requirements report with pass, fail or unverified status |
| `Scripts/package.sh` | M11 | Build distribution artifacts, verify nested signatures, record checksums and notarization evidence |

## 3. Build milestones

### M0 · Resolve the expensive design risks

1. Create the project graph and a minimal AppKit document app. Host a SwiftUI panel next to an MTKView. Build a bundled helper that reads the same shader library. Compile debug builds with assertions and a separate sanitizer scheme.
2. Render an asymmetric triangle and a cube with an offscreen ID pass. Compare selected pixels to a CPU reference at 1× and 2× scale. Exercise a detached display, a nil drawable and a headless render. Measure readback before choosing the pick synchronization design.
3. Build a C++ indexed mesh prototype with retained immutable handles. Replace one vertex block on a worker while another reader draws the prior mesh. Verify destruction, cancellation and memory use. Compare compact snapshots and full copies on a 250,000-triangle mesh.
4. Save a small document package with NSDocument. Force interruption during staging and replacement. Verify file coordination, the dirty indicator, untitled recovery and independent window behavior. Choose one change-count authority and document how undo and saves interact.
5. Export a hand-authored asymmetric textured triangle with a known transform to a tiny GLB fixture. Open it in Blender and Godot and record expected axes, UV orientation and winding before production exporter code.

**Decision record.** Capture GPU support, device budget, bridge ownership, compiler flags, package strategy, redistribution constraints and fixture provenance. If GPU readback misses feedback targets, test CPU ray queries against a bounding volume hierarchy with GPU confirmation. If full copies exceed the budget, require page sharing before M1. Exit with T00 and retained evidence for each experiment.

### M1 · Establish one reliable editing and saving path

1. Define `DocumentSnapshot`, `ObjectID`, typed resource handles, monotonic revision, selection, command payload and diagnostic types. Implement a procedural cube with known persistent IDs. Implement add, rename, translate and delete through the same reducer used by menu actions.
2. Build a native scene outline and numeric inspector. Connect a single undo stack to NSUndoManager. Register one inverse per committed transaction. Test cancellation, redo invalidation, two windows, reentrant actions, revision races and commands routed from a focused text field.
3. Write a minimal versioned schema for the supported subset. Implement bounded binary parsing, deterministic serialization, content hashing, safe replacement, file identity checks, untitled recovery, Revert and Duplicate. Version provisional fixtures separately from release 1.0. Keep a migration fixture whenever a field changes.
4. Add a fake filesystem adapter and process-level failure harness. Inject disk-full, permission denial, stale generation, truncated reads and late save completion. Verify checkpoint retention and recovery as a copy.

**Exit.** T01–T03 pass. Demonstrate a saved rename after undo and redo and a recovered unsaved translation in a separate window. Data preservation blocks further feature work if it fails.

### M2 · Put the cube under the pointer

1. Implement camera matrices, projection round trips, world bounds, clipping, grid, axis widget, framing and focus-preserving orbit, pan and zoom. Build the workspace shell with collapsible panes and command routing. Store editor preferences outside the authored scene.
2. Emit immutable draw packets with geometry ranges, instance IDs, bounds and revision tokens. Add depth, solid shading, wireframe and overlays. Map view points to pixels using the actual drawable size and origin convention. Filter stale hits.
3. Implement object selection, hierarchy and collection operations, linked and ordinary copies, gizmos, numeric input, world/local constraints, snapping, pivots, measurement and origin editing. Add disabled reasons and accessible tree actions as each command ships.
4. Add frame and memory signposts, a 250,000-triangle generator and the first UI automation. Test zero scale, mirrored geometry, shear rejection and parent transforms. Compare direct pointer edits to equivalent inspector edits.

**Exit.** T04–T05 pass. Deliver the prototype. Save, quit, reopen and reselect the same persistent object. Keep an initial frame-time trace for comparison after each rendering change.

### M3 · Author topology interactively

1. Freeze vertex, half-edge, corner, face and attribute invariants. Implement a validator independent of editing code. Add typed remaps for created, deleted and retained elements, plus per-command inverse patches. Round-trip open boundaries and disconnected parts.
2. Add all six primitives and component picking. Implement edit cage, occlusion, X-ray, domain changes, loop/ring selection, growth, connected selection and component list navigation. Use deterministic triangulation for rendering and picking.
3. Add selection transforms, proportional editing, region extrusion, inset, delete and basic shading. Keep tool settings in a transient session. Evaluate every preview against the original base. Carry corner attributes through the topology changes.
4. Build the tower and inset roof panel in the running editor. Use randomized valid command sequences and invalid adversarial fixtures to find broken fans, stale IDs and discontinuous seams. Save minimized reproducers with fixed seeds.

**Exit.** T06–T07 pass. Require identical geometric and attribute hashes after full undo and after save/reopen. Reject malformed topology without publishing a partial patch.

### M4 · Finish the base modeling toolset

1. Deliver loop cut/slide, dissolve, capped fill and equal-count bridge as independently reviewed tool groups. Test boundaries, twist, invalid winding and warped faces. Add merge, split, weld, separate and join with explicit material remapping.
2. Implement edge bevel using local offset planes and corner patches. Bound preview widths by adjacent edge lengths and collision checks. Add segments only after a one-segment miter passes the reference cases. Make unsupported corners selectable from diagnostics.
3. Add normal orientation repair, sharp edges, flat/smooth controls, mesh inspection and user-approved repair previews. Add an OBJ reader and writer with explicit unit/axis profiles and conversion summaries. Stage imports in a new scene before insertion.
4. Add `Scripts/check.sh exchange` with a dimensional fixture and a checker of signed volume, bounds, winding, UVs and material-loss warnings. Build a detailed nacelle and bolt by hand. Confirm that the exported pieces can be reassembled in another editor.

**Exit.** T08–T09 pass. Do not accept an exporter whose only verification is reimport through the same code.

### M5 · Evaluate reusable assets and publish a modeling preview

1. Implement dependency keys and per-instance stack evaluation. Deliver Mirror and Array first, then Bevel, Solidify and Catmull–Clark. Record source correspondence and propagate material and UV attributes. Add an estimated output size before evaluating each modifier.
2. Implement stack reorder, per-stage failure reporting, cage overlay, Apply Through Here and Make Unique. Add stale-result rejection and GPU residency limits. Test an invalid prefix under a valid suffix and repeated undo across sharing changes.
3. Add bounds-checked GLB parsing, node hierarchy, binary accessors, mesh index splitting, material factors and static camera exchange. Share meshes across compatible instances. Implement conversion diagnostics with stable codes and require confirmation of losses.
4. Assemble four linked blades around one rotor. Confirm that editing one profile updates the other three and that making one unique isolates it. Validate the static GLB and inspect it in separate Blender and Godot projects. Freeze the preview schema, field layout and compatibility matrix.

**Exit.** T10 and the static part of T11 pass. Publish a local modeling preview with native examples, build steps, known import limits and evidence of correct material factors. Re-estimate remaining work using measured geometry and export costs.

### M6 · Surface, shade and light a shot

1. Implement the split UV editor over shared face/corner selection. Start with box projection and a four-color asymmetric checker. Add planar and cylindrical projections, chart boundaries, seams, a sparse unwrap solver and pinned packing. Detect degenerate charts before solving.
2. Add the material library, embedded image store, validation, deduplication, map roles and a preview sphere. Implement relinking and repair mode. Build texture caching keyed by content hash, sampler and color interpretation. Retain original source bytes for delivery.
3. Implement camera and light inspectors, environment presets, physical light controls, shadow passes, normal maps, linear shading, exposure and tagged output. Test roughness extremes, alpha masking, mirrored transforms, tangent discontinuities and missing inputs.
4. Extend GLB exchange for materials, images, texture coordinates, samplers and lighting warnings. Verify the same painted quadrant on the same blade in all three tools. Capture the camera preview and a neutral material chart for image comparison.

**Exit.** T12, T13 and the textured part of T11 pass. Texture the tower and the linked blades. Move the native project to another folder after making the original textures unavailable and reopen successfully.

### M7 · Add a bounded sculpt workflow

1. Build a spatial index over triangulated base geometry. Refit dirty branches after deformation. Detect and reject degenerate results. Add a triangulation offer, linked-instance warning and preview cage.
2. Implement resampling, radius, falloff, pressure, front-face tests, symmetry and masks. Add Draw, Smooth, Grab, Inflate and Mask using the same stroke transaction. Map a mouse or trackpad to constant pressure and replay captured tablet samples in tests.
3. Patch touched regions only, refresh normals and bounds, defer heavy downstream stacks until release and make canceled strokes memory-neutral. Sculpt a weathered stone base for the reference scene.

**Exit.** T14 passes including symmetry-plane vertices, masked borders, exact undo and a real pressure-sensitive device check. A missing tablet run remains unverified.

### M8 · Animate and exchange transforms

1. Add clip resources, tick conversion, typed curves, loop and hold semantics, quaternion continuity and a functional pose evaluator. Verify random access before adding playback. Ensure the evaluator produces the same pose regardless of the preceding sample.
2. Build a timeline, dope sheet, scalar curve editor and transform channel controls. Add move, scale, copy, tangent editing, collision policy, Auto Key and keyframe undo. Preserve the saved rest pose while scrubbing.
3. Sample display time from a monotonic clock. Render offline from exact frame numbers. Add GLB channels and animation samplers, an explicit terminal key, baking error checks, target-specific loss warnings and pose comparisons.
4. Animate the rotor from frame 0 to the terminal key at 48, leaving the playback end at 47. Check that all intermediate poses rotate in one direction and that the first frame of the second cycle joins without a duplicate image.

**Exit.** T15 and the animated part of T11 pass. Save an independent consumer report containing node transforms at known times, clip duration, endpoint and interpolation.

### M9 · Deliver reproducible output

1. Share full-quality passes between the onscreen camera and offscreen target. Implement spatial samples, transparent clear, sRGB encoding, image tagging and deterministic frame naming. Compare sample pixels, silhouettes and shadows with approved references.
2. Add a frozen-snapshot job queue, disk space and collision checks, staged frame writes, digests, resumable manifests, cancellation and progress. Test changing the active scene, closing a document and failing a GPU command during a render.
3. Deliver the bundled executable and schemas for validate, inspect, export and render. Use identical conversion reports and output writers. Route all status and errors through the documented output contract. Verify rendering from a fresh process with no editor window.
4. Provide a small script that validates the example, renders a 48-frame turn and exports an animated GLB. Keep it independent of UI automation. Capture outputs and demonstrate recovery from a simulated full disk.

**Exit.** T16–T17 pass. A resumed sequence matches a complete sequence on the same build and device. A saved CLI export and equivalent UI export have the same decoded scene semantics.

### M10 · Qualify the studio beta

1. Integrate the full example and tutorial. Add an empty document first run, command search, shortcuts, error navigation, accessible labels and keyboard alternatives wherever missing. Run the workflow using a trackpad, then keyboard navigation and VoiceOver.
2. Lock package version 1.0 after restoring every preview project into a new copy. Add corrupt, future-version and unknown-field fixtures. Run fault injection, fuzz testing, leak checks, concurrency sanitizers and repeated open/edit/close loops.
3. Profile the specified workloads on both physical Mac tiers. Use Instruments to isolate CPU, GPU, allocation and I/O bottlenecks. Track cache invalidation counts and resource lifetimes before changing algorithms. Record each failed target and rerun the original workload after correction.
4. Give a tester the app, the tutorial and an empty folder. Observe whether they can reproduce the deliverables without engineer intervention. File missing task paths, data surprises and unexplained conversions as defects. Update the manual and known limitations.

**Exit.** T18–T20 and the integrated suite pass. Produce a beta package, sample, validator output, screenshot set, performance report and open issue list. Resolve all release-blocking defects before M11.

### M11 · Release and maintain

1. Freeze the schema, minimum OS, dependency versions, licenses and signing identity. Verify the publisher namespace and distribution branding. Produce a reproducible unsigned archive before signing. Keep signing and notarization separate from ordinary builds.
2. Package examples, offline help, notices, CLI and shaders. Sign, notarize, staple and verify the image. Install from the downloaded artifact under a fresh user on the oldest and current supported systems. Disconnect networking for the full workflow after the download.
3. Re-run T00–T22 on the final candidate where applicable. Document any machine-specific deviation. Record archive and disk-image digests, update notes, migration examples, supported exchange subset and recovery steps. Retain the previous signed installer and the ability to open pre-upgrade copies.
4. Stop distribution on a confirmed data-loss or silent-corruption report. Preserve the reproducer with consent, ship a regression first, then validate the repaired reader and recovery instructions against copies. Do not downgrade a newer package in place.

**Exit.** T21–T22 pass with no unverified release requirements. Producing or distributing a public release is future work requiring the publisher's credentials and release decision.

## 4. Quality controls throughout implementation

- **Per change** — Run the smallest affected test group, the full CPU suite and a deterministic scene replay. Include a failing regression before fixing a geometry or persistence bug. Every command must include invalid input, preview cancellation, undo and save/reopen coverage.
- **Per integrated milestone** — Build from a clean checkout, execute its demonstration, rerun earlier related consumer tests and attach reports to the exact revision. Log OS, SDK, tool versions, device and fixture hashes. Keep machine-generated traces out of source control except approved small references.
- **Nightly on dedicated Macs** — Run the randomized geometry corpus, storage corruption set, headless frame comparison, Metal validation, performance samples and rotating sanitizer runs. Use a disposable test account for UI and recovery tests.
- **Before promoting a build** — Review changes to schemas, shader ABI, golden files and consumer tolerances with a written rationale. A changed golden needs a visual comparison and an explanation. No blanket numerical tolerance increases.

| Risk | Early signal | Response and decision point |
| --- | --- | --- |
| Topology corruption | A randomized inverse loses a seam or produces a broken twin | Minimize the sequence, block the operation on that input and repair it before its milestone exits |
| Bevel and unwrap complexity | Frequent unsupported corners or singular charts in the sample | Test bounded cases at M3, evaluate a pinned library and document unsupported inputs before M4/M6 |
| Unified memory pressure | Duplicate CPU/GPU copies or long activation stalls | Measure ownership at M0, page mesh edits, instance buffers and evict derived resources at M5 |
| Incorrect cross-tool output | Validator passes while a consumer shows flipped textures or reversed motion | Keep an independent numeric probe and rendered asymmetric marker in both consumers |
| Lost saves under concurrency | Generation advances during Save or files disagree with the manifest | Serialize writes, recheck versions under coordination and rerun process interruption tests at M1 and M10 |
| Large release scope | An optional experiment displaces save, edit, exchange or recovery work | Preserve the modeling preview as a useful deliverable. Rebaseline the written scope and tests before changing any 1.0 commitment |

## 5. Expansion after 1.0

Each track starts from the qualified 1.0 editor. Introduce a versioned capability flag before storing new data. Preserve earlier readers' refusal behavior. Qualify each track with its own sample and publish a compatibility table before merging it into a release.

| Order and dependency | Engineering sequence | Gate |
| --- | --- | --- |
| A · Character tools after M8 and M11 | Add joint hierarchy and inverse bind matrices, CPU reference skinning, GPU deformation, weight normalization and painting, morphs, constraints, then blending and glTF skin exchange | A two-bone test and walk cycle match joint endpoints and sampled vertices within 1 mm after import in Godot |
| B · Modeling depth after M11 | Add curve evaluation, bevel profiles and sweeps. Evaluate Boolean predicates against coplanar fixtures. Add remeshing, detail transfer, paint layers and high-to-low baking | Edit a swept profile through a cut, rebake normals and verify seams, undo and project migration |
| C · Nodes after M11 | Specify typed ports, field domains, cycle rejection and deterministic seed handling. Implement instancing and reusable groups before user-defined graphs or shader compilation | The same seed and source produce identical placement hashes in GUI and CLI. A cycle identifies its exact ports |
| D · Production renderer after M11 | Write a small CPU integration reference. Probe Metal ray tracing, implement progressive sampling, environment importance sampling, denoise and linear output. Add motion blur and pass export | Reference radiance tests with fixed confidence limits, convergence curves and matched linear EXR channels. Retain raster fallback |
| E · Simulation after C | Build fixed-step scheduling, collision acceleration, cache identity and invalidation. Start with rigid bodies and cloth. Prototype particle, hair and volume solvers independently | Replaying an unchanged cached shot produces identical transforms. Changing one collider invalidates dependent frames only |
| F · Finishing after D | Implement frame graph, masks, tracking and compositing, then timeline strips, synchronized audio and movie encoding using [AVAssetWriter](https://developer.apple.com/documentation/avfoundation/avassetwriter) | A ten-minute test slate has correct frame count and audio markers within one video frame |
| G · Extensibility after M11 | Publish a stable local command protocol, isolate scripts from document opening, add capability grants, evaluate USD interoperability and asset indexing | A script builds the example through supported commands. A denied file read and failed extension leave the document usable |

## 6. First development session

Start with M0. Create the shared schemes and a single unit test for the cube's vertex, edge and face counts. Make one native window draw the asymmetric reference triangle. Read back the center pixel at two scale factors. Save a document with one object, reopen it in a clean process and compare IDs. Record the first failing assumption and its resolution in the platform decision record. That evidence determines which part of M1 needs attention first.


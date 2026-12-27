# MacPoly · Phased implementation plan for Blender parity

Proposed program · 20 December 2026 · [Product specification](BLENDER_PARITY_SPEC.md) · [Acceptance protocol](BLENDER_PARITY_ACCEPTANCE.md) · [Baseline audit](../docs/BLENDER_COMPARISON.md)

## 1. Purpose, priorities and non-goals

Deliver a sequence of usable native workflows while closing every measured gap against Blender. **First prevent silent loss of work, then remove measured performance bottlenecks, then expand production capability.** Protect current projects and existing examples at every step. New showcases, template counts and renamed commands do not earn completion credit.

This plan starts at `ab760e8`. Phase numbers indicate integration order and ownership, with independent work identified below. A phase is a program of work with multiple tested changes. It is not a calendar sprint. There is no assumption about team size or launch date. Use P00 to establish capacity from actual delivery and profile data. Estimate remaining work in engineering weeks by subsystem after the first working slice of each high-risk area. Reforecast at each demonstration using completed work per iteration, open dependencies and access to both physical Mac tiers.

### Reading the plan

- **Start** means the listed prerequisites have stable interfaces and the specific input fixtures needed by the next phase. Build consuming features against tested contracts, without waiting for every upstream benchmark to qualify.
- **Integrated** means the implementation and failure handling are in the main build, the saved data reopens correctly, tests and a recorded demo exist, and any missed speed or compatibility targets have explicit open items. A known silent-loss path must be disabled or fixed before integration.
- **Qualified** means the complete Q cases, inherited regressions and applicable paired speed gates pass on the required configurations. A missing gate stays open even after downstream work starts. No stage of feature development waives full parity criteria.
- Every proposed new component gets a target in [project.yml](../project.yml), maintained dependencies and tests. Extend the current targets first. Generate Xcode files through the existing bootstrap workflow. Keep each change reviewable, record before/after results and commit each tested milestone separately. Do not combine benchmark changes with unexplained baseline replacement.

## 2. Phase requirements and dependency map

The listed owner is the engineering discipline responsible for acceptance. Roles describe responsibilities, with no implied headcount. Each row includes its matching tests and inherits the cross-cutting controls in section 5.

| Phase | Start after | Lead | Requirements | Tests | Integrated outcome |
|---|---|---|---|---|---|
| P00 | — | QA and tools | B01, B02 | Q01, Q02 | Reproducible inventory, comparison and claim policy |
| P01 | P00 | Animation and exchange | B03, B04 | Q03, Q04 | Constrained motion matches exported motion |
| P02 | P01 | Core and storage | B05, B06 | Q05, Q06 | Migratable projects and incremental evaluation |
| P03 | P02 | Geometry | B07, B08 | Q07, Q08 | Compact evaluated meshes and measured modifier speed |
| P04 | P02 | Metal and app | B09, B10 | Q09, Q10 | Presented response and document budgets |
| P05 | P03, P04 | Modeling | B11, B12 | Q11, Q12 | Editable hard-surface and curve workflows |
| P06 | P03, P04 | Procedural geometry | B13, B14 | Q13, Q14 | Fields, groups and shared nested instances |
| P07 | P03, P04 | Surface and look development | B15, B16 | Q15, Q16 | Multi-map painting, baking and material graphs |
| P08 | P05, P07 | Sculpt and grooming | B17, B18 | Q17, Q18 | Reversible multiresolution, dynamic topology and guides |
| P09 | P02, P04 | Character and animation | B19, B20 | Q19, Q20 | Rig editing, drivers and layered actions |
| P10 | P04, P06, P07 | Rendering | B21, B22 | Q21, Q22 | Comparable lighting, linear color and pass output |
| P11 | P10 | Compositing and jobs | B23, B24 | Q23, Q24 | Composable shots and recoverable deliveries |
| P12 | P06, P08, P09 | Simulation | B25, B26 | Q25, Q26 | Baked physical effects, grooms and volumes |
| P13 | P09, P11 | Finishing | B27, B28 | Q27, Q28 | Tracked, drawn, edited and synchronized film |
| P14 | P02, P05, P07 | Assets and exchange | B29, B30 | Q29, Q30 | Linked libraries and verified interchange profiles |
| P15 | P02, P14 | Platform and interoperability | B31, B32 | Q31, Q32 | Scripting, isolated extensions and editable project migration |
| P16 | P00–P15 | Product, accessibility and release | B33, B34 | Q33, Q34 | Independent qualification and release decision |

**Concurrency.** After P02 run P03 and P04 together. After both interfaces stabilize split modeling, procedural and material work. Start P09 as soon as the scene and interaction contracts exist. Share graph editing and type infrastructure across P06, P07, P09 and P11, with one owner for socket versioning. P06 initially uses a reference single-step state adapter. P12 replaces it with the shared cache service. P10 uses frozen groom and volume fixtures until live P08/P12 output is available. P14 and P15 add new profiles as later data types arrive. Require final integrated reruns after all producers converge.

**Start risk investigations in P00.** Check .blend read/write feasibility, bundled Python compatibility, FBX and volume round trips, OpenEXR and color libraries, subdivision kernels, simulation choices and paired presentation capture. Each investigation must produce a working minimal fixture, measured failure boundary, dependency and redistribution assessment, estimated cost and a decision record. Do not defer the discovery of a project-format or runtime blocker until P15. Isolate experiments from production documents.

## 3. First implementation sequence

### P00 · Establish a trustworthy baseline

1. Rebuild the Release application and CLI from a recorded revision. Record Xcode configuration, executable hashes and the exact Blender build. Generate one version value for the app, CLI, MCP, packages and reports. Amend release language to list verified workflows, unknowns and known defects.
2. Keep [the original paired scripts](../Scripts/Comparison/compare.py) and input evidence reproducible. Add a separate campaign driver, fixture manifest, comparison schema, raw event writer and offline verifier. Create isolated preferences and output roots. Preserve the original result format for historical comparisons.
3. Build a catalogue generator from Blender's registered types, visible menus and operator metadata. Hand-map editors, gestures, optional parameters and bundled file profiles. Create a missing-capability queue ordered by affected workflows. Each record includes reference ID, MacPoly command or missing behavior, constraints, data ownership, test owner, phase and evidence.
4. Promote the normal and orbit Windmill files into deterministic recipes. Add the larger grids, curved test, textured prop, material ball, rig, scatter, interior, solver tank, plate and timeline as versioned recipe entries. Bake approved reference observations separately. Use redistributable synthetic inputs and record provenance.
5. Run two identical controls plus an intentionally degraded control. The verifier must recognize a missing texture, a reused cached result and a deliberate delay. Record original T00–T22 coverage directly from actual evidence, with separate UI, hardware, sanitizer and external-consumer results.

**Exit.** A second operator must regenerate inputs, reproduce the current failure and recompute a verdict without the development environment's preferences. Existing offscreen results are labeled as diagnostics. If capture cannot see both apps' presented frames, keep that comparison unverified and use an external high-speed observation method.

### P01 · Fix the animation delivery blocker

Do the export guard immediately once the P00 motion fixture is frozen. It does not depend on completion of the rest of the catalogue.

| Change | Implementation location | Required proof before moving on |
|---|---|---|
| 1. Preserve the failure | [Evaluation tests](../Tests/PolyEvaluationTests/PolyEvaluationTests.swift), [MCP tests](../Tests/PolyMCPTests/PolyMCPTests.swift), [GLB tests](../Tests/PolyExchangeTests/PolyExchangeTests.swift) | Separate failures for stale world position, omitted orbit and false success. Passing baseline for authored keys. Keep the original native package untouched. |
| 2. Stop silent delivery | [GLB exporter](../Sources/PolyExchange/GLBExporter.swift), [USD exporter](../Sources/PolyExchange/USDExporter.swift), [CLI](../Sources/MacPolyCLI/ExportCommand.swift) and export sheets | Until baking works, identify affected channels and block normal export before writes. Existing lighting approval cannot approve motion loss. |
| 3. Unify evaluation | [Animation evaluator](../Sources/PolyEvaluation/AnimationEvaluator.swift), [scene evaluator](../Sources/PolyEvaluation/SceneEvaluator.swift), [packets](../Sources/PolyEvaluation/RenderPacket.swift) | Introduce the evaluated-scene contract, dependency order and cycle diagnostics. Pass chain, parent, camera, negative-scale and scrub cases. |
| 4. Remove consumer drift | [MCP tools](../Sources/PolyMCP/MCPTools.swift), picking, framing, bounds, rigging, viewport and jobs | Route all queries through evaluated transforms. Compare the same origin and the same bounds separately. Add distinct raw-pose fields for authoring use. |
| 5. Bake evaluated motion | GLB export planning and bounded sampling, USD time samples, current-pose adapters | Include targets without authored keys, derive local channels from exported parent space, preserve step boundaries and validate reconstruction. Subdivide failed intervals at most 12 levels under B04. |
| 6. Verify externally | [Blender probe](../Scripts/Comparison/blender.py), new Godot consumer, USD reader and validator | Assert position and orientation numerically at all required times. Require a nonzero verifier exit on drift. A byte difference alone is insufficient. |

**Exit.** Demonstrate the mechanical export on a relocated project. Preserve the native constraint for editing. Re-enable affected routes only after qualified bake or explicit unsupported-feature handling. Verify hard cases involving parent constraints, IK, Follow Path, optics and animated topology again after P09 and P12.

### P02 · Stabilize the data and evaluation contracts

1. Extend [DocumentModel](../Sources/PolyCore/DocumentModel.swift), [DocumentReducer](../Sources/PolyCore/DocumentReducer.swift) and [TransactionHistory](../Sources/PolyCore/TransactionHistory.swift) with change domains, stable property references, inverse patches and preview ownership. Start with one linked mesh and verify cross-window isolation.
2. Add feature registration and migration tests to [storage](../Sources/PolyStorage/PackageMigration.swift) and [schemas](../Schemas). Keep older readers safe. Implement read-only preservation, copy migration and interrupted-write recovery before enabling writes for a new feature.
3. Implement the dependency planner, bounded scheduler, per-key cache leases and an uncached reference path. Introduce one dependency class at a time, starting with transforms and mesh positions. Add structured counters and a differential replay mode.
4. Add a resource broker for CPU scratch, GPU residency, cache files and background jobs. Give foreground interaction priority. Make over-budget refusal actionable before expensive expansion.

**Exit.** A complete regeneration and incremental rebuild agree on the same seeded command history. Migration and save failure never alter the sole recoverable source. An invalid cache drops to the reference path without changing authored state.

### P03 · Close the measured geometry gap

Use [mesh core](../Sources/PolyGeometry/src/pg_mesh_core.cpp), [modifiers](../Sources/PolyGeometry/src/pg_modifiers.cpp), [the C boundary](../Sources/PolyGeometry/include/poly_geometry.h) and [stack evaluator](../Sources/PolyEvaluation/ModifierStackEvaluator.swift) as the initial scope.

1. Instrument allocation, attribute copying, index rebuild, validation, triangulation, normals, cache access and handoff with trace IDs. Measure inline spans. The audit's separate warm validation medians of 47, 94 and 102 ms justify profiling. They cannot be subtracted from total durations.
2. Implement an immutable indexed buffer path for evaluated geometry. Store offsets and contiguous corner indices instead of transient per-face allocations. Retain an adapter to the existing editable mesh and validate round-trip identities. Introduce debug differential comparison against the old path.
3. Rewrite Array first using deterministic destination offsets and parallel range fills. Optimize non-welded Mirror by sharing template data, applying reflected transforms and correcting winding, normals and tangent signs. Implement weld and bisect as distinct cases with seam checks.
4. Cache Catmull–Clark topology and stencils separately from changing positions. Compare a specialized implementation against a pinned subdivision library on boundaries, creases, face-varying UVs and extraordinary vertices. Select with evidence. Preserve edit cage provenance and full-quality apply behavior.
5. Replace redundant index construction and repeated whole-graph checks with a single validated publication boundary. Keep full validation on commits and external data. Instrument touched regions and run both validators on the mutation corpus. Port the representation through stacks, bevel, Boolean, remesh and deformation.
6. Benchmark with caches disabled, with one dirty operand and with the output already resident. Force downstream coordinate and corner reads on both sides. Include a separate complete apply, undo and save to expose deferred costs.

| Checkpoint on the original larger grid | Mirror | Four-copy Array | Subdivision | Meaning |
|---|---:|---:|---:|---|
| First engineering budget | 16 ms | 32 ms | 50 ms | Find gross remaining overhead |
| Second engineering budget | 2 ms | 3 ms | 25 ms | Review memory traffic and publication cost |
| Audited Blender medians | 0.513 ms | 0.622 ms | 20.837 ms | Historical orientation only |
| Qualification | ≤1.00 | ≤1.00 | ≤1.00 | Upper paired time ratio against the current matched run |

The interim budgets are proposed debugging milestones on the audit Mac. Beating them does not earn parity. If either compact or editable output misses its applicable gate, retain the successful path and keep the failed case open. Never switch a materialized comparison to an instance count.

### P04 · Make interaction and document costs observable

1. Trace event receipt through [ViewportNSView](../Sources/MacPoly/ViewportNSView.swift), evaluation, [Metal draw](../Sources/PolyMetal/MetalViewportRenderer.swift), presentation and [picking](../Sources/PolyMetal/PickService.swift). Associate each displayed frame with revision, input serial and quality. Cross-check with the external capture from P00.
2. Add partial uploads, persistent instance and pick tables, resource leases, stale-frame rejection and frame pacing. Benchmark a moving camera separately from a changing stack. Preserve selected IDs through topology changes and viewport resizing.
3. Profile [package reads](../Sources/PolyStorage/PackageReader.swift), [writes](../Sources/PolyStorage/PackageWriter.swift), resource decode, app activation and first usable interaction. Remove redundant copies and serial waits. Keep verification, disk flush and coordinated replacement.
4. Run W02–W04 while canceling a background render and switching documents. Repeat on both physical tiers with tracing disabled for the recorded timing pass except calibrated measurement probes.

**Exit.** Actual presented evidence, responsiveness, memory and persistence outcomes are available separately for all required tiers. Disable a failing incremental path at its boundary and fall back to the verified full update until corrected.

## 4. Production capability phases

### P05 · Modeling, curves and scene construction

1. Define a shared edit-operation contract for input selection, live preview, constraints, numeric override, topology remap and undo. Close missing inventory entries in [modeling](../Sources/PolyGeometry/src/pg_modeling.cpp) and selection. Add simultaneous object editing and target-aware snapping.
2. Add a reusable nearest-surface and ray query index. Deliver [shrinkwrap](https://docs.blender.org/manual/en/5.3/modeling/modifiers/deform/shrinkwrap.html), retopology, lattice and attribute transfer. Test degenerate faces, concavity, mirror boundaries and target deletion.
3. Introduce persistent curve, text, surface, volume and metaball objects alongside meshes. Separate authoring data from derived tessellation in [curve generation](../Sources/PolyCore/CurvesHairParticles.swift) and [geometry](../Sources/PolyGeometry/src/pg_curves_text.cpp). Add shared collections, scene and layer selection, hierarchy and visibility tools.

**Exit.** Hand-build a hinged enclosure and curved lettering, then revise their driving dimensions after reopening. Preserve a working editable source when converting or applying a stack. Record a timed artist walkthrough.

### P06 · Geometry Nodes and instancing

1. Extend [graph types](../Sources/PolyCore/NodeGraphTypes.swift) with stable sockets, version adapters, field contexts, attribute lifetimes and group interfaces. Build validation, cycle reporting, constant folding, common subexpression reuse and deterministic random streams. Start with a CPU reference interpreter.
2. Replace eager expansion in [GeometryNodeEvaluator](../Sources/PolyEvaluation/GeometryNodeEvaluator.swift) with prototype tables and nested transform paths. Update bounds, picking, raster draws, ray-tracing acceleration and export in one vertical slice. Add an explicit realization node and enforce allocation estimates only when expanding.
3. Add field domains and operations in catalogue batches. Implement spreadsheet inspection, reusable groups, nested iteration and simulation interfaces in the [node editor](../Sources/MacPoly/NodeGraphEditorView.swift). Attach a small native example, an equivalent reference graph and negative cases to every batch.

**Exit.** Deliver a seeded forest, vary density and geometry independently, inspect one element, realize a subset and resume a cached simulation. Rerun with P12 caches and P14 interchange. If shared output is unsupported downstream, offer a bounded explicit bake.

### P07 · Surface authoring and shader fidelity

1. Change the single-map assumptions across mesh codec, corner operations, [UV tools](../Sources/PolyGeometry/src/pg_uv.cpp), binding schema, [paint engine](../Sources/PolyCore/TexturePaintEngine.swift), renderer and GLB importer. Migrate legacy data to a default layer and keep layer identity stable through reorder.
2. Add tile-aware painting, gutters, channel masks, undo patches and memory paging. Extend [texture baking](../Sources/PolyGeometry/src/pg_bake.cpp) with cages, coverage diagnostics and deterministic sampling. Check normal-map handedness on reflected meshes.
3. Build a typed material representation over [ShaderGraphCompiler](../Sources/PolyEvaluation/ShaderGraphCompiler.swift). Route it to raster, path trace and bake backends. Add reference closure tests, image color roles, transparency and approximation badges. Integrate a shared color service with P10.

**Exit.** Paint, bake, revise and export a two-map, four-tile prop. Verify independent texture orientation and alpha. Keep original graph and maps when producing a limited target. Run the native asset demonstration with the available delivery paths.

### P08 · Sculpt and groom

1. Add subdivision-level displacement and sparse brush patches to [sculpt](../Sources/PolyGeometry/src/pg_sculpt.cpp). Use the P03 stencils and partitioned spatial queries. Deliver quad-preserving level edits before changing topology tools.
2. Implement adaptive local refinement, detail sampling, attribute transfer, mask and face-set handling. Preserve established fixed-resolution operation for existing triangle meshes. Introduce explicit duplicate, reprojection and rollback when changing modes.
3. Replace generator-only hair input with root bindings and editable guides. Share brush sampling, tablet dynamics and undo. Connect groom deformation to P09 rigs, P10 rendering and P12 physics as those interfaces arrive.

**Exit.** Sculpt around seams, change the base cage, restore detail, groom a moving surface and recover from an invalid rebind. Check live brush delay and memory growth on recorded and physical tablet sessions.

### P09 · Character production and nonlinear animation

1. Extend [rig resources](../Sources/PolyCore/RiggingTypes.swift), [skinning](../Sources/PolyEvaluation/SkinningEvaluator.swift) and editor commands with bone editing, bind repair, pose controls, weight painting, normalization, corrective shapes, retargeting and pole-aware switching.
2. Add rational time mapping, stable animatable paths and action slots. Migrate a legacy clip into a single equivalent strip. Implement layer evaluation, driver dependencies and cyclic invalidation in the P01 service. Include pose-space and parent conversion tests.
3. Extend the [timeline](../Sources/MacPoly/TimelineWorkspaceView.swift) with action tracks, curve and strip editing, motion paths and bake. Bake and compare actual deformed motion for constrained rigs. Validate export influence limits and named losses.

**Exit.** Layer a reach over a walk, retarget to a second skeleton, blend between IK and FK, edit a corrective, deliver a baked clip and verify the imported pose and surface independently. Retain the editable source.

### P10 · Rendering, passes and color

1. Freeze lighting units, lens model, transforms and analytic reference scenes. Deliver a shared linear color pipeline and pinned color configuration with a documented legacy view. Implement channel metadata and an independent EXR validation route before expanding effects.
2. In [raster](../Sources/PolyMetal/SceneRenderEncoder.swift) and [path tracing](../Sources/PolyMetal/MetalPathTracer.swift), trace scene compilation, acceleration build/refit, shading, sampling, denoising, readback and encoding. Prioritize the largest measured term per fixture. Match light transport, animated geometry, volumes and hair. Qualify the fallback independently.
3. Add render layers, matte IDs, light groups, effect passes and multichannel film accumulation. Use tiled out-of-core output, overlap margins and resumable deterministic sampling to raise the resolution ceiling. Reassemble 8K output and compare with a full-frame crop.

**Exit.** Deliver reproducible product and interior shots including passes. Publish EEVEE and Cycles comparisons separately, with raw, denoised and displayed evidence. Preserve old color rendering for old projects where required.

### P11 · Compositor and jobs

1. Add versioned ports, pass references, color and alpha contracts, region dependencies and cache keys to [compositor data](../Sources/PolyCore/CompositorGraph.swift). Translate old chains to a compatibility graph with explicit input and output transforms.
2. Replace the mandatory PNG round trip in [processing](../Sources/PolyMetal/CompositorProcessor.swift) with shared linear textures and a CPU oracle. Deliver branching, file and scene inputs, matte, masking, keying, transforms, time-dependent effects, preview and file outputs in interoperable batches.
3. Extend [render manifests](../Sources/PolyJobs/RenderManifest.swift), queue and [movie encoder](../Sources/PolyJobs/MovieEncoder.swift) with dependencies, worker tasks, pass groups, timeline timecodes and atomic publication. Inject interruption before and after every durable boundary.

**Exit.** Grade an isolated object from EXR, combine two scenes, revise one branch, cancel a sequence, reopen and resume without changing completed valid frames. Compare playback, encoded metadata and alpha externally.

### P12 · Physical simulation and caches

1. Move [current simulation](../Sources/PolyEvaluation/PhysicsSimulator.swift) behind a common step, checkpoint, restore and invalidation protocol. Deliver disk quotas, versioned chunk manifests, deterministic seeding, bake controls and independent frame reads before expanding solvers.
2. Add collision broad and narrow phases, joint constraints, cloth self-contact, soft bodies, interacting particles, guide dynamics and field forces. Validate against analytic tests and measured scene-scale tolerances. Connect P06 zones to the same infrastructure.
3. Integrate or implement sparse grid and particle solvers. Stage delivery as sealed liquid, moving collider and surface mesh, then smoke, thermal fields and fire. Add volume interchange, display and rendering. Record wall time, peak bytes, disk consumption, conservation and visual review for each resolution.

**Exit.** Change a collider mid-shot, reuse the valid prefix and regenerate the correct suffix. Match uninterrupted output after cache eviction and reload. Corrupt one chunk and repair deterministically or report exactly what must be rebaked.

### P13 · Tracking, drawing, video and sound

1. Add an exact-time media service with source identities, frame indexing, audio, proxies and color interpretation. Implement marker editing, optical calibration, solve quality, stabilization and tracked masks. Feed solved cameras and lens parameters through the P01 scene service.
2. Add a stroke data model, pressure tools, layer exposure sheet, materials, fills, interpolation and line effects. Route strokes into scene depth, passes, animation and the compositor.
3. Implement non-destructive timeline strips, nested scenes, channel edits, transitions, speed changes and mix automation. Use originals at delivery. Verify decoder delay, offline media diagnostics, timecode and frame accuracy with an independent player and sample reader.

**Exit.** Track a plate, insert a rendered prop, draw an animated overlay, composite, synchronize, trim and deliver a movie. Revise the underlying prop once and re-render only invalidated work.

### P14 · Libraries and exchange

1. Add catalogs, previews and stable external asset identities to [AssetLibraryView](../Sources/MacPoly/AssetLibraryView.swift) and storage. Implement append versus link, local overrides, three-way resync, conflict UI and pack/relink. Validate an offline archive before unmounting a source.
2. Extend [exchange types](../Sources/PolyExchange/ExchangeTypes.swift) into a versioned capability registry. Have all import/export entry points consume the same conversion plan. Qualify GLB and USD first, followed by external glTF, OBJ sidecars, STL, PLY, Alembic, FBX, SVG, VDB and remaining inventory profiles.
3. Build bidirectional fixtures and a supported-field matrix for each version and consumer. Test imported files from outside MacPoly. Revalidate skin and NLA after P09, material passes after P10, simulation after P12 and motion editing after P13. Record measured conversion outcomes in help and the API.

**Exit.** Two shots share a rig and survive a conflicting upstream change. Deliver portable copies and retrieve them in clean consumer sessions. All unsupported channels appear in preflight before the output changes.

### P15 · Extensions and migration

1. Implement command schema generation from [the registry](../Sources/PolyAutomation/CommandRegistry.swift). Publish typed handles, scoped transactions, bulk buffers, cancellation and event subscriptions. Create a Python client and adapters for documented Blender API workflows. Version breaking changes with migration examples.
2. Add isolated extension workers, manifests, grants, installation review, disable/revoke controls, safe mode and log redaction. Test a panel, a batch operator and an importer. Kill the worker during an edit and verify transaction rollback and bounded restart.
3. Use the P00 project-format investigation to implement read-only inventory first, then editable objects and resources, followed by linked blocks, stacks, actions, graphs and safe writes. Compare independent object graphs and downstream edits. Preserve opaque data only with evidence. Track bundled interface coverage and incompatible third-party calls explicitly.

**Exit.** Migrate an actual reference production file, make changes in both products, automate a batch and rerun on an offline Mac without Blender. A helper-dependent route stays labeled as assisted conversion. A failed format or scripting spike leaves the relevant claim blocked and the native work proceeds independently.

### P16 · Independent qualification

1. Freeze the supported inventory and candidate revisions. Compare against the initial Blender reference and the then-stable version. Assign every newly discovered gap to its owning phase and rerun impacted tests. Archive exact binaries, inputs, compatibility notes and reports.
2. Run the five delivery demonstrations, all applicable original gates, complete Q matrix, artist cohorts and physical hardware campaigns. Conduct keyboard, VoiceOver, mixed-display and tablet walks. Run signing, upgrade, crash, recovery and clean offline launch from a standard account.
3. Recompute all verdicts from immutable artifacts. Have a reviewer independent of the implementing discipline reproduce at least one case per domain and every prior release blocker. Publish supported and unverified workflows with the exact hardware, reference version, dates and results. Keep earlier signed versions and recovery guidance available.

**Exit.** Apply the release decision in section 5. Continue the reference-diff and regression process after shipment.

## 5. Acceptance criteria, change control and operating cadence

| Frequency | Required work |
|---|---|
| Each change | Reproduce the failing case first. Run affected bundle, inverse, cancellation, invalid input and save/reopen checks. Compare with the reference path and inspect the diff. |
| Each integrated phase | Clean arm64 build, main suites, impacted consumer replays, cold and warm measurements, native examples, UI demonstration, migration tests, updated docs and rollback exercise. |
| Nightly physical machines | Seeded geometry and storage mutation, deterministic replay, sanitizer rotation, render comparisons, long timelines, memory pressure, device fallback and short paired performance tracking. |
| Qualification candidate | Full balanced campaign, original hardware gates, independent consumer imports, artist tests, signing, clean install and verifier run from the actual candidate. |
| Blender update | Freeze a new inventory separately. Diff commands, properties, editor workflows and formats. Keep historical baselines and rerun all affected cases before changing published scope. |

### First development session

Run these existing commands from the repository root with the Mac build tools, physical GPU and Blender available. Save the starting commit and untracked comparison assets together in the evidence manifest. The benchmark builds Release products needed by the comparison runner.

```sh
git status --short --branch
git rev-parse HEAD
MACPOLY_REPORTS_DIR="$PWD/.build/parity/start" bash Scripts/check.sh all
MACPOLY_REPORTS_DIR="$PWD/.build/parity/start" MACPOLY_BENCH_DIR="$PWD/.build/parity/bench" bash Scripts/benchmark.sh
python3 Scripts/Comparison/compare.py
```

Inspect `result.json` in the emitted directory. The current probe records `identical_glbs` but does not fail the process for the orbit bug. Turn that observation into a failing independent motion test before changing the exporter. Keep the unchanged Tip oracle passing in the same run. Run `bash Scripts/check.sh ui` and `bash Scripts/check.sh sanitizer` separately in their intended environments. The proposed catalogue, campaign driver and verifier are P00 deliverables.

### Rollback and risks

| Risk | Trigger and response |
|---|---|
| Faster kernel changes authored data | Any differential failure disables that kernel for affected inputs. Preserve the minimal fixture, fall back to the checked path and rerun sanitizers. |
| Faster preview hides a slow commit | Separate preview, realization, apply, undo and durable save results. Reopen the owning phase until the failing path qualifies. |
| Migration or extension damages a project | Stop publishing the affected writer, preserve source and backup, open read-only and ship a tested recovery path. A code rollback never rewrites a newer package. |
| Device lacks a rendering feature or runs out of memory | Select a tested equivalent fallback or reject the job before writes. Publish tier-specific results. Keep original quality requirements. |
| External format, redistribution or dependency blocker | Record the failing corpus and decision. Isolate the optional path, preserve native delivery and keep the blocked profile unverified or failed as appropriate. |
| Reference changes faster than the team closes gaps | Maintain separate frozen and current inventories. Reprioritize by broken delivery and user impact. Never remove rows merely to improve coverage. |
| Tests overfit showcase assets | Keep withheld project variants, unfamiliar operator sequences and independent artist inputs. Replace disclosed holdouts with new ones after diagnosis. |

A partial release is eligible only for explicitly qualified workflows with no unresolved destructive defect. Full replacement requires every mandatory result. An independent speed claim requires the corresponding paired upper bounds. Report scope, remaining blockers, tested revision and artifacts with each release. Reopen the owning phase when a regression appears.

## 6. Glossary

| Term | Meaning |
|---|---|
| P, B, Q, W, T | Phase, product requirement, qualification case, workload and original acceptance gate |
| QA, UI | Quality assurance and user interface |
| CLI, MCP, API | Command-line interface, Model Context Protocol and application programming interface |
| CPU, GPU | Central and graphics processing units |
| IK, FK, NLA | Inverse kinematics, forward kinematics and nonlinear animation |
| UV | Surface texture coordinates |
| GLB, USD, FBX | Binary glTF, Universal Scene Description and Filmbox |
| OBJ, STL, PLY | Wavefront geometry, stereolithography mesh and Polygon File Format |
| SVG, VDB | Vector artwork and sparse volume grid formats |
| EXR, PNG | OpenEXR and Portable Network Graphics |
| EEVEE, Cycles | Blender real-time and path-traced rendering engines |

# MacPoly · Blender parity tests and performance gates

Proposed protocol · 20 December 2026 · [Requirements](BLENDER_PARITY_SPEC.md) · [Phase plan](BLENDER_PARITY_PLAN.md)

## 1. Purpose and non-goals

Measure whether artists and pipelines deliver equivalent editable work in the same or less time on the same Mac. These tests are prospective. Every new case starts **unverified**. The [2026 audit](../docs/BLENDER_COMPARISON.md) is a diagnostic baseline. Existing T00–T22 remain release obligations under the [original matrix](ACCEPTANCE.md). No score based on tool counts, weighted averages, rendered examples or an unpaired run qualifies a workflow.

Maintain a row for every tuple of requirement, inventory entry, fixture, operation, parameter set, implementation path, hardware tier and reference version. Every B number maps to the same Q number. Split each Q row into separate positive, negative, round-trip and timing cases. The rows below are minimum fixtures. Expand them for every feature option, interaction mode and bundled tool in the frozen inventory. A missing reference mapping is an open gap. Register behavior that Blender provides outside this initial matrix as additional cases under the owning requirement. If no requirement fits, add a new B/Q pair and phase assignment before qualification.

### Evidence states

| State | Decision rule |
|---|---|
| Pass | All required outputs, editability checks, budgets and paired limits passed on the specified configuration. |
| Fail | Wrong output, crash, silent loss, required feature missing, hard budget missed or a statistically confirmed slower result. |
| Unverified | Missing or invalid evidence, unavailable machine, unresolved comparison mismatch or inconclusive interval. |
| Outside comparison | Only an intrinsic platform difference such as a Windows-only integration, with published explanation and retained inventory row. Never use for an unimplemented Mac workflow. |

A failure or unverified required case blocks its claim. Cases that have no meaningful Blender counterpart, such as MacPoly package recovery, still require native acceptance. Record the justification before timing. Reopen a passed case after changing any affected implementation, dependency, fixture, reference, device class or measurement method.

## 2. Performance acceptance criteria

### Machines and workloads

- **Floor** — physical M1 with 16 GiB and macOS 15. **Pro** — the audit M4 Pro with 14 CPU cores, 20 GPU cores and 64 GiB, or a separately labeled equivalent-or-newer physical configuration. Freeze the exact pair of machines for each campaign. Require both for a full-range claim. Add a high-memory tier for any advertised larger limit.
- Release binaries, same OS build per pair, no debugger, AC power, low-power mode off, idle foreground environment, fixed refresh, backing scale, drawable and thermal state. Use 60 Hz at 1920 × 1080 for continuity and repeat at the display's native high refresh when advertised. Record device, configuration, driver, app and fixture digests. Exercise hardware tracing and the portable fallback separately.
- Start with clean isolated preferences, factory plugins and equal warm state. Record startup, compilation, first evaluation, steady state, invalidation, materialization, interactive preview and committed edit separately. Compare equal software paths where possible and document each native default. Use native projects authored from one canonical fixture. Validate camera, features, source bytes, object count, hierarchy, polygons, attributes, frame rate, time range, output precision, visibility, lights and color transforms before timing.
- Compare both real applications end to end. Also measure individual kernels to localize costs. Keep API dispatch and setup symmetric or publish the limitation. Time optional conversion steps when they are necessary to complete the task. A fallback, automatic detail change, denoiser, cache hit or omitted pass on only one side invalidates the comparison unless it is an intrinsic part of a predeclared equal-output task.

### Measurement and decision algorithm

1. Pre-register primary metrics, scenarios, seeds, sample counts, comparison order and quality settings. Use different deterministic fixture variants within each workload, paired across applications. Run a dry pass to verify measurement overhead under 2% and time resolution below 1% of a timed interval. Batch sub-millisecond operations, varying inputs to force evaluation. Verify results outside the measured interval. Failure to observe completion invalidates the timing.
2. Use at least 20 independent paired blocks per primary case and machine, half in each order, randomized with an archived seed. Reset application process and fixture state between blocks. Within each block use two warmups and nine fresh operations for kernels, or ten seconds of warmup followed by 30 seconds of presentation, or 200 picks and 200 edits. Use one full task per block for long jobs. Use separate restarts for cold launches, no warmup. Record every sample. Invalidate a whole pair only for a declared external interruption or capture fault. Retain the reason and replace the pair. Never discard slow, valid samples.
3. Compute a block statistic separately for each app. Use the median for duration, nearest-rank p95 for interactive intervals and response, maximum for memory and cleanup. Record p50, p95, p99, maximum, missed deadlines and actual work counts as diagnostics. Convert rates into time per unit of verified work. For each positive cost compute `rᵢ = MacPolyᵢ / Blenderᵢ`. Report the median paired ratio, both absolute distributions and their units. Do not pool unlike workloads.
4. Bootstrap complete pairs with replacement, 10,000 resamples using recorded seed 421. Save the 5th and 95th percentiles of resampled median ratios as one-sided 95% bounds. **Parity** requires upper bound ≤ 1.00 for every required cost. **Faster** requires upper bound ≤ 0.90. **Stretch** requires ≤ 0.80. A lower bound above 1.00 fails. Other unresolved intervals remain unverified. A new campaign with a larger prespecified sample count retains the prior report. A global claim requires every constituent case, including the slower machine, to qualify independently.
5. For refresh-capped presentation where both sustain every deadline, record an exact tie for cadence and compare uncapped work and event-to-visible delay separately. Compare exact counts for dropped or corrupt frames, crashes, missed selections and output errors. Zero denominators never turn into speedups. For resource metrics report peak physical footprint and separately trace Metal commitments without summing overlapping unified memory. Compare identical job lifetimes including child workers. Publish time, memory and quality verdicts separately.
6. Apply the original absolute budgets and the relative gates. Neither relaxes the other. Measure a baseline with the previous MacPoly release at every candidate. A greater than 5% repeatable regression against that release requires investigation and published disposition even when Blender parity still holds. Do not adjust thresholds after viewing outcomes.

### Workload matrix

| Case | Matched work and measured boundary | Required outcome |
|---|---|---|
| W01 · Modifiers | 32² and 128² quad grids, 2 m side, shifted +2 m X, one UV layer. Mirror X without weld, Array four copies spaced 3 m, Catmull–Clark one level. Also measure a curved, UV-seamed mesh and the same stack after editing the first parameter. | Time from invalidation through readable equivalent evaluated data. Separate real topology commit and preview. Match winding, corner attributes, seams, crease rules and positions. |
| W02 · Viewport | Use original seed-421 250k solid and 1M textured orbit with eight different 2048² textures. Replay identical camera matrices with full visibility. Record actual presented times with a display trace or calibrated external capture in both apps. | Worst p95 of the original five runs ≤20 and ≤40 ms respectively. Also run the paired protocol. Count presents of correct, distinct scene states. |
| W03 · Interaction | On the 250k scene select scripted visible, occluded and edge hits. On 50k move a vertex with 2% falloff. Test 1M brush strokes, UV moves, timeline scrubs and graph edits separately. | Input receipt to first correct visible result, including dispatch and queueing. Original pick p95 ≤50 ms, edit ≤75 ms. Brush target ≤33.4 ms and timeline p95 ≤ one frame at the advertised rate. |
| W04 · Documents | Empty cold launch, common 100 MiB logical scene, native read/write, 100 undo/redo edits, fault recovery and 50 open/close cycles. Also use the exact original 100 ± 1 MiB encoded MacPoly fixture. | Empty interaction ≤3 s median, original open and save ≤5 s each median. Read ends at usable view, save at verified replacement. Archive native sizes and durability choices. Original 1M footprint ≤4 GiB. No increasing retained document count. |
| W05 · Procedural | 100k nested placements over terrain, edit density, move prototype, edit one material, realize a bounded subset and export. Repeat on a 1M placement stress scene. | Compare evaluation, displayed update, peak memory, picking and realization separately. Record prototype bytes and instance bytes. No hidden realization. |
| W06 · Character | 120 bones, 80k skinned vertices, eight simultaneous corrective shapes, three action layers, animated IK target, 240 frames at 24 fps. | Pose solve, deformation, random scrub, playback, key edit and export measured independently. Zero missed frames in the rendered sequence. |
| W07 · Render | Daylight interior, glossy product, hair and moving character, emissive volumes and high-contrast glass. Match camera, energy, exposure and feature set. Compare real-time and path-traced modes separately. | Measure cold and warm first usable preview, time to reference quality, 4K final, 8K tiled final, passes, noise, animation flicker and peak memory. Count acceleration build, denoising and output encoding. |
| W08 · Finish | Multilayer 4K composite, 240-frame solver and tracking clips, proxy creation and 10-minute edit with sound. Change a middle dependency and resume. | Measure initial bake, invalidated segment, random read, preview, composite, full export and disk bytes. Cancellation acknowledgment ≤250 ms, cleanup ≤5 s on the original Turn job. |
| W09 · Artist | Blank scene to delivered prop, repair a migrated rig, change scatter, revise a shot, finish a tracked clip. Start from identical instructions and source assets. | Include discovery, authoring, corrections, export and required external steps. Record interventions, completion and elapsed time independently per task and experience group. |

**Historical anchors only.** On the audited M4 Pro the larger W01 medians in ms were 70.622 / 0.513 for Mirror, 147.900 / 0.622 for Array and 148.473 / 20.837 for subdivision, MacPoly first. These imply approximately 138×, 238× and 7.1× reductions to reach those particular Blender times. Reproduce both sides on every candidate. The old [comparison harness](../Scripts/Comparison/compare.py) times unlike internal APIs and does not enforce all new gates. Publishing a faster shared preview cannot close a slower materialized case.

## 3. Correctness oracles

- **Geometry.** Convert to meters and a common basis. For equivalent discrete operations compare topology including ordered corner cycles up to rotation, orientation, components, boundaries, incidence, UV/color seams, slots and attributes after bijective remapping. Require position error ≤0.01 mm, unit-normal angle ≤0.1°, UV error ≤0.00001 and exact discrete values. For algorithms that legitimately retessellate, preregister a surface-distance threshold, validate watertightness where expected, require bidirectional distance ≤0.1 mm on meter-scale fixtures and volume error ≤0.1% for closed positive volumes. Check the editable cage and downstream edits separately.
- **Motion.** Check world origin and named marker points to 0.1 mm, orientation to 0.1° using the absolute normalized quaternion dot product, scale to 0.0001 per axis and skinned marker positions to 0.1 mm. Verify all source frames, keys, discontinuities on both sides, quarter points and held-out samples at 1/7 and 5/7 of each interval. Include exact terminal keys. Consumer tests must read the actual file with an independent importer. Use expected values from analytic motion or separate trusted reference samples.
- **Images.** Retain the original internal preview/render agreement of 99.5% of decoded pixels within 2/255 per channel on matching raster paths. For cross-engine comparisons align linear unpremultiplied color with a shared alpha policy, check alpha and silhouettes separately, then apply the same pinned display transform. Use a frozen high-sample reference per shot and independent analytic color patches. Require convergence of two independent reference runs to ≤0.5% relative root-mean-square error, otherwise improve the reference first.
- **Time to quality.** Use the square root of summed squared linear RGB error divided by reference RGB energy with a positive floor of 10⁻⁸ per image. Require ≤3% overall and ≤5% in each predefined difficult region, display-referred structural similarity ≥0.98, silhouette overlap ≥99.5%, opaque reference patch error ≤2/255 and no missing paths, objects or passes. Freeze masks, metric implementation and reference before measuring. Check consecutive frames for flicker against reference frame differences with ≤3% error relative to reference frame energy. For noisy rendering use five independent seeds and the first qualifying checkpoint sustained for the next two checkpoints, counting elapsed time through confirmation. If Blender fails its own reference gate, recheck setup and publish an unverified comparison. Keep original attempts.
- **Review.** Three reviewers inspect randomized, unlabeled crops and sequences for material, temporal, edge, volume and artifact defects. Record individual decisions. A reproducible missing effect, invalid pixel, clipped highlight in linear data, matte error or dropped output frame fails regardless of averages. Two reviewers identifying the same visible defect triggers reproduction before qualification.

## 4. Requirements and test matrix

Each case inherits the applicable measurement boundaries above. For features outside W01–W09, define an isolated operation plus an end-to-end matched task in the catalogue before implementation. List a primary duration, peak footprint, output oracle and error path. All editing cases include reload, revision, undo and redo. For Q04, hold camera placement fixed and convert coordinates back to MacPoly meters. Compare Tower at frame 0 with (3, 0, 0), frame 12 with (2.12132034, 0, 2.12132034), frame 24 with (0, 0, 3) and frame 48 with (−3, 0, 0). This orbit covers only half a revolution. Only the original Tip oracle loops at frame 48.

| Test | Requirement | Fixture and pass condition |
|---|---|---|
| Q01 | B01 | Enumerate Blender twice from clean profiles, reconcile with a manual editor-by-editor walk and extract a second version diff. Every item has a stable ID, mapped behavior, test, owner and state. Removing one mapping blocks publication. |
| Q02 | B02 | Replay one paired campaign and recompute results from raw samples. Inject one omitted texture, cached result, missing machine and inverted ratio. Reject all four false passes. |
| Q03 | B03 | Windmill plus a four-target chain, constrained parent and child, animated camera, IK and deliberate cycle. Check random and sequential frames across editor, render packet, CLI and MCP against analytic values. List cycle participants without publishing stale poses. |
| Q04 | B04 | Check original Tip, Tower orbit and Follow Path through save, reopen, GLB, USD and current-pose export. Verify GLB in Blender and Godot plus Khronos validation. Verify USD with an independent reader. Force shear, singular parent and sampling exhaustion. Reject or report specific permitted loss and preserve an existing destination on denial. |
| Q05 | B05 | Migrate all bundled native examples and one fixture per historical reader version. Inject unknown optional and required fields, missing links, interrupted writes and disk exhaustion at each stage. Source stays readable or explicitly protected. Successful copies reopen with matching authored state. |
| Q06 | B06 | Replay 10,000 seeded changes and compare incremental and clean evaluation. Count zero topology rebuilds for selection or independent camera changes. Race revision, close and two-document jobs. No stale result commits. |
| Q07 | B07 | Differential-test 100,000 seeded geometry operations, corrupt ranges, duplicate IDs and overflow cases under sanitizers. Confirm reference and optimized validators agree on invariants. Rejection leaves the input and history unchanged. |
| Q08 | B08 | W01 plus bisected weld, rotated and scaled array, creased boundary, Boolean bevel stack and apply-through. Exercise 257 copies, four levels and a budgeted result over 5M triangles. Pass discrete and retessellated oracles as appropriate. |
| Q09 | B09 | W02 and W03 with overlapping picks, multiple displays, resized Retina backing and rapid view changes. No wrong or stale selection. Match trace events to displayed revisions. |
| Q10 | B10 | W04, memory pressure and concurrent queued render while editing another document. Verify the W04 time and footprint limits, cancellation, zero retained closed documents and no lost durable saves. |
| Q11 | B11 | Build a hinged case from a cube with holes, curved handle, retopologized grip, shrinkwrap and lattice. Reorder, disable and apply modifiers. Revising target moves only dependent surfaces. No inverted or disconnected new faces. |
| Q12 | B12 | Build a lettered sign around a cyclic curve, loft a surface, convert a copy and instance the collection in two scenes. Compare endpoints, tangents, holes, dimensions, visibility and editability. Missing font is diagnosed. |
| Q13 | B13 | Create a field-selected scatter group, capture attributes across domains, change a socket and run repeat and simulation zones. Compare sorted IDs, values, seed replay and cache resume. Reject cycles outside valid feedback zones with port paths. |
| Q14 | B14 | W05 with two nested levels, reflected scale, per-instance colors and selection. Instrument zero prototype copies before realization and one geometry upload per unchanged prototype per resident device. Realized subset matches transformed source and attributes. Reject recursive prototypes. |
| Q15 | B15 | Two UV sets and four 2K tiles, seams, pins, cross-tile stroke and high-to-low normal bake. Require four-pixel minimum requested packing margin, no unintended overlap, correct sampled tiles and matched tangent direction. Preserve unchanged tile bytes after undo. |
| Q16 | B16 | Seven materials covering cutout, continuous alpha, metal, anisotropy, glass, subsurface and volume. Edit a shared group, bake, reconnect and export. Compare matched patches and alpha gradients. A target limited to masks requires approval before conversion. |
| Q17 | B17 | Sculpt on a four-level quad model, lower resolution, move the cage, restore detail, mask and reproject. Preserve connectivity, seams and displacement within geometry tolerances on a reversible test. Rejected incompatible changes preserve the original. |
| Q18 | B18 | Replay 100 pressure strokes with mesh refinement, undo all, then groom 10,000 guides on a deforming surface. Check root drift ≤0.1 mm against bound coordinates, stable guide IDs and explicit failures for deleted surfaces. |
| Q19 | B19 | W06 with mirrored rig, weights, corrective pose, retarget, pole change and IK/FK handoff. Weight sums within 0.00001 of one. End-effector handoff within 0.1 mm and 0.1°. Verify independent skin and shape import or named loss. |
| Q20 | B20 | Mix additive and replacement strips, reverse time, animate material and light properties and drive a corrective shape. Sample seams and fractional rates for one hour. No cumulative drift beyond half an output tick under exact rational mapping. Detect driver cycles and division by zero. |
| Q21 | B21 | W07 on each backend. Match all required light paths and image gates. Render a 7680 × 4320 frame and odd-sized crop without seams. Resume after interruption with the same sample sequence. Verify fallback on a device without accelerated tracing. |
| Q22 | B22 | Open a two-layer EXR in an independent reader. Check negative values, highlights above one, normals, depth, motion, alpha, matte IDs, pass reconstruction and color metadata. Require exact IDs, no unintended transform on data channels and at most one representable rounding step for unmodified finite float values. |
| Q23 | B23 | Composite two scenes over a plate with a moving matte, depth, blur and two outputs. Compare tiled against untiled results with absolute error ≤0.0001 for linear channel values in [0,1] and relative error ≤0.0001 elsewhere. Changing a leaf leaves unrelated cache entries valid. Reopen a legacy grade with matching pixels. |
| Q24 | B24 | Cancel the 48-frame Turn queue at five stages, recover, resume and compare with uninterrupted results. Change one dependency and reject stale resume. Verify collision handling, decoding, frame count, timecode and alpha independently. |
| Q25 | B25 | W08 plus known free fall, joint pendulum, cloth pin, soft body, collision and groom wind. Free-fall position error ≤1% of travel before impact, pinned drift ≤0.1 mm, settled penetration ≤1% of collider size. Compare cache replay and uninterrupted solves, and invalidate from the first affected frame. |
| Q26 | B26 | Sealed liquid tank, moving obstacle and buoyant smoke at two resolutions. Measure liquid volume drift ≤2% over 240 frames without sources, no exterior fluid beyond one cell, rising smoke centroid and correct world grid transforms after independent read. Reproduce solver settings and rendering from cache. |
| Q27 | B27 | Track a calibrated 240-frame plate, solve and stabilize, attach a 3D object, animate feathered masks and draw a layered stroke overlay. Median reprojection error ≤0.5 px, p95 ≤1.5 px on held-out landmarks. Check occlusion, pressure and exposure holds. Diagnose an underconstrained solve. |
| Q28 | B28 | W08 sequence at 24000/1001 and 30000/1001 fps with 48 kHz sync pulses each minute. Trim, nest, retime, relink and switch proxies. Verify cuts at exact frames, uncompressed mix within one sample of expected times, encoded sync within half a frame after decoder delay compensation. |
| Q29 | B29 | Link one rig into two shots, append a third, modify upstream materials and conflicting properties, resync and pack. Preserve overrides and local copies, present conflicts and refuse silent replacement. Relocate to a clean offline account and reopen every dependency. |
| Q30 | B30 | Generate one fixture per format profile and direction. Compare units, orientation, named layers and all promised fields in independent readers. Include reflected parents, skin, morphs, alpha, compressed data and broken references. Require zero validator errors and a recorded disposition for each warning. |
| Q31 | B31 | Run the same asset command series through UI, CLI, MCP and Python. Compare semantic results and undo boundaries. Exercise bulk selection, a custom panel and importer. Deny ungranted file/network access, terminate a worker mid-edit, revoke permission and reopen safely with extensions disabled. |
| Q32 | B32 | Open, edit, save and exchange reference .blend files containing linked rigs, node groups, actions, modifiers and multiple scenes in both directions. Change an upstream control in each app and compare downstream effects. Confirm no script autoexecution, named blockers for unsupported versions and operation without Blender installed. |
| Q33 | B33 | W09 plus keyboard-only, VoiceOver, tablet, trackpad, two-window and high-contrast walks. All required actions have accessible labels, predictable focus, cancellation and recoverable errors. Apply the artist protocol below. |
| Q34 | B34 | Verify delivered signatures, notarization, offline launch, version agreement, recovery and upgrade on clean machines. Reconcile inventory and all 23 original gates. Repeat a sampled campaign using archived instructions and produce the same verdict. |

### Artist and pipeline qualification

Use at least 20 independent participants per cohort for the paired timing claim, each performing each required task in both products. Experienced cohort participants must demonstrate the relevant Blender workflow without assistance. New users must have no prior production use of either application. Give each product equivalent task-specific orientation and practice on a different fixture. Counterbalance product order and alternate equivalent task variants. Record proficiency and setup. Report pilot data separately from qualification.

Give each task a preregistered time limit of three times the median of a separate successful Blender pilot, with a 15-minute minimum. Count exceeding the limit, intervention, missing deliverable or unusable result as incomplete. Record unfinished attempts at the limit and all correction time. Require at least 95% unassisted completion, no lower completion than Blender, zero unrecoverable data losses and no higher median correction count per task and cohort. Use participants as independent pairs for the timing rule. Require a successful observed accessible path for each input mode. Never infer accessibility from labels alone.

### Release demonstrations

| Milestone | Demonstration | Required evidence |
|---|---|---|
| Mechanical export | Edit the windmill, add constraints, save, relocate, reopen, render and export to two consumers | Q03–Q04, independent transforms, 48 output frames and loss reports |
| Native asset workflow | Author a textured product from the blank template, change an upstream dimension and deliver GLB, USDZ and a turntable | Q05–Q16 as applicable, W01–W05, selected Q24, Q30 and Q33 cases |
| Character and environment | Combine a groomed character, layered action, procedural forest and cached simulation. Change the rig and one prototype. | Q13–Q22, Q25–Q26, W05–W07, editable reopened project and cache diff |
| Final shot | Track a plate, composite passes, animate an overlay, edit sound and deliver decoded film | Q21–Q28, W07–W09, linear reference, masks, timecode and audio diagnostics |
| Studio migration | Migrate an existing project, edit linked content, run scripts and submit a batch render offline | Q29–Q34, two-way file comparisons, permissions and clean-machine evidence |

These demonstrations supplement the full matrix. A partial demonstration never qualifies unrelated requirements.

## 5. Reports and automation

Proposed output tree under `.build/parity/<campaign>/<machine>/<case>/<pair>/` contains a manifest, original samples, phase traces, normalized observations, difference files, diagnostic log and verdict. Store sanitized, immutable release copies outside disposable build products. Each manifest contains at least the following fields.

| Record | Required fields |
|---|---|
| Identity | Schema version, campaign and case IDs, requirement and catalogue IDs, commit and dirty flag, product and dependency digests, OS build, device, power, display and toolchain |
| Execution | Seed, order, warm/cold state, trial and pair ID, timestamps, units, input digests, expected settings, effective settings, capture method, quality, termination status and reason |
| Output | Reference and candidate artifacts, geometry and image errors, diagnostic and approval codes, coverage, memory trace, counters, task observations and reviewer decisions |
| Decision | Raw samples, sample counts, paired statistics, bounds, thresholds, failure or unverified reason, issue, owner, earliest affected version and rerun links |

Build a standalone verifier that fails closed on missing cases, mixed configurations, inconsistent hashes, skipped fixtures or a stale reference. Proposed verifier exits are 0 for all required passes, 1 for failed requirements, 2 for invalid evidence or configuration and 3 for incomplete evidence. Keep these separate from the existing MacPoly CLI exits. Include the first failure, intervening change and full rerun. Never allow an ordinary test run to change a golden reference.

### Original gates still requiring evidence at the audit

| Gate | Closure required |
|---|---|
| T04 and T14 | Physical pointer, trackpad, display and tablet sessions with signed observation records |
| T11 | Validator, Blender and Godot checks for materials, patches, loop closure, orientation and constrained motion |
| T18 | UI automation plus keyboard, accessibility and novice recovery walkthrough |
| T19 | Current sanitizer run and retained malformed-input corpus |
| T20 | Original two-machine protocol plus the paired measurements above |
| T21 | Clean offline install and upgrade of the signed distribution |
| T22 | Full review of every applicable result and unresolved issue against the deliverable binary |

## 6. Glossary

B denotes a product requirement, Q a test, W a workload and T an original release gate. A block is one paired set of observations from both apps on one machine. A campaign is the frozen set of blocks, inputs and software for one qualification attempt. See the [technical glossary](BLENDER_PARITY_SPEC.md#5-glossary) for module and format terminology.

| Term | Meaning |
|---|---|
| M1, M4 | Apple silicon families for the physical comparison tiers |
| CPU, GPU, AC | Central and graphics processing units and external mains power |
| OS, UI | Operating system and user interface |
| CLI, MCP, API | Command-line interface, Model Context Protocol and application programming interface |
| UV, RGB | Texture coordinates and red, green, blue channels |
| IK, FK | Inverse and forward kinematics |
| GLB, USD, USDZ | Binary glTF, Universal Scene Description and packaged USD |
| EXR | OpenEXR image format |

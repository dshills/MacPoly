# Human Anatomy & Body Dynamics implementation plan

[Feature specification](HUMAN_ANATOMY_AND_BODY_DYNAMICS_SPEC.md) · **Implementation authorized**

## Schedule agreed with MacPoly Coordinator

The coordinator cleared implementation on 27 December 2026 from published
`d53d9de72246cae5717f232048834c4d1b097985`, which includes Character Studio
`3c2105b8a`. The anatomy worktree owns the solver, rig interfaces, evaluation,
Studio, project membership and their tests. Primary works separately on PolyJobs.
Use private T9 build directories, focused local tests and separate local commits.
The external Macs cover distinct cases. Duplicated three-Mac testing, installation
and the broad test suite are no longer prerequisites for starting. Coordinate
exclusive UI or GPU runs and leave integration and publication to the coordinator.

Show working examples as milestones land. Use the actual sampled response on a
simple rig first, then compare dressed adult characters at identical camera and
source time. Label any measurement overlay or slowed playback explicitly.

## First review target

Show one camera-locked comparison of the same fitted adult character walking, turning, stopping and leaning. Switch between Off, Natural and increased support without changing the rest shape or source clip. Pause on the first footfall, the stop and the final settled pose. Show the same sequence in profile and three-quarter view, with an optional overlay for roots, movable points and contact. Include a real-time playback and a slower replay of the same solved samples. Record any clipping. This review decides whether the bone model is adequate before broader anatomy work.

## Proposed ownership

These are proposed work boundaries. Assign one writer per shared file after the implementation window opens. Use fresh worktrees from the coordinator's baseline and separate local test outputs.

| Area | Intended owner and paths | Depends on |
| --- | --- | --- |
| Motion model | Dynamics owner, new files in `Sources/PolyCore` and corresponding tests | Agreed units, stable IDs and rig ownership |
| Evaluation and baking | Evaluation owner, new files in `Sources/PolyEvaluation` and focused tests | Pure solver and pose sampling contract |
| Body and garment binding | Character owner, new binding helpers beside [BodyAnatomy](../Sources/PolyCore/BodyAnatomy.swift) and [GarmentFit](../Sources/PolyCore/GarmentFit.swift) | Final Studio rest shaping, topology and skin budget |
| Shared integration | Primary or a single coordinator-designated writer for document state, commands, hashing, skeleton evaluation, scene cache, Studio session and view, project files | Review interfaces first, serialize edits in shared files |
| Files and delivery | Storage and exchange owners in `PolyStorage`, `Schemas` and `PolyExchange`, each with their own tests | Version allocation, provenance and evaluated output |
| Verification | Coordinator schedules combined checks and exclusive GPU and UI runs | One reviewed integration SHA and disposable fixtures |

Keep source changes local until handoff. The solver and test fixture design can proceed together once assigned. Storage and UI work can proceed independently once IDs and ownership are fixed. Route all shared edits through the designated writer. Do not change the hair or skirt solver as a prerequisite.

## Implementation sequence

### M0 · Freeze the comparison and contracts

1. On the authorized base, capture disabled behavior for an old project, a Studio recipe, a layered clip with IK, a character with hair and skirt, and an imported rig. Record transforms, weights, topology, animations, garment crossings, file features, timings and memory.
2. Inspect the merged equivalents of `StudioCharacter.swift`, `StudioTailoring.swift`, `CharacterStudioSession.swift` and `CharacterStudioView.swift`. Locate rest fitting, motion corrections, hand keys, standing preview, scene insertion and export. Document their actual order. Identify all paths into [skinning](../Sources/PolyEvaluation/SkinningEvaluator.swift).
3. Agree on a versioned rig-owned setup, mesh-specific masks, clip-specific bake provenance and a recipe representation without scene-local IDs. Select one fixture per case below. Pin all measurements to the same camera, rig, scale, clip and time.

**Exit** — Review the baseline, ownership and test fixture manifest. A disabled solve must later reproduce it.

#### M0 evidence · 27 December 2026

Run `bash Scripts/check-anatomy-baseline.sh` after building the focused exchange
test scheme for testing in Debug. On `39be2dec1` (source unchanged from
`d53d9de72`) all six checks passed. The disposable package round trip retained
the scene hash. GLB reimport reported 57 joints, 3 skinned meshes, 96,788
vertices with normalized weights, 22 morphs, 2 clips and 24 materials.
That check took 12.033 seconds with peak process RSS 373,522,432 bytes.
The separate shirt review recorded 784 inside samples out of 27,118 across
14 sampled frames before refitting. This is existing contact, not a clean
every-frame reference. Compare matched trials with the same geometry.

Studio insertion fits the cut before the profile and final adjustments.
Preview caches a base cut and reapplies profile and fit. Both finish with hand
keys after pose tracks. Attach to the final pose on both paths. Use a transient
immutable table of local responses per solve for seeking and bake ordinary
keys into a separate action. Keep the original binding and action until apply.

### M1 · Reusable dynamic bones

**Covers DB-01 through DB-06 and IO-04.**

1. Implement a pure Swift solver accepting ordered world attachment samples, rest axes, valid contact proxies, settings and elapsed ticks. Return local response samples, checkpoints and diagnostics. Start with one freely translating parented helper on a synthetic rig. Verify that a second control can be added without breast-specific logic.
2. Use metres, seconds and radians internally. Start with a 240 Hz fixed grid anchored to clip start. Sample the authored trajectory independently of viewport refresh. Use a stable damped spring step, then project travel and contact limits in a stable ID order. Derive tilt from the bounded displacement and lever arm. Mask locked axes. Reject singular transforms and unsupported nonuniform scale before solving.
3. For a world displacement `x` from moving target `p`, start with isotropic acceleration `-ω²x − 2ζωv − inertia·p″ + gravityResponse·(g − R·g₀)`. Here `v` is relative velocity, `ω = 2πf`, `ζ` is damping ratio, `R` is the current attachment orientation and `g₀` is gravity expressed in the neutral attachment frame. Include the rest offset when sampling `p` so rotations accelerate the target. Measure limits in the current local axes. Verify the sign with a forward stop and a 90° lean.
4. Initialize at static equilibrium. Derive acceleration from fixed-time samples, handling boundaries without a false impulse. Reset on cuts, clip changes and declared discontinuities. For loops, carry root displacement across the seam and warm up until end state agrees with start or a bounded iteration cap is reached. Compare both velocity and position.
5. Use [MotionSampling](../Sources/PolyEvaluation/MotionSampling.swift) and [HairMotion](../Sources/PolyEvaluation/HairMotion.swift) as references. Sample the fully composed source with the current dynamics excluded. Convert the solved world offset back into joint-local space and apply once. Test a layered action with retiming and a parent-only acceleration. Preserve existing joint corrections.
6. Key checkpoints by document identity, source dependency fingerprint, rig, control, solver version and tick. Include parent and IK targets, action layers and timing, bind pose, settings, colliders and support. Invalidate across edits, undo and document replacement. Serialize solves for the same requested range, bound memory, cancel superseded work and check revision before publishing.
7. Prototype an ordinary editable bake to a separate clip. Give generated results explicit ownership separate from [hair track markers](../Sources/PolyCore/HairTracks.swift). A bake must play with dynamics bypassed for those channels. Require a new result for manual-key conflicts.

**Exit** — Pass tests A–C below on synthetic and imported controls. Show one bake playing identically after a backward seek. Keep this milestone internal until saving and compatibility are ready.

### M2 · Breast physics and dressed prototype

**Covers BR-01 through BR-05, UI-02 and the first pass of FIT-01.**

1. On the evaluated neutral body, identify bilateral chest bands relative to the sternum and shoulders. Generate smooth bounded shape offsets after torso proportions and before final garment fitting. Match medium and high detail by anatomical location. Keep a manual paint-and-bind path for custom rigs. Reject absent or ambiguous anchors without changing the mesh.
2. Start with one disconnected translation and tilt helper per side, parented to the chest. Add a fixed rim, smooth mobile weights and optional directional corrective deltas. Store the original binding for reversible setup. Check linear and dual-quaternion skinning, existing shape keys, weights near each arm and garment influence limits.
3. Fit the chest backstop and arm capsules from the neutral rig. Update them from solved joint frames. Test one-sided contact, constrained travel and static lean. Transfer motion to a fitted shirt and compare free and supported motion. Apply support before the solve so every surface sees the same result.
4. Record preset values and compare against reviewed, permitted adult movement references. Distinguish a deliberate rest-shape change from animation error. Add a second control per side only if the recorded silhouettes show that corrections alone cannot preserve the desired shape.

**Exit** — Pass D and the shirt portion of E. Present the first review target. Record which views passed, which need tuning and whether another helper is justified.

### M3 · Native editing, Studio and garment review

**Covers UI-01, FIT-01, FIT-02, IO-01, IO-02 and IO-04.**

1. Add conditional native feature/version handling, validation, copy/remap, undoable commands, dependency hashes and recipe migration. Keep generated buffers transient. Create scene IDs during insertion. Remap bindings during duplication and handle joint, mesh and garment deletion.
2. Share a single dynamics evaluator between the standing pose, animated preview, inserted scene and offline evaluation. Feed it the final authored pose including applicable hand and arm keys. Keep expensive work off the UI thread. Route Metal and software previews through identical solved samples.
3. Implement region controls, numeric editing, painted masks, overlays and matched Off/On views. Retain undo grouping and cancel semantics during slider drags. Test keyboard-only editing and both left and right selections.
4. Extend the merged Studio clearance review and [OutfitCheck](../Sources/PolyEvaluation/OutfitCheck.swift). Transfer weights to shirt, blouse and trim. Check each underlying surface before coverage masking. Mark stale fits explicitly and avoid correction feedback into the source motion.

**Exit** — Pass D–F and the interactive checks in H. Reopen a recipe and a native project, then compare against the original sampled positions.

### M4 · Bake, interchange and release

**Covers DB-06, IO-02 and IO-03. Recheck all requirements together.**

1. Finalize bake provenance, independent source retention, key-edit protection and re-bake. Sample evaluated clips with traveling endpoints and fractional times. Preserve named source actions. Never feed a baked response back into the live solver.
2. Check [GLB export](../Sources/PolyExchange/GLBExporter.swift), skeleton channel conversion, morph animation, influence pruning and [reimport](../Sources/PolyExchange/GLBImporter.swift). Compare world landmarks, skin and garments at every frame and halfway between frames. Increase sample density if needed. Flag losses that exceed the agreed tolerance.
3. Add artist instructions, limitations and a reproducible comparison scene. Run A–H on one integrated revision. Record evidence and outstanding failures for the coordinator.

**Exit** — Pass the full matrix, visual review and combined checks. List any remaining unsupported cases. The coordinator decides integration timing.

### M5 · Anatomical realism and refinement

Authorized by Davin on 27 December 2026. Work from the integrated M4 implementation. Use the same recipe settings, physical units and rig channels in the UI, MCP and scripting. Preserve resting geometry, saved fits, the disabled path and hand-edited animation. Compare the old solver and each candidate on the same posed surface.

1. Capture matched clothed adults at medium and high detail. Add a scripted stop, unilateral arm lift, turn, forward lean, recline and return to the existing jump, walk and run studies. Distinguish a deliberate pose from an artifact of the dynamic response.
2. Measure the signed volume difference between moving and disabled patches using the same triangle winding and a shared stationary boundary. Compare peak absolute changes and the change after settling. Check the rim, face orientation, proxy contact, existing shirt and blouse crossings and garment support.
3. Limit expansion and compression normal to the torso while preserving motion parallel to the chest. Ease the transition into contact and avoid a kick when an arm releases. Measure any loss of motion. Keep the two sides independent, including with linked controls.
4. Verify neutral equilibrium and return to rest, asymmetric contact, edited and reloaded bakes, half-frame GLB delivery and color-only updates. Use normal speed, slower playback and matched views to judge the result. Check native, MCP and script use of the same inputs and report any untested surface.
5. Commit the measured improvement and replay together. Hand off the exact revision and remaining limitations. Painted anatomy masks, two-way cloth and other body regions are follow-on work.

**Exit** — A lower peak absolute patch-volume change on both builds under lean and recline while preserving a moving silhouette, the D–G safety checks and the authored travel bounds. Treat the volume estimate as a comparison of mesh surfaces, not an estimate of tissue volume. Report open checks independently from integration status.

## Acceptance matrix

Numbers below are proposed engineering targets, not measured results. Freeze them or document adjustments at M0 before evaluating the implementation. Use the same physical trajectory at each frame rate. Keep disabled and enabled runs paired.

| ID | Fixture and method | Pass condition |
| --- | --- | --- |
| A | Fixed anchor, constant velocity, acceleration, stop and sustained lean. Use 3 Hz, damping ratio 0.7, unit inertia and gravity response with no contact for the analytic test. | Neutral drift ≤0.1 mm over 10 s. No lag under steady translation after settling. Offset initially continues in the direction of travel at a stop. Static lean within 0.5 mm of the predicted equilibrium. Residual displacement ≤1% of test peak after 1 s at rest. |
| B | Sample identical motion at 24, 30 and 60 fps. Request in order, reversed, randomly, at half frames and after reopening. Include a moving parent, layered IK, cut and traveling loop. | Same tick within 0.01 mm on repeated seeks and within 0.5 mm across rates at common times. Loop seam ≤0.5 mm and ≤5 mm/s in the traveling frame. No impulse across a reset. |
| C | Edit only an IK target, a parent key, a layer time, a collider, support and then color. Repeat with cancellation, cache eviction and two documents sharing IDs. Bake twice and edit a key. | Match a clean solve after each relevant edit. No solve for color. No stale cross-document result, duplicated response or overwritten hand keys. |
| D | Two adult builds at medium and high detail plus an imported rig. Standing, breathing, walk, run, jump and landing, turn, abrupt stop, lean and recline. Check linked, unlinked and one-arm contact. | Fixed rim within 0.1 mm of the same posed surface with response off. Normalized weights within 0.00001. No new inverted faces. Contact intrusion ≤1 mm at proxies on supported poses. Impossible contacts identify the frame. Locked or unrelated vertices and source joints unchanged. |
| E | Fitted shirt and blouse, including trim. Compare support 0, 0.5 and 1 through a stop and arm raise. Check every frame against the unmasked skin. Remove and refit. | Stop peak decreases as support increases on the contact-free fixture. Full support gives zero dynamic offset. Removing support restores free motion. No new exposed crossings or panel penetrations deeper than 1 mm on the accepted fixtures. Report pre-existing crossings and worst frame separately. |
| F | Disposable legacy, enabled, disabled and duplicated documents and recipes. Cancel, undo, redo, save, reopen, insert, delete a binding and try invalid settings. Include hair, skirt, gait, facial and bend controls. | No new required feature for legacy inputs or change to existing motion. Exact settings and side ownership after round trip. Missing targets diagnosed. No partial edit or broken unrelated control. |
| G | Replay live, baked, rendered and reimported GLB for all test clips. Compare the same landmarks at every whole and half frame, including the loop endpoint. | Maximum deviation ≤1 mm for visible skin and garment landmarks. No lost animated correction, double movement, source change or unexplained influence loss. |
| H | Release build, one medium character, two helpers, fitted top and 10 s at 30 fps. Compare Off/On with identical camera and cache state. Record one warm-up and five runs per Mac. | Target ≤2 ms added p95 CPU time per warm frame, ≤32 MiB extra cache per character and ≤100 ms cancellation acknowledgment. Report cold solve, random-seek latency, peak memory, preview frame rate and hardware separately. Verify responsiveness with both preview backends where available. |

For visual review, inspect normal speed first. Use slow motion and motion traces to diagnose lag, root sliding, ringing, silhouette collapse and clipping. Compare front, profile and three-quarter views. Save the recipe, trajectory, contact report, settings, build SHA, machine, screenshots, timing samples and reviewer verdict together. A skipped view or check remains unverified.

## Verification and follow-on work

- Add focused cases alongside `HairSwingTests`, `HairMotionTests`, `RuffleMotionTests`, `BodyAnatomyTests`, `RiggingSkinningTests`, `LayeredActionsTests`, `OutfitMotionTests` and `GLBCharacterTests`. Run the existing suites as regressions.
- Use `Scripts/check.sh unit`, `exchange` and `recovery` in the implementation worktree. Recheck Studio's merged test script and use its own testable Debug products for the Studio replay. Schedule `Scripts/check.sh all`, separate UI and docs checks, and serialized hardware comparisons through the coordinator. Report exact revisions and skipped checks.
- Later, reuse validated region bindings for abdomen, buttocks, arms and thighs. Evaluate localized post-skinning cages against the bone baseline for volume retention, seated compression and garment pressure. Specify a separate cache and interchange contract before introducing a second deformation stage.

## Decisions for the prototype review

| Choice | Starting proposal | Evidence that should change it |
| --- | --- | --- |
| Helper count | One per side plus correctives | Visible loss of fullness or sliding during lean and impact |
| Natural preset | One conservative versioned preset, with independent artist overrides | Reference review across builds and activities shows a need for multiple profiles |
| Garment support | Per-region restraint and shared fitted weights | Persistent clearance or compression failures that require additional contact geometry |
| Bake density | Source frame samples plus endpoints, refine high-error intervals | Half-frame error exceeds G or key count becomes impractical |

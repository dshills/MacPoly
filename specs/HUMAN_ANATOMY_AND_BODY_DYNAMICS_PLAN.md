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

## Ownership

Confirm a single writer per shared file at each implementation window. Use fresh worktrees from the coordinator's baseline and separate local test outputs.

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

### M4 follow-up and M5 local evidence · 27 December 2026

The coordinator cleared the isolated branch from `a9765a7d4`. M4 comparison modules came from `995d6cedb`, M5 solver and replay from `12fc65db8`. The session changes are in `cc28ca04a` and the extra checks in `71c4f1fbd`. These are local revisions. The coordinator handles integration.

**Measured shape.** The matched sequence runs for 106 frames at 30 fps with projection 0.6. Values are peak absolute signed differences between the same bounded patches and the response-off mesh. The interval includes the return from each pose. The last sample still includes the posed stance. The ten-second neutral test is separate.

| Figure and view | Lean, mL M4 → M5 | Recline, mL M4 → M5 | Last sample, mL M4 → M5 | Peak vertical travel, mm M4 → M5 |
| --- | ---: | ---: | ---: | ---: |
| Morgan, medium Kai, shirt, profile | 115.616 → 34.761 | 122.720 → 39.678 | 1.973 → 1.997 | 11.586 → 11.775 |
| Robin, high Theo, blouse, three-quarter | 126.925 → 42.009 | 135.777 → 50.883 | 2.101 → 2.129 | 11.695 → 11.865 |

The candidate reduces peak shape change on both builds while retaining vertical movement. The stop also loses some forward travel. At support 0, 0.5 and 1 the M5 right-side depth peaks were 3.53, 1.70 and 0 mm for Morgan and 4.31, 2.20 and 0 mm for Robin. The first spring trial could oscillate under low damping. Solving resistance at the midpoint passed sustained compression at 3, 6, 12 and 16 Hz with damping ratio 0.1. No new serialized settings.

**Contact and delivery.** In both studies the measured rim stayed fixed, weights were normalized, and no face flipped. Across the four response conditions there were no added negative gap samples relative to each motion-off baseline. Morgan had 3,814 existing samples with at most 40 in one frame, Robin 13,269 with at most 140. Both maxima first occur at frame 0. Counts include hidden body surfaces and trim. A nearest-normal sign is a diagnostic, not proof of exposed clipping. The independent Robin captures differed around the eyes on 16 frames, consistent with different blink phases in these builds. Motion-off torso pixels matched. Morgan matched across all pixels. Medium Theo and high Kai also passed ten front-view samples for rim and inversion without a contact scan.

- On the separate 1.76 m Morgan walk, two additional samples remained at free motion. Frames 2 and 15 showed −0.0549 and −0.0553 mm against 1,646 existing samples. No additions at 65% support or in run and jump. This remains a review item.
- Reopened projects retained semantic equality. Across 211 samples each, M5 GLB comparisons covered 38,824 Morgan shirt points and 445,632 Robin skin and blouse points including seam duplicates. Maximum error was below 0.00024 mm. Covered Morgan skin is omitted during export. Robin has 24 vertices requiring an eight-weight reader. Walk, run, jump and companion idle also passed visible-point comparison.
- The shared medium Theo Jump recipe at 45% support produced a peak of 16.698 mm in M4 and 15.281 mm in M5 at frame 8.5, with 28.116 mm free. At 83 whole and half frames the original rig with helper keys removed had 2,065 negative samples. The original motion and both re-solves added none. This check used the anatomy branch and does not establish retiming or facial parity on later main.

**Local checks.** Private Debug app build and 22 focused tests passed. The disposable session check exercised add, unlink, Right, grouped drag, undo, cancellation, redo, numeric commit and recipe reopening. Physical mouse tracking, focus routing and Escape in a visible window remain unverified. The coordinator reported six passes on the automation candidate `f985c631d` with `12fc65db8`, including two real Python workflows and two expected denials. Both figures preserved 14/1 mm authored limits and applied 4.4064384/1 and 5.0448384/1 mm. The largest overshoot across 1,228 exported helper translation keys was 7.3 nm.

**M4 performance.** Local M4 Pro Release software preview at 400 × 500 alternated draw order across the same frame. After 300 warm frames per side, the median of five 300-frame differences in p95 process CPU time was +0.045 ms (−1.072 to +0.978). Other jobs affected wall rate, which ranged from 16.1 to 31.8 fps off and 15.4 to 30.9 on. Separate runs measured 76.23 ms cold solve and keys, 0.029 ms cancellation acknowledgement, 137,510,912 → 145,883,136 bytes peak RSS and 0.0507 ms median random pose p95 on. RSS includes the renderer. The external M1 Pro check at `4a3f353a6` used Debug libraries with an optimized driver, 600 warm frames and 3,000 measured frames. Paired CPU evaluation p95 rose by 0.132 ms. Metal preview including PNG readback ran at 30.285 → 29.852 fps, cache estimate rose by 1,584,440 bytes and cancellation took 1.384 ms. Neither check measures isolated GPU time or M5 Release performance.

Reproduction commands and artifact meanings are in the [review guide](../docs/BODY_DYNAMICS.md).

### M6 · Anatomical regions and weight painting

Authorized from published M5 `7371e2eee`. The anatomy worktree owns native binding, Studio mask editing, recipe versioning, native tests and visual evidence. Studio automation owns schemas, clients and the parity matrix. The coordinator owns integration and physical UI scheduling. No new scene package version.

1. Implement REG-01–05 in a reusable normalized mask and map the existing paired chest fields to it. Prove M5 identity without paint. Test side selection, mirrored edits, independent spring settings, pin, soften, restore, bounds and malformed input.
2. Bind body and fitted tops with the same mask. Compare neutral vertices, helper tracks, protected vertices, normalized weights, displaced points and unmasked garment contacts to the same unpainted figure. Include medium and high detail. Keep original rest projection and unused chest weight.
3. Add an interactive map, precise input, preview, cancellation and one-step undo. Round-trip v1/v2/v3 and reject unsupported versions. Recheck static and clip-specific fits, preview invalidation, scene insertion, reopening and GLB. Share the exact contract with automation before integration.
4. Deliver a dressed replay with matching frames for motion off, M5 and painted response. Include measured surface differences and a map. Compare equivalent native, MCP and real script results plus a refusal. Record untested surfaces.

**Exit** — A local edit changes the intended side on body and garment while preserving the other side, rest shape, helper solve and protected attachments. Mirrored input affects both sides. Clearing recovers M5, and opening a painted draft recovers editable strokes. Apply D–G below to the new fixtures.

#### M6 implementation and review · 27 December 2026

Native mask evaluation and opt-in v3 recipes landed on the local branch at `d0e97aaa7`. Studio editing and delivery checks followed at `5a5a71669`. See [painting and replay instructions](../docs/BODY_DYNAMICS.md#painting-motion-masks). The map represents normalized retained motion in region coordinates. It is independent of the posed camera and does not project brush hits from the 3D viewport.

Both Jump studies used projection 0.6 and a centered pin at radius 0.9, first on the character’s left and then mirrored. Distances are maximum garment surface displacement relative to motion off at the original peak frame. The feathered boundary retains some movement.

| Fixture | Frame | M5 left → M6 left | Opposite side before mirroring | Mirrored right |
| --- | ---: | ---: | ---: | ---: |
| Medium Kai, fitted shirt | 8 | 22.458 → 5.951 mm | 22.457 mm unchanged | 5.951 mm |
| High Theo, blouse | 33 | 19.452 → 6.089 mm | 19.452 mm unchanged | 6.089 mm |

- The unpainted opposite side retained its original weights. Disabled and painted rest surfaces matched. The medium study had 1,133 negative garment samples in every condition. The high-detail motion-off baseline had 4,116. Unmasked M5, one-sided paint and mirrored paint each had two extra readings at frame 39, no deeper than 0.015 mm. These are signed nearest-surface diagnostics including hidden skin and trim.
- Across both projects the GLB reimport check compared 503,680 visible skin and garment point samples at whole and half frames of Jump and Idle. Maximum difference was below 0.000166 mm. The high-detail GLB has 24 vertices requiring an eight-weight reader.
- The private Debug application and disposable native session verified one-step multi-mark undo, stale edit and size refusal, redo, mirror, clear and v3 reopening. The session calls compiled methods. Physical input and visible window event routing remain unverified.
- The coordinator reported 13 passing automation cases on the native pin and matching influence 0.15625 in all six language probes. The Python left pin changed 22 body and 20 shirt shares on Kai, preserving the right side exactly. Mirroring also changed 22 body and 20 shirt shares on the right. Restore returned the original preview bytes and weights. Versions 1–3 reopened and the 256/257 limit checks passed.

### M7 · Lower-body dynamics

Depends on M6. Bind paired gluteal and upper-thigh regions, resolve overlapping shares and extend transfer to fitted lower garments. Test walk, run, single-leg lift, jump, seat contact, stand and mirrored edits with fitted trousers and a skirt. Compare against response off at matching source times.

**Exit** — Apply A–G to each profile. Preserve planted feet, knee and pelvis boundaries, waistband anchoring and independent legs. Collect a seated compression baseline for M9.

#### M7 implementation and review · 27 December 2026

The coordinator published M6 at `60cf22e0f`. M7 native work on `astra/anatomy-m7` includes binding and recipe v4 at `431aa99fc`, Studio editing at `5a2add895`, and clothing clearance at `7b60a4277`. Studio automation owns the matching tools, clients and parity matrix. See [Lower body motion](../docs/BODY_DYNAMICS.md#lower-body-motion) for replay commands and the shared patch contract.

The following medium-detail software studies compare each full source frame against motion off. **Surface** is peak movement of either side with free response. **Volume** is peak absolute change of the signed mesh integral closed by the shared fixed rim. It is a reference for M9. **Existing** counts negative nearest-normal samples on the motion-off body, including hidden skin and trim. Parentheses give the maximum count in a single frame and its first frame number.

| Dressed study | Frames | Surface (mm) | Volume (mL) | Existing (peak @ frame) | Added after refinement |
| --- | ---: | ---: | ---: | ---: | ---: |
| Kai · fitted Run | 18 | 12.099 | 47.252 | 1,151 (67 @ 3) | 0 |
| Theo · fitted Jump | 42 | 14.309 | 101.059 | 1,107 (50 @ 37) | 0 |
| Theo · layered Walk | 26 | 1.594 | 11.641 | 2,504 (111 @ 7) | 0 |
| Kai · lift, sit and stand | 61 | 9.417 | 46.281 | 3,045 (77 @ 33) | 0 |

- **Contact and volume.** The first pass added near-surface samples about 2 mm deep under the shirt hem in the seated study and under the skirt during Walk. Reserve clearance as in LOW-02. Compare with the same source pose at −0.01 mm. Record remote sign changes separately when combined distances exceed all measured surface movement plus 0.01 mm. The revised medium runs showed no added negatives or remote sign changes. Signed gaps are diagnostic. They cannot certify absence of visible intersections.
- **Seat baseline for M9.** At frame 34 the 0.45 m support plane reduced 9.417 mm free movement to less than 0.00001 mm. The peak patch change across the sequence dropped from 46.281 to 22.069 mL. The fixed boundary and garment points remained unchanged. The plane attenuates secondary motion and leaves the underlying authored compression untouched.
- **Sides and attachments.** A left pin restored the left side to off while preserving right-side motion. Mirroring restored both. In the single-leg lift the other thigh helper stayed at its initial 0.608 mm offset at frames 0 and 8. No new face inversion, fixed point motion, belt drift or change to skirt panel motion was measured. Each medium belt had 96 points. Eleven high-detail Kai seated samples and eight high-detail Theo jump samples also passed the contact, orientation and fixed checks, with 320 belt points each.
- **Delivery.** The four native packages reopened with matching semantic hashes. The GLB check compared 189,984 visible mobile positions at whole and half frames, including additional Idle clips and loop endpoints. Maximum deviation was below 0.00018 mm. The Studio recipe retains authoring data. The scripted lift, sit and stand keys live in the delivered scene.
- **Local checks.** The private Debug app built and 30 focused native checks passed across DynamicBone, DynamicMotion, BreastDynamics and BodyDynamicsDelivery. The isolated session exercised seat dragging, cancellation, redo, one-step mask undo, stale edits and v4 reopening. The automation worktree recorded 0.15625 from all six client probes and successful fitted, shorts, layered and pleated script runs on the first native contract. Use the coordinator’s combined check for final integration status.
- **Limits.** The regional binding targets generated Studio figures. Custom imported rigs still use explicit dynamic bones. A–C rely on the shared solver regressions. The complete cross-rate, imported-rig, hardware and physical desktop matrices were not repeated for each lower profile. No new package schema, installation or M8 work is included.

### M8 · Torso and upper-body dynamics

Depends on M6 and the overlap rules from M7. Add abdomen, waist and upper-arm controls. Compose breathing and posture with keyed motion. Compare quiet standing, breath hold, reach, torso twist and sprint, including asymmetrical arm contact.

**Exit** — No duplicate breathing, motion on locked shoulders or elbows, drift during breath hold or new visible garment crossings. Exercise each region separately and with M7 enabled through all clients.

#### M8 implementation and review · 27 December 2026

The coordinator cleared native work from published M7 at `02a8ef2ba`. The commits are `b5332da1c` for binding and v5, `1e3ce485b` for Studio editing and `8ba6779d9` for posture calibration and sleeve clearance. See [Upper body motion](../docs/BODY_DYNAMICS.md#upper-body-motion) for replay commands. Run and Reach retain M7 on both sides. Reach uses keyed arm lift, elbow and spine turn over Idle.

| Fitted study | Frames | Abdomen / waist peak mm | Arm L / R peak mm | Top peak mm | Existing / active negative samples | New near samples | Worst new near mm |
|---|---:|---:|---:|---:|---:|---:|---:|
| Morgan Idle, Follow | 72 | 2.69 / 1.64 | 0.33 / 0.25 | 2.77 | 4609 / 4609 | 0 | 0 |
| Morgan Run, Contact | 18 | 5.42 / 4.25 | 3.64 / 3.64 | 5.89 | 1162 / 1157 | 3 | 0.276 |
| Robin Reach, Contact | 72 | 2.73 / 1.84 | 3.42 / 0.56 | 3.48 | 4527 / 4533 | 5 | 0.167 |

- **Geometry.** Compare the same surface points with upper motion disabled. Group shared torso points by their first upper helper. Fixed points moved 0 mm and no sampled triangle reversed orientation. Pinning the left arm retained the opposing arm and torso within 0.001 mm of Contact. Hold fixes the expansion target while authored motion and inertia continue.
- **Contact limits.** Count signed nearest-normal gaps below −0.01 mm, including concealed skin and trim, once per vertex and frame. New near counts exclude sign changes larger than the summed peak displacements plus 0.01 mm. CSV records those separately as `distant` (6, 4 and 9 respectively). Free peaked at 0.813 mm on Run and 1.021 mm on Reach. Four high-detail Robin Run frames peaked at 0.777 mm with contact and 1.346 mm free. The metric cannot certify visual clearance or resolve pre-existing fit. Keep sleeve review open.
- **Delivery.** Native projects reopened with matching semantic hashes. Whole and half frames in GLB reimport gave 466,669 visible point comparisons including the short sleeve control. Maximum error was below 0.00013 mm. Long sleeves hid every moving upper body point in the Idle export. Use a reader supporting eight influences for these studies.
- **Verification.** The private Debug app and 34 focused native tests passed. Isolated session checks exercised undo, redo, cancellation, stale paint and reopening. The six script probes returned 0.15625 for the waist sample. Combined MCP and client acceptance belongs to the coordinator. Physical desktop input, GPU playback, exhaustive high-detail and performance coverage remain unverified.

### M9 · Volume preservation

Use M5, M7 and M8 surface measurements as references. Prototype a bounded local cage after skinning. Measure signed volume, tangential sliding, rim motion, compression, face orientation, contact and cost. Agree on cache, fallback and delivery contracts before enabling production use.

**Exit** — Demonstrate smaller peak absolute volume changes on both builds in lean and seated tests without new inversions, boundary drift or unintended motion elsewhere. Show delivered corrections within G or disclose and gate unsupported delivery.

#### M9 prototype and review · 27 December 2026

The coordinator cleared the CPU study on published M8 at `0b8b29079`. The local cage and tests are in `79a5c0910`. The matched comparisons, checker and export gate are in `5d610aacb`. See [M9 volume study](../docs/BODY_DYNAMICS.md#m9-volume-study) for commands. The solver runs only in the comparison harness.

Peak absolute signed mesh change in mL compares the existing pose with bones enabled to the same pose after the cage. Both use the motion-off reference with the same shape and fixed boundary. These are independent maxima over the full windows. Sparse samples miss transitions.

| Fixture | Frames | Morgan, bones → cage | Robin, bones → cage |
|---|---|---:|---:|
| M5 lean | 22–55 | 34.761 → 1.955 | 42.009 → 2.245 |
| M5 recline | 56–92 | 39.678 → 3.134 | 50.883 → 3.952 |
| M7 seat, including descent and rise | 0–60 | 22.069 → 0.035 | 30.572 → 0.062 |
| M8 upper response in Run | 0–17 | 50.366 → 0.034 | 66.851 → 0.044 |

- **Motion.** Morgan used medium Kai. Robin used high Theo with a blouse for the M5 clip and medium Theo for the others. Each M5 clip ran 106 frames. Peak body motion over those clips changed from 8.411 to 8.330 mm and 7.641 to 7.580 mm. M7 peak motion changed from 6.096 to 6.071 mm and 6.665 to 6.651 mm. The seat plane already restrains the held pose. There was no additional intrusion.
- **Geometry.** All 370 frames retained exact fixed points and rims, with no new inversions or fallback. Peak added tangential motion was below 10⁻⁹ mm. The largest normal correction was 2.588 mm on Robin at frame 78. Peak remaining inward motion relative to the posed reference was 2.218 mm in the M5 clips, 4.982 mm in M7 and 3.326 mm in M8. These are local displacements, separate from the volume metric.
- **Contact.** Existing negative fitted-top samples for Morgan and Robin were 3,814 and 13,269 over the M5 clips, 3,045 and 3,081 on Seat, and 1,159 and 1,102 on Run. The largest existing count was 140 on Robin’s M5 frame 0. No new near readings in lean, recline or seat. Morgan Run gained one near overlap of 0.0383 mm at frame 0. Run also recorded one remote sign change on Morgan and two on Robin. Review sleeve clearance again in M10. Concealed skin and trim contribute to these measurements.
- **Cost and verification.** The optimized CPU solver with Debug dependencies took 0.130 ms at the 95th percentile across the 370 evaluations. This excludes both skinning passes, stencil preparation, garment transfer, contact diagnostics and rendering. Focused build, standalone geometry checks, full reports and six Swift type checks passed. The checker refused a partial capture. The runner refused export and conflicting fixture options.
- **Boundary.** The research exit criteria were met with delivery gated. No runtime feature, native UI, tool, SDK change or schema migration. General rigs, breathing targets, performance in the production evaluator, live cancellation, persistent edits and whole/half-frame delivery remain open before production adoption.

### M10 · Clothing interaction

Use M9 contact surfaces to test coverage, support and layered pressure. Begin with fitted clothing, then loose panels, lining and overlapping garments. Test removal, refit, changes in layer order, pressure release and cancellation. Keep a comparison with one-way support.

**Exit** — Pass E under agreed layer combinations. No residual support after removal, unstable feedback or damaged unrelated fits. Record any limits for imported outfits and unsupported combinations.

#### M10 trial and review · 27 December 2026

Offline CPU study on the published M9 base `70fe71296`. See [M10 clothing interaction](../docs/BODY_DYNAMICS.md#m10-clothing-interaction) for replay commands. The solver (`ec5b927e2`), fit checks (`4687ba0b6`) and replay (`84d8d6e47`) stay outside the app.

- **Support and contact.** Six clothing configurations × 23 frames × three support levels, plus 18 fitted Run frames with pressure enabled and disabled, gave 450 evaluations. Peak movement over stop frames 15–21 at 0%, 50% and 100% support fell from 2.204 to 0.777 to below 0.00001 mm for Morgan’s shirt and from 2.415 to 0.803 to below 0.00001 mm for Robin’s blouse. Maximum pressure-induced skin and primary cloth changes were 0.1404 and 0.2658 mm. All accepted frames converged within 17 of 32 passes, with fixed points unchanged, no flips, no fallback and no new negative samples.
- **Run regression.** Morgan’s fixed shirt vertex 1535 at frame 0 went from 0.03825 mm penetration to 0.01511 mm clearance as the skin yielded. Disabling pressure reproduced M9. Negative readings over the fitted Run went from 1,159 to 1,158. The shirt and blouse lift clips retained 615 and 616 existing negative readings per support level. These include concealed skin and trim. Sampled gaps cannot certify triangle clearance.
- **Local layers.** Minimum gaps were 3.628 mm for the loose panel, 1.214 mm for both orders on the shirt and 1.203 mm for the blouse stack. Check layer identity and load after reordering as well as minimum gap. Wrapped sleeves and the blouse placket required narrower cuts. Stacked Run remains excluded. Frame 1 exceeded the 1 mm threshold with 1.399 mm overlap even with pressure off. The checker rejected it.
- **Release.** A recut rejected the stale top fit. The replacement reopened with glove and boot offsets intact. After removal all 84 helper samples matched the free Jump. Synthetic checks covered pressure release, reordering, iteration exhaustion, invalid input and cancellation.
- **Decision.** Accept the bounded offline study for the listed cuts. Keep arbitrary stacks, imported garments and export unsupported. Any product integration needs separate authorization and native, MCP and scripting parity.

### M11 · Integrated human performance

Coordinate facial, eye, clothing and animation owners. Repeat the shared Theo Jump with wink, gaze and arm lift, unkeyed Idle and Walk with a head turn. Add breathing, torso and lower-body response. Test retiming and forward, reverse and random seeks across preview, insertion, reopening and delivery.

**Exit** — Compare head, socket, gaze, lid, garment and body landmarks at whole and half frames. Keep authored controls dominant, no doubled effects or drift. Record surface and shading defects separately from trajectory errors.

#### M11 production controls · 27 December 2026

Measured on `e52c20c33` with private Debug libraries, an optimized CPU driver and Studio software renders. The [performance review](../docs/BODY_DYNAMICS.md#m11-performance-review) regenerates the seven clothed fixtures. Keep the reference subjects unchanged. The combined v5 recipe is identical to the coordinator’s shared Theo, SHA256 `61327e4e0ae9161aa0ca38736cc7b48e043c100d950381dad9bc68983c728e1a`.

| Control | Times | Helpers | Peak lid frame | Maximum GLB position error (mm) |
| --- | ---: | ---: | ---: | ---: |
| Theo Jump | 83 | 2 | 21 | 0.000300 |
| Theo Idle | 143 | 2 | 56 | 0.000207 |
| Theo Walk | 51 | 2 | open | 0.000220 |
| Robin Reach | 143 | 10 | 62 | 0.000204 |
| Combined Jump | 83 | 12 | 21 | 0.000300 |
| Combined Idle | 143 | 12 | 56 | 0.000207 |
| Combined Jump at speed 1.25 | 73 | 12 | 18 | 0.000477 |

- Across 719 whole and half times, native recipe, reducer insertion, package reopen and restored preview matched. Reverse and shuffled seeks repeated the same measured joint and eye values in all five stages. Compared 8,695,072 GLB surface pairs including seams. Maximum lid weight error was 0.000001171.
- Replacing the wink with 35% closure changed the left lid by 0.65 and left pose and helpers intact. Checked both eyes against all projected horizontal gaze cues. Turning off breathing changed helper positions by up to 4.408 mm on combined Idle and 4.433 mm on Reach. Head, pose and facial measurements stayed fixed. Returning to the original recipe recovered the reference.
- The GLB lid crease and sleeve shading warrant visual review. Nineteen vertices on combined Theo and Robin need eight-weight support. This review covers generated eye surfaces and the skinned haircut. It cannot demonstrate studio lighting, groom fibers in GLB, general cloth clearance or physical UI behavior.
- M9 and M10 remain excluded from these graphs. This milestone exercises existing product paths without introducing any new product control.

#### M11 editable portrait recheck · 27 December 2026

On combined `f78172192` (Sources tree `051a7f860`), repeat the [shared portrait check](../docs/BODY_DYNAMICS.md#shared-editable-portrait-check) with Theo-styled-v7 (`e98010798f`) and Robin-styled-v7 (`08420f7a88`) using the read-only native products from `0d2690f66`. These are the Combined and Reach recipes with only version and portrait materials changed.

Both had identical motion CSVs to the baseline. The styled and original preview agreed for body, socket, lids, pose, helpers, fitted shirt and skinned haircut at 83 Jump and 143 Reach times. Checked 1,627,200 guide roots across styled preview and native reopen, maximum error below 10⁻¹⁵ m. Retained the iris color and normal maps through delivery. Native fibers become the moving skinned haircut in GLB. The crease on the closed lid still shades differently on reimport. The replay rejects a retimed substitute for the matched portrait and the previous Studio reader refuses v7 before writing a result. No physical UI, GPU or external-host checks in this sweep.

### M12 · Production readiness

Freeze stable presets and migration fixtures. Profile single and multiple figures with layered clothing on supported hardware. Review UI keyboard access, automation permissions, client discovery, undo, cancellation, recovery, export and fallback. Schedule integrated checks and record exact versions with the coordinator.

**Exit** — Publish an A–H result matrix with per-backend timing and memory, a visual comparison pack, reproducible examples, user guidance and explicitly accepted exceptions. Release and installation remain separate decisions.

#### Natural v1 · 27 December 2026

Primary integrated `deac40ebb` from the closing M11 base `046e12b68`. The [Body Dynamics guide](../docs/BODY_DYNAMICS.md#add-natural-v1) covers the opt-in Studio command, automation and refitting. No recipe version or package change. Primary verified that restoring the omitted lower group on the painted v7 control produced the exact original recipe and four identical portrait images.

Recheck with testable Debug products in `MACPOLY_DERIVED_DATA` and a disposable working directory for the results.

```sh
MACPOLY_STUDIO_DYNAMICS=1 MACPOLY_SIMULATE_NO_METAL=1 bash Scripts/check-character-studio.sh
bash Scripts/render-anatomy-review.sh --session
bash Scripts/render-anatomy-review.sh --panel
python3 Scripts/scripting/generate.py --check
python3 Scripts/Parity/body-dynamics-clients.py "$MACPOLY_DERIVED_DATA/Build/Products/Debug/macpoly"
```

The session and panel checks link the testable app library. If it was linked separately from the Debug app objects, set `MACPOLY_DEBUG_BIN` to the directory containing `MacPoly.debug.dylib`. The offscreen accessibility press exposed the chest, lower and upper controls, disabled the completed action, restored the starting draft with one undo and reapplied it with redo. Python, TypeScript, Go, Rust, C and C++ returned v5 on clean Theo. Python without `tools.run` was refused and wrote no document. Physical keyboard traversal and the installed app remain outside this check.

#### M12 local results · 27 December 2026

The Release libraries and software renderer used the product sources of `deac40ebb` on Apple M4 Pro, macOS 27.2.1 (26B131), Xcode 27.3 (27C47), arm64, Swift 6 with optimization. The replay was developed against the same sources at the documentation commit `8dfb1c8b3`. Native and host checks used testable Debug products. The v6 fixture originally tried to lock hair on a character without a hair layer. With the layered style selected, all 18 group tests passed on rerun. The focused total of 55 includes two additional checks for protected insertion and manual bake edits.

| Gate | Evidence and scope |
| --- | --- |
| A | Eight dynamic bone checks cover steady travel, a stop, settling, gravity, compression, contact and traveling loops. |
| B | Timing, half-frame, independent snapshot and layered IK tests passed. M11 supplies the full sampled clip and retiming comparisons. |
| C | Five motion checks cover cancellation, manual changes, protection, snapshot independence and contact diagnostics. No fresh exhaustive eviction sweep. |
| D | The 18 regional checks include the response contract, binding, asymmetric masks, arm contact, combined groups and preview reuse. Natural v1 adds 12 helpers to an unconfigured rig. |
| E | A neutral setup preserved static jacket, glove and boot corrections across reopen. A changed motion discarded the clip-specific correction. Dressed comparison included a fitted shirt and a jacket. Existing M5 contact limits still apply. M9 volume and M10 pressure remain offline. |
| F | Recipes v1–v7, disabled overrides, invalid input, repeat, undo and redo passed. 19 host checks cover the shared draft operations, protected insertions and bake guards. Primary also confirmed the painted v7 control. No physical keyboard or crash recovery drill. |
| G | Five delivery checks passed, including masked and asymmetric clips, preview, insertion, project reopen and GLB reimport. Primary reopened the integrated GLB. This replay does not export the synthetic two-actor action. Retain M11’s shading and native groom qualifications. |
| H | See local CPU measurements below. This is a single-machine check. Metal and other hardware were not measured for M12. |

Run `bash Scripts/render-anatomy-review.sh --readiness` with `MACPOLY_DERIVED_DATA` pointing to Release products for PolyEvaluation and its dependencies. It produces two editable Theo recipes, ten matched frame pairs, and timing logs. Use the printed directory’s `time --on --natural OUTPUT_DIR` and `--off` equivalents to repeat the layered check in fresh processes. The output directory must exist.

**Two-helper reference.** Morgan Jump uses a fitted shirt, medium detail, projection 0.6, identical framing and 400 × 500 software output. One 300-frame warm-up per side preceded five paired 300-frame runs, alternating draw order. The workload cycles through the Jump frames for 300 samples. The median paired change in process CPU p95 was +0.037 ms (range +0.001 to +0.349 ms) and median wall rate was 40.59 → 40.55 fps. The CPU, cache and cancellation targets passed. Separate processes measured 64.89 ms cold solve and key generation, 0.012 ms cancellation acknowledgement, median random pose p95 of 0.053 → 0.057 ms and peak RSS of 281,034,752 → 282,902,528 bytes. The full-scene cache estimate rose from 468,998,024 to 470,582,464 bytes (+1,584,440). This measures the cache estimate separately from process memory.

**Natural v1.** Theo wears a fitted shirt, Kai a jacket, both with gloves, boots and layered hair. The two-actor test combines the independent Jump tracks only in the measurement snapshot. Different leg lengths end the takes at frames 41 and 39, so sampling stops at the last shared frame. Each run measures shuffled full-scene seeks twice and ten separate 720 × 720 CPU draws. Across three runs (off/on, on/off, off/on), median second-pass p95 was 7.67 → 7.27 ms for Theo and 9.28 → 9.00 ms for the pair. The first enabled two-actor pass after warm-up took 22.20 ms at p95. The following two measured 9.00 and 8.85 ms. Median software rates were 20.93 → 20.72 fps and 14.25 → 14.24 fps respectively. The two-actor software preview remains below 30 fps. The first run’s estimated cache grew by 46,080 bytes for one figure and 92,160 bytes for two near the cache limit. The estimate does not include all process allocations. Treat the layered numbers as observations. The 2 ms target is defined for the two-helper reference only.

Physical desktop, Metal, external hardware, broad regression testing, packaging and installation remain separate from this local handoff.

Each milestone includes matching native, MCP and scripting paths, a local tested commit, a dressed example and a coordinator handoff. Primary owns integration for M12.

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
- Use the M6–M12 gates above to extend regional binding and evaluate volume, pressure and performance.

## Decisions for the prototype review

| Choice | Starting proposal | Evidence that should change it |
| --- | --- | --- |
| Helper count | One per side plus correctives | Visible loss of fullness or sliding during lean and impact |
| Natural preset | One conservative versioned preset, with independent artist overrides | Reference review across builds and activities shows a need for multiple profiles |
| Garment support | Per-region restraint and shared fitted weights | Persistent clearance or compression failures that require additional contact geometry |
| Bake density | Source frame samples plus endpoints, refine high-error intervals | Half-frame error exceeds G or key count becomes impractical |
